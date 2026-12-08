// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IERC20} from "src/interfaces/IERC20.sol";
import {IDepositManagerConfigTimelock} from "src/policies/interfaces/deposits/IDepositManagerConfigTimelock.sol";
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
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
                console2.log("  Selector");
                console2.logBytes4(actions[i].selector);
            }
            addToBatch(target, abi.encodeCall(IDepositManagerConfigTimelock.queueBatch, (actions)));
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.DepositManagerConfigTimelock";
    }
}
