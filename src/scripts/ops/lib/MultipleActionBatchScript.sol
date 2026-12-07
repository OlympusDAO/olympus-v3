// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Contracts
import {BatchScriptV2} from "src/scripts/ops/lib/BatchScriptV2.sol";

/// @notice Common entry point for ordered, named governance actions.
/// @dev Args use the standard functions array with an executeActions entry. Its args.actions
///      array contains the ordered actions, each with a string action and action-specific fields.
///      Derived scripts validate and encode every action before simulating or proposing the batch.
abstract contract MultipleActionBatchScript is BatchScriptV2 {
    error MultipleActionBatchScript_InvalidAddress(string input);

    /// @notice Execute the selected script's ordered actions through the standard batch flow.
    ///
    /// @param useDaoMS_             Whether to use the DAO multisig
    /// @param argsFile_             Path to the batch arguments file
    /// @param ledgerDerivationPath_ Ledger derivation path, if applicable
    function executeActions(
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
        return vm.parseJsonTypeArray(
            _argsFile,
            ".functions[?(@.name == 'executeActions')].args.actions",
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

    function _buildActions() internal virtual;
}
