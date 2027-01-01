/*
 * cc-wasm-boot — a C compiler command that IS clang.wasm + lld.wasm on wasmtime, with no other native program: the
 * compiler of a fresh clone's first build (bin/vs builds this file with clang.wasm itself, then aot/build.c with it,
 * then the engine through it: VS_ENGINE_CC), and of the cc-wasm driver's own native object under the cc-wasm launcher
 * (vs-aot.c cc_name: the launcher's host needs a compiler that is not the launcher; before this, the host cc).
 *
 *   cc-wasm-boot [clang args…]     compile (-c, -S, -E, …: one clang run) or compile-and-link (each source to an
 *                                  object beside the output, `clang -###` for the link line, lld run on it, chmod +x)
 *
 * The same defaults as toolchain/cc-wasm.vs (the driver it stands in for): --target=<the host's>, -resource-dir <the
 * module's resource/>, --sysroot=/ for *-linux-gnu, -isysroot $SDKROOT or `xcrun --show-sdk-path` on a Mac, and
 * -working-directory $PWD (clang in WASI has no cwd). What runs: THE KIT (below), else the module, compiled here —
 * $VS_CC_WASM, else <cache>/vs/cc-wasm/<pin.h's module for this CPU>, fetched by digest on first use (cc-wasm.c
 * fetch_module) — on $WASMTIME_BIN, $WASMTIME, else wasmtime on PATH. Nothing here calls vs-aot or the cc-wasm launcher,
 * so it cannot recurse.
 *
 *   cc-wasm-boot --ready           0: a compile starts at once; 1: THE KIT is to be fetched first; 3: clang is to be compiled
 *                                  here first (no kit published, none for this host, or one it refused); 4: neither can be
 *                                  (3, and no wasmtime to compile it with). Nothing is started
 *   cc-wasm-boot --prepare         for an install: THE KIT fetched and tried when --ready says 1, clang never compiled. The
 *                                  same exits, 1 a fetch that failed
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
static int READY_ONLY, KIT_ONLY;   /* --ready: say whether it stands, build nothing; --prepare: the kit, and no compile */
static int precompiled_off(void) { const char *off = getenv("VS_CC_WASM_PRECOMPILED"); return off && !strcmp(off, "0"); }
/* the one compiled here, in CWASM: 1 when it stands. `build`: made when it does not */
static int cwasm_init(int build) {
  char w[PATH_MAX], tmp[PATH_MAX + 128], lk[PATH_MAX + 128];
  struct stat st;
  CWASM[0] = 0;
  struct stat ms;
  if (precompiled_off() || !which(wasmtime_bin(), w, sizeof w) || stat(w, &st) != 0 || stat(MODULE, &ms) != 0) return 0;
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
  if (access(CWASM, R_OK) == 0) return 1;
  if (!build) { CWASM[0] = 0; return 0; }
  snprintf(lk, sizeof lk, "%s.lock", CWASM);
  int fd = open(lk, O_CREAT | O_RDWR, 0644);
  if (fd >= 0) flock(fd, LOCK_EX);
  if (access(CWASM, R_OK) != 0) {
    snprintf(tmp, sizeof tmp, "%s.part%ld", CWASM, (long) getpid());
#ifdef __APPLE__
    char *a[] = {(char *) wasmtime_bin(), "compile", "-W", "max-wasm-stack=8388608", "-C", "native-unwind-info=n", MODULE, "-o", tmp, 0};
#else
    char *a[] = {(char *) wasmtime_bin(), "compile", "-W", "max-wasm-stack=8388608", MODULE, "-o", tmp, 0};
#endif
    fprintf(stderr, "cc-wasm-boot: precompiling the module for this wasmtime (once)\n");
    if (!spawn_quiet(a) || rename(tmp, CWASM) != 0) { unlink(tmp); fprintf(stderr, "cc-wasm-boot: precompile failed; using wasmtime's cache\n"); }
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
  if (fd >= 0) { flock(fd, LOCK_UN); close(fd); }
  if (access(CWASM, R_OK) != 0) CWASM[0] = 0;
  return CWASM[0] != 0;
}

/* THE KIT: clang ALREADY PRECOMPILED, and the wasmtime it was precompiled by. Compiling the module here is 39 s of a fresh
 * install's first new function on 4 cores (MEASURED 2026-12-25), the same 39 s on every machine: "stop forcing users to
 * compile what can already be pre-compiled" (John 2026-12-07). So it is compiled once where the pin is made, for the CPU's
 * baseline (any x86_64, any arm64) and not for the maker's own features, and an install fetches it: one archive by digest
 * (pin.h CC_WASM_KIT_*; made by kit.vs), unpacked to <cache>/vs/cc-wasm/<kit>-<digest>/:
 *   clang.cwasm   the multicall module compiled (no address map and no unwind tables: a compiler's trap needs neither)
 *   wasmtime      the pinned release's wasmtime-min, 4 MB: runs a precompiled module, compiles nothing. Such a module runs on
 *                 the exact version that made it and no other, and a machine may have another wasmtime, or none.
 *   resource/     clang's own headers      bin/   the linkers' names, for clang -### to find
 * It is run once, `clang --version`, before it is used; <kit>.ok says it answered. One that does not run here (a CPU below
 * the baseline, a host that is not the pin's) is taken away, <kit>.no says so, and the module is fetched and compiled here.
 * A machine that has a compiled module of its own from before keeps using that and fetches nothing. */
static char KIT[PATH_MAX];
static int KIT_WANTED;   /* kit_init found none here, and one to fetch */
#ifdef CC_WASM_KIT
/* a | b: 1 when both exit 0 */
static int spawn_pipe(char *const a[], char *const b[]) {
  int p[2], st = 0, ok = 1;
  pid_t pa, pb;
  posix_spawn_file_actions_t fa, fb;
  if (pipe(p) != 0) return 0;
  fcntl(p[0], F_SETFD, FD_CLOEXEC);
  fcntl(p[1], F_SETFD, FD_CLOEXEC);
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_adddup2(&fa, p[1], 1);
  posix_spawn_file_actions_init(&fb);
  posix_spawn_file_actions_adddup2(&fb, p[0], 0);
  int ra = posix_spawnp(&pa, a[0], &fa, 0, a, environ), rb = posix_spawnp(&pb, b[0], &fb, 0, b, environ);
  posix_spawn_file_actions_destroy(&fa);
  posix_spawn_file_actions_destroy(&fb);
  close(p[0]);
  close(p[1]);
  if (ra == 0) { while (waitpid(pa, &st, 0) < 0 && errno == EINTR) {} ok &= WIFEXITED(st) && WEXITSTATUS(st) == 0; }
  if (rb == 0) { while (waitpid(pb, &st, 0) < 0 && errno == EINTR) {} ok &= WIFEXITED(st) && WEXITSTATUS(st) == 0; }
  return ok && ra == 0 && rb == 0;
}
static void remove_dir(const char *d) { char *a[] = {"rm", "-rf", (char *) d, 0}; spawn_wait(a); }
static void touch(const char *p) { int fd = open(p, O_CREAT | O_WRONLY, 0644); if (fd >= 0) close(fd); }

/* the archive fetched and unpacked into KIT */
static int kit_fetch(const char *dir) {
  char ar[PATH_MAX + 32], part[PATH_MAX + 64], tmp[PATH_MAX + 32], name[256];
  int zst = on_path("zstd"), n = zst ? CC_WASM_KIT_ZST_PARTS : CC_WASM_KIT_XZ_PARTS, ok = 0;
  const char *ext = zst ? "zst" : "xz";
  switch (fetch_lock(dir, KIT)) { case 0: return 0; case 2: return 1; }
  snprintf(ar, sizeof ar, "%s.tar.%s", KIT, ext);
  snprintf(part, sizeof part, "%s.part", ar);
  snprintf(tmp, sizeof tmp, "%s.unpack", KIT);
  if (access(KIT, F_OK) == 0) { ok = 1; goto out; }
  fprintf(stderr, "cc-wasm-boot: fetching the C compiler, precompiled (" CC_WASM_KIT ", %s), once\n", zst ? CC_WASM_KIT_ZST_SIZE : CC_WASM_KIT_XZ_SIZE);
  int fd = open(ar, O_CREAT | O_TRUNC | O_WRONLY, 0644);
  if (fd < 0) { perror(ar); goto out; }
  for (int i = 1; i <= n; i++) {   /* GitHub takes no file over 100 MiB: a larger archive is parts, joined in order */
    static char b[1 << 20];
    ssize_t r;
    if (n == 1) snprintf(name, sizeof name, CC_WASM_KIT ".tar.%s", ext);
    else snprintf(name, sizeof name, CC_WASM_KIT "-p%dof%d.tar.%s", i, n, ext);
    int in = get_file_at(CC_WASM_KIT_COMMIT, name, part) ? open(part, O_RDONLY) : -1;
    if (in < 0) { close(fd); goto out; }
    while ((r = read(in, b, sizeof b)) > 0) if (write(fd, b, (size_t) r) != r) { perror(ar); close(in); close(fd); goto out; }
    close(in);
  }
  close(fd);
  if (!sha_is(ar, zst ? CC_WASM_KIT_ZST_SHA256 : CC_WASM_KIT_XZ_SHA256)) goto out;
  remove_dir(tmp);
  if (mkdir(tmp, 0777) != 0) { perror(tmp); goto out; }
  {
    char *z[] = {"zstd", "-dc", "--long=27", ar, 0}, *x[] = {"xz", "-dc", ar, 0}, *t[] = {"tar", "-xf", "-", "-C", tmp, 0};
    char *tx[] = {"tar", "-xJf", ar, "-C", tmp, 0};   /* no xz on PATH either (a stock Mac): its tar reads xz itself */
    if (!(zst ? spawn_pipe(z, t) : on_path("xz") ? spawn_pipe(x, t) : spawn_wait(tx))) goto out;
  }
  if (rename(tmp, KIT) != 0) { perror(KIT); goto out; }
  ok = 1;
out:
  unlink(ar);
  unlink(part);
  if (!ok) remove_dir(tmp);
  fetch_unlock(dir);
  return ok;
}
/* a kit is published: pin.h's commit is neither "none" nor the empty one no push to main passes with (check-pin.sh) */
static int kit_published(void) { const char *c = CC_WASM_KIT_COMMIT; return *c && strcmp(c, "none") != 0; }
/* 1: the kit serves (KIT is its directory). `fetch`: fetched and tried when it is not here */
static int kit_init(const char *dir, int fetch) {
  const char *nf = getenv("VS_CC_WASM_NO_FETCH"), *url = getenv("VS_CC_WASM_URL");
  char ok[PATH_MAX + 8], no[PATH_MAX + 8], bin[PATH_MAX + 16], mod[PATH_MAX + 16];
  if (precompiled_off() || (!kit_published() && !(url && *url))) return 0;
  snprintf(KIT, sizeof KIT, "%s/" CC_WASM_KIT "-%.16s", dir, CC_WASM_KIT_ZST_SHA256);
  snprintf(ok, sizeof ok, "%s.ok", KIT);
  snprintf(no, sizeof no, "%s.no", KIT);
  if (access(ok, F_OK) == 0 && access(KIT, F_OK) == 0) return 1;
  KIT_WANTED = access(no, F_OK) != 0 && !(nf && *nf && strcmp(nf, "0"));
  if (!fetch || !KIT_WANTED) { KIT[0] = 0; return 0; }
  if (!kit_fetch(dir)) { fprintf(stderr, "cc-wasm-boot: the precompiled C compiler could not be fetched\n"); KIT[0] = 0; return 0; }
  snprintf(bin, sizeof bin, "%s/wasmtime", KIT);
  snprintf(mod, sizeof mod, "%s/clang.cwasm", KIT);
  char *a[] = {bin, "run", "--allow-precompiled", "-W", "max-wasm-stack=8388608", "--argv0", "clang", mod, "--version", 0};
  if (spawn_quiet(a)) { touch(ok); return 1; }
  fprintf(stderr, "cc-wasm-boot: the precompiled C compiler does not run on this machine\n");
  touch(no);
  remove_dir(KIT);
  KIT[0] = 0;
  KIT_WANTED = 0;
  return 0;
}
#else
static int kit_init(const char *dir, int fetch) { (void) dir; (void) fetch; return 0; }
#endif
static int kit_use(void) {
  snprintf(CWASM, sizeof CWASM, "%s/clang.cwasm", KIT);
  const char *r = getenv("VS_CC_WASM_RESOURCE");
  if (r && *r) snprintf(RESDIR, sizeof RESDIR, "%s", r);
  else snprintf(RESDIR, sizeof RESDIR, "%s/resource", KIT);
  snprintf(BINDIR, sizeof BINDIR, "%s/bin/", KIT);
  return 1;
}

static int module_init(void) {
  int fetched = 0;
  if (!getcwd(CWD, sizeof CWD)) snprintf(CWD, sizeof CWD, "/");
  const char *m = getenv("VS_CC_WASM"), *x = getenv("XDG_CACHE_HOME"), *hm = getenv("HOME");
  if (m && *m) snprintf(MODULE, sizeof MODULE, "%s", m);
  else {
    char dir[PATH_MAX - 64];
    if (x && *x) snprintf(dir, sizeof dir, "%s/vs/cc-wasm", x);
    else snprintf(dir, sizeof dir, "%s/.cache/vs/cc-wasm", hm && *hm ? hm : "");
    /* clang sees the disk through WASI, which follows no link to an absolute name: with this directory such a link, it did not
     * find its own stddef.h (2026-12-26). So it is told the place itself */
    char at[PATH_MAX];
    if (realpath(dir, at) && strlen(at) < sizeof dir) memcpy(dir, at, strlen(at) + 1);
    snprintf(MODULE, sizeof MODULE, "%s/" CC_WASM_PIN_MOD, dir);
    if (kit_init(dir, 0) || (!cwasm_init(0) && (!READY_ONLY || KIT_ONLY) && kit_init(dir, 1))) return kit_use();
    if (access(MODULE, F_OK) != 0) {
      if (READY_ONLY) return 0;
      const char *nf = getenv("VS_CC_WASM_NO_FETCH");
      if (nf && *nf && strcmp(nf, "0")) { fprintf(stderr, "cc-wasm-boot: no module at %s (VS_CC_WASM_NO_FETCH)\n", MODULE); return 0; }
      WARM_AFTER_FETCH = 0;   /* cwasm_init below compiles it, once, under its own lock */
      if (!fetch_module(dir)) { fprintf(stderr, "cc-wasm-boot: the module fetch failed\n"); return 0; }
      fetched = 1;
    }
  }
  snprintf(MODDIR, sizeof MODDIR, "%s", MODULE);
  { char *s = strrchr(MODDIR, '/'); if (s) *s = 0; else snprintf(MODDIR, sizeof MODDIR, "."); }
  const char *r = getenv("VS_CC_WASM_RESOURCE");
  snprintf(RESDIR, sizeof RESDIR, "%s", r && *r ? r : "");
  if (!*RESDIR) snprintf(RESDIR, sizeof RESDIR, "%s/resource", MODDIR);
  snprintf(BINDIR, sizeof BINDIR, "%s/bin/", MODDIR);
  cwasm_init(!READY_ONLY);
  if (fetched && !CWASM[0]) warm_wasmtime(MODULE);   /* no precompiled module here: the runs read wasmtime's cache */
  return 1;
}

/* A LIBRARY OVER 128 MB. wasmtime refuses a program one read or write of more than 128 MB unless -S hostcall-fuel says
 * otherwise (so by default in 45.0.1), and the linker reads an object and writes a library in one call each: "LLVM ERROR:
 * IO failure on output stream: Out of memory", with memory free. MEASURED 2026-12-29: 126 MB joined, 130 and 170 MB
 * refused; with the option 170 MB in 0.3 s. A program over eve is that large. An older wasmtime has no such option and ends
 * on it (36.0.2, 41.0.0: "unknown -S / --wasi option"), so this one is asked, once a link and never for a compile: 8 ms. */
#define HOSTCALL_FUEL "hostcall-fuel=4294967296"   /* 4 GB: all the memory a 32-bit module can have */
static int knows_hostcall_fuel(char *w) {
  char *a[] = {w, "run", "-S", "help", 0}, buf[32768];
  int p[2], st = 0;
  size_t k = 0;
  ssize_t g;
  pid_t pid;
  posix_spawn_file_actions_t fa;
  if (pipe(p) != 0) return 0;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_adddup2(&fa, p[1], 1);
  posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);   /* one that does not know the question says so there */
  posix_spawn_file_actions_addclose(&fa, p[0]);
  int r = posix_spawnp(&pid, w, &fa, 0, a, environ);
  posix_spawn_file_actions_destroy(&fa);
  close(p[1]);
  while (r == 0 && k + 1 < sizeof buf && (g = read(p[0], buf + k, sizeof buf - 1 - k)) > 0) k += (size_t) g;
  buf[k] = 0;
  close(p[0]);
  while (r == 0 && waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  return r == 0 && strstr(buf, "hostcall-fuel=") != 0;
}

/* the wasmtime argv prefix that runs multicall `tool` of the module; n slots used */
static int engine(char **a, const char *tool) {
  static char pwd[PATH_MAX + 8], tmp[PATH_MAX + 16], kit[PATH_MAX + 16];
  const char *t = getenv("TMPDIR");
  int n = 0;
  snprintf(pwd, sizeof pwd, "PWD=%s", CWD);
  snprintf(tmp, sizeof tmp, "TMPDIR=%s", t && *t ? t : "/tmp");
  snprintf(kit, sizeof kit, "%s/wasmtime", KIT);
  a[n++] = KIT[0] ? kit : (char *) wasmtime_bin(); a[n++] = "run";
  if (CWASM[0]) a[n++] = "--allow-precompiled"; else { a[n++] = "-C"; a[n++] = "cache=y"; }
  if (strcmp(tool, "clang") != 0 && knows_hostcall_fuel(a[0])) { a[n++] = "-S"; a[n++] = HOSTCALL_FUEL; }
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

/* A link line names every object, and a program over eve has more than 8,000: over 1 MB of names. macOS starts no program
 * with more than that, so a long line reaches the linker as a file (@file, GNU quoting: ld.lld, ld64.lld and wasm-ld read
 * it; lld-link quotes another way and is given the line). Returns the name, or 0: the line is short or has to be given. */
#define LONG_LINE (1 << 19)
static const char *in_a_file(char **a, int n, const char *tool, const char *base) {
  static char name[PATH_MAX + 32];
  size_t len = 0;
  for (int i = 0; i < n; i++) len += strlen(a[i]) + 1;
  if (len < LONG_LINE || !strcmp(tool, "lld-link")) return 0;
  snprintf(name, sizeof name, "@%s.cc-wasm.args", base);
  FILE *f = fopen(name + 1, "w");
  if (!f) return 0;
  for (int i = 0; i < n; i++) {
    fputc('"', f);
    for (const char *c = a[i]; *c; c++) { if (*c == '\\' || *c == '"') fputc('\\', f); fputc(*c, f); }
    fputs("\"\n", f);
  }
  int bad = ferror(f);
  if (fclose(f) != 0 || bad) { unlink(name + 1); return 0; }
  return name;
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
    FILE *f = fopen(tmpl, "r");
    char *line = 0;      /* of any length: a buffer of 1 MB cut the name of an object in two (2027-01-01) */
    size_t cap = 0;
    int ran = 0;
    if (rc != 0) { if (f) { while (getline(&line, &cap, f) > 0) fputs(line, stderr); } }
    while (rc == 0 && f && getline(&line, &cap, f) > 0) {
      char *p = line;
      while (*p == ' ') p++;
      if (*p != '"') continue;
      line[strcspn(line, "\r\n")] = 0;
      int most = (int) (strlen(p) / 2) + 2;   /* an argument is at least its two quotes */
      char **la = calloc((size_t) most, sizeof *la);
      int k = unquote(p, la, most);
      if (k < 1) { free(la); continue; }
      const char *b = strrchr(la[0], '/') ? strrchr(la[0], '/') + 1 : la[0];
      const char *tool = strstr(b, "lld-link") ? "lld-link" : strstr(b, "ld64") ? "ld64.lld" : strstr(b, "wasm-ld") ? "wasm-ld"
                       : (k > 1 && (!strcmp(la[1], "-cc1") || !strcmp(la[1], "-cc1as"))) ? "clang" : "ld.lld";
      char **e = calloc((size_t) k + 32, sizeof *e);
      int m = engine(e, tool);
      const char *at = in_a_file(la + 1, k - 1, tool, base);
      if (at) e[m++] = (char *) at;
      else for (int j = 1; j < k; j++) e[m++] = la[j];
      e[m] = 0;
      rc = run_argv(e);
      if (at) unlink(at + 1);
      free(e);
      free(la);
      ran = 1;
    }
    free(line);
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
  if (argc == 2 && (!strcmp(argv[1], "--ready") || !strcmp(argv[1], "--prepare"))) {
    READY_ONLY = 1;
    KIT_ONLY = argv[1][2] == 'p';
    char w[PATH_MAX];
    return module_init() && CWASM[0] ? 0 : KIT_WANTED ? 1 : which(wasmtime_bin(), w, sizeof w) ? 3 : 4;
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
