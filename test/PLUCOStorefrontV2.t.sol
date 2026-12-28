// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {PLUCOStorefrontV2} from "../src/PLUCOStorefrontV2.sol";

contract PLUCOStorefrontV2Test is Test {
    uint256 internal constant SIGNER_PK = 0xA11CE;
    uint256 internal constant WRONG_PK = 0xB0B;
    uint256 internal constant PRICE = 0.1 ether;
    uint256 internal constant FEE_BPS = 250; // 2.5%
    uint256 internal constant ROYALTY_BPS = 750; // 7.5%
    uint256 internal constant MAX_SUPPLY = 10;
    uint256 internal constant MAX_RANGE = 5;

    PLUCOStorefrontV2 internal storefront;

    address internal signer;
    address internal treasury = makeAddr("treasury");
    address internal creator = makeAddr("creator");
    address internal buyer = makeAddr("buyer");
    address internal other = makeAddr("other");

    function setUp() public {
        signer = vm.addr(SIGNER_PK);
        storefront = new PLUCOStorefrontV2(
            "PLUCO Storefront V2",
            "PLUCOV2",
            address(this),
            signer,
            treasury,
            uint96(FEE_BPS),
            uint96(ROYALTY_BPS),
            MAX_SUPPLY,
            MAX_RANGE
        );
    }

    function _voucher(address creator_, uint256 start, uint256 end, uint256 nonce)
        internal
        view
        returns (PLUCOStorefrontV2.Voucher memory)
    {
        return PLUCOStorefrontV2.Voucher({
            creator: creator_,
            rangeStart: start,
            rangeEnd: end,
            price: PRICE,
            expiresAt: uint64(block.timestamp + 1 days),
            nonce: nonce,
            buyer: address(0)
        });
    }

    function _sign(PLUCOStorefrontV2.Voucher memory voucher, uint256 pk)
        internal
        view
        returns (bytes memory)
    {
        bytes32 structHash = storefront.hashVoucher(voucher);
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", storefront.domainSeparator(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        return abi.encodePacked(r, s, v);
    }

    function _reserveDefault(uint256 nonce) internal returns (uint256 rangeId, bytes32 voucherHash) {
        PLUCOStorefrontV2.Voucher memory voucher = _voucher(creator, 1, 3, nonce);
        bytes memory sig = _sign(voucher, SIGNER_PK);
        rangeId = storefront.reserve(voucher, sig);
        voucherHash = storefront.hashVoucher(voucher);
    }

    function test_ReserveRange() public {
        (uint256 rangeId, bytes32 voucherHash) = _reserveDefault(1);

        assertEq(rangeId, 1);
        assertEq(storefront.rangeCount(), 1);
        assertEq(storefront.voucherRange(voucherHash), 1);
        assertTrue(storefront.usedVouchers(voucherHash));
        assertTrue(storefront.usedNonces(1));
        assertEq(storefront.tokenRange(1), 1);
        assertEq(storefront.tokenRange(2), 1);
        assertEq(storefront.tokenRange(3), 1);
        assertEq(storefront.tokenRange(4), 0);

        (bytes32 storedHash, address storedCreator, address storedBuyer, uint256 start, uint256 end, uint256 price, uint64 storedExpires) =
            storefront.ranges(rangeId);
        assertEq(storedHash, voucherHash);
        assertEq(storedCreator, creator);
        assertEq(storedBuyer, address(0));
        assertEq(start, 1);
        assertEq(end, 3);
        assertEq(price, PRICE);
        assertTrue(storedExpires > block.timestamp);
    }

    function test_MintOnPurchaseSplitsFee() public {
        (uint256 rangeId, ) = _reserveDefault(1);

        vm.deal(buyer, PRICE);
        vm.prank(buyer);
        storefront.mintOnPurchase{value: PRICE}(rangeId, 1, "ipfs://piece-1");

        assertEq(storefront.ownerOf(1), buyer);
        assertEq(storefront.tokenURI(1), "ipfs://piece-1");
        assertEq(storefront.totalSupply(), 1);
        assertTrue(storefront.mintedToken(1));
        assertEq(storefront.tokenCreator(1), creator);

        uint256 expectedFee = (PRICE * FEE_BPS) / 10_000;
        assertEq(storefront.credits(treasury), expectedFee);
        assertEq(storefront.credits(creator), PRICE - expectedFee);

        uint256 treasuryBefore = treasury.balance;
        vm.prank(treasury);
        storefront.withdraw();
        assertEq(treasury.balance, treasuryBefore + expectedFee);
        assertEq(storefront.credits(treasury), 0);

        uint256 creatorBefore = creator.balance;
        vm.prank(creator);
        storefront.withdraw();
        assertEq(creator.balance, creatorBefore + (PRICE - expectedFee));
    }

    function test_RoyaltyInfoFollowsCreator() public {
        (uint256 rangeId, ) = _reserveDefault(1);
        vm.deal(buyer, PRICE);
        vm.prank(buyer);
        storefront.mintOnPurchase{value: PRICE}(rangeId, 2, "ipfs://piece-2");

        (address receiver, uint256 royalty) = storefront.royaltyInfo(2, 1 ether);
        assertEq(receiver, creator);
        assertEq(royalty, (1 ether * ROYALTY_BPS) / 10_000);
    }

    function test_VoucherReplayReverts() public {
        PLUCOStorefrontV2.Voucher memory voucher = _voucher(creator, 1, 3, 1);
        bytes memory sig = _sign(voucher, SIGNER_PK);
        storefront.reserve(voucher, sig);

        vm.expectRevert(PLUCOStorefrontV2.VoucherAlreadyUsed.selector);
        storefront.reserve(voucher, sig);
    }

    function test_UsedNonceReverts() public {
        _reserveDefault(7);

        PLUCOStorefrontV2.Voucher memory second = _voucher(creator, 4, 5, 7);
        bytes memory secondSig = _sign(second, SIGNER_PK);

        vm.expectRevert(PLUCOStorefrontV2.NonceAlreadyUsed.selector);
        storefront.reserve(second, secondSig);
    }

    function test_WrongSignerReverts() public {
        PLUCOStorefrontV2.Voucher memory voucher = _voucher(creator, 1, 3, 1);
        bytes memory sig = _sign(voucher, WRONG_PK);

        vm.expectRevert(PLUCOStorefrontV2.InvalidSigner.selector);
        storefront.reserve(voucher, sig);
    }

    function test_OutOfRangeTokenIdReverts() public {
        (uint256 rangeId, ) = _reserveDefault(1);

        vm.deal(buyer, PRICE);
        vm.prank(buyer);
        vm.expectRevert(PLUCOStorefrontV2.TokenOutOfRange.selector);
        storefront.mintOnPurchase{value: PRICE}(rangeId, 4, "ipfs://piece-4");
    }

    function test_ExpiredVoucherReverts() public {
        PLUCOStorefrontV2.Voucher memory voucher = _voucher(creator, 1, 3, 1);
        bytes memory sig = _sign(voucher, SIGNER_PK);

        vm.warp(uint256(voucher.expiresAt) + 1);
        vm.expectRevert(PLUCOStorefrontV2.VoucherExpired.selector);
        storefront.reserve(voucher, sig);
    }

    function test_ExpiredRangeRevertsOnMint() public {
        (uint256 rangeId, ) = _reserveDefault(1);
        PLUCOStorefrontV2.Voucher memory voucher = _voucher(creator, 1, 3, 1);
        vm.warp(uint256(voucher.expiresAt) + 1);

        vm.deal(buyer, PRICE);
        vm.prank(buyer);
        vm.expectRevert(PLUCOStorefrontV2.VoucherExpired.selector);
        storefront.mintOnPurchase{value: PRICE}(rangeId, 1, "ipfs://piece-1");
    }

    function test_InvalidatedVoucherRevertsOnReserve() public {
        PLUCOStorefrontV2.Voucher memory voucher = _voucher(creator, 1, 3, 1);
        bytes32 voucherHash = storefront.hashVoucher(voucher);
        bytes memory sig = _sign(voucher, SIGNER_PK);

        bytes32[] memory hashes = new bytes32[](1);
        hashes[0] = voucherHash;
        storefront.invalidateVouchers(hashes);

        vm.expectRevert(PLUCOStorefrontV2.VoucherIsInvalidated.selector);
        storefront.reserve(voucher, sig);
    }

    function test_InvalidatedVoucherRevertsOnMint() public {
        (uint256 rangeId, bytes32 voucherHash) = _reserveDefault(1);

        bytes32[] memory hashes = new bytes32[](1);
        hashes[0] = voucherHash;
        storefront.invalidateVouchers(hashes);

        vm.deal(buyer, PRICE);
        vm.prank(buyer);
        vm.expectRevert(PLUCOStorefrontV2.VoucherIsInvalidated.selector);
        storefront.mintOnPurchase{value: PRICE}(rangeId, 1, "ipfs://piece-1");
    }

    function test_WrongMsgValueReverts() public {
        (uint256 rangeId, ) = _reserveDefault(1);

        vm.deal(buyer, PRICE);
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(PLUCOStorefrontV2.WrongValue.selector, PRICE, PRICE - 1));
        storefront.mintOnPurchase{value: PRICE - 1}(rangeId, 1, "ipfs://piece-1");
    }

    function test_CapExhaustionReverts() public {
        PLUCOStorefrontV2 small = new PLUCOStorefrontV2(
            "Small",
            "SMALL",
            address(this),
            signer,
            treasury,
            uint96(FEE_BPS),
            uint96(ROYALTY_BPS),
            2,
            2
        );

        PLUCOStorefrontV2.Voucher memory voucher = PLUCOStorefrontV2.Voucher({
            creator: creator,
            rangeStart: 1,
            rangeEnd: 2,
            price: PRICE,
            expiresAt: uint64(block.timestamp + 1 days),
            nonce: 1,
            buyer: address(0)
        });
        bytes32 structHash = small.hashVoucher(voucher);
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", small.domainSeparator(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(SIGNER_PK, digest);
        uint256 rangeId = small.reserve(voucher, abi.encodePacked(r, s, v));

        vm.deal(buyer, PRICE * 3);
        vm.startPrank(buyer);
        small.mintOnPurchase{value: PRICE}(rangeId, 1, "ipfs://1");
        small.mintOnPurchase{value: PRICE}(rangeId, 2, "ipfs://2");
        assertEq(small.totalSupply(), 2);

        vm.expectRevert(PLUCOStorefrontV2.CapReached.selector);
        small.mintOnPurchase{value: PRICE}(rangeId, 1, "ipfs://3");
        vm.stopPrank();
    }

    function test_TokenAlreadyMintedReverts() public {
        (uint256 rangeId, ) = _reserveDefault(1);
        vm.deal(buyer, PRICE * 2);
        vm.startPrank(buyer);
        storefront.mintOnPurchase{value: PRICE}(rangeId, 1, "ipfs://1");
        vm.expectRevert(PLUCOStorefrontV2.TokenAlreadyMinted.selector);
        storefront.mintOnPurchase{value: PRICE}(rangeId, 1, "ipfs://1-again");
        vm.stopPrank();
    }

    function test_RangeOverlapReverts() public {
        _reserveDefault(1);

        PLUCOStorefrontV2.Voucher memory overlapping = _voucher(creator, 3, 5, 2);
        bytes memory sig = _sign(overlapping, SIGNER_PK);

        vm.expectRevert(PLUCOStorefrontV2.RangeOverlap.selector);
        storefront.reserve(overlapping, sig);
    }

    function test_RangeExceedsCapReverts() public {
        PLUCOStorefrontV2.Voucher memory voucher = _voucher(creator, MAX_SUPPLY, MAX_SUPPLY + 1, 1);
        bytes memory sig = _sign(voucher, SIGNER_PK);

        vm.expectRevert(PLUCOStorefrontV2.RangeExceedsCap.selector);
        storefront.reserve(voucher, sig);
    }

    function test_BuyerRestrictedVoucherRevertsForOther() public {
        PLUCOStorefrontV2.Voucher memory voucher = _voucher(creator, 1, 3, 1);
        voucher.buyer = buyer;
        bytes memory sig = _sign(voucher, SIGNER_PK);
        uint256 rangeId = storefront.reserve(voucher, sig);

        vm.deal(other, PRICE);
        vm.prank(other);
        vm.expectRevert(PLUCOStorefrontV2.NotVoucherBuyer.selector);
        storefront.mintOnPurchase{value: PRICE}(rangeId, 1, "ipfs://piece-1");
    }

    function test_SupportsERC721AndRoyaltyInterfaces() public view {
        assertTrue(storefront.supportsInterface(0x80ac58cd));
        assertTrue(storefront.supportsInterface(0x2a55205a));
    }
}
