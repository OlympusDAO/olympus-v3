// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title YieldRepurchaseFacilityV2Constants
/// @notice Shared compile-time constants of the YieldRepurchaseFacilityV2, its linked
///         libraries, its Heart task, and its configuration policies.
/// @dev The constants that only one contract uses, such as the bond market shape of
///      `YieldRepurchaseFacilityV2BondMarketLib`, the interest rate of
///      `YieldRepurchaseFacilityV2ClearinghouseCalculator`, the module keycodes of
///      `YieldRepurchaseFacilityV2DependenciesLib`, or the `enable` payload layout of the
///      facility, stay with that contract.
library YieldRepurchaseFacilityV2Constants {
    // ============ SCALES ============ //

    /// @notice Base of the power-of-ten decimal scales: one whole unit of a value with
    ///         `decimals` decimals is `DECIMAL_BASE ** decimals`.
    uint256 internal constant DECIMAL_BASE = 10;

    /// @notice Precision denominator of the percentage parameters (`1e18` = 100%): the
    ///         yield buyback share, the initial discount, and the max price premium.
    uint256 internal constant ONE_HUNDRED_PERCENT = 1e18;

    /// @notice Decimals of the backing value, and therefore the decimals both the
    ///         `PRICE` module and the backing oracle must report so that the oracle
    ///         price can be compared against the backing.
    uint8 internal constant BACKING_DECIMALS = 18;

    /// @notice Maximum reserve token decimals supported when adding a vault.
    /// @dev The backing amount of the burned OHM is scaled down from the backing
    ///      decimals to the reserve decimals, so a reserve cannot carry more decimals
    ///      than the backing.
    uint8 internal constant MAX_RESERVE_DECIMALS = BACKING_DECIMALS;

    // ============ SCHEDULE ============ //

    /// @notice Number of epochs per day.
    uint48 internal constant EPOCHS_PER_DAY = 3;

    /// @notice Number of days per week.
    uint256 internal constant DAYS_PER_WEEK = 7;

    /// @notice Number of epochs per week (3 per day * 7 days).
    uint48 internal constant EPOCH_LENGTH = 21;

    // ============ PARAMETER BOUNDS ============ //

    /// @notice Exclusive upper bound of the re-enable grace window: the window must be
    ///         strictly shorter than one weekly cycle.
    uint32 internal constant MAX_GRACE_PERIOD = 7 days;

    /// @notice Upper bound of the max price premium (`1e18` = 100%), inclusive.
    /// @dev The bound guards against a mis-entered value; it is not an economic limit.
    ///      The premium caps the payout at `oraclePrice * (1 + maxPricePremium)`, so the
    ///      bound caps that payout at 11x the oracle price, far above any usable market
    ///      ceiling. The premium only lowers the market's minimum price, so no premium
    ///      magnitude can overflow the market pricing.
    uint256 internal constant MAX_PRICE_PREMIUM_LIMIT = 10e18;

    /// @notice Lower bound of the step gas limit, inclusive, in gas units.
    /// @dev The bound guards against a mis-entered value. It stands above the gas that the
    ///      costliest step of a vault of the launch configuration needed on a mainnet fork: a
    ///      daily cycle that reads feeds of its reserve not accessed earlier in the transaction,
    ///      wraps an idle reserve, closes the previous market, and creates a market on bond
    ///      contracts not accessed earlier in the transaction either. It is derived from a step
    ///      that reads the feeds of its reserve first because the configuration of OHM in the
    ///      PRICE module, which can change, decides whether the transaction has accessed them
    ///      before.
    ///
    ///      The bound does not guarantee that a step fits into the limit: the gas a step needs
    ///      depends on the vault, on the feeds the PRICE module resolves for the reserve, on
    ///      which of them the transaction has accessed before the step, and on the bond
    ///      contracts. A step that does not fit is skipped at each beat until the limit is
    ///      raised.
    ///
    ///      The evaluation of the price gate does not enter the derivation. It prices OHM with
    ///      the observation of the block in a beat made through `OlympusHeart`, while the PRICE
    ///      module stores observations for OHM, and then takes less gas than the daily cycle
    ///      above. Without an observation of the block it reads the feeds of OHM as well, and the
    ///      bound does not cover it: the gate is then not evaluated and no market opens.
    uint32 internal constant MIN_STEP_GAS_LIMIT = 900_000;

    /// @notice Upper bound of the step gas limit, inclusive, in gas units.
    /// @dev A beat runs up to `2 * N + 2` isolated steps for `N` enabled vaults: the weekly
    ///      reset and the daily cycle of each vault, the processing of the purchased OHM, and
    ///      the evaluation of the price gate. Each step can consume the whole limit, so the bound
    ///      caps the gas a beat can be made to consume.
    uint32 internal constant MAX_STEP_GAS_LIMIT = 5_000_000;

    /// @notice Upper bound of the gas reserve of the Heart task, inclusive, in gas units.
    /// @dev The bound guards against a mis-entered value. The reserve is kept from the facility at
    ///      each beat, so a reserve near the gas a beat can carry leaves the facility without gas.
    uint32 internal constant MAX_TASK_GAS_RESERVE = 5_000_000;

    /// @notice Upper bound of the skip delay of the Heart task, inclusive, in seconds.
    /// @dev The delay is the longest time a facility that needs more gas than a beat can supply
    ///      holds the Heart past the time a beat is due, so the bound caps that time.
    uint32 internal constant MAX_TASK_SKIP_DELAY = 1 hours;

    // ============ RATE SNAPSHOT CHECKS ============ //

    /// @notice Divisor of the relative part of the tolerance with which a treasury withdrawal and
    ///         the rate of a daily cycle are compared with the rate snapshot of a vault: one
    ///         thousandth (0.1%) of the value the snapshot gives, rounded down.
    uint256 internal constant SNAPSHOT_TOLERANCE_DIVISOR = 1_000;

    /// @notice Absolute part of that tolerance, in units of the compared value: shares, reserve
    ///         units, or reserve units per whole share.
    /// @dev The relative part is zero for a value below `SNAPSHOT_TOLERANCE_DIVISOR`, while the
    ///      conversions of a vault round by single units whatever the amount.
    uint256 internal constant SNAPSHOT_TOLERANCE_UNITS = 2;

    // ============ CLEARINGHOUSES ============ //

    /// @notice The period the facility asks the calculator to compute the interest of: one week,
    ///         the period of one weekly reset.
    uint256 internal constant CLEARINGHOUSE_INTEREST_PERIOD = 1 weeks;

    /// @notice Gas limit of one read of a Clearinghouse, `reserve()` or `principalReceivables()`,
    ///         in gas units.
    /// @dev `reserve()` of a deployed Clearinghouse returns an immutable value, and
    ///      `principalReceivables()` reads one storage slot. The limit keeps a Clearinghouse that
    ///      consumes all the gas it is handed from consuming the gas of the others.
    uint256 internal constant CLEARINGHOUSE_READ_GAS_LIMIT = 20_000;

    /// @notice Gas limit of the call of the Clearinghouse interest calculator, in gas units.
    /// @dev The call runs inside the weekly reset step of a vault, so the limit leaves the rest
    ///      of the step to the vault when the calculator consumes all the gas it is handed. It is
    ///      below `MIN_STEP_GAS_LIMIT` by more than the gas the other work of the step measures
    ///      on a mainnet fork.
    ///
    ///      The calculator walks the whole CHREG registry within this limit, so the limit bounds
    ///      the length of the registry the facility can be credited interest from: a calculator
    ///      that does not finish within it fails, and the weekly reset credits nothing. Measured
    ///      on a mainnet fork (block 26_580_000, `YieldRepurchaseFacilityV2ClearinghouseCalculator`
    ///      compiled by solc 0.8.36 with 400 optimizer runs, the Prague gas schedule), with the
    ///      three Clearinghouses of that block in the registry and further ones added to it, the
    ///      calculator answers for a registry of at most 20 Clearinghouses when each added one
    ///      returns an immutable `reserve()` and reads one storage slot for
    ///      `principalReceivables()`, as the deployed Clearinghouses do, and of at most 12 when
    ///      the `principalReceivables()` read of each added one consumes
    ///      `CLEARINGHOUSE_READ_GAS_LIMIT`.
    uint256 internal constant CLEARINGHOUSE_CALCULATOR_GAS_LIMIT = 400_000;

    // ============ ISOLATED CALLS ============ //

    /// @notice Maximum bytes of returndata captured from an isolated call.
    /// @dev The cap bounds the memory expansion of the capture, so a callee returning or
    ///      reverting with oversized returndata cannot inflate the gas cost of the
    ///      caller. A success return is decoded only when its expected length fits under
    ///      the cap.
    uint16 internal constant MAX_RETURNDATA_LENGTH = 256;

    /// @notice Divisor that yields the gas a calling frame keeps back when it forwards a
    ///         given amount of gas to a call.
    /// @dev A call forwards at most 63/64 of the gas available to the calling frame
    ///      (EIP-150). Forwarding `limit` in full therefore requires
    ///      `limit + limit / 63` gas at the call: with `limit = 63 * q + r` and
    ///      `r < 63`, the frame holds `64 * q + r`, keeps back `q`, and forwards
    ///      `63 * q + r`.
    uint256 internal constant STEP_GAS_RETENTION_DIVISOR = 63;

    /// @notice Gas that has to remain before an isolated step, on top of its gas limit and of
    ///         the gas the calling frame keeps back, for a failure of the step to be skipped, in
    ///         gas units.
    /// @dev The margin covers the gas the facility spends around one step, outside the step
    ///      itself: between the read of the remaining gas and the call, so that the step is
    ///      handed its whole limit, and after the return of a failed step, for the capture of the
    ///      returndata, the skip event, and the read of the next vault. The gas the calling frame
    ///      keeps back, `limit / 63`, also remains with the facility after the step; the margin
    ///      does not count on it.
    ///
    ///      The margin matters only for a step that fails. With a margin below the gas spent
    ///      before the call, a step handed less than its limit would count as handed all of it,
    ///      and its failure would be skipped. A larger margin than needed raises the gas a call
    ///      with a failing step has to be sent with by the difference.
    uint256 internal constant STEP_GAS_MARGIN = 15_000;
}
