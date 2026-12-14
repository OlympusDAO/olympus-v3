// SPDX-License-Identifier: Unlicense
// The read-only verifier checks the reviewed fixed list and intentionally fails at the first mismatch.
/// forge-lint: disable-start(calls-loop,require-revert-in-loop,literal-instead-of-constant)
pragma solidity ^0.8.24;

import {IERC20} from "src/interfaces/IERC20.sol";
import {IERC4626} from "src/interfaces/IERC4626.sol";
import {IAssetManager} from "src/bases/interfaces/IAssetManager.sol";
import {IAssetManagerV1_1} from "src/bases/interfaces/IAssetManagerV1_1.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {IPRICEv2} from "src/modules/PRICE/IPRICE.v2.sol";
import {IBackingOracle} from "src/policies/interfaces/IBackingOracle.sol";
import {IRevenueDistributor} from "src/policies/interfaces/IRevenueDistributor.sol";
import {IBurnerLoansCore} from "src/policies/interfaces/burnerloans/IBurnerLoansCore.sol";
import {IBurnerLoansConfig} from "src/policies/interfaces/burnerloans/IBurnerLoansConfig.sol";
import {IBurnerLoansRisk} from "src/policies/interfaces/burnerloans/IBurnerLoansRisk.sol";
import {IBurnerLoansInventory} from "src/policies/interfaces/burnerloans/IBurnerLoansInventory.sol";
import {IDepositManager} from "src/policies/interfaces/deposits/IDepositManager.sol";
import {IConfigOperator} from "src/policies/interfaces/utils/IConfigOperator.sol";
import {Kernel, Policy, toKeycode} from "src/Kernel.sol";
import {OlympusHeart} from "src/policies/Heart.sol";
import {WithEnvironment} from "src/scripts/WithEnvironment.s.sol";
import {ChainUtils} from "src/scripts/ops/lib/ChainUtils.sol";
import {BurnerLoansLaunchConfig} from "src/scripts/ops/lib/BurnerLoansLaunchConfig.sol";
import {IBurnerLoansPayout} from "src/policies/interfaces/burnerloans/IBurnerLoansPayout.sol";
import {Math} from "@openzeppelin-5.7.0/utils/math/Math.sol";
import {Ownable2Step} from "@openzeppelin-5.7.0/access/Ownable2Step.sol";
import {console2} from "@forge-std-1.16.2/console2.sol";

