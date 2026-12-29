#!/bin/sh
# SPDX-FileCopyrightText: Contributors to Olympus
# SPDX-License-Identifier: Unlicense

# Load archived Solidity sources for this explicit invocation.
export FOUNDRY_SKIP='[]'

# Clear existing sim files
rm ./src/deprecated/test/sim/sims/*.t.sol

# Range simulation - Creates and runs simulations for the provided input files (in/params.json and in/netflows.json). Results are generated are saved in the output folder.
source .env

# 1. Generate simulation test files for provided seeds
sh ./src/deprecated/test/sim/shell/generator.sh

# 2. Run the simulations and store results
forge test --match-contract Seed*+ -vvv --gas-limit 18446744073709551615 > ./src/deprecated/test/sim/log.txt # maximum gas limit in revm since it's stored as u64: 2**64 - 1

# 3. Compile results into single file and delete the individual results files
# FILES=$(find ./src/deprecated/test/sim/out/ -name "*.json")
# RESULTS=$(jq -c '[inputs.[] | . ]' $FILES)
# rm ./src/deprecated/test/sim/out/*.json
# echo $RESULTS > ./src/deprecated/test/sim/out/results.json
