#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Olympus Association
# SPDX-License-Identifier: Unlicense

set -euo pipefail

usage() {
    printf '%s\n' "Usage: bash shell/quote-ohm-susde-tick.sh [--block NUMBER]" \
        "Uses Foundry's mainnet RPC and the latest block by default." \
        "Set MAINNET_RPC_URL only to override the configured endpoint."
}

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

case $# in
    0) block= ;;
    1)
        [[ $1 == "--help" || $1 == "-h" ]] || fail "$(usage)"
        usage
        exit 0
        ;;
    2)
        [[ $1 == "--block" && $2 =~ ^[0-9]+$ ]] || fail "$(usage)"
        block=$2
        ;;
    *) fail "$(usage)" ;;
esac

command -v cast > /dev/null || fail "Foundry cast is required."
command -v bc > /dev/null || fail "bc is required."
export ETH_RPC_URL=${MAINNET_RPC_URL:-mainnet}
export LC_ALL=C

chain_read() {
    # RPC errors can contain the configured URL. Report only the command and target.
    cast "$@" 2> /dev/null || fail "cast $1 ${2:-} failed. Check the mainnet RPC and block."
}

read_uint() {
    local output value
    output=$(chain_read "$@") || return 1
    read -r value _ <<< "$output"
    [[ $value =~ ^[0-9]+$ ]] || fail "Expected an unsigned integer from cast $1 ${2:-}."
    printf '%s\n' "$value"
}

chain_id=$(read_uint chain-id)
[[ $chain_id == 1 ]] || fail "The configured RPC must point to Ethereum mainnet."
if [[ -z $block ]]; then
    block=$(read_uint block-number)
fi
timestamp=$(read_uint block "$block" --field timestamp)

read_feed() {
    local feed=$1 max_age=$2 decimals data answer updated
    decimals=$(read_uint call "$feed" 'decimals()(uint8)' --block "$block") || return 1
    data=$(chain_read call "$feed" 'latestRoundData()(uint80,int256,uint256,uint256,uint80)' --block "$block") || return 1
    read -r answer updated <<< "$(awk 'NR == 2 { answer = $1 } NR == 4 { print answer, $1 }' <<< "$data")"
    if [[ ! $answer =~ ^[1-9][0-9]*$ || ! $updated =~ ^[1-9][0-9]*$ ]] ||
        ((updated > timestamp || timestamp - updated > max_age)); then
        fail "Unavailable USDe quote from $feed at block $block."
    fi
    bc <<< "scale=0; $answer * 10^18 / 10^$decimals"
}

price=0x465cCc69d285415Bce199f855d3A68ea3537F8FE
ohm=0x64aa3364F17a4D01c6f1751Fd97C2BD3D7e7f1D5
susde=0x9D39A5DE30e57443BfF2A8307A4256c8797A3497
ohm_usd=$(read_uint call "$price" 'getPrice(address)(uint256)' "$ohm" --block "$block")
assets_per_share=$(read_uint call "$susde" 'convertToAssets(uint256)(uint256)' 1000000000000000000 --block "$block")
chainlink=$(read_feed 0xa569d910839ae8865da8f8e70fffb0cba869f961 86400)
redstone=$(read_feed 0xbc5fbcf58ceaea19d523abc76515b9aefb5cfd58 86400)
api3=$(read_feed 0x22a35f4bdd167eaf7cbf0c0dc0c2001071714cc6 90000)
quotes=$(printf '%s\n' "$chainlink" "$redstone" "$api3" | sort -n)
{
    read -r low
    read -r median
    read -r high
} <<< "$quotes"

# Normalize USD prices to 18 decimals. Reject a quote outside the 1% median
# band before using the average. The token1/token0 base-unit ratio is the
# human sUSDe/OHM price times 10^(18 - 9).
result=$(
    bc -l << EOF
define q() {
    scale=0
    if (($median - $low) * 100 > $median) { print "deviation\n"; return (0) }
    if (($high - $median) * 100 > $median) { print "deviation\n"; return (0) }
    u=($low + $median + $high)/3
    s=u * $assets_per_share / 10^18
    if ($ohm_usd == 0 || s == 0) { print "price\n"; return (0) }
    scale=60
    r=$ohm_usd * 10^9 / s
    b=1.0001
    x=l(r)/l(b)
    scale=0
    t=x/1
    if (x<t) t=t-1
    if (t < -887272 || t >= 887272) { print "tick\n"; return (0) }
    scale=60
    if (b^t > r || r >= b^(t+1)) { print "tick\n"; return (0) }
    h=r/10^9 + .00000000005
    scale=10
    print t, " ", h/1, "\n"
    return (0)
}
z=q()
EOF
)
case "$result" in
    deviation) fail "USDe quotes differ from their median by more than 1%." ;;
    price) fail "OHM and sUSDe prices must be positive." ;;
    tick) fail "Cannot verify the tick against the Uniswap v3 price bounds." ;;
esac
read -r tick ratio <<< "$result"
[[ $tick =~ ^-?[0-9]+$ && $ratio =~ ^[0-9]*\.[0-9]{10}$ ]] || fail "Could not calculate the initial tick."
printf 'block=%s initialTick=%s sUSDe/OHM=%s\n' "$block" "$tick" "$ratio"
