// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansLens} from "src/policies/interfaces/burnerloans/IBurnerLoansLens.sol";
import {IERC165} from "@openzeppelin-5.7.0/interfaces/IERC165.sol";
import {IGracePeriod} from "src/bases/interfaces/IGracePeriod.sol";
import {IReEnabler} from "src/bases/interfaces/IReEnabler.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {IEnablerV2} from "src/bases/interfaces/IEnablerV2.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansCoreBound} from "src/policies/interfaces/burnerloans/IBurnerLoansCoreBound.sol";
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";
import {IPolicyAdmin} from "src/policies/interfaces/utils/IPolicyAdmin.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {PolicyDependency} from "src/libraries/PolicyDependency.sol";
import {ADMIN_ROLE, BURNER_LOANS_ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {Actions} from "src/Kernel.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";
import {BurnerLoansLiquidatorTask} from "src/policies/burnerloans/BurnerLoansLiquidatorTask.sol";

contract BurnerLoansLiquidatorTaskReEnableTest is BurnerLoansLiquidatorTaskTest {
    error CoreLifecycleReadFailed();

    uint48 internal constant _DISABLED_AT = 1_000;

    function setUp() public override {
        super.setUp();
        _grantLiquidatorRole(BURNER_LOANS_ADMIN_ROLE, _BOB);
    }

    // Scenarios: BLLIQTASK-REENABLE-L02, BLLIQTASK-REENABLE-L04.
    function test_givenNeverEnabled_reverts(address caller_, bool active_) public {
        BurnerLoansLiquidatorTask fresh = new BurnerLoansLiquidatorTask(
            _kernel,
            _liquidation,
            _lens,
            10,
            5,
            _EXECUTION_GAS_LIMIT
        );

        _setPolicyActive(address(fresh), active_);
        _breakOperationalReads();
        vm.recordLogs();
        vm.expectRevert(IReEnabler.NeverEnabled.selector);
        vm.prank(caller_);
        fresh.reEnable();
        assertFalse(fresh.isEnabled(), "Never enabled task stays disabled");
        assertEq(fresh.lastTransitionAt(), 0, "Transition history stays empty");
        assertEq(fresh.getAssets().length, 0, "Registry stays empty");
        assertEq(vm.getRecordedLogs().length, 0, "No transition events");
    }

    // Scenarios: BLLIQTASK-REENABLE-L01.
    function test_givenAlreadyEnabled_reverts(
        address caller_,
        bool active_,
        bool zeroHistory_
    ) public {
        if (zeroHistory_) {
            _setTaskEnabled(false);
            vm.warp(0);
            _setTaskEnabled(true);
            assertEq(_task.lastTransitionAt(), 0, "Enabled at timestamp zero");
        }
        _setPolicyActive(address(_task), active_);
        _breakOperationalReads();
        _expectReEnableRevert(caller_, abi.encodeWithSelector(IEnabler.NotDisabled.selector));
    }

    // Scenarios: BLLIQTASK-REENABLE-A01, BLLIQTASK-REENABLE-A02.
    function test_givenUnauthorizedCaller_reverts(address caller_, bool expired_) public {
        vm.assume(
            !_roles.hasRole(caller_, ADMIN_ROLE) &&
                !_roles.hasRole(caller_, BURNER_LOANS_ADMIN_ROLE)
        );
        _disableAt(_DISABLED_AT, _GRACE_PERIOD);
        if (expired_) {
            vm.warp(uint256(_DISABLED_AT) + _GRACE_PERIOD + 1);
            _setPolicyActive(address(_liquidation), false);
        }
        _expectReEnableRevert(caller_, abi.encodeWithSelector(IPolicyAdmin.NotAuthorised.selector));
    }

    // Scenarios: BLLIQTASK-REENABLE-P03.
    function test_givenGracePeriodElapsed_reverts(
        address caller_,
        uint8 roleClass_,
        uint48 disabledAt_,
        uint32 grace_,
        uint48 now_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        uint32 grace = uint32(bound(grace_, 1, type(uint32).max));
        uint48 disabledAt = uint48(bound(disabledAt_, 1, type(uint48).max - grace - 1));
        uint48 deadline = disabledAt + grace;
        _disableAt(disabledAt, grace);
        _expectExpired(caller_, deadline, uint48(bound(now_, deadline + 1, type(uint48).max)));
    }

    // Scenarios: BLLIQTASK-REENABLE-P01, BLLIQTASK-REENABLE-P02.
    function test_givenDisabled_whenPermittedCallerReEnablesWithinGrace(
        address caller_,
        uint8 roleClass_,
        uint48 disabledAt_,
        uint32 grace_,
        uint48 now_,
        bool atDeadline_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        uint32 grace = uint32(bound(grace_, 1, type(uint32).max));
        uint48 disabledAt = uint48(bound(disabledAt_, 1, type(uint48).max - grace));
        uint48 deadline = disabledAt + grace;
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        _disableAt(disabledAt, grace);
        uint48 timestamp = atDeadline_ ? deadline : uint48(bound(now_, disabledAt, deadline - 1));
        _assertReEnable(caller_, timestamp);
    }

    // Scenarios: BLLIQTASK-REENABLE-P01, BLLIQTASK-REENABLE-P02, BLLIQTASK-REENABLE-P03, BLLIQTASK-REENABLE-N01.
    function test_whenGraceBoundariesAndPermittedRolesSeeded() public {
        // Each role family exercises the inclusive deadline and the adjacent timestamps.
        // forge-lint: disable-start(calls-loop)
        for (uint8 roleClass; roleClass < 3; ++roleClass) {
            address caller = makeAddr(string(abi.encode("grace admin", roleClass)));
            _grantTaskAdmin(caller, roleClass);
            uint48 last = type(uint48).max;
            uint32 grace = type(uint32).max;
            _disableAt(last - grace, grace);
            _assertReEnable(caller, last - grace);
            _disableAt(last - grace, grace);
            _assertReEnable(caller, last - 1);
            _disableAt(last - 1, 1);
            _assertReEnable(caller, last);
            _disableAt(last - 2, 1);
            _expectExpired(caller, last - 1, last);
            _disableAt(1, 1);
            _expectExpired(caller, 2, 3);
            _disableAt(last, 1);
            _expectDeadlineOverflow(caller);
            _disableAt(last, grace);
            _expectDeadlineOverflow(caller);
        }
        // forge-lint: disable-end(calls-loop)
    }

    // Scenarios: BLLIQTASK-REENABLE-N01, BLLIQTASK-REENABLE-N02.
    function test_givenOverflowingGraceDeadline_whenReEnabled_reverts(
        address caller_,
        uint8 roleClass_,
        uint48 disabledAt_,
        uint32 grace_,
        bool inactive_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        uint32 grace = uint32(bound(grace_, 1, type(uint32).max));
        uint48 disabledAt = uint48(
            bound(disabledAt_, type(uint48).max - grace + 1, type(uint48).max)
        );
        _disableAt(disabledAt, grace);
        if (inactive_) {
            _setPolicyActive(address(_task), false);
            _setPolicyActive(address(_liquidation), false);
        }
        _expectDeadlineOverflow(caller_);
    }

    // Scenarios: BLLIQTASK-REENABLE-L03, BLLIQTASK-REENABLE-L05.
    function test_givenInactiveTask_whenReEnabled_reverts(
        address caller_,
        uint8 roleClass_,
        uint48 disabledAt_,
        uint32 grace_,
        bool expired_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        uint32 grace = uint32(bound(grace_, 1, type(uint32).max));
        uint48 disabledAt = uint48(bound(disabledAt_, 1, type(uint48).max - grace - 1));
        _disableAt(disabledAt, grace);
        _setPolicyActive(address(_task), false);
        if (expired_) {
            _setPolicyActive(address(_liquidation), false);
            _expectExpired(caller_, disabledAt + grace, disabledAt + grace + 1);
        } else {
            _expectReEnableRevert(
                caller_,
                abi.encodeWithSelector(
                    IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
                    address(_task)
                )
            );
        }
    }

    // Scenarios: BLLIQTASK-REENABLE-P11.
    function test_givenExpiredGrace_whenAdminEnables_succeeds() public {
        _disableAt(_DISABLED_AT, _GRACE_PERIOD);
        uint48 timestamp = _DISABLED_AT + _GRACE_PERIOD + 1;
        vm.warp(timestamp);
        _setPolicyActive(address(_liquidation), false);
        _setPolicyActive(address(_liquidation), true);
        vm.expectRevert(abi.encodeWithSelector(ROLESv1.ROLES_RequireRole.selector, ADMIN_ROLE));
        vm.prank(_BOB);
        _task.enable("");
        bytes32 registry = _registryState();
        _expectEnabled(_liquidatorAdmin, timestamp);
        vm.prank(_liquidatorAdmin);
        _task.enable("");
        _assertEnabled(timestamp, registry);
    }

    // Scenarios: BLLIQTASK-REENABLE-D08, BLLIQTASK-REENABLE-D16.
    function test_givenKernelDrift_whenReEnabled_reverts(
        address caller_,
        uint8 roleClass_,
        address otherKernel_,
        bool inactiveAndDisabled_
    ) public givenTaskDisabled {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        vm.assume(otherKernel_ != address(_kernel));
        _checkKernelDrift(caller_, otherKernel_, inactiveAndDisabled_);
    }

    function _checkKernelDrift(
        address caller_,
        address otherKernel_,
        bool inactiveAndDisabled_
    ) private {
        if (inactiveAndDisabled_) {
            vm.prank(_liquidatorAdmin);
            _liquidation.disable("");
            _setPolicyActive(address(_liquidation), false);
        }
        vm.mockCall(
            address(_liquidation),
            abi.encodeCall(_liquidation.kernel, ()),
            abi.encode(otherKernel_)
        );
        _expectReEnableRevert(
            caller_,
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_KernelMismatch.selector,
                address(_liquidation),
                address(_kernel),
                otherKernel_
            )
        );
        vm.clearMockedCalls();
        if (inactiveAndDisabled_) {
            _setPolicyActive(address(_liquidation), true);
            vm.prank(_liquidatorAdmin);
            _liquidation.enable("");
        }
        _assertReEnable(caller_, uint48(vm.getBlockTimestamp()));
    }

    // Scenarios: BLLIQTASK-REENABLE-D09.
    function test_givenLensCoreDrift_whenReEnabled_reverts(
        address caller_,
        uint8 roleClass_,
        address otherCore_
    ) public givenTaskDisabled {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        vm.assume(otherCore_ != address(_core));
        _checkLensCoreDrift(caller_, otherCore_);
    }

    function _checkLensCoreDrift(address caller_, address otherCore_) private {
        vm.mockCall(
            address(_lens),
            abi.encodeCall(IBurnerLoansCoreBound.core, ()),
            abi.encode(otherCore_)
        );
        _expectReEnableRevert(
            caller_,
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidLens.selector,
                address(_lens)
            )
        );
        vm.clearMockedCalls();
        _assertReEnable(caller_, uint48(vm.getBlockTimestamp()));
    }

    // Scenarios: BLLIQTASK-REENABLE-D02, BLLIQTASK-REENABLE-D05, BLLIQTASK-REENABLE-D06.
    function test_givenLiquidateInactiveOrDisabled_whenReEnabled_reverts(
        address caller_,
        uint8 roleClass_,
        uint48 disabledAt_,
        uint32 grace_,
        uint32 elapsed_,
        bool active_,
        bool enabled_
    ) public {
        vm.assume(!active_ || !enabled_);
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        uint32 grace = uint32(bound(grace_, 1, type(uint32).max));
        uint48 disabledAt = uint48(bound(disabledAt_, 1, type(uint48).max - grace));
        _disableAt(disabledAt, grace);
        vm.warp(uint256(disabledAt) + bound(elapsed_, 0, grace));
        _checkLiquidateReadiness(caller_, active_, enabled_);
    }

    // Scenarios: BLLIQTASK-REENABLE-D02, BLLIQTASK-REENABLE-D05, BLLIQTASK-REENABLE-D06, BLLIQTASK-REENABLE-D08, BLLIQTASK-REENABLE-D09.
    function test_givenUnavailableOrDriftedDependency_whenEachPermittedRoleReEnables_reverts()
        public
    {
        address[3] memory callers = _seedTaskAdmins();
        for (uint256 i; i < callers.length; ++i) {
            _setTaskEnabled(false);
            _checkLiquidateReadiness(callers[i], false, true);
            _setTaskEnabled(false);
            _checkLiquidateReadiness(callers[i], false, false);
            _setTaskEnabled(false);
            _checkLiquidateReadiness(callers[i], true, false);
            _setTaskEnabled(false);
            _checkKernelDrift(callers[i], _ALICE, false);
            _setTaskEnabled(false);
            _checkLensCoreDrift(callers[i], _ALICE);
        }
    }

    function _checkLiquidateReadiness(address caller_, bool active_, bool enabled_) private {
        if (!enabled_) {
            vm.prank(_liquidatorAdmin);
            _liquidation.disable("");
        }
        if (!active_)
            _executeLiquidatorKernelAction(Actions.DeactivatePolicy, address(_liquidation));
        _expectReEnableRevert(
            caller_,
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_NotActive.selector,
                address(_liquidation)
            )
        );
        if (!active_) _executeLiquidatorKernelAction(Actions.ActivatePolicy, address(_liquidation));
        if (!enabled_) {
            vm.prank(_liquidatorAdmin);
            _liquidation.enable("");
        }
        _assertReEnable(caller_, uint48(vm.getBlockTimestamp()));
    }

    // Scenarios: BLLIQTASK-REENABLE-P12.
    function test_givenCoreLifecycleUnreadable_whenReEnabled_succeeds(
        address caller_,
        uint8 roleClass_,
        uint48 disabledAt_,
        uint32 grace_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        uint32 grace = uint32(bound(grace_, 1, type(uint32).max));
        uint48 disabledAt = uint48(bound(disabledAt_, 1, type(uint48).max - grace));
        _disableAt(disabledAt, grace);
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
        _assertReEnable(caller_, disabledAt + grace);
    }

    // Scenarios: BLLIQTASK-REENABLE-D15.
    function test_givenUnreadableLiquidateKernel_whenReEnabled_reverts(
        address caller_,
        uint8 roleClass_,
        uint8 failure_
    ) public givenTaskDisabled {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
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
        _expectReEnableRevert(
            caller_,
            abi.encodeWithSelector(
                PolicyDependency.PolicyDependency_InvalidDependency.selector,
                address(_liquidation)
            )
        );
    }

    // Scenarios: BLLIQTASK-REENABLE-T01, BLLIQTASK-REENABLE-T02, BLLIQTASK-REENABLE-T03.
    function test_givenDependencyReadReverts_whenReEnabled_thenExactErrorPropagates(
        address caller_,
        uint8 roleClass_
    ) public givenTaskDisabled {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        bytes memory failure = abi.encodeWithSelector(UnexpectedOperationalRead.selector);
        // forge-lint: disable-start(calls-loop)
        for (uint8 read; read < 3; ++read) {
            (address target, bytes memory input) = _activationRead(read);
            vm.mockCallRevert(target, input, failure);
            _expectReEnableRevert(caller_, failure);
            vm.clearMockedCalls();
        }
        // forge-lint: disable-end(calls-loop)
    }

    // Scenarios: BLLIQTASK-REENABLE-T04.
    function test_givenInactiveLiquidate_whenReEnabled_thenEnabledGetterIsSkipped(
        address caller_,
        uint8 roleClass_
    ) public givenTaskDisabled {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        _setPolicyActive(address(_liquidation), false);
        (address target, bytes memory input) = _activationRead(2);
        vm.mockCallRevert(
            target,
            input,
            abi.encodeWithSelector(UnexpectedOperationalRead.selector)
        );
        vm.expectCall(target, input, uint64(0));
        _expectReEnableRevert(
            caller_,
            abi.encodeWithSelector(PolicyDependency.PolicyDependency_NotActive.selector, target)
        );
    }

    // Scenarios: BLLIQTASK-REENABLE-T05.
    function test_givenMalformedDependencyResponse_whenReEnabled_reverts(
        address caller_,
        uint8 roleClass_
    ) public givenTaskDisabled {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        // Short return data and noncanonical ABI words produce an empty decoding revert.
        // forge-lint: disable-start(calls-loop)
        for (uint8 read; read < 3; ++read) {
            _mockMalformedActivationRead(read, true);
            _expectReEnableRevert(caller_, bytes(""));
            _mockMalformedActivationRead(read, false);
            _expectReEnableRevert(caller_, bytes(""));
            vm.clearMockedCalls();
        }
        // forge-lint: disable-end(calls-loop)
    }

    function _disableAt(uint48 timestamp_, uint32 grace_) private {
        _setTaskEnabled(true);
        vm.prank(_liquidatorAdmin);
        _task.setGracePeriod(grace_);
        vm.warp(timestamp_);
        _setTaskEnabled(false);
        assertEq(_task.lastTransitionAt(), timestamp_, "Disable records the supplied timestamp");
        assertEq(_task.gracePeriod(), grace_, "Grace has the configured duration");
    }

    function _expectReEnableRevert(address caller_, bytes memory error_) private {
        bytes32 stateBefore = _activationState();
        vm.recordLogs();
        vm.expectRevert(error_);
        vm.prank(caller_);
        _task.reEnable();
        assertEq(_activationState(), stateBefore, "Rejected re-enable preserves task state");
        assertEq(vm.getRecordedLogs().length, 0, "Rejected re-enable emits no logs");
    }

    function _expectExpired(address caller_, uint48 deadline_, uint48 timestamp_) private {
        vm.warp(timestamp_);
        _expectReEnableRevert(
            caller_,
            abi.encodeWithSelector(IGracePeriod.GracePeriod_Expired.selector, deadline_)
        );
    }

    function _expectDeadlineOverflow(address caller_) private {
        // The deadline uses widened addition before narrowing to uint48.
        uint256 deadline = uint256(_task.lastTransitionAt()) + _task.gracePeriod();
        _expectReEnableRevert(
            caller_,
            abi.encodeWithSelector(SafeCast.SafeCastOverflowedUintDowncast.selector, 48, deadline)
        );
    }

    function _assertReEnable(address caller_, uint48 timestamp_) private {
        bytes32 registry = _registryState();
        vm.warp(timestamp_);
        _expectEnabled(caller_, timestamp_);
        vm.prank(caller_);
        _task.reEnable();
        _assertEnabled(timestamp_, registry);
    }

    function _expectEnabled(address caller_, uint48 timestamp_) private {
        vm.expectEmit(false, false, false, false, address(_task));
        emit IEnabler.Enabled();
        vm.expectEmit(true, true, false, true, address(_task));
        emit IEnablerV2.Transition(caller_, true, "", timestamp_);
        vm.recordLogs();
    }

    function _assertEnabled(uint48 timestamp_, bytes32 registry_) private view {
        assertTrue(_task.isEnabled(), "Task is enabled");
        assertEq(_task.lastTransitionAt(), timestamp_, "Transition records the current timestamp");
        assertEq(_registryState(), registry_, "Re-enable preserves registry and cursors");
        assertEq(vm.getRecordedLogs().length, 2, "Only the two enable events are emitted");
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
