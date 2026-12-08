// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IRevenueDistributor} from "src/policies/interfaces/IRevenueDistributor.sol";
import {IRevenueDistributorConfigTimelock} from "src/policies/interfaces/IRevenueDistributorConfigTimelock.sol";
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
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
                    (
                        _readActionAddress(path_, "asset"),
                        _readActionUint256(path_, "repurchaseBps").toUint16(),
                        routes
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
                console2.log("  Selector");
                console2.logBytes4(actions[i].selector);
            }
            addToBatch(
                target,
                abi.encodeCall(IRevenueDistributorConfigTimelock.queueBatch, (actions))
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    function _timelockKey() internal pure override returns (string memory) {
        return "olympus.policies.RevenueDistributorConfigTimelock";
    }
}
