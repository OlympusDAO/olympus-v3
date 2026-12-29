// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title IYieldRepurchaseFacilityV2
/// @notice The events, errors, and data types of the multi-asset Yield Repurchase
///         Facility (YRF) policy. The facility draws yield from registered ERC4626
///         reserve vaults held by the treasury, spends it through daily Bond Protocol
///         markets that buy OHM, and burns the purchased OHM against a treasury
///         withdrawal priced by the backing oracle.
/// @dev Amount conventions: reserve amounts are denominated in the reserve token's
///      decimals, vault share amounts in the share token's decimals (equal to the
///      reserve decimals for every registered vault), and OHM amounts in the OHM
///      decimals. The share token of a vault is the ERC20 token representing its
///      shares: the token returned by `share()` for a vault that advertises ERC7575,
///      and the vault itself otherwise.
///      Percentage parameters are scaled by `1e18` (`1e18` = 100%). The oracle price of
///      an asset is the OHM price denominated in its reserve token, resolved through the
///      PRICE module per daily cycle: the OHM price of the daily beat (the observation
///      the module stored for OHM in the block of the beat, or the current OHM price of
///      the module when there is no such observation) divided by the current price of
///      the reserve token. The oracle prices are 18-decimal reserve-per-OHM quotes.
///
///      The backing oracle reports the backing value as the USD reserve value per OHM, in
///      18 decimals. The facility reads it as an amount of the backing reserve per OHM
///      and does not convert it at the price of the backing reserve: the price gate
///      compares it with the OHM price denominated in the backing reserve, and the burn
///      of the purchased OHM values the treasury withdrawal at that amount of the backing
///      reserve per OHM.
///
///      The reserve-side accounting is balance-based: the facility's holdings of a
///      vault's shares and of its reserve token form the vault's buyback pool, and the
///      daily markets are sized from those balances. A plain transfer of the vault
///      shares or of the reserve token to the facility is an irreversible donation that
///      joins the pool and is spent by the following daily cycles at prices no lower
///      than the market floor. Donations never increase treasury withdrawals: the
///      treasury is drawn only for the stored yield projection at the weekly reset, for
///      the backing of purchased-and-burned OHM, and for the admin-supplied seeds, and
///      none of those paths reads the facility's balances. The OHM channel is exempt
///      from the balance-based convention: purchased OHM is tracked by a counter and
///      donated OHM is never burned against a treasury withdrawal.
///
///      The conversions of a vault size each treasury withdrawal, and the stored rate
///      snapshot of the vault (`ReserveAsset.lastConversionRate`) bounds them: a withdrawal
///      that takes more shares than the withdrawn amount is worth at the snapshot, or whose
///      shares the vault values below the snapshot, is not made. The two comparisons allow a
///      tolerance of 0.1% plus two units. The yield one weekly reset withdraws for a vault is
///      bounded by the weekly yield cap of the vault as well
///      (`ReserveAsset.weeklyYieldCap`).
interface IYieldRepurchaseFacilityV2 {
    // ============ EVENTS ============ //

    /// @notice Emitted when a bond market is created for a vault.
    /// @param vault The vault whose buyback pool funds the market.
    /// @param marketId The market ID assigned by the bond auctioneer.
    /// @param payoutToken The token the market pays out: the vault's reserve, or the
    ///        vault share token for a sell-shares asset.
    /// @param bidAmount The market capacity, in payout token units.
    event RepoMarket(
        address indexed vault,
        uint256 indexed marketId,
        address indexed payoutToken,
        uint256 bidAmount
    );

    /// @notice Emitted when the stored next yield of a vault is set.
    /// @param reserve The reserve token of the vault.
    /// @param nextYield The stored next yield, in reserve units.
    event NextYieldSet(address indexed reserve, uint256 nextYield);

    /// @notice Emitted when the yield buyback share of a vault is set.
    /// @param vault The vault whose share is set.
    /// @param newShare The new share (`1e18` = 100%).
    event YieldBuybackShareSet(address indexed vault, uint256 newShare);

    /// @notice Emitted when a vault is registered as a reserve asset.
    /// @param vault The registered vault.
    /// @param reserve The vault's underlying reserve token.
    /// @param shareToken The ERC20 token representing the vault shares.
    /// @param yieldBuybackShare The share of the yield routed to buybacks (`1e18` = 100%).
    /// @param sellShares Whether bond markets pay out the vault shares instead of the
    ///        reserve.
    /// @param asyncRedeem Whether the vault advertises asynchronous redemption (ERC7540).
    event AssetAdded(
        address indexed vault,
        address indexed reserve,
        address indexed shareToken,
        uint256 yieldBuybackShare,
        bool sellShares,
        bool asyncRedeem
    );

    /// @notice Emitted when a vault is de-registered.
    /// @param vault The removed vault.
    event AssetRemoved(address indexed vault);

    /// @notice Emitted when the vault of a registered asset is replaced by another vault of the
    ///         same reserve. The asset keeps its place in the vault list, its yield buyback share,
    ///         its sell-shares mode, its enabled state, its Clearinghouse yield cap, and its weekly
    ///         yield cap. It keeps its stored next yield and its unfunded yield as well, unless
    ///         `NextYieldSet` with a zero value follows: the replacement then set both to zero,
    ///         because the conversion rate of the replaced vault was below the rate snapshot of the
    ///         asset or could not be read. `BackingVaultSet` follows when the replaced vault was
    ///         the backing vault.
    /// @param vault The replaced vault, which is not registered after the replacement.
    /// @param newVault The vault registered in its place.
    /// @param reserve The reserve token of both vaults.
    /// @param shareToken The ERC20 token representing the shares of the new vault.
    /// @param asyncRedeem Whether the new vault advertises asynchronous redemption (ERC7540).
    event AssetReplaced(
        address indexed vault,
        address indexed newVault,
        address indexed reserve,
        address shareToken,
        bool asyncRedeem
    );

    /// @notice Emitted when a registered vault is enabled.
    /// @param vault The enabled vault.
    event AssetEnabled(address indexed vault);

    /// @notice Emitted when a registered vault is disabled.
    /// @param vault The disabled vault.
    event AssetDisabled(address indexed vault);

    /// @notice Emitted when the backing oracle is set.
    /// @param backingOracle The backing oracle policy.
    event BackingOracleSet(address indexed backingOracle);

    /// @notice Emitted when the configurator is set.
    /// @param configurator The configuration policy.
    event ConfiguratorSet(address indexed configurator);

    /// @notice Emitted when the task is set.
    /// @param task The periodic task of the Heart that calls the facility.
    event TaskSet(address indexed task);

