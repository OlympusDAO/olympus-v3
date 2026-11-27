// SPDX-License-Identifier: LicenseRef-Chainlink-CCIP-2.0
// SPDX-FileCopyrightText: 2026 SmartContract Chainlink Limited SEZC
// SPDX-FileCopyrightText: Contributors to OlympusDAO
pragma solidity ^0.8.24;

/// @notice The subset of the live `FeeQuoter 2.0.0` surface the fee budget reader uses. It
///         serves the 1.6.0 and the 2.0.0 on-ramps alike.
/// @dev The deployed `FeeQuoter 2.0.0` token transfer fee struct has four fields; the vendored
///      1.6.0 tree carries a six-field struct and must not be used here. The layouts follow
///      `smartcontractkit/chainlink-ccip`, tag `contracts-ccip-v2.0.0`, and are checked against
///      the return data before any field is read.
interface ICCIPFeeQuoter20 {
    /// @param feeUSDCents The minimum fee to charge per token transfer, in 0.01 USD.
    /// @param destGasOverhead The gas charged to execute the token transfer on the destination.
    /// @param destBytesOverhead The data availability bytes returned by the source pool.
    /// @param isEnabled Whether the token has a custom transfer fee entry.
    struct TokenTransferFeeConfig {
        uint32 feeUSDCents;
        uint32 destGasOverhead;
        uint32 destBytesOverhead;
        bool isEnabled;
    }

    /// @param isEnabled Whether the destination chain is enabled.
    /// @param maxDataBytes The maximum message data size.
    /// @param maxPerMsgGasLimit The maximum requestable execution gas.
    /// @param destGasOverhead The fixed message execution overhead (not the token budget).
    /// @param destGasPerPayloadByteBase The per-byte execution gas.
    /// @param chainFamilySelector The chain family identifier.
    /// @param defaultTokenFeeUSDCents The token fee for tokens without an entry.
    /// @param defaultTokenDestGasOverhead The token delivery budget for tokens without an entry.
    /// @param defaultTxGasLimit The default execution gas limit.
    /// @param networkFeeUSDCents The flat network fee.
    /// @param linkFeeMultiplierPercent The LINK fee discount multiplier.
    struct DestChainConfig {
        bool isEnabled;
        uint32 maxDataBytes;
        uint32 maxPerMsgGasLimit;
        uint32 destGasOverhead;
        uint8 destGasPerPayloadByteBase;
        bytes4 chainFamilySelector;
        uint16 defaultTokenFeeUSDCents;
        uint32 defaultTokenDestGasOverhead;
        uint32 defaultTxGasLimit;
        uint16 networkFeeUSDCents;
        uint8 linkFeeMultiplierPercent;
    }

    /// @notice Returns the token transfer fee entry of a token toward a destination chain.
    /// @param destChainSelector The chain selector of the destination.
    /// @param token The local token address.
    /// @return config The fee entry; `isEnabled` false means the chain default applies.
    function getTokenTransferFeeConfig(
        uint64 destChainSelector,
        address token
    ) external view returns (TokenTransferFeeConfig memory config);

    /// @notice Returns the configuration of a destination chain, including the default token
    ///         delivery gas budget.
    /// @param destChainSelector The chain selector of the destination.
    /// @return config The destination chain configuration.
    function getDestChainConfig(
        uint64 destChainSelector
    ) external view returns (DestChainConfig memory config);
}
