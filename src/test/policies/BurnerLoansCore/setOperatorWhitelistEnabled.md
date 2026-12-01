<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Set operator whitelist enforcement

The whitelist starts disabled.

| ID | Caller | State or input | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLCORE-WHITELIST-TOGGLE-P01 | ADMIN or selected Config | Value differs from the stored value | Updates the getter and emits the corresponding event. | Covered: [test][test_whenAuthorizedCallerChangesValue] |
| BLCORE-WHITELIST-TOGGLE-P02 | ADMIN or selected Config | Value equals the stored value | Preserves the stored value without emitting an event. | Covered: [test][test_whenAuthorizedCallerRepeatsValue] |
| BLCORE-WHITELIST-TOGGLE-A01 | Fuzz outside ADMIN and selected Config | Attempt to set the value | Reverts with NotAuthorised and preserves the stored value. | Covered: [test][test_whenUnauthorizedCallerChangesValue_reverts] |

[test_whenAuthorizedCallerChangesValue]: setOperatorWhitelistEnabled.t.sol#L13
[test_whenAuthorizedCallerRepeatsValue]: setOperatorWhitelistEnabled.t.sol#L34
[test_whenUnauthorizedCallerChangesValue_reverts]: setOperatorWhitelistEnabled.t.sol#L54
