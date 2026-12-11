// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";
import {IBurnerLoansConfig} from "src/policies/interfaces/burnerloans/IBurnerLoansConfig.sol";
import {IBurnerLoansConfigTimelock} from "src/policies/interfaces/burnerloans/IBurnerLoansConfigTimelock.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {Strings} from "@openzeppelin-5.7.0/utils/Strings.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {ConfigTimelockActionLog} from "src/scripts/ops/lib/ConfigTimelockActionLog.sol";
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
        console2.log("Timelock", target);
        console2.log("Action:", action_);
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
            ITimelockBatchQueue.BatchAction[] memory actions = abi.decode(
                vm.parseBytes(_readActionString(path_, "encodedActions")),
                (ITimelockBatchQueue.BatchAction[])
            );
            console2.log("Sub-actions to queue atomically", actions.length);
            for (uint256 i; i < actions.length; ++i) {
                console2.log("  Sub-action target", i + 1, actions[i].target);
                _logSubAction(actions[i]);
            }
            addToBatch(target, abi.encodeCall(IBurnerLoansConfigTimelock.queueBatch, (actions)));
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    // For display only; the timelock remains authoritative for validation and execution.
    function _logSubAction(ITimelockBatchQueue.BatchAction memory action_) private pure {
        bytes4 selector = action_.selector;
        bytes memory payload = action_.payload;
        if (selector == IBurnerLoansConfig.setAssetDebtCap.selector) {
            console2.log("  Function: setAssetDebtCap");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logUint(payload, 1, "  debtCapOhm:");
        } else if (selector == IBurnerLoansConfig.setAssetFeeConfig.selector) {
            console2.log("  Function: setAssetFeeConfig");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            uint256 index = 1;
            ConfigTimelockActionLog.logUint(payload, index++, "  baseFeeBps:");
            ConfigTimelockActionLog.logUint(payload, index++, "  kinkBps:");
            ConfigTimelockActionLog.logUint(payload, index++, "  preKinkSlopeBps:");
            ConfigTimelockActionLog.logUint(payload, index, "  postKinkSlopeBps:");
        } else if (selector == IBurnerLoansConfig.setAssetRiskConfig.selector) {
            console2.log("  Function: setAssetRiskConfig");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            uint256 index = 1;
            ConfigTimelockActionLog.logUint(payload, index++, "  maxLtvBps:");
            ConfigTimelockActionLog.logUint(payload, index++, "  backingMultiplierBps:");
            ConfigTimelockActionLog.logUint(payload, index++, "  keeperRewardBps:");
            ConfigTimelockActionLog.logUint(payload, index++, "  termLength:");
            ConfigTimelockActionLog.logUint(payload, index++, "  maxMaturityHorizon:");
            ConfigTimelockActionLog.logUint(payload, index, "  maxKeeperReward:");
        } else if (selector == IBurnerLoansConfig.setAssetOriginationsEnabled.selector) {
            console2.log("  Function: setAssetOriginationsEnabled");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logBool(payload, 1, "  enabled:");
        } else if (selector == IBurnerLoansConfig.setAssetWithdrawAsShares.selector) {
            console2.log("  Function: setAssetWithdrawAsShares");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logBool(payload, 1, "  withdrawAsShares:");
        } else if (selector == IBurnerLoansConfig.setOperatorWhitelistEnabled.selector) {
            console2.log("  Function: setOperatorWhitelistEnabled");
            ConfigTimelockActionLog.logBool(payload, 0, "  enabled:");
        } else if (selector == IBurnerLoansConfig.setOperatorWhitelisted.selector) {
            console2.log("  Function: setOperatorWhitelisted");
            ConfigTimelockActionLog.logAddress(payload, 0, "  operator:");
            ConfigTimelockActionLog.logBool(payload, 1, "  whitelisted:");
        } else if (selector == IBurnerLoansConfig.rescue.selector) {
            console2.log("  Function: rescue");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Token:");
            ConfigTimelockActionLog.logAddress(payload, 1, "  destination:");
        } else {
            console2.log("  Unknown selector", Strings.toHexString(uint32(selector), 4));
            console2.logBytes(payload);
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.BurnerLoansConfigTimelock";
    }
}
