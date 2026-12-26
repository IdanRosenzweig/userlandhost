#!/usr/bin/env bash
# removes instances that outlived their time limit or their gateway.
# it works from the outside, so nothing a user does inside an instance can stop it.
#
#   reap_instances.sh leftovers   once: all instances of this gateway, when it starts or stops
#   reap_instances.sh watch       forever: expired instances, and those of gateways that are gone
set -uo pipefail

here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
. "$here/common.sh"
. "$here/gateway_common.sh"

# seconds a client has to read the rest of the output after its instance is gone
drain_time=30

# since when the instances of sessions have been gone
declare -A gone_since=()

# list_instances: prints id|deadline|gateway for each instance of this workload
list_instances() { ask_docker ps --all --no-trunc --filter "label=$name_label=$ULH_NAME" --format "{{.ID}}|{{.Label \"$deadline_label\"}}|{{.Label \"$gateway_label\"}}"; }

# is_expired deadline
is_expired() { [ -n "$1" ] && [ "$(date +%s)" -ge "$1" ]; }

# is_abandoned gateway: whether the gateway of an instance has stopped. if Docker does not answer, it has not.
is_abandoned() {
  local running
  [ -n "$1" ] && [ "$1" != "$own_id" ] || return 1
  running=$(ask_docker ps --quiet --filter "id=$1") || return 1
  [ -z "$running" ]
}

# end_session id: stops the launcher of an instance, which then disconnects the client.
# it has to, because Docker does not finish the removal while output is on its way to a client that does not read it.
end_session() {
  local launcher
  launcher=$(cat "$sessions_dir/$1" 2> /dev/null) || return 0
  rm -f "$sessions_dir/$1"
  ! grep -q launch_instance "/proc/$launcher/cmdline" 2> /dev/null || kill "$launcher"
}

# remove id reason
remove() {
  say "removing instance ${1:0:12}: $2"
  end_session "$1"
  ask_docker rm --force --volumes "$1" > /dev/null
}

# reap_leftovers: when the gateway starts or stops it has no clients, so whatever carries its ID has lost its own
reap_leftovers() {
  local id deadline gateway
  [ -n "$own_id" ] || return 0
  while IFS='|' read -r id deadline gateway; do
    [ "$gateway" != "$own_id" ] || remove "$id" "its gateway has stopped" &
  done < <(list_instances)
  wait
}

# reap_sessions list: ends sessions whose instance has been gone for a while. their clients do not read the rest of the output.
reap_sessions() {
  local file id now
  now=$(date +%s)
  for id in "${!gone_since[@]}"; do
    [ -e "$sessions_dir/$id" ] || unset "gone_since[$id]"
  done

  for file in "$sessions_dir"/*; do
    id=${file##*/}
    if [ ! -e "$file" ] || [[ "$1" == *"$id"* ]]; then
      continue
    fi

    : "${gone_since[$id]:=$now}"
    if [ $((now - gone_since[$id])) -ge "$drain_time" ]; then
      say "ending the session of instance ${id:0:12}: its client does not read"
      end_session "$id"
    fi
  done
}

# reap_once: removes side by side, so that an instance Docker cannot remove does not hold up the others
reap_once() {
  local list id deadline gateway
  list=$(list_instances) || return 1
  while IFS='|' read -r id deadline gateway; do
    if [ -z "$id" ]; then
      continue

    elif is_expired "$deadline"; then
      remove "$id" "time limit" &

    elif is_abandoned "$gateway"; then
      remove "$id" "its gateway is gone" &
    fi
  done <<< "$list"
  wait
  reap_sessions "$list"
  date +%s > "$heartbeat_file"
}

main() {
  load_config
  require_value ULH_NAME
  require_number ULH_REAP_INTERVAL
  own_id=$(read_gateway_id)

  case "$1" in
    leftovers) reap_leftovers ;;
    watch)
      while sleep "$ULH_REAP_INTERVAL"; do
        reap_once
      done
      ;;
    *) die "unknown mode '$1'" ;;
  esac
}

main "$@"
