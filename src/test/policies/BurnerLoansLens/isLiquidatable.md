<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLens.isLiquidatable coverage plan

Source: [isLiquidatable](../../../policies/burnerloans/BurnerLoansLens.sol#L272).

## Domains and notation

Scenario scope: `BLLENS-IS-LIQUIDATABLE`. Lens is a plain read-only helper without Kernel membership or IEnabler. LiquidatorTask owns operational control. Core is its immutable read dependency. All cases assert no writes or committed events. `MAXn=2**n-1`.

Permissionless canonical position query. Zero debt and expiry are separate short circuits. A debt-free/missing position is not liquidatable; a debt-bearing position is liquidatable at expiry equality or while unexpired with health below 1e18. Use mock Risk for the boolean boundary cases.

## Core lifecycle independence

Core flags do not gate the query; actual read dependencies work. Lens has no lifecycle flags.

| ID | Caller | Core active | Core enabled | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLENS-IS-LIQUIDATABLE-L01 | Fuzz all callers | true | true | Same result as corresponding successful read | No writes or logs | Covered: [test_givenActiveEnabledCore_whenQueried][test_givenActiveEnabledCore_whenQueried] |
| BLLENS-IS-LIQUIDATABLE-L02 | Fuzz all callers | true | false | Same result as corresponding successful read | No writes or logs | Covered: [test_givenActiveDisabledCore_whenQueried][test_givenActiveDisabledCore_whenQueried] |
| BLLENS-IS-LIQUIDATABLE-L03 | Fuzz all callers | false | true | Same result as corresponding successful read | No writes or logs | Covered: [test_givenInactiveEnabledCore_whenQueried][test_givenInactiveEnabledCore_whenQueried] |
| BLLENS-IS-LIQUIDATABLE-L04 | Fuzz all callers | false | false | Same result as corresponding successful read | No writes or logs | Covered: [test_givenInactiveDisabledCore_whenQueried][test_givenInactiveDisabledCore_whenQueried] |

## Invalid inputs

Risk and other services are usable; market lookup happens before absent-position handling.

| ID | Caller | Asset | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLLENS-IS-LIQUIDATABLE-I01 | Fuzz all callers | Nonzero unregistered asset | BurnerLoansCore_AssetNotConfigured(asset) | No writes | Covered: [test_whenUnknownAsset_reverts][test_whenUnknownAsset_reverts] |
| BLLENS-IS-LIQUIDATABLE-I02 | Fuzz all callers | Zero unregistered asset | BurnerLoansCore_AssetNotConfigured(0) | No writes | Covered: [test_whenZeroAsset_reverts][test_whenZeroAsset_reverts] |

## Debt and expiry states

Expiry E is a fixed valid timestamp. Configure Risk.snapshot and health to reject if the branch should skip them.

| ID | Caller | Position / time | Expected result | Risk reads | Test |
| --- | --- | --- | --- | --- | --- |
| BLLENS-IS-LIQUIDATABLE-P01 | Fuzz all callers | Registered asset; no borrower position | false | None | Covered: [test_givenNoPosition_whenQueried][test_givenNoPosition_whenQueried] |
| BLLENS-IS-LIQUIDATABLE-P06 | Fuzz all callers | Collateral-only position; principal0 | false | None | Covered: [test_givenCollateralOnly_whenQueried][test_givenCollateralOnly_whenQueried] |
| BLLENS-IS-LIQUIDATABLE-P02 | Fuzz all callers | Principal100e9; now=E | true | None; expiry equality qualifies | Covered: [test_givenExactExpiry_whenQueried][test_givenExactExpiry_whenQueried] |
| BLLENS-IS-LIQUIDATABLE-P07 | Fuzz all callers | Principal100e9; now=E+1 | true | None; invalid prices do not prevent expired classification | Covered: [test_givenPastExpiry_whenQueried][test_givenPastExpiry_whenQueried] |
| BLLENS-IS-LIQUIDATABLE-P08 | Fuzz all callers | Principal100e9; now=E-1; mock H=2e18 | false | Current snapshot/health used before expiry | Covered: [test_givenBeforeExpiry_whenQueried][test_givenBeforeExpiry_whenQueried] |

## Fixed unexpired health boundaries

Principal100e9, now=E-1, valid snapshot. Only mock H varies; do not reproduce Risk math.

| ID | Caller | Mock H | Expected result | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLLENS-IS-LIQUIDATABLE-P03 | Fuzz all callers | 0 | true | No writes | Covered: [test_givenZeroHealth_whenQueried][test_givenZeroHealth_whenQueried] |
| BLLENS-IS-LIQUIDATABLE-N01 | Fuzz all callers | 1e18-1 | true | No writes | Covered: [test_givenBelowOne_whenQueried][test_givenBelowOne_whenQueried] |
| BLLENS-IS-LIQUIDATABLE-P04 | Fuzz all callers | 1e18 | false | No writes | Covered: [test_givenExactlyOne_whenQueried][test_givenExactlyOne_whenQueried] |
| BLLENS-IS-LIQUIDATABLE-P05 | Fuzz all callers | 1e18+1 | false | No writes | Covered: [test_givenAboveOne_whenQueried][test_givenAboveOne_whenQueried] |
| BLLENS-IS-LIQUIDATABLE-N02 | Fuzz all callers | MAX256 | false; no narrowing | No writes | Covered: [test_givenMaximumHealth_whenQueried][test_givenMaximumHealth_whenQueried] |

## Dependency failures

Positive, unexpired debt; other reads work.

| ID | Caller | Fault | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLLENS-IS-LIQUIDATABLE-T01 | Fuzz all callers | Risk.snapshot reverts with SnapshotReadFailed() | Exact SnapshotReadFailed() | No writes | Covered: [test_givenSnapshotFailure_whenQueried_reverts][test_givenSnapshotFailure_whenQueried_reverts] |
| BLLENS-IS-LIQUIDATABLE-T02 | Fuzz all callers | Snapshot valid; Risk.health reverts with RiskHealthFailed() | Exact RiskHealthFailed() | No writes | Covered: [test_givenHealthFailure_whenQueried_reverts][test_givenHealthFailure_whenQueried_reverts] |

The legacy boolean-query cases inform debt-free, exact-expiry and health-boundary assertions. No legacy test is a Covered mapping for the Lens API by itself.

- [x] Review these expectations.
- [x] Implement focused tests and update Test mappings.

## Eligibility agrees with borrower discovery

| ID | Caller | State or input | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLLENS-LIQUIDATABLE-P01 | Any viewer | Position has debt and timestamp equals maturity | The eligibility getter returns true. The bounded scan includes the borrower, reaches the end, and quotes a keeper reward. | Covered: [test][test_givenExpiredPosition_whenDiscoveringLiquidatableBorrowers] |

[test_givenAboveOne_whenQueried]: ./isLiquidatable.t.sol#L131
[test_givenActiveDisabledCore_whenQueried]: ./isLiquidatable.t.sol#L27
[test_givenActiveEnabledCore_whenQueried]: ./isLiquidatable.t.sol#L20
[test_givenBeforeExpiry_whenQueried]: ./isLiquidatable.t.sol#L103
[test_givenBelowOne_whenQueried]: ./isLiquidatable.t.sol#L117
[test_givenCollateralOnly_whenQueried]: ./isLiquidatable.t.sol#L80
[test_givenExactExpiry_whenQueried]: ./isLiquidatable.t.sol#L87
[test_givenExactlyOne_whenQueried]: ./isLiquidatable.t.sol#L124
[test_givenHealthFailure_whenQueried_reverts]: ./isLiquidatable.t.sol#L159
[test_givenInactiveDisabledCore_whenQueried]: ./isLiquidatable.t.sol#L41
[test_givenInactiveEnabledCore_whenQueried]: ./isLiquidatable.t.sol#L34
[test_givenMaximumHealth_whenQueried]: ./isLiquidatable.t.sol#L138
[test_givenNoPosition_whenQueried]: ./isLiquidatable.t.sol#L74
[test_givenPastExpiry_whenQueried]: ./isLiquidatable.t.sol#L95
[test_givenSnapshotFailure_whenQueried_reverts]: ./isLiquidatable.t.sol#L145
[test_givenZeroHealth_whenQueried]: ./isLiquidatable.t.sol#L110
[test_whenUnknownAsset_reverts]: ./isLiquidatable.t.sol#L48
[test_whenZeroAsset_reverts]: ./isLiquidatable.t.sol#L61
[test_givenExpiredPosition_whenDiscoveringLiquidatableBorrowers]: getLiquidatableBorrowersTaskIntegration.t.sol#L24
