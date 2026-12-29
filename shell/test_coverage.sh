#!/usr/bin/env bash
# SPDX-FileCopyrightText: Olympus Association
# SPDX-License-Identifier: Unlicense
set -euo pipefail

# The `coverage` profile inherits Solar and trims the fuzz and invariant budgets. See foundry.toml.
#
# `forge coverage` recompiles the whole project from scratch on every run and keeps nothing in
# `out/`, so this is slow and memory hungry regardless of the filters below. `--threads 1` trades
# wall time for a lower peak.
#
# Coverage has to compile without the optimizer, or the source mapping it reports is not the source
# that runs. Solar compiles every contract of the repository that way: the EVM stack limit that the
# legacy code generation of Solc hit in some of them does not arise. So the run skips no contract
# and does not pass `--ir-minimum`, which Forge documents as a workaround for that limit whose IR
# source maps can show covered internal and library code as uncovered.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/repo.sh"

cd_repo_root

if [ $# -gt 0 ]; then
    echo "usage: $0" >&2
    exit 1
fi

NO_MATCH_COVERAGE="^src/(deprecated|scripts|proposals|interfaces|external)/|(^|/)dependencies/"

COVERAGE_LOG="coverage.log"
LCOV_FILE="lcov.info"

require_command forge "Install Foundry: https://getfoundry.sh"

# `forge coverage` compiles in memory and leaves the artifact directory untouched, so anything that
# reads the build artifacts sees whatever the last build left there, or nothing at all. Nothing here
# does today. The AST-based test fixtures do not: the permissioned selectors they need come from
# `src/test/lib/generated/ModulePermissions.sol`, which `shell/gen_perms.sh` writes ahead of time.

echo "Running code coverage (log in ${COVERAGE_LOG})"

rm -f "$LCOV_FILE"

# A failing test does not suppress the reports, but a compilation failure leaves nothing to report,
# so the exit status is kept and checked against the tracefile below.
coverage_status=0
FOUNDRY_PROFILE=coverage forge coverage \
    --threads 1 \
    --report summary --report lcov \
    --exclude-tests \
    --no-match-coverage "$NO_MATCH_COVERAGE" \
    --no-match-path "src/test/{external,proposals,mocks,lib}/**" \
    --no-match-test "^invariant_" \
    > "$COVERAGE_LOG" 2>&1 || coverage_status=$?

if [ ! -s "$LCOV_FILE" ]; then
    # Forge can exit zero without writing a tracefile, so this branch fails on its own rather than
    # passing the status through.
    echo "ERROR: no ${LCOV_FILE} produced. Last lines of ${COVERAGE_LOG}:" >&2
    tail -30 "$COVERAGE_LOG" >&2
    exit 1
fi

# The summary table is the point of the run, so surface it even though the rest stays in the log.
sed -n '/^╭/,/^╰/p' "$COVERAGE_LOG" || true

if [ "$coverage_status" -ne 0 ]; then
    echo "WARNING: some tests failed; the reports below cover the run as it happened" >&2
    grep -E '^\[FAIL' "$COVERAGE_LOG" >&2 || true
fi

echo ""
echo "Coverage data: ${LCOV_FILE}. Full log: ${COVERAGE_LOG}"
exit "$coverage_status"
