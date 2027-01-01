/*
 * cc-wasm — the CC a C build calls (vs-aot, aot/build.c) when its compiler is clang.wasm (R8). No logic here: it
 * execs the native host on the compiled driver — `vs-aot --host --inherit-env --dir /::/ <cc-wasm.wasm> <tool> args…`
 * (the host serves vs.host's proc family, which the driver runs clang/lld through) — with this program's name as the
 * tool (cc-wasm → clang; cc, clang, clang++, ld.lld, … — a link to it under that name).
 *
 *   VS_CC_WASM_HOST       the host vs-aot (default: vs-aot on PATH)
 *   VS_CC_WASM_DRIVER     the driver compiled: `vs compile toolchain/cc-wasm.vs -o cc-wasm.wasm` (default:
 *                         -DCC_WASM_DRIVER)
 *   VS_CC_WASM_HOST_CACHE the host's VS_AOT_CACHE: the driver's own front runs from it, so a build that sets
 *                         VS_AOT_CACHE for what it builds does not also rebuild the host there (unset: unchanged)
 *   VS_CC_WASM_NATIVE_CC  the CC the host vs-aot gets (unset: CC is removed from its environment, so vs-aot uses its
 *                         default, cc). NEVER this launcher: when vs-aot has no native object of the driver it compiles
 *                         one with $CC, and CC = this launcher ran the launcher again, without end (MEASURED
 *                         2026-12-01 00:37 ET: a fork bomb, load average 15,266, the box froze). Warm the driver first
 *                         with a native CC: `CC=cc vs-aot --build cc-wasm.wasm` (cc-wasm-gate does).
 *   VS_CC_WASM_ACTIVE     set by this launcher for everything under it; a launch that finds it set exits 125 at once,
 *                         so a CC that leads back here fails instead of recursing (test/cc-wasm-reentry.c)
 *   VS_CC_WASM            the module (the driver's default: $XDG_CACHE_HOME/vs/cc-wasm/llvm-<arch>.wasm). FIRST RUN: when it is
 *                         unset and that file is absent, the launcher fetches the pinned module BY DIGEST (pin.h =
 *                         PIN.md; one module per host CPU, X86 or AArch64): llvm-<arch>.wasm.zst and resource.tar.zst (curl from $VS_CC_WASM_URL, else GitHub's API with
 *                         $GH_TOKEN/$GITHUB_TOKEN or `gh api` — the repository is private), each sha256-checked, unpacked with
 *                         zstd (else the gzip copies: gzip) and tar, the module's own sha256 checked, then bin/{ld.lld,ld64.lld,lld-link,wasm-ld};
 *                         one fetch at a time (<dir>/.fetch, its pid). VS_CC_WASM_NO_FETCH=1: no fetch, fail instead.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <sys/wait.h>
#include <stdint.h>
#include "../../src/engine/aot/sha256.h"
#include "pin.h"
#if defined(__APPLE__)
#include <mach-o/dyld.h>
#endif
#ifndef CC_WASM_DRIVER
#define CC_WASM_DRIVER "cc-wasm.wasm"
#endif
#ifndef CC_WASM_HOST_DEFAULT
#define CC_WASM_HOST_DEFAULT "vs-aot"
#endif
extern char **environ;

static int spawn_wait(char *const argv[]) {
  pid_t pid;
  int st = 0;
  if (posix_spawnp(&pid, argv[0], 0, 0, argv, environ) != 0) {
    fprintf(stderr, "cc-wasm: fetch: cannot run %s (install it: curl, zstd, tar)\n", argv[0]);
    return 0;
  }
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  return WIFEXITED(st) && WEXITSTATUS(st) == 0;
}

/* argv with its stdout and stderr to /dev/null: 1 when it exits 0 */
static int spawn_quiet(char *const argv[]) {
  posix_spawn_file_actions_t fa;
  pid_t pid;
  int st = 0, r;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
  r = posix_spawnp(&pid, argv[0], &fa, 0, argv, environ);
  posix_spawn_file_actions_destroy(&fa);
  if (r != 0) return 0;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  return WIFEXITED(st) && WEXITSTATUS(st) == 0;
}

