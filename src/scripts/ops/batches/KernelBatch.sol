// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {Actions, Kernel} from "src/Kernel.sol";
import {BatchScriptV2} from "src/scripts/ops/lib/BatchScriptV2.sol";

/// @notice Ordered Kernel membership operations on env.json keys supplied in the args file.
/// @dev The selected owner must be the Kernel executor. Kernel guards and batch simulation apply.
contract KernelBatch is BatchScriptV2 {
    error KernelBatch_UnsupportedAction(uint256 action);

    struct KernelAction {
        uint256 action;
        string target;
    }

    /// @notice Install or upgrade modules and activate or deactivate policies in one ordered batch.
    /// @dev Reverts if an action is outside the four Kernel membership operations.
    // The batch validates and resolves every reviewed entry before proposing any calls.
    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function executeActions(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        address kernel = _envAddressNotZero("olympus.Kernel");
        KernelAction[] memory actions = abi.decode(
            vm.parseJsonTypeArray(
                _argsFile,
                ".functions[?(@.name == 'executeActions')].args.actions",
                "KernelAction(uint256 action,string target)"
            ),
            (KernelAction[])
        );
        console2.log("Kernel", kernel);
        for (uint256 i; i < actions.length; ++i) {
            KernelAction memory instruction = actions[i];
            if (instruction.action > uint256(Actions.DeactivatePolicy))
                revert KernelBatch_UnsupportedAction(instruction.action);
            address target = _envAddressNotZero(instruction.target);
            console2.log("Action", instruction.action);
            console2.log(instruction.target, target);
            addToBatch(
                kernel,
                abi.encodeCall(Kernel.executeAction, (Actions(instruction.action), target))
            );
        }
        proposeBatch();
    }
}
