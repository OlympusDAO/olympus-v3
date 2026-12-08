// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";
import {IBurnerLoansRiskConfigTimelock} from "src/policies/interfaces/burnerloans/IBurnerLoansRiskConfigTimelock.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";
import {TimelockBatchScript} from "src/scripts/ops/lib/TimelockBatchScript.sol";

/// @notice Risk timelock templates. Queue, execute and emergency cancel are separate runs.
/// @dev Target selector admission and execution-time commitments remain enforced by the queue.
contract BurnerLoansRiskConfigTimelockBatch is TimelockBatchScript, MultipleActionBatchScript {
    using SafeCast for uint256;

    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero(_timelockKey());
        console2.log("Timelock", target);
        if (action == keccak256("queueSetReferralFeeBps")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansRiskConfigTimelock.queueSetReferralFeeBps,
                    (_readActionUint256(path_, "bps").toUint16())
                )
            );
        } else if (action == keccak256("queueSetReferrerAllowed")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansRiskConfigTimelock.queueSetReferrerAllowed,
                    (_readActionAddress(path_, "referrer"), _readActionBool(path_, "allowed"))
                )
            );
        } else if (action == keccak256("queueSetPriceCacheMaxAge")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansRiskConfigTimelock.queueSetPriceCacheMaxAge,
                    (_readActionUint256(path_, "age").toUint48())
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
                console2.log("  Selector");
                console2.logBytes4(actions[i].selector);
            }
            addToBatch(
                target,
                abi.encodeCall(IBurnerLoansRiskConfigTimelock.queueBatch, (actions))
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.BurnerLoansRiskConfigTimelock";
    }
}
