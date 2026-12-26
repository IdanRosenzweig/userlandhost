# Architecture and threat model

## Why one container per connection

Many users could also share one system, each with an account of their own. A container for each connection has advantages over that:

- **Every session starts the same.** Nothing is left of earlier ones, and there is nothing to clean up.
- **Users cannot get in each other's way.** They do not see each other's files and processes, and memory, CPUs and time are limited for each of them.
- **The workload can be anything.** It has a whole system to itself, with its own daemons, and it can give the user root. In a shared system, root would have power over everybody.

The price is a short wait at the start of a session, and some memory for each one.

## The way of a connection

1. **Front end.** `sshd` or `socat` accepts the connection. sshd allows one session per connection, with a password, and forces it into `spawn`. All kinds of forwarding are off.
2. **`spawn`.** The forced command runs as an unprivileged user, but the Docker socket needs root. This small setuid program bridges that. It takes no arguments, replaces the environment, turns off the control characters of the terminal, and passes on three checked facts: the terminal type, whether there is a terminal, and the address of the client.
3. **`launch_instance.sh`.** Reads the config, counts the instances and creates one. Counting and creating happen under a lock, so simultaneous connections cannot exceed the limit. If Docker cannot tell the count, nobody gets in.
4. **`instance_init.sh`.** The first program in the instance. It stores the secret, runs the boot hook of the workload, removes the harness, and becomes the unprivileged user.

## The end of an instance

Each of these is enough, and the user can prevent none of them:

- **The session ends.** The launcher removes the instance.
- **The client is gone.** The launcher watches the process that holds the connection. Docker alone would not notice if there is no terminal, or if a program ignores the hangup. If a client vanishes without closing the connection, that takes about two minutes.
- **The time is up.** The instance ends the session itself, but root in the instance could stop that. So `reap_instances.sh` in the gateway removes it from the outside a little later. The gateway starts it again if it dies, and stops if that is impossible.
- **The gateway is gone.** When it is stopped, it removes its instances first. When it restarts after a crash, it removes the instances of its earlier run. Any other gateway with the same name does so too.

Clients cannot delay this by not reading the output: the gateway disconnects them.
No call to Docker may block it forever. The gateway gives up on one that hangs, and an instance that Docker cannot remove does not hold up the others.

## Whom we trust

- **Not trusted: everything in an instance.** Assume that the user is root there.
- **Not trusted: everything a client sends**, before and after the login.
- **Trusted: the images and configs of the workload.** The config is run as root in the gateway.
- **Trusted: the Docker daemon and the kernel of the host.**

## What protects the host and other users

- Each instance has its own namespaces, file system, daemons and secret.
- There is no network by default.
- Memory, processes, CPUs, time and the number of instances are limited. Disk space is only limited if the config asks for it.
- Capabilities that workloads rarely need are dropped.
- A crash does not start the core dump handler of the host, which would run as root outside of the instance.
- Output of a session is not logged by Docker, so it cannot fill the disk of the host.
- The images are separate, so an instance contains no host key, password or Docker client.

## What does not

- **A security hole in the kernel** can get a user out of any container. Only a virtual machine around the host of the workload helps.
- **`ULH_PRIVILEGED=1` and `ULH_CAPS=SYS_ADMIN`** give root in the instance the whole host, even without such a hole.
- **Setuid programs work by default**, because workloads may need `sudo` and the like. `ULH_NO_NEW_PRIVILEGES=1` turns them off.
- **Some limits of the kernel are shared by all containers**, such as the number of pseudo terminals (`kernel.pty.max`) and the inotify instances of a user ID. One instance can use them up for the others.
- **Everybody who can log in can hold connections open**, even without an instance. Enough of them use up the processes of the gateway.
- **The gateway holds the Docker socket**, so whoever takes over root in the gateway has the host. `sshd`, `socat` and `spawn` are the way there. Keep the gateway image up to date and add nothing to it.

## Names and paths

Settings are called `ULH_*` in upper case, like environment variables. The names of the base images, `/etc/userlandhost/config` and `/opt/userlandhost/boot.sh` are what workloads build on. Do not change any of them without a plan for existing workloads.
