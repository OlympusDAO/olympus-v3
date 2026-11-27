// SPDX-License-Identifier: LicenseRef-Chainlink-CCIP-1.6
// SPDX-FileCopyrightText: 2023 SmartContract Chainlink Limited SEZC
// SPDX-FileCopyrightText: Contributors to OlympusDAO
pragma solidity ^0.8.24;

/// @notice Mirror of the live CCIP router's off-ramp listing, used to impersonate a real
///         off-ramp for the inbound delivery probes.
interface IRouterOffRamps {
    struct OffRamp {
        uint64 sourceChainSelector;
        address offRamp;
    }

    function getOffRamps() external view returns (OffRamp[] memory offRamps);
}
