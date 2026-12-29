#!/bin/bash
# SPDX-FileCopyrightText: Contributors to Olympus
# SPDX-License-Identifier: Unlicense

# Deploys a sequence of contracts using the V3 deployment script.
#
# Usage:
# ./deployV3.sh
#   --account <cast wallet> OR --ledger <mnemonic-index>
#   --sequence <sequence-file>
#   --chain <chain-name> (e.g. mainnet, base, or provide a custom RPC URL)
#   [--broadcast <false>]
#   [--verify <false>]
#   [--verifier <all|both|etherscan|sourcify|blockscout>] (default: all)
#   [--resume <false>]
#   [--env <env-file>]
#   [--script <path:contract>] (default: ./src/scripts/deploy/DeployV3.s.sol:DeployV3)
#
# A contract passed with --script must inherit DeployV3, which provides the deploy(string)
# entry point. A contract with linked libraries is deployed by a contract of its own at the end
# of DeployV3.s.sol: YieldRepurchaseFacilityV2 through
# ./src/scripts/deploy/DeployV3.s.sol:DeployYieldRepurchaseFacilityV2.
#
# Source verification uses Etherscan, Sourcify and Blockscout by default.
# Etherscan requires ETHERSCAN_API_KEY; Blockscout requires BLOCKSCOUT_API_KEY.

# Exit if any error occurs
set -e

# Load named arguments
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source $SCRIPT_DIR/lib/arguments.sh
load_named_args "$@"

# Load environment variables
load_env

# Set sane defaults
BROADCAST=${broadcast:-false}
VERIFY=${verify:-false}
RESUME=${resume:-false}
DEPLOY_SCRIPT=${script:-./src/scripts/deploy/DeployV3.s.sol:DeployV3}

# Validate named arguments
echo ""
echo "Validating arguments"
validate_text "$sequence" "No deployment sequence specified or it does not exist. Provide the relative path after the --sequence flag."
validate_text "$chain" "No chain specified. Specify the chain after the --chain flag."

# Validate environment variables
echo ""
echo "Validating environment variables"

echo ""
echo "Summary:"
echo "  Deployment script: $DEPLOY_SCRIPT"
echo "  Deployment sequence: $sequence"
echo "  Chain: $chain"

# Validate and set forge script flags
source $SCRIPT_DIR/lib/forge.sh
set_broadcast_flag $BROADCAST
configure_verification "$VERIFY" "${verifier:-all}" "$chain"
set_resume_flag $RESUME
validate_and_set_account "$account" "$ledger"

# Deploy using script
echo ""
echo "Running forge script"
FORGE_ARGS=("$DEPLOY_SCRIPT"
    --sig "deploy(string)()" "$sequence" --rpc-url "$chain"
    $ACCOUNT_FLAG $LEDGER_FLAGS --slow -vvv --sender "$ACCOUNT_ADDRESS" $BROADCAST_FLAG)
FOUNDRY_PROFILE=deploy forge script "${FORGE_ARGS[@]}" $RESUME_FLAG

echo ""
echo "Formatting deployment JSON files (best effort)"
pnpm run format:biome -- deployments src/scripts/env.json || {
    echo "WARNING: Deployment JSON formatting failed; continuing"
}

FOUNDRY_PROFILE=deploy verify_deployment "${FORGE_ARGS[@]}"
