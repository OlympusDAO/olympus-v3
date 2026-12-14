<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Sepolia Burner Loans and Composites launch

Transfer control of the Sepolia installation (chain ID 11155111) to the new DAO Safe first.
Then launch Burner Loans and Composites using Safe batches. Keep the Heart keeper off.

Stage 1 completed the PRICE upgrade, Heart repair and USDe/sUSDe setup on 10 December 2026.
Use the deployed contracts and the merged registry. See the [Stage 1 runbook](price_v1_2_upgrade_sepolia.md)
for addresses and receipts. Do not repeat Stage 1.

This runbook starts from the state after Stage 1. Check the current chain and receipts before each
step. When resuming, start at the first incomplete step. The [mainnet launch runbook](../burner_loans_launch_runbook.md)
defines the protocol settings. Do not run the mainnet Activator on Sepolia.

## Starting state

The table reflects Stage 1 readback and the fork rehearsal. Check each entry before deployment.

| Item | Expected state |
| --- | --- |
| Kernel | `0x4b0BBa51cE44175a9766f7e55e3d122a9F4BE78E` |
| Old deployer (EOA) | `0x1A5309F208f161a393E8b5A253de8Ab894A67188`; current DAO, Kernel executor and RolesAdmin admin; pending admin zero |
| New deployer (EOA) | `0x3dC70606c76125282084Dc37F6f7B1e3A1CE6A5e`; no admin rights |
| New DAO Safe | `0x9766A436275D62138e65e715167cF850A5d1D8cf`; v1.5.0+L2, sole owner new deployer, threshold 1, nonce 0, no modules or guards |
| Emergency Safe | `0x81E6E5Ba12a11ceed3E8BfE825B56ae9b7260691`; keep existing roles |
| RolesAdmin / ROLES | `0xf33133E5356B9534e794468dAcD424D11007f1cF` / `0xEdd6ebFFeD7D29947957d096dd55e82F523ceb86` |
| OHM | `0x784cA0C006b8651BAB183829A99fA46BeCe50dBc`, 9 decimals |
| PRICE v1.2 | `0xF489F38BF8d98A5C10a030f8C16624f6764CD27A` |
| PriceConfigv2 | `0x321C6428668606f242d19c19C8FBeDaA5C33AC02`; old PriceConfig still active |
| Test USDe | `0x843B30AF18D2589f9FEDC5F204823Eb25a58a9F1`; old deployer can mint |
| Test sUSDe | `0x562E88267812AF06D8068deDaA1e5f5b7cD5259E`; synchronous ERC4626 vault |
| Heart | `0x1dc2c4E15189a7aa61Eff2b3DD3D5EAe8fA03377`; enabled, 1,000-second cadence |
| TRSRY / MINTR | TRSRY inactive; MINTR active; keep both states |
| DepositManager v1.0 | `0x2C9658b32E59cC4eb5aC90e2A3795C9E7fCaa644`; keep USDS deposits |
| ReceiptTokenManager | `0x95F6CfFFCbdaecB76f1cA335Ceda4247c45B45E4`; reuse |
| FLOAN and new lending graph | Not installed or recorded in the registry |
| Governor / OCG timelock | Not configured; use direct admin calls |

