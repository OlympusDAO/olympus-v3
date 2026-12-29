#!/bin/bash
# SPDX-FileCopyrightText: Olympus Association
# SPDX-License-Identifier: Unlicense

# Sets up the bridge for a chain to trust messages from another chain.
#
# Usage:
# ./setupBridge.sh --account <cast wallet> --localChain <chain> --remoteChain <chain> --broadcast <false> --resume <false> --env <env-file>
#
# Environment variables:
# RPC_URL

# Exit if any error occurs
set -e

# Load archived Solidity sources for this explicit invocation.
export FOUNDRY_SKIP='[]'

# Load named arguments
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source $SCRIPT_DIR/../../../../shell/lib/arguments.sh
load_named_args "$@"

# Load environment variables
load_env

# Set sane defaults
BROADCAST=${broadcast:-false}
RESUME=${resume:-false}

# Validate named arguments
echo ""
echo "Validating arguments"
validate_text "$account" "No account specified. Provide the cast wallet after the --account flag."
validate_text "$localChain" "No local chain specified. Specify the localChain after the --localChain flag."
validate_text "$remoteChain" "No remote chain specified. Specify the remoteChain after the --remoteChain flag."

# Validate environment variables
echo ""
echo "Validating environment variables"
validate_text "$RPC_URL" "No RPC URL specified. Specify the RPC_URL in the $ENV_FILE file."

echo ""
echo "Summary:"
echo "  Sending from account: $account"
echo "  Local chain: $localChain"
echo "  Remote chain: $remoteChain"
echo "  Using RPC at URL: $RPC_URL"

# Validate and set forge script flags
source $SCRIPT_DIR/../../../../shell/lib/forge.sh
set_broadcast_flag $BROADCAST
set_resume_flag $RESUME
set_account_address $account

# Configure the existing bridge
echo ""
echo "Running forge script"
forge script ./src/deprecated/scripts/deploy/DeployLZV1.s.sol:DeployLZV1 \
    --sig "setupBridge(string,string)()" $localChain $remoteChain \
    --rpc-url $RPC_URL --account $account --slow -vvv \
    --sender $ACCOUNT_ADDRESS \
    $BROADCAST_FLAG \
    $RESUME_FLAG

echo ""
echo "Setup complete"
