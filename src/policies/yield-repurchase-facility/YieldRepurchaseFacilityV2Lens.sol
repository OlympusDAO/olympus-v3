// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Interfaces
import {IBondAuctioneer} from "src/interfaces/IBondAuctioneer.sol";
import {IERC4626} from "@openzeppelin-5.7.0/interfaces/IERC4626.sol";
import {IERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";
import {IYieldRepurchaseFacilityV2ClearinghouseCalculator} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2ClearinghouseCalculator.sol";
import {IYieldRepurchaseFacilityV2Lens} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Lens.sol";
import {IYieldRepurchaseFacilityV2View} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2View.sol";
import {IYieldRepurchaseRecipient} from "src/policies/interfaces/IYieldRepurchaseRecipient.sol";

// Libraries
import {LowLevelCall} from "@openzeppelin-5.7.0/utils/LowLevelCall.sol";
import {Math} from "@openzeppelin-5.7.0/utils/math/Math.sol";
import {BoundedStaticCall} from "src/libraries/BoundedStaticCall.sol";
import {SafeCall} from "src/libraries/SafeCall.sol";
import {YieldRepurchaseFacilityV2ClearinghouseReadLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ClearinghouseReadLib.sol";
import {YieldRepurchaseFacilityV2Constants} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2Constants.sol";
import {YieldRepurchaseFacilityV2MathLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2MathLib.sol";
import {YieldRepurchaseFacilityV2VaultLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2VaultLib.sol";

// Modules
import {CHREGv1} from "src/modules/CHREG/CHREG.v1.sol";

/// @title YieldRepurchaseFacilityV2Lens
/// @notice The derived read-only views of one YieldRepurchaseFacilityV2: the live yield
///         projection, the protocol reserve balance, the buyback pools and the daily
///         bid preview, the vault markets, the Clearinghouse component of the yield, and the
///         price gate.
/// @dev The lens holds no state. It reads the raw getters of the facility, the registered
///      vaults, the treasury, the Clearinghouse registry, the Clearinghouse interest
///      calculator the facility uses, and the bond auctioneer, and computes through the
///      internal libraries the facility computes with: `YieldRepurchaseFacilityV2MathLib`,
///      `YieldRepurchaseFacilityV2VaultLib`, and
///      `YieldRepurchaseFacilityV2ClearinghouseReadLib`. The price gate is evaluated by the
///      facility.
///
///      A read whose failure is part of the answer (a Clearinghouse, the calculator, a preview
///      whose failure the daily cycle absorbs) is made with a gas limit, and the remaining gas is
///      required to cover that limit before it (`_requireReadGas`). Such a read therefore fails
///      on account of the contract it reads, not of the gas the view was called with.
contract YieldRepurchaseFacilityV2Lens is IYieldRepurchaseFacilityV2Lens {
    /// @notice The facility the lens reads.
    IYieldRepurchaseFacilityV2View internal immutable _FACILITY;

    /// @notice Binds the lens to one facility.
    /// @dev Reverts with `IYieldRepurchaseFacilityV2Lens_ZeroAddress` if `facility_` is the
    ///      zero address.
    /// @param facility_ The facility.
    constructor(address facility_) {
        if (facility_ == address(0)) revert IYieldRepurchaseFacilityV2Lens_ZeroAddress();
        _FACILITY = IYieldRepurchaseFacilityV2View(facility_);
    }

    // ============ VIEW FUNCTIONS ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2Lens
    function facility() external view override returns (address) {
        return address(_FACILITY);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Lens
    /// @dev `deferred` is the condition under which the weekly reset of the facility defers
    ///      the week of the vault (`YieldRepurchaseFacilityV2YieldLib.beginWeeklyReset`):
    ///      the conversion rate of the vault is below the stored rate snapshot. With the
    ///      flag set, the Clearinghouse calculator is not called. With a zero rate snapshot the
    ///      vault is not read.
    ///
    ///      Reverts if:
    ///      - The vault is not registered.
    ///      - The read of the conversion rate reverts.
    ///      - The calculator is to be called and the remaining gas does not cover its gas limit
    ///        (`IYieldRepurchaseFacilityV2Lens_InsufficientReadGas`).
    function getNextYield(
        address vault_
    ) external view override returns (uint256 yield, bool deferred) {
        IYieldRepurchaseFacilityV2.ReserveAsset memory config = _FACILITY.getAssetConfig(vault_);

        uint256 vaultYield;
        uint256 lastRate = config.lastConversionRate;
        if (lastRate != 0) {
            uint256 currentRate = YieldRepurchaseFacilityV2VaultLib.conversionRate(
                config.vault,
                config.asyncRedeem,
                config.reserveDecimals
            );
            if (currentRate < lastRate) return (0, true);

            vaultYield = YieldRepurchaseFacilityV2MathLib.vaultYield(
                config.lastReserveBalance,
                lastRate,
                currentRate
            );
        }

        (uint256 clearinghouseYield, , , , ) = _clearinghouseYield(config);
        yield = YieldRepurchaseFacilityV2MathLib.projectNextYield(
            vaultYield,
            clearinghouseYield,
            config.yieldBuybackShare
        );
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Lens
    // The loop runs over the active Clearinghouses, activated only through the permissioned
    // CHREG module.
    // forge-lint: disable-next-item(calls-loop)
    function getReserveBalance(address vault_) external view override returns (uint256 balance) {
        IYieldRepurchaseFacilityV2.ReserveAsset memory config = _FACILITY.getAssetConfig(vault_);
        IYieldRepurchaseFacilityV2.Context memory context_ = _FACILITY.context();

        IERC20 shareToken = IERC20(config.shareToken);
        uint256 totalShares = shareToken.balanceOf(context_.trsry);

        CHREGv1 chreg = CHREGv1(context_.chreg);
        uint256 activeCount = chreg.activeCount();
        for (uint256 i; i < activeCount; ++i) {
            totalShares += shareToken.balanceOf(chreg.active(i));
        }

        balance = YieldRepurchaseFacilityV2VaultLib.sharesToAssets(
            vault_,
            config.asyncRedeem,
            totalShares
        );
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Lens
    /// @dev Reverts if:
    ///      - The vault is not registered.
    ///      - The calculator is to be called and the remaining gas does not cover its gas limit
    ///        (`IYieldRepurchaseFacilityV2Lens_InsufficientReadGas`).
    function getClearinghouseYield(
        address vault_
    )
        external
        view
        override
        returns (
            uint256 yield,
            uint256 interest,
            uint256 counted,
            uint256 registryLength,
            bool failed
        )
    {
        return _clearinghouseYield(_FACILITY.getAssetConfig(vault_));
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Lens
    /// @dev Reverts if the remaining gas does not cover the gas limit of a read of a Clearinghouse
    ///      or of the calculator before that read
    ///      (`IYieldRepurchaseFacilityV2Lens_InsufficientReadGas`).
    // The loop runs over the CHREG registry, which grows only through permissioned activations
    // forge-lint: disable-next-item(calls-loop)
    function getClearinghouseBreakdown()
        external
        view
        override
        returns (ClearinghouseEntry[] memory breakdown)
    {
        IYieldRepurchaseFacilityV2.Context memory context_ = _FACILITY.context();
        CHREGv1 chreg = CHREGv1(context_.chreg);

        uint256 length = chreg.registryCount();
        breakdown = new ClearinghouseEntry[](length);
        for (uint256 i; i < length; ++i) {
            breakdown[i] = _clearinghouseEntry(context_.clearinghouseCalculator, chreg.registry(i));
        }
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Lens
    function getBuybackPool(
        address vault_
    ) external view override returns (BuybackPool memory pool) {
        IYieldRepurchaseFacilityV2.ReserveAsset memory config = _FACILITY.getAssetConfig(vault_);

        pool.heldShares = _facilityBalance(config.shareToken);
        pool.heldReserve = _facilityBalance(config.reserve);
        pool.value =
            pool.heldReserve +
            YieldRepurchaseFacilityV2VaultLib.sharesToAssets(
                vault_,
                config.asyncRedeem,
                pool.heldShares
            );
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Lens
    /// @dev Follows the branches of `dailyBid` of `YieldRepurchaseFacilityV2BuybackPoolLib`.
    ///
    ///      The wrap of the idle reserve is counted as `previewDeposit` of the balance; the
    ///      redeem for a deficit is counted as `previewRedeem` of the smaller of
    ///      `previewWithdraw(deficit)` and the held shares. The daily cycle measures both as
    ///      balance deltas, which the checked self-calls require to be at least the previews.
    ///      The cycle reads these two previews inside the self-calls, whose failure it absorbs,
    ///      so a preview that fails counts as zero (`_previewReceived`). It reads the vault
    ///      directly everywhere else, and a revert of such a read reverts the view as it reverts
    ///      the cycle.
    ///
    ///      The comparison of the conversion rate with the rate snapshot is that of the daily
    ///      cycle (`YieldRepurchaseFacilityV2MathLib.minDailyCycleRate`). The cycle reverts below
    ///      that rate; the view returns a zero capacity.
    ///
    ///      Reverts if:
    ///      - The vault is not registered.
    ///      - The read of the conversion rate, the valuation of the held shares, or the conversion
    ///        of the bid or of the deficit into shares reverts.
    ///      - The remaining gas does not cover one of the two previews
    ///        (`IYieldRepurchaseFacilityV2Lens_InsufficientReadGas`).
    function previewDailyBid(
        address vault_
    ) external view override returns (uint256 capacity, uint256 daysRemaining) {
        IYieldRepurchaseFacilityV2.ReserveAsset memory config = _FACILITY.getAssetConfig(vault_);
        daysRemaining = _nextDaysRemaining();

        // The daily cycle reverts at such a rate and is skipped, so it opens no market
        if (
            YieldRepurchaseFacilityV2VaultLib.conversionRate(
                vault_,
                config.asyncRedeem,
                config.reserveDecimals
            ) < YieldRepurchaseFacilityV2MathLib.minDailyCycleRate(config.lastConversionRate)
        ) return (0, daysRemaining);

        uint256 heldShares = _facilityBalance(config.shareToken);
        uint256 heldReserve = _facilityBalance(config.reserve);
        IERC4626 vault = IERC4626(vault_);

        if (config.sellShares) {
            if (heldReserve != 0)
                heldShares += _previewReceived(
                    vault_,
                    heldShares,
                    abi.encodeCall(IERC4626.previewDeposit, (heldReserve))
                );

            uint256 bidAmount = YieldRepurchaseFacilityV2VaultLib.sharesToAssets(
                vault_,
                config.asyncRedeem,
                heldShares
            ) / daysRemaining;
            if (bidAmount == 0) return (0, daysRemaining);

            uint256 capacityShares = YieldRepurchaseFacilityV2VaultLib.assetsToShares(
                vault_,
                config.asyncRedeem,
                bidAmount
            );
            return (capacityShares < heldShares ? capacityShares : heldShares, daysRemaining);
        }

        uint256 bid = (heldReserve + vault.previewRedeem(heldShares)) / daysRemaining;
        if (bid == 0) return (0, daysRemaining);

        if (heldReserve < bid) {
            uint256 deficit = bid - heldReserve;
            uint256 sharesNeeded = vault.previewWithdraw(deficit);
            uint256 sharesToRedeem = sharesNeeded > heldShares ? heldShares : sharesNeeded;
            uint256 redeemed = sharesToRedeem == 0
                ? 0
                : _previewReceived(
                    vault_,
                    heldReserve,
                    abi.encodeCall(IERC4626.previewRedeem, (sharesToRedeem))
                );

            if (redeemed < deficit) bid = heldReserve + redeemed;
        }

        return (bid, daysRemaining);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Lens
    function getVaultMarket(
        address vault_
    ) external view override returns (bool tracked, uint256 marketId, bool live) {
        (tracked, marketId) = _FACILITY.trackedMarket(vault_);
        if (tracked) live = IBondAuctioneer(_FACILITY.bondAuctioneer()).isLive(marketId);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Lens
    /// @dev A market whose vault has been de-registered or replaced reports the zero
    ///      address: the route of the vault no longer exists.
    ///
    ///      Reverts if the read of the route fails for another reason, with the revert data of the
    ///      read: empty for a read that runs out of gas.
    function marketReserve(uint256 marketId_) external view override returns (address reserve) {
        address vault = _FACILITY.marketVault(marketId_);
        if (vault == address(0)) return address(0);

        try IYieldRepurchaseRecipient(address(_FACILITY)).getVaultConfig(vault) returns (
            IYieldRepurchaseRecipient.VaultConfig memory route
        ) {
            return route.asset;
        } catch (bytes memory reason) {
            // The conversion keeps the first four bytes, the selector of the error; a shorter
            // reason is padded with zeros and does not match
            // forge-lint: disable-next-line(unsafe-typecast)
            bytes4 selector = bytes4(reason);
            if (
                selector !=
                IYieldRepurchaseRecipient.YieldRepurchaseRecipient_VaultNotRegistered.selector
            ) LowLevelCall.bubbleRevert(reason);

            return address(0);
        }
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Lens
    /// @dev Forwards `evaluatePriceGate` of the facility, without the OHM price it returns, and
    ///      reverts with its revert data when it reverts.
    function priceGate()
        external
        view
        override
        returns (bool open, uint256 gatePrice, uint256 backing)
    {
        // The OHM price is an input of the markets, not a value the gate compares
        // forge-lint: disable-next-line(unused-return)
        (open, , gatePrice, backing) = _FACILITY.evaluatePriceGate();
    }

    // ============ HELPERS ============ //

    /// @notice Returns the Clearinghouse interest a weekly reset running now would credit to a
    ///         vault, with the answer of the calculator it is derived from.
    /// @dev Mirrors `_clearinghouseYield` of `YieldRepurchaseFacilityV2YieldLib`: the same read
    ///      of the calculator with the CHREG module the facility passes, the cap, and zero for a
    ///      failed call. The weekly reset passes over a disabled asset, so nothing is read for
    ///      one.
    ///
    ///      The read is made in the call of the view, in which neither the CHREG module nor a
    ///      Clearinghouse was accessed before, so the calculator pays the gas of a first access
    ///      for each (EIP-2929). The weekly reset makes the read inside the beat, after the
    ///      state accesses of the steps before it, at that gas or less. The call of the view
    ///      therefore fails at the registry length at which the call of the weekly reset fails,
    ///      or at a shorter one.
    ///
    ///      The gas that covers the gas limit of the calculator is required before the call, so a
    ///      failed call is a failure at that limit.
    /// @param config_ The configuration of the vault.
    /// @return yield The credited interest, in reserve units.
    /// @return interest The interest the calculator reports, in reserve units.
    /// @return counted The number of Clearinghouses the calculator counts for the reserve.
    /// @return registryLength The number of registry entries the calculator walked.
    /// @return failed Whether the call of the calculator failed.
    function _clearinghouseYield(
        IYieldRepurchaseFacilityV2.ReserveAsset memory config_
    )
        private
        view
        returns (
            uint256 yield,
            uint256 interest,
            uint256 counted,
            uint256 registryLength,
            bool failed
        )
    {
        IYieldRepurchaseFacilityV2.Context memory context_ = _FACILITY.context();
        address calculator = context_.clearinghouseCalculator;
        if (
            !config_.isAssetEnabled ||
            config_.clearinghouseYieldCap == 0 ||
            calculator == address(0)
        ) return (0, 0, 0, 0, false);

        _requireReadGas(YieldRepurchaseFacilityV2ClearinghouseReadLib.CALCULATOR_GAS_REQUIREMENT);
        bool success;
        (
            success,
            interest,
            counted,
            registryLength,

        ) = YieldRepurchaseFacilityV2ClearinghouseReadLib.readWeeklyReserveInterest(
            calculator,
            address(_FACILITY),
            context_.chreg,
            config_.reserve
        );
        yield = Math.min(interest, config_.clearinghouseYieldCap);
        failed = !success;
    }

    /// @notice Returns the breakdown entry of one Clearinghouse.
    /// @dev The named reserve, the counted reserve, and the receivables are the reads of
    ///      `YieldRepurchaseFacilityV2ClearinghouseReadLib`, which the facility and the
    ///      calculator make. The named reserve and the receivables are read for every status.
    ///
    ///      The gas of a getter depends on the state accessed before it in the transaction
    ///      (EIP-2929), so the order of the reads decides whether a getter fits its gas limit. A
    ///      read that succeeds leaves the state it read accessed; a read that reverts or runs out
    ///      of gas leaves no access behind. The order is that of the calculator for the status:
    ///      - `Default`: `reserve()`, which is also the named reserve, then the receivables.
    ///      - `Included`: the receivables. The calculator does not read `reserve()`, so the
    ///        named reserve is read last.
    ///      - `Excluded`: the calculator reads nothing. The order is that of `Default`, the
    ///        status `resetClearinghouse` returns the Clearinghouse to.
    ///
    ///      The calculator is called before the receivables are read here, so its read of them
    ///      follows the same accesses as in a call of its own. That read leaves them accessed
    ///      only when it succeeds, so the read made here has the same outcome.
    ///
    ///      The accesses of the entries before this one remain. They change an answer only for a
    ///      Clearinghouse that reads state in common with another one.
    // Called for each entry of the CHREG registry, which grows only through permissioned
    // activations
    // forge-lint: disable-next-item(calls-loop)
    function _clearinghouseEntry(
        address calculator_,
        address clearinghouse_
    ) private view returns (ClearinghouseEntry memory entry) {
        entry.clearinghouse = clearinghouse_;

        (IYieldRepurchaseFacilityV2.ClearinghouseStatus status, address includedReserve) = _FACILITY
            .clearinghouseStatus(clearinghouse_);
        entry.status = status;

        // `countedReserve` reads `reserve()` for the default status, and nothing for the others
        _requireReadGas(YieldRepurchaseFacilityV2ClearinghouseReadLib.READ_GAS_REQUIREMENT);
        entry.reserve = YieldRepurchaseFacilityV2ClearinghouseReadLib.countedReserve(
            clearinghouse_,
            status,
            includedReserve
        );
        if (status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Default)
            entry.namedReserve = entry.reserve;
        else if (status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded)
            entry.namedReserve = YieldRepurchaseFacilityV2ClearinghouseReadLib.readNamedReserve(
                clearinghouse_
            );

        if (entry.reserve != address(0)) {
            entry.vault = IYieldRepurchaseRecipient(address(_FACILITY)).getAssetVault(
                entry.reserve
            );
            entry.interest = _clearinghouseInterest(calculator_, clearinghouse_);
        }

        _requireReadGas(YieldRepurchaseFacilityV2ClearinghouseReadLib.READ_GAS_REQUIREMENT);
        (
            entry.receivablesReadable,
            entry.receivables
        ) = YieldRepurchaseFacilityV2ClearinghouseReadLib.readPrincipalReceivables(clearinghouse_);

        if (status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included) {
            _requireReadGas(YieldRepurchaseFacilityV2ClearinghouseReadLib.READ_GAS_REQUIREMENT);
            entry.namedReserve = YieldRepurchaseFacilityV2ClearinghouseReadLib.readNamedReserve(
                clearinghouse_
            );
        }
        entry.offset = _FACILITY.clearinghouseOffset(clearinghouse_);
    }

    /// @notice Returns the weekly interest the calculator reports for one Clearinghouse; zero
    ///         when no calculator is set or its call fails.
    /// @dev The gas that covers the gas limit of the calculator is required before the call.
    function _clearinghouseInterest(
        address calculator_,
        address clearinghouse_
    ) private view returns (uint256 interest) {
        if (calculator_ == address(0)) return 0;

        _requireReadGas(YieldRepurchaseFacilityV2ClearinghouseReadLib.CALCULATOR_GAS_REQUIREMENT);
        (, interest, ) = BoundedStaticCall.readUint256(
            calculator_,
            YieldRepurchaseFacilityV2Constants.CLEARINGHOUSE_CALCULATOR_GAS_LIMIT,
            abi.encodeCall(
                IYieldRepurchaseFacilityV2ClearinghouseCalculator.clearinghouseInterest,
                (
                    address(_FACILITY),
                    clearinghouse_,
                    YieldRepurchaseFacilityV2Constants.CLEARINGHOUSE_INTEREST_PERIOD
                )
            )
        );
    }

    /// @notice Returns the amount that the wrap or the redeem of a daily cycle adds to a balance
    ///         of the facility, as the vault previews it; zero when the preview makes the wrap or
    ///         the redeem fail.
    /// @dev `wrapReserve` and `redeemChecked` of `YieldRepurchaseFacilityV2BuybackPoolLib` read
    ///      the preview first and then require the balance to grow by at least that amount. They
    ///      fail, and the daily cycle goes on without the amount, when:
    ///      - The preview reverts.
    ///      - It returns less than one ABI word. The facility decodes the first word of a longer
    ///        answer, and so does this function.
    ///      - The balance cannot grow by the previewed amount within `uint256`.
    ///
    ///      The preview is handed the step gas limit of the facility, and the daily cycle hands it
    ///      less. A preview that does not answer within the limit here therefore fails in the cycle
    ///      as well when its state accesses cost the same there. They can cost less (EIP-2929): the
    ///      cycle runs after other calls of its transaction, and the sender of the beat can make
    ///      calls that read the same state before it. The preview can then answer in the cycle,
    ///      while this function returns zero.
    ///
    ///      The gas required before the preview is the gas with which the facility hands a step its
    ///      whole limit.
    /// @param vault_ The vault.
    /// @param balance_ The balance the amount is received on.
    /// @param callData_ The calldata of the preview.
    /// @return amount The previewed amount, or zero.
    function _previewReceived(
        address vault_,
        uint256 balance_,
        bytes memory callData_
    ) private view returns (uint256 amount) {
        uint256 gasLimit = _FACILITY.stepGasLimit();
        // required = gasLimit + gasLimit / 63 (floor) + margin, all in gas units
        _requireReadGas(
            gasLimit +
                gasLimit /
                YieldRepurchaseFacilityV2Constants.STEP_GAS_RETENTION_DIVISOR +
                YieldRepurchaseFacilityV2Constants.STEP_GAS_MARGIN
        );

        (bool success, bytes memory data) = SafeCall.safeStaticCall(
            vault_,
            gasLimit,
            YieldRepurchaseFacilityV2Constants.MAX_RETURNDATA_LENGTH,
            callData_
        );
        if (!success || data.length < BoundedStaticCall.ABI_WORD_SIZE) return 0;

        amount = abi.decode(data, (uint256));
        if (amount > type(uint256).max - balance_) return 0;
    }

    /// @notice Reverts unless the remaining gas is at least `required_`.
    /// @dev A read that is handed less than its gas limit can fail, or be answered differently,
    ///      for lack of gas. The check covers the one read that follows it.
    // Reached from the loop over the CHREG registry, where a shortage of gas rejects the whole
    // answer rather than one entry
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _requireReadGas(uint256 required_) private view {
        uint256 available = gasleft();
        if (available < required_)
            revert IYieldRepurchaseFacilityV2Lens_InsufficientReadGas(required_, available);
    }

    /// @notice Returns the number of daily cycles remaining in the week at the next daily
    ///         cycle, including that one.
    /// @dev The next daily cycle runs at the next epoch that is a multiple of three; the
    ///      21st epoch performs the weekly reset first, which wraps the counter to zero.
    function _nextDaysRemaining() private view returns (uint256) {
        uint48 epoch = _FACILITY.epoch();
        // The next multiple of three above the counter: the epoch of the next daily cycle
        uint48 nextDailyEpoch = epoch +
            (YieldRepurchaseFacilityV2Constants.EPOCHS_PER_DAY -
                (epoch % YieldRepurchaseFacilityV2Constants.EPOCHS_PER_DAY));
        if (nextDailyEpoch == YieldRepurchaseFacilityV2Constants.EPOCH_LENGTH) nextDailyEpoch = 0;

        return
            YieldRepurchaseFacilityV2Constants.DAYS_PER_WEEK -
            uint256(nextDailyEpoch / YieldRepurchaseFacilityV2Constants.EPOCHS_PER_DAY);
    }

    /// @notice Returns the facility's `token_` balance.
    function _facilityBalance(address token_) private view returns (uint256) {
        return IERC20(token_).balanceOf(address(_FACILITY));
    }
}
