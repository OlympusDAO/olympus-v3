// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {Actions, Kernel, Keycode, Module, Policy} from "src/Kernel.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Ordered Kernel membership operations on addresses or env.json keys supplied in the args file.
/// @dev The selected owner must be the Kernel executor. Kernel guards and batch simulation apply.
contract KernelBatch is MultipleActionBatchScript {
    error KernelBatch_UnsupportedAction(string action);
    error KernelBatch_UnexpectedPolicyState(address policy, bool expected, bool actual);
    error KernelBatch_UnexpectedModule(Keycode keycode, address expected, address actual);

    bytes32 internal constant INSTALL_MODULE = keccak256("installModule");
    bytes32 internal constant UPGRADE_MODULE = keccak256("upgradeModule");
    bytes32 internal constant ACTIVATE_POLICY = keccak256("activatePolicy");
    bytes32 internal constant DEACTIVATE_POLICY = keccak256("deactivatePolicy");

    struct KernelAction {
        string action;
        string target;
    }

    /// @notice Install or upgrade modules and activate or deactivate policies in one ordered batch.
    /// @dev Reverts if an action is outside the four Kernel membership operations.
    // The batch validates and resolves every reviewed entry before proposing any calls.
    function _buildActions() internal override {
        address kernel = _envAddressNotZero("olympus.Kernel");
        KernelAction[] memory actions = _readKernelActions();
        console2.log("Kernel", kernel);
        for (uint256 i; i < actions.length; ++i) {
            KernelAction memory instruction = actions[i];
            Actions action = _parseAction(instruction.action);
            address target = _resolveActionAddress(instruction.target);
            console2.log("Action", instruction.action);
            console2.log(instruction.target, target);
            addToBatch(kernel, abi.encodeCall(Kernel.executeAction, (action, target)));
        }
        _setPostBatchValidateSelector(this._validateKernelActions.selector);
    }

    function _readKernelActions() internal view returns (KernelAction[] memory) {
        return
            abi.decode(_readActions("KernelAction(string action,string target)"), (KernelAction[]));
    }

    /// @notice Verify final module assignments and policy memberships after batch simulation.
    /// @dev When several actions affect the same module keycode or policy, the final action wins.
    // Validation reads authoritative Kernel state and aborts on a mismatch.
    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function _validateKernelActions() external view {
        Kernel kernel = Kernel(_envAddressNotZero("olympus.Kernel"));
        KernelAction[] memory actions = _readKernelActions();
        bytes32[] memory seen = new bytes32[](actions.length);
        for (uint256 i = actions.length; i > 0; --i) {
            KernelAction memory instruction = actions[i - 1];
            Actions action = _parseAction(instruction.action);
            address target = _resolveActionAddress(instruction.target);
            bool isModule = action == Actions.InstallModule || action == Actions.UpgradeModule;
            Keycode keycode = isModule ? Module(target).KEYCODE() : Keycode.wrap(bytes5(0));
            bytes32 entity = isModule
                ? keccak256(abi.encode(true, keycode))
                : keccak256(abi.encode(false, target));

            bool alreadyValidated;
            for (uint256 j = i; j < actions.length; ++j) {
                if (seen[j] == entity) {
                    alreadyValidated = true;
                    break;
                }
            }
            if (alreadyValidated) continue;
            seen[i - 1] = entity;

            if (isModule) {
                address actual = address(kernel.getModuleForKeycode(keycode));
                if (actual != target) revert KernelBatch_UnexpectedModule(keycode, target, actual);
            } else {
                bool expected = action == Actions.ActivatePolicy;
                bool actual = kernel.isPolicyActive(Policy(target));
                if (actual != expected)
                    revert KernelBatch_UnexpectedPolicyState(target, expected, actual);
            }
            console2.log("Validated", instruction.action, target);
        }
    }

    function _parseAction(string memory name_) internal pure returns (Actions) {
        bytes32 name = keccak256(bytes(name_));
        if (name == INSTALL_MODULE) return Actions.InstallModule;
        if (name == UPGRADE_MODULE) return Actions.UpgradeModule;
        if (name == ACTIVATE_POLICY) return Actions.ActivatePolicy;
        if (name == DEACTIVATE_POLICY) return Actions.DeactivatePolicy;
        // Reject unsupported actions during off-chain batch construction.
        // forge-lint: disable-next-line(require-revert-in-loop)
        revert KernelBatch_UnsupportedAction(name_);
    }
}
