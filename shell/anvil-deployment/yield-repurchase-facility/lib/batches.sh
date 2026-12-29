# SPDX-FileCopyrightText: Olympus Association
# SPDX-License-Identifier: Unlicense

# shellcheck shell=bash
# The rehearsal of the multisig batches of the YieldRepurchaseFacilityV2 stack and of the
# BackingOracle pair, as phases that run.sh calls in order after the deployment. Every entry
# point runs on the fork: with a state change, again on the converged state, and with the
# precondition failures the phase names. lib/common.sh provides the helpers.

SETUP_BATCH="YieldRepurchaseFacilityV2SetupBatch"
YRF_BATCH="YieldRepurchaseFacilityV2Batch"
YRF_TIMELOCK_BATCH="YieldRepurchaseFacilityV2ConfigTimelockBatch"
ORACLE_BATCH="BackingOracleBatch"
ORACLE_TIMELOCK_BATCH="BackingOracleConfigTimelockBatch"
KERNEL_BATCH="KernelBatch"
ENABLER_BATCH="EnablerBatch"

YRF_KEY="olympus.config.YieldRepurchaseFacilityV2"
BACKING_KEY="olympus.config.BackingOracle.backing"
ACTIVATOR_KEY="olympus.proposals.YieldRepurchaseFacilityV2Activator"
FACILITY_KEY="olympus.policies.YieldRepurchaseFacilityV2"

# The args example of the repository that activates the six policies of the stack through
# KernelBatch.sendActions.
ACTIVATE_STACK_ARGS="src/scripts/ops/batches/args/KernelBatch_sendActions_yieldRepurchaseFacilityV2.json"

# The action names of KernelBatch.sendActions that the rehearsal uses.
KERNEL_ACTIVATE_POLICY="activatePolicy"
KERNEL_DEACTIVATE_POLICY="deactivatePolicy"

# The storage slot of the facility that holds the vault => ReserveAsset mapping, the first member
# of its registry (forge inspect YieldRepurchaseFacilityV2 storageLayout).
ASSET_CONFIGS_SLOT=13
# The storage slot of the facility that holds the address of its task, alone in the slot.
TASK_SLOT=21

# The value getPeriodicTaskIndex of the Heart returns for an address that is no periodic task.
NO_TASK_INDEX=115792089237316195423570985008687907853269984665640564039457584007913129639935

# The epoch counter of the facility wraps to zero at this value, on the beat of the weekly reset.
EPOCH_LENGTH=21

# The logs of the beats of the last rehearse_beats, one JSON object per line. A file, since the
# logs of a week of beats exceed the length of a command line.
BEAT_LOGS="$LOG_DIR/beats.log"

# The lines the listing of the queue prints for an action that a reconciliation leaves in place:
# whether the plan needs its keys, then what the dry run of its execution says.
PLANNED_EXECUTES="Part of this plan: carries a planned change, which is not queued again while this action holds its keys; any address can execute it in its window, unless"
UNPLANNED="Not in this plan: holds its keys until it executes or is cancelled;"
UNPLANNED_EXECUTES="$UNPLANNED any address can execute it in its window, unless"

# expect_no_failed_dry_run <label>: the listing of the last reconciliation reports no action as
# stale or as failing its dry run.
expect_no_failed_dry_run() {
    reject_log_line "STALE:" "$1 lists no stale action"
    reject_log_line "Cannot be executed:" "$1 lists no action that fails its dry run"
}

# load_stack: the addresses of the deployed stack and of its neighbours, from env.json.
load_stack() {
    KERNEL="$(env_value olympus.Kernel)"
    ORACLE="$(env_value olympus.policies.BackingOracle)"
    ORACLE_TIMELOCK="$(env_value olympus.policies.BackingOracleConfigTimelock)"
    CONFIG="$(env_value olympus.policies.YieldRepurchaseFacilityV2Config)"
    TIMELOCK="$(env_value olympus.policies.YieldRepurchaseFacilityV2ConfigTimelock)"
    FACILITY="$(env_value olympus.policies.YieldRepurchaseFacilityV2)"
    TASK="$(env_value olympus.policies.YieldRepurchaseFacilityV2Task)"
    LENS="$(env_value olympus.periphery.YieldRepurchaseFacilityV2Lens)"
    CALCULATOR="$(env_value olympus.periphery.YieldRepurchaseFacilityV2ClearinghouseCalculator)"
    V1="$(env_value olympus.policies.YieldRepurchaseFacility)"
    TREASURY="$(env_value olympus.modules.OlympusTreasury)"
    AUCTIONEER="$(env_value external.bond-protocol.BondFixedTermAuctioneer)"
    ACTIVATOR="$(env_value "$ACTIVATOR_KEY")"
    HEART="$(env_value olympus.policies.OlympusHeart)"
    OCG_TIMELOCK="$(env_value olympus.governance.Timelock)"
    DAO_MS="$(env_value olympus.multisig.dao)"
    USDS="$(env_value external.tokens.USDS)"
    SUSDS="$(env_value external.tokens.sUSDS)"
    USDE="$(env_value external.tokens.USDe)"
    SUSDE="$(env_value external.tokens.sUSDe)"
    WETH="$(env_value external.tokens.WETH)"
    local pair
    for pair in "KERNEL:$KERNEL" "ORACLE:$ORACLE" "ORACLE_TIMELOCK:$ORACLE_TIMELOCK" \
        "CONFIG:$CONFIG" "TIMELOCK:$TIMELOCK" "FACILITY:$FACILITY" "TASK:$TASK" "LENS:$LENS" \
        "CALCULATOR:$CALCULATOR" "V1:$V1" "TREASURY:$TREASURY" "AUCTIONEER:$AUCTIONEER" "ACTIVATOR:$ACTIVATOR" "HEART:$HEART" \
        "OCG_TIMELOCK:$OCG_TIMELOCK" "DAO_MS:$DAO_MS" "USDS:$USDS" "SUSDS:$SUSDS" "USDE:$USDE" \
        "SUSDE:$SUSDE" "WETH:$WETH"; do
        require_addr "${pair#*:}" "${pair%%:*}"
    done
}

# replay_proposal <log-suffix>: builds YieldRepurchaseFacilityV2Proposal against the fork, runs
# it through the governor in a snapshot, and sends its actions one by one from the impersonated
# OCG timelock (src/scripts/proposals/executeOnAnvilFork.sh). The log path goes to
# LAST_BATCH_LOG. The deploy profile is the one src/scripts/proposals/submitProposal.sh submits
# a proposal with.
replay_proposal() {
    LAST_BATCH_LOG="$LOG_DIR/proposal$1.log"
    (
        cd "$REPO_ROOT" || exit
        set -o pipefail
        RPC_URL="$RPC" FOUNDRY_PROFILE=deploy src/scripts/proposals/executeOnAnvilFork.sh \
            --file src/proposals/YieldRepurchaseFacilityV2Proposal.sol \
            --contract YieldRepurchaseFacilityV2ProposalScript 2>&1 | tee "$LAST_BATCH_LOG"
    )
}

# expect_enabled <true|false> <label:address>...: isEnabled() of each policy.
expect_enabled() {
    local expected="$1" pair
    shift
    for pair in "$@"; do
        expect "${pair%%:*}.isEnabled()" "$(call "${pair#*:}" 'isEnabled()(bool)')" "$expected"
    done
}

# readiness <GREEN|RED> <log-suffix>: runs the readiness report and requires the verdict.
readiness() {
    LAST_BATCH_LOG="$LOG_DIR/readiness-$2.log"
    step "Readiness report (expected $1)"
    (
        cd "$REPO_ROOT" || exit
        set -o pipefail
        FOUNDRY_PROFILE=multisig forge script \
            "./src/scripts/ops/batches/${SETUP_BATCH}.sol:${SETUP_BATCH}" \
            --sig "checkReadiness()" --rpc-url "$RPC" -vvv 2>&1 | tee "$LAST_BATCH_LOG"
    ) || die "the readiness report did not complete; see $LAST_BATCH_LOG"
    grep -q "READINESS RESULT mainnet: $1" "$LAST_BATCH_LOG" ||
        die "the readiness report was expected to be $1; see $LAST_BATCH_LOG"
    log "OK: the readiness report is $1"
}

# asset_config <vault>: the ReserveAsset of a registered vault, its members separated by ", ".
asset_config() {
    cast call "$FACILITY" \
        'getAssetConfig(address)((address,address,address,uint8,bool,bool,bool,uint256,uint128,uint128,uint256,uint256,uint256,uint256))' \
        "$1" --rpc-url "$RPC" | tr -d '()'
}

# asset_member <vault> <position>: one member of the ReserveAsset of a registered vault, by its
# position in the struct, counted from one.
asset_member() {
    asset_config "$1" | awk -F', ' -v n="$2" '{print $n}' | awk '{print $1}'
}

# sells_shares <vault>: the fifth member of ReserveAsset.
sells_shares() {
    asset_member "$1" 5
}

# async_redeem_flag <vault>: the seventh member of ReserveAsset.
async_redeem_flag() {
    asset_member "$1" 7
}

# write_async_redeem_flag <vault>: sets the asyncRedeem flag of a registered vault in the storage
# of the facility. The reserve, its decimals and the three flags share the third slot of a
# ReserveAsset; asyncRedeem is byte 23, counted from the lowest one. The other members have to
# read the same afterwards.
write_async_redeem_flag() {
    local base slot word before
    before="$(asset_config "$1" | awk -F', ' -v OFS=', ' '{$7 = "true"; print}')"
    base="$(cast index address "$1" "$ASSET_CONFIGS_SLOT")"
    # The last 15 hex digits fit the shell arithmetic; the slot is the base plus two.
    slot="${base:0:51}$(printf '%015x' "$((16#${base:51} + 2))")"
    word="$(cast storage "$FACILITY" "$slot" --rpc-url "$RPC")"
    [ "${#slot}" = 66 ] && [ "${#word}" = 66 ] && [ "${word:18:2}" = "00" ] ||
        die "slot $slot of the facility does not hold a cleared asyncRedeem flag: $word"
    cast rpc --rpc-url "$RPC" anvil_setStorageAt "$FACILITY" "$slot" "${word:0:18}01${word:20}" > /dev/null
    expect "asset configuration of $1 with the asyncRedeem flag" "$(asset_config "$1")" "$before"
}

# clearinghouse_yield_cap <vault>: the ninth member of ReserveAsset.
clearinghouse_yield_cap() {
    asset_member "$1" 9
}

# weekly_yield_cap <vault>: the tenth member of ReserveAsset.
weekly_yield_cap() {
    asset_member "$1" 10
}

# next_yield <vault>: the stored next yield of a registered vault, the thirteenth member of
# ReserveAsset.
next_yield() {
    asset_member "$1" 13
}

# status_index <default|included|excluded>: the value of the ClearinghouseStatus enum of the
# facility for a status name of env.json.
status_index() {
    case "$1" in
        default) echo 0 ;;
        included) echo 1 ;;
        excluded) echo 2 ;;
        *) die "unknown Clearinghouse status '$1' in env.json" ;;
    esac
}

# clearinghouse_status <address>: the status of a Clearinghouse on the facility, as the value
# of the enum, and the reserve of its inclusion, as "<status> <reserve>".
clearinghouse_status() {
    cast call "$FACILITY" 'clearinghouseStatus(address)(uint8,address)' "$1" --rpc-url "$RPC" |
        awk 'NR == 1 { status = $1 } NR == 2 { reserve = $1 } END { print status, reserve }'
}

