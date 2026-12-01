<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLiquidatorTask.enable coverage plan

Implemented scan binding: read the constructor-bound Lens directly. Core owns no Lens pointer. Lens has no local enabled state or Kernel membership prerequisite; Liquidate is the direct operational Policy dependency. Core is derived from Liquidate and must match Lens.

Source: [enable](../../../bases/EnablerV2.sol#L52). Coverage is recorded in the Test column; legacy references alone do not prove the rewritten API.

## Domains and notation

Scenario scope: `BLLIQTASK-ENABLE` identifies this contract/function.

Required policy lifecycle: enable requires the subject policy to be Kernel-active, with disabled local state and valid caller/history. Operational dependencies must be ready and correctly bound; identity references do not inherit operational enablement requirements. Disable remains permitted while Kernel-inactive.

Implemented lifecycle payload rule: this contract does not use lifecycle data. Accept only `data.length == 0`; reject every nonempty payload with `BurnerLoans_InvalidEnablerData()`. Check local transition state and caller authorization first, then any existing settlement guard, then payload length, then enable-hook dependencies. The concrete hook rejects nonempty data. Authorization, lifecycle and dependency rows use `data=0x` unless a payload/competing-fault row explicitly overrides it. Existing nonempty-success tests are regression evidence to revise, not proof of this requirement.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Scenario setup

Initialization history matters independently of Kernel membership. Previously Kernel-activated, then deactivated policies retain their cached ROLES address; ROLES.hasRole is a public getter, so deactivation does not by itself prevent caller authorization. In every inactive-success or inactive-hook case below, Kernel activation/configureDependencies has already initialized ROLES. A fresh never-activated policy with configureDependencies never called has ROLES=address(0), local enabled=false and lastTransitionAt=0. It is not equivalent to a deactivated, previously enabled policy. Do not fabricate local enabled=true with ROLES=0 by storage mutation as an ordinary lifecycle fixture.

ROLES initialized; every dependency not varied by the selected table satisfies its concrete hook checks. No caller label below stands for an unspecified permitted set. Unauthorized fuzzing excludes all holders of the named roles. `deadline=lastTransitionAt+gracePeriod`.

## Dependency validation contract

Constructor-bound Liquidate is the required operational Policy. Derive Core from Liquidate and require Lens.core() to match. Core readiness is enforced by Liquidate during settlement, without a separate Task activation gate. Lens is a plain constructor-bound helper: verify current Lens ERC165 support and shared Core identity without inventing Kernel membership or enablement. Required settlement/task roles remain separate authorization prerequisites.

Use the same compatibility/readiness predicates in enable and reEnable, following the [shared lifecycle guidance](../../../../.agents/skills/policy-lifecycle/SKILL.md). Readable Kernel mismatches use PolicyDependency_KernelMismatch(Liquidate,expectedKernel,reportedKernel); a zero or incompatible Liquidate target uses BurnerLoansLiquidator_InvalidLiquidationAction(Liquidate); Lens mismatch uses BurnerLoansLiquidator_InvalidLens; a compatible unavailable required service uses PolicyDependency_NotActive(dependency). Preserve own-policy, authorization, controller, payload, grace and guard errors. Revalidate reachable drift without corrupting immutable storage or probing ignored recovery-state getters.

Compatibility errors: readable Liquidate Kernel mismatch → `PolicyDependency_KernelMismatch(Liquidate,expectedKernel,reportedKernel)`; zero or incompatible Liquidate → `BurnerLoansLiquidator_InvalidLiquidationAction(Liquidate)`; Lens/Core mismatch → `BurnerLoansLiquidator_InvalidLens(Lens)`.

## Authorization

Fixed for this table: Core active: true; Core enabled: true; Local enabled: false.

| ID | Caller | Inputs / competing fault | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASK-ENABLE-A01 | ADMIN_ROLE holder | data empty; ROLES initialized; every dependency not varied by the selected table satisfies its concrete hook checks. | `Success` | isEnabled=true; lastTransitionAt=now; Enabled then Transition(caller,true,data,now) | Covered: [test_givenLiquidateReady_whenAdminEnables][test_givenLiquidateReady_whenAdminEnables] |
| BLLIQTASK-ENABLE-A02 | Fuzz caller excluding every ADMIN_ROLE holder | data empty; hook dependencies ready | `ROLES_RequireRole(ADMIN_ROLE)` | Unchanged; no hook executed | Covered: [test_givenDisabled_whenUnauthorizedCallerEnables_reverts][test_givenDisabled_whenUnauthorizedCallerEnables_reverts] |

## Inputs

Fixed for this table: Core active: true; Core enabled: true; Local enabled: false; Accounting / events: Unchanged; no committed lifecycle or token events.

| ID | Caller | Payload | Execution / return | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-ENABLE-I01 | ADMIN_ROLE holder | data nonempty; fuzz length 1..256; seed 0x00, 0x01, ABI-encoded zero and 256 bytes; ROLES initialized; every dependency not varied by the selected table satisfies its concrete hook checks. | `BurnerLoans_InvalidEnablerData()` | Covered: [test_givenDisabled_whenAdminProvidesData_reverts][test_givenDisabled_whenAdminProvidesData_reverts]; [test_whenInvalidEnableDataBoundariesSeeded_reverts][test_whenInvalidEnableDataBoundariesSeeded_reverts] |

## Payload rejection and error precedence

Local enabled=false; initialized ROLES; dependencies compatible; outside settlement except explicit competing-fault rows. The empty payload is already covered by successful transitions. Fuzz nonempty lengths 1..256 with the listed deterministic seeds; the rule rejects every nonzero length, not only this test fixture range.

| ID | Caller | Payload / competing fault | Execution | Effects / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASK-ENABLE-I02 | Fuzz all callers | Nonempty bytes; local enabled=true | `NotDisabled()` | Unchanged; local state rejects before caller/data | Covered: [test_givenAlreadyEnabled_whenAnyCallerEnables_reverts][test_givenAlreadyEnabled_whenAnyCallerEnables_reverts] |
| BLLIQTASK-ENABLE-I03 | Fuzz callers excluding every ADMIN_ROLE holder | Nonempty bytes; local enabled=false | `ROLES_RequireRole(ADMIN_ROLE)` | Unchanged; authorization rejects before data | Covered: [test_givenDisabled_whenUnauthorizedCallerEnables_reverts][test_givenDisabled_whenUnauthorizedCallerEnables_reverts] |

## Shared assertions

Construct only reachable dependency drift: deactivation/local disable/migration after successful binding. Restoration then retry proves recovery, not only initial failure. Getter assertions include exact enabled/timestamp/grace values. Task has no settlement-session guard in its lifecycle hooks. Core guards are enforced by the operations that consume Core.

Co-located API assertions: `isEnabled`, `lastTransitionAt`, `gracePeriod`. These must be asserted independently of the action return value.

## Local transition state

| ID | Caller | Local active | Local enabled | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-ENABLE-L01 | Fuzz all callers | Fuzz false/true | true | NotDisabled() | Unchanged; local transition state rejects before caller, payload and hooks | Covered: [test_givenAlreadyEnabled_whenAnyCallerEnables_reverts][test_givenAlreadyEnabled_whenAnyCallerEnables_reverts] |

## Dependency lifecycle

For policy-service dependencies, active means membership in this consumer’s Kernel via `kernel.isPolicyActive(dependency)`, separately from a matching reported kernel(). Inactive-dependency cases retain a matching reported Kernel to prove that self-reporting alone cannot pass. A bound action or helper must report the consumer’s expected Core through core(); shared services such as DepositManager have no invented Core binding. Constructor identity binding may precede activation.

Local enabled=false; data=0x; ROLES initialized. Liquidate must be active/enabled. Liquidate must report this Kernel, and Lens must report the same Core as Liquidate. Task validates Core interface compatibility at construction and activation; Liquidate owns Core Kernel and operational-readiness checks. Core has no independent Task lifecycle gate. LiquidatorTask must be Kernel-active. Change only the condition named in each row. All dependencies except the one named in each row retain those explicit defaults. Local state/time and authorization are fixed above; activity and enablement are independent columns.

| ID | Caller | Dependency | Dependency active | Dependency enabled | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-ENABLE-D02 | ADMIN_ROLE holder | Liquidate | false | true | PolicyDependency_NotActive(Liquidate) | Exact local transition/events on success; revert leaves state unchanged and commits no logs | Covered: [test][test_givenLiquidateInactiveOrDisabled_whenEnabled_reverts] |
| BLLIQTASK-ENABLE-D05 | ADMIN_ROLE holder | Liquidate | false | false | PolicyDependency_NotActive(Liquidate) | Exact local transition/events on success; revert leaves state unchanged and commits no logs | Covered: [test][test_givenLiquidateInactiveOrDisabled_whenEnabled_reverts] |
| BLLIQTASK-ENABLE-D06 | ADMIN_ROLE holder | Liquidate | true | false | PolicyDependency_NotActive(Liquidate) | Unchanged; no logs | Covered: [test][test_givenLiquidateInactiveOrDisabled_whenEnabled_reverts] |

Retired IDs: BLLIQTASK-ENABLE-D01, BLLIQTASK-ENABLE-D03, BLLIQTASK-ENABLE-D04. Core lifecycle does not gate Task activation; P10 proves that independence. Task validates Core interface compatibility alongside Liquidate readiness/Kernel and the Lens/Core binding.

Retired ID: BLLIQTASK-ENABLE-D07. Core interface compatibility is covered by D12-D14. Core Kernel validation remains owned by Liquidate.

## Dependency compatibility

Local active=true; local enabled=false; initialized ROLES; all operational dependencies active/enabled; data=0x for enable, valid grace/history for reEnable. Vary one binding fault at a time. Validate these bindings directly; no additional registry or validator contract is needed.

| ID | Caller | Binding fault | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASK-ENABLE-D08 | ADMIN_ROLE holder | Liquidate Kernel differs | PolicyDependency_KernelMismatch(Liquidate,expectedKernel,reportedKernel) | Unchanged; no committed transition/logs | Covered: [test][test_givenKernelDrift_whenEnabled_reverts] |
| BLLIQTASK-ENABLE-D09 | ADMIN_ROLE holder | Lens reports a Core different from Liquidate.core() | BurnerLoansLiquidator_InvalidLens(Lens) | Unchanged; no committed transition/logs | Covered: [test][test_givenLensCoreDrift_whenEnabled_reverts] |

## Local activity

Local enabled=false; data=0x; ROLES initialized. Liquidate must be active/enabled. Liquidate must report this Kernel, and Lens must report the same Core as Liquidate. Task validates Core interface compatibility at construction and activation; Liquidate owns Core Kernel and operational-readiness checks. Core has no independent Task lifecycle gate. LiquidatorTask must be Kernel-active. Change only the condition named in each row. Own policy activity is required; the concrete hook checks local activity.

| ID | Caller | Local active | Local enabled | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-ENABLE-L02 | ADMIN_ROLE holder | false | false | BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask) | Unchanged; no activation, timestamp change or committed logs | Covered: [test_givenInactiveAndDisabled_whenAdminEnables_reverts][test_givenInactiveAndDisabled_whenAdminEnables_reverts] |

