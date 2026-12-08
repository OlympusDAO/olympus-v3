<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Burner Loans launch runbook

Use the approved [launch parameters](./burner_loans_launch_parameters.md). Commands simulate unless
`--broadcast true` is added after review. Use the configured `.env` and the mise-selected tools.

## 1. Deploy the components

The latest shared custody deployment is `olympus.policies.DepositManager` (v1.1). Preserve the
existing manager as `DepositManagerv1_0` and reuse ReceiptTokenManager. Existing v1.0 facilities
and their positions remain bound to the old manager. Record each confirmed deployment in
`src/scripts/env.json` before deploying its dependants.

| Order | Sequence in `src/scripts/deploy/savedDeployments/` | Deploys |
| --- | --- | --- |
| 1 | `backing_oracle.json` | BackingOracle and its configuration timelock |
| 2 | `deposit_manager_v1_1.json` | Shared DepositManager v1.1, then its exact-manager configuration queue |
| 3 | `price_cache.json` | USD PriceCache, 18 decimals |
| 4 | `revenue_distributor.json` | Distributor, configuration timelock and Heart task |
| 5 | `burner_loans.json` | FLOAN, lending contracts, timelocks, tasks, Auth, Lens and Activator |

```bash
./shell/deployV3.sh --sequence src/scripts/deploy/savedDeployments/backing_oracle.json --chain mainnet --account launch-deployer --env .env
```

Repeat for each sequence. Add `--broadcast true --verify true` only for the reviewed deployment.
The wrapper selects the `deploy` Foundry profile. Deployment does not activate or enable policies.
Auth deploys immediately after Core and is permanently bound to it and the trusted Kernel.
It is periphery, so it needs no Kernel policy activation, role or independent enable call.
Lens also has no Kernel lifecycle: `deployBurnerLoansLens` binds it to Core, and LiquidatorTask
receives that Lens in its constructor. Activator verifies both links at deployment and launch.
OCG selects Auth on Core before enabling Core.
Oracle factories are not required: PriceCache reads PRICE directly.