# expect_declared_clearinghouse <index>: the Clearinghouse at an index of the clearinghouses of
# env.json carries on the facility the status env.json declares for it, and the reserve of its
# inclusion: the token its `reserve` key names, or the zero address without that key.
expect_declared_clearinghouse() {
    local index="$1" address status reserve_name reserve live
    address="$(env_value "$YRF_KEY.clearinghouses.$index.address")"
    status="$(env_value "$YRF_KEY.clearinghouses.$index.status")"
    reserve_name="$(env_value "$YRF_KEY.clearinghouses.$index.reserve")"
    reserve="$ZERO_ADDRESS"
    if [ -n "$reserve_name" ]; then
        reserve="$(env_value "external.tokens.$reserve_name")"
    fi
    live="$(clearinghouse_status "$address")"
    expect "status of clearinghouses[$index] on the facility ($status)" \
        "${live%% *}" "$(status_index "$status")"
    expect "reserve of the inclusion of clearinghouses[$index]" "${live#* }" "$reserve"
}

# counted_clearinghouses <reserve>: the number of Clearinghouses the calculator counts for a
# reserve and the length of the registry it walks, as "<counted> <registryLength>", for one
# week.
counted_clearinghouses() {
    local chreg
    # The keycode CHREG as bytes5
    chreg="$(call "$KERNEL" 'getModuleForKeycode(bytes5)(address)' 0x4348524547)"
    cast call "$CALCULATOR" \
        'reserveInterest(address,address,address,uint256)(uint256,uint256,uint256)' \
        "$FACILITY" "$chreg" "$1" 604800 --rpc-url "$RPC" |
        awk 'NR == 2 { counted = $1 } NR == 3 { length_ = $1 } END { print counted, length_ }'
}

# exclude_args <file-name> <clearinghouse>: an args file of queueExcludeClearinghouse.
exclude_args() {
    write_args "$1" \
        "{\"functions\": [{\"name\": \"queueExcludeClearinghouse\", \"args\": {\"clearinghouse\": \"$2\"}}]}"
}

# action_args <function> <id>: an args file that names one action id for a cancellation or an
# execution.
action_args() {
    write_args "$1-$2" "{\"functions\": [{\"name\": \"$1\", \"args\": {\"actionId\": $2}}]}"
}

# queued_action_member <timelock> <id> <position>: one member of a QueuedAction of a timelock,
# by its position in the struct, counted from one: the proposer, the times of the queueing, of
# the end of the delay and of the end of the execution window, the executed and the cancelled
# flag.
queued_action_member() {
    cast call "$1" \
        'getQueuedAction(uint64)((address,uint48,uint48,uint48,bool,bool,(address,bytes4,bytes)[]))' \
        "$2" --rpc-url "$RPC" | tr -d '()' | awk -F', ' -v n="$3" '{print $n}' | awk '{print $1}'
}

# targets_args <function> <file-name> <target>...: an args file that lists the targets of
# EnablerBatch.reEnable (addresses).
targets_args() {
    local fn="$1" name="$2"
    shift 2
    write_args "$name" "$(jq -cn --arg fn "$fn" \
        '{functions: [{name: $fn, args: {targets: $ARGS.positional}}]}' --args "$@")"
}

# kernel_actions_args <file-name> <action> <env-key>...: an args file of
# KernelBatch.sendActions that applies one Kernel action to every env.json key, in order.
kernel_actions_args() {
    local name="$1" action="$2"
    shift 2
    write_args "$name" "$(jq -cn --arg action "$action" \
        '{functions: [{name: "sendActions", args: {actions: [$ARGS.positional[] | {action: $action, target: .}]}}]}' \
        --args "$@")"
}

# expect_kernel_validated <label>: the last run of KernelBatch compared the Kernel state after
# the simulation with its actions (KernelBatch._validateKernelActions).
expect_kernel_validated() {
    expect_log_line "Post-batch validation passed" "$1 validated the Kernel state after the simulation"
}

# disable_args <file-name> <address>...: an args file of EnablerBatch.disableEmergency, with an
# empty payload for every target.
disable_args() {
    local name="$1"
    shift
    write_args "$name" "$(jq -cn \
        '{functions: [{name: "disableEmergency", args: {targets: $ARGS.positional, data: [$ARGS.positional[] | "0x"]}}]}' \
        --args "$@")"
}

# section_failures <title>: the number of [FAIL] lines of one section of the last readiness
# report.
section_failures() {
    awk -v title="-- $1 --" '
        index($0, title) { inside = 1; next }
        inside && / -- .* --$/ { inside = 0 }
        inside && /\[FAIL\]/ { count++ }
        END { print count + 0 }' "$LAST_BATCH_LOG"
}

# ========== HEART BEATS ========== #

# heart_index <address>: the index of an address among the periodic tasks of the Heart, or
# NO_TASK_INDEX.
heart_index() {
    call "$HEART" 'getPeriodicTaskIndex(address)(uint256)' "$1"
}

# beat_event_count <emitter> <event-signature>: how many events of the last rehearse_beats the
# emitter emitted.
beat_event_count() {
    jq -s --arg emitter "$(lower "$1")" --arg topic "$(cast sig-event "$2")" \
        '[.[] | select((.address | ascii_downcase) == $emitter and .topics[0] == $topic)] | length' \
        "$BEAT_LOGS"
}

# rehearse_beats <label> <count> <ran|skipped|silent> [error-signature]: sends beats of the live
# Heart, one transaction each with the gas limit SEND_GAS_LIMIT, as soon as each is due. The beats
# run in a snapshot of the fork, which is reverted afterwards, so that they move neither the
# clock nor the state of the phases that follow. Every beat has to succeed and to move the time of
# the last beat. The outcome for the facility:
#   ran      its epoch moves by one in every beat, and the task emits no ExecutionSkipped;
#   skipped  its epoch stays, and the task emits ExecutionSkipped in every beat with the error of
#            the signature as its reason;
#   silent   its epoch stays, and the task emits nothing.
rehearse_beats() {
    local label="$1" count="$2" outcome="$3" error="${4:-}"
    local snapshot start frequency epoch expected due i receipt gas heaviest=0 skips reasons
    step "Beats of the live Heart: $label ($count, expected: $outcome)"
    snapshot="$(fork_snapshot)"
    start="$(block_timestamp)"
    frequency="$(call "$HEART" 'frequency()(uint48)')"
    expected="$(call "$FACILITY" 'epoch()(uint48)')"
    # Dated ahead of the last beat, the answers of the feeds are fresh in all of them.
    refresh_price_feeds "$((start + (count + 1) * frequency))"

    : > "$BEAT_LOGS"
    for ((i = 1; i <= count; i++)); do
        due="$(($(call "$HEART" 'lastBeat()(uint48)') + frequency))"
        if [ "$(block_timestamp)" -lt "$due" ]; then
            cast rpc --rpc-url "$RPC" evm_setNextBlockTimestamp "$due" > /dev/null
        fi
        receipt="$(cast send "${TX_FLAG_ARGS[@]}" "$HEART" 'beat()' --rpc-url "$RPC" \
            --from "$DEPLOYER_ADDR" --unlocked --gas-limit "$SEND_GAS_LIMIT" --json)" ||
            die "$label: beat $i was not sent"
        [ "$(jq -r '.status' <<< "$receipt")" = "0x1" ] ||
            die "$label: beat $i reverted (transaction $(jq -r '.transactionHash' <<< "$receipt"))"
        gas="$(($(jq -r '.gasUsed' <<< "$receipt")))"
        [ "$gas" -le "$heaviest" ] || heaviest="$gas"
        jq -c '.logs[]' <<< "$receipt" >> "$BEAT_LOGS"
        [ "$(call "$HEART" 'lastBeat()(uint48)')" -ge "$due" ] ||
            die "$label: beat $i did not move the time of the last beat"
        [ "$outcome" != "ran" ] || expected="$(((expected + 1) % EPOCH_LENGTH))"
        epoch="$(call "$FACILITY" 'epoch()(uint48)')"
        [ "$epoch" = "$expected" ] ||
            die "$label: the epoch of the facility is $epoch after beat $i, expected $expected"
    done
    expect "epoch of the facility after $count beats" "$epoch" "$expected"

    skips="$(beat_event_count "$TASK" 'ExecutionSkipped(bytes,uint256)')"
    if [ "$outcome" = "skipped" ]; then
        expect "ExecutionSkipped events of the task" "$skips" "$count"
        # The data of the event: the offset of the reason, the gas limit, the length of the
        # reason and the reason, which starts with the selector of the error.
        reasons="$(jq -s -r --arg topic "$(cast sig-event 'ExecutionSkipped(bytes,uint256)')" \
            '[.[] | select(.topics[0] == $topic) | "0x" + .data[194:202]] | unique | join(",")' \
            "$BEAT_LOGS")"
        expect "reason of ExecutionSkipped ($error)" "$reasons" "$(cast sig "$error")"
    else
        expect "ExecutionSkipped events of the task" "$skips" 0
    fi
    log "The heaviest of the $count beats used $heaviest gas of the limit of $SEND_GAS_LIMIT"
    fork_revert "$snapshot"
    expect "block timestamp after the revert of the fork" "$(block_timestamp)" "$start"
}

# expect_healthy_cycles: the beats of the last rehearse_beats skipped no step of the facility and
# failed in none, and their daily cycles opened a market or found the price gate closed.
expect_healthy_cycles() {
    local signature markets closed
    for signature in 'WeeklyResetSkipped(address,bytes)' 'WeeklyResetDeferred(address,uint256,uint256)' \
        'DailyCycleSkipped(address,bytes)' 'OhmPurchasesProcessingSkipped(bytes)' \
        'PriceGateEvaluationFailed(bytes)' 'MarketCreationFailed(address,uint256,bytes)' \
        'MarketCloseFailed(address,uint256,bytes)' 'RedeemFailed(address,uint256,bytes)' \
        'ReserveWrapFailed(address,uint256,bytes)' 'ClearinghouseYieldFailed(address,address,bytes)'; do
        expect "${signature%%(*} events of the facility" "$(beat_event_count "$FACILITY" "$signature")" 0
    done
    markets="$(beat_event_count "$FACILITY" 'RepoMarket(address,uint256,address,uint256)')"
    closed="$(beat_event_count "$FACILITY" 'PriceGateClosed(uint256,uint256)')"
    [ "$((markets + closed))" -gt 0 ] || die "the beats opened no market and did not find the price gate closed"
    log "The beats opened $markets markets and found the price gate closed $closed times"
}

# write_named_task <address>: sets the task that the facility names, in its storage. On mainnet
# setTask, an admin call, accepts an active task of the facility only.
write_named_task() {
    local word
    word="$(cast storage "$FACILITY" "$TASK_SLOT" --rpc-url "$RPC")"
    [ "$(lower "0x${word:26}")" = "$(lower "$TASK")" ] && [ "${word:2:24}" = "000000000000000000000000" ] ||
        die "slot $TASK_SLOT of the facility does not hold the address of the task alone: $word"
    cast rpc --rpc-url "$RPC" anvil_setStorageAt "$FACILITY" \
        "$(printf '0x%064x' "$TASK_SLOT")" "0x000000000000000000000000${1:2}" > /dev/null
    expect "facility.task() after the write" "$(call "$FACILITY" 'task()(address)')" "$1"
}

# expect_replaced_shares_warning <label>: the last run of returnFundsToTreasuryEmergencyMS names
# the balances the sweep does not cover.
expect_replaced_shares_warning() {
    expect_log_line "WARNING: returnFundsToTreasury moves OHM and the share token and the reserve of each registered vault only." \
        "$1 warns that the shares of a replaced vault stay on the facility"
}

# ========== 8. KERNEL ACTIVATION ========== #

