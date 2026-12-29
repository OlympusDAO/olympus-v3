// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

// Libraries
import {SafeCall} from "src/libraries/SafeCall.sol";

/// @title BoundedStaticCall
/// @notice Reads a fixed number of ABI words from a contract through a static call with any
///         calldata and a gas limit, without propagating a failure of the call or of the
///         decoding.
/// @dev `SafeCallDecoder` reads getters without arguments and forwards the gas of the caller.
///      This library takes the calldata and the gas limit from the caller, so that a target that
///      consumes all the gas it is handed leaves the caller the rest.
library BoundedStaticCall {
    /// @notice The length of one ABI word, in bytes.
    uint256 internal constant ABI_WORD_SIZE = 32;

    /// @notice The maximum number of returned bytes copied into memory.
    /// @dev The cap exceeds `MAX_WORD_COUNT` words, so an answer longer than the expected one is
    ///      told apart from an answer of exactly the expected length.
    uint16 internal constant MAX_RETURNDATA_LENGTH = 256;

    /// @notice The largest number of words `readWords` tells apart from a longer answer.
    /// @dev `MAX_RETURNDATA_LENGTH / ABI_WORD_SIZE - 1`: an answer of that many words is shorter
    ///      than the copied length, so a longer one still shows a greater length.
    uint256 internal constant MAX_WORD_COUNT = 7;

    /// @notice Static-calls `target_` with at most `gasLimit_` gas and accepts an answer of
    ///         exactly `wordCount_` ABI words.
    /// @dev The call is handed `gasLimit_` gas, or 63/64 of the gas available to the calling
    ///      frame when that is less (EIP-150). It fails, without a revert, when the target holds
    ///      no code, when the call reverts or runs out of the gas it was handed, when the answer
    ///      is shorter or longer than `wordCount_` words, and when `wordCount_` exceeds
    ///      `MAX_WORD_COUNT`. The words are not decoded: the caller decodes `data` after
    ///      `success`, and a word that is out of the range of its type reverts that decoding.
    /// @param target_ The contract to query.
    /// @param gasLimit_ The gas limit of the call, in gas units.
    /// @param callData_ The calldata: the selector and the encoded arguments.
    /// @param wordCount_ The number of ABI words of an accepted answer, at most `MAX_WORD_COUNT`.
    /// @return success Whether the call succeeded and returned exactly `wordCount_` ABI words.
    /// @return data The returned data, or the revert data, truncated to `MAX_RETURNDATA_LENGTH`
    ///         bytes; empty as well when the target holds no code or the call ran out of gas.
    function readWords(
        address target_,
        uint256 gasLimit_,
        bytes memory callData_,
        uint256 wordCount_
    ) internal view returns (bool success, bytes memory data) {
        (success, data) = SafeCall.safeStaticCall(
            target_,
            gasLimit_,
            MAX_RETURNDATA_LENGTH,
            callData_
        );
        success =
            success &&
            wordCount_ <= MAX_WORD_COUNT &&
            data.length == wordCount_ * ABI_WORD_SIZE;
    }

    /// @notice Static-calls `target_` with at most `gasLimit_` gas and decodes an answer of
    ///         exactly one ABI word as a `uint256`.
    /// @dev `readWords` with one word: the call fails, without a revert, under the same
    ///      conditions.
    /// @param target_ The contract to query.
    /// @param gasLimit_ The gas limit of the call, in gas units.
    /// @param callData_ The calldata: the selector and the encoded arguments.
    /// @return success Whether the call succeeded and returned exactly one ABI word.
    /// @return value The decoded word, or zero when `success` is false.
    /// @return data The returned data, or the revert data, truncated to `MAX_RETURNDATA_LENGTH`
    ///         bytes; empty as well when the target holds no code or the call ran out of gas.
    function readUint256(
        address target_,
        uint256 gasLimit_,
        bytes memory callData_
    ) internal view returns (bool success, uint256 value, bytes memory data) {
        (success, data) = readWords(target_, gasLimit_, callData_, 1);
        if (success) value = abi.decode(data, (uint256));
    }
}
