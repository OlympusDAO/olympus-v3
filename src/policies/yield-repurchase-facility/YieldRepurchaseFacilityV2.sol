// SPDX-License-Identifier: AGPL-3.0-only
pragma solidity ^0.8.24;

// Interfaces
import {IBondCallback} from "src/interfaces/IBondCallback.sol";
import {IBurnableERC20} from "src/interfaces/IBurnableERC20.sol";
import {IERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {IERC165} from "@openzeppelin-5.7.0/utils/introspection/IERC165.sol";
import {IBasicRescueable} from "src/interfaces/IBasicRescueable.sol";
import {IVersioned} from "src/interfaces/IVersioned.sol";
import {IYieldRepurchaseFacilityV2Steps} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Steps.sol";
import {IYieldRepurchaseFacilityV2View} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2View.sol";
import {IYieldRepurchaseFacilityV2Write} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Write.sol";
import {IYieldRepurchaseRecipient} from "src/policies/interfaces/IYieldRepurchaseRecipient.sol";

// Libraries
import {SafeCall} from "src/libraries/SafeCall.sol";
import {SafeERC20} from "@openzeppelin-5.7.0/token/ERC20/utils/SafeERC20.sol";
import {YieldRepurchaseFacilityV2AssetRegistryLib} from "src/policies/yield-repurchase-facility/libraries/linked/YieldRepurchaseFacilityV2AssetRegistryLib.sol";
import {YieldRepurchaseFacilityV2BondMarketLib} from "src/policies/yield-repurchase-facility/libraries/linked/YieldRepurchaseFacilityV2BondMarketLib.sol";
import {YieldRepurchaseFacilityV2BuybackPoolLib} from "src/policies/yield-repurchase-facility/libraries/linked/YieldRepurchaseFacilityV2BuybackPoolLib.sol";
import {YieldRepurchaseFacilityV2ClearinghouseLib} from "src/policies/yield-repurchase-facility/libraries/linked/YieldRepurchaseFacilityV2ClearinghouseLib.sol";
import {YieldRepurchaseFacilityV2Constants} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2Constants.sol";
import {YieldRepurchaseFacilityV2DependenciesLib} from "src/policies/yield-repurchase-facility/libraries/linked/YieldRepurchaseFacilityV2DependenciesLib.sol";
import {YieldRepurchaseFacilityV2MathLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2MathLib.sol";
import {YieldRepurchaseFacilityV2StepGasLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2StepGasLib.sol";
import {YieldRepurchaseFacilityV2ValidationLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ValidationLib.sol";
import {YieldRepurchaseFacilityV2YieldLib} from "src/policies/yield-repurchase-facility/libraries/linked/YieldRepurchaseFacilityV2YieldLib.sol";

// Modules
import {CHREGv1} from "src/modules/CHREG/CHREG.v1.sol";
import {PRICEv2} from "src/modules/PRICE/PRICE.v2.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";
import {TRSRYv1} from "src/modules/TRSRY/TRSRY.v1.sol";

// Contracts
import {EnablerV2} from "src/bases/EnablerV2.sol";
import {ERC20 as SolmateERC20} from "@solmate-6.2.0/tokens/ERC20.sol";
import {Kernel, Keycode, Permissions, Policy} from "src/Kernel.sol";
import {PolicyEnablerV2} from "src/policies/utils/PolicyEnablerV2.sol";
import {ReEnabler} from "src/bases/ReEnabler.sol";
import {ReEnablerGracePeriod} from "src/bases/ReEnablerGracePeriod.sol";
import {ReentrancyGuardTransient} from "@openzeppelin-5.7.0/utils/ReentrancyGuardTransient.sol";

// Constants
import {YRF_ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

/// @title YieldRepurchaseFacilityV2
/// @notice Multi-asset Yield Repurchase Facility (YRF), version 2.
/// @dev The facility runs on the heart beat: each `execute` advances the epoch counter,
///      every third epoch runs a daily cycle that opens 24-hour bond markets buying OHM
///      with the reserves, and the 21st epoch first runs the weekly reset, which
///      withdraws the projected yield from the treasury into the per-vault buyback
///      pools. Each vault's market is priced by the OHM price denominated in its
///      reserve token. A daily beat reads the OHM price once: the observation the PRICE
///      module stored for OHM in the block of the beat, or the current OHM price of the
///      module when there is no such observation; each reserve token is priced by its
///      current price in the module (see `execute`). `execute` is called by the task of the
///      facility (`setTask`), `YieldRepurchaseFacilityV2Task`, which is the periodic task of the
///      Heart: it calls the facility and decides whether a revert of the facility reverts the
///      heart beat. The purchased OHM is burned against a treasury withdrawal priced by the
///      backing oracle. Markets are not opened while
///      the OHM price in the backing reserve is below the backing, and neither markets
///      are opened nor OHM is burned while the backing oracle is not an active policy of
///      the Kernel, is disabled, or reports a zero backing. A daily cycle that finds this
///      price gate closed emits `PriceGateClosed`, and one that cannot evaluate it, because a
///      price or the backing value cannot be read, emits `PriceGateEvaluationFailed`. Neither
///      opens a market, and the next daily cycle evaluates the gate anew
///      (`evaluatePriceGate`).
///
///      A closed price gate stops the creation of markets and the burn that needs a
///      backing value, and nothing else. A gate that cannot be evaluated stops the
///      creation of markets; the burn does not depend on it and makes its own read of the
///      backing oracle. A market opened by an earlier daily cycle stays purchasable until
///      it concludes, 24 hours after its creation: `callback` does not read the backing
///      oracle, so disabling the oracle does not stop the purchases on a live market. The
///      purchases stop with the `disable` of the facility, which closes the live markets
///      (best-effort) and makes `callback` revert. The weekly reset does not depend on
///      the gate either: it keeps withdrawing the stored yield from the treasury into the
///      buyback pools while the gate is closed, so the daily bids that follow the
///      reopening are sized from the larger pools.
///
///      The gate bounds the opening of a market, not each purchase on it. `execute`
///      evaluates it once per daily cycle and compares the backing with the OHM price in
///      the backing reserve before the initial discount; `callback` reads neither a price
///      nor the backing. For one OHM a market pays at most `oraclePrice * (1 +
///      maxPricePremium)` of the reserve of its vault, the minimum price of the market
///      (`YieldRepurchaseFacilityV2MathLib.marketPricing`). A market of a sell-shares
///      asset pays in vault shares, and its bound is that reserve amount divided by the
///      conversion rate of the vault at the creation of the market
///      (`YieldRepurchaseFacilityV2BondMarketLib.openMarket`). A market opens at
///      `oraclePrice * (1 - initialDiscount)`. The payment has no lower bound: the
///      facility sets no maximum price for a market, and the SDA auction raises its price
///      with each purchase, which lowers the payment for one OHM, and lets the price
///      decay towards the minimum price while no purchase is made. A purchase can
///      therefore pay less than the backing for one OHM. `selfProcessOhmPurchases`
///      withdraws the backing of the burned OHM at the value the backing oracle reports at
///      the time of the burn, whatever the purchase paid, and the withdrawn backing vault
///      shares join the buyback pool of the backing vault. For OHM bought on the market of
///      the backing vault, the backing returns to the pool the payment came from, and that
///      pool keeps the difference when the payment was lower. For OHM bought on the market
///      of another vault, the pool of the backing vault receives the whole backing, while
///      the payment left the pool of that other vault. A market is created with the daily
///      bid of its vault as its capacity.
///
///      The reserve-side accounting is balance-based: the facility's balances of a
///      vault's shares and of its reserve token are the vault's buyback pool, and the
///      daily bids are sized from those balances. A plain transfer of either token to
///      the facility joins the pool. The treasury is drawn only through three paths,
///      none of which reads the facility's balances: the weekly withdrawal of the
///      stored `nextYield` (plus the carried `unfundedYield`), the backing withdrawal
///      for purchased-and-burned OHM tracked by the `ohmPurchased` counter, and the
///      admin-supplied seeds.
///
///      Two limits bound these withdrawals when a vault or its rate reports a wrong value.
///      They are independent of each other:
///      - The weekly yield cap of a vault (`setWeeklyYieldCap`) bounds the reserve amount one
///        weekly reset withdraws for it: the sum of `nextYield`, which includes the
///        Clearinghouse interest, and `unfundedYield`. The sum is cut when it is withdrawn,
///        with `WeeklyYieldCapped`; the excess stays in the treasury and is not carried. The
///        cap bounds neither the seeds of `seedCycle` nor the backing of the burned OHM.
///      - Each of the three withdrawals is compared with the rate snapshot of its vault,
///        `lastConversionRate`: the vault may not report more shares for the withdrawn amount
///        than the amount is worth at the snapshot, and may not value the withdrawn shares
///        below their value at the snapshot, each with a tolerance of 0.1% plus two units
///        (`YieldRepurchaseFacilityV2BuybackPoolLib.quoteWithdrawal`). A withdrawal that fails
///        a comparison reverts: the weekly reset of the vault is then skipped with
///        `WeeklyResetSkipped` and the processing of the purchased OHM with
///        `OhmPurchasesProcessingSkipped`, and `seedCycle` reverts as a whole. A weekly reset
///        refreshes the snapshot before it withdraws, so its withdrawal is compared with the
///        rate of the same reset; the two other withdrawals are compared with the snapshot
///        taken earlier. The backing of the burned OHM has no limit in amount: OHM that
///        accumulates while its processing is skipped is burned against one withdrawal once
///        the processing succeeds.
///
///      The rate snapshot of a vault therefore decides whether the vault is withdrawn from and
///      whether its markets open. It is taken from the rate the vault reports at the
///      registration (as an upper bound of the supplied value), at `enableAsset`, at the
///      `enable` restart, at `replaceAsset`, and at each weekly reset that is not deferred. A
///      snapshot taken at a wrong rate makes that rate the reference: the facility cannot tell
///      it from a right one. `refreshAsyncRedeem` changes the function the rate is read through
///      and leaves the snapshot as the former one gave it.
///
///      A zero rate is not stored as a snapshot: `addAsset`, `enableAsset`, `replaceAsset`, and
///      the `enable` restart revert on it. One enabled vault that reports a zero rate therefore
///      stops the restart of the whole facility. The restart passes once the vault is disabled
///      through `disableAsset`, or replaced through `replaceAsset`; the backing vault can be
///      disabled after `setBackingVault` has designated another vault. The three setters are
///      available while the facility is disabled. `reEnable` takes no snapshot and does not
///      read the rate.
///
///      The facility is designed for vaults whose conversion rate does not decrease. The
///      weekly reset of a vault whose rate is below the vault's stored rate snapshot is
///      deferred with a `WeeklyResetDeferred` event: nothing is withdrawn from the
///      treasury for that vault, no yield is projected for it, and its stored `nextYield`,
///      `unfundedYield`, and rate snapshot are left unchanged. The first weekly reset at
///      which the rate is at or above the snapshot withdraws the two stored amounts, up to
///      the weekly yield cap, and credits the increase of the rate above the snapshot, so the
///      recovery of the rate up to the snapshot is not projected as yield (see
///      `_weeklyReset`). While the rate stays below the snapshot, each weekly reset of the
///      vault is deferred. While it stays below the snapshot by more than the tolerance of the
///      withdrawals, the daily cycles of the vault are skipped with `DailyCycleSkipped` as
///      well: they open no market, and leave the live market of the vault open. The
///      snapshots are taken anew at the rate of that moment by `disableAsset` followed by
///      `enableAsset`, which zeroes the stored `nextYield` and `unfundedYield` of the
///      vault, and for the backing vault, which cannot be disabled, by `disable` followed
///      by the `enable` restart, which does so for every enabled asset apart from the
///      seeded next yields. A zeroed amount stays in the treasury.
///
///      The yield projection of a vault adds one week of interest of the Clearinghouses
///      counted for its reserve, up to the cap of the vault (`setClearinghouseYieldCap`). The
///      interest is computed by the Clearinghouse calculator, a read-only contract that the
///      weekly reset of each vault calls with a gas limit (`setClearinghouseCalculator`). The
///      calculator walks the registry of the CHREG module, which the facility passes to it,
///      and counts each entry for the reserve its status selects: a Clearinghouse with the
///      default status for the reserve its `reserve()` names, an included one for the reserve
///      of its inclusion, an excluded one for none (`includeClearinghouse`,
///      `excludeClearinghouse`, `resetClearinghouse`). The facility stores the status and the
///      receivables offset of each Clearinghouse and keeps no list of them. A Clearinghouse
///      that the CHREG module registers with a `reserve()` naming the reserve of a vault is
///      therefore counted from the next weekly reset of that vault without a call of the
///      facility. A failure of the calculator credits nothing for the week and does not stop
///      the reset. Which vault is the backing vault has no effect on the interest.
///
///      The facility is a recipient of protocol yield: a sender delivers the reserve
///      token or the vault shares of a registered asset with a plain transfer, and
///      discovers the registered vaults through the `IYieldRepurchaseRecipient`
///      surface.
///
///      A registered vault is called through its ERC4626 functions, and its shares are
///      held and transferred as its share token: the vault itself, or the token an
///      ERC7575 vault names through `share()`. The shares are valued through the
///      vault's previews; an asset whose vault redeems asynchronously (ERC7540) is
///      flagged `asyncRedeem`, sells shares, and is valued through `convertToAssets`
///      and `convertToShares` (see `YieldRepurchaseFacilityV2VaultLib`).
///
///      The backing vault may sell shares. The processing of the purchased OHM calls its
///      `previewWithdraw` and `previewRedeem` and transfers its shares from the treasury to
///      the facility without redeeming them (`selfProcessOhmPurchases`). A vault with
///      asynchronous redemption reverts both previews, so `addAsset`, `setBackingVault`, and
///      `replaceAsset` reject it as the backing vault. The check is made when the vault takes
///      the designation and is not repeated later; `refreshAsyncRedeem` does not raise the
///      `asyncRedeem` flag of the backing vault.
///
///      A vault can switch to asynchronous redemption while it is the backing vault. It
///      then stays the backing vault, with its `asyncRedeem` flag unset, and the beats do
///      not burn the purchased OHM, which stays accumulated. While purchased OHM is waiting
///      and the backing value is not zero, its processing is skipped with
///      `OhmPurchasesProcessingSkipped`; with a zero backing value the processing returns
///      before it calls the vault, without an event. The weekly reset and the daily cycle
///      of the vault are skipped with `WeeklyResetSkipped` and `DailyCycleSkipped`. The
///      price gate reads the price of the backing reserve and does not call the vault, and
///      the other vaults are processed in steps of their own. The processing of the
///      accumulated OHM resumes when the vault serves the previews again, when
///      `setBackingVault` has designated another registered and enabled vault with
///      synchronous redemption, or when `replaceAsset` has put a vault of the same reserve
///      with synchronous redemption in its place; it then withdraws the shares of that
///      vault. `returnFundsToTreasury` burns the accumulated OHM without withdrawing its
///      backing.
///
///      `replaceAsset` puts another vault of the same reserve in the place of a registered
///      one, the backing vault included: the asset keeps its configuration, its yield
///      snapshots are taken from the new vault, and its reserve stays in the buyback pool.
///      The asset keeps its stored next yield and its unfunded yield as well, unless the
///      conversion rate of the replaced vault is below the rate snapshot of the asset or
///      cannot be read: the replacement then sets both amounts to zero, and they stay in the
///      treasury. A weekly reset keeps the two amounts of such a vault for the reset at which
///      its rate has recovered; a replaced vault has no further reset. No token is
///      transferred: the shares of the replaced vault stay on the facility, outside every
///      buyback pool unless the new vault has the same share token, and `rescue` moves them
///      to the treasury.
///
///      Lifecycle:
///      - `enable` (admin) performs a full restart: the yields and unfunded carries of
///        the enabled assets are zeroed, their yield snapshots are refreshed, and the
///        epoch counter is set so that the next `execute` performs a weekly reset. The
///        payload may seed the per-vault `nextYield` values (an empty seed array
///        restarts with zero yields). Funds held for the enabled assets stay in their
///        buyback pools and continue to be spent by the daily cycles.
///      - `disable` (emergency or admin) closes the live bond markets (best-effort) and
///        halts `execute` and `callback`; the funds and the accounting state are left in
///        place.
///      - `reEnable` (yrf_admin) resumes the interrupted week in place, and is only
///        available within the grace window after the disable.
///      - `returnFundsToTreasury` (emergency or admin) burns the purchased OHM and returns
///        the held balances to the treasury while the facility is disabled, sweeping each
///        vault independently.
///      - `seedCycle` (admin, once per `enable` restart, before its first beat) sets the
///        epoch counter and seeds the running week's buyback pools with treasury
///        withdrawals, which the weekly yield caps do not bound.
///
///      Kernel activity: while the facility is not an active policy of its Kernel,
///      `execute`, `callback`, the configurator setters, `setBackingOracle`, `setConfigurator`,
///      `setTask`, `setClearinghouseCalculator`, `setBondContracts`, `setStepGasLimit`,
///      `seedCycle`, `setGracePeriod`, `enable`, `reEnable`, `returnFundsToTreasury`, and
///      `rescue` revert with `IYieldRepurchaseFacilityV2_PolicyNotActive`. A revert of `execute`
///      on an inactive or disabled facility does not revert the heart beat: the task reports it
///      with `ExecutionSkipped`. `disable` does not read the Kernel activity. The funds of a
///      facility that the Kernel has deactivated are returned
///      through `returnFundsToTreasury` after the Kernel activates it again; `disable`
///      before that activation keeps `execute` and `callback` halted across it.
///
///      Reentrancy: one guard is held for the whole call by `execute`, `callback`,
///      `seedCycle`, every configurator setter, and `setBondContracts`, and by `disable`
///      while it closes the live markets. A call of any of them made while the guard is
///      held reverts with `ReentrancyGuardReentrantCall`. In all of them but `disable` the
///      guard is the first check, ahead of the Kernel activity and of the caller; `disable`
///      reads it after its enabled state, its caller, and its payload. The isolated steps
///      (`self*`) do not read the guard and accept only the facility as their caller.
///      `evaluatePriceGate`, which a beat runs as an isolated step as well, is a view that
///      any address can call. `returnFundsToTreasury`, `rescue`, `setStepGasLimit`,
///      `setGracePeriod`, `setBackingOracle`, `setClearinghouseCalculator`,
///      `setConfigurator`, `setTask`, `enable`, and `reEnable` do not take the guard: none of them
///      writes to the storage of the facility after a call to another contract that is not
///      static.
///
///      The configuration setters are callable only by the configurator, the
///      configuration policy bound through `setConfigurator`. The gas limit of the
///      isolated steps is set on the facility itself, through `setStepGasLimit`
///      (yrf_admin or admin).
///
///      The admin role is expected to be held only by the OCG timelock, so every
///      admin-gated function of this contract is de-facto timelocked.
// `IPeriodicTask` is not inherited or advertised: the Heart accepts a contract that advertises it
// as a periodic task, while `execute` of the facility accepts its task as the only caller
// forge-lint: disable-next-line(missing-inheritance)
contract YieldRepurchaseFacilityV2 is
    Policy,
    ReEnabler,
    PolicyEnablerV2,
    ReEnablerGracePeriod,
    ReentrancyGuardTransient,
    IBondCallback,
    IBasicRescueable,
    IVersioned,
    IYieldRepurchaseFacilityV2Write,
    IYieldRepurchaseFacilityV2View,
    IYieldRepurchaseFacilityV2Steps,
    IYieldRepurchaseRecipient
{
    using SafeERC20 for IERC20;
    using YieldRepurchaseFacilityV2AssetRegistryLib for YieldRepurchaseFacilityV2AssetRegistryLib.Registry;
    using YieldRepurchaseFacilityV2ClearinghouseLib for YieldRepurchaseFacilityV2ClearinghouseLib.Clearinghouses;
    using YieldRepurchaseFacilityV2BondMarketLib for YieldRepurchaseFacilityV2BondMarketLib.Markets;

    // ============ CONSTANTS ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    uint32 public constant override MAX_GRACE_PERIOD =
        YieldRepurchaseFacilityV2Constants.MAX_GRACE_PERIOD;

    /// @notice Minimum length of the `enable` payload.
    /// @dev Four 32-byte words: `initialDiscount`, `maxPricePremium`, the seed array
    ///      offset, and the seed array length.
    uint256 private constant _MIN_ENABLE_PARAMS_LENGTH = 128;

    // ============ IMMUTABLES ============ //

    /// @notice The OHM token.
    IERC20 private immutable _OHM;

    /// @notice The cached OHM decimals (9 on mainnet).
    uint8 private immutable _OHM_DECIMALS;

    // ============ MODULES ============ //

    TRSRYv1 internal TRSRY;
    PRICEv2 internal PRICE;
    CHREGv1 internal CHREG;

    /// @notice Cached `PRICE.decimals()`.
    uint8 internal _oracleDecimals;

    // ============ STATE ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    address public override configurator;

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    address public override backingOracle;

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    address public override bondTeller;

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    address public override bondAuctioneer;

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    uint256 public override initialDiscount;

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    uint256 public override maxPricePremium;

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    /// @dev Set by the constructor and changed through `setClearinghouseCalculator`. It shares
    ///      the storage slot of `stepGasLimit`, which every isolated step reads before it runs.
    address public override clearinghouseCalculator;

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    /// @dev Initialized by the constructor and changed through `setStepGasLimit`; the
    ///      value does not depend on `enable`. It shares the storage slot of the epoch
    ///      counter.
    uint32 public override stepGasLimit;

    /// @notice Running epoch counter, in the range `[0, 21)`.
    uint48 internal _epoch;

    /// @notice Whether the restart performed by the latest `enable` is still seedable.
    /// @dev Armed by the `enable` restart and consumed by `seedCycle` or by the weekly
    ///      reset; the first `execute` beat of a restart always performs the weekly
    ///      reset, because the restart pins the epoch counter to 20. The seeding window
    ///      is therefore exactly one seeding between an `enable` and its first beat.
    ///      While the flag is set, the epoch counter holds the restart value of 20: only
    ///      `enable` (which arms the flag), `seedCycle`, and `execute` (which both
    ///      consume it) write the counter.
    bool internal _cycleSeedable;

    /// @notice Accumulated OHM purchased via bond markets, not yet processed.
    /// @dev The OHM balance always covers this amount: `callback` verifies the quote
    ///      transfer against it before accounting.
    uint256 internal _ohmPurchased;

    /// @notice The asset registry: the per-vault configurations and accounting, the vault
    ///         list, the reserve lookup, and the backing vault designation.
    YieldRepurchaseFacilityV2AssetRegistryLib.Registry internal _registry;

    /// @notice The Clearinghouse records: the status, the reserve of the inclusion, and the
    ///         receivables offset of each Clearinghouse.
    YieldRepurchaseFacilityV2ClearinghouseLib.Clearinghouses internal _clearinghouses;

    /// @notice The bond market records: the funding vault and the amounts of each market
    ///         created on an auctioneer, and the tracked live market of each vault.
    YieldRepurchaseFacilityV2BondMarketLib.Markets internal _markets;

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    /// @dev Set through `setTask`; the constructor leaves it unset, because the task is
    ///      constructed with the address of the facility.
    address public override task;

    // ============ SETUP ============ //

    /// @dev The teller is resolved from the auctioneer (`getTeller`), so the pair is
    ///      consistent by construction.
    ///
    ///      Reverts if:
    ///      - `kernel_` or `ohm_` is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The `decimals()` read of `ohm_` fails
    ///        (`IYieldRepurchaseFacilityV2_DecimalsUnreadable`).
    ///      - `backingOracle_` is the zero address, or does not advertise `IBackingOracle`
    ///        and `IEnabler` through ERC165
    ///        (`IYieldRepurchaseFacilityV2_InvalidBackingOracle`).
    ///      - `backingOracle_` does not report `kernel_` through a readable `kernel()`
    ///        (`PolicyDependency` errors).
    ///      - The backing oracle does not report the 18 decimals of the backing value.
    ///      - `clearinghouseCalculator_` is not the zero address and does not advertise
    ///        `IYieldRepurchaseFacilityV2ClearinghouseCalculator` through ERC165
    ///        (`IYieldRepurchaseFacilityV2_InvalidClearinghouseCalculator`).
    ///      - `bondAuctioneer_` is the zero address or reports the zero address as its
    ///        teller (`IYieldRepurchaseFacilityV2_InvalidBondAuctioneer`).
    ///      - `gracePeriod_` is zero or not less than `MAX_GRACE_PERIOD`.
    ///      - `stepGasLimit_` is below `900_000` or above `5_000_000`.
    /// @param kernel_ The Olympus Kernel.
    /// @param ohm_ The OHM token address.
    /// @param backingOracle_ The OHM backing oracle policy address.
    /// @param clearinghouseCalculator_ The Clearinghouse interest calculator, or the zero
    ///        address to credit no Clearinghouse interest.
    /// @param bondAuctioneer_ The Bond Protocol SDA auctioneer.
    /// @param gracePeriod_ The initial re-enable grace window, in seconds.
    /// @param stepGasLimit_ The initial gas limit of one isolated step, in gas units.
    constructor(
        Kernel kernel_,
        address ohm_,
        address backingOracle_,
        address clearinghouseCalculator_,
        address bondAuctioneer_,
        uint32 gracePeriod_,
        uint32 stepGasLimit_
    ) Policy(kernel_) ReEnablerGracePeriod(gracePeriod_) {
        _requireNonzeroAddress(address(kernel_));
        _requireNonzeroAddress(ohm_);
        _requireValidGracePeriod(gracePeriod_);

        _OHM = IERC20(ohm_);
        (bool ohmDecimalsRead, uint8 ohmDecimals) = IERC20(ohm_).tryGetDecimals();
        if (!ohmDecimalsRead) revert IYieldRepurchaseFacilityV2_DecimalsUnreadable(ohm_);
        _OHM_DECIMALS = ohmDecimals;

        // The deployment is not activated in the Kernel yet, so the registry activation of
        // the oracle is not required here
        _setBackingOracle(backingOracle_, false);
        _setClearinghouseCalculator(clearinghouseCalculator_);
        _setBondContracts(bondAuctioneer_);
        _setStepGasLimit(stepGasLimit_);

        // Disabled by default by EnablerV2
    }

    /// @inheritdoc Policy
    /// @dev The modules are resolved and their versions validated by the linked
    ///      `YieldRepurchaseFacilityV2DependenciesLib`.
    ///
    ///      Reverts if:
    ///      - Any of the TRSRY, CHREG, or ROLES modules does not report major version 1.
    ///      - The PRICE module reports a major version other than 1 and 2, or major version
    ///        1 with a minor version below 2. The facility prices the assets through
    ///        `PRICE.getPrice(asset, variant)` and `PRICE.getPriceIn`, which the PRICE
    ///        module provides from version 1.2.
    ///      - `PRICE.decimals()` is not 18, the decimals of the backing value.
    function configureDependencies() external override returns (Keycode[] memory dependencies) {
        YieldRepurchaseFacilityV2DependenciesLib.Modules memory modules;
        (dependencies, modules) = YieldRepurchaseFacilityV2DependenciesLib.configureDependencies(
            kernel
        );

        TRSRY = TRSRYv1(modules.trsry);
        PRICE = PRICEv2(modules.price);
        CHREG = CHREGv1(modules.chreg);
        ROLES = ROLESv1(modules.roles);
        _oracleDecimals = modules.oracleDecimals;
    }

    /// @inheritdoc Policy
    /// @dev The facility requests only the TRSRY withdrawal permissions
    ///      (`withdrawReserves` and `increaseWithdrawApproval`).
    function requestPermissions()
        external
        pure
        override
        returns (Permissions[] memory permissions)
    {
        return YieldRepurchaseFacilityV2DependenciesLib.permissions();
    }

    /// @inheritdoc IVersioned
    function VERSION() external pure override returns (uint8 major, uint8 minor) {
        return (2, 0);
    }

    // ============ ROLE GATES ============ //

    /// @notice Reverts unless the caller holds the yrf_admin role or the admin role.
    modifier onlyYrfAdminOrAdminRole() {
        _requireAuthorized(!_hasRole(msg.sender, YRF_ADMIN_ROLE) && !_isAdmin(msg.sender));
        _;
    }

    /// @notice Reverts unless the facility is an active policy of its kernel and the caller is
    ///         the configurator.
    /// @dev Every function that carries the modifier carries `nonReentrant` before it, so the
    ///      reentrancy guard is checked and taken ahead of these two checks.
    modifier onlyConfigurator() {
        _requireConfigurator();
        _;
    }

    /// @notice Reverts with `IYieldRepurchaseFacilityV2_PolicyNotActive` unless the facility is
    ///         an active policy of its kernel.
    modifier givenActive() {
        _requireActive();
        _;
    }

    // ============ ENABLE / DISABLE ============ //

    /// @inheritdoc EnablerV2
    /// @dev Performs a full restart of the epoch cycle: the yields and unfunded carries
    ///      of the enabled assets are zeroed, their yield snapshots are refreshed, and
    ///      the epoch counter is set so that the next `execute` performs a weekly reset.
    ///      Disabled assets are left untouched; `enableAsset` resets them when they are
    ///      enabled. The payload may seed the next yield of enabled vaults; with an
    ///      empty seed array every enabled vault restarts with a zero yield. Funds held
    ///      for the enabled assets stay in their buyback pools and continue to be spent
    ///      by the daily cycles. For resuming an interrupted week after a disable, see
    ///      `reEnable`.
    ///
    ///      Reverts if:
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The payload is shorter than the minimum
    ///        `abi.encode(uint256, uint256, NextYieldSeed[])`.
    ///      - The payload does not `abi.decode` as `(uint256, uint256, NextYieldSeed[])`.
    ///      - The configurator is unset (`IYieldRepurchaseFacilityV2_InvalidConfigurator`).
    ///        The configurator is not called: `setConfigurator` validates the binding.
    ///      - The backing oracle does not advertise `IBackingOracle` and `IEnabler` through
    ///        ERC165 (`IYieldRepurchaseFacilityV2_InvalidBackingOracle`).
    ///      - The backing oracle does not report the facility's kernel through a readable
    ///        `kernel()`, its `isEnabled()` is not readable, or it is not an active policy
    ///        of the kernel or is disabled (`PolicyDependency` errors).
    ///      - The facility is not authorized as a market callback on the bond auctioneer
    ///        (`IYieldRepurchaseFacilityV2_CallbackNotAuthorized`).
    ///      - The initial discount is not less than 100% (`1e18`).
    ///      - The max price premium is above 1,000% (`10e18`).
    ///      - A seed references an unregistered or disabled vault.
    ///      - An enabled vault reports a zero conversion rate
    ///        (`IYieldRepurchaseFacilityV2_ZeroConversionRate`).
    ///      - The share valuation of an enabled vault (`previewRedeem`, or
    ///        `convertToAssets` for an asset with asynchronous redemption) or a
    ///        `balanceOf` read of its share token reverts.
    function _beforeEnable(bytes calldata data_) internal override {
        _requireActive();
        if (data_.length < _MIN_ENABLE_PARAMS_LENGTH)
            revert IYieldRepurchaseFacilityV2_InvalidEnableDataLength();

        _validateActivation();

        (
            uint256 initialDiscount_,
            uint256 maxPricePremium_,
            NextYieldSeed[] memory nextYieldSeeds
        ) = abi.decode(data_, (uint256, uint256, NextYieldSeed[]));
        _setInitialDiscount(initialDiscount_);
        _setMaxPricePremium(maxPricePremium_);

        _resetCycle(nextYieldSeeds);
    }

    /// @notice Restarts the weekly cycle: zeroes the yields and unfunded carries of the
    ///         enabled assets, applies the supplied next-yield seeds, refreshes their
    ///         yield snapshots, rewinds the epoch counter so that the next `execute`
    ///         performs a weekly reset, and opens the seeding window of `seedCycle`.
    /// @dev The restart of the per-asset accounting is performed by the linked
    ///      `YieldRepurchaseFacilityV2YieldLib`. Disabled assets are not touched and are
    ///      not seedable: a
    ///      seed for a disabled vault would be erased by the reset `enableAsset`
    ///      performs, so it is rejected instead. A single `NextYieldSet` event with the
    ///      resulting value is emitted per enabled vault; when the seed array contains
    ///      duplicates, the last entry wins.
    ///
    ///      Reverts if:
    ///      - An enabled vault reports a zero conversion rate, or a read of its snapshots
    ///        reverts.
    ///      - A seed references an unregistered or disabled vault.
    /// @param nextYieldSeeds_ The per-vault `nextYield` values to apply after the reset.
    function _resetCycle(NextYieldSeed[] memory nextYieldSeeds_) private {
        YieldRepurchaseFacilityV2YieldLib.restart(_registry, nextYieldSeeds_, _context());

        _epoch = YieldRepurchaseFacilityV2Constants.EPOCH_LENGTH - 1;
        // The restart opens the seeding window of `seedCycle`, closed by the first beat
        _cycleSeedable = true;
    }

    /// @inheritdoc EnablerV2
    /// @dev Closes the tracked live bond markets, best-effort, so no purchasable market
    ///      outlives the disable; the funds and the accounting state are left in place so
    ///      that `reEnable` can resume the interrupted week. Use `returnFundsToTreasury`
    ///      to sweep the funds after a disable when holding them on the facility is a
    ///      concern. A revert of the auctioneer, which is external, is absorbed and does
    ///      not revert the disable. The Kernel activity is not read, so the facility can be
    ///      disabled while it is not an active policy of its kernel.
    ///
    ///      The reentrancy guard is held while the markets are closed (`_closeAllMarkets`), so a
    ///      call of `execute`, of `callback`, or of another function that takes the guard made
    ///      from within a close reverts. `EnablerV2.disable` writes the enabled flag after this
    ///      hook returns, with the guard released and without a further external call.
    ///
    ///      Reverts if:
    ///      - `data_` is not empty (`IYieldRepurchaseFacilityV2_InvalidDisableDataLength`).
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    function _beforeDisable(bytes calldata data_) internal override {
        if (data_.length != 0) revert IYieldRepurchaseFacilityV2_InvalidDisableDataLength();
        _closeAllMarkets();
    }

    /// @notice Closes the tracked live bond market of every registered vault, best-effort,
    ///         under the reentrancy guard.
    /// @dev Reverts if the reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    function _closeAllMarkets() private nonReentrant {
        _markets.closeAllVaultMarkets(_context(), _registry.vaults);
    }

    /// @inheritdoc ReEnabler
    /// @dev The re-enable is restricted to the yrf_admin, the operational role of the
    ///      facility; the admin restarts through `enable` instead.
    ///
    ///      Reverts if:
    ///      - The caller does not hold the yrf_admin role.
    function _authorizeReEnable() internal view override {
        _requireRole(msg.sender, YRF_ADMIN_ROLE);
    }

    /// @inheritdoc ReEnabler
    /// @dev Resumes the interrupted epoch cycle in place: the epoch counter, the buyback
    ///      pools, and the yield snapshots are intentionally left untouched, so the
    ///      facility continues the week where it stopped. Epochs advance only while the
    ///      facility is enabled, so the week is stretched by the downtime; the vault
    ///      yield accrued during the downtime is captured by the next weekly reset, and
    ///      `nextYield` is withdrawn into the buyback pool exactly once per reset
    ///      regardless of the downtime. The grace-window check runs through `super`. The
    ///      configurator, the backing oracle, and the callback authorization are checked
    ///      with the conditions of `enable` (see `_validateActivation`).
    ///
    ///      Reverts if:
    ///      - The grace window since the disable has elapsed.
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The configurator is unset (`IYieldRepurchaseFacilityV2_InvalidConfigurator`).
    ///        The configurator is not called: `setConfigurator` validates the binding.
    ///      - The backing oracle does not advertise `IBackingOracle` and `IEnabler` through
    ///        ERC165 (`IYieldRepurchaseFacilityV2_InvalidBackingOracle`).
    ///      - The backing oracle does not report the facility's kernel through a readable
    ///        `kernel()`, its `isEnabled()` is not readable, or it is not an active policy
    ///        of the kernel or is disabled (`PolicyDependency` errors).
    ///      - The facility is not authorized as a market callback on the bond auctioneer
    ///        (`IYieldRepurchaseFacilityV2_CallbackNotAuthorized`).
    function _beforeReEnable() internal override(ReEnabler, ReEnablerGracePeriod) {
        super._beforeReEnable();
        _requireActive();
        _validateActivation();
    }

    /// @notice Validates the dependencies of the facility before it is enabled or re-enabled.
    /// @dev The checks are those of the linked `YieldRepurchaseFacilityV2DependenciesLib`
    ///      (`validateActivation`): the configurator is set, the backing oracle is compatible,
    ///      an active policy of the kernel, and enabled, and the facility is authorized as a
    ///      market callback on the bond auctioneer.
    function _validateActivation() private view {
        YieldRepurchaseFacilityV2DependenciesLib.validateActivation(
            kernel,
            configurator,
            backingOracle,
            bondAuctioneer
        );
    }

    /// @inheritdoc ReEnablerGracePeriod
    /// @dev The admin role is expected to be held only by the OCG timelock, so the grace
    ///      window is de-facto timelocked.
    ///
    ///      Reverts if:
    ///      - The caller does not hold the admin role.
    function _authorizeSetGracePeriod() internal view override onlyAdminRole {}

    /// @inheritdoc ReEnablerGracePeriod
    /// @dev Bounds the window: the grace period must be strictly shorter than one weekly
    ///      cycle (`MAX_GRACE_PERIOD`).
    ///
    ///      Reverts if:
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - `period_` is not less than `MAX_GRACE_PERIOD`.
    ///      - `period_` is zero.
    function setGracePeriod(uint32 period_) public override givenActive givenEnabled {
        _authorizeSetGracePeriod();
        _requireValidGracePeriod(period_);
        _setGracePeriod(period_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The function complements the `disable`, which only halts operation
    ///      and leaves the funds in place so that `reEnable` can resume the interrupted
    ///      week. Call this function after a disable when the facility is not expected to
    ///      be re-enabled soon, or when holding funds on the facility is a concern. The
    ///      per-vault `nextYield` and `unfundedYield` are intentionally preserved, so a
    ///      later `reEnable` or `enable` refunds the facility from the treasury at the
    ///      next weekly reset. The balances returned are those of OHM and of the share token
    ///      and the reserve of each registered vault: a token of no registered asset, such as
    ///      the shares of a vault that `replaceAsset` replaced, stays on the facility until
    ///      `rescue` moves it.
    ///
    ///      The sweep of each vault is isolated through a self-call that runs with at most
    ///      `stepGasLimit` gas (see `_callStep`): a vault whose sweep reverts or runs out
    ///      of that gas is skipped with a `FundsReturnSkipped` event, keeping its
    ///      balances in place, and is retried by the next call. The OHM burn and
    ///      transfer are not isolated: OHM is a protocol-owned token whose balance
    ///      always covers the tracked purchased amount.
    ///
    ///      Reverts if:
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The contract is enabled.
    ///      - The caller holds neither the emergency role nor the admin role.
    ///      - The sweep of a vault fails, and the gas remaining before it was below the step
    ///        requirement (`IYieldRepurchaseFacilityV2_InsufficientStepGas`). No vault is
    ///        skipped for a shortage of gas of the caller: the whole call reverts, and
    ///        repeated with more gas it sweeps the vault or skips it on its own account.
    function returnFundsToTreasury()
        external
        override
        givenActive
        givenDisabled
        onlyEmergencyOrAdminRole
    {
        uint256 purchasedOhm = _ohmPurchased;
        if (purchasedOhm != 0) {
            _ohmPurchased = 0;
            IBurnableERC20(address(_OHM)).burn(purchasedOhm);
        }

        // The OHM remaining after the burn is untracked (donated) balance
        _sweepToTrsry(address(_OHM));

        address[] storage vaults = _registry.vaults;
        uint256 vaultsLength = vaults.length;
        for (uint256 i; i < vaultsLength; ++i) {
            address vault = vaults[i];
            (bool success, bytes memory reason) = _callStep(
                abi.encodeCall(this.selfReturnVaultFunds, (vault))
            );
            if (!success) emit FundsReturnSkipped(vault, reason);
        }

        emit FundsReturnedToTreasury(purchasedOhm);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Steps
    /// @dev External only for the self-call isolation in `returnFundsToTreasury`.
    ///
    ///      Reverts if the caller is not the facility itself.
    function selfReturnVaultFunds(address vault_) external override {
        _requireCaller(address(this));

        ReserveAsset storage config = _registry.configs[vault_];
        _returnBalancesToTrsry(config.shareToken, config.reserve);
    }

    // ============ HEART BEAT ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The beat must survive a misbehaving vault, and a price or a backing value that
    ///      cannot be read: the processing of each vault, the processing of the purchased OHM,
    ///      and the evaluation of the price gate are isolated through self-calls, so a revert
    ///      skips the affected step with an event and the heartbeat continues. A beat runs its
    ///      steps in this order: the weekly reset of each vault when the week ends, the
    ///      processing of the purchased OHM, the evaluation of the price gate, and, while the
    ///      gate is open, the daily cycle of each vault. Skipped work is retried on the
    ///      following beats.
    ///
    ///      Each isolated step runs with at most `stepGasLimit` gas (see `_callStep`), so a
    ///      step that consumes its whole limit is skipped like a reverting one, and a beat
    ///      consumes at most about `(2 * N + 2) * stepGasLimit` gas in the steps of `N`
    ///      enabled vaults. The calls nested in a daily cycle (the reserve wrap, the
    ///      redeem, and the close and the creation of a market) run on the gas remaining in
    ///      that step.
    ///
    ///      A shortage of gas of the caller reverts the call. A step that succeeds is accepted
    ///      whatever gas it was handed, so a beat without a failure does not require gas that it
    ///      does not use, beyond what the calling frames keep back from their calls (EIP-150). A
    ///      step that fails before it was handed its full `stepGasLimit` is not skipped:
    ///      the whole call reverts, and repeated with more gas the beat completes the step,
    ///      or skips it on its own account. The same holds for the calls inside a step
    ///      whose failure is reported with an event: the reserve wrap, the redeem, the
    ///      close and the creation of a market, and the Clearinghouse calculator. The gas
    ///      of the caller therefore does not decide which part of the work of a beat is
    ///      skipped. An expensive price feed of the backing reserve is the exception: on a
    ///      shortage of gas the price gate can be evaluated without it (see
    ///      `evaluatePriceGate`).
    ///
    ///      The caller, the task of the facility, catches a revert of the call. For a shortage of
    ///      gas (`IYieldRepurchaseFacilityV2_InsufficientStepGas`, or a revert without data) and
    ///      for a beat sent from within a call that holds the reentrancy guard
    ///      (`ReentrancyGuardReentrantCall`) it reverts the heart beat until the beat is late by
    ///      the skip delay of the task, and from then on lets the beat go on without the facility;
    ///      after any other error it lets the beat go on at once. A beat that goes on without the
    ///      facility emits `ExecutionSkipped`. A call that reverts leaves the epoch as it was, so
    ///      the next beat repeats the same work.
    ///
    ///      The OHM price is read once per daily beat, by the evaluation of the price
    ///      gate, which hands it to the daily cycles (see `_ohmPrice`): the last
    ///      observation the PRICE module stored for OHM when that observation carries the
    ///      timestamp of the block and a non-zero price, and the current OHM price of the
    ///      module otherwise. `OlympusHeart.beat` stores the observations before it runs
    ///      the periodic tasks: while the module stores observations for OHM, a beat made
    ///      through it prices with the observation of its block. The observation is the
    ///      price resolved from the OHM feeds without the moving average: it is the
    ///      current price as resolved when it was stored while the module does not
    ///      include the moving average in the current OHM price. For an observation that
    ///      is missing, of another block, or zero, and for a read of the observation that
    ///      reverts, the evaluation resolves the current OHM price instead. It then reads
    ///      the feeds of OHM within the step gas limit, and a limit that does not cover
    ///      them leaves the gate not evaluated.
    ///
    ///      Market pricing is per asset: the daily cycle of each vault denominates that
    ///      OHM price in the vault's reserve at the current price of the reserve, which
    ///      the PRICE module resolves under the freshness thresholds of the configured
    ///      feeds, reverting on a stale feed or an unregistered reserve. The reserve
    ///      price is read inside the vault's isolated self-call, so a price failure of
    ///      one reserve skips only that vault's daily cycle.
    ///
    ///      The price gate compares the OHM price denominated in the backing reserve
    ///      against the backing value, which is taken as an amount of the backing reserve
    ///      per OHM and is not converted at the price of the backing reserve (see
    ///      `evaluatePriceGate`). Its evaluation has three outcomes:
    ///      - The gate is open: the daily cycles run.
    ///      - The gate is closed (a zero backing, a zero gate price, or a gate price below the
    ///        backing): the beat emits `PriceGateClosed` with the two values compared and opens
    ///        no market. A backing oracle that is not an active policy of the Kernel or is
    ///        disabled counts as a zero backing (see `_backing`), with which the processing of
    ///        the purchased OHM keeps it accumulated.
    ///      - The gate is not evaluated (a price or the backing value cannot be read, or the
    ///        evaluation needs more gas than the step gas limit): the beat emits
    ///        `PriceGateEvaluationFailed` with the reason and opens no market.
    ///
    ///      In each of them the epoch has advanced, and the weekly reset and the processing of
    ///      the purchased OHM, which do not depend on the gate, have run. Without an open gate
    ///      the live markets are not closed, and the buyback pools stay for the following daily
    ///      cycles.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The facility is disabled (`NotEnabled`).
    ///      - The caller is not the task (`IYieldRepurchaseFacilityV2_InvalidCaller`), which is
    ///        every caller while no task is set.
    ///      - An isolated step fails, or a call inside it whose failure would be reported with an
    ///        event, and the gas remaining before the step was below the step requirement
    ///        (`IYieldRepurchaseFacilityV2_InsufficientStepGas`; without data when the gas left
    ///        does not cover the error).
    function execute() external override nonReentrant {
        _requireActive();
        _requireEnabled();
        _requireCaller(task);
        _epoch += 1;

        if (_epoch % YieldRepurchaseFacilityV2Constants.EPOCHS_PER_DAY != 0) return;

        if (_epoch == YieldRepurchaseFacilityV2Constants.EPOCH_LENGTH) _weeklyReset();

        // The purchased OHM is processed before the price gate, so the burn continues
        // while markets are skipped.
        {
            (bool success, bytes memory reason) = _callStep(
                abi.encodeCall(this.selfProcessOhmPurchases, ())
            );
            if (!success) emit OhmPurchasesProcessingSkipped(reason);
        }

        // Below the backing, each purchase would release more backing on the burn than
        // the reserve it spends, growing the pool on every cycle, so market creation
        // is skipped for every vault. Skipping before any redeem also keeps the reserve
        // in the yield-earning vaults; the unspent pool rolls into the following days.
        uint256 ohmPrice;
        {
            (bool success, bytes memory result) = _callStep(
                abi.encodeCall(this.evaluatePriceGate, ())
            );
            // Whether the OHM price is at or above the backing is not known, so no market opens
            if (!success) {
                emit PriceGateEvaluationFailed(result);
                return;
            }

            bool open;
            uint256 gatePrice;
            uint256 backing;
            // The success returndata is the four-word return of `evaluatePriceGate`, below the
            // `MAX_RETURNDATA_LENGTH` cap
            (open, ohmPrice, gatePrice, backing) = abi.decode(
                result,
                (bool, uint256, uint256, uint256)
            );
            if (!open) {
                emit PriceGateClosed(gatePrice, backing);
                return;
            }
        }

        // In the range [1, 7]: the weekly reset has wrapped the epoch to zero
        uint256 daysRemaining = YieldRepurchaseFacilityV2Constants.DAYS_PER_WEEK -
            uint256(_epoch / YieldRepurchaseFacilityV2Constants.EPOCHS_PER_DAY);

        address[] storage vaults = _registry.vaults;
        uint256 vaultsLength = vaults.length;
        for (uint256 i; i < vaultsLength; ++i) {
            address vault = vaults[i];
            if (!_registry.configs[vault].isAssetEnabled) continue;

            (bool success, bytes memory reason) = _callStep(
                abi.encodeCall(this.selfProcessVaultDaily, (vault, daysRemaining, ohmPrice))
            );
            if (!success) emit DailyCycleSkipped(vault, reason);
        }
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Steps
    /// @dev External only for the self-call isolation in `execute`. The function is intentionally
    ///      not `nonReentrant`: it executes within the guard held by `execute`. `ohmPrice_` is
    ///      denominated in the vault's reserve first, at the current price of the reserve (see
    ///      `_priceIn`); the bid is then sized from the facility's balances by the linked
    ///      `YieldRepurchaseFacilityV2BuybackPoolLib`, which compares the conversion rate of the
    ///      vault with its rate snapshot first, wraps the idle reserve of a sell-shares asset, and
    ///      redeems the shares covering the reserve shortfall of the bid through the checked
    ///      self-calls, and the market is opened by the linked
    ///      `YieldRepurchaseFacilityV2BondMarketLib`. A zero bid or capacity opens no market.
    ///
    ///      Reverts if:
    ///      - The caller is not the facility itself.
    ///      - The read of the current price of the vault's reserve reverts.
    ///      - The division of `ohmPrice_` by the reserve price fails.
    ///      - The conversion rate of the vault is below its rate snapshot by more than 0.1%
    ///        plus two units (`IYieldRepurchaseFacilityV2_ConversionRateBelowSnapshot`).
    ///      - A read of the vault or of a balance of its tokens reverts.
    ///      - The wrap, the redeem, or the close or the creation of a market fails in a step that
    ///        was handed less than the step gas limit (see `_callStep`).
    function selfProcessVaultDaily(
        address vault_,
        uint256 daysRemaining_,
        uint256 ohmPrice_
    ) external override {
        _requireCaller(address(this));

        ReserveAsset storage config = _registry.configs[vault_];
        uint256 oraclePrice = _priceIn(ohmPrice_, config.reserve);

        uint256 capacity = YieldRepurchaseFacilityV2BuybackPoolLib.dailyBid(config, daysRemaining_);
        if (capacity == 0) return;

        _markets.openMarket(_context(), config, capacity, oraclePrice);
    }

    /// @notice Performs the weekly reset: projects the yield of the coming week,
    ///         refreshes the yield snapshots, and withdraws the previously stored
    ///         projection from the treasury into the buyback pool.
    /// @dev The yield enters the buyback pool through two channels: the stored `nextYield`
    ///      projection, withdrawn from the treasury here, and the appreciation of the shares
    ///      held by the facility, included in the balance-based daily bids. The projection does
    ///      not read the facility's balances, so they never influence the withdrawal.
    ///
    ///      The projection credits the rate change on the stored balance snapshot (see
    ///      `YieldRepurchaseFacilityV2YieldLib.beginWeeklyReset`), so the channels overlap for the
    ///      shares that move from the treasury to the facility after the snapshot, such as the
    ///      backing withdrawn for the burned OHM: those shares stay in the basis of the following
    ///      projection, and their appreciation also enters the daily bids while the facility holds
    ///      them.
    ///
    ///      The processing of each vault is isolated through a self-call that runs with at most
    ///      `stepGasLimit` gas (see `_callStep`): a vault whose processing reverts or runs out of
    ///      that gas is skipped for the week with a `WeeklyResetSkipped` event and retried at the
    ///      following reset. The stored `nextYield` of a skipped vault stays in place and is
    ///      withdrawn once, at the first reset that succeeds, up to the weekly yield cap. A skipped
    ///      reset forfeits that week's Clearinghouse interest of the vault: the following reset
    ///      projects the interest anew, for one week only.
    ///
    ///      A vault whose conversion rate is below its rate snapshot has its week deferred: the
    ///      step succeeds and emits `WeeklyResetDeferred`, nothing is withdrawn from the treasury,
    ///      no yield is projected, and the stored `nextYield`, the `unfundedYield`, and the rate
    ///      snapshot are left unchanged. The two stored amounts are withdrawn once, up to the
    ///      weekly yield cap, by the first reset at which the rate is at or above the snapshot, and
    ///      that reset credits the increase of the rate above the snapshot on the share amount the
    ///      protocol held at the last deferred week. A deferred week does not credit that week's
    ///      Clearinghouse interest of the vault, as a skipped one does not. The other vaults of the
    ///      beat are processed independently.
    ///
    ///      A disabled asset is passed over without an event: nothing is projected for it, the
    ///      interest of the Clearinghouses counted for its reserve included.
    function _weeklyReset() private {
        _epoch = 0;
        // Closes the seeding window of `seedCycle`: the first beat of an `enable`
        // restart always performs the weekly reset, because the restart pins the epoch
        // counter to 20. The write shares the slot of the epoch counter.
        _cycleSeedable = false;

        address[] storage vaults = _registry.vaults;
        uint256 vaultsLength = vaults.length;
        for (uint256 i; i < vaultsLength; ++i) {
            address vault = vaults[i];
            if (!_registry.configs[vault].isAssetEnabled) continue;

            (bool success, bytes memory reason) = _callStep(
                abi.encodeCall(this.selfProcessVaultReset, (vault))
            );
            if (!success) emit WeeklyResetSkipped(vault, reason);
        }
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Steps
    /// @dev External only for the self-call isolation in `_weeklyReset`. The function is
    ///      intentionally not `nonReentrant`: it executes within the guard held by
    ///      `execute`.
    ///
    ///      The projection and the snapshots are performed by the linked
    ///      `YieldRepurchaseFacilityV2YieldLib` around the treasury withdrawal, which
    ///      stays here. The funding target is the stored `nextYield` plus the
    ///      `unfundedYield` carried from earlier shortfalls, at most the `weeklyYieldCap` of
    ///      the vault; it does not depend on the facility's balances. The remainder of the
    ///      target the treasury balance cannot cover is stored back into `unfundedYield` and
    ///      retried at the following reset; what the cap cut is not.
    ///
    ///      At a conversion rate below the rate snapshot of the vault the library defers
    ///      the week (`YieldRepurchaseFacilityV2YieldLib.beginWeeklyReset`): it emits
    ///      `WeeklyResetDeferred` and sets the balance snapshot to the protocol-held
    ///      share amount valued at the rate snapshot, and the step returns without a
    ///      treasury withdrawal, with the stored `nextYield`, the `unfundedYield`, and the
    ///      rate snapshot unchanged.
    ///
    ///      The library reads the Clearinghouse interest of the vault from the calculator with
    ///      `CLEARINGHOUSE_CALCULATOR_GAS_LIMIT` gas and emits `ClearinghouseYieldCredited` with
    ///      the credited amount; a failure of the calculator emits `ClearinghouseYieldFailed`
    ///      and does not fail the step.
    ///
    ///      Reverts if:
    ///      - The caller is not the facility itself.
    ///      - The calculator fails in a step that was handed less than the step gas limit (see
    ///        `_callStep`).
    ///      - A read of the vault, of a balance of its share token, or of the active
    ///        Clearinghouses reverts.
    ///      - The withdrawal fails the comparison with the rate snapshot this reset has taken
    ///        (`IYieldRepurchaseFacilityV2_WithdrawalSharesTooHigh`,
    ///        `IYieldRepurchaseFacilityV2_WithdrawalValueTooLow`).
    ///      - The treasury withdrawal reverts.
    function selfProcessVaultReset(address vault_) external override {
        _requireCaller(address(this));

        ReserveAsset storage config = _registry.configs[vault_];
        Context memory context_ = _context();

        (bool deferred, uint256 fundingTarget) = YieldRepurchaseFacilityV2YieldLib.beginWeeklyReset(
            config,
            context_
        );
        // A deferred week withdraws nothing: the stored yield and the unfunded carry stay
        // in place for the first reset at a rate at or above the rate snapshot.
        if (deferred) return;

        uint256 funded = _fundFromTreasury(config, fundingTarget);

        YieldRepurchaseFacilityV2YieldLib.finishWeeklyReset(
            config,
            context_,
            fundingTarget,
            funded
        );
    }

    /// @notice Withdraws vault shares worth `amount_` (in reserve units) from the
    ///         treasury into the buyback pool.
    /// @dev The shares and their value are sized and compared with the rate snapshot of the
    ///      vault by the linked `YieldRepurchaseFacilityV2BuybackPoolLib` (`quoteWithdrawal`).
    ///      The share amount covers `amount_` rounded up, limited to the treasury balance of the
    ///      share token with a `FundingShortfall` event; the caller carries the remainder, which
    ///      is retried at the next reset. The funded value is the value of the withdrawn shares,
    ///      rounded down.
    ///
    ///      Reverts if:
    ///      - The withdrawal fails a comparison with the rate snapshot (see `quoteWithdrawal`).
    ///      - The share valuation of the vault, the `balanceOf` read of its share token, or the
    ///        withdrawal from the treasury reverts.
    /// @return funded The funded value, in reserve units.
    // Reached from the `seedCycle` loop over the admin-supplied seeds; the other loops reach it
    // only through the isolating self-calls.
    // forge-lint: disable-next-item(calls-loop)
    function _fundFromTreasury(
        ReserveAsset storage config_,
        uint256 amount_
    ) private returns (uint256 funded) {
        if (amount_ == 0) return 0;

        uint256 shares;
        uint256 requested;
        (shares, funded, requested) = YieldRepurchaseFacilityV2BuybackPoolLib.quoteWithdrawal(
            config_,
            address(TRSRY),
            amount_
        );
        if (requested > shares) emit FundingShortfall(config_.vault, requested, shares);
        if (shares == 0) return 0;

        _withdrawShares(config_.shareToken, shares);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Steps
    /// @dev External only for the self-call isolation of the wrap of the daily cycle:
    ///      the daily cycle of the linked `YieldRepurchaseFacilityV2BuybackPoolLib`
    ///      reaches this function through a call to the facility, and the wrap itself
    ///      (`wrapReserve`) runs in that library. The function is intentionally not
    ///      `nonReentrant`: it executes within the guard held by `execute`. The received
    ///      amount is measured as the balance delta of the share token. The vault is approved
    ///      the exact amount, and an allowance it leaves after the deposit is reset to zero. An
    ///      amount whose `previewDeposit` is zero is not deposited, and the call returns.
    ///
    ///      Reverts if:
    ///      - The caller is not the facility itself.
    ///      - The `previewDeposit` or the deposit reverts.
    ///      - The vault left an allowance of the reserve and its reset to zero fails.
    ///      - The received shares are below `previewDeposit(amount_)`.
    function selfWrapReserve(address vault_, uint256 amount_) external override {
        _requireCaller(address(this));

        YieldRepurchaseFacilityV2BuybackPoolLib.wrapReserve(_registry.configs[vault_], amount_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Steps
    /// @dev External only for the self-call isolation of the redeem of the daily cycle:
    ///      the daily cycle of the linked `YieldRepurchaseFacilityV2BuybackPoolLib`
    ///      reaches this function through a call to the facility, and the redeem itself
    ///      (`redeemChecked`) runs in that library. The function is intentionally not
    ///      `nonReentrant`: it executes within the guard held by the external entry
    ///      point. The received amount is measured as the reserve balance delta.
    ///
    ///      Reverts if:
    ///      - The caller is not the facility itself.
    ///      - The redeem reverts.
    ///      - The received reserve is below `previewRedeem(shares_)`.
    function selfRedeemChecked(
        address vault_,
        uint256 shares_
    ) external override returns (uint256 received) {
        _requireCaller(address(this));

        return
            YieldRepurchaseFacilityV2BuybackPoolLib.redeemChecked(
                _registry.configs[vault_],
                shares_
            );
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Steps
    /// @dev External only for the self-call isolation in `execute`. The function is
    ///      intentionally not `nonReentrant`: it executes within the guard held by
    ///      `execute`. Without a backing vault, or when the scaled backing amount, the
    ///      withdrawable share amount, or the pro-rated burn amount is zero, the
    ///      accumulated OHM is kept for later processing and nothing is withdrawn. The
    ///      backing amount is the purchased OHM multiplied by the backing value, taken as
    ///      an amount of the backing reserve per OHM: the price of the backing reserve is
    ///      not read. The backing amount is zero while the backing oracle is not an active
    ///      policy of the Kernel or is disabled (see `_backing`). When the treasury balance
    ///      caps the withdrawal below the backing amount, the burn is pro-rated down
    ///      (floor) and the remainder stays accumulated.
    ///
    ///      The shares and their value are sized by the linked
    ///      `YieldRepurchaseFacilityV2BuybackPoolLib` (`quoteWithdrawal`), which compares both
    ///      with the rate snapshot of the backing vault. The burn amount follows the value the
    ///      vault reports for the shares, so a vault that understates that value alone would
    ///      have the shares withdrawn for a smaller burn; the comparison bounds the withdrawal
    ///      to the backing of the burned OHM at the snapshot, up to the tolerance and the
    ///      roundings. The backing itself has no limit in amount.
    ///
    ///      Reverts if:
    ///      - The caller is not the facility itself.
    ///      - A read of the backing oracle reverts (see `_backing`).
    ///      - The withdrawal fails the comparison with the rate snapshot
    ///        (`IYieldRepurchaseFacilityV2_WithdrawalSharesTooHigh`,
    ///        `IYieldRepurchaseFacilityV2_WithdrawalValueTooLow`).
    ///      - The share valuation of the backing vault, the `balanceOf` read of its share
    ///        token, the withdrawal from the treasury, or the burn reverts.
    function selfProcessOhmPurchases() external override {
        _requireCaller(address(this));

        uint256 purchased = _ohmPurchased;
        if (purchased == 0) return;

        address backingVault_ = _registry.backingVault;
        if (backingVault_ == address(0)) return;

        uint256 backingPerOhm = _backing();

        // backingAmount18 = purchased (9 dec) * backingPerOhm (18 dec) / 10^9
        // backingAmount   = scaleBackingAmount(backingAmount18, reserveDecimals).
        // backingPerOhm (USD per OHM) is applied as backing reserve per OHM, so the result
        // is in backing reserve units without a read of the reserve price.
        uint256 backingAmount18 = YieldRepurchaseFacilityV2MathLib.backingAmount(
            purchased,
            backingPerOhm,
            _OHM_DECIMALS
        );
        ReserveAsset storage backingConfig = _registry.configs[backingVault_];
        uint256 backingAmount = YieldRepurchaseFacilityV2MathLib.scaleBackingAmount(
            backingAmount18,
            backingConfig.reserveDecimals
        );
        if (backingAmount == 0) return;

        uint256 shares;
        uint256 funded;
        // A treasury balance that does not cover the backing amount is not reported with an
        // event: the OHM without a withdrawal stays accumulated. The requested share amount is
        // therefore not used.
        // forge-lint: disable-next-item(unused-return)
        (shares, funded, ) = YieldRepurchaseFacilityV2BuybackPoolLib.quoteWithdrawal(
            backingConfig,
            address(TRSRY),
            backingAmount
        );
        if (shares == 0) return;

        // The burn amount is derived from the withdrawable value before the withdrawal,
        // so nothing is withdrawn unless OHM is burned for it.
        uint256 ohmToBurn = YieldRepurchaseFacilityV2MathLib.ohmToBurn(
            purchased,
            funded,
            backingAmount
        );
        if (ohmToBurn == 0) return;

        _ohmPurchased = purchased - ohmToBurn;

        _withdrawShares(backingConfig.shareToken, shares);
        IBurnableERC20(address(_OHM)).burn(ohmToBurn);

        emit OhmPurchasesProcessed(ohmToBurn, funded);
    }

    // ============ BOND CALLBACK ============ //

    /// @inheritdoc IBondCallback
    /// @dev The teller transfers the quote OHM before invoking the callback; the received
    ///      amount is checked against the tracked accounting, which enforces the burn
    ///      invariant `_OHM.balanceOf(this) >= _ohmPurchased`. OHM donated to the facility
    ///      counts toward the balance, so it can cover a missing quote transfer up to the
    ///      donated amount.
    ///
    ///      The market record is looked up under the current `bondAuctioneer`, so after a
    ///      bond-contract change an id colliding with a market of the outgoing contracts
    ///      cannot reach the stale record. Only the tracked live market of the vault is
    ///      purchasable: a market that has been superseded or whose close was attempted
    ///      is rejected even when it is still live on the auctioneer.
    ///
    ///      `outputAmount_` is teller-computed and not validated here: the payout is
    ///      bounded only by the payout-token balance held by the facility, whose transfer
    ///      reverts on an insufficient balance.
    ///
    ///      Reverts if:
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller is not the teller.
    ///      - The market was not created by this facility on the current auctioneer.
    ///      - The market is not the tracked live market of its vault.
    ///      - The market's asset is disabled.
    ///      - The OHM balance is below `_ohmPurchased + inputAmount_`.
    ///      - The payout-token balance is below `outputAmount_`.
    function callback(
        uint256 id_,
        uint256 inputAmount_,
        uint256 outputAmount_
    ) external override nonReentrant {
        _requireActive();
        _requireEnabled();
        _requireCaller(bondTeller);

        address auctioneer = bondAuctioneer;
        address vault = _markets.marketVaults[auctioneer][id_];
        if (vault == address(0)) revert IYieldRepurchaseFacilityV2_UnknownMarket();
        if (_markets.liveMarketIds[vault] != id_ + 1)
            revert IYieldRepurchaseFacilityV2_MarketNotCurrent();

        ReserveAsset storage config = _registry.configs[vault];
        _requireAssetEnabled(config);

        if (_selfBalance(address(_OHM)) < _ohmPurchased + inputAmount_)
            revert IYieldRepurchaseFacilityV2_QuoteNotReceived();

        _ohmPurchased += inputAmount_;
        uint256[2] storage marketAmounts = _markets.amounts[auctioneer][id_];
        marketAmounts[0] += inputAmount_;
        marketAmounts[1] += outputAmount_;

        IERC20(config.sellShares ? config.shareToken : config.reserve).safeTransfer(
            msg.sender,
            outputAmount_
        );
    }

    /// @inheritdoc IBondCallback
    /// @dev The amounts are scoped to the markets created on the current
    ///      `bondAuctioneer`.
    function amountsForMarket(
        uint256 id_
    ) external view override returns (uint256 in_, uint256 out_) {
        uint256[2] storage marketAmounts = _markets.amounts[bondAuctioneer][id_];
        return (marketAmounts[0], marketAmounts[1]);
    }

    /// @inheritdoc IBondCallback
    /// @dev Not supported: the facility serves only its own markets, authorized through
    ///      the market records. Always reverts.
    function whitelist(address, uint256) external pure override {
        revert IYieldRepurchaseFacilityV2_NotSupported();
    }

    /// @inheritdoc IBondCallback
    /// @dev Not supported: the facility serves only its own markets, authorized through
    ///      the market records. Always reverts.
    function blacklist(address, uint256) external pure override {
        revert IYieldRepurchaseFacilityV2_NotSupported();
    }

    // ============ ADMIN FUNCTIONS ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev Callable only by the configurator.
    ///
    ///      The asset is registered in the enabled state. The validation, the
    ///      registration, and the backing vault designation are performed by the linked
    ///      `YieldRepurchaseFacilityV2AssetRegistryLib`.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The vault address is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The vault is already registered.
    ///      - The vault reports the zero address as its underlying asset
    ///        (`IYieldRepurchaseFacilityV2_VaultProbeZeroResult`).
    ///      - The `decimals()` read of the reserve or the share token fails
    ///        (`IYieldRepurchaseFacilityV2_DecimalsUnreadable`).
    ///      - The vault's underlying asset decimals exceed 18.
    ///      - The vault advertises asynchronous deposits (`IERC7540Deposit`) through
    ///        ERC165.
    ///      - The vault advertises asynchronous redemption (`IERC7540Redeem`) through
    ///        ERC165 without advertising ERC7575, or while `sellShares` is unset.
    ///      - The vault advertises ERC7575 through ERC165 and reports the zero address
    ///        as its `share()` (`IYieldRepurchaseFacilityV2_VaultProbeZeroResult`).
    ///      - The share token decimals do not match the reserve decimals (a vault with a
    ///        decimals offset is not supported).
    ///      - The vault, its share token, or its reserve token is OHM, the vault or the
    ///        share token equals the reserve, or any of the three collides with the
    ///        vault, the share token, or the reserve of a registered asset.
    ///      - A probe of the vault with one whole share or one whole reserve unit
    ///        (`previewRedeem`, `previewWithdraw`, and `previewDeposit`; for a vault with
    ///        asynchronous redemption `convertToAssets`, `convertToShares`, and
    ///        `previewDeposit`) reverts, returns less than one word, or returns zero.
    ///      - The weekly yield cap is zero (`IYieldRepurchaseFacilityV2_ZeroWeeklyYieldCap`).
    ///      - `initialConversionRate` is zero
    ///        (`IYieldRepurchaseFacilityV2_ZeroConversionRate`).
    ///      - `initialConversionRate` exceeds the vault's conversion rate: its
    ///        `previewRedeem` of one whole share, or its `convertToAssets` for a vault with
    ///        asynchronous redemption
    ///        (`IYieldRepurchaseFacilityV2_InitialConversionRateTooHigh`).
    ///      - The `PRICE.getPriceIn(OHM, reserve)` probe reverts (for example when the
    ///        reserve is not registered in the PRICE module) or returns zero.
    ///      - The yield buyback share exceeds 100% (`1e18`).
    ///      - `setAsBackingVault` is set while a backing vault is already designated.
    ///      - `setAsBackingVault` is set for a vault that advertises asynchronous
    ///        redemption (`IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem`),
    ///        whether or not `sellShares` is set.
    function addAsset(
        AddAssetParams calldata params_
    ) external override nonReentrant onlyConfigurator {
        _registry.addAsset(_context(), params_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The admin role is expected to be held only by the OCG timelock, so the
    ///      function is de-facto timelocked.
    ///
    ///      The seedable flag is armed by every `enable` restart and consumed here
    ///      before any external interaction, or by the first `execute` beat of the
    ///      restart, whichever comes first. The window is therefore hermetic: at most
    ///      one seeding per restart, and never after a beat has advanced the counter.
    ///      While the flag is armed the epoch counter holds the restart value of 20, so
    ///      no separate epoch check is needed.
    ///
    ///      Per seed, `BuybackPoolSeeded` is emitted before the funding withdrawal
    ///      runs, so the event precedes a `FundingShortfall` it may cause. The weekly yield
    ///      cap of the vault is not applied to the seed. The remainder the treasury balance
    ///      cannot cover is added to the vault's `unfundedYield` and retried at the following
    ///      weekly reset, which applies the cap to it together with the stored `nextYield`.
    ///
    ///      Each withdrawal is compared with the stored rate snapshot of its vault, taken by
    ///      the `enable` restart or by the later registration or enable of the asset. A failed
    ///      comparison rejects the whole seeding.
    ///
    ///      Reverts if:
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The contract is disabled.
    ///      - The caller does not hold the admin role.
    ///      - The seeding window is closed: the restart has already been seeded, or a
    ///        beat has run since the `enable`.
    ///      - `epoch_` is not below the weekly epoch count of 21.
    ///      - A seed references an unregistered or disabled vault.
    ///      - A seeded amount is zero (`IYieldRepurchaseFacilityV2_ZeroAmount`).
    ///      - A withdrawal fails the comparison with the rate snapshot of its vault
    ///        (`IYieldRepurchaseFacilityV2_WithdrawalSharesTooHigh`,
    ///        `IYieldRepurchaseFacilityV2_WithdrawalValueTooLow`).
    ///      - The treasury withdrawal or a share valuation of a seeded vault reverts.
    function seedCycle(
        uint48 epoch_,
        BuybackPoolSeed[] calldata poolSeeds_
    ) external override nonReentrant givenActive givenEnabled onlyAdminRole {
        if (!_cycleSeedable) revert IYieldRepurchaseFacilityV2_CycleNotSeedable();
        _cycleSeedable = false;

        if (epoch_ >= YieldRepurchaseFacilityV2Constants.EPOCH_LENGTH)
            revert IYieldRepurchaseFacilityV2_EpochSeedTooHigh();
        _epoch = epoch_;

        uint256 seedsLength = poolSeeds_.length;
        for (uint256 i; i < seedsLength; ++i) {
            BuybackPoolSeed calldata seed = poolSeeds_[i];
            ReserveAsset storage config = _requireRegistered(seed.vault);
            _requireAssetEnabled(config);
            _requireNonzeroAmount(seed.amount);

            emit BuybackPoolSeeded(seed.vault, seed.amount, epoch_);

            uint256 funded = _fundFromTreasury(config, seed.amount);
            config.unfundedYield += YieldRepurchaseFacilityV2MathLib.unfundedRemainder(
                seed.amount,
                funded
            );
        }
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev Callable only by the configurator.
    ///
    ///      The removal is validated and performed by the linked
    ///      `YieldRepurchaseFacilityV2AssetRegistryLib`. The vault's tracked live bond
    ///      market, if any is left, is closed best-effort: a revert of the auctioneer is
    ///      absorbed and the market is left to expire, its purchases reverting in
    ///      `callback` for the de-registered asset. The balances are returned to the
    ///      treasury here, before the de-registration. A vault that the function rejects as
    ///      the backing vault or for its Clearinghouse yield cap is exchanged for another
    ///      vault of its reserve through `replaceAsset`.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The vault is not registered.
    ///      - The vault is currently enabled.
    ///      - The vault is currently set as the `backingVault`.
    ///      - The Clearinghouse yield cap of the vault is not zero, a calculator is set, and the
    ///        calculator, called with `CLEARINGHOUSE_CALCULATOR_GAS_LIMIT` gas, counts at least
    ///        one Clearinghouse for the reserve of the vault or fails
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseYieldCapNotZero`).
    function removeAsset(address vault_) external override nonReentrant onlyConfigurator {
        _registry.validateRemove(vault_, clearinghouseCalculator, address(CHREG));

        _markets.closeVaultMarket(_context(), vault_);
        ReserveAsset storage config = _registry.configs[vault_];
        _returnBalancesToTrsry(config.shareToken, config.reserve);

        _registry.remove(vault_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev Callable only by the configurator.
    ///
    ///      The replacement is validated and stored by the linked
    ///      `YieldRepurchaseFacilityV2AssetRegistryLib`, and the snapshots are taken by the
    ///      linked `YieldRepurchaseFacilityV2YieldLib`. The steps run in this order: the
    ///      best-effort close of the tracked live bond market of the replaced vault, where a
    ///      revert of the auctioneer is absorbed with `MarketCloseFailed`; the validation,
    ///      which reads the share token and the redemption class of the new vault; the read of
    ///      the conversion rate of the replaced vault; the move of the asset to the new vault,
    ///      with `AssetReplaced`, `NextYieldSet` with a zero value when the stored amounts are
    ///      dropped, and, for the backing vault, `BackingVaultSet`; and the snapshots of the new
    ///      vault. A replacement that the validation rejects reverts the close with it. The
    ///      close is the one call that can change state outside the facility, and it precedes
    ///      the move: the calls that follow it are static.
    ///
    ///      The stored next yield and the unfunded yield of the asset are set to zero when the
    ///      conversion rate of the replaced vault is below the rate snapshot of the asset, the
    ///      condition on which a weekly reset defers the week, or cannot be read; a rate equal
    ///      to the snapshot or above it keeps them, a rate that is wrongly high included. The rate
    ///      is read by the stored redemption class of the asset (`previewRedeem`, or
    ///      `convertToAssets` for an asset flagged `asyncRedeem`) through a static call with
    ///      `REPLACED_VAULT_RATE_GAS_LIMIT` gas of the registry library, whose failure is not
    ///      propagated: a replaced vault that reverts, consumes the gas it is handed, holds no
    ///      code, or does not return one word reads as unreadable and does not stop the
    ///      replacement. A vault that switched to asynchronous redemption while its flag is
    ///      unset reverts `previewRedeem` and reads as unreadable as well. The read follows a
    ///      gas requirement, so a call made with too little gas reverts and does not drop the
    ///      amounts.
    ///
    ///      No token is transferred. The share token of the replaced vault is called only when
    ///      it is that vault itself, for the rate, or the share token of the new vault as well,
    ///      for its decimals and the balance snapshot. The reserve balance of the facility
    ///      stays the buyback pool of the asset. The balance of the replaced share token stays
    ///      on the facility: when the new vault has another share token, that balance belongs
    ///      to no registered asset, the daily cycles do not spend it, `returnFundsToTreasury`
    ///      does not sweep it, and `rescue` moves it to the treasury; when the new vault has
    ///      the same share token, the balance stays the buyback pool of the asset and `rescue`
    ///      rejects the token.
    ///
    ///      The market record of a market of the replaced vault keeps naming that vault, whose
    ///      tracked market is cleared, and the reentrancy guard reverts an `execute` made from
    ///      within the close, which would open and track a market of the replaced vault. So
    ///      `callback` rejects a purchase on such a market with
    ///      `IYieldRepurchaseFacilityV2_MarketNotCurrent`. The enabled state of the facility
    ///      and of the asset is not read. The Clearinghouse calculator is not called, and the
    ///      PRICE module is not read; the balance snapshot reads the active Clearinghouses of
    ///      the CHREG module, as every balance snapshot does.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - `newVault_` is the zero address (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - `vault_` is not registered.
    ///      - `newVault_` is registered, which includes `newVault_` equal to `vault_`
    ///        (`IYieldRepurchaseFacilityV2_AssetAlreadyRegistered`).
    ///      - The `asset()` call of `newVault_` reverts, or returns another token than the
    ///        reserve of the asset (`IYieldRepurchaseFacilityV2_ReserveMismatch`).
    ///      - `newVault_` advertises asynchronous deposits (`IERC7540Deposit`), or asynchronous
    ///        redemption (`IERC7540Redeem`) without ERC7575, through ERC165.
    ///      - `newVault_` advertises asynchronous redemption while `vault_` is the backing vault
    ///        (`IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem`), whether or not the
    ///        asset sells shares.
    ///      - `newVault_` advertises asynchronous redemption while the asset does not sell
    ///        shares (`IYieldRepurchaseFacilityV2_AsyncRedeemRequiresSellShares`).
    ///      - `newVault_` advertises ERC7575 and reports the zero address as its `share()`
    ///        (`IYieldRepurchaseFacilityV2_VaultProbeZeroResult`).
    ///      - The `decimals()` read of the share token of `newVault_` fails
    ///        (`IYieldRepurchaseFacilityV2_DecimalsUnreadable`), or its decimals do not match
    ///        the reserve decimals.
    ///      - `newVault_` or its share token is OHM, equals the reserve, or is the vault, the
    ///        share token, or the reserve of a registered asset other than the replaced one
    ///        (`IYieldRepurchaseFacilityV2_TokenPoolConflict`).
    ///      - A probe of `newVault_` with one whole share or one whole reserve unit
    ///        (`previewRedeem`, `previewWithdraw`, and `previewDeposit`; for a vault with
    ///        asynchronous redemption `convertToAssets`, `convertToShares`, and
    ///        `previewDeposit`) reverts, returns less than one word, or returns zero.
    ///      - The remaining gas does not cover the read of the conversion rate of `vault_`
    ///        (`IYieldRepurchaseFacilityV2_InsufficientVaultReadGas`).
    ///      - A read of the snapshots reverts: the share valuation of `newVault_`, a
    ///        `balanceOf` read of its share token, or a read of the active Clearinghouses of
    ///        the CHREG module.
    ///      - `newVault_` reports a zero conversion rate for the snapshot
    ///        (`IYieldRepurchaseFacilityV2_ZeroConversionRate`). The probes make the same read
    ///        before it, so a vault that reports zero both times is rejected by them.
    function replaceAsset(
        address vault_,
        address newVault_
    ) external override nonReentrant onlyConfigurator {
        // The context is assembled before the replacement and names the replaced vault as the
        // backing vault when that vault holds the designation; the calls below read only the
        // auctioneer, OHM, the treasury, and the CHREG module from it.
        Context memory context_ = _context();
        _markets.closeVaultMarket(context_, vault_);
        _registry.replace(context_.ohm, vault_, newVault_);
        YieldRepurchaseFacilityV2YieldLib.refreshSnapshots(_registry.configs[newVault_], context_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The admin role is expected to be held only by the OCG timelock, so the
    ///      function is de-facto timelocked.
    ///
    ///      The setter additionally requires the oracle to be an active policy of the
    ///      kernel: a rotation runs after the deployment is activated, unlike the
    ///      constructor wiring. The enabled state of the oracle is not required: until the
    ///      oracle is enabled the price gate stays closed and the purchased OHM stays
    ///      accumulated (see `execute`).
    ///
    ///      Reverts if:
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller does not hold the admin role.
    ///      - `backingOracle_` is the stored backing oracle
    ///        (`IYieldRepurchaseFacilityV2_BackingOracleUnchanged`); the candidate is not
    ///        called.
    ///      - `backingOracle_` is the zero address, or does not advertise `IBackingOracle`
    ///        and `IEnabler` through ERC165
    ///        (`IYieldRepurchaseFacilityV2_InvalidBackingOracle`).
    ///      - `backingOracle_` does not report the facility's kernel through a readable
    ///        `kernel()`, or is not an active policy of it (`PolicyDependency` errors).
    ///      - The oracle does not report the 18 decimals of the backing value.
    function setBackingOracle(address backingOracle_) external override givenActive onlyAdminRole {
        if (backingOracle_ == backingOracle)
            revert IYieldRepurchaseFacilityV2_BackingOracleUnchanged();
        _setBackingOracle(backingOracle_, true);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The admin role is expected to be held only by the OCG timelock, so the
    ///      function is de-facto timelocked. `enable` and `reEnable` require a configurator
    ///      to be set and do not validate the binding again.
    ///
    ///      Reverts if:
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The contract is enabled.
    ///      - The caller does not hold the admin role.
    ///      - `configurator_` is the stored configurator, the zero address included while
    ///        no configurator is set (`IYieldRepurchaseFacilityV2_ConfiguratorUnchanged`);
    ///        the candidate is not called.
    ///      - `configurator_` is the zero address
    ///        (`IYieldRepurchaseFacilityV2_InvalidConfigurator`).
    ///      - `configurator_` does not report the facility's kernel through a readable
    ///        `kernel()`, or is not an active policy of it (`PolicyDependency` errors).
    ///      - `configurator_` does not advertise `IYieldRepurchaseFacilityV2Config`, or
    ///        does not report this facility as its `facility()`
    ///        (`IYieldRepurchaseFacilityV2_InvalidConfigurator`).
    // forge-lint: disable-next-item(missing-zero-check)
    function setConfigurator(
        address configurator_
    ) external override givenActive givenDisabled onlyAdminRole {
        if (configurator_ == configurator)
            revert IYieldRepurchaseFacilityV2_ConfiguratorUnchanged();
        YieldRepurchaseFacilityV2DependenciesLib.validateConfigurator(kernel, configurator_);

        configurator = configurator_;
        emit ConfiguratorSet(configurator_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The admin role is expected to be held only by the OCG timelock, so the
    ///      function is de-facto timelocked. The setter does not depend on the enabled state.
    ///      `execute` compares its caller with the stored task and does not validate the task
    ///      again.
    ///
    ///      Reverts if:
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller does not hold the admin role.
    ///      - `task_` is the stored task, the zero address included while no task is set
    ///        (`IYieldRepurchaseFacilityV2_TaskUnchanged`); the candidate is not called.
    ///      - `task_` is the zero address (`IYieldRepurchaseFacilityV2_InvalidTask`).
    ///      - `task_` does not report the facility's kernel through a readable `kernel()`, or is
    ///        not an active policy of it (`PolicyDependency` errors).
    ///      - `task_` does not advertise `IPeriodicTask` through ERC165, or does not report this
    ///        facility as its `facility()` (`IYieldRepurchaseFacilityV2_InvalidTask`).
    // The zero address is rejected by `validateTask`, which the lint does not see through
    // forge-lint: disable-next-item(missing-zero-check)
    function setTask(address task_) external override givenActive onlyAdminRole {
        if (task_ == task) revert IYieldRepurchaseFacilityV2_TaskUnchanged();
        YieldRepurchaseFacilityV2DependenciesLib.validateTask(kernel, task_);

        task = task_;
        emit TaskSet(task_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev Callable only by the configurator. The change is validated and stored by the
    ///      linked `YieldRepurchaseFacilityV2AssetRegistryLib`.
    ///
    ///      The vault's tracked live bond market is closed best-effort before the change: a
    ///      revert of the auctioneer is absorbed with `MarketCloseFailed`, and the change goes
    ///      on. The tracked id is cleared whether or not the auctioneer closes the market, and
    ///      the reentrancy guard, held from the close to the change, reverts an `execute` made
    ///      from within the close, which would open and track a market of the former mode. So
    ///      `callback` rejects a purchase on the market of the former mode with
    ///      `IYieldRepurchaseFacilityV2_MarketNotCurrent`, and no market pays out in a token
    ///      other than the one it was created with. The enabled state of the facility and of
    ///      the asset is not read.
    ///
    ///      The per-vault accounting (the yield projection, the snapshots, and the carries) is
    ///      denominated in reserve units in both modes and is left untouched; the held share
    ///      and reserve balances are spent by the following daily cycles under the new mode.
    ///      The reserve mode requires a redeemable vault: with `sellShares_` unset the daily
    ///      cycles redeem the held shares for the bids, so on a vault whose redeem reverts the
    ///      redeem is skipped with `RedeemFailed`, the bid is clamped to the held reserve
    ///      balance, and a zero bid opens no market.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The vault is not registered.
    ///      - The stored mode already equals `sellShares_`.
    ///      - `sellShares_` is unset while the asset is flagged `asyncRedeem`: the reserve
    ///        mode redeems the held shares synchronously.
    function setSellShares(
        address vault_,
        bool sellShares_
    ) external override nonReentrant onlyConfigurator {
        _registry.validateSellShares(vault_, sellShares_);
        _markets.closeVaultMarket(_context(), vault_);

        _registry.setSellShares(vault_, sellShares_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev Callable only by the configurator. The refresh is performed by the linked
    ///      `YieldRepurchaseFacilityV2AssetRegistryLib`.
    ///
    ///      The flag is re-read from the vault's ERC165 advertisement of
    ///      `IERC7540Redeem`; a vault that does not implement ERC165 reads as
    ///      synchronous. The share token, the yield snapshots, and the tracked live bond
    ///      market are left untouched, so the rate snapshot stays the `previewRedeem` or the
    ///      `convertToAssets` of one whole share that the former flag selected, while the rate
    ///      compared with it is read through the other of the two. Raising the flag of a vault that
    ///      advertises ERC7575 compares its `share()` with the stored share token; a vault that
    ///      does not advertise ERC7575 is not compared, while `addAsset` rejects one with
    ///      asynchronous redemption. Raising the flag for an asset that does not sell shares
    ///      requires `setSellShares` first. The flag of the backing vault is not raised in either
    ///      mode: another vault has to be designated through `setBackingVault` first, or the vault
    ///      replaced through `replaceAsset`.
    ///
    ///      While the stored flag is unset for a vault that has switched to asynchronous
    ///      redemption, the valuation calls `previewRedeem` and `previewWithdraw`, which
    ///      such a vault reverts: the weekly reset and the daily cycle of the asset are
    ///      skipped with `WeeklyResetSkipped` and `DailyCycleSkipped`, and `enable`
    ///      (while the asset is enabled), `enableAsset`, and a `seedCycle` seed of the
    ///      asset revert. While such a vault is the backing vault, purchased OHM is waiting,
    ///      and the backing value is not zero, the processing of that OHM is skipped as well,
    ///      with `OhmPurchasesProcessingSkipped`.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The vault is not registered.
    ///      - The mode the vault advertises equals the stored flag.
    ///      - The vault advertises asynchronous redemption while it is the backing vault
    ///        (`IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem`).
    ///      - The vault advertises asynchronous redemption while the asset does not sell
    ///        shares.
    ///      - The vault advertises asynchronous redemption and ERC7575, and its `share()`
    ///        cannot be read (`IYieldRepurchaseFacilityV2_VaultProbeFailed`) or is not the
    ///        stored share token (`IYieldRepurchaseFacilityV2_ShareTokenMismatch`).
    function refreshAsyncRedeem(address vault_) external override nonReentrant onlyConfigurator {
        _registry.refreshAsyncRedeem(vault_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev Callable only by the configurator. The designation is validated and stored by
    ///      the linked `YieldRepurchaseFacilityV2AssetRegistryLib`. The vault that loses the
    ///      designation is not called, so it can be replaced while its calls revert; its
    ///      registration, its buyback pool, and its tracked live bond market are left
    ///      untouched. `replaceAsset` hands the designation to another vault of the same
    ///      reserve instead, which takes the place of the backing vault.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The vault is not registered.
    ///      - The asset is disabled.
    ///      - The asset is flagged `asyncRedeem`, or the vault advertises asynchronous
    ///        redemption (`IERC7540Redeem`) through ERC165
    ///        (`IYieldRepurchaseFacilityV2_BackingVaultRequiresSyncRedeem`).
    ///      - `previewRedeem` or `previewWithdraw` of the vault, probed with one whole share
    ///        or one whole reserve unit, reverts, returns less than one word, or returns
    ///        zero (`IYieldRepurchaseFacilityV2_VaultProbeFailed`,
    ///        `IYieldRepurchaseFacilityV2_VaultProbeZeroResult`).
    function setBackingVault(address vault_) external override nonReentrant onlyConfigurator {
        _registry.setBackingVault(vault_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The admin role is expected to be held only by the OCG timelock, so the
    ///      function is de-facto timelocked.
    ///
    ///      The tracked live markets are closed on the outgoing auctioneer before the
    ///      swap, best-effort: a revert of the auctioneer is absorbed and the affected
    ///      market is left to expire, unpurchasable (its callback is pinned to the
    ///      outgoing teller). The bond contracts are stored after the closes, under the
    ///      reentrancy guard: a call of `execute` made from within a close reverts, so no
    ///      market is created on the outgoing auctioneer in between.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller does not hold the admin role.
    ///      - `bondAuctioneer_` is the stored bond auctioneer
    ///        (`IYieldRepurchaseFacilityV2_BondAuctioneerUnchanged`); no market is closed
    ///        and the auctioneer is not called.
    ///      - `bondAuctioneer_` is the zero address, or it reports the zero address as
    ///        its teller (`IYieldRepurchaseFacilityV2_InvalidBondAuctioneer`).
    ///      - The facility is enabled and is not authorized as a market callback on the
    ///        supplied auctioneer.
    function setBondContracts(
        address bondAuctioneer_
    ) external override nonReentrant givenActive onlyAdminRole {
        if (bondAuctioneer_ == bondAuctioneer)
            revert IYieldRepurchaseFacilityV2_BondAuctioneerUnchanged();

        // The context carries the outgoing auctioneer, on which the markets were created; the
        // function holds the reentrancy guard and is gated to the admin role
        // forge-lint: disable-next-line(reentrancy-no-eth)
        _markets.closeAllVaultMarkets(_context(), _registry.vaults);
        _setBondContracts(bondAuctioneer_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The admin role is expected to be held only by the OCG timelock, so the
    ///      function is de-facto timelocked. The setter does not depend on the enabled state.
    ///
    ///      Reverts if:
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller does not hold the admin role.
    ///      - `calculator_` is the stored calculator, the zero address included while no
    ///        calculator is set
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseCalculatorUnchanged`); the candidate
    ///        is not called.
    ///      - `calculator_` is not the zero address and does not advertise
    ///        `IYieldRepurchaseFacilityV2ClearinghouseCalculator` through ERC165
    ///        (`IYieldRepurchaseFacilityV2_InvalidClearinghouseCalculator`).
    function setClearinghouseCalculator(
        address calculator_
    ) external override givenActive onlyAdminRole {
        if (calculator_ == clearinghouseCalculator)
            revert IYieldRepurchaseFacilityV2_ClearinghouseCalculatorUnchanged();
        _setClearinghouseCalculator(calculator_);
    }

    /// @notice Sets the Clearinghouse calculator after the validation of the linked
    ///         `YieldRepurchaseFacilityV2DependenciesLib`.
    /// @dev Reverts if:
    ///      - `calculator_` is not the zero address and does not advertise
    ///        `IYieldRepurchaseFacilityV2ClearinghouseCalculator` through ERC165
    ///        (`IYieldRepurchaseFacilityV2_InvalidClearinghouseCalculator`).
    function _setClearinghouseCalculator(address calculator_) private {
        YieldRepurchaseFacilityV2DependenciesLib.validateClearinghouseCalculator(calculator_);

        clearinghouseCalculator = calculator_;
        emit ClearinghouseCalculatorSet(calculator_);
    }

    /// @notice Sets the backing oracle after the validation of the linked
    ///         `YieldRepurchaseFacilityV2DependenciesLib`.
    /// @dev Reverts if:
    ///      - `backingOracle_` is the zero address, or does not advertise `IBackingOracle`
    ///        and `IEnabler` through ERC165
    ///        (`IYieldRepurchaseFacilityV2_InvalidBackingOracle`).
    ///      - The oracle does not report the facility's kernel through a readable
    ///        `kernel()`, or, when `requireActive_` is set, is not an active policy of it
    ///        (`PolicyDependency` errors).
    ///      - The oracle does not report the 18 decimals of the backing value.
    function _setBackingOracle(address backingOracle_, bool requireActive_) private {
        YieldRepurchaseFacilityV2DependenciesLib.validateBackingOracle(
            kernel,
            backingOracle_,
            requireActive_
        );

        backingOracle = backingOracle_;
        emit BackingOracleSet(backingOracle_);
    }

    /// @notice Sets the bond auctioneer and caches the teller it reports.
    /// @dev The teller is resolved through `getTeller()` of the supplied auctioneer, so
    ///      the pair is consistent by construction; the auctioneer's teller is immutable,
    ///      so the cached value cannot go stale. The constructor configures the contracts
    ///      before the callback authorization can exist, so the authorization check
    ///      applies only while the facility is enabled; `enable` and `reEnable` cover the
    ///      disabled-to-enabled transition (see `_validateActivation`).
    ///
    ///      Reverts if:
    ///      - `bondAuctioneer_` is the zero address, or it reports the zero address as
    ///        its teller (`IYieldRepurchaseFacilityV2_InvalidBondAuctioneer`).
    ///      - The facility is enabled and is not authorized as a market callback on the
    ///        supplied auctioneer.
    function _setBondContracts(address bondAuctioneer_) private {
        address bondTeller_ = YieldRepurchaseFacilityV2DependenciesLib.resolveBondContracts(
            bondAuctioneer_,
            isEnabled
        );

        bondAuctioneer = bondAuctioneer_;
        bondTeller = bondTeller_;

        emit BondContractsSet(bondAuctioneer_, bondTeller_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The setter does not depend on the enabled state: the limit also applies to the
    ///      sweep of `returnFundsToTreasury`, which runs only while the facility is
    ///      disabled.
    ///
    ///      Reverts if:
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller holds neither the yrf_admin role nor the admin role.
    ///      - `stepGasLimit_` is below `900_000` or above `5_000_000`.
    function setStepGasLimit(
        uint32 stepGasLimit_
    ) external override givenActive onlyYrfAdminOrAdminRole {
        _setStepGasLimit(stepGasLimit_);
    }

    /// @notice Sets the gas limit of an isolated step.
    /// @dev Reverts if `stepGasLimit_` is below `900_000` or above `5_000_000`.
    function _setStepGasLimit(uint32 stepGasLimit_) private {
        if (
            stepGasLimit_ < YieldRepurchaseFacilityV2Constants.MIN_STEP_GAS_LIMIT ||
            stepGasLimit_ > YieldRepurchaseFacilityV2Constants.MAX_STEP_GAS_LIMIT
        ) revert IYieldRepurchaseFacilityV2_StepGasLimitOutOfBounds();

        stepGasLimit = stepGasLimit_;
        emit StepGasLimitSet(stepGasLimit_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev Callable only by the configurator.
    ///
    ///      The offset is subtracted from the Clearinghouse's principal receivables when
    ///      the weekly reset projects the next yield, so it is expected that a correction
    ///      made at any point before the reset keeps the excess receivables out of
    ///      the projected yield.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The Clearinghouse is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The remaining gas does not cover the `principalReceivables()` read, which is made
    ///        with `CLEARINGHOUSE_READ_GAS_LIMIT` gas
    ///        (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///      - The offset exceeds the current `principalReceivables` of the Clearinghouse.
    function setClearinghouseOffset(
        address clearinghouse_,
        uint256 offset_
    ) external override nonReentrant onlyConfigurator {
        _clearinghouses.setOffset(clearinghouse_, offset_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The change is validated and stored by the linked
    ///      `YieldRepurchaseFacilityV2AssetRegistryLib`.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The vault is not registered.
    ///      - The share exceeds 100% (`1e18`).
    function setYieldBuybackShare(
        address vault_,
        uint256 newShare_
    ) external override nonReentrant onlyConfigurator {
        _registry.setYieldBuybackShare(vault_, newShare_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The change is stored by the linked `YieldRepurchaseFacilityV2AssetRegistryLib`. The
    ///      cap is read live by the weekly reset.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The vault is not registered.
    function setClearinghouseYieldCap(
        address vault_,
        uint128 newCap_
    ) external override nonReentrant onlyConfigurator {
        _registry.setClearinghouseYieldCap(vault_, newCap_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev Callable only by the configurator. The change is validated and stored by the linked
    ///      `YieldRepurchaseFacilityV2AssetRegistryLib`. The cap is read live by the weekly
    ///      reset. The cap has no upper bound but its type.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The vault is not registered.
    ///      - The cap is zero (`IYieldRepurchaseFacilityV2_ZeroWeeklyYieldCap`).
    function setWeeklyYieldCap(
        address vault_,
        uint128 newCap_
    ) external override nonReentrant onlyConfigurator {
        _registry.setWeeklyYieldCap(vault_, newCap_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The only enforced bound is below 100% (`1e18`). A discount large enough to
    ///      overflow the market scale computation degrades to skipped markets
    ///      (`DailyCycleSkipped` or `MarketCreationFailed`) and does not block the beat.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The initial discount is not less than 100% (`1e18`).
    function setInitialDiscount(
        uint256 initialDiscount_
    ) external override nonReentrant onlyConfigurator {
        _setInitialDiscount(initialDiscount_);
    }

    /// @notice Sets the initial discount.
    /// @dev Reverts if `initialDiscount_` is not less than 100% (`1e18`).
    function _setInitialDiscount(uint256 initialDiscount_) internal {
        YieldRepurchaseFacilityV2ValidationLib.requireValidInitialDiscount(initialDiscount_);

        initialDiscount = initialDiscount_;
        emit InitialDiscountSet(initialDiscount_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The only enforced bound is at or below 1,000% (`10e18`). The premium widens
    ///      the decay band of the markets created after the change; the markets already
    ///      live keep the band they were created with.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The max price premium is above 1,000% (`10e18`).
    function setMaxPricePremium(
        uint256 maxPricePremium_
    ) external override nonReentrant onlyConfigurator {
        _setMaxPricePremium(maxPricePremium_);
    }

    /// @notice Sets the max price premium.
    /// @dev Reverts if `maxPricePremium_` is above 1,000% (`10e18`).
    function _setMaxPricePremium(uint256 maxPricePremium_) internal {
        YieldRepurchaseFacilityV2ValidationLib.requireValidMaxPricePremium(maxPricePremium_);

        maxPricePremium = maxPricePremium_;
        emit MaxPricePremiumSet(maxPricePremium_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The offset is read live by the weekly reset projection, so an increase
    ///      applied only after a reset misses that projection: the following weekly
    ///      funding then overstates the yield by one week of interest on the missing
    ///      offset. When that matters, the emergency role can `disable` the facility
    ///      before the reset beat (the cycle freezes in place), the increase can be
    ///      applied while the facility is disabled, and the yrf_admin can `reEnable`; the
    ///      reset then runs with the offset applied.
    ///
    ///      The function only increases the offset, which reduces the projected yield;
    ///      the offset is lowered through `setClearinghouseOffset`.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The Clearinghouse is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The remaining gas does not cover the `principalReceivables()` read, which is made
    ///        with `CLEARINGHOUSE_READ_GAS_LIMIT` gas
    ///        (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///      - The resulting offset exceeds the current `principalReceivables`.
    function increaseClearinghouseOffset(
        address clearinghouse_,
        uint256 additionalOffset_
    ) external override nonReentrant onlyConfigurator {
        _clearinghouses.setOffset(
            clearinghouse_,
            _clearinghouses.records[clearinghouse_].offset + additionalOffset_
        );
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The function corrects a stored projection
    ///      that is known to overstate the yield, for example when a receivables offset
    ///      executed only after the weekly reset that made the projection. The stored
    ///      value is consumed by the following weekly reset, so the correction can be
    ///      applied at any point of the running week. The compare-and-set guard makes a
    ///      correction that outlives its target harmless: once a weekly reset has
    ///      replaced the stored value with a fresh projection, the stale correction
    ///      reverts instead of cutting the fresh value. The correction is validated and
    ///      stored by the linked `YieldRepurchaseFacilityV2YieldLib`.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The vault is not registered.
    ///      - The stored next yield does not equal `expectedNextYield_`.
    ///      - `newNextYield_` is not lower than the stored value.
    function decreaseNextYield(
        address vault_,
        uint256 expectedNextYield_,
        uint256 newNextYield_
    ) external override nonReentrant onlyConfigurator {
        YieldRepurchaseFacilityV2YieldLib.decreaseNextYield(
            _registry,
            vault_,
            expectedNextYield_,
            newNextYield_
        );
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev Callable only by the configurator. The inclusion is validated and stored by the
    ///      linked `YieldRepurchaseFacilityV2ClearinghouseLib`.
    ///
    ///      The conditions are checked at the inclusion and not again later. A Clearinghouse
    ///      whose receivables cannot be read at a later weekly reset adds nothing to the
    ///      interest the calculator reports, and the reset goes on. A Clearinghouse that names a
    ///      reserve after its inclusion stays counted for the reserve of the inclusion: the
    ///      calculator does not read `reserve()` of an included Clearinghouse. The registration
    ///      of the vault is not kept by the inclusion: after the vault is removed, the
    ///      Clearinghouse stays included and adds nothing until a vault is registered for the
    ///      reserve.
    ///
    ///      Each of the two reads of the Clearinghouse follows a gas requirement
    ///      (`READ_GAS_REQUIREMENT` of `YieldRepurchaseFacilityV2ClearinghouseReadLib`), so it is
    ///      made with its whole gas limit: an inclusion called with too little gas reverts, and
    ///      one that completes has read the Clearinghouse as a call with ample gas reads it.
    ///
    ///      Reverts if, the conditions of the Clearinghouse in this order:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - `reserve_` is the zero address (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The Clearinghouse is included to `reserve_`
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`).
    ///      - `reserve_` is not the reserve of a registered vault
    ///        (`IYieldRepurchaseFacilityV2_ReserveNotRegistered`).
    ///      - `clearinghouse_` is not present in the CHREG registry
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseNotInRegistry`).
    ///      - The remaining gas does not cover the `reserve()` read
    ///        (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///      - The `reserve()` read of the Clearinghouse, made with
    ///        `CLEARINGHOUSE_READ_GAS_LIMIT` gas, returns exactly one ABI word that is a
    ///        non-zero address (`IYieldRepurchaseFacilityV2_ClearinghouseNamesReserve`).
    ///      - The remaining gas does not cover the `principalReceivables()` read
    ///        (`IYieldRepurchaseFacilityV2_InsufficientClearinghouseReadGas`).
    ///      - The `principalReceivables()` read of the Clearinghouse, made after the `reserve()`
    ///        read, reverts, needs more than `CLEARINGHOUSE_READ_GAS_LIMIT` gas, or does not
    ///        return exactly one ABI word
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseReceivablesNotReadable`).
    function includeClearinghouse(
        address clearinghouse_,
        address reserve_
    ) external override nonReentrant onlyConfigurator {
        _clearinghouses.include(_registry, address(CHREG), clearinghouse_, reserve_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The immediate defensive lever against a misbehaving Clearinghouse is the
    ///      emergency `disable` of the facility, which freezes the cycle in place until
    ///      the exclusion is applied. Neither the Clearinghouse nor the CHREG module is called.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The Clearinghouse is the zero address
    ///        (`IYieldRepurchaseFacilityV2_ZeroAddress`).
    ///      - The Clearinghouse is excluded
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`).
    function excludeClearinghouse(
        address clearinghouse_
    ) external override nonReentrant onlyConfigurator {
        _clearinghouses.exclude(clearinghouse_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev Neither the Clearinghouse nor the CHREG module is called.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The status of the Clearinghouse is the default one
    ///        (`IYieldRepurchaseFacilityV2_ClearinghouseStatusUnchanged`).
    function resetClearinghouse(
        address clearinghouse_
    ) external override nonReentrant onlyConfigurator {
        _clearinghouses.reset(clearinghouse_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev The change is validated and performed by the linked
    ///      `YieldRepurchaseFacilityV2YieldLib`: the asset is enabled, and its next yield
    ///      and unfunded carry are reset to zero and its yield snapshots refreshed, so a
    ///      value left over from before the asset was disabled does not enter the funding
    ///      target of the weekly reset; the yield projection resumes at the following
    ///      weekly reset.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The vault is not registered.
    ///      - The vault is already enabled.
    ///      - The vault reports a zero conversion rate
    ///        (`IYieldRepurchaseFacilityV2_ZeroConversionRate`).
    ///      - A read of the snapshots reverts: the share valuation of the vault, a `balanceOf`
    ///        read of its share token, or a read of the active Clearinghouses of the CHREG
    ///        module.
    function enableAsset(address vault_) external override nonReentrant onlyConfigurator {
        YieldRepurchaseFacilityV2YieldLib.enableAsset(_registry, vault_, _context());
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Write
    /// @dev An immediate halt of the whole facility is available to the emergency role
    ///      through `disable`.
    ///
    ///      The change is validated and stored by the linked
    ///      `YieldRepurchaseFacilityV2AssetRegistryLib`. The vault's tracked live bond
    ///      market is then closed, best-effort: a revert of the auctioneer is absorbed and
    ///      the market is left to expire, its purchases reverting in `callback` for the
    ///      disabled asset.
    ///
    ///      Reverts if:
    ///      - The reentrancy guard is held (`ReentrancyGuardReentrantCall`).
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller is not the configurator.
    ///      - The vault is not registered.
    ///      - The vault is already disabled.
    ///      - The vault is the backing vault.
    function disableAsset(address vault_) external override nonReentrant onlyConfigurator {
        _registry.disable(vault_);
        _markets.closeVaultMarket(_context(), vault_);
        emit AssetDisabled(vault_);
    }

    // ============ HELPERS ============ //

    /// @notice Returns the reserve token of the backing vault, or the zero address when
    ///         no backing vault is designated.
    function _backingReserve() private view returns (address) {
        address backingVault_ = _registry.backingVault;
        if (backingVault_ == address(0)) return address(0);
        return _registry.configs[backingVault_].reserve;
    }

    /// @notice Returns the config of a registered vault, reverting with
    ///         `IYieldRepurchaseFacilityV2_AssetNotRegistered` for an unregistered one.
    // Called from the `seedCycle` loop, where an invalid seed must reject the whole seeding
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _requireRegistered(
        address vault_
    ) private view returns (ReserveAsset storage config_) {
        config_ = _registry.configs[vault_];
        if (config_.vault == address(0))
            revert IYieldRepurchaseFacilityV2_AssetNotRegistered(vault_);
    }

    /// @notice Reverts with `IYieldRepurchaseFacilityV2_ZeroAddress` when `value_` is the
    ///         zero address.
    function _requireNonzeroAddress(address value_) private pure {
        if (value_ == address(0)) revert IYieldRepurchaseFacilityV2_ZeroAddress();
    }

    /// @notice Reverts with `IYieldRepurchaseFacilityV2_ZeroAmount` when the amount is zero.
    // Called from the `seedCycle` loop, where an invalid seed must reject the whole seeding
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _requireNonzeroAmount(uint256 amount_) private pure {
        if (amount_ == 0) revert IYieldRepurchaseFacilityV2_ZeroAmount();
    }

    /// @notice Returns the facility's own `token_` balance.
    function _selfBalance(address token_) private view returns (uint256) {
        return IERC20(token_).balanceOf(address(this));
    }

    /// @notice Transfers `amount_` of `token_` to the treasury; a no-op for a zero
    ///         amount.
    function _transferToTrsry(address token_, uint256 amount_) private {
        if (amount_ != 0) IERC20(token_).safeTransfer(address(TRSRY), amount_);
    }

    /// @notice Transfers the facility's full `token_` balance to the treasury.
    function _sweepToTrsry(address token_) private {
        _transferToTrsry(token_, _selfBalance(token_));
    }

    /// @notice Reverts unless the asset is enabled.
    function _requireAssetEnabled(ReserveAsset storage config_) private view {
        YieldRepurchaseFacilityV2ValidationLib.requireAssetEnabled(config_.isAssetEnabled);
    }

    /// @notice Reads the backing value from the backing oracle, in 18 decimals, or returns
    ///         zero while the oracle is not an active policy of the Kernel or is disabled.
    /// @dev The oracle reports the USD reserve value per OHM. The price gate and the
    ///      processing of the purchased OHM take the value as an amount of the backing
    ///      reserve per OHM: neither converts it at the price of the backing reserve.
    ///
    ///      The read is performed by the linked `YieldRepurchaseFacilityV2DependenciesLib`
    ///      (`readBacking`): an oracle that is not ready reads as zero, and an oracle whose
    ///      `kernel()` is unreadable or reports another kernel, or whose `isEnabled()` is
    ///      unreadable, reverts with the `PolicyDependency` errors. Both callers run in an
    ///      isolated step, so a revert skips that step and not the beat.
    function _backing() private view returns (uint256) {
        return YieldRepurchaseFacilityV2DependenciesLib.readBacking(kernel, backingOracle);
    }

    /// @notice Returns the OHM price a daily beat prices with, in 18 decimals: the
    ///         observation the PRICE module stored for OHM in the current block, or the
    ///         current OHM price of the module.
    /// @dev The read is performed by the linked `YieldRepurchaseFacilityV2DependenciesLib`
    ///      (`readOhmPrice`): the last observation is used when it carries the timestamp of
    ///      the block and a non-zero price, a revert of its read is not propagated, and a
    ///      revert of the read of the current price is. The caller, `evaluatePriceGate`, then
    ///      reverts, and a beat opens no market.
    function _ohmPrice() private view returns (uint256) {
        return YieldRepurchaseFacilityV2DependenciesLib.readOhmPrice(address(PRICE), address(_OHM));
    }

    /// @notice Returns `ohmPrice_` denominated in `reserve_`, in 18 decimals, at the current
    ///         price of `reserve_` in the PRICE module.
    /// @dev The read and the division are performed by the linked
    ///      `YieldRepurchaseFacilityV2DependenciesLib` (`readPriceIn`): the result is rounded
    ///      down, and the call reverts when the price of the reserve cannot be determined.
    function _priceIn(uint256 ohmPrice_, address reserve_) private view returns (uint256) {
        return
            YieldRepurchaseFacilityV2DependenciesLib.readPriceIn(
                address(PRICE),
                ohmPrice_,
                reserve_
            );
    }

    /// @notice Reverts unless the facility is an active policy of its kernel and the caller is
    ///         the configurator.
    /// @dev The checks run in that order. The reentrancy guard is not read here: the
    ///      `nonReentrant` modifier of the calling setter precedes `onlyConfigurator`, so a call
    ///      made while the guard is held has reverted with `ReentrancyGuardReentrantCall`
    ///      already, whoever the caller is.
    function _requireConfigurator() private view {
        _requireActive();
        if (msg.sender != configurator)
            revert IYieldRepurchaseFacilityV2_OnlyConfigurator(msg.sender);
    }

    /// @notice Reverts with `IYieldRepurchaseFacilityV2_PolicyNotActive` unless the facility is
    ///         an active policy of its kernel.
    /// @dev `disable`, the views, and the Kernel hooks of `Policy` do not read the activity.
    function _requireActive() private view {
        if (!kernel.isPolicyActive(this))
            revert IYieldRepurchaseFacilityV2_PolicyNotActive(address(this));
    }

    /// @notice Performs an isolated self-call that runs one step with at most
    ///         `stepGasLimit` gas and no value, and captures the returndata truncated to
    ///         `MAX_RETURNDATA_LENGTH` bytes.
    /// @dev The step runs on the gas that is left, up to its limit, and its outcome decides:
    ///      - A step that succeeds is accepted, whatever gas it was handed.
    ///      - A step that fails after it was handed its full limit has failed on its own account,
    ///        by reverting or by consuming the limit. The failure is returned, and the caller
    ///        skips the step with an event.
    ///      - A step that fails with less may have failed for the gas of the caller of the
    ///        facility, so the whole call reverts.
    ///
    ///      A call forwards at most 63/64 of the gas available to the calling frame
    ///      (EIP-150), so the step is handed its full limit only when the frame holds
    ///      `stepGasLimit + stepGasLimit / 63` gas at the call. The gas is read before the
    ///      call and compared with that amount plus `STEP_GAS_MARGIN`, which covers the gas
    ///      spent between the two and the skip event of a step that consumed its whole
    ///      limit.
    ///
    ///      A step that absorbs the failure of a call inside it succeeds, so the failure is judged
    ///      where it is absorbed: the step is marked as short for the time of the call when the gas
    ///      does not cover its limit, and the places that absorb a failure revert in a short step
    ///      (`YieldRepurchaseFacilityV2StepGasLib`). The former mark is restored after the call.
    ///      The mark therefore does not outlive the step, and a step that runs inside another one
    ///      leaves the mark of the outer one as it was: `returnFundsToTreasury` takes no
    ///      reentrancy guard, so a token it transfers can lead to a call of it from within a step.
    ///
    ///      Reverts with `IYieldRepurchaseFacilityV2_InsufficientStepGas` if the step fails and
    ///      the gas remaining before it was below
    ///      `stepGasLimit + stepGasLimit / 63 + STEP_GAS_MARGIN`.
    /// @param callData_ The calldata of the self-call.
    /// @return success Whether the step succeeded; false only for a step that was handed its full
    ///         limit.
    /// @return data The captured returndata, truncated to `MAX_RETURNDATA_LENGTH` bytes;
    ///         empty when the step ran out of gas.
    // Called from the per-vault loops, where a shortage of gas of the caller must revert the
    // whole call instead of skipping a step.
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _callStep(bytes memory callData_) private returns (bool success, bytes memory data) {
        uint256 gasLimit = stepGasLimit;

        // required = gasLimit + gasLimit / 63 (floor) + margin, all in gas units
        uint256 required = gasLimit +
            gasLimit /
            YieldRepurchaseFacilityV2Constants.STEP_GAS_RETENTION_DIVISOR +
            YieldRepurchaseFacilityV2Constants.STEP_GAS_MARGIN;
        uint256 available = gasleft();
        bool shortStep = available < required;

        bool outerShortStep = YieldRepurchaseFacilityV2StepGasLib.isShortStep();
        YieldRepurchaseFacilityV2StepGasLib.setShortStep(shortStep);
        // The call forwards 63/64 of the remaining gas when that is less than the limit
        (success, data) = SafeCall.safeCall(
            address(this),
            gasLimit,
            0,
            YieldRepurchaseFacilityV2Constants.MAX_RETURNDATA_LENGTH,
            callData_
        );
        YieldRepurchaseFacilityV2StepGasLib.setShortStep(outerShortStep);

        if (shortStep && !success)
            revert IYieldRepurchaseFacilityV2_InsufficientStepGas(required, available);
    }

    /// @notice Reverts unless the caller is `caller_`.
    function _requireCaller(address caller_) private view {
        if (msg.sender != caller_) revert IYieldRepurchaseFacilityV2_InvalidCaller();
    }

    /// @notice Reverts unless the grace window is strictly shorter than `MAX_GRACE_PERIOD`.
    function _requireValidGracePeriod(uint32 period_) private pure {
        if (period_ >= MAX_GRACE_PERIOD) revert IYieldRepurchaseFacilityV2_GracePeriodTooLong();
    }

    /// @notice Transfers the facility's balances of the share token and the reserve to
    ///         the treasury.
    function _returnBalancesToTrsry(address shareToken_, address reserve_) private {
        _sweepToTrsry(shareToken_);
        _sweepToTrsry(reserve_);
    }

    /// @notice Withdraws vault shares from the treasury under a just-in-time approval.
    // Reached from the `seedCycle` loop over the admin-supplied seeds; the other loops reach it
    // only through the isolating self-calls.
    // forge-lint: disable-next-item(calls-loop)
    function _withdrawShares(address shareToken_, uint256 shares_) private {
        TRSRY.increaseWithdrawApproval(address(this), SolmateERC20(shareToken_), shares_);
        TRSRY.withdrawReserves(address(this), SolmateERC20(shareToken_), shares_);
    }

    // ============ VIEW FUNCTIONS ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    /// @dev The function also implements `IYieldRepurchaseRecipient.getVaults`.
    function getVaults()
        external
        view
        override(IYieldRepurchaseFacilityV2View, IYieldRepurchaseRecipient)
        returns (address[] memory)
    {
        return _registry.vaults;
    }

    /// @inheritdoc IYieldRepurchaseRecipient
    /// @dev `enabled` reports the per-asset `isAssetEnabled` flag only; the enabled state
    ///      of the facility is available through `isEnabled`.
    ///
    ///      Reverts if:
    ///      - The vault is not registered
    ///        (`YieldRepurchaseRecipient_VaultNotRegistered`).
    function getVaultConfig(
        address vault_
    ) external view override returns (VaultConfig memory config) {
        ReserveAsset storage assetConfig = _registry.configs[vault_];
        if (assetConfig.vault == address(0))
            revert YieldRepurchaseRecipient_VaultNotRegistered(vault_);

        config = VaultConfig({
            vault: vault_,
            shareToken: assetConfig.shareToken,
            asset: assetConfig.reserve,
            enabled: assetConfig.isAssetEnabled
        });
    }

    /// @inheritdoc IYieldRepurchaseRecipient
    /// @dev The underlying asset of the interface is the reserve token of a registered
    ///      asset. The lookup is kept by `addAsset`, `replaceAsset`, and `removeAsset`, and
    ///      does not depend on the enabled state of the asset or of the facility.
    function getAssetVault(address asset_) external view override returns (address vault) {
        return _registry.reserveVaults[asset_];
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    function getAssetConfig(
        address vault_
    ) external view override returns (ReserveAsset memory config) {
        config = _requireRegistered(vault_);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    /// @dev The lookup is scoped to the markets created on the current `bondAuctioneer`.
    function marketVault(uint256 marketId_) external view override returns (address vault) {
        return _markets.marketVaults[bondAuctioneer][marketId_];
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    function trackedMarket(
        address vault_
    ) external view override returns (bool tracked, uint256 marketId) {
        uint256 marketIdPlusOne = _markets.liveMarketIds[vault_];
        tracked = marketIdPlusOne != 0;
        if (tracked) marketId = marketIdPlusOne - 1;
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    function backingVault() external view override returns (address) {
        return _registry.backingVault;
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    /// @dev `execute` runs the function as an isolated step, after the processing of the
    ///      purchased OHM and before the daily cycles, and the lens forwards it: the gate has
    ///      this one definition.
    ///
    ///      The backing value (USD per OHM) is taken as an amount of the backing reserve per
    ///      OHM, the unit of the gate price, and is not converted at the price of the backing
    ///      reserve (see `_backing`). Without a backing value there is no floor to compare
    ///      against, so a zero backing closes the gate. A zero gate price is below every
    ///      non-zero backing value, so it closes the gate as well.
    ///
    ///      `OlympusHeart.beat` stores the observation of OHM before it runs the periodic
    ///      tasks. Without an observation of the block the function reads the feeds of OHM as
    ///      well (see `_ohmPrice`) and needs more gas.
    ///
    ///      The PRICE module takes a feed that fails for a missing one, and its strategy can
    ///      resolve the price from the others. A feed that runs out of the gas of the call is such
    ///      a feed. It leaves the evaluation the gas that the calling frames kept back, about one
    ///      64th for each of them (EIP-150), and the evaluation returns only when that covers what
    ///      follows the feed: the feeds after it, the strategy, and the reads of the backing
    ///      oracle.
    ///
    ///      An evaluation short of gas therefore reverts as long as each feed it reads uses less
    ///      gas than the amount whose kept back part covers what follows the feed. The last feed
    ///      of the backing reserve is the tightest case, since the least work follows it. With a
    ///      more expensive feed the caller can choose an amount of gas with which the evaluation
    ///      succeeds without that feed: the gate price is another one, and so is `open` when the
    ///      backing value lies between the two prices. The contract does not check the condition.
    ///      It depends on the feeds of the backing reserve, which governance configures in the
    ///      PRICE module, and on the reserve of the designated backing vault.
    ///
    ///      Reverts if:
    ///      - The observation of the block is not used and the read of the current OHM
    ///        price reverts.
    ///      - The read of the current price of the backing reserve reverts, including when
    ///        no backing vault is designated (the PRICE module rejects the zero address), or
    ///        the division by that price fails.
    ///      - The backing oracle does not report the facility's kernel through a readable
    ///        `kernel()`, or its `isEnabled()` is not readable (`PolicyDependency` errors).
    ///      - The `backing()` read of an active and enabled backing oracle reverts.
    ///      - The answer to a read of a price or of the backing value does not decode (a revert
    ///        without data).
    function evaluatePriceGate()
        external
        view
        override
        returns (bool open, uint256 ohmPrice, uint256 gatePrice, uint256 backing)
    {
        ohmPrice = _ohmPrice();
        gatePrice = _priceIn(ohmPrice, _backingReserve());
        backing = _backing();
        open = backing != 0 && gatePrice >= backing;
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    function clearinghouseStatus(
        address clearinghouse_
    ) external view override returns (ClearinghouseStatus status, address reserve) {
        YieldRepurchaseFacilityV2ClearinghouseLib.ClearinghouseRecord
            storage record = _clearinghouses.records[clearinghouse_];
        return (record.status, record.reserve);
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    function clearinghouseOffset(address clearinghouse_) external view override returns (uint256) {
        return _clearinghouses.records[clearinghouse_].offset;
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    function ohmPurchased() external view override returns (uint256) {
        return _ohmPurchased;
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    function epoch() external view override returns (uint48) {
        return _epoch;
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    function isCycleSeedable() external view override returns (bool) {
        return _cycleSeedable;
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2View
    function context() external view override returns (Context memory) {
        return _context();
    }

    /// @notice Assembles the dependencies of the facility for the linked libraries.
    /// @dev The structure is built once per entry point and passed to the libraries,
    ///      which cannot read the immutable bindings of the facility through a
    ///      `DELEGATECALL`.
    function _context() private view returns (Context memory context_) {
        address backingVault_ = _registry.backingVault;
        context_ = Context({
            trsry: address(TRSRY),
            price: address(PRICE),
            chreg: address(CHREG),
            ohm: address(_OHM),
            ohmDecimals: _OHM_DECIMALS,
            oracleDecimals: _oracleDecimals,
            backingOracle: backingOracle,
            backingVault: backingVault_,
            backingReserve: backingVault_ == address(0)
                ? address(0)
                : _registry.configs[backingVault_].reserve,
            clearinghouseCalculator: clearinghouseCalculator,
            bondAuctioneer: bondAuctioneer,
            bondTeller: bondTeller,
            initialDiscount: initialDiscount,
            maxPricePremium: maxPricePremium
        });
    }

    // ============ RESCUE ============ //

    /// @inheritdoc IBasicRescueable
    /// @dev Sweeps the rescuable balance of `token_` held by the facility to the TRSRY.
    ///
    ///      Only the OHM excess and unregistered tokens are rescuable:
    ///      - OHM is capped at the balance above the purchased-OHM accumulator.
    ///      - The vault, the share token, and the reserve token of a registered asset
    ///        are rejected: the share and reserve balances are the asset's buyback pool.
    ///      - Any other token is swept in full. The share token of a vault that `replaceAsset`
    ///        replaced is such a token, unless the vault that took its place has the same
    ///        share token, and until the replaced vault is registered again, by a later
    ///        replacement or by `addAsset` after `removeAsset` of the vault that took its
    ///        place: the replacement leaves the shares of the replaced vault on the facility,
    ///        and this function is the path that moves them to the treasury.
    ///
    ///      Reverts if:
    ///      - The facility is not an active policy of its kernel
    ///        (`IYieldRepurchaseFacilityV2_PolicyNotActive`).
    ///      - The caller holds neither the yrf_admin role nor the admin role.
    ///      - `token_` is the vault, the share token, or the reserve token of a
    ///        registered asset.
    function rescue(address token_) external override givenActive onlyYrfAdminOrAdminRole {
        _transferToTrsry(token_, _registry.rescuableAmount(token_, address(_OHM), _ohmPurchased));
    }

    // ============ ERC165 ============ //

    /// @inheritdoc EnablerV2
    /// @dev The override resolves the diamond between the enabler mix-ins and adds the
    ///      identifiers of the interfaces implemented by the facility itself. The
    ///      `IReEnabler` and `IGracePeriod` identifiers are advertised by the base chain.
    function supportsInterface(
        bytes4 interfaceId_
    ) public view virtual override(EnablerV2, ReEnabler, ReEnablerGracePeriod) returns (bool) {
        return
            interfaceId_ == type(IERC165).interfaceId ||
            interfaceId_ == type(IYieldRepurchaseFacilityV2Write).interfaceId ||
            interfaceId_ == type(IYieldRepurchaseFacilityV2View).interfaceId ||
            interfaceId_ == type(IYieldRepurchaseRecipient).interfaceId ||
            interfaceId_ == type(IBondCallback).interfaceId ||
            interfaceId_ == type(IBasicRescueable).interfaceId ||
            interfaceId_ == type(IVersioned).interfaceId ||
            super.supportsInterface(interfaceId_);
    }
}
