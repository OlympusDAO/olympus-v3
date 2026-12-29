// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

// Interfaces
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";

/// @title IYieldRepurchaseFacilityV2Write
/// @notice The state-changing surface of the multi-asset Yield Repurchase Facility (YRF)
///         policy.
/// @dev Role restrictions are stated per function. Functions restricted to the
///      configurator are callable only by the configuration policy returned by
///      `configurator()`, and revert while `execute`, `callback`, or `seedCycle` is
///      executing. `execute` is callable only by the task, the periodic task of the Heart
///      returned by `task()`. The facility also implements: `IBondCallback.callback`,
///      restricted to the configured teller; `IEnabler.enable`, restricted to the admin role, and
///      `IEnabler.disable`, restricted to the emergency and admin roles;
///      `IReEnabler.reEnable`, restricted to the yrf_admin role within the grace window
///      after a disable; and `IBasicRescueable.rescue`, restricted to the yrf_admin and
///      admin roles.
///
///      The functions of this interface, `IBondCallback.callback`, `IEnabler.enable`,
///      `IReEnabler.reEnable`, `IGracePeriod.setGracePeriod`, and `IBasicRescueable.rescue`
///      revert with `IYieldRepurchaseFacilityV2_PolicyNotActive` while the facility is not an
///      active policy of its kernel; `IEnabler.disable` stays available in that state and
///      accepts only an empty payload. The facility is not a periodic task of the Heart itself
///      and does not advertise `IPeriodicTask`: a revert of `execute` is handled by the task
///      (`IYieldRepurchaseFacilityV2Task`).
///
///      `execute` runs the per-vault work, the processing of the purchased OHM, and the
///      evaluation of the price gate as isolated steps, each with the gas limit returned by
///      `stepGasLimit`. A step that succeeds is accepted whatever gas it
///      was handed, and a step that fails is skipped with its event. When a step fails that
///      the remaining gas did not cover in full, the call reverts with
///      `IYieldRepurchaseFacilityV2_InsufficientStepGas` and skips nothing.
///
///      A daily cycle opens markets only while its price gate is open: the backing value
///      is non-zero and the OHM price denominated in the backing reserve is non-zero and
///      at or above it. The backing value counts as zero while the backing oracle is not
///      an active policy of the facility's kernel or is disabled, and the purchased OHM
///      then stays accumulated instead of being burned. A daily cycle whose gate is
///      closed emits `PriceGateClosed`. A daily cycle that cannot read one of the prices
///      or the backing value does not know whether the gate is open: it emits
///      `PriceGateEvaluationFailed` and opens no markets either
///      (`IYieldRepurchaseFacilityV2View.evaluatePriceGate`). Neither outcome reverts the
///      call. The gate governs the creation of markets only: a market that is already
///      live stays purchasable until it concludes, 24 hours after its creation. The
///      purchases stop when the facility itself is disabled: `IEnabler.disable` closes
///      the live markets on a best-effort basis, and `IBondCallback.callback` reverts
///      while the facility is disabled or is not an active policy of its kernel. The
///      weekly reset keeps withdrawing the stored yield into the buyback pools while the
///      gate is closed, so the daily markets that follow the reopening are sized from the
///      larger pools.
///
///      Treasury withdrawals. The facility withdraws vault shares from the treasury for the
///      yield of a weekly reset, for the backing of the purchased OHM it burns, and for the
///      seeds of `seedCycle`. The weekly yield cap of a vault bounds the first of the three:
///      one weekly reset withdraws at most the cap for the sum of the stored next yield, the
///      Clearinghouse interest in it included, and the unfunded yield. The sum is cut when it
///      is withdrawn, with `WeeklyYieldCapped`; the excess stays in the treasury and is not
///      carried to a later reset.
///
///      Each of the three withdrawals is compared with the rate snapshot of its vault
///      (`ReserveAsset.lastConversionRate`), the reference the conversions of the vault are
///      checked against:
///      - the share amount the vault reports for the withdrawn amount must not exceed the
///        shares the amount is worth at the snapshot, rounded up
///        (`IYieldRepurchaseFacilityV2_WithdrawalSharesTooHigh`);
///      - the value the vault reports for the withdrawn shares must not be below their value at
///        the snapshot (`IYieldRepurchaseFacilityV2_WithdrawalValueTooLow`).
///
///      Both comparisons allow a tolerance of 0.1% plus two units. A failed comparison skips
///      the weekly reset of the vault with `WeeklyResetSkipped` and the burn with
///      `OhmPurchasesProcessingSkipped`, and reverts `seedCycle` as a whole. The daily cycle of
///      a vault is skipped with `DailyCycleSkipped`, which carries
///      `IYieldRepurchaseFacilityV2_ConversionRateBelowSnapshot`, while the conversion rate of
///      the vault is below the snapshot by more than the same tolerance. A weekly reset is
///      deferred at any rate below the snapshot (see `addAsset`), without a tolerance.
///
///      The gate bounds the opening of a market, not each purchase on it. It is evaluated
///      once per daily cycle, and compares the backing value with the OHM price
///      denominated in the backing reserve before the initial discount is applied. For
///      one OHM a market pays at most `oraclePrice * (1 + maxPricePremium)` of the reserve
///      of its vault. A market of an asset that sells shares pays in vault shares, and its
///      bound is that reserve amount divided by the conversion rate of the vault at the
///      creation of the market. A market opens at the oracle price reduced by the initial
///      discount. The payment has no lower bound: the Bond Protocol SDA auction lowers
///      the payment for one OHM with each purchase, and raises it towards the bound above
///      while no purchase is made. A purchase can therefore pay less than the
///      backing value for one OHM. The burn of the purchased OHM withdraws the backing
///      from the treasury at the value the backing oracle reports at the time of the
///      burn, whatever the purchase paid, and the withdrawn backing vault shares join the
///      buyback pool of the backing vault. For OHM bought on the market of the backing
///      vault, the backing returns to the pool the payment came from, and that pool keeps
///      the difference when the payment was lower. For OHM bought on the market of
///      another vault, the pool of the backing vault receives the whole backing, while
///      the payment left the pool of that other vault. A market is created with the
///      daily bid of its vault as its capacity.
///
///      `IEnabler.enable` and `IReEnabler.reEnable` require a configurator to be set, the
///      backing oracle to advertise `IBackingOracle` and `IEnabler` through ERC165, to report
///      the facility's kernel, and to be an active policy of it and enabled, and the facility
///      to be authorized as a market callback on the bond auctioneer. `IEnabler.enable` takes
///      the snapshots of every enabled vault as well, and reverts with
///      `IYieldRepurchaseFacilityV2_ZeroConversionRate` when one of them reports a zero
///      conversion rate. To restart the facility without that vault, disable it first
///      (`disableAsset`); the backing vault is replaced (`replaceAsset`), or hands its
///      designation to another vault (`setBackingVault`) and is disabled then.
///
///      Clearinghouse interest. The weekly reset of a vault adds one week of interest of the
///      Clearinghouses counted for the reserve of the vault, up to the Clearinghouse yield cap
///      of the vault. The interest is reported by the Clearinghouse interest calculator, which
///      walks the registry of the CHREG module and counts each entry for the reserve its
///      status selects (see `IYieldRepurchaseFacilityV2.ClearinghouseStatus`): a Clearinghouse
///      with the default status for the reserve its `reserve()` names, an included one for the
///      reserve of its inclusion, an excluded one for none. A Clearinghouse counted for a
///      reserve without a registered vault, or for the reserve of a vault with a zero cap,
///      adds nothing and emits nothing.
///
///      The status of a Clearinghouse changes through three functions. Each is rejected with
///      `IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged` when it would leave the
///      status and the reserve of the inclusion as they are:
///
///      | Status      | `includeClearinghouse`   | `excludeClearinghouse` | `resetClearinghouse` |
///      | ----------- | ------------------------ | ---------------------- | -------------------- |
///      | `Default`   | `Included`               | `Excluded`             | rejected             |
///      | `Included`  | `Included`, to another   | `Excluded`             | `Default`            |
///      |             | reserve; rejected for    |                        |                      |
///      |             | the reserve in place     |                        |                      |
///      | `Excluded`  | `Included`               | rejected               | `Default`            |
///
///      `includeClearinghouse` and `resetClearinghouse` are intended to be reachable by the
///      admin role only, and `excludeClearinghouse` by the config operator and the admin role
///      (see `IYieldRepurchaseFacilityV2Config`). An inclusion is also rejected for a
///      Clearinghouse that names a reserve at the time of the call, whichever reserve it names
///      and whatever its status. An included Clearinghouse that names a reserve later stays
///      counted for the reserve of its inclusion, and can be excluded or returned to the
///      default status, with which it is counted for the reserve it names.
interface IYieldRepurchaseFacilityV2Write {
    /// @notice Runs one heart beat of the facility: advances the epoch counter and, every third
    ///         epoch, runs the daily cycle, preceded by the weekly reset when the week ends.
    /// @dev Callable by the task (`IYieldRepurchaseFacilityV2_InvalidCaller`), while the facility
    ///      is an active policy of its kernel (`IYieldRepurchaseFacilityV2_PolicyNotActive`) and
    ///      enabled (`IEnabler.NotEnabled`). While no task is set, no caller is accepted.
    ///
    ///      The failure of a step is skipped with the event of the step. When a step fails that the
    ///      remaining gas did not cover in full, the call reverts with
    ///      `IYieldRepurchaseFacilityV2_InsufficientStepGas`; a call that runs out of gas outside a
    ///      step reverts without data. A call that reverts leaves the epoch counter in place, so
    ///      the next call repeats its work.
    function execute() external;

