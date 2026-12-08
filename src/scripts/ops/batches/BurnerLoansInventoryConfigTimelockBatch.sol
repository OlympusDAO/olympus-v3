// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IBurnerLoansInventoryConfigTimelock} from "src/policies/interfaces/burnerloans/IBurnerLoansInventoryConfigTimelock.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";
import {TimelockBatchScript} from "src/scripts/ops/lib/TimelockBatchScript.sol";

/// @notice Inventory timelock templates. Queue, execute and emergency cancel are separate runs.
/// @dev Target selector admission and execution-time commitments remain enforced by the queue.
contract BurnerLoansInventoryConfigTimelockBatch is TimelockBatchScript, MultipleActionBatchScript {
    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero(_timelockKey());
        console2.log("Timelock", target);
        console2.log("Action:", action_);
        if (action == keccak256("queueBurnSurplus")) {
            console2.log("OHM", IBurnerLoansInventoryConfigTimelock(target).inventory().ohm());
            addToBatch(
                target,
                abi.encodeCall(IBurnerLoansInventoryConfigTimelock.queueBurnSurplus, ())
            );
        } else if (action == keccak256("queueRescueSurplus")) {
            console2.log("OHM", IBurnerLoansInventoryConfigTimelock(target).inventory().ohm());
            addToBatch(
                target,
                abi.encodeCall(IBurnerLoansInventoryConfigTimelock.queueRescueSurplus, ())
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.BurnerLoansInventoryConfigTimelock";
    }
}
