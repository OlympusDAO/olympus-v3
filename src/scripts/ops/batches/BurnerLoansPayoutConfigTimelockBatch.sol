// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";
import {IBurnerLoansPayout} from "src/policies/interfaces/burnerloans/IBurnerLoansPayout.sol";
import {IBurnerLoansPayoutConfigTimelock} from "src/policies/interfaces/burnerloans/IBurnerLoansPayoutConfigTimelock.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {Strings} from "@openzeppelin-5.7.0/utils/Strings.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {ConfigTimelockActionLog} from "src/scripts/ops/lib/ConfigTimelockActionLog.sol";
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
        console2.log("Timelock", target);
        console2.log("Action:", action_);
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
            ITimelockBatchQueue.BatchAction[] memory actions = abi.decode(
                vm.parseBytes(_readActionString(path_, "encodedActions")),
                (ITimelockBatchQueue.BatchAction[])
            );
            console2.log("Sub-actions to queue atomically", actions.length);
            for (uint256 i; i < actions.length; ++i) {
                console2.log("  Sub-action target", i + 1, actions[i].target);
                _logSubAction(actions[i]);
            }
            addToBatch(
                target,
                abi.encodeCall(IBurnerLoansPayoutConfigTimelock.queueBatch, (actions))
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    // For display only; the timelock remains authoritative for validation and execution.
    function _logSubAction(ITimelockBatchQueue.BatchAction memory action_) private pure {
        bytes4 selector = action_.selector;
        bytes memory payload = action_.payload;
        if (selector == IBurnerLoansPayout.setSendFeesToDistributor.selector) {
            console2.log("  Function: setSendFeesToDistributor");
            ConfigTimelockActionLog.logBool(payload, 0, "  enabled:");
        } else if (selector == IBurnerLoansPayout.setSendYieldToDistributor.selector) {
            console2.log("  Function: setSendYieldToDistributor");
            ConfigTimelockActionLog.logBool(payload, 0, "  enabled:");
        } else if (selector == IBurnerLoansPayout.rescue.selector) {
            console2.log("  Function: rescue");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Token:");
            ConfigTimelockActionLog.logAddress(payload, 1, "  destination:");
        } else if (selector == IBurnerLoansPayout.rescuePendingPayout.selector) {
            console2.log("  Function: rescuePendingPayout");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Token:");
            ConfigTimelockActionLog.logAddress(payload, 1, "  recipient:");
            ConfigTimelockActionLog.logAddress(payload, 2, "  destination:");
            ConfigTimelockActionLog.logUint(payload, 3, "  amount:");
        } else {
            console2.log("  Unknown selector", Strings.toHexString(uint32(selector), 4));
            console2.logBytes(payload);
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.BurnerLoansPayoutConfigTimelock";
    }
}
