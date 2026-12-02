// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: 2021 Lido <info@lido.fi>
pragma solidity ^0.8.15;

/// @notice The Lido stETH wrapping entry point used by the fork tests.
interface IWsteth {
    function wrap(uint256 _amount) external returns (uint256);
}
