<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# YieldRepurchaseFacilityV2 Anvil deployment harness

Deploys the BackingOracle with its config timelock and the YieldRepurchaseFacilityV2 stack with the activator of its launch from scratch on a local Anvil fork of Ethereum mainnet with the real deployment scripts, checks the result, replays the launch proposal, and runs every entry point of the multisig batches of both against the fork. Deployments are signed with Anvil dev account #0; multisig and timelock calls are sent from the real on-chain owners through Anvil account impersonation.

## Requirements

- `anvil`, `forge`, `cast`, `jq`, `git`, `curl`
- `ALCHEMY_API_KEY` in the environment, or in `.env` in the repo root (read only when the environment has none)

## Files

- `run.sh`: the whole rehearsal, the deployment and then the batches.
- `lib/common.sh`: the helpers (fork, values, price feeds, batch runs and their assertions).
- `lib/batches.sh`: the rehearsal of the batches, one function per phase.
- `callback-auth.sh`: the batch of the Safe that owns the Bond Protocol auctioneer.

## What the script touches

The run backs up `src/scripts/env.json` and `src/proposals/addresses.json` and restores them on exit. The deployment scripts write the deployed addresses into `env.json`, the harness copies them into `addresses.json`, and the batch phases rewrite keys of the desired state in `env.json`. The records that the run writes under `deployments/` (the generated args files included) and under `broadcast/` and `cache/` for the deployment script, the launch proposal and the seven batches are removed on exit, the recovery snapshot of forge included: the fork runs under chain id 1, so an unfinished snapshot left by an interrupted run would make a later mainnet broadcast from this checkout refuse to start. With `--keep-fork`, Anvil keeps running and both files stay modified.

## Run

```bash
./shell/anvil-deployment/yield-repurchase-facility/run.sh
```

Deployment:

1. Build under the deploy and multisig profiles, start an Anvil fork of mainnet, fund the deployer, fill the block hash history contract (see "Block hash history") and carry the answers of the price feeds over to mocks (see "Time and price feeds").
2. Deploy `backing_oracle.json` (the `BackingOracle` and its `BackingOracleConfigTimelock`) through `DeployV3`.
3. Deploy `yield_repurchase_facility_v2.json` through `DeployYieldRepurchaseFacilityV2`, the second contract of `DeployV3.s.sol`: the configuration policy, its config timelock, the Clearinghouse interest calculator, the facility, its Heart task, the lens and the activator of the launch, which takes its launch values from `env.json`. Before the script runs, forge deploys the six linked libraries of the facility through the CREATE2 factory `0x4e59b44847b379578588920cA78FbF26c0B4956C`, skipping a library whose address already holds code. The address of a library follows from its creation code, whose metadata hash covers the sources and the compiler settings, the remappings included. Foundry 1.10.0 writes no path of the checkout into that metadata, so a build of the same sources, dependencies and remappings from another directory yields the same library addresses.
4. Check the libraries: the run of step 2 links none and sends no transaction to the CREATE2 factory; the run of step 3 links six of them, each linked address equals its `olympus.libraries.<name>` key in `env.json` and holds code.
5. Check the deployed contracts against `env.json`: the Kernel of every contract, the bindings (oracle of the oracle timelock and of the facility, auctioneer and teller, Clearinghouse interest calculator of the facility, config of the timelock, facility of the lens and of the task), the grace periods, the fixed timelock delays of one day, the step gas limit, the gas reserve and the skip delay of the task, the unbound configurator, facility and oracle config operator, a facility that names no task, the disabled state, and no Kernel activation yet; of the activator, the timelock it accepts, the facility, the task and the calculator it is bound to, its unused state and its code size. The readiness report of step 9 compares every binding and launch value of the activator with `env.json`.
6. Redeploy the activator alone, as after a change of a launch value: `yield_repurchase_facility_v2_activator.json` through `DeployV3`. The run links no library and sends one transaction, the creation of the activator; in `env.json` it changes the key of the activator and no other, `olympus.libraries` included; the checks of step 5 are repeated for the new activator, which the rest of the run uses. The run then prints the contract, the address and the gas used of every deployment transaction of the three runs, the CREATE2 deployments of the libraries included, and checks that the heaviest is below the transaction gas limit of mainnet (2^24). The three runs write their records to the same directory of `broadcast/`, where each overwrites the `deploy-latest.json` of the one before, so the harness copies the record of each run to `logs/deploy-<name>.record` right after it and reads the copies.
7. Copy the nine deployed addresses and the USDe and sUSDe tokens into `addresses.json`.

