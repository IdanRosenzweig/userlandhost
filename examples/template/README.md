# Example workload

A complete, minimal `userlandhost` workload: a sandboxed, disposable
interactive shell. Each connection gets its own isolated container, is dropped
into a plain shell as an unprivileged user, and everything is torn down on
disconnect. Copy this directory to start a new workload.

## Files

- `Dockerfile` — `FROM userlandhost-base:latest`; adds a demo note under
  `/opt/demo`, bakes a root-only `/root/secret` to show the privilege boundary,
  and installs the policy.
- `deploy/config` — per-workload policy (least privilege here: no
  `--privileged`).
- *(no `boot.sh` — this example has no daemons to start.)*

## Build & run

```bash
../../build.sh                                        # userlandhost-base:latest
docker build -t userlandhost-template:latest .
docker run -d --name demo_gw -e ULH_ROLE=gateway \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -p 2222:2222 userlandhost-template:latest
ssh -p 2222 user@localhost                         # password: user
```

Each SSH login lands in a fresh throwaway container. As the unprivileged user
you can read `/opt/demo/README` but not `/root/secret`; disconnecting destroys
the instance.

## Adapting it

1. Replace the `RUN` block with your own program(s) and toolchain; set file
   ownership/permissions as needed in the `Dockerfile`.
2. If your workload has daemons/services, add `deploy/boot.sh` (and
   `COPY deploy/boot.sh /opt/userlandhost/boot.sh` in the Dockerfile).
3. Set privileges/limits in `deploy/config` (e.g. `ULH_PRIVILEGED=1` and
   `ULH_SETUP_LOOP=1` when your program needs to mount filesystems).
4. To inject a per-instance secret instead of baking one, pass `ULH_SECRET`
   (for example from a compose build secret) — see the repository README.
