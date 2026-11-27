<!-- SPDX-FileCopyrightText: Contributors to OlympusDAO -->
<!-- SPDX-License-Identifier: Unlicense -->

# CCIP Bridging Infrastructure

This document describes how the Olympus CCIP bridging infrastructure is deployed, configured and operated: the Chainlink token pools, the `CCIPTokenPoolConfig` policy that owns the local pool, the `CCIPTokenPoolConfigTimelock` policy through which route changes are queued, the OHM entry in the Chainlink `TokenAdminRegistry`, and the `CCIPCrossChainBridge` periphery.

## Pre-requisites

- Chainlink must have proposed an administrator for the OHM token in the chain's `TokenAdminRegistry` (done on every production chain; on Robinhood Chain, Chainlink proposed the local DAO MS directly).
- `cast` must be set up with your wallet.
- `.env` with `ALCHEMY_API_KEY` (and `ETHERSCAN_KEY` for verification).
- The multisig addresses filled in `env.json`: `<chain>.olympus.multisig.dao` and `<chain>.olympus.multisig.emergency`.

## Definitions

- Canonical chain: the chain on which new OHM supply is minted. Currently `mainnet` (production) and `sepolia` (testnet).
- Non-canonical chain: every other chain.
- OCG timelock: the Olympus Governor Bravo timelock on mainnet (`olympus.governance.Timelock`). It holds the `admin` role, and after the handover it is the OHM administrator in the `TokenAdminRegistry` and the rebalancer of the lock/release pool.

## Concepts

- Token pool: the contract that locks or burns OHM when bridging out and releases or mints OHM when bridging in. On a canonical chain it is a Chainlink `LockReleaseTokenPool`; on a non-canonical chain it is the `CCIPBurnMintTokenPool` policy.
- `CCIPTokenPoolConfig`: the policy that owns the local token pool. It exposes a typed, role-separated subset of the pool owner surface. Root settings (pool ownership, router, rebalancer, native rate limit admin, config operator, grace period, liquidity transfer) are `admin` functions. Route functions (`addChain`, `removeChain`, `setRemoteToken`, `addRemotePool`, `removeRemotePool`, `applyAllowListUpdates`) and `setChainRateLimits` are callable by the config operator or by `admin`; `setChainRateLimits` is also callable by the `bridge_rate_limiter` role, which is unassigned at launch. Containment (`disableChain`, `disableAllChains`) is callable by the `emergency`, `admin`, `bridge_admin` or `bridge_rate_limiter` role whether or not the policy is enabled, and only reduces capacity. There is no arbitrary call forwarding.
- `CCIPTokenPoolConfigTimelock`: the policy that the `bridge_admin` role queues typed route changes on. Each queued action names a config function and its arguments, is validated at queue time with the config policy's `validate*` mirror, reserves the configuration domains it touches (rate limits, remote pools and route identity per route, the pool-wide allowlist) together with their state hashes, and executes permissionlessly after the delay (1 day initial, 3-day execution window). A domain can have one unresolved action at a time; keys are released only by execution or cancellation, never by expiry. The reserved key of a domain is derived by `src/policies/utils/CCIPTokenPoolConfigKeyLib.sol` (the domain constant, keyed by chain selector for a route domain, scoped to the config policy), which is what the reconciler and the setup batch pass to `pendingActionId`; the timelock exposes the domain constants but no key getter. Execution reverts if the route moved since queueing (`ConfigStateChanged`), if the config policy no longer names the timelock as config operator, or if either policy is disabled.
- Bridge: `CCIPCrossChainBridge`, a convenience periphery contract owned by the DAO MS for bridging OHM from an EVM chain to another chain (including SVM). It is not a mandatory path for transfers and disabling it does not stop the pool.

## CCIP lane generations

Chainlink runs several ramp generations and moves lanes between them without notice. Read on 2026-10-15 from every source router and every destination router: `OnRamp` / `OffRamp` 2.0.0 serve every lane between mainnet, Arbitrum, Optimism, Base and Berachain, one pair per chain; `OnRamp` / `OffRamp` 1.6.0 serve every lane between an EVM chain and Solana. No lane in scope runs `EVM2EVMOnRamp` / `EVM2EVMOffRamp` 1.5.0, although the scripts still accept it. Optimism to Berachain has no lane in either direction. Robinhood Chain (chain ID 4663, selector `6180753054346818345`), read on 2026-10-19 and re-read on 2026-10-20 from its router `0x06fC836c...` and from the mainnet, Arbitrum and Base routers: `OnRamp` / `OffRamp` 2.0.0 in both directions of its lanes with mainnet, Arbitrum and Base (its EVM on-ramp `0xE86CeddD...`; the three remote routers answer their 2.0.0 on-ramps for its selector, the mainnet one already at the fork pin of the proposal suite), `OnRamp` / `OffRamp` 1.6.0 toward Solana, and no lane with Optimism or Berachain in either direction, so those two pairs stay closed like Optimism to Berachain. Re-read before an incident or a rollout step, since the generation of a lane can change between two runs.

What depends on the generation:

- The pools are v1 pools (`LockReleaseTokenPool 1.5.1` on mainnet, `CCIPBurnMintTokenPool` on the vendored 1.6 `TokenPool` elsewhere) and every generation serves them: the 2.0.0 on-ramp calls `lockOrBurn` and the 2.0.0 off-ramp `releaseOrMint` on a v1 pool exactly as the 1.6 ramps do, verified against the 2.0.0 sources, against live v1 pools on the mainnet and Arbitrum 2.0.0 lanes, and by sending OHM from the live pool through the mainnet 2.0.0 on-ramp on a fork (both the router and the periphery shapes). No pool change is needed for a lane migration.
- The OHM fee entry of step 0 of the non-Ethereum rollout lives on the source chain's `FeeQuoter 2.0.0` for a 1.6 or 2.0 lane (one quoter per chain, shared by both on-ramps), which covers every EVM lane in scope, and on the lane's dedicated `EVM2EVMOnRamp` for a 1.5 lane. The scripts dispatch on the contract family and the major version of the on-ramp and of its fee quoter (`OnRamp` 1.x or 2.x with a `FeeQuoter` 2.x, or `EVM2EVMOnRamp` 1.5) and check the shape of every return they read (word counts, field ranges, the EVM chain family selector), so a patch or minor release that keeps the layouts passes without a code change, while a new family, a new major, a moved fee quoter or a changed layout fails closed with a message naming the lane and what was read; only then does the readiness report or the proposal build stop until the reader is extended.
- Manual execution of a stranded message differs (see Recovery below): `OffRamp.manuallyExecute` on the 1.5 and 1.6 lanes, a permissionless `OffRamp.execute` re-submission on the 2.0.0 lanes.
- The Anvil harness mocks the fee entry per generation (`shell/ccip/anvil-deployment/README.md`). `chainlink-local` 0.3.1 delivers every generation on a fork and reverts the routing call on a message it cannot route or whose execution fails: a 1.5 or 1.6 message through the off-ramp's `executeSingleMessage`, under the `destGasAmount` that the source on-ramp stamped, and a 2.0.0 message through the permissionless `OffRamp.execute`, with the lane's verifiers simulated. `src/test/policies/bridge/CCIPBurnMintTokenPoolFork.t.sol` runs the burn/mint stack over the Sepolia and Polygon Amoy 2.0.0 lanes and, with the OHM fee entry mocked at 175000, over their 1.5 lanes from before the upgrade. A 2.0.0 off-ramp calls a v1 pool without a per-token gas limit, so only the 1.5 runs exercise the delivery budget.

## Authority model on mainnet

| Authority                                 | Holder                | Used for                                                                                                                                                       |
| ----------------------------------------- | --------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| OHM administrator in `TokenAdminRegistry` | OCG timelock          | `setPool`, `transferAdminRole` (OCG proposals)                                                                                                                 |
| Token pool owner                          | `CCIPTokenPoolConfig` | every pool owner call, through the policy                                                                                                                      |
| `admin` role                              | OCG timelock          | root config settings, direct route calls, `enable` of both policies, timelock delay                                                                            |
| `bridge_admin` role                       | DAO MS                | `queue*` on the config timelock, cancellation of its own actions, `reEnable()` of both policies within the grace window, `disableChain` and `disableAllChains` |
| `emergency` role                          | Emergency MS          | `disableChain`, `disableAllChains`, `disable()` of both policies, cancellation of queued actions                                                               |
| `bridge_rate_limiter` role                | unassigned            | direct `setChainRateLimits`, `disableChain` and `disableAllChains`, for a future monitoring operator appointed by OCG                                          |
| Lock/release pool rebalancer              | OCG timelock          | `withdrawLiquidity` (OCG proposals); depositing needs no role (a plain transfer credits the pool)                                                              |
| Native pool `rateLimitAdmin`              | zero                  | kept unset so that every rate limit change passes through the policy                                                                                           |
| `CCIPCrossChainBridge` owner              | DAO MS                | periphery configuration (`src/scripts/ops/batches/CCIPBridgeBatch.sol`)                                                                                        |
| Kernel executor                           | DAO MS                | policy activation (`Kernel.executeAction`)                                                                                                                     |

