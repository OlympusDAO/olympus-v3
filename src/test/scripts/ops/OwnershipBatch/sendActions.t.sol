// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {Test} from "@forge-std-1.16.2/Test.sol";
import {Ownable} from "@openzeppelin-5.7.0/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin-5.7.0/access/Ownable2Step.sol";
import {MockPriceFeedOwned} from "src/test/mocks/MockPriceFeedOwned.sol";
import {OwnershipBatch} from "src/scripts/ops/batches/OwnershipBatch.sol";

contract OwnershipBatchTestTarget is Ownable2Step {
    /// @notice	Create a two-step ownership target for the batch tests.
    ///
    /// @param	owner_	Initial owner of the target
    constructor(address owner_) Ownable(owner_) {}
}

contract OwnershipBatchHarness is OwnershipBatch {
    /// @notice	Build the batch using the supplied owner and arguments.
    ///
    /// @param	owner_	Account that will execute the batch
    /// @param	args_	JSON defining the batch actions
    function build(address owner_, string calldata args_) external {
        _owner = owner_;
        _argsFile = args_;
        _buildActions();
    }

    /// @notice	Execute the built batch as its owner and validate ownership.
    function execute() external {
        vm.startPrank(_owner);
        _runBatch();
        vm.stopPrank();
        this.validateOwnershipActions();
    }

    /// @notice	Count the calls queued for execution.
    ///
    /// @return	uint256	Number of queued calls
    function batchLength() external view returns (uint256) {
        return _batchTargets.length;
    }
}

contract OwnershipBatchSendActionsTest is Test {
    address internal _owner = makeAddr("owner");
    address internal _newOwner = makeAddr("new owner");
    MockPriceFeedOwned internal _feed;
    OwnershipBatchTestTarget internal _target;
    OwnershipBatchHarness internal _batch;

    /// @notice	Create single-step and two-step ownership targets and the batch harness.
    function setUp() public {
        vm.prank(_owner);
        _feed = new MockPriceFeedOwned();
        _target = new OwnershipBatchTestTarget(_owner);
        _batch = new OwnershipBatchHarness();
    }

    /// @notice	Wrap the supplied actions in the batch argument structure.
    ///
    /// @param	actions_	Comma-separated JSON action objects
    /// @return	string		Batch arguments as JSON
    function _args(string memory actions_) internal pure returns (string memory) {
        return
            string.concat(
                '{"functions":[{"name":"sendActions","args":{"actions":[',
                actions_,
                "]}}]}"
            );
    }

    /// @notice	Encode an ownership transfer to the fixture's new owner.
    ///
    /// @param	action_	Name of the transfer action
    /// @param	target_	Contract whose ownership will transfer
    /// @return	string	Transfer action as JSON
    function _action(string memory action_, address target_) internal view returns (string memory) {
        return
            string.concat(
                '{"action":"',
                action_,
                '","target":"',
                vm.toString(target_),
                '","newOwner":"',
                vm.toString(_newOwner),
                '"}'
            );
    }

    /// @notice	Verify that a batch transfers single-step ownership and proposes two-step ownership.
    function test_whenTransferAndProposeOwnership() external {
        _batch.build(
            _owner,
            _args(
                string.concat(
                    _action("transferOwnershipSingleStep", address(_feed)),
                    ",",
                    _action("transferOwnershipTwoStep", address(_target))
                )
            )
        );
        assertEq(_batch.batchLength(), 2, "two ordered ownership operations");
        _batch.execute();
        assertEq(_feed.owner(), _newOwner, "single-step owner transferred");
        assertEq(_target.owner(), _owner, "two-step owner unchanged");
        assertEq(_target.pendingOwner(), _newOwner, "two-step pending owner");
    }

    /// @notice	Verify that acceptance transfers ownership and clears the pending owner.
    function test_givenPendingOwner_whenAcceptOwnership() external {
        vm.prank(_owner);
        _target.transferOwnership(_newOwner);
        _batch.build(
            _newOwner,
            _args(
                string.concat(
                    '{"action":"acceptOwnership","target":"',
                    vm.toString(address(_target)),
                    '","previousOwner":"',
                    vm.toString(_owner),
                    '"}'
                )
            )
        );
        _batch.execute();
        assertEq(_target.owner(), _newOwner, "owner accepted");
        assertEq(_target.pendingOwner(), address(0), "pending owner cleared");
    }

    /// @notice	Verify that the batch skips a transfer whose recipient already owns the target.
    function test_givenTransferredOwnership_whenTransferIsNoOp() external {
        vm.prank(_owner);
        _feed.transferOwnership(_newOwner);
        _batch.build(_owner, _args(_action("transferOwnershipSingleStep", address(_feed))));
        assertEq(_batch.batchLength(), 0, "skip already transferred owner");
        _batch.execute();
    }

    /// @notice	Verify that building a transfer for an unauthorized account reverts.
    ///
    /// @param	caller_	Fuzzed executor distinct from the current owner
    function test_whenCallerIsNotOwner_reverts(address caller_) external {
        vm.assume(caller_ != _owner);
        string memory args = _args(_action("transferOwnershipSingleStep", address(_feed)));
        vm.expectRevert(
            abi.encodeWithSelector(
                OwnershipBatch.OwnershipBatch_UnexpectedOwner.selector,
                address(_feed),
                _owner
            )
        );
        _batch.build(caller_, args);
    }

    /// @notice	Verify that the batch rejects a proposal that conflicts with a pending transfer.
    function test_givenDifferentPendingOwner_whenPropose_reverts() external {
        address pending = makeAddr("another pending owner");
        vm.prank(_owner);
        _target.transferOwnership(pending);
        string memory args = _args(_action("transferOwnershipTwoStep", address(_target)));
        vm.expectRevert(
            abi.encodeWithSelector(
                OwnershipBatch.OwnershipBatch_UnexpectedPendingOwner.selector,
                address(_target),
                pending
            )
        );
        _batch.build(_owner, args);
    }

    /// @notice	Verify that the batch rejects multiple actions for the same ownership target.
    function test_whenDuplicateTarget_reverts() external {
        string memory action = _action("transferOwnershipSingleStep", address(_feed));
        string memory args = _args(string.concat(action, ",", action));
        vm.expectRevert(
            abi.encodeWithSelector(
                OwnershipBatch.OwnershipBatch_DuplicateTarget.selector,
                address(_feed)
            )
        );
        _batch.build(_owner, args);
    }
}
