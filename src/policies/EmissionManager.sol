// SPDX-License-Identifier: AGPL-3.0-only
/// forge-lint: disable-start(mixed-case-function, mixed-case-variable, screaming-snake-case-immutable)
pragma solidity ^0.8.15;

// Libraries
import {ERC20} from "@solmate-6.2.0/tokens/ERC20.sol";
import {ERC4626} from "@solmate-6.2.0/mixins/ERC4626.sol";
import {TransferHelper} from "src/libraries/TransferHelper.sol";
import {FullMath} from "src/libraries/FullMath.sol";

// Interfaces
import {IBondSDA} from "src/interfaces/IBondSDA.sol";
import {IgOHM} from "src/interfaces/IgOHM.sol";
import {IEmissionManager} from "src/policies/interfaces/IEmissionManager.sol";
import {IConvertibleDepositAuctioneer} from "src/policies/interfaces/deposits/IConvertibleDepositAuctioneer.sol";
import {IGenericClearinghouse} from "src/policies/interfaces/IGenericClearinghouse.sol";
import {IPeriodicTask} from "src/interfaces/IPeriodicTask.sol";
import {IVersioned} from "src/interfaces/IVersioned.sol";
import {IERC165} from "@openzeppelin-5.7.0/interfaces/IERC165.sol";
import {IEnabler} from "src/periphery/interfaces/IEnabler.sol";

// Bophades
import {Kernel, Keycode, Permissions, Policy, toKeycode} from "src/Kernel.sol";
import {ROLESv1} from "src/modules/ROLES/OlympusRoles.sol";
import {TRSRYv1} from "src/modules/TRSRY/TRSRY.v1.sol";
import {PRICEv1} from "src/modules/PRICE/PRICE.v1.sol";
import {MINTRv1} from "src/modules/MINTR/MINTR.v1.sol";
import {CHREGv1} from "src/modules/CHREG/CHREG.v1.sol";
import {PolicyEnabler} from "src/policies/utils/PolicyEnabler.sol";

