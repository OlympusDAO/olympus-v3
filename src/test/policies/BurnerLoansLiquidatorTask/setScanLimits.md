<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLiquidatorTask.setScanLimits coverage plan

Source: [setScanLimits](../../../policies/burnerloans/BurnerLoansLiquidatorTask.sol#L194). Coverage is recorded in the Test column; legacy references alone do not prove the rewritten API.

## Domains and notation

Scenario scope: `BLLIQTASK-SCAN-LIMITS` identifies this contract/function.

Implemented same-value rule: unchanged parameters return without setter writes/events after the concrete checks before equality. Changing-value rows exclude the current value; downstream checks reached only after equality are tested separately.

Fuzz permitted role caller: independently fuzz a nonzero caller holding ADMIN_ROLE, BURNER_LOANS_ADMIN_ROLE without ADMIN_ROLE, or both. Guarantee both exclusive classes and overlap seeds, independently of inputs, lifecycle and dependency failures. Unauthorized fuzzing excludes every holder of either role. These roles have equivalent behavior in the rows using this family.

Own-policy admission: require Kernel-active BurnerLoansLiquidatorTask; own inactivity uses `BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask)` before body/input/idempotent work. Preserve earlier local-state and authorization guards. Successful body scenarios assume Local active=true, except explicit admission failures.

ADMIN or BL admin, local enablement is independent; own policy activity is enforced before role/input validation; check:uint16, liquidate:uint8. Accepted 1<=check<=MAX16;1<=liquidate<=MAX8;liquidate<=check. Input types define maxima; there are no additional 500/50 ceilings. Each lane can inspect up to `maxBorrowersToCheck` entries in the active borrower list. A visit can inspect two distinct pages when the lane cursors differ. At most one liquidation batch is attempted per visit. Practical settings follow the gas budget and measured workload.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Authorization

Fixed for this table: Accounting / events: Unchanged.

| ID | Caller | Inputs / competing fault | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-SCAN-LIMITS-A01 | Fuzz caller with neither ADMIN_ROLE nor BURNER_LOANS_ADMIN_ROLE; exclude all holders of either | Valid/invalid limits | NotAuthorised | Covered: [test][test_whenCallerHasNeitherRole_whenScanLimitsSet_reverts] |
| BLLIQTASK-SCAN-LIMITS-A02 | Fuzz ADMIN_ROLE holder without BURNER_LOANS_ADMIN_ROLE | Valid changed inputs; enabled/disabled; type maxima seeded | Success; exact getter/event | Covered: [test][test_givenPermittedCaller_whenLimitsSet], [test][test_whenRolesAndFullWidthBoundariesSeeded] |
| BLLIQTASK-SCAN-LIMITS-A03 | Fuzz BURNER_LOANS_ADMIN_ROLE holder without ADMIN_ROLE | Valid changed inputs; enabled/disabled; type maxima seeded | Success; exact getter/event | Covered: [test][test_givenPermittedCaller_whenLimitsSet], [test][test_whenRolesAndFullWidthBoundariesSeeded] |
| BLLIQTASK-SCAN-LIMITS-A04 | Fuzz holder of both ADMIN_ROLE and BURNER_LOANS_ADMIN_ROLE | Valid changed inputs; enabled/disabled; type maxima seeded | Success; exact getter/event | Covered: [test][test_givenPermittedCaller_whenLimitsSet], [test][test_whenRolesAndFullWidthBoundariesSeeded] |

## Successful execution

Fixed for this table: Accounting / events: ScanLimitsSet; seed1/1,501/51,MAX16/MAX8 and neighbors.

| ID | Caller | Operation / pre-state | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-SCAN-LIMITS-P01 | Fuzz permitted role caller | check1..MAX16,liquidate1..min(MAX8,check); changed tuple | Store exact changed limits; emit once | Covered: [test][test_givenPermittedCaller_whenLimitsSet] |

Co-located API assertions: `maxBorrowersToCheck`, `maxBorrowersToLiquidate`. These must be asserted independently of the action return value.

## Own policy activity

Previously activated then Kernel-deactivated, retaining ROLES and valid caller authority; all direct operational dependencies/bindings remain ready. Inputs are valid. Restore Kernel membership then retry with a fresh valid input and assert the corresponding successful body effects; reactivation does not change positions or authorization. Use an unchanged-value seed too when the setter supports idempotence.

| ID | Caller | Local active | Local enabled | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-SCAN-LIMITS-P02 | Fuzz ADMIN_ROLE or BURNER_LOANS_ADMIN_ROLE holder | false | Fuzz false/true independently | BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask) | Unchanged; no body/token/module calls or committed logs | Covered: [test][test_givenInactiveTask_whenLimitsSet_reverts] |

