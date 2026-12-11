<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Maximum additional borrowing

| ID | Caller | Conditions | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLLENS-MAX-BORROW-N01 | Any viewer | Backing limits principal | The quote settles at equality. One more raw OHM unit fails final health. | Covered: [test][test_givenDebtBearingPosition_whenBorrowingAtLimit] |
| BLLENS-MAX-BORROW-N02 | Any viewer | Market cap limits borrowing | Quote is one OHM of market headroom and reaches zero after the draw. | Covered: [test][test_givenMarketCapBinds_whenBorrowingAtLimit] |
| BLLENS-MAX-BORROW-N04 | Any viewer | Inventory capacity limits borrowing | Quote is one OHM of inventory headroom and reaches zero after the draw. | Covered: [test][test_givenInventoryCapBinds_whenBorrowingAtLimit] |
| BLLENS-MAX-BORROW-N03 | Any viewer | Cumulative drawn principal is one OHM below the type limit | Quote returns one OHM even though outstanding debt supports more. | Covered: [test][test_givenDebtBearingPosition_whenCumulativeDrawLimitsBorrow] |
| BLLENS-MAX-BORROW-N05 | Any viewer | Healthy position and insolvent collateral custody | The quote reflects health and capacity. The borrow preview rejects it with BurnerLoansCore_Insolvent. | Covered: [test][test_givenInsolventCustody_whenQuotingMaximumBorrow] |

[test_givenDebtBearingPosition_whenBorrowingAtLimit]: positionLimits.t.sol#L20
[test_givenMarketCapBinds_whenBorrowingAtLimit]: positionLimits.t.sol#L44
[test_givenInventoryCapBinds_whenBorrowingAtLimit]: positionLimits.t.sol#L52
[test_givenDebtBearingPosition_whenCumulativeDrawLimitsBorrow]: positionLimits.t.sol#L68
[test_givenInsolventCustody_whenQuotingMaximumBorrow]: positionLimits.t.sol#L89
