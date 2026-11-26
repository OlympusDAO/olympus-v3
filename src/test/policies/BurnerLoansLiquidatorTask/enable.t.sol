// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansLens} from "src/policies/interfaces/burnerloans/IBurnerLoansLens.sol";
import {IERC165} from "@openzeppelin-5.7.0/interfaces/IERC165.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansCoreBound} from "src/policies/interfaces/burnerloans/IBurnerLoansCoreBound.sol";
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";

// Libraries
import {PolicyDependency} from "src/libraries/PolicyDependency.sol";

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {Actions} from "src/Kernel.sol";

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

    function test_givenLiquidateReady_whenAdminEnables() public {
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        assertTrue(_task.isEnabled(), "Ready Liquidate permits enable");
    }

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
