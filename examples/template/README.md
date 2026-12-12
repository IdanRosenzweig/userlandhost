# Example workload

A complete, minimal userlandhost workload: a disposable interactive shell.
Each connection gets its own isolated container as an unprivileged user, torn down on disconnect.
Copy this directory to start.

## Files

- `Dockerfile` — two targets: a **gateway** (`FROM userlandhost-gateway-base`) and an **instance** (`FROM userlandhost-instance-base`) that adds a demo note under `/opt/demo` and a root-only `/root/secret` (shows the privilege boundary).
- `deploy/config.gateway` — front-end + spawn config (ports, instance image, limits; least privilege: no `--privileged`).
- `deploy/config.instance` — session config (login user, timeouts, secret path).
- *(no `boot.sh` — this example starts no daemons.)*

## Build & run

```bash
../../scripts/build.sh          # base images (once)
../build.sh                     # this workload's gateway + instance images
docker compose -f ../docker-compose.yml up -d
ssh -p 2222 user@localhost      # password: user
```

As the unprivileged user you can read `/opt/demo/README` but not `/root/secret`; disconnecting destroys the instance.

## Adapting it

1. Replace the instance `RUN` block with your own programs and toolchain.
2. For daemons, add `deploy/boot.sh` and `COPY` it to `/opt/userlandhost/boot.sh` in the instance target.
3. Set privileges/limits in `deploy/config.gateway` (e.g. `ULH_PRIVILEGED=1` for full kernel privileges).
4. For a per-instance secret, pass `ULH_SECRET` — see the repository README.
