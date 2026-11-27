// SPDX-License-Identifier: MIT
// SPDX-FileCopyrightText: Contributors to OlympusDAO
pragma solidity ^0.8.24;

/// @notice The version probe shared by every ramp and fee quoter generation.
interface ICCIPFeeTypeAndVersion {
    /// @notice Returns the type and version string of the contract, `<family> <major>.<minor>.<patch>`.
    /// @return version The type and version string.
    function typeAndVersion() external view returns (string memory version);
}
