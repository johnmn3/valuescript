/*
 * vs-aot — the universal launcher (docs/chicory-selfhost/STATUS.md, native runner; operator 2026-11-23: "One
 * universal launcher with a build system that outputs universal aot. That runs at native speed.")
 *
 *   vs-aot <module.wasm> [args...]
 *
 * A module runs as native code built ahead of time: Endive's build-time compiler (Wasm -> JVM bytecode), the
 * TeaVM sister's C backend (-> C, with Endive and the runner), then this host's C compiler. The launcher finds
 * the module's artifacts by key = sha256("toolchain:<id>\nmodule:<sha256 of the module>\n"), the toolchain id
 * compiled in by aot/build, and takes the cheapest tier present:
 *   1. <cache>/<key>/<host>.<recipe>/runner  the native program: exec it (POSIX execv; Windows _spawnv).
 *   2. <cache>/<key>/c/all.c        the universal C: compile it with this host's C compiler (no JVM), publish 1.
 *   3. neither                      run the build system (VS_AOT_BUILD, default compiled in) to make 2.
 * cache: $VS_AOT_CACHE, else $XDG_CACHE_HOME/vs/aot, else $HOME/.cache/vs/aot (Windows: %LOCALAPPDATA%\vs\aot).
 * CC: the C compiler for tier 2 (default cc; cl on Windows). Every failure names its step and exits 70+.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <sys/stat.h>

#if defined(_WIN32)
  #include <direct.h>
  #include <process.h>
  #define VS_OS "windows"
  #define EXE ".exe"
  #define SEP "\\"
  #define mkdir_one(p) _mkdir(p)
#else
  #include <unistd.h>
  #include <sys/wait.h>
  #if defined(__APPLE__)
    #define VS_OS "darwin"
  #elif defined(__linux__)
    #define VS_OS "linux"
  #else
    #define VS_OS "unix"
  #endif
  #define EXE ""
  #define SEP "/"
  #define mkdir_one(p) mkdir(p, 0755)
#endif
#if defined(__x86_64__) || defined(_M_X64)
  #define VS_ARCH "x86_64"
#elif defined(__aarch64__) || defined(_M_ARM64)
  #define VS_ARCH "aarch64"
#else
  #define VS_ARCH "unknown"
#endif
#define HOST VS_OS "-" VS_ARCH

#ifndef VS_AOT_TOOLCHAIN
  #error "build with -DVS_AOT_TOOLCHAIN=\"<id>\" (aot/build computes it: vs-aot-build --toolchain-id)"
#endif
#ifndef VS_AOT_BUILD_DEFAULT
  #define VS_AOT_BUILD_DEFAULT "vs-aot-build"
#endif

/* ---- SHA-256 (FIPS 180-4) ---- */
typedef struct { uint32_t h[8]; uint64_t len; unsigned char buf[64]; size_t n; } sha256;
static const uint32_t K[64] = {
  0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
  0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
  0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
  0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
  0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
  0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
  0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
  0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
#define ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
static void sha_block(sha256 *s, const unsigned char *p) {
  uint32_t w[64], a, b, c, d, e, f, g, h, t1, t2;
  int i;
  for (i = 0; i < 16; i++)
    w[i] = (uint32_t)p[4*i] << 24 | (uint32_t)p[4*i+1] << 16 | (uint32_t)p[4*i+2] << 8 | p[4*i+3];
  for (i = 16; i < 64; i++) {
    uint32_t s0 = ROR(w[i-15], 7) ^ ROR(w[i-15], 18) ^ (w[i-15] >> 3);
    uint32_t s1 = ROR(w[i-2], 17) ^ ROR(w[i-2], 19) ^ (w[i-2] >> 10);
    w[i] = w[i-16] + s0 + w[i-7] + s1;
  }
  a = s->h[0]; b = s->h[1]; c = s->h[2]; d = s->h[3]; e = s->h[4]; f = s->h[5]; g = s->h[6]; h = s->h[7];
  for (i = 0; i < 64; i++) {
    t1 = h + (ROR(e, 6) ^ ROR(e, 11) ^ ROR(e, 25)) + ((e & f) ^ (~e & g)) + K[i] + w[i];
    t2 = (ROR(a, 2) ^ ROR(a, 13) ^ ROR(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
    h = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
  }
  s->h[0] += a; s->h[1] += b; s->h[2] += c; s->h[3] += d; s->h[4] += e; s->h[5] += f; s->h[6] += g; s->h[7] += h;
}
static void sha_init(sha256 *s) {
  static const uint32_t iv[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,
                                 0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
  memcpy(s->h, iv, sizeof iv); s->len = 0; s->n = 0;
}
static void sha_update(sha256 *s, const void *data, size_t len) {
  const unsigned char *p = data;
  s->len += len;
  while (len > 0) {
    size_t k = 64 - s->n < len ? 64 - s->n : len;
    memcpy(s->buf + s->n, p, k); s->n += k; p += k; len -= k;
    if (s->n == 64) { sha_block(s, s->buf); s->n = 0; }
  }
}
static void sha_hex(sha256 *s, char out[65]) {
  uint64_t bits = s->len * 8;
  unsigned char pad = 0x80, z = 0, l[8];
  int i;
  sha_update(s, &pad, 1);
  while (s->n != 56) sha_update(s, &z, 1);
  for (i = 0; i < 8; i++) l[i] = (unsigned char)(bits >> (56 - 8 * i));
  sha_update(s, l, 8);
  for (i = 0; i < 8; i++) sprintf(out + 8 * i, "%08x", s->h[i]);
  out[64] = 0;
}

/* ---- helpers ---- */
static void die(int code, const char *step, const char *what) {
  fprintf(stderr, "vs-aot: %s: %s\n", step, what);
  exit(code);
}
static int exists(const char *p) { struct stat st; return stat(p, &st) == 0; }
static void mkdirs(const char *path) { /* mkdir -p */
  char tmp[4096];
  size_t i, n = strlen(path);
  if (n >= sizeof tmp) die(71, "cache", "path too long");
  memcpy(tmp, path, n + 1);
  for (i = 1; i <= n; i++) {
    if (tmp[i] == '/' || tmp[i] == '\\' || tmp[i] == 0) {
      char c = tmp[i]; tmp[i] = 0;
      if (!exists(tmp) && mkdir_one(tmp) != 0 && errno != EEXIST) die(71, "cache: mkdir", tmp);
      tmp[i] = c;
    }
  }
}
static void cache_dir(char *out, size_t n) {
  const char *v = getenv("VS_AOT_CACHE");
  if (v && *v) { snprintf(out, n, "%s", v); return; }
#if defined(_WIN32)
  v = getenv("LOCALAPPDATA");
  if (v && *v) { snprintf(out, n, "%s\\vs\\aot", v); return; }
#else
  v = getenv("XDG_CACHE_HOME");
  if (v && *v) { snprintf(out, n, "%s/vs/aot", v); return; }
  v = getenv("HOME");
  if (v && *v) { snprintf(out, n, "%s/.cache/vs/aot", v); return; }
#endif
  die(71, "cache", "no VS_AOT_CACHE, XDG_CACHE_HOME, HOME or LOCALAPPDATA");
}
static int run(const char *cmd) { /* a shell command line; its exit status */
  int rc;
  fflush(stdout); fflush(stderr);
  rc = system(cmd);
#if !defined(_WIN32)
  if (rc != -1 && WIFEXITED(rc)) rc = WEXITSTATUS(rc); else if (rc != 0) rc = 1;
#endif
  return rc;
}

/* tier 2's compile recipe, without its paths. The native program's directory is named by the host and a hash of
 * this, so a different CC or recipe is a different artifact, never a stale one (the compiler's version is not in
 * it: an upgraded cc under the same name reuses the old artifact). */
static void recipe(char *out, size_t n) {
  const char *cc = getenv("CC");
#if defined(_WIN32)
  snprintf(out, n, "%s /nologo /O2 all.c bcrypt.lib", cc && *cc ? cc : "cl");
#elif defined(__APPLE__)
  snprintf(out, n, "%s -O2 all.c -lm -pthread", cc && *cc ? cc : "cc");
#else
  snprintf(out, n, "%s -O2 all.c -lm -lrt -pthread", cc && *cc ? cc : "cc");
#endif
}

/* tier 2: the universal C -> this host's native program, published by rename */
static void compile_native(const char *cdir, const char *hostdir, const char *runner, const char *rcp) {
  char cmd[16384], tmp[4096];
  mkdirs(hostdir);
  snprintf(tmp, sizeof tmp, "%s" SEP "runner.tmp%ld" EXE, hostdir, (long) getpid());
#if defined(_WIN32)
  snprintf(cmd, sizeof cmd, "cd /d \"%s\" && %s /Fe\"%s\"", cdir, rcp, tmp);
#else
  snprintf(cmd, sizeof cmd, "cd '%s' && %s -o '%s'", cdir, rcp, tmp);
#endif
  fprintf(stderr, "vs-aot: compiling the module's C for " HOST " (once per module and host)\n");
  if (run(cmd) != 0) { remove(tmp); die(73, "compile", cmd); }
  remove(runner); /* Windows rename does not replace */
  if (rename(tmp, runner) != 0 && !exists(runner)) die(73, "compile: publish", runner);
  remove(tmp);
}

int main(int argc, char **argv) {
  char cache[4096], keydir[4096], cdir[4096], allc[4096], hostdir[4096], runner[4096], mhex[65], key[65];
  char line[512], cmd[16384], rcp[1024], rhex[65];
  unsigned char buf[65536];
  size_t n;
  FILE *f;
  sha256 s;
  const char *build;

  if (argc < 2 || !strcmp(argv[1], "-h") || !strcmp(argv[1], "--help")) {
    fprintf(stderr, "usage: vs-aot <module.wasm> [args...]\n  toolchain %s, host " HOST "\n", VS_AOT_TOOLCHAIN);
    return argc < 2 ? 64 : 0;
  }
  f = fopen(argv[1], "rb");
  if (!f) die(66, "module", argv[1]);
  sha_init(&s);
  while ((n = fread(buf, 1, sizeof buf, f)) > 0) sha_update(&s, buf, n);
  fclose(f);
  sha_hex(&s, mhex);
  snprintf(line, sizeof line, "toolchain:%s\nmodule:%s\n", VS_AOT_TOOLCHAIN, mhex);
  sha_init(&s);
  sha_update(&s, line, strlen(line));
  sha_hex(&s, key);

#ifdef VS_AOT_SISTER_DEFAULT /* the toolchain the build system uses (aot/build compiles its path in) */
  if (!getenv("VS_AOT_SISTER")) {
  #if defined(_WIN32)
    _putenv_s("VS_AOT_SISTER", VS_AOT_SISTER_DEFAULT);
  #else
    setenv("VS_AOT_SISTER", VS_AOT_SISTER_DEFAULT, 1);
  #endif
  }
#endif
  cache_dir(cache, sizeof cache);
  snprintf(keydir, sizeof keydir, "%s" SEP "%s", cache, key);
  snprintf(cdir, sizeof cdir, "%s" SEP "c", keydir);
  snprintf(allc, sizeof allc, "%s" SEP "all.c", cdir);
  recipe(rcp, sizeof rcp);
  sha_init(&s);
  sha_update(&s, rcp, strlen(rcp));
  sha_hex(&s, rhex);
  snprintf(hostdir, sizeof hostdir, "%s" SEP HOST ".%.8s", keydir, rhex);
  snprintf(runner, sizeof runner, "%s" SEP "runner" EXE, hostdir);

  if (!exists(runner)) {
    if (!exists(allc)) { /* tier 3: the build system makes the universal C */
      char failed[4200];
      const char *retry = getenv("VS_AOT_RETRY");
      snprintf(failed, sizeof failed, "%s.failed" SEP "build.log", keydir);
      if (exists(failed) && !(retry && !strcmp(retry, "1"))) {
        /* a build of this module with this toolchain failed: deterministic, so not re-run on every launch */
        fprintf(stderr, "vs-aot: this module's build failed earlier (log %s); VS_AOT_RETRY=1 builds it again\n",
                failed);
        return 72;
      }
      build = getenv("VS_AOT_BUILD");
      if (!build || !*build) build = VS_AOT_BUILD_DEFAULT;
      snprintf(cmd, sizeof cmd, "\"%s\" \"%s\" \"%s\"", build, argv[1], keydir);
      fprintf(stderr, "vs-aot: building module %.12s (key %.12s) ahead of time\n", mhex, key);
      if (run(cmd) != 0 || !exists(allc)) die(72, "build", cmd);
    }
    compile_native(cdir, hostdir, runner, rcp); /* tier 2 */
  }
  /* tier 1: the runner's argv is [runner, module path as given, args...]; AotMain makes the module path the
   * guest's argv[0], as wasmtime does */
  argv[0] = runner;
  fflush(stdout); fflush(stderr);
#if defined(_WIN32)
  {
    intptr_t rc = _spawnv(_P_WAIT, runner, (const char *const *) argv);
    if (rc == -1) die(74, "exec", runner);
    return (int) rc;
  }
#else
  execv(runner, argv);
  die(74, "exec", runner);
  return 74;
#endif
}
