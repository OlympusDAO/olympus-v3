<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Reserve bonds

The DAO Safe opens a Bond Protocol fixed-term SDA that accepts a selected reserve token and pays out OHM. The Teller draws OHM from the Safe as each bond sells and escrows it until the claim holder redeems. The Safe receives net quote tokens at purchase. The provided templates select USDe.

## Prepare the launch

Copy the [launch args template](../src/scripts/ops/batches/args/ReserveBondMarketBatch.json) and set the values for the new market. Each batch uses `sendActions` with an ordered `args.actions` array containing named actions and their fields.

| Field | Unit or meaning |
| --- | --- |
| `quoteToken` | Reserve token to accept. Use a nonzero raw address or a chain environment key such as `external.tokens.USDe`. |
| `capacityOhm` | OHM base units with 9 decimals. The placeholder zero prevents an unintended launch until a payout budget is approved. For example, 1,000 OHM is `1000000000000`. |
| `minLaunchSpotQuotePerOhm` | Whole quote tokens per whole OHM in PRICE units with 18 decimals. |
| `backingUsdPerOhm` | Reviewed USD backing per whole OHM in PRICE units with 18 decimals. Replace the illustrative $12 value with the approved backing before launch. |
| `maxDiscountBps` | Hundredths of a percent. 500 means 5%. |
| `marketDurationSeconds` | Time from batch generation to the absolute market conclusion. The 26-hour template gives the Safe up to two hours to sign and execute. |
| `vestingSeconds` | Nominal time from each purchase to redemption. The Teller rounds maturity down to midnight UTC. The template uses eight days so every purchase waits at least seven full days. |
| `depositIntervalSeconds` | Target time between deposits, which the auctioneer uses to size each purchase. The previous Olympus EmissionManager reserve markets used 14,400 seconds, or four hours. |
| `debtBuffer` | Bond Protocol's debt buffer units. 10,000 means 10% and 100,000 means 100%. The previous Olympus EmissionManager reserve markets used 100,000, which allows debt up to twice the initial target. |

The prior [EmissionManager reserve market 557](https://etherscan.io/tx/0x3d604104b1bce23d7d7c081e8b4aa3deef340c83764e1646122239adf7a949bc) was open for one day and used the four-hour deposit interval and 100% debt buffer. The template uses those same pacing settings.

The SDA raises the configured debt buffer to its effective minimum when necessary. This minimum is the greater of the auctioneer's `minDebtBuffer()` and the maximum payout divided by the initial target debt, scaled by 100,000 and rounded down. Review the resulting market's maximum debt before signing.

The script reads `PRICE.getPriceIn(OHM, quoteToken)` before assembling any Safe calls. If PRICE cannot quote the pair or spot is below the launch threshold, the script reverts. The same quote sets the opening price. The floor is the opening price discounted by the configured percentage, rounded up in Bond Protocol's price scale. With spot at 16.00 USDe, the template threshold and discount produce a 16.00 USDe opening price and a 15.20 USDe floor.

The script also reads the USD price of the selected quote token from PRICE and converts the opening price and discounted floor to USD per OHM. Either price below the reviewed backing causes a revert, even if spot satisfies the launch threshold. For example, with $12 backing and USDe at $1, a spot of 12.50 USDe and a 5% discount would produce an $11.875 floor. The backing check rejects this even if the launch threshold permits 12.50 USDe. Reduce the configured discount to keep the floor at or above backing. Both backing and the exchange-rate conversion are generation-time values. Review them again before Safe execution.

Simulate with a reviewed args file and a DAO Safe signer account.

```sh
./shell/safeBatchV2.sh --chain mainnet --contract ReserveBondMarketBatch \
    --function sendActions --multisig true --account <signer-account> \
    --args src/scripts/ops/batches/args/<reviewed-args>.json
```

Review the spot, fixed floor, conclusion, Safe nonce, and OHM allowance before signing. Recheck PRICE, the Safe's Teller allowance, and other live DAO-funded markets sharing that allowance just before execution. The [deployed SDA](https://etherscan.io/address/0x007F7A1cb838A872515c8ebd16bE4b14Ef43a222#readContract) currently reports `minMarketDuration() = 86400` and rejects market creation with less time than that remaining. Use the resulting market ID from the Bond Protocol creation event.

When regenerating an unexecuted launch batch, use `--nonce` with the same Safe nonce as the pending proposal, or cancel the earlier proposal on-chain before using a different nonce. Check that the current Safe nonce and pending proposals permit the replacement.

### Allow time for Safe signatures

The sale opens when the Safe executes. The SDA requires at least 24 hours between execution and the conclusion encoded in the batch. The remaining time must also be at least `depositIntervalSeconds`. With the template's `93600` seconds, a batch generated at noon Monday is scheduled to close at 2 p.m. Tuesday. Executing at noon Monday leaves 26 hours until the scheduled close. Executing at 2 p.m. Monday leaves 24 hours. Generate a fresh batch if the Safe misses that deadline.

## Close the market or stake proceeds

- Use the [close args template](../src/scripts/ops/batches/args/ReserveBondMarketBatch_closeMarket.json) with `--function sendActions`, the executed market ID and its expected quote token. The quote token is an identity check, not an allowance target. Set `revokeUnusedAllowance` to clear unused OHM allowance in the close batch. The script checks for other live DAO-funded markets sharing the Teller before clearing allowance. Repeat that check just before Safe execution. Existing claims remain redeemable.
- Use the [staking args template](../src/scripts/ops/batches/args/ReserveBondMarketBatch_stakeProceeds.json) with `--function sendActions`, an approved `amount` in the quote token's base units, the `quoteToken`, the ERC-4626 `stakingContract` and the share `recipient`. All three addresses accept a nonzero raw address or a chain environment key. The script checks the vault's underlying asset matches the quote token. The vault issues shares directly to the recipient without a separate transfer. The template selects USDe, sUSDe and `olympus.modules.OlympusTreasury`, with a placeholder amount of zero. Review the expected shares before signing.

The actions execute in the order supplied. A close and a staking action can share a batch. Launches and allowance revocations must be submitted in separate batches when more than one action would change the shared OHM Teller allowance. Wait for the first batch to execute before preparing the next one, so the generation-time checks see the updated allowance and live markets.