    /// @notice Registers an ERC4626 vault as a reserve asset, optionally seeding its next
    ///         yield and designating it as the backing vault.
    /// @dev Callable by the configurator. The asset is registered in the enabled state. The
    ///      vault must not be the zero address (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      The share token decimals must equal the reserve decimals, the reserve decimals
    ///      must not exceed 18, the reserve must resolve to a non-zero OHM price through
    ///      the PRICE module, and a vault with asynchronous redemption cannot be designated
    ///      as the backing vault (see `setBackingVault`). The designation is only available
    ///      while no backing vault is designated; replacing an existing designation requires
    ///      `setBackingVault`.
    ///
    ///      The share token of the vault is fixed at registration: the token returned by
    ///      `share()` when the vault advertises ERC7575 through ERC165, which may be a
    ///      contract separate from the vault, and the vault itself otherwise. A zero
    ///      address returned by `asset()` or `share()` is rejected with
    ///      `IYieldRepurchaseFacilityV2_VaultProbeZeroResult`.
    ///
    ///      Every token balance held by the facility belongs to exactly one pool, so the
    ///      registration rejects any token collision: none of the vault, its share
    ///      token, and its reserve may be OHM, neither the vault nor the share token may
    ///      equal the reserve, and none of the three may equal the vault, the share
    ///      token, or the reserve of a registered asset. Vaults that share one share
    ///      token therefore cannot be registered together.
    ///
    ///      The vault class is recognized through ERC165, which an ordinary ERC4626
    ///      vault is not required to implement. A vault that advertises asynchronous
    ///      redemption (ERC7540) is registered with the `asyncRedeem` flag: it must
    ///      also advertise ERC7575 and be registered with `sellShares` set, and its
    ///      shares are valued through `convertToAssets` and `convertToShares`, an
    ///      estimate of the redemption payout. A vault that advertises asynchronous
    ///      deposits (ERC7540) is rejected.
    ///
    ///      The registration probes the vault with one whole share and one whole
    ///      reserve unit: `previewRedeem`, `previewWithdraw`, and `previewDeposit`, or
    ///      `convertToAssets`, `convertToShares`, and `previewDeposit` for a vault with
    ///      asynchronous redemption, must each return a non-zero value. The probes
    ///      reject an address that does not behave as a vault; they do not establish
    ///      that the vault is correct.
    ///
    ///      The facility is designed for vaults whose conversion rate does not decrease.
    ///      The yield projection credits the increase of the rate above the rate snapshot,
    ///      which a weekly reset overwrites with the current rate. A weekly reset at which
    ///      the rate is below the snapshot is deferred for the vault and emits
    ///      `WeeklyResetDeferred`: nothing is withdrawn from the treasury, no yield is
    ///      projected, and the stored next yield, the unfunded yield, and the rate snapshot
    ///      are left unchanged. The stored next yield and the unfunded yield are withdrawn,
    ///      up to the weekly yield cap, by the first weekly reset at which the rate is at or
    ///      above the snapshot, and that reset credits the increase of the rate above the
    ///      snapshot: the recovery of the rate up to the snapshot is not projected as yield.
    ///
    ///      The rate snapshot is also the reference of the treasury withdrawals and of the
    ///      daily cycles of the vault (see the description of this interface): at a rate below
    ///      it by more than the tolerance the daily cycles open no market, and the purchased
    ///      OHM is not burned while the vault is the backing vault. A snapshot taken at a rate
    ///      that is not the right one becomes the reference all the same.
    ///
    ///      While the rate of a vault stays below its snapshot, each weekly reset of the
    ///      vault is deferred. The snapshots of a vault are taken anew, at the rate and the
    ///      protocol balance of that moment, by `disableAsset` followed by `enableAsset`,
    ///      and for the backing vault, which cannot be disabled, by the restart that
    ///      `IEnabler.enable` performs after `IEnabler.disable`. `enableAsset` zeroes the
    ///      stored next yield and the unfunded yield of the vault; the restart refreshes
    ///      the snapshots and zeroes the unfunded yield of every enabled vault, and sets
    ///      their next yields to the seeds of its payload, zero for a vault without a seed.
    ///      A zeroed amount stays in the treasury. The weekly resets that follow credit the
    ///      increase of the rate above the snapshot taken. A zero rate is not taken as a
    ///      snapshot: `enableAsset` and the restart revert with
    ///      `IYieldRepurchaseFacilityV2_ZeroConversionRate`.
    ///
    ///      The snapshot parameters are the baseline of the first yield projection, and
    ///      the seeded next yield is withdrawn into the buyback pool at the first weekly
    ///      reset, up to the weekly yield cap. A rate snapshot above the vault's conversion
    ///      rate at the registration is rejected with
    ///      `IYieldRepurchaseFacilityV2_InitialConversionRateTooHigh`, and a zero one with
    ///      `IYieldRepurchaseFacilityV2_ZeroConversionRate`; a snapshot equal to the rate is
    ///      accepted.
    ///
    ///      The weekly yield cap must be non-zero
    ///      (`IYieldRepurchaseFacilityV2_ZeroWeeklyYieldCap`) and has no upper bound but its
    ///      type; the seeded next yield is not compared with it. The cap is changed through
    ///      `setWeeklyYieldCap`. Emits `AssetAdded`, `NextYieldSet`, and `WeeklyYieldCapSet`,
    ///      and `BackingVaultSet` when the vault is designated as the backing vault.
    /// @param params_ The registration inputs (see `AddAssetParams`).
    function addAsset(IYieldRepurchaseFacilityV2.AddAssetParams calldata params_) external;

