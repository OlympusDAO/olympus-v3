#!/bin/bash
# SPDX-FileCopyrightText: Olympus Association
# SPDX-License-Identifier: Unlicense
# Rehearses the deployment of the YieldRepurchaseFacilityV2 stack and its multisig batches on a
# local Anvil fork of Ethereum mainnet.
#
# Deployment:
#   1. Back up src/scripts/env.json and src/proposals/addresses.json, start an Anvil fork of
#      mainnet, fund the deployer (Anvil dev account #0) and carry the answers of the price
#      feeds over to mocks whose update time the harness controls.
#   2. Deploy backing_oracle.json (the oracle and its config timelock) through DeployV3.
#   3. Deploy yield_repurchase_facility_v2.json through DeployYieldRepurchaseFacilityV2, the
#      second contract of the same script file: the configuration policy, its config timelock,
#      the Clearinghouse interest calculator, the facility, its Heart task, the lens and the
#      activator of the launch.
#      Forge deploys the six linked libraries of the facility through the CREATE2 factory
#      before the script runs.
#   4. Check the libraries: none linked by the run through DeployV3; of the second run, the six
#      addresses it linked, the olympus.libraries keys of env.json and the code at each address.
#   5. Check the deployed contracts against env.json: bindings, parameters and the
#      disabled, not yet activated state.
#   6. Redeploy the activator alone (yield_repurchase_facility_v2_activator.json) through
#      DeployV3, which links no library and sends one transaction. The rest of the run uses
#      this activator. Print the gas of every deployment transaction of the three runs.
#   7. Sync the nine deployed addresses and the USDe and sUSDe tokens into addresses.json.
#
# Batches (lib/batches.sh), every entry point with a state change, again on the converged
# state, and with its precondition failures:
#   8. Kernel activation: the readiness report with a green Deployment section, then
#      KernelBatch.sendActions from the DAO MS, which compares the Kernel state with its
#      actions after the simulation, refused by the Kernel when run again.
#   9. The readiness report, red before and green after
#      YieldRepurchaseFacilityV2SetupBatch.setCallbackAuthStatus from the Safe that owns the
#      bond auctioneer (callback-auth.sh), and the build of the launch proposal, which fails
#      before the authorization.
#  10. The launch: src/scripts/proposals/executeOnAnvilFork.sh replays
#      YieldRepurchaseFacilityV2Proposal from the impersonated OCG timelock, and a second
#      build fails on the used activator. A week of beats of the live Heart then runs in a
#      snapshot of the fork.
#  11. YieldRepurchaseFacilityV2SetupBatch.deactivateV1 from the DAO MS.
#  12. YieldRepurchaseFacilityV2ConfigTimelockBatch: reconcile, a run of cancellations, a
#      warp past the delay, executeQueuedAction and executeReadyActions.
#  13. Asset status changes, queueDecreaseNextYield, cancelQueuedAction and
#      cancelQueuedActionEmergency.
#  14. YieldRepurchaseFacilityV2Batch: reconcileStepGasLimit, also stopped by a validated beat
#      that skips the enabled facility, reconcileTaskSettings, rescue, the four emergency
#      levers of the Emergency MS, one of them also built for its Safe without --broadcast, and
#      reEnable from the DAO MS; the recovery of a facility deactivated in the Kernel
#      (KernelBatch.sendActions deactivations and activations around the return of the
#      funds); EnablerBatch.disableEmergency and reEnable. Beats of the live Heart run with the
#      disabled facility, with the deactivated one, with a deactivated task, and after each
#      return to operation.
#  15. BackingOracleConfigTimelockBatch and BackingOracleBatch: the backing through the
#      timelock, cancellations, executeQueuedAction, an update that a direct call of the admin
#      role makes stale and one that expires, the emergency levers and reEnable.
#  16. The sell-shares mode of sUSDe through the config timelock: refused for a vault flagged
#      asyncRedeem, in a snapshot of the fork, built for the Safe of the DAO MS without
#      --broadcast, then queued and executed.
#  17. Print the final state.
#
# Usage:
#   ./shell/anvil-deployment/yield-repurchase-facility/run.sh [--port <port>] [--fork-block-number <n>]
#       [--keep-fork] [--deploy-only]
#
# Without --keep-fork, env.json and addresses.json are restored on exit, the deployment
# records the run wrote under deployments/ and broadcast/ and the forge script state it wrote
# under the cache directories of the deploy and multisig profiles are removed and Anvil is
# stopped. --deploy-only stops after step 7.

