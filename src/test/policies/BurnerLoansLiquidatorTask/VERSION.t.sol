// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {Kernel} from "src/Kernel.sol";

contract BurnerLoansLiquidatorTaskVersionTest is BurnerLoansLiquidatorTaskTest {
    // Scenarios: BLLIQTASK-VERSION-P01.
    function test_whenVersionReadFromAnyLifecycle(
        address caller_,
        bool active_,
        bool enabled_
    ) public {
        _setTaskEnabled(enabled_);
        _setPolicyActive(address(_task), active_);
        _assertVersion(caller_);

        vm.prank(address(_kernel));
        _task.changeKernel(Kernel(address(0)));
        _assertVersion(caller_);
    }

    function _assertVersion(address caller_) internal {
        vm.prank(caller_);
        (uint8 major, uint8 minor) = _task.VERSION();
        assertEq(major, 1, "Major version");
        assertEq(minor, 0, "Minor version");
    }
}
