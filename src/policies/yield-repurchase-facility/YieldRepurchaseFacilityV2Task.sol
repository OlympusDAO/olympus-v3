// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Interfaces
import {IERC165} from "@openzeppelin-5.7.0/utils/introspection/IERC165.sol";
import {IPeriodicTask} from "src/interfaces/IPeriodicTask.sol";
import {IVersioned} from "src/interfaces/IVersioned.sol";
import {IHeartSchedule} from "src/policies/interfaces/IHeartSchedule.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";
import {IYieldRepurchaseFacilityV2Task} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Task.sol";
import {IYieldRepurchaseFacilityV2Write} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Write.sol";

// Libraries
import {ERC165Checker} from "@openzeppelin-5.7.0/utils/introspection/ERC165Checker.sol";
import {PolicyDependency} from "src/libraries/PolicyDependency.sol";
import {SafeCall} from "src/libraries/SafeCall.sol";
import {SafeCallDecoder} from "src/libraries/SafeCallDecoder.sol";
import {YieldRepurchaseFacilityV2Constants} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2Constants.sol";

// Modules
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";

// Contracts
import {ReentrancyGuardTransient} from "@openzeppelin-5.7.0/utils/ReentrancyGuardTransient.sol";
import {Kernel, Keycode, Permissions, Policy, toKeycode} from "src/Kernel.sol";
import {PolicyAdminOptimized} from "src/policies/utils/PolicyAdminOptimized.sol";

