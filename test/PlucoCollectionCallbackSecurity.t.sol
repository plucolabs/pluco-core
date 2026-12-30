// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { IERC721Receiver } from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";

contract CollectionReentrantMintReceiver is IERC721Receiver {
    PlucoCollection public collection;
    uint256 public price;
    bool public recursiveMintBlocked;

    constructor(PlucoCollection collection_, uint256 price_) {
        collection = collection_;
        price = price_;
    }

    function initiateMint() external payable {
        collection.mint{ value: price }("ipfs://callback-test");
    }

    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        try collection.mint{ value: price }("ipfs://recursive") {
            recursiveMintBlocked = false;
        } catch {
            recursiveMintBlocked = true;
        }
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract CollectionCallbackSecurityTest is Test {
    PlucoCollection internal collection;
    address internal royaltyReceiver = makeAddr("artist");
    address internal treasury = makeAddr("treasury");
    uint256 internal constant PRICE = 1 ether;

    function setUp() public {
        collection = new PlucoCollection(
            "Pluco Originals", "PLUCO", 5, PRICE, 5, address(this), royaltyReceiver, 750, treasury, 250
        );
        collection.setSaleOpen(true);
    }

    function test_PublicMintCallbackCannotRecursivelyMint() public {
        CollectionReentrantMintReceiver receiver = new CollectionReentrantMintReceiver(collection, PRICE);
        vm.deal(address(receiver), 2 * PRICE);

        receiver.initiateMint{ value: PRICE }();

        assertEq(collection.totalMinted(), 1);
        assertEq(collection.mintedBy(address(receiver)), 1);
        assertEq(collection.ownerOf(1), address(receiver));
        assertTrue(receiver.recursiveMintBlocked());
        assertEq(collection.proceedsBalance(), 0.975 ether);
        assertEq(collection.credits(treasury), 0.025 ether);
    }
}
