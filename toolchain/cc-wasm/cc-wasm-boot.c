/*
 * cc-wasm-boot — a C compiler command that IS clang.wasm + lld.wasm on wasmtime, with no other native program: the
 * compiler of a fresh clone's first build (bin/vs builds this file with clang.wasm itself, then aot/build.c with it,
 * then the engine through it: VS_ENGINE_CC), and of the cc-wasm driver's own native object under the cc-wasm launcher
 * (vs-aot.c cc_name: the launcher's host needs a compiler that is not the launcher; before this, the host cc).
 *
 *   cc-wasm-boot [clang args…]     compile (-c, -S, -E, …: one clang run) or compile-and-link (each source to an
 *                                  object beside the output, `clang -###` for the link line, lld run on it, chmod +x)
 *   cc-wasm-boot --prepare         an install's or upgrade's step (vs.c THE PREPARE): the module fetched, and beside it the one
 *                                  precompiled at the factory for the pinned wasmtime (pin.h CC_WASM_PIN_READY). Compiles nothing:
 *                                  with no such file for this machine or its wasmtime, the first compile precompiles, as before
 *   cc-wasm-boot --prepare-behind  the same, going on after this command returned: a program's start needs no C compiler in its first
 *                                  seconds. A compile that comes sooner waits for it (prepare_gate), at most VS_CC_WASM_PREPARE_S
 *                                  seconds (default 600). What fails is said on the launch's stderr; all it said is in <dir>/prepare.log
 *
 * The same defaults as toolchain/cc-wasm.vs (the driver it stands in for): --target=<the host's>, -resource-dir <the
 * module's resource/>, --sysroot=/ for *-linux-gnu, -isysroot $SDKROOT or `xcrun --show-sdk-path` on a Mac, and
 * -working-directory $PWD (clang in WASI has no cwd). The module: $VS_CC_WASM, else <cache>/vs/cc-wasm/<pin.h's
 * module for this CPU>, fetched by digest on first use (cc-wasm.c fetch_module). wasmtime: $WASMTIME_BIN, $WASMTIME,
 * else wasmtime on PATH. Nothing here calls vs-aot or the cc-wasm launcher, so it cannot recurse.
 */
#define main cc_wasm_launcher_main
#include "cc-wasm.c"
#undef main

static const char *wasmtime_bin(void) {
  const char *w = getenv("WASMTIME_BIN");
  if (!w || !*w) w = getenv("WASMTIME");
  return w && *w ? w : "wasmtime";
}

static char MODULE[PATH_MAX], MODDIR[PATH_MAX], RESDIR[PATH_MAX + 16], BINDIR[PATH_MAX + 16], CWD[PATH_MAX];

/* THE PRECOMPILED MODULE. `wasmtime run -C cache=y <module>` re-hashes the ~86 MB module and deserializes its code on
 * every run: MEASURED 2026-12-01 (box, wasmtime 45.0.1) 0.96-1.13 s before clang starts, ~4x the -O2 compile of a
 * typical front file — so the 1,336-file first build was mostly wasmtime startup. `wasmtime compile` once into
 * <module>.<wasmtime's identity>.cwasm and `run --allow-precompiled` mmaps it: 32-50 ms. 14 front files at -O2, one
 * at a time: 15,999 ms cached vs 3,493 ms precompiled. Keyed by the wasmtime binary (inode, size, mtime), so an
 * upgraded wasmtime compiles a new one; built once under an flock; any failure keeps the cached path.
 * VS_CC_WASM_PRECOMPILED=0 opts out. */
static char CWASM[PATH_MAX + 96];
/* macOS: NO NATIVE UNWIND TABLES IN THE PRECOMPILED MODULE. wasmtime hands macOS's libunwind one entry per function
 * (__register_frame) and takes each back when the module is dropped (__deregister_frame), and libunwind searches its
 * whole list for each one: quadratic in the module's functions. MEASURED 2026-12-07 (M5, wasmtime 45.0.1,
 * `cc-wasm-boot --version`): clang's output at 0.03 s, the process exit at 5.2 s, every sample of the main thread in
 * CodeMemory::drop -> __deregister_frame. A module of N one-line functions that returns from _start: N=40,000 0.23 s,
 * N=80,000 0.82 s; compiled with -C native-unwind-info=n, 0.00 s both. A run that ends in proc_exit skips the drop
 * (wasmtime exits the process), so only a clang that returns 0 from main paid it: every successful compile. Traps
 * and backtraces do not read these tables (frame pointers; Mach exception ports). The name carries ".nu", so a
 * module precompiled with the tables is not reused; it is removed once this one is built. Linux's libgcc takes the
 * whole table in one call (0.037 s there) and keeps its module as it was. */
