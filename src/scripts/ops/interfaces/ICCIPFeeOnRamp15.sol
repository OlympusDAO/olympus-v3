// SPDX-License-Identifier: LicenseRef-Chainlink-CCIP-1.5
// SPDX-FileCopyrightText: 2023 SmartContract Chainlink Limited SEZC
// SPDX-FileCopyrightText: Contributors to OlympusDAO
pragma solidity ^0.8.24;

/// @notice The subset of the live `EVM2EVMOnRamp 1.5.0` surface the fee budget reader uses.
/// @dev A 1.5 lane has no fee quoter; both the per-token entry and the default sit on the
///      lane's dedicated on-ramp. The layouts follow
///      `smartcontractkit/ccip` release/contracts-ccip-1.5.0; the 1.5 sources are not vendored.
interface ICCIPFeeOnRamp15 {
    /// @param minFeeUSDCents The minimum fee per token transfer, in 0.01 USD.
    /// @param maxFeeUSDCents The maximum fee per token transfer, in 0.01 USD.
    /// @param deciBps The basis point fee in 0.1 bps.
    /// @param destGasOverhead The gas charged to execute the token transfer on the destination.
    /// @param destBytesOverhead The data availability bytes returned by the source pool.
    /// @param aggregateRateLimitEnabled Whether the transfer counts toward the aggregate limiter.
    /// @param isEnabled Whether the token has a custom transfer fee entry.
    struct TokenTransferFeeConfig {
        uint32 minFeeUSDCents;
        uint32 maxFeeUSDCents;
        uint16 deciBps;
        uint32 destGasOverhead;
        uint32 destBytesOverhead;
        bool aggregateRateLimitEnabled;
        bool isEnabled;
    }

    /// @param router The local router.
    /// @param maxNumberOfTokensPerMsg The token count cap per message.
    /// @param destGasOverhead The fixed message execution overhead (not the token budget).
    /// @param destGasPerPayloadByte The per-byte execution gas.
    /// @param destDataAvailabilityOverheadGas The data availability overhead.
    /// @param destGasPerDataAvailabilityByte The per-byte data availability gas.
    /// @param destDataAvailabilityMultiplierBps The data availability multiplier.
    /// @param priceRegistry The 1.2.0 price registry quoting this lane.
    /// @param maxDataBytes The maximum message data size.
    /// @param maxPerMsgGasLimit The maximum requestable execution gas.
    /// @param defaultTokenFeeUSDCents The token fee for tokens without an entry.
    /// @param defaultTokenDestGasOverhead The token delivery budget for tokens without an entry.
    /// @param enforceOutOfOrder Whether out-of-order execution is mandatory.
    struct DynamicConfig {
        address router;
        uint16 maxNumberOfTokensPerMsg;
        uint32 destGasOverhead;
        uint16 destGasPerPayloadByte;
        uint32 destDataAvailabilityOverheadGas;
        uint16 destGasPerDataAvailabilityByte;
        uint16 destDataAvailabilityMultiplierBps;
        address priceRegistry;
        uint32 maxDataBytes;
        uint32 maxPerMsgGasLimit;
        uint16 defaultTokenFeeUSDCents;
        uint32 defaultTokenDestGasOverhead;
        bool enforceOutOfOrder;
    }

    /// @notice Returns the token transfer fee entry of a token on this lane.
    /// @param token The local token address.
    /// @return config The fee entry; `isEnabled` false means the lane default applies.
    function getTokenTransferFeeConfig(
        address token
    ) external view returns (TokenTransferFeeConfig memory config);

    /// @notice Returns the dynamic configuration of the on-ramp, including the default token
    ///         delivery gas budget.
    /// @return config The dynamic configuration.
    function getDynamicConfig() external view returns (DynamicConfig memory config);
}