## Authority model on non-canonical chains

There is no OCG timelock on Arbitrum, Optimism, Base, Berachain and Robinhood Chain, so the local DAO MS stands in for it: it is the Kernel executor, the `RolesAdmin` admin, and holds both `admin` and `bridge_admin`. Note that the `admin` role is chain wide: granting it to the DAO MS applies to every policy of that Kernel, not only to CCIP.

| Authority                                 | Holder                      | Notes                                                                                          |
| ----------------------------------------- | --------------------------- | ---------------------------------------------------------------------------------------------- |
| OHM administrator in `TokenAdminRegistry` | local DAO MS                | moved off the deployer EOA as the first rollout step; on Robinhood Chain proposed by Chainlink |
| Token pool owner                          | local `CCIPTokenPoolConfig` | the pool is the `CCIPBurnMintTokenPool` policy                                                 |
| `admin`, `bridge_admin` roles             | local DAO MS                | granted by the setup batch; `admin` is chain wide; `bridge_admin` may also contain routes      |
| `emergency` role                          | Emergency MS                | same address on Arbitrum, Optimism, Base, Berachain and Robinhood Chain                        |
| `bridge_rate_limiter` role                | unassigned                  | as on mainnet (direct rate limits and containment)                                             |
| `CCIPCrossChainBridge` owner              | local DAO MS                | transferred from the deployer after the deploy sequence                                        |

The pool burns and mints through MINTR and reports `isLiquidityContainer()` false, so it has no rebalancer and no liquidity functions; the config policy refuses `setRebalancer` and `transferLiquidity` on it.

One deliberate launch limitation: the deployed `CCIPBurnMintTokenPool` uses the legacy `PolicyEnabler` lifecycle and has **no `reEnable` and no grace window**. After a `disable` of the pool policy (Emergency MS or admin), only the local `admin` role can restore it through `enable`; the `bridge_admin` grace-window recovery applies to the config policy and the timelock only.

## Desired state in `env.json`

The scripts treat `env.json` as the desired state and the chain as the live state, and produce only the transactions that converge the two. Per chain, under `current.<chain>.olympus`:

```json
{
    "config": {
        "CCIP": {
            "minimumPoolBacking": "130721000000000",
            "routes": {
                "arbitrum": {
                    "enabled": true,
                    "inboundRateLimit": {
                        "capacity": "55000000000000",
                        "isEnabled": true,
                        "rate": "636574074"
                    },
                    "outboundRateLimit": {
                        "capacity": "100000000000000",
                        "isEnabled": true,
                        "rate": "1157407407"
                    },
                    "periphery": {"gasLimit": 275000}
                },
                "solana": {
                    "enabled": true,
                    "inboundRateLimit": {
                        "capacity": "11000000000000",
                        "isEnabled": true,
                        "rate": "127314814"
                    },
                    "outboundRateLimit": {
                        "capacity": "10000000000000",
                        "isEnabled": true,
                        "rate": "115740740"
                    },
                    "periphery": {
                        "gasLimit": 0,
                        "svmReceiver": "0x0000000000000000000000000000000000000000000000000000000000000000"
                    }
                }
            }
        },
        "CCIPTokenPoolConfig": {
            "gracePeriod": 259200,
            "rateLimitAdmin": "0x0000000000000000000000000000000000000000",
            "rebalancer": "0x953EA3223d2dd3c1A91E9D6cca1bf7Af162C9c39",
            "timelockDelay": 86400
        },
        "CCIPCrossChainBridge": {"chains": ["arbitrum", "base", "berachain", "optimism", "robinhood", "solana"]}
    },
    "policies": {
        "CCIPTokenPoolConfig": "0x...",
        "CCIPTokenPoolConfigTimelock": "0x..."
    }
}
```

- `olympus.config.CCIPTokenPoolConfig` holds the deployment parameters (`gracePeriod` of both policies, `timelockDelay` of the timelock) and the desired pool authority (`rebalancer`, `rateLimitAdmin`). The deploy script reads the parameters, the batches and the proposal validate against them. `timelockDelay` must lie within the inclusive one to thirty day bound of the timelock (`86400` to `2592000` seconds): the deploy script reads the key directly and the timelock constructor enforces the bound, and the shared reader, which the setup batch and the proposal use, rejects any other value. On mainnet `rebalancer` is the explicit OCG timelock address and the proposal requires it to equal `olympus.governance.Timelock`; on sepolia it is the local admin. On the burn/mint chains `rebalancer` is the zero address: the field does not apply there, since the pool is not a liquidity container.
- `olympus.config.CCIP.routes.<remoteChain>` declares one route per remote chain. `enabled` is required and doubles as the removal marker: `enabled: false` means the route must not exist, so the reconciler queues `removeChain` for it while it is live, and the entry stays in the file as the record of the decision; no other field of such an entry is read. A live route that is absent from the file fails the reconciler and the setup batch closed, since removal is never derived from absence: declare it with `enabled: true` and its limits, or with `enabled: false` to remove it. To pause a live route without removing it, use containment (`CCIPTokenPoolConfigBatch.disableChain`), not `enabled: false`. Capacities and rates are in OHM base units (9 decimals); both limiters must be enabled with `0 < rate < capacity`, and neither may be the containment pair `{capacity: 2, rate: 1}`, which the reader and the config policy reject (containment is applied through `disableChain`, not declared). Optional `remoteToken` and `remotePools` (hex bytes, each exactly 32 bytes: the ABI encoding of an EVM address or the raw account address of an SVM chain, the only length the CCIP ramps accept on every generation in service; the config policy and the reader reject any other length, and toward an EVM remote chain the reader also requires a left-padded EVM address, the top twelve bytes zero and the value at least 1024, since the policy checks the length only and the ramps reject any other value at send time) override the defaults, which are `current.<remoteChain>.olympus.legacy.OHM` and the remote chain's pool (`olympus.periphery.CCIPLockReleaseTokenPool` on a canonical chain, `olympus.policies.CCIPBurnMintTokenPool` on another EVM chain, `olympus.periphery.TokenPool` on Solana), ABI-encoded for EVM chains and packed from the base58 public key for SVM chains. The shared reader is `src/scripts/ops/lib/CCIPConfigLib.sol`. Mainnet declares its live Solana route; the burn/mint chains declare no Solana route, since those pairs are added after the rollout through each chain's config timelock (see "Adding the Solana routes of the burn/mint chains"). A declared route must be live before `finalize` runs, because the setup validator and `finalize` require every declared route to exist: declare a route either before the setup batch of its chain or, once the chain has finalized, for the timelock; a route added to the file between `setup` and `finalize` makes `finalize` fail closed until it is opened. The same holds in reverse: a route declared with `enabled: false` must be gone from the pool before `finalize`, and a removal that is only queued on the timelock does not count, since it can expire, be cancelled or stay unexecuted; execute it, or cancel it and change the declaration, and build `finalize` again.
- `olympus.config.CCIP.routes.<remoteChain>.periphery` is the desired periphery state toward that chain, consumed by `CCIPBridgeBatch.reconcileTrustedRemotes`. Its presence means the remote must be trusted: for an EVM remote the block requires `gasLimit` of at least 275000, the floor the reader enforces (the `ccipReceive` budget on the destination; 275000 everywhere today), and defaults the trusted remote to the remote chain's `olympus.periphery.CCIPCrossChainBridge`, overridable with an explicit `trustedRemote`; for an SVM remote it requires `gasLimit` and an explicit `svmReceiver` (bytes32; the zero value is the intended token-only configuration). Removal is explicit: `enabled: false` on the route, or on the `periphery` block itself, unsets the trusted remote; a live trusted remote without a block fails the reconciler closed, since removal is never derived from absence: declare the block, or declare it with `enabled: false` to unset the remote.
- The 275000 EVM gas limit is sized for the failure path of `CCIPCrossChainBridge._ccipReceive`, not for the happy path. When `receiveMessage` reverts (disabled periphery, untrusted or unset source), the catch branch stores the message in `_failedMessages` (about nine cold storage slots), which meters at about 215000 gas cold against the live mainnet periphery; the happy path meters at about 35000. Under the previous 90000 limit the catch branch itself ran out of gas, the whole `ccipReceive` reverted and the message parked in CCIP `FAILURE` (recoverable only by a manual execution with a raised receiver gas override: `manuallyExecute` on the 1.5 and 1.6 lanes, `execute` with `gasLimitOverride` on the 2.0.0 lanes) instead of the periphery's own retryable store. Re-measure both paths before lowering the value, and lower the floor of the reader (`CCIPConfigLib.MIN_EVM_PERIPHERY_GAS_LIMIT`) with it.
- `olympus.config.CCIP.minimumPoolBacking` (mainnet only, OHM base units) is the minimum backing of the lock/release pool: the sum of the OHM `totalSupply` of the burn/mint chains, rounded up to a whole OHM. It backs the tokens that the legacy LayerZero bridge minted there against burns on mainnet. Robinhood Chain is not part of the sum and stays out of `BRIDGE_CHAINS` and `ALL_CHAINS` of the script: the legacy bridge never served it, its OHM supply is zero at the deployment and grows only through CCIP deliveries, from Ethereum against OHM locked in the pool or from Arbitrum and Base against OHM burned there, so the key backs it either way; check that its `totalSupply` is zero before the funding. The OHM locked for Solana (the supply of the Solana OHM mint, which the Ethereum to Solana route locks and the reverse route releases) is not part of the key and enters no on-chain check; the free liquidity of the pool, its balance minus that supply, is the backing the pool offers the burn/mint chains. Re-compute the key with `shell/calc_bridged_supply.sh` immediately before funding; the same run prints the amount for `CCIPTokenPoolBatch.fundPool` in its own block, the key minus `olympus.config.CCIP.poolUnclaimableBalance`, and the batch requires that amount in its args file (`src/scripts/ops/batches/args/CCIPTokenPoolBatch_fundPool.json`). The batch reads the Solana mint supply at build time through the `solana` alias of `foundry.toml` (a failed read fails the build), proposes nothing when the free liquidity already covers the key, and its post-batch check requires the free liquidity and the raw balance after the transfer at or above the key; the proposal build and the checker compare the raw pool balance with the key.
- `olympus.config.CCIP.poolUnclaimableBalance` (mainnet only, OHM base units) is the part of the pool balance that no chain can claim: OHM locked against burns on Solana outside CCIP (plain SPL burns by the holders, not CCIP sends), for which no message exists and which nothing on Ethereum will ever release. It is derived from the two histories, the locks of the pool against the mints on Solana and the releases against the CCIP burns, so a transfer in flight does not enter it; before the funding it also equals the pool balance minus the Solana mint supply once every transfer has settled (after the funding that difference is the key). It changes only when more OHM in the pool becomes unclaimable (a further burn on Solana outside CCIP, OHM sent to the pool directly) or when the rebalancer withdraws such OHM; zero is a valid value. On 2026-10-14 it is `214163189`, two burns of 2025-09-01 (19,346,108 and 194,817,081 base units) against two locks of the pool; the pool history (nine `Locked`, four `Released`, no deposit) and the Solana mint history (one `mintTo` per lock, one CCIP burn per release) reconcile to the unit with it. The funding amount is the key minus this value, so it depends neither on the pool balance nor on the Solana supply; `shell/calc_bridged_supply.sh` cross-checks the live balance minus the supply against it and warns on a difference.
- `olympus.config.CCIPCrossChainBridge.chains` is a legacy list: the periphery reconciler ignores it (the `periphery` blocks are the desired state) but warns when the two diverge, and the direct pool owner functions of `CCIPTokenPoolBatch.sol` still read it, on the testnets included. Keep it in sync with the set of `periphery` blocks. A testnet periphery has no `periphery` blocks yet and is reconfigured by declaring them.
- `olympus.policies.CCIPTokenPoolConfig` and `olympus.policies.CCIPTokenPoolConfigTimelock` (and, on the burn/mint chains, `olympus.policies.CCIPBurnMintTokenPool` and `olympus.periphery.CCIPCrossChainBridge`) are written by the deploy script, and are recorded for mainnet, Arbitrum, Optimism, Base and Berachain (deployed 2026-10-20) and for Robinhood Chain, together with its Olympus stack (`olympus.Kernel`, `olympus.legacy.OHM`, the MINTR and ROLES modules, `RolesAdmin`, both multisigs). Every run that resolves a declared route fails closed on a zero OHM, pool or periphery address of the remote chain (the readiness report, `setup`, `finalize`, `reconcileRoutes`, `reconcileTrustedRemotes` and the proposal build).
- Sepolia carries the same `CCIPTokenPoolConfig` block (its rebalancer is the local admin) and an empty `routes` object: the live sepolia routes run with disabled limiters, which the config policy rejects, so their desired limits must be chosen and declared before a config policy is deployed there.

