// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IYieldRepurchaseFacilityV2Steps
/// @notice The self-call surface of the multi-asset Yield Repurchase Facility (YRF)
///         policy: the isolated steps of the heart beat and of the funds return, and the
///         checked vault interactions of the daily cycle.
/// @dev Every function is intended to be callable only by the facility itself, through
///      a call to its own address, and reverts with
///      `IYieldRepurchaseFacilityV2_InvalidCaller` for any other caller. The isolation
///      keeps a revert of one step from reverting the beat: the facility captures the
///      failure and emits the skip event of the step. The functions are declared here so
///      that the linked libraries of the facility can encode the calls. The surface is
///      not advertised through ERC165. The evaluation of the price gate, an isolated step of
///      the beat as well, changes no state and is open to any caller:
///      `IYieldRepurchaseFacilityV2View.evaluatePriceGate`.
interface IYieldRepurchaseFacilityV2Steps {
    /// @notice Runs the weekly reset of a single vault: projects the yield of the coming
    ///         week, refreshes the yield snapshots, and withdraws the previously stored
    ///         projection from the treasury into the buyback pool.
    /// @dev Intended to be callable by the facility itself, with the gas limit returned
    ///      by `stepGasLimit`, during the weekly reset of `execute`.
    ///
    ///      When the vault's conversion rate is below its stored rate snapshot, the week
    ///      of the vault is deferred: the call succeeds and emits `WeeklyResetDeferred`,
    ///      nothing is withdrawn from the treasury, no yield is projected, and the stored
    ///      next yield, the unfunded yield, and the rate snapshot stay in place.
    ///
    ///      The withdrawal covers at most the weekly yield cap of the vault. A larger sum of the
    ///      stored next yield and the unfunded yield is cut to the cap with
    ///      `WeeklyYieldCapped`, and the excess is not carried. The call reverts when the vault
    ///      reports more shares for the withdrawal, or a lower value of the shares, than the
    ///      rate snapshot allows (`IYieldRepurchaseFacilityV2_WithdrawalSharesTooHigh`,
    ///      `IYieldRepurchaseFacilityV2_WithdrawalValueTooLow`).
    ///
    ///      A week that is not deferred adds the interest of the Clearinghouses counted for the
    ///      reserve of the vault, read from the Clearinghouse calculator and limited by the cap
    ///      of the vault, and emits `ClearinghouseYieldCredited` with the credited amount. A
    ///      failure of the calculator adds nothing and emits `ClearinghouseYieldFailed`; the
    ///      call still succeeds. With a zero cap or without a calculator, the calculator is not
    ///      called and neither event is emitted.
    /// @param vault_ The vault to reset.
    function selfProcessVaultReset(address vault_) external;

    /// @notice Burns the purchased OHM against a backing withdrawal; the withdrawn
    ///         backing vault shares join the backing vault's buyback pool.
    /// @dev Intended to be callable by the facility itself, with the gas limit returned
    ///      by `stepGasLimit`, on each daily beat of `execute`. The
    ///      withdrawal is sized as the purchased OHM multiplied by the backing value, taken
    ///      as an amount of the backing reserve per OHM; the price of the backing reserve
    ///      is not read. The call reverts when the backing vault reports more shares for the
    ///      withdrawal, or a lower value of the shares, than its rate snapshot allows
    ///      (`IYieldRepurchaseFacilityV2_WithdrawalSharesTooHigh`,
    ///      `IYieldRepurchaseFacilityV2_WithdrawalValueTooLow`); the purchased OHM then stays
    ///      accumulated.
    function selfProcessOhmPurchases() external;

    /// @notice Runs the daily cycle of a single vault: sizes the daily bid from the
    ///         buyback pool and opens the vault's bond market, priced by the OHM price of
    ///         the beat denominated in the vault's reserve at the current price of the
    ///         reserve in the PRICE module.
    /// @dev Intended to be callable by the facility itself, with the gas limit returned
    ///      by `stepGasLimit`, on each daily beat of `execute`. The call reverts
    ///      when the conversion rate of the vault is below its rate snapshot by more than 0.1%
    ///      plus two units (`IYieldRepurchaseFacilityV2_ConversionRateBelowSnapshot`).
    /// @param vault_ The vault to process.
    /// @param daysRemaining_ The number of daily cycles remaining in the week, including
    ///        this one.
    /// @param ohmPrice_ The OHM price the beat read from the PRICE module, in 18 decimals
    ///        (units of account per OHM).
    function selfProcessVaultDaily(
        address vault_,
        uint256 daysRemaining_,
        uint256 ohmPrice_
    ) external;

    /// @notice Deposits the reserve into the vault and verifies the minted shares against
    ///         the preview.
    /// @dev Intended to be callable by the facility itself, during the daily cycle of a
    ///      sell-shares asset. The vault is expected to hold no allowance of the reserve once
    ///      the call returns. An amount for which `previewDeposit(amount_)` is zero is expected
    ///      to be left undeposited without a revert. Reverts when the received shares are below
    ///      `previewDeposit(amount_)` (`IYieldRepurchaseFacilityV2_InsufficientDeposit`).
    /// @param vault_ The vault to deposit into.
    /// @param amount_ The reserve amount to deposit.
    function selfWrapReserve(address vault_, uint256 amount_) external;

    /// @notice Redeems vault shares and verifies the received reserve against the
    ///         preview.
    /// @dev Intended to be callable by the facility itself, during the daily cycle of an
    ///      asset that pays out its reserve. Reverts when the redeem reverts or when the
    ///      received reserve is below `previewRedeem(shares_)`
    ///      (`IYieldRepurchaseFacilityV2_InsufficientRedeem`).
    /// @param vault_ The vault to redeem from.
    /// @param shares_ The share amount to redeem.
    /// @return received The reserve amount received.
    function selfRedeemChecked(address vault_, uint256 shares_) external returns (uint256 received);

    /// @notice Returns a vault's share and reserve balances to the treasury.
    /// @dev Intended to be callable by the facility itself, with the gas limit returned
    ///      by `stepGasLimit`, during `returnFundsToTreasury`.
    /// @param vault_ The vault to sweep.
    function selfReturnVaultFunds(address vault_) external;
}