    /// @notice Seeds the weekly cycle: sets the epoch counter to the supplied value and
    ///         withdraws each seeded amount from the treasury into its vault's buyback
    ///         pool.
    /// @dev Callable by the admin role, at most once per `enable` restart, only while
    ///      the facility is enabled, and only before the first heart beat of the
    ///      restart: every `enable` opens the seeding window (see `isCycleSeedable`),
    ///      and the seeding or the first beat closes it. The expected call order is
    ///      `enable` first, then `addAsset` for every seeded vault, then this function:
    ///      the restart performed by `enable` refreshes the snapshots and zeroes the
    ///      next yields of the enabled assets that are already registered, erasing their
    ///      `addAsset` seeds.
    ///
    ///      The seeded pools fund the daily market cycles remaining in the week (an
    ///      epoch of 18 or later leaves none), and the unspent remainder stays in the
    ///      pool across the following weekly reset. The stored next yields and the yield
    ///      snapshots are not affected. An empty seed array seeds only the epoch and
    ///      emits no event; the seeding stays observable through `isCycleSeedable` and
    ///      `epoch`. A treasury balance that does not cover a seeded amount is reported
    ///      with `FundingShortfall`, and the unfunded remainder is carried (see
    ///      `ReserveAsset.unfundedYield`) and retried at the next weekly reset that is not
    ///      deferred. Emits `BuybackPoolSeeded` per seed.
    ///
    ///      The weekly yield cap of a vault does not bound its seed. It applies to the carried
    ///      remainder, which the weekly reset withdraws together with the stored next yield.
    ///      Each seeded withdrawal is compared with the rate snapshot of its vault, and one
    ///      that fails the comparison reverts the whole call
    ///      (`IYieldRepurchaseFacilityV2_WithdrawalSharesTooHigh`,
    ///      `IYieldRepurchaseFacilityV2_WithdrawalValueTooLow`).
    /// @param epoch_ The epoch counter to resume at, in the range `[0, 21)`.
    /// @param poolSeeds_ The per-vault pool seeds; every seeded vault must be
    ///        registered with an enabled asset, and every seeded amount must be
    ///        non-zero (`IYieldRepurchaseFacilityV2_ZeroAmount`).
    function seedCycle(
        uint48 epoch_,
        IYieldRepurchaseFacilityV2.BuybackPoolSeed[] calldata poolSeeds_
    ) external;

