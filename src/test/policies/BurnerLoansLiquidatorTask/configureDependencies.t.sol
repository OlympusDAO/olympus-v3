// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {Actions} from "src/Kernel.sol";
import {BurnerLoansLiquidatorTask} from "src/policies/burnerloans/BurnerLoansLiquidatorTask.sol";

contract BurnerLoansLiquidatorTaskConfigureDependenciesTest is BurnerLoansLiquidatorTaskTest {
    function test_givenLiquidateInactive_whenKernelActivatesTask() public {
        _executeLiquidatorKernelAction(Actions.DeactivatePolicy, address(_liquidation));
        BurnerLoansLiquidatorTask fresh = new BurnerLoansLiquidatorTask(
            _kernel,
            _liquidation,
            _lens,
            10,
            5,
            _EXECUTION_GAS_LIMIT
        );
        _executeLiquidatorKernelAction(Actions.ActivatePolicy, address(fresh));
        assertTrue(
            _kernel.isPolicyActive(fresh),
            "Task activation resolves ROLES without Liquidate readiness"
        );
        assertFalse(fresh.isEnabled(), "Kernel activation does not enable the task");
    }
}
