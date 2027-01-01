/*
 * vs-embed-native-mesh.c — `vs-embed-native mesh`: the worker mesh on the native embedder. src/term/hosts/c/mesh.c's
 * protocol (`vs-embed mesh`, THE MESH PROTOCOL of toolchain/wasm-threads/transform.py, which vs-mesh and mesh.mjs also serve)
 * with wasmtime replaced by the ABI-3 module runtime (vsmod.h, vs-load.c) this embedder already runs its session on.
 * Included by vs-embed-native.c (its threads, protected calls, trap rows and fault handler are this file's too).
 *
 *   vs-embed-native mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [--records <run list>] [-- program args...]
 *
 * Same steps as mesh.c, nothing a program means: ONE shared memory (the sidecar <module>.tcb.json's initial/maximum
 * pages, grown to hold the TCB) and ONE native object of the module (`vs-aot --build <module>`: the launcher's cache
 * law, its names file beside it joining the key; a build's progress lines are shown only when it fails); N+1 OS
 * threads, each its own instance over that memory (its own globals and tables: vs-load's instantiate_with, the init's
 * data segments and the start function run at instantiation, as wasmtime instantiates) and the one WASI of this
 * process (argv "program" + the arguments after --, the environment inherited, stdio, the guest's "/" preopened as the
 * host's "/" or VS_MESH_PREOPEN); every worker stamps its thread ids (vs_mesh_set_worker_id, then the sidecar's
 * setters — the allocator's id wid + 1, every other wid), reaches READY and waits at GO; main runs vs_thread_init(N)
 * after every instance exists, then _start; a worker calls vs_worker_loop(tcb, w). When main returns (or exits through
 * proc_exit) the host calls vs_mesh_shutdown (or sets the TCB's flag word), waits for the workers up to a short grace
 * and exits with main's code. Exit codes as mesh.c: main's, 134 a trap, 1 a host error or a worker failure; a trap is
 * named as this embedder's rows name it (wasm trap: <cause>), then its frames as a wasm backtrace (THE TRAP'S FRAMES).
 *
 * Carried from mesh.c unchanged in meaning: THE EVE-MMAP DOORBELL (on unless VS_MESH_MMAP=0: the memory grown to its
 * maximum, the version word, VS_EVE_DOORBELL; ops 10 MAP-RANGE, 4 UNMAP, 12/11 THE FOLD STORE's GET/PUT), THE BOOT
 * SNAPSHOT (a module exporting vs_boot/vs_run/vs_restore: VS_MESH_SNAP), VS_MESH_PRECOMPILE_ONLY, VS_MESH_STATS,
 * VS_MESH_THP. The store of both is VS_MESH_CWASM_DIR, else ~/.cache/vs-hosts/vs-embed-native-mesh (its own: a
 * snapshot is this engine's memory image), keyed by the module's sha256 (memoised by the file's dev, inode, size and
 * mtime, mesh.c's rule). Not carried: VS_MESH_PROFILER (perf maps of wasmtime's JIT) has no meaning for a native object.
 */
#define MESH_GRACE_NS 2000000000LL
#define MESH_MAXW 64
#define MESH_DOORBELL 0x7FFF0000u

static const module *mmod;
static vs_memory *mshm;
static int m_nworkers = 3, m_no_alloc = 0;
static long long m_tcb_base, m_tcb_size, m_mem_initial, m_mem_maximum;
static long long m_snap_header = 65536, m_snap_region = 0;
static char m_setters[16][96];
static int m_nsetters;
#if defined(__APPLE__) || !defined(PTHREAD_BARRIER_SERIAL_THREAD)
/* macOS has no pthread_barrier_t (POSIX barriers are optional): the same reusable barrier from a mutex, a condition
 * and a generation count; init/wait/destroy keep pthread's signatures, so the code below is the same on every host */
typedef struct { pthread_mutex_t mu; pthread_cond_t cv; unsigned need, have, gen; } vs_barrier_t;
static int vs_barrier_init(vs_barrier_t *b, const void *attr, unsigned n) {
  (void) attr;
  if (n == 0) return EINVAL;
  b->need = n; b->have = 0; b->gen = 0;
  pthread_mutex_init(&b->mu, NULL);
  return pthread_cond_init(&b->cv, NULL);
}
static int vs_barrier_wait(vs_barrier_t *b) {
  pthread_mutex_lock(&b->mu);
  unsigned g = b->gen;
  if (++b->have == b->need) { b->have = 0; b->gen++; pthread_cond_broadcast(&b->cv); pthread_mutex_unlock(&b->mu); return -1; }
  while (g == b->gen) pthread_cond_wait(&b->cv, &b->mu);
  pthread_mutex_unlock(&b->mu);
  return 0;
}
static int vs_barrier_destroy(vs_barrier_t *b) { pthread_cond_destroy(&b->cv); return pthread_mutex_destroy(&b->mu); }
#define pthread_barrier_t vs_barrier_t
#define pthread_barrier_init vs_barrier_init
#define pthread_barrier_wait vs_barrier_wait
#define pthread_barrier_destroy vs_barrier_destroy
#endif
static pthread_barrier_t m_ready, m_go;
static volatile int m_main_rc = 0;
static int m_done = 0;
static pthread_mutex_t m_done_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t m_done_cv = PTHREAD_COND_INITIALIZER;
static long long m_t_start, m_t_inst, m_t_init, m_t_main_end;
static double m_t_snap_ms = -1;
static char m_sha[65], m_dir[4096];

static void mdie(int code, const char *what, const char *why) {
  fprintf(stderr, "vs-mesh: crash: %s%s%s\n", what, why ? ": " : "", why ? why : "");
  fflush(stdout);
  fflush(stderr);
  _exit(code);
}
static uint8_t *mbase(void) { return mshm->base; }
static size_t msize(void) { return (size_t) __atomic_load_n(&mshm->size, __ATOMIC_SEQ_CST); }
static int mgrow_to(uint64_t bytes) {
  if (msize() >= bytes) return 1;
  vs_memory *gm[1] = {mshm};
  vs_inst g = {.memory = mshm, .memories = gm, .nmemories = 1};
  return vs_memory_grow(&g, (uint32_t) ((bytes - msize() + 65535) / 65536)) >= 0;
}
static void msha(const uint8_t *b, size_t n, char out[65]) {
  sha256_t s;
  sha_init(&s);
  sha_add(&s, b, n);
  sha_hex(&s, out);
}
static int mkdirs_m(const char *d) {
  char t[4200];
  snprintf(t, sizeof t, "%s", d);
  for (char *p = t + 1; *p; p++) if (*p == '/') { *p = 0; mkdir(t, 0755); *p = '/'; }
  return mkdir(t, 0755) == 0 || errno == EEXIST;
}

/* ── the sidecar (mesh.c load_sidecar, the same keys) ─────────────────────────────────────────────────────────── */
static long long mjson_int(const char *j, const char *key, int *found) {
  char pat[64];
  snprintf(pat, sizeof pat, "\"%s\":", key);
  const char *p = strstr(j, pat);
  if (!p) { *found = 0; return 0; }
  *found = 1;
  return strtoll(p + strlen(pat), NULL, 10);
}
static void mload_sidecar(const char *path) {
  char side[4200];
  snprintf(side, sizeof side, "%s.tcb.json", path);
  size_t n;
  char *j = (char *) read_file(side, &n);
  if (!j) {
    fprintf(stderr, "vs-mesh: crash: missing TCB sidecar %s: run vs/wasm-threads/transform.py first (refusing to guess the TCB address)\n", side);
    _exit(1);
  }
  j = realloc(j, n + 1);
  j[n] = 0;
  int f1, f2, f3, f4;
  m_tcb_base = mjson_int(j, "tcb_base", &f1);
  m_tcb_size = mjson_int(j, "tcb_size", &f2);
  { int g1 = 0, g2 = 0; long long hs = mjson_int(j, "header_size", &g1), rs = mjson_int(j, "region_size", &g2);
    if (g1 && g2 && hs > 0 && rs > 0) { m_snap_header = hs; m_snap_region = rs; } }
  m_mem_initial = mjson_int(j, "mem_initial", &f3);
  m_mem_maximum = mjson_int(j, "mem_maximum", &f4);
  if (!(f1 && f2 && f3 && f4)) { fprintf(stderr, "vs-mesh: crash: sidecar %s lacks a TCB key\n", side); _exit(1); }
  const char *s = strstr(j, "\"setters\":");
  if (s && (s = strchr(s, '['))) {
    const char *e = strchr(s, ']');
    for (const char *p = s; p && p < e && m_nsetters < 16;) {
      const char *q1 = strchr(p, '"');
      if (!q1 || q1 > e) break;
      const char *q2 = strchr(q1 + 1, '"');
      if (!q2 || q2 > e) break;
      snprintf(m_setters[m_nsetters++], sizeof m_setters[0], "%.*s", (int) (q2 - q1 - 1), q1 + 1);
      p = q2 + 1;
    }
  }
  free(j);
}

/* ── the module: its content key (memoised) and its native object (vs-aot --build, quiet unless it fails) ─────── */
static void mmodule_key(const char *path) {
  const char *home = getenv("HOME");
  snprintf(m_dir, sizeof m_dir, "%s", getenv("VS_MESH_CWASM_DIR") ? getenv("VS_MESH_CWASM_DIR") : "");
  if (!m_dir[0]) snprintf(m_dir, sizeof m_dir, "%s/.cache/vs-hosts/vs-embed-native-mesh", home ? home : "/tmp");
  struct stat st;
  if (stat(path, &st)) mdie(1, "cannot stat the module", NULL);
  char memo[4400];
  snprintf(memo, sizeof memo, "%s/memo/%llu-%llu-%lld-%lld.%09ld", m_dir, (unsigned long long) st.st_dev,
           (unsigned long long) st.st_ino, (long long) st.st_size, (long long) st.st_mtim.tv_sec, st.st_mtim.tv_nsec);
  FILE *m = fopen(memo, "r");
  if (m) { if (fscanf(m, "%64s", m_sha) != 1 || strlen(m_sha) != 64) m_sha[0] = 0; fclose(m); }
  if (m_sha[0]) return;
  size_t n;
  uint8_t *b = read_file(path, &n);
  if (!b) mdie(1, "cannot read the module", NULL);
  msha(b, n, m_sha);
  free(b);
  char md[4200], tmp[4500];
  snprintf(md, sizeof md, "%s/memo", m_dir);
  if (mkdirs_m(md)) {
    snprintf(tmp, sizeof tmp, "%s.%d.tmp", memo, (int) getpid());
    FILE *f = fopen(tmp, "w");
    if (f) { fprintf(f, "%s\n", m_sha); if (fclose(f) || rename(tmp, memo)) unlink(tmp); }
  }
}
static void mmodule_object(const char *path, char *so, size_t cap) {
#ifdef _WIN32   /* no /tmp: TMPDIR (win32 vs_default_tmpdir) — MEASURED 2026-12-01 00:27 AM ET, Actions run 46579415346:
                 * "vs-mesh: crash: cannot make the build's log: No such file or directory" */
  char log[4300];
  { const char *td = getenv("TMPDIR"); snprintf(log, sizeof log, "%s/vs-embed-native-mesh.XXXXXX", td && *td ? td : "."); }
#else
  char log[] = "/tmp/vs-embed-native-mesh.XXXXXX";
#endif
  int lfd = mkstemp(log);
  if (lfd < 0) mdie(1, "cannot make the build's log", strerror(errno));
  unlink(log);
  int pfd[2];
  if (pipe(pfd)) mdie(1, "pipe", strerror(errno));
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_adddup2(&fa, pfd[1], 1);
  posix_spawn_file_actions_adddup2(&fa, lfd, 2);
  posix_spawn_file_actions_addclose(&fa, pfd[0]);
  char *av[] = {engine_path, "--build", (char *) path, NULL};
  pid_t pid;
  int rc = posix_spawn(&pid, engine_path, &fa, NULL, av, environ);
  posix_spawn_file_actions_destroy(&fa);
  close(pfd[1]);
  if (rc) mdie(1, "cannot start vs-aot (the module's native build)", engine_path);
  size_t n = 0;
  ssize_t r;
  while (n < cap - 1 && (r = read(pfd[0], so + n, cap - 1 - n)) > 0) n += (size_t) r;
  close(pfd[0]);
  so[n] = 0;
  while (n && (so[n - 1] == '\n' || so[n - 1] == ' ')) so[--n] = 0;
  int st = -1;
  while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
  if (!WIFEXITED(st) || WEXITSTATUS(st) || access(so, R_OK)) {
    char buf[8192];
    lseek(lfd, 0, SEEK_SET);
    while ((r = read(lfd, buf, sizeof buf)) > 0) if (write(2, buf, (size_t) r)) {}
    mdie(1, "the module has no native build (vs-aot --build failed)", path);
  }
  close(lfd);
}

/* ── THE EVE-MMAP DOORBELL (mesh.c's, over this embedder's memory: its window is reserved up front, so a MAP_FIXED
 * mapping inside the committed size is the guest's to read) ──────────────────────────────────────────────────────── */
