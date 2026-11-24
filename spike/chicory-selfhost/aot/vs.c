/*
 * vs — the `vs` command, natively (BUILD-CUTOVER §5 C7, §5a). In C, the one compiled piece outside the module
 * compiler: it finds the tree and the front, and execs the native launcher on the front with the vs.host bridge on.
 * Every decision about a command line — the verbs, their options, the composition, the compile, the run — is the
 * front's: vs.main (src/vs/main.vs), a ValueScript program. This file decides nothing a command means.
 *
 *   vs [args...]
 *
 * exec: <aot>/out/vs-aot --host --inherit-env --env VSROOT=<tree> --env PWD=<cwd> --dir /::/ <front.wasm> args...
 * so the front runs native (its object built once by vs-aot's cache law and reused), reads its environment
 * (VSROOT, PWD and the variables vs.main reads), reaches the file system at `/`, runs other programs through the
 * bridge's proc family (aot/vs-bridge.h), and its exit code is this command's.
 *
 * The tree: $VSROOT, else the one this executable was built from (-DVS_ROOT, aot/build.c). The front: $VS_FRONT,
 * else <tree>/src/vs/main/front.wasm.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef VS_ROOT
#define VS_ROOT ""
#endif
#ifndef VS_AOT_DIR
#define VS_AOT_DIR ""
#endif

static int exists(const char *p) { struct stat st; return stat(p, &st) == 0; }

int main(int argc, char **argv) {
  const char *root = getenv("VSROOT"), *front = getenv("VS_FRONT"), *aotdir = getenv("VS_AOT_DIR");
  char frontp[PATH_MAX], aot[PATH_MAX], cwd[PATH_MAX], envroot[PATH_MAX + 16], envpwd[PATH_MAX + 16];
  if (!root || !*root) root = VS_ROOT;
  if (!aotdir || !*aotdir) aotdir = VS_AOT_DIR;
  if (!*root) { fprintf(stderr, "vs: no tree (set VSROOT)\n"); return 64; }
  if (!front || !*front) {
    snprintf(frontp, sizeof frontp, "%s/src/vs/main/front.wasm", root);
    front = frontp;
  }
  if (!exists(front)) { fprintf(stderr, "vs: no front at %s\n", front); return 74; }
  snprintf(aot, sizeof aot, "%s/out/vs-aot", aotdir);
  if (!getcwd(cwd, sizeof cwd)) { fprintf(stderr, "vs: the working directory: %s\n", strerror(errno)); return 71; }
  snprintf(envroot, sizeof envroot, "VSROOT=%s", root);
  snprintf(envpwd, sizeof envpwd, "PWD=%s", cwd);
  char **av = calloc((size_t) argc + 12, sizeof *av);
  int n = 0;
  if (!av) return 71;
  av[n++] = aot;
  av[n++] = "--host";
  av[n++] = "--inherit-env";
  av[n++] = "--env";
  av[n++] = envroot;
  av[n++] = "--env";
  av[n++] = envpwd;
  av[n++] = "--dir";
  av[n++] = "/::/";
  av[n++] = (char *) front;
  for (int i = 1; i < argc; i++) av[n++] = argv[i];
  av[n] = 0;
  execv(aot, av);
  fprintf(stderr, "vs: %s: %s\n", aot, strerror(errno));
  return 74;
}
