// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.20;

import {IAssetManager} from "src/bases/interfaces/IAssetManager.sol";
import {IDepositManager} from "src/policies/interfaces/deposits/IDepositManager.sol";

import {ConvertibleDepositFacilityTest} from "src/test/policies/ConvertibleDepositFacility/ConvertibleDepositFacilityTest.sol";

contract DepositManagerDepositFacilityIntegrationTest is ConvertibleDepositFacilityTest {
    // Scenarios: DM-DEPOSIT-T02.
    function test_givenRealDepositManagerNamespaceHasLoss_whenDepositing_revertsAndRollsBack(
        bool wrapped_
    ) public givenLocallyActive {
        reserveToken.mint(recipient, 108);
        vm.prank(recipient);
        reserveToken.approve(address(depositManager), 108);
        vm.prank(recipient);
        facility.deposit(iReserveToken, PERIOD_MONTHS, 100, wrapped_);
        reserveToken.burn(address(vault), 20);
        uint256 wrappedSupply = _getWrappedReceiptToken(iReserveToken, PERIOD_MONTHS).totalSupply();

        // 100 shares now represent 80 assets; input 8 buys 10 shares and 8 new liabilities.
        vm.expectRevert(
            abi.encodeWithSelector(
                IDepositManager.DepositManager_Insolvent.selector,
                address(reserveToken),
                uint256(108),
                uint256(88),
                uint256(0)
            )
        );
        vm.prank(recipient);
        facility.deposit(iReserveToken, PERIOD_MONTHS, 8, wrapped_);

        assertEq(reserveToken.balanceOf(recipient), 8, "Payer balance rolls back");
        assertEq(
            reserveToken.allowance(recipient, address(depositManager)),
            8,
            "Payer allowance rolls back"
        );
        assertEq(reserveToken.balanceOf(address(vault)), 80, "Vault backing rolls back");
        assertEq(reserveToken.balanceOf(address(depositManager)), 0, "No manager residual");
        assertEq(reserveToken.balanceOf(address(facility)), 0, "No facility residual");
        assertEq(vault.balanceOf(address(depositManager)), 100, "Physical custody rolls back");
        assertEq(vault.totalSupply(), 100, "Vault share supply rolls back");
        (uint256 shares, uint256 assets) = depositManager.getOperatorAssets(
            iReserveToken,
            address(facility)
        );
        assertEq(shares, 100, "Facility recorded shares roll back");
        assertEq(assets, 80, "Facility custody value rolls back");
        assertEq(
            depositManager.getOperatorLiabilities(iReserveToken, address(facility)),
            100,
            "Liabilities roll back"
        );
        assertEq(
            depositManager.getBorrowedAmount(iReserveToken, address(facility)),
            0,
            "No borrowed principal"
        );
        assertEq(
            depositManager.getAssetDepositCapStatus(iReserveToken).utilization,
            100,
            "Cap utilization rolls back"
        );
        _assertReceiptTokenBalance(recipient, 100, wrapped_);
        assertEq(
            _getWrappedReceiptToken(iReserveToken, PERIOD_MONTHS).totalSupply(),
            wrappedSupply,
            "Wrapper supply rolls back"
        );
        assertEq(convertibleDepositPositions.getPositionCount(), 0, "No DEPOS position created");
        assertEq(
            convertibleDepositPositions.getUserPositionIds(recipient).length,
            0,
            "No user position index"
        );
    }

    // Scenarios: DM-DEPOSIT-T03.
    function test_givenRealDepositManagerNamespaceHasLoss_whenCreatingPosition_revertsAndRollsBack(
        bool wrapped_
    ) public givenLocallyActive {
        reserveToken.mint(recipient, 108);
        vm.prank(recipient);
        reserveToken.approve(address(depositManager), 108);
        vm.prank(recipient);
        facility.deposit(iReserveToken, PERIOD_MONTHS, 100, wrapped_);
        reserveToken.burn(address(vault), 20);
        uint256 wrappedSupply = _getWrappedReceiptToken(iReserveToken, PERIOD_MONTHS).totalSupply();

        vm.expectRevert(
            abi.encodeWithSelector(
                IDepositManager.DepositManager_Insolvent.selector,
                address(reserveToken),
                uint256(108),
                uint256(88),
                uint256(0)
            )
        );
        // The real facility calls the real DepositManager before minting a DEPOS position.
        _createPosition(recipient, 8, CONVERSION_PRICE, false, wrapped_);

        assertEq(reserveToken.balanceOf(recipient), 8, "Payer balance rolls back");
        assertEq(
            reserveToken.allowance(recipient, address(depositManager)),
            8,
            "Payer allowance rolls back"
        );
        assertEq(reserveToken.balanceOf(address(vault)), 80, "Vault backing rolls back");
        assertEq(reserveToken.balanceOf(address(depositManager)), 0, "No manager residual");
        assertEq(reserveToken.balanceOf(address(facility)), 0, "No facility residual");
        assertEq(vault.balanceOf(address(depositManager)), 100, "Physical custody rolls back");
        assertEq(vault.totalSupply(), 100, "Vault share supply rolls back");
        (uint256 shares, uint256 assets) = depositManager.getOperatorAssets(
            iReserveToken,
            address(facility)
        );
        assertEq(shares, 100, "Facility recorded shares roll back");
        assertEq(assets, 80, "Facility custody value rolls back");
        assertEq(
            depositManager.getOperatorLiabilities(iReserveToken, address(facility)),
            100,
            "Liabilities roll back"
        );
        assertEq(
            depositManager.getBorrowedAmount(iReserveToken, address(facility)),
            0,
            "No borrowed principal"
        );
        assertEq(
            depositManager.getAssetDepositCapStatus(iReserveToken).utilization,
            100,
            "Cap utilization rolls back"
        );
        _assertReceiptTokenBalance(recipient, 100, wrapped_);
        assertEq(
            _getWrappedReceiptToken(iReserveToken, PERIOD_MONTHS).totalSupply(),
            wrappedSupply,
            "Wrapper supply rolls back"
        );
        assertEq(convertibleDepositPositions.getPositionCount(), 0, "No DEPOS position created");
        assertEq(
            convertibleDepositPositions.getUserPositionIds(recipient).length,
            0,
            "No user position index"
        );
        _assertMintApproval(0);
    }

    function test_givenTwoFacilities_whenSharedAssetCapIsFilled_rejectsFurtherDeposit() public {
        uint256 depositCap = RESERVE_TOKEN_AMOUNT * 2;
        vm.startPrank(admin);
        facility.enable("");
        depositManager.setAssetDepositCap(iReserveToken, depositCap);
        vm.stopPrank();

        reserveToken.mint(recipient, RESERVE_TOKEN_AMOUNT);
        reserveToken.mint(recipientTwo, RESERVE_TOKEN_AMOUNT + 1);
        vm.prank(recipient);
        reserveToken.approve(address(depositManager), RESERVE_TOKEN_AMOUNT);
        vm.prank(recipientTwo);
        reserveToken.approve(address(depositManager), RESERVE_TOKEN_AMOUNT + 1);

        vm.prank(recipient);
        (, uint256 firstCredit) = facility.deposit(
            iReserveToken,
            PERIOD_MONTHS,
            RESERVE_TOKEN_AMOUNT,
            false
        );
        vm.prank(recipientTwo);
        (, uint256 secondCredit) = facilityTwo.deposit(
            iReserveToken,
            PERIOD_MONTHS,
            RESERVE_TOKEN_AMOUNT,
            false
        );

        assertEq(firstCredit, RESERVE_TOKEN_AMOUNT, "first facility credit");
        assertEq(secondCredit, RESERVE_TOKEN_AMOUNT, "second facility credit");
        assertEq(
            depositManager.getAssetDepositCapStatus(iReserveToken).utilization,
            depositCap,
            "shared asset-cap utilization"
        );

        vm.prank(recipientTwo);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAssetManager.AssetManager_DepositCapExceeded.selector,
                address(iReserveToken),
                depositCap,
                depositCap
            )
        );
        facilityTwo.deposit(iReserveToken, PERIOD_MONTHS, 1, false);

        assertEq(reserveToken.balanceOf(recipientTwo), 1, "rejected deposit rolled back");
    }
}