#ifdef __APPLE__
  #define CWASM_TAG ".nu"
#else
  #define CWASM_TAG ""
#endif
static const char *which(const char *b, char *out, size_t cap) {
  if (strchr(b, '/')) { snprintf(out, cap, "%s", b); return access(out, X_OK) == 0 ? out : 0; }
  const char *path = getenv("PATH");
  for (const char *p = path; p && *p;) {
    const char *c = strchr(p, ':');
    size_t L = c ? (size_t) (c - p) : strlen(p);
    snprintf(out, cap, "%.*s/%s", (int) L, p, b);
    if (L && access(out, X_OK) == 0) return out;
    p = c ? c + 1 : 0;
  }
  return 0;
}
static int READY_NOT;   /* the precompiled module was to be laid and was not */
static int PREPARE;   /* cc-wasm-boot --prepare: 1, --prepare-behind: 2 */
static int ERR_FD = -1;       /* --prepare-behind: the launch's stderr, held no longer than the launch lives */
static void prepare_say(const char *what) {
  char m[256];
  int n = snprintf(m, sizeof m, "vs: the ready-made C compiler could not be laid (%s); the first compile makes it instead\n", what);
  if (ERR_FD >= 0 && write(ERR_FD, m, (size_t) n) < 0) {}
}
#ifndef _WIN32
static volatile sig_atomic_t LEFT_S;
static pid_t LAUNCH;
static void prepare_tick(int sig) {   /* each second; only async-signal-safe calls */
  static const char late[] = "vs: the ready-made C compiler took too long; the first compile makes it instead\n";
  (void) sig;
  if (ERR_FD >= 0 && kill(LAUNCH, 0) != 0) { close(ERR_FD); ERR_FD = -1; }
  if (--LEFT_S > 0) { alarm(1); return; }
  if (ERR_FD >= 0 && write(ERR_FD, late, sizeof late - 1) < 0) {}
  kill(0, SIGKILL);   /* its own group: the transfer too. The lock falls with it */
}
static void prepare_behind(const char *dir) {
  char p[PATH_MAX];
  const char *lim = getenv("VS_CC_WASM_PREPARE_S");
  struct sigaction sa;
  LAUNCH = getppid();
  if (fork() > 0) _exit(0);   /* the lock stays with the child */
  setpgid(0, 0);
  ERR_FD = fcntl(2, F_DUPFD_CLOEXEC, 3);
  snprintf(p, sizeof p, "%s/prepare.log", dir);
  int fd = open(p, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644), nul = open("/dev/null", O_RDWR | O_CLOEXEC);
  if (nul >= 0) { dup2(nul, 0); dup2(nul, 1); }
  if (fd >= 0) dup2(fd, 2); else if (nul >= 0) dup2(nul, 2);
  LEFT_S = lim && atoi(lim) > 0 ? atoi(lim) : 600;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = prepare_tick;
  sa.sa_flags = SA_RESTART;
  sigaction(SIGALRM, &sa, 0);
  alarm(1);
}
#endif
/* <dir>/.prepare, held by a prepare from before its first byte to its last: a compile meanwhile waits here instead of fetching and
 * compiling the module a second time. The kernel drops the lock of a killed prepare, and the compile then makes the module itself */