Batches:

8. Kernel activation (DAO MS). `deactivateV1` and `reconcile` are refused before the launch. `checkReadiness` runs first, as the gate of the activation: its Deployment section is green, and the report is RED on what is still to be done, with six failed lines of the Kernel and roles section (the six policies are not active), one of the Bond Protocol section (the callback authorization) and one of the Activator section, whose `checkPreconditions()` reverts with `PolicyNotActive`. `KernelBatch.sendActions` from an owner that is not the Kernel executor is refused by the Kernel (`Kernel_OnlyExecutor`). It then activates the six policies from the args example of the repository in one batch and, after the simulation, compares the Kernel state with its actions (`Post-batch validation passed`); `KernelBatch` does not skip an active policy, so a second run is refused by the Kernel (`Kernel_PolicyAlreadyActivated`). The six policies end up active, and the five with an enabled state disabled.
9. `checkReadiness` is RED on the missing callback authorization alone: one failed line of the Bond Protocol section, and one of the activator section, whose `checkPreconditions()` reverts with `CallbackNotAuthorized`. The build of the launch proposal fails on the same error. `callback-auth.sh` runs `setCallbackAuthStatus` from the Safe that owns the auctioneer, then again on the converged state. `checkReadiness` is GREEN, with USDe and sUSDe approved in the PRICE module, a price of OHM in the reserve of each vault, the stored next yield of v1.2 within the weekly yield cap of sUSDS, and the list of the activator compared with the CHREG registry in the Clearinghouses section. With the key of the activator removed from `env.json`, the state before the activator is deployed, `checkReadiness` is RED on its absence in the activator section alone, and compares `env.json` with the CHREG registry in the Clearinghouses section; the key is then restored.
10. The launch (see below): the replay of `YieldRepurchaseFacilityV2Proposal`, the checks of the state it leaves (the task of the facility at the index v1.2 held in the Heart, and the facility at none, the calculator of the facility, the Clearinghouse yield cap and the weekly yield cap of each vault, the status of each of the three Clearinghouses as `env.json` declares it, and the answer of the calculator, which counts the three for USDS and none for USDe, among them), and a second build that fails with `AlreadyActivated`. A week of beats of the live Heart follows (see "Beats of the live Heart").
11. `deactivateV1` (DAO MS), then again on the converged state.
12. `YieldRepurchaseFacilityV2ConfigTimelockBatch` (DAO MS as `yrf_admin`): `reconcile` on the converged state, which prints the `asyncRedeem` flag of both vaults; a changed grace period, a changed Clearinghouse yield cap, a changed weekly yield cap, a registry Clearinghouse that `env.json` does not declare and a declared Clearinghouse that the registry does not hold are refused; four changes of `env.json` (the initial discount, a yield buyback share, the exclusion of a Clearinghouse and an increase of an offset) are queued as four actions; a second run proposes nothing, and its listing, which executes every pending action in a dry run at the end of its delay, reports the four as part of the plan and executable by any address; an early `executeReadyActions` proposes nothing; a pending change that `env.json` takes back is reported in the listing as outside the plan, executable and `CONFLICT:`, and is not cancelled; a further change of a pending value yields a run of cancellations and then the replacement; after a warp past the delay, `executeQueuedAction` executes one action by its id and is refused for the same id again, and `executeReadyActions` executes the listed ids and then the rest; `reconcile` proposes nothing, the calculator counts two Clearinghouses for USDS, and `reconcile` is refused once `env.json` declares the excluded Clearinghouse as included or as default again; `queueExcludeClearinghouse` is refused for a registry Clearinghouse, queues the exclusion of an address outside the registry from a generated args file, proposes nothing on a second run, and its action is cancelled.
13. Asset status and the next yield: `disableAsset` through the timelock; `queueDecreaseNextYield` from a generated args file, again on the converged state, and refused with other values; `reconcile` is refused while the correction holds the next yield domain that `enableAsset` needs; `cancelQueuedAction` from an owner that is neither the proposer nor an `emergency` holder (the deployer of the rehearsal; the OCG timelock holds `emergency` as well as `admin`) is refused with the address of the proposer; `cancelQueuedAction` from the DAO MS, refused the second time; `enableAsset` queued, cancelled through `cancelQueuedActionEmergency`, queued again and executed.
14. `YieldRepurchaseFacilityV2Batch`: `reconcileStepGasLimit`, first stopped by its heart beat validation while the facility names another task than the one in the Heart, a state the harness writes into the storage of the facility inside a snapshot of the fork; `reconcileTaskSettings`, which `reconcile` points at: refused while the task is not active in the Kernel, a change of the gas reserve and the skip delay, again on the converged state, a zero skip delay with its warning, kept by a second run, the return to the launch values, a refused zero gas reserve, and the warning while the EmissionManager opens bond markets; `rescue` of WETH sent to the facility, again on the converged state, and refused for a pool token; `returnFundsToTreasuryEmergencyMS` refused on the enabled facility; `stopPurchasesEmergencyMS` built for the Safe of the Emergency MS without `--broadcast` (see "Safe path"), then run; `returnFundsToTreasuryEmergencyMS`, which prints on every run, the one on the empty facility included, the warning that the shares of a replaced vault are not moved; `reEnable`; `freezeConfigEmergencyMS`, a refused `reconcile`, `reEnable`; `haltAllEmergencyMS` with `EMERGENCY_SKIP_HEARTBEAT_VALIDATION=true`, which builds the lever without the heart beat validation, `reEnable`. Every lever and every `reEnable` runs again on the converged state. Then the recovery of a facility deactivated in the Kernel: a change is queued and taken back in `env.json`, so that its action stays in the queue; `KernelBatch.sendActions` deactivates the enabled facility, and a second run is refused by the Kernel (`Kernel_PolicyNotActivated`); `reconcile` proposes nothing and lists the pending action as `Cannot be executed:` with `PolicyNotActive` of the facility; `returnFundsToTreasuryEmergencyMS`, `rescue` and `reconcileStepGasLimit` are refused with the order of the recovery; `stopPurchasesEmergencyMS` disables the inactive facility, `KernelBatch.sendActions` activates it, `returnFundsToTreasuryEmergencyMS` returns its funds and `KernelBatch.sendActions` deactivates it again; the facility is then activated and re-enabled, and the pending action is cancelled. Last, `EnablerBatch.disableEmergency` from the Emergency MS, with `EMERGENCY_SKIP_HEARTBEAT_VALIDATION=true`, disables the facility and the oracle timelock in one batch, `EnablerBatch.reEnable` is refused for a target without `IReEnabler`, and re-enables both from the DAO MS.
15. The oracle: `reconcileBacking` on the converged state; a value beyond the bound of one update is refused with the bound; a value is queued, superseded (a run of cancellations, then the replacement), refused for cancellation from the deployer of the rehearsal, cancelled by id from the DAO MS and from the Emergency MS, queued again and executed after a warp; a second update is queued and, after another warp, executed by its id through `executeQueuedAction`; a third update is queued, and the OCG timelock, which holds `admin`, sets another backing directly: `reconcileBacking` lists the pending action as `STALE:` and proposes nothing while `env.json` declares the live backing, cancels the action once `env.json` declares its value again, and queues the change anew on the next run; that action expires after a warp past its execution window, is listed as expired and is cancelled by its id; `freezeUpdatesEmergencyMS`, a refused `reconcileBacking`, `reEnable`; `haltAllEmergencyMS`; the `reEnable` of the stopped facility is refused while the oracle is down, and passes after the `reEnable` of the oracle.
16. The sell-shares mode of sUSDe, the last change: `env.json` declares `sellShares: false`. `reconcile` is refused for a vault flagged `asyncRedeem`; neither live vault can carry the flag, so the harness writes it into the storage of the facility inside a snapshot of the fork, which it reverts after the run. `reconcile` is built for the Safe of the DAO MS without `--broadcast` (see "Safe path"), then queues `setSellShares` with its three warnings; a second run proposes nothing; after a warp `executeReadyActions` executes it with the heart beat validated, the facility stores the mode, and `reconcile` proposes nothing. The mode is not returned.
17. Print the final state.