    /// @notice De-registers a disabled vault, closing its live bond market on a
    ///         best-effort basis, transferring the facility's balances of the vault
    ///         shares and its reserve to the treasury, and deleting the per-vault
    ///         configuration and accounting.
    /// @dev Callable by the configurator. The vault must be disabled and must not be the
    ///      backing vault. A vault with a non-zero Clearinghouse yield cap is removed only when
    ///      the Clearinghouse interest calculator, called with the gas limit of the weekly
    ///      reset, counts no Clearinghouse for its reserve; when the calculator counts one or
    ///      does not answer, the removal reverts with
    ///      `IYieldRepurchaseFacilityV2_ClearinghouseYieldCapNotZero`. The calculator is not
    ///      called for a vault with a zero cap, nor when no calculator is set: setting the cap
    ///      to zero through `setClearinghouseYieldCap` lifts the condition. A vault that this
    ///      function rejects, the backing vault or a vault that is credited Clearinghouse
    ///      interest, is exchanged for another vault of its reserve through `replaceAsset`.
    ///      Emits `AssetRemoved`.
    /// @param vault_ The vault to de-register.
    function removeAsset(address vault_) external;

    /// @notice Replaces the vault of a registered asset by another vault of the same reserve in
    ///         one call: the asset keeps its place and its configuration, the new vault takes
    ///         over its roles, and the stored yield of the asset is kept unless the conversion
    ///         rate of the replaced vault is below the rate snapshot of the asset or cannot be
    ///         read.
    /// @dev Callable by the configurator, whether the facility and the asset are enabled or
    ///      disabled; a disabled asset stays disabled. The replaced vault may be the backing
    ///      vault and may be credited Clearinghouse interest: the function is the way to
    ///      exchange a vault that `removeAsset` rejects.
    ///
    ///      The new vault must not be registered, and its `asset()` must be the reserve of the
    ///      asset (`IYieldRepurchaseFacilityV2_ReserveMismatch`). It must pass the checks
    ///      `addAsset` applies to a vault, with the sell-shares mode of the asset and, when the
    ///      replaced vault is the backing vault, with that designation: its class, its share
    ///      token and the decimals of that token, the token collisions, and the conversion
    ///      probes. Its share token and its redemption class are read anew. A vault that
    ///      advertises asynchronous redemption is rejected for the backing vault
    ///      (`IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem`), whether or not the
    ///      asset sells shares, and for another asset that does not sell shares
    ///      (`IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares`). The token collisions
    ///      are checked against OHM, the reserve, and every registered asset but the replaced
    ///      one, so the new vault may have the share token of the replaced vault, or the
    ///      replaced vault itself as its share token. The reserve is not probed in the PRICE
    ///      module again, and the Clearinghouse interest calculator is not called.
    ///
    ///      What the asset keeps: its position in `getVaults`, the reserve, the yield buyback
    ///      share, the sell-shares mode, the enabled state, the backing vault designation, the
    ///      Clearinghouse yield cap, and the weekly yield cap. The Clearinghouse interest is
    ///      credited by reserve, so the statuses and the offsets of the Clearinghouses are not
    ///      affected and the weekly resets keep crediting it to the asset. The lookup of the vault
    ///      by its reserve and `backingVault` return the new vault.
    ///
    ///      The stored next yield and the unfunded yield: the replacement reads the conversion rate
    ///      of the replaced vault, by the redemption class stored for the asset and with a gas
    ///      limit. At a rate at or above the rate snapshot of the asset both amounts are kept, and
    ///      the next weekly reset withdraws them, up to the weekly yield cap, in shares of the new
    ///      vault. A next yield that a wrongly high rate of the replaced vault has inflated is
    ///      kept in the same way while the rate stays there: `decreaseNextYield` before the
    ///      replacement corrects it. At a rate below the snapshot, the condition on which a weekly
    ///      reset defers the week of the vault, both amounts are set to zero with `NextYieldSet`
    ///      and stay in the treasury. A rate that cannot be read sets them to zero as well: a
    ///      replaced vault whose read reverts, runs out of the gas it is handed, or does not return
    ///      one word does not stop the replacement. A call made with too little gas for the read to
    ///      be handed its gas limit reverts with
    ///      `IYieldRepurchaseFacilityV2_InsufficientVaultReadGas`.
    ///
    ///      What changes: the yield snapshots are taken from the new vault at the replacement,
    ///      its conversion rate and the reserve value of its shares held by the treasury and
    ///      the active Clearinghouses. The yield the replaced vault accrued since its last
    ///      snapshot is therefore not projected and stays in the treasury, and the next weekly
    ///      reset projects the yield of the new vault from the replacement on. With no shares
    ///      of the new vault in the treasury, the balance snapshot is zero and the next weekly
    ///      reset withdraws nothing for the stored next yield, which is carried, up to the
    ///      weekly yield cap, as unfunded yield (`FundingShortfall`).
    ///
    ///      The live bond market of the replaced vault is closed on a best-effort basis (a
    ///      revert of the auctioneer is absorbed with `MarketCloseFailed`), and purchases on any
    ///      remaining market of the replaced vault revert; the next daily cycle opens a market
    ///      of the new vault. The replacement transfers no token. The reserve held by the
    ///      facility stays in the buyback pool of the asset. The shares of the replaced vault
    ///      held by the facility stay on the facility: their share token belongs to no
    ///      registered asset afterwards, so they are not spent by the daily cycles and not
    ///      returned by `returnFundsToTreasury`, their value is not added to the stored yield
    ///      of the asset, and `IBasicRescueable.rescue` of that token, a separate call of the
    ///      yrf_admin or admin role, moves them to the treasury. When the new vault has the
    ///      share token of the replaced vault, the held shares stay in the buyback pool of the
    ///      asset, and `IBasicRescueable.rescue` rejects the token. Shares that are not
    ///      rescued are a buyback pool again, which `IBasicRescueable.rescue` rejects, once the
    ///      replaced vault is registered again: by a later replacement that puts it back in
    ///      the place of the new one, or by `addAsset` after `removeAsset` of the new one.
    ///
    ///      The replaced vault is not registered afterwards. An action the config timelock
    ///      holds for its address cannot execute, as after `removeAsset`, and holds its keys
    ///      until it is cancelled; the function does not look for such actions. An action that
    ///      is not cancelled can be executed once the vault is registered again and the fields
    ///      the action guards have their values of the queueing, within its execution window
    ///      only: past the window the timelock rejects it as expired. Emits
    ///      `AssetReplaced`, `NextYieldSet` with a zero value when the two stored amounts are
    ///      set to zero, and `BackingVaultSet` when the replaced vault was the backing vault.
    /// @param vault_ The registered vault to replace.
    /// @param newVault_ The vault to register in its place; must not be the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`) and must not be registered, which
    ///        excludes `vault_` itself (`IYieldRepurchaseFacilityV2_AssetAlreadyRegistered`).
    function replaceAsset(address vault_, address newVault_) external;