## Test organization

[setScanLimits.t.sol](./setScanLimits.t.sol) uses the shared Kernel/ROLES fixture with controlled dependency responses.

## Same configuration value

| ID | Caller | Proposed value | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASK-SCAN-LIMITS-P03 | Fuzz ADMIN_ROLE or BURNER_LOANS_ADMIN_ROLE holder; guarantee exclusive and overlap seeds | Exactly current complete value; fuzz the valid domain defined above, including its explicit boundary seeds | No-op after required validation | No setter writes/events; positions, obligations, authority and balances unchanged | Covered: [test][test_whenLimitsUnchanged_thenNoEvent]; [test][test_whenUnchangedScanLimitBoundariesAndRolesSeeded] |

## Invalid scan bounds

Local active=true; local enablement independent. Isolate each field failure; MAX16/MAX8 are type maxima. N03/N05 now demonstrate successful values beyond the former ceilings.

| ID | Caller | maxBorrowersToCheck | maxBorrowersToLiquidate | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-SCAN-LIMITS-N02 | Fuzz ADMIN-only, BL-admin-only and overlap; seed each | check=0 | Fuzz liquidate1..MAX8 | BurnerLoansLiquidator_InvalidScanLimits(0,liquidate) | Unchanged; no logs | Covered: [test][test_whenCheckLimitZero_reverts], [test][test_whenInvalidBoundariesSeeded_reverts] |
| BLLIQTASK-SCAN-LIMITS-N03 | Fuzz ADMIN-only, BL-admin-only and overlap; seed each | Fuzz check501..MAX16; seed501,MAX16 | Valid liquidate1..MAX8 | Success | Store exact limits; emit once | Covered: [test][test_givenPermittedCaller_whenLimitsSet], [test][test_whenRolesAndFullWidthBoundariesSeeded] |
| BLLIQTASK-SCAN-LIMITS-N04 | Fuzz ADMIN-only, BL-admin-only and overlap; seed each | Fuzz check1..MAX16; seed1,MAX16 | liquidate=0 | BurnerLoansLiquidator_InvalidScanLimits(check,0) | Unchanged; no logs | Covered: [test][test_whenLiquidationLimitZero_reverts], [test][test_whenInvalidBoundariesSeeded_reverts] |
| BLLIQTASK-SCAN-LIMITS-N05 | Fuzz ADMIN-only, BL-admin-only and overlap; seed each | check>=liquidate, up to MAX16 | Fuzz liquidate51..MAX8; seed51,MAX8 | Success | Store exact limits; emit once | Covered: [test][test_givenPermittedCaller_whenLimitsSet], [test][test_whenRolesAndFullWidthBoundariesSeeded] |
| BLLIQTASK-SCAN-LIMITS-N06 | Fuzz ADMIN-only, BL-admin-only and overlap; seed each | Fuzz check1..254; seed1,254 | Fuzz liquidate check+1..MAX8; seed check+1,MAX8 | BurnerLoansLiquidator_InvalidScanLimits(check,liquidate) | Unchanged; no logs | Covered: [test][test_whenLiquidationLimitExceedsCheckLimit_reverts], [test][test_whenInvalidBoundariesSeeded_reverts] |

Retired IDs: BLLIQTASK-SCAN-LIMITS-N01. Replacement cases isolate supported outcomes; removed duplicates add no proof.

The check limit applies independently to expiry and unhealthy discovery. Their offsets can differ,
so one visit may inspect two distinct bounded pages; settlement remains limited to one batch.

## Measured gas breakpoints

Run the integration benchmark with deployment bytecode:

```sh
FOUNDRY_PROFILE=deploy FOUNDRY_SRC=src/policies/burnerloans \
FOUNDRY_TEST=src/test/policies/BurnerLoansLiquidatorTask/integration \
forge test --match-contract BurnerLoansLiquidatorTaskScanGasTest -vv
```

