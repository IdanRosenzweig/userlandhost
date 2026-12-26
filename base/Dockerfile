# syntax=docker/dockerfile:1.7
# the userlandhost base images: the targets "gateway" and "instance".

ARG debian_image=debian:bookworm-slim

# the digest makes sure that it is always the same file
ARG docker_cli_image=docker:29.10.2-cli@sha256:cc8dfc3346c62e18fef4a763004e6a4a09edbe23c2796b5a531bc416fea27439

# where the harness lives in both images
ARG harness_dir=/usr/local/lib/userlandhost


# only the Docker client is taken from here
FROM ${docker_cli_image} AS docker_cli


# compiles spawn, so that no compiler ends up in the gateway
FROM ${debian_image} AS builder
ARG harness_dir
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev
COPY scripts/spawn.c /build/
RUN gcc -std=gnu11 -O2 -D_FORTIFY_SOURCE=2 -fstack-protector-strong -fPIE -pie -Wl,-z,relro,-z,now -Wall -Wextra -Wpedantic -Wshadow -Wconversion -Wsign-conversion -Wcast-qual -Wwrite-strings -Wstrict-prototypes -Wmissing-prototypes -Wformat=2 -Wundef -Wvla -Werror "-DLAUNCHER=\"${harness_dir}/launch_instance.sh\"" -o /build/spawn /build/spawn.c


# gateway
FROM ${debian_image} AS gateway
ARG harness_dir
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates openssh-server socat && rm -rf /var/lib/apt/lists/*

## every gateway gets its own host key, not one that is the same in all copies of this image
RUN rm -f /etc/ssh/ssh_host_*

COPY --from=docker_cli /usr/local/bin/docker /usr/local/bin/docker
COPY --chmod=0755 scripts/gateway_init.sh scripts/launch_instance.sh scripts/reap_instances.sh scripts/health_check.sh ${harness_dir}/
COPY --chmod=0644 scripts/common.sh scripts/gateway_common.sh scripts/sshd_config ${harness_dir}/
COPY --chmod=0644 scripts/config_default.gateway ${harness_dir}/config_default
COPY --from=builder --chmod=4755 /build/spawn ${harness_dir}/spawn

## an entrypoint cannot use the variable, so it goes through a link
RUN ln -s "${harness_dir}/gateway_init.sh" /usr/local/bin/userlandhost_gateway && ln -s "${harness_dir}/health_check.sh" /usr/local/bin/userlandhost_health && mkdir -p /etc/userlandhost
HEALTHCHECK --interval=30s --timeout=10s --start-period=60s CMD ["userlandhost_health"]
ENTRYPOINT ["userlandhost_gateway"]


# instance
FROM ${debian_image} AS instance
ARG harness_dir
ENV DEBIAN_FRONTEND=noninteractive PYTHONUNBUFFERED=1
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates procps iproute2 && rm -rf /var/lib/apt/lists/*

## the default user of a session
RUN useradd --create-home --shell /bin/bash user && echo user:user | chpasswd

COPY --chmod=0755 scripts/instance_init.sh ${harness_dir}/
COPY --chmod=0644 scripts/common.sh ${harness_dir}/
COPY --chmod=0644 scripts/config_default.instance ${harness_dir}/config_default
RUN ln -s "${harness_dir}/instance_init.sh" /usr/local/bin/userlandhost_instance && mkdir -p /etc/userlandhost /opt/userlandhost
ENTRYPOINT ["userlandhost_instance"]