set -euo pipefail

FORK_BLOCK=""
KEEP_FORK=false
DEPLOY_ONLY=false
while [ $# -gt 0 ]; do
    case "$1" in
        --port)
            # Read by lib/common.sh
            # shellcheck disable=SC2034
            PORT="$2"
            shift 2
            ;;
        --fork-block-number)
            FORK_BLOCK="$2"
            shift 2
            ;;
        --keep-fork)
            KEEP_FORK=true
            shift
            ;;
        --deploy-only)
            DEPLOY_ONLY=true
            shift
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=lib/common.sh
source "$HERE/lib/common.sh"
# shellcheck source-path=SCRIPTDIR source=lib/batches.sh
source "$HERE/lib/batches.sh"

DEPLOY_V3="src/scripts/deploy/DeployV3.s.sol:DeployV3"
DEPLOY_YRF="src/scripts/deploy/DeployV3.s.sol:DeployYieldRepurchaseFacilityV2"
SEQ_ORACLE="src/scripts/deploy/savedDeployments/backing_oracle.json"
SEQ_YRF="src/scripts/deploy/savedDeployments/yield_repurchase_facility_v2.json"
SEQ_ACTIVATOR="src/scripts/deploy/savedDeployments/yield_repurchase_facility_v2_activator.json"
# The forge record of the last run of either contract of DeployV3.s.sol, which the next run
# overwrites, and the copies deploy_sequence keeps of the record of each run. The extension
# keeps the copies out of `biome check`, which does not read .gitignore.
DEPLOY_BROADCAST="broadcast/DeployV3.s.sol/1/deploy-latest.json"
ORACLE_RECORD="$LOG_DIR/deploy-oracle.record"
YRF_RECORD="$LOG_DIR/deploy-yrf.record"
ACTIVATOR_RECORD="$LOG_DIR/deploy-activator.record"
CREATE2_FACTORY="0x4e59b44847b379578588920ca78fbf26c0b4956c"
# The transaction gas limit of mainnet (2^24).
TRANSACTION_GAS_LIMIT=16777216

LIBRARIES=(
    YieldRepurchaseFacilityV2AssetRegistryLib
    YieldRepurchaseFacilityV2BondMarketLib
    YieldRepurchaseFacilityV2BuybackPoolLib
    YieldRepurchaseFacilityV2ClearinghouseLib
    YieldRepurchaseFacilityV2DependenciesLib
    YieldRepurchaseFacilityV2YieldLib
)

# The scripts whose forge records the run removes on exit: the deployment script, the launch
# proposal and the seven batches.
RECORDED_SCRIPTS=(
    DeployV3.s.sol
    YieldRepurchaseFacilityV2Proposal.sol
    "${SETUP_BATCH}.sol"
    "${YRF_BATCH}.sol"
    "${YRF_TIMELOCK_BATCH}.sol"
    "${ORACLE_BATCH}.sol"
    "${ORACLE_TIMELOCK_BATCH}.sol"
    "${KERNEL_BATCH}.sol"
    "${ENABLER_BATCH}.sol"
)

# ========== FILES ========== #

backup_tracked_files() {
    mkdir -p "$BACKUP_DIR"
    cp "$REPO_ROOT/$ENV_JSON" "$BACKUP_DIR/env.json.bak"
    cp "$REPO_ROOT/$ADDR_JSON" "$BACKUP_DIR/addresses.json.bak"
}

