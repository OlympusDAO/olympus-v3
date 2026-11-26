// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansLens} from "src/policies/interfaces/burnerloans/IBurnerLoansLens.sol";

// Libraries
import {BURNER_LOANS_LIQUIDATOR_ROLE, HEART_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {Actions} from "src/Kernel.sol";
import {BurnerLoansLiquidatorTask} from "src/policies/burnerloans/BurnerLoansLiquidatorTask.sol";
import {MockERC20} from "src/test/mocks/MockERC20.sol";
import {BurnerLoansLensTest} from "src/test/policies/BurnerLoansLens/BurnerLoansLensTest.sol";

/// @dev Real Core/FLOAN/Liquidate deployment, independent of the legacy task fixture.
abstract contract BurnerLoansLiquidatorTaskProgressTest is BurnerLoansLensTest {
    address internal _liquidatorHeart;

    BurnerLoansLiquidatorTask internal _task;
    MockERC20 internal _otherAsset;

    function setUp() public virtual override {
        super.setUp();
        _otherAsset = new MockERC20("Other", "OTH", 6);
        _price.setPrice(address(_otherAsset), 1e18);
        _admit(address(_otherAsset));
        _liquidatorHeart = makeAddr("liquidatorHeart");
        _grantFixtureRole(HEART_ROLE, _liquidatorHeart);
        _task = _newTask();
    }

    function _newTask() internal returns (BurnerLoansLiquidatorTask task) {
        task = new BurnerLoansLiquidatorTask(
            _kernel,
            _liquidation,
            IBurnerLoansLens(address(_lens)),
            500,
            25,
            10_000_000
        );
        _executeFixtureKernelAction(Actions.ActivatePolicy, address(task));
        _grantFixtureRole(BURNER_LOANS_LIQUIDATOR_ROLE, address(task));
        vm.prank(_fixtureAdmin);
        task.enable("");
    }

    function _mature() internal {
        vm.warp(vm.getBlockTimestamp() + 31 days);
        // Fixture time is a contemporary timestamp plus a fixed 31-day term.
        // forge-lint: disable-next-line(unsafe-typecast)
        _price.setTimestamp(uint48(vm.getBlockTimestamp()));
    }

    function _boundedScan(address asset_, uint256 start_) internal view returns (bytes memory) {
        return
            abi.encodeCall(
                IBurnerLoansLens.getUnhealthyBorrowersBoundedFor,
                (
                    address(_task),
                    asset_,
                    start_,
                    uint256(_task.maxBorrowersToCheck()),
                    uint256(_task.maxBorrowersToLiquidate())
                )
            );
    }

    function _setBothBorrowerCursors(address asset_, uint256 index_) internal {
        vm.prank(_fixtureAdmin);
        _task.setExpiredAssetCursor(asset_, index_);
        vm.prank(_fixtureAdmin);
        _task.setUnhealthyAssetCursor(asset_, index_);
    }

    function _executeAsHeart(BurnerLoansLiquidatorTask task_) internal {
        vm.prank(_liquidatorHeart);
        task_.execute();
    }
}
