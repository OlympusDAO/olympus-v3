// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IRevenueDistributor} from "src/policies/interfaces/IRevenueDistributor.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Shared revenue infrastructure operations; target authorization is checked in simulation.
contract RevenueDistributorBatch is MultipleActionBatchScript {
    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero("olympus.policies.RevenueDistributor");
        console2.log("RevenueDistributor", target);
        console2.log("Action:", action_);
        if (action == keccak256("distribute")) {
            addToBatch(
                target,
                abi.encodeCall(IRevenueDistributor.distribute, (_readActionAddress(path_, "asset")))
            );
        } else if (action == keccak256("transferPendingPayout")) {
            addToBatch(
                target,
                abi.encodeCall(
                    IRevenueDistributor.transferPendingPayout,
                    (_readActionAddress(path_, "asset"), _readActionAddress(path_, "recipient"))
                )
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }
}
