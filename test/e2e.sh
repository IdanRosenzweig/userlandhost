#!/usr/bin/env bash
# end-to-end test: runs real gateways and proves every property from the client's side and from inside real instances.
# it runs in a container (see run_e2e.sh). the groups of tests run side by side, each with gateways of its own.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
run=ulh_e2e_$(hostname)
work=$(mktemp -d)
port=2222

export E2E_PASSWORD=e2e_password SSH_ASKPASS="$here/askpass.sh" SSH_ASKPASS_REQUIRE=force
ssh_options=(-p "$port" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=10 -o NumberOfPasswordPrompts=1)

# ---- helpers ----

contains() { [[ "$1" == *"$2"* ]]; }
lacks() { [[ "$1" != *"$2"* ]]; }

# verdict name details command...: passes if the command succeeds
verdict() {
  local name=$1 details=$2
  shift 2
  if "$@"; then
    echo "  ok    $name"

  else
    echo "  fail  $name: ${details:0:500}"
  fi
}

matches() { [[ "$1" =~ $2 ]]; }

# expect name text output, expect_not name text output
expect() { verdict "$1" "want *$2*, got: $3" contains "$3" "$2"; }
expect_not() { verdict "$1" "must not contain *$2*: $3" lacks "$3" "$2"; }

# wait_until seconds command...: retries until the command succeeds
wait_until() {
  local end=$((SECONDS + $1))
  shift
  while ! "$@"; do
    [ "$SECONDS" -lt "$end" ] || return 1
    sleep 0.3
  done
}

# create_gateway name [setting...]: a gateway that is not running yet. later settings win.
create_gateway() {
  local name=$1 config=$work/$1.config
  shift
  { cat "$here/configs/gateway"; printf '%s\n' "ULH_NAME=${run}_$name" "$@"; } > "$config"
  chmod 0644 "$config"
  docker create --name "${run}_$name" --network "$run" --network-alias "$name" --env "ULH_SECRET=${gateway_secret:-}" --volume /var/run/docker.sock:/var/run/docker.sock userlandhost_e2e_gateway:e2e > /dev/null
  docker cp --quiet "$config" "${run}_$name:/etc/userlandhost/config"
}

is_listening() { (exec 3<> "/dev/tcp/$1/$port") 2> /dev/null; }

# start_gateway name [setting...]
start_gateway() {
  create_gateway "$@"
  docker start "${run}_$1" > /dev/null
  wait_until 15 is_listening "$1" || echo "  fail  gateway $1 did not start: $(gateway_log "$1")"
}

gateway_log() { docker logs "${run}_$1" 2>&1 | tail -20; }

# client gateway [option...]: ssh to a gateway. commands come from the standard input.
client() {
  local gateway=$1
  shift
  timeout 40 ssh "${ssh_options[@]}" "$@" "user@$gateway" 2>&1
}

# in_instance gateway command: the output of a command in a new instance
in_instance() { client "$1" <<< "$2"; }

# hold gateway command [option...]: starts a session that stays open, and sets "held" to its process
hold() {
  local gateway=$1 command=$2
  shift 2
  ssh "${ssh_options[@]}" "$@" "user@$gateway" < <(echo "$command"; sleep 60) > "$work/held_$gateway" 2>&1 &
  held=$!
}

count() { docker ps --all --quiet --filter "label=userlandhost_instance=${run}_$1" | wc -l; }
has_count() { [ "$(count "$1")" -eq "$2" ]; }

# ---- tests ----

test_session() {
  local out
  start_gateway basic
  out=$(in_instance basic 'id -un; cat /run/boot_hook; ls /usr/local/lib/userlandhost /etc/userlandhost; cat /root/secret; root_shell -p -c "cat /root/secret"')
  expect "a login runs as the unprivileged user" $'\nuser\n' "$out"
  expect "the built-in banner is shown" "welcome to userlandhost" "$out"
  expect "the banner of the workload is shown" "banner of the workload" "$out"
  expect "the boot hook ran as root" "boot hook ran as root" "$out"
  expect "the harness is removed" "cannot access '/usr/local/lib/userlandhost'" "$out"
  expect "the config is removed" "cannot access '/etc/userlandhost'" "$out"
  expect "the user cannot read the secret" "/root/secret: Permission denied" "$out"
  expect "setuid programs work by default" "baked_secret" "$out"
  verdict "nothing is left after a normal exit" "$(count basic) left" wait_until 5 has_count basic 0
  expect "a wrong password is refused" "Permission denied" "$(E2E_PASSWORD=wrong client basic < /dev/null)"
}

