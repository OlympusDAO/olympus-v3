<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Queue a change to operator whitelist enforcement

The typed wrapper queues a boolean change to Config through the same timelock as generic batches. Membership changes use independent keys.

| ID | Caller | State or input | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLCT-WHITELIST-QUEUE-P01 | ADMIN proposer | The switch and two memberships are queued as separate actions | All three actions execute after the delay in either relative order. | Covered: [test][test_whenSwitchAndIndependentMembershipsAreQueued] |
| BLCT-WHITELIST-QUEUE-P02 | ADMIN or BURNER_LOANS_ADMIN proposer and unprivileged executor | Queue only the switch with either setting | Queueing preserves the current flag. Execution after the delay applies the requested flag. | Covered: [test][test_whenOnlySwitchIsQueued] |
| BLCT-WHITELIST-QUEUE-P03 | ADMIN proposer | Another switch change is already pending | Reverts with ConfigKeyPending and leaves the first reservation intact. | Covered: [test][test_givenPendingSwitch_whenAnotherSwitchIsQueued_reverts] |
| BLCT-WHITELIST-QUEUE-A01 | Fuzz caller without either proposer role | Attempt to queue either switch setting | Reverts with NotAuthorised and preserves the next action ID. | Covered: [test][test_whenUnauthorizedCallerQueuesSwitch_reverts] |

[test_whenSwitchAndIndependentMembershipsAreQueued]: operatorWhitelist.t.sol#L82
[test_whenOnlySwitchIsQueued]: operatorWhitelist.t.sol#L102
[test_givenPendingSwitch_whenAnotherSwitchIsQueued_reverts]: operatorWhitelist.t.sol#L141
[test_whenUnauthorizedCallerQueuesSwitch_reverts]: operatorWhitelist.t.sol#L125
