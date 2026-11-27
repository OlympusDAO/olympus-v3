// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

import {Keycode, Module, Policy, toKeycode} from "src/Kernel.sol";
import {OlympusRoles} from "src/modules/ROLES/OlympusRoles.sol";

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {Actions} from "src/Kernel.sol";
import {BurnerLoansLiquidatorTask} from "src/policies/burnerloans/BurnerLoansLiquidatorTask.sol";

contract BurnerLoansLiquidatorTaskConfigureDependenciesTest is BurnerLoansLiquidatorTaskTest {
    error VersionRead();
    error ModuleLookup();

    // Scenarios: BLLIQTASK-DEPENDENCIES-P01, BLLIQTASK-DEPENDENCIES-P03.
    function test_whenFirstAndRepeatedRolesResolutionUsesCompatibleMinor(
        address caller_,
        uint8 minor_
    ) public {
        OlympusRoles replacement = new OlympusRoles(_kernel);
        vm.mockCall(
            address(replacement),
            abi.encodeCall(Module.VERSION, ()),
            abi.encode(uint8(1), minor_)
        );
        _mockRoles(address(replacement));
        _assertRolesResolution(caller_, address(replacement));
        _assertRolesResolution(caller_, address(replacement));
    }

    // Scenarios: BLLIQTASK-DEPENDENCIES-P01, BLLIQTASK-DEPENDENCIES-P03.
    function test_whenCompatibleMinorBoundariesSeeded() public {
        test_whenFirstAndRepeatedRolesResolutionUsesCompatibleMinor(_ALICE, 0);
        vm.clearMockedCalls();
        test_whenFirstAndRepeatedRolesResolutionUsesCompatibleMinor(_ALICE, 1);
        vm.clearMockedCalls();
        test_whenFirstAndRepeatedRolesResolutionUsesCompatibleMinor(_ALICE, type(uint8).max);
    }

    // Scenarios: BLLIQTASK-DEPENDENCIES-P02.
    function test_whenRolesModuleIsMissing_reverts(address caller_) public {
        _mockRoles(address(0));
        _expectConfigureRevert(
            caller_,
            abi.encodeWithSelector(Policy.Policy_ModuleDoesNotExist.selector, toKeycode("ROLES"))
        );
    }

    // Scenarios: BLLIQTASK-DEPENDENCIES-I01.
    function test_whenRolesModuleMajorIsIncompatible_reverts(
        address caller_,
        uint8 major_,
        uint8 minor_
    ) public {
        vm.assume(major_ != 1);
        OlympusRoles replacement = new OlympusRoles(_kernel);
        _mockRoles(address(replacement));
        vm.mockCall(
            address(replacement),
            abi.encodeCall(Module.VERSION, ()),
            abi.encode(major_, minor_)
        );
        _expectConfigureRevert(
            caller_,
            abi.encodeWithSelector(Policy.Policy_WrongModuleVersion.selector, abi.encode([1]))
        );
    }

    // Scenarios: BLLIQTASK-DEPENDENCIES-I01.
    function test_whenIncompatibleMajorBoundariesSeeded_reverts() public {
        test_whenRolesModuleMajorIsIncompatible_reverts(_ALICE, 0, 0);
        vm.clearMockedCalls();
        test_whenRolesModuleMajorIsIncompatible_reverts(_ALICE, 2, 0);
        vm.clearMockedCalls();
        test_whenRolesModuleMajorIsIncompatible_reverts(_ALICE, type(uint8).max, 0);
    }

    // Scenarios: BLLIQTASK-DEPENDENCIES-T01.
    function test_whenRolesVersionReadFails_thenErrorPropagates(address caller_) public {
        OlympusRoles replacement = new OlympusRoles(_kernel);
        _mockRoles(address(replacement));
        bytes memory failure = abi.encodeWithSelector(VersionRead.selector);
        vm.mockCallRevert(address(replacement), abi.encodeCall(Module.VERSION, ()), failure);
        _expectConfigureRevert(caller_, failure);
    }

    // Scenarios: BLLIQTASK-DEPENDENCIES-T02.
    function test_whenRolesVersionMalformed_reverts(address caller_, bool short_) public {
        OlympusRoles replacement = new OlympusRoles(_kernel);
        _mockRoles(address(replacement));
        vm.mockCall(
            address(replacement),
            abi.encodeCall(Module.VERSION, ()),
            short_ ? abi.encode(uint8(1)) : abi.encode(uint256(256), uint8(0))
        );
        // A rejected Solidity ABI decode has no custom error data.
        _expectConfigureRevert(caller_, bytes(""));
    }

    // Scenarios: BLLIQTASK-DEPENDENCIES-T03.
    function test_whenKernelLookupFails_thenErrorPropagates(address caller_) public {
        bytes memory failure = abi.encodeWithSelector(ModuleLookup.selector);
        vm.mockCallRevert(address(_kernel), _rolesLookup(), failure);
        _expectConfigureRevert(caller_, failure);
    }

    function _assertRolesResolution(address caller_, address expectedRoles_) internal {
        vm.prank(caller_);
        Keycode[] memory keys = _task.configureDependencies();
        assertEq(keys.length, 1, "The task declares one dependency");
        assertEq(Keycode.unwrap(keys[0]), bytes5("ROLES"), "The task declares ROLES");
        assertEq(address(_task.ROLES()), expectedRoles_, "The task caches the resolved module");
    }

    function _expectConfigureRevert(address caller_, bytes memory failure_) internal {
        address original = address(_task.ROLES());
        vm.recordLogs();
        vm.expectRevert(failure_);
        vm.prank(caller_);
        _task.configureDependencies();
        assertEq(address(_task.ROLES()), original, "Failure preserves cached ROLES");
        assertEq(vm.getRecordedLogs().length, 0, "Dependency failure emits no logs");
    }

    function _mockRoles(address roles_) internal {
        vm.mockCall(address(_kernel), _rolesLookup(), abi.encode(roles_));
    }

    function _rolesLookup() internal view returns (bytes memory) {
        return abi.encodeCall(_kernel.getModuleForKeycode, (toKeycode("ROLES")));
    }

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