static int mdb_on = 0, mdb_populate = 0;
#ifndef MAP_POPULATE
#define MAP_POPULATE 0 /* Linux-only; macOS mmaps lazily */
#endif
static struct { char path[4100]; int fd; } mdb_fds[16];
static int mdb_nfds = 0;
static volatile int mdb_stop = 0;
static int mboot_encrypts(void) {
  int sw = -1, door = 0, cachep = 0;
  for (char **e = environ; *e; e++) {
    if (!strncmp(*e, "VS_SLAB_ENCRYPT=", 16)) sw = (*e)[16] == '0' ? 0 : (*e)[16] == '1' ? 1 : sw;
    else if (!strncmp(*e, "VS_EVE_DOORBELL=", 16)) door = 1;
    else if (!strncmp(*e, "VS_CACHE_PATH=", 14)) cachep = 1;
  }
  if (sw < 0) sw = door && cachep;
  return sw == 1;
}
static int mdb_fd_of(const char *path) {
  for (int i = 0; i < mdb_nfds; i++) if (!strcmp(mdb_fds[i].path, path)) return mdb_fds[i].fd;
  int fd = open(path, O_RDONLY);
  if (fd < 0) return -errno;
  if (mdb_nfds < 16) { snprintf(mdb_fds[mdb_nfds].path, sizeof mdb_fds[0].path, "%s", path); mdb_fds[mdb_nfds++].fd = fd; }
  return fd;
}
static int mdb_fold_entry(const uint8_t *db, char *out, size_t cap, struct stat *st, int mk) {
  int32_t n = *(volatile int32_t *) (db + 48);
  if (n < 1 || n > 4000 || !m_dir[0] || !m_sha[0]) return 22;
  char path[4100];
  int k = 0;
  if (db[64] != '/') path[k++] = '/';
  memcpy(path + k, db + 64, (size_t) n);
  path[k + n] = 0;
  if (stat(path, st)) return errno;
  if (!S_ISREG(st->st_mode)) return 22;
  int64_t gsize = *(volatile int64_t *) (db + 24);
  double gmt = *(volatile double *) (db + 56);
  long double mt = (long double) st->st_mtim.tv_sec * 1e9L + (long double) st->st_mtim.tv_nsec;
  if (gsize != (int64_t) st->st_size || fabsl(mt - (long double) gmt) > 4096.0L) return 116;
  char buf[512], hex[65];
  int m = snprintf(buf, sizeof buf, "%s|row1|%llu|%llu|%lld|%lld.%09ld|%lld.%09ld", m_sha,
                   (unsigned long long) st->st_dev, (unsigned long long) st->st_ino, (long long) st->st_size,
                   (long long) st->st_mtim.tv_sec, st->st_mtim.tv_nsec, (long long) st->st_ctim.tv_sec, st->st_ctim.tv_nsec);
  msha((const uint8_t *) buf, (size_t) m, hex);
  snprintf(out, cap, "%s/fold", m_dir);
  if (mk && mkdir(out, 0700) && errno != EEXIST) return errno;
  snprintf(out, cap, "%s/fold/%s.row", m_dir, hex);
  return 0;
}
static char mdb_miss[4400];
static void mdb_fold(uint8_t *base, int32_t op, uint32_t addr, int64_t len, int32_t *err, int64_t *size) {
  uint8_t *db = base + MESH_DOORBELL;
  char path[4400];
  struct stat st;
  const char *off = getenv("VS_MESH_FOLD");
  if (mboot_encrypts() || (off && !strcmp(off, "0"))) { *err = 95; return; }
  if (len < 0 || (uint64_t) addr + (uint64_t) len > MESH_DOORBELL) { *err = 22; return; }
  int e = mdb_fold_entry(db, path, sizeof path, &st, op == 11);
  if (e) { *err = e; return; }
  if (op == 11) {
    if (strcmp(path, mdb_miss)) { *err = 11; return; }
    char tmp[4500];
    snprintf(tmp, sizeof tmp, "%s.tmp.%d", path, (int) getpid());
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) { *err = errno; return; }
    for (int64_t w = 0; w < len;) {
      ssize_t k = write(fd, base + addr + w, (size_t) (len - w));
      if (k <= 0) { *err = k < 0 ? errno : 5; close(fd); unlink(tmp); return; }
      w += k;
    }
    if (close(fd) || rename(tmp, path)) { *err = errno; unlink(tmp); return; }
    mdb_miss[0] = 0;
    *size = len;
    return;
  }
  int fd = open(path, O_RDONLY);
  if (fd < 0) { *err = errno; if (errno == ENOENT) snprintf(mdb_miss, sizeof mdb_miss, "%s", path); return; }
  struct stat cs;
  if (fstat(fd, &cs)) { *err = errno; close(fd); return; }
  if (cs.st_size > len) { *err = 27; close(fd); return; }
  int64_t flen = (cs.st_size + 4095) & ~(int64_t) 4095;
  if (flen > 0 && mmap(base + addr, (size_t) flen, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, 0) == MAP_FAILED) {
    *err = errno; close(fd); return;
  }
  close(fd);
  *size = cs.st_size;
}
static void mdb_serve(uint8_t *base, int32_t *err, int64_t *size) {
  uint8_t *db = base + MESH_DOORBELL;
  int32_t op = *(volatile int32_t *) (db + 4);
  uint32_t addr = *(volatile uint32_t *) (db + 8);
  int64_t len = *(volatile int64_t *) (db + 16);
  *err = 0; *size = 0;
  if (op == 4) {
    if (mmap(base + addr, (size_t) len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0) == MAP_FAILED) *err = errno;
    return;
  }
  if (op == 11 || op == 12) { mdb_fold(base, op, addr, len, err, size); return; }
  if (op != 10) { *err = 95; return; }
  int64_t off = *(volatile int64_t *) (db + 24);
  int32_t n = *(volatile int32_t *) (db + 48);
  if (n < 0 || n > 4032) { *err = 22; return; }
  char path[4100];
  memcpy(path, db + 64, (size_t) n);
  path[n] = 0;
  int fd = mdb_fd_of(path);
  if (fd < 0) { *err = -fd; fprintf(stderr, "vs-embed mesh: MAP-RANGE OPEN FAIL path=%s errno=%d\n", path, -fd); return; }
  struct stat st;
  if (fstat(fd, &st)) { *err = errno; return; }
  *size = st.st_size;
  int64_t file_len = 0;
  if (off < st.st_size) {
    file_len = (st.st_size - off + 4095) & ~(int64_t) 4095;
    if (file_len > len) file_len = len;
    if (mmap(base + addr, (size_t) file_len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED | (mdb_populate ? MAP_POPULATE : 0),
             fd, off) == MAP_FAILED) {
      *err = errno;
      fprintf(stderr, "vs-embed mesh: MAP-RANGE FAIL file addr=%#x len=%lld off=%lld errno=%d\n", addr, (long long) file_len, (long long) off, *err);
      return;
    }
  }
  if (file_len < len &&
      mmap(base + addr + file_len, (size_t) (len - file_len), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0) == MAP_FAILED)
    *err = errno;
}
static void *mdb_thread(void *arg) {
  (void) arg;
  uint8_t *base = mbase();
  volatile int32_t *state = (volatile int32_t *) (base + MESH_DOORBELL);
  long nap = 20000;
  long long quiet = now_ns();
  while (!mdb_stop) {
    if (__atomic_load_n(state, __ATOMIC_ACQUIRE) == 1) {
      int32_t e; int64_t sz;
      mdb_serve(base, &e, &sz);
      *(volatile int32_t *) (base + MESH_DOORBELL + 32) = e;
      *(volatile int64_t *) (base + MESH_DOORBELL + 40) = sz;
      __atomic_store_n(state, 2, __ATOMIC_RELEASE);
      nap = 20000;
      quiet = now_ns();
      continue;
    }
    struct timespec ts = {0, nap};
    nanosleep(&ts, NULL);
    long cap = now_ns() - quiet > 250000000LL ? 1000000 : 50000;
    nap = nap * 2 < cap ? nap * 2 : cap;
  }
  return NULL;
}

/* ── THE BOOT SNAPSHOT (mesh.c's: keyed by the module's sha256 and the guest's VS_* environment) ──────────────── */
static int menv_cmp(const void *a, const void *b) { return strcmp(*(char *const *) a, *(char *const *) b); }
static void mboot_env_key(char out[17]) {
  size_t n = 0, len = 0;
  for (char **e = environ; *e; e++)
    if (!strncmp(*e, "VS_", 3) && strncmp(*e, "VS_MESH_", 8)) { n++; len += strlen(*e) + 1; }
  char **v = malloc((n + 1) * sizeof *v), *buf = malloc(len + 1), hex[65];
  if (!v || !buf) mdie(1, "snapshot: out of memory", NULL);
  n = 0;
  for (char **e = environ; *e; e++)
    if (!strncmp(*e, "VS_", 3) && strncmp(*e, "VS_MESH_", 8)) v[n++] = *e;
  qsort(v, n, sizeof *v, menv_cmp);
  len = 0;
  for (size_t i = 0; i < n; i++) { size_t k = strlen(v[i]) + 1; memcpy(buf + len, v[i], k); len += k; }
  msha((const uint8_t *) buf, len, hex);
  memcpy(out, hex, 16); out[16] = 0;
  free(v); free(buf);
}
#ifdef _WIN32
/* THE MAPPED SNAPSHOT (Windows): the window split at 1 GiB after memory_new (vs_window_split: the doorbell page, at
 * 2 GiB - 64 KiB, in the second reservation, untouched by the remap), and the snapshot mapped copy-on-write over the
 * first (vs_map_snapshot) instead of committed and read in (15-17 ms of a 57 ms warm run: Actions run 46618530650).
 * Not mapped (older Windows, a size or alignment it cannot take, VS_MESH_SNAP_VIEW unset): the read-in path below, as
 * before. The pages after the snapshot are fresh zeros: what ran before the restore wrote below the snapshot's end
 * (the instances' data and the thread blocks: msnap_write keeps through the TCB) and the doorbell page. */
static int m_split, m_snap_view;
#define MESH_SPLIT ((size_t) 1 << 30)
/* opt-in (VS_MESH_SNAP_VIEW=1), MEASURED Actions run 46621250409 (2 cores): the view maps in 16.5 ms where the read-in
 * path takes 9.4, and main then pays its pages' faults (thread_init -> main_end 0.6 ms read in, 11-12 ms mapped): a
 * warm run 93-118 ms mapped against 49-74 read in. Its correctness is the gate's selftest (every page written, the
 * file unchanged). */
static int msnap_view_on(void) { return getenv("VS_MESH_SNAP_VIEW") && !strcmp(getenv("VS_MESH_SNAP_VIEW"), "1"); }
/* VS_MESH_SNAP_SELFTEST=1: every restored page written (its first byte flipped and put back: a view's page copied),
 * and the file's byte read back after each write: the snapshot file must not change (MAP_PRIVATE's promise) */
static void msnap_selftest(int fd, size_t flen) {
  uint8_t *b = mbase();
  size_t pages = 0, same = 0, changed = 0;
  for (size_t off = 0; off < flen; off += 4096) {
    uint8_t orig = b[off], c = 0;
    b[off] = (uint8_t) (orig ^ 0xFF);
    if (pread(fd, &c, 1, (off_t) off) == 1 && c == orig) same++;
    else changed++;
    b[off] = orig;
    pages++;
  }
  fprintf(stderr, "vs-embed-native mesh: snapshot selftest: view %d, %zu pages written, the file unchanged at %zu, changed at %zu\n",
          m_snap_view, pages, same, changed);
  if (changed) mdie(1, "snapshot selftest: a write to the restored heap reached the snapshot file", NULL);
}
#endif
#ifdef _WIN32
/* THE PACKED SNAPSHOT (Windows, the default): only the memory's non-zero pages, as runs. MEASURED (the -e module
 * 0d6989c12e64's image, 15569 pages): 3599 non-zero pages (14.1 MB) in 292 runs, where the sparse file was read 64 KiB
 * at a time (NTFS allocates a sparse file in 64 KiB units: 452 of them, 28 MB) or whole (61 MB, after a cache restore:
 * tar writes it dense) — 20.8 ms on a slow runner (Actions run 46622188866). The memory [0, len) is made fresh zeros
 * (decommit and commit: no copy) and each run read into its place.
 * File: "VSNAPPK1", u64 len, u32 nruns, u32 0, nruns x {u32 first page, u32 pages}, then the runs' pages in order. */
