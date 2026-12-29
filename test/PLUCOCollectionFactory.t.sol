// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {PLUCOCollection} from "../src/PLUCOCollection.sol";
import {PLUCOCollectionFactory} from "../src/PLUCOCollectionFactory.sol";

contract PLUCOCollectionFactoryTest is Test {
    event CollectionCreated(address indexed collection, address indexed creator, string name, string symbol);

    PLUCOCollectionFactory internal factory;

    address internal creator = makeAddr("creator");
    address internal secondCreator = makeAddr("secondCreator");

    function setUp() public {
        factory = new PLUCOCollectionFactory();
    }

    function test_CreateEmitsEventAndStartsEmpty() public {
        assertEq(factory.collectionCount(), 0);

        vm.expectEmit(false, false, false, true, address(factory));
        emit CollectionCreated(address(0), creator, "Creator One", "ONE");
        vm.prank(creator);
        address created = factory.create("Creator One", "ONE", 750, "ipfs://piece-1");

        assertTrue(created != address(0));
        assertEq(factory.collectionCount(), 1);
        assertEq(PLUCOCollection(created).owner(), creator);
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

        address[] memory bySecond = factory.collectionsByCreator(secondCreator);
        assertEq(bySecond.length, 1);
        assertEq(bySecond[0], third);

        assertEq(PLUCOCollection(third).owner(), secondCreator);
    }

    function test_RejectsEmptyName() public {
        vm.prank(creator);
        vm.expectRevert(PLUCOCollectionFactory.EmptyName.selector);
        factory.create("", "ONE", 500, "ipfs://piece-1");
    }

    function test_RejectsEmptyFirstTokenURI() public {
        vm.prank(creator);
        vm.expectRevert(PLUCOCollection.EmptyTokenURI.selector);
        factory.create("No Art", "NONE", 500, "");
    }

    function test_RejectsRoyaltyAboveCap() public {
        vm.prank(creator);
        vm.expectRevert(PLUCOCollection.RoyaltyTooHigh.selector);
        factory.create("Too High", "HIGH", 2001, "ipfs://piece-1");
    }
}
