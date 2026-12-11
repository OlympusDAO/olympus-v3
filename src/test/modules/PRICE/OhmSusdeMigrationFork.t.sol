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
    function calls() external view returns (address[] memory, bytes[] memory) {
        return (_batchTargets, _batchData);
    }
}

contract OhmSusdeMigrationForkTest is Test {
    uint256 internal constant FORK_BLOCK = 26_527_096;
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
    string internal constant _PREPARE_ARGS =
        "src/scripts/ops/batches/args/OhmSusdeLiquidity_Prepare_Example.json";
    IPRICEv2 internal _price;
    Safe.Client internal _daoSafe;
    uint256 internal _forkTimestamp;
    Round[] internal _rounds;
    mapping(address => bool) internal _capturedFeed;

    function test_givenPreparedPool_whenOhmFeedIsReplaced_heartbeatsContinue() public {
        vm.createSelectFork("mainnet", FORK_BLOCK);
        _price = IPRICEv2(address(CONFIG.PRICE()));
        _forkTimestamp = block.timestamp;
        Safe.initialize(_daoSafe, DAO);
        bytes memory originalFeeds = _price.getAssetData(OHM).feeds;

        IUniswapV3Pool newPool = _seedReplacementPool();
        (, , , uint16 cardinality, , , ) = newPool.slot0();
        assertGe(cardinality, 128, "Replacement pool must have the expanded observation ring");
        assertFalse(_price.isAssetApproved(USDE), "Pool preparation must not configure USDe");
        assertFalse(_price.isAssetApproved(SUSDE), "Pool preparation must not configure sUSDe");
        assertEq(
            _price.getAssetData(OHM).feeds,
            originalFeeds,
            "Pool preparation must preserve OHM feeds"
        );

        vm.warp(_forkTimestamp + 1500);
        uint64 actionId = _queuePriceUpdate(originalFeeds, newPool);
        _assertEthenaPrices();
        _captureOracleRounds();

        _advanceTime(CONFIG.getQueuedAction(actionId).executableAt);
        IPRICEv2.Asset memory beforeCutover = _price.getAssetData(OHM);
        vm.prank(makeAddr("permissionlessExecutor"));
        CONFIG.executeQueuedAction(actionId);
        assertTrue(CONFIG.getQueuedAction(actionId).executed, "Action must be marked executed");
        _assertOhmFeedReplaced(beforeCutover, newPool);

        for (uint256 i; i < 3; ++i) {
            uint256 nextBeat = HEART.lastBeat() + HEART.frequency();
            uint256 now_ = vm.getBlockTimestamp();
            _advanceTime(now_ > nextBeat ? now_ : nextBeat);
            _beat(newPool);
        }
    }

    function _queuePriceUpdate(
        bytes memory liveFeeds_,
        IUniswapV3Pool pool_
    ) internal returns (uint64 actionId) {
        actionId = CONFIG.nextActionId();
        PriceConfigV2BatchHarness batch = new PriceConfigV2BatchHarness();
        // Loading the address book and simulating multiple transactions can exceed the fork's gas cap.
        vm.pauseGasMetering();
        batch.sendActions(true, _PRICE_ARGS, "");
        vm.resumeGasMetering();
        assertEq(CONFIG.nextActionId(), actionId, "Safe simulation must roll back the preview");
        (address[] memory targets, bytes[] memory calls) = batch.calls();

        assertEq(targets.length, 4, "Unexpected PRICE batch length");
        for (uint256 i; i < 2; ++i) {
            assertEq(targets[i], address(CONFIG), "Asset admission must target PriceConfig");
            assertEq(
                bytes4(calls[i]),
                IPriceConfigv2.addAsset.selector,
                "USDe and sUSDe must be admitted before the TWAP check"
            );
        }
        assertEq(
            targets[2],
            address(CONFIG.PRICE().getSubmoduleForKeycode(SubKeycode.wrap("PRICE.UNIV3"))),
            "TWAP check must target the installed Uniswap v3 submodule"
        );
        assertEq(
            calls[2],
            abi.encodeCall(
                UniswapV3Price.getTokenTWAP,
                (OHM, _price.decimals(), abi.encode(UniswapV3Price.UniswapV3Params(pool_, 1500)))
            ),
            "TWAP check must use the replacement pool and a 1500-second lookback"
        );
        assertEq(targets[3], address(CONFIG), "OHM update must target PriceConfig");
        assertEq(
            bytes4(calls[3]),
            IPriceConfigv2.queueUpdateAsset.selector,
            "OHM update must be queued after the TWAP check"
        );
        _executeDaoBatch(targets, calls);
        assertEq(CONFIG.nextActionId(), actionId + 1, "Expected exactly one queued action");
        ITimelockQueue.QueuedAction memory action = CONFIG.getQueuedAction(actionId);
        assertEq(CONFIG.timelockDelay(), 1 days, "Expected a one-day PriceConfig delay");
        assertEq(action.executableAt, vm.getBlockTimestamp() + 1 days, "Notice period mismatch");
        assertEq(_price.getAssetData(OHM).feeds, liveFeeds_, "Queueing changed live OHM feeds");
    }

    function _preparePool(IUniswapV3Pool pool_) internal {
        (, , , uint16 cardinalityBefore, uint16 targetBefore, , ) = pool_.slot0();
        assertEq(targetBefore, 1, "Fresh pool must start with a one-slot observation target");
        uint128 liquidityBefore = pool_.liquidity();
        uint256 ohmBefore = IERC20(OHM).balanceOf(address(pool_));
        uint256 susdeBefore = IERC20(SUSDE).balanceOf(address(pool_));
        UniswapV3PositionBatchHarness batch = new UniswapV3PositionBatchHarness();
        vm.pauseGasMetering();
        batch.sendActions(true, _PREPARE_ARGS, "");
        vm.resumeGasMetering();

        (, , , , uint16 targetAfterPreview, , ) = pool_.slot0();
        assertEq(targetAfterPreview, targetBefore, "Preparation dry run must roll back the target");
        (address[] memory targets, bytes[] memory calls) = batch.calls();
        _executeDaoBatch(targets, calls);
        (, , , uint16 cardinalityAfter, uint16 targetAfter, , ) = pool_.slot0();
        assertEq(targetAfter, 128, "Preparation must raise the observation target to 128");
        assertEq(
            cardinalityAfter,
            cardinalityBefore,
            "Preparation must leave active slots unchanged"
        );
        assertEq(pool_.liquidity(), liquidityBefore, "Preparation must preserve active liquidity");
        assertEq(IERC20(OHM).balanceOf(address(pool_)), ohmBefore, "Preparation must preserve OHM");
        assertEq(
            IERC20(SUSDE).balanceOf(address(pool_)),
            susdeBefore,
            "Preparation must preserve sUSDe"
        );
    }

    function _executeDaoBatch(address[] memory targets_, bytes[] memory calls_) internal {
        assertTrue(
            Safe.simulateTransactionsMultiSigNoSign(
                _daoSafe,
                targets_,
                calls_,
                OwnerManager(DAO).getOwners()
            ),
            "DAO Safe batch must succeed"
        );
    }

    function _assertEthenaPrices() internal view {
        assertTrue(_price.isAssetApproved(USDE), "The PRICE batch must configure USDe");
        assertTrue(_price.isAssetApproved(SUSDE), "The PRICE batch must configure sUSDe");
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

        uint256 usdeAmount = 400_000e18;
        deal(USDE, DAO, usdeAmount);
        vm.startPrank(DAO);
        IERC20(USDE).approve(SUSDE, usdeAmount);
        IERC4626(SUSDE).deposit(usdeAmount, DAO);
        vm.stopPrank();

        // Seed enough sUSDe to meet the checked-in preparation balance floor.
        _mintNewPosition(21_000e9, 260_000e18);
        _preparePool(pool_);
        vm.warp(_forkTimestamp + 12);
        // An in-range liquidity change in the next block activates the expanded observation ring.
        _mintNewPosition(100e9, 1_500e18);
    }

    function _mintNewPosition(uint256 ohmAmount_, uint256 susdeAmount_) internal {
        vm.startPrank(DAO);
        IERC20(OHM).approve(address(POSITIONS), ohmAmount_);
        IERC20(SUSDE).approve(address(POSITIONS), susdeAmount_);
        (, uint128 liquidity, , ) = POSITIONS.mint(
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
        vm.stopPrank();
        assertGt(liquidity, 0, "Replacement position must hold liquidity");
    }

    function _assertOhmFeedReplaced(
        IPRICEv2.Asset memory before_,
        IUniswapV3Pool newPool_
    ) internal view {
        IPRICEv2.Component[] memory feeds = abi.decode(before_.feeds, (IPRICEv2.Component[]));
        assertEq(feeds.length, 4, "Expected four original OHM feeds");
        assertEq(
            address(abi.decode(feeds[2].params, (UniswapV3Price.UniswapV3Params)).pool),
            address(OLD_POOL),
            "Original OHM feeds must include OHM/sUSDS"
        );
        feeds[2] = feeds[3];
        feeds[3] = IPRICEv2.Component({
            target: SubKeycode.wrap("PRICE.UNIV3"),
            selector: UniswapV3Price.getTokenTWAP.selector,
            params: abi.encode(UniswapV3Price.UniswapV3Params(newPool_, 1500))
        });

        IPRICEv2.Asset memory after_ = _price.getAssetData(OHM);
        assertEq(after_.feeds, abi.encode(feeds), "OHM feeds must use the replacement pool");
        after_.feeds = before_.feeds;
        assertEq(
            keccak256(abi.encode(after_)),
            keccak256(abi.encode(before_)),
            "Cutover must preserve all other OHM price configuration and observations"
        );
        assertTrue(_price.isAssetApproved(SUSDS), "sUSDS must remain priced for existing users");
    }

    function _beat(IUniswapV3Pool pool_) internal {
        IPRICEv2.Asset memory before_ = _price.getAssetData(OHM);
        uint256 expectedPrice = _price.getPrice(OHM);
        uint48 lastBeat = HEART.lastBeat();
        (, uint256 stakingEpochBefore, , ) = HEART.distributor().staking().epoch();
        vm.expectCall(
            address(pool_),
            abi.encodeWithSelector(IUniswapV3PoolDerivedState.observe.selector)
        );
        vm.prank(makeAddr("keeper"));
        HEART.beat();
        IPRICEv2.Asset memory after_ = _price.getAssetData(OHM);
        assertEq(after_.obs[before_.nextObsIndex], expectedPrice, "Wrong stored OHM observation");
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
