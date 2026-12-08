#!/bin/sh
# Gateway role: the always-on front-end. Runs no workload code; funnels every
# connection through userlandhost-spawn. Holds the host docker socket, reachable
# only through that one fixed action.

set -e

CONF=/etc/userlandhost/config
# shellcheck source=/dev/null
[ -r "$CONF" ] && . "$CONF"
port="${ULH_PORT:-2222}"

if [ ! -S /var/run/docker.sock ]; then
    echo "userlandhost-gateway: WARNING /var/run/docker.sock is not mounted;" \
         "connections will not be able to spawn instances." >&2
fi

case "${ULH_FRONTEND:-ssh}" in
    tcp)
        echo "userlandhost-gateway: TCP front-end on :${port}" >&2
        exec socat -d \
            "TCP-LISTEN:${port},reuseaddr,fork" \
            "EXEC:/usr/local/bin/userlandhost-spawn,pty,stderr,setsid,sigint,sane"
        ;;
    ssh | *)
        mkdir -p /var/run/sshd
        # Generate any missing host keys at runtime (never baked into the image,
        # so each deployment is unique). Mount a volume at /etc/ssh to persist
        # them across container recreation.
        ssh-keygen -A >/dev/null
        echo "userlandhost-gateway: SSH front-end on :${port}" >&2
        exec /usr/sbin/sshd -D -e -p "${port}"
        ;;
esac
