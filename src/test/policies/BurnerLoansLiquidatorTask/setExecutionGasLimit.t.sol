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

// Numeric bounds fit uint8 and uint32 by construction.
// forge-lint: disable-start(unsafe-typecast,literal-instead-of-constant)
contract BurnerLoansLiquidatorTaskSetExecutionGasLimitTest is BurnerLoansLiquidatorTaskTest {
    // Scenarios: BLLIQTASK-EXECUTION-GAS-A02, BLLIQTASK-EXECUTION-GAS-A03, BLLIQTASK-EXECUTION-GAS-A04, BLLIQTASK-EXECUTION-GAS-P02.
    function test_givenPermittedCaller_whenGasLimitSet(
        address caller_,
        uint8 roleClass_,
        uint32 gas_,
        bool disabled_
    ) public {
        roleClass_ = uint8(bound(roleClass_, 0, 2));
        _grantTaskAdmin(caller_, roleClass_);
        gas_ = uint32(bound(gas_, 1, type(uint32).max));
        vm.assume(gas_ != _task.executionGasLimit());
        _setTaskEnabled(!disabled_);
        vm.expectEmit(false, false, false, true, address(_task));
        emit IBurnerLoansLiquidatorTask.ExecutionGasLimitSet(gas_);
        vm.prank(caller_);
        _task.setExecutionGasLimit(gas_);
        assertEq(_task.executionGasLimit(), gas_, "Exact uint32 gas budget stored");
        assertEq(_task.isEnabled(), !disabled_, "Setting gas preserves lifecycle");
    }

    // Scenarios: BLLIQTASK-EXECUTION-GAS-A02, BLLIQTASK-EXECUTION-GAS-A03, BLLIQTASK-EXECUTION-GAS-A04, BLLIQTASK-EXECUTION-GAS-P02.
    function test_whenRoleAndNumericBoundariesSeeded() public {
        uint256 checkpoint = vm.snapshotState();
        for (uint8 roleClass; roleClass < 3; ++roleClass) {
            assertTrue(vm.revertToState(checkpoint), "Restore minimum-budget role fixture");
            test_givenPermittedCaller_whenGasLimitSet(_ALICE, roleClass, 1, true);
            assertTrue(vm.revertToState(checkpoint), "Restore maximum-budget role fixture");
            test_givenPermittedCaller_whenGasLimitSet(_ALICE, roleClass, type(uint32).max, false);
        }
    }

    // Scenarios: BLLIQTASK-EXECUTION-GAS-A01.
    function test_whenCallerHasNeitherRole_whenGasLimitSet_reverts(
        address caller_,
        uint32 gas_
    ) public {
        vm.assume(
            !_roles.hasRole(caller_, ADMIN_ROLE) &&
                !_roles.hasRole(caller_, BURNER_LOANS_ADMIN_ROLE)
        );
        vm.expectRevert(IPolicyAdmin.NotAuthorised.selector);
        vm.prank(caller_);
        _task.setExecutionGasLimit(gas_);
        assertEq(_task.executionGasLimit(), 10_000_000, "Unauthorized call preserves gas budget");
    }

    // Scenarios: BLLIQTASK-EXECUTION-GAS-P01.
    function test_whenGasLimitZero_reverts(
        address caller_,
        uint8 roleClass_,
        bool disabled_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        _setTaskEnabled(!disabled_);
        _expectBudgetRevert(
            caller_,
            0,
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidExecutionGasLimit.selector
            )
        );
    }

    // Scenarios: BLLIQTASK-EXECUTION-GAS-P04.
    function test_whenGasLimitUnchanged_thenNoEvent(
        address caller_,
        uint8 roleClass_,
        uint32 budget_,
        uint8 lifecycle_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        budget_ = uint32(bound(budget_, 1, type(uint32).max));
        lifecycle_ = uint8(bound(lifecycle_, 0, 2));
        _checkUnchangedBudget(caller_, budget_, lifecycle_);
    }

    // Scenarios: BLLIQTASK-EXECUTION-GAS-P04.
    function test_whenUnchangedBudgetBoundariesAndRolesSeeded() public {
        address[3] memory callers = _seedTaskAdmins();
        uint256 checkpoint = vm.snapshotState();
        // Each authority class observes the same no-write behavior in every local state.
        for (uint256 i; i < callers.length; ++i) {
            for (uint8 lifecycle; lifecycle < 3; ++lifecycle) {
                assertTrue(vm.revertToState(checkpoint), "Restore enabled task");
                _checkUnchangedBudget(callers[i], 1, lifecycle);
                assertTrue(vm.revertToState(checkpoint), "Restore enabled task");
                _checkUnchangedBudget(callers[i], type(uint32).max, lifecycle);
            }
        }
    }

    // Scenarios: BLLIQTASK-EXECUTION-GAS-P03.
    function test_givenInactiveTask_whenGasLimitSet_reverts(
        address caller_,
        uint8 roleClass_,
        uint32 budget_,
        bool disabled_
    ) public {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        budget_ = uint32(bound(budget_, 1, type(uint32).max));
        vm.assume(budget_ != _task.executionGasLimit());
        _setTaskEnabled(!disabled_);
        _setPolicyActive(address(_task), false);
        bytes memory inactiveError = abi.encodeWithSelector(
            IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
            address(_task)
        );
        _breakOperationalReads();
        _breakRoleReads();
        _expectBudgetRevert(caller_, _task.executionGasLimit(), inactiveError);
        _expectBudgetRevert(caller_, budget_, inactiveError);
        vm.clearMockedCalls();

        _setPolicyActive(address(_task), true);
        bytes32 state = _activationState();
        vm.expectEmit(address(_task));
        emit IBurnerLoansLiquidatorTask.ExecutionGasLimitSet(budget_);
        vm.recordLogs();
        vm.prank(caller_);
        _task.setExecutionGasLimit(budget_);
        assertEq(_task.executionGasLimit(), budget_, "Reactivation permits the changed budget");
        assertEq(_activationState(), state, "Setting budget preserves lifecycle and registry");
        assertEq(vm.getRecordedLogs().length, 1, "Only the budget event is emitted");
    }

    // Scenarios: BLLIQTASK-EXECUTION-GAS-P05.
    function test_givenReEnabledAndBrokenServices_whenPermittedCallerSetsBudget(
        address caller_,
        uint8 roleClass_,
        uint32 gas_
    ) public givenTaskReEnabled {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        gas_ = uint32(bound(gas_, 1, type(uint32).max));
        vm.assume(gas_ != _task.executionGasLimit());
        _breakOperationalReads();
        bytes32 registry = _registryState();
        uint48 transition = _task.lastTransitionAt();
        vm.expectEmit(false, false, false, true, address(_task));
        emit IBurnerLoansLiquidatorTask.ExecutionGasLimitSet(gas_);
        vm.recordLogs();
        vm.prank(caller_);
        _task.setExecutionGasLimit(gas_);
        assertEq(_task.executionGasLimit(), gas_, "Stores exact gas budget");
        assertTrue(_task.isEnabled(), "Re-enabled task remains enabled");
        assertEq(_task.lastTransitionAt(), transition, "Preserves the transition timestamp");
        assertEq(_registryState(), registry, "Preserves work and cursors");
        assertEq(vm.getRecordedLogs().length, 1, "Only the budget event is emitted");
    }

    // Scenarios: BLLIQTASK-EXECUTION-GAS-L01.
    function test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsBudget_reverts(
        address caller_,
        bool useCurrentBudget_
    ) public {
        vm.assume(
            !_roles.hasRole(caller_, ADMIN_ROLE) &&
                !_roles.hasRole(caller_, BURNER_LOANS_ADMIN_ROLE)
        );
        uint32 current = _task.executionGasLimit();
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
        _task.setExecutionGasLimit(useCurrentBudget_ ? current : 0);
        assertEq(_task.executionGasLimit(), current, "Inactive gate preserves the budget");
        assertEq(vm.getRecordedLogs().length, 0, "Inactive gate emits no event");
    }

    function _checkUnchangedBudget(address caller_, uint32 budget_, uint8 lifecycle_) private {
        vm.prank(_liquidatorAdmin);
        _task.setExecutionGasLimit(budget_);
        if (lifecycle_ != 0) _setTaskEnabled(false);
        if (lifecycle_ == 2) {
            vm.prank(_liquidatorAdmin);
            _task.reEnable();
        }
        bytes32 state = _activationState();
        vm.recordLogs();
        vm.record();
        vm.prank(caller_);
        _task.setExecutionGasLimit(budget_);
        (, bytes32[] memory writes) = vm.accesses(address(_task));
        assertEq(writes.length, 0, "Same budget performs no storage writes");
        assertEq(_task.executionGasLimit(), budget_, "Budget stays unchanged");
        assertEq(_activationState(), state, "Lifecycle and registry stay unchanged");
        assertEq(vm.getRecordedLogs().length, 0, "Same budget emits no events");
    }

    function _expectBudgetRevert(address caller_, uint32 budget_, bytes memory error_) private {
        uint32 previousBudget = _task.executionGasLimit();
        bytes32 state = _activationState();
        vm.recordLogs();
        vm.expectRevert(error_);
        vm.prank(caller_);
        _task.setExecutionGasLimit(budget_);
        assertEq(_task.executionGasLimit(), previousBudget, "Rejected call preserves the budget");
        assertEq(_activationState(), state, "Rejected call preserves lifecycle and registry");
        assertEq(vm.getRecordedLogs().length, 0, "Rejected call emits no logs");
    }
}
// forge-lint: disable-end(unsafe-typecast,literal-instead-of-constant)
