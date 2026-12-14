// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {IAssetManager} from "src/bases/interfaces/IAssetManager.sol";
import {IAssetManagerV1_1} from "src/bases/interfaces/IAssetManagerV1_1.sol";
import {IERC20} from "src/interfaces/IERC20.sol";
import {IERC4626} from "src/interfaces/IERC4626.sol";
import {IDepositManager} from "src/policies/interfaces/deposits/IDepositManager.sol";
import {IDepositManagerV1_1} from "src/policies/interfaces/deposits/IDepositManagerV1_1.sol";
import {console2} from "@forge-std-1.16.2/console2.sol";
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Typed initial custody configuration shared by standalone and launch batches.
contract DepositManagerConfigBatch is MultipleActionBatchScript {
    using SafeCast for uint256;

    error DepositManagerConfigBatch_UnexpectedState(address target, string check);

    struct OperatorNameCheck {
        address manager;
        address operator;
        string name;
    }

    struct CustodyAssetCheck {
        address manager;
        address asset;
        address vault;
        uint256 depositCap;
        uint256 minimumDeposit;
        bool requiresShareWithdrawal;
    }

    struct AssetPeriodCheck {
        address manager;
        address asset;
        uint8 period;
        address operator;
    }

    OperatorNameCheck[] internal _operatorNameChecks;
    CustodyAssetCheck[] internal _custodyAssetChecks;
    AssetPeriodCheck[] internal _assetPeriodChecks;

    function _appendDepositOperatorName(
        address manager_,
        address operator_,
        string memory name_
    ) internal {
        string memory current = IDepositManager(manager_).getOperatorName(operator_);
        if (bytes(current).length == 0) {
            console2.log("Set deposit operator name", manager_, operator_, name_);
            addToBatch(
                manager_,
                abi.encodeCall(IDepositManager.setOperatorName, (operator_, name_))
            );
        } else if (keccak256(bytes(current)) != keccak256(bytes(name_))) {
            revert DepositManagerConfigBatch_UnexpectedState(manager_, "operator name");
        } else {
            console2.log("Deposit operator name already matches", manager_, operator_);
        }
        _operatorNameChecks.push(
            OperatorNameCheck({manager: manager_, operator: operator_, name: name_})
        );
    }

    function _appendCustodyAsset(
        address manager_,
        address asset_,
        address vault_,
        uint256 depositCap_,
        uint256 minimumDeposit_,
        bool requiresShareWithdrawal_
    ) internal {
        CustodyAssetCheck memory check = CustodyAssetCheck({
            manager: manager_,
            asset: asset_,
            vault: vault_,
            depositCap: depositCap_,
            minimumDeposit: minimumDeposit_,
            requiresShareWithdrawal: requiresShareWithdrawal_
        });
        IAssetManager.AssetConfiguration memory configuration = IAssetManager(manager_)
            .getAssetConfiguration(IERC20(asset_));
        if (configuration.isConfigured) {
            _checkCustodyAsset(check, configuration);
            console2.log("Custody asset already matches", asset_);
        } else {
            console2.log("Register custody asset and vault", asset_, vault_);
            console2.log("Custody cap / minimum (asset decimals)", depositCap_, minimumDeposit_);
            addToBatch(
                manager_,
                abi.encodeCall(
                    IDepositManagerV1_1.addAsset,
                    (
                        IERC20(asset_),
                        IERC4626(vault_),
                        depositCap_,
                        minimumDeposit_,
                        requiresShareWithdrawal_
                    )
                )
            );
        }
        _custodyAssetChecks.push(check);
    }

    function _appendDepositAssetPeriod(
        address manager_,
        address asset_,
        uint8 period_,
        address operator_
    ) internal {
        IDepositManager.AssetPeriodStatus memory status = IDepositManager(manager_).isAssetPeriod(
            IERC20(asset_),
            period_,
            operator_
        );
        if (status.isConfigured) {
            if (!status.isEnabled)
                revert DepositManagerConfigBatch_UnexpectedState(manager_, "asset period disabled");
            console2.log("Receipt period already matches", asset_, period_, operator_);
        } else {
            console2.log("Register receipt period", asset_, period_, operator_);
            addToBatch(
                manager_,
                abi.encodeCall(IDepositManager.addAssetPeriod, (IERC20(asset_), period_, operator_))
            );
        }
        _assetPeriodChecks.push(
            AssetPeriodCheck({
                manager: manager_,
                asset: asset_,
                period: period_,
                operator: operator_
            })
        );
    }

    // These readbacks run after the atomic batch simulation.
    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function _verifyDepositManagerConfiguration() internal view {
        for (uint256 i; i < _operatorNameChecks.length; ++i) {
            OperatorNameCheck memory check = _operatorNameChecks[i];
            if (
                keccak256(bytes(IDepositManager(check.manager).getOperatorName(check.operator))) !=
                keccak256(bytes(check.name))
            ) revert DepositManagerConfigBatch_UnexpectedState(check.manager, "operator name");
        }
        for (uint256 i; i < _custodyAssetChecks.length; ++i) {
            CustodyAssetCheck memory check = _custodyAssetChecks[i];
            IAssetManager.AssetConfiguration memory configuration = IAssetManager(check.manager)
                .getAssetConfiguration(IERC20(check.asset));
            _checkCustodyAsset(check, configuration);
        }
        for (uint256 i; i < _assetPeriodChecks.length; ++i) {
            AssetPeriodCheck memory check = _assetPeriodChecks[i];
            IDepositManager.AssetPeriodStatus memory status = IDepositManager(check.manager)
                .isAssetPeriod(IERC20(check.asset), check.period, check.operator);
            if (!status.isConfigured || !status.isEnabled)
                revert DepositManagerConfigBatch_UnexpectedState(check.manager, "asset period");
        }
    }

    // Each off-chain validation must read the actual custody config and fail on a mismatch.
    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function _checkCustodyAsset(
        CustodyAssetCheck memory check_,
        IAssetManager.AssetConfiguration memory configuration_
    ) internal view {
        if (
            !configuration_.isConfigured ||
            configuration_.vault != check_.vault ||
            configuration_.depositCap != check_.depositCap ||
            configuration_.minimumDeposit != check_.minimumDeposit ||
            IAssetManagerV1_1(check_.manager).isAssetShareWithdrawalRequired(
                IERC20(check_.asset)
            ) !=
            check_.requiresShareWithdrawal
        )
            revert DepositManagerConfigBatch_UnexpectedState(
                check_.manager,
                "custody asset configuration"
            );
    }

    function _buildActions() internal virtual override {
        _buildNamedActions(_buildDepositManagerAction);
        _setPostBatchValidateSelector(this.validateDepositManagerConfiguration.selector);
        if (_batchTargets.length == 0) _verifyDepositManagerConfiguration();
    }

    function _buildDepositManagerAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        address manager = _readActionAddress(path_, "target");
        if (action == keccak256("setOperatorName")) {
            _appendDepositOperatorName(
                manager,
                _readActionAddress(path_, "operator"),
                _readActionString(path_, "name")
            );
        } else if (action == keccak256("addAsset")) {
            // Explicit zero vault is the supported idle-custody form; other addresses must resolve.
            string memory vaultKey = _readActionString(path_, "vault");
            address vault = keccak256(bytes(vaultKey)) ==
                keccak256("0x0000000000000000000000000000000000000000")
                ? address(0)
                : _resolveActionAddress(vaultKey);
            _appendCustodyAsset(
                manager,
                _readActionAddress(path_, "asset"),
                vault,
                _readActionUint256(path_, "depositCap"),
                _readActionUint256(path_, "minimumDeposit"),
                _readActionBool(path_, "requiresShareWithdrawal")
            );
        } else if (action == keccak256("addAssetPeriod")) {
            _appendDepositAssetPeriod(
                manager,
                _readActionAddress(path_, "asset"),
                _readActionUint256(path_, "depositPeriod").toUint8(),
                _readActionAddress(path_, "operator")
            );
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    function validateDepositManagerConfiguration() external view {
        _verifyDepositManagerConfiguration();
    }
}
