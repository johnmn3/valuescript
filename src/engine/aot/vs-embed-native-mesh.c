/*
 * vs-embed-native-mesh.c — `vs-embed-native mesh`: the worker mesh on the native embedder. src/term/hosts/c/mesh.c's
 * protocol (`vs-embed mesh`, THE MESH PROTOCOL of toolchain/wasm-threads/transform.py, which vs-mesh and mesh.mjs also serve)
 * with wasmtime replaced by the ABI-3 module runtime (vsmod.h, vs-load.c) this embedder already runs its session on.
 * Included by vs-embed-native.c (its threads, protected calls, trap rows and fault handler are this file's too).
 *
 *   vs-embed-native mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [-- program args...]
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
static int msnap_map(const char *path) {
#ifdef _WIN32
  if (!msnap_view_on()) return msnap_map_packed(path);
#endif
  int fd = open(path, O_RDONLY);
  if (fd < 0) return 0;
  struct stat st;
  if (fstat(fd, &st) || st.st_size <= 0 || (size_t) st.st_size > msize()) { close(fd); return 0; }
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
  void *r = mmap(mbase(), (size_t) st.st_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, 0);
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
/* THE DEFINITIONS MODULE (VS_MESH_DEFS=<dir>: defs.so and defs.leaves; vs.c THE DEFINITIONS ALONE): a program's own definitions, linked by THE
 * LINK's delta (boot.vs $lk_delta) and loaded beside this module instead of the module being linked and compiled again
 * with them in it. Every thread instantiates it over its own instance of this module: `c.f<i>` `c.g<i>` `c.t<i>` are
 * this module's functions, globals and tags BY INDEX (the native object describes every one, so nothing is exported for
 * it), `c.tbl` this thread's table grown to the rows its element segments fill, `c.memory` the one memory. A leaf
 * `l.<k>`, the k-th text of defs.leaves (vs.toolchain.over), is one cell for every thread, written by main at THE LOAD
 * POINT — the program's first open of MDEFS_POINT, the form in front of whatever may call a definition — through the
 * image's own ThreadUnsafeLoadScratch and vs.load.intern (ABI §3; their indices are the file's first line); then `run`, the definitions' forms in order, once. A throw
 * out of a form is `run`'s answer with the high bit set, thrown again here: the program ends as it does on its own throw.
 * No worker calls a definition before main has run the load point: a task is made by main's forms after it. */
#define MDEFS_POINT "vs.load/definitions"
#define MDEFS_TBL_MAX 262144u             /* the ABI's growable table (dynamic-link-abi.md §3, c.tbl) */
static const module *mdefs;
static int m_defs_scratch = -1, m_defs_intern = -1, m_defs_ran;
static uint64_t *m_defs_leaf;             /* a cell for each leaf, by its index in defs.leaves */
static char **m_defs_text;
static uint32_t *m_defs_len, m_defs_n;
static vs_inst *m_main_I, *m_defs_main;
static int mdefs_index(const char *s, uint32_t n, uint32_t *i) {
  char *e;
  unsigned long v = strtoul(s, &e, 10);
  if (!*s || *e || v >= n) return 0;
  *i = (uint32_t) v;
  return 1;
}
static int mdefs_bind(void *ctx, const module *m, vs_inst *D, const vsmod_import *im, uint32_t kidx, char **why) {
  vs_inst *I = ctx;
  const vsmod_desc *d = mmod->d;
  uint32_t i = 0;
  (void) m;
  if (!strcmp(im->module, "l") && im->kind == VSMOD_GLOBAL && mdefs_index(im->name, m_defs_n, &i)) { D->gimp[kidx] = &m_defs_leaf[i]; return 1; }
  if (!strcmp(im->module, "c")) {
    if (im->kind == VSMOD_MEMORY) { D->memories[kidx] = mshm; if (kidx == 0) D->memory = mshm; return 1; }
    if (im->kind == VSMOD_TABLE && !strcmp(im->name, "tbl")) { D->tables[kidx] = I->tables[0]; return 1; }
    if (im->kind == VSMOD_FUNC && im->name[0] == 'f' && mdefs_index(im->name + 1, d->nfuncs, &i) && d->fsigs[i] == vs_sigcode(im->sig)) {
      D->fimp[kidx] = *func_ref(mmod, I, i);
      return 1;
    }
    if (im->kind == VSMOD_GLOBAL && im->name[0] == 'g' && mdefs_index(im->name + 1, d->nglobals, &i) && !strcmp(d->gsigs[i], im->sig)) {
      D->gimp[kidx] = global_slot(mmod, I, i);
      return 1;
    }
    if (im->kind == VSMOD_TAG && im->name[0] == 't' && mdefs_index(im->name + 1, d->ntags, &i)) { D->tags[kidx] = I->tags[i]; return 1; }
  }
  if (asprintf(why, "the definitions' import %s.%s (%s) has no binding", im->module, im->name, im->sig) < 0) *why = strdup("unbound import");
  return 0;
}
/* its module opened and its leaves read, once, before any thread is made. defs.leaves: `vs-defs-v1 <scratch> <intern>
 * <count>` (the image's two loader rows by function index), then `<length>\n<bytes>\n` a leaf (a text may hold a NUL) */
