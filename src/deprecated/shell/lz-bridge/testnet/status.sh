#!/bin/bash
# SPDX-FileCopyrightText: Olympus Association
# SPDX-License-Identifier: Unlicense

# Prints the on-chain wired state of the bridge stack on a single chain (read-only).
#
# Usage:
# ./src/deprecated/shell/lz-bridge/testnet/status.sh --chain <sepolia|base-sepolia|arbitrum-sepolia>
#
# Requires ALCHEMY_API_KEY in .env (used to resolve the foundry rpc alias).

set -e

# Load archived Solidity sources for this explicit invocation.
export FOUNDRY_SKIP='[]'

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2> /dev/null)
[ -n "$ROOT_DIR" ] || {
    echo "Error: not inside a git repository." >&2
    exit 1
}
source "$ROOT_DIR/shell/lib/arguments.sh"

load_named_args "$@"

# Load .env so the foundry rpc alias can substitute ALCHEMY_API_KEY.
[ -f "$ROOT_DIR/.env" ] && set -a && source "$ROOT_DIR/.env" && set +a

validate_text "$chain" "No chain. Use --chain <sepolia|base-sepolia|arbitrum-sepolia>."

FOUNDRY_PROFILE=deploy forge script \
    ./src/deprecated/scripts/lz-bridge-testnet/LZBridgeTestnetDeploy.s.sol:LZBridgeTestnetDeploy \
    --sig "status()" \
    --rpc-url "$chain" \
    -vvv
