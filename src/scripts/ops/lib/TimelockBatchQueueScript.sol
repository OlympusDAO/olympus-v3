// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IQueueBatch} from "src/policies/interfaces/utils/IQueueBatch.sol";
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";

// Libraries
import {Bytes} from "@openzeppelin-5.7.0/utils/Bytes.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {TimelockBatchScript} from "src/scripts/ops/lib/TimelockBatchScript.sol";

/// @notice Adds queueing for timelocks exposing queueBatch(BatchAction[]).
abstract contract TimelockBatchQueueScript is TimelockBatchScript {
    uint256 internal constant _SELECTOR_LENGTH = 4;
    uint256 internal constant _CAST_COMMAND_PREFIX_LENGTH = 4;

    struct QueueActionArgs {
        string[] args;
        string signature;
        address target;
    }

    /// @notice Queue an ordered list of sub-actions under one timelock action ID.
    /// @dev Each JSON action supplies a target, function signature, and args in Cast's value syntax.
    ///      Invalid arguments fail during encoding. The queue enforces admission and permissions.
    function queueBatch(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        address queue = _envAddressNotZero(_timelockKey());
        QueueActionArgs[] memory inputs = abi.decode(
            vm.parseJsonTypeArray(
                _argsFile,
                ".functions[?(@.name == 'queueBatch')].args.actions",
                "QueueActionArgs(string[] args,string signature,address target)"
            ),
            (QueueActionArgs[])
        );
        ITimelockBatchQueue.BatchAction[] memory actions = new ITimelockBatchQueue.BatchAction[](
            inputs.length
        );
        for (uint256 i; i < inputs.length; ++i) {
            QueueActionArgs memory input = inputs[i];
            bytes memory callData = _encodeCalldata(input.signature, input.args);
            actions[i] = ITimelockBatchQueue.BatchAction({
                target: input.target,
                // Cast emits a four-byte selector followed by the encoded arguments.
                // forge-lint: disable-next-line(unsafe-typecast)
                selector: bytes4(callData),
                payload: Bytes.slice(callData, _SELECTOR_LENGTH)
            });
        }
        console2.log("Queueing sub-actions", actions.length);
        console2.log("Timelock", queue);

        addToBatch(queue, abi.encodeCall(IQueueBatch.queueBatch, (actions)));
        proposeBatch();
    }

    function _encodeCalldata(
        string memory signature_,
        string[] memory args_
    ) internal returns (bytes memory) {
        string[] memory command = new string[](_CAST_COMMAND_PREFIX_LENGTH + args_.length);
        command[0] = "cast";
        command[1] = "calldata";
        command[2] = "--";
        command[3] = signature_;
        for (uint256 i; i < args_.length; ++i) {
            command[_CAST_COMMAND_PREFIX_LENGTH + i] = args_[i];
        }

        // Each action needs one Cast call. The signature and values are positional arguments after `--`.
        // forge-lint: disable-next-line(unsafe-cheatcode,calls-loop)
        return vm.ffi(command);
    }
}
