// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/**
 * @title PlucoRangeLib
 * @notice Packing, validation and overlap helpers for PlucoStorefront token ranges.
 * @dev A packed range stores an inclusive token id range in one word:
 *      the start id in the high 128 bits and the end id in the low 128 bits.
 *      A valid range has `start != 0` and `end >= start`. `decodeRange` is a raw bit
 *      unpack and does not validate; every other helper validates its inputs.
 */
library PlucoRangeLib {
    /// @notice Thrown when a range has a zero start or an end below its start.
    error BadRange();

    /**
     * @notice Pack an inclusive token range into one uint256.
     * @param start First token id of the range (must be non-zero).
     * @param end Last token id of the range (must be >= `start`).
     * @return packed `(uint256(start) << 128) | uint256(end)`.
     */
    function encodeRange(uint128 start, uint128 end) internal pure returns (uint256 packed) {
        if (start == 0 || end < start) revert BadRange();
        return (uint256(start) << 128) | uint256(end);
    }

    /**
     * @notice Unpack a packed range without validating it.
     * @param packed Packed range word.
     * @return start High 128 bits.
     * @return end Low 128 bits.
     */
    function decodeRange(uint256 packed) internal pure returns (uint128 start, uint128 end) {
        start = uint128(packed >> 128);
        end = uint128(packed);
    }

    /**
     * @notice Number of token ids covered by the packed range.
     * @param packed Packed range word; reverts with {BadRange} when invalid.
     * @return The inclusive length (`end - start + 1`).
     */
    function rangeLength(uint256 packed) internal pure returns (uint256) {
        (uint128 start, uint128 end) = decodeRange(packed);
        if (start == 0 || end < start) revert BadRange();
        return uint256(end) - uint256(start) + 1;
    }

    /**
     * @notice Whether `tokenId` falls inside the packed range.
     * @dev Returns false instead of reverting for an invalid packed range.
     * @param packed Packed range word.
     * @param tokenId Token id to test.
     * @return True when `start <= tokenId <= end` and the range is valid.
     */
    function contains(uint256 packed, uint256 tokenId) internal pure returns (bool) {
        (uint128 start, uint128 end) = decodeRange(packed);
        if (start == 0 || end < start) return false;
        return tokenId >= start && tokenId <= end;
    }

    /**
     * @notice Whether two packed ranges share at least one token id.
     * @dev Inclusive overlap: touching endpoints overlap.
     * @param a First packed range word.
     * @param b Second packed range word.
     * @return True when the ranges intersect; reverts with {BadRange} on an invalid input.
     */
    function overlaps(uint256 a, uint256 b) internal pure returns (bool) {
        (uint128 aStart, uint128 aEnd) = decodeRange(a);
        (uint128 bStart, uint128 bEnd) = decodeRange(b);
        if (aStart == 0 || aEnd < aStart || bStart == 0 || bEnd < bStart) revert BadRange();
        return aStart <= bEnd && bStart <= aEnd;
    }

    /**
     * @notice Check a candidate range against a stored list of packed ranges.
     * @param packed Candidate packed range word.
     * @param existing Stored packed range words; every entry must be valid.
     * @return True when `packed` overlaps any entry; reverts with {BadRange} on an invalid input.
     */
    function overlapsAny(uint256 packed, uint256[] memory existing) internal pure returns (bool) {
        for (uint256 i = 0; i < existing.length; ++i) {
            if (overlaps(packed, existing[i])) return true;
        }
        return false;
    }
}
