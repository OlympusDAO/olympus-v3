<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Quote total principal supported by collateral

The limit applies to total outstanding principal, including existing debt. Lens subtracts that debt to report additional borrowing room.

| ID | Caller | State or input | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLRISK-TOTAL-PRINCIPAL-N01 | Permissionless Lens viewer and borrower execution | Existing debt and a binding collateral health limit | Borrowing the remaining room settles exactly at the total principal limit. One more raw OHM unit fails health. | Covered: [test][test_givenDebtBearingPosition_whenBorrowingAtLimit] |

[test_givenDebtBearingPosition_whenBorrowingAtLimit]: ../BurnerLoansLens/positionLimits.t.sol#L20