The old deployer held about 0.11 test ETH and the new deployer held 4.09 test ETH.
Check balances and access to both wallets. The [Safe transaction service](https://api.safe.global/tx-service/sep/api/v1/safes/0x9766A436275D62138e65e715167cF850A5d1D8cf/)
recognizes the new Safe. Its singleton, `0xEdd160fEBBD92E350D4D398fb636302fccd67C7e`, matches the
[official deployment registry](https://github.com/safe-global/safe-deployments/blob/main/src/assets/v1.5.0/safe_l2.json).
A threshold of one is a starting arrangement. It does not provide multi-party security.

Heart had six tasks at block 12313223. Check this order and the selectors.

| Index | Target | Selector |
| --- | --- | --- |
| 0 | `0x0bE69702E83f06A027E6841B614f6946d1265441` | `0x00000000` |
| 1 | `0x8B92A1dea210B7b7516443b52fdf5Dae677e93b0` | `0x8fd3ab80` |
| 2 | `0x46a01AE30571855FBB5988eEd9D116aa2A3f2377` | `0x00000000` |
| 3 | Operator | `0x7159a618` |
| 4 | YRF | `0x0b9663db` |
| 5 | `0x79cF5D3824CaBD3C7617F8470B94033EB10b28CA` (EmissionManager, active policy but disabled task) | `0x00000000` |

Do not change the six tasks. Keep EmissionManager off.

## Set up the shell

Run from the repository root in Bash or Zsh with the existing dependencies and RPC setup. Set the
addresses and paths below. Check the addresses against the chain.

```bash
DEPLOYER_ADDRESS=0x3dC70606c76125282084Dc37F6f7B1e3A1CE6A5e
OLD_DEPLOYER_ADDRESS=0x1A5309F208f161a393E8b5A253de8Ab894A67188
NEW_DAO_ADDRESS=0x9766A436275D62138e65e715167cF850A5d1D8cf
TEST_USDE=0x843B30AF18D2589f9FEDC5F204823Eb25a58a9F1
OHM=0x784cA0C006b8651BAB183829A99fA46BeCe50dBc
DAI=0x0bfE78f082d6f54fb6e5c8d3797ED9b6313395Ac
SEQ=src/scripts/deploy/savedDeployments
ARGS=src/scripts/ops/batches/args
```

Choose the flags for each wallet. Replace the placeholders in the following examples. The shell wrappers
take either `--account` and a Cast wallet name or `--ledger` and a mnemonic index. Direct Forge calls
and Cast calls use different Ledger flags. For Cast wallets, set these arrays:

```bash
DEPLOYER_FLAGS=(--account "<new-deployer-wallet>")
DEPLOYER_CAST_FLAGS=(--account "<new-deployer-wallet>")
OLD_DEPLOYER_FLAGS=(--account "<old-deployer-wallet>")
OLD_DEPLOYER_FORGE_FLAGS=(--account "<old-deployer-wallet>")
OLD_DEPLOYER_CAST_FLAGS=(--account "<old-deployer-wallet>")
SAFE_OWNER_FLAGS=(--account "<safe-owner-wallet>")
```

For each Ledger wallet, replace the matching array with the relevant form below. Use the same verified
old deployer index in all three old deployer arrays.

```bash
DEPLOYER_FLAGS=(--ledger "<new-deployer-index>")
DEPLOYER_CAST_FLAGS=(--ledger --mnemonic-index "<new-deployer-index>")
OLD_DEPLOYER_FLAGS=(--ledger "<old-deployer-index>")
OLD_DEPLOYER_FORGE_FLAGS=(--ledger --mnemonic-indexes "<old-deployer-index>")
OLD_DEPLOYER_CAST_FLAGS=(--ledger --mnemonic-index "<old-deployer-index>")
SAFE_OWNER_FLAGS=(--ledger "<safe-owner-index>")
```

The new deployer deploys contracts. The old deployer signs the four handoff transactions that need
its authority. After handoff, the Safe makes all admin calls. Check each wallet address. The Safe
owner signs each Safe proposal.

Forge and shell wrapper commands below are previews. Get approval before adding `--broadcast` to
Forge or `--broadcast true` to a shell wrapper. The `cast send` funding commands also need
separate approval. Wait for actual receipts; a Safe proposal is not an executed
transaction. EOA batches send separate transactions. If a batch stops partway through, check receipts
and state. Run only the actions that remain.

The deployment wrapper uses Solc 0.8.36 with 400 optimizer runs. The direct admin and verifier
commands use the default Solar profile.
Keep the reviewed companion scripts and args for execution. They form part of the reviewed plan.
If they are missing, restore or recreate and test them before running the plan.

## Stage 1 prerequisite

Stage 1 is complete. Verify the following on the current fork:

- PRICE v1.2 is installed and approves both collateral assets.
- The sUSDe price uses the vault's actual conversion rate.
- The OHM reference price and the six Heart tasks match Stage 1.
- The full Heart schedule runs three times on the fork.

Refresh stale feeds through their existing owner-controlled process if needed. The batch simulator
still runs Heart even when the keeper is off. Do not require a live beat or restart the keeper.

## Stage 2A: DAO Safe handoff

Complete this stage before deploying Burner Loans. Check that the Safe can sign and execute.
Check the old deployer's ten current roles, the Safe's owner, threshold, nonce and pending admin.
Keep the Emergency Safe's roles and unrelated legacy ownerships.

| Current role holder | Roles to transfer |
| --- | --- |
| Old deployer | `admin`, `price_admin`, `minter_admin`, `custodian`, `cooler_overseer` |
| Old deployer | `bridge_admin`, `bridge_configurator`, `emergency`, `emergency_shutdown`, `emergency_restart` |

The five new DAO roles belong to Stage 2B. Grant them straight to the Safe, not the old deployer.

Before preparing any handoff batch, set **only** `current.sepolia.olympus.multisig.dao` in
`src/scripts/env.json` to the verified new Safe. The args read their new holder or owner from that
key. Leave `olympus.config.KernelExecutor` and `olympus.config.RoleAdmin` unchanged until each
transfer succeeds on-chain.

1. The old deployer nominates the Safe as RolesAdmin admin. Confirm the pending admin.

   ```bash
   ./shell/safeBatchV2.sh --contract RolesAdminBatch --function sendActions --chain sepolia --multisig false "${OLD_DEPLOYER_FLAGS[@]}" --env .env --args "$ARGS/RolesAdminBatch_prepareDaoHandoff_sepolia.json"
   ```

2. The Safe accepts admin in one batch, then grants itself the ten existing roles in another.
   Wait for the first receipt before building the grant batch. Check the new admin, zero pending
   admin and all ten roles. Keep the old deployer's roles for now.

   ```bash
   ./shell/safeBatchV2.sh --contract RolesAdminBatch --function sendActions --chain sepolia --multisig true "${SAFE_OWNER_FLAGS[@]}" --env .env --args "$ARGS/RolesAdminBatch_acceptDaoHandoff_sepolia.json"
   ./shell/safeBatchV2.sh --contract RolesAdminBatch --function sendActions --chain sepolia --multisig true "${SAFE_OWNER_FLAGS[@]}" --env .env --args "$ARGS/RolesAdminBatch_grantExistingDaoRoles_sepolia.json"
   ```

3. The old deployer transfers the synthetic OHM/USD feed and test USDe to the Safe. These are
   two single-step ownership transfers. Then change the Kernel executor to the Safe.

   ```bash
   ./shell/safeBatchV2.sh --contract OwnershipBatch --function sendActions --chain sepolia --multisig false "${OLD_DEPLOYER_FLAGS[@]}" --env .env --args "$ARGS/OwnershipBatch_prepareDaoHandoff_sepolia.json"
   forge script src/scripts/ops/ChangeKernelExecutor.s.sol:ChangeKernelExecutorScript --rpc-url sepolia "${OLD_DEPLOYER_FORGE_FLAGS[@]}" --sender "$OLD_DEPLOYER_ADDRESS"
   ```

   Check both admin authorities, all ten roles and both owners on-chain. Set the two config keys
   to their confirmed addresses. Check that the registry has no existing Composites deployment.
   DeployV3 passes `olympus.multisig.dao` to its constructor, so the Safe will be its first owner.
   There is no existing Composites ownership to transfer. If an existing deployment is found,
   stop and review its ownership before continuing.

4. Check the Safe can execute the revocation batch. Only then revoke the ten old grants through
   the Safe. Check that the new grants and Emergency Safe roles remain.

   ```bash
   ./shell/safeBatchV2.sh --contract RolesAdminBatch --function sendActions --chain sepolia --multisig true "${SAFE_OWNER_FLAGS[@]}" --env .env --args "$ARGS/RolesAdminBatch_revokeOldDaoRoles_sepolia.json"
   ```

   Preview a Safe-authorized feed refresh with `MockPriceFeedConfig`. Run three full Heart beats
   on the fork. The six original tasks must remain in place.

This order needs four old-deployer transactions, not one for each role. The Safe handles the
role grants and revocations in batches. The handoff changes admin control, not token balances,
vault shares or LP NFTs. Fund the Safe separately as needed, with approval.

## Stage 2B: Burner Loans and Composites

The DAO Safe must hold both admin authorities before this stage. On a fresh graph, all 83 lending
setup calls run in four Safe transactions. Each Safe proposal still needs approval and execution.

| Batch | Calls |
| --- | ---: |
| Kernel membership | 23 |
| Roles | 11 |
| Launch (bindings, enables, settings and tasks) | 46 |
| Heart insertion | 3 |

Use the new deployer to create contracts. The six saved DeployV3 sequences contain 27 creations.
Deploy the SwapRouter from the Uniswap checkout in its own transaction.

### 1. Deploy services and the lending graph

Run the five sequences in order. Check each receipt and address in the registry. Keep the old manager
under `DepositManagerv1_0`. Use `DepositManager` for the new one.

Set `ETHERSCAN_API_KEY` in the shell or `.env` before deploying. After each deployment preview
passes, add `--broadcast true --verify true --verifier both` for the live run. The wrapper deploys
first and then submits sources to Etherscan and Sourcify. Record each creation receipt, the Etherscan
Contract tab's Exact Match, and Sourcify's creation and runtime matches.

If a match is missing, verify the deployed address. Use the original source and build settings.
For Etherscan, use the constructor args from the saved creation input.
See the [Etherscan guide](https://docs.etherscan.io/contract-verification/verify-with-foundry)
and the [Sourcify guide](https://docs.sourcify.dev/docs/verify-via-foundry/).

```bash
forge verify-contract --profile deploy --chain sepolia --verifier etherscan --watch \
  --constructor-args "$ENCODED_CONSTRUCTOR_ARGS" "$ADDRESS" "$SOURCE_CONTRACT"
forge verify-contract --profile deploy --chain sepolia --verifier sourcify --watch \
  --creation-transaction-hash "$CREATION_TX" "$ADDRESS" "$SOURCE_CONTRACT"
```

PriceCache still needs deployment. The existing `price_cache.json` sequence sets its USD scale to
18 decimals. The Kernel batch activates it; the launch batch enables it and binds it to Risk.

The Sepolia sequence leaves out the Activator. There is no OCG timelock on Sepolia. Keep the
mainnet sequence as it is.

```bash
./shell/deployV3.sh --chain sepolia "${DEPLOYER_FLAGS[@]}" --env .env --sequence "$SEQ/backing_oracle.json"
./shell/deployV3.sh --chain sepolia "${DEPLOYER_FLAGS[@]}" --env .env --sequence "$SEQ/deposit_manager_v1_1.json"
./shell/deployV3.sh --chain sepolia "${DEPLOYER_FLAGS[@]}" --env .env --sequence "$SEQ/price_cache.json"
./shell/deployV3.sh --chain sepolia "${DEPLOYER_FLAGS[@]}" --env .env --sequence "$SEQ/revenue_distributor.json"
./shell/deployV3.sh --chain sepolia "${DEPLOYER_FLAGS[@]}" --env .env --sequence "$SEQ/burner_loans_sepolia.json"
```

### 2. Install, activate and grant roles

Use the existing mainnet-named Kernel args. They resolve addresses from the current chain's registry.
Install FLOAN and activate 22 policies, excluding Auth and Lens. Review all actions before execution.
Grant six policy roles and five DAO roles with the shared RolesAdmin batch.

```bash
./shell/safeBatchV2.sh --contract KernelBatch --function sendActions --chain sepolia --multisig true "${SAFE_OWNER_FLAGS[@]}" --env .env --args "$ARGS/KernelBatch_prepareBurnerLoans_mainnet.json"
./shell/safeBatchV2.sh --contract RolesAdminBatch --function sendActions --chain sepolia --multisig true "${SAFE_OWNER_FLAGS[@]}" --env .env --args "$ARGS/RolesAdminBatch_prepareBurnerLoans.json"
```

| Policy | Role |
| --- | --- |
| Core | `deposit_operator` |
| Collateral | `burner_loans_collateral` |
| Debt | `burner_loans_debt` |
| Liquidate | `burner_loans_liquidation` |
| YieldClaimerTask | `burner_loans_yield_claimer` |
| LiquidatorTask | `burner_loans_liquidator` |

The DAO Safe receives `burner_loans_admin`,
`burner_loans_inventory_provider`, `revenue_distributor_admin`, `backing_admin` and
`deposit_manager_admin`.

### 3. Configure and enable lending and Heart tasks

Run `BurnerLoansSepoliaBatch` through the DAO Safe. It rejects EOA mode and other chains.
It checks the roles and graph, then follows the Activator order without a temporary admin.
Its args file holds the launch settings and points to the same role-grant args used in step 2.
Review both files. The verifier reads these same settings. Mainnet still uses the Activator.

The launch uses the action builders from `ConfigOperatorBatch`, `DepositManagerConfigBatch`
and `BurnerLoansConfigBatch`. They also work as standalone batches for future setups. Do not run
their examples as extra launch steps. The launch keeps each binding and enable call in its correct
order inside one Safe transaction.

The batch can resume a partial launch. It skips settings and enables that already match the args.
It adds only unset bindings, unlisted assets and other missing initial settings. Check each
remaining call in the preview. It stops on conflicting state, a paused policy or a disabled receipt
period. If Heart already has the launch tasks, or lending has begun, it must not add more calls.
A fully matching launch adds no calls. Use the maintenance batches for later changes.

The existing config timelock batches need bound and enabled queues. The market timelock also
needs an asset that is already configured. They cannot add the first market or bind its queues.
Use them for later changes, not the launch.

The batch runs these steps in order:

1. Bind the controllers. Enable BackingOracle and its queue. Select Auth.
2. Enable PriceCache, RevenueDistributor and custody. Set the fee and yield routes to send funds
   to the treasury through the distributor.
3. Bind Core, Config, Risk, Inventory and Payout. Enable the lending policies.

The batch names the Core operator and adds the asset, vault and market. Check these settings
against the reviewed mainnet values.

| Setting | Value |
| --- | --- |
| BackingOracle | $11.99 |
| Risk cache maximum age | 300 seconds (set in constructor) |
| Core operator name | `brn` |
| Custody asset and vault | Test USDe and sUSDe |
| Custody cap | 10 million USDe |
| Minimum deposit | 1 USDe |
| Custody period | 1 |
| Custody requires share withdrawal | No |
| Market withdraws as shares | No |
| Maximum LTV | 85% |
| Backing multiplier | 125% |
| Keeper reward | 1%, capped at 100 USDe |
| Term / maximum maturity horizon | 30 / 90 days |
| Fee base and slopes | Zero, with an 80% kink |
| Asset and global caps | 100,000 OHM each |

The batch also enables all seven config queues. Check their bindings, payout forwarding, debt cap
and MINTR approval. The batch adds USDe to Liquidator. It checks the task gas and scan limits set
in the constructor. It then enables all three tasks.

```bash
./shell/safeBatchV2.sh --contract BurnerLoansSepoliaBatch --function sendActions --chain sepolia --multisig true "${SAFE_OWNER_FLAGS[@]}" --env .env --args "$ARGS/BurnerLoansSepoliaBatch_initial.json"
./shell/safeBatchV2.sh --contract HeartPeriodicTasksConfig --function insertPeriodicTasks --chain sepolia --multisig true "${SAFE_OWNER_FLAGS[@]}" --env .env --args "$ARGS/BurnerLoansSepoliaBatch_insertHeartTasks.json"
```

The second batch inserts the three enabled tasks before Operator. Check that Heart has nine tasks.
Keep the original six tasks in their relative order, with the same selectors and cadence.
If the nine-task list already matches, skip the insertion. The Heart batch rejects a replay.

| New index | Task |
| --- | --- |
| 3 | Liquidator |
| 4 | YieldClaimer |
| 5 | RevenueDistributor |

Run three full beats on the fork. Use existing typed timelock and task batches for later changes.
Do not reuse the launch initializer.

### 4. Deploy the Composites swap router

Check the Uniswap V3 addresses on-chain.

| Contract | Address |
| --- | --- |
| Factory | `0x0227628f3F023bb0B980b67D528571c95c6DaC1c` |
| WETH | `0xfFf9976782d46CC05630D1f6eBAb18b2324d6B14` |
| Position manager | `0x1238536071E1c677A632429e3655c799b22cDA52` |

See the [Uniswap deployment list](https://developers.uniswap.org/docs/protocols/v3/deployments/v3-ethereum-deployments).
It has no entry for the legacy SwapRouter on Sepolia. SwapRouter02 and Universal Router do not
match the `ISwapRouter` ABI. Our adapter calls that ABI and gives token approvals straight to the
legacy router.

Use the same V3 adapter as mainnet for this launch. It limits each token approval, clears it after
the swap and checks actual balance changes. The adapter binds its router at deployment. Composites
binds its adapter the same way. To use Universal Router, deploy a new adapter and Composites contract.
The router's `execute` method takes commands and uses a different payment flow. See the
[Universal Router overview](https://developers.uniswap.org/docs/protocols/universal-router/overview).

Build the router in a separate Uniswap v3-periphery v1.0.0 checkout. Use the tag's locked deps
and build settings. This uses Solc `0.7.6+commit.7338295f`, Istanbul and 1,000,000 optimizer runs.
[Pinned Uniswap source and build files](https://github.com/Uniswap/v3-periphery/tree/464a8a49611272f7349c970e0fadb7ec1d3c1086)

```bash
UNISWAP_PERIPHERY=$(mktemp -d)
git clone --depth 1 --branch v1.0.0 https://github.com/Uniswap/v3-periphery.git "$UNISWAP_PERIPHERY"
git -C "$UNISWAP_PERIPHERY" rev-parse HEAD
```

Check that HEAD is `464a8a49611272f7349c970e0fadb7ec1d3c1086`, then build with the upstream Yarn
Classic commands. Keep this checkout and its build info for source verification.

```bash
yarn --cwd "$UNISWAP_PERIPHERY" install --frozen-lockfile
yarn --cwd "$UNISWAP_PERIPHERY" compile
```

The source build's creation code must hash to
`0x4ab2bb678b8aa5c9267d00ec2ac6e6603909f2a6c9e8c59daaaf5f4af1ba6710`.
Read the factory and WETH from the position manager, and check them against the table above.
Run Cast from the Olympus checkout to use its `sepolia` RPC alias.

```bash
SWAP_ROUTER_ARTIFACT="$UNISWAP_PERIPHERY/artifacts/contracts/SwapRouter.sol/SwapRouter.json"
SWAP_ROUTER_CODE=$(jq -er '.bytecode' "$SWAP_ROUTER_ARTIFACT")
POSITION_MANAGER=0x1238536071E1c677A632429e3655c799b22cDA52
UNISWAP_FACTORY=$(cast call "$POSITION_MANAGER" 'factory()(address)' --rpc-url sepolia)
UNISWAP_WETH=$(cast call "$POSITION_MANAGER" 'WETH9()(address)' --rpc-url sepolia)
cast chain-id --rpc-url sepolia
cast keccak "$SWAP_ROUTER_CODE"
cast estimate --rpc-url sepolia --from "$DEPLOYER_ADDRESS" --create "$SWAP_ROUTER_CODE" \
  'constructor(address,address)' "$UNISWAP_FACTORY" "$UNISWAP_WETH"
```

After the preview passes, sign the creation with the new deployer wallet. This sends a live
transaction. The chain ID and code hash checks must pass before Cast asks for a signature.

```bash
test "$(cast chain-id --rpc-url sepolia)" = 11155111 &&
test "$(cast keccak "$SWAP_ROUTER_CODE")" = 0x4ab2bb678b8aa5c9267d00ec2ac6e6603909f2a6c9e8c59daaaf5f4af1ba6710 &&
test "$UNISWAP_FACTORY" = 0x0227628f3F023bb0B980b67D528571c95c6DaC1c &&
test "$UNISWAP_WETH" = 0xfFf9976782d46CC05630D1f6eBAb18b2324d6B14 &&
cast send --rpc-url sepolia --chain 11155111 --from "$DEPLOYER_ADDRESS" "${DEPLOYER_CAST_FLAGS[@]}" \
  --create "$SWAP_ROUTER_CODE" 'constructor(address,address)' "$UNISWAP_FACTORY" "$UNISWAP_WETH"
```

Check the receipt, the 12,070-byte runtime, and the router's `factory()` and `WETH9()` getters.
Verify the new address on Etherscan and Sourcify with the build input from this checkout.
Keep the matching source, copyright notices and license available under
[GPLv2 section 3](https://opensource.org/license/gpl-2.0).

Record the receipt and set `current.sepolia.external.uniswap.UniswapV3SwapRouter` and
`current.sepolia.external.tokens.WETH` in `src/scripts/env.json` to the checked addresses.

### 5. Fund pools and the flash lender

Get separate approval for pool funding. Check the Safe's balances before building the pool batch.
The DAO handoff transfers authority. Token balances stay with their current holders until transferred.

| Token | Required allocation |
| --- | --- |
| Test USDe | 60,000 |
| OHM | 1,000 |
| DAI | 30,100 (includes 100 for the flash lender) |

At block 12333705, the Safe held none of these tokens. The old deployer held 98,900 test USDe,
1,000 test sUSDe shares, more than 1,000 OHM and 320 million DAI. Check both wallets again before
funding.

Decide which balances to transfer before building the mint proposal. If the old deployer is
retiring, its approved test-token balances can go to the Safe in the same transfers or in a
separate handoff. Read each `balanceOf(address)` at the current head, confirm the asset and
amount, and use that amount in both the preview and the signed send. Transfer sUSDe shares as
ERC-20 tokens if they are part of the handoff. Keep any balances needed for EOA smoke tests and
enough Sepolia ETH for the old deployer's remaining transactions. The pool amounts and 100 DAI
flash allocation stay fixed.

If a USDe transfer covers the 60,000 USDe allocation, skip the mint. Otherwise, check that the
Safe owns test USDe after handoff. Use `MockTokenBatch` to preview a mint straight to the Safe
for the amount still needed. The args below mint 60,000 test USDe when the Safe holds none.

```bash
cast call "$TEST_USDE" 'owner()(address)' --rpc-url sepolia
./shell/safeBatchV2.sh --contract MockTokenBatch --function sendActions --chain sepolia --multisig true "${SAFE_OWNER_FLAGS[@]}" --env .env --args "$ARGS/BurnerLoansSepoliaBatch_mintUSDe.json"
```

Use the old deployer's existing OHM and DAI balances. OHM has nine decimals and DAI has 18.
Preview each transfer with `cast call`. It uses `--from` to simulate the old deployer as the sender
and needs no wallet signature.

```bash
cast call "$OHM" 'transfer(address,uint256)(bool)' "$NEW_DAO_ADDRESS" 1000000000000 --from "$OLD_DEPLOYER_ADDRESS" --rpc-url sepolia
cast call "$DAI" 'transfer(address,uint256)(bool)' "$NEW_DAO_ADDRESS" 30100000000000000000000 --from "$OLD_DEPLOYER_ADDRESS" --rpc-url sepolia
```

Both previews must return `true`. Check that the signing wallet resolves to `OLD_DEPLOYER_ADDRESS`.

```bash
cast wallet address "${OLD_DEPLOYER_CAST_FLAGS[@]}"
```

After approval of the exact amounts, execute the Safe mint if needed and make the approved transfers.
The following commands **send live transactions**. `OLD_DEPLOYER_CAST_FLAGS` selects the Cast
account or Ledger that signs. `--from` sets the expected sender. Each token needs one signature.

```bash
cast send "$OHM" 'transfer(address,uint256)' "$NEW_DAO_ADDRESS" 1000000000000 --from "$OLD_DEPLOYER_ADDRESS" --rpc-url sepolia "${OLD_DEPLOYER_CAST_FLAGS[@]}"
cast send "$DAI" 'transfer(address,uint256)' "$NEW_DAO_ADDRESS" 30100000000000000000000 --from "$OLD_DEPLOYER_ADDRESS" --rpc-url sepolia "${OLD_DEPLOYER_CAST_FLAGS[@]}"
```

Check the receipts and the Safe's balances with `balanceOf(address)`. If the Safe already holds
funds for this allocation, review and reduce the mint or transfers to cover only the shortfall.
Never repeat confirmed funding transactions.

The shared `UniswapV3PositionBatch` creates both pools, approves the bounded spends, mints the
positions to the Safe and clears the approvals in one atomic transaction. The two pools use fee 3000.

| Pool | Expected address | Amounts |
| --- | --- | --- |
| OHM/USDe | `0xD91EC613B4152CF286E84c6240F2361fA42a4D1E` | 1,000 OHM and 30,000 USDe |
| DAI/USDe | `0xcb1423c6275e2daFD16C8331fD50F6D535937010` | 30,000 DAI and 30,000 USDe |

Check that both pools are fresh (factory `getPool` returns zero). If either exists, stop and review
its price and liquidity. Do not replay this seed batch against existing pools. The args set the
initial ticks, full range and minimum amounts at 99% of the desired spend.

Quote first. The checked-in args have `deadline: 0` so they cannot be sent as-is. Set a reviewed
future Unix timestamp before sending. Allow enough time for Safe execution, and re-check the quote.

```bash
./shell/safeBatchV2.sh --contract UniswapV3PositionBatch --function quote --chain sepolia --multisig true "${SAFE_OWNER_FLAGS[@]}" --env .env --args "$ARGS/BurnerLoansSepoliaBatch_seedPools.json"
./shell/safeBatchV2.sh --contract UniswapV3PositionBatch --function sendActions --chain sepolia --multisig true "${SAFE_OWNER_FLAGS[@]}" --env .env --args "$ARGS/BurnerLoansSepoliaBatch_seedPools.json"
```

Check the pool addresses, liquidity, both LP NFTs on the Safe and zero remaining approvals.
Check exact-input and exact-output swaps on a fork.

Reuse the Maker migrator at `0x0FEe724a2aE8653190462877CDB91755E989A926` for conversion.
The public mock flash lender at `0xcb22361599C259dfe92eB858232F94E41A0685CF` reports unlimited
DAI capacity but held no DAI. A real flash call failed on the fork until it received 100 DAI.
Get separate approval for that funding. No withdrawal method has been demonstrated for this mock.

Check the lender holds zero DAI. From the DAO Safe, prepare a DAI token transfer of 100 DAI to the
lender in the Safe Transaction Builder. Review this single call:

| Field | Value |
| --- | --- |
| To | DAI token `0x0bfE78f082d6f54fb6e5c8d3797ED9b6313395Ac` |
| Value | 0 ETH |
| Method | `transfer(address,uint256)` |
| Recipient | `0xcb22361599C259dfe92eB858232F94E41A0685CF` |
| Amount (18 decimals) | `100000000000000000000` |

Check the actual DAI balance, fee and full repayment on the fork before enabling the route.

### 6. Deploy and enable Composites

```bash
./shell/deployV3.sh --chain sepolia "${DEPLOYER_FLAGS[@]}" --env .env --sequence "$SEQ/burner_loans_composites.json"
```

After the preview passes, use `--broadcast true --verify true --verifier both` for the live run.
Check both verification results for the adapter and Composites before enabling the route.

Create `BurnerLoansSepoliaBatch_enableComposites.json` with one `enable` entry.
Set `targets` to an array containing the confirmed Composites address and `data` to `["0x"]`.
Use `EnablerBatch`. `PeripheryEnable` sends an encoded empty string, not empty bytes.

Check that the Safe is the owner from the start, with no pending owner. No ownership transfer is
needed. Check constructor bindings. Composites had a 24,569-byte runtime in the rehearsal.
That leaves just seven bytes below EIP-170. Keep the exact deployment compiler profile.

```bash
./shell/safeBatchV2.sh --contract EnablerBatch --function enable --chain sepolia --multisig true "${SAFE_OWNER_FLAGS[@]}" --env .env --args "$ARGS/BurnerLoansSepoliaBatch_enableComposites.json"
forge script src/scripts/ops/BurnerLoansVerify.s.sol:BurnerLoansVerify --sig 'run(bool,string)' true "$ARGS/BurnerLoansSepoliaBatch_initial.json" --rpc-url sepolia
```

### 7. Verify the launch

Confirm the graph, prices, custody, market, caps, active treasury-only routes, all seven queue
bindings and Core's Config binding. Check all nine tasks and enabled Composites. Run three full
Heart beats on a fresh fork through the standard batch simulator.

After Composites is enabled, simulate one `executeWithGrant` call from the funded test borrower at
the current Sepolia head. Deposit 100 test USDe and then borrow 1 OHM to the same wallet in that
transaction. Set the OHM output minimum to 1 OHM. Use a short-lived, single-transaction signed
grant for these two operations and an exact USDe approval for the deposit plus the simulated fee
cap. Set the flash amount to zero. Confirm the preview uses the current fee, vault rate and prices.

Get approval for the live call. Check the receipt for the deposit followed by the borrow. Read
`BurnerLoansLens.getPosition` before and after the call. Confirm the debt rose by 1 OHM and the
wallet got 1 OHM. Match the collateral credit to the receipt and account for vault rounding.
Check that Composites retained no funds, spent the exact allowance and has no active grant.
Keep the OHM to repay the loan in a later block. Then withdraw the credited collateral and check
that the position is closed.

Include the approved extend, swap and flash checks. Record receipts, addresses, user positions,
risk and cache state, queue state and task outcomes.

The fork tests do not yet cover these cases:

- Liquidation and maturity.
- Full composite close.
- The queue lifecycle.

## Verification record

### Current rehearsal

On 11 December 2026, the Stage 2 branch merged the Burner Loans and Stage 1 branches.
The Stage 1 registry matched block 12313223. The focused Solc builds and 14 role and ownership
tests passed. The baseline Heart completed three unmocked beats with a $30 OHM target.

The twenty Safe-first tests passed at block 12313543 with Solc 0.8.36 and optimizer 400. Each test
starts by transferring control to the real Sepolia Safe. It runs three unmocked beats with six
tasks before deploying the lending graph. The Safe executes the actual MultiSend payloads.

The tests cover these cases:

- Safe handoff, role grants and revocations, then the four lending setup batches.
- Deposit, borrow, extend, later-block repay and withdraw with the deployed collateral.
- Test USDe mint by the Safe, with the vault rate unchanged. OHM and DAI transfers from the old deployer.
- Both fresh pools, LP NFTs on the Safe, cleared approvals and exact-input and exact-output swaps.
- Safe-owned Composites, a borrow and swap, and a 1 DAI flash conversion and repayment after
  a simulated Safe-funded 100 DAI allocation.
- The Safe's price feed update after launch. The independent verifier and three full Heart beats
  with nine tasks in each of the seven full launch scenarios.
- An alternate launch with $12.50 backing, 80% LTV and a 90,000 OHM asset cap, set only in fork args.
- All three standalone config batches. Their target and calldata match the launch actions.
- A partial launch with the first 36 calls done. It rebuilt only the remaining ten calls.
- A completed launch and matching standalone bindings, custody and market settings. No new calls.
- Rejection of EOA mode, other chains and a missing role.
- Rejection of conflicting bindings, custody or market settings, paused policies, changes to a
  completed launch and repeat Heart insertion.
- The former DeployV3 router step rejected deployment on all six supported production chains.

Each Safe batch increments the nonce once. The fork measured the following gas use. These are
test measurements, not live gas estimates.

| Safe batch | Calls | Gas used in fork |
| --- | ---: | ---: |
| Install and activate | 23 | 3,926,777 |
| Grant launch roles | 11 | 483,685 |
| Configure launch | 46 | 3,144,227 |
| Insert Heart tasks | 3 | 217,636 |
| Mint test USDe | 1 | 101,146 |
| Create and fund pools | 12 | 10,581,559 |

For a 100 USDe
deposit, the vault's pre-deposit preview was `100e18 - 2` raw units. The actual credit was
`100e18 - 1` raw units after vault conversion. Withdraw the actual credit, not the nominal deposit.
The full withdrawal matched its preview.

```bash
SEPOLIA_SWAP_ROUTER_CREATION_CODE="$SWAP_ROUTER_CODE" FOUNDRY_TEST=src/test/proposals/BurnerLoansActivator forge test --profile deploy --contracts src/test/proposals/BurnerLoansActivator --match-path src/test/proposals/BurnerLoansActivator/SepoliaStage2Fork.t.sol --threads 2
```

The test is local and untracked. Use the source-built router from step 4 for its swap fixture.

### Historical checks

The earlier five post-Stage-1 tests passed with the old launch-then-handoff order. Six Safe-first
tests then passed before the typed args and thirteen before the resumable launch. The twenty-test
run replaces those results for the current workflow.

The earlier 18-test rehearsal at block 12301006 is archived. It included seven RolesAdmin tests,
six Ownership tests, two ERC4626 PRICE admission tests and three integrated fork tests. The
unrepaired Heart failed on beat three. The independent Stage 2 checks on `12729f832` also passed
13 role and ownership tests, scoped lint and builds, and pool and lender simulations. Those results
do not establish readiness after Stage 1.

The local ledger (`.context/burner-loans-sepolia-implementation.md`) records the exact commands,
branch heads and earlier results. Use the current rehearsal as the evidence for this plan. No
production protocol contract changed.

### Before live execution

- Refresh chain state and all price feeds. Check wallet access and funding.
- Repeat focused simulations at the current head. Get approval for the settings, funds and live
  transactions. Agree on a feed refresh cadence.
- Check public access to the router's matching source, build files and license before deployment.
- After every receipt, record the block, transaction hash, address or state change, and check
  outcome.
- Keep a record of the old deployer and old PRICE and config addresses. Do not overwrite records
  for other chains.

The live checks in step 7 remain open.