    /// @notice Sets the backing oracle consulted for the market price floor gate and for
    ///         pricing the burn of the purchased OHM.
    /// @dev Callable by the admin role. The oracle must advertise `IBackingOracle` and
    ///      `IEnabler` through ERC165, be an active policy of the facility's kernel, and
    ///      report the backing value (USD per OHM) in 18 decimals: an oracle whose
    ///      `decimals()` is not 18 is rejected. The oracle is not required to be enabled:
    ///      until it is, the daily cycles open no markets and the purchased OHM stays
    ///      accumulated. Emits `BackingOracleSet`.
    /// @param backingOracle_ The backing oracle policy; must not be the zero address
    ///        (`IYieldRepurchaseFacilityV2_InvalidBackingOracle`), and must differ from the
    ///        backing oracle in use (`IYieldRepurchaseFacilityV2_BackingOracleUnchanged`).
    function setBackingOracle(address backingOracle_) external;

    /// @notice Sets the configurator: the configuration policy that is the only caller of
    ///         the configurator-restricted functions.
    /// @dev Callable by the admin role, only while the facility is disabled. The
    ///      configurator must be an active policy of the facility's kernel, report that
    ///      kernel as its own, advertise `IYieldRepurchaseFacilityV2Config` through ERC165,
    ///      and report this facility as its `facility()`. `enable` and `reEnable` require a
    ///      configurator to be set and do not check these conditions again. Emits
    ///      `ConfiguratorSet`.
    /// @param configurator_ The configuration policy; must differ from the configurator
    ///        in place (`IYieldRepurchaseFacilityV2_ConfiguratorUnchanged`).
    function setConfigurator(address configurator_) external;

    /// @notice Sets the task: the periodic task of the Heart that is the only caller of
    ///         `execute`.
    /// @dev Callable by the admin role, while the facility is an active policy of its kernel,
    ///      enabled or disabled. The task must be an active policy of the facility's kernel, report
    ///      that kernel as its own, advertise `IPeriodicTask` through ERC165, and report this
    ///      facility as its `facility()`. These conditions are not checked again: a task that the
    ///      Kernel deactivates later stays the task of the facility, and its beats do not run the
    ///      facility (see `IYieldRepurchaseFacilityV2Task`). `enable` and `reEnable` do not require
    ///      a task: an enabled facility without a task does not run its beats. The periodic tasks
    ///      of the Heart are not read or changed. Emits `TaskSet`.
    /// @param task_ The task; must not be the zero address, and must differ from the task in place
    ///        (`IYieldRepurchaseFacilityV2_TaskUnchanged`), in which case it is not called.
    function setTask(address task_) external;

    /// @notice Sets whether the vault's bond markets pay out the vault shares instead of
    ///         the reserve.
    /// @dev Callable by the configurator, whether the facility and the asset are enabled or
    ///      disabled. The mode can be set and unset for any registered vault, the backing vault
    ///      included, except that it cannot be unset for an asset flagged `asyncRedeem`.
    ///
    ///      The live bond market of the vault is closed on a best-effort basis before the
    ///      change (a revert of the auctioneer is absorbed with `MarketCloseFailed`), and
    ///      purchases on any remaining market of the vault revert; the next daily cycle opens a
    ///      market under the new mode. The per-vault accounting is denominated in reserve units
    ///      in both modes and is not affected; the held balances are spent by the following
    ///      daily cycles under the new mode. The reserve mode requires a redeemable vault: with
    ///      `sellShares_` unset the daily cycles redeem the held shares for the bids, so on a
    ///      vault whose redeem reverts the redeem is skipped with `RedeemFailed`, the bid is
    ///      clamped to the held reserve balance, and a zero bid opens no market. Emits
    ///      `SellSharesSet`.
    /// @param vault_ The registered vault.
    /// @param sellShares_ Whether bond markets pay out the vault shares; must differ
    ///        from the stored mode.
    function setSellShares(address vault_, bool sellShares_) external;

