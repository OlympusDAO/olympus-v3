<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLiquidatorTask.addAsset coverage plan

Source: [addAsset](../../../policies/burnerloans/BurnerLoansLiquidatorTask.sol#L159). Coverage is recorded in the Test column; legacy references alone do not prove the rewritten API.

## Domains and notation

Scenario scope: `BLLIQTASK-ADD-ASSET` identifies this contract/function.

Own-policy admission: require Kernel-active BurnerLoansLiquidatorTask; own inactivity uses `BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask)` before body/input/idempotent work. Preserve earlier local-state and authorization guards. Successful body scenarios assume Local active=true, except explicit admission failures.

ADMIN; enabled/disabled and re-enabled states are allowed with usable ROLES. Own inactivity rejects before input validation. An asset must already be registered in the bound Core. Core activity/enablement and the asset's origination flag do not gate this registration read: paused markets can still have debt to liquidate.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Authorization

Fixed for this table: Accounting / events: Unchanged.

| ID | Caller | Inputs / competing fault | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-ADD-ASSET-A01 | Fuzz callers excluding every ADMIN holder | Any address, including zero/unregistered | ROLES_RequireRole(ADMIN_ROLE) before input checks | Covered: [test][test_whenCallerIsUnauthorized_reverts] |

## Invalid inputs

| ID | Caller | Invalid parameter | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASK-ADD-ASSET-I01 | ADMIN_ROLE holder | Zero address | BurnerLoansCore_AssetNotConfigured(address(0)) | No membership/event | Covered: [test][test_whenAssetIsZero_reverts] |
| BLLIQTASK-ADD-ASSET-I03 | ADMIN_ROLE holder | Fuzz nonzero unregistered address; seed address(1), MAX160 and deployed unregistered contract | BurnerLoansCore_AssetNotConfigured(asset) | No membership, cursor or event | Covered: [test][test_whenAssetIsUnregistered_reverts], [test][test_whenUnregisteredAddressBoundaries_reverts] |
| BLLIQTASK-ADD-ASSET-P01 | ADMIN_ROLE holder | Duplicate asset | AssetAlreadyManaged(asset) before any Core registration read | Registry, borrower cursor and events unchanged | Covered: [test][test_givenDuplicateAsset_whenAdded_reverts] |

## Successful execution

Fixed for this table: Accounting / events: No cursor change.

| ID | Caller | Operation / pre-state | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASK-ADD-ASSET-I02 | Fuzz ADMIN_ROLE holder | Registered asset; task enabled, disabled or re-enabled | Add membership once, AssetAdded(asset) | Exact managed list; cursor zero; lifecycle unchanged; no Core mutation | Covered: [enabled][test_givenEnabled_whenAdminAddsRegisteredAsset], [disabled][test_givenDisabled_whenAdminAddsRegisteredAsset], [re-enabled][test_givenReEnabled_whenAdminAddsRegisteredAsset], [test][test_whenLifecycleStatesSeeded_thenRegisteredAssetAdded] |
| BLLIQTASK-ADD-ASSET-P03 | ADMIN_ROLE holder | Registered asset; Core independently active/inactive and enabled/disabled | Admission succeeds without consuming an operational Core service | Membership added; lifecycle and positions unchanged | Covered: [test][test_givenCoreUnavailable_whenRegisteredAssetAdded] |
| BLLIQTASK-ADD-ASSET-P04 | ADMIN_ROLE holder | Registered asset with originations disabled | Admission succeeds; existing loans remain manageable | Membership added; lifecycle and positions unchanged | Covered: [test][test_givenOriginationsDisabled_whenRegisteredAssetAdded] |

Co-located API assertions: `isAssetManaged`, `getAssets`. These must be asserted independently of the action return value.

## Own policy activity

Previously activated then Kernel-deactivated, retaining ROLES and valid caller authority; all direct operational dependencies/bindings remain ready. Inputs are valid. Restore Kernel membership then retry with a fresh valid input and assert the corresponding successful body effects; reactivation does not change positions or authorization. Use an unchanged-value seed too when the setter supports idempotence.

| ID | Caller | Local active | Local enabled | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-ADD-ASSET-P02 | ADMIN_ROLE holder | false | Fuzz false/true independently | BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask); succeeds after reactivation | Registry unchanged on rejection | Covered: [test][test_givenInactiveTask_whenAssetAdded_reverts] |

