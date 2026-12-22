// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";

/// @notice Queueing entry point for timelocks that accept an ordered batch of sub-actions.
interface IQueueBatch {
    /// @notice Queue sub-actions for atomic execution in array order after the timelock delay.
    /// @dev The concrete queue enforces its own authorization and sub-action admission rules.
    /// @param actions_ Sub-actions to queue.
    /// @return actionId The ID of the queued batch.
    function queueBatch(
        ITimelockBatchQueue.BatchAction[] calldata actions_
    ) external returns (uint64 actionId);
}
