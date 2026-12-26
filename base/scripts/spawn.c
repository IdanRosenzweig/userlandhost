// the way from an unprivileged connection to the launcher, which needs root for the Docker socket.
// it is installed setuid root. it takes no arguments, and of its environment it reads only what is checked below.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <grp.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <termios.h>
#include <unistd.h>

// the absolute path of the launcher. the build sets it.
#ifndef LAUNCHER
#error "LAUNCHER is not defined"
#endif

#define SAFE_PATH "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
#define DEFAULT_TERM "xterm-256color"
#define UNKNOWN_CLIENT "unknown"

// sizes of the buffers, including the terminating zero
enum { TERM_SIZE = 33, CLIENT_SIZE = 64 };

// the half of an IPv6 address that a client can choose freely
enum { IPV6_PREFIX_BYTES = 8 };

// reports whether a string consists of letters, digits and a few harmless characters.
static bool is_plain(char const *s) {
  return s[strspn(s, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.+")] == '\0';
}

// copies the terminal type of the client, or the default if it is missing or odd.
static void read_term(char out[TERM_SIZE]) {
  char const *term = getenv("TERM");
  bool usable = term && *term && strlen(term) < TERM_SIZE && is_plain(term);
  snprintf(out, TERM_SIZE, "%s", usable ? term : DEFAULT_TERM);
}

// writes an IPv6 address the way clients are counted: IPv4 in disguise as IPv4, others by their network.
static bool format_ipv6(struct in6_addr *address, char out[CLIENT_SIZE]) {
  if (IN6_IS_ADDR_V4MAPPED(address))
    return inet_ntop(AF_INET, &address->s6_addr[12], out, CLIENT_SIZE) != NULL;

  memset(&address->s6_addr[IPV6_PREFIX_BYTES], 0, sizeof address->s6_addr - IPV6_PREFIX_BYTES);
  return inet_ntop(AF_INET6, address, out, CLIENT_SIZE) != NULL;
}

// finds the address of the client, which sshd or socat put into the environment.
static void read_client(char out[CLIENT_SIZE]) {
  char const *source = getenv("SSH_CONNECTION");
  if (!source)
    source = getenv("SOCAT_PEERADDR");

  if (!source)
    source = "";

  // sshd appends ports, socat adds brackets, and a link-local address has a zone
  char text[CLIENT_SIZE];
  source += strspn(source, "[");
  snprintf(text, sizeof text, "%.*s", (int)strcspn(source, " ]%"), source);

  struct in_addr ipv4;
  struct in6_addr ipv6;
  bool found = false;
  if (inet_pton(AF_INET, text, &ipv4) == 1) {
    found = inet_ntop(AF_INET, &ipv4, out, CLIENT_SIZE) != NULL;

  } else if (inet_pton(AF_INET6, text, &ipv6) == 1) {
    found = format_ipv6(&ipv6, out);
  }

  if (!found)
    snprintf(out, CLIENT_SIZE, "%s", UNKNOWN_CLIENT);
}

// takes away what the client could do to the launcher with control characters: Ctrl-C would kill it halfway,
// and Ctrl-S would freeze it at its next message. Docker passes them to the instance, where they work as usual.
static bool calm_terminal(void) {
  struct termios settings;
  if (!isatty(STDIN_FILENO))
    return true;

  if (tcgetattr(STDIN_FILENO, &settings) != 0)
    return false;

  settings.c_iflag &= ~(tcflag_t)IXON;
  settings.c_lflag &= ~(tcflag_t)ISIG;
  return tcsetattr(STDIN_FILENO, TCSANOW, &settings) == 0;
}

// replaces the environment.
static bool reset_environment(char const *term) {
  return clearenv() == 0 && setenv("PATH", SAFE_PATH, 1) == 0 && setenv("TERM", term, 1) == 0;
}

// becomes root completely, and drops everything else the caller could have passed on.
static bool become_root(void) {
  if (setgroups(0, NULL) != 0 || setgid(0) != 0 || setuid(0) != 0)
    return false;

  sigset_t none;
  sigemptyset(&none);
  sigprocmask(SIG_SETMASK, &none, NULL);
  for (int number = 1; number < NSIG; number++)
    signal(number, SIG_DFL);

  closefrom(STDERR_FILENO + 1);
  umask(022);
  return chdir("/") == 0;
}

int main(void) {
  char term[TERM_SIZE];
  char client[CLIENT_SIZE];
  read_term(term);
  read_client(client);

  if (!reset_environment(term) || !become_root() || !calm_terminal()) {
    fprintf(stderr, "userlandhost: could not prepare the launch\n");
    return 1;
  }

  char const *terminal = isatty(STDIN_FILENO) ? "terminal" : "no_terminal";
  execl(LAUNCHER, LAUNCHER, terminal, client, (char *)NULL);
  perror("userlandhost: could not run the launcher");
  return 1;
}
