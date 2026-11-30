// SPDX-License-Identifier: Unlicense
// SPDX-FileCopyrightText: Ivan Kuznetsov
pragma solidity ^0.8.10;

/// @notice The token calls used by the vendored Zuniswap V2 pair.
interface IERC20 {
    function balanceOf(address) external returns (uint256);

    function transfer(address to, uint256 amount) external;
}
