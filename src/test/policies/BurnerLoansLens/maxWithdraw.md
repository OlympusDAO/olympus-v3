<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Maximum collateral withdrawal

`maxWithdraw` quotes the most underlying collateral the position can release while satisfying
its current collateral requirement. For a debt-free position, it returns all credited collateral.
Withdrawal settlement applies the current custody and vault constraints.

| ID | Caller | Conditions | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLLENS-MAX-WITHDRAW-N01 | Any viewer | Backing limits the collateral release | The quote settles at equality. One more raw collateral unit fails final health. | Covered: [test][test_givenDebtBearingPosition_whenWithdrawingAtLimit] |
| BLLENS-MAX-WITHDRAW-N02 | Any viewer | Debt-free position with 2,000 collateral credited and 1,000 redeemable at 1:1 | Quote is 2,000. The vault rejects a full underlying withdrawal and the credit stays at 2,000. | Covered: [test][test_givenVaultRedemptionLimit_whenQuotingUnderlyingWithdrawal] |
| BLLENS-MAX-WITHDRAW-N03 | Any viewer | Debt-bearing position while DepositManager is paused | Quote is 1,875, the difference between 2,000 credited and 125 required. | Covered: [test][test_givenDebtBearingPosition_givenDepositManagerPaused_whenQuotingWithdrawal] |
| BLLENS-MAX-WITHDRAW-N04 | Any viewer | Debt-free position with ERC-4626 share output and a vault redemption cap | Quote is 2,000 underlying units. Settlement transfers all 2,000 shares at the 1:1 rate. | Covered: [test][test_givenVaultRedemptionLimit_whenQuotingShareWithdrawal] |
| BLLENS-MAX-WITHDRAW-N05 | Any viewer | The collateral value is exactly at or below the requirement | Quote is zero. | Covered: [test][test_givenNoExcessCollateral_whenQuotingWithdrawal] |
| BLLENS-MAX-WITHDRAW-P01 | Any viewer | Position has collateral and no debt during a price outage | Quote equals all credited collateral. | Covered: [test][test_givenDebtFreePosition_whenPricesAreUnavailable] |

[test_givenDebtBearingPosition_whenWithdrawingAtLimit]: positionLimits.t.sol#L101
[test_givenVaultRedemptionLimit_whenQuotingUnderlyingWithdrawal]: positionLimits.t.sol#L128
[test_givenDebtBearingPosition_givenDepositManagerPaused_whenQuotingWithdrawal]: positionLimits.t.sol#L174
[test_givenVaultRedemptionLimit_whenQuotingShareWithdrawal]: positionLimits.t.sol#L152
[test_givenNoExcessCollateral_whenQuotingWithdrawal]: positionLimits.t.sol#L190
[test_givenDebtFreePosition_whenPricesAreUnavailable]: positionLimits.t.sol#L311