Removing a route or a remote pool rejects in-flight messages from that remote; the reconciler prints a warning whenever it queues one.

## Deployment

### Token pool and periphery

For canonical chains (mainnet and sepolia):

```bash
./shell/deployV3.sh --account < cast account > --sequence src/scripts/deploy/savedDeployments/ccip_bridge_mainnet.json --chain <CHAIN> --broadcast false --verify false
```

For non-canonical chains, the full triad plus the periphery deploys as one sequence (`_getAddressNotZero` resolves the pool for the config policy from the same run):

```bash
./shell/deployV3.sh --account < cast account > --sequence src/scripts/deploy/savedDeployments/ccip_full_not_mainnet.json --chain <CHAIN> --broadcast false --verify false
```

`<CHAIN>` is `arbitrum`, `optimism`, `base`, `berachain` or `robinhood`. (`ccip_bridge_not_mainnet.json` deploys only the pool and the periphery, for a chain that already has its config policies.)

### Config policy, config timelock and proposal checker

The config policy is bound to the local pool at construction, and the timelock to the config policy, so the sequence deploys `CCIPTokenPoolConfig` first and `CCIPTokenPoolConfigTimelock` second. On mainnet it deploys `CCIPTokenPoolConfigProposalChecker` third: the read-only contract that the OCG proposal calls as its first action, bound at construction to the Kernel, both policies, the pool, OHM, the TokenAdminRegistry, the ROLES module, the OCG timelock and the DAO MS (its constructor requires the config policy to report the pool, the timelock to report the config policy, both policies to report the Kernel, the Kernel to report the ROLES module and the pool to serve OHM):

```bash
./shell/deployV3.sh --account < cast account > --sequence src/scripts/deploy/savedDeployments/ccip_config_mainnet.json --chain mainnet --broadcast false --verify false
```

(`ccip_config_not_mainnet.json` is the equivalent for non-canonical chains, without the checker: no proposal runs there.) `gracePeriod` and `initialTimelockDelay` default to `olympus.config.CCIPTokenPoolConfig.gracePeriod` and `.timelockDelay` of the chain and can be overridden per entry in the sequence `args`. The timelock constructor requires the config policy to report the same Kernel and to advertise `ICCIPTokenPoolConfig`, `IConfigOperator` and `IEnabler`, so a wrong config address fails at deployment.

**Run the deployment under the `deploy` profile.** Deployment bytecode comes from that profile of `foundry.toml` (optimizer on, 400 runs) for every contract, and `shell/deployV3.sh` sets `FOUNDRY_PROFILE=deploy`, so the command above is safe; a bare `forge script` invocation should carry the prefix. Under the everyday profile the optimizer is off and the settings follow the import graph, because a `compilation_restrictions` entry covers the whole connected graph: `DeployV3` lands in the same 400-runs job through its `src/proposals/*.sol` imports and currently produces the same bytecode. That is incidental rather than guaranteed, and compiled outside such a graph the two config policies measure 28,528 B and 35,381 B against the 24,576 B runtime limit (18,515 B and 21,320 B optimized), which no `CREATE` accepts. A source that is built in both jobs also keeps two artifacts (`CCIPTokenPoolConfig.json` and `CCIPTokenPoolConfig.optimized.json`), so read sizes under the deploy profile rather than from a default build.

`--verify true` is expected to verify the deployed contracts from their artifacts (not exercised by the rehearsal, which deploys with `--verify false`). Etherscan V2 lists Robinhood Chain (chain ID 4663, `robin.etherscan.io`; `api.etherscan.io/v2/chainlist`, read 2026-10-19), so the flag and `forge verify-contract --chain 4663` work there with the same `ETHERSCAN_KEY` as on Berachain. A contract verified separately afterwards needs the same compiler settings, so run `forge verify-contract` under the profile too:

```bash
FOUNDRY_PROFILE=deploy forge verify-contract <address> src/policies/bridge/CCIPTokenPoolConfigTimelock.sol:CCIPTokenPoolConfigTimelock \
    --chain mainnet --constructor-args $(cast abi-encode "constructor(address,address,uint48,uint32)" <kernel> <config> 86400 259200) \
    --etherscan-api-key $ETHERSCAN_KEY
```

