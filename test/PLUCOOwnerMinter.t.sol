// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {PLUCOCollection} from "../src/PLUCOCollection.sol";
import {PLUCOCollectionFactory} from "../src/PLUCOCollectionFactory.sol";
import {PLUCOOwnerMinter} from "../src/PLUCOOwnerMinter.sol";

contract PLUCOOwnerMinterTest is Test {
    event Minted(uint256 indexed tokenId, address indexed to, string tokenURI);

    PLUCOCollectionFactory internal factory;
    PLUCOCollection internal collection;
    PLUCOOwnerMinter internal minter;

    address internal creator = makeAddr("creator");
    address internal buyer = makeAddr("buyer");
    address internal newOwner = makeAddr("newOwner");

    function setUp() public {
        factory = new PLUCOCollectionFactory();

        vm.startPrank(creator);
        collection = PLUCOCollection(factory.create("Creator One", "ONE", 750, "ipfs://piece-1"));
        minter = new PLUCOOwnerMinter(collection, creator);
        collection.transferOwnership(address(minter));
        vm.stopPrank();
    }

    function _createCollection(string memory name_, string memory symbol_) internal returns (PLUCOCollection created) {
        vm.prank(creator);
        created = PLUCOCollection(factory.create(name_, symbol_, 750, "ipfs://piece-1"));
    }

    function test_MinterIsWiredToCollection() public view {
        assertEq(address(minter.collection()), address(collection));
        assertEq(minter.owner(), creator);
        assertEq(collection.owner(), address(minter));
        assertEq(minter.remaining(), 199);
    }

    function test_OwnerMintsToSelfByDefault() public {
        vm.expectEmit(true, true, false, true, address(minter));
        emit Minted(2, creator, "ipfs://piece-2");
        vm.prank(creator);
        uint256 tokenId = minter.mint("ipfs://piece-2", address(0));

        assertEq(tokenId, 2);
        assertEq(collection.ownerOf(2), creator);
        assertEq(collection.tokenURI(2), "ipfs://piece-2");
        assertEq(collection.totalSupply(), 2);
        assertEq(minter.remaining(), 198);
    }

    function test_OwnerMintsToChosenRecipient() public {
        vm.prank(creator);
        uint256 tokenId = minter.mint("ipfs://piece-2", buyer);

        assertEq(tokenId, 2);
        assertEq(collection.ownerOf(2), buyer);
        assertEq(collection.tokenURI(2), "ipfs://piece-2");
        assertEq(collection.totalSupply(), 2);
        assertEq(collection.balanceOf(address(minter)), 0);
    }

    function test_OwnerBatchMintsToSelfByDefault() public {
        vm.prank(creator);
        uint256 firstTokenId = minter.mintBatch(3, "ipfs://piece-", "", address(0));

        assertEq(firstTokenId, 2);
        assertEq(collection.totalSupply(), 4);
        assertEq(minter.remaining(), 196);
        for (uint256 id = 2; id <= 4; id++) {
            assertEq(collection.ownerOf(id), creator);
            assertEq(collection.tokenURI(id), string.concat("ipfs://piece-", vm.toString(id)));
        }
        assertEq(collection.balanceOf(address(minter)), 0);
    }

    function test_OwnerBatchMintsToChosenRecipient() public {
        vm.expectEmit(true, true, false, true, address(minter));
        emit Minted(2, buyer, "ipfs://piece-2.json");
        vm.prank(creator);
        uint256 firstTokenId = minter.mintBatch(2, "ipfs://piece-", ".json", buyer);

        assertEq(firstTokenId, 2);
        assertEq(collection.ownerOf(2), buyer);
        assertEq(collection.ownerOf(3), buyer);
        assertEq(collection.tokenURI(2), "ipfs://piece-2.json");
        assertEq(collection.tokenURI(3), "ipfs://piece-3.json");
        assertEq(collection.balanceOf(buyer), 2);
        assertEq(collection.balanceOf(address(minter)), 0);
    }

    function test_BatchContinuesNumberingAfterDirectCreatorMints() public {
        PLUCOCollection other = _createCollection("Numbered", "NUM");

        vm.startPrank(creator);
        other.mint("ipfs://piece-2");
        other.mint("ipfs://piece-3");
        PLUCOOwnerMinter otherMinter = new PLUCOOwnerMinter(other, creator);
        other.transferOwnership(address(otherMinter));
        vm.stopPrank();

        vm.prank(creator);
        uint256 firstTokenId = otherMinter.mintBatch(2, "ipfs://piece-", "", buyer);

        assertEq(firstTokenId, 4);
        assertEq(other.totalSupply(), 5);
        assertEq(other.ownerOf(1), creator);
        assertEq(other.ownerOf(4), buyer);
        assertEq(other.ownerOf(5), buyer);
        assertEq(other.tokenURI(4), "ipfs://piece-4");
        assertEq(other.tokenURI(5), "ipfs://piece-5");
    }

    function test_RevertWhen_NonOwnerMints() public {
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, buyer));
        minter.mint("ipfs://piece-2", address(0));
    }

    function test_RevertWhen_NonOwnerBatchMints() public {
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, buyer));
        minter.mintBatch(1, "ipfs://piece-", "", address(0));
    }

    function test_RevertWhen_NonOwnerTransfersCollectionOwnership() public {
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, buyer));
        minter.transferCollectionOwnership(buyer);
    }

    function test_RevertWhen_NonOwnerTransfersMinterOwnership() public {
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, buyer));
        minter.transferOwnership(buyer);
    }

    function test_RevertWhen_MintingBeforeCollectionHandoff() public {
        PLUCOCollection other = _createCollection("Not Handed Over", "NHO");
        PLUCOOwnerMinter otherMinter = new PLUCOOwnerMinter(other, creator);

        vm.prank(creator);
        vm.expectRevert(PLUCOOwnerMinter.NotCollectionOwner.selector);
        otherMinter.mint("ipfs://piece-2", address(0));

        vm.prank(creator);
        vm.expectRevert(PLUCOOwnerMinter.NotCollectionOwner.selector);
        otherMinter.mintBatch(2, "ipfs://piece-", "", address(0));
    }

    function test_RevertWhen_BatchExceedsCap() public {
        vm.startPrank(creator);
        minter.mintBatch(100, "ipfs://piece-", "", address(0));
        minter.mintBatch(99, "ipfs://piece-", "", address(0));
        vm.stopPrank();

        assertEq(collection.totalSupply(), 200);
        assertEq(minter.remaining(), 0);

        vm.prank(creator);
        vm.expectRevert(abi.encodeWithSelector(PLUCOOwnerMinter.BatchExceedsSupply.selector, 1, 0));
        minter.mintBatch(1, "ipfs://piece-", "", address(0));

        vm.prank(creator);
        vm.expectRevert(PLUCOCollection.SupplyCapReached.selector);
        minter.mint("ipfs://piece-201", address(0));
    }

    function test_RevertWhen_BatchWouldExceedCapPartway() public {
        vm.prank(creator);
        vm.expectRevert(abi.encodeWithSelector(PLUCOOwnerMinter.BatchExceedsSupply.selector, 200, 199));
        minter.mintBatch(200, "ipfs://piece-", "", address(0));

        assertEq(collection.totalSupply(), 1);
    }

    function test_RevertWhen_QuantityIsZero() public {
        vm.prank(creator);
        vm.expectRevert(PLUCOOwnerMinter.ZeroQuantity.selector);
        minter.mintBatch(0, "ipfs://piece-", "", address(0));
    }

    function test_RevertWhen_SingleURIEmpty() public {
        vm.prank(creator);
        vm.expectRevert(PLUCOCollection.EmptyTokenURI.selector);
        minter.mint("", address(0));
    }

    function test_MinterOwnerCanTransferControl() public {
        vm.prank(creator);
        minter.transferOwnership(newOwner);

        assertEq(minter.owner(), newOwner);
        assertEq(collection.owner(), address(minter));

        vm.prank(creator);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, creator));
        minter.mint("ipfs://piece-2", address(0));

        vm.prank(newOwner);
        uint256 tokenId = minter.mint("ipfs://piece-2", buyer);
        assertEq(tokenId, 2);
        assertEq(collection.ownerOf(2), buyer);
    }

    function test_OwnerTransfersCollectionOwnershipBack() public {
        vm.prank(creator);
        minter.transferCollectionOwnership(creator);

        assertEq(collection.owner(), creator);

        vm.prank(creator);
        vm.expectRevert(PLUCOOwnerMinter.NotCollectionOwner.selector);
        minter.mint("ipfs://piece-2", address(0));

        vm.prank(creator);
        uint256 tokenId = collection.mint("ipfs://piece-2");
        assertEq(tokenId, 2);
        assertEq(collection.ownerOf(2), creator);
    }

    function test_DirectCreatorMintRevertsWhileMinterOwnsCollection() public {
        assertEq(collection.owner(), address(minter));

        vm.prank(creator);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, creator));
        collection.mint("ipfs://piece-2");
    }

    function test_RevertWhen_ForeignTokenSentToMinter() public {
        vm.prank(buyer);
        vm.expectRevert(PLUCOOwnerMinter.UnexpectedCollection.selector);
        minter.onERC721Received(address(0), address(0), 1, bytes(""));
    }

    function test_RevertWhen_CollectionIsZeroAddress() public {
        vm.expectRevert(PLUCOOwnerMinter.ZeroAddress.selector);
        new PLUCOOwnerMinter(PLUCOCollection(address(0)), creator);
    }

    function test_RevertWhen_OwnerIsZeroAddress() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableInvalidOwner.selector, address(0)));
        new PLUCOOwnerMinter(collection, address(0));
    }
}
