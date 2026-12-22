<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Retire Boosted Liquidity on Ethereum mainnet

**Unsigned draft.** This DAO MS batch removes only the two manager policies. OHM recovery
is deliberately deferred; no burn, role changes, OCG proposal or other policy retirements
are included.

## Readiness

Read-only Ethereum RPC calls at block **26,576,377** (chain ID 1); balances, permissions,
manager flags and the DAO MS and Timelock role state were confirmed again at **26,576,455**:

| Contract or authority | Address |
| --- | --- |
| Kernel | `0x2286d7f9639e8158FaD1169e76d1FbC38247f54b` |
| Kernel executor (DAO MS) | `0x245cc372C84B3645Bf0Ffe6538620B04a217988B` |
| RolesAdmin | `0xb216d714d91eeC4F7120a732c11428857C659eC8` |
| RolesAdmin admin (OCG Timelock) | `0x953EA3223d2dd3c1A91E9D6cca1bf7Af162C9c39` |
| Timelock admin (GovernorBravoDelegator) | `0x0941233c964e7d7Efeb05D253176E5E634cEFfcD` |
| ROLES | `0x6CAfd730Dc199Df73C16420C4fCAb18E3afbfA59` |
| MINTR | `0xa90bFe53217da78D900749eb6Ef513ee5b6a491e` |
| BLREG | `0x375E06C694B5E50aF8be8FB03495A612eA3e2275` |
| OHM | `0x64aa3364F17a4D01c6f1751Fd97C2BD3D7e7f1D5` |
| Lido manager | `0xafe729d57d2CC58978C2e01b4EC39C47FB7C4b23` |
| LUSD manager | `0xF451c45C7a26e2248a0EA02382579Eb4858cAdA1` |

| Check | Lido | LUSD |
| --- | --- | --- |
| Manager internal active flag | False | False |
| Kernel policy active | True | True |
| MINTR mint approval | 0 | 0 |
| OHM balance (9 decimals) | 379.185085295 | 0 |
| All five requested permissions | Granted | Granted |

BLREG `activeVaultCount()` is zero, MINTR is active, and RolesAdmin is a live policy. The DAO
MS, OCG Timelock and Emergency MS do not hold `liquidityvault_admin`. The Lido manager's OHM
allowance to MINTR is zero. The DAO MS can remove the policies but cannot grant itself the
role needed for a later burn.

At block 26,575,639, the supplied clone inventory was 109 Lido and 50 LUSD clones. Three Lido
clones still staked 65.762523338373299971 BPT, representing approximately 2.9763 wstETH and
383.12 OHM at that snapshot; there were no LUSD deposits. The manager balances were refreshed
at block 26,576,455; the clone inventory and pool estimates have not been re-enumerated.
The public RPC rejected the historical deployment-event query with HTTP 403 (archive token
required), so owner exits have not been rehearsed against freshly enumerated clones.

## Remove only the two manager policies (DAO MS)

Use the existing `KernelBatch.sendActions` with
[KernelBatch_retireBoostedLiquidity_mainnet.json](args/KernelBatch_retireBoostedLiquidity_mainnet.json).
The DAO MS must be the Kernel executor. The two operations have zero ETH value and are ordered:

| Order | Target | Call |
| --- | --- | --- |
| 1 | Kernel | `executeAction(3, 0xafe729d57d2CC58978C2e01b4EC39C47FB7C4b23)` |
| 2 | Kernel | `executeAction(3, 0xF451c45C7a26e2248a0EA02382579Eb4858cAdA1)` |

The `deactivatePolicy` step encodes action `3` (`DeactivatePolicy`), not the manager's internal
`deactivate()`. Kernel deactivation
removes each policy and its module dependencies and revokes these five permissions per manager:

| Module | Function | Selector |
| --- | --- | --- |
| MINTR | `mintOhm(address,uint256)` | `0x3a56e307` |
| MINTR | `burnOhm(address,uint256)` | `0xaaf0ad5a` |
| MINTR | `increaseMintApproval(address,uint256)` | `0x359fe780` |
| BLREG | `addVault(address)` | `0x256b5a02` |
| BLREG | `removeVault(address)` | `0xceb68c23` |

Before the DAO MS executes, confirm both internal flags are false, both Kernel memberships are
still active, both mint approvals are zero and there are no active BLREG vaults. Record the
manager balances, which will remain in custody for future recovery. Recheck that the DAO MS
still controls the Kernel, preview the batch against current state and ensure Heart validation
passes before any signing.

For a signer-free Foundry preview, with dependencies installed and a mainnet RPC configured:

