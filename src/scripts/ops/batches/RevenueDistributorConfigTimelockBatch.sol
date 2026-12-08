// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IRevenueDistributor} from "src/policies/interfaces/IRevenueDistributor.sol";
import {IRevenueDistributorConfigTimelock} from "src/policies/interfaces/IRevenueDistributorConfigTimelock.sol";
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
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