static void prepare_gate(const char *dir) {
  char p[PATH_MAX];
  snprintf(p, sizeof p, "%s/.prepare", dir);
  if (PREPARE && !mkdirs(dir)) exit(69);
  int fd = open(p, PREPARE ? O_CREAT | O_RDWR : O_RDONLY, 0644);
  if (fd < 0) { if (PREPARE) exit(69); return; }
  if (!PREPARE) { while (flock(fd, LOCK_SH) != 0 && errno == EINTR) {} close(fd); return; }
  if (flock(fd, LOCK_EX | (PREPARE == 2 ? LOCK_NB : 0)) != 0) exit(0);   /* another prepare is at it */
#ifndef _WIN32
  if (PREPARE == 2) prepare_behind(dir);
#endif
}
/* the install's stamp (vs.c cc_stamp): the C compiler stands ready */
static void prepare_stamp(void) {
  char p[PATH_MAX + 16];
  if (!CWASM[0]) return;
  snprintf(p, sizeof p, "%s/prepared", MODDIR);
  FILE *f = fopen(p, "w");
  if (f) fclose(f);
}
#ifdef CC_WASM_PIN_READY
/* the module precompiled at the factory, into `tmp`: 1 when it is the pinned one and the wasmtime here is the one it is for */
static int ready_fetch(const char *tmp) {
  static const char *want[] = {CC_WASM_PIN_READY_GZ0_SHA256, CC_WASM_PIN_READY_GZ1_SHA256};
  char gz[2][PATH_MAX + 160], v[128] = "", name[160];
  char *a[] = {(char *) wasmtime_bin(), "--version", 0};
  int ok = spawn_to(a, tmp);
  FILE *f = fopen(tmp, "r");
  if (f) { if (!fgets(v, sizeof v, f)) v[0] = 0; fclose(f); }
  unlink(tmp);
  if (!ok || strncmp(v, "wasmtime " CC_WASM_PIN_READY_WASMTIME, strlen("wasmtime " CC_WASM_PIN_READY_WASMTIME))
      || (v[strlen("wasmtime " CC_WASM_PIN_READY_WASMTIME)] > ' ')) {
    fprintf(stderr, "cc-wasm-boot: the precompiled module is for wasmtime " CC_WASM_PIN_READY_WASMTIME ", here is %s", *v ? v : "none\n");
    return 0;
  }
  for (int i = 0; i < 2; i++) snprintf(gz[i], sizeof gz[i], "%s.gz%d", tmp, i);
  for (int i = 0; ok && i < 2; i++) {
    snprintf(name, sizeof name, CC_WASM_PIN_READY ".gz.%d", i);
    ok = get_file(name, gz[i]) && sha_is(gz[i], want[i]);
  }
  if (ok) {   /* the second after the first: one gzip stream */
    static char b[1 << 16];
    FILE *o = fopen(gz[0], "ab"), *in = fopen(gz[1], "rb");
    size_t k;
    ok = o && in;
    while (ok && (k = fread(b, 1, sizeof b, in)) > 0) ok = fwrite(b, 1, k, o) == k;
    if (in) { ok = ok && !ferror(in); fclose(in); }
    if (o && fclose(o)) ok = 0;
    char *z[] = {"gzip", "-dc", gz[0], 0};
    ok = ok && spawn_to(z, tmp) && sha_is(tmp, CC_WASM_PIN_READY_SHA256);
  }
  for (int i = 0; i < 2; i++) unlink(gz[i]);
  if (!ok) unlink(tmp);
  return ok;
}
#else
static int ready_fetch(const char *tmp) { (void) tmp; return 0; }
#endif
static void cwasm_init(int fetched) {
  const char *off = getenv("VS_CC_WASM_PRECOMPILED");
  char w[PATH_MAX], tmp[PATH_MAX + 128], lk[PATH_MAX + 128];
  struct stat st;
  CWASM[0] = 0;
  struct stat ms;
  if ((off && !strcmp(off, "0")) || !which(wasmtime_bin(), w, sizeof w) || stat(w, &st) != 0 || stat(MODULE, &ms) != 0) { if (fetched) warm_cache(MODULE); return; }
  {
    char base[PATH_MAX];
    snprintf(base, sizeof base, "%s", MODULE);
    size_t L = strlen(base);
    if (L > 5 && !strcmp(base + L - 5, ".wasm")) base[L - 5] = 0;
    /* keyed by the wasmtime binary and by the module file itself (a module replaced in place never reuses the old code) */
    snprintf(CWASM, sizeof CWASM, "%s.%llx-%llx-%llx.%llx-%llx" CWASM_TAG ".cwasm", base, (unsigned long long) st.st_ino,
             (unsigned long long) st.st_size, (unsigned long long) st.st_mtime, (unsigned long long) ms.st_size,
             (unsigned long long) ms.st_mtime);
  }
  if (access(CWASM, R_OK) == 0) return;
  snprintf(lk, sizeof lk, "%s.lock", CWASM);
  int fd = open(lk, O_CREAT | O_RDWR, 0644);
  if (fd >= 0) flock(fd, LOCK_EX);
  if (access(CWASM, R_OK) != 0) {
    snprintf(tmp, sizeof tmp, "%s.part%ld", CWASM, (long) getpid());
    if (PREPARE) {
      snprintf(tmp, sizeof tmp, "%s.ready", CWASM);   /* one name: what a killed prepare left is written over */
      if (!ready_fetch(tmp) || rename(tmp, CWASM) != 0) { unlink(tmp); fprintf(stderr, "cc-wasm-boot: no precompiled module for this machine: the first compile makes it\n"); READY_NOT = 1; }
      goto made;
    }
#ifdef __APPLE__
    char *a[] = {(char *) wasmtime_bin(), "compile", "-W", "max-wasm-stack=8388608", "-C", "native-unwind-info=n", MODULE, "-o", tmp, 0};
#else
    char *a[] = {(char *) wasmtime_bin(), "compile", "-W", "max-wasm-stack=8388608", MODULE, "-o", tmp, 0};
#endif
    fprintf(stderr, "cc-wasm-boot: precompiling the module for this wasmtime (once)\n");
    if (!spawn_quiet(a) || rename(tmp, CWASM) != 0) { unlink(tmp); fprintf(stderr, "cc-wasm-boot: precompile failed; using wasmtime's cache\n"); if (fetched) warm_cache(MODULE); }
#ifdef __APPLE__
    else { /* the module precompiled with unwind tables, and its lock: the same name without the tag */
      char old[PATH_MAX + 128];
      size_t L = strlen(CWASM), T = strlen(CWASM_TAG ".cwasm");
      snprintf(old, sizeof old, "%.*s.cwasm", (int) (L - T), CWASM);
      unlink(old);
      snprintf(old, sizeof old, "%.*s.cwasm.lock", (int) (L - T), CWASM);
      unlink(old);
    }
#endif
  }
made:
  if (fd >= 0) { flock(fd, LOCK_UN); close(fd); }
  if (access(CWASM, R_OK) != 0) CWASM[0] = 0;
}

