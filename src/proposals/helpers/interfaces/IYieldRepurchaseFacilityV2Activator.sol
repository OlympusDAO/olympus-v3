// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

// Interfaces
import {IERC165} from "@openzeppelin-5.7.0/interfaces/IERC165.sol";
import {IYieldRepurchaseFacilityV2} from "src/policies/interfaces/yield-repurchase-facility/IYieldRepurchaseFacilityV2.sol";

/// @title IYieldRepurchaseFacilityV2Activator
/// @notice The interface of the one-use launcher of the YieldRepurchaseFacilityV2 stack: the
///         facility, its configuration policy, its config timelock, its Heart task, and the
///         BackingOracle with its config timelock. One call of `activate` migrates the weekly
///         cycle of the YieldRepurchaseFacility v1.2 into the facility and brings the six
///         policies into service.
/// @dev The launcher is bound at construction to the deployed contracts and to the launch
///      values, and exposes both through `deployment` and `launchParameters`. `activate` is
///      intended to be callable once, by the governance timelock, while the launcher holds the
///      `admin` and `loop_daddy` roles; the caller is expected to grant both roles before the
///      call and to revoke them after it.
///
///      `checkPreconditions` reports whether the state of the chain allows the launch. It reads
///      everything `activate` requires except the two roles of the launcher and the next yield
///      supplied to the call.
interface IYieldRepurchaseFacilityV2Activator is IERC165 {
    // ============ EVENTS ============ //

    /// @notice Emitted when the launch completes.
    /// @param epoch The epoch counter of the YieldRepurchaseFacility v1.2, at which the facility
    ///        resumes the weekly cycle.
    /// @param sUsdsNextYield The stored next yield of the YieldRepurchaseFacility v1.2, which the
    ///        sUSDS vault is registered with, in USDS (18 decimals).
    /// @param sUsdsPoolSeed The USDS value the YieldRepurchaseFacility v1.2 held, which seeds the
    ///        buyback pool of the sUSDS vault for the running week, in USDS (18 decimals).
    /// @param sUsdeNextYield The next yield the sUSDe vault is registered with, in USDe (18
    ///        decimals).
    event Activated(
        uint48 epoch,
        uint256 sUsdsNextYield,
        uint256 sUsdsPoolSeed,
        uint256 sUsdeNextYield
    );

    // ============ ERRORS ============ //

    /// @notice Thrown when a constructor argument is the zero address.
    /// @param parameter The name of the argument.
    error YieldRepurchaseFacilityV2Activator_ZeroAddress(string parameter);

    /// @notice Thrown when a constructor argument that has to be a contract holds no code.
    /// @param parameter The name of the argument.
    /// @param target The address without code.
    error YieldRepurchaseFacilityV2Activator_NotAContract(string parameter, address target);

    /// @notice Thrown when a bound contract does not report the binding the launch relies on.
    /// @param binding The name of the binding.
    /// @param actual The value the bound contract reports.
    /// @param expected The bound value it was compared with.
    error YieldRepurchaseFacilityV2Activator_BindingMismatch(
        string binding,
        address actual,
        address expected
    );

    /// @notice Thrown when the Clearinghouse list supplied at construction names the same
    ///         Clearinghouse twice.
    /// @param clearinghouse The Clearinghouse listed twice.
    error YieldRepurchaseFacilityV2Activator_DuplicateClearinghouse(address clearinghouse);

    /// @notice Thrown when the Clearinghouse list supplied at construction includes a
    ///         Clearinghouse to a token that is the reserve of neither vault of the launch.
    /// @param clearinghouse The Clearinghouse.
    /// @param reserve The token it is listed with.
    error YieldRepurchaseFacilityV2Activator_ClearinghouseReserveNotRegistered(
        address clearinghouse,
        address reserve
    );

    /// @notice Thrown when the Clearinghouse list supplied at construction names a reserve for a
    ///         Clearinghouse whose status is not `Included`.
    /// @param clearinghouse The Clearinghouse.
    /// @param reserve The token it is listed with.
    error YieldRepurchaseFacilityV2Activator_ClearinghouseReserveUnexpected(
        address clearinghouse,
        address reserve
    );

    /// @notice Thrown when `activate` is called by an account other than the timelock.
    /// @param caller The rejected caller.
    error YieldRepurchaseFacilityV2Activator_NotTimelock(address caller);

    /// @notice Thrown when the launch has already completed.
    error YieldRepurchaseFacilityV2Activator_AlreadyActivated();

