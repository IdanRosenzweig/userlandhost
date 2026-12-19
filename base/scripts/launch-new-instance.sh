#!/bin/bash

set -u

CONF=/etc/userlandhost/config  # author-trusted, baked read-only
[ -r "$CONF" ] || { echo "userlandhost: missing $CONF" >&2; exit 1; }
# shellcheck source=/dev/null
. "$CONF"

: "${ULH_INSTANCE_IMAGE:?userlandhost: ULH_INSTANCE_IMAGE must be set}"
: "${ULH_NAME:?userlandhost: ULH_NAME must be set}"
: "${ULH_MAX_INSTANCES:?userlandhost: ULH_MAX_INSTANCES must be set}"
: "${ULH_PRIVILEGED:?userlandhost: ULH_PRIVILEGED must be set}"
: "${ULH_STORAGE_SIZE?userlandhost: ULH_STORAGE_SIZE must be set}"
: "${ULH_NOFILE?userlandhost: ULH_NOFILE must be set}"
: "${ULH_NETWORK:?userlandhost: ULH_NETWORK must be set}"
: "${ULH_PIDS:?userlandhost: ULH_PIDS must be set}"
: "${ULH_MEMORY:?userlandhost: ULH_MEMORY must be set}"
: "${ULH_CPUS:?userlandhost: ULH_CPUS must be set}"

label="userlandhost_instance=${ULH_NAME}"
docker=/usr/local/bin/docker

# Maximum instances limit
active="$("$docker" ps -q --filter "label=${label}" 2>/dev/null | wc -l | tr -d ' ')"
if [ "${active:-0}" -ge "$ULH_MAX_INSTANCES" ]; then
    echo "userlandhost: this service reached maximum instances limit (${active} active). try again shortly." >&2
    exit 1
fi

args=(run --rm --init -i)
[ "${1:-notty}" = tty ] && args+=(-t)

if [ "$ULH_PRIVILEGED" = 1 ]; then
    args+=(--privileged)
else
    : "${ULH_CAPS?userlandhost: ULH_CAPS must be set}"
    : "${ULH_DEVICES?userlandhost: ULH_DEVICES must be set}"
    IFS=',' read -ra _caps <<<"$ULH_CAPS"
    for c in "${_caps[@]}"; do [ -n "$c" ] && args+=(--cap-add "$c"); done
    IFS=',' read -ra _devs <<<"$ULH_DEVICES"
    for d in "${_devs[@]}"; do [ -n "$d" ] && args+=(--device "$d"); done
fi

[ -n "$ULH_STORAGE_SIZE" ] && args+=(--storage-opt "size=${ULH_STORAGE_SIZE}")
[ -n "$ULH_NOFILE" ] && args+=(--ulimit "nofile=${ULH_NOFILE}")

args+=(
    --network "$ULH_NETWORK"
    --pids-limit "$ULH_PIDS"
    --memory "$ULH_MEMORY"
    --memory-swap "$ULH_MEMORY"
    --cpus "$ULH_CPUS"
    --label "$label"
    --stop-timeout 2
    -e "TERM=${TERM:-xterm-256color}"
    "$ULH_INSTANCE_IMAGE"
)

exec "$docker" "${args[@]}"
