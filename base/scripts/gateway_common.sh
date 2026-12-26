# what the scripts of the gateway share. it is sourced, never run.

# labels of an instance
name_label=userlandhost_instance
client_label=userlandhost_client
gateway_label=userlandhost_gateway
deadline_label=userlandhost_deadline

# state of a running gateway. only root can read it.
runtime_dir=/run/userlandhost
lock_file=$runtime_dir/launch.lock
secret_file=$runtime_dir/secret
gateway_id_file=$runtime_dir/gateway_id
host_key_file=$runtime_dir/ssh_host_key

# one file per session, named after the instance. it holds the process ID of the launcher.
sessions_dir=$runtime_dir/sessions

# when the reaper last finished a round, in seconds since 1970
heartbeat_file=$runtime_dir/heartbeat

# the log of the gateway container, for messages that are not meant for the client
gateway_log=/proc/1/fd/2

# ask_docker argument...: runs Docker for a short task. a call that hangs must not stop the gateway from doing its work.
ask_docker() { timeout --kill-after 5 30 docker "$@"; }

# read_gateway_id: the container ID of this gateway, or nothing if it is unknown
read_gateway_id() { cat "$gateway_id_file" 2> /dev/null || true; }
