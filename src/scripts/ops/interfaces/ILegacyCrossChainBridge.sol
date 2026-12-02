// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: Olympus Association
pragma solidity ^0.8.24;

/// @notice Legacy LayerZero bridge controls used by the CCIP cutover and its fork tests.
interface ILegacyCrossChainBridge {
    function bridgeActive() external view returns (bool);

    function setBridgeStatus(bool active_) external;
}
