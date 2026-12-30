/**
 * NOTE: app-owned mirror kept during integration; delete the app copy and
 * import from here once the app consumes @plucolabs/pluco-types.
 *
 * Statistics derived only from real marketplace data. Mirrors the public
 * types of `pluco/lib/market/collection-stats.ts`.
 */

export type CollectionActivityStats = {
  /** Completed sales in the indexed activity window. */
  sales: number;
  /** Sum of sale prices in the indexed activity window, ETH. */
  volumeEth: number;
  /** Most recent sale price in the window, ETH. Null without a sale. */
  lastSaleEth: number | null;
  /** Unix seconds of the most recent sale. Null without a sale. */
  lastSaleAt: number | null;
};

export type ProtocolEarnings = {
  /** Completed sales (Sold + accepted offers) in the activity window. */
  sales: number;
  /** Sum of sale prices in the window, ETH. */
  volumeEth: number;
  /**
   * Sum of the marketplace fee amounts recorded in the sale events, ETH —
   * fees credited to the treasury in the window, not an estimate from
   * volume and not a treasury balance.
   */
  feesEth: number;
  /** Sum of the royalty amounts recorded in the sale events, ETH. */
  royaltiesEth: number;
};