test_terminal() {
  start_gateway terminal
  expect "the terminal type arrives" "term=vt100." "$(TERM=vt100 client terminal -tt <<< $'echo "term=$TERM."; exit')"
  expect "an odd terminal type does not" "term=xterm-256color." "$(TERM='a;b' client terminal -tt <<< $'echo "term=$TERM."; exit')"
  expect "the exit code arrives" "code=7" "$(client terminal <<< 'exit 7'; echo "code=$?")"
  expect "the idle timeout is set" "tmout=600." "$(in_instance terminal 'echo "tmout=$TMOUT."')"
}

test_confinement() {
  local out
  start_gateway confined
  out=$(in_instance confined 'grep CapBnd /proc/self/status; grep "Max core" /proc/self/limits; cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/pids.max; ls /sys/class/net; mount -t tmpfs x /mnt; root_shell -p -c "setpriv --reuid 0 mount -t proc x /mnt"')
  expect "unneeded capabilities are dropped" "00000000000405fb" "$out"
  expect "crashes do not start the core dump handler of the host" "1                    1" "$out"
  expect "memory is limited" "134217728" "$out"
  expect "processes are limited" $'\n100\n' "$out"
  expect_not "there is no network" "eth0" "$out"
  expect "even root cannot mount" "/mnt: permission denied" "$out"

  hold confined 'sleep 20'
  wait_until 10 has_count confined 1
  expect "output is not stored on the host" "none" "$(docker inspect --format '{{.HostConfig.LogConfig.Type}}' "$(docker ps --quiet --filter "label=userlandhost_instance=${run}_confined")")"
  kill -9 "$held"
}

# tries to reach the Docker socket of the gateway through SSH
test_forwarding() {
  local out
  start_gateway forwarding
  timeout 6 ssh "${ssh_options[@]}" -N -L "$work/docker.sock:/var/run/docker.sock" user@forwarding > /dev/null 2>&1 &
  sleep 3
  expect_not "the Docker socket cannot be forwarded" "Containers" "$(DOCKER_HOST=unix://$work/docker.sock timeout 3 docker info 2>&1)"
  out=$(timeout 6 ssh "${ssh_options[@]}" -o ExitOnForwardFailure=yes -N -R 0:127.0.0.1:1 user@forwarding 2>&1)
  expect "remote forwarding is refused" "remote port forwarding failed" "$out"
}

# a process that ignores the hangup must not keep the instance alive
test_disconnect() {
  local command='trap "" HUP TERM; sleep 100'
  start_gateway disconnect
  hold disconnect "$command" -tt
  verdict "a session with a terminal starts" "$(cat "$work/held_disconnect")" wait_until 10 has_count disconnect 1
  sleep 1
  kill -9 "$held"
  verdict "it is destroyed when the client is gone" "$(count disconnect) left" wait_until 6 has_count disconnect 0

  hold disconnect "$command"
  verdict "a session without a terminal starts" "$(cat "$work/held_disconnect")" wait_until 10 has_count disconnect 1
  sleep 1
  kill -9 "$held"
  verdict "it is destroyed when the client is gone" "$(count disconnect) left" wait_until 6 has_count disconnect 0
}

# the config of the instance allows 1800 seconds, and root stops even that
test_time_limit() {
  start_gateway time_limit ULH_TIMEOUT_TOTAL=6 ULH_TIMEOUT_GRACE=2 ULH_REAP_INTERVAL=1
  hold time_limit 'root_shell -p -c "pkill -STOP -x timeout"; sleep 100'
  verdict "a session starts" "$(cat "$work/held_time_limit")" wait_until 10 has_count time_limit 1
  sleep 4
  verdict "it is alive before the limit" "gone too early" has_count time_limit 1
  verdict "root in the instance cannot outlast the limit" "still there" wait_until 10 has_count time_limit 0
  kill "$held" 2> /dev/null
}

test_instance_limit() {
  local i highest=0 now
  start_gateway crowded ULH_MAX_INSTANCES=3
  for i in $(seq 10); do
    ssh "${ssh_options[@]}" user@crowded < <(echo 'sleep 12'; sleep 12) > "$work/crowd_$i" 2>&1 &
  done

  for i in $(seq 24); do
    now=$(count crowded)
    highest=$((now > highest ? now : highest))
    sleep 0.3
  done

  verdict "10 clients at once get no more than 3 instances" "$highest" [ "$highest" -eq 3 ]
  verdict "the others are told" "$(cat "$work"/crowd_*)" [ "$(grep -l "all 3 instances are in use" "$work"/crowd_* | wc -l)" -eq 7 ]
}

