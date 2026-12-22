// SPDX-License-Identifier: MIT
pragma solidity ^0.8.15;

/// @notice Reads the outstanding principal of an Olympus clearinghouse.
interface Clearinghouse {
    function principalReceivables() external view returns (uint256);
}
