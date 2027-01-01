/*
 * vs-aot — the universal launcher and the native build, in C (docs/chicory-selfhost/STATUS.md, "Native modules";
 * operator 2026-11-23: "One universal launcher with a build system that outputs universal aot. That runs at native
 * speed." and "I don't want any bash or python in our pipeline"). No shell runs anywhere: every child (curl, cc) is spawned with its
 * own argv. The translation of a module to C, and to the interpreter's code, is a function in this program (vs-modc.h).
 *
 *   vs-aot [loader opts] <module.wasm> [args...]
 *                                       run the module as native code, building it first when its object is absent;
 *                                       loader opts (--dir <h>[::<g>], --env K=V, --inherit-env, --host, --term, --plain,
 *                                       --names <file>) go to vs-load
 *   vs-aot --build <module.wasm>        build (or find) the module's native object; print its path
 *   vs-aot --objects <module.wasm>      build (or find) the module's native object; print its objects, one a line in link
 *                                       order (named builds), for a linked program (vs-load.c -DVS_LOAD_LINKED)
 *   vs-aot --built <module.wasm>        the module's native object when it is built already: its path, exit 0; else
 *                                       exit 1, nothing built (the run engine's warm test, vs.main.build/program-argv)
 *   vs-aot --ir <module.wasm>           translate (or find) the module for the interpreter (its register code, cached
 *                                       by content: BUILD-CUTOVER §5b P1); print its path — for vs-interp
 *   vs-aot --modc <module.wasm> <out.c> [--split N] [--names <file>]
 *                                       the module's C at <out.c>, nothing cached (toolchain/modc-seed.vs, the tests)
 *   vs-aot --adapters <sigs> <out.h>    the interpreter's calls of native code, from its signature list (aot/build.c)
 *   vs-aot --cross-pack <pack prebuilt> <out prebuilt>
 *                                       THE CROSS BUILD (a vs-aot compiled with -DVS_AOT_CROSS_DARWIN_AARCH64): a built
 *                                       pack's modules and packed objects, compiled for HOST from the cache's C
 *   vs-aot --law                        the cache law: the toolchain id, the cache directory and the host-recipe
 *                                       directory's name, one a line (a host building into the same cache reads it)
 *   vs-aot --toolchain-id               print the toolchain id
 *   <I>/bin/<app> [args...]             THE INSTALLED APP (Release R5): this executable under another name runs
 *                                       <I>/app/<app>.wasm, sources <I>/toolchain/aot, cache <I>/cache (main)
 *
 * The cache law (PROVIDER-SPEC P2): a module's artifacts live under <cache>/<key>,
 * key = sha256("toolchain:<id>\nmodule:<sha256 of the module>\n"); the toolchain id hashes every input of the C a
 * module becomes except the module — the translator (vs_modc_id), the ABI header (vsmod.h) and the split — so a changed input is a new key, never a stale hit. A module with the link's
 * names file beside it (<stem>.names for <stem>.wasm) is built named (C2, STATUS.md "C2: the incremental
 * native build"): the names file's hash joins the key ("names:<sha256>\n"), and every emitted file is self-contained,
 * so each object is cached by its file's text — <cache>/.objects/<host>.<recipe8>/<sha256 of vsmod.h, the recipe and
 * the text>.o — and a module that shares files with one built before compiles only the files that changed.
 * The recipe is the compiler's output-affecting identity (clang version, host, flags), not the path of cc-wasm-boot
 * (a new clone is a new path) and not the wasm module's own opt level (slim -Os vs -O2 clang.wasm are the same
 * clang 22.1.6 and emit the same objects). A fresh main with the -O2 module was "0 from the object cache" on a Mac
 * that already had the .o files; John 2026-12-01 2:21 PM ET.
 * Tiers, cheapest first:
 *   1. <key>/<host>.<recipe8>/module.so   the native object: exec the loader (vs-load beside this executable) on it
 *   2. <key>/c/BUILD                       the universal C: each .c compiled by this host's cc, VS_AOT_JOBS at once
 *                                          (default the online CPUs), one link, published by rename; the directory is
 *                                          named by the host and a hash of the recipe, so another cc or recipe is
 *                                          another artifact
 *   3. neither                             translate the module (vs-modc.h), into <key>.tmp.<pid>, under the lock <key>.lock,
 *                                          published by one rename; a module the translator refuses is kept at
 *                                          <key>.failed with its log and not translated again unless VS_AOT_RETRY=1;
 *                                          a failure of the machine (a full disk, an input deleted under it) is kept
 *                                          at <key>.tools and the next launch builds again
 * Paths: the spike's aot directory is compiled in (-DVS_AOT_DIR, aot/build sets it; VS_AOT_DIR overrides).
 * cache: $VS_AOT_CACHE, else $XDG_CACHE_HOME/vs/aot, else $HOME/.cache/vs/aot.
 * Env: CC (default cc), VS_AOT_JOBS. POSIX hosts (the loader is: mmap windows, pthreads). Every failure names its step and exits 64+.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <spawn.h>
#include <stdint.h>
#include <stdarg.h>
#include <stdio.h>
#if defined(__APPLE__)
#include <sys/sysctl.h>
#endif
#include <stdlib.h>
#include <signal.h>
#include <string.h>
#include <ctype.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <time.h>
#include <unistd.h>
#if defined(__APPLE__)   /* R8 darwin: struct stat names its times st_*timespec there */
  #define st_mtim st_mtimespec
  #define st_atim st_atimespec
  #define st_ctim st_ctimespec
#endif
#if defined(__APPLE__)
  #include <mach-o/dyld.h>
  #define VS_OS "darwin"
#elif defined(__linux__)
  #define VS_OS "linux"
#elif defined(_WIN32)
  #define VS_OS "windows"   /* win32/vs_platform.h; docs/release/WINDOWS-INVENTORY.md */
#else
  #define VS_OS "unix"
#endif
#if defined(__x86_64__)
  #define VS_ARCH "x86_64"
#elif defined(__aarch64__)
  #define VS_ARCH "aarch64"
#else
  #define VS_ARCH "unknown"
#endif
/* THE TARGET. HOST names what this vs-aot builds for — the cache's host directories, prebuilt/<key>/<HOST>,
 * prebuilt/objects/<HOST> and the link's flags — and is the machine it runs on, except in THE CROSS BUILD: a vs-aot
 * compiled on Linux with -DVS_AOT_CROSS_DARWIN_AARCH64 builds the darwin-aarch64 pack's modules and objects from the C a
 * Linux pack build left in the cache, through a compiler that emits Mach-O (CC: cc-wasm-boot with
 * VS_CC_WASM_TARGET=arm64-apple-macos11, clang.wasm's AArch64 module and SDKROOT; John 2026-12-08: "do mac builds
 * without the mac machine"). TARGET_APPLE chooses the link; __APPLE__ stays what the running system is. */
#if defined(VS_AOT_CROSS_DARWIN_AARCH64)
  #define HOST "darwin-aarch64"
  #define TARGET_APPLE 1
#else
  #define HOST VS_OS "-" VS_ARCH
  #if defined(__APPLE__)
    #define TARGET_APPLE 1
  #else
    #define TARGET_APPLE 0
  #endif
#endif
#ifndef VS_AOT_DIR
  #define VS_AOT_DIR ""   /* none compiled in (a Bazel-built engine, //engine:vs-aot): the sources are this executable's
                               * directory's parent, <aot>/out/vs-aot -> <aot> (aot_dir) */
#endif
#define SPLIT 8               /* how many files a module's C is */
#define ONE_FILE 16384        /* but one for an unnamed module below this many bytes: a definition's record is most often 0.5-3 KB,
                               * and each file is a start of the C compiler. MEASURED 2026-12-25 (4 at a time, a loaded box; the
                               * pack's clang.wasm, then the host's cc): 616 B 1812 -> 767 ms, 385 -> 282; 11 KB 2652 -> 1566,
                               * 2023 -> 1092; at 34 KB one file is the slower */
#ifndef VS_DEFAULT_CC
  #define VS_DEFAULT_CC "cc" /* the host's C compiler when CC is unset (win32/vs_platform.h: mingw-w64's "gcc") */
#endif

extern char **environ;

/* ---- sha256 (FIPS 180-4) ---- */
#include "sha256.h"
#include "vs-modc.h"

/* ---- small helpers ---- */
static void die(int code, const char *step, const char *what) {
  fprintf(stderr, "vs-aot: %s: %s\n", step, what);
  exit(code);
}
static int exists(const char *p) { struct stat st; return stat(p, &st) == 0; }
static void mkdirs(const char *path) {
  char p[4096];
  size_t k;
  snprintf(p, sizeof p, "%s", path);
  for (k = 1; p[k]; k++)
    if (p[k] == '/') { p[k] = 0; mkdir(p, 0755); p[k] = '/'; }
  mkdir(p, 0755);
}
static double now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}
static void note(const char *fmt, ...);   /* stderr, and the terminal when stderr is captured (below) */
static char *xstrdup(const char *s) {
  char *d = strdup(s);
  if (!d) die(71, "memory", "out of memory");
  return d;
}
static void rm_rf(const char *path) { /* the tmp dirs this program made; a link in one is removed, never what it leads to */
  struct stat st;
  DIR *d = lstat(path, &st) == 0 && S_ISDIR(st.st_mode) ? opendir(path) : 0;
  struct dirent *e;
  char p[4600];
  if (!d) { remove(path); return; }
  while ((e = readdir(d)) != 0) {
    if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
    snprintf(p, sizeof p, "%s/%s", path, e->d_name);
    rm_rf(p);
  }
  closedir(d);
  rmdir(path);
}
static int copy_file(const char *from, const char *to) {
  char buf[65536];
  size_t n;
  FILE *a = fopen(from, "rb"), *b;
  if (!a) return 0;
  b = fopen(to, "wb");
  if (!b) { fclose(a); return 0; }
  while ((n = fread(buf, 1, sizeof buf, a)) > 0) fwrite(buf, 1, n, b);
  fclose(a);
  return fclose(b) == 0;
}
static void self_dir(char *out, size_t n, const char *argv0) {
  char p[4096];
  size_t k;
  int ok = 0;
#if defined(__APPLE__)
  char q[4096];
  uint32_t sz = sizeof q;
  ok = _NSGetExecutablePath(q, &sz) == 0 && realpath(q, p) != 0;
#elif defined(__linux__) || defined(_WIN32)   /* Windows: GetModuleFileName, by win32/vs_platform.h */
  ssize_t r = readlink("/proc/self/exe", p, sizeof p - 1);
  if (r > 0) { p[r] = 0; ok = 1; }
#endif
  if (!ok && !(strchr(argv0, '/') && realpath(argv0, p))) snprintf(p, sizeof p, "%s", argv0);
  for (k = strlen(p); k > 0 && p[k - 1] != '/'; k--) ;
  if (k == 0) { snprintf(out, n, "."); return; }
  p[k - 1] = 0;
  snprintf(out, n, "%s", p);
}
static void cache_dir(char *out, size_t n) {
  const char *v = getenv("VS_AOT_CACHE");
  if (v && *v) { snprintf(out, n, "%s", v); return; }
  v = getenv("XDG_CACHE_HOME");
  if (v && *v) { snprintf(out, n, "%s/vs/aot", v); return; }
  v = getenv("HOME");
  if (v && *v) { snprintf(out, n, "%s/.cache/vs/aot", v); return; }
  die(71, "cache", "no VS_AOT_CACHE, XDG_CACHE_HOME or HOME");
}
/* the sources: $VS_AOT_DIR, else the directory compiled in (aot/build.c), else — no directory compiled in, so the
 * outputs carry no checkout path and are cached by content (the Bazel engine targets, bazel/rules_vs/engine) — this
 * executable's directory's parent (SELF_AOT, set by main), else "." (a test that includes this file) */
