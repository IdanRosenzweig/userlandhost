# Architecture & threat model

## The problem

Hosting an interactive userland for many users at once is hard when the box needs **real root** and the work drives a kernel primitive that needs **real `CAP_SYS_ADMIN`**.
These collide with "many users, isolated from each other":

- On a shared kernel, the only thing that confines a process which reaches uid 0 to one tenant is a **user namespace**.
- But the primitives these workloads need are **not permitted inside a user namespace**.

So you cannot both let the privileged primitive succeed and confine each rooted user inside *one shared* container.
The isolation boundary must be **one container (or VM) per connection** — which is what userlandhost provides.

## Design

Two images, one per role, built as separate targets of one Dockerfile.

### Gateway

The only long-lived container.
Runs **only** a front-end (`sshd` or `socat`), never workload code, and funnels every connection through `userlandhost-spawn`:

- **SSH:** `sshd` with `ForceCommand /usr/local/bin/userlandhost-spawn`, password login as `ULH_SSH_USER`/`ULH_SSH_PASSWORD` or, as an alternative, `ULH_SSH_USER_FILE`/`ULH_SSH_PASSWORD_FILE` (default `user`/`user`), forwarding/agent/tty-escape hardening. The user never reaches a gateway shell.
- **TCP:** `socat TCP-LISTEN:…,fork EXEC:userlandhost-spawn,pty` — one forked spawner per connection.

`userlandhost-spawn` is a tiny **setuid-root** C program: it scrubs the environment, keeps a sane `PATH`/`TERM`, becomes full root, and `exec`s the launcher.
Setuid because under SSH the forced command runs as the unprivileged user yet must reach the host docker socket; it takes no arguments and reads nothing the user controls.

The launcher (`userlandhost-launch-new-instance`) reads the baked config and `exec`s one `docker run` for a fresh instance, wiring the user's TTY in.
`--rm` + the hard TTL destroy it.

### Instance

A throwaway container owned by one connection.
As root it creates loop nodes (if requested), injects a per-instance secret (if passed), runs the author's `/opt/userlandhost/boot.sh`, strips its own harness scripts, then drops the user to an unprivileged shell (or a fixed command) under a hard `timeout` and idle `TMOUT`.
`--network none`, resource caps, and a per-workload concurrency cap bound it.

The gateway and instance are separate images: the instance holds the workload and the launcher references it via `ULH_INSTANCE_IMAGE`, while the gateway holds the front-end, spawner, and host key.
Neither image contains the other's material.
The gateway stays unprivileged; privileges are granted per `docker run` for instances.

## Isolation properties

- **Users are isolated from each other** — separate namespaces, filesystems, daemons, secret.
- **Bounded** — per-instance memory/cpu/pid caps, hard TTL, idle timeout, concurrency cap; `--rm` cleans up on disconnect.

## Trust boundaries

- **User-controlled, untrusted:** everything inside a live instance. Treat a rooted instance as fully compromised.
- **Kept out of the instance image:** the SSH host key, the spawner, the docker CLI, and the gateway scripts live only in the gateway image; the instance also strips its own harness scripts before the user's shell starts.
