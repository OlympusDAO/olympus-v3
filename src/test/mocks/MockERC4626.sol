// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin-5.7.0/token/ERC20/ERC20.sol";
import {ERC4626} from "@openzeppelin-5.7.0/token/ERC20/extensions/ERC4626.sol";

/// @notice Test vault with a configurable name and symbol.
contract MockERC4626 is ERC4626 {
    /// @notice Create a vault backed by the given asset.
    ///
    /// @param asset_  Underlying asset
    /// @param name_   Name of the vault token
    /// @param symbol_ Symbol of the vault token
    constructor(
        IERC20 asset_,
        string memory name_,
        string memory symbol_
    ) ERC20(name_, symbol_) ERC4626(asset_) {}
}
