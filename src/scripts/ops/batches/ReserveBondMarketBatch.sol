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
import {BatchScriptV2} from "src/scripts/ops/lib/BatchScriptV2.sol";

/// @notice Opens and closes a DAO-funded USDe reserve bond market and stakes the proceeds.
contract ReserveBondMarketBatch is BatchScriptV2 {
    error ReserveBondMarketBatch_DaoRequired();
    error ReserveBondMarketBatch_InvalidMarketArgs();
    error ReserveBondMarketBatch_SpotBelowMinimum(uint256 spot, uint256 minimum);
    error ReserveBondMarketBatch_InsufficientOhm(uint256 available, uint256 capacity);
    error ReserveBondMarketBatch_TellerAllowanceExists(uint256 allowance);
    error ReserveBondMarketBatch_OtherFundedMarket(uint256 marketId);
    error ReserveBondMarketBatch_InvalidMarket(uint256 marketId);
    error ReserveBondMarketBatch_InvalidStake();

    uint256 internal constant _BASIS_POINTS = 10_000;
    uint256 internal constant _BOND_PRICE_SCALE = 1e36;

    modifier onlyDaoBatch(bool useDaoMS_) {
        _requireDao(useDaoMS_);
        _;
    }

    function _requireDao(bool useDaoMS_) internal pure {
        if (!useDaoMS_) revert ReserveBondMarketBatch_DaoRequired();
    }

    /// @notice Queue a fixed-term SDA and approve its OHM capacity from the DAO Safe.
    /// @dev Batch generation reverts if the current PRICE quote is below the args threshold.
    function launchMarket(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external onlyDaoBatch(useDaoMS_) setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _queueLaunchMarket();
        proposeBatch();
    }

    /// @notice Close a DAO-owned USDe reserve bond market and optionally revoke its OHM allowance.
    function closeMarket(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external onlyDaoBatch(useDaoMS_) setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _queueCloseMarket();
        proposeBatch();
    }

    /// @notice Deposit a specified amount of the Safe's USDe into sUSDe for the reviewed recipient.
    function stakeProceeds(
        bool useDaoMS_,
        string calldata argsFile_,
        string calldata ledgerDerivationPath_
    ) external onlyDaoBatch(useDaoMS_) setUp(useDaoMS_, argsFile_, ledgerDerivationPath_) {
        _queueStakeProceeds();
        proposeBatch();
    }

    function _queueLaunchMarket() internal {
        IBondSDA.MarketParams memory market = _readMarketParams();
        IBondSDA auctioneer = _auctioneer();
        address teller = address(auctioneer.getTeller());
        uint256 balance = market.payoutToken.balanceOf(_owner);
        if (balance < market.capacity)
            revert ReserveBondMarketBatch_InsufficientOhm(balance, market.capacity);
        uint256 allowance = market.payoutToken.allowance(_owner, teller);
        if (allowance != 0) revert ReserveBondMarketBatch_TellerAllowanceExists(allowance);
        _requireNoOtherFundedMarket(auctioneer, teller, market.payoutToken, type(uint256).max);

        addToBatch(
            address(auctioneer),
            abi.encodeCall(IBondAuctioneer.createMarket, (abi.encode(market)))
        );
        addToBatch(
            address(market.payoutToken),
            abi.encodeCall(IERC20.approve, (teller, market.capacity))
        );
    }

    function _readMarketParams() internal view returns (IBondSDA.MarketParams memory market) {
        string memory operation = "launchMarket";
        market.payoutToken = ERC20(_envAddressNotZero("olympus.legacy.OHM"));
        market.quoteToken = ERC20(_envAddressNotZero("external.tokens.USDe"));
        market.capacity = _readBatchArgUint256(operation, "capacityOhm");
        market.vesting = SafeCast.toUint48(_readBatchArgUint256(operation, "vestingSeconds"));
        market.debtBuffer = SafeCast.toUint32(_readBatchArgUint256(operation, "debtBuffer"));
        market.depositInterval = SafeCast.toUint32(
            _readBatchArgUint256(operation, "depositIntervalSeconds")
        );
        uint256 minimumSpot = _readBatchArgUint256(operation, "minLaunchSpotUsdePerOhm");
        uint256 discountBps = _readBatchArgUint256(operation, "maxDiscountBps");
        uint32 duration = SafeCast.toUint32(
            _readBatchArgUint256(operation, "marketDurationSeconds")
        );
        if (
            market.capacity == 0 ||
            market.vesting == 0 ||
            minimumSpot == 0 ||
            discountBps >= _BASIS_POINTS ||
            market.depositInterval == 0 ||
            market.depositInterval > duration
        ) revert ReserveBondMarketBatch_InvalidMarketArgs();
        // The stock SDA takes an absolute conclusion and computes the sale window at execution.
        market.conclusion = SafeCast.toUint48(vm.getBlockTimestamp() + duration);

        Kernel kernel = Kernel(_envAddressNotZero("olympus.Kernel"));
        IPRICEv2 price = IPRICEv2(address(kernel.getModuleForKeycode(toKeycode("PRICE"))));
        uint256 spot = price.getPriceIn(address(market.payoutToken), address(market.quoteToken));
        if (spot < minimumSpot) revert ReserveBondMarketBatch_SpotBelowMinimum(spot, minimumSpot);

        // The SDA scale is 10^(36 + adjustment). Offset the token decimal difference so that
        // the encoded USDe-per-OHM price always has 36 decimals, compared with PRICE's scale.
        market.scaleAdjustment = SafeCast.toInt8(
            int256(uint256(market.payoutToken.decimals())) -
                int256(uint256(market.quoteToken.decimals()))
        );
        market.formattedInitialPrice = FullMath.mulDiv(
            spot,
            _BOND_PRICE_SCALE,
            10 ** price.decimals()
        );
        // Round up so the effective floor never permits more than the configured discount.
        market.formattedMinimumPrice = FullMath.mulDivUp(
            market.formattedInitialPrice,
            _BASIS_POINTS - discountBps,
            _BASIS_POINTS
        );
        console2.log("Launch spot in PRICE units:", spot);
        console2.log("SDA floor in market price units:", market.formattedMinimumPrice);
        console2.log("Market conclusion:", market.conclusion);
    }

    function _queueCloseMarket() internal {
        uint256 marketId = _readBatchArgUint256("closeMarket", "marketId");
        bool revokeAllowance = _readBatchArgBool("closeMarket", "revokeUnusedAllowance");
        IBondSDA auctioneer = _auctioneer();
        // Vesting and max payout are not needed to identify the market.
        // forge-lint: disable-start(unused-return)
        (address owner, address callback, ERC20 payout, ERC20 quote, , ) = auctioneer
            .getMarketInfoForPurchase(marketId);
        // forge-lint: disable-end(unused-return)
        if (
            owner != _owner ||
            callback != address(0) ||
            address(payout) != _envAddressNotZero("olympus.legacy.OHM") ||
            address(quote) != _envAddressNotZero("external.tokens.USDe")
        ) revert ReserveBondMarketBatch_InvalidMarket(marketId);
        if (revokeAllowance) {
            address teller = address(auctioneer.getTeller());
            _requireNoOtherFundedMarket(auctioneer, teller, payout, marketId);
            addToBatch(address(payout), abi.encodeCall(IERC20.approve, (teller, 0)));
        }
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

    function _queueStakeProceeds() internal {
        string memory operation = "stakeProceeds";
        uint256 amount = _readBatchArgUint256(operation, "amountUsde");
        address recipient = _readBatchArgAddress(operation, "recipient");
        address usde = _envAddressNotZero("external.tokens.USDe");
        IERC4626 vault = IERC4626(_envAddressNotZero("external.tokens.sUSDe"));
        if (amount == 0 || recipient == address(0) || vault.asset() != usde)
            revert ReserveBondMarketBatch_InvalidStake();
        uint256 shares = vault.previewDeposit(amount);
        if (shares == 0) revert ReserveBondMarketBatch_InvalidStake();
        console2.log("Expected sUSDe shares:", shares);
        addToBatch(usde, abi.encodeCall(IERC20.approve, (address(vault), amount)));
        addToBatch(address(vault), abi.encodeCall(IERC4626.deposit, (amount, recipient)));
    }

    function _auctioneer() internal view returns (IBondSDA) {
        return IBondSDA(_envAddressNotZero("external.bond-protocol.BondFixedTermAuctioneer"));
    }
}
