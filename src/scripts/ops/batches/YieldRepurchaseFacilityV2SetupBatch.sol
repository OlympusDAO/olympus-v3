// SPDX-License-Identifier: Unlicense
// solhint-disable custom-errors
pragma solidity ^0.8.24;

// Script code, run off-chain by forge: calls in loops are simulated rather than paid for
// on-chain, and a failed `require` is meant to abort the whole run with its message.
// forge-lint: disable-start(calls-loop,custom-errors)

import {console2} from "@forge-std-1.16.2/console2.sol";

// Interfaces
import {IEnablerV2} from "src/bases/interfaces/IEnablerV2.sol";
import {IGracePeriod} from "src/bases/interfaces/IGracePeriod.sol";
import {IPeriodicTaskManager} from "src/bases/interfaces/IPeriodicTaskManager.sol";
import {IBondAuctioneer} from "src/interfaces/IBondAuctioneer.sol";
import {IBondAuctioneerOwner} from "src/interfaces/IBondAuctioneerOwner.sol";
import {IERC20} from "src/interfaces/IERC20.sol";
import {IERC4626} from "src/interfaces/IERC4626.sol";
import {IPeriodicTask} from "src/interfaces/IPeriodicTask.sol";
import {IVersioned} from "src/interfaces/IVersioned.sol";
import {IPRICEv2} from "src/modules/PRICE/IPRICE.v2.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {IBackingOracle} from "src/policies/interfaces/backing-oracle/IBackingOracle.sol";
import {IYieldRepoV1_2} from "src/policies/interfaces/IYieldRepoV1_2.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";
import {IYieldRepurchaseFacilityV2Config} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Config.sol";
import {IYieldRepurchaseFacilityV2Lens} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Lens.sol";
import {IYieldRepurchaseFacilityV2Task} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Task.sol";
import {IYieldRepurchaseFacilityV2View} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2View.sol";
import {IConfigOperator} from "src/policies/interfaces/utils/IConfigOperator.sol";
import {IYieldRepurchaseFacilityV2Activator} from "src/proposals/helpers/interfaces/IYieldRepurchaseFacilityV2Activator.sol";

