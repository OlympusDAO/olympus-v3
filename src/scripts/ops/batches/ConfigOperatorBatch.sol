// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {IConfigOperator} from "src/policies/interfaces/utils/IConfigOperator.sol";
import {console2} from "@forge-std-1.16.2/console2.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Shared typed operator bindings, also usable inside an ordered launch batch.
contract ConfigOperatorBatch is MultipleActionBatchScript {
    error ConfigOperatorBatch_InvalidBinding(address target, address configOperator);
    error ConfigOperatorBatch_UnexpectedBinding(address target, address expected);

    struct Binding {
        address target;
        address configOperator;
    }

    Binding[] internal _configOperatorBindings;

    function _appendConfigOperator(address target_, address operator_) internal {
        if (target_.code.length == 0 || operator_ == address(0) || target_ == operator_)
            revert ConfigOperatorBatch_InvalidBinding({target: target_, configOperator: operator_});
        // A target may have only one final binding in this reviewed batch.
        // forge-lint: disable-next-item(require-revert-in-loop)
        for (uint256 i; i < _configOperatorBindings.length; ++i) {
            if (_configOperatorBindings[i].target == target_)
                revert ConfigOperatorBatch_InvalidBinding(target_, operator_);
        }
        _configOperatorBindings.push(Binding({target: target_, configOperator: operator_}));
        if (IConfigOperator(target_).configOperator() != operator_) {
            console2.log("Select config operator", target_, operator_);
            addToBatch(target_, abi.encodeCall(IConfigOperator.setConfigOperator, (operator_)));
        } else {
            console2.log("Config operator already matches", target_, operator_);
        }
    }

    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function _verifyConfigOperators() internal view {
        for (uint256 i; i < _configOperatorBindings.length; ++i) {
            Binding memory binding = _configOperatorBindings[i];
            if (IConfigOperator(binding.target).configOperator() != binding.configOperator)
                revert ConfigOperatorBatch_UnexpectedBinding(
                    binding.target,
                    binding.configOperator
                );
        }
    }

    function _buildActions() internal virtual override {
        _buildNamedActions(_buildConfigOperatorAction);
        _setPostBatchValidateSelector(this.validateConfigOperators.selector);
        if (_batchTargets.length == 0) _verifyConfigOperators();
    }

    function _buildConfigOperatorAction(string memory action_, string memory path_) internal {
        if (keccak256(bytes(action_)) != keccak256("setConfigOperator"))
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        _appendConfigOperator(
            _readActionAddress(path_, "target"),
            _readActionAddress(path_, "configOperator")
        );
    }

    function validateConfigOperators() external view {
        _verifyConfigOperators();
    }
}
