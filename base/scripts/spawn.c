#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define LAUNCHER "/usr/local/bin/userlandhost-launch-new-instance"
#define SAFE_PATH "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
#define DEFAULT_TERM "xterm-256color"


// sanitize term
static char const* sanitize_term(char const* t) {
  if (!t || !*t || strlen(t) > 32)
    return DEFAULT_TERM;
  
  for (const char *p = t; *p; p++) {
    char c = *p;
    int ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
             (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.';
    if (!ok)
      return DEFAULT_TERM;
  }
  return t;
}

int main(void) {
  // clean the env, define a new one
  if (clearenv() != 0) {
    fprintf(stderr, "userlandhost: internal error\n");
    return 1;
  }

  //// PATH
  setenv("PATH", SAFE_PATH, 1);

  //// TERM
  char term[80];
  snprintf(term, sizeof term, "%s", sanitize_term(getenv("TERM")));
  setenv("TERM", term, 1);

  // become root
  if (setgid(0) != 0 || setuid(0) != 0) {
    fprintf(stderr, "userlandhost: not installed setuid-root\n");
    return 1;
  }

  execl(LAUNCHER, LAUNCHER, isatty(STDIN_FILENO) ? "tty" : "notty", (char*)NULL);

  perror("userlandhost: exec launcher");
  return 1;
}
