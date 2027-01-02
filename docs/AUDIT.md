# Audit preparation — threat model, invariants, residuals

This document is the handover for an independent reviewer. It states what
the system is supposed to guarantee, who is trusted with what, and every
known residual plainly. **No independent audit has been performed yet**
(see `SECURITY.md`); nothing here should be read as "audited".

## Scope

In scope (the unified system, deployed once, no proxies):

- `src/PlucoRegistry.sol`, `src/PlucoMarketplace.sol`,
  `src/PlucoFactory.sol`, `src/PlucoCollection.sol`,
  `src/PlucoStorefront.sol`, `src/PlucoCreatorAttestation.sol`
- `src/libraries/PlucoVoucherLib.sol`, `src/libraries/PlucoRangeLib.sol`,
  `src/interfaces/IPlucoRegistry.sol`
- Deployment path: `script/Deploy.s.sol`, `script/DeployManifest.sol`,
  `scripts/deploy-base.sh`, `scripts/preflight-base.sh`,
  `scripts/verify-deployment.sh`, `scripts/anvil-smoke.sh`

Out of scope: `legacy/` (previously deployed contracts, bytecode
verification only), `packages/types/` (TypeScript types, no custody),
the app/indexer/sdk repositories, and OpenZeppelin dependencies
(`lib/openzeppelin-contracts` v5.1.0, `lib/forge-std` v1.17.0, pinned in
`foundry.lock`).

Compiler: solc 0.8.26, evmVersion cancun, optimizer 200 runs
(`foundry.toml`). Local verification uses Foundry v1.11.0, the CI
profile (1,024 fuzz runs), `forge fmt --check`, EIP-170 size checks and
the anvil deploy smoke test; the GitHub workflow currently runs build +
test only until the hardened workflow is applied.

## Actors and trust

| Actor | Trusted to | Cannot |
| --- | --- | --- |
| Platform owner (one key) | Pause the marketplace, rotate treasury/fees/registry pointer, whitelist payment tokens, authorize registry registrars, tune factory/storefront parameters, invalidate storefront vouchers, force-delist collections | Move user credits, escrowed offers, or collection ownership; change a deployed collection's fee/treasury; upgrade any contract |
| Treasury | Receive protocol fees as pull credits and withdraw them | Anything else; it has no admin power |
| Creator (collection owner) | Sale state, royalties (≤2,000 bps), metadata, provenance (once), owner mints, proceeds withdrawal | Zero or redirect the collection's immutable protocol fee/treasury; exceed max supply |
| Voucher signer (storefront) | Authorize primary-sale ranges (price, creator, buyer, expiry) by EIP-712 signature; may be an ERC-1271 wallet | Mint outside a signed range; reuse a voucher hash or nonce |
| Registry registrars (the factory) | `registerFor` a collection whose live `owner()` is the named artist | Register a collection to anyone but its current owner |
| Anyone | Register their own collection, list/offer/buy, expire offers, report attestations, relay signed claims | Settle a sale for a delisted collection; withdraw another account's credits |

The single owner key is the largest trust assumption. Ownership is
single-step `Ownable` (see residuals): transferring to a wrong address
permanently bricks admin functions; renouncing is disabled everywhere. A multisig owner is
an operational decision for the operator, not enforced by the contracts.

## Invariants the tests assert

1. **Fee conservation.** Every sale/mint splits exactly:
   `fee + royalty + seller/creator proceeds == price`. The fee is
   reserved first; royalties are capped at `price - fee`. Fuzzed for
   marketplace ETH/ERC-20, collection mint and storefront paths.
2. **Immutable collection fee.** A factory collection's `feeBps`
   (default 250 = 2.5%) and `treasury` are fixed at deploy; the creator
   owner has no setter. Factory fee changes affect new collections only.
3. **Escrow solvency.** Marketplace ETH/ERC-20 balances cover all
   credits plus active offer escrow; credits are only ever created
   against value received (ETH `msg.value`, ERC-20 balance-delta pull).
4. **Pull payments.** No sale pushes ETH/tokens to a counterparty;
   hostile receivers cannot block or re-enter settlement. Transient
   reentrancy guards cover every state-changing entry point that makes
   external calls.
5. **Delisting disables trade.** `registry.isActive` is checked at
   list/offer creation *and* at settlement, so force-delisting stops
   existing listings and offers. (`active` implies registered: it is
   only set by registration, which also records the collection.)
