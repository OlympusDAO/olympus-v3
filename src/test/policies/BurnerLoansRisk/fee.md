# BurnerLoansRisk.fee coverage plan

> Referral scenarios supplement the retained gross-fee cases. The API accepts referrer and returns protocolFee/referralFee; mappings identify both calculation and allocation proof.

Source: [fee](../../../policies/burnerloans/BurnerLoansRisk.sol#L409). Coverage is recorded in the Test column; legacy references alone do not prove the rewritten API.

## Domains and notation

Scenario scope: `BLRISK-FEE` identifies this contract/function.

Permissionless view; canonical FLOAN market ID supplied, market debt token must match Risk OHM. principal:uint256 OHM, duration:uint48 seconds, snapshot prices:uint256. Utilization uses canonical market principal BEFORE the requested borrow; debt above cfg.debtCap rejects rather than clamps. Fee is returned in raw underlying collateral units, even when exits return vault shares. The API returns protocolFee and referralFee whose sum is the gross fee, not utilization or a fee rate; intermediate values below are independent working, not additional return fields.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Local policy lifecycle

All inputs and required services are otherwise valid. Earlier local transition/authorization guards follow concrete source ordering.

| ID | Caller | Local active | Local enabled | Expected execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLRISK-FEE-L01 | Fuzz all callers | true | true | Same valid function result | No changes on rejection | Covered: [test][test_givenOperational_whenCalled], [test][test_givenReEnabled_whenCalled] |
| BLRISK-FEE-L02 | Fuzz all callers | true | false | NotEnabled() | No changes on rejection | Covered: [test][test_givenDisabled_whenCalled_reverts] |
| BLRISK-FEE-L03 | Fuzz all callers | false | true | BurnerLoans_PolicyNotActive(Risk) | No changes on rejection | Covered: [test][test_givenInactive_whenCalled_reverts] |
| BLRISK-FEE-L04 | Fuzz all callers | false | false | BurnerLoans_PolicyNotActive(Risk) | No changes on rejection | Covered: [test][test_givenInactiveAndDisabled_whenCalled_reverts] |

## Invalid inputs

| ID | Caller | Invalid parameter | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLRISK-FEE-I02 | Fuzz all callers | Market debt>0; cap=0 | BurnerLoans_InvalidCap() | Unchanged; no committed logs | Covered: [test][test_givenZeroCap_whenFeeQuoted_reverts] |
| BLRISK-FEE-I03 | Fuzz all callers | Market debt>cap>0 | BurnerLoans_InvalidCap() | Unchanged; no committed logs | Covered: [test][test_givenDebtAboveCap_whenFeeQuoted_reverts] |
| BLRISK-FEE-I07 | Fuzz all callers | duration=0; debt>0 and cap=0 | BurnerLoans_InvalidCap() | Unchanged; no committed logs | Covered: [test][test_givenZeroDurationAndZeroCap_whenFeeQuoted_reverts] |
| BLRISK-FEE-I08 | Fuzz all callers | duration=0; collateral price=0 | BurnerLoans_InvalidPrice() | Unchanged; no committed logs | Covered: [test][test_whenCollateralPriceIsZero_whenDurationIsZero_reverts] |
| BLRISK-FEE-I09 | Fuzz all callers | Market ID does not exist | FLOAN_InvalidMarket(marketId) | Unchanged; no committed logs | Covered: [test][test_whenMarketMissing_reverts] |

## Zero values and flat curves

These are successful read-only calculations; they are not invalid inputs. All other configuration and snapshot requirements still apply.

| ID | Caller | Calculation context | Execution / return | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLRISK-FEE-I01 | Fuzz all callers | Market debt=0; cap=0; valid prices | Utilization=0; calculate base fee | Independent value calculation; no state, token or event changes | Covered: [test][test_givenEmptyMarketZeroCap_whenFeeQuoted] |
| BLRISK-FEE-I04 | Fuzz all callers | kink=0; both slopes=0 | Flat base fee | Independent value calculation; no state, token or event changes | Covered: [test][test_givenZeroKinkFlatCurve_whenFeeQuoted] |
| BLRISK-FEE-I05 | Fuzz all callers | Valid calculations; principal=0 | Fee=0 | Independent value calculation; no state, token or event changes | Covered: [test][test_givenZeroPrincipal_whenFeeQuoted] |
| BLRISK-FEE-I06 | Fuzz all callers | Valid calculations; duration=0 | Fee=0; configuration/utilization calculations still run | Independent value calculation; no state, token or event changes | Covered: [test][test_givenZeroDuration_whenFeeQuoted] |

## Numeric boundaries and arithmetic

| ID | Caller | Numeric input / arithmetic condition | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLRISK-FEE-N01 | Fuzz all callers | Positive representable fee and duration; seed 1 and MAX48 seconds | ceil(requiredAssets*feeRate*duration/(1e18*termLength)) | Round the gross fee up once; no state changes | Covered: [test][test_whenDurationAndPrincipalAreRepresentable], [test][test_whenPrincipalAndDurationEndpoints], [test][test_whenSnapshotFieldsAreMaximum] |
| BLRISK-FEE-N02 | Fuzz all callers | Final duration-scaled fee exceeds MAX256 | `Panic(0x11)` | Unchanged; no committed logs | Covered: [test][test_whenDurationScaledFeeOverflows_reverts] |
| BLRISK-FEE-N03 | Fuzz all callers | A called Math.mulDiv quotient exceeds MAX256; preceding operations representable | `Panic(0x11)` | Unchanged; no committed logs | Covered: [test][test_whenRequiredDebtValueOverflows_reverts] |
| BLRISK-FEE-N04 | Fuzz all callers | A called Math.mulDiv with ceil rounding floor quotient equals MAX256 with nonzero remainder; preceding operations representable | `Panic(0x11)` | Unchanged; no committed logs | Covered: [test][test_whenBackingRoundUpOverflows_thenFeeAndHealthRevert] |

## Successful execution

Fixed for this table: Accounting / events: Independent value calculation; no state, token or event changes.

| ID | Caller | Operation / pre-state | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLRISK-FEE-P01 | Fuzz all callers | Debt<cap; representable arithmetic | Utilization=ceil(debt*1e18/cap) | Covered: [test][test_whenUtilizationIsRoundedUp], [test][test_whenUtilizationRoundsUp] |
| BLRISK-FEE-P02 | Fuzz all callers | Debt=cap>0 | Utilization=1e18 | Covered: [test][test_givenAtCap_whenFeeQuoted] |
| BLRISK-FEE-P03 | Fuzz all callers | kink>0; utilization below kink | Pre-kink slope calculation | Covered: [test][test_givenBeforeKink_whenFeeQuoted] |
| BLRISK-FEE-P04 | Fuzz all callers | utilization equals kink | Exact continuous kink fee | Covered: [test][test_givenAtKink_whenFeeQuoted] |
| BLRISK-FEE-P05 | Fuzz all callers | utilization above kink | Post-kink slope calculation | Covered: [test][test_givenAfterKink_whenFeeQuoted] |

## Fixed utilization curve and fee outputs

Fixed caller; no caller or arithmetic fuzzing in these rows. Defaults: OHM decimals=9, collateral decimals=18, all three snapshot USD fields=1e18, principal=1e9, maxLtvBps=10000, backingMultiplierBps=10000, terms=1. Required collateral R=1e18 raw units: one OHM requires $1, converted to one collateral token. Curve is base=25, kink=8000, pre=100, post=900 bps. Market cap=1e18 raw OHM, so utilization WAD equals the fixed pre-existing market debt shown below. Debt is already recorded on FLOAN; requested principal does not enter utilization. Hard-code every fee and retain the working in test comments.

| ID | Caller | Pre-existing market debt | Working for rate / fee | Expected fee, raw collateral | Test |
| --- | --- | --- | --- | --- | --- |
| BLRISK-FEE-P06 | Fixed caller | 0 | Base 25 bps; R times 0.0025 | 2500000000000000 | Covered: [test][test_givenDefaultCurve_whenUtilizationIsZero], [test][test_givenDefaultCurve_whenUtilizationIsZero_whenRiskIsCalled] |
| BLRISK-FEE-P07 | Fixed caller | 400000000000000000 | Half the pre-kink increase: 25+50=75 bps | 7500000000000000 | Covered: [test][test_givenDefaultCurve_whenUtilizationIsPreKinkMidpoint], [test][test_givenDefaultCurve_whenUtilizationIsPreKinkMidpoint_whenRiskIsCalled] |
| BLRISK-FEE-N05 | Fixed caller | 799999999999999999 | Pre contribution=floor((8e17-1)/80)=9999999999999999; add base 2500000000000000 | 12499999999999999 | Covered: [test][test_givenDefaultCurve_whenUtilizationIsOneWadBelowKink], [test][test_givenDefaultCurve_whenUtilizationIsOneWadBelowKink_whenRiskIsCalled] |
| BLRISK-FEE-P08 | Fixed caller | 800000000000000000 | Full pre increase: 25+100=125 bps | 12500000000000000 | Covered: [test][test_givenDefaultCurve_whenUtilizationIsAtKink], [test][test_givenDefaultCurve_whenUtilizationIsAtKink_whenRiskIsCalled] |
| BLRISK-FEE-N06 | Fixed caller | 800000000000000001 | First post fraction=floor(900/2000)=0 WAD units; rate stays 125 bps | 12500000000000000 | Covered: [test][test_givenDefaultCurve_whenUtilizationIsOneWadAboveKink], [test][test_givenDefaultCurve_whenUtilizationIsOneWadAboveKink_whenRiskIsCalled] |
| BLRISK-FEE-P09 | Fixed caller | 900000000000000000 | Half post increase: 25+100+450=575 bps | 57500000000000000 | Covered: [test][test_givenDefaultCurve_whenUtilizationIsPostKinkMidpoint], [test][test_givenDefaultCurve_whenUtilizationIsPostKinkMidpoint_whenRiskIsCalled] |
| BLRISK-FEE-P10 | Fixed caller | 1000000000000000000 | Full curve: 25+100+900=1025 bps | 102500000000000000 | Covered: [test][test_givenDefaultCurve_whenUtilizationIsFull], [test][test_givenDefaultCurve_whenUtilizationIsFull_whenRiskIsCalled] |

## Precision, dust and duration rounding

Use fixed inputs and literal outputs. Each case supplies its complete deviations from the defaults above. Intermediate conversions round up; curve slope contributions round down; gross fee rounds up once after scaling by duration. Do not derive expected values by calling LoanMath, Risk or a preview.

| ID | Caller | Fixed deviations / required collateral | Independent working | Expected fee, raw collateral | Test |
| --- | --- | --- | --- | --- | --- |
| BLRISK-FEE-N07 | Fixed caller | Valid linear curve base=0,kink=5000,pre=5000,post=5000; market debt=999999999,cap=1000000000; principal=1000e9 gives R=1000e18 | Utilization=999999999000000000; fee rate equals utilization; 1000e18 times 0.999999999 | 999999999000000000000 | Covered: [test][test_whenUtilizationIsNearCap], [test][test_givenLinearCurve_whenUtilizationIsNearCap] |
| BLRISK-FEE-N08 | Fixed caller | Same valid linear curve; market debt=1,cap=1e36; principal=1e9 gives R=1e18 | ceil(1e18/1e36)=1 utilization WAD unit; pre-kink contribution=1; ceil(1e18*1/1e18)=1 | 1 | Covered: [test][test_whenNonzeroDebtIsTiny], [test][test_givenLinearCurve_whenDebtIsTiny] |
| BLRISK-FEE-N09 | Fixed caller | Flat curve base=1,kink=0,pre=post=0; principal=1 raw OHM; collateral decimals=6 | Required USD=1e9; R=ceil(1e9*1e6/1e18)=1; fee=ceil(1/10000)=1 | 1 | Covered: [test][test_givenFlatCurve_whenPrincipalIsOneRawOhmUnit] |
| BLRISK-FEE-N10 | Fixed caller | Flat 1-bps curve; principal=1000e9; collateral decimals=6; terms=3 | R=1000e6; fee/term=100000; three terms=300000 | 300000 | Covered: [test][test_givenFlatCurve_whenThreeTermsAreQuoted] |
| BLRISK-FEE-N11 | Fixed caller | Flat 1-bps curve; principal=1 raw OHM; collateral decimals=6; terms=3 | R=1; ceil(3/10000) across the entire duration | 1 | Covered: [test][test_givenDustFee_whenThreeTermsAreQuoted] |
| BLRISK-FEE-N12 | Fixed caller | Flat 1-bps curve; principal=1 raw OHM; collateral decimals=6; terms=MAX16=65535 | R=1; ceil(65535/10000) across the entire duration | 7 | Covered: [test][test_givenDustFee_whenMaximumTermsAreQuoted] |
| BLRISK-FEE-N13 | Fixed caller | Flat 1-bps curve; collateral decimals=0; principal=9999e9 gives R=9999 | ceil(9999/10000)=1 | 1 | Covered: [test][test_givenFlatCurve_whenFeeIsImmediatelyBelowAnInteger] |
| BLRISK-FEE-N14 | Fixed caller | Same; principal=10000e9 gives R=10000 | Exact 10000/10000=1 | 1 | Covered: [test][test_givenFlatCurve_whenFeeIsExactlyAnInteger] |
| BLRISK-FEE-N15 | Fixed caller | Same; principal=10001e9 gives R=10001 | ceil(10001/10000)=2 | 2 | Covered: [test][test_givenFlatCurve_whenFeeIsImmediatelyAboveAnInteger] |
| BLRISK-FEE-N16 | Fixed caller | Flat 100%-fee curve; maxLtv=multiplier=10000; snapshot OHM/backing=1e9, collateral=1e6; collateral decimals=6; principal=MAX256; terms=1 | Debt USD=MAX256; collateral conversion is identity; rate=1e18 | MAX256; valid full-precision intermediates | Covered: [test][test_whenPrincipalAndDurationEndpoints] |
| BLRISK-FEE-P11 | Fixed caller | Flat curve base=25,kink=0,pre=post=0; R=1e18 | Legal zero-kink curve is flat; 25/10000 of one collateral token | 2500000000000000 | Covered: [test][test_whenFlatBase] |
| BLRISK-FEE-P12 | Fixed caller | All fee components zero; valid R>0 | Rate=0, so rounding creates no fee | 0 | Covered: [test][test_whenZeroCurve] |

## Required collateral and decimal-scale examples

Fixed caller. Defaults: principal=1e9, OHM decimals=9, collateral decimals=6, PRICE decimals=18, flat fee base=100 bps, terms=1, maxLtv=10000, backing multiplier=10000, collateral/USD=1e18. Supply synthetic snapshots directly; no cache/oracle refresh is expected.

| ID | Caller | OHM / backing USD per token | Other deviation | Required collateral working | Expected fee | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLRISK-FEE-P13 | Fixed caller | 2e18 / 1e18 | None | Market binds at $2; R=2000000 | 20000 | Covered: [test][test_whenMarketRequirement] |
| BLRISK-FEE-P14 | Fixed caller | 1e18 / 2e18 | None | Backing binds at $2; R=2000000 | 20000 | Covered: [test][test_whenBackingRequirement] |
| BLRISK-FEE-P15 | Fixed caller | 2e18 / 2e18 | None | Equal $2 requirements; not their sum; R=2000000 | 20000 | Covered: [test][test_whenEqualRequirements] |
| BLRISK-FEE-P16 | Fixed caller | 2e18 / 1e18 | maxLtv=5000 | Market requires $4; R=4000000 | 40000 | Covered: [test][test_whenDiscountedLtv] |
| BLRISK-FEE-P17 | Fixed caller | 1e18 / 2e18 | Backing multiplier=12500 | Backing requires $2.50; R=2500000 | 25000 | Covered: [test][test_whenBackingMultiplier] |
| BLRISK-FEE-N17 | Fixed caller | 1e18 / 1e18 | Collateral/USD=3e18 | R=ceil(1e6/3)=333334; ceil(R/100)=3334 | 3334 | Covered: [test][test_whenCollateralConversionRoundsUp] |
| BLRISK-FEE-N18 | Fixed caller | 1e6 / 1e6 | PRICE decimals=6; collateral/USD=1e6 | Same $1 requirement; R=1000000 | 10000 | Covered: [test][test_whenSixPriceDecimals] |
| BLRISK-FEE-N19 | Fixed caller | 1e18 / 1e18 | OHM decimals=18; principal=1e18; collateral decimals=18 | Same $1 requirement; R=1e18 | 10000000000000000 | Covered: [test][test_whenEighteenOhmDecimals] |
| BLRISK-FEE-N20 | Fixed caller | 1e6 / 1e6 | PRICE decimals=6; collateral/USD=1e6; collateral decimals=18 | R=1e18; output follows collateral decimals, not PRICE | 10000000000000000 | Covered: [test][test_whenSixPriceEighteenCollateralDecimals] |

## Canonical market context and isolation

Risk active/enabled. Use the default fixed curve and stable prices unless specified. Change one context at a time. These are read-only quotes, not token-routing or borrowing-cap admission tests.

| ID | Caller | Context / fault | Execution / expected fee | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLRISK-FEE-D01 | Fuzz all callers | Existing market uses a different debt token; principal positive | BurnerLoansRisk_InvalidMarket(marketId) | No Core, token or mutable snapshot call | Covered: [test][test_whenDebtTokenDiffers_reverts] |
| BLRISK-FEE-D02 | Fuzz all callers | Existing market has incompatible product configId | BurnerLoans_IncompatibleMarketConfig(marketId,configId) | No state changes | Covered: [test][test_whenMarketSchemaDiffers_reverts] |
| BLRISK-FEE-P18 | Fixed caller | Selected market debt=3,cap=4; other market debt/global funding changes independently | 11875000000000000 | Only supplied market utilization enters the quote; do not read Inventory global utilization | Covered: [test][test_givenAnotherMarketHasDebt_whenSelectedMarketFeeIsQuoted], [test][test_givenGlobalFundingChanges_whenSelectedMarketFeeQuoted] |
| BLRISK-FEE-P19 | Fixed caller | Debt=4e17,cap=1e18; requested principal raised from 1e9 to 2e9 | Fee doubles to 15000000000000000 | Requested principal scales the requirement, not pre-borrow utilization | Covered: [test][test_givenExistingMarketDebt_whenRequestedPrincipalDoubles] |
| BLRISK-FEE-P20 | Fixed caller | Same economics as P07, but market exits change to shares | 7500000000000000 raw underlying units | No vault share-price read or fee denomination change | Covered: [test][test_whenMarketExitsAsShares] |
| BLRISK-FEE-P21 | Fixed caller | Core selects another Risk; quote this old still-active/enabled Risk directly | Own canonical market quote remains available | No Core-selection lookup or implied retirement gate | Covered: [test][test_givenReplacementSelected_whenOldRiskQuoted] |

## Shared assertions

Guarantee kink-adjacent debts where ceil(debt\*WAD/cap) crosses it; do not rely on random generation. Seed type maximum of every snapshot field/principal and UINT48_MAX duration in seconds. Independent fee examples prove units and rounding.

- [x] Review these expectations.
- [x] Implement named Foundry tests and boundary seed drivers.
- [x] Map each row to passing tests.

## Legacy regression cases to retain

Port high-precision kink±one WAD utilization unit, near-cap utilization avoiding basis-point quantization, fractional raw OHM principal, sum curve boundaries and one final ceiling after duration scaling. Legacy zero-kink helper allowed a slope in isolated math harness, but production validated configuration allows only flat zero-kink curves: separate reachable from synthetic calculator cases.

## Original zero-kink helper regressions

Preserve the original helper-level inputs exactly. The legacy math helper supports a nonzero slope at zero kink, while the existing product validator rejects that configuration. These cases belong to the internal LoanMath test file and do not claim to establish acceptance through Risk.validateFeeConfig. No behavior change to that policy is approved here.

| ID | Caller | Original helper inputs / working | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLRISK-FEE-N21 | Fixed caller | U=0.9e18; base=25,kink=0,pre=1000,post=0; 25 bps + 90%*1000 bps | Rate=92500000000000000 WAD | Covered: [test][test_givenZeroKink_whenSlopeIsNonzero] |
| BLRISK-FEE-N22 | Fixed caller | U=999999999000000000; base=0,kink=0,pre=3333,post=0; floor(U*3333/10000) | Rate=333299999666700000 WAD | Covered: [test][test_givenZeroKink_whenSlopeContributionHasRemainder] |
| BLRISK-FEE-N23 | Fixed caller | U=999999999000000000; base=0,kink=0,pre=10000,post=0 | Rate=999999999000000000 WAD | Covered: [test][test_givenZeroKink_whenUtilizationIsNearCap] |
| BLRISK-FEE-N24 | Fixed caller | Same original zero-kink rate as N23; required collateral=1000e18 | Fee=999999999000000000000 raw collateral | Covered: [test][test_givenZeroKink_whenNearCapBorrowFeeIsCalculated] |
| BLRISK-FEE-P22 | Fixed caller | Default valid curve at kink, kink+0.0001e18 and 0.9e18 | Exact kink rate=12500000000000000; subsequent rates nondecreasing | Covered: [test][test_givenDefaultCurve_whenCrossingKink] |
| BLRISK-FEE-P23 | Fuzz utilization A in 0..1e18; B in A..1e18, with explicit endpoints | Default valid curve; compare independent ordered inputs | Rate(B)>=Rate(A); no case-selecting success/error branches | Covered: [test][test_givenDefaultCurve_whenUtilizationIncreases], [test][test_givenDefaultCurve_whenUtilizationEndpointsAreCompared] |

| ID | Caller | Original helper inputs / working | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLRISK-FEE-N25 | Fixed caller | Required collateral=1000e6; rate=1e14 WAD (1 bps); ceil(1000e6/10000) | 100000 raw collateral units | Covered: [test][test_whenBorrowFeeIsCalculated] |

## Referral fee sharing: review draft

Risk.fee returns the two fee components directly. Signature: fee(snapshot,marketId,principal,duration,referrer) returns (uint256 protocolFee,uint256 referralFee). Risk applies the curve over the supplied duration to compute total F; the same call validates nonzero referrer eligibility and returns P=F-R and R=floor(F*S/10000). S is the shared uint16 BPS setting in0..10000. Debt receives P,R, computes its combined maxFee charge F=P+R, and forwards the two components to Core. Core/Payout do not call Risk or calculate referral percentages.

Existing BLRISK-FEE scenarios remain the owners of curve, market, pricing, lifecycle and arithmetic failure behavior. Port them with referrer=0: their independently expected fee F becomes protocolFee=F and referralFee=0. No duplicate lifecycle/curve matrix is added. The ported baseline tests assert the extended return shape alongside the retained gross-fee expectations. Referral cases below are mapped to implemented tests.

The BLRISK-SPLIT IDs are retained from the merged draft; they now identify fee scenarios, not an independently callable function. Use the existing BLRISK-FEE-N16 full-width flat-100% identity-conversion fixture to produce independently specified total F from principal. That permits raw F=0..MAX256 without exposing F as a new public fee argument or reproducing production math as the expected result. Market, snapshot, duration and own Risk admission are otherwise valid. No mutation, token call, payer approval read, or caller-authorization lookup is allowed in this permissionless view. Old Kernel/local lifecycle cases remain applicable, including re-enable/reactivation. Upstream queue/controller lifecycle is not consulted.

Referrer r is an address; R is a uint256 raw collateral amount. Zero r requires R=0. A nonzero approved r may also produce R=0 (zero fee, zero percentage or floor rounding). A nonzero unapproved r always rejects, even if total F=0 or S=0. Risk performs gross-fee economic validation before the new eligibility/split step; its own existing guards still run first.

### Eligibility and named return components

Fuzz every view caller, independently of referrer. Seed F=0,1,MAX256 and S=0,1,9999,10000 when inside the row's stated domains. Failed calls leave all configuration, accounting and committed logs unchanged.

| ID | Caller | Referrer r | Membership | Expected total F | Share S | Return / error | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| BLRISK-SPLIT-P01 | Fuzz every caller | Zero | Always false | Fuzz0..MAX256 | Fuzz0..10000 | protocolFee=F, referralFee=0 | Read-only; no stored referral attribution | Covered: [test_whenZeroReferrer][test_whenZeroReferrer] |
| BLRISK-SPLIT-I01 | Fuzz every caller | Nonzero r | Never added or removed; seed each | Fuzz1..MAX256 | Fuzz1..10000 | BurnerLoansRisk_ReferrerNotAllowed(r) | Read-only; no outputs returned | Covered: [test_givenRejectedReferrer_whenFeeQuoted_reverts][test_givenRejectedReferrer_whenFeeQuoted_reverts] |
| BLRISK-SPLIT-I02 | Fuzz every caller | Nonzero r | Not allowed | 0 | Fuzz0..10000 | BurnerLoansRisk_ReferrerNotAllowed(r) | No zero-total shortcut before eligibility | Covered: [test_givenRejectedReferrer_whenFeeQuoted_reverts][test_givenRejectedReferrer_whenFeeQuoted_reverts], [test_givenRejectedReferrer_whenZeroFeeOrShare_reverts][test_givenRejectedReferrer_whenZeroFeeOrShare_reverts] |
| BLRISK-SPLIT-I03 | Fuzz every caller | Nonzero r | Not allowed | Fuzz1..MAX256 | 0 | BurnerLoansRisk_ReferrerNotAllowed(r) | No zero-share shortcut before eligibility | Covered: [test_givenRejectedReferrer_whenFeeQuoted_reverts][test_givenRejectedReferrer_whenFeeQuoted_reverts], [test_givenRejectedReferrer_whenZeroFeeOrShare_reverts][test_givenRejectedReferrer_whenZeroFeeOrShare_reverts] |
| BLRISK-SPLIT-P02 | Fuzz every caller | Nonzero r | Allowed | Fuzz0..MAX256 | Fuzz0..10000 | protocolFee=F-floor(F*S/10000); referralFee=floor(F*S/10000) | P+R=F and R≤F. Queue paused/inactive or operator changed does not alter the stored settings used; no upstream readiness lookup | Covered: [test_givenApprovedReferrer_whenFeeQuoted][test_givenApprovedReferrer_whenFeeQuoted], [test_givenSharedReferralPercentage_whenDifferentMarketsAndTermsQuoted][test_givenSharedReferralPercentage_whenDifferentMarketsAndTermsQuoted], [test_givenRiskQueueLifecycle_whenBorrowed][test_givenRiskQueueLifecycle_whenBorrowed], [test_givenRiskQueueOperational_whenBorrowed][test_givenRiskQueueOperational_whenBorrowed], [test_givenRiskQueuePaused_whenBorrowed][test_givenRiskQueuePaused_whenBorrowed], [test_givenRiskQueueInactive_whenBorrowed][test_givenRiskQueueInactive_whenBorrowed], [test_givenRiskQueueInactivePaused_whenBorrowed][test_givenRiskQueueInactivePaused_whenBorrowed], [test_givenRiskQueueLifecycle_whenExtended][test_givenRiskQueueLifecycle_whenExtended], [test_givenRiskQueueOperational_whenExtended][test_givenRiskQueueOperational_whenExtended], [test_givenRiskQueuePaused_whenExtended][test_givenRiskQueuePaused_whenExtended], [test_givenRiskQueueInactive_whenExtended][test_givenRiskQueueInactive_whenExtended], [test_givenRiskQueueInactivePaused_whenExtended][test_givenRiskQueueInactivePaused_whenExtended] |

### Fixed split arithmetic and type maximum

Fixed caller, approved nonzero referrer and the independently controlled gross-fee fixture above. F,P,R are raw collateral units; the split does not rescale decimals. Reuse the existing decimal fixtures (0,6,9,18) without duplicating their gross-fee arithmetic matrix. Hard-code the following expected named components.

| ID | Caller | Expected total F | S | Independent working | Expected (protocolFee,referralFee) | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLRISK-SPLIT-N01 | Fixed viewer | 0 | 10000 | No charge exists to divide | (0,0) | Covered: [test_whenReferralRoundingBoundaries][test_whenReferralRoundingBoundaries] |
| BLRISK-SPLIT-N02 | Fixed viewer | 1 | 9999 | floor(9999/10000)=0; residual1 | (1,0) | Covered: [test_whenReferralRoundingBoundaries][test_whenReferralRoundingBoundaries] |
| BLRISK-SPLIT-N03 | Fixed viewer | 9999 / 10000 / 10001; three fixed calls | 1 | Referral crosses a raw unit at F=10000 | (9999,0) / (9999,1) / (10000,1) | Covered: [test_whenReferralRoundingBoundaries][test_whenReferralRoundingBoundaries] |
| BLRISK-SPLIT-N04 | Fixed viewer | 101 | 2500 | Referral=floor(252500/10000)=25; protocol=101-25=76 | (76,25) | Covered: [test_whenReferralRoundingBoundaries][test_whenReferralRoundingBoundaries] |
| BLRISK-SPLIT-N05 | Fixed viewer | 1 and MAX256; seed both | 10000 | All collected fee allocated to referrer; multiply may exceed256 bits | (0,F), no phantom overflow | Covered: [test_whenReferralRoundingBoundaries][test_whenReferralRoundingBoundaries] |
| BLRISK-SPLIT-N06 | Fixed viewer | MAX256 | 1 | MAX256=10000*q+9935; q=11579208923731619542357098500868790785326998466564056403945758400791312963 | (MAX256-q,q), exact full-precision floor | Covered: [test_whenReferralRoundingBoundaries][test_whenReferralRoundingBoundaries] |
| BLRISK-SPLIT-N07 | Fixed viewer | 1 and MAX256; seed both | 0 | Zero referral percentage | (F,0), with approved nonzero referrer | Covered: [test_whenReferralRoundingBoundaries][test_whenReferralRoundingBoundaries] |

- [x] Review the extended fee API and component assertions.
- [x] Port existing fee tests, add the new cases, execute and map evidence.

## Backing lifecycle acceptance

Fee calculations consume supplied backing through the shared collateral
requirement calculation and require current oracle Kernel/membership/enablement.
They retain the captured numeric value rather than rereading the backing getter.

| ID | Caller | Scenario | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLRISK-FEE-D03 | Test caller (permissionless API) | Oracle active/enabled vary independently; exclude true/true | PolicyDependency_NotActive(oracle); no committed changes | Covered: [test][test_givenBackingUnavailable_whenConsumed_reverts] |
| BLRISK-FEE-D04 | Test caller (permissionless API) | Deterministic oracle states: active/disabled, inactive/enabled, inactive/disabled | PolicyDependency_NotActive(oracle) for each seed | Covered: [test][test_givenBackingLifecycleBoundaries_whenConsumed_reverts] |

## Borrow duration and stored maturity

Debt passes the full term on the first draw and the actual remaining duration on a top-up.

| ID | Caller | Fixture | Quote and execution | Test |
| --- | --- | --- | --- | --- |
| BLRISK-FEE-DURATION-N01 | Permissionless preview and borrower execution | 2 days of a 30-day term, whole-term fee 1,250,000 raw units | Preview and execution both charge 83,334 raw collateral units. | Covered: [test][test_givenExistingDebt_whenTwoDaysRemain] |
| BLRISK-FEE-DURATION-N02 | Permissionless preview | 45 days left after extension and 30-day term | Quote 1,875,000 raw collateral units. | Covered: [test][test_givenExtendedDebt_whenFortyFiveDaysRemain] |

[test_givenAfterKink_whenFeeQuoted]: fee.t.sol#L289
[test_givenAnotherMarketHasDebt_whenSelectedMarketFeeIsQuoted]: feeIntegration.t.sol#L211
[test_givenAtCap_whenFeeQuoted]: fee.t.sol#L305
[test_givenAtKink_whenFeeQuoted]: fee.t.sol#L277
[test_givenBeforeKink_whenFeeQuoted]: fee.t.sol#L261
[test_givenDebtAboveCap_whenFeeQuoted_reverts]: fee.t.sol#L149
[test_givenDefaultCurve_whenCrossingKink]: ../../libraries/LoanMath/fee.t.sol#L153
[test_givenDefaultCurve_whenUtilizationEndpointsAreCompared]: ../../libraries/LoanMath/fee.t.sol#L230
[test_givenDefaultCurve_whenUtilizationIncreases]: ../../libraries/LoanMath/fee.t.sol#L208
[test_givenDefaultCurve_whenUtilizationIsAtKink]: ../../libraries/LoanMath/fee.t.sol#L65
[test_givenDefaultCurve_whenUtilizationIsAtKink_whenRiskIsCalled]: feeIntegration.t.sol#L56
[test_givenDefaultCurve_whenUtilizationIsFull]: ../../libraries/LoanMath/fee.t.sol#L95
[test_givenDefaultCurve_whenUtilizationIsFull_whenRiskIsCalled]: feeIntegration.t.sol#L89
[test_givenDefaultCurve_whenUtilizationIsOneWadAboveKink]: ../../libraries/LoanMath/fee.t.sol#L73
[test_givenDefaultCurve_whenUtilizationIsOneWadAboveKink_whenRiskIsCalled]: feeIntegration.t.sol#L67
[test_givenDefaultCurve_whenUtilizationIsOneWadBelowKink]: ../../libraries/LoanMath/fee.t.sol#L50
[test_givenDefaultCurve_whenUtilizationIsOneWadBelowKink_whenRiskIsCalled]: feeIntegration.t.sol#L45
[test_givenDefaultCurve_whenUtilizationIsPostKinkMidpoint]: ../../libraries/LoanMath/fee.t.sol#L86
[test_givenDefaultCurve_whenUtilizationIsPostKinkMidpoint_whenRiskIsCalled]: feeIntegration.t.sol#L78
[test_givenDefaultCurve_whenUtilizationIsPreKinkMidpoint]: ../../libraries/LoanMath/fee.t.sol#L41
[test_givenDefaultCurve_whenUtilizationIsPreKinkMidpoint_whenRiskIsCalled]: feeIntegration.t.sol#L34
[test_givenDefaultCurve_whenUtilizationIsZero]: ../../libraries/LoanMath/fee.t.sol#L32
[test_givenDefaultCurve_whenUtilizationIsZero_whenRiskIsCalled]: feeIntegration.t.sol#L23
[test_givenDisabled_whenCalled_reverts]: fee.t.sol#L102
[test_givenDustFee_whenMaximumTermsAreQuoted]: feeIntegration.t.sol#L155
[test_givenDustFee_whenThreeTermsAreQuoted]: feeIntegration.t.sol#L148
[test_givenEmptyMarketZeroCap_whenFeeQuoted]: fee.t.sol#L176
[test_givenExistingMarketDebt_whenRequestedPrincipalDoubles]: feeIntegration.t.sol#L195
[test_givenFlatCurve_whenFeeIsExactlyAnInteger]: feeIntegration.t.sol#L173
[test_givenFlatCurve_whenFeeIsImmediatelyAboveAnInteger]: feeIntegration.t.sol#L184
[test_givenFlatCurve_whenFeeIsImmediatelyBelowAnInteger]: feeIntegration.t.sol#L166
[test_givenFlatCurve_whenPrincipalIsOneRawOhmUnit]: feeIntegration.t.sol#L129
[test_givenFlatCurve_whenThreeTermsAreQuoted]: feeIntegration.t.sol#L137
[test_givenGlobalFundingChanges_whenSelectedMarketFeeQuoted]: feeIntegration.t.sol#L282
[test_givenInactiveAndDisabled_whenCalled_reverts]: fee.t.sol#L116
[test_givenInactive_whenCalled_reverts]: fee.t.sol#L109
[test_givenLinearCurve_whenDebtIsTiny]: feeIntegration.t.sol#L117
[test_givenLinearCurve_whenUtilizationIsNearCap]: feeIntegration.t.sol#L100
[test_givenOperational_whenCalled]: fee.t.sol#L96
[test_givenReEnabled_whenCalled]: fee.t.sol#L125
[test_givenReplacementSelected_whenOldRiskQuoted]: feeIntegration.t.sol#L303
[test_givenZeroCap_whenFeeQuoted_reverts]: fee.t.sol#L139
[test_givenZeroKinkFlatCurve_whenFeeQuoted]: fee.t.sol#L184
[test_givenZeroKink_whenNearCapBorrowFeeIsCalculated]: ../../libraries/LoanMath/fee.t.sol#L173
[test_givenZeroKink_whenSlopeContributionHasRemainder]: ../../libraries/LoanMath/fee.t.sol#L119
[test_givenZeroKink_whenSlopeIsNonzero]: ../../libraries/LoanMath/fee.t.sol#L103
[test_givenZeroKink_whenUtilizationIsNearCap]: ../../libraries/LoanMath/fee.t.sol#L136
[test_givenZeroPrincipal_whenFeeQuoted]: fee.t.sol#L191
[test_givenZeroDurationAndZeroCap_whenFeeQuoted_reverts]: fee.t.sol#L157
[test_givenZeroDuration_whenFeeQuoted]: fee.t.sol#L197
[test_whenBackingMultiplier]: fee.t.sol#L417
[test_whenBackingRequirement]: fee.t.sol#L342
[test_whenBackingRoundUpOverflows_thenFeeAndHealthRevert]: fee.t.sol#L74
[test_whenBorrowFeeIsCalculated]: ../../libraries/LoanMath/fee.t.sol#L166
[test_whenCollateralConversionRoundsUp]: fee.t.sol#L442
[test_whenCollateralPriceIsZero_whenDurationIsZero_reverts]: fee.t.sol#L25
[test_whenDebtTokenDiffers_reverts]: fee.t.sol#L543
[test_whenDiscountedLtv]: fee.t.sol#L392
[test_whenEighteenOhmDecimals]: fee.t.sol#L499
[test_whenEqualRequirements]: fee.t.sol#L367
[test_whenDurationScaledFeeOverflows_reverts]: fee.t.sol#L51
[test_whenFlatBase]: fee.t.sol#L529
[test_whenMarketExitsAsShares]: fee.t.sol#L569
[test_whenMarketMissing_reverts]: fee.t.sol#L167
[test_whenMarketRequirement]: fee.t.sol#L317
[test_whenMarketSchemaDiffers_reverts]: fee.t.sol#L554
[test_whenNonzeroDebtIsTiny]: ../../libraries/LoanMath/fee.t.sol#L224
[test_whenPrincipalAndDurationEndpoints]: fee.t.sol#L225
[test_whenRequiredDebtValueOverflows_reverts]: fee.t.sol#L38
[test_whenSixPriceDecimals]: fee.t.sol#L467
[test_whenSixPriceEighteenCollateralDecimals]: fee.t.sol#L483
[test_whenSnapshotFieldsAreMaximum]: fee.t.sol#L583
[test_whenDurationAndPrincipalAreRepresentable]: fee.t.sol#L203
[test_whenUtilizationIsNearCap]: ../../libraries/LoanMath/fee.t.sol#L20
[test_whenUtilizationIsRoundedUp]: ../../libraries/LoanMath/fee.t.sol#L195
[test_whenUtilizationRoundsUp]: fee.t.sol#L246
[test_whenZeroCurve]: fee.t.sol#L536
[test_givenApprovedReferrer_whenFeeQuoted]: fee.t.sol#L683
[test_givenRejectedReferrer_whenFeeQuoted_reverts]: fee.t.sol#L710
[test_givenRejectedReferrer_whenZeroFeeOrShare_reverts]: fee.t.sol#L742
[test_givenRiskQueueInactivePaused_whenBorrowed]: ../BurnerLoansDebt/borrowReferralIntegration.t.sol#L565
[test_givenRiskQueueInactivePaused_whenExtended]: ../BurnerLoansDebt/extendReferralIntegration.t.sol#L493
[test_givenRiskQueueInactive_whenBorrowed]: ../BurnerLoansDebt/borrowReferralIntegration.t.sol#L560
[test_givenRiskQueueInactive_whenExtended]: ../BurnerLoansDebt/extendReferralIntegration.t.sol#L488
[test_givenRiskQueueLifecycle_whenBorrowed]: ../BurnerLoansDebt/borrowReferralIntegration.t.sol#L484
[test_givenRiskQueueLifecycle_whenExtended]: ../BurnerLoansDebt/extendReferralIntegration.t.sol#L414
[test_givenRiskQueueOperational_whenBorrowed]: ../BurnerLoansDebt/borrowReferralIntegration.t.sol#L550
[test_givenRiskQueueOperational_whenExtended]: ../BurnerLoansDebt/extendReferralIntegration.t.sol#L478
[test_givenRiskQueuePaused_whenBorrowed]: ../BurnerLoansDebt/borrowReferralIntegration.t.sol#L555
[test_givenRiskQueuePaused_whenExtended]: ../BurnerLoansDebt/extendReferralIntegration.t.sol#L483
[test_givenSharedReferralPercentage_whenDifferentMarketsAndTermsQuoted]: feeIntegration.t.sol#L347
[test_whenReferralRoundingBoundaries]: fee.t.sol#L647
[test_whenZeroReferrer]: fee.t.sol#L666
[test_givenBackingUnavailable_whenConsumed_reverts]: ./fee.t.sol#L749
[test_givenBackingLifecycleBoundaries_whenConsumed_reverts]: ./fee.t.sol#L763
[test_givenExistingDebt_whenTwoDaysRemain]: ../BurnerLoansDebt/borrow.t.sol#L1566
[test_givenExtendedDebt_whenFortyFiveDaysRemain]: ../BurnerLoansDebt/borrow.t.sol#L1622
