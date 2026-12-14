<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Batch Scripts

This directory contains batch scripts for the Olympus DAO multisig.

## Fork Testing

To run the scripts on an anvil fork, provide the `--fork` flag to the `safeBatchV2.sh` script. This requires certain environment variables to be set, which are documented in the `batch.sh` file.

For example:

```bash
./shell/safeBatchV2.sh --contract ContractRegistryInstall --function function_name --broadcast true --fork true --env .env.testnet
```

## Signing and proposing Safe batches

Use `--multisig true` and choose one signer: `--ledger` or `--account`.
The script simulates the batch and runs any custom post-batch validation before signing it.
`BatchScriptV2` also validates the Olympus Heart heartbeat on Ethereum mainnet and Sepolia by
default. It logs an automatic heartbeat skip on all other chains.
Add `--broadcast true` to sign and submit the proposal to the Safe transaction service.
Other Safe owners then approve and execute the transaction in Safe.

With Ledger mnemonic index 5:

```bash
./shell/safeBatchV2.sh --contract CCIPNonEthereumSetupBatch --function setup --chain robinhood --multisig true --ledger 5 --broadcast true
```

With an imported Cast wallet account:

```bash
./shell/safeBatchV2.sh --contract CCIPNonEthereumSetupBatch --function setup --chain robinhood --multisig true --account dao-signer --broadcast true
```

Run these commands only after the setup prerequisites in the CCIP runbook are complete.
Omit `--broadcast true` to simulate without signing or submitting a proposal.
Use `--nonce N` to select a Safe nonce; otherwise the script uses the on-chain Safe nonce.
Pending proposals do not advance the on-chain nonce, so choose an unused nonce when queueing multiple batches.

For Ledger Safe proposals, the wrapper reads the signer address, then starts Forge without its Ledger flags.
The batch signs through the existing `safe-utils` FFI call to `cast wallet sign --ledger --data`.
The signature passes directly to the Safe API call in the same run.
For Cast accounts, Forge unlocks the account and the batch signs through `vm.sign`.

Batch entry points take `(bool useDaoMS, string argsFile, string ledgerDerivationPath)`.
The wrapper supplies these arguments; operators do not need to provide a signature.
The former `--signonly` and `--signature` options have been removed.
Without `--multisig true`, EOA transactions continue to use Forge's selected wallet for signing.

## Shared operations batches

Each `safeBatchV2.sh` invocation calls only the entry point selected by `--contract` and `--function`.
Pass `--args path/to/args.json` with a `functions` array. Each entry point reads the `args` object
whose `name` matches `--function`. A file can hold entries for separate runs. Keep one entry per
function name. The scripts simulate the target calls in order before any submission.

### Ordered action batches

Scripts inheriting `MultipleActionBatchScript` share the `sendActions` entry point and read an
ordered `actions` array from its `args` object. Each action has a string `action` and fields
defined by the concrete script; the complete batch is encoded and simulated before submission.
Address fields in actions accept either a nonzero `0x`-prefixed address or an environment key
relative to the selected chain. The fixed Kernel and TreasuryCustodian destinations are still
resolved from `env.json`.

### Kernel membership

Run `KernelBatch` with `--function sendActions`. Each action has a `target` address or key
relative to the selected chain in `src/scripts/env.json` and an action name: `installModule`, `upgradeModule`,
`activatePolicy`, or `deactivatePolicy` (on-chain enum values 0 through 3). The selected Safe
or EOA must be the Kernel executor.

Post-batch validation checks the final installed module for each affected keycode and the final
Kernel membership of each affected policy. If multiple actions affect the same keycode or policy,
the last action determines the expected state.

Update older KernelBatch args using numeric action values to the named action values below.

```json
{
    "functions": [
        {
            "name": "sendActions",
            "args": {
                "actions": [
                    {"action": "upgradeModule", "target": "olympus.modules.ExampleModule"},
                    {"action": "activatePolicy", "target": "olympus.policies.ExamplePolicyA"},
                    {"action": "deactivatePolicy", "target": "olympus.policies.ExamplePolicyB"}
                ]
            }
        }
    ]
}
```

### PRICE submodule installation

Use `installSubmodule` in `PriceConfigV2Batch.sendActions` to install a new submodule.
Set `submodule` to an address or a registry key. Place the install action before `addAsset`
in the same batch if the asset needs it.

