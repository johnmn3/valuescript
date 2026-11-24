/* mesh.c — `vs-embed mesh`: the worker mesh on the C embedder (THE MESH PROTOCOL of vs/wasm-threads/transform.py, the
 * one vs/term/hosts/wasmtime/vs-mesh and wasm-threads/mesh.mjs also serve), over vs-embed's engine and the PREBUILT
 * libwasmtime of wasmtime 45.0.1 (the c-api release tarball; no Rust build). No interpreter in the hot path.
 *
 *   vs-embed mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [-- program args...]
 *   (`vs mesh <file.vs> --host embed`, scripts/vs-wasm-leg cli_mesh, compiles, transforms and runs it here)
 *
 * Same steps as vs-mesh, nothing a program means: ONE shared memory (the sidecar <module>.tcb.json's initial/maximum
 * pages, grown to hold the TCB) and ONE compiled module; N+1 OS threads, each its own store and instance over that
 * memory with its own WASI (argv "program" + the arguments after --, environment and stdio inherited, "/" preopened as
 * "/"); every worker stamps its thread ids (vs_mesh_set_worker_id, then the sidecar's setters — the allocator's id
 * wid + 1, every other wid), reaches the READY barrier and waits at GO; main runs vs_thread_init(N) after every instance
 * exists, then _start; a worker calls vs_worker_loop(tcb, w). When main returns (or exits through proc_exit) the host
 * calls vs_mesh_shutdown (or sets the TCB's flag word), waits for the workers up to a short grace and exits with
 * main's code. A worker's status != 0 or trap fails the run, named; exit codes as vs-mesh: main's, 134 a wasm trap,
 * 1 a host error or a worker failure.
 *
 * THE PRECOMPILED MODULE (vs-mesh's load_module, the same rule): a serialized module mapped by
 * wasmtime_module_deserialize_file, content-addressed — <dir>/<sha256(module bytes)>-<fp>.cwasm, fp naming this host's
 * engine knobs — so a changed module, engine or knob is a different name, never a stale hit; a miss compiles and writes
 * the entry atomically (tmp + rename); a refused entry recompiles. The module is not hashed per run: a memo
 * <dir>/memo/<dev>-<ino>-<size>-<mtime ns> holds its sha256 (a rewritten file is a new key, THE DIGEST MEMO's rule).
 * VS_MESH_NO_CWASM=1 turns the store off; VS_MESH_CWASM_DIR overrides it (default ~/.cache/vs-hosts/vs-embed-mesh).
 * VS_MESH_PRECOMPILE_ONLY=1 writes the entry and exits 0 (a build step's warm-up).
 * VS_MESH_STATS=1 prints one stderr line of phase times (ms since process start).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <wasi.h>
#include <wasm.h>
#include <wasmtime.h>

#define WASM_STACK (64u * 1024 * 1024)
#define THREAD_STACK ((size_t)128 * 1024 * 1024)
#define GRACE_NS 2000000000LL
#define MAXW 64

static wasm_engine_t *engine;   /* vs-embed's (make_engine: threads, shared memory, exceptions, the 64 MiB stack) */
static wasmtime_module_t *module;
static wasmtime_sharedmemory_t *shm;
static int nworkers = 3, no_alloc = 0;
static int prog_argc;
static const char **prog_argv;
static long long tcb_base, tcb_size, mem_initial, mem_maximum;
static long long snap_header = 65536, snap_region = 0;   /* THE BOOT SNAPSHOT: the sidecar's allocator geometry (0: unknown) */
static char setters[16][96];
static int nsetters;
static pthread_barrier_t ready, go;
static volatile int main_rc = 0;
static int done_count = 0;
static pthread_mutex_t done_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t done_cv = PTHREAD_COND_INITIALIZER;
static long long t_start;

static long long now_ns(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (long long)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}
static char *msg_of(wasmtime_error_t *err, wasm_trap_t *trap) {
  wasm_byte_vec_t m;
  if (err) wasmtime_error_message(err, &m); else wasm_trap_message(trap, &m);
  char *s = malloc(m.size + 1);
  memcpy(s, m.data, m.size);
  s[m.size] = 0;
  wasm_byte_vec_delete(&m);
  return s;
}
/* a host-level failure: the line starts `vs-mesh: crash:` (a harness tells it from the program's own exit) */
static void die(int code, const char *what, wasmtime_error_t *err, wasm_trap_t *trap) {
  char *m = (err || trap) ? msg_of(err, trap) : NULL;
  fprintf(stderr, "vs-mesh: crash: %s%s%s\n", what, m ? ": " : "", m ? m : "");
  fflush(stdout);
  fflush(stderr);
  _exit(code);
}

