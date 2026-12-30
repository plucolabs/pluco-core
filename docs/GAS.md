# Gas snapshot

Measured with `forge test --gas-report` and `forge build --sizes`
(solc 0.8.26, cancun, optimizer 200 runs). Regenerate after contract
changes; treat these as a snapshot, not a promise — Base gas *price* is
separate from gas *used* (see `DEPLOY.md` for live cost estimation).

## Deployment

| Contract | Deployment gas | Runtime size |
| --- | ---: | ---: |
| PlucoRegistry | 1,661,419 | 7,308 B |
| PlucoMarketplace | 2,634,380 | 11,459 B |
| PlucoFactory | 3,529,861 | 15,840 B |
| PlucoCreatorAttestation | 1,910,316 | 8,530 B |
| **Core system total** | **~9.74M** | |
| PlucoStorefront (optional) | 3,042,450 | 12,955 B |
| PlucoCollection (per creator, direct) | 2,472,509 | 10,441 B |

Plus small wiring transactions in `Deploy.s.sol` (registrar authorization,
optional payment-token whitelist, ownership handovers).

## Key operations (median gas from the test suite)

| Operation | Median |
| --- | ---: |
| Factory `create(name, symbol, royaltyBps, firstTokenURI)` — deploy + register + first mint | 2,703,992 |
| Factory `create(CreateParams)` — full terms | 2,674,662 |
| Registry `register` | 240,091 |
| Marketplace `list` (ETH) | 203,145 |
| Marketplace `buy` | 176,112 |
| Marketplace `makeOffer` (ETH, escrowed) | 218,903 |
| Marketplace `acceptOffer` | 177,741 |
| Marketplace `withdraw()` (ETH) | 40,341 |
| Collection `mint` (public) | 147,043 |
| Collection `ownerMint` | 123,191 |
| Storefront `reserve` | 331,250 |
| Storefront `mintOnPurchase` | 107,960 |

Factory launches are full deploys, not clones: ~2.70M gas buys a
self-contained collection contract with no shared implementation. A clone
factory would cut launch gas by roughly an order of magnitude at the cost
of a shared implementation contract; that tradeoff was rejected (see
README design decisions).