## Never-activated policy

Use the actual constructor and never call configureDependencies or Kernel ActivatePolicy. Other bound contracts remain valid. data=0x. Match exact empty revert bytes for enable: an unset ROLES pointer cannot provide a boolean role result, so there is no custom-error selector to match. This table tests admission precedence without assuming that a requested role is readable through this policy.

| ID | Caller | Local active | Local enabled | Cached ROLES | lastTransitionAt | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-ENABLE-L03 | Fuzz all callers | false | false | 0 | 0 | Empty revert data from the unset ROLES dependency call; no decoded role result | No lifecycle/accounting change or committed logs | Covered: [test_givenNeverActivated_whenAnyCallerEnables_reverts][test_givenNeverActivated_whenAnyCallerEnables_reverts] |

## Test organization

[enable.t.sol](./enable.t.sol) uses the shared Kernel/ROLES fixture with controlled dependency responses.

## Core compatibility revalidation

The same compatibility predicate runs at construction, enable and reEnable. The consumer is active and paused, its caller is ADMIN, and all other prerequisites pass. Core Kernel metadata, membership and local enablement are not admission requirements here.

| ID | Fault or state | Result | Effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-ENABLE-D12 | Core lacks IBurnerLoansCore | BurnerLoansLiquidatorTask_InvalidCore(Core) | Remain paused; timestamp unchanged; restoring the interface permits retry | Covered: [test][test_givenMissingCoreInterface_whenActivated_reverts] |
| BLLIQTASK-ENABLE-D13 | Core interface probe reverts | BurnerLoansLiquidatorTask_InvalidCore(Core) | Remain paused; timestamp unchanged; restoring the interface permits retry | Covered: [test][test_givenRevertingCoreInterface_whenActivated_reverts] |
| BLLIQTASK-ENABLE-D14 | Core interface probe returns short data | BurnerLoansLiquidatorTask_InvalidCore(Core) | Remain paused; timestamp unchanged; restoring the interface permits retry | Covered: [test][test_givenMalformedCoreInterface_whenActivated_reverts] |
| BLLIQTASK-ENABLE-P10 | Compatible Core; active/enabled flags independently false/true; all four seeded | Success | Consumer becomes enabled | Covered: [test][test_givenCoreLifecycle_whenActivated]; [seeds][test_whenCoreLifecycleStatesSeeded_thenActivated] |

