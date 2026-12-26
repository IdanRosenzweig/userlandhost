#!/usr/bin/env bash
# starts one instance, connects it to the client, and removes it when either of them is done.
#
#   launch_instance.sh terminal|no_terminal <client address>   from spawn, as root and with a clean environment
#   launch_instance.sh check                                   from the gateway when it starts: whether this config works
set -euo pipefail

here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
. "$here/common.sh"
. "$here/gateway_common.sh"

# the process that holds the connection. it is gone as soon as the client is.
connection=$PPID

# the address of the client
client=

# the instance, the Docker client that is attached to it, and the process that watches the connection, once there are any
instance=
session=
watcher=

# what Docker is told about it
args=()

# check_config: a limit that is missing or unreadable must stop the launch, not disappear
check_config() {
  require_value ULH_NAME ULH_INSTANCE_IMAGE ULH_NETWORK ULH_MEMORY ULH_CPUS
  require_number ULH_PIDS ULH_CORE_LIMIT ULH_MAX_INSTANCES ULH_MAX_PER_CLIENT ULH_TIMEOUT_TOTAL ULH_TIMEOUT_GRACE ULH_LAUNCH_WAIT
  require_flag ULH_PRIVILEGED ULH_NO_NEW_PRIVILEGES ULH_READ_ONLY
}

# log message...: for whoever runs the gateway, not for the client
log() { say "$@" 2>> "$gateway_log" || true; }

# add_list option comma,separated,values: adds the option once for each value
add_list() {
  local value values
  IFS=, read -ra values <<< "$2"
  for value in ${values[@]+"${values[@]}"}; do
    [ -z "$value" ] || args+=("$1" "$value")
  done
}

# add_session terminal: how the instance is run. its output goes to the client only, not into log files on the host.
add_session() {
  args+=(--rm --init --interactive --stop-timeout 2 --log-driver none --env "TERM=$TERM")
  [ "$1" != terminal ] || args+=(--tty)
}

add_privileges() {
  args+=(--network "$ULH_NETWORK")
  [ "$ULH_NO_NEW_PRIVILEGES" = 0 ] || args+=(--security-opt no-new-privileges)
  if [ "$ULH_PRIVILEGED" = 1 ]; then
    args+=(--privileged)
    return
  fi

  add_list --cap-drop "$ULH_DROP_CAPS"
  add_list --cap-add "$ULH_CAPS"
  add_list --device "$ULH_DEVICES"
}

add_limits() {
  args+=(--memory "$ULH_MEMORY" --memory-swap "$ULH_MEMORY" --cpus "$ULH_CPUS" --pids-limit "$ULH_PIDS" --ulimit "core=$ULH_CORE_LIMIT")
  [ -z "$ULH_NOFILE" ] || args+=(--ulimit "nofile=$ULH_NOFILE")
  [ "$ULH_READ_ONLY" = 0 ] || args+=(--read-only)
  add_storage_limit
}

# add_storage_limit: Docker's own limit does not cover /etc/hosts, /etc/hostname and /etc/resolv.conf, which are files of the host.
# root in the instance could fill the disk of the host through them, so the size of each single file is limited as well.
add_storage_limit() {
  local size bytes
  [ -n "$ULH_STORAGE_SIZE" ] || return 0
  size=${ULH_STORAGE_SIZE^^}
  size=${size%B}
  bytes=$(numfmt --from=iec "${size%I}" 2> /dev/null) || die "ULH_STORAGE_SIZE must be a size like 500m or 2g, not '$ULH_STORAGE_SIZE'"
  args+=(--storage-opt "size=$ULH_STORAGE_SIZE" --ulimit "fsize=$bytes")
}

