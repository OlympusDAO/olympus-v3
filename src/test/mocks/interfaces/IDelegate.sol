// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.0;

/// @notice The delegation functions implemented by the gOHM mock.
interface IDelegate {
    function delegate(address) external;

    function delegates(address) external view returns (address);
}
