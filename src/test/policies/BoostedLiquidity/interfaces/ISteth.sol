// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: 2021 Lido <info@lido.fi>
pragma solidity ^0.8.15;

/// @notice The Lido staking entry point used by the fork tests.
interface ISteth {
    function submit(address _referral) external payable returns (uint256);
}
