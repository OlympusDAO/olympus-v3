// SPDX-License-Identifier: MIT AND LicenseRef-LayerZero-BUSL-1.1
// SPDX-FileCopyrightText: 2022 asnared
// SPDX-FileCopyrightText: 2022 LayerZero Labs Ltd
pragma solidity ^0.8.0;

/// @notice The subset of the LayerZero endpoint ABI used by the Pigeon helper.
interface ILayerZeroEndpoint {
    function receivePayload(
        uint16 _srcChainId,
        bytes calldata _srcAddress,
        address _dstAddress,
        uint64 _nonce,
        uint256 _gasLimit,
        bytes calldata _payload
    ) external;

    function estimateFees(
        uint16 _dstChainId,
        address _userApplication,
        bytes calldata _payload,
        bool _payInZRO,
        bytes calldata _adapterParam
    ) external returns (uint256 nativeFee, uint256 zroFee);
}
