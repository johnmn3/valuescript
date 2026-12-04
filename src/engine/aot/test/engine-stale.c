/*
 * aot/test/engine-stale.c: the test of THE ENGINE'S SOURCE MANIFEST (engine-sources.h), the check vs.c makes on every
 * launch. In a scratch <aot> holding every ENGINE_SOURCES file and its <aot>/out:
 *   no manifest -> stale ("missing"); written -> current; a source touched, bytes unchanged -> current (hashed, equal);
 *   a source's bytes changed -> stale, naming it; a manifest missing a listed source -> stale ("source list changed").
 *
 *   cc -o <aot>/out/engine-stale-test <aot>/test/engine-stale.c && <aot>/out/engine-stale-test     (exit 0 = PASS)
 * Bazel: //engine:engine-stale-test (bazel/rules_vs/engine).
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>
#include "../sha256.h"
#include "../engine-sources.h"

static int fails = 0;
static void check(int ok, const char *what, const char *why) {
  printf("%s  %s%s%s\n", ok ? "ok  " : "FAIL", what, why && *why ? " — " : "", why ? why : "");
  if (!ok) fails++;
}
static void put(const char *path, const char *text) {
  FILE *f = fopen(path, "w");
  if (!f) { perror(path); exit(2); }
  fputs(text, f);
  fclose(f);
}

int main(void) {
  char aot[] = "/tmp/engine-stale-XXXXXX", out[64], p[256], why[1024];
  if (!mkdtemp(aot)) { perror("mkdtemp"); return 2; }
  snprintf(out, sizeof out, "%s/out", aot);
  mkdir(out, 0755);
  for (int i = 0; ENGINE_SOURCES[i]; i++) {
    snprintf(p, sizeof p, "%s/%s", aot, ENGINE_SOURCES[i]);
    put(p, ENGINE_SOURCES[i]);
  }
  why[0] = 0;
  check(engine_stale(aot, out, why, sizeof why) == 1 && strstr(why, "missing"), "no manifest: stale", why);
  check(engine_manifest_write(aot, out) == 1, "the manifest is written", 0);
  why[0] = 0;
  check(engine_stale(aot, out, why, sizeof why) == 0, "just built: current", why);
  snprintf(p, sizeof p, "%s/vs.c", aot);
  { struct timeval tv[2]; gettimeofday(&tv[0], 0); tv[0].tv_sec += 7; tv[1] = tv[0]; utimes(p, tv); }
  why[0] = 0;
  check(engine_stale(aot, out, why, sizeof why) == 0, "a source touched, its bytes the same: current", why);
  put(p, "vs.c, changed by a pull");
  why[0] = 0;
  check(engine_stale(aot, out, why, sizeof why) == 1 && strstr(why, "/vs.c changed"), "a source changed: stale, named", why);
  put(p, "vs.c");
  check(engine_manifest_write(aot, out) == 1, "rewritten", 0);
  {   /* drop the manifest's last line: a source the engine was not built from */
    char m[128], buf[65536];
    snprintf(m, sizeof m, "%s/%s", out, ENGINE_MANIFEST);
    FILE *f = fopen(m, "r");
    size_t n = f ? fread(buf, 1, sizeof buf - 1, f) : 0;
    if (f) fclose(f);
    buf[n] = 0;
    if (n > 1) { buf[n - 1] = 0; char *nl = strrchr(buf, '\n'); if (nl) nl[1] = 0; }
    put(m, buf);
  }
  why[0] = 0;
  check(engine_stale(aot, out, why, sizeof why) == 1 && strstr(why, "source list changed"), "a listed source unrecorded: stale", why);
  printf("engine-stale: %s\n", fails ? "FAIL" : "PASS");
  return fails ? 1 : 0;
}
