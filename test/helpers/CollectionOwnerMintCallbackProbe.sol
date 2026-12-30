// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { IERC721Receiver } from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import { PlucoCollection } from "../../src/PlucoCollection.sol";

contract CollectionOwnerMintCallbackProbe is IERC721Receiver {
    PlucoCollection public collection;
    bool public recursiveCallMade;

    constructor() {
        collection = new PlucoCollection(
            "Pluco Originals", "PLUCO", 3, 1 ether, 1, address(this), address(0xA11CE), 750, address(0xB0B), 250
        );
    }

    function mintWithCallback() external {
        collection.ownerMint(address(this), "ipfs://outer");
    }

    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        if (!recursiveCallMade) {
            recursiveCallMade = true;
            collection.ownerMint(address(this), "ipfs://nested");
        }
        return IERC721Receiver.onERC721Received.selector;
    }
}
