// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

// Interfaces
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";

/// @title IYieldRepurchaseFacilityV2View
/// @notice The read-only surface of the multi-asset Yield Repurchase Facility (YRF)
///         policy: the stored configuration and accounting, and the dependencies.
/// @dev The views derived from this state and from the dependencies (the live yield
///      projection, the protocol reserve balance, the buyback pools, the vault markets,
///      and the Clearinghouse breakdown) are provided by
///      `IYieldRepurchaseFacilityV2Lens`, and the validation of the operator setters for
///      the config timelock by `IYieldRepurchaseFacilityV2Config`, which reads this
///      surface. The price gate is evaluated here, by the function the daily cycle runs,
///      and the lens forwards it. The facility also implements
///      `IYieldRepurchaseRecipient`, the read-only surface through which a sender of
///      protocol yield discovers the registered vaults: `getVaults` is shared with this
///      interface, and `getVaultConfig` and `getAssetVault` are declared there.
interface IYieldRepurchaseFacilityV2View is IYieldRepurchaseFacilityV2 {
    // ============ VIEW FUNCTIONS ============ //

    /// @notice Returns the registered vaults.
    /// @dev The ordering is not meaningful: removals reorder the list.
    /// @return vaults The registered vault addresses.
    function getVaults() external view returns (address[] memory);

    /// @notice Returns the configuration and accounting of a registered vault.
    /// @dev Reverts with `IYieldRepurchaseFacilityV2_AssetNotRegistered` for an
    ///      unregistered vault.
    /// @param vault_ The registered vault.
    /// @return config The per-vault configuration and accounting.
    function getAssetConfig(address vault_) external view returns (ReserveAsset memory config);

    /// @notice Returns the vault that funds a market created by the facility on the
    ///         current bond auctioneer.
    /// @param marketId_ The market ID.
    /// @return vault The vault, or the zero address when the market was not created by
    ///         the facility on the current bond auctioneer.
    function marketVault(uint256 marketId_) external view returns (address vault);

    /// @notice Returns the tracked bond market of a vault: the only market of the vault
    ///         whose purchases the bond callback serves.
    /// @dev The tracked market is cleared whenever a close of it is attempted, and a
    ///      bond-contract change closes every tracked market, so the market belongs to
    ///      the current bond auctioneer.
    /// @param vault_ The vault.
    /// @return tracked Whether a market is tracked for the vault.
    /// @return marketId The tracked market id; zero when none is tracked.
    function trackedMarket(address vault_) external view returns (bool tracked, uint256 marketId);

    /// @notice Returns the status of a Clearinghouse and the reserve it is included to.
    /// @dev The status of an address the facility holds no status for is `Default`, whether or
    ///      not the address is a Clearinghouse of the CHREG registry. The reserve a
    ///      Clearinghouse with the default status is counted for is the one its `reserve()`
    ///      names, which this view does not read: `IYieldRepurchaseFacilityV2Lens` reports it.
    /// @param clearinghouse_ The Clearinghouse address.
    /// @return status The status of the Clearinghouse.
    /// @return reserve The reserve token the Clearinghouse is included to; the zero address
    ///         unless `status` is `Included`.
    function clearinghouseStatus(
        address clearinghouse_
    ) external view returns (ClearinghouseStatus status, address reserve);

    /// @notice Returns the cumulative receivables offset of a Clearinghouse.
    /// @dev The offset is stored independently of the status: it can be set for a Clearinghouse
    ///      of any status, and a change of the status keeps it.
    /// @param clearinghouse_ The Clearinghouse address.
    /// @return The cumulative offset, in the receivables' units.
    function clearinghouseOffset(address clearinghouse_) external view returns (uint256);

    /// @notice Returns the Clearinghouse interest calculator: the read-only contract the weekly
    ///         reset of a vault reads the Clearinghouse interest from.
    /// @return calculator The calculator address, or the zero address when none is set and no
    ///         Clearinghouse interest is credited.
    function clearinghouseCalculator() external view returns (address calculator);

    /// @notice Returns the teller trusted to invoke the bond callback.
    /// @return The teller address.
    function bondTeller() external view returns (address);

    /// @notice Returns the SDA auctioneer used to create bond markets.
    /// @return The auctioneer address.
    function bondAuctioneer() external view returns (address);

    /// @notice Returns the backing oracle providing the backing value (USD per OHM, in 18
    ///         decimals).
    /// @return The backing oracle policy address.
    function backingOracle() external view returns (address);

    /// @notice Returns the backing vault.
    /// @return The backing vault address, or the zero address when none is designated.
    function backingVault() external view returns (address);

    /// @notice Returns the discount applied to the oracle price when a bond market opens.
    /// @return The discount (`1e18` = 100%).
    function initialDiscount() external view returns (uint256);

    /// @notice Returns the premium over the oracle price at which a bond market's
    ///         minimum price is placed, capping the reserve paid for one OHM at
    ///         `oraclePrice * (1 + maxPricePremium)`.
    /// @return The premium (`1e18` = 100%).
    function maxPricePremium() external view returns (uint256);