    /// @notice Re-reads the asynchronous-redemption flag of a registered vault from the
    ///         vault's ERC165 advertisement of ERC7540 redemption.
    /// @dev Callable by the configurator. A vault can change its redemption mode after
    ///      the registration, and the stored flag selects how its shares are valued:
    ///      through the previews, or through `convertToAssets` and `convertToShares`
    ///      for asynchronous redemption. The flag cannot be raised while the asset does
    ///      not sell shares, nor while the vault is the backing vault. Emits
    ///      `AsyncRedeemSet`.
    ///
    ///      The yield snapshots are not taken anew: the rate snapshot stays the value the former
    ///      valuation gave, and the weekly resets, the treasury withdrawals, and the daily cycles
    ///      that follow compare it with the rate of the other valuation. For a vault whose
    ///      `previewRedeem` and `convertToAssets` differ, by a redemption fee for example, the
    ///      difference is projected as yield once the flag is raised, and defers the weekly
    ///      resets once it is unset. The snapshots of such a vault are expected to be taken anew
    ///      in the transaction of the refresh, by `disableAsset` followed by `enableAsset`, which
    ///      zeroes the stored next yield and the unfunded yield.
    ///
    ///      The share token stored at the registration does not change. The flag of a vault
    ///      that advertises ERC7575 is raised only when its `share()` is the stored share
    ///      token (`IYieldRepurchaseFacilityV2_ShareTokenMismatch`). The flag of a vault
    ///      that does not advertise ERC7575 can be raised, while `addAsset` rejects such a
    ///      vault: the registration is stricter than the adaptation of a registered vault.
    ///      An asset whose vault names another share token is registered anew with it: its
    ///      Clearinghouse yield cap is set to zero, then `disableAsset`, `removeAsset`, and
    ///      `addAsset` follow. The new registration starts with a zero Clearinghouse yield
    ///      cap; the statuses and the offsets of the Clearinghouses are not affected.
    ///
    ///      Between a vault's switch to asynchronous redemption and the refresh, the
    ///      valuation keeps calling the previews, which such a vault reverts: the
    ///      weekly reset and the daily cycle of the asset are skipped with
    ///      `WeeklyResetSkipped` and `DailyCycleSkipped`, and `enable` (while the asset
    ///      is enabled), `enableAsset`, and a `seedCycle` seed of the asset revert.
    ///
    ///      While such a vault is the backing vault, the beats do not burn the purchased OHM
    ///      either. The OHM stays accumulated until the vault serves the previews again,
    ///      `setBackingVault` designates another vault, or `replaceAsset` puts another vault of
    ///      the reserve in its place, and `returnFundsToTreasury` burns it without withdrawing
    ///      its backing. `OhmPurchasesProcessingSkipped` is emitted when
    ///      purchased OHM is waiting and the backing value is not zero: with a zero backing
    ///      value the OHM stays accumulated without a call to the vault.
    /// @param vault_ The registered vault; its advertised mode must differ from the
    ///        stored flag.
    function refreshAsyncRedeem(address vault_) external;

    /// @notice Designates a registered vault as the backing vault: the purchased OHM is burned
    ///         against withdrawals from it, and its reserve is the one the price gate compares
    ///         the backing value in.
    /// @dev The designation does not change which vault is credited the Clearinghouse
    ///      interest: each Clearinghouse is counted for a reserve by its status (see
    ///      `IYieldRepurchaseFacilityV2.ClearinghouseStatus`).
    ///
    ///      Callable by the configurator. The vault must be registered and enabled, and must
    ///      redeem synchronously: a vault that is flagged `asyncRedeem`, or that advertises
    ///      ERC7540 redemption through ERC165, is rejected with
    ///      `IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem`. Its `previewRedeem`
    ///      and `previewWithdraw`, which price the withdrawals for the purchased OHM, must
    ///      each return a non-zero value for one whole share and one whole reserve unit. The
    ///      vault may sell shares. The backing vault cannot be disabled or removed while
    ///      designated, and the designation can only be replaced, not cleared. To exchange the
    ///      backing vault for a vault of the same reserve, which is not registered, use
    ///      `replaceAsset`: it hands the designation to the new vault. Emits `BackingVaultSet`.
    ///
    ///      The backing vault is intended to be a vault over a USD stablecoin.
    /// @param vault_ The vault to designate.
    function setBackingVault(address vault_) external;

    /// @notice Sets the Clearinghouse interest calculator: the read-only contract the weekly
    ///         reset of a vault reads the Clearinghouse interest from.
    /// @dev Callable by the admin role, while the facility is an active policy of its kernel,
    ///      enabled or disabled. The calculator must advertise
    ///      `IYieldRepurchaseFacilityV2ClearinghouseCalculator` through ERC165
    ///      (`IYieldRepurchaseFacilityV2_InvalidClearinghouseCalculator`). With the zero address
    ///      no Clearinghouse interest is credited. The statuses and the offsets of the
    ///      Clearinghouses, and the stored next yields are not affected. Emits
    ///      `ClearinghouseCalculatorSet`.
    /// @param calculator_ The calculator, or the zero address; must differ from the calculator
    ///        in use (`IYieldRepurchaseFacilityV2_ClearinghouseCalculatorUnchanged`), in which
    ///        case it is not called.
    function setClearinghouseCalculator(address calculator_) external;

    /// @notice Sets the SDA auctioneer used to create bond markets; the teller trusted to
    ///         invoke the bond callback is resolved from the auctioneer's `getTeller()`,
    ///         so the pair stays consistent.
    /// @dev Callable by the admin role. The auctioneer and its reported teller must be
    ///      non-zero (`IYieldRepurchaseFacilityV2_InvalidBondAuctioneer`). The live bond
    ///      markets are closed on the outgoing auctioneer before the change, on a
    ///      best-effort basis: a revert of the auctioneer is absorbed and the affected
    ///      market is left to expire, unpurchasable. The facility must be authorized as
    ///      a market callback on the auctioneer: `enable`, `reEnable`, and a
    ///      reconfiguration of the enabled facility revert without the authorization, while
    ///      a revocation after the fact degrades to market submissions the auctioneer
    ///      rejects, skipped with `MarketCreationFailed`. Emits `BondContractsSet`.
    /// @param bondAuctioneer_ The SDA auctioneer; must differ from the auctioneer in use
    ///        (`IYieldRepurchaseFacilityV2_BondAuctioneerUnchanged`), in which case no
    ///        market is closed.
    function setBondContracts(address bondAuctioneer_) external;

    /// @notice Sets the gas limit of an isolated step: the weekly reset of a vault, the
    ///         processing of the purchased OHM, the evaluation of the price gate, the daily
    ///         cycle of a vault, and the sweep of a vault by `returnFundsToTreasury` each run
    ///         with at most this amount of gas.
    /// @dev Callable by the admin and yrf_admin roles, while the facility is an active
    ///      policy of its kernel, enabled or disabled. The limit must lie between `900_000`
    ///      and `5_000_000`, inclusive.
    ///      The bounds guard against a mis-entered value and do not guarantee that a
    ///      step fits into the limit: a step that needs more gas than the limit fails and
    ///      is skipped with its event, at every beat until the limit is raised, and a nested
    ///      call of a daily cycle that is short of gas fails with its own event. A call of
    ///      `execute` or `returnFundsToTreasury` that skips a failing step has to be sent with gas
    ///      that covers the limit before that step; a call without a failure does not depend on
    ///      the limit. Emits `StepGasLimitSet`.
    /// @param stepGasLimit_ The gas limit of one isolated step, in gas units.
    function setStepGasLimit(uint32 stepGasLimit_) external;