The settings are the same for all five CCIP contracts (the pool, the config policy, the config timelock, the periphery and the checker), so the only per-contract inputs are the path, the name and the constructor arguments.

After the deployment, record the three mainnet addresses in `src/proposals/addresses.json` (`olympus-policy-ccip-token-pool-config`, `olympus-policy-ccip-token-pool-config-timelock`, `olympus-periphery-ccip-token-pool-config-proposal-checker`) for the OCG proposal; the deploy script records them in `env.json` under `olympus.policies` and `olympus.periphery.CCIPTokenPoolConfigProposalChecker`.

## Mainnet rollout

The rollout moves the pool and the registry authority from the DAO MS to the model above in three phases. Each step is gated by the authority that can perform it, so the phases cannot be merged.

### Phase A: deploy and verify

Deploy the config policy, the timelock and the checker as above and check `config.pool()`, `timelock.config()`, `timelockDelay()`, `gracePeriod()`, `isLiquidityContainer()` and the checker's bindings (`CONFIG()`, `CONFIG_TIMELOCK()`, `POOL()`, `OCG_TIMELOCK()`, `DAO_MS()`).

### Phase B: DAO MS batch

The DAO MS is the Kernel executor, the pool owner and the OHM administrator, so only it can activate the policies, propose the new pool owner and nominate the new OHM administrator:

```bash
./shell/safeBatchV2.sh --contract CCIPTokenPoolConfigBatch --function prepareHandover --multisig true --account < cast account > --chain mainnet --broadcast false
```

The batch adds `Kernel.executeAction(ActivatePolicy, ...)` for each policy that is not active, `pool.transferOwnership(config)` unless the config policy already owns or is pending owner of the pool, and `TokenAdminRegistry.transferAdminRole(OHM, OCG timelock)` unless the OCG timelock is already the administrator or the pending administrator. Neither transfer is accepted here. A second run on a converged state proposes nothing (`No batch targets to execute`).

### Phase C: OCG proposal

`src/proposals/CCIPTokenPoolConfigProposal.sol` (id 19, `CCIP Bridge Activation`) accepts both transfers, wires the policies and opens the five routes to the burn/mint chains. Its first action calls `CCIPTokenPoolConfigProposalChecker.check` with the expectations of the build: for every handover action, whether it is included, plus the desired rebalancer and rate limit admin, the five route selectors and `minimumPoolBacking`, the `olympus.config.CCIP.minimumPoolBacking` figure of `env.json` copied into the calldata as a static number. The checker reads the live state at execution and reverts with a named error on the first expectation that does not hold (the precondition of an included action, the end state of an omitted one, a route already configured, the backing below the minimum), which fails the whole proposal before any handover action runs; it also asserts that both policies are active in the Kernel, that the registry still registers the pool and that the OCG timelock holds `admin`. The pool exposes no read of its pending owner, so the checker compares the current owner only: a pending owner repointed by the DAO MS during the voting period is not caught there and reverts at the acceptance action with `MustBeProposedOwner`. Every handover action is conditional on the live state: accept the OHM administrator role (the proposal reverts at build time if the OCG timelock is not the pending administrator), grant `bridge_admin` to the DAO MS, enable the config policy, accept the pool ownership (reverts if the config policy is not the pending owner), set the timelock as config operator, set the OCG timelock as rebalancer, clear the native rate limit admin, and enable the timelock. Then one `addChain` per new route (Arbitrum, Base, Berachain, Optimism, Robinhood Chain), after the handover actions because `addChain` requires the enabled config policy to own the pool: at most 14 actions, under the governor's limit of 15.

The build fails closed unless: the checker recorded in `addresses.json` is bound to the same contracts and accounts; the live routes (Solana) match `env.json` exactly; the set of desired routes missing from the pool equals exactly the five expected chains; the pool balance covers `olympus.config.CCIP.minimumPoolBacking` (run `CCIPTokenPoolBatch.fundPool` first); and every mainnet lane toward the five chains carries an enabled OHM fee entry with `destGasOverhead >= 175000` (a request to Chainlink; see the non-Ethereum rollout below). The backing check, at build time and in the first action alike, is the raw pool balance against that key, the same static number in both places; the Solana-inclusive comparison (the free liquidity of the pool, its balance minus the Solana mint supply, against the key) belongs to `CCIPTokenPoolBatch.fundPool` at build time and to the cross-check of `shell/calc_bridged_supply.sh`, both before the build, and no on-chain check reads the Solana supply. `_validate` calls the checker with the end-state expectations (nothing included, no route to add, the same minimum backing) and then asserts the complete end state itself (authority, roles, parameters, all six routes, backing, budgets, periphery owner). A revert of the first action surfaces on chain and in the governor simulation as the timelock's generic `Timelock_InvalidTx_ExecReverted`; the named error of the checker shows in a trace of the execution and in a direct call of the checker with the calldata of action 1 (`printInputs.sh` prints it), which is the check to run right before the execution. Before submission the aggregated readiness report must be green on every chain: `./shell/ccip/check_rollout_readiness.sh`.

```bash
./src/scripts/proposals/printInputs.sh --file src/proposals/CCIPTokenPoolConfigProposal.sol --contract CCIPTokenPoolConfigProposalScript --chain mainnet
./src/scripts/proposals/submitProposal.sh --file src/proposals/CCIPTokenPoolConfigProposal.sol --contract CCIPTokenPoolConfigProposalScript --account < cast account > --chain mainnet --broadcast true --env .env
```

### After the proposal

- `CCIPRouteReconcileBatch.reconcileRoutes` (DAO MS) must propose nothing.
- Route changes go through the timelock (next section); registry changes, rebalancer changes, router changes, pool ownership transfers and liquidity withdrawals are OCG proposals.
- The address setters of the config policy (`setConfigOperator`, `setRouter`, `setRebalancer`, `setRateLimitAdmin`) and `setRemoteToken` reject the value already held, the zero address included, so a proposal or batch step reads the live value and skips the call when it already matches.
- The pre-handover entry points of `src/scripts/ops/batches/CCIPTokenPoolBatch.sol` that act directly on the pool or on the registry revert with the path to use instead.

## Non-Ethereum rollout

Opens Arbitrum, Optimism, Base, Berachain and Robinhood Chain, coordinated with the mainnet proposal: mainnet opens its five routes in the proposal, each burn/mint chain configures itself during the voting window and switches on immediately after the proposal executes. Optimism-Berachain, Robinhood-Optimism and Robinhood-Berachain stay closed in both directions (Chainlink serves no lane there); Robinhood Chain routes to mainnet, Arbitrum and Base. The Robinhood stack (Kernel, MINTR, ROLES, RolesAdmin, OHM, the local DAO MS and the Emergency MS) is deployed and recorded in `env.json` before the proposal is submitted. The routes between Solana and the burn/mint chains are not part of the rollout: the burn/mint chains declare no Solana route and their setup batches open EVM routes only; the pairs are added afterwards (see "Adding the Solana routes of the burn/mint chains" below), and until then Solana can only be reached through mainnet.

Sequence (each script is idempotent and fails closed on a missing precondition):

