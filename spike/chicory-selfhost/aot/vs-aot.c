/*
 * vs-aot — the universal launcher (docs/chicory-selfhost/STATUS.md, "Native modules"; operator 2026-11-23: "One
 * universal launcher with a build system that outputs universal aot. That runs at native speed.")
 *
 *   vs-aot <module.wasm> [args...]
 *
 * A module runs as native code built ahead of time: emit-c (Endive's parser + a C emitter: Wasm -> C against
 * vsmod.h), this host's C compiler, and the native loader. The launcher finds the module's artifacts by
 * key = sha256("toolchain:<id>\nmodule:<sha256 of the module>\n"), the toolchain id compiled in by aot/build, and
 * takes the cheapest tier present:
 *   1. <cache>/<key>/<host>.<recipe>/module.so  the native object: exec the loader on it,
 *                                               `vs-load <object> <module path as given> [args...]`
 *   2. <cache>/<key>/c/BUILD   the universal C: compile each .c in c/ with this host's C compiler, side by side
 *                              (no JVM), link the objects into one, publish 1.
 *   3. neither                 run the build system (VS_AOT_BUILD, default compiled in) to make 2.
 * The loader is vs-load beside this executable (aot/build builds both); exec passes the guest's exit code through.
 * cache: $VS_AOT_CACHE, else $XDG_CACHE_HOME/vs/aot, else $HOME/.cache/vs/aot (Windows: %LOCALAPPDATA%\vs\aot).
 * CC: the C compiler for tier 2 (default cc; cl on Windows). VS_AOT_JOBS: how many files tier 2 compiles at once
 * (default: the online CPUs; it does not change the object). Every failure names its step and exits 70+.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <sys/stat.h>

#if defined(_WIN32)
  #include <direct.h>
  #include <io.h>
  #include <process.h>
  #include <windows.h>
  #define VS_OS "windows"
  #define EXE ".exe"
  #define SOEXT ".dll"
  #define OBJEXT ".obj"
  #define SEP "\\"
  #define mkdir_one(p) _mkdir(p)
  #define rmdir_one(p) _rmdir(p)
  #define getpid_ _getpid
#else
  #include <dirent.h>
  #include <limits.h>
  #include <time.h>
  #include <unistd.h>
  #include <sys/wait.h>
  #if defined(__APPLE__)
    #include <mach-o/dyld.h>
    #define VS_OS "darwin"
  #elif defined(__linux__)
    #define VS_OS "linux"
  #else
    #define VS_OS "unix"
  #endif
  #define EXE ""
  #define SOEXT ".so"
  #define OBJEXT ".o"
  #define SEP "/"
  #define mkdir_one(p) mkdir(p, 0755)
  #define rmdir_one(p) rmdir(p)
  #define getpid_ getpid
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
static double now_ms(void) {
#if defined(_WIN32)
  return (double) GetTickCount64();
#else
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return ts.tv_sec * 1e3 + ts.tv_nsec / 1e6;
#endif
}
static char *xstrdup(const char *s) {
  char *d = malloc(strlen(s) + 1);
  if (!d) die(71, "memory", "out of memory");
  return strcpy(d, s);
}

/* the directory this executable is in: the loader is its sibling */
static void self_dir(char *out, size_t n, const char *argv0) {
  char p[4096];
  size_t k;
  int ok = 0;
#if defined(_WIN32)
  DWORD r = GetModuleFileNameA(NULL, p, (DWORD) sizeof p);
  ok = r > 0 && r < sizeof p;
#elif defined(__APPLE__)
  char q[4096];
  uint32_t sz = sizeof q;
  ok = _NSGetExecutablePath(q, &sz) == 0 && realpath(q, p) != 0;
#elif defined(__linux__)
  ssize_t r = readlink("/proc/self/exe", p, sizeof p - 1);
  if (r > 0) { p[r] = 0; ok = 1; }
#endif
  if (!ok) {
#if !defined(_WIN32)
    if (!strchr(argv0, '/') || !realpath(argv0, p))
#endif
      snprintf(p, sizeof p, "%s", argv0);
  }
  for (k = strlen(p); k > 0 && p[k - 1] != '/' && p[k - 1] != '\\'; k--) ;
  if (k == 0) { snprintf(out, n, "."); return; }
  p[k - 1] = 0;
  snprintf(out, n, "%s", p);
}

