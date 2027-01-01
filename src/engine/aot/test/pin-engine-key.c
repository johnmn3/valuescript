/*
 * aot/test/pin-engine-key.c: the test of THE ENGINE KEY (toolchain/engine-prebuilt/check-pin.sh --engine-key, the
 * ENGINE_PREBUILT_ENGINE_KEY of pin.h), the guard against a pin whose pack was built from other engine sources than the
 * tree's. In a scratch git repo holding copies of check-pin.sh and fetch.sh, a two-file engine-sources.h (and a
 * Windows-only third) and a pin.h:
 *   check-pin: a pin that carries the tree's engine key -> accepted (exit 0, quiet about the engine);
 *              an engine source changed after the pack -> refused, naming the engine sources, with the hint;
 *              a Windows-only source changed -> still accepted (not in a Unix pack's manifest);
 *              a pin that names no engine key -> refused;
 *   fetch.sh:  in a dev tree (.git) with a stale pin -> says the prebuilt engine is STALE, with the hint, and downloads
 *              nothing (no cache directory is made); with the tree's key -> quiet, goes on to the download (which fails
 *              here, offline: "could not download"); a RELEASE INSTALL (the same tree without .git) -> never checks,
 *              goes on to the download; `check` with another pack pinned and no download to be had -> the engine that
 *              stands stays (until 2026-12-26 it was removed first).
 *
 *   cc -o /tmp/pin-engine-key <aot>/test/pin-engine-key.c && /tmp/pin-engine-key <tree-root>   (exit 0 = PASS)
 * Needs git, bash and the host's own sha256 tool; no network (the download target is a closed local port).
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int fails = 0;
static char dir[256], root[1024];
static void check(int ok, const char *what, const char *why) {
  printf("%s  %s%s%s\n", ok ? "ok  " : "FAIL", what, why && *why ? " — " : "", why ? why : "");
  if (!ok) fails++;
}
#include <stdarg.h>
static int shr(const char *fmt, ...) {
  char cmd[8192];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(cmd, sizeof cmd, fmt, ap);
  va_end(ap);
  return system(cmd);
}
static void sh(const char *fmt, ...) {
  char cmd[8192];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(cmd, sizeof cmd, fmt, ap);
  va_end(ap);
  if (system(cmd) != 0) { fprintf(stderr, "setup failed: %s\n", cmd); exit(2); }
}
static char *slurp(const char *path) {
  static char buf[65536];
  FILE *f = fopen(path, "r");
  size_t n = 0;
  if (f) { n = fread(buf, 1, sizeof buf - 1, f); fclose(f); }
  buf[n] = 0;
  return buf;
}
static int rc(int st) { return st == -1 ? -1 : (st >> 8) & 255; }

/* the pin.h of the scratch tree: one block, no #if (fetch.sh reads such a file), for this machine's host; ekey "" = none */
static void write_pin(const char *host, const char *ekey) {
  char p[512];
  snprintf(p, sizeof p, "%s/toolchain/engine-prebuilt/pin.h", dir);
  FILE *f = fopen(p, "w");
  fprintf(f, "#define ENGINE_PREBUILT_HOST \"%s\"\n#define ENGINE_PREBUILT_PIN_COMMIT \"0123456789abcdef0123456789abcdef01234567\"\n"
             "#define ENGINE_PREBUILT_PIN_BASE \"http://127.0.0.1:1\"\n#define ENGINE_PREBUILT_ZST_SHA256 \"\"\n"
             "#define ENGINE_PREBUILT_GZ \"engine.tar.gz\"\n#define ENGINE_PREBUILT_GZ_SHA256 \"%064d\"\n"
             "#define ENGINE_PREBUILT_SHA256 \"%064d\"\n#define ENGINE_PREBUILT_SOURCE_KEY \"%s\"\n", host, 1, 1, "SKEY");
  if (*ekey) fprintf(f, "#define ENGINE_PREBUILT_ENGINE_KEY \"%s\"\n", ekey);
  fclose(f);
}

