<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Sepolia standalone PRICE repair

This repair runs separately from Burner Loans. The keeper is off on live Sepolia, so the
repair can proceed in steps. Keep the keeper off throughout.

## Starting state

Sepolia chain ID is 11155111. We checked the state on 9 December 2026 at block 12301253
(timestamp 1796807400). Check it again before execution.

| Item | Observed state |
| --- | --- |
| Kernel | `0x4b0BBa51cE44175a9766f7e55e3d122a9F4BE78E` |
| Old deployer EOA, Kernel executor and RolesAdmin admin | `0x1A5309F208f161a393E8b5A253de8Ab894A67188` (software wallet); pending admin zero |
| New deployer EOA (operator-selected) | `0x3dC70606c76125282084Dc37F6f7B1e3A1CE6A5e`; not an administrator |
| New DAO Safe | `0x9766A436275D62138e65e715167cF850A5d1D8cf`; v1.5.0+L2, sole owner deployment EOA, threshold 1, nonce 0, no modules or guards |
| Emergency Safe | `0x81E6E5Ba12a11ceed3E8BfE825B56ae9b7260691`; retain existing roles |
| RolesAdmin / ROLES | `0xf33133E5356B9534e794468dAcD424D11007f1cF` / `0xEdd6ebFFeD7D29947957d096dd55e82F523ceb86` |
| OHM | `0x784cA0C006b8651BAB183829A99fA46BeCe50dBc`, 9 decimals |
| PRICE v1.1 | `0x3bD25E292dC36b674BBF1EEecaAB4565bf2eF241`; USD price reverts on stale feed `0x2b85C659B427e5D948EADAec219DA37D619fede1` |
| PriceConfig v1 | `0x68009f5e809C5A3438438312F8EEFB9F5C73d534`, active |
| Heart | `0x1dc2c4E15189a7aa61Eff2b3DD3D5EAe8fA03377`; enabled, 1,000-second cadence |
| TRSRY / MINTR | TRSRY inactive; MINTR active; do not change either enablement |
| DepositManager v1.0 | `0x2C9658b32E59cC4eb5aC90e2A3795C9E7fCaa644`; retain USDS deposits |
| ReceiptTokenManager | `0x95F6CfFFCbdaecB76f1cA335Ceda4247c45B45E4`; reuse |
| FLOAN and new lending graph | Not installed / no recorded deployment; reconfirm before deploying |
| Governor / OCG timelock | Not configured; use direct authorized administration |

The Kernel has 24 active policies. PRICE has five active dependents, in this exact order:

1. PriceConfig v1.
2. YRF (`0xf8ABE1D9502BbcaD4576433490D851D03c22A6B4`).
3. Operator (`0xd5405C517631b15C5814fdb7E612ba4c86fC2f75`).
4. Heart.
5. EmissionManager (`0x79cF5D3824CaBD3C7617F8470B94033EB10b28CA`).

Heart's original six tasks and selectors are:

| Index | Target | Selector |
| --- | --- | --- |
| 0 | `0x0bE69702E83f06A027E6841B614f6946d1265441` | `0x00000000` |
| 1 | `0x8B92A1dea210B7b7516443b52fdf5Dae677e93b0` | `0x8fd3ab80` |
| 2 | `0x46a01AE30571855FBB5988eEd9D116aa2A3f2377` | `0x00000000` |
| 3 | Operator | `0x7159a618` |
| 4 | YRF | `0x0b9663db` |
| 5 | `0x84785E392BfD02F97A9b84F85d86DEc11933ef81` (old emission task) | `0x00000000` |

The old emission task is enabled, but inactive in the Kernel. Its counter is zero. A Kernel
upgrade updates only active dependents. The old task still points to the old PRICE module.
On the fork, two beats passed after the PRICE upgrade. The third failed with `Price_BadFeed`.
Both managers still point to old PRICE; both counters are zero at block 12301253.
The old OHM/ETH feed last updated at timestamp 1762510377, and Heart last beat at
1762512552. The old deployer EOA still has `admin` and `price_admin`. All seven observations are $30.
All three beats passed once we replaced index 5 with the active EmissionManager. The new
manager is disabled. Keep emissions off and leave YRF and Operator unchanged.

## Commands and artifact scope

