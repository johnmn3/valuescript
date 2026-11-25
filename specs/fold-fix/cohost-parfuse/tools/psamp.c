// psamp.c — a sampling profiler for one process's MAIN THREAD, by ptrace: run a command as a traced child; every
// INTERVAL microseconds stop its main thread, read RIP and walk the frame-pointer chain (wasmtime's compiled wasm keeps
// rbp frames), and write one line a sample: "S <ip0> <ip1> ...", innermost first, hex. Symbols are resolved afterwards
// from the perf map the child writes (wasmtime run --profile=perfmap -> /tmp/perf-<pid>.map); the child's pid is the
// first line, "P <pid>". Signals the child receives for itself (wasmtime's own SIGSEGV / SIGILL traps) are passed on.
//   psamp <out-file> <interval-us> <max-depth> -- <command> [args...]
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ptrace.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <sys/types.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }

int main(int argc, char **argv) {
  if (argc < 6 || strcmp(argv[4], "--")) { fprintf(stderr, "usage: psamp <out> <interval-us> <depth> -- cmd...\n"); return 2; }
  FILE *out = fopen(argv[1], "w"); if (!out) { perror("out"); return 2; }
  long iv = atol(argv[2]); int depth = atoi(argv[3]);
  pid_t pid = fork();
  if (pid == 0) { ptrace(PTRACE_TRACEME, 0, 0, 0); execvp(argv[5], argv + 5); perror("exec"); _exit(127); }
  int st; waitpid(pid, &st, 0);                      // the exec stop
  fprintf(out, "P %d\n", pid);
  ptrace(PTRACE_CONT, pid, 0, 0);
  long n = 0; double t0 = now();
  for (;;) {
    struct timespec ts = { iv / 1000000, (iv % 1000000) * 1000 };
    nanosleep(&ts, 0);
    if (syscall(SYS_tgkill, pid, pid, SIGSTOP) != 0) break;
    for (;;) {                                        // wait for OUR stop; pass any other signal on
      if (waitpid(pid, &st, 0) < 0) goto done;
      if (WIFEXITED(st) || WIFSIGNALED(st)) goto done;
      if (WIFSTOPPED(st) && WSTOPSIG(st) == SIGSTOP) break;
      ptrace(PTRACE_CONT, pid, 0, WIFSTOPPED(st) ? WSTOPSIG(st) : 0);
    }
    struct user_regs_struct r;
    if (ptrace(PTRACE_GETREGS, pid, 0, &r) == 0) {
      fprintf(out, "S %llx", (unsigned long long)r.rip);
      unsigned long long bp = r.rbp, sp = r.rsp;
      for (int d = 1; d < depth; d++) {
        if (bp < sp || (bp & 7) || bp - sp > (1ull << 28)) break;
        errno = 0;
        unsigned long long nb = ptrace(PTRACE_PEEKDATA, pid, (void *)bp, 0); if (errno) break;
        unsigned long long ra = ptrace(PTRACE_PEEKDATA, pid, (void *)(bp + 8), 0); if (errno) break;
        fprintf(out, " %llx", ra);
        if (nb <= bp) break;
        bp = nb;
      }
      fputc('\n', out); n++;
    }
    ptrace(PTRACE_CONT, pid, 0, 0);
  }
done:
  fprintf(out, "E %ld %.3f\n", n, now() - t0);
  fclose(out);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 1;
}
