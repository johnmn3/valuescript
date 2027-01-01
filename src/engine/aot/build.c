/*
 * aot/build.c — builds the native toolchain's executables, in C (operator, 2026-11-23: "I don't want any bash or
 * python in our pipeline"; it replaces the bash aot/build). No shell runs: every child is spawned with its own argv.
 *
 *   cc -o <aot>/out/build <aot>/build.c && <aot>/out/build
 *
 * The executable finds the sources as its own directory's parent (<aot>/out/build → <aot>), and writes beside itself:
 *   vs-load          the native loader (vs-load.c, -rdynamic: modules link against its vs_* at dlopen)
 *   vs               the `vs` command (vs.c): execs vs-aot on the front (src/vs/main/front.wasm) with the bridge on
 *   vs-modc.o        the module translator, ValueScript's own as the C it writes of itself (vs-modc.c, vs-modc-seed.c):
 *                    compiled once, linked into the three that translate (vs-aot, vs-embed-native, vs-boot)
 *   vs-aot           the universal launcher and the native build (vs-aot.c; the sources' path compiled in)
 *   vs-term          the terminal host's command line (vs-term.c): vs-aot --term / --host with the Python host's
 *                    options and defaults (the host itself is vs-load's: vs-term.h, vs-bridge.h, vs-bridge-net.h)
 *   vs-interp        the interpreter tier (vs-interp.c + one adapter pair per signature of vs-interp.sigs, generated
 *                    by the translator: vs-aot --adapters)
 *   vs-embed-native  the dynamic-link ABI's dev protocol over native modules (vs-embed-native.c)
 *   vs-boot          C2: a native session from a manifest of record modules (vs-boot.c, over vs-embed-native.c)
 *   test-run         the native tiers' conformance cases (test/run.c), against wasmtime
 *   embed-ab         the dev protocol's A/B, vs-embed-native against vs-embed (test/embed/ab.c)
 *   builder-ab       the builder's own session, both embedders, rows compared; --measure (test/embed/builder-ab.c)
 *   engine.sources   what they were built from (engine-sources.h), written last; vs.c checks it every launch
 * VS_ENGINE_CC (the compiler as words; THE TOOLCHAIN SEAM, cc_prefix), else CC (default cc). A C compiler
 * is all it needs. A step that fails prints its log and exits 1.
 *
 * THE CROSS BUILD (John 2026-12-08: the darwin-aarch64 engine built without a Mac): VS_BUILD_HOST_OUT names an out/
 * this machine built (its vs-aot runs here), and VS_ENGINE_CC a compiler for the other target (cc-wasm-boot with
 * VS_CC_WASM_TARGET=arm64-apple-macos11, clang.wasm's AArch64 module and SDKROOT). The steps that run what was built
 * (`vs-aot --adapters`) take that out/'s vs-aot; the test drivers, which run here, are not built.
 */
#define _GNU_SOURCE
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
#endif

extern char **environ;
static char AOT[PATH_MAX], OUT[PATH_MAX];

static const char *env_or(const char *k, const char *d) { const char *v = getenv(k); return v && *v ? v : d; }