/* ── sha256 (the cache key on a memo miss only) ─────────────────────────────────────────────────────────────── */
static const uint32_t K256[64] = {
  0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,
  0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,
  0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,
  0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
  0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,0x19a4c116,0x1e376c08,
  0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,
  0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
#define ROR(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
static void sha256_block(uint32_t h[8], const uint8_t *p) {
  uint32_t w[64], a, b, c, d, e, f, g, hh, t1, t2;
  for (int i = 0; i < 16; i++) w[i] = (uint32_t)p[4 * i] << 24 | (uint32_t)p[4 * i + 1] << 16 | (uint32_t)p[4 * i + 2] << 8 | p[4 * i + 3];
  for (int i = 16; i < 64; i++)
    w[i] = (ROR(w[i - 2], 17) ^ ROR(w[i - 2], 19) ^ (w[i - 2] >> 10)) + w[i - 7] + (ROR(w[i - 15], 7) ^ ROR(w[i - 15], 18) ^ (w[i - 15] >> 3)) + w[i - 16];
  a = h[0]; b = h[1]; c = h[2]; d = h[3]; e = h[4]; f = h[5]; g = h[6]; hh = h[7];
  for (int i = 0; i < 64; i++) {
    t1 = hh + (ROR(e, 6) ^ ROR(e, 11) ^ ROR(e, 25)) + ((e & f) ^ (~e & g)) + K256[i] + w[i];
    t2 = (ROR(a, 2) ^ ROR(a, 13) ^ ROR(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
    hh = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
  }
  h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
}
static void sha256_hex(const uint8_t *data, size_t n, char out[65]) {
  uint32_t h[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
  size_t i = 0;
  for (; i + 64 <= n; i += 64) sha256_block(h, data + i);
  uint8_t tail[128] = {0};
  size_t r = n - i;
  memcpy(tail, data + i, r);
  tail[r] = 0x80;
  size_t tl = r + 1 + 8 <= 64 ? 64 : 128;
  uint64_t bits = (uint64_t)n * 8;
  for (int k = 0; k < 8; k++) tail[tl - 1 - k] = (uint8_t)(bits >> (8 * k));
  sha256_block(h, tail);
  if (tl == 128) sha256_block(h, tail + 64);
  for (int k = 0; k < 8; k++) sprintf(out + 8 * k, "%08x", h[k]);
}

/* ── the sidecar: the handful of keys the protocol reads (flat JSON written by transform.py) ─────────────────── */
static char *read_all(const char *path, size_t *n) {
  FILE *f = fopen(path, "rb");
  if (!f) return NULL;
  fseek(f, 0, SEEK_END);
  long sz = ftell(f);
  fseek(f, 0, SEEK_SET);
  char *b = malloc(sz + 1);
  *n = fread(b, 1, sz, f);
  b[*n] = 0;
  fclose(f);
  return b;
}
static long long json_int(const char *j, const char *key, int *found) {
  char pat[64];
  snprintf(pat, sizeof pat, "\"%s\":", key);
  const char *p = strstr(j, pat);
  if (!p) { *found = 0; return 0; }
  *found = 1;
  return strtoll(p + strlen(pat), NULL, 10);
}
static void load_sidecar(const char *path) {
  char side[4200];
  snprintf(side, sizeof side, "%s.tcb.json", path);
  size_t n;
  char *j = read_all(side, &n);
  if (!j) {
    fprintf(stderr, "vs-mesh: crash: missing TCB sidecar %s: run vs/wasm-threads/transform.py first (refusing to guess the TCB address)\n", side);
    _exit(1);
  }
  int f1, f2, f3, f4;
  tcb_base = json_int(j, "tcb_base", &f1);
  tcb_size = json_int(j, "tcb_size", &f2);
  { int g1 = 0, g2 = 0; long long hs = json_int(j, "header_size", &g1), rs = json_int(j, "region_size", &g2);
    if (g1 && g2 && hs > 0 && rs > 0) { snap_header = hs; snap_region = rs; } }
  mem_initial = json_int(j, "mem_initial", &f3);
  mem_maximum = json_int(j, "mem_maximum", &f4);
  if (!(f1 && f2 && f3 && f4)) { fprintf(stderr, "vs-mesh: crash: sidecar %s lacks a TCB key\n", side); _exit(1); }
  const char *s = strstr(j, "\"setters\":");
  if (s && (s = strchr(s, '['))) {
    const char *e = strchr(s, ']');
    for (const char *p = s; p && p < e && nsetters < 16; ) {
      const char *q1 = strchr(p, '"');
      if (!q1 || q1 > e) break;
      const char *q2 = strchr(q1 + 1, '"');
      if (!q2 || q2 > e) break;
      snprintf(setters[nsetters++], sizeof setters[0], "%.*s", (int)(q2 - q1 - 1), q1 + 1);
      p = q2 + 1;
    }
  }
  free(j);
}

/* ── THE PRECOMPILED MODULE ─────────────────────────────────────────────────────────────────────────────────── */
static int mkdirs(const char *d) {
  char t[4200];
  snprintf(t, sizeof t, "%s", d);
  for (char *p = t + 1; *p; p++) if (*p == '/') { *p = 0; mkdir(t, 0755); *p = '/'; }
  return mkdir(t, 0755) == 0 || errno == EEXIST;
}
static char module_sha[65], cache_dir[4096];   /* the module's content key and the store's directory (THE BOOT SNAPSHOT's and THE FOLD STORE's too) */
static void load_module(const char *path) {
  const char *off = getenv("VS_MESH_NO_CWASM");
  char dir[4096], memo[4400], cw[4400], sha[65] = {0};
  const char *home = getenv("HOME");
  snprintf(dir, sizeof dir, "%s", getenv("VS_MESH_CWASM_DIR") ? getenv("VS_MESH_CWASM_DIR") : "");
  if (!dir[0]) snprintf(dir, sizeof dir, "%s/.cache/vs-hosts/vs-embed-mesh", home ? home : "/tmp");
  /* the engine knobs this host sets, named into the entry: wasmtime 45.0.1 c-api, threads, shared memory,
   * exceptions, the 64 MiB wasm stack, the default (speed) opt level */
  const char *fp = "w45.0.1-capi-thr-shm-exc-s64m-speed";
  struct stat st;
  if (stat(path, &st)) die(1, "cannot stat the module", NULL, NULL);
  wasmtime_error_t *err = NULL;
  if (!off) {
    snprintf(memo, sizeof memo, "%s/memo/%llu-%llu-%lld-%lld.%09ld", dir, (unsigned long long)st.st_dev,
             (unsigned long long)st.st_ino, (long long)st.st_size, (long long)st.st_mtim.tv_sec, st.st_mtim.tv_nsec);
    FILE *m = fopen(memo, "r");
    if (m) { if (fscanf(m, "%64s", sha) != 1) sha[0] = 0; fclose(m); }
    if (sha[0]) {
      snprintf(cw, sizeof cw, "%s/%s-%s.cwasm", dir, sha, fp);
      memcpy(module_sha, sha, 65); snprintf(cache_dir, sizeof cache_dir, "%s", dir);
      if (stat(cw, &st) == 0 && !(err = wasmtime_module_deserialize_file(engine, cw, &module)) && module) return;
      if (err) { wasmtime_error_delete(err); err = NULL; }
    }
  }
  size_t n;
  uint8_t *b = (uint8_t *)read_all(path, &n);
  if (!b) die(1, "cannot read the module", NULL, NULL);
  if (off) {   /* no compiled-module cache, but the content key still names THE BOOT SNAPSHOT and THE FOLD STORE: a profiled
                * run (VS_MESH_PROFILER=perfmap needs a fresh compile) is the run being profiled (race-nk 2026-11-16) */
    sha256_hex(b, n, sha);
    memcpy(module_sha, sha, 65); snprintf(cache_dir, sizeof cache_dir, "%s", dir);
  } else {
    sha256_hex(b, n, sha);
    snprintf(cw, sizeof cw, "%s/%s-%s.cwasm", dir, sha, fp);
    memcpy(module_sha, sha, 65); snprintf(cache_dir, sizeof cache_dir, "%s", dir);
    if (stat(cw, &st) == 0 && !(err = wasmtime_module_deserialize_file(engine, cw, &module)) && module) goto memo_out;
    if (err) { wasmtime_error_delete(err); err = NULL; }
  }
  if ((err = wasmtime_module_new(engine, b, n, &module))) die(1, "cannot compile the module", err, NULL);
  if (!off) {
    wasm_byte_vec_t ser;
    if (!wasmtime_module_serialize(module, &ser) && mkdirs(dir)) {
      char tmp[4500];
      snprintf(tmp, sizeof tmp, "%s.%d.tmp", cw, (int)getpid());
      FILE *f = fopen(tmp, "wb");
      if (f) {
        int ok = fwrite(ser.data, 1, ser.size, f) == ser.size;
        if (fclose(f) || !ok || rename(tmp, cw)) unlink(tmp);
      }
      wasm_byte_vec_delete(&ser);
    }
  }
memo_out:
  free(b);
  if (!off) {
    char md[4200];
    snprintf(md, sizeof md, "%s/memo", dir);
    if (mkdirs(md)) {
      char tmp[4500];
      snprintf(tmp, sizeof tmp, "%s.%d.tmp", memo, (int)getpid());
      FILE *f = fopen(tmp, "w");
      if (f) { fprintf(f, "%s\n", sha); if (fclose(f) || rename(tmp, memo)) unlink(tmp); }
    }
  }
}

/* ── THE EVE-MMAP DOORBELL (vs/hosts/eve-mmap/NOTES.md; vs/term/hosts/wasmtime/vs-mesh serves the same ops under
 * VS_MESH_MMAP=1): the last wasm page, 0x7FFF0000, version word 1 at +52, VS_EVE_DOORBELL in the environment. A guest
 * thread claims the state word (CAS 0 -> 3), posts a request (state 1) and waits; this thread answers (+32 errno, +40 the
 * file's size; state 2). Ops served: 10 MAP-RANGE (+8 addr, 64 KiB aligned · +16 len · +24 the file offset, a 4 KiB
 * multiple · +48/+64 the path) — the file's pages mapped MAP_PRIVATE | MAP_FIXED over the window, no populate (the pages
 * fault in on the reading worker's own thread; VS_MESH_MMAP_POPULATE=1 asks for MAP_POPULATE), the range past the file's
 * last page mapped anonymous so a word read past the data never faults; 4 UNMAP (an anonymous mapping again);
 * THE FOLD STORE (race-nk 2026-11-16, Bar 4's repeats; the ROW helpers' __row-cget / __row-mapc): 12 GET (+8 addr,
 * 64 KiB aligned · +16 the room · +24 the guest stamp's size · +56 its mtime, f64 · +48/+64 the INPUT's path) — the
 * stored merged window for that input (db_fold_entry: keyed by the module's sha256 and the input's REAL stat) mapped
 * MAP_PRIVATE | MAP_FIXED at addr as MAP-RANGE maps, its size answered (+40); none: ENOENT (2), past the room: EFBIG (27),
 * the input changed since the guest stamped it: ESTALE (116). 11 PUT (+8 addr · +16 len · the same input fields) — the
 * bytes [addr, addr+len) written as that entry (temp + rename, mode 0600, <cache dir>/fold 0700), only when it is the
 * entry this run's GET missed (else EAGAIN, 11: the file changed between the GET and the fold's end). A boot that
 * encrypts the slab (boot_encrypts) is answered ENOTSUP on both: its derived plaintext never reaches the disk;
 * VS_MESH_FOLD=0 answers ENOTSUP too (no store: every run folds). Any other op answers ENOTSUP (95). On by default here (VS_MESH_MMAP=0 turns it off): the memory is grown to its maximum so the
 * page exists, as vs-mesh does. */
#define DOORBELL 0x7FFF0000u
static int db_on = 0, db_populate = 0;
static struct { char path[4100]; int fd; } db_fds[16];
static int db_nfds = 0;
static volatile int db_stop = 0;
static int db_fd_of(const char *path) {
  for (int i = 0; i < db_nfds; i++) if (!strcmp(db_fds[i].path, path)) return db_fds[i].fd;
  int fd = open(path, O_RDONLY);
  if (fd < 0) return -errno;
  if (db_nfds < 16) { snprintf(db_fds[db_nfds].path, sizeof db_fds[0].path, "%s", path); db_fds[db_nfds++].fd = fd; }
  return fd;
}
static int boot_encrypts(void);
/* THE FOLD STORE's entry for the input file named at db+64 (n bytes at db+48; a relative name is the guest's, under the
 * "/" preopen), into out; its real stat into *st. The guest's stamp rides with it (+24 size, +56 mtime as an f64): WASI's
 * filestat reports a virtual dev/ino and no ctime (MEASURED 2026-11-16 8:33 PM ET: dev 1, ino 10060029187671430000 for
 * inode 583982, "ctim" the file's birth), so an in-place rewrite that restores mtime is invisible to the guest. The
 * key is the host's: sha256 of the module's sha256, the format tag "row1" and the REAL dev, ino, size, mtime ns and ctime
 * ns — ctime cannot be set back by utime, so that rewrite is a different key. A file whose real size or mtime is not
 * the guest's stamp (changed since the guest stamped it) answers ESTALE (116): the guest folds, and its own stamp
 * check decides. Errors are errno values. */
static int db_fold_entry(const uint8_t *db, char *out, size_t cap, struct stat *st, int mk) {
  int32_t n = *(volatile int32_t *)(db + 48);
  if (n < 1 || n > 4000 || !cache_dir[0] || !module_sha[0]) return 22;
  char path[4100];
  int k = 0;
  if (db[64] != '/') path[k++] = '/';
  memcpy(path + k, db + 64, (size_t)n);
  path[k + n] = 0;
  if (stat(path, st)) return errno;
  if (!S_ISREG(st->st_mode)) return 22;
  int64_t gsize = *(volatile int64_t *)(db + 24);
  double gmt = *(volatile double *)(db + 56);
  long double mt = (long double)st->st_mtim.tv_sec * 1e9L + (long double)st->st_mtim.tv_nsec;
  if (gsize != (int64_t)st->st_size || fabsl(mt - (long double)gmt) > 4096.0L) return 116;
  char buf[512], hex[65];
  int m = snprintf(buf, sizeof buf, "%s|row1|%llu|%llu|%lld|%lld.%09ld|%lld.%09ld", module_sha,
                   (unsigned long long)st->st_dev, (unsigned long long)st->st_ino, (long long)st->st_size,
                   (long long)st->st_mtim.tv_sec, st->st_mtim.tv_nsec, (long long)st->st_ctim.tv_sec, st->st_ctim.tv_nsec);
  sha256_hex((const uint8_t *)buf, (size_t)m, hex);
  snprintf(out, cap, "%s/fold", cache_dir);
  if (mk && mkdir(out, 0700) && errno != EEXIST) return errno;
  snprintf(out, cap, "%s/fold/%s.row", cache_dir, hex);
  return 0;
}
static char db_miss[4400];   /* the entry a GET missed: the one PUT this process may write (a PUT under another stat is refused) */
static void db_fold(uint8_t *base, int32_t op, uint32_t addr, int64_t len, int32_t *err, int64_t *size) {
  uint8_t *db = base + DOORBELL;
  char path[4400];
  struct stat st;
  const char *off = getenv("VS_MESH_FOLD");   /* VS_MESH_FOLD=0: no store (the cold bar tables: every run folds) */
  if (boot_encrypts() || (off && !strcmp(off, "0"))) { *err = 95; return; }
  if (len < 0 || (uint64_t)addr + (uint64_t)len > DOORBELL) { *err = 22; return; }
  int e = db_fold_entry(db, path, sizeof path, &st, op == 11);
  if (e) { *err = e; return; }
  if (op == 11) {
    if (strcmp(path, db_miss)) { *err = 11; return; }   /* EAGAIN: the file is not what this run's GET saw */
    char tmp[4500];
    snprintf(tmp, sizeof tmp, "%s.tmp.%d", path, (int)getpid());
    int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) { *err = errno; return; }
    for (int64_t w = 0; w < len;) {
      ssize_t k = write(fd, base + addr + w, (size_t)(len - w));
      if (k <= 0) { *err = k < 0 ? errno : 5; close(fd); unlink(tmp); return; }
      w += k;
    }
    if (close(fd) || rename(tmp, path)) { *err = errno; unlink(tmp); return; }
    db_miss[0] = 0;
    *size = len;
    return;
  }
  int fd = open(path, O_RDONLY);
  if (fd < 0) { *err = errno; if (errno == ENOENT) snprintf(db_miss, sizeof db_miss, "%s", path); return; }
  struct stat cs;
  if (fstat(fd, &cs)) { *err = errno; close(fd); return; }
  if (cs.st_size > len) { *err = 27; close(fd); return; }
  int64_t flen = (cs.st_size + 4095) & ~(int64_t)4095;
  if (flen > 0 && mmap(base + addr, (size_t)flen, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, 0) == MAP_FAILED) {
    *err = errno; close(fd); return;
  }
  close(fd);   /* the mapping holds the file */
  *size = cs.st_size;
}
static void db_serve(uint8_t *base, int32_t *err, int64_t *size) {
  uint8_t *db = base + DOORBELL;
  int32_t op = *(volatile int32_t *)(db + 4);
  uint32_t addr = *(volatile uint32_t *)(db + 8);
  int64_t len = *(volatile int64_t *)(db + 16);
  *err = 0; *size = 0;
  if (op == 4) {
    if (mmap(base + addr, (size_t)len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0) == MAP_FAILED) *err = errno;
    return;
  }
  if (op == 11 || op == 12) { db_fold(base, op, addr, len, err, size); return; }
  if (op != 10) { *err = 95; return; }
  int64_t off = *(volatile int64_t *)(db + 24);
  int32_t n = *(volatile int32_t *)(db + 48);
  if (n < 0 || n > 4032) { *err = 22; return; }
  char path[4100];
  memcpy(path, db + 64, (size_t)n);
  path[n] = 0;
  int fd = db_fd_of(path);
  if (fd < 0) { *err = -fd; fprintf(stderr, "vs-embed mesh: MAP-RANGE OPEN FAIL path=%s errno=%d\n", path, -fd); return; }
  struct stat st;
  if (fstat(fd, &st)) { *err = errno; return; }
  *size = st.st_size;
  int64_t file_len = 0;
  if (off < st.st_size) {
    file_len = (st.st_size - off + 4095) & ~(int64_t)4095;
    if (file_len > len) file_len = len;
    if (mmap(base + addr, (size_t)file_len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED | (db_populate ? MAP_POPULATE : 0),
             fd, off) == MAP_FAILED) {
      *err = errno;
      fprintf(stderr, "vs-embed mesh: MAP-RANGE FAIL file addr=%#x len=%lld off=%lld errno=%d\n", addr, (long long)file_len, (long long)off, *err);
      return;
    }
  }
  if (file_len < len &&
      mmap(base + addr + file_len, (size_t)(len - file_len), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0) == MAP_FAILED)
    *err = errno;
}
static void *db_thread(void *arg) {
  uint8_t *base = wasmtime_sharedmemory_data(shm);
  volatile int32_t *state = (volatile int32_t *)(base + DOORBELL);
  long nap = 20000;   /* 20 µs, doubling to 50 µs while the program is active and to 1 ms only past 250 ms without a
                        * request (NOTES.md's 1 ms backoff alone made a request after a quiet 10 ms wait up to 1 ms:
                        * MEASURED, the fold store's GET 0.6-1.5 ms on a hit) */
  long long quiet = now_ns();
  while (!db_stop) {
    if (__atomic_load_n(state, __ATOMIC_ACQUIRE) == 1) {
      int32_t e; int64_t sz;
      db_serve(base, &e, &sz);
      *(volatile int32_t *)(base + DOORBELL + 32) = e;
      *(volatile int64_t *)(base + DOORBELL + 40) = sz;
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

/* ── one OS thread's store and instance over the shared memory ───────────────────────────────────────────────── */
typedef struct { wasmtime_store_t *store; wasmtime_context_t *cx; wasmtime_instance_t inst; } inst_t;
static void inst_new(inst_t *in, const char *who) {
  in->store = wasmtime_store_new(engine, NULL, NULL);
  in->cx = wasmtime_store_context(in->store);
  wasi_config_t *wc = wasi_config_new();
  wasi_config_set_argv(wc, prog_argc, prog_argv);
  wasi_config_inherit_env(wc);
  wasi_config_inherit_stdin(wc);
  wasi_config_inherit_stdout(wc);
  wasi_config_inherit_stderr(wc);
  /* the guest's "/": the host's "/" (`vs mesh`), or VS_MESH_PREOPEN — `vs run`'s RUN CONTRACT, the working directory
     preopened at "/" (THE DEFAULT MESH, scripts/vs-wasm-leg run_default_mesh: before, a meshed `vs run` read a relative
     path against the host's root — the self-test's rl.vs, (slurp "in.txt"), FileNotFoundException) */
  const char *pre = getenv("VS_MESH_PREOPEN");
  if (!pre || !*pre) pre = "/";
  if (!wasi_config_preopen_dir(wc, pre, "/", WASMTIME_WASI_DIR_PERMS_READ | WASMTIME_WASI_DIR_PERMS_WRITE,
                               WASMTIME_WASI_FILE_PERMS_READ | WASMTIME_WASI_FILE_PERMS_WRITE))
    die(1, "cannot preopen the guest's /", NULL, NULL);
  wasmtime_error_t *err;
  if ((err = wasmtime_context_set_wasi(in->cx, wc))) die(1, who, err, NULL);
  wasmtime_linker_t *lk = wasmtime_linker_new(engine);
  if ((err = wasmtime_linker_define_wasi(lk))) die(1, who, err, NULL);
  wasmtime_extern_t me = {.kind = WASMTIME_EXTERN_SHAREDMEMORY, .of.sharedmemory = shm};
  if ((err = wasmtime_linker_define(lk, in->cx, "env", 3, "memory", 6, &me))) die(1, who, err, NULL);
  wasm_trap_t *trap = NULL;
  if ((err = wasmtime_linker_instantiate(lk, in->cx, module, &in->inst, &trap)) || trap) die(1, who, err, trap);
  wasmtime_linker_delete(lk);
}
static int inst_func(inst_t *in, const char *name, wasmtime_func_t *f) {
  wasmtime_extern_t e;
  if (!wasmtime_instance_export_get(in->cx, &in->inst, name, strlen(name), &e) || e.kind != WASMTIME_EXTERN_FUNC) return 0;
  *f = e.of.func;
  return 1;
}
/* call name(args) -> 0 ok (result in *res when nres), 1 a trap (*trap), 2 an exit (*code), 3 another error (*err) */
static int inst_call(inst_t *in, const char *name, const int32_t *args, int nargs, int32_t *res, int nres,
                     wasm_trap_t **trap, wasmtime_error_t **err, int *code) {
  wasmtime_func_t f;
  if (!inst_func(in, name, &f)) { fprintf(stderr, "vs-mesh: crash: no export %s\n", name); _exit(1); }
  wasmtime_val_t a[4], r[4];
  for (int i = 0; i < nargs; i++) { a[i].kind = WASMTIME_I32; a[i].of.i32 = args[i]; }
  /* the callee's own result arity (a setter answers a value the protocol does not read) */
  wasm_functype_t *ft = wasmtime_func_type(in->cx, &f);
  size_t nr = wasm_functype_results(ft)->size;
  wasm_functype_delete(ft);
  if (nr > 4) nr = 4;
  *trap = NULL;
  *err = wasmtime_func_call(in->cx, &f, a, nargs, r, nr, trap);
  if (*err) {
    if (wasmtime_error_exit_status(*err, code)) return 2;
    return 3;
  }
  if (*trap) return 1;
  if (nres && res && nr) *res = r[0].of.i32;
  return 0;
}

static void worker_done(void) {
  pthread_mutex_lock(&done_mu);
  done_count++;
  pthread_cond_broadcast(&done_cv);
  pthread_mutex_unlock(&done_mu);
}
static void *worker(void *arg) {
  int w = (int)(intptr_t)arg, wid = w + 1;
  inst_t in;
  char who[64];
  snprintf(who, sizeof who, "worker %d: cannot start", wid);
  inst_new(&in, who);
  wasm_trap_t *trap; wasmtime_error_t *err; int code = 0;
  int32_t a = wid;
  if (inst_call(&in, "vs_mesh_set_worker_id", &a, 1, NULL, 0, &trap, &err, &code)) die(1, who, err, trap);
  for (int i = 0; i < nsetters; i++) {
    if (no_alloc && !strcmp(setters[i], "alloc_set_current_thread_id")) continue;
    wasmtime_func_t f;
    if (!inst_func(&in, setters[i], &f)) continue;
    a = !strcmp(setters[i], "alloc_set_current_thread_id") ? wid + 1 : wid;
    if (inst_call(&in, setters[i], &a, 1, NULL, 0, &trap, &err, &code)) die(1, who, err, trap);
  }
  pthread_barrier_wait(&ready);
  pthread_barrier_wait(&go);
  int32_t args[2] = {(int32_t)tcb_base, w}, st = 0;
  int k = inst_call(&in, "vs_worker_loop", args, 2, &st, 1, &trap, &err, &code);
  char m[96];
  if (k == 1) { snprintf(m, sizeof m, "worker %d trapped", wid); die(134, m, NULL, trap); }
  if (k == 2) { snprintf(m, sizeof m, "worker %d called proc_exit(%d)", wid, code); die(code ? code : 1, m, NULL, NULL); }
  if (k == 3) { snprintf(m, sizeof m, "worker %d failed", wid); die(1, m, err, NULL); }
  if (st) {
    fprintf(stderr, "vs-mesh: crash: worker %d: the globals image main published does not match this module (vs_worker_loop status %d)\n", wid, st);
    _exit(1);
  }
  worker_done();
  return NULL;
}
static long long t_inst, t_init, t_main_end;
/* ── THE BOOT SNAPSHOT (race-nk, 2026-11-17; wasm-threads/transform.py boot_split) ───────────────────────────────────
 * A module the transform split exports vs_boot / vs_run / vs_restore (its sidecar's "snap"). The snapshot is the memory
 * after vs_boot — the leaf relocations and the core forms, every mutable global stored in the TCB's snapshot area — keyed
 * by the module's sha256 and the boot's environment beside the compiled module (<dir>/<sha256>-snap2-<env16>.snap, mode
 * 0600, sparse). A hit: every instance built (READY: the active data segments written), the file mapped MAP_PRIVATE |
 * MAP_FIXED over the shared memory, vs_thread_init (REGION_CTR's bump is monotone; it rewrites the worker count), GO,
 * vs_restore, vs_run. A miss: vs_boot, the memory's non-zero pages up to the allocator's high-water (header + REGION_CTR
 * regions, the sidecar's geometry) written (temp + rename), vs_run. VS_MESH_SNAP=0 runs _start as before;
 * VS_MESH_SNAP=<file> names the file. MEASURED (probe): hello 25-45 -> 5-7 ms. The boot reads no argument, but it DOES
 * read the environment (boot.vs enc-policy! and switch-env!, inside vs_boot): VS_SLAB_ENCRYPT, VS_EVE_DOORBELL,
 * VS_CACHE_PATH and THE SWITCHES (VS_TALLY_FLUSH, VS_TALLY_FLUSH_T, VS_EEK, VS_TALLY_STATS, VS_U1_OFF). So:
 *   - <env16> is the first 16 hex of the sha256 of the guest's VS_* entries (VS_MESH_* excepted: this host's own knobs,
 *     read by no guest), sorted, NUL-separated. A changed switch is a different file and a fresh boot, never the
 *     image of a run that booted under other values (MEASURED 2026-11-16 8:16 PM ET, env -i: a run with VS_U1_OFF=derive
 *     VS_TALLY_FLUSH_T=77 wrote the image, and the next run without them restored cells 972 = 16 and 964 = 77).
 *   - a boot that turns slab encryption on (boot_encrypts, below) never snapshots, explicit file or not: the image
 *     would hold the key ring's GAK on disk and every restored run would reuse one key.
 * The image carries its run's page-CID salt (boot.vs, 32 bytes of random_get), so restored runs share it — a
 * per-cache-entry salt, not per-process. */
static double t_snap_ms = -1;
/* 1 when boot.vs enc-policy! turns the keystream on for this environment, its rule exactly: the last VS_SLAB_ENCRYPT
 * whose value starts '0' (off) or '1' (on) decides; else on iff VS_EVE_DOORBELL and VS_CACHE_PATH are both present */
extern char **environ;
static int boot_encrypts(void) {
  int sw = -1, door = 0, cachep = 0;
  for (char **e = environ; *e; e++) {
    if (!strncmp(*e, "VS_SLAB_ENCRYPT=", 16)) sw = (*e)[16] == '0' ? 0 : (*e)[16] == '1' ? 1 : sw;
    else if (!strncmp(*e, "VS_EVE_DOORBELL=", 16)) door = 1;
    else if (!strncmp(*e, "VS_CACHE_PATH=", 14)) cachep = 1;
  }
  if (sw < 0) sw = door && cachep;
  return sw == 1;
}
static int env_cmp(const void *a, const void *b) { return strcmp(*(char *const *)a, *(char *const *)b); }
/* the first 16 hex of sha256 over the sorted guest VS_* entries (VS_MESH_* excepted), each followed by a NUL */
static void boot_env_key(char out[17]) {
  size_t n = 0, len = 0;
  for (char **e = environ; *e; e++)
    if (!strncmp(*e, "VS_", 3) && strncmp(*e, "VS_MESH_", 8)) { n++; len += strlen(*e) + 1; }
  char **v = malloc((n + 1) * sizeof *v), *buf = malloc(len + 1), hex[65];
  if (!v || !buf) die(1, "snapshot: out of memory", NULL, NULL);
  n = 0;
  for (char **e = environ; *e; e++)
    if (!strncmp(*e, "VS_", 3) && strncmp(*e, "VS_MESH_", 8)) v[n++] = *e;
  qsort(v, n, sizeof *v, env_cmp);
  len = 0;
  for (size_t i = 0; i < n; i++) { size_t k = strlen(v[i]) + 1; memcpy(buf + len, v[i], k); len += k; }
  sha256_hex((const uint8_t *)buf, len, hex);
  memcpy(out, hex, 16); out[16] = 0;
  free(v); free(buf);
}
static int snap_map(const char *path) {
  int fd = open(path, O_RDONLY);
  if (fd < 0) return 0;
  struct stat st;
  if (fstat(fd, &st) || st.st_size <= 0 || (size_t)st.st_size > wasmtime_sharedmemory_data_size(shm)) { close(fd); return 0; }
  uint8_t *base = wasmtime_sharedmemory_data(shm);
  void *r = mmap(base, (size_t)st.st_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd, 0);
  close(fd);
  if (r == MAP_FAILED) { fprintf(stderr, "vs-embed mesh: snapshot map failed: errno %d\n", errno); _exit(1); }
  return 1;
}
static void snap_write(const char *path) {
  uint8_t *base = wasmtime_sharedmemory_data(shm);
  size_t n = wasmtime_sharedmemory_data_size(shm), last = 0;
  if (db_on && n > DOORBELL) n = DOORBELL;   /* the doorbell page is the host's, never the image's */
  /* the allocator's high-water: its header and REGION_CTR (header cell 0) regions above it, or the TCB's end */
  uint32_t ctr = __atomic_load_n((uint32_t *)base, __ATOMIC_ACQUIRE);
  size_t hw = (size_t)snap_header + (size_t)ctr * (size_t)snap_region, tend = (size_t)(tcb_base + tcb_size);
  if (hw < tend) hw = tend;
  if (snap_region > 0 && hw < n) n = (hw + 4095) & ~(size_t)4095;
  char tmp[4500];
  snprintf(tmp, sizeof tmp, "%s.tmp.%d", path, (int)getpid());
  int fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0) { fprintf(stderr, "vs-embed mesh: snapshot write failed: errno %d\n", errno); return; }
  static const uint8_t zero[4096];
  for (size_t off = 0; off < n; off += 4096) {
    if (!memcmp(base + off, zero, 4096)) continue;
    if (pwrite(fd, base + off, 4096, (off_t)off) != 4096) { fprintf(stderr, "vs-embed mesh: snapshot pwrite failed\n"); close(fd); unlink(tmp); return; }
    last = off + 4096;
  }
  if (ftruncate(fd, (off_t)last)) {}
  close(fd);
  rename(tmp, path);
}

static void *run_main(void *arg) {
  inst_t in;
  inst_new(&in, "main: cannot start");
  pthread_barrier_wait(&ready);
  wasm_trap_t *trap; wasmtime_error_t *err; int code = 0;
  int32_t n = nworkers;
  t_inst = now_ns();
  const char *snap = getenv("VS_MESH_SNAP");
  char snapp[4400];
  if ((snap && !strcmp(snap, "0")) || boot_encrypts()) snap = NULL;
  else if (!(snap && *snap)) {
    snap = NULL;
    if (module_sha[0] && cache_dir[0] && mkdirs(cache_dir)) {
      char ek[17];
      boot_env_key(ek);
      snprintf(snapp, sizeof snapp, "%s/%s-snap2-%s.snap", cache_dir, module_sha, ek);
      snap = snapp;
    }
  }
  wasmtime_func_t sf;
  int split = snap && inst_func(&in, "vs_boot", &sf) && inst_func(&in, "vs_run", &sf) && inst_func(&in, "vs_restore", &sf);
  int restored = 0;
  if (split) { long long a = now_ns(); restored = snap_map(snap); if (restored) t_snap_ms = (now_ns() - a) / 1e6; }
  if (inst_call(&in, "vs_thread_init", &n, 1, NULL, 0, &trap, &err, &code)) die(1, "main: vs_thread_init", err, trap);
  t_init = now_ns();
  pthread_barrier_wait(&go);
  int k;
  if (!split) k = inst_call(&in, "_start", NULL, 0, NULL, 0, &trap, &err, &code);
  else {
    k = restored ? inst_call(&in, "vs_restore", NULL, 0, NULL, 0, &trap, &err, &code)
                 : inst_call(&in, "vs_boot", NULL, 0, NULL, 0, &trap, &err, &code);
    if (k == 0 && !restored) snap_write(snap);
    if (k == 0) k = inst_call(&in, "vs_run", NULL, 0, NULL, 0, &trap, &err, &code);
  }
  if (k == 0) main_rc = 0;
  else if (k == 2) { main_rc = code; wasmtime_error_delete(err); }
  else if (k == 1) { char *m = msg_of(NULL, trap); fprintf(stderr, "vs-mesh: crash: main trapped: %s\n", m); free(m); main_rc = 134; }
  else { char *m = msg_of(err, NULL); fprintf(stderr, "vs-mesh: crash: main failed: %s\n", m); free(m); main_rc = 1; }
  t_main_end = now_ns();
  if (inst_call(&in, "vs_mesh_shutdown", NULL, 0, NULL, 0, &trap, &err, &code)) {
    uint8_t *base = wasmtime_sharedmemory_data(shm);
    __atomic_store_n((uint32_t *)(base + tcb_base + 4), 1u, __ATOMIC_SEQ_CST);
  }
  return NULL;
}
static pthread_t spawn_big(void *(*fn)(void *), void *arg) {
  pthread_attr_t at;
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, THREAD_STACK);
  pthread_t t;
  if (pthread_create(&t, &at, fn, arg)) die(1, "pthread_create", NULL, NULL);
  pthread_attr_destroy(&at);
  return t;
}
static void usage(void) {
  fprintf(stderr, "usage: vs-embed mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [-- program args...]\n");
  exit(2);
}

/* ── THE MESH RUN CACHE's hit test, here (race-nk 2026-11-16): `vs mesh` sources scripts/mesh-fast, which execs
 * `vs-embed mesh --cache-entry <dir> --leg <vs-wasm-leg> --file <prog.vs> [--workers N] [-- args]` once the entry's
 * switches match. The entry stands when `stat -c '%n %d %i %s %y'` over its `paths` would print its `stats` byte for
 * byte (the leg's rule, vs-wasm-leg THE MESH RUN CACHE): computed here with stat(2) — no `stat` process, no second bash
 * (MEASURED: bin/vs mesh hello 11.93-12.07 ms against vs-embed direct 5.84; the leg's bash and its `stat` fork were most
 * of the difference). A miss execs the leg's slow path (compile, transform, the entry rewritten) with
 * VS_MESH_RUN_CACHE_SKIP=1, so the fast path is not asked again. */
static char *slurp_file(const char *p, size_t *n) {
  int fd = open(p, O_RDONLY);
  if (fd < 0) return NULL;
  struct stat st;
  if (fstat(fd, &st) || st.st_size > (1 << 20)) { close(fd); return NULL; }
  char *b = malloc((size_t)st.st_size + 1);
  ssize_t k = b ? read(fd, b, (size_t)st.st_size) : -1;
  close(fd);
  if (k != st.st_size) { free(b); return NULL; }
  b[k] = 0; *n = (size_t)k;
  return b;
}
static int run_cache_hit(const char *dir) {
  char p[4400];
  size_t np = 0, nw = 0;
  snprintf(p, sizeof p, "%s/paths", dir);
  char *paths = slurp_file(p, &np);
  snprintf(p, sizeof p, "%s/stats", dir);
  char *want = slurp_file(p, &nw);
  int ok = paths && want;
  if (ok && nw && want[nw - 1] == '\n') want[--nw] = 0;
  size_t cap = nw + 8192, n = 0;
  char *got = ok ? malloc(cap) : NULL, *save = NULL;
  if (!got) ok = 0;
  for (char *f = ok ? strtok_r(paths, "\n", &save) : NULL; ok && f; f = strtok_r(NULL, "\n", &save)) {
    struct stat st;
    struct tm tm;
    char ts[64], tz[16], l[4700];
    if (lstat(f, &st) || !localtime_r(&st.st_mtim.tv_sec, &tm)) { ok = 0; break; }   /* lstat: `stat` without -L */
    strftime(ts, sizeof ts, "%Y-%m-%d %H:%M:%S", &tm);
    strftime(tz, sizeof tz, "%z", &tm);
    int k = snprintf(l, sizeof l, "%s%s %llu %llu %lld %s.%09ld %s", n ? "\n" : "", f, (unsigned long long)st.st_dev,
                     (unsigned long long)st.st_ino, (long long)st.st_size, ts, st.st_mtim.tv_nsec, tz);
    if (k < 0 || (size_t)k >= sizeof l || n + (size_t)k >= cap) { ok = 0; break; }
    memcpy(got + n, l, (size_t)k); n += (size_t)k;
  }
  ok = ok && n == nw && !memcmp(got, want, n);
  free(paths); free(want); free(got);
  return ok;
}

/* argv[0] is "mesh"; the engine is vs-embed's own */
int mesh_main_with(wasm_engine_t *eng, int argc, char **argv) {
  t_start = now_ns();
  engine = eng;
  static char cpath[4400];
  if (argc >= 7 && !strcmp(argv[1], "--cache-entry") && !strcmp(argv[3], "--leg") && !strcmp(argv[5], "--file")) {
    const char *dir = argv[2], *leg = argv[4], *file = argv[6];
    int given = 0;
    for (int i = 7; i < argc && strcmp(argv[i], "--"); i++) if (!strcmp(argv[i], "--workers")) given = 1;
    if (!run_cache_hit(dir)) {
      char **sv = malloc(sizeof(char *) * (size_t)(argc + 4));
      int k = 0;
      sv[k++] = "bash"; sv[k++] = (char *)leg; sv[k++] = "--cli"; sv[k++] = "mesh"; sv[k++] = (char *)file;
      for (int i = 7; i < argc; i++) sv[k++] = argv[i];
      sv[k] = NULL;
      setenv("VS_MESH_RUN_CACHE_SKIP", "1", 1);
      execvp("bash", sv);
      perror("vs-embed mesh: exec the leg's slow path");
      return 127;
    }
    snprintf(cpath, sizeof cpath, "%s/prog.threads.wasm", dir);
    argv[6] = cpath; argv += 5; argc -= 5;   /* "mesh" <module> [--workers N] [-- args] */
    if (!given) { long c = sysconf(_SC_NPROCESSORS_ONLN); nworkers = c > 0 ? (int)(c < MAXW ? c : MAXW) : 2; }
    argv[0] = "mesh";
  }
  if (argc < 2 || !strcmp(argv[1], "-h") || !strcmp(argv[1], "--help")) usage();
  const char *path = argv[1];
  prog_argv = malloc(sizeof(char *) * (argc + 1));
  prog_argv[0] = "program";
  prog_argc = 1;
  for (int i = 2; i < argc; i++) {
    if (!strcmp(argv[i], "--workers") && i + 1 < argc) nworkers = atoi(argv[++i]);
    else if (!strcmp(argv[i], "--no-alloc-id")) no_alloc = 1;
    else if (!strcmp(argv[i], "--")) { for (int j = i + 1; j < argc; j++) prog_argv[prog_argc++] = argv[j]; break; }
    else { fprintf(stderr, "vs-mesh: unknown argument: %s\n", argv[i]); usage(); }
  }
  if (nworkers < 1 || nworkers > MAXW) { fprintf(stderr, "vs-mesh: --workers must be 1..%d\n", MAXW); usage(); }
  load_sidecar(path);
  load_module(path);
  long long t_mod = now_ns();
  if (getenv("VS_MESH_PRECOMPILE_ONLY")) return 0;
  wasm_memorytype_t *mt = NULL;
  wasmtime_error_t *err;
  if ((err = wasmtime_memorytype_new((uint64_t)mem_initial, true, (uint64_t)mem_maximum, false, true, 16, &mt)))
    die(1, "memory type", err, NULL);
  if ((err = wasmtime_sharedmemory_new(engine, mt, &shm))) die(1, "shared memory", err, NULL);
  wasm_memorytype_delete(mt);
  long long need = tcb_base + tcb_size, have = (long long)wasmtime_sharedmemory_data_size(shm);
  if (have < need) {
    uint64_t prev;
    if ((err = wasmtime_sharedmemory_grow(shm, (uint64_t)((need - have + 65535) / 65536), &prev))) die(1, "grow", err, NULL);
  }
  /* THP, OFF unless VS_MESH_THP=1: transparent huge pages over the whole reservation (wasmtime reserves the maximum
   * as one anonymous mapping and grows it in place). MEASURED 2026-11-16 (race-nk LOG, vanilla R1, best of 7 A/B): m5 4w
   * minor faults 12,873 -> 4,505 and sys 70 -> 35 ms, but best wall 151.2 -> 153.4 ms and min fold 82 -> 87 ms: no
   * gain, so not the default. */
  if (getenv("VS_MESH_THP") && !strcmp(getenv("VS_MESH_THP"), "1")) {
    uint8_t *base = wasmtime_sharedmemory_data(shm);
    size_t len = (size_t)mem_maximum * 65536;
    uintptr_t a = (uintptr_t)base & ~(uintptr_t)(2 * 1024 * 1024 - 1);
    if (madvise((void *)a, len + ((uintptr_t)base - a), MADV_HUGEPAGE) && getenv("VS_MESH_STATS"))
      fprintf(stderr, "vs-embed mesh: madvise(MADV_HUGEPAGE) refused: %s\n", strerror(errno));
  }
  db_on = !getenv("VS_MESH_MMAP") || strcmp(getenv("VS_MESH_MMAP"), "0");
  db_populate = getenv("VS_MESH_MMAP_POPULATE") && !strcmp(getenv("VS_MESH_MMAP_POPULATE"), "1");
  pthread_t dbt;
  if (db_on) {   /* THE DOORBELL: the memory at its maximum (the page must exist), the version word, the environment */
    long long have2 = (long long)wasmtime_sharedmemory_data_size(shm), want2 = (long long)mem_maximum * 65536;
    uint64_t prev;
    if (have2 < want2 && (err = wasmtime_sharedmemory_grow(shm, (uint64_t)((want2 - have2) / 65536), &prev)))
      die(1, "grow to the doorbell page", err, NULL);
    if ((long long)wasmtime_sharedmemory_data_size(shm) < (long long)DOORBELL + 65536) {
      db_on = 0;   /* a memory whose maximum stops short of the page: no doorbell (the guest falls back to its reads) */
    } else {
      *(volatile int32_t *)(wasmtime_sharedmemory_data(shm) + DOORBELL + 52) = 1;
      setenv("VS_EVE_DOORBELL", "2147418112", 1);
      dbt = spawn_big(db_thread, NULL);
    }
  }
  pthread_barrier_init(&ready, NULL, nworkers + 1);
  pthread_barrier_init(&go, NULL, nworkers + 1);
  pthread_t ws[MAXW]; (void)ws;
  for (int w = 0; w < nworkers; w++) ws[w] = spawn_big(worker, (void *)(intptr_t)w);
  pthread_t mt_ = spawn_big(run_main, NULL);
  pthread_join(mt_, NULL);
  long long deadline = now_ns() + GRACE_NS;
  pthread_mutex_lock(&done_mu);
  while (done_count < nworkers) {
    long long r = deadline - now_ns();
    if (r <= 0) break;
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    long long ns = ts.tv_nsec + (r < 50000000LL ? r : 50000000LL);
    ts.tv_sec += ns / 1000000000LL;
    ts.tv_nsec = ns % 1000000000LL;
    pthread_cond_timedwait(&done_cv, &done_mu, &ts);
  }
  pthread_mutex_unlock(&done_mu);
  if (getenv("VS_MESH_STATS"))
    fprintf(stderr, "vs-embed mesh: stats module %.1f inst+ready %.1f thread_init %.1f main_end %.1f exit %.1f ms workers=%d snap-map %.2f ms\n",
            (t_mod - t_start) / 1e6, (t_inst - t_start) / 1e6, (t_init - t_start) / 1e6, (t_main_end - t_start) / 1e6,
            (now_ns() - t_start) / 1e6, nworkers, t_snap_ms);
  fflush(stdout);
  fflush(stderr);
  _exit(main_rc);
}