Use `queueUpgradeSubmodule` with the same field to replace an existing submodule by keycode.
The script tests the upgrade after the delay and checks the heartbeats. PriceConfigv2 cannot
remove a submodule. Chainlink fields `feed`, `firstFeed` and `secondFeed` also accept an address
or a registry key.

### Replace a Heart task

Use `HeartPeriodicTasksConfig.replacePeriodicTask` with `oldTask` and `newTask` (literal
addresses), `index` (zero-based) and `selector` (four bytes). Use `0x00000000` for the task's
standard selector. The script checks the old task at that index and replaces it. It then checks
the full list of tasks and selectors in order.

Use `HeartPeriodicTasksConfig.insertPeriodicTasks` to add tasks to an enabled Heart.
Supply `expectedTasks` (the complete current list of `target` environment keys and four-byte
`selector` values) and ordered `insertions` (the same fields plus a zero-based `index`). The
script rejects a different baseline or duplicate target and verifies the exact resulting list.
Configure and enable new tasks before running this batch.

### Testnet maintenance

During testnet maintenance, set `skipHeartbeatValidation: true` next to the function's
`name` and `args` to skip its heartbeat check. Only supported testnets allow this flag.
The script still runs the calls and checks their results. By default it checks all three beats.
Keep the heartbeat check on for the final batch before ending maintenance.

Run `HeartPeriodicTasksConfig.verifyHeartbeats(address)` on a fork with `forge script`.
Do not use the broadcast flag. This runs three Heart beats without mocking oracle quotes.

### Test tokens and vaults

In a `DeployV3` sequence, set `type` to `MockToken` or `MockERC4626`. The sequence entry's
`name` is the registry key under `external.tokens`. Both types take `name` and `symbol` in
`args`. The vault also takes `asset`, the underlying token's registry key.

Use `MockTokenBatch.sendActions` on testnets to fund test tokens and vaults:

- `mint`: set `token`, `recipient` and `amount` in token base units.
- `deposit`: set `vault`, `recipient` and `amount` in underlying base units. The script reads
  the vault's underlying token, approves the amount and deposits it.

Minting directly into a vault raises assets per share without minting more shares.

### Roles and ownership

Use these actions with `RolesAdminBatch.sendActions`:

- `grantRole` or `revokeRole`: set `role` and `holder`.
- `pushNewAdmin`: set `newAdmin`.
- `pullNewAdmin`: run a separate batch from the pending admin. No extra fields are needed.

The script skips roles already in the desired state. It rejects duplicate role/holder pairs,
self-handoffs and conflicting pending admins. It checks the roles and admin after the batch.

Use `OwnershipBatch.sendActions` with contracts that expose `owner()` and the right ownership
methods. Choose the action to match the contract:

- `transferOwnershipSingleStep`: set `target` and `newOwner` for a single-step transfer.
- `transferOwnershipTwoStep`: set `target` and `newOwner` for a two-step transfer.
- `acceptOwnership`: set `target` and `previousOwner`. Run from the pending owner.

Each target may appear only once in a batch. The script checks the owner and, for two-step
transfers, the pending owner.

Use `ChangeKernelExecutor.s.sol` separately to change the Kernel executor. Confirm the new
executor and admin can act before revoking the old roles. These operations do not move funds.

### Treasury approval targets

Run `TreasuryCustodianBatch` with `--function sendActions` and an ordered `actions` array inside
the usual `functions`/`args` wrapper. The caller must hold the `custodian` role. Each action uses
`action` `setWithdrawerApproval` or `setDebtorApproval`, specifies the approved `account` and
`token` as addresses or keys in the selected chain's environment, and gives the desired final `amount` in
base units as a decimal string. Use `"0"` to revoke an approval. The script reads the current
approval and encodes the appropriate increase or decrease; a zero withdrawal target uses a
saturating reduction. An approval may appear only once per batch. Other updates are snapshot-based
deltas, so re-preview if approvals change before execution. The script does not transfer assets
or change Kernel membership.

Post-batch validation reads the treasury and checks that every requested approval equals its
desired amount after simulation, including unchanged approvals in a mixed batch.

