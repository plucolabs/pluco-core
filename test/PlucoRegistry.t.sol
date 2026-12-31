// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";

contract RegistryOwnableCollection {
    address public owner;

    constructor(address owner_) {
        owner = owner_;
    }

    function transferOwnership(address nextOwner) external {
        require(msg.sender == owner, "not owner");
        owner = nextOwner;
    }

    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x01ffc9a7 || id == 0x80ac58cd || id == 0x5b5e139f;
    }
}

contract RegistryOwnerlessCollection {
    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x01ffc9a7 || id == 0x80ac58cd || id == 0x5b5e139f;
    }
}

contract RegistryMalformedOwnerCollection {
    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x01ffc9a7 || id == 0x80ac58cd || id == 0x5b5e139f;
    }

    fallback() external {
        assembly {
            mstore(0, 1)
            return(0, 1)
        }
    }
}

contract RegistryWrongInterfaceCollection {
    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x01ffc9a7 || id == 0x80ac58cd;
    }

    function owner() external view returns (address) {
        return msg.sender;
    }
}

contract RegistryNotERC721Collection {
    function supportsInterface(bytes4 id) external pure returns (bool) {
        return id == 0x01ffc9a7;
    }

    function owner() external pure returns (address) {
        return address(0);
    }
}

contract PlucoRegistryTest is Test {
    PlucoRegistry internal registry;
    address internal artist = makeAddr("artist");
    address internal stranger = makeAddr("stranger");
    RegistryOwnableCollection internal collection;

    function setUp() public {
        registry = new PlucoRegistry(address(this));
        collection = new RegistryOwnableCollection(artist);
    }

    function _register() internal {
        vm.prank(artist);
        registry.register(address(collection), "Verified collection", "Digital Art", "ipfs://collection");
    }

    function test_RegistrationRequiresCurrentCollectionArtist() public {
        vm.prank(stranger);
        vm.expectRevert(PlucoRegistry.ArtistOnly.selector);
        registry.register(address(collection), "Collection", "Art", "");
    }

    function test_RegistrationRecordsArtistAndMetadata() public {
        _register();
        PlucoRegistry.Collection memory item = registry.get(address(collection));
        assertEq(item.collection, address(collection));
        assertEq(item.artist, artist);
        assertEq(item.name, "Verified collection");
        assertEq(item.metadataURI, "ipfs://collection");
        assertTrue(item.active);
        assertEq(registry.artistOf(address(collection)), artist);
        assertTrue(registry.isRegistered(address(collection)));
        assertTrue(registry.isActive(address(collection)));
    }

    function test_RejectsOwnerlessCollectionInsteadOfInventingArtistAttribution() public {
        RegistryOwnerlessCollection ownerless = new RegistryOwnerlessCollection();
        vm.prank(stranger);
        vm.expectRevert(PlucoRegistry.InvalidOwnershipResponse.selector);
        registry.register(address(ownerless), "Community", "Art", "");
    }

    function test_RejectsMalformedOwnerResponse() public {
        RegistryMalformedOwnerCollection malformed = new RegistryMalformedOwnerCollection();
        vm.prank(stranger);
        vm.expectRevert(PlucoRegistry.InvalidOwnershipResponse.selector);
        registry.register(address(malformed), "Malformed", "Art", "");
    }

    function test_RejectsCollectionWithoutMetadataInterface() public {
        RegistryWrongInterfaceCollection wrong = new RegistryWrongInterfaceCollection();
        vm.prank(address(wrong));
        vm.expectRevert(PlucoRegistry.NotERC721Metadata.selector);
        registry.register(address(wrong), "No metadata", "Art", "");
    }

    function test_RejectsEOAAndZeroAddress() public {
        vm.prank(artist);
        vm.expectRevert(PlucoRegistry.NotContract.selector);
        registry.register(artist, "EOA", "Art", "");
        vm.prank(artist);
        vm.expectRevert(PlucoRegistry.ZeroAddress.selector);
        registry.register(address(0), "Zero", "Art", "");
    }

    function test_OnlyRecordedArtistCanUpdateMetadataOrStatus() public {
        _register();
        vm.prank(stranger);
        vm.expectRevert(PlucoRegistry.ArtistOnly.selector);
        registry.setMetadataURI(address(collection), "ipfs://attacker");
        vm.prank(stranger);
        vm.expectRevert(PlucoRegistry.ArtistOnly.selector);
        registry.setActive(address(collection), false);
        vm.prank(artist);
        registry.setMetadataURI(address(collection), "ipfs://updated");
        assertEq(registry.get(address(collection)).metadataURI, "ipfs://updated");
    }

    function test_PreviousArtistLosesRegistryPrivilegesImmediatelyAfterOwnershipTransfer() public {
        _register();
        address nextArtist = makeAddr("nextArtist");
        vm.prank(artist);
        collection.transferOwnership(nextArtist);

        vm.prank(artist);
        vm.expectRevert(PlucoRegistry.ArtistOnly.selector);
        registry.setMetadataURI(address(collection), "ipfs://stale-owner");

        vm.prank(artist);
        vm.expectRevert(PlucoRegistry.ArtistOnly.selector);
        registry.setActive(address(collection), false);

        vm.prank(nextArtist);
        registry.setMetadataURI(address(collection), "ipfs://new-owner");
        assertEq(registry.get(address(collection)).metadataURI, "ipfs://new-owner");
        assertEq(registry.artistOf(address(collection)), artist);

        vm.prank(nextArtist);
        assertEq(registry.syncArtist(address(collection)), nextArtist);
        assertEq(registry.artistOf(address(collection)), nextArtist);
        assertEq(registry.collectionsByArtist(nextArtist).length, 1);
        assertEq(registry.collectionsByArtist(artist).length, 0);
    }

    function test_CurrentArtistCanChangeStatusBeforeArtistSnapshotSync() public {
        _register();
        address nextArtist = makeAddr("nextArtist");
        vm.prank(artist);
        collection.transferOwnership(nextArtist);

        vm.prank(nextArtist);
        registry.setActive(address(collection), false);
        assertFalse(registry.isActive(address(collection)));
    }

    function test_RegistryOwnerCanForceDelistButCannotRewriteArtist() public {
        _register();
        registry.forceDelist(address(collection));
        assertFalse(registry.isActive(address(collection)));
        assertEq(registry.artistOf(address(collection)), artist);
    }

    function test_DuplicateRegistrationReverts() public {
        _register();
        vm.prank(artist);
        vm.expectRevert(abi.encodeWithSelector(PlucoRegistry.AlreadyRegistered.selector, address(collection)));
        registry.register(address(collection), "Again", "Art", "");
    }

    function test_PageIsNewestFirstAndOverflowSafe() public {
        _register();
        RegistryOwnableCollection second = new RegistryOwnableCollection(artist);
        vm.prank(artist);
        registry.register(address(second), "Second", "Art", "");
        PlucoRegistry.Collection[] memory items = registry.page(0, 100);
        assertEq(items.length, 2);
        assertEq(items[0].collection, address(second));
        assertEq(items[1].collection, address(collection));
        assertEq(registry.page(type(uint256).max, 10).length, 0);
        vm.expectRevert(PlucoRegistry.PageTooLarge.selector);
        registry.page(0, 101);
    }

    function test_PageRespectsLimit() public {
        _register();
        RegistryOwnableCollection second = new RegistryOwnableCollection(artist);
        vm.prank(artist);
        registry.register(address(second), "Second", "Art", "");

        PlucoRegistry.Collection[] memory firstPage = registry.page(0, 1);
        assertEq(firstPage.length, 1);
        assertEq(firstPage[0].collection, address(second));

        PlucoRegistry.Collection[] memory secondPage = registry.page(1, 1);
        assertEq(secondPage.length, 1);
        assertEq(secondPage[0].collection, address(collection));
    }

    function test_RejectsEmptyName() public {
        vm.prank(artist);
        vm.expectRevert(PlucoRegistry.EmptyName.selector);
        registry.register(address(collection), "", "Art", "");
    }

    function test_RejectsCollectionWithoutERC721Interface() public {
        RegistryNotERC721Collection notNft = new RegistryNotERC721Collection();
        vm.prank(stranger);
        vm.expectRevert(PlucoRegistry.NotERC721.selector);
        registry.register(address(notNft), "Not NFT", "Art", "");
    }

    function test_RegistryOwnerCanChangeStatus() public {
        _register();
        registry.setActive(address(collection), false);
        assertFalse(registry.isActive(address(collection)));
        registry.setActive(address(collection), true);
        assertTrue(registry.isActive(address(collection)));
    }

    function test_ForceDelistIsOwnerOnly() public {
        _register();
        vm.prank(stranger);
        vm.expectRevert();
        registry.forceDelist(address(collection));
    }

    function test_SyncArtistIsNoOpWhenArtistUnchanged() public {
        _register();
        vm.prank(artist);
        address synced = registry.syncArtist(address(collection));
        assertEq(synced, artist);
        assertEq(registry.artistOf(address(collection)), artist);
        assertEq(registry.collectionsByArtist(artist).length, 1);
    }

    function test_CollectionsByArtistAndPageBeyondEnd() public {
        _register();
        RegistryOwnableCollection second = new RegistryOwnableCollection(artist);
        vm.prank(artist);
        registry.register(address(second), "Second", "Art", "");
        address[] memory mine = registry.collectionsByArtist(artist);
        assertEq(mine.length, 2);
        assertEq(mine[0], address(collection));
        assertEq(mine[1], address(second));
        assertEq(registry.page(2, 10).length, 0);
        assertEq(registry.collectionCount(), 2);
    }

    function test_UnknownCollectionReadsAndWrites() public {
        address unknown = makeAddr("unknown");
        assertFalse(registry.isActive(unknown));
        assertFalse(registry.isRegistered(unknown));
        assertEq(registry.artistOf(unknown), address(0));
        vm.expectRevert(abi.encodeWithSelector(PlucoRegistry.NotFound.selector, unknown));
        registry.setActive(unknown, false);
        vm.expectRevert(abi.encodeWithSelector(PlucoRegistry.NotFound.selector, unknown));
        registry.setMetadataURI(unknown, "ipfs://x");
        vm.expectRevert(abi.encodeWithSelector(PlucoRegistry.NotFound.selector, unknown));
        registry.forceDelist(unknown);
    }

    function test_RegistrarCanRegisterForArtistButNotForNonOwner() public {
        address registrar = makeAddr("registrar");
        registry.setRegistrar(registrar, true);
        assertTrue(registry.registrars(registrar));

        vm.prank(registrar);
        registry.registerFor(address(collection), artist, "Via Registrar", "Art", "");
        assertEq(registry.artistOf(address(collection)), artist);

        RegistryOwnableCollection second = new RegistryOwnableCollection(artist);
        vm.prank(registrar);
        vm.expectRevert(PlucoRegistry.ArtistOnly.selector);
        registry.registerFor(address(second), stranger, "Wrong Artist", "Art", "");

        registry.setRegistrar(registrar, false);
        vm.prank(registrar);
        vm.expectRevert(PlucoRegistry.NotRegistrar.selector);
        registry.registerFor(address(second), artist, "Revoked", "Art", "");
    }

    function test_SetRegistrarGuards() public {
        vm.expectRevert(PlucoRegistry.ZeroAddress.selector);
        registry.setRegistrar(address(0), true);
        vm.prank(stranger);
        vm.expectRevert();
        registry.setRegistrar(stranger, true);
    }
}
