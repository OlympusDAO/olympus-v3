// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansLens} from "src/policies/interfaces/burnerloans/IBurnerLoansLens.sol";
import {IERC165} from "@openzeppelin-5.7.0/interfaces/IERC165.sol";
import {IGracePeriod} from "src/bases/interfaces/IGracePeriod.sol";
import {IReEnabler} from "src/bases/interfaces/IReEnabler.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansCoreBound} from "src/policies/interfaces/burnerloans/IBurnerLoansCoreBound.sol";
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";
import {IPolicyAdmin} from "src/policies/interfaces/utils/IPolicyAdmin.sol";

// Libraries
import {PolicyDependency} from "src/libraries/PolicyDependency.sol";
import {ADMIN_ROLE, BURNER_LOANS_ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {Actions} from "src/Kernel.sol";
import {BurnerLoansLiquidatorTask} from "src/policies/burnerloans/BurnerLoansLiquidatorTask.sol";

contract BurnerLoansLiquidatorTaskReEnableTest is BurnerLoansLiquidatorTaskTest {
    error CoreLifecycleReadFailed();

    uint48 internal constant _DISABLED_AT = 1_000;

    function setUp() public override {
        super.setUp();
        _grantLiquidatorRole(BURNER_LOANS_ADMIN_ROLE, _BOB);
    }

    function test_givenNeverEnabled_reverts() public {
        BurnerLoansLiquidatorTask fresh = new BurnerLoansLiquidatorTask(
            _kernel,
            _liquidation,
            _lens,
            10,
            5,
            _EXECUTION_GAS_LIMIT
        );

        vm.expectRevert(IReEnabler.NeverEnabled.selector);
        vm.prank(_liquidatorAdmin);
        fresh.reEnable();
    }

    function test_givenAlreadyEnabled_reverts() public {
        vm.expectRevert(IEnabler.NotDisabled.selector);
        vm.prank(_BOB);
        _task.reEnable();
    }

    function test_givenUnauthorizedCaller_reverts(address caller_) public {
        vm.assume(
            !_roles.hasRole(caller_, ADMIN_ROLE) &&
                !_roles.hasRole(caller_, BURNER_LOANS_ADMIN_ROLE)
        );
        vm.prank(_liquidatorAdmin);
        _task.disable("");

        vm.expectRevert(IPolicyAdmin.NotAuthorised.selector);
        vm.prank(caller_);
        _task.reEnable();
    }

    function test_givenGracePeriodElapsed_reverts(uint48 elapsedAfterDeadline_) public {
        uint256 elapsedAfterDeadline = bound(
            elapsedAfterDeadline_,
            1,
            type(uint48).max - (_DISABLED_AT + _GRACE_PERIOD)
        );
        vm.warp(_DISABLED_AT);
        vm.prank(_liquidatorAdmin);
        _task.disable("");

        // deadline = disabled timestamp + the 7-day default grace period.
        uint48 deadline = _DISABLED_AT + _GRACE_PERIOD;
        vm.warp(uint256(deadline) + elapsedAfterDeadline);

        vm.expectRevert(
            abi.encodeWithSelector(IGracePeriod.GracePeriod_Expired.selector, deadline)
        );
        vm.prank(_BOB);
        _task.reEnable();
    }

    function test_givenBurnerLoansAdminWithinGracePeriod_reEnables(uint32 elapsed_) public {
        uint256 elapsed = bound(elapsed_, 0, _GRACE_PERIOD);
        vm.warp(_DISABLED_AT);
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        vm.warp(uint256(_DISABLED_AT) + elapsed);

        vm.prank(_BOB);
        _task.reEnable();

        assertTrue(_task.isEnabled(), "Liquidator should be enabled");
        assertEq(uint256(_task.lastTransitionAt()), block.timestamp, "last transition");
        assertTrue(_task.isAssetManaged(address(_asset)), "managed assets should be preserved");
    }

    function test_givenAdminAtGracePeriodDeadline_reEnables() public {
        vm.warp(_DISABLED_AT);
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        vm.warp(uint256(_DISABLED_AT) + _GRACE_PERIOD);

        vm.prank(_liquidatorAdmin);
        _task.reEnable();

        assertTrue(_task.isEnabled(), "Liquidator should be enabled at the deadline");
    }

    // Scenarios: BLLIQTASK-REENABLE-D08.
    function test_givenKernelDrift_whenReEnabled_reverts(address otherKernel_) public {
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
        _task.reEnable();
        assertFalse(_task.isEnabled(), "Kernel mismatch preserves disabled state");
        vm.clearMockedCalls();
        vm.prank(_liquidatorAdmin);
        _task.reEnable();
        assertTrue(_task.isEnabled(), "Restoring Kernel identity permits retry");
    }

    // Scenarios: BLLIQTASK-REENABLE-D09.
    function test_givenLensCoreDrift_whenReEnabled_reverts(address otherCore_) public {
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
        _task.reEnable();
        assertFalse(_task.isEnabled(), "Lens mismatch preserves disabled state");
        vm.clearMockedCalls();
        vm.prank(_liquidatorAdmin);
        _task.reEnable();
        assertTrue(_task.isEnabled(), "Restoring Lens binding permits retry");
    }

    // Scenarios: BLLIQTASK-REENABLE-D02, BLLIQTASK-REENABLE-D05, BLLIQTASK-REENABLE-D06.
    function test_givenLiquidateInactiveOrDisabled_whenReEnabled_reverts(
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
        _task.reEnable();
        assertFalse(_task.isEnabled(), "Unavailable Liquidate preserves disabled state");
        if (!active_) _executeLiquidatorKernelAction(Actions.ActivatePolicy, address(_liquidation));
        if (!enabled_) {
            vm.prank(_liquidatorAdmin);
            _liquidation.enable("");
        }
        vm.prank(_liquidatorAdmin);
        _task.reEnable();
        assertTrue(_task.isEnabled(), "Restoring Liquidate permits retry");
    }

    function test_givenCoreLifecycleUnreadable_whenReEnabled_succeeds() public {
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
        _task.reEnable();
        assertTrue(_task.isEnabled(), "Activation checks Core compatibility without its lifecycle");
    }

    // Scenarios: BLLIQTASK-REENABLE-D12.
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
        _task.reEnable();
        assertFalse(_task.isEnabled(), "Incompatible Core leaves consumer paused");
        assertEq(_task.lastTransitionAt(), transition, "Rejection preserves transition time");
        vm.clearMockedCalls();
        vm.prank(_liquidatorAdmin);
        _task.reEnable();
        assertTrue(_task.isEnabled(), "Restored interface permits retry");
    }

    // Scenarios: BLLIQTASK-REENABLE-D13.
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
        _task.reEnable();
        assertFalse(_task.isEnabled(), "Incompatible Core leaves consumer paused");
        assertEq(_task.lastTransitionAt(), transition, "Rejection preserves transition time");
        vm.clearMockedCalls();
        vm.prank(_liquidatorAdmin);
        _task.reEnable();
        assertTrue(_task.isEnabled(), "Restored interface permits retry");
    }

    // Scenarios: BLLIQTASK-REENABLE-D14.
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
        _task.reEnable();
        assertFalse(_task.isEnabled(), "Incompatible Core leaves consumer paused");
        assertEq(_task.lastTransitionAt(), transition, "Rejection preserves transition time");
        vm.clearMockedCalls();
        vm.prank(_liquidatorAdmin);
        _task.reEnable();
        assertTrue(_task.isEnabled(), "Restored interface permits retry");
    }

    // Scenarios: BLLIQTASK-REENABLE-P10.
    function test_givenCoreLifecycle_whenActivated(bool active_, bool enabled_) public {
        vm.prank(_liquidatorAdmin);
        _task.disable("");
        _setCoreLifecycle(active_, enabled_);
        vm.prank(_liquidatorAdmin);
        _task.reEnable();
        assertTrue(
            _task.isEnabled(),
            "Core lifecycle does not gate compatible consumer activation"
        );
    }

    // Scenarios: BLLIQTASK-REENABLE-P10.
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

    // Scenarios: BLLIQTASK-REENABLE-D17.
    function test_givenLensInterfaceUnavailable_whenReEnabled_reverts(
        address caller_,
        uint8 roleClass_
    ) public {
        uint8 roleClass = uint8(bound(roleClass_, 0, 2));
        _grantTaskAdmin(caller_, roleClass);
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
        vm.prank(caller_);
        _task.reEnable();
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
        vm.prank(caller_);
        _task.reEnable();
        assertTrue(_task.isEnabled(), "Restoring Lens capability permits activation retry");
        assertEq(
            _task.expiredAssetCursor(address(_asset)),
            1,
            "Successful recovery preserves expiry progress"
        );
        assertEq(
            _task.unhealthyAssetCursor(address(_asset)),
            1,
            "Successful recovery preserves unhealthy progress"
        );
    }

    // Scenarios: BLLIQTASK-REENABLE-D17.
    function test_givenLensInterfaceUnavailable_whenPermittedCallerClassesSeeded_reverts() public {
        uint256 checkpoint = vm.snapshotState();
        for (uint8 roleClass; roleClass < 3; ++roleClass) {
            assertTrue(vm.revertToState(checkpoint), "Restore Lens recovery caller fixture");
            test_givenLensInterfaceUnavailable_whenReEnabled_reverts(_DAVE, roleClass);
        }
        assertTrue(vm.revertToStateAndDelete(checkpoint), "Restore Lens recovery caller seeds");
    }
}
