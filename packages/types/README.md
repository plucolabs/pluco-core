# @plucolabs/pluco-types

Shared TypeScript types for the Pluco contract system, with no runtime code
and no dependencies (it does not depend on viem; `Hex`, `Address` and `Hash`
are the same `` `0x${string}` `` types viem uses, and `TransactionReceipt`,
`Log` and `TransactionType` are structurally identical to viem's, so values
assign both ways).

Lives in `pluco-core/packages/types` so contract-derived types change in the
same commit as the contracts they describe.

| Module | Types | Source |
| --- | --- | --- |
| `hex` | `Hex`, `Address`, `Hash` | viem-compatible hex primitives |
| `storefront` | `Voucher`, `NormalizedVoucher`, `Range`, `RoyaltyInfo`, `ReserveArgs`, `MintOnPurchaseArgs`, `WriteOptions`, `TransactionType`, `Log`, `TransactionReceipt`, `TxResult`, `StorefrontClient` | Contract-derived: `src/PlucoStorefront.sol`, `src/libraries/PlucoVoucherLib.sol`; mirrors `pluco-sdk/src/types.ts` and `StorefrontClient` in `pluco-sdk/src/storefront.ts` |
| `chain` | `ChainConfig` | Contract-derived address book (registry, marketplace, factory, attestation, storefront) |
| `indexer` | `RangeRecord`, `TransferRecord`, `MintRecord`, `SaleRecord`, `Piece`, `Listing`, `Repository`, `MarketListingRecord`, `MarketOfferStatus`, `MarketOfferRecord`, `MarketSaleRecord`, `ContractEventRecord` | Contract-event-derived; mirrors `pluco-indexer/src/types.ts` |
| `market` | `Trait`, `ItemSource`, `MarketItem`, `CollectionSummary`, `ActivityEvent`, `Offer`, `SortKey`, `StatusFilter`, `FilterState` | App-owned mirror — delete the app copy on integration |
| `stats` | `CollectionActivityStats`, `ProtocolEarnings` | App-owned mirror — delete the app copy on integration |
| `index-cache` | `IndexedEvent`, `IndexCache`, `CompletenessOptions`, `LifetimeFreshness`, `LifetimeStats` | App-owned mirror — delete the app copy on integration |

## Usage

```ts
import type { ChainConfig, Voucher, ActivityEvent } from "@plucolabs/pluco-types";
```

The package is types-only: `dist/index.js` and `dist/index.cjs` are empty
modules, and all declarations live in `dist/*.d.ts`.

## Scripts

- `npm run build` — copies the declarations from `src/` into `dist/*.d.ts`
  and writes the empty runtime entries
- `npm run typecheck` — `tsc --noEmit`
- `npm pack` — builds and packs the publishable tarball

## Licence

MIT
