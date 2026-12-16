<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Reserve bonds

Use the DAO Safe to open a fixed-term Bond Protocol market. Buyers pay a reserve token and get a claim on OHM. For each purchase, the Teller draws OHM from the Safe and holds it until the claim holder redeems. The Safe gets the net proceeds at purchase. The templates use USDe.

## Pick the V1.0 auctioneer

- **Sepolia** uses `external.olympus-bonds.BondFixedTermAuctioneer`. In the [Bond contracts repo](https://github.com/OlympusDAO/bond-contracts), run `previewRegistration()` and import `deploy/register-sepolia.json` into Safe Transaction Builder. Wait for the Safe to register the [Olympus V1.0 auctioneer](https://sepolia.etherscan.io/address/0x8f0D5B3bD97fd8411E8B646436B10d1d6ad82c6C) before launch. The [initial Sepolia deployment log](https://github.com/OlympusDAO/bond-contracts/commit/f305587059b73316c239383ca593384a6e6ce36c) records the Aggregator and Teller.
- **Mainnet** uses `external.bond-protocol.BondFixedTermAuctioneer`. The [Bond Protocol V1.0 auctioneer](https://etherscan.io/address/0x007F7A1cb838A872515c8ebd16bE4b14Ef43a222#code) is already registered.

## Prepare the launch

Copy the [launch args template](../src/scripts/ops/batches/args/ReserveBondMarketBatch.json) and set the terms for the market. The template uses the chain's auctioneer from `env.json`. To launch on a different V1.0 auctioneer, set `auctioneer` to a nonzero raw address or an environment key. Each batch uses `sendActions` to run the named entries in `args.actions` in order.

The batch encodes the V1.0 payload with an absolute close time. The sale starts when the Safe executes. Time spent signing and executing uses part of the sale window.

| Field | Unit or meaning |
| --- | --- |
| `quoteToken` | Reserve token to accept. Use a nonzero raw address or a chain environment key such as `external.tokens.USDe`. |
| `capacityOhm` | Payout capacity in OHM base units with 9 decimals. Zero blocks launch. Set the approved budget. For example, 1,000 OHM is `1000000000000`. |
| `minLaunchSpotQuotePerOhm` | Whole quote tokens per whole OHM in PRICE units with 18 decimals. |
| `backingUsdPerOhm` | USD backing per whole OHM in PRICE units with 18 decimals. Replace the $12 example with the approved backing before launch. |
| `maxDiscountBps` | Hundredths of a percent. 500 means 5%. |
| `marketDurationSeconds` | Time from batch generation to market close. The template sets 26 hours, which gives the Safe up to two hours to execute while leaving at least 24 hours for the sale. |
| `vestingSeconds` | Time to vest after each purchase, before rounding. The Teller rounds maturity down to midnight UTC. The template sets eight days so every buyer waits at least seven full days. |
| `depositIntervalSeconds` | Target time between deposits. The auctioneer uses it to size each purchase. |
| `debtBuffer` | Buffer in Bond Protocol units. 10,000 means 10%. At 100,000 (100%), debt can reach twice the initial target. |

Previous EmissionManager reserve markets used a four-hour deposit interval (14,400 seconds) and a 100% debt buffer. The template uses both settings. [Market 557](https://etherscan.io/tx/0x3d604104b1bce23d7d7c081e8b4aa3deef340c83764e1646122239adf7a949bc) ran for one day.

The SDA raises the debt buffer if it falls below the market's minimum. To find that minimum, divide the maximum payout by the initial target debt. Multiply by 100,000 and round down. Take the greater of that result and `minDebtBuffer()`. Check the resulting maximum debt before you sign.

### Check spot and backing

Before it builds the Safe calls, the script reads `PRICE.getPriceIn(OHM, quoteToken)`. The script reverts if PRICE cannot quote the pair or if spot is below the launch threshold. Spot sets the opening price. The script applies the discount and rounds the floor up in Bond Protocol's price scale. With spot at 16.00 USDe, the template opens at 16.00 USDe and sets a 15.20 USDe floor.

The script also reads the quote token's USD price from PRICE. It uses that price to convert the opening price and floor to USD per OHM. Both must meet the backing floor, even when spot meets the launch threshold.

Say backing is $12 and USDe trades at $1. At 12.50 USDe per OHM, a 5% discount puts the floor at $11.875. The backing check rejects the launch even if the spot threshold allows 12.50 USDe. Reduce the discount to keep the floor at or above backing. Review backing and the exchange rate again before the Safe executes. The script uses their values when it builds the batch.

### Simulate and submit

Simulate with a reviewed args file and a DAO Safe signer account. Set `--chain` to the chain where you deployed.

```sh
./shell/safeBatchV2.sh --chain mainnet --contract ReserveBondMarketBatch \
    --function sendActions --multisig true --account <signer-account> \
    --args src/scripts/ops/batches/args/<reviewed-args>.json
```

Before you sign, check spot, the fixed floor, the close time, and the Safe nonce. The sale time left at execution must meet both `minMarketDuration()` and `depositIntervalSeconds`. If the Safe misses that window, build a fresh batch. Just before execution, recheck PRICE, the Safe's OHM allowance for the Teller, and any live DAO-funded markets that share it.

After launch, record the market ID from the creation event and the auctioneer address. Each Aggregator issues its own market IDs.

If you rebuild a pending launch, check the Safe nonce and pending proposals first. Pass the pending proposal's nonce with `--nonce`. To use a new nonce, cancel the old proposal on-chain first.

## Close the market or stake proceeds

### Close the market

Use `--function sendActions` with the [close args template](../src/scripts/ops/batches/args/ReserveBondMarketBatch_closeMarket.json). Enter the market ID and expected quote token. If you set `auctioneer` at launch, use the same value to close. The script uses the quote token to check the market's identity.

Set `revokeUnusedAllowance` to clear the unused OHM allowance in the same batch. The script checks for other live DAO-funded markets that share the Teller. Repeat that check just before the Safe executes the batch. Claim holders can still redeem after the close.

### Stake the proceeds

Use `--function sendActions` with the [staking args template](../src/scripts/ops/batches/args/ReserveBondMarketBatch_stakeProceeds.json). Replace the zero `amount` with the approved amount in the quote token's base units. Set `quoteToken`, the ERC-4626 `stakingContract`, and the share `recipient`. Each of those three fields takes a nonzero raw address or a chain environment key.

The script checks that the vault accepts the quote token. The vault issues shares directly to the recipient. The template uses USDe, sUSDe, and `olympus.modules.OlympusTreasury`. Review the expected shares before you sign.

A close and a stake can share a batch. If more than one action changes the OHM allowance for the Teller, put those actions in separate batches. Wait for the first batch to execute before you build the next one. The script reads the live markets and allowance each time it builds a batch.
