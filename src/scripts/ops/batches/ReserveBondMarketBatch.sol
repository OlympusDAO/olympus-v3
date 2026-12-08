// SPDX-FileCopyrightText: Olympus Association
// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IBondAggregator} from "src/interfaces/IBondAggregator.sol";
import {IBondAuctioneer} from "src/interfaces/IBondAuctioneer.sol";
import {IBondSDA} from "src/interfaces/IBondSDA.sol";
import {IERC20} from "src/interfaces/IERC20.sol";
import {IERC4626} from "src/interfaces/IERC4626.sol";
import {IPRICEv2} from "src/modules/PRICE/IPRICE.v2.sol";

// Libraries
import {console2} from "@forge-std-1.16.2/console2.sol";
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";
import {FullMath} from "src/libraries/FullMath.sol";

// Contracts
import {ERC20} from "@solmate-6.2.0/tokens/ERC20.sol";
import {Kernel, toKeycode} from "src/Kernel.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

/// @notice Opens and closes a DAO-funded USDe reserve bond market and stakes the proceeds.
contract ReserveBondMarketBatch is MultipleActionBatchScript {
    error ReserveBondMarketBatch_DaoRequired();
    error ReserveBondMarketBatch_InvalidMarketArgs();
    error ReserveBondMarketBatch_SpotBelowMinimum(uint256 spot, uint256 minimum);
    error ReserveBondMarketBatch_SpotBelowBacking(uint256 spotUsd, uint256 backingUsd);
    error ReserveBondMarketBatch_FloorBelowBacking(uint256 floorUsd, uint256 backingUsd);
    error ReserveBondMarketBatch_InsufficientOhm(uint256 available, uint256 capacity);
    error ReserveBondMarketBatch_TellerAllowanceExists(uint256 allowance);
    error ReserveBondMarketBatch_OtherFundedMarket(uint256 marketId);
    error ReserveBondMarketBatch_InvalidMarket(uint256 marketId);
    error ReserveBondMarketBatch_InvalidStake();
    error ReserveBondMarketBatch_MultipleTellerAllowanceChanges();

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

    function _buildAction(string memory action_, string memory path_) internal {
        bytes32 action = keccak256(bytes(action_));
        if (action == keccak256("launchMarket")) {
            _queueLaunchMarket(path_);
        } else if (action == keccak256("closeMarket")) {
            _queueCloseMarket(path_);
        } else if (action == keccak256("stakeProceeds")) {
            _queueStakeProceeds(path_);
        } else {
            revert MultipleActionBatchScript_UnsupportedAction(action_);
        }
    }

    function _queueTellerAllowanceChange() internal {
        // Allowance and live-market checks use the state before batch execution.
        if (_queuedTellerAllowanceChange)
            revert ReserveBondMarketBatch_MultipleTellerAllowanceChanges();
        _queuedTellerAllowanceChange = true;
    }

    function _queueLaunchMarket(string memory path_) internal {
        _queueTellerAllowanceChange();
        IBondSDA.MarketParams memory market = _readMarketParams(path_);
        IBondSDA auctioneer = _auctioneer();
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

        console2.log("Queueing reserve bond market creation");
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

    function _readMarketParams(
        string memory path_
    ) internal view returns (IBondSDA.MarketParams memory market) {
        market.payoutToken = ERC20(_envAddressNotZero("olympus.legacy.OHM"));
        market.quoteToken = ERC20(_envAddressNotZero("external.tokens.USDe"));
        console2.log("Payout token (OHM):", address(market.payoutToken));
        console2.log("Quote token (USDe):", address(market.quoteToken));
        market.capacity = _readActionUint256(path_, "capacityOhm");
        market.vesting = SafeCast.toUint48(_readActionUint256(path_, "vestingSeconds"));
        market.debtBuffer = SafeCast.toUint32(_readActionUint256(path_, "debtBuffer"));
        market.depositInterval = SafeCast.toUint32(
            _readActionUint256(path_, "depositIntervalSeconds")
        );
        uint256 minimumSpot = _readActionUint256(path_, "minLaunchSpotUsdePerOhm");
        uint256 backingUsd = _readActionUint256(path_, "backingUsdPerOhm");
        uint256 discountBps = _readActionUint256(path_, "maxDiscountBps");
        uint32 duration = SafeCast.toUint32(_readActionUint256(path_, "marketDurationSeconds"));
        if (
            market.capacity == 0 ||
            market.vesting == 0 ||
            minimumSpot == 0 ||
            backingUsd == 0 ||
            discountBps >= _BASIS_POINTS ||
            market.depositInterval == 0 ||
            market.depositInterval > duration
        ) revert ReserveBondMarketBatch_InvalidMarketArgs();
        // The stock SDA takes an absolute conclusion and computes the sale window at execution.
        market.conclusion = SafeCast.toUint48(vm.getBlockTimestamp() + duration);

        Kernel kernel = Kernel(_envAddressNotZero("olympus.Kernel"));
        IPRICEv2 price = IPRICEv2(address(kernel.getModuleForKeycode(toKeycode("PRICE"))));
        console2.log("PRICE module:", address(price));
        uint256 spot = price.getPriceIn(address(market.payoutToken), address(market.quoteToken));
        uint256 priceScale = 10 ** price.decimals();
        uint256 usdeUsd = price.getPrice(address(market.quoteToken));
        // Convert the opening quote from PRICE-scale USDe/OHM to PRICE-scale USD/OHM.
        // Round down so the displayed and checked value cannot overstate the USD price.
        uint256 spotUsd = FullMath.mulDiv(spot, usdeUsd, priceScale);
        console2.log("Launch spot (USDe/OHM, PRICE units):", spot);
        console2.log("USDe price (USD/USDe, PRICE units):", usdeUsd);
        console2.log("Launch spot (USD/OHM, PRICE units):", spotUsd);
        if (spotUsd < backingUsd)
            revert ReserveBondMarketBatch_SpotBelowBacking(spotUsd, backingUsd);
        if (spot < minimumSpot) revert ReserveBondMarketBatch_SpotBelowMinimum(spot, minimumSpot);

        // The SDA scale is 10^(36 + adjustment). Offset the token decimal difference so that
        // the encoded USDe-per-OHM price always has 36 decimals, compared with PRICE's scale.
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
        // The floor is scaled to 36 decimals; USDe's USD price uses PRICE decimals.
        // Divide by the 36-decimal scale to obtain USD/OHM in PRICE units, rounding down.
        uint256 floorUsd = FullMath.mulDiv(
            market.formattedMinimumPrice,
            usdeUsd,
            _BOND_PRICE_SCALE
        );
        console2.log("SDA opening price (36 decimals):", market.formattedInitialPrice);
        console2.log("SDA floor (36 decimals):", market.formattedMinimumPrice);
        console2.log(
            "SDA floor (USDe/OHM, PRICE units, rounded down):",
            FullMath.mulDiv(market.formattedMinimumPrice, priceScale, _BOND_PRICE_SCALE)
        );
        console2.log("SDA floor (USD/OHM, PRICE units):", floorUsd);
        if (floorUsd < backingUsd)
            revert ReserveBondMarketBatch_FloorBelowBacking(floorUsd, backingUsd);
        console2.log("Opening price and floor satisfy backing and launch threshold");
        console2.log("Market conclusion:", market.conclusion);
    }

    function _queueCloseMarket(string memory path_) internal {
        uint256 marketId = _readActionUint256(path_, "marketId");
        bool revokeAllowance = _readActionBool(path_, "revokeUnusedAllowance");
        IBondSDA auctioneer = _auctioneer();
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
        if (
            owner != _owner ||
            callback != address(0) ||
            address(payout) != _envAddressNotZero("olympus.legacy.OHM") ||
            address(quote) != _envAddressNotZero("external.tokens.USDe")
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

    function _requireNoOtherFundedMarket(
        IBondSDA auctioneer_,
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

    function _queueStakeProceeds(string memory path_) internal {
        uint256 amount = _readActionUint256(path_, "amountUsde");
        address recipient = _readActionAddress(path_, "recipient");
        address usde = _envAddressNotZero("external.tokens.USDe");
        IERC4626 vault = IERC4626(_envAddressNotZero("external.tokens.sUSDe"));
        console2.log("USDe token:", usde);
        console2.log("sUSDe vault:", address(vault));
        if (amount == 0 || vault.asset() != usde) revert ReserveBondMarketBatch_InvalidStake();
        uint256 shares = vault.previewDeposit(amount);
        if (shares == 0) revert ReserveBondMarketBatch_InvalidStake();
        console2.log("Expected sUSDe shares (base units):", shares);
        console2.log("Queueing USDe approval and deposit (base units):", amount);
        addToBatch(usde, abi.encodeCall(IERC20.approve, (address(vault), amount)));
        addToBatch(address(vault), abi.encodeCall(IERC4626.deposit, (amount, recipient)));
    }

    function _auctioneer() internal view returns (IBondSDA) {
        return IBondSDA(_envAddressNotZero("external.bond-protocol.BondFixedTermAuctioneer"));
    }
}
