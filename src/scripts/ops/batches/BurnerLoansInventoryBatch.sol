// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IERC20} from "src/interfaces/IERC20.sol";
import {IBurnerLoansInventory} from "src/policies/interfaces/burnerloans/IBurnerLoansInventory.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Inventory funding and mint-approval operations, simulated with the provider Safe.
contract BurnerLoansInventoryBatch is MultipleActionBatchScript {
    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
    }

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _envAddressNotZero("olympus.policies.BurnerLoansInventory");
        console2.log("BurnerLoansInventory", target);
        console2.log("Action:", action_);
        if (action == keccak256("supply")) {
            uint128 amount = SafeCast.toUint128(_readActionUint256(path_, "amount"));
            address ohm = IBurnerLoansInventory(target).ohm();
            console2.log("OHM", ohm);
            console2.log("Reset OHM approval for inventory", target);
            addToBatch(ohm, abi.encodeCall(IERC20.approve, (target, 0)));
            console2.log("Approve OHM amount", amount);
            addToBatch(ohm, abi.encodeCall(IERC20.approve, (target, amount)));
            console2.log("Supply OHM amount", amount);
            addToBatch(target, abi.encodeCall(IBurnerLoansInventory.supply, (amount)));
        } else if (action == keccak256("withdraw")) {
            console2.log("OHM", IBurnerLoansInventory(target).ohm());
            addToBatch(
                target,
                abi.encodeCall(
                    IBurnerLoansInventory.withdraw,
                    (
                        SafeCast.toUint128(_readActionUint256(path_, "amount")),
                        _readActionAddress(path_, "recipient")
                    )
                )
            );
        } else if (action == keccak256("syncMintApproval")) {
            console2.log("OHM", IBurnerLoansInventory(target).ohm());
            addToBatch(target, abi.encodeCall(IBurnerLoansInventory.syncMintApproval, ()));
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }
}
