// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansLens} from "src/policies/interfaces/burnerloans/IBurnerLoansLens.sol";
import {IERC165} from "@openzeppelin-5.7.0/interfaces/IERC165.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansCoreBound} from "src/policies/interfaces/burnerloans/IBurnerLoansCoreBound.sol";
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";
import {IEnablerV2} from "src/bases/interfaces/IEnablerV2.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";

// Libraries
import {PolicyDependency} from "src/libraries/PolicyDependency.sol";
import {ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {Actions} from "src/Kernel.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";
import {BurnerLoansLiquidatorTask} from "src/policies/burnerloans/BurnerLoansLiquidatorTask.sol";

contract BurnerLoansLiquidatorTaskEnableTest is BurnerLoansLiquidatorTaskTest {
    error CoreLifecycleReadFailed();

    // Scenarios: BLLIQTASK-ENABLE-D08.
    function test_givenKernelDrift_whenEnabled_reverts(address otherKernel_) public {
        vm.assume(otherKernel_ != address(_kernel));
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        vm.mockCall(
            address(_liquidation),
            abi.encodeCall(_liquidation.kernel, ()),
            abi.encode(otherKernel_)
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_KernelMismatch.selector,
                address(_liquidation),
                address(_kernel),
                otherKernel_
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertFalse(_task.isEnabled(), "Kernel mismatch preserves disabled state");
        vm.clearMockedCalls();
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertTrue(_task.isEnabled(), "Restoring Kernel identity permits retry");
    }

    // Scenarios: BLLIQTASK-ENABLE-D09.
    function test_givenLensCoreDrift_whenEnabled_reverts(address otherCore_) public {
        vm.assume(otherCore_ != address(_core));
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        vm.mockCall(
            address(_lens),
            abi.encodeCall(IBurnerLoansCoreBound.core, ()),
            abi.encode(otherCore_)
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidLens.selector,
                address(_lens)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertFalse(_task.isEnabled(), "Lens mismatch preserves disabled state");
        vm.clearMockedCalls();
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertTrue(_task.isEnabled(), "Restoring Lens binding permits retry");
    }

    // Scenarios: BLLIQTASK-ENABLE-D02, BLLIQTASK-ENABLE-D05, BLLIQTASK-ENABLE-D06.
    function test_givenLiquidateInactiveOrDisabled_whenEnabled_reverts(
        bool active_,
        bool enabled_
    ) public {
        vm.assume(!active_ || !enabled_);
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        if (!enabled_) {
            vm.prank(_liquidatorAdmin);
            _liquidation.disable("");
        }
        if (!active_)
            _executeLiquidatorKernelAction(Actions.DeactivatePolicy, address(_liquidation));
        vm.expectRevert(
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_NotActive.selector,
                address(_liquidation)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertFalse(_task.isEnabled(), "Unavailable Liquidate preserves disabled state");
        if (!active_) _executeLiquidatorKernelAction(Actions.ActivatePolicy, address(_liquidation));
        if (!enabled_) {
            vm.prank(_liquidatorAdmin);
            _liquidation.enable("");
        }
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertTrue(_task.isEnabled(), "Restoring Liquidate permits retry");
    }

    // Scenarios: BLLIQTASK-ENABLE-A01.
    function test_givenLiquidateReady_whenAdminEnables(address caller_) public givenTaskDisabled {
        vm.assume(caller_ != address(0));
        if (!_roles.hasRole(caller_, ADMIN_ROLE)) _grantLiquidatorRole(ADMIN_ROLE, caller_);
        bytes32 registry = _registryState();
        vm.warp(vm.getBlockTimestamp() + 1);
        uint48 timestamp = uint48(vm.getBlockTimestamp());
        vm.expectEmit(false, false, false, false, address(_task));
        emit IEnabler.Enabled();
        vm.expectEmit(true, true, false, true, address(_task));
        emit IEnablerV2.Transition(caller_, true, "", timestamp);
        vm.recordLogs();
        vm.prank(caller_);
        _task.enable("");
        assertTrue(_task.isEnabled(), "Ready Liquidate permits enable");
        assertEq(_task.lastTransitionAt(), timestamp, "Enable records the current timestamp");
        assertEq(_registryState(), registry, "Enable preserves registry and cursors");
        assertEq(vm.getRecordedLogs().length, 2, "Only enable transition events are emitted");
    }

    // Scenarios: BLLIQTASK-ENABLE-P11.
    function test_givenCoreLifecycleUnreadable_whenEnabled_succeeds() public {
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        bytes memory kernelRead = abi.encodeCall(_core.kernel, ());
        bytes memory enabledRead = abi.encodeCall(_core.isEnabled, ());
        vm.mockCallRevert(
            address(_core),
            kernelRead,
            abi.encodeWithSelector(CoreLifecycleReadFailed.selector)
        );
        vm.mockCallRevert(
            address(_core),
            enabledRead,
            abi.encodeWithSelector(CoreLifecycleReadFailed.selector)
        );
        vm.expectCall(address(_core), kernelRead, uint64(0));
        vm.expectCall(address(_core), enabledRead, uint64(0));
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertTrue(_task.isEnabled(), "Activation checks Core compatibility without its lifecycle");
    }

    // Scenarios: BLLIQTASK-ENABLE-A02, BLLIQTASK-ENABLE-I03.
    function test_givenDisabled_whenUnauthorizedCallerEnables_reverts(
        address caller_
    ) public givenTaskDisabled {
        vm.assume(!_roles.hasRole(caller_, ADMIN_ROLE));
        bytes memory failure = abi.encodeWithSelector(
            ROLESv1.ROLES_RequireRole.selector,
            ADMIN_ROLE
        );
        _expectEnableRevert(caller_, "", failure);
        _expectEnableRevert(caller_, hex"01", failure);
    }

    // Scenarios: BLLIQTASK-ENABLE-I01.
    function test_givenDisabled_whenAdminProvidesData_reverts(
        bytes calldata data_
    ) public givenTaskDisabled {
        vm.assume(data_.length > 0 && data_.length <= 256);
        _expectEnableRevert(_liquidatorAdmin, data_, _invalidEnablerData());
    }

    // Scenarios: BLLIQTASK-ENABLE-I01.
    function test_whenInvalidEnableDataBoundariesSeeded_reverts() public givenTaskDisabled {
        _expectEnableRevert(_liquidatorAdmin, hex"00", _invalidEnablerData());
        _expectEnableRevert(_liquidatorAdmin, hex"01", _invalidEnablerData());
        _expectEnableRevert(_liquidatorAdmin, abi.encode(uint256(0)), _invalidEnablerData());
        _expectEnableRevert(_liquidatorAdmin, new bytes(256), _invalidEnablerData());
    }

    // Scenarios: BLLIQTASK-ENABLE-I02, BLLIQTASK-ENABLE-L01.
    function test_givenAlreadyEnabled_whenAnyCallerEnables_reverts(
        address caller_,
        bool active_,
        bytes calldata data_
    ) public {
        _setPolicyActive(address(_task), active_);
        _expectEnableRevert(caller_, "", abi.encodeWithSelector(IEnabler.NotDisabled.selector));
        _expectEnableRevert(caller_, data_, abi.encodeWithSelector(IEnabler.NotDisabled.selector));
    }

    // Scenarios: BLLIQTASK-ENABLE-L02.
    function test_givenInactiveAndDisabled_whenAdminEnables_reverts() public givenTaskDisabled {
        _setPolicyActive(address(_task), false);
        _expectEnableRevert(
            _liquidatorAdmin,
            "",
            abi.encodeWithSelector(
                IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
                address(_task)
            )
        );
    }

    // Scenarios: BLLIQTASK-ENABLE-I04.
    function test_givenInactiveAndDisabled_whenAdminSuppliesData_thenDataErrorWins()
        public
        givenTaskDisabled
    {
        _setPolicyActive(address(_task), false);
        _expectEnableRevert(_liquidatorAdmin, hex"01", _invalidEnablerData());
    }

    // Scenarios: BLLIQTASK-ENABLE-L03.
    function test_givenNeverActivated_whenAnyCallerEnables_reverts(address caller_) public {
        BurnerLoansLiquidatorTask fresh = new BurnerLoansLiquidatorTask(
            _kernel,
            _liquidation,
            _lens,
            1,
            1,
            _EXECUTION_GAS_LIMIT
        );
        // Reading uninitialized ROLES fails with empty data before a role result can be decoded.
        vm.recordLogs();
        vm.expectRevert(bytes(""));
        vm.prank(caller_);
        fresh.enable("");
        assertFalse(fresh.isEnabled(), "Unconfigured task stays disabled");
        assertEq(fresh.lastTransitionAt(), 0, "Unconfigured task keeps empty transition history");
        assertEq(vm.getRecordedLogs().length, 0, "Rejected enable emits no logs");
    }

    // Scenarios: BLLIQTASK-ENABLE-D15.
    function test_givenUnreadableLiquidateKernel_whenAdminEnables_reverts(
        uint8 failure_
    ) public givenTaskDisabled {
        failure_ = uint8(bound(failure_, 0, 2));
        bytes memory read = abi.encodeCall(_liquidation.kernel, ());
        if (failure_ == 0)
            vm.mockCallRevert(
                address(_liquidation),
                read,
                abi.encodeWithSelector(UnexpectedOperationalRead.selector)
            );
        else
            vm.mockCall(
                address(_liquidation),
                read,
                failure_ == 1 ? bytes(hex"01") : abi.encode(uint256(1) << 160)
            );
        _expectEnableRevert(
            _liquidatorAdmin,
            "",
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_InvalidDependency.selector,
                address(_liquidation)
            )
        );
    }

    // Scenarios: BLLIQTASK-ENABLE-T01, BLLIQTASK-ENABLE-T02, BLLIQTASK-ENABLE-T03.
    function test_givenDependencyReadReverts_whenAdminEnables_thenExactErrorPropagates()
        public
        givenTaskDisabled
    {
        // Each run fails a dedicated read, without relying on the fuzzer to select every dependency.
        // forge-lint: disable-start(calls-loop)
        for (uint8 read; read < 3; ++read) {
            (address target, bytes memory input) = _activationRead(read);
            bytes memory failure = abi.encodeWithSelector(UnexpectedOperationalRead.selector);
            vm.mockCallRevert(target, input, failure);
            _expectEnableRevert(_liquidatorAdmin, "", failure);
            vm.clearMockedCalls();
        }
        // forge-lint: disable-end(calls-loop)
    }

    // Scenarios: BLLIQTASK-ENABLE-T04.
    function test_givenInactiveLiquidate_whenAdminEnables_thenEnabledGetterIsSkipped()
        public
        givenTaskDisabled
    {
        _setPolicyActive(address(_liquidation), false);
        (address target, bytes memory input) = _activationRead(2);
        vm.mockCallRevert(
            target,
            input,
            abi.encodeWithSelector(UnexpectedOperationalRead.selector)
        );
        vm.expectCall(target, input, uint64(0));
        _expectEnableRevert(
            _liquidatorAdmin,
            "",
            abi.encodeWithSelector(PolicyDependency.PolicyDependency_NotActive.selector, target)
        );
    }

    // Scenarios: BLLIQTASK-ENABLE-T05.
    function test_givenMalformedDependencyResponse_whenAdminEnables_reverts()
        public
        givenTaskDisabled
    {
        // A short return or noncanonical ABI word reverts without custom error data.
        // forge-lint: disable-start(calls-loop)
        for (uint8 read; read < 3; ++read) {
            _mockMalformedActivationRead(read, true);
            _expectEnableRevert(_liquidatorAdmin, "", bytes(""));
            _mockMalformedActivationRead(read, false);
            _expectEnableRevert(_liquidatorAdmin, "", bytes(""));
            vm.clearMockedCalls();
        }
        // forge-lint: disable-end(calls-loop)
    }

    // Scenarios: BLLIQTASK-ENABLE-D16.
    function test_givenLiquidateInactiveDisabledAndForeignKernel_whenAdminEnables_thenMismatchWins(
        address foreignKernel_
    ) public givenTaskDisabled {
        vm.assume(foreignKernel_ != address(_kernel));
        _setPolicyActive(address(_liquidation), false);
        _liquidation.disable("");
        vm.mockCall(
            address(_liquidation),
            abi.encodeCall(_liquidation.kernel, ()),
            abi.encode(foreignKernel_)
        );
        _expectEnableRevert(
            _liquidatorAdmin,
            "",
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_KernelMismatch.selector,
                address(_liquidation),
                address(_kernel),
                foreignKernel_
            )
        );
    }

    function _expectEnableRevert(
        address caller_,
        bytes memory data_,
        bytes memory failure_
    ) internal {
        bytes32 original = _activationState();
        vm.recordLogs();
        vm.expectRevert(failure_);
        vm.prank(caller_);
        _task.enable(data_);
        assertEq(_activationState(), original, "Rejected enable preserves task state");
        assertEq(vm.getRecordedLogs().length, 0, "Rejected enable emits no logs");
    }

    function _invalidEnablerData() internal pure returns (bytes memory) {
        return abi.encodeWithSelector(IBurnerLoansErrors.BurnerLoans_InvalidEnablerData.selector);
    }

    // Scenarios: BLLIQTASK-ENABLE-D12.
    function test_givenMissingCoreInterface_whenActivated_reverts() public {
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        uint48 transition = _task.lastTransitionAt();
        bytes memory probe = abi.encodeCall(
            IERC165.supportsInterface,
            (type(IBurnerLoansCore).interfaceId)
        );
        vm.mockCall(address(_core), probe, abi.encode(false));
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidatorTask_InvalidCore.selector,
                address(_core)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertFalse(_task.isEnabled(), "Incompatible Core leaves consumer paused");
        assertEq(_task.lastTransitionAt(), transition, "Rejection preserves transition time");
        vm.clearMockedCalls();
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertTrue(_task.isEnabled(), "Restored interface permits retry");
    }

    // Scenarios: BLLIQTASK-ENABLE-D13.
    function test_givenRevertingCoreInterface_whenActivated_reverts() public {
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        uint48 transition = _task.lastTransitionAt();
        bytes memory probe = abi.encodeCall(
            IERC165.supportsInterface,
            (type(IBurnerLoansCore).interfaceId)
        );
        vm.mockCallRevert(address(_core), probe, hex"deadbeef");
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidatorTask_InvalidCore.selector,
                address(_core)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertFalse(_task.isEnabled(), "Incompatible Core leaves consumer paused");
        assertEq(_task.lastTransitionAt(), transition, "Rejection preserves transition time");
        vm.clearMockedCalls();
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertTrue(_task.isEnabled(), "Restored interface permits retry");
    }

    // Scenarios: BLLIQTASK-ENABLE-D14.
    function test_givenMalformedCoreInterface_whenActivated_reverts() public {
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        uint48 transition = _task.lastTransitionAt();
        bytes memory probe = abi.encodeCall(
            IERC165.supportsInterface,
            (type(IBurnerLoansCore).interfaceId)
        );
        vm.mockCall(address(_core), probe, hex"01");
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidatorTask_InvalidCore.selector,
                address(_core)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertFalse(_task.isEnabled(), "Incompatible Core leaves consumer paused");
        assertEq(_task.lastTransitionAt(), transition, "Rejection preserves transition time");
        vm.clearMockedCalls();
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertTrue(_task.isEnabled(), "Restored interface permits retry");
    }

    // Scenarios: BLLIQTASK-ENABLE-P10.
    function test_givenCoreLifecycle_whenActivated(bool active_, bool enabled_) public {
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        _setCoreLifecycle(active_, enabled_);
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertTrue(
            _task.isEnabled(),
            "Core lifecycle does not gate compatible consumer activation"
        );
    }

    // Scenarios: BLLIQTASK-ENABLE-P10.
    function test_whenCoreLifecycleStatesSeeded_thenActivated() public {
        uint256 snapshot = vm.snapshotState();
        test_givenCoreLifecycle_whenActivated(false, false);
        assertTrue(vm.revertToState(snapshot), "Restore disabled inactive Core");
        test_givenCoreLifecycle_whenActivated(false, true);
        assertTrue(vm.revertToState(snapshot), "Restore enabled inactive Core");
        test_givenCoreLifecycle_whenActivated(true, false);
        assertTrue(vm.revertToState(snapshot), "Restore disabled active Core");
        test_givenCoreLifecycle_whenActivated(true, true);
        assertTrue(vm.revertToStateAndDelete(snapshot), "Restore enabled active Core");
    }

    // Scenarios: BLLIQTASK-ENABLE-D17.
    function test_givenLensInterfaceUnavailable_whenActivated_reverts() public {
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        _mockCount(3);
        _setBothBorrowerCursors(address(_asset), 1);
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        uint48 transition = _task.lastTransitionAt();
        vm.mockCall(
            address(_lens),
            abi.encodeCall(IERC165.supportsInterface, (type(IBurnerLoansLens).interfaceId)),
            abi.encode(false)
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidLens.selector,
                address(_lens)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertFalse(_task.isEnabled(), "Unsupported Lens preserves disabled state");
        assertEq(
            _task.lastTransitionAt(),
            transition,
            "Failed activation preserves transition time"
        );
        assertEq(
            _task.expiredAssetCursor(address(_asset)),
            1,
            "Failed activation preserves expiry progress"
        );
        assertEq(
            _task.unhealthyAssetCursor(address(_asset)),
            1,
            "Failed activation preserves unhealthy progress"
        );
        vm.clearMockedCalls();
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertTrue(_task.isEnabled(), "Restoring Lens capability permits activation retry");
    }
}
