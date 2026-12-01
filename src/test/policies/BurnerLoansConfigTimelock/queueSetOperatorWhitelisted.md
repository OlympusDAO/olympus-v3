<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Queue operator membership

| ID | Caller | Conditions | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLCT-OPERATOR-ALLOWED-I01 | ADMIN proposer | Add an address with no code | Queue rejects the invalid operator. | Covered: [test][test_whenOperatorHasNoCode_reverts] |
| BLCT-OPERATOR-ALLOWED-P01 | ADMIN proposer | Removal competes with a queued add for the same operator | Queue rejects the change to the reserved membership. | Covered: [test][test_whenSameOperatorHasPendingChange_reverts] |
| BLCT-OPERATOR-ALLOWED-P02 | ADMIN proposer | A second membership and toggle are pending | Distinct memberships and switch remain independently executable. | Covered: [test][test_whenSwitchAndIndependentMembershipsAreQueued] |
| BLCT-OPERATOR-ALLOWED-A01 | Fuzz caller without either proposer role | Attempt to add or remove a valid operator | Reverts with NotAuthorised and preserves the next action ID. | Covered: [test][test_whenUnauthorizedCallerQueuesMembership_reverts] |

[test_whenOperatorHasNoCode_reverts]: operatorWhitelist.t.sol#L212
[test_whenSameOperatorHasPendingChange_reverts]: operatorWhitelist.t.sol#L201
[test_whenSwitchAndIndependentMembershipsAreQueued]: operatorWhitelist.t.sol#L82
[test_whenUnauthorizedCallerQueuesMembership_reverts]: operatorWhitelist.t.sol#L185
