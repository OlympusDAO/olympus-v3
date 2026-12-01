// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

// Interfaces
import {IERC4626} from "@openzeppelin-5.7.0/interfaces/IERC4626.sol";
import {IERC20} from "@openzeppelin-5.7.0/token/ERC20/IERC20.sol";
import {IUniswapV3Factory} from "@uniswap-v3-core-1.0.1/interfaces/IUniswapV3Factory.sol";
import {IUniswapV3Pool} from "@uniswap-v3-core-1.0.1/interfaces/IUniswapV3Pool.sol";
import {IUniswapV3PoolDerivedState} from "@uniswap-v3-core-1.0.1/interfaces/pool/IUniswapV3PoolDerivedState.sol";
import {INonfungiblePositionManager} from "@uniswap-v3-periphery-1.4.2/interfaces/INonfungiblePositionManager.sol";
import {AggregatorV2V3Interface, AggregatorV3Interface} from "src/interfaces/AggregatorV2V3Interface.sol";
import {IPRICEv2} from "src/modules/PRICE/IPRICE.v2.sol";
import {IPriceConfigv2} from "src/policies/interfaces/IPriceConfigv2.sol";
import {ITimelockQueue} from "src/policies/interfaces/utils/ITimelockQueue.sol";

// Libraries
import {Safe} from "@safe-utils-0.0.23/Safe.sol";
import {TickMath} from "@uniswap-v3-core-1.0.1/libraries/TickMath.sol";
import {FullMath} from "src/libraries/FullMath.sol";
import {SubKeycode} from "src/Submodules.sol";

// Contracts
import {Test} from "@forge-std-1.16.2/Test.sol";
import {OwnerManager} from "safe-smart-account/base/OwnerManager.sol";
import {ChainlinkPriceFeeds} from "src/modules/PRICE/submodules/feeds/ChainlinkPriceFeeds.sol";
import {UniswapV3Price} from "src/modules/PRICE/submodules/feeds/UniswapV3Price.sol";
import {OlympusHeart} from "src/policies/Heart.sol";
import {PriceConfigv2} from "src/policies/price/PriceConfig.v2.sol";
import {PriceConfigV2Batch} from "src/scripts/ops/batches/PriceConfigV2Batch.sol";
import {UniswapV3PositionBatch} from "src/scripts/ops/batches/UniswapV3PositionBatch.sol";

contract PriceConfigV2BatchHarness is PriceConfigV2Batch {
    function calls() external view returns (address[] memory, bytes[] memory) {
        return (_batchTargets, _batchData);
    }
}

contract UniswapV3PositionBatchHarness is UniswapV3PositionBatch {
    function setArgs(string calldata args_) external {
        _argsFile = args_;
    }

    function executeSafeBatch() external returns (bool) {
        return
            Safe.simulateTransactionsMultiSigNoSign(
                _multiSig,
                _batchTargets,
                _batchData,
                OwnerManager(_owner).getOwners()
            );
    }
}

