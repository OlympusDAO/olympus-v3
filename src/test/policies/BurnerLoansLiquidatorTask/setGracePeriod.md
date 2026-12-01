<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLiquidatorTask.setGracePeriod coverage plan

Source: [setGracePeriod](../../../policies/burnerloans/BurnerLoansLiquidatorTask.sol#L600), which applies own activity before the [inherited setter](../../../bases/ReEnablerGracePeriod.sol#L74). Coverage is recorded in the Test column; legacy references alone do not prove the rewritten API.

## Domains and notation

Scenario scope `BLLIQTASKGR`: BurnerLoansLiquidatorTask.setGracePeriod.

Inherited behavior is intentional: setting the same valid nonzero grace period succeeds and emits GracePeriodSet once. It is not an ordinary configuration no-op. Preserve the underlying ReEnablerGracePeriod implementation; neither equality rejection nor event suppression is required.

Own-policy admission: require Kernel-active BurnerLoansLiquidatorTask; own inactivity uses `BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask)` before body/input/idempotent work. Apply existing reentrancy guards, own Kernel activity, required local enablement, then caller authorization. Successful body scenarios assume Local active=true, except explicit admission failures.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Scenario setup

Core and Liquidate lifecycle, metadata and operational services are not read by this numeric setter; LiquidatorTask own activity is required. ROLES initialized. No caller label below stands for an unspecified permitted set. Unauthorized fuzzing excludes all holders of the named roles. `deadline=lastTransitionAt+gracePeriod`.

## Authorization

Fixed for this table: Core active: true; Core enabled: true; Local enabled: true.

| ID | Caller | Inputs / competing fault | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASKGR-A01 | Fuzz caller excluding all ADMIN_ROLE holders | period=1 | `ROLES_RequireRole(ADMIN_ROLE)` | Unchanged | Covered: [test_whenCallerLacksAdmin_reverts][test_whenCallerLacksAdmin_reverts] |
| BLLIQTASKGR-A02 | Fuzz caller excluding all ADMIN_ROLE holders | period=0 | `ROLES_RequireRole(ADMIN_ROLE)` | Unchanged; authorization before numeric input | Covered: [test_whenCallerLacksAdmin_reverts][test_whenCallerLacksAdmin_reverts] |

## Lifecycle

| ID | Caller | Local active | Local enabled | Core active | Core enabled | Lifecycle state / history | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASKGR-L01 | Fuzz all callers | true | false | true | true | period=1 | `NotEnabled()` | Unchanged; before caller/input | Covered: [test_givenLocallyDisabled_whenGraceSet_reverts][test_givenLocallyDisabled_whenGraceSet_reverts] |
| BLLIQTASKGR-L02 | Fuzz all callers | false | false | true | true | period=1 | `BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask)` | Unchanged; before caller/input | Covered: [test_givenInactiveAndDisabled_whenAnyCallerSetsGrace_reverts][test_givenInactiveAndDisabled_whenAnyCallerSetsGrace_reverts] |
| BLLIQTASKGR-L03 | Fuzz all callers | true | false | true | true | period=0 | `NotEnabled()` | Unchanged; before caller/input | Covered: [test_givenLocallyDisabled_whenGraceSet_reverts][test_givenLocallyDisabled_whenGraceSet_reverts] |
| BLLIQTASKGR-L04 | Fuzz all callers | false | false | true | true | period=0 | `BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask)` | Unchanged; before caller/input | Covered: [test_givenInactiveAndDisabled_whenAnyCallerSetsGrace_reverts][test_givenInactiveAndDisabled_whenAnyCallerSetsGrace_reverts] |
| BLLIQTASKGR-L05 | ADMIN_ROLE holder | true | true | true | true | other dependencies ready; period=1 | `Success` | gracePeriod=input; GracePeriodSet(input); transition timestamp unchanged | Covered: [test_givenAnyCoreLifecycle_whenAdminSetsGrace][test_givenAnyCoreLifecycle_whenAdminSetsGrace]; [test_whenCoreLifecycleCombinationsSeeded][test_whenCoreLifecycleCombinationsSeeded] |
| BLLIQTASKGR-L06 | ADMIN_ROLE holder | false | true | true | true | other dependencies ready; period=1 | BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask) | Unchanged; no input validation, module/token calls, setter events or committed logs | Covered: [test_givenInactiveAndEnabled_whenAdminSetsGrace_reverts][test_givenInactiveAndEnabled_whenAdminSetsGrace_reverts]; [test_whenCoreLifecycleCombinationsSeeded][test_whenCoreLifecycleCombinationsSeeded] |
| BLLIQTASKGR-L07 | ADMIN_ROLE holder | true | true | true | false | other dependencies ready; period=1 | `Success` | gracePeriod=input; GracePeriodSet(input); transition timestamp unchanged | Covered: [test_givenAnyCoreLifecycle_whenAdminSetsGrace][test_givenAnyCoreLifecycle_whenAdminSetsGrace]; [test_whenCoreLifecycleCombinationsSeeded][test_whenCoreLifecycleCombinationsSeeded] |
| BLLIQTASKGR-L08 | ADMIN_ROLE holder | false | true | true | false | other dependencies ready; period=1 | BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask) | Unchanged; no input validation, module/token calls, setter events or committed logs | Covered: [test_givenInactiveAndEnabled_whenAdminSetsGrace_reverts][test_givenInactiveAndEnabled_whenAdminSetsGrace_reverts]; [test_whenCoreLifecycleCombinationsSeeded][test_whenCoreLifecycleCombinationsSeeded] |
| BLLIQTASKGR-L09 | ADMIN_ROLE holder | true | true | false | true | other dependencies ready; period=1 | `Success` | gracePeriod=input; GracePeriodSet(input); transition timestamp unchanged | Covered: [test_givenAnyCoreLifecycle_whenAdminSetsGrace][test_givenAnyCoreLifecycle_whenAdminSetsGrace]; [test_whenCoreLifecycleCombinationsSeeded][test_whenCoreLifecycleCombinationsSeeded] |
| BLLIQTASKGR-L10 | ADMIN_ROLE holder | false | true | false | true | other dependencies ready; period=1 | BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask) | Unchanged; no input validation, module/token calls, setter events or committed logs | Covered: [test_givenInactiveAndEnabled_whenAdminSetsGrace_reverts][test_givenInactiveAndEnabled_whenAdminSetsGrace_reverts]; [test_whenCoreLifecycleCombinationsSeeded][test_whenCoreLifecycleCombinationsSeeded] |
| BLLIQTASKGR-L11 | ADMIN_ROLE holder | true | true | false | false | other dependencies ready; period=1 | `Success` | gracePeriod=input; GracePeriodSet(input); transition timestamp unchanged | Covered: [test_givenAnyCoreLifecycle_whenAdminSetsGrace][test_givenAnyCoreLifecycle_whenAdminSetsGrace]; [test_whenCoreLifecycleCombinationsSeeded][test_whenCoreLifecycleCombinationsSeeded] |
| BLLIQTASKGR-L12 | ADMIN_ROLE holder | false | true | false | false | other dependencies ready; period=1 | BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask) | Unchanged; no input validation, module/token calls, setter events or committed logs | Covered: [test_givenInactiveAndEnabled_whenAdminSetsGrace_reverts][test_givenInactiveAndEnabled_whenAdminSetsGrace_reverts]; [test_whenCoreLifecycleCombinationsSeeded][test_whenCoreLifecycleCombinationsSeeded] |