static char SELF_AOT[4096];
static const char *aot_dir(void) {
  const char *v = getenv("VS_AOT_DIR");
  if (v && *v) return v;
  /* this executable's own directory's parent first: a digest-pinned vs-aot may have been compiled with
   * -DVS_AOT_DIR of the builder's tree, and that path can exist on the builder (a second checkout would
   * then look in the wrong tree). $VS_AOT_DIR still overrides. */
  if (*SELF_AOT) return SELF_AOT;
  if (*VS_AOT_DIR && exists(VS_AOT_DIR)) return VS_AOT_DIR;
  return *VS_AOT_DIR ? VS_AOT_DIR : ".";
}

/* ---- THE DIGEST KEPT: a file's sha256 kept across launches by its stat signature ----
 * <cache>/.sha/<the path, '/' as '%'> holds `<dev>:<ino>:<size>:<mtime-ns> <hex>`; reused while the file's stat is the
 * same (the front's run cache's rule, vs.main build.vs file-sha), written only when the stat held across the read, through
 * a temporary file and a rename. Used where a LAUNCH keys its object (the module, its names, the toolchain id's inputs);
 * the build paths hash as before. MEASURED before (2026-11-25, 4-core box, CP20 tip): `vs --version` warm 0.26 s, of which
 * vs-aot hashed the 5.9 MB front, its names and the toolchain's inputs on every launch (strace: ~0.2 s between vs-aot's
 * open of the front and its exec of vs-load, under strace). */
static int sha_kept(const char *path, char out[65]) {
  struct stat st, st2;
  char cache[4096], kf[8400], esc[4096], sig[128], line[256], tmp[8500];
  size_t i, j = 0;
  if (stat(path, &st) != 0) return sha_file(path, out);
  for (i = 0; path[i] && j + 1 < sizeof esc; i++) esc[j++] = path[i] == '/' ? '%' : path[i];
  esc[j] = 0;
#ifdef _WIN32
  for (i = 0; esc[i]; i++) if (esc[i] == ':') esc[i] = '!';   /* a drive's colon names an NTFS stream */
#endif
  cache_dir(cache, sizeof cache);
  snprintf(kf, sizeof kf, "%s/.sha/%s", cache, esc);
  snprintf(sig, sizeof sig, "%llu:%llu:%llu:%lld%09ld", (unsigned long long) st.st_dev, (unsigned long long) st.st_ino,
           (unsigned long long) st.st_size, (long long) st.st_mtim.tv_sec, (long) st.st_mtim.tv_nsec);
  FILE *f = fopen(kf, "r");
  if (f) {
    size_t sl = strlen(sig);
    int hit = fgets(line, sizeof line, f) && !strncmp(line, sig, sl) && line[sl] == ' ' && strlen(line + sl + 1) >= 64;
    fclose(f);
    if (hit) { memcpy(out, line + sl + 1, 64); out[64] = 0; return 1; }
  }
  if (!sha_file(path, out)) return 0;
  if (stat(path, &st2) == 0 && st2.st_ino == st.st_ino && st2.st_size == st.st_size &&
      st2.st_mtim.tv_sec == st.st_mtim.tv_sec && st2.st_mtim.tv_nsec == st.st_mtim.tv_nsec) {
    char dir[4200];
    snprintf(dir, sizeof dir, "%s/.sha", cache);
    mkdirs(dir);
    snprintf(tmp, sizeof tmp, "%s.%ld", kf, (long) getpid());
    FILE *w = fopen(tmp, "w");
    if (w) {
      int ok = fprintf(w, "%s %s\n", sig, out) > 0;
      if (fclose(w) != 0) ok = 0;
      if (!ok || rename(tmp, kf) != 0) remove(tmp);
    }
  }
  return 1;
}

/* ---- processes, by argv (no shell) ---- */
/* spawn argv[0] (found on PATH), its stdout and stderr appended to `log` (0: inherited) */
static pid_t spawn(char *const argv[], const char *log) {
  posix_spawn_file_actions_t fa;
  pid_t pid;
  int rc;
  posix_spawn_file_actions_init(&fa);
  if (log) {
    posix_spawn_file_actions_addopen(&fa, 1, log, O_WRONLY | O_CREAT | O_APPEND, 0644);
    posix_spawn_file_actions_adddup2(&fa, 1, 2);
  }
  fflush(stdout);
  fflush(stderr);
  rc = posix_spawnp(&pid, argv[0], &fa, 0, argv, environ);
  posix_spawn_file_actions_destroy(&fa);
  return rc == 0 ? pid : -1;
}
/* the signal that ended the last child wait_ok reaped (0: it exited) — a step killed by a signal (the kernel's OOM
 * killer's SIGKILL on a memory-starved machine, a SIGTERM) is not the module's fault and not deterministic */
static int last_signal;
static int wait_ok(pid_t pid) {
  int st;
  last_signal = 0;
  if (pid < 0) return 0;
  while (waitpid(pid, &st, 0) < 0)
    if (errno != EINTR) return 0;
  if (WIFSIGNALED(st)) last_signal = WTERMSIG(st);
  return WIFEXITED(st) && WEXITSTATUS(st) == 0;
}
static int run(char *const argv[], const char *log) {
  return wait_ok(spawn(argv, log));
}
static void logf_(const char *log, const char *fmt, ...) {
  FILE *f = fopen(log, "a");
  va_list ap;
  if (!f) return;
  va_start(ap, fmt);
  vfprintf(f, fmt, ap);
  va_end(ap);
  fclose(f);
}
static int log_has(const char *log, const char *pat) { /* the file at log holds pat */
  FILE *f = fopen(log, "rb");
  size_t m = 0, n = strlen(pat);
  int c, hit = 0;
  if (!f) return 0;
  while (!hit && (c = getc(f)) != EOF) {
    if (c == pat[m]) { if (++m == n) hit = 1; }
    else m = c == pat[0];
  }
  fclose(f);
  return hit;
}

/* A FAILED TRANSLATION IS THE MODULE'S FAULT only when the translator said so. Everything else — a disk that filled, the
 * module's own temporary file deleted under it — ends when the machine changes, so it is never a permanent <key>.failed. */
#define REFUSED "emit-c: not compiled: "
static int module_refused(const char *log) { return log_has(log, REFUSED); }

/* ---- the toolchain id: every input of a module's C except the module ---- */
static void toolchain_id(char out[65]) {
  char hdr[4300], b[65], line[320];
  snprintf(hdr, sizeof hdr, "%s/vsmod.h", aot_dir());
  if (!sha_kept(hdr, b)) die(64, "toolchain: the ABI header", hdr);
  snprintf(line, sizeof line, "modc %s\nvsmod.h %s\nsplit %d from %d\n", vs_modc_id(), b, SPLIT, ONE_FILE);
  sha_str(line, out);
}

/* the emit lock: its pid file, then the directory */
static void unlock(const char *lock) {
  char pidf[4400];
  snprintf(pidf, sizeof pidf, "%s/pid", lock);
  remove(pidf);
  rmdir(lock);
}

/* One build per key: 1 when this launch holds `lock` and `done` (the build's published result) is absent; 0 when `done`
 * exists — another build published it while this one waited. A launch that finds the lock waits for it (200 ms polls)
 * and takes over a lock whose builder is gone (the pid recorded in it no longer runs). Before 2026-11-24 a second launch
 * exited 75 here (reported by vs.main's A/B, which raced two runs of one module). */
static int take_lock(const char *lock, const char *done) {
  for (;;) {
    char pidf[4400];
    snprintf(pidf, sizeof pidf, "%s/pid", lock);
    if (mkdir(lock, 0755) == 0) {
      FILE *pf = fopen(pidf, "w");
      if (pf) { fprintf(pf, "%ld\n", (long) getpid()); fclose(pf); }
      if (exists(done)) { unlock(lock); return 0; }
      return 1;
    }
    if (errno != EEXIST) die(75, "build: lock", lock);
    if (exists(done)) return 0;
    {
      FILE *pf = fopen(pidf, "r");
      long other = 0;
      if (pf) { if (fscanf(pf, "%ld", &other) != 1) other = 0; fclose(pf); }
      if (other > 0 && kill((pid_t) other, 0) != 0 && errno == ESRCH) { unlock(lock); continue; }
    }
    struct timespec ts = {0, 200 * 1000 * 1000};
    nanosleep(&ts, 0);
  }
}

/* ---- THE C TEXT STORE: an emitted file's bytes kept once per text. Every linked program carries its core, so most of
 * a module's C is the text of every other module's: MEASURED (2026-11-24 11:20 AM ET, a private cache after the
 * front's builds and the speed probe, ten modules) 718,371,419 B of C in <key>/c directories, 131,967,923 B of it
 * unique text (7,075 files, 3,828 texts); one test module's C 27-70 MB beside its 11 MB object — a native whole suite
 * (745 files, each its own module) would hold tens of GB. Before the publish each file of the C directory is hard-linked
 * to <cache>/.c-text/<sha256 of its bytes>: a text already stored replaces the file by a link to it (link + rename, so
 * the name never goes missing), a new text is linked into the store. The directory keeps every name and every byte —
 * the compile reads the same files — and its bytes exist once on disk. Best effort: a file whose link fails stays as
 * written. Once a day the texts no module names any more (one link, the store's own) are taken out: before, a module's
 * removal left its C here for good (MEASURED 2026-12-25: 8.7 GB of ~/.cache/vs, most of it linked from nothing). A build
 * that is linking a text just then either has its link already, and keeps the bytes, or misses and keeps its own. ---- */
static void c_text_sweep(const char *store) {
#ifdef _WIN32
  (void) store;   /* its stat counts no links */
#else
  char mark[4400], p[4700];
  struct stat st;
  snprintf(mark, sizeof mark, "%s/.swept", store);
  if (stat(mark, &st) == 0 && time(0) - st.st_mtime < 24 * 3600) return;
  FILE *f = fopen(mark, "w");
  if (f) fclose(f);
  DIR *d = opendir(store);
  struct dirent *e;
  if (!d) return;
  while ((e = readdir(d)) != 0) {
    if (e->d_name[0] == '.') continue;
    snprintf(p, sizeof p, "%s/%s", store, e->d_name);
    if (lstat(p, &st) == 0 && S_ISREG(st.st_mode) && st.st_nlink == 1) remove(p);
  }
  closedir(d);
#endif
}
static void c_text_store(const char *cache, const char *cdir) {
  char store[4300], p[4600], s[4400], t[4700], hex[65];
  DIR *d = opendir(cdir);
  struct dirent *e;
  struct stat st;
  if (!d) return;
  snprintf(store, sizeof store, "%s/.c-text", cache);
  mkdirs(store);
  while ((e = readdir(d)) != 0) {
    if (e->d_name[0] == '.' || !strcmp(e->d_name, "BUILD") || !strcmp(e->d_name, "build.log")) continue;
    snprintf(p, sizeof p, "%s/%s", cdir, e->d_name);
    if (stat(p, &st) != 0 || !S_ISREG(st.st_mode) || !sha_file(p, hex)) continue;
    snprintf(s, sizeof s, "%s/%s", store, hex);
    if (link(p, s) == 0) continue;                  /* a new text: the store now names this file's bytes */
    snprintf(t, sizeof t, "%s.lnk", p);
    remove(t);
    if (link(s, t) == 0 && rename(t, p) != 0) remove(t);   /* a stored text: this name now names the store's bytes */
  }
  closedir(d);
  c_text_sweep(store);
}

/* ---- tier 3: a module -> the universal C ----
 * THE TRANSLATOR IS PART OF THIS PROGRAM: vs_modc (vs-modc.h), written in ValueScript (../emit-c/modc-vs) and carried as
 * the C it writes of itself. Operator, 2026-12-25: "this is VS. It's not Java." No process is started for it, no Java is
 * looked for, and its memory follows the largest function of the module, not the module. */