rehearse_kernel_setup() {
    step "8. Kernel activation (DAO MS as the Kernel executor)"
    local pair
    # The batches that follow the launch refuse to run before it.
    run_batch_expect_fail "$SETUP_BATCH" deactivateV1 dao "v1.2 is not shut down" "" "-before-launch"
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" reconcile dao \
        "the configuration policy is bound to the facility" "" "-before-launch"

    # The readiness report gates the activation: its Deployment section, the comparison of the
    # deployment with env.json, has to be green before the Kernel batch is signed. The report
    # itself is red, on what is still to be done: the six activations, the callback
    # authorization, and the preconditions of the activator, which stop at the first of them.
    readiness RED before-activation
    expect "[FAIL] lines of the Deployment section" "$(section_failures "Deployment")" 0
    expect "[FAIL] lines of the Kernel and roles section" "$(section_failures "Kernel and roles")" 6
    expect "[FAIL] lines of the Bond Protocol section" "$(section_failures "Bond Protocol")" 1
    expect "[FAIL] lines of the Activator section" "$(section_failures "Activator")" 1
    expect_log_line "[FAIL] checkPreconditions() of the activator reverts with PolicyNotActive" \
        "the activator names the missing activation"
    [ "$(grep -c '\[FAIL\]' "$LAST_BATCH_LOG")" = "8" ] ||
        die "the readiness report before the activation carries other failures; see $LAST_BATCH_LOG"

    # An owner other than the Kernel executor is refused by the Kernel in the simulation.
    run_batch_expect_fail "$KERNEL_BATCH" sendActions emergency \
        "Kernel_OnlyExecutor" "$ACTIVATE_STACK_ARGS" "-not-executor" false

    # The six policies of the args example in one batch; after the simulation the batch
    # compares the Kernel state with its actions. KernelBatch does not skip a policy that is
    # active already: a second run is refused by the Kernel in the simulation.
    run_batch "$KERNEL_BATCH" sendActions dao "$ACTIVATE_STACK_ARGS"
    expect_non_empty_batch "KernelBatch.sendActions (the six policies)"
    expect_kernel_validated "KernelBatch.sendActions (the six policies)"
    expect_heartbeat_validated "KernelBatch.sendActions"
    run_batch_expect_fail "$KERNEL_BATCH" sendActions dao \
        "Kernel_PolicyAlreadyActivated" "$ACTIVATE_STACK_ARGS" "-rerun"

    for pair in "oracle:$ORACLE" "oracleTimelock:$ORACLE_TIMELOCK" "config:$CONFIG" \
        "timelock:$TIMELOCK" "facility:$FACILITY" "task:$TASK"; do
        expect "kernel.isPolicyActive(${pair%%:*})" \
            "$(call "$KERNEL" 'isPolicyActive(address)(bool)' "${pair#*:}")" true
    done
    expect_enabled false "oracle:$ORACLE" "oracleTimelock:$ORACLE_TIMELOCK" "config:$CONFIG" \
        "timelock:$TIMELOCK" "facility:$FACILITY"
}

# ========== 9. READINESS AND THE CALLBACK ========== #

rehearse_readiness() {
    step "9. Readiness report and the market callback authorization"
    readiness RED before-callback
    expect_log_line "[FAIL] the facility is authorized as a market callback" \
        "the report is red on the missing callback authorization"
    expect_log_line "[FAIL] checkPreconditions() of the activator reverts with CallbackNotAuthorized" \
        "the activator names the missing callback authorization"
    [ "$(grep -c '\[FAIL\]' "$LAST_BATCH_LOG")" = "2" ] ||
        die "the readiness report carries other failures; see $LAST_BATCH_LOG"

    # The build of the proposal fails closed on the same precondition.
    step "Negative: the proposal build must fail before the callback authorization"
    if replay_proposal "-before-callback" > /dev/null; then
        die "the proposal build was expected to fail; see $LAST_BATCH_LOG"
    fi
    grep -q "CallbackNotAuthorized" "$LAST_BATCH_LOG" ||
        die "the proposal did not fail on the callback authorization; see $LAST_BATCH_LOG"
    log "OK: the proposal build fails on the missing callback authorization"

    "$HARNESS_DIR/callback-auth.sh" --port "$PORT"
    LAST_BATCH_LOG="$LOG_DIR/batch-${SETUP_BATCH}-setCallbackAuthStatus.log"
    expect_non_empty_batch "setCallbackAuthStatus (the Safe that owns the auctioneer)"
    "$HARNESS_DIR/callback-auth.sh" --port "$PORT"
    expect_empty_batch "setCallbackAuthStatus re-run"

    readiness GREEN after-callback
    expect_log_line "[TODO] verify before the proposal contracts are deployed: $BACKING_KEY" \
        "the report lists the values to verify again"
    expect_log_line "[TODO] verify before the proposal contracts are deployed: $YRF_KEY.taskGasReserve = $TASK_GAS_RESERVE" \
        "the report lists the gas reserve of the task among them"
    expect_log_line "[TODO] verify before the proposal contracts are deployed: $YRF_KEY.taskSkipDelay = $TASK_SKIP_DELAY" \
        "the report lists the skip delay of the task among them"
    expect_log_line "[ OK ] the task of the v2 facility is not a periodic task of the Heart yet" \
        "the Heart section reads the task of the facility"
    expect_log_line "[ OK ] checkPreconditions() of the activator passes" \
        "the report runs the preconditions of the activator"
    # With an activator recorded, the Clearinghouses section compares its list with the CHREG
    # registry, which the build of the proposal requires to be equal.
    expect_log_line "[ OK ] the activator lists exactly the " \
        "the Clearinghouses section compares the list of the activator with the CHREG registry"

    # The launch requires USDe and sUSDe in the PRICE module, and a price of OHM in the reserve
    # of each vault.
    local name
    for name in USDe sUSDe; do
        expect_log_line "[ OK ] $name is approved in the PRICE module" \
            "the PRICE section reads the approval of $name"
    done
    for name in sUSDS sUSDe; do
        expect_log_line "[ OK ] asset $name: the PRICE module prices OHM in the reserve at " \
            "the Assets section prices OHM in the reserve of $name"
    done
    expect_log_line "[ OK ] the stored next yield of v1.2, " \
        "the Assets section compares the next yield of v1.2 with the weekly yield cap of sUSDS"

    # The report as it runs before the activator is deployed: env.json has no key for it, and
    # the activator section fails on its absence.
    delete_env_value "$ACTIVATOR_KEY"
    readiness RED without-activator
    expect_log_line "[FAIL] the activator is recorded in env.json and advertises IYieldRepurchaseFacilityV2Activator" \
        "the activator section fails on the missing activator"
    # Without an activator, the Clearinghouses section compares env.json with the registry.
    expect_log_line "[ OK ] env.json declares exactly the " \
        "the Clearinghouses section compares env.json with the CHREG registry"
    [ "$(grep -c '\[FAIL\]' "$LAST_BATCH_LOG")" = "1" ] ||
        die "the readiness report without the activator carries other failures; see $LAST_BATCH_LOG"
    set_env_value "$ACTIVATOR_KEY" "\"$ACTIVATOR\""
}

# ========== 10. LAUNCH ========== #

# price_data_hash <PRICE> <asset>: the hash of the encoded data the PRICE module holds for the
# asset. A read that fails stops the run, and so does an empty answer, which cast prints as 0x
# with a zero exit status for an address without code: the hash of either would compare equal
# before and after the launch.
price_data_hash() {
    local data
    data="$(call "$1" 'getAssetData(address)' "$2")" ||
        die "PRICE.getAssetData($2) at '$1' could not be read"
    case "$data" in
        "" | 0x) die "PRICE.getAssetData($2) at '$1' returned no data" ;;
    esac
    cast keccak "$data"
}

