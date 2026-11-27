// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: Contributors to OlympusDAO
pragma solidity ^0.8.24;

/// @notice The flag the legacy LayerZero `CrossChainBridge` policy gates its send path on. A
///         minimal local interface, so this batch does not import the LayerZero contract graph.
interface ILegacyCrossChainBridge {
    function bridgeActive() external view returns (bool);
}