    /// @notice Sets the cumulative receivables offset of a Clearinghouse. The offset is
    ///         subtracted from the Clearinghouse's `principalReceivables` when the weekly
    ///         reset projects the yield, neutralizing receivables that do not accrue
    ///         interest to the treasury.
    /// @dev Callable by the configurator. The offset is validated against the current
    ///      `principalReceivables` and may be set in both directions. The offset is stored
    ///      independently of the status of the Clearinghouse: it is accepted for any status,
    ///      and a change of the status keeps it. Emits `ClearinghouseOffsetSet`.
    ///
    ///      The validation is expected not to depend on the gas of the call: a call with too
    ///      little gas for the read of the receivables reverts
    ///      (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    /// @param clearinghouse_ The Clearinghouse address; must not be the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    /// @param offset_ The new cumulative offset, in the receivables' units.
    function setClearinghouseOffset(address clearinghouse_, uint256 offset_) external;

    /// @notice Sets the yield buyback share of a registered vault.
    /// @dev Callable by the configurator. The share multiplies the yield projected at the
    ///      weekly reset; the stored next yield is not affected. Emits
    ///      `YieldBuybackShareSet`.
    /// @param vault_ The registered vault.
    /// @param newShare_ The new share (`1e18` = 100%); must not exceed `1e18`.
    function setYieldBuybackShare(address vault_, uint256 newShare_) external;

    /// @notice Sets the largest Clearinghouse interest one weekly reset credits to a registered
    ///         vault.
    /// @dev Callable by the configurator. The cap applies to the interest of all the
    ///      Clearinghouses counted for the reserve of the vault together, before the yield
    ///      buyback share; an interest above it is cut to the cap with
    ///      `ClearinghouseYieldCapped`. A vault is registered with a zero cap, with which the
    ///      calculator is not called for it. The cap is accepted for a disabled asset, and
    ///      neither the vault nor the calculator is called. The stored next yield is not
    ///      affected. Emits `ClearinghouseYieldCapSet`.
    /// @param vault_ The registered vault.
    /// @param newCap_ The new cap, in reserve units per weekly reset.
    function setClearinghouseYieldCap(address vault_, uint128 newCap_) external;

    /// @notice Sets the largest yield one weekly reset withdraws from the treasury for a
    ///         registered vault.
    /// @dev Callable by the configurator. The cap applies to the sum of the stored next yield,
    ///      which includes the Clearinghouse interest, and the unfunded yield, when a weekly
    ///      reset withdraws them; the stored amounts are not changed. A sum above the cap is cut
    ///      to it with `WeeklyYieldCapped`, and the excess stays in the treasury and is not
    ///      carried to a later reset. The withdrawals of `seedCycle` and the backing withdrawn
    ///      for the burned OHM are not bounded by it. The cap is independent of the
    ///      Clearinghouse yield cap, is accepted for a disabled asset, and the vault is not
    ///      called. Emits `WeeklyYieldCapSet`.
    /// @param vault_ The registered vault.
    /// @param newCap_ The new cap, in reserve units per weekly reset; must be non-zero
    ///        (`IYieldRepurchaseFacilityV2_ZeroWeeklyYieldCap`).
    function setWeeklyYieldCap(address vault_, uint128 newCap_) external;

    /// @notice Sets the discount applied to the oracle price when a bond market opens:
    ///         the market's initial price corresponds to the oracle price reduced by the
    ///         discount.
    /// @dev Callable by the configurator. Emits `InitialDiscountSet`.
    /// @param initialDiscount_ The new discount (`1e18` = 100%); must be less than `1e18`.
    function setInitialDiscount(uint256 initialDiscount_) external;

    /// @notice Sets the premium over the oracle price at which a bond market's minimum
    ///         price is placed: the market decays from its initial price down to that
    ///         minimum, so the premium caps the reserve paid for one OHM at
    ///         `oraclePrice * (1 + maxPricePremium)`.
    /// @dev Callable by the configurator. Emits `MaxPricePremiumSet`.
    ///
    ///      The premium is measured from the oracle price and is therefore independent
    ///      of the initial discount: the discount sets where a market opens, and the
    ///      premium sets the ceiling it may decay to. A zero premium caps the payout at
    ///      the oracle price, leaving a market only the discount as decay room.
    ///
    ///      Together the two parameters set the width of the decay band,
    ///      `(1 + maxPricePremium) / (1 - initialDiscount)`. A band too narrow leaves a
    ///      market unable to reach a clearing price when the OHM price rises after the
    ///      market opens, which strands that day's capacity in the buyback pool; a
    ///      premium too large raises the price the facility can pay for one OHM.
    /// @param maxPricePremium_ The new premium (`1e18` = 100%); must not exceed
    ///        `10e18`.
    function setMaxPricePremium(uint256 maxPricePremium_) external;

    /// @notice Increases the cumulative receivables offset of a Clearinghouse.
    /// @dev Callable by the configurator. The resulting offset is validated against the
    ///      current `principalReceivables`, as `setClearinghouseOffset` validates an offset.
    ///      This path can only increase the offset, which reduces the projected yield; the
    ///      offset is lowered through `setClearinghouseOffset`. Emits `ClearinghouseOffsetSet`.
    /// @param clearinghouse_ The Clearinghouse address; must not be the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    /// @param additionalOffset_ The amount added to the existing offset, in the
    ///        receivables' units.
    function increaseClearinghouseOffset(
        address clearinghouse_,
        uint256 additionalOffset_
    ) external;