/* tier 2's recipe, without its paths: how each C file is compiled, and how the objects are linked (link flags
 * before the objects, libraries after them). The native object's directory is named by the host and a hash of
 * this, so a different CC or recipe is a different artifact, never a stale one (the compiler's version is not in
 * it: an upgraded cc under the same name reuses the old object). */
typedef struct { char comp[1024], link[1024], libs[256]; } recipe_t;
/* VS_GUARD (vsmod.h): on a 64-bit POSIX host the loader reserves each memory's whole address window, so loads and
 * stores go unchecked and the guard pages trap */
#if UINTPTR_MAX > 0xffffffffu
#define VS_AOT_GUARD " -DVS_GUARD"
#else
#define VS_AOT_GUARD ""
#endif
static void recipe(recipe_t *r) {
  const char *cc = getenv("CC");
#if defined(_WIN32)
  cc = cc && *cc ? cc : "cl";
  snprintf(r->comp, sizeof r->comp, "%s /nologo /O2 /c", cc);
  snprintf(r->link, sizeof r->link, "%s /nologo /LD", cc);
  r->libs[0] = 0;
#elif defined(__APPLE__)
  cc = cc && *cc ? cc : "cc";
  snprintf(r->comp, sizeof r->comp, "%s -O2 -fPIC -fvisibility=hidden%s -c", cc, VS_AOT_GUARD);
  snprintf(r->link, sizeof r->link, "%s -shared -undefined dynamic_lookup", cc); /* vs_* come from the loader */
  snprintf(r->libs, sizeof r->libs, "-lm");
#else
  cc = cc && *cc ? cc : "cc";
  snprintf(r->comp, sizeof r->comp, "%s -O2 -fPIC -fvisibility=hidden%s -c", cc, VS_AOT_GUARD);
  snprintf(r->link, sizeof r->link, "%s -shared", cc);
  snprintf(r->libs, sizeof r->libs, "-lm");
#endif
}

static int jobs_default(void) {
  const char *v = getenv("VS_AOT_JOBS");
  long n = v && *v ? strtol(v, 0, 10) : 0;
  if (n > 0) return (int) n;
#if defined(_WIN32)
  { SYSTEM_INFO si; GetSystemInfo(&si); n = (long) si.dwNumberOfProcessors; }
#else
  n = sysconf(_SC_NPROCESSORS_ONLN);
#endif
  return n > 0 ? (int) n : 1;
}

/* the .c files of the universal C, sorted (the link order, so the object does not depend on readdir's order) */
static int cmpstr(const void *a, const void *b) { return strcmp(*(char *const *) a, *(char *const *) b); }
static char **list_c(const char *dir, int *count) {
  char **v = 0;
  int n = 0, cap = 0;
#if defined(_WIN32)
  struct _finddata_t fd;
  intptr_t h;
  char pat[4200];
  snprintf(pat, sizeof pat, "%s\\*.c", dir);
  h = _findfirst(pat, &fd);
  if (h != -1) {
    do {
      if (n == cap) { cap = cap ? 2 * cap : 16; v = realloc(v, cap * sizeof *v); if (!v) die(71, "memory", dir); }
      v[n++] = xstrdup(fd.name);
    } while (_findnext(h, &fd) == 0);
    _findclose(h);
  }
#else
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
#endif
  if (n) qsort(v, n, sizeof *v, cmpstr);
  *count = n;
  return v;
}

/* run the command lines, at most `jobs` at once; the index of the first that failed, or -1. After a failure no
 * further command starts; the running ones are waited for. */