    /// @notice Thrown when the next yield supplied for the sUSDe vault exceeds
    ///         `MAX_SUSDE_NEXT_YIELD`.
    /// @param nextYield The supplied next yield, in USDe (18 decimals).
    /// @param maximum The largest accepted next yield, in USDe (18 decimals).
    error YieldRepurchaseFacilityV2Activator_NextYieldTooHigh(uint256 nextYield, uint256 maximum);

    /// @notice Thrown when the next yield a vault would be registered with exceeds the weekly
    ///         yield cap of the launch for that vault: the first weekly reset would withdraw the
    ///         cap and drop the excess. The next yield is the stored one of the
    ///         YieldRepurchaseFacility v1.2 for the sUSDS vault, and the one supplied to
    ///         `activate` for the sUSDe vault.
    /// @param vault The vault.
    /// @param nextYield The next yield, in reserve units (18 decimals).
    /// @param weeklyYieldCap The weekly yield cap of the launch, in reserve units (18 decimals).
    error YieldRepurchaseFacilityV2Activator_NextYieldAboveWeeklyCap(
        address vault,
        uint256 nextYield,
        uint256 weeklyYieldCap
    );

    /// @notice Thrown when the launcher does not hold a role the launch requires.
    /// @param role The missing role.
    error YieldRepurchaseFacilityV2Activator_MissingRole(bytes32 role);

    /// @notice Thrown when a policy the launch relies on is not an active policy of the Kernel.
    /// @param policy The policy.
    error YieldRepurchaseFacilityV2Activator_PolicyNotActive(address policy);

    /// @notice Thrown when a policy the launch relies on being enabled is disabled.
    /// @param policy The policy.
    error YieldRepurchaseFacilityV2Activator_PolicyNotEnabled(address policy);

    /// @notice Thrown when a policy of the stack is enabled or has been enabled before.
    /// @param policy The policy.
    error YieldRepurchaseFacilityV2Activator_PolicyAlreadyEnabled(address policy);

    /// @notice Thrown when a binding the launch establishes is already set.
    /// @param binding The name of the binding.
    /// @param value The value found.
    error YieldRepurchaseFacilityV2Activator_AlreadyBound(string binding, address value);

    /// @notice Thrown when the facility is not authorized as a market callback on its bond
    ///         auctioneer.
    /// @param bondAuctioneer The bond auctioneer.
    error YieldRepurchaseFacilityV2Activator_CallbackNotAuthorized(address bondAuctioneer);

    /// @notice Thrown when the YieldRepurchaseFacility v1.2 is shut down.
    error YieldRepurchaseFacilityV2Activator_V1ShutDown();

    /// @notice Thrown when the YieldRepurchaseFacility v1.2 reports a zero conversion rate
    ///         snapshot.
    error YieldRepurchaseFacilityV2Activator_V1ConversionRateUnset();

    /// @notice Thrown when the YieldRepurchaseFacility v1.2 reports a conversion rate snapshot
    ///         above the conversion rate of the sUSDS vault: the facility rejects the
    ///         registration of a vault with such a snapshot.
    /// @param lastConversionRate The conversion rate snapshot of the YieldRepurchaseFacility
    ///        v1.2: a USDS value of one whole sUSDS share (18 decimals).
    /// @param conversionRate The USDS value of one whole sUSDS share the vault reports (18
    ///        decimals).
    error YieldRepurchaseFacilityV2Activator_V1ConversionRateTooHigh(
        uint256 lastConversionRate,
        uint256 conversionRate
    );

    /// @notice Thrown when the YieldRepurchaseFacility v1.2 is not a periodic task of the Heart.
    error YieldRepurchaseFacilityV2Activator_V1NotHeartTask();

    /// @notice Thrown when the task of the facility is already a periodic task of the Heart.
    error YieldRepurchaseFacilityV2Activator_TaskAlreadyHeartTask();

    /// @notice Thrown when a Clearinghouse that the launch includes or leaves with the default
    ///         status is not an entry of the registry of the CHREG module: the facility rejects
    ///         the inclusion of such a Clearinghouse, and the Clearinghouse interest calculator
    ///         walks the registry, so it does not count one outside it.
    /// @param clearinghouse The Clearinghouse.
    error YieldRepurchaseFacilityV2Activator_ClearinghouseNotInRegistry(address clearinghouse);

    /// @notice Thrown when the `principalReceivables` of a Clearinghouse that the launch
    ///         includes or offsets cannot be read.
    /// @param clearinghouse The Clearinghouse.
    error YieldRepurchaseFacilityV2Activator_ClearinghouseReceivablesNotReadable(
        address clearinghouse
    );