    /// @notice Lowers the stored next yield of a registered vault, correcting a
    ///         projection that overstates the yield before the next weekly reset
    ///         withdraws it into the buyback pool.
    /// @dev Callable by the configurator. The expected current value
    ///      guards against a weekly reset replacing the stored value between the
    ///      correction being prepared and applied: on a mismatch the correction reverts
    ///      instead of cutting the fresh projection. The function lowers only the stored
    ///      projection; the `unfundedYield` carry is corrected only through an `enable`
    ///      restart. Emits `NextYieldSet`.
    /// @param vault_ The registered vault.
    /// @param expectedNextYield_ The stored next yield the correction targets, in reserve
    ///        units.
    /// @param newNextYield_ The corrected next yield, in reserve units; must be lower
    ///        than the stored value.
    function decreaseNextYield(
        address vault_,
        uint256 expectedNextYield_,
        uint256 newNextYield_
    ) external;

    /// @notice Includes a Clearinghouse to a reserve: the Clearinghouse is counted for that
    ///         reserve, and the weekly reset credits its interest to the vault registered for it.
    /// @dev Callable by the configurator. The inclusion serves a Clearinghouse that does not
    ///      name its reserve, for example because it does not expose `reserve()`: the caller is
    ///      trusted to choose a reserve to which the receivables accrue and in which they are
    ///      denominated with the same decimals.
    ///
    ///      The reserve must be the reserve of a registered vault
    ///      (`IYieldRepurchaseFacilityV2_ReserveNotRegistered`), the Clearinghouse must be
    ///      present in the CHREG registry
    ///      (`IYieldRepurchaseFacilityV2_ClearinghouseNotInRegistry`), it must name no reserve,
    ///      `reserve_` or another one (`IYieldRepurchaseFacilityV2_ClearinghouseNamesReserve`),
    ///      and its `principalReceivables()` must be readable
    ///      (`IYieldRepurchaseFacilityV2_ClearinghouseReceivablesNotReadable`; a zero value is
    ///      valid). The conditions are checked in this order and are those of the time of the
    ///      call: a Clearinghouse that names a reserve after its inclusion stays counted for the
    ///      reserve of the inclusion.
    ///
    ///      The two reads of the Clearinghouse are expected not to depend on the gas of the
    ///      call: a call with too little gas for a read reverts
    ///      (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///
    ///      The interest is credited up to the cap of the vault (see
    ///      `setClearinghouseYieldCap`), and not at all while the asset is disabled; nothing is
    ///      withdrawn from the treasury for interest that is not credited. The stored offset of
    ///      the Clearinghouse applies. Emits `ClearinghouseStatusSet`.
    /// @param clearinghouse_ The Clearinghouse address; a Clearinghouse included to
    ///        `reserve_` is rejected
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`), and one included to
    ///        another reserve is moved to `reserve_`.
    /// @param reserve_ The reserve token; must not be the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    function includeClearinghouse(address clearinghouse_, address reserve_) external;

    /// @notice Excludes a Clearinghouse: it is not counted for any reserve and is not called
    ///         by the calculator, whatever its `reserve()` names, from the next weekly reset on.
    /// @dev Callable by the configurator. The Clearinghouse does not have to be present in the
    ///      CHREG registry, so an address can be excluded before the CHREG module lists it. The
    ///      stored offset and the stored next yields are not affected. Emits
    ///      `ClearinghouseStatusSet`.
    /// @param clearinghouse_ The Clearinghouse address; must not be the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`) and must not be excluded
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`).
    function excludeClearinghouse(address clearinghouse_) external;

    /// @notice Returns an included or an excluded Clearinghouse to the default status: it is
    ///         counted for the reserve its `reserve()` names, and not counted when it names
    ///         none.
    /// @dev Callable by the configurator. The stored offset and the stored next yields are not
    ///      affected. Emits `ClearinghouseStatusSet`.
    /// @param clearinghouse_ The Clearinghouse address; its status must not be the default one
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`).
    function resetClearinghouse(address clearinghouse_) external;

    /// @notice Enables a disabled registered vault. The stored next yield and the
    ///         unfunded carry are reset to zero and the yield snapshots are refreshed,
    ///         so the yield projection resumes at the following weekly reset.
    /// @dev Callable by the configurator. A vault that reports a zero conversion rate is
    ///      rejected with `IYieldRepurchaseFacilityV2_ZeroConversionRate` and stays disabled.
    ///      Emits `AssetEnabled` and `NextYieldSet`.
    /// @param vault_ The vault to enable.
    function enableAsset(address vault_) external;

    /// @notice Disables an enabled registered vault. A disabled vault is skipped by the
    ///         weekly and daily cycles, its live bond market is closed on a best-effort
    ///         basis (a revert of the auctioneer leaves the market to expire), and
    ///         purchases on any remaining market of the vault revert; its buyback pool
    ///         and accounting stay in place.
    /// @dev Callable by the configurator. The statuses of the Clearinghouses are not affected;
    ///      the interest of the Clearinghouses counted for the reserve of a disabled vault is
    ///      not credited while it is disabled. The backing vault cannot be disabled. Emits
    ///      `AssetDisabled`.
    /// @param vault_ The vault to disable.
    function disableAsset(address vault_) external;

    /// @notice Burns the purchased OHM held by the facility and transfers all remaining
    ///         OHM, vault, and reserve balances to the treasury, emptying the buyback
    ///         pools.
    /// @dev Callable by the emergency and admin roles, and only while the facility is an
    ///      active policy of its kernel and disabled. The per-vault stored next yields and
    ///      unfunded carries are preserved, so a later `reEnable` or `enable` refunds the
    ///      facility from the treasury at the next weekly reset. Each vault is swept
    ///      independently, with the gas limit returned by `stepGasLimit`: a vault whose
    ///      sweep fails is skipped with `FundsReturnSkipped`, keeping its balances, and is
    ///      retried by the next call. When the sweep of a vault fails that the remaining
    ///      gas did not cover in full, the call reverts with
    ///      `IYieldRepurchaseFacilityV2_InsufficientStepGas` and returns nothing. A token
    ///      that belongs to no registered asset is not transferred, the shares of a vault
    ///      that `replaceAsset` replaced among them: `IBasicRescueable.rescue` moves such a
    ///      token. Emits `FundsReturnedToTreasury`.
    function returnFundsToTreasury() external;
}
