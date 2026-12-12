# userlandhost

**A harness for hosting userland workloads — one isolated, disposable container per connection.**

A user connects (SSH or raw TCP), lands in their own fresh, throwaway box, and the box is destroyed on disconnect.
You bring a system image and a few lines of config; userlandhost provides everything around it.

It targets workloads that need **real root** and **real kernel privileges** (mount, loop devices, raw syscalls) inside the box — where sharing one container between users cannot work.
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

Gateway and instance are the **same image**, differing only by `ULH_ROLE`.
The gateway is unprivileged and only needs the host docker socket; users never get a gateway shell (the forced command `exec`s straight into `docker run`).

## Requirements

- A Linux host with Docker (instances are siblings on the host daemon). Docker Desktop works for local dev.
- The gateway needs `/var/run/docker.sock` mounted.

## Quickstart

```bash
./build.sh                                              # -> userlandhost-base:latest
docker build -t userlandhost-template:latest examples/template
docker run -d --name demo_gw -e ULH_ROLE=gateway \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -p 2222:2222 userlandhost-template:latest
ssh -p 2222 user@localhost                              # password: user
docker rm -f demo_gw
```

See [`examples/docker-compose.yml`](examples/docker-compose.yml) for the recommended way to run a workload.

## Authoring a workload

Build **FROM `userlandhost-base:latest`** and add up to three things:

1. **Your system** — install your toolchain and programs anywhere.
2. **`/etc/userlandhost/config`** — policy overriding the baked defaults (table below, or [`base/scripts/config.defaults`](base/scripts/config.defaults)). Set at least `ULH_NAME` and `ULH_IMAGE` (= your image tag).
3. **`/opt/userlandhost/boot.sh`** (optional, `0755`) — run as root at instance boot to start daemons in the background and return.

For a root-owned per-instance secret, bake it to `ULH_SECRET_PATH` (default `/root/secret`, `0400 root`), or inject a unique value per instance with `-e ULH_SECRET=…`.

To add a custom login banner, ship a file and point `ULH_WORKLOAD_BANNER` at it (see the config table); set `ULH_BANNER=0` to drop the built-in welcome.

```dockerfile
# syntax=docker/dockerfile:1.7
FROM userlandhost-base:latest
COPY system/ /opt/myapp/                         # your system
COPY deploy/config /etc/userlandhost/config      # policy
COPY deploy/boot.sh /opt/userlandhost/boot.sh    # boot hook (optional)
RUN chmod 0755 /opt/userlandhost/boot.sh
# ENTRYPOINT is inherited from the base — do not override it.
```

[`examples/template/`](examples/template/) is a complete, working example — copy it to start.

### Configuration (`/etc/userlandhost/config`)

| key | default | meaning |
|-----|---------|---------|
| `ULH_NAME` | `workload` | identity; namespaces the instance label |
| `ULH_IMAGE` | — | image the spawner runs for instances (**= your image tag**) |
| `ULH_FRONTEND` | `ssh` | `ssh` (password `user`, forced command) or `tcp` (raw nc) |
| `ULH_PORT` | `2222` | internal listen port |
| `ULH_PRIVILEGED` | `0` | `1` = full `--privileged` (mount/loop primitives) |
| `ULH_CAPS` | — | comma caps when not privileged |
| `ULH_DEVICES` | — | comma `--device`s when not privileged |
| `ULH_NETWORK` | `none` | instance network |
| `ULH_SETUP_LOOP` | `0` | create `/dev/loopN` nodes (needs privileged) |
| `ULH_MEMORY` / `ULH_CPUS` / `ULH_PIDS` | `512m` / `0.5` / `200` | per-instance caps |
| `ULH_STORAGE_SIZE` | — | writable-layer cap (needs a quota-capable storage driver) |
| `ULH_TIMEOUT_TOTAL` | `1800` | hard wall-clock seconds per session |
| `ULH_TIMEOUT_IDLE` | `600` | idle shell `TMOUT` (0 disables) |
| `ULH_MAX_INSTANCES` | `32` | concurrent instances of this workload |
| `ULH_USER` | `user` | unprivileged account the session runs as |
| `ULH_SECRET_PATH` | `/root/secret` | where an injected secret is written |
| `ULH_COMMAND` | — | empty = login shell; else run this as `ULH_USER` |
| `ULH_BANNER` | `1` | show the built-in welcome banner to interactive sessions (`0` disables) |
| `ULH_WORKLOAD_BANNER` | — | path to a workload banner shown after the built-in one (a file is printed, an executable is run) |

When adding a key, update this table and `base/scripts/config.defaults` together.

## Repository layout

```
base/              userlandhost-base image: Dockerfile + scripts/ (entrypoint,
                   gateway/instance init, setuid spawner, launcher, default policy)
examples/          docker-compose wiring + template/ (a minimal example workload)
docs/              ARCHITECTURE.md — the model and threat model
build.sh           build userlandhost-base:latest
publish.sh         build + push a multi-arch userlandhost-base
```

## Security

Instances that need real mount/loop primitives run `--privileged`, so a user who reaches root **can escape to the host** — inherent to hosting a real-root kernel-primitive workload on a shared kernel.
Mitigations, strongest last:

1. Run the fleet on a **disposable** host (a throwaway VM).
2. Prefer least privilege: `ULH_PRIVILEGED=0` with explicit `ULH_CAPS` / `ULH_DEVICES` when possible.
3. Run instances under a **microVM** runtime (Kata / Firecracker, via `docker run --runtime=…`) — the only option that truly contains an escape.

The gateway holds the host docker socket; the setuid spawner (`base/scripts/spawn.c`) is the only barrier, so keep it minimal, keep the gateway unprivileged, and keep `/etc/userlandhost/config` and the harness scripts baked read-only (never writable by the user).
Full threat model: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Publishing

The reusable artifact is the **`userlandhost-base`** image.
[`publish.sh`](publish.sh) builds a multi-arch image (`linux/amd64,linux/arm64`), logs in, and pushes.

```bash
REPO=docker.io/<you>/userlandhost-base ./publish.sh v0.1.0     # interactive login
REGISTRY_USER=<you> REGISTRY_PASSWORD=<token> \
  REPO=ghcr.io/<you>/userlandhost-base ./publish.sh v0.1.0     # non-interactive (CI)
```

Tags `:<VERSION>` (first arg, or `git describe`) and `:latest`.
`PLATFORMS` overrides architectures; `PUSH=0` builds without pushing; `SKIP_LOGIN=1` if already authenticated.

## License

MIT — see [LICENSE](LICENSE).