Use the project scripts and RPC settings. Review each action before approving any broadcast.
The new deployer uses a Ledger. The old deployer uses a local Cast software wallet for admin calls.
Set the Ledger index and Cast wallet name below. Check both against the addresses in the table.

```bash
# Replace ... with the verified Ledger mnemonic index and Cast wallet name.
DEPLOYER_LEDGER_INDEX=...
OLD_DEPLOYER_ACCOUNT=...
SAFE_OWNER_LEDGER_INDEX=$DEPLOYER_LEDGER_INDEX
SEQ=src/scripts/deploy/savedDeployments
ARGS=src/scripts/ops/batches/args
```

Use one deployment sequence and three batch scripts: `KernelBatch`,
`HeartPeriodicTasksConfig` and `PriceConfigV2Batch`. The first two set
`skipHeartbeatValidation: true` next to `name` and `args`. Only supported testnets allow this.
All calls and checks other than the heartbeat check still run. The last batch checks all
three beats. Then run three unmocked beats on a fresh fork.

PriceConfig v1 stays active in the Kernel. It can still set the minimum target price.
The keeper stays off. Do not pause or restart Heart.
Do not merge, broadcast, or change the registry without the appropriate approval.

## Stage 1 repair

Check the starting state and both signers first. The commands below only run previews.
Wait for separate broadcast approval before using the broadcast flags. Wait for confirmed
receipts before moving to the next step.

1. Deploy all five contracts in one sequence. Start with the mock OHM/USD feed (18 decimals,
   $30, current timestamp, completed round, owned by the old deployer EOA). Deploy PRICE v1.2 next
   (1,000-second observation frequency and $10 minimum target price). Then deploy
   ChainlinkPriceFeeds, ERC4626Price and PriceConfigv2.

   On broadcast, the script writes the feed to `current.sepolia.external.chainlink.ohmUsdPriceFeed`.
   It also writes the module, submodule and policy addresses. Previews leave the registry intact.
   Check all receipts, the PRICE version and bindings, and the feed owner and timestamp.
   The registry writer needs the project's Prettier tools. Check that they are available before
   any approved broadcast.

   ```bash
   ./shell/deployV3.sh --chain sepolia --ledger "$DEPLOYER_LEDGER_INDEX" --env .env --sequence "$SEQ/price_v1_2_deploy_sepolia.json" --broadcast false
   ```

2. Preview the two ordered Kernel actions from the old deployer EOA: upgrade PRICE, then activate
   PriceConfigv2. Do not deactivate PriceConfig v1. Confirm both receipts before
   starting the Heart batch.

   ```bash
   ./shell/safeBatchV2.sh --contract KernelBatch --function sendActions --chain sepolia --multisig false --account "$OLD_DEPLOYER_ACCOUNT" --env .env --args "$ARGS/KernelBatch_priceUpgrade_sepolia.json" --broadcast false
   ```

3. Replace Heart's obsolete emission task at index 5 with the active, disabled manager.
   The script checks the expected old task and validates the complete resulting task list.

   ```bash
   ./shell/safeBatchV2.sh --contract HeartPeriodicTasksConfig --function replacePeriodicTask --chain sepolia --multisig false --account "$OLD_DEPLOYER_ACCOUNT" --env .env --args "$ARGS/HeartPeriodicTasksConfig_replaceEmission_sepolia.json" --broadcast false
   ```

4. Set `lastObservationTime` in `PriceConfigV2Batch_configureOhm_sepolia.json` to the latest
   Sepolia block timestamp minus one second. The timestamp must be less than 1,000 seconds old
   when the batch adds OHM. The script reads the feed address from `external.chainlink.ohmUsdPriceFeed`
   in the updated registry. The typed args store seven $30 observations over 7,000 seconds.
   They use one Chainlink feed with a 24-hour freshness threshold. The batch installs both
   submodules and adds OHM. All three standard heartbeats must pass.

   ```bash
   ./shell/safeBatchV2.sh --contract PriceConfigV2Batch --function sendActions --chain sepolia --multisig false --account "$OLD_DEPLOYER_ACCOUNT" --env .env --args "$ARGS/PriceConfigV2Batch_configureOhm_sepolia.json" --broadcast false
   ```

   Across the three batches the seven ordered EOA calls are:

   | # | Target | Action |
   | --- | --- | --- |
   | 1 | Kernel | Upgrade PRICE to the newly deployed v1.2 |
   | 2 | Kernel | Activate PriceConfigv2 |
   | 3 | Heart | Remove obsolete emission task |
   | 4 | Heart | Add active disabled EmissionManager at index 5, selector zero |
   | 5 | PriceConfigv2 | Install ChainlinkPriceFeeds |
   | 6 | PriceConfigv2 | Install ERC4626Price |
   | 7 | PriceConfigv2 | Admit OHM with the reviewed typed args |

   Each EOA call is a separate transaction. The batch is not atomic. If a receipt fails or
   times out, check the confirmed receipts and current state. Then run only the calls that remain.