```bash
forge script --profile multisig src/scripts/ops/batches/KernelBatch.sol:KernelBatch \
    --sig 'sendActions(bool,string,string)' true \
    src/scripts/ops/batches/args/KernelBatch_retireBoostedLiquidity_mainnet.json '' \
    --rpc-url mainnet --sender 0x245cc372C84B3645Bf0Ffe6538620B04a217988B
```

Do not supply a broadcast flag. The Safe nonce and signatures are intentionally not fixed here.

## Postconditions and verification

A read-only `eth_simulateV1` call using the deployed contracts at block 26,576,455 simulated
only the two DAO MS actions. The JSON args were parsed, the Kernel targets resolved from
`env.json`, and the calldata checked against the ABI. All 48 simulation calls (two actions
and 46 pre/post reads) succeeded, with the following simulated final state:

- Both manager balances unchanged: 379.185085295 OHM in Lido and zero in LUSD.
- OHM total supply unchanged at 19,687,247,387,455,164 base units.
- Both manager internal flags and both Kernel policy memberships false.
- All ten MINTR/BLREG permissions false; both mint approvals zero.
- BLREG active-vault count zero; Lido OHM allowance to MINTR zero.
- Timelock and DAO MS `liquidityvault_admin` role false.

Additional read-only simulations confirmed that a DAO MS burn without the role, DAO MS grant,
Timelock Kernel deactivation and burn after Kernel deactivation even with the role all revert.
Reactivating only Lido's Kernel membership restored its burn path without setting the internal
flag or increasing the mint approval or registry count; the simulated grant/burn/revoke followed
by Kernel deactivation again succeeded.

The actual Foundry preview using the then-named `KernelBatch.executeActions` at block
26,576,377 also succeeded, with
the DAO MS as owner, both actions resolved from the args file, both calls simulated successfully,
and all three Heart beats over a 24-hour cycle validated. The script restored the snapshot
and explicitly skipped proposing the multisig transaction. The preview used existing installed
dependencies from a sibling worktree with an identical `soldeer.lock`, via read-only import
remappings; no dependency installation was needed.

After migrating both scripts to the shared `MultipleActionBatchScript` named-action format, the actual
Boosted Liquidity preview was repeated at blocks 26,577,014, 26,577,061 and 26,577,126. Both actions and all three Heart
beats passed again, with identical Safe transaction and calldata hashes.

Preview details (informational only; refresh ahead of execution):

- Safe nonce: `2007`.
- MultiSend target: `0x40A2aCCbd92BCA938b02010E17A5b8929b49130D`.
- MultiSend calldata hash: `0xc92c8ad76c08c0538ad191fe1b1dcc90186cb5575664b50291dc48c40ad0c32e`.
- Safe transaction hash: `0x6c3d87b0738f95cb6e56cef7522dcb3d7ffefd46c1a1f300a2a31675b69654c5`.

Both previews test the uninstall-only actions against state with recovered OHM still held by the
Lido manager. They do not test signed Safe MultiSend execution. No live transactions were sent,
no signatures were created, and no clone-owner exits were exercised.

## Future recovery for remaining vault owners

The retired manager contracts and vault clones remain deployed. An owner can use their clone's
`emergencyWithdraw(lpAmount, minTokenAmounts)` while the manager's internal active flag is
false; this unstakes and exits the pool, sends wstETH or LUSD to the owner and sends the recovered
OHM to the manager. It does not require manager Kernel permissions. Owners must check their
actual stake, pool token order, slippage and minimum outputs before withdrawing. Normal withdrawal
and reward claim remain disabled. This batch neither withdraws individual positions nor claims
their rewards.

The already recovered OHM and any OHM recovered later remain in the managers until a separately
approved recovery flow. A future OCG vote could grant `liquidityvault_admin` back to the DAO MS
through RolesAdmin. The role alone will not restore the burn permission after Kernel deactivation.

When recovery is authorized:

1. Confirm the DAO MS holds `liquidityvault_admin` following the future governance action. Read
   the current manager balance and verify authority, MINTR activity and the internal inactive flag.
2. DAO MS executes Kernel `ActivatePolicy` (action `2`) for only the manager that needs burning.
   This temporarily restores all five permissions, not just burn. Never call its internal
   `activate()` or enable deposits. Verify the flag remains false, registry count zero and
   mint approval zero.
3. DAO MS calls `emergencyBurnOhm` on that manager with the exact current non-zero balance.
   Verify completion and the remaining balance.
4. DAO MS deactivates that one policy again and verifies that all five permissions are gone.

Minimize the reactivation window: while the policy is installed its permissions are restored
until the DAO MS retires it again. Review whether the future role grant should be temporary,
since it authorizes other manager administration functions as well. If authority or module
configuration changes, review and simulate the new arrangement rather than reusing this draft.
