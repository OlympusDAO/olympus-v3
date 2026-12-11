<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# PRICE Configuration

PRICE v1.2 combines several independent quotes to resolve OHM's USD price. It retains the
PRICE v1 interface used by the Operator, YieldRepurchaseFacility and EmissionManager.
[PRICE v1.2 upgrade](./price_v1_upgrade.md)

## Timelock Behaviour

PRICE configuration is split between immediate operational actions and queued configuration actions. The timelock is intended to give governance and emergency operators time to review material changes to live price resolution before they can affect protocol behaviour.

The following actions are queued through `PriceConfigv2` and can only be executed after the current `timelockDelay`:

- `queueRemoveAsset`: removes an approved asset from PRICE.
- `queueUpdateAsset`: updates an approved asset's feeds, strategy or moving-average configuration.
    - When the final configuration uses the moving average, validation uses a synthetic moving-average value derived from the current raw feed observation, in order to allow for re-configuration when the last observation is stale or out of consensus. If the stored value is stale or out of consensus, call `storeObservation(asset)` after updating the asset before consumers rely on CURRENT price reads.
- `queueUpgradeSubmodule`: upgrades an already-installed PRICE submodule.
- `queueExecOnSubmodule`: performs a call on an installed PRICE submodule.
- `queueTimelockDelay`: changes the delay used for newly queued actions.

Queued actions store their action type, proposer, queue timestamp, executable timestamp, expiry timestamp and encoded payload. They are executable by any address after the delay has elapsed and before expiry. This keeps execution permissionless while the delay and emergency cancellation are the authorization boundaries. The emergency role can cancel queued actions before execution; this role is expected to be independent from the roles that can queue PRICE changes.

The following actions are not timelocked:

- `addAsset`: Adding a new asset will not affect existing price resolution paths, so this does not require a timelock.
    - When the final configuration uses the moving average, validation uses a synthetic moving-average value derived from the current raw feed observation. If the stored value is out of consensus, call `storeObservation(asset)` after adding the asset before consumers rely on CURRENT price reads.
- `installSubmodule`: used to install new submodule keycodes. Installing a submodule does not replace an existing live submodule path; replacement is handled by `queueUpgradeSubmodule`.
- `storeObservation` and `storeObservations`: operational maintenance for moving-average data.

## Non-Contract Assets and ERC-7726

The `PriceCache` policy supports non-contract assets in addition to normal ERC-20 addresses. See
[Price Cache](./price_cache.md) for pair validation, snapshot freshness, lifecycle behavior, and
access control. This is relevant for standards such as ERC-7726, which explicitly allows special
asset identifiers such as:

- the ERC-7528 ETH sentinel `0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE`
- ISO-4217 code addresses such as `address(840)` for USD

For contract assets, oracle adapters and factories can read decimals and symbols directly from the token contract. For non-contract assets, that metadata must instead be configured in `PriceCache` via `setNonContractAssetMetadata(asset_, decimals_, symbol_)`.

Unlike ERC-20 metadata, a non-contract asset does not have an intrinsic decimal scale. Its decimal scale is the value currently configured in `PriceCache`. Integrations that use non-contract assets should confirm the active value with `PriceCache.assetDecimals(asset_)`, especially after metadata updates. Morpho-compatible oracles recalculate their scale factor from the active cache decimals when read, so a non-contract asset decimal update changes the scale used by `scaleFactor()` and `price()`.

The required conditions for non-contract asset support are:

1. the asset must be registered in `PRICE` as a non-contract asset, unless it is the configured unit of account
2. the asset must be configured in `PRICE` with a price source
3. the asset must have metadata configured in `PriceCache`

This allows `ERC7726OracleCloneable`, `MorphoOracleFactory`, and `ChainlinkOracleFactory` to support non-contract assets without assuming that the asset implements ERC-20 metadata methods such as `decimals()` or `symbol()`.

## Assets

