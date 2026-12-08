// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";
import {IBurnerLoansPayoutConfigTimelock} from "src/policies/interfaces/burnerloans/IBurnerLoansPayoutConfigTimelock.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";
import {TimelockBatchScript} from "src/scripts/ops/lib/TimelockBatchScript.sol";

/// @notice Payout timelock templates. Queue, execute and emergency cancel are separate runs.
/// @dev Target selector admission and execution-time commitments remain enforced by the queue.
contract BurnerLoansPayoutConfigTimelockBatch is TimelockBatchScript, MultipleActionBatchScript {
    using SafeCast for uint256;

    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero(_timelockKey());
        if (action == keccak256("queueSetSendFeesToDistributor")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansPayoutConfigTimelock.queueSetSendFeesToDistributor,
                    (_readActionBool(path_, "enabled"))
                )
            );
        } else if (action == keccak256("queueSetSendYieldToDistributor")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansPayoutConfigTimelock.queueSetSendYieldToDistributor,
                    (_readActionBool(path_, "enabled"))
                )
            );
        } else if (action == keccak256("queueRescue")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansPayoutConfigTimelock.queueRescue,
                    (_readActionAddress(path_, "token"), _readActionAddress(path_, "destination"))
                )
            );
        } else if (action == keccak256("queueRescuePendingPayout")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansPayoutConfigTimelock.queueRescuePendingPayout,
                    (
                        _readActionAddress(path_, "token"),
                        _readActionAddress(path_, "recipient"),
                        _readActionAddress(path_, "destination"),
                        _readActionUint256(path_, "amount")
                    )
                )
            );
        } else if (action == keccak256("queueBatch")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansPayoutConfigTimelock.queueBatch,
                    (
                        abi.decode(
                            vm.parseBytes(_readActionString(path_, "encodedActions")),
                            (ITimelockBatchQueue.BatchAction[])
                        )
                    )
                )
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.BurnerLoansPayoutConfigTimelock";
    }
}
