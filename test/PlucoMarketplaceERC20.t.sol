// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";
import { PlucoMarketplace } from "../src/PlucoMarketplace.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";

contract MockUSDC is ERC20 {
    constructor() ERC20("USD Coin", "USDC") { }

    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @notice ERC-20 that skims 10% of every transfer (fee-on-transfer).
contract MockFeeToken is ERC20 {
    constructor() ERC20("Fee Token", "FEE") { }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        _spendAllowance(from, msg.sender, amount);
        _transfer(from, to, amount - amount / 10);
        _burn(from, amount / 10);
        return true;
    }
}

contract PlucoMarketplaceERC20Test is Test {
    PlucoRegistry internal registry;
    PlucoMarketplace internal market;
    PlucoCollection internal art;
    MockUSDC internal usdc;

    address internal artist = makeAddr("artist");
    address internal seller = makeAddr("seller");
    address internal buyer = makeAddr("buyer");
    address internal treasury = makeAddr("treasury");
    uint256 internal constant ONE_USDC = 1_000_000;
    uint96 internal constant FEE_BPS = 250;

    function setUp() public {
        registry = new PlucoRegistry(address(this));
        usdc = new MockUSDC();
        art = new PlucoCollection("Pluco Originals", "PLUCO", 10, 0, 0, artist, artist, 750, treasury, 0);
        market = new PlucoMarketplace(address(this), address(registry), treasury, FEE_BPS);
        market.setPaymentToken(address(usdc), true);

        vm.prank(artist);
        art.ownerMint(seller, "ipfs://piece-1");
        vm.prank(artist);
        art.ownerMint(seller, "ipfs://piece-2");
        vm.prank(artist);
        registry.register(address(art), "Pluco Originals", "Digital Art", "");

        usdc.mint(buyer, 100 * ONE_USDC);
        vm.prank(buyer);
        usdc.approve(address(market), type(uint256).max);
        vm.prank(seller);
        art.setApprovalForAll(address(market), true);
    }

    function _listUsdc(uint256 tokenId, uint256 price) internal returns (uint256) {
        vm.prank(seller);
        return market.list(address(art), tokenId, price, address(usdc));
    }

    function test_BuySettlesInUSDCAndConservesSalePrice() public {
        uint256 listingId = _listUsdc(1, ONE_USDC);
        (,,,, address paymentToken, bool active) = market.listings(listingId);
        assertEq(paymentToken, address(usdc));
        assertTrue(active);

        vm.prank(buyer);
        market.buy(listingId);

        uint256 fee = ONE_USDC * FEE_BPS / 10_000;
        uint256 royalty = ONE_USDC * 750 / 10_000;
        assertEq(art.ownerOf(1), buyer);
        assertEq(market.tokenCredits(address(usdc), treasury), fee);
        assertEq(market.tokenCredits(address(usdc), artist), royalty);
        assertEq(market.tokenCredits(address(usdc), seller), ONE_USDC - fee - royalty);
        assertEq(market.creditsOf(address(usdc), seller), ONE_USDC - fee - royalty);
        assertEq(market.creditsOf(address(0), seller), 0);
        assertEq(usdc.balanceOf(address(market)), ONE_USDC);
    }

    function test_EthAndErc20ListingsCoexistInOneMarketplace() public {
        uint256 usdcListing = _listUsdc(1, ONE_USDC);
        vm.prank(seller);
        uint256 ethListing = market.list(address(art), 2, 1 ether);
        (,,,, address ethToken,) = market.listings(ethListing);
        assertEq(ethToken, address(0));

        vm.deal(buyer, 1 ether);
        vm.prank(buyer);
        market.buy{ value: 1 ether }(ethListing);
        vm.prank(buyer);
        market.buy(usdcListing);
        assertEq(art.ownerOf(2), buyer);
        assertEq(art.ownerOf(1), buyer);
        assertTrue(market.credits(seller) > 0);
        assertTrue(market.tokenCredits(address(usdc), seller) > 0);
    }

    function test_OfferEscrowAndAcceptanceUseUSDC() public {
        vm.prank(buyer);
        uint256 offerId = market.makeOffer(address(art), 1, ONE_USDC, address(usdc), uint64(block.timestamp + 1 days));
        (,,,, address paymentToken,, bool active) = market.offers(offerId);
        assertEq(paymentToken, address(usdc));
        assertTrue(active);
        assertEq(usdc.balanceOf(address(market)), ONE_USDC);

        vm.prank(seller);
        market.acceptOffer(offerId);
        assertEq(art.ownerOf(1), buyer);
        uint256 total = market.tokenCredits(address(usdc), treasury) + market.tokenCredits(address(usdc), artist)
            + market.tokenCredits(address(usdc), seller);
        assertEq(total, ONE_USDC);
    }

    function test_AcceptingOfferClosesActiveListing() public {
        uint256 listingId = _listUsdc(1, 2 * ONE_USDC);
        vm.prank(buyer);
        uint256 offerId = market.makeOffer(address(art), 1, ONE_USDC, address(usdc), uint64(block.timestamp + 1 days));
        vm.prank(seller);
        market.acceptOffer(offerId);
        (,,,,, bool active) = market.listings(listingId);
        assertFalse(active);
        assertEq(market.activeListing(address(art), 1), 0);
    }

    function test_CancelledAndExpiredOffersRefundInUSDC() public {
        vm.prank(buyer);
        uint256 cancelled = market.makeOffer(address(art), 1, ONE_USDC, address(usdc), uint64(block.timestamp + 1 days));
        vm.prank(buyer);
        market.cancelOffer(cancelled);
        assertEq(market.tokenCredits(address(usdc), buyer), ONE_USDC);

        uint256 beforeBalance = usdc.balanceOf(buyer);
        vm.prank(buyer);
        market.withdraw(address(usdc));
        assertEq(usdc.balanceOf(buyer), beforeBalance + ONE_USDC);
        assertEq(market.tokenCredits(address(usdc), buyer), 0);

        vm.prank(buyer);
        uint256 expired = market.makeOffer(address(art), 1, ONE_USDC, address(usdc), uint64(block.timestamp + 1 days));
        vm.warp(block.timestamp + 1 days + 1);
        market.expireOffer(expired);
        assertEq(market.tokenCredits(address(usdc), buyer), ONE_USDC);
    }

    function test_SellerWithdrawsUSDCProceeds() public {
        uint256 listingId = _listUsdc(1, ONE_USDC);
        vm.prank(buyer);
        market.buy(listingId);
        uint256 proceeds = market.tokenCredits(address(usdc), seller);
        uint256 beforeBalance = usdc.balanceOf(seller);
        vm.prank(seller);
        market.withdraw(address(usdc));
        assertEq(usdc.balanceOf(seller), beforeBalance + proceeds);
        // ETH withdraw has nothing to pay out for a USDC sale.
        vm.prank(seller);
        vm.expectRevert(PlucoMarketplace.NothingToWithdraw.selector);
        market.withdraw();
    }

    function test_BuyWithoutAllowanceRevertsAndListingStaysActive() public {
        uint256 listingId = _listUsdc(1, ONE_USDC);
        vm.prank(buyer);
        usdc.approve(address(market), 0);
        vm.prank(buyer);
        vm.expectRevert();
        market.buy(listingId);
        (,,,,, bool active) = market.listings(listingId);
        assertTrue(active);
        assertEq(art.ownerOf(1), seller);
        assertEq(market.tokenCredits(address(usdc), seller), 0);
    }

    function test_BuyingErc20ListingWithEthValueReverts() public {
        uint256 listingId = _listUsdc(1, ONE_USDC);
        vm.deal(buyer, 1 ether);
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(PlucoMarketplace.WrongValue.selector, 0));
        market.buy{ value: 1 ether }(listingId);
    }

    function test_NonWhitelistedTokenCannotListOrOffer() public {
        MockUSDC other = new MockUSDC();
        vm.prank(seller);
        vm.expectRevert(abi.encodeWithSelector(PlucoMarketplace.PaymentTokenNotAllowed.selector, address(other)));
        market.list(address(art), 1, ONE_USDC, address(other));

        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(PlucoMarketplace.PaymentTokenNotAllowed.selector, address(other)));
        market.makeOffer(address(art), 1, ONE_USDC, address(other), uint64(block.timestamp + 1 days));

        vm.prank(seller);
        vm.expectRevert(PlucoMarketplace.InvalidPaymentToken.selector);
        market.list(address(art), 1, ONE_USDC, address(0));
    }

    function test_SetPaymentTokenGuards() public {
        vm.expectRevert(PlucoMarketplace.InvalidPaymentToken.selector);
        market.setPaymentToken(address(0), true);
        vm.expectRevert(PlucoMarketplace.InvalidPaymentToken.selector);
        market.setPaymentToken(address(0x1234), true);
        vm.prank(buyer);
        vm.expectRevert();
        market.setPaymentToken(address(usdc), false);
        assertTrue(market.allowedPaymentTokens(address(usdc)));
    }

    function test_DisablingTokenDoesNotTrapExistingListingOrEscrow() public {
        uint256 listingId = _listUsdc(1, ONE_USDC);
        vm.prank(buyer);
        uint256 offerId = market.makeOffer(address(art), 2, ONE_USDC, address(usdc), uint64(block.timestamp + 1 days));
        market.setPaymentToken(address(usdc), false);

        vm.prank(buyer);
        market.buy(listingId);
        assertEq(art.ownerOf(1), buyer);
        vm.prank(buyer);
        market.cancelOffer(offerId);
        vm.prank(buyer);
        market.withdraw(address(usdc));
    }

    function test_FeeOnTransferTokenCannotSettleShort() public {
        MockFeeToken feeToken = new MockFeeToken();
        market.setPaymentToken(address(feeToken), true);
        feeToken.mint(buyer, 10 * ONE_USDC);
        vm.prank(buyer);
        feeToken.approve(address(market), type(uint256).max);

        vm.prank(seller);
        uint256 listingId = market.list(address(art), 1, ONE_USDC, address(feeToken));
        vm.prank(buyer);
        vm.expectRevert(
            abi.encodeWithSelector(PlucoMarketplace.InsufficientReceived.selector, ONE_USDC, ONE_USDC - ONE_USDC / 10)
        );
        market.buy(listingId);
        (,,,,, bool active) = market.listings(listingId);
        assertTrue(active);
        assertEq(art.ownerOf(1), seller);

        vm.prank(buyer);
        vm.expectRevert(
            abi.encodeWithSelector(PlucoMarketplace.InsufficientReceived.selector, ONE_USDC, ONE_USDC - ONE_USDC / 10)
        );
        market.makeOffer(address(art), 1, ONE_USDC, address(feeToken), uint64(block.timestamp + 1 days));
        assertEq(market.offerCount(), 0);
    }
}
