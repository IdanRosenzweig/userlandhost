# Architecture & threat model

## The problem

Hosting an interactive userland for many users at once is hard when the box needs **real root** and the work drives a kernel primitive — an arbitrary mount, a loop device, a raw syscall — that needs **real `CAP_SYS_ADMIN`**.
These collide with "many users, isolated from each other":

- On a shared kernel, the only thing that confines a process which reaches uid 0 to one tenant is a **user namespace**.
- But the primitives these workloads need (mounting a loop/block filesystem, etc.) are **not permitted inside a user namespace**.

So you cannot both let the privileged primitive succeed and confine each rooted user inside *one shared* container.
The isolation boundary must be **one container (or VM) per connection** — which is what userlandhost provides.

## Design

One image, two roles, selected by `ULH_ROLE`.

### Gateway (`ULH_ROLE=gateway`)

The only long-lived container.
Runs **only** a front-end (`sshd` or `socat`), never workload code, and funnels every connection through `userlandhost-spawn`:

- **SSH:** `sshd` with `ForceCommand /usr/local/bin/userlandhost-spawn`, password login as `user`, forwarding/agent/tty-escape hardening. The user never reaches a gateway shell.
- **TCP:** `socat TCP-LISTEN:…,fork EXEC:userlandhost-spawn,pty` — one forked spawner per connection.

`userlandhost-spawn` is a tiny **setuid-root** C program: it scrubs the environment, keeps a sane `PATH`/`TERM`, becomes full root, and `exec`s the launcher.
Setuid because under SSH the forced command runs as the unprivileged user yet must reach the host docker socket; it takes no arguments and reads nothing the user controls.

The launcher (`userlandhost-run-instance`) reads the baked policy and `exec`s one `docker run` for a fresh instance, wiring the user's TTY in.
`--rm` + the hard TTL destroy it.

### Instance (`ULH_ROLE=instance`)

A throwaway container owned by one connection.
As root it creates loop nodes (if requested), injects a per-instance secret (if passed), runs the author's `/opt/userlandhost/boot.sh`, then drops the user to an unprivileged shell (or a fixed command) under a hard `timeout` and idle `TMOUT`.
`--network none`, resource caps, and a per-workload concurrency cap bound it.

One image for both roles means there is exactly one image to build and publish, and the instance tag the launcher references is the workload's own image.
The gateway stays unprivileged; privileges are granted per `docker run` for instances.

## Isolation properties

- **Users are isolated from each other** — separate namespaces, filesystems, daemons, secret.
- **No pre-escalation secret leak** — an injected secret is `0400 root`; the user starts unprivileged.
- **The privileged primitive works** — instances get real `CAP_SYS_ADMIN` / loop devices.
- **Bounded** — per-instance memory/cpu/pid caps, hard TTL, idle timeout, concurrency cap; `--rm` cleans up on disconnect.

## The caveat: privileged instances can escape to the host

A `--privileged` instance (or one holding `CAP_SYS_ADMIN`) can be escaped to the host by a user who reaches root — inherent to hosting a real-root kernel-primitive workload on a shared kernel.
Mitigations, strongest last:

1. **Disposable host** — run the fleet on a dedicated throwaway VM.
2. **Least privilege** — prefer `ULH_PRIVILEGED=0` with explicit `ULH_CAPS` / `ULH_DEVICES`.
3. **MicroVM runtime** — run instances under Kata or Firecracker (`docker run --runtime=…`); a separate kernel per instance is the only true containment.

Secondary surface: the gateway mounts the host docker socket, so bypassing the forced command equals host root.
The setuid spawner plus the locked-down sshd keep it to one fixed action — keep the gateway unprivileged and the host disposable.

## Trust boundaries

- **Author-trusted, baked read-only:** `/etc/userlandhost/config`, the harness scripts, the spawner. Never writable by the user; keep author-only material out of the image.
- **User-controlled, untrusted:** everything inside a live instance. Treat a rooted instance as fully compromised — fine, because it is disposable and isolated.