## Numeric boundaries and arithmetic

The input is a uint32 duration, not an absolute expiry. Every nonzero representable duration is currently accepted, including MAX32; values above MAX32 cannot be supplied through the typed API. `_setGracePeriod` does not add it to a timestamp. `lastTransitionAt` is replaced by a later disable, so rejecting a duration against the current transition cannot prevent that future addition from overflowing. The reEnable plan requires SafeCastOverflowedUintDowncast(48,D) if the future deadline D=uint256(L)+uint256(G) cannot fit in uint48 (implemented in the concrete Burner Loans override; shared base unchanged), with no lifecycle transition or committed logs.

Fixed for this table: Core active: true; Core enabled: true; Local enabled: true.

| ID | Caller | Numeric input / arithmetic condition | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASKGR-N01 | ADMIN_ROLE holder | period fuzz 1..MAX32; seed 1, currentPeriod, MAX32 | `Success` | gracePeriod=input; GracePeriodSet(input); lastTransitionAt unchanged | Covered: [test_givenBrokenOperationalServices_whenAdminSetsGrace][test_givenBrokenOperationalServices_whenAdminSetsGrace]; [test_whenGraceBoundariesSeeded][test_whenGraceBoundariesSeeded] |
| BLLIQTASKGR-I01 | ADMIN_ROLE holder | period=0 | `GracePeriod_ZeroPeriod()` | Unchanged | Covered: [test_whenAdminSetsZeroGrace_reverts][test_whenAdminSetsZeroGrace_reverts] |

