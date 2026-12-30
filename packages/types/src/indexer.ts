/**
 * pluco-indexer records and read-API rows, as stored in Postgres and
 * returned by the indexer's HTTP API (`/pieces/:tokenId`, `/sales`,
 * `/listings`). Contract-event-derived records; mirrors `pluco-indexer/src/types.ts`.
 */

/** One row of `ranges`: a RangeReserved event. */
export interface RangeRecord {
  rangeId: string;
  voucherHash: string;
  creator: string;
  buyer: string | null;
  rangeStart: string;
  rangeEnd: string;
  price: string;
  expiresAt: string;
  blockNumber: string;
  txHash: string;
}

/** One row of `transfers`: an ERC-721 Transfer event. */
export interface TransferRecord {
  tokenId: string;
  from: string;
  to: string;
  blockNumber: string;
  txHash: string;
  logIndex: number;
}

/** One row of the mint ledger: a Mint event. */
export interface MintRecord {
  tokenId: string;
  buyer: string;
  creator: string;
  price: string;
  fee: string;
  blockNumber: string;
  txHash: string;
  logIndex: number;
}

/** One row of `sales`: a VoucherRedeemed event. */
export interface SaleRecord {
  voucherHash: string;
  rangeId: string;
  tokenId: string;
  buyer: string;
  creator: string;
  price: string;
  fee: string;
  blockNumber: string;
  txHash: string;
  logIndex: number;
}

/** `GET /pieces/:tokenId` response: a token's current indexed state. */
export interface Piece {
  tokenId: string;
  creator: string | null;
  owner: string;
  tokenUri: string | null;
  rangeId: string | null;
  mintedBlock: string | null;
  mintTx: string | null;
}

/** `GET /listings` row: a reserved range with its voucher invalidation state. */
export interface Listing {
  rangeId: string;
  voucherHash: string;
  creator: string;
  buyer: string | null;
  rangeStart: string;
  rangeEnd: string;
  price: string;
  expiresAt: string;
  invalidated: boolean;
}
