# Security policy

## Reporting a vulnerability

Report privately through GitHub security advisories on this repository
(Security → Report a vulnerability), not in a public issue. Include the
affected contract/function, a reproduction if you have one, and the impact
you expect. Please do not open public issues or pull requests for security
reports, and never include private keys or other secrets in a report.

## Scope and posture

- Contracts in `src/` are immutable (no proxies, no upgrade keys). The
  owner keys can pause the marketplace, rotate treasury/fees/registry
  pointer, whitelist payment tokens, authorize registry registrars, and
  tune factory/storefront parameters — they cannot move user credits,
  escrowed offers, or collection ownership. Fee/treasury changes are not
  snapshotted: they apply to settlement of existing listings, offers and
  reserved storefront ranges, and rotating the storefront voucher signer
  invalidates outstanding vouchers from the previous signer.
- A collection's primary-mint protocol fee and treasury are immutable at
  deploy. The collection owner is the creator, who controls sale state,
  royalties, metadata and proceeds — but cannot zero or redirect the
  protocol fee. Factory fee changes apply to new collections only.
- The registry is an open index: registration proves control of a contract
  that answers ERC-721 interface checks, not that the contract is an
  honest ERC-721. A fake collection can lie about ownership/transfers;
  the app/indexer must vet what it displays, and the registry owner can
  `forceDelist` a malicious collection (which also disables its listings
  and offers). Royalty/interface view calls into collections are
  gas-capped so a hostile collection cannot burn a buyer's whole budget.
- Listings have no expiry. A seller who transfers a listed token away and
  later reacquires it with approval intact makes the stale listing buyable
  again at its old price; sellers must cancel listings they no longer
  mean. Expired/invalidated storefront ranges permanently consume their
  unminted token ids.
- Ownership is single-step (`Ownable`): transferring any platform contract
  to a wrong address permanently bricks its admin functions (and, for a
  collection, proceeds withdrawal). Renouncing is disabled on every
  contract (`renounceOwnership` reverts). Verify `OWNER` before
  deploying; there is no recovery path for a wrong-address transfer.
- Proceeds, royalties, fees and refunds are pull credits; sales use
  checks-effects-interactions and transient-storage reentrancy guards
  (EIP-1153, available on Base); NFT delivery is `safeTransferFrom`, with
  token URI/supply and sale events settled before receiver callbacks.
  `withdrawTo` rescues a holder's own credits when it cannot receive.
- ERC-20 payments are pulled with a balance-delta check, so
  fee-on-transfer tokens cannot settle short. Only owner-whitelisted
  tokens can be used for new listings/offers; whitelisting a malicious or
  rebasing token is an owner decision with real consequences.
- EIP-2981 royalties are capped at `price - fee`; a broken or malformed
  royalty response degrades to royalty 0 instead of bricking the sale,
  and an excessive one is capped.
  Marketplace `ownerOf`/approval reads into collections are likewise
  gas-capped (250k) and strictly decoded, so a hostile collection
  cannot burn a counterparty's budget or return-bomb a settlement;
  escrowed offers stay cancellable without any collection call.
- ETH forced into a contract (selfdestruct/coinbase) is not owed to
  anyone by the credit accounting and cannot be swept; there is
  deliberately no admin sweep. Credits remain withdrawable, including
  via `withdrawTo`. If the treasury is a contract that cannot call
  `withdraw`, its accrued fees are stuck — verify it can act first.
  The full threat model, invariant list and residuals live in
  [`docs/AUDIT.md`](docs/AUDIT.md).
- `legacy/` contains previously deployed contracts kept for bytecode
  verification only; they are out of scope for new reports unless the
  issue also affects `src/`.

## Audit status (residual)

No independent third-party audit has been performed on this contract
system yet. The test suite (unit, fuzz and callback/reentrancy probes) is
the current assurance level. Before holding significant value, commission
an independent review and complete an end-to-end smoke test on Base with
real wallets. This residual is known and accepted until then — do not
treat deployment as audited.

## Secrets

No secrets, private keys or API keys belong in this repository, its tests,
its CI logs, or deployment manifests. `.env` is gitignored; deploy keys
live only in the operator's environment.
