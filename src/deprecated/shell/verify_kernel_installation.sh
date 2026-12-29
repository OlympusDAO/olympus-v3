#!/usr/bin/env bash

# SPDX-FileCopyrightText: Contributors to Olympus
# SPDX-License-Identifier: Unlicense

# Load archived Solidity sources for this explicit invocation.
export FOUNDRY_SKIP='[]'

# Load environment variables
source .env

# Verify modules and policies were correctly installed
forge script ./src/deprecated/scripts/deploy/DeployV2.sol:OlympusDeploy --sig "verifyKernelInstallation()()" --rpc-url $RPC_URL --slow -vvv