```json
{
    "functions": [
        {
            "name": "sendActions",
            "args": {
                "actions": [
                    {
                        "action": "setWithdrawerApproval",
                        "account": "olympus.policies.Operator",
                        "token": "external.tokens.sUSDS",
                        "amount": "0"
                    }
                ]
            }
        }
    ]
}
```

### Queue one timelock operation

A timelock can expose a typed entry point for one operation. For example,
`CCIPTokenPoolConfigTimelock.queueAddRemotePool(uint64,bytes)` takes the chain selector and remote
pool, then queues a call to the bound config policy's `addRemotePool(uint64,bytes)`.

### Queue a batch of timelock operations

Scripts that inherit `TimelockBatchScript` select their queue through a chain environment key.
Scripts for queues that expose `queueBatch(BatchAction[])`, such as the CCIP token pool config
timelock, can inherit `TimelockBatchQueueScript` to add `--function queueBatch`. Supply an ordered
`actions` array. Each action has a `target` address, a function `signature`, and an `args` array
containing one string per parameter, in order. Use Cast value syntax for tuples and arrays, such
as `"(true,12,42)"` and `"[1,2]"`. Use `[]` for a function with no parameters. The script derives
the selector and ABI-encodes the arguments locally. The queue assigns one action ID to the batch
and enforces its admission rules. It executes the sub-actions atomically in the supplied order.

For CCIP, `queueBatch` calls `CCIPTokenPoolConfigTimelock` once with the list of sub-actions.
Each `target` must be the `CCIPTokenPoolConfig` policy bound to that timelock. Use the signatures
of the config operations, such as `addRemotePool(uint64,bytes)`.

This example changes the rate limits and adds a remote pool for the same configured route. The
rate-limit tuples are `(isEnabled, capacity, rate)`, with outbound first and inbound second. The
remote pool is an EVM address encoded as `abi.encode(address)`. Replace the example policy
address, chain selector, remote pool, and rate limits with the reviewed values for your route.

```json
{
    "functions": [
        {
            "name": "queueBatch",
            "args": {
                "actions": [
                    {
                        "target": "0x1111111111111111111111111111111111111111",
                        "signature": "setChainRateLimits(uint64,(bool,uint128,uint128),(bool,uint128,uint128))",
                        "args": ["123", "(true,1000000000000,10000000000)", "(true,2000000000000,20000000000)"]
                    },
                    {
                        "target": "0x1111111111111111111111111111111111111111",
                        "signature": "addRemotePool(uint64,bytes)",
                        "args": ["123", "0x0000000000000000000000002222222222222222222222222222222222222222"]
                    }
                ]
            }
        }
    ]
}
```

### Execute or cancel a queued action

`executeQueuedAction`, `cancelQueuedAction` and `cancelQueuedActionEmergency` each take an
`actionId` for a single operation or a batch. Use a decimal string to preserve the full `uint64`
range in JSON tooling. The standard execution and cancellation entry points use the selected DAO
Safe or EOA. `cancelQueuedActionEmergency` selects the Emergency Safe. The queue enforces
authorization and timing for each operation.

The example below provides args for two separate runs. Select `--function executeQueuedAction`
to execute action `1`, or `--function cancelQueuedActionEmergency` to cancel action `2`.

```json
{
    "functions": [
        {"name": "executeQueuedAction", "args": {"actionId": "1"}},
        {"name": "cancelQueuedActionEmergency", "args": {"actionId": "2"}}
    ]
}
```

### Contract lifecycle

`EnablerBatch` supports `enable`, `disableEmergency` and `reEnable`. `targets` is an ordered array
of contract addresses. `enable` and `disableEmergency` require one hex `data` payload per target,
in the same order. Use `"0x"` for an empty payload. `reEnable` only takes `targets`. The script
checks ERC165 support for `IEnabler` or `IReEnabler`, as applicable. Initial enable and re-enable
use the DAO Safe or EOA selected by the wrapper, subject to the target's authorization and
lifecycle rules. `disableEmergency` selects the Emergency Safe.

```json
{
    "functions": [
        {
            "name": "disableEmergency",
            "args": {
                "targets": [
                    "0x1111111111111111111111111111111111111111",
                    "0x2222222222222222222222222222222222222222"
                ],
                "data": ["0x", "0x1234"]
            }
        }
    ]
}
```

