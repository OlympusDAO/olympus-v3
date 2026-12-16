// SPDX-FileCopyrightText: Olympus Association
// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IBondAuctioneer} from "src/interfaces/IBondAuctioneer.sol";
import {IBondTeller} from "src/interfaces/IBondTeller.sol";
import {IERC20} from "src/interfaces/IERC20.sol";
import {IERC4626} from "src/interfaces/IERC4626.sol";
import {IPRICEv2} from "src/modules/PRICE/IPRICE.v2.sol";
import {IBondFixedTermTeller} from "src/test/lib/bonds/interfaces/IBondFixedTermTeller.sol";

// Libraries
import {Safe} from "@safe-utils-0.0.23/Safe.sol";
import {Bytes} from "@openzeppelin-5.7.0/utils/Bytes.sol";

// Contracts
import {Test} from "@forge-std-1.16.2/Test.sol";
import {OwnerManager} from "safe-smart-account/base/OwnerManager.sol";
import {Kernel, toKeycode} from "src/Kernel.sol";
import {BondAggregator} from "src/test/lib/bonds/BondAggregator.sol";
import {ReserveBondMarketBatchHarness} from "src/test/ops/ReserveBondMarketBatchHarness.sol";

/// @notice Mainnet fork tests for reserve bond batch execution through the DAO Safe.
contract ReserveBondMarketBatchForkTest is Test {
    using Safe for Safe.Client;

    address internal constant _SAFE = 0x245cc372C84B3645Bf0Ffe6538620B04a217988B;
    IERC20 internal constant _OHM = IERC20(0x64aa3364F17a4D01c6f1751Fd97C2BD3D7e7f1D5);
    IERC20 internal constant _USDE = IERC20(0x4c9EDD5852cd905f086C759E8383e09bff1E68B3);
    IERC4626 internal constant _SUSDE = IERC4626(0x9D39A5DE30e57443BfF2A8307A4256c8797A3497);
    address internal constant _TREASURY = 0xa8687A15D4BE32CC8F0a8a7B9704a4C3993D9613;
    uint256 internal constant _FORK_BLOCK = 26_555_091;
    uint256 internal constant _CAPACITY = 1_000e9;
    uint256 internal constant _USDE_PAID = 160e18;

    Safe.Client internal _safeClient;
    IBondAuctioneer internal _auctioneer;
    BondAggregator internal _aggregator;
    address internal _teller;

    /// @notice Select the pinned mainnet fork, deploy the V1.2 stack and mock launch prices.
    function setUp() public {
        // Keep the Safe's balance, Teller allowance, markets and fees reproducible.
        if (block.chainid != 1) vm.createSelectFork("mainnet", _FORK_BLOCK);
        else if (vm.getBlockNumber() != _FORK_BLOCK) vm.rollFork(_FORK_BLOCK);
        _safeClient.initialize(_SAFE);
        _deployAndRegisterBondStack();
        Kernel kernel = Kernel(0x2286d7f9639e8158FaD1169e76d1FbC38247f54b);
        IPRICEv2 price = IPRICEv2(address(kernel.getModuleForKeycode(toKeycode("PRICE"))));
        // Control pricing. Market, Safe, tokens and Teller use their deployed code.
        vm.mockCall(
            address(price),
            abi.encodeWithSignature("getPriceIn(address,address)", address(_OHM), address(_USDE)),
            abi.encode(16e18)
        );
        vm.mockCall(
            address(price),
            abi.encodeWithSignature("getPrice(address)", address(_USDE)),
            abi.encode(1e18)
        );
    }

    /// @notice Verify market creation, purchase, closure, staking and redemption through the V1.2 stack.
    function test_launchPurchaseCloseAndRedeem() public {
        // The V1.2 sale duration begins when the Safe executes, three hours after generation.
        uint256 purchaseTime = (vm.getBlockTimestamp() / 1 days + 2) * 1 days - 1 minutes;
        vm.warp(purchaseTime - 3 hours);
        uint256 marketId = _aggregator.marketCounter();
        ReserveBondMarketBatchHarness launch = _launchBatch(address(_auctioneer));
        vm.warp(purchaseTime);
        assertTrue(_executeBatch(launch), "Safe should execute launch MultiSend");
        assertEq(_auctioneer.ownerOf(marketId), _SAFE, "Safe should own the market");
        assertEq(_OHM.allowance(_SAFE, _teller), _CAPACITY, "allowance should equal capacity");
        assertEq(_auctioneer.marketPrice(marketId), 16e36, "SDA should open at 16 USDe per OHM");

        address bonder = makeAddr("bonder");
        deal(address(_USDE), bonder, _USDE_PAID);
        uint256 startingOhm = _OHM.balanceOf(_SAFE);
        uint256 startingUsde = _USDE.balanceOf(_SAFE);
        uint256 expectedPayout = _auctioneer.payoutFor(_USDE_PAID, marketId, address(0));
        vm.startPrank(bonder);
        assertTrue(_USDE.approve(_teller, _USDE_PAID), "bonder should approve quote token");
        (uint256 payout, uint48 expiry) = IBondTeller(_teller).purchase(
            bonder,
            address(0),
            marketId,
            _USDE_PAID,
            expectedPayout
        );
        vm.stopPrank();

        // 160 USDe / 16 USDe per OHM = 10 OHM. The sampled Teller has no protocol fee.
        assertEq(payout, 10e9, "purchase should escrow exactly 10 OHM");
        // An eight-day setting rounded down at 23:59 gives seven days and one minute.
        assertEq(
            expiry,
            purchaseTime + 7 days + 1 minutes,
            "late purchase should vest after 7 days"
        );
        assertEq(
            _OHM.balanceOf(_SAFE),
            startingOhm - payout,
            "Teller should draw payout from Safe"
        );
        assertEq(_USDE.balanceOf(_SAFE), startingUsde + _USDE_PAID, "Safe should receive proceeds");
        assertEq(
            _OHM.allowance(_SAFE, _teller),
            _CAPACITY - payout,
            "fill should consume allowance"
        );
        assertEq(
            _auctioneer.currentCapacity(marketId),
            _CAPACITY - payout,
            "fill should consume cap"
        );

        ReserveBondMarketBatchHarness close = new ReserveBondMarketBatchHarness();
        uint256 startingShares = _SUSDE.balanceOf(_TREASURY);
        uint256 expectedShares = _SUSDE.previewDeposit(_USDE_PAID);
        close.build(
            string.concat(
                '{"functions":[{"name":"sendActions","args":{"actions":[{"action":"closeMarket","auctioneer":"',
                vm.toString(address(_auctioneer)),
                '","quoteToken":"external.tokens.USDe","marketId":',
                vm.toString(marketId),
                ',"revokeUnusedAllowance":true},{"action":"stakeProceeds","quoteToken":"external.tokens.USDe","stakingContract":"external.tokens.sUSDe","amount":"',
                vm.toString(_USDE_PAID),
                '","recipient":"',
                vm.toString(_TREASURY),
                '"}]}}]}'
            )
        );
        assertTrue(_executeBatch(close), "Safe should execute close and stake MultiSend");
        assertFalse(_auctioneer.isLive(marketId), "close should stop purchases");
        assertEq(_OHM.allowance(_SAFE, _teller), 0, "close should remove leftover allowance");
        assertEq(_USDE.balanceOf(_SAFE), startingUsde, "stake should spend the bond proceeds");
        assertEq(
            _SUSDE.balanceOf(_TREASURY) - startingShares,
            expectedShares,
            "Treasury should receive the previewed shares"
        );

        IBondFixedTermTeller teller = IBondFixedTermTeller(_teller);
        // BondFixedTermTeller identifies claims by underlying token and UTC maturity day.
        uint256 claim = uint256(
            keccak256(abi.encodePacked(address(_OHM), expiry / uint48(1 days)))
        );
        vm.warp(expiry - 1);
        vm.expectRevert(abi.encodeWithSignature("Teller_TokenNotMatured(uint48)", expiry));
        vm.prank(bonder);
        teller.redeem(claim, payout);
        vm.warp(expiry);
        vm.prank(bonder);
        teller.redeem(claim, payout);
        assertEq(_OHM.balanceOf(bonder), payout, "claim should redeem after market closure");
    }

    /// @notice Verify actual purchase amounts at the discounted floor with differing token decimals.
    function test_whenSdaHasDecayedToFloor_purchaseUsesQuoteAndPayoutDecimals() public {
        uint256 marketId = _aggregator.marketCounter();
        assertTrue(
            _executeBatch(_launchBatch(address(_auctioneer))),
            "Safe should execute launch MultiSend"
        );
        uint256 marketScale = _auctioneer.marketScale(marketId);
        uint256 oneOhm = 10 ** _OHM.decimals();
        uint256 oneUsde = 10 ** _USDE.decimals();
        assertEq(
            (_auctioneer.marketPrice(marketId) * oneOhm) / marketScale,
            16 * oneUsde,
            "opening price should be 16 USDe in quote base units per whole OHM"
        );

        vm.warp(vm.getBlockTimestamp() + 5 hours);
        // 16 USDe × 95% = 15.20 USDe. The stock SDA clamps its decaying price at that floor.
        uint256 floorUsde = (152 * oneUsde) / 10;
        assertEq(
            (_auctioneer.marketPrice(marketId) * oneOhm) / marketScale,
            floorUsde,
            "floor should be 15.20 USDe in quote base units per whole OHM"
        );
        // 152 USDe at 15.20 USDe/OHM yields 10 OHM in 9-decimal payout units.
        address bonder = makeAddr("floor bonder");
        uint256 amount = 10 * floorUsde;
        uint256 expectedPayout = 10 * oneOhm;
        uint256 startingOhm = _OHM.balanceOf(_SAFE);
        deal(address(_USDE), bonder, amount);
        vm.startPrank(bonder);
        assertTrue(_USDE.approve(_teller, amount), "bonder should approve quote token");
        (uint256 payout, ) = IBondTeller(_teller).purchase(
            bonder,
            address(0),
            marketId,
            amount,
            expectedPayout
        );
        vm.stopPrank();
        assertEq(payout, expectedPayout, "15.20 floor should escrow 10 OHM from 152 USDe");
        assertEq(
            _OHM.balanceOf(_SAFE),
            startingOhm - expectedPayout,
            "Safe should fund exact payout"
        );
    }

    /// @notice Verify failed OHM approval rolls back market creation in the Safe batch.
    function test_launchRevertsAtomicallyWhenApprovalCallFails() public {
        uint256 marketId = _aggregator.marketCounter();
        ReserveBondMarketBatchHarness launch = _launchBatch(address(_auctioneer));
        (address[] memory targets, bytes[] memory data) = launch.actions();
        data[1] = abi.encodeCall(IERC20.approve, (address(0), _CAPACITY));
        assertFalse(
            _safeClient.simulateTransactionsMultiSigNoSign(
                targets,
                data,
                OwnerManager(_SAFE).getOwners()
            ),
            "Safe should reject a MultiSend with a reverting approval"
        );
        assertEq(
            _aggregator.marketCounter(),
            marketId,
            "failed approval should roll back creation"
        );
    }

    /// @notice Verify Safe simulation rejects the V1.2 payload on the earlier V1 auctioneer.
    function test_whenUsingV1Auctioneer_launchSimulationReverts() public {
        address v1 = 0x007F7A1cb838A872515c8ebd16bE4b14Ef43a222;
        (address[] memory targets, bytes[] memory data) = _launchBatch(v1).actions();
        assertFalse(
            _safeClient.simulateTransactionsMultiSigNoSign(
                targets,
                data,
                OwnerManager(_SAFE).getOwners()
            ),
            "V1 should revert when the Safe simulates a V1.2 payload"
        );
    }

    /// @notice Verify the staking template deposits proceeds and credits shares directly to Treasury.
    function test_stakeProceedsCreditsTreasury() public {
        deal(address(_USDE), _SAFE, _USDE_PAID);
        uint256 startingShares = _SUSDE.balanceOf(_TREASURY);
        uint256 expectedShares = _SUSDE.previewDeposit(_USDE_PAID);
        ReserveBondMarketBatchHarness stake = new ReserveBondMarketBatchHarness();
        // Read the production staking template and substitute the reviewed test amount.
        // forge-lint: disable-next-line(unsafe-cheatcode)
        string memory args = vm.readFile(
            "src/scripts/ops/batches/args/ReserveBondMarketBatch_stakeProceeds.json"
        );
        stake.build(
            vm.replace(
                args,
                '"amount": "0"',
                string.concat('"amount": "', vm.toString(_USDE_PAID), '"')
            )
        );
        assertTrue(_executeBatch(stake), "Safe should execute the sUSDe sweep");
        assertEq(_USDE.balanceOf(_SAFE), 0, "sweep should spend the reviewed USDe amount");
        assertEq(
            _SUSDE.balanceOf(_TREASURY) - startingShares,
            expectedShares,
            "Treasury should receive the previewed shares"
        );
    }

    /// @notice Build a launch batch from the checked-in args template with a nonzero capacity.
    ///
    /// @param  auctioneer_ Auctioneer to target
    /// @return batch       Harness containing queued creation and approval calls
    function _launchBatch(
        address auctioneer_
    ) internal returns (ReserveBondMarketBatchHarness batch) {
        batch = new ReserveBondMarketBatchHarness();
        // Read the checked-in launch template so its defaults are exercised by the fork tests.
        // forge-lint: disable-next-line(unsafe-cheatcode)
        string memory args = vm.readFile(
            "src/scripts/ops/batches/args/ReserveBondMarketBatch.json"
        );
        args = vm.replace(
            args,
            "external.olympus-bonds.BondFixedTermAuctioneer",
            vm.toString(auctioneer_)
        );
        batch.build(
            vm.replace(
                args,
                '"capacityOhm": "0"',
                string.concat('"capacityOhm": "', vm.toString(_CAPACITY), '"')
            )
        );
    }

    /// @notice Deploy the published Arbitrum build on the mainnet fork and register it through the Safe.
    function _deployAndRegisterBondStack() internal {
        _aggregator = BondAggregator(
            _deployBondContract(
                "0xf2c0ddee58895c5957cb46985989902032a321136dae413ee913438141cc17ce",
                8_554,
                abi.encode(_SAFE, address(0))
            )
        );
        _teller = _deployBondContract(
            "0x1c54915721959ad575e5333fe75be21cc29f3c786e93ea2d1e27e144a8aca817",
            19_931,
            abi.encode(_SAFE, _aggregator, _SAFE, address(0))
        );
        _auctioneer = IBondAuctioneer(
            _deployBondContract(
                "0xfc9a84f8bfe77c53ed2cf71daf900abaffc2739a374ec13355bad81515fd3952",
                19_086,
                abi.encode(_teller, _aggregator, _SAFE, address(0))
            )
        );

        ReserveBondMarketBatchHarness registration = new ReserveBondMarketBatchHarness();
        registration.build(
            string.concat(
                '{"functions":[{"name":"sendActions","args":{"actions":[{"action":"registerAuctioneer","aggregator":"',
                vm.toString(address(_aggregator)),
                '","teller":"',
                vm.toString(_teller),
                '","auctioneer":"',
                vm.toString(address(_auctioneer)),
                '"}]}}]}'
            )
        );
        assertTrue(_executeBatch(registration), "Safe should register its V1.2 auctioneer");
    }

    /// @notice Reuse creation bytecode from a pinned Arbitrum CREATE2 deployment transaction.
    /// @dev The factory input contains a 32-byte salt, the creation bytecode and constructor args.
    ///
    /// @param  transactionHash_      Arbitrum deployment transaction hash
    /// @param  creationCodeLength_   Byte length of the verified creation code
    /// @param  constructorArgs_      ABI-encoded constructor arguments for the fork
    /// @return deployed              Address created on the fork
    function _deployBondContract(
        string memory transactionHash_,
        uint256 creationCodeLength_,
        bytes memory constructorArgs_
    ) internal returns (address deployed) {
        string memory transactionData = vm.rpcJson(
            "arbitrum",
            "eth_getTransactionByHash",
            string.concat('["', transactionHash_, '"]')
        );
        bytes memory input = vm.parseJsonBytes(transactionData, ".input");
        bytes memory creation = bytes.concat(
            Bytes.slice(input, 32, 32 + creationCodeLength_),
            constructorArgs_
        );
        assembly ("memory-safe") {
            deployed := create(0, add(creation, 32), mload(creation))
        }
        assertGt(deployed.code.length, 0, "fork deployment should have runtime code");
    }

    /// @notice Simulate the queued calls through the DAO Safe.
    ///
    /// @param  batch_ Harness containing the queued calls
    /// @return bool   Whether Safe execution succeeded
    function _executeBatch(ReserveBondMarketBatchHarness batch_) internal returns (bool) {
        (address[] memory targets, bytes[] memory data) = batch_.actions();
        return
            _safeClient.simulateTransactionsMultiSigNoSign(
                targets,
                data,
                OwnerManager(_SAFE).getOwners()
            );
    }
}
