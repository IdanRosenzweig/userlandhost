# syntax=docker/dockerfile:1.7
FROM userlandhost-base:latest

RUN mkdir -p /opt/demo \
    && printf '%s\n' \
        'This is an isolated, disposable container created just for your session.' \
        'Put your workload here. Replace this template with your own program.' \
        > /opt/demo/README

RUN echo 'only root can read this' > /root/secret \
    && chown root:root /root/secret && chmod 0400 /root/secret

COPY deploy/config /etc/userlandhost/config