5. Once all receipts confirm, check PRICE, its submodules and the OHM data. Check both
   PriceConfig policies and the v1 policy's minimum target price permission. Check the six
   Heart tasks and that the active emission manager is disabled. Run three unmocked beats on
   a fresh fork. The script must print a $30 target price (18 decimals).

   ```bash
   HEART=$(jq -r '.current.sepolia.olympus.policies.OlympusHeart' src/scripts/env.json)
   forge script --profile deploy src/scripts/ops/batches/HeartPeriodicTasksConfig.sol:HeartPeriodicTasksConfig --sig 'verifyHeartbeats(address)' "$HEART" --rpc-url sepolia -v
   ```

   Do not use `--broadcast` for this verification or restart the keeper. This is the Stage 1 gate.

The feed is a test fixture, not a market oracle. Use `MockPriceFeedConfig` to change the price
and refresh the timestamp within 24 hours. Create and review local args for `configurePriceFeed`:

- `priceFeedName`: `external.chainlink.ohmUsdPriceFeed`
- `latestAnswer`: the chosen positive price (18 decimals)
- `timestamp`: current epoch seconds
- `roundId`: previous round plus one

The batch also sets `answeredInRound`. Use the old deployer EOA until the handoff. After the handoff,
use the new DAO Safe with `--multisig true --ledger "$SAFE_OWNER_LEDGER_INDEX"`.

```bash
./shell/safeBatchV2.sh --contract MockPriceFeedConfig --function configurePriceFeed --chain sepolia --multisig false --account "$OLD_DEPLOYER_ACCOUNT" --env .env --args "$ARGS/MockPriceFeedConfig_OHM_USD_sepolia.json"
```

## Stage 1b USDe and sUSDe setup

Sepolia's canonical USDe has 1,300 tokens in circulation. The old deployer holds none.
Use synthetic test tokens for this setup. `OwnedERC20` lets the owner mint more USDe. The
OpenZeppelin-based `MockERC4626` vault uses that token as its underlying asset.

1. Preview the deployment of the empty token and vault. The old deployer owns USDe.

   ```bash
   ./shell/deployV3.sh --chain sepolia --ledger "$DEPLOYER_LEDGER_INDEX" --env .env --sequence "$SEQ/usde_assets_deploy_sepolia.json" --broadcast false
   ```

   After approval, broadcast and check the receipts. The script writes `external.tokens.USDe`
   and `external.tokens.sUSDe` to the registry. Check the token owner and vault asset.

2. Preview the seed batch from the old deployer. It mints 99,900 USDe, deposits 1,000 USDe
   for vault shares, then mints another 100 USDe into the vault. The initial rate is about
   1.1 USDe per share. The old deployer holds the 1,000 shares and 98,900 liquid USDe.

   ```bash
   ./shell/safeBatchV2.sh --contract MockTokenBatch --function sendActions --chain sepolia --multisig false --account "$OLD_DEPLOYER_ACCOUNT" --env .env --args "$ARGS/MockTokenBatch_seedUSDe_sepolia.json" --broadcast false
   ```

   After broadcast, check the four receipts, token supply (100,000 USDe), vault assets
   (1,100 USDe), share supply (1,000 sUSDe), balances and conversion rate. Do not rerun the
   mint actions after they confirm.

