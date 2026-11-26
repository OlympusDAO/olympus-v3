// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Contracts
import {BurnerLoansLiquidatorTaskProgressTest} from "../fixtures/BurnerLoansLiquidatorTaskProgressTest.sol";

contract BurnerLoansLiquidatorTaskAddAssetRegistrationTest is
    BurnerLoansLiquidatorTaskProgressTest
{
    // Scenarios: BLLIQTASK-ADD-ASSET-P04.
    function test_givenOriginationsDisabled_whenRegisteredAssetAdded() public {
        vm.prank(_fixtureAdmin);
        _config.setAssetOriginationsEnabled(address(_asset), false);
        vm.prank(_fixtureAdmin);
        _task.addAsset(address(_asset));
        assertTrue(_task.isAssetManaged(address(_asset)), "Existing debt remains manageable");
    }
}
