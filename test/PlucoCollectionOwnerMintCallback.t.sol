// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";
import { CollectionOwnerMintCallbackProbe } from "./helpers/CollectionOwnerMintCallbackProbe.sol";

contract CollectionOwnerMintCallbackTest is Test {
    function test_OwnerMintCallbackCannotReenterOwnerMint() public {
        CollectionOwnerMintCallbackProbe probe = new CollectionOwnerMintCallbackProbe();

        probe.mintWithCallback();

        PlucoCollection collection = probe.collection();
        assertTrue(probe.recursiveCallMade());
        assertTrue(probe.recursiveCallBlocked());
        assertEq(collection.totalMinted(), 1);
        assertEq(collection.ownerOf(1), address(probe));
        // The URI is already set when the receiver callback runs.
        assertEq(probe.uriSeenInCallback(), "ipfs://outer");
        assertEq(collection.tokenURI(1), "ipfs://outer");
    }
}