0. **Chainlink fee budgets (outside the repository).** Every lane toward a burn/mint chain must carry an enabled OHM fee entry with `destGasOverhead >= 175000` (the destination mint runs two MINTR calls and does not fit the 90000 default). Only Chainlink can set it; request it for the five mainnet lanes and every open lane between burn/mint chains (fourteen: both directions of the Arbitrum-Optimism, Arbitrum-Base, Arbitrum-Berachain, Optimism-Base, Base-Berachain, Robinhood-Arbitrum and Robinhood-Base pairs). Of the five Robinhood entries, the three on the mainnet, Arbitrum and Base lanes toward it name the OHM of the source chain, and the two on its own lanes toward Arbitrum and Base name the Robinhood OHM, so they follow its deployment; its lane toward mainnet needs none. All nineteen entries read enabled at 175000 on 2026-11-03. The entry sits on the source chain's `FeeQuoter 2.0.0` for a 1.6 or 2.0 lane, which is every lane in scope, Berachain's included (read 2026-10-15), and on the dedicated `EVM2EVMOnRamp` for a 1.5 lane; the scripts read the live fee contracts and refuse to proceed until the entries exist: the readiness report, the proposal build, `setup`, `finalize` (which reads the lanes again, since the entries can change between the two) and every `reconcileRoutes` run that adds a route toward a burn/mint chain. On a fee quoter lane the reader also requires the destination to be enabled on the fee quoter, since a disabled destination rejects every send. On 2.0.0 lanes the budget is billed and summed into the message's execution gas limit but not enforced per token on-chain, so it still decides what the executor pays for and supplies; the request is the same on every generation. The mainnet readiness report prints a note for the live mainnet to Solana route instead of a check: the delivery on Solana is billed under the fee quoter's default budget for the SVM destination (150000 on every EVM chain, read 2026-10-15; a live value, re-read it with the lane generations), and the reverse lane needs no raise since the lock/release pool releases with a plain transfer.
1. **Registry handover (per chain).** On Arbitrum, Optimism, Base and Berachain the OHM administrator in the local `TokenAdminRegistry` is the deployer EOA `0x1A5309F2...`: `CCIPTokenPoolBatch.transferTokenPoolAdminRoleToDaoMS` from that EOA, then `CCIPTokenPoolBatch.acceptAdminRole` from the DAO MS. On Robinhood Chain the OHM is an `OlympusERC20Token` with neither `owner()` nor `getCCIPAdmin()`, so the self-service paths of `RegistryModuleOwnerCustom` do not apply and only the registry owner (Chainlink) can propose an administrator: Chainlink proposes the local DAO MS directly, after which the step is `acceptAdminRole` from the DAO MS alone (`transferTokenPoolAdminRoleToDaoMS` skips when the DAO MS is already the pending or the current administrator). Both entry points take the standard batch signature and run through `shell/safeBatchV2.sh`, like every batch of this runbook: without `--multisig` (the default, false) the batch executes from the `--account` or `--ledger` wallet itself, here the deployer EOA; with `--multisig true` it is proposed to the DAO MS Safe and signed by that wallet as one of the Safe owners, the others confirming and executing it in the Safe interface (signing and proposing happen in one run with `--broadcast true`; `--fork true` runs against a local Anvil fork). The legacy `shell/safeBatch.sh` drives the first-generation batch scripts and runs none of these entry points.

    ```bash
    ./shell/safeBatchV2.sh --contract CCIPTokenPoolBatch --function transferTokenPoolAdminRoleToDaoMS --account < deployer EOA cast account > --chain <CHAIN> --broadcast true
    ./shell/safeBatchV2.sh --contract CCIPTokenPoolBatch --function acceptAdminRole --multisig true --account < cast account > --chain <CHAIN> --broadcast true
    ```

    Confirm custody of the EOA key before starting; after the acceptance the key is no longer needed for CCIP.

2. **Deploy (per chain).** Robinhood uses `shell/L2/deploy.sh`, which includes all four CCIP contracts with the core. Do not run a second CCIP deployment sequence there. For other chains that still need the four contracts, use `ccip_full_not_mainnet.json` as above.
3. **Ownership handover (per chain).** For a new stack deployed with `shell/L2/deploy.sh`, complete the initial DAO handoff first: run `shell/L2/handoff.sh`, then create the `L2HandoffBatch.acceptHandoff` Safe proposal with `shell/safeBatchV2.sh` and confirm and execute it. It accepts both RolesAdmin administration and pool ownership. Run `shell/L2/verify.sh --chain <chain>` and require a passing report. The deployer must retain no direct administrative access. The periphery is already owned by the DAO after `handoff.sh`.

    The current pool owner then nominates `CCIPTokenPoolConfig`, which accepts ownership in the later setup batch. When the DAO owns the pool, run:

    ```bash
    ./shell/safeBatchV2.sh --contract CCIPTokenPoolBatch --function transferTokenPoolOwnershipToConfig --multisig true --account < cast account > --chain <CHAIN> --broadcast true
    ```

    Execute the nomination before building the setup batch. For an older deployment still owned by its deployer, first transfer pool ownership to the DAO and have it accept. If that deployment also leaves the periphery owned by the deployer, run `CCIPBridgeBatch.transferOwnership` from that deployer. New L2 deployments do not need that extra periphery transfer.

4. **Funding (mainnet, DAO MS).** Re-run `shell/calc_bridged_supply.sh`: its bridged supply rounded up to a whole OHM is `olympus.config.CCIP.minimumPoolBacking` (the run warns when the key differs; update it), and its funding amount, the key minus `olympus.config.CCIP.poolUnclaimableBalance`, goes into `amount` of `src/scripts/ops/batches/args/CCIPTokenPoolBatch_fundPool.json`; the batch accepts no other value. The run also prints the pool balance minus the Solana mint supply next to the unclaimable balance and warns when they differ: an Ethereum-Solana transfer in flight closes the difference when it completes, a further burn on Solana outside CCIP settles as surplus in the pool and asks for an updated `poolUnclaimableBalance`, and a smaller figure (a rebalancer withdrawal) makes the batch refuse the funding. Build `CCIPTokenPoolBatch.fundPool` with that args file immediately before signing:

    ```bash
    ./shell/safeBatchV2.sh --contract CCIPTokenPoolBatch --function fundPool --multisig true --account < cast account > --chain mainnet --broadcast false --args src/scripts/ops/batches/args/CCIPTokenPoolBatch_fundPool.json
    ```

    It reads the Solana mint supply at build time through the `solana` alias of `foundry.toml` (`ALCHEMY_API_KEY` in the environment; the build fails on a failed or malformed read), transfers the amount from the DAO MS to the pool, and proposes nothing on a pool whose free liquidity (the balance minus that supply) already covers the key. Its post-batch check requires the free liquidity and the raw balance after the transfer to cover the key against the simulated state rather than the state the Safe executes against, so a balance that falls between the build and the execution (a rebalancer withdrawal) is not reported by the batch: a fall below the key surfaces as `BackingTooLow` of the proposal build, a smaller one (within the Solana mint supply) is caught by nothing on chain and only by a new run of the script or of the batch; refund and resubmit then. The amount brings the free liquidity of the pool up to the key, which backs the OHM already minted on the burn/mint chains by the legacy LayerZero bridge (about 130,721 OHM; Optimism is zero, and Robinhood Chain, which the legacy bridge never served, is not part of the sum); the OHM locked for Solana (about 9.55 OHM, the Solana mint supply) stays in the pool on top of the key, so a release toward Ethereum of any part of it leaves the free liquidity at the key, and the unclaimable balance (0.21 OHM) is part of the free liquidity that reaches the key, which is why the amount nets it out. Not tracked: a further burn on Solana outside CCIP, or OHM sent to the pool directly, settles as surplus in the pool; transfers in flight, which anyone can create, overstate the free liquidity the early return reads by the amount in flight, so a pool left short by less than that amount (after a rebalancer withdrawal) is reported as covered until they settle; the amount itself reads neither the balance nor the supply. On 2026-10-14 the key is 130,721 OHM and the amount 130,720.79 OHM.
5. **Readiness gate and submission.** `./shell/ccip/check_rollout_readiness.sh` must be green for mainnet and all five chains (deployment bindings, ownership, registry, the Kernel executor and the `RolesAdmin` admin, backing, every EVM lane budget, and on a burn/mint chain the dormant pool: disabled and not registered for OHM); then submit proposal id 19. The local `admin`, `bridge_admin` and `emergency` roles of a burn/mint chain are reported rather than gated, since the setup batch grants a missing one. The report is the pre-submission gate: after `finalize` its two dormancy lines read red by design.
6. **Setup (per chain, DAO MS, during the voting window).**

    ```bash
    ./shell/safeBatchV2.sh --contract CCIPNonEthereumSetupBatch --function setup --multisig true --account < cast account > --chain <CHAIN> --broadcast false
    ```

    Deactivates the legacy LayerZero `CrossChainBridge` in the Kernel (asserting `bridgeActive` false and zero mint approval first; Robinhood Chain records none and the batch skips the step there), activates the three policies, grants `admin` (chain wide!) and any missing `bridge_admin`/`emergency`, enables the config policy and the timelock, accepts the pool ownership, sets the config operator, clears the native rate limit admin when it is set, and adds the EVM routes from `env.json` directly under `admin`. It does **not** enable the pool and does not register it, so the chain stays inert: no outbound send and no inbound delivery can touch the pool yet. Its post-batch validation asserts both whenever the batch has something to propose, and the readiness report reads them on every run (a converged `setup` proposes nothing and validates nothing); `finalize` is the only batch that passes the opposite.

    The two legacy bridge assertions run while the batch is built, not when the Safe executes it: the encoded action is `Kernel.executeAction(DeactivatePolicy, bridge)` alone, and the Kernel checks neither condition. Build and simulate the batch immediately before signing, and cancel a pending Safe transaction of it after any administration of the legacy bridge (a `setBridgeStatus` call or a change of its MINTR mint approval), then build it again.

