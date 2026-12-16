// SPDX-FileCopyrightText: Olympus Association
// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {ReserveBondMarketBatch} from "src/scripts/ops/batches/ReserveBondMarketBatch.sol";

/// @notice Exposes the queued reserve bond actions for unit and fork tests.
contract ReserveBondMarketBatchHarness is ReserveBondMarketBatch {
    /// @notice Build the ordered actions without submitting a transaction.
    ///
    /// @param args_ JSON batch arguments
    function build(string calldata args_) external {
        _prepare(args_);
        _buildActions();
    }

    /// @notice Load the test chain environment and configure the DAO as the batch owner.
    ///
    /// @param args_ JSON batch arguments
    function _prepare(string calldata args_) internal {
        // Forge stores the full env file in the script. This setup runs off-chain in production.
        vm.pauseGasMetering();
        _loadEnv(block.chainid == 11_155_111 ? "sepolia" : "mainnet");
        vm.resumeGasMetering();
        _owner = _envAddressNotZero("olympus.multisig.dao");
        _argsFile = args_;
    }

    /// @notice Count the queued calls.
    ///
    /// @return uint256 Number of calls in the batch
    function actionCount() external view returns (uint256) {
        return _batchTargets.length;
    }

    /// @notice Read a single queued call.
    ///
    /// @param  index_  Zero-based call index
    /// @return address Call target
    /// @return bytes   Encoded call data
    function action(uint256 index_) external view returns (address, bytes memory) {
        return (_batchTargets[index_], _batchData[index_]);
    }

    /// @notice Read all queued calls in execution order.
    ///
    /// @return address[] Call targets
    /// @return bytes[]   Encoded call data
    function actions() external view returns (address[] memory, bytes[] memory) {
        return (_batchTargets, _batchData);
    }
}
