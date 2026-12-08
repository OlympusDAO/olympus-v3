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
import {Bytes} from "@openzeppelin-5.7.0/utils/Bytes.sol";
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
import {Test} from "@forge-std-1.16.2/Test.sol";
import {toKeycode} from "src/Kernel.sol";
import {ReserveBondMarketBatch} from "src/scripts/ops/batches/ReserveBondMarketBatch.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";

contract ReserveBondMarketBatchHarness is ReserveBondMarketBatch {
    function build(string calldata args_) external {
        _prepare(args_);
        _buildActions();
    }

    function _prepare(string calldata args_) internal {
        // Forge stores the full env file in the script. This setup runs off-chain in production.
        vm.pauseGasMetering();
        _loadEnv("mainnet");
        vm.resumeGasMetering();
        _owner = _envAddressNotZero("olympus.multisig.dao");
        _argsFile = args_;
    }

    function actionCount() external view returns (uint256) {
        return _batchTargets.length;
    }

    function action(uint256 index_) external view returns (address, bytes memory) {
        return (_batchTargets[index_], _batchData[index_]);
    }

    function actions() external view returns (address[] memory, bytes[] memory) {
        return (_batchTargets, _batchData);
    }
}

contract ReserveBondMarketBatchTest is Test {
    // sendActions selects the DAO Safe or rejects a different owner. The fork suite
    // tests the queued calls through the DAO Safe for market creation, closure and staking.
    // Launch validates pricing, capacity, timing and shared allowance. Close validates market
    // identity and allowance revocation. Stake validates amount, recipient and vault preview.
    // The batch script has no enable toggle or persistent approval state of its own.
    address internal constant _KERNEL = 0x2286d7f9639e8158FaD1169e76d1FbC38247f54b;
    address internal constant _SAFE = 0x245cc372C84B3645Bf0Ffe6538620B04a217988B;
    address internal constant _OHM = 0x64aa3364F17a4D01c6f1751Fd97C2BD3D7e7f1D5;
    address internal constant _USDE = 0x4c9EDD5852cd905f086C759E8383e09bff1E68B3;
    address internal constant _SUSDE = 0x9D39A5DE30e57443BfF2A8307A4256c8797A3497;
    address internal constant _AUCTIONEER = 0x007F7A1cb838A872515c8ebd16bE4b14Ef43a222;
    address internal constant _AGGREGATOR = 0x007A66A2a13415DB3613C1a4dd1C942A285902d1;
    address internal constant _TELLER = 0x007F7735baF391e207E3aA380bb53c4Bd9a5Fed6;
    uint48 internal constant _BATCH_TIME = 1_800_000_000;
    uint256 internal constant _MARKET_ID = 557;

    ReserveBondMarketBatchHarness internal _batch;
    address internal _price;

    function setUp() public {
        _batch = new ReserveBondMarketBatchHarness();
        _price = makeAddr("PRICE");
        vm.warp(_BATCH_TIME);
        vm.mockCall(
            _KERNEL,
            abi.encodeWithSignature("getModuleForKeycode(bytes5)", toKeycode("PRICE")),
            abi.encode(_price)
        );
        vm.mockCall(
            _AUCTIONEER,
            abi.encodeCall(IBondAuctioneer.getTeller, ()),
            abi.encode(_TELLER)
        );
        vm.mockCall(
            _AUCTIONEER,
            abi.encodeCall(IBondAuctioneer.getAggregator, ()),
            abi.encode(_AGGREGATOR)
        );
        vm.mockCall(
            _AGGREGATOR,
            abi.encodeCall(IBondAggregator.liveMarketsFor, (_OHM, true)),
            abi.encode(new uint256[](0))
        );
        vm.mockCall(_OHM, abi.encodeCall(IERC20.balanceOf, (_SAFE)), abi.encode(2_000e9));
        vm.mockCall(_OHM, abi.encodeCall(IERC20.allowance, (_SAFE, _TELLER)), abi.encode(0));
        vm.mockCall(_OHM, abi.encodeCall(IERC20.decimals, ()), abi.encode(9));
        vm.mockCall(_USDE, abi.encodeCall(IERC20.decimals, ()), abi.encode(18));
        vm.mockCall(_price, abi.encodeCall(IPRICEv2.decimals, ()), abi.encode(18));
        _mockUsdePrice(1e18);
        vm.mockCall(_SUSDE, abi.encodeCall(IERC4626.asset, ()), abi.encode(_USDE));
    }

    function test_whenOwnerIsNotDaoMultisig_reverts(address caller_) public {
        vm.assume(
            caller_ != _SAFE && caller_ != address(0x1804c8AB1F12E6bbf3894d4083f33e07309d1f38)
        );
        vm.chainId(1);
        vm.pauseGasMetering();
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_DaoRequired.selector);
        vm.prank(caller_);
        _batch.sendActions(false, "", "");
        vm.resumeGasMetering();
    }

    function test_whenActionsAreEmpty() public {
        _batch.build(_wrapActions(""));
        assertEq(_batch.actionCount(), 0, "empty action list should queue no calls");
    }

    function test_whenActionIsUnsupported_reverts() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                MultipleActionBatchScript.MultipleActionBatchScript_UnsupportedAction.selector,
                "unknown"
            )
        );
        _batch.build(_wrapActions('{"action":"unknown"}'));
    }

    function test_whenTwoLaunchActions_reverts() public {
        _mockSpot(16e18);
        string memory launch = _launchAction(15.50e18, 500, 1 days, 7 days);
        vm.expectRevert(
            ReserveBondMarketBatch.ReserveBondMarketBatch_MultipleTellerAllowanceChanges.selector
        );
        _batch.build(_wrapActions(string.concat(launch, ",", launch)));
        assertEq(_batch.actionCount(), 0, "rejected action list should queue no calls");
    }

    function test_whenLaunchAndRevocationAreCombined_reverts(bool launchFirst_) public {
        _mockSpot(16e18);
        _mockMarket(_MARKET_ID, _SAFE, address(0), _OHM, _USDE);
        string memory launch = _launchAction(15.50e18, 500, 1 days, 7 days);
        string memory close = _closeAction(_MARKET_ID, true);
        string memory args = launchFirst_
            ? string.concat(launch, ",", close)
            : string.concat(close, ",", launch);
        vm.expectRevert(
            ReserveBondMarketBatch.ReserveBondMarketBatch_MultipleTellerAllowanceChanges.selector
        );
        _batch.build(_wrapActions(args));
        assertEq(_batch.actionCount(), 0, "rejected action list should queue no calls");
    }

    function test_whenTwoRevocationsAreCombined_reverts() public {
        _mockMarket(_MARKET_ID, _SAFE, address(0), _OHM, _USDE);
        _mockMarket(_MARKET_ID + 1, _SAFE, address(0), _OHM, _USDE);
        vm.expectRevert(
            ReserveBondMarketBatch.ReserveBondMarketBatch_MultipleTellerAllowanceChanges.selector
        );
        _batch.build(
            _wrapActions(
                string.concat(
                    _closeAction(_MARKET_ID, true),
                    ",",
                    _closeAction(_MARKET_ID + 1, true)
                )
            )
        );
        assertEq(_batch.actionCount(), 0, "rejected action list should queue no calls");
    }

    function test_whenClosingAndStakingAreCombined() public {
        _mockMarket(_MARKET_ID, _SAFE, address(0), _OHM, _USDE);
        vm.mockCall(_SUSDE, abi.encodeCall(IERC4626.previewDeposit, (1e18)), abi.encode(1e18));
        _batch.build(
            _wrapActions(
                string.concat(_closeAction(_MARKET_ID, true), ",", _stakeAction(1e18, _SAFE))
            )
        );
        assertEq(_batch.actionCount(), 4, "close and stake should queue four calls in order");
        (address target, bytes memory data) = _batch.action(0);
        assertEq(target, _OHM, "first call should target OHM");
        assertEq(data, abi.encodeCall(IERC20.approve, (_TELLER, 0)), "revoke before closing");
        (target, data) = _batch.action(1);
        assertEq(target, _AUCTIONEER, "second call should target auctioneer");
        assertEq(
            data,
            abi.encodeCall(IBondAuctioneer.closeMarket, (_MARKET_ID)),
            "close before staking"
        );
        (target, data) = _batch.action(2);
        assertEq(target, _USDE, "third call should target USDe");
        assertEq(data, abi.encodeCall(IERC20.approve, (_SUSDE, 1e18)), "approve before depositing");
        (target, data) = _batch.action(3);
        assertEq(target, _SUSDE, "last call should target the vault");
        assertEq(data, abi.encodeCall(IERC4626.deposit, (1e18, _SAFE)), "deposit last");
    }

    function test_whenSpotBelowLaunchThreshold_reverts() public {
        _mockSpot(15.50e18 - 1);
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_SpotBelowMinimum.selector,
                15.50e18 - 1,
                15.50e18
            )
        );
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        assertEq(_batch.actionCount(), 0, "rejected launch should queue no calls");
    }

    function test_whenSpotIsBelowBacking_reverts() public {
        _mockSpot(12e18 - 1);
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_SpotBelowBacking.selector,
                12e18 - 1,
                12e18
            )
        );
        _batch.build(_args(1e18, 0, 1 days, 7 days));
        assertEq(_batch.actionCount(), 0, "spot below backing should queue no calls");
    }

    function test_whenSpotEqualsBackingAndDiscountIsZero() public {
        _mockSpot(12e18);
        _batch.build(_args(1e18, 0, 1 days, 7 days));
        // 12 USDe × 100% = 12 USDe, at the 36-decimal SDA price scale.
        assertEq(_marketParams().formattedMinimumPrice, 12e36, "floor may equal backing");
    }

    function test_whenDiscountedFloorIsBelowBacking_reverts() public {
        _mockSpot(12.5e18);
        // 12.50 USD × 95% = 11.875 USD, below the 12 USD backing.
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_FloorBelowBacking.selector,
                11.875e18,
                12e18
            )
        );
        _batch.build(_args(1e18, 500, 1 days, 7 days));
        assertEq(_batch.actionCount(), 0, "floor below backing should queue no calls");
    }

    function test_whenDiscountedFloorIsOnePriceUnitBelowBacking_reverts() public {
        _mockSpot(12.5e18 - 1);
        // Multiplying by 96% and converting to PRICE units rounds down to 12e18 - 1.
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_FloorBelowBacking.selector,
                12e18 - 1,
                12e18
            )
        );
        _batch.build(_args(1e18, 400, 1 days, 7 days));
    }

    function test_whenDiscountedFloorEqualsBacking() public {
        _mockSpot(12.5e18);
        _batch.build(_args(1e18, 400, 1 days, 7 days));
        // 12.50 USD × 96% = 12 USD, at the 36-decimal SDA price scale.
        assertEq(
            _marketParams().formattedMinimumPrice,
            12e36,
            "floor may equal backing with discount"
        );
    }

    function test_whenUsdeIsBelowOneDollar_whenSpotUsdIsBelowBacking_reverts() public {
        _mockUsdePrice(0.8e18);
        _mockSpot(14e18);
        // 14 USDe/OHM × 0.80 USD/USDe = 11.20 USD/OHM.
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_SpotBelowBacking.selector,
                11.2e18,
                12e18
            )
        );
        _batch.build(_args(1e18, 0, 1 days, 7 days));
    }

    function test_whenUsdeIsBelowOneDollar_whenFloorUsdIsBelowBacking_reverts() public {
        _mockUsdePrice(0.8e18);
        _mockSpot(15e18);
        // 15 USDe/OHM × 0.80 USD/USDe × 95% = 11.40 USD/OHM.
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_FloorBelowBacking.selector,
                11.4e18,
                12e18
            )
        );
        _batch.build(_args(1e18, 500, 1 days, 7 days));
    }

    function test_whenUsdeIsAboveOneDollar_whenFloorUsdEqualsBacking() public {
        _mockUsdePrice(1.2e18);
        _mockSpot(10e18);
        _batch.build(_args(1e18, 0, 1 days, 7 days));
        // 10 USDe/OHM × 1.20 USD/USDe = 12 USD/OHM.
        assertEq(
            _marketParams().formattedMinimumPrice,
            10e36,
            "USD backing should allow lower USDe unit price"
        );
    }

    function test_whenBackingIsZero_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(_argsWithBacking(0, 500));
    }

    function test_whenBackingIsUint256Max_reverts() public {
        _mockSpot(16e18);
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_SpotBelowBacking.selector,
                16e18,
                type(uint256).max
            )
        );
        _batch.build(_argsWithBacking(type(uint256).max, 500));
    }

    function test_whenBackingIsAtOrBelowDiscountedFloor(uint256 backing_) public {
        // The floor is 16 USD × 95% = 15.20 USD at the mocked USDe price of $1.
        backing_ = bound(backing_, 1, 15.20e18);
        _mockSpot(16e18);
        _batch.build(_argsWithBacking(backing_, 500));
        assertEq(
            _marketParams().formattedMinimumPrice,
            15.20e36,
            "backing check should preserve the configured floor"
        );
    }

    function test_whenUsdeUsdPriceUnavailable_reverts() public {
        _mockSpot(16e18);
        bytes memory reason = abi.encodeWithSelector(
            IPRICEv2.PRICE_AssetNotApproved.selector,
            _USDE
        );
        vm.mockCallRevert(_price, abi.encodeWithSignature("getPrice(address)", _USDE), reason);
        vm.expectRevert(reason);
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
    }

    function test_whenPairPriceUnavailable_reverts() public {
        bytes memory reason = abi.encodeWithSelector(
            IPRICEv2.PRICE_AssetNotApproved.selector,
            _USDE
        );
        vm.mockCallRevert(
            _price,
            abi.encodeWithSignature("getPriceIn(address,address)", _OHM, _USDE),
            reason
        );
        vm.expectRevert(reason);
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        assertEq(_batch.actionCount(), 0, "unavailable pair price should queue no calls");
    }

    function test_whenSpotEqualsLaunchThreshold() public {
        _mockSpot(15.50e18);
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        IBondSDA.MarketParams memory market = _marketParams();
        // 15.50 × 95% = 14.725 USDe per OHM. The SDA price scale for this pair is 36 decimals.
        assertEq(market.formattedMinimumPrice, 14.725e36, "floor should use discount at threshold");
    }

    function test_whenSpotAboveLaunchThreshold() public {
        _mockSpot(16e18);
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        assertEq(_batch.actionCount(), 2, "launch should add creation and approval");
        IBondSDA.MarketParams memory market = _marketParams();
        assertEq(address(market.payoutToken), _OHM, "payout should be OHM");
        assertEq(address(market.quoteToken), _USDE, "quote should be USDe");
        assertEq(market.callbackAddr, address(0), "Teller should fund directly from Safe");
        assertFalse(market.capacityInQuote, "capacity should be in OHM");
        assertEq(market.capacity, 1_000e9, "capacity should match args");
        // 16 × 95% = 15.20 USDe per OHM, at the 36-decimal SDA price scale.
        assertEq(market.formattedInitialPrice, 16e36, "opening price should be launch spot");
        assertEq(market.formattedMinimumPrice, 15.20e36, "floor should be 5% below launch spot");
        assertEq(market.scaleAdjustment, -9, "scale adjustment should offset token decimals");
        assertEq(market.conclusion, _BATCH_TIME + 1 days, "conclusion should use batch time");
        assertEq(market.vesting, 7 days, "vesting should match args");
        assertEq(market.depositInterval, 4 hours, "deposit interval should match args");
        assertEq(market.debtBuffer, 100_000, "SDA debt buffer should match args");
        (address target, bytes memory data) = _batch.action(1);
        assertEq(target, _OHM, "approval target should be OHM");
        assertEq(data, abi.encodeCall(IERC20.approve, (_TELLER, 1_000e9)), "approve only capacity");
    }

    function test_whenUsingDifferentMarketArgs() public {
        _mockSpot(20e18);
        _batch.build(_args(19e18, 250, 2 days, 14 days));
        IBondSDA.MarketParams memory market = _marketParams();
        // 20 × 97.5% = 19.50 USDe per OHM, at the 36-decimal SDA price scale.
        assertEq(market.formattedMinimumPrice, 19.50e36, "floor should use the supplied discount");
        assertEq(
            market.conclusion,
            _BATCH_TIME + 2 days,
            "conclusion should use supplied duration"
        );
        assertEq(market.vesting, 14 days, "vesting should use supplied duration");
    }

    function test_whenTellerAlreadyHasAllowance_reverts() public {
        _mockSpot(16e18);
        vm.mockCall(_OHM, abi.encodeCall(IERC20.allowance, (_SAFE, _TELLER)), abi.encode(1e9));
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_TellerAllowanceExists.selector,
                1e9
            )
        );
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
    }

    function test_givenOtherDaoFundedMarketSharesTeller_whenLaunching_reverts() public {
        _mockSpot(16e18);
        _mockOtherDaoFundedMarket(_MARKET_ID);
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_OtherFundedMarket.selector,
                _MARKET_ID
            )
        );
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        assertEq(_batch.actionCount(), 0, "shared Teller should prevent launch calls");
    }

    function test_givenOtherOwnerFundedMarketSharesTeller_whenLaunching() public {
        _mockSpot(16e18);
        _mockOtherDaoFundedMarket(_MARKET_ID);
        _mockMarket(_MARKET_ID, makeAddr("other owner"), address(0), _OHM, _USDE);
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        assertEq(_batch.actionCount(), 2, "another owner's market should permit launch");
    }

    function test_givenDaoCallbackFundedMarketSharesTeller_whenLaunching() public {
        _mockSpot(16e18);
        _mockOtherDaoFundedMarket(_MARKET_ID);
        _mockMarket(_MARKET_ID, _SAFE, makeAddr("callback"), _OHM, _USDE);
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        assertEq(_batch.actionCount(), 2, "callback-funded market should permit launch");
    }

    function test_givenDaoFundedMarketUsesDifferentTeller_whenLaunching() public {
        _mockSpot(16e18);
        _mockOtherDaoFundedMarket(_MARKET_ID);
        address otherAuctioneer = makeAddr("other auctioneer");
        vm.mockCall(
            _AGGREGATOR,
            abi.encodeCall(IBondAggregator.getAuctioneer, (_MARKET_ID)),
            abi.encode(otherAuctioneer)
        );
        vm.mockCall(
            otherAuctioneer,
            abi.encodeCall(IBondAuctioneer.getTeller, ()),
            abi.encode(makeAddr("other teller"))
        );
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        assertEq(_batch.actionCount(), 2, "different Teller should permit launch");
    }

    function test_givenOtherDaoFundedMarketSharesTeller_whenRevokingAllowance_reverts() public {
        _mockMarket(_MARKET_ID, _SAFE, address(0), _OHM, _USDE);
        _mockOtherDaoFundedMarket(_MARKET_ID + 1);
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_OtherFundedMarket.selector,
                _MARKET_ID + 1
            )
        );
        _batch.build(_closeArgs(_MARKET_ID, true));
        assertEq(_batch.actionCount(), 0, "shared Teller should prevent allowance revocation");
    }

    function test_givenOtherDaoFundedMarketSharesTeller_whenKeepingAllowance() public {
        _mockMarket(_MARKET_ID, _SAFE, address(0), _OHM, _USDE);
        _mockOtherDaoFundedMarket(_MARKET_ID + 1);
        _batch.build(_closeArgs(_MARKET_ID, false));
        assertEq(_batch.actionCount(), 1, "only market closure should be queued");
        (address target, bytes memory data) = _batch.action(0);
        assertEq(target, _AUCTIONEER, "the close should target the auctioneer");
        assertEq(data, abi.encodeCall(IBondAuctioneer.closeMarket, (_MARKET_ID)), "close calldata");
    }

    function test_whenCloseMarketIdentityDiffers_reverts(uint8 field_, address mismatch_) public {
        address[4] memory identity = [_SAFE, address(0), _OHM, _USDE];
        uint256 field = bound(field_, 0, identity.length - 1);
        vm.assume(mismatch_ != identity[field]);
        identity[field] = mismatch_;
        _mockMarket(_MARKET_ID, identity[0], identity[1], identity[2], identity[3]);
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarket.selector,
                _MARKET_ID
            )
        );
        _batch.build(_closeArgs(_MARKET_ID, false));
    }

    function test_whenMarketIdIsUint256MaxAndAbsent_reverts() public {
        uint256 marketId = type(uint256).max;
        _mockMarket(marketId, address(0), address(0), address(0), address(0));
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarket.selector,
                marketId
            )
        );
        _batch.build(_closeArgs(marketId, false));
    }

    function test_whenStakeAmountIsZero_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidStake.selector);
        _batch.build(_stakeArgs(0, _SAFE));
    }

    function test_whenStakeRecipientIsZero_reverts() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                MultipleActionBatchScript.MultipleActionBatchScript_InvalidAddress.selector,
                vm.toString(address(0))
            )
        );
        _batch.build(_stakeArgs(1e18, address(0)));
    }

    function test_whenStakeRecipientIsEnvironmentKey() public {
        vm.mockCall(_SUSDE, abi.encodeCall(IERC4626.previewDeposit, (1e18)), abi.encode(1e18));
        _batch.build(
            _wrapActions(
                '{"action":"stakeProceeds","amountUsde":"1000000000000000000","recipient":"olympus.multisig.dao"}'
            )
        );
        (address target, bytes memory data) = _batch.action(1);
        assertEq(target, _SUSDE, "deposit should target the vault");
        assertEq(
            data,
            abi.encodeCall(IERC4626.deposit, (1e18, _SAFE)),
            "resolve the recipient from env"
        );
    }

    function test_whenVaultAssetIsWrong_reverts() public {
        vm.mockCall(_SUSDE, abi.encodeCall(IERC4626.asset, ()), abi.encode(_OHM));
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidStake.selector);
        _batch.build(_stakeArgs(1e18, _SAFE));
    }

    function test_whenPreviewReturnsZeroShares_reverts() public {
        vm.mockCall(_SUSDE, abi.encodeCall(IERC4626.previewDeposit, (1)), abi.encode(0));
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidStake.selector);
        _batch.build(_stakeArgs(1, _SAFE));
    }

    function test_whenStakeAmountIsUint256Max() public {
        uint256 amount = type(uint256).max;
        // Stub the vault preview to isolate how the script forwards the full input amount.
        vm.mockCall(_SUSDE, abi.encodeCall(IERC4626.previewDeposit, (amount)), abi.encode(1));
        _batch.build(_stakeArgs(amount, _SAFE));
        (address target, bytes memory data) = _batch.action(1);
        assertEq(target, _SUSDE, "deposit should target the vault");
        assertEq(data, abi.encodeCall(IERC4626.deposit, (amount, _SAFE)), "deposit full amount");
    }

    function test_whenCapacityIsZero_reverts() public {
        string memory args = vm.replace(
            _args(15.50e18, 500, 1 days, 7 days),
            '"capacityOhm":"1000000000000"',
            '"capacityOhm":"0"'
        );
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(args);
    }

    function test_whenThresholdIsZero_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(_args(0, 500, 1 days, 7 days));
    }

    function test_whenVestingIsZero_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(_args(15.50e18, 500, 1 days, 0));
    }

    function test_whenDiscountIsZero() public {
        _mockSpot(16e18);
        _batch.build(_args(15.50e18, 0, 1 days, 7 days));
        // 16 × 100% = 16 USDe per OHM, at the 36-decimal SDA price scale.
        assertEq(_marketParams().formattedMinimumPrice, 16e36, "floor should equal spot");
    }

    function test_whenDiscountIsJustBelowOneHundredPercent() public {
        _mockSpot(16e18);
        _batch.build(_argsWithBacking(0.0016e18, 9_999));
        // 16 × 0.01% = 0.0016 USDe per OHM, at the 36-decimal SDA price scale.
        assertEq(_marketParams().formattedMinimumPrice, 0.0016e36, "floor should retain one bp");
    }

    function test_whenDiscountIsOneHundredPercent_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(_args(15.50e18, 10_000, 1 days, 7 days));
    }

    function test_whenDepositIntervalIsZero_reverts() public {
        string memory args = _argsWithDepositInterval(0);
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(args);
    }

    function test_whenDepositIntervalEqualsDuration() public {
        _mockSpot(16e18);
        _batch.build(_argsWithDepositInterval(1 days));
        assertEq(_marketParams().depositInterval, 1 days, "interval should equal duration");
    }

    function test_whenDepositIntervalExceedsDurationByOneSecond_reverts() public {
        string memory args = _argsWithDepositInterval(1 days + 1 seconds);
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(args);
    }

    function test_whenCapacityIsUint256Max_reverts() public {
        _mockSpot(16e18);
        string memory args = vm.replace(
            _args(15.50e18, 500, 1 days, 7 days),
            '"capacityOhm":"1000000000000"',
            string.concat('"capacityOhm":"', vm.toString(type(uint256).max), '"')
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_InsufficientOhm.selector,
                2_000e9,
                type(uint256).max
            )
        );
        _batch.build(args);
    }

    function test_whenThresholdIsUint256Max_reverts() public {
        _mockSpot(16e18);
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_SpotBelowMinimum.selector,
                16e18,
                type(uint256).max
            )
        );
        _batch.build(_args(type(uint256).max, 500, 1 days, 7 days));
    }

    function test_whenDiscountIsUint256Max_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(_args(15.50e18, type(uint256).max, 1 days, 7 days));
    }

    function test_whenDurationIsUint256Max_reverts() public {
        _expectDowncastRevert("marketDurationSeconds", "86400", 32);
    }

    function test_whenVestingIsUint256Max_reverts() public {
        _expectDowncastRevert("vestingSeconds", "604800", 48);
    }

    function test_whenDepositIntervalIsUint256Max_reverts() public {
        _expectDowncastRevert("depositIntervalSeconds", "14400", 32);
    }

    function test_whenDebtBufferIsUint256Max_reverts() public {
        _expectDowncastRevert("debtBuffer", "100000", 32);
    }

    function _expectDowncastRevert(
        string memory name_,
        string memory default_,
        uint8 bits_
    ) internal {
        string memory key = string.concat('"', name_, '":');
        uint256 maximum = type(uint256).max;
        string memory args = vm.replace(
            _args(15.50e18, 500, 1 days, 7 days),
            string.concat(key, default_),
            string.concat(key, '"', vm.toString(maximum), '"')
        );
        vm.expectRevert(
            abi.encodeWithSelector(SafeCast.SafeCastOverflowedUintDowncast.selector, bits_, maximum)
        );
        _batch.build(args);
    }

    function _mockOtherDaoFundedMarket(uint256 id_) internal {
        uint256[] memory liveMarkets = new uint256[](1);
        liveMarkets[0] = id_;
        vm.mockCall(
            _AGGREGATOR,
            abi.encodeCall(IBondAggregator.liveMarketsFor, (_OHM, true)),
            abi.encode(liveMarkets)
        );
        vm.mockCall(
            _AGGREGATOR,
            abi.encodeCall(IBondAggregator.getAuctioneer, (id_)),
            abi.encode(_AUCTIONEER)
        );
        _mockMarket(id_, _SAFE, address(0), _OHM, _USDE);
    }

    function _mockMarket(
        uint256 id_,
        address owner_,
        address callback_,
        address payout_,
        address quote_
    ) internal {
        vm.mockCall(
            _AUCTIONEER,
            abi.encodeCall(IBondAuctioneer.getMarketInfoForPurchase, (id_)),
            abi.encode(owner_, callback_, payout_, quote_, uint48(7 days), 1_000e9)
        );
    }

    function _closeArgs(uint256 marketId_, bool revoke_) internal pure returns (string memory) {
        return _wrapActions(_closeAction(marketId_, revoke_));
    }

    function _closeAction(uint256 marketId_, bool revoke_) internal pure returns (string memory) {
        return
            string.concat(
                '{"action":"closeMarket","marketId":"',
                vm.toString(marketId_),
                '","revokeUnusedAllowance":',
                vm.toString(revoke_),
                "}"
            );
    }

    function _stakeArgs(uint256 amount_, address recipient_) internal pure returns (string memory) {
        return _wrapActions(_stakeAction(amount_, recipient_));
    }

    function _stakeAction(
        uint256 amount_,
        address recipient_
    ) internal pure returns (string memory) {
        return
            string.concat(
                '{"action":"stakeProceeds","amountUsde":"',
                vm.toString(amount_),
                '","recipient":"',
                vm.toString(recipient_),
                '"}'
            );
    }

    function _mockSpot(uint256 spot_) internal {
        vm.mockCall(
            _price,
            abi.encodeWithSignature("getPriceIn(address,address)", _OHM, _USDE),
            abi.encode(spot_)
        );
    }

    function _mockUsdePrice(uint256 price_) internal {
        vm.mockCall(
            _price,
            abi.encodeWithSignature("getPrice(address)", _USDE),
            abi.encode(price_)
        );
    }

    function _argsWithBacking(
        uint256 backing_,
        uint256 discountBps_
    ) internal pure returns (string memory) {
        return
            vm.replace(
                _args(15.50e18, discountBps_, 1 days, 7 days),
                '"backingUsdPerOhm":"12000000000000000000"',
                string.concat('"backingUsdPerOhm":"', vm.toString(backing_), '"')
            );
    }

    function _argsWithDepositInterval(uint256 interval_) internal pure returns (string memory) {
        return
            vm.replace(
                _args(15.50e18, 500, 1 days, 7 days),
                '"depositIntervalSeconds":14400',
                string.concat('"depositIntervalSeconds":', vm.toString(interval_))
            );
    }

    function _marketParams() internal view returns (IBondSDA.MarketParams memory market) {
        (address target, bytes memory queuedCall) = _batch.action(0);
        assertEq(target, _AUCTIONEER, "creation should target the fixed-term SDA");
        assertEq(bytes4(queuedCall), IBondAuctioneer.createMarket.selector, "unexpected selector");
        return abi.decode(abi.decode(Bytes.slice(queuedCall, 4), (bytes)), (IBondSDA.MarketParams));
    }

    function _args(
        uint256 threshold_,
        uint256 discountBps_,
        uint256 duration_,
        uint256 vesting_
    ) internal pure returns (string memory) {
        return _wrapActions(_launchAction(threshold_, discountBps_, duration_, vesting_));
    }

    function _wrapActions(string memory actions_) internal pure returns (string memory) {
        return
            string.concat(
                '{"functions":[{"name":"sendActions","args":{"actions":[',
                actions_,
                "]}}]}"
            );
    }

    function _launchAction(
        uint256 threshold_,
        uint256 discountBps_,
        uint256 duration_,
        uint256 vesting_
    ) internal pure returns (string memory) {
        return
            string.concat(
                '{"action":"launchMarket","capacityOhm":"1000000000000",',
                '"backingUsdPerOhm":"12000000000000000000",',
                '"minLaunchSpotUsdePerOhm":"',
                vm.toString(threshold_),
                '","maxDiscountBps":',
                vm.toString(discountBps_),
                ',"marketDurationSeconds":',
                vm.toString(duration_),
                ',"vestingSeconds":',
                vm.toString(vesting_),
                ',"depositIntervalSeconds":14400,"debtBuffer":100000}'
            );
    }
}
