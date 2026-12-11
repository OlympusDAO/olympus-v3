<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Set borrower operator membership

Membership is recorded independently of enforcement. Adding an operator requires contract code.

| ID | Caller | State or input | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLCORE-WHITELIST-MEMBER-P01 | ADMIN or selected Config | Value differs from the stored value | Updates the getter and emits the corresponding event. | Covered: [test][test_whenAuthorizedCallerChangesValue] |
| BLCORE-WHITELIST-MEMBER-P02 | ADMIN or selected Config | Value equals the stored value | Preserves the stored value without emitting an event. | Covered: [test][test_whenAuthorizedCallerRepeatsValue] |
| BLCORE-WHITELIST-MEMBER-A01 | Fuzz outside ADMIN and selected Config | Attempt to set the value | Reverts with NotAuthorised and preserves the stored value. | Covered: [test][test_whenUnauthorizedCallerChangesValue_reverts] |
| BLCORE-WHITELIST-MEMBER-P03 | ADMIN | A listed operator loses its code | Removal succeeds and membership becomes false. | Covered: [test][test_givenListedOperatorLosesCode_whenRemoved] |

[test_whenAuthorizedCallerChangesValue]: setOperatorWhitelisted.t.sol#L13
[test_whenAuthorizedCallerRepeatsValue]: setOperatorWhitelisted.t.sol#L34
[test_whenUnauthorizedCallerChangesValue_reverts]: setOperatorWhitelisted.t.sol#L54
[test_givenListedOperatorLosesCode_whenRemoved]: setOperatorWhitelisted.t.sol#L68
