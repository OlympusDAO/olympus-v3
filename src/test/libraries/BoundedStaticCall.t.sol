// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Libraries
import {BoundedStaticCall} from "src/libraries/BoundedStaticCall.sol";

// Contracts
import {Test} from "@forge-std-1.16.2/Test.sol";
import {BoundedStaticCallTarget} from "src/test/libraries/fixtures/BoundedStaticCallTarget.sol";

contract BoundedStaticCallTest is Test {
    uint256 internal constant _GAS_LIMIT = 100_000;
    uint256 internal constant _WORD = 32;
    uint256 internal constant _CAPTURED = 256;

    /// @notice The gas left for the reads around a call that burns its limit.
    uint256 internal constant _OVERHEAD = 30_000;

    BoundedStaticCallTarget internal _target;

    function setUp() public {
        _target = new BoundedStaticCallTarget();
        vm.label(address(_target), "target");
    }

    function _read(
        bytes memory callData_
    ) internal view returns (bool success, uint256 value, bytes memory data) {
        return BoundedStaticCall.readUint256(address(_target), _GAS_LIMIT, callData_);
    }

    function _assertFailure(bytes memory callData_, bytes memory expectedData_) internal view {
        (bool success, uint256 value, bytes memory data) = _read(callData_);
        assertFalse(success, "the read should fail");
        assertEq(value, 0, "the value of a failed read");
        assertEq(data, expectedData_, "the captured data");
    }

    // when the target returns exactly one word
    //   [X] the read succeeds with the value computed from the arguments of the calldata
    function test_whenOneWordIsReturned(uint256 first_, uint256 second_) public view {
        (bool success, uint256 value, bytes memory data) = _read(
            abi.encodeCall(BoundedStaticCallTarget.exclusiveOr, (first_, second_))
        );
        assertTrue(success, "the read should succeed");
        assertEq(value, first_ ^ second_, "the value should depend on both arguments");
        assertEq(data, abi.encode(first_ ^ second_), "the captured data");
    }

    // when the target holds no code
    //   [X] the read fails without data
    function test_whenTargetHasNoCode() public {
        (bool success, uint256 value, bytes memory data) = BoundedStaticCall.readUint256(
            makeAddr("noCode"),
            _GAS_LIMIT,
            abi.encodeCall(BoundedStaticCallTarget.exclusiveOr, (1, 2))
        );
        assertFalse(success, "the read should fail");
        assertEq(value, 0, "the value of a failed read");
        assertEq(data.length, 0, "no data");
    }

    // when the target reverts
    //   [X] the read fails and returns the revert data, cut to 256 bytes
    //   [X] revert data of one word is not taken for an answer
    function test_whenTargetReverts() public view {
        uint256[6] memory lengths = [uint256(0), 4, _WORD, _CAPTURED, _CAPTURED + 1, 10_000];
        for (uint256 i; i < lengths.length; ++i) {
            _assertFailure(
                abi.encodeCall(BoundedStaticCallTarget.revertBytes, (lengths[i])),
                new bytes(lengths[i] > _CAPTURED ? _CAPTURED : lengths[i])
            );
        }
    }

    // when the target returns anything but one word
    //   [X] the read fails and returns the answer, cut to 256 bytes
    function test_whenAnotherLengthIsReturned() public view {
        uint256[7] memory lengths = [
            uint256(0),
            1,
            _WORD - 1,
            _WORD + 1,
            2 * _WORD,
            _CAPTURED + 1,
            10_000
        ];
        for (uint256 i; i < lengths.length; ++i) {
            _assertFailure(
                abi.encodeCall(BoundedStaticCallTarget.returnBytes, (lengths[i])),
                new bytes(lengths[i] > _CAPTURED ? _CAPTURED : lengths[i])
            );
        }
    }

    // when the target consumes all the gas it is handed
    //   [X] the read fails without data and costs the caller the gas limit, not more
    function test_whenTargetBurnsItsGas() public view {
        uint256 gasBefore = gasleft();
        _assertFailure(abi.encodeCall(BoundedStaticCallTarget.burnGas, ()), "");
        uint256 used = gasBefore - gasleft();
        assertGe(used, _GAS_LIMIT, "the target should be handed the gas limit");
        assertLe(used, _GAS_LIMIT + _OVERHEAD, "the caller should keep the rest of its gas");
    }

    // when the target writes to storage
    //   [X] the read fails: the call is static
    function test_whenTargetWrites() public view {
        (bool success, , ) = _read(abi.encodeCall(BoundedStaticCallTarget.write, ()));
        assertFalse(success, "a write should fail");
    }

    // ========== readWords ========== //

    function _readWords(
        bytes memory callData_,
        uint256 wordCount_
    ) internal view returns (bool success, bytes memory data) {
        return BoundedStaticCall.readWords(address(_target), _GAS_LIMIT, callData_, wordCount_);
    }

    // given each word count from zero to the largest one
    //   when the target returns exactly that many words
    //     [X] the read succeeds and returns the answer
    //   when the target returns one byte less, one byte more, or one word more
    //     [X] the read fails and returns the answer, cut to 256 bytes
    function test_readWords_whenWordCountIsReturned() public view {
        for (uint256 count; count <= BoundedStaticCall.MAX_WORD_COUNT; ++count) {
            uint256 length = count * _WORD;
            (bool success, bytes memory data) = _readWords(
                abi.encodeCall(BoundedStaticCallTarget.returnBytes, (length)),
                count
            );
            assertTrue(success, "an answer of the expected word count should be accepted");
            assertEq(data, new bytes(length), "the captured data");

            uint256[3] memory others = [length + 1, length + _WORD, length == 0 ? 1 : length - 1];
            for (uint256 i; i < others.length; ++i) {
                (success, data) = _readWords(
                    abi.encodeCall(BoundedStaticCallTarget.returnBytes, (others[i])),
                    count
                );
                assertFalse(success, "an answer of another length should be rejected");
                assertEq(
                    data,
                    new bytes(others[i] > _CAPTURED ? _CAPTURED : others[i]),
                    "the captured data of a rejected answer"
                );
            }
        }
    }

    // when the target returns words that are not zero
    //   [X] the read returns them unchanged, for the caller to decode
    function test_readWords_returnsTheWords(uint256 first_, uint256 second_) public view {
        (bool success, bytes memory data) = _readWords(
            abi.encodeCall(BoundedStaticCallTarget.pair, (first_, second_)),
            2
        );
        assertTrue(success, "the read should succeed");
        (uint256 first, uint256 second) = abi.decode(data, (uint256, uint256));
        assertEq(first, first_, "the first word");
        assertEq(second, second_, "the second word");
    }

    // when the word count exceeds the largest one
    //   [X] the read fails, also for an answer of exactly that many words: an answer of 256 bytes
    //       is not told apart from a longer one
    function test_readWords_whenWordCountIsTooLarge() public view {
        uint256[2] memory counts = [
            BoundedStaticCall.MAX_WORD_COUNT + 1,
            BoundedStaticCall.MAX_WORD_COUNT + 2
        ];
        for (uint256 i; i < counts.length; ++i) {
            (bool success, bytes memory data) = _readWords(
                abi.encodeCall(BoundedStaticCallTarget.returnBytes, (counts[i] * _WORD)),
                counts[i]
            );
            assertFalse(success, "a word count above the largest one should be rejected");
            assertEq(data.length, _CAPTURED, "the answer is cut to the captured length");
        }
    }

    // when the target reverts with data of the expected length, burns its gas, or holds no code
    //   [X] the read fails
    function test_readWords_whenTheCallFails() public {
        (bool success, bytes memory data) = _readWords(
            abi.encodeCall(BoundedStaticCallTarget.revertBytes, (3 * _WORD)),
            3
        );
        assertFalse(success, "revert data of three words is not an answer");
        assertEq(data, new bytes(3 * _WORD), "the captured revert data");

        (success, data) = _readWords(abi.encodeCall(BoundedStaticCallTarget.burnGas, ()), 3);
        assertFalse(success, "a call that burns its gas should fail");
        assertEq(data.length, 0, "no data of a call out of gas");

        (success, data) = BoundedStaticCall.readWords(
            makeAddr("noCode"),
            _GAS_LIMIT,
            abi.encodeCall(BoundedStaticCallTarget.returnBytes, (0)),
            0
        );
        assertFalse(success, "an address without code is not an empty answer");
        assertEq(data.length, 0, "no data of an address without code");
    }
}
