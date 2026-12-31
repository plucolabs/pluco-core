# Legacy deployed contracts

These sources are the contracts already deployed on Base mainnet. They are
kept **only for bytecode verification** against the live deployments — do not
deploy them again, and do not build new features on them. The current system
is in `../src/` (see the root README).

| Contract | Deployed address (Base, chain 8453) |
| --- | --- |
| `VectolithRegistry.sol` | `0x9218b355bb2e69a0f53e072c697e74e1ad63f9ff` |
| `VectolithMarketplace.sol` | `0x0bbdc74bd7144a32f29196753fd7727995df8e3c` |
| `VectolithOriginals.sol` | `0x1f49c091da217f73493a5b517f490865dbabe15d` |

The full deployment record (owner, treasury, settings, transaction hashes,
pinned runtime hash for the originals collection) is in
[`deployments/base.json`](deployments/base.json).

## Why they are separate

`foundry.toml` sets `src = "src"`, so `legacy/` is excluded from the default
build, tests and coverage. The deployed contracts are immutable; keeping
their exact sources here lets anyone confirm that the bytecode on Base
matches this code, without the old names leaking into the current system.

## Compile legacy standalone

```bash
FOUNDRY_SRC=legacy FOUNDRY_OUT=out-legacy \
FOUNDRY_TEST=/tmp/pluco-empty-test FOUNDRY_SCRIPT=/tmp/pluco-empty-script \
forge build --force
# artifacts land in out-legacy/<Contract>.sol/<Contract>.json
```

## Verify against Base

```bash
bash scripts/verify-base-deployment.sh
```

That script compiles `legacy/` as above, then checks the manifest in
`legacy/deployments/base.json` against Base RPC state: deployment
transactions, runtime bytecode (registry and marketplace matched to the
legacy artifacts; originals matched to its pinned runtime hash, since the
deployed instance predates `contractURI`), ownership, treasury, fees,
supply, mint price, registry activity and royalties.
