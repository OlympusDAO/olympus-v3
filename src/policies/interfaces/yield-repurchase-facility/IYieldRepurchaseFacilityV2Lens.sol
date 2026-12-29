// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

// Interfaces
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";

/// @title IYieldRepurchaseFacilityV2Lens
/// @notice The derived read-only views of the multi-asset Yield Repurchase Facility
///         (YRF) policy: the live yield projection, the protocol reserve balance, the
///         buyback pools and the daily bid preview, the vault markets, the Clearinghouse
///         component of the yield, and the price gate.
/// @dev A lens holds no state: every view reads the raw getters of one facility, the
///      registered vaults, the treasury, the Clearinghouse registry, the Clearinghouse
///      interest calculator of the facility, and the bond auctioneer at the time of the call,
///      and computes through the formulas of the facility. The price gate is the evaluation of
///      the facility itself, forwarded. A view reverts where the read it mirrors
///      reverts, for example `getNextYield` for an unregistered vault. Amount
///      conventions are those of `IYieldRepurchaseFacilityV2`.
interface IYieldRepurchaseFacilityV2Lens {
    // ============ ERRORS ============ //

    /// @notice Thrown when the facility supplied at construction is the zero address.
    error IYieldRepurchaseFacilityV2Lens_ZeroAddress();

    /// @notice Thrown when the gas remaining before a read whose failure is part of the answer
    ///         does not cover the gas limit of that read: a read of a Clearinghouse, a call of the
    ///         Clearinghouse interest calculator, or a preview of a vault whose failure the daily
    ///         cycle absorbs. The read could then fail for lack of gas, and the failure be reported
    ///         as one of the contract. Repeated with more gas, the view is answered.
    /// @param required The gas required before the read, in gas units.
    /// @param available The gas remaining before the read, in gas units.
    error IYieldRepurchaseFacilityV2Lens_InsufficientReadGas(uint256 required, uint256 available);

    // ============ STRUCTS ============ //

    /// @notice The buyback pool of a vault: the facility's balances of the vault's
    ///         shares and of its reserve token, and an estimate of their value.
    /// @param heldShares The facility's balance of the share token, in share units.
    /// @param heldReserve The facility's balance of the reserve token, in reserve units.
    /// @param value An estimate of the reserve value of the pool: the held reserve at
    ///        face value plus the value of the held shares by the redemption class of
    ///        the vault (floor), in reserve units. It is not the input of the daily
    ///        cycle: for a sell-shares asset the cycle wraps the reserve first, and the
    ///        value after the wrap can differ by the rounding of `previewDeposit`. The
    ///        expected bid is given by `previewDailyBid`.
    struct BuybackPool {
        uint256 heldShares;
        uint256 heldReserve;
        uint256 value;
    }

    /// @notice The record, the reads, and the weekly interest of one Clearinghouse of the CHREG
    ///         registry.
    /// @param clearinghouse The Clearinghouse address.
    /// @param status The status of the Clearinghouse in the facility.
    /// @param namedReserve The token the Clearinghouse names through `reserve()`, whatever its
    ///        status, or the zero address when it names none (see
    ///        `IYieldRepurchaseFacilityV2.ClearinghouseStatus`). The facility does not read it
    ///        for an included Clearinghouse. For such an entry it is read after the receivables,
    ///        so a `reserve()` that fits its gas limit only after them names a token here and
    ///        none at a first access.
    /// @param reserve The reserve token the Clearinghouse is counted for: `namedReserve` for
    ///        the default status, the reserve of the inclusion for an included Clearinghouse,
    ///        and the zero address for an excluded one and for one with the default status that
    ///        names none.
    /// @param vault The vault the facility registers for `reserve`, which is credited the
    ///        interest; the zero address when no vault is registered for it or `reserve` is the
    ///        zero address, and nothing is credited.
    /// @param receivables The `principalReceivables` of the Clearinghouse, or zero when the
    ///        read fails.
    /// @param receivablesReadable Whether the `principalReceivables` read succeeded: a zero
    ///        `receivables` with the flag set is the value of the Clearinghouse. With the flag
    ///        unset the Clearinghouse adds no interest.
    /// @param offset The cumulative receivables offset stored by the facility.
    /// @param interest The weekly interest the calculator of the facility reports for the
    ///        Clearinghouse, in units of `reserve`, before the cap of the vault; zero when
    ///        `reserve` is the zero address, no calculator is set, or the call fails.
    struct ClearinghouseEntry {
        address clearinghouse;
        IYieldRepurchaseFacilityV2.ClearinghouseStatus status;
        address namedReserve;
        address reserve;
        address vault;
        uint256 receivables;
        bool receivablesReadable;
        uint256 offset;
        uint256 interest;
    }

