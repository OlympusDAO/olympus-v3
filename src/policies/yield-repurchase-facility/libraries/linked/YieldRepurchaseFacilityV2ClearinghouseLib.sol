// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Interfaces
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";

// Libraries
import {YieldRepurchaseFacilityV2AssetRegistryLib} from "src/policies/yield-repurchase-facility/libraries/linked/YieldRepurchaseFacilityV2AssetRegistryLib.sol";
import {YieldRepurchaseFacilityV2ClearinghouseReadLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ClearinghouseReadLib.sol";
import {YieldRepurchaseFacilityV2ValidationLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ValidationLib.sol";

// Modules
import {CHREGv1} from "src/modules/CHREG/CHREG.v1.sol";

/// @title YieldRepurchaseFacilityV2ClearinghouseLib
/// @notice An external library that owns the Clearinghouse records of the
///         YieldRepurchaseFacilityV2: the status of each Clearinghouse, the reserve of its
///         inclusion, and its receivables offset.
/// @dev The library is deployed separately and reached through `DELEGATECALL`, so the
///      storage parameters reference the calling facility's storage, and the events and the
///      errors belong to the facility interface. The offset bound and the conditions of an
///      exclusion are those of `YieldRepurchaseFacilityV2ValidationLib`, which the
///      configuration policy shares. The records are keyed by address and are not listed: the
///      Clearinghouses are those of the CHREG registry, which the calculator walks. The interest
///      is not computed here: the calculator reads the records through the getters of the
///      facility.
library YieldRepurchaseFacilityV2ClearinghouseLib {
    /// @notice The record of a Clearinghouse. The status and the offset are set independently:
    ///         an offset can be stored for a Clearinghouse of any status, and a change of the
    ///         status keeps it.
    /// @param status The status of the Clearinghouse; `Default` for an address without a
    ///        record.
    /// @param reserve The reserve token the Clearinghouse is included to; the zero address
    ///        unless `status` is `Included`: `exclude` and `reset` clear it.
    /// @param offset The cumulative offset applied to the `principalReceivables` of the
    ///        Clearinghouse.
    struct ClearinghouseRecord {
        IYieldRepurchaseFacilityV2.ClearinghouseStatus status;
        address reserve;
        uint256 offset;
    }

    /// @notice The Clearinghouse records of the facility.
    /// @param records The record of each Clearinghouse.
    struct Clearinghouses {
        mapping(address clearinghouse => ClearinghouseRecord record) records;
    }

    /// @notice Sets the cumulative receivables offset of a Clearinghouse.
    /// @dev The offset is validated against the live `principalReceivables` of the
    ///      Clearinghouse (`YieldRepurchaseFacilityV2ValidationLib`). The status of the
    ///      Clearinghouse is not read. Emits `ClearinghouseOffsetSet` for the facility.
    ///
    ///      Reverts if:
    ///      - `clearinghouse_` is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The remaining gas does not cover the `principalReceivables()` read
    ///        (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///      - `offset_` exceeds the current `principalReceivables`
    ///        (`IYieldRepurchaseFacilityV2_OffsetExceedsReceivables`).
    /// @param state_ The facility's Clearinghouse records storage.
    /// @param clearinghouse_ The Clearinghouse address.
    /// @param offset_ The new cumulative offset, in the receivables' units.
    function setOffset(
        Clearinghouses storage state_,
        address clearinghouse_,
        uint256 offset_
    ) external {
        YieldRepurchaseFacilityV2ValidationLib.requireOffsetWithinReceivables(
            clearinghouse_,
            offset_
        );

        state_.records[clearinghouse_].offset = offset_;
        emit IYieldRepurchaseFacilityV2.ClearinghouseOffsetSet(clearinghouse_, offset_);
    }

    /// @notice Includes a Clearinghouse to the reserve of a registered vault.
    /// @dev The stored offset of the Clearinghouse is not changed. A Clearinghouse of any
    ///      status is accepted, one included to another reserve as well. The registration of the
    ///      vault, the CHREG membership, and the two reads of the Clearinghouse are those of the
    ///      time of the call and are not checked again later. Emits `ClearinghouseStatusSet` for
    ///      the facility.
    ///
    ///      `reserve()` is read before `principalReceivables()`. A `reserve()` read that reverts
    ///      or runs out of gas leaves no state access behind (EIP-2929), so the receivables are
    ///      then read as the calculator reads those of an included Clearinghouse. A `reserve()`
    ///      read that returns without naming a reserve keeps its state accesses: receivables
    ///      that fit `CLEARINGHOUSE_READ_GAS_LIMIT` only after such a read are readable here,
    ///      while the calculator, which does not read `reserve()` of an included Clearinghouse,
    ///      counts them as zero.
    ///
    ///      Each of the two reads is made after a gas requirement, so it is handed its whole
    ///      gas limit, and the answer of the Clearinghouse does not depend on the gas the
    ///      inclusion was called with: with too little gas the inclusion reverts.
    ///
    ///      Reverts if, in this order:
    ///      - `reserve_` is the zero address (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The Clearinghouse is included to `reserve_`
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`).
    ///      - `reserve_` is not the reserve of a registered vault
    ///        (`IYieldRepurchaseFacilityV2_ReserveNotRegistered`).
    ///      - `clearinghouse_` is not present in the CHREG registry
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseNotInRegistry`).
    ///      - The remaining gas does not cover the `reserve()` read
    ///        (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///      - The Clearinghouse names a reserve (see
    ///        `YieldRepurchaseFacilityV2ClearinghouseReadLib.readNamedReserve`), `reserve_` or
    ///        another one (`IYieldRepurchaseFacilityV2_ClearinghouseNamesReserve`).
    ///      - The remaining gas does not cover the `principalReceivables()` read
    ///        (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///      - The `principalReceivables()` read fails (see
    ///        `YieldRepurchaseFacilityV2ClearinghouseReadLib`)
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseReceivablesNotReadable`). A zero value is
    ///        valid.
    /// @param state_ The facility's Clearinghouse records storage.
    /// @param registry_ The facility's asset registry storage.
    /// @param chreg_ The CHREG module.
    /// @param clearinghouse_ The Clearinghouse address.
    /// @param reserve_ The reserve token.
    function include(
        Clearinghouses storage state_,
        YieldRepurchaseFacilityV2AssetRegistryLib.Registry storage registry_,
        address chreg_,
        address clearinghouse_,
        address reserve_
    ) external {
        if (reserve_ == address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ZeroAddress();

        ClearinghouseRecord storage record = state_.records[clearinghouse_];
        // The reserve of a record is zero unless its status is `Included`, and `reserve_` is not
        // zero, so the comparison holds for a Clearinghouse included to `reserve_` alone
        if (record.reserve == reserve_)
            _revertStatusUnchanged(
                clearinghouse_,
                IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included
            );
        if (registry_.reserveVaults[reserve_] == address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ReserveNotRegistered(
                reserve_
            );
        _requireIncludable(chreg_, clearinghouse_);

        _setStatus(
            record,
            clearinghouse_,
            IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included,
            reserve_
        );
    }

    /// @notice Excludes a Clearinghouse.
    /// @dev The stored offset is not changed, and neither the Clearinghouse nor the CHREG module
    ///      is called: an address that the registry does not list is accepted. Emits
    ///      `ClearinghouseStatusSet` for the facility.
    ///
    ///      Reverts if:
    ///      - `clearinghouse_` is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The Clearinghouse is excluded
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`).
    /// @param state_ The facility's Clearinghouse records storage.
    /// @param clearinghouse_ The Clearinghouse address.
    function exclude(Clearinghouses storage state_, address clearinghouse_) external {
        ClearinghouseRecord storage record = state_.records[clearinghouse_];
        YieldRepurchaseFacilityV2ValidationLib.requireClearinghouseExcludable(
            clearinghouse_,
            record.status
        );

        _setStatus(
            record,
            clearinghouse_,
            IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded,
            address(0)
        );
    }

    /// @notice Returns an included or an excluded Clearinghouse to the default status.
    /// @dev The stored offset is not changed, and neither the Clearinghouse nor the CHREG module
    ///      is called. Emits `ClearinghouseStatusSet` for the facility.
    ///
    ///      Reverts if the status of the Clearinghouse is the default one
    ///      (`IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`).
    /// @param state_ The facility's Clearinghouse records storage.
    /// @param clearinghouse_ The Clearinghouse address.
    function reset(Clearinghouses storage state_, address clearinghouse_) external {
        ClearinghouseRecord storage record = state_.records[clearinghouse_];
        if (record.status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Default)
            _revertStatusUnchanged(
                clearinghouse_,
                IYieldRepurchaseFacilityV2.ClearinghouseStatus.Default
            );

        _setStatus(
            record,
            clearinghouse_,
            IYieldRepurchaseFacilityV2.ClearinghouseStatus.Default,
            address(0)
        );
    }

    /// @notice Stores the status of a Clearinghouse with the reserve of its inclusion and emits
    ///         `ClearinghouseStatusSet`.
    /// @param reserve_ The reserve of an `Included` status; the zero address for the two others.
    function _setStatus(
        ClearinghouseRecord storage record_,
        address clearinghouse_,
        IYieldRepurchaseFacilityV2.ClearinghouseStatus status_,
        address reserve_
    ) private {
        record_.status = status_;
        record_.reserve = reserve_;
        emit IYieldRepurchaseFacilityV2.ClearinghouseStatusSet(clearinghouse_, status_, reserve_);
    }

    /// @notice Reverts with `IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`.
    function _revertStatusUnchanged(
        address clearinghouse_,
        IYieldRepurchaseFacilityV2.ClearinghouseStatus status_
    ) private pure {
        revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged(
            clearinghouse_,
            status_
        );
    }

    /// @notice Validates a Clearinghouse for an inclusion: it is present in the CHREG registry,
    ///         it names no reserve, and its receivables are readable.
    /// @dev `reserve()` is read before `principalReceivables()`, as the calculator reads a
    ///      Clearinghouse with the default status. When no earlier call of the transaction
    ///      accessed the Clearinghouse, the two `reserve()` reads start from the same state
    ///      accesses (EIP-2929) and consume the same gas. The remaining gas is required to
    ///      cover each of the two reads (`requireClearinghouseReadGas` of
    ///      `YieldRepurchaseFacilityV2ValidationLib`), as the calculator requires it.
    ///
    ///      Reverts if, in this order:
    ///      - `clearinghouse_` is not present in the CHREG registry
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseNotInRegistry`).
    ///      - The remaining gas does not cover the `reserve()` read
    ///        (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///      - The Clearinghouse names a reserve
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseNamesReserve`).
    ///      - The remaining gas does not cover the `principalReceivables()` read
    ///        (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///      - The `principalReceivables()` read fails
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseReceivablesNotReadable`).
    function _requireIncludable(address chreg_, address clearinghouse_) private view {
        bool registered;
        CHREGv1 chreg = CHREGv1(chreg_);
        uint256 length = chreg.registryCount();
        for (uint256 i; i < length; ++i) {
            // The CHREG registry is append-only and grows only through permissioned activations
            // forge-lint: disable-next-line(calls-loop)
            if (chreg.registry(i) == clearinghouse_) {
                registered = true;
                break;
            }
        }
        if (!registered)
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ClearinghouseNotInRegistry(
                clearinghouse_
            );

        // Each read follows a gas requirement, so it is handed its whole gas limit whatever gas
        // the inclusion was called with. The first requirement keeps the gas of the caller from
        // changing what `reserve()` answers. The second one keeps the gas left after that read
        // from deciding what the read of the receivables is handed.
        YieldRepurchaseFacilityV2ValidationLib.requireClearinghouseReadGas();
        address namedReserve = YieldRepurchaseFacilityV2ClearinghouseReadLib.readNamedReserve(
            clearinghouse_
        );
        if (namedReserve != address(0))
            revert IYieldRepurchaseFacilityV2.IYieldRepurchaseFacilityV2_ClearinghouseNamesReserve(
                clearinghouse_,
                namedReserve
            );

        YieldRepurchaseFacilityV2ValidationLib.requireClearinghouseReadGas();
        // The value is not used: zero receivables are valid
        (bool receivablesRead, ) = YieldRepurchaseFacilityV2ClearinghouseReadLib
            .readPrincipalReceivables(clearinghouse_);
        if (!receivablesRead)
            revert IYieldRepurchaseFacilityV2
                .IYieldRepurchaseFacilityV2_ClearinghouseReceivablesNotReadable(clearinghouse_);
    }
}
