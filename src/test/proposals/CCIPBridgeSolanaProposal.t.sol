// SPDX-FileCopyrightText: Contributors to OlympusDAO
// SPDX-License-Identifier: Unlicense
pragma solidity ^0.8.0;

import {ProposalTest} from "./ProposalTest.sol";

// CCIPBridgeSolanaProposal imports
import {SolanaCCIPBridgeProposal} from "src/proposals/CCIPBridgeSolana.sol";

contract CCIPBridgeSolanaProposalTest is ProposalTest {
    uint256 public constant BLOCK = 22631178;

    function setUp() public virtual {
        // Mainnet Fork at a fixed block
        // Prior to actual deployment of the proposal (otherwise it will fail)
        // The call selects the fork; its id is not needed afterwards
        // forge-lint: disable-next-line(unused-return)
        vm.createSelectFork(_RPC_ALIAS, BLOCK);

        /// @dev Deploy your proposal
        SolanaCCIPBridgeProposal proposal = new SolanaCCIPBridgeProposal();

        /// @dev Set `hasBeenSubmitted` to `true` once the proposal has been submitted on-chain.
        hasBeenSubmitted = true;

        _setupSuite(address(proposal));

        // Simulate the proposal
        _setupSuite(address(proposal));
        _simulateProposal();
    }
}
