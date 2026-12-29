// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IYieldRepurchaseFacilityV2Task
/// @notice The interface of the Heart task of the multi-asset Yield Repurchase Facility (YRF): the
///         periodic task that the Heart calls at each beat and that calls `execute` of the
///         facility.
/// @dev The implementation is also expected to implement `IPeriodicTask`, whose `execute` is
///      intended to be callable by the holder of the heart role.
///
///      A failure of the facility has one of two outcomes:
///      - A shortage of gas and a nested beat revert the heart beat, so that the sender of the beat
///        cannot leave the facility out by supplying little gas or by sending the beat from within
///        a call of the facility. Once the beat is late by `skipDelay`, the facility is skipped
///        with `ExecutionSkipped` and the beat goes on.
///      - Any other failure skips the facility with `ExecutionSkipped`, and the beat goes on.
///
///      A failure counts as a shortage of gas when the facility reverts with
///      `IYieldRepurchaseFacilityV2_InsufficientStepGas` or without data, and when the gas that
///      remains is not above `gasReserve`, in which case the facility is not called. A facility
///      that reverts without data for another reason is therefore skipped only from a late beat on
///      as well.
///
///      A beat counts as nested when the facility reverts with `ReentrancyGuardReentrantCall`: the
///      beat was sent from within a call that holds the reentrancy guard of the facility, by a
///      contract to which that call hands control.
///
///      A skipped facility keeps its epoch, so the next beat repeats the same work.
///
///      The lateness of a beat is counted from `lastBeat() + frequency()` of the caller
///      (`IHeartSchedule`), which is expected to be the Heart. The caller is read only after a
///      shortage of gas or in a nested beat, and only while `skipDelay` is not zero. When it does
///      not answer both functions, for example after the Heart has been replaced by a contract with
///      another interface, the beat counts as not late: these two failures then revert it without a
///      time limit, until `skipDelay` is set to zero or the caller answers.
///
///      While the implementation is not an active policy of its kernel, `IPeriodicTask.execute`
///      returns without any effect, whoever the caller is, and the setters revert with
///      `YieldRepurchaseFacilityV2Task_PolicyNotActive`.
interface IYieldRepurchaseFacilityV2Task {
    // ============ EVENTS ============ //

    /// @notice Emitted when a beat goes on although the facility has failed or was not called.
    /// @dev The two parameters tell the failures apart:
    ///      - A shortage of gas: `reason` is empty or carries
    ///        `IYieldRepurchaseFacilityV2_InsufficientStepGas`. An empty reason with a gas limit
    ///        well above that of the beats that succeed points to a facility that reverts without
    ///        data or consumes all the gas it is handed.
    ///      - A nested beat: `reason` carries `ReentrancyGuardReentrantCall`. The beat was late by
    ///        `skipDelay`, or `skipDelay` was zero.
    ///      - Another failure: `reason` carries any other data.
    /// @param reason The revert data of the facility, truncated to 256 bytes; empty when the
    ///        facility ran out of gas, reverted without data, or was not called.
    /// @param gasLimit The gas limit the facility was called with, in gas units: the gas that
    ///        remained before the call less the gas reserve. The call forwards 63/64 of the gas that
    ///        remains when that is less (EIP-150). Zero when the facility was not called.
    event ExecutionSkipped(bytes reason, uint256 gasLimit);

    /// @notice Emitted when the gas reserve is set.
    /// @param gasReserve The gas reserve, in gas units.
    event GasReserveSet(uint32 gasReserve);

    /// @notice Emitted when the skip delay is set.
    /// @param skipDelay The skip delay, in seconds.
    event SkipDelaySet(uint32 skipDelay);

    // ============ ERRORS ============ //

    /// @notice Thrown when a setter is called while the task is not an active policy of its kernel.
    /// @param policy The address of the task.
    error YieldRepurchaseFacilityV2Task_PolicyNotActive(address policy);

    /// @notice Thrown when the facility supplied at construction does not advertise
    ///         `IYieldRepurchaseFacilityV2Write` through ERC165.
    /// @param facility The rejected facility address.
    error YieldRepurchaseFacilityV2Task_InvalidFacility(address facility);

    /// @notice Thrown when the gas reserve is above `5_000_000`.
    error YieldRepurchaseFacilityV2Task_GasReserveTooHigh();

    /// @notice Thrown when the skip delay is above one hour.
    error YieldRepurchaseFacilityV2Task_SkipDelayTooLong();

    /// @notice Thrown when the facility has failed for a shortage of gas, or because the beat is
    ///         nested, in a beat that is not late by the skip delay yet.
    /// @dev `reason` tells the two apart, as in `ExecutionSkipped`. The beat calls the facility
    ///      again when it is repeated: with more gas after a shortage, and from outside the call
    ///      that holds the reentrancy guard of the facility after a nested beat.
    /// @param reason The revert data of the facility, truncated to 256 bytes; empty when the
    ///        facility ran out of gas, reverted without data, or was not called.
    /// @param gasLimit The gas limit the facility was called with, in gas units, as in
    ///        `ExecutionSkipped`.
    error YieldRepurchaseFacilityV2Task_ExecutionFailed(bytes reason, uint256 gasLimit);

    // ============ FUNCTIONS ============ //

    /// @notice Sets the gas reserve: the gas that is kept from the facility for the rest of the
    ///         beat.
    /// @dev Callable by the admin and yrf_admin roles, while the task is an active policy of its
    ///      kernel. The reserve must not exceed `5_000_000`. It applies from the next beat on.
    ///
    ///      The reserve pays for the reads of the caller, the event, and the periodic tasks after
    ///      this one when the facility has consumed all the gas it was handed:
    ///      - A reserve that is too small leaves the tasks after this one without gas when the
    ///        facility fails, and the beat reverts even when it is late by `skipDelay`.
    ///      - A reserve that is too large leaves the facility short of gas, and the beats wait for
    ///        `skipDelay`.
    ///
    ///      Emits `GasReserveSet`.
    /// @param gasReserve_ The gas reserve, in gas units.
    function setGasReserve(uint32 gasReserve_) external;

    /// @notice Sets the skip delay: how late a beat has to be for a shortage of gas or a nested
    ///         beat to skip the facility instead of reverting the beat.
    /// @dev Callable by the admin and yrf_admin roles, while the task is an active policy of its
    ///      kernel. The delay must not exceed one hour. It applies from the next beat on.
    ///
    ///      - A delay that is too short makes it easier to skip the facility: the sender of a beat
    ///        waits for less time before a small amount of gas or a nested beat leaves the facility
    ///        out. With a zero delay any beat can be sent that way, and the caller is not read.
    ///      - A delay that is too long keeps the Heart from beating for longer when the facility
    ///        needs more gas than a beat can supply.
    ///
    ///      Emits `SkipDelaySet`.
    /// @param skipDelay_ The skip delay, in seconds; zero skips the facility at once.
    function setSkipDelay(uint32 skipDelay_) external;

    // ============ VIEW FUNCTIONS ============ //

    /// @notice Returns the facility the task calls.
    /// @return facility_ The facility address.
    function facility() external view returns (address facility_);

    /// @notice Returns the gas that is kept from the facility for the rest of the beat.
    /// @return gasReserve_ The gas reserve, in gas units.
    function gasReserve() external view returns (uint32 gasReserve_);

    /// @notice Returns how late a beat has to be for a shortage of gas or a nested beat to skip the
    ///         facility instead of reverting the beat.
    /// @return skipDelay_ The skip delay, in seconds; zero skips the facility at once.
    function skipDelay() external view returns (uint32 skipDelay_);
}
