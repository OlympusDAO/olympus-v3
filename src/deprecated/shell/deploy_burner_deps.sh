#!/usr/bin/env bash

# SPDX-FileCopyrightText: Contributors to Olympus
# SPDX-License-Identifier: Unlicense

# Load archived Solidity sources for this explicit invocation.
export FOUNDRY_SKIP='[]'

# Load environment variables
source .env

# Deploy using script
FOUNDRY_PROFILE=deploy forge script ./src/deprecated/scripts/deploy/LegacyBurnerDeps.s.sol:LegacyBurnerDepsDeploy --sig "deploy()" $CHAIN --rpc-url $RPC_URL --private-key $PRIVATE_KEY --slow -vvv
# --broadcast --verify --etherscan-api-key $ETHERSCAN_KEY #\ # uncomment to broadcast to the network
# --resume # uncomment to resume from a previous deployment