#define MSNAP_PK_MAGIC "VSNAPPK1"
static void msnap_write_packed(const char *path, size_t n) {
  uint8_t *base = mbase();
  static const uint8_t zero[4096];
  size_t np = n / 4096, nr = 0, cap = 256, last = 0;
  uint32_t *rs = malloc(cap * 2 * sizeof *rs);
  if (!rs) return;
  for (size_t i = 0; i < np;) {
    if (!memcmp(base + i * 4096, zero, 4096)) { i++; continue; }
    size_t j = i;
    while (j < np && memcmp(base + j * 4096, zero, 4096)) j++;
    if (nr == cap) { uint32_t *g = realloc(rs, cap * 4 * sizeof *rs); if (!g) { free(rs); return; } rs = g; cap *= 2; }
    rs[2 * nr] = (uint32_t) i;
    rs[2 * nr + 1] = (uint32_t) (j - i);
    nr++;
    last = j * 4096;
    i = j;
  }
  char tmp[4500];
  snprintf(tmp, sizeof tmp, "%s.tmp.%d", path, (int) getpid());
  FILE *f = fopen(tmp, "wb");
  if (!f) { free(rs); return; }
  uint64_t len = last;
  uint32_t hdr[2] = {(uint32_t) nr, 0};
  int ok = fwrite(MSNAP_PK_MAGIC, 1, 8, f) == 8 && fwrite(&len, 8, 1, f) == 1 && fwrite(hdr, 4, 2, f) == 2 &&
           fwrite(rs, 8, nr, f) == nr;
  for (size_t r = 0; ok && r < nr; r++) ok = fwrite(base + (size_t) rs[2 * r] * 4096, 4096, rs[2 * r + 1], f) == rs[2 * r + 1];
  free(rs);
  if (fclose(f) || !ok) { unlink(tmp); fprintf(stderr, "vs-embed mesh: snapshot write failed\n"); return; }
  rename(tmp, path);
  {   /* read back once by its writer (the first run): the new file's first read is not the next launch's */
    FILE *sf = fopen(path, "rb");
    if (sf) {
      static char sb[1 << 20];
      while (fread(sb, 1, sizeof sb, sf) == sizeof sb) {}
      fclose(sf);
    }
  }
}
typedef struct { const char *path; const uint32_t *rs; size_t lo, hi; int64_t off; int fd, bad; } mpk_job;
static DWORD WINAPI mpk_read(LPVOID p) {   /* runs [lo, hi), the first at file offset off */
  mpk_job *j = p;
  int fd = j->fd >= 0 ? j->fd : open(j->path, O_RDONLY);
  if (fd < 0) { j->bad = 1; return 0; }
  uint8_t *base = mbase();
  int64_t off = j->off;
  for (size_t r = j->lo; r < j->hi && !j->bad; r++) {
    size_t want = (size_t) j->rs[2 * r + 1] * 4096, got = 0;
    uint8_t *dst = base + (size_t) j->rs[2 * r] * 4096;
    while (got < want) {
      ssize_t k = pread(fd, dst + got, want - got, off + (int64_t) got);
      if (k <= 0) { j->bad = 1; break; }
      got += (size_t) k;
    }
    off += (int64_t) want;
  }
  if (j->fd < 0) close(fd);
  return 0;
}
/* 1 restored; 0 not a packed snapshot this memory takes (nothing changed); a failure after the memory was touched stops */
static int msnap_map_packed(const char *path) {
  int fd = open(path, O_RDONLY);
  if (fd < 0) return 0;
  char mg[8];
  uint64_t len = 0;
  uint32_t hdr[2] = {0, 0};
  if (pread(fd, mg, 8, 0) != 8 || memcmp(mg, MSNAP_PK_MAGIC, 8) || pread(fd, &len, 8, 8) != 8 || pread(fd, hdr, 8, 16) != 8 ||
      len > msize() || (len & 4095) || hdr[0] > (1u << 24)) { close(fd); return 0; }
  size_t nr = hdr[0];
  uint32_t *rs = malloc(nr * 8 + 8);
  if (!rs || (nr && pread(fd, rs, nr * 8, 24) != (ssize_t) (nr * 8))) { free(rs); close(fd); return 0; }
  for (size_t r = 0; r < nr; r++)
    if ((uint64_t) rs[2 * r] * 4096 + (uint64_t) rs[2 * r + 1] * 4096 > len) { free(rs); close(fd); return 0; }
  uint8_t *base = mbase();
  long long t0 = now_ns();
  /* [0, len) must read as the snapshot: a run's pages are overwritten whole by its read; a page between runs is zero
   * unless something wrote it since the window was reserved (the instances' start) — those pages, and only those,
   * are zeroed (the window's write watch: vs_written_pages). MEASURED: a decommit or commit over this 2 GiB-committed
   * window costs ~2.5 ms a call whatever its size (run 46626661731: the whole [0, len) cleared, 2 calls, 5.8-6.9 ms;
   * run 46627787924: the 296 gaps cleared one by one, 1.5-2.1 s). Not watched: the whole range cleared, as before. */
  size_t wcap = (size_t) len / 4096 + 1, nw = 0;
  void **wp = malloc(wcap * sizeof *wp);
  long wn = wp && len ? vs_written_pages(base, (size_t) len, wp, wcap) : -1;
  if (wn < 0) {
    if (len && mmap(base, (size_t) len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0) == MAP_FAILED)
      mdie(1, "snapshot: the memory could not be made fresh", NULL);
  } else {
    size_t r = 0;
    for (long k = 0; k < wn; k++) {   /* the watch lists pages in address order, as the runs are */
      size_t pg = (size_t) ((uint8_t *) wp[k] - base) / 4096;
      while (r < nr && (size_t) rs[2 * r] + rs[2 * r + 1] <= pg) r++;
      if (r < nr && rs[2 * r] <= pg) continue;   /* inside a run: its read overwrites it */
      memset(base + pg * 4096, 0, 4096);
      nw++;
    }
  }
  free(wp);
  long long t1 = now_ns();
  /* the runs read by two threads (each its own handle; the split at half the bytes): the pages' first touch — a fault
   * and the kernel's zeroing each — and the copy from the file cache are per page, and the runners have 2 cores.
   * VS_MESH_SNAP_THREADS=1: one. */
  mpk_job jb[2] = {{path, rs, 0, nr, 24 + (int64_t) nr * 8, -1, 0}, {path, rs, nr, nr, 0, -1, 0}};
  const char *thn = getenv("VS_MESH_SNAP_THREADS");
  if (nr >= 2 && !(thn && !strcmp(thn, "1"))) {
    uint64_t total = 0, half = 0;
    for (size_t r = 0; r < nr; r++) total += rs[2 * r + 1];
    size_t cut = 0;
    int64_t off = jb[0].off;
    while (cut < nr && half * 2 < total) { half += rs[2 * cut + 1]; off += (int64_t) rs[2 * cut + 1] * 4096; cut++; }
    jb[0].hi = cut;
    jb[1] = (mpk_job) {path, rs, cut, nr, off, -1, 0};
  }
  jb[0].fd = fd;
  HANDLE h2 = 0;
  if (jb[1].lo < jb[1].hi) h2 = CreateThread(0, 1 << 16, mpk_read, &jb[1], 0, 0);
  if (jb[1].lo < jb[1].hi && !h2) mpk_read(&jb[1]);
  mpk_read(&jb[0]);
  if (h2) { WaitForSingleObject(h2, INFINITE); CloseHandle(h2); }
  if (jb[0].bad || jb[1].bad) mdie(1, "snapshot: a short read after the memory was cleared", path);
  if (getenv("VS_MESH_TIME"))
    fprintf(stderr, "vs-embed-native mesh: snapshot packed: %zu runs, %llu bytes, clear %.2f ms (%s %zu pages zeroed), read %.2f ms (%s)\n", nr,
            (unsigned long long) len, (t1 - t0) / 1e6, wn < 0 ? "whole range: not watched;" : "write watch:", nw,
            (now_ns() - t1) / 1e6, h2 ? "2 threads" : "1 thread");
  free(rs);
  close(fd);
  return 1;
}
#endif
static uint64_t *MX;
static size_t MXN, MXI;
static int MX_IN;   /* 1: MX came with the snapshot and is read; 0: it is written */
static void mx_put(uint64_t v) {
  if (!(MXN & 4095) && !(MX = realloc(MX, sizeof *MX * (MXN + 4096)))) mdie(1, "out of memory", NULL);
  MX[MXN++] = v;
}
static uint64_t mx_get(void) {
  if (MXI >= MXN) mdie(1, "snapshot: not this program's", NULL);
  return MX[MXI++];
}
#ifndef _WIN32
/* THE SNAPSHOT'S TAIL: the image is whole pages; after it each dep (vs-load.c hdep: its nine numbers, the path's length, the
 * path), what the host itself held of a program run from its records (MX: mrec_keep), then the image's length, the
 * deps' count and a mark. One file, so an image is never read with another's deps */
enum { MSNAP_MARK = 0x33534e41 };
static int mfull(int fd, const void *b, size_t n, off_t at) { return pwrite(fd, b, n, at) == (ssize_t) n; }
static int msnap_tail_write(int fd, size_t img) {
  off_t at = (off_t) img;
  for (int k = 0; k < HDEPS; k++) {
    const hdep *d = &HDEP[k];
    uint64_t v[10] = {(uint64_t) d->follow, (uint64_t) d->err, d->dev, d->ino, d->mode, d->nlink, d->size, d->mt, d->ct, strlen(d->path) + 1};
    if (!mfull(fd, v, sizeof v, at) || !mfull(fd, d->path, (size_t) v[9], at + (off_t) sizeof v)) return 0;
    at += (off_t) (sizeof v + v[9]);
  }
  if (MXN && !mfull(fd, MX, MXN * sizeof *MX, at)) return 0;
  at += (off_t) (MXN * sizeof *MX);
  uint64_t f[3] = {img, (uint64_t) HDEPS, MSNAP_MARK};
  return mfull(fd, f, sizeof f, at);
}
/* the image's length with its deps in HDEP; 0: no snapshot of this form */
static size_t msnap_tail_read(int fd, size_t size) {
  uint64_t f[3];
  if (size < sizeof f || pread(fd, f, sizeof f, (off_t) (size - sizeof f)) != (ssize_t) sizeof f) return 0;
  if (f[2] != MSNAP_MARK || !f[0] || (f[0] & 4095) || f[0] > size - sizeof f || f[1] > HDEP_MAX) return 0;
  off_t at = (off_t) f[0], end = (off_t) (size - sizeof f);
  hdeps_drop();
  for (uint64_t k = 0; k < f[1]; k++) {
    uint64_t v[10];
    if (at + (off_t) sizeof v > end || pread(fd, v, sizeof v, at) != (ssize_t) sizeof v) return 0;
    at += (off_t) sizeof v;
    if (!v[9] || v[9] > 4096 || at + (off_t) v[9] > end) return 0;
    hdep d = {(int32_t) v[0], (int32_t) v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], malloc((size_t) v[9])};
    if (!d.path) return 0;
    if (pread(fd, d.path, (size_t) v[9], at) != (ssize_t) v[9] || d.path[v[9] - 1]) { free(d.path); return 0; }
    HDEP[HDEPS++] = d;
    at += (off_t) v[9];
  }
  size_t nx = (size_t) (end - at) / sizeof *MX;
  for (size_t k = 0; k < nx; k += 4096) {
    MXN = k;
    mx_put(0);
  }
  MXN = nx;
  if (nx && pread(fd, MX, nx * sizeof *MX, at) != (ssize_t) (nx * sizeof *MX)) { MXN = 0; return 0; }
  return (size_t) f[0];
}
#endif
static char m_changed[4096];   /* the dep that kept a snapshot from being used this launch */
static int msnap_map(const char *path) {
#ifdef _WIN32
  if (!msnap_view_on()) return msnap_map_packed(path);
#endif
  int fd = open(path, O_RDONLY);
  if (fd < 0) return 0;
  struct stat st;
  if (fstat(fd, &st) || st.st_size <= 0 || (size_t) st.st_size > msize() + (size_t) HDEP_MAX * 4400 + ((size_t) 1 << 26)) { close(fd); return 0; }
#ifdef _WIN32
  if (m_split == 1 && msnap_view_on()) {
    int v = vs_map_snapshot(mbase(), fd, (size_t) st.st_size, msize());
    if (v < 0) mdie(1, "snapshot map: the memory window was lost (nothing ran on it)", NULL);
    if (v > 0) {
      m_snap_view = 1;
      if (getenv("VS_MESH_SNAP_SELFTEST") && !strcmp(getenv("VS_MESH_SNAP_SELFTEST"), "1")) msnap_selftest(fd, (size_t) st.st_size);
      close(fd);
      return 1;
    }
  }
#endif
  size_t img = (size_t) st.st_size;
#ifndef _WIN32
  const char *ch = NULL;
  if (!(img = msnap_tail_read(fd, img)) || (ch = hdeps_hold(FD[3].host))) {
    if (ch) snprintf(m_changed, sizeof m_changed, "%s", ch);
    MXN = 0;
    hdeps_drop();
    close(fd);
    return 0;
  }
#endif
  void *r = mmap(mbase(), img, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, 0);
#ifdef _WIN32
  if (r != MAP_FAILED && getenv("VS_MESH_SNAP_SELFTEST") && !strcmp(getenv("VS_MESH_SNAP_SELFTEST"), "1")) msnap_selftest(fd, (size_t) st.st_size);
#endif
  close(fd);
  if (r == MAP_FAILED) { fprintf(stderr, "vs-embed mesh: snapshot map failed: errno %d\n", errno); _exit(1); }
  return 1;
}
static void msnap_write(const char *path) {
  uint8_t *base = mbase();
  size_t n = msize(), last = 0;
  if (mdb_on && n > MESH_DOORBELL) n = MESH_DOORBELL;
  uint32_t ctr = __atomic_load_n((uint32_t *) base, __ATOMIC_ACQUIRE);
  size_t hw = (size_t) m_snap_header + (size_t) ctr * (size_t) m_snap_region, tend = (size_t) (m_tcb_base + m_tcb_size);
  if (hw < tend) hw = tend;
  if (m_snap_region > 0 && hw < n) n = (hw + 4095) & ~(size_t) 4095;
#ifdef _WIN32
  if (!msnap_view_on()) { msnap_write_packed(path, n); return; }
#endif
  char tmp[4500];
  snprintf(tmp, sizeof tmp, "%s.tmp.%d", path, (int) getpid());
  int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) { fprintf(stderr, "vs-embed mesh: snapshot write failed: errno %d\n", errno); return; }
#ifdef _WIN32
  vs_set_sparse(fd);   /* the zero pages skipped below are holes, not written zeros, so the map reads less */
#endif
  static const uint8_t zero[4096];
  for (size_t off = 0; off < n; off += 4096) {
    if (!memcmp(base + off, zero, 4096)) continue;
    if (pwrite(fd, base + off, 4096, (off_t) off) != 4096) { fprintf(stderr, "vs-embed mesh: snapshot pwrite failed\n"); close(fd); unlink(tmp); return; }
    last = off + 4096;
  }
  if (ftruncate(fd, (off_t) last)) {}
#ifndef _WIN32
  if (!msnap_tail_write(fd, last)) { fprintf(stderr, "vs-embed mesh: snapshot write failed: errno %d\n", errno); close(fd); unlink(tmp); return; }
#endif
  close(fd);
  rename(tmp, path);
#ifdef _WIN32
  /* the new snapshot read back once by its writer (the first run): Actions run 46617730772's second run mapped the
   * snapshot the first run had just written in 221.90 ms, its third 8.43 ms — a new file's first open and read (the
   * scanner's, the lazy writer's) paid by the next launch. Bytes read here, nothing kept. */
  {
    FILE *sf = fopen(path, "rb");
    if (sf) {
      static char sb[1 << 20];
      while (fread(sb, 1, sizeof sb, sf) == sizeof sb) {}
      fclose(sf);
    }
  }
#endif
}

/* ── one OS thread's instance over the shared memory ─────────────────────────────────────────────────────────── */
static int mesh_bind(void *ctx, const module *m, vs_inst *I, const vsmod_import *im, uint32_t kidx, char **why) {
  (void) ctx;
  (void) m;
  if (im->kind == VSMOD_MEMORY && !strcmp(im->module, "env") && !strcmp(im->name, "memory")) { I->memories[kidx] = mshm; if (kidx == 0) I->memory = mshm; return 1; }
  if (im->kind == VSMOD_FUNC) {
    void *fn = wasi_fn(im);
    if (fn) { I->fimp[kidx] = (vs_ref) {vs_sigcode(im->sig), fn, I}; return 1; }
  }
  if (asprintf(why, "the module's import %s.%s (%s) has no binding", im->module, im->name, im->sig) < 0) *why = strdup("unbound import");
  return 0;
}
/* call name(args) -> 0 ok (*res the i32 result when the function has one), 1 a trap, 2 an exit (*code),
 * 3 an exception nothing caught; the cause in *why (the caller frees it) */
