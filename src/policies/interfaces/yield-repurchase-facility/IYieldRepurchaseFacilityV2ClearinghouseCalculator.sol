// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IYieldRepurchaseFacilityV2ClearinghouseCalculator
/// @notice The interface of the contract that computes the Clearinghouse interest of the
///         multi-asset Yield Repurchase Facility (YRF) policy. The facility keeps the status and
///         the receivables offset of each Clearinghouse; an implementation reads them from the
///         facility, walks the registry of the CHREG module, and holds the interest model.
/// @dev An implementation is expected to be read-only, to advertise this interface through
///      ERC165, and to serve any facility and any caller: the facility calls it during the weekly
///      reset of a vault and when a vault is removed, and the lens for its views.
///
///      A Clearinghouse is counted for the reserve its status in the facility selects (see
///      `IYieldRepurchaseFacilityV2.ClearinghouseStatus`): an excluded one for none, an included
///      one for the reserve of its inclusion, and one with the default status for the reserve
///      its `reserve()` names, or for none when it names none. An implementation is expected to
///      read the status first, not to call an excluded Clearinghouse, and not to read `reserve()`
///      of an included one.
///
///      The facility bounds the call of `reserveInterest` with a gas limit, accepts an answer of
///      exactly three ABI words, and caps the interest at the Clearinghouse yield cap of the
///      vault. A call that fails contributes no interest for the week. The gas limit bounds the
///      length of the registry an implementation can walk. A weekly reset that is short of gas
///      hands the call less than the limit and accepts its answer, so an implementation is
///      expected to revert when it is short of gas, and not to answer differently.
///
///      Interest amounts are in the units of the reserve a Clearinghouse is counted for. The
///      receivables and the offset of a Clearinghouse are taken as amounts of that reserve.
interface IYieldRepurchaseFacilityV2ClearinghouseCalculator {
    // ============ ERRORS ============ //

    /// @notice Thrown when the gas remaining before a read of a Clearinghouse does not cover
    ///         the gas limit of the read, so that the read could fail for lack of gas and the
    ///         Clearinghouse be left out of the answer.
    /// @param required The gas required before the read, in gas units.
    /// @param available The gas remaining before the read, in gas units.
    error IYieldRepurchaseFacilityV2ClearinghouseCalculator_InsufficientReadGas(
        uint256 required,
        uint256 available
    );

    // ============ VIEW FUNCTIONS ============ //

    /// @notice Returns the interest that the Clearinghouses counted for a reserve accrue over a
    ///         period, at their receivables at the time of the call, with the number of those
    ///         Clearinghouses and the length of the registry walked.
    /// @dev The three values come from one walk of the registry of `chreg_`. The interest is the
    ///      sum of `clearinghouseInterest` over the entries counted for `reserve_`. A
    ///      Clearinghouse whose receivables cannot be read is expected to add nothing to the
    ///      interest, to be counted, and to leave the interest of the others in place.
    /// @param facility_ The facility whose Clearinghouse statuses and offsets are read.
    /// @param chreg_ The CHREG module whose registry is walked.
    /// @param reserve_ The reserve token.
    /// @param elapsed_ The length of the period, in seconds.
    /// @return interest The interest, in units of `reserve_`; zero when no Clearinghouse is
    ///         counted for `reserve_`.
    /// @return counted The number of registry entries counted for `reserve_`, whether or not
    ///         their receivables can be read and whatever interest they add.
    /// @return registryLength The number of registry entries walked.
    function reserveInterest(
        address facility_,
        address chreg_,
        address reserve_,
        uint256 elapsed_
    ) external view returns (uint256 interest, uint256 counted, uint256 registryLength);

    /// @notice Returns the interest that one Clearinghouse accrues over a period, at its
    ///         receivables at the time of the call.
    /// @dev The Clearinghouse is not required to be an entry of the CHREG registry.
    /// @param facility_ The facility whose Clearinghouse status and offset are read.
    /// @param clearinghouse_ The Clearinghouse.
    /// @param elapsed_ The length of the period, in seconds.
    /// @return interest The interest, in units of the reserve the Clearinghouse is counted for;
    ///         zero when it is counted for none or its receivables cannot be read.
    function clearinghouseInterest(
        address facility_,
        address clearinghouse_,
        uint256 elapsed_
    ) external view returns (uint256 interest);
}
