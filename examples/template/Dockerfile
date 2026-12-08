# syntax=docker/dockerfile:1.7
# Minimal example workload: a sandboxed, disposable shell. Copy this directory
# and replace the body with your own program.
FROM userlandhost-base:latest

# 1) Your workload. This demo ships only a note.
RUN mkdir -p /opt/demo \
    && printf '%s\n' \
        'This is an isolated, disposable container created just for your session.' \
        'Put your workload here. Replace this template with your own program.' \
        > /opt/demo/README

# A root-only file, to show the privilege boundary.
RUN echo 'only root can read this' > /root/secret \
    && chown root:root /root/secret && chmod 0400 /root/secret

# 2) policy  (no boot hook — nothing to start)
COPY deploy/config /etc/userlandhost/config

# ENTRYPOINT is inherited from userlandhost-base.
