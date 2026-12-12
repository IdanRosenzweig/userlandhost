# syntax=docker/dockerfile:1.7

# userlandhost gateway
FROM userlandhost-gateway-base:latest AS gateway

## our config
COPY deploy/config.gateway /etc/userlandhost/config

# userlandhost instance
FROM userlandhost-instance-base:latest AS instance

RUN mkdir -p /opt/demo \
    && printf '%s\n' \
        'This is an isolated, disposable container created just for your session.' \
        'Put your workload here. Replace this template with your own program.' \
        > /opt/demo/README

RUN echo 'only root can read this' > /root/secret \
    && chown root:root /root/secret && chmod 0400 /root/secret

## our config
COPY deploy/config.instance /etc/userlandhost/config
