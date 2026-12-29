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
On any other chain the key set to `true` stops the run with
`BatchScriptV2_HeartbeatValidationSkipRequiresTestnet`; `false` or a missing key keeps the check.

On mainnet the emergency levers of the YieldRepurchaseFacilityV2 and BackingOracle batches and
`EnablerBatch.disableEmergency` skip the check through the environment instead:
`EMERGENCY_SKIP_HEARTBEAT_VALIDATION=true` (see
[YieldRepurchaseFacilityV2 and BackingOracle](#yieldrepurchasefacilityv2-and-backingoracle)).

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

### Config operators

Use `setConfigOperator` actions with `ConfigOperatorBatch.sendActions`. Each action sets
`target` and `configOperator`, as addresses or keys relative to the selected chain. The target
must hold code, the operator must be nonzero and differ from the target, and a target may appear
only once in a batch. The script skips a target whose operator already matches and checks every
binding after the batch. The target enforces its own admin authority.
`ConfigOperatorBatch_sendActions.example.json` shows the fields.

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

`cancelQueuedAction` does not mean the same thing in every script. In
`PriceConfigV2Batch` it selects the Emergency Safe, since `PriceConfigv2` accepts a cancellation
from `emergency` only. In the config timelock batches of YieldRepurchaseFacilityV2 and the
BackingOracle it selects the DAO Safe, which cancels an action it queued as its proposer; their
Emergency path is `cancelQueuedActionEmergency`.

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

### PRICE configuration

USDe and sUSDe pricing, including the OHM/sUSDe pool feed for OHM, is already configured on
mainnet. `PriceConfigV2Batch` is a generic PRICE configuration script for future operations;
each `addAsset` action admits a single asset.

`PriceConfigV2Batch.sendActions` accepts typed feed, strategy and expectation fields. The
`queueUpdateAsset` action takes `asset`, `params` and `expectations`; `queueRemoveAsset` takes
`asset`. Use `assertUniswapV3Twap` to check pool readiness before queueing a feed change.
See the [PRICE configuration arguments reference](../../../documentation/ohm-susde-pool-migration.md#priceconfig-arguments-reference).
Updates and removals use the PriceConfigv2 queue; execute by `actionId` after its notice period,
or cancel through the Emergency Safe.

`UniswapV3PositionBatch.sendActions` manages the liquidity positions of a Uniswap v3 pool; see
[Uniswap v3 batch arguments](../../../documentation/ohm-susde-pool-migration.md#uniswap-v3-batch-arguments).

## YieldRepurchaseFacilityV2 and BackingOracle

These batches prepare the launch of the YieldRepurchaseFacilityV2 stack (the facility, its Heart task, its configuration policy and its config timelock, and the BackingOracle with its config timelock) and operate it afterwards. The launch itself is OCG proposal 20, `YieldRepurchaseFacilityV2Proposal`, which calls the one-use `YieldRepurchaseFacilityV2Activator`; `documentation/yield-repurchase-facility/launch-runbook.md` describes the whole rollout.

Every entry point reads the live state and adds only the calls that are missing, so a second run on a converged state ends with `No batch targets to execute`. Preconditions are checked while the batch is built; a failed one stops the run with a message that names the way out. Every non-empty batch is simulated and validated before it is proposed.

### Desired state

The batches read the desired state from `src/scripts/env.json`, through `YieldRepurchaseFacilityV2ConfigLib` and `BackingOracleConfigLib`, which stop a run on a missing key or a value the contracts would reject:

- `olympus.config.BackingOracle.backing`: the backing (USD per OHM, 18 decimals).
- `olympus.config.YieldRepurchaseFacilityV2`:
    - `gracePeriod`, `stepGasLimit`: deployment parameters (the delay of the config timelock is a constant of the contract, one day);
    - `taskGasReserve` (gas units), `taskSkipDelay` (seconds): the settings of the Heart task, deployment parameters as well. The reserve must not be zero, although the task accepts a zero. A zero delay is a valid value, which skips the facility at once in a beat with a shortage of gas; a missing key stops the run and does not count as zero;
    - `initialDiscount`, `maxPricePremium` (`1e18` = 100%);
    - `assets.<name>.{clearinghouseYieldCap, enabled, sellShares, weeklyYieldCap, yieldBuybackShare}`, with the vault address under `external.tokens.<name>`; `clearinghouseYieldCap` is the largest Clearinghouse interest a weekly reset credits to the vault, and `weeklyYieldCap`, which must not be zero, the largest yield a weekly reset withdraws from the treasury for it, both in reserve units;
    - `backingVault`: the name of the asset that is the backing vault;
    - `clearinghouses[]`: one `{address, offset, status}` entry per Clearinghouse of the CHREG registry (the build of the launch proposal and `reconcile` require the list to name exactly the registry); `status` is `default` (the facility counts the Clearinghouse for the reserve its `reserve()` names), `included` (for the reserve the entry names) or `excluded` (for none). An `included` entry also carries `reserve`, the name of the token under `external.tokens`; an entry of another status carries no `reserve` key.
- `olympus.periphery.YieldRepurchaseFacilityV2ClearinghouseCalculator`: the Clearinghouse interest calculator of the facility, written by the deployment.

### Batches and entry points

| Batch | Entry point | Batch owner | Authority | Args file |
|---|---|---|---|---|
| `KernelBatch` | `sendActions` | DAO MS | Kernel executor | `actions` |
| `EnablerBatch` | `enable` | any owner | the authority of each target | `targets`, `data` |
| | `disableEmergency` | Emergency MS | `emergency` | `targets`, `data` |
| | `reEnable` | any owner | the authority of each target | `targets` |
| `YieldRepurchaseFacilityV2SetupBatch` | `setCallbackAuthStatus` | the Safe that owns the bond auctioneer | owner of the auctioneer | none |
| | `checkReadiness` | any sender, read-only | none | none |
| | `deactivateV1` | DAO MS | Kernel executor | none |
| `YieldRepurchaseFacilityV2ConfigTimelockBatch` | `reconcile` | DAO MS | `yrf_admin` | none |
| | `queueDecreaseNextYield` | DAO MS | `yrf_admin` | `asset`, `expectedNextYield`, `newNextYield` |
| | `queueExcludeClearinghouse` | DAO MS | `yrf_admin` | `clearinghouse` |
| | `executeReadyActions` | any owner | none | optional `actionIds` |
| | `executeQueuedAction` | any owner | none | `actionId` |
| | `cancelQueuedAction` | DAO MS | proposer of the action | `actionId` |
| | `cancelQueuedActionEmergency` | Emergency MS | `emergency` | `actionId` |
| `YieldRepurchaseFacilityV2Batch` | `reEnable` | DAO MS | `yrf_admin` | none |
| | `reconcileStepGasLimit` | DAO MS | `yrf_admin` | none |
| | `reconcileTaskSettings` | DAO MS | `yrf_admin` | none |
| | `rescue` | DAO MS | `yrf_admin` | `token` |
| | `stopPurchasesEmergencyMS` | Emergency MS | `emergency` | none |
| | `freezeConfigEmergencyMS` | Emergency MS | `emergency` | none |
| | `haltAllEmergencyMS` | Emergency MS | `emergency` | none |
| | `returnFundsToTreasuryEmergencyMS` | Emergency MS | `emergency` | none |
| `BackingOracleConfigTimelockBatch` | `reconcileBacking` | DAO MS | `backing_admin` | none |
| | `executeReadyActions` | any owner | none | optional `actionIds` |
| | `executeQueuedAction` | any owner | none | `actionId` |
| | `cancelQueuedAction` | DAO MS | proposer of the action | `actionId` |
| | `cancelQueuedActionEmergency` | Emergency MS | `emergency` | `actionId` |
| `BackingOracleBatch` | `reEnable` | DAO MS | `backing_admin` | none |
| | `freezeUpdatesEmergencyMS` | Emergency MS | `emergency` | none |
| | `haltAllEmergencyMS` | Emergency MS | `emergency` | none |

The DAO MS receives `yrf_admin` and `backing_admin` from the launch proposal. It holds neither `emergency` nor `admin` on mainnet, so the emergency levers have no DAO MS variant. An entry point of the YieldRepurchaseFacilityV2 and BackingOracle batches without an args file rejects one. Example args files are in `src/scripts/ops/batches/args/`, named `<Contract>_<function>.json`, with a suffix for the system where a batch serves several; the file of `cancelQueuedAction` also carries the entry of `cancelQueuedActionEmergency`.

`KernelBatch`, `EnablerBatch` and `TimelockBatchScript` are the shared batches described under [Shared operations batches](#shared-operations-batches). `KernelBatch` does not skip a target that is in the requested state already: a policy that is active already, or not active for a deactivation, is refused by the Kernel in the simulation. After the simulation it checks the final Kernel state of every target (see [Kernel membership](#kernel-membership)). The six policies of the stack, from `KernelBatch_sendActions_yieldRepurchaseFacilityV2.json`:

```json
{
    "functions": [
        {
            "args": {
                "actions": [
                    {"action": "activatePolicy", "target": "olympus.policies.BackingOracle"},
                    {"action": "activatePolicy", "target": "olympus.policies.BackingOracleConfigTimelock"},
                    {"action": "activatePolicy", "target": "olympus.policies.YieldRepurchaseFacilityV2Config"},
                    {"action": "activatePolicy", "target": "olympus.policies.YieldRepurchaseFacilityV2ConfigTimelock"},
                    {"action": "activatePolicy", "target": "olympus.policies.YieldRepurchaseFacilityV2"},
                    {"action": "activatePolicy", "target": "olympus.policies.YieldRepurchaseFacilityV2Task"}
                ]
            },
            "name": "sendActions"
        }
    ]
}
```

`EnablerBatch` checks that each target advertises `IEnabler`, or `IReEnabler` for `reEnable`, and nothing else: it reads no state, does not skip a target that is already in the requested state, and has no post-batch validation of its own. The policies of this stack accept only an empty `disable` payload (`"0x"`). The batches of the stack (`YieldRepurchaseFacilityV2Batch`, `BackingOracleBatch`) carry those checks and are the first choice for its policies. The two `EnablerBatch` examples in the args directory hold the zero address as a placeholder for the target.

`executeQueuedAction` of the config timelock batches comes from the shared `TimelockBatchScript`; the two cancellations replace its entry points with versions that check the action and validate the batch. `executeQueuedAction` executes the one action the args file names, without the dry run and the report of `executeReadyActions`: an action the timelock rejects fails the run.

The heart beat is simulated after every batch that changes what a beat reads, the batches of `KernelBatch` and `EnablerBatch` included. It is skipped for the batches that only queue or cancel, for the callback authorization before the launch, and for the levers that touch only a config timelock or the configuration policy. An emergency lever that is validated, `EnablerBatch.disableEmergency` included, can be built without the simulation by setting `EMERGENCY_SKIP_HEARTBEAT_VALIDATION=true`, for a Heart that fails for a reason the lever does not remove. This environment variable works on mainnet. The `skipHeartbeatValidation` key of an args file (see [Testnet maintenance](#testnet-maintenance)) is accepted on testnets only, and the args files of these batches do not carry it.

A beat can succeed without the facility: the Heart task absorbs its failure and emits `ExecutionSkipped`. The heart beat validation of the `YieldRepurchaseFacilityV2*` batches reads this event. It stops the batch when a validated beat skips a facility that the batch leaves enabled and active in the Kernel, with the reason in the message, and logs the skips of a disabled or a deactivated facility as expected. When no beat runs an enabled and active facility and no event says so, for example while the task is not active in the Kernel, the run prints a `WARNING` with the cause. The shared batches (`KernelBatch`, `EnablerBatch`) and the `BackingOracle` batches do not read the event: after one of them, check `epoch()` of the facility and the events of the task in the next beat.

### Before the launch proposal

```bash
# Anyone: the readiness report; the activation is not signed until the Deployment section is green
FOUNDRY_PROFILE=multisig forge script src/scripts/ops/batches/YieldRepurchaseFacilityV2SetupBatch.sol:YieldRepurchaseFacilityV2SetupBatch --sig "checkReadiness()" --rpc-url mainnet

# DAO MS: activate the six policies in the Kernel
./shell/safeBatchV2.sh --contract KernelBatch --function sendActions --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true --args src/scripts/ops/batches/args/KernelBatch_sendActions_yieldRepurchaseFacilityV2.json

# A signer of the Safe that owns the Bond Protocol auctioneer: authorize the facility as a market callback
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2SetupBatch --function setCallbackAuthStatus --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true

# Anyone: the readiness report again; the proposal is not submitted until the verdict is GREEN
FOUNDRY_PROFILE=multisig forge script src/scripts/ops/batches/YieldRepurchaseFacilityV2SetupBatch.sol:YieldRepurchaseFacilityV2SetupBatch --sig "checkReadiness()" --rpc-url mainnet
```

`KernelBatch` activates whatever the args file lists: it does not compare the deployment with `env.json` and does not read whether a policy is enabled. The Deployment section of the readiness report is that comparison (the bindings of the stack, the grace periods, the step gas limit, the gas reserve and the skip delay of the task, the auctioneer, the teller, the Clearinghouse interest calculator, OHM and the lens against `env.json`), so it has to be green before the activation is signed. Before the activation the report as a whole is RED: the Kernel and roles section lists the six policies as not active, the Bond Protocol section the missing callback authorization, and the Activator section the first unmet precondition of the activator.

The report prints `[ OK ]`, `[FAIL]`, `[INFO]`, `[WARN]` and `[TODO]` lines and ends with `READINESS RESULT mainnet: GREEN` or `RED`, which counts the `[FAIL]` lines alone. Its Activator section checks the activator recorded under `olympus.proposals.YieldRepurchaseFacilityV2Activator`: it accepts the OCG timelock, is bound to the contracts and tokens of `env.json`, carries the launch values of `env.json`, is not activated, holds neither `admin` nor `loop_daddy`, and its `checkPreconditions()` passes, that is, the launch would execute on the state of the report. The PRICE section checks that USDe and sUSDe are approved in the PRICE module, which the launch requires and does not change, and the Assets section that the module prices OHM in the reserve of each declared asset and that the stored next yield of v1.2 does not exceed the `weeklyYieldCap` of sUSDS. The next yield of sUSDe is a constant of the proposal, whose build compares it with the `weeklyYieldCap` of sUSDe. The last section, the `[TODO]` lines, lists the values of `env.json` to verify again before the proposal contracts are deployed, since a later change means a redeployment:

- `olympus.config.BackingOracle.backing`;
- `olympus.config.YieldRepurchaseFacilityV2.gracePeriod`, `initialDiscount`, `maxPricePremium`, `stepGasLimit`, `taskGasReserve` and `taskSkipDelay`;
- `olympus.config.YieldRepurchaseFacilityV2.assets.<name>.clearinghouseYieldCap` and `weeklyYieldCap` of every asset;
- every Clearinghouse that the facility will count (declared as `included`, or as `default` while it names the reserve of a declared asset) with offset 0 while it reports receivables.

The Clearinghouses section compares the declared Clearinghouses with the CHREG registry. The build of the proposal requires the list of the activator to name exactly the registry, and `activate` does not: it sets the statuses of its list, and every other registry entry keeps the default status, with which the facility counts it for the reserve its `reserve()` names.

- Until an activator is recorded, the section compares `env.json`, which the activator will be deployed with, with the registry in both directions (every registry entry is declared, and the counts are equal): a difference is a `[FAIL]` line.
- Once an activator is recorded, the section compares its list with the registry. A registry entry outside the list is a `[WARN]` line with its outcome: its status on the facility, the reserve its `reserve()` names, and the declared asset that is credited its interest with its cap, or why none is. So is an address the activator lists as excluded that the registry does not hold. A proposal that is not submitted yet does not build on such a state and needs a new activator; a submitted one executes. A difference between the list and `env.json` is a `[FAIL]` line of the Activator section.

For each declared Clearinghouse the section prints its status, the reserve its `reserve()` names, the reserve the facility counts it for, and its `principalReceivables` or that they cannot be read. Its checks follow the order in which the activator and the facility reject it: for an `included` or a `default` entry the registry, then for an `included` one the named reserve and the receivables, then the offset.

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

`reconcile` queues the initial discount, the max price premium, the enabled state, the sell-shares mode (`sellShares`) and the yield buyback share of an asset, the exclusion of a Clearinghouse and an increase of its offset. It stops when a field that only the admin role changes differs from `env.json` (the inclusion of a Clearinghouse to a reserve, its return to the default status, the Clearinghouse yield cap and the weekly yield cap of a vault, and the calculator among them), when the chain holds a vault or a registry Clearinghouse that `env.json` does not declare, and when `env.json` declares a Clearinghouse that the registry does not hold. Its listing of the live state prints, for each registry Clearinghouse, the status, the reserve its `reserve()` names, the reserve it is counted for, its `principalReceivables` or that they cannot be read, the vault its interest goes to with the Clearinghouse yield cap of that vault, and the offset.

`env.json` decides, whoever set the live value: `reconcile` queues a return of each field above to its declared value, `sellShares` included, and stops on an offset above the declared one, which only the admin role lowers. When governance (an OCG proposal) changed such a field on purpose, update `env.json` before the next run. While a proposal that changes such a field is pending, neither declare its value nor leave an action queued on the field: see "One change, one path" in `documentation/yield-repurchase-facility/launch-runbook.md`.

An executed change of `sellShares` closes the live market of the vault, and the next daily cycle opens one that pays out in the new mode. `sellShares: false` requires a working `redeem` of the vault: while it reverts, the markets of the vault sell only the reserve the facility holds. The facility rejects `sellShares: false` for a vault with the `asyncRedeem` flag, so `reconcile` stops on a vault that has the flag and is declared with `false`: declare `true`. The reserve mode can be restored only for a vault that redeems synchronously again, after the admin role has lowered the flag with `refreshAsyncRedeem`.

A pending action that holds a key of a planned change is a holder of that key. `reconcile` treats it as follows, and `reconcileBacking` treats the holder of the one key of the oracle timelock in the same way:

- A holder that carries exactly the planned change stays, and the change is not queued again, unless the holder has expired or is stale.
- A holder with another value, an expired one, and a stale one, which the timelock rejects with `ConfigStateChanged` since the configuration it was queued against has changed, are cancelled when the batch owner queued them. The run then holds its cancellations only: run it again once they have landed, to queue the changes.
- A holder to cancel that another account queued (another holder of `yrf_admin`, or of `backing_admin` or `admin` on the oracle timelock) stops the whole run with the address of its proposer. Nothing else of the plan is queued then, an urgent exclusion of a Clearinghouse included. That account cancels it with `cancelQueuedAction`, or the Emergency MS with `cancelQueuedActionEmergency`. The Emergency MS can do so at any time; the timelock only has to be active in the Kernel.
- On the timelock of the facility, an unexpired `decreaseNextYield`, which holds a key that `enableAsset` of the same vault needs, stops the run as well, since its values come from an args file and not from `env.json`: execute it, or cancel it by id.

The run ends with the list of the unresolved actions. It executes each unexpired action that it leaves in place in a dry run, at the time the delay of the action elapses or, when it has elapsed, at the current time, and marks the ones that fail:

- `STALE`: the configuration the action was queued against has changed. The action does not execute while the configuration differs, and any address can execute it in its window if that configuration returns. The run cancels a stale action only when it holds a key of a planned change; cancel any other one by id.
- `Cannot be executed:`, with the error: something else blocks the action, for instance its vault was replaced. Any address can execute it in its window once the cause is gone. Cancel it if it must not execute. A cancellation of an action that carries a planned change does not remove the cause, and the delay of the change starts anew.

The queue and the execution of an offset increase read `principalReceivables()` of the Clearinghouse and require 25,317 gas to be left before the read, so that the gas of the transaction does not decide the answer. A transaction whose gas limit leaves less reverts with `InsufficientClearinghouseReadGas` and changes nothing: send it again with a higher limit.

The step gas limit, the settings of the Heart task and the backing are reconciled by their own entry points, which `reconcile` names when one of them differs:

```bash
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2Batch --function reconcileStepGasLimit --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2Batch --function reconcileTaskSettings --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
./shell/safeBatchV2.sh --contract BackingOracleConfigTimelockBatch --function reconcileBacking --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
./shell/safeBatchV2.sh --contract BackingOracleConfigTimelockBatch --function executeReadyActions --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true
```

`reconcileTaskSettings` sets the gas reserve and the skip delay by direct calls on the task, which has to be active in the Kernel; they apply from the next beat on. It prints a `WARNING` while `env.json` declares a zero delay, since the sender of any beat can then leave the facility out, and while the `bondMarketCapacityScalar` of the EmissionManager is not zero, since the reserve has to cover the bond market the EmissionManager opens after the facility. Raise the reserve before that market is enabled: see "The Heart task" in `documentation/yield-repurchase-facility/launch-runbook.md`.

One update moves the backing by at most 10% of the live value. A larger difference stops `reconcileBacking` with the accepted interval in the message: declare an intermediate value, queue and execute it, then declare the next one.

A correction of the stored next yield is not derived from `env.json`:

```bash
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2ConfigTimelockBatch --function queueDecreaseNextYield --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true --args src/scripts/ops/batches/args/YieldRepurchaseFacilityV2ConfigTimelockBatch_queueDecreaseNextYield.json
```

Neither is the exclusion of a Clearinghouse that the CHREG registry does not hold yet. `reconcile` works on the registry; `queueExcludeClearinghouse` takes the address from its args file and refuses a registry Clearinghouse. Once the exclusion has executed and the registry holds the Clearinghouse, declare it as `excluded` in `env.json`:

```bash
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2ConfigTimelockBatch --function queueExcludeClearinghouse --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true --args src/scripts/ops/batches/args/YieldRepurchaseFacilityV2ConfigTimelockBatch_queueExcludeClearinghouse.json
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

`returnFundsToTreasury`, `rescue` and `setStepGasLimit` of the facility require it to be active in the Kernel, so the funds are returned before a deactivation: first `stopPurchasesEmergencyMS` and `returnFundsToTreasuryEmergencyMS`, then a `deactivatePolicy` action of `KernelBatch.sendActions`. For a facility that is already deactivated the order is `stopPurchasesEmergencyMS` if it is enabled (`disable` does not require the activity), an `activatePolicy` action, `returnFundsToTreasuryEmergencyMS`, a `deactivatePolicy` action. The disable goes first: the Heart keeps calling the task of the facility, so an enabled facility resumes its beats as soon as it is activated. The three entry points (`returnFundsToTreasuryEmergencyMS`, `rescue`, `reconcileStepGasLimit`) stop on an inactive facility with this order in the message.

`returnFundsToTreasury` sweeps each vault in an isolated step. A sweep that succeeds needs the gas it uses. A sweep that fails is skipped, so that the others go on, only when `stepGasLimit + stepGasLimit / 63 + 15000` gas was left before it; with less the whole transaction reverts with `InsufficientStepGas`. The batch prints the gas this takes. A gas limit estimated from the gas the call uses does not cover a sweep that fails, so set the gas limit of the executing Safe transaction explicitly.

`returnFundsToTreasury` moves OHM and the share token and the reserve of the registered vaults only. The shares of a vault that `replaceAsset` replaced stay on the facility, unless they are the share token of the vault that took its place. `returnFundsToTreasuryEmergencyMS` prints a `WARNING` about them on every run and neither lists nor moves them. The Emergency MS cannot move them, since `rescue` accepts `yrf_admin` and `admin` only; the DAO MS does, with the share token of the replaced vault in the args file:

```bash
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2Batch --function rescue --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true --args src/scripts/ops/batches/args/YieldRepurchaseFacilityV2Batch_rescue.json
```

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

Both config timelocks accept a cancellation from the proposer of the action, compared by address, and from a holder of `emergency`, before the action is executable, within its execution window and after it expires; the timelock has to be active in the Kernel and may be disabled. `cancelQueuedAction` therefore cancels the actions the DAO MS queued, also after it loses `yrf_admin` or `backing_admin`. The `admin` role alone does not cancel, and expiry does not open cancellation to other accounts: an expired action keeps its keys until one of the two cancels it. An action whose proposer is unavailable, or that another account queued, is cancelled by the Emergency MS:

```bash
./shell/safeBatchV2.sh --contract YieldRepurchaseFacilityV2ConfigTimelockBatch --function cancelQueuedActionEmergency --chain mainnet --multisig true --ledger < mnemonic index > --broadcast true --args src/scripts/ops/batches/args/YieldRepurchaseFacilityV2ConfigTimelockBatch_cancelQueuedAction.json
```

### Rehearsal

`shell/anvil-deployment/yield-repurchase-facility/run.sh` deploys the stack and the activator on an Anvil fork of mainnet, replays the launch proposal from the OCG timelock and runs every entry point above against the fork; see its README.