The fixture uses real Core/FLOAN/Risk/Inventory/DepositManager/Payout/Liquidate contracts, a six-decimal collateral token and constant mock prices. Each borrower deposits 10e6 collateral units and borrows 1e9 OHM units. Healthy scans use unexpired positions; eligible batches use expired positions. The Task holds the protocol liquidator role and earns no keeper reward. Measurements use solc 0.8.36, optimizer 400, Prague and transaction isolation. `snapshotGasLastFrame` measures the `execute` call, excluding deployment and loan setup. These separate-lane measurements are stored in [BurnerLoansLiquidatorTaskGas.json](../../../../snapshots/BurnerLoansLiquidatorTaskGas.json).

| Borrowers checked or liquidated | Healthy scan, gas | All expired and liquidated, gas |
| --- | --- | --- |
| 1 | 260,299 | 573,432 |
| 25 | 1,603,633 | 2,269,073 |
| 50 | 3,008,970 | 4,304,728 |
| 51 | Not measured | 4,391,495 |
| 100 | 5,838,111 | 9,198,728 |
| 255 | Not measured | 31,666,403 |
| 500 | 29,357,520 | Not representable by the uint8 liquidation limit |
| 1000 | 60,972,504 | Not representable by the uint8 liquidation limit |

Expiry-first avoids the priced scan for a nonempty expired batch. A healthy page requires both
bounded discovery lanes, which may use different offsets. Compared with the preceding
expiry-first implementation at commit `31abbdb44`, healthy-25 increases by 25,645 gas and expired-25 by 20,110 gas.
These rows measure the first expiry-first visit, excluding failed-batch retries and populated
unhealthy-first visits; the late-rejection cases below cover those paths separately.

The 100-per-lane disjoint-page case starts expiry at 0 and unhealthy at 100 in a 200-borrower
market. It uses 7,260,073 gas, including the extra borrower-count read. This differs
from the aligned-offset measurements above.

These are workload examples, not universal safe limits. Duplicate detection in Liquidate is quadratic, so larger eligible batches do not scale linearly. Vault-backed collateral, price routes, payout behavior and borrower state can change costs. The body budget must also cover stale-cursor recovery; Heart needs gas for the outer reserve and subsequent tasks. Under this fixture, check=500 cannot finish a healthy page within a 10-million body budget; reducing check to 100 restores progress. Tune the scan and batch limits independently, leaving margin below the heartbeat's available gas, then rerun against the intended markets.

| ID | Caller | Workload | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-SCAN-LIMITS-G01 | HEART_ROLE holder | Healthy scans of 1,25,50,100,500,1000 positions | Exact successful scan event and cursor; principal unchanged; gas measured separately from setup | Covered: [test][test_whenHealthyScanIsOne_thenMeasureGas], [test][test_whenHealthyScanIsTwentyFive_thenMeasureGas], [test][test_whenHealthyScanIsFifty_thenMeasureGas], [test][test_whenHealthyScanIsOneHundred_thenMeasureGas], [test][test_whenHealthyScanIsFiveHundred_thenMeasureGas], [test][test_whenHealthyScanIsOneThousand_thenMeasureGas] |
| BLLIQTASK-SCAN-LIMITS-G02 | HEART_ROLE holder | Expired batches of 1,25,50,51,100,255 | All selected principal and collateral settled; no Task custody; gas measured separately from setup | Covered: [test][test_whenEligibleBatchIsOne_thenMeasureGas], [test][test_whenEligibleBatchIsTwentyFive_thenMeasureGas], [test][test_whenEligibleBatchIsFifty_thenMeasureGas], [test][test_whenEligibleBatchIsFiftyOne_thenMeasureGas], [test][test_whenEligibleBatchIsOneHundred_thenMeasureGas], [test][test_whenEligibleBatchIsMaxUint8_thenMeasureGas] |
| BLLIQTASK-SCAN-LIMITS-G03 | HEART_ROLE holder | 500 healthy borrowers, 10-million body gas; change check500 to check100 | Oversized scan fails without progress; reduced page succeeds and saves cursor100 | Covered: [test][test_givenTenMillionGas_whenScanReduced_thenProgressResumes] |
| BLLIQTASK-SCAN-LIMITS-G04 | HEART_ROLE holder | Two hundred healthy borrowers; check100/liquidate1; expiry starts0, unhealthy starts100 | Measure two disjoint bounded pages plus stale-offset count check; exact expiry100/unhealthy0 and unchanged200e9 principal | Covered: [test][test_givenSeparateCursors_whenHealthyPagesDiffer_thenMeasureGas] |
| BLLIQTASK-SCAN-LIMITS-G05 | HEART task manager | One hundred expired or unhealthy loans; both lane orders; cursors25/25; check100/liquidate25; body budget10 million | Reject aggregate withdrawal after all25 real defaults; roll back the entire batch, advance only the rejected lane by one, make no retry and execute later Heart task | Covered: [test][test_givenExpiredBatch_givenLateRejection_whenExpiryFirst_thenMeasureGas], [test][test_givenExpiredBatch_givenLateRejection_whenUnhealthyFirst_thenMeasureGas], [test][test_givenUnhealthyBatch_givenLateRejection_whenExpiryFirst_thenMeasureGas], [test][test_givenUnhealthyBatch_givenLateRejection_whenUnhealthyFirst_thenMeasureGas] |

