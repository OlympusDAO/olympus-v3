// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {Test} from "@forge-std-1.16.2/Test.sol";
import {Kernel, Actions} from "src/Kernel.sol";
import {OlympusRoles} from "src/modules/ROLES/OlympusRoles.sol";
import {RolesAdmin} from "src/policies/RolesAdmin.sol";
import {RolesAdminBatch} from "src/scripts/ops/batches/RolesAdminBatch.sol";

contract RolesAdminBatchHarness is RolesAdminBatch {
    /// @notice	Build the batch against a fixture RolesAdmin policy.
    ///
    /// @param	admin_	Address of the RolesAdmin policy
    /// @param	owner_	Account that will execute the batch
    /// @param	args_	JSON defining the batch actions
    function build(address admin_, address owner_, string calldata args_) external {
        chain = "mainnet";
        env = string.concat(
            '{"current":{"mainnet":{"olympus":{"policies":{"RolesAdmin":"',
            vm.toString(admin_),
            '"}}}}}'
        );
        _owner = owner_;
        _argsFile = args_;
        _buildActions();
    }

    /// @notice	Execute the built batch as its owner and validate the role or admin changes.
    function execute() external {
        vm.startPrank(_owner);
        _runBatch();
        vm.stopPrank();
        this.validateRolesAdminActions();
    }

    /// @notice	Count the calls queued for execution.
    ///
    /// @return	uint256	Number of queued calls
    function batchLength() external view returns (uint256) {
        return _batchTargets.length;
    }
}

contract RolesAdminBatchSendActionsTest is Test {
    address internal _admin = makeAddr("roles admin");
    address internal _newAdmin = makeAddr("new admin");
    address internal _holder = makeAddr("role holder");
    RolesAdmin internal _rolesAdmin;
    OlympusRoles internal _roles;
    RolesAdminBatchHarness internal _batch;

    /// @notice	Install ROLES, activate RolesAdmin and create the batch harness.
    function setUp() public {
        Kernel kernel = new Kernel();
        _roles = new OlympusRoles(kernel);
        vm.prank(_admin);
        _rolesAdmin = new RolesAdmin(kernel);
        kernel.executeAction(Actions.InstallModule, address(_roles));
        kernel.executeAction(Actions.ActivatePolicy, address(_rolesAdmin));
        _batch = new RolesAdminBatchHarness();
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

    /// @notice	Encode a role grant or revocation for the fixture's role holder.
    ///
    /// @param	action_	Name of the grant or revoke action
    /// @param	role_	Role covered by the action
    /// @return	string	Role action as JSON
    function _role(
        string memory action_,
        string memory role_
    ) internal view returns (string memory) {
        return
            string.concat(
                '{"action":"',
                action_,
                '","role":"',
                role_,
                '","holder":"',
                vm.toString(_holder),
                '"}'
            );
    }

    /// @notice	Verify that a batch grants one role and revokes another for the same holder.
    function test_whenGrantAndRevokeRoles() external {
        vm.prank(_admin);
        _rolesAdmin.grantRole("price_admin", _holder);
        _batch.build(
            address(_rolesAdmin),
            _admin,
            _args(
                string.concat(_role("grantRole", "admin"), ",", _role("revokeRole", "price_admin"))
            )
        );
        assertEq(_batch.batchLength(), 2, "ordered grant and revoke");
        _batch.execute();
        assertTrue(_roles.hasRole(_holder, "admin"), "granted role");
        assertFalse(_roles.hasRole(_holder, "price_admin"), "revoked role");
    }

    /// @notice	Verify that the batch skips a grant for a role the holder already has.
    function test_givenRoleAlreadyGranted_whenGrantRoleIsNoOp() external {
        vm.prank(_admin);
        _rolesAdmin.grantRole("admin", _holder);
        _batch.build(address(_rolesAdmin), _admin, _args(_role("grantRole", "admin")));
        assertEq(_batch.batchLength(), 0, "skip existing grant");
        _batch.execute();
    }

    /// @notice	Verify that building a role change for an unauthorized account reverts.
    ///
    /// @param	caller_	Fuzzed executor distinct from the current administrator
    function test_whenCallerIsNotRolesAdmin_reverts(address caller_) external {
        vm.assume(caller_ != _admin);
        string memory args = _args(_role("grantRole", "admin"));
        vm.expectRevert(
            abi.encodeWithSelector(
                RolesAdminBatch.RolesAdminBatch_NotAdministrator.selector,
                _admin,
                caller_
            )
        );
        _batch.build(address(_rolesAdmin), caller_, args);
    }

    /// @notice	Verify that the batch rejects repeated actions for the same holder and role.
    function test_whenDuplicateRole_reverts() external {
        string memory args = _args(
            string.concat(_role("grantRole", "admin"), ",", _role("revokeRole", "admin"))
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                RolesAdminBatch.RolesAdminBatch_DuplicateRole.selector,
                _holder,
                bytes32("admin")
            )
        );
        _batch.build(address(_rolesAdmin), _admin, args);
    }

    /// @notice	Verify that the batch rejects roles too long to fit in bytes32.
    function test_whenRoleTooLong_reverts() external {
        string memory invalid = "abcdefghijklmnopqrstuvwxyzabcdefg";
        string memory args = _args(_role("grantRole", invalid));
        vm.expectRevert(
            abi.encodeWithSelector(RolesAdminBatch.RolesAdminBatch_InvalidRole.selector, invalid)
        );
        _batch.build(address(_rolesAdmin), _admin, args);
    }

    /// @notice	Verify that the current admin stays in place until the pending admin accepts.
    function test_whenPushAndPullNewAdmin() external {
        _batch.build(
            address(_rolesAdmin),
            _admin,
            _args(
                string.concat('{"action":"pushNewAdmin","newAdmin":"', vm.toString(_newAdmin), '"}')
            )
        );
        _batch.execute();
        assertEq(_rolesAdmin.admin(), _admin, "old administrator remains until acceptance");
        assertEq(_rolesAdmin.newAdmin(), _newAdmin, "pending administrator");
        RolesAdminBatchHarness accept = new RolesAdminBatchHarness();
        accept.build(address(_rolesAdmin), _newAdmin, _args('{"action":"pullNewAdmin"}'));
        accept.execute();
        assertEq(_rolesAdmin.admin(), _newAdmin, "new administrator accepted");
        assertEq(_rolesAdmin.newAdmin(), address(0), "pending admin cleared");
    }

    /// @notice	Verify that the batch rejects a nominee who differs from the pending admin.
    function test_givenOtherPendingAdmin_whenPush_reverts() external {
        vm.prank(_admin);
        _rolesAdmin.pushNewAdmin(_holder);
        string memory args = _args(
            string.concat('{"action":"pushNewAdmin","newAdmin":"', vm.toString(_newAdmin), '"}')
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                RolesAdminBatch.RolesAdminBatch_UnexpectedPendingAdmin.selector,
                _holder
            )
        );
        _batch.build(address(_rolesAdmin), _admin, args);
    }

    /// @notice	Verify that the batch rejects nominating the current admin.
    function test_whenNewAdminIsCurrentAdmin_reverts() external {
        string memory args = _args(
            string.concat('{"action":"pushNewAdmin","newAdmin":"', vm.toString(_admin), '"}')
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                RolesAdminBatch.RolesAdminBatch_NewAdminIsCurrentAdmin.selector,
                _admin
            )
        );
        _batch.build(address(_rolesAdmin), _admin, args);
    }
}
