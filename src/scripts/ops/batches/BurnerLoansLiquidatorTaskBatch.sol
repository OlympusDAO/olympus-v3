// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice LiquidatorTask operational controls delegated to burner_loans_admin.
contract BurnerLoansLiquidatorTaskBatch is MultipleActionBatchScript {
    using SafeCast for uint256;

    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero("olympus.policies.BurnerLoansLiquidatorTask");
        console2.log("BurnerLoansLiquidatorTask", target);
        console2.log("Action:", action_);
        if (action == keccak256("setScanLimits")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansLiquidatorTask.setScanLimits,
                    (
                        _readActionUint256(path_, "maxBorrowersToCheck").toUint16(),
                        _readActionUint256(path_, "maxBorrowersToLiquidate").toUint8()
                    )
                )
            );
        } else if (action == keccak256("setExecutionGasLimit")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansLiquidatorTask.setExecutionGasLimit,
                    (_readActionUint256(path_, "executionGasLimit").toUint32())
                )
            );
        } else if (action == keccak256("setNextAssetIndex")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansLiquidatorTask.setNextAssetIndex,
                    (_readActionUint256(path_, "index"))
                )
            );
        } else if (action == keccak256("setExpiredAssetCursor")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansLiquidatorTask.setExpiredAssetCursor,
                    (_readActionAddress(path_, "asset"), _readActionUint256(path_, "index"))
                )
            );
        } else if (action == keccak256("setUnhealthyAssetCursor")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansLiquidatorTask.setUnhealthyAssetCursor,
                    (_readActionAddress(path_, "asset"), _readActionUint256(path_, "index"))
                )
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }
}
