// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { IERC2981 } from "@openzeppelin/contracts/interfaces/IERC2981.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";
import { PlucoMarketplace } from "../src/PlucoMarketplace.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";

contract PlucoMarketplaceOffersTest is Test {
    PlucoRegistry internal registry;
    PlucoMarketplace internal market;
    PlucoCollection internal art;
    address internal artist = makeAddr("artist");
    address internal seller = makeAddr("seller");
    address internal bidder = makeAddr("bidder");
    address internal treasury = makeAddr("treasury");
    uint256 internal constant OFFER = 1 ether;

    function setUp() public {
        registry = new PlucoRegistry(address(this));
        market = new PlucoMarketplace(address(this), address(registry), treasury, 250);
        art = new PlucoCollection("PLUCO Originals", "PLUCO", 10, 0, 0, artist, artist, 750, treasury, 0);
        vm.prank(artist);
        art.ownerMint(seller, "ipfs://art");
        vm.prank(artist);
        registry.register(address(art), "PLUCO Originals", "Digital Art", "");
        vm.deal(bidder, 10 ether);
        vm.prank(seller);
        art.setApprovalForAll(address(market), true);
    }

    function _offer() internal returns (uint256 id) {
        vm.prank(bidder);
        id = market.makeOffer{ value: OFFER }(address(art), 1, uint64(block.timestamp + 1 days));
    }

    function test_AcceptedOfferTransfersNFTAndConservesEscrow() public {
        uint256 id = _offer();
        vm.prank(seller);
        market.acceptOffer(id);
        assertEq(art.ownerOf(1), bidder);
        uint256 fee = OFFER * 250 / 10_000;
        uint256 royalty = OFFER * 750 / 10_000;
        assertEq(market.credits(treasury), fee);
        assertEq(market.credits(artist), royalty);
        assertEq(market.credits(seller), OFFER - fee - royalty);
        assertEq(market.credits(treasury) + market.credits(artist) + market.credits(seller), OFFER);
        (,,,,,, bool active) = market.offers(id);
        assertFalse(active);
    }

    function test_BidderCanCancelAndWithdraw() public {
        uint256 id = _offer();
        vm.prank(bidder);
        market.cancelOffer(id);
        assertEq(market.credits(bidder), OFFER);
        vm.prank(bidder);
        market.withdraw();
        assertEq(market.credits(bidder), 0);
    }

    function test_AnyoneCanExpireAndRefundOffer() public {
        uint256 id = _offer();
        vm.warp(block.timestamp + 1 days + 1);
        market.expireOffer(id);
        assertEq(market.credits(bidder), OFFER);
    }

    function test_OnlyCurrentOwnerCanAccept() public {
        uint256 id = _offer();
        vm.prank(bidder);
        vm.expectRevert(PlucoMarketplace.NotOwnerOfToken.selector);
        market.acceptOffer(id);
    }

    function test_OfferCannotSettleAfterCollectionDelisted() public {
        uint256 id = _offer();
        vm.prank(artist);
        registry.setActive(address(art), false);
        vm.prank(seller);
        vm.expectRevert(PlucoMarketplace.NotRegistered.selector);
        market.acceptOffer(id);
    }

    function test_OfferEnumerationIsPaginated() public {
        uint256 first = _offer();
        vm.prank(bidder);
        uint256 second = market.makeOffer{ value: OFFER }(address(art), 1, uint64(block.timestamp + 2 days));
        uint256[] memory page = market.getOffers(address(art), 1, 1, 1);
        assertEq(page.length, 1);
        assertEq(page[0], second);
        assertTrue(first < second);
    }

    function test_BidderCannotAcceptTheirOwnOfferAfterAcquiringTheNFT() public {
        uint256 id = _offer();
        vm.prank(seller);
        art.transferFrom(seller, bidder, 1);
        vm.prank(bidder);
        vm.expectRevert(PlucoMarketplace.BidderCannotAccept.selector);
        market.acceptOffer(id);
        (,,,,,, bool active) = market.offers(id);
        assertTrue(active);
        assertEq(market.credits(bidder), 0);
    }

    function testFuzz_OfferFeeAndRoyaltyCreditsConserveEscrow(uint96 rawAmount, uint16 rawFeeBps, uint96 rawRoyaltyBps)
        public
    {
        uint256 amount = bound(uint256(rawAmount), 1, 10 ether);
        uint96 feeBps = uint96(bound(uint256(rawFeeBps), 0, 500));
        uint96 royaltyBps = uint96(bound(uint256(rawRoyaltyBps), 0, 10_000));
        market.setFee(feeBps);
        vm.mockCall(
            address(art),
            abi.encodeWithSelector(IERC2981.royaltyInfo.selector, 1, amount),
            abi.encode(artist, amount * royaltyBps / 10_000)
        );
        vm.deal(bidder, amount);
        vm.prank(bidder);
        uint256 id = market.makeOffer{ value: amount }(address(art), 1, uint64(block.timestamp + 1 days));
        vm.prank(seller);
        market.acceptOffer(id);

        uint256 fee = amount * feeBps / 10_000;
        uint256 royalty = amount * royaltyBps / 10_000;
        if (royalty > amount - fee) royalty = amount - fee;
        uint256 sellerAmount = amount - fee - royalty;
        assertEq(market.credits(treasury), fee);
        assertEq(market.credits(artist), royalty);
        assertEq(market.credits(seller), sellerAmount);
        assertEq(market.credits(treasury) + market.credits(artist) + market.credits(seller), amount);
        assertEq(address(market).balance, amount);
    }

    function test_OfferPaginationRejectsUnboundedPageSize() public {
        _offer();
        vm.expectRevert(PlucoMarketplace.OfferPageTooLarge.selector);
        market.getOffers(address(art), 1, 0, 101);
    }

    function test_EmergencyPauseBlocksNewOffersButKeepsRefundsAvailable() public {
        uint256 id = _offer();
        market.pause();
        vm.prank(bidder);
        vm.expectRevert();
        market.makeOffer{ value: OFFER }(address(art), 1, uint64(block.timestamp + 1 days));
        vm.prank(bidder);
        market.cancelOffer(id);
        assertEq(market.credits(bidder), OFFER);
        vm.prank(bidder);
        market.withdraw();
        assertEq(market.credits(bidder), 0);
        market.unpause();
    }

    function test_EmergencyPauseBlocksSettlementButNotSellerCancellation() public {
        vm.prank(seller);
        uint256 listingId = market.list(address(art), 1, OFFER);
        market.pause();
        vm.deal(bidder, OFFER);
        vm.prank(bidder);
        vm.expectRevert();
        market.buy{ value: OFFER }(listingId);
        vm.prank(seller);
        market.cancel(listingId);
        assertEq(art.ownerOf(1), seller);
        market.unpause();
    }

    function test_UnifiedMarketplaceReusesExistingRegistryWithoutReregistration() public {
        PlucoRegistry existingRegistry = new PlucoRegistry(address(this));
        PlucoCollection existingArt =
            new PlucoCollection("Existing PLUCO Collection", "OLD", 10, 0, 0, artist, artist, 750, treasury, 0);
        vm.prank(artist);
        existingArt.ownerMint(seller, "ipfs://existing");
        vm.prank(artist);
        existingRegistry.register(address(existingArt), "Existing PLUCO Collection", "Art", "");
        PlucoMarketplace unified = new PlucoMarketplace(address(this), address(existingRegistry), treasury, 250);
        vm.prank(seller);
        existingArt.setApprovalForAll(address(unified), true);
        vm.prank(seller);
        uint256 listingId = unified.list(address(existingArt), 1, OFFER);
        vm.deal(bidder, OFFER);
        vm.prank(bidder);
        unified.buy{ value: OFFER }(listingId);
        assertEq(existingArt.ownerOf(1), bidder);
    }
}
