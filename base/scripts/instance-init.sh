#!/bin/bash
# Instance role: the throwaway per-connection box. As root it preps the sandbox,
# runs the author's boot hook, then drops to an unprivileged shell (or a fixed
# command) under a hard TTL. All of it dies when the user disconnects.

set -Eeuo pipefail

CONF=/etc/userlandhost/config
# shellcheck source=/dev/null
[ -r "$CONF" ] && . "$CONF"

user="${ULH_USER:-user}"
secret_path="${ULH_SECRET_PATH:-/root/secret}"
ttl="${ULH_TTL:-1800}"
idle="${ULH_IDLE:-600}"

# 0) Strip harness-only artifacts that must not be reachable from inside the
#    sandbox: the setuid-root spawner (unneeded here, and local-root surface in a
#    non-privileged workload) and the docker CLI (no socket is mounted here).
chmod u-s /usr/local/bin/userlandhost-spawn 2>/dev/null || true
rm -f /usr/local/bin/docker 2>/dev/null || true

# 1) Loop device nodes for mount workloads (needs ULH_PRIVILEGED=1).
if [ "${ULH_SETUP_LOOP:-0}" = 1 ]; then
    modprobe loop 2>/dev/null || true
    [ -e /dev/loop-control ] || mknod -m 0660 /dev/loop-control c 10 237 2>/dev/null || true
    for i in $(seq 0 31); do
        [ -e "/dev/loop${i}" ] || mknod -m 0660 "/dev/loop${i}" b 7 "${i}" 2>/dev/null || true
    done
fi

# 2) Optional per-instance secret via $ULH_SECRET (else one baked at build).
if [ -n "${ULH_SECRET:-}" ]; then
    printf '%s\n' "${ULH_SECRET}" >"${secret_path}"
    chown root:root "${secret_path}"
    chmod 0400 "${secret_path}"
fi
unset ULH_SECRET

# 3) Author boot hook: start the workload's daemons.
if [ -x /opt/userlandhost/boot.sh ]; then
    /opt/userlandhost/boot.sh
fi

# 4) Idle timeout for the shell (hard TTL enforced below).
if [ "${idle}" -gt 0 ] 2>/dev/null; then
    printf '%s\n' "TMOUT=${idle}" 'readonly TMOUT' 'export TMOUT' \
        >/etc/profile.d/userlandhost-idle.sh
fi

# 5) Hand off to the user, under the hard TTL.
if [ -n "${ULH_COMMAND:-}" ]; then
    # Fixed command as the unprivileged user.
    exec timeout -k 5 "${ttl}" \
        setpriv --reuid "$(id -u "${user}")" --regid "$(id -g "${user}")" \
                --init-groups -- /bin/sh -lc "${ULH_COMMAND}"
else
    # Interactive login shell.
    exec timeout -k 5 "${ttl}" su - "${user}"
fi