static int module_init(void) {
  int fetched = 0;
  const char *m = getenv("VS_CC_WASM"), *x = getenv("XDG_CACHE_HOME"), *hm = getenv("HOME");
  if (m && *m) snprintf(MODULE, sizeof MODULE, "%s", m);
  else {
    char dir[PATH_MAX - 64];
    if (x && *x) snprintf(dir, sizeof dir, "%s/vs/cc-wasm", x);
    else snprintf(dir, sizeof dir, "%s/.cache/vs/cc-wasm", hm && *hm ? hm : "");
    snprintf(MODULE, sizeof MODULE, "%s/" CC_WASM_PIN_MOD, dir);
    prepare_gate(dir);
    if (access(MODULE, F_OK) != 0) {
      const char *nf = getenv("VS_CC_WASM_NO_FETCH");
      if (nf && *nf && strcmp(nf, "0")) { fprintf(stderr, "cc-wasm-boot: no module at %s (VS_CC_WASM_NO_FETCH)\n", MODULE); return 0; }
      WARM_CACHE = 0;
      fetched = 1;
      if (!fetch_module(dir)) { fprintf(stderr, "cc-wasm-boot: the module fetch failed\n"); return 0; }
    }
  }
  snprintf(MODDIR, sizeof MODDIR, "%s", MODULE);
  { char *s = strrchr(MODDIR, '/'); if (s) *s = 0; else snprintf(MODDIR, sizeof MODDIR, "."); }
  const char *r = getenv("VS_CC_WASM_RESOURCE");
  snprintf(RESDIR, sizeof RESDIR, "%s", r && *r ? r : "");
  if (!*RESDIR) snprintf(RESDIR, sizeof RESDIR, "%s/resource", MODDIR);
  snprintf(BINDIR, sizeof BINDIR, "%s/bin/", MODDIR);
  if (!getcwd(CWD, sizeof CWD)) snprintf(CWD, sizeof CWD, "/");
  cwasm_init(fetched);
  return 1;
}

/* the wasmtime argv prefix that runs multicall `tool` of the module; n slots used */
static int engine(char **a, const char *tool) {
  static char pwd[PATH_MAX + 8], tmp[PATH_MAX + 16];
  const char *t = getenv("TMPDIR");
  int n = 0;
  snprintf(pwd, sizeof pwd, "PWD=%s", CWD);
  snprintf(tmp, sizeof tmp, "TMPDIR=%s", t && *t ? t : "/tmp");
  a[n++] = (char *) wasmtime_bin(); a[n++] = "run";
  if (CWASM[0]) a[n++] = "--allow-precompiled"; else { a[n++] = "-C"; a[n++] = "cache=y"; }
  a[n++] = "-W"; a[n++] = "max-wasm-stack=8388608"; a[n++] = "--dir"; a[n++] = "/::/"; a[n++] = "--env"; a[n++] = pwd;
  a[n++] = "--env"; a[n++] = tmp; a[n++] = "--argv0"; a[n++] = (char *) tool; a[n++] = CWASM[0] ? CWASM : MODULE;
  return n;
}

