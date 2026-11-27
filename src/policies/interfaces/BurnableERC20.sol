// SPDX-License-Identifier: MIT
pragma solidity ^0.8.15;

/// @notice The OHM burn entry point used by the yield repurchase facility.
interface BurnableERC20 {
    function burn(uint256 amount) external;
}
