#!/bin/bash
# SPDX-FileCopyrightText: Olympus Association
# SPDX-License-Identifier: Unlicense

# Verifies contracts on Etherscan or custom verifier using Solc deploy metadata from out/.
#
# Usage:
# ./verify_etherscan.sh
#   --address <contract-address>
#   --metadata <metadata-json-file>
#   [--constructor_args <ABI-encoded-constructor-args>]
#   [--compiler_version <version>]
#   [--optimizer_runs <runs>]
#   [--libraries <path:name:address,path:name:address,...>]
#   [--chain <chain-name-or-url>]
#   [--verify <true/false>]
#   [--env <env-file>]
#
# The API key is read from ETHERSCAN_API_KEY, or from ETHERSCAN_KEY when it is not set. It
# reaches forge through the environment only.
#
# Forge does not work out constructor arguments by itself: a contract whose constructor takes
# any needs --constructor_args.
#
# VERIFIER_URL in the environment or in the --env file selects a custom verifier. For Etherscan,
# the ID of a chain that is not given as a number is read from its RPC.
#
# Examples:
# ./verify_etherscan.sh --address 0x123... --metadata out/Heart.sol/OlympusHeart.0.8.15.json --chain mainnet
# ./verify_etherscan.sh --address 0x123... --metadata out/Kernel.sol/Kernel.0.8.15.json --constructor_args 0x456... --chain http://localhost:8545
#
# A contract linked against external libraries must be verified with the library
# addresses, otherwise the bytecode does not match. The entries are recorded in the
# broadcast file of the deployment (the ".libraries" field, e.g.
# broadcast/DeployV3.s.sol/1/deploy-latest.json) and are passed comma-separated:
# ./verify_etherscan.sh --address 0x123... --metadata out/Contract.sol/Contract.json --optimizer_runs 400 --libraries src/path/LibraryA.sol:LibraryA:0x456...,src/path/LibraryB.sol:LibraryB:0x789... --chain mainnet

# Exit if any error occurs
set -e

# Load named arguments
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source $SCRIPT_DIR/lib/arguments.sh
load_named_args "$@"

# Load environment variables
load_env

# Load forge library functions
source $SCRIPT_DIR/lib/forge.sh

# Set defaults
VERIFY=${verify:-true}
CONSTRUCTOR_ARGS=${constructor_args:-}
COMPILER_VERSION_OVERRIDE=${compiler_version:-}
OPTIMIZER_RUNS_OVERRIDE=${optimizer_runs:-}
LIBRARIES=${libraries:-}

# Validate required arguments
echo ""
echo "Validating arguments"
if [ -z "$address" ]; then
    echo "ERROR: No contract address specified. Provide the contract address with --address flag."
    exit 1
fi

if [ -z "$metadata" ]; then
    echo "ERROR: No metadata file specified. Provide the metadata JSON file with --metadata flag (e.g., 'out/Heart.sol/OlympusHeart.0.8.15.json')."
    exit 1
fi

if [ -z "$chain" ]; then
    echo "ERROR: No chain specified. Provide the chain with --chain flag (e.g., 'mainnet', 'sepolia', or a custom RPC URL)."
    exit 1
fi

if [ ! -f "$metadata" ]; then
    echo "ERROR: Metadata file not found: $metadata"
    echo "Build the deployment artifact with 'FOUNDRY_PROFILE=deploy forge build'"
    exit 1
fi

echo "Using metadata file: $metadata"

# Extract contract information from metadata
COMPILATION_TARGET=$(jq -r '.metadata.settings.compilationTarget' "$metadata")
CONTRACT_PATH=$(echo "$COMPILATION_TARGET" | jq -r 'to_entries[0] | "\(.key):\(.value)"')

# Extract compiler information from metadata (for reference/fallback)
# These are extracted from the broadcast files, e.g. broadcast/DeployV3.s.sol/1/deploy-latest.json
METADATA_COMPILER_VERSION=$(jq -r '.metadata.compiler.version' "$metadata")
OPTIMIZER_ENABLED=$(jq -r '.metadata.settings.optimizer.enabled' "$metadata")
METADATA_OPTIMIZER_RUNS=$(jq -r '.metadata.settings.optimizer.runs' "$metadata")

if [[ "$METADATA_COMPILER_VERSION $COMPILER_VERSION_OVERRIDE" == *solar* ]]; then
    echo "ERROR: Verification requires Solc deployment metadata and compiler version."
    exit 1
fi

# Use overrides if provided, otherwise use metadata values
if [ -n "$COMPILER_VERSION_OVERRIDE" ]; then
    COMPILER_VERSION="$COMPILER_VERSION_OVERRIDE"
    echo "Using compiler version override: $COMPILER_VERSION"
else
    COMPILER_VERSION="$METADATA_COMPILER_VERSION"
    # Convert compiler version to forge format (add 'v' prefix if missing)
    if [[ ! "$COMPILER_VERSION" =~ ^v ]]; then
        COMPILER_VERSION="v$COMPILER_VERSION"
    fi
fi

