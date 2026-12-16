// SPDX-FileCopyrightText: Olympus Association
// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IBondAggregator} from "src/interfaces/IBondAggregator.sol";
import {IBondAuctioneer} from "src/interfaces/IBondAuctioneer.sol";
import {IERC20} from "src/interfaces/IERC20.sol";
import {IERC4626} from "src/interfaces/IERC4626.sol";
import {IPRICEv2} from "src/modules/PRICE/IPRICE.v2.sol";

// Libraries
import {console2} from "@forge-std-1.16.2/console2.sol";
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {FullMath} from "src/libraries/FullMath.sol";

// Contracts
import {Ownable} from "@openzeppelin-5.7.0/access/Ownable.sol";
import {ERC20} from "@solmate-6.2.0/tokens/ERC20.sol";
import {Kernel, toKeycode} from "src/Kernel.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Registers DAO-owned auctioneers, manages reserve bond markets and stakes proceeds.
contract ReserveBondMarketBatch is MultipleActionBatchScript {
    /// @notice Thrown when the batch owner is not the DAO Safe.
    error ReserveBondMarketBatch_DaoRequired();
    /// @notice Thrown when the market parameters are invalid.
    error ReserveBondMarketBatch_InvalidMarketArgs();
    /// @notice Thrown when the launch spot price is below the configured threshold.
    ///
    /// @param spot    Quote tokens per OHM in PRICE units
    /// @param minimum Minimum launch spot price in PRICE units
    error ReserveBondMarketBatch_SpotBelowMinimum(uint256 spot, uint256 minimum);
    /// @notice Thrown when the opening price in USD is below the reviewed backing.
    ///
    /// @param spotUsd    Opening USD price per OHM in PRICE units
    /// @param backingUsd USD backing per OHM in PRICE units
    error ReserveBondMarketBatch_SpotBelowBacking(uint256 spotUsd, uint256 backingUsd);
    /// @notice Thrown when the discounted floor in USD is below the reviewed backing.
    ///
    /// @param floorUsd   Floor USD price per OHM in PRICE units
    /// @param backingUsd USD backing per OHM in PRICE units
    error ReserveBondMarketBatch_FloorBelowBacking(uint256 floorUsd, uint256 backingUsd);
    /// @notice Thrown when the DAO Safe cannot fund the configured payout capacity.
    ///
    /// @param available OHM held by the Safe in OHM base units
    /// @param capacity  Requested payout capacity in OHM base units
    error ReserveBondMarketBatch_InsufficientOhm(uint256 available, uint256 capacity);
    /// @notice Thrown when the DAO Safe has an existing OHM allowance for the Teller.
    ///
    /// @param allowance Existing allowance in OHM base units
    error ReserveBondMarketBatch_TellerAllowanceExists(uint256 allowance);
    /// @notice Thrown when another live DAO-funded market shares the Teller allowance.
    ///
    /// @param marketId Conflicting market ID
    error ReserveBondMarketBatch_OtherFundedMarket(uint256 marketId);
    /// @notice Thrown when a market does not match the expected owner, funding or token pair.
    ///
    /// @param marketId ID of the market being closed
    error ReserveBondMarketBatch_InvalidMarket(uint256 marketId);
    /// @notice Thrown when the stake amount, vault asset or expected shares are invalid.
    error ReserveBondMarketBatch_InvalidStake();
    /// @notice Thrown when the batch would make multiple changes to the shared Teller allowance.
    error ReserveBondMarketBatch_MultipleTellerAllowanceChanges();
    /// @notice Thrown when reviewed Bond contracts have incorrect ownership or auctioneer wiring.
    error ReserveBondMarketBatch_InvalidBondStack();
    /// @notice Fixed-term SDA V1.2 market parameters in ABI order.
    struct MarketParams {
        ERC20 payoutToken;
        ERC20 quoteToken;
        address callbackAddr;
        bool capacityInQuote;
        uint256 capacity;
        uint256 formattedInitialPrice;
        uint256 formattedMinimumPrice;
        uint32 debtBuffer;
        uint48 vesting;
        uint48 start;
        uint32 duration;
        uint32 depositInterval;
        int8 scaleAdjustment;
    }

    uint256 internal constant _BASIS_POINTS = 10_000;
    uint256 internal constant _BOND_PRICE_SCALE = 1e36;

    bool internal _queuedTellerAllowanceChange;

    /// @inheritdoc MultipleActionBatchScript
    function _buildActions() internal override {
        if (_owner != _envAddressNotZero("olympus.multisig.dao"))
            revert ReserveBondMarketBatch_DaoRequired();
        console2.log("Reserve bond DAO Safe:", _owner);
        _buildNamedActions(_buildAction);
    }

    /// @notice Dispatch a named reserve bond action.
    /// @dev Reverts for unsupported action names.
    ///
    /// @param action_ Action name
    /// @param path_   Indexed JSON action path relative to args
    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        if (action == keccak256("registerAuctioneer")) {
            _queueRegisterAuctioneer(path_);
        } else if (action == keccak256("launchMarket")) {
            _queueLaunchMarket(path_);
        } else if (action == keccak256("closeMarket")) {
            _queueCloseMarket(path_);
        } else if (action == keccak256("stakeProceeds")) {
            _queueStakeProceeds(path_);
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    /// @notice Queue registration of the reviewed fixed-term auctioneer.
    /// @dev Reverts if the reviewed contracts are missing, the Safe does not own them, or the
    /// @dev auctioneer is wired to different contracts. The Aggregator rejects duplicates.
    ///
    /// @param path_ Indexed JSON action path relative to args
    function _queueRegisterAuctioneer(string memory path_) internal {
        address aggregator = _readActionAddress(path_, "aggregator");
        IBondAuctioneer auctioneer = IBondAuctioneer(_readActionAddress(path_, "auctioneer"));
        address teller = _readActionAddress(path_, "teller");
        if (
            aggregator.code.length == 0 ||
            address(auctioneer).code.length == 0 ||
            teller.code.length == 0 ||
            Ownable(aggregator).owner() != _owner ||
            Ownable(address(auctioneer)).owner() != _owner ||
            Ownable(teller).owner() != _owner ||
            address(auctioneer.getAggregator()) != aggregator ||
            address(auctioneer.getTeller()) != teller
        ) revert ReserveBondMarketBatch_InvalidBondStack();

        console2.log("Queueing DAO-owned auctioneer registration:", address(auctioneer));
        addToBatch(aggregator, abi.encodeCall(IBondAggregator.registerAuctioneer, (auctioneer)));
    }

    /// @notice Record that the batch will modify the shared OHM Teller allowance.
    /// @dev Reverts if the batch already contains an allowance change.
    function _queueTellerAllowanceChange() internal {
        // Allowance and live-market checks use the state before batch execution.
        if (_queuedTellerAllowanceChange)
            revert ReserveBondMarketBatch_MultipleTellerAllowanceChanges();
        _queuedTellerAllowanceChange = true;
    }

    /// @notice Queue market creation and a finite OHM payout allowance.
    /// @dev Reverts for invalid parameters, insufficient OHM, or a conflicting Teller allowance or market.
    ///
    /// @param path_ Indexed JSON action path relative to args
    function _queueLaunchMarket(string memory path_) internal {
        _queueTellerAllowanceChange();
        IBondAuctioneer auctioneer = IBondAuctioneer(_readActionAddress(path_, "auctioneer"));
        MarketParams memory market = _readMarketParams(path_);
        address teller = address(auctioneer.getTeller());
        console2.log("Auctioneer:", address(auctioneer));
        console2.log("Teller:", teller);
        uint256 balance = market.payoutToken.balanceOf(_owner);
        console2.log("Safe OHM balance (base units):", balance);
        if (balance < market.capacity)
            revert ReserveBondMarketBatch_InsufficientOhm(balance, market.capacity);
        uint256 allowance = market.payoutToken.allowance(_owner, teller);
        console2.log("Existing OHM Teller allowance (base units):", allowance);
        if (allowance != 0) revert ReserveBondMarketBatch_TellerAllowanceExists(allowance);
        _requireNoOtherFundedMarket(auctioneer, teller, market.payoutToken, type(uint256).max);

        console2.log("Queueing SDA V1.2 market creation with immediate start");
        // createMarket(bytes) is shared by SDA versions. Simulation rejects auctioneers
        // that cannot decode or use this payload. The deployment verifies the exact V1.2 build.
        addToBatch(
            address(auctioneer),
            abi.encodeCall(IBondAuctioneer.createMarket, (abi.encode(market)))
        );
        console2.log("Queueing OHM Teller approval (base units):", market.capacity);
        addToBatch(
            address(market.payoutToken),
            abi.encodeCall(IERC20.approve, (teller, market.capacity))
        );
    }

    /// @notice Read market arguments and calculate prices using the selected quote token.
    /// @dev Reverts for invalid parameters, unavailable prices or a launch price below the threshold or backing.
    /// @dev Also reverts when the discounted floor is below backing.
    ///
    /// @param  path_ Indexed JSON action path relative to args
    /// @return market Validated fixed-term SDA V1.2 market parameters
    function _readMarketParams(
        string memory path_
    ) internal view returns (MarketParams memory market) {
        market.payoutToken = ERC20(_envAddressNotZero("olympus.legacy.OHM"));
        market.quoteToken = ERC20(_readActionAddress(path_, "quoteToken"));
        console2.log("Payout token (OHM):", address(market.payoutToken));
        market.capacity = _readActionUint256(path_, "capacityOhm");
        market.vesting = SafeCast.toUint48(_readActionUint256(path_, "vestingSeconds"));
        market.debtBuffer = SafeCast.toUint32(_readActionUint256(path_, "debtBuffer"));
        market.depositInterval = SafeCast.toUint32(
            _readActionUint256(path_, "depositIntervalSeconds")
        );
        uint256 minimumSpot = _readActionUint256(path_, "minLaunchSpotQuotePerOhm");
        uint256 backingUsd = _readActionUint256(path_, "backingUsdPerOhm");
        uint256 discountBps = _readActionUint256(path_, "maxDiscountBps");
        market.duration = SafeCast.toUint32(_readActionUint256(path_, "marketDurationSeconds"));
        if (
            address(market.quoteToken) == address(market.payoutToken) ||
            market.capacity == 0 ||
            market.vesting == 0 ||
            minimumSpot == 0 ||
            backingUsd == 0 ||
            discountBps >= _BASIS_POINTS ||
            market.depositInterval == 0 ||
            market.depositInterval > market.duration
        ) revert ReserveBondMarketBatch_InvalidMarketArgs();
        // The stock SDA takes an absolute conclusion and computes the sale window at execution.

        Kernel kernel = Kernel(_envAddressNotZero("olympus.Kernel"));
        IPRICEv2 price = IPRICEv2(address(kernel.getModuleForKeycode(toKeycode("PRICE"))));
        console2.log("PRICE module:", address(price));
        uint256 spot = price.getPriceIn(address(market.payoutToken), address(market.quoteToken));
        uint256 priceScale = 10 ** price.decimals();
        uint256 quoteUsd = price.getPrice(address(market.quoteToken));
        // Convert the opening quote from PRICE-scale quote/OHM to PRICE-scale USD/OHM.
        // Round down so the displayed and checked value cannot overstate the USD price.
        uint256 spotUsd = FullMath.mulDiv(spot, quoteUsd, priceScale);
        console2.log("Launch spot (quote/OHM, PRICE units):", spot);
        console2.log("Quote token price (USD/quote, PRICE units):", quoteUsd);
        console2.log("Launch spot (USD/OHM, PRICE units):", spotUsd);
        if (spotUsd < backingUsd)
            revert ReserveBondMarketBatch_SpotBelowBacking(spotUsd, backingUsd);
        if (spot < minimumSpot) revert ReserveBondMarketBatch_SpotBelowMinimum(spot, minimumSpot);

        // The SDA scale is 10^(36 + adjustment). Offset the token decimal difference so that
        // the encoded quote-per-OHM price always has 36 decimals, compared with PRICE's scale.
        market.scaleAdjustment = SafeCast.toInt8(
            int256(uint256(market.payoutToken.decimals())) -
                int256(uint256(market.quoteToken.decimals()))
        );
        market.formattedInitialPrice = FullMath.mulDiv(spot, _BOND_PRICE_SCALE, priceScale);
        // Round up so the effective floor never permits more than the configured discount.
        market.formattedMinimumPrice = FullMath.mulDivUp(
            market.formattedInitialPrice,
            _BASIS_POINTS - discountBps,
            _BASIS_POINTS
        );
        // The floor is scaled to 36 decimals; the quote token's USD price uses PRICE decimals.
        // Divide by the 36-decimal scale to obtain USD/OHM in PRICE units, rounding down.
        uint256 floorUsd = FullMath.mulDiv(
            market.formattedMinimumPrice,
            quoteUsd,
            _BOND_PRICE_SCALE
        );
        console2.log("SDA opening price (36 decimals):", market.formattedInitialPrice);
        console2.log("SDA floor (36 decimals):", market.formattedMinimumPrice);
        console2.log(
            "SDA floor (quote/OHM, PRICE units, rounded down):",
            FullMath.mulDiv(market.formattedMinimumPrice, priceScale, _BOND_PRICE_SCALE)
        );
        console2.log("SDA floor (USD/OHM, PRICE units):", floorUsd);
        if (floorUsd < backingUsd)
            revert ReserveBondMarketBatch_FloorBelowBacking(floorUsd, backingUsd);
        console2.log("Opening price and floor satisfy backing and launch threshold");
    }

    /// @notice Queue market closure and optional revocation of the unused OHM allowance.
    /// @dev Reverts if the market does not match the expected DAO-funded reserve market.
    /// @dev Revocation also reverts if another live DAO-funded market shares the allowance.
    ///
    /// @param path_ Indexed JSON action path relative to args
    function _queueCloseMarket(string memory path_) internal {
        uint256 marketId = _readActionUint256(path_, "marketId");
        address quoteToken = _readActionAddress(path_, "quoteToken");
        bool revokeAllowance = _readActionBool(path_, "revokeUnusedAllowance");
        IBondAuctioneer auctioneer = IBondAuctioneer(_readActionAddress(path_, "auctioneer"));
        console2.log("Auctioneer:", address(auctioneer));
        // Vesting and max payout are not needed to identify the market.
        // forge-lint: disable-start(unused-return)
        (address owner, address callback, ERC20 payout, ERC20 quote, , ) = auctioneer
            .getMarketInfoForPurchase(marketId);
        // forge-lint: disable-end(unused-return)
        console2.log("Market owner:", owner);
        console2.log("Market callback:", callback);
        console2.log("Market payout token:", address(payout));
        console2.log("Market quote token:", address(quote));
        // The expected quote token identifies the market independently of the OHM allowance.
        if (
            owner != _owner ||
            callback != address(0) ||
            address(payout) != _envAddressNotZero("olympus.legacy.OHM") ||
            address(quote) != quoteToken ||
            address(quote) == address(payout)
        ) revert ReserveBondMarketBatch_InvalidMarket(marketId);
        if (revokeAllowance) {
            _queueTellerAllowanceChange();
            address teller = address(auctioneer.getTeller());
            _requireNoOtherFundedMarket(auctioneer, teller, payout, marketId);
            console2.log("Queueing OHM allowance revocation for Teller:", teller);
            addToBatch(address(payout), abi.encodeCall(IERC20.approve, (teller, 0)));
        } else {
            console2.log("Keeping existing Teller allowance");
        }
        console2.log("Queueing market closure:", marketId);
        addToBatch(address(auctioneer), abi.encodeCall(IBondAuctioneer.closeMarket, (marketId)));
    }

    /// @notice Check that another live DAO-funded OHM payout market does not share the Teller.
    /// @dev Reverts for a conflicting market. Callback-funded markets do not use this allowance.
    ///
    /// @param auctioneer_ Fixed-term auctioneer used to find the aggregator
    /// @param teller_     Teller whose allowance will change
    /// @param ohm_        OHM payout token
    /// @param exceptMarket_ Market ID to exclude from the check
    function _requireNoOtherFundedMarket(
        IBondAuctioneer auctioneer_,
        address teller_,
        ERC20 ohm_,
        uint256 exceptMarket_
    ) internal view {
        IBondAggregator aggregator = auctioneer_.getAggregator();
        uint256[] memory markets = aggregator.liveMarketsFor(address(ohm_), true);
        console2.log("Live OHM payout markets to check:", markets.length);
        // A Teller's ERC-20 allowance is shared by every market it services, across quote assets.
        // forge-lint: disable-next-item(calls-loop,require-revert-in-loop)
        for (uint256 i; i < markets.length; ++i) {
            uint256 id = markets[i];
            if (id == exceptMarket_) continue;
            IBondAuctioneer other = aggregator.getAuctioneer(id);
            if (address(other.getTeller()) != teller_) continue;
            // Callback-funded markets do not use the Safe's Teller allowance.
            // forge-lint: disable-next-line(unused-return)
            (address owner, address callback, , , , ) = other.getMarketInfoForPurchase(id);
            if (owner == _owner && callback == address(0))
                revert ReserveBondMarketBatch_OtherFundedMarket(id);
        }
    }

    /// @notice Queue approval and deposit of the selected quote token into an ERC-4626 vault.
    /// @dev Reverts for a zero amount, mismatched vault asset or zero previewed shares.
    /// @dev The shares are issued directly to the selected recipient.
    ///
    /// @param path_ Indexed JSON action path relative to args
    function _queueStakeProceeds(string memory path_) internal {
        uint256 amount = _readActionUint256(path_, "amount");
        address quoteToken = _readActionAddress(path_, "quoteToken");
        IERC4626 vault = IERC4626(_readActionAddress(path_, "stakingContract"));
        address recipient = _readActionAddress(path_, "recipient");
        if (amount == 0 || vault.asset() != quoteToken)
            revert ReserveBondMarketBatch_InvalidStake();
        uint256 shares = vault.previewDeposit(amount);
        if (shares == 0) revert ReserveBondMarketBatch_InvalidStake();
        console2.log("Expected vault shares (base units):", shares);
        console2.log("Queueing quote token approval and deposit (base units):", amount);
        addToBatch(quoteToken, abi.encodeCall(IERC20.approve, (address(vault), amount)));
        addToBatch(address(vault), abi.encodeCall(IERC4626.deposit, (amount, recipient)));
    }
}
