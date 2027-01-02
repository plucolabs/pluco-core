# pluco-core

[![CI](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?logo=github)](https://github.com/plucolabs/pluco-core/actions)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Solidity](https://img.shields.io/badge/Solidity-0.8.26-363636?logo=solidity)](foundry.toml)
[![Base](https://img.shields.io/badge/Base-8453-0052FF)](https://base.org)

The Pluco contract system on Base: one registry, one marketplace, one
collection factory, one storefront, one creator attestation contract. There
are no versioned duplicates — each job has exactly one contract, and the
previously deployed contracts live in [`legacy/`](legacy/README.md) for
bytecode verification only.

## Architecture

```
                        ┌──────────────────┐
   creator ──create──▶  │   PlucoFactory   │──deploys──▶ PlucoCollection (per creator)
                        └────────┬─────────┘                    │
                                 │ registerFor (atomic)         │ EIP-2981 royalties
                                 ▼                              ▼
                        ┌──────────────────┐          ┌──────────────────┐
   app / indexer ─────▶ │  PlucoRegistry   │◀─isActive─│ PlucoMarketplace │◀─ ETH / ERC-20
                        └──────────────────┘          └──────────────────┘   listings + offers

   voucher signer ──EIP-712 voucher──▶ PlucoStorefront ──mint on purchase──▶ buyer
   creator ──EIP-712 claim──▶ PlucoCreatorAttestation
```

| Contract | Role |
| --- | --- |
| `src/PlucoRegistry.sol` | Open index of collections: artist, name, category, metadata URI, active flag. Registration proves the artist controls the collection (`owner()` check, strict ERC-721/metadata interface checks). Authorized registrars (the factory) register atomically at launch. Paged reads cap at 100 per page; name/category/metadata strings are length-capped so page payloads stay bounded. |
| `src/PlucoMarketplace.sol` | The one secondary market: non-custodial listings + fully escrowed offers, settled in ETH (`paymentToken == address(0)`) or an owner-whitelisted ERC-20 in the same contract. Protocol fee cap 500 bps (default 250), EIP-2981 royalties capped at `price - fee` so they can never brick a sale, pull credits (`credits` for ETH, `tokenCredits`/`creditsOf` for ERC-20, `withdrawTo` rescue for holders that cannot receive), fee-on-transfer guard by balance delta, seller self-buy banned, pausable. |
| `src/PlucoCollection.sol` | One creator's ERC-721: per-token URIs, `contractURI`, EIP-2981 (cap 2,000 bps, changes emit `DefaultRoyaltyUpdated`), optional paid public mint (exact price, per-wallet cap), `ownerMint`/`ownerMintBatch`, primary-mint protocol fee (cap 1,000 bps, default 250) as pull credits, one-time provenance. Fee and treasury are immutable at deploy — the owner is the creator, so a mutable fee would let creators zero or redirect the protocol fee. |
| `src/PlucoFactory.sol` | Deploys a `PlucoCollection` for a creator and registers it in the same transaction (full deploy, not clones — see below). Per-creator index. |
| `src/PlucoStorefront.sol` | Primary sales: EIP-712 vouchers (domain `PLUCOStorefront`, version `1`, signer may be an ERC-1271 wallet) reserve token ranges; buyers mint on purchase (empty token URI reverts); fee split as pull credits; voucher invalidation; `contractURI` for collection metadata. |
| `src/PlucoCreatorAttestation.sol` | Opt-in creator-signed authorship claims (EIP-712, ERC-1271 aware), revocable only by the creator. |
| `src/libraries/PlucoVoucherLib.sol` | Single definition of the storefront voucher typehash, struct hash and domain. |
| `src/libraries/PlucoRangeLib.sol` | Packed token-range encode/decode/length/containment/overlap helpers, used by the storefront. |
| `src/interfaces/IPlucoRegistry.sol` | The registry surface other contracts depend on. |
| `packages/types/` | `@plucolabs/pluco-types`: shared TypeScript types (contract-derived storefront/chain/indexer modules; market/stats/index-cache are app-owned mirrors to delete from the app on integration). |
| `legacy/` | Previously deployed Base contracts, kept only for bytecode verification. Excluded from the default build. See [`legacy/README.md`](legacy/README.md). |

## Design decisions

- **Immutable contracts, no proxies.** Every contract is deployed once and
  never upgraded in place. If the marketplace or registry ever needs to
  change, a replacement is deployed and the app config points at it
  (`setRegistry` on the marketplace covers the registry half on-chain).
  Creator collections are never behind a shared implementation, so no admin
  key can change the rules under existing creators. The cost of this choice
  is a redeploy + config cutover instead of an upgrade transaction; the
  benefit is that what creators and buyers verified is what runs forever.
- **Full-deploy factory, not clones.** A clone factory would make launches
  roughly an order of magnitude cheaper in gas, but every collection would
  delegate to one implementation contract — a single point of failure and a
  verification story ("the code at your collection address is a proxy")
  that is worse for creators. Measured: a factory launch (deploy + register
  + first mint) is ~2.82M gas; see [`docs/GAS.md`](docs/GAS.md).
- **One marketplace for ETH and ERC-20.** Payment token is per listing/offer;
  the owner whitelists tokens for new listings/offers. Disabling a token
  never traps existing escrow or credits — pause the market to halt
  settlement in a compromised token.
- **Pull payments everywhere.** Proceeds, royalties, fees and refunds are
  credits withdrawn by their owner, so a hostile receiver cannot block or
  re-enter a sale. `withdrawTo` lets a holder that cannot receive ETH (or
  is blacklisted by a payment token) rescue its own credits to another
  address; only the caller's credits can move.
- **Collection protocol fee is immutable.** A factory collection's owner is
  its creator; if the creator could call `setFeeBps`/`setTreasury`, the
  primary-mint fee would be voluntary. The fee/treasury are fixed at
  deploy, and factory fee changes apply to new collections only.
- **Royalties never brick sales.** The fee is reserved first and the royalty
  capped at what remains, even if an external collection reports a royalty
  above the price.

### Breaking changes vs the previous contract set

- `listings(id)` / `offers(id)` tuples gained a `paymentToken` field
  (`address(0)` = ETH); events `Listed`, `PriceUpdated`, `Sold`,
  `OfferMade`, `OfferAccepted`, `Withdrawn` gained a `paymentToken` field.
  Indexers/ABIs must be regenerated.
- ERC-20 proceeds are in `tokenCredits[token][account]` (or
  `creditsOf(token, account)`), withdrawn with `withdraw(token)`; ETH stays
  in `credits` / `withdraw()`.
- Storefront EIP-712 domain name is `PLUCOStorefront` (version `1`);
  voucher signers must use the new domain. The voucher struct is unchanged.
- Registry artist terminology: `artistOf`, `collectionsByArtist`,
  `syncArtist` (tuple field `artist`).
- `PlucoCollection` constructor takes an explicit `royaltyBps` (cap 2,000);
  empty token URIs, names and symbols revert. There are no
  `setTreasury`/`setFeeBps` setters on a collection (immutable fee terms).
- Marketplace sellers cannot buy their own listing; registry `page` and
  the per-artist/per-creator paged reads cap at 100 entries per page;
  storefront mints with an empty token URI revert.

## Build and test

```bash
forge install foundry-rs/forge-std@v1.17.0 --no-commit
forge install OpenZeppelin/openzeppelin-contracts@v5.1.0 --no-commit
forge build --sizes
forge test
forge coverage --report summary
```

Compiler: solc 0.8.26, evmVersion cancun, optimizer 200 runs. Local
verification uses Foundry v1.11.0, the CI profile (1,024 fuzz runs),
`forge fmt --check`, EIP-170 size checks and the anvil deploy smoke test.
The GitHub workflow currently runs build + test only; the hardened
workflow (pinned toolchain, fmt/size/anvil gates, no cancel on main)
still needs applying by a maintainer with workflow permission.

## Deploy

Base mainnet only (chain 8453, enforced in the script). Full runbook with
cost estimation: [`docs/DEPLOY.md`](docs/DEPLOY.md).

```bash
cp .env.example .env   # fill locally, never commit
set -a && . ./.env && set +a
bash scripts/deploy-base.sh        # deploys + writes deployments/base.json
bash scripts/verify-deployment.sh  # bytecode + wiring checks vs Base
```

## Scripts

- `script/Deploy.s.sol` — deploy the whole system (storefront optional),
  wire registrar + payment token, hand over ownership, write the manifest.
- `script/LocalSeed.s.sol` — local end-to-end seed (deploy, launch, list).
- `script/EncodeVoucher.s.sol` — log a voucher's EIP-712 digest from env.
- `scripts/anvil-smoke.sh` — free local simulation: LocalSeed plus the
  full Deploy script (storefront included) against anvil, with wiring,
  fee and factory-launch assertions. No spend.
- `scripts/preflight-base.sh` — read-only mainnet preflight: config
  validation, chain/balance/gas-price reads, deploy-cost estimate with
  headroom. Broadcasts nothing.
- `scripts/deploy-base.sh` / `scripts/verify-deployment.sh` — deploy and
  verify the unified system (storefront optional in the manifest;
  verification asserts exact fees, default 250 bps each).
- `scripts/check-contract-sizes.py` — EIP-170 runtime-size gate.
- `scripts/verify-base-deployment.sh` — verify the legacy deployment in
  `legacy/deployments/base.json` against Base.
- `scripts/write-manifest.mjs` — rebuild `deployments/base.json` from the
  Forge broadcast (recovery path; adds transaction hashes).
- `scripts/verify-runtime-bytecode.py` — compare deployed runtime bytecode
  with a Foundry artifact (unit tests in `scripts/test_verify_runtime_bytecode.py`).

## Security

See [`SECURITY.md`](SECURITY.md) and the audit-preparation handover in
[`docs/AUDIT.md`](docs/AUDIT.md) (threat model, invariants, residuals).
No independent audit has been performed yet; that residual is stated
there plainly.

## Licence

MIT
