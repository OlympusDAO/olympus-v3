// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IPolicyAdmin} from "src/policies/interfaces/utils/IPolicyAdmin.sol";

// Contracts
import {BurnerLoansModularTest} from "./fixtures/BurnerLoansModularTest.sol";

contract BurnerLoansCoreSetOperatorWhitelistedTest is BurnerLoansModularTest {
    // Scenarios: BLCORE-WHITELIST-MEMBER-P01.
    function test_whenAuthorizedCallerChangesValue(bool asConfig_, bool initial_) public {
        if (initial_) {
            vm.prank(_fixtureAdmin);
            _core.setOperatorWhitelisted(address(_debt), true);
        }
        assertEq(_core.isOperatorWhitelisted(address(_debt)), initial_, "initial membership");
        address caller = asConfig_ ? address(_config) : _fixtureAdmin;
        vm.expectEmit(address(_core));
        emit IBurnerLoansCore.OperatorWhitelistMembershipSet(address(_debt), !initial_);

        vm.prank(caller);
        _core.setOperatorWhitelisted(address(_debt), !initial_);

        assertEq(
            _core.isOperatorWhitelisted(address(_debt)),
            !initial_,
            "authorized caller changes operator membership"
        );
    }

    // Scenarios: BLCORE-WHITELIST-MEMBER-P02.
    function test_whenAuthorizedCallerRepeatsValue(bool asConfig_, bool initial_) public {
        if (initial_) {
            vm.prank(_fixtureAdmin);
            _core.setOperatorWhitelisted(address(_debt), true);
        }
        address caller = asConfig_ ? address(_config) : _fixtureAdmin;
        vm.recordLogs();

        vm.prank(caller);
        _core.setOperatorWhitelisted(address(_debt), initial_);

        assertEq(vm.getRecordedLogs().length, 0, "setting the same value emits no event");
        assertEq(
            _core.isOperatorWhitelisted(address(_debt)),
            initial_,
            "setting the same value preserves operator membership"
        );
    }

    // Scenarios: BLCORE-WHITELIST-MEMBER-A01.
    function test_whenUnauthorizedCallerChangesValue_reverts(address caller_) public {
        vm.assume(caller_ != _fixtureAdmin && caller_ != address(_config));
        vm.expectRevert(IPolicyAdmin.NotAuthorised.selector);

        vm.prank(caller_);
        _core.setOperatorWhitelisted(address(_debt), true);

        assertFalse(
            _core.isOperatorWhitelisted(address(_debt)),
            "unauthorized call preserves operator membership"
        );
    }

    // Scenarios: BLCORE-WHITELIST-MEMBER-P03.
    function test_givenListedOperatorLosesCode_whenRemoved() public {
        address operator = address(_debt);
        vm.prank(_fixtureAdmin);
        _core.setOperatorWhitelisted(operator, true);
        vm.etch(operator, "");

        vm.prank(_fixtureAdmin);
        _core.setOperatorWhitelisted(operator, false);

        assertFalse(
            _core.isOperatorWhitelisted(operator),
            "an operator without code can still be removed"
        );
    }
}