    // ============ VIEW FUNCTIONS ============ //

    /// @notice Returns the facility the lens reads.
    /// @return The facility address.
    function facility() external view returns (address);

    /// @notice Returns the yield a weekly reset running now would project for the vault,
    ///         and whether that reset would defer the week of the vault: the vault yield
    ///         accrued since the snapshots, plus the Clearinghouse interest credited to the
    ///         vault (see `getClearinghouseYield`), multiplied by the vault's buyback share.
    /// @dev This is a live projection; the stored next yield is available through
    ///      `getAssetConfig` of the facility. The projection applies the rate change
    ///      since the last weekly reset to the balance snapshot taken at that reset:
    ///      protocol balance changes made after the snapshot do not enter the projection
    ///      until the following reset, and a stored projection overstated by an outflow
    ///      can be lowered through `decreaseNextYield`.
    ///
    ///      `deferred` is set when the vault's conversion rate is below the stored rate
    ///      snapshot (`lastConversionRate` of `getAssetConfig`), the condition under which
    ///      the weekly reset defers the week of the vault (see `WeeklyResetDeferred`). The
    ///      returned yield is then zero: a deferred reset projects no yield and does not credit
    ///      the Clearinghouse interest. The stored
    ///      next yield of the vault is left unchanged by such a reset and is read through
    ///      `getAssetConfig` of the facility. At a rate equal to or above the snapshot the flag
    ///      is unset.
    ///
    ///      The returned yield is not limited to the weekly yield cap of the vault
    ///      (`weeklyYieldCap` of `getAssetConfig`), as the stored next yield is not: the reset
    ///      stores the projection in full, and the cap applies when a later reset withdraws it
    ///      together with the unfunded yield.
    ///
    ///      The weekly reset passes over a disabled asset. For one, the view returns the vault
    ///      yield since the stored snapshots without Clearinghouse interest.
    ///
    ///      A calculator that fails leaves the projection without the Clearinghouse interest, as
    ///      it leaves the weekly reset. The view does not report the failure:
    ///      `getClearinghouseYield` does.
    ///
    ///      Reverts with `IYieldRepurchaseFacilityV2_AssetNotRegistered` for an
    ///      unregistered vault, and with `IYieldRepurchaseFacilityV2Lens_InsufficientReadGas` when
    ///      the calculator is to be called and the gas left does not cover its gas limit.
    /// @param vault_ The registered vault.
    /// @return yield The projected yield, in reserve units; zero when `deferred` is set.
    /// @return deferred Whether a weekly reset running now would defer the week of the
    ///         vault.
    function getNextYield(address vault_) external view returns (uint256 yield, bool deferred);

    /// @notice Returns the reserve value of the protocol-held shares of a vault: the balances
    ///         of its share token held by the treasury and by the active Clearinghouses, valued
    ///         by the redemption class of the vault (floor).
    /// @dev Reverts with `IYieldRepurchaseFacilityV2_AssetNotRegistered` for an
    ///      unregistered vault.
    /// @param vault_ The registered vault.
    /// @return balance The reserve value, in reserve units.
    function getReserveBalance(address vault_) external view returns (uint256 balance);