7. **Vote, queue, execute the proposal.** If the vote fails, the L2s simply stay dormant; nothing needs to be rolled back.
8. **Finalize (per chain, DAO MS, immediately after execution).**

    ```bash
    ./shell/safeBatchV2.sh --contract CCIPNonEthereumSetupBatch --function finalize --multisig true --account < cast account > --chain <CHAIN> --broadcast false
    ```

    `pool.enable` and `TokenAdminRegistry.setPool(OHM, pool)`, in that order, which opens the chain in both directions toward mainnet and the other burn/mint chains. The order between the chains does not matter. The batch reads the outgoing lanes again before it plans anything and fails closed, naming the lane, when an entry was lowered or disabled since `setup`. It also requires every declared route converged: a route declared `enabled: true` live and matching `env.json`, a route declared `enabled: false` absent from the pool; a removal that is only queued on the timelock does not count, so get the route removed first (queue the removal through `reconcileRoutes` where none is queued, with `cancelQueuedAction` for a stale one, and execute it after the delay with `executeReadyActions`), or declare it `enabled: true` again, and build the batch again.

9. **Periphery (mainnet and per chain, DAO MS).** `CCIPBridgeBatch.reconcileTrustedRemotes` converges the trusted remotes and gas limits to the `periphery` blocks: on a burn/mint chain the EVM remotes with their 275000 gas limit. `CCIPBridgeBatch.enable` then switches the peripheries of the burn/mint chains on.
10. **Stranded-message tails.** Between the proposal execution and a chain's finalize, a send toward that chain (from mainnet or from an already finalized chain) burns or locks at the source and parks in `FAILURE` on the destination (`NotACompatiblePool`). That window is minutes long when the batches run back to back, and the messages are recovered permissionlessly once the destination is finalized: `OffRamp.manuallyExecute` with the execution report on a 1.5 or 1.6 lane (and a raised token gas override if the delivery ran out of budget), or a re-submission of `OffRamp.execute` with the same encoded message and CCV attestations on a 2.0.0 lane, where a `FAILURE` message can be re-executed at once and the pool call is bounded only by the transaction gas; the CCIP Explorer's manual execution covers both. The raised fee budget from step 0 already covers the delivery. The same recovery applies to any message that trips a contained inbound bucket later.

After a chain has finalized, it is operated with the shared tooling under `--chain <CHAIN>`: route and rate-limit changes are queued by the local DAO MS on the local config timelock (`CCIPRouteReconcileBatch`), containment, the control-plane freeze and the full halt (`disableChain`, `disableAllChains`, `disablePolicies`, `haltAll`) are available to the local DAO MS, which holds `bridge_admin` and `admin`, and to the Emergency MS through the `EmergencyMS` variants, and the periphery is reconciled with `CCIPBridgeBatch`. Recovery differs from mainnet in one respect: the pool policy has no `reEnable`, so a disabled pool is restored by the local `admin` through `enable` rather than within a grace window.

The deliberate ordering deviation: the chains are opened source-first (mainnet routes exist for the whole voting period while the L2 pools are unregistered), not destination-first. Registering and enabling an L2 pool before the vote would let users burn L2 OHM toward mainnet into `FAILURE` for the entire voting period, and would need a rollback if the vote failed; the reverse window (mainnet to L2 after execution, before finalize) is minutes and is recovered by manual execution.

### Adding the Solana routes of the burn/mint chains

The pair between a burn/mint chain and Solana is opened after that chain has finalized, one chain at a time: the EVM side through the shared tooling, the Solana side by the owner of the Solana pool. The Solana pool (`4N7bZnVSC1GE27vo2Bv6kG983brwhT68BGsLuzH5nTQp`) is owned by `GoFoFfEDgALWRTw5dSY3VZQSwbFpvBEhDv1sFAWzYpbf`, the signer PDA of Chainlink's CCIP timelock on Solana (program `DoajfR5tK24xVw51fWcawUZWhAXD8yrBJVacc13neVQA`, minimum delay 3 hours), and no Olympus key holds a role on the pool or in that timelock (read 2026-09-10), so every change on the Solana side is a request to Chainlink until the pool ownership is transferred to Olympus. The Solana pool's per-chain configs are not read or written from Foundry; check them by hand against the same `env.json` entries.

1. **Chainlink fee budget (outside the repository).** The lane from Solana toward the chain needs an enabled OHM fee entry with `destGasOverhead >= 175000` on the Solana `FeeQuoter` program (the delivery mints through MINTR); none of the four LayerZero chains has one (read 2026-09-10; Robinhood Chain was not part of that read). The lane toward Solana needs no request: it runs under the fee quoter's default budget for the SVM destination, as the mainnet to Solana route does. The EVM scripts cannot read the Solana fee quoter, so confirm the entry with Chainlink before the route opens.
2. **Solana side (request to Chainlink, executed by the pool owner).** One per-chain config on the Solana pool: the remote token (the chain's OHM, stored as the 32-byte left-padded address), the accepted remote pool (its `CCIPBurnMintTokenPool`, stored as the raw 20-byte address, the form in which the Solana off-ramp hands the pool the source pool address; both as the pool's mainnet config holds them, read 2026-09-10) and both limits at the values the chain declares in `routes.solana` (inbound on Solana is the chain to Solana direction).
3. **EVM side (DAO MS as `bridge_admin`).** Declare `routes.solana` on the chain with both limits and the token-only `periphery` block (`gasLimit: 0`, `svmReceiver: bytes32(0)`), after the decimals check of "Adding a new chain" on the Solana mint and pool, add `solana` to `olympus.config.CCIPCrossChainBridge.chains`, run `CCIPRouteReconcileBatch.reconcileRoutes` (it queues `addChain` on the local config timelock; the fee budget gate does not cover a lane toward an SVM destination and prints a note for it, as on mainnet), execute the action after the delay with `executeReadyActions`, then `CCIPBridgeBatch.reconcileTrustedRemotes`.
4. **Order.** Queue the EVM action first (its delay is one day), have the Solana config applied, and execute the queued action right after it. The chain to Solana direction stays closed until the EVM route exists (the source pool rejects the selector, so nothing burns); a send from Solana in the gap parks in `FAILURE` on the chain until the route is added, recovered by manual execution as in the stranded-message tails above. Keep the gap short, and confirm afterwards that `reconcileRoutes` and `reconcileTrustedRemotes` propose nothing.

## Configuration after the handover

The batches below run against any chain that carries the triad: `--chain mainnet` after the OCG proposal, `--chain <CHAIN>` on a burn/mint chain once its rollout has finalized. The authority differs only in who holds `admin`: the OCG timelock on mainnet, the local DAO MS elsewhere.

### Routes and rate limits (DAO MS, through the timelock)

```bash
./shell/safeBatchV2.sh --contract CCIPRouteReconcileBatch --function reconcileRoutes --multisig true --account < cast account > --chain mainnet --broadcast false
```

The reconciler compares every route of `olympus.config.CCIP.routes` with the pool field by field (existence, remote token, the set of accepted remote pools, both rate limits) and queues the minimal set of typed actions: `queueAddChain` for a missing route, `queueSetRemoteToken`, `queueAddRemotePool` / `queueRemoveRemotePool`, `queueSetChainRateLimits`, and `queueRemoveChain` only for a route declared with `enabled: false`. It prints the live state, the desired state and the plan. Before queueing it reads `pendingActionId` for every domain it touches: an action that already carries the same change is left alone; an action that holds the domain with another intent or has expired is cancelled, and a run that cancels anything holds the cancellations only and queues nothing. Execution is permissionless, so the holder may execute between the planning and the landing of the batch, and a replacement queued alongside would have been built against a state that no longer holds; the run lists the replacements and they are queued by the next run, once the cancellations have landed. A cancellation whose action executed in between fails the whole cancellation batch, and the next run plans from the resulting state. Each change is its own action, so a queued action that turned stale does not block the execution of the others; the reconcile run itself fails closed as a whole on the first invalid desired route. The timelock admits one unresolved action per domain, so a route that needs several remote-pool changes, or a remote token change together with other changes, converges over several runs; the reconciler says what it deferred.

A remote pool change and a rate limit change of one route are queued as one ordered `queueBatch` action, the pool change first and `setChainRateLimits` second, so that the limits cannot be restored while a remote pool that is to go is still accepted; when the route needs several remote pool changes, the limit change waits and rides in the batch that queues the last of them. A limit-only change stays a single action. A remote pool change planned on its own, because the limits of its route wait for a later remote pool change or are skipped as contained, cancels a pending rate limit action of the route (in a cancel-only run, as above), so that the limits cannot return before the pool change; a queued batch that already carries the planned remote pool change together with the desired limits is left alone, with or without the flag below. The limits of a contained route (`isChainDisabled`) are not restored unless the route is named in the optional args file:

```bash
./shell/safeBatchV2.sh --contract CCIPRouteReconcileBatch --function reconcileRoutes --multisig true --account < cast account > --chain mainnet --broadcast false --args src/scripts/ops/batches/args/CCIPRouteReconcileBatch_reconcileRoutes_restoreContained.json
```

