// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Fixed market values select the health boundary. Assert events and canonical position outcomes.
// forge-lint: disable-start(literal-instead-of-constant,unused-return)

import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansLiquidate} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidate.sol";
import {BURNER_LOANS_LIQUIDATOR_ROLE} from "src/policies/utils/RoleDefinitions.sol";
import {BurnerLoansModularTest} from "src/test/policies/BurnerLoansCore/fixtures/BurnerLoansModularTest.sol";

contract BurnerLoansLiquidationReasonTest is BurnerLoansModularTest {
    // Scenarios: BLLIQ-LIQUIDATE-P01.
    function test_givenExpiredLoan_whenLiquidated() public givenDebtBearingPosition {
        uint48 maturity = _lens.getPosition(address(_asset), _borrower).maturity;
        vm.warp(maturity);
        _price.setTimestamp(maturity);
        _price.setPrice(address(_asset), 0.05e18);
        _expectLiquidated(IBurnerLoansLiquidate.LiquidationReason.Expired);
        _liquidate();
    }

    // Scenarios: BLLIQ-LIQUIDATE-P02.
    function test_givenUnexpiredUnhealthyLoan_whenLiquidated() public givenDebtBearingPosition {
        _price.setPrice(address(_asset), 0.05e18);
        _expectLiquidated(IBurnerLoansLiquidate.LiquidationReason.Price);
        _liquidate();
    }

    // Scenarios: BLLIQ-LIQUIDATE-P05.
    function test_givenWhitelistEnforced_whenUnlistedKeeperLiquidates()
        public
        givenDebtBearingPosition
    {
        vm.prank(_fixtureAdmin);
        _core.setOperatorWhitelistEnabled(true);
        assertFalse(_core.isOperatorWhitelisted(address(this)), "keeper is unlisted");
        _price.setPrice(address(_asset), 0.05e18);
        _expectLiquidated(IBurnerLoansLiquidate.LiquidationReason.Price);
        _liquidate();
    }

    // Scenarios: BLLIQ-LIQUIDATE-P03.
    function test_givenExpiredLoan_givenOracleOutage_whenProtocolLiquidates()
        public
        givenDebtBearingPosition
    {
        _grantFixtureRole(BURNER_LOANS_LIQUIDATOR_ROLE, address(this));
        vm.warp(_lens.getPosition(address(_asset), _borrower).maturity);
        _price.setPrice(address(_asset), 0);
        _expectLiquidated(IBurnerLoansLiquidate.LiquidationReason.Expired);
        _liquidate();
    }

    // Scenarios: BLLIQ-LIQUIDATE-P04.
    function test_givenExpiredAndUnexpiredLoans_whenBatchLiquidated()
        public
        givenDebtBearingPosition
    {
        address asset = address(_asset);
        uint48 firstMaturity = _lens.getPosition(asset, _borrower).maturity;
        vm.warp(firstMaturity - 15 days);
        _price.setTimestamp(firstMaturity - 15 days);
        _asset.mint(_recipient, 2_100e6);
        vm.startPrank(_recipient);
        _asset.approve(address(_core), type(uint256).max);
        _collateral.depositCollateral(asset, 2_000e6, _recipient);
        _debt.borrow(asset, 100e9, _recipient, _recipient, 100e6, address(0));
        vm.stopPrank();
        vm.warp(firstMaturity);
        _price.setTimestamp(firstMaturity);
        _price.setPrice(asset, 0.05e18);
        address[] memory borrowers = new address[](2);
        borrowers[0] = _borrower;
        borrowers[1] = _recipient;

        _expectLiquidated(IBurnerLoansLiquidate.LiquidationReason.Expired);
        vm.expectEmit(true, true, true, true, address(_liquidation));
        emit IBurnerLoansLiquidate.LoanLiquidated(
            address(this),
            asset,
            _recipient,
            IBurnerLoansLiquidate.LiquidationReason.Price
        );
        _liquidation.liquidate(asset, borrowers);
        assertEq(_lens.getPosition(asset, _borrower).debtOhm, 0, "expired loan settles");
        assertEq(_lens.getPosition(asset, _recipient).debtOhm, 0, "price-triggered loan settles");
    }

    // Scenarios: BLLIQ-LIQUIDATE-T01.
    function test_givenUnhealthyLoan_whenSettlementFails_reverts() public givenDebtBearingPosition {
        address asset = address(_asset);
        _price.setPrice(asset, 0.05e18);
        address[] memory borrowers = new address[](1);
        borrowers[0] = _borrower;
        bytes memory reason = abi.encodeWithSelector(
            IBurnerLoansCore.BurnerLoansCore_InvalidSettlement.selector
        );
        vm.mockCallRevert(
            address(_core),
            abi.encodeCall(_core.settleLiquidation, (asset, borrowers, address(this))),
            reason
        );

        vm.recordLogs();
        vm.expectRevert(reason);
        _liquidation.liquidate(asset, borrowers);
        assertEq(vm.getRecordedLogs().length, 0, "failed settlement emits no event");
        assertEq(_lens.getPosition(asset, _borrower).debtOhm, 100e9, "borrower debt is intact");
    }

    function _expectLiquidated(IBurnerLoansLiquidate.LiquidationReason reason_) private {
        vm.expectEmit(true, true, true, true, address(_liquidation));
        emit IBurnerLoansLiquidate.LoanLiquidated(
            address(this),
            address(_asset),
            _borrower,
            reason_
        );
    }

    function _liquidate() private {
        address[] memory borrowers = new address[](1);
        borrowers[0] = _borrower;
        _liquidation.liquidate(address(_asset), borrowers);
        assertEq(_lens.getPosition(address(_asset), _borrower).debtOhm, 0, "position is settled");
    }
}

// forge-lint: disable-end(literal-instead-of-constant,unused-return)
