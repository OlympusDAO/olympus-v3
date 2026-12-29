// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {BatchScriptV2} from "src/scripts/ops/lib/BatchScriptV2.sol";

/// @notice Common entry point for ordered, named governance actions.
/// @dev Args use the standard functions array with a sendActions entry. Its args.actions
///      array contains the ordered actions, each with a string action and action-specific fields.
///      Derived scripts validate and encode every action before simulating or proposing the batch.
abstract contract MultipleActionBatchScript is BatchScriptV2 {
    /// @notice Thrown when a raw action address is malformed or zero.
    ///
    /// @param input Raw address supplied for the action
    error MultipleActionBatchScript_InvalidAddress(string input);

    /// @notice Thrown by a derived script when it does not support an action name.
    ///
    /// @param action Unsupported action name
    error MultipleActionBatchScript_UnsupportedAction(string action);

    /// @notice Minimal typed schema for dispatching actions with different fields.
    /// @dev Additional fields are read from the original JSON by index.
    ///
    /// @param action Name of the action to dispatch
    struct NamedAction {
        string action;
    }

    /// @notice Execute the selected script's ordered actions through the standard batch flow.
    ///
    /// @param useDaoMS_             Whether to use the DAO multisig
    /// @param argsFile_             Path to the batch arguments file
    /// @param ledgerDerivationPath_ Ledger derivation path, if applicable
    function sendActions(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _buildActions();
        proposeBatch();
    }

    /// @notice Decode the ordered actions using the derived script's typed schema.
    ///
    /// @param typeDescription_ Struct type description for the action-specific fields
    /// @return bytes ABI-encoded array of actions
    function _readActions(string memory typeDescription_) internal view returns (bytes memory) {
        return
            vm.parseJsonTypeArray(
                _argsFile,
                ".functions[?(@.name == 'sendActions')].args.actions",
                typeDescription_
            );
    }

    /// @notice Resolve an action's address field from a raw address or chain environment key.
    /// @dev Raw addresses must have a 0x prefix, exactly 40 hexadecimal digits, and be nonzero.
    ///
    /// @param input_ Raw address or environment key
    /// @return address Resolved nonzero address
    // Parsing and validation are required per action during off-chain batch construction.
    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function _resolveActionAddress(string memory input_) internal view returns (address) {
        bytes memory raw = bytes(input_);
        if (raw.length >= 2 && raw[0] == "0" && raw[1] == "x") {
            if (raw.length != 42) revert MultipleActionBatchScript_InvalidAddress(input_);
            try vm.parseAddress(input_) returns (address parsed) {
                if (parsed == address(0)) revert MultipleActionBatchScript_InvalidAddress(input_);
                return parsed;
            } catch {
                revert MultipleActionBatchScript_InvalidAddress(input_);
            }
        }
        return _envAddressNotZero(input_);
    }

    /// @notice Build heterogeneous actions in their reviewed order.
    /// @dev Requires a string action field on every entry, regardless of its other fields.
    /// @dev Scripts with a uniform action schema may use _readActions directly instead.
    ///
    /// @param buildAction_ Callback receiving the action name and its indexed JSON path
    function _buildNamedActions(
        function(string memory, string memory) internal buildAction_
    ) internal {
        NamedAction[] memory actions = abi.decode(
            _readActions("NamedAction(string action)"),
            (NamedAction[])
        );
        for (uint256 i; i < actions.length; ++i) {
            console2.log("Action", i + 1, actions[i].action);
            // Construct the JSON path for each reviewed entry during off-chain batch construction.
            // forge-lint: disable-next-line(calls-loop)
            buildAction_(actions[i].action, string.concat("actions[", vm.toString(i), "]"));
        }
    }

    /// @notice Read, resolve and log an action's required address field.
    /// @dev Reads by index, including repeated actions with the same name.
    ///
    /// @param path_ Indexed JSON path relative to args
    /// @param key_  Name of the required address field
    /// @return value Resolved nonzero address
    function _readActionAddress(
        string memory path_,
        string memory key_
    ) internal view returns (address value) {
        value = _resolveActionAddress(
            _readBatchArgString("sendActions", string.concat(path_, ".", key_))
        );
        console2.log(key_, value);
    }

    /// @notice Read and log an action's required uint256 field.
    ///
    /// @param path_ Indexed JSON path relative to args
    /// @param key_  Name of the required uint256 field
    /// @return value Decoded unsigned integer
    function _readActionUint256(
        string memory path_,
        string memory key_
    ) internal view returns (uint256 value) {
        value = _readBatchArgUint256("sendActions", string.concat(path_, ".", key_));
        console2.log(key_, value);
    }

    /// @notice Read and log an action's required boolean field.
    ///
    /// @param path_ Indexed JSON path relative to args
    /// @param key_  Name of the required boolean field
    /// @return value Decoded boolean
    function _readActionBool(
        string memory path_,
        string memory key_
    ) internal view returns (bool value) {
        value = _readBatchArgBool("sendActions", string.concat(path_, ".", key_));
        console2.log(key_, value);
    }

    /// @notice Read and log an action's required string field.
    ///
    /// @param path_ Indexed JSON path relative to args
    /// @param key_  Name of the required string field
    /// @return value Decoded string
    function _readActionString(
        string memory path_,
        string memory key_
    ) internal view returns (string memory value) {
        value = _readBatchArgString("sendActions", string.concat(path_, ".", key_));
        console2.log(key_, value);
    }

    /// @notice Validate and encode the derived script's ordered actions for the batch.
    function _buildActions() internal virtual;
}