if [ -n "$OPTIMIZER_RUNS_OVERRIDE" ]; then
    OPTIMIZER_RUNS="$OPTIMIZER_RUNS_OVERRIDE"
    echo "Using optimizer runs override: $OPTIMIZER_RUNS"
else
    OPTIMIZER_RUNS="$METADATA_OPTIMIZER_RUNS"
fi

# Validate final values (only if we're using metadata values)
if [ -z "$COMPILER_VERSION_OVERRIDE" ] && ([ "$COMPILER_VERSION" = "null" ] || [ -z "$COMPILER_VERSION" ]); then
    echo "ERROR: Could not extract compiler version from metadata and no override provided"
    exit 1
fi

if [ -z "$OPTIMIZER_RUNS_OVERRIDE" ] && ([ "$OPTIMIZER_RUNS" = "null" ] || [ -z "$OPTIMIZER_RUNS" ]); then
    echo "ERROR: Could not extract optimizer runs from metadata and no override provided"
    exit 1
fi

# Validate environment variables for verification
ETHERSCAN_API_KEY=${ETHERSCAN_API_KEY:-${ETHERSCAN_KEY:-}}
if [ -z "$ETHERSCAN_API_KEY" ]; then
    echo "ERROR: No Etherscan API key found. Set ETHERSCAN_API_KEY (or ETHERSCAN_KEY) in environment file."
    exit 1
fi

echo ""
echo "Summary:"
echo "  Contract address: $address"
echo "  Contract path: $CONTRACT_PATH"
echo "  Metadata file: $metadata"
echo "  Chain: $chain"

if [ -n "$COMPILER_VERSION_OVERRIDE" ]; then
    echo "  Compiler version: $COMPILER_VERSION (override)"
else
    echo "  Compiler version: $COMPILER_VERSION (from metadata)"
fi

echo "  Optimizer enabled: $OPTIMIZER_ENABLED"

if [ -n "$OPTIMIZER_RUNS_OVERRIDE" ]; then
    echo "  Optimizer runs: $OPTIMIZER_RUNS (override)"
else
    echo "  Optimizer runs: $OPTIMIZER_RUNS (from metadata)"
fi

if [ -n "$CONSTRUCTOR_ARGS" ]; then
    echo "  Constructor args: $CONSTRUCTOR_ARGS"
else
    echo "  Constructor args: none (pass --constructor_args for a constructor that takes any)"
fi

if [ -n "$LIBRARIES" ]; then
    echo "  Libraries: $LIBRARIES"
fi

if [ -n "$VERIFIER_URL" ]; then
    echo "  Verifier: custom ($VERIFIER_URL)"
else
    echo "  Verifier: etherscan"
fi

# Check if verification is disabled
if [ "$VERIFY" != "true" ]; then
    echo ""
    echo "Verification is disabled. Exiting."
    exit 0
fi

# Build the arguments of forge verify-contract. Compiler version and optimizer runs are always
# passed (forge auto-detection can be unreliable).
VERIFY_ARGS=(--watch
    --compiler-version "$COMPILER_VERSION"
    --num-of-optimizations "$OPTIMIZER_RUNS")

# Forge takes VERIFIER_URL and VERIFIER_API_KEY from the environment, and from the .env of the
# repository root when the environment lacks them; the key overrides ETHERSCAN_API_KEY. An
# explicit URL and both key variables leave neither to be filled in.
export ETHERSCAN_API_KEY
export VERIFIER_API_KEY="$ETHERSCAN_API_KEY"
if [ -n "$VERIFIER_URL" ]; then
    VERIFY_ARGS+=(--verifier custom --verifier-url "$VERIFIER_URL" --chain "$chain")
else
    CHAIN_ID="$chain"
    if [[ ! "$CHAIN_ID" =~ ^[0-9]+$ ]]; then
        CHAIN_ID=$(cast chain-id --rpc-url "$chain")
    fi
    ETHERSCAN_URL=$(verifier_url etherscan "$CHAIN_ID")
    VERIFY_ARGS+=(--verifier etherscan --verifier-url "$ETHERSCAN_URL" --chain "$CHAIN_ID")
fi

# Add constructor args if provided
if [ -n "$CONSTRUCTOR_ARGS" ]; then
    VERIFY_ARGS+=(--constructor-args "$CONSTRUCTOR_ARGS")
fi

# Add libraries if provided (comma-separated <path>:<name>:<address> entries, repeated
# as one --libraries flag each)
if [ -n "$LIBRARIES" ]; then
    IFS=',' read -ra LIBRARY_ENTRIES <<< "$LIBRARIES"
    for LIBRARY_ENTRY in "${LIBRARY_ENTRIES[@]}"; do
        VERIFY_ARGS+=(--libraries "$LIBRARY_ENTRY")
    done
fi

# Add contract address and path
VERIFY_ARGS+=("$address" "$CONTRACT_PATH")

echo ""
echo "Running verification command:"
printf 'FOUNDRY_PROFILE=deploy forge verify-contract'
printf ' %q' "${VERIFY_ARGS[@]}"
printf '\n\n'

# Execute verification
FOUNDRY_PROFILE=deploy forge verify-contract "${VERIFY_ARGS[@]}"

echo ""
echo "Verification completed!"