rehearse_launch() {
    step "10. Launch: replay of YieldRepurchaseFacilityV2Proposal from the OCG timelock"
    local delay v1_epoch v1_next_yield v1_index price usde_data susde_data role holder pair index

    # The cycle state of v1.2 that the launch carries over, read before it.
    v1_epoch="$(call "$V1" 'epoch()(uint48)')"
    v1_next_yield="$(call "$V1" 'nextYield()(uint256)')"
    v1_index="$(heart_index "$V1")"
    log "v1.2 before the launch: epoch $v1_epoch, nextYield $v1_next_yield, Heart task index $v1_index"
    # The hash of the data the PRICE module holds for USDe and for sUSDe, which the launch leaves
    # as they are.
    price="$(call "$KERNEL" 'getModuleForKeycode(bytes5)(address)' 0x5052494345)"
    usde_data="$(price_data_hash "$price" "$USDE")"
    susde_data="$(price_data_hash "$price" "$SUSDE")"

    # The script first runs the proposal through the governor in a snapshot, where the clock
    # passes the timelock delay: the answers of the feeds are dated ahead of that, so that
    # they are fresh in the snapshot and in the transactions that follow.
    delay="$(call "$OCG_TIMELOCK" 'delay()(uint256)')"
    refresh_price_feeds "$(($(block_timestamp) + delay + 3600))"

    replay_proposal "" || die "the proposal replay failed; see $LAST_BATCH_LOG"
    grep -q "Proposal executed successfully" "$LAST_BATCH_LOG" ||
        die "the proposal replay did not complete; see $LAST_BATCH_LOG"
    # Every answer goes back to the block timestamp.
    refresh_price_feeds

    expect "activator.isActivated()" "$(call "$ACTIVATOR" 'isActivated()(bool)')" true
    expect_enabled true "oracle:$ORACLE" "oracleTimelock:$ORACLE_TIMELOCK" "config:$CONFIG" \
        "timelock:$TIMELOCK" "facility:$FACILITY"
    expect "oracle.backing()" "$(call "$ORACLE" 'backing()(uint256)')" "$(env_value "$BACKING_KEY")"
    expect "config.facility()" "$(call "$CONFIG" 'facility()(address)')" "$FACILITY"
    expect "facility.configurator()" "$(call "$FACILITY" 'configurator()(address)')" "$CONFIG"
    expect "config.configOperator()" "$(call "$CONFIG" 'configOperator()(address)')" "$TIMELOCK"
    expect "oracle.configOperator()" "$(call "$ORACLE" 'configOperator()(address)')" "$ORACLE_TIMELOCK"
    expect "facility.backingVault()" "$(call "$FACILITY" 'backingVault()(address)')" "$SUSDS"
    expect "facility.clearinghouseCalculator()" \
        "$(call "$FACILITY" 'clearinghouseCalculator()(address)')" "$CALCULATOR"
    for pair in "sUSDS:$SUSDS" "sUSDe:$SUSDE"; do
        expect "Clearinghouse yield cap of ${pair%%:*}" "$(clearinghouse_yield_cap "${pair#*:}")" \
            "$(env_value "$YRF_KEY.assets.${pair%%:*}.clearinghouseYieldCap")"
        expect "weekly yield cap of ${pair%%:*}" "$(weekly_yield_cap "${pair#*:}")" \
            "$(env_value "$YRF_KEY.assets.${pair%%:*}.weeklyYieldCap")"
    done
    # The three Clearinghouses carry the statuses of env.json, and the calculator counts each
    # of them for USDS: the included ones by their inclusion, the one with the default status
    # by the reserve it names.
    for index in 0 1 2; do
        expect_declared_clearinghouse "$index"
    done
    expect "Clearinghouses counted for USDS and the registry length" \
        "$(counted_clearinghouses "$USDS")" "3 3"
    expect "Clearinghouses counted for USDe and the registry length" \
        "$(counted_clearinghouses "$USDE")" "0 3"
    expect "facility.getVaults() length" \
        "$(cast call "$FACILITY" 'getVaults()(address[])' --rpc-url "$RPC" | tr -d '[] ' | tr ',' '\n' | grep -c .)" 2

    # The weekly cycle of v1.2 continues in the facility.
    expect "v1.2 isShutdown()" "$(call "$V1" 'isShutdown()(bool)')" true
    expect "facility.epoch()" "$(call "$FACILITY" 'epoch()(uint48)')" "$v1_epoch"
    expect "facility.isCycleSeedable()" "$(call "$FACILITY" 'isCycleSeedable()(bool)')" false
    expect "next yield of sUSDS" "$(next_yield "$SUSDS")" "$v1_next_yield"
    expect "USDS balance of v1.2" "$(call "$USDS" 'balanceOf(address)(uint256)' "$V1")" 0
    expect "sUSDS balance of v1.2" "$(call "$SUSDS" 'balanceOf(address)(uint256)' "$V1")" 0
    # The Heart calls the task of the facility, in the place of v1.2, and not the facility.
    expect "facility.task()" "$(call "$FACILITY" 'task()(address)')" "$TASK"
    expect "Heart task index of the task" "$(heart_index "$TASK")" "$v1_index"
    expect "Heart task index of the facility" "$(heart_index "$FACILITY")" "$NO_TASK_INDEX"
    expect "Heart task index of v1.2" "$(heart_index "$V1")" "$NO_TASK_INDEX"

    for pair in "USDe:$USDE" "sUSDe:$SUSDE"; do
        expect "PRICE.isAssetApproved(${pair%%:*})" \
            "$(call "$price" 'isAssetApproved(address)(bool)' "${pair#*:}")" true
    done
    expect "hash of PRICE.getAssetData(USDe) after the launch" \
        "$(price_data_hash "$price" "$USDE")" "$usde_data"
    expect "hash of PRICE.getAssetData(sUSDe) after the launch" \
        "$(price_data_hash "$price" "$SUSDE")" "$susde_data"

    # Roles: the DAO MS operates the stack, the activator keeps nothing, loop_daddy is gone.
    for role in yrf_admin backing_admin; do
        expect "DAO MS holds $role" "$(has_role "$DAO_MS" "$role")" true
    done
    for role in admin loop_daddy; do
        expect "activator holds $role" "$(has_role "$ACTIVATOR" "$role")" false
    done
    for pair in "DAO MS:$DAO_MS" "OCG timelock:$OCG_TIMELOCK"; do
        holder="${pair#*:}"
        expect "${pair%%:*} holds loop_daddy" "$(has_role "$holder" loop_daddy)" false
    done

    # A second build finds the activator used up.
    step "Negative: the proposal build must fail after the launch"
    if replay_proposal "-after-launch" > /dev/null; then
        die "the proposal build was expected to fail after the launch; see $LAST_BATCH_LOG"
    fi
    grep -q "AlreadyActivated" "$LAST_BATCH_LOG" ||
        die "the second proposal build did not fail on the used activator; see $LAST_BATCH_LOG"
    log "OK: the proposal cannot be built a second time"

    # A week of beats: seven daily cycles and one weekly reset, which counts the three
    # Clearinghouses for sUSDS.
    rehearse_beats "a week after the launch" "$EPOCH_LENGTH" ran
    expect_healthy_cycles
    expect "ClearinghouseYieldCredited events of the facility" \
        "$(beat_event_count "$FACILITY" 'ClearinghouseYieldCredited(address,uint256,uint256,uint256)')" 1
}

# ========== 11. DEACTIVATION OF V1.2 ========== #

rehearse_deactivate_v1() {
    step "11. Deactivate YieldRepurchaseFacility v1.2 in the Kernel (DAO MS)"
    run_batch "$SETUP_BATCH" deactivateV1 dao
    expect_non_empty_batch "deactivateV1"
    expect_heartbeat_validated "deactivateV1"
    expect "kernel.isPolicyActive(v1.2)" "$(call "$KERNEL" 'isPolicyActive(address)(bool)' "$V1")" false
    run_batch "$SETUP_BATCH" deactivateV1 dao "" "-rerun"
    expect_empty_batch "deactivateV1 re-run"
}

# ========== 12. RECONCILIATION THROUGH THE CONFIG TIMELOCK ========== #

rehearse_reconcile() {
    step "12. Reconcile the facility through its config timelock (DAO MS as yrf_admin)"
    local delay grace cap clearinghouse_entry listed_args unlisted exclude_id
    delay="$(call "$TIMELOCK" 'timelockDelay()(uint48)')"
    # An address that the CHREG registry does not hold.
    unlisted="0x000000000000000000000000000000000000c0de"

    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-converged"
    expect_empty_batch "reconcile on the state of the launch"
    expect_log_line "No change needed" "reconcile reports the converged state"
    expect_log_count 2 "asyncRedeem flag: false" "reconcile prints the asyncRedeem flag of both vaults"

    # A field that only the admin role changes stops the run.
    grace="$(env_value "$YRF_KEY.gracePeriod")"
    set_env_value "$YRF_KEY.gracePeriod" "$((grace - 3600))"
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" reconcile dao \
        "only the admin role changes this field" "" "-admin-field"
    set_env_value "$YRF_KEY.gracePeriod" "$grace"
    cap="$(env_value "$YRF_KEY.assets.sUSDe.clearinghouseYieldCap")"
    set_env_value "$YRF_KEY.assets.sUSDe.clearinghouseYieldCap" '"1000000000000000000"'
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" reconcile dao \
        "the Clearinghouse yield cap of the asset sUSDe" "" "-clearinghouse-cap"
    set_env_value "$YRF_KEY.assets.sUSDe.clearinghouseYieldCap" "\"$cap\""
    cap="$(env_value "$YRF_KEY.assets.sUSDe.weeklyYieldCap")"
    set_env_value "$YRF_KEY.assets.sUSDe.weeklyYieldCap" '"1000000000000000000"'
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" reconcile dao \
        "the weekly yield cap of the asset sUSDe" "" "-weekly-cap"
    set_env_value "$YRF_KEY.assets.sUSDe.weeklyYieldCap" "\"$cap\""

    # A registry Clearinghouse that env.json does not declare stops the run.
    clearinghouse_entry="$(jq -c '.current.mainnet.olympus.config.YieldRepurchaseFacilityV2.clearinghouses[2]' \
        "$REPO_ROOT/$ENV_JSON")"
    set_env_value "$YRF_KEY.clearinghouses" "$(jq -c \
        '.current.mainnet.olympus.config.YieldRepurchaseFacilityV2.clearinghouses[0:2]' \
        "$REPO_ROOT/$ENV_JSON")"
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" reconcile dao \
        "of the CHREG registry is not declared in env.json" "" "-undeclared"
    set_env_value "$YRF_KEY.clearinghouses.2" "$clearinghouse_entry"
    # So does a declared Clearinghouse that the registry does not hold.
    set_env_value "$YRF_KEY.clearinghouses.3" \
        "{\"address\": \"$unlisted\", \"offset\": \"0\", \"status\": \"excluded\"}"
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" reconcile dao \
        "Clearinghouses, while the CHREG registry holds" "" "-not-in-registry"
    delete_env_value "$YRF_KEY.clearinghouses.3"

    # Four changes, each queued as its own action (actions 1 to 4 on a fresh timelock). The
    # first Clearinghouse of env.json is included by the launch; it is declared as excluded.
    set_env_value "$YRF_KEY.initialDiscount" '"40000000000000000"'
    set_env_value "$YRF_KEY.assets.sUSDe.yieldBuybackShare" '"500000000000000000"'
    [ "$(env_value "$YRF_KEY.clearinghouses.0.status")" = "included" ] ||
        die "the first Clearinghouse of env.json is expected to be declared as included"
    set_env_value "$YRF_KEY.clearinghouses.0.status" '"excluded"'
    delete_env_value "$YRF_KEY.clearinghouses.0.reserve"
    set_env_value "$YRF_KEY.clearinghouses.1.offset" '"1000000000000000000000"'
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-queue"
    expect_non_empty_batch "reconcile (queue four changes)"
    expect_log_line "Queued: increaseClearinghouseOffset" "reconcile queued the offset increase"
    expect_log_line "Queued: excludeClearinghouse" "reconcile queued the exclusion"
    expect_log_line "WARNING: the weekly resets that follow the execution of excludeClearinghouse" \
        "reconcile warns about excludeClearinghouse"
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-queue-rerun"
    expect_empty_batch "reconcile re-run"
    expect_log_line "Already queued as action" "reconcile leaves the pending actions alone"
    # The plan and the listing execute every pending action in a dry run, with the clock of the
    # script moved to the end of its delay.
    expect_log_count 4 "$PLANNED_EXECUTES" "the listing of reconcile finds the four actions executable"
    expect_no_failed_dry_run "the listing of reconcile"
    run_batch "$YRF_TIMELOCK_BATCH" executeReadyActions dao "" "-early"
    expect_empty_batch "executeReadyActions before the delay"
    expect_log_line "Not ready: executable at" "executeReadyActions reports the delayed actions"

    # env.json takes a pending change back: the run plans nothing for that key and cancels
    # nothing, and its listing reports the action that would still apply the change.
    set_env_value "$YRF_KEY.initialDiscount" "\"$(call "$FACILITY" 'initialDiscount()(uint256)')\""
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-conflict"
    expect_empty_batch "reconcile with a pending action that env.json no longer declares"
    expect_log_line "CONFLICT: sets an initial discount that differs from env.json" \
        "the listing of reconcile reports the conflict"
    expect_log_count 1 "$UNPLANNED_EXECUTES" \
        "the listing of reconcile finds the action outside the plan executable"
    expect_log_count 3 "$PLANNED_EXECUTES" "the listing of reconcile keeps the three others in the plan"
    expect_no_failed_dry_run "the listing of reconcile"

    # Another value for a pending change: a run of cancellations, then the replacement.
    set_env_value "$YRF_KEY.initialDiscount" '"50000000000000000"'
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-cancel-only"
    expect_non_empty_batch "reconcile (cancellation of the superseded action)"
    expect_log_line "Cancellations only: this run queues nothing" "reconcile holds its cancellation only"
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-requeue"
    expect_non_empty_batch "reconcile (queue the replacement)"

    warp "$((delay + 1))"
    # One action by its id through the entry point of TimelockBatchScript; a second execution
    # of it is refused by the timelock.
    run_batch "$YRF_TIMELOCK_BATCH" executeQueuedAction dao "$(action_args executeQueuedAction 2)"
    expect_non_empty_batch "executeQueuedAction (one action by id)"
    expect_heartbeat_validated "executeQueuedAction"
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" executeQueuedAction dao \
        "ActionAlreadyExecuted" "$(action_args executeQueuedAction 2)" "-again"
    # The listed ids next (two of the three remaining actions), then every remaining ready
    # action.
    listed_args="$(write_args execute-listed \
        '{"functions": [{"name": "executeReadyActions", "args": {"actionIds": [3, 4, 4]}}]}')"
    run_batch "$YRF_TIMELOCK_BATCH" executeReadyActions dao "$listed_args" "-listed"
    expect_non_empty_batch "executeReadyActions (listed ids)"
    expect_heartbeat_validated "executeReadyActions"
    expect_log_line "Considering the 2 listed action ids only" "executeReadyActions reads the listed ids"
    run_batch "$YRF_TIMELOCK_BATCH" executeReadyActions dao "" "-rest"
    expect_non_empty_batch "executeReadyActions (the remaining ready actions)"
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-after-execute"
    expect_empty_batch "reconcile after the execution"
    expect "facility.initialDiscount()" "$(call "$FACILITY" 'initialDiscount()(uint256)')" 50000000000000000
    expect "facility.clearinghouseOffset(v1.1)" "$(call "$FACILITY" 'clearinghouseOffset(address)(uint256)' \
        "$(env_value "$YRF_KEY.clearinghouses.1.address")")" 1000000000000000000000
    # The first Clearinghouse is excluded, and the calculator counts the two others for USDS.
    expect_declared_clearinghouse 0
    expect "Clearinghouses counted for USDS and the registry length" \
        "$(counted_clearinghouses "$USDS")" "2 3"

    # An excluded Clearinghouse that env.json includes again, or returns to the default status,
    # stops the run: both are admin calls.
    set_env_value "$YRF_KEY.clearinghouses.0.status" '"included"'
    set_env_value "$YRF_KEY.clearinghouses.0.reserve" '"USDS"'
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" reconcile dao \
        "is declared as included to USDS" "" "-clearinghouse-included"
    delete_env_value "$YRF_KEY.clearinghouses.0.reserve"
    set_env_value "$YRF_KEY.clearinghouses.0.status" '"default"'
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" reconcile dao \
        "is declared as default, while its status on the facility is excluded" "" "-clearinghouse-default"
    set_env_value "$YRF_KEY.clearinghouses.0.status" '"excluded"'

    # The exclusion of a Clearinghouse that the registry does not hold yet, from an args file:
    # refused for a registry Clearinghouse, queued for another address, left alone by a second
    # run, and cancelled, so that the phases that follow find no pending action of this one.
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" queueExcludeClearinghouse dao \
        "is in the CHREG registry" \
        "$(exclude_args exclude-registry "$(env_value "$YRF_KEY.clearinghouses.2.address")")" "-registry"
    run_batch "$YRF_TIMELOCK_BATCH" queueExcludeClearinghouse dao \
        "$(exclude_args exclude-unlisted "$unlisted")"
    expect_non_empty_batch "queueExcludeClearinghouse"
    exclude_id="$(($(call "$TIMELOCK" 'nextActionId()(uint64)') - 1))"
    run_batch "$YRF_TIMELOCK_BATCH" queueExcludeClearinghouse dao \
        "$(exclude_args exclude-unlisted "$unlisted")" "-rerun"
    expect_empty_batch "queueExcludeClearinghouse re-run"
    expect_log_line "Already queued as action" "queueExcludeClearinghouse leaves its pending action alone"
    run_batch "$YRF_TIMELOCK_BATCH" cancelQueuedAction dao \
        "$(action_args cancelQueuedAction "$exclude_id")" "-exclusion"
    expect_non_empty_batch "cancelQueuedAction (the exclusion queued from the args file)"
}

# ========== 13. ASSET STATUS AND THE NEXT YIELD CORRECTION ========== #

rehearse_asset_status() {
    step "13. Asset status, next yield correction and cancellations (DAO MS, Emergency MS)"
    local delay stored decrease_args other_args correction_id enable_id
    delay="$(call "$TIMELOCK" 'timelockDelay()(uint48)')"

    # Disable sUSDe through the timelock.
    set_env_value "$YRF_KEY.assets.sUSDe.enabled" false
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-disable-asset"
    expect_non_empty_batch "reconcile (queue disableAsset)"
    expect_log_line "WARNING: disableAsset closes the live bond market" "reconcile warns about disableAsset"
    warp "$((delay + 1))"
    run_batch "$YRF_TIMELOCK_BATCH" executeReadyActions dao "" "-disable-asset"
    expect_non_empty_batch "executeReadyActions (disableAsset)"

    # The imperative correction of the stored next yield, from an args file.
    stored="$(next_yield "$SUSDE")"
    [ "$stored" != "0" ] || die "the stored next yield of sUSDe is zero; the correction needs a non-zero value"
    decrease_args="$(write_args decrease-next-yield "{\"functions\": [{\"name\": \"queueDecreaseNextYield\",
        \"args\": {\"asset\": \"sUSDe\", \"expectedNextYield\": \"$stored\", \"newNextYield\": \"0\"}}]}")"
    run_batch "$YRF_TIMELOCK_BATCH" queueDecreaseNextYield dao "$decrease_args"
    expect_non_empty_batch "queueDecreaseNextYield"
    correction_id="$(($(call "$TIMELOCK" 'nextActionId()(uint64)') - 1))"
    run_batch "$YRF_TIMELOCK_BATCH" queueDecreaseNextYield dao "$decrease_args" "-rerun"
    expect_empty_batch "queueDecreaseNextYield re-run"
    expect_log_line "Already queued as action" "queueDecreaseNextYield leaves its pending action alone"
    other_args="$(write_args decrease-next-yield-other "{\"functions\": [{\"name\": \"queueDecreaseNextYield\",
        \"args\": {\"asset\": \"sUSDe\", \"expectedNextYield\": \"$stored\", \"newNextYield\": \"1\"}}]}")"
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" queueDecreaseNextYield dao \
        "the next yield domain of the vault is reserved by action" "$other_args" "-other-values"

    # enableAsset needs the next yield domain, which the correction holds: the run stops and
    # does not cancel an action that was queued from an args file.
    set_env_value "$YRF_KEY.assets.sUSDe.enabled" true
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" reconcile dao \
        "it was queued from an args file, not from env.json" "" "-imperative-holder"

    # An owner that is neither the proposer nor an emergency holder is refused: the deployer
    # of the rehearsal holds no role. (The OCG timelock would pass: it holds emergency as well as
    # admin.)
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" cancelQueuedAction "$DEPLOYER_ADDR" \
        "only the proposer of action $correction_id" \
        "$(action_args cancelQueuedAction "$correction_id")" "-not-proposer" false

    # The DAO MS cancels its own action by id; a second cancellation is refused.
    run_batch "$YRF_TIMELOCK_BATCH" cancelQueuedAction dao \
        "$(action_args cancelQueuedAction "$correction_id")"
    expect_non_empty_batch "cancelQueuedAction (DAO MS as the proposer)"
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" cancelQueuedAction dao \
        "the action is already cancelled" "$(action_args cancelQueuedAction "$correction_id")" "-again"

    # enableAsset is queued, cancelled by the Emergency MS, and queued again.
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-enable-asset"
    expect_non_empty_batch "reconcile (queue enableAsset)"
    expect_log_line "WARNING: enableAsset zeroes the stored next yield" "reconcile warns about enableAsset"
    enable_id="$(($(call "$TIMELOCK" 'nextActionId()(uint64)') - 1))"
    run_batch "$YRF_TIMELOCK_BATCH" cancelQueuedActionEmergency emergency \
        "$(action_args cancelQueuedActionEmergency "$enable_id")"
    expect_non_empty_batch "cancelQueuedActionEmergency (Emergency MS)"
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-enable-asset-again"
    expect_non_empty_batch "reconcile (queue enableAsset again)"
    warp "$((delay + 1))"
    run_batch "$YRF_TIMELOCK_BATCH" executeReadyActions dao "" "-enable-asset"
    expect_non_empty_batch "executeReadyActions (enableAsset)"
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-asset-converged"
    expect_empty_batch "reconcile after the asset status round trip"
    expect "next yield of sUSDe after enableAsset" "$(next_yield "$SUSDE")" 0
}

# ========== 14. LIFECYCLE AND EMERGENCY LEVERS OF THE FACILITY ========== #

rehearse_facility_lifecycle() {
    step "14. Step gas limit, task settings, rescue, emergency levers and reEnable of the facility stack"
    local rescue_args pool_args snapshot

    # The step gas limit, by a direct call.
    set_env_value "$YRF_KEY.stepGasLimit" 2500000
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-step-gas-note"
    expect_empty_batch "reconcile with a step gas limit difference"
    expect_log_line "YieldRepurchaseFacilityV2Batch.reconcileStepGasLimit" \
        "reconcile points at the entry point of the step gas limit"
    # A validated beat that passes without the enabled facility stops the batch. The state, a
    # facility that names another task than the one in the Heart, is written into the storage of
    # the facility, inside a snapshot of the fork that is reverted right after the run.
    snapshot="$(fork_snapshot)"
    write_named_task "$DEPLOYER_ADDR"
    run_batch_expect_fail "$YRF_BATCH" reconcileStepGasLimit dao \
        "of the validated beats, first with InvalidCaller (the facility names another task" "" "-skipped-beats"
    fork_revert "$snapshot"
    expect "facility.task() after the revert of the fork" "$(call "$FACILITY" 'task()(address)')" "$TASK"
    run_batch "$YRF_BATCH" reconcileStepGasLimit dao
    expect_non_empty_batch "reconcileStepGasLimit"
    expect_heartbeat_validated "reconcileStepGasLimit"
    expect_log_line "The validated beats ran the facility: epoch" \
        "the validated beats of reconcileStepGasLimit ran the facility"
    expect "facility.stepGasLimit()" "$(call "$FACILITY" 'stepGasLimit()(uint32)')" 2500000
    run_batch "$YRF_BATCH" reconcileStepGasLimit dao "" "-rerun"
    expect_empty_batch "reconcileStepGasLimit re-run"

    rehearse_task_settings

    # Rescue of a token outside the buyback pools: WETH sent to the facility by mistake.
    send_as "$DEPLOYER_ADDR" "$WETH" 'deposit()' --value 1ether
    send_as "$DEPLOYER_ADDR" "$WETH" 'transfer(address,uint256)' "$FACILITY" 1000000000000000000
    rescue_args="$(write_args rescue "{\"functions\": [{\"name\": \"rescue\", \"args\": {\"token\": \"$WETH\"}}]}")"
    run_batch "$YRF_BATCH" rescue dao "$rescue_args"
    expect_non_empty_batch "rescue"
    expect "WETH balance of the facility" "$(call "$WETH" 'balanceOf(address)(uint256)' "$FACILITY")" 0
    run_batch "$YRF_BATCH" rescue dao "$rescue_args" "-rerun"
    expect_empty_batch "rescue re-run"
    pool_args="$(write_args rescue-pool "{\"functions\": [{\"name\": \"rescue\", \"args\": {\"token\": \"$SUSDS\"}}]}")"
    run_batch_expect_fail "$YRF_BATCH" rescue dao "is not rescuable" "$pool_args" "-pool-token"

    # Stop the purchases, return the funds, resume.
    run_batch_expect_fail "$YRF_BATCH" returnFundsToTreasuryEmergencyMS emergency \
        "the facility is enabled, and returnFundsToTreasury runs on a disabled facility only" "" "-enabled"
    # The lever as the Emergency MS builds it for its Safe, up to the signature.
    build_safe_batch "$YRF_BATCH" stopPurchasesEmergencyMS "-safe"
    expect_heartbeat_validated "stopPurchasesEmergencyMS on the Safe path"
    expect_enabled true "facility:$FACILITY"
    run_batch "$YRF_BATCH" stopPurchasesEmergencyMS emergency
    expect_non_empty_batch "stopPurchasesEmergencyMS"
    expect_heartbeat_validated "stopPurchasesEmergencyMS"
    expect_log_line "Expected: the batch leaves the facility disabled." \
        "stopPurchasesEmergencyMS reports the skipped facility as expected"
    expect_enabled false "facility:$FACILITY"
    rehearse_beats "the facility is disabled" 1 skipped 'NotEnabled()'
    expect_enabled true "config:$CONFIG" "timelock:$TIMELOCK"
    run_batch "$YRF_BATCH" stopPurchasesEmergencyMS emergency "" "-rerun"
    expect_empty_batch "stopPurchasesEmergencyMS re-run"

    # The treasury tops the pool up, so that the sweep has something to return on any fork.
    send_as "$TREASURY" "$SUSDS" 'transfer(address,uint256)' "$FACILITY" 1000000000000000000
    # The runbook asks for a gas limit set by hand, which covers a sweep that fails: the gas limit
    # forge derives from the gas used is raised for this one call.
    BATCH_GAS_ESTIMATE_MULTIPLIER=8000 run_batch "$YRF_BATCH" returnFundsToTreasuryEmergencyMS emergency
    expect_non_empty_batch "returnFundsToTreasuryEmergencyMS"
    expect_log_line "Gas that has to be left before a sweep that fails" "returnFundsToTreasury prints the gas of a step"
    expect_replaced_shares_warning "returnFundsToTreasuryEmergencyMS"
    expect "sUSDS balance of the facility" "$(call "$SUSDS" 'balanceOf(address)(uint256)' "$FACILITY")" 0
    run_batch "$YRF_BATCH" returnFundsToTreasuryEmergencyMS emergency "" "-rerun"
    expect_empty_batch "returnFundsToTreasuryEmergencyMS re-run"
    expect_log_line "The facility holds no OHM and no share or reserve of a registered vault. Skipping." \
        "returnFundsToTreasuryEmergencyMS reports the empty facility"
    expect_replaced_shares_warning "returnFundsToTreasuryEmergencyMS on the empty facility"

    run_batch "$YRF_BATCH" reEnable dao
    expect_non_empty_batch "reEnable (the facility, inside its grace window)"
    expect_heartbeat_validated "reEnable"
    expect_enabled true "facility:$FACILITY"
    run_batch "$YRF_BATCH" reEnable dao "" "-rerun"
    expect_empty_batch "reEnable re-run"

    # Freeze the configuration, resume.
    run_batch "$YRF_BATCH" freezeConfigEmergencyMS emergency
    expect_non_empty_batch "freezeConfigEmergencyMS"
    expect_enabled false "config:$CONFIG" "timelock:$TIMELOCK"
    expect_enabled true "facility:$FACILITY"
    run_batch "$YRF_BATCH" freezeConfigEmergencyMS emergency "" "-rerun"
    expect_empty_batch "freezeConfigEmergencyMS re-run"
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" reconcile dao \
        "is disabled, and queueing requires it enabled" "" "-frozen"
    run_batch "$YRF_BATCH" reEnable dao "" "-after-freeze"
    expect_non_empty_batch "reEnable (the configuration policy and the config timelock)"
    expect_enabled true "config:$CONFIG" "timelock:$TIMELOCK"

    # Halt everything, with the heart beat validation switched off the way an operator
    # switches it off for a Heart that fails for a reason the lever does not remove; resume.
    EMERGENCY_SKIP_HEARTBEAT_VALIDATION=true run_batch "$YRF_BATCH" haltAllEmergencyMS emergency
    expect_non_empty_batch "haltAllEmergencyMS"
    expect_log_line "EMERGENCY_SKIP_HEARTBEAT_VALIDATION is set" \
        "haltAllEmergencyMS reports that the heart beat is not simulated"
    if grep -q "All heart beats validated successfully" "$LAST_BATCH_LOG"; then
        die "haltAllEmergencyMS validated the heart beat although the validation was switched off; see $LAST_BATCH_LOG"
    fi
    expect_enabled false "config:$CONFIG" "timelock:$TIMELOCK" "facility:$FACILITY"
    run_batch "$YRF_BATCH" haltAllEmergencyMS emergency "" "-rerun"
    expect_empty_batch "haltAllEmergencyMS re-run"
    run_batch "$YRF_BATCH" reEnable dao "" "-after-halt"
    expect_non_empty_batch "reEnable (the three policies)"
    expect_enabled true "config:$CONFIG" "timelock:$TIMELOCK" "facility:$FACILITY"
    run_batch "$YRF_BATCH" reEnable dao "" "-after-halt-rerun"
    expect_empty_batch "reEnable re-run after the halt"

    rehearse_deactivated_facility
    rehearse_enabler_batch
}

# The gas reserve and the skip delay of the Heart task, by direct calls: a change of both, the zero
# delay as the lever that skips the facility at once, the return to the values of the launch, and
# the refusals: a zero reserve, and a task that is not active in the Kernel.
rehearse_task_settings() {
    local reserve delay snapshot
    reserve="$(env_value "$YRF_KEY.taskGasReserve")"
    delay="$(env_value "$YRF_KEY.taskSkipDelay")"

    set_env_value "$YRF_KEY.taskGasReserve" "$((reserve + 100000))"
    set_env_value "$YRF_KEY.taskSkipDelay" "$((delay + 60))"
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-task-note"
    expect_empty_batch "reconcile with a difference of the task settings"
    expect_log_line "NOTE: the gas reserve of the Heart task is" "reconcile reports the gas reserve"
    expect_log_line "NOTE: the skip delay of the Heart task is" "reconcile reports the skip delay"
    expect_log_line "YieldRepurchaseFacilityV2Batch.reconcileTaskSettings" \
        "reconcile points at the entry point of the task settings"

    # The setters require the activity of the task, whose beats pass without the facility and
    # without an event meanwhile.
    snapshot="$(fork_snapshot)"
    send_as "$DAO_MS" "$KERNEL" 'executeAction(uint8,address)' 3 "$TASK"
    expect "kernel.isPolicyActive(task)" "$(call "$KERNEL" 'isPolicyActive(address)(bool)' "$TASK")" false
    run_batch_expect_fail "$YRF_BATCH" reconcileTaskSettings dao \
        "YieldRepurchaseFacilityV2Task is not active in the Kernel, and its setters revert" "" "-inactive"
    rehearse_beats "the task is not active in the Kernel" 1 silent
    fork_revert "$snapshot"

    run_batch "$YRF_BATCH" reconcileTaskSettings dao
    expect_non_empty_batch "reconcileTaskSettings"
    expect_heartbeat_validated "reconcileTaskSettings"
    expect "task.gasReserve()" "$(call "$TASK" 'gasReserve()(uint32)')" "$((reserve + 100000))"
    expect "task.skipDelay()" "$(call "$TASK" 'skipDelay()(uint32)')" "$((delay + 60))"
    run_batch "$YRF_BATCH" reconcileTaskSettings dao "" "-rerun"
    expect_empty_batch "reconcileTaskSettings re-run"

    # The zero delay is written as such, and a second run does not return the previous value.
    set_env_value "$YRF_KEY.taskSkipDelay" 0
    run_batch "$YRF_BATCH" reconcileTaskSettings dao "" "-zero-delay"
    expect_non_empty_batch "reconcileTaskSettings (the zero skip delay)"
    expect_log_line "WARNING: env.json declares a zero skip delay" "reconcileTaskSettings warns about the zero delay"
    expect "task.skipDelay()" "$(call "$TASK" 'skipDelay()(uint32)')" 0
    run_batch "$YRF_BATCH" reconcileTaskSettings dao "" "-zero-delay-rerun"
    expect_empty_batch "reconcileTaskSettings re-run with the zero skip delay"
    expect_log_line "WARNING: env.json declares a zero skip delay" "the re-run repeats the warning"

    set_env_value "$YRF_KEY.taskGasReserve" "$reserve"
    set_env_value "$YRF_KEY.taskSkipDelay" "$delay"
    run_batch "$YRF_BATCH" reconcileTaskSettings dao "" "-return"
    expect_non_empty_batch "reconcileTaskSettings (the return to the values of the launch)"
    expect "task.gasReserve()" "$(call "$TASK" 'gasReserve()(uint32)')" "$reserve"
    expect "task.skipDelay()" "$(call "$TASK" 'skipDelay()(uint32)')" "$delay"

    set_env_value "$YRF_KEY.taskGasReserve" 0
    run_batch_expect_fail "$YRF_BATCH" reconcileTaskSettings dao \
        "the gas reserve of the task is non-zero and at most" "" "-zero-reserve"
    set_env_value "$YRF_KEY.taskGasReserve" "$reserve"

    # The bond market of the EmissionManager, which runs after the facility, is paid from the
    # reserve: every run warns while its scalar is not zero.
    snapshot="$(fork_snapshot)"
    send_as "$OCG_TIMELOCK" "$(env_value olympus.policies.EmissionManager)" \
        'setBondMarketCapacityScalar(uint256)' 1000000000000000000
    run_batch "$YRF_BATCH" reconcileTaskSettings dao "" "-emission-manager-market"
    expect_empty_batch "reconcileTaskSettings on the converged state"
    expect_log_line "WARNING: the bondMarketCapacityScalar of the EmissionManager is" \
        "reconcileTaskSettings warns about the bond market of the EmissionManager"
    fork_revert "$snapshot"
}

# A facility that was deactivated in the Kernel while enabled: returnFundsToTreasury, rescue and
# setStepGasLimit require the Kernel activity, so their entry points refuse with the order of
# the recovery, and the order itself runs: disable, activation, return of the funds,
# deactivation. The facility is then activated and re-enabled for the phases that follow.
#
# An action queued before the deactivation, which env.json no longer declares, stays in the queue
# meanwhile: its dry run fails on the inactive facility, and reconcile, with nothing to plan,
# lists it with that error. It is cancelled at the end.
rehearse_deactivated_facility() {
    step "14a. Recovery of a facility deactivated in the Kernel"
    local facility_args deactivate_args rescue_args step_gas discount blocked_id

    discount="$(call "$FACILITY" 'initialDiscount()(uint256)')"
    set_env_value "$YRF_KEY.initialDiscount" '"60000000000000000"'
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-before-deactivation"
    expect_non_empty_batch "reconcile (queue a change before the deactivation)"
    blocked_id="$(($(call "$TIMELOCK" 'nextActionId()(uint64)') - 1))"
    set_env_value "$YRF_KEY.initialDiscount" "\"$discount\""

    deactivate_args="$(kernel_actions_args deactivate-facility "$KERNEL_DEACTIVATE_POLICY" "$FACILITY_KEY")"
    facility_args="$(kernel_actions_args activate-facility "$KERNEL_ACTIVATE_POLICY" "$FACILITY_KEY")"
    run_batch "$KERNEL_BATCH" sendActions dao "$deactivate_args" "-deactivate"
    expect_non_empty_batch "KernelBatch.sendActions (deactivation of the enabled facility)"
    expect_kernel_validated "KernelBatch.sendActions (deactivation of the enabled facility)"
    expect_heartbeat_validated "KernelBatch.sendActions"
    expect "kernel.isPolicyActive(facility)" \
        "$(call "$KERNEL" 'isPolicyActive(address)(bool)' "$FACILITY")" false
    rehearse_beats "the enabled facility is not active in the Kernel" 1 skipped \
        'IYieldRepurchaseFacilityV2_PolicyNotActive(address)'
    run_batch_expect_fail "$KERNEL_BATCH" sendActions dao \
        "Kernel_PolicyNotActivated" "$deactivate_args" "-deactivate-rerun"

    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-inactive"
    expect_empty_batch "reconcile with an inactive facility and nothing to plan"
    expect_log_line "Cannot be executed: PolicyNotActive (the facility is not active in the Kernel; the action stays queued" \
        "the listing of reconcile names the error of the pending action"
    expect_log_count 1 "$UNPLANNED does not execute for now; any address can execute it in its window once the error above no longer occurs, unless" \
        "the listing of reconcile tells a blocked action from a stale one"
    reject_log_line "STALE:" "the listing of reconcile reports no stale action"

    # The three entry points whose facility function requires the activity.
    run_batch_expect_fail "$YRF_BATCH" returnFundsToTreasuryEmergencyMS emergency \
        "the facility is not active in the Kernel, and returnFundsToTreasury() reverts" "" "-inactive"
    rescue_args="$(write_args rescue "{\"functions\": [{\"name\": \"rescue\", \"args\": {\"token\": \"$WETH\"}}]}")"
    run_batch_expect_fail "$YRF_BATCH" rescue dao \
        "the facility is not active in the Kernel, and rescue() reverts" "$rescue_args" "-inactive"
    step_gas="$(env_value "$YRF_KEY.stepGasLimit")"
    set_env_value "$YRF_KEY.stepGasLimit" "$((step_gas + 100000))"
    run_batch_expect_fail "$YRF_BATCH" reconcileStepGasLimit dao \
        "the facility is not active in the Kernel, and setStepGasLimit() reverts" "" "-inactive"
    set_env_value "$YRF_KEY.stepGasLimit" "$step_gas"
    expect_log_line "1) disable it if it is enabled" "the refusal names the order of the recovery"

    # The recovery: disable does not require the activity, and goes first, since the Heart keeps
    # calling the task: an enabled facility resumes its beats as soon as it is activated.
    run_batch "$YRF_BATCH" stopPurchasesEmergencyMS emergency "" "-inactive"
    expect_non_empty_batch "stopPurchasesEmergencyMS on the inactive facility"
    expect_enabled false "facility:$FACILITY"
    run_batch "$KERNEL_BATCH" sendActions dao "$facility_args" "-activate-recovery"
    expect_non_empty_batch "KernelBatch.sendActions (activation of the disabled facility)"
    expect_kernel_validated "KernelBatch.sendActions (activation of the disabled facility)"
    send_as "$TREASURY" "$SUSDS" 'transfer(address,uint256)' "$FACILITY" 1000000000000000000
    BATCH_GAS_ESTIMATE_MULTIPLIER=8000 run_batch "$YRF_BATCH" returnFundsToTreasuryEmergencyMS \
        emergency "" "-recovery"
    expect_non_empty_batch "returnFundsToTreasuryEmergencyMS on the activated, disabled facility"
    expect_replaced_shares_warning "returnFundsToTreasuryEmergencyMS of the recovery"
    expect "sUSDS balance of the facility" "$(call "$SUSDS" 'balanceOf(address)(uint256)' "$FACILITY")" 0
    run_batch "$KERNEL_BATCH" sendActions dao "$deactivate_args" "-deactivate-recovery"
    expect_non_empty_batch "KernelBatch.sendActions (deactivation of the emptied facility)"
    expect_kernel_validated "KernelBatch.sendActions (deactivation of the emptied facility)"
    expect "kernel.isPolicyActive(facility)" \
        "$(call "$KERNEL" 'isPolicyActive(address)(bool)' "$FACILITY")" false

    # Back to operation for the phases that follow.
    run_batch "$KERNEL_BATCH" sendActions dao "$facility_args" "-activate-resume"
    expect_non_empty_batch "KernelBatch.sendActions (activation, back to operation)"
    expect_kernel_validated "KernelBatch.sendActions (activation, back to operation)"
    run_batch "$YRF_BATCH" reEnable dao "" "-after-recovery"
    expect_non_empty_batch "reEnable of the facility after the recovery"
    expect_enabled true "facility:$FACILITY"
    rehearse_beats "the facility is back after the recovery" 1 ran
    run_batch "$YRF_TIMELOCK_BATCH" cancelQueuedAction dao \
        "$(action_args cancelQueuedAction "$blocked_id")" "-blocked"
    expect_non_empty_batch "cancelQueuedAction (the action queued before the deactivation)"
}

# The generic lifecycle batch on two policies of different systems: the Emergency MS disables
# the facility and the oracle timelock in one batch, built without the heart beat validation,
# and the DAO MS re-enables both.
rehearse_enabler_batch() {
    step "14b. EnablerBatch: disableEmergency from the Emergency MS, reEnable from the DAO MS"
    local disable_file reenable_file

    disable_file="$(disable_args enabler-disable "$ORACLE_TIMELOCK" "$FACILITY")"
    EMERGENCY_SKIP_HEARTBEAT_VALIDATION=true run_batch "$ENABLER_BATCH" disableEmergency emergency "$disable_file"
    expect_non_empty_batch "EnablerBatch.disableEmergency"
    expect_log_line "EMERGENCY_SKIP_HEARTBEAT_VALIDATION is set" \
        "EnablerBatch.disableEmergency reports that the heart beat is not simulated"
    if grep -q "All heart beats validated successfully" "$LAST_BATCH_LOG"; then
        die "EnablerBatch.disableEmergency validated the heart beat although the validation was switched off; see $LAST_BATCH_LOG"
    fi
    expect_enabled false "oracleTimelock:$ORACLE_TIMELOCK" "facility:$FACILITY"

    # A target without the interface of the entry point is refused before anything is built.
    run_batch_expect_fail "$ENABLER_BATCH" reEnable dao "EnablerBatch_UnsupportedInterface" \
        "$(targets_args reEnable enabler-reenable-kernel "$KERNEL")" "-unsupported"

    reenable_file="$(targets_args reEnable enabler-reenable "$ORACLE_TIMELOCK" "$FACILITY")"
    run_batch "$ENABLER_BATCH" reEnable dao "$reenable_file"
    expect_non_empty_batch "EnablerBatch.reEnable"
    expect_heartbeat_validated "EnablerBatch.reEnable"
    expect_enabled true "oracleTimelock:$ORACLE_TIMELOCK" "facility:$FACILITY"
    # EnablerBatch does not see a beat that skips the facility.
    rehearse_beats "the facility is back after EnablerBatch.reEnable" 1 ran
}

# ========== 15. BACKING ORACLE ========== #

rehearse_oracle() {
    step "15. Backing oracle: backing through its timelock, lifecycle and emergency levers"
    local first_id second_id third_id fourth_id backing unit step_up final second_final too_large

    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-converged"
    expect_empty_batch "reconcileBacking on the state of the launch"

    # The values of the rehearsal are derived from the backing of env.json in units of 1e15,
    # which fit the shell arithmetic: one update moves the backing by at most 10%.
    backing="$(env_value "$BACKING_KEY")"
    unit="${backing%000000000000000}"
    [ "$unit" != "$backing" ] || die "$BACKING_KEY ($backing) is not a multiple of 1e15"
    step_up="$((unit * 105 / 100))000000000000000"
    final="$((unit * 104 / 100))000000000000000"
    second_final="$((unit * 103 / 100))000000000000000"
    too_large="$((unit * 130 / 100))000000000000000"

    # A step beyond the bound of one update stops the run with the bound in the message.
    set_env_value "$BACKING_KEY" "\"$too_large\""
    run_batch_expect_fail "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao \
        "is outside the bound of one update [" "" "-too-large"

    set_env_value "$BACKING_KEY" "\"$step_up\""
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-queue"
    expect_non_empty_batch "reconcileBacking (queue setBacking)"
    first_id="$(($(call "$ORACLE_TIMELOCK" 'nextActionId()(uint64)') - 1))"
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-queue-rerun"
    expect_empty_batch "reconcileBacking re-run"
    run_batch "$ORACLE_TIMELOCK_BATCH" executeReadyActions dao "" "-early"
    expect_empty_batch "executeReadyActions of the oracle timelock before the delay"

    # Another value: the pending action holds the one backing key, so the run cancels it.
    set_env_value "$BACKING_KEY" "\"$final\""
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-cancel-only"
    expect_non_empty_batch "reconcileBacking (cancellation of the superseded action)"
    expect_log_line "Cancellations only: this run queues nothing" "reconcileBacking holds its cancellation only"
    expect "oracle action $first_id is cancelled" \
        "$(queued_action_member "$ORACLE_TIMELOCK" "$first_id" 6)" true
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-requeue"
    expect_non_empty_batch "reconcileBacking (queue the replacement)"
    second_id="$(($(call "$ORACLE_TIMELOCK" 'nextActionId()(uint64)') - 1))"

    # Cancellations by id: an owner that is neither the proposer nor an emergency holder (the
    # deployer of the rehearsal) is refused; the DAO MS as the proposer, then the Emergency MS
    # cancel.
    run_batch_expect_fail "$ORACLE_TIMELOCK_BATCH" cancelQueuedAction "$DEPLOYER_ADDR" \
        "only the proposer of action $second_id" \
        "$(action_args cancelQueuedAction "$second_id")" "-not-proposer" false
    run_batch "$ORACLE_TIMELOCK_BATCH" cancelQueuedAction dao \
        "$(action_args cancelQueuedAction "$second_id")"
    expect_non_empty_batch "cancelQueuedAction of the oracle timelock (DAO MS)"
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-requeue-2"
    expect_non_empty_batch "reconcileBacking (queue again)"
    third_id="$(($(call "$ORACLE_TIMELOCK" 'nextActionId()(uint64)') - 1))"
    run_batch "$ORACLE_TIMELOCK_BATCH" cancelQueuedActionEmergency emergency \
        "$(action_args cancelQueuedActionEmergency "$third_id")"
    expect_non_empty_batch "cancelQueuedActionEmergency of the oracle timelock (Emergency MS)"
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-requeue-3"
    expect_non_empty_batch "reconcileBacking (queue for the execution)"

    warp "$(($(call "$ORACLE_TIMELOCK" 'timelockDelay()(uint48)') + 1))"
    run_batch "$ORACLE_TIMELOCK_BATCH" executeReadyActions dao "" "-ready"
    expect_non_empty_batch "executeReadyActions of the oracle timelock"
    expect_heartbeat_validated "executeReadyActions of the oracle timelock"
    expect "oracle.backing()" "$(call "$ORACLE" 'backing()(uint256)')" "$final"
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-after-execute"
    expect_empty_batch "reconcileBacking after the execution"

    # A second update, executed by its id through the entry point of TimelockBatchScript.
    set_env_value "$BACKING_KEY" "\"$second_final\""
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-second"
    expect_non_empty_batch "reconcileBacking (queue the second update)"
    fourth_id="$(($(call "$ORACLE_TIMELOCK" 'nextActionId()(uint64)') - 1))"
    warp "$(($(call "$ORACLE_TIMELOCK" 'timelockDelay()(uint48)') + 1))"
    run_batch "$ORACLE_TIMELOCK_BATCH" executeQueuedAction dao \
        "$(action_args executeQueuedAction "$fourth_id")"
    expect_non_empty_batch "executeQueuedAction of the oracle timelock"
    expect_heartbeat_validated "executeQueuedAction of the oracle timelock"
    expect "oracle.backing()" "$(call "$ORACLE" 'backing()(uint256)')" "$second_final"

    rehearse_stale_backing "$unit"

    # Freeze the updates, resume.
    run_batch "$ORACLE_BATCH" freezeUpdatesEmergencyMS emergency
    expect_non_empty_batch "freezeUpdatesEmergencyMS"
    expect_enabled false "oracleTimelock:$ORACLE_TIMELOCK"
    expect_enabled true "oracle:$ORACLE"
    run_batch "$ORACLE_BATCH" freezeUpdatesEmergencyMS emergency "" "-rerun"
    expect_empty_batch "freezeUpdatesEmergencyMS re-run"
    run_batch_expect_fail "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao \
        "is disabled, and queueing requires it enabled" "" "-frozen"
    run_batch "$ORACLE_BATCH" reEnable dao
    expect_non_empty_batch "reEnable of the oracle timelock"
    expect_enabled true "oracleTimelock:$ORACLE_TIMELOCK"

    # Halt the oracle: the facility keeps beating with a closed price gate, and its reEnable
    # is refused until the oracle is back.
    run_batch "$ORACLE_BATCH" haltAllEmergencyMS emergency
    expect_non_empty_batch "haltAllEmergencyMS of the oracle"
    expect_heartbeat_validated "haltAllEmergencyMS of the oracle"
    expect_enabled false "oracle:$ORACLE" "oracleTimelock:$ORACLE_TIMELOCK"
    # Three beats hold one daily cycle, which finds the gate closed at a zero backing.
    rehearse_beats "the oracle is disabled" 3 ran
    expect "PriceGateClosed events of the facility" \
        "$(beat_event_count "$FACILITY" 'PriceGateClosed(uint256,uint256)')" 1
    expect "backing in PriceGateClosed" \
        "$(jq -r --arg topic "$(cast sig-event 'PriceGateClosed(uint256,uint256)')" \
            'select(.topics[0] == $topic) | "0x" + .data[66:130]' "$BEAT_LOGS" | cast to-dec)" 0
    run_batch "$ORACLE_BATCH" haltAllEmergencyMS emergency "" "-rerun"
    expect_empty_batch "haltAllEmergencyMS of the oracle re-run"

    run_batch "$YRF_BATCH" stopPurchasesEmergencyMS emergency "" "-oracle-down"
    expect_non_empty_batch "stopPurchasesEmergencyMS while the oracle is down"
    run_batch_expect_fail "$YRF_BATCH" reEnable dao \
        "re-enable the oracle first with BackingOracleBatch.reEnable" "" "-oracle-down"

    run_batch "$ORACLE_BATCH" reEnable dao "" "-after-halt"
    expect_non_empty_batch "reEnable of the oracle and its timelock"
    expect_enabled true "oracle:$ORACLE" "oracleTimelock:$ORACLE_TIMELOCK"
    run_batch "$ORACLE_BATCH" reEnable dao "" "-after-halt-rerun"
    expect_empty_batch "reEnable of the oracle re-run"
    run_batch "$YRF_BATCH" reEnable dao "" "-oracle-up"
    expect_non_empty_batch "reEnable of the facility once the oracle is back"
    expect_enabled true "facility:$FACILITY"
}

# rehearse_stale_backing <unit>: the two ways a pending backing update stops being executable
# while it keeps the backing key of the timelock. The admin role changes the backing directly,
# which makes the update stale: reconcileBacking reports it while env.json does not need the key,
# and cancels it once env.json declares its value again. The update queued anew then expires.
# <unit> is the backing the launch set, in units of 1e15: the live backing is 103% of it, and the
# two values used here are 101% and 102%, each inside the 10% bound of one update.
rehearse_stale_backing() {
    local queued="$(($1 * 101 / 100))000000000000000" direct="$(($1 * 102 / 100))000000000000000"
    local stale_id expired_id expires_at

    step "15a. A stale and an expired backing update"
    set_env_value "$BACKING_KEY" "\"$queued\""
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-stale-queue"
    expect_non_empty_batch "reconcileBacking (queue the update that becomes stale)"
    stale_id="$(($(call "$ORACLE_TIMELOCK" 'nextActionId()(uint64)') - 1))"
    send_as "$OCG_TIMELOCK" "$ORACLE" 'setBacking(uint256)' "$direct"
    expect "oracle.backing() after the direct call of the admin role" \
        "$(call "$ORACLE" 'backing()(uint256)')" "$direct"

    # env.json declares the value of the direct call: the plan is empty, and the stale action
    # keeps the backing key.
    set_env_value "$BACKING_KEY" "\"$direct\""
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-stale-unplanned"
    expect_empty_batch "reconcileBacking with a stale action that the plan does not need"
    expect_log_line "STALE: the configuration it was queued against has changed (ConfigStateChanged)." \
        "the listing of reconcileBacking reports the stale action"
    expect_log_count 1 "$UNPLANNED does not execute while the configuration differs from the one it was queued against; any address can execute it in its window if that configuration returns, unless" \
        "the listing of reconcileBacking says when the stale action executes"
    expect_log_line "CONFLICT: sets a backing that differs from env.json" \
        "the listing of reconcileBacking reports the conflict of the stale action"

    # env.json declares the value of the stale action: the run cancels it and queues nothing.
    set_env_value "$BACKING_KEY" "\"$queued\""
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-stale-cancel"
    expect_non_empty_batch "reconcileBacking (cancellation of the stale action)"
    expect_log_line "Cancelling stale action, the configuration it was queued against has changed: $stale_id for setBacking($queued)" \
        "reconcileBacking cancels the stale action that carries the planned change"
    expect_log_line "Cancellations only: this run queues nothing" "reconcileBacking holds its cancellation only"
    expect_log_count 1 "Cancelled by this run." "the listing of reconcileBacking marks the cancelled action"
    expect "oracle action $stale_id is cancelled" \
        "$(queued_action_member "$ORACLE_TIMELOCK" "$stale_id" 6)" true
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-stale-requeue"
    expect_non_empty_batch "reconcileBacking (queue the change against the live backing)"
    expired_id="$(($(call "$ORACLE_TIMELOCK" 'nextActionId()(uint64)') - 1))"

    # The execution window includes its last second.
    expires_at="$(queued_action_member "$ORACLE_TIMELOCK" "$expired_id" 4)"
    warp "$((expires_at - $(block_timestamp) + 1))"
    set_env_value "$BACKING_KEY" "\"$direct\""
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-expired"
    expect_empty_batch "reconcileBacking with an expired action that the plan does not need"
    expect_log_count 1 "$UNPLANNED expired, so a cancellation by its proposer" \
        "the listing of reconcileBacking says what releases the keys of the expired action"
    run_batch "$ORACLE_TIMELOCK_BATCH" cancelQueuedAction dao \
        "$(action_args cancelQueuedAction "$expired_id")" "-expired"
    expect_non_empty_batch "cancelQueuedAction of the oracle timelock (the expired action)"
    run_batch "$ORACLE_TIMELOCK_BATCH" reconcileBacking dao "" "-stale-converged"
    expect_empty_batch "reconcileBacking once no action is pending"
    expect_log_line "Unresolved queued actions: 0" "the queue of the oracle timelock is empty"
}

# ========== 16. THE SELL-SHARES MODE ========== #

# The change of sUSDe from selling its shares to paying out the reserve, the last change of the
# rehearsal: the mode is not returned.
rehearse_sell_shares() {
    step "16. Sell-shares mode of sUSDe through the config timelock"
    local key="$YRF_KEY.assets.sUSDe.sellShares" snapshot next_id

    expect "sellShares of sUSDe" "$(sells_shares "$SUSDE")" true
    expect "asyncRedeem flag of sUSDe" "$(async_redeem_flag "$SUSDE")" false
    set_env_value "$key" false

    # The reserve mode is refused for a vault flagged asyncRedeem. This state exists in the
    # harness only: refreshAsyncRedeem raises the flag for a vault that advertises ERC7540
    # redemption, which neither sUSDS nor sUSDe does. The flag is written into the storage of
    # the facility, inside a snapshot of the fork that is reverted right after the run.
    snapshot="$(fork_snapshot)"
    write_async_redeem_flag "$SUSDE"
    run_batch_expect_fail "$YRF_TIMELOCK_BATCH" reconcile dao \
        "is flagged asyncRedeem on the facility and sells its shares, while env.json declares it with sellShares: false" \
        "" "-async-redeem"
    expect_log_line "asyncRedeem flag: true" "reconcile prints the raised asyncRedeem flag"
    fork_revert "$snapshot"
    expect "asyncRedeem flag of sUSDe after the revert of the fork" "$(async_redeem_flag "$SUSDE")" false

    # The batch as the DAO MS builds it for its Safe, up to the signature.
    next_id="$(call "$TIMELOCK" 'nextActionId()(uint64)')"
    build_safe_batch "$YRF_TIMELOCK_BATCH" reconcile "-safe"
    expect_log_line "Queued: setSellShares(sUSDe, false)" "reconcile simulates the queueing on the Safe path"
    expect "timelock.nextActionId() after the Safe path" \
        "$(call "$TIMELOCK" 'nextActionId()(uint64)')" "$next_id"

    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-sell-shares"
    expect_non_empty_batch "reconcile (queue setSellShares)"
    expect_log_line "Queued: setSellShares(sUSDe, false)" "reconcile queued the mode change"
    expect_log_line "WARNING: the queued change overrides the mode the facility has now, whoever set it." \
        "reconcile warns that setSellShares overrides the live mode"
    expect_log_line "WARNING: setSellShares closes the live bond market" "reconcile warns about the live market"
    expect_log_line "WARNING: with sellShares: false the daily cycles redeem the held shares" \
        "reconcile warns about the redemption of the held shares"
    expect "timelock.nextActionId() after one queued action" \
        "$(call "$TIMELOCK" 'nextActionId()(uint64)')" "$((next_id + 1))"
    expect "sellShares of sUSDe before the execution" "$(sells_shares "$SUSDE")" true
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-sell-shares-rerun"
    expect_empty_batch "reconcile re-run with the pending mode change"
    expect_log_line "Already queued as action" "reconcile leaves the pending mode change alone"
    expect_log_count 1 "$PLANNED_EXECUTES" "the listing of reconcile finds the mode change executable"
    expect_no_failed_dry_run "the listing of reconcile"

    warp "$(($(call "$TIMELOCK" 'timelockDelay()(uint48)') + 1))"
    run_batch "$YRF_TIMELOCK_BATCH" executeReadyActions dao "" "-sell-shares"
    expect_non_empty_batch "executeReadyActions (setSellShares)"
    expect_heartbeat_validated "executeReadyActions (setSellShares)"
    expect "sellShares of sUSDe" "$(sells_shares "$SUSDE")" false
    run_batch "$YRF_TIMELOCK_BATCH" reconcile dao "" "-sell-shares-converged"
    expect_empty_batch "reconcile after the mode change"
    expect_log_line "No change needed" "reconcile reports the converged state"
    expect_log_line "Unresolved queued actions: 0" "the queue of the config timelock is empty"
}

# ========== 17. FINAL STATE ========== #

print_final_state() {
    step "17. State after the rehearsal"
    echo "facility.isEnabled()         = $(call "$FACILITY" 'isEnabled()(bool)')"
    echo "config.isEnabled()           = $(call "$CONFIG" 'isEnabled()(bool)')"
    echo "timelock.isEnabled()         = $(call "$TIMELOCK" 'isEnabled()(bool)')"
    echo "oracle.isEnabled()           = $(call "$ORACLE" 'isEnabled()(bool)')"
    echo "oracleTimelock.isEnabled()   = $(call "$ORACLE_TIMELOCK" 'isEnabled()(bool)')"
    echo "facility.initialDiscount()   = $(call "$FACILITY" 'initialDiscount()(uint256)')"
    echo "facility.maxPricePremium()   = $(call "$FACILITY" 'maxPricePremium()(uint256)')"
    echo "facility.stepGasLimit()      = $(call "$FACILITY" 'stepGasLimit()(uint32)')"
    echo "facility.epoch()             = $(call "$FACILITY" 'epoch()(uint48)')"
    echo "facility.task()              = $(call "$FACILITY" 'task()(address)')"
    echo "task.gasReserve()            = $(call "$TASK" 'gasReserve()(uint32)')"
    echo "task.skipDelay()             = $(call "$TASK" 'skipDelay()(uint32)')"
    echo "sellShares of sUSDS          = $(sells_shares "$SUSDS")"
    echo "sellShares of sUSDe          = $(sells_shares "$SUSDE")"
    echo "oracle.backing()             = $(call "$ORACLE" 'backing()(uint256)')"
    echo "timelock.nextActionId()      = $(call "$TIMELOCK" 'nextActionId()(uint64)')"
    echo "oracleTimelock.nextActionId()= $(call "$ORACLE_TIMELOCK" 'nextActionId()(uint64)')"
    echo "kernel.isPolicyActive(v1.2)  = $(call "$KERNEL" 'isPolicyActive(address)(bool)' "$V1")"
    echo "DAO MS yrf_admin             = $(has_role "$(env_value olympus.multisig.dao)" yrf_admin)"
    echo "DAO MS backing_admin         = $(has_role "$(env_value olympus.multisig.dao)" backing_admin)"
}
