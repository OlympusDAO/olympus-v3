// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IERC20} from "src/interfaces/IERC20.sol";
import {IDepositManager} from "src/policies/interfaces/deposits/IDepositManager.sol";
import {IDepositManagerV1_1} from "src/policies/interfaces/deposits/IDepositManagerV1_1.sol";
import {IDepositManagerConfigTimelock} from "src/policies/interfaces/deposits/IDepositManagerConfigTimelock.sol";
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";

// Libraries
import {Strings} from "@openzeppelin-5.7.0/utils/Strings.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {ConfigTimelockActionLog} from "src/scripts/ops/lib/ConfigTimelockActionLog.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";
import {TimelockBatchScript} from "src/scripts/ops/lib/TimelockBatchScript.sol";

/// @notice Delayed shared-custody configuration; generic batching admits only the queue's allowlist.
contract DepositManagerConfigTimelockBatch is TimelockBatchScript, MultipleActionBatchScript {
    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero(_timelockKey());
        console2.log("Timelock", target);
        console2.log("Action:", action_);
        if (action == keccak256("queueSetAssetDepositCap")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IDepositManagerConfigTimelock.queueSetAssetDepositCap,
                    (IERC20(_readActionAddress(path_, "asset")), _readActionUint256(path_, "cap"))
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
            addToBatch(target, abi.encodeCall(IDepositManagerConfigTimelock.queueBatch, (actions)));
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    // For display only; the timelock remains authoritative for validation and execution.
    function _logSubAction(ITimelockBatchQueue.BatchAction memory action_) private pure {
        bytes4 selector = action_.selector;
        bytes memory payload = action_.payload;
        if (selector == IDepositManager.setAssetDepositCap.selector) {
            console2.log("  Function: setAssetDepositCap");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logUint(payload, 1, "  depositCap:");
        } else if (selector == IDepositManager.setAssetMinimumDeposit.selector) {
            console2.log("  Function: setAssetMinimumDeposit");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logUint(payload, 1, "  minimumDeposit:");
        } else if (selector == IDepositManager.addAssetPeriod.selector) {
            console2.log("  Function: addAssetPeriod");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logUint(payload, 1, "  depositPeriod:");
            ConfigTimelockActionLog.logAddress(payload, 2, "  operator:");
        } else if (selector == IDepositManager.enableAssetPeriod.selector) {
            console2.log("  Function: enableAssetPeriod");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logUint(payload, 1, "  depositPeriod:");
            ConfigTimelockActionLog.logAddress(payload, 2, "  operator:");
        } else if (selector == IDepositManager.disableAssetPeriod.selector) {
            console2.log("  Function: disableAssetPeriod");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logUint(payload, 1, "  depositPeriod:");
            ConfigTimelockActionLog.logAddress(payload, 2, "  operator:");
        } else if (selector == IDepositManagerV1_1.setAssetShareWithdrawalRequired.selector) {
            console2.log("  Function: setAssetShareWithdrawalRequired");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logBool(payload, 1, "  required:");
        } else if (selector == IDepositManagerV1_1.rescue.selector) {
            console2.log("  Function: rescue");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Token:");
        } else {
            console2.log("  Unknown selector", Strings.toHexString(uint32(selector), 4));
            console2.logBytes(payload);
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.DepositManagerConfigTimelock";
    }
}
