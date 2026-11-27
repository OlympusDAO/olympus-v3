// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansCoreBound} from "src/policies/interfaces/burnerloans/IBurnerLoansCoreBound.sol";
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";

// Libraries
import {ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {MockLiquidatorTaskDependency} from "./fixtures/MockLiquidatorTaskDependency.sol";

import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";

contract BurnerLoansLiquidatorTaskAddAssetTest is BurnerLoansLiquidatorTaskTest {
    // Scenarios: BLLIQTASK-ADD-ASSET-I02.
    function test_givenEnabled_whenAdminAddsRegisteredAsset(address caller_) public {
        _assertRegisteredAssetAdded(caller_, true);
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-I02.
    function test_givenDisabled_whenAdminAddsRegisteredAsset(
        address caller_
    ) public givenTaskDisabled {
        _assertRegisteredAssetAdded(caller_, false);
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-I02.
    function test_givenReEnabled_whenAdminAddsRegisteredAsset(
        address caller_
    ) public givenTaskReEnabled {
        _assertRegisteredAssetAdded(caller_, true);
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-P01, BLLIQTASK-ADD-ASSET-D01.
    function test_givenDuplicateAsset_whenAdded_reverts() public {
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        _breakOperationalReads();
        vm.expectCall(
            address(_core),
            abi.encodeCall(_core.isAssetRegistered, (address(_asset))),
            uint64(0)
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_AssetAlreadyManaged.selector,
                address(_asset)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        assertEq(
            _task.getAssets(),
            _one(address(_asset)),
            "Duplicate rejection preserves registry"
        );
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-A01.
    function test_whenCallerIsUnauthorized_reverts(address caller_, address asset_) public {
        vm.assume(!_roles.hasRole(caller_, ADMIN_ROLE));
        vm.prank(caller_);
        vm.expectRevert(abi.encodeWithSelector(ROLESv1.ROLES_RequireRole.selector, ADMIN_ROLE));
        _task.addAsset(asset_);
        assertEq(_task.getAssets().length, 0, "Unauthorized caller cannot change registry");
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-I01.
    function test_whenAssetIsZero_reverts() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansCore.BurnerLoansCore_AssetNotConfigured.selector,
                address(0)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(0));
        assertEq(_task.getAssets().length, 0, "Zero rejection preserves registry");
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-I03.
    function test_whenAssetIsUnregistered_reverts(address asset_) public {
        vm.assume(asset_ != address(0) && !_core.isAssetRegistered(asset_));
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansCore.BurnerLoansCore_AssetNotConfigured.selector,
                asset_
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.addAsset(asset_);
        assertFalse(_task.isAssetManaged(asset_), "Unsupported asset is not admitted");
        assertEq(_task.getAssets().length, 0, "Unsupported asset creates no registry entry");
        assertEq(
            _task.expiredAssetCursor(asset_),
            0,
            "Unsupported asset creates no borrower cursor"
        );
        assertEq(
            _task.unhealthyAssetCursor(asset_),
            0,
            "Unsupported asset creates no borrower cursor"
        );
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-I03.
    function test_whenUnregisteredAddressBoundaries_reverts() public {
        test_whenAssetIsUnregistered_reverts(address(1));
        test_whenAssetIsUnregistered_reverts(address(type(uint160).max));
        test_whenAssetIsUnregistered_reverts(address(_task));
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-I02.
    function test_whenLifecycleStatesSeeded_thenRegisteredAssetAdded() public {
        uint256 checkpoint = vm.snapshotState();
        test_givenEnabled_whenAdminAddsRegisteredAsset(_ALICE);
        assertTrue(vm.revertToState(checkpoint), "Restore disabled admission fixture");
        test_givenDisabled_whenAdminAddsRegisteredAsset(_ALICE);
        assertTrue(vm.revertToState(checkpoint), "Restore re-enabled admission fixture");
        test_givenReEnabled_whenAdminAddsRegisteredAsset(_ALICE);
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-P03.
    function test_givenCoreUnavailable_whenRegisteredAssetAdded(
        bool active_,
        bool enabled_
    ) public {
        _setCoreLifecycle(active_, enabled_);
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        assertTrue(
            _task.isAssetManaged(address(_asset)),
            "Listing does not require Core readiness"
        );
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-P02.
    function test_givenInactiveTask_whenAssetAdded_reverts(bool enabled_) public {
        _setTaskEnabled(enabled_);
        _setPolicyActive(address(_task), false);
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
                address(_task)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        assertEq(_task.getAssets().length, 0, "Inactive admission preserves registry");
        _setPolicyActive(address(_task), true);
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        assertTrue(_task.isAssetManaged(address(_asset)), "Admission recovers after reactivation");
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-T01.
    function test_givenActionCoreReadFails_whenAssetAdded_thenInsertionRollsBack() public {
        bytes memory failure = abi.encodeWithSelector(UnexpectedOperationalRead.selector);
        vm.mockCallRevert(
            address(_liquidation),
            abi.encodeCall(IBurnerLoansCoreBound.core, ()),
            failure
        );
        _expectAdditionRollback(failure);
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-T02.
    function test_givenRegistrationReadFails_whenAssetAdded_thenInsertionRollsBack() public {
        bytes memory failure = abi.encodeWithSelector(UnexpectedOperationalRead.selector);
        vm.mockCallRevert(
            address(_core),
            abi.encodeCall(_core.isAssetRegistered, (address(_asset))),
            failure
        );
        _expectAdditionRollback(failure);
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-T03.
    function test_givenRegistrationReturnsMalformedBool_whenAssetAdded_thenInsertionRollsBack()
        public
    {
        vm.mockCall(
            address(_core),
            abi.encodeCall(_core.isAssetRegistered, (address(_asset))),
            abi.encode(uint256(2))
        );
        // The Solidity ABI decoder reverts without a custom error on noncanonical bools.
        _expectAdditionRollback(bytes(""));
    }

    // Scenarios: BLLIQTASK-ADD-ASSET-P05.
    function test_givenRemovedAssetHadProgress_whenAddedAgain_thenAppendedWithClearCursors()
        public
    {
        address asset = address(_asset);
        address other = address(_otherAsset);
        _mockCount(10);
        MockLiquidatorTaskDependency(address(_lens)).setPopulation(other, 10);
        vm.startPrank(_liquidatorAdmin);
        _task.addAsset(asset);
        _task.addAsset(other);
        _task.setScanLimits(2, 1);
        _task.setExpiredAssetCursor(asset, 2);
        _task.setUnhealthyAssetCursor(asset, 4);
        _task.setExpiredAssetCursor(other, 6);
        _task.setUnhealthyAssetCursor(other, 8);
        _task.removeAsset(asset);
        uint256 next = _task.nextAssetIndex();
        vm.expectEmit(true, false, false, true, address(_task));
        emit IBurnerLoansLiquidatorTask.AssetAdded(asset);
        _task.addAsset(asset);
        vm.stopPrank();

        assertEq(_task.getAssets(), _two(other, asset), "Asset appends once");
        assertEq(_task.expiredAssetCursor(asset), 0, "Re-listed asset starts fresh in expiry lane");
        assertEq(
            _task.unhealthyAssetCursor(asset),
            0,
            "Re-listed asset starts fresh in health lane"
        );
        assertEq(_task.expiredAssetCursor(other), 6, "Other expiry cursor survives re-listing");
        assertEq(_task.unhealthyAssetCursor(other), 8, "Other health cursor survives re-listing");
        assertEq(_task.nextAssetIndex(), next, "Re-listing preserves the next asset");
    }

    function _expectAdditionRollback(bytes memory failure_) internal {
        bytes32 original = _registryState();
        vm.recordLogs();
        vm.expectRevert(failure_);
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        assertFalse(_task.isAssetManaged(address(_asset)), "Failed addition rolls back membership");
        assertEq(
            _registryState(),
            original,
            "Failed addition leaves registry and cursors unchanged"
        );
        assertEq(vm.getRecordedLogs().length, 0, "Failed addition emits no logs");
    }

    function _assertRegisteredAssetAdded(address caller_, bool enabled_) private {
        vm.assume(caller_ != address(0));
        if (!_roles.hasRole(caller_, ADMIN_ROLE)) _grantLiquidatorRole(ADMIN_ROLE, caller_);
        uint48 transition = _task.lastTransitionAt();
        vm.expectEmit(true, false, false, true, address(_task));
        emit IBurnerLoansLiquidatorTask.AssetAdded(address(_asset));
        vm.prank(caller_);
        _task.addAsset(address(_asset));
        assertTrue(_task.isAssetManaged(address(_asset)), "Registered asset is managed");
        assertEq(_task.getAssets(), _one(address(_asset)), "Managed registry has one entry");
        assertEq(_task.expiredAssetCursor(address(_asset)), 0, "Initial borrower cursor");
        assertEq(_task.unhealthyAssetCursor(address(_asset)), 0, "Initial borrower cursor");
        assertEq(_task.lastTransitionAt(), transition, "Adding an asset preserves lifecycle");
        assertEq(_task.isEnabled(), enabled_, "Adding an asset preserves local enablement");
    }
}