The late-rejection benchmarks use the launch limits of 100 checks, 25 results and a 10-million
task-body budget. Both saved offsets start at 25 in a 100-loan book. DepositManager rejects only the
aggregate 250e6 withdrawal, after Core has defaulted all 25 selected positions. The complete batch
rolls back; the task advances that selection's cursor from 25 to 26 without retrying. An earlier
empty scan of the other lane retains its own successful scan progress. Measurements include the task manager and one subsequent Heart task,
excluding deployment and loan setup; the enclosing Heart call receives 12 million gas.
All four cases assert that principal, custody and Treasury balances remain unchanged.
These cases exercise costly rollback and cursor advancement; they do not establish gas limits for every vault,
oracle route or token configuration.

| Debt selected | Preferred lane | Task manager call, gas |
| --- | --- | --- |
| Expired | Expired | 2,866,365 |
| Expired | Unhealthy, then expired fallback | 4,174,519 |
| Unhealthy | Expired, then unhealthy fallback | 5,481,573 |
| Unhealthy | Unhealthy | 4,181,645 |

## Independent changes and recovery states

Own policy active; callers cover ADMIN-only, BL-admin-only and overlap with deterministic seeds. No operational dependency is read. Existing P03 retains the unchanged-complete-tuple rule.

| ID | Caller | Condition / domain | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-SCAN-LIMITS-P04 | Fuzz permitted role family | Change check only; preserve a valid current liquidation limit; seed check=liquidate and MAX16 | Store new check and emit ScanLimitsSet once; no cursor/lifecycle/accounting changes | Covered: [test_whenIndividualScanLimitsSeeded][test_whenIndividualScanLimitsSeeded]; [test_whenPermittedCallerChangesChecksOnly][test_whenPermittedCallerChangesChecksOnly] |
| BLLIQTASK-SCAN-LIMITS-P05 | Fuzz permitted role family | Change liquidate only; preserve check; seed liquidate1,min(check,MAX8) | Store new liquidate and emit once; no immediate scan/settlement | Covered: [test_whenIndividualScanLimitsSeeded][test_whenIndividualScanLimitsSeeded]; [test_whenPermittedCallerChangesLiquidationLimitOnly][test_whenPermittedCallerChangesLiquidationLimitOnly] |
| BLLIQTASK-SCAN-LIMITS-I01 | Fuzz permitted role family | check0 and liquidate0 | InvalidScanLimits(0,0); no writes/events | Covered: [test_whenPermittedCallerSetsBothLimitsToZero_reverts][test_whenPermittedCallerSetsBothLimitsToZero_reverts] |
| BLLIQTASK-SCAN-LIMITS-P06 | Fuzz permitted role family | Task disabled then re-enabled; dependency services broken; valid changed tuple | Setter succeeds in each local state without service reads; exact getter/event | Covered: [test_givenBrokenServices_whenPermittedCallerSetsLimitsAcrossPause][test_givenBrokenServices_whenPermittedCallerSetsLimitsAcrossPause] |
| BLLIQTASK-SCAN-LIMITS-L01 | Fuzz unauthorized caller | Task Kernel-inactive with invalid/unchanged tuple and failed cached ROLES | PolicyNotActive(Task) before caller/input/no-op | Covered: [test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsLimits_reverts][test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsLimits_reverts] |

