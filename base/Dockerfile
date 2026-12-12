# userlandhost base images.

# gateway
FROM debian:bookworm-slim AS gateway

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install --no-install-recommends -y \
        ca-certificates openssh-server socat curl gcc libc6-dev \
    && rm -rf /var/lib/apt/lists/*

## Default login user (workloads may override).
RUN useradd -m -s /bin/bash -d /home/user user \
    && echo 'user:user' | chpasswd

## remove sshd's motd so it doesn't interfere with our banners
RUN sed -i '/pam_motd/d' /etc/pam.d/sshd

## Default gateway config
COPY scripts/config_default.gateway /etc/userlandhost/config

## docker CLI only (no daemon), as a single static binary.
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

COPY scripts/gateway-init.sh scripts/launch-new-instance.sh scripts/spawn.c /opt/userlandhost/scripts/
RUN set -eux; \
    install -o root -g root -m 0755 /opt/userlandhost/scripts/gateway-init.sh /usr/local/bin/userlandhost-gateway-init; \
    install -o root -g root -m 0755 /opt/userlandhost/scripts/launch-new-instance.sh /usr/local/bin/userlandhost-launch-new-instance; \
    gcc -std=gnu11 -O2 \
        -Wall -Wextra -Wpedantic -Wshadow -Wconversion -Wsign-conversion \
        -Wcast-qual -Wwrite-strings -Wstrict-prototypes -Wmissing-prototypes \
        -Wformat=2 -Wundef -Wvla -Werror \
        -o /usr/local/bin/userlandhost-spawn /opt/userlandhost/scripts/spawn.c; \
    chown root:root /usr/local/bin/userlandhost-spawn; \
    chmod 4755 /usr/local/bin/userlandhost-spawn; \
    rm -rf /opt/userlandhost/scripts; \
    rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub

ENTRYPOINT ["/usr/local/bin/userlandhost-gateway-init"]


# instance
FROM debian:bookworm-slim AS instance

ENV DEBIAN_FRONTEND=noninteractive \
    PYTHONUNBUFFERED=1

RUN apt-get update && apt-get install --no-install-recommends -y \
        ca-certificates procps iproute2 \
    && rm -rf /var/lib/apt/lists/*

# Default login user (workloads may override).
RUN useradd -m -s /bin/bash -d /home/user user \
    && echo 'user:user' | chpasswd

## Default instance config
COPY scripts/config_default.instance /etc/userlandhost/config

COPY scripts/instance-init.sh /opt/userlandhost/scripts/
RUN install -o root -g root -m 0755 /opt/userlandhost/scripts/instance-init.sh /usr/local/bin/userlandhost-instance-init \
    && rm -rf /opt/userlandhost/scripts

ENTRYPOINT ["/usr/local/bin/userlandhost-instance-init"]
