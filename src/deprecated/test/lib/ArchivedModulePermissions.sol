// SPDX-FileCopyrightText: Olympus Association
// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.15;

import {OlympusBoostedLiquidityRegistry} from "src/deprecated/modules/BLREG/OlympusBoostedLiquidityRegistry.sol";
import {OlympusInstructions} from "src/deprecated/modules/INSTR/OlympusInstructions.sol";
import {OlympusRange} from "src/deprecated/modules/RANGE/OlympusRange.sol";
import {OlympusVotes} from "src/deprecated/modules/VOTES/OlympusVotes.sol";

library ArchivedModulePermissions {
    /// @notice Selectors that {OlympusBoostedLiquidityRegistry} gates with the `permissioned`
    ///         modifier.
    /// @return selectors The selectors, in the order the contract declares them.
    function olympusBoostedLiquidityRegistry() internal pure returns (bytes4[] memory selectors) {
        selectors = new bytes4[](2);
        selectors[0] = OlympusBoostedLiquidityRegistry.addVault.selector;
        selectors[1] = OlympusBoostedLiquidityRegistry.removeVault.selector;
    }

    /// @notice Selectors that {OlympusInstructions} gates with the `permissioned` modifier.
    /// @return selectors The selectors, in the order the contract declares them.
    function olympusInstructions() internal pure returns (bytes4[] memory selectors) {
        selectors = new bytes4[](1);
        selectors[0] = OlympusInstructions.store.selector;
    }

    /// @notice Selectors that {OlympusRange} gates with the `permissioned` modifier.
    /// @return selectors The selectors, in the order the contract declares them.
    function olympusRange() internal pure returns (bytes4[] memory selectors) {
        selectors = new bytes4[](6);
        selectors[0] = OlympusRange.updateCapacity.selector;
        selectors[1] = OlympusRange.updatePrices.selector;
        selectors[2] = OlympusRange.regenerate.selector;
        selectors[3] = OlympusRange.updateMarket.selector;
        selectors[4] = OlympusRange.setSpreads.selector;
        selectors[5] = OlympusRange.setThresholdFactor.selector;
    }

    /// @notice Selectors that {OlympusVotes} gates with the `permissioned` modifier.
    /// @return selectors The selectors, in the order the contract declares them.
    function olympusVotes() internal pure returns (bytes4[] memory selectors) {
        selectors = new bytes4[](7);
        selectors[0] = OlympusVotes.deposit.selector;
        selectors[1] = OlympusVotes.mint.selector;
        selectors[2] = OlympusVotes.withdraw.selector;
        selectors[3] = OlympusVotes.redeem.selector;
        selectors[4] = OlympusVotes.transfer.selector;
        selectors[5] = OlympusVotes.transferFrom.selector;
        selectors[6] = OlympusVotes.resetActionTimestamp.selector;
    }
}
