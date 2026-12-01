/*
 * aot/build.c — builds the native toolchain's executables, in C (operator, 2026-11-23: "I don't want any bash or
 * python in our pipeline"; it replaces the bash aot/build). No shell runs: every child is spawned with its own argv.
 *
 *   cc -o <aot>/out/build <aot>/build.c && <aot>/out/build
 *
 * The executable finds the sources as its own directory's parent (<aot>/out/build → <aot>), and writes beside itself:
 *   vs-load          the native loader (vs-load.c, -rdynamic: modules link against its vs_* at dlopen)
 *   vs               the `vs` command (vs.c): execs vs-aot on the front (src/vs/main/front.wasm) with the bridge on
 *   vs-aot           the universal launcher and the native build (vs-aot.c; the sources' path compiled in)
 *   vs-term          the terminal host's command line (vs-term.c): vs-aot --term / --host with the Python host's
 *                    options and defaults (the host itself is vs-load's: vs-term.h, vs-bridge.h, vs-bridge-net.h)
 *   vs-interp        the interpreter tier (vs-interp.c + one adapter pair per signature of vs-interp.sigs, generated
 *                    by the module compiler: java spike.modc.Adapters emit)
 *   vs-embed-native  the dynamic-link ABI's dev protocol over native modules (vs-embed-native.c; JNI: a JDK's headers)
 *   vs-boot          C2: a native session from a manifest of record modules (vs-boot.c, over vs-embed-native.c)
 *   test-run         the native tiers' conformance cases (test/run.c), against wasmtime
 *   embed-ab         the dev protocol's A/B, vs-embed-native against vs-embed (test/embed/ab.c)
 *   builder-ab       the builder's own session, both embedders, rows compared; --measure (test/embed/builder-ab.c)
 *   engine.sources   what they were built from (engine-sources.h), written last; vs.c checks it every launch
 *   modc/            the module compiler's classes (every .java in emit-c/spike/modc), compiled against the pinned Endive jar
 *                    (`vs-aot --jar` fetches and checks it once)
 * VS_ENGINE_CC (the compiler as words; THE TOOLCHAIN SEAM, cc_prefix), else CC (default cc); JAVA, JAVAC (default java, javac on PATH). A step that fails prints its log and exits 1.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#include "sha256.h"
#include "engine-sources.h"   /* <out>/engine.sources, the last step: what vs.c checks every launch */
#if defined(__APPLE__)
  #include <mach-o/dyld.h>
  #define JNI_OS "darwin"
#else
  #define JNI_OS "linux"
#endif

extern char **environ;
static char AOT[PATH_MAX], OUT[PATH_MAX];

static const char *env_or(const char *k, const char *d) { const char *v = getenv(k); return v && *v ? v : d; }

