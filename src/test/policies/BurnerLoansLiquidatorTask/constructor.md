<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLiquidatorTask.constructor coverage plan

Source: [constructor](../../../policies/burnerloans/BurnerLoansLiquidatorTask.sol#L94). Coverage is recorded in the Test column; legacy references alone do not prove the rewritten API.

## Domains and notation

Scenario scope: `BLSZC` identifies this contract/function.

Implemented constructor binding: accept a directly bound Lens. Kernel, IBurnerLoansLiquidate, IBurnerLoansLens, check:uint16, liquidate:uint8, gas:uint32. Derive Core from Liquidate.core() and compare it with Lens.core(). Lens is a plain helper without its own Kernel; Liquidate must report the Task Kernel. Task validates the derived Core interface because addAsset calls Core.isAssetRegistered() directly. Liquidate owns Core Kernel and operational-readiness validation. There is no separately configured Core dependency or Core lifecycle gate.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Lifecycle

Fixed for this table: Accounting / events: Immutable Liquidate/Lens bindings sharing a derived Core; no deployment-time lifecycle/role gate.

| ID | Caller | Liquidate active | Liquidate enabled | Lifecycle state / history | Execution / return | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLSZC-L01 | Fuzz all deployers | true | false | Other constructor inputs valid; | Success | Covered: [test][test_givenLiquidateLifecycleState_whenDeployed_thenBindingStillSucceeds] |
| BLSZC-L02 | Fuzz all deployers | false | true | Other constructor inputs valid; | Success | Covered: [test][test_givenLiquidateLifecycleState_whenDeployed_thenBindingStillSucceeds] |
| BLSZC-L03 | Fuzz all deployers | false | false | Other constructor inputs valid; | Success | Covered: [test][test_givenLiquidateLifecycleState_whenDeployed_thenBindingStillSucceeds] |

## Dependency compatibility

Fixed for this table: Other bindings and inputs valid; Accounting / events: No deployment or committed logs.

| ID | Caller | Dependency / binding condition | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLSZC-D01 | Fuzz all deployers | Liquidate lacks IBurnerLoansLiquidate | BurnerLoansLiquidator_InvalidLiquidationAction(Liquidate) | Covered: [test][test_whenLiquidateInterfaceInvalid_reverts] |
| BLSZC-D02 | Fuzz all deployers | Liquidate ERC165 reverts | BurnerLoansLiquidator_InvalidLiquidationAction(Liquidate) | Covered: [test][test_whenLiquidateInterfaceInvalid_reverts] |
| BLSZC-D03 | Fuzz all deployers | Liquidate ERC165 returns short data (less than32 bytes) | BurnerLoansLiquidator_InvalidLiquidationAction(Liquidate) | Covered: [test][test_whenLiquidateInterfaceInvalid_reverts] |
| BLSZC-D05 | Fuzz all deployers | Liquidate and Lens report different Cores | BurnerLoansLiquidator_InvalidLens(Lens) | Covered: [test][test_whenLensReportsDifferentCore_reverts] |
| BLSZC-D06 | Fuzz all deployers | Liquidate reports another Kernel | PolicyDependency_KernelMismatch(Liquidate,expectedKernel,reportedKernel) | Covered: [test][test_whenLiquidateReportsDifferentKernel_reverts] |

Retired ID: BLSZC-D04. Liquidate validates its own Core binding; Task validates Liquidate and compares the shared Core identity with Lens.

## Invalid inputs

Fixed for this table: Other bindings and inputs valid; Accounting / events: No deployment or committed logs.

| ID | Caller | Invalid parameter | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLSZC-I04 | Fuzz all deployers | Liquidate=0 | BurnerLoansLiquidator_InvalidLiquidationAction(address(0)) | Covered: [test][test_whenLiquidateZero_reverts] |
| BLSZC-I05 | Fuzz all deployers | Liquidate is EOA | BurnerLoansLiquidator_InvalidLiquidationAction(Liquidate) | Covered: [test][test_whenLiquidateHasNoCode_reverts] |
| BLSZC-I06 | Fuzz all deployers | maxBorrowersToCheck=0; other limits valid | BurnerLoansLiquidator_InvalidScanLimits(check,liquidate) | Covered: [test][test_whenScanLimitZero_reverts] |
| BLSZC-I07 | Fuzz all deployers | maxBorrowersToLiquidate=0; other limits valid | BurnerLoansLiquidator_InvalidScanLimits(check,liquidate) | Covered: [test][test_whenLiquidateLimitZero_reverts] |
| BLSZC-I08 | Fuzz all deployers | maxBorrowersToLiquidate>maxBorrowersToCheck | BurnerLoansLiquidator_InvalidScanLimits(check,liquidate) | Covered: [test][test_whenLiquidateLimitExceedsScanLimit_reverts] |

## Numeric boundaries and arithmetic

Fixed for this table: other bindings and inputs valid; accepted values create the contract and initialize exact fields/events. Rejected values create no contract or committed logs.

| ID | Caller | Numeric input / arithmetic condition | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLSZC-N01 | Fuzz all deployers | check fuzz 1..MAX16; liquidate fuzz 1..min(check,MAX8); seed 1/1,501/51,MAX16/MAX8 | Success; no additional 500/50 ceiling | Covered: [test][test_whenBindingsMatch_thenCoreIsDerived], [test][test_whenConstructorBoundariesSeeded_thenAccepted] |

## Successful execution

Fixed for this table: other bindings and inputs valid.

| ID | Caller | Operation / pre-state | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLSZC-P02 | Fuzz all deployers | Liquidate binding getter reverts | Exact configured dependency error | No deployment or committed logs | Covered: [test][test_whenLiquidateCoreGetterReverts_thenErrorPropagates] |
| BLSZC-P03 | Fuzz all deployers | Other constructor inputs valid; | Success | Immutable Liquidate/Lens bindings sharing a derived Core; no deployment-time lifecycle/role gate | Covered: [test][test_whenBindingsMatch_thenCoreIsDerived], [test][test_whenConstructorBoundariesSeeded_thenAccepted], [direct dependency][test_whenCoreLifecycleUnreadable_thenDeploymentUsesLiquidateBinding] |

## Scanning and progress

Fixed for this table: other bindings and inputs valid.

| ID | Caller | Cursor / gas / registry condition | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLSZC-P04 | Fuzz all deployers | executionGasLimit=0; scan limits valid | BurnerLoansLiquidator_InvalidExecutionGasLimit() | No deployment or committed logs | Covered: [test][test_whenConstructorGasLimitZero_reverts] |
| BLSZC-P05 | Fuzz all deployers | Valid scan limits; executionGasLimit fuzz 1..MAX32; seed 1,MAX32 | Success | Immutable Liquidate/Lens bindings sharing a derived Core; stored scan/gas limits; empty assets/cursors; disabled; grace7 days | Covered: [test][test_whenBindingsMatch_thenCoreIsDerived], [test][test_whenConstructorBoundariesSeeded_thenAccepted] |

## Shared assertions

Constructor revert leaves no contract/state/events. Read exact zero/default fields, immutable address relationships and actual initial lifecycle/gas values, not only successful deployment. Supported interfaces and runtime budget separately verified.

Co-located API assertions: `liquidate`, `lens`, and the Core derived through `liquidate().core()`. Assert each binding independently.

## Test organization

[constructor.t.sol](./constructor.t.sol) uses the shared Kernel/ROLES fixture with controlled dependency responses.

## Direct scan-helper binding

Lens has no local Enabler or Kernel activation. Core is a dependency of Lens, never the reverse. LiquidatorTask binds Lens directly at construction; replacing this immutable helper requires deploying a new LiquidatorTask, avoiding a registry on Core. All other constructor inputs valid.

| ID | Caller | Lens condition | Result | Test |
| --- | --- | --- | --- | --- |
| BLSZC-I01 | Fuzz deployer | Lens=0 | BurnerLoansLiquidator_InvalidLens(candidate) | Covered: [test][test_whenLensHasNoCode_reverts], [test][test_whenLensZero_reverts] |
| BLSZC-I02 | Fuzz deployer | Lens nonzero EOA | BurnerLoansLiquidator_InvalidLens(candidate) | Covered: [test][test_whenLensHasNoCode_reverts] |
| BLSZC-I03 | Fuzz deployer | Lens.core() reports another Core | BurnerLoansLiquidator_InvalidLens(candidate) | Covered: [test][test_whenLensReportsDifferentCore_reverts] |
| BLSZC-T01 | Fuzz deployer | Lens.core() getter reverts | Exact configured getter error | Covered: [test][test_whenLensCoreGetterReverts_thenErrorPropagates] |
| BLSZC-P01 | Fuzz deployer | Deployed Lens bound to same Core | Store Lens directly; no Core.lens() discovery | Covered: [test][test_whenBindingsMatch_thenCoreIsDerived], [test][test_whenConstructorBoundariesSeeded_thenAccepted] |

## Core interface admission

Liquidate and Lens report the same Core; all other constructor inputs are valid. Core Kernel metadata, activity and local enablement are independent of this compatibility check. Rejection creates no contract or committed logs.

| ID | Caller | Derived Core | Result | Test |
| --- | --- | --- | --- | --- |
| BLSZC-D07 | Fuzz deployers | Zero address | BurnerLoansLiquidatorTask_InvalidCore(Core) | Covered: [test][test_givenZeroCore_whenConstructed_reverts] |
| BLSZC-D08 | Fuzz deployers | Nonzero EOA | BurnerLoansLiquidatorTask_InvalidCore(Core) | Covered: [test][test_givenEoaCore_whenConstructed_reverts] |
| BLSZC-D09 | Fuzz deployers | Missing IBurnerLoansCore support | BurnerLoansLiquidatorTask_InvalidCore(Core) | Covered: [test][test_givenMissingCoreInterface_whenConstructed_reverts] |
| BLSZC-D10 | Fuzz deployers | Core interface probe reverts | BurnerLoansLiquidatorTask_InvalidCore(Core) | Covered: [test][test_givenRevertingCoreInterface_whenConstructed_reverts] |
| BLSZC-D11 | Fuzz deployers | Core interface probe returns short data | BurnerLoansLiquidatorTask_InvalidCore(Core) | Covered: [test][test_givenMalformedCoreInterface_whenConstructed_reverts] |
| BLSZC-P06 | Fuzz deployers | Compatible Core; active/enabled flags independently false/true, with all four seeded | Success; initial Task defaults preserved | Covered: [test][test_givenCoreLifecycle_whenConstructed]; [seeds][test_whenCoreLifecycleStatesSeeded_thenAccepted] |

## Binding reads and validation precedence

Order: Liquidate address/ERC165, Liquidate.core(), Liquidate Kernel metadata, Lens ERC165/core(), Core ERC165, scan limits, gas limit. Lens must advertise the current IBurnerLoansLens ERC165 interface, including both expired and unhealthy discovery. This rejects older same-Core helpers before deployment or activation; interface claims do not replace execution-time failure isolation. Kernel is a trusted constructor input, compared with Liquidate metadata rather than independently code-validated.

| ID | Caller | Condition / domain | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLSZC-D12 | Fuzz deployers | Liquidate kernel() reverts, returns short bytes or a noncanonical address; seed each shape | PolicyDependency_InvalidDependency(Liquidate); no deployment | Covered: [test_whenLiquidateKernelReadMalformed_rejectsDependency][test_whenLiquidateKernelReadMalformed_rejectsDependency]; [test_whenLiquidateKernelReadReverts_rejectsDependency][test_whenLiquidateKernelReadReverts_rejectsDependency] |
| BLSZC-T02 | Fuzz deployers | Liquidate.core() returns short or noncanonical address data | ABI decode revert with empty data; no deployment | Covered: [test_whenLiquidateCoreBindingMalformed_reverts][test_whenLiquidateCoreBindingMalformed_reverts] |
| BLSZC-T03 | Fuzz deployers | Lens.core() returns short or noncanonical address data | ABI decode revert with empty data; no deployment | Covered: [test_whenLensCoreBindingMalformed_reverts][test_whenLensCoreBindingMalformed_reverts] |
| BLSZC-I09 | Fuzz deployers | check=0 and liquidate=0; gas otherwise valid | BurnerLoansLiquidator_InvalidScanLimits(0,0) | Covered: [test_whenBothScanLimitsZero_reverts][test_whenBothScanLimitsZero_reverts] |
| BLSZC-I10 | Fuzz deployers | Invalid scan tuple plus gas0 | InvalidScanLimits(check,liquidate) before gas validation | Covered: [test_whenInvalidScanFamiliesAndGasZeroSeeded_reverts][test_whenInvalidScanFamiliesAndGasZeroSeeded_reverts]; [test_whenScanLimitsInvalidAndGasZero_thenScanErrorWins][test_whenScanLimitsInvalidAndGasZero_thenScanErrorWins] |
| BLSZC-D13 | Fuzz deployers | Readable foreign Liquidate Kernel plus Liquidate inactive/disabled; all earlier checks pass | KernelMismatch(Liquidate,expected,reported), not a readiness failure | Covered: [test_givenInactiveDisabledLiquidateAndForeignKernel_whenConstructed_reverts][test_givenInactiveDisabledLiquidateAndForeignKernel_whenConstructed_reverts] |
| BLSZC-D14 | Fuzz deployers | Invalid Liquidate interface plus zero scan/gas limits | InvalidLiquidate before numeric validation | Covered: [test_givenInvalidLiquidateInterfaceAndZeroLimits_whenConstructed_thenInterfaceErrorWins][test_givenInvalidLiquidateInterfaceAndZeroLimits_whenConstructed_thenInterfaceErrorWins] |

## Trusted Kernel and scan capability boundaries

Kernel code is not independently validated by this constructor. Lens admission requires the current IBurnerLoansLens ERC165 interface as well as matching core(). Interface claims do not replace execution-time failure isolation.

| ID | Caller | Input boundary | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLSZC-P08 | Fuzz deployers | Kernel zero or EOA/MAX160; Liquidate test double reports that exact Kernel; other bindings valid | Constructor stores matching Kernel without a code/membership read; no promise of operational usability | Covered: [test_givenMatchingKernelHasNoCode_whenConstructed_thenStoresBinding][test_givenMatchingKernelHasNoCode_whenConstructed_thenStoresBinding]; [test_whenKernelAddressBoundariesSeeded][test_whenKernelAddressBoundariesSeeded] |

Retired BLSZC-P07 and BLSZC-P09: accepting a same-Core helper without the required discovery capability is
replaced by D15-D18. Execution D23 retains isolation for a helper that falsely claims that capability.

## Required discovery capability

| ID | Caller | Lens capability | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLSZC-D15 | Fuzz deployer | Same-Core legacy Lens with combined discovery only | InvalidLens before construction completes | Covered: [test][test_givenSameCoreLegacyLens_whenConstructed_reverts] |
| BLSZC-D16 | Fuzz deployer | Lens rejects current IBurnerLoansLens interface | InvalidLens; no deployment or committed effects | Covered: [test][test_givenLensRejectsCurrentInterface_whenConstructed_reverts] |
| BLSZC-D17 | Fuzz deployer | Lens interface probe reverts | InvalidLens; no deployment or committed effects | Covered: [test][test_givenLensInterfaceProbeReverts_whenConstructed_reverts] |
| BLSZC-D18 | Fuzz deployer | Lens interface probe returns short malformed data | InvalidLens; no deployment or committed effects | Covered: [test][test_givenLensInterfaceProbeMalformed_whenConstructed_reverts] |

[test_givenCoreLifecycle_whenConstructed]: ./constructor.t.sol#L452
[test_givenEoaCore_whenConstructed_reverts]: ./constructor.t.sol#L407
[test_givenInactiveDisabledLiquidateAndForeignKernel_whenConstructed_reverts]: ./constructor.t.sol#L555
[test_givenInvalidLiquidateInterfaceAndZeroLimits_whenConstructed_thenInterfaceErrorWins]: ./constructor.t.sol#L580
[test_givenLensInterfaceProbeMalformed_whenConstructed_reverts]: ./constructor.t.sol#L352
[test_givenLensInterfaceProbeReverts_whenConstructed_reverts]: ./constructor.t.sol#L340
[test_givenLensRejectsCurrentInterface_whenConstructed_reverts]: ./constructor.t.sol#L328
[test_givenLiquidateLifecycleState_whenDeployed_thenBindingStillSucceeds]: ./constructor.t.sol#L170
[test_givenMalformedCoreInterface_whenConstructed_reverts]: ./constructor.t.sol#L440
[test_givenMatchingKernelHasNoCode_whenConstructed_thenStoresBinding]: ./constructor.t.sol#L599
[test_givenMissingCoreInterface_whenConstructed_reverts]: ./constructor.t.sol#L416
[test_givenRevertingCoreInterface_whenConstructed_reverts]: ./constructor.t.sol#L428
[test_givenSameCoreLegacyLens_whenConstructed_reverts]: ./constructor.t.sol#L308
[test_givenZeroCore_whenConstructed_reverts]: ./constructor.t.sol#L399
[test_whenBindingsMatch_thenCoreIsDerived]: ./constructor.t.sol#L27
[test_whenBothScanLimitsZero_reverts]: ./constructor.t.sol#L528
[test_whenConstructorBoundariesSeeded_thenAccepted]: ./constructor.t.sol#L269
[test_whenConstructorGasLimitZero_reverts]: ./constructor.t.sol#L261
[test_whenCoreLifecycleStatesSeeded_thenAccepted]: ./constructor.t.sol#L462
[test_whenCoreLifecycleUnreadable_thenDeploymentUsesLiquidateBinding]: ./constructor.t.sol#L144
[test_whenInvalidScanFamiliesAndGasZeroSeeded_reverts]: ./constructor.t.sol#L547
[test_whenKernelAddressBoundariesSeeded]: ./constructor.t.sol#L628
[test_whenLensCoreBindingMalformed_reverts]: ./constructor.t.sol#L515
[test_whenLensCoreGetterReverts_thenErrorPropagates]: ./constructor.t.sol#L297
[test_whenLensHasNoCode_reverts]: ./constructor.t.sol#L96
[test_whenLensReportsDifferentCore_reverts]: ./constructor.t.sol#L108
[test_whenLensZero_reverts]: ./constructor.t.sol#L281
[test_whenLiquidateCoreBindingMalformed_reverts]: ./constructor.t.sol#L502
[test_whenLiquidateCoreGetterReverts_thenErrorPropagates]: ./constructor.t.sol#L286
[test_whenLiquidateHasNoCode_reverts]: ./constructor.t.sol#L84
[test_whenLiquidateInterfaceInvalid_reverts]: ./constructor.t.sol#L198
[test_whenLiquidateKernelReadMalformed_rejectsDependency]: ./constructor.t.sol#L487
[test_whenLiquidateKernelReadReverts_rejectsDependency]: ./constructor.t.sol#L475
[test_whenLiquidateLimitExceedsScanLimit_reverts]: ./constructor.t.sol#L244
[test_whenLiquidateLimitZero_reverts]: ./constructor.t.sol#L231
[test_whenLiquidateReportsDifferentKernel_reverts]: ./constructor.t.sol#L125
[test_whenLiquidateZero_reverts]: ./constructor.t.sol#L72
[test_whenScanLimitZero_reverts]: ./constructor.t.sol#L218
[test_whenScanLimitsInvalidAndGasZero_thenScanErrorWins]: ./constructor.t.sol#L535
