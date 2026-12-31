/**
 * pluco-indexer records and read-API rows, as stored in Postgres and
 * returned by the indexer's HTTP API (`/pieces/:tokenId`, `/sales`,
 * `/listings`, `/market/listings`, `/market/offers`, `/market/sales`),
 * plus the indexer's `Repository` persistence interface.
 * Contract-event-derived records; mirrors `pluco-indexer/src/types.ts`.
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

/** Persistence interface implemented by the indexer's Postgres and in-memory repositories. */
export interface Repository {
  migrate(): Promise<void>;
  getCursor(): Promise<bigint | null>;
  setCursor(block: bigint): Promise<void>;
  upsertRange(range: RangeRecord): Promise<void>;
  invalidateVoucher(voucherHash: string): Promise<void>;
  recordTransfer(transfer: TransferRecord): Promise<void>;
  recordMint(mint: MintRecord): Promise<void>;
  recordSale(sale: SaleRecord): Promise<void>;
  getPiece(tokenId: string): Promise<Piece | null>;
  getSalesByCreator(creator: string): Promise<SaleRecord[]>;
  getListings(): Promise<Listing[]>;
  upsertMarketListing(listing: MarketListingRecord): Promise<void>;
  updateMarketListingPrice(listingId: string, price: string, paymentToken: string, blockNumber: string, txHash: string): Promise<void>;
  closeMarketListing(listingId: string, blockNumber: string, txHash: string): Promise<void>;
  upsertMarketOffer(offer: MarketOfferRecord): Promise<void>;
  closeMarketOffer(offerId: string, status: Exclude<MarketOfferStatus, "active">, blockNumber: string, txHash: string): Promise<void>;
  recordMarketSale(sale: MarketSaleRecord): Promise<void>;
  recordContractEvent(event: ContractEventRecord): Promise<void>;
  getMarketListings(): Promise<MarketListingRecord[]>;
  getMarketOffers(): Promise<MarketOfferRecord[]>;
  getMarketSales(): Promise<MarketSaleRecord[]>;
}

/** One row of `market_listings`: a PlucoMarketplace Listed event, kept current by PriceUpdated/Delisted/Sold. */
export interface MarketListingRecord {
  listingId: string;
  collection: string | null;
  tokenId: string | null;
  seller: string | null;
  price: string | null;
  paymentToken: string | null;
  active: boolean;
  blockNumber: string;
  txHash: string;
}

export type MarketOfferStatus = "active" | "cancelled" | "expired" | "accepted";

/** One row of `market_offers`: a PlucoMarketplace OfferMade event and its terminal state. */
export interface MarketOfferRecord {
  offerId: string;
  collection: string | null;
  tokenId: string | null;
  bidder: string | null;
  amount: string | null;
  paymentToken: string | null;
  expiresAt: string | null;
  status: MarketOfferStatus;
  blockNumber: string;
  txHash: string;
}

/**
 * One row of `market_sales`: a PlucoMarketplace Sold or OfferAccepted event.
 * Sold carries no collection/tokenId/seller and OfferAccepted carries no
 * collection/tokenId/bidder; those fields are enriched from the indexed
 * listing/offer row when present, otherwise null.
 */
export interface MarketSaleRecord {
  kind: "sold" | "offerAccepted";
  listingId: string | null;
  offerId: string | null;
  collection: string | null;
  tokenId: string | null;
  seller: string | null;
  buyer: string | null;
  price: string;
  royalty: string;
  fee: string;
  paymentToken: string;
  blockNumber: string;
  txHash: string;
  logIndex: number;
}

/**
 * One row of `contract_events`: admin/auxiliary events from either contract
 * (Withdrawn, WithdrawnTo, FeeSet, TreasurySet, RoyaltySet, VoucherSignerSet,
 * RegistrySet, PaymentTokenSet, OwnershipTransferred, Paused, Unpaused,
 * approvals, metadata updates) recorded verbatim with their source.
 */
export interface ContractEventRecord {
  source: "storefront" | "marketplace";
  eventName: string;
  address: string | null;
  args: Record<string, string>;
  blockNumber: string;
  txHash: string;
  logIndex: number;
}
