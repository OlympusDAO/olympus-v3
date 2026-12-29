// SPDX-License-Identifier: Unlicense
// solhint-disable custom-errors
pragma solidity ^0.8.24;

// Script code, run off-chain by forge: calls in loops are simulated rather than paid for
// on-chain.
// forge-lint: disable-start(calls-loop)

import {Vm} from "@forge-std-1.16.2/Vm.sol";
import {console2} from "@forge-std-1.16.2/console2.sol";
import {BackingOracleBatchScript} from "src/scripts/ops/lib/BackingOracleBatchScript.sol";

// Interfaces
import {IPeriodicTaskManager} from "src/bases/interfaces/IPeriodicTaskManager.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";
import {IYieldRepurchaseFacilityV2Config} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Config.sol";
import {IYieldRepurchaseFacilityV2ConfigTimelock} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2ConfigTimelock.sol";
import {IYieldRepurchaseFacilityV2Task} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Task.sol";
import {IYieldRepurchaseFacilityV2View} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2View.sol";
import {IConfigOperator} from "src/policies/interfaces/utils/IConfigOperator.sol";
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";

// Libraries
import {SafeCallDecoder} from "src/libraries/SafeCallDecoder.sol";
import {ConfigTimelockKeyLib} from "src/policies/utils/ConfigTimelockKeyLib.sol";
import {YieldRepurchaseFacilityV2ClearinghouseReadLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ClearinghouseReadLib.sol";
import {YieldRepurchaseFacilityV2ConfigLib} from "src/scripts/ops/lib/YieldRepurchaseFacilityV2ConfigLib.sol";

// Contracts
import {ReentrancyGuardTransient} from "@openzeppelin-5.7.0/utils/ReentrancyGuardTransient.sol";
import {Policy} from "src/Kernel.sol";

/// @title YieldRepurchaseFacilityV2BatchScript
/// @notice The base of the multisig batches of the YieldRepurchaseFacilityV2 stack: the
///         addresses of the facility, its Heart task, its configuration policy, its config
///         timelock and the oracle pair with their bindings, the validation of the heart beat
///         that stops on a skipped facility, the configuration keys of the timelock, and the
///         description of its sub-actions and of the errors of the stack.
/// @dev The batches import the interfaces of the stack only. Forge deploys the linked
///      libraries that the bytecode of a script target references before the script runs, so
///      a batch that embedded the facility would deploy its six libraries on every run.
abstract contract YieldRepurchaseFacilityV2BatchScript is BackingOracleBatchScript {
    // =========== CONSTANTS =========== //

    string internal constant CONFIG_KEY = "olympus.policies.YieldRepurchaseFacilityV2Config";
    string internal constant TIMELOCK_KEY =
        "olympus.policies.YieldRepurchaseFacilityV2ConfigTimelock";
    string internal constant FACILITY_KEY = "olympus.policies.YieldRepurchaseFacilityV2";
    string internal constant TASK_KEY = "olympus.policies.YieldRepurchaseFacilityV2Task";
    string internal constant HEART_KEY = "olympus.policies.OlympusHeart";
    string internal constant CLEARINGHOUSE_CALCULATOR_KEY =
        "olympus.periphery.YieldRepurchaseFacilityV2ClearinghouseCalculator";
    string internal constant CONFIG_NAME = "YieldRepurchaseFacilityV2Config";
    string internal constant TIMELOCK_NAME = "YieldRepurchaseFacilityV2ConfigTimelock";
    string internal constant FACILITY_NAME = "YieldRepurchaseFacilityV2";
    string internal constant TASK_NAME = "YieldRepurchaseFacilityV2Task";

    // =========== DATA STRUCTURES =========== //

    /// @notice The addresses of the facility stack of a chain.
    /// @param kernel The Kernel.
    /// @param oracle The BackingOracle.
    /// @param oracleTimelock The BackingOracleConfigTimelock.
    /// @param config The YieldRepurchaseFacilityV2Config.
    /// @param timelock The YieldRepurchaseFacilityV2ConfigTimelock.
    /// @param facility The YieldRepurchaseFacilityV2.
    /// @param task The YieldRepurchaseFacilityV2Task, the periodic task of the Heart that calls
    ///        the facility.
    struct Stack {
        address kernel;
        address oracle;
        address oracleTimelock;
        address config;
        address timelock;
        address facility;
        address task;
    }

    // =========== STATE =========== //

    /// @notice The assets of `env.json`, kept for the vault names in the logs.
    YieldRepurchaseFacilityV2ConfigLib.DesiredAsset[] internal _namedAssets;

    // =========== ADDRESSES =========== //

    /// @notice Reads the stack from `env.json` and checks the bindings that the constructors
    ///         and the admin setters fix.
    /// @dev The task that the facility names is not checked: it is the zero address until the
    ///      launch proposal sets it (see `_taskFault`).
    ///
    ///      Reverts if:
    ///      - A contract of the stack is not recorded in `env.json`.
    ///      - The oracle pair is not bound (`_oracleStack`).
    ///      - The configuration policy, the config timelock, the facility or the task reports
    ///        another Kernel.
    ///      - The config timelock is bound to another configuration policy.
    ///      - The task calls another facility.
    ///      - The facility reads another backing oracle.
    function _stack() internal view returns (Stack memory stack) {
        OracleStack memory oracleStack = _oracleStack();
        stack.kernel = oracleStack.kernel;
        stack.oracle = oracleStack.oracle;
        stack.oracleTimelock = oracleStack.timelock;
        stack.config = _envAddressNotZero(CONFIG_KEY);
        stack.timelock = _envAddressNotZero(TIMELOCK_KEY);
        stack.facility = _envAddressNotZero(FACILITY_KEY);
        stack.task = _envAddressNotZero(TASK_KEY);

        require(
            address(Policy(stack.config).kernel()) == stack.kernel,
            _fail("the YieldRepurchaseFacilityV2Config reports another Kernel")
        );
        require(
            address(Policy(stack.timelock).kernel()) == stack.kernel,
            _fail("the YieldRepurchaseFacilityV2ConfigTimelock reports another Kernel")
        );
        require(
            address(Policy(stack.facility).kernel()) == stack.kernel,
            _fail("the YieldRepurchaseFacilityV2 reports another Kernel")
        );
        require(
            address(Policy(stack.task).kernel()) == stack.kernel,
            _fail("the YieldRepurchaseFacilityV2Task reports another Kernel")
        );
        require(
            IYieldRepurchaseFacilityV2Task(stack.task).facility() == stack.facility,
            _fail("the YieldRepurchaseFacilityV2Task calls another facility")
        );
        require(
            IYieldRepurchaseFacilityV2ConfigTimelock(stack.timelock).config() == stack.config,
            _fail("the config timelock is bound to another configuration policy")
        );
        address backingOracle = IYieldRepurchaseFacilityV2View(stack.facility).backingOracle();
        require(
            backingOracle == stack.oracle,
            _fail(
                string.concat(
                    "the facility reads the backing oracle ",
                    vm.toString(backingOracle),
                    ", not the BackingOracle of env.json"
                )
            )
        );
    }

    /// @notice Narrows a stack to its oracle pair.
    function _oracleOf(Stack memory stack_) internal pure returns (OracleStack memory oracle) {
        oracle.kernel = stack_.kernel;
        oracle.oracle = stack_.oracle;
        oracle.timelock = stack_.oracleTimelock;
    }

    // =========== STATE CHECKS =========== //

    /// @notice Reverts unless the bindings that the launch establishes hold: the configuration
    ///         policy and the facility name each other, and the configuration policy names
    ///         the config timelock as its config operator.
    /// @dev `setFacility`, `setConfigurator` and `setConfigOperator` are admin calls.
    function _requireLaunchBindings(Stack memory stack_) internal view {
        address boundFacility = IYieldRepurchaseFacilityV2Config(stack_.config).facility();
        require(
            boundFacility == stack_.facility,
            _fail(
                string.concat(
                    "the configuration policy is bound to the facility ",
                    vm.toString(boundFacility),
                    ", not to the facility of env.json; setFacility is an admin call, made by the launch proposal"
                )
            )
        );
        address configurator = IYieldRepurchaseFacilityV2View(stack_.facility).configurator();
        require(
            configurator == stack_.config,
            _fail(
                string.concat(
                    "the configurator of the facility is ",
                    vm.toString(configurator),
                    ", not the configuration policy; setConfigurator is an admin call, made by the launch proposal"
                )
            )
        );
        address configOperator = IConfigOperator(stack_.config).configOperator();
        require(
            configOperator == stack_.timelock,
            _fail(
                string.concat(
                    "the config operator of the configuration policy is ",
                    vm.toString(configOperator),
                    ", not the config timelock, so the timelock could neither queue nor execute; setConfigOperator is an admin call (an OCG proposal on mainnet)"
                )
            )
        );
    }

    /// @notice Returns why the beats of the Heart do not reach the facility through the task of
    ///         `env.json`, or an empty string when they do: the facility names the task, the task
    ///         is active in the Kernel, and it is a periodic task of the Heart.
    /// @dev The launch proposal sets the task and its place in the Heart; both are admin calls.
    function _taskFault(Stack memory stack_) internal view returns (string memory fault) {
        address namedTask = IYieldRepurchaseFacilityV2View(stack_.facility).task();
        if (namedTask != stack_.task)
            return
                string.concat(
                    "the facility names the task ",
                    vm.toString(namedTask),
                    ", not the task of env.json (setTask is an admin call, made by the launch proposal)"
                );
        if (!_isActive(stack_.kernel, stack_.task))
            return
                "the task is not active in the Kernel, so it returns without a call of the facility and without an event (activate it with KernelBatch.sendActions)";
        if (
            IPeriodicTaskManager(_envAddressNotZero(HEART_KEY)).getPeriodicTaskIndex(
                stack_.task
            ) == type(uint256).max
        )
            return
                "the task is not a periodic task of the Heart (addPeriodicTaskAtIndex is an admin call, made by the launch proposal)";
        return "";
    }

    /// @notice Reverts unless the configuration policy and the config timelock are active in
    ///         the Kernel and enabled, the states that queueing and execution require of both.
    function _requireControlPlaneEnabled(Stack memory stack_) internal view {
        _requireActive(
            stack_.kernel,
            stack_.config,
            CONFIG_NAME,
            "so the timelock could neither queue nor execute"
        );
        _requireActive(
            stack_.kernel,
            stack_.timelock,
            TIMELOCK_NAME,
            "so it could neither queue nor execute"
        );
        require(
            IEnabler(stack_.config).isEnabled(),
            _fail(
                "the configuration policy is disabled, and queueing requires it enabled; re-enable it with YieldRepurchaseFacilityV2Batch.reEnable inside its grace window, or through the admin enable path afterwards"
            )
        );
        require(
            IEnabler(stack_.timelock).isEnabled(),
            _fail(
                "the config timelock is disabled, and queueing requires it enabled; re-enable it with YieldRepurchaseFacilityV2Batch.reEnable inside its grace window, or through the admin enable path afterwards"
            )
        );
    }

    // =========== HEART BEAT VALIDATION =========== //

    /// @notice Validates the heart beat as `BatchScriptV2` does, and requires that the validated
    ///         beats run the facility when the batch leaves it enabled and active in the Kernel.
    /// @dev The task absorbs a failure of the facility: the beat succeeds, and the task emits
    ///      `ExecutionSkipped`, which the validation of `BatchScriptV2` does not read.
    ///
    ///      - A skip while the facility is enabled and active in the Kernel stops the batch.
    ///      - A skip of a disabled or an inactive facility is what the task is expected to
    ///        report, and is logged.
    ///      - No skip and an epoch that has not moved, while the facility is enabled and active:
    ///        the Heart does not reach the facility at all, which emits no event. The run logs a
    ///        warning with the cause and goes on: the state is not one of a failing facility.
    ///
    ///      The events of every task that calls the facility count, not only those of the task of
    ///      `env.json`: the Heart may hold a task that the facility no longer names.
    ///
    ///      Not called for a batch that skips the heart beat validation, the emergency levers
    ///      with `EMERGENCY_SKIP_HEARTBEAT_VALIDATION` among them.
    function _validateHeartBeat() internal virtual override {
        address facility = _envAddressNotZero(FACILITY_KEY);
        uint48 epochBefore = IYieldRepurchaseFacilityV2View(facility).epoch();

        vm.recordLogs();
        super._validateHeartBeat();
        (uint256 skips, string memory firstReason) = _logSkippedExecutions(
            facility,
            vm.getRecordedLogs()
        );

        bool enabled = IEnabler(facility).isEnabled();
        bool active = _isActive(_envAddressNotZero(KERNEL_KEY), facility);
        if (skips != 0) {
            require(
                !enabled || !active,
                _fail(
                    string.concat(
                        "the heart beats pass without the YieldRepurchaseFacilityV2, although the batch leaves it enabled and active in the Kernel: the task emitted ExecutionSkipped in ",
                        vm.toString(skips),
                        " of the validated beats, first with ",
                        firstReason
                    )
                )
            );
            console2.log(
                enabled
                    ? "Expected: the batch leaves the facility inactive in the Kernel."
                    : "Expected: the batch leaves the facility disabled."
            );
            return;
        }
        if (!enabled || !active) return;

        // Three beats move the epoch, which wraps at 21, to another value
        uint48 epochAfter = IYieldRepurchaseFacilityV2View(facility).epoch();
        if (epochAfter != epochBefore) {
            console2.log("The validated beats ran the facility: epoch", epochBefore, "to", epochAfter);
            return;
        }
        string memory fault = _taskFault(_stack());
        console2.log(
            string.concat(
                "WARNING: the facility is enabled and active in the Kernel, and the validated beats did not run it: its epoch did not move, and no task emitted ExecutionSkipped. Cause: ",
                bytes(fault).length == 0 ? "not found" : fault,
                "."
            )
        );
    }

    /// @notice Logs every `ExecutionSkipped` of a task that calls the facility, with its reason
    ///         and the gas limit the facility was called with.
    /// @return count The number of these events.
    /// @return firstReason The description of the reason of the first one.
    function _logSkippedExecutions(
        address facility_,
        Vm.Log[] memory logs_
    ) internal view returns (uint256 count, string memory firstReason) {
        for (uint256 i = 0; i < logs_.length; ++i) {
            if (
                logs_[i].topics.length != 1 ||
                logs_[i].topics[0] != IYieldRepurchaseFacilityV2Task.ExecutionSkipped.selector ||
                !_callsFacility(logs_[i].emitter, facility_)
            ) continue;

            (bytes memory reason, uint256 gasLimit) = abi.decode(logs_[i].data, (bytes, uint256));
            string memory description = _describeSkipReason(reason);
            if (count == 0) {
                firstReason = description;
                console2.log("\nBeats that passed without the facility:");
            }
            ++count;
            console2.log(
                string.concat(
                    "  ExecutionSkipped of the task ",
                    vm.toString(logs_[i].emitter),
                    ", gas limit ",
                    vm.toString(gasLimit),
                    ": ",
                    description
                )
            );
        }
    }

    /// @notice Returns whether an address reports the facility as its `facility()`.
    function _callsFacility(address task_, address facility_) internal view returns (bool calls) {
        (bool read, address called) = SafeCallDecoder.safeReadAddress(
            task_,
            IYieldRepurchaseFacilityV2Task.facility.selector
        );
        return read && called == facility_;
    }

    /// @notice Names the reason of an `ExecutionSkipped`: the revert data of the facility.
    function _describeSkipReason(
        bytes memory reason_
    ) internal view returns (string memory text) {
        if (reason_.length < SELECTOR_LENGTH)
            return
                "no revert data (the facility ran out of gas, reverted without data, or was not called)";
        bytes4 selector = _selectorOf(reason_);
        if (selector == IEnabler.NotEnabled.selector)
            return "NotEnabled (the facility is disabled)";
        if (
            selector == IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_PolicyNotActive.selector
        ) return "PolicyNotActive (the facility is not active in the Kernel)";
        if (
            selector == IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_InvalidCaller.selector
        )
            return
                "InvalidCaller (the facility names another task; setTask and the periodic tasks of the Heart are changed by admin calls)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_InsufficientStepGas.selector
        )
            return
                "InsufficientStepGas (a step failed on less gas than the step gas limit requires)";
        if (selector == ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector)
            return
                "ReentrancyGuardReentrantCall (the beat was sent from within a call of the facility)";
        return _describeRevert(reason_);
    }

    // =========== CONFIGURATION KEYS =========== //

    /// @notice Returns the reserved key of a global domain: the domain constant scoped to the
    ///         configuration policy.
    function _globalKey(Stack memory stack_, bytes32 domain_) internal pure returns (bytes32 key) {
        return ConfigTimelockKeyLib.scope(stack_.config, domain_);
    }

    /// @notice Returns the reserved key of a vault or Clearinghouse domain:
    ///         `keccak256(abi.encode(domain, entity))` scoped to the configuration policy.
    function _entityKey(
        Stack memory stack_,
        bytes32 domain_,
        address entity_
    ) internal pure returns (bytes32 key) {
        return ConfigTimelockKeyLib.scope(stack_.config, keccak256(abi.encode(domain_, entity_)));
    }

    // =========== DESCRIPTIONS =========== //

    /// @notice Keeps the assets of `env.json` for the vault names in the logs.
    function _rememberAssets(
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset[] memory assets_
    ) internal {
        for (uint256 i = 0; i < assets_.length; ++i) {
            _namedAssets.push(assets_[i]);
        }
    }

    /// @notice Formats a vault: its `env.json` name when it is a declared asset, and its
    ///         address.
    function _vaultLabel(address vault_) internal view returns (string memory label) {
        uint256 length = _namedAssets.length;
        for (uint256 i = 0; i < length; ++i) {
            if (_namedAssets[i].vault == vault_)
                return string.concat(_namedAssets[i].name, " ", vm.toString(vault_));
        }
        return vm.toString(vault_);
    }

    /// @notice Formats the status of a Clearinghouse on the facility: `default`, `excluded`, or
    ///         `included to` with the reserve of the inclusion.
    function _statusLabel(
        IYieldRepurchaseFacilityV2.ClearinghouseStatus status_,
        address includedReserve_
    ) internal pure returns (string memory label) {
        label = YieldRepurchaseFacilityV2ConfigLib.statusName(status_);
        if (status_ != IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included) return label;
        return string.concat(label, " to ", vm.toString(includedReserve_));
    }

    /// @notice Formats the status `env.json` declares for a Clearinghouse: `default`,
    ///         `excluded`, or `included to` with the name of the reserve under
    ///         `external.tokens` and its address.
    function _declaredStatusLabel(
        YieldRepurchaseFacilityV2ConfigLib.DesiredClearinghouse memory entry_
    ) internal pure returns (string memory label) {
        label = YieldRepurchaseFacilityV2ConfigLib.statusName(entry_.status);
        if (entry_.status != IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included) return label;
        return string.concat(label, " to ", entry_.reserveName, " ", vm.toString(entry_.reserve));
    }

    /// @notice Formats what a Clearinghouse with a status reports and how it is counted: the
    ///         reserve its `reserve()` names, the reserve it is counted for, and its
    ///         `principalReceivables` with whether they were read.
    /// @dev The reads are those of the facility and of the calculator
    ///      (`YieldRepurchaseFacilityV2ClearinghouseReadLib`), so the line shows what they
    ///      would count. `reserve()` is read here for an excluded Clearinghouse as well, which
    ///      the calculator does not call.
    /// @param clearinghouse_ The Clearinghouse.
    /// @param status_ The status the Clearinghouse has, or is declared with.
    /// @param includedReserve_ The reserve of the inclusion; zero unless `status_` is
    ///        `Included`.
    /// @return countedReserve The reserve the Clearinghouse is counted for, or the zero address.
    /// @return text The line.
    function _clearinghouseReads(
        address clearinghouse_,
        IYieldRepurchaseFacilityV2.ClearinghouseStatus status_,
        address includedReserve_
    ) internal view returns (address countedReserve, string memory text) {
        address namedReserve = YieldRepurchaseFacilityV2ClearinghouseReadLib.readNamedReserve(
            clearinghouse_
        );
        countedReserve = YieldRepurchaseFacilityV2ClearinghouseReadLib.countedReserve(
            clearinghouse_,
            status_,
            includedReserve_
        );
        (bool readable, uint256 receivables) = YieldRepurchaseFacilityV2ClearinghouseReadLib
            .readPrincipalReceivables(clearinghouse_);
        text = string.concat(
            "reserve() names ",
            namedReserve == address(0) ? "no reserve" : vm.toString(namedReserve),
            ", counted for ",
            countedReserve == address(0) ? "no reserve" : vm.toString(countedReserve),
            ", principalReceivables ",
            readable ? vm.toString(receivables) : "unreadable (counted as zero)"
        );
    }

    /// @notice Returns the registered vault of the facility whose reserve is the token, or the
    ///         zero address when no registered vault holds it.
    function _vaultOfReserve(
        IYieldRepurchaseFacilityV2View facility_,
        address reserve_
    ) internal view returns (address vault) {
        if (reserve_ == address(0)) return address(0);
        address[] memory vaults = facility_.getVaults();
        for (uint256 i = 0; i < vaults.length; ++i) {
            if (facility_.getAssetConfig(vaults[i]).reserve == reserve_) return vaults[i];
        }
        return address(0);
    }

    /// @notice Logs one Clearinghouse as the facility counts it: its status, the reserve it
    ///         names, the reserve it is counted for with the vault of that reserve and its
    ///         Clearinghouse yield cap, its receivables with whether they were read, and its
    ///         offset.
    function _logClearinghouse(
        IYieldRepurchaseFacilityV2View facility_,
        address clearinghouse_
    ) internal view {
        (IYieldRepurchaseFacilityV2.ClearinghouseStatus status, address includedReserve) = facility_
            .clearinghouseStatus(clearinghouse_);
        (address countedReserve, string memory reads) = _clearinghouseReads(
            clearinghouse_,
            status,
            includedReserve
        );
        console2.log("  Clearinghouse", clearinghouse_);
        console2.log("    status:", _statusLabel(status, includedReserve));
        console2.log(string.concat("    ", reads));
        console2.log(
            string.concat(
                "    interest goes to: ",
                _interestTargetLabel(facility_, countedReserve)
            )
        );
        console2.log("    offset:", facility_.clearinghouseOffset(clearinghouse_));
    }

    /// @notice Formats the vault that receives the interest of a Clearinghouse counted for a
    ///         reserve, with its Clearinghouse yield cap, or the reason why no vault does.
    function _interestTargetLabel(
        IYieldRepurchaseFacilityV2View facility_,
        address countedReserve_
    ) internal view returns (string memory label) {
        if (countedReserve_ == address(0)) return "no vault (counted for no reserve)";
        address vault = _vaultOfReserve(facility_, countedReserve_);
        if (vault == address(0)) return "no vault (no registered vault holds the reserve)";
        uint256 cap = facility_.getAssetConfig(vault).clearinghouseYieldCap;
        return
            string.concat(
                _vaultLabel(vault),
                ", Clearinghouse yield cap ",
                vm.toString(cap),
                cap == 0 ? " (a zero cap accepts no interest)" : ""
            );
    }

    /// @notice Formats an operator setter of the configuration policy with its arguments, then
    ///         the sub-actions of the oracle timelock.
    /// @dev A queued payload is the canonical encoding of the arguments of its setter, which
    ///      the timelock checks when the action is queued.
    function _describeSubAction(
        ITimelockBatchQueue.BatchAction memory sub_
    ) internal view virtual override returns (string memory text) {
        bytes4 selector = sub_.selector;
        bytes memory payload = sub_.payload;

        if (selector == IYieldRepurchaseFacilityV2Config.setInitialDiscount.selector) {
            return
                string.concat(
                    "setInitialDiscount(",
                    vm.toString(abi.decode(payload, (uint256))),
                    ")"
                );
        }
        if (selector == IYieldRepurchaseFacilityV2Config.setMaxPricePremium.selector) {
            return
                string.concat(
                    "setMaxPricePremium(",
                    vm.toString(abi.decode(payload, (uint256))),
                    ")"
                );
        }
        if (selector == IYieldRepurchaseFacilityV2Config.setYieldBuybackShare.selector) {
            (address vault, uint256 share) = abi.decode(payload, (address, uint256));
            return
                string.concat(
                    "setYieldBuybackShare(",
                    _vaultLabel(vault),
                    ", ",
                    vm.toString(share),
                    ")"
                );
        }
        if (selector == IYieldRepurchaseFacilityV2Config.setSellShares.selector) {
            (address vault, bool sellShares) = abi.decode(payload, (address, bool));
            return
                string.concat(
                    "setSellShares(",
                    _vaultLabel(vault),
                    ", ",
                    sellShares ? "true" : "false",
                    ")"
                );
        }
        if (selector == IYieldRepurchaseFacilityV2Config.increaseClearinghouseOffset.selector) {
            (address clearinghouse, uint256 additional) = abi.decode(payload, (address, uint256));
            return
                string.concat(
                    "increaseClearinghouseOffset(",
                    vm.toString(clearinghouse),
                    ", ",
                    vm.toString(additional),
                    ")"
                );
        }
        if (selector == IYieldRepurchaseFacilityV2Config.decreaseNextYield.selector) {
            (address vault, uint256 expected, uint256 newValue) = abi.decode(
                payload,
                (address, uint256, uint256)
            );
            return
                string.concat(
                    "decreaseNextYield(",
                    _vaultLabel(vault),
                    ", ",
                    vm.toString(expected),
                    ", ",
                    vm.toString(newValue),
                    ")"
                );
        }
        if (selector == IYieldRepurchaseFacilityV2Config.excludeClearinghouse.selector) {
            return
                string.concat(
                    "excludeClearinghouse(",
                    vm.toString(abi.decode(payload, (address))),
                    ")"
                );
        }
        if (selector == IYieldRepurchaseFacilityV2Config.enableAsset.selector) {
            return string.concat("enableAsset(", _vaultLabel(abi.decode(payload, (address))), ")");
        }
        if (selector == IYieldRepurchaseFacilityV2Config.disableAsset.selector) {
            return string.concat("disableAsset(", _vaultLabel(abi.decode(payload, (address))), ")");
        }
        return super._describeSubAction(sub_);
    }

    /// @notice Names the errors of the facility stack, then those of the oracle pair and of
    ///         the queue base.
    // One branch per error of the stack; splitting the list would not make it clearer
    // forge-lint: disable-next-item(cyclomatic-complexity)
    function _describeRevert(
        bytes memory revertData_
    ) internal view virtual override returns (string memory text) {
        if (revertData_.length < SELECTOR_LENGTH) return super._describeRevert(revertData_);
        bytes4 selector = _selectorOf(revertData_);
        if (
            selector ==
            IYieldRepurchaseFacilityV2ConfigTimelock
                .IYieldRepurchaseFacilityV2ConfigTimelock_NotConfigOperator
                .selector
        ) return "NotConfigOperator (the configuration policy names another config operator)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2ConfigTimelock
                .IYieldRepurchaseFacilityV2ConfigTimelock_PolicyNotActive
                .selector
        ) return "PolicyNotActive (the config timelock is not active in the Kernel)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2Config.IYieldRepurchaseFacilityV2Config_PolicyNotActive.selector
        ) return "PolicyNotActive (the configuration policy is not active in the Kernel)";
        if (
            selector == IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_PolicyNotActive.selector
        )
            return
                "PolicyNotActive (the facility is not active in the Kernel; the action stays queued and executes inside its window once the facility is active again)";
        if (
            selector == IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_OnlyConfigurator.selector
        )
            return
                "OnlyConfigurator (the facility names another configurator than the configuration policy, so it rejects the calls the policy forwards; setConfigurator is an admin call, an OCG proposal on mainnet)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_AssetNotRegistered.selector
        ) return "AssetNotRegistered (the vault was de-registered or replaced)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_OffsetExceedsReceivables.selector
        )
            return
                "OffsetExceedsReceivables (the resulting offset is above the live receivables of the Clearinghouse)";
        if (
            selector == IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_NextYieldMismatch.selector
        )
            return
                "NextYieldMismatch (a weekly reset replaced the stored next yield; cancel the action)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_SellSharesUnchanged.selector
        ) return "SellSharesUnchanged (the vault already has the mode; cancel the action)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2
                .IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares
                .selector
        )
            return
                "AsyncRedeemRequiresSellShares (the vault is flagged asyncRedeem, so it has to sell its shares; cancel the action)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ConversionRateBelowSnapshot.selector
        )
            return
                "ConversionRateBelowSnapshot (the rate of the vault is below its rate snapshot by more than 0.1%, so its daily cycle opens no market)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_WithdrawalSharesTooHigh.selector
        )
            return
                "WithdrawalSharesTooHigh (the vault asks for more shares than the withdrawn amount is worth at its rate snapshot)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_WithdrawalValueTooLow.selector
        )
            return
                "WithdrawalValueTooLow (the vault values the withdrawn shares below their value at its rate snapshot)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ZeroConversionRate.selector
        )
            return
                "ZeroConversionRate (the vault reports a zero rate, which is not taken as its rate snapshot)";
        if (
            selector ==
            IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ZeroWeeklyYieldCap.selector
        ) return "ZeroWeeklyYieldCap (the weekly yield cap of a vault has to be above zero)";
        return super._describeRevert(revertData_);
    }
}

// forge-lint: disable-end(calls-loop)
