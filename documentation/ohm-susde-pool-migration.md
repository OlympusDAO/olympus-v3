<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# OHM/sUSDe pool migration

Olympus completed the PRICE cutover to the Uniswap v3 30 bps OHM/sUSDe pool.
USDe and sUSDe are registered assets, and the new pool has replaced the
OHM/sUSDS pool in OHM price resolution. [Current PRICE configuration](./price.md#assets)

This runbook records the cutover procedure for reference. The pool preparation
and PRICE cutover steps do not need to be repeated. The liquidity preparation,
withdrawal and increase argument files are examples for future liquidity
management, not outstanding migration actions. Use them only if needed and
review their parameters against the current on-chain state.

## Migration constraints

- PriceConfig admits USDe and sUSDe immediately. Updating the OHM feed array
  takes one queued action with a one-day delay and a seven-day execution window.
  Anyone can execute after the delay.
- The new pool needs active liquidity, a live observation cardinality of at
  least 128 for these args, and a successful 1,500-second lookback. All four
  queued OHM feed quotes must satisfy their price bounds when the action executes.
- Keep the OHM/sUSDS position funded until the new feed is active and Heart
  has stored an OHM observation. A drained pool can still return a TWAP.
- After the cutover, withdraw in tranches. The source pool can return mostly
  OHM or mostly sUSDS. Keep the new seed funded through the withdrawal,
  rebalance and mint for each tranche.

Run the commands from the repository root. The selected Safe executes the
proposal with its owners' signatures. `--multisig true` selects the Safe.
Replace `LEDGER_INDEX` with the participating Safe owner's Ledger index.
Simulate with
`--broadcast false`, review the payload and nonce, then repeat with
`--broadcast true` to submit the proposal to the Safe.
[Safe batch signing and submission](../src/scripts/ops/README.md#signing-and-proposing-safe-batches)

## 1. Prepare the existing OHM/sUSDe pool (completed)

Verify the destination pool and both token balance floors in the args.
[Pool preparation example](../src/scripts/ops/batches/args/OhmSusdeLiquidity_Prepare_Example.json)

```sh
./shell/safeBatchV2.sh --contract UniswapV3PositionBatch --function sendActions \
  --chain mainnet --multisig true --ledger LEDGER_INDEX --broadcast false \
  --args src/scripts/ops/batches/args/OhmSusdeLiquidity_Prepare_Example.json
```

The pool must already be deployed and initialized. `assertPoolBalance`
checks this prerequisite and the pool's `token0` and `token1` balances
when the script builds the proposal.
The args require at least 150,000 sUSDe and allow a zero OHM balance. Set each
minimum in that token's base units. The script skips
`increaseObservationCardinalityNext` when the target is already at least 128.

Review the call in the dry run. If active liquidity is below the agreed
depth, arrange liquidity separately before proceeding to the PRICE batch.
A tick-changing swap or an in-range liquidity change in a later block can
activate the expanded observation ring. Let the pool warm, then run the
PRICE batch dry run to check for at least 128 active slots and a successful
1,500-second lookback.

## 2. Admit USDe and sUSDe and queue the OHM cutover (completed)

Refresh the raw feed expectations and bounds. If USDe or sUSDe is already
registered, verify its live configuration before omitting that admission
step. Keep the other steps in their original order.
[PriceConfig args](../src/scripts/ops/batches/args/PriceConfigV2_OhmSusdeReplace.json)

```sh
./shell/safeBatchV2.sh --contract PriceConfigV2Batch --function sendActions \
  --chain mainnet --multisig true --ledger LEDGER_INDEX --broadcast false \
  --args src/scripts/ops/batches/args/PriceConfigV2_OhmSusdeReplace.json
```

When building the proposal, `assertUniswapV3Twap` checks that the pool has
at least 128 active observation slots. The active count can only increase.
The Safe admits USDe and sUSDe, calls the PRICE Uniswap v3 submodule for the
1,500-second OHM/sUSDe TWAP in USD, then queues the OHM update. A reverted
TWAP call prevents the entire Safe batch from taking effect.

The update replaces the OHM/sUSDS TWAP with OHM/sUSDe in the four-feed array.
It retains both OHM/WETH TWAPs, Chainlink OHM/ETH × ETH/USD, the strict 300 bps
strategy, and the 30-day moving-average ring. The dry run previews the action
at maturity and runs three heartbeats on a fork.

Record the decimal `actionId`, `executableAt` and `expiresAt` from the
`TimelockActionQueued` event. Keep both positions funded. The Emergency
Safe must be able to execute a cancellation before `executableAt` if the
new pool or any of the queued feeds becomes unready.

## 3. Execute the cutover (completed)

Save the following as `execute-ohm-susde-cutover.json` and replace the
example ID with the emitted action ID. Execute from `executableAt` through
`expiresAt`. If another account executed the permissionless action, verify
its receipt.

```json
{"functions": [{"name": "executeQueuedAction", "args": {"actionId": "1"}}]}
```

```sh
./shell/safeBatchV2.sh --contract PriceConfigV2Batch --function executeQueuedAction \
  --chain mainnet --multisig true --ledger LEDGER_INDEX --broadcast false \
  --args execute-ohm-susde-cutover.json
```

After execution, confirm the live OHM feed array points to OHM/sUSDe and
that the strategy includes its quote. Wait for the next scheduled
`Heart.beat()` to succeed and advance the stored OHM observation timestamp.
Keep both pools funded while investigating any discrepancy.

### Cancel in a separate Emergency Safe batch

If readiness fails or is unknown before the window opens, prepare a separate
Emergency Safe proposal. Save the following as `cancel-ohm-susde-cutover.json`
and replace the example ID with the emitted action ID.

```json
{"functions": [{"name": "cancelQueuedAction", "args": {"actionId": "1"}}]}
```

```sh
./shell/safeBatchV2.sh --contract PriceConfigV2Batch --function cancelQueuedAction \
  --chain mainnet --multisig true --ledger LEDGER_INDEX --broadcast false \
  --args cancel-ohm-susde-cutover.json
```

Confirm `TimelockActionCancelled` before `executableAt`. A replacement
action starts a fresh notice period. The earlier asset admissions still apply.

## 4. Example: withdraw a tranche

Verify the DAO owns the source position and that it belongs to the retiring
pool. [Withdrawal example](../src/scripts/ops/batches/args/OhmSusdeLiquidity_Withdraw_Example.json)
select NFT 954195 and quote a withdrawal of 50% of its current liquidity,
followed by collection to the DAO Safe. The example uses 100 bps (1%)
slippage. Review the fraction and tolerance before using these args.

```sh
./shell/safeBatchV2.sh --contract UniswapV3PositionBatch --function quote \
  --chain mainnet --multisig true --ledger LEDGER_INDEX --broadcast false \
  --args src/scripts/ops/batches/args/OhmSusdeLiquidity_Withdraw_Example.json
```

The quote logs the current NFT range and liquidity, the requested withdrawal,
principal amounts and minimum token receipts. The collect step logs the
tokens already collectible, including accrued fees. Add these to the quoted
principal to estimate the assets collected in this tranche.

Set `deadline` to a fresh Unix timestamp in seconds, then run the same
command with `--function sendActions`. This simulates the ordered Safe batch
and validates heartbeats. Review the fixed liquidity and minimum amounts
in the proposal. Repeat with `--broadcast true` when approved.

For a one-sided withdrawal, keep a positive minimum on the expected token.
If the position or quote changes before execution, refresh the args.

Confirm the Safe received the OHM and sUSDS and that the old NFT retains
the intended liquidity. The first collect can return accrued fees for the
entire position.

## 5. Example: rebalance OHM and sUSDe in the DAO Safe

Use the withdrawal receipt and actual Safe balances to quote the intended
liquidity addition at the live OHM/sUSDe tick and selected range. Calculate how much OHM
and sUSDe the addition requires. Offset those amounts against the tokens already
available for this tranche.

If the source returns mostly sUSDS, split the collected sUSDS between
sUSDS → OHM and sUSDS → sUSDe according to the two shortfalls. A roughly
equal USD split can fit a position that needs similar value on both sides
when little OHM or sUSDe is available. Use the actual liquidity quote to size
both trades. If the source returns mostly OHM, the main shortfall may be
sUSDe. Fund any remaining shortfall before proposing the liquidity addition.

Choose and verify each route with a fresh on-chain quote or simulation.
Use separate Safe transactions for trades. For large conversions, plan
a TWAP separately for each leg. Set the amount, interval and price limit,
and refresh the quote before proposing each manual clip. For CoW Swap TWAP,
confirm the Safe and trade are supported and check the live per-part minimum
on Ethereum. Verify the actual OHM and sUSDe balances after settlement.
[CoW Swap TWAP guide](https://docs.cow.fi/cow-protocol/tutorials/cow-swap/twap),
[CoW Swap TWAP minimums](https://cow.fi/learn/how-small-can-you-twap-order-minimums-and-costs-on-every-chain)

At Ethereum block 26,534,395, the first half withdrawal collected about
285,845 OHM and 45.390564 sUSDS including fees. The second half collected
about 285,834 OHM and 0.002632 sUSDS in the same-block simulation. Requote
the current position before choosing how much to trade.

## 6. Example: increase or mint liquidity

Requote after the trades have settled using the Safe balances and current tick.
[Increase example](../src/scripts/ops/batches/args/OhmSusdeLiquidity_Increase_Example.json)
select the existing DAO NFT 1414398. The example targets a 50% increase in its
current liquidity with 1% slippage. Choose the percentage or explicit
amounts to suit the settled tranche.

```sh
./shell/safeBatchV2.sh --contract UniswapV3PositionBatch --function quote \
  --chain mainnet --multisig true --ledger LEDGER_INDEX --broadcast false \
  --args src/scripts/ops/batches/args/OhmSusdeLiquidity_Increase_Example.json
```

Review the desired amounts, expected token use, minima and Safe balances.
Set a fresh deadline and run `sendActions` with `--broadcast false` to
simulate. Submit with `--broadcast true` when approved. To create a position
with a different range, use a `mint` step with the pool, canonical token
addresses, fee tier, range and desired amounts or absolute liquidity.
The Safe receives the NFT.

Confirm the Safe owns the destination NFT, its liquidity increased as
intended, and the next scheduled heartbeat stores an OHM observation.

After the first tranche settles, reread the old NFT's remaining liquidity.
Set `liquidityPercent` to 10,000 bps or use the exact remaining `liquidity`.
Refresh the withdrawal minima and deadline, then repeat the withdrawal,
rebalance and liquidity addition for the remainder. Confirm the old NFT has zero
liquidity and verify the next heartbeat after the final liquidity addition.

## Uniswap v3 batch arguments

The batch reads an ordered `actions` array from the `sendActions` entry in
the standard `functions` wrapper. Each action has a string `action` and
its action-specific fields. Set `deadline` alongside `actions` in the
same `args` object. The `quote` entry point reads this same configuration.
All token amounts use raw token units, such as 9 decimals for OHM and 18
for sUSDe. Liquidity is the Uniswap integer liquidity value, independent
of token decimals. Percentages and slippage tolerances use basis points.

| Operation | Required sizing arguments |
| --- | --- |
| `decreaseLiquidity` | `pool`, `tokenId`, and either `liquidity` or `liquidityPercent` |
| `increaseLiquidity` | `pool`, `tokenId`, and either `liquidity`, `liquidityPercent`, or both desired token amounts |
| `mint` | `pool`, `token0`, `token1`, `fee`, `tickLower`, `tickUpper`, and either `liquidity` or both desired token amounts |
| `collect` | `pool` and `tokenId` |

For minting or increasing liquidity with explicit token caps, use
`amount0Desired` and `amount1Desired`. For mint, increase or decrease,
provide either both `amount0Min` and `amount1Min` or `slippageBps`.
`slippageBps` must be less than 10,000. Minima calculated from the quote
round down and mint costs round up in token base units.

For example, `liquidityPercent: 5000` means half the current NFT liquidity
for a decrease and an additional half for an increase. An increase can
exceed 10,000 bps. A decrease cannot. An absolute `liquidity` value is
supported for both, including an empty position when increasing.
The quoted desired token caps and minima are fixed when the Safe proposal
is constructed. The NFT manager calculates the actual minted liquidity
from those caps and the pool price at execution.

The quote entry point accepts an unset or expired deadline. The checked-in
withdraw and increase args have a zero deadline so they require an
explicit fresh deadline before they can generate a proposal. Calculate
percentages from the position at batch construction; if targeting the
remainder of an earlier operation, build a fresh batch after it settles.
Total withdrawals for one NFT in a batch cannot exceed its initial liquidity.
Liquidity additions set the position manager's token allowances to the
reviewed caps, then revoke both allowances after the call.

## Calculate the initial tick (historical reference)

Before admitting the assets, use the live PRICE OHM/USD value, the three
USDe/USD feeds in the PriceConfig args, and `sUSDe.convertToAssets(1e18)`
at one block. Only use a quote when all three USDe feeds are fresh and
within 1% of their median. Compute USD per sUSDe share as USDe/USD times
the USDe per share. Divide OHM/USD by sUSDe/USD to get sUSDe per OHM. Multiply
by `10^9` to convert that human price to the Uniswap token1/token0 ratio
in base units. The initial tick is the largest integer `t` for which
`1.0001^t <= ratio`. The initial tick need not be a multiple of 60. The
position range ticks must be multiples of 60 for the 30 bps pool.

At mainnet block 26,534,204, the OHM price was $15.044045582438114412.
USDe/USD was 0.999811306666666666 and the vault returned 1.261075465496881589
USDe per sUSDe. That gives 11.9317877803 sUSDe per OHM, a base-unit ratio
of 11,931,787,780.33. The ratios at ticks 232036 and 232037 are
11,931,405,726.51 and 11,932,598,867.09, respectively, so the initial tick
for that quote is **232036**.

Run the read-only quote script from the repository root with Bash, Foundry
Cast and `bc`. It uses Foundry's `mainnet` alias, which reads
`ALCHEMY_API_KEY` from the local `.env`. Omit `--block` to quote the latest
block. To use a different archive RPC, set `MAINNET_RPC_URL`.
[Initial-tick script](../shell/quote-ohm-susde-tick.sh)

```sh
bash shell/quote-ohm-susde-tick.sh --block 26534204
```

## PriceConfig arguments reference

Set `actions` in call order in `sendActions.args` within the `functions` wrapper.
Each entry has an `action` string and action-specific fields. Use `addAsset` with a full
asset configuration, `queueUpdateAsset` with `asset`, `params` and `expectations`, or
`queueRemoveAsset` with `asset`. Every queue call gets its own ID and delay.
Use `queueUpdateAsset` to change an asset's feed array. `queueRemoveAsset` queues removal
of the entire asset from PRICE.

Use `assertUniswapV3Twap` with `asset`, `pool`, `minimumObservationCardinality`, and
`observationWindowSeconds`. Place it after any admission needed to price the pool's
quote token and before the queue call it protects.

For standalone calls, place the admission fields under `addAsset.args.assetConfig` or the
update fields under `queueUpdateAsset.args` in the wrapper's `functions` array.

### PRICE feed and strategy objects

Put feed objects in the `feeds` field of an `addAsset` action or in `params.feeds` of a `queueUpdateAsset` action. Put the strategy object in the corresponding `strategy` field. Each named component has `submodule`, `function` and `params`. Use `{}` for a strategy field with no strategy, or when the update leaves the strategy unchanged. For a function with no parameters, use `"params": {}`.

The script checks the function against the submodule and checks the parameter names and types. Feed and strategy functions go in their respective fields.

| `submodule` | `function` | Keys in `params` |
| --- | --- | --- |
| `PRICE.CHAINLINK` | `getOneFeedPrice` | `feed`, `updateThreshold` |
| `PRICE.CHAINLINK` | `getTwoFeedPriceDiv`, `getTwoFeedPriceMul` | `firstFeed`, `firstUpdateThreshold`, `secondFeed`, `secondUpdateThreshold` |
| `PRICE.PYTH` | `getOneFeedPrice` | `pyth`, `priceFeedId`, `updateThreshold`, `maxConfidence` |
| `PRICE.PYTH` | `getTwoFeedPriceDiv`, `getTwoFeedPriceMul` | `firstPyth`, `firstPriceFeedId`, `firstUpdateThreshold`, `firstMaxConfidence`, `secondPyth`, `secondPriceFeedId`, `secondUpdateThreshold`, `secondMaxConfidence`, `outputMaxConfidence` |
| `PRICE.UNIV2` | `getPoolTokenPrice`, `getTokenPrice` | `pool` |
| `PRICE.UNIV3` | `getTokenPrice` | `pool` |
| `PRICE.UNIV3` | `getTokenTWAP` | `pool`, `observationWindowSeconds` |
| `PRICE.BPT` | `getWeightedPoolTokenPrice`, `getStablePoolTokenPrice`, `getTokenPriceFromWeightedPool`, `getTokenPriceFromStablePool` | `pool` |
| `PRICE.ERC4626` | `getPriceFromUnderlying` | None |
| `PRICE.SIMPLESTRATEGY` | `getFirstNonZeroPrice` | None |
| `PRICE.SIMPLESTRATEGY` | `getAveragePrice`, `getMedianPrice` | `revertOnInsufficientCount` |
| `PRICE.SIMPLESTRATEGY` | `getAveragePriceExcludingDeviations`, `getAveragePriceIfDeviation`, `getMedianPriceExcludingDeviations`, `getMedianPriceIfDeviation` | `deviationBps`, `revertOnInsufficientCount` |

## Fork rehearsal

```sh
forge test src/test/modules/PRICE/OhmSusdeMigrationFork.t.sol -vv
```

The pinned rehearsal uses the checked-in preparation and PRICE args with
the deployed DAO Safe, PriceConfig, PRICE, Heart, Ethena vault and Uniswap v3
contracts. It verifies the observation target increase, the admission of
USDe and sUSDe, and the OHM feed replacement at timelock execution. It then
verifies three heartbeats that use the replacement pool. The old liquidity
position stays funded throughout this test.

The rehearsal carries forward external oracle answers and their ages from
the pinned block. Uniswap observations and Heart calls run against fork state.

### Earlier full-withdrawal simulation

An earlier simulation at Ethereum block 26,527,286 moved the DAO's withdrawn OHM into the fork's OHM/sUSDe pool and left the original four OHM feeds configured through four heartbeats. The old pool had zero active liquidity. The new pool was outside the configured feed array during this simulation. Test-funded USDe supplied the new position's quote asset, and the simulation carried forward external oracle answers and their ages from the fork block.

| Time since withdrawal | Old pool quote (USD/OHM) | Aggregate (USD/OHM) |
| --- | ---: | ---: |
| Immediately before and after | 16.826806 | 14.484595 |
| 2 hours, 13 minutes | 16.826965 | 14.487505 |
| 10 hours, 13 minutes | 16.827538 | 14.487505 |
| 18 hours, 13 minutes | 16.828112 | 14.487505 |
| 26 hours, 13 minutes | 16.828685 | 14.487505 |

The old pool kept returning a quote, and the 300 bps strategy excluded it throughout. Each heartbeat stored the three-feed aggregate. Quote movements or failures during a live notice period can change which feeds contribute.

The deployed policy reported support for `ITimelockQueue`, returned false for `ITimelockBatchQueue`, and returned a delay of 86,400 seconds. Each `queueUpdateAsset` call receives its own action ID, even when submitted together in a Safe transaction. One call can replace the entire OHM feed array, including adding the new pool and dropping the old one.