    /// @notice Returns the Clearinghouse interest a weekly reset running now would credit to a
    ///         vault, before the buyback share, and the answer of the calculator behind it.
    /// @dev The interest is that of the Clearinghouses counted for the reserve of the vault,
    ///      read from the calculator of the facility with the gas limit of the weekly reset,
    ///      together with the number of those Clearinghouses and the length of the CHREG
    ///      registry the calculator walked. The credited amount is the smaller of that interest
    ///      and the Clearinghouse yield cap of the vault, and zero when the call of the
    ///      calculator fails. When the call is answered, `yield`, `counted`, and
    ///      `registryLength` are the values the weekly reset would emit with
    ///      `ClearinghouseYieldCredited`.
    ///
    ///      The view reads the CHREG module and the Clearinghouses as the first access of its
    ///      call, at the gas cost of a first access (EIP-2929). A weekly reset reads the same
    ///      state at that cost or at a lower one: the reset of a vault follows the state
    ///      accesses the beat has made before it, the reset of another vault included. The
    ///      longest registry the calculator answers for within its gas limit is therefore the
    ///      same or shorter for the view than for the weekly reset: `failed` can be set for a
    ///      registry the weekly reset is still answered for, and a view that is answered means
    ///      that the weekly reset is answered for the same state, with the same values.
    ///
    ///      All the values are zero, and the calculator is not called, when the asset is
    ///      disabled, its cap is zero, or no calculator is set. A deferral of the week of the
    ///      vault, with which nothing is credited, is reported by `getNextYield` and not applied
    ///      here.
    ///
    ///      Reverts with `IYieldRepurchaseFacilityV2_AssetNotRegistered` for an
    ///      unregistered vault, and with `IYieldRepurchaseFacilityV2Lens_InsufficientReadGas` when
    ///      the calculator is to be called and the gas left does not cover its gas limit: `failed`
    ///      is not set for lack of gas of the caller.
    /// @param vault_ The registered vault.
    /// @return yield The credited interest, in reserve units.
    /// @return interest The interest the calculator reports, in reserve units; zero when
    ///         `failed` is set.
    /// @return counted The number of Clearinghouses the calculator counts for the reserve of the
    ///         vault; zero when `failed` is set.
    /// @return registryLength The number of entries of the CHREG registry the calculator
    ///         walked; zero when `failed` is set.
    /// @return failed Whether the call of the calculator made by the view failed. The weekly
    ///         reset emits `ClearinghouseYieldFailed` when its own call fails, which the view
    ///         reports as well, and can be answered where the view fails.
    function getClearinghouseYield(
        address vault_
    )
        external
        view
        returns (
            uint256 yield,
            uint256 interest,
            uint256 counted,
            uint256 registryLength,
            bool failed
        );

    /// @notice Returns the record, the reads, and the weekly interest of each Clearinghouse of
    ///         the CHREG registry, in registry order.
    /// @dev Every entry of the registry is listed, whatever its status. An entry adds to the
    ///      interest of a vault when its `reserve` is the reserve of that vault: the entries
    ///      with a zero `vault` are counted for no registered vault and are credited nothing.
    ///      The interest is reported per Clearinghouse, before the cap of the vault and whether
    ///      or not the asset of the vault is enabled. `reserve()` and `principalReceivables()`
    ///      are read from every entry, an excluded one included, each with the gas limit of the
    ///      reads of the facility. A Clearinghouse with a status in the facility that the
    ///      registry does not list, which a replacement of the CHREG module can cause, is not
    ///      listed: its status is returned by `clearinghouseStatus` of the facility.
    ///
    ///      The gas of a getter depends on the state accessed before it in the transaction
    ///      (EIP-2929), so a getter can fit its gas limit after another read and exceed it without
    ///      one. The reads of an entry follow the order of the calculator for its status:
    ///      `reserve`, `interest`, and, for an entry with a non-zero `reserve`,
    ///      `receivablesReadable` are what the calculator finds in a call in which the
    ///      Clearinghouse was not accessed before. The calculator does not read the receivables
    ///      of an entry with a zero `reserve`; for one they are read after `reserve()`, and an
    ///      inclusion of the Clearinghouse, after which they are read without it, can change
    ///      whether they are readable.
    ///
    ///      Reverts with `IYieldRepurchaseFacilityV2Lens_InsufficientReadGas` when the gas left
    ///      before a read of a Clearinghouse or a call of the calculator does not cover the gas
    ///      limit of the read: an entry does not report a missing reserve, unreadable receivables,
    ///      or a zero interest for lack of gas of the caller.
    /// @return breakdown The per-entry breakdown.
    function getClearinghouseBreakdown()
        external
        view
        returns (ClearinghouseEntry[] memory breakdown);

