/*
 * vs-aot — the universal launcher and the native build, in C (docs/chicory-selfhost/STATUS.md, "Native modules";
 * operator 2026-11-23: "One universal launcher with a build system that outputs universal aot. That runs at native
 * speed." and "I don't want any bash or python in our pipeline"). No shell runs anywhere: every child (curl, javac,
 * java, cc) is spawned with its own argv.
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
 *   vs-aot --ir <module.wasm>           translate (or find) the module for the interpreter (ModI's IR, cached by
 *                                       content: BUILD-CUTOVER §5b P1); print its path — for vs-interp
 *   vs-aot --cross-pack <pack prebuilt> <out prebuilt>
 *                                       THE CROSS BUILD (a vs-aot compiled with -DVS_AOT_CROSS_DARWIN_AARCH64): a built
 *                                       pack's modules and packed objects, compiled for HOST from the cache's C
 *   vs-aot --jar                        the pinned Endive jar (fetched and checked once): print its path
 *   vs-aot --law                        the cache law: the toolchain id, the cache directory and the host-recipe
 *                                       directory's name, one a line (a host building into the same cache reads it)
 *   vs-aot --toolchain-id               print the toolchain id
 *   <I>/bin/<app> [args...]             THE INSTALLED APP (Release R5): this executable under another name runs
 *                                       <I>/app/<app>.wasm, sources <I>/toolchain/aot, cache <I>/cache (main)
 *
 * The cache law (PROVIDER-SPEC P2): a module's artifacts live under <cache>/<key>,
 * key = sha256("toolchain:<id>\nmodule:<sha256 of the module>\n"); the toolchain id hashes every input of the C a
 * module becomes except the module — the emitter's source (emit-c/spike/modc/ModC.java), the ABI header (vsmod.h),
 * the Endive jar's pin and the split — so a changed input is a new key, never a stale hit. A module with the link's
 * names file beside it (<stem>.names for <stem>.wasm) is built named (ModC --names; C2, STATUS.md "C2: the incremental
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
 *   3. neither                             emit: Endive's parser + the C emitter (java spike.modc.ModC, the module
 *                                          compiler; its classes compiled once per source into the toolchain dir, the
 *                                          jar fetched once and checked against its pin), into <key>.tmp.<pid>, under
 *                                          the lock <key>.lock, published by one rename; a failure is kept at
 *                                          <key>.failed with its log and not retried unless VS_AOT_RETRY=1 when the
 *                                          MODULE was at fault (module_refused: the emitter refused it, or fell over
 *                                          on it); a failure of the tools (no Java, no jar, a full disk, an input
 *                                          deleted under it) is kept at <key>.tools and the next launch builds again.
 *                                          A module too large for the native module compiler's 2 GB heap is kept at
 *                                          <key>.toolarge: said at once until a Java is reachable, then built.
 *                                          VS_AOT_RETRY=1 builds a <key>.failed again — but a
 *                                          step the kernel KILLED is run again once (R4, 677ca941e1 / fdc0270c51); killed
 *                                          twice, the signal is named, its log kept at <key>.killed (not .failed;
 *                                          dbec3aeba7), and the next launch builds again. Batch C merge, 2026-11-30:
 *                                          the two kill paths combined, both tests kept (test/run.c killed,
 *                                          test/aot-retry.c)
 * Paths: the spike's aot directory is compiled in (-DVS_AOT_DIR, aot/build sets it; VS_AOT_DIR overrides), the
 * emitter's source beside it. cache: $VS_AOT_CACHE, else $XDG_CACHE_HOME/vs/aot, else $HOME/.cache/vs/aot.
 * Env: CC (default cc), VS_AOT_JOBS, VS_AOT_ENDIVE_JAR (a local copy of the pinned jar), JAVA, JAVAC (default java,
 * javac on PATH). POSIX hosts (the loader is: mmap windows, pthreads). Every failure names its step and exits 64+.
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
#define SPLIT "8"
#define JAR_NAME "wasm-1.2.0.jar"
#define JAR_PATH "run/endive/wasm/1.2.0/wasm-1.2.0.jar"
#ifndef VS_CP_SEP
  #define VS_CP_SEP ":"      /* a Java classpath's separator (win32/vs_platform.h: ";") */
#endif
#ifndef VS_PATH_LIST_SEP
  #define VS_PATH_LIST_SEP ':'   /* PATH's separator (win32/vs_platform.h: ';') */
#endif
#ifdef _WIN32
  #define EXE_SUFFIX ".exe"         /* the native translators are <name>.exe there (no-java-newprog) */
#else
  #define EXE_SUFFIX ""
#endif
#ifndef VS_DEFAULT_CC
  #define VS_DEFAULT_CC "cc" /* the host's C compiler when CC is unset (win32/vs_platform.h: mingw-w64's "gcc") */
#endif

extern char **environ;