test_client_limit() {
  start_gateway greedy ULH_MAX_PER_CLIENT=1
  hold greedy 'sleep 30'
  wait_until 10 has_count greedy 1
  expect "a client cannot take more than its share" "you already have 1 instances" "$(in_instance greedy id)"
  kill -9 "$held"
  wait_until 6 has_count greedy 0
  expect "it can come back after closing one" "uid=1000" "$(in_instance greedy id)"
}

test_secret() {
  local read_secret='root_shell -p -c "stat -c %a:%U /root/secret; cat /root/secret"' first second out
  start_gateway secrets ULH_SECRET_COMMAND=/usr/local/bin/new_secret
  first=$(in_instance secrets "$read_secret" | tail -2)
  second=$(in_instance secrets "$read_secret" | tail -2)
  verdict "a secret is generated" "$first" matches "$first" $'^400:root\n[0-9a-f]{16}$'
  verdict "each instance has its own" "$first and $second" [ "$first" != "$second" ]

  gateway_secret=from_outside start_gateway fixed_secret
  expect "the gateway passes on the secret it was started with" "from_outside" "$(in_instance fixed_secret "$read_secret")"

  gateway_secret=from_outside start_gateway command ULH_INSTANCE_IMAGE=userlandhost_e2e_instance_command:e2e
  out=$(client command < /dev/null)
  expect "a fixed command runs as the user" "user" "$out"
  expect "it runs to its end" "end_of_env" "$out"
  expect_not "it does not see the secret" "from_outside" "$out"
}

test_read_only() {
  local out
  start_gateway frozen ULH_READ_ONLY=1 ULH_NO_NEW_PRIVILEGES=1 ULH_TMPFS=/tmp:8m,/home/user:8m,/run:4m:0755
  out=$(in_instance frozen 'cd; pwd; ls -A; echo x > note && echo home_ok; echo x > /tmp/x && echo tmp_ok; echo x > /run/x; echo x > /var/tmp/x; dd if=/dev/zero of=big bs=1M count=20; root_shell -p -c "id -u"')
  expect "the home is there" "/home/user" "$out"
  expect "it has the usual files" ".bashrc" "$out"
  expect "it is writable" "home_ok" "$out"
  expect "so is tmp" "tmp_ok" "$out"
  expect "the mode of a mount is applied" "/run/x: Permission denied" "$out"
  expect "the rest is read-only" "/var/tmp/x: Read-only file system" "$out"
  expect "the size of a mount is a limit" "No space left on device" "$out"
  expect "setuid has no effect with no_new_privileges" $'\n1000' "$out"
}

test_restart() {
  start_gateway restarted
  hold restarted 'sleep 100'
  wait_until 10 has_count restarted 1
  docker kill "${run}_restarted" > /dev/null
  sleep 1
  verdict "an instance survives a killed gateway" "nothing to clean up" has_count restarted 1
  docker start "${run}_restarted" > /dev/null
  verdict "the gateway removes it when it is back" "still there" wait_until 8 has_count restarted 0

  # another gateway of the same workload cleans up for one that never comes back
  wait_until 10 is_listening restarted
  hold restarted 'sleep 100'
  wait_until 10 has_count restarted 1
  docker rm --force "${run}_restarted" > /dev/null
  start_gateway successor "ULH_NAME=${run}_restarted" ULH_REAP_INTERVAL=1
  verdict "so does its successor" "still there" wait_until 8 has_count restarted 0
}

# a client whose launcher is stuck at a message must not keep the others out
test_frozen_terminal() {
  local first
  start_gateway freezing ULH_MAX_INSTANCES=1 ULH_LAUNCH_WAIT=5
  hold freezing 'sleep 60'
  first=$held
  wait_until 10 has_count freezing 1
  ssh "${ssh_options[@]}" -tt user@freezing < <(printf '\x13'; sleep 60) > "$work/frozen" 2>&1 &
  sleep 3
  expect "Ctrl-S does not hold back the message of the launcher" "all 1 instances are in use" "$(cat "$work/frozen")"
  kill -9 "$first"
  wait_until 8 has_count freezing 0
  expect "others can still connect" "uid=1000" "$(in_instance freezing id)"
}