    /// @notice Emitted when the backing vault is set: by a designation, and when the backing
    ///         vault is replaced by another vault of its reserve.
    /// @param backingVault The vault designated as the backing vault.
    event BackingVaultSet(address indexed backingVault);

    /// @notice Emitted when the sell-shares mode of a vault is set.
    /// @param vault The vault whose mode is set.
    /// @param sellShares Whether bond markets pay out the vault shares instead of the
    ///        reserve.
    event SellSharesSet(address indexed vault, bool sellShares);

    /// @notice Emitted when the asynchronous-redemption flag of a vault is re-read from
    ///         the vault.
    /// @param vault The vault whose flag is set.
    /// @param asyncRedeem Whether the vault advertises asynchronous redemption (ERC7540).
    event AsyncRedeemSet(address indexed vault, bool asyncRedeem);

    /// @notice Emitted when the bond auctioneer and the teller are set.
    /// @param bondAuctioneer The SDA auctioneer used to create markets.
    /// @param bondTeller The teller trusted to invoke the bond callback.
    event BondContractsSet(address indexed bondAuctioneer, address indexed bondTeller);

    /// @notice Emitted when the initial bond market discount is set.
    /// @param initialDiscount The new discount (`1e18` = 100%).
    event InitialDiscountSet(uint256 initialDiscount);

    /// @notice Emitted when the bond market max price premium is set.
    /// @param maxPricePremium The new premium (`1e18` = 100%).
    event MaxPricePremiumSet(uint256 maxPricePremium);

    /// @notice Emitted when the gas limit of an isolated step is set.
    /// @param stepGasLimit The gas limit of one isolated step, in gas units.
    event StepGasLimitSet(uint32 stepGasLimit);

    /// @notice Emitted when the receivables offset of a Clearinghouse is set.
    /// @param clearinghouse The Clearinghouse address.
    /// @param offset The cumulative offset, in the receivables' units.
    event ClearinghouseOffsetSet(address indexed clearinghouse, uint256 offset);

    /// @notice Emitted when the status of a Clearinghouse is set.
    /// @param clearinghouse The Clearinghouse address.
    /// @param status The status the Clearinghouse has after the change.
    /// @param reserve The reserve token the Clearinghouse is included to: the vault registered
    ///        for it is credited the interest of the Clearinghouse. The zero address unless
    ///        `status` is `Included`.
    event ClearinghouseStatusSet(
        address indexed clearinghouse,
        ClearinghouseStatus status,
        address indexed reserve
    );

    /// @notice Emitted when the Clearinghouse interest calculator is set.
    /// @param calculator The calculator, or the zero address when no Clearinghouse interest is
    ///        to be credited.
    event ClearinghouseCalculatorSet(address indexed calculator);

    /// @notice Emitted when the weekly Clearinghouse yield cap of a vault is set.
    /// @param vault The vault whose cap is set.
    /// @param newCap The new cap, in reserve units per weekly reset.
    event ClearinghouseYieldCapSet(address indexed vault, uint256 newCap);

    /// @notice Emitted when the weekly yield cap of a vault is set: at its registration, and
    ///         when the cap is changed.
    /// @param vault The vault whose cap is set.
    /// @param newCap The new cap, in reserve units per weekly reset.
    event WeeklyYieldCapSet(address indexed vault, uint256 newCap);

    /// @notice Emitted when the weekly reset of a vault cuts the yield it withdraws from the
    ///         treasury to the weekly yield cap of the vault. The excess of `amount` over `cap`
    ///         stays in the treasury and is not carried to a later reset. The reset withdraws at
    ///         most `cap`: less when the treasury does not hold the shares for it, in which case
    ///         `FundingShortfall` follows and the uncovered part of `cap` is carried as unfunded
    ///         yield.
    /// @param vault The vault being reset.
    /// @param amount The sum of the stored next yield and the unfunded yield of the vault, in
    ///        reserve units.
    /// @param cap The weekly yield cap of the vault, which is the largest amount the reset
    ///        withdraws, in reserve units.
    event WeeklyYieldCapped(address indexed vault, uint256 amount, uint256 cap);

    /// @notice Emitted when the weekly reset of a vault credits the Clearinghouse interest the
    ///         calculator reports, a zero amount included. It is not emitted when the calculator
    ///         is not called (a zero cap, no calculator, a deferred week) or fails.
    /// @param vault The vault being reset.
    /// @param yield The credited interest, in reserve units: the interest the calculator
    ///        reports, at most the cap of the vault, before the yield buyback share is applied.
    /// @param counted The number of Clearinghouses the calculator counts for the reserve of the
    ///        vault.
    /// @param registryLength The number of entries of the CHREG registry the calculator walked.
    event ClearinghouseYieldCredited(
        address indexed vault,
        uint256 yield,
        uint256 counted,
        uint256 registryLength
    );

    /// @notice Emitted when the weekly reset of a vault cuts the Clearinghouse interest to the
    ///         cap of the vault. `ClearinghouseYieldCredited` follows with the credited amount.
    /// @param vault The vault being reset.
    /// @param interest The interest the calculator reported, in reserve units.
    /// @param cap The cap of the vault, which is the amount credited, in reserve units.
    event ClearinghouseYieldCapped(address indexed vault, uint256 interest, uint256 cap);

    /// @notice Emitted when the Clearinghouse calculator fails during the weekly reset of a
    ///         vault: the call reverts, runs out of its gas limit, or does not return exactly
    ///         three ABI words. No Clearinghouse interest is credited for the week, and the
    ///         weekly reset of the vault goes on. Not emitted in a step that was handed less than
    ///         its gas limit: the failure then reverts the beat with
    ///         `IYieldRepurchaseFacilityV2_InsufficientStepGas`.
    /// @param vault The vault being reset.
    /// @param calculator The calculator that failed.
    /// @param reason The raw revert data, or the returned data of a call that succeeded,
    ///        truncated to at most 256 bytes; empty when the calculator reverts or returns
    ///        without data, ran out of gas, or holds no code.
    event ClearinghouseYieldFailed(address indexed vault, address indexed calculator, bytes reason);

    /// @notice Emitted when a checked redeem of vault shares fails; the shares are kept
    ///         and no reserve is received. Not emitted in a step that was handed less than its gas
    ///         limit: the failure then reverts the beat with
    ///         `IYieldRepurchaseFacilityV2_InsufficientStepGas`.
    /// @param vault The vault whose redeem failed.
    /// @param shares The share amount that was to be redeemed.
    /// @param reason The raw revert data of the failed redeem, truncated to at most 256
    ///        bytes.
    event RedeemFailed(address indexed vault, uint256 shares, bytes reason);

