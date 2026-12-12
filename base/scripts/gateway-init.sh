#!/bin/sh
# Gateway role: funnels every connection through userlandhost-spawn.

set -e

CONF=/etc/userlandhost/config
# shellcheck source=/dev/null
[ -r "$CONF" ] && . "$CONF"

if [ -z "${ULH_PORT:-}" ]; then
    echo "userlandhost-gateway: ULH_PORT is not set; refusing to start." >&2
    exit 1
fi
if [ -z "${ULH_FRONTEND:-}" ]; then
    echo "userlandhost-gateway: ULH_FRONTEND is not set; refusing to start." >&2
    exit 1
fi

port="${ULH_PORT}"

if [ ! -S /var/run/docker.sock ]; then
    echo "userlandhost-gateway: WARNING /var/run/docker.sock is not mounted;" \
         "connections will not be able to spawn instances." >&2
fi

case "${ULH_FRONTEND}" in
    tcp)
        echo "userlandhost-gateway: TCP front-end on :${port}" >&2
        exec socat -d \
            "TCP-LISTEN:${port},reuseaddr,fork" \
            "EXEC:/usr/local/bin/userlandhost-spawn,pty,stderr,setsid,sigint,sane"
        ;;
    ssh)
        mkdir -p /var/run/sshd
        ssh-keygen -A >/dev/null
        echo "userlandhost-gateway: SSH front-end on :${port}" >&2
        exec /usr/sbin/sshd -D -e -p "${port}"
        ;;
    *)
        echo "userlandhost-gateway: unknown ULH_FRONTEND='${ULH_FRONTEND}' (expected ssh or tcp); refusing to start." >&2
        exit 1
        ;;
esac
