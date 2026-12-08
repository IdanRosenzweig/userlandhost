# userlandhost

**A harness for hosting userland workloads, one isolated, disposable container
per connection.**

`userlandhost` is the hard, reusable part of exposing an interactive userland
workload to many users at once: a user connects (SSH or raw TCP), lands in
**their own fresh, isolated, throwaway box**, does whatever the workload is for,
and the box is destroyed when they disconnect. You bring the system image and a
few lines of config; `userlandhost` provides everything around it.

It is built for workloads that need **real root inside the box** and
**real kernel privileges** (mount, loop devices, raw syscalls) — the case where
sharing one container between users does not work (see
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)). Typical uses include disposable
sandboxes, hands-on lab or training environments, reproducible bug-repro boxes,
and any interactive service where each session must be fully isolated and
self-destructing.

---

## Model

One always-on **gateway** container per workload (the only long-lived service)
and a fresh **instance** container per connection.

```
  user ──ssh / nc──▶  GATEWAY  (sshd or socat; unprivileged)         host docker daemon
                        └─ forced command: userlandhost-spawn  ─▶  docker run … (sibling)
                                                                        │
                                                                        ▼
                                                    INSTANCE  (one per connection)
                                                    • privileged or least-cap
                                                    • --network none, --rm, hard TTL
                                                    • your boot hook starts daemons
                                                    • user shell as `user`
                                                    • its own root-owned secret
                                                    destroyed on disconnect
```

The gateway and the instance are the **same image**, differing only by the
`ULH_ROLE` env var. The gateway is unprivileged and only needs the host docker
socket mounted; users never get a gateway shell (the forced command `exec`s
straight into `docker run`), so the socket is reachable only as "spawn my box".

Why per-connection containers instead of namespaces inside one shared
container? Because the goal is **real root** and the workload typically needs
**real mount/loop privileges**, which a user namespace cannot both confine and
allow. The only real isolation boundary for such a workload is one container
(or VM) per connection. The full reasoning and the security caveats are in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

---

## Requirements

- A Linux host with Docker (the instances are siblings on the host daemon).
  Docker Desktop works for local development.
- The gateway needs the host docker socket mounted (`/var/run/docker.sock`).

---

## Quickstart

```bash
# 1) build the harness base image
./build.sh # -> userlandhost-base:latest

# 2) build and try the bundled example workload
docker build -t userlandhost-template:latest examples/template
docker run -d --name demo_gw \
  -e ULH_ROLE=gateway \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -p 2222:2222 userlandhost-template:latest

ssh -p 2222 user@localhost # password: user
# inside: an unprivileged shell; root owns /root/secret; disconnect destroys it
```

See [`examples/docker-compose.yml`](examples/docker-compose.yml) for the
recommended way to run a workload.

---

## Authoring a workload

Build **FROM `userlandhost-base:latest`** and add up to three things:

1. **Your system** — install your toolchain and programs anywhere.
2. **`/etc/userlandhost/config`** — policy, overriding the baked defaults
   (see [`base/scripts/config.defaults`](base/scripts/config.defaults)
   for every key). Set at least `ULH_NAME` and `ULH_IMAGE` (must equal your
   image tag).
3. **`/opt/userlandhost/boot.sh`** (optional, `0755`) — run as root at instance
   boot to start your daemons/services in the background and return.

Secret: if your workload needs a root-owned per-instance value, bake it to
`ULH_SECRET_PATH` (default `/root/secret`, `0400 root`), e.g. from a compose
build secret. For a unique value per instance, inject `-e ULH_SECRET=…`
(generate it in a wrapper); the instance honors it.

Minimal `Dockerfile`:

```dockerfile
# syntax=docker/dockerfile:1.7
FROM userlandhost-base:latest
COPY system/ /opt/myapp/                         # 1) your system
COPY deploy/config /etc/userlandhost/config      # 2) policy
COPY deploy/boot.sh /opt/userlandhost/boot.sh    # 3) boot hook (optional)
RUN chmod 0755 /opt/userlandhost/boot.sh
# ENTRYPOINT is inherited from the base — do not override it.
```

[`examples/template/`](examples/template/) is a complete, working example — copy it to start.

### Configuration reference (`/etc/userlandhost/config`)