    /// @notice Returns the buyback pool of a vault: the facility's balances of the
    ///         vault's shares and reserve token, and an estimate of their reserve value.
    /// @dev Reverts with `IYieldRepurchaseFacilityV2_AssetNotRegistered` for an
    ///      unregistered vault.
    /// @param vault_ The registered vault.
    /// @return pool The buyback pool.
    function getBuybackPool(address vault_) external view returns (BuybackPool memory pool);

    /// @notice Previews the capacity of the market the next daily cycle would open for
    ///         the vault from the pool held now, and the number of daily cycles that
    ///         cycle would see remaining in the week.
    /// @dev The preview sizes the bid as the daily cycle does: the pool value divided by
    ///      the remaining daily cycles (floor), with the idle reserve of a sell-shares
    ///      asset counted as the shares its deposit would mint, and the reserve shortfall
    ///      of a reserve-paying asset counted as covered by the redeem of the held shares.
    ///      The remaining daily cycles are derived from the epoch counter: the next epoch
    ///      that is a multiple of three, with the weekly reset wrapping the counter to
    ///      zero. A zero capacity means the cycle would open no market.
    ///
    ///      A failure of a read of the vault has the effect it has in the cycle:
    ///      - The cycle reads `previewDeposit` of the idle reserve inside the wrap, and
    ///        `previewRedeem` of the shares redeemed for the shortfall inside the redeem. When
    ///        that read fails, the cycle emits `ReserveWrapFailed` or `RedeemFailed` and goes on
    ///        with the shares or the reserve it holds. The preview counts zero for the read.
    ///      - Any other read of the vault that reverts makes the cycle skip the vault. The view
    ///        reverts with the revert data of the read, which `DailyCycleSkipped` carries as its
    ///        `reason`, truncated.
    ///
    ///      The capacity is zero as well while the conversion rate of the vault is below its
    ///      rate snapshot by more than the tolerance of the daily cycle, 0.1% plus two units:
    ///      the cycle is then skipped (see `DailyCycleSkipped`). When the beat performs the
    ///      weekly reset, the comparison gives the same answer: such a rate defers the reset,
    ///      which leaves the snapshot in place.
    ///
    ///      The preview reads the pool held now and differs from the bid the beat sizes
    ///      when:
    ///      - the wrap or the redeem fails in the cycle although the vault answers its preview,
    ///        for example because the deposit or the redeem itself reverts: the bid is then lower;
    ///      - the wrap or the redeem succeeds in the cycle although its preview fails for the view:
    ///        a preview that exceeds the step gas limit here can fit it in a beat, in which the
    ///        state it reads has been accessed before (EIP-2929): the bid is then higher;
    ///      - the vault mints more shares or pays more reserve than it previews: the cycle counts
    ///        what it has received, and the bid can be higher;
    ///      - the wrap rounds the minted shares down, which raises the conversion rate the cycle
    ///        sizes the bid at: for a vault that values its shares pro rata, the bid differs by at
    ///        most the share units that one unit of the reserve is worth, rounded up;
    ///      - the beat performs the weekly reset: the funding withdrawn from the treasury
    ///        before the daily cycle is not counted;
    ///      - purchased OHM is waiting to be burned: for the backing vault, the shares the
    ///        burn adds to the pool before the daily cycle are not counted.
    ///
    ///      The preview sizes the bid alone. It does not tell whether the cycle runs or opens the
    ///      market: the asset can be disabled, the price gate closed (see `priceGate`), the price
    ///      of the reserve unreadable, the creation of the market rejected, or the step gas limit
    ///      too low for the cycle, for example after a preview that consumed the gas of the step.
    ///
    ///      Reverts with `IYieldRepurchaseFacilityV2_AssetNotRegistered` for an unregistered
    ///      vault, and with `IYieldRepurchaseFacilityV2Lens_InsufficientReadGas` when the gas left
    ///      before one of the two previews of the first case does not cover the step gas limit of
    ///      the facility, with which the preview is read: a preview is not counted as zero for
    ///      lack of gas of the caller.
    /// @param vault_ The registered vault.
    /// @return capacity The previewed market capacity, in payout token units: the share
    ///         amount for a sell-shares asset, the reserve amount otherwise.
    /// @return daysRemaining The number of daily cycles remaining in the week at the
    ///         next daily cycle, including that one, in the range `[1, 7]`.
    function previewDailyBid(
        address vault_
    ) external view returns (uint256 capacity, uint256 daysRemaining);

