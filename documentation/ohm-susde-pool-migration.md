<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# OHM/sUSDe pool migration

Olympus is moving DAO liquidity from the Uniswap v3 OHM/sUSDS pool to a new
30 bps OHM/sUSDe pool. The same migration adds USDe and sUSDe pricing and
changes which pool feeds the OHM price. [Target PRICE configuration](./price.md#assets)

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

## 1. Seed OHM/sUSDe

Verify the destination price and tick if the pool already exists. For a new
pool, use the [initial tick calculation](#calculate-the-initial-tick). In the
seed args, set the reviewed tick range, amounts, minima and Unix deadline.
OHM uses 9 decimals. sUSDS and sUSDe use 18. Fund the DAO Safe for the seed.
[Seed args](../src/scripts/ops/batches/args/OhmSusdeLiquidity_Seed.json)

```sh
./shell/safeBatchV2.sh --contract UniswapV3PositionBatch --function configure \
  --chain mainnet --multisig true --ledger LEDGER_INDEX --broadcast false \
  --args src/scripts/ops/batches/args/OhmSusdeLiquidity_Seed.json
```

The ordered `createPool`, `increaseObservationCardinalityNext` and `mint`
steps initialize the reviewed pool if needed, set its observation target to
128 and mint to the Safe. Record the seed NFT ID. A tick-changing swap or
in-range liquidity change in a later block can activate the expanded ring.
Wait for the full TWAP lookback and confirm the seed can support the agreed
in-range depth through the first post-cutover heartbeat. The next step's
Safe simulation checks the live TWAP while previewing the feed change.

## 2. Admit USDe and sUSDe and queue the OHM cutover

Refresh the raw feed expectations and bounds. If USDe or sUSDe is already
registered, verify its live configuration before omitting that admission
step. Keep the other steps in their original order.
[PriceConfig args](../src/scripts/ops/batches/args/PriceConfigV2_OhmSusdeReplace.json)

```sh
./shell/safeBatchV2.sh --contract PriceConfigV2Batch --function configure \
  --chain mainnet --multisig true --ledger LEDGER_INDEX --broadcast false \
  --args src/scripts/ops/batches/args/PriceConfigV2_OhmSusdeReplace.json
```

The Safe runs `addAsset` twice, then `queueUpdateAsset` for OHM. The update
replaces the OHM/sUSDS TWAP with OHM/sUSDe in the four-feed array. It retains
both OHM/WETH TWAPs, Chainlink OHM/ETH × ETH/USD, the strict 300 bps strategy,
and the 30-day moving-average ring. The dry run previews the action at
maturity and runs three heartbeats on a fork.

Record the decimal `actionId`, `executableAt` and `expiresAt` from the
`TimelockActionQueued` event. Keep both positions funded. The Emergency
Safe must be able to execute a cancellation before `executableAt` if the
new pool or any of the queued feeds becomes unready.

## 3. Execute the cutover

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

## 4. Withdraw the first tranche

Verify the DAO owns the source position and that it belongs to the retiring
pool. Quote `decreaseLiquidity` and `collect` together to include accrued fees.
Set the NFT ID, withdrawal minima and a fresh Unix deadline. For a
one-sided withdrawal, keep a positive minimum on the expected token.
[Withdrawal args](../src/scripts/ops/batches/args/OhmSusdeLiquidity_Withdraw.json)

Set exactly one of these fields on `decreaseLiquidity`.

- `liquidityPercent` is in basis points. The template uses `5000` for the
  first withdrawal. `10000` withdraws the entire position available when
  the proposal is built. The calculation rounds down.
- `liquidity` specifies an absolute amount. Use a decimal string for the
  full integer.

The script resolves the percentage against the live position when it builds
the proposal and prints the resulting amount. That amount is fixed in the
Safe calldata. Recheck it before execution. If the position changed after
simulation, rebuild the proposal with fresh bounds.

```sh
./shell/safeBatchV2.sh --contract UniswapV3PositionBatch --function configure \
  --chain mainnet --multisig true --ledger LEDGER_INDEX --broadcast false \
  --args src/scripts/ops/batches/args/OhmSusdeLiquidity_Withdraw.json
```

Confirm the Safe received the OHM and sUSDS and that the old NFT retains
the intended liquidity. The first collect can return accrued fees for the
entire position.

## 5. Rebalance OHM and sUSDe in the DAO Safe

Use the withdrawal receipt and actual Safe balances to price the intended
mint at the live OHM/sUSDe tick and selected range. Calculate how much OHM
and sUSDe the mint requires. Offset those amounts against the tokens already
available for this tranche.

If the source returns mostly sUSDS, split the collected sUSDS between
sUSDS → OHM and sUSDS → sUSDe according to the two shortfalls. A roughly
equal USD split can fit a position that needs similar value on both sides
when little OHM or sUSDe is available. Use the actual mint quote to size
both trades. If the source returns mostly OHM, the main shortfall may be
sUSDe. Fund any remaining shortfall before proposing the mint.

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

## 6. Mint the tranche and repeat for the remainder

Requote the mint after the trades have settled. Set the range, desired
amounts, minima and fresh deadline using the Safe balances and current tick. The mint args contain rehearsal values for one tranche.
[Mint args](../src/scripts/ops/batches/args/OhmSusdeLiquidity_Mint.json)

```sh
./shell/safeBatchV2.sh --contract UniswapV3PositionBatch --function configure \
  --chain mainnet --multisig true --ledger LEDGER_INDEX --broadcast false \
  --args src/scripts/ops/batches/args/OhmSusdeLiquidity_Mint.json
```

Confirm the Safe owns the new NFT, the pool has the intended in-range depth
and the next scheduled heartbeat stores an OHM observation.

After the first tranche settles, set `liquidityPercent` to `10000` in the
withdrawal args. Refresh the withdrawal minima and deadline, then repeat
the withdrawal, rebalance and mint. Confirm the old NFT has zero liquidity
and verify the next heartbeat after the final mint.

## Calculate the initial tick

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

Set `steps` in call order. Each entry has `function` and `args`. Use `addAsset` with a full
asset configuration, `queueUpdateAsset` with `asset`, `params` and `expectations`, or
`queueRemoveAsset` with `asset`. Every queue call gets its own ID and delay.
Use `queueUpdateAsset` to change an asset's feed array. `queueRemoveAsset` queues removal
of the entire asset from PRICE.

For standalone calls, place the admission fields under `addAsset.args.assetConfig` or the
update fields under `queueUpdateAsset.args` in the wrapper's `functions` array.

### PRICE feed and strategy objects

Put feed objects in `addAsset.args.feeds` or `queueUpdateAsset.args.params.feeds`. Put the strategy object in the corresponding `strategy` field. Each named component has `submodule`, `function` and `params`. Use `{}` for a strategy field with no strategy, or when the update leaves the strategy unchanged. For a function with no parameters, use `"params": {}`.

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

The pinned rehearsal uses the checked-in args with the deployed DAO Safe,
PriceConfig, PRICE, Heart, Ethena vault and Uniswap v3 contracts. After the
oracle cutover, it withdraws 50% and then 100% of the remaining position.
It executes a separate mint for each tranche using test-funded sUSDe.
The checks cover source liquidity, DAO NFT ownership, sUSDS receipt, mint
allowances and heartbeats after both tranches. The rehearsal carries forward
external oracle answers and their ages from the pinned block. Uniswap
observations and Heart calls run against fork state.

The fork reported $14.519986567606161971 per OHM after the oracle cutover and immediately after the Safe moved the liquidity.

### Full withdrawal before the oracle cutover

A separate rehearsal at Ethereum block 26,527,286 moved the DAO's withdrawn OHM into the fork's OHM/sUSDe pool and left the original four OHM feeds configured through four heartbeats. The old pool had zero active liquidity. The new pool was outside the configured feed array during this test. Test-funded USDe supplied the new position's quote asset, and the test carried forward external oracle answers and their ages from the fork block.

| Time since withdrawal | Old pool quote (USD/OHM) | Aggregate (USD/OHM) |
| --- | ---: | ---: |
| Immediately before and after | 16.826806 | 14.484595 |
| 2 hours, 13 minutes | 16.826965 | 14.487505 |
| 10 hours, 13 minutes | 16.827538 | 14.487505 |
| 18 hours, 13 minutes | 16.828112 | 14.487505 |
| 26 hours, 13 minutes | 16.828685 | 14.487505 |

The old pool kept returning a quote, and the 300 bps strategy excluded it throughout. Each heartbeat stored the three-feed aggregate. Quote movements or failures during a live notice period can change which feeds contribute.

The deployed policy reported support for `ITimelockQueue`, returned false for `ITimelockBatchQueue`, and returned a delay of 86,400 seconds. Each `queueUpdateAsset` call receives its own action ID, even when submitted together in a Safe transaction. One call can replace the entire OHM feed array, including adding the new pool and dropping the old one.
