// SPDX-FileCopyrightText: Olympus Association
// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;

// Interfaces
import {IERC6909} from "@openzeppelin-5.7.0/interfaces/IERC6909.sol";
import {IERC20} from "src/interfaces/IERC20.sol";
import {IConvertibleDepositAuctioneer} from "src/policies/interfaces/deposits/IConvertibleDepositAuctioneer.sol";
import {IDepositManager} from "src/policies/interfaces/deposits/IDepositManager.sol";

// Contracts
import {Test} from "@forge-std-1.16.2/Test.sol";
import {stdJson} from "@forge-std-1.16.2/StdJson.sol";
import {MockERC20} from "@solmate-6.2.0/test/utils/mocks/MockERC20.sol";
import {ConvertibleDepositBid} from "src/scripts/ops/ConvertibleDepositBid.s.sol";

contract ConvertibleDepositBidTest is Test {
    using stdJson for string;

    function test_givenAuctioneerAndRegistryUseDifferentFacilities_approvesAuctioneerManager()
        public
    {
        // Read the same checked-in address registry as the script.
        // forge-lint: disable-next-line(unsafe-cheatcode)
        string memory registry = vm.readFile("./src/scripts/env.json");
        address usds = registry.readAddress(".current.mainnet.external.tokens.USDS");
        address auctioneer = registry.readAddress(
            ".current.mainnet.olympus.policies.ConvertibleDepositAuctioneer"
        );
        address registryFacility = registry.readAddress(
            ".current.mainnet.olympus.policies.ConvertibleDepositFacility"
        );
        address registryReceipts = registry.readAddress(
            ".current.mainnet.olympus.periphery.ReceiptTokenManager"
        );

        address auctionFacility = makeAddr("auction facility");
        address auctionManager = makeAddr("auction manager");
        address auctionReceipts = makeAddr("auction receipts");

        vm.etch(usds, address(new MockERC20("USDS", "USDS", 18)).code);
        vm.mockCall(
            auctioneer,
            abi.encodeWithSignature("CD_FACILITY()"),
            abi.encode(auctionFacility)
        );
        vm.mockCall(
            registryFacility,
            abi.encodeWithSignature("DEPOSIT_MANAGER()"),
            abi.encode(makeAddr("registry manager"))
        );
        vm.mockCall(
            auctionFacility,
            abi.encodeWithSignature("DEPOSIT_MANAGER()"),
            abi.encode(auctionManager)
        );
        vm.mockCall(
            auctionManager,
            abi.encodeCall(IDepositManager.getReceiptTokenManager, ()),
            abi.encode(auctionReceipts)
        );

        uint8 period = 3;
        uint256 usdsAmount = 100e18;
        uint256 receiptId = 1;
        vm.mockCall(
            auctioneer,
            abi.encodeCall(IConvertibleDepositAuctioneer.previewBid, (period, usdsAmount)),
            abi.encode(1e9)
        );
        vm.mockCall(
            auctioneer,
            abi.encodeCall(
                IConvertibleDepositAuctioneer.bid,
                (period, usdsAmount, 0.95e9, false, false)
            ),
            abi.encode(1e9, 0, receiptId, usdsAmount)
        );
        bytes memory receiptBalance = abi.encodeCall(
            IERC6909.balanceOf,
            (address(this), receiptId)
        );
        vm.mockCall(registryReceipts, receiptBalance, abi.encode(usdsAmount));
        vm.mockCall(auctionReceipts, receiptBalance, abi.encode(usdsAmount));

        ConvertibleDepositBid script = new ConvertibleDepositBid();
        vm.expectCall(usds, abi.encodeCall(IERC20.approve, (auctionManager, usdsAmount)), 1);
        script.bid("mainnet", period, usdsAmount);

        assertEq(script.facility(), auctionFacility, "Bid must use the auctioneer's facility");
        assertEq(script.depositManager(), auctionManager, "Bid approved the wrong manager");
        assertEq(script.receiptTokenManager(), auctionReceipts, "Bid checked the wrong receipts");
    }
}