    /// @notice Thrown when the receivables offset of a Clearinghouse exceeds its
    ///         `principalReceivables`.
    /// @param clearinghouse The Clearinghouse.
    /// @param offset The offset of the launch, in the units of the receivables.
    /// @param principalReceivables The `principalReceivables` read.
    error YieldRepurchaseFacilityV2Activator_ClearinghouseOffsetTooHigh(
        address clearinghouse,
        uint256 offset,
        uint256 principalReceivables
    );

    /// @notice Thrown when a Clearinghouse the launch includes names its reserve through
    ///         `reserve()`: the facility rejects its inclusion and counts it for the reserve it
    ///         names while its status is the default one.
    /// @param clearinghouse The Clearinghouse.
    /// @param namedReserve The reserve token the Clearinghouse names.
    error YieldRepurchaseFacilityV2Activator_ClearinghouseNamesReserve(
        address clearinghouse,
        address namedReserve
    );

    /// @notice Thrown when a Clearinghouse the launch leaves with the default status would not
    ///         be counted for a vault of the launch: it names no reserve, or it names a token
    ///         that is the reserve of neither vault.
    /// @param clearinghouse The Clearinghouse.
    /// @param namedReserve The token the Clearinghouse names, or the zero address when it names
    ///        none.
    error YieldRepurchaseFacilityV2Activator_ClearinghouseNotCounted(
        address clearinghouse,
        address namedReserve
    );

    /// @notice Thrown when an asset the launch relies on is not approved in the PRICE module.
    /// @param asset The asset: USDe or sUSDe.
    error YieldRepurchaseFacilityV2Activator_PriceAssetNotApproved(address asset);

    /// @notice Thrown when the PRICE module does not price OHM in a reserve token: the read
    ///         reverts or returns zero.
    /// @param reserve The reserve token.
    error YieldRepurchaseFacilityV2Activator_ReserveNotPriceable(address reserve);

    // ============ STRUCTS ============ //

    /// @notice The contracts the launch acts on.
    /// @param kernel The Kernel.
    /// @param backingOracle The BackingOracle policy.
    /// @param backingOracleConfigTimelock The BackingOracleConfigTimelock policy.
    /// @param config The YieldRepurchaseFacilityV2Config policy.
    /// @param configTimelock The YieldRepurchaseFacilityV2ConfigTimelock policy.
    /// @param facility The YieldRepurchaseFacilityV2 policy.
    /// @param task The YieldRepurchaseFacilityV2Task policy, the Heart task of the facility.
    /// @param clearinghouseCalculator The Clearinghouse interest calculator of the facility.
    /// @param yieldRepoV1 The YieldRepurchaseFacility v1.2 policy.
    /// @param heart The Heart policy.
    /// @param bondAuctioneer The Bond Protocol auctioneer of the facility.
    /// @param ohm The OHM token.
    /// @param usds The USDS token.
    /// @param sUsds The sUSDS vault.
    /// @param usde The USDe token.
    /// @param sUsde The sUSDe vault.
    struct Deployment {
        address kernel;
        address backingOracle;
        address backingOracleConfigTimelock;
        address config;
        address configTimelock;
        address facility;
        address task;
        address clearinghouseCalculator;
        address yieldRepoV1;
        address heart;
        address bondAuctioneer;
        address ohm;
        address usds;
        address sUsds;
        address usde;
        address sUsde;
    }

    /// @notice The launch values of a vault.
    /// @param yieldBuybackShare The share of the projected yield routed to buybacks (`1e18` =
    ///        100%).
    /// @param sellShares Whether the bond markets of the vault pay out the vault shares instead
    ///        of the reserve.
    /// @param clearinghouseYieldCap The largest Clearinghouse interest one weekly reset credits
    ///        to the vault, in reserve units; zero accepts none.
    /// @param weeklyYieldCap The largest yield one weekly reset withdraws from the treasury for
    ///        the vault, in reserve units; the facility rejects zero.
    struct AssetParameters {
        uint256 yieldBuybackShare;
        bool sellShares;
        uint128 clearinghouseYieldCap;
        uint128 weeklyYieldCap;
    }

