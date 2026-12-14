// SPDX-License-Identifier: Unlicense
// Off-chain construction and validation intentionally fail fast on the finite reviewed launch graph.
// Parameters remain explicit so the proposed values and post-batch expectations are auditable.
/// forge-lint: disable-start(calls-loop,require-revert-in-loop,literal-instead-of-constant)
pragma solidity ^0.8.24;

import {IERC20} from "src/interfaces/IERC20.sol";
import {IERC4626} from "src/interfaces/IERC4626.sol";
import {IAssetManager} from "src/bases/interfaces/IAssetManager.sol";
import {IEnablerV2} from "src/bases/interfaces/IEnablerV2.sol";
import {IBackingOracle} from "src/policies/interfaces/IBackingOracle.sol";
import {IConfigOperator} from "src/policies/interfaces/utils/IConfigOperator.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {IPeriodicTaskManager} from "src/bases/interfaces/IPeriodicTaskManager.sol";
import {IRevenueDistributor} from "src/policies/interfaces/IRevenueDistributor.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansConfig} from "src/policies/interfaces/burnerloans/IBurnerLoansConfig.sol";
import {IBurnerLoansInventory} from "src/policies/interfaces/burnerloans/IBurnerLoansInventory.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";
import {IBurnerLoansPayout} from "src/policies/interfaces/burnerloans/IBurnerLoansPayout.sol";
import {IBurnerLoansLiquidatorTask} from "src/policies/interfaces/burnerloans/IBurnerLoansLiquidatorTask.sol";
import {IBurnerLoansYieldClaimerTask} from "src/policies/interfaces/burnerloans/IBurnerLoansYieldClaimerTask.sol";
import {IPRICEv2} from "src/modules/PRICE/IPRICE.v2.sol";
import {MINTRv1} from "src/modules/MINTR/MINTR.v1.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";
import {Kernel, Policy, toKeycode} from "src/Kernel.sol";
import {ConfigOperatorBatch} from "src/scripts/ops/batches/ConfigOperatorBatch.sol";
import {DepositManagerConfigBatch} from "src/scripts/ops/batches/DepositManagerConfigBatch.sol";
import {BurnerLoansConfigBatch} from "src/scripts/ops/batches/BurnerLoansConfigBatch.sol";
import {BurnerLoansLaunchConfig} from "src/scripts/ops/lib/BurnerLoansLaunchConfig.sol";
import {ChainUtils} from "src/scripts/ops/lib/ChainUtils.sol";
import {RolesAdmin} from "src/policies/RolesAdmin.sol";
import {RevenueDistributorTask} from "src/policies/RevenueDistributorTask.sol";
import {console2} from "@forge-std-1.16.2/console2.sol";

