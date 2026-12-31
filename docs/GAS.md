# Gas snapshot

Measured with `forge test --gas-report` and `forge build --sizes`
(solc 0.8.26, cancun, optimizer 200 runs). Regenerate after contract
changes; treat these as a snapshot, not a promise — Base gas *price* is
separate from gas *used* (see `DEPLOY.md` for live cost estimation).
Medians move with the test-suite mix; deployment costs are the stable part.

## Deployment

| Contract | Deployment gas | Runtime size |
| --- | ---: | ---: |
| PlucoRegistry | 1,797,472 | 7,937 B |
| PlucoMarketplace | 2,634,147 | 11,560 B |
| PlucoFactory | 3,791,153 | 17,061 B |
| PlucoCreatorAttestation | 1,913,793 | 8,546 B |
| **Core system total** | **~10.14M** | |
| PlucoStorefront (optional) | 3,112,763 | 13,481 B |
| PlucoCollection (per creator, direct) | 2,498,332 | 10,769 B |

Plus small wiring transactions in `Deploy.s.sol` (registrar authorization,
optional payment-token whitelist, ownership handovers).

## Key operations (median gas from the test suite)

| Operation | Median |
| --- | ---: |
| Factory `create(name, symbol, royaltyBps, firstTokenURI)` — deploy + register + first mint | 2,684,046 |
| Factory `create(CreateParams)` — full terms | 2,678,612 |
| Registry `register` | 242,413 |
| Marketplace `list` (ETH) | 204,267 |
| Marketplace `buy` | 171,621 |
| Marketplace `makeOffer` (ETH, escrowed) | 219,453 |
| Marketplace `acceptOffer` | 173,789 |
| Marketplace `withdraw()` (ETH) | 35,723 |
| Collection `mint` (public) | 137,909 |
| Collection `ownerMint` | 123,580 |
| Storefront `reserve` | 333,994 |
| Storefront `mintOnPurchase` | 165,679 |

Factory launches are full deploys, not clones: ~2.68M gas buys a
self-contained collection contract with no shared implementation. A clone
factory would cut launch gas by roughly an order of magnitude at the cost
of a shared implementation contract; that tradeoff was rejected (see
README design decisions). Reentrancy guards use transient storage
(EIP-1153), which keeps guarded entry points cheaper than a storage guard.