## Shared assertions

Construct only reachable dependency drift: deactivation/local disable/migration after successful binding. Restoration then retry proves recovery, not only initial failure. Getter assertions include exact enabled/timestamp/grace values. Core callback guard enforcement is specific to Core; do not add cross-contract sessions.

Co-located API assertions: `isEnabled`, `lastTransitionAt`, `gracePeriod`. These must be asserted independently of the action return value.

## Test organization

[setGracePeriod.t.sol](./setGracePeriod.t.sol) uses the shared Kernel/ROLES fixture with controlled dependency responses.

## Same grace period

| ID | Caller | Proposed value | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASKGR-P01 | Fuzz ADMIN_ROLE holder | period equals stored gracePeriod; fuzz 1..MAX32; seed 1,MAX32 | Success | GracePeriodSet(period) once; stored period unchanged; isEnabled and lastTransitionAt unchanged; positions/obligations/balances unchanged | Covered: [test_whenCurrentGraceBoundaryValuesSetAgain][test_whenCurrentGraceBoundaryValuesSetAgain]; [test_whenCurrentGraceSetAgain_thenOneEventEmitted][test_whenCurrentGraceSetAgain_thenOneEventEmitted] |

## Service independence and local recovery

Own Kernel activity precedes inherited enabled-state, ADMIN authorization and numeric validation. The same nonzero value emits once; no equality shortcut is required.

| ID | Caller | Condition / domain | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASKGR-P02 | Fuzz ADMIN holder | Task active/enabled; Core/Liquidate/Lens services and metadata getters configured to fail | Set period1..MAX32 and emit once without those reads; preserve lastTransitionAt and accounting | Covered: [test_givenBrokenOperationalServices_whenAdminSetsGrace][test_givenBrokenOperationalServices_whenAdminSetsGrace] |
| BLLIQTASKGR-P03 | Fuzz ADMIN holder | Task re-enabled or Kernel-reactivated; enabled=true; valid changed period | Exact getter/event; other settings, cursors and positions unchanged | Covered: [test_givenRecoveredTask_whenAdminSetsGrace][test_givenRecoveredTask_whenAdminSetsGrace] |
| BLLIQTASKGR-L13 | Fuzz caller excluding ADMIN | Kernel-inactive and locally disabled; period0; cached ROLES broken | PolicyNotActive(Task), before local state/authorization/input | Covered: [test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsZero_reverts][test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsZero_reverts] |

[test_givenAnyCoreLifecycle_whenAdminSetsGrace]: ./setGracePeriod.t.sol#L109
[test_givenBrokenOperationalServices_whenAdminSetsGrace]: ./setGracePeriod.t.sol#L135
[test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsZero_reverts]: ./setGracePeriod.t.sol#L183
[test_givenInactiveAndDisabled_whenAnyCallerSetsGrace_reverts]: ./setGracePeriod.t.sol#L90
[test_givenInactiveAndEnabled_whenAdminSetsGrace_reverts]: ./setGracePeriod.t.sol#L99
[test_givenLocallyDisabled_whenGraceSet_reverts]: ./setGracePeriod.t.sol#L81
[test_givenRecoveredTask_whenAdminSetsGrace]: ./setGracePeriod.t.sol#L169
[test_whenAdminSetsZeroGrace_reverts]: ./setGracePeriod.t.sol#L126
[test_whenCallerLacksAdmin_reverts]: ./setGracePeriod.t.sol#L70
[test_whenCoreLifecycleCombinationsSeeded]: ./setGracePeriod.t.sol#L118
[test_whenCurrentGraceBoundaryValuesSetAgain]: ./setGracePeriod.t.sol#L163
[test_whenCurrentGraceSetAgain_thenOneEventEmitted]: ./setGracePeriod.t.sol#L153
[test_whenGraceBoundariesSeeded]: ./setGracePeriod.t.sol#L146