## Burner Loans and shared services

Follow the [launch runbook](../../../documentation/burner_loans_launch_runbook.md) for deployment,
setup and OCG ordering. Populate the reviewed deployment addresses in `src/scripts/env.json`.
Every batch uses the latest Safe wrapper ABI `(bool,string,string)`, accepts a supplied args file
where needed, simulates real target calls and retains standard heartbeat validation.
Authorization, lifecycle, queue admission and execution checks are enforced by the target contracts.

For Sepolia, follow the [Safe-first launch runbook](../../../documentation/runbooks/burner_loans_sepolia.md).
Transfer DAO authority before deploying the lending graph. `BurnerLoansSepoliaBatch`
runs only on Sepolia, requires the DAO Safe and batches the bindings, configuration and enablement
together. Supply the typed `BurnerLoansSepoliaBatch_initial.json` settings and referenced
role-grant args. The existing timelock batches apply to an already bound, enabled graph and
configured market; use them for later changes, not initial asset admission.

The launch composes the same typed action builders used by `ConfigOperatorBatch`,
`DepositManagerConfigBatch` and `BurnerLoansConfigBatch`. They are also usable through
`sendActions` with their respective `.example.json` args as a starting point. Do not run the
standalone examples in addition to the launch batch. Respect each target's enabled-state and role
requirements: for example, DepositManager and BurnerLoansConfig must be enabled before binding
their operators.

Launch previews omit already-matching state and fail on conflicting bindings, assets or settings.
The launch does not re-enable a previously disabled policy or repair a completed/in-use market.
Standalone custody and market setup likewise skip matching registrations and reject mismatches.

| Script | Named actions | Authority |
| --- | --- | --- |
| `ConfigOperatorBatch` | `setConfigOperator` (nonzero operator) | Target's admin authority |
| `DepositManagerConfigBatch` | `setOperatorName`, `addAsset`, `addAssetPeriod` | ADMIN (period also accepts config operator) |
| `BurnerLoansConfigBatch` | `addAsset`, `setGlobalDebtCap` | ADMIN |
| `PriceConfigV2Batch` | `addAsset`, `assertUniswapV3Twap`, `queueUpdateAsset`, `queueRemoveAsset` | `price_admin` or ADMIN; anyone/Emergency for execute/cancel |
| `BurnerLoansInventoryBatch` | `supply`, `withdraw`; `syncMintApproval` | `burner_loans_inventory_provider`; `burner_loans_admin` |
| Four `BurnerLoans*TimelockBatch` scripts | Typed `queue*`, admitted `queueBatch` where supported | ADMIN/`burner_loans_admin`; execute by anyone; cancel by recorded proposer or Emergency |
| `BurnerLoansLiquidatorTaskBatch` | `setScanLimits`, `setExecutionGasLimit`, `setNextAssetIndex`, `setExpiredAssetCursor`, `setUnhealthyAssetCursor` | ADMIN/`burner_loans_admin` |
| `BurnerLoansYieldClaimerTaskBatch` | `setExecutionGasLimit`, `setMinimumGasToAttempt`, `setGasReserve`, `setNextAssetIndex` | ADMIN/`burner_loans_admin` |
| `RevenueDistributorBatch` | `distribute`, `transferPendingPayout` | Anyone |
| `RevenueDistributorConfigTimelockBatch` | Asset routes, rescue, pending rescue, admitted `queueBatch` | ADMIN/`revenue_distributor_admin`; execute by anyone; cancel by recorded proposer or Emergency |
| `DepositManagerConfigTimelockBatch` | `queueSetAssetDepositCap`, admitted `queueBatch` | ADMIN/`deposit_manager_admin`; execute by anyone; cancel by recorded proposer or Emergency |
| `BackingOracleConfigTimelockBatch` | `queueSetBacking` | ADMIN/`backing_admin`; execute by anyone; cancel by recorded proposer or Emergency |

Use `setExpiredAssetCursor` or `setUnhealthyAssetCursor` with `asset` and `index` to recover one
discovery lane. The other lane is unchanged; nonzero bounds validation does not read prices.