/// @notice Resumable Sepolia initialization through the DAO Safe, in the reviewed Activator order.
/// @dev DAO handoff, Kernel membership and PRICE registration must already be complete.
///      Mainnet launches use the production Activator.
contract BurnerLoansSepoliaBatch is
    ConfigOperatorBatch,
    DepositManagerConfigBatch,
    BurnerLoansConfigBatch
{
    error UnexpectedState(string check);

    struct RoleGrant {
        string action;
        string holder;
        string role;
    }

    BurnerLoansLaunchConfig.Parameters internal _launch;
    Kernel internal _kernel;
    address internal _asset;
    address internal _vault;
    address internal _core;
    address internal _config;
    address internal _inventory;
    address internal _payout;
    address internal _risk;
    address internal _manager;
    address internal _backing;
    address internal _cache;
    address internal _distributor;
    address internal _auth;
    address internal _liquidatorTask;
    address[] internal _enableTargets;
    bool internal _heartAlreadyConfigured;

    function _buildActions()
        internal
        override(ConfigOperatorBatch, DepositManagerConfigBatch, BurnerLoansConfigBatch)
    {
        _launch = BurnerLoansLaunchConfig.decode(vm, _argsFile);
        _loadGraph();
        _validateRoles();
        _configureServices();
        _configureMarket();
        _configureAutomation();
        if (
            _batchTargets.length != 0 &&
            (_heartAlreadyConfigured ||
                IBurnerLoansInventory(_inventory).activePrincipalOhm() != 0 ||
                IBurnerLoansInventory(_inventory).suppliedIdleOhm() != 0)
        ) revert UnexpectedState("completed or in-use launch differs");
        _setPostBatchValidateSelector(this.verify.selector);
        if (_batchTargets.length == 0) verify();
    }

    function _loadGraph() internal {
        _kernel = Kernel(_envAddressNotZero("olympus.Kernel"));
        if (block.chainid != ChainUtils.CHAIN_SEPOLIA)
            revert UnexpectedState("Sepolia launch required");
        if (
            !_isMultiSig ||
            _owner != _kernel.executor() ||
            _owner != _envAddressNotZero("olympus.multisig.dao") ||
            RolesAdmin(_envAddressNotZero("olympus.policies.RolesAdmin")).admin() != _owner
        ) revert UnexpectedState("DAO Safe required");
        _asset = _envAddressNotZero(_launch.settings.asset);
        _vault = _envAddressNotZero(_launch.settings.vault);
        IPRICEv2 price = IPRICEv2(address(_kernel.getModuleForKeycode(toKeycode("PRICE"))));
        if (
            address(price) != _envAddressNotZero("olympus.modules.OlympusPriceV1") ||
            !price.isAssetApproved(_asset) ||
            !price.isAssetApproved(_vault) ||
            price.getPrice(_asset) == 0 ||
            price.getPrice(_vault) == 0 ||
            IERC4626(_vault).asset() != _asset ||
            IERC20(_asset).decimals() != 18 ||
            IERC4626(_vault).decimals() != 18 ||
            address(_kernel.getModuleForKeycode(toKeycode("FLOAN"))) !=
            _envAddressNotZero("olympus.modules.OlympusFixedTermLoan")
        ) revert UnexpectedState("PRICE, collateral, FLOAN");
        _core = _activePolicy("BurnerLoansCore");
        _config = _activePolicy("BurnerLoansConfig");
        _inventory = _activePolicy("BurnerLoansInventory");
        _payout = _activePolicy("BurnerLoansPayout");
        _risk = _activePolicy("BurnerLoansRisk");
        _manager = _activePolicy("DepositManager");
        _backing = _activePolicy("BackingOracle");
        _cache = _activePolicy("PriceCache");
        _distributor = _activePolicy("RevenueDistributor");
        _auth = _envAddressNotZero("olympus.periphery.BurnerLoansAuth");
        uint256 marketCount = IBurnerLoansCore(_core).getAssetCount();
        IERC20[] memory custodyAssets = IAssetManager(_manager).getConfiguredAssets();
        if (
            _manager == _envAddressNotZero("olympus.policies.DepositManagerv1_0") ||
            IBurnerLoansCore(_core).depositManager() != _manager ||
            IBurnerLoansRisk(_risk).backingOracle() != _backing ||
            IBurnerLoansRisk(_risk).priceCacheMaxAge() != _launch.settings.cacheMaxAge ||
            marketCount > 1 ||
            (marketCount == 1 && IBurnerLoansCore(_core).getAssetAt(0) != _asset) ||
            (marketCount == 1) != IBurnerLoansConfig(_config).isAssetConfigured(_asset) ||
            custodyAssets.length > 1 ||
            (custodyAssets.length == 1 && address(custodyAssets[0]) != _asset)
        ) revert UnexpectedState("lending graph");
    }

    function _activePolicy(string memory name_) internal view returns (address target) {
        target = _envAddressNotZero(string.concat("olympus.policies.", name_));
        if (
            target.code.length == 0 ||
            address(Policy(target).kernel()) != address(_kernel) ||
            !_kernel.isPolicyActive(Policy(target))
        ) revert UnexpectedState(name_);
    }

    function _validateRoles() internal {
        ROLESv1 roles = ROLESv1(address(_kernel.getModuleForKeycode(toKeycode("ROLES"))));
        roles.requireRole("admin", _owner);
        // Read the same role-grant args used by RolesAdminBatch.
        // forge-lint: disable-next-line(unsafe-cheatcode)
        string memory roleArgs = vm.readFile(_launch.settings.roleArgsFile);
        RoleGrant[] memory grants = abi.decode(
            vm.parseJsonTypeArray(
                roleArgs,
                string.concat(BurnerLoansLaunchConfig.ARGS, ".actions"),
                "RoleGrant(string action,string holder,string role)"
            ),
            (RoleGrant[])
        );
        if (grants.length != 11) revert UnexpectedState("launch role grants");
        bytes32[] memory seen = new bytes32[](grants.length);
        for (uint256 i; i < grants.length; ++i) {
            RoleGrant memory grant = grants[i];
            bytes memory name = bytes(grant.role);
            if (
                keccak256(bytes(grant.action)) != keccak256("grantRole") ||
                name.length == 0 ||
                name.length > 32
            ) revert UnexpectedState("launch role grant");
            address holder = _envAddressNotZero(grant.holder);
            // The length check above ensures safe conversion to the role key.
            // forge-lint: disable-next-line(unsafe-typecast)
            bytes32 role = bytes32(name);
            bytes32 key = keccak256(abi.encode(holder, role));
            for (uint256 j; j < i; ++j) {
                if (seen[j] == key) revert UnexpectedState("duplicate launch role grant");
            }
            seen[i] = key;
            console2.log("Require launch role", grant.role, holder);
            roles.requireRole(role, holder);
        }
    }

    function _enable(address target_, bytes memory data_) internal {
        _enableTargets.push(target_);
        if (IEnabler(target_).isEnabled()) {
            console2.log("Already enabled", target_);
            return;
        }
        // A paused policy is not a fresh initialization. Use the reviewed re-enable workflow.
        if (IEnablerV2(target_).lastTransitionAt() != 0)
            revert UnexpectedState("policy previously disabled");
        console2.log("Enable", target_);
        addToBatch(target_, abi.encodeCall(IEnabler.enable, (data_)));
    }

    function _bind(address target_, address controller_) internal {
        address current = IConfigOperator(target_).configOperator();
        if (current != address(0) && current != controller_)
            revert UnexpectedState("conflicting config operator");
        _appendConfigOperator(target_, controller_);
    }

    function _appendAddressBinding(
        address target_,
        address current_,
        address expected_,
        bytes memory data_,
        string memory check_
    ) internal {
        if (current_ == expected_) {
            console2.log("Graph binding already matches", target_, expected_);
        } else {
            if (current_ != address(0)) revert UnexpectedState(check_);
            console2.log(check_, target_, expected_);
            addToBatch(target_, data_);
        }
    }

    function _appendForwarding(
        bool current_,
        bool expected_,
        bytes memory data_,
        string memory check_
    ) internal {
        if (current_ == expected_) return;
        if (current_) revert UnexpectedState(check_);
        console2.log(check_);
        addToBatch(_payout, data_);
    }

    function _verifyTreasuryRoute(address asset_) internal view {
        IRevenueDistributor distributor = IRevenueDistributor(_distributor);
        (uint16 bps, IRevenueDistributor.AssetRoute[] memory routes) = distributor
            .getAssetDistribution(asset_);
        if (
            distributor.assetState(asset_) != IRevenueDistributor.AssetState.Active ||
            bps != 0 ||
            routes.length != 0
        ) revert UnexpectedState("Treasury-only route");
    }

    function _appendTreasuryRoute(address asset_) internal {
        if (
            IRevenueDistributor(_distributor).assetState(asset_) !=
            IRevenueDistributor.AssetState.NeverListed
        ) {
            _verifyTreasuryRoute(asset_);
            console2.log("Treasury-only route already matches", asset_);
        } else {
            IRevenueDistributor.AssetRoute[] memory routes = new IRevenueDistributor.AssetRoute[](
                0
            );
            console2.log("Set Treasury-only route", asset_);
            addToBatch(
                _distributor,
                abi.encodeCall(IRevenueDistributor.setAssetRoutes, (asset_, 0, routes))
            );
        }
    }

    function _configureServices() internal {
        address backingQueue = _activePolicy("BackingOracleConfigTimelock");
        _bind(_backing, backingQueue);
        if (
            IEnabler(_backing).isEnabled() &&
            IBackingOracle(_backing).backing() != _launch.settings.backing
        ) revert UnexpectedState("backing configuration");
        console2.log("Initial backing (18 decimals)", _launch.settings.backing);
        _enable(_backing, abi.encode(_launch.settings.backing));
        _enable(backingQueue, "");
        // forge-lint: disable-next-line(unused-return)
        (address auth, ) = IBurnerLoansCore(_core).authConfig();
        _appendAddressBinding(
            _core,
            auth,
            _auth,
            abi.encodeCall(IBurnerLoansCore.setAuth, (_auth)),
            "Core Auth"
        );
        _bind(_core, _config);
        _bind(_risk, _activePolicy("BurnerLoansRiskConfigTimelock"));
        _bind(_inventory, _activePolicy("BurnerLoansInventoryConfigTimelock"));
        _bind(_payout, _activePolicy("BurnerLoansPayoutConfigTimelock"));
        _enable(_cache, "");
        _enable(_distributor, "");
        _bind(_distributor, _activePolicy("RevenueDistributorConfigTimelock"));
        address[] memory activeAssets = IRevenueDistributor(_distributor).getActiveAssets();
        for (uint256 i; i < activeAssets.length; ++i) {
            if (activeAssets[i] != _asset && activeAssets[i] != _vault)
                revert UnexpectedState("unexpected revenue route");
        }
        _appendTreasuryRoute(_asset);
        _appendTreasuryRoute(_vault);
        _enable(_manager, "");
        _bind(_manager, _activePolicy("DepositManagerConfigTimelock"));
        _enable(_inventory, "");
        _enable(_payout, "");
        _enable(_risk, "");
        // DeployV3 sets the cache max age; _loadGraph checks the reviewed value.
        _appendAddressBinding(
            _risk,
            IBurnerLoansRisk(_risk).priceCache(),
            _cache,
            abi.encodeCall(IBurnerLoansRisk.setPriceCache, (_cache)),
            "Risk cache"
        );
        _appendAddressBinding(
            _payout,
            IBurnerLoansPayout(_payout).revenueDistributor(),
            _distributor,
            abi.encodeCall(IBurnerLoansPayout.setRevenueDistributor, (_distributor)),
            "Payout distributor"
        );
        _appendForwarding(
            IBurnerLoansPayout(_payout).sendFeesToDistributor(),
            _launch.settings.sendFeesToDistributor,
            abi.encodeCall(
                IBurnerLoansPayout.setSendFeesToDistributor,
                (_launch.settings.sendFeesToDistributor)
            ),
            "Payout fee forwarding"
        );
        _appendForwarding(
            IBurnerLoansPayout(_payout).sendYieldToDistributor(),
            _launch.settings.sendYieldToDistributor,
            abi.encodeCall(
                IBurnerLoansPayout.setSendYieldToDistributor,
                (_launch.settings.sendYieldToDistributor)
            ),
            "Payout yield forwarding"
        );
        _appendAddressBinding(
            _core,
            IBurnerLoansCore(_core).inventory(),
            _inventory,
            abi.encodeCall(IBurnerLoansCore.setInventory, (_inventory)),
            "Core Inventory"
        );
        _appendAddressBinding(
            _core,
            IBurnerLoansCore(_core).payout(),
            _payout,
            abi.encodeCall(IBurnerLoansCore.setPayout, (_payout)),
            "Core Payout"
        );
        _appendAddressBinding(
            _core,
            IBurnerLoansCore(_core).risk(),
            _risk,
            abi.encodeCall(IBurnerLoansCore.setRisk, (_risk)),
            "Core Risk"
        );
        _enable(_core, "");
        _enable(_config, "");
        _bind(_config, _activePolicy("BurnerLoansConfigTimelock"));
        _enable(_activePolicy("BurnerLoansCollateral"), "");
        _enable(_activePolicy("BurnerLoansDebt"), "");
        _enable(_activePolicy("BurnerLoansLiquidate"), "");
        _appendDepositOperatorName(_manager, _core, _launch.settings.operatorName);
    }

    function _configureMarket() internal {
        _appendCustodyAsset(
            _manager,
            _asset,
            _vault,
            _launch.settings.custodyCap,
            _launch.settings.minimumDeposit,
            _launch.settings.requiresShareWithdrawal
        );
        _appendDepositAssetPeriod(_manager, _asset, _launch.settings.depositPeriod, _core);
        _appendMarketAsset(
            _config,
            _asset,
            _launch.settings.assetDebtCap,
            _launch.risk,
            _launch.fees,
            _launch.settings.withdrawAsShares
        );
        uint128 currentGlobalCap = IBurnerLoansInventory(_inventory).globalDebtCapOhm();
        if (currentGlobalCap != 0 && currentGlobalCap != _launch.settings.globalDebtCap)
            revert UnexpectedState("conflicting global debt cap");
        _appendGlobalDebtCap(_inventory, _launch.settings.globalDebtCap);
        // Backing queue and Core's Config are already enabled; arm the remaining six queues.
        _enable(_activePolicy("DepositManagerConfigTimelock"), "");
        _enable(_activePolicy("BurnerLoansConfigTimelock"), "");
        _enable(_activePolicy("BurnerLoansRiskConfigTimelock"), "");
        _enable(_activePolicy("BurnerLoansPayoutConfigTimelock"), "");
        _enable(_activePolicy("BurnerLoansInventoryConfigTimelock"), "");
        _enable(_activePolicy("RevenueDistributorConfigTimelock"), "");
    }

    function _configureAutomation() internal {
        _liquidatorTask = _activePolicy("BurnerLoansLiquidatorTask");
        address yieldTask = _activePolicy("BurnerLoansYieldClaimerTask");
        address revenueTask = _activePolicy("RevenueDistributorTask");
        address heartAddress = _envAddressNotZero("olympus.policies.OlympusHeart");
        IPeriodicTaskManager heart = IPeriodicTaskManager(heartAddress);
        if (
            !IEnabler(heartAddress).isEnabled() ||
            IEnabler(_envAddressNotZero("olympus.policies.EmissionManager")).isEnabled()
        ) revert UnexpectedState("Heart/task state");
        bool hasLiquidator = heart.hasPeriodicTask(_liquidatorTask);
        bool hasYield = heart.hasPeriodicTask(yieldTask);
        bool hasRevenue = heart.hasPeriodicTask(revenueTask);
        if (hasLiquidator || hasYield || hasRevenue) {
            (address[] memory tasks, bytes4[] memory selectors) = heart.getPeriodicTasks();
            if (
                !(hasLiquidator && hasYield && hasRevenue) ||
                tasks.length != 9 ||
                selectors.length != 9 ||
                tasks[3] != _liquidatorTask ||
                tasks[4] != yieldTask ||
                tasks[5] != revenueTask ||
                selectors[3] != bytes4(0) ||
                selectors[4] != bytes4(0) ||
                selectors[5] != bytes4(0)
            ) revert UnexpectedState("conflicting Heart task list");
            _heartAlreadyConfigured = true;
        } else if (heart.getPeriodicTaskCount() != 6) {
            revert UnexpectedState("Heart baseline count");
        }
        // The deployment sequence sets the gas and scan limits. Verify those values instead
        // of issuing redundant setters. Register the asset and enable before Heart insertion.
        IBurnerLoansLiquidatorTask liquidator = IBurnerLoansLiquidatorTask(_liquidatorTask);
        IBurnerLoansYieldClaimerTask yieldClaimer = IBurnerLoansYieldClaimerTask(yieldTask);
        RevenueDistributorTask revenue = RevenueDistributorTask(revenueTask);
        if (
            liquidator.executionGasLimit() != _launch.taskLimits.liquidatorExecutionGasLimit ||
            liquidator.maxBorrowersToCheck() != _launch.taskLimits.liquidatorMaxBorrowersToCheck ||
            liquidator.maxBorrowersToLiquidate() !=
            _launch.taskLimits.liquidatorMaxBorrowersToLiquidate ||
            yieldClaimer.executionGasLimit() != _launch.taskLimits.yieldExecutionGasLimit ||
            yieldClaimer.minimumGasToAttempt() != _launch.taskLimits.yieldMinimumGasToAttempt ||
            yieldClaimer.gasReserve() != _launch.taskLimits.yieldGasReserve ||
            revenue.executionGasLimit() != _launch.taskLimits.revenueExecutionGasLimit ||
            revenue.minimumGasToAttempt() != _launch.taskLimits.revenueMinimumGasToAttempt ||
            revenue.gasReserve() != _launch.taskLimits.revenueGasReserve
        ) revert UnexpectedState("task deployment parameters");
        address[] memory liquidatorAssets = liquidator.getAssets();
        if (liquidatorAssets.length == 0) {
            console2.log("Register collateral asset for liquidation scan", _asset);
            addToBatch(
                _liquidatorTask,
                abi.encodeCall(IBurnerLoansLiquidatorTask.addAsset, (_asset))
            );
        } else if (
            liquidatorAssets.length != 1 ||
            liquidatorAssets[0] != _asset ||
            !liquidator.isAssetManaged(_asset)
        ) {
            revert UnexpectedState("conflicting liquidator assets");
        } else {
            console2.log("Liquidator asset already matches", _asset);
        }
        _enable(_liquidatorTask, "");
        _enable(yieldTask, "");
        _enable(revenueTask, "");
    }

    function verify() public view {
        for (uint256 i; i < _enableTargets.length; ++i) {
            if (!IEnabler(_enableTargets[i]).isEnabled()) revert UnexpectedState("enablement");
        }
        if (!IBurnerLoansLiquidatorTask(_liquidatorTask).isAssetManaged(_asset))
            revert UnexpectedState("liquidator asset");
        _verifyConfigOperators();
        _verifyDepositManagerConfiguration();
        _verifyBurnerLoansConfiguration();
        _verifyTreasuryRoute(_asset);
        _verifyTreasuryRoute(_vault);
        if (IRevenueDistributor(_distributor).getActiveAssets().length != 2)
            revert UnexpectedState("unexpected revenue route");
        // Verify the chosen Auth identity; the installation epoch is not a fixed deployment parameter.
        // forge-lint: disable-next-line(unused-return)
        (address auth, ) = IBurnerLoansCore(_core).authConfig();
        if (
            auth != _auth ||
            IBurnerLoansCore(_core).inventory() != _inventory ||
            IBurnerLoansCore(_core).payout() != _payout ||
            IBurnerLoansCore(_core).risk() != _risk ||
            IBurnerLoansCore(_core).getAssetCount() != 1 ||
            IBackingOracle(_backing).backing() != _launch.settings.backing ||
            IBackingOracle(_backing).decimals() != 18 ||
            IBurnerLoansRisk(_risk).priceCache() != _cache ||
            IBurnerLoansRisk(_risk).priceCacheMaxAge() != _launch.settings.cacheMaxAge ||
            IBurnerLoansPayout(_payout).revenueDistributor() != _distributor ||
            IBurnerLoansPayout(_payout).sendFeesToDistributor() !=
            _launch.settings.sendFeesToDistributor ||
            IBurnerLoansPayout(_payout).sendYieldToDistributor() !=
            _launch.settings.sendYieldToDistributor
        ) revert UnexpectedState("launch configuration");
        MINTRv1 mintr = MINTRv1(address(_kernel.getModuleForKeycode(toKeycode("MINTR"))));
        if (
            !mintr.active() ||
            mintr.mintApproval(_inventory) !=
            IBurnerLoansInventory(_inventory).desiredMintApproval()
        ) revert UnexpectedState("MINTR approval");
    }
}
/// forge-lint: disable-end(calls-loop,require-revert-in-loop,literal-instead-of-constant)