Deploy Composites separately after the [OCG launch](#deploy-and-enable-composites).

## 2. Prepare Kernel membership

Use `KernelBatch` with the actual Kernel executor. If the executor is the OCG timelock, submit
these Kernel actions through governance. Create a reviewed args file, for example
`path/to/reviewed-kernel.json`, with ordered keys from the selected chain in `src/scripts/env.json`:

```json
{
  "functions": [
    {
      "name": "sendActions",
      "args": {
        "actions": [
          {"action": "installModule", "target": "olympus.modules.OlympusFixedTermLoan"},
          {"action": "activatePolicy", "target": "olympus.policies.BackingOracle"},
          {"action": "activatePolicy", "target": "olympus.policies.BackingOracleConfigTimelock"},
          {"action": "activatePolicy", "target": "olympus.policies.DepositManager"},
          {"action": "activatePolicy", "target": "olympus.policies.DepositManagerConfigTimelock"},
          {"action": "activatePolicy", "target": "olympus.policies.RevenueDistributor"},
          {"action": "activatePolicy", "target": "olympus.policies.RevenueDistributorConfigTimelock"},
          {"action": "activatePolicy", "target": "olympus.policies.RevenueDistributorTask"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansInventory"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansPayout"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansRisk"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansCore"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansConfig"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansCollateral"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansDebt"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansLiquidate"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansConfigTimelock"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansRiskConfigTimelock"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansPayoutConfigTimelock"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansInventoryConfigTimelock"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansLiquidatorTask"},
          {"action": "activatePolicy", "target": "olympus.policies.BurnerLoansYieldClaimerTask"},
          {"action": "activatePolicy", "target": "olympus.policies.PriceCache"}
        ]
      }
    }
  ]
}
```

Every listed target is queued. Omit modules already installed and policies already active after
checking their addresses and state; duplicate or invalid operations fail Kernel simulation.
Use `upgradeModule` for reviewed module replacements and `deactivatePolicy` for policy removal.
The Kernel has no module-removal action.

For a Safe that is the current Kernel executor:

```bash
./shell/safeBatchV2.sh --contract KernelBatch --function sendActions --chain mainnet --multisig true --ledger 5 --env .env --args path/to/reviewed-kernel.json
```

The batch installs the module before activating the policies. Review simulations including
heartbeat validation, then add `--broadcast true` to submit the approved Safe proposals.

Keep all new launch policies, including BackingOracle and its queue, active but never enabled.
The OCG activator selects the backing queue, initializes the oracle to **$11.99 per OHM**
(`11_990_000_000_000_000_000`, 18 decimals), then enables the queue in the same transaction.
The DAO multisig has no ADMIN authority to call `enable` or `setConfigOperator`.
The proposal grants DAO `backing_admin` for delayed updates and grace-period recovery.
Heart must be active and enabled. PRICE must already support OHM, USDe and sUSDe.
Heart must already hold `heart`; proposal construction rejects a missing role rather than adding
a redundant grant. With every other permanent launch role absent, the action list has exactly 15
actions, including the new DAO `deposit_manager_admin` grant and final helper ADMIN revocation.

### Timelock wiring checklist

All seven queues are policies activated in the Kernel. Their immutable target and the target's
`configOperator` must agree. The activator selects and enables all seven queues during OCG.

| Queue | Target | Deployment sequence | Kernel setup batch | Binding and enablement |
| --- | --- | --- | --- | --- |
| BurnerLoansConfigTimelock | BurnerLoansConfig | `burner_loans.json` | KernelBatch.sendActions | Activator |
| BurnerLoansRiskConfigTimelock | BurnerLoansRisk | `burner_loans.json` | KernelBatch.sendActions | Activator |
| BurnerLoansPayoutConfigTimelock | BurnerLoansPayout | `burner_loans.json` | KernelBatch.sendActions | Activator |
| BurnerLoansInventoryConfigTimelock | BurnerLoansInventory | `burner_loans.json` | KernelBatch.sendActions | Activator |
| RevenueDistributorConfigTimelock | RevenueDistributor | `revenue_distributor.json` | KernelBatch.sendActions | Activator |
| DepositManagerConfigTimelock | DepositManager v1.1 | `deposit_manager_v1_1.json` | KernelBatch.sendActions | Enable manager, select queue as ADMIN, then enable queue |
| BackingOracleConfigTimelock | BackingOracle | `backing_oracle.json` | KernelBatch.sendActions | Activator |

OCG grants the DAO multisig `burner_loans_admin`, `backing_admin`,
`revenue_distributor_admin`, `deposit_manager_admin` and `burner_loans_inventory_provider`. The first four authorize
configuration queues and recovery; the provider role authorizes supplying/withdrawing OHM.
The DAO does not receive general `admin`; the activator's temporary `admin` is revoked before
proposal execution completes.

## 3. Review and execute OCG

Replace the zero-address entries for the new contracts in `src/proposals/addresses.json` with
reviewed deployment addresses. `olympus-policy-deposit-manager` is the new v1.1 manager;
`olympus-policy-deposit-manager-1_0` remains the old one. Check the activator's constructor
arguments against the deployment log and proposal addresses.

Verify that PRICE still approves OHM, USDe and sUSDe, that all three return live prices,
and that OHM's feed array retains the OHM/sUSDe TWAP. These prerequisites were confirmed at
mainnet block 26,583,149. The activator requires the three approvals but makes no PRICE
configuration changes. The Chainlink and RedStone USDe/USD feeds must be no older than one day;
the API3 reader must be no older than 25 hours. The strict deviation strategy averages at
least two valid prices after excluding 1% deviations; see the [asset configuration](./price.md#assets).
sUSDe is the custody vault. Borrowers receive underlying USDe on withdrawal. Verify that sUSDe
still reports zero cooldown before executing the launch:

```bash
cast call --rpc-url mainnet 0x9D39A5DE30e57443BfF2A8307A4256c8797A3497 'cooldownDuration()(uint24)'
```

Rehearse the proposal and initial-configuration happy paths:

```bash
FOUNDRY_PROFILE=deploy FOUNDRY_SRC=src/test/proposals/BurnerLoansProposal.t.sol FOUNDRY_TEST=src/test/proposals/BurnerLoansProposal forge test --match-contract 'BurnerLoans(Proposal|Lifecycle|UsdeWithdrawal|PriceCacher|HeartOrder)ForkTest' -vv
```

Review the actual deployed-address proposal inputs:

```bash
FOUNDRY_PROFILE=deploy ./src/scripts/proposals/printInputs.sh --file src/proposals/BurnerLoansProposal.sol --contract BurnerLoansProposalScript --chain mainnet --env .env
```

The proposal grants custody, settlement and automation roles, delegates DAO operational roles,
grants temporary activator ADMIN, executes the fixed launch and revokes activator ADMIN.
The activator initializes BackingOracle and its queue, preserves existing PRICE configuration, sets Auth
and service bindings, configures USDe/sUSDe custody and the lending market, and enables the
configuration timelocks, revenue routes and Heart tasks. Confirm the
resulting action list fits the Governor's 15-action limit and confirm the proposal identifier before submission.

```bash
./src/scripts/proposals/submitProposal.sh --file src/proposals/BurnerLoansProposal.sol --contract BurnerLoansProposalScript --account governance-proposer --chain mainnet --env .env
```

Add `--broadcast true` after approval. Complete voting, queueing and execution through OCG.

The recipient is intentionally unset: USDe and sUSDe each launch with zero
repurchase BPS and empty routes, so every new receipt goes to Treasury. YRF V2 is not deployed.
Its future OCG must select the deployed, active, enabled `IYieldRepurchaseRecipient` implementation
through ADMIN before any nonzero repurchase allocation. The legacy Heart YRF does not implement
this interface. No launch adapter or substitute recipient is deployed.

The Activator validates the fixed deployment bindings at construction and again at launch.
Check its runtime and complete constructor initcode against EIP-170/EIP-3860 with the unchanged
deploy profile.

## 4. Heart ordering

The mainnet fork at block **26,583,149** has the following six tasks. The three new tasks run
after ConvertibleDepositFacility, ReserveMigrator and ReserveWrapper, immediately before Operator:
liquidate defaults, collect yield, then distribute the resulting receipts. Existing task order and
custom selectors are retained. Re-read the live list before approving deployment.

The activator hard-codes the six reviewed mainnet identities and selectors shown below. It does
not accept a deployer-supplied baseline or adopt Heart's live list as its expectation. At execution,
before launch configuration or fixed-index insertions, it requires the full task list to match.
Missing, extra, preinserted, reordered or replaced tasks and changed selectors revert with
`BurnerLoansActivator_InvalidPrerequisite(heart)`. The entire OCG transaction, including role grants
and the one-use flag, rolls back. If the live baseline legitimately changes, review the revised launch
ordering and update the activator before deployment; do not bypass the check.

<!-- prettier-ignore -->
| Existing index | Launch index | Task | Address at the fork block | Call |
| --- | --- | --- | --- | --- |
| 0 | 0 | ConvertibleDepositFacility | `0xEBDe552D851DD6Dfd3D360C596D3F4aF6e5F9678` | `execute()` |
| 1 | 1 | ReserveMigrator | `0x986b99579BEc7B990331474b66CcDB94Fa2419F5` | `migrate()` (`0x8fd3ab80`) |
| 2 | 2 | ReserveWrapper | `0xcA6cd4F0a0033f8C20cF68d6dF277E7001a386f9` | `execute()` |
| - | 3 | BurnerLoansLiquidatorTask | New deployment | `execute()` |
| - | 4 | BurnerLoansYieldClaimerTask | New deployment | `execute()` |
| - | 5 | RevenueDistributorTask | New deployment | `execute()` |
| 3 | 6 | Operator | `0x6417F206a0a6628Da136C0Faa39026d0134D2b52` | `operate()` (`0x7159a618`) |
| 4 | 7 | YieldRepurchaseFacility | `0x271e35a8555a62F6bA76508E85dfD76D580B0692` | `endEpoch()` (`0x0b9663db`) |
| 5 | 8 | EmissionManager | `0xA61b846D5D8b757e3d541E0e4F80390E28f0B6Ff` | `execute()` |

Heart updates PRICE's moving average before periodic tasks. Operator continues to read that
PRICE target. Burner Loans refreshes its OHM/USDe cache pair during price-dependent
transactions; read-only previews fall back to PRICE. No separate price-cache periodic task is needed.

## 5. Confirm launch and operate

Confirm the approved USDe custody and market settings, the required Core action roles, the enabled
configuration timelocks, the recorded Heart order and revocation of the helper ADMIN role. Check
that USDS has no launch market or custody registration and that the LiquidatorTask only scans USDe.
The lifecycle fork suite covers deposit, borrow, extend, repay, withdraw, liquidate, provider funding
and automation. The withdrawal fork checks immediate USDe redemption at mainnet block 26,583,149.

### Deploy and enable Composites

After verifying the OCG launch, simulate the separate periphery deployment.

```bash
./shell/deployV3.sh --sequence src/scripts/deploy/savedDeployments/burner_loans_composites.json --chain mainnet --account launch-deployer --env .env
```

The adapter deploys first and binds to `external.uniswap.UniswapV3SwapRouter`, the Ethereum V3
SwapRouter that implements `ISwapRouter`.
[Uniswap Ethereum deployments](https://developers.uniswap.org/docs/protocols/v3/deployments/v3-ethereum-deployments)

Check that Composites binds to the launched Core, Collateral and Debt, the deployed adapter,
`external.maker.daiUsdsMigrator` and `external.maker.flash`. Confirm the constructor sets
`olympus.multisig.dao` as owner. After reviewing the simulation, deploy with
`--broadcast true --verify true` and record the confirmed addresses in `src/scripts/env.json` under
`olympus.periphery.BurnerLoansUniswapV3Adapter` and `olympus.periphery.BurnerLoansComposites`.
Deploy both as periphery. The DAO Safe owns the Composites lifecycle.

Composites starts disabled. Submit `enable(bytes)` from the DAO Safe to the reviewed Composites
address with `data = 0x` and zero ETH. Review the Safe simulation and confirm `owner()` is the
DAO Safe and `isEnabled()` is true after execution. Borrowers approve only the tokens they
explicitly fund and grant Composites scoped lending authority for the operations that require it.

The DAO Safe can pause Composites with `disable(0x)`, restore it with `enable(0x)`, and call
`rescue(token)` to recover the full ERC-20 balance held between executions. Use a direct DAO Safe
transaction to pause Composites. The generic `EnablerBatch.disableEmergency` selects the Emergency Safe for
role-controlled policies.

### Operate the lending policies

Use the [operations index](../src/scripts/ops/README.md#burner-loans-and-shared-services) for the
standalone batches. Create args files when needed. Queuing and execution are separate runs;
Use the actual `actionId` with `executeQueuedAction`, `cancelQueuedAction` from the DAO Safe
that queued the batch, or `cancelQueuedActionEmergency` from the Emergency MS. Pass
`--multisig true` for either Safe. Backing updates have
one-day notice and a seven-day execution window; lending/distributor/custody queues use one and three days.
Use `EnablerBatch.disableEmergency` and `EnablerBatch.reEnable` for reviewed target lists. For all fourteen
Burner Loans contracts, use these orders (names below omit the `BurnerLoans` prefix):

- Disable: YieldClaimerTask, LiquidatorTask, Debt, Collateral, Liquidate, InventoryConfigTimelock,
  PayoutConfigTimelock, RiskConfigTimelock, ConfigTimelock, Config, Core, Risk, Payout, Inventory.
- Re-enable: Inventory, Payout, Risk, Core, Config, Collateral, Debt, Liquidate, ConfigTimelock,
  RiskConfigTimelock, PayoutConfigTimelock, InventoryConfigTimelock, LiquidatorTask, YieldClaimerTask.

Supply the resolved deployment addresses in `targets`. Disable also takes matching empty hex
payloads in `data`; initial enable takes each target's required payload. Restore any unavailable
shared dependencies first. Shared custody, oracle, distributor, cache and Heart have separate roles
and can use the same generic batch with their respective authorized caller.

For a delayed custody-cap change, use `DepositManagerConfigTimelockBatch.sendActions` with a
`queueSetAssetDepositCap` action containing `asset` and `cap` in `args.actions`. The DAO proposes using `deposit_manager_admin`;
any caller executes the actual queued ID after the one-day delay. Generic `queueBatch` supports
the existing admitted cap/minimum/share/period/rescue settings; it cannot replace the controller.
The recorded proposer or Emergency can cancel while the queue and manager are paused or the
controller has been replaced. The queue must still be Kernel-active.
