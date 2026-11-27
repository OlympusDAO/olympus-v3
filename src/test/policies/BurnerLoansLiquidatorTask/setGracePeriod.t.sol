// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IGracePeriod} from "src/bases/interfaces/IGracePeriod.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";

// Libraries
import {ADMIN_ROLE, BURNER_LOANS_ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";

contract BurnerLoansLiquidatorTaskSetGracePeriodTest is BurnerLoansLiquidatorTaskTest {
    uint32 internal constant _ONE_DAY = 1 days;

    function test_givenConstructed_setsDefaultGracePeriod() public view {
        assertEq(_task.gracePeriod(), _GRACE_PERIOD, "default grace period");
    }

    function test_givenUnauthorizedCaller_reverts(address caller_) public {
        vm.assume(!_roles.hasRole(caller_, ADMIN_ROLE));

        vm.expectRevert(abi.encodeWithSelector(ROLESv1.ROLES_RequireRole.selector, ADMIN_ROLE));
        vm.prank(caller_);
        _task.setGracePeriod(_ONE_DAY);
    }

    function test_givenBurnerLoansAdminCaller_reverts() public {
        _grantLiquidatorRole(BURNER_LOANS_ADMIN_ROLE, _BOB);
        vm.expectRevert(abi.encodeWithSelector(ROLESv1.ROLES_RequireRole.selector, ADMIN_ROLE));
        vm.prank(_BOB);
        _task.setGracePeriod(_ONE_DAY);
    }

    function test_givenZeroPeriod_reverts() public {
        vm.expectRevert(IGracePeriod.GracePeriod_ZeroPeriod.selector);
        vm.prank(_liquidatorAdmin);
        _task.setGracePeriod(0);
    }

    function test_givenDisabled_reverts() public {
        vm.prank(_liquidatorAdmin);
        _task.disable("");

        vm.expectRevert(IEnabler.NotEnabled.selector);
        vm.prank(_liquidatorAdmin);
        _task.setGracePeriod(_ONE_DAY);
    }

    function test_givenValidPeriod_setsPeriod(uint32 period_) public {
        period_ = uint32(bound(period_, 1, type(uint32).max));

        vm.prank(_liquidatorAdmin);
        _task.setGracePeriod(period_);

        assertEq(_task.gracePeriod(), period_, "grace period should be updated");
    }

    function test_givenMaximumPeriod_setsPeriod() public {
        vm.prank(_liquidatorAdmin);
        _task.setGracePeriod(type(uint32).max);

        assertEq(_task.gracePeriod(), type(uint32).max, "maximum grace period");
    }

    // Scenarios: BLLIQTASKGR-A01, BLLIQTASKGR-A02.
    function test_whenCallerLacksAdmin_reverts(address caller_) public {
        vm.assume(!_roles.hasRole(caller_, ADMIN_ROLE));
        bytes memory failure = abi.encodeWithSelector(
            ROLESv1.ROLES_RequireRole.selector,
            ADMIN_ROLE
        );
        _expectGraceRevert(caller_, 1, failure);
        _expectGraceRevert(caller_, 0, failure);
    }

    // Scenarios: BLLIQTASKGR-L01, BLLIQTASKGR-L03.
    function test_givenLocallyDisabled_whenGraceSet_reverts(
        address caller_
    ) public givenTaskDisabled {
        bytes memory failure = abi.encodeWithSelector(IEnabler.NotEnabled.selector);
        _expectGraceRevert(caller_, 1, failure);
        _expectGraceRevert(caller_, 0, failure);
    }

    // Scenarios: BLLIQTASKGR-L02, BLLIQTASKGR-L04.
    function test_givenInactiveAndDisabled_whenAnyCallerSetsGrace_reverts(
        address caller_
    ) public givenTaskDisabled {
        _setPolicyActive(address(_task), false);
        _expectGraceRevert(caller_, 1, _inactiveError());
        _expectGraceRevert(caller_, 0, _inactiveError());
    }

    // Scenarios: BLLIQTASKGR-L06, BLLIQTASKGR-L08, BLLIQTASKGR-L10, BLLIQTASKGR-L12.
    function test_givenInactiveAndEnabled_whenAdminSetsGrace_reverts(
        bool coreActive_,
        bool coreEnabled_
    ) public {
        _setCoreLifecycle(coreActive_, coreEnabled_);
        _setPolicyActive(address(_task), false);
        _expectGraceRevert(_liquidatorAdmin, 1, _inactiveError());
    }

    // Scenarios: BLLIQTASKGR-L05, BLLIQTASKGR-L07, BLLIQTASKGR-L09, BLLIQTASKGR-L11.
    function test_givenAnyCoreLifecycle_whenAdminSetsGrace(
        bool coreActive_,
        bool coreEnabled_
    ) public {
        _setCoreLifecycle(coreActive_, coreEnabled_);
        _assertGraceSet(_liquidatorAdmin, 1);
    }

    // Scenarios: BLLIQTASKGR-L05, BLLIQTASKGR-L06, BLLIQTASKGR-L07, BLLIQTASKGR-L08, BLLIQTASKGR-L09, BLLIQTASKGR-L10, BLLIQTASKGR-L11, BLLIQTASKGR-L12.
    function test_whenCoreLifecycleCombinationsSeeded() public {
        _assertGraceCoreLifecycleSeeds(true, true);
        _assertGraceCoreLifecycleSeeds(true, false);
        _assertGraceCoreLifecycleSeeds(false, true);
        _assertGraceCoreLifecycleSeeds(false, false);
    }

    // Scenarios: BLLIQTASKGR-I01.
    function test_whenAdminSetsZeroGrace_reverts() public {
        _expectGraceRevert(
            _liquidatorAdmin,
            0,
            abi.encodeWithSelector(IGracePeriod.GracePeriod_ZeroPeriod.selector)
        );
    }

    // Scenarios: BLLIQTASKGR-N01, BLLIQTASKGR-P02.
    function test_givenBrokenOperationalServices_whenAdminSetsGrace(
        address caller_,
        uint32 period_
    ) public {
        _grantAdmin(caller_);
        period_ = uint32(bound(period_, 1, type(uint32).max));
        _breakOperationalReads();
        _assertGraceSet(caller_, period_);
    }

    // Scenarios: BLLIQTASKGR-N01.
    function test_whenGraceBoundariesSeeded() public {
        _assertGraceSet(_liquidatorAdmin, _task.gracePeriod());
        _assertGraceSet(_liquidatorAdmin, 1);
        _assertGraceSet(_liquidatorAdmin, type(uint32).max);
    }

    // Scenarios: BLLIQTASKGR-P01.
    function test_whenCurrentGraceSetAgain_thenOneEventEmitted(
        address caller_,
        uint32 period_
    ) public {
        _grantAdmin(caller_);
        period_ = uint32(bound(period_, 1, type(uint32).max));
        _assertRepeatedGrace(caller_, period_);
    }

    // Scenarios: BLLIQTASKGR-P01.
    function test_whenCurrentGraceBoundaryValuesSetAgain() public {
        _assertRepeatedGrace(_liquidatorAdmin, 1);
        _assertRepeatedGrace(_liquidatorAdmin, type(uint32).max);
    }

    // Scenarios: BLLIQTASKGR-P03.
    function test_givenRecoveredTask_whenAdminSetsGrace(
        address caller_,
        uint32 period_
    ) public givenTaskReEnabled {
        _grantAdmin(caller_);
        period_ = uint32(bound(period_, 1, type(uint32).max));
        vm.assume(period_ != _task.gracePeriod());
        _assertGraceSet(caller_, period_);
        _setPolicyActive(address(_task), false);
        _setPolicyActive(address(_task), true);
        _assertGraceSet(caller_, period_ == 1 ? 2 : 1);
    }

    // Scenarios: BLLIQTASKGR-L13.
    function test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsZero_reverts(
        address caller_
    ) public givenTaskDisabled {
        vm.assume(!_roles.hasRole(caller_, ADMIN_ROLE));
        _setPolicyActive(address(_task), false);
        vm.mockCallRevert(
            address(_roles),
            bytes(""),
            abi.encodeWithSelector(UnexpectedOperationalRead.selector)
        );
        _expectGraceRevert(caller_, 0, _inactiveError());
    }

    function _assertGraceCoreLifecycleSeeds(bool active_, bool enabled_) internal {
        uint256 checkpoint = vm.snapshotState();
        test_givenAnyCoreLifecycle_whenAdminSetsGrace(active_, enabled_);
        assertTrue(vm.revertToState(checkpoint), "Restore success seed");
        test_givenInactiveAndEnabled_whenAdminSetsGrace_reverts(active_, enabled_);
        assertTrue(vm.revertToStateAndDelete(checkpoint), "Restore rejection seed");
    }

    function _grantAdmin(address caller_) internal {
        vm.assume(caller_ != address(0) && !_roles.hasRole(caller_, ADMIN_ROLE));
        _grantLiquidatorRole(ADMIN_ROLE, caller_);
    }

    function _assertRepeatedGrace(address caller_, uint32 period_) internal {
        vm.prank(caller_);
        _task.setGracePeriod(period_);
        _assertGraceSet(caller_, period_);
    }

    function _assertGraceSet(address caller_, uint32 period_) internal {
        uint48 transition = _task.lastTransitionAt();
        bytes32 registry = _registryState();
        vm.expectEmit(false, false, false, true, address(_task));
        emit IGracePeriod.GracePeriodSet(period_);
        vm.recordLogs();
        vm.prank(caller_);
        _task.setGracePeriod(period_);
        assertEq(_task.gracePeriod(), period_, "Task stores exact grace period");
        assertEq(_task.lastTransitionAt(), transition, "Setter preserves transition time");
        assertTrue(_task.isEnabled(), "Setter preserves local enablement");
        assertEq(_registryState(), registry, "Setter preserves registry and cursors");
        assertEq(vm.getRecordedLogs().length, 1, "Setter emits just GracePeriodSet");
    }

    function _expectGraceRevert(address caller_, uint32 period_, bytes memory failure_) internal {
        uint32 previous = _task.gracePeriod();
        uint48 transition = _task.lastTransitionAt();
        bytes32 registry = _registryState();
        vm.recordLogs();
        vm.expectRevert(failure_);
        vm.prank(caller_);
        _task.setGracePeriod(period_);
        assertEq(_task.gracePeriod(), previous, "Rejected setter preserves grace");
        assertEq(_task.lastTransitionAt(), transition, "Rejected setter preserves transition time");
        assertEq(_registryState(), registry, "Rejected setter preserves registry and cursors");
        assertEq(vm.getRecordedLogs().length, 0, "Rejected setter emits no logs");
    }

    function _inactiveError() internal view returns (bytes memory) {
        return
            abi.encodeWithSelector(
                IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
                address(_task)
            );
    }
}
