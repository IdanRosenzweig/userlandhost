# Template workload

A small but complete workload: a disposable shell. Copy this directory to start your own.

## Files

- [Dockerfile](Dockerfile): the gateway and the instance image. The instance has a note in `/opt/demo`.
- [deploy/config.gateway](deploy/config.gateway): the login, the privileges and the limits
- [deploy/config.instance](deploy/config.instance): the session

## Running it

Run these in the root of the repository:

```bash
scripts/build.sh
examples/build.sh
docker compose -f examples/docker-compose.yml up -d
ssh -p 2222 user@localhost
```

The password is `user`. Look at `/opt/demo/README`, and create a file in your home: it is gone when you connect again.

## Making it yours

1. Give the workload its own `ULH_NAME`, `ULH_INSTANCE_IMAGE` and password.
2. Replace the demo in the instance with your programs.
3. For daemons, write `deploy/boot.sh` and copy it to `/opt/userlandhost/boot.sh`.
4. If your workload needs `sudo` or other setuid programs, set `ULH_NO_NEW_PRIVILEGES=0`.
5. If it has to write elsewhere, add the place to `ULH_TMPFS`.
