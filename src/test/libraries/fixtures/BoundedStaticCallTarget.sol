// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

/// @notice The target of the `BoundedStaticCall` tests: one function per kind of answer.
contract BoundedStaticCallTarget {
    uint256 internal _written;

    function exclusiveOr(uint256 first_, uint256 second_) external pure returns (uint256) {
        return first_ ^ second_;
    }

    function pair(uint256 first_, uint256 second_) external pure returns (uint256, uint256) {
        return (first_, second_);
    }

    /// @notice Returns `length_` zero bytes without the ABI encoding.
    function returnBytes(uint256 length_) external pure {
        bytes memory data = new bytes(length_);
        // The raw answer of the given length is the subject of the tests
        // forge-lint: disable-next-line(inline-assembly)
        assembly {
            return(add(data, 32), length_)
        }
    }

    /// @notice Reverts with `length_` zero bytes.
    function revertBytes(uint256 length_) external pure {
        bytes memory data = new bytes(length_);
        // The raw revert data of the given length is the subject of the tests
        // forge-lint: disable-next-line(inline-assembly)
        assembly {
            revert(add(data, 32), length_)
        }
    }

    function burnGas() external pure {
        // forge-lint: disable-next-line(inline-assembly)
        assembly {
            invalid()
        }
    }

    function write() external returns (uint256) {
        return ++_written;
    }
}
