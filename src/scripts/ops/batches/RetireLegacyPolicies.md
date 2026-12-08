<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Retire legacy policies and clear approvals on Ethereum mainnet

Unsigned draft, separate from Boosted Liquidity retirement. Group transactions by the contract
used to perform them. Do not remove Operator, BondCallback or PriceConfig V1 in this batch.

## Readiness at block 26,576,526

DAO MS `0x245cc372C84B3645Bf0Ffe6538620B04a217988B` is Kernel executor and holds the
`custodian` role. Current Heart `0x5824850D8A6E46a473445a5AF214C7EbD46c5ECB` and staking both
point to ZeroDistributor `0x44a7a09ccddb4338e062f1a3849f9a82bdbf2aaa`.

| Policy | Address | State | MINTR approval (OHM) |
| --- | --- | --- | ---: |
| Old Heart | `0xf7602c0421c283a2fc113172ebdf64c30f21654d` | Disabled, replaced | 0 |
| Old Distributor | `0x27e606fdb5C922F8213dC588A434BF7583697866` | Replaced, reward rate and bounty zero | 0 |
| Old EmissionManager | `0x50f441a3387625bDA8B8081cE3fd6C04CC48C0A2` | Disabled, market 557 closed | 10,231.949141896 |
| Operator | `0x6417F206a0a6628Da136C0Faa39026d0134D2b52` | Internally inactive; still installed and a Heart task | 47,502.511738368 |
| BondCallback | `0x73df08CE9dcC8d74d22F23282c4d49F13b4c795E` | Retain pending review | 1,731,029.069279777 |

The old Heart and Distributor have zero OHM balances. The old EmissionManager had zero OHM,
USDS and sUSDS balances at block 26,576,487. The old EmissionManager still has external Bond
Protocol market-creator callback authorization; that authorization is outside the Kernel and
is not changed by these actions.

## Kernel batch: uninstall only the approved policies

[KernelBatch arguments](args/KernelBatch_retireLegacyPolicies_mainnet.json) use the existing
`KernelBatch.sendActions` entry point. The old Heart and old EmissionManager have explicit
versioned aliases (`OlympusHeartV1_6` and `EmissionManagerV1_1`) in the mainnet environment to
avoid resolving their current replacements. Heart reports version 1.6 on-chain; the earlier
EmissionManager is identified as v1.1 by the existing ConvertibleDeposit governance proposal
and does not expose `VERSION()`.

All calls target Kernel `0x2286d7f9639e8158FaD1169e76d1FbC38247f54b`, have zero ETH value and
execute in this order:

| Order | Call |
| --- | --- |
| 1 | `executeAction(3, 0xf7602c0421c283a2fc113172ebdf64c30f21654d)` |
| 2 | `executeAction(3, 0x27e606fdb5C922F8213dC588A434BF7583697866)` |
| 3 | `executeAction(3, 0x50f441a3387625bDA8B8081cE3fd6C04CC48C0A2)` |

The `deactivatePolicy` step encodes action 3, which removes the policy from Kernel membership
and revokes module permissions. It does not
clear stored mint approvals. Old Heart and Distributor already have zero approvals; the old
EmissionManager approval must be handled separately as described below. Do not treat the
requested cleanup as complete merely because the three Kernel actions succeed.

## TreasuryCustodian batch: clear Operator withdrawal approval

[TreasuryCustodianBatch arguments](args/TreasuryCustodian_revokeOperatorWithdrawApproval_mainnet.json)
use `TreasuryCustodianBatch.sendActions` to make one zero-value call from DAO MS to TreasuryCustodian
`0xC9518AC915e46D707585116451Dc19c164513Ccf`:

- Action: `setWithdrawerApproval`, desired amount `"0"`.
- Encoded function: `reduceWithdrawerApproval(address,address,uint256)`.
- Withdrawer: Operator `0x6417F206a0a6628Da136C0Faa39026d0134D2b52`.
- Token: sUSDS `0xa3931d71877C0E7a3148CB7Eb4463524FEc27fbD`.
- Encoded reduction: `type(uint256).max`, which saturates the withdrawal approval at zero
  regardless of the current approved amount. At the snapshot it is 1096753046772652721881129 base units
  (1,096,753.046772652721881129 sUSDS shares).

