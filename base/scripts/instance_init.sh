#!/usr/bin/env bash
# the instance: prepares the environment as root, then hands it to the user.
set -Eeuo pipefail

here=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
. "$here/common.sh"

# the boot hook of the workload. this path is part of the interface for workloads.
boot_hook=/opt/userlandhost/boot.sh

# loop devices to create
loop_devices=32

# seconds between asking the session to end and killing it
kill_after=5

check_config() {
  require_value ULH_USER
  require_flag ULH_SETUP_LOOP ULH_BANNER
  require_number ULH_TIMEOUT_TOTAL ULH_TIMEOUT_IDLE
  id -u "$ULH_USER" > /dev/null 2>&1 || die "the image has no user '$ULH_USER'"
}

# create_node name type major minor
create_node() { [ -e "/dev/$1" ] || mknod -m 0660 "/dev/$1" "$2" "$3" "$4" 2> /dev/null || true; }

setup_loop() {
  local i
  modprobe loop 2> /dev/null || true
  create_node loop-control c 10 237
  for ((i = 0; i < loop_devices; i++)); do
    create_node "loop$i" b 7 "$i"
  done
}

# store_secret: takes the secret out of the environment, where the session would see it
store_secret() {
  local secret=${ULH_SECRET:-}
  unset ULH_SECRET
  [ -n "$secret" ] || return 0
  require_value ULH_SECRET_PATH
  (umask 077 && printf '%s\n' "$secret" > "$ULH_SECRET_PATH") || die "the secret cannot be stored at $ULH_SECRET_PATH. if the instance is read-only, ULH_SECRET_PATH has to be in one of the ULH_TMPFS."
  chown root:root "$ULH_SECRET_PATH"
  chmod 0400 "$ULH_SECRET_PATH"
}

# prepare_home: a home that is a fresh mount is empty and belongs to root
prepare_home() {
  local home
  home=$(getent passwd "$ULH_USER" | cut -d: -f6)
  mountpoint -q "$home" || return 0
  cp -RT /etc/skel "$home"
  chown -R "$ULH_USER:" "$home"
  chmod 0750 "$home"
}

# remove_harness: the user has no use for it. in a read-only instance it stays, but there is no secret in it.
remove_harness() {
  [ -w "$here" ] || return 0
  rm -rf "$here" "$(dirname "$workload_config")"
}

show_banners() {
  if [ "$ULH_BANNER" = 1 ]; then
    echo "============================================================"
    echo "welcome to userlandhost."
    echo "this is a private, disposable instance, reset when you disconnect."
    echo "============================================================"
  fi

  if [ -x "$ULH_WORKLOAD_BANNER" ]; then
    "$ULH_WORKLOAD_BANNER" || true

  elif [ -f "$ULH_WORKLOAD_BANNER" ]; then
    cat -- "$ULH_WORKLOAD_BANNER"
  fi
}

# run_command: runs the fixed command as the user
run_command() { exec timeout -k "$kill_after" "$ULH_TIMEOUT_TOTAL" setpriv --reuid "$(id -u "$ULH_USER")" --regid "$(id -g "$ULH_USER")" --init-groups -- sh -lc "$ULH_COMMAND"; }

# run_shell: opens a login shell for the user, which ends itself when nothing is typed for too long
run_shell() {
  local options=()
  if [ "$ULH_TIMEOUT_IDLE" -gt 0 ]; then
    export TMOUT=$ULH_TIMEOUT_IDLE
    options+=(--whitelist-environment=TMOUT)
  fi

  exec timeout -k "$kill_after" "$ULH_TIMEOUT_TOTAL" su ${options[@]+"${options[@]}"} - "$ULH_USER"
}

main() {
  load_config
  check_config
  store_secret
  prepare_home
  [ "$ULH_SETUP_LOOP" = 0 ] || setup_loop
  [ ! -x "$boot_hook" ] || "$boot_hook"
  remove_harness

  if [ -n "$ULH_COMMAND" ]; then
    run_command
  fi

  show_banners
  run_shell
}

main