3. Use the existing Sepolia Chainlink USDe/USD feed at `0x55ec7c3ed0d7CB5DF4d3d8bfEd2ecaf28b4638fb`.
   It reports 8 decimals and was fresh at the last check. The args use a 90,000-second freshness
   limit and a 1% quote tolerance. Check the feed and refresh expected prices before the preview.
   The feed tracks canonical USDe, not the synthetic token.

   `PriceConfigV2Batch` adds USDe first, then sUSDe. The vault adapter derives the sUSDe price
   from the underlying price and the vault's actual conversion rate. It needs no separate sUSDe
   market feed. Neither asset stores a moving average.

   ```bash
   ./shell/safeBatchV2.sh --contract PriceConfigV2Batch --function sendActions --chain sepolia --multisig false --account "$OLD_DEPLOYER_ACCOUNT" --env .env --args "$ARGS/PriceConfigV2Batch_addUSDe_sepolia.json" --broadcast false
   ```

   All three heartbeat checks must pass before broadcast. Confirm both assets are approved,
   their prices match the reviewed quotes, and OHM still returns $30. Run the three unmocked
   fork beats again. The keeper stays off.

   To raise the vault exchange rate later, the USDe owner can mint underlying directly into
   the vault. Minting underlying without issuing shares increases assets per share.

## Stage 2 Burner Loans handoff

Send the updated registry to the separate `feat/burner-loans-sepolia` worktree. Include the
confirmed PRICE v1.2, PriceConfigv2, Chainlink/ERC4626 submodule, mock OHM feed and both USDe
token addresses. Confirm USDe and sUSDe are registered in PRICE.
Confirm Heart has six tasks and uses the active, disabled EmissionManager. Confirm the old
price getters work and all three fork beats pass. Do not deploy Burner Loans here.
The DAO Safe migration is a separate operation with its own receipt checks. This repair does
not change roles or the Kernel executor.

## Stage 3 DAO Safe handoff

Do not run this stage until Burner Loans deployment and configuration pass their checks. Verify
the new Safe, its signers, threshold and nonce. Check the current fifteen DAO roles against
`RolesAdminBatch_prepareDaoHandoff_sepolia.json` and `RolesAdminBatch_revokeOldDaoRoles_sepolia.json`.
The old deployer still holds the ten pre-Burner Loans roles. The remaining five are for Stage 2.
Keep the emergency Safe's roles intact.

At the start of Stage 3, set `current.sepolia.olympus.multisig.dao` to the verified new Safe
`0x9766A436275D62138e65e715167cF850A5d1D8cf`. The handoff args use this key for the new owner.
Keep `olympus.config.KernelExecutor` and `olympus.config.RoleAdmin` unchanged until their
transitions confirm. Do not change the DAO key during Stage 1 or Stage 2.

The sUSDe vault has no owner or admin. Transfer USDe ownership to hand over its mint function.
This does not transfer USDe tokens, sUSDe shares or other funds held by the old deployer.

1. From the old deployer, grant the reviewed roles to the new Safe. Nominate it as the new
   RolesAdmin administrator. Transfer ownership of the OHM mock feed and test USDe, and
   nominate the Safe as the Composites owner. The roles batch rejects a self-handoff if the
   DAO key still points to the old deployer. Check the receipts before proceeding.

   ```bash
   ./shell/safeBatchV2.sh --contract RolesAdminBatch --function sendActions --chain sepolia --multisig false --account "$OLD_DEPLOYER_ACCOUNT" --env .env --args "$ARGS/RolesAdminBatch_prepareDaoHandoff_sepolia.json" --broadcast false
   ./shell/safeBatchV2.sh --contract OwnershipBatch --function sendActions --chain sepolia --multisig false --account "$OLD_DEPLOYER_ACCOUNT" --env .env --args "$ARGS/OwnershipBatch_prepareDaoHandoff_sepolia.json" --broadcast false
   ```

2. After the preparation receipts confirm, the Safe accepts RolesAdmin and Composites.

   ```bash
   ./shell/safeBatchV2.sh --contract RolesAdminBatch --function sendActions --chain sepolia --multisig true --ledger "$SAFE_OWNER_LEDGER_INDEX" --env .env --args "$ARGS/RolesAdminBatch_acceptDaoHandoff_sepolia.json" --broadcast false
   ./shell/safeBatchV2.sh --contract OwnershipBatch --function sendActions --chain sepolia --multisig true --ledger "$SAFE_OWNER_LEDGER_INDEX" --env .env --args "$ARGS/OwnershipBatch_acceptDaoHandoff_sepolia.json" --broadcast false
   ```

   Confirm the Safe executes both batches. Check the new admin, owners and pending fields.

