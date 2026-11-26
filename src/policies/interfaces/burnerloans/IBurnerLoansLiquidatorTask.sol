// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansLens} from "src/policies/interfaces/burnerloans/IBurnerLoansLens.sol";
import {IBurnerLoansLiquidate} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidate.sol";

/// @title Burner Loans Liquidator Task Interface
/// @notice Bounded periodic scanning and liquidation.
interface IBurnerLoansLiquidatorTask {
    // ========== EVENTS ========== //

    /// @notice Emitted when an asset is added to the round-robin scan.
    /// @param asset Added collateral asset.
    event AssetAdded(address indexed asset);

    /// @notice Emitted when an asset is removed from the round-robin scan.
    /// @param asset Removed collateral asset.
    event AssetRemoved(address indexed asset);

    /// @notice Emitted when the scan and liquidation bounds change.
    /// @param maxBorrowersToCheck New borrower scan limit.
    /// @param maxBorrowersToLiquidate New borrower liquidation limit.
    event ScanLimitsSet(uint16 maxBorrowersToCheck, uint8 maxBorrowersToLiquidate);

    /// @notice Emitted when the gas forwarded to one task execution changes.
    /// @param gasLimit New task gas limit.
    event ExecutionGasLimitSet(uint32 gasLimit);

    /// @notice Emitted when governance selects the next managed asset to scan.
    /// @param index New index in the managed asset set.
    event NextAssetIndexSet(uint256 index);

    /// @notice Emitted when governance changes the selected discovery cursor or cursors.
    /// @param asset Managed collateral asset.
    /// @param cursor New offset in the active borrower list.
    /// @param selection Expired or Unhealthy cursor whose offset changed.
    event AssetCursorSet(
        address indexed asset,
        uint256 cursor,
        IBurnerLoansLens.Selection selection
    );

    /// @notice Emitted when the gas-bounded task body fails.
    /// @param reason First four bytes of the task's bounded revert data.
    event ExecutionFailed(bytes4 reason);

    /// @notice Emitted after an asset scan completes and any returned borrowers are liquidated.
    /// @param asset Scanned collateral asset.
    /// @param selection Expired or Unhealthy lane whose start and next indexes are reported.
    /// @param startIndex Expiry or unhealthy lane's cursor used at the start of its scan.
    /// @param nextIndex That lane's cursor stored after successful processing.
    /// @param liquidatedBorrowers Number of borrowers submitted for liquidation.
    event LiquidationExecuted(
        address indexed asset,
        IBurnerLoansLens.Selection selection,
        uint256 startIndex,
        uint256 nextIndex,
        uint256 liquidatedBorrowers
    );

    /// @notice Emitted when borrower scanning fails without reverting the Heart task.
    /// @param asset Collateral asset whose scan failed.
    /// @param reason Selector of the underlying error, or zero when unavailable.
    event ScanFailed(address indexed asset, bytes4 reason);

    /// @notice Emitted when a liquidation fails without reverting the Heart task.
    /// @param asset Collateral asset whose liquidation failed.
    /// @param reason Selector of the underlying error, or zero when unavailable.
    event LiquidationFailed(address indexed asset, bytes4 reason);

    /// @notice Emitted when this task lacks the protocol liquidator role for an asset.
    /// @param asset Collateral asset skipped because authority was missing.
    event LiquidatorRoleMissing(address indexed asset);

    // ========== ERRORS ========== //

    /// @notice The proposed Core is zero or does not support the required interface.
    /// @param core Invalid Core address.
    error BurnerLoansLiquidatorTask_InvalidCore(address core);

    /// @notice The configured Liquidate target is zero or lacks the required interface.
    /// @param liquidate Invalid Liquidate target.
    error BurnerLoansLiquidator_InvalidLiquidationAction(address liquidate);

    /// @notice The gas forwarded to one complete task execution is zero.
    error BurnerLoansLiquidator_InvalidExecutionGasLimit();

    /// @notice The gas-bounded task body was called by an account other than this contract.
    error BurnerLoansLiquidator_OnlySelf();

    /// @notice A scan or liquidation bound is zero, or the liquidation limit exceeds the scan limit.
    /// @param maxBorrowersToCheck Proposed borrower scan limit.
    /// @param maxBorrowersToLiquidate Proposed borrower liquidation limit.
    error BurnerLoansLiquidator_InvalidScanLimits(
        uint16 maxBorrowersToCheck,
        uint8 maxBorrowersToLiquidate
    );

    /// @notice An asset is already included in the round-robin scan.
    /// @param asset Duplicate managed asset.
    error BurnerLoansLiquidator_AssetAlreadyManaged(address asset);

    /// @notice An asset is not included in the round-robin scan.
    /// @param asset Unmanaged asset.
    error BurnerLoansLiquidator_AssetNotManaged(address asset);

    /// @notice A nonzero asset index is outside the managed asset set.
    /// @param index Requested next asset index.
    /// @param count Current number of managed assets.
    error BurnerLoansLiquidator_InvalidAssetIndex(uint256 index, uint256 count);

