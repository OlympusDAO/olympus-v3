// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {IERC4626} from "@openzeppelin-5.7.0/interfaces/IERC4626.sol";
import {OwnedERC20} from "src/external/OwnedERC20.sol";
import {ChainUtils} from "src/scripts/ops/lib/ChainUtils.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Mint test tokens or deposit them into test vaults on a testnet.
contract MockTokenBatch is MultipleActionBatchScript {
    /// @notice Thrown when the chain is not a supported testnet.
    error MockTokenBatch_NotTestnet();

    /// @inheritdoc MultipleActionBatchScript
    /// @dev Reverts on production chains.
    function _buildActions() internal override {
        if (!ChainUtils._isTestnetChain(chain)) revert MockTokenBatch_NotTestnet();
        _buildNamedActions(_buildAction);
    }

    /// @notice Build a mint or vault deposit action.
    /// @dev A deposit adds the exact token approval before the vault call.
    /// @dev Reverts for unsupported actions.
    ///
    /// @param action_ Name of the action
    /// @param path_   Path to its args
    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        if (action == keccak256("mint")) {
            address token = _readActionAddress(path_, "token");
            address recipient = _readActionAddress(path_, "recipient");
            uint256 amount = _readActionUint256(path_, "amount");
            addToBatch(token, abi.encodeCall(OwnedERC20.mint, (recipient, amount)));
        } else if (action == keccak256("deposit")) {
            address vault = _readActionAddress(path_, "vault");
            address recipient = _readActionAddress(path_, "recipient");
            uint256 amount = _readActionUint256(path_, "amount");
            address asset = IERC4626(vault).asset();
            addToBatch(asset, abi.encodeCall(IERC20.approve, (vault, amount)));
            addToBatch(vault, abi.encodeCall(IERC4626.deposit, (amount, recipient)));
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }
}
