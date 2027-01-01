<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Cooler V2 Interest-Aligned Drip

[Implementation and peer review](https://github.com/OlympusDAO/olympus-v3/pull/383)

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

## Verification

The proposal builds one oracle call. The builder checks the baseline and controls,
but those checks are not part of the timelock transaction.

- Local tests cover schedule arithmetic, action encoding and rejection of a changed
  baseline, unfinished schedule or changed rate guard.
- At Ethereum block 26,753,097, direct timelock execution verified the existing admin
  role, accrual, final cap and unchanged liquidation premium and rate guard.
- The Governor simulation checked linear accrual and the terminal cap. The harness
  can supply voting power and replace the Kernel executor. It does not establish
  real proposer eligibility.

To reproduce, set `ALCHEMY_API_KEY` for the repository’s `mainnet` RPC alias.
Both fork tests pin Ethereum block 26,753,097. Run:

```sh
forge test --match-path src/test/proposals/CoolerDrip.t.sol
```

## Before Submission

Confirm governance timing and the fixed endpoint after peer review. Refresh the
oracle state, check proposer eligibility and simulate the final payload from the
intended account. Recheck the oracle before execution. The Governor assigns the
proposal ID on submission; zero is a placeholder.