/* argv, its stdout into `out` */
static int spawn_to(char *const argv[], const char *out) {
  posix_spawn_file_actions_t fa;
  pid_t pid;
  int st = 0, r;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_addopen(&fa, 1, out, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  r = posix_spawnp(&pid, argv[0], &fa, 0, argv, environ);
  posix_spawn_file_actions_destroy(&fa);
  if (r != 0) return 0;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  return WIFEXITED(st) && WEXITSTATUS(st) == 0;
}

/* one file of the pinned commit into `out`: $VS_CC_WASM_URL/<name> when set; else, the repository being private, GitHub's
 * contents API with $GH_TOKEN / $GITHUB_TOKEN, else through `gh api` (its own login); else the raw URL. sha256-checked after */
static int get_file_at(const char *commit, const char *name, const char *out) {
  char url[PATH_MAX + 256], hdr[512], api[PATH_MAX];
  const char *base = getenv("VS_CC_WASM_URL"), *tok = getenv("GH_TOKEN");
  if (!tok || !*tok) tok = getenv("GITHUB_TOKEN");
  snprintf(api, sizeof api, "/repos/" CC_WASM_PIN_REPO "/contents/%s?ref=%s", name, commit);
  if (base && *base) {
    snprintf(url, sizeof url, "%s/%s", base, name);
    char *a[] = {"curl", "-fsSL", "--retry", "3", "-o", (char *) out, url, 0};
    return spawn_wait(a);
  }
  if (tok && *tok) {
    snprintf(url, sizeof url, "https://api.github.com%s", api);
    snprintf(hdr, sizeof hdr, "Authorization: Bearer %s", tok);
    char *a[] = {"curl", "-fsSL", "--retry", "3", "-H", hdr, "-H", "Accept: application/vnd.github.raw", "-o", (char *) out, url, 0};
    if (spawn_wait(a)) return 1;
  }
  {
    char *a[] = {"gh", "api", "-H", "Accept: application/vnd.github.raw", api, 0};
    if (spawn_to(a, out)) return 1;
  }
  snprintf(url, sizeof url, "https://raw.githubusercontent.com/" CC_WASM_PIN_REPO "/%s/%s", commit, name);
  {
    char *a[] = {"curl", "-fsSL", "--retry", "3", "-o", (char *) out, url, 0};
    return spawn_wait(a);
  }
}
static int get_file(const char *name, const char *out) { return get_file_at(CC_WASM_PIN_COMMIT, name, out); }

static int sha_is(const char *path, const char *want) {
  char hex[65];
  if (!sha_file(path, hex)) return 0;
  if (strcmp(hex, want)) { fprintf(stderr, "cc-wasm: fetch: %s sha256 %s, pinned %s\n", path, hex, want); return 0; }
  return 1;
}

static int mkdirs(const char *d) {
  char p[PATH_MAX];
  snprintf(p, sizeof p, "%s", d);
  for (char *q = p + 1; *q; q++)
    if (*q == '/') { *q = 0; mkdir(p, 0777); *q = '/'; }
  return mkdir(p, 0777) == 0 || errno == EEXIST;
}

static int on_path(const char *name) {
  const char *p = getenv("PATH");
  char c[PATH_MAX];
  while (p && *p) {
    const char *q = strchr(p, ':');
    size_t L = q ? (size_t) (q - p) : strlen(p);
    if (L && L < sizeof c - 64) { snprintf(c, sizeof c, "%.*s/%s", (int) L, p, name); if (access(c, X_OK) == 0) return 1; }
    p = q ? q + 1 : 0;
  }
  return 0;
}

/* warm wasmtime's code cache once, under the fetch's lock, with the driver's flags: a cold cache makes every parallel compile
 * JIT the ~100 MB module at once (~3 GB each; MEASURED 2026-12-01: 4 at a time ran the box out of memory). The direct driver
 * (cc-wasm-boot.c) compiles the module for this wasmtime itself, into a file it maps, and never reads that cache: it turns this
 * off, else a fresh install compiled clang twice (MEASURED 2026-12-25: 39 s of a first build's 78, twice the same). */
static int WARM_AFTER_FETCH = 1;
static void warm_wasmtime(const char *mod) {
  const char *wt = getenv("WASMTIME"), *eng = getenv("VS_CC_WASM_ENGINE");
  if (eng && !strcmp(eng, "native")) return;
  char *a[] = {(char *) (wt && *wt ? wt : "wasmtime"), "run", "-C", "cache=y", "-W", "max-wasm-stack=8388608",
               "--argv0", "clang", (char *) mod, "--version", 0};
  fprintf(stderr, "cc-wasm: compiling the module for wasmtime's cache (once)\n");
  if (!spawn_to(a, "/dev/null")) fprintf(stderr, "cc-wasm: wasmtime warm-up failed (each run compiles instead)\n");
}

/* one fetch into dir at a time; a dead holder's lock is taken. 1: this process has it (fetch_unlock); 2: `have` is there
 * already; 0: neither */
static int fetch_lock(const char *dir, const char *have) {
  char lock[PATH_MAX + 64], pidf[PATH_MAX + 64];
  snprintf(lock, sizeof lock, "%s/.fetch", dir);
  snprintf(pidf, sizeof pidf, "%s/.fetch/pid", dir);
  if (!mkdirs(dir)) { perror(dir); return 0; }
  for (int waited = 0; mkdir(lock, 0777) != 0; waited++) {
    FILE *f = fopen(pidf, "r");
    long hp = 0;
    if (access(have, F_OK) == 0) return 2;
    if (f) { if (fscanf(f, "%ld", &hp) != 1) hp = 0; fclose(f); }
    if (hp > 0 && kill((pid_t) hp, 0) != 0 && errno == ESRCH) { unlink(pidf); rmdir(lock); continue; }
    if (waited == 0) fprintf(stderr, "cc-wasm: waiting for the module fetch (%s)\n", lock);
    if (waited > 1800) { fprintf(stderr, "cc-wasm: fetch lock %s held 30 min\n", lock); return 0; }
    sleep(1);
  }
  { FILE *f = fopen(pidf, "w"); if (f) { fprintf(f, "%ld\n", (long) getpid()); fclose(f); } }
  return 1;
}
static void fetch_unlock(const char *dir) {
  char p[PATH_MAX + 64];
  snprintf(p, sizeof p, "%s/.fetch/pid", dir);
  unlink(p);
  snprintf(p, sizeof p, "%s/.fetch", dir);
  rmdir(p);
}
/* the pinned module into dir (CC_WASM_PIN_MOD, resource/, bin/): 1 when it is there */
static int fetch_module(const char *dir) {
  char mod[PATH_MAX + 64], zst[PATH_MAX + 64], part[PATH_MAX + 64], res[PATH_MAX + 64], tar[PATH_MAX + 64], b[PATH_MAX + 64],
      t[PATH_MAX + 128];
  int ok = 0;
  snprintf(mod, sizeof mod, "%s/" CC_WASM_PIN_MOD, dir);
  switch (fetch_lock(dir, mod)) { case 0: return 0; case 2: return 1; }
  zst[0] = res[0] = tar[0] = part[0] = 0;
  if (access(mod, F_OK) == 0) { ok = 1; goto out; }
  fprintf(stderr, "cc-wasm: first run: fetching clang+lld (" CC_WASM_PIN_MOD " %.12s…) into %s\n", CC_WASM_PIN_SHA256, dir);
  snprintf(zst, sizeof zst, "%s/" CC_WASM_PIN_ZST, dir);
  snprintf(part, sizeof part, "%s/" CC_WASM_PIN_MOD ".part", dir);
  snprintf(res, sizeof res, "%s/" CC_WASM_PIN_RES, dir);
  snprintf(tar, sizeof tar, "%s/resource.tar", dir);
  if (on_path("zstd") || !*CC_WASM_PIN_GZ) {
    if (!get_file(CC_WASM_PIN_ZST, zst) || !sha_is(zst, CC_WASM_PIN_ZST_SHA256)) goto out;
    if (!get_file(CC_WASM_PIN_RES, res) || !sha_is(res, CC_WASM_PIN_RES_SHA256)) goto out;
    { char *a[] = {"zstd", "-d", "-q", "-f", zst, "-o", part, 0}; if (!spawn_wait(a) || !sha_is(part, CC_WASM_PIN_SHA256)) goto out; }
    { char *a[] = {"zstd", "-d", "-q", "-f", res, "-o", tar, 0}; if (!spawn_wait(a)) goto out; }
  } else {   /* no zstd (a stock Mac): the gzip copies */
    if (!get_file(CC_WASM_PIN_GZ, zst) || !sha_is(zst, CC_WASM_PIN_GZ_SHA256)) goto out;
    if (!get_file(CC_WASM_PIN_RES_GZ, res) || !sha_is(res, CC_WASM_PIN_RES_GZ_SHA256)) goto out;
    { char *a[] = {"gzip", "-dc", zst, 0}; if (!spawn_to(a, part) || !sha_is(part, CC_WASM_PIN_SHA256)) goto out; }
    { char *a[] = {"gzip", "-dc", res, 0}; if (!spawn_to(a, tar)) goto out; }
  }
  { char *a[] = {"tar", "-xf", tar, "-C", (char *) dir, 0}; if (!spawn_wait(a)) goto out; }
  snprintf(b, sizeof b, "%s/bin", dir);
  mkdir(b, 0777);
  {
    const char *ls[] = {"ld.lld", "ld64.lld", "lld-link", "wasm-ld"};
    for (int i = 0; i < 4; i++) { snprintf(t, sizeof t, "%s/%s", b, ls[i]); unlink(t); if (symlink("../" CC_WASM_PIN_MOD, t) != 0) { perror(t); goto out; } }
  }
  if (WARM_AFTER_FETCH) warm_wasmtime(part);
  if (rename(part, mod) != 0) { perror(mod); goto out; }
  ok = 1;
  fprintf(stderr, "cc-wasm: " CC_WASM_PIN_MOD " %s in %s\n", CC_WASM_PIN_SHA256, dir);
out:
  unlink(zst); unlink(res); unlink(tar); unlink(part);
  fetch_unlock(dir);
  return ok;
}

int main(int argc, char **argv) {
  const char *host = getenv("VS_CC_WASM_HOST"), *drv = getenv("VS_CC_WASM_DRIVER"), *hc = getenv("VS_CC_WASM_HOST_CACHE");
  const char *self = strrchr(argv[0], '/') ? strrchr(argv[0], '/') + 1 : argv[0];
  const char *ncc = getenv("VS_CC_WASM_NATIVE_CC");
  char **a = calloc((size_t) argc + 8, sizeof *a);
  int n = 0;
  if (getenv("VS_CC_WASM_ACTIVE")) {
    fprintf(stderr, "cc-wasm: refused: a nested launch (VS_CC_WASM_ACTIVE is set) — a CC under the host vs-aot led back"
                    " to this launcher; give the host a native compiler (VS_CC_WASM_NATIVE_CC) or warm the driver first\n");
    return 125;
  }
  if (!a) return 70;
  if (setenv("VS_CC_WASM_ACTIVE", "1", 1) != 0) return 70;
  {
    const char *m = getenv("VS_CC_WASM"), *x = getenv("XDG_CACHE_HOME"), *hm = getenv("HOME");
    char dir[PATH_MAX - 128], mod[PATH_MAX];
    if (!m || !*m) {
      snprintf(dir, sizeof dir, "%s/vs/cc-wasm", x && *x ? x : "");
      if (!(x && *x)) snprintf(dir, sizeof dir, "%s/.cache/vs/cc-wasm", hm && *hm ? hm : "/");
      snprintf(mod, sizeof mod, "%s/" CC_WASM_PIN_MOD, dir);
      if (access(mod, F_OK) != 0) {
        const char *nf = getenv("VS_CC_WASM_NO_FETCH");
        if (nf && *nf && strcmp(nf, "0")) { fprintf(stderr, "cc-wasm: no module at %s (VS_CC_WASM_NO_FETCH)\n", mod); return 69; }
        if (!fetch_module(dir)) { fprintf(stderr, "cc-wasm: the module fetch failed\n"); return 69; }
      }
    }
  }
  if (ncc && *ncc) {
    if (setenv("CC", ncc, 1) != 0) return 70;
  } else
    unsetenv("CC");
#ifdef CC_WASM_SELF_RELATIVE
  /* built by aot/build.c as <tree>/src/engine/aot/out/cc-wasm: the host is vs-aot beside it, the driver
   * <tree>/toolchain/cc-wasm.wasm (no path compiled in) */
  static char sh[PATH_MAX + 16], sd[PATH_MAX + 64];
  {
    char me[PATH_MAX], *sl;
#if defined(__APPLE__)
    char q[PATH_MAX];
    uint32_t qn = sizeof q;
    if (_NSGetExecutablePath(q, &qn) != 0 || !realpath(q, me)) me[0] = 0;
#else
    ssize_t r = readlink("/proc/self/exe", me, sizeof me - 1);
    me[r > 0 ? r : 0] = 0;
#endif
    if ((sl = strrchr(me, '/')) != 0) {
      *sl = 0;
      snprintf(sh, sizeof sh, "%s/vs-aot", me);
      snprintf(sd, sizeof sd, "%s/../../../../toolchain/cc-wasm.wasm", me);
      if (!host || !*host) host = sh;
      if (!drv || !*drv) drv = sd;
    }
  }
#endif
  if (!host || !*host) host = CC_WASM_HOST_DEFAULT;
  if (!drv || !*drv) drv = CC_WASM_DRIVER;
  if (hc && *hc) setenv("VS_AOT_CACHE", hc, 1);
  /* THE DRIVER'S NATIVE OBJECT, ONE BUILD AT A TIME: a build running N compiles through this launcher started N hosts,
   * each finding no object of the driver and building it with N jobs of its own (MEASURED 2026-12-01 09:19 ET, a fresh
   * clone: 16 clang.wasm at once, ~8 GB). So: `<host> --built <driver>`, else under an flock on
   * <cache>/vs/cc-wasm/.driver.lock, `<host> --build <driver>` once; the others wait and find it built. */
  if (!getenv("VS_CC_WASM_NO_WARM")) {
    char *q[] = {(char *) host, "--built", (char *) drv, 0};
    if (!spawn_quiet(q)) {
      const char *x = getenv("XDG_CACHE_HOME"), *hm = getenv("HOME");
      char ld[PATH_MAX - 64], lf[PATH_MAX];
      if (x && *x) snprintf(ld, sizeof ld, "%s/vs/cc-wasm", x); else snprintf(ld, sizeof ld, "%s/.cache/vs/cc-wasm", hm && *hm ? hm : "");
      snprintf(lf, sizeof lf, "%s/.driver.lock", ld);
      int fd = mkdirs(ld) ? open(lf, O_RDWR | O_CREAT, 0644) : -1;
      if (fd >= 0) while (flock(fd, LOCK_EX) != 0 && errno == EINTR) {}
      if (!spawn_quiet(q)) {
        char *b[] = {(char *) host, "--build", (char *) drv, 0};
        fprintf(stderr, "cc-wasm: building the cc-wasm driver's native object (once per toolchain)\n");
        spawn_wait(b);
      }
      if (fd >= 0) close(fd);
    }
  }
  a[n++] = (char *) host;
  a[n++] = "--host";
  a[n++] = "--inherit-env";
  a[n++] = "--dir";
  a[n++] = "/::/";
  a[n++] = (char *) drv;
  a[n++] = (char *) (strcmp(self, "cc-wasm") ? self : "clang");
  for (int i = 1; i < argc; i++) a[n++] = argv[i];
  a[n] = 0;
  execvp(host, a);
  perror("cc-wasm: exec the host vs-aot");
  return 127;
}
