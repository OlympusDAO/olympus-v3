// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {ITreasuryCustodian} from "src/policies/interfaces/ITreasuryCustodian.sol";

// Contracts
import {Test} from "@forge-std-1.16.2/Test.sol";
import {TreasuryCustodianBatch} from "src/scripts/ops/batches/TreasuryCustodianBatch.sol";

contract TreasuryCustodianBatchHarness is TreasuryCustodianBatch {
    constructor() {
        _loadEnv("mainnet");
    }

    function build(string memory args_) external {
        _argsFile = args_;
        _buildActions();
    }

    function validate() external {
        _runPostBatchValidation();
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

contract TreasuryCustodianBatchExecuteActionsTest is Test {
    string internal constant WITHDRAW = "setWithdrawerApproval";
    string internal constant DEBT = "setDebtorApproval";
    string internal constant ACCOUNT_KEY = "olympus.policies.Operator";
    string internal constant TOKEN_KEY = "external.tokens.sUSDS";

    TreasuryCustodianBatchHarness internal _script;
    address internal _custodian;
    address internal _treasury;
    address internal _account;
    address internal _token;

    function setUp() public {
        _script = new TreasuryCustodianBatchHarness();
        _custodian = _script.resolve("olympus.policies.TreasuryCustodian");
        _treasury = _script.resolve("olympus.modules.OlympusTreasury");
        _account = _script.resolve(ACCOUNT_KEY);
        _token = _script.resolve(TOKEN_KEY);
        vm.etch(_custodian, hex"00");
        vm.etch(_treasury, hex"00");
        vm.mockCall(_custodian, abi.encodeWithSignature("TRSRY()"), abi.encode(_treasury));
    }

    function _args(string memory actions_) internal pure returns (string memory) {
        return
            string.concat(
                '{"functions":[{"name":"executeActions","args":{"actions":[',
                actions_,
                "]}}]}"
            );
    }

    function _action(string memory action_, uint256 amount_) internal pure returns (string memory) {
        return
            string.concat(
                '{"action":"',
                action_,
                '","account":"',
                ACCOUNT_KEY,
                '","token":"',
                TOKEN_KEY,
                '","amount":"',
                vm.toString(amount_),
                '"}'
            );
    }

    function _mockWithdrawApproval(uint256 amount_) internal {
        vm.mockCall(
            _treasury,
            abi.encodeWithSignature("withdrawApproval(address,address)", _account, _token),
            abi.encode(amount_)
        );
    }

    function _mockDebtApproval(uint256 amount_) internal {
        vm.mockCall(
            _treasury,
            abi.encodeWithSignature("debtApproval(address,address)", _account, _token),
            abi.encode(amount_)
        );
    }

    function _assertAction(uint256 index_, bytes memory expected_) internal view {
        (address target, bytes memory data) = _script.batchAction(index_);
        assertEq(target, _custodian, "Expected TreasuryCustodian target");
        assertEq(data, expected_, "Unexpected treasury approval call");
    }

    function test_whenActionUnsupported_reverts() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                TreasuryCustodianBatch.TreasuryCustodianBatch_UnsupportedAction.selector,
                "withdrawReservesTo"
            )
        );
        _script.build(_args(_action("withdrawReservesTo", 1)));
    }

    function test_whenApprovalDuplicated_reverts() public {
        _mockWithdrawApproval(100);
        vm.expectRevert(
            abi.encodeWithSelector(
                TreasuryCustodianBatch.TreasuryCustodianBatch_DuplicateApproval.selector,
                WITHDRAW,
                _account,
                _token
            )
        );
        _script.build(_args(string.concat(_action(WITHDRAW, 10), ",", _action(WITHDRAW, 20))));
    }

    function test_whenMultipleActions() public {
        _mockWithdrawApproval(100);
        _mockDebtApproval(0);
        _script.build(_args(string.concat(_action(WITHDRAW, 0), ",", _action(DEBT, 1))));

        assertEq(_script.batchLength(), 2, "Expected two actions in the batch");
        // A zero target withdrawal approval is cleared with a saturating reduction.
        _assertAction(
            0,
            abi.encodeCall(
                ITreasuryCustodian.reduceWithdrawerApproval,
                (_account, _token, type(uint256).max)
            )
        );
        // The debt approval increases from 0 to 1 base unit.
        _assertAction(
            1,
            abi.encodeCall(ITreasuryCustodian.grantDebtorApproval, (_account, _token, 1))
        );
    }

    function test_whenWithdrawApproval(uint256 current_, uint256 desired_) public {
        _mockWithdrawApproval(current_);
        _script.build(_args(_action(WITHDRAW, desired_)));
        if (desired_ == 0) {
            assertEq(_script.batchLength(), 1, "Zero target should enqueue a saturating reduction");
            _assertAction(
                0,
                abi.encodeCall(
                    ITreasuryCustodian.reduceWithdrawerApproval,
                    (_account, _token, type(uint256).max)
                )
            );
        } else if (desired_ == current_) {
            assertEq(_script.batchLength(), 0, "Unchanged nonzero approval needs no call");
        } else if (desired_ > current_) {
            // All amounts are unsigned token base units; increase by desired minus current.
            _assertAction(
                0,
                abi.encodeCall(
                    ITreasuryCustodian.grantWithdrawerApproval,
                    (_account, _token, desired_ - current_)
                )
            );
        } else {
            // Reduce by current minus desired; no underflow or rounding.
            _assertAction(
                0,
                abi.encodeCall(
                    ITreasuryCustodian.reduceWithdrawerApproval,
                    (_account, _token, current_ - desired_)
                )
            );
        }
    }

    function test_whenDebtApproval(uint256 current_, uint256 desired_) public {
        _mockDebtApproval(current_);
        _script.build(_args(_action(DEBT, desired_)));
        if (desired_ == current_) {
            assertEq(_script.batchLength(), 0, "Unchanged approval needs no call");
        } else if (desired_ > current_) {
            _assertAction(
                0,
                abi.encodeCall(
                    ITreasuryCustodian.grantDebtorApproval,
                    (_account, _token, desired_ - current_)
                )
            );
        } else {
            _assertAction(
                0,
                abi.encodeCall(
                    ITreasuryCustodian.reduceDebtorApproval,
                    (_account, _token, current_ - desired_)
                )
            );
        }
    }

    function test_whenDebtApprovalTargetIsZero() public {
        _mockDebtApproval(type(uint256).max);
        _script.build(_args(_action(DEBT, 0)));
        _assertAction(
            0,
            abi.encodeCall(
                ITreasuryCustodian.reduceDebtorApproval,
                (_account, _token, type(uint256).max)
            )
        );
    }

    function test_whenWithdrawApprovalTargetIsMaximum() public {
        _mockWithdrawApproval(0);
        _script.build(_args(_action(WITHDRAW, type(uint256).max)));
        _assertAction(
            0,
            abi.encodeCall(
                ITreasuryCustodian.grantWithdrawerApproval,
                (_account, _token, type(uint256).max)
            )
        );
    }

    function test_whenActionsEmpty() public {
        _script.build(_args(""));
        assertEq(_script.batchLength(), 0, "Empty actions must not enqueue a call");
    }

    function test_whenRawAccountAndToken() public {
        _mockWithdrawApproval(100);
        string memory action = string.concat(
            '{"action":"setWithdrawerApproval","account":"',
            vm.toString(_account),
            '","token":"',
            vm.toString(_token),
            '","amount":"0"}'
        );
        _script.build(_args(action));
        assertEq(_script.batchLength(), 1, "Expected one raw-address action");
        _assertAction(
            0,
            abi.encodeCall(
                ITreasuryCustodian.reduceWithdrawerApproval,
                (_account, _token, type(uint256).max)
            )
        );
    }

    function test_whenApprovalsAlreadyMatch() public {
        _mockWithdrawApproval(1);
        _mockDebtApproval(1);
        _script.build(_args(string.concat(_action(WITHDRAW, 1), ",", _action(DEBT, 1))));
        assertEq(_script.batchLength(), 0, "Unchanged approvals must not enqueue calls");
    }

    function test_whenZeroWithdrawalApprovalIsAlreadyZero() public {
        _mockWithdrawApproval(0);
        _script.build(_args(_action(WITHDRAW, 0)));
        assertEq(_script.batchLength(), 1, "Zero target must still clear any intervening increase");
        _assertAction(
            0,
            abi.encodeCall(
                ITreasuryCustodian.reduceWithdrawerApproval,
                (_account, _token, type(uint256).max)
            )
        );
    }

    function test_whenApprovalPostconditionsMatch() public {
        _mockWithdrawApproval(100);
        _mockDebtApproval(50);
        _script.build(_args(string.concat(_action(WITHDRAW, 0), ",", _action(DEBT, 75))));
        _mockWithdrawApproval(0);
        _mockDebtApproval(75);
        _script.validate();
    }

    function test_whenWithdrawalApprovalRemainsNonzero_reverts() public {
        _mockWithdrawApproval(100);
        _script.build(_args(_action(WITHDRAW, 0)));
        vm.expectRevert(
            abi.encodeWithSelector(
                TreasuryCustodianBatch.TreasuryCustodianBatch_UnexpectedApproval.selector,
                WITHDRAW,
                _account,
                _token,
                0,
                100
            )
        );
        _script.validate();
    }

    function test_whenDebtorApprovalDoesNotMatch_reverts() public {
        _mockDebtApproval(50);
        _script.build(_args(_action(DEBT, 75)));
        vm.expectRevert(
            abi.encodeWithSelector(
                TreasuryCustodianBatch.TreasuryCustodianBatch_UnexpectedApproval.selector,
                DEBT,
                _account,
                _token,
                75,
                50
            )
        );
        _script.validate();
    }

    function test_whenUnchangedApprovalDrifts_reverts() public {
        _mockWithdrawApproval(100);
        _mockDebtApproval(50);
        _script.build(_args(string.concat(_action(WITHDRAW, 100), ",", _action(DEBT, 75))));
        _mockWithdrawApproval(99);
        _mockDebtApproval(75);
        vm.expectRevert(
            abi.encodeWithSelector(
                TreasuryCustodianBatch.TreasuryCustodianBatch_UnexpectedApproval.selector,
                WITHDRAW,
                _account,
                _token,
                100,
                99
            )
        );
        _script.validate();
    }
}