static void emit_c(const char *wasm, const char *names, const char *cache, const char *keydir, const char *tid) {
  char lock[4300], tmp[4300], cdir[4400], log[4400], out[4500], hdr[4400], hdrcp[4500], build[4500], failed[4300],
       failedlog[4400], wasmhex[65], why[1024];
  double t0 = now_ms();
  mkdirs(cache);
  snprintf(lock, sizeof lock, "%s.lock", keydir);
  snprintf(build, sizeof build, "%s/c/BUILD", keydir);
  if (!take_lock(lock, build)) return;   /* another build published this key's C while this one waited */
  snprintf(tmp, sizeof tmp, "%s.tmp.%ld", keydir, (long) getpid());
  snprintf(cdir, sizeof cdir, "%s/c", tmp);
  rm_rf(tmp);
  mkdirs(cdir);
  snprintf(log, sizeof log, "%s/build.log", cdir);
  snprintf(out, sizeof out, "%s/module.c", cdir);
  struct stat wst;
  int split = !names && stat(wasm, &wst) == 0 && wst.st_size < ONE_FILE ? 1 : SPLIT;
  int rc = vs_modc_file(VS_MODC_C, wasm, names, out, split, why, sizeof why), ok = rc == VS_MODC_OK;
  if (ok) logf_(log, "vs-aot: the C of %s, %.0f ms\n", wasm, now_ms() - t0);
  else logf_(log, "%s%s\nvs-aot: on %s, after %.0f ms\n", rc == VS_MODC_IO ? "vs-aot: " : REFUSED, why, wasm, now_ms() - t0);
  snprintf(hdr, sizeof hdr, "%s/vsmod.h", aot_dir());
  snprintf(hdrcp, sizeof hdrcp, "%s/vsmod.h", cdir);
  if (ok && !copy_file(hdr, hdrcp)) { ok = 0; snprintf(why, sizeof why, "cannot copy %s", hdr); logf_(log, "vs-aot: %s\n", why); }
  if (ok) {
    FILE *f;
    snprintf(build, sizeof build, "%s/BUILD", cdir);
    f = fopen(build, "w");
    sha_kept(wasm, wasmhex);
    if (f) {
      char nhex[65] = "-";
      if (names) sha_kept(names, nhex);
      fprintf(f, "toolchain %s\nmodule %s\nnames %s\nsplit %d\nbuilt in %.0f ms\n", tid, wasmhex, nhex, split, now_ms() - t0);
      fclose(f);
    }
    c_text_store(cache, cdir);
    mkdirs(keydir);
    {
      char final[4400];
      snprintf(final, sizeof final, "%s/c", keydir);
      if (rename(cdir, final) != 0 && !exists(final)) ok = 0; /* the publish: one rename */
    }
    rm_rf(tmp);
    unlock(lock);
    if (ok) { note("vs-aot: emitted the universal C in %.0f ms\n", now_ms() - t0); return; }
    die(72, "build: publish", keydir);
  }
  int refused = module_refused(log);
  snprintf(failed, sizeof failed, "%s.failed", keydir);
  if (!refused) snprintf(failed, sizeof failed, "%s.tools", keydir);
  rm_rf(failed);
  mkdirs(failed);
  snprintf(failedlog, sizeof failedlog, "%s/build.log", failed);
  copy_file(log, failedlog);
  rm_rf(tmp);
  unlock(lock);
  fprintf(stderr, "vs-aot: build failed after %.0f ms: %s; log %s%s\n", now_ms() - t0, why, failedlog,
          refused ? "" : " (the machine's fault, not the module's: the next launch builds it again)");
  exit(72);
}

/* ---- the interpreter's translation (BUILD-CUTOVER §5b P1, R6): a module's register code, cached by content ----
 * key = sha256("translator:<vs_modc_id>\nmodule:<sha256 of the module>\n"); <cache>/ir/<key>.vsi, built under
 * <key>.vsi.lock (take_lock) and published by rename. */
static int cmpstr(const void *a, const void *b) { return strcmp(*(char *const *) a, *(char *const *) b); }
static void ir_object(const char *wasm, char *out, size_t outn) {
  char cache[4096], dir[4200], mhex[65], key[65], line[256], lock[4400], tmp[4400], why[1024];
  double t0 = now_ms();
  if (!sha_kept(wasm, mhex)) die(66, "module", wasm);
  snprintf(line, sizeof line, "translator:%s\nmodule:%s\n", vs_modc_id(), mhex);
  sha_str(line, key);
  cache_dir(cache, sizeof cache);
  snprintf(dir, sizeof dir, "%s/ir", cache);
  snprintf(out, outn, "%s/%s.vsi", dir, key);
  if (exists(out)) return;
  mkdirs(dir);
  snprintf(lock, sizeof lock, "%s.lock", out);
  if (!take_lock(lock, out)) return;
  snprintf(tmp, sizeof tmp, "%s.tmp.%ld", out, (long) getpid());
  if (vs_modc_file(VS_MODC_IR, wasm, 0, tmp, 1, why, sizeof why) != VS_MODC_OK) {
    unlock(lock);
    die(72, "the module is not translated for the interpreter", why);
  }
  if (rename(tmp, out) != 0) { remove(tmp); unlock(lock); die(72, "translator: publish", out); }
  unlock(lock);
  fprintf(stderr, "vs-aot: translated %.12s for the interpreter in %.0f ms\n", mhex, now_ms() - t0);
}

/* ---- tier 2: the universal C -> this host's native object ---- */
#if UINTPTR_MAX > 0xffffffffu
  #define GUARD "-DVS_GUARD" /* vsmod.h: the loader reserves each memory's window, so the guard pages trap */
#else
  #define GUARD "-UVS_GUARD"
#endif
/* THE COMPILER OF A NATIVE REBUILD (John 2026-12-01 4:33 AM ET: "whenever bin/vs rebuilds itself ... it must use the
 * clang.wasm/lld.wasm toolchain by default, not the host cc, on every platform"): $CC when set; else the cc-wasm
 * launcher built beside this executable (aot/build.c: <out>/cc-wasm, toolchain/cc-wasm/cc-wasm.c — clang and lld as
 * wasm, the module fetched by digest on its first run); else the host's cc. The host's cc also: VS_HOST_CC=1 (the
 * opt-out), and under the launcher itself (VS_CC_WASM_ACTIVE: this vs-aot is the launcher's host, building the
 * driver's own native object — the launcher again there was the 2026-12-01 00:37 ET fork bomb). */
static char CC_WASM_LAUNCHER[4300], CC_WASM_BOOT[4300];
/* under the launcher (VS_CC_WASM_ACTIVE) the compiler is cc-wasm-boot beside this executable when it is there —
 * clang.wasm + lld.wasm run straight on wasmtime, no vs-aot and no launcher, so it cannot recurse — else the host's cc
 * (a fresh clone has none: John 2026-12-01 9:06 AM ET, "We're not going to have our users run cc") */
static const char *cc_name(void) {
  const char *cc = getenv("CC"), *o = getenv("VS_HOST_CC");
  if (cc && *cc) return cc;
#ifndef _WIN32
  if (getenv("VS_CC_WASM_ACTIVE")) return CC_WASM_BOOT[0] && access(CC_WASM_BOOT, X_OK) == 0 ? CC_WASM_BOOT : VS_DEFAULT_CC;
#else
  if (getenv("VS_CC_WASM_ACTIVE")) return VS_DEFAULT_CC;
#endif
  if (o && *o && strcmp(o, "0")) return VS_DEFAULT_CC;
#ifndef _WIN32
  /* clang.wasm straight (cc-wasm-boot: the pinned module, precompiled once for this wasmtime) before the launcher, whose
   * every compile also starts the driver's host: the first run's 1,336 front files are 1,336 compiler starts */
  if (CC_WASM_BOOT[0] && access(CC_WASM_BOOT, X_OK) == 0) return CC_WASM_BOOT;
  if (CC_WASM_LAUNCHER[0] && access(CC_WASM_LAUNCHER, X_OK) == 0) return CC_WASM_LAUNCHER;
#endif
  return VS_DEFAULT_CC;
}
/* `vs-aot --cc-ready`: exit 0 when a native build's compiler starts at once — the host's cc, or a clang.wasm that is fetched
 * and precompiled for this wasmtime (cc-wasm-boot --ready). 1: its first use fetches or compiles clang itself, a minute or
 * more that no one who waits for an answer should pay (vs-unit.c). Starts neither. */
static int cc_ready(void) {
  const char *cc = cc_name();
  if (cc != CC_WASM_BOOT && cc != CC_WASM_LAUNCHER) return 1;
  if (!(CC_WASM_BOOT[0] && access(CC_WASM_BOOT, X_OK) == 0)) return 0;
  char *a[] = {CC_WASM_BOOT, "--ready", 0};
  return run(a, "/dev/null");
}
/* the module C's optimization: VS_AOT_OPT (-O0, -O1, -O2, -Os…), default -O2; in the recipe, so each level keeps its own
 * objects and module.so */
static const char *aot_opt(void) {
  const char *o = getenv("VS_AOT_OPT");
  return o && o[0] == '-' && o[1] == 'O' && strlen(o) <= 4 ? o : "-O2";
}
#define COMP_FLAGS_AT(o) (char *) (o), "-fPIC", "-ffunction-sections", "-fdata-sections", "-fvisibility=hidden", GUARD, "-w", "-c"
/* a giant's own level. The emitter puts each function over 40,000 lines of C in a file of its own, <base>.big<k>.c,
 * behind a GCC-only pragma that clang never sees (../emit-c/modc-vs/emit.vs). They are the whole-program functions —
 * _start, vs/boot, vs/restore, the link stub's image adopt and publish, the invoke/d0-d3 dispatchers — so every new
 * program has new ones, twice (plain and .threads), and the object cache, which serves a new program's per-definition
 * files, cannot serve these. MEASURED (this box, 4 cores, 2026-12-04/05 ET, cc-wasm-boot over a default-core program's C):
 * vs/boot 490 s at -O2, 484 s at -O1, 18 s at -O0; invoke/d1 (three at once) 389 s at -O2, 338 s at -O1, 27 s at -O0. The nine
 * giants at -O2 were most of an 18-minute build. So a giant is compiled at -O0; the runtime price is in docs/cohost-in-vs/PLAN.md
 * K6. Only at the default level: an explicit VS_AOT_OPT is every file's level. The level joins the file's object key
 * (obj_key), so the policy is a new object, never a stale hit, and every other file's key is as it was. */
static const char *file_opt(const char *src) {
  const char *b = strrchr(src, '/'), *g;
  size_t n;
  b = b ? b + 1 : src;
  if (getenv("VS_AOT_OPT") || !(g = strstr(b, ".big")) || !(n = strspn(g + 4, "0123456789")) || strcmp(g + 4 + n, ".c"))
    return aot_opt();
  return "-O0";
}
#if TARGET_APPLE
  #define LINK_FLAGS "-shared", "-undefined", "dynamic_lookup" /* vs_* come from the loader */
#elif defined(_WIN32)
/* a PE DLL cannot leave vs_* undefined: the shim forwards them to the loader executable's exports (win32/vsmod_win32_shim.c) */
static char *win32_shim(void) {
  static char p[4200];
  snprintf(p, sizeof p, "%s/win32/vsmod_win32_shim.c", aot_dir());
  return p;
}
/* its exports: vsmod_describe and the shim's binder alone (win32/vsmod.def), as a .so's on Linux */
static char *win32_def(void) {
  static char p[4200];
  snprintf(p, sizeof p, "%s/win32/vsmod.def", aot_dir());
  return p;
}
  #define LINK_FLAGS "-shared", "-Wl,--exclude-all-symbols", win32_shim(), win32_def()
