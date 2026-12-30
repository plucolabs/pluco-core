// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";
import { PlucoMarketplace } from "../src/PlucoMarketplace.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";

contract MarketplaceRegistryReplacementTest is Test {
    address internal artist = makeAddr("artist");
    address internal seller = makeAddr("seller");
    address internal buyer = makeAddr("buyer");
    address internal treasury = makeAddr("treasury");
    PlucoCollection internal art;
    PlucoRegistry internal registry;
    PlucoMarketplace internal market;
    uint256 internal constant PRICE = 1 ether;

    function setUp() public {
        registry = new PlucoRegistry(address(this));
        art = new PlucoCollection("Art", "ART", 5, 0, 0, artist, artist, 750, treasury, 0);
        market = new PlucoMarketplace(address(this), address(registry), treasury, 250);
        vm.prank(artist);
        art.ownerMint(seller, "ipfs://item");
        vm.prank(artist);
        registry.register(address(art), "Art", "Art", "");
        vm.prank(seller);
        art.setApprovalForAll(address(market), true);
        vm.deal(buyer, 5 ether);
    }

    function _list() internal returns (uint256 id) {
        vm.prank(seller);
        id = market.list(address(art), 1, PRICE);
    }

    function test_ReplacementRegistryWithoutCollectionDisablesSale() public {
        uint256 id = _list();
        PlucoRegistry replacement = new PlucoRegistry(address(this));
        market.setRegistry(address(replacement));
        vm.prank(buyer);
        vm.expectRevert(PlucoMarketplace.NotRegistered.selector);
        market.buy{ value: PRICE }(id);
        assertEq(art.ownerOf(1), seller);
    }

    function test_ReplacementRegistryRegistrationRestoresSale() public {
        uint256 id = _list();
        PlucoRegistry replacement = new PlucoRegistry(address(this));
        vm.prank(artist);
        replacement.register(address(art), "Art", "Art", "");
        market.setRegistry(address(replacement));
        vm.prank(buyer);
        market.buy{ value: PRICE }(id);
        assertEq(art.ownerOf(1), buyer);
        assertEq(market.credits(artist), 75000000000000000);
    }

    function test_InactiveCollectionInReplacementRegistryBlocksPurchase() public {
        uint256 id = _list();
        PlucoRegistry replacement = new PlucoRegistry(address(this));
        vm.prank(artist);
        replacement.register(address(art), "Art", "Art", "");
        vm.prank(artist);
        replacement.setActive(address(art), false);
        market.setRegistry(address(replacement));
        vm.prank(buyer);
        vm.expectRevert(PlucoMarketplace.NotRegistered.selector);
        market.buy{ value: PRICE }(id);
    }

    function test_ChangingRegistryBackRestoresOriginalRegistryEligibility() public {
        uint256 id = _list();
        PlucoRegistry replacement = new PlucoRegistry(address(this));
        market.setRegistry(address(replacement));
        market.setRegistry(address(registry));
        vm.prank(buyer);
        market.buy{ value: PRICE }(id);
        assertEq(art.ownerOf(1), buyer);
    }
}
