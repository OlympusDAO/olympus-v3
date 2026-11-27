// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";

// Libraries
import {ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";
import {MockLiquidatorTaskDependency} from "./fixtures/MockLiquidatorTaskDependency.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";

contract BurnerLoansLiquidatorTaskRemoveAssetTest is BurnerLoansLiquidatorTaskTest {
    // Scenarios: BLLIQTASK-REMOVE-ASSET-I01.
    function test_whenAbsentAssetRemoved_reverts(address asset_) public {
        _expectRemovalRevert(_liquidatorAdmin, asset_, _assetNotManaged(asset_));
    }

    // Scenarios: BLLIQTASK-REMOVE-ASSET-I01.
    function test_whenZeroAssetRemoved_reverts() public {
        test_whenAbsentAssetRemoved_reverts(address(0));
    }

    // Scenarios: BLLIQTASK-REMOVE-ASSET-A01.
    function test_whenUnauthorizedCallerRemovesAnyAsset_reverts(
        address caller_,
        address asset_
    ) public {
        vm.assume(!_roles.hasRole(caller_, ADMIN_ROLE));
        _expectRemovalRevert(
            caller_,
            asset_,
            abi.encodeWithSelector(ROLESv1.ROLES_RequireRole.selector, ADMIN_ROLE)
        );
    }

    // Scenarios: BLLIQTASK-REMOVE-ASSET-A01.
    function test_whenUnauthorizedCallerClassesSeeded_reverts() public {
        _grantTaskAdmin(_BOB, 1);
        test_whenUnauthorizedCallerRemovesAnyAsset_reverts(_BOB, address(_asset));
        test_whenUnauthorizedCallerRemovesAnyAsset_reverts(_liquidatorHeart, address(_asset));
        test_whenUnauthorizedCallerRemovesAnyAsset_reverts(address(0), address(0));
    }

    // Scenarios: BLLIQTASK-REMOVE-ASSET-P01, BLLIQTASK-REMOVE-ASSET-P05.
    function test_whenSoleAssetRemovedInAnyLocalState(address caller_, uint8 localState_) public {
        _ensureAdmin(caller_);
        _prepareSoleAssetRemoval(uint8(bound(localState_, 0, 2)));
        _expectNoOperationalDependencyCalls();
        _assertSoleAssetRemoved(caller_);
    }

    // Scenarios: BLLIQTASK-REMOVE-ASSET-P01, BLLIQTASK-REMOVE-ASSET-P05.
    function test_whenRemovalLifecycleStatesSeeded() public {
        _ensureAdmin(_ALICE);
        uint256 checkpoint = vm.snapshotState();
        _prepareSoleAssetRemoval(0);
        _assertSoleAssetRemoved(_ALICE);
        vm.clearMockedCalls();
        assertTrue(vm.revertToState(checkpoint), "Restore disabled case");
        _prepareSoleAssetRemoval(1);
        _assertSoleAssetRemoved(_ALICE);
        vm.clearMockedCalls();
        assertTrue(vm.revertToStateAndDelete(checkpoint), "Restore re-enabled case");
        _prepareSoleAssetRemoval(2);
        _assertSoleAssetRemoved(_ALICE);
    }

    // Scenarios: BLLIQTASK-REMOVE-ASSET-P02.
    function test_givenInactiveTask_whenAdminRemovesAsset_reverts(
        address caller_,
        bool enabled_
    ) public {
        _ensureAdmin(caller_);
        _addAssetWithCursors(address(_asset));
        _setTaskEnabled(enabled_);
        _setPolicyActive(address(_task), false);
        _expectNoOperationalDependencyCalls();
        _breakRoleReads();
        _breakOperationalReads();
        _expectRemovalRevert(
            caller_,
            address(_asset),
            abi.encodeWithSelector(
                IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
                address(_task)
            )
        );
        vm.clearMockedCalls();
        _setPolicyActive(address(_task), true);
        _assertAssetRemoved(caller_, address(_asset), 0);
        assertEq(_task.getAssets().length, 0, "Removal succeeds after Kernel reactivation");
        assertEq(_task.isEnabled(), enabled_, "Reactivation and removal preserve local enablement");
    }

    // Scenarios: BLLIQTASK-REMOVE-ASSET-P03.
    function test_givenNextIndexStillInRange_whenAssetRemoved_thenIndexAndOtherCursorsSurvive(
        address caller_,
        uint8 next_,
        uint8 removedPosition_
    ) public {
        _ensureAdmin(caller_);
        uint256 next = bound(next_, 0, 1);
        uint256 removedPosition = bound(removedPosition_, 0, 2);
        _checkThreeAssetRemoval(caller_, next, removedPosition);
    }

    // Scenarios: BLLIQTASK-REMOVE-ASSET-P03.
    function test_whenEachRemovalPositionSeeded_thenNextIndexAndOtherCursorsSurvive() public {
        uint256 checkpoint = vm.snapshotState();
        _checkThreeAssetRemoval(_liquidatorAdmin, 0, 0);
        assertTrue(vm.revertToState(checkpoint), "Restore before removing the middle asset");
        _checkThreeAssetRemoval(_liquidatorAdmin, 1, 1);
        assertTrue(vm.revertToStateAndDelete(checkpoint), "Restore before removing the last asset");
        _checkThreeAssetRemoval(_liquidatorAdmin, 1, 2);
    }

    function _checkThreeAssetRemoval(
        address caller_,
        uint256 next_,
        uint256 removedPosition_
    ) private {
        address third = makeAddr("third removable asset");
        address[3] memory assets = [address(_asset), address(_otherAsset), third];
        _core.setAssetRegistered(third, true);
        _addAssetWithCursors(assets[0], 2, 4);
        _addAssetWithCursors(assets[1], 3, 5);
        _addAssetWithCursors(assets[2], 4, 6);
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(next_);
        _assertAssetRemoved(caller_, assets[removedPosition_], next_);
        assertEq(
            _task.getAssets(),
            _two(
                removedPosition_ == 0 ? third : assets[0],
                removedPosition_ == 1 ? third : assets[1]
            ),
            "The last asset fills a gap when a preceding asset is removed"
        );
        for (uint256 i; i < assets.length; ++i) {
            if (i == removedPosition_) continue;
            assertEq(
                _task.expiredAssetCursor(assets[i]),
                2 + i,
                "Surviving expiry cursor is unchanged"
            );
            assertEq(
                _task.unhealthyAssetCursor(assets[i]),
                4 + i,
                "Surviving health cursor is unchanged"
            );
        }
    }

    // Scenarios: BLLIQTASK-REMOVE-ASSET-P04.
    function test_givenNextIndexFallsOutOfRange_whenAssetRemoved_thenWraps(
        address caller_,
        bool removePending_
    ) public {
        _ensureAdmin(caller_);
        _addAssetWithCursors(address(_asset));
        _addAssetWithCursors(address(_otherAsset));
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(1);
        address removed = removePending_ ? address(_otherAsset) : address(_asset);
        address remaining = removePending_ ? address(_asset) : address(_otherAsset);
        _assertAssetRemoved(caller_, removed, 0);
        assertEq(_task.getAssets(), _one(remaining), "Only the selected asset leaves the set");
        _assertSavedCursors(remaining);
    }

    // Scenarios: BLLIQTASK-REMOVE-ASSET-P06.
    function test_whenAssetRemovedTwice_thenSecondCallReverts(address caller_) public {
        _ensureAdmin(caller_);
        _addAssetWithCursors(address(_asset));
        _assertAssetRemoved(caller_, address(_asset), 0);
        _expectRemovalRevert(caller_, address(_asset), _assetNotManaged(address(_asset)));
    }

    function _prepareSoleAssetRemoval(uint8 localState_) private {
        if (localState_ != 0) _setTaskEnabled(false);
        if (localState_ == 2) {
            vm.prank(_liquidatorAdmin);
            _task.reEnable();
        }
        _addAssetWithCursors(address(_asset));
    }

    function _assertSoleAssetRemoved(address caller_) private {
        _breakOperationalReads();
        _assertAssetRemoved(caller_, address(_asset), 0);
        assertEq(_task.getAssets().length, 0, "Registry is empty after removing its sole asset");
    }

    function _expectNoOperationalDependencyCalls() private {
        vm.expectCall(address(_core), bytes(""), uint64(0));
        vm.expectCall(address(_liquidation), bytes(""), uint64(0));
        vm.expectCall(address(_lens), bytes(""), uint64(0));
    }

    function _addAssetWithCursors(address asset_) internal {
        _addAssetWithCursors(asset_, 2, 4);
    }

    function _addAssetWithCursors(address asset_, uint256 expired_, uint256 unhealthy_) private {
        MockLiquidatorTaskDependency(address(_lens)).setPopulation(asset_, 10);
        vm.startPrank(_liquidatorAdmin);
        _task.addAsset(asset_);
        _task.setScanLimits(2, 1);
        _task.setExpiredAssetCursor(asset_, expired_);
        _task.setUnhealthyAssetCursor(asset_, unhealthy_);
        vm.stopPrank();
    }

    function _assertSavedCursors(address asset_) internal view {
        assertEq(_task.expiredAssetCursor(asset_), 2, "Remaining expiry cursor survives removal");
        assertEq(_task.unhealthyAssetCursor(asset_), 4, "Remaining health cursor survives removal");
    }

    function _ensureAdmin(address caller_) internal {
        vm.assume(caller_ != address(0));
        if (!_roles.hasRole(caller_, ADMIN_ROLE)) _grantLiquidatorRole(ADMIN_ROLE, caller_);
    }

    function _assertAssetRemoved(address caller_, address asset_, uint256 expectedNext_) internal {
        uint48 transition = _task.lastTransitionAt();
        vm.expectEmit(true, false, false, true, address(_task));
        emit IBurnerLoansLiquidatorTask.AssetRemoved(asset_);
        vm.recordLogs();
        vm.prank(caller_);
        _task.removeAsset(asset_);
        assertFalse(_task.isAssetManaged(asset_), "Asset leaves the managed set");
        assertEq(
            _task.nextAssetIndex(),
            expectedNext_,
            "Next asset index stays within the registry"
        );
        assertEq(_task.expiredAssetCursor(asset_), 0, "Only removed expiry cursor clears");
        assertEq(_task.unhealthyAssetCursor(asset_), 0, "Only removed health cursor clears");
        assertEq(_task.lastTransitionAt(), transition, "Removal preserves lifecycle timestamp");
        assertEq(vm.getRecordedLogs().length, 1, "Removal emits only AssetRemoved");
    }

    function _expectRemovalRevert(address caller_, address asset_, bytes memory failure_) internal {
        bytes32 registry = _registryState();
        vm.recordLogs();
        vm.expectRevert(failure_);
        vm.prank(caller_);
        _task.removeAsset(asset_);
        assertEq(_registryState(), registry, "Rejected removal preserves registry and cursors");
        assertEq(vm.getRecordedLogs().length, 0, "Rejected removal emits no logs");
    }

    function _assetNotManaged(address asset_) internal pure returns (bytes memory) {
        return
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_AssetNotManaged.selector,
                asset_
            );
    }

    // Scenarios: BLLIQTASK-REMOVE-ASSET-P07.
    function test_givenUnequalCursors_whenAssetRemoved_thenBothCursorsAreCleared() public {
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        _mockCount(10);
        vm.prank(_liquidatorAdmin);
        _task.setScanLimits(2, 1);
        vm.prank(_liquidatorAdmin);
        _task.setExpiredAssetCursor(address(_asset), 2);
        vm.prank(_liquidatorAdmin);
        _task.setUnhealthyAssetCursor(address(_asset), 8);
        assertEq(_task.expiredAssetCursor(address(_asset)), 2, "Independent expiry setup offset");
        assertEq(
            _task.unhealthyAssetCursor(address(_asset)),
            8,
            "Independent unhealthy setup offset"
        );
        vm.prank(_liquidatorAdmin);
        _task.removeAsset(address(_asset));
        assertEq(_task.expiredAssetCursor(address(_asset)), 0, "Removal clears expiry progress");
        assertEq(
            _task.unhealthyAssetCursor(address(_asset)),
            0,
            "Removal clears unhealthy progress"
        );
        assertFalse(
            _task.isAssetManaged(address(_asset)),
            "Removed asset leaves both discovery lanes"
        );
    }

    function test_givenManagedAssetAndAdmin_removesAsset() public {
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        vm.prank(_liquidatorAdmin);
        _task.removeAsset(address(_asset));

        assertFalse(_task.isAssetManaged(address(_asset)), "asset removed");
        assertEq(_task.getAssets().length, 0, "managed asset count");
    }

    function test_givenMissingAsset_reverts() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_AssetNotManaged.selector,
                address(_asset)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.removeAsset(address(_asset));
    }

    function test_givenUnauthorizedCaller_reverts(address caller_) public {
        vm.assume(!_roles.hasRole(caller_, ADMIN_ROLE));
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));

        vm.prank(caller_);
        vm.expectRevert(abi.encodeWithSelector(ROLESv1.ROLES_RequireRole.selector, ADMIN_ROLE));
        _task.removeAsset(address(_asset));
    }

    function test_givenDisabled_givenManagedAsset_removesAsset() public {
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        vm.prank(_liquidatorAdmin);
        _task.disable("");

        vm.prank(_liquidatorAdmin);
        _task.removeAsset(address(_asset));

        assertFalse(_task.isAssetManaged(address(_asset)), "asset removed while disabled");
    }
}