// Libraries
import {ERC165Checker} from "@openzeppelin-5.7.0/utils/introspection/ERC165Checker.sol";
import {IERC165} from "@openzeppelin-5.7.0/utils/introspection/IERC165.sol";
import {YieldRepurchaseFacilityV2ClearinghouseReadLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ClearinghouseReadLib.sol";
import {YieldRepurchaseFacilityV2Constants} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2Constants.sol";
import {BackingOracleConfigLib} from "src/scripts/ops/lib/BackingOracleConfigLib.sol";
import {ChainUtils} from "src/scripts/ops/lib/ChainUtils.sol";
import {YieldRepurchaseFacilityV2ConfigLib} from "src/scripts/ops/lib/YieldRepurchaseFacilityV2ConfigLib.sol";

// Contracts
import {Kernel, Actions, toKeycode} from "src/Kernel.sol";
import {CHREGv1} from "src/modules/CHREG/CHREG.v1.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";
import {RolesAdmin} from "src/policies/RolesAdmin.sol";
import {ADMIN_ROLE, BACKING_ADMIN_ROLE, EMERGENCY_ROLE, HEART_ROLE, YRF_ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";
import {YieldRepurchaseFacilityV2BatchScript} from "src/scripts/ops/lib/YieldRepurchaseFacilityV2BatchScript.sol";

/// @title YieldRepurchaseFacilityV2SetupBatch
/// @notice The batches around the launch of the YieldRepurchaseFacilityV2 stack: the facility,
///         its Heart task, its configuration policy, its config timelock, and the BackingOracle
///         with its config timelock. The launch itself (bindings, roles, the first `enable` of the five
///         policies that have an enabled state, the assets, the Clearinghouses and the place of
///         the task in the Heart) is an OCG proposal;
///         these batches prepare it and clean up after it. Every action is conditional on the
///         live state, so a second run on a converged state proposes nothing.
///
///         The six policies are activated in the Kernel by `KernelBatch.sendActions`,
///         after the readiness report of this batch shows its Deployment section green.
///
///         Entry points:
///         - `setCallbackAuthStatus` (the Safe that owns the bond auctioneer, before the
///           proposal): authorize the facility as a market callback, without which its
///           `enable` reverts.
///         - `checkReadiness` (read-only, any sender): the launch readiness report. A green
///           verdict means that everything that has to be done before the proposal is
///           submitted is done, that `env.json` agrees with the chain, and that the deployed
///           activator of the launch is bound to the stack, carries the values of `env.json`
///           and finds its preconditions met.
///         - `deactivateV1` (DAO MS as the Kernel executor, after the proposal): deactivate
///           the YieldRepurchaseFacility v1.2 in the Kernel.
///
///         The steady state afterwards is served by `YieldRepurchaseFacilityV2ConfigTimelockBatch`
///         (configuration through the timelock), `YieldRepurchaseFacilityV2Batch` (lifecycle
///         and emergency levers) and the `BackingOracle` batches.
contract YieldRepurchaseFacilityV2SetupBatch is YieldRepurchaseFacilityV2BatchScript {
    // =========== CONSTANTS =========== //

    string internal constant LENS_KEY = "olympus.periphery.YieldRepurchaseFacilityV2Lens";
    string internal constant V1_KEY = "olympus.policies.YieldRepurchaseFacility";
    string internal constant ROLES_ADMIN_KEY = "olympus.policies.RolesAdmin";
    string internal constant OHM_KEY = "olympus.legacy.OHM";
    string internal constant USDS_KEY = "external.tokens.USDS";
    string internal constant SUSDS_KEY = "external.tokens.sUSDS";
    string internal constant AUCTIONEER_KEY = "external.bond-protocol.BondFixedTermAuctioneer";
    string internal constant TELLER_KEY = "external.bond-protocol.BondFixedTermTeller";
    string internal constant DAO_MS_KEY = "olympus.multisig.dao";
    string internal constant EMERGENCY_MS_KEY = "olympus.multisig.emergency";
    string internal constant OCG_TIMELOCK_KEY = "olympus.governance.Timelock";
    string internal constant ACTIVATOR_KEY = "olympus.proposals.YieldRepurchaseFacilityV2Activator";
    string internal constant USDE_KEY = "external.tokens.USDe";
    string internal constant SUSDE_KEY = "external.tokens.sUSDe";

    /// @notice The role `shutdown` of the YieldRepurchaseFacility v1.2 is gated to, which the
    ///         launch proposal grants to the activator for its call.
    bytes32 internal constant LOOP_DADDY_ROLE = "loop_daddy";

    /// @notice The number of assets the activator registers: the sUSDS and sUSDe vaults.
    uint256 internal constant LAUNCH_ASSET_COUNT = 2;

    /// @notice The decimals of the PRICE module prices and of the backing value.
    uint8 internal constant PRICE_DECIMALS = 18;

    /// @notice The selector of `Error(string)`, the revert data of a failed `require`.
    bytes4 internal constant ERROR_STRING_SELECTOR = 0x08c379a0;

    // =========== STATE =========== //

    /// @notice The failure count of the running readiness check.
    uint256 internal _failures;

    // =========== ENTRY POINTS =========== //

    /// @notice Authorizes the facility as a market callback on the bond auctioneer (the Safe
    ///         that owns the auctioneer, before the launch proposal).
    /// @dev The batch owner is the live `owner()` of the auctioneer, not the DAO MS: the
    ///      transaction is proposed to that Safe, and the signer has to be one of its owners.
    ///      Skipped when the facility is already authorized. Without the authorization the
    ///      `enable` of the facility reverts, and the auctioneer rejects its markets.
    ///
    ///      The heart beat validation is skipped while the facility is disabled: it creates
    ///      no market then. For an enabled facility the authorization decides whether its
    ///      daily cycles open markets, and the heart beat is validated.
    ///
    ///      Reverts if:
    ///      - The args file is not empty.
    ///      - `useDaoMS_` is false: the batch is a proposal to a Safe.
    ///      - The facility uses another auctioneer than `env.json` records.
    ///      - The owner of the auctioneer is not a contract.
    /// @param useDaoMS_ Must be true; the owner is the Safe that owns the auctioneer.
    /// @param argsFile_ Path to the arguments file (unused, must be empty).
    /// @param ledgerDerivationPath_ Derivation path for Ledger signing (if applicable).
    function setCallbackAuthStatus(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external {
        _validateArgsFileEmpty(argsFile_);
        require(
            useDaoMS_,
            _fail(
                "the batch is a proposal to the Safe that owns the bond auctioneer: run it with --multisig true"
            )
        );

        // The steps of the setUp modifier, with the owner of the auctioneer as the batch owner
        console2.log("Setting up batch script");
        _loadEnv(ChainUtils._getChainName(block.chainid));

        address auctioneer = _envAddressNotZero(AUCTIONEER_KEY);
        address facility = _envAddressNotZero(FACILITY_KEY);
        address usedAuctioneer = IYieldRepurchaseFacilityV2View(facility).bondAuctioneer();
        require(
            usedAuctioneer == auctioneer,
            _fail(
                string.concat(
                    "the facility creates its markets on the auctioneer ",
                    vm.toString(usedAuctioneer),
                    ", not on ",
                    AUCTIONEER_KEY,
                    " of env.json"
                )
            )
        );

        address auctioneerOwner = IBondAuctioneerOwner(auctioneer).owner();
        require(
            auctioneerOwner.code.length > 0,
            _fail(
                string.concat(
                    "the owner of the bond auctioneer, ",
                    vm.toString(auctioneerOwner),
                    ", is not a contract, so there is no Safe to propose the transaction to; the owner has to call setCallbackAuthStatus(facility, true) directly"
                )
            )
        );
        _setUpBatchScript(auctioneerOwner, ledgerDerivationPath_);

        console2.log("\n=== Authorize the facility as a market callback ===");
        console2.log("Bond auctioneer:", auctioneer);
        console2.log("Auctioneer owner (the batch owner):", auctioneerOwner);
        console2.log("YieldRepurchaseFacilityV2:", facility);

        // A disabled facility creates no market, so the authorization changes no heart beat
        _skipHeartbeatValidation = !IEnabler(facility).isEnabled();

        if (IBondAuctioneer(auctioneer).callbackAuthorized(facility)) {
            console2.log("The facility is already authorized as a market callback. Skipping.");
        } else {
            addToBatch(
                auctioneer,
                abi.encodeWithSelector(
                    IBondAuctioneer.setCallbackAuthStatus.selector,
                    facility,
                    true
                )
            );
            console2.log("Added: BondFixedTermAuctioneer.setCallbackAuthStatus(facility, true)");
        }

        _setPostBatchValidateSelector(this._validateCallbackAuthStatus.selector);

        proposeBatch();
    }

    /// @notice The launch readiness report (read-only, any sender): what has to hold before
    ///         the launch proposal is submitted.
    /// @dev Prints one `[ OK ]` or `[FAIL]` line per check, `[INFO]` lines for the state that
    ///      the proposal itself establishes, `[WARN]` lines for a difference between the
    ///      Clearinghouse list of a recorded activator and the CHREG registry that `activate`
    ///      accepts and the build of the proposal refuses, `[TODO]` lines for the `env.json`
    ///      values that have to be verified again before the proposal contracts are deployed,
    ///      and a final `READINESS RESULT <chain>: GREEN|RED` line, which counts the `[FAIL]`
    ///      lines alone. It does not revert on a red result: a
    ///      reverted script would swallow its own log, so a wrapper derives the exit code
    ///      from the verdict line. Each section runs in its own call: a section that reverts
    ///      (a malformed `env.json`, an address that is not the expected contract) is one
    ///      failed line, and the report continues. Performs no state change on the chain.
    function checkReadiness() external {
        _loadEnv(ChainUtils._getChainName(block.chainid));
        _failures = 0;

        console2.log("\n=== YieldRepurchaseFacilityV2 launch readiness:", chain, "===");
        _section(this._readinessEnv.selector, "The desired state of env.json");
        _section(this._readinessDeployment.selector, "Deployment");
        _section(this._readinessKernel.selector, "Kernel and roles");
        _section(this._readinessPristine.selector, "Pre-launch state of the stack");
        _section(this._readinessBond.selector, "Bond Protocol");
        _section(this._readinessHeart.selector, "Heart and YieldRepurchaseFacility v1.2");
        _section(this._readinessPrice.selector, "PRICE");
        _section(this._readinessAssets.selector, "Assets");
        _section(this._readinessClearinghouses.selector, "Clearinghouses");
        _section(this._readinessActivator.selector, "Activator");
        _section(this._readinessReverify.selector, "Values to verify again");

        console2.log(
            string.concat("\nREADINESS RESULT ", chain, ": ", _failures == 0 ? "GREEN" : "RED")
        );
    }

    /// @notice Deactivates the YieldRepurchaseFacility v1.2 in the Kernel (DAO MS as the
    ///         Kernel executor, after the launch proposal).
    /// @dev Skipped when v1.2 is already inactive. The deactivation is planned under
    ///      preconditions that are checked while the batch is built and not when the Safe
    ///      executes it: the encoded action is `Kernel.executeAction(DeactivatePolicy, v1.2)`
    ///      alone, and the Kernel checks none of them. Nothing holds them between the build
    ///      and the execution: build and simulate the batch immediately before signing, and
    ///      cancel a pending Safe transaction of it after any administration of v1.2, of the
    ///      v2 facility or of the Heart tasks, then build it again.
    ///
    ///      A USDS, sUSDS or OHM balance of v1.2 does not stop the batch: the run logs a
    ///      warning with the amount, and the deactivation leaves the balance on v1.2.
    ///
    ///      The heart beat is validated after the batch.
    ///
    ///      Reverts if:
    ///      - The args file is not empty.
    ///      - The batch owner is not the Kernel executor.
    ///      - v1.2 is active in the Kernel and is not shut down or is a periodic task of the
    ///        Heart.
    ///      - v1.2 is active in the Kernel and the v2 facility is not active in the Kernel or not
    ///        enabled, does not name the task of `env.json`, or that task is not active in the
    ///        Kernel or not a periodic task of the Heart.
    /// @param useDaoMS_ Whether to use the DAO MS as the owner.
    /// @param argsFile_ Path to the arguments file (unused, must be empty).
    /// @param ledgerDerivationPath_ Derivation path for Ledger signing (if applicable).
    function deactivateV1(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _validateArgsFileEmpty(argsFile_);

        Stack memory stack = _stack();
        address v1 = _envAddressNotZero(V1_KEY);

        console2.log("\n=== Deactivate the YieldRepurchaseFacility v1.2 in the Kernel ===");
        console2.log("Kernel:", stack.kernel);
        console2.log("YieldRepurchaseFacility v1.2:", v1);
        console2.log("YieldRepurchaseFacilityV2:", stack.facility);
        console2.log("YieldRepurchaseFacilityV2Task:", stack.task);

        if (!_isActive(stack.kernel, v1)) {
            console2.log("v1.2 is already inactive in the Kernel. Skipping.");
        } else {
            _requireKernelExecutor(stack.kernel);
            _requireV1Retired(stack, v1);
            addToBatch(
                stack.kernel,
                abi.encodeWithSelector(Kernel.executeAction.selector, Actions.DeactivatePolicy, v1)
            );
            console2.log("Added: Kernel.executeAction(DeactivatePolicy, YieldRepurchaseFacility)");
        }

        _setPostBatchValidateSelector(this._validateDeactivateV1.selector);

        proposeBatch();
    }

    // =========== VALIDATION =========== //

    /// @notice Validates the state after `setCallbackAuthStatus`.
    function _validateCallbackAuthStatus() external view {
        address auctioneer = _envAddressNotZero(AUCTIONEER_KEY);
        address facility = _envAddressNotZero(FACILITY_KEY);

        console2.log("\nValidating setCallbackAuthStatus post-batch state");
        require(
            IBondAuctioneer(auctioneer).callbackAuthorized(facility),
            "The facility is not authorized as a market callback"
        );
        console2.log("  The facility is authorized as a market callback");
        console2.log("setCallbackAuthStatus post-batch validation passed");
    }

    /// @notice Validates the state after `deactivateV1`: v1.2 is inactive, the v2 facility is
    ///         active and enabled, and the Heart calls it through its task.
    function _validateDeactivateV1() external view {
        Stack memory stack = _stack();
        address v1 = _envAddressNotZero(V1_KEY);

        console2.log("\nValidating deactivateV1 post-batch state");
        require(!_isActive(stack.kernel, v1), "v1.2 is still active in the Kernel");
        console2.log("  v1.2 is inactive in the Kernel");
        _requireActiveAfter(stack.kernel, stack.facility, FACILITY_NAME);
        require(IEnabler(stack.facility).isEnabled(), "The v2 facility is not enabled");
        string memory fault = _taskFault(stack);
        require(
            bytes(fault).length == 0,
            string.concat("The Heart does not call the v2 facility: ", fault)
        );
        console2.log(
            "  The v2 facility is active and enabled, and its task is active and a periodic task of the Heart"
        );
        console2.log("deactivateV1 post-batch validation passed");
    }

    // =========== READINESS SECTIONS =========== //

    /// @notice Readiness: `env.json` declares a readable desired state.
    function _readinessEnv() external {
        YieldRepurchaseFacilityV2ConfigLib.desiredConfig(env, chain);
        _check(true, "env.json declares the desired state of the stack");
        BackingOracleConfigLib.desiredBacking(env, chain);
        _check(true, "env.json declares the backing of the oracle");
    }

    /// @notice Readiness: the stack is deployed, bound together and matches `env.json`.
    function _readinessDeployment() external {
        address lens = _envAddress(LENS_KEY);
        address calculator = _envAddress(CLEARINGHOUSE_CALCULATOR_KEY);
        bool recorded = _envAddress(ORACLE_KEY) != address(0) &&
            _envAddress(ORACLE_TIMELOCK_KEY) != address(0) &&
            _envAddress(CONFIG_KEY) != address(0) &&
            _envAddress(TIMELOCK_KEY) != address(0) &&
            _envAddress(FACILITY_KEY) != address(0) &&
            _envAddress(TASK_KEY) != address(0) &&
            lens != address(0) &&
            calculator != address(0);
        _check(
            recorded,
            "the six policies, the lens and the Clearinghouse interest calculator are recorded in env.json"
        );
        if (!recorded) return;

        Stack memory stack = _stack();
        _check(
            true,
            "the six policies report the Kernel of env.json, the timelocks are bound to their destinations, the facility reads the oracle and the task calls the facility"
        );
        _check(
            IYieldRepurchaseFacilityV2Lens(lens).facility() == stack.facility,
            "the lens reads the facility"
        );

        IYieldRepurchaseFacilityV2View facility = IYieldRepurchaseFacilityV2View(stack.facility);
        _check(
            facility.bondAuctioneer() == _envAddress(AUCTIONEER_KEY) &&
                facility.bondTeller() == _envAddress(TELLER_KEY),
            "the facility uses the bond auctioneer and the teller of env.json"
        );
        _check(facility.context().ohm == _envAddress(OHM_KEY), "the facility is bound to OHM");
        _check(
            facility.clearinghouseCalculator() == calculator,
            "the facility uses the Clearinghouse interest calculator of env.json"
        );

        YieldRepurchaseFacilityV2ConfigLib.DesiredParameters
            memory desired = YieldRepurchaseFacilityV2ConfigLib.desiredParameters(env, chain);
        _check(
            IGracePeriod(stack.facility).gracePeriod() == desired.gracePeriod &&
                IGracePeriod(stack.config).gracePeriod() == desired.gracePeriod &&
                IGracePeriod(stack.timelock).gracePeriod() == desired.gracePeriod,
            string.concat(
                "the grace period of the facility, the configuration policy and the config timelock is ",
                vm.toString(uint256(desired.gracePeriod)),
                " seconds, as in env.json"
            )
        );
        _check(
            facility.stepGasLimit() == desired.stepGasLimit,
            string.concat(
                "the step gas limit of the facility is ",
                vm.toString(uint256(desired.stepGasLimit)),
                ", as in env.json"
            )
        );
        _checkTaskSettings(IYieldRepurchaseFacilityV2Task(stack.task), desired);
    }

    /// @notice Checks that the gas reserve and the skip delay of the Heart task are those of
    ///         `env.json`.
    /// @dev The activator does not compare them, and a holder of `yrf_admin` or `admin` can
    ///      change them once the task is active in the Kernel, also before the launch.
    function _checkTaskSettings(
        IYieldRepurchaseFacilityV2Task task_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredParameters memory desired_
    ) internal {
        uint256 gasReserve = task_.gasReserve();
        uint256 skipDelay = task_.skipDelay();
        _check(
            gasReserve == desired_.taskGasReserve,
            string.concat(
                "the gas reserve of the Heart task is ",
                vm.toString(gasReserve),
                "; env.json declares ",
                vm.toString(uint256(desired_.taskGasReserve))
            )
        );
        _check(
            skipDelay == desired_.taskSkipDelay,
            string.concat(
                "the skip delay of the Heart task is ",
                vm.toString(skipDelay),
                " seconds; env.json declares ",
                vm.toString(uint256(desired_.taskSkipDelay))
            )
        );
    }

    /// @notice Readiness: the Kernel executor, the RolesAdmin admin, the activation of the
    ///         six policies and the roles the launch and the levers rely on.
    function _readinessKernel() external {
        address kernel = _envAddressNotZero(KERNEL_KEY);
        address daoMS = _envAddressNotZero(DAO_MS_KEY);
        address emergencyMS = _envAddressNotZero(EMERGENCY_MS_KEY);
        address ocgTimelock = _envAddressNotZero(OCG_TIMELOCK_KEY);
        address heart = _envAddressNotZero(HEART_KEY);

        _check(Kernel(kernel).executor() == daoMS, "the DAO MS is the Kernel executor");
        _check(
            RolesAdmin(_envAddressNotZero(ROLES_ADMIN_KEY)).admin() == ocgTimelock,
            "the OCG timelock is the RolesAdmin admin, which grants yrf_admin and backing_admin"
        );

        _checkActive(kernel, ORACLE_KEY, ORACLE_NAME);
        _checkActive(kernel, ORACLE_TIMELOCK_KEY, ORACLE_TIMELOCK_NAME);
        _checkActive(kernel, CONFIG_KEY, CONFIG_NAME);
        _checkActive(kernel, TIMELOCK_KEY, TIMELOCK_NAME);
        _checkActive(kernel, FACILITY_KEY, FACILITY_NAME);
        _checkActive(kernel, TASK_KEY, TASK_NAME);

        ROLESv1 roles = _roles(kernel);
        _check(roles.hasRole(ocgTimelock, ADMIN_ROLE), "the OCG timelock holds admin");
        _check(
            roles.hasRole(emergencyMS, EMERGENCY_ROLE),
            "the Emergency MS holds emergency, the role of the emergency levers"
        );
        _check(
            roles.hasRole(heart, HEART_ROLE),
            "the Heart holds heart, the role that execute() of the task of the facility requires"
        );
        _info(
            string.concat(
                "the DAO MS ",
                roles.hasRole(daoMS, YRF_ADMIN_ROLE) ? "holds" : "does not hold",
                " yrf_admin and ",
                roles.hasRole(daoMS, BACKING_ADMIN_ROLE) ? "holds" : "does not hold",
                " backing_admin; the proposal grants both"
            )
        );
    }

    /// @notice Readiness: nothing of the stack is enabled, bound or configured yet, the state
    ///         the launch starts from. `setFacility`, `setConfigurator`, `setConfigOperator` and
    ///         `setTask` revert on a value that is already set. The task has no enabled state.
    function _readinessPristine() external {
        Stack memory stack = _stack();

        _checkNeverEnabled(stack.oracle, ORACLE_NAME);
        _checkNeverEnabled(stack.oracleTimelock, ORACLE_TIMELOCK_NAME);
        _checkNeverEnabled(stack.config, CONFIG_NAME);
        _checkNeverEnabled(stack.timelock, TIMELOCK_NAME);
        _checkNeverEnabled(stack.facility, FACILITY_NAME);

        _check(
            IYieldRepurchaseFacilityV2Config(stack.config).facility() == address(0) &&
                IYieldRepurchaseFacilityV2View(stack.facility).configurator() == address(0),
            "the configuration policy and the facility are not bound to each other yet"
        );
        _check(
            IConfigOperator(stack.config).configOperator() == address(0) &&
                IConfigOperator(stack.oracle).configOperator() == address(0),
            "the configuration policy and the oracle name no config operator yet"
        );
        _check(
            IYieldRepurchaseFacilityV2View(stack.facility).task() == address(0),
            "the facility names no task yet"
        );
        _check(IBackingOracle(stack.oracle).backing() == 0, "the oracle holds no backing yet");
        _check(
            IYieldRepurchaseFacilityV2View(stack.facility).getVaults().length == 0,
            "the facility has no registered vault yet"
        );
    }

    /// @notice Readiness: the facility is authorized as a market callback, a condition of its
    ///         `enable`.
    function _readinessBond() external {
        address auctioneer = _envAddressNotZero(AUCTIONEER_KEY);
        address facility = _envAddressNotZero(FACILITY_KEY);
        address auctioneerOwner = IBondAuctioneerOwner(auctioneer).owner();

        _check(
            IBondAuctioneer(auctioneer).callbackAuthorized(facility),
            "the facility is authorized as a market callback on the bond auctioneer (setCallbackAuthStatus, from the Safe that owns the auctioneer)"
        );
        _info(
            string.concat(
                "the owner of the bond auctioneer is ",
                vm.toString(auctioneerOwner),
                auctioneerOwner.code.length > 0 ? " (a contract)" : " (not a contract)"
            )
        );
    }

    /// @notice Readiness: v1.2 holds the Heart slot the launch hands to the task of the v2
    ///         facility.
    function _readinessHeart() external {
        address kernel = _envAddressNotZero(KERNEL_KEY);
        address heart = _envAddressNotZero(HEART_KEY);
        address v1 = _envAddressNotZero(V1_KEY);
        address task = _envAddressNotZero(TASK_KEY);

        uint256 v1Index = IPeriodicTaskManager(heart).getPeriodicTaskIndex(v1);
        _check(
            v1Index != type(uint256).max,
            v1Index == type(uint256).max
                ? "v1.2 is a periodic task of the Heart"
                : string.concat(
                    "v1.2 is a periodic task of the Heart, at index ",
                    vm.toString(v1Index)
                )
        );
        _check(_isActive(kernel, v1), "v1.2 is active in the Kernel");
        _check(!IYieldRepoV1_2(v1).isShutdown(), "v1.2 is not shut down");
        _check(
            IPeriodicTaskManager(heart).getPeriodicTaskIndex(task) == type(uint256).max,
            "the task of the v2 facility is not a periodic task of the Heart yet"
        );
        _check(
            IERC165(task).supportsInterface(type(IPeriodicTask).interfaceId),
            "the task of the v2 facility advertises IPeriodicTask, which the Heart requires of a task without a custom selector"
        );
    }

    /// @notice Readiness: the PRICE module the facility reads, and the approval of USDe and
    ///         sUSDe in it.
    /// @dev The launch does not register an asset in the PRICE module. The facility reads the
    ///      price of USDe, the reserve of the sUSDe vault. A feed of OHM that reads an OHM/sUSDe
    ///      pool needs the price of sUSDe: without the approval of sUSDe the module leaves that
    ///      feed out of the price of OHM and can still return a price from the other feeds. The
    ///      section "Assets" checks that the module prices OHM in the reserve of each declared
    ///      asset, which does not detect a feed left out.
    function _readinessPrice() external {
        address kernel = _envAddressNotZero(KERNEL_KEY);
        address price = address(Kernel(kernel).getModuleForKeycode(toKeycode("PRICE")));
        (uint8 major, uint8 minor) = IVersioned(price).VERSION();
        _check(
            ((major == 1 && minor >= 2) || major == 2) &&
                IPRICEv2(price).decimals() == PRICE_DECIMALS,
            string.concat(
                "the PRICE module reports version ",
                vm.toString(uint256(major)),
                ".",
                vm.toString(uint256(minor)),
                " and 18 decimals (the facility requires 1.2 or later, or 2.x)"
            )
        );
        _check(
            IPRICEv2(price).isAssetApproved(_envAddressNotZero(USDE_KEY)),
            "USDe is approved in the PRICE module, which the launch requires"
        );
        _check(
            IPRICEv2(price).isAssetApproved(_envAddressNotZero(SUSDE_KEY)),
            "sUSDe is approved in the PRICE module, which the launch requires for the OHM/sUSDe pool feed of OHM"
        );
    }

    /// @notice Readiness: every declared asset is a vault the facility can register, and the
    ///         stored next yield of v1.2 fits into the weekly yield cap of the sUSDS vault.
    /// @dev The next yield of the sUSDe vault is a constant of the proposal, whose build compares
    ///      it with the weekly yield cap of the vault.
    function _readinessAssets() external {
        YieldRepurchaseFacilityV2ConfigLib.DesiredConfig
            memory desired = YieldRepurchaseFacilityV2ConfigLib.desiredConfig(env, chain);
        address kernel = _envAddressNotZero(KERNEL_KEY);
        address price = address(Kernel(kernel).getModuleForKeycode(toKeycode("PRICE")));
        address treasury = address(Kernel(kernel).getModuleForKeycode(toKeycode("TRSRY")));
        address ohm = _envAddressNotZero(OHM_KEY);

        for (uint256 i = 0; i < desired.assets.length; ++i) {
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset = desired.assets[i];
            address reserve = IERC4626(asset.vault).asset();
            uint8 vaultDecimals = IERC20(asset.vault).decimals();
            uint8 reserveDecimals = IERC20(reserve).decimals();
            _check(
                vaultDecimals == reserveDecimals && reserveDecimals <= PRICE_DECIMALS,
                string.concat(
                    "asset ",
                    asset.name,
                    ": the vault and its reserve ",
                    vm.toString(reserve),
                    " have the same decimals, at most 18"
                )
            );
            _check(
                asset.vault != ohm && reserve != ohm && _distinctReserve(desired, i, reserve),
                string.concat(
                    "asset ",
                    asset.name,
                    ": neither the vault nor its reserve is OHM, and no other declared asset shares the reserve"
                )
            );
            _check(
                IERC4626(asset.vault).previewRedeem(
                    YieldRepurchaseFacilityV2Constants.DECIMAL_BASE ** vaultDecimals
                ) !=
                    0 &&
                    IERC4626(asset.vault).previewDeposit(
                        YieldRepurchaseFacilityV2Constants.DECIMAL_BASE ** reserveDecimals
                    ) !=
                    0,
                string.concat(
                    "asset ",
                    asset.name,
                    ": the vault prices one share and one reserve unit above zero"
                )
            );
            _checkReservePrice(price, ohm, asset, reserve);
            _info(
                string.concat(
                    "asset ",
                    asset.name,
                    ": the treasury holds ",
                    vm.toString(IERC20(asset.vault).balanceOf(treasury)),
                    " shares; ",
                    _assetDeclaration(asset),
                    asset.vault == desired.backingVault ? " (the backing vault)" : ""
                )
            );
        }
        _checkV1NextYield(desired.assets);
    }

    /// @notice Checks that the next yield the launch takes over from v1.2 does not exceed the
    ///         weekly yield cap declared for the sUSDS vault, a precondition of the activator.
    /// @dev The stored next yield of v1.2 changes at each of its weekly resets.
    function _checkV1NextYield(
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset[] memory assets_
    ) internal {
        (
            bool declared,
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory sUsds
        ) = YieldRepurchaseFacilityV2ConfigLib.findAsset(assets_, _envAddressNotZero(SUSDS_KEY));
        uint256 nextYield = IYieldRepoV1_2(_envAddressNotZero(V1_KEY)).nextYield();
        _check(
            declared && nextYield <= sUsds.weeklyYieldCap,
            string.concat(
                "the stored next yield of v1.2, ",
                vm.toString(nextYield),
                ", does not exceed the weeklyYieldCap of sUSDS, ",
                vm.toString(uint256(sUsds.weeklyYieldCap))
            )
        );
    }

    /// @notice Readiness: the declared Clearinghouses against the CHREG registry, and the
    ///         declared statuses and offsets against what the launch accepts.
    /// @dev The build of the proposal requires the list of the activator to name exactly the
    ///      entries of the registry, and `activate` does not: it sets the statuses of its list
    ///      and leaves every other registry entry with the status the facility holds for it.
    ///
    ///      While no activator is recorded, `env.json` is what the activator will be deployed
    ///      with, so a difference between its Clearinghouses and the registry is a failed
    ///      check. Once an activator is recorded, its list is compared with the registry, and a
    ///      difference that `activate` accepts is a `[WARN]` line with its outcome: a registry
    ///      entry the activator does not list, and an address it lists as excluded that the
    ///      registry does not hold. The Activator section compares the list with `env.json`.
    function _readinessClearinghouses() external {
        YieldRepurchaseFacilityV2ConfigLib.DesiredConfig
            memory desired = YieldRepurchaseFacilityV2ConfigLib.desiredConfig(env, chain);
        address kernel = _envAddressNotZero(KERNEL_KEY);
        CHREGv1 chreg = CHREGv1(address(Kernel(kernel).getModuleForKeycode(toKeycode("CHREG"))));
        uint256 registryCount = chreg.registryCount();

        address activator = _envAddress(ACTIVATOR_KEY);
        if (
            ERC165Checker.supportsInterface(
                activator,
                type(IYieldRepurchaseFacilityV2Activator).interfaceId
            )
        ) {
            _checkRegistryAgainstActivator(
                chreg,
                registryCount,
                IYieldRepurchaseFacilityV2Activator(activator),
                desired.assets
            );
        } else {
            bool declaresRegistry = registryCount == desired.clearinghouses.length;
            for (uint256 i = 0; i < registryCount; ++i) {
                (bool declared, ) = YieldRepurchaseFacilityV2ConfigLib.findClearinghouse(
                    desired.clearinghouses,
                    chreg.registry(i)
                );
                if (!declared) declaresRegistry = false;
            }
            _check(
                declaresRegistry,
                string.concat(
                    "env.json declares exactly the ",
                    vm.toString(registryCount),
                    " Clearinghouses of the CHREG registry"
                )
            );
        }

        for (uint256 i = 0; i < desired.clearinghouses.length; ++i) {
            _checkClearinghouse(chreg, registryCount, desired.assets, desired.clearinghouses[i]);
        }
    }

    /// @notice Readiness: the activator of the launch is deployed, accepts the OCG timelock,
    ///         is bound to the stack of `env.json`, carries the launch values of `env.json`,
    ///         is not activated, holds neither of the roles the proposal grants it, and finds
    ///         the preconditions of the launch met.
    function _readinessActivator() external {
        address activatorAddress = _envAddress(ACTIVATOR_KEY);
        bool deployed = ERC165Checker.supportsInterface(
            activatorAddress,
            type(IYieldRepurchaseFacilityV2Activator).interfaceId
        );
        _check(
            deployed,
            "the activator is recorded in env.json and advertises IYieldRepurchaseFacilityV2Activator"
        );
        if (!deployed) return;
        IYieldRepurchaseFacilityV2Activator activator = IYieldRepurchaseFacilityV2Activator(
            activatorAddress
        );

        _check(
            activator.timelock() == _envAddressNotZero(OCG_TIMELOCK_KEY),
            "the activator accepts the OCG timelock as the caller of activate"
        );
        _checkActivatorDeployment(activator.deployment());
        _checkActivatorParameters(activator.launchParameters());
        _check(!activator.isActivated(), "the activator is not activated");

        ROLESv1 roles = _roles(_envAddressNotZero(KERNEL_KEY));
        _check(
            !roles.hasRole(activatorAddress, ADMIN_ROLE) &&
                !roles.hasRole(activatorAddress, LOOP_DADDY_ROLE),
            "the activator holds neither admin nor loop_daddy; the proposal grants both for its call and revokes them after it"
        );

        try activator.checkPreconditions() {
            _check(
                true,
                "checkPreconditions() of the activator passes: the launch would execute now"
            );
        } catch (bytes memory revertData) {
            _check(
                false,
                string.concat(
                    "checkPreconditions() of the activator reverts with ",
                    _describeActivatorError(revertData)
                )
            );
        }
    }

    /// @notice Readiness: the `env.json` values that have to be verified again before the
    ///         proposal contracts are deployed, since a later change means a redeployment.
    function _readinessReverify() external view {
        YieldRepurchaseFacilityV2ConfigLib.DesiredParameters
            memory desired = YieldRepurchaseFacilityV2ConfigLib.desiredParameters(env, chain);
        string memory base = string.concat(YieldRepurchaseFacilityV2ConfigLib.CONFIG_KEY, ".");

        _todo(
            string.concat(
                BackingOracleConfigLib.BACKING_KEY,
                " = ",
                vm.toString(BackingOracleConfigLib.desiredBacking(env, chain))
            )
        );
        _todo(string.concat(base, "gracePeriod = ", vm.toString(uint256(desired.gracePeriod))));
        _todo(string.concat(base, "initialDiscount = ", vm.toString(desired.initialDiscount)));
        _todo(string.concat(base, "maxPricePremium = ", vm.toString(desired.maxPricePremium)));
        _todo(string.concat(base, "stepGasLimit = ", vm.toString(uint256(desired.stepGasLimit))));
        _todo(
            string.concat(base, "taskGasReserve = ", vm.toString(uint256(desired.taskGasReserve)))
        );
        _todo(string.concat(base, "taskSkipDelay = ", vm.toString(uint256(desired.taskSkipDelay))));

        (
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset[] memory assets,

        ) = YieldRepurchaseFacilityV2ConfigLib.desiredAssets(env, chain);
        for (uint256 i = 0; i < assets.length; ++i) {
            _todo(
                string.concat(
                    base,
                    "assets.",
                    assets[i].name,
                    ".clearinghouseYieldCap = ",
                    vm.toString(uint256(assets[i].clearinghouseYieldCap))
                )
            );
            _todo(
                string.concat(
                    base,
                    "assets.",
                    assets[i].name,
                    ".weeklyYieldCap = ",
                    vm.toString(uint256(assets[i].weeklyYieldCap))
                )
            );
        }
    }

    // =========== READINESS HELPERS =========== //

    /// @notice Runs one readiness section in its own call, so that a revert inside it becomes
    ///         one failed line and the report continues.
    function _section(bytes4 selector_, string memory title_) internal {
        console2.log(string.concat("\n-- ", title_, " --"));
        // A raw call so that the revert data of a failing section is captured. The callee is a
        // section of this script, which calls nothing that could re-enter the report.
        // forge-lint: disable-next-item(low-level-calls,reentrancy-no-eth)
        (bool success, bytes memory revertData) = address(this).call(
            abi.encodeWithSelector(selector_)
        );
        if (success) return;
        _check(
            false,
            string.concat("the section could not be completed: ", _revertReason(revertData))
        );
    }

    /// @notice Returns the message of an `Error(string)` revert, or the raw revert data.
    function _revertReason(bytes memory revertData_) internal pure returns (string memory reason) {
        if (
            revertData_.length < SELECTOR_LENGTH ||
            _selectorOf(revertData_) != ERROR_STRING_SELECTOR
        ) {
            return string.concat("reverted with data ", vm.toString(revertData_));
        }
        return abi.decode(_withoutSelector(revertData_), (string));
    }

    function _check(bool ok_, string memory description_) internal {
        console2.log(string.concat(ok_ ? "  [ OK ] " : "  [FAIL] ", description_));
        if (!ok_) _failures++;
    }

    function _info(string memory description_) internal pure {
        console2.log(string.concat("  [INFO] ", description_));
    }

    function _todo(string memory description_) internal pure {
        console2.log(
            string.concat(
                "  [TODO] verify before the proposal contracts are deployed: ",
                description_
            )
        );
    }

    function _checkActive(address kernel_, string memory key_, string memory name_) internal {
        address policy = _envAddress(key_);
        _check(
            policy != address(0) && _isActive(kernel_, policy),
            string.concat(name_, " is active in the Kernel (KernelBatch.sendActions)")
        );
    }

    function _checkNeverEnabled(address policy_, string memory name_) internal {
        _check(
            !IEnabler(policy_).isEnabled() && IEnablerV2(policy_).lastTransitionAt() == 0,
            string.concat(name_, " has never been enabled")
        );
    }

    /// @notice Returns whether no declared asset before `index_` shares the reserve.
    function _distinctReserve(
        YieldRepurchaseFacilityV2ConfigLib.DesiredConfig memory desired_,
        uint256 index_,
        address reserve_
    ) internal view returns (bool distinct) {
        for (uint256 j = 0; j < index_; ++j) {
            if (IERC4626(desired_.assets[j].vault).asset() == reserve_) return false;
        }
        return true;
    }

    /// @notice Checks that the PRICE module prices OHM in the reserve of an asset, the probe
    ///         of `addAsset`. A reserve that is not approved in the module has no price.
    function _checkReservePrice(
        address price_,
        address ohm_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset_,
        address reserve_
    ) internal {
        try IPRICEv2(price_).getPriceIn(ohm_, reserve_) returns (uint256 ohmPrice) {
            _check(
                ohmPrice != 0,
                string.concat(
                    "asset ",
                    asset_.name,
                    ": the PRICE module prices OHM in the reserve at ",
                    vm.toString(ohmPrice)
                )
            );
        } catch (bytes memory revertData) {
            _check(
                false,
                string.concat(
                    "asset ",
                    asset_.name,
                    ": the PRICE module cannot price OHM in the reserve: ",
                    _revertReason(revertData)
                )
            );
        }
    }

    /// @notice Logs a state the launch accepts and the build of the proposal refuses, with its
    ///         outcome. The line does not count as a failed check.
    function _warn(string memory description_) internal pure {
        console2.log(string.concat("  [WARN] ", description_));
    }

    /// @notice Compares the Clearinghouse list of a recorded activator with the CHREG registry.
    /// @dev A registry entry that the activator does not list, and an address it lists as
    ///      excluded that the registry does not hold, are differences `activate` accepts: each
    ///      is a `[WARN]` line. A Clearinghouse listed as included or with the default status
    ///      that the registry does not hold fails `checkPreconditions`, which the Activator
    ///      section reports, and the check of the declared Clearinghouse.
    function _checkRegistryAgainstActivator(
        CHREGv1 chreg_,
        uint256 registryCount_,
        IYieldRepurchaseFacilityV2Activator activator_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset[] memory assets_
    ) internal {
        IYieldRepurchaseFacilityV2Activator.ClearinghouseParameters[] memory listed = activator_
            .launchParameters()
            .clearinghouses;
        IYieldRepurchaseFacilityV2View facility = IYieldRepurchaseFacilityV2View(
            activator_.deployment().facility
        );

        bool same = listed.length == registryCount_;
        for (uint256 i = 0; i < registryCount_; ++i) {
            address registered = chreg_.registry(i);
            bool isListed = false;
            for (uint256 j = 0; j < listed.length && !isListed; ++j) {
                isListed = listed[j].clearinghouse == registered;
            }
            if (isListed) continue;

            same = false;
            _warnUnlistedClearinghouse(facility, registered, assets_);
        }
        for (uint256 j = 0; j < listed.length; ++j) {
            if (_isInRegistry(chreg_, registryCount_, listed[j].clearinghouse)) continue;

            same = false;
            if (listed[j].status != IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded)
                continue;
            _warn(
                string.concat(
                    "Clearinghouse ",
                    vm.toString(listed[j].clearinghouse),
                    ", which the activator lists as excluded, is not in the CHREG registry. The build of the proposal refuses such a list, and activate() excludes the address: the facility does not count it once the registry holds it"
                )
            );
        }
        if (same)
            _check(
                true,
                string.concat(
                    "the activator lists exactly the ",
                    vm.toString(registryCount_),
                    " Clearinghouses of the CHREG registry, which the build of the proposal requires"
                )
            );
    }

    /// @notice Warns of a registry entry that the activator does not list, with what the
    ///         facility counts it for under the status it holds for it.
    function _warnUnlistedClearinghouse(
        IYieldRepurchaseFacilityV2View facility_,
        address clearinghouse_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset[] memory assets_
    ) internal view {
        (IYieldRepurchaseFacilityV2.ClearinghouseStatus status, address includedReserve) = facility_
            .clearinghouseStatus(clearinghouse_);
        (address countedReserve, string memory reads) = _clearinghouseReads(
            clearinghouse_,
            status,
            includedReserve
        );
        _warn(
            string.concat(
                "Clearinghouse ",
                vm.toString(clearinghouse_),
                " of the CHREG registry is not in the list of the activator. The build of the proposal refuses such a registry, and activate() sets no status for the Clearinghouse. Its status on the facility is ",
                _statusLabel(status, includedReserve),
                ": ",
                reads,
                "; ",
                _interestOutcome(assets_, countedReserve)
            )
        );
    }

    /// @notice Formats what the declared assets make of a Clearinghouse counted for a reserve:
    ///         the asset that is credited its interest with its cap, or why none is.
    function _interestOutcome(
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset[] memory assets_,
        address countedReserve_
    ) internal view returns (string memory outcome) {
        if (countedReserve_ == address(0)) return "it is counted for no reserve and adds nothing";
        (
            bool reserveDeclared,
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset
        ) = _assetOfReserve(assets_, countedReserve_);
        if (!reserveDeclared)
            return "no declared asset holds the reserve it is counted for, so it adds nothing";
        return
            string.concat(
                "its interest is credited to ",
                asset.name,
                " from the weekly reset that follows, at most the clearinghouseYieldCap of ",
                vm.toString(uint256(asset.clearinghouseYieldCap)),
                " per weekly reset",
                asset.clearinghouseYieldCap == 0 ? " (a zero cap accepts no interest)" : ""
            );
    }

    /// @notice Checks one declared Clearinghouse: the conditions of its declared status, its
    ///         offset against the live receivables, the vault its interest goes to, and a note
    ///         where a zero offset stands against receivables that earn interest.
    /// @dev An `included` entry has to meet the conditions of `includeClearinghouse`, a
    ///      `default` one has to name the reserve of a declared asset, which the activator
    ///      requires of it, and an `excluded` one is not counted. The checks of an entry are
    ///      printed in the order in which the activator and the facility reject it, so the
    ///      first failed line of a Clearinghouse is the rejection the launch would meet first.
    ///
    ///      The reads are the reads of the facility and of the calculator, in their order:
    ///      `reserve()` before `principalReceivables()`. `reserve()` of an included entry is
    ///      read again after the receivables, as the activator reads it.
    function _checkClearinghouse(
        CHREGv1 chreg_,
        uint256 registryCount_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset[] memory assets_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredClearinghouse memory entry_
    ) internal {
        string memory name = string.concat("Clearinghouse ", vm.toString(entry_.clearinghouse));
        bool included = entry_.status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included;
        bool excluded = entry_.status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded;

        address namedReserve = YieldRepurchaseFacilityV2ClearinghouseReadLib.readNamedReserve(
            entry_.clearinghouse
        );
        // A failed read of the receivables reports zero, the value the calculator counts for it
        (bool readable, uint256 receivables) = YieldRepurchaseFacilityV2ClearinghouseReadLib
            .readPrincipalReceivables(entry_.clearinghouse);
        if (included && namedReserve == address(0))
            namedReserve = YieldRepurchaseFacilityV2ClearinghouseReadLib.readNamedReserve(
                entry_.clearinghouse
            );

        _logDeclaredClearinghouse(name, entry_);
        if (!excluded)
            _checkCountedClearinghouse(
                name,
                included,
                _isInRegistry(chreg_, registryCount_, entry_.clearinghouse),
                namedReserve,
                readable
            );
        _check(
            entry_.offset <= receivables,
            string.concat(name, ": the offset does not exceed the principalReceivables")
        );
        if (excluded) return;

        (
            bool reserveDeclared,
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset
        ) = _assetOfReserve(assets_, included ? entry_.reserve : namedReserve);
        _check(
            reserveDeclared,
            string.concat(
                name,
                included
                    ? ": the reserve of its inclusion is the reserve of a declared asset, a condition of includeClearinghouse"
                    : ": names the reserve of a declared asset through reserve(), so the facility counts it without an inclusion"
            )
        );
        if (!reserveDeclared) return;

        _info(
            string.concat(
                name,
                ": its interest is credited to ",
                asset.name,
                ", whose clearinghouseYieldCap is ",
                vm.toString(uint256(asset.clearinghouseYieldCap)),
                " per weekly reset"
            )
        );
        if (entry_.offset == 0 && receivables != 0) {
            _todo(
                string.concat(
                    name,
                    " is counted for the reserve of ",
                    asset.name,
                    " with offset 0 against principalReceivables ",
                    vm.toString(receivables),
                    ": confirm that none of its receivables has to be offset"
                )
            );
        }
    }

    /// @notice Logs the status and the offset `env.json` declares for a Clearinghouse, with what
    ///         the Clearinghouse reports and how it is counted with that status.
    function _logDeclaredClearinghouse(
        string memory name_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredClearinghouse memory entry_
    ) internal view {
        // The reserve the entry is counted for is part of the line
        (, string memory reads) = _clearinghouseReads(
            entry_.clearinghouse,
            entry_.status,
            entry_.reserve
        );
        _info(
            string.concat(
                name_,
                ": declared as ",
                _declaredStatusLabel(entry_),
                ", offset ",
                vm.toString(entry_.offset),
                "; ",
                reads
            )
        );
    }

    /// @notice Checks the conditions of a Clearinghouse declared as `included` or `default`, in
    ///         the order in which the activator rejects it: the registry, then, for an included
    ///         one, the named reserve and the receivables.
    /// @param namedReserve_ The reserve the Clearinghouse names; for an included entry, the
    ///        reserve it names before or after its receivables are read.
    function _checkCountedClearinghouse(
        string memory name_,
        bool included_,
        bool inRegistry_,
        address namedReserve_,
        bool readable_
    ) internal {
        _check(
            inRegistry_,
            string.concat(
                name_,
                included_
                    ? ": is in the CHREG registry, a condition of includeClearinghouse"
                    : ": is in the CHREG registry, which the calculator walks"
            )
        );
        if (!included_) return;

        _check(
            namedReserve_ == address(0),
            string.concat(
                name_,
                ": names no reserve through reserve(), read before and after its receivables, a condition of includeClearinghouse"
            )
        );
        _check(
            readable_,
            string.concat(
                name_,
                ": its principalReceivables can be read, a condition of includeClearinghouse"
            )
        );
    }

    /// @notice Returns whether the CHREG registry holds the Clearinghouse.
    function _isInRegistry(
        CHREGv1 chreg_,
        uint256 registryCount_,
        address clearinghouse_
    ) internal view returns (bool inRegistry) {
        for (uint256 i = 0; i < registryCount_; ++i) {
            if (chreg_.registry(i) == clearinghouse_) return true;
        }
        return false;
    }

    /// @notice Formats the values `env.json` declares for an asset.
    function _assetDeclaration(
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset_
    ) internal pure returns (string memory text) {
        return
            string.concat(
                "enabled ",
                asset_.enabled ? "true" : "false",
                ", sellShares ",
                asset_.sellShares ? "true" : "false",
                ", yieldBuybackShare ",
                vm.toString(asset_.yieldBuybackShare),
                ", clearinghouseYieldCap ",
                vm.toString(uint256(asset_.clearinghouseYieldCap)),
                ", weeklyYieldCap ",
                vm.toString(uint256(asset_.weeklyYieldCap))
            );
    }

    /// @notice Returns the declared asset whose vault has the token as its reserve.
    function _assetOfReserve(
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset[] memory assets_,
        address reserve_
    )
        internal
        view
        returns (bool declared, YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset)
    {
        for (uint256 i = 0; i < assets_.length; ++i) {
            if (IERC4626(assets_[i].vault).asset() != reserve_) continue;
            return (true, assets_[i]);
        }
    }

    /// @notice Checks that the activator is bound to the contracts and tokens `env.json`
    ///         records, one line per contract.
    function _checkActivatorDeployment(
        IYieldRepurchaseFacilityV2Activator.Deployment memory deployment_
    ) internal {
        _checkBound("the Kernel", deployment_.kernel, _envAddress(KERNEL_KEY));
        _checkBound(ORACLE_NAME, deployment_.backingOracle, _envAddress(ORACLE_KEY));
        _checkBound(
            ORACLE_TIMELOCK_NAME,
            deployment_.backingOracleConfigTimelock,
            _envAddress(ORACLE_TIMELOCK_KEY)
        );
        _checkBound(CONFIG_NAME, deployment_.config, _envAddress(CONFIG_KEY));
        _checkBound(TIMELOCK_NAME, deployment_.configTimelock, _envAddress(TIMELOCK_KEY));
        _checkBound(FACILITY_NAME, deployment_.facility, _envAddress(FACILITY_KEY));
        _checkBound(TASK_NAME, deployment_.task, _envAddress(TASK_KEY));
        _checkBound(
            "the Clearinghouse interest calculator",
            deployment_.clearinghouseCalculator,
            _envAddress(CLEARINGHOUSE_CALCULATOR_KEY)
        );
        _checkBound(
            "the YieldRepurchaseFacility v1.2",
            deployment_.yieldRepoV1,
            _envAddress(V1_KEY)
        );
        _checkBound("the Heart", deployment_.heart, _envAddress(HEART_KEY));
        _checkBound("the bond auctioneer", deployment_.bondAuctioneer, _envAddress(AUCTIONEER_KEY));
        _checkBound("OHM", deployment_.ohm, _envAddress(OHM_KEY));
        _checkBound("USDS", deployment_.usds, _envAddress(USDS_KEY));
        _checkBound("sUSDS", deployment_.sUsds, _envAddress(SUSDS_KEY));
        _checkBound("USDe", deployment_.usde, _envAddress(USDE_KEY));
        _checkBound("sUSDe", deployment_.sUsde, _envAddress(SUSDE_KEY));
    }

    function _checkBound(string memory name_, address bound_, address recorded_) internal {
        _check(
            recorded_ != address(0) && bound_ == recorded_,
            string.concat("the activator is bound to ", name_, " of env.json")
        );
    }

    /// @notice Checks that the launch values of the activator are the desired state of
    ///         `env.json`: the backing, the bond market parameters, the two vaults and the
    ///         Clearinghouses in the declared order.
    function _checkActivatorParameters(
        IYieldRepurchaseFacilityV2Activator.LaunchParameters memory parameters_
    ) internal {
        YieldRepurchaseFacilityV2ConfigLib.DesiredConfig
            memory desired = YieldRepurchaseFacilityV2ConfigLib.desiredConfig(env, chain);

        _check(
            parameters_.backing == BackingOracleConfigLib.desiredBacking(env, chain),
            string.concat(
                "the activator enables the oracle with the backing of env.json, ",
                vm.toString(parameters_.backing)
            )
        );
        _check(
            parameters_.initialDiscount == desired.parameters.initialDiscount &&
                parameters_.maxPricePremium == desired.parameters.maxPricePremium,
            string.concat(
                "the activator enables the facility with the initialDiscount and the maxPricePremium of env.json, ",
                vm.toString(parameters_.initialDiscount),
                " and ",
                vm.toString(parameters_.maxPricePremium)
            )
        );

        (
            bool sUsdsDeclared,
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory sUsds
        ) = YieldRepurchaseFacilityV2ConfigLib.findAsset(desired.assets, _envAddress(SUSDS_KEY));
        (
            bool sUsdeDeclared,
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory sUsde
        ) = YieldRepurchaseFacilityV2ConfigLib.findAsset(desired.assets, _envAddress(SUSDE_KEY));
        _check(
            desired.assets.length == LAUNCH_ASSET_COUNT &&
                sUsdsDeclared &&
                sUsdeDeclared &&
                sUsds.enabled &&
                sUsde.enabled &&
                desired.backingVault == sUsds.vault,
            "env.json declares exactly the two vaults the activator registers, sUSDS and sUSDe, both enabled, with sUSDS as the backing vault"
        );
        _check(
            parameters_.sUsds.yieldBuybackShare == sUsds.yieldBuybackShare &&
                parameters_.sUsds.sellShares == sUsds.sellShares &&
                parameters_.sUsds.clearinghouseYieldCap == sUsds.clearinghouseYieldCap &&
                parameters_.sUsds.weeklyYieldCap == sUsds.weeklyYieldCap &&
                parameters_.sUsde.yieldBuybackShare == sUsde.yieldBuybackShare &&
                parameters_.sUsde.sellShares == sUsde.sellShares &&
                parameters_.sUsde.clearinghouseYieldCap == sUsde.clearinghouseYieldCap &&
                parameters_.sUsde.weeklyYieldCap == sUsde.weeklyYieldCap,
            "the activator registers both vaults with the yieldBuybackShare, the sellShares, the clearinghouseYieldCap and the weeklyYieldCap of env.json"
        );

        bool sameClearinghouses = parameters_.clearinghouses.length ==
            desired.clearinghouses.length;
        for (uint256 i = 0; sameClearinghouses && i < desired.clearinghouses.length; ++i) {
            sameClearinghouses =
                parameters_.clearinghouses[i].clearinghouse ==
                desired.clearinghouses[i].clearinghouse &&
                parameters_.clearinghouses[i].status == desired.clearinghouses[i].status &&
                parameters_.clearinghouses[i].reserve == desired.clearinghouses[i].reserve &&
                parameters_.clearinghouses[i].offset == desired.clearinghouses[i].offset;
        }
        _check(
            sameClearinghouses,
            string.concat(
                "the activator lists the ",
                vm.toString(desired.clearinghouses.length),
                " Clearinghouses of env.json with their statuses, reserves and offsets, in the declared order"
            )
        );
    }

    /// @notice Names the error of the activator a `checkPreconditions` revert carries, or
    ///         returns the raw revert data for an error of another contract.
    function _describeActivatorError(
        bytes memory revertData_
    ) internal pure returns (string memory description) {
        if (revertData_.length < SELECTOR_LENGTH) {
            return string.concat("data ", vm.toString(revertData_));
        }
        bytes4 selector = _selectorOf(revertData_);
        string memory name = _activatorErrorName(selector);
        if (bytes(name).length == 0) return string.concat("data ", vm.toString(revertData_));
        return string.concat(name, " (data ", vm.toString(revertData_), ")");
    }

    /// @notice Returns the name of a precondition error of the activator, or an empty string.
    // One branch per error of the interface; splitting the list would not make it clearer
    // forge-lint: disable-next-item(cyclomatic-complexity)
    function _activatorErrorName(bytes4 selector_) internal pure returns (string memory name) {
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_BindingMismatch
                .selector
        ) return "BindingMismatch";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_AlreadyActivated
                .selector
        ) return "AlreadyActivated";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_PolicyNotActive
                .selector
        ) return "PolicyNotActive";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_PolicyNotEnabled
                .selector
        ) return "PolicyNotEnabled";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_PolicyAlreadyEnabled
                .selector
        ) return "PolicyAlreadyEnabled";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_AlreadyBound
                .selector
        ) return "AlreadyBound";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_CallbackNotAuthorized
                .selector
        ) return "CallbackNotAuthorized";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_V1ShutDown
                .selector
        ) return "V1ShutDown";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_V1ConversionRateUnset
                .selector
        ) return "V1ConversionRateUnset";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_V1ConversionRateTooHigh
                .selector
        ) return "V1ConversionRateTooHigh";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_NextYieldAboveWeeklyCap
                .selector
        ) return "NextYieldAboveWeeklyCap";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_V1NotHeartTask
                .selector
        ) return "V1NotHeartTask";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_TaskAlreadyHeartTask
                .selector
        ) return "TaskAlreadyHeartTask";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_ClearinghouseNotInRegistry
                .selector
        ) return "ClearinghouseNotInRegistry";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_ClearinghouseReceivablesNotReadable
                .selector
        ) return "ClearinghouseReceivablesNotReadable";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_ClearinghouseOffsetTooHigh
                .selector
        ) return "ClearinghouseOffsetTooHigh";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_ClearinghouseNamesReserve
                .selector
        ) return "ClearinghouseNamesReserve";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_ClearinghouseNotCounted
                .selector
        ) return "ClearinghouseNotCounted";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_PriceAssetNotApproved
                .selector
        ) return "PriceAssetNotApproved";
        if (
            selector_ ==
            IYieldRepurchaseFacilityV2Activator
                .YieldRepurchaseFacilityV2Activator_ReserveNotPriceable
                .selector
        ) return "ReserveNotPriceable";
        return "";
    }

    // =========== PLANNING HELPERS =========== //

    /// @notice Reverts unless v1.2 is retired and the v2 facility has taken over: the
    ///         preconditions of the deactivation, which the Kernel does not check.
    /// @dev A USDS, sUSDS or OHM balance of v1.2 is logged as a warning and is not a
    ///      precondition: any account can transfer a token to v1.2, and the deactivation
    ///      neither reads nor moves the balance.
    function _requireV1Retired(Stack memory stack_, address v1_) internal view {
        address heart = _envAddressNotZero(HEART_KEY);

        require(
            IYieldRepoV1_2(v1_).isShutdown(),
            _fail(
                "v1.2 is not shut down; the launch proposal shuts it down, so the deactivation follows the proposal"
            )
        );
        _warnBalance(_envAddressNotZero(USDS_KEY), v1_, "USDS");
        _warnBalance(_envAddressNotZero(SUSDS_KEY), v1_, "sUSDS");
        _warnBalance(_envAddressNotZero(OHM_KEY), v1_, "OHM");
        require(
            IPeriodicTaskManager(heart).getPeriodicTaskIndex(v1_) == type(uint256).max,
            _fail(
                "v1.2 is still a periodic task of the Heart; a beat would call a policy without permissions once it is deactivated"
            )
        );
        _requireActive(
            stack_.kernel,
            stack_.facility,
            FACILITY_NAME,
            "so v1.2 has no successor yet"
        );
        require(
            IEnabler(stack_.facility).isEnabled(),
            _fail("the v2 facility is not enabled, so v1.2 has no successor yet")
        );
        string memory fault = _taskFault(stack_);
        require(
            bytes(fault).length == 0,
            _fail(string.concat("v1.2 has no successor in the Heart yet: ", fault))
        );
    }

    /// @notice Logs a warning with the amount when v1.2 holds a balance of the token.
    function _warnBalance(address token_, address holder_, string memory name_) internal view {
        uint256 balance = IERC20(token_).balanceOf(holder_);
        if (balance == 0) return;
        console2.log(
            string.concat(
                "WARNING: v1.2 holds ",
                vm.toString(balance),
                " of ",
                name_,
                ". The deactivation leaves the balance on v1.2: its shutdown(), restricted to the loop_daddy role, burns the OHM balance and transfers the listed token balances to the treasury."
            )
        );
    }

    function _requireActiveAfter(
        address kernel_,
        address policy_,
        string memory name_
    ) internal view {
        require(_isActive(kernel_, policy_), string.concat(name_, " is not active in the Kernel"));
    }

    // =========== HOOKS =========== //

    function _batchName() internal pure override returns (string memory name) {
        return "YieldRepurchaseFacilityV2SetupBatch";
    }
}

// forge-lint: disable-end(calls-loop,custom-errors)