## Read failures and guard precedence

Local active=true, initialized ROLES and disabled state; authorized ADMIN, empty enable payload. Bindings are checked before Liquidate readiness. Liquidate.core()/Lens.core()/Liquidate.isEnabled() are direct ABI calls in the current implementation: custom reverts propagate, and malformed return data causes an ABI decode revert. Record this observed behavior separately from the shared policy-lifecycle guidance, which prefers consumer-owned errors for invalid metadata; this scenario review does not change the contract. Kernel migration and service pauses are reachable production drift. Faults in immutable core() bindings or fixed-code metadata require a mutable test double or defensive harness; do not describe them as ordinary production transitions.

| ID | Caller | Condition / domain | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-ENABLE-D15 | Authorized caller defined above | Liquidate kernel() reverts or returns malformed address data | PolicyDependency_InvalidDependency(Liquidate); no local transition | Covered: [test_givenUnreadableLiquidateKernel_whenAdminEnables_reverts][test_givenUnreadableLiquidateKernel_whenAdminEnables_reverts] |
| BLLIQTASK-ENABLE-T01 | Authorized caller defined above | Liquidate.core() getter reverts with a fixed custom error | Exact dependency error; disabled state/timestamp/accounting unchanged | Covered: [test_givenDependencyReadReverts_whenAdminEnables_thenExactErrorPropagates][test_givenDependencyReadReverts_whenAdminEnables_thenExactErrorPropagates] |
| BLLIQTASK-ENABLE-T02 | Authorized caller defined above | Lens.core() getter reverts with a fixed custom error | Exact dependency error; no transition | Covered: [test_givenDependencyReadReverts_whenAdminEnables_thenExactErrorPropagates][test_givenDependencyReadReverts_whenAdminEnables_thenExactErrorPropagates] |
| BLLIQTASK-ENABLE-T03 | Authorized caller defined above | Liquidate active in intended Kernel; isEnabled() getter reverts | Exact dependency error; no transition | Covered: [test_givenDependencyReadReverts_whenAdminEnables_thenExactErrorPropagates][test_givenDependencyReadReverts_whenAdminEnables_thenExactErrorPropagates] |
| BLLIQTASK-ENABLE-T04 | Authorized caller defined above | Liquidate inactive; isEnabled() configured to fail | PolicyDependency_NotActive(Liquidate); short-circuit avoids enabled getter | Covered: [test_givenInactiveLiquidate_whenAdminEnables_thenEnabledGetterIsSkipped][test_givenInactiveLiquidate_whenAdminEnables_thenEnabledGetterIsSkipped] |
| BLLIQTASK-ENABLE-T05 | Authorized caller defined above | Direct core()/isEnabled() read returns short or noncanonical ABI data; vary one reached getter | ABI decode revert with empty data; no transition | Covered: [test_givenMalformedDependencyResponse_whenAdminEnables_reverts][test_givenMalformedDependencyResponse_whenAdminEnables_reverts] |
| BLLIQTASK-ENABLE-D16 | Authorized caller defined above | Readable foreign Liquidate Kernel plus Liquidate inactive/disabled | KernelMismatch before readiness, with exact expected/reported addresses | Covered: [test_givenLiquidateInactiveDisabledAndForeignKernel_whenAdminEnables_thenMismatchWins][test_givenLiquidateInactiveDisabledAndForeignKernel_whenAdminEnables_thenMismatchWins] |

