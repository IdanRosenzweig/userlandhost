# userlandhost-base — the shared workload-hosting harness. Workloads build FROM
# this, add their system + /etc/userlandhost/config + optional boot.sh, and get
# the gateway/instance roles, isolation, secret injection, caps and timeouts for
# free. See README.md for the authoring contract.

FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive \
    PYTHONUNBUFFERED=1 \
    ULH_ROLE=gateway

# Harness runtime only (no workload toolchains)
RUN apt-get update && apt-get install --no-install-recommends -y \
        bash openssh-server socat util-linux \
        ca-certificates curl procps iproute2 \
        gcc libc6-dev \
    && rm -rf /var/lib/apt/lists/*

# docker CLI only (no daemon), as a single static binary.
ARG DOCKER_CLI_VERSION=27.3.1
RUN set -eux; \
    arch="$(uname -m)"; \
    case "$arch" in \
        x86_64)  dlarch=x86_64 ;; \
        aarch64) dlarch=aarch64 ;; \
        *) echo "unsupported arch: $arch" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://download.docker.com/linux/static/stable/${dlarch}/docker-${DOCKER_CLI_VERSION}.tgz" \
        | tar -xz -C /tmp docker/docker; \
    install -o root -g root -m 0755 /tmp/docker/docker /usr/local/bin/docker; \
    rm -rf /tmp/docker

# Harness scripts, setuid spawner, default policy.
COPY scripts/ /opt/userlandhost/scripts/
RUN set -eux; \
    install -o root -g root -m 0755 /opt/userlandhost/scripts/entrypoint.sh     /usr/local/bin/userlandhost-entrypoint; \
    install -o root -g root -m 0755 /opt/userlandhost/scripts/gateway-init.sh   /usr/local/bin/userlandhost-gateway-init; \
    install -o root -g root -m 0755 /opt/userlandhost/scripts/instance-init.sh  /usr/local/bin/userlandhost-instance-init; \
    install -o root -g root -m 0755 /opt/userlandhost/scripts/run-instance.sh   /usr/local/bin/userlandhost-run-instance; \
    gcc -std=gnu11 -O2 \
        -Wall -Wextra -Wpedantic -Wshadow -Wconversion -Wsign-conversion \
        -Wcast-qual -Wwrite-strings -Wstrict-prototypes -Wmissing-prototypes \
        -Wformat=2 -Wundef -Wvla -Werror \
        -o /usr/local/bin/userlandhost-spawn /opt/userlandhost/scripts/spawn.c; \
    chown root:root /usr/local/bin/userlandhost-spawn; \
    chmod 4755 /usr/local/bin/userlandhost-spawn; \
    mkdir -p /etc/userlandhost; \
    install -o root -g root -m 0644 /opt/userlandhost/scripts/config.defaults /etc/userlandhost/config

# Drop the compiler (only needed to build the spawner) to keep the base lean.
RUN apt-get purge -y gcc libc6-dev 2>/dev/null || true; \
    apt-get autoremove -y 2>/dev/null || true

# No login banner: drop the base image's motd and its pam_motd hooks.
RUN rm -f /etc/motd \
    && rm -f /etc/update-motd.d/* 2>/dev/null || true; \
    sed -i '/pam_motd/d' /etc/pam.d/sshd 2>/dev/null || true

# Default unprivileged account (workloads may override).
RUN useradd -m -s /bin/bash -d /home/user user \
    && echo 'user:user' | chpasswd

# sshd: password login as the unprivileged user, pinned to the spawner.
# gateway-init generates host keys at runtime so every deployment gets unique keys.
RUN mkdir -p /var/run/sshd \
    && sed -i 's/#\?PermitRootLogin.*/PermitRootLogin no/'                /etc/ssh/sshd_config \
    && sed -i 's/#\?PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config \
    && sed -i 's/#\?PermitUserEnvironment.*/PermitUserEnvironment no/'    /etc/ssh/sshd_config \
    && sed -i 's/#\?AllowTcpForwarding.*/AllowTcpForwarding no/'          /etc/ssh/sshd_config \
    && sed -i 's/#\?X11Forwarding.*/X11Forwarding no/'                    /etc/ssh/sshd_config \
    && sed -i 's/#\?AllowAgentForwarding.*/AllowAgentForwarding no/'      /etc/ssh/sshd_config \
    && sed -i 's/#\?PermitTunnel.*/PermitTunnel no/'                      /etc/ssh/sshd_config \
    && sed -i 's/#\?ClientAliveInterval.*/ClientAliveInterval 60/'        /etc/ssh/sshd_config \
    && sed -i 's/#\?ClientAliveCountMax.*/ClientAliveCountMax 5/'         /etc/ssh/sshd_config \
    && sed -i 's/#\?MaxStartups.*/MaxStartups 30:50:60/'                  /etc/ssh/sshd_config \
    && sed -i 's/#\?MaxSessions.*/MaxSessions 1/'                         /etc/ssh/sshd_config \
    && sed -i 's/#\?LoginGraceTime.*/LoginGraceTime 30/'                  /etc/ssh/sshd_config \
    && sed -i 's/#\?MaxAuthTries.*/MaxAuthTries 3/'                       /etc/ssh/sshd_config \
    && printf '\n%s\n%s\n%s\n' \
        'AllowUsers user' \
        'PermitTTY yes' \
        'ForceCommand /usr/local/bin/userlandhost-spawn' >> /etc/ssh/sshd_config \
    && rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub

EXPOSE 2222
ENTRYPOINT ["/usr/local/bin/userlandhost-entrypoint"]