int main(int argc, char **argv) {
  char host[64] = "", out[600], key[64] = "", ekey[64] = "", skey[64] = "", cmd[2048], *o;
  FILE *p;
  snprintf(root, sizeof root, "%s", argc > 1 ? argv[1] : ".");
  p = popen("case \"$(uname -s)-$(uname -m)\" in Linux-x86_64) echo linux-x86_64;; Linux-aarch64) echo linux-aarch64;; "
            "Darwin-arm64) echo darwin-aarch64;; Darwin-x86_64) echo darwin-x86_64;; esac", "r");
  if (p) { if (!fgets(host, sizeof host, p)) host[0] = 0; pclose(p); }
  host[strcspn(host, "\n")] = 0;
  if (!*host) { printf("pin-engine-key: SKIP (a host fetch.sh has no pack for)\n"); return 0; }

  snprintf(dir, sizeof dir, "/tmp/pin-engine-key-XXXXXX");
  if (!mkdtemp(dir)) { perror("mkdtemp"); return 2; }
  snprintf(out, sizeof out, "%s.out", dir);
  sh("mkdir -p %s/src/engine/aot %s/toolchain/engine-prebuilt %s/bin %s/home", dir, dir, dir, dir);
  sh("cp %s/toolchain/engine-prebuilt/check-pin.sh %s/toolchain/engine-prebuilt/fetch.sh %s/toolchain/engine-prebuilt/", root, root, dir);
  sh("printf '#!/bin/sh\\nexit 1\\n' > %s/bin/gh && chmod +x %s/bin/gh", dir, dir); /* no GitHub call from the download path */
  sh("printf 'static const char *const ENGINE_SOURCES[] = {\\n  \"a.c\", \"b.h\", \"engine-sources.h\",\\n#ifdef _WIN32\\n  \"w.c\",\\n#endif\\n  0\\n};\\n' > %s/src/engine/aot/engine-sources.h", dir);
  sh("echo 'int a;' > %s/src/engine/aot/a.c; echo 'int b;' > %s/src/engine/aot/b.h; echo 'int w;' > %s/src/engine/aot/w.c", dir, dir, dir);
  sh("cd %s && git init -q && git config user.email t@t && git config user.name t && git add -A && git commit -qm base", dir);
  snprintf(cmd, sizeof cmd, "cd %s && bash toolchain/engine-prebuilt/check-pin.sh --key HEAD", dir);
  p = popen(cmd, "r"); if (p) { if (!fgets(skey, sizeof skey, p)) skey[0] = 0; pclose(p); } skey[strcspn(skey, "\n")] = 0;
  snprintf(cmd, sizeof cmd, "cd %s && bash toolchain/engine-prebuilt/check-pin.sh --engine-key HEAD", dir);
  p = popen(cmd, "r"); if (p) { if (!fgets(ekey, sizeof ekey, p)) ekey[0] = 0; pclose(p); } ekey[strcspn(ekey, "\n")] = 0;
  check(strlen(ekey) == 16, "--engine-key prints a 16-hex key", ekey);
  if (strlen(ekey) != 16) snprintf(ekey, sizeof ekey, "0000000000000000");   /* a tree without the verb: the rest still runs, and fails */

  /* fix the SKEY placeholder to the tree's real source key so only the engine key is under test */
  write_pin(host, ekey);
  sh("sed -i.bak 's/SKEY/%s/' %s/toolchain/engine-prebuilt/pin.h && rm %s/toolchain/engine-prebuilt/pin.h.bak", skey, dir, dir);
  sh("cd %s && git add -A && git commit -qm pin", dir);
  int st = shr("cd %s && bash toolchain/engine-prebuilt/check-pin.sh HEAD > %s 2>&1", dir, out);
  check(rc(st) == 0 && !strstr(slurp(out), "ENGINE sources"), "check-pin: the pin carries the tree's engine key -> accepted", slurp(out));

  sh("echo 'int a2;' >> %s/src/engine/aot/a.c && cd %s && git commit -qam 'engine source a.c changed'", dir, dir);
  st = shr("cd %s && bash toolchain/engine-prebuilt/check-pin.sh HEAD > %s 2>&1", dir, out);
  o = slurp(out);
  check(rc(st) == 1 && strstr(o, "pinned to a pack of other ENGINE sources") && strstr(o, "build-and-pack.sh"),
        "check-pin: an engine source changed since the pack -> refused, with the hint", o);

  sh("cd %s && git reset -q --hard HEAD~1 && echo 'int w2;' >> src/engine/aot/w.c && git commit -qam 'windows-only source changed'", dir);
  st = shr("cd %s && bash toolchain/engine-prebuilt/check-pin.sh HEAD > %s 2>&1", dir, out);
  check(rc(st) == 0, "check-pin: a Windows-only source changed -> still accepted (not in a Unix pack's manifest)", slurp(out));

  write_pin(host, "");
  sh("sed -i.bak 's/SKEY/%s/' %s/toolchain/engine-prebuilt/pin.h && rm %s/toolchain/engine-prebuilt/pin.h.bak && cd %s && git commit -qam 'pin without an engine key'", skey, dir, dir, dir);
  st = shr("cd %s && bash toolchain/engine-prebuilt/check-pin.sh HEAD > %s 2>&1", dir, out);
  o = slurp(out);
  check(rc(st) == 1 && strstr(o, "names none"), "check-pin: a pin that names no engine key -> refused", o);

  /* fetch.sh: the pin carries the tree's key at this point, then the tree's engine source moves (working tree, not committed) */
  write_pin(host, ekey);
  sh("sed -i.bak 's/SKEY/%s/' %s/toolchain/engine-prebuilt/pin.h && rm %s/toolchain/engine-prebuilt/pin.h.bak", skey, dir, dir);
  snprintf(key, sizeof key, "%s", ekey);
  const char *env = "env -u GH_TOKEN -u GITHUB_TOKEN -u VS_ENGINE_PREBUILT_DIR -u VS_ENGINE_PREBUILT_URL HOME=%s/home XDG_CACHE_HOME=%s/home/cache PATH=%s/bin:$PATH";
  char e[1024];
  snprintf(e, sizeof e, env, dir, dir, dir);
  st = shr("cd %s && %s bash toolchain/engine-prebuilt/fetch.sh %s > %s 2>&1", dir, e, dir, out);
  o = slurp(out);
  check(rc(st) == 1 && !strstr(o, "STALE") && strstr(o, "could not download"), "fetch.sh: a dev tree whose engine key is the pin's -> quiet, goes on to the download", o);

  sh("echo 'int a3;' >> %s/src/engine/aot/a.c", dir);   /* an uncommitted edit: what vs.c checks */
  sh("rm -rf %s/home/cache", dir);
  st = shr("cd %s && %s bash toolchain/engine-prebuilt/fetch.sh %s > %s 2>&1", dir, e, dir, out);
  o = slurp(out);
  check(rc(st) == 1 && strstr(o, "STALE for this tree") && strstr(o, "build-and-pack.sh") && strstr(o, "Nothing was downloaded") &&
        !strstr(o, "could not download"),
        "fetch.sh: a dev tree whose engine sources moved -> says the prebuilt engine is STALE, with the hint, downloads nothing", o);
  check(shr("test ! -e %s/home/cache", dir) == 0, "fetch.sh: the stale pin made no download cache", "");

  sh("rm -rf %s-rel && cp -R %s %s-rel && rm -rf %s-rel/.git", dir, dir, dir, dir);
  st = shr("cd %s-rel && %s bash toolchain/engine-prebuilt/fetch.sh %s-rel > %s 2>&1", dir, e, dir, out);
  o = slurp(out);
  check(rc(st) == 1 && !strstr(o, "STALE") && strstr(o, "could not download"), "fetch.sh: a release install (no .git) -> never checks, goes on to the download", o);

  sh("mkdir -p %s-rel/src/engine/aot/out && cd %s-rel/src/engine/aot/out && printf '#!/bin/sh\\n' > vs && chmod +x vs && echo 02 > pin.unpacked", dir, dir);
  st = shr("cd %s-rel && %s bash toolchain/engine-prebuilt/fetch.sh %s-rel check > %s 2>&1", dir, e, dir, out);
  o = slurp(out);
  check(rc(st) == 1 && strstr(o, "names a new") && strstr(o, "could not download") && shr("test -x %s-rel/src/engine/aot/out/vs", dir) == 0,
        "fetch.sh check: another pack is pinned and cannot be downloaded -> the engine that stands stays", o);

  shr("rm -rf %s %s-rel %s", dir, dir, out);
  printf("pin-engine-key: %s\n", fails ? "FAIL" : "PASS");
  return fails ? 1 : 0;
}
