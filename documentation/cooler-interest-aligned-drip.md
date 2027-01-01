<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Cooler V2 Interest-Aligned Drip

[Implementation and peer review](https://github.com/OlympusDAO/olympus-v3/pull/383)

Cooler V2 would let borrowers draw an additional **15.6147 USDS per gOHM**
by January 15, 2028 at 00:00 UTC. At the observed starting LTV, that adds
about 0.5% in borrowing capacity. It does not reduce debt or waive interest.
The increase is linear, so it will not exactly offset compound interest.

## Questions for Peer Review

1. **Timing:** Should the end date stay fixed if governance execution moves?
   The ramp lasts 365 days only if execution occurs on January 15, 2027 at 00:00 UTC.
2. **Execution checks:** Is a fresh oracle check before execution sufficient,
   or should the transaction itself enforce the expected starting LTV?
   The proposal builder checks the baseline and controls. The timelock only calls the setter.

## Borrowing Schedule

Accrual starts at execution with no immediate jump or retroactive catch-up.
The target and end date are fixed. Assuming the same starting LTV, later
execution means a faster increase, subject to the existing oracle limits.

| Execution Date (00:00 UTC) | Days to Target | USDS per gOHM per Day |
| --- | ---: | ---: |
| Jan 12, 2027 | 368 | 0.04243125 |
| Jan 15, 2027 | 365 | 0.04278000 |
| Jan 18, 2027 | 362 | 0.04313453 |
| Jan 22, 2027 | 358 | 0.04361648 |

The oracle rounds the per-second increase down and returns the exact target
at the end timestamp. The dates are planning assumptions pending governance review.

## Proposed Action

The [proposal](../src/proposals/CoolerDrip.sol) makes one call with zero ETH
to the Ethereum Cooler V2 LTV oracle at
`0x9ee9f0c2e91E4f6B195B988a9e6e19efcf91e8dc`.

- Observed starting LTV: 3,123.1832689219600384 USDS/gOHM.
- Target LTV: 3,138.7979689219600384 USDS/gOHM.
- Setter: `setOriginationLtvAt(uint96,uint40)` (selector `0x69deb675`).
- Arguments: target in 18-decimal units and end time in Unix seconds.

```solidity
setOriginationLtvAt(3138797968921960038400, 1831507200);
```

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

## Verification

The [proposal tests](../src/test/proposals/CoolerDrip.t.sol) cover the following:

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
