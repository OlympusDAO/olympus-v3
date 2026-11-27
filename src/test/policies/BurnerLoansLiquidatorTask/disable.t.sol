// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

import {IEnablerV2} from "src/bases/interfaces/IEnablerV2.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";
import {ADMIN_ROLE, EMERGENCY_ROLE} from "src/policies/utils/RoleDefinitions.sol";
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {BurnerLoansLiquidatorTask} from "src/policies/burnerloans/BurnerLoansLiquidatorTask.sol";
import {PolicyAdmin} from "src/policies/utils/PolicyAdmin.sol";

contract BurnerLoansLiquidatorTaskDisableTest is BurnerLoansLiquidatorTaskTest {
    // Scenarios: BLLIQTASK-DISABLE-A01, BLLIQTASK-DISABLE-L03, BLLIQTASK-DISABLE-L04, BLLIQTASK-DISABLE-L05, BLLIQTASK-DISABLE-L06, BLLIQTASK-DISABLE-L07, BLLIQTASK-DISABLE-L08, BLLIQTASK-DISABLE-L09, BLLIQTASK-DISABLE-L10, BLLIQTASK-DISABLE-L11, BLLIQTASK-DISABLE-L12, BLLIQTASK-DISABLE-D01, BLLIQTASK-DISABLE-D02, BLLIQTASK-DISABLE-D03.
    function test_givenEnabled_whenPermittedCallerDisables(
        address caller_,
        uint8 roleClass_,
        bool taskActive_,
        bool coreActive_,
        bool coreEnabled_,
        bool liquidationActive_,
        bool liquidationEnabled_
    ) public {
        _grantPauseRoles(caller_, roleClass_);
        _setPolicyActive(address(_task), taskActive_);
        _setCoreLifecycle(coreActive_, coreEnabled_);
        _setPolicyActive(address(_liquidation), liquidationActive_);
        if (!liquidationEnabled_) _liquidation.disable("");
        _breakOperationalReads();

        _assertDisable(caller_);
    }

    // Scenarios: BLLIQTASK-DISABLE-A01, BLLIQTASK-DISABLE-L03, BLLIQTASK-DISABLE-L04, BLLIQTASK-DISABLE-L05, BLLIQTASK-DISABLE-L06, BLLIQTASK-DISABLE-L07, BLLIQTASK-DISABLE-L08, BLLIQTASK-DISABLE-L09, BLLIQTASK-DISABLE-L10, BLLIQTASK-DISABLE-L11, BLLIQTASK-DISABLE-L12, BLLIQTASK-DISABLE-D01, BLLIQTASK-DISABLE-D02, BLLIQTASK-DISABLE-D03.
    function test_whenPauseRolesAndDependencyStatesSeeded() public {
        // Each bit selects an independent readiness state. Each role is tested in every state.
        // forge-lint: disable-start(calls-loop)
        for (uint8 roleClass; roleClass < 3; ++roleClass) {
            for (uint8 states; states < 32; ++states) {
                uint256 checkpoint = vm.snapshotState();
                test_givenEnabled_whenPermittedCallerDisables(
                    _ALICE,
                    roleClass,
                    states & 1 != 0,
                    states & 2 != 0,
                    states & 4 != 0,
                    states & 8 != 0,
                    states & 16 != 0
                );
                vm.clearMockedCalls();
                assertTrue(vm.revertToStateAndDelete(checkpoint), "Restore independent pause seed");
            }
        }
        // forge-lint: disable-end(calls-loop)
    }

    // Scenarios: BLLIQTASK-DISABLE-A03, BLLIQTASK-DISABLE-I04.
    function test_givenEnabled_whenUnauthorizedCallerDisables_reverts(
        address caller_,
        bytes calldata data_
    ) public {
        vm.assume(!_roles.hasRole(caller_, ADMIN_ROLE) && !_roles.hasRole(caller_, EMERGENCY_ROLE));
        _expectDisableRevert(caller_, data_, PolicyAdmin.NotAuthorised.selector);
    }

    // Scenarios: BLLIQTASK-DISABLE-L01, BLLIQTASK-DISABLE-L02, BLLIQTASK-DISABLE-I03.
    function test_givenDisabled_whenAnyCallerDisables_reverts(
        address caller_,
        bool active_,
        bytes calldata data_
    ) public givenTaskDisabled {
        _setPolicyActive(address(_task), active_);
        _expectDisableRevert(caller_, data_, IEnabler.NotEnabled.selector);
    }

    // Scenarios: BLLIQTASK-DISABLE-I01.
    function test_givenEnabled_whenPermittedCallerSuppliesData_reverts(
        address caller_,
        uint8 roleClass_,
        bytes calldata data_
    ) public {
        vm.assume(data_.length > 0 && data_.length <= 256);
        _grantPauseRoles(caller_, roleClass_);
        _expectDisableRevert(
            caller_,
            data_,
            IBurnerLoansErrors.BurnerLoans_InvalidEnablerData.selector
        );
    }

    // Scenarios: BLLIQTASK-DISABLE-I01.
    function test_whenNonemptyPayloadBoundariesSeeded_reverts() public {
        // forge-lint: disable-start(calls-loop)
        for (uint8 roleClass; roleClass < 3; ++roleClass) {
            uint256 checkpoint = vm.snapshotState();
            _grantPauseRoles(_ALICE, roleClass);
            bytes4 failure = IBurnerLoansErrors.BurnerLoans_InvalidEnablerData.selector;
            _expectDisableRevert(_ALICE, hex"00", failure);
            _expectDisableRevert(_ALICE, hex"01", failure);
            _expectDisableRevert(_ALICE, abi.encode(uint256(0)), failure);
            _expectDisableRevert(_ALICE, new bytes(256), failure);
            assertTrue(vm.revertToStateAndDelete(checkpoint), "Restore independent caller seed");
        }
        // forge-lint: disable-end(calls-loop)
    }

    // Scenarios: BLLIQTASK-DISABLE-L13.
    function test_givenNeverActivated_whenAnyCallerDisables_reverts(address caller_) public {
        BurnerLoansLiquidatorTask fresh = new BurnerLoansLiquidatorTask(
            _kernel,
            _liquidation,
            _lens,
            1,
            1,
            _EXECUTION_GAS_LIMIT
        );
        vm.recordLogs();
        vm.expectRevert(IEnabler.NotEnabled.selector);
        vm.prank(caller_);
        fresh.disable("");
        assertEq(fresh.lastTransitionAt(), 0, "Fresh task has no transition history");
        assertEq(address(fresh.ROLES()), address(0), "ROLES remains unset");
        assertEq(vm.getRecordedLogs().length, 0, "Rejected pause emits no log");
    }

    // Scenarios: BLLIQTASK-DISABLE-P01.
    function test_givenEnabled_whenPermittedCallerPausesAgainAfterRecovery(
        address caller_,
        uint8 roleClass_
    ) public {
        _grantPauseRoles(caller_, roleClass_);
        _assertDisable(caller_);
        vm.prank(_liquidatorAdmin);
        _task.reEnable();
        _assertDisable(caller_);
    }

    function _grantPauseRoles(address caller_, uint8 roleClass_) internal {
        vm.assume(caller_ != address(0));
        vm.assume(!_roles.hasRole(caller_, ADMIN_ROLE) && !_roles.hasRole(caller_, EMERGENCY_ROLE));
        roleClass_ = uint8(bound(roleClass_, 0, 2));
        if (roleClass_ != 1) _grantLiquidatorRole(ADMIN_ROLE, caller_);
        if (roleClass_ != 0) _grantLiquidatorRole(EMERGENCY_ROLE, caller_);
    }

    function _assertDisable(address caller_) internal {
        bytes32 registry = _registryState();
        vm.warp(vm.getBlockTimestamp() + 1);
        uint48 expectedTimestamp = uint48(vm.getBlockTimestamp());
        vm.record();
        vm.expectEmit(false, false, false, false, address(_task));
        emit IEnabler.Disabled();
        vm.expectEmit(true, true, false, true, address(_task));
        emit IEnablerV2.Transition(caller_, false, "", expectedTimestamp);
        vm.recordLogs();
        vm.prank(caller_);
        _task.disable("");
        assertFalse(_task.isEnabled(), "Task is locally paused");
        assertEq(_task.lastTransitionAt(), expectedTimestamp, "Pause records current timestamp");
        assertEq(_registryState(), registry, "Pause preserves registry and cursor state");
        assertEq(vm.getRecordedLogs().length, 2, "Pause emits only the two transition events");
        (, bytes32[] memory writes) = vm.accesses(address(_task));
        assertLe(writes.length, 2, "Pause writes only the packed lifecycle state");
    }

    function _expectDisableRevert(address caller_, bytes memory data_, bytes4 failure_) internal {
        uint48 original = _task.lastTransitionAt();
        bytes32 registry = _registryState();
        vm.recordLogs();
        vm.expectRevert(failure_);
        vm.prank(caller_);
        _task.disable(data_);
        assertEq(
            _task.lastTransitionAt(),
            original,
            "Rejected pause preserves transition timestamp"
        );
        assertEq(_registryState(), registry, "Rejected pause preserves registry and cursors");
        assertEq(vm.getRecordedLogs().length, 0, "Rejected pause emits no log");
    }
}
