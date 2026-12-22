// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {console2} from "@forge-std-1.16.2/console2.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";
import {RolesAdmin} from "src/policies/RolesAdmin.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Grant/revoke policy roles and propose/accept RolesAdmin administration in ordered batches.
/// @dev Use separate batches when the administrator changes. Existing desired role state is a no-op.
contract RolesAdminBatch is MultipleActionBatchScript {
    /// @notice Thrown when the batch owner is not the current RolesAdmin administrator.
    ///
    /// @param actual   Current administrator
    /// @param expected Batch owner
    error RolesAdminBatch_NotAdministrator(address actual, address expected);

    /// @notice Thrown when a role name is empty or exceeds 32 bytes.
    ///
    /// @param role Role name
    error RolesAdminBatch_InvalidRole(string role);

    /// @notice Thrown when a pending administrator does not match the requested transfer.
    ///
    /// @param actual Current pending administrator
    error RolesAdminBatch_UnexpectedPendingAdmin(address actual);

    /// @notice Thrown when the new administrator is the current administrator.
    ///
    /// @param admin Current administrator
    error RolesAdminBatch_NewAdminIsCurrentAdmin(address admin);

    /// @notice Thrown when a role and holder pair appears more than once in a batch.
    ///
    /// @param holder Role holder
    /// @param role   Role to grant or revoke
    error RolesAdminBatch_DuplicateRole(address holder, bytes32 role);

    /// @notice Thrown when a batch contains more than one administrator action.
    error RolesAdminBatch_DuplicateAdminAction();

    /// @notice Thrown when a role does not match the requested state after the batch.
    ///
    /// @param holder   Role holder
    /// @param role     Role to check
    /// @param expected Whether the holder should have the role
    error RolesAdminBatch_UnexpectedRole(address holder, bytes32 role, bool expected);

    /// @notice Thrown when the administrator or pending administrator does not match the batch.
    ///
    /// @param admin   Current administrator
    /// @param pending Current pending administrator
    error RolesAdminBatch_UnexpectedAdminState(address admin, address pending);

    /// @notice Expected role state after the batch.
    ///
    /// @param holder   Role holder
    /// @param role     Role to check
    /// @param expected Whether the holder should have the role
    struct RoleCheck {
        address holder;
        bytes32 role;
        bool expected;
    }

    RolesAdmin internal _rolesAdmin;
    ROLESv1 internal _rolesModule;
    RoleCheck[] internal _checks;
    bool internal _checkAdmin;
    address internal _expectedAdmin;
    address internal _expectedPendingAdmin;

    /// @inheritdoc MultipleActionBatchScript
    function _buildActions() internal override {
        _rolesAdmin = RolesAdmin(_envAddressNotZero("olympus.policies.RolesAdmin"));
        // This is the on-chain binding, not a change to protocol permissions.
        _rolesModule = _rolesAdmin.ROLES();
        console2.log("RolesAdmin", address(_rolesAdmin));
        _buildNamedActions(_buildAction);
        _setPostBatchValidateSelector(this.validateRolesAdminActions.selector);
    }

    /// @notice Build one role or administrator action and record its expected state.
    /// @dev Reverts for unsupported actions, an invalid role or an unexpected admin.
    ///
    /// @param action_ Name of the action
    /// @param path_   Path to its args
    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        if (action == keccak256("grantRole") || action == keccak256("revokeRole")) {
            _requireAdministrator();
            address holder = _readActionAddress(path_, "holder");
            string memory roleName = _readActionString(path_, "role");
            bytes memory rawRole = bytes(roleName);
            if (rawRole.length == 0 || rawRole.length > 32)
                revert RolesAdminBatch_InvalidRole(roleName);
            // The checked length ensures padding with no truncation.
            // forge-lint: disable-next-line(unsafe-typecast)
            bytes32 role = bytes32(rawRole);
            _rolesModule.ensureValidRole(role);
            bool grant = action == keccak256("grantRole");
            _recordRole(holder, role, grant);
            if (_rolesModule.hasRole(holder, role) == grant) {
                console2.log("Already in desired role state; skip");
                return;
            }
            addToBatch(
                address(_rolesAdmin),
                grant
                    ? abi.encodeCall(RolesAdmin.grantRole, (role, holder))
                    : abi.encodeCall(RolesAdmin.revokeRole, (role, holder))
            );
        } else if (action == keccak256("pushNewAdmin")) {
            _buildPushNewAdmin(path_);
        } else if (action == keccak256("pullNewAdmin")) {
            address pending = _rolesAdmin.newAdmin();
            if (_rolesAdmin.admin() != _owner || pending != address(0)) {
                if (pending != _owner) revert RolesAdminBatch_UnexpectedPendingAdmin(pending);
                addToBatch(address(_rolesAdmin), abi.encodeCall(RolesAdmin.pullNewAdmin, ()));
            }
            _recordAdmin(_owner, address(0));
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    /// @notice Nominate a new administrator and record the expected pending admin.
    /// @dev Reverts for a self-handoff or a different pending admin.
    ///
    /// @param path_ Path to the action args
    function _buildPushNewAdmin(string memory path_) internal {
        _requireAdministrator();
        address target = _readActionAddress(path_, "newAdmin");
        if (target == _owner) revert RolesAdminBatch_NewAdminIsCurrentAdmin(target);
        address pending = _rolesAdmin.newAdmin();
        if (pending != address(0) && pending != target)
            revert RolesAdminBatch_UnexpectedPendingAdmin(pending);
        _recordAdmin(_owner, target);
        if (pending != target)
            addToBatch(address(_rolesAdmin), abi.encodeCall(RolesAdmin.pushNewAdmin, (target)));
    }

    /// @notice Reverts if the batch owner is not the current administrator.
    function _requireAdministrator() internal view {
        address actual = _rolesAdmin.admin();
        if (actual != _owner) revert RolesAdminBatch_NotAdministrator(actual, _owner);
    }

    /// @notice Record the expected role state. Reverts for a duplicate role and holder pair.
    ///
    /// @param holder_   Role holder
    /// @param role_     Role to check
    /// @param expected_ Whether the holder should have the role
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _recordRole(address holder_, bytes32 role_, bool expected_) internal {
        for (uint256 i; i < _checks.length; ++i) {
            if (_checks[i].holder == holder_ && _checks[i].role == role_)
                revert RolesAdminBatch_DuplicateRole(holder_, role_);
        }
        _checks.push(RoleCheck({holder: holder_, role: role_, expected: expected_}));
    }

    /// @notice Record the expected admin state. Reverts for a second admin action.
    ///
    /// @param admin_   Expected administrator
    /// @param pending_ Expected pending administrator
    function _recordAdmin(address admin_, address pending_) internal {
        if (_checkAdmin) revert RolesAdminBatch_DuplicateAdminAction();
        _checkAdmin = true;
        _expectedAdmin = admin_;
        _expectedPendingAdmin = pending_;
    }

    /// @notice Check all roles and the admin state after the batch.
    /// @dev Reverts if any role or admin differs from its expected state.
    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function validateRolesAdminActions() external view {
        for (uint256 i; i < _checks.length; ++i) {
            RoleCheck memory check = _checks[i];
            if (_rolesModule.hasRole(check.holder, check.role) != check.expected)
                revert RolesAdminBatch_UnexpectedRole(check.holder, check.role, check.expected);
        }
        if (
            _checkAdmin &&
            (_rolesAdmin.admin() != _expectedAdmin ||
                _rolesAdmin.newAdmin() != _expectedPendingAdmin)
        ) revert RolesAdminBatch_UnexpectedAdminState(_rolesAdmin.admin(), _rolesAdmin.newAdmin());
    }
}
