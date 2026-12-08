#!/bin/bash
# Root-owned launcher (invoked by the already-root spawner). Reads the policy
# and `docker run`s one throwaway instance for this connection, wiring the
# user's stdio in. `--rm` + the hard TTL destroy it. $1 = tty|notty.

set -u

CONF=/etc/userlandhost/config  # author-trusted, baked read-only
[ -r "$CONF" ] || { echo "userlandhost: missing $CONF" >&2; exit 1; }
# shellcheck source=/dev/null
. "$CONF"

: "${ULH_IMAGE:?userlandhost: ULH_IMAGE must be set}"
name="${ULH_NAME:-workload}"
label="userlandhost_instance=${name}"
docker=/usr/local/bin/docker

# Concurrency cap: count only this workload's live instances.
active="$("$docker" ps -q --filter "label=${label}" 2>/dev/null | wc -l | tr -d ' ')"
if [ "${active:-0}" -ge "${ULH_MAX_INSTANCES:-32}" ]; then
    echo "userlandhost: this service is at capacity (${active} active). try again shortly." >&2
    exit 1
fi

args=(run --rm --init -i)
[ "${1:-notty}" = tty ] && args+=(-t)

if [ "${ULH_PRIVILEGED:-0}" = 1 ]; then
    args+=(--privileged)
else
    IFS=',' read -ra _caps <<<"${ULH_CAPS:-}"
    for c in "${_caps[@]}"; do [ -n "$c" ] && args+=(--cap-add "$c"); done
    IFS=',' read -ra _devs <<<"${ULH_DEVICES:-}"
    for d in "${_devs[@]}"; do [ -n "$d" ] && args+=(--device "$d"); done
fi

# Optional writable-layer cap. Needs a quota-capable storage driver (e.g. overlay2
# on xfs with pquota); left empty by default so the harness runs anywhere.
[ -n "${ULH_STORAGE_SIZE:-}" ] && args+=(--storage-opt "size=${ULH_STORAGE_SIZE}")

args+=(
    --network "${ULH_NETWORK:-none}"
    --pids-limit "${ULH_PIDS:-200}"
    --memory "${ULH_MEMORY:-512m}"
    --memory-swap "${ULH_MEMORY:-512m}"
    --cpus "${ULH_CPUS:-0.5}"
    --label "$label"
    --stop-timeout 2
    -e ULH_ROLE=instance
    -e "TERM=${TERM:-xterm-256color}"
    "$ULH_IMAGE"
)

exec "$docker" "${args[@]}"
