// SPDX-License-Identifier: Unlicense
/// forge-lint: disable-start(mixed-case-function,mixed-case-variable)
pragma solidity ^0.8.15;

import {VmSafe} from "@forge-std-1.16.2/Vm.sol";
import {toKeycode} from "src/Kernel.sol";
import {PRICEv1} from "src/modules/PRICE/PRICE.v1.sol";
import {OlympusHeart} from "src/policies/Heart.sol";
import {BatchScriptV2} from "src/scripts/ops/lib/BatchScriptV2.sol";

// Interfaces
import {IPeriodicTaskManager} from "src/bases/interfaces/IPeriodicTaskManager.sol";
import {IReserveMigrator} from "src/policies/interfaces/IReserveMigrator.sol";
import {IOperator} from "src/policies/interfaces/IOperator.sol";
import {IYieldRepo} from "src/policies/interfaces/IYieldRepo.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";

import {console2} from "@forge-std-1.16.2/console2.sol";

/// @notice Configures the Heart with periodic tasks for reserve operations
/// @dev    This is designed for use with Heart v1.7, and is mainly intended for configuring the Heart on testnets. The production contract will be configured through an OCG proposal.
contract HeartPeriodicTasksConfig is BatchScriptV2 {
    /// @notice	Thrown when heartbeat verification is invoked in a broadcast context.
    error HeartbeatVerificationSimulationOnly();

    /// @notice	Thrown when the fork snapshot cannot be restored after heartbeat verification.
    error HeartbeatVerificationSnapshotFailed();

    /// @notice	Run three heartbeats on a fork without mocking oracle quotes.
    ///
    /// @param	heart_	Address of the Heart to verify
    function verifyHeartbeats(address heart_) external {
        if (vm.isContext(VmSafe.ForgeContext.ScriptBroadcast))
            revert HeartbeatVerificationSimulationOnly();
        OlympusHeart heart = OlympusHeart(heart_);
        uint256 timestamp = vm.getBlockTimestamp();
        uint256 snapshotId = vm.snapshotState();
        _executeHeartBeats(heart, heart.lastBeat(), heart.frequency());
        PRICEv1 price = PRICEv1(address(heart.kernel().getModuleForKeycode(toKeycode("PRICE"))));
        console2.log("PRICE target after beats (18 decimals)", price.getTargetPrice());
        vm.warp(timestamp);
        if (!vm.revertToStateAndDelete(snapshotId)) revert HeartbeatVerificationSnapshotFailed();
    }

    /// @notice	The task replacement to build from the batch arguments.
    ///
    /// @param	oldTask		Expected task at the specified index
    /// @param	newTask		Task to insert at the same index
    /// @param	selector	Callback selector for the new task
    /// @param	index		Zero-based index of the replacement
    struct TaskReplacement {
        address oldTask;
        address newTask;
        bytes4 selector;
        uint256 index;
    }

    /// @notice	Thrown when the requested replacement is invalid or the resulting task list differs from the expected list.
    error UnexpectedTaskList();
    bytes32 internal _expectedTasksHash;

    /// @notice	Replace a Heart task at its current index. Keep the other tasks and selectors intact.
    ///
    /// @param	useDaoMS_				Use the DAO multisig as batch owner when true, otherwise use the caller
    /// @param	argsFile_				Path to the batch arguments file
    /// @param	ledgerDerivationPath_	Ledger derivation path for signing, or empty if unused
    function replacePeriodicTask(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _buildTaskReplacement();
        proposeBatch();
    }

    function _buildTaskReplacement() internal {
        TaskReplacement memory replacement = abi.decode(
            vm.parseJsonType(
                _argsFile,
                ".functions[?(@.name == 'replacePeriodicTask')].args",
                "TaskReplacement(address oldTask,address newTask,bytes4 selector,uint256 index)"
            ),
            (TaskReplacement)
        );
        IPeriodicTaskManager heart = IPeriodicTaskManager(
            _envAddressNotZero("olympus.policies.OlympusHeart")
        );
        (address[] memory tasks, bytes4[] memory selectors) = heart.getPeriodicTasks();
        if (
            replacement.index >= tasks.length ||
            tasks[replacement.index] != replacement.oldTask ||
            replacement.oldTask == replacement.newTask
        ) revert UnexpectedTaskList();
        console2.log("Replacing Heart task at index", replacement.index);
        console2.log("Old task", replacement.oldTask);
        console2.log("New task", replacement.newTask);
        console2.logBytes4(replacement.selector);
        addToBatch(
            address(heart),
            abi.encodeCall(IPeriodicTaskManager.removePeriodicTask, (replacement.oldTask))
        );
        addToBatch(
            address(heart),
            abi.encodeCall(
                IPeriodicTaskManager.addPeriodicTaskAtIndex,
                (replacement.newTask, replacement.selector, replacement.index)
            )
        );
        tasks[replacement.index] = replacement.newTask;
        selectors[replacement.index] = replacement.selector;
        _expectedTasksHash = keccak256(abi.encode(tasks, selectors));
        _setPostBatchValidateSelector(this.verifyReplacement.selector);
    }

    /// @notice Check that the other task addresses, selectors and order did not change.
    function verifyReplacement() external view {
        IPeriodicTaskManager heart = IPeriodicTaskManager(
            _envAddressNotZero("olympus.policies.OlympusHeart")
        );
        (address[] memory tasks, bytes4[] memory selectors) = heart.getPeriodicTasks();
        if (keccak256(abi.encode(tasks, selectors)) != _expectedTasksHash)
            revert UnexpectedTaskList();
    }

    /// @notice Configure Heart with periodic tasks in the specified order
    /// @dev    This is for testing purposes only. The production contract will be configured through an OCG proposal.
    ///         Run this after ConvertibleDepositInstall.install()
    function configurePeriodicTasks(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath) {
        _validateArgsFileEmpty(argsFile_);

        // Load contract addresses
        address heart = _envAddressNotZero("olympus.policies.OlympusHeart");
        address reserveMigrator = _envAddressNotZero("olympus.policies.ReserveMigrator");
        address reserveWrapper = _envAddressNotZero("olympus.policies.ReserveWrapper");
        address operator = _envAddressNotZero("olympus.policies.Operator");
        address yieldRepo = _envAddressNotZero("olympus.policies.YieldRepurchaseFacility");

        // Assumes that the Heart has been activated in the Kernel

        // Assumes that there are no existing tasks
        // solhint-disable-next-line gas-custom-errors
        require(
            IPeriodicTaskManager(heart).getPeriodicTaskCount() == 0,
            "Heart already has periodic tasks configured"
        );

        // Add periodic tasks to Heart in the specified order:
        // 1. reserveMigrator.migrate();
        console2.log("Adding ReserveMigrator.migrate() task to Heart");
        addToBatch(
            heart,
            abi.encodeWithSelector(
                IPeriodicTaskManager.addPeriodicTaskAtIndex.selector,
                reserveMigrator,
                IReserveMigrator.migrate.selector,
                0 // First task
            )
        );

        // 2. reserveWrapper.execute();
        console2.log("Adding ReserveWrapper.execute() task to Heart");
        addToBatch(
            heart,
            abi.encodeWithSelector(IPeriodicTaskManager.addPeriodicTask.selector, reserveWrapper)
        );

        // 3. operator.operate();
        console2.log("Adding Operator.operate() task to Heart");
        addToBatch(
            heart,
            abi.encodeWithSelector(
                IPeriodicTaskManager.addPeriodicTaskAtIndex.selector,
                operator,
                IOperator.operate.selector,
                2 // Third task
            )
        );

        // 4. yieldRepo.endEpoch();
        console2.log("Adding YieldRepo.endEpoch() task to Heart");
        addToBatch(
            heart,
            abi.encodeWithSelector(
                IPeriodicTaskManager.addPeriodicTaskAtIndex.selector,
                yieldRepo,
                IYieldRepo.endEpoch.selector,
                3 // Fourth task
            )
        );

        // 5. Enable the Heart
        console2.log("Enabling Heart");
        addToBatch(
            heart,
            abi.encodeWithSelector(
                IEnabler.enable.selector,
                "" // No enable data needed for Heart
            )
        );

        // Run
        proposeBatch();
    }
}
/// forge-lint: disable-end(mixed-case-function,mixed-case-variable)
