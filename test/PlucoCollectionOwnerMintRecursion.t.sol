// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";
import { RecursiveOwnerMintReceiver } from "./helpers/RecursiveOwnerMintReceiver.sol";

contract CollectionOwnerMintRecursionTest is Test {
    address treasury = makeAddr("treasury");

    function test_OwnerMintReceiverCanRecursivelyMintWithinSupplyBoundary() public {
        RecursiveOwnerMintReceiver receiver = new RecursiveOwnerMintReceiver();
        PlucoCollection collection = new PlucoCollection(
            "Originals", "PLUCO", 3, 0.01 ether, 1, address(receiver), address(this), 750, treasury, 100
        );
        receiver.configure(collection, true);
        receiver.mintOne();

        assertEq(collection.totalMinted(), 3);
        assertEq(receiver.callbackCount(), 3);
        assertEq(collection.ownerOf(1), address(receiver));
        assertEq(collection.ownerOf(2), address(receiver));
        assertEq(collection.ownerOf(3), address(receiver));
    }

    function test_OwnerMintReceiverRecursionStopsAtSupplyAndFurtherMintReverts() public {
        RecursiveOwnerMintReceiver receiver = new RecursiveOwnerMintReceiver();
        PlucoCollection collection = new PlucoCollection(
            "Originals", "PLUCO", 3, 0.01 ether, 1, address(receiver), address(this), 750, treasury, 100
        );
        receiver.configure(collection, true);
        receiver.mintOne();

        vm.expectRevert(PlucoCollection.SoldOut.selector);
        receiver.mintAgain();
    }
}
