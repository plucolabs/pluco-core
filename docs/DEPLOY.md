# Deploy runbook — Pluco on Base mainnet

Base mainnet only (chain id 8453). `script/Deploy.s.sol` refuses any other
chain, and `scripts/deploy-base.sh` checks the RPC chain id before building.

One deploy creates the whole system: `PlucoRegistry`, `PlucoMarketplace`,
`PlucoFactory`, `PlucoCreatorAttestation`, and optionally
`PlucoStorefront`. The script wires the factory as a registry registrar,
whitelists an optional ERC-20 payment token, hands ownership to `OWNER`,
and writes `deployments/base.json`.

## Prerequisites

- Foundry v1.11.0 (`forge`, `cast`, `anvil`) — the version CI pins;
  use the same locally so bytecode and gas match
- Dependencies installed: `forge install foundry-rs/forge-std@v1.17.0 --no-commit`
  and `forge install OpenZeppelin/openzeppelin-contracts@v5.1.0 --no-commit`
- A funded deployer key on Base (see cost estimation below)
- `jq`, `python3`, `node` for the verify/manifest scripts

## 1. Configure

```bash
cp .env.example .env
```

Fill `.env` locally; never commit it (it is gitignored):

- `BASE_RPC_URL` — Base mainnet RPC endpoint
- `PRIVATE_KEY` — deployer private key (0x-prefixed)
- `OWNER` — final contract owner (default: deployer)
- `TREASURY` — receives protocol fees (default: `OWNER`). It must be
  able to call `withdraw`/`withdrawTo` (an EOA or a wallet that can
  execute calls); fees credited to a contract that cannot call are
  stuck. Same for `OWNER`: it must be able to send admin transactions.
- `MARKETPLACE_FEE_BPS` — marketplace fee, `<= 500` (default `250`)
- `PAYMENT_TOKEN` — optional ERC-20 to whitelist at launch, e.g. native
  Base USDC `0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913`; blank = ETH only.
  More tokens can be whitelisted later with `setPaymentToken`.
- `DEPLOY_STOREFRONT` — `true`/`false` (default `false`); when true,
  `VOUCHER_SIGNER` is required and `STOREFRONT_*` tune name/symbol/fees/caps
  (`STOREFRONT_FEE_BPS <= 1000`, `STOREFRONT_ROYALTY_BPS <= 2000`)

## 2. Estimate the cost before spending

First prove the whole flow locally, for free — this broadcasts the real
Deploy script (storefront included) against anvil reporting chain 8453
and asserts wiring, fees, ownership and a factory launch:

```bash
bash scripts/anvil-smoke.sh
```

Deployment gas is measured in [`GAS.md`](GAS.md): the core system is
~10.14M gas of contract creation plus a few small wiring transactions;
adding the storefront is ~3.11M more. Total cost = gas × gas price, and
Base gas prices move, so run the read-only preflight (config validation,
live gas price/balance, cost estimate with 25% headroom, nothing
broadcast), then estimate live if you want the raw numbers:

```bash
bash scripts/preflight-base.sh
```

```bash
set -a && . ./.env && set +a
cast chain-id --rpc-url "$BASE_RPC_URL"        # must print 8453
cast gas-price --rpc-url "$BASE_RPC_URL"       # wei per gas, right now
cast balance "$(cast wallet address "$PRIVATE_KEY")" --rpc-url "$BASE_RPC_URL"
forge build && forge test
# Dry-run simulation (no broadcast, no spend; manifest untouched —
# WRITE_MANIFEST defaults false and only deploy-base.sh enables it):
forge script script/Deploy.s.sol:Deploy --rpc-url "$BASE_RPC_URL"
```

The simulation prints estimated gas per transaction. Multiply the total by
the current gas price (add headroom for price movement between simulation
and broadcast) and confirm the deployer balance covers it. Mainnet gas is
real ETH; there is no undo.

## 3. Deploy

```bash
bash scripts/deploy-base.sh
```

The script validates every config value (owner/treasury non-zero, fee caps
checked before any truncating cast, payment token has code, storefront
signer/caps) before broadcasting anything, so a bad `.env` fails without
spending gas. This builds, broadcasts `script/Deploy.s.sol:Deploy`, and the script writes
`deployments/base.json` (chain, deployer, owner, treasury, contract
addresses; `storefront: null` when not deployed). If the manifest is ever
lost, `node scripts/write-manifest.mjs` rebuilds it from
`broadcast/Deploy.s.sol/8453/run-latest.json` and adds transaction hashes.

## 4. Verify on-chain

```bash
bash scripts/verify-deployment.sh            # defaults to deployments/base.json
```

Checks the manifest chain id, runtime bytecode of every contract against
the local artifacts (storefront only when present in the manifest), owners,
treasury, registry pointers, factory registrar wiring, that the
marketplace is not paused, that marketplace/factory/storefront fees are
exactly the expected values (250 bps each by default; override with
`EXPECTED_MARKETPLACE_FEE_BPS` / `EXPECTED_FACTORY_FEE_BPS` /
`EXPECTED_STOREFRONT_FEE_BPS` if the owner changed one after deployment),
storefront royalty within cap with a voucher signer set, and — when
`PAYMENT_TOKEN` is set — that the token is whitelisted. Then verify sources on BaseScan (optional, needs `BASESCAN_API_KEY`):

```bash
forge verify-contract --chain 8453 --etherscan-api-key "$BASESCAN_API_KEY" \
  <address> src/PlucoMarketplace.sol:PlucoMarketplace
# repeat per contract with its src/ path
```

## 5. Post-deploy checklist

- `cast call <registry> "registrars(address)(bool)" <factory>` prints `true`
- `cast call <marketplace> "feeBps()(uint96)"` matches `MARKETPLACE_FEE_BPS`
- `cast call <marketplace> "allowedPaymentTokens(address)(bool)" <token>`
  matches your `PAYMENT_TOKEN` choice
- Launch a test collection through the factory and confirm it appears in
  `registry.page(0, 1)` with the creator as artist, then list/buy it
- Point the app config at the manifest addresses (registry, marketplace,
  factory, creatorAttestation, storefront when deployed)
- Commit `deployments/base.json` so the addresses are recorded in git

## Rotation / rollback

Contracts are immutable (no proxies). The owner can rotate `treasury`,
fees, the marketplace registry pointer, payment-token whitelist, factory
treasury/fee for future collections, and the storefront voucher signer;
the marketplace can be paused (refunds/withdrawals stay open). Note the
factory's registry pointer is immutable: pointing the marketplace at a new
registry without a matching new factory means factory launches keep
registering in the old registry and will not trade. Fee/treasury changes
apply to existing listings/offers/ranges at settlement, and signer
rotation invalidates outstanding vouchers. Anything beyond that is a
replacement deploy + app config cutover — existing collections and credits
on the old marketplace keep working there until withdrawn. See the design
decisions in the root README and the admin-trust notes in `SECURITY.md`.
