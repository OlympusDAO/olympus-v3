// SPDX-License-Identifier: AGPL-3.0-or-later
// SPDX-FileCopyrightText: 2023 Dai Foundation
pragma solidity ^0.8.15;

/// @notice The DAI-to-USDS conversion entry point of the Sky migrator.
interface IDaiUsds {
    function daiToUsds(address usr, uint256 wad) external;
}
