// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IERC165} from "@openzeppelin-5.7.0/interfaces/IERC165.sol";
import {IEnablerV2} from "src/bases/interfaces/IEnablerV2.sol";
import {IPeriodicTaskManager} from "src/bases/interfaces/IPeriodicTaskManager.sol";
import {IBondAuctioneer} from "src/interfaces/IBondAuctioneer.sol";
import {IERC20} from "src/interfaces/IERC20.sol";
import {IERC4626} from "src/interfaces/IERC4626.sol";
import {IPRICEv2} from "src/modules/PRICE/IPRICE.v2.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";
import {IBackingOracleConfigTimelock} from "src/policies/interfaces/backing-oracle/IBackingOracleConfigTimelock.sol";
import {IYieldRepoV1_2} from "src/policies/interfaces/IYieldRepoV1_2.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";
import {IYieldRepurchaseFacilityV2Config} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Config.sol";
import {IYieldRepurchaseFacilityV2ConfigTimelock} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2ConfigTimelock.sol";
import {IYieldRepurchaseFacilityV2Task} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Task.sol";
import {IYieldRepurchaseFacilityV2View} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2View.sol";
import {IYieldRepurchaseFacilityV2Write} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2Write.sol";
import {IConfigOperator} from "src/policies/interfaces/utils/IConfigOperator.sol";
import {IYieldRepurchaseFacilityV2Activator} from "src/proposals/helpers/interfaces/IYieldRepurchaseFacilityV2Activator.sol";

// Libraries
import {YieldRepurchaseFacilityV2ClearinghouseReadLib} from "src/policies/yield-repurchase-facility/libraries/YieldRepurchaseFacilityV2ClearinghouseReadLib.sol";
import {ADMIN_ROLE} from "src/policies/utils/RoleDefinitions.sol";

// Contracts
import {Kernel, Policy, toKeycode} from "src/Kernel.sol";
import {CHREGv1} from "src/modules/CHREG/CHREG.v1.sol";
import {ROLESv1} from "src/modules/ROLES/ROLES.v1.sol";

