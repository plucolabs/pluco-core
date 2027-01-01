// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { Vm } from "forge-std/Vm.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";
import { PlucoFactory } from "../src/PlucoFactory.sol";
import { PlucoMarketplace } from "../src/PlucoMarketplace.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";
import { PlucoStorefront } from "../src/PlucoStorefront.sol";

contract PlucoImprove20270101Test is Test {
    PlucoRegistry internal registry;
    PlucoMarketplace internal market;
    PlucoFactory internal factory;
    PlucoCollection internal art;
    address internal artist = makeAddr("artist");
    address internal seller = makeAddr("seller");
    address internal buyer = makeAddr("buyer");
    address internal treasury = makeAddr("treasury");

    function setUp() public {
        registry = new PlucoRegistry(address(this));
        market = new PlucoMarketplace(address(this), address(registry), treasury, 250);
        factory = new PlucoFactory(address(this), address(registry), treasury);
        registry.setRegistrar(address(factory), true);
        art = new PlucoCollection("Originals", "PLUCO", 10, 0, 0, artist, artist, 750, treasury, 0);
        vm.prank(artist);
        art.ownerMint(seller, "ipfs://piece-1");
        vm.prank(artist);
        registry.register(address(art), "Originals", "Art", "");
        vm.prank(seller);
        art.setApprovalForAll(address(market), true);
        vm.deal(buyer, 10 ether);
    }

    function _list() internal returns (uint256) {
        vm.prank(seller);
        return market.list(address(art), 1, 1 ether);
    }

    function test_GuardedBuyRevertsAboveMaxPrice() public {
        uint256 id = _list();
        vm.prank(seller);
        market.updatePrice(id, 2 ether);
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(PlucoMarketplace.PriceAboveMax.selector, 2 ether, 1 ether));
        market.buy{ value: 2 ether }(id, 1 ether, address(0));
    }

    function test_GuardedBuyRevertsOnTokenMismatch() public {
        uint256 id = _list();
        vm.prank(buyer);
        vm.expectRevert(
            abi.encodeWithSelector(PlucoMarketplace.PaymentTokenMismatch.selector, address(0xBEEF), address(0))
        );
        market.buy{ value: 1 ether }(id, 1 ether, address(0xBEEF));
    }

    function test_GuardedBuySettlesAtSeenTerms() public {
        uint256 id = _list();
        vm.prank(buyer);
        market.buy{ value: 1 ether }(id, 1 ether, address(0));
        assertEq(art.ownerOf(1), buyer);
    }

    function test_RenounceDisabledEverywhere() public {
        vm.expectRevert(PlucoMarketplace.RenounceDisabled.selector);
        market.renounceOwnership();
        vm.expectRevert(PlucoRegistry.RenounceDisabled.selector);
        registry.renounceOwnership();
        vm.expectRevert(PlucoFactory.RenounceDisabled.selector);
        factory.renounceOwnership();
        vm.prank(artist);
        vm.expectRevert(PlucoCollection.RenounceDisabled.selector);
        art.renounceOwnership();
        PlucoStorefront store = new PlucoStorefront("S", "S", address(this), artist, treasury, 250, 750, 100, 10);
        vm.expectRevert(PlucoStorefront.RenounceDisabled.selector);
        store.renounceOwnership();
    }

    function test_RelistEmitsDelistedForPriorListing() public {
        uint256 first = _list();
        vm.recordLogs();
        vm.prank(seller);
        market.list(address(art), 1, 2 ether);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool saw;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == keccak256("Delisted(uint256)") && uint256(logs[i].topics[1]) == first) saw = true;
        }
        assertTrue(saw);
    }

    function test_WithdrawToSelfEmitsOnlyWithdrawnTo() public {
        uint256 id = _list();
        vm.prank(buyer);
        market.buy{ value: 1 ether }(id);
        vm.recordLogs();
        vm.prank(seller);
        market.withdrawTo(seller);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 withdrawn;
        uint256 withdrawnTo;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == keccak256("Withdrawn(address,uint256,address)")) withdrawn++;
            if (logs[i].topics[0] == keccak256("WithdrawnTo(address,address,uint256,address)")) withdrawnTo++;
        }
        assertEq(withdrawn, 0);
        assertEq(withdrawnTo, 1);
    }

    function test_StringBoundsEnforced() public {
        string memory longUri = new string(513);
        vm.prank(artist);
        vm.expectRevert(PlucoCollection.TokenURITooLong.selector);
        art.ownerMint(seller, longUri);
        vm.expectRevert(PlucoCollection.NameTooLong.selector);
        new PlucoCollection(new string(129), "S", 10, 0, 0, artist, artist, 0, treasury, 0);
        vm.expectRevert(PlucoCollection.SymbolTooLong.selector);
        new PlucoCollection("N", new string(33), 10, 0, 0, artist, artist, 0, treasury, 0);
    }

    function test_SimpleLaunchDefaultsPerWalletCapAndCollectionsPage() public {
        vm.prank(artist);
        address created = factory.create("Launch", "LCH", 500, "ipfs://first");
        assertEq(PlucoCollection(created).maxPerWallet(), factory.DEFAULT_MAX_PER_WALLET());
        address[] memory page = factory.collectionsPage(0, 100);
        assertEq(page.length, 1);
        assertEq(page[0], created);
        vm.expectRevert(PlucoFactory.PageTooLarge.selector);
        factory.collectionsPage(0, 101);
    }

    function test_GetOffersLimitCheckedBeforeOffset() public {
        vm.expectRevert(PlucoMarketplace.OfferPageTooLarge.selector);
        market.getOffers(address(art), 1, 999, 101);
    }
}