    /// @notice Emitted when a market creation is rejected; the funds stay with the
    ///         facility and the day's market for the vault is skipped. A rejection in a step that
    ///         was handed less than its gas limit is not reported: it reverts the beat with
    ///         `IYieldRepurchaseFacilityV2_InsufficientStepGas`.
    /// @param vault The vault whose market was not created.
    /// @param bidAmount The intended market capacity, in payout token units.
    /// @param reason The raw revert data of the rejected submission, truncated to at
    ///        most 256 bytes; empty when the auctioneer reverts without data or holds
    ///        no code, and when the pricing was skipped before the submission (a zero
    ///        conversion rate).
    event MarketCreationFailed(address indexed vault, uint256 bidAmount, bytes reason);

    /// @notice Emitted when the best-effort close of a vault's tracked bond market
    ///         fails; the market is left to expire on its own. A failure in a step of a beat that
    ///         was handed less than its gas limit is not reported: it reverts the beat with
    ///         `IYieldRepurchaseFacilityV2_InsufficientStepGas`. The closes made by `disable` and
    ///         by the setters are not a part of a step.
    /// @param vault The vault whose market close failed.
    /// @param marketId The market that was to be closed.
    /// @param reason The raw revert data of the failed close, truncated to at most 256
    ///        bytes; empty when the auctioneer reverts without data or holds no code.
    event MarketCloseFailed(address indexed vault, uint256 marketId, bytes reason);

    /// @notice Emitted when the treasury balance does not cover a sanctioned funding
    ///         withdrawal and the withdrawal is capped at the balance; the unfunded
    ///         remainder is carried and retried at the following weekly reset that is not
    ///         deferred, within the weekly yield cap of the vault.
    /// @param vault The vault being funded.
    /// @param sharesRequested The share amount required to cover the funding target.
    /// @param sharesWithdrawn The share amount actually withdrawn.
    event FundingShortfall(address indexed vault, uint256 sharesRequested, uint256 sharesWithdrawn);

    /// @notice Emitted when purchased OHM is burned against a backing withdrawal; the
    ///         withdrawn backing vault shares join the backing vault's buyback pool.
    /// @param ohmBurned The amount of OHM burned.
    /// @param backingWithdrawn The value of the withdrawn shares, in backing reserve
    ///        units.
    event OhmPurchasesProcessed(uint256 ohmBurned, uint256 backingWithdrawn);

    /// @notice Emitted when the funds held by the facility are returned to the treasury.
    /// @param ohmBurned The amount of purchased OHM that was burned.
    event FundsReturnedToTreasury(uint256 ohmBurned);

    /// @notice Emitted when the sweep of a vault by `returnFundsToTreasury` reverts or
    ///         runs out of the step gas limit and is skipped; the vault's balances and
    ///         accounting stay in place and are retried by the next call.
    /// @param vault The vault whose sweep was skipped.
    /// @param reason The raw revert data of the failed sweep, truncated to at most 256
    ///        bytes; empty when the sweep ran out of gas.
    event FundsReturnSkipped(address indexed vault, bytes reason);

    /// @notice Emitted when the weekly reset of a vault reverts or runs out of the step
    ///         gas limit and is skipped; the vault is retried at the following weekly
    ///         reset.
    /// @param vault The vault whose reset was skipped.
    /// @param reason The raw revert data of the failed reset, truncated to at most 256
    ///        bytes; empty when the reset ran out of gas.
    event WeeklyResetSkipped(address indexed vault, bytes reason);

    /// @notice Emitted when the weekly reset of a vault is deferred because the vault's
    ///         conversion rate is below the stored rate snapshot: the reset withdraws
    ///         nothing from the treasury, projects no yield, and leaves the stored next
    ///         yield, the unfunded yield, and the rate snapshot unchanged. The stored
    ///         amounts are withdrawn, up to the weekly yield cap of the vault, by the first
    ///         weekly reset at which the rate is at or above the snapshot.
    /// @param vault The vault whose reset was deferred.
    /// @param conversionRate The reserve value of one whole share at the reset, in
    ///        reserve units.
    /// @param lastConversionRate The stored rate snapshot the rate was compared with:
    ///        the reserve value of one whole share, in reserve units.
    event WeeklyResetDeferred(
        address indexed vault,
        uint256 conversionRate,
        uint256 lastConversionRate
    );

    /// @notice Emitted when the daily cycle of a vault reverts or runs out of the step
    ///         gas limit and is skipped. A skipped cycle does not close the live market of the
    ///         vault.
    /// @param vault The vault whose daily cycle was skipped.
    /// @param reason The raw revert data of the failed cycle, truncated to at most 256
    ///        bytes; empty when the cycle ran out of gas.
    event DailyCycleSkipped(address indexed vault, bytes reason);

    /// @notice Emitted when the processing of the purchased OHM reverts or runs out of
    ///         the step gas limit and is skipped; the accumulated OHM is retried on the
    ///         following beats.
    /// @param reason The raw revert data of the failed processing, truncated to at most
    ///        256 bytes; empty when the processing ran out of gas.
    event OhmPurchasesProcessingSkipped(bytes reason);

    /// @notice Emitted by a daily cycle that opens no markets because its price gate is
    ///         closed: the backing value is zero, the OHM price denominated in the backing
    ///         reserve is zero, or that price is below the backing value. A gate that cannot be
    ///         evaluated is reported with `PriceGateEvaluationFailed`.
    /// @param gatePrice The OHM price denominated in the backing reserve, in oracle
    ///        decimals.
    /// @param backing The backing value the gate compared against, in 18 decimals: the
    ///        value the backing oracle reports (USD per OHM), not converted at the price of
    ///        the backing reserve; zero while the backing oracle is not an active policy of
    ///        the facility's kernel or is disabled.
    event PriceGateClosed(uint256 gatePrice, uint256 backing);

    /// @notice Emitted by a daily cycle that opens no markets because its price gate cannot be
    ///         evaluated: the OHM price, the price of the backing reserve, or the backing value
    ///         cannot be read, or the evaluation runs out of the step gas limit. The weekly
    ///         reset and the processing of the purchased OHM of the beat have run, the live
    ///         markets are not closed, and the following daily cycle evaluates the gate anew.
    /// @param reason The raw revert data of the failed evaluation, truncated to at most 256
    ///        bytes; empty when the evaluation ran out of gas, when a dependency reverted
    ///        without data, and when the answer of a dependency does not decode.
    event PriceGateEvaluationFailed(bytes reason);

    /// @notice Emitted when the wrap of a sell-shares vault's idle reserve balance into
    ///         vault shares reverts and is skipped; the reserve stays with the facility
    ///         and the wrap is retried at the following daily cycle. Not emitted in a step that
    ///         was handed less than its gas limit: the failure then reverts the beat with
    ///         `IYieldRepurchaseFacilityV2_InsufficientStepGas`.
    /// @param vault The vault whose reserve wrap was skipped.
    /// @param amount The reserve amount that was to be wrapped.
    /// @param reason The raw revert data of the failed wrap, truncated to at most 256
    ///        bytes.
    event ReserveWrapFailed(address indexed vault, uint256 amount, bytes reason);

