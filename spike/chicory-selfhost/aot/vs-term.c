/*
 * vs-term — the terminal host of the VS terminal layer, natively: the command line of the Python host it replaces
 * (vs/term/hosts/wasmtime/vs-term), resolved to the native loader's options and exec'd through vs-aot (which builds
 * the module's native object first when it is absent, then execs vs-load). The host itself is vs-load's: --term
 * (raw mode, the byte pump, in-band resize and interrupt, the terminal restored on every exit), --names (THE TRAP
 * REPORT) — aot/vs-term.h — and, with --bridge, --host (the vs.host bridge: proc, net, fetch, timer — aot/vs-bridge.h,
 * aot/vs-bridge-net.h). This file decides nothing a program means: it parses the options and names the defaults.
 *
 *   vs-term [--dir HOST::GUEST]... [--env NAME=VALUE]... [--names PATH] [--plain] [--bridge] [--wasmtime PATH] [--]
 *           <program.wasm> [args...]
 *
 *   --dir HOST::GUEST   a preopened directory (repeatable; default: the working directory as `/`)
 *   --env NAME=VALUE    an environment variable for the guest (repeatable)
 *   --names PATH        the program's names file, for THE TRAP REPORT (default: <program>.names beside it; a debug
 *                       copy's <stem>.debug.wasm reads <stem>.names)
 *   --plain             never raw mode, even on a terminal (the guest sees a cooked terminal)
 *   --bridge            serve the vs.host bridge instead of the terminal: VS_HOST=native,
 *                       VS_HOST_OPS=proc,net,fetch,timer; no terminal handling in this mode
 *   --wasmtime PATH     accepted for the Python host's callers and ignored: the engine is the native loader
 *
 * Differences from the Python host, deliberate: a .vs program is refused (the host runs linked modules; compiling one
 * is the front's — `vs compile`), and the bridge announces VS_HOST=native with proc beside net, fetch and timer.
 * Exit codes: the guest's (134 a trap; 128 + n for SIGTERM or SIGHUP n), 2 a usage error, vs-aot's own (64+) when
 * the module cannot be built or loaded.
 */
#define _GNU_SOURCE
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#if defined(__APPLE__)
  #include <mach-o/dyld.h>
#endif

static const char USAGE[] =
  "usage: vs-term [--dir HOST::GUEST] [--env NAME=VALUE] [--wasmtime PATH] [--names PATH] [--plain] [--bridge] "
  "<program.wasm> [args...]\n";

static void usage(const char *fmt, const char *arg) {
  if (fmt) { fputs("vs-term: ", stderr); fprintf(stderr, fmt, arg); fputc('\n', stderr); }
  fputs(USAGE, stderr);
  exit(2);
}

static int ends(const char *s, const char *suf) {
  size_t a = strlen(s), b = strlen(suf);
  return a >= b && !strcmp(s + a - b, suf);
}

int main(int argc, char **argv) {
  char self[PATH_MAX], aot[PATH_MAX + 16], cwd[PATH_MAX], names_buf[PATH_MAX + 16], dir_buf[PATH_MAX + 8];
  const char *names = 0;
  int plain = 0, bridge = 0, i = 1;
  char **dirs = calloc((size_t) argc + 1, sizeof *dirs), **envs = calloc((size_t) argc + 1, sizeof *envs);
  int nd = 0, ne = 0;
  for (; i < argc; i++) {
    const char *a = argv[i];
    if (!strcmp(a, "-h") || !strcmp(a, "--help")) {
      fputs(USAGE, stdout);
      fputs("  the native terminal host: raw mode + byte pump on a terminal, plain stdio elsewhere; --bridge serves "
            "vs.host (proc, net, fetch, timer). Source: spike/chicory-selfhost/aot/vs-term.c, vs-term.h\n", stdout);
      return 0;
    }
    if (!strcmp(a, "--")) { i++; break; }
    if (!strcmp(a, "--dir") || !strcmp(a, "--env") || !strcmp(a, "--wasmtime") || !strcmp(a, "--names")) {
      if (i + 1 >= argc) usage("%s needs a value", a);
      const char *v = argv[++i];
      if (!strcmp(a, "--dir")) dirs[nd++] = (char *) v;
      else if (!strcmp(a, "--env")) { if (!strchr(v, '=')) usage("--env takes NAME=VALUE", 0); envs[ne++] = (char *) v; }
      else if (!strcmp(a, "--names")) names = v;
      continue;
    }
    if (!strcmp(a, "--plain")) { plain = 1; continue; }
    if (!strcmp(a, "--bridge")) { bridge = 1; continue; }
    if (a[0] == '-') usage("unknown option %s", a);
    break;
  }
  if (i >= argc) usage("no program", 0);
  const char *program = argv[i];
  if (access(program, F_OK) != 0) usage("no such file: %s", program);
  if (ends(program, ".vs")) {
    fprintf(stderr, "vs-term: %s is a .vs source; the native host runs a linked module: `vs compile %s -o <program>.wasm`\n",
            program, program);
    return 2;
  }
  if (!names) {   /* <stem>.names beside the program; a debug copy (<stem>.debug.wasm) reads <stem>'s */
    size_t L = strlen(program);
    if (ends(program, ".wasm")) L -= 5;
    else { const char *dot = strrchr(program, '.'), *sl = strrchr(program, '/'); if (dot && (!sl || dot > sl)) L = (size_t) (dot - program); }
    if (L >= 6 && !strncmp(program + L - 6, ".debug", 6)) L -= 6;
    snprintf(names_buf, sizeof names_buf, "%.*s.names", (int) L, program);
    names = names_buf;
  }
  if (!nd) {
    if (!getcwd(cwd, sizeof cwd)) { perror("vs-term: getcwd"); return 2; }
    snprintf(dir_buf, sizeof dir_buf, "%s::/", cwd);
    dirs[nd++] = dir_buf;
  }
#if defined(__APPLE__)
  { char q[PATH_MAX]; uint32_t sz = sizeof q; if (_NSGetExecutablePath(q, &sz) != 0 || !realpath(q, self)) { perror("vs-term"); return 70; } }
#else
  { ssize_t r = readlink("/proc/self/exe", self, sizeof self - 1); if (r <= 0) { perror("vs-term: /proc/self/exe"); return 70; } self[r] = 0; }
#endif
  char *slash = strrchr(self, '/');
  if (slash) *slash = 0;
  snprintf(aot, sizeof aot, "%s/vs-aot", self);
  /* vs-aot [--term [--plain] | --host] --names N (--dir d)... (--env e)... <program> [args...] */
  char **av = calloc((size_t) (2 * nd + 2 * ne + argc + 8), sizeof *av);
  int n = 0;
  av[n++] = aot;
  if (bridge) av[n++] = "--host";
  else { av[n++] = "--term"; if (plain) av[n++] = "--plain"; }
  av[n++] = "--names";
  av[n++] = (char *) names;
  for (int k = 0; k < nd; k++) { av[n++] = "--dir"; av[n++] = dirs[k]; }
  for (int k = 0; k < ne; k++) { av[n++] = "--env"; av[n++] = envs[k]; }
  for (; i < argc; i++) av[n++] = argv[i];
  av[n] = 0;
  execv(aot, av);
  fprintf(stderr, "vs-term: cannot run %s: ", aot);
  perror(0);
  return 127;
}