Every batch log is asserted: a step that must change state must report `Batch executed successfully on Anvil fork`, a run on a converged state `No batch targets to execute`, and a refused run its message. The batches run with the settings of `shell/safeBatchV2.sh` in fork mode: the `multisig` profile, which compiles with Solar and runs without isolation. The deployment scripts and the replay of the proposal run under the `deploy` profile.

## Safe path

The batches run on the fork through the Anvil branch of `BatchScriptV2`, which sends the calls one by one from the impersonated owner. On mainnet the same entry points take the Safe branch. The harness builds one lever of the Emergency MS (step 14) and one `reconcile` of the DAO MS (step 16) that way, with the command of `shell/safeBatchV2.sh` without `--broadcast`: the batch is simulated and validated, the nonce of the Safe is read, the multisend is encoded and the hash of the Safe transaction is printed, and the run stops at `Not broadcasting, skipping multisig proposal`. No signer is needed, nothing reaches the Safe Transaction Service, and no transaction is sent to the fork. The signature, the proposal and the execution of the multisend by the Safe are not rehearsed.

## Launch

Step 10 runs `src/scripts/proposals/executeOnAnvilFork.sh` with `YieldRepurchaseFacilityV2ProposalScript`. The script builds the proposal against the fork, which runs every gate of the build (the activator against `addresses.json` and `env.json`, the roles, `checkPreconditions()`), runs it through the governor in a snapshot (proposal, vote, queue, the timelock delay, execution and the validation of the end state), reverts the snapshot, and then sends every action of the proposal as its own transaction from the impersonated OCG timelock. On mainnet the governor executes the actions in one transaction; the fork suites of the proposal measure that.

