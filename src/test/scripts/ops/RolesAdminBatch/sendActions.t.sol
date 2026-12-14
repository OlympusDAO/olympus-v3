// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {Test} from "@forge-std-1.16.2/Test.sol";
import {Kernel, Actions} from "src/Kernel.sol";
import {OlympusRoles} from "src/modules/ROLES/OlympusRoles.sol";
import {RolesAdmin} from "src/policies/RolesAdmin.sol";
import {RolesAdminBatch} from "src/scripts/ops/batches/RolesAdminBatch.sol";

contract RolesAdminBatchHarness is RolesAdminBatch {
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

    function execute() external {
        vm.startPrank(_owner);
        _runBatch();
        vm.stopPrank();
        this.validateRolesAdminActions();
    }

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

    function setUp() public {
        Kernel kernel = new Kernel();
        _roles = new OlympusRoles(kernel);
        vm.prank(_admin);
        _rolesAdmin = new RolesAdmin(kernel);
        kernel.executeAction(Actions.InstallModule, address(_roles));
        kernel.executeAction(Actions.ActivatePolicy, address(_rolesAdmin));
        _batch = new RolesAdminBatchHarness();
    }

    function _args(string memory actions_) internal pure returns (string memory) {
        return
            string.concat(
                '{"functions":[{"name":"sendActions","args":{"actions":[',
                actions_,
                "]}}]}"
            );
    }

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

    function test_givenRoleAlreadyGranted_whenGrantRoleIsNoOp() external {
        vm.prank(_admin);
        _rolesAdmin.grantRole("admin", _holder);
        _batch.build(address(_rolesAdmin), _admin, _args(_role("grantRole", "admin")));
        assertEq(_batch.batchLength(), 0, "skip existing grant");
        _batch.execute();
    }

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

    function test_whenRoleTooLong_reverts() external {
        string memory invalid = "abcdefghijklmnopqrstuvwxyzabcdefg";
        string memory args = _args(_role("grantRole", invalid));
        vm.expectRevert(
            abi.encodeWithSelector(RolesAdminBatch.RolesAdminBatch_InvalidRole.selector, invalid)
        );
        _batch.build(address(_rolesAdmin), _admin, args);
    }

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