## Payload precedence and unneeded Core reads

Own inactivity is checked inside the enable hook after payload validation. Earlier inherited local-state and ADMIN checks remain first.

| ID | Caller | Condition / domain | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-ENABLE-I04 | ADMIN | Task inactive and disabled; nonempty payload; initialized ROLES | InvalidEnablerData before own-activity/readiness checks | Covered: [test_givenInactiveAndDisabled_whenAdminSuppliesData_thenDataErrorWins][test_givenInactiveAndDisabled_whenAdminSuppliesData_thenDataErrorWins] |
| BLLIQTASK-ENABLE-P11 | ADMIN | Task active and disabled; Liquidate ready; Core kernel()/isEnabled() getters fail | Enable succeeds without Core lifecycle reads; Core ERC165 still required | Covered: [test_givenCoreLifecycleUnreadable_whenEnabled_succeeds][test_givenCoreLifecycleUnreadable_whenEnabled_succeeds] |

## Required discovery capability

| ID | Lens admission | Expected failure and recovery | Test |
| --- | --- | --- | --- |
| BLLIQTASK-ENABLE-D17 | Current IBurnerLoansLens support becomes unavailable after construction | InvalidLens; remain paused with transition time and both cursors unchanged; restored support permits retry | Covered: [test][test_givenLensInterfaceUnavailable_whenActivated_reverts] |

