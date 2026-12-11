<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLiquidatorTask.removeAsset coverage plan

Source: [removeAsset](../../../policies/burnerloans/BurnerLoansLiquidatorTask.sol#L175). Coverage is recorded in the Test column; legacy references alone do not prove the rewritten API.

## Domains and notation

Scenario scope: `BLLIQTASK-REMOVE-ASSET` identifies this contract/function.

Own-policy admission: require Kernel-active BurnerLoansLiquidatorTask; own inactivity uses `BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask)` before body/input/idempotent work. Preserve earlier local-state and authorization guards. Successful body scenarios assume Local active=true, except explicit admission failures.

ADMIN-only; local enablement is independent; own policy activity is enforced before role/input validation. EnumerableSet uses swap-and-pop; nextAssetIndex and per-asset expiry and unhealthy cursors are separate.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Authorization

Fixed for this table: Accounting / events: Unchanged.

| ID | Caller | Inputs / competing fault | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-REMOVE-ASSET-A01 | Fuzz caller excluding every ADMIN holder, including BL-admin-only, HEART-only and zero | Any asset; own policy active | ROLES_RequireRole(ADMIN_ROLE) before membership validation | Covered: [test_whenUnauthorizedCallerClassesSeeded_reverts][test_whenUnauthorizedCallerClassesSeeded_reverts]; [test_whenUnauthorizedCallerRemovesAnyAsset_reverts][test_whenUnauthorizedCallerRemovesAnyAsset_reverts] |

## Invalid inputs

Fixed for this table: Accounting / events: Unchanged.

| ID | Caller | Invalid parameter | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-REMOVE-ASSET-I01 | ADMIN_ROLE holder | Asset absent, including0 | AssetNotManaged(asset) | Covered: [test_whenAbsentAssetRemoved_reverts][test_whenAbsentAssetRemoved_reverts]; [test_whenZeroAssetRemoved_reverts][test_whenZeroAssetRemoved_reverts] |

## Successful execution

Fixed for this table: Accounting / events: AssetRemoved; unrelated cursor remains.

| ID | Caller | Operation / pre-state | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-REMOVE-ASSET-P01 | Fuzz ADMIN holder | Remove sole managed asset with nonzero borrower cursor; enabled/disabled/re-enabled seeds | Empty set, nextAssetIndex0, selected cursor deleted; exact AssetRemoved(asset); principal/collateral unchanged | Covered: [test_whenRemovalLifecycleStatesSeeded][test_whenRemovalLifecycleStatesSeeded]; [test_whenSoleAssetRemovedInAnyLocalState][test_whenSoleAssetRemovedInAnyLocalState] |

Co-located API assertions: `isAssetManaged`, `getAssets`, `expiredAssetCursor`, `unhealthyAssetCursor`, `nextAssetIndex`. These must be asserted independently of the action return value.

## Own policy activity

Previously activated then Kernel-deactivated, retaining ROLES and valid caller authority; all direct operational dependencies/bindings remain ready. Inputs are valid. Restore Kernel membership then retry with a fresh valid input and assert the corresponding successful body effects; reactivation does not change positions or authorization. Use an unchanged-value seed too when the setter supports idempotence.

| ID | Caller | Local active | Local enabled | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-REMOVE-ASSET-P02 | Fuzz ADMIN_ROLE holder | false, then reactivate | Fuzz false/true independently | BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask) before role or operational reads; the same removal succeeds after reactivation | Rejection preserves the registry and emits no logs; retry removes the asset and cursors without changing local enablement | Covered: [test_givenInactiveTask_whenAdminRemovesAsset_reverts][test_givenInactiveTask_whenAdminRemovesAsset_reverts] |

## Test organization

[removeAsset.t.sol](./removeAsset.t.sol) uses the shared Kernel/ROLES fixture with controlled dependency responses.

## Swap-and-pop and iterator branches

Local active=true, initialized ROLES. Seed first/middle/last removal in a three-asset set; verify getAssets() order, membership, exact event and all unaffected cursors independently. This function makes no Lens/Liquidate/Core readiness or pricing calls.

| ID | Caller | Condition / domain | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-REMOVE-ASSET-P03 | Fuzz ADMIN holder | Assets remain; saved nextAssetIndex < new count | Remove via swap-and-pop, retain next index, delete only removed asset cursor | Covered: [test_givenNextIndexStillInRange_whenAssetRemoved_thenIndexAndOtherCursorsSurvive][test_givenNextIndexStillInRange_whenAssetRemoved_thenIndexAndOtherCursorsSurvive]; [first, middle and last seeds][test_whenEachRemovalPositionSeeded_thenNextIndexAndOtherCursorsSurvive] |
| BLLIQTASK-REMOVE-ASSET-P04 | Fuzz ADMIN holder | Assets remain; saved nextAssetIndex >= new count | Store oldNext % newCount; include boundary oldNext=newCount and removal of pending asset | Covered: [test_givenNextIndexFallsOutOfRange_whenAssetRemoved_thenWraps][test_givenNextIndexFallsOutOfRange_whenAssetRemoved_thenWraps] |
| BLLIQTASK-REMOVE-ASSET-P05 | Fuzz ADMIN holder | Enabled/disabled/re-enabled states; dependency calls all configured to fail | Removal still succeeds with exact set/cursor/event changes; no dependency calls | Covered: [test_whenRemovalLifecycleStatesSeeded][test_whenRemovalLifecycleStatesSeeded]; [test_whenSoleAssetRemovedInAnyLocalState][test_whenSoleAssetRemovedInAnyLocalState] |
| BLLIQTASK-REMOVE-ASSET-P06 | Fuzz ADMIN holder | Remove then attempt removal again | First succeeds; second AssetNotManaged(asset), with no further changes/logs | Covered: [test_whenAssetRemovedTwice_thenSecondCallReverts][test_whenAssetRemovedTwice_thenSecondCallReverts] |
| BLLIQTASK-REMOVE-ASSET-P07 | ADMIN | Independent expiry2/unhealthy8 in the managed asset | Removing the asset clears both offsets | Covered: [test][test_givenUnequalCursors_whenAssetRemoved_thenBothCursorsAreCleared] |

[test_givenInactiveTask_whenAdminRemovesAsset_reverts]: ./removeAsset.t.sol#L73
[test_givenNextIndexFallsOutOfRange_whenAssetRemoved_thenWraps]: ./removeAsset.t.sol#L159
[test_givenNextIndexStillInRange_whenAssetRemoved_thenIndexAndOtherCursorsSurvive]: ./removeAsset.t.sol#L100
[test_givenUnequalCursors_whenAssetRemoved_thenBothCursorsAreCleared]: ./removeAsset.t.sol#L266
[test_whenAbsentAssetRemoved_reverts]: ./removeAsset.t.sol#L18
[test_whenAssetRemovedTwice_thenSecondCallReverts]: ./removeAsset.t.sol#L176
[test_whenEachRemovalPositionSeeded_thenNextIndexAndOtherCursorsSurvive]: ./removeAsset.t.sol#L112
[test_whenRemovalLifecycleStatesSeeded]: ./removeAsset.t.sol#L57
[test_whenSoleAssetRemovedInAnyLocalState]: ./removeAsset.t.sol#L49
[test_whenUnauthorizedCallerClassesSeeded_reverts]: ./removeAsset.t.sol#L41
[test_whenUnauthorizedCallerRemovesAnyAsset_reverts]: ./removeAsset.t.sol#L28
[test_whenZeroAssetRemoved_reverts]: ./removeAsset.t.sol#L23