/* ---- sha256 (FIPS 180-4) ---- */
#include "sha256.h"
#include "vs-lift.h"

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
static void rm_rf(const char *path) { /* the tmp dirs this program made: files and one level of directories */
  DIR *d = opendir(path);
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
/* THE CLASSES' PUBLISH: tmp, a directory of freshly compiled classes, becomes dir unless dir already holds marker (the
 * class file a reader checks for). The test is the marker, never the directory: an empty or partial dir (a cleaned
 * cache, an interrupted run) left the old `if (!exists(dir)) rename` skipping the publish forever, so every build
 * compiled the classes and dropped them (2026-12-12, emit-c-031264b9c7208870 empty from 7:23 to 11:18 PM ET: "Could
 * not find or load main class spike.modc.ModC" on every module). rename() takes an empty dir's place at once; a dir
 * with entries but no marker is moved aside and removed first. A publisher that won meanwhile is kept. Answers 1 when
 * marker exists afterwards. Test: aot/test/emit-cls.c. */
static int publish_dir(const char *tmp, const char *dir, const char *marker) {
  char aside[4600];
  if (exists(marker)) { rm_rf(tmp); return 1; }
  if (rename(tmp, dir) == 0) return 1;
  if (exists(marker)) { rm_rf(tmp); return 1; }
  snprintf(aside, sizeof aside, "%s.stale.%ld", dir, (long) getpid());
  if (rename(dir, aside) == 0) rm_rf(aside);
  if (rename(tmp, dir) == 0) return 1;
  rm_rf(tmp);
  return exists(marker);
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
/* spawn argv[0] (found on PATH), its stdout and stderr appended to `log` (0: inherited); without_java_opts drops
 * JAVA_TOOL_OPTIONS and _JAVA_OPTIONS from its environment (the JVM prints them, and they are no input of the C) */
static pid_t spawn_ex(char *const argv[], const char *log, int without_java_opts, int own_group);
static pid_t spawn(char *const argv[], const char *log, int without_java_opts) {
  return spawn_ex(argv, log, without_java_opts, 0);
}
/* own_group: the child leads a process group of its own, so a signal to -pid reaches everything it started (a C
 * compile: cc's driver and its cc1/as, or cc-wasm-boot's wasmtime). MEASURED before (K6, 2026-12-15): the stall stop
 * (VS_AOT_STALL_S) sent SIGTERM to the driver alone, the driver exited and its cc1 ran on as an orphan holding a core
 * and ~1 GB, alongside the next build. */
static pid_t spawn_ex(char *const argv[], const char *log, int without_java_opts, int own_group) {
  posix_spawn_file_actions_t fa;
  pid_t pid;
  char **env = environ;
  int rc;
  posix_spawn_file_actions_init(&fa);
  if (log) {
    posix_spawn_file_actions_addopen(&fa, 1, log, O_WRONLY | O_CREAT | O_APPEND, 0644);
    posix_spawn_file_actions_adddup2(&fa, 1, 2);
  }
  if (without_java_opts) {
    size_t n = 0, k = 0;
    while (environ[n]) n++;
    env = calloc(n + 1, sizeof *env);
    if (!env) die(71, "memory", "out of memory");
    for (size_t i = 0; i < n; i++)
      if (strncmp(environ[i], "JAVA_TOOL_OPTIONS=", 18) && strncmp(environ[i], "_JAVA_OPTIONS=", 14)) env[k++] = environ[i];
  }
  fflush(stdout);
  fflush(stderr);
#ifndef _WIN32
  posix_spawnattr_t at;
  posix_spawnattr_init(&at);
  if (own_group) {
    posix_spawnattr_setflags(&at, POSIX_SPAWN_SETPGROUP);
    posix_spawnattr_setpgroup(&at, 0);
  }
  rc = posix_spawnp(&pid, argv[0], &fa, &at, argv, env);
  posix_spawnattr_destroy(&at);
#else
  (void) own_group;
  rc = posix_spawnp(&pid, argv[0], &fa, 0, argv, env);
#endif
  posix_spawn_file_actions_destroy(&fa);
  if (env != environ) free(env);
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
static int run(char *const argv[], const char *log, int without_java_opts) {
  return wait_ok(spawn(argv, log, without_java_opts));
}
static void logf_(const char *log, const char *fmt, const char *a, double ms) {
  FILE *f = fopen(log, "a");
  if (!f) return;
  fprintf(f, fmt, a, ms);
  fclose(f);
}
/* THE NATIVE MODULE COMPILER'S HEAP is 2047 MB, the most TeaVM's collector takes (toolchain/build-modc-native.vs); on a
 * module that needs more it prints this and aborts. MEASURED 2026-12-24: a 34,677,400 B module, after 100 s. The same
 * module fails the same way each time, so it is neither run again nor tried at the next launch without a JVM. */
#define NATIVE_OOM "Application crashed due to lack of free memory"
/* run, without the java options, once more when the kernel killed it (the OOM killer's SIGKILL under memory pressure);
 * *killed is set when the last try died by a signal: no fault of the module, so its build is not kept as failed */
static int log_has(const char *log, const char *pat);
static int run_kill_retry(char *const argv[], const char *log, int *killed) {
  for (int t = 0;; t++) {
    int st;
    pid_t pid = spawn(argv, log, 1);
    if (pid < 0) return 0;
    while (waitpid(pid, &st, 0) < 0)
      if (errno != EINTR) return 0;
    if (!WIFSIGNALED(st)) return WIFEXITED(st) && WEXITSTATUS(st) == 0;
    if (log_has(log, NATIVE_OOM)) return 0;
    if (t == 1) { *killed = last_signal = WTERMSIG(st); return 0; } /* the signal, for the .killed message (Batch C merge) */
    logf_(log, "vs-aot: %s was killed by a signal; running it again%.0f\n", argv[0], 0);
  }
}

/* ---- the C emitter's heap: an explicit -Xmx (spawn strips JAVA_TOOL_OPTIONS, so it cannot come from there) ----
 * ModC under the JVM's default heap (a quarter of the RAM) reached 2.6-3.0 GB RSS on the kernel module and was taken
 * by the OOM killer twice (walk 7, Batch C, 2026-11-30 17:33 and 18:02 ET). Its -Xmx is VS_AOT_EMIT_HEAP_MB when set;
 * else half of MemAvailable, at least EMIT_HEAP_FLOOR_MB and at most EMIT_HEAP_CEIL_MB. The floor is what the largest
 * module emitted here needs, with margin (the Batch C kernel, 19,442,328 B, measured 18:10 ET: -Xmx1024m ran out of heap, 1280m passed at 1,499 MB peak RSS, 2048m at 2,011 MB; the JVM's default, G1 with a quarter of the RAM, peaked at 2,867 MB): below it the emit cannot finish, so a smaller heap would only
 * trade the OOM killer for an OutOfMemoryError. The parallel collector, under the same -Xmx: on the 20,559,435 B kernel at
 * the 2048 MB floor it emitted the same 12 files byte for byte in 12.9 s at 2,217 MB peak RSS, where the serial one took
 * 16.2 s at 2,172 MB (2026-12-08, 4 cores) — the parse is allocation-bound and its pauses were the difference. A heap that runs
 * out ends the JVM at once (ExitOnOutOfMemoryError: no hang), vs-aot says so and how to raise it, and the build is
 * not kept as <key>.failed (the heap, not the module, was short). Test: test/emit-heap.c. */
#define EMIT_HEAP_FLOOR_MB 2048
#define EMIT_HEAP_CEIL_MB 4096
#define EMIT_JVM_FLAGS "-XX:+UseParallelGC", "-XX:+ExitOnOutOfMemoryError"
static const char *meminfo_path = "/proc/meminfo";
static long mem_available_mb(void) { /* MemAvailable in MB, or -1 */
  char line[256];
  long kb = -1;
  FILE *f = fopen(meminfo_path, "r");
  if (!f) return -1;
  while (fgets(line, sizeof line, f))
    if (!strncmp(line, "MemAvailable:", 13)) { kb = strtol(line + 13, 0, 10); break; }
  fclose(f);
  return kb < 0 ? -1 : kb / 1024;
}
static long emit_heap_used; /* the last -Xmx given, in MB */
static long emit_heap_mb(void) {
  const char *v = getenv("VS_AOT_EMIT_HEAP_MB");
  long n = v && *v ? strtol(v, 0, 10) : 0, a;
  if (n <= 0) {
    a = mem_available_mb();
    n = a > 0 ? a / 2 : EMIT_HEAP_FLOOR_MB;
    if (n < EMIT_HEAP_FLOOR_MB) n = EMIT_HEAP_FLOOR_MB;
    if (n > EMIT_HEAP_CEIL_MB) n = EMIT_HEAP_CEIL_MB;
  }
  return emit_heap_used = n;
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

/* A FAILED EMIT IS THE MODULE'S FAULT only when the emitter ran on it: ModC said it does not compile it, or threw on
 * it. Everything else — no java or javac to start, no jar, a JVM too old for the classes, a disk that filled, the
 * module's own temporary file deleted under it — ends when the machine changes, so it is never a permanent <key>.failed.
 * MEASURED before (2026-12-23, a fresh clone, no Java on PATH): the first `vs -e` with a new definition left <key>.failed,
 * and the same line stayed interpreted after Java was back; the 10 .failed directories in the box's cache were all
 * NoSuchFileException on a run's deleted temporary directory. Read at the write and at the lookup, so a mark an older engine
 * left for its tools' sake is no mark. */
static int module_refused(const char *log) {
  if (log_has(log, "emit-c: not compiled: ")) return 1;
  return log_has(log, "\tat ") && !log_has(log, "NoSuchFileException") && !log_has(log, "No space left on device") &&
         !log_has(log, "UnsupportedClassVersionError");
}

/* ---- the toolchain id: every input of a module's C except the module ---- */
static void pin_of(char out[65]) { /* the jar's pin, from the spike's pins.sha256 */
  char path[4300], line[512];
  FILE *f;
  snprintf(path, sizeof path, "%s/../pins.sha256", aot_dir());
  f = fopen(path, "r");
  if (!f) die(64, "toolchain: pins", path);
  out[0] = 0;
  while (fgets(line, sizeof line, f)) {
    size_t L = strlen(line);
    while (L && (line[L - 1] == '\n' || line[L - 1] == '\r')) line[--L] = 0;
    if (L > 66 && !strcmp(line + L - strlen(JAR_NAME), JAR_NAME)) { memcpy(out, line, 64); out[64] = 0; }
  }
  fclose(f);
  if (!out[0]) die(64, "toolchain: no pin for " JAR_NAME " in", path);
}
static void encoding_patch(char *out, size_t n) { /* the module compiler's Endive patch (strict UTF-8 names) */
  snprintf(out, n, "%s/../endive-patches/wasm/src/main/java/run/endive/wasm/Encoding.java", aot_dir());
}
static void toolchain_id(char out[65]) {
  char modc[4300], hdr[4300], enc[4400], a[65], b[65], e[65], pin[65], line[640];
  snprintf(modc, sizeof modc, "%s/../emit-c/spike/modc/ModC.java", aot_dir());
  snprintf(hdr, sizeof hdr, "%s/vsmod.h", aot_dir());
  encoding_patch(enc, sizeof enc);
  if (!sha_kept(modc, a)) die(64, "toolchain: the emitter's source", modc);
  if (!sha_kept(hdr, b)) die(64, "toolchain: the ABI header", hdr);
  if (!sha_kept(enc, e)) die(64, "toolchain: the Endive patch", enc);
  pin_of(pin);
  snprintf(line, sizeof line, "emit-c %s\nvsmod.h %s\nendive-encoding %s\njar %s\nsplit %s\n", a, b, e, pin, SPLIT);
  sha_str(line, out);
}

/* the Endive jar: the given copy (VS_AOT_ENDIVE_JAR) or the shared one, fetched once (curl, by argv; Google's Central
 * mirror first); checked against its pin either way. 1 and its path in `jar`, or 0 with the reason in `log`. */
static int ensure_jar(const char *cache, char *jar, size_t jarn, const char *log) {
  char lib[4300], part[4500], pin[65], got[65];
  const char *given = getenv("VS_AOT_ENDIVE_JAR");
  snprintf(lib, sizeof lib, "%s/.toolchain/lib", cache);
  mkdirs(lib);
  if (given && *given) snprintf(jar, jarn, "%s", given);
  else snprintf(jar, jarn, "%s/" JAR_NAME, lib);
  if (!exists(jar)) {
    static const char *mirrors[] = {"https://maven-central.storage-download.googleapis.com/maven2/",
                                    "https://repo1.maven.org/maven2/"};
    snprintf(part, sizeof part, "%s.part.%ld", jar, (long) getpid());
    for (int m = 0; m < 2 && !exists(jar); m++) {
      char url[512];
      snprintf(url, sizeof url, "%s" JAR_PATH, mirrors[m]);
      char *argv[] = {"curl", "-fsSL", "-o", part, url, 0};
      if (run(argv, log, 0)) rename(part, jar);
      remove(part);
    }
  }
  pin_of(pin);
  if (!exists(jar)) { logf_(log, "vs-aot: cannot fetch %s%.0f\n", JAR_PATH, 0); return 0; }
  if (!sha_file(jar, got) || strcmp(got, pin)) { logf_(log, "vs-aot: %s does not match its pin%.0f\n", jar, 0); return 0; }
  return 1;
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
 * written. ---- */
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
}

/* ---- the module compiler without a JVM (no-java-newprog, docs/bazel-lanes/no-java-newprog/DESIGN.md) ----
 * The same ModC, translated ahead of time by TeaVM's C target (Track B's driver ejt.Build + its teavm-patches,
 * spike/no-java-modc/build-modc-native.vs) into one native executable, `modc`, whose module.c is byte-identical to the
 * JVM ModC's. It is keyed by the toolchain id it translates for (ModC.java, vsmod.h, the Endive patch, the jar pin,
 * the split: toolchain_id), so a ModC change is a new key and an old translator is never used for it. Used only when
 * no JVM is reachable (JAVA unset and no `java` on PATH) — with a JVM the emit is unchanged — or when VS_AOT_MODC
 * names one explicitly. Looked up at <cache>/.toolchain/modc-native-<tid16>/HOST/modc, else fetched from the store
 * (VS_AOT_STORE, <aot>/prebuilt) at <store>/modc-native/<tid>/HOST/modc. */
static int fetch_from_store_rel(const char *rel, const char *dir, const char *dst);
/* macOS ships /usr/bin/java as a stub launcher whether or not a JDK is installed (it runs the JDK java_home finds, or
 * prints "Unable to locate a Java Runtime" and fails): it counts only when JAVA_HOME is set or
 * /Library/Java/JavaVirtualMachines holds a JDK (Actions run 46584046335, macos-latest) */
static int darwin_stub_without_jdk(const char *c) {
#if defined(__APPLE__)
  if (strcmp(c, "/usr/bin/java") != 0) return 0;
  const char *h = getenv("JAVA_HOME");
  if (h && *h) return 0;
  DIR *d = opendir("/Library/Java/JavaVirtualMachines");
  if (!d) return 1;
  struct dirent *e;
  int any = 0;
  while ((e = readdir(d))) if (e->d_name[0] != '.') { any = 1; break; }
  closedir(d);
  return !any;
#else
  (void) c;
  return 0;
#endif
}
static int on_path(const char *var, const char *name) { /* $var set, or an executable `name` on PATH */
  const char *j = getenv(var);
  if (j && *j) return 1;
  const char *path = getenv("PATH");
  if (!path) return 0;
  for (const char *p = path; *p;) {
    const char *q = strchr(p, VS_PATH_LIST_SEP); /* win32: ';'; access is vs_access and finds java.exe */
    size_t L = q ? (size_t) (q - p) : strlen(p);
    char c[4200];
    if (L && L < 4096) {
      snprintf(c, sizeof c, "%.*s/%s", (int) L, p, name);
      if (access(c, X_OK) == 0 && !darwin_stub_without_jdk(c)) return 1;
    }
    if (!q) break;
    p = q + 1;
  }
  return 0;
}
/* the native translators' path arguments: TeaVM's Windows file system (file.c teavm_file_*) takes backslashed paths —
 * modc.exe given D:/…/module.c could not create it (Actions run 46584046335: CVirtualFile.createFile, "Could not create
 * file"), so on win32 every '/' becomes '\\'; elsewhere the path is returned as it is. */
static const char *native_path(const char *p, char *buf, size_t n) {
#ifdef _WIN32
  if (!p) return p;
  snprintf(buf, n, "%s", p);
  for (char *c = buf; *c; c++) if (*c == '/') *c = '\\';
  return buf;
#else
  (void) buf; (void) n;
  return p;
#endif
}
static int jvm_reachable(void) { return on_path("JAVA", "java"); }
/* A SMALL MODULE IS TRANSLATED WITHOUT A JVM, where the pack has the native translator: a JVM's start is most of such a
 * module's build. The C is the same bytes (toolchain/build-modc-native.vs's gate). MEASURED (2026-12-27, x86_64, 4 cores): a
 * record of 174 B took 6-7 ms and one of 3,978 B 10 ms natively; a compile session's 215 records 37,956 ms through a JVM
 * each. A large module stays with the JVM where there is one: it has the larger heap, and is the faster there (one of 11 C
 * files: 1,781 ms, natively 2,975). A program's own definitions (--records) are many small modules in one list, so they are
 * translated natively too: with a JVM, a first launch fetched the Endive jar and compiled this repository's own emitter with
 * the user's javac first. A large module is translated natively too while the JVM's emitter is not made ready here (its
 * classes compiled, for which the Endive jar is there): the seat of a program's Java classes, 6 MB, made a first launch
 * fetch and compile it (2026-12-27). One too large for the native translator's heap goes to the JVM (emit_c). Test:
 * aot/test/no-java.c. */
#define NATIVE_BYTES (64 * 1024)
static int JVM_ONLY;   /* the native translator ran out of its heap on this module, and there is a JVM */
static int emitter_compiled(const char *cache);
/* bytes: the module's size (1: a list of small ones); 0 when it is not known (asked in general) */
static int native_translator(const char *cache, const char *tid, long long bytes, char *out, size_t n) {
  const char *given = getenv("VS_AOT_MODC");
  if (given && *given) { snprintf(out, n, "%s", given); return access(out, X_OK) == 0; }
  if (jvm_reachable() && (JVM_ONLY || ((bytes <= 0 || bytes > NATIVE_BYTES) && emitter_compiled(cache)))) return 0;
  char dir[4300], rel[200];
  snprintf(dir, sizeof dir, "%s/.toolchain/modc-native-%.16s/" HOST, cache, tid);
  snprintf(out, n, "%s/modc" EXE_SUFFIX, dir);
  if (access(out, X_OK) == 0) return 1;
  snprintf(rel, sizeof rel, "modc-native/%s/" HOST "/modc" EXE_SUFFIX, tid);
  if (fetch_from_store_rel(rel, dir, out)) {
    fprintf(stderr, "vs-aot: fetched the native module compiler (toolchain %.12s) from store\n", tid);
    return 1;
  }
  return 0;
}

static void emitter_classes(const char *cache, const char *modc, const char *enc, char *cls, size_t n) {
  char a[65], e[65], both[200], srchex[65];
  cls[0] = 0;
  if (!sha_file(modc, a) || !sha_file(enc, e)) return;
  snprintf(both, sizeof both, "%s\n%s\n", a, e);
  sha_str(both, srchex);
  snprintf(cls, n, "%s/.toolchain/emit-c-%.16s", cache, srchex);
}
static int emitter_compiled(const char *cache) {   /* the JVM's emitter stands in the toolchain, its classes compiled */
  char modc[4500], enc[4400], cls[4400], cc[4500];
  snprintf(modc, sizeof modc, "%s/../emit-c/spike/modc/ModC.java", aot_dir());
  encoding_patch(enc, sizeof enc);
  emitter_classes(cache, modc, enc, cls, sizeof cls);
  if (!cls[0]) return 0;
  snprintf(cc, sizeof cc, "%s/spike/modc/ModC.class", cls);
  return exists(cc);
}
/* `vs-aot --emitter`: what this machine can emit a new module's C with, one line — `native <path>`, `java`, or
 * `none <why, in plain words>` (exit 1). The launcher asks it before it compiles a line's definitions, to say why it
 * cannot, and to try again when the answer changes (vs.c tier_build). Starts nothing. */
static int emitter_say(void) {
  char cache[4096], tid[65], nat[4400], modc[4500], enc[4400], cls[4400], cc[4500];
  toolchain_id(tid);
  cache_dir(cache, sizeof cache);
  if (native_translator(cache, tid, 0, nat, sizeof nat)) { printf("native %s\n", nat); return 0; }
  if (!jvm_reachable()) {
    printf("none there is no Java on PATH, and this engine pack has no native module compiler for it\n");
    return 1;
  }
  snprintf(modc, sizeof modc, "%s/../emit-c/spike/modc/ModC.java", aot_dir());
  encoding_patch(enc, sizeof enc);
  emitter_classes(cache, modc, enc, cls, sizeof cls);
  snprintf(cc, sizeof cc, "%s/spike/modc/ModC.class", cls);
  if (!(cls[0] && exists(cc)) && !on_path("JAVAC", "javac")) {
    printf("none the Java on PATH is a runtime without its compiler (no javac): a JDK is needed\n");
    return 1;
  }
  printf("java\n");
  return 0;
}

static void die_too_large(const char *log) {   /* vs.c tier_done reads these words (TOO_LARGE_SAID) */
  fprintf(stderr, "vs-aot: this program is too large for the engine pack's own module compiler (its heap is 2 GB): "
                  "compiling it needs a JDK on PATH; log %s\n", log);
  exit(72);
}

/* ---- tier 3: the module compiler (Endive + the C emitter) -> the universal C ---- */
/* the C emitter made ready: the native module compiler at `nat` (*nativep 1), or a JVM's class path (jar, cls), its classes compiled
 * once; its result: 1 ready, 0 not (the log says why) */
static int emitter_ready(const char *cache, const char *tid, const char *wasm, const char *log, char *nat, size_t nn, int *nativep, char *jar, size_t jn,
                         char *cls, size_t cn, int *killed) {
  char src[4300], modc[4500], clsclass[4500], clstmp[4500];
  struct stat ws;
  int ok = 1, native = native_translator(cache, tid, !wasm ? 1 : stat(wasm, &ws) ? 0 : (long long) ws.st_size, nat, nn);   /* ModC as a native executable */
  if (!native && !ensure_jar(cache, jar, jn, log)) ok = 0;
  /* the emitter's classes, compiled once per source into the toolchain, published by rename */
  snprintf(src, sizeof src, "%s/../emit-c/spike/modc", aot_dir());
  snprintf(modc, sizeof modc, "%s/ModC.java", src);
  char enc[4400];
  encoding_patch(enc, sizeof enc);
  if (ok) { /* the classes' directory is named by both sources: the emitter and its Endive patch */
    emitter_classes(cache, modc, enc, cls, cn);
    if (!cls[0]) { ok = 0; logf_(log, "vs-aot: no emitter source %s%.0f\n", modc, 0); }
  }
  if (ok && !native) {
    snprintf(clsclass, sizeof clsclass, "%s/spike/modc/ModC.class", cls);
    if (!exists(clsclass)) {
      const char *javac = getenv("JAVAC");
      double t = now_ms();
      snprintf(clstmp, sizeof clstmp, "%s.tmp.%ld", cls, (long) getpid());
      rm_rf(clstmp);
      mkdirs(clstmp);
      char *argv[] = {(char *) (javac && *javac ? javac : "javac"), "-nowarn", "-encoding", "UTF-8", "-cp", jar,
                      "-d", clstmp, modc, enc, 0};
      if (!run_kill_retry(argv, log, killed)) { ok = 0; logf_(log, "vs-aot: javac of %s failed%.0f\n", modc, 0); }
      else if (!publish_dir(clstmp, cls, clsclass)) { ok = 0; logf_(log, "vs-aot: cannot publish the emitter's classes at %s%.0f\n", cls, 0); }
      else logf_(log, "vs-aot: the emitter's classes compiled (%s), %.0f ms\n", cls, now_ms() - t);
    }
  }
  *nativep = native;
  return ok;
}
static void emit_c(const char *wasm, const char *names, const char *cache, const char *keydir, const char *tid) {
  char tc[4200], lib[4300], jar[4400], cls[4400], lock[4300], tmp[4300], cdir[4400], log[4400], hdr[4400], hdrcp[4500], build[4500],
       failed[4300], failedlog[4400], wasmhex[65];
  double t0 = now_ms(), t;
  int killed = 0;   /* a step ended by a signal: the failure is not kept as <key>.failed */
  snprintf(tc, sizeof tc, "%s/.toolchain", cache);
  snprintf(lib, sizeof lib, "%s/lib", tc);
  mkdirs(lib);
  snprintf(lock, sizeof lock, "%s.lock", keydir);
  {
    char b[4400];
    snprintf(b, sizeof b, "%s/c/BUILD", keydir);
    if (!take_lock(lock, b)) return;   /* another build published this key's C while this one waited */
  }
  snprintf(tmp, sizeof tmp, "%s.tmp.%ld", keydir, (long) getpid());
  snprintf(cdir, sizeof cdir, "%s/c", tmp);
  rm_rf(tmp);
  mkdirs(cdir);
  snprintf(log, sizeof log, "%s/build.log", cdir);
  char nat[4400];
  int native = 0, ok = emitter_ready(cache, tid, wasm, log, nat, sizeof nat, &native, jar, sizeof jar, cls, sizeof cls, &killed);
  /* emit */
  if (ok) {
    const char *java = getenv("JAVA");
    char cp[9000], out[4500], xmx[32];
    long heap = emit_heap_mb();
    snprintf(xmx, sizeof xmx, "-Xmx%ldm", heap);
    snprintf(cp, sizeof cp, "%s" VS_CP_SEP "%s", cls, jar);
    snprintf(out, sizeof out, "%s/module.c", cdir);
    t = now_ms();
    char *argv[] = {(char *) (java && *java ? java : "java"), "-Xss64m", xmx, EMIT_JVM_FLAGS, "-cp", cp, "spike.modc.ModC", (char *) wasm,
                    out, "--split", SPLIT, names ? "--names" : 0, (char *) names, 0};
    char nw[4400], no[4400], nn[4400];
    char *nargv[] = {nat, (char *) native_path(wasm, nw, sizeof nw), (char *) native_path(out, no, sizeof no), "--split", SPLIT,
                     names ? "--names" : 0, (char *) native_path(names, nn, sizeof nn), 0};
    if (native && !jvm_reachable()) fprintf(stderr, "vs-aot: no JVM: emitting with the native module compiler %s\n", nat);
    if (!run_kill_retry(native ? nargv : argv, log, &killed) || !exists(out)) {
      ok = 0;
      if (killed) {
        char why[200];
        snprintf(why, sizeof why, "%d (%s%s)", killed, strsignal(killed),
                 killed == SIGKILL ? ": out of memory? the kernel's OOM killer sends it" : "");
        logf_(log, "vs-aot: emit-c was killed by signal %s%.0f\n", why, 0);
      } else logf_(log, "vs-aot: emit-c refused or failed on %s%.0f\n", wasm, 0);
    }
    else logf_(log, native ? "vs-aot: emit-c with the native module compiler (%s), %.0f ms\n"
                           : "vs-aot: emit-c with the JVM's start (%s), %.0f ms\n", wasm, now_ms() - t);
  }
  if (!ok && native && log_has(log, NATIVE_OOM) && jvm_reachable() && !JVM_ONLY && !getenv("VS_AOT_MODC")) {
    note("vs-aot: too large for the native module compiler's heap: the JVM emits it\n");
    rm_rf(tmp);
    unlock(lock);
    JVM_ONLY = 1;
    emit_c(wasm, names, cache, keydir, tid);
    JVM_ONLY = 0;
    return;
  }
  if (!ok && native && log_has(log, NATIVE_OOM)) {
    snprintf(failed, sizeof failed, "%s.toolarge", keydir);
    rm_rf(failed);
    mkdirs(failed);
    snprintf(failedlog, sizeof failedlog, "%s/build.log", failed);
    copy_file(log, failedlog);
    rm_rf(tmp);
    unlock(lock);
    die_too_large(failedlog);
  }
  if (!ok && log_has(log, "OutOfMemoryError")) { /* the emitter's heap, not the module: said, and no .failed */
    char oomlog[4500];
    snprintf(oomlog, sizeof oomlog, "%s.oom.log", keydir);
    copy_file(log, oomlog);
    rm_rf(tmp);
    unlock(lock);
    fprintf(stderr, "vs-aot: the C emitter ran out of its heap (java.lang.OutOfMemoryError) on %s; it had %ld MB (-Xmx), "
                    "VS_AOT_EMIT_HEAP_MB=<MB> gives it more; log %s (not kept as failed)\n", wasm, emit_heap_used, oomlog);
    exit(72);
  }
  snprintf(hdr, sizeof hdr, "%s/vsmod.h", aot_dir());
  snprintf(hdrcp, sizeof hdrcp, "%s/vsmod.h", cdir);
  if (ok && !copy_file(hdr, hdrcp)) { ok = 0; logf_(log, "vs-aot: cannot copy %s%.0f\n", hdr, 0); }
  snprintf(failed, sizeof failed, "%s.failed", keydir);
  if (ok) {
    FILE *f;
    snprintf(build, sizeof build, "%s/BUILD", cdir);
    f = fopen(build, "w");
    sha_kept(wasm, wasmhex);
    if (f) {
      char nhex[65] = "-";
      if (names) sha_kept(names, nhex);
      fprintf(f, "toolchain %s\nmodule %s\nnames %s\nsplit %s\nbuilt in %.0f ms\n", tid, wasmhex, nhex, SPLIT, now_ms() - t0);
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
  if (killed) {
    /* killed, not refused: the log is kept at <key>.killed (the next launch builds again, no VS_AOT_RETRY needed) */
    snprintf(failed, sizeof failed, "%s.killed", keydir);
    rm_rf(failed);
    mkdirs(failed);
    snprintf(failedlog, sizeof failedlog, "%s/build.log", failed);
    copy_file(log, failedlog);
    rm_rf(tmp);
    unlock(lock);
    fprintf(stderr, "vs-aot: build killed by signal %d (%s) after %.0f ms, not kept as failed; log %s\n", killed,
            strsignal(killed), now_ms() - t0, failedlog);
    exit(72);
  }
  int refused = module_refused(log);
  if (!refused) snprintf(failed, sizeof failed, "%s.tools", keydir);
  rm_rf(failed);
  mkdirs(failed);
  snprintf(failedlog, sizeof failedlog, "%s/build.log", failed);
  copy_file(log, failedlog);
  rm_rf(tmp);
  unlock(lock);
  fprintf(stderr, "vs-aot: build failed after %.0f ms; log %s%s\n", now_ms() - t0, failedlog,
          refused ? "" : " (the tools failed, not the module: the next launch builds it again)");
  exit(72);
}

/* ---- the interpreter's translation (BUILD-CUTOVER §5b P1, R6): ModI's IR of a module, cached by content ----
 * key = sha256("translator:<id>\nmodule:<sha256 of the module>\n"); the translator id hashes every source of the module
 * compiler's directory (every .java under emit-c/spike/modc, sorted), the Endive patch and the jar's pin — ModI is compiled beside
 * the classes it shares. <cache>/ir/<key>.vsi, built under <key>.vsi.lock (take_lock) and published by rename; ModI is
 * Java today (R7 moves it off Java). */
static int cmpstr(const void *a, const void *b) { return strcmp(*(char *const *) a, *(char *const *) b); }
static void modc_sources(char ***out, int *count) {
  char dir[4300];
  snprintf(dir, sizeof dir, "%s/../emit-c/spike/modc", aot_dir());
  DIR *d = opendir(dir);
  struct dirent *e;
  char **v = 0;
  int n = 0, cap = 0;
  if (!d) die(64, "translator: the module compiler's sources", dir);
  while ((e = readdir(d)) != 0) {
    size_t len = strlen(e->d_name);
    if (len < 6 || strcmp(e->d_name + len - 5, ".java")) continue;
    if (n == cap) { cap = cap ? 2 * cap : 8; v = realloc(v, cap * sizeof *v); if (!v) die(71, "memory", dir); }
    v[n] = malloc(strlen(dir) + len + 2);
    if (!v[n]) die(71, "memory", dir);
    sprintf(v[n], "%s/%s", dir, e->d_name);
    n++;
  }
  closedir(d);
  if (n) qsort(v, n, sizeof *v, cmpstr);
  *out = v;
  *count = n;
}
static void translator_id(char out[65], char ***srcs, int *nsrc) {
  char enc[4400], pin[65], h[65], line[300];
  sha256 s;
  modc_sources(srcs, nsrc);
  encoding_patch(enc, sizeof enc);
  sha_init(&s);
  for (int i = 0; i < *nsrc; i++) {
    const char *b = strrchr((*srcs)[i], '/');
    if (!sha_kept((*srcs)[i], h)) die(64, "translator: a source", (*srcs)[i]);
    snprintf(line, sizeof line, "%s %s\n", b ? b + 1 : (*srcs)[i], h);
    sha_update(&s, line, strlen(line));
  }
  if (!sha_kept(enc, h)) die(64, "translator: the Endive patch", enc);
  pin_of(pin);
  snprintf(line, sizeof line, "endive-encoding %s\njar %s\n", h, pin);
  sha_update(&s, line, strlen(line));
  sha_hex(&s, out);
}
/* no-java-newprog: ModI translated ahead of time like ModC (native_translator), keyed by the translator id; looked up at
 * <cache>/.toolchain/modi-native-<trid16>/HOST/modi, else fetched from the store at <store>/modi-native/<trid>/HOST/modi;
 * used only when no JVM is reachable, or when VS_AOT_MODI names one. */
static int native_modi(const char *cache, const char *trid, char *out, size_t n) {
  const char *given = getenv("VS_AOT_MODI");
  if (given && *given) { snprintf(out, n, "%s", given); return access(out, X_OK) == 0; }
  if (jvm_reachable()) return 0;
  char dir[4300], rel[200];
  snprintf(dir, sizeof dir, "%s/.toolchain/modi-native-%.16s/" HOST, cache, trid);
  snprintf(out, n, "%s/modi" EXE_SUFFIX, dir);
  if (access(out, X_OK) == 0) return 1;
  snprintf(rel, sizeof rel, "modi-native/%s/" HOST "/modi" EXE_SUFFIX, trid);
  if (fetch_from_store_rel(rel, dir, out)) {
    fprintf(stderr, "vs-aot: fetched the native interpreter translator (translator %.12s) from store\n", trid);
    return 1;
  }
  return 0;
}
static void ir_object(const char *wasm, char *out, size_t outn) {
  char cache[4096], dir[4200], tid[65], mhex[65], key[65], line[256], lock[4400], log[4400], tmp[4400], jar[4400],
       cls[4400], clsclass[4500], clstmp[4500];
  char **srcs = 0;
  int nsrc = 0;
  double t0 = now_ms();
  if (!sha_kept(wasm, mhex)) die(66, "module", wasm);
  translator_id(tid, &srcs, &nsrc);
  snprintf(line, sizeof line, "translator:%s\nmodule:%s\n", tid, mhex);
  sha_str(line, key);
  cache_dir(cache, sizeof cache);
  snprintf(dir, sizeof dir, "%s/ir", cache);
  snprintf(out, outn, "%s/%s.vsi", dir, key);
  if (exists(out)) return;
  mkdirs(dir);
  snprintf(lock, sizeof lock, "%s.lock", out);
  if (!take_lock(lock, out)) return;
  snprintf(log, sizeof log, "%s.log", out);
  remove(log);
  char nat[4400];
  int native = native_modi(cache, tid, nat, sizeof nat);   /* no JVM: ModI as a native executable */
  if (!native && !ensure_jar(cache, jar, sizeof jar, log)) { unlock(lock); die(72, "translator: the Endive jar (log)", log); }
  /* every source of the module compiler's directory, with the Endive patch, compiled once per translator id */
  snprintf(cls, sizeof cls, "%s/.toolchain/modi-%.16s", cache, tid);
  snprintf(clsclass, sizeof clsclass, "%s/spike/modc/ModI.class", cls);
  if (!native && !exists(clsclass)) {
    const char *javac = getenv("JAVAC");
    char enc[4400];
    encoding_patch(enc, sizeof enc);
    snprintf(clstmp, sizeof clstmp, "%s.tmp.%ld", cls, (long) getpid());
    rm_rf(clstmp);
    mkdirs(clstmp);
    char **argv = calloc((size_t) nsrc + 12, sizeof *argv);
    int a = 0;
    if (!argv) die(71, "memory", "out of memory");
    argv[a++] = (char *) (javac && *javac ? javac : "javac");
    argv[a++] = "-nowarn";
    argv[a++] = "-encoding";
    argv[a++] = "UTF-8";
    argv[a++] = "-cp";
    argv[a++] = jar;
    argv[a++] = "-d";
    argv[a++] = clstmp;
    for (int i = 0; i < nsrc; i++) argv[a++] = srcs[i];
    argv[a++] = enc;
    argv[a] = 0;
    if (!run(argv, log, 1)) { rm_rf(clstmp); unlock(lock); die(72, "translator: javac (log)", log); }
    free(argv);
    if (!publish_dir(clstmp, cls, clsclass)) { unlock(lock); die(72, "translator: publish the classes", cls); }
  }
  snprintf(tmp, sizeof tmp, "%s.tmp.%ld", out, (long) getpid());
  {
    const char *java = getenv("JAVA");
    char cp[9000];
    snprintf(cp, sizeof cp, "%s" VS_CP_SEP "%s", cls, jar);
    char *argv[] = {(char *) (java && *java ? java : "java"), "-Xss64m", "-cp", cp, "spike.modc.ModI", (char *) wasm,
                    tmp, 0};
    char nw[4400], nt[4400];
    char *nargv[] = {nat, (char *) native_path(wasm, nw, sizeof nw), (char *) native_path(tmp, nt, sizeof nt), 0};
    if (native) fprintf(stderr, "vs-aot: no JVM: translating with the native ModI %s\n", nat);
    if (!run(native ? nargv : argv, log, 1) || !exists(tmp)) { remove(tmp); unlock(lock); die(72, "translator: ModI (log)", log); }
  }
  if (rename(tmp, out) != 0) { remove(tmp); unlock(lock); die(72, "translator: publish", out); }
  remove(log);
  unlock(lock);
  for (int i = 0; i < nsrc; i++) free(srcs[i]);
  free(srcs);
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
/* the module C's optimization: VS_AOT_OPT (-O0, -O1, -O2, -Os…), default -O2; in the recipe, so each level keeps its own
 * objects and module.so */
static const char *aot_opt(void) {
  const char *o = getenv("VS_AOT_OPT");
  return o && o[0] == '-' && o[1] == 'O' && strlen(o) <= 4 ? o : "-O2";
}
#define COMP_FLAGS_AT(o) (char *) (o), "-fPIC", "-ffunction-sections", "-fdata-sections", "-fvisibility=hidden", GUARD, "-w", "-c"
/* a giant's own level. The emitter puts each function over 40,000 lines of C in a file of its own, <base>.big<k>.c,
 * behind a GCC-only pragma that clang never sees (ModC.java BIG_LINES, wrapBig). They are the whole-program functions —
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
  if (getenv("VS_AOT_OPT")) return aot_opt();
  /* K6: the MAIN file, <base>.c (one dot: no .p<k>, .big<k> or .n.<name> part), holds no function the program runs but
   * vsmod_init — one straight-line function that sets every global, table slot and data segment once, at instantiate —
   * and the module's tables. MEASURED before (this box, 2026-12-16 ET, the dev image's AOT, VS_HOST_CC): module.c,
   * 19.8 MB / 408,432 lines, vsmod_init 140,000 of them, was the last compile of every dev-image build at -O2 — 16 min
   * (03:27-03:43) and 31 min (04:22-04:53), cc1 alone — while the 20 parts were cached. So it is a giant too: -O0 */
  if (strchr(b, '.') == strrchr(b, '.')) return "-O0";
  if (!(g = strstr(b, ".big")) || !(n = strspn(g + 4, "0123456789")) || strcmp(g + 4 + n, ".c"))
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
/* the compiles running, each its own process group (spawn_ex own_group): a SIGINT, SIGTERM or SIGHUP to vs-aot while
 * they run is passed to every group before vs-aot ends by it, so Ctrl-C still stops the compiles it started */
static pid_t *volatile grp_pid;
static volatile int grp_n;
static void on_fatal(int sig) {
  pid_t *g = grp_pid;
  for (int k = 0; g && k < grp_n; k++)
    if (g[k] > 0) kill(-g[k], SIGTERM);
  signal(sig, SIG_DFL);
  raise(sig);
}
static void grp_watch(pid_t *pids, int n) {
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sigemptyset(&sa.sa_mask);
  grp_n = pids ? n : 0;
  grp_pid = pids;
  sa.sa_handler = pids ? on_fatal : SIG_DFL;
  sigaction(SIGINT, &sa, 0);
  sigaction(SIGTERM, &sa, 0);
  sigaction(SIGHUP, &sa, 0);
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
/* MemAvailable in MB (Linux), half of hw.memsize (macOS), 0 when unknown */
static long mem_avail_mb(void) {
  long mb = 0;
#if defined(__APPLE__)
  { int64_t m = 0; size_t L = sizeof m; if (sysctlbyname("hw.memsize", &m, &L, 0, 0) == 0) mb = (long) (m >> 21); }
#elif !defined(_WIN32)
  FILE *mi = fopen("/proc/meminfo", "r");
  if (mi) { char l[256]; long kb; while (fgets(l, sizeof l, mi)) if (sscanf(l, "MemAvailable: %ld kB", &kb) == 1) { mb = kb >> 10; break; } fclose(mi); }
#endif
  return mb;
}
/* one compile's memory, MB: the wasm compiler ~384 (precompiled .cwasm, mapped and shared: 81-170 MB a file, ~0.5 GB
 * JIT-cached); a host cc1 ~512. MEASURED (2026-12-11 ~2:12-4:28 PM ET, this 8-core 16 GB box): 37 cc1 at once, ~340 MB
 * each (one build's 8 per vs-aot, times the several vs-aot builds the K6 probe's harvest, kernel leg and their
 * sessions ran side by side), ~13 GB with vs-load and a harvest's wasmtime: the box stopped answering for 2 h 15 m */
static long job_mb(void) {
  const char *c = cc_name(), *b = strrchr(c, '/');
  b = b ? b + 1 : c;
  return (!strcmp(b, "cc-wasm") || !strcmp(b, "cc-wasm-boot")) ? 384 : 512;
}
static long cores(void) {
  long n = sysconf(_SC_NPROCESSORS_ONLN);
  return n < 1 ? 1 : n;
}
static int jobs_default(void) {
  const char *v = getenv("VS_AOT_JOBS");
  long n = v && *v ? strtol(v, 0, 10) : 0;
  if (n > 0) return (int) n;
  n = cores();
  /* every core, but no more than one compile per job_mb() of available memory (the first run's 1,336-file front took
   * 611 s at a fixed 4); memory unknown: 4 for the wasm compiler, every core for a host cc, as before */
  {
    long mb = mem_avail_mb();
    if (mb > 0) { long m = mb / job_mb(); if (m < 1) m = 1; if (n > m) n = m; }
    else if (n > 4 && job_mb() == 384) n = 4;
  }
  return (int) n;
}
/* THE BOX'S COMPILE SLOTS: jobs_default bounds one build, but a build spawns sessions that run their own builds side by
 * side, each with its own bound (the 37 cc1 above). A compile holds one of cores() slot files under <cache>/.cc-slots,
 * flock'd (the lock dies with the process that holds it, so a killed build frees its slots), so every vs-aot on the box
 * shares cores() compiles at once; a new compile beside running ones also waits for job_mb() of available memory.
 * VS_AOT_JOBS set: the caller's own count, no slots. */
#ifndef _WIN32
#include <sys/file.h>
static int slot_take(int block) {
  static char dir[4200];
  static int ready = -1;
  if (ready < 0) {
    const char *v = getenv("VS_AOT_JOBS");
    char c[4096];
    if (v && *v) { ready = 0; return -2; }
    cache_dir(c, sizeof c);
    snprintf(dir, sizeof dir, "%s/.cc-slots", c);
    mkdirs(dir);
    ready = 1;
  }
  if (!ready) return -2;
  long n = cores();
  for (;;) {
    for (long i = 0; i < n; i++) {
      char p[4300];
      snprintf(p, sizeof p, "%s/slot-%ld", dir, i);
      int fd = open(p, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
      if (fd < 0) return -2; /* no slot files: unbounded, as before */
      if (flock(fd, LOCK_EX | LOCK_NB) == 0) return fd;
      close(fd);
    }
    if (!block) return -1;
    usleep(200000);
  }
}
static void slot_give(int fd) { if (fd >= 0) close(fd); }
#endif
static char **list_c(const char *dir, int *count) {
  char **v = 0;
  int n = 0, cap = 0;
  DIR *d = opendir(dir);
  struct dirent *e;
  if (!d) die(73, "compile: list", dir);
  while ((e = readdir(d)) != 0) {
    size_t len = strlen(e->d_name);
    if (len < 3 || strcmp(e->d_name + len - 2, ".c") != 0) continue;
    if (len > 6 && !strcmp(e->d_name + len - 6, ".one.c")) continue; /* made of the others (one_text) */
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

/* A SMALL MODULE IS ONE TEXT. The emitter parts every module's functions into five files beside the main one, so that a
 * large module's compiles run side by side. A module a compile session builds is one definition: MEASURED 2026-12-28 (this
 * box, cc-wasm-boot, 613 modules of three sessions) half of them hold under 5,230 B of C in all, nine of ten under 16,595,
 * and 600 were six compiler starts each. One of 33 KB: its six files 569 ms of compiler, one after another; as one text
 * 200 ms. So where all of a module's files are small they are compiled as one: the parts, then the main file, their one
 * header once. It stands beside them as <base>.one.c (list_c passes it by). A named build's files are its objects' keys
 * and stay apart. The limit: a larger module's parts are worth their starts, they compile side by side; the largest module
 * of those sessions had 83,678 B, all of them are under it.
 * One file must say what the several said. What a name twice in it does not refuse is a macro (it reaches the files after
 * its own) and a static variable with no value (two of one name are one variable): a part with either keeps the module
 * apart. Any other name twice is the compiler's error, and a text that does not compile is built in its parts. */
#define ONE_TEXT_BYTES (128 * 1024)
static int NO_ONE_TEXT;
static int one_says_same(const char *t, const char *end) {
  while (t < end) {
    const char *e = memchr(t, '\n', (size_t) (end - t));
    size_t L = (size_t) ((e ? e : end) - t);
    if (*t == '#') return 0;
    if (L > 7 && !memcmp(t, "static ", 7) && !memchr(t, '(', L) && !memchr(t, '=', L) && !memchr(t, '{', L)) return 0;
    t += L + 1;
  }
  return 1;
}
static int one_text(const char *cdir, char **srcs, int n) {
  static const char inc[] = "#include \"module.h\"\n";
  char out[4600], tmp[4700], *text = malloc(ONE_TEXT_BYTES + sizeof inc);
  size_t len = 0;
  int main_ = -1, ok = text != 0;
  for (int i = 0; ok && i < n; i++) if (strchr(srcs[i], '.') == strrchr(srcs[i], '.')) { ok = main_ < 0; main_ = i; }
  ok = ok && main_ >= 0;
  for (int k = 0; ok && k <= n; k++) {
    int i = k < n ? k : main_;
    char src[4600];
    size_t at = len, r;
    if (k < n && k == main_) continue;
    snprintf(src, sizeof src, "%s/%s", cdir, srcs[i]);
    FILE *f = fopen(src, "rb");
    if (!f) { ok = 0; break; }
    r = fread(text + len, 1, ONE_TEXT_BYTES + sizeof inc - len, f);
    fclose(f);
    len += r;
    if (r < sizeof inc - 1 || memcmp(text + at, inc, sizeof inc - 1)
        || !one_says_same(text + at + sizeof inc - 1, text + len)) { ok = 0; break; }
    if (at) { memmove(text + at, text + at + sizeof inc - 1, r - (sizeof inc - 1)); len -= sizeof inc - 1; }
    if (len > ONE_TEXT_BYTES) { ok = 0; break; }
  }
  if (ok) {
    snprintf(out, sizeof out, "%s/%.*s.one.c", cdir, (int) (strlen(srcs[main_]) - 2), srcs[main_]);
    snprintf(tmp, sizeof tmp, "%s.%ld", out, (long) getpid());
    FILE *f = fopen(tmp, "wb");
    ok = f != 0;
    if (f) { ok = fwrite(text, 1, len, f) == len; ok = fclose(f) == 0 && ok; }
    ok = ok && rename(tmp, out) == 0;
    if (!ok) remove(tmp);
  }
  if (ok) {
    for (int i = 0; i < n; i++) free(srcs[i]);
    srcs[0] = xstrdup(strrchr(out, '/') + 1);
  }
  free(text);
  return ok;
}

/* objcache: each file's object is looked up in, and published to, <cache>/.objects/<host>.<recipe8>. A named build's
 * files are self-contained, so a file's object is keyed by vsmod.h, the recipe and its text. An unnamed build's files
 * all include the module's own module.h, so its hash joins the key (`shared`): MEASURED before (2026-11-28, CP33e's
 * session image valuescript-dev.wasm, 211 MB of C in 11 files, ~6 min of cc on this 4-core box) the unnamed build
 * compiled into its scratch directory alone, so a build stopped part way kept nothing and every later one began again. */
static void compile_native(const char *cdir, const char *hostdir, const char *obj, const char *objcache, int shared) {
  char tmpdir[4600], tmpobj[4600], log[4700], hhex[65], rhex[65];
  char **srcs, **objs, **fin;
  int n, jobs, bad = -1, next = 0, running = 0, hits = 0, again = 0, kills = 0, one = 0;
  double t0 = now_ms(), t1;
  pid_t *pid;
  char *retried; /* 1: killed, to compile again alone; 2: compiled again */
  double *tstart, lastdone;
  int *slot;
  srcs = list_c(cdir, &n);
  if (n == 0) die(73, "compile: no C files in", cdir);
  if (shared && n > 1 && !NO_ONE_TEXT && one_text(cdir, srcs, n)) { n = 1; one = 1; }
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
  slot = malloc(n * sizeof *slot);
  if (slot) for (int i = 0; i < n; i++) slot[i] = -2;
  lastdone = now_ms();
  if (!objs || !fin || !pid || !retried || !tstart || !slot) die(71, "memory", "out of memory");
  if (objcache) {
    char h[4500];
    snprintf(h, sizeof h, "%s/vsmod.h", cdir);
    if (!sha_file(h, hhex)) die(73, "compile: the ABI header", h);
    if (shared) { /* an unnamed build: its files' module.h joins the key */
      char mh[4500], mhex[65], both[200];
      snprintf(mh, sizeof mh, "%s/module.h", cdir);
      if (!sha_file(mh, mhex)) die(73, "compile: the module header", mh);
      snprintf(both, sizeof both, "vsmod.h:%s\nmodule.h:%s\n", hhex, mhex);
      sha_str(both, hhex);
    }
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
        if (exists(po)) { objs[i] = xstrdup(po); hits++; packed++; }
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
#ifndef _WIN32
  grp_watch(pid, n);
#endif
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
#ifndef _WIN32
      slot[k] = slot_take(1);
#endif
      pid[k] = spawn_ex(argv, log, 0, 1);
      tstart[k] = now_ms();
      if (pid[k] < 0) { bad = k; break; }
      running++;
    }
    while (bad < 0 && again == 0 && next < n && running < jobs) {
      char src[4600], inc[4500];
      size_t len = strlen(srcs[next]) - 2;
      size_t m = (fin[next] ? strlen(fin[next]) : strlen(tmpdir) + len) + 32;
      if (objs[next]) { next++; continue; } /* from the object cache */
#ifndef _WIN32
      { /* a box slot, and beside running compiles the memory for one more; none running: wait for a slot */
        long mb = running > 0 ? mem_avail_mb() : 0;
        if (running > 0 && mb > 0 && mb < job_mb()) break;
        slot[next] = slot_take(running == 0);
        if (slot[next] == -1) break;
      }
#endif
      objs[next] = malloc(m);
      if (!objs[next]) die(71, "memory", "out of memory");
      if (fin[next]) snprintf(objs[next], m, "%s.tmp.%ld", fin[next], (long) getpid());
      else snprintf(objs[next], m, "%s/%.*s.o", tmpdir, (int) len, srcs[next]);
      snprintf(src, sizeof src, "%s/%s", cdir, srcs[next]);
      snprintf(inc, sizeof inc, "-I%s", cdir);
      char *argv[] = {(char *) cc_name(), COMP_FLAGS_AT(file_opt(src)), inc, src, "-o", objs[next], 0};
      pid[next] = spawn_ex(argv, log, 0, 1);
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
              kill(-pid[k], SIGTERM); /* its whole group: the driver and what it started (cc1, or cc-wasm-boot's wasmtime) */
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
#ifndef _WIN32
        slot_give(slot[k]);
        slot[k] = -2;
#endif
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
#ifndef _WIN32
  grp_watch(0, 0);
#endif
  t1 = now_ms();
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
#ifdef _WIN32
    /* CreateProcess caps a command line at 32767 chars; 1319 object paths are ~160 KB: gcc reads them from a response file */
    char rsp[4700], rspa[4710];
    snprintf(rsp, sizeof rsp, "%s/objects.rsp", tmpdir);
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
#else
    for (int i = 0; i < n; i++) argv[a++] = objs[i];
#endif
    argv[a++] = "-lm";
    argv[a] = 0;
    if (!run(argv, log, 0)) bad = n;
    free(argv);
  }
  if (bad >= 0) {
    fprintf(stderr, "vs-aot: %s failed (%s); log %s\n", bad < n ? "compile" : "link", bad < n ? srcs[bad] : tmpobj, log);
    for (int i = 0; i < n; i++) if (fin[i] && objs[i] && strcmp(objs[i], fin[i])) remove(objs[i]); /* a .tmp left */
    remove(tmpobj);
    if (one) { /* the module is sound where its parts are: they are built, and what one text said is kept */
      char said[4700];
      snprintf(said, sizeof said, "%s/one-text.log", hostdir);
      rename(log, said);
      fprintf(stderr, "vs-aot: %s: as one text it does not build (%s); its parts\n", CUR_MODULE, said);
      free(srcs[0]); free(objs[0]); free(fin[0]);
      free(srcs); free(objs); free(fin); free(pid); free(retried); free(tstart); free(slot);
      NO_ONE_TEXT = 1;
      compile_native(cdir, hostdir, obj, objcache, shared);
      NO_ONE_TEXT = 0;
      return;
    }
    exit(73);
  }
  if (rename(tmpobj, obj) != 0 && !exists(obj)) die(73, "link: publish", obj);
  for (int i = 0; i < n; i++) { if (objs[i] && !fin[i]) remove(objs[i]); free(srcs[i]); free(objs[i]); free(fin[i]); }
  remove(log);
#ifdef _WIN32
  { char rsp[4700]; snprintf(rsp, sizeof rsp, "%s/objects.rsp", tmpdir); remove(rsp); }
#endif
  rmdir(tmpdir);
  free(srcs); free(objs); free(fin); free(pid); free(retried); free(tstart);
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
    if (run(argv, log, 0) && exists(part)) {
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
static int fetch_from_store(const char *key, const char *rhex, const char *hostdir, const char *obj) {
  char rel[200];
  snprintf(rel, sizeof rel, "%s/" HOST ".%.8s/module.so", key, rhex);
  if (fetch_from_store_rel(rel, hostdir, obj)) return 1;
  /* official per-host prebuilts (toolchain/engine-prebuilt): keyed by module content and HOST only, so a fresh
   * clone with no cc and no matching recipe still finds the object */
  snprintf(rel, sizeof rel, "%s/" HOST "/module.so", key);
  return fetch_from_store_rel(rel, hostdir, obj);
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
/* THE PLAN (Q7, native first when the build is cheap): what a --build of the module would compile, nothing compiled —
 * "<to compile> <files>" on stdout, the files the object cache lacks and all of them, keyed as compile_native keys them
 * (an unnamed build's module.h joins the key). The front (src/vs/main/build.vs native-cheap?) runs the program native
 * first when few files are left to compile, else on the interpreter tier. */
static void plan_print(const char *cdir, const char *objcache, int shared) {
  char h[4500], hhex[65], rhex[65];
  char **srcs;
  int n, miss = 0;
  snprintf(h, sizeof h, "%s/vsmod.h", cdir);
  if (!sha_file(h, hhex)) die(73, "plan: the ABI header", h);
  if (shared) {
    char mh[4500], mhex[65], both[200];
    snprintf(mh, sizeof mh, "%s/module.h", cdir);
    if (!sha_file(mh, mhex)) die(73, "plan: the module header", mh);
    snprintf(both, sizeof both, "vsmod.h:%s\nmodule.h:%s\n", hhex, mhex);
    sha_str(both, hhex);
  }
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
      /* the emitter refused this module with this toolchain: deterministic, so not re-run on every launch */
      fprintf(stderr, "vs-aot: this module's build failed earlier (log %s); VS_AOT_RETRY=1 builds it again\n", failed);
      exit(72);
    }
    snprintf(failed, sizeof failed, "%s.toolarge/build.log", keydir);
    if (exists(failed) && !(retry && !strcmp(retry, "1"))) {
      char nat[4400];
      JVM_ONLY = 1;   /* a Java has come: it builds this one, whether its emitter is ready or not */
      if (native_translator(cache, tid, 0, nat, sizeof nat)) die_too_large(failed);
    }
    if (build == 2) note("vs-aot: emitting module %s %.12s (key %.12s) for its plan\n", CUR_MODULE, mhex, key);
    else note("vs-aot: building module %s %.12s (key %.12s) ahead of time\n", CUR_MODULE, mhex, key);
    emit_c(wasm, named ? names : 0, cache, keydir, tid);
    JVM_ONLY = 0;
  }
  {
    char cdir[4300];
    snprintf(cdir, sizeof cdir, "%s/c", keydir);
    snprintf(objcache, sizeof objcache, "%s/.objects/" HOST ".%.8s", cache, rhex);
    if (build == 2) { plan_print(cdir, objcache, !named); return 2; }
    compile_native(cdir, hostdir, obj, objcache, !named);
  }
  return 1;
}

/* ---- THE RECORDS' OBJECTS (`--records <list> <run list>`): `vs run` starts a program from its stored records ----
 * A line of the list is `<a record's module> <the sha256 its record gives it> <what the loader needs of it>`; the run list gets `objects <a shared object>` for each
 * object that holds one of them, then a line a record, `<the sha256 of its bytes> <what the loader needs>`, in the list's order.
 * The line `program` (the program's own file begins there) keeps its place.
 *
 * A record's native code is keyed by its bytes, whatever program names it: the store <cache>/.records/<toolchain, 16>/<HOST>.<recipe8>
 * holds batches, <id>.so beside <id>.sha, the records in it (vsmod_describe_<sha, 16> each). Only the records no batch holds are
 * compiled, together, as the next batch; its .sha is written after its .so, by a rename, so a build that is stopped leaves nothing that
 * is taken for whole. The records of a pack stand in <aot>/prebuilt/records/<HOST>, looked at first. */
typedef struct { char sha[65]; int so, next; } recobj_t;   /* next: the one before it of its hash, + 1 */
static recobj_t *ROBJ;
static int NROBJ, RHASH[1 << 16];
static char **RSO;
static int NRSO, *RSO_USED;
static unsigned rhash(const char *h) {
  unsigned v = 0;
  for (int i = 0; i < 4; i++) v = v << 4 | (unsigned) (h[i] <= '9' ? h[i] - '0' : h[i] - 'a' + 10);
  return v & 0xffff;
}
static int robj_find(const char *sha) {
  for (int i = RHASH[rhash(sha)]; i; i = ROBJ[i - 1].next) if (!memcmp(ROBJ[i - 1].sha, sha, 64)) return ROBJ[i - 1].so;
  return -1;
}
static void robj_add(const char *sha, int so) {
  if (robj_find(sha) >= 0) return;
  if (!(NROBJ & 1023) && !(ROBJ = realloc(ROBJ, sizeof *ROBJ * (size_t) (NROBJ + 1024)))) die(71, "memory", "out of memory");
  recobj_t *o = ROBJ + NROBJ++;
  memcpy(o->sha, sha, 64);
  o->sha[64] = 0;
  o->so = so;
  o->next = RHASH[rhash(sha)];
  RHASH[rhash(sha)] = NROBJ;
}
static void robj_batch(const char *dir, const char *id) {
  char p[4700], l[80];
  snprintf(p, sizeof p, "%s/%s.sha", dir, id);
  FILE *f = fopen(p, "r");
  if (!f) return;
  RSO = realloc(RSO, sizeof *RSO * (size_t) (NRSO + 1));
  RSO_USED = realloc(RSO_USED, sizeof *RSO_USED * (size_t) (NRSO + 1));
  snprintf(p, sizeof p, "%s/%s.so", dir, id);
  RSO[NRSO] = xstrdup(p);
  RSO_USED[NRSO] = 0;
  while (fgets(l, sizeof l, f)) if (strlen(l) == 65) { l[64] = 0; robj_add(l, NRSO); }
  fclose(f);
  NRSO++;
}
static void robj_store(const char *dir) {
  DIR *d = opendir(dir);
  struct dirent *e;
  if (!d) return;
  while ((e = readdir(d))) {
    size_t n = strlen(e->d_name);
    char id[300];
    if (n < 5 || n > 299 || strcmp(e->d_name + n - 4, ".sha")) continue;
    snprintf(id, sizeof id, "%.*s", (int) (n - 4), e->d_name);
    robj_batch(dir, id);
  }
  closedir(d);
}
static int jobs_default(void);
/* THE LIST'S C BY SEVERAL NATIVE TRANSLATORS AT ONCE, each given whole files' worth of the records at paths (no two the same) and a
 * directory of its own, whose r000.c ... take their numbers in cdir: the files one translator makes of the whole list, byte for
 * byte. One is single-threaded: MEASURED (2026-12-27, x86_64, 4 cores) 1,371 records 5,786-5,993 ms by one. 1 made, 0 not (log) */
#define RECORDS_A_FILE 64   /* ModC.Records.GROUP */
static int records_native(const char *nat, const char *tmp, const char *cdir, char **paths, int n, const char *log, int *killed) {
  int files = (n + RECORDS_A_FILE - 1) / RECORDS_A_FILE, jobs = jobs_default(), ok = 1;
  if (jobs > files) jobs = files;
  struct { char list[4700], dir[4700]; pid_t pid; } *w = calloc((size_t) jobs, sizeof *w);
  if (!w) die(71, "memory", "out of memory");
  for (int j = 0; j < jobs; j++) {
    int a = (int) ((long) files * j / jobs) * RECORDS_A_FILE, z = (int) ((long) files * (j + 1) / jobs) * RECORDS_A_FILE;
    char nl[4800], nc[4800];
    snprintf(w[j].list, sizeof w[j].list, "%s/list.%d", tmp, j);
    snprintf(w[j].dir, sizeof w[j].dir, "%s/c.%d", tmp, j);
    mkdirs(w[j].dir);
    FILE *f = fopen(w[j].list, "w");
    if (!f) die(73, "records: the list", w[j].list);
    for (int i = a; i < z && i < n; i++) fprintf(f, "%s\n", paths[i]);
    if (fclose(f)) die(73, "records: the list", w[j].list);
    char *av[] = {(char *) nat, "--records", (char *) native_path(w[j].list, nl, sizeof nl), (char *) native_path(w[j].dir, nc, sizeof nc), 0};
    w[j].pid = spawn(av, log, 1);
  }
  for (int j = 0; j < jobs; j++) {
    int a = (int) ((long) files * j / jobs), z = (int) ((long) files * (j + 1) / jobs), done = wait_ok(w[j].pid);
    if (!done && last_signal && !log_has(log, NATIVE_OOM)) {   /* the kernel's doing, not the records': once more, by itself */
      char nl[4800], nc[4800];
      char *av[] = {(char *) nat, "--records", (char *) native_path(w[j].list, nl, sizeof nl), (char *) native_path(w[j].dir, nc, sizeof nc), 0};
      done = run_kill_retry(av, log, killed);
    }
    ok = ok && done;
    for (int k = a; ok && k <= z; k++) {   /* and no file more than it was given */
      char p[4800], q[4800];
      snprintf(p, sizeof p, "%s/r%03d.c", w[j].dir, k - a);
      snprintf(q, sizeof q, "%s/r%03d.c", cdir, k);
      if (k < z ? rename(p, q) != 0 : exists(p)) { logf_(log, "vs-aot: the translator did not make the files asked of it: %s%.0f\n", p, 0); ok = 0; }
    }
  }
  free(w);
  return ok;
}
/* the records at paths[0..n) compiled as one batch of the store */
static void records_build(const char *cache, const char *tid, const char *rhex, const char *dir, char **paths, char (*shas)[65], int n) {
  char id[65], tmp[4600], cdir[4650], log[4700], list[4700], nat[4400], jar[4400], cls[4400], so[4700], p[4800], q[4800], hdr[4400], objcache[4300];
  int native = 0, killed = 0;
  sha256 s;
  sha_init(&s);
  for (int i = 0; i < n; i++) sha_update(&s, shas[i], 64);
  sha_hex(&s, id);
  id[32] = 0;
  mkdirs(dir);
  snprintf(tmp, sizeof tmp, "%s/%s.tmp.%ld", dir, id, (long) getpid());
  snprintf(cdir, sizeof cdir, "%s/c", tmp);
  mkdirs(cdir);
  snprintf(log, sizeof log, "%s/build.log", tmp);
  snprintf(list, sizeof list, "%s/list", tmp);
  FILE *f = fopen(list, "w");
  if (!f) die(73, "records: the list", list);
  for (int i = 0; i < n; i++) {
    char is[65];
    if (!sha_file(paths[i], is)) die(66, "a record's module", paths[i]);
    if (strcmp(is, shas[i])) die(66, "a record's module is not the one its record names", paths[i]);
    fprintf(f, "%s\n", paths[i]);
  }
  if (fclose(f)) die(73, "records: the list", list);
  double t = now_ms();
  snprintf(CUR_MODULE, sizeof CUR_MODULE, "%d definitions", n);
  int ok = emitter_ready(cache, tid, NULL, log, nat, sizeof nat, &native, jar, sizeof jar, cls, sizeof cls, &killed);
  if (ok) {
    const char *java = getenv("JAVA");
    char cp[9000], xmx[32];
    snprintf(xmx, sizeof xmx, "-Xmx%ldm", emit_heap_mb());
    snprintf(cp, sizeof cp, "%s" VS_CP_SEP "%s", cls, jar);
    char *av[] = {(char *) (java && *java ? java : "java"), "-Xss64m", xmx, EMIT_JVM_FLAGS, "-cp", cp, "spike.modc.ModC", "--records", list, cdir, 0};
    ok = native ? records_native(nat, tmp, cdir, paths, n, log, &killed) : run_kill_retry(av, log, &killed);
  }
  if (!ok) {
    fprintf(stderr, "vs-aot: the C of %d definitions could not be made; log %s\n", n, log);
    exit(72);
  }
  snprintf(hdr, sizeof hdr, "%s/vsmod.h", aot_dir());
  snprintf(p, sizeof p, "%s/vsmod.h", cdir);
  if (!copy_file(hdr, p)) die(72, "records: the ABI header", hdr);
  note("vs-aot: %d definitions as C in %.0f ms\n", n, now_ms() - t);
  snprintf(so, sizeof so, "%s/%s.so", dir, id);
  snprintf(objcache, sizeof objcache, "%s/.objects/" HOST ".%.8s", cache, rhex);
  compile_native(cdir, dir, so, objcache, 0);
  snprintf(p, sizeof p, "%s/sha", tmp);
  f = fopen(p, "w");
  if (!f) die(73, "records: publish", p);
  for (int i = 0; i < n; i++) fprintf(f, "%s\n", shas[i]);
  if (fclose(f)) die(73, "records: publish", p);
  snprintf(q, sizeof q, "%s/%s.sha", dir, id);
  if (rename(p, q)) die(73, "records: publish", q);
  rm_rf(tmp);
  robj_batch(dir, id);
}
/* THE CORE'S OWN LINES: a definition the ready-made core holds is one of the list's by its content (everything after its
 * path), one for one. A table of their texts with a count each. */
typedef struct { char *body; int left, next; } CoreLine;
static CoreLine *CORE;
static int NCORE, *COREH;
#define CORE_BUCKETS 65536
static unsigned text_hash(const char *s) {
  unsigned h = 2166136261u;
  for (; *s; s++) h = (h ^ (unsigned char) *s) * 16777619u;
  return h & (CORE_BUCKETS - 1);
}
static CoreLine *core_line(const char *body) {
  if (COREH) for (int i = COREH[text_hash(body)]; i; i = CORE[i - 1].next) if (!strcmp(CORE[i - 1].body, body)) return &CORE[i - 1];
  return 0;
}
static void core_read(const char *path) {
  char *l = 0;
  size_t cap = 0;
  FILE *f = fopen(path, "r");
  if (!f) die(66, "the ready-made core's list", path);
  if (!COREH && !(COREH = calloc(CORE_BUCKETS, sizeof *COREH))) die(71, "memory", "out of memory");
  while (getline(&l, &cap, f) > 0) {
    l[strcspn(l, "\n")] = 0;
    char *b = strstr(l, ".wasm ");
    if (!b) { if (*l) die(66, "a line of the ready-made core's list", l); continue; }
    b += 6;
    CoreLine *c = core_line(b);
    if (c) { c->left++; continue; }
    if (!(NCORE & 1023) && !(CORE = realloc(CORE, sizeof *CORE * (size_t) (NCORE + 1024)))) die(71, "memory", "out of memory");
    unsigned h = text_hash(b);
    CORE[NCORE] = (CoreLine) {xstrdup(b), 1, COREH[h]};
    COREH[h] = ++NCORE;
  }
  fclose(f);
  free(l);
}

static int records_main(const char *listp, const char *outp) {
  char cache[4096], tid[65], rhex[65], dir[4400], pre[4400], tmpo[4500];
  char *l = 0, *root = 0, **paths = 0, **rest = 0, **miss = 0, (*sha)[65] = 0, (*msha)[65] = 0;
  size_t cap = 0;
  int n = 0, nm = 0, own = -1, form = 0;
  FILE *f = fopen(listp, "r");
  if (!f) die(66, "the records' list", listp);
  while (getline(&l, &cap, f) > 0) {
    l[strcspn(l, "\n")] = 0;
    if (!strcmp(l, "program")) { own = n; continue; }
    if (!strncmp(l, "root ", 5)) { free(root); root = xstrdup(l + 5); continue; }
    if (!strncmp(l, "core ", 5)) { core_read(l + 5); continue; }
    char *sp = strstr(l, ".wasm ");   /* a path may hold a space: it ends at its .wasm */
    if (sp) sp += 5;
    if (!sp || strlen(sp) < 67 || sp[65] != ' ') { if (*l) die(66, "a line of the records' list", l); continue; }
    if (!(n & 1023)) {
      paths = realloc(paths, sizeof *paths * (size_t) (n + 1024));
      rest = realloc(rest, sizeof *rest * (size_t) (n + 1024));
      sha = realloc(sha, sizeof *sha * (size_t) (n + 1024));
      if (!paths || !rest || !sha) die(71, "memory", "out of memory");
    }
    CoreLine *held = core_line(sp + 1);
    if (held && held->left > 0) { held->left--; continue; }
    *sp = 0;
    paths[n] = malloc((root ? strlen(root) + 1 : 0) + strlen(l) + 1);
    if (!paths[n]) die(71, "memory", "out of memory");
    sprintf(paths[n], "%s%s%s", root ? root : "", root ? "/" : "", l);
    if (sp[67] == ' ' && (sp[66] == '0' || sp[66] == '2')) {   /* a statement is numbered by its place among those that are left */
      char *more = strchr(sp + 68, ' ');
      if (!more) die(66, "a line of the records' list", l);
      rest[n] = malloc(strlen(more) + 16);
      if (!rest[n]) die(71, "memory", "out of memory");
      sprintf(rest[n], "%c %d%s", sp[66], ++form, more);
    } else rest[n] = xstrdup(sp + 66);
    memcpy(sha[n], sp + 1, 64);
    sha[n][64] = 0;
    n++;
  }
  fclose(f);
  free(l);
  for (int i = 0; i < NCORE; i++) if (CORE[i].left) { fprintf(stderr, "vs-aot: the ready-made core holds a definition the program does not: %s\n", CORE[i].body); return 68; }
  cache_dir(cache, sizeof cache);
  toolchain_id(tid);
  recipe_hash(rhex);
  snprintf(pre, sizeof pre, "%s/prebuilt/records/" HOST, aot_dir());
  snprintf(dir, sizeof dir, "%s/.records/%.16s/" HOST ".%.8s", cache, tid, rhex);
  robj_store(pre);
  robj_store(dir);
  miss = malloc(sizeof *miss * (size_t) (n + 1));
  msha = malloc(sizeof *msha * (size_t) (n + 1));
  if (!miss || !msha) die(71, "memory", "out of memory");
  int have = NROBJ;
  for (int i = 0; i < n; i++)
    if (robj_find(sha[i]) == -1) { memcpy(msha[nm], sha[i], 65); miss[nm++] = paths[i]; robj_add(sha[i], -2); }   /* asked for once */
  if (nm) {
    const char *noc = getenv("VS_AOT_NO_COMPILE");
    if (noc && noc[0] && strcmp(noc, "0")) { fprintf(stderr, "vs-aot: VS_AOT_NO_COMPILE: %d definitions have no object; refusing to compile\n", nm); return 69; }
    NROBJ = have;   /* the asked-for marks away again: the batch's own rows answer */
    memset(RHASH, 0, sizeof RHASH);
    for (int i = 0; i < have; i++) { unsigned h = rhash(ROBJ[i].sha); ROBJ[i].next = RHASH[h]; RHASH[h] = i + 1; }
    records_build(cache, tid, rhex, dir, miss, msha, nm);
  }
  for (int i = 0; i < n; i++) {
    int k = robj_find(sha[i]);
    if (k < 0) die(73, "no object of", paths[i]);
    RSO_USED[k] = 1;
  }
  snprintf(tmpo, sizeof tmpo, "%s.tmp.%ld", outp, (long) getpid());
  if (!(f = fopen(tmpo, "w"))) die(73, "the run list", tmpo);
  for (int k = 0; k < NRSO; k++) if (RSO_USED[k]) fprintf(f, "objects %s\n", RSO[k]);
  for (int i = 0; i <= n; i++) {
    if (i == own) fputs("program\n", f);
    if (i < n) fprintf(f, "%s %s\n", sha[i], rest[i]);
  }
  if (fclose(f) || rename(tmpo, outp)) die(73, "the run list", outp);
  printf("%d %d\n", n, nm);   /* the definitions of the program, and how many were compiled now */
  return 0;
}

/* ---- THE LAYER'S MODULES (`--lift <stream> <directory>`), for the pack's library of them (vs-embed-native.c THE PACK'S LIBRARY)
 * Each module of the stream's bundle (its `places`: offset and length) with its leaf addresses open (vs-lift.h), those that are
 * equal once, as <directory>/<sha256>.wasm, and <directory>/list, a line each as `--records` reads it. Factory work: a launch
 * never runs it. */
static int text_cmp(const void *a, const void *b) { return strcmp(*(char *const *) a, *(char *const *) b); }
static char *read_whole(const char *path, long *n) {
  FILE *f = fopen(path, "rb");
  char *b = 0;
  if (!f) return 0;
  if (!fseek(f, 0, SEEK_END) && (*n = ftell(f)) >= 0 && !fseek(f, 0, SEEK_SET) && (b = malloc((size_t) *n + 1)) != 0) {
    if (fread(b, 1, (size_t) *n, f) != (size_t) *n) { free(b); b = 0; } else b[*n] = 0;
  }
  fclose(f);
  return b;
}
static int lift_main(const char *stream, const char *out) {
  char p[4600], *text, *save = 0, **names = 0;
  long bn, tn;
  int n = 0, kept = 0;
  snprintf(p, sizeof p, "%s/eve.vsrb", stream);
  uint8_t *b = (uint8_t *) read_whole(p, &bn);
  if (!b) die(66, "the layer's bundle", p);
  snprintf(p, sizeof p, "%s/places", stream);
  if (!(text = read_whole(p, &tn))) die(66, "the layer's places", p);
  mkdirs(out);
  for (char *l = strtok_r(text, "\n", &save); l; l = strtok_r(0, "\n", &save)) {
    long at, len;
    int32_t *vals;
    int nv;
    size_t on = 0;
    char hex[65];
    sha256 s;
    if (sscanf(l, "%ld %ld", &at, &len) != 2 || at < 0 || len < 8 || at + len > bn) die(66, "a line of the layer's places", l);
    uint8_t *o = vs_lift(b + at, (size_t) len, &on, &vals, &nv);
    if (nv < 0) die(66, "a module of the layer this reader does not know", l);
    sha_init(&s);
    sha_update(&s, o ? o : b + at, o ? on : (size_t) len);
    sha_hex(&s, hex);
    snprintf(p, sizeof p, "%s/%s.wasm", out, hex);
    if (!exists(p)) {
      FILE *f = fopen(p, "wb");
      if (!f || fwrite(o ? o : b + at, 1, o ? on : (size_t) len, f) != (o ? on : (size_t) len) || fclose(f)) die(73, "a module of the layer", p);
      if (!(kept & 1023) && !(names = realloc(names, sizeof *names * (size_t) (kept + 1024)))) die(71, "memory", "out of memory");
      names[kept++] = xstrdup(hex);
    }
    free(o);
    free(vals);
    n++;
  }
  qsort(names, (size_t) kept, sizeof *names, text_cmp);
  snprintf(p, sizeof p, "%s/list", out);
  FILE *f = fopen(p, "w");
  if (!f) die(73, "the list", p);
  for (int i = 0; i < kept; i++) fprintf(f, "%s/%s.wasm %s 1 0 layer\n", out, names[i], names[i]);
  if (fclose(f)) die(73, "the list", p);
  printf("%d %d\n", n, kept);
  return 0;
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
    fprintf(stderr, "usage: vs-aot <module.wasm> [args...] | --build <module.wasm> | --objects <module.wasm> | --built <module.wasm> | --records <list> <run list> | --lift <stream> <directory> | --plan <module.wasm> | --jar | --law | --toolchain-id\n"
                    "  host " HOST ", loader %s, sources %s\n", loader, aot_dir());
    return argc < 2 ? 64 : 0;
  }
  if (!strcmp(argv[1], "--translator-id")) { /* the interpreter translator's id (ModI's key, no-java-newprog) */
    char trid[65], **srcs = 0;
    int nsrc = 0;
    translator_id(trid, &srcs, &nsrc);
    printf("%s\n", trid);
    return 0;
  }
  if (!strcmp(argv[1], "--toolchain-id")) {
    toolchain_id(tid);
    printf("%s\n", tid);
    return 0;
  }
  if (!strcmp(argv[1], "--emitter")) return emitter_say();
  if (!strcmp(argv[1], "--law")) { /* the cache law, for a host that builds into the same cache (vs-embed-native):
                                     the toolchain id, the cache directory, the host-recipe directory's name */
    char cache[4096], rhex[65];
    toolchain_id(tid);
    cache_dir(cache, sizeof cache);
    recipe_hash(rhex);
    printf("%s\n%s\n" HOST ".%.8s\n", tid, cache, rhex);
    return 0;
  }
  if (!strcmp(argv[1], "--jar")) { /* the pinned Endive jar, fetched and checked once: its path (aot/build uses it) */
    char cache[4096], jar[4400], log[4200];
    cache_dir(cache, sizeof cache);
    snprintf(log, sizeof log, "%s/.toolchain/jar.log", cache);
    mkdirs(cache);
    if (!ensure_jar(cache, jar, sizeof jar, log)) die(72, "jar (log)", log);
    printf("%s\n", jar);
    return 0;
  }
  if (!strcmp(argv[1], "--ir")) { /* the interpreter's translation of the module, cached by content: print its path */
    char ir[4600];
    if (argc != 3) die(64, "usage", "vs-aot --ir <module.wasm>");
    ir_object(argv[2], ir, sizeof ir);
    printf("%s\n", ir);
    return 0;
  }
  if (!strcmp(argv[1], "--lift")) {
    if (argc != 4) die(64, "usage", "vs-aot --lift <stream> <directory>");
    return lift_main(argv[2], argv[3]);
  }
  if (!strcmp(argv[1], "--records")) {
    if (argc != 4) die(64, "usage", "vs-aot --records <list> <run list>");
    return records_main(argv[2], argv[3]);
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
      char keydir[4400], cdir[4500], hhex[65], h[4600], mh[4600], pre[4700];
      if (strlen(e->d_name) != 64 || strspn(e->d_name, "0123456789abcdef") != 64) continue;
      snprintf(keydir, sizeof keydir, "%s/%s", cache, e->d_name);
      snprintf(cdir, sizeof cdir, "%s/c", keydir);
      snprintf(h, sizeof h, "%s/vsmod.h", cdir);
      snprintf(mh, sizeof mh, "%s/module.h", cdir);
      if (!sha_file(h, hhex)) continue;
      int shared = exists(mh);
      if (shared) { char mhex[65], both[200]; if (!sha_file(mh, mhex)) continue; snprintf(both, sizeof both, "vsmod.h:%s\nmodule.h:%s\n", hhex, mhex); sha_str(both, hhex); }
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
        if (!exists(obj)) compile_native(cdir, hostdir, obj, objcache, shared);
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
             || !strcmp(argv[lo], "--plain")) lo++;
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
