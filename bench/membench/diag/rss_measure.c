/* rss_measure — GNU time's one job, for a box that lacks it: fork, exec the command, wait4 it, write the child's own
 * rusage peak. The forking parent is this ~1 MiB program, not the Python harness, so a child's inherited resident
 * set at fork is ~1 MiB and a 2 MiB C program reads as ~2 MiB (measured from a Python parent it reads as the parent's
 * ~11-25 MiB: ru_maxrss is a high-water mark and the fork moment counts).
 *
 *   rss_measure <statsfile> <timeout_s> -- cmd args...
 *
 * stdin/stdout/stderr are inherited (the harness redirects them). statsfile gets one line:
 *   <rc> <wall_ns> <maxrss_kb> <ok|timeout|signal>
 * rc is the exit code, or 128+signal; a timeout SIGKILLs the child (the line says `timeout`).
 */
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

int main(int argc, char **argv) {
  if (argc < 5 || strcmp(argv[3], "--") != 0) { fprintf(stderr, "usage: rss_measure <statsfile> <timeout_s> -- cmd args...\n"); return 2; }
  const char *stats = argv[1]; int timeout = atoi(argv[2]); char **cmd = argv + 4;
  struct timespec t0, t1; clock_gettime(CLOCK_MONOTONIC, &t0);
  pid_t pid = fork();
  if (pid < 0) { perror("fork"); return 2; }
  if (pid == 0) { execvp(cmd[0], cmd); perror(cmd[0]); _exit(127); }
  int status = 0, timed_out = 0; struct rusage ru; memset(&ru, 0, sizeof ru);
  for (;;) {
    pid_t r = wait4(pid, &status, timeout > 0 ? WNOHANG : 0, &ru);
    if (r == pid) break;
    if (r < 0) { perror("wait4"); return 2; }
    clock_gettime(CLOCK_MONOTONIC, &t1);
    if (t1.tv_sec - t0.tv_sec >= timeout) { kill(pid, SIGKILL); wait4(pid, &status, 0, &ru); timed_out = 1; break; }
    usleep(20000);
  }
  clock_gettime(CLOCK_MONOTONIC, &t1);
  long long wall_ns = (long long)(t1.tv_sec - t0.tv_sec) * 1000000000LL + (t1.tv_nsec - t0.tv_nsec);
  int rc = WIFEXITED(status) ? WEXITSTATUS(status) : (WIFSIGNALED(status) ? 128 + WTERMSIG(status) : -1);
  FILE *f = fopen(stats, "w");
  if (!f) { perror(stats); return 2; }
  fprintf(f, "%d %lld %ld %s\n", rc, wall_ns, ru.ru_maxrss, timed_out ? "timeout" : (WIFSIGNALED(status) ? "signal" : "ok"));
  fclose(f);
  return 0;
}
