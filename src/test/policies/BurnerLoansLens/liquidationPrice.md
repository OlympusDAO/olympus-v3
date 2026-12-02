<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Liquidation price

The WAD-scaled threshold is denominated in collateral tokens per OHM.

| ID | Caller | Conditions | Expected result | Test |
| --- | --- | --- | --- | --- |
| BLLENS-LIQUIDATION-PRICE-N01 | Any viewer | Market LTV is binding | Threshold uses the first healthy oracle tick. One tick lower fails health. | Covered: [test][test_givenMarketRequirementBinds_whenCollateralCrossesLiquidationPrice] |
| BLLENS-LIQUIDATION-PRICE-N02 | Any viewer | Backing is binding | Threshold uses the first healthy oracle tick. One tick lower fails health. | Covered: [test][test_givenBackingRequirementBinds_whenCollateralCrossesLiquidationPrice] |
| BLLENS-LIQUIDATION-PRICE-P01 | Any viewer | No debt and collateral price is unavailable | Return zero without reading the price. | Covered: [test][test_givenDebtFreePosition_whenPricesAreUnavailable] |

[test_givenMarketRequirementBinds_whenCollateralCrossesLiquidationPrice]: positionLimits.t.sol#L274
[test_givenBackingRequirementBinds_whenCollateralCrossesLiquidationPrice]: positionLimits.t.sol#L284
[test_givenDebtFreePosition_whenPricesAreUnavailable]: positionLimits.t.sol#L311