// solhint-disable max-states-count
contract EmissionManager is IEmissionManager, IPeriodicTask, Policy, PolicyEnabler, IVersioned {
    using FullMath for uint256;
    using TransferHelper for ERC20;

    // ========== CONSTANTS ========== //

    uint256 internal constant ONE_HUNDRED_PERCENT = 1e18;
    uint256 internal constant _DECIMAL_RADIX = 10;

    uint256 internal constant MAX_BOND_MARKET_CAPACITY_SCALAR = 2e18;
    int8 internal constant _BOND_PRICE_DECIMAL_OFFSET = 36;
    uint32 internal constant _BOND_MARKET_DEBT_BUFFER = 100_000; // 100% in the auctioneer's scale
    uint256 internal constant _BOND_MARKET_DURATION = 1 days;
    uint32 internal constant _BOND_MARKET_DEPOSIT_INTERVAL = 4 hours;

    /// @notice The role assigned to the Heart contract.
    ///         This enables the Heart contract to call specific functions on this contract.
    bytes32 public constant ROLE_HEART = "heart";

    /// @notice The role defined for the manager of this contract
    bytes32 public constant ROLE_EM_MANAGER = "em_manager";

    /// @notice The length of the `EnableParams` struct in bytes
    uint256 internal constant ENABLE_PARAMS_LENGTH = 224;

    // ========== STATE VARIABLES ========== //

    /// @notice active base emissions rate change information
    /// @dev active until daysLeft is 0
    BaseRateChange public rateChange;

    // Modules
    TRSRYv1 public TRSRY;
    PRICEv1 public PRICE;
    MINTRv1 public MINTR;
    CHREGv1 public CHREG;

    // Tokens
    // solhint-disable immutable-vars-naming
    ERC20 public immutable ohm;
    IgOHM public immutable gohm;
    ERC20 public immutable reserve;
    ERC4626 public immutable sReserve;
    // solhint-enable immutable-vars-naming

    // External contracts
    IBondSDA public bondAuctioneer;
    address public teller;
    IConvertibleDepositAuctioneer public cdAuctioneer;

    // Manager variables

    /// @notice The base emission rate, in OHM scale.
    /// @dev    e.g. 2e5 = 0.02%
    uint256 public baseEmissionRate;

    /// @notice The minimum premium for bond markets created by the manager, in terms of ONE_HUNDRED_PERCENT.
    /// @dev    A minimum premium of 1e18 would require the market price to be 100% above the backing price (i.e. double).
    uint256 public minimumPremium;

    /// @notice The vesting period for bond markets created by the manager, in seconds.
    /// @dev    Initialized at 0, which means no vesting.
    uint48 public vestingPeriod;

    /// @notice The backed price of OHM, in reserve scale.
    uint256 public backing;

    /// @notice Used to track the number of beats that have occurred.
    uint8 public beatCounter;

    /// @notice The ID of the active bond market (or 0)
    uint256 public activeMarketId;

    /// @notice The fixed tick size for CD auctions, in OHM scale (9 decimals)
    uint256 public tickSize;

    /// @notice The multiplier applied to the price, in terms of ONE_HUNDRED_PERCENT
    /// @dev    The value must be greater than or equal to ONE_HUNDRED_PERCENT (100%)
    uint256 public minPriceScalar;

    /// @notice The multiplier applied to bond market capacity from auction remainders, in terms of ONE_HUNDRED_PERCENT
    /// @dev    The value must be between 0 and MAX_BOND_MARKET_CAPACITY_SCALAR (0-200%)
    uint256 public bondMarketCapacityScalar;

    uint8 internal _oracleDecimals;
    // solhint-disable immutable-vars-naming
    uint8 internal immutable _ohmDecimals;
    uint8 internal immutable _gohmDecimals;
    uint8 internal immutable _reserveDecimals;
    // solhint-enable immutable-vars-naming

    /// @notice timestamp of last shutdown
    uint48 public shutdownTimestamp;
    /// @notice time in seconds that the manager needs to be restarted after a shutdown, otherwise it must be re-initialized
    uint48 public restartTimeframe;

    /// @notice In situations where a bond market cannot be created, this variable is used to record the OHM capacity for the bond market that needs to be created
    uint256 public bondMarketPendingCapacity;

    // ========== SETUP ========== //

    constructor(
        Kernel kernel_,
        address ohm_,
        address gohm_,
        address reserve_,
        address sReserve_,
        address bondAuctioneer_,
        address cdAuctioneer_,
        address teller_
    ) Policy(kernel_) {
        // Set immutable variables
        if (ohm_ == address(0)) revert InvalidParam("OHM address cannot be 0");
        if (gohm_ == address(0)) revert InvalidParam("gOHM address cannot be 0");
        if (reserve_ == address(0)) revert InvalidParam("DAI address cannot be 0");
        if (sReserve_ == address(0)) revert InvalidParam("sDAI address cannot be 0");
        if (bondAuctioneer_ == address(0))
            revert InvalidParam("Bond Auctioneer address cannot be 0");
        if (teller_ == address(0)) revert InvalidParam("Bond Teller address cannot be 0");
        if (cdAuctioneer_ == address(0)) revert InvalidParam("CD Auctioneer address cannot be 0");

        // Validate that the auctioneer implements the IEnabler interface
        if (!IERC165(cdAuctioneer_).supportsInterface(type(IEnabler).interfaceId))
            revert InvalidParam("CD Auctioneer does not implement IEnabler");

        ohm = ERC20(ohm_);
        gohm = IgOHM(gohm_);
        reserve = ERC20(reserve_);
        sReserve = ERC4626(sReserve_);
        bondAuctioneer = IBondSDA(bondAuctioneer_);
        cdAuctioneer = IConvertibleDepositAuctioneer(cdAuctioneer_);
        teller = teller_;

        _ohmDecimals = ohm.decimals();
        _gohmDecimals = ERC20(gohm_).decimals();
        _reserveDecimals = reserve.decimals();

        // Max approve sReserve contract for reserve for deposits
        reserve.safeApprove(address(sReserve), type(uint256).max);

        // Validate that the CDAuctioneer is configured for the reserve asset
        if (address(cdAuctioneer.getDepositAsset()) != address(reserve_))
            revert InvalidParam("CD Auctioneer not configured for reserve");

        // Emit events
        emit BondContractsSet(bondAuctioneer_, teller_);
        emit ConvertibleDepositAuctioneerSet(cdAuctioneer_);

        // PolicyEnabler disables the policy by default
    }

    /// @inheritdoc Policy
    function configureDependencies() external override returns (Keycode[] memory dependencies) {
        dependencies = new Keycode[](5);
        dependencies[0] = toKeycode("TRSRY");
        dependencies[1] = toKeycode("PRICE");
        dependencies[2] = toKeycode("MINTR");
        dependencies[3] = toKeycode("CHREG");
        dependencies[4] = toKeycode("ROLES");

        TRSRY = TRSRYv1(getModuleAddress(dependencies[0]));
        PRICE = PRICEv1(getModuleAddress(dependencies[1]));
        MINTR = MINTRv1(getModuleAddress(dependencies[2]));
        CHREG = CHREGv1(getModuleAddress(dependencies[3]));
        ROLES = ROLESv1(getModuleAddress(dependencies[4]));

        _oracleDecimals = PRICE.decimals();

        return dependencies;
    }

    /// @inheritdoc Policy
    function requestPermissions()
        external
        view
        override
        returns (Permissions[] memory permissions)
    {
        Keycode mintrKeycode = toKeycode("MINTR");

        permissions = new Permissions[](2);
        permissions[0] = Permissions({
            keycode: mintrKeycode,
            funcSelector: MINTR.increaseMintApproval.selector
        });
        permissions[1] = Permissions({keycode: mintrKeycode, funcSelector: MINTR.mintOhm.selector});

        return permissions;
    }

    function VERSION() external pure returns (uint8 major, uint8 minor) {
        major = 1;
        minor = 2;

        return (major, minor);
    }

    // ========== PERIODIC TASK ========== //

    /// @inheritdoc IPeriodicTask
    /// @dev        This function performs the following:
    ///             - Adjusts the beat counter
    ///             - Exits if the beat counter is not 0
    ///             - Sets the parameters for the auction
    ///             - If the auction tracking period has finished and there is a deficit of OHM sold, attempts to create a bond market
    ///             - If market creation fails (external dependency), emits BondMarketCreationFailed and continues execution
    ///
    ///             Notes:
    ///             - If the CD auction is not running (e.g. the auctioneer contract is disabled), this function will consider OHM to have been under-sold across the auction tracking period. This will result in a bond market being created at the end of the auction tracking period in an attempt to sell the remaining OHM.
    ///             - If there are delays in the heartbeat (which calls this function), auction result tracking will be affected.
    // Keep the heartbeat, auction, and market retry branches together in the existing execution order.
    // forge-lint: disable-next-line(cyclomatic-complexity)
    function execute() external onlyRole(ROLE_HEART) {
        // Don't do anything if disabled
        if (!isEnabled) return;

        beatCounter = ++beatCounter % 3;
        if (beatCounter != 0) return;

        if (rateChange.daysLeft != 0) {
            --rateChange.daysLeft;
            if (rateChange.addition) baseEmissionRate += rateChange.changeBy;
            else baseEmissionRate -= rateChange.changeBy;
        }

        // It then calculates the amount to sell for the coming day
        (, , uint256 emission) = getNextEmission();

        // Calculate tick size for the emission
        uint256 calculatedTickSize = getSizeFor(emission);

        // If emission is below the tick size threshold, disable the auction by setting target to 0
        // This prevents auction rounds that would be too small to be economically viable, or would have a price that increases too rapidly
        if (calculatedTickSize == 0) {
            emission = 0;
        }

        // Update the parameters for the convertible deposit auction
        // This call can revert, however it is mitigated by:
        // - CDAuctioneer will accept a target (emission) of 0 (disables auction)
        // - If the tick size is 0, the target will be set to 0 due to the check above
        //
        // Reverts are expected in the following scenarios:
        // - If the target is > 0 (auction active) and minPrice is 0, the call will revert (which we would want)
        cdAuctioneer.setAuctionParameters(
            emission,
            calculatedTickSize,
            getMinPriceFor(_getCurrentPrice())
        );

        // If the tracking period is complete, determine if there was under-selling of OHM
        // This only applies if the auctioneer is enabled. Otherwise, it would create a bond market at every third heartbeat (as the auction results index is not incremented while the auctioneer is disabled)
        if (
            IEnabler(address(cdAuctioneer)).isEnabled() &&
            cdAuctioneer.getAuctionResultsNextIndex() == 0
        ) {
            int256[] memory auctionResults = cdAuctioneer.getAuctionResults();
            int256 difference;
            for (uint256 i = 0; i < auctionResults.length; i++) {
                difference += auctionResults[i];
            }

            // If there was under-selling, create a market to sell the remaining OHM
            if (difference < 0) {
                // Apply the capacity scalar to the remainder
                // Round down in favour of the protocol (fewer emissions)
                /// forge-lint: disable-next-line(unsafe-typecast)
                uint256 scaledCapacity = uint256(-difference).mulDiv(
                    bondMarketCapacityScalar,
                    ONE_HUNDRED_PERCENT
                );

                // Only set pending capacity if the scaled value is non-zero
                if (scaledCapacity > 0) {
                    bondMarketPendingCapacity = scaledCapacity;

                    // Attempt to create the bond market
                    try this.createPendingBondMarket() {
                        // Do nothing if successful
                        // createPendingBondMarket() resets the pending capacity, so it does not need to be done here
                    } catch {
                        // We don't want the periodic task to fail, so catch the error
                        // But trigger an event that can be monitored
                        // Upon failure, the createPendingBondMarket() function can be called again to trigger the bond market
                        emit BondMarketCreationFailed(scaledCapacity);
                    }
                } else {
                    // Ensure that we reset the pending capacity
                    if (bondMarketPendingCapacity > 0) {
                        bondMarketPendingCapacity = 0;
                    }
                }
            }
            // Otherwise, make sure we reset the pending capacity
            // If there is an issue with creating the bond market, this gives the role-holder the auction tracking period to fix the underlying issue and trigger the creation of the market
            else {
                if (bondMarketPendingCapacity > 0) {
                    bondMarketPendingCapacity = 0;
                }
            }
        }
    }

    // ========== INITIALIZE ========== //

    /// @inheritdoc PolicyEnabler
    /// @dev        This function expects the parameters to be an abi-encoded `EnableParams` struct
    function _enable(bytes calldata params_) internal override {
        // Cannot initialize if the restart timeframe hasn't passed since the shutdown timestamp
        // This is specific to re-initializing after a shutdown
        // It will not revert on the first initialization since both values will be zero
        // The configured restart delay is measured from shutdown using 48-bit chain timestamps.
        // forge-lint: disable-next-line(block-timestamp,unsafe-typecast)
        if (shutdownTimestamp + restartTimeframe > uint48(block.timestamp))
            revert CannotRestartYet(shutdownTimestamp + restartTimeframe);

        // Validate that the params are of the correct length
        if (params_.length != ENABLE_PARAMS_LENGTH) revert InvalidParam("params length");

        // Decode the params
        EnableParams memory params = abi.decode(params_, (EnableParams));

        // Validate inputs
        if (params.baseEmissionsRate == 0) revert InvalidParam("baseEmissionRate");
        if (params.minimumPremium == 0) revert InvalidParam("minimumPremium");
        if (params.backing == 0) revert InvalidParam("backing");
        if (params.restartTimeframe == 0) revert InvalidParam("restartTimeframe");
        if (params.tickSize == 0) revert InvalidParam("Tick Size");
        if (params.minPriceScalar < ONE_HUNDRED_PERCENT) revert InvalidParam("Min Price Scalar");
        if (params.bondMarketCapacityScalar > MAX_BOND_MARKET_CAPACITY_SCALAR)
            revert InvalidParam("Bond Market Scalar");

        // Assign
        baseEmissionRate = params.baseEmissionsRate;
        minimumPremium = params.minimumPremium;
        backing = params.backing;
        restartTimeframe = params.restartTimeframe;
        tickSize = params.tickSize;
        minPriceScalar = params.minPriceScalar;
        bondMarketCapacityScalar = params.bondMarketCapacityScalar;

        emit MinimumPremiumChanged(params.minimumPremium);
        emit BackingChanged(params.backing);
        emit RestartTimeframeChanged(params.restartTimeframe);
        emit TickSizeChanged(params.tickSize);
        emit MinPriceScalarChanged(params.minPriceScalar);
        emit BondMarketCapacityScalarChanged(params.bondMarketCapacityScalar);
    }

    // ========== BOND CALLBACK ========== //

    /// @notice callback function for bond market, only callable by the teller
    function callback(uint256 id_, uint256 inputAmount_, uint256 outputAmount_) external {
        // Only callable by the bond teller
        if (msg.sender != teller) revert OnlyTeller();

        // Market ID must match the active market ID stored locally, otherwise revert
        if (id_ != activeMarketId) revert InvalidMarket();

        // Reserve balance should have increased by atleast the input amount
        uint256 reserveBalance = reserve.balanceOf(address(this));
        if (reserveBalance < inputAmount_) revert InvalidCallback();

        // Update backing value with the new reserves added and supply added
        // We do this before depositing the received reserves and minting the output amount of OHM
        // so that the getReserves and getSupply values equal the "previous" values
        // This also conforms to the CEI pattern
        _updateBacking(outputAmount_, inputAmount_);

        // Deposit the reserve balance into the sReserve contract with the TRSRY as the recipient
        // This will sweep any excess reserves into the TRSRY as well
        // The vault returns the shares it credited to TRSRY and reverts on failure.
        // forge-lint: disable-next-line(unused-return)
        sReserve.deposit(reserveBalance, address(TRSRY));

        // Mint the output amount of OHM to the Teller
        MINTR.mintOhm(teller, outputAmount_);
    }

    // ========== INTERNAL FUNCTIONS ========== //

    /// @notice create bond protocol market with given budget
    /// @param saleAmount amount of DAI to fund bond market with
    function _createMarket(uint256 saleAmount) internal {
        // Calculate scaleAdjustment for bond market
        // Price decimals are returned from the perspective of the quote token
        // so the operations assume payoutPriceDecimal is zero and quotePriceDecimals
        // is the priceDecimal value
        uint256 minPrice = ((ONE_HUNDRED_PERCENT + minimumPremium) * backing) /
            _DECIMAL_RADIX ** _reserveDecimals;
        int8 priceDecimals = _getPriceDecimals(minPrice);
        /// forge-lint: disable-next-line(unsafe-typecast)
        int8 scaleAdjustment = int8(_ohmDecimals) - int8(_reserveDecimals) + (priceDecimals / 2);

        // Calculate oracle scale and bond scale with scale adjustment and format prices for bond market
        /// forge-lint: disable-start(unsafe-typecast)
        uint256 oracleScale = _DECIMAL_RADIX ** uint8(int8(_oracleDecimals) - priceDecimals);
        uint256 bondScale = _DECIMAL_RADIX **
            uint8(
                _BOND_PRICE_DECIMAL_OFFSET +
                    scaleAdjustment +
                    int8(_reserveDecimals) -
                    int8(_ohmDecimals) -
                    priceDecimals
            );
        /// forge-lint: disable-end(unsafe-typecast)

        // Create new bond market to buy the reserve with OHM
        activeMarketId = bondAuctioneer.createMarket(
            abi.encode(
                IBondSDA.MarketParams({
                    payoutToken: ohm,
                    quoteToken: reserve,
                    callbackAddr: address(this),
                    capacityInQuote: false,
                    capacity: saleAmount,
                    formattedInitialPrice: PRICE.getLastPrice().mulDiv(bondScale, oracleScale),
                    formattedMinimumPrice: minPrice.mulDiv(bondScale, oracleScale),
                    debtBuffer: _BOND_MARKET_DEBT_BUFFER,
                    vesting: vestingPeriod,
                    // The emissions schedule uses 48-bit chain timestamps.
                    // forge-lint: disable-next-line(unsafe-typecast)
                    conclusion: uint48(block.timestamp + _BOND_MARKET_DURATION),
                    depositInterval: _BOND_MARKET_DEPOSIT_INTERVAL,
                    scaleAdjustment: scaleAdjustment
                })
            )
        );

        emit SaleCreated(activeMarketId, saleAmount);
    }

    /// @notice allow emission manager to update backing price based on new supply and reserves added
    /// @param supplyAdded number of new OHM minted
    /// @param reservesAdded number of new DAI added
    function _updateBacking(uint256 supplyAdded, uint256 reservesAdded) internal {
        uint256 previousReserves = getReserves();
        uint256 previousSupply = getSupply();

        uint256 percentIncreaseReserves = ((previousReserves + reservesAdded) *
            _DECIMAL_RADIX ** _reserveDecimals) / previousReserves;
        uint256 percentIncreaseSupply = ((previousSupply + supplyAdded) *
            _DECIMAL_RADIX ** _reserveDecimals) / previousSupply; // scaled to reserve decimals to match

        // Use the reserve and supply growth ratios already rounded at reserve precision.
        // forge-lint: disable-start(divide-before-multiply)
        backing =
            (backing * percentIncreaseReserves) / // price multiplied by percent increase reserves in reserve scale
            percentIncreaseSupply; // divided by percent increase supply in reserve scale
        // forge-lint: disable-end(divide-before-multiply)

        // Emit event to track backing changes and results of sales offchain
        emit BackingUpdated(backing, supplyAdded, reservesAdded);
    }

    /// @notice         Helper function to calculate number of price decimals based on the value returned from the price feed.
    /// @param price_   The price to calculate the number of decimals for
    /// @return         The number of decimals
    function _getPriceDecimals(uint256 price_) internal view returns (int8) {
        int8 decimals;
        // Reduce the price by a decimal digit per iteration.
        while (price_ >= _DECIMAL_RADIX) {
            price_ = price_ / _DECIMAL_RADIX;
            decimals++;
        }

        // Subtract the stated decimals from the calculated decimals to get the relative price decimals.
        // Required to do it this way vs. normalizing at the beginning since price decimals can be negative.
        /// forge-lint: disable-next-line(unsafe-typecast)
        return decimals - int8(_oracleDecimals);
    }

    // ========== ADMIN FUNCTIONS ========== //

    /// @notice Reverts if the caller does not have the admin or em_manager role
    function _onlyAdminOrEmManagerRole() internal view {
        if (!_isAdmin(msg.sender) && !ROLES.hasRole(msg.sender, ROLE_EM_MANAGER))
            revert NotAuthorised();
    }

    modifier onlyAdminOrEmManagerRole() {
        _onlyAdminOrEmManagerRole();
        _;
    }

    /// @inheritdoc PolicyEnabler
    /// @dev        This function performs the following:
    ///             - Sets the shutdown timestamp
    ///             - Closes the active bond market (if it is active)
    ///             - Disables the convertible deposit auction
    function _disable(bytes calldata) internal override {
        // The emissions schedule uses 48-bit chain timestamps.
        // forge-lint: disable-next-line(unsafe-typecast)
        shutdownTimestamp = uint48(block.timestamp);

        // Shutdown the bond market, if it is active
        if (bondAuctioneer.isLive(activeMarketId)) {
            bondAuctioneer.closeMarket(activeMarketId);
        }

        // Disable the convertible deposit auction by setting target to 0
        cdAuctioneer.setAuctionParameters(0, 0, 0);
    }

    /// @notice Restart the emission manager
    /// @dev    This function reverts if:
    ///         - The caller does not have the admin role
    ///         - The restart timeframe has passed since shutdown
    function restart() external onlyAdminRole {
        // Restart can be activated only within the specified timeframe since shutdown
        // Outside of this span of time, admin must reinitialize
        // Compare chain time with the shutdown deadline stored in 48 bits.
        // forge-lint: disable-next-line(block-timestamp,unsafe-typecast)
        if (uint48(block.timestamp) >= shutdownTimestamp + restartTimeframe)
            revert RestartTimeframePassed();

        isEnabled = true;
        emit Enabled();
    }

    /// @notice Rescue any ERC20 token sent to this contract and send it to the TRSRY
    /// @dev This function is restricted to the ADMIN role
    /// @param token_ The address of the ERC20 token to rescue
    function rescue(address token_) external onlyAdminRole {
        ERC20 token = ERC20(token_);
        token.safeTransfer(address(TRSRY), token.balanceOf(address(this)));
    }

    /// @notice Set the base emissions rate
    /// @dev    This function reverts if:
    ///         - The caller does not have the admin or em_manager role
    ///         - There is an underflow or overflow on adjustments
    ///
    /// @param  changeBy_       uint256 added or subtracted from baseEmissionRate
    /// @param  forNumBeats_    uint256 number of times to change baseEmissionRate by changeBy_
    /// @param  add             bool determining addition or subtraction to baseEmissionRate
    function changeBaseRate(
        uint256 changeBy_,
        uint48 forNumBeats_,
        bool add
    ) external onlyAdminOrEmManagerRole {
        // Prevent underflow on negative adjustments
        if (!add && (changeBy_ * forNumBeats_ > baseEmissionRate))
            revert InvalidParam("changeBy * forNumBeats");

        // Prevent overflow on positive adjustments
        if (add && (type(uint256).max - changeBy_ * forNumBeats_ < baseEmissionRate))
            revert InvalidParam("changeBy * forNumBeats");

        rateChange = BaseRateChange({changeBy: changeBy_, daysLeft: forNumBeats_, addition: add});

        emit BaseRateChanged(changeBy_, forNumBeats_, add);
    }

    /// @notice Set the minimum premium for emissions
    /// @dev    This function reverts if:
    ///         - The caller does not have the admin or em_manager role
    ///         - newMinimumPremium_ is 0
    ///
    /// @param  newMinimumPremium_  The new minimum premium, in terms of ONE_HUNDRED_PERCENT
    function setMinimumPremium(uint256 newMinimumPremium_) external onlyAdminOrEmManagerRole {
        if (newMinimumPremium_ == 0) revert InvalidParam("newMinimumPremium");

        minimumPremium = newMinimumPremium_;

        emit MinimumPremiumChanged(newMinimumPremium_);
    }

    /// @notice Set the new bond vesting period in seconds
    /// @dev    This function reverts if:
    ///         - The caller does not have the admin role
    ///         - newVestingPeriod_ is more than 31536000 (1 year in seconds)
    ///
    /// @param newVestingPeriod_ uint48
    function setVestingPeriod(uint48 newVestingPeriod_) external onlyAdminRole {
        // Verify that the vesting period isn't more than a year
        // This check helps ensure a timestamp isn't input instead of a duration
        if (newVestingPeriod_ > uint48(31536000)) revert InvalidParam("newVestingPeriod");
        vestingPeriod = newVestingPeriod_;

        emit VestingPeriodChanged(newVestingPeriod_);
    }

    /// @notice Allow governance to adjust backing price if deviated from reality
    /// @dev    This function reverts if:
    ///         - The caller does not have the admin role
    ///         - newBacking is 0
    ///         - newBacking is less than 90% of current backing (to prevent large sudden drops)
    ///
    ///         Note: if adjustment is more than 33% down, contract should be redeployed
    ///
    /// @param  newBacking  to adjust to
    /// TODO maybe put in a timespan arg so it can be smoothed over time if desirable
    function setBacking(uint256 newBacking) external onlyAdminRole {
        // Backing cannot be reduced by more than 10% at a time
        if (newBacking == 0 || newBacking < (backing * 9) / 10) revert InvalidParam("newBacking");
        backing = newBacking;

        emit BackingChanged(newBacking);
    }

    /// @notice Allow governance to adjust the timeframe for restart after shutdown
    /// @dev    This function reverts if:
    ///         - The caller does not have the admin role
    ///         - newTimeframe is 0
    ///
    /// @param  newTimeframe    to adjust it to
    function setRestartTimeframe(uint48 newTimeframe) external onlyAdminRole {
        // Restart timeframe must be greater than 0
        if (newTimeframe == 0) revert InvalidParam("newRestartTimeframe");

        restartTimeframe = newTimeframe;

        emit RestartTimeframeChanged(newTimeframe);
    }

    /// @notice allow governance to set the bond contracts used by the emission manager
    /// @dev    This function reverts if:
    ///         - The caller does not have the admin role
    ///         - bondAuctioneer_ is the zero address
    ///         - teller_ is the zero address
    ///
    /// @param  bondAuctioneer_ address of the bond auctioneer contract
    /// @param  teller_         address of the bond teller contract
    function setBondContracts(address bondAuctioneer_, address teller_) external onlyAdminRole {
        // Bond contracts cannot be set to the zero address
        if (bondAuctioneer_ == address(0)) revert InvalidParam("bondAuctioneer");
        if (teller_ == address(0)) revert InvalidParam("teller");

        bondAuctioneer = IBondSDA(bondAuctioneer_);
        teller = teller_;

        emit BondContractsSet(bondAuctioneer_, teller_);
    }

    /// @notice Allow governance to set the CD contract used by the emission manager
    /// @dev    This function reverts if:
    ///         - The caller does not have the admin role
    ///         - cdAuctioneer_ is the zero address
    ///         - The deposit asset of the CDAuctioneer is not the same as the reserve asset in this contract
    ///
    /// @param  cdAuctioneer_   address of the cd auctioneer contract
    function setCDAuctionContract(address cdAuctioneer_) external onlyAdminRole {
        // Auction contract cannot be set to the zero address
        if (cdAuctioneer_ == address(0)) revert InvalidParam("zero address");
        // Validate that the CDAuctioneer is configured for the reserve asset
        if (
            address(IConvertibleDepositAuctioneer(cdAuctioneer_).getDepositAsset()) !=
            address(reserve)
        ) revert InvalidParam("different asset");

        cdAuctioneer = IConvertibleDepositAuctioneer(cdAuctioneer_);

        emit ConvertibleDepositAuctioneerSet(cdAuctioneer_);
    }

    /// @notice Allow governance to set the CD tick size
    /// @dev    This function reverts if:
    ///         - The caller does not have the admin or em_manager role
    ///         - newTickSize_ is 0
    ///
    /// @param  newTickSize_    as a fixed amount in OHM decimals (9)
    function setTickSize(uint256 newTickSize_) external onlyAdminOrEmManagerRole {
        if (newTickSize_ == 0) revert InvalidParam("Tick Size");
        tickSize = newTickSize_;

        emit TickSizeChanged(newTickSize_);
    }

    /// @notice Allow governance to set the CD minimum price scalar
    /// @dev    This function reverts if:
    ///         - The caller does not have the admin or em_manager role
    ///         - newScalar is less than ONE_HUNDRED_PERCENT (100% in 18 decimals)
    ///
    /// @param  newScalar   as a percentage in 18 decimals
    function setMinPriceScalar(uint256 newScalar) external onlyAdminOrEmManagerRole {
        if (newScalar < ONE_HUNDRED_PERCENT) revert InvalidParam("Min Price Scalar");
        minPriceScalar = newScalar;

        emit MinPriceScalarChanged(newScalar);
    }

    /// @notice Allow governance to set the bond market capacity scalar, which acts as a multiplier for the bond market capacity
    /// @dev    This function reverts if:
    ///         - The caller does not have the admin or em_manager role
    ///         - newScalar is greater than MAX_BOND_MARKET_CAPACITY_SCALAR (200%)
    ///
    /// @param  newScalar   as a percentage in 18 decimals
    function setBondMarketCapacityScalar(uint256 newScalar) external onlyAdminOrEmManagerRole {
        if (newScalar > MAX_BOND_MARKET_CAPACITY_SCALAR)
            revert InvalidParam("Bond Market Capacity Scalar");

        bondMarketCapacityScalar = newScalar;
        emit BondMarketCapacityScalarChanged(newScalar);
    }

    // =========- VIEW FUNCTIONS ========== //

    /// @notice return reserves, measured as clearinghouse receivables and sReserve balances, in reserve denomination
    function getReserves() public view returns (uint256 reserves) {
        uint256 chCount = CHREG.registryCount();
        for (uint256 i; i < chCount; i++) {
            // Include each registered clearinghouse's receivables and reserve balance.
            // forge-lint: disable-next-line(calls-loop)
            reserves += IGenericClearinghouse(CHREG.registry(i)).principalReceivables();
            // forge-lint: disable-next-line(calls-loop)
            uint256 bal = sReserve.balanceOf(CHREG.registry(i));
            // forge-lint: disable-next-line(calls-loop)
            if (bal > 0) reserves += sReserve.previewRedeem(bal);
        }

        reserves += sReserve.previewRedeem(sReserve.balanceOf(address(TRSRY)));
    }

    /// @notice return supply, measured as supply of gOHM in OHM denomination
    function getSupply() public view returns (uint256 supply) {
        return (gohm.totalSupply() * gohm.index()) / _DECIMAL_RADIX ** _gohmDecimals;
    }

    /// @notice return the current premium as a percentage where 1e18 is 100%
    function getPremium() public view returns (uint256) {
        uint256 price = PRICE.getLastPrice();
        uint256 pbr = (price * _DECIMAL_RADIX ** _reserveDecimals) / backing;
        return pbr > ONE_HUNDRED_PERCENT ? pbr - ONE_HUNDRED_PERCENT : 0;
    }

    /// @notice return the next sale amount, premium, emission rate, and emissions based on the current premium
    function getNextEmission()
        public
        view
        returns (uint256 premium, uint256 emissionRate, uint256 emission)
    {
        // To calculate the sale, it first computes premium (market price / backing price) - 100%
        premium = getPremium();

        // If the premium is greater than the minimum premium, it computes the emission rate and nominal emissions
        if (premium >= minimumPremium) {
            emissionRate =
                (baseEmissionRate * (ONE_HUNDRED_PERCENT + premium)) /
                (ONE_HUNDRED_PERCENT + minimumPremium); // in OHM scale
            // Calculate emissions from the same rounded rate returned by the quote.
            // forge-lint: disable-next-line(divide-before-multiply)
            emission = (getSupply() * emissionRate) / _DECIMAL_RADIX ** _ohmDecimals; // OHM Scale * OHM Scale / OHM Scale = OHM Scale
        }
    }

    /// @notice Get the auction tick size for a given target
    /// @dev    Returns the standard tick size if the target emission is at least the standard tick size.
    ///         Otherwise, 0 is returned to indicate that the auction should be disabled.
    ///
    /// @param  target size of day's CD auction
    /// @return size of tick
    function getSizeFor(uint256 target) public view returns (uint256 size) {
        if (target < tickSize) return 0;

        return tickSize;
    }

    /// @notice Get CD auction minimum price for a given price input
    /// @dev    Expects `price` to already be expressed in the reserve asset's decimal scale.
    ///         This function does not adjust/convert decimal scales.
    ///
    /// @param  price Price of OHM in reserve token terms, scaled to the reserve asset's decimals
    function getMinPriceFor(uint256 price) public view returns (uint256) {
        // Round in favour of the protocol
        return price.mulDivUp(minPriceScalar, ONE_HUNDRED_PERCENT);
    }

    /// @notice Returns the current price from the PRICE module
    ///
    /// @return currentPrice with decimal scale of the reserve asset
    function _getCurrentPrice() internal view returns (uint256) {
        // Get from PRICE
        uint256 currentPrice = PRICE.getCurrentPrice();

        // Change the decimal scale to be the reserve asset's
        return
            currentPrice.mulDiv(
                _DECIMAL_RADIX ** _reserveDecimals,
                _DECIMAL_RADIX ** _oracleDecimals
            );
    }

    // ========== BOND MARKET CREATION ========== //

    /// @notice Creates a bond market
    /// @dev    Notes:
    ///         - If there is no pending capacity, no bond market will be created
    ///
    ///         This function will revert if:
    ///         - The caller is not this contract, or an address with the admin/manager role
    ///         - The contract is disabled
    ///         - The bond market cannot be created
    function createPendingBondMarket() external onlyEnabled {
        // Validate that the caller is this contract or an admin/manager
        if (msg.sender != address(this) && !_isManager(msg.sender) && !_isAdmin(msg.sender))
            revert NotAuthorised();

        // If there is no pending capacity, skip
        if (bondMarketPendingCapacity == 0) return;

        // Create the market
        // The installed MINTR updates the allowance and emits an event without an external callback.
        // forge-lint: disable-next-line(reentrancy-no-eth)
        MINTR.increaseMintApproval(address(this), bondMarketPendingCapacity);
        _createMarket(bondMarketPendingCapacity);

        // Set the pending capacity to 0
        // This prevents the bond market from being created again
        bondMarketPendingCapacity = 0;
    }

    // ========== ERC165 ========== //

    function supportsInterface(
        bytes4 interfaceId
    ) public view virtual override(PolicyEnabler, IPeriodicTask) returns (bool) {
        return
            interfaceId == bytes4(0x01ffc9a7) || // ERC-165
            interfaceId == type(IPeriodicTask).interfaceId ||
            interfaceId == type(IEmissionManager).interfaceId ||
            super.supportsInterface(interfaceId);
    }
}
/// forge-lint: disable-end(mixed-case-function, mixed-case-variable, screaming-snake-case-immutable)
