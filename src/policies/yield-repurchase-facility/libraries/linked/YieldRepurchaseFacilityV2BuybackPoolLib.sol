// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Interfaces
import {IERC4626} from "@openzeppelin-5.7.0/interfaces/IERC4626.sol";
import {IERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";
import {IYieldRepurchaseFacilityV2Steps} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Steps.sol";

// Libraries
import {SafeERC20} from "@openzeppelin-5.7.0/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin-5.7.0/utils/math/Math.sol";
import {SafeCall} from "src/libraries/SafeCall.sol";
import {YieldRepurchaseFacilityV2Constants} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2Constants.sol";
import {YieldRepurchaseFacilityV2MathLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2MathLib.sol";
import {YieldRepurchaseFacilityV2StepGasLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2StepGasLib.sol";
import {YieldRepurchaseFacilityV2VaultLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2VaultLib.sol";

/// @title YieldRepurchaseFacilityV2BuybackPoolLib
/// @notice An external library that sizes what enters and what leaves the buyback pool of a
///         vault of the YieldRepurchaseFacilityV2 (the facility's balances of the vault's
///         shares and of its reserve token): the treasury withdrawals that fund the pool,
///         checked against the rate snapshot of the vault, and the daily bid that spends it.
///         It also performs the checked vault interactions of the daily cycle: the wrap of
///         the idle reserve and the redeem for a deficit.
/// @dev The library is deployed separately and reached through `DELEGATECALL`, so the
///      facility is `address(this)`: the daily cycle reads the balances of the facility, the
///      vault is called by the facility, and the emitted events and the errors belong to
///      the facility interface. The daily cycle reaches the checked interactions through
///      calls to the facility's own `IYieldRepurchaseFacilityV2Steps` functions, which
///      isolate them: a failure is reported with an event and the cycle continues. The
///      library holds no state. Of the treasury it reads the balance of the share token
///      (`quoteWithdrawal`), and the transfer of the quoted shares stays with the facility.
library YieldRepurchaseFacilityV2BuybackPoolLib {
    using SafeERC20 for IERC20;

    /// @notice Sizes a treasury withdrawal of vault shares that covers a reserve amount, and
    ///         checks the answers of the vault against its rate snapshot.
    /// @dev Every treasury withdrawal of the facility is sized here: the yield of a weekly
    ///      reset, a seed of `seedCycle`, and the backing of the burned OHM.
    ///
    ///      The share amount is what the vault reports for `amount_`, rounded up
    ///      (`YieldRepurchaseFacilityV2VaultLib.assetsToShares`), limited to the treasury
    ///      balance of the share token. The value is what the vault reports for that share
    ///      amount, rounded down (`YieldRepurchaseFacilityV2VaultLib.sharesToAssets`). Both
    ///      follow the redemption class of the vault.
    ///
    ///      The two answers come from two functions of the vault, so each is compared with the
    ///      stored rate snapshot on its own: the share amount before the treasury balance
    ///      limits it, with the shares `amount_` is worth at the snapshot, and the value with
    ///      the value of the limited share amount at the snapshot
    ///      (`YieldRepurchaseFacilityV2MathLib.maxWithdrawalShares` and `minWithdrawalValue`,
    ///      which hold the tolerance and the rounding). An amount for which the vault reports
    ///      fewer shares, or shares of a higher value, than the snapshot gives is accepted: it
    ///      withdraws no more than the snapshot allows.
    ///
    ///      The rate snapshot of a registered vault is not zero: `addAsset` and each refresh of
    ///      the snapshots reject a zero rate, and a weekly reset stores no rate below the stored
    ///      one (`YieldRepurchaseFacilityV2YieldLib`). `maxWithdrawalShares` divides by it.
    ///
    ///      Reverts if:
    ///      - The share valuation of the vault or the `balanceOf` read of its share token
    ///        reverts.
    ///      - The vault reports more shares for `amount_` than the snapshot allows
    ///        (`IYieldRepurchaseFacilityV2_WithdrawalSharesTooHigh`), whether or not the
    ///        treasury holds them.
    ///      - The vault reports a lower value for the shares than the snapshot allows
    ///        (`IYieldRepurchaseFacilityV2_WithdrawalValueTooLow`).
    /// @param config_ The configuration storage of the vault.
    /// @param trsry_ The treasury.
    /// @param amount_ The reserve amount to cover, in reserve units.
    /// @return shares The share amount to withdraw; zero when the vault reports no shares for
    ///         the amount or the treasury holds none.
    /// @return value The value of `shares`, in reserve units.
    /// @return requested The share amount the vault reports for `amount_`, above `shares` when
    ///         the treasury balance does not cover it.
    // Reached from a loop over admin-supplied seeds, where a withdrawal that fails a check must
    // reject the whole seeding.
    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function quoteWithdrawal(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        address trsry_,
        uint256 amount_
    ) external view returns (uint256 shares, uint256 value, uint256 requested) {
        address vault_ = config_.vault;
        bool asyncRedeem = config_.asyncRedeem;
        uint8 reserveDecimals = config_.reserveDecimals;
        uint256 lastRate = config_.lastConversionRate;

        requested = YieldRepurchaseFacilityV2VaultLib.assetsToShares(vault_, asyncRedeem, amount_);
        uint256 maximum = YieldRepurchaseFacilityV2MathLib.maxWithdrawalShares(
            amount_,
            lastRate,
            reserveDecimals
        );
        if (requested > maximum)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_WithdrawalSharesTooHigh(
                vault_,
                requested,
                maximum
            );

        shares = Math.min(requested, IERC20(config_.shareToken).balanceOf(trsry_));
        if (shares == 0) return (0, 0, requested);

        value = YieldRepurchaseFacilityV2VaultLib.sharesToAssets(vault_, asyncRedeem, shares);
        uint256 minimum = YieldRepurchaseFacilityV2MathLib.minWithdrawalValue(
            shares,
            lastRate,
            reserveDecimals
        );
        if (value < minimum)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_WithdrawalValueTooLow(
                vault_,
                value,
                minimum
            );
    }

    /// @notice Sizes the daily bid of a vault from the facility's balances and prepares
    ///         the payout for it.
    /// @dev The conversion rate of the vault is compared with its rate snapshot first, before
    ///      the reserve is wrapped or a share redeemed: the bid of the pool and the price of a
    ///      market that pays out shares both follow the rate. The daily cycle stops at a rate
    ///      below the snapshot by more than the tolerance
    ///      (`YieldRepurchaseFacilityV2MathLib.minDailyCycleRate`); within the tolerance it
    ///      goes on, while a weekly reset is deferred at any rate below the snapshot.
    ///
    ///      The bid is the pool value divided by `daysRemaining_` (floor). For a
    ///      sell-shares asset the idle reserve balance is wrapped into vault shares
    ///      first, the pool value is the value of the held shares, and the capacity is
    ///      the smaller of the share amount covering the bid and the held shares,
    ///      denominated in shares; both conversions follow the redemption class of the
    ///      vault (`YieldRepurchaseFacilityV2VaultLib`). Otherwise the pool value is the
    ///      held reserve plus the redeemable value of the held shares, the reserve
    ///      shortfall of the bid is redeemed from the held shares, and the bid is clamped
    ///      to the reserve actually held when the redeem falls short. A zero bid or
    ///      capacity is returned as zero, and the caller opens no market.
    ///
    ///      Reverts if:
    ///      - The conversion rate of the vault is below its rate snapshot by more than the
    ///        tolerance (`IYieldRepurchaseFacilityV2_ConversionRateBelowSnapshot`).
    ///      - A read of the vault or a `balanceOf` read of its share token or its reserve
    ///        reverts.
    ///      - The wrap or the redeem fails in a short step
    ///        (`YieldRepurchaseFacilityV2StepGasLib.requireFullStepGas`).
    /// @param config_ The configuration storage of the vault.
    /// @param daysRemaining_ The number of daily cycles remaining in the week, including
    ///        this one; at least one.
    /// @return capacity The market capacity, in payout token units: the share amount for
    ///         a sell-shares asset, the reserve amount otherwise; zero when the day's
    ///         market is skipped.
    function dailyBid(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        uint256 daysRemaining_
    ) external returns (uint256 capacity) {
        address vault_ = config_.vault;
        _requireDailyCycleRate(config_, vault_);

        address reserve_ = config_.reserve;
        address shareToken = config_.shareToken;

        if (config_.sellShares) {
            _wrapIdleReserve(vault_, reserve_);

            bool asyncRedeem = config_.asyncRedeem;
            uint256 heldShares = _selfBalance(shareToken);
            uint256 bidAmount = YieldRepurchaseFacilityV2VaultLib.sharesToAssets(
                vault_,
                asyncRedeem,
                heldShares
            ) / daysRemaining_;
            if (bidAmount == 0) return 0;

            return
                Math.min(
                    YieldRepurchaseFacilityV2VaultLib.assetsToShares(
                        vault_,
                        asyncRedeem,
                        bidAmount
                    ),
                    heldShares
                );
        }

        uint256 currentReserve = _selfBalance(reserve_);
        uint256 heldSharesReserveMode = _selfBalance(shareToken);

        uint256 bid = (currentReserve + IERC4626(vault_).previewRedeem(heldSharesReserveMode)) /
            daysRemaining_;
        if (bid == 0) return 0;

        if (currentReserve < bid) {
            uint256 deficit = bid - currentReserve;
            uint256 redeemed = _redeemForDeficit(vault_, deficit, heldSharesReserveMode);

            if (redeemed < deficit) {
                bid = currentReserve + redeemed;
            }
        }

        return bid;
    }

    /// @notice Deposits the facility's reserve into the vault, verifies the minted shares
    ///         against the preview, and leaves the vault no allowance of the reserve.
    /// @dev `previewDeposit` is read once, before the approval. An amount that previews to
    ///      zero shares is not deposited: the function returns without an approval and
    ///      without a call of `deposit`, and the reserve stays on the facility. The received
    ///      amount is measured as the balance delta of the share token.
    ///
    ///      The exact amount is approved to the vault for the deposit. After the deposit the
    ///      allowance of the vault is read, and what a vault left of it, by taking less than
    ///      the approved amount, is reset with a zero approval. A vault that took the approved
    ///      amount costs the read alone. The caller isolates the wrap (`_wrapIdleReserve`): a
    ///      wrap that reverts, at the deposit or at a check that follows it, reverts the
    ///      approval with it.
    ///
    ///      The zero approval is made only when an allowance is left. With a reserve token
    ///      that rejects a zero approval, the wrap of a vault that leaves an allowance reverts
    ///      at each daily cycle, and the reserve stays idle on the facility; the wrap of a
    ///      vault that takes the approved amount is not affected.
    ///
    ///      Reverts if:
    ///      - The `previewDeposit`, the approval, or the deposit reverts.
    ///      - The `allowance` read of the reserve reverts, or the vault left an allowance and
    ///        the zero approval fails.
    ///      - The received shares are below `previewDeposit(amount_)`
    ///        (`IYieldRepurchaseFacilityV2_InsufficientDeposit`).
    /// @param config_ The configuration storage of the vault.
    /// @param amount_ The reserve amount to deposit.
    function wrapReserve(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        uint256 amount_
    ) external {
        address vault_ = config_.vault;

        uint256 expected = IERC4626(vault_).previewDeposit(amount_);
        // A dust amount below the rounding threshold of the vault stays idle
        if (expected == 0) return;

        address shareToken = config_.shareToken;
        IERC20 reserve = IERC20(config_.reserve);
        uint256 sharesBefore = _selfBalance(shareToken);
        reserve.forceApprove(vault_, amount_);
        // The received shares are measured as the share balance delta below
        // forge-lint: disable-next-line(unused-return)
        IERC4626(vault_).deposit(amount_, address(this));
        // A vault that took less than the approved amount keeps no allowance
        if (reserve.allowance(address(this), vault_) != 0) reserve.forceApprove(vault_, 0);
        uint256 received = _selfBalance(shareToken) - sharesBefore;

        if (received < expected)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_InsufficientDeposit(
                vault_,
                expected,
                received
            );
    }

    /// @notice Redeems vault shares held by the facility and verifies the received
    ///         reserve against the preview.
    /// @dev The received amount is measured as the reserve balance delta.
    ///
    ///      A vault whose share token is a separate contract (ERC7575) may take the
    ///      redeemed shares through the share token allowance of the vault; the standard
    ///      does not fix that mechanism. The exact share amount is therefore approved to
    ///      such a vault for the call, and the allowance is reset to zero afterwards. A
    ///      vault that is its own share token redeems the shares of the calling owner
    ///      without an allowance.
    ///
    ///      Reverts if:
    ///      - The redeem reverts.
    ///      - The received reserve is below `previewRedeem(shares_)`
    ///        (`IYieldRepurchaseFacilityV2_InsufficientRedeem`).
    /// @param config_ The configuration storage of the vault.
    /// @param shares_ The share amount to redeem.
    /// @return received The reserve amount received.
    function redeemChecked(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        uint256 shares_
    ) external returns (uint256 received) {
        address vault_ = config_.vault;
        address reserve_ = config_.reserve;
        address shareToken = config_.shareToken;
        bool externalShareToken = shareToken != vault_;

        uint256 expected = IERC4626(vault_).previewRedeem(shares_);
        uint256 reserveBefore = _selfBalance(reserve_);
        if (externalShareToken) IERC20(shareToken).forceApprove(vault_, shares_);
        // The received reserve is measured as the reserve balance delta below
        // forge-lint: disable-next-line(unused-return)
        IERC4626(vault_).redeem(shares_, address(this), address(this));
        if (externalShareToken) IERC20(shareToken).forceApprove(vault_, 0);
        received = _selfBalance(reserve_) - reserveBefore;

        if (received < expected)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_InsufficientRedeem(
                vault_,
                expected,
                received
            );
    }

    /// @notice Reverts when the conversion rate of a vault is below its rate snapshot by more
    ///         than the tolerance.
    /// @dev Reverts if:
    ///      - The rate is below `YieldRepurchaseFacilityV2MathLib.minDailyCycleRate` of the
    ///        snapshot (`IYieldRepurchaseFacilityV2_ConversionRateBelowSnapshot`).
    ///      - The read of the rate reverts.
    function _requireDailyCycleRate(
        IYieldRepurchaseFacilityV2.ReserveAsset storage config_,
        address vault_
    ) private view {
        uint256 lastRate = config_.lastConversionRate;
        uint256 currentRate = YieldRepurchaseFacilityV2VaultLib.conversionRate(
            vault_,
            config_.asyncRedeem,
            config_.reserveDecimals
        );
        if (currentRate < YieldRepurchaseFacilityV2MathLib.minDailyCycleRate(lastRate))
            revert IYieldRepurchaseFacilityV2
                .IYieldRepurchaseFacilityV2_ConversionRateBelowSnapshot(
                    vault_,
                    currentRate,
                    lastRate
                );
    }

    /// @notice Wraps the facility's idle reserve balance into vault shares through the
    ///         checked self-call `selfWrapReserve`.
    /// @dev The vault is not called here: a zero balance returns, and any other balance is
    ///      handed to the self-call, which reads `previewDeposit` itself (`wrapReserve`). On a
    ///      failed wrap, a `previewDeposit` that reverts included, the reserve is kept,
    ///      `ReserveWrapFailed` is emitted, the wrap is retried at the following daily cycle,
    ///      and the daily cycle goes on with the shares the facility holds. A dust balance
    ///      that previews to zero shares is skipped by the self-call without an event and
    ///      stays on the facility until the balance grows past the vault's rounding threshold.
    ///
    ///      Reverts if the wrap fails in a short step
    ///      (`YieldRepurchaseFacilityV2StepGasLib.requireFullStepGas`).
    function _wrapIdleReserve(address vault_, address reserve_) private {
        uint256 idleReserve = _selfBalance(reserve_);
        if (idleReserve == 0) return;

        (bool success, bytes memory reason) = _selfCall(
            abi.encodeCall(IYieldRepurchaseFacilityV2Steps.selfWrapReserve, (vault_, idleReserve))
        );
        // The failed self-call rolled back the deposit, so the reserve is still held
        if (!success) {
            YieldRepurchaseFacilityV2StepGasLib.requireFullStepGas();
            emit IYieldRepurchaseFacilityV2.ReserveWrapFailed(vault_, idleReserve, reason);
        }
    }

    /// @notice Redeems held shares to cover a reserve deficit of the daily bid.
    /// @dev The share amount is `previewWithdraw(deficit_)` (rounded up by the vault),
    ///      capped at the held shares.
    function _redeemForDeficit(
        address vault_,
        uint256 deficit_,
        uint256 heldShares_
    ) private returns (uint256 redeemed) {
        uint256 sharesNeeded = IERC4626(vault_).previewWithdraw(deficit_);
        uint256 sharesToRedeem = sharesNeeded > heldShares_ ? heldShares_ : sharesNeeded;

        redeemed = _redeemShares(vault_, sharesToRedeem);
    }

    /// @notice Redeems vault shares through the checked self-call `selfRedeemChecked`.
    /// @dev On a failed redeem the shares are kept, `RedeemFailed` is emitted, and zero
    ///      is reported as the received amount.
    ///
    ///      Reverts if the redeem fails in a short step
    ///      (`YieldRepurchaseFacilityV2StepGasLib.requireFullStepGas`).
    /// @return received The reserve amount received.
    function _redeemShares(address vault_, uint256 shares_) private returns (uint256 received) {
        if (shares_ == 0) return 0;

        (bool success, bytes memory data) = _selfCall(
            abi.encodeCall(IYieldRepurchaseFacilityV2Steps.selfRedeemChecked, (vault_, shares_))
        );
        if (!success) {
            // The failed self-call rolled back the redeem, so all shares are still held
            YieldRepurchaseFacilityV2StepGasLib.requireFullStepGas();
            emit IYieldRepurchaseFacilityV2.RedeemFailed(vault_, shares_, data);
            return 0;
        }
        // The success returndata is the one-word return of `selfRedeemChecked`, well
        // below the `MAX_RETURNDATA_LENGTH` cap
        return abi.decode(data, (uint256));
    }

    /// @notice Performs an isolated call to the facility itself that forwards the
    ///         remaining gas and no value, and captures the returndata truncated to
    ///         `MAX_RETURNDATA_LENGTH` bytes.
    /// @return success Whether the call succeeded.
    /// @return data The captured returndata, truncated to `MAX_RETURNDATA_LENGTH` bytes.
    function _selfCall(bytes memory callData_) private returns (bool success, bytes memory data) {
        return
            SafeCall.safeCall(
                address(this),
                gasleft(),
                0,
                YieldRepurchaseFacilityV2Constants.MAX_RETURNDATA_LENGTH,
                callData_
            );
    }

    /// @notice Returns the facility's own `token_` balance.
    function _selfBalance(address token_) private view returns (uint256) {
        return IERC20(token_).balanceOf(address(this));
    }
}