    /// @notice The scan helper lacks the required Lens interface or reports another Core.
    /// @param lens Invalid scan helper.
    error BurnerLoansLiquidator_InvalidLens(address lens);

    // ========== FUNCTIONS ========== //

    /// @notice Returns the Liquidate action that executes task settlements.
    /// @return action The bound Liquidate contract.
    function liquidate() external view returns (IBurnerLoansLiquidate action);

    /// @notice Adds a collateral asset to the round-robin liquidation scan.
    /// @dev The asset must already be registered in the bound Core. Registration is
    ///      independent of Core enablement and whether new originations are permitted.
    ///
    /// @dev Required revert behavior:
    ///      - For an otherwise valid add request, an unregistered asset, including zero,
    ///        must revert with BurnerLoansCore_AssetNotConfigured(asset).
    /// @param asset Collateral asset to manage.
    function addAsset(address asset) external;

    /// @notice Removes a collateral asset from the round-robin liquidation scan.
    ///
    /// @param asset Collateral asset to stop managing.
    function removeAsset(address asset) external;

    /// @notice Sets the maximum borrowers scanned and liquidated in one execution.
    /// @dev ADMIN or burner_loans_admin may configure either limit. Both must be nonzero,
    ///      and the liquidation limit must not exceed the scan limit. The input types define their maxima.
    /// @param checkLimit Maximum borrowers inspected by each discovery lane per execution.
    ///      An expiry-empty page permits a separate bounded unhealthy scan, possibly at another offset.
    /// @param liquidateLimit Maximum liquidatable borrowers settled per execution.
    function setScanLimits(uint16 checkLimit, uint8 liquidateLimit) external;

    /// @notice Sets the maximum gas forwarded to one complete task execution.
    ///
    /// @param gasLimit Maximum gas forwarded to the self-call.
    function setExecutionGasLimit(uint32 gasLimit) external;

    /// @notice Selects the next managed asset for periodic execution.
    /// @dev ADMIN and burner_loans_admin can recover traversal while locally paused.
    ///      Zero resets traversal even when no assets are managed; other values select an existing index.
    /// @param index Index in getAssets() order.
    function setNextAssetIndex(uint256 index) external;

    /// @notice Selects the next active-borrower offset for expired discovery on one asset.
    /// @dev ADMIN and burner_loans_admin can recover traversal while locally paused.
    ///      Zero resets without downstream reads; nonzero offsets are validated through Lens.
    ///      Unhealthy discovery progress is unchanged.
    /// @param asset Managed collateral asset.
    /// @param index Offset in the active borrower list.
    function setExpiredAssetCursor(address asset, uint256 index) external;

    /// @notice Selects the next active-borrower offset for unhealthy discovery on one asset.
    /// @dev ADMIN and burner_loans_admin can recover traversal while locally paused.
    ///      Zero resets without downstream reads; nonzero offsets are validated through Lens.
    ///      Expired discovery progress is unchanged.
    /// @param asset Managed collateral asset.
    /// @param index Offset in the active borrower list.
    function setUnhealthyAssetCursor(address asset, uint256 index) external;

    /// @notice Returns the maximum borrowers inspected by each discovery lane per execution.
    /// @dev Expiry and unhealthy discovery can examine different bounded pages in one visit.
    /// @return maxBorrowersToCheck_ Borrower scan limit.
    function maxBorrowersToCheck() external view returns (uint16 maxBorrowersToCheck_);

    /// @notice Returns the maximum liquidatable borrowers settled per execution.
    /// @return maxBorrowersToLiquidate_ Borrower liquidation limit.
    function maxBorrowersToLiquidate() external view returns (uint8 maxBorrowersToLiquidate_);

    /// @notice Returns the gas limit forwarded to the self-call.
    /// @return executionGasLimit_ Maximum task-body gas.
    function executionGasLimit() external view returns (uint32 executionGasLimit_);

    /// @notice Returns the index of the asset scanned by the next execution.
    /// @return nextAssetIndex_ Next managed-asset index.
    function nextAssetIndex() external view returns (uint256 nextAssetIndex_);

    /// @notice Returns the next active-borrower index used for expiry discovery.
    /// @param asset Collateral asset whose cursor is queried.
    /// @return cursor_ Next offset in the active borrower list, independent of filtered results.
    function expiredAssetCursor(address asset) external view returns (uint256 cursor_);

    /// @notice Returns the next active-borrower index used for unexpired unhealthy discovery.
    /// @param asset Collateral asset whose cursor is queried.
    /// @return cursor_ Next priced-scan offset; retained when prices or its quote are unavailable.
    function unhealthyAssetCursor(address asset) external view returns (uint256 cursor_);

    /// @notice Returns whether an asset is included in round-robin scanning.
    /// @param asset Collateral asset to query.
    /// @return isManaged_ True when the asset is managed.
    function isAssetManaged(address asset) external view returns (bool isManaged_);

    /// @notice Returns all collateral assets included in round-robin scanning.
    /// @return assets_ Managed collateral assets.
    function getAssets() external view returns (address[] memory assets_);

    /// @notice Returns the immutable scan helper used by this task.
    /// @return helper Directly bound Lens address.
    function lens() external view returns (address helper);
}
