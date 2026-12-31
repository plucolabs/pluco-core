// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { IERC721Receiver } from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import { PlucoCollection } from "../../src/PlucoCollection.sol";

/// @notice Owner-recipient that tries to reenter `ownerMint` from the mint
///         callback and records whether the nested call was blocked. Also
///         records the token URI observed inside the callback.
contract CollectionOwnerMintCallbackProbe is IERC721Receiver {
    PlucoCollection public collection;
    bool public recursiveCallMade;
    bool public recursiveCallBlocked;
    string public uriSeenInCallback;

    constructor() {
        collection = new PlucoCollection(
            "Pluco Originals", "PLUCO", 3, 1 ether, 1, address(this), address(0xA11CE), 750, address(0xB0B), 250
        );
    }

    function mintWithCallback() external {
        collection.ownerMint(address(this), "ipfs://outer");
    }

    function onERC721Received(address, address, uint256 tokenId, bytes calldata) external returns (bytes4) {
        uriSeenInCallback = collection.tokenURI(tokenId);
        if (!recursiveCallMade) {
            recursiveCallMade = true;
            try collection.ownerMint(address(this), "ipfs://nested") {
                recursiveCallBlocked = false;
            } catch {
                recursiveCallBlocked = true;
            }
        }
        return IERC721Receiver.onERC721Received.selector;
    }
}
