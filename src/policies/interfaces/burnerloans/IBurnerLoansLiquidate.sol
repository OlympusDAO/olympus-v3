// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";

/// @notice Permissionless bounded liquidation batches bound to a permanent Burner Loans Core.
interface IBurnerLoansLiquidate {
    enum LiquidationReason {
        Expired,
        Price
    }

    /// @notice Identifies why the borrower's position was liquidated.
    /// @param keeper Caller who settled the liquidation batch.
    /// @param asset Underlying collateral token.
    /// @param borrower Account whose debt and collateral were settled.
    /// @param reason Maturity reached or the position failed the live health check.
    event LoanLiquidated(
        address indexed keeper,
        address indexed asset,
        address indexed borrower,
        LiquidationReason reason
    );

    /// @notice A batch is empty.
    error BurnerLoans_InvalidBatch();

    /// @notice A borrower appears more than once in a liquidation batch.
    /// @param borrower Duplicated borrower address.
    error BurnerLoans_DuplicateBorrower(address borrower);

    /// @notice A borrower does not currently satisfy the liquidation conditions.
    /// @param borrower Borrower that cannot be liquidated.
    error BurnerLoans_PositionNotLiquidatable(address borrower);

    /// @notice Required execution pricing could not be refreshed.
    /// @param reason Complete revert data returned by the pricing dependency.
    error BurnerLoans_PriceSnapshotUnavailable(bytes reason);

    /// @notice Defaults and redeems a complete batch of eligible positions.
    /// @param asset Underlying collateral token shared by the positions.
    /// @param borrowers Distinct accounts whose positions are eligible for liquidation.
    /// @return token Output collateral token or vault share.
    /// @return reward Keeper reward amount.
    /// @return treasuryAmount Treasury collateral amount.
    function liquidate(
        address asset,
        address[] calldata borrowers
    ) external returns (address token, uint256 reward, uint256 treasuryAmount);

    /// @notice Quotes a bounded liquidation batch for an explicit keeper.
    /// @param actor_ Keeper identity used to select protocol-caller rewards.
    /// @param asset_ Underlying collateral token identifying the market.
    /// @param borrowers_ Borrowers included in the bounded liquidation batch.
    /// @return result Batch debt/collateral, output and keeper/Treasury distribution estimates.
    function previewLiquidateFor(
        address actor_,
        address asset_,
        address[] calldata borrowers_
    ) external view returns (IBurnerLoansCore.LiquidationPreview memory result);
}
