#!/bin/bash
# SPDX-FileCopyrightText: Olympus Association
# SPDX-License-Identifier: Unlicense

# This script executes a proposal's actions on a testnet via Tenderly VNet.
#
# Usage: src/scripts/proposals/executeOnTenderly.sh --file <proposal-path> --contract <contract-name> [--env <env-file>]
#
# Environment variables, read from the env file when there is one and from the environment otherwise:
# TENDERLY_ACCOUNT_SLUG
# TENDERLY_PROJECT_SLUG
# TENDERLY_VNET_ID
# TENDERLY_ACCESS_KEY
# RPC_URL
#
# The env file defaults to .env, which may be absent; a file named with --env has to exist.

# Exit if any error occurs
set -e

# Iterate through named arguments
# Source: https://unix.stackexchange.com/a/388038
while [ $# -gt 0 ]; do
    if [[ $1 == *"--"* ]]; then
        v="${1/--/}"
        declare $v="$2"
    fi

    shift
done

# Get the name of the .env file or use the default
ENV_FILE=${env:-".env"}

# Load the environment file. Every variable required below is checked after this block, so the
# default file is optional: a caller that already exports its variables needs none. A file the
# caller named is not optional, since running without it would silently drop the settings it
# carries.
if [ -f "$ENV_FILE" ]; then
    echo "Sourcing environment variables from $ENV_FILE"
    set -a # Automatically export all variables
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a # Disable automatic export
elif [ -n "$env" ]; then
    echo "Error: Environment file $ENV_FILE does not exist"
    exit 1
else
    echo "No $ENV_FILE file found. Using the variables of the environment."
fi

# Check if the proposal file was specified
if [ -z "$file" ]; then
    echo "Error: Proposal file was not specified"
    exit 1
fi

# Check if the proposal file exists
if [ ! -f "$file" ]; then
    echo "Error: Proposal file does not exist. Provide the correct relative path after the --file flag."
    exit 1
fi

# Check if the contract name was specified
if [ -z "$contract" ]; then
    echo "Error: Contract name was not specified"
    exit 1
fi

# Check if the TENDERLY_ACCOUNT_SLUG was specified
if [ -z "$TENDERLY_ACCOUNT_SLUG" ]; then
    echo "Error: TENDERLY_ACCOUNT_SLUG was not specified"
    exit 1
fi

# Check if the TENDERLY_PROJECT_SLUG was specified
if [ -z "$TENDERLY_PROJECT_SLUG" ]; then
    echo "Error: TENDERLY_PROJECT_SLUG was not specified"
    exit 1
fi

# Check if the TENDERLY_VNET_ID was specified
if [ -z "$TENDERLY_VNET_ID" ]; then
    echo "Error: TENDERLY_VNET_ID was not specified"
    exit 1
fi

# Check if the TENDERLY_ACCESS_KEY was specified
if [ -z "$TENDERLY_ACCESS_KEY" ]; then
    echo "Error: TENDERLY_ACCESS_KEY was not specified"
    exit 1
fi

# Check if the RPC_URL was specified
if [ -z "$RPC_URL" ]; then
    echo "Error: RPC_URL was not specified"
    exit 1
fi

echo "Using proposal contract: $file:$contract"
echo "Using TENDERLY_ACCOUNT_SLUG: $TENDERLY_ACCOUNT_SLUG"
echo "Using TENDERLY_PROJECT_SLUG: $TENDERLY_PROJECT_SLUG"
echo "Using TENDERLY_VNET_ID: $TENDERLY_VNET_ID"
echo "Using RPC_URL: $RPC_URL"

# Run the forge script
TENDERLY_ACCOUNT_SLUG=$TENDERLY_ACCOUNT_SLUG TENDERLY_PROJECT_SLUG=$TENDERLY_PROJECT_SLUG TENDERLY_VNET_ID=$TENDERLY_VNET_ID TENDERLY_ACCESS_KEY=$TENDERLY_ACCESS_KEY forge script $file:$contract --sig "executeOnTenderly()" --rpc-url $RPC_URL
