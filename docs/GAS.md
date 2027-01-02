# Gas snapshot

Measured with `forge test --gas-report` and `forge build --sizes`
(solc 0.8.26, cancun, optimizer 200 runs). Regenerate after contract
changes; treat these as a snapshot, not a promise — Base gas *price* is
separate from gas *used* (see `DEPLOY.md` for live cost estimation).
Medians move with the test-suite mix; deployment costs are the stable part.

## Deployment

| Contract | Deployment gas | Runtime size |
| --- | ---: | ---: |
| PlucoRegistry | 1,918,167 | 8,495 B |
| PlucoMarketplace | 2,647,546 | 11,622 B |
| PlucoFactory | 4,061,886 | 18,313 B |
| PlucoCreatorAttestation | 1,895,394 | 8,461 B |
| **Core system total** | **~10.52M** | |
| PlucoStorefront (optional) | 3,241,254 | 14,069 B |
| PlucoCollection (per creator, direct) | 2,632,890 | 11,166 B |

Plus small wiring transactions in `Deploy.s.sol` (registrar authorization,
optional payment-token whitelist, ownership handovers).

## Key operations (median gas from the test suite)

| Operation | Median |
| --- | ---: |
| Factory `create(name, symbol, royaltyBps, firstTokenURI)` — deploy + register + first mint | 2,817,916 |
| Factory `create(CreateParams)` — full terms | 2,802,674 |
| Registry `register` | 241,958 |
| Marketplace `list` (ETH) | 203,644 |
| Marketplace `buy` | 175,129 |
| Marketplace `makeOffer` (ETH, escrowed) | 219,298 |
| Marketplace `acceptOffer` | 172,866 |
| Marketplace `withdraw()` (ETH) | 35,752 |
| Collection `mint` (public) | 137,958 |
| Collection `ownerMint` | 123,584 |
| Storefront `reserve` | 334,446 |
| Storefront `mintOnPurchase` | 165,717 |

Factory launches are full deploys, not clones: ~2.82M gas buys a
self-contained collection contract with no shared implementation. A clone
factory would cut launch gas by roughly an order of magnitude at the cost
of a shared implementation contract; that tradeoff was rejected (see
README design decisions). Reentrancy guards use transient storage
(EIP-1153), which keeps guarded entry points cheaper than a storage guard.
