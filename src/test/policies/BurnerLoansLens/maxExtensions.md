<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Maximum available extension

| ID | Caller | Conditions | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLLENS-MAX-EXTENSIONS-N01 | Any viewer | Two whole terms from stored expiry land at the current horizon | Maximum and expiry agree with settlement. Another term exceeds the horizon. | Covered: [test][test_givenDebtBearingPosition_whenExtendingToHorizon] |
| BLLENS-MAX-EXTENSIONS-P01 | Any viewer | Maturity has passed by one second and position is healthy | Quote three whole terms from the stored expiry to a future timestamp. | Covered: [test][test_givenExpiredLoan_whenQuotingExtension] |
| BLLENS-MAX-EXTENSIONS-N02 | Any viewer | Healthy position, two terms fit the horizon, custody insolvent | Quote two terms and the horizon timestamp. The extension preview rejects them with BurnerLoansCore_Insolvent. | Covered: [test][test_givenInsolventCustody_whenQuotingMaximumExtension] |

[test_givenDebtBearingPosition_whenExtendingToHorizon]: positionLimits.t.sol#L205
[test_givenExpiredLoan_whenQuotingExtension]: positionLimits.t.sol#L228
[test_givenInsolventCustody_whenQuotingMaximumExtension]: positionLimits.t.sol#L239
