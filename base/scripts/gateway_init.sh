#!/usr/bin/env bash
# the gateway: accepts connections and hands each of them to spawn.
set -euo pipefail

here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
. "$here/common.sh"
. "$here/gateway_common.sh"

check_config() {
  require_value ULH_NAME ULH_FRONTEND ULH_INSTANCE_IMAGE
  require_number ULH_PORT ULH_MAX_INSTANCES ULH_REAP_INTERVAL
  [ "$ULH_REAP_INTERVAL" -gt 0 ] || die "ULH_REAP_INTERVAL must be at least 1"
}

# warn_about_config: settings that work, but weaken the isolation
warn_about_config() {
  # Docker does not care about upper and lower case here
  if [ "$ULH_PRIVILEGED" = 1 ] || [[ ",${ULH_CAPS^^}," =~ ,(CAP_)?(ALL|SYS_ADMIN|SYS_MODULE|SYS_PTRACE|SYS_RAWIO|DAC_READ_SEARCH|BPF), ]]; then
    say "warning: with these privileges, a user who becomes root in an instance controls the whole host. if they are only needed to mount a tmpfs, use ULH_TMPFS instead."
  fi

  [ -z "$ULH_DEVICES" ] || say "warning: a user who becomes root in an instance controls the devices in ULH_DEVICES. with a disk of the host, that is the whole host."
  [ "$ULH_NETWORK" != host ] || say "warning: with ULH_NETWORK=host, instances reach everything that listens on the host"
  [ -n "$ULH_STORAGE_SIZE" ] || [ "$ULH_READ_ONLY" = 1 ] || say "warning: nothing bounds what an instance writes to the host's disk. set ULH_READ_ONLY=1 with ULH_TMPFS, or ULH_STORAGE_SIZE."
}

# find_gateway_id: prints the ID of this container. it is the hostname, unless somebody chose another one.
find_gateway_id() { docker ps --quiet --no-trunc --filter "id=$(hostname)" 2> /dev/null || true; }

# prepare_runtime secret: creates the state the launcher needs
prepare_runtime() {
  install -d -m 0700 "$runtime_dir"

  # what an earlier run left here names processes that are gone
  rm -rf "$sessions_dir"
  mkdir "$sessions_dir"
  find_gateway_id > "$gateway_id_file"
  rm -f "$secret_file"
  [ -z "$1" ] || (umask 077 && printf '%s' "$1" > "$secret_file")
}

# remove_leftovers: needs Docker, like everything else here
remove_leftovers() {
  if ! docker version > /dev/null 2>&1; then
    say "warning: Docker does not answer, so connections cannot get an instance. is its socket mounted?"
  fi

  "$here/reap_instances.sh" leftovers || true
}

# stop: ends the gateway and all of its instances. the lock keeps connections from creating more of them meanwhile.
stop() {
  local lock
  trap '' INT TERM
  say "stopping"
  kill "$front_end" 2> /dev/null || true
  exec {lock}> "$lock_file"
  flock --timeout 3 "$lock" || true
  "$here/reap_instances.sh" leftovers || true
  exit 0
}

# serve command...: runs the front end, and next to it the reaper, without which there is no time limit.
# clients can use up the processes or the memory of the gateway, and that can kill the reaper. then it is started again.
# if even that fails, this script ends and the gateway with it, so there are never connections without a reaper.
serve() {
  local front_end reaper
  "$here/launch_instance.sh" check || die "no instance can be started with this config"
  "$@" &
  front_end=$!
  trap stop INT TERM
  while true; do
    "$here/reap_instances.sh" watch &
    reaper=$!
    wait -n "$front_end" "$reaper" || true
    kill -0 "$front_end" 2> /dev/null || die "the front end has stopped"
    say "the reaper has stopped. starting it again."
    sleep 1
  done
}

# read_credential name: prints the value of ULH_SSH_<name>, or the first line of the file ULH_SSH_<name>_FILE
read_credential() {
  local value_key=ULH_SSH_$1 file_key=ULH_SSH_$1_FILE value
  local file=${!file_key}
  value=${!value_key}
  [ -z "$value" ] || [ -z "$file" ] || die "set only one of $value_key and $file_key"
  if [ -n "$file" ]; then
    [ -r "$file" ] || die "$file_key=$file cannot be read"
    IFS= read -r value < "$file" || true
  fi

  [ -n "$value" ] || die "set $value_key or $file_key"
  printf '%s' "$value"
}

# create_login user password
create_login() {
  [[ "$1" =~ ^[[:alnum:]_][[:alnum:]_.-]*$ && "$1" != root ]] || die "'$1' cannot be used as the SSH user"
  id -u "$1" > /dev/null 2>&1 || useradd --create-home --shell /bin/bash "$1"
  chpasswd <<< "$1:$2"
}

# prepare_host_key: copies the key of the workload, or generates one that lives as long as this container
prepare_host_key() {
  if [ -n "$ULH_SSH_HOST_KEY" ]; then
    [ -f "$ULH_SSH_HOST_KEY" ] || die "ULH_SSH_HOST_KEY=$ULH_SSH_HOST_KEY was not found"
    install -m 0600 "$ULH_SSH_HOST_KEY" "$host_key_file"

  elif [ ! -f "$host_key_file" ]; then
    ssh-keygen -q -t ed25519 -N '' -C '' -f "$host_key_file"
  fi
}

serve_ssh() {
  local user password
  user=$(read_credential USER)
  password=$(read_credential PASSWORD)
  create_login "$user" "$password"
  prepare_host_key

  # sshd wants this directory for the part of it that handles clients before they log in
  mkdir -p /run/sshd
  local options=(-f "$here/sshd_config" -p "$ULH_PORT" -h "$host_key_file" -o "AllowUsers=$user" -o "ForceCommand=$here/spawn")
  "$(command -v sshd)" -t "${options[@]}"
  remove_leftovers
  say "SSH front end on port $ULH_PORT"
  serve "$(command -v sshd)" -D -e "${options[@]}"
}

serve_tcp() {
  remove_leftovers
  say "TCP front end on port $ULH_PORT"

  # keepalive finds clients that vanished without closing the connection. sshd does that by itself.
  # there is no login, so connections are bounded here as well. a few more than instances can tell the client that it is full.
  serve socat -d "TCP-LISTEN:$ULH_PORT,reuseaddr,fork,keepalive,keepidle=60,keepintvl=15,keepcnt=4,max-children=$((ULH_MAX_INSTANCES + 8))" "EXEC:$here/spawn,pty,stderr,setsid,sigint,sane"
}

main() {
  # the secret can also come from whoever starts the gateway
  local secret=${ULH_SECRET:-}
  unset ULH_SECRET
  load_config
  check_config
  warn_about_config
  prepare_runtime "${ULH_SECRET:-$secret}"

  case "$ULH_FRONTEND" in
    ssh) serve_ssh ;;
    tcp) serve_tcp ;;
    *) die "ULH_FRONTEND must be ssh or tcp, not '$ULH_FRONTEND'" ;;
  esac
}

main