#else
  #define LINK_FLAGS "-shared"
#endif
/* THE PROGRESS THE USER SEES. A build vs-aot runs for the front (src/vs/main/build.vs aot-build) has its stderr
 * captured, so the kernel, core+lib, tool and expression modules compiled with no line on the terminal (John
 * 2026-12-01 12:29 PM ET: "1336 C files … 677 to compile" printed while the object cache grew by ~1,500). So each
 * note goes to stderr as before AND, when stderr is not a terminal, to /dev/tty; on a terminal a running
 * "k/N compiled" line too. VS_AOT_PROGRESS=0: stderr only. */
static FILE *TTY;
static int TTY_INIT, ON_TTY;
static char CUR_MODULE[256];
static void tty_init(void) {
  if (TTY_INIT) return;
  TTY_INIT = 1;
  const char *p = getenv("VS_AOT_PROGRESS");
  if (p && !strcmp(p, "0")) return;
#ifndef _WIN32
  if (isatty(2)) { ON_TTY = 1; return; }
  TTY = fopen("/dev/tty", "w");
  if (TTY) ON_TTY = 1;
#endif
}
static void note(const char *fmt, ...) {
  va_list ap;
  tty_init();
  va_start(ap, fmt); vfprintf(stderr, fmt, ap); va_end(ap);
  if (TTY) { va_start(ap, fmt); vfprintf(TTY, fmt, ap); va_end(ap); fflush(TTY); }
}
static void progress(int done, int total, double t0) {
  static double last;
  double t = now_ms();
  tty_init();
  if (!ON_TTY || (done < total && t - last < 1000)) return;
  last = t;
  FILE *f = TTY ? TTY : stderr;
  fprintf(f, "\rvs-aot: %s: %d/%d compiled (%.0f s)%s", CUR_MODULE, done, total, (t - t0) / 1000, done >= total ? "\n" : "");
  fflush(f);
}

/* a stall is never silent: waitpid wakes every 30 s (SIGALRM, no SA_RESTART); with no compile finished since, the files
 * still running are named; a compile running longer than VS_AOT_STALL_S (default 900; 0 = no limit) is killed and the
 * module build fails with that file named, instead of waiting forever */
#ifndef _WIN32
static void on_alarm(int sig) { (void) sig; }
static void stall_arm(void) {
  static int armed;
  if (!armed) {
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_alarm; /* no SA_RESTART: waitpid returns EINTR */
    sigemptyset(&sa.sa_mask);
    sigaction(SIGALRM, &sa, 0);
    armed = 1;
  }
  alarm(30);
}
static int stall_limit_s(void) {
  const char *e = getenv("VS_AOT_STALL_S");
  return e && *e ? atoi(e) : 900;
}
#endif

/* "clang 22.1.6" (or "gcc 14.2.0", …) from `cc --version`. Not the absolute path of cc (a new clone's
 * cc-wasm-boot is a new path and was a new recipe) and not the full --version line (it contains the clang.wasm
 * *build* path, which differs between the slim and -O2 modules). */
static void cc_version(char out[64]) {
  static char ver[64];
  static int once;
  if (once) { snprintf(out, 64, "%s", ver); return; }
  once = 1;
  snprintf(ver, sizeof ver, "cc");
#ifndef _WIN32
  /* THE MEMO. The recipe hash names the cache path, so the version is needed BEFORE the lookup: every launch of a
   * compiled entry (a cache HIT) started the compiler to ask it. MEASURED 2026-12-07 (M5, wasmtime 45.0.1): that one
   * `cc-wasm-boot --version` was 4.9-5.4 s of a 5.7 s `vs -e` (clang answers in 30 ms; wasmtime's exit then spends
   * the rest unregistering the module's unwind entries with macOS's libunwind — cc-wasm-boot.c cwasm_init). So the
   * answer is kept beside the cache, named by what can change it: the compiler executable (path, inode, size, mtime;
   * a new pin is a new cc-wasm-boot) and a $VS_CC_WASM module. A compiler found on PATH is asked each time. */
  char memo[PATH_MAX + 96];
  memo[0] = 0;
  {
    const char *cc = cc_name(), *m = getenv("VS_CC_WASM");
    struct stat cs, ms;
    if (strchr(cc, '/') && stat(cc, &cs) == 0) {
      char key[PATH_MAX * 2 + 256], hex[65], cache[PATH_MAX];
      FILE *f;
      memset(&ms, 0, sizeof ms);
      if (m && *m && stat(m, &ms) != 0) memset(&ms, 0, sizeof ms);
      snprintf(key, sizeof key, "%s\n%llx-%llx-%llx\n%s\n%llx-%llx\n", cc, (unsigned long long) cs.st_ino,
               (unsigned long long) cs.st_size, (unsigned long long) cs.st_mtime, m ? m : "",
               (unsigned long long) ms.st_size, (unsigned long long) ms.st_mtime);
      sha_str(key, hex);
      cache_dir(cache, sizeof cache);
      snprintf(memo, sizeof memo, "%s/ccver.%.16s", cache, hex);
      if ((f = fopen(memo, "r")) != 0) {
        char l[64];
        if (fgets(l, sizeof l, f)) {
          l[strcspn(l, "\n")] = 0;
          if (*l) { snprintf(ver, sizeof ver, "%s", l); fclose(f); goto done; }
        }
        fclose(f);
      }
    }
  }
  {
    int p[2];
    pid_t pid;
    const char *cc = cc_name();
    if (pipe(p) != 0) goto done;
    pid = fork();
    if (pid < 0) { close(p[0]); close(p[1]); goto done; }
    if (pid == 0) {
      dup2(p[1], 1); dup2(p[1], 2);
      close(p[0]); close(p[1]);
      if (strchr(cc, '/')) execl(cc, cc, "--version", (char *) 0);
      else execlp(cc, cc, "--version", (char *) 0);
      _exit(127);
    }
    close(p[1]);
    /* THE WHOLE OUTPUT IS READ, to its end. One read of 511 bytes and a close killed a cc-wasm-boot that was still
     * fetching its module: its next message hit the closed pipe (SIGPIPE) before the rename, so the module was never
     * kept and EVERY launch fetched the 20 MB again (MEASURED 2026-12-01, a fresh linux-x86_64 clone with no
     * wasmtime: ~2.6 s of each 2.9 s `vs -e`; strace showed curl, zstd, tar, then "killed by SIGPIPE"). The version
     * is looked for in all of it, not in a first line that may be the fetch's own message. */
    char buf[8192];
    ssize_t n = 0, r;
    for (;;) {
      char sink[4096];
      int full = (size_t) n >= sizeof buf - 1;
      r = full ? read(p[0], sink, sizeof sink) : read(p[0], buf + n, sizeof buf - 1 - (size_t) n);
      if (r > 0) { if (!full) n += r; continue; }
      if (r < 0 && errno == EINTR) continue;
      break;
    }
    close(p[0]);
    int st;
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    if (n > 0) {
      buf[n] = 0;
      const char *kind = 0, *s = strstr(buf, "clang version ");
      if (s) { kind = "clang"; s += 14; }
      else if ((s = strstr(buf, "gcc version ")) != 0) { kind = "gcc"; s += 12; }
      if (kind && s) {
        char v[32];
        int i = 0;
        while (s[i] && (isdigit((unsigned char) s[i]) || s[i] == '.') && i < 31) { v[i] = s[i]; i++; }
        v[i] = 0;
        if (i) {
          snprintf(ver, sizeof ver, "%s %s", kind, v);
          if (memo[0]) { /* kept only when the compiler answered with a version; written whole, then renamed */
            char tmp[PATH_MAX + 128], cache[PATH_MAX];
            FILE *f;
            cache_dir(cache, sizeof cache);
            mkdirs(cache);
            snprintf(tmp, sizeof tmp, "%s.%ld", memo, (long) getpid());
            if ((f = fopen(tmp, "w")) != 0) {
              int ok = fprintf(f, "%s\n", ver) > 0;
              ok = fclose(f) == 0 && ok;
              if (!ok || rename(tmp, memo) != 0) remove(tmp);
            }
          }
        }
      }
    }
  }
done:
#endif
  snprintf(out, 64, "%s", ver);
}

static void recipe_hash(char out[65]) {
  char line[1024], ver[64];
  cc_version(ver);
  snprintf(line, sizeof line, "cc %s\nhost " HOST "\ncompile %s -fPIC -ffunction-sections -fdata-sections -fvisibility=hidden %s -w -c\nlink %s -lm\n", ver, aot_opt(), GUARD,
#if TARGET_APPLE
           "-shared -undefined dynamic_lookup"
#elif defined(_WIN32)
           "-shared -Wl,--exclude-all-symbols win32/vsmod_win32_shim.c win32/vsmod.def"
#else
           "-shared"
#endif
  );
  sha_str(line, out);
}
static int jobs_default(void) {
  const char *v = getenv("VS_AOT_JOBS");
  long n = v && *v ? strtol(v, 0, 10) : 0;
  if (n > 0) return (int) n;
  n = sysconf(_SC_NPROCESSORS_ONLN);
  if (n < 1) n = 1;
  /* the wasm compiler's memory: JIT-cached it took ~0.5 GB a compile (MEASURED 2026-12-01: 8 at once on a busy 16 GB box
   * drew the OOM killer at 06:11 and 06:14 ET); precompiled (cc-wasm-boot's .cwasm, mapped and shared) 81 MB for a
   * typical front file, 170 MB for the largest. So: every core, but no more than one per 384 MB available (Linux:
   * MemAvailable; macOS: half of hw.memsize) — the first run's 1,336-file front took 611 s at a fixed 4 */
  {
    const char *c = cc_name(), *b = strrchr(c, '/');
    b = b ? b + 1 : c;
    if (!strcmp(b, "cc-wasm") || !strcmp(b, "cc-wasm-boot")) {
      long mb = 0;
#if defined(__APPLE__)
      { int64_t m = 0; size_t L = sizeof m; if (sysctlbyname("hw.memsize", &m, &L, 0, 0) == 0) mb = (long) (m >> 21); }
#else
      FILE *mi = fopen("/proc/meminfo", "r");
      if (mi) { char l[256]; long kb; while (fgets(l, sizeof l, mi)) if (sscanf(l, "MemAvailable: %ld kB", &kb) == 1) { mb = kb >> 10; break; } fclose(mi); }
#endif
      if (mb > 0) { long m = mb / 384; if (m < 1) m = 1; if (n > m) n = m; }
      else if (n > 4) n = 4;
    }
  }
  return (int) n;
}
static char **list_c(const char *dir, int *count) {
  char **v = 0;
  int n = 0, cap = 0;
  DIR *d = opendir(dir);
  struct dirent *e;
  if (!d) die(73, "compile: list", dir);
  while ((e = readdir(d)) != 0) {
    size_t len = strlen(e->d_name);
    if (len < 3 || strcmp(e->d_name + len - 2, ".c") != 0) continue;
    if (n == cap) { cap = cap ? 2 * cap : 16; v = realloc(v, cap * sizeof *v); if (!v) die(71, "memory", dir); }
    v[n++] = xstrdup(e->d_name);
  }
  closedir(d);
  if (n) qsort(v, n, sizeof *v, cmpstr); /* the link order, independent of readdir's */
  *count = n;
  return v;
}
/* the object cache's key of one self-contained file: sha256 of the ABI header it includes, the recipe and its text;
 * a giant compiled at its own level (file_opt) adds that level */