    /// @notice Evaluates the price gate of the daily cycles at the prices of the current
    ///         block: whether a daily cycle opens markets, and the values this follows from.
    /// @dev The gate is open while the backing value is non-zero and the OHM price denominated
    ///      in the backing reserve is at or above it. A daily cycle of `execute` calls this
    ///      function as an isolated step, with the gas limit returned by
    ///      `stepGasLimit`: it opens markets when the gate is open, emits `PriceGateClosed` when
    ///      the gate is closed, and emits `PriceGateEvaluationFailed` when the call fails.
    ///
    ///      The OHM price is the observation the PRICE module stored for OHM in the current
    ///      block, or the current OHM price of the module when there is no such observation.
    ///      The backing value is zero while the backing oracle is not an active policy of the
    ///      facility's kernel or is disabled.
    ///
    ///      Callable by any address, whether or not the facility is enabled. Reverts when one of
    ///      the two prices or the backing value cannot be read, which includes a facility without
    ///      a backing vault. The view returns no value then and does not report the gate as
    ///      closed.
    /// @return open Whether a daily cycle opens markets.
    /// @return ohmPrice The OHM price the daily cycles price their markets with, in 18 decimals
    ///         (units of account per OHM).
    /// @return gatePrice The OHM price denominated in the backing reserve, in 18 decimals
    ///         (reserve tokens per OHM), rounded down.
    /// @return backing The backing value the gate price is compared with, in 18 decimals: the
    ///         value the backing oracle reports (USD per OHM), not converted at the price of
    ///         the backing reserve.
    function evaluatePriceGate()
        external
        view
        returns (bool open, uint256 ohmPrice, uint256 gatePrice, uint256 backing);

    /// @notice Returns the gas limit of an isolated step: the weekly reset of a vault,
    ///         the processing of the purchased OHM, the evaluation of the price gate, the
    ///         daily cycle of a vault, and the sweep of a vault by `returnFundsToTreasury`
    ///         each run with at most this amount of gas.
    /// @dev A step runs on the gas that is left, up to the limit, and a step that succeeds is
    ///      accepted whatever gas it was handed: the limit does not raise the gas a call without
    ///      a failing step needs. When a step fails, or a call inside it whose failure is reported
    ///      with an event, the failure is skipped only if the gas remaining before the step
    ///      covered the limit, the one 64th of the gas that the calling frame keeps back from a
    ///      call (EIP-150), and a fixed margin. Otherwise `execute` and `returnFundsToTreasury`
    ///      revert with `IYieldRepurchaseFacilityV2_InsufficientStepGas`.
    /// @return The gas limit of one isolated step, in gas units.
    function stepGasLimit() external view returns (uint32);

    /// @notice Returns the OHM purchased through the facility's bond markets and not yet
    ///         burned.
    /// @dev The facility's OHM balance always covers this amount.
    /// @return The purchased OHM amount.
    function ohmPurchased() external view returns (uint256);

    /// @notice Returns the running epoch counter, in the range `[0, 21)`.
    /// @dev The counter advances by one per heart beat that runs the facility
    ///      (`IYieldRepurchaseFacilityV2Write.execute`), and stays in place in a beat that skips
    ///      it; three epochs form a day, and reaching epoch 21 runs the weekly reset before
    ///      the counter wraps to zero. A restart through `enable` sets the counter to
    ///      20, and `seedCycle` sets it to the seeded value.
    /// @return The epoch counter.
    function epoch() external view returns (uint48);

    /// @notice Returns whether the seeding window of `seedCycle` is open: the latest
    ///         `enable` restart has not been seeded yet and no heart beat has run since
    ///         the restart.
    /// @return Whether `seedCycle` is callable.
    function isCycleSeedable() external view returns (bool);

    /// @notice Returns the configurator: the configuration policy that is the only caller
    ///         of the configurator-restricted functions.
    /// @return The configurator address, or the zero address while none is set.
    function configurator() external view returns (address);

    /// @notice Returns the task: the periodic task of the Heart that is the only caller of
    ///         `IYieldRepurchaseFacilityV2Write.execute`.
    /// @return The task address, or the zero address while none is set.
    function task() external view returns (address);

    /// @notice Returns the dependencies of the facility: the Kernel modules, the OHM token,
    ///         the backing oracle and vault, the Clearinghouse interest calculator, the bond
    ///         contracts, and the market parameters.
    /// @dev The values are the ones the individual getters report at the time of the call,
    ///      assembled into one structure.
    /// @return The dependencies of the facility.
    function context() external view returns (Context memory);

    /// @notice Returns the exclusive upper bound of the re-enable grace window, in
    ///         seconds: the window must be strictly shorter than one weekly cycle.
    /// @return The bound, in seconds.
    // solhint-disable-next-line func-name-mixedcase
    function MAX_GRACE_PERIOD() external view returns (uint32);
}