## Test organization

[addAsset.t.sol](./addAsset.t.sol) uses the shared Kernel/ROLES fixture with controlled dependency responses.
[addAsset integration tests](./integration/addAsset.t.sol) retain the real dependency and accounting interactions.

## Dependency failures and registry transitions

Local active=true; caller holds ADMIN; asset is not already managed unless stated. Set insertion occurs before the Core read, so a failed read must roll it back. Unchanged includes managed order, every borrower cursor, asset traversal, lifecycle, limits, principal, collateral and balances; reverts commit no logs.

| ID | Caller | Condition / domain | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-ADD-ASSET-T01 | ADMIN | Bound Liquidate.core() reverts with a fixed custom error | Propagate exact error; tentative membership insertion rolled back | Covered: [test_givenActionCoreReadFails_whenAssetAdded_thenInsertionRollsBack][test_givenActionCoreReadFails_whenAssetAdded_thenInsertionRollsBack] |
| BLLIQTASK-ADD-ASSET-T02 | ADMIN | Core.isAssetRegistered(asset) reverts with a fixed custom error | Propagate exact error; tentative membership insertion rolled back | Covered: [test_givenRegistrationReadFails_whenAssetAdded_thenInsertionRollsBack][test_givenRegistrationReadFails_whenAssetAdded_thenInsertionRollsBack] |
| BLLIQTASK-ADD-ASSET-T03 | ADMIN | Registration getter succeeds with malformed bool data | ABI decode revert with empty data; membership rolled back | Covered: [test_givenRegistrationReturnsMalformedBool_whenAssetAdded_thenInsertionRollsBack][test_givenRegistrationReturnsMalformedBool_whenAssetAdded_thenInsertionRollsBack] |
| BLLIQTASK-ADD-ASSET-P05 | ADMIN | Remove an asset with saved borrower progress, then register it again | Append once to current set order; its cursor starts0; other cursors/next asset unchanged | Covered: [test_givenRemovedAssetHadProgress_whenAddedAgain_thenAppendedWithClearCursors][test_givenRemovedAssetHadProgress_whenAddedAgain_thenAppendedWithClearCursors] |
| BLLIQTASK-ADD-ASSET-D01 | ADMIN | Asset duplicate; Liquidate.core()/registration reads configured to fail | AssetAlreadyManaged(asset) before those reads; no effects | Covered: [test_givenDuplicateAsset_whenAdded_reverts][test_givenDuplicateAsset_whenAdded_reverts] |

[test_givenActionCoreReadFails_whenAssetAdded_thenInsertionRollsBack]: ./addAsset.t.sol#L162
[test_givenCoreUnavailable_whenRegisteredAssetAdded]: ./addAsset.t.sol#L129
[test_givenDisabled_whenAdminAddsRegisteredAsset]: ./addAsset.t.sol#L26
[test_givenDuplicateAsset_whenAdded_reverts]: ./addAsset.t.sol#L40
[test_givenEnabled_whenAdminAddsRegisteredAsset]: ./addAsset.t.sol#L21
[test_givenInactiveTask_whenAssetAdded_reverts]: ./addAsset.t.sol#L143
[test_givenOriginationsDisabled_whenRegisteredAssetAdded]: ./integration/addAsset.t.sol#L11
[test_givenReEnabled_whenAdminAddsRegisteredAsset]: ./addAsset.t.sol#L33
[test_givenRegistrationReadFails_whenAssetAdded_thenInsertionRollsBack]: ./addAsset.t.sol#L173
[test_givenRegistrationReturnsMalformedBool_whenAssetAdded_thenInsertionRollsBack]: ./addAsset.t.sol#L184
[test_givenRemovedAssetHadProgress_whenAddedAgain_thenAppendedWithClearCursors]: ./addAsset.t.sol#L197
[test_whenAssetIsUnregistered_reverts]: ./addAsset.t.sol#L87
[test_whenAssetIsZero_reverts]: ./addAsset.t.sol#L74
[test_whenCallerIsUnauthorized_reverts]: ./addAsset.t.sol#L65
[test_whenLifecycleStatesSeeded_thenRegisteredAssetAdded]: ./addAsset.t.sol#L119
[test_whenUnregisteredAddressBoundaries_reverts]: ./addAsset.t.sol#L112