| Asset | Address | Price Feeds | Strategy | Store MA | Use MA | MA Duration |
| ----- | ------- | ----------- | -------- | -------- | ------ | ----------- |
| USDS | [0xdC0...84F](https://etherscan.io/address/0xdC035D45d973E3EC169d2276DDab16f1e407384F) | [Chainlink USDS-USD](https://etherscan.io/address/0xfF30586cD0F29eD462364C7e81375FC0C71219b1), [Chainlink DAI-USD](https://etherscan.io/address/0xAed0c38402a5d19df6E4c03F4E2DceD6e29c1ee9), [API3 USDS-USD](https://etherscan.io/address/0x6C3C2A615Ea3c592487b3e06ecAF01D9a3181f47) | `getAveragePriceExcludingDeviations()` with 1% price-feed deviation and revert on insufficient price feeds | No | No | 0 |
| sUSDS | [0xa39...fbD](https://etherscan.io/address/0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD) | ERC-4626 vault conversion via USDS | None | No | No | 0 |
| USDe | [0x4c9...6B3](https://etherscan.io/address/0x4c9EDD5852cd905f086C759E8383e09bff1E68B3) | [Chainlink USDe-USD](https://etherscan.io/address/0xa569d910839ae8865da8f8e70fffb0cba869f961), [RedStone USDe-USD](https://etherscan.io/address/0xbc5fbcf58ceaea19d523abc76515b9aefb5cfd58), [API3 USDe-USD](https://etherscan.io/address/0x22a35f4bdd167eaf7cbf0c0dc0c2001071714cc6) | `getAveragePriceExcludingDeviations()` with 1% price-feed deviation and revert on insufficient price feeds | No | No | 0 |
| sUSDe | [0x9D3...497](https://etherscan.io/address/0x9D39A5DE30e57443BfF2A8307A4256c8797A3497) | ERC-4626 vault conversion via USDe | None | No | No | 0 |
| wETH | [0xc02...cc2](https://etherscan.io/address/0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2) | [Chainlink ETH-USD](https://etherscan.io/address/0x5f4eC3Df9cbd43714FE2740f5E3616155c5b8419), [RedStone ETH-USD](https://etherscan.io/address/0x67F6838e58859d612E4ddF04dA396d6DABB66Dc4), [API3 ETH-USD](https://etherscan.io/address/0x5b0cf2b36a65a6BB085D501B971e4c102B9Cd473), [ETH-BTC](https://etherscan.io/address/0xAc559F25B1619171CbC396a50854A3240b6A4e99)x[BTC-USD](https://etherscan.io/address/0xF4030086522a5bEEa4988F8cA5B36dbC97BeE88c) | `getAveragePriceExcludingDeviations()` with 5% price-feed deviation and revert on insufficient price feeds | No | No | 0 |
| OHM | [0x64a...1d5](https://etherscan.io/address/0x64aa3364f17a4d01c6f1751fd97c2bd3d7e7f1d5) | [Uniswap V3 OHM/WETH 30 bps](https://etherscan.io/address/0x88051b0eea095007d3bef21ab287be961f3d8598), [Uniswap V3 OHM/WETH 100 bps](https://etherscan.io/address/0x584eC2562b937C4AC0452184D8d83346382B5D3a), [Chainlink OHM-ETH](https://etherscan.io/address/0x9a72298ae3886221820B1c878d12D872087D3a23) × [Chainlink ETH-USD](https://etherscan.io/address/0x5f4eC3Df9cbd43714FE2740f5E3616155c5b8419), [Uniswap V3 OHM/sUSDe 30 bps](https://etherscan.io/address/0xb7b56800403618dB5a7182aBF5cAca434F61B99F) | `getAveragePriceExcludingDeviations()` with 3% price-feed deviation and revert on insufficient price feeds | Yes | No | 2592000 (30 days) |

### Feed Sources

| Asset | Feed Path | Source | Update Threshold | Observation Window | Max Confidence |
| ----- | --------- | ------ | ---------------- | ------------------ | -------------- |
| USDS | Chainlink USDS-USD | `chainlinkUsdsUsd` | 86,400 sec (24 hours) | N/A | N/A |
| USDS | Chainlink DAI-USD | `chainlinkDaiUsd` | 86,400 sec (24 hours) | N/A | N/A |
| USDS | API3 USDS-USD | `api3UsdsUsd` | 90,000 sec (25 hours) | N/A | N/A |
| sUSDS | ERC-4626 derived from USDS | `getPriceFromUnderlying(sUSDS)` | Uses USDS thresholds | N/A | N/A |
| USDe | Chainlink USDe-USD | `0xa569d910839ae8865da8f8e70fffb0cba869f961` | 86,400 sec (24 hours) | N/A | N/A |
| USDe | RedStone USDe-USD | `0xbc5fbcf58ceaea19d523abc76515b9aefb5cfd58` | 86,400 sec (24 hours) | N/A | N/A |
| USDe | API3 USDe-USD | `0x22a35f4bdd167eaf7cbf0c0dc0c2001071714cc6` | 90,000 sec (25 hours) | N/A | N/A |
| sUSDe | ERC-4626 derived from USDe | `getPriceFromUnderlying(sUSDe)` | Uses USDe thresholds | N/A | N/A |
| wETH | Chainlink ETH-USD | `chainlinkEthUsd` | 3,600 sec (1 hour) | N/A | N/A |
| wETH | RedStone ETH-USD | `redstoneEthUsd` | 86,400 sec (24 hours) | N/A | N/A |
| wETH | API3 ETH-USD | `api3EthUsd` | 90,000 sec (25 hours) | N/A | N/A |
| wETH | Chainlink ETH-BTC leg | `chainlinkEthBtc` | 86,400 sec (24 hours) | N/A | N/A |
| wETH | Chainlink BTC-USD leg | `chainlinkBtcUsd` | 3,600 sec (1 hour) | N/A | N/A |
| OHM | Uniswap V3 OHM/WETH 30 bps | `uniswapOhmWethThirtyBps` | N/A | 1,500 sec (25 min) | N/A |
| OHM | Uniswap V3 OHM/WETH 100 bps | `uniswapOhmWethOneHundredBps` | N/A | 1,500 sec (25 min) | N/A |
| OHM | Chainlink OHM-ETH leg | env `external.chainlink.ohmEthPriceFeed` | 86,400 sec (24 hours) | N/A | N/A |
| OHM | Chainlink ETH-USD leg | `chainlinkEthUsd` | 3,600 sec (1 hour) | N/A | N/A |
| OHM | Uniswap V3 OHM/sUSDe 30 bps | `0xb7b56800403618dB5a7182aBF5cAca434F61B99F` | N/A | 1,500 sec (25 min) | N/A |

USDS, USDe, wETH and OHM use the same strict aggregation strategy with the
thresholds shown in the asset table. The strategy discards zero quotes and
quotes outside the deviation threshold, then averages the remaining values.
The deviation benchmark is the midpoint when exactly two quotes are nonzero
and the median when three or more are nonzero. Price resolution requires at
least two valid quotes and returns the average of the retained quotes.

sUSDS and sUSDe each use one ERC-4626 feed. The feed multiplies the underlying
asset's USD price by the assets per share reported by `convertToAssets`.
The OHM/sUSDe TWAP in turn uses the sUSDe USD price to convert its pool quote
to USD. PRICE stores OHM's 30-day moving average for backwards-compatible
target-price reads. OHM spot price resolution uses the feed quotes.

Before the cutover, Guardian Audits checked OHM/WETH and Chainlink price
divergence when OHM/sUSDS returned zero. The maximum divergence was 183 bps
across 155 samples in blocks 24,831,090–24,877,959. A separate daily review
across 142 samples in blocks 24,000,000–25,021,851 found a maximum of 190 bps.

### Price Feed Configuration Parameters

#### Update Threshold

The **update threshold** is the maximum age of a feed's latest answer. The
Chainlink-compatible submodule rejects older answers. PRICE treats the failed
feed call as a zero quote for aggregation.

| Asset | Feed | Update Threshold |
| ----- | ---- | ---------------- |
| USDS | Chainlink USDS-USD | 86,400 sec (24 hours) |
| USDS | Chainlink DAI-USD | 86,400 sec (24 hours) |
| USDS | API3 USDS-USD | 90,000 sec (25 hours) |
| USDe | Chainlink USDe-USD | 86,400 sec (24 hours) |
| USDe | RedStone USDe-USD | 86,400 sec (24 hours) |
| USDe | API3 USDe-USD | 90,000 sec (25 hours) |
| wETH | Chainlink ETH-USD | 3,600 sec (1 hour) |
| wETH | RedStone ETH-USD | 86,400 sec (24 hours) |
| wETH | API3 ETH-USD | 90,000 sec (25 hours) |
| wETH | Chainlink ETH-BTC leg | 86,400 sec (24 hours) |
| wETH | Chainlink BTC-USD leg | 3,600 sec (1 hour) |
| OHM | Chainlink OHM-ETH leg | 86,400 sec (24 hours) |
| OHM | Chainlink ETH-USD leg | 3,600 sec (1 hour) |

> **IMPORTANT:** API3 feeds are consumed through Chainlink-interface compatible reader proxies. The configured update threshold is 25 hours for feeds with a 24-hour heartbeat. This gives a one-hour grace period for heartbeat updates that land slightly late, while still failing stale feeds promptly if an update is missed. API3 feed operation also requires regular payment to keep the reader proxy active and the feed updating.

#### Observation Window (Uniswap TWAP Only)

The **observation window** is the Uniswap v3 TWAP lookback. The submodule uses
the pool's cumulative ticks at the start and end of the window to compute a
time-weighted tick, then converts that tick to a quote.

| Asset | Feed | Observation Window |
| ----- | ---- | ------------------ |
| OHM | Uniswap V3 OHM/WETH 30 bps | 1,500 sec (25 min) |
| OHM | Uniswap V3 OHM/WETH 100 bps | 1,500 sec (25 min) |
| OHM | Uniswap V3 OHM/sUSDe 30 bps | 1,500 sec (25 min) |

### wETH Price Resolution

```mermaid
sequenceDiagram
    participant Caller
    participant Price as PRICE
    participant Reader as PRICE.CHAINLINK
    participant CL_ETH as Chainlink ETH-USD
    participant RS_ETH as RedStone ETH-USD
    participant API3_ETH as API3 ETH-USD
    participant CL_ETHBTC as Chainlink ETH-BTC
    participant CL_BTCUSD as Chainlink BTC-USD

    Caller->>Price: getPrice(wETH)
    Price->>Reader: getOneFeedPrice(Chainlink)
    Reader->>CL_ETH: latestRoundData()
    CL_ETH-->>Reader: ETH/USD answer
    Reader-->>Price: Validated quote
    Price->>Reader: getOneFeedPrice(RedStone)
    Reader->>RS_ETH: latestRoundData()
    RS_ETH-->>Reader: ETH/USD answer
    Reader-->>Price: Validated quote
    Price->>Reader: getOneFeedPrice(API3)
    Reader->>API3_ETH: latestRoundData()
    API3_ETH-->>Reader: ETH/USD answer
    Reader-->>Price: Validated quote
    Price->>Reader: getTwoFeedPriceMul(ETH/BTC, BTC/USD)
    Reader->>CL_ETHBTC: latestRoundData()
    CL_ETHBTC-->>Reader: ETH/BTC answer
    Reader->>CL_BTCUSD: latestRoundData()
    CL_BTCUSD-->>Reader: BTC/USD answer
    Reader-->>Price: ETH/BTC × BTC/USD

    Note over Price: Average valid quotes with a 5% deviation threshold<br/>Require at least two valid quotes
    Price-->>Caller: WETH/USD
```

### USDe Price Resolution

```mermaid
sequenceDiagram
    participant Caller
    participant Price as PRICE
    participant Reader as PRICE.CHAINLINK
    participant Chainlink as Chainlink USDe/USD
    participant RedStone as RedStone USDe/USD
    participant API3 as API3 USDe/USD
    participant Strategy as PRICE.SIMPLESTRATEGY

    Caller->>Price: getPrice(USDe)
    Price->>Reader: getOneFeedPrice(Chainlink)
    Reader->>Chainlink: latestRoundData()
    Chainlink-->>Reader: USDe/USD answer
    Reader-->>Price: Validated quote
    Price->>Reader: getOneFeedPrice(RedStone)
    Reader->>RedStone: latestRoundData()
    RedStone-->>Reader: USDe/USD answer
    Reader-->>Price: Validated quote
    Price->>Reader: getOneFeedPrice(API3)
    Reader->>API3: latestRoundData()
    API3-->>Reader: USDe/USD answer
    Reader-->>Price: Validated quote

    Price->>Strategy: getAveragePriceExcludingDeviations(quotes, 100 bps)
    Note over Strategy: Exclude zero and outlying quotes<br/>Require at least two valid quotes
    Strategy-->>Price: USDe/USD
    Price-->>Caller: USDe/USD
```

### OHM Price Resolution

See [wETH price resolution](#weth-price-resolution) and
[USDe price resolution](#usde-price-resolution) for the underlying oracle reads.

```mermaid
sequenceDiagram
    participant Caller
    participant Price as PRICE
    participant Uni as PRICE.UNIV3
    participant WethPools as OHM/WETH pools
    participant Reader as PRICE.CHAINLINK
    participant Chainlink as Chainlink OHM/ETH and ETH/USD
    participant SusdePool as OHM/sUSDe 30 bps pool
    participant VaultPrice as PRICE.ERC4626
    participant Vault as sUSDe vault
    participant Strategy as PRICE.SIMPLESTRATEGY

    Caller->>Price: getPrice(OHM)

    loop OHM/WETH pools at 30 bps and 100 bps
        Price->>Uni: getTokenTWAP(OHM, pool, 1,500 seconds)
        Uni->>WethPools: observe([1500, 0])
        WethPools-->>Uni: Cumulative ticks
        Uni->>Price: getPrice(wETH)
        Price-->>Uni: WETH/USD
        Uni-->>Price: OHM/WETH TWAP converted to OHM/USD
    end

    Price->>Reader: getTwoFeedPriceMul(OHM/ETH, ETH/USD)
    Reader->>Chainlink: latestRoundData() on each feed
    Chainlink-->>Reader: OHM/ETH and ETH/USD answers
    Reader-->>Price: OHM/ETH × ETH/USD

    Price->>Uni: getTokenTWAP(OHM, OHM/sUSDe, 1,500 seconds)
    Uni->>SusdePool: observe([1500, 0])
    SusdePool-->>Uni: Cumulative ticks
    Uni->>Price: getPrice(sUSDe)
    Price->>VaultPrice: getPriceFromUnderlying(sUSDe)
    VaultPrice->>Price: getPrice(USDe)
    Price-->>VaultPrice: USDe/USD
    VaultPrice->>Vault: convertToAssets(one share)
    Vault-->>VaultPrice: USDe per sUSDe
    VaultPrice-->>Price: USDe/USD × USDe per sUSDe
    Price-->>Uni: sUSDe/USD
    Uni-->>Price: OHM/sUSDe TWAP converted to OHM/USD

    Price->>Strategy: getAveragePriceExcludingDeviations(quotes, 300 bps)
    Note over Strategy: Exclude zero and outlying quotes<br/>Require at least two valid quotes
    Strategy-->>Price: OHM/USD
    Price-->>Caller: OHM/USD
```

## Change Log

| Date (UTC) | Change |
| ---------- | ------ |
| 2026-12-03 | Documented the OHM/sUSDe configuration. It adds USDe and sUSDe and replaces the OHM/sUSDS TWAP with OHM/sUSDe. [Migration runbook](./ohm-susde-pool-migration.md) |
| 2026-07-14 | Registered USDS, sUSDS, wETH and OHM in PRICE v1.2. The OHM feed set included both OHM/WETH fee tiers, OHM/sUSDS and the Chainlink OHM-ETH × ETH-USD quote. [Configuration transaction](https://etherscan.io/tx/0xa2cbc498e17645382dbff8dff72690d6d08ab3b3fb2cc45467befdf448d93244) |