# interrupted_launch name command: clients that leave while Docker still works on their instance. "command" is what one of them does.
interrupted_launch() {
  local name=$1
  create_gateway "$name"

  # a Docker client that takes two more seconds to report what it has created
  printf '#!/bin/bash\n[ "$1" = create ] || exec /usr/local/bin/docker "$@"\nid=$(/usr/local/bin/docker "$@") && sleep 2 && echo "$id"\n' > "$work/slow_docker"
  chmod 0755 "$work/slow_docker"
  docker cp --quiet "$work/slow_docker" "${run}_$name:/usr/local/sbin/docker"
  docker start "${run}_$name" > /dev/null
  wait_until 15 is_listening "$name"
  "$2" "$name" &
  held=$!
  verdict "$name: an instance is created" "$(gateway_log "$name")" wait_until 10 has_count "$name" 1
  sleep 0.5
  kill -9 "$(cat "$work/$name.pid")"
  verdict "$name: it does not stay behind" "$(count "$name") left" wait_until 10 has_count "$name" 0
}

press_ctrl_c() {
  ssh "${ssh_options[@]}" -tt "user@$1" < <(wait_until 10 has_count "$1" 1; for _ in $(seq 100); do printf '\x03'; sleep 0.1; done) > /dev/null 2>&1 &
  echo "$!" > "$work/$1.pid"
  wait
}

hang_up() {
  ssh "${ssh_options[@]}" -tt "user@$1" < <(sleep 20) > /dev/null 2>&1 &
  echo "$!" > "$work/$1.pid"
  wait
}

test_ctrl_c() {
  interrupted_launch interrupted press_ctrl_c
  start_gateway keys
  expect "Ctrl-C still works in the instance" "code=130." "$(client keys -tt < <(sleep 3; echo 'sleep 30'; sleep 1; printf '\x03'; sleep 1; echo 'echo "code=$?."; exit'))"
}

test_hang_up() { interrupted_launch hung_up hang_up; }

# kill_reaper gateway: what happens when the gateway runs out of processes or memory. fails if there is no reaper yet.
kill_reaper() { docker exec "${run}_$1" bash -c 'for p in /proc/[0-9]*; do ! tr "\0" " " < "$p/cmdline" | grep -q "[r]eap_instances.sh watch" || { kill -9 "${p#/proc/}" && killed=1; }; done; [ -n "$killed" ]' 2> /dev/null; }

test_reaper() {
  start_gateway unreaped ULH_TIMEOUT_TOTAL=6 ULH_TIMEOUT_GRACE=2 ULH_REAP_INTERVAL=1
  verdict "the reaper runs" "$(gateway_log unreaped)" wait_until 5 kill_reaper unreaped
  hold unreaped 'root_shell -p -c "pkill -STOP -x timeout"; sleep 100'
  verdict "a session starts without a reaper" "$(cat "$work/held_unreaped")" wait_until 10 has_count unreaped 1
  verdict "the time limit holds even if the reaper was killed" "still there" wait_until 14 has_count unreaped 0
  expect "the gateway reports it" "the reaper has stopped" "$(gateway_log unreaped)"
}

# Docker cannot remove an instance as long as its output is stuck, so the gateway has to end the session
test_unread_output() {
  start_gateway unread ULH_CPUS=1 ULH_TIMEOUT_TOTAL=6 ULH_TIMEOUT_GRACE=1 ULH_REAP_INTERVAL=1
  ssh "${ssh_options[@]}" user@unread < <(echo yes; sleep 60) 2> /dev/null | sleep 60 &
  verdict "a client that does not read gets an instance" "$(gateway_log unread)" wait_until 5 has_count unread 1
  sleep 3
  verdict "it cannot outlast the limit that way" "$(count unread) left" wait_until 15 has_count unread 0
  sleep 1
  expect_not "nothing of the session is left in the gateway" "launch_instance" "$(docker top "${run}_unread" -eo pid,args)"
}

# docker stop is the normal way to shut down, so nobody may be left running after it
test_stop() {
  start_gateway stopped
  hold stopped 'root_shell -p -c "pkill -STOP -x timeout"; sleep 100'
  wait_until 10 has_count stopped 1
  sleep 1
  docker stop --time 20 "${run}_stopped" > /dev/null
  verdict "a gateway that is stopped takes its instances with it" "$(count stopped) left" has_count stopped 0
  expect "the log tells who got an instance" "created for 1" "$(gateway_log stopped)"
}

