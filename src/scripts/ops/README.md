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

## YieldRepurchaseFacilityV2 and BackingOracle

These batches prepare the launch of the YieldRepurchaseFacilityV2 stack (the facility, its configuration policy and its config timelock, and the BackingOracle with its config timelock) and operate it afterwards. The launch itself is OCG proposal 20, `YieldRepurchaseFacilityV2Proposal`, which calls the one-use `YieldRepurchaseFacilityV2Activator`; `documentation/yield-repurchase-facility/launch-runbook.md` describes the whole rollout.

Every entry point reads the live state and adds only the calls that are missing, so a second run on a converged state ends with `No batch targets to execute`. Preconditions are checked while the batch is built; a failed one stops the run with a message that names the way out. Every non-empty batch is simulated and validated before it is proposed.

### Desired state

The batches read the desired state from `src/scripts/env.json`, through `YieldRepurchaseFacilityV2ConfigLib` and `BackingOracleConfigLib`, which stop a run on a missing key or a value the contracts would reject:

- `olympus.config.BackingOracle.backing`: the backing (USD per OHM, 18 decimals).
- `olympus.config.YieldRepurchaseFacilityV2`:
    - `gracePeriod`, `stepGasLimit`, `timelockDelay`: the deployment parameters;
    - `initialDiscount`, `maxPricePremium` (`1e18` = 100%);
    - `assets.<name>.{enabled, sellShares, yieldBuybackShare}`, with the vault address under `external.tokens.<name>`;
    - `backingVault`: the name of the asset that is the backing vault;
    - `clearinghouses[]`: one `{address, included, offset}` entry per Clearinghouse of the CHREG registry.
- `external.chainlink.usdeUsdPriceFeed`: the feed the launch registers USDe with in the PRICE module.

### Batches and entry points

| Batch | Entry point | Batch owner | Authority | Args file |
|---|---|---|---|---|
| `YieldRepurchaseFacilityV2SetupBatch` | `setupKernel` | DAO MS | Kernel executor | none |
| | `setCallbackAuthStatus` | the Safe that owns the bond auctioneer | owner of the auctioneer | none |
| | `checkReadiness` | any sender, read-only | none | none |
| | `deactivateV1` | DAO MS | Kernel executor | none |
| `YieldRepurchaseFacilityV2ConfigTimelockBatch` | `reconcile` | DAO MS | `yrf_admin` | none |
| | `queueDecreaseNextYield` | DAO MS | `yrf_admin` | `asset`, `expectedNextYield`, `newNextYield` |
| | `executeReadyActions` | any owner | none | optional `actionIds` |
| | `cancelQueuedAction` | DAO MS | proposer of the action, or any owner once it has expired | `actionId` |
| | `cancelQueuedActionEmergency` | Emergency MS | `emergency` | `actionId` |
| `YieldRepurchaseFacilityV2Batch` | `reEnable` | DAO MS | `yrf_admin` | none |
| | `reconcileStepGasLimit` | DAO MS | `yrf_admin` | none |
| | `rescue` | DAO MS | `yrf_admin` | `token` |
| | `stopPurchasesEmergencyMS` | Emergency MS | `emergency` | none |
| | `freezeConfigEmergencyMS` | Emergency MS | `emergency` | none |
| | `haltAllEmergencyMS` | Emergency MS | `emergency` | none |
| | `returnFundsToTreasuryEmergencyMS` | Emergency MS | `emergency` | none |
| `BackingOracleSetupBatch` | `setupKernel` | DAO MS | Kernel executor | none |
| `BackingOracleConfigTimelockBatch` | `reconcileBacking` | DAO MS | `backing_admin` | none |
| | `executeReadyActions` | any owner | none | optional `actionIds` |
| | `cancelQueuedAction` | DAO MS | proposer of the action, or any owner once it has expired | `actionId` |
| | `cancelQueuedActionEmergency` | Emergency MS | `emergency` | `actionId` |
| `BackingOracleBatch` | `reEnable` | DAO MS | `backing_admin` | none |
| | `freezeUpdatesEmergencyMS` | Emergency MS | `emergency` | none |
| | `haltAllEmergencyMS` | Emergency MS | `emergency` | none |

An entry point without an args file rejects one. Example args files are in `src/scripts/ops/batches/args/`, named `<Contract>_<function>.json`; the file of `cancelQueuedAction` also carries the entry of `cancelQueuedActionEmergency`.

The heart beat is simulated after every batch that changes what a beat reads. It is skipped for the batches that only queue or cancel, for the activations and the callback authorization before the launch, and for the levers that touch only a config timelock or the configuration policy. An emergency lever that is validated can be built without the simulation by setting `EMERGENCY_SKIP_HEARTBEAT_VALIDATION=true`, for a Heart that fails for a reason the lever does not remove.

### Before the launch proposal

```bash
# DAO MS: activate the five policies in the Kernel
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2SetupBatch --function setupKernel --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true

# A signer of the Safe that owns the Bond Protocol auctioneer: authorize the facility as a market callback
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2SetupBatch --function setCallbackAuthStatus --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true

# Anyone: the readiness report; the proposal is not submitted until the verdict is GREEN
FOUNDRY_PROFILE=deploy forge script src/scripts/ops/batches/YieldRepurchaseFacilityV2SetupBatch.sol:YieldRepurchaseFacilityV2SetupBatch --sig "checkReadiness()" --rpc-url mainnet
```

