// SPDX-FileCopyrightText: Olympus Association
// SPDX-License-Identifier: Unlicense
/// forge-lint: disable-start(mixed-case-function,mixed-case-variable)
pragma solidity ^0.8.24;

// Scripting
import {ChainUtils} from "src/scripts/ops/lib/ChainUtils.sol";
import {WithEnvironment} from "src/scripts/WithEnvironment.s.sol";
import {console2} from "@forge-std-1.16.2/console2.sol";
import {stdJson} from "@forge-std-1.16.2/StdJson.sol";
import {VmSafe} from "@forge-std-1.16.2/Vm.sol";

// Libraries
import {SafeCast} from "src/libraries/SafeCast.sol";
import {BackingOracleConfigLib} from "src/scripts/ops/lib/BackingOracleConfigLib.sol";
import {YieldRepurchaseFacilityV2ConfigLib} from "src/scripts/ops/lib/YieldRepurchaseFacilityV2ConfigLib.sol";

// Interfaces
import {IERC20 as ChainlinkIERC20} from "@chainlink-ccip-1.6.0/vendor/openzeppelin-solidity/v4.8.3/contracts/token/ERC20/IERC20.sol";
import {IERC20 as OpenZeppelinIERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {IDistributor} from "src/policies/interfaces/IDistributor.sol";
import {IERC20} from "src/interfaces/IERC20.sol";
import {IgOHM} from "src/interfaces/IgOHM.sol";
import {IVault} from "src/libraries/Balancer/interfaces/IVault.sol";
import {IYieldRepurchaseFacilityV2Activator} from "src/proposals/helpers/interfaces/IYieldRepurchaseFacilityV2Activator.sol";

// Contracts
import {IBackingOracle} from "src/policies/interfaces/backing-oracle/IBackingOracle.sol";
import {BackingOracle} from "src/policies/backing-oracle/BackingOracle.sol";
import {BackingOracleConfigTimelock} from "src/policies/backing-oracle/BackingOracleConfigTimelock.sol";
import {Kernel, Module} from "src/Kernel.sol";
import {ClaimTransfer} from "src/external/ClaimTransfer.sol";
import {CoolerFactory} from "src/external/cooler/CoolerFactory.sol";
import {DelegateEscrowFactory} from "src/external/cooler/DelegateEscrowFactory.sol";
import {GovernorBravoDelegate} from "src/external/governance/GovernorBravoDelegate.sol";
import {GovernorBravoDelegator} from "src/external/governance/GovernorBravoDelegator.sol";
import {Timelock} from "src/external/governance/Timelock.sol";
import {OlympusClearinghouseRegistry} from "src/modules/CHREG/OlympusClearinghouseRegistry.sol";
import {OlympusGovDelegation} from "src/modules/DLGTE/OlympusGovDelegation.sol";
import {OlympusContractRegistry} from "src/modules/RGSTY/OlympusContractRegistry.sol";
import {OlympusTreasury} from "src/modules/TRSRY/OlympusTreasury.sol";
import {CoolerComposites} from "src/periphery/CoolerComposites.sol";
import {CoolerV2Migrator} from "src/periphery/CoolerV2Migrator.sol";
import {Clearinghouse} from "src/policies/Clearinghouse.sol";
import {ContractRegistryAdmin} from "src/policies/ContractRegistryAdmin.sol";
import {Emergency} from "src/policies/Emergency.sol";
import {LoanConsolidator} from "src/policies/LoanConsolidator.sol";
import {ReserveMigrator} from "src/policies/ReserveMigrator.sol";
import {TreasuryCustodian} from "src/policies/TreasuryCustodian.sol";
import {YieldRepurchaseFacility} from "src/policies/YieldRepurchaseFacility.sol";
import {CoolerLtvOracle} from "src/policies/cooler/CoolerLtvOracle.sol";
import {CoolerTreasuryBorrower} from "src/policies/cooler/CoolerTreasuryBorrower.sol";
import {MonoCooler} from "src/policies/cooler/MonoCooler.sol";
import {pOLY} from "src/policies/pOLY.sol";

// Bridge
import {CCIPTokenPoolConfig} from "src/policies/bridge/CCIPTokenPoolConfig.sol";
import {CCIPTokenPoolConfigTimelock} from "src/policies/bridge/CCIPTokenPoolConfigTimelock.sol";
import {CCIPBurnMintTokenPool} from "src/policies/bridge/CCIPBurnMintTokenPool.sol";
import {CCIPCrossChainBridge} from "src/periphery/bridge/CCIPCrossChainBridge.sol";
import {LockReleaseTokenPool} from "@chainlink-ccip-1.6.0/ccip/pools/LockReleaseTokenPool.sol";

// Deposits
import {CDAuctioneerLimitOrders} from "src/policies/deposits/LimitOrders.sol";
import {ConvertibleDepositAuctioneer} from "src/policies/deposits/ConvertibleDepositAuctioneer.sol";
import {ConvertibleDepositFacility} from "src/policies/deposits/ConvertibleDepositFacility.sol";
import {DepositManager} from "src/policies/deposits/DepositManager.sol";
import {DepositRedemptionVault} from "src/policies/deposits/DepositRedemptionVault.sol";
import {ReceiptTokenManager} from "src/policies/deposits/ReceiptTokenManager.sol";

// Other
import {EmissionManager} from "src/policies/EmissionManager.sol";
import {OlympusHeart} from "src/policies/Heart.sol";
import {ReserveWrapper} from "src/policies/ReserveWrapper.sol";
import {ZeroDistributor} from "src/policies/Distributor/ZeroDistributor.sol";

// Yield Repurchase Facility V2
import {YieldRepurchaseFacilityV2} from "src/policies/yield-repurchase-facility/YieldRepurchaseFacilityV2.sol";
import {YieldRepurchaseFacilityV2ClearinghouseCalculator} from "src/policies/yield-repurchase-facility/YieldRepurchaseFacilityV2ClearinghouseCalculator.sol";
import {YieldRepurchaseFacilityV2Config} from "src/policies/yield-repurchase-facility/YieldRepurchaseFacilityV2Config.sol";
import {YieldRepurchaseFacilityV2ConfigTimelock} from "src/policies/yield-repurchase-facility/YieldRepurchaseFacilityV2ConfigTimelock.sol";
import {YieldRepurchaseFacilityV2Lens} from "src/policies/yield-repurchase-facility/YieldRepurchaseFacilityV2Lens.sol";
import {YieldRepurchaseFacilityV2Task} from "src/policies/yield-repurchase-facility/YieldRepurchaseFacilityV2Task.sol";

// Modules
import {OlympusDepositPositionManager} from "src/modules/DEPOS/OlympusDepositPositionManager.sol";
import {PositionTokenRenderer} from "src/modules/DEPOS/PositionTokenRenderer.sol";

// PRICE submodules
import {BalancerPoolTokenPrice} from "src/modules/PRICE/submodules/feeds/BalancerPoolTokenPrice.sol";
import {ChainlinkPriceFeeds} from "src/modules/PRICE/submodules/feeds/ChainlinkPriceFeeds.sol";
import {ERC4626Price} from "src/modules/PRICE/submodules/feeds/ERC4626Price.sol";
import {PythPriceFeeds} from "src/modules/PRICE/submodules/feeds/PythPriceFeeds.sol";
import {UniswapV2PoolTokenPrice} from "src/modules/PRICE/submodules/feeds/UniswapV2PoolTokenPrice.sol";
import {UniswapV3Price} from "src/modules/PRICE/submodules/feeds/UniswapV3Price.sol";
import {SimplePriceFeedStrategy} from "src/modules/PRICE/submodules/strategies/SimplePriceFeedStrategy.sol";

// Oracle factories
import {ChainlinkOracleFactory} from "src/policies/price/ChainlinkOracleFactory.sol";
import {ERC7726OracleFactory} from "src/policies/price/ERC7726OracleFactory.sol";
import {MorphoOracleFactory} from "src/policies/price/MorphoOracleFactory.sol";

// PRICE
import {OlympusPricev1_2} from "src/modules/PRICE/OlympusPrice.v1_2.sol";
import {OlympusPriceConfig} from "src/policies/price/PriceConfig.sol";
import {PriceConfigv2} from "src/policies/price/PriceConfig.v2.sol";
import {PriceCache} from "src/policies/price/PriceCache.sol";

// Test mocks
import {MockPriceFeedOwned} from "src/test/mocks/MockPriceFeedOwned.sol";
import {MockERC4626} from "src/test/mocks/MockERC4626.sol";

// Migration contracts
import {OwnedERC20} from "src/external/OwnedERC20.sol";
import {Burner} from "src/policies/Burner.sol";
import {MigrationProposalHelper} from "src/proposals/helpers/MigrationProposalHelper.sol";
import {V1Migrator} from "src/policies/V1Migrator.sol";
import {ERC20} from "solmate/tokens/ERC20.sol";

// OCG Activator contracts
import {ConvertibleDepositActivator} from "src/proposals/helpers/ConvertibleDepositActivator.sol";
import {CCIPTokenPoolConfigProposalChecker} from "src/proposals/helpers/CCIPTokenPoolConfigProposalChecker.sol";
import {YieldRepurchaseFacilityV2Activator} from "src/proposals/helpers/YieldRepurchaseFacilityV2Activator.sol";

// solhint-disable gas-custom-errors

/// @notice Deploys the contracts in a saved sequence and records broadcast addresses in env.json.
/// @dev Run under the `deploy` profile selected by `shell/deployV3.sh` to produce release bytecode.
///      The functions of this contract must not create a contract with linked libraries: before
///      a script runs, forge deploys every linked library that the bytecode of the target
///      contract references, whichever function the run calls. Such a contract is deployed by a
///      contract of its own at the end of this file, which inherits this one (see
///      `DeployYieldRepurchaseFacilityV2`).
// The deployment contracts with linked libraries stand at the end of this file.
// forge-lint: disable-next-line(multi-contract-file)
contract DeployV3 is WithEnvironment {
    using stdJson for string;

    error DeployV3_NoDeployments();
    error DeployV3_DefaultDeployer();
    error DeployV3_InvalidCoolerParameters();
    error DeployV3_InvalidMockPriceFeed();
    /// @notice Thrown when a mock token deployment uses a production chain or an existing registry key.
    error DeployV3_InvalidMockToken();

    // TODOs
    // [ ] Shift per-deployment functions into separate files, so we don't have import hell
    // [ ] Add support for Kernel deployment
    // [ ] Handle error code from ffi calls

    // ========== STATE VARIABLES ========== //

    uint8 internal constant _MOCK_PRICE_FEED_DECIMALS = 18;

    /// @notice The `env.json` prefix of the deployment parameters of YieldRepurchaseFacilityV2.
    string internal constant _YIELD_REPURCHASE_FACILITY_V2_CONFIG_KEY =
        "olympus.config.YieldRepurchaseFacilityV2";

    /// @notice The number of assets the YieldRepurchaseFacilityV2 activator registers: the sUSDS
    ///         vault and the sUSDe vault.
    uint256 internal constant _YIELD_REPURCHASE_FACILITY_V2_LAUNCH_ASSET_COUNT = 2;

    string[] public deployments;
    string[] public deployedToKeys;
    mapping(string => address) public deployedTo;

    string public sequenceFile;

    // ========== SETUP FUNCTIONS ========== //

    function _setUp(string calldata deployFilePath_) internal {
        string memory chain_ = ChainUtils._getChainName(block.chainid);
        _loadEnv(chain_);

        // It would be nice to print the RPC URL being used here, but unfortunately vm.rpcUrl() prints the URL configured in foundry.toml

        // Load deployment data
        /// forge-lint: disable-next-line(unsafe-cheatcode)
        sequenceFile = vm.readFile(deployFilePath_);

        // Parse deployment sequence and names
        bytes memory sequence = abi.decode(sequenceFile.parseRaw(".sequence"), (bytes));
        uint256 len = sequence.length;
        console2.log("  Contracts to be deployed:", len);

        if (len == 0) {
            return;
        } else if (len == 1) {
            // Only one deployment
            string memory name = abi.decode(sequenceFile.parseRaw(".sequence[*].name"), (string));
            deployments.push(name);
        } else {
            // More than one deployment
            string[] memory names = abi.decode(
                sequenceFile.parseRaw(".sequence[*].name"),
                (string[])
            );
            for (uint256 i = 0; i < len; i++) {
                string memory name = names[i];
                deployments.push(name);
            }
        }
    }

    // Sequence entries depend on prior deployments and must execute in order, aborting on failure.
    // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
    function deploy(string calldata deployFilePath_) external {
        // Setup
        _setUp(deployFilePath_);

        // Check that deployments is not empty
        uint256 len = deployments.length;
        if (len == 0) revert DeployV3_NoDeployments();

        // Iterate through deployments
        // Note that this cannot be used with the kernel deployment
        for (uint256 i; i < len; i++) {
            // Get deploy deploy args from contract name
            string memory name = deployments[i];
            // Use the optional type to select a shared deploy function.
            string memory typePath = string.concat(".sequence[?(@.name == '", name, "')].type");
            bool typed = sequenceFile.keyExists(typePath);
            string memory deploymentType = typed ? sequenceFile.readString(typePath) : name;

            // Announce
            console2.log("\n");
            console2.log("--------------------------------");
            console2.log("Deploying", name);
            console2.log("\n");

            // e.g. a deployment named CCIPBurnMintTokenPool would require the following function: deployCCIPBurnMintTokenPool()
            string memory signature = string.concat(
                "deploy",
                deploymentType,
                typed ? "(string)" : "()"
            );
            // ABI selectors are exactly the leading four bytes of the signature hash.
            // forge-lint: disable-next-line(unsafe-typecast)
            bytes4 selector = bytes4(keccak256(bytes(signature)));

            // Dispatch each handler by name in deployment order.
            // forge-lint: disable-start(calls-loop,low-level-calls)
            (bool success, bytes memory data) = address(this).call(
                typed ? abi.encodeWithSelector(selector, name) : abi.encodeWithSelector(selector)
            );
            // forge-lint: disable-end(calls-loop,low-level-calls)
            // Later deployments can depend on this address.
            // forge-lint: disable-next-line(require-revert-in-loop)
            require(success, string.concat("Failed to deploy ", deployments[i]));

            // Store the deployed contract address for logging
            (address deploymentAddress, string memory keyPrefix) = abi.decode(
                data,
                (address, string)
            );
            string memory deployedToKey = string.concat(keyPrefix, ".", name);

            // Announce
            console2.log("\n");
            console2.log(name, "deployed at:", deploymentAddress);
            console2.log("Stored in", deployedToKey);
            console2.log("--------------------------------");

            deployedToKeys.push(deployedToKey);
            // Later handlers resolve addresses deployed earlier in the same sequence.
            // forge-lint: disable-next-line(costly-loop)
            deployedTo[deployedToKey] = deploymentAddress;
        }

        // Save deployments to file
        _saveDeployment(chain);
    }

    // Off-chain persistence iterates saved results; cheatcode/FFI stdout is intentionally unused.
    // forge-lint: disable-next-item(calls-loop,unused-return)
    function _saveDeployment(string memory chain_) internal {
        // Skip if broadcast is not enabled
        if (!vm.isContext(VmSafe.ForgeContext.ScriptBroadcast)) {
            console2.log("Broadcast not enabled. Skipping saving deployments");
            return;
        }

        // Create the deployments folder if it doesn't exist
        if (!vm.isDir("./deployments")) {
            console2.log("Creating deployments directory");

            string[] memory inputs = new string[](2);
            inputs[0] = "mkdir";
            inputs[1] = "deployments";

            // mkdir is called for its filesystem effect.
            /// forge-lint: disable-next-line(unsafe-cheatcode,unused-return)
            vm.ffi(inputs);
        }

        // Create file path
        string memory file = string.concat(
            "./deployments/",
            ".",
            chain_,
            "-",
            vm.toString(block.timestamp),
            ".json"
        );
        console2.log("\n");
        console2.log("Writing deployments to", file);

        // Write deployment info to file in JSON format
        /// forge-lint: disable-next-line(unsafe-cheatcode)
        vm.writeLine(file, "{");

        // solhint-disable quotes

        // Iterate through the contracts that were deployed and write their addresses to the file
        uint256 len = deployedToKeys.length;
        for (uint256 i; i < len - 1; ++i) {
            // Format and write one deployment entry per iteration.
            // forge-lint: disable-start(calls-loop)
            /// forge-lint: disable-next-line(unsafe-cheatcode)
            vm.writeLine(
                file,
                string.concat(
                    '"',
                    deployedToKeys[i],
                    '": "',
                    vm.toString(deployedTo[deployedToKeys[i]]),
                    '",'
                )
            );
            // forge-lint: disable-end(calls-loop)
        }
        // Write last deployment without a comma
        /// forge-lint: disable-next-line(unsafe-cheatcode)
        vm.writeLine(
            file,
            string.concat(
                '"',
                deployedToKeys[len - 1],
                '": "',
                vm.toString(deployedTo[deployedToKeys[len - 1]]),
                '"'
            )
        );
        /// forge-lint: disable-next-line(unsafe-cheatcode)
        vm.writeLine(file, "}");

        // solhint-enable quotes

        // Update the env.json file
        console2.log("\n");
        console2.log("Writing deployment addresses to env.json");
        for (uint256 i; i < len; ++i) {
            string memory key = deployedToKeys[i];
            address value = deployedTo[key];

            string[] memory inputs = new string[](3);
            inputs[0] = "./src/scripts/deploy/write_deployment.sh";
            inputs[1] = string.concat("current", ".", chain_, ".", key);
            // Format each deployed address for the environment writer.
            // forge-lint: disable-next-line(calls-loop)
            inputs[2] = vm.toString(value);

            // The writer persists one entry and the script has no use for its stdout.
            /// forge-lint: disable-next-line(calls-loop,unsafe-cheatcode,unused-return)
            vm.ffi(inputs);
        }
    }

    /// @notice Get an address for a given key
    /// @dev    This variant will first check for the key in the
    ///         addresses from the current deployment sequence (stored in `deployedTo`),
    ///         followed by the contents of `env.json`.
    ///
    ///         If no value is found for the key, or it is the zero address, the function will revert.
    ///
    /// @param  key_    Key to look for
    /// @return address Returns the address
    function _getAddressNotZero(string memory key_) internal view returns (address) {
        // Get from the deployed addresses first
        address deployedAddress = deployedTo[key_];

        if (deployedAddress != address(0)) {
            console2.log("  %s: %s (from deployment addresses)", key_, deployedAddress);
            return deployedAddress;
        }

        return _envAddressNotZero(key_);
    }

    function _readDeploymentArgString(
        string memory deploymentName_,
        string memory key_
    ) internal view returns (string memory) {
        return
            sequenceFile.readString(
                string.concat(".sequence[?(@.name == '", deploymentName_, "')].args.", key_)
            );
    }

    function _readDeploymentArgBytes32(
        string memory deploymentName_,
        string memory key_
    ) internal view returns (bytes32) {
        return
            sequenceFile.readBytes32(
                string.concat(".sequence[?(@.name == '", deploymentName_, "')].args.", key_)
            );
    }

    function _readDeploymentArgAddress(
        string memory deploymentName_,
        string memory key_
    ) internal view returns (address) {
        return
            sequenceFile.readAddress(
                string.concat(".sequence[?(@.name == '", deploymentName_, "')].args.", key_)
            );
    }

    function _readDeploymentArgUint256(
        string memory deploymentName_,
        string memory key_
    ) internal view returns (uint256) {
        return
            sequenceFile.readUint(
                string.concat(".sequence[?(@.name == '", deploymentName_, "')].args.", key_)
            );
    }

    function _readDeploymentArgUint8Array(
        string memory deploymentName_,
        string memory key_
    ) internal view returns (uint8[] memory) {
        string memory jsonPath = string.concat(
            ".sequence[?(@.name == '",
            deploymentName_,
            "')].args.",
            key_
        );
        uint256[] memory uint256Array = sequenceFile.readUintArray(jsonPath);
        uint8[] memory uint8Array = new uint8[](uint256Array.length);
        for (uint256 i = 0; i < uint256Array.length; i++) {
            uint8Array[i] = SafeCast.encodeUInt8(uint256Array[i]);
        }
        return uint8Array;
    }

    /// @notice Reads a uint256 deployment argument, falling back to an `env.json` value of the
    ///         current chain when the sequence file does not declare the argument.
    /// @dev    Used for parameters whose source of truth is `env.json` (the desired-state
    ///         configuration that the batches and proposals validate against), so that a
    ///         sequence file only needs to name them to override them.
    function _readDeploymentArgUint256OrEnv(
        string memory deploymentName_,
        string memory key_,
        string memory envKey_
    ) internal view returns (uint256) {
        string memory path = string.concat(
            ".sequence[?(@.name == '",
            deploymentName_,
            "')].args.",
            key_
        );
        if (vm.keyExistsJson(sequenceFile, path)) {
            uint256 value = sequenceFile.readUint(path);
            console2.log("  %s: %s (from sequence args)", key_, value);
            return value;
        }

        uint256 envValue = _envUintNotZero(envKey_);
        console2.log("  %s: %s (from env.json %s)", key_, envValue, envKey_);
        return envValue;
    }

    function _readDeploymentArgBool(
        string memory deploymentName_,
        string memory key_
    ) internal view returns (bool) {
        return
            sequenceFile.readBool(
                string.concat(".sequence[?(@.name == '", deploymentName_, "')].args.", key_)
            );
    }

    function _readDeploymentArgAddressArray(
        string memory deploymentName_,
        string memory key_
    ) internal view returns (address[] memory) {
        return
            sequenceFile.readAddressArray(
                string.concat(".sequence[?(@.name == '", deploymentName_, "')].args.", key_)
            );
    }

    function _getDeployer() internal view returns (address) {
        // Only the effective broadcaster is needed, not caller mode or transaction origin.
        // forge-lint: disable-next-line(unused-return)
        (, address msgSender, ) = vm.readCallers();

        // Validate that the sender is not the default deployer (or else it can cause problems)
        if (msgSender == address(0x1804c8AB1F12E6bbf3894d4083f33e07309d1f38)) {
            console2.log("Use --sender to specify a deployer other than the Foundry default");
            revert DeployV3_DefaultDeployer();
        }

        return msgSender;
    }

    // ========== DEPLOYMENT FUNCTIONS ========== //

    function deployCCIPBurnMintTokenPool() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address rmnProxy = _envAddressNotZero("external.ccip.RMN");
        address ccipRouter = _envAddressNotZero("external.ccip.Router");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address ohm = _getAddressNotZero("olympus.legacy.OHM");

        // Log arguments
        console2.log("\n");
        console2.log("CCIPBurnMintTokenPool parameters:");
        console2.log("  kernel", kernel);
        console2.log("  ohm", ohm);
        console2.log("  rmnProxy", rmnProxy);
        console2.log("  ccipRouter", ccipRouter);

        // Deploy CCIPBurnMintTokenPool
        vm.broadcast();
        CCIPBurnMintTokenPool ccipBurnMintTokenPool = new CCIPBurnMintTokenPool(
            kernel,
            ohm,
            rmnProxy,
            ccipRouter
        );

        return (address(ccipBurnMintTokenPool), "olympus.policies");
    }

    function deployCCIPLockReleaseTokenPool() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address rmnProxy = _envAddressNotZero("external.ccip.RMN");
        address ccipRouter = _envAddressNotZero("external.ccip.Router");
        address ohm = _getAddressNotZero("olympus.legacy.OHM");
        uint8 ohmDecimals = 9;
        address[] memory allowlist = new address[](0);
        bool acceptLiquidity = true;

        // Log arguments
        console2.log("\n");
        console2.log("LockReleaseTokenPool parameters:");
        console2.log("  ohm", ohm);
        console2.log("  ohmDecimals", ohmDecimals);
        console2.log("  allowlist", allowlist.length > 0 ? "true" : "false");
        console2.log("  rmnProxy", rmnProxy);
        console2.log("  acceptLiquidity", acceptLiquidity);
        console2.log("  ccipRouter", ccipRouter);

        // Deploy LockReleaseTokenPool
        vm.broadcast();
        LockReleaseTokenPool lockReleaseTokenPool = new LockReleaseTokenPool(
            ChainlinkIERC20(ohm),
            ohmDecimals,
            allowlist,
            rmnProxy,
            acceptLiquidity,
            ccipRouter
        );

        return (address(lockReleaseTokenPool), "olympus.periphery");
    }

    function deployCCIPCrossChainBridge() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address ohm = _getAddressNotZero("olympus.legacy.OHM");
        address ccipRouter = _envAddressNotZero("external.ccip.Router");
        address owner = _getDeployer(); // Make the deployer the initial owner, so the configuration can be completed easily

        // Log dependencies
        console2.log("CCIPCrossChainBridge parameters:");
        console2.log("  ohm", ohm);
        console2.log("  ccipRouter", ccipRouter);
        console2.log("  owner", owner);

        // Deploy CCIPCrossChainBridge
        vm.broadcast();
        CCIPCrossChainBridge ccipCrossChainBridge = new CCIPCrossChainBridge(
            ohm,
            ccipRouter,
            owner
        );

        return (address(ccipCrossChainBridge), "olympus.periphery");
    }

    /// @notice Deploys the CCIPTokenPoolConfig policy for the local token pool.
    /// @dev    The pool is the lock/release pool on a canonical chain and the burn/mint pool
    ///         otherwise, resolved from the same sequence first so that the pool and the config
    ///         policy can be deployed together. `gracePeriod` defaults to
    ///         `olympus.config.CCIPTokenPoolConfig.gracePeriod` and can be overridden by the
    ///         sequence argument of the same name.
    function deployCCIPTokenPoolConfig() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address pool = ChainUtils._isCanonicalChain(chain)
            ? _getAddressNotZero("olympus.periphery.CCIPLockReleaseTokenPool")
            : _getAddressNotZero("olympus.policies.CCIPBurnMintTokenPool");
        uint32 gracePeriod = SafeCast.encodeUInt32(
            _readDeploymentArgUint256OrEnv(
                "CCIPTokenPoolConfig",
                "gracePeriod",
                "olympus.config.CCIPTokenPoolConfig.gracePeriod"
            )
        );

        // Log parameters
        console2.log("CCIPTokenPoolConfig parameters:");
        console2.log("  kernel", kernel);
        console2.log("  pool", pool);
        console2.log("  gracePeriod", gracePeriod);

        // Deploy
        vm.broadcast();
        CCIPTokenPoolConfig config = new CCIPTokenPoolConfig(Kernel(kernel), pool, gracePeriod);

        return (address(config), "olympus.policies");
    }

    /// @notice Deploys the CCIPTokenPoolConfigTimelock policy for the CCIPTokenPoolConfig policy.
    /// @dev    The config policy must already be deployed (in this sequence or in `env.json`); the
    ///         timelock constructor requires it to advertise `ICCIPTokenPoolConfig`,
    ///         `IConfigOperator` and `IEnabler` and to report the same Kernel.
    ///         `initialTimelockDelay` defaults to
    ///         `olympus.config.CCIPTokenPoolConfig.timelockDelay` and `gracePeriod` to
    ///         `olympus.config.CCIPTokenPoolConfig.gracePeriod`; both can be overridden by the
    ///         sequence arguments of the same name.
    function deployCCIPTokenPoolConfigTimelock() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address config = _getAddressNotZero("olympus.policies.CCIPTokenPoolConfig");
        uint48 initialTimelockDelay = SafeCast.encodeUInt48(
            _readDeploymentArgUint256OrEnv(
                "CCIPTokenPoolConfigTimelock",
                "initialTimelockDelay",
                "olympus.config.CCIPTokenPoolConfig.timelockDelay"
            )
        );
        uint32 gracePeriod = SafeCast.encodeUInt32(
            _readDeploymentArgUint256OrEnv(
                "CCIPTokenPoolConfigTimelock",
                "gracePeriod",
                "olympus.config.CCIPTokenPoolConfig.gracePeriod"
            )
        );

        // Log parameters
        console2.log("CCIPTokenPoolConfigTimelock parameters:");
        console2.log("  kernel", kernel);
        console2.log("  config", config);
        console2.log("  initialTimelockDelay", initialTimelockDelay);
        console2.log("  gracePeriod", gracePeriod);

        // Deploy
        vm.broadcast();
        CCIPTokenPoolConfigTimelock timelock = new CCIPTokenPoolConfigTimelock(
            Kernel(kernel),
            config,
            initialTimelockDelay,
            gracePeriod
        );

        return (address(timelock), "olympus.policies");
    }

    /// @notice Deploys the read-only checker that `CCIPTokenPoolConfigProposal` calls as its
    ///         first action, bound to the mainnet lock/release pool, the config policy and the
    ///         config timelock (both resolved from the same sequence first), OHM, the
    ///         TokenAdminRegistry, the ROLES module, the OCG timelock and the DAO MS.
    /// @dev    The checker constructor requires the config policy to report the pool, the
    ///         timelock to report the config policy, both policies to report the Kernel, the
    ///         Kernel to report the ROLES module and the pool to serve OHM, so a wrong binding
    ///         fails at deployment.
    function deployCCIPTokenPoolConfigProposalChecker() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address config = _getAddressNotZero("olympus.policies.CCIPTokenPoolConfig");
        address configTimelock = _getAddressNotZero("olympus.policies.CCIPTokenPoolConfigTimelock");
        address pool = _getAddressNotZero("olympus.periphery.CCIPLockReleaseTokenPool");
        address ohm = _getAddressNotZero("olympus.legacy.OHM");
        address registry = _envAddressNotZero("external.ccip.TokenAdminRegistry");
        address roles = _getAddressNotZero("olympus.modules.OlympusRoles");
        address ocgTimelock = _getAddressNotZero("olympus.governance.Timelock");
        address daoMS = _envAddressNotZero("olympus.multisig.dao");

        // Log parameters
        console2.log("CCIPTokenPoolConfigProposalChecker parameters:");
        console2.log("  kernel", kernel);
        console2.log("  config", config);
        console2.log("  configTimelock", configTimelock);
        console2.log("  pool", pool);
        console2.log("  ohm", ohm);
        console2.log("  registry", registry);
        console2.log("  roles", roles);
        console2.log("  ocgTimelock", ocgTimelock);
        console2.log("  daoMS", daoMS);

        // Deploy
        vm.broadcast();
        CCIPTokenPoolConfigProposalChecker checker = new CCIPTokenPoolConfigProposalChecker(
            kernel,
            config,
            configTimelock,
            pool,
            ohm,
            registry,
            roles,
            ocgTimelock,
            daoMS
        );

        return (address(checker), "olympus.proposals");
    }

    function deployOlympusHeart() public returns (address, string memory) {
        // Input parameters
        uint256 maxReward = _readDeploymentArgUint256("OlympusHeart", "maxReward");
        uint48 auctionDuration = SafeCast.encodeUInt48(
            _readDeploymentArgUint256("OlympusHeart", "auctionDuration")
        );

        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address distributor = _getAddressNotZero("olympus.policies.ZeroDistributor");

        // Log inputs
        console2.log("Heart parameters:");
        console2.log("  kernel", kernel);
        console2.log("  distributor", distributor);
        console2.log("  maxReward", maxReward);
        console2.log("  auctionDuration", auctionDuration);

        // Deploy
        vm.broadcast();
        OlympusHeart heart = new OlympusHeart(
            Kernel(kernel),
            IDistributor(distributor),
            maxReward,
            auctionDuration
        );

        return (address(heart), "olympus.policies");
    }

    function deployReceiptTokenManager() public returns (address, string memory) {
        // Deploy
        vm.broadcast();
        ReceiptTokenManager receiptTokenManager = new ReceiptTokenManager();

        return (address(receiptTokenManager), "olympus.periphery");
    }

    function deployDepositManager() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address receiptTokenManager = _getAddressNotZero("olympus.periphery.ReceiptTokenManager");

        // Log parameters
        console2.log("DepositManager parameters:");
        console2.log("  kernel", kernel);
        console2.log("  receiptTokenManager", receiptTokenManager);

        // Deploy
        vm.broadcast();
        DepositManager depositManager = new DepositManager(kernel, receiptTokenManager);

        return (address(depositManager), "olympus.policies");
    }

    function deployEmissionManager() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address ohm = _getAddressNotZero("olympus.legacy.OHM");
        address gohm = _getAddressNotZero("olympus.legacy.gOHM");
        address reserve = _getAddressNotZero("external.tokens.USDS");
        address sReserve = _getAddressNotZero("external.tokens.sUSDS");
        address bondAuctioneer = _getAddressNotZero(
            "external.bond-protocol.BondFixedTermAuctioneer"
        );
        address cdAuctioneer = _getAddressNotZero("olympus.policies.ConvertibleDepositAuctioneer");
        address teller = _getAddressNotZero("external.bond-protocol.BondFixedTermTeller");

        // Log parameters
        console2.log("EmissionManager parameters:");
        console2.log("  kernel", kernel);
        console2.log("  ohm", ohm);
        console2.log("  gohm", gohm);
        console2.log("  reserve", reserve);
        console2.log("  sReserve", sReserve);
        console2.log("  bondAuctioneer", bondAuctioneer);
        console2.log("  cdAuctioneer", cdAuctioneer);
        console2.log("  teller", teller);

        // Deploy
        vm.broadcast();
        EmissionManager emissionManager = new EmissionManager(
            Kernel(kernel),
            ohm,
            gohm,
            reserve,
            sReserve,
            bondAuctioneer,
            cdAuctioneer,
            teller
        );

        return (address(emissionManager), "olympus.policies");
    }

    function deployConvertibleDepositFacility() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address depositManager = _getAddressNotZero("olympus.policies.DepositManager");

        // Log parameters
        console2.log("ConvertibleDepositFacility parameters:");
        console2.log("  kernel", kernel);
        console2.log("  depositManager", depositManager);

        // Deploy
        vm.broadcast();
        ConvertibleDepositFacility cdFacility = new ConvertibleDepositFacility(
            kernel,
            depositManager
        );

        return (address(cdFacility), "olympus.policies");
    }

    function deployConvertibleDepositAuctioneer() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address cdFacility = _getAddressNotZero("olympus.policies.ConvertibleDepositFacility");
        address depositAsset = _getAddressNotZero("external.tokens.USDS");

        // Log parameters
        console2.log("ConvertibleDepositAuctioneer parameters:");
        console2.log("  kernel", kernel);
        console2.log("  cdFacility", cdFacility);
        console2.log("  depositAsset", depositAsset);

        // Deploy
        vm.broadcast();
        ConvertibleDepositAuctioneer cdAuctioneer = new ConvertibleDepositAuctioneer(
            kernel,
            cdFacility,
            depositAsset
        );

        return (address(cdAuctioneer), "olympus.policies");
    }

    function deployOlympusDepositPositionManager() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address tokenRenderer = _getAddressNotZero("olympus.periphery.PositionTokenRenderer");

        // Log parameters
        console2.log("OlympusDepositPositionManager parameters:");
        console2.log("  kernel", kernel);
        console2.log("  tokenRenderer", tokenRenderer);

        // Deploy
        vm.broadcast();
        OlympusDepositPositionManager depos = new OlympusDepositPositionManager(
            kernel,
            tokenRenderer
        );

        return (address(depos), "olympus.modules");
    }

    function deployPositionTokenRenderer() public returns (address, string memory) {
        // No dependencies needed for PositionTokenRenderer

        // Log parameters
        console2.log("PositionTokenRenderer parameters:");
        console2.log("  No constructor parameters");

        // Deploy
        vm.broadcast();
        PositionTokenRenderer renderer = new PositionTokenRenderer();

        return (address(renderer), "olympus.periphery");
    }

    function deployDepositRedemptionVault() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address depositManager = _getAddressNotZero("olympus.policies.DepositManager");

        // Log parameters
        console2.log("DepositRedemptionVault parameters:");
        console2.log("  kernel", kernel);
        console2.log("  depositManager", depositManager);

        // Deploy
        vm.broadcast();
        DepositRedemptionVault vault = new DepositRedemptionVault(kernel, depositManager);

        return (address(vault), "olympus.policies");
    }

    function deployReserveWrapper() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address reserve = _getAddressNotZero("external.tokens.USDS");
        address sReserve = _getAddressNotZero("external.tokens.sUSDS");

        // Log parameters
        console2.log("ReserveWrapper parameters:");
        console2.log("  kernel", kernel);
        console2.log("  reserve", reserve);
        console2.log("  sReserve", sReserve);

        // Deploy
        vm.broadcast();
        ReserveWrapper wrapper = new ReserveWrapper(kernel, reserve, sReserve);

        return (address(wrapper), "olympus.policies");
    }

    function deployZeroDistributor() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address staking = _getAddressNotZero("olympus.legacy.Staking");

        // Log parameters
        console2.log("ZeroDistributor parameters:");
        console2.log("  staking", staking);

        // Deploy
        vm.broadcast();
        ZeroDistributor zeroDistributor = new ZeroDistributor(staking);

        return (address(zeroDistributor), "olympus.policies");
    }

    function deployOlympusPriceV1() public returns (address, string memory) {
        // Input parameters
        uint32 observationFrequency = SafeCast.encodeUInt32(
            _readDeploymentArgUint256("OlympusPriceV1", "observationFrequency")
        );
        uint256 minimumTargetPrice = _readDeploymentArgUint256(
            "OlympusPriceV1",
            "minimumTargetPrice"
        );

        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address ohm = _getAddressNotZero("olympus.legacy.OHM");

        // Log parameters
        console2.log("PRICEv1.2 parameters:");
        console2.log("  kernel", kernel);
        console2.log("  ohm", ohm);
        console2.log("  observationFrequency", observationFrequency);
        console2.log("  minimumTargetPrice", minimumTargetPrice);

        // Deploy PRICEv1_2 (replaces existing PRICE module)
        vm.broadcast();
        OlympusPricev1_2 price = new OlympusPricev1_2(
            Kernel(kernel),
            ohm,
            observationFrequency,
            minimumTargetPrice
        );

        return (address(price), "olympus.modules");
    }

    function deployOlympusPriceConfig() public returns (address, string memory) {
        // Dependencies
        address kernel = _getAddressNotZero("olympus.Kernel");

        // Log parameters
        console2.log("PriceConfig parameters:");
        console2.log("  kernel", kernel);

        // Deploy PriceConfig policy (v1)
        vm.broadcast();
        OlympusPriceConfig priceConfig = new OlympusPriceConfig(Kernel(kernel));

        return (address(priceConfig), "olympus.policies");
    }

    function deployOlympusPriceConfigV2() public returns (address, string memory) {
        // Dependencies
        address kernel = _getAddressNotZero("olympus.Kernel");

        // Log parameters
        console2.log("PriceConfigv2 parameters:");
        console2.log("  kernel", kernel);

        // Deploy PriceConfigV2 policy (auto-enables on deployment)
        vm.broadcast();
        PriceConfigv2 priceConfig = new PriceConfigv2(Kernel(kernel));

        return (address(priceConfig), "olympus.policies");
    }

    // ========== PRICE SUBMODULE DEPLOYMENT FUNCTIONS ========== //

    function deployChainlinkPriceFeeds() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address priceModule = _getAddressNotZero("olympus.modules.OlympusPriceV1");

        // Log parameters
        console2.log("ChainlinkPriceFeeds parameters:");
        console2.log("  priceModule", priceModule);

        // Deploy
        vm.broadcast();
        ChainlinkPriceFeeds feeds = new ChainlinkPriceFeeds(Module(priceModule));

        return (address(feeds), "olympus.submodules.PRICE");
    }

    function deployPythPriceFeeds() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address priceModule = _getAddressNotZero("olympus.modules.OlympusPriceV1");

        // Log parameters
        console2.log("PythPriceFeeds parameters:");
        console2.log("  priceModule", priceModule);

        // Deploy
        vm.broadcast();
        PythPriceFeeds feeds = new PythPriceFeeds(Module(priceModule));

        return (address(feeds), "olympus.submodules.PRICE");
    }

    function deployUniswapV3Price() public returns (address, string memory) {
        uint32 averageBlockTimeSeconds = SafeCast.encodeUInt32(
            _readDeploymentArgUint256("UniswapV3Price", "averageBlockTimeSeconds")
        );
        address uniswapV3Factory = _envAddressNotZero("external.uniswap.UniswapV3Factory");

        // Dependencies
        console2.log("Checking dependencies");
        address priceModule = _getAddressNotZero("olympus.modules.OlympusPriceV1");

        // Log parameters
        console2.log("UniswapV3Price parameters:");
        console2.log("  priceModule", priceModule);
        console2.log("  averageBlockTimeSeconds", averageBlockTimeSeconds);
        console2.log("  uniswapV3Factory", uniswapV3Factory);

        // Deploy
        vm.broadcast();
        UniswapV3Price price = new UniswapV3Price(
            Module(priceModule),
            averageBlockTimeSeconds,
            uniswapV3Factory
        );

        return (address(price), "olympus.submodules.PRICE");
    }

    function deployERC4626Price() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address priceModule = _getAddressNotZero("olympus.modules.OlympusPriceV1");

        // Log parameters
        console2.log("ERC4626Price parameters:");
        console2.log("  priceModule", priceModule);

        // Deploy
        vm.broadcast();
        ERC4626Price price = new ERC4626Price(Module(priceModule));

        return (address(price), "olympus.submodules.PRICE");
    }

    function deploySimplePriceFeedStrategy() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address priceModule = _getAddressNotZero("olympus.modules.OlympusPriceV1");

        // Log parameters
        console2.log("SimplePriceFeedStrategy parameters:");
        console2.log("  priceModule", priceModule);

        // Deploy
        vm.broadcast();
        SimplePriceFeedStrategy strategy = new SimplePriceFeedStrategy(Module(priceModule));

        return (address(strategy), "olympus.submodules.PRICE");
    }

    function deployUniswapV2PoolTokenPrice() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address priceModule = _getAddressNotZero("olympus.modules.OlympusPriceV1");

        // Log parameters
        console2.log("UniswapV2PoolTokenPrice parameters:");
        console2.log("  priceModule", priceModule);

        // Deploy
        vm.broadcast();
        UniswapV2PoolTokenPrice price = new UniswapV2PoolTokenPrice(Module(priceModule));

        return (address(price), "olympus.submodules.PRICE");
    }

    function deployBalancerPoolTokenPrice() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address priceModule = _getAddressNotZero("olympus.modules.OlympusPriceV1");
        address balVault = _envAddressNotZero("external.balancer.BalancerVault");

        // Log parameters
        console2.log("BalancerPoolTokenPrice parameters:");
        console2.log("  priceModule", priceModule);
        console2.log("  balVault", balVault);

        // Deploy
        vm.broadcast();
        BalancerPoolTokenPrice price = new BalancerPoolTokenPrice(
            Module(priceModule),
            IVault(balVault)
        );

        return (address(price), "olympus.submodules.PRICE");
    }

    // ========== ORACLE FACTORY DEPLOYMENT FUNCTIONS ========== //

    function deployChainlinkOracleFactory() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address priceCache = _getAddressNotZero("olympus.policies.PriceCache");

        // Log parameters
        console2.log("ChainlinkOracleFactory parameters:");
        console2.log("  kernel", kernel);
        console2.log("  priceCache", priceCache);

        // Deploy
        vm.broadcast();
        ChainlinkOracleFactory factory = new ChainlinkOracleFactory(Kernel(kernel), priceCache);

        return (address(factory), "olympus.policies");
    }

    function deployMorphoOracleFactory() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address priceCache = _getAddressNotZero("olympus.policies.PriceCache");

        // Log parameters
        console2.log("MorphoOracleFactory parameters:");
        console2.log("  kernel", kernel);
        console2.log("  priceCache", priceCache);

        // Deploy
        vm.broadcast();
        MorphoOracleFactory factory = new MorphoOracleFactory(Kernel(kernel), priceCache);

        return (address(factory), "olympus.policies");
    }

    function deployERC7726OracleFactory() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address priceCache = _getAddressNotZero("olympus.policies.PriceCache");

        // Log parameters
        console2.log("ERC7726OracleFactory parameters:");
        console2.log("  kernel", kernel);
        console2.log("  priceCache", priceCache);

        // Deploy
        vm.broadcast();
        ERC7726OracleFactory factory = new ERC7726OracleFactory(Kernel(kernel), priceCache);

        return (address(factory), "olympus.policies");
    }

    function deployPriceCache() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        uint8 unitOfAccountDecimals = SafeCast.encodeUInt8(
            _readDeploymentArgUint256("PriceCache", "unitOfAccountDecimals")
        );
        string memory unitOfAccountSymbol = _readDeploymentArgString(
            "PriceCache",
            "unitOfAccountSymbol"
        );

        // Log parameters
        console2.log("PriceCache parameters:");
        console2.log("  kernel", kernel);
        console2.log("  unitOfAccountDecimals", unitOfAccountDecimals);
        console2.log("  unitOfAccountSymbol", unitOfAccountSymbol);

        // Deploy
        vm.startBroadcast();
        PriceCache cache = new PriceCache(
            Kernel(kernel),
            unitOfAccountDecimals,
            unitOfAccountSymbol
        );
        vm.stopBroadcast();

        console2.log("PriceCache deployed at", address(cache));
        return (address(cache), "olympus.policies");
    }

    // ========== MOCK PRICE FEED DEPLOYMENT FUNCTIONS ========== //

    function deploydaiEthPriceFeed() public returns (address, string memory) {
        // Log parameters
        console2.log(
            "Deploying DAI/ETH MockPriceFeedOwned with decimals:",
            _MOCK_PRICE_FEED_DECIMALS
        );

        // Deploy
        vm.broadcast();
        MockPriceFeedOwned priceFeed = new MockPriceFeedOwned();

        vm.broadcast();
        priceFeed.setDecimals(_MOCK_PRICE_FEED_DECIMALS);

        // Set description
        vm.broadcast();
        priceFeed.setDescription("DAI / ETH");

        return (address(priceFeed), "external.chainlink");
    }

    function deployohmEthPriceFeed() public returns (address, string memory) {
        // Log parameters
        console2.log(
            "Deploying OHM/ETH MockPriceFeedOwned with decimals:",
            _MOCK_PRICE_FEED_DECIMALS
        );

        // Deploy
        vm.broadcast();
        MockPriceFeedOwned priceFeed = new MockPriceFeedOwned();

        vm.broadcast();
        priceFeed.setDecimals(_MOCK_PRICE_FEED_DECIMALS);

        // Set description
        vm.broadcast();
        priceFeed.setDescription("OHMv2 / ETH");

        return (address(priceFeed), "external.chainlink");
    }

    /// @notice Deploy and set up a mock OHM/USD feed for testnets, then transfer ownership to the DAO.
    function deployohmUsdPriceFeed() public returns (address, string memory) {
        int256 initialPrice = sequenceFile.readInt(
            ".sequence[?(@.name == 'ohmUsdPriceFeed')].args.initialPrice"
        );
        if (!ChainUtils._isTestnetChain(chain) || initialPrice <= 0)
            revert DeployV3_InvalidMockPriceFeed();
        address owner = _getAddressNotZero("olympus.multisig.dao");
        console2.log("Deploying OHM/USD mock feed, owner", owner);
        console2.logInt(initialPrice);
        vm.broadcast();
        MockPriceFeedOwned priceFeed = new MockPriceFeedOwned();
        vm.broadcast();
        priceFeed.setDecimals(_MOCK_PRICE_FEED_DECIMALS);
        vm.broadcast();
        priceFeed.setDescription("OHM / USD");
        vm.broadcast();
        priceFeed.setLatestAnswer(initialPrice);
        vm.broadcast();
        priceFeed.setTimestamp(vm.getBlockTimestamp());
        vm.broadcast();
        priceFeed.setRoundId(1);
        vm.broadcast();
        priceFeed.setAnsweredInRound(1);
        vm.broadcast();
        priceFeed.transferOwnership(owner);
        return (address(priceFeed), "external.chainlink");
    }

    /// @notice Deploy a mintable token owned by the DAO on a testnet.
    /// @dev Reverts if the chain is not a testnet or the registry key is already set.
    ///
    /// @param deploymentName_ Name of the sequence entry and registry key
    /// @return address Address of the new token
    /// @return string Registry key prefix
    function deployMockToken(
        string calldata deploymentName_
    ) public returns (address, string memory) {
        _validateMockTokenDeployment(deploymentName_);
        string memory name = _readDeploymentArgString(deploymentName_, "name");
        string memory symbol = _readDeploymentArgString(deploymentName_, "symbol");
        address owner = _getAddressNotZero("olympus.multisig.dao");
        vm.broadcast();
        OwnedERC20 token = new OwnedERC20(name, symbol, owner);
        return (address(token), "external.tokens");
    }

    /// @notice Deploy a test vault for the specified underlying token.
    /// @dev Reverts if the chain is not a testnet, the registry key is set or the asset is missing.
    ///
    /// @param deploymentName_ Name of the sequence entry and registry key
    /// @return address Address of the new vault
    /// @return string Registry key prefix
    function deployMockERC4626(
        string calldata deploymentName_
    ) public returns (address, string memory) {
        _validateMockTokenDeployment(deploymentName_);
        string memory name = _readDeploymentArgString(deploymentName_, "name");
        string memory symbol = _readDeploymentArgString(deploymentName_, "symbol");
        address token = _getAddressNotZero(_readDeploymentArgString(deploymentName_, "asset"));
        vm.broadcast();
        MockERC4626 vault = new MockERC4626(OpenZeppelinIERC20(token), name, symbol);
        return (address(vault), "external.tokens");
    }

    /// @notice Check that the chain is a testnet and the token registry key is unused.
    ///
    /// @param deploymentName_ Name of the registry key under external.tokens
    function _validateMockTokenDeployment(string memory deploymentName_) internal view {
        if (
            !ChainUtils._isTestnetChain(chain) ||
            _envAddress(string.concat("external.tokens.", deploymentName_)) != address(0)
        ) revert DeployV3_InvalidMockToken();
    }

    // ===== OCG ACTIVATOR CONTRACTS ===== //

    function deployConvertibleDepositActivator() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address timelock = _getAddressNotZero("olympus.governance.Timelock");
        address depositManager = _getAddressNotZero("olympus.policies.DepositManager");
        address cdFacility = _getAddressNotZero("olympus.policies.ConvertibleDepositFacility");
        address cdAuctioneer = _getAddressNotZero("olympus.policies.ConvertibleDepositAuctioneer");
        address depositRedemptionVault = _getAddressNotZero(
            "olympus.policies.DepositRedemptionVault"
        );
        address emissionManager = _getAddressNotZero("olympus.policies.EmissionManager");
        address heart = _getAddressNotZero("olympus.policies.OlympusHeart");
        address reserveWrapper = _getAddressNotZero("olympus.policies.ReserveWrapper");

        // Log parameters
        console2.log("ConvertibleDepositActivator parameters:");
        console2.log("  owner", timelock);
        console2.log("  depositManager", depositManager);
        console2.log("  cdFacility", cdFacility);
        console2.log("  cdAuctioneer", cdAuctioneer);
        console2.log("  depositRedemptionVault", depositRedemptionVault);
        console2.log("  emissionManager", emissionManager);
        console2.log("  heart", heart);
        console2.log("  reserveWrapper", reserveWrapper);

        // Deploy
        vm.broadcast();
        ConvertibleDepositActivator activator = new ConvertibleDepositActivator(
            timelock,
            depositManager,
            cdFacility,
            cdAuctioneer,
            depositRedemptionVault,
            emissionManager,
            heart,
            reserveWrapper
        );

        return (address(activator), "olympus.proposals");
    }

    function deployConvertibleDepositAuctioneerLimitOrders()
        public
        returns (address, string memory)
    {
        // Dependencies
        console2.log("Checking dependencies");
        address owner = _getAddressNotZero("olympus.multisig.dao");
        address depositManager = _getAddressNotZero("olympus.policies.DepositManager");
        address cdAuctioneer = _getAddressNotZero("olympus.policies.ConvertibleDepositAuctioneer");
        address usds = _getAddressNotZero("external.tokens.USDS");
        address sUsds = _getAddressNotZero("external.tokens.sUSDS");
        address positionNft = _getAddressNotZero("olympus.modules.OlympusDepositPositionManager");
        address yieldRecipient = _getAddressNotZero("olympus.modules.OlympusTreasury");

        // Read arrays from args
        uint8[] memory depositPeriods = _readDeploymentArgUint8Array(
            "ConvertibleDepositAuctioneerLimitOrders",
            "depositPeriods"
        );
        address[] memory receiptTokens = _readDeploymentArgAddressArray(
            "ConvertibleDepositAuctioneerLimitOrders",
            "receiptTokens"
        );

        // Log parameters
        console2.log("ConvertibleDepositAuctioneerLimitOrders parameters:");
        console2.log("  owner", owner);
        console2.log("  depositManager", depositManager);
        console2.log("  cdAuctioneer", cdAuctioneer);
        console2.log("  usds", usds);
        console2.log("  sUsds", sUsds);
        console2.log("  positionNft", positionNft);
        console2.log("  yieldRecipient", yieldRecipient);
        console2.log("  depositPeriods count", depositPeriods.length);
        console2.log("  receiptTokens count", receiptTokens.length);
        for (uint256 i; i < depositPeriods.length; i++) {
            console2.log("  depositPeriod", depositPeriods[i]);
            console2.log("  receiptToken", receiptTokens[i]);
        }

        // Deploy
        vm.broadcast();
        CDAuctioneerLimitOrders limitOrders = new CDAuctioneerLimitOrders(
            owner,
            depositManager,
            cdAuctioneer,
            usds,
            sUsds,
            positionNft,
            yieldRecipient,
            depositPeriods,
            receiptTokens
        );

        return (address(limitOrders), "olympus.periphery");
    }

    // ===== MIGRATION CONTRACTS ===== //

    function deployTempOHM() public returns (address, string memory) {
        // Input parameters
        string memory name = _readDeploymentArgString("TempOHM", "name");
        string memory symbol = _readDeploymentArgString("TempOHM", "symbol");
        address initialOwner = _envAddressNotZero("olympus.multisig.dao");

        // Log parameters
        console2.log("TempOHM parameters:");
        console2.log("  name", name);
        console2.log("  symbol", symbol);
        console2.log("  initialOwner", initialOwner);

        // Deploy
        vm.broadcast();
        OwnedERC20 tempOHM = new OwnedERC20(name, symbol, initialOwner);

        return (address(tempOHM), "external.tokens");
    }

    function deployBurner() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address ohm = _getAddressNotZero("olympus.legacy.OHM");

        // Log parameters
        console2.log("Burner parameters:");
        console2.log("  kernel", kernel);
        console2.log("  ohm", ohm);

        // Deploy
        vm.broadcast();
        Burner burner = new Burner(Kernel(kernel), ERC20(ohm));

        return (address(burner), "olympus.policies");
    }

    function deployMigrationProposalHelper() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address owner = _getAddressNotZero("olympus.governance.Timelock");
        address admin = _getAddressNotZero("olympus.multisig.dao");
        address burner = _getAddressNotZero("olympus.policies.Burner");
        address tempOHM = _getAddressNotZero("external.tokens.TempOHM");

        // Read OHMv1ToMigrate from args
        uint256 OHMv1ToMigrate = _readDeploymentArgUint256(
            "MigrationProposalHelper",
            "OHMv1ToMigrate"
        );

        // Log parameters
        console2.log("MigrationProposalHelper parameters:");
        console2.log("  owner", owner);
        console2.log("  admin", admin);
        console2.log("  burner", burner);
        console2.log("  tempOHM", tempOHM);
        console2.log("  OHMv1ToMigrate", OHMv1ToMigrate);

        // Deploy
        vm.broadcast();
        MigrationProposalHelper helper = new MigrationProposalHelper(
            owner,
            admin,
            burner,
            tempOHM,
            OHMv1ToMigrate
        );

        return (address(helper), "olympus.proposals");
    }

    function deployV1Migrator() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address ohmV1 = _getAddressNotZero("olympus.legacy.OHMv1");
        address gohm = _getAddressNotZero("olympus.legacy.gOHM");
        bytes32 merkleRoot = bytes32(0); // Set to zero, will be set to a valid root after the proposal is executed

        // Log parameters
        console2.log("V1Migrator parameters:");
        console2.log("  kernel", kernel);
        console2.log("  ohmV1", ohmV1);
        console2.log("  gohm", gohm);
        console2.log("  merkleRoot", vm.toString(merkleRoot));

        // Deploy
        vm.broadcast();
        V1Migrator migrator = new V1Migrator(
            Kernel(kernel),
            IERC20(ohmV1),
            IgOHM(gohm),
            merkleRoot
        );

        return (address(migrator), "olympus.policies");
    }

    // ===== COOLER AND DELEGATION ===== //

    function deployDelegateEscrowFactory() public returns (address, string memory) {
        address gohm = _getAddressNotZero("olympus.legacy.gOHM");

        vm.broadcast();
        return (address(new DelegateEscrowFactory(gohm)), "olympus.periphery");
    }

    function deployOlympusGovDelegation() public returns (address, string memory) {
        Kernel kernel = Kernel(_getAddressNotZero("olympus.Kernel"));
        address gohm = _getAddressNotZero("olympus.legacy.gOHM");
        DelegateEscrowFactory factory = DelegateEscrowFactory(
            _getAddressNotZero("olympus.periphery.DelegateEscrowFactory")
        );

        vm.broadcast();
        return (address(new OlympusGovDelegation(kernel, gohm, factory)), "olympus.modules");
    }

    function deployCoolerV2LtvOracle() public returns (address, string memory) {
        string memory name = "CoolerV2LtvOracle";
        address kernel = _getAddressNotZero("olympus.Kernel");
        address gohm = _getAddressNotZero("olympus.legacy.gOHM");
        address usds = _getAddressNotZero("external.tokens.USDS");

        uint96 initialLtv = SafeCast.encodeUInt96(
            _readDeploymentArgUint256(name, "initialOriginationLtv")
        );
        uint96 maxLtvDelta = SafeCast.encodeUInt96(
            _readDeploymentArgUint256(name, "maxOriginationLtvDelta")
        );
        uint32 minTargetTimeDelta = SafeCast.encodeUInt32(
            _readDeploymentArgUint256(name, "minOriginationLtvTargetTimeDelta")
        );
        uint96 maxLtvRate = SafeCast.encodeUInt96(
            _readDeploymentArgUint256(name, "maxOriginationLtvRateOfChange")
        );
        uint16 maxPremium = SafeCast.encodeUInt16(
            _readDeploymentArgUint256(name, "maxLiquidationLtvPremiumBps")
        );
        uint16 premium = SafeCast.encodeUInt16(
            _readDeploymentArgUint256(name, "liquidationLtvPremiumBps")
        );
        if (
            initialLtv == 0 ||
            maxLtvDelta == 0 ||
            minTargetTimeDelta == 0 ||
            maxLtvRate == 0 ||
            maxPremium == 0 ||
            premium == 0
        ) {
            revert DeployV3_InvalidCoolerParameters();
        }

        vm.broadcast();
        CoolerLtvOracle oracle = new CoolerLtvOracle(
            kernel,
            gohm,
            usds,
            initialLtv,
            maxLtvDelta,
            minTargetTimeDelta,
            maxLtvRate,
            maxPremium,
            premium
        );
        return (address(oracle), "olympus.policies");
    }

    function deployCoolerV2TreasuryBorrower() public returns (address, string memory) {
        address kernel = _getAddressNotZero("olympus.Kernel");
        address susds = _getAddressNotZero("external.tokens.sUSDS");

        vm.broadcast();
        return (address(new CoolerTreasuryBorrower(kernel, susds)), "olympus.policies");
    }

    function deployCoolerV2() public returns (address, string memory) {
        address ohm = _getAddressNotZero("olympus.legacy.OHM");
        address gohm = _getAddressNotZero("olympus.legacy.gOHM");
        address staking = _getAddressNotZero("olympus.legacy.Staking");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address oracle = _getAddressNotZero("olympus.policies.CoolerV2LtvOracle");
        uint96 interestRate = SafeCast.encodeUInt96(
            _readDeploymentArgUint256("CoolerV2", "interestRateWad")
        );
        uint256 minDebt = _readDeploymentArgUint256("CoolerV2", "minDebtRequired");
        if (interestRate == 0 || minDebt == 0) revert DeployV3_InvalidCoolerParameters();

        vm.broadcast();
        MonoCooler cooler = new MonoCooler(
            ohm,
            gohm,
            staking,
            kernel,
            oracle,
            interestRate,
            minDebt
        );
        return (address(cooler), "olympus.policies");
    }

    function deployCoolerV2Composites() public returns (address, string memory) {
        MonoCooler cooler = MonoCooler(_getAddressNotZero("olympus.policies.CoolerV2"));
        address owner = _getAddressNotZero("olympus.multisig.dao");

        vm.broadcast();
        return (address(new CoolerComposites(cooler, owner)), "olympus.periphery");
    }

    function deployCoolerV2Migrator() public returns (address, string memory) {
        address owner = _getAddressNotZero("olympus.multisig.dao");
        address cooler = _getAddressNotZero("olympus.policies.CoolerV2");
        address dai = _getAddressNotZero("external.tokens.DAI");
        address usds = _getAddressNotZero("external.tokens.USDS");
        address gohm = _getAddressNotZero("olympus.legacy.gOHM");
        address daiUsdsMigrator = _getAddressNotZero("external.maker.daiUsdsMigrator");
        address flash = _getAddressNotZero("external.maker.flash");
        address chreg = _getAddressNotZero("olympus.modules.OlympusClearinghouseRegistry");
        address[] memory factories = new address[](1);
        factories[0] = _getAddressNotZero("external.cooler.CoolerFactory");

        vm.broadcast();
        CoolerV2Migrator migrator = new CoolerV2Migrator(
            owner,
            cooler,
            dai,
            usds,
            gohm,
            daiUsdsMigrator,
            flash,
            chreg,
            factories
        );
        return (address(migrator), "olympus.periphery");
    }

    function deployLoanConsolidator() public returns (address, string memory) {
        address kernel = _getAddressNotZero("olympus.Kernel");
        uint256 fee = _readDeploymentArgUint256("LoanConsolidator", "feePercentage");

        vm.broadcast();
        return (address(new LoanConsolidator(kernel, fee)), "olympus.policies");
    }

    function deployClearinghouse() public returns (address, string memory) {
        address ohm = _getAddressNotZero("olympus.legacy.OHM");
        address gohm = _getAddressNotZero("olympus.legacy.gOHM");
        address staking = _getAddressNotZero("olympus.legacy.Staking");
        address susds = _getAddressNotZero("external.tokens.sUSDS");
        address kernel = _getAddressNotZero("olympus.Kernel");
        string memory factoryKey = "external.cooler.CoolerFactory";
        address factory = deployedTo[factoryKey];
        if (factory == address(0)) factory = _envAddress(factoryKey);
        if (factory == address(0)) {
            // The broadcast cheatcode cannot reenter this deployment script.
            // forge-lint: disable-next-line(reentrancy-no-eth)
            vm.broadcast();
            factory = address(new CoolerFactory());
            deployedTo[factoryKey] = factory;
            deployedToKeys.push(factoryKey);
        }

        vm.broadcast();
        Clearinghouse clearinghouse = new Clearinghouse(ohm, gohm, staking, susds, factory, kernel);
        return (address(clearinghouse), "olympus.policies");
    }

    function deployOlympusClearinghouseRegistry() public returns (address, string memory) {
        Kernel kernel = Kernel(_getAddressNotZero("olympus.Kernel"));
        address clearinghouse = _getAddressNotZero("olympus.policies.Clearinghouse");
        address[] memory inactive = _readDeploymentArgAddressArray(
            "OlympusClearinghouseRegistry",
            "inactive"
        );

        vm.broadcast();
        return (
            address(new OlympusClearinghouseRegistry(kernel, clearinghouse, inactive)),
            "olympus.modules"
        );
    }

    // ===== YIELD REPURCHASE FACILITY V2 ===== //

    // The facility itself is deployed by DeployYieldRepurchaseFacilityV2, at the end of this file.
    // The grace periods default to `olympus.config.YieldRepurchaseFacilityV2.gracePeriod` of the
    // chain in `env.json`, and the settings of the task to `taskGasReserve` and `taskSkipDelay`
    // next to it; a sequence argument overrides each of them. The launch values of the activator
    // are read from `env.json` only.

    /// @notice Deploys the configuration policy, not yet bound to a facility.
    /// @dev The facility is bound after the Kernel activation through `setFacility`.
    function deployYieldRepurchaseFacilityV2Config() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        uint32 gracePeriod = _readYieldRepurchaseFacilityV2GracePeriod(
            "YieldRepurchaseFacilityV2Config"
        );

        // Log parameters
        console2.log("YieldRepurchaseFacilityV2Config parameters:");
        console2.log("  kernel", kernel);
        console2.log("  gracePeriod", gracePeriod);

        // Deploy
        vm.broadcast();
        YieldRepurchaseFacilityV2Config config = new YieldRepurchaseFacilityV2Config(
            Kernel(kernel),
            gracePeriod
        );

        return (address(config), "olympus.policies");
    }

    /// @notice Deploys the config timelock of the configuration policy.
    /// @dev The configuration policy must be deployed first, in this sequence or in `env.json`:
    ///      the constructor requires it to advertise `IYieldRepurchaseFacilityV2Config`,
    ///      `IConfigOperator` and `IEnabler` and to report the same Kernel.
    function deployYieldRepurchaseFacilityV2ConfigTimelock()
        public
        returns (address, string memory)
    {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address config = _getAddressNotZero("olympus.policies.YieldRepurchaseFacilityV2Config");
        uint32 gracePeriod = _readYieldRepurchaseFacilityV2GracePeriod(
            "YieldRepurchaseFacilityV2ConfigTimelock"
        );

        // Log parameters
        console2.log("YieldRepurchaseFacilityV2ConfigTimelock parameters:");
        console2.log("  kernel", kernel);
        console2.log("  config", config);
        console2.log("  gracePeriod", gracePeriod);

        // Deploy
        vm.broadcast();
        YieldRepurchaseFacilityV2ConfigTimelock timelock = new YieldRepurchaseFacilityV2ConfigTimelock(
                Kernel(kernel),
                config,
                gracePeriod
            );

        return (address(timelock), "olympus.policies");
    }

    /// @notice Deploys the Clearinghouse interest calculator of the facility.
    /// @dev The calculator takes no constructor argument and is bound to no facility: the
    ///      facility names it in its constructor and passes itself to each call.
    function deployYieldRepurchaseFacilityV2ClearinghouseCalculator()
        public
        returns (address, string memory)
    {
        // Log parameters
        console2.log("YieldRepurchaseFacilityV2ClearinghouseCalculator has no parameters");

        // Deploy
        vm.broadcast();
        YieldRepurchaseFacilityV2ClearinghouseCalculator calculator = new YieldRepurchaseFacilityV2ClearinghouseCalculator();

        return (address(calculator), "olympus.periphery");
    }

    /// @notice Deploys the Heart task of the facility, not yet named by the facility.
    /// @dev The facility must be deployed first, in this sequence or in `env.json`: the constructor
    ///      requires it to advertise `IYieldRepurchaseFacilityV2Write` and to report the same
    ///      Kernel. The facility names the task through `setTask`, which the activator calls.
    ///
    ///      The gas reserve and the skip delay default to `taskGasReserve` (gas units) and
    ///      `taskSkipDelay` (seconds) under `olympus.config.YieldRepurchaseFacilityV2` of the chain
    ///      in `env.json`; the sequence arguments `gasReserve` and `skipDelay` override them. A
    ///      zero is accepted from a sequence argument only.
    function deployYieldRepurchaseFacilityV2Task() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address facility = _getAddressNotZero("olympus.policies.YieldRepurchaseFacilityV2");
        uint32 gasReserve = SafeCast.encodeUInt32(
            _readDeploymentArgUint256OrEnv(
                "YieldRepurchaseFacilityV2Task",
                "gasReserve",
                string.concat(_YIELD_REPURCHASE_FACILITY_V2_CONFIG_KEY, ".taskGasReserve")
            )
        );
        uint32 skipDelay = SafeCast.encodeUInt32(
            _readDeploymentArgUint256OrEnv(
                "YieldRepurchaseFacilityV2Task",
                "skipDelay",
                string.concat(_YIELD_REPURCHASE_FACILITY_V2_CONFIG_KEY, ".taskSkipDelay")
            )
        );

        // Log parameters
        console2.log("YieldRepurchaseFacilityV2Task parameters:");
        console2.log("  kernel", kernel);
        console2.log("  facility", facility);
        console2.log("  gasReserve", gasReserve);
        console2.log("  skipDelay", skipDelay);

        // Deploy
        vm.broadcast();
        YieldRepurchaseFacilityV2Task task = new YieldRepurchaseFacilityV2Task(
            Kernel(kernel),
            facility,
            gasReserve,
            skipDelay
        );

        return (address(task), "olympus.policies");
    }

    /// @notice Deploys the lens of the facility.
    /// @dev The facility must be deployed first, in this sequence or in `env.json`.
    function deployYieldRepurchaseFacilityV2Lens() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address facility = _getAddressNotZero("olympus.policies.YieldRepurchaseFacilityV2");

        // Log parameters
        console2.log("YieldRepurchaseFacilityV2Lens parameters:");
        console2.log("  facility", facility);

        // Deploy
        vm.broadcast();
        YieldRepurchaseFacilityV2Lens lens = new YieldRepurchaseFacilityV2Lens(facility);

        return (address(lens), "olympus.periphery");
    }

    /// @notice Deploys the one-use activator of the launch, bound to the stack and to the
    ///         launch values of `env.json`.
    /// @dev The six policies of the stack and the Clearinghouse interest calculator must be
    ///      deployed first, in this sequence or in `env.json`: the constructor of the activator
    ///      reads the bindings of the policies. The launch values
    ///      are the desired state of the chain: `olympus.config.BackingOracle.backing` and, under
    ///      `olympus.config.YieldRepurchaseFacilityV2`, `initialDiscount`, `maxPricePremium`,
    ///      `assets` and `clearinghouses`, read through `BackingOracleConfigLib` and
    ///      `YieldRepurchaseFacilityV2ConfigLib` with their bounds. A value that changes after
    ///      this deployment requires another activator: the launch proposal rejects an
    ///      activator whose values differ from `env.json`.
    ///
    ///      Reverts if `env.json` does not declare exactly the sUSDS vault and the sUSDe vault,
    ///      declares one of them with `enabled: false`, or names another backing vault than the
    ///      sUSDS vault: the activator registers these two vaults, both enabled, with the sUSDS
    ///      vault as the backing vault.
    function deployYieldRepurchaseFacilityV2Activator() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address timelock = _getAddressNotZero("olympus.governance.Timelock");
        IYieldRepurchaseFacilityV2Activator.Deployment memory deployment;
        deployment.kernel = _getAddressNotZero("olympus.Kernel");
        deployment.backingOracle = _getAddressNotZero("olympus.policies.BackingOracle");
        deployment.backingOracleConfigTimelock = _getAddressNotZero(
            "olympus.policies.BackingOracleConfigTimelock"
        );
        deployment.config = _getAddressNotZero("olympus.policies.YieldRepurchaseFacilityV2Config");
        deployment.configTimelock = _getAddressNotZero(
            "olympus.policies.YieldRepurchaseFacilityV2ConfigTimelock"
        );
        deployment.facility = _getAddressNotZero("olympus.policies.YieldRepurchaseFacilityV2");
        deployment.task = _getAddressNotZero("olympus.policies.YieldRepurchaseFacilityV2Task");
        deployment.clearinghouseCalculator = _getAddressNotZero(
            "olympus.periphery.YieldRepurchaseFacilityV2ClearinghouseCalculator"
        );
        deployment.yieldRepoV1 = _getAddressNotZero("olympus.policies.YieldRepurchaseFacility");
        deployment.heart = _getAddressNotZero("olympus.policies.OlympusHeart");
        deployment.bondAuctioneer = _getAddressNotZero(
            "external.bond-protocol.BondFixedTermAuctioneer"
        );
        deployment.ohm = _getAddressNotZero("olympus.legacy.OHM");
        deployment.usds = _getAddressNotZero("external.tokens.USDS");
        deployment.sUsds = _getAddressNotZero("external.tokens.sUSDS");
        deployment.usde = _getAddressNotZero("external.tokens.USDe");
        deployment.sUsde = _getAddressNotZero("external.tokens.sUSDe");

        IYieldRepurchaseFacilityV2Activator.LaunchParameters
            memory parameters = _readYieldRepurchaseFacilityV2LaunchParameters(
                deployment.sUsds,
                deployment.sUsde
            );

        // Log parameters
        console2.log("YieldRepurchaseFacilityV2Activator parameters:");
        console2.log("  timelock", timelock);
        console2.log("  task", deployment.task);
        console2.log("  clearinghouseCalculator", deployment.clearinghouseCalculator);
        console2.log("  backing", parameters.backing);
        console2.log("  initialDiscount", parameters.initialDiscount);
        console2.log("  maxPricePremium", parameters.maxPricePremium);
        console2.log("  sUSDS yieldBuybackShare", parameters.sUsds.yieldBuybackShare);
        console2.log("  sUSDS sellShares", parameters.sUsds.sellShares);
        console2.log(
            "  sUSDS clearinghouseYieldCap",
            uint256(parameters.sUsds.clearinghouseYieldCap)
        );
        console2.log("  sUSDS weeklyYieldCap", uint256(parameters.sUsds.weeklyYieldCap));
        console2.log("  sUSDe yieldBuybackShare", parameters.sUsde.yieldBuybackShare);
        console2.log("  sUSDe sellShares", parameters.sUsde.sellShares);
        console2.log(
            "  sUSDe clearinghouseYieldCap",
            uint256(parameters.sUsde.clearinghouseYieldCap)
        );
        console2.log("  sUSDe weeklyYieldCap", uint256(parameters.sUsde.weeklyYieldCap));
        for (uint256 i = 0; i < parameters.clearinghouses.length; ++i) {
            console2.log("  clearinghouse", parameters.clearinghouses[i].clearinghouse);
            console2.log(
                "    status",
                YieldRepurchaseFacilityV2ConfigLib.statusName(parameters.clearinghouses[i].status)
            );
            console2.log("    reserve", parameters.clearinghouses[i].reserve);
            console2.log("    offset", parameters.clearinghouses[i].offset);
        }

        // Deploy
        vm.broadcast();
        YieldRepurchaseFacilityV2Activator activator = new YieldRepurchaseFacilityV2Activator(
            timelock,
            deployment,
            parameters
        );

        return (address(activator), "olympus.proposals");
    }

    /// @notice Reads the launch values of the activator from the desired state of `env.json`.
    /// @dev Reverts if the desired state is malformed (see
    ///      `YieldRepurchaseFacilityV2ConfigLib` and `BackingOracleConfigLib`), or if it does
    ///      not declare exactly the two vaults, both enabled, with `sUsds_` as the backing
    ///      vault.
    /// @param sUsds_ The sUSDS vault.
    /// @param sUsde_ The sUSDe vault.
    function _readYieldRepurchaseFacilityV2LaunchParameters(
        address sUsds_,
        address sUsde_
    )
        internal
        view
        returns (IYieldRepurchaseFacilityV2Activator.LaunchParameters memory parameters)
    {
        YieldRepurchaseFacilityV2ConfigLib.DesiredConfig
            memory desired = YieldRepurchaseFacilityV2ConfigLib.desiredConfig(env, chain);

        (
            bool sUsdsDeclared,
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory sUsds
        ) = YieldRepurchaseFacilityV2ConfigLib.findAsset(desired.assets, sUsds_);
        (
            bool sUsdeDeclared,
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory sUsde
        ) = YieldRepurchaseFacilityV2ConfigLib.findAsset(desired.assets, sUsde_);
        require(
            desired.assets.length == _YIELD_REPURCHASE_FACILITY_V2_LAUNCH_ASSET_COUNT &&
                sUsdsDeclared &&
                sUsdeDeclared,
            "The activator registers the sUSDS and sUSDe vaults: olympus.config.YieldRepurchaseFacilityV2.assets must declare exactly these two"
        );
        require(
            sUsds.enabled && sUsde.enabled,
            "The activator registers both vaults enabled: olympus.config.YieldRepurchaseFacilityV2.assets must not declare enabled: false"
        );
        require(
            desired.backingVault == sUsds_,
            "The activator designates the sUSDS vault as the backing vault: olympus.config.YieldRepurchaseFacilityV2.backingVault must name sUSDS"
        );

        parameters.backing = BackingOracleConfigLib.desiredBacking(env, chain);
        parameters.initialDiscount = desired.parameters.initialDiscount;
        parameters.maxPricePremium = desired.parameters.maxPricePremium;
        parameters.sUsds = IYieldRepurchaseFacilityV2Activator.AssetParameters({
            yieldBuybackShare: sUsds.yieldBuybackShare,
            sellShares: sUsds.sellShares,
            clearinghouseYieldCap: sUsds.clearinghouseYieldCap,
            weeklyYieldCap: sUsds.weeklyYieldCap
        });
        parameters.sUsde = IYieldRepurchaseFacilityV2Activator.AssetParameters({
            yieldBuybackShare: sUsde.yieldBuybackShare,
            sellShares: sUsde.sellShares,
            clearinghouseYieldCap: sUsde.clearinghouseYieldCap,
            weeklyYieldCap: sUsde.weeklyYieldCap
        });
        parameters
            .clearinghouses = new IYieldRepurchaseFacilityV2Activator.ClearinghouseParameters[](
            desired.clearinghouses.length
        );
        for (uint256 i = 0; i < desired.clearinghouses.length; ++i) {
            parameters.clearinghouses[i] = IYieldRepurchaseFacilityV2Activator
                .ClearinghouseParameters({
                    clearinghouse: desired.clearinghouses[i].clearinghouse,
                    status: desired.clearinghouses[i].status,
                    reserve: desired.clearinghouses[i].reserve,
                    offset: desired.clearinghouses[i].offset
                });
        }
    }

    /// @notice Reads the re-enable grace period of a deployment, in seconds.
    function _readYieldRepurchaseFacilityV2GracePeriod(
        string memory deploymentName_
    ) internal view returns (uint32) {
        return
            SafeCast.encodeUInt32(
                _readDeploymentArgUint256OrEnv(
                    deploymentName_,
                    "gracePeriod",
                    string.concat(_YIELD_REPURCHASE_FACILITY_V2_CONFIG_KEY, ".gracePeriod")
                )
            );
    }

    // ===== GOVERNANCE AND REGISTRY ===== //

    function deployTimelock() public returns (address, string memory) {
        address admin = _readDeploymentArgAddress("Timelock", "admin");
        uint256 delay = _readDeploymentArgUint256("Timelock", "delay");

        vm.broadcast();
        return (address(new Timelock(admin, delay)), "olympus.governance");
    }

    function deployGovernorBravoDelegate() public returns (address, string memory) {
        vm.broadcast();
        return (address(new GovernorBravoDelegate()), "olympus.governance");
    }

    function deployGovernorBravoDelegator() public returns (address, string memory) {
        string memory name = "GovernorBravoDelegator";
        address timelock = _getAddressNotZero("olympus.governance.Timelock");
        address gohm = _getAddressNotZero("olympus.legacy.gOHM");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address implementation = _getAddressNotZero("olympus.governance.GovernorBravoDelegate");
        address vetoGuardian = _readDeploymentArgAddress(name, "vetoGuardian");
        uint256 votingPeriod = _readDeploymentArgUint256(name, "votingPeriod");
        uint256 votingDelay = _readDeploymentArgUint256(name, "votingDelay");
        uint256 activationGracePeriod = _readDeploymentArgUint256(name, "activationGracePeriod");
        uint256 proposalThreshold = _readDeploymentArgUint256(name, "proposalThreshold");

        vm.broadcast();
        GovernorBravoDelegator delegator = new GovernorBravoDelegator(
            timelock,
            gohm,
            kernel,
            vetoGuardian,
            implementation,
            votingPeriod,
            votingDelay,
            activationGracePeriod,
            proposalThreshold
        );
        return (address(delegator), "olympus.governance");
    }

    function deployOlympusContractRegistry() public returns (address, string memory) {
        address kernel = _getAddressNotZero("olympus.Kernel");

        vm.broadcast();
        return (address(new OlympusContractRegistry(kernel)), "olympus.modules");
    }

    function deployContractRegistryAdmin() public returns (address, string memory) {
        address kernel = _getAddressNotZero("olympus.Kernel");

        vm.broadcast();
        return (address(new ContractRegistryAdmin(kernel)), "olympus.policies");
    }

    // ===== TREASURY AND CLAIMS ===== //

    function deployOlympusTreasury() public returns (address, string memory) {
        Kernel kernel = Kernel(_getAddressNotZero("olympus.Kernel"));

        vm.broadcast();
        return (address(new OlympusTreasury(kernel)), "olympus.modules");
    }

    function deployTreasuryCustodian() public returns (address, string memory) {
        Kernel kernel = Kernel(_getAddressNotZero("olympus.Kernel"));

        vm.broadcast();
        return (address(new TreasuryCustodian(kernel)), "olympus.policies");
    }

    function deployEmergency() public returns (address, string memory) {
        Kernel kernel = Kernel(_getAddressNotZero("olympus.Kernel"));

        vm.broadcast();
        return (address(new Emergency(kernel)), "olympus.policies");
    }

    function deployYieldRepurchaseFacility() public returns (address, string memory) {
        Kernel kernel = Kernel(_getAddressNotZero("olympus.Kernel"));
        address ohm = _getAddressNotZero("olympus.legacy.OHM");
        address susds = _getAddressNotZero("external.tokens.sUSDS");
        address teller = _getAddressNotZero("external.bond-protocol.BondFixedTermTeller");
        address auctioneer = _getAddressNotZero("external.bond-protocol.BondFixedTermAuctioneer");

        vm.broadcast();
        return (
            address(new YieldRepurchaseFacility(kernel, ohm, susds, teller, auctioneer)),
            "olympus.policies"
        );
    }

    function deployReserveMigrator() public returns (address, string memory) {
        Kernel kernel = Kernel(_getAddressNotZero("olympus.Kernel"));
        address sdai = _getAddressNotZero("external.tokens.sDAI");
        address susds = _getAddressNotZero("external.tokens.sUSDS");
        address daiUsdsMigrator = _getAddressNotZero("external.maker.daiUsdsMigrator");

        vm.broadcast();
        return (
            address(new ReserveMigrator(kernel, sdai, susds, daiUsdsMigrator)),
            "olympus.policies"
        );
    }

    function deploypOLY() public returns (address, string memory) {
        Kernel kernel = Kernel(_getAddressNotZero("olympus.Kernel"));
        address previousPoly = _envAddress("olympus.legacy.OldPOLY");
        address previousGenesis = _envAddress("olympus.legacy.GenesisClaim");
        address ohm = _getAddressNotZero("olympus.legacy.OHM");
        address gohm = _getAddressNotZero("olympus.legacy.gOHM");
        address reserve = _getAddressNotZero("external.tokens.USDS");
        address dao = _readDeploymentArgAddress("pOLY", "dao");
        uint256 maximumAllocated = _readDeploymentArgUint256("pOLY", "maximumAllocated");

        vm.broadcast();
        return (
            address(
                new pOLY(
                    kernel,
                    previousPoly,
                    previousGenesis,
                    ohm,
                    gohm,
                    reserve,
                    dao,
                    maximumAllocated
                )
            ),
            "olympus.policies"
        );
    }

    function deployClaimTransfer() public returns (address, string memory) {
        address poly = _getAddressNotZero("olympus.policies.pOLY");
        address ohm = _getAddressNotZero("olympus.legacy.OHM");
        address reserve = _getAddressNotZero("external.tokens.USDS");
        address gohm = _getAddressNotZero("olympus.legacy.gOHM");

        vm.broadcast();
        return (address(new ClaimTransfer(poly, ohm, reserve, gohm)), "olympus.claim");
    }

    function _getKernel() private view returns (Kernel) {
        return Kernel(_getAddressNotZero("olympus.Kernel"));
    }

    /// @notice Deploys the shared backing oracle without an initial backing value.
    function deployBackingOracle() public returns (address, string memory) {
        console2.log("Checking dependencies");
        Kernel kernel = _getKernel();
        console2.log("BackingOracle parameters:");
        console2.log("  kernel", address(kernel));
        vm.broadcast();
        BackingOracle oracle = new BackingOracle(kernel);
        console2.log("BackingOracle deployed at", address(oracle));
        return (address(oracle), "olympus.policies");
    }

    /// @notice Deploys the immutable backing-update queue.
    function deployBackingOracleConfigTimelock() public returns (address, string memory) {
        console2.log("Checking dependencies");
        Kernel kernel = _getKernel();
        IBackingOracle oracle = IBackingOracle(
            _getAddressNotZero("olympus.policies.BackingOracle")
        );
        console2.log("BackingOracleConfigTimelock parameters:");
        console2.log("  kernel", address(kernel));
        console2.log("  backingOracle", address(oracle));
        vm.broadcast();
        BackingOracleConfigTimelock queue = new BackingOracleConfigTimelock(kernel, oracle);
        console2.log("BackingOracleConfigTimelock deployed at", address(queue));
        return (address(queue), "olympus.policies");
    }
}

