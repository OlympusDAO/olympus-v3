// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Interfaces
import {IClearinghouseReserve} from "src/policies/interfaces/IClearinghouseReserve.sol";
import {IGenericClearinghouse} from "src/policies/interfaces/IGenericClearinghouse.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";
import {IYieldRepurchaseFacilityV2ClearinghouseCalculator} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2ClearinghouseCalculator.sol";

// Libraries
import {BoundedStaticCall} from "src/libraries/BoundedStaticCall.sol";
import {YieldRepurchaseFacilityV2Constants} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2Constants.sol";

/// @title YieldRepurchaseFacilityV2ClearinghouseReadLib
/// @notice An internal library of the bounded reads of the Clearinghouse interest of the
///         YieldRepurchaseFacilityV2: the reserve a Clearinghouse names, the reserve it is
///         counted for, its receivables, and the weekly interest the calculator reports.
/// @dev The functions are internal, so they are compiled into each contract that calls them: the
///      linked libraries of the facility, the configuration policy, the calculator, and the lens.
///      Each of them therefore answers one question in one way: whether a Clearinghouse names a
///      reserve, which reserve it is counted for, and whether its receivables can be read. No
///      function reverts on a failure of the contract it reads.
///
///      A read is handed its gas limit, or 63/64 of the gas of the calling frame when that is
///      less (EIP-150), so a read made with too little gas can fail, or be answered differently,
///      on account of the caller. `hasReadGas` tells whether the remaining gas covers a read of
///      a Clearinghouse in full; it does not revert, and a caller whose result must not depend
///      on the gas it was called with reverts with an error of its own interface.
///      `CALCULATOR_GAS_REQUIREMENT` is the gas that covers a call of the calculator in full.
library YieldRepurchaseFacilityV2ClearinghouseReadLib {
    /// @notice The number of ABI words of the answer of `reserveInterest` of the calculator:
    ///         the interest, the number of counted Clearinghouses, and the registry length.
    uint256 internal constant RESERVE_INTEREST_WORD_COUNT = 3;

    /// @notice Gas required on top of the limit of a read of a Clearinghouse and of the gas the
    ///         calling frame keeps back, in gas units.
    /// @dev The margin covers the gas spent between `hasReadGas` and the call of the read: the
    ///      return to the caller and its comparison, the encoding of the calldata, the buffer of
    ///      the returned data, and the access of a Clearinghouse not accessed earlier in the
    ///      transaction (2,600 gas, EIP-2929).
    ///
    ///      Measured with a Clearinghouse that answers differently when it is handed less than
    ///      the limit of the read, as the first access of the Clearinghouse in the transaction.
    ///      In the build of the deploy profile (solc 0.8.36, 400 optimizer runs) the read is
    ///      handed the whole limit from a margin between 3,500 and 3,600 gas on in the
    ///      calculator, and between 3,400 and 3,500 gas on in the inclusion, in a change of an
    ///      offset, and in the validation of an offset by the configuration policy. In the build
    ///      of the default profile (Solar 0.3.1, no optimizer) it is from a margin between 3,300
    ///      and 3,400 gas on in the calculator, and between 3,100 and 3,200 gas on in the three
    ///      others. The value is above all of them.
    uint256 internal constant READ_GAS_MARGIN = 5_000;

    /// @notice Gas required before a read of a Clearinghouse, in gas units.
    /// @dev A call forwards at most 63/64 of the gas available to the calling frame (EIP-150),
    ///      so forwarding the limit of the read in full takes the limit plus one 63rd of it
    ///      (see `STEP_GAS_RETENTION_DIVISOR`), plus the margin: 20,000 + 317 + 5,000.
    uint256 internal constant READ_GAS_REQUIREMENT =
        YieldRepurchaseFacilityV2Constants.CLEARINGHOUSE_READ_GAS_LIMIT +
            YieldRepurchaseFacilityV2Constants.CLEARINGHOUSE_READ_GAS_LIMIT /
            YieldRepurchaseFacilityV2Constants.STEP_GAS_RETENTION_DIVISOR +
            READ_GAS_MARGIN;

    /// @notice Gas required on top of the limit of a call of the calculator and of the gas the
    ///         calling frame keeps back, in gas units.
    /// @dev The margin covers the gas spent between the check of the remaining gas and the call:
    ///      the encoding of the calldata, the buffer of the returned data, and the access of a
    ///      calculator not accessed earlier in the transaction (EIP-2929). With a margin below
    ///      that gas, a call that is handed less than its limit passes the check, and its failure
    ///      is not told apart from a failure of the calculator. A margin above it raises the gas
    ///      the check requires by the difference.
    uint256 internal constant CALCULATOR_GAS_MARGIN = 5_000;

    /// @notice Gas required before a call of the calculator for the call to be handed
    ///         `CLEARINGHOUSE_CALCULATOR_GAS_LIMIT` gas, in gas units.
    /// @dev The limit, one 63rd of it, which the calling frame keeps back (see
    ///      `STEP_GAS_RETENTION_DIVISOR`), and the margin. It covers the one call that follows the
    ///      check, `readWeeklyReserveInterest` or a call of `clearinghouseInterest`.
    ///
    ///      The weekly reset of the facility does not require it: a failure of the calculator in a
    ///      step that was handed less than its gas limit reverts the step
    ///      (`YieldRepurchaseFacilityV2StepGasLib`).
    uint256 internal constant CALCULATOR_GAS_REQUIREMENT =
        YieldRepurchaseFacilityV2Constants.CLEARINGHOUSE_CALCULATOR_GAS_LIMIT +
            YieldRepurchaseFacilityV2Constants.CLEARINGHOUSE_CALCULATOR_GAS_LIMIT /
            YieldRepurchaseFacilityV2Constants.STEP_GAS_RETENTION_DIVISOR +
            CALCULATOR_GAS_MARGIN;

    /// @notice Returns whether the remaining gas covers one read of a Clearinghouse in full:
    ///         `readNamedReserve`, `readPrincipalReceivables`, or the `reserve()` read of
    ///         `countedReserve`.
    /// @dev The check covers the one read that follows it. With `sufficient` true and less than
    ///      `READ_GAS_MARGIN` gas spent between the check and the call of that read, the read is
    ///      handed `CLEARINGHOUSE_READ_GAS_LIMIT` gas, so it fails only on account of the
    ///      Clearinghouse.
    /// @return sufficient Whether the remaining gas is at least `READ_GAS_REQUIREMENT`.
    /// @return available The remaining gas, in gas units.
    function hasReadGas() internal view returns (bool sufficient, uint256 available) {
        available = gasleft();
        sufficient = available >= READ_GAS_REQUIREMENT;
    }

    /// @notice Reads the reserve a Clearinghouse names through `reserve()`.
    /// @dev The call is handed `CLEARINGHOUSE_READ_GAS_LIMIT` gas. The Clearinghouse names a
    ///      reserve when the call returns exactly one ABI word that is a non-zero address. It
    ///      names none when the call reverts or runs out of the gas it was handed, when the
    ///      address holds no code, when the answer has another length, when the word is zero, and
    ///      when the word has a bit set above the 160 bits of an address.
    /// @param clearinghouse_ The Clearinghouse.
    /// @return namedReserve The reserve the Clearinghouse names, or the zero address when it
    ///         names none.
    function readNamedReserve(address clearinghouse_) internal view returns (address namedReserve) {
        (bool success, uint256 word, ) = BoundedStaticCall.readUint256(
            clearinghouse_,
            YieldRepurchaseFacilityV2Constants.CLEARINGHOUSE_READ_GAS_LIMIT,
            abi.encodeCall(IClearinghouseReserve.reserve, ())
        );
        if (!success || word > type(uint160).max) return address(0);

        // The comparison above bounds the word by the largest address
        // forge-lint: disable-next-line(unsafe-typecast)
        return address(uint160(word));
    }

    /// @notice Returns the reserve a Clearinghouse is counted for, given its status in the
    ///         facility.
    /// @dev An excluded Clearinghouse is not called, and `reserve()` of an included one is not
    ///      read.
    /// @param clearinghouse_ The Clearinghouse.
    /// @param status_ The status of the Clearinghouse in the facility.
    /// @param includedReserve_ The reserve the facility stores with an `Included` status.
    /// @return reserve The reserve the Clearinghouse is counted for: none (the zero address) for
    ///         `Excluded`, `includedReserve_` for `Included`, and the reserve the Clearinghouse
    ///         names (see `readNamedReserve`), or none, for `Default`.
    function countedReserve(
        address clearinghouse_,
        IYieldRepurchaseFacilityV2.ClearinghouseStatus status_,
        address includedReserve_
    ) internal view returns (address reserve) {
        if (status_ == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded) return address(0);
        if (status_ == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included)
            return includedReserve_;
        return readNamedReserve(clearinghouse_);
    }

    /// @notice Reads the `principalReceivables` of a Clearinghouse.
    /// @dev The call is handed `CLEARINGHOUSE_READ_GAS_LIMIT` gas. The setters of the facility
    ///      and the calculator read the receivables through this function. The gas a getter
    ///      consumes depends on the state that earlier calls of the transaction accessed
    ///      (EIP-2929), so a read that fits the limit after such a call can exceed it without
    ///      one.
    /// @param clearinghouse_ The Clearinghouse.
    /// @return success Whether the read returned exactly one ABI word within the gas limit.
    /// @return receivables The receivables, or zero when `success` is false.
    function readPrincipalReceivables(
        address clearinghouse_
    ) internal view returns (bool success, uint256 receivables) {
        (success, receivables, ) = BoundedStaticCall.readUint256(
            clearinghouse_,
            YieldRepurchaseFacilityV2Constants.CLEARINGHOUSE_READ_GAS_LIMIT,
            abi.encodeCall(IGenericClearinghouse.principalReceivables, ())
        );
    }

    /// @notice Reads from the calculator the interest that the Clearinghouses counted for a
    ///         reserve accrue over one week, the number of those Clearinghouses, and the length
    ///         of the registry the calculator walked.
    /// @dev The call is handed `CLEARINGHOUSE_CALCULATOR_GAS_LIMIT` gas.
    /// @param calculator_ The Clearinghouse interest calculator.
    /// @param facility_ The facility whose Clearinghouse statuses and offsets the calculator
    ///        reads.
    /// @param chreg_ The CHREG module whose registry the calculator walks.
    /// @param reserve_ The reserve token.
    /// @return success Whether the calculator returned exactly three ABI words within the gas
    ///         limit.
    /// @return interest The interest, in units of `reserve_`, or zero when `success` is false.
    /// @return counted The number of Clearinghouses the calculator counts for `reserve_`, or
    ///         zero when `success` is false.
    /// @return registryLength The number of registry entries the calculator walked, or zero
    ///         when `success` is false.
    /// @return data The returned data, or the revert data, truncated to 256 bytes; empty as well
    ///         when the calculator holds no code or ran out of gas.
    function readWeeklyReserveInterest(
        address calculator_,
        address facility_,
        address chreg_,
        address reserve_
    )
        internal
        view
        returns (
            bool success,
            uint256 interest,
            uint256 counted,
            uint256 registryLength,
            bytes memory data
        )
    {
        (success, data) = BoundedStaticCall.readWords(
            calculator_,
            YieldRepurchaseFacilityV2Constants.CLEARINGHOUSE_CALCULATOR_GAS_LIMIT,
            abi.encodeCall(
                IYieldRepurchaseFacilityV2ClearinghouseCalculator.reserveInterest,
                (
                    facility_,
                    chreg_,
                    reserve_,
                    YieldRepurchaseFacilityV2Constants.CLEARINGHOUSE_INTEREST_PERIOD
                )
            ),
            RESERVE_INTEREST_WORD_COUNT
        );
        // Every word of the answer is a `uint256`, so the decoding does not revert
        if (success)
            (interest, counted, registryLength) = abi.decode(data, (uint256, uint256, uint256));
    }
}
