#!/bin/sh
# Gateway role: funnels every connection through userlandhost-spawn.

set -e

CONF=/etc/userlandhost/config
# shellcheck source=/dev/null
[ -r "$CONF" ] && . "$CONF"

: "${ULH_PORT:?userlandhost-gateway: ULH_PORT is not set; refusing to start.}"
: "${ULH_FRONTEND:?userlandhost-gateway: ULH_FRONTEND is not set; refusing to start.}"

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
        : "${ULH_SSH_USER:?userlandhost-gateway: ULH_SSH_USER is not set; refusing to start.}"
        : "${ULH_SSH_PASSWORD:?userlandhost-gateway: ULH_SSH_PASSWORD is not set; refusing to start.}"
        id -u "${ULH_SSH_USER}" >/dev/null 2>&1 \
            || useradd -m -s /bin/bash -d "/home/${ULH_SSH_USER}" "${ULH_SSH_USER}"
        echo "${ULH_SSH_USER}:${ULH_SSH_PASSWORD}" | chpasswd

        mkdir -p /var/run/sshd /etc/ssh/sshd_config.d
        cat >/etc/ssh/sshd_config.d/userlandhost.conf <<'EOF'
PermitRootLogin no
PasswordAuthentication yes
PermitUserEnvironment no
AllowTcpForwarding no
X11Forwarding no
AllowAgentForwarding no
PermitTunnel no
ClientAliveInterval 60
ClientAliveCountMax 5
MaxStartups 30:50:60
MaxSessions 1
LoginGraceTime 30
MaxAuthTries 3
PermitTTY yes
ForceCommand /usr/local/bin/userlandhost-spawn
EOF
        echo "AllowUsers ${ULH_SSH_USER}" >>/etc/ssh/sshd_config.d/userlandhost.conf
        : "${ULH_SSH_HOST_KEY?userlandhost-gateway: ULH_SSH_HOST_KEY is not set; refusing to start.}"
        host_key="${ULH_SSH_HOST_KEY}"
        if [ -n "${host_key}" ]; then
            if [ ! -f "${host_key}" ]; then
                echo "userlandhost-gateway: ULH_SSH_HOST_KEY=${host_key} not found; refusing to start." >&2
                exit 1
            fi
            chown root:root "${host_key}"
            chmod 600 "${host_key}"
            echo "HostKey ${host_key}" >>/etc/ssh/sshd_config.d/userlandhost.conf
        else
            ssh-keygen -A >/dev/null
        fi
        /usr/sbin/sshd -t
        echo "userlandhost-gateway: SSH front-end on :${port}" >&2
        exec /usr/sbin/sshd -D -e -p "${port}"
        ;;
    *)
        echo "userlandhost-gateway: unknown ULH_FRONTEND='${ULH_FRONTEND}' (expected ssh or tcp); refusing to start." >&2
        exit 1
        ;;
esac