/* a SIGTERM (vs-aot stopping a stalled compile) takes the wasmtime child with it, so nothing is left running */
static volatile pid_t RUN_CHILD;
static void on_term(int sig) {
  if (RUN_CHILD > 0) kill(RUN_CHILD, SIGKILL);
  signal(sig, SIG_DFL);
  raise(sig);
}

static int run_argv(char **a) {
  pid_t pid;
  int st = 0;
  signal(SIGTERM, on_term);
  if (getenv("VS_CC_WASM_VERBOSE")) { fprintf(stderr, "cc-wasm-boot:"); for (char **p = a; *p; p++) fprintf(stderr, " %s", *p); fprintf(stderr, "\n"); }
  if (posix_spawnp(&pid, a[0], 0, 0, a, environ) != 0) { fprintf(stderr, "cc-wasm-boot: cannot run %s\n", a[0]); return 127; }
  RUN_CHILD = pid;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + (WIFSIGNALED(st) ? WTERMSIG(st) : 0);
}

static int has_prefix(int argc, char **argv, const char *p) {
  for (int i = 0; i < argc; i++) if (!strncmp(argv[i], p, strlen(p))) return 1;
  return 0;
}
static const char *target_of(int argc, char **argv) {
  for (int i = 0; i < argc; i++) {
    if (!strncmp(argv[i], "--target=", 9)) return argv[i] + 9;
    if (!strcmp(argv[i], "-target") && i + 1 < argc) return argv[i + 1];
  }
  return 0;
}
static const char *host_triple(void) {
  const char *v = getenv("VS_CC_WASM_TARGET");
  if (v && *v) return v;
#if defined(__APPLE__)
#if defined(__aarch64__)
  return "arm64-apple-macos11";
#else
  return "x86_64-apple-macos11";
#endif
#elif defined(__aarch64__)
  return "aarch64-unknown-linux-gnu";
#else
  return "x86_64-unknown-linux-gnu";
#endif
}

/* one line of a command's stdout (trimmed), or 0 */
static char *capture_line(char *const argv[], char *buf, size_t n) {
  int p[2];
  pid_t pid;
  posix_spawn_file_actions_t fa;
  if (pipe(p) != 0) return 0;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_adddup2(&fa, p[1], 1);
  posix_spawn_file_actions_addclose(&fa, p[0]);
  int r = posix_spawnp(&pid, argv[0], &fa, 0, argv, environ);
  posix_spawn_file_actions_destroy(&fa);
  close(p[1]);
  if (r != 0) { close(p[0]); return 0; }
  size_t k = 0;
  ssize_t g;
  while (k + 1 < n && (g = read(p[0], buf + k, n - 1 - k)) > 0) k += (size_t) g;
  buf[k] = 0;
  close(p[0]);
  int st;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  buf[strcspn(buf, "\r\n")] = 0;
  return WIFEXITED(st) && WEXITSTATUS(st) == 0 && *buf ? buf : 0;
}

/* the driver's defaults ahead of the caller's args into a (from slot n); returns the new n */
static int defaults(char **a, int n, int argc, char **argv) {
  static char tgt[128], rd[PATH_MAX + 32], sdk[PATH_MAX];
  const char *t = target_of(argc, argv);
  a[n++] = "-working-directory"; a[n++] = CWD;
  if (!t) { t = host_triple(); snprintf(tgt, sizeof tgt, "--target=%s", t); a[n++] = tgt; }
  if (!has_prefix(argc, argv, "-resource-dir")) { a[n++] = "-resource-dir"; a[n++] = RESDIR; (void) rd; }
  if (!has_prefix(argc, argv, "--sysroot") && !has_prefix(argc, argv, "-isysroot")) {
    if (strstr(t, "linux")) a[n++] = "--sysroot=/";
    else if (strstr(t, "apple") || strstr(t, "darwin")) {
      const char *s = getenv("SDKROOT");
      char *x[] = {"xcrun", "--show-sdk-path", 0};
      if (s && *s) snprintf(sdk, sizeof sdk, "%s", s);
      else if (!capture_line(x, sdk, sizeof sdk)) sdk[0] = 0;
      if (*sdk) { a[n++] = "-isysroot"; a[n++] = sdk; }
    }
  }
  return n;
}

