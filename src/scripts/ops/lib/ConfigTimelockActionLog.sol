// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Libraries
import {Bytes} from "@openzeppelin-5.7.0/utils/Bytes.sol";
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";

/// @notice Prints individual ABI argument words from a configuration timelock sub-action.
/// @dev Logging never validates or changes calldata. Truncated or noncanonical words remain
///      diagnostic output; the actual timelock is responsible for rejecting invalid payloads.
library ConfigTimelockActionLog {
    uint256 internal constant WORD_SIZE = 32;

    function readWord(
        bytes memory payload_,
        uint256 index_
    ) internal pure returns (bool present, uint256 value) {
        if (index_ >= payload_.length / WORD_SIZE) return (false, 0);
        return (
            true,
            abi.decode(Bytes.slice(payload_, index_ * WORD_SIZE, (index_ + 1) * WORD_SIZE), (uint256))
        );
    }

    function logUint(bytes memory payload_, uint256 index_, string memory label_) internal pure {
        (bool present, uint256 value) = readWord(payload_, index_);
        if (present) console2.log(label_, value);
        else console2.log(label_, "unavailable");
    }

    function logAddress(bytes memory payload_, uint256 index_, string memory label_) internal pure {
        (bool present, uint256 value) = readWord(payload_, index_);
        if (!present) console2.log(label_, "unavailable");
        else if (value > type(uint160).max) console2.log(label_, "invalid address word", value);
        else console2.log(label_, address(SafeCast.toUint160(value)));
    }

    function logBool(bytes memory payload_, uint256 index_, string memory label_) internal pure {
        (bool present, uint256 value) = readWord(payload_, index_);
        if (!present) console2.log(label_, "unavailable");
        else if (value > 1) console2.log(label_, "invalid boolean word", value);
        else console2.log(label_, value == 1);
    }
}
