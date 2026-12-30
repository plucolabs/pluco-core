/**
 * NOTE: app-owned mirror kept during integration; delete the app copy and
 * import from here once the app consumes @plucolabs/pluco-types.
 *
 * Indexer-lite cache model. Mirrors the public types of
 * `pluco/lib/market/indexer-core.ts` and `pluco/lib/market/types.ts`.
 */
import type { ActivityEvent } from "./market.js";
import type { ProtocolEarnings } from "./stats.js";

export type IndexedEvent = ActivityEvent & { blockNumber?: number };

export type IndexCache = {
  version: 1;
  /** Contiguous scanned range, inclusive. scannedFrom > scannedTo = empty. */
  scannedFrom: number;
  scannedTo: number;
  deploymentBlock: number | null;
  events: IndexedEvent[];
  updatedAt: number;
  /**
   * Events known to have been dropped (storage cap overflow). Any
   * non-zero count downgrades completeness: the range was scanned, but
   * not every event in it is retained, so totals are found-so-far.
   */
  droppedEvents?: number;
  /**
   * Marketplace logs in the scanned range that failed to decode/read.
   * Non-zero downgrades completeness the same way.
   */
  decodeFailures?: number;
  /**
   * Identity of the marketplace contract set this cache was built from
   * (see marketplaceCacheKey). A cache from a different marketplace set
   * must never be read as this one's history. Null for legacy caches
   * written before keying existed.
   */
  marketplaceKey?: string | null;
};

export type CompletenessOptions = {
  /** Current chain head, when known: scannedTo must reach it. */
  latestBlock?: number | null;
  /** Clock override for tests. */
  now?: number;
  maxAgeMs?: number;
};

export type LifetimeFreshness = {
  /** Coverage reaches deployment with nothing dropped/undecoded. */
  completeThroughScannedTo: boolean;
  /** Blocks between scannedTo and the known head; null when head unknown. */
  behindBlocks: number | null;
  /** Age of the last scan update in ms; null when never updated. */
  ageMs: number | null;
  droppedEvents: number;
  decodeFailures: number;
};

export type LifetimeStats = ProtocolEarnings & {
  byCollection: Map<string, { sales: number; volumeEth: number; lastSaleEth: number | null }>;
};
