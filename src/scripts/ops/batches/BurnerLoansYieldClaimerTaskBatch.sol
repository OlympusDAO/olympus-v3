// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IBurnerLoansYieldClaimerTask} from "src/policies/interfaces/burnerloans/IBurnerLoansYieldClaimerTask.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice YieldClaimerTask operational controls delegated to burner_loans_admin.
contract BurnerLoansYieldClaimerTaskBatch is MultipleActionBatchScript {
    using SafeCast for uint256;

    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero("olympus.policies.BurnerLoansYieldClaimerTask");
        console2.log("BurnerLoansYieldClaimerTask", target);
        console2.log("Action:", action_);
        if (action == keccak256("setExecutionGasLimit")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansYieldClaimerTask.setExecutionGasLimit,
                    (_readActionUint256(path_, "executionGasLimit").toUint32())
                )
            );
        } else if (action == keccak256("setMinimumGasToAttempt")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansYieldClaimerTask.setMinimumGasToAttempt,
                    (_readActionUint256(path_, "minimumGasToAttempt").toUint32())
                )
            );
        } else if (action == keccak256("setGasReserve")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansYieldClaimerTask.setGasReserve,
                    (_readActionUint256(path_, "gasReserve").toUint32())
                )
            );
        } else if (action == keccak256("setNextAssetIndex")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansYieldClaimerTask.setNextAssetIndex,
                    (_readActionUint256(path_, "index"))
                )
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }
}
