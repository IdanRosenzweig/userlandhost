# the images of the end-to-end tests. test/run_e2e.sh builds and runs them.
ARG base_tag=e2e


# runs the tests. the gateway image has everything that takes: ssh, bash and the Docker client.
FROM userlandhost-gateway-base:${base_tag} AS driver
WORKDIR /e2e
COPY . ./
ENTRYPOINT ["./e2e.sh"]


FROM userlandhost-gateway-base:${base_tag} AS gateway

## prints a different secret for each instance
RUN printf '#!/bin/sh\nhead -c 8 /dev/urandom | od -An -tx1 | tr -d " \\n"\n' > /usr/local/bin/new_secret && chmod 0755 /usr/local/bin/new_secret


# a workload the way existing ones are built: a config with every key, a boot hook, a banner, a secret and a setuid program
FROM userlandhost-instance-base:${base_tag} AS instance
COPY configs/instance /etc/userlandhost/config
COPY --chmod=0755 workload/boot.sh workload/banner.sh /opt/userlandhost/
RUN echo baked_secret > /root/secret && chmod 0400 /root/secret

## gives the tests root in an instance
RUN cp /bin/bash /usr/local/bin/root_shell && chmod 4755 /usr/local/bin/root_shell


# a workload that runs a fixed command instead of a shell
FROM instance AS instance_command
RUN printf 'ULH_COMMAND="id -un; env; echo end_of_env"\nULH_BANNER=0\nULH_WORKLOAD_BANNER=\n' >> /etc/userlandhost/config
