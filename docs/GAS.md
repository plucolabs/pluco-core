# Gas snapshot

Measured with `forge test --gas-report` and `forge build --sizes`
(solc 0.8.26, cancun, optimizer 200 runs). Regenerate after contract
changes; treat these as a snapshot, not a promise — Base gas *price* is
separate from gas *used* (see `DEPLOY.md` for live cost estimation).
Medians move with the test-suite mix; deployment costs are the stable part.

## Deployment

| Contract | Deployment gas | Runtime size |
| --- | ---: | ---: |
| PlucoRegistry | 1,763,911 | 7,782 B |
| PlucoMarketplace | 2,708,771 | 11,905 B |
| PlucoFactory | 3,773,558 | 16,819 B |
| PlucoCreatorAttestation | 1,913,793 | 8,546 B |
| **Core system total** | **~10.16M** | |
| PlucoStorefront (optional) | 3,111,629 | 13,481 B |
| PlucoCollection (per creator, direct) | 2,453,872 | 10,561 B |

Plus small wiring transactions in `Deploy.s.sol` (registrar authorization,
optional payment-token whitelist, ownership handovers).

## Key operations (median gas from the test suite)

| Operation | Median |
| --- | ---: |
| Factory `create(name, symbol, royaltyBps, firstTokenURI)` — deploy + register + first mint | 2,642,116 |
| Factory `create(CreateParams)` — full terms | 2,636,745 |
| Registry `register` | 242,335 |
| Marketplace `list` (ETH) | 205,685 |
| Marketplace `buy` | 173,525 |
| Marketplace `makeOffer` (ETH, escrowed) | 221,440 |
| Marketplace `acceptOffer` | 175,137 |
| Marketplace `withdraw()` (ETH) | 35,723 |
| Collection `mint` (public) | 137,835 |
| Collection `ownerMint` | 123,491 |
| Storefront `reserve` | 334,374 |
| Storefront `mintOnPurchase` | 104,232 |

Factory launches are full deploys, not clones: ~2.64M gas buys a
self-contained collection contract with no shared implementation. A clone
factory would cut launch gas by roughly an order of magnitude at the cost
of a shared implementation contract; that tradeoff was rejected (see
README design decisions). Reentrancy guards use transient storage
(EIP-1153), which keeps guarded entry points cheaper than a storage guard.