// Constants
import {HEART_ROLE, YRF_ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

/// @title YieldRepurchaseFacilityV2Task
/// @notice The periodic task of the Heart that calls the YieldRepurchaseFacilityV2 and decides
///         whether a failure of the facility reverts the beat.
/// @dev The task has two aims:
///      - The facility does not hold the Heart for longer than `skipDelay` past the time a beat is
///        due, whatever fails in it, provided that `gasReserve` covers the rest of the beat.
///      - The sender of a beat that is not late by `skipDelay` cannot leave the facility out by
///        supplying little gas or by nesting the beat, that is by sending it from within a call
///        that holds the reentrancy guard of the facility.
///
///      The facility reverts as a whole when one of its steps fails on less gas than the step gas
///      limit (`YieldRepurchaseFacilityV2.execute`), so a beat with a shortage of gas does not run
///      a part of the work of the facility. The task takes that error for a shortage of gas, and a
///      revert without data as well, which is what a call that runs out of gas leaves. The price
///      gate of the facility has an exception, which the task does not change: see
///      `YieldRepurchaseFacilityV2.evaluatePriceGate`.
///
///      The facility rejects a nested beat with `ReentrancyGuardReentrantCall`, ahead of its other
///      checks. Such a beat comes from a contract that is handed control under the guard, for
///      example by a payout token that calls a third party on the transfer in `callback`, which a
///      purchase on a bond market reaches. The guard is released when the call that holds it
///      returns, so it does not affect a beat that is sent outside of such a call.
///
///      Dependency on the Heart: the delay is counted from `lastBeat() + frequency()` of the caller
///      of `execute`. `OlympusHeart.beat` updates `lastBeat` after its periodic tasks, so the value
///      read inside a beat is that of the previous one. A caller that does not provide both
///      functions, such as a Heart with another interface, makes a beat with a shortage of gas and
///      a nested beat revert without a time limit while `skipDelay` is not zero.
///
///      The task has no enabled state of its own: `disable` of the facility makes each beat emit
///      `ExecutionSkipped` with the `NotEnabled` error, and the deactivation of the task in the
///      Kernel makes `execute` return without a call of the facility and without an event.
///
///      The task holds no tokens, requests no module permissions, and writes no storage in
///      `execute`. The reentrancy guard of the facility covers the call.
contract YieldRepurchaseFacilityV2Task is
    Policy,
    PolicyAdminOptimized,
    IYieldRepurchaseFacilityV2Task,
    IPeriodicTask,
    IVersioned
{
    // ============ IMMUTABLES ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2Task
    // The name is the getter the interface declares
    // forge-lint: disable-next-line(screaming-snake-case-immutable)
    address public immutable override facility;

    // ============ STATE ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2Task
    /// @dev Initialized by the constructor and changed through `setGasReserve`.
    uint32 public override gasReserve;

    /// @inheritdoc IYieldRepurchaseFacilityV2Task
    /// @dev Initialized by the constructor and changed through `setSkipDelay`.
    uint32 public override skipDelay;

    // ============ SETUP ============ //

    /// @notice Binds the task to the facility and sets the initial gas reserve and skip delay.
    /// @dev The facility does not have to be active in the Kernel yet. The task is named by the
    ///      facility separately, through `setTask`, once the task is active in the Kernel.
    ///
    ///      Reverts if:
    ///      - `facility_` does not advertise `IYieldRepurchaseFacilityV2Write` through ERC165,
    ///        which includes the zero address and an address without code
    ///        (`YieldRepurchaseFacilityV2Task_InvalidFacility`).
    ///      - The `kernel()` read of `facility_` fails or returns a malformed word
    ///        (`PolicyDependency_InvalidDependency`), or `facility_` reports a kernel other than
    ///        `kernel_` (`PolicyDependency_KernelMismatch`).
    ///      - `gasReserve_` is above `5_000_000`
    ///        (`YieldRepurchaseFacilityV2Task_GasReserveTooHigh`).
    ///      - `skipDelay_` is above one hour (`YieldRepurchaseFacilityV2Task_SkipDelayTooLong`).
    /// @param kernel_ The Olympus Kernel.
    /// @param facility_ The YieldRepurchaseFacilityV2 the task calls.
    /// @param gasReserve_ The initial gas reserve, in gas units.
    /// @param skipDelay_ The initial skip delay, in seconds.
    // The zero address is rejected by the ERC165 query, which the lint does not see through
    // forge-lint: disable-next-item(missing-zero-check)
    constructor(
        Kernel kernel_,
        address facility_,
        uint32 gasReserve_,
        uint32 skipDelay_
    ) Policy(kernel_) {
        if (
            !ERC165Checker.supportsInterface(
                facility_,
                type(IYieldRepurchaseFacilityV2Write).interfaceId
            )
        ) revert YieldRepurchaseFacilityV2Task_InvalidFacility(facility_);
        PolicyDependency.requireSameKernel(facility_, address(kernel_));

        facility = facility_;
        _setGasReserve(gasReserve_);
        _setSkipDelay(skipDelay_);
    }

    /// @inheritdoc Policy
    /// @dev Reverts if:
    ///      - The ROLES module is not installed in the Kernel (`Policy_ModuleDoesNotExist`).
    ///      - The ROLES module does not report major version 1 (`Policy_WrongModuleVersion`).
    function configureDependencies() external override returns (Keycode[] memory dependencies) {
        dependencies = new Keycode[](1);
        dependencies[0] = toKeycode("ROLES");

        ROLES = ROLESv1(getModuleAddress(dependencies[0]));

        // ROLES compatibility depends only on its major version
        // forge-lint: disable-next-line(unused-return)
        (uint8 rolesMajor, ) = ROLES.VERSION();
        if (rolesMajor != 1) revert Policy_WrongModuleVersion(abi.encode([1]));
    }

    /// @inheritdoc Policy
    /// @dev The task calls no permissioned function of a module.
    function requestPermissions()
        external
        pure
        override
        returns (Permissions[] memory permissions)
    {
        return new Permissions[](0);
    }

    /// @inheritdoc IVersioned
    function VERSION() external pure override returns (uint8 major, uint8 minor) {
        return (1, 0);
    }

    // ============ ROLE GATES ============ //

    /// @notice Reverts unless the caller holds the yrf_admin role or the admin role.
    modifier onlyYrfAdminOrAdminRole() {
        _requireAuthorized(!_hasRole(msg.sender, YRF_ADMIN_ROLE) && !_isAdmin(msg.sender));
        _;
    }

    /// @notice Reverts with `YieldRepurchaseFacilityV2Task_PolicyNotActive` unless the task is an
    ///         active policy of its kernel.
    modifier givenActive() {
        _requireActive();
        _;
    }

    // ============ PERIODIC TASK ============ //

    /// @inheritdoc IPeriodicTask
    /// @dev The facility is called with the gas that remains less `gasReserve`, and its revert data
    ///      is copied up to `MAX_RETURNDATA_LENGTH` bytes, so a facility that consumes all the gas
    ///      it is handed or that returns oversized data leaves the reserve to the rest of the beat.
    ///      When the gas that remains is not above the reserve, the facility is not called.
    ///
    ///      `IPeriodicTask` asks an implementation to avoid reverting, because a revert stops the
    ///      whole beat. A shortage of gas and a nested beat are the exception: the sender of the
    ///      beat can cause either, and a skip would let the sender choose the beats that leave the
    ///      facility out. The revert leaves the beat due, so it can be sent again with more gas or
    ///      from outside the call that holds the guard, by any sender. `skipDelay` limits the time
    ///      for which the two failures stop a caller that provides its schedule.
    ///
    ///      The outcomes:
    ///      - The facility succeeds: the call returns.
    ///      - A shortage of gas or a nested beat (`_holdsBeat`), and the beat is not late by
    ///        `skipDelay`: the call reverts, and the beat with it.
    ///      - The same two failures in a beat that is late by `skipDelay` or more, and any other
    ///        failure of the facility: the call emits `ExecutionSkipped` and returns.
    ///
    ///      The reads of the caller, the event, and the return on a failure are paid from the
    ///      reserve.
    ///
    ///      While the task is not an active policy of its kernel, the call returns without any
    ///      effect and without an event, whoever the caller is: the role of the caller is read past
    ///      that check.
    ///
    ///      Reverts if:
    ///      - The task is an active policy of its kernel and the caller does not hold the heart
    ///        role (`ROLES_RequireRole`).
    ///      - The facility fails for a shortage of gas or because the beat is nested, and the beat
    ///        is not late by `skipDelay` (`YieldRepurchaseFacilityV2Task_ExecutionFailed`; without
    ///        data when the gas left does not cover the error).
    function execute() external override {
        if (!_isActive()) return;
        _requireRole(msg.sender, HEART_ROLE);

        uint256 reserve = gasReserve;
        uint256 gasLimit;
        bytes memory reason;
        uint256 available = gasleft();
        if (available > reserve) {
            gasLimit = available - reserve;
            bool success;
            // A failure is not propagated here: the code below decides by its truncated revert data
            (success, reason) = SafeCall.safeCall(
                facility,
                gasLimit,
                0,
                YieldRepurchaseFacilityV2Constants.MAX_RETURNDATA_LENGTH,
                abi.encodeCall(IYieldRepurchaseFacilityV2Write.execute, ())
            );
            if (success) return;
        }

        if (_holdsBeat(reason) && !_isSkippable())
            revert YieldRepurchaseFacilityV2Task_ExecutionFailed(reason, gasLimit);

        emit ExecutionSkipped(reason, gasLimit);
    }

    /// @notice Returns whether the failure of the facility reverts a beat that is not late by the
    ///         skip delay: a shortage of gas, or a nested beat.
    /// @dev A shortage of gas: the facility reports a step that failed on less than its gas limit
    ///      with `IYieldRepurchaseFacilityV2_InsufficientStepGas`. A facility that runs out of gas
    ///      outside a step leaves no revert data, which is not told apart from a revert without
    ///      data. The empty data of a facility that was not called counts as a shortage as well.
    ///
    ///      A nested beat: the reentrancy guard of the facility is held, and the facility reverts
    ///      with `ReentrancyGuardReentrantCall`. The same error of another contract, such as a
    ///      vault with a guard of its own, stays inside the step of the facility that calls it.
    /// @param reason_ The revert data of the facility.
    function _holdsBeat(bytes memory reason_) private pure returns (bool) {
        if (reason_.length == 0) return true;

        // The conversion keeps the first four bytes, the selector of the error
        // forge-lint: disable-next-line(unsafe-typecast)
        bytes4 selector = bytes4(reason_);
        return
            selector ==
            IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_InsufficientStepGas.selector ||
            selector == ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector;
    }

    /// @notice Returns whether a failure for which `_holdsBeat` is true skips the facility instead
    ///         of reverting the beat: the skip delay is zero, or the running beat is late by the
    ///         skip delay or more.
    /// @dev The beat is due at `lastBeat() + frequency()` of the caller, read without a propagation
    ///      of its errors. An answer that is missing, malformed, or out of the range of `uint48`
    ///      makes the beat count as not late, and so does a read that runs out of gas: a sender
    ///      that leaves too little gas for the reads gets a revert and not a skip.
    function _isSkippable() private view returns (bool) {
        uint256 delay = skipDelay;
        if (delay == 0) return true;

        (bool lastBeatRead, uint256 lastBeat) = SafeCallDecoder.safeReadUint256(
            msg.sender,
            IHeartSchedule.lastBeat.selector
        );
        (bool frequencyRead, uint256 frequency) = SafeCallDecoder.safeReadUint256(
            msg.sender,
            IHeartSchedule.frequency.selector
        );
        if (
            !lastBeatRead ||
            !frequencyRead ||
            lastBeat > type(uint48).max ||
            frequency > type(uint48).max
        ) return false;

        // Two values of at most 48 bits and one of at most 32: the sum does not overflow. The
        // lateness of a beat is a comparison with the time of the block.
        // forge-lint: disable-next-line(block-timestamp)
        return block.timestamp >= lastBeat + frequency + delay;
    }

    // ============ SETTINGS ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2Task
    /// @dev Reverts if:
    ///      - The task is not an active policy of its kernel
    ///        (`YieldRepurchaseFacilityV2Task_PolicyNotActive`).
    ///      - The caller holds neither the yrf_admin role nor the admin role (`NotAuthorised`).
    ///      - `gasReserve_` is above `5_000_000`
    ///        (`YieldRepurchaseFacilityV2Task_GasReserveTooHigh`).
    function setGasReserve(
        uint32 gasReserve_
    ) external override givenActive onlyYrfAdminOrAdminRole {
        _setGasReserve(gasReserve_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Task
    /// @dev Reverts if:
    ///      - The task is not an active policy of its kernel
    ///        (`YieldRepurchaseFacilityV2Task_PolicyNotActive`).
    ///      - The caller holds neither the yrf_admin role nor the admin role (`NotAuthorised`).
    ///      - `skipDelay_` is above one hour (`YieldRepurchaseFacilityV2Task_SkipDelayTooLong`).
    function setSkipDelay(uint32 skipDelay_) external override givenActive onlyYrfAdminOrAdminRole {
        _setSkipDelay(skipDelay_);
    }

    /// @notice Sets the gas reserve.
    /// @dev Reverts if `gasReserve_` is above `5_000_000`.
    function _setGasReserve(uint32 gasReserve_) private {
        if (gasReserve_ > YieldRepurchaseFacilityV2Constants.MAX_TASK_GAS_RESERVE)
            revert YieldRepurchaseFacilityV2Task_GasReserveTooHigh();

        gasReserve = gasReserve_;
        emit GasReserveSet(gasReserve_);
    }

    /// @notice Sets the skip delay.
    /// @dev Reverts if `skipDelay_` is above one hour.
    function _setSkipDelay(uint32 skipDelay_) private {
        if (skipDelay_ > YieldRepurchaseFacilityV2Constants.MAX_TASK_SKIP_DELAY)
            revert YieldRepurchaseFacilityV2Task_SkipDelayTooLong();

        skipDelay = skipDelay_;
        emit SkipDelaySet(skipDelay_);
    }

    // ============ HELPERS ============ //

    /// @notice Returns whether the task is an active policy of its kernel.
    function _isActive() private view returns (bool) {
        return kernel.isPolicyActive(this);
    }

    /// @notice Reverts with `YieldRepurchaseFacilityV2Task_PolicyNotActive` unless the task is an
    ///         active policy of its kernel.
    /// @dev `execute` reads `_isActive` and returns instead of reverting.
    function _requireActive() private view {
        if (!_isActive()) revert YieldRepurchaseFacilityV2Task_PolicyNotActive(address(this));
    }

    // ============ ERC165 ============ //

    /// @inheritdoc IPeriodicTask
    function supportsInterface(bytes4 interfaceId_) external pure override returns (bool) {
        return
            interfaceId_ == type(IERC165).interfaceId ||
            interfaceId_ == type(IPeriodicTask).interfaceId ||
            interfaceId_ == type(IYieldRepurchaseFacilityV2Task).interfaceId ||
            interfaceId_ == type(IVersioned).interfaceId;
    }
}