The harness then checks the state the launch leaves: the activator is used, the five policies are enabled and bound, the oracle holds the backing of `env.json`, sUSDS is the backing vault and carries the next yield of v1.2, v1.2 is shut down and empty, the facility resumes at the epoch of v1.2 and names its task, which holds the Heart slot of v1.2, USDe and sUSDe are approved in the PRICE module with the data it held before the launch, the DAO MS holds `yrf_admin` and `backing_admin`, and neither the DAO MS nor the OCG timelock holds `loop_daddy`.

## Beats of the live Heart

The heart beat validation of a batch runs in the simulation of forge, with more gas than a transaction can supply, and reads the events of the facility only in the batches of the facility: `KernelBatch` and `EnablerBatch` do not notice a beat that passes without it. The harness therefore also sends beats of the live Heart, one transaction each with the gas limit `SEND_GAS_LIMIT`, as soon as each is due. They run in a snapshot of the fork that is reverted afterwards, the clock included. Every beat has to succeed and to move `lastBeat()` of the Heart:

- after the launch (step 10), 21 beats, one week: the epoch of the facility moves by one in every beat, the task emits no `ExecutionSkipped`, no weekly reset, daily cycle or burn is skipped, no market creation fails, and one weekly reset credits the Clearinghouse interest;
- with the facility disabled and with the enabled facility deactivated in the Kernel (step 14): the beat passes, the epoch stays, and the task emits `ExecutionSkipped` with `NotEnabled` or `IYieldRepurchaseFacilityV2_PolicyNotActive`;
- with the task deactivated in the Kernel (step 14): the beat passes, the epoch stays, and no event tells of it;
- after the recovery and after `EnablerBatch.reEnable` (step 14): the epoch moves again;
- with the oracle disabled (step 15): the epoch moves, and the daily cycle emits `PriceGateClosed` with a zero backing.

## Time and price feeds

The fork receives no feed updates, while the PRICE module rejects an answer older than the threshold of its feed. The answers age with the wall clock, which matters for the hourly feeds over the length of a run, and with every warp past a timelock delay. The heart beat validation of a batch raises the thresholds to two days and then warps up to a day ahead, which does not cover a feed that is already a day old after a warp.

The harness therefore places the code of `MockPriceFeed` at the address of every Chainlink-type feed the live PRICE module reads, carries over the answer, the decimals and the round of the feed, and sets the update time to the block timestamp: once right after the fork starts, before the fork clock moves and while every feed still answers (a RedStone feed reverts in `latestRoundData()` once its own data is older than 30 hours), and after every warp. Before the replay of the proposal the answers are dated ahead of the timelock delay: the simulation of the proposal passes that delay inside its snapshot. Before the beats of the live Heart they are dated ahead of the last beat.

