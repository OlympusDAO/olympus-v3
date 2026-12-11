<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# BurnerLoansPayout.setRevenueDistributor coverage plan

Source: [setRevenueDistributor and validateRevenueDistributor](../../../policies/burnerloans/BurnerLoansPayout.sol).

Scenario scope: `BLCRD`. Distributor address changes are direct ADMIN operations; the config operator and Payout timelock have no replacement authority. Core/Payout settlement guards must be idle. Repair is available in every independent Core/Payout activity/enabled state. `Unchanged` means pointer, flags, balances, reserves, indexes and committed logs unchanged.

## Authorization

Valid distinct distributor. The public validator is permissionless and ignores setter authorization.

| ID | Caller | Execution | Validator | Effects | Test |
| --- | --- | --- | --- | --- | --- |
| BLCRD-A01 | ADMIN_ROLE holder | Success | Success | Pointer and RevenueDistributorSet | Covered: [test_givenValidDistributor_whenSelected_thenOnlyPointerChanges][test_givenValidDistributor_whenSelected_thenOnlyPointerChanges], [test_givenExistingAdmin_whenDistributorSelected_thenOnlyPointerChanges][test_givenExistingAdmin_whenDistributorSelected_thenOnlyPointerChanges] |
| BLCRD-A03 | Fuzz caller excluding every ADMIN holder; seed current config operator, timelock and former operator | ROLES_RequireRole(ADMIN_ROLE) | Same validation as ADMIN | Unchanged | Covered: [test_whenCallerLacksAdmin_thenSetterRejectsAndValidatorPermits][test_whenCallerLacksAdmin_thenSetterRejectsAndValidatorPermits]; [test_givenCurrentAndFormerOperators_whenSelectingDistributor_reverts][test_givenCurrentAndFormerOperators_whenSelectingDistributor_reverts] |

## Lifecycle and repair

Cached ROLES initialized; caller ADMIN; candidate is valid and distinct. Fuzz Core active/enabled independently; neither is a readiness dependency.

| ID | Caller | Local active | Local enabled | Execution | Validator | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- |
| BLCRD-L01 | ADMIN_ROLE holder | true | true | Success | Success | Pointer/event only | Covered: [test_givenValidDistributor_whenSelected_thenOnlyPointerChanges][test_givenValidDistributor_whenSelected_thenOnlyPointerChanges], [test_givenExistingAdmin_whenDistributorSelected_thenOnlyPointerChanges][test_givenExistingAdmin_whenDistributorSelected_thenOnlyPointerChanges] |
| BLCRD-L02 | ADMIN_ROLE holder | true | false | Success | Success | Pointer/event only | Covered: [test_givenValidDistributor_whenSelected_thenOnlyPointerChanges][test_givenValidDistributor_whenSelected_thenOnlyPointerChanges], [test_givenExistingAdmin_whenDistributorSelected_thenOnlyPointerChanges][test_givenExistingAdmin_whenDistributorSelected_thenOnlyPointerChanges] |
| BLCRD-L03 | ADMIN_ROLE holder | false | true | BurnerLoans_PolicyNotActive(Payout) | Success | Unchanged; no committed logs | Covered: [test_givenPayoutInactive_whenCalled_reverts][test_givenPayoutInactive_whenCalled_reverts] |
| BLCRD-L04 | ADMIN_ROLE holder | false | false | BurnerLoans_PolicyNotActive(Payout) | Success | Unchanged; no committed logs | Covered: [test_givenPayoutInactive_whenCalled_reverts][test_givenPayoutInactive_whenCalled_reverts] |

## Candidate validation

Caller ADMIN, candidate distinct; all independent requirements not varied are satisfied. Every failing validator must be called in the same test as the failing setter.

