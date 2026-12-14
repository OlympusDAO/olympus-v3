// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {Test} from "@forge-std-1.16.2/Test.sol";
import {Ownable} from "@openzeppelin-5.7.0/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin-5.7.0/access/Ownable2Step.sol";
import {MockPriceFeedOwned} from "src/test/mocks/MockPriceFeedOwned.sol";
import {OwnershipBatch} from "src/scripts/ops/batches/OwnershipBatch.sol";

contract OwnershipBatchTestTarget is Ownable2Step {
    constructor(address owner_) Ownable(owner_) {}
}

contract OwnershipBatchHarness is OwnershipBatch {
    function build(address owner_, string calldata args_) external {
        _owner = owner_;
        _argsFile = args_;
        _buildActions();
    }

    function execute() external {
        vm.startPrank(_owner);
        _runBatch();
        vm.stopPrank();
        this.validateOwnershipActions();
    }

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

    function setUp() public {
        vm.prank(_owner);
        _feed = new MockPriceFeedOwned();
        _target = new OwnershipBatchTestTarget(_owner);
        _batch = new OwnershipBatchHarness();
    }

    function _args(string memory actions_) internal pure returns (string memory) {
        return
            string.concat(
                '{"functions":[{"name":"sendActions","args":{"actions":[',
                actions_,
                "]}}]}"
            );
    }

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

    function test_givenTransferredOwnership_whenTransferIsNoOp() external {
        vm.prank(_owner);
        _feed.transferOwnership(_newOwner);
        _batch.build(_owner, _args(_action("transferOwnershipSingleStep", address(_feed))));
        assertEq(_batch.batchLength(), 0, "skip already transferred owner");
        _batch.execute();
    }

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