static int obj_key(const char *src, const char *hhex, const char *rhex, char out[65]) {
  const char *o = file_opt(src);
  FILE *f = fopen(src, "rb");
  unsigned char buf[65536];
  size_t k;
  char head[300];
  sha256 s;
  if (!f) return 0;
  sha_init(&s);
  if (strcmp(o, aot_opt())) snprintf(head, sizeof head, "vsmod.h:%s\nrecipe:%s\nopt:%s\n", hhex, rhex, o);
  else snprintf(head, sizeof head, "vsmod.h:%s\nrecipe:%s\n", hhex, rhex);
  sha_update(&s, head, strlen(head));
  while ((k = fread(buf, 1, sizeof buf, f)) > 0) sha_update(&s, buf, k);
  fclose(f);
  sha_hex(&s, out);
  return 1;
}

/* how many compiles the kernel killed so far, by the log: cc's driver reports a killed cc1 (the OOM killer's
 * SIGKILL) as "Killed signal terminated program" and exits 1, so the exit status alone cannot tell it from an error */
static int log_kills(const char *log) {
  static const char pat[] = "Killed signal terminated program";
  FILE *f = fopen(log, "rb");
  int n = 0, c;
  size_t m = 0;
  if (!f) return 0;
  while ((c = getc(f)) != EOF) {
    if (c == pat[m]) { if (++m == sizeof pat - 1) { n++; m = 0; } }
    else m = c == pat[0];
  }
  fclose(f);
  return n;
}

/* objcache: each file's object is looked up in, and published to, <cache>/.objects/<host>.<recipe8>. A named build's
 * files are self-contained, so a file's object is keyed by vsmod.h, the recipe and its text, and so is an unnamed build's one
 * file (ONE_FILE). An unnamed build's several all include the module's own module.h, so its hash joins the key
 * (header_hash): MEASURED before (2026-11-28, CP33e's
 * session image valuescript-dev.wasm, 211 MB of C in 11 files, ~6 min of cc on this 4-core box) the unnamed build
 * compiled into its scratch directory alone, so a build stopped part way kept nothing and every later one began again. */
static int header_hash(const char *cdir, char hhex[65]) {
  char h[4600], mhex[65], both[200];
  snprintf(h, sizeof h, "%s/vsmod.h", cdir);
  if (!sha_file(h, hhex)) return 0;
  snprintf(h, sizeof h, "%s/module.h", cdir);
  if (!exists(h)) return 1;
  if (!sha_file(h, mhex)) return 0;
  snprintf(both, sizeof both, "vsmod.h:%s\nmodule.h:%s\n", hhex, mhex);
  sha_str(both, hhex);
  return 1;
}
static void compile_native(const char *cdir, const char *hostdir, const char *obj, const char *objcache) {
  char tmpdir[4600], tmpobj[4600], log[4700], hhex[65], rhex[65];
  char **srcs, **objs, **fin;
  int n, jobs, bad = -1, next = 0, running = 0, hits = 0, again = 0, kills = 0;
  double t0 = now_ms(), t1;
  pid_t *pid;
  char *retried; /* 1: killed, to compile again alone; 2: compiled again */
  double *tstart, lastdone;
  srcs = list_c(cdir, &n);
  if (n == 0) die(73, "compile: no C files in", cdir);
  mkdirs(hostdir);
  snprintf(tmpdir, sizeof tmpdir, "%s/build.%ld", hostdir, (long) getpid());
  rm_rf(tmpdir);
  mkdirs(tmpdir);
  snprintf(log, sizeof log, "%s/cc.log", tmpdir);
  objs = calloc(n, sizeof *objs);
  fin = calloc(n, sizeof *fin);
  pid = calloc(n, sizeof *pid);
  retried = calloc(n, 1);
  tstart = calloc(n, sizeof *tstart);
  lastdone = now_ms();
  if (!objs || !fin || !pid || !retried || !tstart) die(71, "memory", "out of memory");
  if (objcache) {
    if (!header_hash(cdir, hhex)) die(73, "compile: the headers in", cdir);
    recipe_hash(rhex);
    mkdirs(objcache);
  }
  snprintf(tmpobj, sizeof tmpobj, "%s/module.tmp%ld.so", hostdir, (long) getpid());
  jobs = jobs_default();
  if (jobs > n) jobs = n;
  int ndone = 0;
  if (objcache) { /* the cached objects: a hit is linked from the cache; a miss compiles to <key>.o.tmp.<pid> */
    for (int i = 0; i < n; i++) {
      char src[4600], key[65];
      size_t m = strlen(objcache) + 90;
      snprintf(src, sizeof src, "%s/%s", cdir, srcs[i]);
      if (!obj_key(src, hhex, rhex, key)) die(73, "compile: read", src);
      fin[i] = malloc(m);
      if (!fin[i]) die(71, "memory", "out of memory");
      snprintf(fin[i], m, "%s/%s.o", objcache, key);
      if (exists(fin[i])) { objs[i] = xstrdup(fin[i]); hits++; }
    }
  }
  /* THE PACK'S OBJECTS (John 2026-12-07 7:53 AM ET: "It needs to stop putting entire system compiles on to end users like
   * that. That's a regression."). A form's program is the whole system linked with the form (a -e entry's two modules:
   * 528 and 1012 C files, MEASURED 2026-12-07 on the box at 4c3a4ad633; fib 25 and fib 27 share 527/528 and 1011/1012), so
   * a user's first per-form build compiled every file of vs.core, the analyzer and the rest. The pack ships those files'
   * objects under prebuilt/objects/<host>/, keyed by the text and the compile flags but not the compiler (its module.so
   * files are host-cc builds already used by every recipe), and a miss here is looked up there. */
  int packed = 0;
  char *ours = calloc((size_t) n + 1, 1);   /* an object of the install itself: linked from where it lies, never removed */
  if (!ours) die(71, "memory", "out of memory");
  if (objcache) {
    char pdir[4400], prhex[65], pline[300];
    snprintf(pdir, sizeof pdir, "%s/prebuilt/objects/" HOST, aot_dir());
    snprintf(pline, sizeof pline, "pack-objects-v1 %s %s", aot_opt(), GUARD);
    sha_str(pline, prhex);
    if (exists(pdir))
      for (int i = 0; i < n; i++) {
        char src[4600], key[65], po[4600];
        if (objs[i]) continue;
        snprintf(src, sizeof src, "%s/%s", cdir, srcs[i]);
        if (!obj_key(src, hhex, prhex, key)) continue;
        snprintf(po, sizeof po, "%s/%s.o", pdir, key);
        if (exists(po)) { objs[i] = xstrdup(po); ours[i] = 1; hits++; packed++; }
      }
  }
  note("vs-aot: %s: %d C files for " HOST ": %d from the object cache (%d from the pack), %d to compile, %d at a time\n",
       CUR_MODULE, n, hits, packed, n - hits, jobs);
  /* VS_AOT_MAX_COMPILE: a cap on the files one build may compile (the -e tier-up sets it): a form's own files compile;
   * a build that would compile more is a system compile, refused before any compiler starts (exit 69) */
  {
    const char *mc = getenv("VS_AOT_MAX_COMPILE");
    long cap = mc && *mc ? strtol(mc, 0, 10) : 0;
    if (cap > 0 && n - hits > cap) {
      fprintf(stderr, "vs-aot: VS_AOT_MAX_COMPILE: %s needs %d C files compiled (cap %ld): a system compile; refusing\n",
              CUR_MODULE, n - hits, cap);
      rm_rf(tmpdir);
      exit(69);
    }
  }
  /* the largest files are listed first by the emitter's names (big*, then the main file, then the parts): start them
   * first so the longest compile is not the last to begin */
  for (;;) {
    if (again > 0 && running == 0 && bad < 0) { /* a compile the kernel killed: alone, once */
      char src[4600], inc[4500];
      int k = 0;
      while (retried[k] != 1) k++;
      retried[k] = 2;
      again--;
      snprintf(src, sizeof src, "%s/%s", cdir, srcs[k]);
      snprintf(inc, sizeof inc, "-I%s", cdir);
      char *argv[] = {(char *) cc_name(), COMP_FLAGS_AT(file_opt(src)), inc, src, "-o", objs[k], 0};
      fprintf(stderr, "vs-aot: %s was killed by a signal; compiling it again alone, then %d at a time\n", srcs[k], jobs);
      pid[k] = spawn(argv, log);
      tstart[k] = now_ms();
      if (pid[k] < 0) { bad = k; break; }
      running++;
    }
    while (bad < 0 && again == 0 && next < n && running < jobs) {
      char src[4600], inc[4500];
      size_t len = strlen(srcs[next]) - 2;
      size_t m = (fin[next] ? strlen(fin[next]) : strlen(tmpdir) + len) + 32;
      if (objs[next]) { next++; continue; } /* from the object cache */
      objs[next] = malloc(m);
      if (!objs[next]) die(71, "memory", "out of memory");
      if (fin[next]) snprintf(objs[next], m, "%s.tmp.%ld", fin[next], (long) getpid());
      else snprintf(objs[next], m, "%s/%.*s.o", tmpdir, (int) len, srcs[next]);
      snprintf(src, sizeof src, "%s/%s", cdir, srcs[next]);
      snprintf(inc, sizeof inc, "-I%s", cdir);
      char *argv[] = {(char *) cc_name(), COMP_FLAGS_AT(file_opt(src)), inc, src, "-o", objs[next], 0};
      pid[next] = spawn(argv, log);
      tstart[next] = now_ms();
      if (pid[next] < 0) { bad = next; break; }
      next++;
      running++;
    }
    if (running == 0) break;
    int st;
#ifndef _WIN32
    stall_arm();
#endif
    pid_t p = waitpid(-1, &st, 0);
#ifndef _WIN32
    alarm(0);
    if (p < 0 && errno == EINTR) {
      double t = now_ms();
      int lim = stall_limit_s();
      if (t - lastdone >= 25000)
        for (int k = 0; k < next; k++)
          if (pid[k] > 0) {
            double s = (t - tstart[k]) / 1000;
            if (lim > 0 && s >= lim) {
              note("vs-aot: %s: %s has been compiling for %.0f s (limit VS_AOT_STALL_S=%d); stopping it: this module build "
                   "fails, see %s\n", CUR_MODULE, srcs[k], s, lim, log);
              kill(pid[k], SIGTERM); /* cc-wasm-boot passes it to wasmtime */
              if (bad < 0) bad = k;
            } else
              note("vs-aot: %s: still compiling %s (%.0f s; %d/%d done)\n", CUR_MODULE, srcs[k], s, ndone, n - hits);
          }
      continue;
    }
#endif
    if (p < 0) { if (errno == EINTR) continue; break; }
    lastdone = now_ms();
    for (int k = 0; k < next; k++)
      if (pid[k] == p) {
        pid[k] = 0;
        running--;
        if (WIFEXITED(st) && WEXITSTATUS(st) == 0) progress(++ndone, n - hits, t0);
        int killed = WIFSIGNALED(st);
        if (!killed && !(WIFEXITED(st) && WEXITSTATUS(st) == 0)) { killed = log_kills(log) > kills; kills += killed; } /* each kill line credits one failure */
        if (killed && !retried[k] && bad < 0) { retried[k] = 1; again++; jobs = jobs > 2 ? jobs / 2 : 1; }
        else if (!(WIFEXITED(st) && WEXITSTATUS(st) == 0)) { if (bad < 0) bad = k; }
        else if (fin[k]) { /* publish into the object cache, then link from it */
          if (rename(objs[k], fin[k]) != 0 && !exists(fin[k]) && bad < 0) bad = k;
          free(objs[k]);
          objs[k] = xstrdup(fin[k]);
        }
        break;
      }
  }
  t1 = now_ms();
  char rsp[4700];
  snprintf(rsp, sizeof rsp, "%s/objects.rsp", tmpdir);
  if (bad < 0) {
    char **argv = calloc((size_t) n + 8, sizeof *argv);
    int a = 0;
    if (!argv) die(71, "memory", "out of memory");
    argv[a++] = (char *) cc_name();
    { char *lf[] = {LINK_FLAGS}; for (size_t k = 0; k < sizeof lf / sizeof *lf; k++) argv[a++] = lf[k]; }
    /* r8-native-snap: hot-first layout (lld --symbol-ordering-file, Apple ld64 -order_file) */
    {
      const char *ord = getenv("VS_AOT_ORDER_FILE");
      static char ordflag[4300];
      if (ord && ord[0] && exists(ord)) {
#if TARGET_APPLE
        snprintf(ordflag, sizeof ordflag, "-Wl,-order_file,%s", ord);
#else
        snprintf(ordflag, sizeof ordflag, "-Wl,--symbol-ordering-file,%s", ord);
#endif
        argv[a++] = ordflag;
      }
    }
    argv[a++] = "-o";
    argv[a++] = tmpobj;
    /* A command line has a limit: CreateProcess's is 32767 chars (1319 object paths are ~160 KB), macOS's 1 MB with the
     * environment (a program over eve has 8,207 objects, 1.05 MB and more of names). Names over the bound go to the compiler
     * in a response file, which gcc and clang read alike. */
#ifdef _WIN32
    const size_t bound = 0;
#else
    const size_t bound = (size_t) 1 << 19;
#endif
    char rspa[4710];
    size_t names = 0;
    for (int i = 0; i < n; i++) names += strlen(objs[i]) + 1;
    if (names > bound) {
      FILE *rf = fopen(rsp, "wb");
      if (!rf) die(73, "link: the response file", rsp);
      for (int i = 0; i < n; i++) {
        fputc('"', rf);
        for (const char *c = objs[i]; *c; c++) { if (*c == '\\' || *c == '"') fputc('\\', rf); fputc(*c, rf); }
        fputs("\"\n", rf);
      }
      if (fclose(rf) != 0) die(73, "link: the response file", rsp);
      snprintf(rspa, sizeof rspa, "@%s", rsp);
      argv[a++] = rspa;
    } else
      for (int i = 0; i < n; i++) argv[a++] = objs[i];
    argv[a++] = "-lm";
    argv[a] = 0;
    if (!run(argv, log)) bad = n;
    free(argv);
  }
  if (bad >= 0) {
    fprintf(stderr, "vs-aot: %s failed (%s); log %s\n", bad < n ? "compile" : "link", bad < n ? srcs[bad] : tmpobj, log);
    for (int i = 0; i < n; i++) if (fin[i] && objs[i] && !ours[i] && strcmp(objs[i], fin[i])) remove(objs[i]); /* a .tmp left */
    remove(tmpobj);
    exit(73);
  }
  if (rename(tmpobj, obj) != 0 && !exists(obj)) die(73, "link: publish", obj);
  for (int i = 0; i < n; i++) { if (objs[i] && !fin[i]) remove(objs[i]); free(srcs[i]); free(objs[i]); free(fin[i]); }
  remove(log);
  remove(rsp);
  rmdir(tmpdir);
  free(srcs); free(objs); free(fin); free(ours); free(pid); free(retried); free(tstart);
  note("vs-aot: %s: compiled in %.0f ms, linked in %.0f ms\n", CUR_MODULE, t1 - t0, now_ms() - t1);
}

