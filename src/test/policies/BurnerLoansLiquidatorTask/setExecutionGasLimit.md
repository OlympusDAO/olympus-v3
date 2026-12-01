<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLiquidatorTask.setExecutionGasLimit coverage plan

Source: [setExecutionGasLimit](../../../policies/burnerloans/BurnerLoansLiquidatorTask.sol#L210). Coverage is recorded in the Test column; legacy references alone do not prove the rewritten API.

## Domains and notation

Scenario scope: `BLLIQTASK-EXECUTION-GAS` identifies this contract/function.

Fuzz permitted role caller: independently fuzz a nonzero caller holding ADMIN_ROLE, BURNER_LOANS_ADMIN_ROLE without ADMIN_ROLE, or both. Guarantee both exclusive classes and overlap seeds, independently of inputs, lifecycle and dependency failures. Unauthorized fuzzing excludes every holder of either role. These roles have equivalent behavior in the rows using this family.

Own-policy admission: require Kernel-active BurnerLoansLiquidatorTask; own inactivity uses `BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask)` before body/input/idempotent work. Preserve earlier local-state and authorization guards. Successful body scenarios assume Local active=true, except explicit admission failures.

ADMIN or BL admin, local enablement is independent; own policy activity is enforced before role/input validation;uint32 budget. Nonzero accepted without practical minimum.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Authorization

Fixed for this table: Accounting / events: Unchanged.

| ID | Caller | Inputs / competing fault | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-EXECUTION-GAS-A01 | Fuzz caller with neither ADMIN_ROLE nor BURNER_LOANS_ADMIN_ROLE; exclude all holders of either | Any budget | NotAuthorised | Covered: [test][test_whenCallerHasNeitherRole_whenGasLimitSet_reverts] |
| BLLIQTASK-EXECUTION-GAS-A02 | Fuzz ADMIN_ROLE holder without BURNER_LOANS_ADMIN_ROLE | Valid changed inputs; enabled/disabled; type maxima seeded | Success; exact getter/event | Covered: [test][test_givenPermittedCaller_whenGasLimitSet], [test][test_whenRoleAndNumericBoundariesSeeded] |
| BLLIQTASK-EXECUTION-GAS-A03 | Fuzz BURNER_LOANS_ADMIN_ROLE holder without ADMIN_ROLE | Valid changed inputs; enabled/disabled; type maxima seeded | Success; exact getter/event | Covered: [test][test_givenPermittedCaller_whenGasLimitSet], [test][test_whenRoleAndNumericBoundariesSeeded] |
| BLLIQTASK-EXECUTION-GAS-A04 | Fuzz holder of both ADMIN_ROLE and BURNER_LOANS_ADMIN_ROLE | Valid changed inputs; enabled/disabled; type maxima seeded | Success; exact getter/event | Covered: [test][test_givenPermittedCaller_whenGasLimitSet], [test][test_whenRoleAndNumericBoundariesSeeded] |

## Scanning and progress

| ID | Caller | Cursor / gas / registry condition | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASK-EXECUTION-GAS-P01 | Fuzz permitted role caller | gas=0 | InvalidExecutionGasLimit | Unchanged | Covered: [test][test_whenGasLimitZero_reverts] |
| BLLIQTASK-EXECUTION-GAS-P02 | Fuzz permitted role caller | gas1..MAX32; changed value; seed1,MAX32 | Store exact budget; emit once | No immediate task work; too-small gas tested through execute | Covered: [test][test_givenPermittedCaller_whenGasLimitSet], [test][test_whenRoleAndNumericBoundariesSeeded] |

Co-located API assertions: `executionGasLimit`. These must be asserted independently of the action return value.

## Own policy activity

Previously activated then Kernel-deactivated, retaining ROLES and valid caller authority; all direct operational dependencies/bindings remain ready. Inputs are valid. Restore Kernel membership then retry with a fresh valid input and assert the corresponding successful body effects; reactivation does not change positions or authorization. Use an unchanged-value seed too when the setter supports idempotence.

| ID | Caller | Local active | Local enabled | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-EXECUTION-GAS-P03 | Fuzz ADMIN_ROLE or BURNER_LOANS_ADMIN_ROLE holder | false | Fuzz false/true independently | BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask) | Unchanged; no body/token/module calls or committed logs | Covered: [test][test_givenInactiveTask_whenGasLimitSet_reverts] |

## Test organization

[setExecutionGasLimit.t.sol](./setExecutionGasLimit.t.sol) uses the shared Kernel/ROLES fixture with controlled dependency responses.

## Same configuration value

| ID | Caller | Proposed value | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASK-EXECUTION-GAS-P04 | Fuzz ADMIN-only, BL-admin-only and overlap; seed each | Exact current budget over1..MAX32; seed1,MAX32; enabled/disabled/re-enabled | No-op after activity/authorization | No event or setter write; other state unchanged | Covered: [test][test_whenGasLimitUnchanged_thenNoEvent]; [test][test_whenUnchangedBudgetBoundariesAndRolesSeeded] |

## Recovery and precedence

Gas is uint32; zero rejects and every nonzero value is accepted without promising a successful task execution. Failed operational dependencies do not gate this setter.

| ID | Caller | Condition / domain | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-EXECUTION-GAS-P05 | Fuzz permitted role family | Task re-enabled; budget1..MAX32; broken operational services | Exact changed getter/event without downstream reads; no work/cursor changes | Covered: [test_givenReEnabledAndBrokenServices_whenPermittedCallerSetsBudget][test_givenReEnabledAndBrokenServices_whenPermittedCallerSetsBudget] |
| BLLIQTASK-EXECUTION-GAS-L01 | Fuzz unauthorized caller | Task Kernel-inactive; zero/unchanged budget and failed ROLES | PolicyNotActive(Task) before authorization/input/no-op | Covered: [test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsBudget_reverts][test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsBudget_reverts] |

[test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsBudget_reverts]: ./setExecutionGasLimit.t.sol#L168
[test_givenInactiveTask_whenGasLimitSet_reverts]: ./setExecutionGasLimit.t.sol#L110
[test_givenPermittedCaller_whenGasLimitSet]: ./setExecutionGasLimit.t.sol#L19
[test_givenReEnabledAndBrokenServices_whenPermittedCallerSetsBudget]: ./setExecutionGasLimit.t.sol#L144
[test_whenCallerHasNeitherRole_whenGasLimitSet_reverts]: ./setExecutionGasLimit.t.sol#L50
[test_whenGasLimitUnchanged_thenNoEvent]: ./setExecutionGasLimit.t.sol#L82
[test_whenGasLimitZero_reverts]: ./setExecutionGasLimit.t.sol#L65
[test_whenRoleAndNumericBoundariesSeeded]: ./setExecutionGasLimit.t.sol#L39
[test_whenUnchangedBudgetBoundariesAndRolesSeeded]: ./setExecutionGasLimit.t.sol#L95
