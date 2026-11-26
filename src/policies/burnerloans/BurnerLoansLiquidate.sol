// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity >=0.8.24;
// Interfaces
import {IFLOANv1} from "src/modules/FLOAN/IFLOAN.v1.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansErrors} from "src/policies/interfaces/burnerloans/IBurnerLoansErrors.sol";
import {IBurnerLoansPayout} from "src/policies/interfaces/burnerloans/IBurnerLoansPayout.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";
import {IBurnerLoansLiquidate} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidate.sol";
import {IDepositManager} from "src/policies/interfaces/deposits/IDepositManager.sol";

// Libraries
import {BL_LIQUIDATION_POLICY_ROLE} from "src/policies/burnerloans/libraries/LoanActionRoles.sol";
import {LoanCustody} from "src/policies/burnerloans/libraries/LoanCustody.sol";
import {LoanMarket} from "src/policies/burnerloans/libraries/LoanMarket.sol";
import {LoanPositions} from "src/policies/burnerloans/libraries/LoanPositions.sol";
import {LoanSolvency} from "src/policies/burnerloans/libraries/LoanSolvency.sol";
import {BURNER_LOANS_LIQUIDATOR_ROLE, HEART_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {Kernel} from "src/Kernel.sol";
import {BaseBurnerLoansAction} from "src/policies/burnerloans/abstracts/BaseBurnerLoansAction.sol";

/// @notice Permissionless bounded liquidation entry point; settlement and payouts remain at Core.
/// @dev Anyone may identify eligible debt. Protocol callers need no prices for entirely expired
///      batches; other batches use one snapshot. Core defaults, redeems and credits the payouts.
contract BurnerLoansLiquidate is BaseBurnerLoansAction, IBurnerLoansLiquidate {
    /// @notice Binds deployment dependencies and initializes the local contract state.
    /// @dev Reverts if:
    ///      - Core does not advertise IBurnerLoansCore and IEnabler through ERC165.
    ///      - Core reports a different Kernel.
    /// @param kernel_ Kernel supplying modules and governance authority.
    /// @param core_ Permanent accounting and DepositManager operator contract.
    constructor(
        Kernel kernel_,
        IBurnerLoansCore core_
    ) BaseBurnerLoansAction(kernel_, core_, BL_LIQUIDATION_POLICY_ROLE) {}

    /// @inheritdoc IBurnerLoansLiquidate
    /// @dev Reverts if:
    ///      - The action, Core, Inventory, or Payout is inactive or disabled.
    ///      - The batch is empty.
    ///      - A borrower is zero, duplicated or has no debt.
    ///      - A position is healthy and has not matured.
    ///      - Required prices are unavailable or custody is insolvent.
    ///      - A positive keeper reward names zero or the selected Payout as its recipient.
    ///      - Core’s atomic default, redemption, receipt validation or payout credit fails.
    ///      Refresh failures are wrapped once with the full original revert bytes. Task catches
    ///      this error without rethrowing; its failure event records only the error category.
    function liquidate(
        address asset_,
        address[] calldata borrowers_
    ) external onlyOperational returns (address, uint256, uint256) {
        if (borrowers_.length == 0) revert IBurnerLoansLiquidate.BurnerLoans_InvalidBatch();
        _requireInventoryOperational();
        _requirePayoutOperational();
        bool allExpired = _validateBorrowersAndDebt(asset_, borrowers_);
        IBurnerLoansRisk evaluator = IBurnerLoansRisk(_CORE.risk());
        IBurnerLoansRisk.PriceSnapshot memory snapshot = IBurnerLoansRisk.PriceSnapshot({
            ohmUsdPrice: 0,
            collateralUsdPrice: 0,
            backingPerOhmUsd: 0
        });
        if (_requiresSnapshot(msg.sender, allExpired)) {
            try evaluator.refreshSnapshot(asset_) returns (
                IBurnerLoansRisk.PriceSnapshot memory fresh
            ) {
                snapshot = fresh;
            } catch (bytes memory reason) {
                // Task must retain its cursor for this refresh failure but advance on later settlement
                // failures. Tag the failing call; an arbitrary raw selector cannot identify its stage.
                revert BurnerLoans_PriceSnapshotUnavailable(reason);
            }
        }
        // Admit the complete batch before the first default. One ineligible borrower rejects the
        // entire request instead of leaving the keeper with a partially executed selection.
        LiquidationReason[] memory reasons = _validatePositions(
            evaluator,
            snapshot,
            asset_,
            borrowers_
        );
        IBurnerLoansCore.LiquidationPreview memory result = _CORE.settleLiquidation(
            asset_,
            borrowers_,
            msg.sender
        );
        for (uint256 i; i < borrowers_.length; ++i) {
            emit LoanLiquidated(msg.sender, asset_, borrowers_[i], reasons[i]);
        }
        return (result.tokenOut, result.keeperReward, result.collateralToTreasury);
    }

    /// @notice Advertises this public action interface and the inherited lifecycle interface.
    /// @dev Pure interface identifiers or inherited lifecycle identifiers only; no dependency calls.
    ///      Does not intentionally revert.
    /// @param id_ Canonical interface or position identifier.
    /// @return bool Whether the interface identifier is supported.
    function supportsInterface(bytes4 id_) public view override returns (bool) {
        return id_ == type(IBurnerLoansLiquidate).interfaceId || super.supportsInterface(id_);
    }

    /// @notice Quotes custody output and its keeper/Treasury allocation.
    /// @dev Reverts if:
    ///      - Custody withdrawal support or output preview fails.
    ///      - Reward eligibility or Risk's reward calculation fails.
    ///      - Risk allocates a reward larger than the quoted output.
    ///      - A positive keeper reward names zero or the selected Payout as its recipient.
    /// @param evaluator_ Risk implementation using the captured snapshot.
    /// @param asset_ Underlying collateral token identifying the market.
    /// @param actor_ Keeper identity used to select protocol-caller rewards.
    /// @param result_ Aggregated batch debt, collateral and output allocation.
    /// @return IBurnerLoansCore.LiquidationPreview Batch amounts and output allocation calculated from selected positions.
    function _allocate(
        IBurnerLoansRisk evaluator_,
        address asset_,
        address actor_,
        IBurnerLoansCore.LiquidationPreview memory result_
    ) private view returns (IBurnerLoansCore.LiquidationPreview memory) {
        LoanCustody.validateWithdrawalSupport(_CORE, asset_, address(kernel));
        uint256 output;
        (, IBurnerLoansCore.AssetConfig memory cfg, ) = LoanMarket.configuration(_CORE, asset_);
        (result_.tokenOut, output) = LoanCustody.previewWithdrawAmount(
            IDepositManager(_CORE.depositManager()),
            asset_,
            result_.liquidatedCollateral,
            cfg.withdrawAsShares
        );
        // Reward eligibility belongs to actor_, not the account asking for this preview. Protocol
        // tasks can therefore quote their own zero-reward execution without impersonating the caller.
        bool protocolCaller = _hasRole(actor_, BURNER_LOANS_LIQUIDATOR_ROLE) ||
            _hasRole(actor_, HEART_ROLE);
        result_.keeperReward = evaluator_.keeperReward(
            _CORE.marketId(asset_),
            result_.liquidatedDebtOhm,
            result_.liquidatedCollateral,
            output,
            protocolCaller
        );
        if (result_.keeperReward > output)
            revert IBurnerLoansCore.BurnerLoansCore_InvalidSettlement();
        if (result_.keeperReward != 0)
            IBurnerLoansPayout(_CORE.payout()).validatePayoutRecipient(actor_);
        result_.collateralToTreasury = output - result_.keeperReward;
        return result_;
    }

    /// @notice Quotes a bounded liquidation batch for an explicit keeper.
    /// @dev Reverts if:
    ///      - A batch is empty.
    ///      - This contract or a required dependency is disabled.
    ///      - A required address is zero.
    ///      - A borrower appears more than once in a liquidation batch.
    ///      - A borrower has no debt or is healthy and unexpired.
    ///      - Custody is unavailable or insolvent, or required pricing is unavailable.
    ///      - Risk allocates a reward larger than the quoted output.
    ///      - A positive keeper reward names zero or the selected Payout as its recipient.
    ///      Reads without state changes; errors from dependency views propagate.
    /// @param actor_ Keeper identity used to select protocol-caller rewards.
    /// @param asset_ Underlying collateral token identifying the market.
    /// @param borrowers_ Borrowers included in the bounded liquidation batch.
    /// @return result Batch debt/collateral, output and keeper/Treasury distribution estimates.
    function previewLiquidateFor(
        address actor_,
        address asset_,
        address[] calldata borrowers_
    ) external view override returns (IBurnerLoansCore.LiquidationPreview memory result) {
        _requirePreviewOperational();
        if (borrowers_.length == 0) revert IBurnerLoansLiquidate.BurnerLoans_InvalidBatch();
        _requireInventoryOperational();
        _requirePayoutOperational();
        LoanSolvency.requireSolvent(
            IDepositManager(_CORE.depositManager()),
            asset_,
            address(_CORE)
        );
        bool allExpired = _validateBorrowersAndDebt(asset_, borrowers_);
        IBurnerLoansRisk evaluator = IBurnerLoansRisk(_CORE.risk());
        IBurnerLoansRisk.PriceSnapshot memory snapshot = IBurnerLoansRisk.PriceSnapshot({
            ohmUsdPrice: 0,
            collateralUsdPrice: 0,
            backingPerOhmUsd: 0
        });
        if (_requiresSnapshot(actor_, allExpired)) snapshot = evaluator.snapshot(asset_);
        IFLOANv1 floan = IFLOANv1(_CORE.floan());
        uint32 market = _CORE.marketId(asset_);
        for (uint256 i; i < borrowers_.length; ++i) {
            (IFLOANv1.Position memory p, ) = _validateLiquidatablePosition(
                evaluator,
                snapshot,
                floan,
                market,
                borrowers_[i]
            );
            result.liquidatedDebtOhm += p.principalDue;
            result.liquidatedCollateral += p.collateral;
        }
        return _allocate(evaluator, asset_, actor_, result);
    }

    /// @notice Validates borrower identities and principal before any pricing decision.
    /// @dev Reverts if:
    ///      - A borrower is zero or duplicated.
    ///      - A selected position has no debt.
    ///      - Reading the Core market/FLOAN binding or a canonical position fails.
    /// @param asset_ Underlying collateral token identifying the market.
    /// @param borrowers_ Complete selected borrower list.
    /// @return allExpired Whether every selected debt episode has matured.
    function _validateBorrowersAndDebt(
        address asset_,
        address[] calldata borrowers_
    ) private view returns (bool allExpired) {
        _validateBorrowers(borrowers_);
        IFLOANv1 floan = IFLOANv1(_CORE.floan());
        uint32 market = _CORE.marketId(asset_);
        allExpired = true;
        for (uint256 i; i < borrowers_.length; ++i) {
            IFLOANv1.Position memory position = LoanPositions.getOrEmpty(
                floan,
                market,
                borrowers_[i]
            );
            // Invalid selections reject before any oracle can mask the debt error.
            // forge-lint: disable-next-line(require-revert-in-loop)
            if (position.principalDue == 0) revert IBurnerLoansCore.BurnerLoansCore_NoDebt();
            // Expiry equality qualifies the stored debt episode, as in LoanPositions.liquidationEligibility.
            // forge-lint: disable-next-line(block-timestamp)
            if (block.timestamp < position.maturity) allExpired = false;
        }
    }

    /// @notice Reports whether health or keeper rewards need a price snapshot.
    /// @dev Reverts if:
    ///      - Reading keeper roles fails when the selection is entirely expired.
    /// @param actor_ Keeper whose roles determine reward eligibility.
    /// @param allExpired_ Whether the validated selection contains only matured debt.
    /// @return bool Whether the priced path is required.
    function _requiresSnapshot(address actor_, bool allExpired_) private view returns (bool) {
        // Expiry removes health pricing, but ordinary rewards still need prices to protect backing.
        // Protocol keepers receive zero, so only their all-expired batches can omit the snapshot.
        return
            !allExpired_ ||
            (!_hasRole(actor_, BURNER_LOANS_LIQUIDATOR_ROLE) && !_hasRole(actor_, HEART_ROLE));
    }

    /// @notice Rechecks the direct funding/default service before enabling this action.
    /// @dev Reverts if:
    ///      - The shared activation checks, Inventory readiness or Payout readiness fails.
    function _validateActivation() internal view override {
        super._validateActivation();
        _requireInventoryOperational();
        _requirePayoutOperational();
    }

    /// @notice Validates every borrower before atomic Core settlement.
    /// @dev Reverts if:
    ///      - Debt is absent, including state changed by snapshot refresh.
    ///      - Positions are ineligible, custody is unavailable or custody is insolvent.
    /// @param evaluator Risk calculator selected for this operation.
    /// @param snapshot Captured prices/backing in PRICE decimals.
    /// @param asset_ Configured underlying collateral asset.
    /// @param borrowers_ Complete bounded borrower list.
    /// @return reasons Eligibility reason for each validated borrower.
    function _validatePositions(
        IBurnerLoansRisk evaluator,
        IBurnerLoansRisk.PriceSnapshot memory snapshot,
        address asset_,
        address[] calldata borrowers_
    ) private view returns (LiquidationReason[] memory reasons) {
        LoanCustody.validateWithdrawalSupport(_CORE, asset_, address(kernel));
        IFLOANv1 floan = IFLOANv1(_CORE.floan());
        uint32 market = _CORE.marketId(asset_);
        reasons = new LiquidationReason[](borrowers_.length);
        for (uint256 i; i < borrowers_.length; ++i) {
            (, bool expired) = _validateLiquidatablePosition(
                evaluator,
                snapshot,
                floan,
                market,
                borrowers_[i]
            );
            reasons[i] = expired ? LiquidationReason.Expired : LiquidationReason.Price;
        }
        LoanSolvency.requireSolvent(
            IDepositManager(_CORE.depositManager()),
            asset_,
            address(_CORE)
        );
    }

    /// @notice	Loads and validates one borrower's canonical position for a liquidation batch.
    /// @dev Reverts if:
    ///      - The position has no debt.
    ///      - The position is healthy and unexpired.
    ///      - A dependency view or Risk health evaluation fails.
    ///
    /// @param	evaluator_	Risk implementation using the captured snapshot.
    /// @param	snapshot_	Captured operation prices and backing, in PRICE decimals.
    /// @param	floan_	Canonical FLOAN module, resolved once for the batch.
    /// @param	market_	Canonical market, resolved once for the batch.
    /// @param	borrower_	Borrower whose position is evaluated.
    /// @return position Canonical debt-bearing position eligible for liquidation.
    /// @return expired Whether eligibility comes from reaching maturity.
    function _validateLiquidatablePosition(
        IBurnerLoansRisk evaluator_,
        IBurnerLoansRisk.PriceSnapshot memory snapshot_,
        IFLOANv1 floan_,
        uint32 market_,
        address borrower_
    ) private view returns (IFLOANv1.Position memory position, bool expired) {
        position = LoanPositions.getOrEmpty(floan_, market_, borrower_);
        // Each selected position must pass validation and settle atomically with the batch.
        // forge-lint: disable-next-line(require-revert-in-loop)
        if (position.principalDue == 0) revert IBurnerLoansCore.BurnerLoansCore_NoDebt();
        bool eligible;
        (eligible, expired) = LoanPositions.liquidationEligibility(
            evaluator_,
            snapshot_,
            position.marketId,
            position
        );
        if (!eligible)
            // Each selected position must pass validation and settle atomically with the batch.
            // forge-lint: disable-next-line(require-revert-in-loop)
            revert IBurnerLoansLiquidate.BurnerLoans_PositionNotLiquidatable(borrower_);
    }

    /// @notice Validates the complete bounded identity list before inspecting any position.
    /// @dev Reverts if:
    ///      - A borrower is zero or duplicated, including nonadjacent duplicates.
    /// @param borrowers_ Complete bounded borrower list.
    function _validateBorrowers(address[] calldata borrowers_) private pure {
        // Defaulting the same position twice must not inflate aggregate debt or collateral totals.
        // Duplicate detection is quadratic; callers choose a batch size that fits their gas budget.
        for (uint256 i; i < borrowers_.length; ++i) {
            // Reject zero or duplicate identities before any position is liquidated.
            // forge-lint: disable-next-line(require-revert-in-loop)
            if (borrowers_[i] == address(0)) revert IBurnerLoansErrors.BurnerLoans_ZeroAddress();
            for (uint256 j; j < i; ++j)
                if (borrowers_[i] == borrowers_[j])
                    // Reject zero or duplicate identities before any position is liquidated.
                    // forge-lint: disable-next-line(require-revert-in-loop)
                    revert IBurnerLoansLiquidate.BurnerLoans_DuplicateBorrower(borrowers_[i]);
        }
    }
}