cleanup() {
    local code=$?
    if [ "$KEEP_FORK" = "true" ]; then
        log "--keep-fork: Anvil (pid ${ANVIL_PID:-?}) left running on $RPC; env.json and addresses.json left modified."
        log "Stop it with: kill ${ANVIL_PID:-<pid>}"
    else
        [ -n "$ANVIL_PID" ] && kill "$ANVIL_PID" 2> /dev/null || true
        if [ -f "$BACKUP_DIR/env.json.bak" ]; then
            cp "$BACKUP_DIR/env.json.bak" "$REPO_ROOT/$ENV_JSON"
            cp "$BACKUP_DIR/addresses.json.bak" "$REPO_ROOT/$ADDR_JSON"
            # The deployment records and the generated args files of this run are newer than the
            # backup; older records are kept.
            find "$REPO_ROOT/deployments" -maxdepth 1 -name '.*-*.json' \
                -newer "$BACKUP_DIR/env.json.bak" -delete 2> /dev/null || true
            # The run-*.json records of the deployment script are tracked for real deployments.
            # The fork runs under chain id 1, so its *-latest.json sequence and the recovery
            # snapshot that forge keeps under the cache directory of the profile share the paths
            # of a mainnet run: an interrupted rehearsal would leave unfinished operations that a
            # later mainnet broadcast from this checkout refuses to start over. The lock files
            # are left in place.
            local dir cache_dir
            for dir in "${RECORDED_SCRIPTS[@]}"; do
                [ -d "$REPO_ROOT/broadcast/$dir" ] && find "$REPO_ROOT/broadcast/$dir" \
                    \( -name 'run-*.json' -o -name '*-latest.json' \) \
                    -newer "$BACKUP_DIR/env.json.bak" -delete 2> /dev/null || true
                for cache_dir in "${FORGE_CACHE_DIRS[@]}"; do
                    [ -d "$cache_dir/$dir" ] && find "$cache_dir/$dir" -type f \
                        ! -name '*.lock' -newer "$BACKUP_DIR/env.json.bak" -delete 2> /dev/null || true
                done
            done
        fi
        log "Anvil stopped; env.json and addresses.json restored; the records of the fork run removed."
    fi
    exit "$code"
}

# deploy_sequence <script> <sequence> <log-name>: the forge invocation of shell/deployV3.sh,
# signed with the dev key. The record of the run is copied to
# logs/deploy-<log-name>.record.
deploy_sequence() {
    local record="$LOG_DIR/deploy-$3.record"
    step "Deploy $2 through ${1##*:}"
    rm -f "$record"
    (
        cd "$REPO_ROOT" || exit
        set -o pipefail
        FOUNDRY_PROFILE=deploy forge script "$1" --sig "deploy(string)()" "$2" \
            --rpc-url "$RPC" --private-key "$DEPLOYER_KEY" --sender "$DEPLOYER_ADDR" \
            --slow "${TX_FLAG_ARGS[@]}" --broadcast -vvv 2>&1 | tee "$LOG_DIR/deploy-$3.log"
    ) || die "deployment of $2 failed; see $LOG_DIR/deploy-$3.log"
    cp "$REPO_ROOT/$DEPLOY_BROADCAST" "$record" || die "the record of $2 was not copied"
}

# expect_no_libraries <record>: a run through DeployV3 links no library and sends no
# transaction to the CREATE2 factory. forge deploys the linked libraries of the target contract
# on every run, so DeployV3 must stay without a reference to one, and forge must link each
# contract of the file on its own.
expect_no_libraries() {
    expect "linked libraries of the run through DeployV3" \
        "$(jq '.libraries | arrays | length' "$1")" 0
    expect "CREATE2 transactions of the run through DeployV3" \
        "$(jq '[.transactions[] | select(.transactionType == "CREATE2")] | length' "$1")" 0
}

# check_activator: the caller, the bindings to the facility, its Heart task and the calculator,
# the unused state and the code size of $ACTIVATOR.
check_activator() {
    local deployment
    expect "activator.timelock()" "$(call "$ACTIVATOR" 'timelock()(address)')" "$OCG_TIMELOCK"
    expect "activator.isActivated()" "$(call "$ACTIVATOR" 'isActivated()(bool)')" false
    deployment="$(cast call "$ACTIVATOR" \
        'deployment()((address,address,address,address,address,address,address,address,address,address,address,address,address,address,address,address))' \
        --rpc-url "$RPC" | tr -d '()')"
    expect "activator.deployment().facility" \
        "$(awk -F', ' '{print $6}' <<< "$deployment")" "$FACILITY"
    expect "activator.deployment().task" \
        "$(awk -F', ' '{print $7}' <<< "$deployment")" "$TASK"
    expect "activator.deployment().clearinghouseCalculator" \
        "$(awk -F', ' '{print $8}' <<< "$deployment")" "$CALCULATOR"
    expect "activator code size fits EIP-170" \
        "$([ "$(cast codesize "$ACTIVATOR" --rpc-url "$RPC")" -le 24576 ] && echo true || echo false)" true
}