| ID | Caller | Candidate | Execution | Validator | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- |
| BLCRD-I01 | ADMIN_ROLE holder | Nonzero EOA | BurnerLoans_InvalidRevenueDistributor(candidate) | Same error | Unchanged | Covered: [test_whenDistributorEoa_reverts][test_whenDistributorEoa_reverts] |
| BLCRD-I02 | ADMIN_ROLE holder | Deployed; lacks IRevenueDistributor | BurnerLoans_InvalidRevenueDistributor(candidate) | Same error | Unchanged | Covered: [test_givenMissingInterface_whenValidatedAndSelected_reverts][test_givenMissingInterface_whenValidatedAndSelected_reverts] |
| BLCRD-I03 | ADMIN_ROLE holder | ERC165 reverts | BurnerLoans_InvalidRevenueDistributor(candidate) | Same error | Unchanged | Covered: [test_givenRevertingInterface_whenValidatedAndSelected_reverts][test_givenRevertingInterface_whenValidatedAndSelected_reverts] |
| BLCRD-I04 | ADMIN_ROLE holder | ERC165 malformed | BurnerLoans_InvalidRevenueDistributor(candidate) | Same error | Unchanged | Covered: [test_givenMalformedInterface_whenValidatedAndSelected_reverts][test_givenMalformedInterface_whenValidatedAndSelected_reverts] |
| BLCRD-D01 | ADMIN_ROLE holder | Reports another Kernel | PolicyDependency_KernelMismatch(RD,expectedKernel,reportedKernel) | Same error | Unchanged | Covered: [test_givenWrongKernel_whenValidatedAndSelected_reverts][test_givenWrongKernel_whenValidatedAndSelected_reverts] |
| BLCRD-D02 | ADMIN_ROLE holder | Same Kernel; inactive and enabled | PolicyDependency_NotActive(candidate) | Same error | Unchanged | Covered: [test_givenInactiveEnabled_whenValidatedAndSelected_reverts][test_givenInactiveEnabled_whenValidatedAndSelected_reverts] |
| BLCRD-D03 | ADMIN_ROLE holder | Same Kernel; active and disabled | PolicyDependency_NotActive(candidate) | Same error | Unchanged | Covered: [test_givenActivePaused_whenValidatedAndSelected_reverts][test_givenActivePaused_whenValidatedAndSelected_reverts] |
| BLCRD-D04 | ADMIN_ROLE holder | Same Kernel; inactive and disabled | PolicyDependency_NotActive(candidate) | Same error | Unchanged | Covered: [test_givenInactivePaused_whenValidatedAndSelected_reverts][test_givenInactivePaused_whenValidatedAndSelected_reverts] |

## Address and routing transitions

ADMIN caller, idle guards; positive pending obligations may already exist. Routing changes never move funds or erase liabilities.

| ID | Caller | Proposed address | Fee flag | Yield flag | Execution | Validator | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| BLCRD-P01 | ADMIN_ROLE holder | Distinct active/enabled same-Kernel distributor | Fuzz false/true | Fuzz false/true | Success | Success | New pointer/event; pending fees follow new current route on retry | Covered: [test_givenValidDistributor_whenSelected_thenOnlyPointerChanges][test_givenValidDistributor_whenSelected_thenOnlyPointerChanges] ; [test_givenFeeRouting_whenDistributorReplaced][test_givenFeeRouting_whenDistributorReplaced], [test_givenExistingAdmin_whenDistributorSelected_thenOnlyPointerChanges][test_givenExistingAdmin_whenDistributorSelected_thenOnlyPointerChanges] |
| BLCRD-P02 | ADMIN_ROLE holder | Current nonzero valid distributor | Fuzz false/true | Fuzz false/true | BurnerLoans_UnchangedAddress(candidate) before dependency reads | Success | Unchanged | Covered: [test_givenCurrentDistributor_whenSelected_revertsBeforeReadiness][test_givenCurrentDistributor_whenSelected_revertsBeforeReadiness] |
| BLCRD-P03 | ADMIN_ROLE holder | 0, previously nonzero | false | false | Success | BurnerLoans_RevenueDistributorRequired() | Pointer cleared/event; pending buckets preserved | Covered: [test_givenBothFlagsFalse_whenDistributorCleared_thenOnlyPointerChanges][test_givenBothFlagsFalse_whenDistributorCleared_thenOnlyPointerChanges] |
| BLCRD-I05 | ADMIN_ROLE holder | 0, previously nonzero | true | false | BurnerLoans_RevenueDistributorRequired() | Same error | Unchanged | Covered: [test_givenFeeRouting_whenDistributorCleared_reverts][test_givenFeeRouting_whenDistributorCleared_reverts] |
| BLCRD-I06 | ADMIN_ROLE holder | 0, previously nonzero | false | true | BurnerLoans_RevenueDistributorRequired() | Same error | Unchanged | Covered: [test_givenYieldRouting_whenDistributorCleared_reverts][test_givenYieldRouting_whenDistributorCleared_reverts] |
| BLCRD-I07 | ADMIN_ROLE holder | 0, previously nonzero | true | true | BurnerLoans_RevenueDistributorRequired() | Same error | Unchanged | Covered: [test_givenBothRoutes_whenDistributorCleared_reverts][test_givenBothRoutes_whenDistributorCleared_reverts] |
| BLCRD-I08 | ADMIN_ROLE holder | 0, already unset | false | false | BurnerLoans_UnchangedAddress(0) | BurnerLoans_RevenueDistributorRequired() | Unchanged | Covered: [test_givenUnsetDistributor_whenZeroSelected_revertsAsUnchanged][test_givenUnsetDistributor_whenZeroSelected_revertsAsUnchanged] |

