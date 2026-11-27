// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {Kernel, Permissions} from "src/Kernel.sol";
import {BurnerLoansLiquidatorTask} from "src/policies/burnerloans/BurnerLoansLiquidatorTask.sol";

contract BurnerLoansLiquidatorTaskRequestPermissionsTest is BurnerLoansLiquidatorTaskTest {
    // Scenarios: BLLIQTASK-PERMISSIONS-P01.
    function test_whenPermissionsReadFromAnyLifecycle(address caller_) public {
        BurnerLoansLiquidatorTask fresh = new BurnerLoansLiquidatorTask(
            _kernel,
            _liquidation,
            _lens,
            1,
            1,
            _EXECUTION_GAS_LIMIT
        );
        _assertNoPermissions(caller_, fresh);
        _assertNoPermissions(caller_, _task);
        _setTaskEnabled(false);
        _assertNoPermissions(caller_, _task);

        vm.prank(address(_kernel));
        _task.changeKernel(Kernel(address(0)));
        _assertNoPermissions(caller_, _task);
    }

    function _assertNoPermissions(address caller_, BurnerLoansLiquidatorTask task_) internal {
        vm.prank(caller_);
        Permissions[] memory permissions = task_.requestPermissions();
        assertEq(permissions.length, 0, "Task requests no module permissions");
    }
}
