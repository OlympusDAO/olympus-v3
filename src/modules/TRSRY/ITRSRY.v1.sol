// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Interface for the TRSRYv1 treasury module.
/// @dev    Uses token addresses instead of the legacy ERC20 contract type, with the same ABI.
interface ITRSRYv1 {
    // =========  EVENTS ========= //

    /// @notice Emitted when a withdrawal approval is increased.
    event IncreaseWithdrawApproval(
        address indexed withdrawer_,
        address indexed token_,
        uint256 newAmount_
    );
    /// @notice Emitted when a withdrawal approval is decreased.
    event DecreaseWithdrawApproval(
        address indexed withdrawer_,
        address indexed token_,
        uint256 newAmount_
    );
    /// @notice Emitted when reserves are withdrawn.
    event Withdrawal(
        address indexed policy_,
        address indexed withdrawer_,
        address indexed token_,
        uint256 amount_
    );
    /// @notice Emitted when a debtor approval is increased.
    event IncreaseDebtorApproval(
        address indexed debtor_,
        address indexed token_,
        uint256 newAmount_
    );
    /// @notice Emitted when a debtor approval is decreased.
    event DecreaseDebtorApproval(
        address indexed debtor_,
        address indexed token_,
        uint256 newAmount_
    );
    /// @notice Emitted when debt is incurred.
    event DebtIncurred(address indexed token_, address indexed policy_, uint256 amount_);
    /// @notice Emitted when debt is repaid.
    event DebtRepaid(address indexed token_, address indexed policy_, uint256 amount_);
    /// @notice Emitted when a debtor's debt is set.
    event DebtSet(address indexed token_, address indexed policy_, uint256 amount_);

    // =========  ERRORS ========= //

    /// @notice The debtor has no outstanding debt for the reserve token.
    error TRSRY_NoDebtOutstanding();
    /// @notice The treasury is inactive.
    error TRSRY_NotActive();

    // =========  STATE ========= //

    /// @notice Whether the treasury is active for withdrawals and incurring debt.
    ///
    /// @return bool Whether the treasury is active
    function active() external view returns (bool);

    /// @notice Read an account's withdrawal approval for a reserve token.
    ///
    /// @param account_ Approved account
    /// @param token_   Reserve token
    /// @return uint256 Approval in token base units
    function withdrawApproval(address account_, address token_) external view returns (uint256);

    /// @notice Read an account's debtor approval for a reserve token.
    ///
    /// @param account_ Approved account
    /// @param token_   Reserve token
    /// @return uint256 Approval in token base units
    function debtApproval(address account_, address token_) external view returns (uint256);

    /// @notice Total outstanding debt for a reserve token, in token base units.
    ///
    /// @param token_ Reserve token
    /// @return uint256 Total debt
    function totalDebt(address token_) external view returns (uint256);

    /// @notice Outstanding debt for a reserve token and debtor, in token base units.
    ///
    /// @param token_   Reserve token
    /// @param debtor_  Debtor account
    /// @return uint256 Outstanding debt
    function reserveDebt(address token_, address debtor_) external view returns (uint256);

    // =========  FUNCTIONS ========= //

    /// @notice Increase a withdrawal approval by the given amount, saturating at uint256 maximum.
    /// @dev    Permissioned.
    ///
    /// @param withdrawer_ Approved withdrawer
    /// @param token_      Reserve token
    /// @param amount_     Increase in token base units
    function increaseWithdrawApproval(
        address withdrawer_,
        address token_,
        uint256 amount_
    ) external;

    /// @notice Decrease a withdrawal approval by the given amount, saturating at zero.
    /// @dev    Permissioned.
    ///
    /// @param withdrawer_ Approved withdrawer
    /// @param token_      Reserve token
    /// @param amount_     Decrease in token base units
    function decreaseWithdrawApproval(
        address withdrawer_,
        address token_,
        uint256 amount_
    ) external;

    /// @notice Withdraw reserves to a recipient, consuming the caller's withdrawal approval.
    /// @dev    Permissioned; requires an active treasury, sufficient approval and reserves.
    ///
    /// @param to_     Recipient
    /// @param token_  Reserve token
    /// @param amount_ Withdrawal in token base units
    function withdrawReserves(address to_, address token_, uint256 amount_) external;

    /// @notice Increase an account's approval to incur debt.
    /// @dev    Permissioned; reverts on overflow.
    ///
    /// @param debtor_ Approved debtor
    /// @param token_  Reserve token
    /// @param amount_ Increase in token base units
    function increaseDebtorApproval(address debtor_, address token_, uint256 amount_) external;

    /// @notice Decrease an account's approval to incur debt.
    /// @dev    Permissioned; reverts if the reduction exceeds the approval.
    ///
    /// @param debtor_ Approved debtor
    /// @param token_  Reserve token
    /// @param amount_ Decrease in token base units
    function decreaseDebtorApproval(address debtor_, address token_, uint256 amount_) external;

    /// @notice Withdraw reserves as debt, consuming the caller's debtor approval.
    /// @dev    Permissioned; requires an active treasury, sufficient approval and reserves.
    ///
    /// @param token_  Reserve token
    /// @param amount_ Debt incurred in token base units
    function incurDebt(address token_, uint256 amount_) external;

    /// @notice Repay a debtor's outstanding debt using tokens supplied by the caller.
    /// @dev    Permissioned; reverts if no debt is outstanding or the credited repayment exceeds it.
    ///
    /// @param debtor_ Debtor whose debt is repaid
    /// @param token_  Reserve token
    /// @param amount_ Repayment offered in token base units
    function repayDebt(address debtor_, address token_, uint256 amount_) external;

    /// @notice Set a debtor's debt to the specified amount and update total debt.
    /// @dev    Permissioned.
    ///
    /// @param debtor_ Debtor account
    /// @param token_  Reserve token
    /// @param amount_ New debt in token base units
    function setDebt(address debtor_, address token_, uint256 amount_) external;

    /// @notice Return the treasury's token balance plus outstanding debt, in token base units.
    ///
    /// @param token_ Reserve token
    /// @return uint256 Total reserve balance
    function getReserveBalance(address token_) external view returns (uint256);

    /// @notice Disable reserve withdrawals and incurring debt.
    /// @dev    Permissioned.
    function deactivate() external;

    /// @notice Re-enable reserve withdrawals and incurring debt.
    /// @dev    Permissioned.
    function activate() external;
}