# env_without_activator: env.json without the key of the activator, with sorted keys.
env_without_activator() {
    jq -S --arg p "$ACTIVATOR_KEY" 'delpaths([["current", "mainnet"] + ($p | split("."))])' \
        "$REPO_ROOT/$ENV_JSON"
}

# redeploy_activator: deploys the activator alone through DeployV3, as after a change of a
# launch value, and points $ACTIVATOR at it. Of env.json the run writes the key of the
# activator only: the olympus.libraries keys, among the others, stay as they are.
redeploy_activator() {
    local replaced="$ACTIVATOR" env_before
    env_before="$(env_without_activator)"
    deploy_sequence "$DEPLOY_V3" "$SEQ_ACTIVATOR" activator
    expect_no_libraries "$ACTIVATOR_RECORD"
    expect "transactions of the run" \
        "$(jq -c '[.transactions[] | [.transactionType, .contractName]]' "$ACTIVATOR_RECORD")" \
        '[["CREATE","YieldRepurchaseFacilityV2Activator"]]'
    ACTIVATOR="$(env_value "$ACTIVATOR_KEY")"
    require_addr "$ACTIVATOR" "$ACTIVATOR_KEY"
    expect "deployed activator = recorded" \
        "$(jq -r '.transactions[0].contractAddress' "$ACTIVATOR_RECORD")" "$ACTIVATOR"
    expect "the key of the activator changed" \
        "$([ "$(lower "$ACTIVATOR")" != "$(lower "$replaced")" ] && echo true || echo false)" true
    expect "the other keys of env.json, olympus.libraries included, are unchanged" \
        "$([ "$(env_without_activator)" = "$env_before" ] && echo true || echo false)" true
    check_activator
}

# print_deployment_gas <record>...: the contract, the address and the gas used of every
# transaction in the forge records of the deployment runs, the CREATE2 deployments of the
# linked libraries included. Every transaction needs a receipt that reports success, and
# the heaviest has to fit the transaction gas limit of mainnet.
print_deployment_gas() {
    local record rows name address gas status count=0 total=0 heaviest=0 heaviest_name=""
    for record in "$@"; do
        [ -f "$record" ] || die "$record not found"
        # A library is named by the link entry of its address.
        rows="$(jq -r '
            (.libraries | map(split(":") | {key: (.[2] | ascii_downcase), value: .[1]}) |
                from_entries) as $libraries |
            (.receipts | map({key: .transactionHash, value: .}) | from_entries) as $receipts |
            .transactions[] | $receipts[.hash] as $receipt |
            [$libraries[.contractAddress // "" | ascii_downcase] // .contractName // "unnamed",
                .contractAddress // "none", $receipt.gasUsed // "none", $receipt.status // "none"] |
            @tsv' "$record")" || die "$record could not be read"
        while IFS=$'\t' read -r name address gas status; do
            [ "$status" = "0x1" ] || die "the deployment of $name has no successful receipt in $record"
            gas="$((gas))"
            printf '  %-50s %s %10d\n' "$name" "$address" "$gas"
            count=$((count + 1))
            total=$((total + gas))
            if [ "$gas" -gt "$heaviest" ]; then
                heaviest="$gas"
                heaviest_name="$name"
            fi
        done <<< "$rows"
    done
    printf '  %s transactions, %s gas in total\n' "$count" "$total"
    expect "the heaviest deployment ($heaviest_name, $heaviest) is below the transaction gas limit" \
        "$([ "$heaviest" -lt "$TRANSACTION_GAS_LIMIT" ] && echo true || echo false)" true
}

# ========== RUN ========== #

cd "$REPO_ROOT"
for tool in anvil forge cast jq git curl; do
    command -v "$tool" > /dev/null || die "$tool not found in PATH"
done
load_dotenv
resolve_forge_dirs
# The deployment bytecode, and the MockPriceFeed artifact the feed refresh places on the fork.
step "Build (deploy profile)"
FOUNDRY_PROFILE=deploy forge build -q || die "the build failed"
# The batch scripts, as shell/safeBatchV2.sh compiles them.
step "Build (multisig profile)"
FOUNDRY_PROFILE=multisig forge build -q || die "the build failed"
trap cleanup EXIT
backup_tracked_files

start_anvil "$FORK_BLOCK"
fund "$DEPLOYER_ADDR"
# The simulation of the launch proposal rolls far ahead; see the function.
prefill_block_hash_history
# The answers of the feeds are carried over before the fork clock moves, while every feed
# still reports one.
refresh_price_feeds

deploy_sequence "$DEPLOY_V3" "$SEQ_ORACLE" oracle
deploy_sequence "$DEPLOY_YRF" "$SEQ_YRF" yrf

load_stack

GRACE="$(env_value "$YRF_KEY.gracePeriod")"
STEP_GAS="$(env_value "$YRF_KEY.stepGasLimit")"
TASK_GAS_RESERVE="$(env_value "$YRF_KEY.taskGasReserve")"
TASK_SKIP_DELAY="$(env_value "$YRF_KEY.taskSkipDelay")"

step "Linked libraries"
expect_no_libraries "$ORACLE_RECORD"
expect "linked library count" "$(jq '.libraries | length' "$YRF_RECORD")" "${#LIBRARIES[@]}"
printf '  CREATE2 transactions to the factory in this run: %s\n' "$(jq --arg f "$CREATE2_FACTORY" \
    '[.transactions[] | select(.transactionType == "CREATE2" and
    (.transaction.to | ascii_downcase) == $f)] | length' "$YRF_RECORD")"