static int source_p(const char *s) {
  static const char *ext[] = {".c", ".cc", ".cpp", ".cxx", ".s", ".S", ".m", 0};
  if (*s == '-') return 0;
  size_t L = strlen(s);
  for (int i = 0; ext[i]; i++) { size_t e = strlen(ext[i]); if (L > e && !strcmp(s + L - e, ext[i])) return 1; }
  return 0;
}

/* split one `clang -###` line ( "a" "b" … , backslash escapes) into argv; returns the count */
static int unquote(char *line, char **out, int max) {
  int n = 0;
  char *p = line, *w;
  while (*p && n < max - 1) {
    while (*p == ' ') p++;
    if (*p != '"') break;
    p++;
    w = p;
    out[n++] = w;
    while (*p && *p != '"') { if (*p == '\\' && p[1]) p++; *w++ = *p++; }
    if (*p == '"') p++;
    *w = 0;
  }
  out[n] = 0;
  return n;
}

/* THE LINKER'S LINE IS ASKED ONCE. `clang -###` says what line a link is; it takes a start of clang of its own, and the
 * answer is the same for every link of the same flags on one host but for the objects and the output. MEASURED 2026-12-28
 * (this box): a compile session's module of 3.6 KB linked in 243 ms, the linker's own run 41 ms of it. So the line is kept
 * beside the module, the linker's name and then a word a line, the objects' place and the output's as marks, under the sha256
 * of the compiler (the module file's name, size and time, as cwasm_init's), the folder and the flags, the caller's and the
 * driver's own (defaults: target, resource folder, sysroot). A link that fails by a kept line (the host's C library was
 * replaced) forgets it and asks again. No line is kept of a link that also compiles, whose objects do not stand together,
 * or that clang says in more than one command. */
#define LINE_OBJS "\x01objects"
#define LINE_OUT "\x01output"
static int line_name(char *out, size_t cap, int nf, char **flags, int nobj) {
  sha256 s;
  char hex[65], id[80];
  struct stat ms;
  char **d = calloc((size_t) nf + 64, sizeof *d);
  if (!d || stat(MODULE, &ms) != 0) { free(d); return 0; }
  sha_init(&s);
  sha_update(&s, "link-line-v1", 13);
  sha_update(&s, MODULE, strlen(MODULE) + 1);
  snprintf(id, sizeof id, "%llx-%llx", (unsigned long long) ms.st_size, (unsigned long long) ms.st_mtime);
  sha_update(&s, id, strlen(id) + 1);
  sha_update(&s, CWD, strlen(CWD) + 1);
  for (int i = 0, k = defaults(d, 0, nf, flags); i < k; i++) sha_update(&s, d[i], strlen(d[i]) + 1);
  sha_update(&s, "", 1);
  free(d);
  for (int i = 0; i < nf; i++) if (!flags[i][0] || strchr(flags[i], '\n')) return 0; else sha_update(&s, flags[i], strlen(flags[i]) + 1);
  sha_hex(&s, hex);
  return nobj > 0 && (size_t) snprintf(out, cap, "%s/link-%.32s", MODDIR, hex) < cap;
}
static void line_keep(const char *name, const char *tool, int k, char **la, int nobj, char **objs, const char *base) {
  char tmp[PATH_MAX + 128];
  int at = -1, outs = 0;
  for (int j = 1; j < k; j++) {
    if (!la[j][0] || la[j][0] == 1 || strchr(la[j], '\n')) return;
    if (!strcmp(la[j], base)) outs++;
    if (at < 0 && !strcmp(la[j], objs[0])) at = j;
  }
  if (at < 0 || outs != 1 || at + nobj > k) return;
  for (int i = 0; i < nobj; i++) if (strcmp(la[at + i], objs[i])) return;
  snprintf(tmp, sizeof tmp, "%s.%ld", name, (long) getpid());
  FILE *f = fopen(tmp, "w");
  if (!f) return;
  fprintf(f, "%s\n", tool);
  for (int j = 1; j < k; j++) {
    if (j == at) { fputs(LINE_OBJS "\n", f); j += nobj - 1; }
    else fprintf(f, "%s\n", strcmp(la[j], base) ? la[j] : LINE_OUT);
  }
  if (fclose(f) != 0 || rename(tmp, name) != 0) remove(tmp);
}
/* the link by its kept line: 0 done, -1 no such line (or it failed, and is forgotten) */
static int line_link(const char *name, int nobj, char **objs, char *base) {
  static char line[PATH_MAX * 2];
  FILE *f = fopen(name, "r");
  int cap = 1024, m, seen = 0, rc;
  if (!f) return -1;
  char **e = calloc((size_t) cap + nobj + 64, sizeof *e);
  if (!e) { fclose(f); return -1; }
  static char tool[64];
  if (!fgets(tool, sizeof tool, f)) tool[0] = 0;
  tool[strcspn(tool, "\n")] = 0;
  m = engine(e, tool);
  while (m < cap && fgets(line, sizeof line, f)) {
    line[strcspn(line, "\n")] = 0;
    if (!strcmp(line, LINE_OBJS)) { for (int i = 0; i < nobj; i++) e[m++] = objs[i]; cap += nobj; seen |= 1; }
    else if (!strcmp(line, LINE_OUT)) { e[m++] = base; seen |= 2; }
    else e[m++] = strdup(line);
  }
  int whole = feof(f) && seen == 3;
  fclose(f);
  e[m] = 0;
  rc = whole ? run_argv(e) : -1;
  free(e);
  if (rc != 0) { unlink(name); return -1; }
  chmod(base, 0755);
  return 0;
}

