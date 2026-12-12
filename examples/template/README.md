# Example workload

A complete, minimal userlandhost workload: a disposable interactive shell.
Each connection gets its own isolated container as an unprivileged user, torn down on disconnect.
Copy this directory to start.

## Files

- `Dockerfile` — `FROM userlandhost-base:latest`; adds a demo note under `/opt/demo`, bakes a root-only `/root/secret` (shows the privilege boundary), installs the policy.
- `deploy/config` — per-workload policy (least privilege: no `--privileged`).
- *(no `boot.sh` — this example starts no daemons.)*

## Build & run

```bash
../../build.sh
docker build -t userlandhost-template:latest .
docker run -d --name demo_gw -e ULH_ROLE=gateway \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -p 2222:2222 userlandhost-template:latest
ssh -p 2222 user@localhost                         # password: user
```

As the unprivileged user you can read `/opt/demo/README` but not `/root/secret`; disconnecting destroys the instance.

## Adapting it

1. Replace the `RUN` block with your own programs and toolchain.
2. For daemons, add `deploy/boot.sh` and `COPY` it to `/opt/userlandhost/boot.sh`.
3. Set privileges/limits in `deploy/config` (e.g. `ULH_PRIVILEGED=1` + `ULH_SETUP_LOOP=1` to mount filesystems).
4. For a per-instance secret, pass `ULH_SECRET` — see the repository README.