# add_tmpfs: mounts path:size[:mode]. Docker mounts them, so the instance needs no privileges for that.
add_tmpfs() {
  local entry entries path size mode
  IFS=, read -ra entries <<< "$ULH_TMPFS"
  for entry in ${entries[@]+"${entries[@]}"}; do
    IFS=: read -r path size mode <<< "$entry"
    [[ "$path" == /* && -n "$size" ]] || die "ULH_TMPFS must be a list of path:size[:mode], not '$entry'"
    args+=(--tmpfs "$path:exec,nosuid,nodev,size=$size,mode=${mode:-1777}")
  done
}

# add_labels client: how the instance is counted, and how the reaper knows when to remove it
add_labels() {
  args+=(--label "$name_label=$ULH_NAME" --label "$client_label=$1" --label "$gateway_label=$(read_gateway_id)")
  [ "$ULH_TIMEOUT_TOTAL" = 0 ] || args+=(--label "$deadline_label=$(($(date +%s) + ULH_TIMEOUT_TOTAL + ULH_TIMEOUT_GRACE))")
}

# add_secret: passes it through the environment, because arguments are visible in the process list.
# the errors of the command are not for the client.
add_secret() {
  if [ -n "$ULH_SECRET_COMMAND" ]; then
    ULH_SECRET=$("$ULH_SECRET_COMMAND" < /dev/null 2>> "$gateway_log") || die "could not create the secret of this instance"

  elif [ -r "$secret_file" ]; then
    ULH_SECRET=$(< "$secret_file")
  fi

  [ -n "$ULH_SECRET" ] || return 0
  export ULH_SECRET
  args+=(--env ULH_SECRET)
}

# count_instances [filter]: how many instances of this workload exist, including those that are about to start
count_instances() {
  local ids
  ids=$(ask_docker ps --all --quiet --filter "label=$name_label=$ULH_NAME" "$@") || return 1
  wc -w <<< "$ids"
}

# refuse message...: gives up the lock first. the message goes to the client, and nobody should have to wait for that.
refuse() {
  exec {lock}>&-
  die "$@"
}

# check_room client: refuses the client if there are too many instances. if they cannot be counted, there is no room.
check_room() {
  local total own
  total=$(count_instances 2>> "$gateway_log") || refuse "the service is unavailable. try again shortly."
  [ "$total" -lt "$ULH_MAX_INSTANCES" ] || refuse "all $ULH_MAX_INSTANCES instances are in use. try again shortly."

  [ "$ULH_MAX_PER_CLIENT" != 0 ] || return 0
  own=$(count_instances --filter "label=$client_label=$1" 2>> "$gateway_log") || refuse "the service is unavailable. try again shortly."
  [ "$own" -lt "$ULH_MAX_PER_CLIENT" ] || refuse "you already have $own instances. close one first."
}

# create_instance client: counts and creates under a lock, so that simultaneous connections cannot all see the last free place.
# Docker finishes what it began even if its client is killed. so the client gets a session of its own, where a hangup does not reach it,
# and the launcher always learns the ID of what it has to remove. the time is enough to pull an image, but not endless, because of the lock.
create_instance() {
  local lock
  exec {lock}> "$lock_file"
  flock --timeout "$ULH_LAUNCH_WAIT" "$lock" || die "the service is busy. try again shortly."
  check_room "$1"
  instance=$(exec setsid timeout --kill-after 5 300 docker create "${args[@]}" "$ULH_INSTANCE_IMAGE" 2>> "$gateway_log") || refuse "could not create your instance"
  echo "$$" > "$sessions_dir/$instance"
  log "instance ${instance:0:12} created for $1"
  exec {lock}>&-
}

# clean_up: usually Docker has removed the instance already. nothing may interrupt this.
# the Docker client goes first: while it is stuck with output that nobody reads, Docker cannot remove the instance.
clean_up() {
  trap '' HUP INT PIPE TERM
  [ -z "$watcher" ] || kill "$watcher" 2> /dev/null || true
  if [ -n "$session" ]; then
    # bash reports what it kills, but the client may be gone, and it is none of its business
    { kill -KILL "$session" && wait "$session"; } 2> /dev/null || true
  fi

  [ -n "$instance" ] || return 0
  setsid --wait timeout --kill-after 5 60 docker rm --force --volumes "$instance" > /dev/null 2>&1 || true
  rm -f "$sessions_dir/$instance"
  log "instance ${instance:0:12} of $client ended"
}

# attach: runs the instance until the session ends or the client is gone.
# Docker does not notice the latter: without a terminal nothing tells it, and with one a program in the instance can ignore the hangup.
attach() {
  local code=0
  docker start --attach --interactive "$instance" <&0 &
  session=$!
  tail --pid="$connection" --follow /dev/null > /dev/null 2>&1 &
  watcher=$!
  wait -n "$session" "$watcher" || code=$?
  return "$code"
}

# prepare terminal: everything Docker is told, except for the secret
prepare() {
  load_config
  check_config
  add_session "$1"
  add_privileges
  add_limits
  add_tmpfs
  add_labels "$client"
}

# check: starts an instance that does nothing. a mistake in the config stops the gateway.
# what Docker complains about is only a warning, because it may be over when the first client comes.
check() {
  local output
  TERM=dumb
  client=check
  prepare no_terminal
  [ -z "$ULH_SECRET_COMMAND" ] || command -v "$ULH_SECRET_COMMAND" > /dev/null || say "warning: ULH_SECRET_COMMAND=$ULH_SECRET_COMMAND cannot be run, so connections cannot get an instance"
  output=$(ask_docker run --pull never "${args[@]}" --entrypoint true "$ULH_INSTANCE_IMAGE" 2>&1 < /dev/null) || say "warning: a test instance did not start, so connections may not get one either: $output"
}

main() {
  local terminal=$1
  if [ "$terminal" = check ]; then
    check
    return
  fi

  client=$2
  [ "$connection" != 1 ] || die "the client is gone"
  prepare "$terminal"
  add_secret

  # a client that is gone causes one of these signals
  trap clean_up EXIT
  trap 'exit 1' HUP INT PIPE TERM
  create_instance "$client"
  attach
}

main "$@"