static int mcall(thr_t *th, vs_inst *I, const char *name, const int32_t *args, int nargs, int32_t *res, char **why, int *code) {
  const vsmod_export *ex = export_find(mmod, name);
  if (!ex || ex->kind != VSMOD_FUNC) { fprintf(stderr, "vs-mesh: crash: no export %s\n", name); _exit(1); }
  const vs_ref *r = func_ref(mmod, I, ex->index);
  char rs = 0;
  int np = sig_ints(r->sig, &rs);
  if (np != nargs) { fprintf(stderr, "vs-mesh: crash: export %s does not take %d integer arguments\n", name, nargs); _exit(1); }
  int64_t a[16] = {0};
  for (int i = 0; i < nargs; i++) a[i] = args[i];
  uint64_t out = 0;
  *why = NULL;
  th->host.t.exit_code = 0;
  if (pcall(th, r, a, &out, why)) {
    if (res && rs) *res = (int32_t) out;
    return 0;
  }
  if (th->host.trapped) return 1;
  if (*why && !strncmp(*why, "thrown Wasm exception", 21)) return 3;
  *code = th->host.t.exit_code;
  return 2;
}
/* THE TRAP'S FRAMES (2026-12-08; before, "no wasm backtrace: a native frame is not a wasm one", so `vs run` showed no
 * source line for a trap). The native frames vs_trap or the fault handler took (ehost bt) are mapped to Wasm functions
 * as vs-load's trap report maps them (vs-term.h t_frames: the nearest defined function's entry at or below each return
 * address inside the module's object), and printed as wasmtime prints a backtrace — `<k>: 0x<module offset> - <wasm
 * function N>` — so the front's trap-frames (toolchain/detranspile.vs --trace) reads them through the module's map.
 * The offset is the function's first instruction (after its locals) in the module's code section: a native frame
 * carries no Wasm offset, so a frame names its function's first source line, not the trapping expression's. A function
 * the C compiler inlined into its caller has no frame of its own. */
static const char *m_path;
#ifndef _WIN32
static uint32_t mleb(const uint8_t *b, size_t n, size_t *p) {
  uint32_t v = 0;
  for (int s = 0; *p < n && s < 35; s += 7) {
    uint8_t c = b[(*p)++];
    v |= (uint32_t) (c & 0x7f) << s;
    if (!(c & 0x80)) break;
  }
  return v;
}
static void mtrap_frames(thr_t *th) {
  const vsmod_desc *d = mmod ? mmod->d : 0;
  Dl_info mi;
  if (!th || th->host.nbt <= 0 || !m_path || !d || d->nfuncs <= d->nfuncs_imported || !dladdr(d->funcs[0], &mi)) return;
  uint32_t nd = d->nfuncs - d->nfuncs_imported;
  size_t n = 0, p = 8;
  uint8_t *b = read_file(m_path, &n);
  size_t *at = b ? calloc(nd, sizeof *at) : 0;
  if (!at) { free(b); return; }
  while (p < n) {   /* the code section: each defined function's body, its local declarations skipped */
    uint8_t id = b[p++];
    size_t len = mleb(b, n, &p), end = p + len;
    if (end > n) break;
    if (id == 10) {
      uint32_t cnt = mleb(b, n, &p);
      for (uint32_t i = 0; i < cnt && p < end; i++) {
        size_t sz = mleb(b, n, &p), fe = p + sz, q = p;
        uint32_t nl = mleb(b, n, &q);
        for (uint32_t j = 0; j < nl && q < fe; j++) { mleb(b, n, &q); q++; }
        if (i < nd) at[i] = q;
        p = fe;
      }
      break;
    }
    p = end;
  }
  char out[64 * 80];
  int o = snprintf(out, sizeof out, "wasm backtrace:\n"), k = 0;
  for (int i = 0; i < th->host.nbt && o < (int) sizeof out - 80; i++) {
    Dl_info fi;
    uintptr_t pc = (uintptr_t) th->host.bt[i] - 1;
    if (!dladdr((void *) pc, &fi) || fi.dli_fbase != mi.dli_fbase) continue;
    long best = -1;
    uintptr_t s0 = 0;
    for (uint32_t f = 0; f < nd; f++) {
      uintptr_t s = (uintptr_t) d->funcs[f];
      if (s <= pc && (best < 0 || s > s0)) { best = f; s0 = s; }
    }
    if (best < 0) continue;
    o += snprintf(out + o, sizeof out - (size_t) o, "    %d: 0x%lx - <wasm function %ld>\n", k++, (unsigned long) at[best],
                  (long) d->nfuncs_imported + best);
  }
  if (k) fputs(out, stderr);
  free(at);
  free(b);
}
#else
static void mtrap_frames(thr_t *th) { (void) th; }
#endif
static int mexported(const char *name) {
  const vsmod_export *ex = export_find(mmod, name);
  return ex && ex->kind == VSMOD_FUNC;
}
/* instantiate on this thread, then the init (globals, element and active data segments) and the start function, under
 * a protected call: wasmtime's instantiation */
static vs_inst *minst_new(thr_t *th, const char *who) {
  char *why = NULL;
  vs_inst *I = inst_new(mmod, &th->vt, mesh_bind, NULL, &why);
  if (!I) mdie(1, who, why);
  int64_t a[16] = {0};
  if (mmod->d->init) {
    vs_ref r = {vs_sigcode(":"), (void *) mmod->d->init, I};
    if (!pcall(th, &r, a, NULL, &why)) mdie(th->host.trapped ? 134 : 1, who, why);
  }
  if (mmod->d->start >= 0 && !pcall(th, func_ref(mmod, I, (uint32_t) mmod->d->start), a, NULL, &why))
    mdie(th->host.trapped ? 134 : 1, who, why);
  return I;
}
/* THE GIVEN: what a program's boots read of the arguments and the environment (HOST_GIVEN's lines), kept beside its
 * snapshots as <snap>.given and only ever added to, and the key over what this process gives for each. A snapshot is
 * named by the key over at least all its own boot read, so one found is one this launch would have made */
static void mgiven_read(const char *snap) {
  char p[4500], g[sizeof HOST_GIVEN];
  snprintf(p, sizeof p, "%s.given", snap);
  FILE *f = fopen(p, "rb");
  if (!f) return;
  size_t k = fread(g, 1, sizeof g - 1, f);
  fclose(f);
  g[k] = 0;
  for (char *l = g, *e; (e = strchr(l, '\n')); l = e + 1) host_given(l, (size_t) (e - l));
}
static void mgiven_write(const char *snap) {
  char p[4500], tmp[4600];
  mgiven_read(snap);   /* another launch's since */
  snprintf(p, sizeof p, "%s.given", snap);
  snprintf(tmp, sizeof tmp, "%s.%d.tmp", p, (int) getpid());
  FILE *f = fopen(tmp, "wb");
  if (!f) return;
  fputs(HOST_GIVEN, f);
  if (fclose(f) || rename(tmp, p)) unlink(tmp);
}
static int mgiven_cmp(const void *a, const void *b) { return strcmp(*(char *const *) a, *(char *const *) b); }
static void mgiven_key(char out[17]) {
  sha256_t s;
  char hex[65], g[sizeof HOST_GIVEN], *v[sizeof HOST_GIVEN / 2];
  int n = 0;
  memcpy(g, HOST_GIVEN, sizeof g);
  for (char *l = g, *e; (e = strchr(l, '\n')); l = e + 1) { *e = 0; v[n++] = l; }
  qsort(v, (size_t) n, sizeof *v, mgiven_cmp);   /* the order they were read in is not the key's */
  sha_init(&s);
  for (int k = 0; k < n; k++) {
    size_t l = strlen(v[k]);
    int args = !strcmp(v[k], "="), all = !strcmp(v[k], "*"), set = 0;
    sha_add(&s, (const uint8_t *) v[k], l + 1);
    for (int i = 0; args && i < H.argc; i++) sha_add(&s, (const uint8_t *) H.argv[i], strlen(H.argv[i]) + 1);
    for (int i = 0; !args && i < GENVC; i++)
      if (all || (!strncmp(GENV[i], v[k], l) && GENV[i][l] == '=')) { set = 1; sha_add(&s, (const uint8_t *) GENV[i], strlen(GENV[i]) + 1); }
    sha_add(&s, (const uint8_t *) (set ? "1" : "0"), 2);
  }
  sha_hex(&s, hex);
  memcpy(out, hex, 16);
  out[16] = 0;
}
/* a worker was given a task (mesh.vs vs_worker_loop: its control block's words, 16 bytes a worker from the TCB + 64, are 0
 * until one is posted): its stack and its place in the ring are its thread's, which no snapshot of the memory holds */
static int mtasks_posted(void) {
  const uint32_t *c = (const uint32_t *) (mbase() + m_tcb_base + 64);
  for (int i = 0; i < 4 * m_nworkers; i++) if (__atomic_load_n(&c[i], __ATOMIC_ACQUIRE)) return 1;
  return 0;
}
static thr_t *m_thr[MESH_MAXW + 1];
#ifdef _WIN32
static int m_obj_memo;   /* the object's path from the memo (1) or from vs-aot --build (0): the stats line's "memo" */
static long long m_t_mod, m_t_prespawn, m_t_threads;   /* the module loaded; the memory and WASI set; every thread spawned */
/* THE MESH'S THREADS ON WINDOWS: the 1 GB guest stack (guest_stack) RESERVED, not committed — winpthreads passes a
 * stack size to _beginthreadex as a commit, 1 GB a thread charged up front and released at exit (4 threads: workers,
 * main, the doorbell). STACK_SIZE_PARAM_IS_A_RESERVATION gives the thread the same 1 GB to grow into, as Linux's
 * mmap'd stack does. The mesh never joins a worker; main's handle is waited on. */
typedef struct { void *(*fn)(void *); void *arg; } mspawn_t;
static DWORD WINAPI mspawn_run(LPVOID p) {
  mspawn_t t = *(mspawn_t *) p;
  free(p);
  t.fn(t.arg);
  return 0;
}
static HANDLE mspawn_win(void *(*fn)(void *), void *arg) {
  mspawn_t *t = malloc(sizeof *t);
  if (!t) mdie(1, "out of memory", NULL);
  t->fn = fn;
  t->arg = arg;
  HANDLE h = CreateThread(NULL, guest_stack(), mspawn_run, t, STACK_SIZE_PARAM_IS_A_RESERVATION, NULL);
  if (!h) mdie(1, "CreateThread", NULL);
  return h;
}
#endif
/* ── THE PROGRAM'S RECORDS (`--records <run list>`) ───────────────────────────────────────────────────────────────
 * The module is VS's own part linked for threads (boot.vs THE THREADED IMAGE), the same file for every program; the
 * program is its stored records, a wasm module a definition, each with a native object of its own that every program with
 * the same record shares (vs-aot --records). A line of the run list is `objects <shared object>`, or a record in load order:
 *
 *   <sha256> <kind> <arity> <captures> <name>
 *
 * kind 0 a statement and 2 a value definition (run once, on main); 1 a function, 3 one its program redefines (called through its
 * Var), 4 and 5 those with a rest parameter; arity its row count (64 + its parameters, | 65536 a rest parameter), a statement's its
 * form number; captures a closure's, which its parameters include.
 *
 * Main answers every import of every record once ($mrec_know), as THE LINK would: a call by name is the program's own function of
 * that name and count, else VS's own (`fn-fi`), else the record's own `by <n> <name>`, the call through its u.d<n> member as it
 * was compiled (a name the program redefines, a rest parameter's arguments to pack, a count the function does not take). Then
 * every thread makes its instance of each record and fills its own table's rows, and main runs the list: a function is published
 * when its turn comes, a statement run, form-end after each, at-exit last, as a linked program's driver does (boot.vs). */
typedef struct {
  uint8_t how;       /* MB_* */
  uint32_t ix;       /* the image's function, global, table or tag; the record whose $entry it is; the record's own function */
  void *p;           /* the slot of a text's value; a function nothing supplies: its name */
} mbind_t;
enum { MB_MEMORY = 1, MB_SLOT, MB_FUNC, MB_GLOBAL, MB_TABLE, MB_TAG, MB_ENTRY, MB_OWN, MB_NONE };
typedef struct {
  const char *name;
  const module *mod;
  int kind, arity, caps, entry, row;   /* entry: its $entry's function index */
  uint32_t same;                       /* the next record of its name, + 1 */
  mbind_t *bind;                       /* an answer an import */
} mrec_t;
/* texts by hash: the image's functions, the records' names, the texts the records hold, the calls by name */
typedef struct { const char *key; uint32_t next, ix; uint64_t *slot; int how; } mtext_t;
typedef struct { mtext_t *e; uint32_t n, head[1 << 15]; } mtexts_t;
static const char *mr_list;
static mrec_t *mr;
static int mr_n, mr_rows, mr_own = -1;   /* mr_own: the first record of the program's own file */
static char mr_key[17];                  /* the run list's content, less where its objects are */
static vs_inst **mr_inst[MESH_MAXW + 1];
static mtexts_t mr_image, mr_names, mr_leaves, mr_calls;
static pthread_barrier_t mr_known;
static struct { uint32_t rec, at; } *mr_late;   /* the imports that are another record's function: its instance, once all are made */
static uint32_t mr_nlate;

