<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansLiquidatorTask.reEnable coverage plan

Implemented scan binding: read the constructor-bound Lens directly. Core owns no Lens pointer. Lens has no local enabled state or Kernel membership prerequisite; Liquidate is the direct operational Policy dependency. Core is derived from Liquidate and must match Lens.

Source: [reEnable](../../../bases/ReEnabler.sol#L46). Coverage is recorded in the Test column; legacy references alone do not prove the rewritten API.

## Domains and notation

Normalized scenario scope: `BLLIQTASK-REENABLE` identifies this contract/function. State and caller variations belong in table columns; case numbers identify distinct rows.

Required policy lifecycle: reEnable requires the subject policy to be Kernel-active, with disabled local state and valid caller/history. Operational dependencies must be ready and correctly bound; identity references do not inherit operational enablement requirements. Disable remains permitted while Kernel-inactive.

For grace fuzzing, `L=lastTransitionAt>0`, `G=gracePeriod>0`, `D=L+G`. Use compatible setup with `L<=MAX48-G`; fuzz valid now in L..D and expired now in D+1..MAX48 only when D<MAX48. Seed L,D-1,D,D+1,MAX48 where each belongs to the selected outcome. Vary time independently from the configured deadline; no single-boundary test substitutes for interval coverage.

`reEnable()` is parameterless. Successful Transition always carries empty data; there is no bytes argument to validate.

Use the [shared scenario guidance](../../../../.agents/skills/solidity-test-scenarios/SKILL.md) for numeric maxima, identity partitions, exact revert data, rollback and independent expected results.

## Scenario setup

Initialization history matters independently of Kernel membership. Previously Kernel-activated, then deactivated policies retain their cached ROLES address; ROLES.hasRole is a public getter, so deactivation does not by itself prevent caller authorization. In every inactive-success or inactive-hook case below, Kernel activation/configureDependencies has already initialized ROLES. A fresh never-activated policy with configureDependencies never called has ROLES=address(0), local enabled=false and lastTransitionAt=0. It is not equivalent to a deactivated, previously enabled policy. Do not fabricate local enabled=true with ROLES=0 by storage mutation as an ordinary lifecycle fixture.

Fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlap holders; seed each: independently fuzz a nonzero caller and grant ADMIN_ROLE or BURNER_LOANS_ADMIN_ROLE. Guarantee seeds with ADMIN_ROLE only, BURNER_LOANS_ADMIN_ROLE only and both roles; select the role independently from time and dependency inputs. These roles follow the same reEnable behavior, so each equivalent validation/time case has one row. Fuzz permitted callback caller uses a callback contract holding the selected role, with the outer operation initiated by its separately authorized caller.

Liquidate must be active/enabled. Liquidate must report this Kernel, and Lens must report the same Core as Liquidate. Task validates Core interface compatibility at construction and activation; Liquidate owns Core Kernel and operational-readiness checks. Core has no independent Task lifecycle gate. LiquidatorTask must be Kernel-active. ROLES initialized. The permitted caller fuzz family above names every accepted role; unauthorized fuzzing excludes all holders of those roles. Unauthorized fuzzing excludes all holders of the named roles. `deadline=lastTransitionAt+gracePeriod`.

## Dependency validation contract

Constructor-bound Liquidate is the required operational Policy. Derive Core from Liquidate and require Lens.core() to match. Core readiness is enforced by Liquidate during settlement, without a separate Task activation gate. Lens is a plain constructor-bound helper: verify current Lens ERC165 support and shared Core identity without inventing Kernel membership or enablement. Required settlement/task roles remain separate authorization prerequisites.

Use the same compatibility/readiness predicates in enable and reEnable, following the [shared lifecycle guidance](../../../../.agents/skills/policy-lifecycle/SKILL.md). Readable Kernel mismatches use PolicyDependency_KernelMismatch(Liquidate,expectedKernel,reportedKernel); a zero or incompatible Liquidate target uses BurnerLoansLiquidator_InvalidLiquidationAction(Liquidate); Lens mismatch uses BurnerLoansLiquidator_InvalidLens; a compatible unavailable required service uses PolicyDependency_NotActive(dependency). Preserve own-policy, authorization, controller, payload, grace and guard errors. Revalidate reachable drift without corrupting immutable storage or probing ignored recovery-state getters.

Compatibility errors: readable Liquidate Kernel mismatch → `PolicyDependency_KernelMismatch(Liquidate,expectedKernel,reportedKernel)`; zero or incompatible Liquidate → `BurnerLoansLiquidator_InvalidLiquidationAction(Liquidate)`; Lens/Core mismatch → `BurnerLoansLiquidator_InvalidLens(Lens)`.

## Authorization

Fixed for this table: Core active: true; Core enabled: true; Local enabled: false.

| ID | Caller | Inputs / competing fault | Execution / return | Accounting / events | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASK-REENABLE-A01 | Fuzz caller excluding all ADMIN_ROLE and BURNER_LOANS_ADMIN_ROLE holders | lastTransitionAt nonzero; within grace | `NotAuthorised()` | Unchanged | Covered: [test_givenUnauthorizedCaller_reverts][test_givenUnauthorizedCaller_reverts] |
| BLLIQTASK-REENABLE-A02 | Fuzz caller excluding all ADMIN_ROLE and BURNER_LOANS_ADMIN_ROLE holders | lastTransitionAt nonzero; expired grace; one failed dependency | `NotAuthorised()` | Unchanged; authorization before grace/dependency | Covered: [test_givenUnauthorizedCaller_reverts][test_givenUnauthorizedCaller_reverts] |

## Grace deadline overflow

Initialized, locally disabled; otherwise compatible dependencies. Configure G while enabled, disable at L and assert the stored transition timestamp before attempting reEnable. Checked uint48 deadline narrowing is the required behavior: the deadline must fit in uint48. The setter stores a nonzero uint32 duration; the future disable timestamp is not known when it is set.

| ID | Caller | Prior transition L | Grace G | Now | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-REENABLE-N01 | Fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlap holders; seed each | Fuzz MAX48-G+1..MAX48 | Configured G in 1..MAX32; seed1,MAX32 | L | `SafeCastOverflowedUintDowncast(48, uint256(L)+uint256(G))` | Unchanged; no committed transition logs | Covered: [test_givenOverflowingGraceDeadline_whenReEnabled_reverts][test_givenOverflowingGraceDeadline_whenReEnabled_reverts]; [test_whenGraceBoundariesAndPermittedRolesSeeded][test_whenGraceBoundariesAndPermittedRolesSeeded] |

Implemented lifecycle payload rule: calculate D=uint256(L)+uint256(G), then use checked SafeCast narrowing to uint48. If D exceeds MAX48, revert with SafeCastOverflowedUintDowncast(48,D). The product-local \_requireGrace override uses widened addition and checked uint48 narrowing; it leaves shared ReEnabler behavior unchanged. Preserve local enabled state, transition timestamp, configuration and balances; commit no lifecycle events. The duration setter cannot validate an unknown future disable timestamp.

## Shared assertions

Construct only reachable dependency drift: deactivation/local disable/migration after successful binding. Restoration then retry proves recovery, not only initial failure. Getter assertions include exact enabled/timestamp/grace values. Task has no settlement-session guard in its lifecycle hooks. Core guards are enforced by the operations that consume Core.

Co-located API assertions: `isEnabled`, `lastTransitionAt`, `gracePeriod`. These must be asserted independently of the action return value.

## Local transition state

| ID | Caller | Local active | Local enabled | lastTransitionAt | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-REENABLE-L01 | Fuzz all callers | Fuzz false/true | true | Fuzz zero/nonzero | NotDisabled() | Unchanged; before authorization and hook reads | Covered: [test_givenAlreadyEnabled_reverts][test_givenAlreadyEnabled_reverts] |
| BLLIQTASK-REENABLE-L02 | Fuzz all callers | Fuzz false/true | false | 0 | NeverEnabled() | Unchanged; before authorization and hook reads | Covered: [test_givenNeverEnabled_reverts][test_givenNeverEnabled_reverts] |

## Timing and transition history

Local enabled=false; L=lastTransitionAt>0; G=gracePeriod>0; D=L+G<=MAX48. Liquidate must be active/enabled. Liquidate must report this Kernel, and Lens must report the same Core as Liquidate. Task validates Core interface compatibility at construction and activation; Liquidate owns Core Kernel and operational-readiness checks. Core has no independent Task lifecycle gate. LiquidatorTask must be Kernel-active. Core settlement guard is not entered. Seed boundaries through the same case assertions; no now/deadline correlation.

| ID | Caller | Time domain / boundary seeds | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASK-REENABLE-P01 | Fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlap holders; seed each | Independently fuzz L,G with 0<L<=MAX48-G; fuzz now in L..D-1; seed L,D-1 and D=MAX48 | Success | Enabled then Transition(caller,true,0x,now); lastTransitionAt=now | Covered: [test_givenDisabled_whenPermittedCallerReEnablesWithinGrace][test_givenDisabled_whenPermittedCallerReEnablesWithinGrace]; [test_whenGraceBoundariesAndPermittedRolesSeeded][test_whenGraceBoundariesAndPermittedRolesSeeded] |
| BLLIQTASK-REENABLE-P02 | Fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlap holders; seed each | Fuzz compatible L,G; now=D; seed D=MAX48 | Success | Inclusive deadline; exact local transition/events | Covered: [test_givenDisabled_whenPermittedCallerReEnablesWithinGrace][test_givenDisabled_whenPermittedCallerReEnablesWithinGrace]; [test_whenGraceBoundariesAndPermittedRolesSeeded][test_whenGraceBoundariesAndPermittedRolesSeeded] |
| BLLIQTASK-REENABLE-P03 | Fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlap holders; seed each | Fuzz compatible L,G with D<MAX48; fuzz now in D+1..MAX48; seed D+1,MAX48 | GracePeriod_Expired(D) | Unchanged; no committed logs | Covered: [test_givenGracePeriodElapsed_reverts][test_givenGracePeriodElapsed_reverts]; [test_whenGraceBoundariesAndPermittedRolesSeeded][test_whenGraceBoundariesAndPermittedRolesSeeded] |

## Dependency lifecycle

For policy-service dependencies, active means membership in this consumer’s Kernel via `kernel.isPolicyActive(dependency)`, separately from a matching reported kernel(). Inactive-dependency cases retain a matching reported Kernel to prove that self-reporting alone cannot pass. A bound action or helper must report the consumer’s expected Core through core(); shared services such as DepositManager have no invented Core binding. Constructor identity binding may precede activation.

Local enabled=false; prior L>0; independently fuzz a representable valid grace interval. Liquidate must be active/enabled. Liquidate must report this Kernel, and Lens must report the same Core as Liquidate. Task validates Core interface compatibility at construction and activation; Liquidate owns Core Kernel and operational-readiness checks. Core has no independent Task lifecycle gate. LiquidatorTask must be Kernel-active. Fuzz both permitted role classes through every enable prerequisite. All dependencies except the one named in each row retain those explicit defaults. Local state/time and authorization are fixed above; activity and enablement are independent columns.

| ID | Caller | Dependency | Dependency active | Dependency enabled | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-REENABLE-D02 | Fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlap holders; seed each | Liquidate | false | true | PolicyDependency_NotActive(Liquidate) | Exact local transition/events on Success; otherwise Unchanged | Covered: [test][test_givenLiquidateInactiveOrDisabled_whenReEnabled_reverts]; [test][test_givenUnavailableOrDriftedDependency_whenEachPermittedRoleReEnables_reverts] |
| BLLIQTASK-REENABLE-D05 | Fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlap holders; seed each | Liquidate | false | false | PolicyDependency_NotActive(Liquidate) | Exact local transition/events on Success; otherwise Unchanged | Covered: [test][test_givenLiquidateInactiveOrDisabled_whenReEnabled_reverts]; [test][test_givenUnavailableOrDriftedDependency_whenEachPermittedRoleReEnables_reverts] |
| BLLIQTASK-REENABLE-D06 | Fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlap holders; seed each | Liquidate | true | false | PolicyDependency_NotActive(Liquidate) | Unchanged; no logs | Covered: [test][test_givenLiquidateInactiveOrDisabled_whenReEnabled_reverts]; [test][test_givenUnavailableOrDriftedDependency_whenEachPermittedRoleReEnables_reverts] |

Retired IDs: BLLIQTASK-REENABLE-D01, BLLIQTASK-REENABLE-D03, BLLIQTASK-REENABLE-D04. Core lifecycle does not gate Task activation; P10 proves that independence. Task validates Core interface compatibility alongside Liquidate readiness/Kernel and the Lens/Core binding.

Retired ID: BLLIQTASK-REENABLE-D07. Core interface compatibility is covered by D12-D14. Core Kernel validation remains owned by Liquidate.

## Dependency compatibility

Local active=true; local enabled=false; initialized ROLES; all operational dependencies active/enabled; data=0x for enable, valid grace/history for reEnable. Vary one binding fault at a time. Validate these bindings directly; no additional registry or validator contract is needed.

| ID | Caller | Binding fault | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLLIQTASK-REENABLE-D08 | Fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlap holders; seed each | Liquidate Kernel differs | PolicyDependency_KernelMismatch(Liquidate,expectedKernel,reportedKernel) | Unchanged; no committed transition/logs | Covered: [test][test_givenKernelDrift_whenReEnabled_reverts]; [test][test_givenUnavailableOrDriftedDependency_whenEachPermittedRoleReEnables_reverts] |
| BLLIQTASK-REENABLE-D09 | Fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlap holders; seed each | Lens reports a Core different from Liquidate.core() | BurnerLoansLiquidator_InvalidLens(Lens) | Unchanged; no committed transition/logs | Covered: [test][test_givenLensCoreDrift_whenReEnabled_reverts]; [test][test_givenUnavailableOrDriftedDependency_whenEachPermittedRoleReEnables_reverts] |

## Local activity

Local enabled=false; prior L>0; independently fuzz a representable valid grace interval. Liquidate must be active/enabled. Liquidate must report this Kernel, and Lens must report the same Core as Liquidate. Task validates Core interface compatibility at construction and activation; Liquidate owns Core Kernel and operational-readiness checks. Core has no independent Task lifecycle gate. LiquidatorTask must be Kernel-active. Fuzz both permitted role classes through every enable prerequisite. Own policy activity is required; the concrete hook checks local activity.

| ID | Caller | Local active | Local enabled | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-REENABLE-L03 | Fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlap holders; seed each | false | false | BurnerLoans_PolicyNotActive(BurnerLoansLiquidatorTask) | Unchanged; no activation, timestamp change or committed logs | Covered: [test_givenInactiveTask_whenReEnabled_reverts][test_givenInactiveTask_whenReEnabled_reverts] |

## Never-activated policy

Use the actual constructor and never call configureDependencies or Kernel ActivatePolicy. Other bound contracts remain valid. This table tests admission precedence without assuming that a requested role is readable through this policy.

| ID | Caller | Local active | Local enabled | Cached ROLES | lastTransitionAt | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| BLLIQTASK-REENABLE-L04 | Fuzz all callers | false | false | 0 | 0 | `NeverEnabled()` before authorization; no ROLES call | No lifecycle/accounting change or committed logs | Covered: [test_givenNeverEnabled_reverts][test_givenNeverEnabled_reverts] |

## Test organization

[reEnable.t.sol](./reEnable.t.sol) uses the shared Kernel/ROLES fixture with controlled dependency responses.

## Core compatibility revalidation

The same compatibility predicate runs at construction, enable and reEnable. The consumer is active and paused, its caller is ADMIN, and all other prerequisites pass. Core Kernel metadata, membership and local enablement are not admission requirements here.

| ID | Fault or state | Result | Effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-REENABLE-D12 | Core lacks IBurnerLoansCore | BurnerLoansLiquidatorTask_InvalidCore(Core) | Remain paused; timestamp unchanged; restoring the interface permits retry | Covered: [test][test_givenMissingCoreInterface_whenActivated_reverts] |
| BLLIQTASK-REENABLE-D13 | Core interface probe reverts | BurnerLoansLiquidatorTask_InvalidCore(Core) | Remain paused; timestamp unchanged; restoring the interface permits retry | Covered: [test][test_givenRevertingCoreInterface_whenActivated_reverts] |
| BLLIQTASK-REENABLE-D14 | Core interface probe returns short data | BurnerLoansLiquidatorTask_InvalidCore(Core) | Remain paused; timestamp unchanged; restoring the interface permits retry | Covered: [test][test_givenMalformedCoreInterface_whenActivated_reverts] |
| BLLIQTASK-REENABLE-P10 | Compatible Core; active/enabled flags independently false/true; all four seeded | Success | Consumer becomes enabled | Covered: [test][test_givenCoreLifecycle_whenActivated]; [seeds][test_whenCoreLifecycleStatesSeeded_thenActivated] |

## Read failures and guard precedence

Local active=true, initialized nonzero transition history and disabled state; valid inclusive grace; each ADMIN-only, BL-admin-only and overlap caller. Bindings are checked before Liquidate readiness. Liquidate.core()/Lens.core()/Liquidate.isEnabled() are direct ABI calls in the current implementation: custom reverts propagate, and malformed return data causes an ABI decode revert. Record this observed behavior separately from the shared policy-lifecycle guidance, which prefers consumer-owned errors for invalid metadata; this scenario review does not change the contract. Kernel migration and service pauses are reachable production drift. Faults in immutable core() bindings or fixed-code metadata require a mutable test double or defensive harness; do not describe them as ordinary production transitions.

| ID | Caller | Condition / domain | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-REENABLE-D15 | Authorized caller defined above | Liquidate kernel() reverts or returns malformed address data | PolicyDependency_InvalidDependency(Liquidate); no local transition | Covered: [test_givenUnreadableLiquidateKernel_whenReEnabled_reverts][test_givenUnreadableLiquidateKernel_whenReEnabled_reverts] |
| BLLIQTASK-REENABLE-T01 | Authorized caller defined above | Liquidate.core() getter reverts with a fixed custom error | Exact dependency error; disabled state/timestamp/accounting unchanged | Covered: [test_givenDependencyReadReverts_whenReEnabled_thenExactErrorPropagates][test_givenDependencyReadReverts_whenReEnabled_thenExactErrorPropagates] |
| BLLIQTASK-REENABLE-T02 | Authorized caller defined above | Lens.core() getter reverts with a fixed custom error | Exact dependency error; no transition | Covered: [test_givenDependencyReadReverts_whenReEnabled_thenExactErrorPropagates][test_givenDependencyReadReverts_whenReEnabled_thenExactErrorPropagates] |
| BLLIQTASK-REENABLE-T03 | Authorized caller defined above | Liquidate active in intended Kernel; isEnabled() getter reverts | Exact dependency error; no transition | Covered: [test_givenDependencyReadReverts_whenReEnabled_thenExactErrorPropagates][test_givenDependencyReadReverts_whenReEnabled_thenExactErrorPropagates] |
| BLLIQTASK-REENABLE-T04 | Authorized caller defined above | Liquidate inactive; isEnabled() configured to fail | PolicyDependency_NotActive(Liquidate); short-circuit avoids enabled getter | Covered: [test_givenInactiveLiquidate_whenReEnabled_thenEnabledGetterIsSkipped][test_givenInactiveLiquidate_whenReEnabled_thenEnabledGetterIsSkipped] |
| BLLIQTASK-REENABLE-T05 | Authorized caller defined above | Direct core()/isEnabled() read returns short or noncanonical ABI data; vary one reached getter | ABI decode revert with empty data; no transition | Covered: [test_givenMalformedDependencyResponse_whenReEnabled_reverts][test_givenMalformedDependencyResponse_whenReEnabled_reverts] |
| BLLIQTASK-REENABLE-D16 | Authorized caller defined above | Readable foreign Liquidate Kernel plus Liquidate inactive/disabled | KernelMismatch before readiness, with exact expected/reported addresses | Covered: [test_givenKernelDrift_whenReEnabled_reverts][test_givenKernelDrift_whenReEnabled_reverts] |

## Grace precedence and ADMIN recovery

The grace check precedes own activity and dependency readiness. enable remains ADMIN-only and may be used after grace expiry; reEnable does not bypass its grace window.

| ID | Caller | Condition / domain | Execution / effects | Test |
| --- | --- | --- | --- | --- |
| BLLIQTASK-REENABLE-L05 | Fuzz permitted role family | Task inactive; initialized disabled history; now>D; Liquidate also unavailable | GracePeriod_Expired(D) before own-activity/readiness | Covered: [test_givenInactiveTask_whenReEnabled_reverts][test_givenInactiveTask_whenReEnabled_reverts] |
| BLLIQTASK-REENABLE-N02 | Fuzz permitted role family | Deadline addition exceedsMAX48; task inactive and dependency unavailable | SafeCastOverflowedUintDowncast(48,L+G) before own-activity/readiness | Covered: [test_givenOverflowingGraceDeadline_whenReEnabled_reverts][test_givenOverflowingGraceDeadline_whenReEnabled_reverts] |
| BLLIQTASK-REENABLE-P11 | ADMIN | Grace expired after disable; restore dependencies and call enable(0x) | Enable succeeds with exact local transition; delegated BL-admin-only still cannot enable | Covered: [test_givenExpiredGrace_whenAdminEnables_succeeds][test_givenExpiredGrace_whenAdminEnables_succeeds] |
| BLLIQTASK-REENABLE-P12 | Fuzz permitted role family | Representable grace, Liquidate ready; Core lifecycle getters fail | reEnable succeeds without Core lifecycle reads; Core interface compatibility still required | Covered: [test_givenCoreLifecycleUnreadable_whenReEnabled_succeeds][test_givenCoreLifecycleUnreadable_whenReEnabled_succeeds] |

## Required discovery capability

Caller: fuzz ADMIN-only, BURNER_LOANS_ADMIN-only and overlapping-role holders, with each class explicitly seeded.

| ID | Lens admission | Expected failure and recovery | Test |
| --- | --- | --- | --- |
| BLLIQTASK-REENABLE-D17 | Current IBurnerLoansLens support becomes unavailable after construction | InvalidLens; remain paused with transition time and both cursors unchanged; restored support permits retry | Covered: [test][test_givenLensInterfaceUnavailable_whenReEnabled_reverts], [test][test_givenLensInterfaceUnavailable_whenPermittedCallerClassesSeeded_reverts] |

[test_givenAlreadyEnabled_reverts]: ./reEnable.t.sol#L62
[test_givenCoreLifecycleUnreadable_whenReEnabled_succeeds]: ./reEnable.t.sol#L354
[test_givenCoreLifecycle_whenActivated]: ./reEnable.t.sol#L606
[test_givenDependencyReadReverts_whenReEnabled_thenExactErrorPropagates]: ./reEnable.t.sol#L412
[test_givenDisabled_whenPermittedCallerReEnablesWithinGrace]: ./reEnable.t.sol#L109
[test_givenExpiredGrace_whenAdminEnables_succeeds]: ./reEnable.t.sol#L204
[test_givenGracePeriodElapsed_reverts]: ./reEnable.t.sol#L93
[test_givenInactiveLiquidate_whenReEnabled_thenEnabledGetterIsSkipped]: ./reEnable.t.sol#L429
[test_givenInactiveTask_whenReEnabled_reverts]: ./reEnable.t.sol#L177
[test_givenKernelDrift_whenReEnabled_reverts]: ./reEnable.t.sol#L221
[test_givenLensCoreDrift_whenReEnabled_reverts]: ./reEnable.t.sol#L266
[test_givenLensInterfaceUnavailable_whenPermittedCallerClassesSeeded_reverts]: ./reEnable.t.sol#L691
[test_givenLensInterfaceUnavailable_whenReEnabled_reverts]: ./reEnable.t.sol#L632
[test_givenLiquidateInactiveOrDisabled_whenReEnabled_reverts]: ./reEnable.t.sol#L294
[test_givenMalformedCoreInterface_whenActivated_reverts]: ./reEnable.t.sol#L580
[test_givenMalformedDependencyResponse_whenReEnabled_reverts]: ./reEnable.t.sol#L449
[test_givenMissingCoreInterface_whenActivated_reverts]: ./reEnable.t.sol#L528
[test_givenNeverEnabled_reverts]: ./reEnable.t.sol#L39
[test_givenOverflowingGraceDeadline_whenReEnabled_reverts]: ./reEnable.t.sol#L156
[test_givenRevertingCoreInterface_whenActivated_reverts]: ./reEnable.t.sol#L554
[test_givenUnauthorizedCaller_reverts]: ./reEnable.t.sol#L79
[test_givenUnreadableLiquidateKernel_whenReEnabled_reverts]: ./reEnable.t.sol#L382
[test_whenCoreLifecycleStatesSeeded_thenActivated]: ./reEnable.t.sol#L619
[test_whenGraceBoundariesAndPermittedRolesSeeded]: ./reEnable.t.sol#L129
[test_givenUnavailableOrDriftedDependency_whenEachPermittedRoleReEnables_reverts]: ./reEnable.t.sol#L313
