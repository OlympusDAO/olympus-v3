// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {Actions, Kernel} from "src/Kernel.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Ordered Kernel membership operations on addresses or env.json keys supplied in the args file.
/// @dev The selected owner must be the Kernel executor. Kernel guards and batch simulation apply.
contract KernelBatch is MultipleActionBatchScript {
    error KernelBatch_UnsupportedAction(string action);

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
        KernelAction[] memory actions = abi.decode(
            _readActions("KernelAction(string action,string target)"),
            (KernelAction[])
        );
        console2.log("Kernel", kernel);
        for (uint256 i; i < actions.length; ++i) {
            KernelAction memory instruction = actions[i];
            Actions action = _parseAction(instruction.action);
            address target = _resolveActionAddress(instruction.target);
            console2.log("Action", instruction.action);
            console2.log(instruction.target, target);
            addToBatch(kernel, abi.encodeCall(Kernel.executeAction, (action, target)));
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