/* spawn argv; its stderr to `log` (truncated first) */
static int run(char *const argv[], const char *log) {
  posix_spawn_file_actions_t fa;
  pid_t pid;
  int st;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_addopen(&fa, 2, log, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  fflush(stdout);
  if (posix_spawnp(&pid, argv[0], &fa, 0, argv, environ) != 0) {
    fprintf(stderr, "build: cannot run %s\n", argv[0]);
    return 0;
  }
  posix_spawn_file_actions_destroy(&fa);
  while (waitpid(pid, &st, 0) < 0)
    if (errno != EINTR) return 0;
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

/* THE TOOLCHAIN SEAM: the C compiler, as words — $VS_ENGINE_CC (e.g. "<llvm>/bin/clang -fuse-ld=lld", later the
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

/* cc <AOT>/<srcrel>.c into <OUT>/<name>, an object when the name says so (.o), else a program */
static void cc_as(const char *name, const char *srcrel, char *const extra[], int nextra) {
  char outp[PATH_MAX + 32], src[PATH_MAX + 64], log[PATH_MAX + 32], inc[PATH_MAX + 8], inco[PATH_MAX + 8], pmap[PATH_MAX + 32];
  char *argv[48];
  int a = 0;
  snprintf(outp, sizeof outp, "%s/%s", OUT, name);
  snprintf(src, sizeof src, "%s/%s.c", AOT, srcrel);
  snprintf(log, sizeof log, "%s/cc-%s.log", OUT, name);
  snprintf(inc, sizeof inc, "-I%s", AOT);
  snprintf(inco, sizeof inco, "-I%s", OUT);
  snprintf(pmap, sizeof pmap, "-ffile-prefix-map=%s=aot", AOT);
  a = cc_prefix(argv, 8);
  argv[a++] = "-O2";
  /* no checkout path in the output: __FILE__ and any debug info name aot/<file>, not <checkout>/…/aot/<file>, so an
   * executable is the same bytes from any checkout and from vs-up (JOB ER-NE-2: three absolute paths differed) */
  argv[a++] = pmap;
  argv[a++] = "-g0";   /* and no debug info, whose comp_dir is the caller's cwd: a release engine carries none */
  argv[a++] = "-Wall";
  argv[a++] = inc;
  argv[a++] = inco;
  for (int k = 0; k < nextra; k++) argv[a++] = extra[k];
  argv[a++] = "-o";
  argv[a++] = outp;
  argv[a++] = src;
  if (strlen(name) > 2 && !strcmp(name + strlen(name) - 2, ".o")) {
    argv[a++] = "-c";
    argv[a] = 0;
    if (!run(argv, log)) fail(name, log);
    return;
  }
  argv[a++] = "-ldl";
  argv[a++] = "-lpthread";
  argv[a++] = "-lm";
  argv[a++] = "-lsqlite3";   /* the bridge's sql family (vs-bridge-sql.h); a tool that does not call it does not keep it */
  argv[a] = 0;
  if (!run(argv, log)) fail(name, log);
}
static void cc(const char *name, char *const extra[], int nextra) { cc_as(name, name, extra, nextra); }

static long size_of(const char *name) {
  char p[PATH_MAX + 32];
  struct stat st;
  snprintf(p, sizeof p, "%s/%s", OUT, name);
  return stat(p, &st) == 0 ? (long) st.st_size : -1;
}

#ifdef VS_UP
/* ---- vs-up: aot/build.c compiled with -DVS_UP (bazel/rules_vs //engine:vs-up, one per platform, built by LLVM).
 *   vs-up [<tree>]     builds <tree>/src/engine/aot/out (default: the out/ it sits in) — vs-load, vs-aot,
 *                      vs-term, vs and engine.sources — with THE TOOLCHAIN SEAM: $VS_ENGINE_CC when set (R8's
 *                      clang.wasm runner drops in there), else pinned LLVM clang + lld for its host, fetched once by
 *                      sha256 into $XDG_CACHE_HOME/vs/toolchains (else ~/.cache/vs/toolchains) with curl and tar, used
 *                      as `<llvm>/bin/clang -fuse-ld=lld`.
 * Pins (John, 2026-11-30 9:51 PM ET: the engine's toolchain is LLVM): the official LLVM 23.1.5 release for Linux x64
 * and macOS ARM64 (the digests toolchains_llvm v1.13.0 verifies, toolchain/distributions/github.jsonc), llvm-mingw
 * 20261117 for Windows x64 (UCRT, x86_64-w64-mingw32; no MSVC). On Linux the host's libc headers are used and on macOS
 * the Mac's SDK (Command Line Tools); a pinned sysroot is later. The same recipe as aot/build.c, so with the same
 * compiler out/vs is the same bytes either way. */
#if defined(__APPLE__) && defined(__aarch64__)
  #define LLVM_HOST "macOS-ARM64"
  #define LLVM_URL "https://github.com/llvm/llvm-project/releases/download/llvmorg-23.1.5/LLVM-23.1.5-macOS-ARM64.tar.xz"
  #define LLVM_SHA "aba592b4a15e8f90c634c5367b51ec8418b8bcd2829865db331a17dc9418dcff"
  #define LLVM_CLANG "bin/clang"
#elif defined(_WIN32) && defined(__x86_64__)
  #define LLVM_HOST "Windows-X64-mingw"
  #define LLVM_URL "https://github.com/mstorsjo/llvm-mingw/releases/download/20261117/llvm-mingw-20261117-ucrt-x86_64.zip"
  #define LLVM_SHA "4d002e330a0f703625aa5ccbc37e96f8f824413e163bfc7336774aabd2c3a412"
  #define LLVM_CLANG "bin/clang.exe"
#elif defined(__linux__) && defined(__x86_64__)
  #define LLVM_HOST "Linux-X64"
  #define LLVM_URL "https://github.com/llvm/llvm-project/releases/download/llvmorg-23.1.5/LLVM-23.1.5-Linux-X64.tar.xz"
  #define LLVM_SHA "f72edb0b36580ece7f52e23858f00c18fad4e87395ea7ad05d7e55c39f8fc78a"
  #define LLVM_CLANG "bin/clang"
#else
  #define LLVM_HOST ""
  #define LLVM_URL ""
  #define LLVM_SHA ""
  #define LLVM_CLANG ""
#endif

static int fetch_llvm(char *clang, size_t n) {
  char cache[PATH_MAX], dir[PATH_MAX + 64], arc[PATH_MAX + 80], log[PATH_MAX + 80], hex[65];
  const char *x = getenv("XDG_CACHE_HOME"), *h = getenv("HOME");
  if (!*LLVM_HOST) { fprintf(stderr, "vs-up: no pinned LLVM for this host; set VS_ENGINE_CC to a C compiler\n"); return 0; }
  if (x && *x) snprintf(cache, sizeof cache, "%s/vs/toolchains", x);
  else if (h && *h) snprintf(cache, sizeof cache, "%s/.cache/vs/toolchains", h);
  else { fprintf(stderr, "vs-up: no XDG_CACHE_HOME or HOME for the toolchain cache\n"); return 0; }
  snprintf(dir, sizeof dir, "%s/llvm-" LLVM_HOST "-%.16s", cache, LLVM_SHA);
  snprintf(clang, n, "%s/" LLVM_CLANG, dir);
  if (access(clang, X_OK) == 0) return 1;
  { char p[PATH_MAX + 64]; snprintf(p, sizeof p, "%s", cache); for (char *c = p + 1; *c; c++) if (*c == '/') { *c = 0; mkdir(p, 0755); *c = '/'; } mkdir(p, 0755); }
  mkdir(dir, 0755);
  snprintf(arc, sizeof arc, "%s.part", dir);
  snprintf(log, sizeof log, "%s.log", dir);
  fprintf(stderr, "vs-up: fetching LLVM clang + lld for " LLVM_HOST " (sha256 %.16s…) into %s\n", LLVM_SHA, dir);
  { char *a[] = {"curl", "-fsSL", "-o", arc, LLVM_URL, 0};
    if (!run(a, log)) fail("fetching LLVM (curl)", log); }
  if (!sha_file(arc, hex) || strcmp(hex, LLVM_SHA)) {
    fprintf(stderr, "vs-up: LLVM's archive %s has sha256 %s, not the pinned %s\n", arc, hex, LLVM_SHA);
    unlink(arc);
    return 0;
  }
  { char *a[] = {"tar", "-xf", arc, "-C", dir, "--strip-components=1", 0};
    if (!run(a, log)) fail("unpacking LLVM (tar)", log); }
  unlink(arc);
  return access(clang, X_OK) == 0;
}

static int vs_up_setup(int argc, char **argv) {
  static char ecc[PATH_MAX + 32];
  char clang[PATH_MAX];
  if (argc > 1) {
    char t[PATH_MAX];
    if (!realpath(argv[1], t)) { perror(argv[1]); return 1; }
    snprintf(AOT, sizeof AOT, "%s/src/engine/aot", t);
    snprintf(OUT, sizeof OUT, "%s/out", AOT);
    mkdir(OUT, 0755);
  }
  if (getenv("VS_ENGINE_CC") && *getenv("VS_ENGINE_CC")) return 0;
  if (!fetch_llvm(clang, sizeof clang)) return 1;
  snprintf(ecc, sizeof ecc, "%s -fuse-ld=lld", clang);
  setenv("VS_ENGINE_CC", ecc, 1);
  return 0;
}
#endif

int main(int argc, char **argv) {
  char self[PATH_MAX], *slash, log[PATH_MAX + 32], aotdef[PATH_MAX + 32], sigs[PATH_MAX + 32],
       hdr[PATH_MAX + 32], modc[PATH_MAX + 32];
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
  cc_as("vs-modc.o", "vs-modc", 0, 0);
  snprintf(modc, sizeof modc, "%s/vs-modc.o", OUT);
  { char *x[] = {aotdef, "-Wno-format-truncation", modc}; cc("vs-aot", x, 3); }
#ifndef _WIN32
  /* cc-wasm: the compiler of vs-aot's native rebuilds by default (vs-aot.c cc_name; John 2026-12-01 4:33 AM ET) —
   * clang and lld as wasm, on the committed driver <tree>/toolchain/cc-wasm.wasm and this vs-aot, both found from its
   * own path; the module fetched by digest on its first run (toolchain/cc-wasm/pin.h). VS_HOST_CC=1 opts out. */
  { char *x[] = {"-DCC_WASM_SELF_RELATIVE", "-Wno-format-truncation"}; cc_as("cc-wasm", "../../../toolchain/cc-wasm/cc-wasm", x, 2); }
  /* cc-wasm-boot: clang.wasm + lld.wasm straight on wasmtime — the compiler of the launcher's own host (vs-aot.c
   * cc_name) and of a fresh clone's first build (bin/vs), so no step needs the host's cc */
  { char *x[] = {"-Wno-format-truncation"}; cc_as("cc-wasm-boot", "../../../toolchain/cc-wasm/cc-wasm-boot", x, 1); }
#endif
  { char *x[] = {"-Wno-format-truncation"}; cc("vs-term", x, 1); }   /* the terminal host's command line (vs-term.h) */
  /* the `vs` command (vs.c). No path compiled in: it finds <aot> and the tree from its own path (vs.c self_locate), so
   * out/vs is the same bytes from any checkout and from vs-up (coordinator 2026-11-30 8:17 PM ET) */
  /* -rdynamic: the launcher carries vs-load.c's runtime (VSRT_INPROC) and dlopens the -e snapshot itself, which binds
   * its vs_* imports against this executable as it does against vs-load */
#ifndef _WIN32
  { char *x[] = {"-rdynamic"}; cc("vs", x, 1); }
#else
  cc("vs", 0, 0);
#endif

  /* the interpreter tier: its adapters, written by the vs-aot of this machine, then the C */
  {
    char va[PATH_MAX + 32];
    snprintf(va, sizeof va, "%s/vs-aot", env_or("VS_BUILD_HOST_OUT", OUT));   /* THE CROSS BUILD: this machine's vs-aot */
    snprintf(sigs, sizeof sigs, "%s/vs-interp.sigs", AOT);
    snprintf(hdr, sizeof hdr, "%s/vs-interp-adapters.h", OUT);
    snprintf(log, sizeof log, "%s/adapters.log", OUT);
    char *x[] = {va, "--adapters", sigs, hdr, 0};
    if (!run(x, log)) fail("vs-aot --adapters", log);
    char *y[] = {"-rdynamic", "-Wno-unused-function", "-Wno-unused-variable"};   /* vs-load.c's runtime, its main unused */
    cc("vs-interp", y, 3);
#ifndef _WIN32
    cc("vs-unit", y, 3);   /* `vs -e`'s definitions, each compiled alone on the pack's builder (vs-load.c, no main) */
#endif
  }

  /* the native embedder */
  {
    char *x[] = {"-rdynamic", "-Wno-unused-function", "-Wno-unused-variable", "-Wno-format-truncation", modc};
    cc("vs-embed-native", x, 5);
    cc("vs-boot", x, 5);   /* C2: a native session from a manifest of record modules (it includes vs-embed-native.c) */
  }

#ifdef VS_UP
  /* vs-up builds what bin/vs runs — through vs-embed-native (JOB ER-NE-2: with vs-load/vs-aot/vs-term/vs alone,
   * `bin/vs -e` exited 70 until the full build) — and skips only the test drivers. */
  if (!engine_manifest_write(AOT, OUT)) { fprintf(stderr, "vs-up: writing %s/" ENGINE_MANIFEST " failed\n", OUT); return 1; }
  printf("vs-up: %s: vs-load %ld B, vs-aot %ld B, vs-term %ld B, vs %ld B, vs-interp %ld B, vs-embed-native %ld B, "
         "vs-boot %ld B (compiler: %s)\n", OUT, size_of("vs-load"), size_of("vs-aot"), size_of("vs-term"),
         size_of("vs"), size_of("vs-interp"), size_of("vs-embed-native"), size_of("vs-boot"), env_or("VS_ENGINE_CC", "cc"));
  return 0;
#endif

  /* the tests' drivers: the tiers' conformance cases and the dev protocol's A/B against vs-embed (wasmtime) */
  if (!getenv("VS_BUILD_HOST_OUT")) { /* THE CROSS BUILD builds none: they run where they are built */
    char *x[] = {"-Wno-format-truncation"}; cc_as("test-run", "test/run", x, 1); cc_as("embed-ab", "test/embed/ab", x, 1);
    cc_as("builder-ab", "test/embed/builder-ab", x, 1); }
  /* THE ENGINE'S SOURCE MANIFEST, last, so an interrupted build leaves none and the next `vs` says the engine is stale */
  if (!engine_manifest_write(AOT, OUT)) { fprintf(stderr, "build: writing %s/" ENGINE_MANIFEST " failed\n", OUT); return 1; }
  printf("build: %s: vs-load %ld B, vs-aot %ld B, vs-interp %ld B, vs-embed-native %ld B, test-run, embed-ab\n", OUT,
         size_of("vs-load"), size_of("vs-aot"), size_of("vs-interp"), size_of("vs-embed-native"));
  return 0;
}
