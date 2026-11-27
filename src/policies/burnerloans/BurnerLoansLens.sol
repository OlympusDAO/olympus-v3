// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity >=0.8.24;

// Interfaces
import {IVersioned} from "src/interfaces/IVersioned.sol";
import {IFLOANv1} from "src/modules/FLOAN/IFLOAN.v1.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansCoreBound} from "src/policies/interfaces/burnerloans/IBurnerLoansCoreBound.sol";
import {IBurnerLoansInventory} from "src/policies/interfaces/burnerloans/IBurnerLoansInventory.sol";
import {IBurnerLoansLens} from "src/policies/interfaces/burnerloans/IBurnerLoansLens.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";
import {IDepositManager} from "src/policies/interfaces/deposits/IDepositManager.sol";

// Libraries
import {ERC165Checker} from "@openzeppelin-5.7.0/utils/introspection/ERC165Checker.sol";
import {Math} from "@openzeppelin-5.7.0/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {PolicyDependency} from "src/libraries/PolicyDependency.sol";
import {LoanCustody} from "src/policies/burnerloans/libraries/LoanCustody.sol";
import {LoanMarket} from "src/policies/burnerloans/libraries/LoanMarket.sol";
import {LoanMath} from "src/policies/burnerloans/libraries/LoanMath.sol";
import {LoanPositions} from "src/policies/burnerloans/libraries/LoanPositions.sol";
import {BURNER_LOANS_LIQUIDATOR_ROLE, HEART_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {ERC165} from "@openzeppelin-5.7.0/utils/introspection/ERC165.sol";
import {Policy, toKeycode} from "src/Kernel.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";

/// @notice Read-only views and bounded scanning. Every economic quote uses Core's currently selected Risk.
contract BurnerLoansLens is ERC165, IBurnerLoansLens, IVersioned, IBurnerLoansCoreBound {
    struct Scan {
        address[] borrowers;
        uint256 cursor;
        uint256 debt;
        uint256 collateral;
    }

    uint256 private constant _WAD = 1e18;

    /// @notice Permanent accounting and dependency read boundary.
    IBurnerLoansCore internal immutable _CORE;

    /// @notice Binds deployment dependencies and initializes the local contract state.
    /// @dev Reverts if:
    ///      - Core does not support the required IBurnerLoansCore ERC165 interface.
    /// @param core_ Permanent accounting and DepositManager operator contract.
    constructor(address core_) {
        if (!ERC165Checker.supportsInterface(core_, type(IBurnerLoansCore).interfaceId))
            revert IBurnerLoansCoreBound.BurnerLoansAction_InvalidCore(core_);
        _CORE = IBurnerLoansCore(core_);
    }

    /// @inheritdoc IBurnerLoansCoreBound
    function core() external view override returns (address) {
        return address(_CORE);
    }

    /// @notice Returns the selected typed Risk implementation.
    /// @dev Reads without state changes; errors from dependency views propagate.
    /// @return IBurnerLoansRisk Currently selected Risk implementation.
    function _risk() private view returns (IBurnerLoansRisk) {
        return IBurnerLoansRisk(_CORE.risk());
    }

    /// @notice Returns Core's permanent DepositManager binding.
    /// @dev Reads without state changes; errors from dependency views propagate.
    /// @return IDepositManager Permanent DepositManager.
    function _depositManager() private view returns (IDepositManager) {
        return IDepositManager(_CORE.depositManager());
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reads without state changes; errors from dependency views propagate.
    function getPosition(
        address asset_,
        address borrower_
    ) external view override returns (IBurnerLoansCore.Position memory) {
        (, , IFLOANv1.Position memory p) = LoanPositions.forCore(_CORE, asset_, borrower_);
        return
            IBurnerLoansCore.Position({
                depositedCollateral: p.collateral,
                debtOhm: p.principalDue,
                maturity: p.maturity,
                lastBorrowBlock: p.lastBorrowBlock
            });
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reads without state changes; errors from dependency views propagate.
    function getActiveBorrowers(address asset_) external view override returns (address[] memory) {
        return IFLOANv1(_CORE.floan()).getActiveBorrowers(_CORE.marketId(asset_));
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts if:
    ///      - The asset is unregistered.
    ///      - A required FLOAN read fails.
    ///
    /// @dev Core lifecycle does not gate this view.
    function getActiveBorrowerCount(address asset_) external view override returns (uint256) {
        return IFLOANv1(_CORE.floan()).getActiveBorrowerCount(_CORE.marketId(asset_));
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reads without state changes; errors from dependency views propagate.
    function assetActiveDebtOhm(address asset_) public view override returns (uint256) {
        return IFLOANv1(_CORE.floan()).getMarketPrincipalDue(_CORE.marketId(asset_));
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts if:
    ///      - The asset, market, or FLOAN position cannot be read.
    ///      - Core or Inventory is unavailable for a candidate with borrow headroom.
    ///      - The Risk snapshot or debt limit calculation fails.
    function maxBorrow(address asset_, address borrower_) external view returns (uint128) {
        (uint32 market, IBurnerLoansCore.AssetConfig memory cfg, ) = LoanMarket.configuration(
            _CORE,
            asset_
        );
        if (!cfg.originationsEnabled) return 0;
        IFLOANv1.Position memory position;
        uint256 capacity;
        {
            IFLOANv1 floan = IFLOANv1(_CORE.floan());
            position = LoanPositions.getOrEmpty(floan, market, borrower_);
            if (
                position.collateral == 0 ||
                // forge-lint: disable-next-line(block-timestamp)
                (position.principalDue != 0 && block.timestamp >= position.maturity)
            ) return 0;
            capacity = Math.saturatingSub(cfg.debtCap, floan.getMarketPrincipalDue(market));
            if (capacity == 0) return 0;
        }
        address inventory = _CORE.inventory();
        address kernel = _requireCoreOperational();
        PolicyDependency.requireActiveAndEnabled(inventory, kernel);
        // Both caps use raw OHM. Inventory also limits its cap headroom to idle OHM and mint approval.
        capacity = Math.min(capacity, IBurnerLoansInventory(inventory).availableCapacity());
        // FLOAN's uint128 draw counter keeps accumulating after partial repayments.
        if (position.principalDue != 0)
            capacity = Math.min(capacity, type(uint128).max - position.principalDrawn);
        if (capacity == 0) return 0;
        IBurnerLoansRisk evaluator = _risk();
        uint256 healthyPrincipal = evaluator.maxTotalPrincipalForCollateral(
            evaluator.snapshot(asset_),
            market,
            position.collateral,
            // Market headroom plus this position's existing debt cannot exceed the uint128 cap.
            SafeCast.toUint128(position.principalDue + capacity)
        );
        return SafeCast.toUint128(Math.saturatingSub(healthyPrincipal, position.principalDue));
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts if:
    ///      - The asset, market, or FLOAN position cannot be read.
    ///      - A debt-bearing position requires an unavailable Risk quote.
    function maxWithdraw(address asset_, address borrower_) external view returns (uint128) {
        (, , IFLOANv1.Position memory position) = LoanPositions.forCore(_CORE, asset_, borrower_);
        if (position.collateral == 0 || position.principalDue == 0) return position.collateral;
        (, IBurnerLoansCore.AssetConfig memory cfg, ) = LoanMarket.configuration(_CORE, asset_);
        IBurnerLoansRisk evaluator = _risk();
        IBurnerLoansRisk.PriceSnapshot memory prices = evaluator.snapshot(asset_);
        uint256 required = LoanMath.requiredCollateralAsset(
            evaluator.requiredCollateralValue(prices, position.marketId, position.principalDue),
            prices.collateralUsdPrice,
            cfg.collateralDecimals
        );
        return SafeCast.toUint128(Math.saturatingSub(position.collateral, required));
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts if:
    ///      - The asset, market, or FLOAN position cannot be read.
    ///      - An otherwise eligible position encounters unavailable Core or an invalid Risk
    ///        snapshot or health quote.
    function maxExtensions(
        address asset_,
        address borrower_
    ) external view returns (uint16 terms, uint48 expiry) {
        (uint32 market, IBurnerLoansCore.AssetConfig memory cfg, ) = LoanMarket.configuration(
            _CORE,
            asset_
        );
        if (!cfg.originationsEnabled) return (0, 0);
        IFLOANv1.Position memory position = LoanPositions.getOrEmpty(
            IFLOANv1(_CORE.floan()),
            market,
            borrower_
        );
        if (position.principalDue == 0) return (0, 0);
        // The rolling horizon and term length are both in seconds.
        uint256 now_ = block.timestamp;
        uint256 horizon = LoanMath.latestMaturity(now_, cfg.maxMaturityHorizon);
        if (horizon <= position.maturity) return (0, 0);
        terms = SafeCast.toUint16(
            Math.min((horizon - position.maturity) / cfg.termLength, type(uint16).max)
        );
        expiry = SafeCast.toUint48(
            LoanMath.extendedMaturity(position.maturity, cfg.termLength, terms)
        );
        // Matches Debt's strict future-maturity check using chain time.
        // forge-lint: disable-next-line(block-timestamp)
        if (terms == 0 || expiry <= now_) return (0, 0);
        _requireCoreOperational();
        IBurnerLoansRisk evaluator = _risk();
        if (
            evaluator.health(
                evaluator.snapshot(asset_),
                position.marketId,
                position.collateral,
                position.principalDue
            ) < _WAD
        ) return (0, 0);
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts if:
    ///      - The asset, market, or FLOAN position cannot be read.
    ///      - The price snapshot or collateral requirement for a debt-bearing position fails.
    function liquidationPrice(address asset_, address borrower_) external view returns (uint256) {
        (, , IFLOANv1.Position memory position) = LoanPositions.forCore(_CORE, asset_, borrower_);
        if (position.principalDue == 0 || position.collateral == 0) return 0;
        (, IBurnerLoansCore.AssetConfig memory cfg, ) = LoanMarket.configuration(_CORE, asset_);
        IBurnerLoansRisk evaluator = _risk();
        IBurnerLoansRisk.PriceSnapshot memory prices = evaluator.snapshot(asset_);
        uint256 requiredUsd = evaluator.requiredCollateralValue(
            prices,
            position.marketId,
            position.principalDue
        );
        // Convert required USD to the least whole oracle tick per full collateral token that
        // satisfies health. Both oracle prices use the same scale, so their ratio is WAD.
        uint256 minCollateralPrice = Math.mulDiv(
            requiredUsd,
            LoanMath.scale(cfg.collateralDecimals),
            position.collateral,
            Math.Rounding.Ceil
        );
        return Math.mulDiv(prices.ohmUsdPrice, _WAD, minCollateralPrice);
    }

    /// @dev Returns Core's current Kernel after checking its authoritative lifecycle.
    function _requireCoreOperational() private view returns (address kernel) {
        kernel = address(Policy(address(_CORE)).kernel());
        PolicyDependency.requireActiveAndEnabled(address(_CORE), kernel);
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reads without state changes; errors from dependency views propagate.
    function positionHealthFactor(
        address asset_,
        uint256 collateral_,
        uint256 debt_
    ) public view override returns (uint256) {
        if (debt_ == 0) return type(uint256).max;
        IBurnerLoansRisk evaluator = _risk();
        return
            evaluator.health(
                evaluator.snapshot(asset_),
                _CORE.marketId(asset_),
                collateral_,
                debt_
            );
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts if:
    ///      - The asset or its FLOAN position cannot be read.
    ///      - An unexpired debt position requires unavailable prices or health evaluation.
    function isLiquidatable(
        address asset_,
        address borrower_
    ) external view override returns (bool) {
        (, , IFLOANv1.Position memory p) = LoanPositions.forCore(_CORE, asset_, borrower_);
        if (p.principalDue == 0) return false;
        // Expiry equality is an intentional protocol deadline.
        // forge-lint: disable-next-line(block-timestamp)
        if (block.timestamp >= p.maturity) return true;
        return positionHealthFactor(asset_, p.collateral, p.principalDue) < _WAD;
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts if:
    ///      - The collateral asset is not registered by Burner Loans.
    ///      Reads without state changes; errors from dependency views propagate.
    function getAssetCollateralStatus(
        address asset_
    ) public view override returns (IBurnerLoansCore.AssetCollateralStatus memory) {
        if (!_CORE.isAssetRegistered(asset_))
            revert IBurnerLoansCore.BurnerLoansCore_AssetNotConfigured(asset_);
        return LoanCustody.getAssetCollateralStatus(_depositManager(), asset_, address(_CORE));
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts if:
    ///      - The asset is unregistered or the start is out of range.
    ///      - FLOAN, Risk, or custody cannot supply the data needed for the scan and reward.
    function getLiquidatableBorrowers(
        address asset_,
        uint256 start_,
        uint256 count_
    ) external view override returns (address[] memory, uint256, uint256) {
        return getLiquidatableBorrowersFor(msg.sender, asset_, start_, count_);
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts if:
    ///      - The asset is unregistered or the start is out of range.
    ///      - FLOAN, Risk, or custody cannot supply the data needed for the scan and reward.
    function getLiquidatableBorrowersFor(
        address actor_,
        address asset_,
        uint256 start_,
        uint256 count_
    ) public view override returns (address[] memory, uint256, uint256) {
        Scan memory scan = _scan(asset_, start_, count_, type(uint256).max, Selection.All);
        return (scan.borrowers, scan.cursor, _scanReward(asset_, actor_, scan));
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts if:
    ///      - The asset is unregistered.
    ///      - The scan start is invalid.
    ///
    /// @dev These checks precede zero-limit shortcuts. Scan work and selected results are bounded independently;
    ///      scanning stops at the result cap without dropping eligible borrowers from a larger page.
    function getLiquidatableBorrowersBoundedFor(
        address actor_,
        address asset_,
        uint256 start_,
        uint256 count_,
        uint256 maxResults_
    ) external view override returns (address[] memory, uint256, uint256) {
        Scan memory scan = _scan(asset_, start_, count_, maxResults_, Selection.All);
        return (scan.borrowers, scan.cursor, _scanReward(asset_, actor_, scan));
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts if the asset/start is invalid, a FLOAN read or custody/reward quote fails,
    ///      or prices needed by the reward calculation are unavailable. Asset/start checks precede
    ///      zero-limit shortcuts. Core lifecycle does not gate this view; execution retains its own admission.
    function getExpiredBorrowersBoundedFor(
        address actor_,
        address asset_,
        uint256 start_,
        uint256 count_,
        uint256 maxResults_
    ) external view override returns (address[] memory, uint256, uint256) {
        Scan memory scan = _scan(asset_, start_, count_, maxResults_, Selection.Expired);
        return (scan.borrowers, scan.cursor, _scanReward(asset_, actor_, scan));
    }

    /// @inheritdoc IBurnerLoansLens
    /// @dev Reverts for invalid asset/start, failed FLOAN reads, unavailable Risk snapshot/health,
    ///      or failed custody/reward quotes. Asset/start validation precedes zero-limit shortcuts.
    ///      Nonempty scan work acquires a priced snapshot even for an all-expired page.
    ///      Core lifecycle does not gate this view; expired debt is never selected or health-evaluated.
    function getUnhealthyBorrowersBoundedFor(
        address actor_,
        address asset_,
        uint256 start_,
        uint256 count_,
        uint256 maxResults_
    ) external view override returns (address[] memory, uint256, uint256) {
        Scan memory scan = _scan(asset_, start_, count_, maxResults_, Selection.Unhealthy);
        return (scan.borrowers, scan.cursor, _scanReward(asset_, actor_, scan));
    }

    /// @notice Quotes the keeper reward for the selected scan results.
    /// @dev Reads without state changes; errors from dependency views propagate.
    /// @param asset_ Underlying collateral token identifying the market.
    /// @param actor_ Keeper identity used to select protocol-caller rewards.
    /// @param scan_ Bounded borrower scan with cursor and aggregate collateral/principal.
    /// @return uint256 Keeper reward estimate in output-token units.
    function _scanReward(
        address asset_,
        address actor_,
        Scan memory scan_
    ) private view returns (uint256) {
        if (scan_.borrowers.length == 0) return 0;
        // Quote one redemption and one reward for the selected batch, matching Core's aggregate
        // settlement. Per-borrower reward rounding or caps would produce a different result.
        (uint32 market, IBurnerLoansCore.AssetConfig memory cfg, ) = LoanMarket.configuration(
            _CORE,
            asset_
        );
        (, uint256 output) = LoanCustody.previewWithdrawAmount(
            _depositManager(),
            asset_,
            scan_.collateral,
            cfg.withdrawAsShares
        );
        ROLESv1 roles = ROLESv1(
            address(Policy(address(_CORE)).kernel().getModuleForKeycode(toKeycode("ROLES")))
        );
        bool protocolCaller = roles.hasRole(actor_, BURNER_LOANS_LIQUIDATOR_ROLE) ||
            roles.hasRole(actor_, HEART_ROLE);
        return _risk().keeperReward(market, scan_.debt, scan_.collateral, output, protocolCaller);
    }

    /// @notice Builds a bounded list of currently liquidatable borrowers.
    /// @dev Reads without state changes; errors from dependency views propagate.
    /// @param asset_ Underlying collateral token identifying the market.
    /// @param start_ Initial borrower index in the active borrower list.
    /// @param count_ Maximum active borrowers examined in the remaining suffix.
    /// @param maxResults_ Maximum eligible borrowers selected before stopping the scan.
    /// @param selection_ Select combined liquidatable, expiry-only or unexpired unhealthy debt.
    /// @return scan Bounded selected borrowers, active borrower list cursor and aggregate position amounts.
    // Borrower dependency reads are bounded by the clipped borrower suffix.
    // forge-lint: disable-start(calls-loop)
    function _scan(
        address asset_,
        uint256 start_,
        uint256 count_,
        uint256 maxResults_,
        Selection selection_
    ) private view returns (Scan memory scan) {
        IFLOANv1 floan = IFLOANv1(_CORE.floan());
        uint32 market = _CORE.marketId(asset_);
        uint256 population = floan.getActiveBorrowerCount(market);
        if (start_ >= population && (population != 0 || start_ != 0))
            revert BurnerLoansLens_InvalidStart(start_, population);
        scan.cursor = start_;
        scan.borrowers = new address[](0);
        if (population == 0 || count_ == 0 || maxResults_ == 0) return scan;
        // Clamp before allocating or adding: even uint256.max requests stay within this suffix.
        uint256 remaining = population - start_;
        if (count_ > remaining) count_ = remaining;
        IBurnerLoansRisk evaluator = IBurnerLoansRisk(address(0));
        IBurnerLoansRisk.PriceSnapshot memory snapshot = IBurnerLoansRisk.PriceSnapshot({
            ohmUsdPrice: 0,
            collateralUsdPrice: 0,
            backingPerOhmUsd: 0
        });
        if (selection_ != Selection.Expired) {
            evaluator = _risk();
            snapshot = evaluator.snapshot(asset_);
        }
        // count_ bounds inspected positions, while maxResults_ bounds selected borrowers. Healthy
        // positions still consume scan work and advance the cursor, but do not contribute to the reward.
        address[] memory candidates = new address[](count_ < maxResults_ ? count_ : maxResults_);
        uint256 returned = 0;
        for (uint256 checked; checked < count_ && returned < maxResults_; ++checked) {
            address borrower = floan.getActiveBorrowerAt(market, scan.cursor++);
            IFLOANv1.Position memory p = LoanPositions.getOrEmpty(floan, market, borrower);
            if (!_matchesSelection(selection_, evaluator, snapshot, market, p)) continue;
            candidates[returned++] = borrower;
            scan.debt += p.principalDue;
            scan.collateral += p.collateral;
        }
        // A zero cursor signals wraparound. Borrower indices can move after debt closes; the task
        // consuming these pages repairs stale offsets and adjusts progress after successful liquidations.
        if (scan.cursor == population) scan.cursor = 0;
        scan.borrowers = new address[](returned);
        for (uint256 i; i < returned; ++i) scan.borrowers[i] = candidates[i];
    }

    // forge-lint: disable-end(calls-loop)

    /// @dev Maturity equality belongs to expiry discovery in the disjoint lanes.
    function _matchesSelection(
        Selection selection_,
        IBurnerLoansRisk evaluator_,
        IBurnerLoansRisk.PriceSnapshot memory prices_,
        uint32 market_,
        IFLOANv1.Position memory position_
    ) private view returns (bool) {
        // forge-lint: disable-next-line(block-timestamp)
        bool expired = block.timestamp >= position_.maturity;
        if (selection_ == Selection.Expired) return expired && position_.principalDue != 0;
        if (selection_ == Selection.Unhealthy && expired) return false;
        // forge-lint: disable-next-line(unused-return)
        (bool eligible, ) = LoanPositions.liquidationEligibility(
            evaluator_,
            prices_,
            market_,
            position_
        );
        return eligible;
    }

    /// @inheritdoc ERC165
    function supportsInterface(bytes4 interfaceId_) public view override returns (bool) {
        return
            interfaceId_ == type(IVersioned).interfaceId ||
            interfaceId_ == type(IBurnerLoansLens).interfaceId ||
            interfaceId_ == type(IBurnerLoansCoreBound).interfaceId ||
            super.supportsInterface(interfaceId_);
    }

    /// @inheritdoc IVersioned
    function VERSION() external pure override returns (uint8, uint8) {
        return (1, 0);
    }
}
