# pluco-core

[![CI](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?logo=github)](https://github.com/plucolabs/pluco-core/actions)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Solidity](https://img.shields.io/badge/Solidity-0.8.26-363636?logo=solidity)](foundry.toml)
[![Base](https://img.shields.io/badge/Base-8453-0052FF)](https://base.org)

Core PLUCO smart contracts on Base: the registry, the originals marketplace, the fixed-cap collections, the USDC settlement marketplace, and the draft PLUCOStorefrontV2 primary-sale storefront with signed voucher range reservations, fee-split mint-on-purchase, EIP-2981 royalties and voucher invalidation.

## Contracts

| Contract | Role |
| --- | --- |
| `VectolithRegistry.sol` / `VectolithRegistryV2.sol` | Onchain index of ERC-721 collections (artist, category, metadata URI, active flag). |
| `VectolithMarketplace.sol` | Non-custodial native-ETH listings with EIP-2981 royalties, protocol fee (cap 5%), escrowed offers, pull proceeds. |
| `PLUCOMarketplace.sol` | Hardened unified marketplace settlement with optional EIP-2981 and safe NFT delivery. |
| `PLUCOUSDCMarketplace.sol` | USDC (6 decimals) settlement successor for listings, offers, refunds and fees. |
| `VectolithOriginals.sol` / `VectolithOriginalsV2.sol` | Reference 1-of-1 collection with immutable supply and provenance. |
| `PLUCOCollection.sol` / `PLUCOCollectionFactory.sol` | Fixed-cap (200) ERC-721 collection with creator mint and EIP-2981 royalties. |
| `PLUCOOwnerMinter.sol` | Owner-only batch minter over an existing `PLUCOCollection`: mints a quantity to a recipient, no fees, no vouchers. |
| `VectolithCreatorAttestationV2.sol` | Opt-in EIP-712 signed-claim prototype. |
| `PLUCOStorefrontV2.sol` | Draft storefront: EIP-712 vouchers reserve token ranges; mint on purchase with fee split; EIP-2981; voucher invalidation. |

## Build and test

```bash
forge install foundry-rs/forge-std@v1.17.0 --no-commit
forge install OpenZeppelin/openzeppelin-contracts@v5.1.0 --no-commit
forge build
forge test -vvv
```

Compiler: solc 0.8.26, evmVersion cancun, optimizer 200 runs.

## Scripts

- `scripts/verify-base-deployment.sh` — checks the V1 Base deployment manifest in `art/deployments/base.json` against Base chain state and runtime bytecode.
- `scripts/verify-unified-marketplace.sh` — checks the unified marketplace deployment manifest against Base state and runtime bytecode.
- `scripts/verify-runtime-bytecode.py` — compares deployed runtime bytecode with a Foundry artifact; unit tests live in `scripts/test_verify_runtime_bytecode.py`.

## Licence

MIT
