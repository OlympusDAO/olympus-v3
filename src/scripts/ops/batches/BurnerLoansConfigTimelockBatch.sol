// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";
import {IBurnerLoansConfigTimelock} from "src/policies/interfaces/burnerloans/IBurnerLoansConfigTimelock.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";
import {TimelockBatchScript} from "src/scripts/ops/lib/TimelockBatchScript.sol";

/// @notice Config timelock templates. Queue, execute and emergency cancel are separate runs.
/// @dev Target selector admission and execution-time commitments remain enforced by the queue.
contract BurnerLoansConfigTimelockBatch is TimelockBatchScript, MultipleActionBatchScript {
    using SafeCast for uint256;

    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero(_timelockKey());
        if (action == keccak256("queueSetAssetDebtCap")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansConfigTimelock.queueSetAssetDebtCap,
                    (
                        _readActionAddress(path_, "asset"),
                        _readActionUint256(path_, "debtCapOhm").toUint128()
                    )
                )
            );
        } else if (action == keccak256("queueSetAssetWithdrawAsShares")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansConfigTimelock.queueSetAssetWithdrawAsShares,
                    (_readActionAddress(path_, "asset"), _readActionBool(path_, "withdrawAsShares"))
                )
            );
        } else if (action == keccak256("queueRescue")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansConfigTimelock.queueRescue,
                    (_readActionAddress(path_, "token"), _readActionAddress(path_, "destination"))
                )
            );
        } else if (action == keccak256("queueSetAssetFeeConfig")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansConfigTimelock.queueSetAssetFeeConfig,
                    (
                        _readActionAddress(path_, "asset"),
                        IBurnerLoansRisk.AssetFeeConfig({
                            baseFeeBps: _readActionUint256(path_, "baseFeeBps").toUint16(),
                            kinkBps: _readActionUint256(path_, "kinkBps").toUint16(),
                            preKinkSlopeBps: _readActionUint256(path_, "preKinkSlopeBps")
                                .toUint16(),
                            postKinkSlopeBps: _readActionUint256(path_, "postKinkSlopeBps")
                                .toUint16()
                        })
                    )
                )
            );
        } else if (action == keccak256("queueSetAssetRiskConfig")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansConfigTimelock.queueSetAssetRiskConfig,
                    (
                        _readActionAddress(path_, "asset"),
                        IBurnerLoansRisk.AssetRiskConfigInput({
                            maxLtvBps: _readActionUint256(path_, "maxLtvBps").toUint16(),
                            backingMultiplierBps: _readActionUint256(path_, "backingMultiplierBps")
                                .toUint16(),
                            keeperRewardBps: _readActionUint256(path_, "keeperRewardBps")
                                .toUint16(),
                            termLength: _readActionUint256(path_, "termLength").toUint48(),
                            maxMaturityHorizon: _readActionUint256(path_, "maxMaturityHorizon")
                                .toUint48(),
                            maxKeeperReward: _readActionUint256(path_, "maxKeeperReward")
                                .toUint128()
                        })
                    )
                )
            );
        } else if (action == keccak256("queueBatch")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansConfigTimelock.queueBatch,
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
        return "olympus.policies.BurnerLoansConfigTimelock";
    }
}
