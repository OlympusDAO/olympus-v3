// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {Vm} from "@forge-std-1.16.2/Vm.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";

/// @notice Typed initial-launch settings shared by the batch and independent verifier.
library BurnerLoansLaunchConfig {
    string internal constant ARGS = ".functions[?(@.name == 'sendActions')].args";

    struct Settings {
        string asset;
        string vault;
        string roleArgsFile;
        uint256 backing;
        uint48 cacheMaxAge;
        string operatorName;
        uint256 custodyCap;
        uint256 minimumDeposit;
        uint8 depositPeriod;
        bool requiresShareWithdrawal;
        bool withdrawAsShares;
        uint128 assetDebtCap;
        uint128 globalDebtCap;
        bool sendFeesToDistributor;
        bool sendYieldToDistributor;
    }

    struct TaskLimits {
        uint32 liquidatorExecutionGasLimit;
        uint16 liquidatorMaxBorrowersToCheck;
        uint8 liquidatorMaxBorrowersToLiquidate;
        uint32 yieldExecutionGasLimit;
        uint32 yieldMinimumGasToAttempt;
        uint32 yieldGasReserve;
        uint32 revenueExecutionGasLimit;
        uint32 revenueMinimumGasToAttempt;
        uint32 revenueGasReserve;
    }

    struct Parameters {
        Settings settings;
        IBurnerLoansRisk.AssetRiskConfigInput risk;
        IBurnerLoansRisk.AssetFeeConfig fees;
        TaskLimits taskLimits;
    }

    function decode(Vm vm_, string memory args_) internal pure returns (Parameters memory p) {
        p.settings = abi.decode(
            vm_.parseJsonType(
                args_,
                string.concat(ARGS, ".settings"),
                "Settings(string asset,string vault,string roleArgsFile,uint256 backing,uint48 cacheMaxAge,string operatorName,uint256 custodyCap,uint256 minimumDeposit,uint8 depositPeriod,bool requiresShareWithdrawal,bool withdrawAsShares,uint128 assetDebtCap,uint128 globalDebtCap,bool sendFeesToDistributor,bool sendYieldToDistributor)"
            ),
            (Settings)
        );
        p.risk = decodeRisk(vm_, args_, string.concat(ARGS, ".risk"));
        p.fees = decodeFees(vm_, args_, string.concat(ARGS, ".fees"));
        p.taskLimits = abi.decode(
            vm_.parseJsonType(
                args_,
                string.concat(ARGS, ".taskLimits"),
                "TaskLimits(uint32 liquidatorExecutionGasLimit,uint16 liquidatorMaxBorrowersToCheck,uint8 liquidatorMaxBorrowersToLiquidate,uint32 yieldExecutionGasLimit,uint32 yieldMinimumGasToAttempt,uint32 yieldGasReserve,uint32 revenueExecutionGasLimit,uint32 revenueMinimumGasToAttempt,uint32 revenueGasReserve)"
            ),
            (TaskLimits)
        );
    }

    function decodeRisk(
        Vm vm_,
        string memory args_,
        string memory path_
    ) internal pure returns (IBurnerLoansRisk.AssetRiskConfigInput memory) {
        return
            abi.decode(
                vm_.parseJsonType(
                    args_,
                    path_,
                    "Risk(uint16 maxLtvBps,uint16 backingMultiplierBps,uint16 keeperRewardBps,uint48 termLength,uint48 maxMaturityHorizon,uint128 maxKeeperReward)"
                ),
                (IBurnerLoansRisk.AssetRiskConfigInput)
            );
    }

    function decodeFees(
        Vm vm_,
        string memory args_,
        string memory path_
    ) internal pure returns (IBurnerLoansRisk.AssetFeeConfig memory) {
        return
            abi.decode(
                vm_.parseJsonType(
                    args_,
                    path_,
                    "Fees(uint16 baseFeeBps,uint16 kinkBps,uint16 preKinkSlopeBps,uint16 postKinkSlopeBps)"
                ),
                (IBurnerLoansRisk.AssetFeeConfig)
            );
    }
}