## Block hash history

The simulation of the launch proposal rolls the block number forward by about 93,600 blocks. Forge 1.10.0 then reads each of the 8,191 slots of the block hash history contract of EIP-2935 (`0x0000F90827F1C53a10cb7A02335B175320002935`), one request at a time, and a fork fetches a slot it does not hold from the upstream RPC, which can take tens of minutes for all of them. Right after the fork starts, the harness writes zero into every slot of the contract on the fork in one batch request, so the fork answers these reads itself. Nothing the harness runs reads a block hash from the contract. `src/scripts/proposals/executeOnAnvilFork.sh` run by hand against a fork without that step makes these requests in its simulation.

## State of the fork and the cache of forge

Forge 1.10.0 caches the state it reads from any RPC endpoint on disk (`~/.foundry/cache/rpc/`), the local one included, under the chain id and the block number. The harness changes the state of the fork within a block: steps 14 and 16 write storage, and the beats of the live Heart and these steps revert to a snapshot, which returns the fork to a block that forge has already read. `lib/common.sh` therefore exports `FOUNDRY_NO_STORAGE_CACHING=true`, and every forge run reads from the fork itself. A forge command run by hand against a kept fork needs the same setting.

## Gas of the transactions

The harness sends its own transactions with a fixed gas limit. The gas forge derives for a broadcast transaction from the gas its simulation used covers a `returnFundsToTreasury` in which every sweep succeeds, and not one that has to skip a vault, which takes the step gas limit before its sweep. The step of that call raises the gas estimate multiplier of forge, as the runbook asks for a gas limit set by hand.

## Options

- `--port <port>`: the Anvil port (default `8545`).
- `--fork-block-number <n>`: fork at a fixed block, so that runs are comparable.
- `--keep-fork`: leave Anvil running and `env.json` and `addresses.json` modified on exit.
- `--deploy-only`: stop after step 7.

Environment overrides: `ANVIL_CUPS` (default `250`) and `ANVIL_BACKOFF_MS` (default `1000`) throttle the upstream RPC of the fork, `TX_FLAGS` (default `--legacy`) is passed to every `forge script` broadcast and `cast send`, and `SEND_GAS_LIMIT` (default `12000000`) is the gas limit of the transactions the harness sends with `cast`, the beats of the live Heart included. Per-step logs and the copies of the deployment records are written to `logs/`, where they stay after the run.

`callback-auth.sh` takes `--port` and runs against a kept fork on its own.

## Mainnet deployment

`documentation/yield-repurchase-facility/launch-runbook.md` describes the deployment and the launch on mainnet. The same two sequences, through `shell/deployV3.sh`:

```bash
./shell/deployV3.sh --account <cast account> --chain mainnet --env .env --broadcast true --verify true \
    --sequence src/scripts/deploy/savedDeployments/backing_oracle.json

./shell/deployV3.sh --account <cast account> --chain mainnet --env .env --broadcast true --verify true \
    --script ./src/scripts/deploy/DeployV3.s.sol:DeployYieldRepurchaseFacilityV2 \
    --sequence src/scripts/deploy/savedDeployments/yield_repurchase_facility_v2.json
```

Then record the addresses in `src/proposals/addresses.json` (`olympus-policy-backing-oracle`, `olympus-policy-backing-oracle-config-timelock`, `olympus-policy-yieldrepurchasefacility-config-1_0`, `olympus-policy-yieldrepurchasefacility-config-timelock-1_0`, `olympus-policy-yieldrepurchasefacility-2_0`, `olympus-policy-yieldrepurchasefacility-task-1_0`, `olympus-periphery-yieldrepurchasefacility-clearinghouse-calculator`, `olympus-periphery-yieldrepurchasefacility-lens`, `olympus-proposal-yieldrepurchasefacility-v2-activator`). The runbook also has the check of the linked libraries, the commands that verify a contract separately, the facility with its libraries included, and the redeployment of one contract.

The batches that follow the deployment are listed in `src/scripts/ops/README.md`.
