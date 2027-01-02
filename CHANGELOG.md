# Changelog

## Unreleased — unified contract system

One contract per job, no versioned duplicates. The previously deployed
contracts moved to `legacy/` for bytecode verification only.

- `PlucoMarketplace`: single ETH + whitelisted ERC-20 marketplace
  (listings, escrowed offers, pull credits, pausable), absorbing the
  separate USDC marketplace. `listings`/`offers` tuples and sale events
  gained a `paymentToken` field (`address(0)` = ETH); ERC-20 credits live
  in `tokenCredits`/`creditsOf`, withdrawn via `withdraw(token)`.
  Fee-on-transfer guard by balance delta; accepting an offer closes any
  active listing for the token.
- `PlucoCollection`: the one collection template (paid public mint,
  `ownerMint`/`ownerMintBatch`, `contractURI`, royalty cap 2,000 bps,
  explicit `royaltyBps` constructor argument, empty URIs revert),
  absorbing the fixed-cap collection and the owner minter.
- `PlucoFactory`: deploys a collection and registers it atomically
  (full deploy, not clones); default and full-terms `create`.
- `PlucoRegistry`: artist terminology (`artistOf`,
  `collectionsByArtist`, `syncArtist`), authorized registrars +
  `registerFor` for atomic factory launches.
- `PlucoStorefront`: EIP-712 domain `PLUCOStorefront` version `1`;
  voucher hashing defined once in `PlucoVoucherLib`, range checks via
  `PlucoRangeLib`.
- `PlucoCreatorAttestation`: renamed, unchanged claim semantics.
- Adversarial comb hardening: collection fee/treasury immutable (creator
  owner cannot zero or redirect the protocol fee), seller self-buy banned,
  empty storefront token URI reverts, token URI/supply and sale events
  settled before receiver callbacks, transient-storage reentrancy guards
  on every state-changing entry point that makes external calls
  (including `ownerMint`, factory `create`, marketplace `list`/ETH
  `makeOffer`, storefront `reserve`), ERC-1271 storefront voucher signer,
  `withdrawTo` credit rescue, royalty/interface view calls gas-capped,
  registry/factory paged reads capped at 100 with O(1) artist sync,
  `DefaultRoyaltyUpdated` event, deploy config validated before broadcast
  (no truncating casts), `LocalSeed` restricted to chain 31337, manifest
  rebuild validates chain/addresses and blank env values.
- Deploy-readiness comb: `mintOnPurchase` now returns the minted token
  id (it returned 0); marketplace `ownerOf`/approval reads are
  gas-capped and strictly decoded like the royalty/registry reads;
  registry name/category/metadata and collection contractURI/provenance
  strings are length-capped so paged reads stay bounded; storefront
  rejects empty name/symbol and the deploy script validates them (and
  the deployer key range) before broadcasting; single-pass storefront
  range claim, single-slot registry `isActive`, zero-fee `mulDiv` skips.
  New free tooling: `scripts/anvil-smoke.sh` (full local deploy
  simulation, fatal in CI), `scripts/preflight-base.sh` (read-only cost
  estimate), exact-fee/paused/payment-token checks in
  `verify-deployment.sh`, EIP-170 size gate, `docs/AUDIT.md` threat
  model/invariants/residuals. Local/CI-profile checks pin Foundry v1.11.0 and run deeper fuzz;
  the GitHub workflow file still needs the hardened version applied
  (fmt/size/anvil gates, no cancel on main) — see docs/AUDIT.md.
- Improvement comb (2027-01-01): guarded `buy(listingId, maxPrice,
  expectedPaymentToken)` so a front-run price/token change reverts;
  broken/malformed EIP-2981 responses degrade to royalty 0 instead of
  bricking sales, with returndata size-checked before copying;
  `renounceOwnership` disabled on marketplace/registry/factory/
  collection/storefront (transfer instead); relist/accept-offer emit
  `Delisted`; `withdrawTo(self)` emits only `WithdrawnTo`; name/symbol/
  token-URI length caps on collection + storefront; factory simple
  launch defaults to 10 per wallet, pre-validates lengths before deploy
  gas, and gains `collectionsPage`; storefront voucher invalidation
  batch capped at 256. ABI changes: SDK/indexer must re-align.
- Full comb (2027-01-02): collection `royaltyInfo` returns zero for
  unminted ids (mirroring the storefront), never overflows on huge sale
  prices (`Math.mulDiv`), exposes `royaltyReceiver`/`royaltyBps`, and
  accepts `(address(0), 0)` as "no royalty" while rejecting a zero
  receiver with non-zero bps; registry `setNameCategory` emits a
  dedicated `CollectionNameCategoryUpdated` event (plus the existing
  metadata refresh signal); storefront gains `contractURI`/
  `setContractURI`; marketplace offers on a zero-owner (nonexistent)
  token revert instead of escrowing against an unsettleable id. Deploy
  hardening: `STOREFRONT_MAX_RANGE_SIZE` > 1_000 and a malformed
  `WRITE_MANIFEST` are rejected before broadcast (script + shell),
  preflight cross-checks range size against max supply and name/symbol
  byte caps, `EncodeVoucher` rejects zero price/storefront, and the
  manifest rebuild rejects zero owner/treasury, duplicate contract
  addresses and a malformed deployer. Gas snapshot regenerated.
- Folded in: `packages/types` (`@plucolabs/pluco-types`), unified
  `script/Deploy.s.sol` + `docs/DEPLOY.md` runbook, manifest/verify
  scripts. Removed the broken `art/` deploy scripts and placeholder
  metadata.

## 0.1.0

- Initial core contracts (registry, marketplaces, originals, collections,
  storefront and attestation prototypes) — superseded by the unified
  system above; deployed instances are preserved under `legacy/`.
