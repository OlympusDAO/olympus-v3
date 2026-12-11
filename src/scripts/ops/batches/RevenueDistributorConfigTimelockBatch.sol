// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IRevenueDistributor} from "src/policies/interfaces/IRevenueDistributor.sol";
import {IRevenueDistributorConfigTimelock} from "src/policies/interfaces/IRevenueDistributorConfigTimelock.sol";
import {IRevenueDistributorRescue} from "src/policies/interfaces/IRevenueDistributorRescue.sol";
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {Strings} from "@openzeppelin-5.7.0/utils/Strings.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {ConfigTimelockActionLog} from "src/scripts/ops/lib/ConfigTimelockActionLog.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";
import {TimelockBatchScript} from "src/scripts/ops/lib/TimelockBatchScript.sol";

/// @notice Reviewed args files supply distributor configuration and actual queued action IDs.
contract RevenueDistributorConfigTimelockBatch is TimelockBatchScript, MultipleActionBatchScript {
    using SafeCast for uint256;

    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero(_timelockKey());
        console2.log("Timelock", target);
        console2.log("Action:", action_);
        if (action == keccak256("queueDisableAssetRoutes")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IRevenueDistributorConfigTimelock.queueDisableAssetRoutes,
                    (_readActionAddress(path_, "asset"))
                )
            );
        } else if (action == keccak256("queueRescue")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IRevenueDistributorConfigTimelock.queueRescue,
                    (_readActionAddress(path_, "asset"), _readActionAddress(path_, "destination"))
                )
            );
        } else if (action == keccak256("queueRescuePendingPayout")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IRevenueDistributorConfigTimelock.queueRescuePendingPayout,
                    (
                        _readActionAddress(path_, "asset"),
                        _readActionAddress(path_, "recipient"),
                        _readActionAddress(path_, "destination"),
                        _readActionUint256(path_, "amount")
                    )
                )
            );
        } else if (action == keccak256("queueSetAssetRoutes")) {
            address asset = _readActionAddress(path_, "asset");
            IRevenueDistributor.AssetRoute[] memory routes = abi.decode(
                vm.parseBytes(_readActionString(path_, "encodedRoutes")),
                (IRevenueDistributor.AssetRoute[])
            );
            console2.log("Recipient routes", routes.length);
            for (uint256 i; i < routes.length; ++i) {
                console2.log("  Route recipient", i + 1, routes[i].recipient);
                console2.log("  Allocation (bps)", routes[i].bps);
            }
            addToBatch(
                target,
                abi.encodeCall(
                    IRevenueDistributorConfigTimelock.queueSetAssetRoutes,
                    (asset, _readActionUint256(path_, "repurchaseBps").toUint16(), routes)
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
                abi.encodeCall(IRevenueDistributorConfigTimelock.queueBatch, (actions))
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    // For display only; the timelock remains authoritative for validation and execution.
    function _logSubAction(ITimelockBatchQueue.BatchAction memory action_) private pure {
        bytes4 selector = action_.selector;
        bytes memory payload = action_.payload;
        if (selector == IRevenueDistributor.setAssetRoutes.selector) {
            console2.log("  Function: setAssetRoutes");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logUint(payload, 1, "  repurchaseBps:");
            _logRoutes(payload);
        } else if (selector == IRevenueDistributor.disableAssetRoutes.selector) {
            console2.log("  Function: disableAssetRoutes");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
        } else if (selector == IRevenueDistributorRescue.rescue.selector) {
            console2.log("  Function: rescue");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logAddress(payload, 1, "  destination:");
        } else if (selector == IRevenueDistributorRescue.rescuePendingPayout.selector) {
            console2.log("  Function: rescuePendingPayout");
            ConfigTimelockActionLog.logAddress(payload, 0, "  Asset:");
            ConfigTimelockActionLog.logAddress(payload, 1, "  recipient:");
            ConfigTimelockActionLog.logAddress(payload, 2, "  destination:");
            ConfigTimelockActionLog.logUint(payload, 3, "  amount:");
        } else {
            console2.log("  Unknown selector", Strings.toHexString(uint32(selector), 4));
            console2.logBytes(payload);
        }
    }

    // setAssetRoutes has a dynamic array of static (address,uint16) route tuples.
    function _logRoutes(bytes memory payload_) private pure {
        uint256 routeOffsetIndex = 2;
        (bool hasOffset, uint256 offset) = ConfigTimelockActionLog.readWord(
            payload_,
            routeOffsetIndex
        );
        uint256 wordSize = ConfigTimelockActionLog.WORD_SIZE;
        if (!hasOffset || offset < (routeOffsetIndex + 1) * wordSize || offset % wordSize != 0) {
            console2.log("  routes: unavailable");
            return;
        }
        uint256 index = offset / wordSize;
        (bool hasCount, uint256 count) = ConfigTimelockActionLog.readWord(payload_, index);
        if (!hasCount || count > (payload_.length / wordSize - index - 1) / 2) {
            console2.log("  routes: unavailable");
            return;
        }
        console2.log("  Recipient routes", count);
        for (uint256 i; i < count; ++i) {
            console2.log("  Route", i + 1);
            uint256 routeIndex = index + 1 + i * 2;
            ConfigTimelockActionLog.logAddress(payload_, routeIndex, "  recipient:");
            ConfigTimelockActionLog.logUint(payload_, routeIndex + 1, "  bps:");
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.RevenueDistributorConfigTimelock";
    }
}
