// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.24;
import {ProposalTest} from "./ProposalTest.sol";
import {CoolerDrip} from "src/proposals/CoolerDrip.sol";
import {ICoolerLtvOracle} from "src/policies/interfaces/cooler/ICoolerLtvOracle.sol";

contract CoolerDripTest is ProposalTest {
    /// @notice Checks the annual increment and planned duration.
    function test_scheduleMath() public {
        CoolerDrip p = new CoolerDrip();
        assertEq(p.TARGET_ORIGINATION_LTV() - p.BASE(), 15.6147 ether, "Annual increment");
        assertEq(
            p.TARGET_ORIGINATION_LTV_TIME() - p.EXPECTED_EXECUTION(),
            365 days,
            "Planned duration"
        );
    }

    /// @notice Simulates governance execution and verifies the linear ramp and final plateau.
    function test_forkSchedule() public {
        vm.createSelectFork(_RPC_ALIAS, 26_753_097);
        CoolerDrip p = new CoolerDrip();
        _setupSuite(address(p));
        _simulateProposal();
        ICoolerLtvOracle oracle = ICoolerLtvOracle(
            addresses.getAddress("olympus-policy-cooler-v2-ltv-oracle")
        );
        (uint96 base, uint40 start, uint96 target, uint40 end, uint96 slope) = oracle
            .originationLtvData();
        assertEq(target - base, 15.6147 ether, "Scheduled increment");
        uint40 half = (end - start) / 2;
        vm.warp(start + half);
        assertEq(oracle.currentOriginationLtv(), base + slope * half, "Linear midpoint");
        vm.warp(end);
        assertEq(oracle.currentOriginationLtv(), target, "Target reached and capped");
        vm.warp(end + 1 days);
        assertEq(oracle.currentOriginationLtv(), target, "Target reached and capped");
    }

    // Synthetic getter responses isolate builder checks; these are not live-state evidence.
    function _mockBaseline(CoolerDrip p) internal returns (address oracle) {
        vm.chainId(1);
        _setupSuite(address(p));
        oracle = addresses.getAddress("olympus-policy-cooler-v2-ltv-oracle");
        vm.warp(p.EXPECTED_EXECUTION());
        vm.mockCall(
            oracle,
            abi.encodeWithSelector(ICoolerLtvOracle.currentOriginationLtv.selector),
            abi.encode(p.BASE())
        );
        vm.mockCall(
            oracle,
            abi.encodeWithSelector(ICoolerLtvOracle.originationLtvData.selector),
            abi.encode(p.BASE(), uint40(1), p.BASE(), uint40(1), uint96(0))
        );
        vm.mockCall(
            oracle,
            abi.encodeWithSelector(ICoolerLtvOracle.maxOriginationLtvDelta.selector),
            abi.encode(uint96(500 ether))
        );
        vm.mockCall(
            oracle,
            abi.encodeWithSelector(ICoolerLtvOracle.maxOriginationLtvRateOfChange.selector),
            abi.encode(uint96(1_157_407_407_407))
        );
        vm.mockCall(
            oracle,
            abi.encodeWithSelector(ICoolerLtvOracle.minOriginationLtvTargetTimeDelta.selector),
            abi.encode(uint32(7 days))
        );
        vm.mockCall(
            oracle,
            abi.encodeWithSelector(ICoolerLtvOracle.liquidationLtvPremiumBps.selector),
            abi.encode(uint16(100))
        );
        vm.mockCall(
            oracle,
            abi.encodeWithSelector(ICoolerLtvOracle.maxLiquidationLtvPremiumBps.selector),
            abi.encode(uint16(333))
        );
    }

    /// @notice Checks the single oracle action built from the expected baseline.
    function test_givenBaseline_whenBuild() public {
        CoolerDrip p = new CoolerDrip();
        address oracle = _mockBaseline(p);
        p.run(addresses, address(this), false, true, false, false, false, false);
        (address[] memory targets, uint256[] memory values, bytes[] memory data) = p
            .getProposalActions();
        assertEq(targets.length, 1, "Exactly one action");
        assertEq(targets[0], oracle, "Oracle target");
        assertEq(values[0], 0, "Zero ETH value");
        assertEq(
            data[0],
            abi.encodeWithSelector(
                ICoolerLtvOracle.setOriginationLtvAt.selector,
                p.TARGET_ORIGINATION_LTV(),
                p.TARGET_ORIGINATION_LTV_TIME()
            ),
            "Exact setter and parameters"
        );
    }

    /// @notice Checks that a changed starting LTV prevents building the proposal.
    function test_givenChangedBaseline_reverts() public {
        CoolerDrip p = new CoolerDrip();
        address oracle = _mockBaseline(p);
        vm.mockCall(
            oracle,
            abi.encodeWithSelector(ICoolerLtvOracle.currentOriginationLtv.selector),
            abi.encode(p.BASE() + 1)
        );
        vm.expectRevert(CoolerDrip.UnexpectedState.selector);
        p.run(addresses, address(this), false, true, false, false, false, false);
    }

    /// @notice Checks that an existing pending schedule prevents building the proposal.
    function test_givenPendingSchedule_reverts() public {
        CoolerDrip p = new CoolerDrip();
        address oracle = _mockBaseline(p);
        vm.mockCall(
            oracle,
            abi.encodeWithSelector(ICoolerLtvOracle.originationLtvData.selector),
            abi.encode(p.BASE(), uint40(1), p.BASE(), uint40(block.timestamp + 1), uint96(0))
        );
        vm.expectRevert(CoolerDrip.UnexpectedState.selector);
        p.run(addresses, address(this), false, true, false, false, false, false);
    }

    /// @notice Checks that a changed rate guard prevents building the proposal.
    function test_givenChangedGuard_reverts() public {
        CoolerDrip p = new CoolerDrip();
        address oracle = _mockBaseline(p);
        vm.mockCall(
            oracle,
            abi.encodeWithSelector(ICoolerLtvOracle.maxOriginationLtvRateOfChange.selector),
            abi.encode(uint96(0))
        );
        vm.expectRevert(CoolerDrip.UnexpectedState.selector);
        p.run(addresses, address(this), false, true, false, false, false, false);
    }

    // Independent real-state setter check, not a full Governor lifecycle simulation.
    /// @notice Verifies linear accrual and the final target after direct timelock execution.
    function test_forkDirectTimelock() public {
        vm.createSelectFork(_RPC_ALIAS, 26_753_097);
        CoolerDrip p = new CoolerDrip();
        ICoolerLtvOracle oracle = ICoolerLtvOracle(0x9ee9f0c2e91E4f6B195B988a9e6e19efcf91e8dc);
        vm.warp(p.EXPECTED_EXECUTION());
        uint96 previous = oracle.currentOriginationLtv();
        uint96 guard = oracle.maxOriginationLtvRateOfChange();
        uint16 premium = oracle.liquidationLtvPremiumBps();
        assertEq(previous, p.BASE(), "Live baseline");
        uint96 proposedTarget = p.TARGET_ORIGINATION_LTV();
        uint40 proposedTime = p.TARGET_ORIGINATION_LTV_TIME();
        vm.prank(0x953EA3223d2dd3c1A91E9D6cca1bf7Af162C9c39);
        oracle.setOriginationLtvAt(proposedTarget, proposedTime);
        assertEq(oracle.currentOriginationLtv(), previous, "No immediate capacity jump");
        assertEq(oracle.maxOriginationLtvRateOfChange(), guard, "Rate guard unchanged");
        assertEq(oracle.liquidationLtvPremiumBps(), premium, "Premium unchanged");
        (uint96 base, uint40 start, uint96 target, uint40 end, uint96 slope) = oracle
            .originationLtvData();
        assertEq(slope, (target - base) / (end - start), "Rounded slope");
        vm.warp(start + 180 days);
        assertEq(oracle.currentOriginationLtv(), base + slope * 180 days, "Linear accrual");
        vm.warp(end);
        assertEq(oracle.currentOriginationLtv(), target, "Exact final target");
        assertEq(
            oracle.currentLiquidationLtv(),
            (target * 101) / 100,
            "Proportional liquidation LTV"
        );
        vm.warp(end + 1);
        assertEq(oracle.currentOriginationLtv(), target, "No growth after target");
    }
}
