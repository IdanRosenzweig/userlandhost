# syntax=docker/dockerfile:1.7
# the two images of the template workload


# gateway
FROM userlandhost-gateway-base:latest AS gateway
COPY deploy/config.gateway /etc/userlandhost/config


# instance
FROM userlandhost-instance-base:latest AS instance

## the workload. put your own programs here instead.
RUN mkdir -p /opt/demo && echo "this environment is yours alone until you disconnect. put your workload here." > /opt/demo/README

COPY deploy/config.instance /etc/userlandhost/config
