// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IHeartSchedule
/// @notice The beat schedule of the Heart, as its periodic tasks read it from their caller: the
///         time of the last beat and the period between two beats.
/// @dev `OlympusHeart` provides both functions. A beat is due at `lastBeat() + frequency()`. The
///      Heart is expected to update `lastBeat()` after its periodic tasks have run, so that a task
///      reads the value of the previous beat while a beat is executing.
interface IHeartSchedule {
    /// @notice Returns the time of the last beat.
    /// @return timestamp The timestamp of the last beat, in seconds.
    function lastBeat() external view returns (uint48 timestamp);

    /// @notice Returns the period between two beats.
    /// @return period The period, in seconds.
    function frequency() external view returns (uint48 period);
}
