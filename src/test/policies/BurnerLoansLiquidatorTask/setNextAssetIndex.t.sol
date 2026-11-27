// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansCoreBound} from "src/policies/interfaces/burnerloans/IBurnerLoansCoreBound.sol";
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";
import {IBurnerLoansLens} from "src/policies/interfaces/burnerloans/IBurnerLoansLens.sol";
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";
import {IPolicyAdmin} from "src/policies/interfaces/utils/IPolicyAdmin.sol";

// Libraries
import {ADMIN_ROLE, BURNER_LOANS_ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {BurnerLoansLiquidatorTaskTest} from "./BurnerLoansLiquidatorTaskTest.sol";

// Fixed registry sizes and role/lifecycle partitions are deliberate boundary fixtures.
// forge-lint: disable-start(literal-instead-of-constant,unsafe-typecast,calls-loop)
contract BurnerLoansLiquidatorTaskSetNextAssetIndexTest is BurnerLoansLiquidatorTaskTest {
    function setUp() public override {
        super.setUp();
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_asset));
        vm.prank(_liquidatorAdmin);
        _task.addAsset(address(_otherAsset));
    }

    modifier givenBorrowerProgress() {
        _mockCount(2);
        _setBothBorrowerCursors(address(_asset), 1);
        _;
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P07.
    function test_givenBrokenServices_whenPermittedCallerKeepsZeroIndex(
        address caller_,
        uint8 roleClass_
    ) public givenBorrowerProgress {
        _grantTaskAdmin(caller_, uint8(bound(roleClass_, 0, 2)));
        _breakOperationalReads();
        bytes32 original = _registryState();
        vm.recordLogs();
        vm.prank(caller_);
        _task.setNextAssetIndex(0);
        assertEq(_registryState(), original, "Index no-op preserves registry and borrower cursors");
        assertEq(vm.getRecordedLogs().length, 0, "Index no-op emits no event");
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P07.
    function test_whenZeroIndexNoOpSeededForEveryRole() public {
        uint256 checkpoint = vm.snapshotState();
        // forge-lint: disable-start(calls-loop)
        for (uint8 roleClass; roleClass < 3; ++roleClass) {
            test_givenBrokenServices_whenPermittedCallerKeepsZeroIndex(_ALICE, roleClass);
            vm.clearMockedCalls();
            assertTrue(vm.revertToState(checkpoint), "Restore role and registry");
        }
        // forge-lint: disable-end(calls-loop)
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-L02.
    function test_givenInactiveAndBrokenRoles_whenUnauthorizedCallerSetsMaxIndex_reverts(
        address caller_
    ) public {
        vm.assume(
            !_roles.hasRole(caller_, ADMIN_ROLE) &&
                !_roles.hasRole(caller_, BURNER_LOANS_ADMIN_ROLE)
        );
        _setPolicyActive(address(_task), false);
        vm.mockCallRevert(
            address(_roles),
            bytes(""),
            abi.encodeWithSelector(UnexpectedOperationalRead.selector)
        );
        _assertInactiveAssetIndexRejectedForCaller(caller_, type(uint256).max);
    }

    function _assertInactiveAssetIndexRejectedForCaller(address caller_, uint256 index_) internal {
        bytes32 original = _registryState();
        vm.recordLogs();
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
                address(_task)
            )
        );
        vm.prank(caller_);
        _task.setNextAssetIndex(index_);
        assertEq(_registryState(), original, "Inactive setter preserves registry and indices");
        assertEq(vm.getRecordedLogs().length, 0, "Inactive setter emits no event");
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P01.
    function test_givenEnabled_whenPermittedCallerChangesAssetIndex(
        address caller_,
        uint8 roleClass_,
        uint256 index_
    ) public givenBorrowerProgress {
        _assertAssetIndexChanged(caller_, roleClass_, index_, true);
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P01.
    function test_givenEnabled_whenRoleAndIndexBoundariesSeeded() public {
        uint256 checkpoint = vm.snapshotState();
        for (uint8 roleClass; roleClass < 3; ++roleClass)
            for (uint256 index; index < 2; ++index) {
                assertTrue(vm.revertToState(checkpoint), "Restore enabled asset-index fixture");
                test_givenEnabled_whenPermittedCallerChangesAssetIndex(_ALICE, roleClass, index);
            }
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P01.
    function test_givenDisabled_whenPermittedCallerChangesAssetIndex(
        address caller_,
        uint8 roleClass_,
        uint256 index_
    ) public givenBorrowerProgress givenTaskDisabled {
        _assertAssetIndexChanged(caller_, roleClass_, index_, false);
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P01.
    function test_givenDisabled_whenRoleAndIndexBoundariesSeeded() public {
        uint256 checkpoint = vm.snapshotState();
        for (uint8 roleClass; roleClass < 3; ++roleClass)
            for (uint256 index; index < 2; ++index) {
                assertTrue(vm.revertToState(checkpoint), "Restore disabled asset-index fixture");
                test_givenDisabled_whenPermittedCallerChangesAssetIndex(_ALICE, roleClass, index);
            }
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P01.
    function test_givenReEnabled_whenPermittedCallerChangesAssetIndex(
        address caller_,
        uint8 roleClass_,
        uint256 index_
    ) public givenBorrowerProgress givenTaskReEnabled {
        _assertAssetIndexChanged(caller_, roleClass_, index_, true);
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P01.
    function test_givenReEnabled_whenRoleAndIndexBoundariesSeeded() public {
        uint256 checkpoint = vm.snapshotState();
        for (uint8 roleClass; roleClass < 3; ++roleClass)
            for (uint256 index; index < 2; ++index) {
                assertTrue(vm.revertToState(checkpoint), "Restore reenabled asset-index fixture");
                test_givenReEnabled_whenPermittedCallerChangesAssetIndex(_ALICE, roleClass, index);
            }
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-A01.
    function test_whenCallerHasNeitherRole_reverts(address caller_, uint256 index_) public {
        vm.assume(
            !_roles.hasRole(caller_, ADMIN_ROLE) &&
                !_roles.hasRole(caller_, BURNER_LOANS_ADMIN_ROLE)
        );
        vm.expectRevert(IPolicyAdmin.NotAuthorised.selector);
        vm.prank(caller_);
        _task.setNextAssetIndex(index_);
        assertEq(_task.nextAssetIndex(), 0, "Unauthorized call preserves traversal");
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-I01.
    function test_whenIndexOutsideManagedSet_reverts(uint256 index_) public {
        index_ = bound(index_, 2, type(uint256).max);
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidAssetIndex.selector,
                index_,
                uint256(2)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(index_);
        assertEq(_task.nextAssetIndex(), 0, "Rejected index preserves traversal");
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-I02.
    function test_givenEmptyRegistry_whenNonzeroIndexSet_reverts(uint256 index_) public {
        vm.prank(_liquidatorAdmin);
        _task.removeAsset(address(_asset));
        vm.prank(_liquidatorAdmin);
        _task.removeAsset(address(_otherAsset));
        index_ = bound(index_, 1, type(uint256).max);
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidAssetIndex.selector,
                index_,
                uint256(0)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(index_);
        assertEq(_task.nextAssetIndex(), 0, "Empty registry preserves zero traversal");
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-I01, BLLIQTASK-ASSET-INDEX-I02.
    function test_whenInvalidIndexBoundariesSeeded_reverts() public {
        test_whenIndexOutsideManagedSet_reverts(2);
        test_whenIndexOutsideManagedSet_reverts(type(uint256).max);
        uint256 checkpoint = vm.snapshotState();
        test_givenEmptyRegistry_whenNonzeroIndexSet_reverts(1);
        assertTrue(vm.revertToState(checkpoint), "Restore empty-registry boundary setup");
        test_givenEmptyRegistry_whenNonzeroIndexSet_reverts(type(uint256).max);
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-I03.
    function test_givenSingleAsset_whenIndexEqualsCount_reverts() public {
        vm.prank(_liquidatorAdmin);
        _task.removeAsset(address(_otherAsset));
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansLiquidatorTask.BurnerLoansLiquidator_InvalidAssetIndex.selector,
                uint256(1),
                uint256(1)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(1);
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P02.
    function test_givenEmptyRegistry_whenReset_thenEventFreeNoOp() public {
        vm.prank(_liquidatorAdmin);
        _task.removeAsset(address(_asset));
        vm.prank(_liquidatorAdmin);
        _task.removeAsset(address(_otherAsset));
        vm.recordLogs();
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(0);
        assertEq(vm.getRecordedLogs().length, 0, "Empty reset is an event-free no-op");
        assertEq(_task.nextAssetIndex(), 0, "Empty registry remains at zero");
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P03.
    function test_whenIndexUnchanged_thenEventFreeNoOp() public {
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(1);
        vm.recordLogs();
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(1);
        assertEq(vm.getRecordedLogs().length, 0, "Unchanged cursor emits no setter event");
        assertEq(_task.nextAssetIndex(), 1, "Unchanged cursor remains exact");
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P04.
    function test_givenDownstreamUnavailable_whenReset_thenNoDownstreamReads() public {
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(1);
        vm.mockCallRevert(
            address(_liquidation),
            abi.encodeCall(IBurnerLoansCoreBound.core, ()),
            hex"aabbccdd"
        );
        vm.expectCall(
            address(_lens),
            abi.encodeWithSelector(IBurnerLoansLens.getUnhealthyBorrowersBoundedFor.selector),
            uint64(0)
        );
        vm.expectEmit(false, false, false, true, address(_task));
        emit IBurnerLoansLiquidatorTask.NextAssetIndexSet(0);
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(0);
        assertEq(
            _task.nextAssetIndex(),
            0,
            "Zero reset works with unavailable downstream metadata"
        );
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-L01.
    function test_givenInactiveEnabledTask_whenAssetIndexSet_reverts(uint256 index_) public {
        _assertInactiveAssetIndexRejected(index_);
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-L01.
    function test_givenInactiveDisabledTask_whenAssetIndexSet_reverts(
        uint256 index_
    ) public givenTaskDisabled {
        _assertInactiveAssetIndexRejected(index_);
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-L01.
    function test_whenInactiveLifecycleAndIndexBoundariesSeeded_reverts() public {
        uint256 checkpoint = vm.snapshotState();
        for (uint256 index; index < 2; ++index) {
            assertTrue(vm.revertToState(checkpoint), "Restore inactive enabled fixture");
            test_givenInactiveEnabledTask_whenAssetIndexSet_reverts(index);
            assertTrue(vm.revertToState(checkpoint), "Restore inactive disabled fixture");
            test_givenInactiveDisabledTask_whenAssetIndexSet_reverts(index);
        }
    }

    // Scenarios: BLLIQTASK-ASSET-INDEX-P05.
    function test_whenSecondAssetSelected_thenNextExecutionScansIt() public {
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(1);
        vm.expectCall(address(_lens), _boundedScan(address(_otherAsset), 0), uint64(1));
        _executeAsHeart(_task);
        assertEq(_task.nextAssetIndex(), 0, "Selected last asset wraps to first");
    }

    function _assertAssetIndexChanged(
        address caller_,
        uint8 roleClass_,
        uint256 index_,
        bool enabled_
    ) private {
        roleClass_ = uint8(bound(roleClass_, 0, 2));
        index_ = bound(index_, 0, 1);
        _grantTaskAdmin(caller_, roleClass_);
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(1 - index_);
        uint48 transition = _task.lastTransitionAt();
        address[] memory assets = _task.getAssets();
        vm.expectEmit(false, false, false, true, address(_task));
        emit IBurnerLoansLiquidatorTask.NextAssetIndexSet(index_);
        vm.prank(caller_);
        _task.setNextAssetIndex(index_);
        assertEq(_task.nextAssetIndex(), index_, "Exact requested asset index stored");
        assertEq(_task.getAssets(), assets, "Recovery preserves asset membership/order");
        assertEq(
            _task.expiredAssetCursor(address(_asset)),
            1,
            "A nonzero borrower cursor unchanged"
        );
        assertEq(
            _task.unhealthyAssetCursor(address(_asset)),
            1,
            "A nonzero borrower cursor unchanged"
        );
        assertEq(_task.expiredAssetCursor(address(_otherAsset)), 0, "B borrower cursor unchanged");
        assertEq(
            _task.unhealthyAssetCursor(address(_otherAsset)),
            0,
            "B borrower cursor unchanged"
        );
        assertEq(_task.lastTransitionAt(), transition, "Recovery preserves transition timestamp");
        assertEq(_task.isEnabled(), enabled_, "Recovery preserves local lifecycle");
        assertEq(_task.maxBorrowersToCheck(), 500, "Recovery preserves scan limit");
        assertEq(_task.maxBorrowersToLiquidate(), 25, "Recovery preserves batch limit");
        assertEq(_task.executionGasLimit(), 10_000_000, "Recovery preserves gas limit");
    }

    function _assertInactiveAssetIndexRejected(uint256 index_) private {
        index_ = bound(index_, 0, 1);
        _setPolicyActive(address(_task), false);
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansErrors.BurnerLoans_PolicyNotActive.selector,
                address(_task)
            )
        );
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(index_);
        assertEq(_task.nextAssetIndex(), 0, "Inactive recovery preserves traversal");
        _setPolicyActive(address(_task), true);
        vm.prank(_liquidatorAdmin);
        _task.setNextAssetIndex(1);
        assertEq(_task.nextAssetIndex(), 1, "Recovery works after Kernel reactivation");
    }
}
// forge-lint: disable-end(literal-instead-of-constant,unsafe-typecast,calls-loop)