    /// @notice The launch values of a Clearinghouse.
    /// @param clearinghouse The Clearinghouse address.
    /// @param status The status of the Clearinghouse in the facility after the launch:
    ///        `Included` for a Clearinghouse that names no reserve and is counted for `reserve`,
    ///        `Default` for one that is counted for the reserve it names, and `Excluded` for
    ///        one that is not counted.
    /// @param reserve The reserve token an `Included` Clearinghouse is included to: the reserve
    ///        of one of the two vaults. The zero address for the two other statuses.
    /// @param offset The cumulative receivables offset, in the units of the receivables.
    struct ClearinghouseParameters {
        address clearinghouse;
        IYieldRepurchaseFacilityV2.ClearinghouseStatus status;
        address reserve;
        uint256 offset;
    }

    /// @notice The values the launch configures.
    /// @param backing The backing value the BackingOracle is enabled with (USD per OHM, 18
    ///        decimals).
    /// @param initialDiscount The discount applied to the oracle price when a bond market opens
    ///        (`1e18` = 100%).
    /// @param maxPricePremium The premium over the oracle price at which the minimum price of a
    ///        bond market is placed (`1e18` = 100%).
    /// @param sUsds The launch values of the sUSDS vault, which becomes the backing vault.
    /// @param sUsde The launch values of the sUSDe vault.
    /// @param clearinghouses The launch values of the Clearinghouses.
    struct LaunchParameters {
        uint256 backing;
        uint256 initialDiscount;
        uint256 maxPricePremium;
        AssetParameters sUsds;
        AssetParameters sUsde;
        ClearinghouseParameters[] clearinghouses;
    }

    // ============ FUNCTIONS ============ //

    /// @notice Returns the largest next yield `activate` accepts for the sUSDe vault.
    /// @return maximum The largest next yield, in USDe (18 decimals).
    // solhint-disable-next-line func-name-mixedcase
    function MAX_SUSDE_NEXT_YIELD() external view returns (uint256 maximum);

    /// @notice Returns the account that `activate` accepts as its caller.
    /// @return timelock_ The timelock address.
    function timelock() external view returns (address timelock_);

    /// @notice Returns whether the launch has completed.
    /// @return activated Whether `activate` has completed.
    function isActivated() external view returns (bool activated);

    /// @notice Returns the contracts the launch acts on.
    /// @return deployment_ The bound contracts.
    function deployment() external view returns (Deployment memory deployment_);

    /// @notice Returns the values the launch configures.
    /// @return parameters The launch values.
    function launchParameters() external view returns (LaunchParameters memory parameters);

    /// @notice Reverts unless the state of the chain allows the launch.
    /// @dev The check covers everything `activate` requires except the roles of the launcher and
    ///      the next yield supplied to the call: the bindings of the bound contracts, the five
    ///      policies of the stack with an enabled state being active in the Kernel, never enabled
    ///      and unbound, the task being active in the Kernel, the facility having no task yet, the
    ///      authorization of the facility as a market callback, the Heart being active and enabled
    ///      with the YieldRepurchaseFacility v1.2 and without the task among its periodic tasks, the
    ///      YieldRepurchaseFacility v1.2 not being shut down and reporting a conversion rate
    ///      snapshot that is not zero and not above the conversion rate of the sUSDS vault, and a
    ///      stored next yield not above the weekly yield cap of the sUSDS vault, each Clearinghouse
    ///      listed as included or with the default status being an entry of the registry of the
    ///      CHREG module, the facility accepting each inclusion and each offset of the list, each
    ///      Clearinghouse listed with the default status naming the reserve of one of the two
    ///      vaults, USDe and sUSDe being approved in the PRICE module, and the PRICE module pricing
    ///      OHM in the reserves of both vaults.
    ///
    ///      A registry entry that the launcher does not list is not a condition: the launch sets
    ///      no status for it, so it keeps the status the facility holds for it, the default one
    ///      for a Clearinghouse without a record.
    function checkPreconditions() external view;

    /// @notice Launches the stack, once: binds the six policies and enables the five that have an
    ///         enabled state, shuts the YieldRepurchaseFacility v1.2 down and continues its weekly
    ///         cycle in the facility,
    ///         registers the sUSDS and sUSDe vaults with their weekly yield caps, sets their
    ///         Clearinghouse yield caps, sets the statuses and the offsets of the Clearinghouses,
    ///         and hands the periodic task slot of the YieldRepurchaseFacility v1.2 to the
    ///         task of the facility.
    /// @dev Intended to be callable by the timelock, while the launcher holds the `admin` and
    ///      `loop_daddy` roles.
    /// @param sUSDeNextYield_ The next yield the sUSDe vault is registered with, in USDe (18
    ///        decimals); at most `MAX_SUSDE_NEXT_YIELD`, and at most the weekly yield cap of the
    ///        sUSDe vault.
    function activate(uint256 sUSDeNextYield_) external;
}
