<!-- SPDX-FileCopyrightText: Olympus Association -->
<!-- SPDX-License-Identifier: Unlicense -->

# Olympus V3

Olympus V3, aka Bophades, is the latest iteration of the Olympus protocol. It is a foundation for the future of the protocol, utilizing the [Default Framework](https://github.com/fullyallocated/Default) to allow extensibility at the base layer via fully onchain governance mechanisms.

The development tools are listed in `mise.toml`:

- Node.js 24.22.1
- pnpm 11.28.10
- Foundry 1.10.0 (`forge`, `cast`, and `anvil`)
- jq 1.8.2 for shell scripts and permission generation
- Python 3.13.18 for the bridge supply helper
- shfmt 3.14.1 for shell formatting
- SCC 4.1.0 for [scoped nSLOC reports](documentation/METRICS.md)

With [mise](https://mise.jdx.dev/), run `mise trust` and `mise install` from the repository root.
Use `mise exec --` before a command when your shell does not activate mise.

Run `pnpm skill:validate <skill-directory>` to validate a skill's frontmatter and scaffold
placeholders. Run `pnpm test:skills` to test the Node.js validator. Its YAML parser is a pinned
development dependency, so skill validation does not require Python packages.

Run `pnpm install` to install all dependencies.

## Compilers

| Local task | Commands | Profile and compiler |
| --- | --- | --- |
| Build, lint, and ordinary tests | `pnpm build`, `forge build`, `pnpm run lint:check`, `pnpm test`, and the unit, invariant, fork, proposal, and cross-chain test commands | `default`, Solar 0.3.1 |
| Run deprecated tests | `pnpm run test:deprecated` | `default`, Solar 0.3.1 |
| Reproduce a result with the release compiler | `FOUNDRY_PROFILE=deploy forge test …` | `deploy`, Solc 0.8.36 |
| Deploy and verify contracts | Deployment wrappers. Set `FOUNDRY_PROFILE=deploy` when using Forge directly to produce deployment bytecode or verify contracts. | `deploy`, Solc 0.8.36 |
| Prepare, simulate, or send calls through a Safe | Safe wrappers | `multisig`, inherits Solar 0.3.1 from `default` |
| Check production bytecode sizes | `pnpm run size` | `deploy`, Solc 0.8.36 |
| Record canonical gas snapshots | `pnpm run test:gas` or `pnpm run test:gas:sharded` | `deploy`, Solc 0.8.36 |
| Generate coverage and `lcov.info` | `pnpm run test:coverage` | `coverage`, inherits Solar 0.3.1 from `default` |

| CI check | Profile and compiler |
| --- | --- |
| Build, lint, permissions, unit, invariant, fork, proposal, and cross-chain tests | `default`, Solar 0.3.1 |
| Production size | `deploy`, Solc 0.8.36 |
| Gas tests and snapshots | `deploy`, Solc 0.8.36 |

See [Compiler and CI assumptions](documentation/COMPILERS.md) for settings, cache boundaries,
and the rules for recording gas snapshots.

Run `pnpm format` to format files, or `pnpm format:check` to check them.
Biome formats JSON, YAML, and JavaScript; Taplo formats TOML; shfmt formats shell scripts.
File exclusions are configured in `biome.json`, `.taplo.toml`, and `.editorconfig`.
Biome and Taplo are installed through pnpm. CI installs the pinned shfmt executable.
Prettier still formats Solidity and any HTML files outside the generated report exclusions.
The existing `pnpm prettier` commands remain aliases for the formatting commands.

`pnpm lint` and `pnpm lint:check` run Forge lint at all levels, including informational,
gas, and code-size notes. Forge lint diagnostics are nonblocking.

Configure foundry settings in foundry.toml.

## SRC Directory Structure

```ml
├─ external - "External contracts needed for core functionality"
├─ interfaces - "Standard interfaces"
├─ libraries - "Libraries"
├─ modules - "Default framework modules"
│  ├─ AUTHR
│  ├─ INSTR
│  ├─ MINTR
│  ├─ PRICE
│  ├─ RANGE
│  ├─ TRSRY
│  ├─ BLREG
├─ policies - "Default framework policies"
├─ test - "General test utilities and mocks/larps"
```

## Deployments

Up-to-date addresses of all the deployments can be found in:

- the olymsig repos: [mainnet](https://github.com/OlympusDAO/olymsig) and [testnet](https://github.com/OlympusDAO/olymsig-testnet)
- [the official docs](https://docs.olympusdao.finance/main/contracts/addresses)

### Privileged Testnet Accounts (Multi-sigs)

- Executor - 0x84C0C005cF574D0e5C602EA7b366aE9c707381E0
- Guardian - 0x84C0C005cF574D0e5C602EA7b366aE9c707381E0
- Policy - 0x3dC18017cf8d8F4219dB7A8B93315fEC2d15B8a7
- Emergency - 0x3dC18017cf8d8F4219dB7A8B93315fEC2d15B8a7

## Setup

Add `FORK_TEST_RPC_URL` to the .env file in order to run fork tests

Copy `.env.example` to `.env` and set the variables required by the scripts you run. Use `--env .env` to load it in deployment scripts. L2 scripts also load `.env` automatically and select the chain with `--chain <rpc-alias>`.

## Deployment

See [DEPLOY.md](src/scripts/DEPLOY.md) and [DEPLOY_L2.md](src/scripts/DEPLOY_L2.md) for more detailed steps.

## Licensing

See [LICENSING.md](LICENSING.md) for the repository policy and file-level licensing boundaries.

## Boosted Liquidity Vault Setup

- Deploy any dependencies (if on testnet)
- Deploy BLV contracts
- Activate BLV contracts with the BLV registry (using an olymsig script)

## Cooler V2

- Deploy the `cooler_v2.json` sequence
- Set the deployed addresses in `src/scripts/env.json`
- Run the governance proposal to activate the Cooler V2 contracts. This should also set the treasury borrower.
- Deploy the `cooler_v2_periphery.json` sequence
