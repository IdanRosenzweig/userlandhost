#!/usr/bin/env bash
# tells Docker whether the gateway is healthy: it accepts connections, and the reaper gets its work done, which needs Docker to answer.
set -euo pipefail

here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
. "$here/common.sh"
. "$here/gateway_common.sh"

# seconds a round of the reaper may take, on top of the pause between two rounds
patience=90

# is_listening port: looks it up instead of connecting, because a connection to the TCP front end would start an instance
is_listening() { cat /proc/net/tcp /proc/net/tcp6 2> /dev/null | awk -v port="$(printf ':%04X' "$1")" '$4 == "0A" && substr($2, length($2) - 4) == port {found = 1} END {exit !found}'; }

main() {
  local last
  load_config
  is_listening "$ULH_PORT" || die "nothing listens on port $ULH_PORT"
  last=$(cat "$heartbeat_file" 2> /dev/null) || die "the reaper has not finished a round yet"
  [ $(($(date +%s) - last)) -le $((ULH_REAP_INTERVAL + patience)) ] || die "the reaper does not get its work done. does Docker answer?"
}

main
