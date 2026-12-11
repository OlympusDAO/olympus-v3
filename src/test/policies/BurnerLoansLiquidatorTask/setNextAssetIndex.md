<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLiquidatorTask.setNextAssetIndex coverage plan

Source: [setNextAssetIndex](../../../policies/burnerloans/BurnerLoansLiquidatorTask.sol#L223).

Scenario scope: `BLLIQTASK-ASSET-INDEX`. Recovery controls follow the existing scan/gas configuration authority: ADMIN_ROLE alone, BURNER_LOANS_ADMIN_ROLE alone, or both. Exclude every holder of either role from unauthorized fuzzing. Require own Kernel activity before authorization/input validation, including for unchanged values. Enabled, disabled and re-enabled states permit recovery.

The index addresses the Task's managed-asset set, in `getAssets()` order. Zero is always a valid reset, including an empty set. Nonzero indices must be less than the current managed count. No downstream calls are needed. Same values produce no writes/events. Borrower cursors, registry, scan/gas settings, lifecycle, positions and balances remain unchanged. This follows RevenueDistributorTask's cursor selection and reset behavior, using the LiquidatorTask's existing admission order.

| ID | Caller | Local active | Local enabled/history | Input | Expected result and effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-ASSET-INDEX-A01 | Fuzz caller with neither ADMIN_ROLE nor BURNER_LOANS_ADMIN_ROLE | true | Enabled | Fuzz index0..MAX256 | NotAuthorised before range validation; unchanged | Covered: [test][test_whenCallerHasNeitherRole_reverts] |
| BLLIQTASK-ASSET-INDEX-P01 | Fuzz ADMIN-only, BL-admin-only and overlap; seed each | true | Enabled, disabled or re-enabled; seed each | Two assets; changed index0 or1 | Exact getter and NextAssetIndexSet(index); other state unchanged | Covered: [enabled][test_givenEnabled_whenPermittedCallerChangesAssetIndex], [enabled seeds][test_givenEnabled_whenRoleAndIndexBoundariesSeeded], [disabled][test_givenDisabled_whenPermittedCallerChangesAssetIndex], [disabled seeds][test_givenDisabled_whenRoleAndIndexBoundariesSeeded], [re-enabled][test_givenReEnabled_whenPermittedCallerChangesAssetIndex], [re-enabled seeds][test_givenReEnabled_whenRoleAndIndexBoundariesSeeded] |
| BLLIQTASK-ASSET-INDEX-P02 | ADMIN_ROLE | true | Enabled | Empty managed set; index0 | Successful event-free no-op | Covered: [test][test_givenEmptyRegistry_whenReset_thenEventFreeNoOp] |
| BLLIQTASK-ASSET-INDEX-I01 | ADMIN_ROLE | true | Enabled | Two assets; fuzz index2..MAX256; seed2,MAX256 | InvalidAssetIndex(index,2); unchanged | Covered: [test][test_whenIndexOutsideManagedSet_reverts], [test][test_whenInvalidIndexBoundariesSeeded_reverts] |
| BLLIQTASK-ASSET-INDEX-I02 | ADMIN_ROLE | true | Enabled | Empty set; fuzz index1..MAX256; seed1,MAX256 | InvalidAssetIndex(index,0); unchanged | Covered: [test][test_givenEmptyRegistry_whenNonzeroIndexSet_reverts], [test][test_whenInvalidIndexBoundariesSeeded_reverts] |
| BLLIQTASK-ASSET-INDEX-I03 | ADMIN_ROLE | true | Enabled | Single asset; index1 | InvalidAssetIndex(1,1); unchanged | Covered: [test][test_givenSingleAsset_whenIndexEqualsCount_reverts] |
| BLLIQTASK-ASSET-INDEX-P03 | ADMIN_ROLE | true | Enabled | Current index1; proposed1 | Event-free no-op after validation | Covered: [test][test_whenIndexUnchanged_thenEventFreeNoOp] |
| BLLIQTASK-ASSET-INDEX-P04 | ADMIN_ROLE | true | Enabled | Current index1; downstream reads fail; proposed0 | Reset to zero with exact event and no downstream calls | Covered: [test][test_givenDownstreamUnavailable_whenReset_thenNoDownstreamReads] |
| BLLIQTASK-ASSET-INDEX-L01 | ADMIN_ROLE | false then restored | Enabled/disabled independently | Valid index, including reset0 | Own PolicyNotActive before body/no-op; successful retry after activation | Covered: [enabled][test_givenInactiveEnabledTask_whenAssetIndexSet_reverts], [disabled][test_givenInactiveDisabledTask_whenAssetIndexSet_reverts], [seeds][test_whenInactiveLifecycleAndIndexBoundariesSeeded_reverts] |
| BLLIQTASK-ASSET-INDEX-P05 | ADMIN_ROLE then HEART_ROLE | true | Enabled | Select second asset, then execute | Second asset scanned; traversal wraps to first | Covered: [test][test_whenSecondAssetSelected_thenNextExecutionScansIt] |
| BLLIQTASK-ASSET-INDEX-P06 | Authorized handler | true | Arbitrary pause/re-enable history | Arbitrary valid cursor recovery between beats | Registry bounds, next-beat rotation and authoritative accounting remain consistent | Covered: [invariant][invariant_schedulerAndAccountingRemainConsistent] |

## Same-zero recovery boundary

Own activity and permitted-role checks still apply before every no-op. No downstream service is needed for any valid asset-index change.

| ID | Caller | Condition / domain | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-ASSET-INDEX-P07 | ADMIN-only, BL-admin-only or both; seed each | nextAssetIndex0 in nonempty set; proposed0; services fail | Event-free no-op; no service reads or borrower-cursor changes | Covered: [test_givenBrokenServices_whenPermittedCallerKeepsZeroIndex][test_givenBrokenServices_whenPermittedCallerKeepsZeroIndex]; [test_whenZeroIndexNoOpSeededForEveryRole][test_whenZeroIndexNoOpSeededForEveryRole] |
| BLLIQTASK-ASSET-INDEX-L02 | Fuzz unauthorized caller | Task inactive; proposedMAX256; cached ROLES fails | PolicyNotActive(Task) before authority/range checks | Covered: [test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsMaxIndex_reverts][test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsMaxIndex_reverts] |

[invariant_schedulerAndAccountingRemainConsistent]: ./integration/progress.invariant.t.sol#L49
[test_givenBrokenServices_whenPermittedCallerKeepsZeroIndex]: ./setNextAssetIndex.t.sol#L35
[test_givenDisabled_whenPermittedCallerChangesAssetIndex]: ./setNextAssetIndex.t.sol#L113
[test_givenDisabled_whenRoleAndIndexBoundariesSeeded]: ./setNextAssetIndex.t.sol#L122
[test_givenDownstreamUnavailable_whenReset_thenNoDownstreamReads]: ./setNextAssetIndex.t.sol#L246
[test_givenEmptyRegistry_whenNonzeroIndexSet_reverts]: ./setNextAssetIndex.t.sol#L178
[test_givenEmptyRegistry_whenReset_thenEventFreeNoOp]: ./setNextAssetIndex.t.sol#L222
[test_givenEnabled_whenPermittedCallerChangesAssetIndex]: ./setNextAssetIndex.t.sol#L94
[test_givenEnabled_whenRoleAndIndexBoundariesSeeded]: ./setNextAssetIndex.t.sol#L103
[test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsMaxIndex_reverts]: ./setNextAssetIndex.t.sol#L62
[test_givenInactiveDisabledTask_whenAssetIndexSet_reverts]: ./setNextAssetIndex.t.sol#L276
[test_givenInactiveEnabledTask_whenAssetIndexSet_reverts]: ./setNextAssetIndex.t.sol#L271
[test_givenReEnabled_whenPermittedCallerChangesAssetIndex]: ./setNextAssetIndex.t.sol#L132
[test_givenReEnabled_whenRoleAndIndexBoundariesSeeded]: ./setNextAssetIndex.t.sol#L141
[test_givenSingleAsset_whenIndexEqualsCount_reverts]: ./setNextAssetIndex.t.sol#L207
[test_whenCallerHasNeitherRole_reverts]: ./setNextAssetIndex.t.sol#L151
[test_whenInactiveLifecycleAndIndexBoundariesSeeded_reverts]: ./setNextAssetIndex.t.sol#L283
[test_whenIndexOutsideManagedSet_reverts]: ./setNextAssetIndex.t.sol#L163
[test_whenIndexUnchanged_thenEventFreeNoOp]: ./setNextAssetIndex.t.sol#L235
[test_whenInvalidIndexBoundariesSeeded_reverts]: ./setNextAssetIndex.t.sol#L197
[test_whenSecondAssetSelected_thenNextExecutionScansIt]: ./setNextAssetIndex.t.sol#L294
[test_whenZeroIndexNoOpSeededForEveryRole]: ./setNextAssetIndex.t.sol#L50