    /// @notice Emitted when the running week's buyback pool of a vault is seeded by
    ///         `seedCycle`.
    /// @param vault The seeded vault.
    /// @param amount The seeded amount, covered by a treasury withdrawal into the
    ///        vault's buyback pool, in reserve units.
    /// @param epoch The seeded epoch counter.
    event BuybackPoolSeeded(address indexed vault, uint256 amount, uint48 epoch);

    // ============ ERRORS ============ //

    /// @notice Thrown when a required address is the zero address: the kernel or the OHM
    ///         token at construction, the vault of a registration, the new vault of a
    ///         replacement, the Clearinghouse of a receivables offset change or of an exclusion,
    ///         or the reserve of an inclusion of a Clearinghouse.
    error IYieldRepurchaseFacilityV2_ZeroAddress();

    /// @notice Thrown when a `seedCycle` seed carries a zero amount.
    error IYieldRepurchaseFacilityV2_ZeroAmount();

    /// @notice Thrown when the `enable` payload is shorter than the minimum
    ///         `abi.encode(uint256 initialDiscount, uint256 maxPricePremium,
    ///         NextYieldSeed[] seeds)` encoding.
    error IYieldRepurchaseFacilityV2_InvalidEnableDataLength();

    /// @notice Thrown when `disable` is called with a non-empty payload.
    error IYieldRepurchaseFacilityV2_InvalidDisableDataLength();

    /// @notice Thrown when a function that requires the facility to be an active policy of its
    ///         kernel is called while it is not.
    /// @param policy The address of the facility.
    error IYieldRepurchaseFacilityV2_PolicyNotActive(address policy);

    /// @notice Thrown when a function targets a vault that is not registered.
    /// @param vault The unregistered vault.
    error IYieldRepurchaseFacilityV2_AssetNotRegistered(address vault);

    /// @notice Thrown when a token of the asset being registered already participates in
    ///         another balance pool: the vault, its share token, or its reserve is OHM,
    ///         the vault or the share token equals the reserve, or any of the three
    ///         collides with the vault, the share token, or the reserve of a registered
    ///         asset. Also thrown for the vault that would replace the vault of a registered
    ///         asset, which is compared with every registered asset but the one it replaces.
    /// @param token The conflicting token.
    error IYieldRepurchaseFacilityV2_TokenPoolConflict(address token);

    /// @notice Thrown when `rescue` targets the vault, the share token, or the reserve
    ///         token of a registered asset; the share and reserve balances form the
    ///         asset's buyback pool.
    /// @param token The non-rescuable token.
    error IYieldRepurchaseFacilityV2_TokenNotRescuable(address token);

    /// @notice Thrown when the vault of a registration, or the new vault of a replacement, is
    ///         already registered; the new vault of a replacement that is the replaced vault
    ///         itself is such a vault.
    error IYieldRepurchaseFacilityV2_AssetAlreadyRegistered();

    /// @notice Thrown when the new vault of a replacement reports another underlying asset than
    ///         the reserve of the asset whose vault is replaced.
    /// @param vault The new vault.
    /// @param reserve The reserve of the asset.
    /// @param reportedReserve The token returned by `asset()` of the new vault.
    error IYieldRepurchaseFacilityV2_ReserveMismatch(
        address vault,
        address reserve,
        address reportedReserve
    );

    /// @notice Thrown when the gas remaining before a replacement reads the conversion rate of
    ///         the replaced vault does not cover the gas limit of the read: the read could then
    ///         fail on account of the gas of the call, and the vault would be taken for one
    ///         whose rate cannot be read. The whole call reverts; repeated with more gas, it is
    ///         decided by the answer of the vault.
    /// @param required The gas required before the read, in gas units.
    /// @param available The gas remaining before the read, in gas units.
    error IYieldRepurchaseFacilityV2_InsufficientVaultReadGas(uint256 required, uint256 available);

    /// @notice Thrown when the targeted asset is enabled where a disabled one is required.
    error IYieldRepurchaseFacilityV2_AssetEnabled();

    /// @notice Thrown when the targeted asset is disabled where an enabled one is
    ///         required.
    error IYieldRepurchaseFacilityV2_AssetDisabled();

    /// @notice Thrown when the operation is not allowed on the backing vault.
    error IYieldRepurchaseFacilityV2_VaultIsBackingVault();

    /// @notice Thrown when the backing vault would be a vault with asynchronous redemption:
    ///         when a vault that is flagged `asyncRedeem` or advertises ERC7540 redemption is
    ///         designated, when the asynchronous-redemption flag of the backing vault
    ///         would be raised, and when the backing vault would be replaced by a vault that
    ///         advertises ERC7540 redemption.
    /// @param vault The vault with asynchronous redemption.
    error IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem(address vault);

    /// @notice Thrown when `setSellShares` supplies the mode the vault already has.
    error IYieldRepurchaseFacilityV2_SellSharesUnchanged();

    /// @notice Thrown when `setBackingOracle` supplies the backing oracle the facility
    ///         already uses.
    error IYieldRepurchaseFacilityV2_BackingOracleUnchanged();

    /// @notice Thrown when `setConfigurator` supplies the configurator the facility already
    ///         has, the zero address included while no configurator is set.
    error IYieldRepurchaseFacilityV2_ConfiguratorUnchanged();

    /// @notice Thrown when `setTask` supplies the task the facility already has, the zero address
    ///         included while no task is set.
    error IYieldRepurchaseFacilityV2_TaskUnchanged();

    /// @notice Thrown when `setClearinghouseCalculator` supplies the calculator the facility
    ///         already uses, the zero address included while no calculator is set.
    error IYieldRepurchaseFacilityV2_ClearinghouseCalculatorUnchanged();

    /// @notice Thrown when `setBondContracts` supplies the bond auctioneer the facility
    ///         already uses.
    error IYieldRepurchaseFacilityV2_BondAuctioneerUnchanged();

    /// @notice Thrown when an asset whose vault redeems asynchronously would not sell
    ///         shares: at registration, when the sell-shares mode is unset, when the
    ///         asynchronous-redemption flag is raised, and when the vault of an asset that does
    ///         not sell shares would be replaced by a vault that advertises ERC7540 redemption.
    error IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares();

    /// @notice Thrown when `refreshAsyncRedeem` finds the vault advertising the
    ///         redemption mode the asset already stores.
    error IYieldRepurchaseFacilityV2_AsyncRedeemUnchanged();