static void mdefs_open(void) {
  const char *dir = getenv("VS_MESH_DEFS");
  if (!dir || !*dir) return;
  char f[4200];
  size_t n = 0, o;
  int at = 0;
  snprintf(f, sizeof f, "%s/defs.leaves", dir);
  char *j = (char *) read_file(f, &n);
  if (!j || !(j = realloc(j, n + 1))) mdie(1, "the definitions have no leaves file", f);
  j[n] = 0;
  if (sscanf(j, "vs-defs-v1 %d %d %u%n", &m_defs_scratch, &m_defs_intern, &m_defs_n, &at) != 3 || j[at] != '\n' || m_defs_n > n ||
      m_defs_scratch < 0 || m_defs_intern < 0 || (uint32_t) m_defs_scratch >= mmod->d->nfuncs || (uint32_t) m_defs_intern >= mmod->d->nfuncs)
    mdie(1, "not a leaves file of this program", f);
  m_defs_text = zalloc(m_defs_n + 1, sizeof *m_defs_text);
  m_defs_len = zalloc(m_defs_n + 1, sizeof *m_defs_len);
  m_defs_leaf = zalloc(m_defs_n + 1, sizeof *m_defs_leaf);
  o = (size_t) at + 1;
  for (uint32_t k = 0; k < m_defs_n; k++) {
    char *e;
    unsigned long len = strtoul(j + o, &e, 10);
    if (e == j + o || *e != '\n' || (size_t) (e + 1 - j) + len >= n) mdie(1, "the definitions' leaves file is cut short", f);
    m_defs_text[k] = e + 1;
    m_defs_len[k] = (uint32_t) len;
    o = (size_t) (e + 1 - j) + len + 1;
  }
  snprintf(f, sizeof f, "%s/defs.so", dir);
  if (!(mdefs = module_open(f))) mdie(1, "cannot load the definitions' native object", f);
}
/* this thread's instance of it, over this thread's instance of the module: its table grown, then its element segments */
static vs_inst *mdefs_inst(thr_t *th, vs_inst *I, const char *who) {
  char *why = NULL;
  vs_table *t = I->tables[0];
  uint32_t need = mdefs->d->ntables_imported ? mdefs->d->table_min[0] : 0;
  if (need > MDEFS_TBL_MAX) mdie(1, who, "the definitions need more table rows than the table may have");
  if (t->size < need) {
    if (t->max < MDEFS_TBL_MAX) t->max = MDEFS_TBL_MAX;
    if (vs_table_grow(I, t, need - t->size, NULL) < 0) mdie(1, who, "the table does not grow to the definitions' rows");
  }
  vs_inst *D = inst_new(mdefs, &th->vt, mdefs_bind, I, &why);
  if (!D) mdie(1, who, why);
  int64_t a[16] = {0};
  if (mdefs->d->init) {
    vs_ref r = {vs_sigcode(":"), (void *) mdefs->d->init, D};
    if (!pcall(th, &r, a, NULL, &why)) mdie(th->host.trapped ? 134 : 1, who, why);
  }
  return D;
}
/* THE LOAD POINT, on main's thread inside its open: every leaf interned by the image, then the definitions' forms */
static void mdefs_run(vs_inst *I) {
  const vs_ref *sc = func_ref(mmod, I, (uint32_t) m_defs_scratch), *in = func_ref(mmod, I, (uint32_t) m_defs_intern);
  m_defs_ran = 1;
  if (sc->sig != vs_sigcode("i:i") || in->sig != vs_sigcode("ii:i")) vs_trap(I, "the program's loader rows are of another shape");
  for (uint32_t k = 0; k < m_defs_n; k++) {
    uint32_t n = m_defs_len[k], at = ((uint32_t (*)(vs_inst *, int32_t)) sc->fn)(sc->inst, (int32_t) n);
    if (at < 65536 || (uint64_t) at + n > msize()) vs_trap(I, "the definitions' leaf has no scratch block");
    memcpy(mbase() + at, m_defs_text[k], n);
    slot_set_i32(&m_defs_leaf[k], ((int32_t (*)(vs_inst *, int32_t, int32_t)) in->fn)(in->inst, (int32_t) at, (int32_t) n));
  }
  const vsmod_export *x = export_find(mdefs, "run");
  if (!x || x->kind != VSMOD_FUNC) vs_trap(I, "the definitions module exports no run");
  const vs_ref *r = func_ref(mdefs, m_defs_main, x->index);
  int32_t v = ((int32_t (*)(vs_inst *)) r->fn)(r->inst);
  if (v < 0) {
    vs_exn *e = vs_exn_new(I, I->tags[0], 1);
    e->v[0] = (uint32_t) v & 0x7fffffffu;
    vs_throw(I, e);
  }
}
/* main's path_open: the load point's name runs the definitions, then opens as an empty file; any other is WASI's */
typedef int32_t (*mopen_fn)(vs_inst *, int32_t, int32_t, int32_t, int32_t, int32_t, int64_t, int64_t, int32_t, int32_t);
static mopen_fn m_wasi_open;
static int32_t mdefs_path_open(vs_inst *I, int32_t fd, int32_t dirflags, int32_t p, int32_t n, int32_t oflags, int64_t rb, int64_t ri,
                               int32_t fdflags, int32_t out) {
  if (I == m_main_I && !m_defs_ran && n == (int32_t) sizeof MDEFS_POINT - 1 && (uint64_t) (uint32_t) p + (uint32_t) n <= msize() &&
      !memcmp(mbase() + (uint32_t) p, MDEFS_POINT, sizeof MDEFS_POINT - 1)) {
    mdefs_run(I);
#ifdef _WIN32
    int h = open("NUL", O_RDONLY);
#else
    int h = open("/dev/null", O_RDONLY | O_CLOEXEC);
#endif
    int32_t g = h < 0 ? -1 : fdnew(h, 0);
    if (g < 0) { if (h >= 0) close(h); return E_NOSPC; }
    put32(I, (uint32_t) out, (uint32_t) g);
    return E_SUCCESS;
  }
  return m_wasi_open(I, fd, dirflags, p, n, oflags, rb, ri, fdflags, out);
}
static int mesh_bind(void *ctx, const module *m, vs_inst *I, const vsmod_import *im, uint32_t kidx, char **why) {
  (void) ctx;
  (void) m;
  if (mdefs && im->kind == VSMOD_FUNC && !strcmp(im->name, "path_open") && (m_wasi_open = (mopen_fn) wasi_fn(im))) {
    I->fimp[kidx] = (vs_ref) {vs_sigcode(im->sig), (void *) mdefs_path_open, I};
    return 1;
  }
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
static void *mworker(void *arg) {
  int w = (int) (intptr_t) arg, wid = w + 1;
  thr_t *th = m_thr[wid];
  thread_enter(th);
  char who[64], *why = NULL;
  int code = 0;
  snprintf(who, sizeof who, "worker %d: cannot start", wid);
  vs_inst *I = minst_new(th, who);
  if (mdefs) mdefs_inst(th, I, who);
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
static void *mrun_main(void *arg) {
  (void) arg;
  thr_t *th = m_thr[0];
  thread_enter(th);
  vs_inst *I = minst_new(th, "main: cannot start");
  if (mdefs) { m_main_I = I; m_defs_main = mdefs_inst(th, I, "main: cannot start"); }
  pthread_barrier_wait(&m_ready);
  char *why = NULL;
  int code = 0;
  int32_t n = m_nworkers;
  m_t_inst = now_ns();
  const char *snap = getenv("VS_MESH_SNAP");
  char snapp[4400];
  if ((snap && !strcmp(snap, "0")) || mboot_encrypts()) snap = NULL;
  else if (!(snap && *snap)) {
    snap = NULL;
    if (m_sha[0] && m_dir[0] && mkdirs_m(m_dir)) {
      char ek[17];
      mboot_env_key(ek);
#ifdef _WIN32   /* THE PACKED SNAPSHOT (snap3p, msnap_write_packed); the mapped view's own (snap2s, sparse) when it is on */
      snprintf(snapp, sizeof snapp, "%s/%s-%s-%s.snap", m_dir, m_sha, msnap_view_on() ? "snap2s" : "snap3p", ek);
#else
      snprintf(snapp, sizeof snapp, "%s/%s-snap2-%s.snap", m_dir, m_sha, ek);
#endif
      snap = snapp;
    }
  }
  int split = snap && mexported("vs_boot") && mexported("vs_run") && mexported("vs_restore");
  int restored = 0;
  if (split) { long long a = now_ns(); restored = msnap_map(snap); if (restored) m_t_snap_ms = (now_ns() - a) / 1e6; }
  if (mcall(th, I, "vs_thread_init", &n, 1, NULL, &why, &code)) mdie(1, "main: vs_thread_init", why);
  m_t_init = now_ns();
  pthread_barrier_wait(&m_go);
  int k;
  if (!split) k = mcall(th, I, "_start", NULL, 0, NULL, &why, &code);
  else {
    k = mcall(th, I, restored ? "vs_restore" : "vs_boot", NULL, 0, NULL, &why, &code);
    if (k == 0 && !restored) msnap_write(snap);
    if (k == 0) { free(why); k = mcall(th, I, "vs_run", NULL, 0, NULL, &why, &code); }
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
  fprintf(stderr, "usage: vs-embed-native mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [-- program args...]\n");
  exit(2);
}

/* argv[0] is "mesh" */
static int mesh_main(int argc, char **argv) {
  m_t_start = now_ns();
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
  mdefs_open();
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
  for (int w = 0; w < m_nworkers; w++) mspawn_win(mworker, (void *) (intptr_t) w);
  HANDLE mt = mspawn_win(mrun_main, NULL);
  m_t_threads = now_ns();
  WaitForSingleObject(mt, INFINITE);
#else
  if (mdb_on) spawn_big(mdb_thread, NULL);
  pthread_barrier_init(&m_ready, NULL, (unsigned) m_nworkers + 1);
  pthread_barrier_init(&m_go, NULL, (unsigned) m_nworkers + 1);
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
  fflush(stdout);
  fflush(stderr);
  _exit(m_main_rc);
}
