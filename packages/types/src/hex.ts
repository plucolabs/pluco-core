/**
 * Hex primitives. Structurally identical to viem's `Hex`, `Address` and
 * `Hash`, so values typed here assign to viem/ethers-agnostic callers
 * without this package depending on viem.
 */

/** `0x`-prefixed hex string. */
export type Hex = `0x${string}`;

/** 20-byte `0x`-prefixed Ethereum address. */
export type Address = `0x${string}`;

/** 32-byte `0x`-prefixed hash. */
export type Hash = `0x${string}`;
