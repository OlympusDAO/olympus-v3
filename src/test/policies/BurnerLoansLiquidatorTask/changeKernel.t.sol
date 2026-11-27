// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {Kernel, KernelAdapter, Policy} from "src/Kernel.sol";

contract BurnerLoansLiquidatorTaskChangeKernelTest is BurnerLoansLiquidatorTaskTest {
    error ActivityRead();

    // Scenarios: BLLIQTASK-KERNEL-P01.
    function test_whenCurrentKernelIsAssignedAgain(bool enabled_) public {
        _setTaskEnabled(enabled_);
        _assertKernelAssignment(address(_kernel));
    }

    // Scenarios: BLLIQTASK-KERNEL-P02.
    function test_whenCallerIsNotCurrentKernel_reverts(
        address caller_,
        address destination_
    ) public {
        vm.assume(caller_ != address(_kernel));
        vm.expectRevert(
            abi.encodeWithSelector(KernelAdapter.KernelAdapter_OnlyKernel.selector, caller_)
        );
        vm.prank(caller_);
        _task.changeKernel(Kernel(destination_));
        assertEq(
            address(_task.kernel()),
            address(_kernel),
            "Rejected caller leaves Kernel unchanged"
        );
    }

    // Scenarios: BLLIQTASK-KERNEL-P03.
    function test_whenDifferentKernelAssigned(address destination_, bool enabled_) public {
        vm.assume(destination_ != address(0) && destination_ != address(_kernel));
        _setTaskEnabled(enabled_);
        _assertKernelAssignment(destination_);
    }

    // Scenarios: BLLIQTASK-KERNEL-P03.
    function test_whenMaximumAddressAssigned(bool enabled_) public {
        test_whenDifferentKernelAssigned(address(type(uint160).max), enabled_);
    }

    // Scenarios: BLLIQTASK-KERNEL-P04.
    function test_whenZeroKernelAssigned(bool enabled_) public {
        _setTaskEnabled(enabled_);
        _assertKernelAssignment(address(0));
        // The Solidity ABI call to the zero-address Kernel has no custom error data.
        vm.expectRevert(bytes(""));
        _task.isActive();
    }

    // Scenarios: BLLIQTASK-KERNEL-A01.
    function test_givenMigrated_whenOnlyNewKernelCanMigrateAgain(address newKernel_) public {
        vm.assume(newKernel_ != address(0) && newKernel_ != address(_kernel));
        _assertKernelAssignment(newKernel_);
        vm.expectRevert(
            abi.encodeWithSelector(
                KernelAdapter.KernelAdapter_OnlyKernel.selector,
                address(_kernel)
            )
        );
        vm.prank(address(_kernel));
        _task.changeKernel(_kernel);
        assertEq(address(_task.kernel()), newKernel_, "Old Kernel cannot change the pointer");
        _assertKernelAssignment(address(_kernel));
    }

    // Scenarios: BLLIQTASK-KERNEL-V01.
    function test_givenMigrated_whenActivityRead(
        address caller_,
        bool active_,
        bool enabled_
    ) public {
        _setTaskEnabled(enabled_);
        vm.prank(_liquidatorExecutor);
        Kernel newKernel = new Kernel();
        _assertKernelAssignment(address(newKernel));
        vm.mockCall(
            address(newKernel),
            abi.encodeCall(Kernel.isPolicyActive, (Policy(address(_task)))),
            abi.encode(active_)
        );
        vm.prank(caller_);
        assertEq(_task.isActive(), active_, "Activity comes from the current Kernel");
    }

    // Scenarios: BLLIQTASK-KERNEL-T01.
    function test_whenActivityLookupReverts_thenErrorPropagates(address caller_) public {
        vm.mockCallRevert(
            address(_kernel),
            abi.encodeCall(Kernel.isPolicyActive, (Policy(address(_task)))),
            abi.encodeWithSelector(ActivityRead.selector)
        );
        vm.expectRevert(ActivityRead.selector);
        vm.prank(caller_);
        _task.isActive();
        assertEq(
            address(_task.kernel()),
            address(_kernel),
            "Activity error leaves Kernel unchanged"
        );
    }

    function _assertKernelAssignment(address destination_) internal {
        address current = address(_task.kernel());
        vm.record();
        vm.recordLogs();
        vm.prank(current);
        _task.changeKernel(Kernel(destination_));
        (, bytes32[] memory writes) = vm.accesses(address(_task));
        assertLe(writes.length, 1, "Migration writes only to the Kernel pointer slot");
        assertEq(vm.getRecordedLogs().length, 0, "Direct Kernel assignment emits no events");
        assertEq(address(_task.kernel()), destination_, "Task stores the supplied address exactly");
    }
}