    /// @notice Thrown when `refreshAsyncRedeem` would raise the asynchronous-redemption flag
    ///         of a vault that advertises ERC7575 and names another share token than the one
    ///         stored with the asset.
    /// @param vault The registered vault.
    /// @param shareToken The share token stored with the asset.
    /// @param reportedShareToken The token returned by `share()` of the vault.
    error IYieldRepurchaseFacilityV2_ShareTokenMismatch(
        address vault,
        address shareToken,
        address reportedShareToken
    );

    /// @notice Thrown when a registration attempts to designate the backing vault while
    ///         one is already designated.
    error IYieldRepurchaseFacilityV2_BackingVaultAlreadySet();

    /// @notice Thrown when the share token decimals of the vault do not match its
    ///         reserve decimals.
    error IYieldRepurchaseFacilityV2_VaultDecimalsMismatch();

    /// @notice Thrown when the vault being registered, or the new vault of a replacement,
    ///         advertises, through ERC165, a capability set the facility does not support:
    ///         asynchronous deposits (ERC7540), or asynchronous redemption (ERC7540) without
    ///         ERC7575.
    /// @param vault The rejected vault.
    error IYieldRepurchaseFacilityV2_InvalidVaultCapabilities(address vault);

    /// @notice Thrown when a probe call of the vault being registered or designated as the
    ///         backing vault, or of the new vault of a replacement, fails: the call reverts,
    ///         the address holds no code, or the returned data is shorter than one word. Also
    ///         thrown when `share()` of a vault that advertises ERC7575 cannot be read while its
    ///         asynchronous-redemption flag is being raised.
    /// @param vault The probed vault.
    /// @param selector The selector of the probed function.
    error IYieldRepurchaseFacilityV2_VaultProbeFailed(address vault, bytes4 selector);

    /// @notice Thrown when a read of the vault being registered returns zero: `asset()`,
    ///         `share()` of a vault that advertises ERC7575, or a conversion probe; when
    ///         a conversion probe of the vault being designated as the backing vault does; and
    ///         when `share()` or a conversion probe of the new vault of a replacement does.
    /// @param vault The probed vault.
    /// @param selector The selector of the read function.
    error IYieldRepurchaseFacilityV2_VaultProbeZeroResult(address vault, bytes4 selector);

    /// @notice Thrown when the initial conversion rate snapshot of the vault being
    ///         registered is above the vault's conversion rate: such a snapshot would
    ///         defer the weekly resets of the vault until its rate reaches the snapshot.
    /// @param vault The vault being registered.
    /// @param initialConversionRate The rejected snapshot: a reserve value of one whole
    ///        share, in reserve units.
    /// @param conversionRate The reserve value of one whole share of the vault at the
    ///        registration, in reserve units.
    error IYieldRepurchaseFacilityV2_InitialConversionRateTooHigh(
        address vault,
        uint256 initialConversionRate,
        uint256 conversionRate
    );

    /// @notice Thrown when a rate snapshot would be zero: the initial conversion rate snapshot of
    ///         the vault being registered is zero, or a vault reports a zero conversion rate when
    ///         its snapshot is taken by an enable of the asset, a replacement, or a restart of the
    ///         facility.
    /// @param vault The vault.
    error IYieldRepurchaseFacilityV2_ZeroConversionRate(address vault);

    /// @notice Thrown when a treasury withdrawal would take more shares of a vault than the
    ///         withdrawn amount is worth at the rate snapshot of the vault, raised by the
    ///         tolerance.
    /// @param vault The vault whose shares are withdrawn.
    /// @param shares The share amount the vault reports for the withdrawn amount.
    /// @param maximum The largest accepted share amount.
    error IYieldRepurchaseFacilityV2_WithdrawalSharesTooHigh(
        address vault,
        uint256 shares,
        uint256 maximum
    );

    /// @notice Thrown when a vault values the shares of a treasury withdrawal below their value
    ///         at the rate snapshot of the vault, lowered by the tolerance.
    /// @param vault The vault whose shares are withdrawn.
    /// @param value The value the vault reports for the shares, in reserve units.
    /// @param minimum The smallest accepted value, in reserve units.
    error IYieldRepurchaseFacilityV2_WithdrawalValueTooLow(
        address vault,
        uint256 value,
        uint256 minimum
    );

    /// @notice Thrown when the daily cycle of a vault finds the conversion rate of the vault
    ///         below its rate snapshot by more than the tolerance; the cycle is then skipped
    ///         with `DailyCycleSkipped`.
    /// @param vault The vault.
    /// @param conversionRate The reserve value of one whole share at the cycle, in reserve
    ///        units.
    /// @param lastConversionRate The stored rate snapshot the rate was compared with: the
    ///        reserve value of one whole share, in reserve units.
    error IYieldRepurchaseFacilityV2_ConversionRateBelowSnapshot(
        address vault,
        uint256 conversionRate,
        uint256 lastConversionRate
    );

    /// @notice Thrown when the reserve of the asset being registered resolves to a zero
    ///         OHM price through the PRICE module.
    /// @param reserve The reserve token that could not be priced.
    error IYieldRepurchaseFacilityV2_ReserveNotPriceable(address reserve);

    /// @notice Thrown when the initial discount is not less than 100% (`1e18`).
    error IYieldRepurchaseFacilityV2_InitialDiscountTooHigh();

    /// @notice Thrown when the max price premium is above 1,000% (`10e18`).
    error IYieldRepurchaseFacilityV2_MaxPricePremiumTooHigh();

    /// @notice Thrown when the yield buyback share exceeds 100% (`1e18`).
    error IYieldRepurchaseFacilityV2_YieldBuybackShareTooHigh();

    /// @notice Thrown when a weekly yield cap is zero: at the registration of a vault, and when
    ///         the cap is changed.
    error IYieldRepurchaseFacilityV2_ZeroWeeklyYieldCap();

    /// @notice Thrown when the re-enable grace window is configured with a length at or
    ///         above `MAX_GRACE_PERIOD`.
    error IYieldRepurchaseFacilityV2_GracePeriodTooLong();

    /// @notice Thrown when the step gas limit is below `900_000` or above `5_000_000`.
    error IYieldRepurchaseFacilityV2_StepGasLimitOutOfBounds();

    /// @notice Thrown when an isolated step fails, or a call inside it whose failure would be
    ///         reported with an event, and the gas remaining before the step did not cover the
    ///         step in full: its gas limit, the one 64th of the gas that the calling frame keeps
    ///         back from a call (EIP-150), and a fixed margin. The failure can then be due to the
    ///         gas of the call, so no step is skipped and the whole call reverts. Repeated with at
    ///         least `required` gas before the step, the call completes the step, or skips it
    ///         when it fails on its own account. A step that succeeds does not throw the error,
    ///         whatever gas it was handed.
    /// @param required The gas required before the step for its failure to be skipped, in gas
    ///        units.
    /// @param available The gas that remained before the step, in gas units.
    error IYieldRepurchaseFacilityV2_InsufficientStepGas(uint256 required, uint256 available);