static int run_all(char **cmds, int n, int jobs) {
  int next = 0, bad = -1;
  fflush(stdout); fflush(stderr);
#if defined(_WIN32)
  { /* wait for the oldest: no wait-for-any on spawned handles */
    intptr_t *h = calloc(n ? n : 1, sizeof *h);
    const char *sh = getenv("COMSPEC");
    int done = 0;
    if (!sh || !*sh) sh = "cmd.exe";
    while (done < next || (bad < 0 && next < n)) {
      while (bad < 0 && next < n && next - done < jobs) {
        h[next] = _spawnl(_P_NOWAIT, sh, sh, "/c", cmds[next], NULL);
        if (h[next] == -1) bad = next;
        next++;
      }
      if (done < next) {
        int st = 0;
        if (h[done] != -1 && (_cwait(&st, h[done], 0) == -1 || st != 0) && bad < 0) bad = done;
        done++;
      }
    }
    free(h);
  }
#else
  {
    pid_t *pid = calloc(n ? n : 1, sizeof *pid);
    int running = 0, k;
    for (;;) {
      while (bad < 0 && next < n && running < jobs) {
        pid_t p = fork();
        if (p == 0) { execl("/bin/sh", "sh", "-c", cmds[next], (char *) 0); _exit(127); }
        if (p < 0) { bad = next; break; }
        pid[next++] = p;
        running++;
      }
      if (running == 0) break;
      {
        int st;
        pid_t p = waitpid(-1, &st, 0);
        if (p < 0) { if (errno == EINTR) continue; break; }
        for (k = 0; k < next; k++)
          if (pid[k] == p) {
            pid[k] = 0;
            running--;
            if (!(WIFEXITED(st) && WEXITSTATUS(st) == 0) && bad < 0) bad = k;
            break;
          }
      }
    }
    free(pid);
  }
#endif
  return bad;
}

/* tier 2: the universal C -> this host's native object. Each .c is compiled by its own compiler process, `jobs`
 * at once, into a private build directory; one link makes the object, published by rename. */
static void compile_native(const char *cdir, const char *hostdir, const char *obj, const recipe_t *r) {
  char tmpdir[4600], tmpobj[4600], **srcs, **objs, **cmds, *link;
  size_t ll;
  int n, i, bad, jobs;
  double t0 = now_ms(), t1;
  srcs = list_c(cdir, &n);
  if (n == 0) die(73, "compile: no C files in", cdir);
  mkdirs(hostdir);
  snprintf(tmpdir, sizeof tmpdir, "%s" SEP "build.%ld", hostdir, (long) getpid_());
  mkdirs(tmpdir);
  objs = calloc(n, sizeof *objs);
  cmds = calloc(n, sizeof *cmds);
  if (!objs || !cmds) die(71, "memory", "out of memory");
  snprintf(tmpobj, sizeof tmpobj, "%s" SEP "module.tmp%ld" SOEXT, hostdir, (long) getpid_());
  ll = strlen(r->link) + strlen(r->libs) + strlen(tmpobj) + 32;
  for (i = 0; i < n; i++) {
    size_t len = strlen(srcs[i]) - 2; /* without .c */
    size_t m = strlen(tmpdir) + len + 16;
    objs[i] = malloc(m);
    cmds[i] = malloc(strlen(r->comp) + strlen(cdir) + strlen(srcs[i]) + m + 32);
    if (!objs[i] || !cmds[i]) die(71, "memory", "out of memory");
    snprintf(objs[i], m, "%s" SEP "%.*s" OBJEXT, tmpdir, (int) len, srcs[i]);
#if defined(_WIN32)
    sprintf(cmds[i], "%s \"%s" SEP "%s\" /Fo\"%s\"", r->comp, cdir, srcs[i], objs[i]);
#else
    sprintf(cmds[i], "%s '%s" SEP "%s' -o '%s'", r->comp, cdir, srcs[i], objs[i]);
#endif
    ll += strlen(objs[i]) + 3;
  }
  jobs = jobs_default();
  if (jobs > n) jobs = n;
  fprintf(stderr, "vs-aot: compiling %d C files for " HOST ", %d at a time (once per module and host)\n", n, jobs);
  bad = run_all(cmds, n, jobs);
  t1 = now_ms();
  link = malloc(ll);
  if (!link) die(71, "memory", "out of memory");
  if (bad < 0) {
#if defined(_WIN32)
    sprintf(link, "%s /Fe\"%s\"", r->link, tmpobj);
    for (i = 0; i < n; i++) { strcat(link, " \""); strcat(link, objs[i]); strcat(link, "\""); }
#else
    sprintf(link, "%s -o '%s'", r->link, tmpobj);
    for (i = 0; i < n; i++) { strcat(link, " '"); strcat(link, objs[i]); strcat(link, "'"); }
#endif
    if (*r->libs) { strcat(link, " "); strcat(link, r->libs); }
    if (run(link) != 0) bad = n;
  }
  for (i = 0; i < n; i++) remove(objs[i]);
  rmdir_one(tmpdir);
  if (bad >= 0) { remove(tmpobj); die(73, bad < n ? "compile" : "link", bad < n ? cmds[bad] : link); }
  remove(obj); /* Windows rename does not replace */
  if (rename(tmpobj, obj) != 0 && !exists(obj)) die(73, "link: publish", obj);
  remove(tmpobj);
  fprintf(stderr, "vs-aot: compiled in %.0f ms, linked in %.0f ms\n", t1 - t0, now_ms() - t1);
  for (i = 0; i < n; i++) { free(srcs[i]); free(objs[i]); free(cmds[i]); }
  free(srcs); free(objs); free(cmds); free(link);
}