There are no token transfers. Common-token withdrawal and debt approval reads for Operator at
block 26,576,487 returned zero except for this sUSDS withdrawal approval. The Operator's code
uses its immutable `sReserve` for treasury withdrawals; the deployed getter resolves to sUSDS.
This action does not uninstall Operator or change its internal active flag.

The script supports multiple ordered withdrawal or debtor approval targets with the standard
batch argument format: the outer `functions` wrapper selects the entry point, and `args.actions`
contains the ordered actions. The `amount` is the desired final approval, not the adjustment.
For nonzero targets and debtor approval changes, deltas are computed against the preview state,
so re-preview when approvals change. Only one step per approval is permitted. A signer-free
preview uses the same `BatchScriptV2` flow as KernelBatch:

```bash
forge script --profile multisig src/scripts/ops/batches/TreasuryCustodianBatch.sol:TreasuryCustodianBatch \
    --sig 'sendActions(bool,string,string)' true \
    src/scripts/ops/batches/args/TreasuryCustodian_revokeOperatorWithdrawApproval_mainnet.json '' \
    --rpc-url mainnet --sender 0x245cc372C84B3645Bf0Ffe6538620B04a217988B
```

Do not supply a broadcast flag.

## MINTR approval cleanup: outstanding prerequisite

MINTR `0xa90bFe53217da78D900749eb6Ef513ee5b6a491e` exposes `decreaseMintApproval`, but the
DAO MS is not a permissioned policy. At block 26,576,526 the only installed policies with this
permission were old Distributor, V1Migrator and Operator. Their existing call paths decrease
their own approval only; none exposes an administrative method to clear arbitrary other
policies' mint approvals. TreasuryCustodian only manages treasury approvals.

The old EmissionManager mint approval remains an outstanding cleanup item. The old Heart and
Distributor are already zero. Operator and BondCallback are to remain installed for potential
future use; their mint approvals are unchanged. A separate authorized solution is required; a direct
DAO MS call to MINTR is not a valid proposed transaction. A narrowly scoped temporary policy
with only the decrease permission would require its own deployment and activation, and must
be removed immediately after cleanup. No such deployment is included in the current draft.

## BondCallback review (not included)

BondCallback holds zero OHM at block 26,576,526. Its common-token balances and treasury
approvals were zero when checked at block 26,576,487. Its mint approval remains nonzero.

- The current Operator points to BondCallback and BondCallback points back to Operator.
  Operator is internally disabled; its periodic `operate()` returns without performing work
  while disabled. Both policies and the Heart task are intentionally retained.
- At blocks 26,576,487 and 26,576,526 the Bond Protocol aggregator returned no OHM payout markets and one
  OHM quote market, 1006. Market 1006 belongs to YieldRepurchaseFacility, with zero callback
  address and no BondCallback market approval.
- The old BondManager is not installed and its callback getter refers to a different address.
- Bond Protocol's fixed-term purchase path funds the payout at purchase; redemption transfers
  the already-held underlying from the teller, not through the market callback. There is no
  evidence of a live OHM market or redemption relying on this BondCallback implementation.

This is not a complete historical token/market enumeration. Keep BondCallback out of the
retirement batch until explicitly approved.

## Verification and execution gates

A read-only `eth_simulateV1` at block 26,576,526 resolved the three Kernel actions and the
exact TreasuryCustodian calldata. All four actions succeeded with the DAO MS as caller.
The resulting state had:

- Operator sUSDS treasury withdraw approval zero; TRSRY and Operator sUSDS balances unchanged.
- Old Heart, Distributor and old EmissionManager Kernel memberships false.
- Current Heart, current EmissionManager, Operator, BondCallback and PriceConfig V1 memberships
  unchanged and active; current Heart enabled, Operator internally inactive.