[test_givenAlreadyEnabled_whenAnyCallerEnables_reverts]: ./enable.t.sol#L185
[test_givenCoreLifecycleUnreadable_whenEnabled_succeeds]: ./enable.t.sol#L133
[test_givenCoreLifecycle_whenActivated]: ./enable.t.sol#L440
[test_givenDependencyReadReverts_whenAdminEnables_thenExactErrorPropagates]: ./enable.t.sol#L266
[test_givenDisabled_whenAdminProvidesData_reverts]: ./enable.t.sol#L169
[test_givenDisabled_whenUnauthorizedCallerEnables_reverts]: ./enable.t.sol#L156
[test_givenInactiveAndDisabled_whenAdminEnables_reverts]: ./enable.t.sol#L196
[test_givenInactiveAndDisabled_whenAdminSuppliesData_thenDataErrorWins]: ./enable.t.sol#L209
[test_givenInactiveLiquidate_whenAdminEnables_thenEnabledGetterIsSkipped]: ./enable.t.sol#L283
[test_givenKernelDrift_whenEnabled_reverts]: ./enable.t.sol#L28
[test_givenLensCoreDrift_whenEnabled_reverts]: ./enable.t.sol#L55
[test_givenLensInterfaceUnavailable_whenActivated_reverts]: ./enable.t.sol#L466
[test_givenLiquidateInactiveDisabledAndForeignKernel_whenAdminEnables_thenMismatchWins]: ./enable.t.sol#L320
[test_givenLiquidateInactiveOrDisabled_whenEnabled_reverts]: ./enable.t.sol#L80
[test_givenLiquidateReady_whenAdminEnables]: ./enable.t.sol#L113
[test_givenMalformedCoreInterface_whenActivated_reverts]: ./enable.t.sol#L414
[test_givenMalformedDependencyResponse_whenAdminEnables_reverts]: ./enable.t.sol#L303
[test_givenMissingCoreInterface_whenActivated_reverts]: ./enable.t.sol#L362
[test_givenNeverActivated_whenAnyCallerEnables_reverts]: ./enable.t.sol#L218
[test_givenRevertingCoreInterface_whenActivated_reverts]: ./enable.t.sol#L388
[test_givenUnreadableLiquidateKernel_whenAdminEnables_reverts]: ./enable.t.sol#L238
[test_whenCoreLifecycleStatesSeeded_thenActivated]: ./enable.t.sol#L453
[test_whenInvalidEnableDataBoundariesSeeded_reverts]: ./enable.t.sol#L177