static uint32_t mtext(mtexts_t *t, const char *key, int make) {   /* its place + 1, or 0 */
  uint32_t h = strhash(key) & (sizeof t->head / sizeof *t->head - 1);
  for (uint32_t i = t->head[h]; i; i = t->e[i - 1].next) if (!strcmp(t->e[i - 1].key, key)) return i;
  if (!make) return 0;
  if (!(t->n & 1023) && !(t->e = realloc(t->e, sizeof *t->e * (size_t) (t->n + 1024)))) mdie(1, "out of memory", NULL);
  t->e[t->n] = (mtext_t) {key, t->head[h], 0, NULL, 0};
  return t->head[h] = ++t->n;
}
static mtext_t *mtext_at(mtexts_t *t, const char *key) { uint32_t i = mtext(t, key, 1); return &t->e[i - 1]; }   /* good until the next is made */
static module *mrec_module(void **so, int nso, const char *sha, const char *name) {
  char sym[40];
  snprintf(sym, sizeof sym, "vsmod_describe_%.16s", sha);
  vsmod_describe_fn f = NULL;
  for (int i = 0; i < nso && !f; i++) f = (vsmod_describe_fn) dlsym(so[i], sym);
  if (!f) mdie(1, "a record's native object is not in the run list's", name);
  module *m = calloc(1, sizeof *m);
  if (!m) mdie(1, "out of memory", NULL);
  m->path = name;
  m->d = f();
  if (m->d->abi != VSMOD_ABI) mdie(1, "a record's native object is of another module ABI", name);
  return m;   /* no hash of its exports: they are a handful (mrec_export) */
}
static int mrec_export(const module *m, const char *name) {
  for (uint32_t i = 0; i < m->d->nexports; i++)
    if (m->d->exports[i].kind == VSMOD_FUNC && !strcmp(m->d->exports[i].name, name)) return (int) m->d->exports[i].index;
  return -1;
}
static int mrec_isfn(const mrec_t *r) { return r->kind != 0 && r->kind != 2; }
static int mrec_isclosure(const mrec_t *r) { return mrec_isfn(r) && !strncmp(r->name, "clo-", 4); }
static void mrec_read(void) {
  FILE *f = fopen(mr_list, "r");
  char *l = NULL;
  size_t cap = 0;
  void **so = NULL;
  int nso = 0;
  if (!f) mdie(1, "cannot read the run list", mr_list);
  sha256_t s;
  char hex[65];
  sha_init(&s);
  while (getline(&l, &cap, f) > 0) {
    l[strcspn(l, "\n")] = 0;
    if (!strncmp(l, "objects ", 8)) {
      so = realloc(so, sizeof *so * (size_t) (nso + 1));
      if (!so) mdie(1, "out of memory", NULL);
      if (!(so[nso++] = dlopen(l + 8, RTLD_LAZY | RTLD_LOCAL))) mdie(1, "cannot load the records' native object", dlerror());
      continue;
    }
    sha_add(&s, (const uint8_t *) l, strlen(l) + 1);
    if (!strcmp(l, "program")) { mr_own = mr_n; continue; }
    mrec_t r = {0};
    char sha[65];
    int at = 0;
    if (sscanf(l, "%64s %d %d %d%n", sha, &r.kind, &r.arity, &r.caps, &at) < 4 || !at || l[at] != ' ') mdie(1, "a line of the run list", l);
    if (!(mr_n & 1023) && !(mr = realloc(mr, sizeof *mr * (size_t) (mr_n + 1024)))) mdie(1, "out of memory", NULL);
    r.name = strdup(l + at + 1);
    r.mod = mrec_module(so, nso, sha, r.name);
    r.row = -1;
    if ((r.entry = mrec_export(r.mod, "$entry")) < 0) mdie(1, "a record without its $entry", r.name);
    mr[mr_n++] = r;
  }
  fclose(f);
  sha_hex(&s, hex);
  memcpy(mr_key, hex, 16);
  if (mr_own < 0) mr_own = mr_n;
  free(l);
  free(so);
  for (int i = mr_n; i--;) {   /* from the last: a name's records in the list's order */
    if (!mr[i].name[0]) continue;
    mtext_t *t = mtext_at(&mr_names, mr[i].name);
    mr[i].same = t->ix;
    t->ix = (uint32_t) i + 1;
  }
}
/* the image's name table (THE LINK's sealed symbol table, rooted at header cell 65508): its functions by name — a runtime function
 * (kind 3), then a leg (kind 5), then a definition (kind 1) — for what the records and the driver ask of it */
static void mrec_image_names(void) {
  static const uint8_t KINDS[] = {3, 5, 1};
  uint32_t t, n, rows, pool;
  memcpy(&t, mbase() + 65508, 4);
  const uint8_t *T = mbase() + t;
  if (!t || memcmp(T, "VSYM", 4)) mdie(1, "the module holds no name table", m_path);
  memcpy(&n, T + 16, 4);
  memcpy(&rows, T + 20, 4);
  memcpy(&pool, T + 32, 4);
  for (int k = 0; k < 3; k++)
    for (uint32_t i = 0; i < n; i++) {
      const uint8_t *r = T + rows + 24 * i;
      uint32_t at;
      uint16_t len;
      int32_t fi;
      memcpy(&at, r, 4);
      memcpy(&len, r + 4, 2);
      memcpy(&fi, r + 8, 4);
      const char *key = (const char *) T + pool + at;
      if (r[6] != KINDS[k] || fi < 0 || (KINDS[k] == 1 && !(len > 16 && !memcmp(key, "vs.core/prog--vs", 16)))) continue;   /* a definition: the driver's hooks */
      char *own = strndup(key, len);
      if (mtext(&mr_image, own, 0)) free(own);
      else mtext_at(&mr_image, own)->ix = (uint32_t) fi;
    }
}
static int mrec_image_fn(const char *name) {
  const vsmod_export *x = export_find(mmod, name);
  if (x && x->kind == VSMOD_FUNC) return (int) x->index;
  uint32_t t = mtext(&mr_image, name, 0);
  return t ? (int) mr_image.e[t - 1].ix : -1;
}
static int32_t mrec_ask(thr_t *th, vs_inst *I, const char *name, int32_t a, int32_t b) {
  int fi = mrec_image_fn(name);
  int64_t v[MAXARG] = {a, b};
  uint64_t out = 0;
  char *why = NULL;
  if (fi < 0) mdie(1, "the module has no", name);
  if (!pcall(th, func_ref(mmod, I, (uint32_t) fi), v, &out, &why)) mdie(1, name, why);
  return (int32_t) out;
}
/* THE ANSWERS a boot snapshot's memory was asked for ($mrec_know), by what was asked: kind 'c' a closure's row by its name, 't' a
 * text's value, 'f' the image's function of a call "<n> <name>". They are of that memory whichever program asks: a launch from the
 * snapshot takes them, and asks the restored memory what they do not hold (THE FIRST RECORDS, mrun_main). A key is 128 bits of
 * FNV-1a */
typedef struct { uint64_t a, b; int32_t v; uint8_t used, known; } manswer_t;
static manswer_t *mr_ans;
static uint32_t mr_nans, mr_cans;
static int mx_from;       /* the records whose run the snapshot in use holds: the first mx_from */
static int32_t *mx_row;   /* their rows */
static manswer_t *manswer_at(uint64_t a, uint64_t b) {   /* good until the next is made */
  if (2 * mr_nans >= mr_cans) {
    manswer_t *old = mr_ans;
    uint32_t n = mr_cans;
    mr_cans = n ? 2 * n : 1 << 14;
    if (!(mr_ans = calloc(mr_cans, sizeof *mr_ans))) mdie(1, "out of memory", NULL);
    mr_nans = 0;
    for (uint32_t i = 0; i < n; i++) if (old[i].used) *manswer_at(old[i].a, old[i].b) = old[i];
    free(old);
  }
  uint32_t i = (uint32_t) a & (mr_cans - 1);
  while (mr_ans[i].used && (mr_ans[i].a != a || mr_ans[i].b != b)) i = (i + 1) & (mr_cans - 1);
  if (!mr_ans[i].used) { mr_ans[i] = (manswer_t) {a, b, 0, 1, 0}; mr_nans++; }
  return &mr_ans[i];
}
static manswer_t *manswer(char kind, const char *key) {
  uint64_t x = (0xcbf29ce484222325u ^ (uint8_t) kind) * 0x100000001b3u, y = (0x84222325cbf29ce4u ^ (uint8_t) kind) * 0x10000000233u;
  for (const uint8_t *p = (const uint8_t *) key; *p; p++) {
    x = (x ^ *p) * 0x100000001b3u;
    y = (y ^ (uint8_t) (*p + 0x9d)) * 0x10000000233u;
  }
  return manswer_at(x, y);
}
static int32_t manswer_is(manswer_t *q, int32_t v) { q->known = 1; return q->v = v; }
/* the value of a text a record holds: a closure's is its row (THE LINK's closure ids, boot.vs §5.6b), else the text interned */
static uint64_t *mrec_leaf(thr_t *th, vs_inst *I, const char *text) {
  mtext_t *t = mtext_at(&mr_leaves, text);
  if (t->slot) return t->slot;
  uint64_t *slot = t->slot = zalloc(1, sizeof *slot);
  uint32_t c = strncmp(text, "clo-", 4) ? 0 : mtext(&mr_names, text, 0);
  int32_t v;
  manswer_t *q = c ? NULL : manswer('t', text);
  if (c) v = mr[mr_names.e[c - 1].ix - 1].row;
  else if (q->known) v = q->v;
  else {
    size_t len = strlen(text);
    char *plain = text_plain(text, &len);
    uint32_t at = (uint32_t) mrec_ask(th, I, "ThreadUnsafeLoadScratch", (int32_t) len, 0);
    if (at < 65536 || (uint64_t) at + len > msize()) mdie(1, "ThreadUnsafeLoadScratch: out of bounds", text);
    memcpy(mbase() + at, plain ? plain : text, len);
    free(plain);
    v = manswer_is(q, mrec_ask(th, I, "vs.load.intern", (int32_t) at, (int32_t) len));
  }
  slot_set_i32(slot, v);
  return slot;
}
/* whose function is the call "<n> <name>": MB_ENTRY a record's, MB_FUNC the image's, MB_OWN the caller's own `by` */
static mtext_t mrec_call(thr_t *th, vs_inst *I, const char *key) {
  mtext_t *c = mtext_at(&mr_calls, key);
  if (c->how) return *c;
  char *name;
  int n = (int) strtol(key, &name, 10);
  uint32_t own = mtext(&mr_names, ++name, 0);
  c->how = MB_OWN;
  if (own) {
    uint32_t first = mr_names.e[own - 1].ix;
    for (uint32_t i = first; i; i = mr[i - 1].same) if (mr[i - 1].kind == 2 || mr[i - 1].kind == 3 || mr[i - 1].kind == 4) return *c;
    for (uint32_t i = first; i; i = mr[i - 1].same)
      if (mrec_isfn(&mr[i - 1]) && (mr[i - 1].arity & 65535) - 64 == n) { c->how = MB_ENTRY; c->ix = i - 1; break; }
    return *c;
  }
  int32_t text = slot_i32(mrec_leaf(th, I, name));
  manswer_t *q = manswer('f', key);
  int32_t fi = q->known ? q->v : manswer_is(q, mrec_ask(th, I, "fn-fi", text, n));
  if (fi >= 0 && fi < 1 << 24) { c->how = MB_FUNC; c->ix = (uint32_t) fi; }   /* above: a rest parameter's place, for the member to pack */
  return *c;
}
static void mrec_know(thr_t *th, vs_inst *I) {
  mrec_image_names();
  const vsmod_export *tbl = export_find(mmod, "tbl");
  if (!tbl || tbl->kind != VSMOD_TABLE) mdie(1, "the module exports no table", m_path);
  int32_t base = (int32_t) (mmod->d->table_min[tbl->index] / 4);
  for (int pass = 0; pass < 2; pass++)   /* the closures' rows first: a record holds the row of a closure that comes later */
    for (int i = 0; i < mr_n; i++) {
      mrec_t *r = &mr[i];
      if (!mrec_isfn(r) || r->row >= 0 || (!pass && !mrec_isclosure(r))) continue;
      manswer_t *q = pass ? NULL : manswer('c', r->name);
      if (i < mx_from) r->row = mx_row[i];
      else r->row = q && q->known ? q->v : mrec_ask(th, I, "vr-row-alloc", base, 0);
      if (q) manswer_is(q, r->row);
      if (r->row < base) mdie(1, "no table row for", r->name);
      if (r->row >= mr_rows) mr_rows = r->row + 1;
      if (!pass) for (uint32_t j = r->same; j; j = mr[j - 1].same) mr[j - 1].row = r->row;   /* one closure's arities, one row */
    }
  for (int i = 0; i < mr_n; i++) {
    mrec_t *r = &mr[i];
    const vsmod_desc *d = r->mod->d;
    r->bind = zalloc(d->nimports, sizeof *r->bind);
    if (mrec_isfn(r) && !mrec_isclosure(r)) {   /* its name and its count, which its publication reads */
      int32_t nm = slot_i32(mrec_leaf(th, I, r->name));
      if (i >= mx_from) {
        mrec_ask(th, I, "vs.load.rowname", 1000000 + i, nm);
        mrec_ask(th, I, "vs.load.rowarity", 1000000 + i, r->arity);
      }
    }
    for (uint32_t k = 0; k < d->nimports; k++) {
      const vsmod_import *im = &d->imports[k];
      mbind_t *b = &r->bind[k];
      char full[3100];
      if (im->kind == VSMOD_GLOBAL && !strcmp(im->module, "l")) { *b = (mbind_t) {MB_SLOT, 0, mrec_leaf(th, I, im->name)}; continue; }
      if (im->kind == VSMOD_FUNC && !strcmp(im->module, "s")) {
        mtext_t c = mrec_call(th, I, im->name);
        uint64_t sig = c.how == MB_ENTRY ? mr[c.ix].mod->d->fsigs[mr[c.ix].entry] : c.how == MB_FUNC ? mmod->d->fsigs[c.ix] : 0;
        if (sig == vs_sigcode(im->sig)) *b = (mbind_t) {(uint8_t) c.how, c.ix, NULL};
        else {   /* the call as it was compiled */
          snprintf(full, sizeof full, "by %s", im->name);
          int own = mrec_export(r->mod, full);
          if (own < 0) mdie(1, r->name, im->name);
          *b = (mbind_t) {MB_OWN, (uint32_t) own, NULL};
        }
        if (b->how == MB_ENTRY) {
          if (!(mr_nlate & 1023) && !(mr_late = realloc(mr_late, sizeof *mr_late * (size_t) (mr_nlate + 1024)))) mdie(1, "out of memory", NULL);
          mr_late[mr_nlate].rec = (uint32_t) i;
          mr_late[mr_nlate++].at = k;
        }
        continue;
      }
      if (im->kind == VSMOD_MEMORY && !strcmp(im->module, "env")) { b->how = MB_MEMORY; continue; }
      const char *name = im->name;
      if (strcmp(im->module, "c")) { snprintf(full, sizeof full, "%s.%s", im->module, im->name); name = full; }
      if (im->kind == VSMOD_FUNC) {
        int fi = mrec_image_fn(name);
        if (fi < 0) { *b = (mbind_t) {MB_NONE, 0, strdup(name)}; continue; }
        if (mmod->d->fsigs[fi] != vs_sigcode(im->sig)) mdie(1, r->name, name);
        *b = (mbind_t) {MB_FUNC, (uint32_t) fi, NULL};
        continue;
      }
      const vsmod_export *x = export_find(mmod, name);
      if (!x || x->kind != im->kind) mdie(1, r->name, name);
      *b = (mbind_t) {im->kind == VSMOD_GLOBAL ? MB_GLOBAL : im->kind == VSMOD_TABLE ? MB_TABLE : MB_TAG, x->index, NULL};
    }
  }
}
typedef struct { vs_inst *image; const mrec_t *r; } mrec_ctx;
static int mrec_bind(void *ctx, const module *m, vs_inst *I, const vsmod_import *im, uint32_t kidx, char **why) {
  const mrec_ctx *c = ctx;
  const mbind_t *b = &c->r->bind[im - m->d->imports];
  (void) why;
  switch (b->how) {
    case MB_MEMORY: I->memories[kidx] = mshm; return 1;
    case MB_SLOT: I->gimp[kidx] = b->p; return 1;
    case MB_FUNC: I->fimp[kidx] = *func_ref(mmod, c->image, b->ix); return 1;
    case MB_GLOBAL: I->gimp[kidx] = global_slot(mmod, c->image, b->ix); return 1;
    case MB_TABLE: I->tables[kidx] = c->image->tables[b->ix]; return 1;
    case MB_TAG: I->tags[kidx] = c->image->tags[b->ix]; return 1;
    case MB_OWN: I->fimp[kidx] = *func_ref(m, I, b->ix); return 1;
    case MB_ENTRY: return 1;   /* mrec_install, once every record has its instance */
    case MB_NONE: {
      vs_inst *s = zalloc(1, sizeof *s);
      s->thr = I->thr;
      s->memory = mshm;
      s->mem = mbase();
      s->host = b->p;
      I->fimp[kidx] = (vs_ref) {vs_sigcode(im->sig), (void *) stub_fn, s};
      return 1;
    }
  }
  return 0;
}
static uint32_t mrec_kidx(const vsmod_desc *d, uint32_t k) {   /* an import's index in its own kind's space */
  uint32_t n = 0;
  for (uint32_t j = 0; j < k; j++) n += d->imports[j].kind == d->imports[k].kind;
  return n;
}
/* the program on one thread: an instance of every record, the calls between them, and this thread's table rows */
static void mrec_install(thr_t *th, vs_inst *image, const char *who) {
  vs_inst **R = mr_inst[th->tid] = zalloc((size_t) mr_n, sizeof *R);
  char *why = NULL;
  int64_t a[MAXARG] = {0};
  for (int i = 0; i < mr_n; i++) {
    const module *m = mr[i].mod;
    mrec_ctx c = {image, &mr[i]};
    if (!(R[i] = inst_new(m, &th->vt, mrec_bind, &c, &why))) mdie(1, who, why);
    vs_ref init = {vs_sigcode(":"), (void *) m->d->init, R[i]};
    if (m->d->init && !pcall(th, &init, a, NULL, &why)) mdie(1, mr[i].name, why);
  }
  for (uint32_t i = 0; i < mr_nlate; i++) {
    const mrec_t *r = &mr[mr_late[i].rec];
    uint32_t to = r->bind[mr_late[i].at].ix;
    R[mr_late[i].rec]->fimp[mrec_kidx(r->mod->d, mr_late[i].at)] = *func_ref(mr[to].mod, R[to], (uint32_t) mr[to].entry);
  }
  vs_table *t = image->tables[export_find(mmod, "tbl")->index];
  uint32_t need = 4 * (uint32_t) mr_rows;
  if (t->size < need && vs_table_grow(image, t, need - t->size, NULL) < 0) mdie(1, who, "the table does not grow to the program's rows");
  for (int i = 0; i < mr_n; i++) {
    if (!mrec_isfn(&mr[i])) continue;
    int argc = (mr[i].arity & 65535) - 64 - mr[i].caps, closure = mrec_isclosure(&mr[i]);
    for (int k = 0; k < 4; k++) {
      /* a closure's arities share its row: an entry is the one of that count (4 to 8 arguments come packed, through invoke.d1:
       * boot.vs $lk_rowfill), and any of them answers a count none has with the arity error */
      const vs_ref **e = &t->e[4 * (uint32_t) mr[i].row + (uint32_t) k];
      if (closure && *e && argc != k && !(k == 1 && argc >= 4 && argc <= 8)) continue;
      char nm[12];
      snprintf(nm, sizeof nm, "invoke.d%d", k);
      int x = mrec_export(mr[i].mod, nm);
      if (x >= 0) *e = func_ref(mr[i].mod, R[i], (uint32_t) x);
    }
  }
}
/* the mutable globals of main's instances, the image's and each record's: written to MX for the snapshot, or set from it */
static void mrec_globals(const module *m, vs_inst *I) {
  const vsmod_desc *d = m->d;
  for (uint32_t g = d->nglobals_imported; g < d->nglobals; g++)
    if (d->gsigs[g][1] == 'm') {
      uint64_t *s = I->globals + (g - d->nglobals_imported);
      if (MX_IN) *s = mx_get();
      else mx_put(*s);
    }
}
/* what the host holds of a program whose first `from` records have run, into MX: `from`, their rows, the answers, the globals */
static void mrec_keep(vs_inst *image, int from) {
  MXN = 0;
  mx_put((uint64_t) from);
  mx_put(mr_nans);
  for (int i = 0; i < from; i++) mx_put((uint32_t) mr[i].row);
  for (uint32_t i = 0; i < mr_cans; i++)
    if (mr_ans[i].used) {
      mx_put(mr_ans[i].a);
      mx_put(mr_ans[i].b);
      mx_put((uint32_t) mr_ans[i].v);
    }
  mrec_globals(mmod, image);
  for (int i = 0; i < from; i++) mrec_globals(mr[i].mod, mr_inst[0][i]);
}
/* and out of it, before the memory is asked for anything: all but the records' globals, which mrec_took sets once they are installed */
static void mrec_take(vs_inst *image) {
  mx_from = (int) mx_get();
  uint32_t n = (uint32_t) mx_get();
  if (mx_from < 0 || mx_from > mr_n) mdie(1, "snapshot: not this program's", NULL);
  mx_row = zalloc((size_t) mx_from + 1, sizeof *mx_row);
  for (int i = 0; i < mx_from; i++) mx_row[i] = (int32_t) mx_get();
  while (n--) {
    uint64_t a = mx_get(), b = mx_get();
    manswer_is(manswer_at(a, b), (int32_t) mx_get());
  }
  mrec_globals(mmod, image);
}
static void mrec_took(void) { for (int i = 0; i < mx_from; i++) mrec_globals(mr[i].mod, mr_inst[0][i]); }
/* the program run from its record i on, up to record `to`, on main -> as mcall. to = mr_n + 2: to its end, the records, then the
 * test summary and the exit hook. cur: the word that tells the boot's host which statement runs (HOST_CUR_AT) */