/* ---- the native object of a module: tiers 3 and 2 as needed; its path in `obj`. With `build` 0 nothing is built:
 * the answer is whether tier 1 stands (1) or not (0) — `--built`, the run engine's question (vs.main.build) ---- */
/* ---- content-keyed prebuilt object store (VS_AOT_STORE: comma/semicolon-separated dirs or http(s):// URLs, plus
 * <aot>/prebuilt if present): fetches <store>/<key>/<HOST>.<recipe8>/module.so, then <store>/<key>/<HOST>/module.so
 * (a digest-pinned official prebuilt, no cc recipe) into `obj` before building ---- */
static int fetch_one_store(const char *store, const char *rel, const char *hostdir, const char *obj) {
  char base[4096], part[4600];
  size_t len = strlen(store);
  if (!len || len >= sizeof base) return 0;
  memcpy(base, store, len + 1);
  while (len > 1 && base[len - 1] == '/') base[--len] = 0;
  snprintf(part, sizeof part, "%s.part.%ld", obj, (long) getpid());
  if (!strncmp(base, "http://", 7) || !strncmp(base, "https://", 8)) {
    char url[4600], log[4600];
    mkdirs(hostdir);
    snprintf(url, sizeof url, "%s/%s", base, rel);
    snprintf(log, sizeof log, "%s/fetch.log", hostdir);
    char *argv[] = {"curl", "-fsSL", "-o", part, url, 0};
    if (run(argv, log) && exists(part)) {
      chmod(part, 0755);
      if (rename(part, obj) == 0 || exists(obj)) { remove(part); remove(log); return 1; }
    }
    remove(part);
    return 0;
  } else {
    char src[4600];
    snprintf(src, sizeof src, "%s/%s", base, rel);
    if (!strcmp(src, obj) || !exists(src)) return 0;
    mkdirs(hostdir);
    if (copy_file(src, part)) {
      chmod(part, 0755);
      if (rename(part, obj) == 0 || exists(obj)) { remove(part); return 1; }
    }
    remove(part);
    return 0;
  }
}
/* <store>/<rel> into dst (its directory dir), from each VS_AOT_STORE item, then <aot>/prebuilt */
static int fetch_from_store_rel(const char *rel, const char *hostdir, const char *obj) {
  const char *env = getenv("VS_AOT_STORE");
  char prebuilt[4300];
  if (env && *env) {
    const char *p = env;
    while (*p) {
      while (*p == ',' || *p == ';' || *p == ' ' || *p == '\t') p++;
      if (!*p) break;
      const char *q = p;
      while (*q && *q != ',' && *q != ';' && *q != ' ' && *q != '\t') {
        if (*q == ':' && !(q[1] == '/' && q[2] == '/')) break;
        q++;
      }
      if (q > p && (size_t) (q - p) < 4096) {
        char item[4096];
        memcpy(item, p, (size_t) (q - p));
        item[q - p] = 0;
        if (fetch_one_store(item, rel, hostdir, obj)) return 1;
      }
      p = (*q == ':' || *q == ',' || *q == ';' || *q == ' ' || *q == '\t') ? q + 1 : q;
    }
  }
  snprintf(prebuilt, sizeof prebuilt, "%s/prebuilt", aot_dir());
  if (exists(prebuilt) && fetch_one_store(prebuilt, rel, hostdir, obj)) return 1;
  return 0;
}
static int fetch_from_store(const char *key, const char *rhex, const char *hostdir, const char *obj) {
  char rel[200];
  snprintf(rel, sizeof rel, "%s/" HOST ".%.8s/module.so", key, rhex);
  if (fetch_from_store_rel(rel, hostdir, obj)) return 1;
  /* official per-host prebuilts (toolchain/engine-prebuilt): keyed by module content and HOST only, so a fresh
   * clone with no cc and no matching recipe still finds the object */
  snprintf(rel, sizeof rel, "%s/" HOST "/module.so", key);
  return fetch_from_store_rel(rel, hostdir, obj);
}
/* THE PLAN (Q7, native first when the build is cheap): what a --build of the module would compile, nothing compiled —
 * "<to compile> <files>" on stdout, the files the object cache lacks and all of them, keyed as compile_native keys them
 * (an unnamed build's module.h joins the key). The front (src/vs/main/build.vs native-cheap?) runs the program native
 * first when few files are left to compile, else on the interpreter tier. */
static void plan_print(const char *cdir, const char *objcache) {
  char hhex[65], rhex[65];
  char **srcs;
  int n, miss = 0;
  if (!header_hash(cdir, hhex)) die(73, "plan: the headers in", cdir);
  recipe_hash(rhex);
  srcs = list_c(cdir, &n);
  for (int i = 0; i < n; i++) {
    char src[4800], key[65], o[4400];
    snprintf(src, sizeof src, "%s/%s", cdir, srcs[i]);
    if (!obj_key(src, hhex, rhex, key)) die(73, "plan: read", src);
    snprintf(o, sizeof o, "%s/%s.o", objcache, key);
    if (!exists(o)) miss++;
  }
  printf("%d %d\n", miss, n);
}
/* build: 0 the object only when it is there, 1 built (or fetched) when it is not, 2 the plan (plan_print: the module's
 * C emitted as --build emits it, then counted against the object cache; nothing compiled) — 2 returns 2 once it has
 * printed the plan, 1 when the object is there already */
/* THE MODULE'S KEY, one definition (native_object, keep_c): the module's content and the toolchain id, and the link's
 * names file beside the module when there is one (names[] holds its path then). Its result: 1 named, 0 not. */
static int module_key(const char *wasm, char names[4200], char mhex[65], char tid[65], char key[65]) {
  char line[512], nhex[65];
  size_t wl = strlen(wasm);
  int named = 0;
  if (!sha_kept(wasm, mhex)) die(66, "module", wasm);
  { const char *b = strrchr(wasm, '/'); snprintf(CUR_MODULE, sizeof CUR_MODULE, "%s", b ? b + 1 : wasm); }
  if (wl > 5 && wl < 4200 && !strcmp(wasm + wl - 5, ".wasm")) { /* the link's names file beside the module */
    snprintf(names, 4200, "%.*s.names", (int) (wl - 5), wasm);
    named = exists(names) && sha_kept(names, nhex);
  }
  toolchain_id(tid);
  if (named) snprintf(line, sizeof line, "toolchain:%s\nmodule:%s\nnames:%s\n", tid, mhex, nhex);
  else snprintf(line, sizeof line, "toolchain:%s\nmodule:%s\n", tid, mhex);
  sha_str(line, key);
  return named;
}
/* THE PACK KEEPS EVERY MODULE'S C (VS_AOT_KEEP_C=1 on `--build`: toolchain/engine-prebuilt/build-and-pack.sh install_obj).
 * The cross build (--cross-pack) compiles each module of a pack from the universal C under <cache>/<key>/c,
 * and emits nothing itself. A --build that answers with an object it did not compile — an in-place prebuilt, the
 * cache's own object, an older pack's through the store — left no C there: MEASURED 2026-12-13, the darwin-aarch64
 * cross-pack of main 3298335813's Linux pack died "cross-pack: no cached C for the pack's module <key>" on 15 of 36
 * modules (test/cross-pack-c.c). With VS_AOT_KEEP_C=1, --build emits the C of a module whose key lacks it (the emit a
 * new module's build runs, under its lock; nothing is compiled). A run, and a --build without it (vs-install, the
 * gate), emits nothing: a reused object stays free. */
