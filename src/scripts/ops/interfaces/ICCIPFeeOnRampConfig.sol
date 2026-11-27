// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: Contributors to OlympusDAO
pragma solidity ^0.8.24;

/// @notice The dynamic configuration getter of the `OnRamp` family (1.6.0 and 2.0.0).
/// @dev Declared without return values on purpose: the layout differs by generation, five
///      words on 1.6.0 (`feeQuoter, reentrancyGuardEntered, messageInterceptor, feeAggregator,
///      allowlistAdmin`) and three on 2.0.0 (`feeQuoter, reentrancyGuardEntered,
///      feeAggregator`), and the reader only needs the fee quoter, which is word zero of both.
///      The return data is read raw and validated by `CCIPFeeBudgetLib`.
interface ICCIPFeeOnRampConfig {
    /// @notice Returns the dynamic configuration of the on-ramp; word zero is the fee quoter.
    function getDynamicConfig() external view;
}
