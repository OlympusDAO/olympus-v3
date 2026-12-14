// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansConfig} from "src/policies/interfaces/burnerloans/IBurnerLoansConfig.sol";
import {IBurnerLoansInventory} from "src/policies/interfaces/burnerloans/IBurnerLoansInventory.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";
import {console2} from "@forge-std-1.16.2/console2.sol";
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {BurnerLoansLaunchConfig} from "src/scripts/ops/lib/BurnerLoansLaunchConfig.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Typed admin-only market creation and global-cap actions shared with the launch.
contract BurnerLoansConfigBatch is MultipleActionBatchScript {
    using SafeCast for uint256;

    error BurnerLoansConfigBatch_UnexpectedState(address target, string check);

    struct MarketCheck {
        address config;
        address asset;
        uint128 debtCapOhm;
        IBurnerLoansRisk.AssetRiskConfigInput risk;
        IBurnerLoansRisk.AssetFeeConfig fees;
        bool withdrawAsShares;
    }

    struct GlobalCapCheck {
        address inventory;
        uint128 capOhm;
    }

    MarketCheck[] internal _marketChecks;
    GlobalCapCheck[] internal _globalCapChecks;

    function _appendMarketAsset(
        address config_,
        address asset_,
        uint128 capOhm_,
        IBurnerLoansRisk.AssetRiskConfigInput memory risk_,
        IBurnerLoansRisk.AssetFeeConfig memory fees_,
        bool withdrawAsShares_
    ) internal {
        MarketCheck memory check = MarketCheck({
            config: config_,
            asset: asset_,
            debtCapOhm: capOhm_,
            risk: risk_,
            fees: fees_,
            withdrawAsShares: withdrawAsShares_
        });
        if (IBurnerLoansConfig(config_).isAssetConfigured(asset_)) {
            _checkMarket(check);
            console2.log("Market already matches", asset_);
        } else {
            console2.log("Register market asset and cap (9 decimals)", asset_, capOhm_);
            addToBatch(
                config_,
                abi.encodeCall(
                    IBurnerLoansConfig.addAsset,
                    (asset_, capOhm_, risk_, fees_, withdrawAsShares_)
                )
            );
        }
        _marketChecks.push(check);
    }

    function _appendGlobalDebtCap(address inventory_, uint128 capOhm_) internal {
        if (IBurnerLoansInventory(inventory_).globalDebtCapOhm() != capOhm_) {
            console2.log("Set global debt cap (9 decimals)", inventory_, capOhm_);
            addToBatch(
                inventory_,
                abi.encodeCall(IBurnerLoansInventory.setGlobalDebtCap, (capOhm_))
            );
        } else {
            console2.log("Global debt cap already matches", inventory_, capOhm_);
        }
        _globalCapChecks.push(GlobalCapCheck({inventory: inventory_, capOhm: capOhm_}));
    }

    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function _verifyBurnerLoansConfiguration() internal view {
        uint256 marketCount = _marketChecks.length;
        for (uint256 i; i < marketCount; ++i) {
            _checkMarket(_marketChecks[i]);
        }
        for (uint256 i; i < _globalCapChecks.length; ++i) {
            GlobalCapCheck memory check = _globalCapChecks[i];
            if (IBurnerLoansInventory(check.inventory).globalDebtCapOhm() != check.capOhm)
                revert BurnerLoansConfigBatch_UnexpectedState(check.inventory, "global debt cap");
        }
    }

    // Each off-chain validation must read the actual market settings and fail on a mismatch.
    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function _checkMarket(MarketCheck memory check_) internal view {
        IBurnerLoansConfig config = IBurnerLoansConfig(check_.config);
        if (!config.isAssetConfigured(check_.asset))
            revert BurnerLoansConfigBatch_UnexpectedState(check_.config, "market registration");
        IBurnerLoansCore.AssetConfig memory market = config.getAssetConfig(check_.asset);
        if (
            !market.originationsEnabled ||
            market.withdrawAsShares != check_.withdrawAsShares ||
            market.debtCap != check_.debtCapOhm ||
            market.maxLtvBps != check_.risk.maxLtvBps ||
            market.backingMultiplierBps != check_.risk.backingMultiplierBps ||
            market.keeperRewardBps != check_.risk.keeperRewardBps ||
            market.termLength != check_.risk.termLength ||
            market.maxMaturityHorizon != check_.risk.maxMaturityHorizon ||
            market.maxKeeperReward != check_.risk.maxKeeperReward ||
            keccak256(abi.encode(config.getAssetFeeConfig(check_.asset))) !=
            keccak256(abi.encode(check_.fees))
        ) revert BurnerLoansConfigBatch_UnexpectedState(check_.config, "market configuration");
    }

    function _buildActions() internal virtual override {
        _buildNamedActions(_buildBurnerLoansConfigAction);
        _setPostBatchValidateSelector(this.validateBurnerLoansConfiguration.selector);
        if (_batchTargets.length == 0) _verifyBurnerLoansConfiguration();
    }

    function _buildBurnerLoansConfigAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        if (action == keccak256("addAsset")) {
            string memory root = string.concat(BurnerLoansLaunchConfig.ARGS, ".", path_);
            _appendMarketAsset(
                _envAddressNotZero("olympus.policies.BurnerLoansConfig"),
                _readActionAddress(path_, "asset"),
                _readActionUint256(path_, "debtCapOhm").toUint128(),
                BurnerLoansLaunchConfig.decodeRisk(vm, _argsFile, string.concat(root, ".risk")),
                BurnerLoansLaunchConfig.decodeFees(vm, _argsFile, string.concat(root, ".fees")),
                _readActionBool(path_, "withdrawAsShares")
            );
        } else if (action == keccak256("setGlobalDebtCap")) {
            _appendGlobalDebtCap(
                _envAddressNotZero("olympus.policies.BurnerLoansInventory"),
                _readActionUint256(path_, "capOhm").toUint128()
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    function validateBurnerLoansConfiguration() external view {
        _verifyBurnerLoansConfiguration();
    }
}
