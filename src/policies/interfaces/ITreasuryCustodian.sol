// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Approval management surface of the deployed TreasuryCustodian policy.
interface ITreasuryCustodian {
    /// @notice Treasury module configured by the custodian.
    ///
    /// @return address Treasury module address
    function TRSRY() external view returns (address);

    /// @notice Increase an account's treasury withdrawal approval.
    ///
    /// @param account_ Approved account
    /// @param token_   Reserve token
    /// @param amount_  Increase in token base units
    function grantWithdrawerApproval(address account_, address token_, uint256 amount_) external;

    /// @notice Reduce an account's treasury withdrawal approval, saturating at zero.
    ///
    /// @param account_ Approved account
    /// @param token_   Reserve token
    /// @param amount_  Reduction in token base units
    function reduceWithdrawerApproval(address account_, address token_, uint256 amount_) external;

    /// @notice Increase an account's treasury debtor approval.
    ///
    /// @param account_ Approved account
    /// @param token_   Reserve token
    /// @param amount_  Increase in token base units
    function grantDebtorApproval(address account_, address token_, uint256 amount_) external;

    /// @notice Reduce an account's treasury debtor approval.
    /// @dev Reverts if the reduction exceeds the current approval.
    ///
    /// @param account_ Approved account
    /// @param token_   Reserve token
    /// @param amount_  Reduction in token base units
    function reduceDebtorApproval(address account_, address token_, uint256 amount_) external;
}