# Docker sometimes cannot remove a container, and the call hangs
test_stuck_docker() {
  local i
  create_gateway stuck ULH_TIMEOUT_TOTAL=5 ULH_TIMEOUT_GRACE=1 ULH_REAP_INTERVAL=1
  cat > "$work/sticky_docker" << 'END'
#!/bin/bash
# while /run/stick exists, the first instance somebody wants to remove cannot be removed
if [ "$1" = rm ] && [ -e /run/stick ]; then
  (set -o noclobber; echo "${@: -1}" > /run/stuck_instance) 2> /dev/null
  [ "$(cat /run/stuck_instance)" != "${@: -1}" ] || exec sleep 1000
fi

exec /usr/local/bin/docker "$@"
END
  chmod 0755 "$work/sticky_docker"
  docker cp --quiet "$work/sticky_docker" "${run}_stuck:/usr/local/sbin/docker"
  docker start "${run}_stuck" > /dev/null
  wait_until 15 is_listening stuck
  docker exec "${run}_stuck" touch /run/stick
  for i in 1 2; do
    hold stuck 'root_shell -p -c "pkill -STOP -x timeout"; sleep 100'
  done

  verdict "two sessions start" "$(count stuck)" wait_until 5 has_count stuck 2
  verdict "an instance that cannot be removed does not hold up the others" "$(count stuck) left" wait_until 15 has_count stuck 1
  sleep 2
  verdict "it really is stuck" "$(count stuck) left" has_count stuck 1
  docker exec "${run}_stuck" rm /run/stick
  verdict "it is removed as well when Docker works again" "$(count stuck) left" wait_until 45 has_count stuck 0
}

# health gateway: what the health check says, and its exit code
health() { docker exec "${run}_$1" userlandhost_health 2>&1; echo "code=$?."; }
is_healthy() { contains "$(health "$1")" "code=0."; }

test_health() {
  start_gateway healthy ULH_REAP_INTERVAL=1
  verdict "a working gateway is healthy" "$(health healthy)" wait_until 10 is_healthy healthy
  start_gateway healthy_tcp ULH_FRONTEND=tcp ULH_REAP_INTERVAL=1
  verdict "so is one with the TCP front end" "$(health healthy_tcp)" wait_until 10 is_healthy healthy_tcp
  verdict "the health check starts no instance" "$(count healthy_tcp)" has_count healthy_tcp 0

  start_gateway sick ULH_REAP_INTERVAL=60
  docker exec "${run}_sick" bash -c 'echo 1 > /run/userlandhost/heartbeat'
  expect "a reaper that is stuck is reported" "the reaper does not get its work done" "$(health sick)"
}

# /etc/hosts is a file of the host that Docker's own limit does not cover
test_storage_limit() {
  local out probe
  if ! probe=$(docker create --storage-opt size=20m userlandhost_e2e_instance:e2e 2> /dev/null); then
    echo "  skip  the storage driver of this Docker has no limit"
    return
  fi

  docker rm "$probe" > /dev/null
  start_gateway bounded ULH_STORAGE_SIZE=20m
  out=$(in_instance bounded 'root_shell -p -c "ulimit -f unlimited; dd if=/dev/zero of=/etc/hosts bs=1M count=40; stat -c size=%s. /etc/hosts"')
  expect "root cannot fill the disk of the host through /etc/hosts" "size=20971520." "$out"
  refuses "an unreadable size is refused" "ULH_STORAGE_SIZE must be a size" ULH_STORAGE_SIZE=lots
}

# raw sockets have no client program, so bash plays one
test_tcp() {
  local out
  start_gateway raw ULH_FRONTEND=tcp
  out=$(exec 3<> "/dev/tcp/raw/$port"; echo 'id -un; exit' >&3; timeout 10 cat <&3)
  expect "the TCP front end gives a shell" "user" "$out"
  verdict "nothing is left after it" "$(count raw) left" wait_until 5 has_count raw 0

  exec 4<> "/dev/tcp/raw/$port"
  echo 'sleep 100' >&4
  verdict "a second one starts" "$(gateway_log raw)" wait_until 10 has_count raw 1

  # field 4 is the state, 01 for an open connection. field 6 starts with 02 if a keepalive timer runs.
  expect "clients that vanish are noticed" "02:" "$(docker exec "${run}_raw" cat /proc/net/tcp /proc/net/tcp6 | awk '$4 == "01" {print $6}')"
  exec 4>&-
  verdict "it is destroyed when the client is gone" "still there" wait_until 8 has_count raw 0
}

