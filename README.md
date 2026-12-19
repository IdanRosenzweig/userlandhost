# userlandhost

**A harness for hosting userland workloads — one isolated, disposable container per connection.**

A user connects (SSH or raw TCP), lands in their own fresh, throwaway box, and the box is destroyed on disconnect.
You bring a system image and a few lines of config; userlandhost provides everything around it.

It targets workloads that need **real root** and **real kernel privileges** inside the box — where sharing one container between users cannot work.
See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the reasoning and the threat model.

## Model

One always-on **gateway** container per workload (the only long-lived service); a fresh **instance** container per connection.

```
  user ──ssh / nc──▶  GATEWAY (sshd or socat; unprivileged)      host docker daemon
                        └─ ForceCommand: userlandhost-spawn ─▶  docker run … (sibling)
                                                                     │
                                                                     ▼
                                                 INSTANCE (one per connection)
                                                 • --network none, --rm, hard TTL
                                                 • runs your boot hook, then a user shell
                                                 • destroyed on disconnect
```

Gateway and instance are **separate images** (built from `userlandhost-gateway-base` and `userlandhost-instance-base`); the instance image carries no front-end, spawner, docker CLI, or host key, and the gateway image carries no workload or secret.
The gateway is unprivileged and only needs the host docker socket; users never get a gateway shell (the forced command `exec`s straight into `docker run`).

## Requirements

- A Linux host with Docker (instances are siblings on the host daemon). Docker Desktop works for local dev.
- The gateway needs `/var/run/docker.sock` mounted.

## Quickstart

```bash
scripts/build.sh                           # base images: userlandhost-{gateway,instance}-base:latest
examples/build.sh                          # template images: userlandhost-template-{gateway,instance}:latest
docker run -d --name demo_gw \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -p 2222:2222 userlandhost-template-gateway:latest
ssh -p 2222 user@localhost                 # password: user
docker rm -f demo_gw
```

See [`examples/docker-compose.yml`](examples/docker-compose.yml) for the recommended way to run a workload (build its images with [`examples/build.sh`](examples/build.sh) first).

## Authoring a workload

A workload is **two images** built from the two bases: an **instance** image (`FROM userlandhost-instance-base:latest`) that holds your system and runs per connection, and a **gateway** image (`FROM userlandhost-gateway-base:latest`) that is the front-end spawning instances.
Each image bakes its own role's `/etc/userlandhost/config`; only the instance holds your system, and only the gateway holds the SSH host key.
One multi-target Dockerfile is the simplest way:

1. **Your system** — install your toolchain and programs into the instance image.
2. **`/etc/userlandhost/config`** — config overriding the baked defaults (table below, or [`config_default.gateway`](base/scripts/config_default.gateway) / [`config_default.instance`](base/scripts/config_default.instance)), split per role: a **gateway** config (front-end + spawn keys: `ULH_PORT`, `ULH_FRONTEND`, `ULH_INSTANCE_IMAGE` = your instance tag, network/resource/concurrency limits, `ULH_SSH_HOST_KEY`) and an **instance** config (session keys: `ULH_USER`, `ULH_TIMEOUT_*`, `ULH_SECRET_PATH`, `ULH_WORKLOAD_BANNER`). Each image bakes only its own.
3. **`/opt/userlandhost/boot.sh`** (optional, `0755`) — run as root at instance boot to start daemons in the background and return.

For a root-owned per-instance secret, bake it into the instance image at `ULH_SECRET_PATH` (default `/root/secret`, `0400 root`), or inject a unique value per instance with `-e ULH_SECRET=…`.

To add a custom login banner, ship a file in the instance image and point `ULH_WORKLOAD_BANNER` at it (see the config table); set `ULH_BANNER=0` to drop the built-in welcome.