static int keep_c_asked(void) {
  const char *v = getenv("VS_AOT_KEEP_C");
  return v && *v && strcmp(v, "0") != 0;
}
static void keep_c(const char *wasm) {
  char names[4200], mhex[65], tid[65], key[65], cache[4096], keydir[4200], built[4400];
  int named = module_key(wasm, names, mhex, tid, key);
  cache_dir(cache, sizeof cache);
  snprintf(keydir, sizeof keydir, "%s/%s", cache, key);
  snprintf(built, sizeof built, "%s/c/BUILD", keydir);
  if (exists(built)) return;
  note("vs-aot: emitting module %s %.12s (key %.12s): its object was reused, and the pack keeps its C (VS_AOT_KEEP_C)\n",
       CUR_MODULE, mhex, key);
  emit_c(wasm, named ? names : 0, cache, keydir, tid);
}
static int native_object(const char *wasm, char *obj, size_t objn, int build) {
  char cache[4096], keydir[4200], built[4400], hostdir[4300], mhex[65], key[65], rhex[65], tid[65],
       names[4200], objcache[4300];
  int named = module_key(wasm, names, mhex, tid, key);
  /* THE OFFICIAL PREBUILT, WHERE IT LIES: <aot>/prebuilt/<key>/<HOST>/module.so (toolchain/engine-prebuilt) is keyed
   * by the module's content and the host alone, so it answers before the recipe is asked for — no `cc --version`
   * (cc-wasm-boot: a clang.wasm fetch, then wasmtime) and no copy into the cache. MEASURED 2026-12-01, a fresh
   * linux-x86_64 clone: the first `vs -e` copied the evaluator's 32.6 MB object and every call paid the recipe.
   * VS_AOT_PREBUILT_IN_PLACE=0 keeps the old order (a cc's own object, or a copy under <key>/<HOST>.<recipe8>/). */
  {
    const char *inp = getenv("VS_AOT_PREBUILT_IN_PLACE");
    if (!(inp && !strcmp(inp, "0"))) {
      char pre[4400];
      snprintf(pre, sizeof pre, "%s/prebuilt/%s/" HOST "/module.so", aot_dir(), key);
      if (strlen(pre) < objn && exists(pre)) { snprintf(obj, objn, "%s", pre); return 1; }
    }
  }
  cache_dir(cache, sizeof cache);
  snprintf(keydir, sizeof keydir, "%s/%s", cache, key);
  snprintf(built, sizeof built, "%s/c/BUILD", keydir);
  recipe_hash(rhex);
  snprintf(hostdir, sizeof hostdir, "%s/" HOST ".%.8s", keydir, rhex);
  snprintf(obj, objn, "%s/module.so", hostdir);
  if (exists(obj)) return 1;
  if (!build) return 0;
  if (fetch_from_store(key, rhex, hostdir, obj)) {
    fprintf(stderr, "vs-aot: fetched module %.12s (key %.12s) from store\n", mhex, key);
    return 1;
  }
  /* VS_AOT_NO_COMPILE: the engine-prebuilt release gate. A missing prebuilt must fail immediately
   * rather than start clang.wasm / the host cc (John 2026-12-01: every first-run path, zero compiles). */
  {
    const char *noc = getenv("VS_AOT_NO_COMPILE");
    if (noc && noc[0] && strcmp(noc, "0") != 0) {
      fprintf(stderr, "vs-aot: VS_AOT_NO_COMPILE: no prebuilt for %s (key %.16s); refusing to compile\n",
              CUR_MODULE, key);
      exit(69);
    }
  }
  if (!exists(built)) {
    char failed[4400];
    const char *retry = getenv("VS_AOT_RETRY");
    snprintf(failed, sizeof failed, "%s.failed/build.log", keydir);
    if (exists(failed) && module_refused(failed) && !(retry && !strcmp(retry, "1"))) {
      /* the translator refused this module: deterministic, so not run again on every launch */
      fprintf(stderr, "vs-aot: this module's build failed earlier (log %s); VS_AOT_RETRY=1 builds it again\n", failed);
      exit(72);
    }
    if (build == 2) note("vs-aot: emitting module %s %.12s (key %.12s) for its plan\n", CUR_MODULE, mhex, key);
    else note("vs-aot: building module %s %.12s (key %.12s) ahead of time\n", CUR_MODULE, mhex, key);
    emit_c(wasm, named ? names : 0, cache, keydir, tid);
  }
  {
    char cdir[4300];
    snprintf(cdir, sizeof cdir, "%s/c", keydir);
    snprintf(objcache, sizeof objcache, "%s/.objects/" HOST ".%.8s", cache, rhex);
    if (build == 2) { plan_print(cdir, objcache); return 2; }
    compile_native(cdir, hostdir, obj, objcache);
  }
  return 1;
}

/* vs-aot --modc <module.wasm> <out.c> [--split N] [--names <file>]: 0, or the translator's word for why not (vs-modc.h) */
static int modc_verb(int argc, char **argv) {
  char why[1024];
  const char *names = 0;
  unsigned long split = 1;
  int i = 4;
  for (; i + 1 < argc; i += 2)
    if (!strcmp(argv[i], "--split")) split = strtoul(argv[i + 1], 0, 10);
    else if (!strcmp(argv[i], "--names")) names = argv[i + 1];
    else break;
  if (argc < 4 || i != argc || !split || split > 4096) die(64, "usage", "vs-aot --modc <module.wasm> <out.c> [--split N] [--names <file>]");
  int rc = vs_modc_file(VS_MODC_C, argv[2], names, argv[3], (uint32_t) split, why, sizeof why);
  if (rc != VS_MODC_OK) fprintf(stderr, "vs-aot: %s%s\n", rc == VS_MODC_IO ? "" : REFUSED, why);
  return rc == VS_MODC_OK ? 0 : 72;
}

