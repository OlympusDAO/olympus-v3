// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Fixed values make the oracle and integer boundaries reproducible. Tests assert errors or FLOAN state.
// forge-lint: disable-start(literal-instead-of-constant,unused-return)

import {IERC20} from "src/interfaces/IERC20.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansDebt} from "src/policies/interfaces/burnerloans/IBurnerLoansDebt.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";
import {IERC20 as OZERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {ERC4626} from "@openzeppelin-5.7.0/token/ERC20/extensions/ERC4626.sol";
import {IFLOANv1} from "src/modules/FLOAN/IFLOAN.v1.sol";
import {BurnerLoansCollateralVaultTest} from "src/test/policies/BurnerLoansCollateral/fixtures/BurnerLoansCollateralVaultTest.sol";
import {MockERC20} from "src/test/mocks/MockERC20.sol";
import {LimitedRedemptionVault} from "src/test/policies/BurnerLoansLens/fixtures/LimitedRedemptionVault.sol";

contract BurnerLoansPositionLimitsTest is BurnerLoansCollateralVaultTest {
    // Scenarios: BLLENS-MAX-BORROW-N01, BLRISK-TOTAL-PRINCIPAL-N01.
    function test_givenDebtBearingPosition_whenBorrowingAtLimit() public givenDebtBearingPosition {
        address asset = address(_asset);
        // Backing of $1 * 125% requires $1.25 per OHM. 2,000 collateral supports 1,600 OHM.
        uint128 amount = _lens.maxBorrow(asset, _borrower);
        assertEq(amount, 1_500e9, "additional OHM");
        // One additional raw OHM unit raises required collateral USD by 1.25e9 PRICE units.
        uint256 unhealthy = (uint256(2_000e18) * 1e18) / (2_000e18 + 1_250_000_000);
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansRisk.BurnerLoans_UnhealthyFinalPosition.selector,
                unhealthy
            )
        );
        _debt.previewBorrow(asset, amount + 1, _borrower, _borrower, 100e6, address(0));
        vm.prank(_borrower);
        _debt.borrow(asset, amount, _borrower, _borrower, 100e6, address(0));
        assertEq(
            _lens.getPosition(asset, _borrower).debtOhm,
            1_600e9,
            "borrow at the limit settles"
        );
    }

    // Scenarios: BLLENS-MAX-BORROW-N02.
    function test_givenMarketCapBinds_whenBorrowingAtLimit() public givenDebtBearingPosition {
        vm.prank(_fixtureAdmin);
        _config.setAssetDebtCap(address(_asset), 101e9);

        _assertDrawUsesRemainingCapacity();
    }

    // Scenarios: BLLENS-MAX-BORROW-N04.
    function test_givenInventoryCapBinds_whenBorrowingAtLimit() public givenDebtBearingPosition {
        vm.prank(_fixtureAdmin);
        _inventory.setGlobalDebtCap(101e9);

        _assertDrawUsesRemainingCapacity();
    }

    function _assertDrawUsesRemainingCapacity() private {
        address asset = address(_asset);
        assertEq(_lens.maxBorrow(asset, _borrower), 1e9, "one OHM of protocol headroom");
        vm.prank(_borrower);
        _debt.borrow(asset, 1e9, _borrower, _borrower, 100e6, address(0));
        assertEq(_lens.maxBorrow(asset, _borrower), 0, "protocol capacity reached");
    }

    // Scenarios: BLLENS-MAX-BORROW-N03.
    function test_givenDebtBearingPosition_whenCumulativeDrawLimitsBorrow()
        public
        givenDebtBearingPosition
    {
        address asset = address(_asset);
        (, uint64 id) = _floan.getPositionIdForMarketAndBorrowerAt(
            _core.marketId(asset),
            _borrower,
            0
        );
        IFLOANv1.Position memory position = _floan.getPosition(id);
        position.principalDrawn = type(uint128).max - 1e9;
        vm.mockCall(
            address(_floan),
            abi.encodeCall(_floan.getPosition, (id)),
            abi.encode(position)
        );
        assertEq(_lens.maxBorrow(asset, _borrower), 1e9, "position can draw one more OHM");
    }

    // Scenarios: BLLENS-MAX-BORROW-N05.
    function test_givenInsolventCustody_whenQuotingMaximumBorrow() public givenDebtBearingPosition {
        bytes memory insolvency = _mockInsolventCustody();
        address asset = address(_asset);

        // 2,000 collateral at $1 covers 1,600 OHM at $1.25 per OHM, of which 100 OHM is drawn.
        uint128 amount = _lens.maxBorrow(asset, _borrower);
        assertEq(amount, 1_500e9, "maximum reflects health during custody insolvency");
        vm.expectRevert(insolvency);
        _debt.previewBorrow(asset, amount, _borrower, _borrower, 100e6, address(0));
    }

    // Scenarios: BLLENS-MAX-WITHDRAW-N01.
    function test_givenDebtBearingPosition_whenWithdrawingAtLimit()
        public
        givenDebtBearingPosition
    {
        address asset = address(_asset);
        // 100 OHM leaves 125 collateral required out of 2,000.
        uint128 amount = _lens.maxWithdraw(asset, _borrower);
        assertEq(amount, 1_875e6, "released collateral");
        // One raw collateral unit is 1e12 PRICE units at $1.
        uint256 unhealthy = ((uint256(125e18) - 1e12) * 1e18) / 125e18;
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansRisk.BurnerLoans_UnhealthyFinalPosition.selector,
                unhealthy
            )
        );
        _collateral.previewWithdrawCollateral(asset, amount + 1, _borrower, _borrower);
        vm.prank(_borrower);
        _collateral.withdrawCollateral(asset, amount, _borrower, _borrower);
        assertEq(
            _lens.getPosition(asset, _borrower).depositedCollateral,
            125e6,
            "required collateral stays"
        );
    }

    // Scenarios: BLLENS-MAX-WITHDRAW-N02.
    function test_givenVaultRedemptionLimit_whenQuotingUnderlyingWithdrawal() public {
        MockERC20 asset = _depositIntoLimitedVault(false);
        uint128 quote = _lens.maxWithdraw(address(asset), _borrower);
        assertEq(quote, 2_000e6, "debt-free quote includes all credited collateral");

        // At 1:1, a full exit requires 2,000 shares while the vault will redeem only 1,000.
        vm.expectRevert(
            abi.encodeWithSelector(
                ERC4626.ERC4626ExceededMaxRedeem.selector,
                address(_depositManager),
                2_000e6,
                1_000e6
            )
        );
        vm.prank(_borrower);
        _collateral.withdrawCollateral(address(asset), quote, _borrower, _borrower);
        assertEq(
            _lens.getPosition(address(asset), _borrower).depositedCollateral,
            2_000e6,
            "vault rejection preserves credited collateral"
        );
    }

    // Scenarios: BLLENS-MAX-WITHDRAW-N04.
    function test_givenVaultRedemptionLimit_whenQuotingShareWithdrawal() public {
        // Share withdrawal transfers all 2,000 custody shares at 1:1.
        MockERC20 asset = _depositIntoLimitedVault(true);
        uint128 quote = _lens.maxWithdraw(address(asset), _borrower);
        assertEq(quote, 2_000e6, "share-output quote includes all credited collateral");
        vm.prank(_borrower);
        _collateral.withdrawCollateral(address(asset), quote, _borrower, _borrower);
        assertEq(
            _lens.getPosition(address(asset), _borrower).depositedCollateral,
            0,
            "share withdrawal debits all credited collateral"
        );
    }

    function _depositIntoLimitedVault(bool asShares_) private returns (MockERC20 asset) {
        asset = new MockERC20("Vault asset", "VA", 6);
        LimitedRedemptionVault vault = new LimitedRedemptionVault(OZERC20(address(asset)));
        _admitVault(asset, address(vault), asShares_);
        _deposit(asset, 2_000e6);
    }

    // Scenarios: BLLENS-MAX-WITHDRAW-N03.
    function test_givenDebtBearingPosition_givenDepositManagerPaused_whenQuotingWithdrawal()
        public
        givenDebtBearingPosition
    {
        vm.prank(_fixtureAdmin);
        _depositManager.disable("");

        // $1.25 per OHM requires 125 of the 2,000 credited collateral tokens.
        assertEq(
            _lens.maxWithdraw(address(_asset), _borrower),
            1_875e6,
            "paused custody leaves the health-based amount available to quote"
        );
    }

    // Scenarios: BLLENS-MAX-WITHDRAW-N05.
    function test_givenNoExcessCollateral_whenQuotingWithdrawal(
        bool atHealthBoundary_
    ) public givenDebtBearingPosition {
        address asset = address(_asset);
        // Backing requires $125. At $0.0625, 2,000 tokens are worth exactly $125.
        _price.setPrice(asset, atHealthBoundary_ ? 0.0625e18 : 0.05e18);

        assertEq(
            _lens.maxWithdraw(asset, _borrower),
            0,
            "no collateral is available above the requirement"
        );
    }

    // Scenarios: BLLENS-MAX-EXTENSIONS-N01.
    function test_givenDebtBearingPosition_whenExtendingToHorizon()
        public
        givenDebtBearingPosition
    {
        address asset = address(_asset);
        (uint16 terms, uint48 expiry) = _lens.maxExtensions(asset, _borrower);
        assertEq(terms, 2, "two terms fit after the initial term");
        uint256 horizon = block.timestamp + 90 days;
        assertEq(expiry, horizon, "expiry at the horizon");
        vm.expectRevert(
            abi.encodeWithSelector(
                IBurnerLoansDebt.BurnerLoans_MaturityHorizonExceeded.selector,
                horizon + 30 days,
                horizon
            )
        );
        _debt.previewExtend(asset, _borrower, terms + 1, 100e6, address(0));
        vm.prank(_borrower);
        _debt.extend(asset, _borrower, terms, 100e6, address(0));
        assertEq(_lens.getPosition(asset, _borrower).maturity, expiry, "quoted horizon settles");
    }

    // Scenarios: BLLENS-MAX-EXTENSIONS-P01.
    function test_givenExpiredLoan_whenQuotingExtension() public givenDebtBearingPosition {
        address asset = address(_asset);
        uint48 maturity = _lens.getPosition(asset, _borrower).maturity;
        vm.warp(maturity + 1);
        _price.setTimestamp(maturity + 1);
        (uint16 terms, uint48 expiry) = _lens.maxExtensions(asset, _borrower);
        assertEq(terms, 3, "three terms fit from stored maturity");
        assertEq(expiry, maturity + 90 days, "expiry advances from the old date");
    }

    // Scenarios: BLLENS-MAX-EXTENSIONS-N02.
    function test_givenInsolventCustody_whenQuotingMaximumExtension()
        public
        givenDebtBearingPosition
    {
        bytes memory insolvency = _mockInsolventCustody();
        address asset = address(_asset);

        // The initial 30-day term leaves two more 30-day terms within the 90-day horizon.
        (uint16 terms, uint48 expiry) = _lens.maxExtensions(asset, _borrower);
        assertEq(terms, 2, "maximum terms still fit the horizon during custody insolvency");
        assertEq(expiry, vm.getBlockTimestamp() + 90 days, "expiry matches the horizon");
        vm.expectRevert(insolvency);
        _debt.previewExtend(asset, _borrower, terms, 100e6, address(0));
    }

    function _mockInsolventCustody() private returns (bytes memory) {
        vm.mockCall(
            address(_depositManager),
            abi.encodeCall(
                _depositManager.getOperatorAssets,
                (IERC20(address(_asset)), address(_core))
            ),
            abi.encode(uint256(0), uint256(0))
        );
        return
            abi.encodeWithSelector(
                IBurnerLoansCore.BurnerLoansCore_Insolvent.selector,
                address(_asset),
                uint256(2_000e6),
                uint256(0),
                uint256(0)
            );
    }

    // Scenarios: BLLENS-LIQUIDATION-PRICE-N01.
    function test_givenMarketRequirementBinds_whenCollateralCrossesLiquidationPrice()
        public
        givenDebtBearingPosition
    {
        // Market LTV requires the first healthy tick at ceil((200 / 0.85 / 2,000) * 1e18).
        // $2 per OHM divided by that tick gives 16.999999999999999966 collateral per OHM.
        _assertLiquidationBoundary(2e18, 117_647_058_823_529_412, 16_999_999_999_999_999_966);
    }

    // Scenarios: BLLENS-LIQUIDATION-PRICE-N02.
    function test_givenBackingRequirementBinds_whenCollateralCrossesLiquidationPrice()
        public
        givenDebtBearingPosition
    {
        // Backing requires $125 / 2,000 = $0.0625 per token. At $1 per OHM the ratio is 16.
        _assertLiquidationBoundary(1e18, 0.0625e18, 16e18);
    }

    function _assertLiquidationBoundary(
        uint256 ohmPrice_,
        uint256 collateralBoundary_,
        uint256 expectedCollateralPerOhm_
    ) private {
        address asset = address(_asset);
        _price.setPrice(address(_ohm), ohmPrice_);
        assertEq(
            _lens.liquidationPrice(asset, _borrower),
            expectedCollateralPerOhm_,
            "maximum healthy collateral per OHM matches the oracle boundary"
        );
        _price.setPrice(asset, collateralBoundary_);
        assertFalse(_lens.isLiquidatable(asset, _borrower), "equality is healthy");
        _price.setPrice(asset, collateralBoundary_ - 1);
        assertTrue(_lens.isLiquidatable(asset, _borrower), "one lower oracle tick is unhealthy");
    }

    // Scenarios: BLLENS-MAX-WITHDRAW-P01, BLLENS-LIQUIDATION-PRICE-P01.
    function test_givenDebtFreePosition_whenPricesAreUnavailable() public {
        address asset = address(_asset);
        vm.prank(_borrower);
        _collateral.depositCollateral(asset, 2_000e6, _borrower);
        _price.setPrice(asset, 0);
        assertEq(_lens.maxWithdraw(asset, _borrower), 2_000e6, "debt-free position can exit");
        assertEq(
            _lens.liquidationPrice(asset, _borrower),
            0,
            "debt-free position has no threshold"
        );
        vm.prank(_borrower);
        _collateral.withdrawCollateral(asset, 2_000e6, _borrower, _borrower);
        assertEq(_lens.getPosition(asset, _borrower).depositedCollateral, 0, "full exit settles");
    }
}

// forge-lint: disable-end(literal-instead-of-constant,unused-return)
