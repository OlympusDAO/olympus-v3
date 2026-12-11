// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";
import {IBurnerLoansRiskConfigTimelock} from "src/policies/interfaces/burnerloans/IBurnerLoansRiskConfigTimelock.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {Strings} from "@openzeppelin-5.7.0/utils/Strings.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {ConfigTimelockActionLog} from "src/scripts/ops/lib/ConfigTimelockActionLog.sol";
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
        console2.log("Action:", action_);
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
                _logSubAction(actions[i]);
            }
            addToBatch(
                target,
                abi.encodeCall(IBurnerLoansRiskConfigTimelock.queueBatch, (actions))
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    // For display only; the timelock remains authoritative for validation and execution.
    function _logSubAction(ITimelockBatchQueue.BatchAction memory action_) private pure {
        bytes4 selector = action_.selector;
        bytes memory payload = action_.payload;
        if (selector == IBurnerLoansRisk.setReferralFeeBps.selector) {
            console2.log("  Function: setReferralFeeBps");
            ConfigTimelockActionLog.logUint(payload, 0, "  referralFeeBps:");
        } else if (selector == IBurnerLoansRisk.setReferrerAllowed.selector) {
            console2.log("  Function: setReferrerAllowed");
            ConfigTimelockActionLog.logAddress(payload, 0, "  referrer:");
            ConfigTimelockActionLog.logBool(payload, 1, "  allowed:");
        } else if (selector == IBurnerLoansRisk.setPriceCacheMaxAge.selector) {
            console2.log("  Function: setPriceCacheMaxAge");
            ConfigTimelockActionLog.logUint(payload, 0, "  maximumAge:");
        } else {
            console2.log("  Unknown selector", Strings.toHexString(uint32(selector), 4));
            console2.logBytes(payload);
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.BurnerLoansRiskConfigTimelock";
    }
}
