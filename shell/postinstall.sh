#!/bin/bash
# SPDX-FileCopyrightText: Contributors to Olympus
# SPDX-License-Identifier: Unlicense

# Exit if there are any errors
set -e

# Stop before deleting anything when a mount point lies inside dependencies/, as a sandbox
# creates for files it protects: rm cannot remove a mount point, so the script would fail
# half-way and leave dependencies/ empty
if [ -r /proc/self/mountinfo ] &&
    awk -v dir="$PWD/dependencies/" 'index($5, dir) == 1 { found = 1 } END { exit !found }' /proc/self/mountinfo; then
    echo "*** dependencies/ contains mount points (sandbox?): run pnpm install outside it" >&2
    exit 1
fi

echo "*** Clearing dependencies"
rm -rf dependencies/
rm -rf lib/

echo "*** Setting up submodules"
git submodule init
git submodule update

echo "*** Forge Version"
forge --version

echo "*** Running forge install"
forge install

echo "*** Restoring submodule commits"
# Lock the submodules to specific commits

echo "*** Running forge soldeer update"
rm -rf dependencies/
forge soldeer update

# This must happen after the dependencies are installed, otherwise it may complain
echo "*** Cleaning build artifacts"
forge clean
