#!/usr/bin/env bash

# SPDX-FileCopyrightText: Contributors to Olympus
# SPDX-License-Identifier: Unlicense

# Load archived Solidity sources for this explicit invocation.
export FOUNDRY_SKIP='[]'

# Load environment variables
source .env

# Verify and push auth using script
forge script ./src/deprecated/scripts/deploy/DeployV2.sol:OlympusDeploy --sig "verifyAndPushAuth(address,address,address)()" $GUARDIAN_ADDRESS $POLICY_ADDRESS $EMERGENCY_ADDRESS --rpc-url $RPC_URL --private-key $PRIVATE_KEY --slow -vvv
# --broadcast
