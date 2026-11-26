// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Fixed values make the scenarios reproducible. Revert and accounting tests assert the outcome.
// forge-lint: disable-start(literal-instead-of-constant,unused-return)

import {Actions} from "src/Kernel.sol";
import {IBurnerLoansConfig} from "src/policies/interfaces/burnerloans/IBurnerLoansConfig.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IConfigTimelockBatchQueue} from "src/policies/interfaces/utils/IConfigTimelockBatchQueue.sol";
import {IPolicyAdmin} from "src/policies/interfaces/utils/IPolicyAdmin.sol";
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";
import {BurnerLoansConfigTimelock} from "src/policies/burnerloans/BurnerLoansConfigTimelock.sol";
import {ConfigTimelockKeyLib} from "src/policies/utils/ConfigTimelockKeyLib.sol";
import {ADMIN_ROLE, BURNER_LOANS_ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";
import {BurnerLoansModularTest} from "src/test/policies/BurnerLoansCore/fixtures/BurnerLoansModularTest.sol";

contract BurnerLoansOperatorWhitelistTest is BurnerLoansModularTest {
    BurnerLoansConfigTimelock internal _queue;

    function setUp() public override {
        super.setUp();
        _queue = new BurnerLoansConfigTimelock(_kernel, _config);
        _executeFixtureKernelAction(Actions.ActivatePolicy, address(_queue));
        vm.startPrank(_fixtureAdmin);
        _config.setConfigOperator(address(_queue));
        _queue.enable("");
        vm.stopPrank();
    }

    // Scenarios: BLCT-QUEUE-BATCH-P90.
    function test_whenSwitchAndOperatorAreBatched(bool switchFirst_) public {
        assertFalse(_core.isOperatorWhitelistEnabled(), "whitelist defaults to off");
        vm.prank(_fixtureAdmin);
        uint64 id = _queue.queueBatch(_batch(true, switchFirst_));
        assertFalse(_core.isOperatorWhitelistEnabled(), "queueing leaves whitelist off");
        assertFalse(_core.isOperatorWhitelisted(address(this)), "membership has not changed");
        vm.warp(vm.getBlockTimestamp() + _queue.MIN_TIMELOCK_DELAY());
        if (switchFirst_) {
            vm.expectEmit(address(_core));
            emit IBurnerLoansCore.OperatorWhitelistEnabledSet(true);
            vm.expectEmit(address(_core));
            emit IBurnerLoansCore.OperatorWhitelistMembershipSet(address(this), true);
        } else {
            vm.expectEmit(address(_core));
            emit IBurnerLoansCore.OperatorWhitelistMembershipSet(address(this), true);
            vm.expectEmit(address(_core));
            emit IBurnerLoansCore.OperatorWhitelistEnabledSet(true);
        }
        vm.prank(_fixtureAdmin);
        _queue.executeQueuedAction(id);
        assertTrue(_core.isOperatorWhitelistEnabled(), "batch enables the whitelist");
        assertTrue(_core.isOperatorWhitelisted(address(this)), "batch adds the operator");

        vm.prank(_fixtureAdmin);
        id = _queue.queueBatch(_batch(false, switchFirst_));
        vm.warp(vm.getBlockTimestamp() + _queue.MIN_TIMELOCK_DELAY());
        vm.prank(_fixtureAdmin);
        _queue.executeQueuedAction(id);
        assertFalse(_core.isOperatorWhitelistEnabled(), "batch disables the whitelist");
        assertFalse(_core.isOperatorWhitelisted(address(this)), "batch removes the operator");
    }

    // Scenarios: BLCT-QUEUE-BATCH-T90.
    function test_whenSecondActionStateChanges_reverts() public {
        vm.prank(_fixtureAdmin);
        uint64 id = _queue.queueBatch(_batch(true, true));
        vm.prank(_fixtureAdmin);
        _core.setOperatorWhitelisted(address(this), true);
        vm.warp(block.timestamp + _queue.MIN_TIMELOCK_DELAY());
        vm.expectPartialRevert(
            IConfigTimelockBatchQueue.IConfigTimelockBatchQueue_ConfigStateChanged.selector
        );
        vm.prank(_fixtureAdmin);
        _queue.executeQueuedAction(id);
        assertFalse(_core.isOperatorWhitelistEnabled(), "earlier toggle rolls back");
        assertTrue(_core.isOperatorWhitelisted(address(this)), "prior membership is preserved");
        assertFalse(_queue.getQueuedAction(id).executed, "batch remains pending");
    }

    // Scenarios: BLCT-QUEUE-BATCH-P91, BLCT-OPERATOR-ALLOWED-P02, BLCT-WHITELIST-QUEUE-P01.
    function test_whenSwitchAndIndependentMembershipsAreQueued(bool switchFirst_) public {
        vm.prank(_fixtureAdmin);
        uint64 toggleId = _queue.queueSetOperatorWhitelistEnabled(true);
        vm.prank(_fixtureAdmin);
        uint64 memberId = _queue.queueSetOperatorWhitelisted(address(this), true);
        vm.prank(_fixtureAdmin);
        uint64 otherMemberId = _queue.queueSetOperatorWhitelisted(address(_debt), true);
        vm.warp(block.timestamp + _queue.MIN_TIMELOCK_DELAY());
        vm.prank(_fixtureAdmin);
        _queue.executeQueuedAction(switchFirst_ ? toggleId : memberId);
        vm.prank(_fixtureAdmin);
        _queue.executeQueuedAction(otherMemberId);
        vm.prank(_fixtureAdmin);
        _queue.executeQueuedAction(switchFirst_ ? memberId : toggleId);
        assertTrue(_core.isOperatorWhitelistEnabled(), "independent switch executes");
        assertTrue(_core.isOperatorWhitelisted(address(this)), "first membership executes");
        assertTrue(_core.isOperatorWhitelisted(address(_debt)), "second membership executes");
    }

    // Scenarios: BLCT-WHITELIST-QUEUE-P02.
    function test_whenOnlySwitchIsQueued(bool enabled_, bool burnerLoansProposer_) public {
        if (!enabled_) {
            vm.prank(_fixtureAdmin);
            _core.setOperatorWhitelistEnabled(true);
        }
        address proposer = _fixtureAdmin;
        if (burnerLoansProposer_) {
            proposer = makeAddr("burnerLoansWhitelistProposer");
            _grantFixtureRole(BURNER_LOANS_ADMIN_ROLE, proposer);
        }

        vm.prank(proposer);
        uint64 id = _queue.queueSetOperatorWhitelistEnabled(enabled_);

        assertEq(_queue.getQueuedActionLength(id), 1, "only one action is queued");
        assertEq(_core.isOperatorWhitelistEnabled(), !enabled_, "queueing preserves the switch");
        vm.warp(vm.getBlockTimestamp() + _queue.MIN_TIMELOCK_DELAY());
        vm.prank(_recipient);
        _queue.executeQueuedAction(id);
        assertEq(_core.isOperatorWhitelistEnabled(), enabled_, "execution changes the switch");
    }

    // Scenarios: BLCT-WHITELIST-QUEUE-A01.
    function test_whenUnauthorizedCallerQueuesSwitch_reverts(
        address caller_,
        bool enabled_
    ) public {
        vm.assume(!_roles.hasRole(caller_, ADMIN_ROLE));
        vm.assume(!_roles.hasRole(caller_, BURNER_LOANS_ADMIN_ROLE));
        uint64 nextId = _queue.nextActionId();
        vm.expectRevert(IPolicyAdmin.NotAuthorised.selector);

        vm.prank(caller_);
        _queue.queueSetOperatorWhitelistEnabled(enabled_);

        assertEq(_queue.nextActionId(), nextId, "unauthorized caller cannot queue a switch");
    }

    // Scenarios: BLCT-WHITELIST-QUEUE-P03.
    function test_givenPendingSwitch_whenAnotherSwitchIsQueued_reverts(bool enabled_) public {
        vm.prank(_fixtureAdmin);
        uint64 id = _queue.queueSetOperatorWhitelistEnabled(true);
        (bytes32 key, ) = _queue.getQueuedConfigState(id, 0, 0);
        vm.expectRevert(
            abi.encodeWithSelector(
                IConfigTimelockBatchQueue.IConfigTimelockBatchQueue_ConfigKeyPending.selector,
                key,
                id
            )
        );

        vm.prank(_fixtureAdmin);
        _queue.queueSetOperatorWhitelistEnabled(enabled_);

        assertEq(_queue.pendingActionId(key), id, "first switch retains the reservation");
    }

    // Scenarios: BLCT-QUEUE-BATCH-P92.
    function test_whenBatchContainsTwoSwitchChanges_reverts(bool enabled_) public {
        ITimelockBatchQueue.BatchAction[] memory actions = new ITimelockBatchQueue.BatchAction[](2);
        actions[0] = _switchAction(true);
        actions[1] = _switchAction(enabled_);
        bytes32 key = ConfigTimelockKeyLib.scope(
            address(_config),
            keccak256(abi.encode(IBurnerLoansConfig.setOperatorWhitelistEnabled.selector))
        );
        uint64 nextId = _queue.nextActionId();
        vm.expectRevert(
            abi.encodeWithSelector(
                IConfigTimelockBatchQueue.IConfigTimelockBatchQueue_ConfigKeyPending.selector,
                key,
                nextId
            )
        );

        vm.prank(_fixtureAdmin);
        _queue.queueBatch(actions);

        assertEq(_queue.pendingActionId(key), 0, "failed batch leaves the key unreserved");
        assertEq(_queue.nextActionId(), nextId, "failed batch preserves the next action ID");
    }

    // Scenarios: BLCT-OPERATOR-ALLOWED-A01.
    function test_whenUnauthorizedCallerQueuesMembership_reverts(
        address caller_,
        bool whitelisted_
    ) public {
        vm.assume(!_roles.hasRole(caller_, ADMIN_ROLE));
        vm.assume(!_roles.hasRole(caller_, BURNER_LOANS_ADMIN_ROLE));
        uint64 nextId = _queue.nextActionId();
        vm.expectRevert(IPolicyAdmin.NotAuthorised.selector);

        vm.prank(caller_);
        _queue.queueSetOperatorWhitelisted(address(this), whitelisted_);

        assertEq(_queue.nextActionId(), nextId, "unauthorized caller cannot queue membership");
    }

    // Scenarios: BLCT-OPERATOR-ALLOWED-P01.
    function test_whenSameOperatorHasPendingChange_reverts() public {
        vm.prank(_fixtureAdmin);
        _queue.queueSetOperatorWhitelisted(address(this), true);
        vm.expectPartialRevert(
            IConfigTimelockBatchQueue.IConfigTimelockBatchQueue_ConfigKeyPending.selector
        );
        vm.prank(_fixtureAdmin);
        _queue.queueSetOperatorWhitelisted(address(this), false);
    }

    // Scenarios: BLCT-OPERATOR-ALLOWED-I01.
    function test_whenOperatorHasNoCode_reverts() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansCore.BurnerLoansCore_InvalidOperator.selector,
                _recipient
            )
        );
        vm.prank(_fixtureAdmin);
        _queue.queueSetOperatorWhitelisted(_recipient, true);
    }

    function _batch(
        bool enabled_,
        bool switchFirst_
    ) private view returns (ITimelockBatchQueue.BatchAction[] memory batch) {
        ITimelockBatchQueue.BatchAction memory toggle = _switchAction(enabled_);
        ITimelockBatchQueue.BatchAction memory membership = ITimelockBatchQueue.BatchAction({
            target: address(_config),
            selector: IBurnerLoansConfig.setOperatorWhitelisted.selector,
            payload: abi.encode(address(this), enabled_)
        });
        batch = new ITimelockBatchQueue.BatchAction[](2);
        batch[0] = switchFirst_ ? toggle : membership;
        batch[1] = switchFirst_ ? membership : toggle;
    }

    function _switchAction(
        bool enabled_
    ) private view returns (ITimelockBatchQueue.BatchAction memory) {
        return
            ITimelockBatchQueue.BatchAction({
                target: address(_config),
                selector: IBurnerLoansConfig.setOperatorWhitelistEnabled.selector,
                payload: abi.encode(enabled_)
            });
    }
}

// forge-lint: disable-end(literal-instead-of-constant,unused-return)
