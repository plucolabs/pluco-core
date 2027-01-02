// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { IERC2981 } from "@openzeppelin/contracts/interfaces/IERC2981.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";

contract RejectingTreasury {
    receive() external payable {
        revert("reject ether");
    }
}

contract PlucoCollectionTest is Test {
    event ContractURIUpdated(string uri);

    PlucoCollection internal collection;
    address internal artist = makeAddr("artist");
    address internal buyer = makeAddr("buyer");
    address internal treasury = makeAddr("treasury");
    uint256 internal constant PRICE = 1 ether;

    function setUp() public {
        collection =
            new PlucoCollection("Pluco Originals", "PLUCO", 2, PRICE, 1, address(this), artist, 750, treasury, 250);
        vm.deal(buyer, 10 ether);
        collection.setSaleOpen(true);
    }

    function test_MintAccruesProtocolFeeWithoutCallingTreasury() public {
        RejectingTreasury rejectingTreasury = new RejectingTreasury();
        PlucoCollection target = new PlucoCollection(
            "Pluco Originals", "PLUCO", 2, PRICE, 1, address(this), artist, 750, address(rejectingTreasury), 250
        );
        target.setSaleOpen(true);

        vm.prank(buyer);
        target.mint{ value: PRICE }("ipfs://piece-1");

        assertEq(target.ownerOf(1), buyer);
        assertEq(target.credits(address(rejectingTreasury)), 0.025 ether);
        assertEq(target.proceedsBalance(), 0.975 ether);
        assertEq(address(rejectingTreasury).balance, 0);
    }

    function test_WithdrawPaysAccruedFeeAndClearsCredit() public {
        vm.prank(buyer);
        collection.mint{ value: PRICE }("ipfs://piece-1");

        uint256 beforeBalance = treasury.balance;
        vm.prank(treasury);
        collection.withdraw();

        assertEq(treasury.balance - beforeBalance, 0.025 ether);
        assertEq(collection.credits(treasury), 0);
    }

    function test_RevertWhen_TreasuryIsZeroAtConstruction() public {
        vm.expectRevert(PlucoCollection.ZeroAddress.selector);
        new PlucoCollection("Pluco Originals", "PLUCO", 2, PRICE, 1, address(this), artist, 750, address(0), 250);
    }

    function test_RevertWhen_NameOrSymbolIsEmpty() public {
        vm.expectRevert(PlucoCollection.EmptyName.selector);
        new PlucoCollection("", "PLUCO", 2, PRICE, 1, address(this), artist, 750, treasury, 250);
        vm.expectRevert(PlucoCollection.EmptySymbol.selector);
        new PlucoCollection("Pluco Originals", "", 2, PRICE, 1, address(this), artist, 750, treasury, 250);
    }

    function test_FeeTermsAreImmutableForTheCreatorOwner() public {
        // The collection owner is the creator: there is deliberately no
        // setTreasury/setFeeBps, so the protocol fee cannot be zeroed or
        // redirected after launch. Terms only change via a new collection.
        assertEq(collection.treasury(), treasury);
        assertEq(collection.feeBps(), 250);
        collection.transferOwnership(artist);
        vm.prank(buyer);
        collection.mint{ value: PRICE }("ipfs://piece-1");
        assertEq(collection.credits(treasury), 0.025 ether);
        assertEq(collection.credits(artist), 0);
    }

    function test_RevertWhen_MintingBeforeSaleOpens() public {
        collection.setSaleOpen(false);
        vm.prank(buyer);
        vm.expectRevert(PlucoCollection.SaleClosed.selector);
        collection.mint{ value: PRICE }("ipfs://piece-1");
    }

    function test_RevertWhen_MintPriceIsIncorrect() public {
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(PlucoCollection.WrongPrice.selector, PRICE, PRICE / 2));
        collection.mint{ value: PRICE / 2 }("ipfs://piece-1");
    }

    function test_RevertWhen_WalletExceedsMintLimit() public {
        vm.startPrank(buyer);
        collection.mint{ value: PRICE }("ipfs://piece-1");
        vm.expectRevert(abi.encodeWithSelector(PlucoCollection.WalletLimit.selector, 1));
        collection.mint{ value: PRICE }("ipfs://piece-2");
        vm.stopPrank();
    }

    function test_ProvenanceCanBeCommittedOnlyOnce() public {
        collection.setProvenance("sha256:artwork-manifest");
        assertEq(collection.provenance(), "sha256:artwork-manifest");
        assertTrue(collection.provenanceFrozen());

        vm.expectRevert(PlucoCollection.ProvenanceAlreadyCommitted.selector);
        collection.setProvenance("sha256:replacement");
    }

    function test_RevertWhen_EmptyProvenanceIsCommitted() public {
        vm.expectRevert(PlucoCollection.EmptyProvenance.selector);
        collection.setProvenance("");
    }

    function test_OwnerCanWithdrawPrimaryMintProceeds() public {
        vm.prank(buyer);
        collection.mint{ value: PRICE }("ipfs://piece-1");

        uint256 beforeBalance = artist.balance;
        collection.withdrawProceeds(payable(artist));

        assertEq(artist.balance - beforeBalance, 0.975 ether);
        assertEq(collection.proceedsBalance(), 0);
    }

    function test_RevertWhen_ProceedsRecipientIsZero() public {
        vm.prank(buyer);
        collection.mint{ value: PRICE }("ipfs://piece-1");

        vm.expectRevert(PlucoCollection.ZeroAddress.selector);
        collection.withdrawProceeds(payable(address(0)));
    }

    function test_RevertWhen_NonOwnerWithdrawsProceeds() public {
        vm.prank(buyer);
        collection.mint{ value: PRICE }("ipfs://piece-1");

        vm.prank(buyer);
        vm.expectRevert();
        collection.withdrawProceeds(payable(buyer));
    }

    function test_RevertWhen_ProceedsRecipientRejectsEtherWithoutLosingAccounting() public {
        vm.prank(buyer);
        collection.mint{ value: PRICE }("ipfs://piece-1");
        RejectingTreasury rejectingRecipient = new RejectingTreasury();

        vm.expectRevert(PlucoCollection.TransferFailed.selector);
        collection.withdrawProceeds(payable(address(rejectingRecipient)));

        assertEq(collection.proceedsBalance(), 0.975 ether);
    }

    function test_RoyaltyAndInterfaceRemainEip2981Compatible() public {
        collection.ownerMint(buyer, "ipfs://piece-1");
        (address receiver, uint256 royalty) = IERC2981(address(collection)).royaltyInfo(1, PRICE);
        assertEq(receiver, artist);
        assertEq(royalty, 0.075 ether);
        assertTrue(collection.supportsInterface(type(IERC2981).interfaceId));
    }

    function test_ContractURIDefaultsToEmpty() public view {
        assertEq(collection.contractURI(), "");
    }

    function test_OwnerCanSetContractURI() public {
        collection.setContractURI("ipfs://collection-metadata");
        assertEq(collection.contractURI(), "ipfs://collection-metadata");
    }

    function test_SetContractURIEmitsEvent() public {
        vm.expectEmit(false, false, false, true, address(collection));
        emit ContractURIUpdated("ipfs://collection-metadata");
        collection.setContractURI("ipfs://collection-metadata");
    }

    function test_RevertWhen_NonOwnerSetsContractURI() public {
        vm.prank(buyer);
        vm.expectRevert(); // OwnableUnauthorizedAccount
        collection.setContractURI("ipfs://collection-metadata");
        assertEq(collection.contractURI(), "");
    }

    function test_OwnerMintRequiresNonzeroRecipientAndDoesNotChargePayment() public {
        collection.ownerMint(buyer, "ipfs://reserved");
        assertEq(collection.ownerOf(1), buyer);

        vm.expectRevert(PlucoCollection.ZeroAddress.selector);
        collection.ownerMint(address(0), "ipfs://invalid");
    }

    function test_RevertWhen_SoldOut() public {
        address buyer2 = makeAddr("buyer2");
        address buyer3 = makeAddr("buyer3");
        vm.deal(buyer2, PRICE);
        vm.deal(buyer3, PRICE);

        vm.prank(buyer);
        collection.mint{ value: PRICE }("ipfs://piece-1");
        vm.prank(buyer2);
        collection.mint{ value: PRICE }("ipfs://piece-2");
        assertEq(collection.totalMinted(), 2);

        vm.prank(buyer3);
        vm.expectRevert(PlucoCollection.SoldOut.selector);
        collection.mint{ value: PRICE }("ipfs://piece-3");
    }

    function test_OwnerMintStopsAtSoldOut() public {
        collection.ownerMint(buyer, "ipfs://piece-1");
        collection.ownerMint(buyer, "ipfs://piece-2");
        assertEq(collection.totalMinted(), 2);
        vm.expectRevert(PlucoCollection.SoldOut.selector);
        collection.ownerMint(buyer, "ipfs://piece-3");
    }

    function test_OwnerMintDoesNotUseWalletLimit() public {
        collection.ownerMint(buyer, "ipfs://piece-1");
        assertEq(collection.mintedBy(buyer), 0);
        assertEq(collection.totalMinted(), 1);

        vm.prank(buyer);
        collection.mint{ value: PRICE }("ipfs://piece-2");
        assertEq(collection.mintedBy(buyer), 1);
        assertEq(collection.totalMinted(), 2);
    }

    function test_RevertWhen_NonOwnerSetsSaleOpen() public {
        vm.prank(buyer);
        vm.expectRevert();
        collection.setSaleOpen(false);
    }

    function test_ConstructorFeeAppliesToMint() public {
        PlucoCollection target =
            new PlucoCollection("Pluco Originals", "PLUCO", 2, PRICE, 1, address(this), artist, 750, treasury, 500);
        target.setSaleOpen(true);
        assertEq(target.feeBps(), 500);

        vm.prank(buyer);
        target.mint{ value: PRICE }("ipfs://piece-1");
        assertEq(target.credits(treasury), 0.05 ether);
        assertEq(target.proceedsBalance(), 0.95 ether);
    }

    function test_ConstructorTreasuryReceivesFeeCredits() public {
        address nextTreasury = makeAddr("nextTreasury");
        PlucoCollection target = new PlucoCollection(
            "Pluco Originals", "PLUCO", 2, PRICE, 1, address(this), artist, 750, nextTreasury, 250
        );
        target.setSaleOpen(true);
        assertEq(target.treasury(), nextTreasury);

        vm.prank(buyer);
        target.mint{ value: PRICE }("ipfs://piece-1");
        assertEq(target.credits(nextTreasury), 0.025 ether);
        assertEq(target.credits(treasury), 0);
    }

    function test_RevertWhen_WithdrawingWithNoCredit() public {
        vm.prank(buyer);
        vm.expectRevert(PlucoCollection.NothingToWithdraw.selector);
        collection.withdraw();
    }

    function test_RevertWhen_WithdrawingZeroProceeds() public {
        vm.expectRevert(PlucoCollection.NothingToWithdraw.selector);
        collection.withdrawProceeds(payable(artist));
    }

    function test_SetDefaultRoyaltyUpdatesReceiverAndAmount() public {
        address newReceiver = makeAddr("newReceiver");
        collection.ownerMint(buyer, "ipfs://piece-1");
        collection.setDefaultRoyalty(newReceiver, 1_000);
        (address receiver, uint256 royalty) = IERC2981(address(collection)).royaltyInfo(1, PRICE);
        assertEq(receiver, newReceiver);
        assertEq(royalty, 0.1 ether);
    }

    function test_ZeroMaxPerWalletMeansMaxSupply() public {
        PlucoCollection unlimited = new PlucoCollection("U", "U", 3, 0, 0, address(this), artist, 750, treasury, 0);
        assertEq(unlimited.maxPerWallet(), 3);
    }

    function test_ConstructorTermsAndRoyaltyCap() public {
        assertEq(collection.maxSupply(), 2);
        assertEq(collection.mintPrice(), PRICE);
        assertEq(collection.maxPerWallet(), 1);
        assertEq(collection.treasury(), treasury);
        assertEq(collection.feeBps(), 250);
        vm.expectRevert(PlucoCollection.BadSupply.selector);
        new PlucoCollection("Z", "Z", 0, PRICE, 1, address(this), artist, 750, treasury, 0);
        vm.expectRevert(PlucoCollection.FeeTooHigh.selector);
        new PlucoCollection("Z", "Z", 1, PRICE, 1, address(this), artist, 750, treasury, 1_001);
        vm.expectRevert(PlucoCollection.RoyaltyTooHigh.selector);
        new PlucoCollection("Z", "Z", 1, PRICE, 1, address(this), artist, 2_001, treasury, 0);
        vm.expectRevert(PlucoCollection.RoyaltyTooHigh.selector);
        collection.setDefaultRoyalty(artist, 2_001);
    }

    function test_EmptyTokenURIRevertsForMintAndOwnerMint() public {
        vm.prank(buyer);
        vm.expectRevert(PlucoCollection.EmptyTokenURI.selector);
        collection.mint{ value: PRICE }("");
        vm.expectRevert(PlucoCollection.EmptyTokenURI.selector);
        collection.ownerMint(buyer, "");
    }

    function test_RevertWhen_TokenURIMissing() public {
        vm.expectRevert();
        collection.tokenURI(99);
    }

    function test_ContractURIDefaultsEmptyAndOwnerSetsIt() public {
        assertEq(collection.contractURI(), "");
        collection.setContractURI("ipfs://collection.json");
        assertEq(collection.contractURI(), "ipfs://collection.json");
        vm.prank(buyer);
        vm.expectRevert();
        collection.setContractURI("ipfs://attacker.json");
    }
}