/// @title DeployYieldRepurchaseFacilityV2
/// @notice Deploys the YieldRepurchaseFacilityV2 stack through the sequence runner of DeployV3: the
///         facility through the function below, the other contracts through the functions of
///         DeployV3.
/// @dev The facility calls six linked libraries. Before a script runs, forge deploys every
///      linked library that the bytecode of the target contract references and that has no
///      code at its address yet, through the CREATE2 factory, whichever function the run
///      calls. This contract is a separate target, so DeployV3, which does not reference the
///      facility, deploys no library: a single contract of the stack other than the facility is
///      redeployed through DeployV3.
///
///      Run it under the `deploy` profile, as `shell/deployV3.sh` does when its `--script`
///      argument names this contract.
///      The grace period and the step gas limit of the facility default to the
///      `olympus.config.YieldRepurchaseFacilityV2` values of the chain in `env.json`; a sequence
///      argument of the same name overrides them.
// A target of its own next to DeployV3, for the linked libraries of the facility.
// forge-lint: disable-next-line(multi-contract-file)
contract DeployYieldRepurchaseFacilityV2 is DeployV3 {
    // ========== CONSTANTS ========== //

    /// @notice The `env.json` prefix under which the linked library addresses are recorded.
    string internal constant _LIBRARIES_KEY = "olympus.libraries";

    // ========== DEPLOYMENT FUNCTIONS ========== //

    /// @notice Deploys the facility and records the addresses of its linked libraries under
    ///         `olympus.libraries.<library name>`.
    /// @dev The backing oracle and the Clearinghouse interest calculator must be deployed first,
    ///      in this sequence or in `env.json`: the constructor requires the oracle to report the
    ///      same Kernel and 18 decimals, and the calculator to advertise
    ///      `IYieldRepurchaseFacilityV2ClearinghouseCalculator`. The bond teller is resolved from
    ///      the auctioneer by the constructor.
    function deployYieldRepurchaseFacilityV2() public returns (address, string memory) {
        // Dependencies
        console2.log("Checking dependencies");
        address kernel = _getAddressNotZero("olympus.Kernel");
        address ohm = _getAddressNotZero("olympus.legacy.OHM");
        address backingOracle = _getAddressNotZero("olympus.policies.BackingOracle");
        address clearinghouseCalculator = _getAddressNotZero(
            "olympus.periphery.YieldRepurchaseFacilityV2ClearinghouseCalculator"
        );
        address bondAuctioneer = _getAddressNotZero(
            "external.bond-protocol.BondFixedTermAuctioneer"
        );
        uint32 gracePeriod = _readYieldRepurchaseFacilityV2GracePeriod("YieldRepurchaseFacilityV2");
        uint32 stepGasLimit = SafeCast.encodeUInt32(
            _readDeploymentArgUint256OrEnv(
                "YieldRepurchaseFacilityV2",
                "stepGasLimit",
                string.concat(_YIELD_REPURCHASE_FACILITY_V2_CONFIG_KEY, ".stepGasLimit")
            )
        );

        // Log parameters
        console2.log("YieldRepurchaseFacilityV2 parameters:");
        console2.log("  kernel", kernel);
        console2.log("  ohm", ohm);
        console2.log("  backingOracle", backingOracle);
        console2.log("  clearinghouseCalculator", clearinghouseCalculator);
        console2.log("  bondAuctioneer", bondAuctioneer);
        console2.log("  gracePeriod", gracePeriod);
        console2.log("  stepGasLimit", stepGasLimit);

        // Libraries, deployed by forge before the script runs
        console2.log("YieldRepurchaseFacilityV2 linked libraries:");
        _recordLinkedLibrary("YieldRepurchaseFacilityV2AssetRegistryLib");
        _recordLinkedLibrary("YieldRepurchaseFacilityV2BondMarketLib");
        _recordLinkedLibrary("YieldRepurchaseFacilityV2BuybackPoolLib");
        _recordLinkedLibrary("YieldRepurchaseFacilityV2ClearinghouseLib");
        _recordLinkedLibrary("YieldRepurchaseFacilityV2DependenciesLib");
        _recordLinkedLibrary("YieldRepurchaseFacilityV2YieldLib");

        // Deploy
        vm.broadcast();
        YieldRepurchaseFacilityV2 facility = new YieldRepurchaseFacilityV2(
            Kernel(kernel),
            ohm,
            backingOracle,
            clearinghouseCalculator,
            bondAuctioneer,
            gracePeriod,
            stepGasLimit
        );

        return (address(facility), "olympus.policies");
    }

    // ========== HELPERS ========== //

    /// @notice Records the address of a linked library of the facility for `env.json` and the
    ///         deployment file of the run.
    /// @dev The address is derived the way forge places the library: the default CREATE2
    ///      deployer, the zero salt (the `create2_library_salt` default; `foundry.toml` sets
    ///      neither) and the creation code of the library artifact, which is the deployed
    ///      creation code because the library links no other library. The function reverts
    ///      when the derived address holds no code, so that a library placed elsewhere is not
    ///      recorded.
    /// @param name_ The contract name of the library, which is also its file name.
    function _recordLinkedLibrary(string memory name_) internal {
        address library_ = vm.computeCreate2Address(
            bytes32(0),
            keccak256(vm.getCode(string.concat(name_, ".sol:", name_)))
        );
        require(
            library_.code.length > 0,
            string.concat("Linked library not deployed at its CREATE2 address: ", name_)
        );

        string memory key = string.concat(_LIBRARIES_KEY, ".", name_);
        console2.log("  %s: %s", key, library_);

        deployedToKeys.push(key);
        deployedTo[key] = library_;
    }
}
/// forge-lint: disable-end(mixed-case-function,mixed-case-variable)
