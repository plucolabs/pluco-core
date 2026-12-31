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
- Folded in: `packages/types` (`@plucolabs/pluco-types`), unified
  `script/Deploy.s.sol` + `docs/DEPLOY.md` runbook, manifest/verify
  scripts. Removed the broken `art/` deploy scripts and placeholder
  metadata.

## 0.1.0

- Initial core contracts (registry, marketplaces, originals, collections,
  storefront and attestation prototypes) — superseded by the unified
  system above; deployed instances are preserved under `legacy/`.
