// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { IERC2981 } from "@openzeppelin/contracts/interfaces/IERC2981.sol";
import { PlucoRegistry } from "../src/PlucoRegistry.sol";
import { PlucoMarketplace } from "../src/PlucoMarketplace.sol";
import { PlucoCollection } from "../src/PlucoCollection.sol";

contract MarketplaceCreditConservationFuzzTest is Test {
    address artist = makeAddr("artist");
    address seller = makeAddr("seller");
    address buyer = makeAddr("buyer");
    address treasury = makeAddr("treasury");
    PlucoCollection art;
    PlucoRegistry registry;
    PlucoMarketplace market;

    function setUp() public {
        registry = new PlucoRegistry(address(this));
        art = new PlucoCollection("Art", "ART", 100, 0, 0, artist, artist, 750, treasury, 0);
        market = new PlucoMarketplace(address(this), address(registry), treasury, 250);
        vm.prank(artist);
        art.ownerMint(seller, "ipfs://item");
        vm.prank(artist);
        registry.register(address(art), "Art", "Art", "");
        vm.prank(seller);
        art.setApprovalForAll(address(market), true);
    }

    function testFuzz_SaleCreditsConservePrice(uint96 rawPrice, uint96 rawRoyaltyBps) public {
        uint256 price = bound(uint256(rawPrice), 1, 10 ether);
        uint96 bps = uint96(bound(uint256(rawRoyaltyBps), 0, 10_000));
        vm.mockCall(
            address(art),
            abi.encodeWithSelector(IERC2981.royaltyInfo.selector, 1, price),
            abi.encode(artist, price * bps / 10_000)
        );
        vm.prank(seller);
        uint256 id = market.list(address(art), 1, price);
        vm.deal(buyer, price);
        vm.prank(buyer);
        market.buy{ value: price }(id);
        uint256 fee = price * 250 / 10_000;
        uint256 royalty = price * bps / 10_000;
        if (royalty > price - fee) royalty = price - fee;
        assertEq(market.credits(treasury), fee);
        assertEq(market.credits(artist), royalty);
        assertEq(market.credits(seller), price - fee - royalty);
        assertEq(market.credits(treasury) + market.credits(artist) + market.credits(seller), price);
    }
}
