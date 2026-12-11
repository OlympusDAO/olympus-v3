// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IBackingOracleConfigTimelock} from "src/policies/interfaces/IBackingOracleConfigTimelock.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";
import {TimelockBatchScript} from "src/scripts/ops/lib/TimelockBatchScript.sol";

/// @notice Delayed backing updates use backing_admin; execute and emergency cancel are separate runs.
contract BackingOracleConfigTimelockBatch is TimelockBatchScript, MultipleActionBatchScript {
    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero(_timelockKey());
        console2.log("Timelock", target);
        console2.log("Action:", action_);
        if (action == keccak256("queueSetBacking")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBackingOracleConfigTimelock.queueSetBacking,
                    (_readActionUint256(path_, "backing"))
                )
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.BackingOracleConfigTimelock";
    }
}
