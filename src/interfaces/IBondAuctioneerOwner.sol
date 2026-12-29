// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IBondAuctioneerOwner
/// @notice The owner getter of the Bond Protocol auctioneer, which `IBondAuctioneer` does not
///         declare.
interface IBondAuctioneerOwner {
    /// @notice Returns the owner of the auctioneer: the account that authorizes market
    ///         callbacks.
    /// @return auctioneerOwner The owner address.
    function owner() external view returns (address auctioneerOwner);
}
