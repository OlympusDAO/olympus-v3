// SPDX-License-Identifier: LicenseRef-Chainlink-CCIP-1.5
// SPDX-FileCopyrightText: 2023 SmartContract Chainlink Limited SEZC
// SPDX-FileCopyrightText: Contributors to OlympusDAO
pragma solidity ^0.8.24;

/// @notice The token transfer fee setter of `EVM2EVMOnRamp 1.5`, which holds the fee entries of
///         its lane.
interface IEVM2EVMOnRampFeeConfig {
    /// @param token The token of the entry.
    /// @param minFeeUSDCents The minimum fee per token transfer, in multiples of 0.01 USD.
    /// @param maxFeeUSDCents The maximum fee per token transfer, in multiples of 0.01 USD.
    /// @param deciBps The fee on the transferred value, in multiples of 0.1 bps.
    /// @param destGasOverhead The gas that the on-ramp stamps as the `destGasAmount` of the
    ///        token, under which the off-ramp runs the release or mint.
    /// @param destBytesOverhead The data availability bytes of the pool return data.
    /// @param aggregateRateLimitEnabled Whether the token counts toward the aggregate rate limit.
    struct TokenTransferFeeConfigArgs {
        address token;
        uint32 minFeeUSDCents;
        uint32 maxFeeUSDCents;
        uint16 deciBps;
        uint32 destGasOverhead;
        uint32 destBytesOverhead;
        bool aggregateRateLimitEnabled;
    }

    /// @notice Writes the given token entries and removes the entries of the listed tokens.
    /// @param tokenTransferFeeConfigArgs The entries to write.
    /// @param tokensToUseDefaultFeeConfigs The tokens whose entries are removed.
    function setTokenTransferFeeConfig(
        TokenTransferFeeConfigArgs[] memory tokenTransferFeeConfigArgs,
        address[] memory tokensToUseDefaultFeeConfigs
    ) external;
}