To pin a stable gateway SSH host key (so returning users don't hit host-key-changed warnings), bake a private key into the **gateway** image and point `ULH_SSH_HOST_KEY` at it; otherwise the gateway generates ephemeral keys at startup.

```dockerfile
# syntax=docker/dockerfile:1.7

# gateway image: front-end only
FROM userlandhost-gateway-base:latest AS gateway
COPY deploy/config.gateway /etc/userlandhost/config

# instance image: your system runs here
FROM userlandhost-instance-base:latest AS instance
COPY system/ /opt/myapp/                         # your system
COPY deploy/config.instance /etc/userlandhost/config
COPY deploy/boot.sh /opt/userlandhost/boot.sh    # boot hook (optional)
RUN chmod 0755 /opt/userlandhost/boot.sh
# ENTRYPOINTs are inherited from the bases — do not override them.
```

Build both targets (`--target gateway` / `--target instance`), set `ULH_INSTANCE_IMAGE` to the instance tag, and run the **gateway** image with the docker socket mounted.
[`examples/template/`](examples/template/) is a complete, working example — copy it to start.

### Configuration (`/etc/userlandhost/config`)

| key | default | meaning |
|-----|---------|---------|
| `ULH_NAME` | `workload` | identity; namespaces the instance label |
| `ULH_INSTANCE_IMAGE` | — | the **instance** image the spawner runs per connection (**= your instance image tag**) |
| `ULH_FRONTEND` | `ssh` | `ssh` (password login, forced command) or `tcp` (raw nc) |
| `ULH_PORT` | `2222` | internal listen port |
| `ULH_SSH_USER` / `ULH_SSH_PASSWORD` | `user` / `user` | gateway SSH login credentials (ssh only) |
| `ULH_SSH_USER_FILE` / `ULH_SSH_PASSWORD_FILE` | — | path to a file (provided by the workload) whose first line is the user / password, as an alternative to the consts above (ssh only; set at most one of each pair) |
| `ULH_SSH_HOST_KEY` | — | path to a custom gateway SSH host key (ssh only; empty = ephemeral keys per deployment) |
| `ULH_PRIVILEGED` | `0` | `1` = full `--privileged` |
| `ULH_CAPS` | — | comma caps when not privileged |
| `ULH_DEVICES` | — | comma `--device`s when not privileged |
| `ULH_NETWORK` | `none` | instance network |
| `ULH_SETUP_LOOP` | `0` | create `/dev/loopN` nodes (needs privileged) |
| `ULH_MEMORY` / `ULH_CPUS` / `ULH_PIDS` | `512m` / `0.5` / `200` | per-instance caps |
| `ULH_STORAGE_SIZE` | — | writable-layer cap (needs a quota-capable storage driver) |
| `ULH_NOFILE` | — | `--ulimit nofile=` value, e.g. `1048576` or `soft:hard` (empty = engine/daemon default) |
| `ULH_TIMEOUT_TOTAL` | `1800` | hard wall-clock seconds per session |
| `ULH_TIMEOUT_IDLE` | `600` | idle shell `TMOUT` (0 disables) |
| `ULH_MAX_INSTANCES` | `32` | concurrent instances of this workload |
| `ULH_USER` | `user` | unprivileged account the session runs as |
| `ULH_SECRET_PATH` | `/root/secret` | where an injected secret is written |
| `ULH_COMMAND` | — | empty = login shell; else run this as `ULH_USER` |
| `ULH_BANNER` | `1` | show the built-in welcome banner to interactive sessions (`0` disables) |
| `ULH_WORKLOAD_BANNER` | — | path to a workload banner shown after the built-in one (a file is printed, an executable is run) |

When adding a key, update this table and the `base/scripts/config_default.*` files together.

## Repository layout

```
base/              gateway + instance base images: one multi-stage Dockerfile + scripts/ (gateway/instance init, setuid spawner, launcher, default config)
examples/          build.sh + docker-compose wiring + template/ (a minimal example workload)
docs/              ARCHITECTURE.md — the model and threat model
scripts/           build.sh + publish.sh — build / publish the base images
```

## Security

A `--privileged` instance (or one holding `CAP_SYS_ADMIN`) lets a user who reaches root **escape to the host** — inherent to hosting a real-root kernel-primitive workload on a shared kernel.

Gateway and instance are separate images, so a rooted instance never contains the SSH host key, the spawner, or the gateway scripts, and the gateway never contains the workload or its secret.

The gateway holds the host docker socket; the setuid spawner (`base/scripts/spawn.c`) is the only barrier, so keep it minimal, keep the gateway unprivileged, and keep `/etc/userlandhost/config` and the harness scripts baked read-only (never writable by the user).
Full threat model: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Publishing

The reusable artifacts are the **`userlandhost-gateway-base`** and **`userlandhost-instance-base`** images.
[`scripts/publish.sh`](scripts/publish.sh) builds both as multi-arch images (`linux/amd64,linux/arm64`), logs in, and pushes; `REPO` is a prefix.

```bash
REPO=docker.io/<you>/userlandhost scripts/publish.sh v0.1.0          # -> <REPO>-gateway-base + <REPO>-instance-base
REGISTRY_USER=<you> REGISTRY_PASSWORD=<token> \
  REPO=ghcr.io/<you>/userlandhost scripts/publish.sh v0.1.0          # non-interactive (CI)
```

Tags `:<VERSION>` (first arg, or `git describe`) and `:latest`.
`PLATFORMS` overrides architectures; `PUSH=0` builds without pushing; `SKIP_LOGIN=1` if already authenticated.

## License

MIT — see [LICENSE](LICENSE).
