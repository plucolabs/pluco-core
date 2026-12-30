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
  escrowed offers, or collection ownership.
- Proceeds, royalties, fees and refunds are pull credits; sales use
  checks-effects-interactions and reentrancy guards; NFT delivery is
  `safeTransferFrom`.
- ERC-20 payments are pulled with a balance-delta check, so
  fee-on-transfer tokens cannot settle short. Only owner-whitelisted
  tokens can be used for new listings/offers; whitelisting a malicious or
  rebasing token is an owner decision with real consequences.
- EIP-2981 royalty responses are validated strictly and capped at
  `price - fee`; a broken royalty response reverts the sale rather than
  guessing, and an excessive one is capped instead of bricking it.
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