- Old EmissionManager's mint approval unchanged, demonstrating the separate cleanup requirement.

The actual signer-free preview using the then-named `KernelBatch.executeActions` at block
26,576,526 also passed
all three Kernel calls and all three current Heart beats across a 24-hour cycle. The script
restored its snapshot and skipped the multisig proposal. It used read-only remappings to
installed dependencies in a sibling worktree with an identical lockfile. The preview
reported Safe nonce 2007 (informational only), MultiSend target
`0x40A2aCCbd92BCA938b02010E17A5b8929b49130D`, calldata hash
`0x5787a56a31b962af534c144ff3842547b7833aca4d2c5ae5d3f15c415e0147c3`, and Safe transaction
hash `0x99f4e4faad31be972fb95621ca3f212ce785da0f99eabb8c478bc76d680a5668`.

At block 26,576,891 the revised versioned Kernel keys and TreasuryCustodianBatch args were
decoded and re-simulated. All three Kernel removals and the approval reduction succeeded;
the Operator's sUSDS approval became zero, the treasury balance did not change, and Operator
remained installed. At block 26,576,967 the final `setWithdrawerApproval` step with desired
amount zero was re-simulated; the approval was zero and treasury custody was unchanged.
The final signer-free preview using the then-named `TreasuryCustodianBatch.executeActions` at
that block passed the
action simulation and all three Heart beats, restored the snapshot, and skipped proposal
submission. Its preview reported Safe nonce 2007 (informational only),
MultiSend target `0x40A2aCCbd92BCA938b02010E17A5b8929b49130D`, calldata hash
`0xa12a14abf61b6e48d8064d1d3895cef9e37cb7029ce3ec642f7ce4fe990d910c`, and Safe transaction
hash `0x8cb02c269abf39bcbe08fa35f21c60bbe6fb92ab05821dacb9672c449a02fdca`.

Ten focused TreasuryCustodianBatch tests passed, including ordered mixed approval targets,
unknown and duplicate actions, empty actions, unchanged approvals, zero and maximum amounts,
and fuzzing of withdrawal and debtor approval calculations. Scoped Forge lint and formatting
checks passed.

After extracting the shared `MultipleActionBatchScript` entry point and named action schema,
five focused KernelBatch tests and the ten TreasuryCustodianBatch tests passed (15 total).
All three actual signer-free batch previews (both Kernel batches and TreasuryCustodian) passed
at block 26,577,014, including three Heart beats per batch. The preview calldata and Safe
transaction hashes were unchanged. A read-only simulation at that block confirmed all five
approved policy memberships became inactive, Operator's sUSDS withdrawal approval became zero
without changing treasury custody, and Operator, BondCallback, PriceConfig V1 and the current
Heart and EmissionManager remained installed.

After adding raw-address resolution to `MultipleActionBatchScript`, 20 focused tests passed
(nine KernelBatch and eleven TreasuryCustodianBatch tests). All three unsigned previews were
repeated at block 26,577,061 with identical hashes and three successful Heart beats each.

After standardizing the action array name to `args.actions` and replacing Solmate-specific
types with narrow address-typed treasury interfaces, all 20 focused tests passed again.
The three actual unsigned previews at block 26,577,126 passed with identical hashes and all
three Heart beats per batch.

With the worktree dependencies installed from the unchanged lockfiles, all 20 focused tests
passed again using the repository's normal dependency paths. The canonical `pnpm run lint:check`
completed over the entire codebase with no diagnostics on the created or modified Solidity
files; formatting, JSON, Markdown, TOML and REUSE checks passed. Unrelated lint diagnostics
were left untouched.

Recheck live authority, balances, approvals and contract addresses before signing. Do not
reuse a stale Safe nonce. Re-preview any changed batch, and resolve the separate MINTR approval
cleanup before considering the full retirement ready. No signing, submission, or broadcast
has been performed.