3. From the old deployer, change the Kernel executor to the Safe. The existing script reads
   the DAO address from the registry. Preview first.

   ```bash
   forge script --profile deploy src/scripts/ops/ChangeKernelExecutor.s.sol:ChangeKernelExecutorScript --rpc-url sepolia --account "$OLD_DEPLOYER_ACCOUNT" --sender 0x1A5309F208f161a393E8b5A253de8Ab894A67188
   ```

   Check both authorities on chain after the receipts confirm. Set the two config keys to
   the confirmed addresses.

4. Confirm the Safe holds all reviewed roles and can administer the protocol. Only then revoke
   the old deployer's roles through the Safe.

   ```bash
   ./shell/safeBatchV2.sh --contract RolesAdminBatch --function sendActions --chain sepolia --multisig true --ledger "$SAFE_OWNER_LEDGER_INDEX" --env .env --args "$ARGS/RolesAdminBatch_revokeOldDaoRoles_sepolia.json" --broadcast false
   ```

   Confirm the new roles and emergency roles remain, the old roles are gone, and the three
   fork beats pass. Run the Burner Loans verifier again.

## Stage 1 no-broadcast validation

The five-contract deployment preview passed at Sepolia block 12301253 (Solc 0.8.36).
The result listed the feed under `external.chainlink.ohmUsdPriceFeed`. Both adapters used
the new PRICE module. The preview estimated 96,477,022 gas in total. The largest transaction
used an estimated 41,446,938 gas (block limit 200,000,000). Check gas estimates again before
approved broadcast. `env.json` did not change.

The three batches passed on the Sepolia fork at block 12301253 with both the deploy
(Solc 0.8.36) and multisig (Solar) profiles. A temporary script read the three actual args files.
It ran each batch builder and snapshot check, then applied the calls only to fork state.
The first two batches checked their results but skipped the beats. The last PRICE batch
passed three beats using the standard oracle quote replay. The Heart script then passed
three unmocked beats and restored timestamp 1796807400.

PriceConfig v1 set the new module's minimum target to $11 on the fork. It then set it
back to $10. This confirms the policy now points to the new PRICE module. The testnet-only
skip failed on a production chain. The other function in the same args file still checked
all three beats. The script read the Chainlink feed from the fork's registry without editing the args.

A separate preview queued a replacement Chainlink submodule. It ran the delayed upgrade
after one day and passed three more beats on both profiles. This action is not in the Stage 1 args.
The 15 existing KernelBatch tests passed. We checked the live starting state again on
10 December. The temporary script is not part of the change. We sent no live transactions
and made no registry writes.

```bash
forge script --profile deploy src/scripts/deploy/DeployV3.s.sol:DeployV3 --sig 'deploy(string)' src/scripts/deploy/savedDeployments/price_v1_2_deploy_sepolia.json --rpc-url sepolia --fork-block-number 12301253 --sender 0x3dC70606c76125282084Dc37F6f7B1e3A1CE6A5e --slow -v
forge lint --report-unused-suppressions src/scripts/ops/batches/KernelBatch.sol src/scripts/ops/batches/PriceConfigV2Batch.sol src/scripts/ops/batches/HeartPeriodicTasksConfig.sol src/scripts/ops/lib/BatchScriptV2.sol src/scripts/deploy/DeployV3.s.sol
```

## Execution status

Stage 1 PRICE repair completed on 10 December 2026. All 19 transactions succeeded. Three
unmocked fork beats passed. The target price was $30. Both PriceConfig policies stay active.
Emissions stay off.

Stage 1b completed on 10 December 2026. All eight transactions succeeded. The vault holds
1,100 USDe for 1,000 sUSDe shares. The old deployer holds 98,900 liquid USDe.
At the final price check after block 12308380, USDe was $0.99974021 and sUSDe was about
$1.09971423. OHM was $30. Three unmocked fork beats passed with a $30 target price.

Stage 2 is ready to start. The keeper and emissions stay off. Stage 3 follows Burner Loans.
