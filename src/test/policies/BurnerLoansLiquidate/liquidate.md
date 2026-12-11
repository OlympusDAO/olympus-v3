<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLiquidate.liquidate coverage plan

Source: [liquidate](../../../policies/burnerloans/BurnerLoansLiquidate.sol#L50). Coverage mappings below identify the implemented Foundry proofs.

Coverage records implemented domains and assertions independently of execution results. `Partial` identifies missing proof, not a production failure. New required behavior remains `Unmapped` until corresponding tests assert it.

## Domains and notation

Scenario scope: `BLLIQ-ACTION` identifies this contract/function.

Own-policy admission: require Kernel-active BurnerLoansLiquidate; own inactivity uses `BurnerLoans_PolicyNotActive(BurnerLoansLiquidate)` before body/input/idempotent work. Successful body scenarios assume Local active=true, except explicit admission failures.

Error ownership: an inactive local action uses `BurnerLoans_PolicyNotActive(BurnerLoansLiquidate)`; a locally disabled action uses inherited `NotEnabled()`. An inactive or disabled Core uses `PolicyDependency_NotActive(Core)`. Local activity is checked before local enablement and Core availability.

Permissionless keeper; list must be nonempty and contain unique nonzero addresses. No protocol batch ceiling is imposed; callers choose a size that fits their gas budget. Defaults: registered asset, Inventory enabled, DM solvent. Each position has positive principal and is expired or has H<1e18. Output mode changes keeper reward units. Here expiry denotes the timestamp stored in FLOAN.position.maturity; the existing field name is unchanged.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Lifecycle

Use positive otherwise-valid operation inputs. Repeat failing gates with an invalid operation input to establish that admission wins. Action/Core roles and bindings otherwise remain valid.

| ID | Caller | Local active | Local enabled | Core active | Core enabled | Execution | Effects | Preview / consistency | Test |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-L01 | Fuzz all callers | true | true | true | true | Execute function-specific input/authorization cases | No state on admission rejection | Both follow the same function-specific caller/input validation and quote outcome; no writes | Covered: [test_whenPermissionlessKeeperLiquidates_thenForwardsKeeperAndCoreResult][test_whenPermissionlessKeeperLiquidates_thenForwardsKeeperAndCoreResult], [test_whenCallerAndResultBoundarySeeds_thenForwardsUnchanged][test_whenCallerAndResultBoundarySeeds_thenForwardsUnchanged], [test_givenActionReEnabled_whenLiquidated_thenDefaultSucceeds][test_givenActionReEnabled_whenLiquidated_thenDefaultSucceeds], [test_givenActionReactivated_whenLiquidated_thenDefaultSucceeds][test_givenActionReactivated_whenLiquidated_thenDefaultSucceeds] |
| BLLIQ-ACTION-D01 | Fuzz all callers | true | true | true | false | PolicyDependency_NotActive(Core) | No state on admission rejection | Same PolicyDependency_NotActive(Core); reject before presenting an executable quote | Covered: [test_givenCoreUnavailable_whenLiquidated_thenDependencyIdentified][test_givenCoreUnavailable_whenLiquidated_thenDependencyIdentified], [test_givenEveryUnavailableCoreState_whenLiquidated_thenDependencyIdentified][test_givenEveryUnavailableCoreState_whenLiquidated_thenDependencyIdentified] |
| BLLIQ-ACTION-D02 | Fuzz all callers | true | true | false | true | PolicyDependency_NotActive(Core) | No state on admission rejection | Same PolicyDependency_NotActive(Core); reject before presenting an executable quote | Covered: [test_givenCoreUnavailable_whenLiquidated_thenDependencyIdentified][test_givenCoreUnavailable_whenLiquidated_thenDependencyIdentified], [test_givenEveryUnavailableCoreState_whenLiquidated_thenDependencyIdentified][test_givenEveryUnavailableCoreState_whenLiquidated_thenDependencyIdentified] |
| BLLIQ-ACTION-D03 | Fuzz all callers | true | true | false | false | PolicyDependency_NotActive(Core) | No state on admission rejection | Same PolicyDependency_NotActive(Core); reject before presenting an executable quote | Covered: [test_givenCoreUnavailable_whenLiquidated_thenDependencyIdentified][test_givenCoreUnavailable_whenLiquidated_thenDependencyIdentified], [test_givenEveryUnavailableCoreState_whenLiquidated_thenDependencyIdentified][test_givenEveryUnavailableCoreState_whenLiquidated_thenDependencyIdentified] |
| BLLIQ-ACTION-L02 | Fuzz all callers | true | false | true | true | NotEnabled() | No state on admission rejection | Same NotEnabled(); reject before presenting an executable quote | Covered: [test_givenDisabledAction_whenLiquidated_thenLocalPauseWins][test_givenDisabledAction_whenLiquidated_thenLocalPauseWins], [test_givenDisabledActionAndEveryCoreState_whenLiquidated_thenLocalPauseWins][test_givenDisabledActionAndEveryCoreState_whenLiquidated_thenLocalPauseWins] |
| BLLIQ-ACTION-L03 | Fuzz all callers | true | false | true | false | NotEnabled() | No state on admission rejection | Same NotEnabled(); reject before presenting an executable quote | Covered: [test_givenDisabledAction_whenLiquidated_thenLocalPauseWins][test_givenDisabledAction_whenLiquidated_thenLocalPauseWins], [test_givenDisabledActionAndEveryCoreState_whenLiquidated_thenLocalPauseWins][test_givenDisabledActionAndEveryCoreState_whenLiquidated_thenLocalPauseWins] |
| BLLIQ-ACTION-L04 | Fuzz all callers | true | false | false | true | NotEnabled() | No state on admission rejection | Same NotEnabled(); reject before presenting an executable quote | Covered: [test_givenDisabledAction_whenLiquidated_thenLocalPauseWins][test_givenDisabledAction_whenLiquidated_thenLocalPauseWins], [test_givenDisabledActionAndEveryCoreState_whenLiquidated_thenLocalPauseWins][test_givenDisabledActionAndEveryCoreState_whenLiquidated_thenLocalPauseWins] |
| BLLIQ-ACTION-L05 | Fuzz all callers | true | false | false | false | NotEnabled() | No state on admission rejection | Same NotEnabled(); reject before presenting an executable quote | Covered: [test_givenDisabledAction_whenLiquidated_thenLocalPauseWins][test_givenDisabledAction_whenLiquidated_thenLocalPauseWins], [test_givenDisabledActionAndEveryCoreState_whenLiquidated_thenLocalPauseWins][test_givenDisabledActionAndEveryCoreState_whenLiquidated_thenLocalPauseWins] |
| BLLIQ-ACTION-L06 | Fuzz all callers | false | true | true | true | BurnerLoans_PolicyNotActive(BurnerLoansLiquidate) | No state on admission rejection | Same BurnerLoans_PolicyNotActive(BurnerLoansLiquidate); reject before presenting an executable quote | Covered: [test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified], [test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified] |
| BLLIQ-ACTION-L07 | Fuzz all callers | false | true | true | false | BurnerLoans_PolicyNotActive(BurnerLoansLiquidate) | No state on admission rejection | Same BurnerLoans_PolicyNotActive(BurnerLoansLiquidate); reject before presenting an executable quote | Covered: [test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified], [test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified] |
| BLLIQ-ACTION-L08 | Fuzz all callers | false | true | false | true | BurnerLoans_PolicyNotActive(BurnerLoansLiquidate) | No state on admission rejection | Same BurnerLoans_PolicyNotActive(BurnerLoansLiquidate); reject before presenting an executable quote | Covered: [test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified], [test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified] |
| BLLIQ-ACTION-L09 | Fuzz all callers | false | true | false | false | BurnerLoans_PolicyNotActive(BurnerLoansLiquidate) | No state on admission rejection | Same BurnerLoans_PolicyNotActive(BurnerLoansLiquidate); reject before presenting an executable quote | Covered: [test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified], [test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified] |
| BLLIQ-ACTION-L10 | Fuzz all callers | false | false | true | true | BurnerLoans_PolicyNotActive(BurnerLoansLiquidate) | No state on admission rejection | Same BurnerLoans_PolicyNotActive(BurnerLoansLiquidate); reject before presenting an executable quote | Covered: [test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified], [test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified] |
| BLLIQ-ACTION-L11 | Fuzz all callers | false | false | true | false | BurnerLoans_PolicyNotActive(BurnerLoansLiquidate) | No state on admission rejection | Same BurnerLoans_PolicyNotActive(BurnerLoansLiquidate); reject before presenting an executable quote | Covered: [test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified], [test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified] |
| BLLIQ-ACTION-L12 | Fuzz all callers | false | false | false | true | BurnerLoans_PolicyNotActive(BurnerLoansLiquidate) | No state on admission rejection | Same BurnerLoans_PolicyNotActive(BurnerLoansLiquidate); reject before presenting an executable quote | Covered: [test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified], [test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified] |
| BLLIQ-ACTION-L13 | Fuzz all callers | false | false | false | false | BurnerLoans_PolicyNotActive(BurnerLoansLiquidate) | No state on admission rejection | Same BurnerLoans_PolicyNotActive(BurnerLoansLiquidate); reject before presenting an executable quote | Covered: [test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified], [test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified][test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified] |

## Keeper authorization

EOAs and contracts are equally admitted without Kernel/status getters, settlement roles or operator grants. Public caller metadata does not establish authority. Funding and token rules remain separate where applicable.

Action and Core are active/enabled. No borrower grant is required. Fuzz the actual caller over EOAs and contracts, including borrower, unrelated operator and protocol-role holders. Borrower list validation is independent.

| ID | Caller | Input / pre-state | Execution / return | Accounting / events | Preview / consistency | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-A01 | Fuzz all keepers | Fuzz any actual caller; no borrower grant | `Caller admitted by the public function` | Liquidation uses actual keeper identity; no repayment collection | Permissionless view caller; explicit actor selects the reward identity; quote without writes | Covered: [test_whenPermissionlessKeeperLiquidates_thenForwardsKeeperAndCoreResult][test_whenPermissionlessKeeperLiquidates_thenForwardsKeeperAndCoreResult], [test_whenCallerAndResultBoundarySeeds_thenForwardsUnchanged][test_whenCallerAndResultBoundarySeeds_thenForwardsUnchanged] |

## Core settlement authorization

Operational action and Core; liquidation is permissionless and the actual caller is the keeper. Core requires only the action's `BL_LIQUIDATION_POLICY_ROLE`; no borrower grant is required.

The action retains its own active/enabled gates; Core retains its own lifecycle and settlement guard. Settlement caller code, Kernel membership, reported Kernel, local enablement and `core()` metadata are not additional admission checks. Execution and preview must not query the caller's metadata. Core settlement scenarios own the full caller-identity matrix; the row below is a representative action-to-Core wiring regression.

| ID | Caller | Input / pre-state | Execution / return | Accounting / events | Preview / consistency | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-A02 | Fuzz keeper | Action settlement role revoked after public enablement | `ROLES_RequireRole(BL_LIQUIDATION_POLICY_ROLE)` | Unchanged; no committed logs | Same ROLES_RequireRole(BL_LIQUIDATION_POLICY_ROLE) | Covered: [test_givenSettlementRoleRevoked_whenLiquidated_reverts][test_givenSettlementRoleRevoked_whenLiquidated_reverts] |
| BLLIQ-ACTION-A03 | Fuzz all keepers | Required settlement role retained; own activity/enabled state unchanged; external action `kernel()` reports another Kernel or reverts; seed both | Return (token,reward,treasuryAmount) | Liquidate each eligible position once; settle default debt and allocate output to the actual keeper and Treasury; no caller `kernel()` read | Same economic quote under unchanged prices/conversion; no caller metadata read, writes or logs | Covered: [test_givenReportedKernelMismatch_whenLiquidated_thenGetterIsNotRead][test_givenReportedKernelMismatch_whenLiquidated_thenGetterIsNotRead], [test_givenActionKernelGetterReverts_whenLiquidated_thenGetterIsNotRead][test_givenActionKernelGetterReverts_whenLiquidated_thenGetterIsNotRead], [test_givenReportedKernelMismatch_whenAnyKeeperLiquidates][test_givenReportedKernelMismatch_whenAnyKeeperLiquidates], [test_givenActionKernelGetterReverts_whenAnyKeeperLiquidates][test_givenActionKernelGetterReverts_whenAnyKeeperLiquidates] |

## Dependency lifecycle

Fixed for this table: Accounting / events: Unchanged; no committed logs.

| ID | Caller | Lifecycle state / history | Execution / return | Preview / consistency | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-D04 | Fuzz keeper | Valid batch length; Inventory disabled | `PolicyDependency_NotActive(Inventory)` | Require equivalent pricing validity and validation precedence for the same quote context; retain read-only behavior | Covered: [test_givenInventoryUnavailable_whenLiquidated_reverts][test_givenInventoryUnavailable_whenLiquidated_reverts], [test_givenEachUnavailableInventoryState_whenLiquidated_thenDependencyIdentified][test_givenEachUnavailableInventoryState_whenLiquidated_thenDependencyIdentified] |

## Invalid inputs

Fixed for this table: Accounting / events: Unchanged; no committed logs.

| ID | Caller | Invalid parameter | Execution / return | Preview / consistency | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-I01 | Fuzz keeper | Batch length=0 | `BurnerLoans_InvalidBatch()` | Same BurnerLoans_InvalidBatch() with all earlier preview checks satisfied; assert no writes | Covered: [test_whenBatchEmpty_reverts][test_whenBatchEmpty_reverts] |
| BLLIQ-ACTION-I02 | Fuzz keeper | Batch length fuzz51..256, containing zero addresses; seed51 | `BurnerLoans_ZeroAddress()` | Same zero-address error after removing the former length ceiling; assert no writes | Covered: [test_whenLargeBatchContainsZeroBorrower_reverts][test_whenLargeBatchContainsZeroBorrower_reverts], [test_whenBatchFiftyOneContainsZeroBorrower_reverts][test_whenBatchFiftyOneContainsZeroBorrower_reverts] |
| BLLIQ-ACTION-I03 | Fuzz keeper | One zero borrower; seed first/middle/last position | `BurnerLoans_ZeroAddress()` | Same BurnerLoans_ZeroAddress() with all earlier preview checks satisfied; assert no writes | Covered: [test_whenBorrowerZero_reverts][test_whenBorrowerZero_reverts], [test_givenZeroBorrowerAtAnyIndex_whenLiquidated_reverts][test_givenZeroBorrowerAtAnyIndex_whenLiquidated_reverts], [test_whenZeroBorrowerAtFirstMiddleAndLast_reverts][test_whenZeroBorrowerAtFirstMiddleAndLast_reverts] |
| BLLIQ-ACTION-I04 | Ordinary keeper with nonzero configured reward | Snapshot invalid; all loans expired | `BurnerLoans_PriceSnapshotUnavailable(abi.encodeWithSelector(InvalidPrice.selector))` | Expiry establishes eligibility, but reward calculation must retain backing protection; preview retains InvalidPrice; execution tags the refresh failure; no writes | Covered: [test_givenMaturedDebt_givenOrdinaryKeeper_givenRealPriceStale_whenLiquidated_reverts][test_givenMaturedDebt_givenOrdinaryKeeper_givenRealPriceStale_whenLiquidated_reverts] |

## Successful execution

Fixed for this table: Accounting / events: Unchanged; no committed logs.

| ID | Caller | Operation / pre-state | Execution / return | Preview / consistency | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-P01 | Fuzz keeper | Duplicate borrower; adjacent pair | `BurnerLoans_DuplicateBorrower(borrower)` | Same BurnerLoans_DuplicateBorrower(borrower) with all earlier preview checks satisfied; assert no writes | Covered: [test_whenAdjacentDuplicate_reverts][test_whenAdjacentDuplicate_reverts] |
| BLLIQ-ACTION-P02 | Fuzz keeper | Duplicate borrower; nonadjacent pair | `BurnerLoans_DuplicateBorrower(borrower)` | Same BurnerLoans_DuplicateBorrower(borrower) with all earlier preview checks satisfied; assert no writes | Covered: [test_whenNonAdjacentDuplicate_reverts][test_whenNonAdjacentDuplicate_reverts] |
| BLLIQ-ACTION-P03 | Fuzz ordinary keeper and each protocol role class | One position has no debt; all identities valid; independently ready or failing pricing dependencies | `BurnerLoansCore_NoDebt()` before any snapshot or price read | Same NoDebt error; reject the entire batch without partial totals or writes | Covered: [test_whenBorrowerHasNoDebt_reverts][test_whenBorrowerHasNoDebt_reverts], [ready oracles][test_givenDebtFreeBorrower_givenReadyOracles_whenLiquidatedOrPreviewed_reverts], [oracle faults][test_givenDebtFreeBorrower_givenOracleOutage_whenLiquidatedOrPreviewed_reverts] |
| BLLIQ-ACTION-P04 | Fuzz keeper | Unexpired position; health H=1e18 | `BurnerLoans_PositionNotLiquidatable(borrower)` | Revert BurnerLoans_PositionNotLiquidatable(borrower); reject the entire batch | Covered: [test_givenHealthyUnexpiredDebt_whenLiquidated_reverts][test_givenHealthyUnexpiredDebt_whenLiquidated_reverts], [test_whenHealthAtAndAboveThreshold_reverts][test_whenHealthAtAndAboveThreshold_reverts], [test_givenHealthyDebt_whenOneSecondBeforeMaturity_reverts][test_givenHealthyDebt_whenOneSecondBeforeMaturity_reverts] |
| BLLIQ-ACTION-P05 | Fuzz keeper | Unexpired position; H>1e18 | `BurnerLoans_PositionNotLiquidatable(borrower)` | Revert BurnerLoans_PositionNotLiquidatable(borrower); reject the entire batch | Covered: [test_givenHealthyUnexpiredDebt_whenLiquidated_reverts][test_givenHealthyUnexpiredDebt_whenLiquidated_reverts], [test_whenHealthAtAndAboveThreshold_reverts][test_whenHealthAtAndAboveThreshold_reverts] |
| BLLIQ-ACTION-P06 | Fuzz keeper | All loans eligible; payout insolvent | `BurnerLoansCore_Insolvent(asset,liabilities,assets,borrowed)` | Preview and action reject BurnerLoansCore_Insolvent(asset,liabilities,assets,borrowed); preview checks solvency before snapshot/borrower identity, so assert each path’s actual precedence | Covered: [test_givenInsolventCustody_whenLiquidated_reverts][test_givenInsolventCustody_whenLiquidated_reverts] |

## Eligible batches and fund flows

| ID | Caller | Input / pre-state | Execution / return | Accounting / events | Preview / consistency | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-P07 | Fuzz keeper | Unexpired position; H<1e18 | `Success` | Debt and collateral defaulted atomically | Assert quote independently, then compare corresponding action return fields under equal stored/refreshed snapshots and unchanged conversion; no preview writes | Covered: [test_givenUnhealthyDebt_whenLiquidated_thenDefaultAndPayoutConserveOutput][test_givenUnhealthyDebt_whenLiquidated_thenDefaultAndPayoutConserveOutput], [test_givenUnexpiredDebt_whenHealthBelowThreshold_thenLiquidates][test_givenUnexpiredDebt_whenHealthBelowThreshold_thenLiquidates], [test_whenHealthOneUnitBelowThreshold_thenLiquidates][test_whenHealthOneUnitBelowThreshold_thenLiquidates], [test_whenHealthZero_thenLiquidates][test_whenHealthZero_thenLiquidates] |
| BLLIQ-ACTION-P08 | Fuzz keeper | now=expiry; H>=1e18 | `Success` | Expiry equality is liquidatable | Assert quote independently, then compare corresponding action return fields under equal stored/refreshed snapshots and unchanged conversion; no preview writes | Covered: [test_givenExactlyExpiredHealthyDebt_whenLiquidated_thenAllowed][test_givenExactlyExpiredHealthyDebt_whenLiquidated_thenAllowed] |
| BLLIQ-ACTION-P09 | Fuzz keeper | now>expiry; H>=1e18 | `Success` | Health need not be below threshold | Assert quote independently, then compare corresponding action return fields under equal stored/refreshed snapshots and unchanged conversion; no preview writes | Covered: [test_givenExpiredHealthyDebt_whenLiquidated_thenAllowed][test_givenExpiredHealthyDebt_whenLiquidated_thenAllowed], [test_givenExpiredDebt_whenTimeIsMaximum_thenLiquidates][test_givenExpiredDebt_whenTimeIsMaximum_thenLiquidates], [test_givenExpiredDebt_whenTimeJustAfterMaturity_thenLiquidates][test_givenExpiredDebt_whenTimeJustAfterMaturity_thenLiquidates] |
| BLLIQ-ACTION-P10 | Fuzz keeper | Batch length=1 | `Success` | Core emits `PositionLiquidated` and `LiquidationBatchSettled`. The action then emits `LoanLiquidated` with the reason. | Assert quote independently, then compare corresponding action return fields under equal stored/refreshed snapshots and unchanged conversion; no preview writes | Covered: [invariant_modelMatchesEveryAuthoritativeLedger][invariant_modelMatchesEveryAuthoritativeLedger], [test_givenUnhealthyDebt_whenLiquidated_thenDefaultAndPayoutConserveOutput][test_givenUnhealthyDebt_whenLiquidated_thenDefaultAndPayoutConserveOutput] |
| BLLIQ-ACTION-P11 | Fuzz keeper | Batch length fuzz1..MAX8; seed50,51,255; every position eligible | `Success` | Bounded complete batch; no partial execution | Assert quote independently, then compare corresponding action return fields under equal stored/refreshed snapshots and unchanged conversion; no preview writes | Covered: [test_whenValidBatchLiquidated_thenEveryPositionSettledOnce][test_whenValidBatchLiquidated_thenEveryPositionSettledOnce], [test_whenMaxUint8BorrowersLiquidated_thenEveryPositionSettledOnce][test_whenMaxUint8BorrowersLiquidated_thenEveryPositionSettledOnce], [test_whenFiftyBorrowersLiquidated_thenEveryPositionSettledOnce][test_whenFiftyBorrowersLiquidated_thenEveryPositionSettledOnce], [test_whenFiftyOneBorrowersLiquidated_thenEveryPositionSettledOnce][test_whenFiftyOneBorrowersLiquidated_thenEveryPositionSettledOnce] |
| BLLIQ-ACTION-P12 | Fuzz keeper | Ordinary keeper without HEART/BURNER_LOANS_LIQUIDATOR_ROLE | `Keeper reward per current Risk` | Reward+Treasury remainder=actual redemption output | Set preview actor to actual keeper independently of preview caller; compare role-aware reward and Treasury remainder using independently expected output | Covered: [test_givenUnhealthyDebt_whenLiquidated_thenDefaultAndPayoutConserveOutput][test_givenUnhealthyDebt_whenLiquidated_thenDefaultAndPayoutConserveOutput] |
| BLLIQ-ACTION-P13 | Fuzz keeper | HEART_ROLE keeper | `Keeper reward=0` | All proceeds allocated to Treasury | Preview actor has HEART role; reward=0 regardless of preview caller; action keeper has same role | Covered: [test_givenProtocolKeeper_whenLiquidated_thenNoReward][test_givenProtocolKeeper_whenLiquidated_thenNoReward], [test_givenEachProtocolRole_whenLiquidated_thenNoReward][test_givenEachProtocolRole_whenLiquidated_thenNoReward] |
| BLLIQ-ACTION-P14 | Fuzz keeper and DepositManager as keeper | BURNER_LOANS_LIQUIDATOR_ROLE keeper without HEART_ROLE | `Keeper reward=0` | All proceeds allocated to Treasury. When DepositManager is the keeper, redemption debits its custody. | Preview actor has liquidator role; reward=0 regardless of preview caller; action keeper has same role | Covered: [test_givenProtocolKeeper_whenLiquidated_thenNoReward][test_givenProtocolKeeper_whenLiquidated_thenNoReward], [test_givenEachProtocolRole_whenLiquidated_thenNoReward][test_givenEachProtocolRole_whenLiquidated_thenNoReward] |
| BLLIQ-ACTION-P15 | Fuzz keeper | Keeper payout transfer fails; Treasury succeeds | `Liquidation succeeds` | Only keeper obligation stays pending | Quote reward/remainder without delivery; cannot predict blacklisted keeper; action succeeds with only keeper payout pending | Covered: [test_givenKeeperPayoutFails_whenLiquidated_thenOnlyKeeperRemainsPending][test_givenKeeperPayoutFails_whenLiquidated_thenOnlyKeeperRemainsPending] |
| BLLIQ-ACTION-P16 | Fuzz keeper | Treasury payout fails; keeper succeeds | `Liquidation succeeds` | Only liquidated-collateral obligation stays pending | Quote reward/remainder without delivery; action succeeds with only Treasury payout pending | Covered: [test_givenTreasuryPayoutFails_whenLiquidated_thenOnlyTreasuryRemainsPending][test_givenTreasuryPayoutFails_whenLiquidated_thenOnlyTreasuryRemainsPending] |
| BLLIQ-ACTION-P17 | Fuzz keeper | Both final payout transfers fail | `Liquidation succeeds` | Both obligations retained; aggregate reserve equals their sum | Quote totals without delivery; action succeeds and retains both unpaid buckets | Covered: [test_givenBothPayoutsFail_whenLiquidated_thenBothRemainPending][test_givenBothPayoutsFail_whenLiquidated_thenBothRemainPending] |

## Fixed payout rounding and zero-output cases

Use a fixed ordinary keeper without HEART_ROLE or BURNER_LOANS_LIQUIDATOR_ROLE. All amounts below are raw units of the actual output token, including shares; one unit means the smallest representable amount, not necessarily 1e-18 of the underlying. Hard-code the expected integers. Do not fuzz these fixtures or calculate expectations by calling production math.

Action unit tests configure mock Risk with the exact reward below and assert that Core/Custody receive that allocation unchanged. For the same fixed examples in real Risk integration, use OHM decimals=9, underlying decimals=6, all snapshot prices/backing=1e18, principal=1 raw OHM unit and backingMultiplierBps=10000. Required backing rounds up to 1 raw underlying unit. Use expired positions, maxKeeperReward=1000 raw underlying units and an exact preview/redemption conversion. The share fixture must independently establish 100 underlying units redeeming to 1 share.

| ID | Caller | Output mode | Collateral credit / actual output | keeperRewardBps | Exact reward / Treasury remainder | Accounting / preview proof | Test |
| --- | --- | --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-N01 | Fixed ordinary keeper | Underlying | 99 / 99 | 100 | 0 / 99; the percentage reward is 0.99 of a raw unit and rounds down | Success; no keeper obligation or keeper payout; all 99 units allocated to Treasury; preview/action return reward=0 and remainder=99 | Covered: [test_givenSubUnitReward_whenUnderlyingLiquidated_thenZeroReward][test_givenSubUnitReward_whenUnderlyingLiquidated_thenZeroReward] |
| BLLIQ-ACTION-N02 | Fixed ordinary keeper | Shares | 100 underlying / 1 share | 100 | 0 shares / 1 share; the 1-underlying-unit reward converts to 0.01 share and rounds down | Success; no keeper obligation or keeper payout; The complete share is allocated to Treasury; preview/action use share units | Covered: [test_givenSubShareReward_whenSharesLiquidated_thenWholeShareToTreasury][test_givenSubShareReward_whenSharesLiquidated_thenWholeShareToTreasury] |
| BLLIQ-ACTION-N03 | Fixed ordinary keeper | Underlying | 2 / 2 | 9999 | 1 / 1; percentage-only Treasury remainder would be 0.0002 raw units before rounding/backing constraints | Success; reward rounds down and preserves the 1-unit backing requirement; Treasury is allocated the integer remainder 1, never an independently rounded zero; preview/action conserve both output units | Covered: [test_givenSubUnitPercentageRemainder_whenLiquidated_thenIntegerConservation][test_givenSubUnitPercentageRemainder_whenLiquidated_thenIntegerConservation] |
| BLLIQ-ACTION-N04 | Fixed ordinary keeper | Shares | Positive collateral credit / 0 shares from documented vault rounding | 100 | 0 / 0 | Success; default and Inventory reconciliation commit once; no payout obligation or zero-value transfer; preview/action return zero reward and remainder | Covered: [test_givenPositiveCreditAndZeroShareOutput_whenLiquidated_thenNoPayout][test_givenPositiveCreditAndZeroShareOutput_whenLiquidated_thenNoPayout] |

Treasury allocation is actual integer output minus the already-rounded keeper reward. It is not separately rounded down. In the positive-principal, positive-backing examples above, a positive output leaves at least one output unit for Treasury; the zero-output example checks the valid zero-remainder path. Custody tests own delivery, deferral and zero-bucket bookkeeping.

## Settlement failures

| ID | Caller | Input / pre-state | Execution / return | Accounting / events | Preview / consistency | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-T01 | Fuzz keeper | DM returns unexpected output token | `BurnerLoansCore_InvalidSettlement()` | Unchanged; no committed logs | Quote without actual payer approval/receipt/transfer; compare conversion independently; only execution proves delivery, exact receipt and atomic rollback | Covered: [test_givenUnexpectedRedemptionToken_whenLiquidated_thenDefaultRollsBack][test_givenUnexpectedRedemptionToken_whenLiquidated_thenDefaultRollsBack] |
| BLLIQ-ACTION-T02 | Fuzz keeper | New Custody receipts smaller than returned amount; old surplus sufficient | `BurnerLoansCore_InvalidSettlement()` | Unchanged; no committed logs | Quote without actual payer approval/receipt/transfer; compare conversion independently; only execution proves delivery, exact receipt and atomic rollback | Covered: [test_givenOldCustodySurplus_whenNewReceiptShort_thenSurplusCannotMaskIt][test_givenOldCustodySurplus_whenNewReceiptShort_thenSurplusCannotMaskIt] |
| BLLIQ-ACTION-T03 | Fuzz keeper | Risk reward exceeds actual redemption output | `BurnerLoansCore_InvalidSettlement()` | Unchanged; no committed logs | Quote without actual payer approval/receipt/transfer; compare conversion independently; only execution proves delivery, exact receipt and atomic rollback | Covered: [test_givenRiskRewardExceedsOutput_whenLiquidated_reverts][test_givenRiskRewardExceedsOutput_whenLiquidated_reverts] |
| BLLIQ-ACTION-T04 | Fuzz keeper | Injected inconsistent FLOAN aggregate debt exceeds uint128; aggregate collateral remains uint256 | `SafeCastOverflowedUintDowncast(128,total)` | Unchanged; no committed logs | Quote without actual payer approval/receipt/transfer; compare conversion independently; only execution proves delivery, exact receipt and atomic rollback | Covered: [test_givenInjectedAggregateDebtOverflow_whenLiquidated_thenTypedFailureAndRollback][test_givenInjectedAggregateDebtOverflow_whenLiquidated_thenTypedFailureAndRollback] |
| BLLIQ-ACTION-T05 | Fuzz keeper | Late Inventory default-accounting failure | `Exact injected Inventory error` | Unchanged; no committed logs | Quote without actual payer approval/receipt/transfer; compare conversion independently; only execution proves delivery, exact receipt and atomic rollback | Covered: [test_givenLateInventoryFailure_whenLiquidated_thenAllAccountingRollsBack][test_givenLateInventoryFailure_whenLiquidated_thenAllAccountingRollsBack] |
| BLLIQ-ACTION-T06 | Fuzz keeper | Custody rejects credit backing | `BurnerLoansCore_InvalidSettlement()` | Unchanged; no committed logs | Quote without actual payer approval/receipt/transfer; compare conversion independently; only execution proves delivery, exact receipt and atomic rollback | Covered: [test_givenCustodyCreditFailure_whenLiquidated_thenEverythingRollsBack][test_givenCustodyCreditFailure_whenLiquidated_thenEverythingRollsBack] |

## Stateful external-share custody

The modular campaign retains the removed legacy share invariant's multi-borrower scope. It uses three
borrowers, an 18-decimal asset and a separate 6-decimal share token. Deposits span 1..100,000 asset
units; oracle prices span $0.50..$2; time advances span 1 second..31 days. Yield, direct withdrawals, repayments, nonzero origination fees, permissionless and periodic liquidation, Inventory supply/withdrawal, origination
pauses, withdrawal-mode changes and asynchronous-redemption drift are interleaved. Deterministic setup exercises partial and full repayment with share withdrawals between them,
then each remaining settlement path before fuzzing. Assertions and unexpected execution reverts fail
the campaign; empty balances or unavailable modeled inputs may skip an operation.

| ID | Caller | Sequence | Required properties | Test |
| --- | --- | --- | --- | --- |
| BLLIQ-ACTION-S01 | Ordinary keeper and protocol LiquidatorTask; three borrower identities | Arbitrary modeled actions and governance/capability changes within the domain above | Per-borrower collateral/principal, FLOAN aggregates/defaults, Inventory funding, DM liabilities/receipts/cap utilization and external share custody reconcile; custody stays solvent; share/underlying withdrawal, liquidation and yield outputs conserve; failed mode changes are atomic; periphery retains no transient tokens | Covered: [invariant_shareCustodyAndPositionAccountingConserve][invariant_shareCustodyAndPositionAccountingConserve] |

## Shared assertions

Action unit tests use mock Risk for snapshot, fee, health and reward responses used by this function. Assert exact method arguments and call counts, actual Core/FLOAN state and returned configured values; do not duplicate Risk arithmetic in action assertions. Debt-free or full-repayment price-free paths configure the mock to reject unexpected pricing calls. Risk’s suite independently proves math and rounding.

Current Risk applies to existing positions. A role change can change the reward. Core emits `PositionLiquidated` per borrower and `LiquidationBatchSettled` for the batch. After settlement, the action emits `LoanLiquidated` per borrower with the reason. `previewLiquidateFor` rejects an ineligible batch with the same validation error as liquidation. Compare equivalent snapshots and states and preserve validation order. A propagated collateral-token callback failure must roll back defaults and payout credits.

## Legacy regression cases to retain

Carry forward zero-collateral positive-debt default, zero-share-output default with remaining vault dust subsequently claimable as yield, actual-output redemption fee preserving backing (2000 collateral→1800 output vs1875 required backing gives keeper0), ERC7575 externalshares at differentdecimals, liquidation protocolrole reward0, and reopening reusable positionID after default.

| ID | Pre-state | Execution | Required proof | Test |
| --- | --- | --- | --- | --- |
| BLLIQ-ACTION-R01 | Historical zero-collateral positive-debt position; module and Inventory debt agree | Success without redemption | Principal defaults once; zero output and no payout obligation | Covered: [test_givenZeroCollateralDebt_whenLiquidated_thenDebtDefaultsWithoutRedemption][test_givenZeroCollateralDebt_whenLiquidated_thenDebtDefaultsWithoutRedemption] |
| BLLIQ-ACTION-R02 | Solvent vault with yield; 2000e6 collateral redeems to 1800e6 after fee; backing requirement 1875e6 | Reward zero; Treasury receives 1800e6 | Independent backing calculation, actual output balances and default accounting | Covered: [test_givenRedemptionFeeConsumesSurplus_whenLiquidated_thenKeeperCannotTakeBacking][test_givenRedemptionFeeConsumesSurplus_whenLiquidated_thenKeeperCannotTakeBacking] |
| BLLIQ-ACTION-R03 | ERC7575 external shares with 6 decimals; underlying has 18 decimals | Share output paid in external token | 2000e18 underlying becomes 2000e6 shares; reward 20e6, Treasury 1980e6; underlying remains in vault | Covered: [test_givenExternalSharesWithDifferentDecimals_whenLiquidated_thenActualShareTokenPaid][test_givenExternalSharesWithDifferentDecimals_whenLiquidated_thenActualShareTokenPaid] |
| BLLIQ-ACTION-R04 | Borrower defaults and subsequently deposits/borrows again | Reuse canonical position ID | Fresh debt episode and custody; active index reinserted once; historical default retained | Covered: [test_givenDefaultedPosition_whenBorrowerReopens_thenPositionIdReused][test_givenDefaultedPosition_whenBorrowerReopens_thenPositionIdReused] |
| BLLIQ-ACTION-R05 | Existing debt; asset originations disabled | Liquidation still succeeds | Default accounting and actual output unchanged by origination pause | Covered: [test_givenOriginationsDisabled_whenLiquidated_thenDefaultStillSucceeds][test_givenOriginationsDisabled_whenLiquidated_thenDefaultStillSucceeds] |

## Real Risk integration

Use liquidateIntegration.t.sol and liquidateSharesIntegration.t.sol with real Risk, pricing/cache/backing, Core, FLOAN and relevant Inventory/custody dependencies. Fix the borrower/keeper caller because authorization is covered in unit scenarios. Derive expected economics independently from prices, decimal scales and actual settlement state. Use existing legacy math/price tests cited below as regression inputs, without marking the rewritten integration Covered.

| ID | Caller | Integration condition | Execution | Required proof | Preview / consistency | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-P18 | Keeper | Valid real snapshot; compatible custody and funding; independent economic boundary seeds from this function’s numeric rows | Successful operation | Actual balances, collateral/debt, fee/reward and WAD health match an independent calculation; preview agrees only with unchanged prices/conversion | Assert quote independently, then compare corresponding action return fields under equal stored/refreshed snapshots and unchanged conversion; no preview writes | Covered: [test_givenSubUnitReward_whenUnderlyingLiquidated_thenZeroReward][test_givenSubUnitReward_whenUnderlyingLiquidated_thenZeroReward], [test_givenSubUnitPercentageRemainder_whenLiquidated_thenIntegerConservation][test_givenSubUnitPercentageRemainder_whenLiquidated_thenIntegerConservation], [test_givenRedemptionFeeConsumesSurplus_whenLiquidated_thenKeeperCannotTakeBacking][test_givenRedemptionFeeConsumesSurplus_whenLiquidated_thenKeeperCannotTakeBacking], [test_givenRealUnhealthyUnexpiredDebt_whenLiquidated_thenHealthAndBalancesMatch][test_givenRealUnhealthyUnexpiredDebt_whenLiquidated_thenHealthAndBalancesMatch], [test_givenSubShareReward_whenSharesLiquidated_thenWholeShareToTreasury][test_givenSubShareReward_whenSharesLiquidated_thenWholeShareToTreasury], [test_givenPositiveCreditAndZeroShareOutput_whenLiquidated_thenNoPayout][test_givenPositiveCreditAndZeroShareOutput_whenLiquidated_thenNoPayout], [test_givenExternalSharesWithDifferentDecimals_whenLiquidated_thenActualShareTokenPaid][test_givenExternalSharesWithDifferentDecimals_whenLiquidated_thenActualShareTokenPaid] |
| BLLIQ-ACTION-P19 | Keeper | Pricing-dependent path; real feed/cache raises a configured failure; other admission checks pass | Exact configured dependency error | Atomic rollback of all affected contracts, allowances, events and cache writes; do not substitute a mock Risk error for real wiring proof | Assert quote independently, then compare corresponding action return fields under equal stored/refreshed snapshots and unchanged conversion; no preview writes | Covered: [test_givenMaturedDebt_givenOrdinaryKeeper_givenRealPriceStale_whenLiquidated_reverts][test_givenMaturedDebt_givenOrdinaryKeeper_givenRealPriceStale_whenLiquidated_reverts] |

## Transfer callbacks and reentrancy

Use direct underlying custody and two expired eligible positions. Arm the collateral token only after setup. During redemption of the outer position to Custody, the token calls liquidate for the second position, which still has debt and passes public eligibility checks, so the nested call reaches Core's guard. Propagate the callback failure; no additional callback routes are needed here. Custody's own tests cover outgoing payouts.

| ID | Caller | Collateral callback | Execution | Accounting / rollback | Preview / consistency | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-C02 | Fixed ordinary keeper | Underlying transfer from DepositManager to Custody invokes nested liquidation of the second eligible position | Nested `ReentrancyGuardReentrantCall()`; outer `ReentrantFeeToken.CallbackFailed()` | Both positions, aggregate debt/collateral, Inventory principal, token/receipt balances and payout obligations restored; no committed logs | Quote before arming the callback; preview performs no transfer and cannot predict token callback failure | Covered: [test_givenPropagatedCollateralCallback_whenLiquidated_thenMandatoryTransferRollsBack][test_givenPropagatedCollateralCallback_whenLiquidated_thenMandatoryTransferRollsBack] |

## Payout dependency readiness

Other admission checks pass. Payout is selected on Core; direct IEnabler state can drift after Core/action enablement.

| ID | Caller | Payout active | Payout enabled | Execution | Preview | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-D05 | Caller | true | false | PolicyDependency_NotActive(Payout) for liquidation | Same error | No accounting/transfers | Covered: [test_givenPayoutUnavailable_whenLiquidatedOrPreviewed_reverts][test_givenPayoutUnavailable_whenLiquidatedOrPreviewed_reverts], [test_givenEachUnavailablePayoutState_whenLiquidated_thenDependencyIdentified][test_givenEachUnavailablePayoutState_whenLiquidated_thenDependencyIdentified] |
| BLLIQ-ACTION-D06 | Caller | false | true | PolicyDependency_NotActive(Payout) for liquidation | Same error | No accounting/transfers | Covered: [test_givenPayoutUnavailable_whenLiquidatedOrPreviewed_reverts][test_givenPayoutUnavailable_whenLiquidatedOrPreviewed_reverts], [test_givenEachUnavailablePayoutState_whenLiquidated_thenDependencyIdentified][test_givenEachUnavailablePayoutState_whenLiquidated_thenDependencyIdentified] |
| BLLIQ-ACTION-D07 | Caller | false | false | PolicyDependency_NotActive(Payout) for liquidation | Same error | No accounting/transfers | Covered: [test_givenPayoutUnavailable_whenLiquidatedOrPreviewed_reverts][test_givenPayoutUnavailable_whenLiquidatedOrPreviewed_reverts], [test_givenEachUnavailablePayoutState_whenLiquidated_thenDependencyIdentified][test_givenEachUnavailablePayoutState_whenLiquidated_thenDependencyIdentified] |
| BLLIQ-ACTION-D08 | Fuzz all callers | true | true; reports another Kernel | PolicyDependency_KernelMismatch(Payout, expected, reported) for liquidation | Same error | No accounting/transfers | Covered: [test_givenPayoutReportsAnotherKernel_whenLiquidatedOrPreviewed_reverts][test_givenPayoutReportsAnotherKernel_whenLiquidatedOrPreviewed_reverts] |

## Custody exit availability

Action and Core are active/enabled. Permitted borrower for withdrawals; fuzz permissionless keeper for unavailable liquidation custody. Other dependencies are ready.

| ID | Pre-state | Preview / execution | Effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQ-ACTION-D10 | DepositManager locally paused; eligible debt-bearing position | Both revert BurnerLoansCore_InvalidDepositManager(DM) | No default, reserve, custody or balance change | Covered: [test_givenDepositManagerPaused_whenLiquidatedOrPreviewed_reverts][test_givenDepositManagerPaused_whenLiquidatedOrPreviewed_reverts] |
| BLLIQ-ACTION-D11 | Deposit period configured but disabled for new deposits | Both permit eligible liquidation | Exact debt default and keeper/Treasury output conservation | Covered: [test_givenDepositPeriodDisabled_whenLiquidated_thenExitRemainsAvailable][test_givenDepositPeriodDisabled_whenLiquidated_thenExitRemainsAvailable] |

## Additional admission coverage

| ID | Caller | Pre-state | Expected behavior | Test |
| --- | --- | --- | --- | --- |
| BLLIQ-ACTION-D12 | Fuzz keeper/viewer | DepositManager Kernel-inactive; otherwise liquidatable batch | PolicyDependency_NotActive(DepositManager) on preview and execution; custody/debt unchanged | Covered: [test_givenDepositManagerInactive_whenLiquidatedOrPreviewed_reverts][test_givenDepositManagerInactive_whenLiquidatedOrPreviewed_reverts] |

## Keeper destination admission

The caller remains permissionless; reward delivery requires a valid keeper destination only when
Risk returns a positive reward. Payout enforces final settlement admission, and previewLiquidateFor
calls the selected Payout.validatePayoutRecipient(actor) to apply the same rule. Zero rewards do
not create a keeper obligation or call the destination validator.

| ID | Caller / actor | Reward | Preview | Execution and effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-I05 | Zero, otherwise operational | 7 raw units; positive | BurnerLoansPayout_InvalidRecipient(0) | Same Payout error; full rollback of defaults, redemptions, Inventory principal, reserves and custody | Covered: [test_whenZeroAddressKeeperLiquidates_reverts][test_whenZeroAddressKeeperLiquidates_reverts] |
| BLLIQ-ACTION-I06 | Selected Payout, otherwise operational | 7 raw units; positive | BurnerLoansPayout_InvalidRecipient(Payout) | Same Payout error; full rollback of defaults, redemptions, Inventory principal, reserves and custody | Covered: [test_whenPayoutKeeperLiquidates_reverts][test_whenPayoutKeeperLiquidates_reverts] |
| BLLIQ-ACTION-P20 | Independently zero / selected Payout | 0 | Quote zero keeper reward and complete Treasury allocation | Liquidation succeeds; Treasury receives all 2,000,000,000 raw output units; no keeper claim or pending reserve | Covered: [test_givenZeroReward_whenKeeperDestinationUnused][test_givenZeroReward_whenKeeperDestinationUnused] |

## Oracle requirements for matured debt

All positions have positive principal and normal lifecycle/custody/solvency checks pass.

Protocol means HEART_ROLE, BURNER_LOANS_LIQUIDATOR_ROLE or both. Ordinary means neither role and
retains the existing priced reward path, including the backing-surplus cap. The oracle-independent
exception is protocol-only; no separate ordinary zero-config-reward exceptions are proposed.

Batch admission validates borrower identities and positive principal before deciding whether prices
are needed. A zero-principal position is invalid and rejects with BurnerLoansCore_NoDebt(); it
never requests a snapshot as a fallback. Preview retains its initial custody-solvency check.

After that validation, expiry determines whether health needs prices. Ordinary keeper admission
still refreshes pricing, including zero configured rewards, while only all-expired protocol
selections may omit it. Local health validation may use an unused zero snapshot for that branch;
no snapshot crosses the Liquidate-to-Core or Core-to-Risk settlement/reward interfaces.

Core resolves the keeper's current protocol roles after redemption and supplies the actual output
to Risk. Risk validates its lifecycle and canonical market, returns zero before pricing for a
protocol keeper, and otherwise reads its current cached/live snapshot when needed for the reward.
The health and reward reads can occur at different points in the transaction. Preview/execution
allocation agrees when prices and redemption conversion are unchanged. Execution still revalidates
positions after stateful refresh before Core settlement.

See [Core's reward pricing cases](../BurnerLoansCore/settleLiquidation.md#reward-pricing-owned-by-risk)
and [Risk's price ownership cases](../BurnerLoansRisk/keeperReward.md#reward-price-ownership).

For the all-expired healthy rows, every selected position is both expired and healthy. Health
labels describe the economic fixture established before the outage; eligibility of an expired
position must not read health after the outage. Test exact maturity and one second after it.
In mixed rows, the maturity of each unhealthy position is stated explicitly.

Each outage row below applies independently to each fault in this input domain. Other dependencies
remain ready. E denotes the exact underlying error below. Execution price refresh failure is reported as W(E) = BurnerLoans_PriceSnapshotUnavailable(E); previews retain E.

| Fault | PRICE | PriceCache | Backing oracle | E |
| --- | --- | --- | --- | --- |
| PRICE reverts | getPrice reverts | Unset | Ready | Exact injected revert data |
| Cache reverts | Fresh | Active/enabled; execution refresh or preview read reverts | Ready | Exact injected revert data |
| Backing reverts | Fresh | Unset | Active/enabled; backing() reverts | Exact injected revert data |
| Backing paused | Fresh | Unset | Active but paused | PolicyDependency_NotActive(backingOracle) |
| PRICE stale | Stale | Unset | Ready | BurnerLoans_InvalidPrice() |

For an all-expired protocol batch, success means no snapshot/PRICE/cache/backing calls, reward=0, all actual redeemed
collateral allocated to Treasury, complete position/index/custody cleanup and default principal
released from debt-cap accounting. Preview quotes the same allocation without writes. A revert
leaves every selected position, custody balance and Inventory/Payout ledger unchanged.

Protocol callers still require prices when any selected position is unexpired. P21/P22/P23
are NO-OUTAGE controls: PRICE, any configured PriceCache and BackingOracle are all operational.
In P22/P23 the function reads a valid snapshot and calculates the unexpired position's health;
its unhealthy status is not assumed or inferred without prices. In P21, available prices/backing
establish the below-backing state and cap the ordinary reward. The protocol-only no-price
exception described above does not apply to mixed batches containing unexpired debt.

| ID | Caller | Selected position mix | Pricing availability / required reads | Execution | Preview | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQ-ACTION-D13 | Ordinary | All expired and healthy | OUTAGE: each fault above | Revert W(E) for the priced reward path | Revert E; no writes | Covered: [test_givenExpiredHealthyOrdinaryDebt_givenOracleOutage_reverts][test_givenExpiredHealthyOrdinaryDebt_givenOracleOutage_reverts], [zero reward configuration][test_givenExpiredOrdinaryDebt_givenZeroRewardConfig_givenOracleOutage_reverts] |
| BLLIQ-ACTION-D14 | Protocol; each exclusive role and their overlap | All expired and healthy | OUTAGE: each fault above | Protocol success without prices | Successful zero-reward quote without prices | Covered: [test_givenExpiredHealthyProtocolDebt_givenPriceReverts_whenLiquidated][test_givenExpiredHealthyProtocolDebt_givenPriceReverts_whenLiquidated], [test_givenExpiredHealthyProtocolDebt_givenCacheReverts_whenLiquidated][test_givenExpiredHealthyProtocolDebt_givenCacheReverts_whenLiquidated], [test_givenExpiredHealthyProtocolDebt_givenBackingReverts_whenLiquidated][test_givenExpiredHealthyProtocolDebt_givenBackingReverts_whenLiquidated], [test_givenExpiredHealthyProtocolDebt_givenBackingPaused_whenLiquidated][test_givenExpiredHealthyProtocolDebt_givenBackingPaused_whenLiquidated], [test_givenExpiredHealthyProtocolDebt_givenPriceStale_whenLiquidated][test_givenExpiredHealthyProtocolDebt_givenPriceStale_whenLiquidated], [test_givenExpiredHealthyProtocolDebt_givenPriceReverts_whenPreviewed][test_givenExpiredHealthyProtocolDebt_givenPriceReverts_whenPreviewed], [test_givenExpiredHealthyProtocolDebt_givenCacheReverts_whenPreviewed][test_givenExpiredHealthyProtocolDebt_givenCacheReverts_whenPreviewed], [test_givenExpiredHealthyProtocolDebt_givenBackingReverts_whenPreviewed][test_givenExpiredHealthyProtocolDebt_givenBackingReverts_whenPreviewed], [test_givenExpiredHealthyProtocolDebt_givenBackingPaused_whenPreviewed][test_givenExpiredHealthyProtocolDebt_givenBackingPaused_whenPreviewed], [test_givenExpiredHealthyProtocolDebt_givenPriceStale_whenPreviewed][test_givenExpiredHealthyProtocolDebt_givenPriceStale_whenPreviewed] |
| BLLIQ-ACTION-D24 | Ordinary or protocol | All unexpired and unhealthy | OUTAGE: each fault above | Revert W(E): health eligibility requires prices | Revert E; no writes | Covered: [test_givenUnexpiredUnhealthyDebt_givenOracleOutage_reverts][test_givenUnexpiredUnhealthyDebt_givenOracleOutage_reverts] |
| BLLIQ-ACTION-D25 | Ordinary or protocol | Expired healthy positions plus unexpired unhealthy positions | OUTAGE: each fault above | Entire explicit batch reverts W(E); no partial default of the expired subset | Revert E for the entire quote | Covered: [test_givenMixedMaturityDebt_givenOracleOutage_reverts][test_givenMixedMaturityDebt_givenOracleOutage_reverts], [test_givenMixedMaturityProtocolDebt_givenOracleOutage_whenOnlyExpiredSelected][test_givenMixedMaturityProtocolDebt_givenOracleOutage_whenOnlyExpiredSelected], [test_givenMixedMaturityProtocolDebt_givenOracleOutage_whenOnlyExpiredPreviewed][test_givenMixedMaturityProtocolDebt_givenOracleOutage_whenOnlyExpiredPreviewed] |
| BLLIQ-ACTION-D26 | Protocol; each exclusive role and their overlap | Expired healthy positions plus expired unhealthy positions; none unexpired | OUTAGE: each fault above | Protocol success: maturity qualifies every position independently of health | Successful zero-reward quote without prices | Covered: [test_givenExpiredMixedHealthProtocolDebt_givenPriceReverts_whenLiquidated][test_givenExpiredMixedHealthProtocolDebt_givenPriceReverts_whenLiquidated], [test_givenExpiredMixedHealthProtocolDebt_givenCacheReverts_whenLiquidated][test_givenExpiredMixedHealthProtocolDebt_givenCacheReverts_whenLiquidated], [test_givenExpiredMixedHealthProtocolDebt_givenBackingReverts_whenLiquidated][test_givenExpiredMixedHealthProtocolDebt_givenBackingReverts_whenLiquidated], [test_givenExpiredMixedHealthProtocolDebt_givenBackingPaused_whenLiquidated][test_givenExpiredMixedHealthProtocolDebt_givenBackingPaused_whenLiquidated], [test_givenExpiredMixedHealthProtocolDebt_givenPriceStale_whenLiquidated][test_givenExpiredMixedHealthProtocolDebt_givenPriceStale_whenLiquidated], [test_givenExpiredMixedHealthProtocolDebt_givenPriceReverts_whenPreviewed][test_givenExpiredMixedHealthProtocolDebt_givenPriceReverts_whenPreviewed], [test_givenExpiredMixedHealthProtocolDebt_givenCacheReverts_whenPreviewed][test_givenExpiredMixedHealthProtocolDebt_givenCacheReverts_whenPreviewed], [test_givenExpiredMixedHealthProtocolDebt_givenBackingReverts_whenPreviewed][test_givenExpiredMixedHealthProtocolDebt_givenBackingReverts_whenPreviewed], [test_givenExpiredMixedHealthProtocolDebt_givenBackingPaused_whenPreviewed][test_givenExpiredMixedHealthProtocolDebt_givenBackingPaused_whenPreviewed], [test_givenExpiredMixedHealthProtocolDebt_givenPriceStale_whenPreviewed][test_givenExpiredMixedHealthProtocolDebt_givenPriceStale_whenPreviewed] |
| BLLIQ-ACTION-D27 | Ordinary | Expired healthy positions plus expired unhealthy positions; none unexpired | OUTAGE: each fault above | Revert W(E) for the priced reward path | Revert E; no writes | Covered: [test_givenExpiredMixedHealthOrdinaryDebt_givenOracleOutage_reverts][test_givenExpiredMixedHealthOrdinaryDebt_givenOracleOutage_reverts] |
| BLLIQ-ACTION-P21 | Ordinary | All expired and unhealthy, below required backing | NO OUTAGE: PRICE/cache/backing operational; principal=100e9 OHM, collateral=2000e6 assets, asset=$1, OHM=$25, backing=$20, multiplier=12500 BPS, maxLTV=8500 BPS | Required backing=2500e6 > collateral; default succeeds, reward=0, Treasury=2000e6 | Same zero reward and complete Treasury allocation, using available prices/backing | Covered: [test_givenMaturedDebt_givenOrdinaryKeeper_givenCollateralBelowBacking_whenLiquidated][test_givenMaturedDebt_givenOrdinaryKeeper_givenCollateralBelowBacking_whenLiquidated] |
| BLLIQ-ACTION-P22 | Protocol | Expired healthy positions plus unexpired unhealthy positions | NO OUTAGE: PRICE/cache/backing operational; snapshot and health reads required | Success using prices to verify unexpired health; zero reward | Same allocation and eligibility; no writes | Covered: [test_givenMixedMaturityProtocolDebt_givenOperationalOracles][test_givenMixedMaturityProtocolDebt_givenOperationalOracles] |
| BLLIQ-ACTION-P23 | Ordinary | Expired healthy positions plus unexpired unhealthy positions | NO OUTAGE: PRICE/cache/backing operational; health and reward pricing required | Success using prices to verify unexpired health; reward retains the backing-surplus cap | Same capped reward/Treasury allocation; no writes | Covered: [test_givenMixedMaturityOrdinaryDebt_givenOperationalOracles][test_givenMixedMaturityOrdinaryDebt_givenOperationalOracles] |

The distinction in D25/D26 is intentional: an unhealthy position that is also expired needs no
health read. A mixed batch only requires health pricing when at least one position is unexpired.
An expired-only protocol selection remains liquidatable when the D25 batch cannot execute.

Automation alternates expired-first and unhealthy-first priority on successive visits to each asset,
using independently saved active-borrower offsets. An unhealthy-first visit can settle without
scanning expiry. An empty preferred page permits the other lane; failed unhealthy discovery retains
its cursor and permits expiry discovery. Failed expiry discovery ends the visit. A nonempty selection
consumes the visit's single liquidation attempt, whether settlement succeeds or fails. The explicit
[expired-only bounded Lens selection](../BurnerLoansLens/getExpiredBorrowersBoundedFor.md) quotes zero
reward for the task actor and permits expired protocol settlement without prices. Canonical, custody
and Risk quote failures remain errors. Priced Lens APIs and Liquidate admission are unchanged:
ordinary execution still requires prices and protocol all-expired selections receive zero reward.

## Liquidation reasons and operator access

| ID | Caller | Conditions | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLLIQ-LIQUIDATE-P01 | Ordinary keeper | Maturity equality and failed health | Settle and emit `Expired`. | Covered: [test][test_givenExpiredLoan_whenLiquidated] |
| BLLIQ-LIQUIDATE-P02 | Ordinary keeper | Unexpired loan with failed live health | Settle and emit `Price`. | Covered: [test][test_givenUnexpiredUnhealthyLoan_whenLiquidated] |
| BLLIQ-LIQUIDATE-P03 | Protocol keeper | Protocol keeper with all loans expired during an oracle outage | Settle and emit `Expired` using the price-independent path. | Covered: [test][test_givenExpiredLoan_givenOracleOutage_whenProtocolLiquidates] |
| BLLIQ-LIQUIDATE-P04 | Ordinary keeper | Expired and unexpired unhealthy debt in one batch | Settle both and emit the reason for each borrower. | Covered: [test][test_givenExpiredAndUnexpiredLoans_whenBatchLiquidated] |
| BLLIQ-LIQUIDATE-T01 | Ordinary keeper | Mandatory Core settlement reverts | Propagate the error, preserve debt and emit no liquidation event. | Covered: [test][test_givenUnhealthyLoan_whenSettlementFails_reverts] |
| BLLIQ-LIQUIDATE-P05 | Unlisted keeper | Whitelist enabled and unexpired unhealthy loan | Liquidation settles the debt and emits the Price reason. | Covered: [test][test_givenWhitelistEnforced_whenUnlistedKeeperLiquidates] |

[invariant_modelMatchesEveryAuthoritativeLedger]: accounting.invariants.t.sol#L39
[invariant_shareCustodyAndPositionAccountingConserve]: liquidateShares.invariant.t.sol#L209
[test_givenActionKernelGetterReverts_whenAnyKeeperLiquidates]: liquidate.t.sol#L437
[test_givenActionKernelGetterReverts_whenLiquidated_thenGetterIsNotRead]: liquidate.t.sol#L411
[test_givenActionReEnabled_whenLiquidated_thenDefaultSucceeds]: liquidate.t.sol#L546
[test_givenActionReactivated_whenLiquidated_thenDefaultSucceeds]: liquidate.t.sol#L555
[test_givenMaturedDebt_givenOrdinaryKeeper_givenRealPriceStale_whenLiquidated_reverts]: liquidateIntegration.t.sol#L77
[test_givenBothPayoutsFail_whenLiquidated_thenBothRemainPending]: liquidatePayout.t.sol#L33
[test_givenCoreUnavailable_whenLiquidated_thenDependencyIdentified]: liquidate.t.sol#L483
[test_givenCustodyCreditFailure_whenLiquidated_thenEverythingRollsBack]: liquidateSettlement.t.sol#L78
[test_givenDefaultedPosition_whenBorrowerReopens_thenPositionIdReused]: liquidateIntegration.t.sol#L192
[test_givenDepositManagerInactive_whenLiquidatedOrPreviewed_reverts]: liquidate.t.sol#L28
[test_givenDepositManagerPaused_whenLiquidatedOrPreviewed_reverts]: liquidate.t.sol#L50
[test_givenDepositPeriodDisabled_whenLiquidated_thenExitRemainsAvailable]: liquidate.t.sol#L43
[test_givenDisabledActionAndEveryCoreState_whenLiquidated_thenLocalPauseWins]: liquidate.t.sol#L562
[test_givenDisabledAction_whenLiquidated_thenLocalPauseWins]: liquidate.t.sol#L471
[test_givenEachProtocolRole_whenLiquidated_thenNoReward]: liquidateIntegration.t.sol#L113
[test_givenEachUnavailableInventoryState_whenLiquidated_thenDependencyIdentified]: liquidate.t.sol#L614
[test_givenEachUnavailablePayoutState_whenLiquidated_thenDependencyIdentified]: liquidate.t.sol#L536
[test_givenEveryUnavailableCoreState_whenLiquidated_thenDependencyIdentified]: liquidate.t.sol#L600
[test_givenExactlyExpiredHealthyDebt_whenLiquidated_thenAllowed]: liquidate.t.sol#L228
[test_givenExpiredDebt_whenTimeIsMaximum_thenLiquidates]: liquidate.t.sol#L323
[test_givenExpiredDebt_whenTimeJustAfterMaturity_thenLiquidates]: liquidate.t.sol#L330
[test_givenExpiredHealthyDebt_whenLiquidated_thenAllowed]: liquidate.t.sol#L239
[test_givenExternalSharesWithDifferentDecimals_whenLiquidated_thenActualShareTokenPaid]: liquidateSharesIntegration.t.sol#L78
[test_givenHealthyDebt_whenOneSecondBeforeMaturity_reverts]: liquidate.t.sol#L335
[test_givenHealthyUnexpiredDebt_whenLiquidated_reverts]: liquidate.t.sol#L207
[test_givenInactiveActionAndEveryOtherState_whenLiquidated_thenOwnPolicyIdentified]: liquidate.t.sol#L577
[test_givenInactiveAction_whenLiquidated_thenOwnPolicyIdentified]: liquidate.t.sol#L452
[test_givenInjectedAggregateDebtOverflow_whenLiquidated_thenTypedFailureAndRollback]: liquidateSettlement.t.sol#L90
[test_givenInsolventCustody_whenLiquidated_reverts]: liquidate.t.sol#L251
[test_givenInventoryUnavailable_whenLiquidated_reverts]: liquidate.t.sol#L372
[test_givenKeeperPayoutFails_whenLiquidated_thenOnlyKeeperRemainsPending]: liquidatePayout.t.sol#L21
[test_givenLateInventoryFailure_whenLiquidated_thenAllAccountingRollsBack]: liquidateSettlement.t.sol#L38
[test_givenOldCustodySurplus_whenNewReceiptShort_thenSurplusCannotMaskIt]: liquidateSettlement.t.sol#L60
[test_givenOriginationsDisabled_whenLiquidated_thenDefaultStillSucceeds]: liquidateIntegration.t.sol#L220
[test_givenPayoutReportsAnotherKernel_whenLiquidatedOrPreviewed_reverts]: liquidate.t.sol#L500
[test_givenPayoutUnavailable_whenLiquidatedOrPreviewed_reverts]: liquidate.t.sol#L518
[test_givenPositiveCreditAndZeroShareOutput_whenLiquidated_thenNoPayout]: liquidateSharesIntegration.t.sol#L49
[test_givenPropagatedCollateralCallback_whenLiquidated_thenMandatoryTransferRollsBack]: liquidateCallback.t.sol#L72
[test_givenProtocolKeeper_whenLiquidated_thenNoReward]: liquidateIntegration.t.sol#L48
[test_givenRealUnhealthyUnexpiredDebt_whenLiquidated_thenHealthAndBalancesMatch]: liquidateIntegration.t.sol#L229
[test_givenRedemptionFeeConsumesSurplus_whenLiquidated_thenKeeperCannotTakeBacking]: liquidateIntegration.t.sol#L145
[test_givenReportedKernelMismatch_whenAnyKeeperLiquidates]: liquidate.t.sol#L422
[test_givenReportedKernelMismatch_whenLiquidated_thenGetterIsNotRead]: liquidate.t.sol#L400
[test_givenRiskRewardExceedsOutput_whenLiquidated_reverts]: liquidateSettlement.t.sol#L24
[test_givenSettlementRoleRevoked_whenLiquidated_reverts]: liquidate.t.sol#L390
[test_givenSubShareReward_whenSharesLiquidated_thenWholeShareToTreasury]: liquidateSharesIntegration.t.sol#L40
[test_givenSubUnitPercentageRemainder_whenLiquidated_thenIntegerConservation]: liquidateIntegration.t.sol#L39
[test_givenSubUnitReward_whenUnderlyingLiquidated_thenZeroReward]: liquidateIntegration.t.sol#L30
[test_givenTreasuryPayoutFails_whenLiquidated_thenOnlyTreasuryRemainsPending]: liquidatePayout.t.sol#L27
[test_givenUnexpectedRedemptionToken_whenLiquidated_thenDefaultRollsBack]: liquidateSettlement.t.sol#L48
[test_givenUnexpiredDebt_whenHealthBelowThreshold_thenLiquidates]: liquidate.t.sol#L300
[test_givenUnhealthyDebt_whenLiquidated_thenDefaultAndPayoutConserveOutput]: liquidate.t.sol#L114
[test_givenZeroBorrowerAtAnyIndex_whenLiquidated_reverts]: liquidate.t.sol#L275
[test_givenZeroCollateralDebt_whenLiquidated_thenDebtDefaultsWithoutRedemption]: liquidateIntegration.t.sol#L172
[test_givenZeroReward_whenKeeperDestinationUnused]: liquidatePayout.t.sol#L157
[test_whenAdjacentDuplicate_reverts]: liquidate.t.sol#L164
[test_whenBatchEmpty_reverts]: liquidate.t.sol#L133
[test_whenBatchFiftyOneContainsZeroBorrower_reverts]: liquidate.t.sol#L341
[test_whenBorrowerHasNoDebt_reverts]: liquidate.t.sol#L195
[test_whenBorrowerZero_reverts]: liquidate.t.sol#L155
[test_whenCallerAndResultBoundarySeeds_thenForwardsUnchanged]: liquidate.t.sol#L353
[test_whenFiftyBorrowersLiquidated_thenEveryPositionSettledOnce]: liquidateBatch.t.sol#L132
[test_whenFiftyOneBorrowersLiquidated_thenEveryPositionSettledOnce]: liquidateBatch.t.sol#L122
[test_whenHealthAtAndAboveThreshold_reverts]: liquidate.t.sol#L293
[test_whenHealthOneUnitBelowThreshold_thenLiquidates]: liquidate.t.sol#L313
[test_whenHealthZero_thenLiquidates]: liquidate.t.sol#L318
[test_whenLargeBatchContainsZeroBorrower_reverts]: liquidate.t.sol#L142
[test_whenMaxUint8BorrowersLiquidated_thenEveryPositionSettledOnce]: liquidateBatch.t.sol#L127
[test_whenNonAdjacentDuplicate_reverts]: liquidate.t.sol#L179
[test_whenPayoutKeeperLiquidates_reverts]: liquidatePayout.t.sol#L141
[test_whenPermissionlessKeeperLiquidates_thenForwardsKeeperAndCoreResult]: liquidate.t.sol#L66
[test_whenValidBatchLiquidated_thenEveryPositionSettledOnce]: liquidateBatch.t.sol#L22
[test_whenZeroAddressKeeperLiquidates_reverts]: liquidatePayout.t.sol#L125
[test_whenZeroBorrowerAtFirstMiddleAndLast_reverts]: liquidate.t.sol#L346
[test_givenExpiredHealthyOrdinaryDebt_givenOracleOutage_reverts]: liquidateIntegration.t.sol#L303
[test_givenExpiredHealthyProtocolDebt_givenPriceReverts_whenLiquidated]: liquidateIntegration.t.sol#L337
[test_givenExpiredHealthyProtocolDebt_givenCacheReverts_whenLiquidated]: liquidateIntegration.t.sol#L351
[test_givenExpiredHealthyProtocolDebt_givenBackingReverts_whenLiquidated]: liquidateIntegration.t.sol#L365
[test_givenExpiredHealthyProtocolDebt_givenBackingPaused_whenLiquidated]: liquidateIntegration.t.sol#L379
[test_givenExpiredHealthyProtocolDebt_givenPriceStale_whenLiquidated]: liquidateIntegration.t.sol#L393
[test_givenExpiredHealthyProtocolDebt_givenPriceReverts_whenPreviewed]: liquidateIntegration.t.sol#L407
[test_givenExpiredHealthyProtocolDebt_givenCacheReverts_whenPreviewed]: liquidateIntegration.t.sol#L421
[test_givenExpiredHealthyProtocolDebt_givenBackingReverts_whenPreviewed]: liquidateIntegration.t.sol#L435
[test_givenExpiredHealthyProtocolDebt_givenBackingPaused_whenPreviewed]: liquidateIntegration.t.sol#L449
[test_givenExpiredHealthyProtocolDebt_givenPriceStale_whenPreviewed]: liquidateIntegration.t.sol#L463
[test_givenUnexpiredUnhealthyDebt_givenOracleOutage_reverts]: liquidateIntegration.t.sol#L477
[test_givenMixedMaturityDebt_givenOracleOutage_reverts]: liquidateIntegration.t.sol#L498
[test_givenMixedMaturityProtocolDebt_givenOracleOutage_whenOnlyExpiredSelected]: liquidateIntegration.t.sol#L702
[test_givenMixedMaturityProtocolDebt_givenOracleOutage_whenOnlyExpiredPreviewed]: liquidateIntegration.t.sol#L784
[test_givenExpiredMixedHealthProtocolDebt_givenPriceReverts_whenLiquidated]: liquidateIntegration.t.sol#L532
[test_givenExpiredMixedHealthProtocolDebt_givenCacheReverts_whenLiquidated]: liquidateIntegration.t.sol#L549
[test_givenExpiredMixedHealthProtocolDebt_givenBackingReverts_whenLiquidated]: liquidateIntegration.t.sol#L566
[test_givenExpiredMixedHealthProtocolDebt_givenBackingPaused_whenLiquidated]: liquidateIntegration.t.sol#L583
[test_givenExpiredMixedHealthProtocolDebt_givenPriceStale_whenLiquidated]: liquidateIntegration.t.sol#L600
[test_givenExpiredMixedHealthProtocolDebt_givenPriceReverts_whenPreviewed]: liquidateIntegration.t.sol#L617
[test_givenExpiredMixedHealthProtocolDebt_givenCacheReverts_whenPreviewed]: liquidateIntegration.t.sol#L634
[test_givenExpiredMixedHealthProtocolDebt_givenBackingReverts_whenPreviewed]: liquidateIntegration.t.sol#L651
[test_givenExpiredMixedHealthProtocolDebt_givenBackingPaused_whenPreviewed]: liquidateIntegration.t.sol#L668
[test_givenExpiredMixedHealthProtocolDebt_givenPriceStale_whenPreviewed]: liquidateIntegration.t.sol#L685
[test_givenExpiredMixedHealthOrdinaryDebt_givenOracleOutage_reverts]: liquidateIntegration.t.sol#L516
[test_givenMaturedDebt_givenOrdinaryKeeper_givenCollateralBelowBacking_whenLiquidated]: liquidateIntegration.t.sol#L825
[test_givenMixedMaturityProtocolDebt_givenOperationalOracles]: liquidateIntegration.t.sol#L840
[test_givenMixedMaturityOrdinaryDebt_givenOperationalOracles]: liquidateIntegration.t.sol#L857
[test_givenDebtFreeBorrower_givenReadyOracles_whenLiquidatedOrPreviewed_reverts]: liquidateIntegration.t.sol#L284
[test_givenDebtFreeBorrower_givenOracleOutage_whenLiquidatedOrPreviewed_reverts]: liquidateIntegration.t.sol#L262
[test_givenExpiredOrdinaryDebt_givenZeroRewardConfig_givenOracleOutage_reverts]: liquidateIntegration.t.sol#L313
[test_givenExpiredLoan_whenLiquidated]: liquidationReason.t.sol#L14
[test_givenUnexpiredUnhealthyLoan_whenLiquidated]: liquidationReason.t.sol#L24
[test_givenExpiredLoan_givenOracleOutage_whenProtocolLiquidates]: liquidationReason.t.sol#L44
[test_givenExpiredAndUnexpiredLoans_whenBatchLiquidated]: liquidationReason.t.sol#L56
[test_givenUnhealthyLoan_whenSettlementFails_reverts]: liquidationReason.t.sol#L91
[test_givenWhitelistEnforced_whenUnlistedKeeperLiquidates]: liquidationReason.t.sol#L31
