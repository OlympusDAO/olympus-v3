// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.0;

/// @notice The reward pool surface used by the Aura mocks.
interface IRewards {
    function deposits() external view returns (address);

    function getReward(address) external;

    function stake(address, uint256) external;

    function rewardToken() external view returns (address);

    function rewardRate() external view returns (uint256);
}