Use the [shared Kernel and lifecycle batches](#shared-operations-batches) for membership and
enablement. During BackingOracle grace-period recovery, use `EnablerBatch.reEnable` with the
BackingOracle target.

### Args files and delayed operations

Use `--function sendActions` for the named operations in the table. Each args file has a single
`sendActions` entry, with an ordered `args.actions` array. Put the previous function name in
each action's `action` field and keep its named argument fields alongside it. Repeated action names
can use different arguments, subject to the target's validation and timelock conflict keys. For
example, two `queueSetAssetDebtCap` calls for the same asset conflict even if their amounts differ.
Execute or cancel the pending action before queueing another change to the same key; independent
assets or setters can be queued together. The examples in `batches/args` show the fields for each script;
copy the relevant example, remove unneeded actions, and replace all placeholders with reviewed values.
Examples are not executable governance plans.

The seven configuration-timelock scripts and `PriceConfigV2Batch` also inherit terminal operations
from `TimelockBatchScript`. A `sendActions` entry containing `queue*` actions only queues the
requested changes; `executeQueuedAction` applies an existing action by its actual `actionId` after
the notice period. Multiple independent queue calls create separate action IDs. For one atomic
timelock action ID, use the named `queueBatch` action with ABI-encoded `(address,bytes4,bytes)[]`
in `encodedActions`, where supported. Distributor routes use ABI-encoded `(address,uint16)[]` in
`encodedRoutes`. Supply reads `amount` in OHM base units; withdrawal also reads `recipient`. The
provider Safe supplies and withdraws its own OHM claim.

Queueing, execution and cancellation are separate runs. Burner Loans and distributor queues have
one-day notice and a three-day execution window. The backing queue has one-day notice and a
seven-day window. Read IDs and timestamps from queue events or `getQueuedAction`.

For the seven configuration-timelock scripts, `cancelQueuedAction` uses the same setup as queueing.
Pass `--multisig true` to use the DAO Safe as the recorded proposer. To cancel from Emergency,
use `cancelQueuedActionEmergency` with `--multisig true`. Both Safe paths support a named signer
account or Ledger. Use the matching args entry and replace `1` with the recorded ID.
`PriceConfigV2Batch.cancelQueuedAction` keeps its existing Emergency Safe behavior and args key.

```json
{
    "functions": [
        {"name": "executeQueuedAction", "args": {"actionId": 1}},
        {"name": "cancelQueuedAction", "args": {"actionId": 1}},
        {"name": "cancelQueuedActionEmergency", "args": {"actionId": 1}}
    ]
}
```

```bash
./shell/safeBatchV2.sh --contract BurnerLoansConfigTimelockBatch --function sendActions --chain mainnet --multisig true --ledger 5 --args path/to/reviewed-queue.json
./shell/safeBatchV2.sh --contract BurnerLoansConfigTimelockBatch --function executeQueuedAction --chain mainnet --multisig true --ledger 5 --args path/to/reviewed-actions.json
./shell/safeBatchV2.sh --contract BurnerLoansConfigTimelockBatch --function cancelQueuedAction --chain mainnet --multisig true --account dao-signer --broadcast false --args path/to/cancel.json
./shell/safeBatchV2.sh --contract BurnerLoansConfigTimelockBatch --function cancelQueuedActionEmergency --chain mainnet --multisig true --account emergency-signer --broadcast false --args path/to/cancel.json
```

The proposal grants DAO `backing_admin`. Provider whitelist changes still use the governance
RolesAdmin; holding an operational role does not permit granting it to others.

### PRICE configuration

USDe and sUSDe pricing, including the OHM/sUSDe pool feed for OHM, is already configured on
mainnet. The Burner Loans OCG activator requires existing PRICE approvals and makes no PRICE
configuration changes. `PriceConfigV2Batch` remains a generic PRICE configuration script for
future operations; each `addAsset` action admits a single asset.

`PriceConfigV2Batch.sendActions` accepts typed feed, strategy and expectation fields. The
`queueUpdateAsset` action takes `asset`, `params` and `expectations`; `queueRemoveAsset` takes
`asset`. Use `assertUniswapV3Twap` to check pool readiness before queueing a feed change.
See the [PRICE configuration arguments reference](../../../documentation/ohm-susde-pool-migration.md#priceconfig-arguments-reference).
Updates and removals use the PriceConfigv2 queue; execute by `actionId` after its notice period,
or cancel through the Emergency Safe.
