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
import {Bytes} from "@openzeppelin-5.7.0/utils/Bytes.sol";
import {SafeCast} from "@openzeppelin-5.7.0/utils/math/SafeCast.sol";

// Contracts
import {Test} from "@forge-std-1.16.2/Test.sol";
import {toKeycode} from "src/Kernel.sol";
import {ReserveBondMarketBatch} from "src/scripts/ops/batches/ReserveBondMarketBatch.sol";
import {MultipleActionBatchScript} from "src/scripts/ops/lib/MultipleActionBatchScript.sol";
import {ReserveBondMarketBatchHarness} from "src/test/ops/ReserveBondMarketBatchHarness.sol";

/// @notice Unit tests for reserve bond action construction and validation.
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
    address internal constant _AUCTIONEER = 0xF75DA09c8538b7AFe8B9D3adC1d626dA5D33467F;
    address internal constant _AGGREGATOR = 0x007A66A2a13415DB3613C1a4dd1C942A285902d1;
    address internal constant _TELLER = 0x007F7735baF391e207E3aA380bb53c4Bd9a5Fed6;
    uint48 internal constant _BATCH_TIME = 1_800_000_000;
    uint256 internal constant _MARKET_ID = 557;

    ReserveBondMarketBatchHarness internal _batch;
    address internal _price;

    /// @notice Configure the harness and mock the mainnet market, PRICE and token dependencies.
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

    /// @notice Reject batch submission by any owner other than the DAO Safe.
    ///
    /// @param caller_ Fuzzed unauthorized owner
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

    /// @notice Accept an empty action list without queuing calls.
    function test_whenActionsAreEmpty() public {
        _batch.build(_wrapActions(""));
        assertEq(_batch.actionCount(), 0, "empty action list should queue no calls");
    }

    /// @notice Reject action names not supported by the reserve bond script.
    function test_whenActionIsUnsupported_reverts() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                MultipleActionBatchScript.MultipleActionBatchScript_UnsupportedAction.selector,
                "unknown"
            )
        );
        _batch.build(_wrapActions('{"action":"unknown"}'));
    }

    /// @notice Register the reviewed auctioneer on its DAO-owned Aggregator.
    function test_whenRegisteringDaoOwnedAuctioneer() public {
        _mockBondStackOwners(_SAFE, _SAFE, _SAFE);
        _batch.build(_registrationArgs());
        assertEq(_batch.actionCount(), 1, "registration should queue one call");
        (address target, bytes memory data) = _batch.action(0);
        assertEq(target, _AGGREGATOR, "registration should target the reviewed Aggregator");
        assertEq(
            data,
            abi.encodeCall(IBondAggregator.registerAuctioneer, (IBondAuctioneer(_AUCTIONEER))),
            "registration should use the reviewed auctioneer"
        );
    }

    /// @notice Reject registration when any contract in the stack has a different owner.
    ///
    /// @param index_ Position of the contract with a different owner
    /// @param owner_ Unauthorized owner
    function test_whenRegisteringNonDaoOwnedStack_reverts(uint8 index_, address owner_) public {
        vm.assume(owner_ != _SAFE);
        index_ = uint8(bound(index_, 0, 2));
        _mockBondStackOwners(
            index_ == 0 ? owner_ : _SAFE,
            index_ == 1 ? owner_ : _SAFE,
            index_ == 2 ? owner_ : _SAFE
        );
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidBondStack.selector);
        _batch.build(_registrationArgs());
    }

    /// @notice Reject registration if the auctioneer points to a different Teller.
    function test_whenRegisteringAuctioneerWithDifferentTeller_reverts() public {
        _mockBondStackOwners(_SAFE, _SAFE, _SAFE);
        vm.mockCall(
            _AUCTIONEER,
            abi.encodeCall(IBondAuctioneer.getTeller, ()),
            abi.encode(makeAddr("different Teller"))
        );
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidBondStack.selector);
        _batch.build(_registrationArgs());
    }

    /// @notice Reject registration if the auctioneer points to a different Aggregator.
    function test_whenRegisteringAuctioneerWithDifferentAggregator_reverts() public {
        _mockBondStackOwners(_SAFE, _SAFE, _SAFE);
        vm.mockCall(
            _AUCTIONEER,
            abi.encodeCall(IBondAuctioneer.getAggregator, ()),
            abi.encode(makeAddr("different Aggregator"))
        );
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidBondStack.selector);
        _batch.build(_registrationArgs());
    }

    /// @notice Reject registration when an address has no deployed contract.
    function test_whenRegisteringMissingBondStack_reverts() public {
        _mockBondStackOwners(_SAFE, _SAFE, _SAFE);
        vm.etch(_TELLER, "");
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidBondStack.selector);
        _batch.build(_registrationArgs());
    }

    /// @notice Close a market on the selected auctioneer's market ID namespace.
    function test_whenClosingMarketOnSelectedAuctioneer() public {
        address auctioneer = makeAddr("Olympus V1.2");
        vm.mockCall(
            auctioneer,
            abi.encodeCall(IBondAuctioneer.getMarketInfoForPurchase, (_MARKET_ID)),
            abi.encode(_SAFE, address(0), _OHM, _USDE, uint48(7 days), 1_000e9)
        );
        string memory close = string.concat(
            '{"action":"closeMarket","auctioneer":"',
            vm.toString(auctioneer),
            '","marketId":',
            vm.toString(_MARKET_ID),
            ',"quoteToken":"external.tokens.USDe","revokeUnusedAllowance":false}'
        );
        _batch.build(_wrapActions(close));
        (address target, bytes memory data) = _batch.action(0);
        assertEq(target, auctioneer, "closure should use the explicitly selected auctioneer");
        assertEq(
            data,
            abi.encodeCall(IBondAuctioneer.closeMarket, (_MARKET_ID)),
            "closure should use the market ID in the selected auctioneer"
        );
    }

    /// @notice Mock the owner of each contract in the reviewed Bond stack.
    ///
    /// @param aggregatorOwner_ Aggregator owner
    /// @param tellerOwner_ Teller owner
    /// @param auctioneerOwner_ Auctioneer owner
    function _mockBondStackOwners(
        address aggregatorOwner_,
        address tellerOwner_,
        address auctioneerOwner_
    ) internal {
        bytes memory ownerCall = abi.encodeWithSignature("owner()");
        vm.mockCall(_AGGREGATOR, ownerCall, abi.encode(aggregatorOwner_));
        vm.mockCall(_TELLER, ownerCall, abi.encode(tellerOwner_));
        vm.mockCall(_AUCTIONEER, ownerCall, abi.encode(auctioneerOwner_));
    }

    /// @notice Build arguments for registering the reviewed stack.
    ///
    /// @return string Registration arguments with raw stack addresses
    function _registrationArgs() internal pure returns (string memory) {
        return
            _wrapActions(
                string.concat(
                    '{"action":"registerAuctioneer","aggregator":"',
                    vm.toString(_AGGREGATOR),
                    '","auctioneer":"',
                    vm.toString(_AUCTIONEER),
                    '",',
                    '"teller":"',
                    vm.toString(_TELLER),
                    '"}'
                )
            );
    }

    /// @notice Reject two market launches that would both modify the shared Teller allowance.
    function test_whenTwoLaunchActions_reverts() public {
        _mockSpot(16e18);
        string memory launch = _launchAction(15.50e18, 500, 1 days, 7 days);
        vm.expectRevert(
            ReserveBondMarketBatch.ReserveBondMarketBatch_MultipleTellerAllowanceChanges.selector
        );
        _batch.build(_wrapActions(string.concat(launch, ",", launch)));
        assertEq(_batch.actionCount(), 0, "rejected action list should queue no calls");
    }

    /// @notice Reject combining a launch and an allowance revocation in either order.
    ///
    /// @param launchFirst_ Whether the launch precedes revocation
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

    /// @notice Reject multiple allowance revocations in one batch.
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

    /// @notice Queue closure and staking in the supplied order.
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

    /// @notice Reject a launch when the spot quote is below the configured threshold.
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

    /// @notice Reject a launch when the opening USD price is below backing.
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

    /// @notice Accept opening price equal to backing when no discount is configured.
    function test_whenSpotEqualsBackingAndDiscountIsZero() public {
        _mockSpot(12e18);
        _batch.build(_args(1e18, 0, 1 days, 7 days));
        // 12 USDe × 100% = 12 USDe, at the 36-decimal SDA price scale.
        assertEq(_marketParams().formattedMinimumPrice, 12e36, "floor may equal backing");
    }

    /// @notice Reject a discount that produces a floor below backing.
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

    /// @notice Reject a floor even one PRICE unit below the backing threshold.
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

    /// @notice Accept a discounted floor equal to backing.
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

    /// @notice Reject an opening USD price below backing for a depegged quote token.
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

    /// @notice Reject a discounted USD floor below backing for a depegged quote token.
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

    /// @notice Accept a floor equal to backing when the quote token trades above one dollar.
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

    /// @notice Reject a zero USD backing input.
    function test_whenBackingIsZero_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(_argsWithBacking(0, 500));
    }

    /// @notice Reject the maximum uint256 backing value when the price cannot meet it.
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

    /// @notice Accept the full valid range of backing values up to the discounted floor.
    ///
    /// @param backing_ Fuzzed valid USD backing in PRICE units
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

    /// @notice Reject a launch when the quote token USD price cannot be read.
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

    /// @notice Reject a launch when PRICE cannot quote the OHM pair.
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

    /// @notice Accept spot equal to the launch threshold.
    function test_whenSpotEqualsLaunchThreshold() public {
        _mockSpot(15.50e18);
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        ReserveBondMarketBatch.MarketParams memory market = _marketParams();
        // 15.50 × 95% = 14.725 USDe per OHM. The SDA price scale for this pair is 36 decimals.
        assertEq(market.formattedMinimumPrice, 14.725e36, "floor should use discount at threshold");
    }

    /// @notice Use the actual spot and discounted floor rather than the launch threshold when spot is higher.
    function test_whenSpotAboveLaunchThreshold() public {
        _mockSpot(16e18);
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        assertEq(_batch.actionCount(), 2, "launch should add creation and approval");
        ReserveBondMarketBatch.MarketParams memory market = _marketParams();
        assertEq(address(market.payoutToken), _OHM, "payout should be OHM");
        assertEq(address(market.quoteToken), _USDE, "quote should be USDe");
        assertEq(market.callbackAddr, address(0), "Teller should fund directly from Safe");
        assertFalse(market.capacityInQuote, "capacity should be in OHM");
        assertEq(market.capacity, 1_000e9, "capacity should match args");
        // 16 × 95% = 15.20 USDe per OHM, at the 36-decimal SDA price scale.
        assertEq(market.formattedInitialPrice, 16e36, "opening price should be launch spot");
        assertEq(market.formattedMinimumPrice, 15.20e36, "floor should be 5% below launch spot");
        assertEq(market.scaleAdjustment, -9, "scale adjustment should offset token decimals");
        assertEq(market.start, 0, "market should open at execution");
        assertEq(market.duration, 1 days, "duration should match args");
        assertEq(market.vesting, 7 days, "vesting should match args");
        assertEq(market.depositInterval, 4 hours, "deposit interval should match args");
        assertEq(market.debtBuffer, 100_000, "SDA debt buffer should match args");
        (address target, bytes memory data) = _batch.action(1);
        assertEq(target, _OHM, "approval target should be OHM");
        assertEq(data, abi.encodeCall(IERC20.approve, (_TELLER, 1_000e9)), "approve only capacity");
    }

    /// @notice Resolve a raw quote token address in the launch arguments.
    function test_whenLaunchQuoteTokenIsRawAddress() public {
        _mockSpot(16e18);
        _batch.build(_withQuoteToken(_args(15.50e18, 500, 1 days, 7 days), vm.toString(_USDE)));
        assertEq(
            address(_marketParams().quoteToken),
            _USDE,
            "raw address should resolve the quote token"
        );
    }

    /// @notice Resolve a different reserve token using a chain environment key.
    function test_whenLaunchQuoteTokenIsAnotherEnvironmentKey() public {
        address usds = 0xdC035D45d973E3EC169d2276DDab16f1e407384F;
        vm.mockCall(usds, abi.encodeCall(IERC20.decimals, ()), abi.encode(18));
        vm.mockCall(
            _price,
            abi.encodeWithSignature("getPriceIn(address,address)", _OHM, usds),
            abi.encode(16e18)
        );
        vm.mockCall(_price, abi.encodeWithSignature("getPrice(address)", usds), abi.encode(1e18));
        _batch.build(_withQuoteToken(_args(15.50e18, 500, 1 days, 7 days), "external.tokens.USDS"));
        assertEq(address(_marketParams().quoteToken), usds, "environment key should select USDS");
        assertEq(
            _marketParams().formattedMinimumPrice,
            15.20e36,
            "price should use the selected quote token"
        );
    }

    /// @notice Use the selected reserve token's USD price when validating backing.
    function test_whenSelectedQuoteTokenUsdFloorIsBelowBacking_reverts() public {
        address usds = 0xdC035D45d973E3EC169d2276DDab16f1e407384F;
        vm.mockCall(usds, abi.encodeCall(IERC20.decimals, ()), abi.encode(18));
        vm.mockCall(
            _price,
            abi.encodeWithSignature("getPriceIn(address,address)", _OHM, usds),
            abi.encode(16e18)
        );
        vm.mockCall(
            _price,
            abi.encodeWithSignature("getPrice(address)", usds),
            abi.encode(0.75e18)
        );
        // 16 quote/OHM × 95% × $0.75/quote = $11.40/OHM, below $12 backing.
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_FloorBelowBacking.selector,
                11.4e18,
                12e18
            )
        );
        _batch.build(_withQuoteToken(_args(15.50e18, 500, 1 days, 7 days), "external.tokens.USDS"));
    }

    /// @notice Scale market prices correctly for a six-decimal quote token.
    function test_whenQuoteTokenUsesSixDecimals() public {
        address quote = makeAddr("six decimal reserve");
        vm.mockCall(quote, abi.encodeCall(IERC20.decimals, ()), abi.encode(6));
        vm.mockCall(
            _price,
            abi.encodeWithSignature("getPriceIn(address,address)", _OHM, quote),
            abi.encode(16e18)
        );
        vm.mockCall(_price, abi.encodeWithSignature("getPrice(address)", quote), abi.encode(1e18));
        _batch.build(_withQuoteToken(_args(15.50e18, 500, 1 days, 7 days), vm.toString(quote)));
        ReserveBondMarketBatch.MarketParams memory market = _marketParams();
        assertEq(address(market.quoteToken), quote, "quote should match the selected token");
        // OHM has 9 decimals and the quote token has 6; adjust the SDA scale by 9 - 6 = 3.
        assertEq(market.scaleAdjustment, 3, "adjust for six quote decimals");
        assertEq(market.formattedMinimumPrice, 15.20e36, "whole-token floor retains 36 decimals");
    }

    /// @notice Reject a zero launch quote token address.
    function test_whenLaunchQuoteTokenIsZero_reverts() public {
        string memory zero = vm.toString(address(0));
        vm.expectRevert(
            abi.encodeWithSelector(
                MultipleActionBatchScript.MultipleActionBatchScript_InvalidAddress.selector,
                zero
            )
        );
        _batch.build(_withQuoteToken(_args(15.50e18, 500, 1 days, 7 days), zero));
    }

    /// @notice Reject a malformed launch quote token address.
    function test_whenLaunchQuoteTokenIsMalformed_reverts() public {
        string memory malformed = "0x1234";
        vm.expectRevert(
            abi.encodeWithSelector(
                MultipleActionBatchScript.MultipleActionBatchScript_InvalidAddress.selector,
                malformed
            )
        );
        _batch.build(_withQuoteToken(_args(15.50e18, 500, 1 days, 7 days), malformed));
    }

    /// @notice Reject an OHM-for-OHM market.
    function test_whenLaunchQuoteTokenIsOhm_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(_withQuoteToken(_args(15.50e18, 500, 1 days, 7 days), vm.toString(_OHM)));
    }

    /// @notice Encode alternative reviewed market settings rather than hard-coded defaults.
    function test_whenUsingDifferentMarketArgs() public {
        _mockSpot(20e18);
        _batch.build(_args(19e18, 250, 2 days, 14 days));
        ReserveBondMarketBatch.MarketParams memory market = _marketParams();
        // 20 × 97.5% = 19.50 USDe per OHM, at the 36-decimal SDA price scale.
        assertEq(market.formattedMinimumPrice, 19.50e36, "floor should use the supplied discount");
        assertEq(market.duration, 2 days, "market should use supplied duration");
        assertEq(market.vesting, 14 days, "vesting should use supplied duration");
    }

    /// @notice Reject a launch when the Teller already has an OHM allowance.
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

    /// @notice Reject a launch when another DAO-funded market shares the Teller.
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

    /// @notice Permit a launch when the other live market has a different owner.
    function test_givenOtherOwnerFundedMarketSharesTeller_whenLaunching() public {
        _mockSpot(16e18);
        _mockOtherDaoFundedMarket(_MARKET_ID);
        _mockMarket(_MARKET_ID, makeAddr("other owner"), address(0), _OHM, _USDE);
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        assertEq(_batch.actionCount(), 2, "another owner's market should permit launch");
    }

    /// @notice Permit a launch when another DAO market is funded through a callback.
    function test_givenDaoCallbackFundedMarketSharesTeller_whenLaunching() public {
        _mockSpot(16e18);
        _mockOtherDaoFundedMarket(_MARKET_ID);
        _mockMarket(_MARKET_ID, _SAFE, makeAddr("callback"), _OHM, _USDE);
        _batch.build(_args(15.50e18, 500, 1 days, 7 days));
        assertEq(_batch.actionCount(), 2, "callback-funded market should permit launch");
    }

    /// @notice Permit a launch when the other DAO-funded market uses a different Teller.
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

    /// @notice Reject allowance revocation while another DAO-funded market shares the Teller.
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

    /// @notice Permit closure without revoking the allowance needed by another market.
    function test_givenOtherDaoFundedMarketSharesTeller_whenKeepingAllowance() public {
        _mockMarket(_MARKET_ID, _SAFE, address(0), _OHM, _USDE);
        _mockOtherDaoFundedMarket(_MARKET_ID + 1);
        _batch.build(_closeArgs(_MARKET_ID, false));
        assertEq(_batch.actionCount(), 1, "only market closure should be queued");
        (address target, bytes memory data) = _batch.action(0);
        assertEq(target, _AUCTIONEER, "the close should target the auctioneer");
        assertEq(data, abi.encodeCall(IBondAuctioneer.closeMarket, (_MARKET_ID)), "close calldata");
    }

    /// @notice Reject closure when any required market identity field differs.
    ///
    /// @param field_    Fuzzed field selector for owner, callback, payout or quote token
    /// @param mismatch_ Fuzzed address that differs from the expected field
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

    /// @notice Permit closure with a matching non-USDe quote token supplied as a raw address.
    function test_whenCloseQuoteTokenIsAnotherRawAddress() public {
        address quote = makeAddr("other reserve");
        _mockMarket(_MARKET_ID, _SAFE, address(0), _OHM, quote);
        _batch.build(_withQuoteToken(_closeArgs(_MARKET_ID, false), vm.toString(quote)));
        assertEq(_batch.actionCount(), 1, "matching non-USDe quote should permit close");
        (address target, bytes memory data) = _batch.action(0);
        assertEq(target, _AUCTIONEER, "close should target the auctioneer");
        assertEq(
            data,
            abi.encodeCall(IBondAuctioneer.closeMarket, (_MARKET_ID)),
            "close selected market"
        );
    }

    /// @notice Reject closing an OHM-for-OHM market as a reserve market.
    function test_whenCloseQuoteTokenIsOhm_reverts() public {
        _mockMarket(_MARKET_ID, _SAFE, address(0), _OHM, _OHM);
        vm.expectRevert(
            abi.encodeWithSelector(
                ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarket.selector,
                _MARKET_ID
            )
        );
        _batch.build(_withQuoteToken(_closeArgs(_MARKET_ID, false), vm.toString(_OHM)));
    }

    /// @notice Reject closure for an absent market with the maximum market ID.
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

    /// @notice Reject a zero stake amount.
    function test_whenStakeAmountIsZero_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidStake.selector);
        _batch.build(_stakeArgs(0, _SAFE));
    }

    /// @notice Reject a zero share recipient.
    function test_whenStakeRecipientIsZero_reverts() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                MultipleActionBatchScript.MultipleActionBatchScript_InvalidAddress.selector,
                vm.toString(address(0))
            )
        );
        _batch.build(_stakeArgs(1e18, address(0)));
    }

    /// @notice Resolve the share recipient from a chain environment key.
    function test_whenStakeRecipientIsEnvironmentKey() public {
        vm.mockCall(_SUSDE, abi.encodeCall(IERC4626.previewDeposit, (1e18)), abi.encode(1e18));
        _batch.build(
            _wrapActions(
                '{"action":"stakeProceeds","amount":"1000000000000000000","quoteToken":"external.tokens.USDe","stakingContract":"external.tokens.sUSDe","recipient":"olympus.multisig.dao"}'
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

    /// @notice Approve the selected alternative reserve token and deposit it into its selected vault.
    function test_whenStakingUsesAnotherQuoteTokenAndVault() public {
        address quote = makeAddr("other quote token");
        address vault = makeAddr("other vault");
        uint256 amount = 123e6;
        vm.mockCall(vault, abi.encodeCall(IERC4626.asset, ()), abi.encode(quote));
        vm.mockCall(vault, abi.encodeCall(IERC4626.previewDeposit, (amount)), abi.encode(100e6));
        string memory args = _withQuoteToken(_stakeArgs(amount, _SAFE), vm.toString(quote));
        args = vm.replace(args, "external.tokens.sUSDe", vm.toString(vault));
        _batch.build(args);
        assertEq(_batch.actionCount(), 2, "stake should queue approval and deposit");
        (address target, bytes memory data) = _batch.action(0);
        assertEq(target, quote, "approve the selected quote token");
        assertEq(data, abi.encodeCall(IERC20.approve, (vault, amount)), "approve selected vault");
        (target, data) = _batch.action(1);
        assertEq(target, vault, "deposit into selected vault");
        assertEq(data, abi.encodeCall(IERC4626.deposit, (amount, _SAFE)), "deposit exact amount");
    }

    /// @notice Reject a zero quote token or staking contract address.
    ///
    /// @param quoteToken_ Whether to invalidate the quote token instead of the staking contract
    function test_whenStakeQuoteTokenOrStakingContractIsZero_reverts(bool quoteToken_) public {
        string memory zero = vm.toString(address(0));
        string memory args = _stakeArgs(1e18, _SAFE);
        args = vm.replace(
            args,
            quoteToken_ ? "external.tokens.USDe" : "external.tokens.sUSDe",
            zero
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                MultipleActionBatchScript.MultipleActionBatchScript_InvalidAddress.selector,
                zero
            )
        );
        _batch.build(args);
    }

    /// @notice Reject a malformed quote token or staking contract address.
    ///
    /// @param quoteToken_ Whether to invalidate the quote token instead of the staking contract
    function test_whenStakeQuoteTokenOrStakingContractIsMalformed_reverts(bool quoteToken_) public {
        string memory args = _stakeArgs(1e18, _SAFE);
        args = vm.replace(
            args,
            quoteToken_ ? "external.tokens.USDe" : "external.tokens.sUSDe",
            "0x1234"
        );
        vm.expectRevert(
            abi.encodeWithSelector(
                MultipleActionBatchScript.MultipleActionBatchScript_InvalidAddress.selector,
                "0x1234"
            )
        );
        _batch.build(args);
    }

    /// @notice Reject a vault whose underlying asset does not match the selected quote token.
    function test_whenVaultAssetIsWrong_reverts() public {
        vm.mockCall(_SUSDE, abi.encodeCall(IERC4626.asset, ()), abi.encode(_OHM));
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidStake.selector);
        _batch.build(_stakeArgs(1e18, _SAFE));
    }

    /// @notice Reject a stake that previews zero shares.
    function test_whenPreviewReturnsZeroShares_reverts() public {
        vm.mockCall(_SUSDE, abi.encodeCall(IERC4626.previewDeposit, (1)), abi.encode(0));
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidStake.selector);
        _batch.build(_stakeArgs(1, _SAFE));
    }

    /// @notice Forward the maximum uint256 stake amount to the approval and deposit calls.
    function test_whenStakeAmountIsUint256Max() public {
        uint256 amount = type(uint256).max;
        // Stub the vault preview to isolate how the script forwards the full input amount.
        vm.mockCall(_SUSDE, abi.encodeCall(IERC4626.previewDeposit, (amount)), abi.encode(1));
        _batch.build(_stakeArgs(amount, _SAFE));
        (address target, bytes memory data) = _batch.action(1);
        assertEq(target, _SUSDE, "deposit should target the vault");
        assertEq(data, abi.encodeCall(IERC4626.deposit, (amount, _SAFE)), "deposit full amount");
    }

    /// @notice Reject a zero OHM capacity.
    function test_whenCapacityIsZero_reverts() public {
        string memory args = vm.replace(
            _args(15.50e18, 500, 1 days, 7 days),
            '"capacityOhm":"1000000000000"',
            '"capacityOhm":"0"'
        );
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(args);
    }

    /// @notice Reject a zero launch threshold.
    function test_whenThresholdIsZero_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(_args(0, 500, 1 days, 7 days));
    }

    /// @notice Reject a zero vesting period.
    function test_whenVestingIsZero_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(_args(15.50e18, 500, 1 days, 0));
    }

    /// @notice Keep the floor equal to the opening price when the discount is zero.
    function test_whenDiscountIsZero() public {
        _mockSpot(16e18);
        _batch.build(_args(15.50e18, 0, 1 days, 7 days));
        // 16 × 100% = 16 USDe per OHM, at the 36-decimal SDA price scale.
        assertEq(_marketParams().formattedMinimumPrice, 16e36, "floor should equal spot");
    }

    /// @notice Accept the maximum discount below 100 percent when backing permits it.
    function test_whenDiscountIsJustBelowOneHundredPercent() public {
        _mockSpot(16e18);
        _batch.build(_argsWithBacking(0.0016e18, 9_999));
        // 16 × 0.01% = 0.0016 USDe per OHM, at the 36-decimal SDA price scale.
        assertEq(_marketParams().formattedMinimumPrice, 0.0016e36, "floor should retain one bp");
    }

    /// @notice Reject a discount of 100 percent.
    function test_whenDiscountIsOneHundredPercent_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(_args(15.50e18, 10_000, 1 days, 7 days));
    }

    /// @notice Reject a zero deposit interval.
    function test_whenDepositIntervalIsZero_reverts() public {
        string memory args = _argsWithDepositInterval(0);
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(args);
    }

    /// @notice Accept a deposit interval equal to the market duration.
    function test_whenDepositIntervalEqualsDuration() public {
        _mockSpot(16e18);
        _batch.build(_argsWithDepositInterval(1 days));
        assertEq(_marketParams().depositInterval, 1 days, "interval should equal duration");
    }

    /// @notice Reject a deposit interval one second longer than the market duration.
    function test_whenDepositIntervalExceedsDurationByOneSecond_reverts() public {
        string memory args = _argsWithDepositInterval(1 days + 1 seconds);
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(args);
    }

    /// @notice Reject the maximum capacity when the Safe cannot fund it.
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

    /// @notice Reject a maximum launch threshold that the spot price cannot meet.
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

    /// @notice Reject the maximum uint256 discount input.
    function test_whenDiscountIsUint256Max_reverts() public {
        vm.expectRevert(ReserveBondMarketBatch.ReserveBondMarketBatch_InvalidMarketArgs.selector);
        _batch.build(_args(15.50e18, type(uint256).max, 1 days, 7 days));
    }

    /// @notice Reject a duration larger than the auctioneer's uint32 field.
    function test_whenDurationIsUint256Max_reverts() public {
        _expectDowncastRevert("marketDurationSeconds", "86400", 32);
    }

    /// @notice Reject a vesting period larger than the auctioneer's uint48 field.
    function test_whenVestingIsUint256Max_reverts() public {
        _expectDowncastRevert("vestingSeconds", "604800", 48);
    }

    /// @notice Reject a deposit interval larger than the auctioneer's uint32 field.
    function test_whenDepositIntervalIsUint256Max_reverts() public {
        _expectDowncastRevert("depositIntervalSeconds", "14400", 32);
    }

    /// @notice Reject a debt buffer larger than the auctioneer's uint32 field.
    function test_whenDebtBufferIsUint256Max_reverts() public {
        _expectDowncastRevert("debtBuffer", "100000", 32);
    }

    /// @notice Assert that the maximum uint256 value cannot fit in a smaller market field.
    ///
    /// @param name_    JSON field name
    /// @param default_ Default JSON value to replace
    /// @param bits_    Bit width of the field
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

    /// @notice Mock an additional DAO-funded market sharing the Teller.
    ///
    /// @param id_ Market ID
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

    /// @notice Mock the market identity returned by the auctioneer.
    ///
    /// @param id_       Market ID
    /// @param owner_    Market owner
    /// @param callback_ Market funding callback
    /// @param payout_   Payout token
    /// @param quote_    Quote token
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

    /// @notice Build batch arguments containing one close action.
    ///
    /// @param  marketId_ Market ID to close
    /// @param  revoke_   Whether to revoke unused OHM allowance
    /// @return string    JSON batch arguments
    function _closeArgs(uint256 marketId_, bool revoke_) internal pure returns (string memory) {
        return _wrapActions(_closeAction(marketId_, revoke_));
    }

    /// @notice Encode a close action.
    ///
    /// @param  marketId_ Market ID to close
    /// @param  revoke_   Whether to revoke unused OHM allowance
    /// @return string    JSON action object
    function _closeAction(uint256 marketId_, bool revoke_) internal pure returns (string memory) {
        return
            string.concat(
                '{"action":"closeMarket","auctioneer":"',
                vm.toString(_AUCTIONEER),
                '","quoteToken":"external.tokens.USDe","marketId":"',
                vm.toString(marketId_),
                '","revokeUnusedAllowance":',
                vm.toString(revoke_),
                "}"
            );
    }

    /// @notice Build batch arguments containing one stake action.
    ///
    /// @param  amount_    Quote token amount in base units
    /// @param  recipient_ Vault share recipient
    /// @return string     JSON batch arguments
    function _stakeArgs(uint256 amount_, address recipient_) internal pure returns (string memory) {
        return _wrapActions(_stakeAction(amount_, recipient_));
    }

    /// @notice Encode a stake action using the default USDe and sUSDe keys.
    ///
    /// @param  amount_    Quote token amount in base units
    /// @param  recipient_ Vault share recipient
    /// @return string     JSON action object
    function _stakeAction(
        uint256 amount_,
        address recipient_
    ) internal pure returns (string memory) {
        return
            string.concat(
                '{"action":"stakeProceeds","quoteToken":"external.tokens.USDe","stakingContract":"external.tokens.sUSDe","amount":"',
                vm.toString(amount_),
                '","recipient":"',
                vm.toString(recipient_),
                '"}'
            );
    }

    /// @notice Mock the OHM/USDe price returned by PRICE.
    ///
    /// @param spot_ Quote tokens per OHM in PRICE units
    function _mockSpot(uint256 spot_) internal {
        vm.mockCall(
            _price,
            abi.encodeWithSignature("getPriceIn(address,address)", _OHM, _USDE),
            abi.encode(spot_)
        );
    }

    /// @notice Mock the USD price of USDe returned by PRICE.
    ///
    /// @param price_ USD per USDe in PRICE units
    function _mockUsdePrice(uint256 price_) internal {
        vm.mockCall(
            _price,
            abi.encodeWithSignature("getPrice(address)", _USDE),
            abi.encode(price_)
        );
    }

    /// @notice Build launch arguments with a specified backing and discount.
    ///
    /// @param  backing_     USD backing per OHM in PRICE units
    /// @param  discountBps_ Maximum discount in basis points
    /// @return string       JSON batch arguments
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

    /// @notice Build launch arguments with a specified deposit interval.
    ///
    /// @param  interval_ Deposit interval in seconds
    /// @return string    JSON batch arguments
    function _argsWithDepositInterval(uint256 interval_) internal pure returns (string memory) {
        return
            vm.replace(
                _args(15.50e18, 500, 1 days, 7 days),
                '"depositIntervalSeconds":14400',
                string.concat('"depositIntervalSeconds":', vm.toString(interval_))
            );
    }

    /// @notice Decode the market parameters queued in the first call.
    ///
    /// @return market Decoded market parameters
    function _marketParams()
        internal
        view
        returns (ReserveBondMarketBatch.MarketParams memory market)
    {
        (address target, bytes memory queuedCall) = _batch.action(0);
        assertEq(target, _AUCTIONEER, "creation should target the fixed-term SDA");
        assertEq(bytes4(queuedCall), IBondAuctioneer.createMarket.selector, "unexpected selector");
        return
            abi.decode(
                abi.decode(Bytes.slice(queuedCall, 4), (bytes)),
                (ReserveBondMarketBatch.MarketParams)
            );
    }

    /// @notice Build batch arguments containing one launch action.
    ///
    /// @param  threshold_   Minimum launch spot price in PRICE units
    /// @param  discountBps_ Maximum discount in basis points
    /// @param  duration_    Market duration in seconds
    /// @param  vesting_     Vesting period in seconds
    /// @return string       JSON batch arguments
    function _args(
        uint256 threshold_,
        uint256 discountBps_,
        uint256 duration_,
        uint256 vesting_
    ) internal pure returns (string memory) {
        return _wrapActions(_launchAction(threshold_, discountBps_, duration_, vesting_));
    }

    /// @notice Wrap action objects in the sendActions argument schema.
    ///
    /// @param  actions_ Comma-separated JSON action objects
    /// @return string   JSON batch arguments
    function _wrapActions(string memory actions_) internal pure returns (string memory) {
        return
            string.concat(
                '{"functions":[{"name":"sendActions","args":{"actions":[',
                actions_,
                "]}}]}"
            );
    }

    /// @notice Encode one launch action with the supplied pricing and timing settings.
    ///
    /// @param  threshold_   Minimum launch spot price in PRICE units
    /// @param  discountBps_ Maximum discount in basis points
    /// @param  duration_    Market duration in seconds
    /// @param  vesting_     Vesting period in seconds
    /// @return string       JSON action object
    function _launchAction(
        uint256 threshold_,
        uint256 discountBps_,
        uint256 duration_,
        uint256 vesting_
    ) internal pure returns (string memory) {
        return
            string.concat(
                '{"action":"launchMarket","auctioneer":"',
                vm.toString(_AUCTIONEER),
                '","quoteToken":"external.tokens.USDe","capacityOhm":"1000000000000",',
                '"backingUsdPerOhm":"12000000000000000000",',
                '"minLaunchSpotQuotePerOhm":"',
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

    /// @notice Substitute a quote token address or key in the batch arguments.
    ///
    /// @param  args_ JSON batch arguments using the default quote token
    /// @param  quote_ Replacement quote token address or environment key
    /// @return string Updated JSON batch arguments
    function _withQuoteToken(
        string memory args_,
        string memory quote_
    ) internal pure returns (string memory) {
        return
            vm.replace(
                args_,
                '"quoteToken":"external.tokens.USDe"',
                string.concat('"quoteToken":"', quote_, '"')
            );
    }
}