for lib in "${LIBRARIES[@]}"; do
    recorded="$(env_value "olympus.libraries.$lib")"
    require_addr "$recorded" "olympus.libraries.$lib"
    linked="$(jq -r --arg n "$lib" \
        '.libraries[] | select(split(":")[1] == $n) | split(":")[2]' "$YRF_RECORD")"
    expect "$lib linked = recorded" "$linked" "$recorded"
    [ "$(cast codesize "$recorded" --rpc-url "$RPC")" -gt 0 ] || die "$lib has no code at $recorded"
done

step "Deployment checks"
expect "oracle.kernel()" "$(call "$ORACLE" 'kernel()(address)')" "$KERNEL"
expect "oracle.decimals()" "$(call "$ORACLE" 'decimals()(uint8)')" 18
expect "oracle.gracePeriod()" "$(call "$ORACLE" 'gracePeriod()(uint32)')" 604800
expect "oracle.configOperator()" "$(call "$ORACLE" 'configOperator()(address)')" "$ZERO_ADDRESS"
expect "oracle.isEnabled()" "$(call "$ORACLE" 'isEnabled()(bool)')" false

expect "oracleTimelock.kernel()" "$(call "$ORACLE_TIMELOCK" 'kernel()(address)')" "$KERNEL"
expect "oracleTimelock.backingOracle()" \
    "$(call "$ORACLE_TIMELOCK" 'backingOracle()(address)')" "$ORACLE"
expect "oracleTimelock.timelockDelay()" \
    "$(call "$ORACLE_TIMELOCK" 'timelockDelay()(uint48)')" 86400
expect "oracleTimelock.gracePeriod()" "$(call "$ORACLE_TIMELOCK" 'gracePeriod()(uint32)')" 604800
expect "oracleTimelock.isEnabled()" "$(call "$ORACLE_TIMELOCK" 'isEnabled()(bool)')" false

expect "config.kernel()" "$(call "$CONFIG" 'kernel()(address)')" "$KERNEL"
expect "config.facility()" "$(call "$CONFIG" 'facility()(address)')" "$ZERO_ADDRESS"
expect "config.gracePeriod()" "$(call "$CONFIG" 'gracePeriod()(uint32)')" "$GRACE"
expect "config.isEnabled()" "$(call "$CONFIG" 'isEnabled()(bool)')" false

expect "timelock.kernel()" "$(call "$TIMELOCK" 'kernel()(address)')" "$KERNEL"
expect "timelock.config()" "$(call "$TIMELOCK" 'config()(address)')" "$CONFIG"
expect "timelock.timelockDelay()" "$(call "$TIMELOCK" 'timelockDelay()(uint48)')" 86400
expect "timelock.gracePeriod()" "$(call "$TIMELOCK" 'gracePeriod()(uint32)')" "$GRACE"
expect "timelock.isEnabled()" "$(call "$TIMELOCK" 'isEnabled()(bool)')" false