static int mrec_run(thr_t *th, vs_inst *image, int i, int to, volatile int32_t *cur, char **why, int *code) {
  int form_end = mrec_image_fn("vs.core/prog--vs--form-end--0"), at_exit = mrec_image_fn("vs.core/prog--vs--at-exit--0");
  int form = 0;
  for (; i < to; i++) {
    int64_t a[MAXARG] = {0};
    const vs_ref *f = NULL;
    if (i < mr_n) {
      const mrec_t *r = &mr[i];
      if (mrec_isfn(r)) {
        if (!mrec_isclosure(r)) mrec_ask(th, image, "vr-row-record", 1000000 + i, r->row);
        continue;
      }
      form = r->arity;
      if (cur) *cur = i + 1;
      f = func_ref(r->mod, mr_inst[0][i], (uint32_t) r->entry);
    } else if (i == mr_n) {
      for (int k = mr_n; k-- && !f;) {
        size_t n = strlen(mr[k].name);
        if (mrec_isfn(&mr[k]) && mr[k].arity == 64 && n > 16 && !strcmp(mr[k].name + n - 16, "-vs-test-summary"))
          f = func_ref(mr[k].mod, mr_inst[0][k], (uint32_t) mr[k].entry);
      }
    } else f = at_exit < 0 ? NULL : func_ref(mmod, image, (uint32_t) at_exit);
    if (!f) continue;
    th->host.t.exit_code = 0;
    if (pcall(th, f, a, NULL, why) && (i >= mr_n || form_end < 0 || pcall(th, func_ref(mmod, image, (uint32_t) form_end), a, NULL, why))) continue;
    if (!th->host.trapped && *why && !strncmp(*why, "thrown Wasm exception", 21)) {   /* the driver's catch: it reports the throw and exits */
      int64_t t[MAXARG] = {last_exn_word, form};
      free(*why);
      *why = NULL;
      th->host.t.exit_code = 0;
      if (pcall(th, func_ref(mmod, image, export_find(mmod, "vs_trip")->index), t, NULL, why)) { *code = 1; return 2; }
    }
    if (th->host.trapped) return 1;
    if (*why && !strncmp(*why, "thrown Wasm exception", 21)) return 3;
    *code = th->host.t.exit_code;
    return 2;
  }
  return 0;
}
/* the program's records known, and on every thread installed */
static void mrec_ready(thr_t *th, vs_inst *image) {
  long long t0 = now_ns();
  if (!mexported("vs_trip")) mdie(1, "not a module that runs records (no vs_trip)", m_path);
  mrec_know(th, image);
  long long t1 = now_ns();
  pthread_barrier_wait(&mr_known);
  mrec_install(th, image, "main: the program's records");
  if (getenv("VS_MESH_STATS")) {
    int n[MB_NONE + 1] = {0};
    for (uint32_t i = 0; i < mr_calls.n; i++) n[mr_calls.e[i].how]++;
    fprintf(stderr, "vs-embed-native mesh: %d records, %u texts, calls by name: %d the program's, %d VS's own, %d as compiled; begun at %.1f ms, known in %.1f ms, installed in %.1f ms\n",
            mr_n, mr_leaves.n, n[MB_ENTRY], n[MB_FUNC], n[MB_OWN], (t0 - m_t_start) / 1e6, (t1 - t0) / 1e6, (now_ns() - t1) / 1e6);
  }
}
static void *mworker(void *arg) {
  int w = (int) (intptr_t) arg, wid = w + 1;
  thr_t *th = m_thr[wid];
  thread_enter(th);
  BRIDGE_MUTE = 1;   /* the bridge is main's (THE HOST, mesh_main) */
  char who[64], *why = NULL;
  int code = 0;
  snprintf(who, sizeof who, "worker %d: cannot start", wid);
  vs_inst *I = minst_new(th, who);
  int32_t a = wid;
  if (mcall(th, I, "vs_mesh_set_worker_id", &a, 1, NULL, &why, &code)) mdie(1, who, why);
  for (int i = 0; i < m_nsetters; i++) {
    if (m_no_alloc && !strcmp(m_setters[i], "alloc_set_current_thread_id")) continue;
    if (!mexported(m_setters[i])) continue;
    a = !strcmp(m_setters[i], "alloc_set_current_thread_id") ? wid + 1 : wid;
    if (mcall(th, I, m_setters[i], &a, 1, NULL, &why, &code)) mdie(1, who, why);
  }
  pthread_barrier_wait(&m_ready);
  pthread_barrier_wait(&m_go);
  if (mr_list) {
    pthread_barrier_wait(&mr_known);
    mrec_install(th, I, who);
  }
  int32_t args[2] = {(int32_t) m_tcb_base, w}, st = 0;
  int k = mcall(th, I, "vs_worker_loop", args, 2, &st, &why, &code);
  char m[96];
  if (k == 1) { mtrap_frames(th); snprintf(m, sizeof m, "worker %d trapped", wid); mdie(134, m, why); }
  if (k == 2) { snprintf(m, sizeof m, "worker %d called proc_exit(%d)", wid, code); mdie(code ? code : 1, m, NULL); }
  if (k == 3) { snprintf(m, sizeof m, "worker %d failed", wid); mdie(1, m, why); }
  if (st) {
    fprintf(stderr, "vs-mesh: crash: worker %d: the globals image main published does not match this module (vs_worker_loop status %d)\n", wid, st);
    _exit(1);
  }
  pthread_mutex_lock(&m_done_mu);
  m_done++;
  pthread_cond_broadcast(&m_done_cv);
  pthread_mutex_unlock(&m_done_mu);
  return NULL;
}
/* THE CUT: how many of the forms before the program's own a snapshot may hold, kept beside it: the number, then the dep whose
 * change last kept a snapshot from being used. No file: all of them (-1) */
static int32_t mcut_read(const char *snap, char *dep, size_t cap) {
  char p[4500], b[4200];
  int32_t n = -1;
  dep[0] = 0;
  snprintf(p, sizeof p, "%s.cut", snap);
  FILE *f = fopen(p, "rb");
  if (!f) return -1;
  size_t k = fread(b, 1, sizeof b - 1, f);
  fclose(f);
  b[k] = 0;
  char *nl = strchr(b, '\n');
  if (!nl || sscanf(b, "%d", &n) != 1) return -1;
  nl[1 + strcspn(nl + 1, "\n")] = 0;
  snprintf(dep, cap, "%s", nl + 1);
  return n;
}
static void mcut_write(const char *snap, int32_t n, const char *dep) {
  char p[4500], tmp[4600];
  snprintf(p, sizeof p, "%s.cut", snap);
  snprintf(tmp, sizeof tmp, "%s.%d.tmp", p, (int) getpid());
  FILE *f = fopen(tmp, "wb");
  if (!f) return;
  fprintf(f, "%d\n%s\n", n, strchr(dep, '\n') ? "" : dep);
  if (fclose(f) || rename(tmp, p)) unlink(tmp);
}
/* THE PRIMER: a boot that touched the host in form n leaves no snapshot of itself, so this same launch is started once more
 * in the background, silent: it boots to form n, keeps the snapshot and ends before any later form. All it does is what the
 * forms before n do, which is to compute and read files (VS_MESH_PRIME=0: no primer, the next launch keeps the snapshot) */