int main(int argc, char **argv) {
  char cache[4096], keydir[4200], cdir[4300], built[4400], hostdir[4300], obj[4400], selfdir[4096], loader[4200];
  char mhex[65], key[65], rhex[65], line[512], cmd[16384], rs[2400];
  unsigned char buf[65536];
  size_t n;
  int i;
  FILE *f;
  sha256 s;
  recipe_t r;
  const char *build;
  char **largv;

  self_dir(selfdir, sizeof selfdir, argv[0]);
  snprintf(loader, sizeof loader, "%s" SEP "vs-load" EXE, selfdir);
  if (argc < 2 || !strcmp(argv[1], "-h") || !strcmp(argv[1], "--help")) {
    fprintf(stderr, "usage: vs-aot <module.wasm> [args...]\n  toolchain %s, host " HOST ", loader %s\n",
            VS_AOT_TOOLCHAIN, loader);
    return argc < 2 ? 64 : 0;
  }
  if (!exists(loader)) die(74, "loader (vs-load, built beside vs-aot by aot/build)", loader);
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

  cache_dir(cache, sizeof cache);
  snprintf(keydir, sizeof keydir, "%s" SEP "%s", cache, key);
  snprintf(cdir, sizeof cdir, "%s" SEP "c", keydir);
  snprintf(built, sizeof built, "%s" SEP "BUILD", cdir);
  recipe(&r);
  snprintf(rs, sizeof rs, "compile: %s\nlink: %s %s\n", r.comp, r.link, r.libs);
  sha_init(&s);
  sha_update(&s, rs, strlen(rs));
  sha_hex(&s, rhex);
  snprintf(hostdir, sizeof hostdir, "%s" SEP HOST ".%.8s", keydir, rhex);
  snprintf(obj, sizeof obj, "%s" SEP "module" SOEXT, hostdir);

  if (!exists(obj)) {
    if (!exists(built)) { /* tier 3: the build system makes the universal C */
      char failed[4300];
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
      if (run(cmd) != 0 || !exists(built)) die(72, "build", cmd);
    }
    compile_native(cdir, hostdir, obj, &r); /* tier 2 */
  }
  /* tier 1: vs-load <object> <module path as given> [args...]; the loader makes the module path the guest's
   * argv[0], as wasmtime does, and exits with the guest's code */
  largv = malloc((size_t) (argc + 2) * sizeof *largv);
  if (!largv) die(71, "memory", "out of memory");
  largv[0] = loader;
  largv[1] = obj;
  for (i = 1; i < argc; i++) largv[i + 1] = argv[i];
  largv[argc + 1] = 0;
  fflush(stdout); fflush(stderr);
#if defined(_WIN32)
  {
    intptr_t rc = _spawnv(_P_WAIT, loader, (const char *const *) largv);
    if (rc == -1) die(74, "exec", loader);
    return (int) rc;
  }
#else
  execv(loader, largv);
  die(74, "exec", loader);
  return 74;
#endif
}
