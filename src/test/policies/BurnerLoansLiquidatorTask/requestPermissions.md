<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLiquidatorTask.requestPermissions coverage plan

Source: [requestPermissions](../../../policies/burnerloans/BurnerLoansLiquidatorTask.sol#L136). Coverage is recorded in the Test column; legacy references alone do not prove the rewritten API.

## Domains and notation

Scenario scope: `BLLIQTASK-PERMISSIONS` identifies this contract/function.

Permissionless pure, no lifecycle or dependency admission. Exact ordered result: empty list.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Successful execution

Fixed for this table: Accounting / events: No extras, duplicates or mutation.

| ID | Caller | Operation / pre-state | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-PERMISSIONS-P01 | Fuzz all callers | Before/after activation,disable,migration | Return an empty Permissions array, length zero; no module selectors requested | Covered: [test_whenPermissionsReadFromAnyLifecycle][test_whenPermissionsReadFromAnyLifecycle] |

## Shared assertions

No pricing/custody/configuration permissions added to public actions.

[test_whenPermissionsReadFromAnyLifecycle]: ./requestPermissions.t.sol#L10
