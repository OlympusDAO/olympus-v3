// SPDX-License-Identifier: MIT
pragma solidity >=0.8.24;

// Interfaces
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";

// Libraries
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {BatchScriptV2} from "src/scripts/ops/lib/BatchScriptV2.sol";

/// @notice LiquidatorTask operational controls delegated to burner_loans_admin.
contract BurnerLoansLiquidatorTaskBatch is BatchScriptV2 {
    using SafeCast for uint256;

    /// @notice setScanLimits; downstream validation and pause semantics remain authoritative.
    function setScanLimits(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        console2.log("BurnerLoansLiquidatorTaskBatch: setScanLimits");
        addToBatch(
            _envAddressNotZero("olympus.policies.BurnerLoansLiquidatorTask"),
            abi.encodeCall(
                IBurnerLoansLiquidatorTask.setScanLimits,
                (
                    _readBatchArgUint256("setScanLimits", "maxBorrowersToCheck").toUint16(),
                    _readBatchArgUint256("setScanLimits", "maxBorrowersToLiquidate").toUint8()
                )
            )
        );
        proposeBatch();
    }

    /// @notice setExecutionGasLimit; downstream validation and pause semantics remain authoritative.
    function setExecutionGasLimit(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        console2.log("BurnerLoansLiquidatorTaskBatch: setExecutionGasLimit");
        addToBatch(
            _envAddressNotZero("olympus.policies.BurnerLoansLiquidatorTask"),
            abi.encodeCall(
                IBurnerLoansLiquidatorTask.setExecutionGasLimit,
                (_readBatchArgUint256("setExecutionGasLimit", "executionGasLimit").toUint32())
            )
        );
        proposeBatch();
    }

    /// @notice setNextAssetIndex; downstream validation and pause semantics remain authoritative.
    function setNextAssetIndex(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        console2.log("BurnerLoansLiquidatorTaskBatch: setNextAssetIndex");
        addToBatch(
            _envAddressNotZero("olympus.policies.BurnerLoansLiquidatorTask"),
            abi.encodeCall(
                IBurnerLoansLiquidatorTask.setNextAssetIndex,
                (_readBatchArgUint256("setNextAssetIndex", "index"))
            )
        );
        proposeBatch();
    }

    /// @notice setExpiredAssetCursor; downstream validation and pause semantics remain authoritative.
    function setExpiredAssetCursor(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        console2.log("BurnerLoansLiquidatorTaskBatch: setExpiredAssetCursor");
        addToBatch(
            _envAddressNotZero("olympus.policies.BurnerLoansLiquidatorTask"),
            abi.encodeCall(
                IBurnerLoansLiquidatorTask.setExpiredAssetCursor,
                (
                    _readBatchArgAddress("setExpiredAssetCursor", "asset"),
                    _readBatchArgUint256("setExpiredAssetCursor", "index")
                )
            )
        );
        proposeBatch();
    }

    /// @notice setUnhealthyAssetCursor; downstream validation and pause semantics remain authoritative.
    function setUnhealthyAssetCursor(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        console2.log("BurnerLoansLiquidatorTaskBatch: setUnhealthyAssetCursor");
        addToBatch(
            _envAddressNotZero("olympus.policies.BurnerLoansLiquidatorTask"),
            abi.encodeCall(
                IBurnerLoansLiquidatorTask.setUnhealthyAssetCursor,
                (
                    _readBatchArgAddress("setUnhealthyAssetCursor", "asset"),
                    _readBatchArgUint256("setUnhealthyAssetCursor", "index")
                )
            )
        );
        proposeBatch();
    }
}
