// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.0;

/// @notice The authority reads used by the legacy inverse bond depository mock.
interface IAuthority {
    function governor() external view returns (address);

    function policy() external view returns (address);
}
