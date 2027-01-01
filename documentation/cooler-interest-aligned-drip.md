<!-- SPDX-License-Identifier: Unlicense -->
# Cooler V2 Interest-Aligned Drip - Draft Review Package

## Status

Draft for peer review only. Six local tests and both Ethereum fork tests passed at the reviewed revision. No on-chain submission.
Implementation PR URL is required in the contract description before submission.
OIP number and Governor proposal ID are not assigned. Governor ID zero is a pre-submission placeholder.

## Objective

Restore gradual borrowing-capacity growth at approximately 0.04278 USDS/gOHM/day,
roughly aligned with the previously discussed 0.5% annual interest benchmark.
This is capacity growth, not a payment, interest waiver or guarantee of vault solvency.
A linear increment does not exactly track compounding interest or changing collateral.

## Proposed Action

One zero-ETH-value call to CoolerV2LtvOracle on Ethereum:
`0x9ee9f0c2e91E4f6B195B988a9e6e19efcf91e8dc`.

- Setter: `setOriginationLtvAt(uint96,uint40)`; selector `0x69deb675`.
- Observed baseline: 3123.1832689219600384 USDS/gOHM, 18 decimals.
- Target: 3138.7979689219600384 USDS/gOHM, raw integer 3138797968921960038400.
- Provisional expected execution: 2027-01-15 00:00:00 UTC.
- Target time: 2028-01-15 00:00:00 UTC, Unix 1831507200.
- Total increment: 15.6147 USDS/gOHM over 365 days in the planning case.
- Accrual begins at actual execution. No immediate increase or retroactive catch-up.
- Fixed target and end time mean delayed execution increases the slope.
- Oracle integer division rounds the slope down; the target is returned at the end timestamp.

Dates are review assumptions, not governance commitments. Refresh timing before submission.

## Unchanged Controls

Live oracle reads at 2026-12-31 21:55 UTC returned:

- Maximum LTV delta: 500 USDS/gOHM.
- Maximum slope: 1157407407407 raw units per second (approximately 0.1 USDS/gOHM/day).
- Minimum target interval: 604800 seconds (seven days).
- Liquidation premium: 100 basis points; maximum premium: 333 basis points.

No guard, interest-rate, funding-limit, delegation, Kernel or role changes are proposed.
Liquidation LTV itself rises proportionally with origination LTV because the premium is unchanged.
The existing completed schedule ends at the observed baseline; its historical nonzero slope
is not evidence that LTV is still increasing after its target time.

## Execution Sensitivity

- Execution -3 days versus planning date: 0.04243125 USDS/gOHM/day.
- Execution +0 days versus planning date: 0.04278000 USDS/gOHM/day.
- Execution +3 days versus planning date: 0.04313453 USDS/gOHM/day.
- Execution +7 days versus planning date: 0.04361648 USDS/gOHM/day.

## Historical Capacity Illustration

The December 30 collateral snapshot used in prior planning was 42,073.31 gOHM.
At unchanged collateral, annual additional capacity was approximately $657,000,
split approximately $355,000 for hOHM and $302,000 for other V2 borrowers.
These are historical scenario figures, not current borrowing, treasury spending or a global cap.
Refresh collateral and interest inputs before external publication.

## Validation Acceptance

- [x] Confirm live Governor timing and real timelock role authority (direct reads).
- [ ] Pin a fork block and independently verify the deployed bytecode/source relationship.
- [x] Assert exactly one action, target, selector, arguments and zero value (synthetic build-only test).
- [ ] Reject changed baseline, an unfinished prior schedule and changed safety controls.
- [ ] Simulate actual governance execution through the repository harness.
- [ ] Disclose harness voting-power and Kernel-executor overrides.
- [ ] Verify unchanged controls, no immediate LTV jump and proportional liquidation LTV.
- [ ] Test midpoint, endpoint, post-end cap, timing delays and expected reverts.
- [ ] Run build, formatting, lint and required regression suites.
- [ ] Complete configured CodeRabbit review and maintainer peer review.
- [ ] Obtain repository commit and publish approvals.
- [ ] Insert actual PR URL in description and deliver exact text for content review.
- [ ] Refresh and simulate final payload before separately authorized human submission.

## Workflow

Publish the tested implementation PR, request community review, refine the proposal and then
submit through OCG with the PR URL included. Maintainers own upstream merge; human authorization
and signing remain separate. This draft authorizes no mainnet transaction.

Sources:

- <https://docs.olympusdao.finance/main/governance/proposal_submission>
- <https://docs.olympusdao.finance/main/governance/proposal_lifecycle>

## Local Evidence

Source base: OlympusDAO/olympus-v3 `develop` at e3c5c17c7be79220e688e9b0a407aa8c9ee4bd43.

- Focused compilation and local tests: `forge test --match-path src/test/proposals/CoolerDrip.t.sol --no-match-test test_forkSchedule -vv`.
- Five substantive tests pass: schedule arithmetic, exact single-action encoding, changed-baseline rejection, unfinished-schedule rejection and changed-rate-guard rejection.
- The inherited `testProposal_simulate` is a dummy assertion and does not establish simulation success.
- Synthetic getter responses are labeled in the test source.
- Initial synthetic tests failed due to local chain ID 31337. Fixture corrected to Ethereum chain ID 1; assertions preserved.
- Build and lint checks passed. Regression: 5,117 unit and 3 invariant tests passed; 174 fork tests passed initially. Three Base Sepolia suites passed on retry (13 tests). The Berachain delivery-gas suite failed RPC setup and is excluded for this draft only. Local CodeRabbit waived for this draft.
- First public-RPC fork run was stopped after source changed; it provides no validation evidence.
- Harness source can inject proposer voting power and replace the Kernel executor. This proposal calls only the oracle; real timelock admin-role authority remains a separate required check.
- Build-time preconditions are local checks, not extra on-chain guard actions. State must be refreshed before submission and execution.

Live governance timing at 2026-12-31 22:02 UTC: votingDelay 21,600 blocks, votingPeriod 50,400 blocks and timelock delay 86,400 seconds. Approximately 11 days at 12-second blocks, plus operational delays. The original seven-day estimate is superseded. January 15 is a provisional review planning date, not a promised execution date.

Independent direct-timelock fork execution at block 26753097 passed on the current draft:
no immediate origination LTV jump, unchanged rate guard and liquidation premium, linear accrual,
exact final target, proportional liquidation LTV and no growth after the endpoint.
This test impersonates the real timelock and does not inject its admin role.
It does not prove Governor lifecycle execution or real proposer eligibility.
The first direct test failed because a getter consumed the single-call prank; argument getters
were moved before the prank without weakening assertions. The corrected test passed.

The deployed oracle references OlympusRoles at 0x6CAfd730Dc199Df73C16420C4fCAb18E3afbfA59.
A live `hasRole(timelock, "admin")` read returned true at 2026-12-31 22:02 UTC.
The full Governor simulation passed on retry at Ethereum block 26753097 with one action and no role changes.
