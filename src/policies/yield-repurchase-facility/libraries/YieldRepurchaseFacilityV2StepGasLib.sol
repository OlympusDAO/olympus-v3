// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Libraries
import {TransientSlot} from "@openzeppelin-5.7.0/utils/TransientSlot.sol";

/// @title YieldRepurchaseFacilityV2StepGasLib
/// @notice An internal library that marks a short step of the YieldRepurchaseFacilityV2: an
///         isolated step that is run with less gas than the step gas limit, so that a failure in
///         it can be due to the gas of the caller.
/// @dev The facility sets the mark around each step (`_callStep`). A step that fails is judged
///      there. A step can also absorb the failure of a call inside it, report it with an event,
///      and succeed; the facility cannot see such a failure, so the place that absorbs it calls
///      `requireFullStepGas` first. The places are the reserve wrap and the redeem of
///      `YieldRepurchaseFacilityV2BuybackPoolLib`, the close and the creation of a market of
///      `YieldRepurchaseFacilityV2BondMarketLib`, and the call of the Clearinghouse calculator
///      of `YieldRepurchaseFacilityV2YieldLib`.
///
///      The mark is held in transient storage. The linked libraries of the facility run through
///      `DELEGATECALL`, so they read the mark the facility has set. Outside a step the mark is
///      not set, and `requireFullStepGas` passes.
library YieldRepurchaseFacilityV2StepGasLib {
    using TransientSlot for bytes32;
    using TransientSlot for TransientSlot.BooleanSlot;

    /// @notice Thrown inside a short step when a call whose failure the step would absorb fails.
    /// @dev The facility discards the error together with the failed step and reverts with
    ///      `IYieldRepurchaseFacilityV2_InsufficientStepGas`.
    error YieldRepurchaseFacilityV2StepGasLib_ShortStep();

    /// @notice The transient storage slot of the mark (ERC-7201).
    // keccak256(abi.encode(uint256(keccak256(namespace)) - 1)) & ~bytes32(uint256(0xff)) with the
    // namespace "olympus.storage.YieldRepurchaseFacilityV2.shortStep".
    bytes32 private constant _SHORT_STEP_SLOT =
        0xd2983fd3d420a9b88434cd77ba4a72a75443d9ed474b1a4bf6b95e8a82410200;

    /// @notice Returns whether the running step is marked as short; false outside a step.
    function isShortStep() internal view returns (bool) {
        return _SHORT_STEP_SLOT.asBoolean().tload();
    }

    /// @notice Sets or clears the mark of the running step.
    function setShortStep(bool shortStep_) internal {
        _SHORT_STEP_SLOT.asBoolean().tstore(shortStep_);
    }

    /// @notice Reverts in a short step, and passes in a step that was handed the whole step gas
    ///         limit and outside a step.
    /// @dev Called after a call has failed and before the failure is reported with an event.
    // Reached from the loops over the vaults, where a short step must fail as a whole
    // forge-lint: disable-next-item(require-revert-in-loop)
    function requireFullStepGas() internal view {
        if (isShortStep()) revert YieldRepurchaseFacilityV2StepGasLib_ShortStep();
    }
}
