/*
 * aot/test/repl-tty.c — the REPL on a terminal. Starts the command it is given on a pseudo-terminal, waits for the
 * prompt, types (+ 1 2) and wants 3 and a new prompt, sends C-c and wants a prompt again, types :exit and wants the
 * command to exit 0 — each step within a deadline. The release gate runs it (gate.sh repl-tty).
 *
 * Why: every REPL check in the gate fed the REPL a pipe. MEASURED 2026-12-02 (John's Mac, then the box under
 * script(1) at 2de18ee7c99): the REPL snapshot's host kept the dump's VS_HOST_OPS (no tty), printed the prompt on a
 * terminal and read no key, C-c included, while every piped check passed. Fixed in 1ab3156faaf (src/repl/host.vs).
 *
 *   cc -o repl-tty test/repl-tty.c [-lutil on Linux]      repl-tty <command> [args...]
 * Env: REPL_TTY_START_MS (default 60000) — the deadline for the first prompt.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <util.h>
#else
#include <pty.h>
#endif

static char raw[1 << 18], txt[1 << 18];
static size_t rawn, txtn;

static long now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1000L + t.tv_nsec / 1000000;
}

/* the terminal's text as a reader sees it: escape sequences (CSI, OSC, APC, DCS) and carriage returns left out */
static void strip(void) {
  size_t o = 0;
  for (size_t i = 0; i < rawn; i++) {
    unsigned char c = (unsigned char) raw[i];
    if (c == 27 && i + 1 < rawn) {
      char k = raw[++i];
      if (k == '[') { while (++i < rawn && !((unsigned char) raw[i] >= 0x40 && (unsigned char) raw[i] <= 0x7e)) {} }
      else if (k == ']' || k == '_' || k == 'P') {
        while (++i < rawn && raw[i] != 7 && !(raw[i] == 27 && i + 1 < rawn && raw[i + 1] == '\\')) {}
        if (i < rawn && raw[i] == 27) i++;
      }
      continue;
    }
    if (c == '\r') continue;
    txt[o++] = (char) c;
  }
  txt[o] = 0;
  txtn = o;
}

/* read the terminal until `want` appears in its text at or after `from`; *at is the offset just past it */
static int expect(int fd, const char *want, size_t from, int ms, size_t *at) {
  long end = now_ms() + ms;
  for (;;) {
    strip();
    char *p = from <= txtn ? strstr(txt + from, want) : 0;
    if (p) { *at = (size_t) (p - txt) + strlen(want); return 1; }
    long left = end - now_ms();
    if (left <= 0) return 0;
    struct pollfd pf = {fd, POLLIN, 0};
    int r = poll(&pf, 1, (int) left);
    if (r < 0 && errno == EINTR) continue;
    if (r <= 0 || rawn + 1 >= sizeof raw) return 0;
    ssize_t n = read(fd, raw + rawn, sizeof raw - 1 - rawn);
    if (n <= 0) return 0;   /* EIO (Linux) or EOF: the command closed the terminal */
    rawn += (size_t) n;
  }
}

static int fail(pid_t pid, const char *step) {
  strip();
  size_t from = txtn > 800 ? txtn - 800 : 0;
  fprintf(stderr, "repl-tty: FAIL at %s; the terminal's last text:\n----\n%s\n----\n", step, txt + from);
  kill(-pid, SIGKILL);
  kill(pid, SIGKILL);
  waitpid(pid, 0, 0);
  return 1;
}

int main(int argc, char **argv) {
  if (argc < 2) { fprintf(stderr, "usage: repl-tty <command> [args...]\n"); return 2; }
  const char *sm = getenv("REPL_TTY_START_MS");
  int start_ms = sm && atoi(sm) > 0 ? atoi(sm) : 60000;
  setenv("TERM", getenv("TERM") && *getenv("TERM") && strcmp(getenv("TERM"), "dumb") ? getenv("TERM") : "xterm", 1);
  struct winsize ws = {24, 80, 0, 0};
  int fd;
  long t0 = now_ms();
  pid_t pid = forkpty(&fd, 0, 0, &ws);
  if (pid < 0) { perror("repl-tty: forkpty"); return 2; }
  if (pid == 0) {
    execvp(argv[1], argv + 1);
    perror("repl-tty: exec");
    _exit(127);
  }
  size_t at = 0, at2 = 0;
  if (!expect(fd, "user=>", 0, start_ms, &at)) return fail(pid, "the first prompt");
  long t1 = now_ms();
  if (write(fd, "(+ 1 2)\r", 8) != 8) return fail(pid, "typing (+ 1 2)");
  if (!expect(fd, "\n3\n", at, 20000, &at2) || !expect(fd, "user=>", at2, 20000, &at)) return fail(pid, "(+ 1 2) -> 3");
  long t2 = now_ms();
  if (write(fd, "\003", 1) != 1) return fail(pid, "sending C-c");
  if (!expect(fd, "user=>", at, 10000, &at)) return fail(pid, "C-c -> a prompt");
  long t3 = now_ms();
  if (write(fd, ":exit\r", 6) != 6) return fail(pid, "typing :exit");
  long end = now_ms() + 10000;
  int st = 0;
  for (;;) {
    pid_t w = waitpid(pid, &st, WNOHANG);
    if (w == pid) break;
    if (now_ms() > end) return fail(pid, ":exit -> the command exits");
    struct pollfd pf = {fd, POLLIN, 0};
    if (poll(&pf, 1, 50) > 0 && rawn + 1 < sizeof raw) {   /* drain, so a full terminal never blocks the exit */
      ssize_t n = read(fd, raw + rawn, sizeof raw - 1 - rawn);
      if (n > 0) rawn += (size_t) n;
    }
  }
  long t4 = now_ms();
  if (!WIFEXITED(st) || WEXITSTATUS(st) != 0) {
    fprintf(stderr, "repl-tty: FAIL: :exit left status %d\n", WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st));
    return 1;
  }
  printf("repl-tty: PASS — prompt %ld ms, (+ 1 2) %ld ms, C-c %ld ms, :exit %ld ms\n", t1 - t0, t2 - t1, t3 - t2, t4 - t3);
  return 0;
}