6. **Bounded hostile reads.** View calls into collections
   (`owner()`, ERC-165, EIP-2981, `ownerOf`, approvals) are gas-capped
   at 250k and strictly decoded (exact 32-byte words, clean address
   words); malformed or gas-burning collections revert the interaction
   instead of draining the counterparty. `safeTransferFrom` is
   deliberately uncapped so delivery + receiver callback get real gas;
   failure reverts settlement atomically.
7. **No self-dealing.** Sellers cannot buy their own listing; bidders
   cannot accept their own offer.
8. **Supply caps.** Collection `totalMinted <= maxSupply` on every mint
   path (public, owner, batch, factory first mint); storefront ranges
   never overlap and token ids are never reusable, even after expiry or
   invalidation.
9. **Voucher single-use.** Storefront voucher hash and nonce are each
   consumed once; attestation nonces are sequential per creator and
   consumed before the ERC-1271 check.
10. **Bounded reads.** All paged views cap at 100 entries; registry
    name/category/metadata strings are length-capped (128/64/512 bytes)
    so a 100-entry `page()` payload stays RPC-usable.

## Known residuals (accepted, documented, not hidden)

- **No independent audit yet.** Test suite only (276 tests: unit, fuzz,
  callback/reentrancy probes, hostile-collection probes) plus the anvil
  deploy smoke. Commission a review before holding significant value.
- **Single-step ownership.** See above. `Ownable2Step` was not adopted
  for collections because the factory must hand ownership to the
  creator atomically inside the launch transaction (registration checks
  the creator is already `owner()`); platform contracts share the same
  pattern for consistency, and the deploy script validates `OWNER`
  before broadcasting. Revisit if the owner key moves to a multisig
  with a different handover flow.
- **Fee/treasury changes are not snapshotted.** Owner changes apply to
  settlement of existing listings, offers and reserved storefront
  ranges. Rotating the voucher signer invalidates outstanding vouchers.
- **The registry is an open index.** Registration proves control of a
  contract answering ERC-721 interface checks, not honesty. A fake
  collection can lie about ownership/transfers; the app/indexer must
  vet display, and the owner can force-delist. Gas-capped strict reads
  bound the damage to a reverting interaction; escrowed offers remain
  cancellable/expirable without any collection call, so bidder funds
  are never trapped by a hostile collection.
- **Stale listings.** Listings have no expiry; a seller who transfers a
  listed token away and reacquires it with approval intact makes the
  old listing buyable again at its old price. Sellers must cancel.
- **Forced ETH surplus is stuck.** ETH forced into the marketplace,
  a collection or the storefront (selfdestruct/coinbase) is not owed
  to anyone by the credit accounting and cannot be swept — there is
  deliberately no admin sweep, which would be a drain risk. Credits
  themselves are always withdrawable (`withdrawTo` rescues holders
  that cannot receive).
- **ERC-20 whitelist is an owner decision.** Fee-on-transfer tokens
  revert by balance-delta check, but whitelisting a malicious or
  rebasing token has real consequences. Disabling a token never traps
  existing escrow/credits; pause halts settlement.
- **Royalty degradation.** A malformed or reverting EIP-2981 response
  degrades to royalty 0; an excessive royalty is capped, not honoured.
  A broken royalty answer can never brick a sale.
- **Attestation is not truth.** A creator claim proves control of a
  signing key over a statement, not legal identity or copyright.
  Reports are allegations and never change claim activity.
- **Treasury/owner must be able to act.** If the treasury is a contract
  that cannot call `withdraw`/`withdrawTo`, accrued fees are stuck
  there (credits are keyed to the treasury address). Verify the
  treasury can receive and call before deploying (`docs/DEPLOY.md`).

## Verification checklist for a deployment

1. `bash scripts/anvil-smoke.sh` — full local deploy simulation passes.
2. `bash scripts/preflight-base.sh` — config valid, balance covers the
   estimated cost with headroom. Nothing broadcast.
3. `bash scripts/deploy-base.sh` — Base mainnet only (chain 8453
   enforced in script and shell wrapper).
4. `bash scripts/verify-deployment.sh` — runtime bytecode vs local
   artifacts, owners, treasury, registry pointers, registrar wiring,
   exact fees (default 250 bps each), not paused, payment-token
   whitelist when configured.
5. Explorer source verification per contract (see `docs/DEPLOY.md`),
   then a small real-wallet smoke: factory launch, list, buy, withdraw.
