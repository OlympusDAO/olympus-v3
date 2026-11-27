// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";
import {IPolicyAdmin} from "src/policies/interfaces/utils/IPolicyAdmin.sol";

// Libraries
import {ADMIN_ROLE, BURNER_LOANS_ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";

// Bounds prove all narrowing fits the public uint16/uint8 input types.
// forge-lint: disable-start(unsafe-typecast,literal-instead-of-constant)
contract BurnerLoansLiquidatorTaskSetScanLimitsTest is BurnerLoansLiquidatorTaskTest {
    // Scenarios: BLLIQTASK-SCAN-LIMITS-A02, BLLIQTASK-SCAN-LIMITS-A03, BLLIQTASK-SCAN-LIMITS-A04, BLLIQTASK-SCAN-LIMITS-P01, BLLIQTASK-SCAN-LIMITS-N03, BLLIQTASK-SCAN-LIMITS-N05.
    function test_givenPermittedCaller_whenLimitsSet(
        address caller_,
        uint8 roleClass_,
        uint16 checks_,
        uint8 liquidate_,
        bool disabled_
    ) public {
        roleClass_ = uint8(bound(roleClass_, 0, 2));
        _grantTaskAdmin(caller_, roleClass_);
        checks_ = uint16(bound(checks_, 1, type(uint16).max));
        liquidate_ = uint8(
            bound(liquidate_, 1, checks_ < type(uint8).max ? checks_ : type(uint8).max)
        );
        vm.assume(
            checks_ != _task.maxBorrowersToCheck() || liquidate_ != _task.maxBorrowersToLiquidate()
        );
        _setTaskEnabled(!disabled_);
        vm.expectEmit(false, false, false, true, address(_task));
        emit IBurnerLoansLiquidatorTask.ScanLimitsSet(checks_, liquidate_);
        vm.prank(caller_);
        _task.setScanLimits(checks_, liquidate_);
        assertEq(_task.maxBorrowersToCheck(), checks_, "Exact scan limit stored");
        assertEq(_task.maxBorrowersToLiquidate(), liquidate_, "Exact liquidation limit stored");
        assertEq(_task.isEnabled(), !disabled_, "Configuration preserves local lifecycle");
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-A02, BLLIQTASK-SCAN-LIMITS-A03, BLLIQTASK-SCAN-LIMITS-A04, BLLIQTASK-SCAN-LIMITS-N03, BLLIQTASK-SCAN-LIMITS-N05.
    function test_whenRolesAndFullWidthBoundariesSeeded() public {
        uint256 checkpoint = vm.snapshotState();
        for (uint8 roleClass; roleClass < 3; ++roleClass) {
            assertTrue(vm.revertToState(checkpoint), "Restore caller role partition");
            test_givenPermittedCaller_whenLimitsSet(
                _ALICE,
                roleClass,
                type(uint16).max,
                type(uint8).max,
                false
            );
            assertTrue(vm.revertToState(checkpoint), "Restore lower endpoint fixture");
            test_givenPermittedCaller_whenLimitsSet(_ALICE, roleClass, 1, 1, true);
            assertTrue(vm.revertToState(checkpoint), "Restore old ceiling fixture");
            test_givenPermittedCaller_whenLimitsSet(_ALICE, roleClass, 501, 51, false);
        }
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-A01.
    function test_whenCallerHasNeitherRole_whenScanLimitsSet_reverts(
        address caller_,
        uint16 checks_,
        uint8 liquidate_
    ) public {
        vm.assume(
            !_roles.hasRole(caller_, ADMIN_ROLE) &&
                !_roles.hasRole(caller_, BURNER_LOANS_ADMIN_ROLE)
        );
        vm.expectRevert(IPolicyAdmin.NotAuthorised.selector);
        vm.prank(caller_);
        _task.setScanLimits(checks_, liquidate_);
        assertEq(_task.maxBorrowersToCheck(), 500, "Unauthorized call preserves scan limit");
        assertEq(_task.maxBorrowersToLiquidate(), 25, "Unauthorized call preserves batch limit");
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-N02.
    function test_whenCheckLimitZero_reverts(
        address caller_,
        uint8 roleClass_,
        uint8 liquidate_,
        bool disabled_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        _setTaskEnabled(!disabled_);
        liquidate_ = uint8(bound(liquidate_, 1, type(uint8).max));
        _expectInvalid(caller_, 0, liquidate_);
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-N04.
    function test_whenLiquidationLimitZero_reverts(
        address caller_,
        uint8 roleClass_,
        uint16 checks_,
        bool disabled_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        _setTaskEnabled(!disabled_);
        checks_ = uint16(bound(checks_, 1, type(uint16).max));
        _expectInvalid(caller_, checks_, 0);
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-N06.
    function test_whenLiquidationLimitExceedsCheckLimit_reverts(
        address caller_,
        uint8 roleClass_,
        uint16 checks_,
        uint8 liquidate_,
        bool disabled_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        _setTaskEnabled(!disabled_);
        checks_ = uint16(bound(checks_, 1, type(uint8).max - 1));
        liquidate_ = uint8(bound(liquidate_, checks_ + 1, type(uint8).max));
        _expectInvalid(caller_, checks_, liquidate_);
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-N02, BLLIQTASK-SCAN-LIMITS-N04, BLLIQTASK-SCAN-LIMITS-N06.
    function test_whenInvalidBoundariesSeeded_reverts() public {
        address[3] memory callers = _seedTaskAdmins();
        for (uint256 i; i < callers.length; ++i) {
            _expectInvalid(callers[i], 0, 0);
            _expectInvalid(callers[i], 0, 1);
            _expectInvalid(callers[i], 0, type(uint8).max);
            _expectInvalid(callers[i], 1, 0);
            _expectInvalid(callers[i], type(uint16).max, 0);
            _expectInvalid(callers[i], 1, 2);
            _expectInvalid(callers[i], 1, type(uint8).max);
            _expectInvalid(callers[i], type(uint8).max - 1, type(uint8).max);
        }
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-P03.
    function test_whenLimitsUnchanged_thenNoEvent(
        address caller_,
        uint8 roleClass_,
        uint16 checks_,
        uint8 liquidate_,
        bool disabled_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        checks_ = uint16(bound(checks_, 1, type(uint16).max));
        liquidate_ = uint8(
            bound(liquidate_, 1, checks_ < type(uint8).max ? checks_ : type(uint8).max)
        );
        _setTaskEnabled(!disabled_);
        _checkUnchangedLimits(caller_, checks_, liquidate_);
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-P03.
    function test_whenUnchangedScanLimitBoundariesAndRolesSeeded() public {
        address[3] memory callers = _seedTaskAdmins();
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        for (uint256 i; i < callers.length; ++i) {
            _checkUnchangedLimits(callers[i], 1, 1);
            _checkUnchangedLimits(callers[i], 501, 51);
            _checkUnchangedLimits(callers[i], type(uint16).max, type(uint8).max);
        }
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-P02.
    function test_givenInactiveTask_whenLimitsSet_reverts(
        address caller_,
        uint8 roleClass_,
        uint16 checks_,
        uint8 liquidate_,
        bool disabled_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        checks_ = uint16(bound(checks_, 1, type(uint16).max));
        liquidate_ = uint8(
            bound(liquidate_, 1, checks_ < type(uint8).max ? checks_ : type(uint8).max)
        );
        vm.assume(
            checks_ != _task.maxBorrowersToCheck() || liquidate_ != _task.maxBorrowersToLiquidate()
        );
        _setTaskEnabled(!disabled_);
        _setPolicyActive(address(_task), false);
        bytes memory inactiveError = abi.encodeWithSelector(
            IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
            address(_task)
        );
        _breakOperationalReads();
        _breakRoleReads();
        _expectLimitsRevert(
            caller_,
            _task.maxBorrowersToCheck(),
            _task.maxBorrowersToLiquidate(),
            inactiveError
        );
        _expectLimitsRevert(caller_, checks_, liquidate_, inactiveError);
        vm.clearMockedCalls();

        _setPolicyActive(address(_task), true);
        _assertScanLimitsSet(caller_, checks_, liquidate_);
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-P04.
    function test_whenPermittedCallerChangesChecksOnly(
        address caller_,
        uint8 roleClass_,
        uint16 checks_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        uint8 liquidate = _task.maxBorrowersToLiquidate();
        checks_ = uint16(bound(checks_, liquidate, type(uint16).max));
        vm.assume(checks_ != _task.maxBorrowersToCheck());
        _assertScanLimitsSet(caller_, checks_, liquidate);
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-P05.
    function test_whenPermittedCallerChangesLiquidationLimitOnly(
        address caller_,
        uint8 roleClass_,
        uint8 liquidate_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        liquidate_ = uint8(bound(liquidate_, 1, type(uint8).max));
        vm.assume(liquidate_ != _task.maxBorrowersToLiquidate());
        _assertScanLimitsSet(caller_, _task.maxBorrowersToCheck(), liquidate_);
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-P04, BLLIQTASK-SCAN-LIMITS-P05.
    function test_whenIndividualScanLimitsSeeded() public {
        uint8 initialLiquidation = _task.maxBorrowersToLiquidate();
        _assertScanLimitsSet(_liquidatorAdmin, initialLiquidation, initialLiquidation);
        _assertScanLimitsSet(_liquidatorAdmin, type(uint16).max, initialLiquidation);
        _assertScanLimitsSet(_liquidatorAdmin, type(uint16).max, 1);
        _assertScanLimitsSet(_liquidatorAdmin, type(uint16).max, type(uint8).max);
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-I01.
    function test_whenPermittedCallerSetsBothLimitsToZero_reverts(
        address caller_,
        uint8 roleClass_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        vm.recordLogs();
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidScanLimits.selector,
                uint16(0),
                uint8(0)
            )
        );
        vm.prank(caller_);
        _task.setScanLimits(0, 0);
        assertEq(_task.maxBorrowersToCheck(), 500, "Invalid tuple preserves check limit");
        assertEq(_task.maxBorrowersToLiquidate(), 25, "Invalid tuple preserves liquidation limit");
        assertEq(vm.getRecordedLogs().length, 0, "Invalid tuple emits no log");
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-P06.
    function test_givenBrokenServices_whenPermittedCallerSetsLimitsAcrossPause(
        address caller_,
        uint8 roleClass_,
        uint16 checks_,
        uint8 liquidate_
    ) public givenTaskDisabled {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        checks_ = uint16(bound(checks_, 1, type(uint16).max));
        liquidate_ = uint8(
            bound(liquidate_, 1, checks_ < type(uint8).max ? checks_ : type(uint8).max)
        );
        vm.assume(
            checks_ != _task.maxBorrowersToCheck() || liquidate_ != _task.maxBorrowersToLiquidate()
        );
        _breakOperationalReads();
        _assertScanLimitsSet(caller_, checks_, liquidate_);
        vm.clearMockedCalls();

        vm.prank(_liquidatorAdmin);
        _task.reEnable();
        _breakOperationalReads();
        uint16 newChecks = checks_ == type(uint16).max ? checks_ - 1 : checks_ + 1;
        _assertScanLimitsSet(caller_, newChecks, liquidate_);
    }

    // Scenarios: BLLIQTASK-SCAN-LIMITS-L01.
    function test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsLimits_reverts(
        address caller_,
        bool unchanged_
    ) public {
        vm.assume(
            !_roles.hasRole(caller_, ADMIN_ROLE) &&
                !_roles.hasRole(caller_, BURNER_LOANS_ADMIN_ROLE)
        );
        uint16 checks = _task.maxBorrowersToCheck();
        uint8 liquidate = _task.maxBorrowersToLiquidate();
        _setPolicyActive(address(_task), false);
        vm.mockCallRevert(
            address(_roles),
            bytes(""),
            abi.encodeWithSelector(UnexpectedOperationalRead.selector)
        );
        vm.recordLogs();
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
                address(_task)
            )
        );
        vm.prank(caller_);
        _task.setScanLimits(unchanged_ ? checks : 0, unchanged_ ? liquidate : 0);
        assertEq(_task.maxBorrowersToCheck(), checks, "Inactive gate preserves the check limit");
        assertEq(
            _task.maxBorrowersToLiquidate(),
            liquidate,
            "Inactive gate preserves the batch limit"
        );
        assertEq(vm.getRecordedLogs().length, 0, "Inactive gate emits no log");
    }

    function _assertScanLimitsSet(address caller_, uint16 checks_, uint8 liquidate_) internal {
        bool enabled = _task.isEnabled();
        uint48 transition = _task.lastTransitionAt();
        bytes32 registry = _registryState();
        vm.expectEmit(false, false, false, true, address(_task));
        emit IBurnerLoansLiquidatorTask.ScanLimitsSet(checks_, liquidate_);
        vm.recordLogs();
        vm.prank(caller_);
        _task.setScanLimits(checks_, liquidate_);
        assertEq(_task.maxBorrowersToCheck(), checks_, "Stores exact check limit");
        assertEq(_task.maxBorrowersToLiquidate(), liquidate_, "Stores exact liquidation limit");
        assertEq(_task.isEnabled(), enabled, "Preserves local enablement");
        assertEq(_task.lastTransitionAt(), transition, "Preserves transition timestamp");
        assertEq(_registryState(), registry, "Preserves registry and cursors");
        assertEq(vm.getRecordedLogs().length, 1, "Exactly one scan configuration event");
    }

    function _expectInvalid(address caller_, uint16 checks_, uint8 liquidate_) private {
        _expectLimitsRevert(
            caller_,
            checks_,
            liquidate_,
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidScanLimits.selector,
                checks_,
                liquidate_
            )
        );
    }

    function _expectLimitsRevert(
        address caller_,
        uint16 checks_,
        uint8 liquidate_,
        bytes memory error_
    ) private {
        uint16 previousChecks = _task.maxBorrowersToCheck();
        uint8 previousLiquidation = _task.maxBorrowersToLiquidate();
        bytes32 state = _activationState();
        vm.recordLogs();
        vm.expectRevert(error_);
        vm.prank(caller_);
        _task.setScanLimits(checks_, liquidate_);
        assertEq(_task.maxBorrowersToCheck(), previousChecks, "Rejected call preserves scan limit");
        assertEq(
            _task.maxBorrowersToLiquidate(),
            previousLiquidation,
            "Rejected call preserves batch limit"
        );
        assertEq(_activationState(), state, "Rejected call preserves lifecycle and registry");
        assertEq(vm.getRecordedLogs().length, 0, "Rejected call emits no logs");
    }

    function _checkUnchangedLimits(address caller_, uint16 checks_, uint8 liquidate_) private {
        vm.prank(_liquidatorAdmin);
        _task.setScanLimits(checks_, liquidate_);
        bytes32 state = _activationState();
        vm.recordLogs();
        vm.record();
        vm.prank(caller_);
        _task.setScanLimits(checks_, liquidate_);
        (, bytes32[] memory writes) = vm.accesses(address(_task));
        assertEq(writes.length, 0, "Same scan limits perform no storage writes");
        assertEq(_task.maxBorrowersToCheck(), checks_, "Scan limit stays unchanged");
        assertEq(_task.maxBorrowersToLiquidate(), liquidate_, "Batch limit stays unchanged");
        assertEq(_activationState(), state, "Lifecycle and registry stay unchanged");
        assertEq(vm.getRecordedLogs().length, 0, "Same scan limits emit no events");
    }
}
// forge-lint: disable-end(unsafe-typecast,literal-instead-of-constant)
