// SPDX-License-Identifier: Unlicense
// solhint-disable one-contract-per-file
pragma solidity ^0.8.15;

// OCG Proposal Simulator
import {Addresses} from "proposal-sim/addresses/Addresses.sol";
import {Proposal} from "proposal-sim/proposals/Proposal.sol";
import {GovernorBravoProposal} from "proposal-sim/proposals/OlympusGovernorBravoProposal.sol";

// Olympus Kernel
import {Kernel} from "src/Kernel.sol";

// Interfaces
import {ICoolerLtvOracle} from "src/policies/interfaces/cooler/ICoolerLtvOracle.sol";

// Scripts
import {ProposalScript} from "./ProposalScript.sol";

/// @notice CoolerDrip updates the Cooler V2 origination LTV target.
// solhint-disable-next-line contract-name-camelcase
contract CoolerDrip is GovernorBravoProposal {
    /// @notice Thrown when the oracle baseline, pending schedule or safety controls differ from expectations.
    error UnexpectedState();

    Kernel internal _kernel;
    uint96 internal _previousMaxOriginationLtvRate;

    // Execution date used to calculate the fixed endpoint.
    // Baseline read from the deployed oracle on 2026-12-31 at 21:55 UTC.
    uint96 public constant BASE = 3_123_183_268_921_960_038_400;
    uint40 public constant EXPECTED_EXECUTION = 1799971200;
    uint256 public constant GOVERNOR_ID = 0;
    uint96 public constant DAILY = 0.04278 ether;
    uint96 public constant TARGET_ORIGINATION_LTV = BASE + DAILY * 365;
    uint40 public constant TARGET_ORIGINATION_LTV_TIME = EXPECTED_EXECUTION + 365 days;

    /// @inheritdoc Proposal
    function id() public pure override returns (uint256) {
        return GOVERNOR_ID;
    }

    /// @inheritdoc Proposal
    function name() public pure override returns (string memory) {
        return "Cooler V2 Drip";
    }

    /// @inheritdoc Proposal
    function description() public pure override returns (string memory) {
        return
            string.concat(
                "# Cooler V2 Interest-Aligned Drip\n\n",
                "## Objective\n\n",
                "Restore gradual borrowing-capacity growth at approximately 0.04278 USDS/gOHM/day, roughly aligned with the 0.5% annual interest benchmark used in planning. Linear capacity growth does not exactly track compounding debt or guarantee hOHM solvency.\n\n",
                "## Proposed Action\n\n",
                "Call setOriginationLtvAt(3138797968921960038400, 1831507200) on the Ethereum Cooler V2 LTV oracle, 0x9ee9f0c2e91E4f6B195B988a9e6e19efcf91e8dc, with zero ETH value.\n\n",
                "The target is 3138.7979689219600384 USDS/gOHM at 2028-01-15 00:00 UTC. Against the checked baseline of 3123.1832689219600384, the increase is 15.6147 USDS/gOHM. Execution on 2027-01-15 at 00:00 UTC would give a 365-day schedule.\n\n",
                "## Holder Impact and Controls\n\n",
                "Accrual begins at actual execution with no immediate LTV jump or retroactive catch-up. A later execution shortens the remaining duration and increases the daily slope. The oracle rounds the per-second slope down and returns the target at the end timestamp.\n\n",
                "This is additional borrowing capacity, not a payment or interest waiver. Interest, funding controls, roles and oracle safety limits remain unchanged. Liquidation LTV rises proportionally while the liquidation premium remains unchanged.\n\n",
                "Implementation: https://github.com/OlympusDAO/olympus-v3/pull/383"
            );
    }

    // No deploy actions needed
    /// @inheritdoc Proposal
    function _deploy(Addresses addresses, address) internal override {
        // Cache the kernel address in state
        _kernel = Kernel(addresses.getAddress("olympus-kernel"));
    }

    /// @inheritdoc Proposal
    function _afterDeploy(Addresses addresses, address) internal override {}

    // Sets up actions for the proposal
    /// @inheritdoc Proposal
    function _build(Addresses addresses) internal override {
        address coolerV2LtvOracle = addresses.getAddress("olympus-policy-cooler-v2-ltv-oracle");

        _previousMaxOriginationLtvRate = ICoolerLtvOracle(coolerV2LtvOracle)
            .maxOriginationLtvRateOfChange();

        // GOVERNOR_ID is assigned after submission, not a proposed action.
        ICoolerLtvOracle oracle = ICoolerLtvOracle(coolerV2LtvOracle);
        (, , , uint40 priorEnd, ) = oracle.originationLtvData();
        if (!(priorEnd <= block.timestamp && oracle.currentOriginationLtv() == BASE))
            revert UnexpectedState();
        _checkControls(oracle);
        _pushAction(
            coolerV2LtvOracle,
            abi.encodeWithSelector(
                ICoolerLtvOracle.setOriginationLtvAt.selector,
                TARGET_ORIGINATION_LTV,
                TARGET_ORIGINATION_LTV_TIME
            ),
            "Set target origination LTV for Cooler 12-month drip"
        );
    }

    function _checkControls(ICoolerLtvOracle oracle) internal view {
        if (
            oracle.maxOriginationLtvDelta() != 500 ether ||
            oracle.minOriginationLtvTargetTimeDelta() != 7 days ||
            oracle.maxOriginationLtvRateOfChange() != 1_157_407_407_407 ||
            oracle.liquidationLtvPremiumBps() != 100 ||
            oracle.maxLiquidationLtvPremiumBps() != 333
        ) revert UnexpectedState();
    }

    // Executes the proposal actions.
    /// @inheritdoc Proposal
    function _run(Addresses addresses, address) internal override {
        // Simulates actions on TimelockController
        _simulateActions(
            address(_kernel),
            addresses.getAddress("olympus-governor"),
            addresses.getAddress("olympus-legacy-gohm"),
            addresses.getAddress("proposer")
        );
    }

    // Validates the post-execution state.
    // solhint-disable custom-errors
    /// @inheritdoc Proposal
    function _validate(Addresses addresses, address) internal view override {
        ICoolerLtvOracle ltvOracle = ICoolerLtvOracle(
            addresses.getAddress("olympus-policy-cooler-v2-ltv-oracle")
        );

        _checkControls(ltvOracle);

        // Validate the oracle target state for the Cooler drip schedule.
        (
            uint96 startingValue,
            uint40 startTime,
            uint96 targetValue,
            uint40 targetTime,
            uint96 slope
        ) = ltvOracle.originationLtvData();

        if (!(startingValue == BASE)) revert UnexpectedState();
        if (!(targetValue == TARGET_ORIGINATION_LTV)) revert UnexpectedState();
        if (!(targetTime == TARGET_ORIGINATION_LTV_TIME)) revert UnexpectedState();
        if (!(startTime <= block.timestamp)) revert UnexpectedState();
        if (!(startTime < targetTime)) revert UnexpectedState();
        if (!(targetValue >= startingValue)) revert UnexpectedState();
        if (!(slope > 0)) revert UnexpectedState();

        if (!(ltvOracle.maxOriginationLtvRateOfChange() == _previousMaxOriginationLtvRate))
            revert UnexpectedState();

        uint96 expectedSlope = (TARGET_ORIGINATION_LTV - startingValue) / (targetTime - startTime);
        if (!(slope == expectedSlope)) revert UnexpectedState();

        if (!(ltvOracle.currentOriginationLtv() == startingValue)) revert UnexpectedState();
    }
    // solhint-enable custom-errors
}

// solhint-disable-next-line contract-name-camelcase
contract CoolerDripProposalScript is ProposalScript {
    constructor() ProposalScript(new CoolerDrip()) {}
}
