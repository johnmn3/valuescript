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
 *                                          <key>.failed with its log and not retried unless VS_AOT_RETRY=1 — but a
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
#define HOST VS_OS "-" VS_ARCH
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
static pid_t spawn(char *const argv[], const char *log, int without_java_opts) {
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
  rc = posix_spawnp(&pid, argv[0], &fa, 0, argv, env);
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
/* run, without the java options, once more when the kernel killed it (the OOM killer's SIGKILL under memory pressure);
 * *killed is set when the last try died by a signal: no fault of the module, so its build is not kept as failed */
static int run_kill_retry(char *const argv[], const char *log, int *killed) {
  for (int t = 0;; t++) {
    int st;
    pid_t pid = spawn(argv, log, 1);
    if (pid < 0) return 0;
    while (waitpid(pid, &st, 0) < 0)
      if (errno != EINTR) return 0;
    if (!WIFSIGNALED(st)) return WIFEXITED(st) && WEXITSTATUS(st) == 0;
    if (t == 1) { *killed = last_signal = WTERMSIG(st); return 0; } /* the signal, for the .killed message (Batch C merge) */
    logf_(log, "vs-aot: %s was killed by a signal; running it again%.0f\n", argv[0], 0);
  }
}

/* ---- the C emitter's heap: an explicit -Xmx (spawn strips JAVA_TOOL_OPTIONS, so it cannot come from there) ----
 * ModC under the JVM's default heap (a quarter of the RAM) reached 2.6-3.0 GB RSS on the kernel module and was taken
 * by the OOM killer twice (walk 7, Batch C, 2026-11-30 17:33 and 18:02 ET). Its -Xmx is VS_AOT_EMIT_HEAP_MB when set;
 * else half of MemAvailable, at least EMIT_HEAP_FLOOR_MB and at most EMIT_HEAP_CEIL_MB. The floor is what the largest
 * module emitted here needs, with margin (the Batch C kernel, 19,442,328 B, measured 18:10 ET: -Xmx1024m ran out of heap, 1280m passed at 1,499 MB peak RSS, 2048m at 2,011 MB; the JVM's default, G1 with a quarter of the RAM, peaked at 2,867 MB): below it the emit cannot finish, so a smaller heap would only
 * trade the OOM killer for an OutOfMemoryError. The serial collector keeps the RSS close to the heap. A heap that runs
 * out ends the JVM at once (ExitOnOutOfMemoryError: no hang), vs-aot says so and how to raise it, and the build is
 * not kept as <key>.failed (the heap, not the module, was short). Test: test/emit-heap.c. */
#define EMIT_HEAP_FLOOR_MB 2048
#define EMIT_HEAP_CEIL_MB 4096
#define EMIT_JVM_FLAGS "-XX:+UseSerialGC", "-XX:+ExitOnOutOfMemoryError"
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
static int jvm_reachable(void) {
  const char *j = getenv("JAVA");
  if (j && *j) return 1;
  const char *path = getenv("PATH");
  if (!path) return 0;
  for (const char *p = path; *p;) {
    const char *q = strchr(p, VS_PATH_LIST_SEP); /* win32: ';'; access is vs_access and finds java.exe */
    size_t L = q ? (size_t) (q - p) : strlen(p);
    char c[4200];
    if (L && L < 4096) {
      snprintf(c, sizeof c, "%.*s/java", (int) L, p);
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
static int native_translator(const char *cache, const char *tid, char *out, size_t n) {
  const char *given = getenv("VS_AOT_MODC");
  if (given && *given) { snprintf(out, n, "%s", given); return access(out, X_OK) == 0; }
  if (jvm_reachable()) return 0;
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

/* ---- tier 3: the module compiler (Endive + the C emitter) -> the universal C ---- */
static void emit_c(const char *wasm, const char *names, const char *cache, const char *keydir, const char *tid) {
  char tc[4200], lib[4300], jar[4400], src[4300], srchex[65], cls[4400], clsclass[4500],
       clstmp[4500], lock[4300], tmp[4300], cdir[4400], log[4400], modc[4500], hdr[4400], hdrcp[4500], build[4500],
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
  int ok = 1;
  char nat[4400];
  int native = native_translator(cache, tid, nat, sizeof nat);   /* no JVM: ModC as a native executable */
  if (!native && !ensure_jar(cache, jar, sizeof jar, log)) ok = 0;
  /* the emitter's classes, compiled once per source into the toolchain, published by rename */
  snprintf(src, sizeof src, "%s/../emit-c/spike/modc", aot_dir());
  snprintf(modc, sizeof modc, "%s/ModC.java", src);
  char enc[4400];
  encoding_patch(enc, sizeof enc);
  if (ok) { /* the classes' directory is named by both sources: the emitter and its Endive patch */
    char a[65], e[65], both[200];
    if (!sha_file(modc, a) || !sha_file(enc, e)) { ok = 0; logf_(log, "vs-aot: no emitter source %s%.0f\n", modc, 0); }
    else { snprintf(both, sizeof both, "%s\n%s\n", a, e); sha_str(both, srchex); }
  }
  if (ok && !native) {
    snprintf(cls, sizeof cls, "%s/emit-c-%.16s", tc, srchex);
    snprintf(clsclass, sizeof clsclass, "%s/spike/modc/ModC.class", cls);
    if (!exists(clsclass)) {
      const char *javac = getenv("JAVAC");
      t = now_ms();
      snprintf(clstmp, sizeof clstmp, "%s.tmp.%ld", cls, (long) getpid());
      rm_rf(clstmp);
      mkdirs(clstmp);
      char *argv[] = {(char *) (javac && *javac ? javac : "javac"), "-nowarn", "-encoding", "UTF-8", "-cp", jar,
                      "-d", clstmp, modc, enc, 0};
      if (!run_kill_retry(argv, log, &killed)) { ok = 0; logf_(log, "vs-aot: javac of %s failed%.0f\n", modc, 0); }
      else {
        if (!exists(cls)) rename(clstmp, cls);
        rm_rf(clstmp);
        logf_(log, "vs-aot: the emitter's classes compiled (%s), %.0f ms\n", cls, now_ms() - t);
      }
    }
  }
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
    if (native) fprintf(stderr, "vs-aot: no JVM: emitting with the native module compiler %s\n", nat);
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
  rm_rf(failed);
  mkdirs(failed);
  snprintf(failedlog, sizeof failedlog, "%s/build.log", failed);
  copy_file(log, failedlog);
  rm_rf(tmp);
  unlock(lock);
  fprintf(stderr, "vs-aot: build failed after %.0f ms; log %s\n", now_ms() - t0, failedlog);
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
    if (!exists(cls)) rename(clstmp, cls);
    rm_rf(clstmp);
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
#define COMP_FLAGS (char *) aot_opt(), "-fPIC", "-ffunction-sections", "-fdata-sections", "-fvisibility=hidden", GUARD, "-w", "-c"
/* THE THIN LINK (T7, 2026-12-05): ON by default under the pinned clang.wasm + lld.wasm (cc-wasm-boot), as distributed
 * ThinLTO: each file compiles to bitcode (-flto=thin, cached per file as before), lld writes one index per object
 * (--thinlto-index-only, no code generated: < 1 s for 563 files on one core), and each object's backend — its own
 * code plus the small functions it imports from the other files — is its own clang process, `jobs` at a time, cached
 * by its index (THE BACKEND CACHE, compile_native). lld's in-process thin link was the earlier T7 shape: MEASURED
 * 2026-12-02 under lld.wasm (no threads in WASI) 259 s for the same 563 files, so a first build minutes slower;
 * distributed, the backends run on every core. MEASURED 2026-12-05 (box, 8-core Xeon, cc-wasm-boot, prim_rows' 563
 * files, 8 at a time): -O2 per file 17.9 s; thin 10.3 s bitcode + 0.5 s index + 24.5 s backends at import limit 30
 * (39.7 s at LLVM's default 100); the 31 rows' native geomean ×0.840 of -O2 at 30, ×0.806 at 100, ×0.938 at 10
 * (docs/receipts/t7-thin-lto/). VS_AOT_LTO=0 is the per-file build; VS_AOT_LTO=thin asks for it under any other
 * clang + lld ($CC); VS_AOT_LTO_IMPORT=<n> the import limit (instructions). Off under -O0, on Windows (lld-link's
 * spelling is another), under any other compiler, and by default off Linux (macOS: VS_AOT_LTO=thin, not yet measured).
 * In the recipe when on, so bitcode and its module.so have their own keys and directories. */
static int aot_lto(void) {
#ifdef _WIN32
  return 0;
#else
  const char *o = getenv("VS_AOT_LTO");
  if ((o && !strcmp(o, "0")) || !strcmp(aot_opt(), "-O0")) return 0;
  if (o && !strcmp(o, "thin")) return 1;
#ifndef __linux__
  return 0; /* on by default only where measured (ELF lld); macOS asks with VS_AOT_LTO=thin until ld64.lld's run is */
#endif
  const char *c = cc_name(), *b = strrchr(c, '/');
  b = b ? b + 1 : c;
  return !strcmp(b, "cc-wasm-boot");
#endif
}
static int aot_lto_import(void) {
  const char *o = getenv("VS_AOT_LTO_IMPORT");
  long n = o && *o ? strtol(o, 0, 10) : 30;
  return n >= 0 && n < 100000 ? (int) n : 30;
}
#if defined(__APPLE__)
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
        if (i) snprintf(ver, sizeof ver, "%s %s", kind, v);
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
#if defined(__APPLE__)
           "-shared -undefined dynamic_lookup"
#elif defined(_WIN32)
           "-shared -Wl,--exclude-all-symbols win32/vsmod_win32_shim.c win32/vsmod.def"
#else
           "-shared"
#endif
  );
  if (aot_lto()) { size_t L = strlen(line); snprintf(line + L, sizeof line - L, "lto thin import %d\n", aot_lto_import()); }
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
/* the object cache's key of one self-contained file: sha256 of the ABI header it includes, the recipe and its text */
static int obj_key(const char *src, const char *hhex, const char *rhex, char out[65]) {
  FILE *f = fopen(src, "rb");
  unsigned char buf[65536];
  size_t k;
  char head[300];
  sha256 s;
  if (!f) return 0;
  sha_init(&s);
  snprintf(head, sizeof head, "vsmod.h:%s\nrecipe:%s\n", hhex, rhex);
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
 * files are self-contained, so a file's object is keyed by vsmod.h, the recipe and its text. An unnamed build's files
 * all include the module's own module.h, so its hash joins the key (`shared`): MEASURED before (2026-11-28, CP33e's
 * session image valuescript-dev.wasm, 211 MB of C in 11 files, ~6 min of cc on this 4-core box) the unnamed build
 * compiled into its scratch directory alone, so a build stopped part way kept nothing and every later one began again. */
#ifndef _WIN32
/* sha256 of a file's bytes into s (0: unreadable; a missing .imports file is read as empty by the caller) */
static int sha_add_file(sha256 *s, const char *path) {
  FILE *f = fopen(path, "rb");
  unsigned char buf[65536];
  size_t k;
  if (!f) return 0;
  while ((k = fread(buf, 1, sizeof buf, f)) > 0) sha_update(s, buf, k);
  fclose(f);
  return 1;
}
/* THE THIN LINK's two steps after the bitcode (aot_lto): lld's index of the n objects, then one backend per object,
 * `jobs` at a time. *nat_out gets the n native objects to link (each malloc'd), *cached_out which of them are the
 * backend cache's (kept) rather than tmpdir's (removed after the link). -1, or the failing object's index (n: the
 * index link).
 * THE BACKEND CACHE: <objcache>/thin/<key>.o, key = sha256 of the recipe, the object's own name (its bitcode's key)
 * and the bytes of its index and its .imports list. A backend's output is decided by its bitcode and what its index
 * says (the functions it imports, by module path and module hash, and the whole-link facts about its symbols), so an
 * unchanged index over an unchanged object is the same code: after one file of a program changes, only the backends
 * whose index changed run again. */
static int thin_backends(int n, char **objs, const char *tmpdir, const char *objcache, const char *rhex, const char *log,
                         int jobs, char ***nat_out, char **cached_out, int *hits_out) {
  char idxdir[4700], bedir[4600], prefix[4700], pre_flag[9600], lim[64], idxso[4800];
  char **nat = calloc((size_t) n, sizeof *nat), *cached = calloc((size_t) n, 1);
  pid_t *pid = calloc((size_t) n, sizeof *pid);
  char *again = calloc((size_t) n, 1);
  int bad = -1, hits = 0;
  if (!nat || !cached || !pid || !again) die(71, "memory", "out of memory");
  *nat_out = nat;
  *cached_out = cached;
  snprintf(idxdir, sizeof idxdir, "%s/idx", tmpdir);
  rm_rf(idxdir);
  mkdirs(idxdir);
  { /* every object lies in one directory (the object cache's, or tmpdir with no cache): its index goes to idxdir */
    const char *sl = strrchr(objs[0], '/');
    size_t L = sl ? (size_t) (sl - objs[0]) + 1 : 0;
    snprintf(prefix, sizeof prefix, "%.*s", (int) L, objs[0]);
    for (int i = 1; i < n; i++)
      if (strncmp(objs[i], prefix, L) || strchr(objs[i] + L, '/')) {
        fprintf(stderr, "vs-aot: the thin link: %s is not in %s\n", objs[i], prefix);
        return n;
      }
  }
  snprintf(pre_flag, sizeof pre_flag, "-Wl,--thinlto-prefix-replace=%s;%s/", prefix, idxdir);
  snprintf(lim, sizeof lim, "-Wl,-mllvm,-import-instr-limit=%d", aot_lto_import());
  snprintf(idxso, sizeof idxso, "%s/index.so", idxdir);
  {
    char **argv = calloc((size_t) n + 24, sizeof *argv);
    int a = 0;
    if (!argv) die(71, "memory", "out of memory");
    argv[a++] = (char *) cc_name();
    { char *lf[] = {LINK_FLAGS}; for (size_t k = 0; k < sizeof lf / sizeof *lf; k++) argv[a++] = lf[k]; }
    argv[a++] = "-flto=thin";
    argv[a++] = (char *) aot_opt();
    argv[a++] = "-Wl,--thinlto-index-only";
    argv[a++] = "-Wl,--thinlto-emit-imports-files";
    argv[a++] = pre_flag;
    argv[a++] = lim;
    argv[a++] = "-o";
    argv[a++] = idxso;
    for (int i = 0; i < n; i++) argv[a++] = objs[i];
    argv[a++] = "-lm";
    argv[a] = 0;
    int ok = run(argv, log, 0);
    free(argv);
    if (!ok) return n;
  }
  if (objcache) { snprintf(bedir, sizeof bedir, "%s/thin", objcache); mkdirs(bedir); }
  /* the keys, and the hits */
  for (int i = 0; i < n; i++) {
    const char *base = objs[i] + strlen(prefix);
    char idx[4800], imp[4800], key[65];
    snprintf(idx, sizeof idx, "%s/%s.thinlto.bc", idxdir, base);
    snprintf(imp, sizeof imp, "%s/%s.imports", idxdir, base);
    if (!exists(idx)) { fprintf(stderr, "vs-aot: the thin link wrote no index for %s\n", objs[i]); return i; }
    size_t m = (objcache ? strlen(bedir) : strlen(tmpdir)) + strlen(base) + 96;
    nat[i] = malloc(m);
    if (!nat[i]) die(71, "memory", "out of memory");
    if (objcache) {
      sha256 s;
      char head[400];
      sha_init(&s);
      snprintf(head, sizeof head, "thin backend\nrecipe:%s\nobject:%s\n", rhex, base);
      sha_update(&s, head, strlen(head));
      if (!sha_add_file(&s, idx)) return i;
      sha_update(&s, "\nimports:\n", 10);
      sha_add_file(&s, imp);
      sha_hex(&s, key);
      snprintf(nat[i], m, "%s/%s.o", bedir, key);
      if (exists(nat[i])) { cached[i] = 1; hits++; }
    } else
      snprintf(nat[i], m, "%s/%s.native.o", tmpdir, base);
  }
  *hits_out = hits;
  /* the backends: a miss compiles to <out>.tmp.<pid> and is published by rename; one killed by a signal runs once more */
  {
    int next = 0, running = 0;
    char **tmp = calloc((size_t) n, sizeof *tmp);
    if (!tmp) die(71, "memory", "out of memory");
    for (;;) {
      while (bad < 0 && running < jobs) {
        int k = -1;
        for (int i = 0; i < n; i++) if (again[i] == 1) { k = i; break; }
        if (k < 0) {
          while (next < n && cached[next]) next++;
          if (next >= n) break;
          k = next++;
        } else
          again[k] = 2;
        char idx[4800], idxf[4900], *base = objs[k] + strlen(prefix);
        snprintf(idx, sizeof idx, "%s/%s.thinlto.bc", idxdir, base);
        snprintf(idxf, sizeof idxf, "-fthinlto-index=%s", idx);
        if (!tmp[k]) {
          size_t m = strlen(nat[k]) + 32;
          tmp[k] = malloc(m);
          if (!tmp[k]) die(71, "memory", "out of memory");
          snprintf(tmp[k], m, "%s.tmp.%ld", nat[k], (long) getpid());
        }
        char *argv[] = {(char *) cc_name(), (char *) aot_opt(), "-fPIC", "-ffunction-sections", "-fdata-sections", "-w", "-c",
                        "-x", "ir", objs[k], idxf, "-o", tmp[k], 0};
        pid[k] = spawn(argv, log, 0);
        if (pid[k] < 0) { bad = k; break; }
        running++;
      }
      if (running == 0) break;
      int st;
      pid_t p = waitpid(-1, &st, 0);
      if (p < 0) { if (errno == EINTR) continue; break; }
      for (int k = 0; k < n; k++)
        if (pid[k] == p) {
          pid[k] = 0;
          running--;
          if (WIFEXITED(st) && WEXITSTATUS(st) == 0) {
            if (rename(tmp[k], nat[k]) != 0 && !exists(nat[k]) && bad < 0) bad = k;
            else if (objcache) cached[k] = 1; /* published: the cache's now, kept after the link */
          } else if (WIFSIGNALED(st) && !again[k] && bad < 0) {
            again[k] = 1;
            if (jobs > 1) jobs /= 2;
          } else if (bad < 0) bad = k;
          break;
        }
    }
    for (int i = 0; i < n; i++) { if (tmp[i]) { if (bad >= 0) remove(tmp[i]); free(tmp[i]); } }
    free(tmp);
  }
  free(pid);
  free(again);
  rm_rf(idxdir);
  rmdir(idxdir);
  return bad;
}
#endif
static void compile_native(const char *cdir, const char *hostdir, const char *obj, const char *objcache, int shared) {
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
  for (;;) {
    if (again > 0 && running == 0 && bad < 0) { /* a compile the kernel killed: alone, once */
      char src[4600], inc[4500];
      int k = 0;
      while (retried[k] != 1) k++;
      retried[k] = 2;
      again--;
      snprintf(src, sizeof src, "%s/%s", cdir, srcs[k]);
      snprintf(inc, sizeof inc, "-I%s", cdir);
      char *argv[] = {(char *) cc_name(), COMP_FLAGS, inc, src, "-o", objs[k], aot_lto() ? "-flto=thin" : 0, 0};
      fprintf(stderr, "vs-aot: %s was killed by a signal; compiling it again alone, then %d at a time\n", srcs[k], jobs);
      pid[k] = spawn(argv, log, 0);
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
      char *argv[] = {(char *) cc_name(), COMP_FLAGS, inc, src, "-o", objs[next], aot_lto() ? "-flto=thin" : 0, 0};
      pid[next] = spawn(argv, log, 0);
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
  char **lk = objs, **nat = 0, *natc = 0; /* the objects linked: the bitcode's backends under the thin link */
#ifndef _WIN32
  if (bad < 0 && aot_lto()) {
    int bh = 0, tb;
    double t2 = now_ms();
    tb = thin_backends(n, objs, tmpdir, objcache, objcache ? rhex : "none", log, jobs_default(), &nat, &natc, &bh);
    if (tb >= 0) {
      fprintf(stderr, "vs-aot: the thin link failed (%s); log %s\n", tb < n ? objs[tb] : "the index", log);
      bad = n;
    } else {
      note("vs-aot: %s: the thin link: %d backends, %d from the cache, %d run, in %.0f ms\n", CUR_MODULE, n, bh, n - bh,
           now_ms() - t2);
      lk = nat;
    }
  }
#endif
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
#if defined(__APPLE__)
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
      for (const char *c = lk[i]; *c; c++) { if (*c == '\\' || *c == '"') fputc('\\', rf); fputc(*c, rf); }
      fputs("\"\n", rf);
    }
    if (fclose(rf) != 0) die(73, "link: the response file", rsp);
    snprintf(rspa, sizeof rspa, "@%s", rsp);
    argv[a++] = rspa;
#else
    for (int i = 0; i < n; i++) argv[a++] = lk[i];
#endif
    argv[a++] = "-lm";
    argv[a] = 0;
    if (!run(argv, log, 0)) bad = n;
    free(argv);
  }
  if (bad >= 0) {
    fprintf(stderr, "vs-aot: %s failed (%s); log %s\n", bad < n ? "compile" : "link", bad < n ? srcs[bad] : tmpobj, log);
    for (int i = 0; i < n; i++) if (fin[i] && objs[i] && strcmp(objs[i], fin[i])) remove(objs[i]); /* a .tmp left */
    if (nat) for (int i = 0; i < n; i++) if (nat[i] && !natc[i] && !objcache) remove(nat[i]);
    remove(tmpobj);
    exit(73);
  }
  if (rename(tmpobj, obj) != 0 && !exists(obj)) die(73, "link: publish", obj);
  if (nat) { for (int i = 0; i < n; i++) { if (nat[i] && !natc[i]) remove(nat[i]); free(nat[i]); } free(nat); free(natc); }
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
static int native_object(const char *wasm, char *obj, size_t objn, int build) {
  char cache[4096], keydir[4200], built[4400], hostdir[4300], mhex[65], key[65], rhex[65], tid[65], line[512],
       names[4200], nhex[65], objcache[4300];
  size_t wl = strlen(wasm);
  int named = 0;
  if (!sha_kept(wasm, mhex)) die(66, "module", wasm);
  { const char *b = strrchr(wasm, '/'); snprintf(CUR_MODULE, sizeof CUR_MODULE, "%s", b ? b + 1 : wasm); }
  if (wl > 5 && wl < sizeof names && !strcmp(wasm + wl - 5, ".wasm")) { /* the link's names file beside the module */
    snprintf(names, sizeof names, "%.*s.names", (int) (wl - 5), wasm);
    named = exists(names) && sha_kept(names, nhex);
  }
  toolchain_id(tid);
  if (named) snprintf(line, sizeof line, "toolchain:%s\nmodule:%s\nnames:%s\n", tid, mhex, nhex);
  else snprintf(line, sizeof line, "toolchain:%s\nmodule:%s\n", tid, mhex);
  sha_str(line, key);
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
    if (exists(failed) && !(retry && !strcmp(retry, "1"))) {
      /* a build of this module with this toolchain failed: deterministic, so not re-run on every launch */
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
    if (build == 2) { plan_print(cdir, objcache, !named); return 2; }
    compile_native(cdir, hostdir, obj, objcache, !named);
  }
  return 1;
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
    fprintf(stderr, "usage: vs-aot <module.wasm> [args...] | --build <module.wasm> | --objects <module.wasm> | --built <module.wasm> | --plan <module.wasm> | --jar | --law | --toolchain-id\n"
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
  if (!strcmp(argv[1], "--build")) {
    if (argc != 3) die(64, "usage", "vs-aot --build <module.wasm>");
    native_object(argv[2], obj, sizeof obj, 1);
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
