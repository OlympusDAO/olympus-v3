// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IERC20} from "src/interfaces/IERC20.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansPayout} from "src/policies/interfaces/burnerloans/IBurnerLoansPayout.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";

// Contracts
import {BurnerLoansLiquidateTestBase} from "src/test/policies/BurnerLoansLiquidate/fixtures/BurnerLoansLiquidateTestBase.sol";

// Literals are independent expected values and boundary seeds.
// Fixture calls and ignored returns are checked through errors and ledger assertions.
// forge-lint: disable-start(literal-instead-of-constant, unused-return)

contract BurnerLoansLiquidatePayoutTest is BurnerLoansLiquidateTestBase {
    // The mock Risk reward is 7 raw units; redemption yields 2,000,000,000 raw units.
    // The independent remainder is 1,999,999,993 raw units. No fee is created by default.
    // Scenarios: BLLIQ-ACTION-P15.
    function test_givenKeeperPayoutFails_whenLiquidated_thenOnlyKeeperRemainsPending() public {
        _failPayout(_recipient, 7);
        _assertLiquidationPendingAndRetry(7, 0, 7);
    }

    // Scenarios: BLLIQ-ACTION-P16.
    function test_givenTreasuryPayoutFails_whenLiquidated_thenOnlyTreasuryRemainsPending() public {
        _failPayout(_payout.treasury(), 1_999_999_993);
        _assertLiquidationPendingAndRetry(0, 1_999_999_993, 1_999_999_993);
    }

    // Scenarios: BLLIQ-ACTION-P17.
    function test_givenBothPayoutsFail_whenLiquidated_thenBothRemainPending() public {
        _failPayout(_recipient, 7);
        _failPayout(_payout.treasury(), 1_999_999_993);
        _assertLiquidationPendingAndRetry(7, 1_999_999_993, 2_000_000_000);
    }

    function _failPayout(address recipient_, uint256 amount_) internal {
        vm.mockCall(
            address(_asset),
            abi.encodeCall(_asset.transfer, (recipient_, amount_)),
            abi.encode(false)
        );
    }

    function _assertLiquidationPendingAndRetry(
        uint256 keeper_,
        uint256 treasury_,
        uint256 total_
    ) internal {
        IBurnerLoansCore.LiquidationPreview memory quote = _liquidation.previewLiquidateFor(
            _recipient,
            address(_asset),
            _borrowers()
        );
        assertEq(quote.keeperReward, 7, "Quote does not predict payout delivery failure");
        assertEq(quote.collateralToTreasury, 1_999_999_993, "Independent quoted remainder");
        uint256 keeperBefore = _asset.balanceOf(_recipient);
        uint256 treasuryBefore = _asset.balanceOf(_payout.treasury());
        vm.prank(_recipient);
        _liquidation.liquidate(address(_asset), _borrowers());
        (uint256 fee, , uint256 liquidated, , uint256 total) = _payout.pendingAmounts(
            address(_asset)
        );
        assertEq(fee, 0, "No fee obligation created by default");
        assertEq(liquidated, treasury_, "Only failed Treasury proceeds reserved");
        assertEq(
            _payout.pendingRecipientAmount(address(_asset), _recipient),
            keeper_,
            "Only failed keeper allocation pending"
        );
        assertEq(total, total_, "Independent hard-coded reserve total");
        assertEq(_asset.balanceOf(address(_payout)), total_, "Pending payouts fully backed");
        assertEq(
            _inventory.activePrincipalOhm(),
            0,
            "Optional payout failure cannot block default"
        );
        assertEq(
            _asset.balanceOf(_recipient),
            keeperBefore + 7 - keeper_,
            "Only delivered keeper amount received"
        );
        assertEq(
            _asset.balanceOf(_payout.treasury()),
            treasuryBefore + 1_999_999_993 - treasury_,
            "Only delivered Treasury amount received"
        );
        assertEq(_position().principalDue, 0, "Default commits despite optional delivery failure");
        assertEq(_position().collateral, 0, "Collateral cleared despite delivery failure");
        assertEq(
            _depositManager.getOperatorLiabilities(IERC20(address(_asset)), address(_core)),
            0,
            "DM liability released"
        );
        vm.clearMockedCalls();
        _payout.transferPendingPayout(address(_asset), _recipient);
        _payout.transferPendingPayout(address(_asset), _payout.treasury());
        assertEq(
            _asset.balanceOf(address(_payout)),
            0,
            "Later retry drains only backed obligations"
        );
        _payout.transferPendingPayout(address(_asset), _recipient);
        _payout.transferPendingPayout(address(_asset), _payout.treasury());
        assertEq(_asset.balanceOf(_recipient), keeperBefore + 7, "Keeper paid once across retries");
        assertEq(
            _asset.balanceOf(_payout.treasury()),
            treasuryBefore + 1_999_999_993,
            "Treasury paid once across retries"
        );
        (fee, , liquidated, , total) = _payout.pendingAmounts(address(_asset));
        assertEq(fee, 0, "No fee after retries");
        assertEq(liquidated, 0, "Treasury reserve cleared");
        assertEq(total, 0, "All pending reserves cleared");
        assertEq(
            _payout.pendingRecipientAmount(address(_asset), _recipient),
            0,
            "Keeper obligation cleared"
        );
    }

    // Scenarios: BLLIQ-ACTION-I05.
    function test_whenZeroAddressKeeperLiquidates_reverts() public {
        vm.expectCall(
            address(_payout),
            abi.encodeCall(IBurnerLoansPayout.validatePayoutRecipient, (address(0)))
        );
        _expectRejected(
            abi.encodeWithSelector(
                IBurnerLoansPayout.BurnerLoansPayout_InvalidRecipient.selector,
                address(0)
            ),
            _borrowers(),
            address(0)
        );
    }

    // Scenarios: BLLIQ-ACTION-I06.
    function test_whenPayoutKeeperLiquidates_reverts() public {
        vm.expectCall(
            address(_payout),
            abi.encodeCall(IBurnerLoansPayout.validatePayoutRecipient, (address(_payout)))
        );
        _expectRejected(
            abi.encodeWithSelector(
                IBurnerLoansPayout.BurnerLoansPayout_InvalidRecipient.selector,
                address(_payout)
            ),
            _borrowers(),
            address(_payout)
        );
    }

    // Scenarios: BLLIQ-ACTION-P20.
    function test_givenZeroReward_whenKeeperDestinationUnused(bool self_) public {
        address actor = self_ ? address(_payout) : address(0);
        vm.mockCall(
            address(_risk),
            abi.encodeWithSelector(IBurnerLoansRisk.keeperReward.selector),
            abi.encode(uint256(0))
        );
        uint256 treasuryBefore = _asset.balanceOf(_payout.treasury());
        IBurnerLoansCore.LiquidationPreview memory quote = _liquidation.previewLiquidateFor(
            actor,
            address(_asset),
            _borrowers()
        );
        assertEq(quote.keeperReward, 0, "Unused keeper receives no allocation");
        vm.prank(actor);
        _liquidation.liquidate(address(_asset), _borrowers());
        assertEq(_inventory.activePrincipalOhm(), 0, "Zero-reward liquidation defaults debt");
        assertEq(
            _payout.pendingKeeperReward(address(_asset), actor),
            0,
            "Unused destination has no keeper claim"
        );
        (, , uint256 liquidated, , uint256 total) = _payout.pendingAmounts(address(_asset));
        assertEq(liquidated, 0, "Treasury allocation delivered");
        assertEq(total, 0, "No unpaid allocations remain");
        assertEq(_asset.balanceOf(address(_payout)), 0, "No funds retained in Payout");
        assertEq(
            _asset.balanceOf(_payout.treasury()),
            treasuryBefore + 2_000_000_000,
            "Treasury receives all redemption output"
        );
    }
}

// forge-lint: disable-end(literal-instead-of-constant, unused-return)