/* spawn argv; its stdout to `out_path` when given (else inherited), its stderr to `log` (truncated first) */
static int run(char *const argv[], const char *log, const char *out_path, int without_java_opts) {
  posix_spawn_file_actions_t fa;
  pid_t pid;
  int st;
  char **env = environ;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_addopen(&fa, 2, log, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (out_path) posix_spawn_file_actions_addopen(&fa, 1, out_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (without_java_opts) {
    size_t n = 0, k = 0;
    while (environ[n]) n++;
    env = calloc(n + 1, sizeof *env);
    for (size_t i = 0; i < n; i++)
      if (strncmp(environ[i], "JAVA_TOOL_OPTIONS=", 18) && strncmp(environ[i], "_JAVA_OPTIONS=", 14)) env[k++] = environ[i];
  }
  fflush(stdout);
  if (posix_spawnp(&pid, argv[0], &fa, 0, argv, env) != 0) {
    fprintf(stderr, "build: cannot run %s\n", argv[0]);
    return 0;
  }
  posix_spawn_file_actions_destroy(&fa);
  while (waitpid(pid, &st, 0) < 0)
    if (errno != EINTR) return 0;
  if (env != environ) free(env);
  return WIFEXITED(st) && WEXITSTATUS(st) == 0;
}

static void fail(const char *what, const char *log) {
  char b[4096];
  size_t n;
  FILE *f = fopen(log, "r");
  fprintf(stderr, "build: %s failed; %s:\n", what, log);
  if (f) {
    while ((n = fread(b, 1, sizeof b, f)) > 0) fwrite(b, 1, n, stderr);
    fclose(f);
  }
  exit(1);
}

/* THE TOOLCHAIN SEAM: the C compiler, as words — $VS_ENGINE_CC (e.g. "<zig> cc -target x86_64-linux-gnu", later the
 * wasm clang/lld of lane R8 behind its own runner), else $CC, else cc. One place, so swapping the engine's compiler is
 * this variable and nothing else. Splits on spaces (no quoting: a compiler path with a space is not supported); at
 * most `max` words. Returns the word count written to argv. */
static int cc_prefix(char *argv[], int max) {
  static char words[PATH_MAX * 2];
  int n = 0;
  snprintf(words, sizeof words, "%s", env_or("VS_ENGINE_CC", env_or("CC", "cc")));
  for (char *t = strtok(words, " "); t && n < max; t = strtok(0, " ")) argv[n++] = t;
  if (n == 0) argv[n++] = "cc";
  return n;
}

/* cc <AOT>/<srcrel>.c into <OUT>/<name> */
static void cc_as(const char *name, const char *srcrel, char *const extra[], int nextra) {
  char outp[PATH_MAX + 32], src[PATH_MAX + 64], log[PATH_MAX + 32], inc[PATH_MAX + 8], inco[PATH_MAX + 8];
  char *argv[48];
  int a = 0;
  snprintf(outp, sizeof outp, "%s/%s", OUT, name);
  snprintf(src, sizeof src, "%s/%s.c", AOT, srcrel);
  snprintf(log, sizeof log, "%s/cc-%s.log", OUT, name);
  snprintf(inc, sizeof inc, "-I%s", AOT);
  snprintf(inco, sizeof inco, "-I%s", OUT);
  a = cc_prefix(argv, 8);
  argv[a++] = "-O2";
  argv[a++] = "-Wall";
  argv[a++] = inc;
  argv[a++] = inco;
  for (int k = 0; k < nextra; k++) argv[a++] = extra[k];
  argv[a++] = "-o";
  argv[a++] = outp;
  argv[a++] = src;
  argv[a++] = "-ldl";
  argv[a++] = "-lpthread";
  argv[a++] = "-lm";
  argv[a++] = "-lsqlite3";   /* the bridge's sql family (vs-bridge-sql.h); a tool that does not call it does not keep it */
  argv[a] = 0;
  if (!run(argv, log, 0, 0)) fail(name, log);
}
static void cc(const char *name, char *const extra[], int nextra) { cc_as(name, name, extra, nextra); }

static long size_of(const char *name) {
  char p[PATH_MAX + 32];
  struct stat st;
  snprintf(p, sizeof p, "%s/%s", OUT, name);
  return stat(p, &st) == 0 ? (long) st.st_size : -1;
}

#ifdef VS_UP
/* ---- vs-up: aot/build.c compiled with -DVS_UP (bazel/rules_vs //engine:vs-up, one per platform, zig cc by digest).
 *   vs-up [<tree>]     builds <tree>/spike/chicory-selfhost/aot/out (default: the out/ it sits in) — vs-load, vs-aot,
 *                      vs-term, vs and engine.sources — with THE TOOLCHAIN SEAM: $VS_ENGINE_CC when set, else the pinned
 *                      zig (hermetic_cc_toolchain 4.3.0's: 0.15.2, sha256 per host below), fetched once by digest into
 *                      $XDG_CACHE_HOME/vs/toolchains (else ~/.cache/vs/toolchains) with curl and tar, as `<zig> cc`.
 * The same recipe as aot/build.c, so with the same compiler out/vs is the same bytes either way. The JDK-built tools
 * stay aot/build.c's. */
#if defined(__APPLE__) && defined(__aarch64__)
  #define ZIG_HOST "aarch64-macos"
  #define ZIG_SHA "3cc2bab367e185cdfb27501c4b30b1b0653c28d9f73df8dc91488e66ece5fa6b"
  #define ZIG_EXT "tar.xz"
#elif defined(_WIN32) && defined(__x86_64__)
  #define ZIG_HOST "x86_64-windows"
  #define ZIG_SHA "3a0ed1e8799a2f8ce2a6e6290a9ff22e6906f8227865911fb7ddedc3cc14cb0c"
  #define ZIG_EXT "zip"
#elif defined(__linux__) && defined(__x86_64__)
  #define ZIG_HOST "x86_64-linux"
  #define ZIG_SHA "02aa270f183da276e5b5920b1dac44a63f1a49e55050ebde3aecc9eb82f93239"
  #define ZIG_EXT "tar.xz"
#else
  #define ZIG_HOST ""
  #define ZIG_SHA ""
  #define ZIG_EXT ""
#endif
#define ZIG_VERSION "0.15.2"

static int fetch_zig(char *zig, size_t n) {
  char cache[PATH_MAX], dir[PATH_MAX + 64], arc[PATH_MAX + 80], log[PATH_MAX + 80], hex[65];
  const char *x = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  if (!*ZIG_HOST) { fprintf(stderr, "vs-up: no pinned zig for this host; set VS_ENGINE_CC to a C compiler\n"); return 0; }
  if (x && *x) snprintf(cache, sizeof cache, "%s/vs/toolchains", x);
  else if (h && *h) snprintf(cache, sizeof cache, "%s/.cache/vs/toolchains", h);
  else { fprintf(stderr, "vs-up: no XDG_CACHE_HOME or HOME for the toolchain cache\n"); return 0; }
  snprintf(dir, sizeof dir, "%s/zig-" ZIG_HOST "-" ZIG_VERSION "-%.16s", cache, ZIG_SHA);
  snprintf(zig, n, "%s/zig", dir);
  if (access(zig, X_OK) == 0) return 1;
  { char p[PATH_MAX + 64]; snprintf(p, sizeof p, "%s", cache); for (char *c = p + 1; *c; c++) if (*c == '/') { *c = 0; mkdir(p, 0755); *c = '/'; } mkdir(p, 0755); }
  mkdir(dir, 0755);
  snprintf(arc, sizeof arc, "%s.part." ZIG_EXT, dir);
  snprintf(log, sizeof log, "%s.log", dir);
  fprintf(stderr, "vs-up: fetching zig " ZIG_VERSION " for " ZIG_HOST " (sha256 %.16s…) into %s\n", ZIG_SHA, dir);
  { char *a[] = {"curl", "-fsSL", "-o", arc, "https://ziglang.org/download/" ZIG_VERSION "/zig-" ZIG_HOST "-" ZIG_VERSION "." ZIG_EXT, 0};
    if (!run(a, log, 0, 0)) fail("fetching zig (curl)", log); }
  if (!sha_file(arc, hex) || strcmp(hex, ZIG_SHA)) {
    fprintf(stderr, "vs-up: zig's archive %s has sha256 %s, not the pinned %s\n", arc, hex, ZIG_SHA);
    unlink(arc);
    return 0;
  }
  { char *a[] = {"tar", "-xf", arc, "-C", dir, "--strip-components=1", 0};
    if (!run(a, log, 0, 0)) fail("unpacking zig (tar)", log); }
  unlink(arc);
  return access(zig, X_OK) == 0;
}

static int vs_up_setup(int argc, char **argv) {
  static char zcc[PATH_MAX + 8];
  char zig[PATH_MAX];
  if (argc > 1) {
    char t[PATH_MAX];
    if (!realpath(argv[1], t)) { perror(argv[1]); return 1; }
    snprintf(AOT, sizeof AOT, "%s/spike/chicory-selfhost/aot", t);
    snprintf(OUT, sizeof OUT, "%s/out", AOT);
    mkdir(OUT, 0755);
  }
  if (getenv("VS_ENGINE_CC") && *getenv("VS_ENGINE_CC")) return 0;
  if (!fetch_zig(zig, sizeof zig)) return 1;
  snprintf(zcc, sizeof zcc, "%s cc", zig);
  setenv("VS_ENGINE_CC", zcc, 1);
  return 0;
}
#endif

int main(int argc, char **argv) {
  char self[PATH_MAX], *slash, log[PATH_MAX + 32], jar[PATH_MAX], jarfile[PATH_MAX + 32], aotdef[PATH_MAX + 32],
       vsendef[PATH_MAX + 32], modc[PATH_MAX + 32], modcsrc[PATH_MAX + 32], sigs[PATH_MAX + 32], hdr[PATH_MAX + 32];
#if defined(__APPLE__)
  { char q[PATH_MAX]; uint32_t sz = sizeof q; if (_NSGetExecutablePath(q, &sz) != 0 || !realpath(q, self)) return 1; }
#else
  { ssize_t r = readlink("/proc/self/exe", self, sizeof self - 1); if (r <= 0) { perror("build: /proc/self/exe"); return 1; } self[r] = 0; }
#endif
  slash = strrchr(self, '/');
  *slash = 0;
  snprintf(OUT, sizeof OUT, "%s", self);
  slash = strrchr(self, '/');
  *slash = 0;
  snprintf(AOT, sizeof AOT, "%s", self);
#ifdef VS_UP
  if (vs_up_setup(argc, argv) != 0) return 1;
#endif

  /* the loader, then the launcher (its sources' path compiled in) */
  { char *x[] = {"-rdynamic"}; cc("vs-load", x, 1); }
  snprintf(aotdef, sizeof aotdef, "-DVS_AOT_DIR=\"%s\"", AOT);
  { char *x[] = {aotdef, "-Wno-format-truncation"}; cc("vs-aot", x, 2); }
  { char *x[] = {"-Wno-format-truncation"}; cc("vs-term", x, 1); }   /* the terminal host's command line (vs-term.h) */
  /* the `vs` command (vs.c). No path compiled in: it finds <aot> and the tree from its own path (vs.c self_locate), so
   * out/vs is the same bytes from any checkout and from vs-up (coordinator 2026-11-30 8:17 PM ET) */
  cc("vs", 0, 0);
#ifdef VS_UP
  /* vs-up builds what bin/vs runs and stops: the rest below needs a JDK (javac, java, jni.h) */
  if (!engine_manifest_write(AOT, OUT)) { fprintf(stderr, "vs-up: writing %s/" ENGINE_MANIFEST " failed\n", OUT); return 1; }
  printf("vs-up: %s: vs-load %ld B, vs-aot %ld B, vs-term %ld B, vs %ld B (compiler: %s). Not built here (they need a "
         "JDK): vs-interp, vs-embed-native, vs-boot, modc/ — aot/build.c builds them.\n",
         OUT, size_of("vs-load"), size_of("vs-aot"), size_of("vs-term"), size_of("vs"), getenv("VS_ENGINE_CC"));
  return 0;
#endif

  /* the pinned Endive jar, through the launcher (one fetch and pin check for every tool) */
  {
    char va[PATH_MAX + 32];
    snprintf(va, sizeof va, "%s/vs-aot", OUT);
    snprintf(log, sizeof log, "%s/jar.log", OUT);
    snprintf(jarfile, sizeof jarfile, "%s/jar.path", OUT);
    char *x[] = {va, "--jar", 0};
    if (!run(x, log, jarfile, 0)) fail("vs-aot --jar", log);
    FILE *f = fopen(jarfile, "r");
    if (!f || !fgets(jar, sizeof jar, f)) fail("reading the jar's path", jarfile);
    fclose(f);
    jar[strcspn(jar, "\r\n")] = 0;
  }

  /* the module compiler's classes */
  {
    char *x[64];
    int a = 0;
    DIR *d;
    struct dirent *e;
    snprintf(modc, sizeof modc, "%s/modc", OUT);
    snprintf(modcsrc, sizeof modcsrc, "%s/../emit-c/spike/modc", AOT);
    mkdir(modc, 0755);
    x[a++] = (char *) env_or("JAVAC", "javac");
    x[a++] = "-nowarn";
    x[a++] = "-encoding";
    x[a++] = "UTF-8";
    x[a++] = "-cp";
    x[a++] = jar;
    x[a++] = "-d";
    x[a++] = modc;
    d = opendir(modcsrc);
    if (!d) { perror(modcsrc); return 1; }
    while ((e = readdir(d)) != 0 && a < 62) {
      size_t L = strlen(e->d_name);
      if (L > 5 && !strcmp(e->d_name + L - 5, ".java")) {
        char *p = malloc(strlen(modcsrc) + L + 2);
        sprintf(p, "%s/%s", modcsrc, e->d_name);
        x[a++] = p;
      }
    }
    closedir(d);
    /* the module compiler's Endive patch: its name decoding (strict UTF-8, the spec's rule), shadowing the jar's
     * class because modc/ precedes the jar on every classpath */
    {
      char *ep = malloc(PATH_MAX);
      snprintf(ep, PATH_MAX, "%s/../endive-patches/wasm/src/main/java/run/endive/wasm/Encoding.java", AOT);
      x[a++] = ep;
    }
    x[a] = 0;
    snprintf(log, sizeof log, "%s/javac.log", OUT);
    if (!run(x, log, 0, 1)) fail("javac of the module compiler", log);
  }

  /* the interpreter tier: its adapters from the module compiler, then the C */
  {
    char cp[2 * PATH_MAX + 8];
    snprintf(cp, sizeof cp, "%s:%s", modc, jar);
    snprintf(sigs, sizeof sigs, "%s/vs-interp.sigs", AOT);
    snprintf(hdr, sizeof hdr, "%s/vs-interp-adapters.h", OUT);
    snprintf(log, sizeof log, "%s/adapters.log", OUT);
    char *x[] = {(char *) env_or("JAVA", "java"), "-cp", cp, "spike.modc.Adapters", "emit", sigs, hdr, 0};
    if (!run(x, log, 0, 1)) fail("Adapters emit", log);
    char *y[] = {"-rdynamic", "-Wno-unused-function", "-Wno-unused-variable"};   /* vs-load.c's runtime, its main unused */
    cc("vs-interp", y, 3);
  }

  /* the native embedder: JNI headers from the JDK whose javac is on PATH */
  {
    char javac[PATH_MAX], real[PATH_MAX], jinc[PATH_MAX + 16], jinco[PATH_MAX + 32];
    const char *path = getenv("PATH");
    int found = 0;
    const char *jc = env_or("JAVAC", "javac");
    if (strchr(jc, '/')) { snprintf(javac, sizeof javac, "%s", jc); found = access(javac, X_OK) == 0; }
    for (const char *p = path; p && *p && !found;) {
      const char *c = strchr(p, ':');
      size_t L = c ? (size_t) (c - p) : strlen(p);
      snprintf(javac, sizeof javac, "%.*s/%s", (int) L, p, jc);
      if (access(javac, X_OK) == 0) found = 1;
      p = c ? c + 1 : 0;
    }
    if (!found || !realpath(javac, real)) { fprintf(stderr, "build: no javac on PATH (the embedder needs a JDK's jni.h)\n"); return 1; }
    for (int k = 0; k < 2; k++) { char *s = strrchr(real, '/'); if (s) *s = 0; } /* <jdk>/bin/javac -> <jdk> */
    snprintf(jinc, sizeof jinc, "-I%s/include", real);
    snprintf(jinco, sizeof jinco, "-I%s/include/" JNI_OS, real);
    snprintf(vsendef, sizeof vsendef, "-DVSEN_AOT_DIR=\"%s\"", AOT);
    char *x[] = {"-rdynamic", "-Wno-unused-function", "-Wno-unused-variable", "-Wno-format-truncation", jinc, jinco, vsendef};
    cc("vs-embed-native", x, 7);
    cc("vs-boot", x, 7);   /* C2: a native session from a manifest of record modules (it includes vs-embed-native.c) */
  }

  /* the tests' drivers: the tiers' conformance cases and the dev protocol's A/B against vs-embed (wasmtime) */
  { char *x[] = {"-Wno-format-truncation"}; cc_as("test-run", "test/run", x, 1); cc_as("embed-ab", "test/embed/ab", x, 1);
    cc_as("builder-ab", "test/embed/builder-ab", x, 1); }
  /* THE ENGINE'S SOURCE MANIFEST, last, so an interrupted build leaves none and the next `vs` says the engine is stale */
  if (!engine_manifest_write(AOT, OUT)) { fprintf(stderr, "build: writing %s/" ENGINE_MANIFEST " failed\n", OUT); return 1; }
  printf("build: %s: vs-load %ld B, vs-aot %ld B, vs-interp %ld B, vs-embed-native %ld B, test-run, embed-ab, modc/ "
         "(Endive %s)\n", OUT, size_of("vs-load"), size_of("vs-aot"), size_of("vs-interp"), size_of("vs-embed-native"), jar);
  return 0;
}
