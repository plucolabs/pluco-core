// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";
import { RecursiveOwnerMintReceiver } from "./helpers/RecursiveOwnerMintReceiver.sol";

contract CollectionOwnerMintRecursionTest is Test {
    address treasury = makeAddr("treasury");

    function _collection(RecursiveOwnerMintReceiver receiver) internal returns (PlucoCollection) {
        return new PlucoCollection(
            "Originals", "PLUCO", 3, 0.01 ether, 1, address(receiver), address(this), 750, treasury, 100
        );
    }

    function test_OwnerMintReceiverRecursionIsBlockedAndOuterMintSucceeds() public {
        RecursiveOwnerMintReceiver receiver = new RecursiveOwnerMintReceiver();
        PlucoCollection collection = _collection(receiver);
        receiver.configure(collection, true);
        receiver.mintOne();

        assertEq(collection.totalMinted(), 1);
        assertEq(receiver.callbackCount(), 1);
        assertEq(receiver.blockedCount(), 1);
        assertEq(collection.ownerOf(1), address(receiver));
    }

    function test_OwnerMintStillStopsAtSupplyAfterBlockedRecursion() public {
        RecursiveOwnerMintReceiver receiver = new RecursiveOwnerMintReceiver();
        PlucoCollection collection = _collection(receiver);
        receiver.configure(collection, true);
        receiver.mintOne();
        receiver.mintAgain();
        receiver.mintAgain();
        assertEq(collection.totalMinted(), 3);

        vm.expectRevert(PlucoCollection.SoldOut.selector);
        receiver.mintAgain();
    }
}
