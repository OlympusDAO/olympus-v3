// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IERC20} from "src/interfaces/IERC20.sol";
import {IDepositManagerConfigTimelock} from "src/policies/interfaces/deposits/IDepositManagerConfigTimelock.sol";
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";

// Contracts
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
            addToBatch(target, abi.encodeCall(IDepositManagerConfigTimelock.queueBatch, (actions)));
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.DepositManagerConfigTimelock";
    }
}
