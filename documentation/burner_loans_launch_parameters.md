# Burner Loans launch parameter proposal

These are proposed settings, not a record of deployed configuration. Governance must approve the complete market configuration before activation.

<!-- prettier-ignore -->
| Parameter | USDS | USDe | Rationale |
| --- | --- | --- | --- |
| New borrowing | Enabled | Enabled | Approve both assets before launch |
| Borrow and extension fee | 0% | 0% | Base fee and both slopes are zero |
| Maximum LTV | 85% | 85% | One-point buffer below Morpho's 86% LLTV tier |
| Backing multiplier | 125% | 125% | With max LTV, prevents borrowing below either requirement |
| Term | 30 days | 30 days | Fixed term; users may extend |
| Maximum maturity horizon | 90 days | 90 days | Bounds extensions beyond the initial term |
| Fee utilization kink | 80% | 80% | Existing integration convention; all fee coefficients remain zero |
| Asset debt cap | 50,000 OHM | 50,000 OHM | Limits launch exposure from each asset |
| Third-party reward | 1%; max 100 USDS | 1%; max 100 USDe | Reasonable, capped incentive for third-party liquidation |
| Custody vault | sUSDS (`0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD`) | sUSDe (`0x9D39A5DE30e57443BfF2A8307A4256c8797A3497`) | Validate each vault's underlying asset before reuse |
| Withdraw as shares | No | Yes | sUSDe cooldown prevents synchronous underlying redemption; configure DepositManager and the market consistently |
| New custody asset capacity | 10,000,000 USDS | 10,000,000 USDe | Separate from OHM debt limits; preserve existing shared asset settings |
| New custody asset minimum deposit | 1 USDS | 1 USDe | Explicit admission minimum; both assets have 18 decimals |
| PRICE admission | Preserve the existing approved configuration | OCG activator admits through PriceConfigv2 if absent | PRICE and custody configuration execute atomically in OCG |
| PRICE feed | Existing feeds and strategy | Chainlink, RedStone and API3 USDe/USD; strict 1% deviation-filtered average, minimum two valid feeds; no moving average (see [asset configuration](./price.md#assets)) | Use market pricing; do not assume a permanent dollar peg |
| New PRICE feed maximum age | Existing setting | Chainlink and RedStone: 1 day (`86_400` seconds); API3: 25 hours (`90_000` seconds) | API3 receives the same one-hour heartbeat grace as existing API3 feeds |
| New PRICE feed launch expectation | Existing setting | $1 (`1e18` PRICE units), 1% (`100` bps) tolerance | Admission rejects a launch price outside $0.99–$1.01; subsequent pricing follows the feed |

## System configuration

Deploy shared DepositManager v1.1 under `olympus.policies.DepositManager`, reusing
ReceiptTokenManager. OCG configures both USDS/sUSDS and USDe/sUSDe. The existing v1.0 manager
and its deposits remain in place.

<!-- prettier-ignore -->
| Setting | Proposed value | Basis |
| --- | --- | --- |
| Global active debt cap | 100,000 OHM (`100_000e9`) | Aggregate launch limit |
| Referral fee share and whitelist | 0%; no initial referrers | Zero-fee launch |
| DepositManager operator namespace and period | `brn`; period `1` for Core | Burner Loans receipt namespace |
| DepositManager deployment | Shared v1.1 manager and its exact-manager configuration timelock; reuse existing ReceiptTokenManager | Keep existing v1.0 deposits; OCG selects/enables queue after manager initialization |
| Backing oracle | Deploy BackingOracle and its timelock separately; OCG initializes backing to $11.99 (`11_990_000_000_000_000_000`, 18 decimals) | Same Kernel; active and never enabled before OCG |
| Backing oracle configuration | Select its timelock; one-day notice and seven-day execution window | Separate shared-service administration |
| PRICE compatibility | OlympusPricev1_2 or PRICE major 2 | Preserve existing PRICE and Heart |
| PRICE configuration policy | Existing active PriceConfigv2 (`0x5c69f61D384e41b55699C3B10523Ed81c5ef9cbd`) | OCG admits missing USDe before activation |
| PriceCache | USD cache, 18 decimals; maximum age `300` seconds | Refresh pairs on demand |
| Payout routing | Fresh RevenueDistributor; both distributor flags true | USDS, sUSDS, USDe and sUSDe route to Treasury |
| Yield recipient | Unset; zero repurchase BPS and empty routes for all four assets | Future YRF V2 OCG selects the deployed compatible recipient through ADMIN |
| RevenueDistributor configuration | Deploy its independent configuration timelock, activate and enable it; select it as distributor config operator | DAO proposes delayed changes |
| RevenueDistributorTask | Deploy, activate and enable; 1,000,000 execution gas; 250,000 minimum attempt gas; 100,000 reserve gas | Run after yield collection |
| Initial inventory supply | None required; DAO multisig receives the inventory provider role | Mint shortfall within global cap |
| LiquidatorTask | Check at most 100 borrowers; liquidate at most 25; 10,000,000 execution gas | Bounded initial scan |
| YieldClaimerTask | 1,000,000 execution gas; 250,000 minimum attempt gas; 100,000 reserve gas | Explicit execution budget |
| Automation | Enable LiquidatorTask, YieldClaimerTask and RevenueDistributorTask in that order at Heart indexes 3, 4 and 5, immediately before Operator | Preserve existing task order |
| Operational roles | DAO: `burner_loans_admin`, `burner_loans_inventory_provider` and `revenue_distributor_admin`, `backing_admin` and `deposit_manager_admin`; existing emergency multisig: `emergency` | No permanent ADMIN grant |

The four Burner Loans queues and RevenueDistributor queue use one-day notice and a three-day inclusive execution window.
These are implementation constants, not new constructor arguments or mutable launch settings.
The existing seven-day fast re-enable grace period is retained for all fourteen Burner Loans policies, including Payout.
Emergency shutdown includes Payout and every Burner Loans policy with a local lifecycle, but excludes custody infrastructure (DepositManager) and shared infrastructure (PRICE, BackingOracle, PriceCache, RevenueDistributor, RevenueDistributorTask and Heart).
DAO fast restart must occur within each component's grace window; OCG retains ordinary enable authority after expiry.

Separate deployment sequences create the backing oracle, shared DepositManager v1.1, cache and distributor before the Burner Loans graph. Risk validates oracle compatibility at construction. The activator initializes the fresh oracle and selects/enables its queue before enabling Risk.
The proposal assumes deployments, FLOAN installation and policy activation are already complete, then admits missing USDe support into PRICE, assigns roles, selects services and controllers, configures custody and markets, and enables the stack in dependency order. Existing approved OHM and USDS PRICE configurations are retained; an already approved USDe configuration is also retained.
The fork test must execute the actual proposal before borrower operations on both assets and must not preconfigure the launch in its fixture.

## External Collateral And Liquidation Precedents

The comparison below records the research checkpoint from 27 August 2026. It is historical context, not a current on-chain parameter survey.
Each platform uses different liquidation mechanics, so similar percentages do not always measure
the same risk boundary.

The following conversions make the comparison easier:

```text
recognized collateral value = oracle market value * collateral factor
collateral factor = 1 - haircut
implied collateral-to-debt ratio = 1 / liquidation LTV
```

### Lending And Borrowing Markets

<!-- prettier-ignore -->
| Platform and market | Published limits | Collateral treatment | Relevance to Burner Loans |
| --- | --- | --- | --- |
| [Morpho Blue](https://docs.morpho.org/learn/concepts/blue/#governance-approved-lltv--irm) | Governance-approved LLTV tiers include 77%, 86%, and 91.5%. A position with LTV above the selected LLTV is liquidatable. | The market oracle supplies collateral value. The LLTV contains the market-value buffer. | This is the closest structural precedent. The 85% launch limit is one point below the 86% tier. |
| [Aave V3 Ethereum USDe onboarding](https://governance.aave.com/t/arfc-onboard-usde-to-aave-v3-on-ethereum/17690) | 72% maximum LTV and 75% liquidation threshold. | Aave used isolation mode, a $40 million debt ceiling, market pricing, and a $1.04 oracle cap. | This is a conservative admission case for uncorrelated USDe borrowing. |
| [Aave V3 Ethereum USDe stablecoin E-Mode](https://governance.aave.com/t/direct-to-aip-remove-usde-debt-ceiling-and-introduce-usde-stablecoins-e-mode/21876) | 90% maximum LTV and 93% liquidation threshold. | The limits apply when USDe collateral supports specified stablecoin debt. | The higher limits depend on asset correlation and restricted debt eligibility. |
| [Aave V3 Ethereum USDS governance review](https://governance.aave.com/t/arfc-remove-usds-as-collateral-and-increase-rf-across-all-aave-instances/23426/5) | The review recommended reducing maximum LTV from 75% to 0%. | A zero limit removes collateral eligibility instead of applying a larger haircut. | This shows that eligibility, caps, and LTV are separate risk controls. |
| [Hyperliquid portfolio margin pre-alpha](https://hyperliquid.gitbook.io/hyperliquid-docs/trading/portfolio-margin) | HYPE has a 50% LTV. Its liquidation threshold is 75% under Hyperliquid's formula. | HYPE supports USDC borrowing under low pre-alpha caps. Liquidation uses the complete portfolio account. | This is a direct LTV precedent, but the volatile collateral and portfolio model differ from Burner Loans. |

### Options And Perpetual Markets

Derivatives margin works differently from lending. No lender advances the full position notional as
principal. Margin secures future profit and loss on the derivative position. Initial and
maintenance percentages are therefore not LTVs.

<!-- prettier-ignore -->
| Platform and model | Margin limits | Collateral treatment | Relevance to Burner Loans |
| --- | --- | --- | --- |
| [Derive standard margin](https://docs.derive.xyz/docs/standard-margin-1) | Perpetual initial margin is 10%. Maintenance margin is 6.5%. | ETH receives 75% initial and 80% maintenance value. BTC receives 69.75% initial and 75% maintenance value. USDC depeg protection starts below $0.99. | Derive separates opening margin, maintenance margin, collateral haircuts, and stablecoin depeg protection. |
| [Deribit cross collateral](https://support.deribit.com/hc/en-us/articles/25944777203869-Cross-collateral-specifications) | The portfolio risk engine sets margin requirements instead of one loan LTV. | USDe has a 5% haircut, so 95% of its USD value supports margin. USDC has no haircut and USDT has 2%. | This is a direct precedent for discounting USDe collateral value. |
| [Hyperliquid standard perpetuals](https://hyperliquid.gitbook.io/hyperliquid-docs/trading/margining) | Initial margin equals position value divided by leverage. Maintenance margin is half the initial margin at maximum leverage. | Standard perpetuals use USDC margin. The system does not adjust USDC against USDT-denominated profit and loss. | This is a derivatives margin precedent, not a lending LTV precedent. |
| [Aevo cross collateral](https://docs.aevo.xyz/aevo-products/aevo-exchange/technical-architecture/collateral-framework) | The account risk engine applies initial and maintenance margin requirements. | Collateral ratios are 100% for USDC, 99% for USDT, 90% for ETH and WBTC, and 85% for weETH. | This shows explicit discounts for collateral liquidity and conversion risk. |

### Application To Burner Loans

Burner Loans uses gross oracle value for USDS and USDe. It does not apply a separate collateral
haircut. Therefore, its implicit collateral factor is 100%, and the 85% maximum LTV supplies the
complete market-value buffer.

Morpho provides the closest direct parameter precedent. The 85% launch value is below Morpho's 86%
LLTV tier and requires approximately 117.65% collateral value for each unit of debt value.

Aave demonstrates that market context changes a suitable limit. Its initial USDe listing used a
75% liquidation threshold. Its correlated stablecoin E-Mode used a 93% threshold with restricted
debt assets. Burner Loans uses 85% between these two cases and also limits each asset to 50,000 OHM.

Derive, Deribit, Hyperliquid, and Aevo do not provide a direct loan-LTV benchmark. Their margin
systems still show two useful controls: separate opening and liquidation buffers, and explicit
collateral discounts. Burner Loans can add an asset-specific haircut later if stress tests show that
gross oracle value overstates realizable collateral value.

The backing multiplier has no direct equivalent in these platforms. It protects the liquid backing
per borrowed OHM when the OHM market price is low. It remains separate from maximum LTV and any
future collateral haircut.

## Maximum LTV Precedent

Morpho defines liquidation LTV as the maximum debt percentage supported by collateral value, and
its governance-approved tiers include 86%. See Morpho's
[collateral and LTV definition](https://docs.morpho.org/developers/borrow/concepts/ltv/) and
[approved LLTV table](https://docs.morpho.org/learn/concepts/blue/#governance-approved-lltv--irm).
Burner Loans uses the same intuitive direction: a higher `maxLtvBps` permits more debt for the same
collateral. The launch value rounds the 86% precedent down to 85%, adding one percentage point of
conservatism and producing this market-value requirement:

```text
implied collateral-to-debt ratio = 1 / 85% = 117.6470588...%
```

This ratio is derived from `maxLtvBps`; it is not a separately configured limit.

## Why The Backing Multiplier Is 125%

At 100%, the backing branch permits a borrower to originate a position with collateral equal to the
liquid backing of its borrowed OHM before considering liquidation deductions. At 125%, the protected
backing requirement is 25% higher. The protocol then uses the larger of that requirement and the
85% maximum-LTV requirement.

Keeper rewards are calculated separately. A third-party caller receives the minimum of the
configured 1%, the 100-token cap, and collateral remaining above the 125% backing requirement.
Protocol liquidation callers receive no product reward.

## Worked Normal And Stress Cases

The examples use 100 OHM debt, $10.00 backing per OHM, an 85% maximum LTV, a 125% backing
multiplier, and $1.00 collateral unless stated otherwise. The tables show illustrative arithmetic. Current economic tests are under `src/test/policies/BurnerLoansRisk/`.

### Market And Backing Branches

<!-- prettier-ignore -->
| OHM market price | Debt market value | Market requirement | Backing requirement | Required collateral |
| --- | --- | --- | --- | --- |
| $12.00 | $1,200.00 | $1,411.77 | $1,250.00 | $1,411.77 |
| $10.00 | $1,000.00 | $1,176.48 | $1,250.00 | $1,250.00 |

Displayed values round up to two decimal places.

### Collateral Depeg Stress

A boundary position has 1,250 collateral tokens.

<!-- prettier-ignore -->
| Collateral price | Collateral value | Health factor | Value versus backing | Outcome |
| --- | --- | --- | --- | --- |
| $0.95 | $1,187.50 | 0.95 | 118.75% | Liquidatable |
| $0.80 | $1,000.00 | 0.80 | 100% | Covers liquid backing exactly |

A collateral value below $1,000.00 does not cover the liquid backing of the borrowed OHM.

### Keeper Reward Stress

<!-- prettier-ignore -->
| Liquidated collateral | Configured reward | Backing surplus | Keeper receives | Treasury receives |
| --- | --- | --- | --- | --- |
| $1,300.00 | $13.00 | $50.00 | $13.00 | $1,287.00 |
| $1,255.00 | $12.55 | $5.00 | $5.00 | $1,250.00 |

See [Burner Loans](./burner_loans.md#health-pricing-and-fees) for the general health, pricing,
backing, and fee mechanics.
