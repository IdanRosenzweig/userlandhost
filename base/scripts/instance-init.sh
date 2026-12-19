#!/bin/bash
# Instance role: throwaway per-connection box.

set -Eeuo pipefail

CONF=/etc/userlandhost/config
# shellcheck source=/dev/null
[ -r "$CONF" ] && . "$CONF"

: "${ULH_SETUP_LOOP:?userlandhost-instance: ULH_SETUP_LOOP must be set}"
: "${ULH_COMMAND?userlandhost-instance: ULH_COMMAND must be set}"
: "${ULH_TIMEOUT_IDLE:?userlandhost-instance: ULH_TIMEOUT_IDLE must be set}"
: "${ULH_BANNER:?userlandhost-instance: ULH_BANNER must be set}"
: "${ULH_WORKLOAD_BANNER?userlandhost-instance: ULH_WORKLOAD_BANNER must be set}"
: "${ULH_TIMEOUT_TOTAL:?userlandhost-instance: ULH_TIMEOUT_TOTAL must be set}"
: "${ULH_USER:?userlandhost-instance: ULH_USER must be set}"

# Loop device nodes for mounts
if [ "${ULH_SETUP_LOOP}" = 1 ]; then
    modprobe loop 2>/dev/null || true
    [ -e /dev/loop-control ] || mknod -m 0660 /dev/loop-control c 10 237 2>/dev/null || true
    for i in $(seq 0 31); do
        [ -e "/dev/loop${i}" ] || mknod -m 0660 "/dev/loop${i}" b 7 "${i}" 2>/dev/null || true
    done
fi

# Per-instance secret
if [ -n "${ULH_SECRET:-}" ]; then
    : "${ULH_SECRET_PATH:?userlandhost-instance: ULH_SECRET_PATH must be set}"
    secret_path="${ULH_SECRET_PATH}"
    printf '%s\n' "${ULH_SECRET}" >"${secret_path}"
    chown root:root "${secret_path}"
    chmod 0400 "${secret_path}"
fi

# Workload's boot hook
if [ -x /opt/userlandhost/boot.sh ]; then
    /opt/userlandhost/boot.sh
fi

# Remove the instance's own harness bootstrap and config
rm -f /usr/local/bin/userlandhost-instance-init
rm -rf /etc/userlandhost

# Idle timeout
timeout_idle="${ULH_TIMEOUT_IDLE}"
if [ "${timeout_idle}" -gt 0 ] 2>/dev/null; then
    printf '%s\n' "TMOUT=${timeout_idle}" 'readonly TMOUT' 'export TMOUT' \
        >/etc/profile.d/userlandhost-idle.sh
fi

# Start the session: either a fixed command, or an interactive shell
show_banners() {
    if [ "${ULH_BANNER}" = 1 ]; then
        cat <<'EOF'
============================================================
Welcome to userlandhost.
This is a private, disposable instance, reset when you disconnect.
============================================================
EOF
    fi
    local banner="${ULH_WORKLOAD_BANNER}"
    if [ -n "${banner}" ] && [ -e "${banner}" ]; then
        if [ -x "${banner}" ]; then
            "${banner}" || true
        else
            cat -- "${banner}" || true
        fi
    fi
    return 0
}

timeout_total="${ULH_TIMEOUT_TOTAL}"
user="${ULH_USER}"
if [ -n "${ULH_COMMAND}" ]; then
    exec timeout -k 5 "${timeout_total}" \
        setpriv --reuid "$(id -u "${user}")" --regid "$(id -g "${user}")" \
                --init-groups -- /bin/sh -lc "${ULH_COMMAND}"
else
    show_banners
    exec timeout -k 5 "${timeout_total}" su - "${user}"
fi
