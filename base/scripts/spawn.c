// userlandhost-spawn: per-connection gateway entry point (sshd ForceCommand /
// socat EXEC). setuid-root so the unprivileged SSH login can reach the docker
// socket. Scrubs the env, becomes root, execs the root-owned launcher. Takes no
// arguments and reads nothing the connecting user controls.

#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define LAUNCHER "/usr/local/bin/userlandhost-run-instance"
#define SAFE_PATH "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

// Keep TERM only if it's a sane terminfo token; else fall back.
static const char *safe_term(const char *t) {
  if (!t || !*t || strlen(t) > 32)
    return "xterm-256color";
  for (const char *p = t; *p; p++) {
    char c = *p;
    int ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
             (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.';
    if (!ok)
      return "xterm-256color";
  }
  return t;
}

int main(void) {
  char term[80];
  snprintf(term, sizeof term, "%s", safe_term(getenv("TERM")));
  int tty = isatty(STDIN_FILENO);

  // Scrub the env, install a known-good one.
  if (clearenv() != 0) {
    fprintf(stderr, "userlandhost: internal error\n");
    return 1;
  }
  setenv("PATH", SAFE_PATH, 1);
  setenv("TERM", term, 1);

  // Become fully root (ruid too) so docker can open the socket and root
  // survives the exec.
  if (setgid(0) != 0 || setuid(0) != 0) {
    fprintf(stderr, "userlandhost: not installed setuid-root\n");
    return 1;
  }

  execl(LAUNCHER, LAUNCHER, tty ? "tty" : "notty", (char *)NULL);
  perror("userlandhost: exec launcher");
  return 1;
}