The report prints `[ OK ]`, `[FAIL]`, `[INFO]` and `[TODO]` lines and ends with `READINESS RESULT mainnet: GREEN` or `RED`. Its Activator section checks the activator recorded under `olympus.proposals.YieldRepurchaseFacilityV2Activator`: it accepts the OCG timelock, is bound to the contracts and tokens of `env.json`, carries the launch values of `env.json`, is not activated, holds neither `admin` nor `loop_daddy`, and its `checkPreconditions()` passes, that is, the launch would execute on the state of the report. The registration parameters of the USDe/USD feed (update threshold, expected price, tolerance) are read from the activator; until the activator is recorded, the PRICE section fails on its absence and prints the price of the feed and the age of its answer as an `[INFO]` line. The last section, the `[TODO]` lines, lists the values of `env.json` to verify again before the proposal contracts are deployed, since a later change means a redeployment:

- `olympus.config.BackingOracle.backing`;
- `olympus.config.YieldRepurchaseFacilityV2.gracePeriod`, `initialDiscount`, `maxPricePremium`, `stepGasLimit` and `timelockDelay`;
- every included Clearinghouse declared with offset 0 while it reports receivables.

### After the launch proposal

```bash
# DAO MS: deactivate YieldRepurchaseFacility v1.2 in the Kernel; build and simulate immediately before signing
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2SetupBatch --function deactivateV1 --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
```

### Configuration (DAO MS)

Change the desired state in `env.json`, then queue the difference, wait for the delay and execute:

```bash
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2ConfigTimelockBatch --function reconcile --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2ConfigTimelockBatch --function executeReadyActions --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
```

`reconcile` queues the initial discount, the max price premium, the yield buyback share and the enabled state of an asset, the exclusion of a Clearinghouse and an increase of its offset. It stops when a field that only the admin role changes differs from `env.json`, and when the chain holds a vault or a registry Clearinghouse that `env.json` does not declare. When a pending action holds a needed key with another value, or has expired, the run holds its cancellations only; run it again once they have landed.

The step gas limit and the backing are reconciled by their own entry points:

```bash
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2Batch --function reconcileStepGasLimit --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
./shell/safeBatchV2.sh --contract BackingOracleConfigTimelockBatch --function reconcileBacking --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
./shell/safeBatchV2.sh --contract BackingOracleConfigTimelockBatch --function executeReadyActions --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
```

One update moves the backing by at most 10% of the live value. A larger difference stops `reconcileBacking` with the accepted interval in the message: declare an intermediate value, queue and execute it, then declare the next one.

A correction of the stored next yield is not derived from `env.json`:

```bash
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2ConfigTimelockBatch --function queueDecreaseNextYield --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true --args src/scripts/ops/batches/args/YieldRepurchaseFacilityV2ConfigTimelockBatch_queueDecreaseNextYield.json
```

### Emergency (Emergency MS) and recovery (DAO MS)

```bash
# Stop the purchases, freeze the configuration, or both
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2Batch --function stopPurchasesEmergencyMS --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2Batch --function freezeConfigEmergencyMS --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2Batch --function haltAllEmergencyMS --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true

# Return the funds of the disabled facility to the treasury
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2Batch --function returnFundsToTreasuryEmergencyMS --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true

# Freeze the backing updates, or halt the oracle
./shell/safeBatchV2.sh --contract BackingOracleBatch --function freezeUpdatesEmergencyMS --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
./shell/safeBatchV2.sh --contract BackingOracleBatch --function haltAllEmergencyMS --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
```

`returnFundsToTreasury` sweeps each vault in an isolated step and requires `stepGasLimit + stepGasLimit / 63 + 15000` gas to be left before every step, whatever the step consumes. The batch prints the gas this takes. A gas limit estimated from the gas the call uses is too low and the transaction reverts with `InsufficientStepGas`, so set the gas limit of the executing Safe transaction explicitly.

A disabled BackingOracle closes the price gate of the facility: its daily cycles open no markets and keep the purchased OHM accumulated, and its `enable` and `reEnable` revert. A market that is already live stays purchasable until it concludes; the hard stop is `stopPurchasesEmergencyMS`.

Inside the grace windows (the `gracePeriod` of `env.json` for the facility stack, 7 days for the oracle pair) the DAO MS restores the policies; afterwards the path is the admin `enable`, an OCG proposal. The oracle comes first, since the `reEnable` of the facility requires it:

```bash
./shell/safeBatchV2.sh --contract BackingOracleBatch --function reEnable --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2Batch --function reEnable --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
```

Queued actions survive a disable and keep their configuration keys. Before a `reEnable`, cancel the ones that must not execute:

```bash
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2ConfigTimelockBatch --function cancelQueuedAction --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true --args src/scripts/ops/batches/args/YieldRepurchaseFacilityV2ConfigTimelockBatch_cancelQueuedAction.json
```

### Rehearsal

`shell/anvil-deployment/yield-repurchase-facility/run.sh` deploys the stack and the activator on an Anvil fork of mainnet, replays the launch proposal from the OCG timelock and runs every entry point above against the fork; see its README.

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
