// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Interfaces
import {IERC165} from "@openzeppelin-5.7.0/utils/introspection/IERC165.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";
import {IYieldRepurchaseFacilityV2ClearinghouseCalculator} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2ClearinghouseCalculator.sol";
import {IYieldRepurchaseFacilityV2View} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2View.sol";

// Libraries
import {Math} from "@openzeppelin-5.7.0/utils/math/Math.sol";
import {FullMath} from "src/libraries/FullMath.sol";
import {YieldRepurchaseFacilityV2ClearinghouseReadLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ClearinghouseReadLib.sol";

// Modules
import {CHREGv1} from "src/modules/CHREG/CHREG.v1.sol";

/// @title YieldRepurchaseFacilityV2ClearinghouseCalculator
/// @notice Computes the Clearinghouse interest of a YieldRepurchaseFacilityV2: simple interest of
///         0.5% per year on the principal receivables above the offset of each Clearinghouse of
///         the CHREG registry that is counted for a reserve.
/// @dev The contract holds no state and no privileges. It walks the registry of the CHREG module
///      passed as an argument, reads the status and the offset of each entry from the facility
///      passed as an argument, and reads `reserve()` and `principalReceivables()` from the
///      Clearinghouse. The facility replaces it through `setClearinghouseCalculator`.
///
///      The reserve an entry is counted for is that of
///      `YieldRepurchaseFacilityV2ClearinghouseReadLib.countedReserve`: the status is read first,
///      an excluded Clearinghouse is not called, and `reserve()` of an included one is not read.
///
///      The two reads of a Clearinghouse are made with `CLEARINGHOUSE_READ_GAS_LIMIT` gas each and
///      without propagating a failure: a Clearinghouse with the default status whose `reserve()`
///      fails is counted for no reserve, and a counted Clearinghouse whose
///      `principalReceivables()` fails adds no interest. Before each of the two reads the
///      remaining gas is required to cover the limit of the read (`_requireReadGas`), so a
///      Clearinghouse is not left out for lack of gas of the caller: the call reverts.
///
///      The gas of `reserveInterest` grows with the registry, so a gas limit of the caller
///      bounds the length of the registry it can answer for.
contract YieldRepurchaseFacilityV2ClearinghouseCalculator is
    IYieldRepurchaseFacilityV2ClearinghouseCalculator,
    IERC165
{
    using FullMath for uint256;

    // ============ CONSTANTS ============ //

    /// @notice Numerator of the annual interest rate (`5 / 1000` = 0.5%).
    uint256 internal constant _RATE_NUMERATOR = 5;

    /// @notice Denominator of the annual interest rate (`5 / 1000` = 0.5%).
    uint256 internal constant _RATE_DENOMINATOR = 1000;

    /// @notice The length of the year of the annual interest rate, in seconds: 52 weeks.
    uint256 internal constant _SECONDS_PER_YEAR = 52 weeks;

    // ============ VIEW FUNCTIONS ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2ClearinghouseCalculator
    /// @dev The registry is read through `registryCount()` and `registry(index)` of the module.
    ///      An address the registry lists twice is counted twice. The interest of each
    ///      Clearinghouse is rounded down before it is added, so the sum equals the sum of
    ///      `clearinghouseInterest` over the counted entries. For the zero address as `reserve_`
    ///      nothing is counted and no entry is read.
    ///
    ///      Reverts if:
    ///      - The `registryCount` or a `registry` read of `chreg_` reverts.
    ///      - The `clearinghouseStatus` or the `clearinghouseOffset` read of `facility_` reverts.
    ///      - The gas remaining before a read of a Clearinghouse is below the requirement
    ///        (`IYieldRepurchaseFacilityV2ClearinghouseCalculator_InsufficientReadGas`).
    ///      - The interest over `elapsed_` overflows `uint256`.
    // The loop runs over the CHREG registry, which grows only through permissioned activations
    // forge-lint: disable-next-item(calls-loop)
    function reserveInterest(
        address facility_,
        address chreg_,
        address reserve_,
        uint256 elapsed_
    ) external view override returns (uint256 interest, uint256 counted, uint256 registryLength) {
        CHREGv1 chreg = CHREGv1(chreg_);
        registryLength = chreg.registryCount();
        // The zero address is the reserve of a Clearinghouse that is counted for none
        if (reserve_ == address(0)) return (0, 0, registryLength);

        IYieldRepurchaseFacilityV2View facility = IYieldRepurchaseFacilityV2View(facility_);
        for (uint256 i; i < registryLength; ++i) {
            address clearinghouse = chreg.registry(i);
            if (_countedReserve(facility, clearinghouse) != reserve_) continue;

            ++counted;
            interest += _interest(facility, clearinghouse, elapsed_);
        }
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2ClearinghouseCalculator
    /// @dev Reverts if:
    ///      - The `clearinghouseStatus` or the `clearinghouseOffset` read of `facility_` reverts.
    ///      - The gas remaining before a read of the Clearinghouse is below the requirement
    ///        (`IYieldRepurchaseFacilityV2ClearinghouseCalculator_InsufficientReadGas`).
    ///      - The interest over `elapsed_` overflows `uint256`.
    function clearinghouseInterest(
        address facility_,
        address clearinghouse_,
        uint256 elapsed_
    ) external view override returns (uint256 interest) {
        IYieldRepurchaseFacilityV2View facility = IYieldRepurchaseFacilityV2View(facility_);
        if (_countedReserve(facility, clearinghouse_) == address(0)) return 0;
        return _interest(facility, clearinghouse_, elapsed_);
    }

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId_) external pure override returns (bool) {
        return
            interfaceId_ == type(IERC165).interfaceId ||
            interfaceId_ == type(IYieldRepurchaseFacilityV2ClearinghouseCalculator).interfaceId;
    }

    // ============ HELPERS ============ //

    /// @notice Returns the reserve a Clearinghouse is counted for, or the zero address when it
    ///         is counted for none.
    /// @dev The status is read from the facility first. `reserve()` is read only for the default
    ///      status, after the gas check of the read.
    // Called for each entry of the CHREG registry, which grows only through permissioned
    // activations
    // forge-lint: disable-next-item(calls-loop)
    function _countedReserve(
        IYieldRepurchaseFacilityV2View facility_,
        address clearinghouse_
    ) private view returns (address) {
        (IYieldRepurchaseFacilityV2.ClearinghouseStatus status, address includedReserve) = facility_
            .clearinghouseStatus(clearinghouse_);
        if (status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Default) _requireReadGas();

        return
            YieldRepurchaseFacilityV2ClearinghouseReadLib.countedReserve(
                clearinghouse_,
                status,
                includedReserve
            );
    }

    /// @notice Returns the interest of one Clearinghouse over a period, rounded down.
    /// @dev The receivables above the offset stored by the facility, floored at zero, earn the
    ///      annual rate for `elapsed_` seconds. Receivables that cannot be read count as zero.
    // Called for each counted entry of the CHREG registry, which grows only through permissioned
    // activations
    // forge-lint: disable-next-item(calls-loop)
    function _interest(
        IYieldRepurchaseFacilityV2View facility_,
        address clearinghouse_,
        uint256 elapsed_
    ) private view returns (uint256) {
        uint256 offset = facility_.clearinghouseOffset(clearinghouse_);

        _requireReadGas();
        // A failed read reports zero receivables, so its flag is not used
        (, uint256 receivables) = YieldRepurchaseFacilityV2ClearinghouseReadLib
            .readPrincipalReceivables(clearinghouse_);

        // effective (reserve units) = receivables (reserve units) - offset (reserve units)
        uint256 effective = Math.saturatingSub(receivables, offset);

        // interest = effective (reserve units) * (5 * elapsed (seconds))
        //            / (1000 * 52 weeks (seconds)) -> reserve units.
        // The multiplication runs in 512 bits and the single division rounds down, so the
        // interest never exceeds the exact value of the rate.
        return effective.mulDiv(_RATE_NUMERATOR * elapsed_, _RATE_DENOMINATOR * _SECONDS_PER_YEAR);
    }

    /// @notice Reverts unless the remaining gas covers a read of a Clearinghouse in full
    ///         (`YieldRepurchaseFacilityV2ClearinghouseReadLib.hasReadGas`).
    /// @dev A read that is handed less than its limit can fail for lack of gas, and the failure
    ///      would read as a Clearinghouse that names no reserve or holds no receivables. With the
    ///      requirement met, a read fails only on account of the Clearinghouse.
    // A shortage of gas rejects the whole answer rather than one entry of the registry
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _requireReadGas() private view {
        (bool sufficient, uint256 available) = YieldRepurchaseFacilityV2ClearinghouseReadLib
            .hasReadGas();
        if (!sufficient)
            revert IYieldRepurchaseFacilityV2ClearinghouseCalculator_InsufficientReadGas(
                YieldRepurchaseFacilityV2ClearinghouseReadLib.READ_GAS_REQUIREMENT,
                available
            );
    }
}