The file carries `{"functions": [{"name": "reconcileRoutes", "args": {"restoreContained": ["solana"]}}]}`; the `_mainnet` variant names the mainnet route of a burn/mint chain. Without the list a contained route is printed under "Contained routes: limit restore skipped" and nothing is queued for its limits, so an operator reconciling another route does not sign away a containment; the remote pool and remote token changes of a contained route are planned regardless, since containment is about the limits only. A name that is not a route declared with `enabled: true` fails the run.

The plan describes the pool state only, and so does the line "No change needed: the pool matches env.json" (or "No change queued: the pool matches env.json apart from the contained routes listed above" when the restore of a contained route was skipped). After the plan the run lists every unresolved queued action with its proposer, window, status and sub-actions, marked as cancelled by this run, as part of this plan (an action that carries a planned change and is left alone), or as not in this plan, where a `removeChain` of a route declared enabled, an `addChain` of a route not declared or declared disabled, and a payload that differs from the desired values of its route (remote token, rate limits, a remote pool that `env.json` does not declare or declares) are marked as conflicts. An action outside the plan executes once ready unless it is cancelled with `cancelQueuedAction` below; a pending action is treated as carrying a planned change only when its sub-actions are exactly the planned ones, so a batch whose other sub-action is no longer desired is cancelled rather than retained.

Once the delay has elapsed, anyone can execute:

```bash
./shell/safeBatchV2.sh --contract CCIPRouteReconcileBatch --function executeReadyActions --account < cast account > --chain mainnet --broadcast false
```

This runs from the cast account (the EOA path, no multisig); flip `--broadcast` to `true` to send. Readiness and expiry are evaluated when the script runs, so run it once the delay has elapsed rather than ahead of time. It logs every action it considers (id, proposer, window, status, the config function and chain selector of each sub-action), dry-runs every ready action in isolation and reports the ones that would revert (stale after a direct `admin` change or a containment, disabled policy, lost pool ownership) instead of including them. Without args every unresolved action is considered; an optional args file restricts the run to listed ids (`--args src/scripts/ops/batches/args/CCIPRouteReconcileBatch_executeReadyActions.json` carries `{"functions": [{"name": "executeReadyActions", "args": {"actionIds": [1]}}]}`), and a listed id that does not exist, is resolved, is not ready, has expired or would revert is reported and left out. The included executions share one transaction: from a multisig owner with more than one of them, the Safe multisend is atomic and one reverting execution (an action that expired or turned stale after the proposal) fails all of them, which the run says when it applies; list the ids to keep an urgent execution apart. A stale or expired action keeps its keys until it is cancelled. An action that has not expired, whether still delayed or inside its execution window, is cancelled by its proposer (the DAO MS), `admin` or `emergency`; an expired action by any account, so the cancellation batch accepts any owner for it:

```bash
./shell/safeBatchV2.sh --contract CCIPRouteReconcileBatch --function cancelQueuedAction --multisig true --account < cast account > --chain mainnet --broadcast false --args src/scripts/ops/batches/args/CCIPRouteReconcileBatch_cancelQueuedAction.json
```

(`cancelQueuedActionEmergency` is the same with the Emergency MS as owner.) Running `reconcileRoutes` again after a cancellation re-queues whatever is still missing.

### Direct admin changes

The `admin` role (OCG) can call the route functions of the config policy directly in a proposal. Doing so invalidates the state hash of any queued action on the same domain, which then reverts with `ConfigStateChanged` and keeps its keys: cancel it and run the reconciler again. The same applies after a containment. A direct `setRemoteToken` invalidates every queued action of that route, not only those of its identity domain: the remote token is part of the rate limits and remote pools hashes as well, so a queued `setChainRateLimits`, `addRemotePool` or `removeRemotePool` of the route reverts afterwards too.

### Periphery (DAO MS)

`src/scripts/ops/batches/CCIPBridgeBatch.sol` is a declarative reconciler:

```bash
./shell/safeBatchV2.sh --contract CCIPBridgeBatch --function reconcileTrustedRemotes --multisig true --account < cast account > --chain <CHAIN> --broadcast false
```

It compares the trusted remote and the gas limit of every declared `periphery` block independently (a matching remote does not mask a stale gas limit), adds only the differing fields, unsets a remote only for a route or `periphery` block declared with `enabled: false`, fails closed on a live trusted remote whose route has no `periphery` block, and proposes nothing on a converged state. `enable`, `disable` and `transferOwnership` (to the DAO MS) are the remaining entry points, each conditional and gated on the periphery owner. Disabling the periphery does not stop pool transfers.

### Adding a new chain

Declare the route under `olympus.config.CCIP.routes.<remoteChain>` with both limits (and a `periphery` block if the periphery should trust the chain), make sure the remote chain's OHM and pool addresses are in `env.json`, and run `reconcileRoutes` and `reconcileTrustedRemotes`; configure the destination side before the source side, and have the lane's OHM fee budget set first when the destination is a burn/mint chain: `reconcileRoutes` reads it on this chain's live fee contracts before it queues the `addChain` and fails closed, naming the lane, without an enabled OHM entry of at least 175000 on an enabled destination (`checkReadiness` reads the same lanes; an SVM destination gets the note instead of the gate). The deployment of the remote chain's own pool, config policy and timelock is the non-Ethereum rollout above. The Solana pool is an Anchor program whose state Foundry cannot read or write; its configuration is applied by the Solana pool owner and checked by hand against the same `env.json` entries (see "Adding the Solana routes of the burn/mint chains").

Before a route or a remote pool is approved, check that the remote OHM representation has nine decimals (every representation in scope does, the Solana mint included) and that the remote pool encodes those nine decimals in the messages it sends, or sends no decimal metadata, which the local pool converts as its own nine: an EVM pool from 1.5.1 on encodes `getTokenDecimals()` in every message it sends (the vendored 1.6 `lockOrBurn` does so, and Chainlink dates the decimal support to pool 1.5.1), which covers both deployed pool types, the burn/mint pools and the mainnet `LockReleaseTokenPool 1.5.1` (it answers nine, read 2026-10-13); the Solana pool's encoding is read by hand like the rest of its configuration. The inbound bucket of the containment configuration `{capacity: 2, rate: 1}` is charged in the units of the source pool before the pool converts the amount to local units, so a source pool encoding `d < 9` decimals would pass up to `2 / 10^d` OHM per full bucket through a contained route, two OHM at zero decimals; neither the config policy nor the reconciler reads remote decimals. Repeat the check whenever a remote pool is added or replaced, or its implementation changes.

## Emergency

Disabling the config policy, the timelock or the periphery does not stop transfers: the pool keeps processing messages until a route is contained. Containing a route does not stop the config timelock either: `executeQueuedAction` is permissionless and requires that both policies are enabled and that the timelock is still the config operator, none of which containment changes, so a queued action that matures still executes, and a queued `addChain` opens a route that the containment never wrote, with the remote pools and the limits it carries. Use the right lever:

- **Full halt**, the first lever of an incident: contain every route and disable the timelock and the config policy in one batch, so that no transfer passes and no queued action, matured or not, executes. Emergency MS:

    ```bash
    ./shell/safeBatchV2.sh --contract CCIPTokenPoolConfigBatch --function haltAllEmergencyMS --multisig true --account < cast account > --chain <CHAIN> --broadcast false
    ```

    The gate is `emergency` or `admin`, the gate of `disable()`: on mainnet the Emergency MS or an OCG proposal, on a burn/mint chain also the DAO MS as the local `admin` through `--function haltAll`. A route already contained and a policy already disabled are skipped. The queued actions are kept and may expire while the policies are disabled; the run lists the unresolved ones. See Recovery below for the way back.
- Contain one route (writes `{isEnabled: true, capacity: 2, rate: 1}` to both buckets, so every real transfer in nine-decimal OHM units fails immediately; the inbound bucket is charged in the units of the source pool, which is why a remote pool is approved with its decimals checked, see "Adding a new chain"; not gated on the config policy being enabled). The `emergency`, `admin`, `bridge_admin` and `bridge_rate_limiter` roles can all call it, so either multisig acts on its own. The run lists the unresolved queued actions of the timelock, which the containment does not stop: use the full halt, or cancel them (`cancelQueuedAction`, `cancelQueuedActionEmergency`). Emergency MS:

    ```bash
    ./shell/safeBatchV2.sh --contract CCIPTokenPoolConfigBatch --function disableChainEmergencyMS --multisig true --account < cast account > --chain <CHAIN> --broadcast false --args src/scripts/ops/batches/args/CCIPTokenPoolConfigBatch_disableChain.json
    ```

    DAO MS as `bridge_admin`: the same batch without the `EmergencyMS` suffix (`--function disableChain`), which reads the args entry of that name. The `remoteChain` argument names the route to contain, so the args file is chain specific: the unsuffixed file names the Solana route (live on mainnet; on a burn/mint chain once its Solana route has been added), and `CCIPTokenPoolConfigBatch_disableChain_mainnet.json` names the mainnet route, which only a burn/mint chain has.

