# userlandhost

**A harness for hosting userland workloads**

A user connects to a frontend (SSH, raw TCP, etc) and lands in a fresh userland environment of their own, which is destroyed when they disconnect.
All you need to do is define your system image and config.

Use it for whatever many people should be able to use without sharing it: sandboxes, demos, training environments, command-line tools, text-based services.
Instances are treated as untrusted, so users can run any program in them, and a workload can even give them root.
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains the design and the threat model.

## Model

Each workload has one **gateway** container that is always on, and one **instance** container per connection.

```
user -- ssh or nc --> gateway (sshd or socat)              docker daemon of the host
                        |- spawn, launch_instance.sh ----> creates an instance next to the gateway
                        '- reap_instances.sh ------------> removes what outlived its time or its gateway

                      instance (one per connection)
                        1. runs your boot hook as root
                        2. runs a shell or a fixed command as an unprivileged user
                        3. is destroyed on disconnect or at the time limit
```

They are separate images. The instance has no front end, Docker client or host key. The gateway has nothing of the workload.
Users never get a shell in the gateway.

## Requirements

- A Linux host with Docker. Docker Desktop on macOS or Windows works for development.
- The gateway needs the Docker socket of the host. **That amounts to root on the host**, so run nothing else in the gateway.

## Quickstart

```bash
scripts/build.sh
examples/build.sh
docker compose -f examples/docker-compose.yml up -d
ssh -p 2222 user@localhost
```

The password is `user`. The example only listens on this machine. Change the password in [config.gateway](examples/template/deploy/config.gateway) before you open the port to others.

## Creating a workload

Copy [examples/template](examples/template) and change it. A workload is one Dockerfile with two targets:

```dockerfile
# syntax=docker/dockerfile:1.7

# gateway
FROM userlandhost-gateway-base:latest AS gateway
COPY deploy/config.gateway /etc/userlandhost/config

# instance
FROM userlandhost-instance-base:latest AS instance
COPY system/ /opt/myapp/
COPY deploy/config.instance /etc/userlandhost/config
COPY --chmod=0755 deploy/boot.sh /opt/userlandhost/boot.sh
```

These paths are where the harness looks:

- `/etc/userlandhost/config`: the settings of the image it is in. Whatever you leave out has the default from the tables below. It is a shell script that runs as root, so it must belong to root.
- `/opt/userlandhost/boot.sh`: optional. Runs as root when an instance starts. Start daemons in the background and return.

Do not override the entrypoints of the base images.

### Secrets

A workload can have a secret, for example a password or a token for one of its services. It is a file at `ULH_SECRET_PATH` that only root in the instance can read.
It is there before the boot hook runs, so the hook can use it or pass it on. There are three ways to fill it:

- **The same for everybody, baked in**: create the file in the instance image.
- **The same for everybody, from outside**: start the gateway with the environment variable `ULH_SECRET`.
- **A different one for each instance**: put a program into the gateway image that prints a new secret, and set `ULH_SECRET_COMMAND` to its path. It runs as root in the gateway and gets nothing from the user.

With `ULH_READ_ONLY=1`, the last two need a `ULH_SECRET_PATH` in one of the `ULH_TMPFS`, such as `/run/secret`.

### Host key

Without `ULH_SSH_HOST_KEY`, a gateway generates a key when its container is created, and returning users get a warning after you recreate it. To avoid that, copy a private key into the gateway image and set `ULH_SSH_HOST_KEY` to its path.

## Settings of the gateway

