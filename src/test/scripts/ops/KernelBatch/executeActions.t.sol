// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Contracts
import {Test} from "@forge-std-1.16.2/Test.sol";
import {Actions, Kernel} from "src/Kernel.sol";
import {KernelBatch} from "src/scripts/ops/batches/KernelBatch.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

contract KernelBatchHarness is KernelBatch {
    constructor() {
        _loadEnv("mainnet");
    }

    function build(string memory args_) external {
        _argsFile = args_;
        _buildActions();
    }

    function batchLength() external view returns (uint256) {
        return _batchTargets.length;
    }

    function batchAction(uint256 index_) external view returns (address, bytes memory) {
        return (_batchTargets[index_], _batchData[index_]);
    }

    function resolve(string memory key_) external view returns (address) {
        return _envAddressNotZero(key_);
    }
}

contract KernelBatchExecuteActionsTest is Test {
    KernelBatchHarness internal _script;

    function setUp() public {
        _script = new KernelBatchHarness();
    }

    function _args(string memory actions_) internal pure returns (string memory) {
        return
            string.concat(
                '{"functions":[{"name":"executeActions","args":{"actions":[',
                actions_,
                "]}}]}"
            );
    }

    function _action(
        string memory action_,
        string memory target_
    ) internal pure returns (string memory) {
        return string.concat('{"action":"', action_, '","target":"', target_, '"}');
    }

    function _assertAction(uint256 index_, Actions action_, address policy_) internal view {
        (address target, bytes memory data) = _script.batchAction(index_);
        assertEq(target, _script.resolve("olympus.Kernel"), "Expected Kernel target");
        assertEq(
            data,
            abi.encodeCall(Kernel.executeAction, (action_, policy_)),
            "Unexpected Kernel action"
        );
    }

    function test_whenActionUnsupported_reverts() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                KernelBatch.KernelBatch_UnsupportedAction.selector,
                "changeExecutor"
            )
        );
        _script.build(_args(_action("changeExecutor", "olympus.policies.Operator")));
    }

    function test_whenRawAddressIsMalformed_reverts() public {
        string memory malformed = "0x1234";
        vm.expectRevert(
            abi.encodeWithSelector(
                MultipleActionBatchScript.MultipleActionBatchScript_InvalidAddress.selector,
                malformed
            )
        );
        _script.build(_args(_action("deactivatePolicy", malformed)));
    }

    function test_whenRawAddressIsZero_reverts() public {
        string memory zero = "0x0000000000000000000000000000000000000000";
        vm.expectRevert(
            abi.encodeWithSelector(
                MultipleActionBatchScript.MultipleActionBatchScript_InvalidAddress.selector,
                zero
            )
        );
        _script.build(_args(_action("deactivatePolicy", zero)));
    }

    function test_whenRawAddressHasInvalidHex_reverts() public {
        string memory malformed = "0x000000000000000000000000000000000000000z";
        vm.expectRevert(
            abi.encodeWithSelector(
                MultipleActionBatchScript.MultipleActionBatchScript_InvalidAddress.selector,
                malformed
            )
        );
        _script.build(_args(_action("deactivatePolicy", malformed)));
    }

    function test_whenRawAddress(address target_) public {
        vm.assume(target_ != address(0));
        _script.build(_args(_action("deactivatePolicy", vm.toString(target_))));
        assertEq(_script.batchLength(), 1, "Expected one raw-address action");
        _assertAction(0, Actions.DeactivatePolicy, target_);
    }

    function test_whenMultipleActions() public {
        string memory moduleKey = "olympus.modules.OlympusMinter";
        string memory policyKey = "olympus.policies.Operator";
        _script.build(
            _args(
                string.concat(
                    _action("installModule", moduleKey),
                    ",",
                    _action("upgradeModule", moduleKey),
                    ",",
                    _action("activatePolicy", policyKey),
                    ",",
                    _action("deactivatePolicy", policyKey)
                )
            )
        );

        assertEq(_script.batchLength(), 4, "Expected four actions in supplied order");
        _assertAction(0, Actions.InstallModule, _script.resolve(moduleKey));
        _assertAction(1, Actions.UpgradeModule, _script.resolve(moduleKey));
        _assertAction(2, Actions.ActivatePolicy, _script.resolve(policyKey));
        _assertAction(3, Actions.DeactivatePolicy, _script.resolve(policyKey));
    }

    function test_whenActionsEmpty() public {
        _script.build(_args(""));
        assertEq(_script.batchLength(), 0, "Empty actions must not enqueue a call");
    }

    function test_whenBoostedLiquidityArgs() public {
        _script.build(
            // Read the checked-in arguments without modifying them.
            // forge-lint: disable-next-line(unsafe-cheatcode)
            vm.readFile(
                "src/scripts/ops/batches/args/KernelBatch_retireBoostedLiquidity_mainnet.json"
            )
        );
        assertEq(
            _script.batchLength(),
            2,
            "Only the two Boosted Liquidity managers may be removed"
        );
        _assertAction(
            0,
            Actions.DeactivatePolicy,
            _script.resolve("olympus.policies.BLVaultManagerLido")
        );
        _assertAction(
            1,
            Actions.DeactivatePolicy,
            _script.resolve("olympus.policies.BLVaultManagerLusd")
        );
    }

    function test_whenLegacyPolicyArgs() public {
        _script.build(
            // Read the checked-in arguments without modifying them.
            // forge-lint: disable-next-line(unsafe-cheatcode)
            vm.readFile(
                "src/scripts/ops/batches/args/KernelBatch_retireLegacyPolicies_mainnet.json"
            )
        );
        assertEq(
            _script.batchLength(),
            3,
            "Only the three approved legacy policies may be removed"
        );
        _assertAction(
            0,
            Actions.DeactivatePolicy,
            _script.resolve("olympus.policies.OlympusHeartV1_6")
        );
        _assertAction(1, Actions.DeactivatePolicy, _script.resolve("olympus.policies.Distributor"));
        _assertAction(
            2,
            Actions.DeactivatePolicy,
            _script.resolve("olympus.policies.EmissionManagerV1_1")
        );
    }
}
