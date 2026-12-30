/**
 * PlucoStorefront domain types: the EIP-712 voucher, a reserved range,
 * EIP-2981 royalties, write arguments and transaction results. Contract-derived: mirrors `src/PlucoStorefront.sol` and
 * `src/libraries/PlucoVoucherLib.sol` in pluco-core.
 */
import type { Address, Hash, Hex } from "./hex.js";

/** EIP-712 signed voucher reserving a token-id range for one buyer. */
export interface Voucher {
  creator: Address;
  rangeStart: bigint;
  rangeEnd: bigint;
  price: bigint;
  expiresAt: bigint | number;
  nonce: bigint | number;
  buyer: Address;
}

/** A reserved voucher range as stored by PlucoStorefront. */
export interface Range {
  voucherHash: Hex;
  creator: Address;
  buyer: Address;
  start: bigint;
  end: bigint;
  price: bigint;
  expiresAt: bigint;
}

/** EIP-2981 royalty receiver and amount for a token sale price. */
export interface RoyaltyInfo {
  receiver: Address;
  royaltyAmount: bigint;
}

/** Arguments for `reserve(voucher, signature)`. */
export interface ReserveArgs {
  voucher: Voucher;
  signature: Hex;
}

/** Arguments for `mintOnPurchase(rangeId, tokenId, tokenURI)`. */
export interface MintOnPurchaseArgs {
  rangeId: bigint;
  tokenId: bigint;
  tokenURI: string;
  value: bigint;
}

/** Result of a submitted storefront write: its transaction hash. */
export interface TxResult {
  hash: Hash;
}

/**
 * Typed client bound to one deployed PlucoStorefront address, as
 * returned by the SDK's `createStorefront`.
 */
export interface StorefrontClient {
  /** Checksummed storefront contract address. */
  address: Address;
  /** Read a reserved range by its range id. */
  getRange(rangeId: bigint): Promise<Range>;
  /** Read the range id a voucher hash was reserved into (0 if never reserved). */
  getVoucherRange(voucherHash: Hex): Promise<bigint>;
  /** True once a voucher hash has been reserved. */
  isVoucherUsed(voucherHash: Hex): Promise<boolean>;
  /** True once the owner invalidated a voucher hash. */
  isVoucherInvalidated(voucherHash: Hex): Promise<boolean>;
  /** True once a voucher nonce has been consumed. */
  isNonceUsed(nonce: bigint): Promise<boolean>;
  /** Read the range id a token id belongs to (0 if none). */
  getTokenRange(tokenId: bigint): Promise<bigint>;
  /** Read the creator recorded for a minted token. */
  getTokenCreator(tokenId: bigint): Promise<Address>;
  /** Read withdrawable proceeds and fees for an account. */
  getCredits(account: Address): Promise<bigint>;
  /** EIP-2981 royalty receiver and amount for a token sale price. */
  royaltyInfo(tokenId: bigint, salePrice: bigint): Promise<RoyaltyInfo>;
  /** EIP-712 domain separator of the storefront. */
  domainSeparator(): Promise<Hex>;
  /** Hash a voucher through the contract (cross-check for local `hashVoucher`). */
  hashVoucher(voucher: Voucher): Promise<Hex>;
  /** Sign a voucher with the wallet client using the connected chain id. */
  signVoucher(voucher: Voucher): Promise<Hex>;
  /** Encode calldata for `reserve`. */
  prepareReserve(voucher: Voucher, signature: Hex): Hex;
  /** Encode calldata and value for `mintOnPurchase`. */
  prepareMintOnPurchase(args: MintOnPurchaseArgs): { data: Hex; value: bigint };
  /** Encode calldata for `invalidateVouchers`. */
  prepareInvalidateVouchers(voucherHashes: Hex[]): Hex;
  /** Send a `reserve` transaction and return its hash. */
  reserve(voucher: Voucher, signature: Hex): Promise<TxResult>;
  /** Send a `mintOnPurchase` transaction with the required value and return its hash. */
  mintOnPurchase(args: MintOnPurchaseArgs): Promise<TxResult>;
  /** Send an `invalidateVouchers` transaction and return its hash. */
  invalidateVouchers(voucherHashes: Hex[]): Promise<TxResult>;
  /** Send a `withdraw` transaction for the connected account's credits. */
  withdraw(): Promise<TxResult>;
}