static int link_(int argc, char **argv) {
  char **flags = calloc((size_t) argc + 64, sizeof *flags), **objs = calloc((size_t) argc + 1, sizeof *objs);
  char **srcs = calloc((size_t) argc + 1, sizeof *srcs);
  const char *out = "a.out";
  int nf = 0, ns = 0, rc = 0;
  char base[PATH_MAX + 8];
  for (int i = 0; i < argc; i++) {
    if (!strcmp(argv[i], "-o") && i + 1 < argc) out = argv[++i];
    else if (!strncmp(argv[i], "-o", 2) && argv[i][2]) out = argv[i] + 2;
    else if (source_p(argv[i])) srcs[ns++] = argv[i];
    else flags[nf++] = argv[i];
  }
  if (*out == '/') snprintf(base, sizeof base, "%s", out); else snprintf(base, sizeof base, "%s/%s", CWD, out);
  for (int i = 0; i < ns && rc == 0; i++) {
    char **a = calloc((size_t) nf + 64, sizeof *a);
    int n = engine(a, "clang");
    objs[i] = malloc(strlen(base) + 32);
    sprintf(objs[i], "%s.cc-wasm.%d.o", base, i);
    n = defaults(a, n, nf, flags);
    for (int k = 0; k < nf; k++) a[n++] = flags[k];
    a[n++] = "-Wno-unused-command-line-argument"; a[n++] = "-c"; a[n++] = srcs[i]; a[n++] = "-o"; a[n++] = objs[i]; a[n] = 0;
    rc = run_argv(a);
    free(a);
  }
  /* the flags' objects: a link of objects alone, its flags the rest */
  char lname[PATH_MAX + 64];
  char **lf = calloc((size_t) nf + 1, sizeof *lf), **lo = calloc((size_t) nf + 1, sizeof *lo);
  int nlf = 0, nlo = 0;
  lname[0] = 0;
  if (lf && lo && ns == 0) {
    for (int i = 0; i < nf; i++) {
      size_t L = strlen(flags[i]);
      if (flags[i][0] == '/' && L > 2 && !strcmp(flags[i] + L - 2, ".o")) lo[nlo++] = flags[i]; else lf[nlf++] = flags[i];
    }
    if (!line_name(lname, sizeof lname, nlf, lf, nlo)) lname[0] = 0;
    if (lname[0] && line_link(lname, nlo, lo, base) == 0) return 0;
  }
  if (rc == 0) {
    /* clang -### of the link (objects only): its command line on stderr */
    char **a = calloc((size_t) nf + ns + 64, sizeof *a), tmpl[PATH_MAX + 32];
    int n = engine(a, "clang");
    snprintf(tmpl, sizeof tmpl, "%s.cc-wasm.link", base);
    a[n++] = "-###"; a[n++] = "-fuse-ld=lld"; a[n++] = "-B"; a[n++] = BINDIR;
    n = defaults(a, n, nf, flags);
    for (int k = 0; k < nf; k++) a[n++] = flags[k];
    for (int k = 0; k < ns; k++) a[n++] = objs[k];
    a[n++] = "-o"; a[n++] = base; a[n] = 0;
    {
      posix_spawn_file_actions_t fa;
      pid_t pid;
      int st = 0;
      posix_spawn_file_actions_init(&fa);
      posix_spawn_file_actions_addopen(&fa, 2, tmpl, O_WRONLY | O_CREAT | O_TRUNC, 0644);
      posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
      if (posix_spawnp(&pid, a[0], &fa, 0, a, environ) != 0) rc = 127;
      else { while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {} rc = WIFEXITED(st) ? WEXITSTATUS(st) : 1; }
      posix_spawn_file_actions_destroy(&fa);
    }
    free(a);
    /* clang's lines whole, however long: a module's link line names every object it is made of. MEASURED before
     * (2026-12-27, the front's native build, over 10,000 objects): read into 1 MB, the line was cut in an object's
     * name, and lld could not open "….objects/linux-x86_64.d79eac8d/9c1781a614f45fb8cc5340674fc2884b" */
    char *text = 0;
    size_t len = 0;
    FILE *f = fopen(tmpl, "r");
    if (f) {
      size_t cap = 1 << 16, got;
      text = malloc(cap + 1);
      while (text && (got = fread(text + len, 1, cap - len, f)) > 0) {
        len += got;
        if (len == cap) { char *t = realloc(text, (cap *= 2) + 1); if (!t) { free(text); text = 0; } else text = t; }
      }
      if (!text) { fprintf(stderr, "cc-wasm-boot: out of memory reading clang's link line\n"); rc = 1; }
      else text[len] = 0;
    }
    int ran = 0, cmds = 0;
    for (char *l = text; l && *l; l += strcspn(l, "\n"), l += *l == '\n') cmds += l[strspn(l, " ")] == '"';
    if (rc != 0 && text) fputs(text, stderr);
    for (char *line = text, *next; rc == 0 && line && *line; line = next) {
      char *p = line, **la;
      size_t L = strcspn(line, "\r\n");
      next = line + L + strspn(line + L, "\r\n");
      line[L] = 0;
      while (*p == ' ') p++;
      if (*p != '"') continue;
      int max = (int) (L / 2) + 2;   /* an argument is two quotes at least */
      if (!(la = calloc((size_t) max, sizeof *la))) { fprintf(stderr, "cc-wasm-boot: out of memory\n"); rc = 1; break; }
      int k = unquote(p, la, max);
      if (k < 1) { free(la); continue; }
      const char *b = strrchr(la[0], '/') ? strrchr(la[0], '/') + 1 : la[0];
      const char *tool = strstr(b, "lld-link") ? "lld-link" : strstr(b, "ld64") ? "ld64.lld" : strstr(b, "wasm-ld") ? "wasm-ld"
                       : (k > 1 && (!strcmp(la[1], "-cc1") || !strcmp(la[1], "-cc1as"))) ? "clang" : "ld.lld";
      char **e = calloc((size_t) k + 32, sizeof *e);
      int m = engine(e, tool);
      for (int j = 1; j < k; j++) e[m++] = la[j];
      e[m] = 0;
      rc = run_argv(e);
      free(e);
      if (rc == 0 && lname[0] && cmds == 1) line_keep(lname, tool, k, la, nlo, lo, base);
      free(la);
      ran = 1;
    }
    free(text);
    if (f) fclose(f);
    unlink(tmpl);
    if (rc == 0 && !ran) { fprintf(stderr, "cc-wasm-boot: clang -### printed no link line\n"); rc = 1; }
    if (rc == 0) chmod(base, 0755);   /* WASI has no mode bits: lld wrote 0644 */
  }
  for (int i = 0; i < ns; i++) if (objs[i]) unlink(objs[i]);
  return rc;
}

int main(int argc, char **argv) {
  static const char *only[] = {"-c", "-S", "-E", "-M", "-MM", "-fsyntax-only", "--version", "-v", "-###", "-print-targets",
                               "--help", "-dumpversion", "-dumpmachine", 0};
  if (argc == 2 && !strncmp(argv[1], "--prepare", 9)) {
    PREPARE = argv[1][9] ? 2 : 1;
    if (!module_init()) { prepare_say("its fetch failed"); return 69; }
#ifdef CC_WASM_PIN_READY
    if (READY_NOT) prepare_say("not fetched, or made for another wasmtime");
#endif
    prepare_stamp();
    return 0;
  }
  if (!module_init()) return 69;
  for (int i = 1; i < argc; i++)
    for (int k = 0; only[k]; k++)
      if (!strcmp(argv[i], only[k])) {
        char **a = calloc((size_t) argc + 64, sizeof *a);
        int n = engine(a, "clang");
        n = defaults(a, n, argc - 1, argv + 1);
        for (int j = 1; j < argc; j++) a[n++] = argv[j];
        a[n] = 0;
        return run_argv(a);
      }
  return link_(argc - 1, argv + 1);
}
