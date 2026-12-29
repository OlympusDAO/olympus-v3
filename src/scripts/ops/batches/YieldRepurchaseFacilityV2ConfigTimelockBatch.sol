// SPDX-License-Identifier: Unlicense
// solhint-disable custom-errors
pragma solidity ^0.8.24;

// Script code, run off-chain by forge: calls in loops are simulated rather than paid for
// on-chain, and a failed `require` is meant to abort the whole run with its message.
// forge-lint: disable-start(calls-loop,require-revert-in-loop)

import {console2} from "@forge-std-1.16.2/console2.sol";

// Interfaces
import {IGracePeriod} from "src/bases/interfaces/IGracePeriod.sol";
import {IBackingOracle} from "src/policies/interfaces/backing-oracle/IBackingOracle.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";
import {IYieldRepurchaseFacilityV2Config} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Config.sol";
import {IYieldRepurchaseFacilityV2ConfigTimelock} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2ConfigTimelock.sol";
import {IYieldRepurchaseFacilityV2Task} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Task.sol";
import {IYieldRepurchaseFacilityV2View} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2View.sol";
import {IConfigTimelockBatchQueue} from "src/policies/interfaces/utils/IConfigTimelockBatchQueue.sol";
import {ITimelockBatchQueue} from "src/policies/interfaces/utils/ITimelockBatchQueue.sol";

// Libraries
import {BackingOracleConfigLib} from "src/scripts/ops/lib/BackingOracleConfigLib.sol";
import {YieldRepurchaseFacilityV2ConfigLib} from "src/scripts/ops/lib/YieldRepurchaseFacilityV2ConfigLib.sol";