| key | default | meaning |
|-----|---------|---------|
| `ULH_NAME` | `workload` | identity; namespaces the instance label |
| `ULH_IMAGE` | — | image the spawner runs for instances (**= your image tag**) |
| `ULH_FRONTEND` | `ssh` | `ssh` (password `user`, forced command) or `tcp` (raw nc) |
| `ULH_PORT` | `2222` | internal listen port |
| `ULH_PRIVILEGED` | `0` | `1` = full `--privileged` (mount/loop primitives) |
| `ULH_CAPS` | — | comma caps when not privileged (least privilege) |
| `ULH_DEVICES` | — | comma `--device`s when not privileged |
| `ULH_NETWORK` | `none` | instance network |
| `ULH_SETUP_LOOP` | `0` | create `/dev/loopN` nodes (needs privileged) |
| `ULH_MEMORY` / `ULH_CPUS` / `ULH_PIDS` | `512m` / `0.5` / `200` | per-instance caps |
| `ULH_STORAGE_SIZE` | — | writable-layer cap (e.g. `2g`); needs a quota-capable storage driver |
| `ULH_TTL` | `1800` | hard wall-clock seconds per session |
| `ULH_IDLE` | `600` | idle shell `TMOUT` (0 disables) |
| `ULH_MAX_INSTANCES` | `32` | concurrent instances of this workload |
| `ULH_USER` | `user` | unprivileged account the session runs as |
| `ULH_SECRET_PATH` | `/root/secret` | where an injected secret is written |
| `ULH_COMMAND` | — | empty = login shell; else run this as `ULH_USER` |

---

## Repository layout

```
base/              the userlandhost-base image
  Dockerfile
  scripts/         entrypoint, gateway/instance init, spawner (setuid), launcher, default policy
examples/          docker-compose wiring + template/ (a minimal example workload)
docs/              ARCHITECTURE.md — the model and the security caveats
build.sh           build userlandhost-base:latest
```

---

## Security

Instances that need real mount/loop primitives run `--privileged`, so a user
who reaches root **can escape to the host**. This is inherent to hosting a
real-root kernel-primitive workload on a shared kernel. In order of strength:

1. Run the fleet on a **disposable** host (a dedicated throwaway VM).
2. Prefer least privilege: `ULH_PRIVILEGED=0` with explicit `ULH_CAPS` /
   `ULH_DEVICES` when the workload allows it.
3. Run instances under a **microVM** runtime (Kata Containers / Firecracker) —
   the only option that truly contains a host escape. Point the launcher's
   `docker run` at it with `--runtime=…`.

The gateway holds the host docker socket; the hardened forced command is the
only barrier, so keep the gateway unprivileged and the host disposable. The
config and the harness scripts are **author-trusted** and baked read-only;
never make them writable by the unprivileged user.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the full threat model.

---

## Development

```bash
./build.sh # userlandhost-base:latest
docker build -t userlandhost-template:latest examples/template # smoke-test the full chain (gateway -> isolated instance -> shell):
docker run -d --name demo_gw -e ULH_ROLE=gateway \
  -v /var/run/docker.sock:/var/run/docker.sock -p 2222:2222 \
  userlandhost-template:latest
ssh -p 2222 user@localhost # password: user
docker rm -f demo_gw
```

A Linux Docker host is needed to exercise the privileged/loop paths (Docker
Desktop's VM works locally).

Invariants to keep:

- The setuid spawner (`base/scripts/spawn.c`) is security-sensitive — keep it
  minimal and never read untrusted input in it.
- `/etc/userlandhost/config` and the harness scripts are author-trusted and
  baked read-only; never let the unprivileged user influence them.
- Default new knobs to the safe (least-privilege) value, and keep the gateway
  unprivileged — privileges belong to instances only.
- When adding a config key, update the config table above and
  `base/scripts/config.defaults` together.

---

## Publishing

The reusable artifact is the **`userlandhost-base`** image; others consume it
with `FROM <registry>/<you>/userlandhost-base:<tag>`. [`publish.sh`](publish.sh)
builds a multi-arch image (`linux/amd64,linux/arm64`), logs in to the registry,
and pushes.

```bash
# Interactive login (prompts once):
REPO=docker.io/<you>/userlandhost-base ./publish.sh v0.1.0
REPO=ghcr.io/<you>/userlandhost-base   ./publish.sh v0.1.0

# Non-interactive (CI): credentials via env, piped through --password-stdin.
REGISTRY_USER=<you> REGISTRY_PASSWORD=<token> \
  REPO=ghcr.io/<you>/userlandhost-base ./publish.sh v0.1.0
```

The registry host is taken from `REPO`. The script logs in before pushing —
non-interactively when `REGISTRY_USER` + `REGISTRY_PASSWORD` are set, otherwise
with an interactive `docker login` prompt; pass `SKIP_LOGIN=1` if you are already
authenticated. No credential is stored by the script.

The image is tagged `:<VERSION>` (the first argument, or `git describe` if
omitted) and `:latest`. `PLATFORMS` overrides the architectures; `PUSH=0` builds
without pushing (and skips login). Prefer versioned tags over relying on
`:latest`, and on GHCR remember to flip the new package to public in its GitHub
settings if you want it pullable without auth.

---

## License

MIT — see [LICENSE](LICENSE).