int main(int argc, char **argv) {
#ifdef _WIN32
  vs_default_tmpdir();   /* TMPDIR set for this process, its children and its guests (win32/vs_platform.h) */
#endif
  char selfdir[4096], loader[4200], obj[4600], tid[65];
  self_dir(selfdir, sizeof selfdir, argv[0]);
  snprintf(loader, sizeof loader, "%s/vs-load", selfdir);
  snprintf(CC_WASM_LAUNCHER, sizeof CC_WASM_LAUNCHER, "%s/cc-wasm", selfdir);
  snprintf(CC_WASM_BOOT, sizeof CC_WASM_BOOT, "%s/cc-wasm-boot", selfdir);
  { char *sl; snprintf(SELF_AOT, sizeof SELF_AOT, "%s", selfdir); if ((sl = strrchr(SELF_AOT, '/')) != 0) *sl = 0; else SELF_AOT[0] = 0; }
  /* THE INSTALLED APP (Release R5, docs/release/INSTALLERS.md). Provenance: John, 2026-11-30 12:48 PM ET — "That small
   * native launcher already exists. It's the 'universal C launcher' that has been built for this purpose." This
   * executable, copied into an installer as <I>/bin/<app> (any name but vs-aot), runs <I>/app/<app>.wasm with the
   * arguments given; its sources (the toolchain id's inputs) are <I>/toolchain/aot and its cache <I>/cache unless
   * VS_AOT_DIR / VS_AOT_CACHE name others. The installer ships the module's universal C (<I>/cache/<key>/c, tier 2),
   * so the first run compiles it with this host's cc and every later run execs the cached object (tier 1); vs-load
   * is found beside this executable, as always. A name with no <I>/app/<name>.wasm is vs-aot as before. */
  {
    const char *b = strrchr(argv[0], '/');
    char root[4096], app[4400], dir[4400];
    char *sl;
    b = b ? b + 1 : argv[0];
    snprintf(root, sizeof root, "%s", selfdir);
    if (strcmp(b, "vs-aot") && (sl = strrchr(root, '/')) != 0) {
      *sl = 0;
      snprintf(app, sizeof app, "%s/app/%s.wasm", root, b);
      if (exists(app)) {
        char **nargv = malloc((size_t) (argc + 2) * sizeof *nargv);
        if (!nargv) die(71, "memory", "out of memory");
        snprintf(dir, sizeof dir, "%s/toolchain/aot", root);
        if (!getenv("VS_AOT_DIR")) setenv("VS_AOT_DIR", dir, 1);
        snprintf(dir, sizeof dir, "%s/cache", root);
        if (!getenv("VS_AOT_CACHE")) setenv("VS_AOT_CACHE", dir, 1);
        nargv[0] = argv[0];
        nargv[1] = strdup(app);
        for (int i = 1; i < argc; i++) nargv[i + 1] = argv[i];
        nargv[argc + 1] = 0;
        argc++;
        argv = nargv;
      }
    }
  }
  if (argc < 2 || !strcmp(argv[1], "-h") || !strcmp(argv[1], "--help")) {
    fprintf(stderr, "usage: vs-aot <module.wasm> [args...] | --build <module.wasm> | --objects <module.wasm> | --built <module.wasm> | --plan <module.wasm> | --ir <module.wasm> | --law | --toolchain-id\n"
                    "  host " HOST ", loader %s, sources %s\n", loader, aot_dir());
    return argc < 2 ? 64 : 0;
  }
  if (!strcmp(argv[1], "--toolchain-id")) {
    toolchain_id(tid);
    printf("%s\n", tid);
    return 0;
  }
  if (!strcmp(argv[1], "--emitter")) { /* vs.c tier_sig: what a failed build is remembered with, so another translator tries it again */
    printf("native %s\n", vs_modc_id());
    return 0;
  }
  if (!strcmp(argv[1], "--cc-ready")) return cc_ready() ? 0 : 1;
  if (!strcmp(argv[1], "--law")) { /* the cache law, for a host that builds into the same cache (vs-embed-native):
                                     the toolchain id, the cache directory, the host-recipe directory's name */
    char cache[4096], rhex[65];
    toolchain_id(tid);
    cache_dir(cache, sizeof cache);
    recipe_hash(rhex);
    printf("%s\n%s\n" HOST ".%.8s\n", tid, cache, rhex);
    return 0;
  }
  if (!strcmp(argv[1], "--modc")) return modc_verb(argc, argv);
  if (!strcmp(argv[1], "--adapters")) {
    char why[1024];
    if (argc != 4) die(64, "usage", "vs-aot --adapters <sigs> <out.h>");
    if (vs_modc_file(VS_MODC_ADAPTERS, argv[2], 0, argv[3], 1, why, sizeof why) != VS_MODC_OK) die(72, "adapters", why);
    return 0;
  }
  if (!strcmp(argv[1], "--ir")) { /* the interpreter's translation of the module, cached by content: print its path */
    char ir[4600];
    if (argc != 3) die(64, "usage", "vs-aot --ir <module.wasm>");
    ir_object(argv[2], ir, sizeof ir);
    printf("%s\n", ir);
    return 0;
  }
  if (!strcmp(argv[1], "--build")) {
    if (argc != 3) die(64, "usage", "vs-aot --build <module.wasm>");
    native_object(argv[2], obj, sizeof obj, 1);
    if (keep_c_asked()) keep_c(argv[2]);   /* the pack's build: the module's C for the cross build (keep_c) */
    printf("%s\n", obj);
    return 0;
  }
  if (!strcmp(argv[1], "--pack-objects")) { /* vs-aot --pack-objects <module.wasm> <dir>: the built module's objects copied
                                              to <dir>/<pack key>.o (compile_native's pack lookup; build-and-pack's harvest
                                              into prebuilt/objects/<host>). Nothing is compiled: a missing object fails. */
    char keydir[4600], cdir[4700], cache[4096], objcache[4300], hhex[65], rhex[65], prhex[65], pline[300], h[4800], *sl;
    char **srcs;
    int n, copied = 0;
    if (argc != 4) die(64, "usage", "vs-aot --pack-objects <module.wasm> <dir>");
    if (!native_object(argv[2], obj, sizeof obj, 0)) die(73, "pack-objects: the module is not built", argv[2]);
    snprintf(keydir, sizeof keydir, "%s", obj);
    if ((sl = strrchr(keydir, '/')) != 0) *sl = 0;
    if ((sl = strrchr(keydir, '/')) != 0) *sl = 0;
    snprintf(cdir, sizeof cdir, "%s/c", keydir);
    snprintf(h, sizeof h, "%s/vsmod.h", cdir);
    if (!sha_file(h, hhex)) die(73, "pack-objects: the module's C is absent (a prebuilt or store module keeps none)", cdir);
    recipe_hash(rhex);
    snprintf(pline, sizeof pline, "pack-objects-v1 %s %s", aot_opt(), GUARD);
    sha_str(pline, prhex);
    cache_dir(cache, sizeof cache);
    snprintf(objcache, sizeof objcache, "%s/.objects/" HOST ".%.8s", cache, rhex);
    mkdirs(argv[3]);
    srcs = list_c(cdir, &n);
    for (int i = 0; i < n; i++) {
      char src[4800], key[65], pk[65], o[4400], d[4400];
      snprintf(src, sizeof src, "%s/%s", cdir, srcs[i]);
      if (!obj_key(src, hhex, rhex, key) || !obj_key(src, hhex, prhex, pk)) die(73, "pack-objects: read", src);
      snprintf(o, sizeof o, "%s/%s.o", objcache, key);
      snprintf(d, sizeof d, "%s/%s.o", argv[3], pk);
      if (exists(d)) continue;
      if (!exists(o)) die(73, "pack-objects: not in the object cache", o);
      if (!copy_file(o, d)) die(73, "pack-objects: copy", d);
      copied++;
    }
    printf("%d of %d objects copied\n", copied, n);
    return 0;
  }
  if (!strcmp(argv[1], "--cross-pack")) { /* vs-aot --cross-pack <pack prebuilt> <out prebuilt>: THE CROSS BUILD's pass
                                            (HOST above). Every module of a built pack (<key>/<its host>/module.so) is
                                            compiled and linked for HOST from the C the cache keeps under <key>/c, into
                                            <out>/<key>/HOST/module.so; every packed object (<pack>/objects/<its host>/
                                            <pack key>.o) is compiled for HOST from the cached file of that pack key, into
                                            <out>/objects/HOST/. Nothing is emitted: C the cache lacks fails the pass;
                                            the Linux pack's --build keeps every module's C, a reused one's too
                                            (VS_AOT_KEEP_C, keep_c). */
    char cache[4096], rhex[65], prhex[65], pline[300], odir[4400];
    char **want = 0;
    int nwant = 0, cwant = 0, mods = 0, made = 0;
    DIR *d;
    struct dirent *e;
    if (argc != 4) die(64, "usage", "vs-aot --cross-pack <pack prebuilt> <out prebuilt>");
    cache_dir(cache, sizeof cache);
    recipe_hash(rhex);
    snprintf(pline, sizeof pline, "pack-objects-v1 %s %s", aot_opt(), GUARD);
    sha_str(pline, prhex);
    char objcache[4400];
    snprintf(objcache, sizeof objcache, "%s/.objects/" HOST ".%.8s", cache, rhex);
    /* the pack's objects: their pack keys, from the one host directory under <pack>/objects */
    {
      char od[4400];
      snprintf(od, sizeof od, "%s/objects", argv[2]);
      DIR *o = opendir(od);
      struct dirent *h;
      while (o && (h = readdir(o)) != 0) {
        if (h->d_name[0] == '.') continue;
        char hd[4700];
        snprintf(hd, sizeof hd, "%s/%s", od, h->d_name);
        DIR *x = opendir(hd);
        struct dirent *f;
        while (x && (f = readdir(x)) != 0) {
          size_t L = strlen(f->d_name);
          if (L != 66 || strcmp(f->d_name + 64, ".o")) continue;
          if (nwant == cwant) { cwant = cwant ? cwant * 2 : 2048; want = realloc(want, (size_t) cwant * sizeof *want); if (!want) die(71, "memory", "out of memory"); }
          want[nwant] = xstrdup(f->d_name);
          want[nwant++][64] = 0;
        }
        if (x) closedir(x);
      }
      if (o) closedir(o);
      if (nwant) qsort(want, (size_t) nwant, sizeof *want, cmpstr);
    }
    char *got = calloc((size_t) nwant + 1, 1);
    if (!got) die(71, "memory", "out of memory");
    snprintf(odir, sizeof odir, "%s/objects/" HOST, argv[3]);
    if (nwant) mkdirs(odir);
    /* one cache key: its module for HOST (compile_native, objects through the object cache), then its packed objects */
    d = opendir(cache);
    if (!d) die(73, "cross-pack: the cache", cache);
    while ((e = readdir(d)) != 0) {
      char keydir[4400], cdir[4500], hhex[65], pre[4700];
      if (strlen(e->d_name) != 64 || strspn(e->d_name, "0123456789abcdef") != 64) continue;
      snprintf(keydir, sizeof keydir, "%s/%s", cache, e->d_name);
      snprintf(cdir, sizeof cdir, "%s/c", keydir);
      if (!header_hash(cdir, hhex)) continue;
      /* is it a module of the pack, and which of its files are packed objects */
      int inpack = 0;
      {
        char pd[4700];
        snprintf(pd, sizeof pd, "%s/%s", argv[2], e->d_name);
        DIR *p = opendir(pd);
        struct dirent *q;
        while (p && (q = readdir(p)) != 0) {
          if (q->d_name[0] == '.') continue;
          snprintf(pre, sizeof pre, "%s/%s/module.so", pd, q->d_name);
          if (exists(pre)) inpack = 1;
        }
        if (p) closedir(p);
      }
      int n, packed = 0;
      char **srcs = list_c(cdir, &n), **pks = calloc((size_t) n + 1, sizeof *pks);
      if (!pks) die(71, "memory", "out of memory");
      for (int i = 0; i < n; i++) {
        char src[4800], pk[65];
        snprintf(src, sizeof src, "%s/%s", cdir, srcs[i]);
        if (!nwant || !obj_key(src, hhex, prhex, pk)) continue;
        char *kp = pk, **hit = bsearch(&kp, want, (size_t) nwant, sizeof *want, cmpstr);
        if (hit && !got[hit - want]) { pks[i] = xstrdup(pk); packed++; }
      }
      if (inpack || packed) {
        char hostdir[4600], obj[4700];
        snprintf(CUR_MODULE, sizeof CUR_MODULE, "%.16s", e->d_name);
        snprintf(hostdir, sizeof hostdir, "%s/" HOST ".%.8s", keydir, rhex);
        snprintf(obj, sizeof obj, "%s/module.so", hostdir);
        if (!exists(obj)) compile_native(cdir, hostdir, obj, objcache);
        if (inpack) {
          char to[4700];
          snprintf(to, sizeof to, "%s/%s/" HOST, argv[3], e->d_name);
          mkdirs(to);
          snprintf(to, sizeof to, "%s/%s/" HOST "/module.so", argv[3], e->d_name);
          if (!copy_file(obj, to)) die(73, "cross-pack: copy", to);
          mods++;
        }
        for (int i = 0; i < n; i++) {
          char src[4800], key[65], o[4700], to[4700];
          if (!pks[i]) continue;
          snprintf(src, sizeof src, "%s/%s", cdir, srcs[i]);
          if (!obj_key(src, hhex, rhex, key)) die(73, "cross-pack: read", src);
          snprintf(o, sizeof o, "%s/%s.o", objcache, key);
          snprintf(to, sizeof to, "%s/%s.o", odir, pks[i]);
          if (!copy_file(o, to)) die(73, "cross-pack: copy", to);
          char *kp = pks[i], **hit = bsearch(&kp, want, (size_t) nwant, sizeof *want, cmpstr);
          if (hit && !got[hit - want]) { got[hit - want] = 1; made++; }
        }
      }
      for (int i = 0; i < n; i++) { free(srcs[i]); free(pks[i]); }
      free(srcs); free(pks);
    }
    closedir(d);
    int lost = 0, npack = 0;
    {
      DIR *p = opendir(argv[2]);
      struct dirent *q;
      while (p && (q = readdir(p)) != 0) {
        if (strlen(q->d_name) != 64 || strspn(q->d_name, "0123456789abcdef") != 64) continue;
        char to[4700];
        npack++;
        snprintf(to, sizeof to, "%s/%s/" HOST "/module.so", argv[3], q->d_name);
        if (!exists(to)) { fprintf(stderr, "cross-pack: no cached C for the pack's module %s\n", q->d_name); lost++; }
      }
      if (p) closedir(p);
    }
    printf("cross-pack " HOST ": %d of %d modules, %d of %d packed objects\n", mods, npack, made, nwant);
    for (int i = 0; i < nwant; i++) if (!got[i]) { fprintf(stderr, "cross-pack: no cached C for packed object %s\n", want[i]); lost++; }
    return lost ? 73 : 0;
  }
  if (!strcmp(argv[1], "--objects")) { /* the module's native objects, one path a line in link order (named builds:
                                         the object cache keeps each file's object) — what a linked program links,
                                         vs-load.c -DVS_LOAD_LINKED (docs/release/DISTRIBUTION.md) */
    char keydir[4600], cdir[4700], cache[4096], objcache[4300], hhex[65], rhex[65], h[4800], *sl;
    char **srcs;
    int n;
    if (argc != 3) die(64, "usage", "vs-aot --objects <module.wasm>");
    native_object(argv[2], obj, sizeof obj, 1);
    snprintf(keydir, sizeof keydir, "%s", obj);
    if ((sl = strrchr(keydir, '/')) != 0) *sl = 0;   /* <key>/<host>.<recipe8> */
    if ((sl = strrchr(keydir, '/')) != 0) *sl = 0;   /* <key> */
    snprintf(cdir, sizeof cdir, "%s/c", keydir);
    snprintf(h, sizeof h, "%s/vsmod.h", cdir);
    if (!sha_file(h, hhex)) die(73, "objects: the module's C is absent (fetched from a store, or emitted unnamed)", cdir);
    recipe_hash(rhex);
    cache_dir(cache, sizeof cache);
    snprintf(objcache, sizeof objcache, "%s/.objects/" HOST ".%.8s", cache, rhex);
    srcs = list_c(cdir, &n);
    for (int i = 0; i < n; i++) {
      char src[4800], key[65], o[4400];
      snprintf(src, sizeof src, "%s/%s", cdir, srcs[i]);
      if (!obj_key(src, hhex, rhex, key)) die(73, "objects: read", src);
      snprintf(o, sizeof o, "%s/%s.o", objcache, key);
      if (!exists(o)) die(73, "objects: not in the object cache (an unnamed build keeps none)", o);
      printf("%s\n", o);
    }
    return 0;
  }
  if (!strcmp(argv[1], "--plan")) { /* Q7: "built" when the object is there, else "<to compile> <files>" (plan_print) */
    if (argc != 3) die(64, "usage", "vs-aot --plan <module.wasm>");
    if (native_object(argv[2], obj, sizeof obj, 2) == 1) printf("built\n");
    return 0;
  }
  if (!strcmp(argv[1], "--built")) { /* the native object when it is built already (exit 0, its path printed), else
                                       exit 1 and nothing printed: nothing is emitted, compiled or linked */
    if (argc != 3) die(64, "usage", "vs-aot --built <module.wasm>");
    if (!native_object(argv[2], obj, sizeof obj, 0)) return 1;
    printf("%s\n", obj);
    return 0;
  }
  /* the loader's own options, in front of the module: passed to vs-load as given */
  int lo = 1;
  while (lo < argc) {
    if ((!strcmp(argv[lo], "--dir") || !strcmp(argv[lo], "--env") || !strcmp(argv[lo], "--names")) && lo + 1 < argc) lo += 2;
    else if (!strcmp(argv[lo], "--inherit-env") || !strcmp(argv[lo], "--host") || !strcmp(argv[lo], "--term")
             || !strcmp(argv[lo], "--plain") || !strcmp(argv[lo], "--line")) lo++;
    else break;
  }
  if (lo >= argc) die(64, "usage", "vs-aot [loader opts] <module.wasm> [args...]");
  if (!exists(loader)) die(74, "loader (vs-load, built beside vs-aot)", loader);
  native_object(argv[lo], obj, sizeof obj, 1);
  /* tier 1: vs-load <object> <module path as given> [args...]; the loader makes the module path the guest's argv[0],
   * as wasmtime does, and exits with the guest's code */
  {
    char **largv = malloc((size_t) (argc + 2) * sizeof *largv);
    int n = 0;
    if (!largv) die(71, "memory", "out of memory");
    largv[n++] = loader;
    for (int i = 1; i < lo; i++) largv[n++] = argv[i];
    largv[n++] = obj;
    for (int i = lo; i < argc; i++) largv[n++] = argv[i];
    largv[n] = 0;
    fflush(stdout);
    fflush(stderr);
    execv(loader, largv);
  }
  die(74, "exec", loader);
  return 74;
}
