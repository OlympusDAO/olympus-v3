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
    function test_whenGasLimitZero_reverts() public {
        vm.expectRevert(
            IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidExecutionGasLimit.selector
        );
        vm.prank(_liquidatorAdmin);
        _task.setExecutionGasLimit(0);
    }

    // Scenarios: BLLIQTASK-EXECUTION-GAS-P04.
    function test_whenGasLimitUnchanged_thenNoEvent() public {
        uint32 gasLimit = _task.executionGasLimit();
        vm.recordLogs();
        vm.prank(_liquidatorAdmin);
        _task.setExecutionGasLimit(gasLimit);
        assertEq(vm.getRecordedLogs().length, 0, "Unchanged gas budget is an event-free no-op");
    }

    // Scenarios: BLLIQTASK-EXECUTION-GAS-P03.
    function test_givenInactiveTask_whenGasLimitSet_reverts(bool disabled_) public {
        _setTaskEnabled(!disabled_);
        _setPolicyActive(address(_task), false);
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
                address(_task)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.setExecutionGasLimit(1);
    }
}
// forge-lint: disable-end(unsafe-typecast,literal-instead-of-constant)
