#!/bin/bash
# SPDX-FileCopyrightText: Contributors to Olympus
# SPDX-License-Identifier: Unlicense

# Deploys a sequence of contracts.
#
# Usage:
# ./deploy.sh --account <cast wallet> --sequence <sequence-file> --broadcast <false> --verify <false> --resume <false> --env <env-file>
# --verifier <all|both|etherscan|sourcify|blockscout> selects verification providers (default: all).
#
# Environment variables:
# RPC_URL
# CHAIN
# Source verification uses Etherscan, Sourcify and Blockscout by default.
# Etherscan requires ETHERSCAN_API_KEY; Blockscout requires BLOCKSCOUT_API_KEY.

# Exit if any error occurs
set -e

# Load archived Solidity sources for this explicit invocation.
export FOUNDRY_SKIP='[]'

# Load named arguments
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source $SCRIPT_DIR/../../../shell/lib/arguments.sh
load_named_args "$@"

# Load environment variables
load_env

# Set sane defaults
BROADCAST=${broadcast:-false}
VERIFY=${verify:-false}
RESUME=${resume:-false}

# Validate named arguments
echo ""
echo "Validating arguments"
validate_text "$sequence" "No deployment sequence specified or it does not exist. Provide the relative path after the --sequence flag."
validate_text "$account" "No account specified. Provide the cast wallet after the --account flag."

# Validate environment variables
echo ""
echo "Validating environment variables"
validate_text "$CHAIN" "No chain specified. Specify the CHAIN in the $ENV_FILE file."
validate_text "$RPC_URL" "No RPC URL specified. Specify the RPC_URL in the $ENV_FILE file."

echo ""
echo "Summary:"
echo "  Deploying from account: $account"
echo "  Deployment sequence: $sequence"
echo "  Chain: $CHAIN"
echo "  Using RPC at URL: $RPC_URL"

# Validate and set forge script flags
source $SCRIPT_DIR/../../../shell/lib/forge.sh
set_broadcast_flag $BROADCAST
configure_verification "$VERIFY" "${verifier:-all}" "$RPC_URL"
set_resume_flag $RESUME
set_account_address $account

# Deploy using script
echo ""
echo "Running forge script"
FORGE_ARGS=(./src/deprecated/scripts/deploy/DeployV2.sol:OlympusDeploy
    --sig "deploy(string,string)()" "$CHAIN" "$sequence"
    --rpc-url "$RPC_URL" --account "$account" --slow -vvv
    --sender "$ACCOUNT_ADDRESS" $BROADCAST_FLAG)
FOUNDRY_PROFILE=deploy forge script "${FORGE_ARGS[@]}" $RESUME_FLAG
FOUNDRY_PROFILE=deploy verify_deployment "${FORGE_ARGS[@]}"