# refuses name text setting...: the gateway must stop with a message
refuses() {
  local name=$1 want=$2 gateway=refused_$RANDOM
  shift 2
  create_gateway "$gateway" "$@"
  expect "$name" "$want" "$(timeout 10 docker start --attach "${run}_$gateway" 2>&1)"
}

test_bad_configs() {
  refuses "no password, no gateway" "set ULH_SSH_PASSWORD or" ULH_SSH_PASSWORD=
  refuses "two passwords, no gateway" "set only one of" ULH_SSH_PASSWORD_FILE=/etc/hostname
  refuses "root cannot be the SSH user" "cannot be used as the SSH user" ULH_SSH_USER=root
  refuses "an unknown front end is refused" "must be ssh or tcp" ULH_FRONTEND=telnet
  refuses "an unreadable limit is refused" "must be a whole number" ULH_MAX_INSTANCES=many

  refuses "so is one that only instances need" "ULH_PIDS must be a whole number" ULH_PIDS=lots
  refuses "so is a mount without a size" "ULH_TMPFS must be a list" ULH_TMPFS=/tmp
  start_gateway octal ULH_TIMEOUT_TOTAL=0800
  expect "leading zeros do no harm" "uid=1000" "$(in_instance octal id)"
  start_gateway netless ULH_NETWORK=e2e_missing
  expect "what Docker does not accept causes a warning" "a test instance did not start" "$(gateway_log netless)"
  start_gateway imageless "ULH_INSTANCE_IMAGE=userlandhost_e2e_missing:e2e"
  expect "a missing image is reported" "could not create your instance" "$(in_instance imageless id)"
  start_gateway powerful ULH_CAPS=SYS_ADMIN,NET_RAW
  expect "dangerous privileges cause a warning" "controls the whole host" "$(gateway_log powerful)"
  expect "added capabilities win over dropped ones" "00000000002425fb" "$(in_instance powerful 'grep CapBnd /proc/self/status')"
  start_gateway lowercase ULH_CAPS=sys_admin ULH_DEVICES=/dev/null
  expect "in lower case too" "controls the whole host" "$(gateway_log lowercase)"
  expect "devices cause a warning" "controls the devices" "$(gateway_log lowercase)"

  create_gateway shared
  chown 0:1000 "$work/shared.config" && chmod 0664 "$work/shared.config"
  docker cp --quiet --archive "$work/shared.config" "${run}_shared:/etc/userlandhost/config"
  expect "a config that others can change is refused" "must not be writable by its group" "$(timeout 10 docker start --attach "${run}_shared" 2>&1)"
  start_gateway secretless ULH_SECRET_COMMAND=/missing/program
  expect_not "the client does not see errors of the secret command" "/missing/program" "$(in_instance secretless id)"
}

# somebody who logs in without asking for a session would hold a connection forever
test_idle_connection() {
  local code
  start_gateway idle
  timeout 45 ssh "${ssh_options[@]}" -N user@idle > /dev/null 2>&1
  code=$?
  verdict "a connection without a session is closed" "still open after 45s" [ "$code" -ne 124 ]
}

# ---- run ----

clean_up() {
  jobs -p | xargs -r kill 2> /dev/null
  docker ps --all --format '{{.ID}} {{.Names}} {{.Label "userlandhost_instance"}}' | awk -v run="$run" 'index($0, run) {print $1}' | xargs -r docker rm --force > /dev/null 2>&1
  docker network disconnect "$run" "$(hostname)" > /dev/null 2>&1
  docker network rm "$run" > /dev/null 2>&1
}

main() {
  local group pids=() results passed failed
  trap clean_up EXIT
  docker network create "$run" > /dev/null
  docker network connect "$run" "$(hostname)"

  for group in $(compgen -A function test_); do
    "$group" > "$work/$group.result" 2> "$work/$group.errors" &
    pids+=("$!")
  done

  wait "${pids[@]}"
  for group in $(compgen -A function test_); do
    echo "== ${group#test_}"
    cat "$work/$group.result"
  done

  results=$(cat "$work"/*.result)
  passed=$(grep -c '^  ok' <<< "$results")
  failed=$(grep -c '^  fail' <<< "$results")
  echo
  echo "passed $passed, failed $failed"
  [ "$failed" = 0 ] && [ "$passed" -gt 0 ]
}

main
