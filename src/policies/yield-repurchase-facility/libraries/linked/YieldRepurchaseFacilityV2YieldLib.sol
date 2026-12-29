// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Interfaces
import {IERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";

// Libraries
import {YieldRepurchaseFacilityV2AssetRegistryLib} from "src/policies/yield-repurchase-facility/libraries/linked/YieldRepurchaseFacilityV2AssetRegistryLib.sol";
import {YieldRepurchaseFacilityV2ClearinghouseReadLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ClearinghouseReadLib.sol";
import {YieldRepurchaseFacilityV2MathLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2MathLib.sol";
import {YieldRepurchaseFacilityV2StepGasLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2StepGasLib.sol";
import {YieldRepurchaseFacilityV2ValidationLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ValidationLib.sol";
import {YieldRepurchaseFacilityV2VaultLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2VaultLib.sol";

// Modules
import {CHREGv1} from "src/modules/CHREG/CHREG.v1.sol";

/// @title YieldRepurchaseFacilityV2YieldLib
/// @notice An external library that owns the yield accounting of the registered assets of
///         the YieldRepurchaseFacilityV2: the yield projection, the conversion-rate and
///         reserve-balance snapshots, the stored next yield, and the unfunded carry; it
///         also enables a disabled asset, since the enable resets that accounting.
/// @dev The library is deployed separately and reached through `DELEGATECALL`, so the
///      storage parameters reference the calling facility's storage and the emitted
///      events belong to the facility interface. The treasury withdrawal of the weekly
///      reset stays with the facility: the reset of a vault is split into
///      `beginWeeklyReset`, which projects and returns the funding target, limited to the
///      weekly yield cap of the vault, and `finishWeeklyReset`, which records the funded
///      value and the balance snapshot.
///      A reset at which the vault's conversion rate is below the rate snapshot is
///      deferred by `beginWeeklyReset`: it withdraws and projects nothing and keeps the
///      stored yield, the unfunded carry, and the rate snapshot for the first reset at
///      which the rate is at or above the snapshot.
///      The Clearinghouse interest of a vault is read from the calculator during
///      `beginWeeklyReset`, with a gas limit and without propagating a failure.
///      Nothing here reads the facility's balances. The arithmetic is that of
///      `YieldRepurchaseFacilityV2MathLib`, the share valuation that of
///      `YieldRepurchaseFacilityV2VaultLib`, and the read of the calculator that of
///      `YieldRepurchaseFacilityV2ClearinghouseReadLib`, which the lens shares.
library YieldRepurchaseFacilityV2YieldLib {
    /// @notice Restarts the weekly cycle of the enabled assets: zeroes their yields and
    ///         unfunded carries, applies the supplied next-yield seeds, and refreshes
    ///         their yield snapshots.
    /// @dev Disabled assets are not touched and are not seedable. A single
    ///      `NextYieldSet` event with the resulting value is emitted per enabled vault;
    ///      when the seed array contains duplicates, the last entry wins. The epoch
    ///      counter and the seeding window of the facility are not written here.
    ///
    ///      Reverts if:
    ///      - The vault of an enabled asset reports a zero conversion rate
    ///        (`IYieldRepurchaseFacilityV2_ZeroConversionRate`), or a read of the snapshots of
    ///        an enabled asset reverts (see `refreshSnapshots`).
    ///      - A seed references an unregistered or disabled vault.
    /// @param registry_ The facility's asset registry storage.
    /// @param nextYieldSeeds_ The per-vault `nextYield` values to apply after the reset.
    /// @param context_ The dependencies of the facility, read for the balance snapshots.
    function restart(
        YieldRepurchaseFacilityV2AssetRegistryLib.Registry storage registry_,
        IYieldRepurchaseFacilityV2.NextYieldSeed[] memory nextYieldSeeds_,
        IYieldRepurchaseFacilityV2.Context memory context_
    ) external {
        address[] storage vaults_ = registry_.vaults;
        uint256 vaultsLength = vaults_.length;
        for (uint256 i; i < vaultsLength; ++i) {
            IYieldRepurchaseFacilityV2.ReserveAsset storage config = registry_.configs[vaults_[i]];
            if (!config.isAssetEnabled) continue;

            config.nextYield = 0;
            config.unfundedYield = 0;
            _refreshSnapshots(config, context_);
        }

        uint256 seedsLength = nextYieldSeeds_.length;
        // An unregistered or disabled seed must reject the whole reset rather than be skipped
        // forge-lint: disable-start(require-revert-in-loop)
        for (uint256 i; i < seedsLength; ++i) {
            IYieldRepurchaseFacilityV2.NextYieldSeed memory seed = nextYieldSeeds_[i];
            IYieldRepurchaseFacilityV2.ReserveAsset storage config = registry_.configs[seed.vault];
            if (config.vault == address(0))
                revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_AssetNotRegistered(
                    seed.vault
                );
            if (!config.isAssetEnabled)
                revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_AssetDisabled();
            config.nextYield = seed.nextYield;
        }
        // forge-lint: disable-end(require-revert-in-loop)

        for (uint256 i; i < vaultsLength; ++i) {
            IYieldRepurchaseFacilityV2.ReserveAsset storage config = registry_.configs[vaults_[i]];
            if (!config.isAssetEnabled) continue;
            emit IYieldRepurchaseFacilityV2.NextYieldSet(config.reserve, config.nextYield);
        }
    }

    /// @notice Enables a disabled registered vault and resets its yield accounting:
    ///         zeroes the unfunded carry, refreshes the yield snapshots, and zeroes the
    ///         stored next yield.
    /// @dev Emits `AssetEnabled` and then `NextYieldSet` for the facility. Nothing here
    ///      reads the facility's balances.
    ///
    ///      Reverts if:
    ///      - The vault is not registered (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The asset is enabled (`IYieldRepurchaseFacilityV2_AssetEnabled`).
    ///      - The vault reports a zero conversion rate
    ///        (`IYieldRepurchaseFacilityV2_ZeroConversionRate`), or a read of the snapshots
    ///        reverts (see `refreshSnapshots`).
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The vault to enable.
    /// @param context_ The dependencies of the facility, read for the balance snapshot.
    function enableAsset(
        YieldRepurchaseFacilityV2AssetRegistryLib.Registry storage registry_,
        address vault_,
        IYieldRepurchaseFacilityV2.Context memory context_
    ) external {
        IYieldRepurchaseFacilityV2.ReserveAsset storage config = _requireRegistered(
            registry_,
            vault_
        );
        YieldRepurchaseFacilityV2ValidationLib.requireAssetDisabled(config.isAssetEnabled);

        config.isAssetEnabled = true;
        emit IYieldRepurchaseFacilityV2.AssetEnabled(vault_);

        config.unfundedYield = 0;
        _refreshSnapshots(config, context_);
        _setNextYield(config, 0);
    }

    /// @notice Takes the conversion-rate and reserve-balance snapshots of a vault configuration
    ///         anew, for a vault that has taken the place of another one.
    /// @dev The rate snapshot is the conversion rate of the stored vault, and the balance
    ///      snapshot the reserve value of the protocol-held shares of the stored share token
    ///      (the treasury and the active Clearinghouses), both by the stored redemption class.
    ///      The stored next yield, the unfunded carry, and the enabled state are not written,
    ///      and no event is emitted. Nothing here reads the facility's balances.
    ///
    ///      Reverts if:
    ///      - The vault reports a zero conversion rate
    ///        (`IYieldRepurchaseFacilityV2_ZeroConversionRate`).
    ///      - The share valuation of the vault (`previewRedeem`, or `convertToAssets` for an
    ///        asset flagged `asyncRedeem`), a `balanceOf` read of its share token, or a read of
    ///        the active Clearinghouses of the CHREG module reverts.
    /// @param config_ The vault's configuration storage.
    /// @param context_ The dependencies of the facility: the treasury and the Clearinghouse
    ///        registry, read for the balance snapshot.
    function refreshSnapshots(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        IYieldRepurchaseFacilityV2.Context memory context_
    ) external {
        _refreshSnapshots(config_, context_);
    }

    /// @notice Lowers the stored next yield of a registered vault.
    /// @dev The stored value must equal `expectedNextYield_` and `newNextYield_` must be
    ///      lower than it (`YieldRepurchaseFacilityV2ValidationLib`). Emits `NextYieldSet`
    ///      for the facility. The unfunded carry is not changed.
    ///
    ///      Reverts if:
    ///      - The vault is not registered (`IYieldRepurchaseFacilityV2_AssetNotRegistered`).
    ///      - The stored next yield does not equal `expectedNextYield_`
    ///        (`IYieldRepurchaseFacilityV2_NextYieldMismatch`).
    ///      - `newNextYield_` is not lower than the stored value
    ///        (`IYieldRepurchaseFacilityV2_NextYieldNotDecreased`).
    /// @param registry_ The facility's asset registry storage.
    /// @param vault_ The registered vault.
    /// @param expectedNextYield_ The stored next yield the correction targets, in reserve
    ///        units.
    /// @param newNextYield_ The corrected next yield, in reserve units.
    function decreaseNextYield(
        YieldRepurchaseFacilityV2AssetRegistryLib.Registry storage registry_,
        address vault_,
        uint256 expectedNextYield_,
        uint256 newNextYield_
    ) external {
        IYieldRepurchaseFacilityV2.ReserveAsset storage config = _requireRegistered(
            registry_,
            vault_
        );
        YieldRepurchaseFacilityV2ValidationLib.requireNextYieldDecrease(
            vault_,
            expectedNextYield_,
            config.nextYield,
            newNextYield_
        );

        _setNextYield(config, newNextYield_);
    }

    /// @notice Begins the weekly reset of a vault. At a conversion rate at or above the
    ///         rate snapshot it projects the yield of the coming week into the stored
    ///         next yield, refreshes the rate snapshot, and returns the funding target of
    ///         the treasury withdrawal the facility performs next. At a rate below the
    ///         snapshot it defers the week of the vault.
    /// @dev The vault's conversion rate is read once and serves the comparison, the
    ///      projection, and the rate snapshot.
    ///
    ///      Regular week (the rate is at or above the rate snapshot): the funding target is the
    ///      stored `nextYield` plus the `unfundedYield` carried from earlier shortfalls, read
    ///      before the projection replaces the stored value, and at most the `weeklyYieldCap` of
    ///      the vault; it does not depend on the facility's balances. A sum above the cap is cut to
    ///      it with `WeeklyYieldCapped`, and the excess is recorded nowhere: the projection
    ///      replaces `nextYield`, and `finishWeeklyReset` derives the carried remainder from the
    ///      cut target. The projection itself is stored without the cap.
    ///
    ///      The projection adds one week of Clearinghouse interest (see
    ///      `_clearinghouseYield`). Emits `NextYieldSet` for the facility, after
    ///      `WeeklyYieldCapped` and the events of the Clearinghouse interest, if any.
    ///
    ///      The rate snapshot is written before the facility withdraws the funding target, so
    ///      the withdrawal is checked against the rate of this reset
    ///      (`YieldRepurchaseFacilityV2BuybackPoolLib.quoteWithdrawal`). The snapshot written is
    ///      not zero: it is at or above the stored one, and the other writers of the snapshot,
    ///      `_refreshSnapshots` and `YieldRepurchaseFacilityV2AssetRegistryLib.addAsset`, reject
    ///      a zero rate.
    ///
    ///      Deferred week (the rate is below the rate snapshot): the stored `nextYield`,
    ///      the `unfundedYield`, and the rate snapshot are not written, no yield is
    ///      projected, and the Clearinghouse calculator is not called. The balance snapshot is
    ///      set to the protocol-held share amount valued at the rate snapshot
    ///      (`YieldRepurchaseFacilityV2MathLib.sharesValueAtRate`, floor), without a
    ///      conversion at the current rate: the first regular week then projects the
    ///      increase of the rate above the snapshot on the shares the protocol held at
    ///      the last deferred week. Emits `WeeklyResetDeferred` for the facility and no
    ///      other event. The facility performs no treasury withdrawal and does not call
    ///      `finishWeeklyReset` for a deferred week.
    /// @param config_ The vault's configuration storage.
    /// @param context_ The dependencies of the facility: the Clearinghouse calculator and
    ///        the Clearinghouse registry it walks, and the treasury and that registry for the
    ///        share amount of a deferred week.
    /// @return deferred Whether the week of the vault is deferred.
    /// @return fundingTarget The amount to withdraw from the treasury into the buyback
    ///         pool, in reserve units, at most the weekly yield cap of the vault; zero for a
    ///         deferred week.
    function beginWeeklyReset(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        IYieldRepurchaseFacilityV2.Context memory context_
    ) external returns (bool deferred, uint256 fundingTarget) {
        uint256 lastRate = config_.lastConversionRate;
        uint256 currentRate = _conversionRate(config_);

        if (currentRate < lastRate) {
            // shares (share decimals, equal to the reserve decimals) * lastRate (reserve
            // units per whole share) / one whole share -> reserve units, rounded down.
            config_.lastReserveBalance = YieldRepurchaseFacilityV2MathLib.sharesValueAtRate(
                _protocolShares(config_, context_),
                lastRate,
                config_.reserveDecimals
            );
            emit IYieldRepurchaseFacilityV2.WeeklyResetDeferred(
                config_.vault,
                currentRate,
                lastRate
            );
            return (true, 0);
        }

        fundingTarget = config_.nextYield + config_.unfundedYield;
        uint256 cap = config_.weeklyYieldCap;
        if (fundingTarget > cap) {
            emit IYieldRepurchaseFacilityV2.WeeklyYieldCapped(config_.vault, fundingTarget, cap);
            fundingTarget = cap;
        }

        // The projection reads the stored snapshots, so it runs before the rate snapshot
        // is refreshed below.
        _setNextYield(
            config_,
            _projectNextYield(
                config_,
                _clearinghouseYield(config_, context_),
                lastRate,
                currentRate
            )
        );

        config_.lastConversionRate = currentRate;
    }

    /// @notice Finishes the weekly reset of a vault after the funding withdrawal: stores
    ///         the remainder the treasury balance could not cover and refreshes the
    ///         reserve-balance snapshot.
    /// @dev Follows `beginWeeklyReset` of a regular week; a deferred week ends in
    ///      `beginWeeklyReset`. The balance snapshot is taken after the funding
    ///      withdrawal, so it excludes the shares moved to the facility. The unfunded
    ///      remainder is retried at the following reset. It is a part of `fundingTarget_`, so
    ///      an amount cut by the weekly yield cap is not carried.
    /// @param config_ The vault's configuration storage.
    /// @param context_ The dependencies of the facility, read for the balance snapshot.
    /// @param fundingTarget_ The funding target returned by `beginWeeklyReset`, in
    ///        reserve units.
    /// @param funded_ The value the treasury withdrawal covered, in reserve units.
    function finishWeeklyReset(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        IYieldRepurchaseFacilityV2.Context memory context_,
        uint256 fundingTarget_,
        uint256 funded_
    ) external {
        config_.unfundedYield = YieldRepurchaseFacilityV2MathLib.unfundedRemainder(
            fundingTarget_,
            funded_
        );
        config_.lastReserveBalance = _protocolReserveBalance(config_, context_);
    }

    /// @notice Returns the Clearinghouse interest the weekly reset credits to a vault, in
    ///         reserve units: one week of interest of the Clearinghouses counted for the reserve
    ///         of the vault, as the calculator reports it, at most the cap of the vault.
    /// @dev Zero, without a call and without an event, when the cap is zero or no calculator is
    ///      set.
    ///
    ///      The calculator is called with `CLEARINGHOUSE_CALCULATOR_GAS_LIMIT` gas through a
    ///      static call, and only an answer of exactly three words is accepted: the interest, the
    ///      number of Clearinghouses counted for the reserve, and the length of the registry
    ///      walked. A failed call credits zero and emits `ClearinghouseYieldFailed` for the
    ///      facility; the weekly reset goes on. An answer above the cap is cut to the cap with
    ///      `ClearinghouseYieldCapped`. An answer that is accepted emits
    ///      `ClearinghouseYieldCredited` with the credited amount and the two counts of the
    ///      calculator, which are not used otherwise. The cap holds 128 bits, so no answer of
    ///      the calculator can overflow the sums the credited amount enters.
    ///
    ///      Reverts if the call fails in a short step
    ///      (`YieldRepurchaseFacilityV2StepGasLib.requireFullStepGas`): the calculator can then
    ///      have been handed less than its gas limit on account of the caller of the facility.
    /// @param config_ The vault's configuration storage.
    /// @param context_ The dependencies of the facility: the Clearinghouse calculator, or the
    ///        zero address when none is set, and the Clearinghouse registry.
    /// @return yield The credited interest, in reserve units.
    function _clearinghouseYield(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        IYieldRepurchaseFacilityV2.Context memory context_
    ) private returns (uint256 yield) {
        uint256 cap = config_.clearinghouseYieldCap;
        address calculator = context_.clearinghouseCalculator;
        if (cap == 0 || calculator == address(0)) return 0;

        address vault = config_.vault;
        (
            bool success,
            uint256 interest,
            uint256 counted,
            uint256 registryLength,
            bytes memory reason
        ) = YieldRepurchaseFacilityV2ClearinghouseReadLib.readWeeklyReserveInterest(
                calculator,
                address(this),
                context_.chreg,
                config_.reserve
            );
        if (!success) {
            YieldRepurchaseFacilityV2StepGasLib.requireFullStepGas();
            emit IYieldRepurchaseFacilityV2.ClearinghouseYieldFailed(vault, calculator, reason);
            return 0;
        }

        yield = interest;
        if (interest > cap) {
            emit IYieldRepurchaseFacilityV2.ClearinghouseYieldCapped(vault, interest, cap);
            yield = cap;
        }
        emit IYieldRepurchaseFacilityV2.ClearinghouseYieldCredited(
            vault,
            yield,
            counted,
            registryLength
        );
    }

    /// @notice Projects the next yield of a vault from its stored snapshots, in reserve
    ///         units: the vault yield accrued since the snapshots, plus the weekly
    ///         Clearinghouse interest credited to the vault, multiplied by the vault's
    ///         buyback share (floor).
    /// @dev The vault yield is `lastReserveBalance * (currentRate_ - lastRate_) /
    ///      lastRate_`, floored (`YieldRepurchaseFacilityV2MathLib.vaultYield`), and zero
    ///      when the rate equals the snapshot or the snapshot is zero.
    ///
    ///      The basis is the balance snapshot of the last weekly reset, so balance
    ///      changes between the snapshots do not enter the yield: the rate delta is
    ///      credited on the full snapshot balance even when a part of it has left the
    ///      protocol during the week, and a balance added during the week starts
    ///      accruing only from the following snapshot, which rebases the projection to
    ///      the actual balance.
    ///
    ///      `beginWeeklyReset` projects only at a rate at or above the snapshot and
    ///      defers the week at a lower rate, leaving the rate snapshot in place: the
    ///      recovery of the rate up to the snapshot is not credited as yield.
    /// @param clearinghouseYield_ The Clearinghouse interest credited to the vault, in reserve
    ///        units.
    /// @param lastRate_ The rate snapshot: the reserve value of one whole share.
    /// @param currentRate_ The current conversion rate, at or above `lastRate_`.
    function _projectNextYield(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        uint256 clearinghouseYield_,
        uint256 lastRate_,
        uint256 currentRate_
    ) private view returns (uint256) {
        uint256 vaultYield = YieldRepurchaseFacilityV2MathLib.vaultYield(
            config_.lastReserveBalance,
            lastRate_,
            currentRate_
        );
        return
            YieldRepurchaseFacilityV2MathLib.projectNextYield(
                vaultYield,
                clearinghouseYield_,
                config_.yieldBuybackShare
            );
    }

    /// @notice Returns the protocol-held share amount of a vault: the balances of the share
    ///         token held by the treasury and by the active Clearinghouses.
    // The loop runs over the active Clearinghouses, activated only through the permissioned
    // CHREG module.
    // forge-lint: disable-next-item(calls-loop)
    function _protocolShares(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        IYieldRepurchaseFacilityV2.Context memory context_
    ) private view returns (uint256 totalShares) {
        IERC20 shareToken = IERC20(config_.shareToken);
        totalShares = shareToken.balanceOf(context_.trsry);

        CHREGv1 chreg = CHREGv1(context_.chreg);
        uint256 activeCount = chreg.activeCount();
        for (uint256 i; i < activeCount; ++i) {
            totalShares += shareToken.balanceOf(chreg.active(i));
        }
    }

    /// @notice Returns the reserve value of the protocol-held shares of a vault.
    /// @dev The share amount of `_protocolShares`, valued by the redemption class of the
    ///      vault (`YieldRepurchaseFacilityV2VaultLib.sharesToAssets`, floor).
    function _protocolReserveBalance(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        IYieldRepurchaseFacilityV2.Context memory context_
    ) private view returns (uint256) {
        return
            YieldRepurchaseFacilityV2VaultLib.sharesToAssets(
                config_.vault,
                config_.asyncRedeem,
                _protocolShares(config_, context_)
            );
    }

    /// @notice Refreshes the conversion-rate and reserve-balance snapshots of a vault
    ///         configuration in place.
    /// @dev A weekly reset is deferred at a rate below the rate snapshot. No rate is below a zero
    ///      snapshot, so the reset after one would withdraw at whatever rate the vault reports.
    ///
    ///      Reverts if the vault reports a zero conversion rate
    ///      (`IYieldRepurchaseFacilityV2_ZeroConversionRate`).
    function _refreshSnapshots(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        IYieldRepurchaseFacilityV2.Context memory context_
    ) private {
        uint256 currentRate = _conversionRate(config_);
        // One vault at a zero rate must reject a refresh that loops over several vaults
        // forge-lint: disable-next-item(require-revert-in-loop)
        if (currentRate == 0)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ZeroConversionRate(
                config_.vault
            );

        config_.lastConversionRate = currentRate;
        config_.lastReserveBalance = _protocolReserveBalance(config_, context_);
    }

    /// @notice Returns the vault's conversion rate: the reserve value of one whole
    ///         share (`YieldRepurchaseFacilityV2VaultLib.conversionRate`).
    function _conversionRate(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_
    ) private view returns (uint256) {
        return
            YieldRepurchaseFacilityV2VaultLib.conversionRate(
                config_.vault,
                config_.asyncRedeem,
                config_.reserveDecimals
            );
    }

    /// @notice Returns the config of a registered vault, reverting with
    ///         `IYieldRepurchaseFacilityV2_AssetNotRegistered` for an unregistered one.
    function _requireRegistered(
        YieldRepurchaseFacilityV2AssetRegistryLib.Registry storage registry_,
        address vault_
    ) private view returns (IYieldRepurchaseFacilityV2.ReserveAsset storage config_) {
        config_ = registry_.configs[vault_];
        if (config_.vault == address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_AssetNotRegistered(vault_);
    }

    /// @notice Stores the vault's next yield and emits `NextYieldSet`.
    function _setNextYield(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        uint256 nextYield_
    ) private {
        config_.nextYield = nextYield_;
        emit IYieldRepurchaseFacilityV2.NextYieldSet(config_.reserve, nextYield_);
    }
}