- Contain every route (same roles, no args file): `--function disableAllChains` from the DAO MS, `--function disableAllChainsEmergencyMS` from the Emergency MS. The queued actions are listed and left executable, as above.
- Containment stays one way whoever calls it: restoring the approved limits needs `setChainRateLimits`, which only the config timelock (after its delay), `admin` or a `bridge_rate_limiter` holder can reach. The reconciler does not lift a containment on its own: it skips the limits of a contained route unless the route is named in its `restoreContained` args. See Recovery below.
- Freeze the control plane: `--function disablePolicies` (DAO MS) or `--function disablePoliciesEmergencyMS` (Emergency MS) disables the timelock and the config policy, which stops queueing and execution but not transfers; containment stays available. Both owners need `emergency` or `admin`, the gate of `disable()`: the DAO MS variant serves the burn/mint chains, where the local DAO MS holds `admin`, while on mainnet the freeze is the Emergency MS variant or an OCG proposal.
- Stop the periphery (DAO MS): `./shell/safeBatchV2.sh --contract CCIPBridgeBatch --function disable --multisig true --account < cast account > --chain <CHAIN> --broadcast false` (messages received while disabled are marked failed and can be retried).
- Withdraw the pool liquidity (OCG proposal): `withdrawLiquidity` is gated on the rebalancer, which is the OCG timelock after the handover; the `CCIPTokenPoolBatch.sol` withdrawal entry points only work while the batch owner is the rebalancer.

On a fork, run the Emergency MS entry points with `--fork true --owner emergency`.

### Recovery

After a full halt the three steps below run in order: the cancellations first (the queued actions are still held while the policies are disabled, and an action whose window closed meanwhile has expired and must be cancelled by any account and queued again), then the re-enable, then the limit restore with every contained route named in `restoreContained`. After a containment alone, step 1 does not apply: cancel what must not survive (step 0) and restore the limits (step 2).

0. Cancel the queued actions that must not survive the incident: `CCIPRouteReconcileBatch --function cancelQueuedAction` from the DAO MS as their proposer, or `cancelQueuedActionEmergency` from the Emergency MS, one action per run; the halt and the containment runs list them. Cancellation stays available while the policies are disabled.
1. Re-enable the policies (DAO MS as `bridge_admin`, within the 3-day grace window that starts at the disable): `CCIPTokenPoolConfigBatch --function reEnable`. After the window, only the `admin` `enable` path (an OCG proposal on mainnet, the local DAO MS elsewhere) restores them. Re-enabling restores only the lifecycle flag. The batch refuses to plan, and its validation fails, unless both policies are active in the Kernel and the timelock is the config operator of the config policy, since queueing and execution need both beyond the flags: a deactivated policy is activated through `Kernel.executeAction(ActivatePolicy)` from the Kernel executor (the DAO MS), and a lost operator binding is restored with `setConfigOperator(timelock)` under `admin`, which needs the config policy enabled (an OCG proposal on mainnet that enables and rebinds, the local DAO MS on a burn/mint chain). The re-enable path covers the config policy and the timelock only: the deployed `CCIPBurnMintTokenPool` has no `reEnable`, so a disabled pool policy is restored by the local `admin` through `enable` at any time.
2. Restore the approved limits declaratively: `reconcileRoutes` queues `setChainRateLimits` from `env.json` for every contained route named in the `restoreContained` list of its args file (`src/scripts/ops/batches/args/CCIPRouteReconcileBatch_reconcileRoutes_restoreContained.json` names the Solana route, the `_mainnet` file the mainnet route of a burn/mint chain; after a halt the list names every route of the chain); a run without the list leaves the containment in place and lists the route as contained. When the recovery also removes a remote pool of the route, the removal and the restore go out as one action, the removal first, so the limits return only once the pool is gone; a removal declared after a restore was queued on its own cancels that restore on the next run, and a run that names the route queues the removal and the restore as one action. Execute after the delay with `executeReadyActions`. Restoring the configuration does not refill the bucket: it resumes from 2 units and refills at the configured rate. Any action that was queued before the containment is stale and must be cancelled first. The exception is a queued restore itself: containing the route again writes the same contained values, so the restore's state hash still matches and it will execute after its delay and lift the new containment; when re-containing during a pending restore, cancel the restore as well (`cancelQueuedAction` from the DAO MS as its proposer, or `cancelQueuedActionEmergency`).
3. Messages that tripped a contained inbound bucket are in the `FAILURE` state on this chain and are never retried by Chainlink (the 1.6 DON acts only on `UNTOUCHED`, the 2.0.0 executor marks its job done on a `FAILURE`); they need a permissionless manual execution once the limits are restored: `manuallyExecute` on the 1.5 and 1.6 lanes, a re-submitted `execute` on the 2.0.0 lanes. On the 1.6 lanes the commit root never expires; on the 2.0.0 lanes the execution state is keyed by message id and the CCV attestations are what a re-submission needs.

## Rehearsal on an Anvil fork

`shell/ccip/anvil-deployment/run-ethereum.sh` runs the whole mainnet sequence on a fork: deployment (the two policies and the checker), Phase B and its empty re-run, the pool funding, the negative fee-budget checks and the fee mock, the readiness report, the OCG proposal (the checker call first, then the handover and the five route actions) replayed from the timelock, the pool and periphery reconcilers on the converged state, a full queue / wait / execute cycle through the timelock, a containment by the DAO MS with an empty Emergency MS re-run, its declarative recovery, the full halt from the Emergency MS (refused from the DAO MS) with the grace-window `reEnable` and the restore of every route through the timelock, and the final authority state. `shell/ccip/anvil-deployment/run-l2.sh --chain <CHAIN>` rehearses one burn/mint chain end to end (registry handover, deploy, ownership handovers, fee mock with negative checks, setup, finalize, periphery, a containment of the mainnet route from the DAO MS with its declarative recovery through the local timelock, the control-plane freeze from the DAO MS as the local `admin` with its grace-window `reEnable`, and the full halt from the DAO MS with the same `reEnable` and the restore of every route); after the rollout steps it adds the chain's Solana route the way an operator does (the route declared in `env.json`, `reconcileRoutes` queueing `addChain` on the local timelock, the delay, `executeReadyActions`, `reconcileTrustedRemotes` for the SVM trusted remote) and asserts the route state. The Solana side of the pair is not rehearsed. The harness takes `--chain robinhood` and injects placeholder pools and peripheries for all five burn/mint chains. See `shell/ccip/anvil-deployment/README.md`.

## Bridging

For EVM -> EVM, use `./shell/bridge_ccip_to_evm.sh`.

For EVM -> SVM, use `./shell/bridge_ccip_to_svm.sh`. The recipient must already hold an OHM associated token account on Solana: the Solana off-ramp and the pool both read the recipient's associated token account and neither creates it, so a delivery to a wallet without one cannot execute until the account is created.

For SVM -> EVM, follow the [SVM tutorial](https://docs.chain.link/ccip/tutorials/svm/source).

## Bootstrap and legacy entry points

`src/scripts/ops/batches/CCIPTokenPoolBatch.sol` holds the entry points that act directly on the pool from its owner (`install`, `configureRemoteChainEVM`, `configureRemoteChainSVM`, `configureAllRemoteChains`, `setRateLimits`, `emergencyShutdown`, `emergencyShutdownAll`), on the registry from the OHM administrator (`acceptAdminRole`, `setPool`, `transferTokenPoolAdminRoleToDaoMS`), on the pool ownership (`transferTokenPoolOwnershipToDaoMS`, `acceptTokenPoolOwnership`) and on the liquidity from the rebalancer (`withdrawLiquidity`, `withdrawAllLiquidity`). They serve the bootstrap of a new chain before its config policy takes the pool over, and testnets. Each of them checks that the batch owner holds the authority it needs and reverts with the replacement path otherwise. `configureRemoteChainEVM`, `configureRemoteChainSVM` and `configureAllRemoteChains` replace an existing route in one `applyChainUpdates` call, which the pool performs as a removal followed by an addition in one transaction, so a run from an EOA, where every batch entry is its own transaction, cannot leave the route removed; the replacement resets both limiters to the disabled bootstrap default, as the addition of a new route does. After `emergencyShutdown` or `emergencyShutdownAll` the approved limits are restored with `setRateLimits` while the pool has a direct owner, and after the handover through `CCIPRouteReconcileBatch.reconcileRoutes` with the route named in `restoreContained` (see Recovery), never through the configure entry points.