expect "facility.kernel()" "$(call "$FACILITY" 'kernel()(address)')" "$KERNEL"
expect "facility.backingOracle()" "$(call "$FACILITY" 'backingOracle()(address)')" "$ORACLE"
expect "facility.bondAuctioneer()" "$(call "$FACILITY" 'bondAuctioneer()(address)')" "$AUCTIONEER"
expect "facility.bondTeller()" "$(call "$FACILITY" 'bondTeller()(address)')" \
    "$(env_value external.bond-protocol.BondFixedTermTeller)"
expect "facility.clearinghouseCalculator()" \
    "$(call "$FACILITY" 'clearinghouseCalculator()(address)')" "$CALCULATOR"
expect "facility.stepGasLimit()" "$(call "$FACILITY" 'stepGasLimit()(uint32)')" "$STEP_GAS"
expect "facility.gracePeriod()" "$(call "$FACILITY" 'gracePeriod()(uint32)')" "$GRACE"
expect "facility.configurator()" "$(call "$FACILITY" 'configurator()(address)')" "$ZERO_ADDRESS"
expect "facility.task()" "$(call "$FACILITY" 'task()(address)')" "$ZERO_ADDRESS"
expect "facility.isEnabled()" "$(call "$FACILITY" 'isEnabled()(bool)')" false

expect "task.kernel()" "$(call "$TASK" 'kernel()(address)')" "$KERNEL"
expect "task.facility()" "$(call "$TASK" 'facility()(address)')" "$FACILITY"
expect "task.gasReserve()" "$(call "$TASK" 'gasReserve()(uint32)')" "$TASK_GAS_RESERVE"
expect "task.skipDelay()" "$(call "$TASK" 'skipDelay()(uint32)')" "$TASK_SKIP_DELAY"

expect "lens.facility()" "$(call "$LENS" 'facility()(address)')" "$FACILITY"

# The readiness report compares every binding and launch value of the activator with env.json.
check_activator

for pair in "oracle:$ORACLE" "oracleTimelock:$ORACLE_TIMELOCK" "config:$CONFIG" \
    "timelock:$TIMELOCK" "facility:$FACILITY" "task:$TASK"; do
    expect "kernel.isPolicyActive(${pair%%:*})" \
        "$(call "$KERNEL" 'isPolicyActive(address)(bool)' "${pair#*:}")" false
done

redeploy_activator

step "Gas of the deployment transactions"
print_deployment_gas "$ORACLE_RECORD" "$YRF_RECORD" "$ACTIVATOR_RECORD"

step "Sync addresses.json (proposal registry)"
set_registry_addr olympus-policy-backing-oracle "$ORACLE"
set_registry_addr olympus-policy-backing-oracle-config-timelock "$ORACLE_TIMELOCK"
set_registry_addr olympus-policy-yieldrepurchasefacility-config-1_0 "$CONFIG"
set_registry_addr olympus-policy-yieldrepurchasefacility-config-timelock-1_0 "$TIMELOCK"
set_registry_addr olympus-policy-yieldrepurchasefacility-2_0 "$FACILITY"
set_registry_addr olympus-policy-yieldrepurchasefacility-task-1_0 "$TASK"
set_registry_addr olympus-periphery-yieldrepurchasefacility-lens "$LENS"
set_registry_addr olympus-periphery-yieldrepurchasefacility-clearinghouse-calculator "$CALCULATOR"
set_registry_addr olympus-proposal-yieldrepurchasefacility-v2-activator "$ACTIVATOR"
set_registry_addr external-tokens-usde "$USDE"
set_registry_addr external-tokens-susde "$SUSDE"

if [ "$DEPLOY_ONLY" = "true" ]; then
    log "Deployment rehearsal passed (--deploy-only)."
    exit 0
fi

rehearse_kernel_setup
rehearse_readiness
rehearse_launch
rehearse_deactivate_v1
rehearse_reconcile
rehearse_asset_status
rehearse_facility_lifecycle
rehearse_oracle
rehearse_sell_shares
print_final_state

log "Rehearsal passed."