contract OhmSusdeMigrationForkTest is Test {
    uint256 internal constant FORK_BLOCK = 26_527_096;
    uint256 internal constant DRAIN_FORK_BLOCK = 26_527_286;
    address internal constant DAO = 0x245cc372C84B3645Bf0Ffe6538620B04a217988B;
    address internal constant OHM = 0x64aa3364F17a4D01c6f1751Fd97C2BD3D7e7f1D5;
    address internal constant USDE = 0x4c9EDD5852cd905f086C759E8383e09bff1E68B3;
    address internal constant SUSDE = 0x9D39A5DE30e57443BfF2A8307A4256c8797A3497;
    address internal constant SUSDS = 0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD;
    IUniswapV3Pool internal constant OLD_POOL =
        IUniswapV3Pool(0x0858e2B0F9D75f7300B38D64482aC2C8DF06a755);
    IUniswapV3Factory internal constant FACTORY =
        IUniswapV3Factory(0x1F98431c8aD98523631AE4a59f267346ea31F984);
    INonfungiblePositionManager internal constant POSITIONS =
        INonfungiblePositionManager(0xC36442b4a4522E871399CD717aBDD847Ab11FE88);
    PriceConfigv2 internal constant CONFIG =
        PriceConfigv2(0x5c69f61D384e41b55699C3B10523Ed81c5ef9cbd);
    OlympusHeart internal constant HEART = OlympusHeart(0x5824850D8A6E46a473445a5AF214C7EbD46c5ECB);
    uint256 internal constant OLD_POSITION_ID = 954195;
    uint24 internal constant NEW_POOL_FEE = 3000;

    struct Round {
        address feed;
        uint80 id;
        int256 answer;
        uint256 startedAt;
        uint256 updatedAt;
        uint80 answeredInRound;
    }

    string internal constant _PRICE_ARGS =
        "src/scripts/ops/batches/args/PriceConfigV2_OhmSusdeReplace.json";
    string internal constant _SEED_ARGS =
        "src/scripts/ops/batches/args/OhmSusdeLiquidity_Seed.json";
    string internal constant _WITHDRAW_ARGS =
        "src/scripts/ops/batches/args/OhmSusdeLiquidity_Withdraw.json";
    string internal constant _MINT_ARGS =
        "src/scripts/ops/batches/args/OhmSusdeLiquidity_Mint.json";
    IPRICEv2 internal _price;
    uint256 internal _forkTimestamp;
    Round[] internal _rounds;
    mapping(address => bool) internal _capturedFeed;

    function _selectFork(uint256 blockNumber_) internal {
        vm.createSelectFork("mainnet", blockNumber_);
        _price = IPRICEv2(address(CONFIG.PRICE()));
        _forkTimestamp = block.timestamp;
    }

    function test_givenLegacyOhmFeeds_whenDaoDrainsOldPool_heartbeatsContinuePastTimelockDelay()
        public
    {
        _selectFork(DRAIN_FORK_BLOCK);
        _captureOracleRounds();
        IUniswapV3Pool newPool = _seedReplacementPool();
        uint256 drainedAt = vm.getBlockTimestamp();
        _advanceTime(drainedAt);
        bytes memory oldFeeds = _price.getAssetData(OHM).feeds;
        uint256 beforeDrain = _assertPriceWithoutOldQuote("Before draining old pool", 4);

        _migrateOldPosition(newPool);
        uint256 afterDrain = _assertPriceWithoutOldQuote("Immediately after drain", 4);
        assertEq(
            afterDrain,
            beforeDrain,
            "Draining the old position must not change the aggregate"
        );

        // An unchanged feed array models the period before any queued update takes effect.
        // Four scheduled beats cover the one-day delay and the next beat after that.
        for (uint256 i; i < 4; ++i) {
            uint256 nextBeat = HEART.lastBeat() + HEART.frequency();
            _advanceTime(vm.getBlockTimestamp() > nextBeat ? vm.getBlockTimestamp() : nextBeat);
            uint256 expected = _assertPriceWithoutOldQuote("Heartbeat with drained old pool", 4);
            _beat(address(OLD_POOL), expected);
            emit log_named_uint("Seconds since drain", vm.getBlockTimestamp() - drainedAt);
        }

        assertGe(
            vm.getBlockTimestamp(),
            drainedAt + CONFIG.timelockDelay(),
            "The heartbeat rehearsal must cover the full notice period"
        );
        assertEq(
            _price.getAssetData(OHM).feeds,
            oldFeeds,
            "Live OHM feed array must remain in place"
        );
        assertEq(OLD_POOL.liquidity(), 0, "Old pool must remain empty throughout the rehearsal");
    }

    function test_givenQueuedFeedUpdate_whenLiquidityMigrates_heartbeatsContinue() public {
        _selectFork(FORK_BLOCK);
        _fundSusde();
        _runLiquidityBatch(_SEED_ARGS);
        vm.warp(_forkTimestamp + 12);
        // The next in-range mint activates the observation ring in a later block.
        _runLiquidityBatch(_SEED_ARGS);
        IUniswapV3Pool newPool = IUniswapV3Pool(FACTORY.getPool(OHM, SUSDE, NEW_POOL_FEE));
        (, , , uint16 cardinality, , , ) = newPool.slot0();
        assertGe(cardinality, 128, "Replacement pool must have the expanded observation ring");

        _advanceTime(_forkTimestamp + 1500);
        uint64 actionId = _simulateAndQueue(_PRICE_ARGS, 3);
        _assertEthenaPrices();
        _captureOracleRounds();

        _advanceTime(CONFIG.getQueuedAction(actionId).executableAt);
        uint256 initialPrice = _assertPriceWithoutOldQuote("Original configuration", 4);
        _beat(address(OLD_POOL), initialPrice);
        assertGt(OLD_POOL.liquidity(), 0, "Old pool must keep its liquidity until cutover");
        bytes memory originalFeeds = _price.getAssetData(OHM).feeds;
        _execute(actionId);
        _assertPoolRemoved(originalFeeds, address(newPool));

        _advanceTime(HEART.lastBeat() + HEART.frequency());
        uint256 cutoverPrice = _price.getPrice(OHM);
        emit log_named_decimal_uint("OHM/USD after the oracle cutover", cutoverPrice, 18);
        _beat(address(newPool), cutoverPrice);

        uint128 seedLiquidity = newPool.liquidity();
        uint256 approvedOhm = IERC20(OHM).allowance(DAO, address(POSITIONS));
        uint256 approvedSusde = IERC20(SUSDE).allowance(DAO, address(POSITIONS));
        _withdrawAndMint(newPool, false);
        assertGt(OLD_POOL.liquidity(), 0, "First tranche must leave old liquidity");
        assertEq(_price.getPrice(OHM), cutoverPrice, "First tranche must preserve OHM pricing");
        _advanceTime(HEART.lastBeat() + HEART.frequency());
        cutoverPrice = _price.getPrice(OHM);
        _beat(address(newPool), cutoverPrice);

        uint256 migrationPosition = _withdrawAndMint(newPool, true);
        (, , , , , , , uint128 oldLiquidity, , , , ) = POSITIONS.positions(OLD_POSITION_ID);
        assertEq(oldLiquidity, 0, "Source NFT must be fully withdrawn");
        assertEq(OLD_POOL.liquidity(), 0, "Old pool must have no active liquidity");
        assertEq(
            POSITIONS.ownerOf(migrationPosition),
            DAO,
            "Replacement NFT must belong to the DAO"
        );
        assertGt(
            newPool.liquidity(),
            seedLiquidity,
            "Replacement pool must gain in-range liquidity"
        );
        assertEq(
            IERC20(OHM).allowance(DAO, address(POSITIONS)),
            approvedOhm,
            "OHM allowance must be restored"
        );
        assertEq(
            IERC20(SUSDE).allowance(DAO, address(POSITIONS)),
            approvedSusde,
            "sUSDe allowance must be restored"
        );
        assertEq(
            _price.getPrice(OHM),
            cutoverPrice,
            "Withdrawing the old position changed OHM price"
        );

        _advanceTime(HEART.lastBeat() + HEART.frequency());
        _beat(address(newPool), _price.getPrice(OHM));
    }

    function _withdrawAndMint(
        IUniswapV3Pool newPool_,
        bool finalTranche_
    ) internal returns (uint256 tokenId_) {
        uint256 poolSusdeBefore = IERC20(SUSDE).balanceOf(address(newPool_));
        uint256 daoSusdeBefore = IERC20(SUSDE).balanceOf(DAO);
        uint256 daoSusdsBefore = IERC20(SUSDS).balanceOf(DAO);
        (, , , , , , , uint128 liquidityBefore, , , , ) = POSITIONS.positions(OLD_POSITION_ID);
        // The checked-in args withdraw 50%. Reread the remainder when building the 100% proposal.
        // forge-lint: disable-next-line(unsafe-cheatcode)
        string memory args = vm.readFile(_WITHDRAW_ARGS);
        if (finalTranche_)
            args = vm.replace(args, '"liquidityPercent": 5000', '"liquidityPercent": 10000');
        _executeLiquidityBatch(args);

        // Uniswap liquidity is an integer. First withdrawal floors 50%, leaving any odd unit.
        (, , , , , , , uint128 remaining, , , , ) = POSITIONS.positions(OLD_POSITION_ID);
        assertEq(
            remaining,
            finalTranche_ ? 0 : liquidityBefore - liquidityBefore / 2,
            "Withdraw the tranche's percentage of the available liquidity"
        );
        assertEq(IERC20(SUSDE).balanceOf(DAO), daoSusdeBefore, "Withdraw must not spend sUSDe");

        tokenId_ = _runLiquidityBatch(_MINT_ARGS);

        // The 18-decimal sUSDe comes from the Safe. The first tranche collects all accrued fees.
        uint256 mintIn = IERC20(SUSDE).balanceOf(address(newPool_)) - poolSusdeBefore;
        assertGt(mintIn, 0, "Destination must receive prefunded sUSDe");
        assertEq(IERC20(SUSDE).balanceOf(DAO), daoSusdeBefore - mintIn, "Safe must fund the mint");
        assertEq(
            IERC20(SUSDS).balanceOf(DAO) - daoSusdsBefore,
            finalTranche_ ? 0.002631793190020391e18 : 45.390564038597628403e18,
            "The Safe must retain this tranche's sUSDS principal and any fees"
        );
    }

    function _simulateAndQueue(
        string memory args_,
        uint256 expectedCalls_
    ) internal returns (uint64) {
        uint64 nextId = CONFIG.nextActionId();
        PriceConfigV2BatchHarness batch = new PriceConfigV2BatchHarness();
        // Loading the address book and simulating multiple transactions can exceed the fork's gas cap.
        vm.pauseGasMetering();
        batch.configure(true, args_, "");
        vm.resumeGasMetering();
        assertEq(CONFIG.nextActionId(), nextId, "Safe simulation must roll back the preview");
        (address[] memory targets, bytes[] memory calls) = batch.calls();
        return _queue(targets, calls, expectedCalls_);
    }

    function _runLiquidityBatch(string memory args_) internal returns (uint256 tokenId_) {
        uint256 existingPositions = POSITIONS.balanceOf(DAO);
        // forge-lint: disable-next-line(unsafe-cheatcode)
        _executeLiquidityBatch(vm.readFile(args_));
        assertEq(POSITIONS.balanceOf(DAO), existingPositions + 1, "Safe must receive one NFT");
        return POSITIONS.tokenOfOwnerByIndex(DAO, existingPositions);
    }

    function _executeLiquidityBatch(string memory args_) internal {
        UniswapV3PositionBatchHarness batch = new UniswapV3PositionBatchHarness();
        // Each checked-in file requires a reviewed deadline. Set it relative to the fork clock.
        batch.setArgs(
            vm.replace(
                args_,
                '"deadline": 0',
                string.concat('"deadline": ', vm.toString(vm.getBlockTimestamp() + 1 hours))
            )
        );
        vm.pauseGasMetering();
        batch.configure(true, "", "");
        vm.resumeGasMetering();

        assertTrue(batch.executeSafeBatch(), "Liquidity MultiSend must pass through the DAO Safe");
    }

    function _queue(
        address[] memory targets_,
        bytes[] memory calls_,
        uint256 expectedCalls_
    ) internal returns (uint64 actionId) {
        assertEq(targets_.length, expectedCalls_, "Unexpected Safe batch length");
        bytes memory liveFeeds = _price.getAssetData(OHM).feeds;
        actionId = CONFIG.nextActionId();
        for (uint256 i; i < targets_.length; ++i) {
            bool isQueueCall = i == targets_.length - 1;
            assertEq(targets_[i], address(CONFIG), "Safe call must target PriceConfig");
            assertEq(
                bytes4(calls_[i]),
                isQueueCall
                    ? IPriceConfigv2.queueUpdateAsset.selector
                    : IPriceConfigv2.addAsset.selector,
                "Expected asset admission followed by the queued OHM update"
            );
            bytes memory result = _callAsDao(targets_[i], calls_[i]);
            if (isQueueCall)
                assertEq(abi.decode(result, (uint64)), actionId, "Queued action ID mismatch");
        }
        ITimelockQueue.QueuedAction memory action = CONFIG.getQueuedAction(actionId);
        assertEq(CONFIG.timelockDelay(), 1 days, "Expected a one-day PriceConfig delay");
        assertEq(action.executableAt, vm.getBlockTimestamp() + 1 days, "Notice period mismatch");
        assertEq(action.expiresAt, action.executableAt + 7 days, "Execution window mismatch");
        assertEq(_price.getAssetData(OHM).feeds, liveFeeds, "Queueing changed live feeds");

        vm.expectRevert(
            abi.encodeWithSelector(
                ITimelockQueue.ITimelockQueue_ActionNotReady.selector,
                actionId,
                action.executableAt
            )
        );
        CONFIG.executeQueuedAction(actionId);
    }

    function _callAsDao(
        address target_,
        bytes memory call_
    ) internal returns (bytes memory result_) {
        vm.prank(DAO);
        (bool success, bytes memory result) = target_.call(call_);
        if (!success) {
            assembly ("memory-safe") {
                revert(add(result, 32), mload(result))
            }
        }
        return result;
    }

    function _execute(uint64 actionId_) internal {
        IPRICEv2.Asset memory before_ = _price.getAssetData(OHM);
        vm.prank(makeAddr("permissionlessExecutor"));
        CONFIG.executeQueuedAction(actionId_);
        assertTrue(CONFIG.getQueuedAction(actionId_).executed, "Action must be marked executed");
        _assertObservationsPreserved(before_);
    }

    function _assertEthenaPrices() internal view {
        uint256 usdePrice = _price.getPrice(USDE);
        assertApproxEqRel(usdePrice, 1e18, 0.01e18, "USDe should price near one dollar");
        // 18-decimal USDe per sUSDe × 18-decimal USD per USDe / 1e18 = USD per sUSDe.
        uint256 expectedSusde = FullMath.mulDiv(
            IERC4626(SUSDE).convertToAssets(1e18),
            usdePrice,
            1e18
        );
        assertEq(_price.getPrice(SUSDE), expectedSusde, "sUSDe must derive its value from USDe");
    }

    function _seedReplacementPool() internal returns (IUniswapV3Pool pool_) {
        pool_ = IUniswapV3Pool(FACTORY.createPool(OHM, SUSDE, NEW_POOL_FEE));
        // Seed near the fork's OHM price. 14.475 USD/OHM / 1.26 USD/sUSDe × 1e9 =
        // 11.49e9 raw sUSDe units per raw OHM unit. Tick 231657 approximates this ratio.
        pool_.initialize(TickMath.getSqrtRatioAtTick(231657));
        pool_.increaseObservationCardinalityNext(128);

        // Provide the new quote asset for the rehearsal. The withdrawn sUSDS stays with the DAO.
        _fundSusde();
        vm.startPrank(DAO);
        IERC20(SUSDE).approve(address(POSITIONS), type(uint256).max);
        IERC20(OHM).approve(address(POSITIONS), type(uint256).max);
        vm.stopPrank();

        _mintNewPosition(100e9, 1_500e18);
        vm.warp(_forkTimestamp + 12);
        // An in-range liquidity change in the next block activates the expanded observation ring.
        _mintNewPosition(100e9, 1_500e18);
    }

    function _fundSusde() internal {
        deal(USDE, DAO, 10_000_000e18);
        vm.startPrank(DAO);
        IERC20(USDE).approve(SUSDE, 10_000_000e18);
        IERC4626(SUSDE).deposit(10_000_000e18, DAO);
        vm.stopPrank();
    }

    function _mintNewPosition(uint256 ohmAmount_, uint256 susdeAmount_) internal returns (uint256) {
        vm.prank(DAO);
        (, uint128 liquidity, uint256 ohmUsed, ) = POSITIONS.mint(
            INonfungiblePositionManager.MintParams({
                token0: OHM,
                token1: SUSDE,
                fee: NEW_POOL_FEE,
                tickLower: 228000,
                tickUpper: 236040,
                amount0Desired: ohmAmount_,
                amount1Desired: susdeAmount_,
                amount0Min: 0,
                amount1Min: 0,
                recipient: DAO,
                deadline: vm.getBlockTimestamp()
            })
        );
        assertGt(liquidity, 0, "Replacement position must hold liquidity");
        return ohmUsed;
    }

    function _migrateOldPosition(IUniswapV3Pool newPool_) internal {
        assertEq(POSITIONS.ownerOf(OLD_POSITION_ID), DAO, "Old LP NFT owner mismatch");
        (, , , , , , , uint128 oldLiquidity, , , , ) = POSITIONS.positions(OLD_POSITION_ID);
        assertGt(oldLiquidity, 0, "Old position must be funded");
        assertEq(
            oldLiquidity,
            OLD_POOL.liquidity(),
            "Old position must cover all active liquidity"
        );
        vm.startPrank(DAO);
        POSITIONS.decreaseLiquidity(
            INonfungiblePositionManager.DecreaseLiquidityParams(
                OLD_POSITION_ID,
                oldLiquidity,
                0,
                0,
                vm.getBlockTimestamp()
            )
        );
        (uint256 ohmReceived, ) = POSITIONS.collect(
            INonfungiblePositionManager.CollectParams(
                OLD_POSITION_ID,
                DAO,
                type(uint128).max,
                type(uint128).max
            )
        );
        vm.stopPrank();
        assertGt(ohmReceived, 0, "Old pool withdrawal must return OHM");
        assertEq(OLD_POOL.liquidity(), 0, "Old pool must have no active liquidity");
        uint128 seedLiquidity = newPool_.liquidity();
        // Uniswap can round down the liquidity corresponding to a supplied token amount.
        assertApproxEqAbs(
            _mintNewPosition(ohmReceived, IERC20(SUSDE).balanceOf(DAO)),
            ohmReceived,
            1,
            "Replacement must use the withdrawn OHM"
        );
        assertGt(newPool_.liquidity(), seedLiquidity, "Replacement liquidity must increase");
    }

    function _assertObservationsPreserved(IPRICEv2.Asset memory before_) internal view {
        IPRICEv2.Asset memory after_ = _price.getAssetData(OHM);
        assertEq(after_.strategy, before_.strategy, "OHM strategy changed");
        assertEq(
            after_.movingAverageDuration,
            before_.movingAverageDuration,
            "OHM MA duration changed"
        );
        assertEq(after_.useMovingAverage, before_.useMovingAverage, "OHM use-MA flag changed");
        assertEq(
            after_.storeMovingAverage,
            before_.storeMovingAverage,
            "OHM store-MA flag changed"
        );
        assertEq(after_.nextObsIndex, before_.nextObsIndex, "OHM observation index changed");
        assertEq(
            after_.lastObservationTime,
            before_.lastObservationTime,
            "OHM observation time changed"
        );
        assertEq(after_.cumulativeObs, before_.cumulativeObs, "OHM observation sum changed");
        assertEq(after_.obs, before_.obs, "OHM observation history changed");

        assertTrue(_price.isAssetApproved(SUSDS), "sUSDS must remain priced for existing users");
    }

    function _assertPoolRemoved(bytes memory original_, address newPool_) internal view {
        IPRICEv2.Component[] memory original = abi.decode(original_, (IPRICEv2.Component[]));
        IPRICEv2.Component[] memory feeds = _ohmFeeds();
        assertEq(feeds.length, original.length, "Expected original feed count after removal");
        assertEq(abi.encode(feeds[0]), abi.encode(original[0]), "First WETH feed changed");
        assertEq(abi.encode(feeds[1]), abi.encode(original[1]), "Second WETH feed changed");
        assertEq(abi.encode(feeds[2]), abi.encode(original[3]), "Chainlink feed changed");
        _assertNewPoolFeed(feeds[3], newPool_);
    }

    function _assertNewPoolFeed(IPRICEv2.Component memory feed_, address newPool_) internal pure {
        assertEq(SubKeycode.unwrap(feed_.target), "PRICE.UNIV3", "Wrong submodule");
        assertEq(feed_.selector, UniswapV3Price.getTokenTWAP.selector, "Wrong TWAP selector");
        UniswapV3Price.UniswapV3Params memory params = abi.decode(
            feed_.params,
            (UniswapV3Price.UniswapV3Params)
        );
        assertEq(address(params.pool), newPool_, "Wrong replacement pool");
        assertEq(params.observationWindowSeconds, 1500, "Wrong TWAP window");
    }

    function _ohmFeeds() internal view returns (IPRICEv2.Component[] memory) {
        return abi.decode(_price.getAssetData(OHM).feeds, (IPRICEv2.Component[]));
    }

    function _assertPriceWithoutOldQuote(
        string memory stage_,
        uint256 feedCount_
    ) internal returns (uint256 aggregate) {
        IPRICEv2.Component[] memory feeds = _ohmFeeds();
        assertEq(feeds.length, feedCount_, "Unexpected number of configured OHM feeds");
        assertEq(
            address(abi.decode(feeds[2].params, (UniswapV3Price.UniswapV3Params)).pool),
            address(OLD_POOL),
            "Old pool must still be configured"
        );

        emit log_string(stage_);
        uint256 sum;
        uint256 retiringQuote;
        for (uint256 i; i < feeds.length; ++i) {
            uint256 quote = _readFeed(feeds[i]);
            assertGt(quote, 0, "Each configured OHM feed must return a nonzero quote");
            emit log_named_decimal_uint("Raw OHM feed", quote, 18);
            if (i == 2) retiringQuote = quote;
            else sum += quote;
        }

        // All quotes use 18-decimal USD units. The arithmetic mean floors the 18-decimal result.
        uint256 expected = sum / (feeds.length - 1);
        assertGt(retiringQuote, (expected * 10_300) / 10_000, "Retired quote must be an outlier");
        aggregate = _price.getPrice(OHM);
        assertEq(aggregate, expected, "OHM price must average the quotes excluding the old pool");
        emit log_named_decimal_uint("Aggregate OHM/USD", aggregate, 18);
    }

    function _readFeed(IPRICEv2.Component memory feed_) internal view returns (uint256) {
        address submodule = address(CONFIG.PRICE().getSubmoduleForKeycode(feed_.target));
        (bool success, bytes memory result) = submodule.staticcall(
            abi.encodeWithSelector(feed_.selector, OHM, uint8(18), feed_.params)
        );
        assertTrue(success, "Direct feed read failed");
        return abi.decode(result, (uint256));
    }

    function _beat(address expectedPool_, uint256 expectedPrice_) internal {
        IPRICEv2.Asset memory before_ = _price.getAssetData(OHM);
        uint48 lastBeat = HEART.lastBeat();
        (, uint256 stakingEpochBefore, , ) = HEART.distributor().staking().epoch();
        vm.expectCall(
            expectedPool_,
            abi.encodeWithSelector(IUniswapV3PoolDerivedState.observe.selector)
        );
        vm.prank(makeAddr("keeper"));
        HEART.beat();
        IPRICEv2.Asset memory after_ = _price.getAssetData(OHM);
        assertEq(after_.obs[before_.nextObsIndex], expectedPrice_, "Wrong stored OHM observation");
        (, uint256 stakingEpochAfter, , ) = HEART.distributor().staking().epoch();
        assertGt(HEART.lastBeat(), lastBeat, "Heartbeat must advance");
        assertEq(
            after_.lastObservationTime,
            vm.getBlockTimestamp(),
            "Heartbeat must store an OHM observation"
        );
        assertEq(
            after_.nextObsIndex,
            (uint256(before_.nextObsIndex) + 1) % before_.numObservations,
            "Heartbeat must advance the moving-average ring"
        );
        assertEq(stakingEpochAfter, stakingEpochBefore + 1, "Heartbeat must rebase staking");
    }

    function _captureOracleRounds() internal {
        address[] memory assets = _price.getAssets();
        for (uint256 i; i < assets.length; ++i) {
            IPRICEv2.Component[] memory feeds = abi.decode(
                _price.getAssetData(assets[i]).feeds,
                (IPRICEv2.Component[])
            );
            for (uint256 j; j < feeds.length; ++j) {
                if (SubKeycode.unwrap(feeds[j].target) != "PRICE.CHAINLINK") continue;
                if (feeds[j].selector == ChainlinkPriceFeeds.getOneFeedPrice.selector) {
                    _captureRound(
                        abi.decode(feeds[j].params, (ChainlinkPriceFeeds.OneFeedParams)).feed
                    );
                } else {
                    ChainlinkPriceFeeds.TwoFeedParams memory params = abi.decode(
                        feeds[j].params,
                        (ChainlinkPriceFeeds.TwoFeedParams)
                    );
                    _captureRound(params.firstFeed);
                    _captureRound(params.secondFeed);
                }
            }
        }
    }

    function _captureRound(AggregatorV2V3Interface feed_) internal {
        if (_capturedFeed[address(feed_)]) return;
        _capturedFeed[address(feed_)] = true;
        (
            uint80 id,
            int256 answer,
            uint256 startedAt,
            uint256 updatedAt,
            uint80 answeredInRound
        ) = feed_.latestRoundData();
        _rounds.push(Round(address(feed_), id, answer, startedAt, updatedAt, answeredInRound));
    }

    function _advanceTime(uint256 timestamp_) internal {
        vm.warp(timestamp_);
        // A warp does not run off-chain oracles. Hold fork answers and their ages constant
        // while advancing time. The on-chain feed thresholds and strategy stay intact.
        uint256 elapsed = timestamp_ - _forkTimestamp;
        for (uint256 i; i < _rounds.length; ++i) {
            Round memory round = _rounds[i];
            vm.mockCall(
                round.feed,
                abi.encodeCall(AggregatorV3Interface.latestRoundData, ()),
                abi.encode(
                    round.id,
                    round.answer,
                    round.startedAt + elapsed,
                    round.updatedAt + elapsed,
                    round.answeredInRound
                )
            );
        }
    }
}
