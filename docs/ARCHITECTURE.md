# Architecture & threat model

## The problem it solves

Hosting an interactive **userland environment** for many users at once is not
trivial when the environment needs **real root inside the box** and the work
done there drives a kernel primitive — an arbitrary mount, a loop device, a raw
syscall — that needs **real `CAP_SYS_ADMIN`**.

Those two facts collide with "many users, isolated from each other":

- On a shared kernel, the only mechanism that confines a process which reaches
  uid 0 to one tenant is a **user namespace** (its root maps to an unprivileged
  host uid).
- But the kernel primitives these workloads rely on — mounting a block/loop
  filesystem, for instance — are **not permitted inside a user namespace**.

So you cannot both (a) let the privileged primitive succeed and (b) confine
each rooted user inside *one shared* container. The isolation boundary has to be
**one container (or VM) per connection**.

`userlandhost` implements exactly that boundary, and makes it a few lines of
config to adopt.

## Design

One Docker **image**, two **roles**, selected by `ULH_ROLE`.

### Gateway (`ULH_ROLE=gateway`)

The always-on front-end — the only long-lived container. It runs **only** a
front-end (`sshd` or `socat`) and never executes workload code. Every
connection is funneled through `userlandhost-spawn`:

- **SSH** front-end: `sshd` with `ForceCommand /usr/local/bin/userlandhost-spawn`,
  password login as `user`, and forwarding/agent/tty-escape hardening. The
  forced command means the user's requested command is ignored and they never
  reach a gateway shell.
- **TCP** front-end: `socat TCP-LISTEN:…,fork EXEC:userlandhost-spawn,pty` — one
  forked spawner per connection, raw `nc`-style.

`userlandhost-spawn` is a tiny **setuid-root** C program. It scrubs the
environment, keeps only a sane `PATH`/`TERM`, becomes full root, and `exec`s the
root-owned launcher. It is setuid because under SSH the forced command runs as
the unprivileged login user, yet needs to reach the host docker socket. It
takes no arguments and reads nothing the connecting user controls.

The launcher (`userlandhost-run-instance`) reads the author-baked policy
(`/etc/userlandhost/config`) and `exec`s a single `docker run` for a fresh
instance, wiring the user's stdio (TTY) in. `--rm` plus the instance's hard
TTL destroy it.

### Instance (`ULH_ROLE=instance`)

A fresh, throwaway, per-connection container owned by exactly one connection. As
root it: creates loop device nodes (if requested), injects a secret (if a
per-instance one was passed), runs the author's `/opt/userlandhost/boot.sh` to
start daemons, then drops the connecting user to an unprivileged login shell (or
a fixed command) under a hard `timeout` and an idle `TMOUT`. `--network none`,
resource caps, and a per-workload concurrency cap bound it.

### Why one image for both roles

The gateway must `docker run` the *instance* image; making them the same image
(differing only by `ULH_ROLE`) means there is exactly one image to build and
publish, and the instance tag the launcher references is simply the workload's
own image. The gateway stays unprivileged; privileges are granted per
`docker run` for instances only.

## Isolation properties

- ✅ **Users are isolated from each other.** Separate namespaces, separate
  filesystems, separate daemons, separate secret. One user's actions — root
  included — cannot touch another user's instance.
- ✅ **No pre-escalation secret leak.** An injected secret is `0400 root`; the
  user starts unprivileged.
- ✅ **The privileged primitive works.** Instances get real `CAP_SYS_ADMIN` /
  loop devices, so mount-based operations function.
- ✅ **Bounded.** Per-instance memory/cpu/pid caps, hard TTL, idle timeout, and
  a per-workload concurrent-instance cap; `--rm` cleans up on disconnect.

## The caveat: privileged instances can escape to the host

An instance that is `--privileged` (or holds `CAP_SYS_ADMIN`) can be escaped to
the host by a user who reaches root. That is inherent to hosting a real-root
kernel-primitive workload on a shared kernel — not specific to this harness.
Mitigations, strongest last:

1. **Disposable host.** Run the fleet on a dedicated throwaway VM, rebuilt
   regularly. A host escape then costs nothing.
2. **Least privilege.** Prefer `ULH_PRIVILEGED=0` with explicit `ULH_CAPS` /
   `ULH_DEVICES` when the workload does not truly need everything. Smaller
   surface, though `CAP_SYS_ADMIN` alone is already powerful.
3. **MicroVM runtime.** Run instances under Kata Containers or Firecracker
   (`docker run --runtime=kata …` in the launcher). A separate kernel per
   instance is the only option that truly contains a host escape while still
   allowing the privileged primitive.

Secondary surface: the gateway mounts the host docker socket, so a bypass of
the forced command would equal host root. The setuid spawner plus the
locked-down sshd keep it to a single fixed action; keep the gateway
unprivileged and, again, the host disposable. For extra depth, front the socket
with a rootless proxy that only permits `run` of the workload image.

## Trust boundaries

- **Author-trusted, baked read-only:** `/etc/userlandhost/config`, the harness
  scripts, the spawner. Never make them writable by the unprivileged user, and
  keep author-only material out of the image.
- **User-controlled, untrusted:** everything inside a live instance. Treat a
  rooted instance as fully compromised — which is fine, because it is
  disposable and isolated.
