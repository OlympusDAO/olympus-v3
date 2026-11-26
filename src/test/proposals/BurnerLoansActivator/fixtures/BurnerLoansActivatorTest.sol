// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

// Interfaces
import {IERC20 as OZIERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {IOperator} from "src/policies/interfaces/IOperator.sol";
import {IReserveMigrator} from "src/policies/interfaces/IReserveMigrator.sol";
import {IYieldRepo} from "src/policies/interfaces/IYieldRepo.sol";
import {IBurnerLoansActivator} from "src/proposals/helpers/interfaces/IBurnerLoansActivator.sol";

// Libraries
import {BL_COLLATERAL_POLICY_ROLE, BL_DEBT_POLICY_ROLE, BL_LIQUIDATION_POLICY_ROLE, BL_YIELD_CLAIMER_ROLE} from "src/policies/burnerloans/libraries/LoanActionRoles.sol";
import {ADMIN_ROLE, BURNER_LOANS_LIQUIDATOR_ROLE, DEPOSIT_OPERATOR_ROLE, HEART_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {BurnerLoansDeployHarness} from "./BurnerLoansDeployHarness.sol";
import {Test} from "@forge-std-1.16.2/Test.sol";
import {Actions, Kernel} from "src/Kernel.sol";
import {OlympusMinter} from "src/modules/MINTR/OlympusMinter.sol";
import {OlympusRoles} from "src/modules/ROLES/OlympusRoles.sol";
import {OlympusTreasury} from "src/modules/TRSRY/OlympusTreasury.sol";
import {ReceiptTokenManager} from "src/policies/deposits/ReceiptTokenManager.sol";
import {PriceConfigv2} from "src/policies/price/PriceConfig.v2.sol";
import {RolesAdmin} from "src/policies/RolesAdmin.sol";
import {BurnerLoansActivator} from "src/proposals/helpers/BurnerLoansActivator.sol";
import {MockPeriodicTask} from "src/test/bases/PeriodicTaskManager/MockPeriodicTask.sol";
import {MockPeriodicTaskManager} from "src/test/bases/PeriodicTaskManager/MockPeriodicTaskManager.sol";
import {MockERC20} from "src/test/mocks/MockERC20.sol";
import {MockERC4626} from "src/test/mocks/MockERC4626.sol";
import {BackingOracle} from "src/policies/BackingOracle.sol";
import {BackingOracleConfigTimelock} from "src/policies/BackingOracleConfigTimelock.sol";
import {MockPrice} from "src/test/mocks/MockPrice.v2.sol";

/// @dev Real Burner Loans policies and custody, with a local price module and periodic-task manager.
abstract contract BurnerLoansActivatorTest is Test {
    address internal _launchExecutor = makeAddr("launch executor");
    address internal _launchRolesAdministrator = makeAddr("launch roles administrator");
    address internal _launchAdmin = makeAddr("launch admin");
    Kernel internal _kernel;
    OlympusRoles internal _roles;
    RolesAdmin internal _rolesAdmin;
    MockERC20 internal _ohm;
    MockERC20 internal _usds;
    MockERC20 internal _usde;
    MockERC4626 internal _susds;
    MockERC4626 internal _susde;
    BackingOracle internal _oracle;
    BackingOracleConfigTimelock internal _oracleQueue;
    MockPrice internal _price;
    MockPeriodicTaskManager internal _heart;
    MockPeriodicTask internal _existingTask;
    address[6] internal _reviewedHeartTasks;
    BurnerLoansDeployHarness internal _deployer;
    BurnerLoansActivator internal _activator;
    IBurnerLoansActivator.Deployment internal _graph;
    address internal _timelock = address(0x0C6);

    // Fixture setup deploys and activates the finite saved launch graph through trusted helpers.
    // forge-lint: disable-next-item(calls-loop)
    function setUp() public virtual {
        vm.prank(_launchExecutor);
        _kernel = new Kernel();
        _roles = new OlympusRoles(_kernel);
        _ohm = new MockERC20("OHM", "OHM", 9);
        _usds = new MockERC20("USDS", "USDS", 18);
        _usde = new MockERC20("USDe", "USDe", 18);
        _susds = new MockERC4626(OZIERC20(address(_usds)), "sUSDS", "sUSDS");
        _susde = new MockERC4626(OZIERC20(address(_usde)), "sUSDe", "sUSDe");
        _oracle = new BackingOracle(_kernel);
        _oracleQueue = new BackingOracleConfigTimelock(_kernel, _oracle);
        _price = new MockPrice(_kernel, 18, 8 hours);
        _heart = new MockPeriodicTaskManager(_kernel);
        _reviewedHeartTasks = [
            0xEBDe552D851DD6Dfd3D360C596D3F4aF6e5F9678,
            0x986b99579BEc7B990331474b66CcDB94Fa2419F5,
            0xcA6cd4F0a0033f8C20cF68d6dF277E7001a386f9,
            0x6417F206a0a6628Da136C0Faa39026d0134D2b52,
            0x271e35a8555a62F6bA76508E85dfD76D580B0692,
            0xA61b846D5D8b757e3d541E0e4F80390E28f0B6Ff
        ];
        bytes memory taskCode = address(new MockPeriodicTask()).code;
        for (uint256 i; i < 6; ++i) vm.etch(_reviewedHeartTasks[i], taskCode);
        _existingTask = MockPeriodicTask(_reviewedHeartTasks[0]);
        address deployerAddress = makeAddr("localDeployV3Harness");
        vm.etch(
            deployerAddress,
            vm.getDeployedCode("BurnerLoansDeployHarness.sol:BurnerLoansDeployHarness")
        );
        vm.allowCheatcodes(deployerAddress);
        _deployer = BurnerLoansDeployHarness(deployerAddress);
        // Load the checked-in deployment sequence used by this fixture.
        // forge-lint: disable-next-line(unsafe-cheatcode)
        string memory sequence = vm.readFile(
            "src/scripts/deploy/savedDeployments/burner_loans.json"
        );
        _deployer.loadSequence(sequence);
        _deployer.setDependency("olympus.Kernel", address(_kernel));
        _deployer.setDependency("olympus.legacy.OHM", address(_ohm));
        _deployer.setDependency("olympus.policies.BackingOracle", address(_oracle));
        _deployer.setDependency(
            "olympus.periphery.ReceiptTokenManager",
            address(new ReceiptTokenManager())
        );
        _deploySharedSequences();
        _deployer.loadSequence(sequence);
        string[] memory names = abi.decode(vm.parseJson(sequence, ".sequence[*].name"), (string[]));
        for (uint256 i; i < names.length; ++i) {
            if (keccak256(bytes(names[i])) == keccak256("BurnerLoansActivator")) continue;
            // Deployment results are recorded in the fixture registry and resolved below.
            // forge-lint: disable-next-line(unused-return)
            _deployer.deployNamed(names[i]);
        }
        _graph.kernel = address(_kernel);
        _graph.ohm = address(_ohm);
        _graph.floan = _deployer.resolve("olympus.modules.OlympusFixedTermLoan");
        _graph.depositManager = _policy("DepositManager");
        _graph.depositManagerTimelock = _policy("DepositManagerConfigTimelock");
        _graph.core = _policy("BurnerLoansCore");
        _graph.auth = _deployer.resolve("olympus.periphery.BurnerLoansAuth");
        _graph.config = _policy("BurnerLoansConfig");
        _graph.inventory = _policy("BurnerLoansInventory");
        _graph.payout = _policy("BurnerLoansPayout");
        _graph.risk = _policy("BurnerLoansRisk");
        _graph.collateral = _policy("BurnerLoansCollateral");
        _graph.debt = _policy("BurnerLoansDebt");
        _graph.liquidate = _policy("BurnerLoansLiquidate");
        _graph.lens = _deployer.resolve("olympus.periphery.BurnerLoansLens");
        _graph.liquidatorTask = _policy("BurnerLoansLiquidatorTask");
        _graph.yieldClaimerTask = _policy("BurnerLoansYieldClaimerTask");
        _graph.configTimelock = _policy("BurnerLoansConfigTimelock");
        _graph.riskTimelock = _policy("BurnerLoansRiskConfigTimelock");
        _graph.payoutTimelock = _policy("BurnerLoansPayoutConfigTimelock");
        _graph.inventoryTimelock = _policy("BurnerLoansInventoryConfigTimelock");
        _graph.priceConfig = address(new PriceConfigv2(_kernel));
        _graph.priceCache = _policy("PriceCache");
        _graph.revenueDistributor = _policy("RevenueDistributor");
        _graph.revenueDistributorTimelock = _policy("RevenueDistributorConfigTimelock");
        _graph.revenueDistributorTask = _policy("RevenueDistributorTask");
        _graph.heart = address(_heart);
        _graph.usds = address(_usds);
        _graph.usde = address(_usde);
        _graph.susds = address(_susds);
        _graph.susde = address(_susde);
        _graph.backingOracle = address(_oracle);
        _graph.backingOracleTimelock = address(_oracleQueue);
        _activator = new BurnerLoansActivator(_timelock, _graph);
        vm.prank(_launchRolesAdministrator);
        _rolesAdmin = new RolesAdmin(_kernel);
        _executeLaunchKernelAction(Actions.InstallModule, address(_roles));
        _executeLaunchKernelAction(
            Actions.InstallModule,
            address(new OlympusMinter(_kernel, address(_ohm)))
        );
        _executeLaunchKernelAction(Actions.InstallModule, address(new OlympusTreasury(_kernel)));
        _executeLaunchKernelAction(Actions.InstallModule, address(_price));
        _executeLaunchKernelAction(Actions.InstallModule, _graph.floan);
        _executeLaunchKernelAction(Actions.ActivatePolicy, address(_rolesAdmin));
        _executeLaunchKernelAction(Actions.ActivatePolicy, _graph.priceConfig);
        _executeLaunchKernelAction(Actions.ActivatePolicy, address(_oracle));
        _executeLaunchKernelAction(Actions.ActivatePolicy, address(_oracleQueue));
        address[] memory targets = _deployer.policies();
        for (uint256 i; i < targets.length; ++i)
            _executeLaunchKernelAction(Actions.ActivatePolicy, targets[i]);
        _executeLaunchKernelAction(Actions.ActivatePolicy, address(_heart));
        vm.startPrank(_launchRolesAdministrator);
        _rolesAdmin.grantRole(ADMIN_ROLE, _launchAdmin);
        _rolesAdmin.grantRole(ADMIN_ROLE, _timelock);
        _rolesAdmin.grantRole(ADMIN_ROLE, address(_activator));
        _rolesAdmin.grantRole(DEPOSIT_OPERATOR_ROLE, _graph.core);
        _rolesAdmin.grantRole(BL_COLLATERAL_POLICY_ROLE, _graph.collateral);
        _rolesAdmin.grantRole(BL_DEBT_POLICY_ROLE, _graph.debt);
        _rolesAdmin.grantRole(BL_LIQUIDATION_POLICY_ROLE, _graph.liquidate);
        _rolesAdmin.grantRole(BL_YIELD_CLAIMER_ROLE, _graph.yieldClaimerTask);
        _rolesAdmin.grantRole(BURNER_LOANS_LIQUIDATOR_ROLE, _graph.liquidatorTask);
        _rolesAdmin.grantRole(HEART_ROLE, address(_heart));
        vm.stopPrank();
        vm.startPrank(_launchAdmin);
        _heart.enable("");
        // Use the six reviewed mainnet identities and their exact stored selectors.
        for (uint256 i; i < 6; ++i)
            _heart.addPeriodicTaskAtIndex(_reviewedHeartTasks[i], _reviewedSelector(i), i);
        vm.stopPrank();
        _price.setPrice(address(_ohm), 20e18);
        _price.setPrice(address(_usds), 1e18);
        _price.setPrice(address(_usde), 1e18);
    }

    // Shared prerequisites use their own production deployment sequences.
    // forge-lint: disable-next-item(calls-loop)
    function _deploySharedSequences() private {
        string[3] memory files = [
            "deposit_manager_v1_1.json",
            "price_cache.json",
            "revenue_distributor.json"
        ];
        for (uint256 i; i < files.length; ++i) {
            // Load the checked-in deployment sequence used by this fixture.
            // forge-lint: disable-next-line(unsafe-cheatcode)
            string memory sequence = vm.readFile(
                string.concat("src/scripts/deploy/savedDeployments/", files[i])
            );
            _deployer.loadSequence(sequence);
            uint256 count = i == 0 ? 2 : i == 1 ? 1 : 3;
            for (uint256 j; j < count; ++j) {
                string memory name = vm.parseJsonString(
                    sequence,
                    string.concat(".sequence[", vm.toString(j), "].name")
                );
                // The dispatcher retains each result for subsequent dependency resolution.
                // forge-lint: disable-next-line(unused-return)
                (address deployed, ) = _deployer.deployNamed(name);
                assertLe(deployed.code.length, 24_576, "Shared sequence entry fits EIP-170");
            }
        }
    }

    // Registry lookups are used by finite deployment/activation fixture loops.
    // forge-lint: disable-next-item(calls-loop)
    function _policy(string memory name_) internal view returns (address) {
        return _deployer.resolve(string.concat("olympus.policies.", name_));
    }

    function _reviewedSelector(uint256 index_) internal pure returns (bytes4) {
        if (index_ == 1) return IReserveMigrator.migrate.selector;
        if (index_ == 3) return IOperator.operate.selector;
        if (index_ == 4) return IYieldRepo.endEpoch.selector;
        return bytes4(0);
    }

    function _activate() internal {
        vm.prank(_timelock);
        _activator.activate();
    }

    function _executeLaunchKernelAction(Actions action_, address target_) internal {
        vm.prank(_launchExecutor);
        _kernel.executeAction(action_, target_);
    }
}