// Contracts
import {CHREGv1} from "src/modules/CHREG/CHREG.v1.sol";
import {YRF_ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";
import {BatchScriptV2} from "src/scripts/ops/lib/BatchScriptV2.sol";
import {TimelockBatchScript} from "src/scripts/ops/lib/TimelockBatchScript.sol";
import {YieldRepurchaseFacilityV2BatchScript} from "src/scripts/ops/lib/YieldRepurchaseFacilityV2BatchScript.sol";

/// @title YieldRepurchaseFacilityV2ConfigTimelockBatch
/// @notice Declarative configuration of the YieldRepurchaseFacilityV2 through its
///         YieldRepurchaseFacilityV2ConfigTimelock. `env.json` is the desired state
///         (`olympus.config.YieldRepurchaseFacilityV2`); the facility is the live state; the
///         batch holds only the typed timelock calls that converge the two.
///
///         Entry points:
///         - `reconcile` (DAO MS as `yrf_admin`): compare the desired state with the facility,
///           field by field, and queue the minimal set of `queue*` calls: the initial
///           discount, the max price premium, per asset its enabled state, its sell-shares mode
///           and its yield buyback share, and per Clearinghouse its exclusion and an increase of
///           its offset.
///           Each change is queued as its own action, so that one that turned stale does not
///           block the others. A pending action that already carries a change is left alone.
///           When a pending action holds a needed key with another value, has expired, or
///           carries the change but is stale (its dry run reverts with `ConfigStateChanged`,
///           since the configuration it was queued against has changed), the run cancels it if
///           the batch owner is its proposer or holds `emergency`, and then holds its
///           cancellations only; the next run queues the replacements. A holder to cancel
///           that another account queued stops the run with its proposer and the Emergency MS
///           path (`cancelQueuedActionEmergency`). The run ends with every unresolved queued
///           action: cancelled by this run, carrying a planned change, or outside the plan,
///           with the sub-actions that conflict with `env.json` where it decides it. Each
///           unexpired action the run leaves in place is executed in a dry run at the time
///           its delay elapses: one whose guarded configuration has changed is marked `STALE`
///           and can be executed in its window if that configuration returns; one that
///           reverts otherwise, for instance while its vault is paused or the facility is not
///           active in the Kernel, is marked `Cannot be executed:` with the error and can be
///           executed in its window once the cause is gone.
///         - `queueDecreaseNextYield` (DAO MS as `yrf_admin`): queue a correction of the stored
///           next yield of one asset, from the args file. The value is not derived from
///           `env.json`.
///         - `queueExcludeClearinghouse` (DAO MS as `yrf_admin`): queue the exclusion of one
///           Clearinghouse that the CHREG registry does not hold yet, from the args file. The
///           exclusion of a registry Clearinghouse is declared in `env.json` and queued by
///           `reconcile`, which treats a pending exclusion the same whichever of the two
///           entry points queued it.
///         - `executeReadyActions` (anyone): execute every queued action whose delay has
///           elapsed and whose execution would succeed, or only the action ids listed in the
///           args file; report the others.
///         - `executeQueuedAction` (anyone), of `TimelockBatchScript`: execute the one action
///           the args file names by id, without the dry run and the report of
///           `executeReadyActions`; an action the timelock rejects fails the run.
///         - `cancelQueuedAction` (the proposer of the action as owner, the DAO MS for the
///           actions it queued) and `cancelQueuedActionEmergency` (Emergency MS, any action):
///           cancel one action by id, before, within or after its execution window. An expired
///           or stale action keeps its keys until it is cancelled: by id, or by `reconcile`
///           when it holds a key of a planned change.
///
///         The fields that only the admin role changes stop the run when they differ from
///         `env.json`: the grace periods, the backing vault, the Clearinghouse interest
///         calculator, the registration and the Clearinghouse yield cap of an asset, the
///         inclusion of a Clearinghouse to a reserve, its return to the default status and a
///         decrease of its offset. A live vault or a registry Clearinghouse that `env.json`
///         does not declare, and a declared Clearinghouse that the registry does not hold, stop
///         the run as well: the declaration has to be the registry before anything is queued.
///
///         Four fields of `env.json` are reconciled elsewhere and are reported here when they
///         differ: the step gas limit, by a direct call
///         (`YieldRepurchaseFacilityV2Batch.reconcileStepGasLimit`), the gas reserve and the skip
///         delay of the Heart task, by direct calls
///         (`YieldRepurchaseFacilityV2Batch.reconcileTaskSettings`), and the backing, through the
///         timelock of the oracle (`BackingOracleConfigTimelockBatch.reconcileBacking`).
contract YieldRepurchaseFacilityV2ConfigTimelockBatch is
    YieldRepurchaseFacilityV2BatchScript,
    TimelockBatchScript
{
    // =========== STATE =========== //

    /// @notice The scalar parameters of `env.json`, for the conflict check of the queue
    ///         listing.
    YieldRepurchaseFacilityV2ConfigLib.DesiredParameters internal _desiredParameters;

    /// @notice The Clearinghouses of `env.json`, for the conflict check of the queue listing.
    YieldRepurchaseFacilityV2ConfigLib.DesiredClearinghouse[] internal _desiredClearinghouses;

    /// @notice The facility, whose live offsets the conflict check of the queue listing reads.
    address internal _listedFacility;

    // =========== ENTRY POINTS =========== //

    /// @notice Queues the timelock actions that converge the facility to `env.json`, or
    ///         cancels the pending actions that stand in their way (DAO MS as `yrf_admin`).
    /// @dev Every planned change is checked with the validation function of the configuration
    ///      policy for its setter before it is planned, so that a rejection carries the error
    ///      of the contracts.
    ///
    ///      An `enableAsset` zeroes the stored next yield and the unfunded carry of its vault
    ///      and refreshes its yield snapshots, a `disableAsset` closes the live bond market of
    ///      its vault, a `setSellShares` closes it until the next daily cycle of the vault and
    ///      overrides the mode the facility has, whoever set it, and an `excludeClearinghouse`
    ///      ends the interest of its Clearinghouse until an admin call returns it; the plan
    ///      prints a warning for each. A vault flagged `asyncRedeem` that `env.json` declares
    ///      with `sellShares: false` stops the run: the facility rejects that mode for it. An
    ///      `enableAsset` reserves the
    ///      next yield domain of its vault, which a queued `decreaseNextYield` holds: such a
    ///      holder stops the run instead of being cancelled, since its values come from an
    ///      args file (`_isImperative`).
    ///
    ///      A run that cancels at least one pending action holds the cancellations only: the
    ///      plan output lists the replacements, and they are queued by the next run once the
    ///      cancellations have landed. A cancellation of an action that executed in between
    ///      reverts with `ITimelockBatchQueue_ActionAlreadyExecuted` and fails the batch; the
    ///      next run plans from the resulting state.
    ///
    ///      A pending action that carries a planned change is executed in a dry run at the time
    ///      its delay elapses. It is cancelled when the dry run reverts with
    ///      `ConfigStateChanged`, for instance after the admin role changed the same field
    ///      directly, and left alone otherwise; the listing of the queue names another error.
    ///
    ///      The heart beat validation is skipped: the batch queues and cancels, and the
    ///      facility keeps its configuration until a queued action executes.
    ///
    ///      Reverts if:
    ///      - The args file is not empty.
    ///      - The contracts of the stack are not bound to each other.
    ///      - The configuration policy or the config timelock is not active in the Kernel or
    ///        is disabled, or the launch bindings do not hold.
    ///      - The batch owner does not hold `yrf_admin`.
    ///      - The desired state is malformed (see `YieldRepurchaseFacilityV2ConfigLib`).
    ///      - A field that only the admin role changes differs from `env.json`.
    ///      - A live vault, or a Clearinghouse of the CHREG registry, is not declared in
    ///        `env.json`, or a declared Clearinghouse is not in the registry.
    ///      - A vault flagged `asyncRedeem` on the facility is declared with
    ///        `sellShares: false`.
    ///      - The configuration policy rejects a planned change.
    ///      - An unexpired `decreaseNextYield` action holds a key of a planned change.
    ///      - A pending action holds a needed key with another value, has expired, or is
    ///        stale, and the batch owner is neither its proposer nor an `emergency` holder.
    /// @param useDaoMS_ Whether to use the DAO MS as the owner.
    /// @param argsFile_ Path to the arguments file (unused, must be empty).
    /// @param ledgerDerivationPath_ Derivation path for Ledger signing (if applicable).
    function reconcile(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _validateArgsFileEmpty(argsFile_);
        // The batch touches only the queue of the config timelock
        _skipHeartbeatValidation = true;

        Stack memory stack = _stack();
        YieldRepurchaseFacilityV2ConfigLib.DesiredConfig
            memory desired = YieldRepurchaseFacilityV2ConfigLib.desiredConfig(env, chain);
        _rememberDesired(stack, desired);

        console2.log(
            "\n=== Reconcile the YieldRepurchaseFacilityV2 through its config timelock ==="
        );
        console2.log("YieldRepurchaseFacilityV2:", stack.facility);
        console2.log("YieldRepurchaseFacilityV2Config:", stack.config);
        console2.log("YieldRepurchaseFacilityV2ConfigTimelock:", stack.timelock);

        _requireQueueable(stack);

        _logLive(stack);
        _logDesired(desired);

        _requireAdminFieldsMatch(stack, desired);
        _requireLiveDeclared(stack, desired);

        console2.log("\n--- Plan ---");
        _planParameters(stack, desired.parameters);
        for (uint256 i = 0; i < desired.assets.length; ++i) {
            _planAsset(stack, desired.assets[i]);
        }
        for (uint256 i = 0; i < desired.clearinghouses.length; ++i) {
            _planClearinghouse(stack, desired.clearinghouses[i]);
        }
        _logFieldsReconciledElsewhere(stack, desired.parameters);

        _reconcileQueue(
            IConfigTimelockBatchQueue(stack.timelock),
            stack.kernel,
            "reconcile",
            "No change needed: the fields the config timelock governs match env.json. This describes the facility state only; the unresolved queued actions are listed below."
        );

        proposeBatch();
    }

    /// @notice Queues a correction that lowers the stored next yield of one asset (DAO MS as
    ///         `yrf_admin`).
    /// @dev Args file:
    ///      `{"functions": [{"name": "queueDecreaseNextYield", "args": {"asset": "sUSDS",
    ///      "expectedNextYield": "1000000000000000000000", "newNextYield": "0"}}]}`, with the
    ///      asset named as under `assets` in `env.json` and both values in reserve units. The
    ///      stored next yield has to equal `expectedNextYield` when the action is queued and
    ///      when it executes: a weekly reset that replaces the stored value in between makes
    ///      the action stale, and it then holds the next yield domain of the vault until it is
    ///      cancelled. A run with an unexpired pending action that carries the same correction
    ///      adds nothing.
    ///
    ///      The heart beat validation is skipped: the batch queues, and the facility keeps its
    ///      stored next yield until the action executes.
    ///
    ///      Reverts if:
    ///      - The contracts of the stack are not bound to each other.
    ///      - The configuration policy or the config timelock is not active in the Kernel or
    ///        is disabled, or the launch bindings do not hold.
    ///      - The batch owner does not hold `yrf_admin`.
    ///      - The args name an asset that `env.json` does not declare.
    ///      - The configuration policy rejects the correction (`validateDecreaseNextYield`).
    ///      - Another unresolved action holds the next yield domain of the vault: a pending
    ///        `enableAsset`, or a `decreaseNextYield` with other values or one that expired.
    /// @param useDaoMS_ Whether to use the DAO MS as the owner.
    /// @param argsFile_ Path to the arguments file (must contain
    ///        "queueDecreaseNextYield.asset", ".expectedNextYield" and ".newNextYield").
    /// @param ledgerDerivationPath_ Derivation path for Ledger signing (if applicable).
    function queueDecreaseNextYield(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        // The batch touches only the queue of the config timelock
        _skipHeartbeatValidation = true;

        Stack memory stack = _stack();
        (
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset[] memory assets,

        ) = YieldRepurchaseFacilityV2ConfigLib.desiredAssets(env, chain);
        _rememberAssets(assets);

        string memory assetName = _readBatchArgString("queueDecreaseNextYield", "asset");
        uint256 expected = _readBatchArgUint256("queueDecreaseNextYield", "expectedNextYield");
        uint256 newValue = _readBatchArgUint256("queueDecreaseNextYield", "newNextYield");
        (
            bool declared,
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset
        ) = YieldRepurchaseFacilityV2ConfigLib.findAssetByName(assets, assetName);
        require(
            declared,
            _fail(
                string.concat(
                    "the args name the asset ",
                    assetName,
                    ", which env.json does not declare under olympus.config.YieldRepurchaseFacilityV2.assets"
                )
            )
        );

        console2.log("\n=== Queue a next yield correction through the config timelock ===");
        console2.log("Asset:", _vaultLabel(asset.vault));
        console2.log("Expected stored next yield:", expected);
        console2.log("New next yield:            ", newValue);

        _requireQueueable(stack);

        console2.log("\n--- Plan ---");
        // Surface the validation of the configuration policy before queueing
        IYieldRepurchaseFacilityV2Config(stack.config).validateDecreaseNextYield(
            asset.vault,
            expected,
            newValue
        );
        _addPlanned(
            string.concat(
                "decreaseNextYield(",
                asset.name,
                ", ",
                vm.toString(expected),
                ", ",
                vm.toString(newValue),
                ")"
            ),
            _configCall(
                stack.config,
                IYieldRepurchaseFacilityV2Config.decreaseNextYield.selector,
                abi.encode(asset.vault, expected, newValue)
            ),
            abi.encodeCall(
                IYieldRepurchaseFacilityV2ConfigTimelock.queueDecreaseNextYield,
                (asset.vault, expected, newValue)
            ),
            _singleKey(
                _entityKey(
                    stack,
                    IYieldRepurchaseFacilityV2ConfigTimelock(stack.timelock).NEXT_YIELD_DOMAIN(),
                    asset.vault
                )
            )
        );
        console2.log(
            "  A weekly reset that replaces the stored next yield before the execution makes the action stale; it then holds the next yield domain of the vault until it is cancelled."
        );

        _queueImperative(
            IConfigTimelockBatchQueue(stack.timelock),
            "the next yield domain of the vault"
        );

        proposeBatch();
    }

    /// @notice Queues the exclusion of one Clearinghouse that the CHREG registry does not hold
    ///         yet (DAO MS as `yrf_admin`).
    /// @dev Args file:
    ///      `{"functions": [{"name": "queueExcludeClearinghouse", "args": {"clearinghouse":
    ///      "0x0000000000000000000000000000000000000000"}}]}`. The facility counts a
    ///      Clearinghouse that names the reserve of a registered vault from the first weekly
    ///      reset after its activation in the registry; an exclusion that executes before
    ///      that activation is in place at that reset. `reconcile` works on the Clearinghouses
    ///      of the registry and stops on a declared one outside it, so this exclusion is
    ///      queued from the args file. Once the registry holds the Clearinghouse, declare it
    ///      as `excluded` in `env.json`. A run with an unexpired pending action that carries
    ///      the same exclusion adds nothing.
    ///
    ///      The heart beat validation is skipped: the batch queues, and the facility keeps
    ///      its statuses until the action executes.
    ///
    ///      Reverts if:
    ///      - The contracts of the stack are not bound to each other.
    ///      - The configuration policy or the config timelock is not active in the Kernel or
    ///        is disabled, or the launch bindings do not hold.
    ///      - The batch owner does not hold `yrf_admin`.
    ///      - The Clearinghouse is in the CHREG registry: its exclusion is declared in
    ///        `env.json`.
    ///      - The configuration policy rejects the exclusion (`validateExcludeClearinghouse`):
    ///        the address is zero, or the Clearinghouse is excluded.
    ///      - An expired action holds the status domain of the Clearinghouse.
    /// @param useDaoMS_ Whether to use the DAO MS as the owner.
    /// @param argsFile_ Path to the arguments file (must contain
    ///        "queueExcludeClearinghouse.clearinghouse").
    /// @param ledgerDerivationPath_ Derivation path for Ledger signing (if applicable).
    function queueExcludeClearinghouse(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        // The batch touches only the queue of the config timelock
        _skipHeartbeatValidation = true;

        Stack memory stack = _stack();
        address clearinghouse = _readBatchArgAddress("queueExcludeClearinghouse", "clearinghouse");

        console2.log(
            "\n=== Queue the exclusion of a Clearinghouse through the config timelock ==="
        );
        console2.log("Clearinghouse:", clearinghouse);

        _requireQueueable(stack);

        CHREGv1 chreg = CHREGv1(IYieldRepurchaseFacilityV2View(stack.facility).context().chreg);
        uint256 registryCount = chreg.registryCount();
        for (uint256 i = 0; i < registryCount; ++i) {
            require(
                chreg.registry(i) != clearinghouse,
                _fail(
                    string.concat(
                        "the Clearinghouse ",
                        vm.toString(clearinghouse),
                        " is in the CHREG registry; declare it as excluded under olympus.config.YieldRepurchaseFacilityV2.clearinghouses and run reconcile"
                    )
                )
            );
        }

        console2.log("\n--- Plan ---");
        _planExclusion(
            stack,
            IYieldRepurchaseFacilityV2Config(stack.config),
            IYieldRepurchaseFacilityV2ConfigTimelock(stack.timelock),
            clearinghouse
        );
        console2.log(
            "  The CHREG registry does not hold the Clearinghouse. Once it does, declare it as excluded in env.json: reconcile stops on a registry Clearinghouse that env.json does not declare."
        );

        _queueImperative(
            IConfigTimelockBatchQueue(stack.timelock),
            "the status domain of the Clearinghouse"
        );

        proposeBatch();
    }

    /// @notice Executes the queued actions whose delay has elapsed, whose window has not closed
    ///         and whose execution succeeds in a dry run: every such action, or only the
    ///         listed ones when the args file names them. Anyone may run it.
    /// @dev Args file (optional):
    ///      `{"functions": [{"name": "executeReadyActions", "args": {"actionIds": [1]}}]}`
    ///      restricts the run to the listed ids. An action that does not exist, is executed or
    ///      cancelled, is not ready, has expired, or would revert (for instance with
    ///      `ConfigStateChanged` after the guarded field moved, or `NotEnabled` while a policy
    ///      is disabled) is reported with the reason and left out; an expired or stale action
    ///      keeps its keys until it is cancelled. The execution does not require the facility
    ///      enabled: its configuration setters apply while it is disabled.
    ///
    ///      The heart beat is validated after the batch: an executed action changes the
    ///      configuration the facility reads at its next beat.
    /// @param useDaoMS_ Whether to use the DAO MS as the owner; any owner may execute.
    /// @param argsFile_ Path to the arguments file (optional; may carry
    ///        "executeReadyActions.actionIds").
    /// @param ledgerDerivationPath_ Derivation path for Ledger signing (if applicable).
    function executeReadyActions(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        Stack memory stack = _stack();
        _planExecuteReady(
            IConfigTimelockBatchQueue(stack.timelock),
            TIMELOCK_NAME,
            "executeReadyActions"
        );
        proposeBatch();
    }

    /// @notice Cancels one queued action, with the proposer of the action as owner (the DAO MS
    ///         for the actions it queued) or an `emergency` holder.
    /// @dev Args file: `{"functions": [{"name": "cancelQueuedAction", "args": {"actionId": 1}}]}`.
    ///      A cancellation is available while the timelock is disabled, and before, within and
    ///      after the execution window of the action. The heart beat validation is skipped: a
    ///      cancellation changes nothing that a heart beat reads.
    ///
    ///      Reverts if:
    ///      - The timelock is not active in the Kernel.
    ///      - The action does not exist, or is already executed or cancelled.
    ///      - The batch owner is neither the proposer of the action nor an `emergency` holder;
    ///        the message names the proposer and `cancelQueuedActionEmergency`.
    /// @param useDaoMS_ Whether to use the DAO MS as the owner.
    /// @param argsFile_ Path to the arguments file (must contain "cancelQueuedAction.actionId").
    /// @param ledgerDerivationPath_ Derivation path for Ledger signing (if applicable).
    function cancelQueuedAction(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external override setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _planCancel("cancelQueuedAction");
        proposeBatch();
    }

    /// @notice Cancels one queued action with the Emergency MS as owner.
    /// @dev Same behaviour and args file as `cancelQueuedAction`, under the function name
    ///      `cancelQueuedActionEmergency`.
    /// @param useDaoMS_ Ignored; the owner is the Emergency MS.
    /// @param argsFile_ Path to the arguments file (must contain
    ///        "cancelQueuedActionEmergency.actionId").
    /// @param ledgerDerivationPath_ Derivation path for Ledger signing (if applicable).
    function cancelQueuedActionEmergency(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external override setUpWithEmergencyMS(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _planCancel("cancelQueuedActionEmergency");
        proposeBatch();
    }

    /// @inheritdoc TimelockBatchScript
    function _timelockKey() internal pure override returns (string memory) {
        return TIMELOCK_KEY;
    }

    // =========== PRECONDITIONS =========== //

    /// @notice Reverts unless a `queue*` call from the batch owner would pass the gates of the
    ///         config timelock: both policies active in the Kernel and enabled, the caller
    ///         holding `yrf_admin`, and the timelock named as the config operator.
    function _requireQueueable(Stack memory stack_) internal view {
        _requireLaunchBindings(stack_);
        _requireControlPlaneEnabled(stack_);
        require(
            _roles(stack_.kernel).hasRole(_owner, YRF_ADMIN_ROLE),
            _fail(
                "the batch owner does not hold yrf_admin, the only role the queue of the config timelock accepts (the admin role does not queue); on mainnet the DAO MS receives yrf_admin from the launch proposal"
            )
        );
    }

    /// @notice Reverts when a field that only the admin role changes differs from `env.json`.
    /// @dev Covers the grace periods (`setGracePeriod`), the backing vault
    ///      (`setBackingVault`), the Clearinghouse interest calculator
    ///      (`setClearinghouseCalculator` of the facility), the registration (`addAsset`), the
    ///      Clearinghouse yield cap (`setClearinghouseYieldCap`) and the weekly yield cap
    ///      (`setWeeklyYieldCap`) of an asset, the inclusion of a Clearinghouse to a reserve
    ///      (`includeClearinghouse`), its return to the default status (`resetClearinghouse`)
    ///      and a decrease of its offset (`setClearinghouseOffset`).
    ///
    ///      A Clearinghouse declared as `excluded` passes whatever its status on the facility:
    ///      the exclusion is planned through the timelock. One declared as `default` or
    ///      `included` has to carry that status on the facility, an included one with the
    ///      declared reserve.
    function _requireAdminFieldsMatch(
        Stack memory stack_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredConfig memory desired_
    ) internal view {
        IYieldRepurchaseFacilityV2View facility = IYieldRepurchaseFacilityV2View(stack_.facility);

        _requireAdminUint(
            "the grace period of the facility",
            IGracePeriod(stack_.facility).gracePeriod(),
            desired_.parameters.gracePeriod,
            "gracePeriod"
        );
        _requireAdminUint(
            "the grace period of the configuration policy",
            IGracePeriod(stack_.config).gracePeriod(),
            desired_.parameters.gracePeriod,
            "gracePeriod"
        );
        _requireAdminUint(
            "the grace period of the config timelock",
            IGracePeriod(stack_.timelock).gracePeriod(),
            desired_.parameters.gracePeriod,
            "gracePeriod"
        );

        address liveBackingVault = facility.backingVault();
        require(
            liveBackingVault == desired_.backingVault,
            _adminMismatch(
                string.concat(
                    "the backing vault of the facility is ",
                    _vaultLabel(liveBackingVault),
                    ", while env.json declares ",
                    _vaultLabel(desired_.backingVault)
                ),
                "backingVault"
            )
        );

        _requireCalculatorMatches(facility);

        for (uint256 i = 0; i < desired_.assets.length; ++i) {
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset = desired_.assets[i];
            require(
                _isRegistered(facility, asset.vault),
                _adminMismatch(
                    string.concat(
                        "the asset ",
                        _vaultLabel(asset.vault),
                        " is declared in env.json but is not registered on the facility (addAsset; after a replaceAsset, declare the vault that took its place)"
                    ),
                    string.concat("assets.", asset.name)
                )
            );
            IYieldRepurchaseFacilityV2.ReserveAsset memory live = facility.getAssetConfig(
                asset.vault
            );
            _requireAdminUint(
                string.concat(
                    "the Clearinghouse yield cap of the asset ",
                    _vaultLabel(asset.vault),
                    " (setClearinghouseYieldCap)"
                ),
                live.clearinghouseYieldCap,
                asset.clearinghouseYieldCap,
                string.concat("assets.", asset.name, ".clearinghouseYieldCap")
            );
            _requireAdminUint(
                string.concat(
                    "the weekly yield cap of the asset ",
                    _vaultLabel(asset.vault),
                    " (setWeeklyYieldCap)"
                ),
                live.weeklyYieldCap,
                asset.weeklyYieldCap,
                string.concat("assets.", asset.name, ".weeklyYieldCap")
            );
        }

        for (uint256 i = 0; i < desired_.clearinghouses.length; ++i) {
            YieldRepurchaseFacilityV2ConfigLib.DesiredClearinghouse memory entry = desired_
                .clearinghouses[i];
            (
                IYieldRepurchaseFacilityV2.ClearinghouseStatus liveStatus,
                address liveReserve
            ) = facility.clearinghouseStatus(entry.clearinghouse);
            // An exclusion is planned through the timelock; the two other statuses are set by
            // admin calls
            require(
                entry.status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded ||
                    (entry.status == liveStatus && entry.reserve == liveReserve),
                _adminMismatch(
                    string.concat(
                        "the Clearinghouse ",
                        vm.toString(entry.clearinghouse),
                        " is declared as ",
                        _declaredStatusLabel(entry),
                        ", while its status on the facility is ",
                        _statusLabel(liveStatus, liveReserve),
                        entry.status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included
                            ? " (includeClearinghouse)"
                            : " (resetClearinghouse)"
                    ),
                    string.concat("clearinghouses[", vm.toString(i), "].status")
                )
            );
            uint256 liveOffset = facility.clearinghouseOffset(entry.clearinghouse);
            require(
                entry.offset >= liveOffset,
                _adminMismatch(
                    string.concat(
                        "the offset of the Clearinghouse ",
                        vm.toString(entry.clearinghouse),
                        " is ",
                        vm.toString(liveOffset),
                        ", while env.json declares the lower value ",
                        vm.toString(entry.offset),
                        " (setClearinghouseOffset)"
                    ),
                    string.concat("clearinghouses[", vm.toString(i), "].offset")
                )
            );
        }
    }

    /// @notice Reverts unless the facility names the Clearinghouse interest calculator that
    ///         `env.json` records, or neither names one.
    /// @dev A facility without a calculator credits no Clearinghouse interest; `env.json` then
    ///      records the zero address or has no key for the calculator.
    function _requireCalculatorMatches(IYieldRepurchaseFacilityV2View facility_) internal view {
        address live = facility_.clearinghouseCalculator();
        address recorded = _envAddress(CLEARINGHOUSE_CALCULATOR_KEY);
        require(
            live == recorded,
            _fail(
                string.concat(
                    "the Clearinghouse interest calculator of the facility is ",
                    vm.toString(live),
                    ", while env.json records ",
                    vm.toString(recorded),
                    "; only the admin role changes this field (an OCG proposal on mainnet), so the run stops: replace it through a proposal (setClearinghouseCalculator of the facility), or align ",
                    CLEARINGHOUSE_CALCULATOR_KEY,
                    " with the chain"
                )
            )
        );
    }

    function _requireAdminUint(
        string memory subject_,
        uint256 live_,
        uint256 desired_,
        string memory key_
    ) internal pure {
        require(
            live_ == desired_,
            _adminMismatch(
                string.concat(
                    subject_,
                    " is ",
                    vm.toString(live_),
                    ", while env.json declares ",
                    vm.toString(desired_)
                ),
                key_
            )
        );
    }

    /// @notice Words the failure of a field that only the admin role changes.
    function _adminMismatch(
        string memory difference_,
        string memory key_
    ) internal pure returns (string memory message) {
        return
            _fail(
                string.concat(
                    difference_,
                    "; only the admin role changes this field (an OCG proposal on mainnet), so the run stops: change the chain through a proposal, or align olympus.config.YieldRepurchaseFacilityV2.",
                    key_,
                    " with the chain"
                )
            );
    }

    /// @notice Reverts when the live state holds something `env.json` does not declare: a
    ///         registered vault, or a Clearinghouse of the CHREG registry. Nothing is derived
    ///         from an absence, so the declaration must name every live vault and every
    ///         registry Clearinghouse.
    function _requireLiveDeclared(
        Stack memory stack_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredConfig memory desired_
    ) internal view {
        IYieldRepurchaseFacilityV2View facility = IYieldRepurchaseFacilityV2View(stack_.facility);

        address[] memory vaults = facility.getVaults();
        for (uint256 i = 0; i < vaults.length; ++i) {
            (bool declared, ) = YieldRepurchaseFacilityV2ConfigLib.findAsset(
                desired_.assets,
                vaults[i]
            );
            require(
                declared,
                _fail(
                    string.concat(
                        "the registered vault ",
                        vm.toString(vaults[i]),
                        " is not declared in env.json; declare it under olympus.config.YieldRepurchaseFacilityV2.assets with its token under external.tokens (enabled: false queues its disable; a removal is an admin call; a vault that replaceAsset put in place takes the entry of the vault it replaced)"
                    )
                )
            );
        }

        CHREGv1 chreg = CHREGv1(facility.context().chreg);
        uint256 registryCount = chreg.registryCount();
        for (uint256 i = 0; i < registryCount; ++i) {
            address clearinghouse = chreg.registry(i);
            (bool declared, ) = YieldRepurchaseFacilityV2ConfigLib.findClearinghouse(
                desired_.clearinghouses,
                clearinghouse
            );
            require(
                declared,
                _fail(
                    string.concat(
                        "the Clearinghouse ",
                        vm.toString(clearinghouse),
                        " of the CHREG registry is not declared in env.json; declare it under olympus.config.YieldRepurchaseFacilityV2.clearinghouses with its status and offset"
                    )
                )
            );
        }
        // No declared address repeats, so equal lengths with every registry entry declared
        // leave no declared Clearinghouse outside the registry
        require(
            desired_.clearinghouses.length == registryCount,
            _fail(
                string.concat(
                    "env.json declares ",
                    vm.toString(desired_.clearinghouses.length),
                    " Clearinghouses, while the CHREG registry holds ",
                    vm.toString(registryCount),
                    "; olympus.config.YieldRepurchaseFacilityV2.clearinghouses must list exactly the registry (a Clearinghouse that the registry does not hold yet is excluded with queueExcludeClearinghouse and declared once the registry holds it)"
                )
            )
        );
    }

    function _isRegistered(
        IYieldRepurchaseFacilityV2View facility_,
        address vault_
    ) internal view returns (bool registered) {
        address[] memory vaults = facility_.getVaults();
        for (uint256 i = 0; i < vaults.length; ++i) {
            if (vaults[i] == vault_) return true;
        }
        return false;
    }

    // =========== PLANNING =========== //

    function _planParameters(
        Stack memory stack_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredParameters memory desired_
    ) internal {
        IYieldRepurchaseFacilityV2View facility = IYieldRepurchaseFacilityV2View(stack_.facility);
        IYieldRepurchaseFacilityV2Config config = IYieldRepurchaseFacilityV2Config(stack_.config);
        IYieldRepurchaseFacilityV2ConfigTimelock timelock = IYieldRepurchaseFacilityV2ConfigTimelock(
                stack_.timelock
            );

        uint256 liveDiscount = facility.initialDiscount();
        if (liveDiscount == desired_.initialDiscount) {
            console2.log("\nInitial discount: matches env.json.");
        } else {
            console2.log(
                "\nInitial discount: live",
                liveDiscount,
                "desired",
                desired_.initialDiscount
            );
            // Surface the validation of the configuration policy before queueing
            config.validateSetInitialDiscount(desired_.initialDiscount);
            _addPlanned(
                string.concat("setInitialDiscount(", vm.toString(desired_.initialDiscount), ")"),
                _configCall(
                    stack_.config,
                    IYieldRepurchaseFacilityV2Config.setInitialDiscount.selector,
                    abi.encode(desired_.initialDiscount)
                ),
                abi.encodeCall(
                    IYieldRepurchaseFacilityV2ConfigTimelock.queueSetInitialDiscount,
                    (desired_.initialDiscount)
                ),
                _singleKey(_globalKey(stack_, timelock.INITIAL_DISCOUNT_DOMAIN()))
            );
        }

        uint256 livePremium = facility.maxPricePremium();
        if (livePremium == desired_.maxPricePremium) {
            console2.log("Max price premium: matches env.json.");
        } else {
            console2.log(
                "Max price premium: live",
                livePremium,
                "desired",
                desired_.maxPricePremium
            );
            config.validateSetMaxPricePremium(desired_.maxPricePremium);
            _addPlanned(
                string.concat("setMaxPricePremium(", vm.toString(desired_.maxPricePremium), ")"),
                _configCall(
                    stack_.config,
                    IYieldRepurchaseFacilityV2Config.setMaxPricePremium.selector,
                    abi.encode(desired_.maxPricePremium)
                ),
                abi.encodeCall(
                    IYieldRepurchaseFacilityV2ConfigTimelock.queueSetMaxPricePremium,
                    (desired_.maxPricePremium)
                ),
                _singleKey(_globalKey(stack_, timelock.MAX_PRICE_PREMIUM_DOMAIN()))
            );
        }
    }

    /// @notice Plans the enabled state, the sell-shares mode and the yield buyback share of one
    ///         asset, each as its own action.
    function _planAsset(
        Stack memory stack_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset_
    ) internal {
        IYieldRepurchaseFacilityV2.ReserveAsset memory live = IYieldRepurchaseFacilityV2View(
            stack_.facility
        ).getAssetConfig(asset_.vault);
        console2.log(string.concat("\nAsset ", _vaultLabel(asset_.vault)));

        if (
            live.isAssetEnabled == asset_.enabled &&
            live.sellShares == asset_.sellShares &&
            live.yieldBuybackShare == asset_.yieldBuybackShare
        ) {
            console2.log("  Matches env.json. Nothing to do.");
            return;
        }
        if (live.isAssetEnabled != asset_.enabled) _planAssetStatus(stack_, asset_);
        if (live.sellShares != asset_.sellShares) _planSellShares(stack_, asset_, live.asyncRedeem);
        if (live.yieldBuybackShare != asset_.yieldBuybackShare) {
            console2.log(
                "  Yield buyback share: live",
                live.yieldBuybackShare,
                "desired",
                asset_.yieldBuybackShare
            );
            IYieldRepurchaseFacilityV2Config(stack_.config).validateSetYieldBuybackShare(
                asset_.vault,
                asset_.yieldBuybackShare
            );
            _addPlanned(
                string.concat(
                    "setYieldBuybackShare(",
                    asset_.name,
                    ", ",
                    vm.toString(asset_.yieldBuybackShare),
                    ")"
                ),
                _configCall(
                    stack_.config,
                    IYieldRepurchaseFacilityV2Config.setYieldBuybackShare.selector,
                    abi.encode(asset_.vault, asset_.yieldBuybackShare)
                ),
                abi.encodeCall(
                    IYieldRepurchaseFacilityV2ConfigTimelock.queueSetYieldBuybackShare,
                    (asset_.vault, asset_.yieldBuybackShare)
                ),
                _singleKey(
                    _entityKey(
                        stack_,
                        IYieldRepurchaseFacilityV2ConfigTimelock(stack_.timelock)
                            .YIELD_BUYBACK_SHARE_DOMAIN(),
                        asset_.vault
                    )
                )
            );
        }
    }

    /// @notice Plans the `enableAsset` or the `disableAsset` of one asset, with the warning of
    ///         what the call does beyond the flag.
    function _planAssetStatus(
        Stack memory stack_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset_
    ) internal {
        IYieldRepurchaseFacilityV2Config config = IYieldRepurchaseFacilityV2Config(stack_.config);
        IYieldRepurchaseFacilityV2ConfigTimelock timelock = IYieldRepurchaseFacilityV2ConfigTimelock(
                stack_.timelock
            );
        bytes32 statusKey = _entityKey(stack_, timelock.ASSET_STATUS_DOMAIN(), asset_.vault);

        if (asset_.enabled) {
            console2.log("  Disabled on the facility, declared with enabled: true.");
            console2.log(
                "  WARNING: enableAsset zeroes the stored next yield and the unfunded carry of the vault and refreshes its yield snapshots; the yield projection resumes at the following weekly reset."
            );
            config.validateEnableAsset(asset_.vault);
            // enableAsset reserves the status domain and the next yield domain of its vault
            bytes32[] memory keys = new bytes32[](2);
            keys[0] = statusKey;
            keys[1] = _entityKey(stack_, timelock.NEXT_YIELD_DOMAIN(), asset_.vault);
            _addPlanned(
                string.concat("enableAsset(", asset_.name, ")"),
                _configCall(
                    stack_.config,
                    IYieldRepurchaseFacilityV2Config.enableAsset.selector,
                    abi.encode(asset_.vault)
                ),
                abi.encodeCall(
                    IYieldRepurchaseFacilityV2ConfigTimelock.queueEnableAsset,
                    (asset_.vault)
                ),
                keys
            );
            return;
        }

        console2.log("  Enabled on the facility, declared with enabled: false.");
        console2.log(
            "  WARNING: disableAsset closes the live bond market of the vault on a best-effort basis and stops its weekly and daily cycles; its buyback pool and accounting stay in place, and no Clearinghouse interest is credited to the vault while it is disabled."
        );
        config.validateDisableAsset(asset_.vault);
        _addPlanned(
            string.concat("disableAsset(", asset_.name, ")"),
            _configCall(
                stack_.config,
                IYieldRepurchaseFacilityV2Config.disableAsset.selector,
                abi.encode(asset_.vault)
            ),
            abi.encodeCall(
                IYieldRepurchaseFacilityV2ConfigTimelock.queueDisableAsset,
                (asset_.vault)
            ),
            _singleKey(statusKey)
        );
    }

    /// @notice Plans the `setSellShares` of one asset whose mode on the facility is not the
    ///         declared one, with the warnings of what the call does beyond the flag.
    /// @dev Reverts if the asset is flagged `asyncRedeem` on the facility and declared with
    ///      `sellShares: false`: the facility rejects the reserve mode for such an asset
    ///      (`IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares`).
    /// @param asyncRedeem_ The `asyncRedeem` flag of the asset on the facility.
    function _planSellShares(
        Stack memory stack_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset_,
        bool asyncRedeem_
    ) internal {
        console2.log(
            asset_.sellShares
                ? "  Pays out the reserve on the facility, declared with sellShares: true."
                : "  Sells its shares on the facility, declared with sellShares: false."
        );
        require(
            asset_.sellShares || !asyncRedeem_,
            _fail(
                string.concat(
                    "the asset ",
                    _vaultLabel(asset_.vault),
                    " is flagged asyncRedeem on the facility and sells its shares, while env.json declares it with sellShares: false; the facility rejects paying out the reserve for an asset with that flag (IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares), so nothing can be queued: declare olympus.config.YieldRepurchaseFacilityV2.assets.",
                    asset_.name,
                    ".sellShares: true. The reserve mode can be restored only for a vault that redeems synchronously again, after the admin role has lowered the flag with refreshAsyncRedeem (an OCG proposal on mainnet)"
                )
            )
        );
        console2.log(
            "  WARNING: the queued change overrides the mode the facility has now, whoever set it. If the admin role set that mode on purpose (a direct setSellShares, an OCG proposal on mainnet), do not queue the change: declare the live mode in env.json and run again."
        );
        console2.log(
            "  WARNING: setSellShares closes the live bond market of the vault on a best-effort basis, and a market that the auctioneer does not close cannot be purchased; the next daily cycle opens a market under the new mode."
        );
        if (!asset_.sellShares)
            console2.log(
                "  WARNING: with sellShares: false the daily cycles redeem the held shares, so the redeem of the vault has to work: while it reverts, the markets of the vault sell only the reserve the facility holds."
            );
        // Surface the validation of the configuration policy before queueing
        IYieldRepurchaseFacilityV2Config(stack_.config).validateSetSellShares(
            asset_.vault,
            asset_.sellShares
        );
        _addPlanned(
            string.concat(
                "setSellShares(",
                asset_.name,
                ", ",
                asset_.sellShares ? "true" : "false",
                ")"
            ),
            _configCall(
                stack_.config,
                IYieldRepurchaseFacilityV2Config.setSellShares.selector,
                abi.encode(asset_.vault, asset_.sellShares)
            ),
            abi.encodeCall(
                IYieldRepurchaseFacilityV2ConfigTimelock.queueSetSellShares,
                (asset_.vault, asset_.sellShares)
            ),
            _singleKey(
                _entityKey(
                    stack_,
                    IYieldRepurchaseFacilityV2ConfigTimelock(stack_.timelock).SELL_SHARES_DOMAIN(),
                    asset_.vault
                )
            )
        );
    }

    /// @notice Plans the exclusion and the offset increase of one Clearinghouse, each as its
    ///         own action. An inclusion, a return to the default status and an offset decrease
    ///         are admin calls, which `_requireAdminFieldsMatch` rejects before the plan.
    function _planClearinghouse(
        Stack memory stack_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredClearinghouse memory entry_
    ) internal {
        IYieldRepurchaseFacilityV2View facility = IYieldRepurchaseFacilityV2View(stack_.facility);
        address clearinghouse = entry_.clearinghouse;
        (IYieldRepurchaseFacilityV2.ClearinghouseStatus liveStatus, address liveReserve) = facility
            .clearinghouseStatus(clearinghouse);
        uint256 liveOffset = facility.clearinghouseOffset(clearinghouse);
        console2.log("\nClearinghouse", clearinghouse);

        // `_requireAdminFieldsMatch` leaves one difference of the status: a declared exclusion
        if (liveStatus == entry_.status && liveOffset == entry_.offset) {
            console2.log("  Matches env.json. Nothing to do.");
            return;
        }
        if (liveStatus != entry_.status) {
            console2.log(
                string.concat(
                    "  Status: ",
                    _statusLabel(liveStatus, liveReserve),
                    " on the facility, declared as excluded."
                )
            );
            console2.log(
                "  WARNING: the weekly resets that follow the execution of excludeClearinghouse credit no interest of the Clearinghouse; returning it to the default status or including it again is an admin call."
            );
            _planExclusion(
                stack_,
                IYieldRepurchaseFacilityV2Config(stack_.config),
                IYieldRepurchaseFacilityV2ConfigTimelock(stack_.timelock),
                clearinghouse
            );
        }
        if (entry_.offset > liveOffset)
            _planOffsetIncrease(stack_, clearinghouse, liveOffset, entry_.offset);
    }

    /// @notice Plans the increase of the offset of one Clearinghouse to the declared value,
    ///         after the validation of the configuration policy for it.
    /// @param liveOffset_ The offset on the facility, in the units of the receivables.
    /// @param desiredOffset_ The declared offset, above `liveOffset_`.
    function _planOffsetIncrease(
        Stack memory stack_,
        address clearinghouse_,
        uint256 liveOffset_,
        uint256 desiredOffset_
    ) internal {
        // desired offset - live offset -> the amount to add, in the units of the receivables
        uint256 additional = desiredOffset_ - liveOffset_;
        console2.log("  Offset: live", liveOffset_, "desired", desiredOffset_);
        // Surface the validation of the configuration policy before queueing
        IYieldRepurchaseFacilityV2Config(stack_.config).validateIncreaseClearinghouseOffset(
            clearinghouse_,
            additional
        );
        _addPlanned(
            string.concat(
                "increaseClearinghouseOffset(",
                vm.toString(clearinghouse_),
                ", ",
                vm.toString(additional),
                ")"
            ),
            _configCall(
                stack_.config,
                IYieldRepurchaseFacilityV2Config.increaseClearinghouseOffset.selector,
                abi.encode(clearinghouse_, additional)
            ),
            abi.encodeCall(
                IYieldRepurchaseFacilityV2ConfigTimelock.queueIncreaseClearinghouseOffset,
                (clearinghouse_, additional)
            ),
            _singleKey(
                _entityKey(
                    stack_,
                    IYieldRepurchaseFacilityV2ConfigTimelock(stack_.timelock)
                        .CLEARINGHOUSE_OFFSET_DOMAIN(),
                    clearinghouse_
                )
            )
        );
    }

    /// @notice Plans the exclusion of one Clearinghouse, after the validation of the
    ///         configuration policy for it.
    function _planExclusion(
        Stack memory stack_,
        IYieldRepurchaseFacilityV2Config config_,
        IYieldRepurchaseFacilityV2ConfigTimelock timelock_,
        address clearinghouse_
    ) internal {
        // Surface the validation of the configuration policy before queueing
        config_.validateExcludeClearinghouse(clearinghouse_);
        _addPlanned(
            string.concat("excludeClearinghouse(", vm.toString(clearinghouse_), ")"),
            _configCall(
                stack_.config,
                IYieldRepurchaseFacilityV2Config.excludeClearinghouse.selector,
                abi.encode(clearinghouse_)
            ),
            abi.encodeCall(
                IYieldRepurchaseFacilityV2ConfigTimelock.queueExcludeClearinghouse,
                (clearinghouse_)
            ),
            _singleKey(_entityKey(stack_, timelock_.CLEARINGHOUSE_STATUS_DOMAIN(), clearinghouse_))
        );
    }

    /// @notice Queues the one imperative change of the plan, unless an unexpired pending
    ///         action already carries it. Any other holder of its key stops the run: an
    ///         imperative entry point cancels nothing.
    /// @param domain_ The domain the change reserves, as the failure message names it.
    function _queueImperative(IConfigTimelockBatchQueue timelock_, string memory domain_) internal {
        Planned storage planned = _plan[0];

        console2.log("\n--- Queue ---");
        uint64 pendingId = timelock_.pendingActionId(planned.keys[0]);
        if (pendingId == 0) {
            addToBatch(address(timelock_), planned.queueCall);
            console2.log("  Added to the batch");
        } else {
            ITimelockBatchQueue.QueuedAction memory pending = timelock_.getQueuedAction(pendingId);
            bool expired = vm.getBlockTimestamp() > pending.expiresAt;
            require(
                !expired && _holdsChange(pending, planned),
                _fail(
                    string.concat(
                        domain_,
                        " is reserved by action ",
                        vm.toString(pendingId),
                        " (",
                        _describeSubAction(pending.actions[0]),
                        expired ? ", expired" : "",
                        "); execute it once it is ready, or cancel it by id (its proposer with cancelQueuedAction, or the Emergency MS with cancelQueuedActionEmergency), then run again"
                    )
                )
            );
            console2.log(
                "  Already queued as action",
                pendingId,
                "executable at",
                pending.executableAt
            );
            planned.skipped = true;
        }

        _logUnresolvedQueue(
            timelock_,
            TIMELOCK_NAME,
            "Each unresolved action executes permissionlessly once it is ready, unless its proposer (cancelQueuedAction) or the Emergency MS (cancelQueuedActionEmergency) cancels it."
        );
        _validatedTimelock = address(timelock_);
        _setPostBatchValidateSelector(this._validateReconcile.selector);
    }

    function _planCancel(string memory functionName_) internal {
        // A cancellation changes nothing that a heart beat reads
        _skipHeartbeatValidation = true;

        Stack memory stack = _stack();
        _planCancelById(
            IConfigTimelockBatchQueue(stack.timelock),
            stack.kernel,
            TIMELOCK_NAME,
            functionName_
        );
    }

    // =========== INTERNAL HELPERS =========== //

    /// @notice Keeps the desired state for the queue listing: the asset names, the scalar
    ///         parameters, the Clearinghouses and the facility whose offsets it reads.
    function _rememberDesired(
        Stack memory stack_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredConfig memory desired_
    ) internal {
        _rememberAssets(desired_.assets);
        _desiredParameters = desired_.parameters;
        for (uint256 i = 0; i < desired_.clearinghouses.length; ++i) {
            _desiredClearinghouses.push(desired_.clearinghouses[i]);
        }
        _listedFacility = stack_.facility;
    }

    /// @notice Builds one call of the configuration policy.
    function _configCall(
        address config_,
        bytes4 selector_,
        bytes memory payload_
    ) internal pure returns (ITimelockBatchQueue.BatchAction memory call) {
        return
            ITimelockBatchQueue.BatchAction({
                target: config_,
                selector: selector_,
                payload: payload_
            });
    }

    // =========== LOGGING =========== //

    function _logLive(Stack memory stack_) internal view {
        IYieldRepurchaseFacilityV2View facility = IYieldRepurchaseFacilityV2View(stack_.facility);

        console2.log("\n--- Live state of the facility ---");
        console2.log("  initial discount:", facility.initialDiscount());
        console2.log("  max price premium:", facility.maxPricePremium());
        console2.log("  step gas limit:", facility.stepGasLimit());
        console2.log(
            "  gas reserve of the task:",
            IYieldRepurchaseFacilityV2Task(stack_.task).gasReserve()
        );
        console2.log(
            "  skip delay of the task:",
            IYieldRepurchaseFacilityV2Task(stack_.task).skipDelay()
        );
        console2.log("  backing vault:", _vaultLabel(facility.backingVault()));
        console2.log("  Clearinghouse interest calculator:", facility.clearinghouseCalculator());

        address[] memory vaults = facility.getVaults();
        for (uint256 i = 0; i < vaults.length; ++i) {
            IYieldRepurchaseFacilityV2.ReserveAsset memory asset = facility.getAssetConfig(
                vaults[i]
            );
            console2.log(string.concat("  vault ", _vaultLabel(vaults[i])));
            console2.log("    enabled:", asset.isAssetEnabled, "sell shares:", asset.sellShares);
            console2.log("    asyncRedeem flag:", asset.asyncRedeem);
            console2.log("    yield buyback share:", asset.yieldBuybackShare);
            console2.log("    Clearinghouse yield cap:", uint256(asset.clearinghouseYieldCap));
            console2.log("    weekly yield cap:", uint256(asset.weeklyYieldCap));
            console2.log("    stored next yield:", asset.nextYield);
        }

        CHREGv1 chreg = CHREGv1(facility.context().chreg);
        uint256 registryCount = chreg.registryCount();
        console2.log("  CHREG registry length:", registryCount);
        for (uint256 i = 0; i < registryCount; ++i) {
            _logClearinghouse(facility, chreg.registry(i));
        }
    }

    function _logDesired(
        YieldRepurchaseFacilityV2ConfigLib.DesiredConfig memory desired_
    ) internal view {
        console2.log("\n--- Desired state in env.json ---");
        console2.log("  initial discount:", desired_.parameters.initialDiscount);
        console2.log("  max price premium:", desired_.parameters.maxPricePremium);
        console2.log("  step gas limit:", desired_.parameters.stepGasLimit);
        console2.log("  gas reserve of the task:", desired_.parameters.taskGasReserve);
        console2.log("  skip delay of the task:", desired_.parameters.taskSkipDelay);
        console2.log("  backing vault:", _vaultLabel(desired_.backingVault));
        for (uint256 i = 0; i < desired_.assets.length; ++i) {
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset = desired_.assets[i];
            console2.log(string.concat("  vault ", _vaultLabel(asset.vault)));
            console2.log("    enabled:", asset.enabled, "sell shares:", asset.sellShares);
            console2.log("    yield buyback share:", asset.yieldBuybackShare);
            console2.log("    Clearinghouse yield cap:", uint256(asset.clearinghouseYieldCap));
            console2.log("    weekly yield cap:", uint256(asset.weeklyYieldCap));
        }
        for (uint256 i = 0; i < desired_.clearinghouses.length; ++i) {
            YieldRepurchaseFacilityV2ConfigLib.DesiredClearinghouse memory entry = desired_
                .clearinghouses[i];
            console2.log("  Clearinghouse", entry.clearinghouse);
            console2.log("    status:", _declaredStatusLabel(entry), "offset:", entry.offset);
        }
    }

    /// @notice Reports the fields of `env.json` that other entry points reconcile, when they
    ///         differ from the chain: the step gas limit, the two settings of the Heart task and
    ///         the backing of the oracle.
    function _logFieldsReconciledElsewhere(
        Stack memory stack_,
        YieldRepurchaseFacilityV2ConfigLib.DesiredParameters memory desired_
    ) internal view {
        uint32 liveStepGasLimit = IYieldRepurchaseFacilityV2View(stack_.facility).stepGasLimit();
        if (liveStepGasLimit != desired_.stepGasLimit) {
            console2.log(
                "\nNOTE: the step gas limit of the facility is",
                liveStepGasLimit,
                "while env.json declares",
                desired_.stepGasLimit
            );
            console2.log(
                "  It is set by a direct call, without the timelock: YieldRepurchaseFacilityV2Batch.reconcileStepGasLimit."
            );
        }

        uint32 liveGasReserve = IYieldRepurchaseFacilityV2Task(stack_.task).gasReserve();
        uint32 liveSkipDelay = IYieldRepurchaseFacilityV2Task(stack_.task).skipDelay();
        if (liveGasReserve != desired_.taskGasReserve) {
            console2.log(
                "\nNOTE: the gas reserve of the Heart task is",
                liveGasReserve,
                "while env.json declares",
                desired_.taskGasReserve
            );
        }
        if (liveSkipDelay != desired_.taskSkipDelay) {
            console2.log(
                "\nNOTE: the skip delay of the Heart task is",
                liveSkipDelay,
                "while env.json declares",
                desired_.taskSkipDelay
            );
        }
        if (liveGasReserve != desired_.taskGasReserve || liveSkipDelay != desired_.taskSkipDelay) {
            console2.log(
                "  The task takes both by direct calls, without the timelock: YieldRepurchaseFacilityV2Batch.reconcileTaskSettings."
            );
        }

        string memory backingPath = BackingOracleConfigLib.backingPath(chain);
        if (!vm.keyExistsJson(env, backingPath)) return;
        uint256 desiredBacking = BackingOracleConfigLib.desiredBacking(env, chain);
        uint256 liveBacking = IBackingOracle(stack_.oracle).backing();
        if (liveBacking != desiredBacking) {
            console2.log(
                "\nNOTE: the backing of the oracle is",
                liveBacking,
                "while env.json declares",
                desiredBacking
            );
            console2.log(
                "  It runs through the timelock of the oracle: BackingOracleConfigTimelockBatch.reconcileBacking."
            );
        }
    }

    // =========== HOOKS =========== //

    /// @dev Both bases inherit the function from `BatchScriptV2`, and only that of the stack
    ///      overrides it.
    function _validateHeartBeat()
        internal
        override(BatchScriptV2, YieldRepurchaseFacilityV2BatchScript)
    {
        super._validateHeartBeat();
    }

    function _batchName() internal pure override returns (string memory name) {
        return "YieldRepurchaseFacilityV2ConfigTimelockBatch";
    }

    /// @notice An action that holds a `decreaseNextYield` is imperative: of the entry points
    ///         of this batch, only `queueDecreaseNextYield` queues that call, with values from
    ///         an args file that `env.json` does not declare.
    /// @dev `excludeClearinghouse` is not imperative: both `queueExcludeClearinghouse` and
    ///      `reconcile` queue it. A stale exclusion queued from an args file is therefore
    ///      cancelled by the `reconcile` that plans the same exclusion, and the next run queues
    ///      it again.
    function _isImperative(
        ITimelockBatchQueue.QueuedAction memory action_
    ) internal pure override returns (bool imperative) {
        for (uint256 i = 0; i < action_.actions.length; ++i) {
            if (
                action_.actions[i].selector ==
                IYieldRepurchaseFacilityV2Config.decreaseNextYield.selector
            ) return true;
        }
        return false;
    }

    /// @notice Compares a queued operator setter with the desired state of `env.json`.
    function _conflict(
        ITimelockBatchQueue.BatchAction memory sub_
    ) internal view override returns (string memory verdict) {
        bytes4 selector = sub_.selector;
        bytes memory payload = sub_.payload;

        if (selector == IYieldRepurchaseFacilityV2Config.setInitialDiscount.selector) {
            return
                abi.decode(payload, (uint256)) == _desiredParameters.initialDiscount
                    ? ""
                    : "CONFLICT: sets an initial discount that differs from env.json";
        }
        if (selector == IYieldRepurchaseFacilityV2Config.setMaxPricePremium.selector) {
            return
                abi.decode(payload, (uint256)) == _desiredParameters.maxPricePremium
                    ? ""
                    : "CONFLICT: sets a max price premium that differs from env.json";
        }
        if (selector == IYieldRepurchaseFacilityV2Config.decreaseNextYield.selector) {
            return "is not checked: env.json declares no next yield";
        }
        if (
            selector == IYieldRepurchaseFacilityV2Config.setYieldBuybackShare.selector ||
            selector == IYieldRepurchaseFacilityV2Config.setSellShares.selector ||
            selector == IYieldRepurchaseFacilityV2Config.enableAsset.selector ||
            selector == IYieldRepurchaseFacilityV2Config.disableAsset.selector
        ) return _assetConflict(selector, payload);
        if (
            selector == IYieldRepurchaseFacilityV2Config.excludeClearinghouse.selector ||
            selector == IYieldRepurchaseFacilityV2Config.increaseClearinghouseOffset.selector
        ) return _clearinghouseConflict(selector, payload);
        return "is not checked: not an operator setter of the configuration policy";
    }

    function _assetConflict(
        bytes4 selector_,
        bytes memory payload_
    ) internal view returns (string memory verdict) {
        // The vault is the first word of the payload of the four asset setters
        address vault = abi.decode(payload_, (address));
        (
            bool declared,
            YieldRepurchaseFacilityV2ConfigLib.DesiredAsset memory asset
        ) = YieldRepurchaseFacilityV2ConfigLib.findAsset(_namedAssets, vault);
        if (!declared) return "CONFLICT: its vault is not declared in env.json";

        if (selector_ == IYieldRepurchaseFacilityV2Config.setYieldBuybackShare.selector) {
            (, uint256 share) = abi.decode(payload_, (address, uint256));
            return
                share == asset.yieldBuybackShare
                    ? ""
                    : "CONFLICT: sets a yield buyback share that differs from env.json";
        }
        if (selector_ == IYieldRepurchaseFacilityV2Config.setSellShares.selector) {
            (, bool sellShares) = abi.decode(payload_, (address, bool));
            return
                sellShares == asset.sellShares
                    ? ""
                    : "CONFLICT: sets a sell-shares mode that differs from env.json";
        }
        if (selector_ == IYieldRepurchaseFacilityV2Config.enableAsset.selector) {
            return asset.enabled ? "" : "CONFLICT: enables an asset declared with enabled: false";
        }
        return asset.enabled ? "CONFLICT: disables an asset declared with enabled: true" : "";
    }

    function _clearinghouseConflict(
        bytes4 selector_,
        bytes memory payload_
    ) internal view returns (string memory verdict) {
        // The Clearinghouse is the first word of the payload of both Clearinghouse setters
        address clearinghouse = abi.decode(payload_, (address));
        (
            bool declared,
            YieldRepurchaseFacilityV2ConfigLib.DesiredClearinghouse memory entry
        ) = YieldRepurchaseFacilityV2ConfigLib.findClearinghouse(
                _desiredClearinghouses,
                clearinghouse
            );
        if (selector_ == IYieldRepurchaseFacilityV2Config.excludeClearinghouse.selector) {
            // `queueExcludeClearinghouse` queues the exclusion of a Clearinghouse that the
            // registry does not hold, which env.json does not declare
            if (!declared)
                return
                    "is not checked: env.json does not declare its Clearinghouse (an exclusion ahead of its activation in the CHREG registry)";
            return
                entry.status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded
                    ? ""
                    : string.concat(
                        "CONFLICT: excludes a Clearinghouse declared as ",
                        YieldRepurchaseFacilityV2ConfigLib.statusName(entry.status)
                    );
        }
        if (!declared) return "CONFLICT: its Clearinghouse is not declared in env.json";

        (, uint256 additional) = abi.decode(payload_, (address, uint256));
        // live offset + queued increase -> the offset the action leaves
        uint256 resulting = IYieldRepurchaseFacilityV2View(_listedFacility).clearinghouseOffset(
            clearinghouse
        ) + additional;
        return
            resulting == entry.offset
                ? ""
                : "CONFLICT: raises the offset to a value that differs from env.json";
    }
}

// forge-lint: disable-end(calls-loop,require-revert-in-loop)
