<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansCore.settleLiquidation coverage plan

Source: [settleLiquidation](../../../policies/burnerloans/BurnerLoansCore.sol#L586). Coverage is recorded in the Test column; legacy references alone do not prove the rewritten API.

Coverage records implemented scenario domains and assertions. Test pass/fail results are separate from coverage.

## Domains and notation

Scenario scope: `BLCORE-SETTLE-LIQUIDATE` identifies this contract/function.

Own-policy admission: require Kernel-active BurnerLoansCore; own inactivity uses `BurnerLoans_PolicyNotActive(BurnerLoansCore)` before body/input/idempotent work. Preserve earlier local-state and authorization guards. Successful body scenarios assume Local active=true, except explicit admission failures.

Error ownership: local policy inactivity uses the component’s BurnerLoans_PolicyNotActive(BurnerLoansCore) error. `PolicyDependency_NotActive(component)` identifies an unavailable external dependency; no additional lifecycle gates are implied.

Required caller role: `BL_LIQUIDATION_POLICY_ROLE`. Inputs: asset, borrowers:address[], keeper. Admission is specified in the function-local matrix below. Callers in body rows satisfy every admission condition. Public action numeric/economic restrictions belong to the corresponding action plan.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Scenario setup

Body inputs are otherwise valid. Admission order: Core activity, Core enablement, required operation role. Core’s guard runs before these checks. Every rejection leaves balances, approvals and module/accounting state unchanged.

## Authorization

Fixed for this table: Local active: true; Local enabled: true.

| ID | Caller | Required role held | Execution | Test |
| --- | --- | --- | --- | --- |
| BLCORE-SETTLE-LIQUIDATE-A01 | BL_LIQUIDATION_POLICY_ROLE holder | true | Body executes | Covered: [test][test_givenAdmittedAction_whenLocalPauseAndCoreBindingDiffer] |
| BLCORE-SETTLE-LIQUIDATE-A02 | Fuzz EOA/contracts excluding every BL_LIQUIDATION_POLICY_ROLE holder | false | ROLES_RequireRole(BL_LIQUIDATION_POLICY_ROLE) | Covered: [test][test_whenCallerLacksSettlementRole_reverts] |
| BLCORE-SETTLE-LIQUIDATE-A03 | Policy holding only sibling operation role | false | ROLES_RequireRole(BL_LIQUIDATION_POLICY_ROLE) | Covered: [test][test_givenOnlySiblingRole_whenSettled_reverts] |
| BLCORE-SETTLE-LIQUIDATE-A04 | Role-holding policy reporting another Kernel | true | Body executes; no caller Kernel or membership query | Covered: [test][test_givenWrongKernelCaller_whenSettled] |

## Lifecycle

Fixed for this table: Required role held: true.

| ID | Caller | Local active | Local enabled | Execution | Test |
| --- | --- | --- | --- | --- | --- |
| BLCORE-SETTLE-LIQUIDATE-L01 | BL_LIQUIDATION_POLICY_ROLE holder | true | false | NotEnabled() | Covered: [test][test_givenCoreDisabled_whenSettled_reverts] |
| BLCORE-SETTLE-LIQUIDATE-L02 | BL_LIQUIDATION_POLICY_ROLE holder | false | true | BurnerLoans_PolicyNotActive(BurnerLoansCore) | Covered: [test][test_givenCoreInactive_whenSettled_reverts] |
| BLCORE-SETTLE-LIQUIDATE-L03 | BL_LIQUIDATION_POLICY_ROLE holder | false | false | BurnerLoans_PolicyNotActive(BurnerLoansCore) | Covered: [test][test_givenCoreInactive_whenSettled_reverts] |
| BLCORE-SETTLE-LIQUIDATE-D01 | Inactive role-holding policy | true | true | Body executes; caller Kernel membership is irrelevant | Covered: [test][test_givenCallerInactive_whenSettled] |
| BLCORE-SETTLE-LIQUIDATE-D02 | Role-holding EOA | true | true | Body executes; no contract code or identity metadata required | Covered: [test][test_givenRoleHoldingEOA_whenSettled] |

The operation role is the sole caller admission requirement. Caller Kernel membership, reported Kernel, contract code, local enablement and `core()` binding are not inspected. EOAs and contracts holding the role reach the body with otherwise-valid inputs. Governance revokes the role to remove settlement authority. Core retains its own lifecycle and settlement guard; public actions enforce their own lifecycle and actual-caller grants.

For each admission rejection, add an invalid action input to prove guard precedence. An authorized nested settlement or guarded lifecycle/pointer mutation rejects `ReentrancyGuardReentrantCall()`. Separate caught callbacks (one outer operation) from propagated failures (rollback). Dependency getter failures propagate their exact configured error. Read-only callbacks are not final-accounting evidence.

## Invalid inputs

| ID | Caller | Invalid parameter | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLCORE-SETTLE-LIQUIDATE-I01 | BL_LIQUIDATION_POLICY_ROLE holder | Later borrower position exists with zero debt | FLOAN_InvalidAmount() | Earlier defaults and all receipt/payout state roll back | Covered: [test][test_givenLaterBorrowerWithoutDebt_whenLiquidated_reverts] |
| BLCORE-SETTLE-LIQUIDATE-I02 | BL_LIQUIDATION_POLICY_ROLE holder | DM returned token differs from expected | BurnerLoansCore_InvalidSettlement() | Unchanged; no committed logs | Covered: [test][test_givenUnexpectedOutputToken_whenLiquidated_reverts] |
| BLCORE-SETTLE-LIQUIDATE-I03 | BL_LIQUIDATION_POLICY_ROLE holder | Custody balance decreased during incoming redemption | BurnerLoansCore_InvalidSettlement() | Unchanged; no committed logs | Covered: [test][test_givenDecreasingBalance_whenLiquidated_reverts] |
| BLCORE-SETTLE-LIQUIDATE-I04 | BL_LIQUIDATION_POLICY_ROLE holder | Custody incoming delta smaller than returned amount; old surplus present | BurnerLoansCore_InvalidSettlement() | Unchanged; no committed logs | Covered: [test][test_givenShortPayoutReceipt_whenLiquidated_reverts] |
| BLCORE-SETTLE-LIQUIDATE-I05 | BL_LIQUIDATION_POLICY_ROLE holder | Custody incoming delta larger than returned amount | BurnerLoansCore_InvalidSettlement() | Unchanged; no committed logs | Covered: [test][test_givenExcessReceipt_whenLiquidated_reverts] |
| BLCORE-SETTLE-LIQUIDATE-I06 | BL_LIQUIDATION_POLICY_ROLE holder | Risk reward>actual redemption output | BurnerLoansCore_InvalidSettlement() | Unchanged; no committed logs | Covered: [test][test_givenExcessiveReward_whenLiquidated_reverts] |
| BLCORE-SETTLE-LIQUIDATE-I07 | BL_LIQUIDATION_POLICY_ROLE holder | Custody rejects credit after receipt | BurnerLoansCore_InvalidSettlement() | Unchanged; no committed logs | Covered: [test][test_givenPayoutCreditRejected_whenLiquidated_reverts] |

## Numeric boundaries and arithmetic

Fixed for this table: Accounting / events: Unchanged; no committed logs.

| ID | Caller | Numeric input / arithmetic condition | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLCORE-SETTLE-LIQUIDATE-N01 | BL_LIQUIDATION_POLICY_ROLE holder | Injected inconsistent FLOAN accounting; aggregate debt>MAX128 | SafeCastOverflowedUintDowncast(128,total) | Covered: [test][test_givenInconsistentAggregate_whenLiquidated_reverts] |

## Successful execution

| ID | Caller | Operation / pre-state | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLCORE-SETTLE-LIQUIDATE-P01 | BL_LIQUIDATION_POLICY_ROLE holder | Later borrower position absent | BurnerLoansCore_NoDebt() | Earlier defaults and all receipt/payout state roll back | Covered: [test][test_givenLaterBorrowerMissing_whenLiquidated_reverts] |
| BLCORE-SETTLE-LIQUIDATE-P02 | BL_LIQUIDATION_POLICY_ROLE holder | Ordinary keeper; positive eligible reward | Liquidation succeeds | Debt defaults, actual output split; Liquidated per borrower then LiquidationBatchSettled | Covered: [test][test_givenOrdinaryKeeper_whenLiquidated], [invariant_canonicalDebtAndCustodyMatchIndependentModel][invariant_canonicalDebtAndCustodyMatchIndependentModel] |
| BLCORE-SETTLE-LIQUIDATE-P03 | BL_LIQUIDATION_POLICY_ROLE holder | Protocol-role keeper | Reward=0 | All actual proceeds Treasury-bound | Covered: [test][test_givenProtocolKeeper_whenLiquidated] |

## Transfers and dependency failures

Fixed for this table: Accounting / events: Only failed bucket stays backed/pending.

| ID | Caller | Transfer / dependency condition | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLCORE-SETTLE-LIQUIDATE-D03 | BL_LIQUIDATION_POLICY_ROLE holder | Final keeper or Treasury transfer fails in its own explicit test | Liquidation succeeds | Covered: [test][test_givenKeeperTransferFailure_whenLiquidated], [test][test_givenTreasuryTransferFailure_whenLiquidated] |

## Shared assertions

Assert actual custody and module aggregates; seed every numeric input at zero, one and its type maximum, with separate success/rejection partitions determined by the dependency. Use exact FLOAN/DepositManager errors from their source. Every token callback attempts a fully authorized nested Core route: caught guard failure allows exactly one settlement; propagated failure restores the complete pre-call graph. Dependency events have their actual emitting contracts. There is no Core callback into the action.

- [ ] Review these expectations.
- [x] Implement named Foundry tests and boundary seed drivers.
- [x] Map each row to implemented tests.

## Transfer callbacks and reentrancy

Arm callbacks only after setup. Fund and authorize each nested route so it passes its public caller/input checks and reaches the named guard; a role or allowance failure is not reentrancy proof. Use one representative token-transfer callback, with nonzero pre-existing accounting and an unrelated entity. Read-only callbacks may observe intermediate state and must not be treated as final-accounting assertions. Keep caught and propagated outcomes as separate named tests.

| ID | Outer caller | Callback point | Authorized nested route / handling | Execution | Accounting / rollback | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLCORE-SETTLE-LIQUIDATE-C01 | Selected same-Kernel active action with the matching settlement role | DM underlying/share redemption to Custody before creditLiquidation | Public action with a valid borrower/operator grant reaching Core settlement; separately an ADMIN-authorized guarded Core mutation; separately authorized Custody recovery reaching Core.requireNotReentrant; callback catches nested rejection | Nested call rejects ReentrancyGuardReentrantCall(); outer operation succeeds | Selected positions default once; exact output backs all new keeper/Treasury reserves; Inventory principal reduced once | Covered: [test][test_givenSettlementCallback_whenCaught], [test][test_givenAdminMutationCallback_whenCaught], [test][test_givenPayoutRecoveryCallback_whenCaught] |
| BLCORE-SETTLE-LIQUIDATE-C02 | Selected same-Kernel active action with the matching settlement role | DM underlying/share redemption to Custody before creditLiquidation | Public action with a valid borrower/operator grant reaching Core settlement; separately an ADMIN-authorized guarded Core mutation; separately authorized Custody recovery reaching Core.requireNotReentrant; callback propagates nested rejection | Exact propagated token/dependency error rejects outer operation | Full pre-call rollback of affected positions, debt, claims, token/receipt balances, allowances, reserves, indexes, approvals and committed logs, including earlier subcalls | Covered: [test][test_givenSettlementCallback_whenPropagated], [test][test_givenAdminMutationCallback_whenPropagated], [test][test_givenPayoutRecoveryCallback_whenPropagated] |
| BLCORE-SETTLE-LIQUIDATE-C03 | Selected same-Kernel active action with the matching settlement role | Optional Custody→keeper and Custody→Treasury payouts; trigger each independently | Custody retry/recovery reaching Custody local guard; callback catches nested rejection | Nested call rejects ReentrancyGuardReentrantCall(); payout succeeds | Default and Inventory reconciliation commit once; isolate independent keeper and Treasury payout buckets; delivery clears only its bucket once | Covered: [test][test_givenOptionalKeeperCallback_whenCaught], [test][test_givenOptionalTreasuryCallback_whenCaught] |
| BLCORE-SETTLE-LIQUIDATE-C04 | Selected same-Kernel active action with the matching settlement role | Optional Custody→keeper and Custody→Treasury payouts; trigger each independently | Custody retry/recovery reaching Custody local guard; callback propagates nested rejection | Nested guard error propagates through token; optional payout defers | Default and Inventory reconciliation commit once; isolate independent keeper and Treasury payout buckets; exact unpaid amount stays backed and indexed; later callback-free retry pays once | Covered: [test][test_givenOptionalKeeperCallback_whenPropagated], [test][test_givenOptionalTreasuryCallback_whenPropagated] |

## Reward pricing owned by Risk

Core receives no price snapshot. It passes the canonical market, defaulted principal,
redeemed collateral, actual output and its own protocol-keeper classification to Risk.
Risk reads cached/live prices for a positive ordinary reward after redemption; protocol rewards
return zero before pricing. Existing Core admission and custody/accounting checks remain required.

P03 covers HEART_ROLE only, BURNER_LOANS_LIQUIDATOR_ROLE only and their overlap, exact arguments
forwarded to real Risk, zero reward and no PRICE/backing reads. Ordinary reward pricing failures
may occur after default/redemption subcalls and must roll the whole settlement back.

| ID | Caller | Keeper | Risk active | Risk enabled | Reward dependency | Execution / effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- |
| BLCORE-SETTLE-LIQUIDATE-D06 | BL_LIQUIDATION_POLICY_ROLE holder | Protocol | false | Fuzz false/true | Otherwise ready | BurnerLoans_PolicyNotActive(Risk); full rollback despite the zero reward | Covered: [test][test_givenProtocolKeeper_givenRiskInactive_whenLiquidated_reverts] |
| BLCORE-SETTLE-LIQUIDATE-D07 | BL_LIQUIDATION_POLICY_ROLE holder | Protocol | true | false | Otherwise ready | NotEnabled(); full rollback despite the zero reward | Covered: [test][test_givenProtocolKeeper_givenRiskDisabled_whenLiquidated_reverts] |
| BLCORE-SETTLE-LIQUIDATE-D08 | BL_LIQUIDATION_POLICY_ROLE holder | Ordinary | true | true | PRICE read reverts with the exact injected error | Same error; restore all positions, defaults, custody and payout accounting | Covered: [test][test_givenOrdinaryKeeper_givenRewardPriceFailure_whenLiquidated_reverts] |

[test_givenAdminMutationCallback_whenCaught]: settleLiquidation.t.sol#L570
[test_givenAdminMutationCallback_whenPropagated]: settleLiquidation.t.sol#L600
[test_givenAdmittedAction_whenLocalPauseAndCoreBindingDiffer]: settleLiquidation.t.sol#L142
[test_givenCallerInactive_whenSettled]: settleLiquidation.t.sol#L129
[test_givenCoreDisabled_whenSettled_reverts]: settleLiquidation.t.sol#L103
[test_givenCoreInactive_whenSettled_reverts]: settleLiquidation.t.sol#L114
[test_givenDecreasingBalance_whenLiquidated_reverts]: settleLiquidation.t.sol#L844
[test_givenExcessReceipt_whenLiquidated_reverts]: settleLiquidation.t.sol#L867
[test_givenExcessiveReward_whenLiquidated_reverts]: settleLiquidation.t.sol#L241
[test_givenInconsistentAggregate_whenLiquidated_reverts]: settleLiquidation.t.sol#L889
[test_givenKeeperTransferFailure_whenLiquidated]: settleLiquidation.t.sol#L449
[test_givenLaterBorrowerMissing_whenLiquidated_reverts]: settleLiquidation.t.sol#L160
[test_givenLaterBorrowerWithoutDebt_whenLiquidated_reverts]: settleLiquidation.t.sol#L174
[test_givenOnlySiblingRole_whenSettled_reverts]: settleLiquidation.t.sol#L77
[test_givenOptionalKeeperCallback_whenCaught]: settleLiquidation.t.sol#L688
[test_givenOptionalKeeperCallback_whenPropagated]: settleLiquidation.t.sol#L724
[test_givenOptionalTreasuryCallback_whenCaught]: settleLiquidation.t.sol#L766
[test_givenOptionalTreasuryCallback_whenPropagated]: settleLiquidation.t.sol#L802
[test_givenOrdinaryKeeper_whenLiquidated]: settleLiquidation.t.sol#L283
[test_givenPayoutCreditRejected_whenLiquidated_reverts]: settleLiquidation.t.sol#L261
[test_givenPayoutRecoveryCallback_whenCaught]: settleLiquidation.t.sol#L629
[test_givenPayoutRecoveryCallback_whenPropagated]: settleLiquidation.t.sol#L659
[test_givenProtocolKeeper_whenLiquidated]: settleLiquidation.t.sol#L354
[test_givenRoleHoldingEOA_whenSettled]: settleLiquidation.t.sol#L135
[test_givenSettlementCallback_whenCaught]: settleLiquidation.t.sol#L501
[test_givenSettlementCallback_whenPropagated]: settleLiquidation.t.sol#L536
[test_givenShortPayoutReceipt_whenLiquidated_reverts]: settleLiquidation.t.sol#L220
[test_givenTreasuryTransferFailure_whenLiquidated]: settleLiquidation.t.sol#L475
[test_givenUnexpectedOutputToken_whenLiquidated_reverts]: settleLiquidation.t.sol#L200
[test_givenWrongKernelCaller_whenSettled]: settleLiquidation.t.sol#L88
[test_whenCallerLacksSettlementRole_reverts]: settleLiquidation.t.sol#L65
[invariant_canonicalDebtAndCustodyMatchIndependentModel]: settleLiquidation.t.sol#L930
[test_givenProtocolKeeper_givenRiskInactive_whenLiquidated_reverts]: settleLiquidation.t.sol#L391
[test_givenProtocolKeeper_givenRiskDisabled_whenLiquidated_reverts]: settleLiquidation.t.sol#L415
[test_givenOrdinaryKeeper_givenRewardPriceFailure_whenLiquidated_reverts]: settleLiquidation.t.sol#L429
