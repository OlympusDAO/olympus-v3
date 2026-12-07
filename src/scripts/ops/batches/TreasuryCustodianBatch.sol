// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {ITRSRYv1} from "src/modules/TRSRY/ITRSRY.v1.sol";
import {ITreasuryCustodian} from "src/policies/interfaces/ITreasuryCustodian.sol";

// Contracts
import {console2} from "@forge-std-1.16.2/console2.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Ordered treasury approval updates using the TreasuryCustodian policy.
contract TreasuryCustodianBatch is MultipleActionBatchScript {
    error TreasuryCustodianBatch_UnsupportedAction(string action);
    error TreasuryCustodianBatch_DuplicateApproval(string action, address account, address token);

    bytes32 internal constant WITHDRAW = keccak256("setWithdrawerApproval");
    bytes32 internal constant DEBT = keccak256("setDebtorApproval");

    /// @notice A desired treasury approval to set through ITreasuryCustodian.
    ///
    /// @param action   setWithdrawerApproval or setDebtorApproval
    /// @param account  Address or environment key for the approved account
    /// @param token    Address or environment key for the reserve token
    /// @param amount   Desired approval in token base units
    struct ApprovalAction {
        string action;
        string account;
        string token;
        uint256 amount;
    }

    /// @dev The selected caller must hold the custodian role. Amounts are translated into
    ///      deltas against the current approval; do not reuse a stale preview if it changes.
    // Validate each reviewed entry before proposing any calls.
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _buildActions() internal override {
        address custodian = _envAddressNotZero("olympus.policies.TreasuryCustodian");
        ApprovalAction[] memory actions = abi.decode(
            _readActions(
                "ApprovalAction(string action,string account,string token,uint256 amount)"
            ),
            (ApprovalAction[])
        );
        ITRSRYv1 treasury = ITRSRYv1(ITreasuryCustodian(custodian).TRSRY());
        bytes32[] memory seen = new bytes32[](actions.length);
        console2.log("TreasuryCustodian", custodian);
        for (uint256 i; i < actions.length; ++i) {
            ApprovalAction memory instruction = actions[i];
            bytes32 action = keccak256(bytes(instruction.action));
            if (action != WITHDRAW && action != DEBT)
                revert TreasuryCustodianBatch_UnsupportedAction(instruction.action);
            address account = _resolveActionAddress(instruction.account);
            address token = _resolveActionAddress(instruction.token);
            // An approval has one desired final value in a batch. Reject duplicates
            // even when two environment keys resolve to the same address.
            bytes32 key = keccak256(abi.encode(action, account, token));
            for (uint256 j; j < i; ++j) {
                if (seen[j] == key)
                    revert TreasuryCustodianBatch_DuplicateApproval(
                        instruction.action,
                        account,
                        token
                    );
            }
            seen[i] = key;
            console2.log("Action", instruction.action);
            console2.log(instruction.account, account);
            console2.log(instruction.token, token);
            _addApprovalUpdate(
                custodian,
                treasury,
                action == WITHDRAW,
                account,
                token,
                instruction.amount
            );
        }
    }

    // Each instruction reads its current approval while constructing the batch off-chain.
    // forge-lint: disable-next-item(calls-loop)
    function _addApprovalUpdate(
        address custodian_,
        ITRSRYv1 treasury_,
        bool withdrawal_,
        address account_,
        address token_,
        uint256 desired_
    ) internal {
        uint256 current = withdrawal_
            ? treasury_.withdrawApproval(account_, token_)
            : treasury_.debtApproval(account_, token_);
        console2.log("Current approval (base units)", current);
        console2.log("Desired approval (base units)", desired_);

        // Withdrawal reductions saturate at zero, so a zero target can be cleared
        // regardless of intervening changes to the approval.
        if (withdrawal_ && desired_ == 0) {
            addToBatch(
                custodian_,
                abi.encodeCall(
                    ITreasuryCustodian.reduceWithdrawerApproval,
                    (account_, token_, type(uint256).max)
                )
            );
        } else if (desired_ > current) {
            uint256 delta = desired_ - current;
            addToBatch(
                custodian_,
                withdrawal_
                    ? abi.encodeCall(
                        ITreasuryCustodian.grantWithdrawerApproval,
                        (account_, token_, delta)
                    )
                    : abi.encodeCall(
                        ITreasuryCustodian.grantDebtorApproval,
                        (account_, token_, delta)
                    )
            );
        } else if (desired_ < current) {
            // Debtor approval reductions do not saturate; use the exact delta.
            uint256 delta = current - desired_;
            addToBatch(
                custodian_,
                withdrawal_
                    ? abi.encodeCall(
                        ITreasuryCustodian.reduceWithdrawerApproval,
                        (account_, token_, delta)
                    )
                    : abi.encodeCall(
                        ITreasuryCustodian.reduceDebtorApproval,
                        (account_, token_, delta)
                    )
            );
        } else {
            console2.log("Approval already equals desired amount, skipping");
        }
    }
}
