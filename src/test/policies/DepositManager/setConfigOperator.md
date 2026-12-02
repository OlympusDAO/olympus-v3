<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# DepositManager.setConfigOperator guard-precedence scenarios

Source: [DepositManager](../../../policies/deposits/DepositManager.sol).

Scope: the own-activity guard regression only. This document does not claim full API, input-boundary, accounting or lifecycle coverage.

| ID | Caller | Local active | Local enabled | Fixture and input domain | Exact result and precedence | Effects | Test |
| --- | --- | --- | --- | --- | --- | --- | --- |
| DM-SET-CONFIG-OPERATOR-L01 | Fixed `ADMIN`, holding `admin` | false | false | Default locally disabled policy, then Kernel-deactivated; asset not configured on DepositManager; Requested operator=`CONFIG_OPERATOR` | `DepositManager_PolicyInactive()` before local enablement, caller and input checks | Revert; no effects of the attempted action commit. | Covered: [test][test_givenInactiveAndDisabled_whenOrdinaryAction_revertsActivityFirst] |

[test_givenInactiveAndDisabled_whenOrdinaryAction_revertsActivityFirst]: ./setConfigOperator.t.sol#L79
