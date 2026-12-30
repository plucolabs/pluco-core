// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import { Test } from "forge-std/Test.sol";
import { PlucoRangeLib } from "../src/libraries/PlucoRangeLib.sol";

contract PlucoRangeHarness {
    function encodeRange(uint128 start, uint128 end) external pure returns (uint256) {
        return PlucoRangeLib.encodeRange(start, end);
    }

    function rangeLength(uint256 packed) external pure returns (uint256) {
        return PlucoRangeLib.rangeLength(packed);
    }

    function overlaps(uint256 a, uint256 b) external pure returns (bool) {
        return PlucoRangeLib.overlaps(a, b);
    }

    function overlapsAny(uint256 packed, uint256[] calldata existing) external pure returns (bool) {
        return PlucoRangeLib.overlapsAny(packed, existing);
    }
}

contract PlucoRangeLibTest is Test {
    function test_EncodeDecodeRoundTrip() public pure {
        uint256 packed = PlucoRangeLib.encodeRange(1, 3);
        (uint128 start, uint128 end) = PlucoRangeLib.decodeRange(packed);
        assertEq(start, 1);
        assertEq(end, 3);
        assertEq(PlucoRangeLib.rangeLength(packed), 3);
    }

    function test_SingleTokenRange() public pure {
        uint256 packed = PlucoRangeLib.encodeRange(5, 5);
        assertEq(PlucoRangeLib.rangeLength(packed), 1);
        assertTrue(PlucoRangeLib.contains(packed, 5));
        assertFalse(PlucoRangeLib.contains(packed, 4));
    }

    function test_Contains() public pure {
        uint256 packed = PlucoRangeLib.encodeRange(5, 8);
        assertTrue(PlucoRangeLib.contains(packed, 5));
        assertTrue(PlucoRangeLib.contains(packed, 8));
        assertFalse(PlucoRangeLib.contains(packed, 4));
        assertFalse(PlucoRangeLib.contains(packed, 9));
    }

    function test_Overlaps() public pure {
        uint256 a = PlucoRangeLib.encodeRange(1, 3);
        uint256 b = PlucoRangeLib.encodeRange(3, 5);
        uint256 c = PlucoRangeLib.encodeRange(4, 6);
        assertTrue(PlucoRangeLib.overlaps(a, b));
        assertTrue(PlucoRangeLib.overlaps(b, a));
        assertFalse(PlucoRangeLib.overlaps(a, c));
    }

    function test_OverlapsAny() public pure {
        uint256[] memory existing = new uint256[](2);
        existing[0] = PlucoRangeLib.encodeRange(1, 3);
        existing[1] = PlucoRangeLib.encodeRange(7, 9);
        assertTrue(PlucoRangeLib.overlapsAny(PlucoRangeLib.encodeRange(9, 12), existing));
        assertFalse(PlucoRangeLib.overlapsAny(PlucoRangeLib.encodeRange(4, 6), existing));
    }

    function test_OverlapsAnyEmptyList() public pure {
        uint256[] memory existing = new uint256[](0);
        assertFalse(PlucoRangeLib.overlapsAny(PlucoRangeLib.encodeRange(1, 2), existing));
    }

    function test_RevertBadRange() public {
        PlucoRangeHarness h = new PlucoRangeHarness();
        vm.expectRevert(PlucoRangeLib.BadRange.selector);
        h.encodeRange(5, 4);
        vm.expectRevert(PlucoRangeLib.BadRange.selector);
        h.encodeRange(0, 4);
    }

    function test_RejectsInvalidPackedRange() public {
        PlucoRangeHarness h = new PlucoRangeHarness();
        uint256 bad = (uint256(0) << 128) | uint256(2);
        vm.expectRevert(PlucoRangeLib.BadRange.selector);
        h.rangeLength(bad);
        vm.expectRevert(PlucoRangeLib.BadRange.selector);
        h.overlaps(bad, PlucoRangeLib.encodeRange(1, 2));
    }

    function test_RevertEncodeZeroStartAtZeroEnd() public {
        PlucoRangeHarness h = new PlucoRangeHarness();
        vm.expectRevert(PlucoRangeLib.BadRange.selector);
        h.encodeRange(0, 0);
    }

    function test_MaxUint128RangeBoundaries() public pure {
        uint128 maxId = type(uint128).max;
        uint256 packed = PlucoRangeLib.encodeRange(1, maxId);
        (uint128 start, uint128 end) = PlucoRangeLib.decodeRange(packed);
        assertEq(start, 1);
        assertEq(end, maxId);
        assertEq(PlucoRangeLib.rangeLength(packed), uint256(maxId));
        assertTrue(PlucoRangeLib.contains(packed, 1));
        assertTrue(PlucoRangeLib.contains(packed, maxId));
        assertFalse(PlucoRangeLib.contains(packed, 0));
        assertFalse(PlucoRangeLib.contains(packed, uint256(maxId) + 1));
        assertTrue(PlucoRangeLib.overlaps(packed, PlucoRangeLib.encodeRange(maxId, maxId)));
    }

    function test_SingleTokenAtMaxUint128() public pure {
        uint256 packed = PlucoRangeLib.encodeRange(type(uint128).max, type(uint128).max);
        assertEq(PlucoRangeLib.rangeLength(packed), 1);
        assertTrue(PlucoRangeLib.contains(packed, type(uint128).max));
        assertFalse(PlucoRangeLib.contains(packed, uint256(type(uint128).max) - 1));
    }

    function test_ContainsIsFalseForInvalidPackedRanges() public pure {
        uint256 zeroStart = uint256(2);
        uint256 inverted = (uint256(5) << 128) | uint256(4);
        assertFalse(PlucoRangeLib.contains(zeroStart, 2));
        assertFalse(PlucoRangeLib.contains(inverted, 5));
    }

    function test_DecodeRangeIsRawBitUnpacking() public pure {
        uint256 raw = (uint256(0) << 128) | uint256(7);
        (uint128 start, uint128 end) = PlucoRangeLib.decodeRange(raw);
        assertEq(start, 0);
        assertEq(end, 7);
    }

    function test_OverlapsRevertsOnInvalidSecondRange() public {
        PlucoRangeHarness h = new PlucoRangeHarness();
        uint256 valid = PlucoRangeLib.encodeRange(1, 3);
        uint256 inverted = (uint256(6) << 128) | uint256(5);
        vm.expectRevert(PlucoRangeLib.BadRange.selector);
        h.overlaps(valid, inverted);
        vm.expectRevert(PlucoRangeLib.BadRange.selector);
        h.overlaps(valid, 0);
    }

    function test_OverlapsAnyRevertsOnInvalidStoredRange() public {
        PlucoRangeHarness h = new PlucoRangeHarness();
        uint256[] memory existing = new uint256[](1);
        existing[0] = (uint256(9) << 128) | uint256(8);
        vm.expectRevert(PlucoRangeLib.BadRange.selector);
        h.overlapsAny(PlucoRangeLib.encodeRange(1, 2), existing);
    }

    function test_OverlapsAnyReturnsOnFirstMatch() public pure {
        uint256[] memory existing = new uint256[](3);
        existing[0] = PlucoRangeLib.encodeRange(1, 2);
        existing[1] = PlucoRangeLib.encodeRange(5, 7);
        existing[2] = PlucoRangeLib.encodeRange(10, 12);
        assertTrue(PlucoRangeLib.overlapsAny(PlucoRangeLib.encodeRange(7, 11), existing));
        assertFalse(PlucoRangeLib.overlapsAny(PlucoRangeLib.encodeRange(3, 4), existing));
    }
}