static char **m_argv;
static int m_prime;
static void mprime(void) {
#ifndef _WIN32
  char self[4300], *e = getenv("VS_MESH_PRIME");
  if (m_prime || (e && !strcmp(e, "0"))) return;
  ssize_t k = vs_self_exe(self, sizeof self - 1);
  if (k <= 0) return;
  self[k] = 0;
  size_t n = 0;
  while (environ[n]) n++;
  char **ev = malloc((n + 2) * sizeof *ev);
  if (!ev) return;
  memcpy(ev, environ, n * sizeof *ev);
  ev[n] = (char *) "VS_MESH_PRIME=1";
  ev[n + 1] = NULL;
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
  posix_spawn_file_actions_addopen(&fa, 1, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addopen(&fa, 2, "/dev/null", O_WRONLY, 0);
  pid_t pid;
  posix_spawn(&pid, self, &fa, NULL, m_argv, ev);
  posix_spawn_file_actions_destroy(&fa);
  free(ev);
#endif
}
#ifndef _WIN32
/* THE FIRST RECORDS: a program's boot is the run of its first k records, and its snapshot is named by them: k and the hash of their
 * lines, <module>-p<k>-<hash>-snap3-<environment>.snap. What stands after them in the run list is none of the boot's, so every
 * program that begins with the same records starts from it: the one that was edited, another over the same libraries.
 * MEASURED before (2026-12-31, usermanager, 10,922 records, its boot the first 7,956, all of them its libraries'): the name was of
 * the whole list, so the launch after an edit of one function ran them again, 12 of its 30 s */
enum { MFIRST_MAX = 64 };
/* the hash of the list's first k[j] records, for each j */
static void mfirst_keys(int n, const int *k, char (*key)[17]) {
  FILE *f = fopen(mr_list, "r");
  char *l = NULL, hex[65];
  size_t cap = 0;
  int at = 0;
  sha256_t s;
  if (!f) mdie(1, "cannot read the run list", mr_list);
  sha_init(&s);
  for (;;) {
    for (int j = 0; j < n; j++)
      if (k[j] == at) {
        sha256_t t = s;
        sha_hex(&t, hex);
        snprintf(key[j], 17, "%.16s", hex);
      }
    do if (getline(&l, &cap, f) <= 0) { free(l); fclose(f); return; }
    while (!strncmp(l, "objects ", 8) || !strcmp(l, "program\n"));
    sha_add(&s, (const uint8_t *) l, strlen(l) + 1);
    at++;
  }
}
/* the kept boot of the most of this program's first records, at most `most` -> how many, their hash in key; -1: none */
static int mfirst_find(const char *ek, int most, char key[17]) {
  int k[MFIRST_MAX], n = 0, got = -1;
  char h[MFIRST_MAX][17], want[MFIRST_MAX][17], tail[40];
  size_t l = strlen(m_sha), t = (size_t) snprintf(tail, sizeof tail, "-snap3-%s", ek);
  DIR *d = opendir(m_dir);
  if (!d) return -1;
  for (struct dirent *e; n < MFIRST_MAX && (e = readdir(d));) {
    const char *p = e->d_name;
    int c = 0, at = 0;
    size_t z = strlen(p);
    if (strncmp(p, m_sha, l) || strncmp(p + l, "-p", 2) || z < 5 || strcmp(p + z - 5, ".snap")) continue;
    if (sscanf(p + l + 2, "%d-%16[0-9a-f]%n", &c, h[n], &at) < 2 || !at || strncmp(p + l + 2 + at, tail, t) || c < 1 || c > most) continue;
    k[n++] = c;
  }
  closedir(d);
  if (!n) return -1;
  mfirst_keys(n, k, want);
  for (int j = 0; j < n; j++) if (k[j] > got && !strcmp(h[j], want[j])) { got = k[j]; memcpy(key, h[j], 17); }
  return got;
}
/* the name of the boot of its first k records; key: their hash, when it is known */
static void mfirst_name(char *out, size_t cap, const char *ek, int k, const char *key) {
  char h[1][17];
  if (!key) mfirst_keys(1, &k, h), key = h[0];
  snprintf(out, cap, "%s/%s-p%d-%s-snap3-%s.snap", m_dir, m_sha, k, key, ek);
}
#endif
static char m_cutp[4400];   /* the boot whose .cut is this program's: its own list's, whatever the snapshot is named by */
/* ONE KEPT BOOT A PROGRAM: a boot that had to be run again leaves another snapshot (60 to 120 MB on disk), and the one before it is of a
 * text that is gone (another program that began with the same records runs its boot once more). The run list's neighbour `<run list>.snap` names the program's last, `<its name less what it was given>\n<its
 * file>\n`; the one it named before goes, with its .given and .cut. A launch that runs from it has it mapped and keeps its pages */
static void msnap_one(const char *snap, const char *file) {
  char p[4400], tmp[4430], old[2][4400] = {"", ""}, q[4420];
  snprintf(p, sizeof p, "%.4390s.snap", mr_list);
  FILE *f = fopen(p, "r");
  if (f) {
    for (int i = 0; i < 2 && fgets(old[i], sizeof old[i], f); i++) old[i][strcspn(old[i], "\n")] = 0;
    fclose(f);
  }
  if (!strcmp(old[0], snap) && !strcmp(old[1], file)) return;
  snprintf(tmp, sizeof tmp, "%s.%d", p, (int) getpid());
  if (!(f = fopen(tmp, "w"))) return;
  fprintf(f, "%s\n%s\n", snap, file);
  if (fclose(f) || rename(tmp, p)) { unlink(tmp); return; }
  if (old[1][0] && strcmp(old[1], file)) unlink(old[1]);
  if (old[0][0] && strcmp(old[0], snap)) {
    snprintf(q, sizeof q, "%s.given", old[0]), unlink(q);
    snprintf(q, sizeof q, "%s.cut", old[0]), unlink(q);
  }
}
/* THE BOOT of `snap` ended before any form it was not to run: its snapshot kept, or why none is and where the next one stops */
static void msettle(const char *snap, char *snapg, size_t cap) {
  const char *no = HOST_TOUCHED ? HOST_TOUCHED : mtasks_posted() ? "a task given to a worker" : hfds_open() ? "a file left open" : NULL;
  HOST_BOOT = 0;
#ifndef _WIN32
  if (HOST_GIVEN[0]) {   /* a primed boot, or a second launch's, reads the same: both names are settled here */
    char gk[17];
    size_t l = strlen(snap) - 5;   /* less ".snap" */
    mgiven_write(snap);
    mgiven_key(gk);
    snprintf(snapg, cap, "%.*s-%s.snap", (int) l, snap, gk);
  }
#endif
  if (!no) {
    msnap_write(snapg[0] ? snapg : snap);
#ifndef _WIN32
    if (mr_list) msnap_one(snap, snapg[0] ? snapg : snap);
#endif
  }
  else if (getenv("VS_MESH_STATS")) fprintf(stderr, "vs-embed-native mesh: no snapshot kept: %s, form %d\n", no, HOST_CUT);
  if (HOST_TOUCHED && HOST_CUT >= 0) { mcut_write(m_cutp[0] ? m_cutp : snap, HOST_CUT, HDEP_OFF[0] ? HDEP_OFF : m_changed); mprime(); }
  if (m_prime) _exit(0);
}
static void *mrun_main(void *arg) {
  (void) arg;
  thr_t *th = m_thr[0];
  thread_enter(th);
  vs_inst *I = minst_new(th, "main: cannot start");
  pthread_barrier_wait(&m_ready);
  char *why = NULL;
  int code = 0;
  int32_t n = m_nworkers;
  m_t_inst = now_ns();
  const char *snap = getenv("VS_MESH_SNAP");
  int first = -1, most = -1;   /* THE FIRST RECORDS the snapshot in use is of; those the program's own is to be of */
  char cutdep[4096] = "";
  int32_t cut = -1;
  char ek[17], snapp[4400], snapg[4400] = "";   /* snapg: the snapshot of a boot that read what it was given (HOST_GIVEN) */
  if ((snap && !strcmp(snap, "0")) || mboot_encrypts()) snap = NULL;
  else if (!(snap && *snap)) {
    snap = NULL;
    if (m_sha[0] && m_dir[0] && mkdirs_m(m_dir)) {
      mboot_env_key(ek);
#ifdef _WIN32   /* THE PACKED SNAPSHOT (snap3p, msnap_write_packed); the mapped view's own (snap2s, sparse) when it is on */
      snprintf(snapp, sizeof snapp, "%s/%s-%s-%s.snap", m_dir, m_sha, msnap_view_on() ? "snap2s" : "snap3p", ek);
#else
      snprintf(snapp, sizeof snapp, "%s/%s-snap3-%s.snap", m_dir, m_sha, ek);
      if (mr_list) {
        char key[17];
        snprintf(m_cutp, sizeof m_cutp, "%s/%s-%s-snap3-%s.snap", m_dir, m_sha, mr_key, ek);
        cut = mcut_read(m_cutp, cutdep, sizeof cutdep);
        most = cut >= 0 && cut < mr_own ? cut : mr_own;
        first = mfirst_find(ek, most, key);
        mfirst_name(snapp, sizeof snapp, ek, first < 0 ? most : first, first < 0 ? NULL : key);
      }
      {
        char gk[17];
        mgiven_read(snapp);
        mgiven_key(gk);
        if (HOST_GIVEN[0]) snprintf(snapg, sizeof snapg, "%.*s-%s.snap", (int) strlen(snapp) - 5, snapp, gk);
      }
#endif
      snap = snapp;
    }
  }
  int split = snap && mexported("vs_boot") && mexported("vs_run") && mexported("vs_restore");
#ifdef _WIN32
  int recs = 0;   /* the packed snapshot has no tail for what the host holds: the core's own boot is kept, as without records */
#else
  int recs = split && mr_list;
#endif
  int restored = 0;
  if (split) { long long a = now_ns(); restored = msnap_map(snapg[0] ? snapg : snap);
    if (restored && salt_fresh(mbase())) mdie(71, "snapshot: no entropy for this launch's salt", strerror(errno));
    if (restored) m_t_snap_ms = (now_ns() - a) / 1e6; }
  if (mcall(th, I, "vs_thread_init", &n, 1, NULL, &why, &code)) mdie(1, "main: vs_thread_init", why);
  m_t_init = now_ns();
  pthread_barrier_wait(&m_go);
  int k;
  volatile int32_t *stop = (volatile int32_t *) (mbase() + m_tcb_base + m_tcb_size - 16);   /* STOP, CUR, START (boot.vs $lk_mesh_forms) */
  if (split && !restored) {
#ifndef _WIN32
    if (most < 0) cut = mcut_read(snap, cutdep, sizeof cutdep);
    else if (first >= 0 && first != most) { mfirst_name(snapp, sizeof snapp, ek, most, NULL); snapg[0] = 0; }   /* what that boot read is not so now */
    first = -1;
#endif
    if (m_changed[0]) {
      if (!strcmp(cutdep, m_changed)) snprintf(HDEP_OFF, sizeof HDEP_OFF, "%s", cutdep);
      else mcut_write(m_cutp[0] ? m_cutp : snap, cut, m_changed);
    }
    stop[0] = recs ? -1 : cut;   /* the core's own forms all run; the cut is the records' */
    HOST_FORM_AT = (uint32_t) (m_tcb_base + m_tcb_size - 12);
    HOST_CUR_AT = recs ? 0 : HOST_FORM_AT;
    HOST_BOOT = 1;
  }
  if (!split) k = mcall(th, I, "_start", NULL, 0, NULL, &why, &code);
  else {
    k = mcall(th, I, restored ? "vs_restore" : "vs_boot", NULL, 0, NULL, &why, &code);
    if (k == 0 && !restored && !recs) msettle(snap, snapg, sizeof snapg);
    if (!recs) {
      HOST_BOOT = 0;
      if (m_prime) _exit(0);
    }
    if (k == 0 && !(recs && restored)) { free(why); why = NULL; k = mcall(th, I, "vs_run", NULL, 0, NULL, &why, &code); }
  }
  if (mr_list && k == 0) {   /* THE PROGRAM'S RECORDS; its boot is its libraries' statements, run under the snapshot's rules */
    int from = 0;
    free(why);
    why = NULL;
    if (recs && restored) {
      MX_IN = 1;
      mrec_take(I);
      from = mx_from;
      if (getenv("VS_MESH_STATS")) fprintf(stderr, "vs-embed-native mesh: from the kept boot of the first %d of %d records\n", from, mr_n);
    }
    else if (recs) from = most >= 0 ? most : mr_own;
    mrec_ready(th, I);
    if (recs && restored) mrec_took();
    else if (recs) {
      stop[1] = 0;
      if (!HOST_TOUCHED) HOST_CUR_AT = (uint32_t) (m_tcb_base + m_tcb_size - 12);
      k = mrec_run(th, I, 0, from, &stop[1], &why, &code);
      if (k == 0) { mrec_keep(I, from); msettle(snap, snapg, sizeof snapg); }
      HOST_BOOT = 0;
      if (m_prime) _exit(0);
    }
#ifndef _WIN32
    if (recs && restored) {
      /* another program's boot, or this one's before an edit, that ends before this one's own may: the records between are run
       * under the boot's rules, so the next launch starts after them too. Where the first of them is what ended that boot, the
       * kept one stays this program's (HOST_CUT == from: nothing to make again) */
      if (k == 0 && from < most) {
        stop[1] = 0;
        HOST_BOOT = 1;
        HOST_CUR_AT = HOST_FORM_AT = (uint32_t) (m_tcb_base + m_tcb_size - 12);
        MX_IN = 0;
        k = mrec_run(th, I, from, most, &stop[1], &why, &code);
        if (k == 0) {
          if (HOST_TOUCHED && HOST_CUT == from) { mcut_write(m_cutp, from, ""); HOST_BOOT = 0; }
          else {
            mfirst_name(snapp, sizeof snapp, ek, most, NULL);
            mrec_keep(I, most);
            msettle(snapp, snapg, sizeof snapg);
          }
        }
        HOST_BOOT = 0;
        from = most;
      }
      if (m_prime) _exit(0);
    }
#endif
    if (k == 0) k = mrec_run(th, I, from, mr_n + 2, NULL, &why, &code);
  }
  fflush(stdout);
  if (k == 0) m_main_rc = 0;
  else if (k == 2) m_main_rc = code;
  else if (k == 1) { fprintf(stderr, "vs-mesh: crash: main trapped: %s\n", why ? why : "wasm trap"); mtrap_frames(th); m_main_rc = 134; }
  else { fprintf(stderr, "vs-mesh: crash: main failed: %s\n", why ? why : "error"); m_main_rc = 1; }
  free(why);
  m_t_main_end = now_ns();
#ifdef _WIN32   /* no grace (below): the answer is out, so the process ends here — not after the guest's shutdown and this
                 * thread's teardown (a 1 GB stack: 12.8 ms between main_end and exit in Actions run 46609241988) */
  if (!(getenv("VS_MESH_GRACE") && !strcmp(getenv("VS_MESH_GRACE"), "1"))) {
    if (getenv("VS_MESH_STATS"))
      fprintf(stderr, "vs-embed-native mesh: stats module %.1f setup %.1f threads %.1f inst+ready %.1f thread_init %.1f main_end %.1f ms workers=%d snap-map %.2f ms view %d split %d memo %d (exit now)\n",
              (m_t_mod - m_t_start) / 1e6, (m_t_prespawn - m_t_start) / 1e6, (m_t_threads - m_t_start) / 1e6, (m_t_inst - m_t_start) / 1e6,
              (m_t_init - m_t_start) / 1e6, (m_t_main_end - m_t_start) / 1e6, m_nworkers, m_t_snap_ms, m_snap_view, m_split, m_obj_memo);
    fflush(stdout);
    fflush(stderr);
    _exit(m_main_rc);
  }
#endif
  if (!mexported("vs_mesh_shutdown") || mcall(th, I, "vs_mesh_shutdown", NULL, 0, NULL, &why, &code))
    __atomic_store_n((uint32_t *) (mbase() + m_tcb_base + 4), 1u, __ATOMIC_SEQ_CST);
  return NULL;
}
#ifdef _WIN32
/* THE OBJECT'S MEMO (Windows): mmodule_object asks vs-aot --build for the module's object every launch — a second
 * process and a hash of the module (3 MB: the 9.3 ms "module" phase of Actions run 46605406111, Windows' CreateProcess
 * its most). The answer is memoised by the module's and the engine's signatures (size and mtime-ns each: Windows' stat
 * has no inode), and used while that object is there; any change asks vs-aot again. */
static void mobject_memo(const char *path, char *so, size_t cap) {
  struct stat se;
  const char *home = getenv("HOME"), *cd = getenv("VS_MESH_CWASM_DIR");
  char dir[4200], memo[4600], eng[4200];
  snprintf(eng, sizeof eng, "%s.exe", engine_path);
  if (!m_sha[0] || (stat(eng, &se) && stat(engine_path, &se))) { mmodule_object(path, so, cap); return; }
  if (cd && *cd) snprintf(dir, sizeof dir, "%s/memo", cd);
  else snprintf(dir, sizeof dir, "%s/.cache/vs-hosts/vs-embed-native-mesh/memo", home ? home : ".");
  /* keyed by the module's CONTENT (m_sha, mmodule_key: itself memoised by the file's signature), not its mtime: Actions
   * run 46615806336 wrote the memo at the module's mtime .773162100 and found it at .824849500 (the same 3033819
   * bytes, touched after the first run), and the second run asked vs-aot --build (module 48.6 ms) */
  snprintf(memo, sizeof memo, "%s/objs-%s-%lld-%lld.%09ld", dir, m_sha, (long long) se.st_size,
           (long long) se.st_mtim.tv_sec, se.st_mtim.tv_nsec);
  FILE *m = fopen(memo, "rb");
  if (m) {
    size_t k = fread(so, 1, cap - 1, m);
    fclose(m);
    so[k] = 0;
    so[strcspn(so, "\r\n")] = 0;
    if (*so && access(so, R_OK) == 0) { m_obj_memo = 1; return; }
  }
  if (getenv("VS_MESH_STATS")) fprintf(stderr, "vs-embed-native mesh: object memo miss %s\n", memo);
  mmodule_object(path, so, cap);
  if (mkdirs_m(dir)) {
    char tmp[4700];
    snprintf(tmp, sizeof tmp, "%s.%d.tmp", memo, (int) getpid());
    FILE *f = fopen(tmp, "wb");
    if (f) { fprintf(f, "%s\n", so); if (fclose(f) || rename(tmp, memo)) unlink(tmp); }
  }
}
#endif
static void musage(void) {
  fprintf(stderr, "usage: vs-embed-native mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [--records <run list>] [-- program args...]\n");
  exit(2);
}

/* argv[0] is "mesh" */
static int mesh_main(int argc, char **argv) {
  m_t_start = now_ns();
  m_argv = argv - (strcmp(argv[0], "mesh") == 0);
  m_prime = getenv("VS_MESH_PRIME") && !strcmp(getenv("VS_MESH_PRIME"), "1");
  if (m_prime) { unsetenv("VS_MESH_PRIME"); if (nice(10) == -1) {} }   /* unset: the guest's environment is the launch's own */
  QUIET_TRAPS = 1;
  if (argc < 2 || !strcmp(argv[1], "-h") || !strcmp(argv[1], "--help")) musage();
  const char *path = argv[1];
  m_path = path;
  const char **pav = malloc(sizeof(char *) * (size_t) (argc + 1));
  int pac = 0;
  pav[pac++] = "program";
  for (int i = 2; i < argc; i++) {
    if (!strcmp(argv[i], "--workers") && i + 1 < argc) m_nworkers = atoi(argv[++i]);
    else if (!strcmp(argv[i], "--no-alloc-id")) m_no_alloc = 1;
    else if (!strcmp(argv[i], "--records") && i + 1 < argc) mr_list = argv[++i];
    else if (!strcmp(argv[i], "--")) { for (int j = i + 1; j < argc; j++) pav[pac++] = argv[j]; break; }
    else { fprintf(stderr, "vs-mesh: unknown argument: %s\n", argv[i]); musage(); }
  }
  pav[pac] = NULL;
  if (m_nworkers < 1 || m_nworkers > MESH_MAXW) { fprintf(stderr, "vs-mesh: --workers must be 1..%d\n", MESH_MAXW); musage(); }
  {
    ssize_t k = vs_self_exe(self_dir, sizeof self_dir);
    if (k <= 0) mdie(1, "cannot find this executable's directory", NULL);
    self_dir[k] = 0;
    char *sl = strrchr(self_dir, '/');
    if (sl) *sl = 0;
    if (!engine_path[0]) snprintf(engine_path, sizeof engine_path, "%s/vs-aot", self_dir);
  }
  mload_sidecar(path);
  char so[4600];
#ifdef _WIN32
  mmodule_key(path);   /* first: the object's memo is keyed by the module's content */
  mobject_memo(path, so, sizeof so);
#else
  mmodule_object(path, so, sizeof so);
  mmodule_key(path);
#endif
#ifdef _WIN32
  /* THE FIRST RUN'S PRIMING (vs.c eval_certify_after, Windows): this module's boot snapshot, when there is one, read
   * through once so the next launch maps it from memory rather than a cold disk (Actions run 46614644827: the second
   * run's snapshot map 2514.66 ms, every later one 9-16 ms). Bytes are read, nothing is run or kept. */
  if (getenv("VS_MESH_PRECOMPILE_ONLY") && m_sha[0] && m_dir[0]) {
    char ek[17], sp[4400];
    mboot_env_key(ek);
    snprintf(sp, sizeof sp, "%s/%s-%s-%s.snap", m_dir, m_sha, msnap_view_on() ? "snap2s" : "snap3p", ek);
    FILE *sf = fopen(sp, "rb");
    if (sf) {
      static char sb[1 << 20];
      while (fread(sb, 1, sizeof sb, sf) == sizeof sb) {}
      fclose(sf);
    }
  }
#endif
  if (getenv("VS_MESH_PRECOMPILE_ONLY")) return 0;
  mmod = module_open(so);
  if (!mmod) mdie(1, "cannot load the module's native object", so);
  if (mr_list) mrec_read();
  long long t_mod = now_ns();
#ifdef _WIN32
  m_t_mod = t_mod;
#endif
  if (!(mshm = memory_new((uint32_t) m_mem_initial, (uint32_t) m_mem_maximum, 1))) mdie(1, "shared memory", NULL);
  img_mem = mshm;   /* an uncaught exception's word is read in this memory (exn_text) */
#ifdef _WIN32
  if (msnap_view_on() && (m_split = vs_window_split(mbase(), (size_t) VSMOD_WINDOW, MESH_SPLIT, msize())) < 0)
    mdie(1, "the memory window was lost splitting it (nothing ran on it)", NULL);
#endif
  if (!mgrow_to((uint64_t) (m_tcb_base + m_tcb_size))) mdie(1, "grow", NULL);
#ifdef MADV_HUGEPAGE   /* Linux transparent huge pages; no such advice on macOS */
  if (getenv("VS_MESH_THP") && !strcmp(getenv("VS_MESH_THP"), "1")) {
    size_t len = (size_t) m_mem_maximum * 65536;
    uintptr_t a = (uintptr_t) mbase() & ~(uintptr_t) (2 * 1024 * 1024 - 1);
    if (madvise((void *) a, len + ((uintptr_t) mbase() - a), MADV_HUGEPAGE) && getenv("VS_MESH_STATS"))
      fprintf(stderr, "vs-embed mesh: madvise(MADV_HUGEPAGE) refused: %s\n", strerror(errno));
  }
#endif
  mdb_on = !getenv("VS_MESH_MMAP") || strcmp(getenv("VS_MESH_MMAP"), "0");
  mdb_populate = getenv("VS_MESH_MMAP_POPULATE") && !strcmp(getenv("VS_MESH_MMAP_POPULATE"), "1");
  if (mdb_on) {   /* THE DOORBELL: the memory at its maximum (the page must exist), the version word, the environment */
    if (!mgrow_to((uint64_t) m_mem_maximum * 65536)) mdie(1, "grow to the doorbell page", NULL);
    if (msize() < (size_t) MESH_DOORBELL + 65536) mdb_on = 0;
    else {
      *(volatile int32_t *) (mbase() + MESH_DOORBELL + 52) = 1;
      setenv("VS_EVE_DOORBELL", "2147418112", 1);
    }
  }
  /* WASI: the arguments, the whole environment (as wasmtime's inherit_env), stdio and the guest's "/" */
  H.argc = pac;
  H.argv = (char **) pav;
  for (char **e = environ; *e; e++) genv_set(*e);
  for (int k = 0; k < 3; k++) FD[k] = (wfd) {1, k, 0, 0};
  /* THE HOST: the vs.host bridge on main's fd 1 / fd 0, as vs-load's --host serves it (vs-bridge.h) — the host `vs run`
   * gives a program (docs/architecture.md §Host capabilities: native, proc net fetch timer sql). MEASURED before
   * (2026-12-18 7:15 AM ET, usermanager-example under `vs run`): the mesh announced nothing, and its server's first
   * op threw `no host serves op family :net` (its database's, `:sql`). VS_MESH_HOST=0 runs it hostless. */
  if (!getenv("VS_MESH_HOST") || strcmp(getenv("VS_MESH_HOST"), "0")) {
    BRIDGE = 1;
    signal(SIGPIPE, SIG_IGN);   /* a write to a closed pipe or socket answers EPIPE, as under vs-load --host */
    proc_tree_arm();            /* the subreaper of what the proc family starts: THE TREE (vs-bridge.h) */
    genv_set("VS_HOST=native");
    genv_set("VS_HOST_OPS=proc,net,fetch,timer,sql,java");
  }
  {
    const char *pre = getenv("VS_MESH_PREOPEN");
    if (!pre || !*pre) pre = "/";
    int h = open(pre, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (h < 0) mdie(1, "cannot preopen the guest's /", strerror(errno));
    FD[fdnew(h, 1)].pre = "/";
  }
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = on_fault;
  sa.sa_flags = SA_ONSTACK | SA_SIGINFO | SA_NODEFER;
  sigaction(SIGSEGV, &sa, 0);
  sigaction(SIGBUS, &sa, 0);
  for (int t = 0; t <= m_nworkers; t++) {
    if (!(m_thr[t] = calloc(1, sizeof(thr_t)))) mdie(1, "out of memory", NULL);
    m_thr[t]->tid = t;
  }
#ifdef _WIN32
  m_t_prespawn = now_ns();
  if (mdb_on) mspawn_win(mdb_thread, NULL);
  pthread_barrier_init(&m_ready, NULL, (unsigned) m_nworkers + 1);
  pthread_barrier_init(&m_go, NULL, (unsigned) m_nworkers + 1);
  pthread_barrier_init(&mr_known, NULL, (unsigned) m_nworkers + 1);
  for (int w = 0; w < m_nworkers; w++) mspawn_win(mworker, (void *) (intptr_t) w);
  HANDLE mt = mspawn_win(mrun_main, NULL);
  m_t_threads = now_ns();
  WaitForSingleObject(mt, INFINITE);
#else
  if (mdb_on) spawn_big(mdb_thread, NULL);
  pthread_barrier_init(&m_ready, NULL, (unsigned) m_nworkers + 1);
  pthread_barrier_init(&m_go, NULL, (unsigned) m_nworkers + 1);
  pthread_barrier_init(&mr_known, NULL, (unsigned) m_nworkers + 1);
  for (int w = 0; w < m_nworkers; w++) spawn_big(mworker, (void *) (intptr_t) w);
  pthread_t mt = spawn_big(mrun_main, NULL);
  pthread_join(mt, NULL);
#endif
#ifdef _WIN32   /* no grace on Windows: main's answer is out and flushed, and the process ends as wasmtime's does when main
                 * returns (the workers' own exit — shutdown's wake, page release, thread teardown — was 32 ms of a 55.6 ms
                 * warm mesh: Actions run 46608320609, main_end 23.6, exit 55.6). VS_MESH_GRACE=1 waits as POSIX does. */
  long long deadline = now_ns() + (getenv("VS_MESH_GRACE") && !strcmp(getenv("VS_MESH_GRACE"), "1") ? MESH_GRACE_NS : 0);
#else
  long long deadline = now_ns() + MESH_GRACE_NS;
#endif
  pthread_mutex_lock(&m_done_mu);
  while (m_done < m_nworkers) {
    long long r = deadline - now_ns();
    if (r <= 0) break;
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    long long ns = ts.tv_nsec + (r < 50000000LL ? r : 50000000LL);
    ts.tv_sec += ns / 1000000000LL;
    ts.tv_nsec = ns % 1000000000LL;
    pthread_cond_timedwait(&m_done_cv, &m_done_mu, &ts);
  }
  pthread_mutex_unlock(&m_done_mu);
  if (getenv("VS_MESH_STATS"))
    fprintf(stderr, "vs-embed-native mesh: stats module %.1f inst+ready %.1f thread_init %.1f main_end %.1f exit %.1f ms workers=%d snap-map %.2f ms\n",
            (t_mod - m_t_start) / 1e6, (m_t_inst - m_t_start) / 1e6, (m_t_init - m_t_start) / 1e6,
            (m_t_main_end - m_t_start) / 1e6, (now_ns() - m_t_start) / 1e6, m_nworkers, m_t_snap_ms);
  if (BRIDGE) proc_signal_kids(SIGINT, SIGKILL);   /* the proc family's children end with the program, as vs-load's */
  fflush(stdout);
  fflush(stderr);
  _exit(m_main_rc);
}
