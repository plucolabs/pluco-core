// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { IERC2981 } from "@openzeppelin/contracts/interfaces/IERC2981.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";
import { PlucoFactory } from "../src/PlucoFactory.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";

contract PlucoFactoryTest is Test {
    event CollectionCreated(address indexed collection, address indexed creator, string name, string symbol);

    PlucoRegistry internal registry;
    PlucoFactory internal factory;

    address internal creator = makeAddr("creator");
    address internal secondCreator = makeAddr("secondCreator");
    address internal treasury = makeAddr("treasury");
    address internal buyer = makeAddr("buyer");

    function setUp() public {
        registry = new PlucoRegistry(address(this));
        factory = new PlucoFactory(address(this), address(registry), treasury);
        registry.setRegistrar(address(factory), true);
    }

    function _createDefault() internal returns (PlucoCollection) {
        vm.prank(creator);
        return PlucoCollection(factory.create("Creator One", "ONE", 750, "ipfs://piece-1"));
    }

    function test_CreateDeploysRegistersAndMintsFirstPieceAtomically() public {
        assertEq(factory.collectionCount(), 0);

        vm.expectEmit(false, true, false, true, address(factory));
        emit CollectionCreated(address(0), creator, "Creator One", "ONE");
        PlucoCollection collection = _createDefault();

        assertEq(factory.collectionCount(), 1);
        assertEq(factory.collectionsByCreator(creator)[0], address(collection));
        assertEq(collection.owner(), creator);
        assertEq(collection.name(), "Creator One");
        assertEq(collection.symbol(), "ONE");
        assertEq(collection.maxSupply(), 200);
        assertEq(collection.totalMinted(), 1);
        assertEq(collection.totalSupply(), 1);
        assertEq(collection.ownerOf(1), creator);
        assertEq(collection.tokenURI(1), "ipfs://piece-1");
        assertEq(collection.treasury(), treasury);
        assertEq(collection.feeBps(), 250);

        // Registered in the same transaction, artist = creator.
        assertTrue(registry.isActive(address(collection)));
        assertEq(registry.artistOf(address(collection)), creator);
        assertEq(registry.collectionsByArtist(creator)[0], address(collection));
        PlucoRegistry.Collection memory item = registry.get(address(collection));
        assertEq(item.name, "Creator One");
        assertTrue(item.active);
    }

    function test_CreateWithFullTerms() public {
        vm.prank(creator);
        address created = factory.create(
            PlucoFactory.CreateParams({
                name: "Paid Drop",
                symbol: "PAID",
                category: "Digital Art",
                metadataURI: "ipfs://collection.json",
                maxSupply: 50,
                mintPrice: 0.05 ether,
                maxPerWallet: 2,
                royaltyBps: 1_000,
                firstTokenURI: ""
            })
        );
        PlucoCollection collection = PlucoCollection(created);
        assertEq(collection.maxSupply(), 50);
        assertEq(collection.mintPrice(), 0.05 ether);
        assertEq(collection.maxPerWallet(), 2);
        assertEq(collection.totalMinted(), 0);
        assertEq(collection.contractURI(), "ipfs://collection.json");
        // Royalty terms are recorded at launch; royaltyInfo reports them
        // once token 1 exists (unminted ids report zero).
        assertEq(collection.royaltyReceiver(), creator);
        assertEq(collection.royaltyBps(), 1_000);
        vm.prank(creator);
        collection.ownerMint(creator, "ipfs://piece-1");
        (address receiver, uint256 royalty) = IERC2981(created).royaltyInfo(1, 1 ether);
        assertEq(receiver, creator);
        assertEq(royalty, 0.1 ether);
        PlucoRegistry.Collection memory item = registry.get(created);
        assertEq(item.category, "Digital Art");
        assertEq(item.metadataURI, "ipfs://collection.json");

        // Creator opens the sale; public mint pays price and accrues the fee.
        vm.prank(creator);
        collection.setSaleOpen(true);
        vm.deal(buyer, 1 ether);
        vm.prank(buyer);
        uint256 tokenId = collection.mint{ value: 0.05 ether }("ipfs://piece-1");
        assertEq(collection.ownerOf(tokenId), buyer);
        assertEq(collection.credits(treasury), 0.05 ether * 250 / 10_000);
    }

    function test_CollectionsAreTrackedPerCreator() public {
        vm.prank(creator);
        address first = factory.create("First", "ONE", 500, "ipfs://one-1");
        vm.prank(creator);
        address second = factory.create("Second", "TWO", 500, "ipfs://two-1");
        vm.prank(secondCreator);
        address third = factory.create("Third", "THREE", 500, "ipfs://three-1");

        assertEq(factory.collectionCount(), 3);
        address[] memory byCreator = factory.collectionsByCreator(creator);
        assertEq(byCreator.length, 2);
        assertEq(byCreator[0], first);
        assertEq(byCreator[1], second);
        assertEq(factory.collectionsByCreator(secondCreator)[0], third);
        assertEq(registry.collectionCount(), 3);
        assertEq(registry.artistOf(third), secondCreator);
    }

    function test_CreateRevertsAtomicallyWhenFactoryIsNotRegistrar() public {
        PlucoFactory unauthorized = new PlucoFactory(address(this), address(registry), treasury);
        vm.prank(creator);
        vm.expectRevert(PlucoRegistry.NotRegistrar.selector);
        unauthorized.create("Nope", "NOPE", 500, "ipfs://piece-1");
        assertEq(unauthorized.collectionCount(), 0);
        assertEq(registry.collectionCount(), 0);
    }

    function test_RejectsEmptyName() public {
        vm.prank(creator);
        vm.expectRevert(PlucoFactory.EmptyName.selector);
        factory.create("", "ONE", 500, "ipfs://piece-1");
    }

    function test_RejectsEmptyFirstTokenURIOnDefaultCreate() public {
        vm.prank(creator);
        vm.expectRevert(PlucoCollection.EmptyTokenURI.selector);
        factory.create("No Art", "NONE", 500, "");
    }

    function test_RejectsRoyaltyAboveCap() public {
        vm.prank(creator);
        vm.expectRevert(PlucoCollection.RoyaltyTooHigh.selector);
        factory.create("Too High", "HIGH", 2_001, "ipfs://piece-1");
    }

    function test_CreatorOwnerMintsAndCapIsEnforced() public {
        PlucoCollection collection = _createDefault();
        vm.prank(creator);
        uint256 tokenId = collection.ownerMint(creator, "ipfs://piece-2");
        assertEq(tokenId, 2);
        assertEq(collection.ownerOf(2), creator);

        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, buyer));
        collection.ownerMint(buyer, "ipfs://piece-3");

        vm.startPrank(creator);
        for (uint256 i = 3; i <= 200; ++i) {
            collection.ownerMint(creator, string.concat("ipfs://piece-", vm.toString(i)));
        }
        assertEq(collection.totalMinted(), 200);
        vm.expectRevert(PlucoCollection.SoldOut.selector);
        collection.ownerMint(creator, "ipfs://piece-201");
        vm.stopPrank();
    }

    function test_OwnerMintBatchMintsInOrderAtomically() public {
        PlucoCollection collection = _createDefault();
        string[] memory uris = new string[](3);
        uris[0] = "ipfs://piece-2";
        uris[1] = "ipfs://piece-3";
        uris[2] = "ipfs://piece-4";
        vm.prank(creator);
        uint256 first = collection.ownerMintBatch(buyer, uris);
        assertEq(first, 2);
        assertEq(collection.ownerOf(4), buyer);
        assertEq(collection.tokenURI(3), "ipfs://piece-3");
        assertEq(collection.totalMinted(), 4);

        string[] memory empty = new string[](0);
        vm.prank(creator);
        vm.expectRevert(PlucoCollection.EmptyBatch.selector);
        collection.ownerMintBatch(buyer, empty);

        string[] memory tooMany = new string[](197);
        for (uint256 i; i < tooMany.length; ++i) tooMany[i] = "ipfs://x";
        vm.prank(creator);
        vm.expectRevert(PlucoCollection.SoldOut.selector);
        collection.ownerMintBatch(buyer, tooMany);
        assertEq(collection.totalMinted(), 4);
    }

    function test_RoyaltyDefaultsToCreator() public {
        PlucoCollection collection = _createDefault();
        (address receiver, uint256 royalty) = IERC2981(address(collection)).royaltyInfo(1, 1 ether);
        assertEq(receiver, creator);
        assertEq(royalty, 0.075 ether);
    }

    function test_FactoryAdminUpdatesApplyToNewCollectionsOnly() public {
        address nextTreasury = makeAddr("nextTreasury");
        factory.setTreasury(nextTreasury);
        factory.setFeeBps(500);
        PlucoCollection collection = _createDefault();
        assertEq(collection.treasury(), nextTreasury);
        assertEq(collection.feeBps(), 500);

        vm.expectRevert(PlucoFactory.FeeTooHigh.selector);
        factory.setFeeBps(1_001);
        vm.expectRevert(PlucoFactory.ZeroAddress.selector);
        factory.setTreasury(address(0));
        vm.prank(buyer);
        vm.expectRevert();
        factory.setFeeBps(0);
    }

    function test_FactoryConstructorGuards() public {
        vm.expectRevert(PlucoFactory.ZeroAddress.selector);
        new PlucoFactory(address(this), address(0), treasury);
        vm.expectRevert(PlucoFactory.InvalidRegistry.selector);
        new PlucoFactory(address(this), address(0x1234), treasury);
        vm.expectRevert(PlucoFactory.ZeroAddress.selector);
        new PlucoFactory(address(this), address(registry), address(0));
    }
}
