<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Deprecated source

This directory preserves retired contracts, deployment tools, proposals, and tests. Its paths
mirror the active source tree. Routine Foundry builds, tests, gas snapshots, coverage, size
checks, and formatters exclude this directory. Archived code can import shared active code.
Keep imports from active code to this directory out of the build.

| Group | Status |
| --- | --- |
| VOTES, INSTR, Parthenon and VohmVault | The proposed governance stack never went into production. Governor Bravo and DLGTE remain active. |
| BondManager and LegacyBurner | Retired policies. The current Burner and V1 migration remain active. |
| Operator, RANGE and BondCallback | RBS is disabled. The policy addresses in `src/scripts/env.json` identify the deployed contracts for any remaining administration. |
| Lido and LUSD Boosted Liquidity vaults and BLREG | Retired vaults with a withdrawal path for remaining positions. |
| LayerZero V1 and V2 | CCIP replaced V1, and OIP-198 superseded the V2 rollout. The [CCIP runbook](../../documentation/bridge/ccip/RUNBOOK.md) describes the active bridge. |
| DeployV2 | Historical deployment entry point. See the [active deployment guide](../scripts/DEPLOY.md) for V3 and the L2 deployer. |

Keep deployment addresses in `src/scripts/env.json` and historical receipts in `deployments/`
and `broadcast/`. Use the original deployment revision and compiler settings for bytecode
verification. Moving a source file changes its compiler metadata path. These source moves do
not change on-chain permissions, tasks, balances, or user positions.

## Boosted Liquidity withdrawals

See the [Olympus withdrawal instructions](https://docs.olympusdao.finance/main/legacy/boosted-liq-vaults).
The Lido and LUSD vaults both expose `emergencyWithdraw(lpAmount, minTokenAmounts)` to the owner
of an individual vault while its manager is inactive. The vault returns wstETH or LUSD to the
owner and sends the OHM leg to the manager. Use the owner's vault address. The manager and
implementation addresses are recorded in the mainnet section of `src/scripts/env.json`.

## Legacy tests

Run a specific archived suite from the repository root. For example:

```bash
pnpm run test:deprecated --match-contract '^BLVaultLidoTest$'
```

See the [test notes](test/README.md) for fork requirements and known historical failures.