## Own activity precedence

| ID | Caller | Local active | Local enabled | Competing fault | Execution | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- |
| BLCRD-L05 | Fuzz unauthorized callers; excludes stored operator and ADMIN identities | false | Fuzz true/false | ROLES calls revert; otherwise valid action | BurnerLoans_PolicyNotActive(Payout) before caller/role reads | Unchanged; no committed logs | Covered: [test_givenPayoutInactiveAndBrokenRoles_whenUnauthorizedCallerActs_thenActivityWins][test_givenPayoutInactiveAndBrokenRoles_whenUnauthorizedCallerActs_thenActivityWins] |

[test_givenActivePaused_whenValidatedAndSelected_reverts]: ./setRevenueDistributor.t.sol#L319
[test_givenBothFlagsFalse_whenDistributorCleared_thenOnlyPointerChanges]: ./setRevenueDistributor.t.sol#L143
[test_givenBothRoutes_whenDistributorCleared_reverts]: ./setRevenueDistributor.t.sol#L174
[test_givenCurrentAndFormerOperators_whenSelectingDistributor_reverts]: ./setRevenueDistributor.t.sol#L99
[test_givenCurrentDistributor_whenSelected_revertsBeforeReadiness]: ./setRevenueDistributor.t.sol#L118
[test_givenFeeRouting_whenDistributorCleared_reverts]: ./setRevenueDistributor.t.sol#L160
[test_givenFeeRouting_whenDistributorReplaced]: ./setRevenueDistributor.t.sol#L56
[test_givenInactiveEnabled_whenValidatedAndSelected_reverts]: ./setRevenueDistributor.t.sol#L303
[test_givenInactivePaused_whenValidatedAndSelected_reverts]: ./setRevenueDistributor.t.sol#L333
[test_givenMalformedInterface_whenValidatedAndSelected_reverts]: ./setRevenueDistributor.t.sol#L268
[test_givenMissingInterface_whenValidatedAndSelected_reverts]: ./setRevenueDistributor.t.sol#L234
[test_givenPayoutInactiveAndBrokenRoles_whenUnauthorizedCallerActs_thenActivityWins]: ./setRevenueDistributor.t.sol#L363
[test_givenPayoutInactive_whenCalled_reverts]: ./setRevenueDistributor.t.sol#L349
[test_givenRevertingInterface_whenValidatedAndSelected_reverts]: ./setRevenueDistributor.t.sol#L251
[test_givenUnsetDistributor_whenZeroSelected_revertsAsUnchanged]: ./setRevenueDistributor.t.sol#L182
[test_givenValidDistributor_whenSelected_thenOnlyPointerChanges]: ./setRevenueDistributor.t.sol#L24
[test_givenWrongKernel_whenValidatedAndSelected_reverts]: ./setRevenueDistributor.t.sol#L285
[test_givenYieldRouting_whenDistributorCleared_reverts]: ./setRevenueDistributor.t.sol#L166
[test_whenCallerLacksAdmin_thenSetterRejectsAndValidatorPermits]: ./setRevenueDistributor.t.sol#L83
[test_whenDistributorEoa_reverts]: ./setRevenueDistributor.t.sol#L112

[test_givenExistingAdmin_whenDistributorSelected_thenOnlyPointerChanges]: setRevenueDistributor.t.sol#L376
