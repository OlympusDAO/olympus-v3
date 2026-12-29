<!-- SPDX-FileCopyrightText: Contributors to Olympus -->
<!-- SPDX-License-Identifier: Unlicense -->

# Deployment Instructions - Mainnet

The deployment wrappers select the `deploy` profile (Solc 0.8.36, Prague, optimizer on at 400 runs).
Set `FOUNDRY_PROFILE=deploy` when invoking `forge script` or `forge create` directly to produce
deployment bytecode. Use the same profile for `forge verify-contract`.
Verify existing deployments from the original deployment revision so the source paths and
compiler settings match their bytecode metadata.

## Deployment

1. Add a handler to [DeployV3](deploy/DeployV3.s.sol) if the deployment needs a new contract type.
   A sequence entry named `LoanConsolidator` calls `deployLoanConsolidator()`.
2. Use an existing [deployment sequence](deploy/savedDeployments/) as a template. Each entry
   supplies the deployment name and any constructor arguments the handler reads.
3. Add external dependency addresses to `src/scripts/env.json` for the target chain.
4. Populate `.env` from `.env.example` with the variables for the RPC and verification providers.
5. Simulate the sequence with the deployment wrapper.

    ```bash
    shell/deployV3.sh --chain mainnet --account <account> --sequence src/scripts/deploy/savedDeployments/cooler_loan_consolidator.json
    ```

    Add `--broadcast true` to submit transactions and `--verify true` to verify the deployments.
    Use `--resume true` to resume an existing deployment and `--env <file>` for another environment file.
6. Review the deployment record and the addresses written to `src/scripts/env.json`. Use
   [olymsig](https://github.com/OlympusDAO/olymsig) to install the contracts.

The previous entry point and its retirement-era sequences are in the [source archive](../deprecated/README.md).

## Verification

`shell/deployV3.sh` and `shell/L2/deploy.sh` verify with **Etherscan, Sourcify and Blockscout** when `--verify true` is passed.
Set `ETHERSCAN_API_KEY` in the environment or deployment env file. The legacy `ETHERSCAN_KEY` name is also accepted.
Use `--verifier etherscan`, `--verifier sourcify`, or `--verifier blockscout` to select one provider.
The default is `all`; `--verifier both` selects only Etherscan and Sourcify.
Sourcify-only verification requires no Etherscan API key.

Blockscout verification requires `BLOCKSCOUT_API_KEY` from [the Blockscout developer portal](https://dev.blockscout.com).
The wrappers use `https://api.blockscout.com/v2/api?chain_id=<chain-id>` so verification does not depend on the explorer site's Cloudflare challenge.
The Blockscout call uses its own key; the Etherscan call retains its original key. Blockscout-only verification requires no Etherscan key.
Missing required keys stop the wrapper before deployment. See [Blockscout's Forge instructions](https://docs.blockscout.com/devs/verification/foundry-verification).

Verification runs from saved receipts after deployment succeeds. Every selected provider is attempted even if one fails.
The command exits nonzero if any selected provider fails, while retaining the deployment records.
Retry the failed provider with the original command plus `--resume true --verify true --verifier <provider>`.
Resume uses the saved deployment; confirmed transactions are not sent again.

The wrappers pass the RPC chain ID and use Foundry's explorer configuration.
The Robinhood entry in `foundry.toml` selects the Etherscan V2 endpoint for chain 4663.
The same entry directs trace source lookups, including those from `grantRoles.sh`, away from Blockscout.
See [Etherscan's custom-chain instructions](https://docs.etherscan.io/contract-verification/verify-with-foundry#custom-chains).

### Manual Verification

To verify one contract on Sourcify, use the original deployment profile and contract source:

```bash
FOUNDRY_PROFILE=deploy forge verify-contract \
    <contract-address> <source-path:contract-name> \
    --chain <chain-id> --verifier sourcify --watch
```

Keep the original compiler settings and source files.
For individual Etherscan verification, `shell/verify_etherscan.sh` remains available and requires an API key.