/// @notice Independent read-only gate for the reviewed initial Burner Loans configuration.
/// @dev Resolves the deployment from the connected chain's registry. Later parameter changes
///      intentionally fail the initial-launch checks.
contract BurnerLoansVerify is WithEnvironment {
    error VerificationFailed(string check);
    BurnerLoansLaunchConfig.Parameters internal _launch;

    function run(bool requireComposites_, string calldata argsFile_) external {
        _loadEnv(ChainUtils._getChainName(block.chainid));
        // forge-lint: disable-next-line(unsafe-cheatcode)
        _launch = BurnerLoansLaunchConfig.decode(vm, vm.readFile(argsFile_));
        _verifyLaunch(requireComposites_);
    }

    function _verifyLaunch(bool requireComposites_) internal view {
        Kernel kernel = Kernel(_envAddressNotZero("olympus.Kernel"));
        // Read the existing reviewed Kernel action list without writing state.
        // forge-lint: disable-next-line(unsafe-cheatcode)
        string memory instructions = vm.readFile(
            "src/scripts/ops/batches/args/KernelBatch_prepareBurnerLoans_mainnet.json"
        );
        string[] memory targets = abi.decode(
            vm.parseJson(instructions, ".functions[0].args.actions[*].target"),
            (string[])
        );
        if (
            targets.length != 23 ||
            address(kernel.getModuleForKeycode(toKeycode("FLOAN"))) !=
            _envAddressNotZero(targets[0])
        ) revert VerificationFailed("FLOAN");
        for (uint256 i = 1; i < targets.length; ++i) {
            address target = _envAddressNotZero(targets[i]);
            if (!kernel.isPolicyActive(Policy(target)) || !IEnabler(target).isEnabled())
                revert VerificationFailed(targets[i]);
        }
        address asset = _envAddressNotZero(_launch.settings.asset);
        address vault = _envAddressNotZero(_launch.settings.vault);
        _verifyPrices(kernel, asset, vault);
        _verifyMarket(asset);
        _verifyCustody(asset, vault);
        _verifyDistribution(asset, vault);
        _verifyControllers();
        _verifyHeart();
        if (requireComposites_) {
            address composites = _envAddressNotZero("olympus.periphery.BurnerLoansComposites");
            if (!IEnabler(composites).isEnabled()) revert VerificationFailed("Composites disabled");
            if (
                Ownable2Step(composites).owner() != _envAddressNotZero("olympus.multisig.dao") ||
                Ownable2Step(composites).pendingOwner() != address(0)
            ) revert VerificationFailed("Composites ownership");
            console2.log("Composites enabled", composites);
        }
        console2.log(
            "Burner Loans launch state verified; independently confirm actual smoke receipts"
        );
    }

    function _verifyPrices(Kernel kernel_, address asset_, address vault_) internal view {
        IPRICEv2 price = IPRICEv2(address(kernel_.getModuleForKeycode(toKeycode("PRICE"))));
        if (
            address(price) != _envAddressNotZero("olympus.modules.OlympusPriceV1") ||
            IERC4626(vault_).asset() != asset_ ||
            IERC20(asset_).decimals() != 18 ||
            IERC4626(vault_).decimals() != 18
        ) revert VerificationFailed("PRICE/vault identity");
        uint256 underlyingPrice = price.getPrice(asset_);
        uint256 vaultPrice = price.getPrice(vault_);
        if (
            underlyingPrice == 0 ||
            vaultPrice != Math.mulDiv(underlyingPrice, IERC4626(vault_).convertToAssets(1e18), 1e18)
        ) revert VerificationFailed("derived vault price");
        console2.log(
            "OHM USD 18 decimals",
            price.getPrice(_envAddressNotZero("olympus.legacy.OHM"))
        );
        console2.log("Underlying and vault USD 18 decimals", underlyingPrice, vaultPrice);
    }

    function _verifyMarket(address asset_) internal view {
        IBurnerLoansConfig config = IBurnerLoansConfig(
            _envAddressNotZero("olympus.policies.BurnerLoansConfig")
        );
        IBurnerLoansCore.AssetConfig memory market = config.getAssetConfig(asset_);
        IBurnerLoansRisk.AssetFeeConfig memory fees = config.getAssetFeeConfig(asset_);
        if (
            !market.originationsEnabled ||
            market.withdrawAsShares != _launch.settings.withdrawAsShares ||
            market.debtCap != _launch.settings.assetDebtCap ||
            market.maxLtvBps != _launch.risk.maxLtvBps ||
            market.backingMultiplierBps != _launch.risk.backingMultiplierBps ||
            market.keeperRewardBps != _launch.risk.keeperRewardBps ||
            market.termLength != _launch.risk.termLength ||
            market.maxMaturityHorizon != _launch.risk.maxMaturityHorizon ||
            market.maxKeeperReward != _launch.risk.maxKeeperReward ||
            market.collateralDecimals != 18 ||
            fees.baseFeeBps != _launch.fees.baseFeeBps ||
            fees.kinkBps != _launch.fees.kinkBps ||
            fees.preKinkSlopeBps != _launch.fees.preKinkSlopeBps ||
            fees.postKinkSlopeBps != _launch.fees.postKinkSlopeBps
        ) revert VerificationFailed("market parameters");
        if (
            IBurnerLoansInventory(_envAddressNotZero("olympus.policies.BurnerLoansInventory"))
                .globalDebtCapOhm() !=
            _launch.settings.globalDebtCap ||
            IBackingOracle(_envAddressNotZero("olympus.policies.BackingOracle")).backing() !=
            _launch.settings.backing
        ) revert VerificationFailed("backing and global cap");
    }

    function _verifyCustody(address asset_, address vault_) internal view {
        address core = _envAddressNotZero("olympus.policies.BurnerLoansCore");
        IDepositManager manager = IDepositManager(
            _envAddressNotZero("olympus.policies.DepositManager")
        );
        IDepositManager.AssetPeriodStatus memory period = manager.isAssetPeriod(
            IERC20(asset_),
            _launch.settings.depositPeriod,
            core
        );
        if (
            IBurnerLoansCore(core).depositManager() != address(manager) ||
            !period.isConfigured ||
            !period.isEnabled ||
            keccak256(bytes(manager.getOperatorName(core))) !=
            keccak256(bytes(_launch.settings.operatorName)) ||
            address(manager.getReceiptTokenManager()) !=
            _envAddressNotZero("olympus.periphery.ReceiptTokenManager")
        ) revert VerificationFailed("custody period and operator");
        IAssetManager.AssetConfiguration memory configuration = IAssetManager(address(manager))
            .getAssetConfiguration(IERC20(asset_));
        if (
            !configuration.isConfigured ||
            configuration.vault != vault_ ||
            configuration.depositCap != _launch.settings.custodyCap ||
            configuration.minimumDeposit != _launch.settings.minimumDeposit ||
            IAssetManagerV1_1(address(manager)).isAssetShareWithdrawalRequired(IERC20(asset_)) !=
            _launch.settings.requiresShareWithdrawal
        ) revert VerificationFailed("custody asset configuration");
    }

    function _verifyDistribution(address asset_, address vault_) internal view {
        IBurnerLoansRisk risk = IBurnerLoansRisk(
            _envAddressNotZero("olympus.policies.BurnerLoansRisk")
        );
        IBurnerLoansPayout payout = IBurnerLoansPayout(
            _envAddressNotZero("olympus.policies.BurnerLoansPayout")
        );
        if (
            risk.priceCache() != _envAddressNotZero("olympus.policies.PriceCache") ||
            risk.priceCacheMaxAge() != _launch.settings.cacheMaxAge ||
            payout.sendFeesToDistributor() != _launch.settings.sendFeesToDistributor ||
            payout.sendYieldToDistributor() != _launch.settings.sendYieldToDistributor ||
            payout.revenueDistributor() != _envAddressNotZero("olympus.policies.RevenueDistributor")
        ) revert VerificationFailed("cache and payout configuration");
        IRevenueDistributor distributor = IRevenueDistributor(
            _envAddressNotZero("olympus.policies.RevenueDistributor")
        );
        (
            uint16 underlyingBps,
            IRevenueDistributor.AssetRoute[] memory underlyingRoutes
        ) = distributor.getAssetDistribution(asset_);
        (uint16 vaultBps, IRevenueDistributor.AssetRoute[] memory vaultRoutes) = distributor
            .getAssetDistribution(vault_);
        if (
            distributor.assetState(asset_) != IRevenueDistributor.AssetState.Active ||
            distributor.assetState(vault_) != IRevenueDistributor.AssetState.Active ||
            underlyingBps != 0 ||
            vaultBps != 0 ||
            underlyingRoutes.length != 0 ||
            vaultRoutes.length != 0
        ) revert VerificationFailed("Treasury-only routes");
    }

    function _verifyControllers() internal view {
        string[6] memory targets = [
            "BackingOracle",
            "DepositManager",
            "RevenueDistributor",
            "BurnerLoansRisk",
            "BurnerLoansPayout",
            "BurnerLoansInventory"
        ];
        for (uint256 i; i < targets.length; ++i) {
            string memory targetKey = string.concat("olympus.policies.", targets[i]);
            address target = _envAddressNotZero(targetKey);
            address queue = _envAddressNotZero(string.concat(targetKey, "ConfigTimelock"));
            if (IConfigOperator(target).configOperator() != queue)
                revert VerificationFailed(targets[i]);
        }
        if (
            IConfigOperator(_envAddressNotZero("olympus.policies.BurnerLoansCore"))
                .configOperator() !=
            _envAddressNotZero("olympus.policies.BurnerLoansConfig") ||
            IConfigOperator(_envAddressNotZero("olympus.policies.BurnerLoansConfig"))
                .configOperator() !=
            _envAddressNotZero("olympus.policies.BurnerLoansConfigTimelock")
        ) revert VerificationFailed("Core/Config controllers");
    }

    function _verifyHeart() internal view {
        OlympusHeart heart = OlympusHeart(_envAddressNotZero("olympus.policies.OlympusHeart"));
        (address[] memory tasks, bytes4[] memory selectors) = heart.getPeriodicTasks();
        string[9] memory names = [
            "ConvertibleDepositFacility",
            "ReserveMigrator",
            "ReserveWrapper",
            "BurnerLoansLiquidatorTask",
            "BurnerLoansYieldClaimerTask",
            "RevenueDistributorTask",
            "Operator",
            "YieldRepurchaseFacility",
            "EmissionManager"
        ];
        bytes4[9] memory expected = [
            bytes4(0),
            0x8fd3ab80,
            bytes4(0),
            bytes4(0),
            bytes4(0),
            bytes4(0),
            0x7159a618,
            0x0b9663db,
            bytes4(0)
        ];
        if (!heart.isEnabled() || tasks.length != names.length || selectors.length != names.length)
            revert VerificationFailed("Heart count");
        for (uint256 i; i < names.length; ++i) {
            if (
                tasks[i] != _envAddressNotZero(string.concat("olympus.policies.", names[i])) ||
                selectors[i] != expected[i]
            ) revert VerificationFailed(names[i]);
        }
        console2.log("Heart last beat", heart.lastBeat());
    }
}
/// forge-lint: disable-end(calls-loop,require-revert-in-loop,literal-instead-of-constant)