[test_givenBrokenServices_whenPermittedCallerSetsLimitsAcrossPause]: ./setScanLimits.t.sol#L259
[test_givenExpiredBatch_givenLateRejection_whenExpiryFirst_thenMeasureGas]: ./integration/scanGas.t.sol#L163
[test_givenExpiredBatch_givenLateRejection_whenUnhealthyFirst_thenMeasureGas]: ./integration/scanGas.t.sol#L170
[test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsLimits_reverts]: ./setScanLimits.t.sol#L285
[test_givenInactiveTask_whenLimitsSet_reverts]: ./setScanLimits.t.sol#L167
[test_givenPermittedCaller_whenLimitsSet]: ./setScanLimits.t.sol#L19
[test_givenSeparateCursors_whenHealthyPagesDiffer_thenMeasureGas]: ./integration/scanGas.t.sol#L129
[test_givenTenMillionGas_whenScanReduced_thenProgressResumes]: ./integration/scanGas.t.sol#L86
[test_givenUnhealthyBatch_givenLateRejection_whenExpiryFirst_thenMeasureGas]: ./integration/scanGas.t.sol#L178
[test_givenUnhealthyBatch_givenLateRejection_whenUnhealthyFirst_thenMeasureGas]: ./integration/scanGas.t.sol#L185
[test_whenCallerHasNeitherRole_whenScanLimitsSet_reverts]: ./setScanLimits.t.sol#L65
[test_whenCheckLimitZero_reverts]: ./setScanLimits.t.sol#L82
[test_whenEligibleBatchIsFiftyOne_thenMeasureGas]: ./integration/scanGas.t.sol#L71
[test_whenEligibleBatchIsFifty_thenMeasureGas]: ./integration/scanGas.t.sol#L66
[test_whenEligibleBatchIsMaxUint8_thenMeasureGas]: ./integration/scanGas.t.sol#L81
[test_whenEligibleBatchIsOneHundred_thenMeasureGas]: ./integration/scanGas.t.sol#L76
[test_whenEligibleBatchIsOne_thenMeasureGas]: ./integration/scanGas.t.sol#L56
[test_whenEligibleBatchIsTwentyFive_thenMeasureGas]: ./integration/scanGas.t.sol#L61
[test_whenHealthyScanIsFifty_thenMeasureGas]: ./integration/scanGas.t.sol#L36
[test_whenHealthyScanIsFiveHundred_thenMeasureGas]: ./integration/scanGas.t.sol#L46
[test_whenHealthyScanIsOneHundred_thenMeasureGas]: ./integration/scanGas.t.sol#L41
[test_whenHealthyScanIsOneThousand_thenMeasureGas]: ./integration/scanGas.t.sol#L51
[test_whenHealthyScanIsOne_thenMeasureGas]: ./integration/scanGas.t.sol#L26
[test_whenHealthyScanIsTwentyFive_thenMeasureGas]: ./integration/scanGas.t.sol#L31
[test_whenIndividualScanLimitsSeeded]: ./setScanLimits.t.sol#L229
[test_whenInvalidBoundariesSeeded_reverts]: ./setScanLimits.t.sol#L123
[test_whenLimitsUnchanged_thenNoEvent]: ./setScanLimits.t.sol#L138
[test_whenLiquidationLimitExceedsCheckLimit_reverts]: ./setScanLimits.t.sol#L108
[test_whenLiquidationLimitZero_reverts]: ./setScanLimits.t.sol#L95
[test_whenPermittedCallerChangesChecksOnly]: ./setScanLimits.t.sol#L204
[test_whenPermittedCallerChangesLiquidationLimitOnly]: ./setScanLimits.t.sol#L217
[test_whenPermittedCallerSetsBothLimitsToZero_reverts]: ./setScanLimits.t.sol#L238
[test_whenRolesAndFullWidthBoundariesSeeded]: ./setScanLimits.t.sol#L46
[test_whenUnchangedScanLimitBoundariesAndRolesSeeded]: ./setScanLimits.t.sol#L155
