// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";
import { CollectionOwnerMintCallbackProbe } from "./helpers/CollectionOwnerMintCallbackProbe.sol";

contract CollectionOwnerMintCallbackTest is Test {
    function test_OwnerMintCallbackCanInvokeNestedOwnerMint() public {
        CollectionOwnerMintCallbackProbe probe = new CollectionOwnerMintCallbackProbe();

        probe.mintWithCallback();

        PlucoCollection collection = probe.collection();
        assertTrue(probe.recursiveCallMade());
        assertEq(collection.totalMinted(), 2);
        assertEq(collection.ownerOf(1), address(probe));
        assertEq(collection.ownerOf(2), address(probe));
    }
}