    /// @notice Returns the tracked bond market of a vault and whether the auctioneer
    ///         reports it live.
    /// @dev The tracked market is the only purchasable market of the vault. `live` is
    ///      false when no market is tracked.
    /// @param vault_ The vault.
    /// @return tracked Whether a market is tracked for the vault.
    /// @return marketId The tracked market id; zero when none is tracked.
    /// @return live Whether the auctioneer reports the tracked market live.
    function getVaultMarket(
        address vault_
    ) external view returns (bool tracked, uint256 marketId, bool live);

    /// @notice Returns the reserve token of the vault that funds a market created by the
    ///         facility on its current bond auctioneer.
    /// @dev When the registration of the vault cannot be read for another reason than its absence,
    ///      for example for lack of gas of the caller, the view reverts and does not report the
    ///      zero address.
    /// @param marketId_ The market ID.
    /// @return reserve The reserve token, or the zero address when the market was not
    ///         created by the facility on the current bond auctioneer, or when its vault is no
    ///         longer registered: de-registered, or replaced by another vault.
    function marketReserve(uint256 marketId_) external view returns (address reserve);

    /// @notice Returns the price gate of the daily cycles at the prices of the current block:
    ///         whether the OHM price denominated in the backing reserve is at or above a
    ///         non-zero backing value, and the two values compared.
    /// @dev The answer is that of `IYieldRepurchaseFacilityV2View.evaluatePriceGate`, the
    ///      evaluation a daily cycle of `IYieldRepurchaseFacilityV2Write.execute` runs. In the block of a beat the
    ///      OHM price is the observation the PRICE module stored for OHM in that block, and in a
    ///      block without an observation it is the current OHM price of the module. The two
    ///      differ by the moving average when the module includes it in the current OHM price.
    ///
    ///      The view reverts when the gate cannot be evaluated, with the revert data of the
    ///      evaluation: no backing vault is designated, a price of OHM or of the backing
    ///      reserve cannot be resolved, for example because of a stale feed, the backing
    ///      oracle does not report the facility's Kernel through a readable `kernel()`, its
    ///      `isEnabled()` is not readable, or its `backing()` read reverts. A daily cycle
    ///      does not revert for these reasons: it emits `PriceGateEvaluationFailed` with
    ///      the same data, truncated, and opens no markets. The backing is zero, and the
    ///      gate closed, while the backing oracle is not an active policy of the facility's
    ///      Kernel or is disabled. A daily cycle that finds the gate closed emits
    ///      `PriceGateClosed` with the `gatePrice` and `backing` it compared.
    /// @return open Whether the daily cycles open markets.
    /// @return gatePrice The OHM price denominated in the backing reserve, in oracle decimals.
    /// @return backing The backing value the gate compares against, in 18 decimals: the
    ///         value the backing oracle reports (USD per OHM), not converted at the price
    ///         of the backing reserve.
    function priceGate() external view returns (bool open, uint256 gatePrice, uint256 backing);
}
