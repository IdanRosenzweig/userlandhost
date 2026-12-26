# what the gateway and the instance scripts share. it is sourced, never run.
# the script that sources it sets "here", the directory of the harness.

# where a workload puts its own config. this path is part of the interface for workloads.
workload_config=/etc/userlandhost/config

# say message...: prints a message without mixing it into the output of the session
say() { echo "userlandhost: $*" >&2; }

# die message...: prints a message and gives up
die() {
  say "$*"
  exit 1
}

# check_trusted file: the config is run as root, so nobody else may be able to change it
check_trusted() {
  local owner group mode
  read -r owner group mode < <(stat -L -c '%u %g %a' "$1")
  [ "$owner" = 0 ] || die "$1 must be owned by root"
  [ $((0$mode & 0002)) = 0 ] || die "$1 must not be writable by everybody"
  [ "$group" = 0 ] || [ $((0$mode & 0020)) = 0 ] || die "$1 must not be writable by its group"
}

# load_config: the defaults, then whatever the workload sets
load_config() {
  # shellcheck source=/dev/null
  . "$here/config_default"
  if [ -e "$workload_config" ]; then
    check_trusted "$workload_config"

    # shellcheck source=/dev/null
    . "$workload_config"
  fi
}

# require_value key...: refuses empty settings
require_value() {
  local key
  for key in "$@"; do
    [ -n "${!key:-}" ] || die "$key must be set"
  done
}

# require_number key...: refuses settings that are not a whole number. a limit that cannot be compared would be no limit.
# leading zeros are dropped, because bash would take the rest for an octal number.
require_number() {
  local key
  for key in "$@"; do
    [[ "${!key:-}" =~ ^[0-9]{1,9}$ ]] || die "$key must be a whole number, not '${!key:-}'"
    printf -v "$key" '%d' "$((10#${!key}))"
  done
}

# require_flag key...: refuses settings that are not 0 or 1
require_flag() {
  local key
  for key in "$@"; do
    [[ "${!key:-}" =~ ^[01]$ ]] || die "$key must be 0 or 1, not '${!key:-}'"
  done
}