    /// @notice Thrown when a receivables offset exceeds the Clearinghouse's current
    ///         `principalReceivables`.
    /// @param clearinghouse The Clearinghouse address.
    /// @param offset The rejected cumulative offset.
    /// @param principalReceivables The current `principalReceivables`.
    error IYieldRepurchaseFacilityV2_OffsetExceedsReceivables(
        address clearinghouse,
        uint256 offset,
        uint256 principalReceivables
    );

    /// @notice Thrown when a change of the status of a Clearinghouse would leave its record as
    ///         it is: an inclusion to the reserve it is included to, an exclusion of an excluded
    ///         one, or a reset of one with the default status.
    /// @param clearinghouse The Clearinghouse.
    /// @param status The status of the Clearinghouse.
    error IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged(
        address clearinghouse,
        ClearinghouseStatus status
    );

    /// @notice Thrown when a Clearinghouse would be included to a token that is not the reserve
    ///         of a registered vault.
    /// @param reserve The token.
    error IYieldRepurchaseFacilityV2_ReserveNotRegistered(address reserve);

    /// @notice Thrown when an inclusion targets an address that is not present in the CHREG
    ///         registry.
    /// @param clearinghouse The address that is not a registered Clearinghouse.
    error IYieldRepurchaseFacilityV2_ClearinghouseNotInRegistry(address clearinghouse);

    /// @notice Thrown when an inclusion targets a Clearinghouse whose `principalReceivables()`
    ///         cannot be read: the call reverts, runs out of its gas limit, or does not return
    ///         exactly one ABI word.
    /// @param clearinghouse The Clearinghouse whose receivables could not be read.
    error IYieldRepurchaseFacilityV2_ClearinghouseReceivablesNotReadable(address clearinghouse);

    /// @notice Thrown when an inclusion targets a Clearinghouse that names its reserve through
    ///         `reserve()`: such a Clearinghouse is counted for the reserve it names while its
    ///         status is the default one, and is not included to a reserve.
    /// @param clearinghouse The Clearinghouse.
    /// @param namedReserve The token `reserve()` of the Clearinghouse returns.
    error IYieldRepurchaseFacilityV2_ClearinghouseNamesReserve(
        address clearinghouse,
        address namedReserve
    );

    /// @notice Thrown when the gas remaining before a read of a Clearinghouse, `reserve()` or
    ///         `principalReceivables()`, that decides an inclusion or an offset does not cover
    ///         the gas limit of the read: the read could then fail, or be answered differently,
    ///         on account of the gas of the call. The whole call reverts; repeated with more
    ///         gas, it is decided by the answer of the Clearinghouse.
    /// @param required The gas required before the read, in gas units.
    /// @param available The gas remaining before the read, in gas units.
    error IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas(
        uint256 required,
        uint256 available
    );

    /// @notice Thrown when `removeAsset` targets a vault that is credited Clearinghouse
    ///         interest: its Clearinghouse yield cap is not zero, and the calculator counts at
    ///         least one Clearinghouse for its reserve or does not answer. The vault is removed
    ///         after its cap is set to zero or each counted Clearinghouse is excluded;
    ///         `replaceAsset` puts another vault of the reserve in its place and keeps the cap.
    /// @param vault The vault.
    /// @param counted The number of Clearinghouses the calculator counts for the reserve of the
    ///        vault; zero when the calculator does not answer.
    error IYieldRepurchaseFacilityV2_ClearinghouseYieldCapNotZero(address vault, uint256 counted);

    /// @notice Thrown when a next-yield correction targets a stored value that has
    ///         changed since the correction was prepared.
    /// @param vault The vault whose next yield was targeted.
    /// @param expectedNextYield The stored value the correction expected.
    /// @param currentNextYield The stored value found at execution.
    error IYieldRepurchaseFacilityV2_NextYieldMismatch(
        address vault,
        uint256 expectedNextYield,
        uint256 currentNextYield
    );

    /// @notice Thrown when a next-yield correction does not lower the stored value.
    /// @param vault The vault whose next yield was targeted.
    /// @param newNextYield The proposed value.
    /// @param currentNextYield The stored value.
    error IYieldRepurchaseFacilityV2_NextYieldNotDecreased(
        address vault,
        uint256 newNextYield,
        uint256 currentNextYield
    );

    /// @notice Thrown by the `IBondCallback` whitelist management functions, which the
    ///         facility does not support.
    error IYieldRepurchaseFacilityV2_NotSupported();

    /// @notice Thrown when the bond callback targets a market that was not created by the
    ///         facility.
    error IYieldRepurchaseFacilityV2_UnknownMarket();

    /// @notice Thrown when the bond callback targets a market that is not the tracked
    ///         live market of its vault.
    error IYieldRepurchaseFacilityV2_MarketNotCurrent();

    /// @notice Thrown when the bond callback is invoked without the facility's OHM
    ///         balance covering the tracked purchased OHM plus the reported input.
    error IYieldRepurchaseFacilityV2_QuoteNotReceived();

    /// @notice Thrown when a caller-pinned function is invoked by any other caller.
    error IYieldRepurchaseFacilityV2_InvalidCaller();

    /// @notice Thrown when a redeem returns less reserve than its preview.
    /// @param vault The vault that was redeemed from.
    /// @param expected The reserve amount previewed.
    /// @param received The reserve amount received.
    error IYieldRepurchaseFacilityV2_InsufficientRedeem(
        address vault,
        uint256 expected,
        uint256 received
    );

    /// @notice Thrown when a vault deposit mints fewer shares than its preview.
    /// @param vault The vault that was deposited into.
    /// @param expected The share amount previewed.
    /// @param received The share amount received.
    error IYieldRepurchaseFacilityV2_InsufficientDeposit(
        address vault,
        uint256 expected,
        uint256 received
    );

    /// @notice Thrown when the reserve token decimals exceed the supported maximum of 18.
    error IYieldRepurchaseFacilityV2_UnsupportedDecimals();

    /// @notice Thrown when the `decimals()` read of a token fails: the call reverts, the
    ///         address holds no code, or the returned word is missing or exceeds `uint8`.
    /// @param token The token whose decimals were read.
    error IYieldRepurchaseFacilityV2_DecimalsUnreadable(address token);

    /// @notice Thrown when the PRICE module or the backing oracle does not report the 18
    ///         decimals of the backing value.
    error IYieldRepurchaseFacilityV2_UnsupportedOracleDecimals();

