// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";
import { PlucoMarketplace } from "../src/PlucoMarketplace.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";
import { PlucoStorefront } from "../src/PlucoStorefront.sol";

/// @notice Registered ERC-721 whose ownerOf reports the zero address
///         (nonexistent token) instead of reverting.
contract ZeroOwnerCollection {
    address public owner;

    constructor(address owner_) {
        owner = owner_;
    }

    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x01ffc9a7 || id == 0x80ac58cd || id == 0x5b5e139f;
    }

    function ownerOf(uint256) external pure returns (address) {
        return address(0);
    }
}

contract PlucoComb20270102Test is Test {
    event CollectionNameCategoryUpdated(address indexed collection, string name, string category);
    event CollectionMetadataUpdated(address indexed collection, string metadataURI);
    event ContractURIUpdated(string uri);

    address internal artist = makeAddr("artist");
    address internal buyer = makeAddr("buyer");
    address internal treasury = makeAddr("treasury");

    function _collection() internal returns (PlucoCollection) {
        return new PlucoCollection("Originals", "PLUCO", 10, 0, 0, address(this), artist, 750, treasury, 250);
    }

    function test_CollectionRoyaltyZeroForUnmintedAndExactForMinted() public {
        PlucoCollection collection = _collection();
        (address receiver, uint256 royalty) = collection.royaltyInfo(1, 1 ether);
        assertEq(receiver, address(0));
        assertEq(royalty, 0);
        (receiver, royalty) = collection.royaltyInfo(0, 1 ether);
        assertEq(receiver, address(0));
        assertEq(royalty, 0);

        collection.ownerMint(buyer, "ipfs://piece-1");
        (receiver, royalty) = collection.royaltyInfo(1, 1 ether);
        assertEq(receiver, artist);
        assertEq(royalty, 0.075 ether);
        // Still zero beyond the minted frontier.
        (receiver, royalty) = collection.royaltyInfo(2, 1 ether);
        assertEq(receiver, address(0));
        assertEq(royalty, 0);
    }

    function test_CollectionRoyaltyHugeSalePriceDoesNotOverflow() public {
        PlucoCollection collection = _collection();
        collection.ownerMint(buyer, "ipfs://piece-1");
        uint256 huge = type(uint256).max;
        (, uint256 royalty) = collection.royaltyInfo(1, huge);
        // 750 bps of max, computed without the base contract's overflow.
        assertEq(royalty, (huge / 10_000) * 750 + ((huge % 10_000) * 750) / 10_000);
    }

    function test_CollectionRoyaltyClearAndZeroReceiverGuards() public {
        PlucoCollection collection = _collection();
        collection.ownerMint(buyer, "ipfs://piece-1");

        vm.expectRevert(PlucoCollection.InvalidRoyaltyReceiver.selector);
        collection.setDefaultRoyalty(address(0), 750);

        collection.setDefaultRoyalty(address(0), 0);
        assertEq(collection.royaltyReceiver(), address(0));
        assertEq(collection.royaltyBps(), 0);
        (address receiver, uint256 royalty) = collection.royaltyInfo(1, 1 ether);
        assertEq(receiver, address(0));
        assertEq(royalty, 0);

        // Constructor: zero receiver is valid only with 0 bps.
        PlucoCollection noRoyalty =
            new PlucoCollection("Free", "FREE", 10, 0, 0, address(this), address(0), 0, treasury, 250);
        assertEq(noRoyalty.royaltyReceiver(), address(0));
        vm.expectRevert(PlucoCollection.InvalidRoyaltyReceiver.selector);
        new PlucoCollection("Bad", "BAD", 10, 0, 0, address(this), address(0), 750, treasury, 250);
    }

    function test_RegistrySetNameCategoryEmitsDedicatedEventAndGuards() public {
        PlucoRegistry registry = new PlucoRegistry(address(this));
        ZeroOwnerCollection fake = new ZeroOwnerCollection(artist);
        vm.prank(artist);
        registry.register(address(fake), "Old", "Art", "ipfs://meta");

        vm.prank(buyer);
        vm.expectRevert(PlucoRegistry.ArtistOnly.selector);
        registry.setNameCategory(address(fake), "New", "Photo");

        vm.prank(artist);
        vm.expectRevert(PlucoRegistry.EmptyName.selector);
        registry.setNameCategory(address(fake), "", "Photo");

        vm.expectEmit(true, false, false, true, address(registry));
        emit CollectionNameCategoryUpdated(address(fake), "New", "Photo");
        vm.expectEmit(true, false, false, true, address(registry));
        emit CollectionMetadataUpdated(address(fake), "ipfs://meta");
        vm.prank(artist);
        registry.setNameCategory(address(fake), "New", "Photo");

        PlucoRegistry.Collection memory item = registry.get(address(fake));
        assertEq(item.name, "New");
        assertEq(item.category, "Photo");
        assertEq(item.metadataURI, "ipfs://meta");
    }

    function test_StorefrontContractURI() public {
        PlucoStorefront storefront =
            new PlucoStorefront("PLUCO Storefront", "PLUCO", address(this), artist, treasury, 250, 750, 100, 10);
        assertEq(storefront.contractURI(), "");

        vm.expectEmit(false, false, false, true, address(storefront));
        emit ContractURIUpdated("ipfs://storefront.json");
        storefront.setContractURI("ipfs://storefront.json");
        assertEq(storefront.contractURI(), "ipfs://storefront.json");

        vm.prank(buyer);
        vm.expectRevert();
        storefront.setContractURI("ipfs://evil.json");

        string memory tooLong = new string(513);
        vm.expectRevert(PlucoStorefront.ContractURITooLong.selector);
        storefront.setContractURI(tooLong);
        assertEq(storefront.contractURI(), "ipfs://storefront.json");
    }

    function test_MarketplaceOfferOnNonexistentTokenReverts() public {
        PlucoRegistry registry = new PlucoRegistry(address(this));
        PlucoMarketplace market = new PlucoMarketplace(address(this), address(registry), treasury, 250);
        ZeroOwnerCollection fake = new ZeroOwnerCollection(artist);
        vm.prank(artist);
        registry.register(address(fake), "Fake", "Art", "");

        vm.deal(buyer, 1 ether);
        vm.prank(buyer);
        vm.expectRevert(PlucoMarketplace.NotOwnerOfToken.selector);
        market.makeOffer{ value: 0.1 ether }(address(fake), 1, uint64(block.timestamp + 1 days));
        assertEq(market.offerCount(), 0);
    }
}
