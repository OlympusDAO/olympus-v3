// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IPolicyAdmin} from "src/policies/interfaces/utils/IPolicyAdmin.sol";

// Contracts
import {BurnerLoansModularTest} from "./fixtures/BurnerLoansModularTest.sol";

contract BurnerLoansCoreSetOperatorWhitelistEnabledTest is BurnerLoansModularTest {
    // Scenarios: BLCORE-WHITELIST-TOGGLE-P01.
    function test_whenAuthorizedCallerChangesValue(bool asConfig_, bool initial_) public {
        if (initial_) {
            vm.prank(_fixtureAdmin);
            _core.setOperatorWhitelistEnabled(true);
        }
        assertEq(_core.isOperatorWhitelistEnabled(), initial_, "initial flag");
        address caller = asConfig_ ? address(_config) : _fixtureAdmin;
        vm.expectEmit(address(_core));
        emit IBurnerLoansCore.OperatorWhitelistEnabledSet(!initial_);

        vm.prank(caller);
        _core.setOperatorWhitelistEnabled(!initial_);

        assertEq(
            _core.isOperatorWhitelistEnabled(),
            !initial_,
            "authorized caller changes whitelist enforcement"
        );
    }

    // Scenarios: BLCORE-WHITELIST-TOGGLE-P02.
    function test_whenAuthorizedCallerRepeatsValue(bool asConfig_, bool initial_) public {
        if (initial_) {
            vm.prank(_fixtureAdmin);
            _core.setOperatorWhitelistEnabled(true);
        }
        address caller = asConfig_ ? address(_config) : _fixtureAdmin;
        vm.recordLogs();

        vm.prank(caller);
        _core.setOperatorWhitelistEnabled(initial_);

        assertEq(vm.getRecordedLogs().length, 0, "setting the same value emits no event");
        assertEq(
            _core.isOperatorWhitelistEnabled(),
            initial_,
            "setting the same value preserves whitelist enforcement"
        );
    }

    // Scenarios: BLCORE-WHITELIST-TOGGLE-A01.
    function test_whenUnauthorizedCallerChangesValue_reverts(address caller_) public {
        vm.assume(caller_ != _fixtureAdmin && caller_ != address(_config));
        vm.expectRevert(IPolicyAdmin.NotAuthorised.selector);

        vm.prank(caller_);
        _core.setOperatorWhitelistEnabled(true);

        assertFalse(
            _core.isOperatorWhitelistEnabled(),
            "unauthorized call preserves whitelist enforcement"
        );
    }
}
