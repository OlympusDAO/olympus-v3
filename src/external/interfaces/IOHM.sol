// SPDX-License-Identifier: MIT
pragma solidity >=0.7.5 <0.9.0;

import {IERC20} from "./IERC20.sol";

/// @notice The minting and burning surface of the legacy OHM token.
interface IOHM is IERC20 {
    function mint(address account_, uint256 amount_) external;

    function burn(uint256 amount) external;

    function burnFrom(address account_, uint256 amount_) external;
}
