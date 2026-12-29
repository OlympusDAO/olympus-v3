// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IReEnabler} from "src/bases/interfaces/IReEnabler.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";

// Libraries
import {ERC165Checker} from "@openzeppelin-5.7.0/utils/introspection/ERC165Checker.sol";
import {stdJson} from "@forge-std-1.16.2/StdJson.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {BatchScriptV2} from "src/scripts/ops/lib/BatchScriptV2.sol";

/// @notice Generic lifecycle calls, executed in the operator-supplied target order.
contract EnablerBatch is BatchScriptV2 {
    using stdJson for string;

    error EnablerBatch_UnsupportedInterface(address target, bytes4 interfaceId);

    /// @notice Initial enablement; each target enforces its administrator authority and payload.
    function enable(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        address[] memory targets = _argsFile.readAddressArray(
            ".functions[?(@.name == 'enable')].args.targets"
        );
        bytes[] memory data = _argsFile.readBytesArray(
            ".functions[?(@.name == 'enable')].args.data"
        );
        assert(targets.length == data.length);
        for (uint256 i; i < targets.length; ++i) {
            _requireInterface(targets[i], type(IEnabler).interfaceId);
            console2.log("Enabling target", targets[i]);
            addToBatch(targets[i], abi.encodeCall(IEnabler.enable, (data[i])));
        }
        proposeBatch();
    }

    /// @notice Emergency disablement with one payload per target, in the supplied order.
    /// @dev The heart beat is simulated after the batch and a beat that reverts fails the run,
    ///      whatever the cause. With `EMERGENCY_SKIP_HEARTBEAT_VALIDATION=true` in the
    ///      environment the batch is built without that simulation, for a Heart that fails for
    ///      a reason the disablement does not remove.
    function disableEmergency(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUpWithEmergencyMS(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        if (vm.envOr("EMERGENCY_SKIP_HEARTBEAT_VALIDATION", false)) {
            _skipHeartbeatValidation = true;
            console2.log(
                "EMERGENCY_SKIP_HEARTBEAT_VALIDATION is set: the heart beat is not simulated after this batch."
            );
        }

        address[] memory targets = _argsFile.readAddressArray(
            ".functions[?(@.name == 'disableEmergency')].args.targets"
        );
        bytes[] memory data = _argsFile.readBytesArray(
            ".functions[?(@.name == 'disableEmergency')].args.data"
        );
        assert(targets.length == data.length);
        for (uint256 i; i < targets.length; ++i) {
            _requireInterface(targets[i], type(IEnabler).interfaceId);
            console2.log("Disabling target", targets[i]);
            addToBatch(targets[i], abi.encodeCall(IEnabler.disable, (data[i])));
        }
        proposeBatch();
    }

    /// @notice Re-enable initialized targets; their own role and grace-window checks apply.
    function reEnable(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        address[] memory targets = _argsFile.readAddressArray(
            ".functions[?(@.name == 'reEnable')].args.targets"
        );
        for (uint256 i; i < targets.length; ++i) {
            _requireInterface(targets[i], type(IReEnabler).interfaceId);
            console2.log("Re-enabling target", targets[i]);
            addToBatch(targets[i], abi.encodeCall(IReEnabler.reEnable, ()));
        }
        proposeBatch();
    }

    // Reject each incompatible target before adding its lifecycle action to the batch.
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _requireInterface(address target_, bytes4 interfaceId_) internal view {
        if (!ERC165Checker.supportsInterface(target_, interfaceId_))
            revert EnablerBatch_UnsupportedInterface(target_, interfaceId_);
    }
}
