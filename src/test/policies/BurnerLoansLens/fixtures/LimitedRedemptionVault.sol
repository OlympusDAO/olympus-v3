// SPDX-License-Identifier: Unlicense
pragma solidity >=0.8.24;

import {IERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {MockERC4626} from "src/test/mocks/MockERC4626.sol";

contract LimitedRedemptionVault is MockERC4626 {
    uint256 internal constant _REDEMPTION_LIMIT = 1_000e6;

    constructor(IERC20 asset_) MockERC4626(asset_, "Limited vault", "V") {}

    function maxRedeem(address owner_) public view override returns (uint256) {
        uint256 shares = super.maxRedeem(owner_);
        return shares > _REDEMPTION_LIMIT ? _REDEMPTION_LIMIT : shares;
    }
}