/// @title YieldRepurchaseFacilityV2Activator
/// @notice The one-use launcher of the YieldRepurchaseFacilityV2 stack. A single call of
///         `activate` from the governance timelock enables and binds the BackingOracle, its
///         config timelock, the configuration policy, its config timelock and the facility,
///         binds the Heart task of the facility, shuts the YieldRepurchaseFacility v1.2 down and
///         continues its weekly cycle in the facility, registers the sUSDS and sUSDe vaults with
///         their weekly yield caps, sets their Clearinghouse yield caps, sets the statuses and the
///         offsets of the Clearinghouses, and hands the periodic task slot of the
///         YieldRepurchaseFacility v1.2 in the Heart to the task of the facility.
/// @dev The contracts and the launch values are fixed at construction and exposed through
///      `deployment` and `launchParameters`; the only value supplied at execution is the next
///      yield of the sUSDe vault, bounded by `MAX_SUSDE_NEXT_YIELD` and by the weekly yield cap
///      of that vault.
///
///      The launcher calls functions gated to the `admin` role and `shutdown` of the
///      YieldRepurchaseFacility v1.2, gated to the `loop_daddy` role. It grants and revokes no
///      role: the caller grants both before `activate` and revokes them after it.
///
///      The state of the YieldRepurchaseFacility v1.2 (its epoch counter, its stored next yield,
///      its yield snapshots and its USDS and sUSDS balances) and the snapshots of the sUSDe
///      vault are read when `activate` runs. Everything else the launch relies on is a
///      precondition, checked by `checkPreconditions` and again by `activate`. The approval of
///      USDe and sUSDe in the PRICE module is one of them: the launcher calls no function that
///      changes the PRICE module.
///
///      `shutdown` of the YieldRepurchaseFacility v1.2 burns the OHM it holds without a treasury
///      withdrawal, so the backing of that OHM stays in the treasury and does not enter the
///      buyback pool of the facility.
contract YieldRepurchaseFacilityV2Activator is IYieldRepurchaseFacilityV2Activator {
    // ============ CONSTANTS ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2Activator
    uint256 public constant override MAX_SUSDE_NEXT_YIELD = 100_000e18;

    /// @notice The role `shutdown` of the YieldRepurchaseFacility v1.2 is gated to.
    bytes32 internal constant _LOOP_DADDY_ROLE = "loop_daddy";

    /// @notice The base of the decimal scale of a token amount.
    uint256 internal constant _DECIMAL_BASE = 10;

    /// @notice The number of tokens `shutdown` of the YieldRepurchaseFacility v1.2 is asked to
    ///         transfer to the treasury: USDS and sUSDS.
    uint256 internal constant _V1_TOKEN_COUNT = 2;

    // ============ IMMUTABLES ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2Activator
    // The name is the getter the interface declares
    // forge-lint: disable-next-line(screaming-snake-case-immutable)
    address public immutable override timelock;

    address internal immutable _KERNEL;
    address internal immutable _BACKING_ORACLE;
    address internal immutable _BACKING_ORACLE_CONFIG_TIMELOCK;
    address internal immutable _CONFIG;
    address internal immutable _CONFIG_TIMELOCK;
    address internal immutable _FACILITY;
    address internal immutable _TASK;
    address internal immutable _CLEARINGHOUSE_CALCULATOR;
    address internal immutable _YIELD_REPO_V1;
    address internal immutable _HEART;
    address internal immutable _BOND_AUCTIONEER;
    address internal immutable _OHM;
    address internal immutable _USDS;
    address internal immutable _SUSDS;
    address internal immutable _USDE;
    address internal immutable _SUSDE;

    /// @notice The backing value the BackingOracle is enabled with (USD per OHM, 18 decimals).
    uint256 internal immutable _BACKING;

    /// @notice The initial discount of the bond markets (`1e18` = 100%).
    uint256 internal immutable _INITIAL_DISCOUNT;

    /// @notice The maximum price premium of the bond markets (`1e18` = 100%).
    uint256 internal immutable _MAX_PRICE_PREMIUM;

    /// @notice The yield buyback share of the sUSDS vault (`1e18` = 100%).
    uint256 internal immutable _SUSDS_YIELD_BUYBACK_SHARE;

    /// @notice Whether the bond markets of the sUSDS vault pay out the vault shares.
    bool internal immutable _SUSDS_SELL_SHARES;

    /// @notice The Clearinghouse yield cap of the sUSDS vault, in USDS (18 decimals) per weekly
    ///         reset.
    uint128 internal immutable _SUSDS_CLEARINGHOUSE_YIELD_CAP;

    /// @notice The weekly yield cap of the sUSDS vault, in USDS (18 decimals) per weekly reset.
    uint128 internal immutable _SUSDS_WEEKLY_YIELD_CAP;

    /// @notice The yield buyback share of the sUSDe vault (`1e18` = 100%).
    uint256 internal immutable _SUSDE_YIELD_BUYBACK_SHARE;

    /// @notice Whether the bond markets of the sUSDe vault pay out the vault shares.
    bool internal immutable _SUSDE_SELL_SHARES;

    /// @notice The Clearinghouse yield cap of the sUSDe vault, in USDe (18 decimals) per weekly
    ///         reset.
    uint128 internal immutable _SUSDE_CLEARINGHOUSE_YIELD_CAP;

    /// @notice The weekly yield cap of the sUSDe vault, in USDe (18 decimals) per weekly reset.
    uint128 internal immutable _SUSDE_WEEKLY_YIELD_CAP;

    // ============ STATE ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2Activator
    bool public override isActivated;

    /// @notice The launch values of the Clearinghouses, written by the constructor only.
    ClearinghouseParameters[] internal _clearinghouses;

    // ============ CONSTRUCTOR ============ //

    /// @notice Binds the launcher to the deployed contracts and to the launch values.
    /// @dev The stack does not have to be active in the Kernel yet: the constructor reads only
    ///      the bindings that the constructors of the bound contracts fix. The Clearinghouse
    ///      list is checked against the two reserves of the launch. The other launch values are
    ///      stored as supplied; their bounds are enforced by the contracts that receive them
    ///      when `activate` runs.
    ///
    ///      Reverts if:
    ///      - `timelock_`, a member of `deployment_` or a listed Clearinghouse is the zero
    ///        address (`YieldRepurchaseFacilityV2Activator_ZeroAddress`).
    ///      - A member of `deployment_` holds no code
    ///        (`YieldRepurchaseFacilityV2Activator_NotAContract`).
    ///      - A binding listed at `_requireBindings` does not hold
    ///        (`YieldRepurchaseFacilityV2Activator_BindingMismatch`).
    ///      - A Clearinghouse is listed twice
    ///        (`YieldRepurchaseFacilityV2Activator_DuplicateClearinghouse`).
    ///      - A Clearinghouse with the `Included` status is listed with a reserve other than
    ///        USDS and USDe
    ///        (`YieldRepurchaseFacilityV2Activator_ClearinghouseReserveNotRegistered`).
    ///      - A Clearinghouse with another status is listed with a reserve
    ///        (`YieldRepurchaseFacilityV2Activator_ClearinghouseReserveUnexpected`).
    /// @param timelock_ The governance timelock, the caller `activate` accepts.
    /// @param deployment_ The contracts the launch acts on.
    /// @param parameters_ The values the launch configures.
    // The timelock is rejected when zero by _requireNonZero, which the lint does not see
    // through. The first invalid entry of the Clearinghouse list rejects the deployment.
    // forge-lint: disable-next-item(missing-zero-check,require-revert-in-loop)
    constructor(
        address timelock_,
        Deployment memory deployment_,
        LaunchParameters memory parameters_
    ) {
        _requireNonZero(timelock_, "timelock");
        _requireContract(deployment_.kernel, "kernel");
        _requireContract(deployment_.backingOracle, "backingOracle");
        _requireContract(deployment_.backingOracleConfigTimelock, "backingOracleConfigTimelock");
        _requireContract(deployment_.config, "config");
        _requireContract(deployment_.configTimelock, "configTimelock");
        _requireContract(deployment_.facility, "facility");
        _requireContract(deployment_.task, "task");
        _requireContract(deployment_.clearinghouseCalculator, "clearinghouseCalculator");
        _requireContract(deployment_.yieldRepoV1, "yieldRepoV1");
        _requireContract(deployment_.heart, "heart");
        _requireContract(deployment_.bondAuctioneer, "bondAuctioneer");
        _requireContract(deployment_.ohm, "ohm");
        _requireContract(deployment_.usds, "usds");
        _requireContract(deployment_.sUsds, "sUsds");
        _requireContract(deployment_.usde, "usde");
        _requireContract(deployment_.sUsde, "sUsde");

        timelock = timelock_;
        _KERNEL = deployment_.kernel;
        _BACKING_ORACLE = deployment_.backingOracle;
        _BACKING_ORACLE_CONFIG_TIMELOCK = deployment_.backingOracleConfigTimelock;
        _CONFIG = deployment_.config;
        _CONFIG_TIMELOCK = deployment_.configTimelock;
        _FACILITY = deployment_.facility;
        _TASK = deployment_.task;
        _CLEARINGHOUSE_CALCULATOR = deployment_.clearinghouseCalculator;
        _YIELD_REPO_V1 = deployment_.yieldRepoV1;
        _HEART = deployment_.heart;
        _BOND_AUCTIONEER = deployment_.bondAuctioneer;
        _OHM = deployment_.ohm;
        _USDS = deployment_.usds;
        _SUSDS = deployment_.sUsds;
        _USDE = deployment_.usde;
        _SUSDE = deployment_.sUsde;

        _BACKING = parameters_.backing;
        _INITIAL_DISCOUNT = parameters_.initialDiscount;
        _MAX_PRICE_PREMIUM = parameters_.maxPricePremium;
        _SUSDS_YIELD_BUYBACK_SHARE = parameters_.sUsds.yieldBuybackShare;
        _SUSDS_SELL_SHARES = parameters_.sUsds.sellShares;
        _SUSDS_CLEARINGHOUSE_YIELD_CAP = parameters_.sUsds.clearinghouseYieldCap;
        _SUSDS_WEEKLY_YIELD_CAP = parameters_.sUsds.weeklyYieldCap;
        _SUSDE_YIELD_BUYBACK_SHARE = parameters_.sUsde.yieldBuybackShare;
        _SUSDE_SELL_SHARES = parameters_.sUsde.sellShares;
        _SUSDE_CLEARINGHOUSE_YIELD_CAP = parameters_.sUsde.clearinghouseYieldCap;
        _SUSDE_WEEKLY_YIELD_CAP = parameters_.sUsde.weeklyYieldCap;

        // The bindings come first: the Clearinghouse list is checked against the two reserves
        _requireBindings();

        uint256 length = parameters_.clearinghouses.length;
        for (uint256 i = 0; i < length; ++i) {
            ClearinghouseParameters memory entry = parameters_.clearinghouses[i];
            _requireNonZero(entry.clearinghouse, "clearinghouse");
            if (_isListed(entry.clearinghouse))
                revert YieldRepurchaseFacilityV2Activator_DuplicateClearinghouse(
                    entry.clearinghouse
                );
            if (entry.status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included) {
                // The launch registers one vault for each of the two reserves and no other
                if (!_isLaunchReserve(entry.reserve))
                    revert YieldRepurchaseFacilityV2Activator_ClearinghouseReserveNotRegistered(
                        entry.clearinghouse,
                        entry.reserve
                    );
            } else if (entry.reserve != address(0)) {
                revert YieldRepurchaseFacilityV2Activator_ClearinghouseReserveUnexpected(
                    entry.clearinghouse,
                    entry.reserve
                );
            }
            _clearinghouses.push(entry);
        }
    }

    // ============ VIEWS ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2Activator
    function deployment() external view override returns (Deployment memory deployment_) {
        deployment_.kernel = _KERNEL;
        deployment_.backingOracle = _BACKING_ORACLE;
        deployment_.backingOracleConfigTimelock = _BACKING_ORACLE_CONFIG_TIMELOCK;
        deployment_.config = _CONFIG;
        deployment_.configTimelock = _CONFIG_TIMELOCK;
        deployment_.facility = _FACILITY;
        deployment_.task = _TASK;
        deployment_.clearinghouseCalculator = _CLEARINGHOUSE_CALCULATOR;
        deployment_.yieldRepoV1 = _YIELD_REPO_V1;
        deployment_.heart = _HEART;
        deployment_.bondAuctioneer = _BOND_AUCTIONEER;
        deployment_.ohm = _OHM;
        deployment_.usds = _USDS;
        deployment_.sUsds = _SUSDS;
        deployment_.usde = _USDE;
        deployment_.sUsde = _SUSDE;
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Activator
    function launchParameters()
        external
        view
        override
        returns (LaunchParameters memory parameters)
    {
        parameters.backing = _BACKING;
        parameters.initialDiscount = _INITIAL_DISCOUNT;
        parameters.maxPricePremium = _MAX_PRICE_PREMIUM;
        parameters.sUsds = AssetParameters({
            yieldBuybackShare: _SUSDS_YIELD_BUYBACK_SHARE,
            sellShares: _SUSDS_SELL_SHARES,
            clearinghouseYieldCap: _SUSDS_CLEARINGHOUSE_YIELD_CAP,
            weeklyYieldCap: _SUSDS_WEEKLY_YIELD_CAP
        });
        parameters.sUsde = AssetParameters({
            yieldBuybackShare: _SUSDE_YIELD_BUYBACK_SHARE,
            sellShares: _SUSDE_SELL_SHARES,
            clearinghouseYieldCap: _SUSDE_CLEARINGHOUSE_YIELD_CAP,
            weeklyYieldCap: _SUSDE_WEEKLY_YIELD_CAP
        });
        parameters.clearinghouses = _clearinghouses;
    }

    /// @inheritdoc IYieldRepurchaseFacilityV2Activator
    /// @dev Reverts if:
    ///      - The launch has completed (`YieldRepurchaseFacilityV2Activator_AlreadyActivated`).
    ///      - A precondition listed at `_checkPreconditions` does not hold.
    function checkPreconditions() external view override {
        if (isActivated) revert YieldRepurchaseFacilityV2Activator_AlreadyActivated();
        _checkPreconditions();
    }

    // ============ ACTIVATION ============ //

    /// @inheritdoc IYieldRepurchaseFacilityV2Activator
    /// @dev The one-use flag is set before the first external call. A revert of any later step
    ///      reverts the flag together with every change of the launch.
    ///
    ///      Steps, in order:
    ///      1. Check the preconditions and the two roles of the launcher.
    ///      2. Name the BackingOracleConfigTimelock as the config operator of the BackingOracle,
    ///         enable the timelock, and enable the oracle with the backing of the launch.
    ///      3. Bind the configuration policy and the facility to each other, name the task as the
    ///         task of the facility, enable the configuration policy, name the config timelock as
    ///         its config operator, and enable the timelock.
    ///      4. Enable the facility with the initial discount and the maximum price premium of
    ///         the launch and without next-yield seeds.
    ///      5. Read the epoch counter, the stored next yield, the two yield snapshots and the
    ///         USDS and sUSDS balances of the YieldRepurchaseFacility v1.2, and shut it down,
    ///         which transfers both balances to the treasury.
    ///      6. Register the sUSDS vault as the backing vault with its weekly yield cap, the next
    ///         yield and the snapshots read in step 5, then the sUSDe vault with its weekly yield
    ///         cap, `sUSDeNextYield_`, and snapshots read from the vault: the reserve value of the
    ///         sUSDe shares the treasury holds, and the reserve value of one whole share.
    ///      7. Set each non-zero Clearinghouse yield cap of the two vaults, include each
    ///         Clearinghouse listed as `Included` to its reserve, exclude each one listed as
    ///         `Excluded`, and set each non-zero offset.
    ///      8. Seed the weekly cycle of the facility with the epoch counter read in step 5 and,
    ///         when it is not zero, with the USDS value of the balances read in step 5 as the
    ///         buyback pool of the sUSDS vault.
    ///      9. Replace the YieldRepurchaseFacility v1.2 with the task of the facility at the same
    ///         index of the periodic tasks of the Heart.
    ///
    ///      Reverts if:
    ///      - The caller is not the timelock (`YieldRepurchaseFacilityV2Activator_NotTimelock`).
    ///      - The launch has completed (`YieldRepurchaseFacilityV2Activator_AlreadyActivated`).
    ///      - `sUSDeNextYield_` exceeds `MAX_SUSDE_NEXT_YIELD`
    ///        (`YieldRepurchaseFacilityV2Activator_NextYieldTooHigh`), or the weekly yield cap
    ///        of the sUSDe vault
    ///        (`YieldRepurchaseFacilityV2Activator_NextYieldAboveWeeklyCap`).
    ///      - A precondition listed at `_checkPreconditions` does not hold.
    ///      - The launcher does not hold the `admin` role or the `loop_daddy` role
    ///        (`YieldRepurchaseFacilityV2Activator_MissingRole`).
    ///      - A call of the steps 2 to 9 reverts.
    /// @param sUSDeNextYield_ The next yield the sUSDe vault is registered with, in USDe (18
    ///        decimals).
    function activate(uint256 sUSDeNextYield_) external override {
        if (msg.sender != timelock)
            revert YieldRepurchaseFacilityV2Activator_NotTimelock(msg.sender);
        if (isActivated) revert YieldRepurchaseFacilityV2Activator_AlreadyActivated();
        isActivated = true;

        if (sUSDeNextYield_ > MAX_SUSDE_NEXT_YIELD)
            revert YieldRepurchaseFacilityV2Activator_NextYieldTooHigh(
                sUSDeNextYield_,
                MAX_SUSDE_NEXT_YIELD
            );
        _requireNextYieldWithinCap(_SUSDE, sUSDeNextYield_, _SUSDE_WEEKLY_YIELD_CAP);

        _checkPreconditions();
        Kernel kernel = Kernel(_KERNEL);
        _requireRoles(kernel);

        _enableOracle();
        _enableFacility();
        (uint48 epoch, uint256 sUsdsNextYield, uint256 sUsdsPoolSeed) = _migrateV1();
        _registerSUsde(kernel, sUSDeNextYield_);
        _configureClearinghouses();
        _seedCycle(epoch, sUsdsPoolSeed);
        _replaceHeartTask();

        emit Activated(epoch, sUsdsNextYield, sUsdsPoolSeed, sUSDeNextYield_);
    }

    /// @notice Names the oracle timelock as the config operator of the oracle, enables the
    ///         timelock, and enables the oracle with the backing of the launch.
    /// @dev The timelock requires being named before it is enabled.
    function _enableOracle() private {
        IConfigOperator(_BACKING_ORACLE).setConfigOperator(_BACKING_ORACLE_CONFIG_TIMELOCK);
        IEnabler(_BACKING_ORACLE_CONFIG_TIMELOCK).enable("");
        IEnabler(_BACKING_ORACLE).enable(abi.encode(_BACKING));
    }

    /// @notice Binds and enables the configuration policy, its config timelock and the
    ///         facility, and binds the task to the facility.
    /// @dev The facility accepts a configurator that names the facility, the configuration
    ///      policy is enabled once the facility names it, and its timelock once the policy
    ///      names the timelock. The task names the facility by its construction, and has no
    ///      enabled state. The facility is enabled without next-yield seeds, before any
    ///      vault is registered: its `enable` zeroes the next yield of every registered vault.
    function _enableFacility() private {
        IYieldRepurchaseFacilityV2Config(_CONFIG).setFacility(_FACILITY);
        IYieldRepurchaseFacilityV2Write(_FACILITY).setConfigurator(_CONFIG);
        IYieldRepurchaseFacilityV2Write(_FACILITY).setTask(_TASK);
        IEnabler(_CONFIG).enable("");
        IConfigOperator(_CONFIG).setConfigOperator(_CONFIG_TIMELOCK);
        IEnabler(_CONFIG_TIMELOCK).enable("");
        IEnabler(_FACILITY).enable(
            abi.encode(
                _INITIAL_DISCOUNT,
                _MAX_PRICE_PREMIUM,
                new IYieldRepurchaseFacilityV2.NextYieldSeed[](0)
            )
        );
    }

    /// @notice Reads the weekly cycle of the YieldRepurchaseFacility v1.2, shuts it down, and
    ///         registers the sUSDS vault as the backing vault with the values read.
    /// @return epoch The epoch counter of the YieldRepurchaseFacility v1.2.
    /// @return nextYield The stored next yield of the YieldRepurchaseFacility v1.2, in USDS (18
    ///         decimals).
    /// @return poolSeed The USDS value the YieldRepurchaseFacility v1.2 held, in USDS (18
    ///         decimals).
    function _migrateV1() private returns (uint48 epoch, uint256 nextYield, uint256 poolSeed) {
        IYieldRepoV1_2 yieldRepoV1 = IYieldRepoV1_2(_YIELD_REPO_V1);
        epoch = yieldRepoV1.epoch();
        nextYield = yieldRepoV1.nextYield();
        uint256 lastReserveBalance = yieldRepoV1.lastReserveBalance();
        uint256 lastConversionRate = yieldRepoV1.lastConversionRate();
        // USDS balance (18 decimals) + USDS value of the sUSDS balance (18 decimals), which the
        // vault rounds down -> USDS (18 decimals)
        poolSeed =
            IERC20(_USDS).balanceOf(_YIELD_REPO_V1) +
            IERC4626(_SUSDS).previewRedeem(IERC20(_SUSDS).balanceOf(_YIELD_REPO_V1));

        address[] memory tokens = new address[](_V1_TOKEN_COUNT);
        tokens[0] = _USDS;
        tokens[1] = _SUSDS;
        yieldRepoV1.shutdown(tokens);

        IYieldRepurchaseFacilityV2Config(_CONFIG).addAsset(
            IYieldRepurchaseFacilityV2.AddAssetParams({
                vault: _SUSDS,
                yieldBuybackShare: _SUSDS_YIELD_BUYBACK_SHARE,
                weeklyYieldCap: _SUSDS_WEEKLY_YIELD_CAP,
                initialReserveBalance: lastReserveBalance,
                initialConversionRate: lastConversionRate,
                nextYield: nextYield,
                sellShares: _SUSDS_SELL_SHARES,
                setAsBackingVault: true
            })
        );
    }

    /// @notice Registers the sUSDe vault with snapshots read from the vault.
    /// @param sUSDeNextYield_ The next yield of the registration, in USDe (18 decimals).
    function _registerSUsde(Kernel kernel_, uint256 sUSDeNextYield_) private {
        IERC4626 sUsde = IERC4626(_SUSDE);
        address treasury = address(kernel_.getModuleForKeycode(toKeycode("TRSRY")));
        // One whole share: 10 ** share decimals
        uint256 oneShare = _DECIMAL_BASE ** IERC20(_SUSDE).decimals();

        IYieldRepurchaseFacilityV2Config(_CONFIG).addAsset(
            IYieldRepurchaseFacilityV2.AddAssetParams({
                vault: _SUSDE,
                yieldBuybackShare: _SUSDE_YIELD_BUYBACK_SHARE,
                weeklyYieldCap: _SUSDE_WEEKLY_YIELD_CAP,
                // Reserve value of the treasury shares, rounded down by the vault
                initialReserveBalance: sUsde.previewRedeem(IERC20(_SUSDE).balanceOf(treasury)),
                // Reserve value of one whole share, rounded down by the vault
                initialConversionRate: sUsde.previewRedeem(oneShare),
                nextYield: sUSDeNextYield_,
                sellShares: _SUSDE_SELL_SHARES,
                setAsBackingVault: false
            })
        );
    }

    /// @notice Sets each non-zero Clearinghouse yield cap of the two vaults, includes each
    ///         Clearinghouse listed as `Included`, excludes each one listed as `Excluded`, and
    ///         sets each non-zero offset.
    /// @dev Runs after the registration of both vaults: the facility includes a Clearinghouse
    ///      only to the reserve of a registered vault, and registers a vault with a zero cap. A
    ///      Clearinghouse listed as `Default` needs no call: it is the status of a Clearinghouse
    ///      the facility holds no status for. A Clearinghouse of the CHREG registry that the
    ///      list does not hold gets no call either, so it has that status as well: the
    ///      calculator counts it for the reserve it names.
    // The list is the constructor argument, and each entry needs its own call
    // forge-lint: disable-next-item(calls-loop)
    function _configureClearinghouses() private {
        IYieldRepurchaseFacilityV2Config config = IYieldRepurchaseFacilityV2Config(_CONFIG);
        if (_SUSDS_CLEARINGHOUSE_YIELD_CAP != 0)
            config.setClearinghouseYieldCap(_SUSDS, _SUSDS_CLEARINGHOUSE_YIELD_CAP);
        if (_SUSDE_CLEARINGHOUSE_YIELD_CAP != 0)
            config.setClearinghouseYieldCap(_SUSDE, _SUSDE_CLEARINGHOUSE_YIELD_CAP);

        uint256 length = _clearinghouses.length;
        for (uint256 i = 0; i < length; ++i) {
            ClearinghouseParameters memory entry = _clearinghouses[i];
            if (entry.status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included)
                config.includeClearinghouse(entry.clearinghouse, entry.reserve);
            else if (entry.status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded)
                config.excludeClearinghouse(entry.clearinghouse);
            if (entry.offset != 0) config.setClearinghouseOffset(entry.clearinghouse, entry.offset);
        }
    }

    /// @notice Seeds the weekly cycle of the facility: the epoch counter, and the buyback pool
    ///         of the sUSDS vault when `poolSeed_` is not zero.
    /// @dev The facility rejects a zero seed, so a zero `poolSeed_` seeds the epoch counter
    ///      alone.
    function _seedCycle(uint48 epoch_, uint256 poolSeed_) private {
        IYieldRepurchaseFacilityV2.BuybackPoolSeed[] memory seeds;
        if (poolSeed_ != 0) {
            seeds = new IYieldRepurchaseFacilityV2.BuybackPoolSeed[](1);
            seeds[0] = IYieldRepurchaseFacilityV2.BuybackPoolSeed({
                vault: _SUSDS,
                amount: poolSeed_
            });
        }
        IYieldRepurchaseFacilityV2Write(_FACILITY).seedCycle(epoch_, seeds);
    }

    /// @notice Replaces the YieldRepurchaseFacility v1.2 with the task of the facility at the
    ///         same index of the periodic tasks of the Heart.
    /// @dev The task is added without a custom selector: the Heart calls its
    ///      `IPeriodicTask.execute`, which calls the facility.
    function _replaceHeartTask() private {
        IPeriodicTaskManager heart = IPeriodicTaskManager(_HEART);
        uint256 index = heart.getPeriodicTaskIndex(_YIELD_REPO_V1);
        heart.removePeriodicTaskAtIndex(index);
        heart.addPeriodicTaskAtIndex(_TASK, bytes4(0), index);
    }

    // ============ PRECONDITIONS ============ //

    /// @notice Reverts unless the state of the chain allows the launch.
    /// @dev Reverts if, in this order:
    ///      - A binding listed at `_requireBindings` does not hold
    ///        (`YieldRepurchaseFacilityV2Activator_BindingMismatch`).
    ///      - One of the five policies of the stack that have an enabled state is not an active
    ///        policy of the Kernel (`YieldRepurchaseFacilityV2Activator_PolicyNotActive`), or is
    ///        enabled or has been enabled before
    ///        (`YieldRepurchaseFacilityV2Activator_PolicyAlreadyEnabled`).
    ///      - The task is not an active policy of the Kernel
    ///        (`YieldRepurchaseFacilityV2Activator_PolicyNotActive`).
    ///      - The configuration policy names a facility, the facility names a configurator or a
    ///        task, or the configuration policy or the oracle names a config operator
    ///        (`YieldRepurchaseFacilityV2Activator_AlreadyBound`).
    ///      - The facility is not authorized as a market callback on the bond auctioneer
    ///        (`YieldRepurchaseFacilityV2Activator_CallbackNotAuthorized`).
    ///      - The Heart is not an active policy of the Kernel
    ///        (`YieldRepurchaseFacilityV2Activator_PolicyNotActive`) or is disabled
    ///        (`YieldRepurchaseFacilityV2Activator_PolicyNotEnabled`).
    ///      - The YieldRepurchaseFacility v1.2 is not a periodic task of the Heart
    ///        (`YieldRepurchaseFacilityV2Activator_V1NotHeartTask`), or the task is one
    ///        (`YieldRepurchaseFacilityV2Activator_TaskAlreadyHeartTask`).
    ///      - The YieldRepurchaseFacility v1.2 is shut down
    ///        (`YieldRepurchaseFacilityV2Activator_V1ShutDown`), reports a zero conversion
    ///        rate snapshot (`YieldRepurchaseFacilityV2Activator_V1ConversionRateUnset`),
    ///        reports a conversion rate snapshot above the conversion rate of the sUSDS vault
    ///        (`YieldRepurchaseFacilityV2Activator_V1ConversionRateTooHigh`), or stores a next
    ///        yield above the weekly yield cap of the sUSDS vault
    ///        (`YieldRepurchaseFacilityV2Activator_NextYieldAboveWeeklyCap`). A zero reserve
    ///        balance snapshot is accepted.
    ///      - A condition listed at `_checkClearinghouses` or `_checkPrices` does not hold.
    function _checkPreconditions() private view {
        _requireBindings();
        Kernel kernel = Kernel(_KERNEL);

        _requireNeverEnabled(kernel, _BACKING_ORACLE);
        _requireNeverEnabled(kernel, _BACKING_ORACLE_CONFIG_TIMELOCK);
        _requireNeverEnabled(kernel, _CONFIG);
        _requireNeverEnabled(kernel, _CONFIG_TIMELOCK);
        _requireNeverEnabled(kernel, _FACILITY);
        // The task has no enabled state
        _requireActive(kernel, _TASK);

        _requireUnbound(
            "YieldRepurchaseFacilityV2Config facility",
            IYieldRepurchaseFacilityV2Config(_CONFIG).facility()
        );
        _requireUnbound(
            "YieldRepurchaseFacilityV2 configurator",
            IYieldRepurchaseFacilityV2View(_FACILITY).configurator()
        );
        _requireUnbound(
            "YieldRepurchaseFacilityV2 task",
            IYieldRepurchaseFacilityV2View(_FACILITY).task()
        );
        _requireUnbound(
            "YieldRepurchaseFacilityV2Config configOperator",
            IConfigOperator(_CONFIG).configOperator()
        );
        _requireUnbound(
            "BackingOracle configOperator",
            IConfigOperator(_BACKING_ORACLE).configOperator()
        );

        if (!IBondAuctioneer(_BOND_AUCTIONEER).callbackAuthorized(_FACILITY))
            revert YieldRepurchaseFacilityV2Activator_CallbackNotAuthorized(_BOND_AUCTIONEER);

        _requireActiveAndEnabled(kernel, _HEART);
        if (IPeriodicTaskManager(_HEART).getPeriodicTaskIndex(_YIELD_REPO_V1) == type(uint256).max)
            revert YieldRepurchaseFacilityV2Activator_V1NotHeartTask();
        if (IPeriodicTaskManager(_HEART).hasPeriodicTask(_TASK))
            revert YieldRepurchaseFacilityV2Activator_TaskAlreadyHeartTask();

        IYieldRepoV1_2 yieldRepoV1 = IYieldRepoV1_2(_YIELD_REPO_V1);
        if (yieldRepoV1.isShutdown()) revert YieldRepurchaseFacilityV2Activator_V1ShutDown();
        // The registration of a vault rejects a zero conversion rate snapshot. A zero reserve
        // balance snapshot is accepted: the yield projected from it is zero.
        uint256 lastConversionRate = yieldRepoV1.lastConversionRate();
        if (lastConversionRate == 0)
            revert YieldRepurchaseFacilityV2Activator_V1ConversionRateUnset();
        // The registration of a vault rejects a conversion rate snapshot above the rate of
        // the vault: the weekly reset of the facility defers the week of a vault whose rate
        // is below its snapshot. The rate is the reserve value of one whole share, rounded
        // down by the vault; the registration reads it with 10 ** reserve decimals, which
        // it requires to equal the share decimals used here.
        uint256 conversionRate = IERC4626(_SUSDS).previewRedeem(
            _DECIMAL_BASE ** IERC20(_SUSDS).decimals()
        );
        if (lastConversionRate > conversionRate)
            revert YieldRepurchaseFacilityV2Activator_V1ConversionRateTooHigh(
                lastConversionRate,
                conversionRate
            );
        // The sUSDS vault is registered with the stored next yield of v1.2, which the first
        // weekly reset withdraws up to the cap
        _requireNextYieldWithinCap(_SUSDS, yieldRepoV1.nextYield(), _SUSDS_WEEKLY_YIELD_CAP);

        _checkClearinghouses(kernel);
        _checkPrices(kernel);
    }

    /// @notice Reverts unless the facility accepts each inclusion and each offset of the
    ///         Clearinghouse list, and each Clearinghouse left with the default status is
    ///         counted for a vault of the launch.
    /// @dev The list is not compared with the registry of the CHREG module as a whole. A
    ///      registry entry that the list does not hold is not a condition: `activate` sets no
    ///      status for it. A listed Clearinghouse has to be a registry entry unless it is
    ///      listed as `Excluded`: the facility excludes an address the registry does not hold.
    ///      The constructor rejects an inclusion to a token that is not one of the two reserves
    ///      of the launch.
    ///
    ///      The two reads of a Clearinghouse are the reads of the facility and of the calculator
    ///      (`YieldRepurchaseFacilityV2ClearinghouseReadLib`), made in their order: `reserve()`
    ///      before `principalReceivables()`. An excluded Clearinghouse is read only when it is
    ///      listed with an offset.
    ///
    ///      `activate` includes a listed Clearinghouse after these reads, in the same
    ///      transaction, so the facility reads its `reserve()` with the state these reads have
    ///      accessed (EIP-2929), at a lower gas cost than the first read here. `reserve()` of a
    ///      Clearinghouse listed as `Included` is therefore read again after its receivables: a
    ///      Clearinghouse whose `reserve()` answers within its gas limit only then is rejected
    ///      here, as the facility would reject its inclusion.
    ///
    ///      Reverts if, for one entry of the list, in this order:
    ///      - A Clearinghouse listed as `Included` or `Default` is not an entry of the registry
    ///        (`YieldRepurchaseFacilityV2Activator_ClearinghouseNotInRegistry`).
    ///      - A Clearinghouse listed as `Included` names a reserve
    ///        (`YieldRepurchaseFacilityV2Activator_ClearinghouseNamesReserve`).
    ///      - A Clearinghouse listed as `Default` names no reserve, or names a token other than
    ///        USDS and USDe (`YieldRepurchaseFacilityV2Activator_ClearinghouseNotCounted`).
    ///      - The `principalReceivables` read of a Clearinghouse listed as `Included` or with a
    ///        non-zero offset fails
    ///        (`YieldRepurchaseFacilityV2Activator_ClearinghouseReceivablesNotReadable`).
    ///      - An offset exceeds the `principalReceivables` of its Clearinghouse
    ///        (`YieldRepurchaseFacilityV2Activator_ClearinghouseOffsetTooHigh`).
    ///      - A Clearinghouse listed as `Included` names a reserve when `reserve()` is read
    ///        again (`YieldRepurchaseFacilityV2Activator_ClearinghouseNamesReserve`).
    function _checkClearinghouses(Kernel kernel_) private view {
        CHREGv1 chreg = CHREGv1(address(kernel_.getModuleForKeycode(toKeycode("CHREG"))));
        uint256 registryCount = chreg.registryCount();
        uint256 listedCount = _clearinghouses.length;
        for (uint256 i = 0; i < listedCount; ++i)
            _checkClearinghouse(chreg, registryCount, _clearinghouses[i]);
    }

    /// @notice Reverts unless the facility accepts the inclusion and the offset of one entry of
    ///         the Clearinghouse list, and an entry left with the default status is counted for a
    ///         vault of the launch.
    /// @dev The conditions and their order are those listed at `_checkClearinghouses`.
    // Called for each entry of the Clearinghouse list, the constructor argument; the first entry
    // that fails a condition rejects the launch
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _checkClearinghouse(
        CHREGv1 chreg_,
        uint256 registryCount_,
        ClearinghouseParameters memory entry_
    ) private view {
        bool included = entry_.status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Included;
        bool excluded = entry_.status == IYieldRepurchaseFacilityV2.ClearinghouseStatus.Excluded;

        if (!excluded) {
            if (!_isInRegistry(chreg_, registryCount_, entry_.clearinghouse))
                revert YieldRepurchaseFacilityV2Activator_ClearinghouseNotInRegistry(
                    entry_.clearinghouse
                );

            if (included) {
                _requireNoNamedReserve(entry_.clearinghouse);
            } else {
                address namedReserve = YieldRepurchaseFacilityV2ClearinghouseReadLib
                    .readNamedReserve(entry_.clearinghouse);
                if (!_isLaunchReserve(namedReserve))
                    revert YieldRepurchaseFacilityV2Activator_ClearinghouseNotCounted(
                        entry_.clearinghouse,
                        namedReserve
                    );
            }
        }

        if (included || entry_.offset != 0) {
            (
                bool receivablesRead,
                uint256 principalReceivables
            ) = YieldRepurchaseFacilityV2ClearinghouseReadLib.readPrincipalReceivables(
                    entry_.clearinghouse
                );
            if (!receivablesRead)
                revert YieldRepurchaseFacilityV2Activator_ClearinghouseReceivablesNotReadable(
                    entry_.clearinghouse
                );
            if (entry_.offset > principalReceivables)
                revert YieldRepurchaseFacilityV2Activator_ClearinghouseOffsetTooHigh(
                    entry_.clearinghouse,
                    entry_.offset,
                    principalReceivables
                );
        }

        // The read the facility makes when `activate` includes the Clearinghouse: after the
        // reads above, with the state they have accessed
        if (included) _requireNoNamedReserve(entry_.clearinghouse);
    }

    /// @notice Reverts with `YieldRepurchaseFacilityV2Activator_ClearinghouseNamesReserve` when
    ///         the Clearinghouse names a reserve.
    // Called for each included entry of the Clearinghouse list; the first entry that fails
    // rejects the launch
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _requireNoNamedReserve(address clearinghouse_) private view {
        address namedReserve = YieldRepurchaseFacilityV2ClearinghouseReadLib.readNamedReserve(
            clearinghouse_
        );
        if (namedReserve != address(0))
            revert YieldRepurchaseFacilityV2Activator_ClearinghouseNamesReserve(
                clearinghouse_,
                namedReserve
            );
    }

    /// @notice Reverts unless USDe and sUSDe are approved in the PRICE module and the module
    ///         prices OHM in USDS and in USDe.
    /// @dev The registration of a vault in the facility reads `getPriceIn(OHM, reserve)`, so the
    ///      launch requires a price for each of the two reserves. The facility reads no price of
    ///      sUSDe. Its approval is required for a feed of OHM that reads an OHM/sUSDe pool: the
    ///      feed converts the pool price with the price of sUSDe, which the PRICE module resolves
    ///      from the price of USDe. Without the approval that feed fails, and the module leaves a
    ///      failed feed out of the price of OHM without reverting while the other feeds satisfy
    ///      the price strategy of OHM. The price reads below do not detect that state.
    ///
    ///      The approvals come first, so an unapproved USDe is reported as such and not as a
    ///      reserve without a price.
    ///
    ///      Reverts if, in this order:
    ///      - USDe or sUSDe is not approved in the PRICE module
    ///        (`YieldRepurchaseFacilityV2Activator_PriceAssetNotApproved`).
    ///      - `getPriceIn(OHM, USDS)` or `getPriceIn(OHM, USDe)` reverts or returns zero
    ///        (`YieldRepurchaseFacilityV2Activator_ReserveNotPriceable`).
    function _checkPrices(Kernel kernel_) private view {
        IPRICEv2 price = IPRICEv2(address(kernel_.getModuleForKeycode(toKeycode("PRICE"))));
        _requireApproved(price, _USDE);
        _requireApproved(price, _SUSDE);
        _requirePriceable(price, _USDS);
        _requirePriceable(price, _USDE);
    }

    /// @notice Reverts unless each bound contract reports the binding the launch relies on.
    /// @dev Reverts with `YieldRepurchaseFacilityV2Activator_BindingMismatch` if:
    ///      - One of the six policies of the stack, the YieldRepurchaseFacility v1.2 or the
    ///        Heart does not report the bound Kernel.
    ///      - The BackingOracleConfigTimelock does not report the bound BackingOracle, the
    ///        config timelock the bound configuration policy, or the task the bound facility.
    ///      - The facility does not report the bound BackingOracle, Clearinghouse interest
    ///        calculator, bond auctioneer or OHM.
    ///      - The YieldRepurchaseFacility v1.2 does not report the bound sUSDS vault.
    ///      - The sUSDS vault does not report USDS as its asset, or the sUSDe vault USDe.
    function _requireBindings() private view {
        _requireKernel("BackingOracle kernel", _BACKING_ORACLE);
        _requireKernel("BackingOracleConfigTimelock kernel", _BACKING_ORACLE_CONFIG_TIMELOCK);
        _requireKernel("YieldRepurchaseFacilityV2Config kernel", _CONFIG);
        _requireKernel("YieldRepurchaseFacilityV2ConfigTimelock kernel", _CONFIG_TIMELOCK);
        _requireKernel("YieldRepurchaseFacilityV2 kernel", _FACILITY);
        _requireKernel("YieldRepurchaseFacilityV2Task kernel", _TASK);
        _requireKernel("YieldRepurchaseFacility v1.2 kernel", _YIELD_REPO_V1);
        _requireKernel("Heart kernel", _HEART);

        _requireBinding(
            "BackingOracleConfigTimelock backingOracle",
            address(IBackingOracleConfigTimelock(_BACKING_ORACLE_CONFIG_TIMELOCK).backingOracle()),
            _BACKING_ORACLE
        );
        _requireBinding(
            "YieldRepurchaseFacilityV2ConfigTimelock config",
            IYieldRepurchaseFacilityV2ConfigTimelock(_CONFIG_TIMELOCK).config(),
            _CONFIG
        );
        _requireBinding(
            "YieldRepurchaseFacilityV2Task facility",
            IYieldRepurchaseFacilityV2Task(_TASK).facility(),
            _FACILITY
        );

        IYieldRepurchaseFacilityV2View facility = IYieldRepurchaseFacilityV2View(_FACILITY);
        _requireBinding(
            "YieldRepurchaseFacilityV2 backingOracle",
            facility.backingOracle(),
            _BACKING_ORACLE
        );
        _requireBinding(
            "YieldRepurchaseFacilityV2 clearinghouseCalculator",
            facility.clearinghouseCalculator(),
            _CLEARINGHOUSE_CALCULATOR
        );
        _requireBinding(
            "YieldRepurchaseFacilityV2 bondAuctioneer",
            facility.bondAuctioneer(),
            _BOND_AUCTIONEER
        );
        _requireBinding("YieldRepurchaseFacilityV2 OHM", facility.context().ohm, _OHM);

        _requireBinding(
            "YieldRepurchaseFacility v1.2 sReserve",
            IYieldRepoV1_2(_YIELD_REPO_V1).sReserve(),
            _SUSDS
        );
        _requireBinding("sUSDS asset", IERC4626(_SUSDS).asset(), _USDS);
        _requireBinding("sUSDe asset", IERC4626(_SUSDE).asset(), _USDE);
    }

    /// @notice Reverts unless the launcher holds the `admin` and `loop_daddy` roles.
    function _requireRoles(Kernel kernel_) private view {
        ROLESv1 roles = ROLESv1(address(kernel_.getModuleForKeycode(toKeycode("ROLES"))));
        if (!roles.hasRole(address(this), ADMIN_ROLE))
            revert YieldRepurchaseFacilityV2Activator_MissingRole(ADMIN_ROLE);
        if (!roles.hasRole(address(this), _LOOP_DADDY_ROLE))
            revert YieldRepurchaseFacilityV2Activator_MissingRole(_LOOP_DADDY_ROLE);
    }

    // ============ HELPERS ============ //

    /// @notice Returns whether the token is the reserve of one of the two vaults of the launch:
    ///         USDS or USDe. Neither is the zero address, which the constructor rejects.
    function _isLaunchReserve(address token_) private view returns (bool) {
        return token_ == _USDS || token_ == _USDE;
    }

    /// @notice Returns whether the Clearinghouse list holds the address.
    function _isListed(address clearinghouse_) private view returns (bool) {
        uint256 length = _clearinghouses.length;
        for (uint256 i = 0; i < length; ++i) {
            if (_clearinghouses[i].clearinghouse == clearinghouse_) return true;
        }
        return false;
    }

    /// @notice Returns whether the registry of the CHREG module holds the address.
    /// @param registryCount_ The number of entries of the registry.
    // The registry is walked entry by entry for each listed Clearinghouse
    // forge-lint: disable-next-item(calls-loop)
    function _isInRegistry(
        CHREGv1 chreg_,
        uint256 registryCount_,
        address clearinghouse_
    ) private view returns (bool) {
        for (uint256 i = 0; i < registryCount_; ++i) {
            if (chreg_.registry(i) == clearinghouse_) return true;
        }
        return false;
    }

    /// @notice Reverts when the next yield a vault would be registered with exceeds the weekly
    ///         yield cap of the launch for the vault.
    function _requireNextYieldWithinCap(
        address vault_,
        uint256 nextYield_,
        uint256 weeklyYieldCap_
    ) private pure {
        if (nextYield_ > weeklyYieldCap_)
            revert YieldRepurchaseFacilityV2Activator_NextYieldAboveWeeklyCap(
                vault_,
                nextYield_,
                weeklyYieldCap_
            );
    }

    /// @notice Reverts unless the asset is approved in the PRICE module.
    function _requireApproved(IPRICEv2 price_, address asset_) private view {
        if (!price_.isAssetApproved(asset_))
            revert YieldRepurchaseFacilityV2Activator_PriceAssetNotApproved(asset_);
    }

    /// @notice Reverts unless the PRICE module returns a non-zero OHM price in the reserve.
    function _requirePriceable(IPRICEv2 price_, address reserve_) private view {
        // A revert of the read is reported with the error below; its revert data is not used
        try price_.getPriceIn(_OHM, reserve_) returns (uint256 ohmPrice) {
            if (ohmPrice != 0) return;
        } catch {}
        revert YieldRepurchaseFacilityV2Activator_ReserveNotPriceable(reserve_);
    }

    /// @notice Reverts unless the policy is an active policy of the Kernel, is disabled and
    ///         has never changed its enabled state.
    function _requireNeverEnabled(Kernel kernel_, address policy_) private view {
        _requireActive(kernel_, policy_);
        if (IEnabler(policy_).isEnabled() || IEnablerV2(policy_).lastTransitionAt() != 0)
            revert YieldRepurchaseFacilityV2Activator_PolicyAlreadyEnabled(policy_);
    }

    /// @notice Reverts unless the policy is an active policy of the Kernel and is enabled.
    function _requireActiveAndEnabled(Kernel kernel_, address policy_) private view {
        _requireActive(kernel_, policy_);
        if (!IEnabler(policy_).isEnabled())
            revert YieldRepurchaseFacilityV2Activator_PolicyNotEnabled(policy_);
    }

    function _requireActive(Kernel kernel_, address policy_) private view {
        if (!kernel_.isPolicyActive(Policy(policy_)))
            revert YieldRepurchaseFacilityV2Activator_PolicyNotActive(policy_);
    }

    function _requireUnbound(string memory binding_, address value_) private pure {
        if (value_ != address(0))
            revert YieldRepurchaseFacilityV2Activator_AlreadyBound(binding_, value_);
    }

    function _requireKernel(string memory binding_, address policy_) private view {
        _requireBinding(binding_, address(Policy(policy_).kernel()), _KERNEL);
    }

    function _requireBinding(
        string memory binding_,
        address actual_,
        address expected_
    ) private pure {
        if (actual_ != expected_)
            revert YieldRepurchaseFacilityV2Activator_BindingMismatch(binding_, actual_, expected_);
    }

    // The constructor rejects the first zero address of the Clearinghouse list from its loop
    // forge-lint: disable-next-item(require-revert-in-loop)
    function _requireNonZero(address value_, string memory parameter_) private pure {
        if (value_ == address(0)) revert YieldRepurchaseFacilityV2Activator_ZeroAddress(parameter_);
    }

    function _requireContract(address value_, string memory parameter_) private view {
        _requireNonZero(value_, parameter_);
        if (value_.code.length == 0)
            revert YieldRepurchaseFacilityV2Activator_NotAContract(parameter_, value_);
    }

    // ============ ERC165 ============ //

    /// @inheritdoc IERC165
    function supportsInterface(bytes4 interfaceId_) external pure override returns (bool) {
        return
            interfaceId_ == type(IYieldRepurchaseFacilityV2Activator).interfaceId ||
            interfaceId_ == type(IERC165).interfaceId;
    }
}
