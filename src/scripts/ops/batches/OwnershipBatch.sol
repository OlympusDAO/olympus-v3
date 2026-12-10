// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {console2} from "@forge-std-1.16.2/console2.sol";
import {Ownable} from "@openzeppelin-5.7.0/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin-5.7.0/access/Ownable2Step.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Transfer single-step ownership or propose/accept two-step ownership on reviewed contracts.
/// @dev Single-step and two-step operations deliberately have different postconditions.
contract OwnershipBatch is MultipleActionBatchScript {
    /// @notice Thrown when the target does not have the expected owner.
    ///
    /// @param target Target contract
    /// @param actual Current owner
    error OwnershipBatch_UnexpectedOwner(address target, address actual);

    /// @notice Thrown when the target does not have the expected pending owner.
    ///
    /// @param target Target contract
    /// @param actual Current pending owner
    error OwnershipBatch_UnexpectedPendingOwner(address target, address actual);

    /// @notice Thrown when a target appears more than once in a batch.
    ///
    /// @param target Target contract
    error OwnershipBatch_DuplicateTarget(address target);

    /// @notice Expected ownership state after the batch.
    ///
    /// @param target  Target contract
    /// @param owner   Expected owner
    /// @param twoStep Whether the target uses two-step ownership
    /// @param pending Expected pending owner for a two-step transfer
    struct OwnershipCheck {
        address target;
        address owner;
        bool twoStep;
        address pending;
    }

    OwnershipCheck[] internal _checks;

    /// @inheritdoc MultipleActionBatchScript
    function _buildActions() internal override {
        _buildNamedActions(_buildAction);
        _setPostBatchValidateSelector(this.validateOwnershipActions.selector);
    }

    /// @notice Build an ownership action and record its expected state.
    /// @dev Reverts for an unsupported action or unexpected owner.
    ///
    /// @param action_ Name of the action
    /// @param path_   Path to its args
    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address target = _readActionAddress(path_, "target");
        address currentOwner = Ownable(target).owner();
        if (action == keccak256("transferOwnershipSingleStep")) {
            address expected = _readActionAddress(path_, "newOwner");
            _record(target, expected, false, address(0));
            if (currentOwner == expected) return;
            if (currentOwner != _owner) revert OwnershipBatch_UnexpectedOwner(target, currentOwner);
            console2.log("Transfer ownership", target, expected);
            addToBatch(target, abi.encodeCall(Ownable.transferOwnership, (expected)));
        } else if (action == keccak256("transferOwnershipTwoStep")) {
            _transferOwnershipTwoStep(target, currentOwner, _readActionAddress(path_, "newOwner"));
        } else if (action == keccak256("acceptOwnership")) {
            _acceptOwnership(target, currentOwner, _readActionAddress(path_, "previousOwner"));
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    /// @notice Propose a two-step owner transfer from the current owner.
    /// @dev Reverts if the batch owner or pending owner does not match the transfer.
    ///
    /// @param target_       Target contract
    /// @param currentOwner_ Current owner
    /// @param expected_     Expected pending owner
    function _transferOwnershipTwoStep(
        address target_,
        address currentOwner_,
        address expected_
    ) internal {
        address pending = Ownable2Step(target_).pendingOwner();
        if (currentOwner_ != _owner) revert OwnershipBatch_UnexpectedOwner(target_, currentOwner_);
        if (pending != address(0) && pending != expected_)
            revert OwnershipBatch_UnexpectedPendingOwner(target_, pending);
        _record(target_, currentOwner_, true, expected_);
        if (pending == expected_) return;
        console2.log("Propose ownership", target_, expected_);
        addToBatch(target_, abi.encodeCall(Ownable2Step.transferOwnership, (expected_)));
    }

    /// @notice Accept a two-step owner transfer as the pending owner.
    /// @dev Reverts if the current or pending owner does not match the transfer.
    ///
    /// @param target_        Target contract
    /// @param currentOwner_  Current owner
    /// @param previousOwner_ Expected previous owner
    function _acceptOwnership(
        address target_,
        address currentOwner_,
        address previousOwner_
    ) internal {
        address pending = Ownable2Step(target_).pendingOwner();
        _record(target_, _owner, true, address(0));
        if (currentOwner_ == _owner && pending == address(0)) return;
        if (currentOwner_ != previousOwner_)
            revert OwnershipBatch_UnexpectedOwner(target_, currentOwner_);
        if (pending != _owner) revert OwnershipBatch_UnexpectedPendingOwner(target_, pending);
        console2.log("Accept ownership", target_, _owner);
        addToBatch(target_, abi.encodeCall(Ownable2Step.acceptOwnership, ()));
    }

    /// @notice Record the expected owner state. Reverts for a duplicate target.
    ///
    /// @param target_  Target contract
    /// @param owner_   Expected owner
    /// @param twoStep_ Whether to check the pending owner
    /// @param pending_ Expected pending owner
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _record(address target_, address owner_, bool twoStep_, address pending_) internal {
        for (uint256 i; i < _checks.length; ++i) {
            if (_checks[i].target == target_) revert OwnershipBatch_DuplicateTarget(target_);
        }
        _checks.push(
            OwnershipCheck({target: target_, owner: owner_, twoStep: twoStep_, pending: pending_})
        );
    }

    /// @notice Check each owner and, for two-step transfers, the pending owner after the batch.
    /// @dev Reverts if any owner differs from its expected state.
    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function validateOwnershipActions() external view {
        for (uint256 i; i < _checks.length; ++i) {
            OwnershipCheck memory check = _checks[i];
            address actual = Ownable(check.target).owner();
            if (actual != check.owner) revert OwnershipBatch_UnexpectedOwner(check.target, actual);
            if (check.twoStep) {
                address pending = Ownable2Step(check.target).pendingOwner();
                if (pending != check.pending)
                    revert OwnershipBatch_UnexpectedPendingOwner(check.target, pending);
            }
        }
    }
}
