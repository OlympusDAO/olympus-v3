// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: 2023 SmartContract Chainlink Limited SEZC
// SPDX-FileCopyrightText: Contributors to OlympusDAO
pragma solidity ^0.8.24;

/// @notice The subset of the Chainlink `Router 1.2.0` surface the fee budget reader uses.
/// @dev This operations-only subset follows `IRouter` in the pinned CCIP v1.6 tree.
interface ICCIPFeeRouter {
    /// @notice Returns the on-ramp serving a destination chain, or the zero address when the
    ///         local router carries no lane to it.
    /// @param destChainSelector The chain selector of the destination.
    /// @return onRamp The on-ramp address, or the zero address.
    function getOnRamp(uint64 destChainSelector) external view returns (address onRamp);
}