    /// @notice Thrown when the facility is not authorized as a market callback on the
    ///         bond auctioneer.
    error IYieldRepurchaseFacilityV2_CallbackNotAuthorized();

    /// @notice Thrown when `seedCycle` is invoked while its seeding window is closed:
    ///         the restart performed by `enable` has already been seeded, or a heart beat
    ///         has run since the restart.
    error IYieldRepurchaseFacilityV2_CycleNotSeedable();

    /// @notice Thrown when the seeded epoch is not below the weekly epoch count of 21.
    error IYieldRepurchaseFacilityV2_EpochSeedTooHigh();

    /// @notice Thrown when a configurator-restricted function is called by any other caller.
    /// @param caller The rejected caller.
    error IYieldRepurchaseFacilityV2_OnlyConfigurator(address caller);

    /// @notice Thrown when `enable` or `reEnable` finds no configurator set, and when a
    ///         proposed configurator is the zero address, does not advertise
    ///         `IYieldRepurchaseFacilityV2Config`, or does not report the facility through a
    ///         readable `facility()`. A proposed configurator that does not report the
    ///         facility's kernel or is not an active policy of it is rejected with the errors
    ///         of the implementation's dependency check.
    /// @param configurator The rejected configurator address.
    error IYieldRepurchaseFacilityV2_InvalidConfigurator(address configurator);

    /// @notice Thrown when a proposed task is the zero address, does not advertise `IPeriodicTask`
    ///         through ERC165, or does not report the facility through a readable `facility()`. A
    ///         proposed task that does not report the facility's kernel or is not an active policy
    ///         of it is rejected with the errors of the implementation's dependency check.
    /// @param task The rejected task address.
    error IYieldRepurchaseFacilityV2_InvalidTask(address task);

    /// @notice Thrown when a backing oracle is the zero address or does not advertise
    ///         `IBackingOracle` and `IEnabler` through ERC165: when it is proposed, and when
    ///         `enable` or `reEnable` re-checks the stored one; and when the `decimals()` of
    ///         a proposed oracle cannot be read as one `uint8` word. An oracle that does not
    ///         report the facility's kernel, is not an active policy of it where that is
    ///         required, or is disabled where `enable` and `reEnable` require it enabled is
    ///         rejected with the errors of the implementation's dependency check.
    /// @param backingOracle The rejected backing oracle address.
    error IYieldRepurchaseFacilityV2_InvalidBackingOracle(address backingOracle);

    /// @notice Thrown when a proposed Clearinghouse interest calculator is not the zero address
    ///         and does not advertise `IYieldRepurchaseFacilityV2ClearinghouseCalculator`
    ///         through ERC165.
    /// @param calculator The rejected calculator address.
    error IYieldRepurchaseFacilityV2_InvalidClearinghouseCalculator(address calculator);

    /// @notice Thrown when a proposed bond auctioneer is the zero address or reports the
    ///         zero address as its teller.
    /// @param bondAuctioneer The rejected bond auctioneer address.
    error IYieldRepurchaseFacilityV2_InvalidBondAuctioneer(address bondAuctioneer);

    // ============ ENUMS ============ //

    /// @notice The status of a Clearinghouse in the facility. It selects the reserve the
    ///         Clearinghouse is counted for: the vault registered for that reserve is credited
    ///         its interest.
    /// @dev The members:
    ///      - `Default`, the status of a Clearinghouse the facility holds no status for: it is
    ///        counted for the reserve it names, and not counted when it names none.
    ///      - `Included`: it is counted for the reserve stored with the status, and its
    ///        `reserve()` is not read.
    ///      - `Excluded`: it is not counted and is not called.
    ///
    ///      A Clearinghouse names a reserve when its `reserve()`, read with a gas limit, returns
    ///      exactly one ABI word that is a non-zero address. A read that reverts or runs out of
    ///      its gas limit, an answer of another length, a zero answer, and a word with bits set
    ///      above the address name none.
    ///
    ///      The status is changed through `includeClearinghouse`, `excludeClearinghouse`, and
    ///      `resetClearinghouse` of `IYieldRepurchaseFacilityV2Write`, which documents the
    ///      transitions.
    enum ClearinghouseStatus {
        Default,
        Included,
        Excluded
    }

    // ============ STRUCTS ============ //

    /// @notice The dependencies of the facility: the Kernel modules, the OHM token, the
    ///         backing oracle and vault, the Clearinghouse interest calculator, the bond
    ///         contracts, and the market parameters, assembled from the facility's storage and
    ///         immutable bindings.
    /// @dev Returned by `context()` of the read-only surface. The addresses are the ones
    ///      the facility uses at the time of the call: the modules are rebound by the
    ///      Kernel through `configureDependencies`, the others through the facility's
    ///      setters.
    /// @param trsry The TRSRY module.
    /// @param price The PRICE module.
    /// @param chreg The CHREG module.
    /// @param ohm The OHM token.
    /// @param ohmDecimals The OHM token decimals.
    /// @param oracleDecimals The decimals of the prices the PRICE module reports: 18, the
    ///        decimals of the backing value.
    /// @param backingOracle The backing oracle policy.
    /// @param backingVault The backing vault, or the zero address when none is designated.
    /// @param backingReserve The reserve token of the backing vault, or the zero address
    ///        when no backing vault is designated.
    /// @param clearinghouseCalculator The Clearinghouse interest calculator, or the zero
    ///        address when none is set.
    /// @param bondAuctioneer The SDA auctioneer the bond markets are created on.
    /// @param bondTeller The teller trusted to invoke the bond callback.
    /// @param initialDiscount The discount applied to the oracle price when a bond market
    ///        opens (`1e18` = 100%).
    /// @param maxPricePremium The premium over the oracle price at which a bond market's
    ///        minimum price is placed (`1e18` = 100%).
    struct Context {
        address trsry;
        address price;
        address chreg;
        address ohm;
        uint8 ohmDecimals;
        uint8 oracleDecimals;
        address backingOracle;
        address backingVault;
        address backingReserve;
        address clearinghouseCalculator;
        address bondAuctioneer;
        address bondTeller;
        uint256 initialDiscount;
        uint256 maxPricePremium;
    }

