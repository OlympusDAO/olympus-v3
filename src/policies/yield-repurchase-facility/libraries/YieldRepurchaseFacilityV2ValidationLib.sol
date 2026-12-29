// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Interfaces
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";

// Libraries
import {YieldRepurchaseFacilityV2ClearinghouseReadLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ClearinghouseReadLib.sol";
import {YieldRepurchaseFacilityV2Constants} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2Constants.sol";

/// @title YieldRepurchaseFacilityV2ValidationLib
/// @notice An internal library of the value rules of the YieldRepurchaseFacilityV2
///         configuration: the bounds of the market parameters and of the yield buyback
///         share, the non-zero weekly yield cap, the receivables bound of a Clearinghouse
///         offset, the gas requirement of a read of a Clearinghouse that decides a change, the
///         compare-and-set rule of a next-yield correction, the status conditions of an asset,
///         the conditions of a change of its sell-shares mode, and the conditions of the
///         exclusion of a Clearinghouse.
/// @dev The functions are internal and take values, so they are compiled into the
///      facility, into its linked libraries, and into the configuration policy: each
///      value rule is defined once, and the setters of the facility and the validation
///      functions of the configuration policy reject the same values with the same
///      errors, which belong to the facility interface. The Clearinghouse receivables are
///      read through `YieldRepurchaseFacilityV2ClearinghouseReadLib`.
library YieldRepurchaseFacilityV2ValidationLib {
    /// @notice Reverts unless the share is at most 100% (`1e18`).
    /// @param share_ The yield buyback share (`1e18` = 100%).
    function requireValidYieldBuybackShare(uint256 share_) internal pure {
        if (share_ > YieldRepurchaseFacilityV2Constants.ONE_HUNDRED_PERCENT)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_YieldBuybackShareTooHigh();
    }

    /// @notice Reverts when a weekly yield cap is zero.
    /// @param weeklyYieldCap_ The weekly yield cap, in reserve units per weekly reset.
    function requireNonzeroWeeklyYieldCap(uint128 weeklyYieldCap_) internal pure {
        if (weeklyYieldCap_ == 0)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ZeroWeeklyYieldCap();
    }

    /// @notice Reverts unless the discount is less than 100% (`1e18`).
    /// @param initialDiscount_ The initial discount (`1e18` = 100%).
    function requireValidInitialDiscount(uint256 initialDiscount_) internal pure {
        if (initialDiscount_ >= YieldRepurchaseFacilityV2Constants.ONE_HUNDRED_PERCENT)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_InitialDiscountTooHigh();
    }

    /// @notice Reverts unless the premium is at or below 1,000% (`10e18`).
    /// @param maxPricePremium_ The max price premium (`1e18` = 100%).
    function requireValidMaxPricePremium(uint256 maxPricePremium_) internal pure {
        if (maxPricePremium_ > YieldRepurchaseFacilityV2Constants.MAX_PRICE_PREMIUM_LIMIT)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_MaxPricePremiumTooHigh();
    }

    /// @notice Reverts unless the remaining gas covers one read of a Clearinghouse in full
    ///         (`YieldRepurchaseFacilityV2ClearinghouseReadLib.hasReadGas`).
    /// @dev Called before each read of a Clearinghouse whose answer decides a change of the
    ///      configuration. A read that is handed less than its gas limit can fail for lack of
    ///      gas, and a Clearinghouse can answer by the gas it is handed: either would let the gas
    ///      of the caller decide the change. With the requirement met, the read is handed its
    ///      whole limit.
    ///
    ///      Reverts if the remaining gas is below
    ///      `YieldRepurchaseFacilityV2ClearinghouseReadLib.READ_GAS_REQUIREMENT`
    ///      (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    function requireClearinghouseReadGas() internal view {
        (bool sufficient, uint256 available) = YieldRepurchaseFacilityV2ClearinghouseReadLib
            .hasReadGas();
        if (!sufficient)
            revert IYieldRepurchaseFacilityV2
                .IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas(
                    YieldRepurchaseFacilityV2ClearinghouseReadLib.READ_GAS_REQUIREMENT,
                    available
                );
    }

    /// @notice Reverts unless a cumulative receivables offset is within the live
    ///         `principalReceivables` of a Clearinghouse.
    /// @dev The receivables are read after the gas requirement of the read
    ///      (`requireClearinghouseReadGas`), so the bound is checked against the answer the
    ///      Clearinghouse gives to a read with its whole gas limit. A read of the receivables
    ///      that fails counts as zero, so such a Clearinghouse accepts only a zero offset.
    ///
    ///      Reverts if:
    ///      - `clearinghouse_` is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The remaining gas does not cover the read of the receivables
    ///        (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///      - `offset_` exceeds the current `principalReceivables`
    ///        (`IYieldRepurchaseFacilityV2_OffsetExceedsReceivables`).
    /// @param clearinghouse_ The Clearinghouse address.
    /// @param offset_ The cumulative offset to validate, in the receivables' units.
    function requireOffsetWithinReceivables(address clearinghouse_, uint256 offset_) internal view {
        if (clearinghouse_ == address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ZeroAddress();

        requireClearinghouseReadGas();
        // A failed read reports zero receivables, so its flag is not used
        (, uint256 receivables) = YieldRepurchaseFacilityV2ClearinghouseReadLib
            .readPrincipalReceivables(clearinghouse_);
        if (offset_ > receivables)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_OffsetExceedsReceivables(
                clearinghouse_,
                offset_,
                receivables
            );
    }

    /// @notice Reverts unless a next-yield correction targets the stored value and lowers
    ///         it.
    /// @dev Reverts if:
    ///      - `current_` does not equal `expected_`
    ///        (`IYieldRepurchaseFacilityV2_NextYieldMismatch`).
    ///      - `newValue_` is not lower than `current_`
    ///        (`IYieldRepurchaseFacilityV2_NextYieldNotDecreased`).
    /// @param vault_ The vault whose next yield is corrected, for the errors.
    /// @param expected_ The stored next yield the correction targets, in reserve units.
    /// @param current_ The stored next yield, in reserve units.
    /// @param newValue_ The corrected next yield, in reserve units.
    function requireNextYieldDecrease(
        address vault_,
        uint256 expected_,
        uint256 current_,
        uint256 newValue_
    ) internal pure {
        if (current_ != expected_)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_NextYieldMismatch(
                vault_,
                expected_,
                current_
            );
        if (newValue_ >= current_)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_NextYieldNotDecreased(
                vault_,
                newValue_,
                current_
            );
    }

    /// @notice Reverts unless the asset is enabled.
    /// @param isAssetEnabled_ The stored `isAssetEnabled` flag of the asset.
    // Reached from loops over admin-supplied seeds, where an invalid entry must reject the
    // whole call.
    // forge-lint: disable-next-item(require-revert-in-loop)
    function requireAssetEnabled(bool isAssetEnabled_) internal pure {
        if (!isAssetEnabled_)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_AssetDisabled();
    }

    /// @notice Reverts unless the asset is disabled.
    /// @param isAssetEnabled_ The stored `isAssetEnabled` flag of the asset.
    function requireAssetDisabled(bool isAssetEnabled_) internal pure {
        if (isAssetEnabled_)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_AssetEnabled();
    }

    /// @notice Reverts when the vault is the backing vault.
    /// @param vault_ The vault.
    /// @param backingVault_ The designated backing vault, or the zero address when none is
    ///        designated.
    function requireNotBackingVault(address vault_, address backingVault_) internal pure {
        if (vault_ == backingVault_)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_VaultIsBackingVault();
    }

    /// @notice Reverts unless the sell-shares mode of an asset can change to the requested one.
    /// @dev Reverts if:
    ///      - `requested_` equals `current_`
    ///        (`IYieldRepurchaseFacilityV2_SellSharesUnchanged`).
    ///      - `requested_` is unset while the asset is flagged `asyncRedeem`
    ///        (`IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares`): the reserve mode
    ///        redeems the held shares synchronously.
    /// @param current_ The stored `sellShares` mode of the asset.
    /// @param requested_ The requested mode.
    /// @param asyncRedeem_ The stored `asyncRedeem` flag of the asset.
    function requireSellSharesChange(
        bool current_,
        bool requested_,
        bool asyncRedeem_
    ) internal pure {
        if (requested_ == current_)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_SellSharesUnchanged();
        if (!requested_ && asyncRedeem_)
            revert IYieldRepurchaseFacilityV2
                .IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares();
    }

    /// @notice Reverts unless a Clearinghouse can be excluded: its address is not the zero
    ///         address and its status is not `Excluded`.
    /// @dev Reverts if:
    ///      - `clearinghouse_` is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - `status_` is `Excluded`
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`).
    /// @param clearinghouse_ The Clearinghouse address.
    /// @param status_ The status of the Clearinghouse in the facility.
    function requireClearinghouseExcludable(
        address clearinghouse_,
        IYieldRepurchaseFacilityV2.ClearinghouseStatus status_
    ) internal pure {
        if (clearinghouse_ == address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ZeroAddress();
        if (status_ == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded)
            revert IYieldRepurchaseFacilityV2
                .IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged(clearinghouse_, status_);
    }
}
