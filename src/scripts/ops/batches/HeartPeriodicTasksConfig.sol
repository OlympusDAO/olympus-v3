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
    error HeartbeatVerificationSimulationOnly();
    error HeartbeatVerificationSnapshotFailed();

    /// @notice Run three heartbeats on a fork without mocking oracle quotes.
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

    struct TaskReplacement {
        address oldTask;
        address newTask;
        bytes4 selector;
        uint256 index;
    }

    struct TaskReference {
        string target;
        bytes4 selector;
    }

    struct TaskInsertion {
        string target;
        bytes4 selector;
        uint256 index;
    }

    error UnexpectedTaskList();
    bytes32 internal _expectedTasksHash;

    /// @notice Replace a Heart task at its current index. Keep the other tasks and selectors intact.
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
        _setPostBatchValidateSelector(this.verifyTaskList.selector);
    }

    /// @notice Verify the exact task addresses, selectors and order after updating the schedule.
    function verifyTaskList() external view {
        IPeriodicTaskManager heart = IPeriodicTaskManager(
            _envAddressNotZero("olympus.policies.OlympusHeart")
        );
        (address[] memory tasks, bytes4[] memory selectors) = heart.getPeriodicTasks();
        if (keccak256(abi.encode(tasks, selectors)) != _expectedTasksHash)
            revert UnexpectedTaskList();
    }

    /// @notice Insert tasks at reviewed indexes in an existing enabled Heart schedule.
    /// @dev The args contain the exact expected baseline and ordered insertions, using chain
    ///      environment keys for task targets. Each index refers to the list after prior insertions.
    function insertPeriodicTasks(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _buildTaskInsertions();
        proposeBatch();
    }

    // Off-chain checks operate on the finite reviewed task list.
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _buildTaskInsertions() internal {
        string memory path = ".functions[?(@.name == 'insertPeriodicTasks')].args";
        TaskReference[] memory expected = abi.decode(
            vm.parseJsonTypeArray(
                _argsFile,
                string.concat(path, ".expectedTasks"),
                "TaskReference(string target,bytes4 selector)"
            ),
            (TaskReference[])
        );
        TaskInsertion[] memory insertions = abi.decode(
            vm.parseJsonTypeArray(
                _argsFile,
                string.concat(path, ".insertions"),
                "TaskInsertion(string target,bytes4 selector,uint256 index)"
            ),
            (TaskInsertion[])
        );
        IPeriodicTaskManager heart = IPeriodicTaskManager(
            _envAddressNotZero("olympus.policies.OlympusHeart")
        );
        (address[] memory baseline, bytes4[] memory baselineSelectors) = heart.getPeriodicTasks();
        if (
            !IEnabler(address(heart)).isEnabled() ||
            baseline.length != expected.length ||
            baselineSelectors.length != expected.length ||
            insertions.length == 0
        ) revert UnexpectedTaskList();
        address[] memory tasks = new address[](baseline.length + insertions.length);
        bytes4[] memory selectors = new bytes4[](tasks.length);
        for (uint256 i; i < baseline.length; ++i) {
            if (
                baseline[i] != _envAddressNotZero(expected[i].target) ||
                baselineSelectors[i] != expected[i].selector
            ) revert UnexpectedTaskList();
            tasks[i] = baseline[i];
            selectors[i] = baselineSelectors[i];
        }
        uint256 count = baseline.length;
        for (uint256 i; i < insertions.length; ++i) {
            TaskInsertion memory insertion = insertions[i];
            address task = _envAddressNotZero(insertion.target);
            if (insertion.index > count || task.code.length == 0) revert UnexpectedTaskList();
            for (uint256 j; j < count; ++j) {
                if (tasks[j] == task) revert UnexpectedTaskList();
            }
            for (uint256 j = count; j > insertion.index; --j) {
                tasks[j] = tasks[j - 1];
                selectors[j] = selectors[j - 1];
            }
            tasks[insertion.index] = task;
            selectors[insertion.index] = insertion.selector;
            ++count;
            console2.log("Insert Heart task at index", task, insertion.index);
            console2.logBytes4(insertion.selector);
            addToBatch(
                address(heart),
                abi.encodeCall(
                    IPeriodicTaskManager.addPeriodicTaskAtIndex,
                    (task, insertion.selector, insertion.index)
                )
            );
        }
        _expectedTasksHash = keccak256(abi.encode(tasks, selectors));
        _setPostBatchValidateSelector(this.verifyTaskList.selector);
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
