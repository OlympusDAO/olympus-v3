// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IERC165} from "@openzeppelin-5.7.0/utils/introspection/IERC165.sol";
import {IEnablerV2} from "src/bases/interfaces/IEnablerV2.sol";
import {IGracePeriod} from "src/bases/interfaces/IGracePeriod.sol";
import {IReEnabler} from "src/bases/interfaces/IReEnabler.sol";
import {IPeriodicTask} from "src/interfaces/IPeriodicTask.sol";
import {IVersioned} from "src/interfaces/IVersioned.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {Kernel} from "src/Kernel.sol";

contract BurnerLoansLiquidatorTaskSupportsInterfaceTest is BurnerLoansLiquidatorTaskTest {
    error DependencyRead();

    function test_supportsExpectedInterfaces() public view {
        assertTrue(_task.supportsInterface(type(IERC165).interfaceId), "ERC165 interface");
        assertTrue(
            _task.supportsInterface(type(IPeriodicTask).interfaceId),
            "periodic task interface"
        );
        assertTrue(
            _task.supportsInterface(type(IBurnerLoansLiquidatorTask).interfaceId),
            "_task interface"
        );
        assertTrue(_task.supportsInterface(type(IEnabler).interfaceId), "enabler interface");
        assertTrue(_task.supportsInterface(type(IEnablerV2).interfaceId), "enabler v2 interface");
        assertTrue(_task.supportsInterface(type(IReEnabler).interfaceId), "re-enabler interface");
        assertTrue(
            _task.supportsInterface(type(IGracePeriod).interfaceId),
            "grace-period interface"
        );
        assertTrue(_task.supportsInterface(type(IVersioned).interfaceId), "versioned interface");
        assertFalse(_task.supportsInterface(bytes4(0xffffffff)), "invalid interface");
        assertFalse(_task.supportsInterface(bytes4(0)), "zero interface");
    }

    // Scenarios: BLLIQTASK-ERC165-P01, BLLIQTASK-ERC165-P02, BLLIQTASK-ERC165-P03, BLLIQTASK-ERC165-P04, BLLIQTASK-ERC165-P05, BLLIQTASK-ERC165-P06, BLLIQTASK-ERC165-P07, BLLIQTASK-ERC165-P08, BLLIQTASK-ERC165-P09, BLLIQTASK-ERC165-P10, BLLIQTASK-ERC165-P12.
    function test_givenUnreadableDependencies_whenKnownInterfacesQueried(
        address caller_,
        bool active_,
        bool enabled_
    ) public {
        _setTaskEnabled(enabled_);
        _setPolicyActive(address(_task), active_);
        _breakDependencyReads();

        vm.startPrank(caller_);
        test_supportsExpectedInterfaces();
        vm.stopPrank();
        assertEq(_task.isEnabled(), enabled_, "Interface reads preserve local state");
    }

    // Scenarios: BLLIQTASK-ERC165-P11, BLLIQTASK-ERC165-P12.
    function test_givenUnreadableDependencies_whenUnknownInterfaceQueried(
        address caller_,
        bytes4 interfaceId_
    ) public {
        vm.assume(
            interfaceId_ != type(IBurnerLoansLiquidatorTask).interfaceId &&
                interfaceId_ != type(IPeriodicTask).interfaceId &&
                interfaceId_ != type(IVersioned).interfaceId &&
                interfaceId_ != type(IERC165).interfaceId &&
                interfaceId_ != type(IEnabler).interfaceId &&
                interfaceId_ != type(IEnablerV2).interfaceId &&
                interfaceId_ != type(IReEnabler).interfaceId &&
                interfaceId_ != type(IGracePeriod).interfaceId &&
                interfaceId_ != bytes4(0) &&
                interfaceId_ != bytes4(0xffffffff)
        );
        _breakDependencyReads();
        vm.prank(caller_);
        assertFalse(_task.supportsInterface(interfaceId_), "Unsupported interface");
    }

    function _breakDependencyReads() internal {
        bytes memory errorData = abi.encodeWithSelector(DependencyRead.selector);
        vm.mockCallRevert(
            address(_kernel),
            abi.encodeWithSelector(Kernel.isPolicyActive.selector),
            errorData
        );
        vm.mockCallRevert(
            address(_liquidation),
            abi.encodeWithSelector(IERC165.supportsInterface.selector),
            errorData
        );
        vm.mockCallRevert(
            address(_lens),
            abi.encodeWithSelector(IERC165.supportsInterface.selector),
            errorData
        );
    }
}