| Key | Default | Meaning |
|---|---|---|
| `ULH_NAME` | `workload` | Identity of the workload. Instances are counted and cleaned up per name, so it must be unique on the host. |
| `ULH_INSTANCE_IMAGE` | `userlandhost-instance-base:latest` | Your instance image |
| `ULH_FRONTEND` | `ssh` | `ssh` with a password, or `tcp` for `nc`. TCP has no login and no encryption. |
| `ULH_PORT` | `2222` | Port inside the container |
| `ULH_SSH_USER` | empty | Login name. Required for SSH, here or as a file. |
| `ULH_SSH_USER_FILE` | empty | A file whose first line is the login name |
| `ULH_SSH_PASSWORD` | empty | Password. Required for SSH, here or as a file. |
| `ULH_SSH_PASSWORD_FILE` | empty | A file whose first line is the password |
| `ULH_SSH_HOST_KEY` | empty | Path of a private host key |
| `ULH_PRIVILEGED` | `0` | `1` runs instances with `--privileged`. See [security](#security). |
| `ULH_CAPS` | empty | Capabilities to add, separated by commas. See [security](#security). |
| `ULH_DROP_CAPS` | `AUDIT_WRITE,MKNOD,NET_RAW,SETFCAP` | Capabilities to drop. Those in `ULH_CAPS` stay. |
| `ULH_DEVICES` | empty | Devices to pass through, separated by commas |
| `ULH_NO_NEW_PRIVILEGES` | `0` | `1` keeps programs from gaining privileges, so `sudo` and other setuid programs have no effect. Use it unless your workload needs them. |
| `ULH_NETWORK` | `none` | Docker network of the instances |
| `ULH_MEMORY` | `256m` | Memory of an instance, without swap |
| `ULH_CPUS` | `0.1` | CPUs of an instance |
| `ULH_PIDS` | `150` | Processes of an instance |
| `ULH_NOFILE` | empty | Open files, as `number` or `soft:hard`. Empty means Docker's default. |
| `ULH_CORE_LIMIT` | `1` | Size of core dumps in bytes. `1` also keeps a crash from starting the core dump handler of the host. |
| `ULH_STORAGE_SIZE` | empty | Disk space of an instance, like `2g`. Not every storage driver of Docker can do that. It also limits each single file, in memory too. |
| `ULH_READ_ONLY` | `0` | `1` makes the file system read-only, except for `ULH_TMPFS` |
| `ULH_TMPFS` | empty | File systems in memory, as `path:size[:mode]`, separated by commas. For example `/tmp:32m,/run:8m:0755,/home/user:32m`. |
| `ULH_MAX_INSTANCES` | `32` | Instances at the same time |
| `ULH_MAX_PER_CLIENT` | `0` | Instances at the same time per client address. An IPv6 /64 counts as one address. `0` means no limit. |
| `ULH_TIMEOUT_TOTAL` | `1800` | Seconds until the gateway removes an instance, whatever happens in it. `0` means never. |
| `ULH_TIMEOUT_GRACE` | `30` | Extra seconds, so that the instance can end the session by itself first |
| `ULH_REAP_INTERVAL` | `10` | Seconds between two looks for instances to remove |
| `ULH_LAUNCH_WAIT` | `30` | Seconds a connection waits while others are being set up |
| `ULH_SECRET` | empty | Secret of all instances. Usually it comes from the environment instead. |
| `ULH_SECRET_COMMAND` | empty | Program that prints a secret for each instance |

`ULH_MAX_PER_CLIENT` needs the real address of the client. Docker Desktop, and some setups with a proxy, show the same address for everybody.
Besides, at most 15 clients per address, and about 30 in total, can be logging in at the same moment. More are turned away and have to try again.

## Settings of the instance

| Key | Default | Meaning |
|---|---|---|
| `ULH_USER` | `user` | Unprivileged account of the session |
| `ULH_COMMAND` | empty | What the session runs. Empty means a login shell. |
| `ULH_TIMEOUT_TOTAL` | `1800` | Seconds until the session ends. **Set the same value in both configs**: the shorter one wins. |
| `ULH_TIMEOUT_IDLE` | `600` | Seconds without input until the shell exits. The user can turn it off. `0` disables it. |
| `ULH_SECRET_PATH` | `/root/secret` | Where the secret goes |
| `ULH_SETUP_LOOP` | `0` | `1` creates loop devices, for mounting disk images. Needs `ULH_PRIVILEGED=1`. |
| `ULH_BANNER` | `1` | `0` hides the built-in banner |
| `ULH_WORKLOAD_BANNER` | empty | A file to print, or a program to run, after the built-in banner |

## Security

- **A user who becomes root in an instance with `ULH_PRIVILEGED=1` or `ULH_CAPS=SYS_ADMIN` controls the whole host.** Give such a workload a virtual machine of its own. If you only need the privilege to mount a tmpfs, use `ULH_TMPFS`, which needs none.
- Instances share the kernel of the host, so keep it patched.
- By default nothing bounds what an instance writes to disk. Use `ULH_READ_ONLY=1` with `ULH_TMPFS`, or `ULH_STORAGE_SIZE`.
- With another network than `none`, instances can reach each other, the host and whatever the host can reach, unless you prevent that with a firewall.
- Limit the gateway container itself, but leave it about 15 processes and 12 MB of memory per instance, and limit its log. [docker-compose.yml](examples/docker-compose.yml) shows how. Give it a restart policy: it stops when it can no longer enforce the time limit.
- Instances share some limits of the kernel. One user can take all pseudo terminals, and then nobody else can log in with one. Set `sysctl kernel.pty.max=1048576` on the host.
- The gateway warns about dangerous settings when it starts. Look at `docker logs`.

## Operation

- **Health**: the gateway image has a health check. It fails if nothing listens, or if the reaper does not get its work done, for example because Docker does not answer. `docker ps` shows the result. Docker does not restart an unhealthy container by itself, so let your monitoring watch it.
- **Start**: the gateway tries out its config with an instance that does nothing. It stops if a setting is wrong, and logs a warning if Docker cannot start the instance.
- **Logs**: `docker logs --timestamps` of the gateway shows the logins, and which instance was created for which address and when it ended. What users do in an instance is not recorded.
- **Stopping**: `docker stop` ends all sessions and removes their instances. Give it 40 seconds. After a crash, the next start cleans up.
- **Updating**: rebuild the images with `--pull --no-cache` to get the current packages, and recreate the gateway. This ends all sessions. A new instance image is used from the next connection on.
- **Availability**: a gateway and its instances live on one host. If that fails, all sessions are lost, and nothing takes over by itself.

## Tests

```bash
test/run_e2e.sh
```

It builds everything under the tag `e2e`, starts real gateways on a network of its own, and checks them from the outside and from inside their instances. It publishes no ports and does not touch other containers. Set `DOCKER_SOCKET` if your Docker socket is not at `/var/run/docker.sock`.

## Publishing

[scripts/publish.sh](scripts/publish.sh) builds the base images for `linux/amd64` and `linux/arm64` and pushes them. Its first lines explain the options.

```bash
REPO=docker.io/<you>/userlandhost scripts/publish.sh v0.1.0
```

## Layout

- `base/`: the Dockerfile and the scripts of the base images
- `examples/`: a template workload with a compose file
- `scripts/`: building and publishing
- `test/`: the tests
- `docs/`: the architecture and the threat model

When you add a setting, add it to `base/scripts/config_default.*` and to the tables above. The tests compare them.

## License

MIT, see [LICENSE](LICENSE).