    /// @notice The configuration and accounting of a registered reserve asset. The
    ///         facility's balances of the share token and of the reserve token are the
    ///         asset's buyback pool and are not mirrored by counters.
    /// @param vault The ERC4626 vault.
    /// @param shareToken The ERC20 token representing the vault shares, read when the vault
    ///        is registered or takes the place of another vault (`replaceAsset`): the token
    ///        returned by `share()` for a vault that advertises ERC7575, and the vault itself
    ///        otherwise.
    /// @param reserve The vault's underlying reserve token.
    /// @param reserveDecimals The reserve token decimals, equal to the share token decimals.
    /// @param sellShares Whether bond markets pay out the vault shares instead of the reserve.
    /// @param isAssetEnabled Whether the asset participates in the weekly and daily cycles.
    /// @param asyncRedeem Whether the vault advertised asynchronous redemption (ERC7540)
    ///        when the flag was last read: at registration, by `replaceAsset` for the vault it
    ///        puts in place, or by `refreshAsyncRedeem`.
    ///        The shares of such an asset are valued through `convertToAssets` and
    ///        `convertToShares` instead of the previews, and the asset sells shares. The
    ///        flag is not raised for the backing vault.
    /// @param yieldBuybackShare The share of the projected yield routed to buybacks
    ///        (`1e18` = 100%).
    /// @param clearinghouseYieldCap The largest Clearinghouse interest one weekly reset credits
    ///        to the vault, in reserve units, before `yieldBuybackShare` is applied; zero, the
    ///        value of a new registration, credits none. The width of the type bounds the
    ///        credited amount, so an answer of the calculator cannot overflow the yield
    ///        projection.
    /// @param weeklyYieldCap The largest yield one weekly reset withdraws from the treasury for
    ///        the vault, in reserve units; non-zero. It bounds the sum of `nextYield`, which
    ///        includes the Clearinghouse interest, and `unfundedYield`, when they are withdrawn
    ///        and not when they are stored; the excess is not carried. It bounds neither the
    ///        withdrawals of `seedCycle` nor the backing withdrawn for the burned OHM, and is
    ///        independent of `clearinghouseYieldCap`.
    /// @param lastReserveBalance The protocol reserve balance snapshot of the last weekly reset,
    ///        in reserve units: the reserve value of the protocol-held shares at that reset,
    ///        or, when that reset was deferred (see `WeeklyResetDeferred`), the
    ///        protocol-held share amount valued at `lastConversionRate`, rounded down.
    /// @param lastConversionRate The rate snapshot: the reserve value of one whole share at the
    ///        last weekly reset that was not deferred, or at the later registration,
    ///        replacement, enable of the asset, or restart. It is not zero: these reject a
    ///        zero rate (`IYieldRepurchaseFacilityV2_ZeroConversionRate`), at which a weekly
    ///        reset is deferred. It is the `previewRedeem` of the share, or its `convertToAssets`
    ///        for an asset flagged `asyncRedeem` when the snapshot was taken:
    ///        `refreshAsyncRedeem` changes the flag and leaves the snapshot in place. A
    ///        registration supplies it. A weekly reset at which the rate is below this snapshot
    ///        is deferred and leaves the snapshot in place. Each treasury withdrawal of the
    ///        vault shares is compared with it, the backing withdrawn for the burned OHM
    ///        included, and a daily cycle at a rate below it by more than the tolerance opens
    ///        no market.
    /// @param nextYield The yield projected for the vault, which the next weekly reset that is
    ///        not deferred withdraws from the treasury into the buyback pool up to
    ///        `weeklyYieldCap`, in reserve units.
    /// @param unfundedYield The sanctioned yield the treasury balance could not cover, carried
    ///        into the funding target of the next weekly reset that is not deferred and
    ///        withdrawn together with `nextYield` up to `weeklyYieldCap`, in reserve units.
    struct ReserveAsset {
        address vault;
        address shareToken;
        address reserve;
        uint8 reserveDecimals;
        bool sellShares;
        bool isAssetEnabled;
        bool asyncRedeem;
        uint256 yieldBuybackShare;
        uint128 clearinghouseYieldCap;
        uint128 weeklyYieldCap;
        uint256 lastReserveBalance;
        uint256 lastConversionRate;
        uint256 nextYield;
        uint256 unfundedYield;
    }

    /// @notice The registration inputs of `addAsset`.
    /// @param vault The ERC4626 vault to register.
    /// @param yieldBuybackShare The share of the yield routed to buybacks (`1e18` =
    ///        100%).
    /// @param weeklyYieldCap The largest yield one weekly reset withdraws from the treasury for
    ///        the vault, in reserve units (see `ReserveAsset.weeklyYieldCap`); must be non-zero.
    /// @param initialReserveBalance The initial `lastReserveBalance` snapshot, in
    ///        reserve units.
    /// @param initialConversionRate The initial `lastConversionRate` snapshot: the
    ///        reserve amount redeemable for one whole share. It must be non-zero and must not
    ///        exceed the vault's conversion rate at the registration.
    /// @param nextYield The initial stored next yield, in reserve units. It is stored as
    ///        supplied, and the weekly reset that withdraws it applies `weeklyYieldCap`.
    /// @param sellShares Whether bond markets pay out the vault shares instead of the
    ///        reserve.
    /// @param setAsBackingVault Whether the vault becomes the backing vault, which is
    ///        intended to be a vault over a USD stablecoin. It may be set together with
    ///        `sellShares`, and is rejected for a vault with asynchronous redemption.
    struct AddAssetParams {
        address vault;
        uint256 yieldBuybackShare;
        uint128 weeklyYieldCap;
        uint256 initialReserveBalance;
        uint256 initialConversionRate;
        uint256 nextYield;
        bool sellShares;
        bool setAsBackingVault;
    }

    /// @notice A per-vault seed of the stored next yield, supplied in the `enable`
    ///         payload.
    /// @dev The `enable` payload is `abi.encode(uint256 initialDiscount, uint256
    ///      maxPricePremium, NextYieldSeed[] seeds)`. The restart performed by `enable`
    ///      zeroes the next yields of all
    ///      enabled vaults first, and each seed then sets the next yield of an enabled
    ///      registered vault; when the array contains duplicates, the last entry wins. An
    ///      empty array performs a plain full restart with zero yields. Disabled vaults
    ///      are not seedable.
    /// @param vault The registered vault to seed.
    /// @param nextYield The seeded next yield, in reserve units. It is stored as supplied, and
    ///        the weekly reset that withdraws it applies the weekly yield cap of the vault.
    struct NextYieldSeed {
        address vault;
        uint256 nextYield;
    }

    /// @notice A per-vault seed of the running week's buyback pool, supplied to
    ///         `seedCycle`.
    /// @dev The seeded amount is covered by a withdrawal of vault shares from the
    ///      treasury into the vault's buyback pool; when the array contains duplicates,
    ///      their amounts accumulate. The weekly yield cap of the vault does not bound the
    ///      seeded amount.
    /// @param vault The registered vault to seed; its asset must be enabled.
    /// @param amount The amount withdrawn into the running week's buyback pool, in
    ///        reserve units; must be non-zero.
    struct BuybackPoolSeed {
        address vault;
        uint256 amount;
    }
}
