// vs-eve-host — the wasmtime embedder of the cross-process mmap tier (vs/hosts/eve-mmap/NOTES.md).
//
//   vs-eve-host [--dir HOST::GUEST]… [--env NAME=VALUE]… [--eve-root DIR]… [--cache-path DIR] <program.wasm> [args…]
//
// Runs a linked VS program as `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y
// -W max-wasm-stack=67108864` would (WASI preview1: the arguments, the --env variables, the --dir preopens, the
// three stdio streams), with ONE capability more: a file's pages mapped into the program's own linear memory.
//
// The capability is not an import — the program's imports stay the 19 WASI functions every VS artifact carries.
// Before `_start` the host grows the program's shared memory to its 32,768-page maximum (2 GiB) and serves the
// DOORBELL: the last wasm page, 0x7FFF0000, which no slab region ever reaches (the slab's last region, slot 2046,
// ends at 0x7FF10000 — alloc.vs LAST_SOUND_REGION_SLOT). The program finds it through VS_EVE_DOORBELL in its
// environment. It reserves a window of consecutive slab regions ((mmap/reserve! n): no allocator ever hands a block
// out of them), posts a MAP request for a file, and a host thread maps the file MAP_SHARED | MAP_FIXED over the
// window. From then on the program's plain and atomic memory instructions ((mmap/i32 a), (mmap/cas-i32! a e d) …)
// operate on the very pages every other process mapping the file sees: an i32.atomic.rmw.cmpxchg there is the same
// lock cmpxchg the JVM's VarHandle and Node's native addon issue.
//
// The doorbell page (all little-endian; the program writes a request, the host answers):
//   +0  i32 state    0 idle · 3 claimed by a guest thread · 1 request posted · 2 answered
//   +4  i32 op       1 MAP · 2 EXTEND · 3 SIZE · 4 UNMAP · 5 PING (6 EVICT · 7 RESIDENT · 8 PAGE · 9 TIER: below)
//                    10 SYNC · 11 FLOCK · 12 FUNLOCK · 13 TRUNC (the durability ops, at op_sync below)
//   +8  i32 addr     MAP: where the window starts (64 KiB aligned); every other op: the window's start, its key
//   +12 i32 flags    MAP: bit 0 — create the file when it does not exist
//   +16 i64 len      MAP: the window's length (64 KiB multiple) · EXTEND: the size the file must reach
//   +24 i64 min      MAP: the file's minimum size (extended when smaller, never shrunk)
//   +32 i32 result   0, or the errno the host met (positive)
//   +40 i64 size     the file's size after the op
//   +48 i32 pathlen  MAP: the path's byte count (≤ 4032)
//   +52 i32 version  written 1 by the host before _start: the doorbell is served
//   +64 …            MAP: the path's bytes (a host path under one of the --eve-root directories)
// A file only ever grows: EXTEND is fallocate(0, size) — atomic against another process's growth, never a shrink
// (an fstat-then-ftruncate pair would shrink a file a third process grew in between); a filesystem without
// fallocate gets the fstat-then-ftruncate pair, the race eve's own runtimes run.
//
// THE PROGRAM'S OWN SLAB AS PER-PAGE FILES (L14 C11, C9, C10; VSv1's `cachePath`, 1b37d45e:src/vs/core.js:405-418 and
// src/vs/eve/alloc.js:468-492). With --cache-path DIR, after instantiation and before _start, the slab is file-backed:
// DIR/header.bin over [0, 64 KiB) and DIR/page.NNNN.bin over region NNNN (65536 + NNNN MiB, 1 MiB each, 0..2046), every
// one MAP_SHARED | MAP_FIXED, so every store the program makes is the file's. ADOPT-OR-FORMAT: when DIR/header.bin
// exists (a previous run's slab) the files are mapped as they are — the memory the program starts on is that run's
// slab, every pointer valid at the same address (the program image must be the same one: DIR/image.id, the program's
// byte length and FNV-1a-64, refuses another, exit 1); else they are FORMATTED from the instantiated memory (the
// header and the claimed regions written, the rest sparse). The program's environment gets VS_CACHE_PATH=DIR.
// An ADOPTED slab is the previous run's memory, header cells included — and some of those cells belong to a RUN, not to
// the slab: the rows of vs/src/vs/kernel/wasm/header-map.vs marked RUN-SCOPED. Four are program_runtime.vs's tier cells:
// PR_PAGE_TIER_OFF 156 (the run's page tier fn), PR_TIER_POLICY_OFF 164 (its working-set policy fn), PR_TIER_TICK_OFF 168
// (the read rows' tick) and PR_TIER_BUSY_OFF 172 (1 while a policy run is in progress, CAS-held). A run killed inside a
// policy run left 172 at 1, and every later run's policy would never run again (L14 round-3 audit M3); a dead run's fn
// values name closures of a program that is not running. The rest are EVERY lock word of the header (header-map.vs's lock
// rows, the C4 roster: 516 524 552 560 568 576 580 584 34484 34488 today): a run killed holding one left it set, and
// the next run spun on it without bound (model-migration D1). So adopt writes 0 to every run-scoped cell after mapping the
// header, before _start: a run starts with no tier, no policy, no policy in progress and every lock free, as a formatted
// slab does. The list is GENERATED from the registry (vs/scripts/check-header-map --run-scoped-c, which build runs into
// run_scoped_cells.h): a lock row the registry gains is cleared here with no edit, and the gate's R12 refuses a lock row
// not marked RUN-SCOPED. The clear presumes the run that left the slab is dead, so one run holds a --cache-path DIR at a
// time: DIR/run.lock, an exclusive flock for the process's life; a second run is refused (exit 1). The slab-scoped cells
// stay as the last run left them:
// PAGE_TABLE_ROOT_OFF 148 (the CID-to-region table), RUNTIME_ATOM_OFF 160 (the runtime atom a warm start reads),
// REGION_FL_OFF 176 (the region free list) — their structures live in the slab's regions, at the same addresses.
// Two ops more on the doorbell, the mechanism of the program's working-set policy (vs.tier, `.vs`): EVICT (msync, then
// madvise DONTNEED and fadvise DONTNEED — the region's pages leave memory; the next access refaults them from the file
// at the same address, so no pointer moves) and RESIDENT (the map of claimed regions with any page in memory —
// present in this process's page tables, read from /proc/self/pagemap; one bit per region at +64). Both refuse
// (ENOTSUP) without --cache-path: DONTNEED on anonymous memory would zero it.
//   +4  op           6 EVICT (addr: a region's start, len its bytes) · 7 RESIDENT (len: the region count n; the
//                    answer's size is how many of them are resident, the bitmap at +64)
// THE DISK TIER PAST 2 GiB (L14 C12, G3). A 32-bit slab addresses 2,047 regions, the slab directory may hold more page
// files than that (pages written by other slabs, a previous run's export): they are READ PAGE BY PAGE through a window —
// regions the program reserved ((mmap/reserve! n), mmap.vs) — that the host REMAPS over one page file after another.
// VS_EVE_WINDOW_MB (the knob eve_disk.vs already reads for its windows) bounds the resident bytes, never the total: a
// program reads the whole directory through a window of that size.
//   +4  op           8 PAGE (addr: a window region's start, 1 MiB aligned, not a file window of OP_MAP; len: the page
//                    file's index k, 0..65535; flags bit 1: PRIVATE): the region's present mapping is synced (its dirty
//                    pages reach their file: the files are the truth), then DIR/page.<k>.bin is mapped MAP_SHARED |
//                    MAP_FIXED over it — or, PRIVATE, MAP_PRIVATE | MAP_FIXED: a VALUE window (L14 unit 7: a page the
//                    program adopts through its CID-to-region table, whose header the kernel stamps — owner, eviction
//                    mark — in memory only; the file is never written through it, and the next remap drops those bytes);
//                    the answer's size is the remap count of this run. k = the region's own slot maps it back.
//                    ENOENT when the file does not exist, EINVAL for a file shorter than a region.
//                    9 TIER: the answer's size is the remap count; +64 i64 the remaps, +72 i64 the page files the
//                    directory holds (page.0000.bin … consecutively, past slot 2046 included), +80 i64 the host
//                    process's resident file-backed bytes (RssFile, /proc/self/status): what the window bound limits.
// At exit every mapping is msync'd.
//
// Exit: the program's WASI exit code; 134 when it traps (the trap's message on stderr); 2 for usage; 1 for a host
// failure before the program ran. C, the wasmtime 45.0.1 C API (vs/hosts/eve-mmap/build fetches and links it).
#define _GNU_SOURCE
#include <wasm.h>
#include <wasi.h>
#include <wasmtime.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define PAGES_MAX      32768u
#define DOORBELL       0x7FFF0000u
#define SLAB_CEILING   0x7FF10000u          // the end of the slab's last region (alloc.vs slot 2046)
#define DB_STATE       0
#define DB_OP          4
#define DB_ADDR        8
#define DB_FLAGS       12
#define DB_LEN         16
#define DB_MIN         24
#define DB_RESULT      32
#define DB_SIZE        40
#define DB_PATHLEN     48
#define DB_VERSION     52
#define DB_PATH        64
#define DB_PATH_MAX    4032
#define OP_MAP 1
#define OP_EXTEND 2
#define OP_SIZE 3
#define OP_UNMAP 4
#define OP_PING 5
#define OP_EVICT 6
#define OP_RESIDENT 7
#define OP_PAGE 8
#define OP_TIER 9
#define OP_SYNC 10
#define OP_FLOCK 11
#define OP_FUNLOCK 12
#define OP_TRUNC 13
#define HEADER_BYTES   65536u
#define REGION_BYTES   1048576u
#define REGION_SLOTS   2047u                // slots 0..2046 (alloc.vs LAST_SOUND_REGION_SLOT)
#define MAX_MAPS 256
#define DB_FLAG_PRIVATE 2                   // OP_PAGE flags bit 1: a MAP_PRIVATE value window (L14 unit 7)
// the run-scoped header cells an adopted slab starts clear: GENERATED from header-map.vs's RUN-SCOPED and lock rows by
// vs/scripts/check-header-map --run-scoped-c (build writes it beside the binary; see the header comment)
#include "run_scoped_cells.h"

typedef struct { uint32_t addr; uint64_t len; int fd; } mapping_t;

static uint8_t *g_base;                     // the shared memory's first byte
static size_t g_size;                       // its byte length (2 GiB once grown)
static mapping_t g_maps[MAX_MAPS];
static int g_nmaps;
static const char *g_roots[64];
static int g_nroots;
static volatile int g_stop;
static const char *g_cache;                 // --cache-path DIR (absolute), or NULL
static int64_t g_remaps;                     // OP_PAGE remaps this run (L14 C12)

static int32_t ld32(uint32_t off) { return __atomic_load_n((int32_t *)(g_base + DOORBELL + off), __ATOMIC_SEQ_CST); }
static void st32(uint32_t off, int32_t v) { __atomic_store_n((int32_t *)(g_base + DOORBELL + off), v, __ATOMIC_SEQ_CST); }
static int64_t ld64(uint32_t off) { int64_t v; memcpy(&v, g_base + DOORBELL + off, 8); return v; }
static void st64(uint32_t off, int64_t v) { memcpy(g_base + DOORBELL + off, &v, 8); }

static mapping_t *find_map(uint32_t addr) {
  for (int i = 0; i < g_nmaps; i++) if (g_maps[i].addr == addr && g_maps[i].fd >= 0) return &g_maps[i];
  return NULL;
}

// a path the program may map: absolute, no `..` component, under one of the --eve-root directories
static int path_allowed(const char *p) {
  if (p[0] != '/' || strstr(p, "/../") || (strlen(p) >= 3 && strcmp(p + strlen(p) - 3, "/..") == 0)) return 0;
  for (int i = 0; i < g_nroots; i++) {
    size_t n = strlen(g_roots[i]);
    if (strncmp(p, g_roots[i], n) == 0 && (p[n] == '/' || g_roots[i][n - 1] == '/')) return 1;
  }
  return 0;
}

static int grow_file(int fd, uint64_t want) {
  if (fallocate(fd, 0, 0, (off_t)want) == 0) return 0;
  if (errno != EOPNOTSUPP && errno != ENOSYS) return errno;
  struct stat sb;
  if (fstat(fd, &sb) != 0) return errno;
  if ((uint64_t)sb.st_size < want && ftruncate(fd, (off_t)want) != 0) return errno;
  return 0;
}

static int64_t file_size(int fd) { struct stat sb; return fstat(fd, &sb) == 0 ? (int64_t)sb.st_size : -1; }

static int op_map(uint32_t addr, uint64_t len, uint64_t min, int create, const char *path, int64_t *size) {
  if (!path_allowed(path)) return EACCES;
  if (addr % 65536 || len == 0 || len % 65536) return EINVAL;
  if ((uint64_t)addr + len > SLAB_CEILING) return EINVAL;       // never over the doorbell or past the slab's ceiling
  if (find_map(addr)) return EEXIST;
  if (g_nmaps == MAX_MAPS) return ENOMEM;
  int fd = open(path, O_RDWR | O_CLOEXEC | (create ? O_CREAT : 0), 0644);
  if (fd < 0) return errno;
  int e = min ? grow_file(fd, min) : 0;
  if (e) { close(fd); return e; }
  void *p = mmap(g_base + addr, len, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED, fd, 0);
  if (p == MAP_FAILED) { e = errno; close(fd); return e; }
  g_maps[g_nmaps++] = (mapping_t){addr, len, fd};
  *size = file_size(fd);
  return 0;
}

// the path of the file that backs slab address a (a region's start, or 0 for the header)
static void slab_path(char *out, size_t n, uint32_t a) {
  if (a < HEADER_BYTES) snprintf(out, n, "%s/header.bin", g_cache);
  else snprintf(out, n, "%s/page.%04u.bin", g_cache, (a - HEADER_BYTES) / REGION_BYTES);
}

// map the file that backs [a, a + len) (one header or one region) over it; `fmt` writes the memory's present bytes
// into a new file first (format), skipping 4 KiB pages that are all zero so a file stays sparse
static int map_slab_unit(uint32_t a, uint32_t len, int fmt) {
  char path[PATH_MAX];
  slab_path(path, sizeof path, a);
  int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
  if (fd < 0) return errno;
  struct stat sb;
  if (fstat(fd, &sb) != 0) { int e = errno; close(fd); return e; }
  if ((uint64_t)sb.st_size < len && ftruncate(fd, (off_t)len) != 0) { int e = errno; close(fd); return e; }
  if (fmt) {
    static const uint8_t zero[4096];
    for (uint32_t o = 0; o < len; o += 4096)
      if (memcmp(g_base + a + o, zero, 4096) != 0 && pwrite(fd, g_base + a + o, 4096, (off_t)o) != 4096) {
        int e = errno; close(fd); return e ? e : EIO;
      }
  }
  void *p = mmap(g_base + a, len, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED, fd, 0);
  int e = p == MAP_FAILED ? errno : 0;
  close(fd);                                // the mapping keeps the file; 2,048 descriptors are not held open
  return e;
}

// the region files back over [addr, addr + len) again (a window the program unmapped)
static int map_slab_range(uint32_t addr, uint64_t len) {
  for (uint64_t a = addr; a < addr + len; a += REGION_BYTES) {
    int e = map_slab_unit((uint32_t)a, REGION_BYTES, 0);
    if (e) return e;
  }
  return 0;
}

static uint64_t fnv1a(const uint8_t *p, size_t n) {
  uint64_t h = 1469598103934665603ull;
  for (size_t i = 0; i < n; i++) { h ^= p[i]; h *= 1099511628211ull; }
  return h;
}

// --cache-path: adopt the slab DIR holds, or format DIR from the instantiated memory (see the header comment)
static int slab_adopt_or_format(const uint8_t *image, size_t image_len, int *adopted) {
  char path[PATH_MAX], want[64], have[64] = {0};
  snprintf(want, sizeof want, "%zu %016llx\n", image_len, (unsigned long long)fnv1a(image, image_len));
  // ONE RUN PER SLAB (D1): the clear of the run-scoped cells below is sound only when the run that left the slab is
  // dead. DIR/run.lock is held (flock, exclusive) for this process's life — the kernel drops it however the run ends —
  // and a second run on a DIR a live run holds is refused, not handed that run's locks.
  snprintf(path, sizeof path, "%s/run.lock", g_cache);
  int lk = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
  if (lk < 0) return errno;
  if (flock(lk, LOCK_EX | LOCK_NB) != 0) {
    int e = errno;
    close(lk);
    if (e == EWOULDBLOCK) fprintf(stderr, "vs-eve-host: --cache-path %s: a live run holds this slab (run.lock)\n", g_cache);
    return e == EWOULDBLOCK ? EBUSY : e;
  }
  snprintf(path, sizeof path, "%s/header.bin", g_cache);
  *adopted = access(path, F_OK) == 0;
  snprintf(path, sizeof path, "%s/image.id", g_cache);
  if (*adopted) {
    FILE *f = fopen(path, "r");
    if (!f || !fgets(have, sizeof have, f) || strcmp(have, want) != 0) {
      if (f) fclose(f);
      fprintf(stderr, "vs-eve-host: --cache-path %s holds the slab of another program (image.id %s, this one %s)",
              g_cache, have[0] ? have : "missing\n", want);
      return EINVAL;
    }
    fclose(f);
  } else {
    FILE *f = fopen(path, "w");
    if (!f || fputs(want, f) < 0 || fclose(f) != 0) return errno ? errno : EIO;
  }
  // formatted: the regions the image claimed hold bytes; the rest of the slab is sparse files of zeroes. Page files past
  // slot 2046 (L14 C12) are not mapped at start — a 32-bit slab addresses 2,047 regions — and are read through a window
  // (OP_PAGE).
  uint32_t claimed = *(uint32_t *)g_base;   // REGION_CTR_OFF (alloc.vs), read before any mapping replaces it
  int e = map_slab_unit(0, HEADER_BYTES, !*adopted);
  if (!e && *adopted)                       // a run starts with no tier, no policy, no policy run in progress (M3)
    for (size_t c = 0; c < sizeof RUN_SCOPED_CELLS / sizeof RUN_SCOPED_CELLS[0]; c++)   // and every lock free (D1)
      for (uint32_t w = 0; w < RUN_SCOPED_CELLS[c][1]; w += 4)
        __atomic_store_n((int32_t *)(g_base + RUN_SCOPED_CELLS[c][0] + w), 0, __ATOMIC_SEQ_CST);
  for (uint32_t k = 0; !e && k < REGION_SLOTS; k++)
    e = map_slab_unit(HEADER_BYTES + k * REGION_BYTES, REGION_BYTES, !*adopted && k < claimed);
  return e;
}

static int op_evict(uint32_t addr, uint64_t len) {
  if (!g_cache) return ENOTSUP;
  if (addr < HEADER_BYTES || (addr - HEADER_BYTES) % REGION_BYTES || len == 0 || len % REGION_BYTES) return EINVAL;
  if ((uint64_t)addr + len > SLAB_CEILING) return EINVAL;
  if (find_map(addr)) return EBUSY;                     // a program window, not the slab's own file
  if (msync(g_base + addr, len, MS_SYNC) != 0) return errno;
  if (madvise(g_base + addr, len, MADV_DONTNEED) != 0) return errno;
  for (uint64_t a = addr; a < addr + len; a += REGION_BYTES) {
    char path[PATH_MAX];
    slab_path(path, sizeof path, (uint32_t)a);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd >= 0) { (void)posix_fadvise(fd, 0, REGION_BYTES, POSIX_FADV_DONTNEED); close(fd); }
  }
  return 0;
}

// the bitmap of regions 0..n-1 with any page in memory, at the doorbell's +64; *count the regions set; and, as an i64 at
// the doorbell's +64+256 (DB_RES_PAGES, past the largest bitmap: 2,047 regions = 256 B), the 4 KiB pages of those regions in
// memory — the working set in bytes, which a region count overstates (a region with one page in memory reads resident:
// an allocator walk that reads every region's header makes every region resident; L14 unit 7 round 2, M2). And (round 3,
// M2): a second bitmap at +64+320 (DB_RES_DATA) — the regions with MORE than RES_HDR_PAGES (32) pages in memory, i.e. a
// page of data beyond the allocator's header area. MEASURED (vs/test-xfail/persistence-tiers/probes/peak_regions.vs, a
// c9p-shaped program, 511 claimed regions): the allocator's page walk (alloc.vs scan_pages_for_free) leaves exactly 32 pages
// (128 KiB) resident in 391 regions; a policy counting those regions' evictions and reloads counts header churn, not data.
//
// THE RULER (F10, 2026-10-16): "in memory"
// means present in THIS process's page tables, counted from /proc/self/pagemap — bit 63 of each 8-byte entry; the PFN
// field is never read (it is zeroed for unprivileged readers since Linux 4.2, the present bit is not). This op used to
// count mincore bits over the regions' mappings, but mincore reports page-cache presence, not residency: one fault
// re-caches essentially a region's whole 1 MiB file, so a walk touching one header page per region read back as 256
// pages per region and the working-set bound broke on pages the process did not hold (fix wave C's F10 diagnosis).
// MEASURED (probes/ruler_probe.c, this exact geometry): one page touched per region after a drop reads 254-256 pages
// by mincore and 16 by pagemap (the fault-around window the touch actually maps); a second process reading the same
// files charges this process 256 pages per region by mincore and 0 by pagemap. The scan is one pread over the slab
// span — at 511 regions 0.8 ms against the mincore loop's 45.9 ms (252.9 ms at the 2,047-region ceiling against
// pagemap's 3.4 ms), and one instant instead of a smear.
#define DB_RES_PAGES (DB_PATH + 256)
#define DB_RES_DATA  (DB_PATH + 320)
#define RES_HDR_PAGES 32
static int g_pm_fd = -1;                     // /proc/self/pagemap, opened on first OP_RESIDENT
static uint64_t *g_pm;                       // REGION_SLOTS * (REGION_BYTES / 4096) entries, allocated with it
static int op_resident(uint32_t n, int64_t *count) {
  if (!g_cache) return ENOTSUP;
  if (n > REGION_SLOTS || n > (uint32_t)(DB_PATH_MAX * 8)) return EINVAL;
  if (g_pm_fd < 0) {
    g_pm_fd = open("/proc/self/pagemap", O_RDONLY | O_CLOEXEC);
    if (g_pm_fd < 0) return errno;
    g_pm = malloc((size_t)REGION_SLOTS * (REGION_BYTES / 4096) * sizeof(uint64_t));
    if (!g_pm) return ENOMEM;
  }
  size_t want = (size_t)n * (REGION_BYTES / 4096) * sizeof(uint64_t), got = 0;
  off_t off = (off_t)(((uintptr_t)g_base + HEADER_BYTES) / 4096) * (off_t)sizeof(uint64_t);
  while (got < want) {
    ssize_t r = pread(g_pm_fd, (char *)g_pm + got, want - got, off + (off_t)got);
    if (r < 0) return errno;
    if (r == 0) return EIO;
    got += (size_t)r;
  }
  uint8_t *bits = g_base + DOORBELL + DB_PATH, *data = g_base + DOORBELL + DB_RES_DATA;
  memset(bits, 0, (n + 7) / 8);
  memset(data, 0, (n + 7) / 8);
  int64_t c = 0, pages = 0;
  for (uint32_t k = 0; k < n; k++) {
    uint32_t in = 0;
    for (uint32_t i = 0; i < REGION_BYTES / 4096; i++)
      if (g_pm[(size_t)k * (REGION_BYTES / 4096) + i] >> 63) in++;
    pages += in;
    if (in) { bits[k / 8] |= (uint8_t)(1u << (k % 8)); c++; }
    if (in > RES_HDR_PAGES) data[k / 8] |= (uint8_t)(1u << (k % 8));
  }
  *count = c;
  st64(DB_RES_PAGES, pages);
  return 0;
}

// the page files DIR holds: page.0000.bin, page.0001.bin, … consecutively (past slot 2046 included)
static int64_t page_files(void) {
  char p[PATH_MAX];
  int64_t k = 0;
  for (; k < 65536; k++) {
    snprintf(p, sizeof p, "%s/page.%04u.bin", g_cache, (unsigned)k);
    if (access(p, F_OK) != 0) break;
  }
  return k;
}

// the process's resident file-backed bytes (RssFile in /proc/self/status), or -1
static int64_t rss_file(void) {
  FILE *f = fopen("/proc/self/status", "r");
  if (!f) return -1;
  char line[256];
  int64_t v = -1;
  while (fgets(line, sizeof line, f))
    if (strncmp(line, "RssFile:", 8) == 0) { v = strtoll(line + 8, NULL, 10) * 1024; break; }
  fclose(f);
  return v;
}

// OP_PAGE: page file k remapped over the window region at addr (see the header comment, L14 C12)
static int op_page(uint32_t addr, uint64_t k, int priv, int64_t *size) {
  if (!g_cache) return ENOTSUP;
  if (addr < HEADER_BYTES || (addr - HEADER_BYTES) % REGION_BYTES || (uint64_t)addr + REGION_BYTES > SLAB_CEILING) return EINVAL;
  if (k > 65535) return EINVAL;
  if (find_map(addr)) return EBUSY;                     // a file window of OP_MAP is the program's, not the tier's
  char path[PATH_MAX];
  snprintf(path, sizeof path, "%s/page.%04u.bin", g_cache, (unsigned)k);
  int fd = open(path, O_RDWR | O_CLOEXEC);
  if (fd < 0) return errno;
  int64_t n = file_size(fd);
  if (n < (int64_t)REGION_BYTES) { close(fd); return EINVAL; }   // a short file would SIGBUS the reader
  if (msync(g_base + addr, REGION_BYTES, MS_SYNC) != 0) { int e = errno; close(fd); return e; }
  void *p = mmap(g_base + addr, REGION_BYTES, PROT_READ | PROT_WRITE, (priv ? MAP_PRIVATE : MAP_SHARED) | MAP_FIXED, fd, 0);
  int e = p == MAP_FAILED ? errno : 0;
  close(fd);
  if (e) return e;
  *size = ++g_remaps;
  return 0;
}

// ── durability ops (eve durability spike, 2026-10-27): SYNC, FLOCK, FUNLOCK, TRUNC ─────────────────────────────
// OP_SYNC (addr: any address inside a file window; len: the byte count from addr, 0 = to the window's end):
// msync(MS_SYNC) of the page-aligned range — the force the other eve seats answer with MappedByteBuffer.force /
// the Node addon's msync export. The answer's size is the bytes synced.
// OP_FLOCK / OP_FUNLOCK (addr: a window's start, its key; len field: the lock's byte offset in the file; min
// field: the lock's byte length, 0 = to EOF): an exclusive fcntl lock on the window's file, held by this host
// process across doorbell round trips until FUNLOCK or exit. The mechanism is F_OFD_SETLK (open-file-description
// locks): measured on this platform to mutually exclude with the JVM seat's FileChannel.lock in both directions
// (classic F_SETLK excludes it too; flock(2) and mkdir lock directories do NOT interact with it at all — the Node
// seat's mkdir lock lives in that separate domain, a pre-existing gap between the JVM and Node seats as well).
// OFD over classic: a classic lock drops when the process closes ANY descriptor on the file; an OFD lock is owned
// by the mapping's own descriptor, which the host holds for the window's life. The host answers ONE non-blocking
// attempt (EAGAIN when another process holds it); the guest spins, so this thread never blocks the doorbell.
// OP_TRUNC (addr: a window's start; len: the new size): ftruncate — EXTEND only grows by design; the journal's
// checkpoint/compact shrinks, and names its own op.
#define MAX_LOCKS 64
typedef struct { int fd; int64_t start; int64_t len; int count; } held_lock_t;
static held_lock_t g_locks[MAX_LOCKS];
static int g_nlocks;

static int op_sync(uint32_t addr, uint64_t len, int64_t *size) {
  mapping_t *m = NULL;
  for (int i = 0; i < g_nmaps; i++)
    if (g_maps[i].fd >= 0 && addr >= g_maps[i].addr && (uint64_t)addr < (uint64_t)g_maps[i].addr + g_maps[i].len) { m = &g_maps[i]; break; }
  if (!m) return ENOENT;
  uint64_t beg = addr & ~4095ull, end = len == 0 ? (uint64_t)m->addr + m->len : (uint64_t)addr + len;
  uint64_t mend = (uint64_t)m->addr + m->len;
  if (end > mend) end = mend;
  if (msync(g_base + beg, (size_t)(end - beg), MS_SYNC) != 0) return errno;
  *size = (int64_t)(end - beg);
  return 0;
}

static int op_flock(uint32_t addr, int64_t off, int64_t len, int unlock) {
  mapping_t *m = find_map(addr);
  if (!m) return ENOENT;
  for (int i = 0; i < g_nlocks; i++)
    if (g_locks[i].fd == m->fd && g_locks[i].start == off && g_locks[i].len == len) {
      if (!unlock) { g_locks[i].count++; return 0; }
      if (g_locks[i].count > 1) { g_locks[i].count--; return 0; }
      struct flock fl = {0};
      fl.l_type = F_UNLCK; fl.l_whence = SEEK_SET; fl.l_start = off; fl.l_len = len;
      if (fcntl(m->fd, F_OFD_SETLK, &fl) != 0) return errno;
      g_locks[i] = g_locks[--g_nlocks];
      return 0;
    }
  if (unlock) return 0;                       // releasing a lock this process does not hold: nothing to do
  if (g_nlocks == MAX_LOCKS) return ENOMEM;
  struct flock fl = {0};
  fl.l_type = F_WRLCK; fl.l_whence = SEEK_SET; fl.l_start = off; fl.l_len = len;
  if (fcntl(m->fd, F_OFD_SETLK, &fl) != 0) return errno;
  g_locks[g_nlocks++] = (held_lock_t){m->fd, off, len, 1};
  return 0;
}

static int op_trunc(uint32_t addr, uint64_t size, int64_t *out) {
  mapping_t *m = find_map(addr);
  if (!m) return ENOENT;
  if (ftruncate(m->fd, (off_t)size) != 0) return errno;
  *out = file_size(m->fd);
  return 0;
}

static int op_unmap(uint32_t addr) {
  mapping_t *m = find_map(addr);
  if (!m) return ENOENT;
  // anonymous zero pages back over the window: the regions stay the program's (reserved forever), now unshared — or,
  // under --cache-path, the region files that back the slab there
  if (g_cache) {
    int e = map_slab_range(m->addr, m->len);
    if (e) return e;
  } else if (mmap(g_base + m->addr, m->len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0) == MAP_FAILED)
    return errno;
  close(m->fd);
  m->fd = -1;
  return 0;
}

static void serve(void) {
  int op = ld32(DB_OP), e = 0;
  uint32_t addr = (uint32_t)ld32(DB_ADDR);
  int64_t size = -1;
  mapping_t *m;
  switch (op) {
  case OP_MAP: {
    int32_t n = ld32(DB_PATHLEN);
    if (n <= 0 || n > DB_PATH_MAX) { e = ENAMETOOLONG; break; }
    char path[DB_PATH_MAX + 1];
    memcpy(path, g_base + DOORBELL + DB_PATH, (size_t)n);
    path[n] = 0;
    e = op_map(addr, (uint64_t)ld64(DB_LEN), (uint64_t)ld64(DB_MIN), ld32(DB_FLAGS) & 1, path, &size);
    break;
  }
  case OP_EXTEND:
    if (!(m = find_map(addr))) { e = ENOENT; break; }
    if ((uint64_t)ld64(DB_LEN) > m->len) { e = EFBIG; break; }   // past the window: the program must map a larger one
    e = grow_file(m->fd, (uint64_t)ld64(DB_LEN));
    size = file_size(m->fd);
    break;
  case OP_SIZE:
    if (!(m = find_map(addr))) { e = ENOENT; break; }
    size = file_size(m->fd);
    break;
  case OP_UNMAP: e = op_unmap(addr); break;
  case OP_PING: break;
  case OP_EVICT: e = op_evict(addr, (uint64_t)ld64(DB_LEN)); break;
  case OP_RESIDENT: e = op_resident((uint32_t)ld64(DB_LEN), &size); break;
  case OP_PAGE: e = op_page(addr, (uint64_t)ld64(DB_LEN), ld32(DB_FLAGS) & DB_FLAG_PRIVATE, &size); break;
  case OP_TIER:
    if (!g_cache) { e = ENOTSUP; break; }
    size = g_remaps;
    st64(DB_PATH, g_remaps);
    st64(DB_PATH + 8, page_files());
    st64(DB_PATH + 16, rss_file());
    break;
  case OP_SYNC: e = op_sync(addr, (uint64_t)ld64(DB_LEN), &size); break;
  case OP_FLOCK: e = op_flock(addr, ld64(DB_LEN), ld64(DB_MIN), 0); break;
  case OP_FUNLOCK: e = op_flock(addr, ld64(DB_LEN), ld64(DB_MIN), 1); break;
  case OP_TRUNC: e = op_trunc(addr, (uint64_t)ld64(DB_LEN), &size); break;
  default: e = ENOSYS;
  }
  st64(DB_SIZE, size);
  st32(DB_RESULT, e);
  st32(DB_STATE, 2);
}

static void *doorbell_thread(void *arg) {
  (void)arg;
  long nap = 20000;                         // ns; doubles to 1 ms while idle, back to 20 µs after a request
  while (!g_stop) {
    if (ld32(DB_STATE) == 1) { serve(); nap = 20000; continue; }
    struct timespec ts = {0, nap};
    nanosleep(&ts, NULL);
    if (nap < 1000000) nap *= 2;
  }
  return NULL;
}

// A guest access past a mapped file's end raises SIGBUS (the window is longer than the file); wasmtime turns
// SIGSEGV into a trap but leaves SIGBUS to its default, a silent kill. Name the access instead: the guest
// address, the window and the file offset — a protocol bug reads as one line. async-signal-safe writes only.
static void put(const char *s) { ssize_t r = write(2, s, strlen(s)); (void)r; }
static void put_hex(uint64_t v) {
  char b[19]; b[18] = 0; int i = 17;
  do { b[i--] = "0123456789abcdef"[v & 15]; v >>= 4; } while (v && i > 1);
  b[i--] = 'x'; b[i] = '0'; put(b + i);
}
static void on_sigbus(int sig, siginfo_t *si, void *uc) {
  (void)sig; (void)uc;
  uint8_t *p = (uint8_t *)si->si_addr;
  put("vs-eve-host: SIGBUS — the program touched a mapped page past its file's end: guest address ");
  if (g_base && p >= g_base && p < g_base + g_size) {
    uint32_t ga = (uint32_t)(p - g_base);
    put_hex(ga);
    for (int i = 0; i < g_nmaps; i++)
      if (g_maps[i].fd >= 0 && ga >= g_maps[i].addr && ga < g_maps[i].addr + g_maps[i].len) {
        put(", window "); put_hex(g_maps[i].addr); put(" +"); put_hex(ga - g_maps[i].addr);
        struct stat sb;
        if (fstat(g_maps[i].fd, &sb) == 0) { put(", file size "); put_hex((uint64_t)sb.st_size); }
      }
  } else put_hex((uint64_t)(uintptr_t)p);
  put("\n");
  _exit(135);
}

static void fail(const char *what, wasmtime_error_t *err, wasm_trap_t *trap) {
  wasm_byte_vec_t msg = {0, NULL};
  if (err) wasmtime_error_message(err, &msg);
  else if (trap) wasm_trap_message(trap, &msg);
  fprintf(stderr, "vs-eve-host: %s%s%.*s\n", what, msg.size ? ": " : "", (int)msg.size, msg.data ? msg.data : "");
  exit(1);
}

static void usage(void) {
  fprintf(stderr, "usage: vs-eve-host [--dir HOST::GUEST]... [--env NAME=VALUE]... [--eve-root DIR]... "
                  "[--cache-path DIR] <program.wasm> [args...]\n");
  exit(2);
}

int main(int argc, char **argv) {
  const char *dirs[64], *envs[256];
  int ndirs = 0, nenvs = 0, i = 1;
  for (; i < argc && strncmp(argv[i], "--", 2) == 0; i++) {
    if (strcmp(argv[i], "--") == 0) { i++; break; }
    if (i + 1 >= argc) usage();
    if (strcmp(argv[i], "--dir") == 0 && ndirs < 64) dirs[ndirs++] = argv[++i];
    else if (strcmp(argv[i], "--env") == 0 && nenvs < 255) envs[nenvs++] = argv[++i];
    else if (strcmp(argv[i], "--eve-root") == 0 && g_nroots < 64) {
      char *r = realpath(argv[++i], NULL);
      if (!r) { fprintf(stderr, "vs-eve-host: --eve-root %s: %s\n", argv[i], strerror(errno)); return 1; }
      g_roots[g_nroots++] = r;
    } else if (strcmp(argv[i], "--cache-path") == 0) {
      const char *d = argv[++i];
      if (mkdir(d, 0755) != 0 && errno != EEXIST) { fprintf(stderr, "vs-eve-host: --cache-path %s: %s\n", d, strerror(errno)); return 1; }
      g_cache = realpath(d, NULL);
      if (!g_cache) { fprintf(stderr, "vs-eve-host: --cache-path %s: %s\n", d, strerror(errno)); return 1; }
    } else usage();
  }
  if (i >= argc) usage();
  const char *program = argv[i];

  FILE *f = fopen(program, "rb");
  if (!f) { fprintf(stderr, "vs-eve-host: %s: %s\n", program, strerror(errno)); return 1; }
  fseek(f, 0, SEEK_END);
  long n = ftell(f);
  fseek(f, 0, SEEK_SET);
  wasm_byte_vec_t bin;
  wasm_byte_vec_new_uninitialized(&bin, (size_t)n);
  if (fread(bin.data, 1, (size_t)n, f) != (size_t)n) { fprintf(stderr, "vs-eve-host: short read %s\n", program); return 1; }
  fclose(f);

  wasm_config_t *cfg = wasm_config_new();
  wasmtime_config_wasm_threads_set(cfg, true);
  wasmtime_config_shared_memory_set(cfg, true);
  wasmtime_config_wasm_exceptions_set(cfg, true);
  wasmtime_config_async_stack_size_set(cfg, 67108864 + 2097152);   // the engine refuses a wasm stack past it
  wasmtime_config_max_wasm_stack_set(cfg, 67108864);
  wasm_engine_t *engine = wasm_engine_new_with_config(cfg);
  wasmtime_store_t *store = wasmtime_store_new(engine, NULL, NULL);
  wasmtime_context_t *cx = wasmtime_store_context(store);

  wasmtime_module_t *module = NULL;
  wasmtime_error_t *err = wasmtime_module_new(engine, (uint8_t *)bin.data, bin.size, &module);
  uint64_t image_len = bin.size;
  uint8_t *image = NULL;
  if (g_cache) { image = malloc(bin.size); if (image) memcpy(image, bin.data, bin.size); }
  wasm_byte_vec_delete(&bin);
  if (err) fail("compiling the program", err, NULL);

  wasi_config_t *wasi = wasi_config_new();
  wasi_config_set_argv(wasi, (size_t)(argc - i), (const char **)(argv + i));
  char db_env[64];
  snprintf(db_env, sizeof db_env, "VS_EVE_DOORBELL=%u", DOORBELL);
  envs[nenvs++] = db_env;
  char cache_env[PATH_MAX + 16];
  if (g_cache) { snprintf(cache_env, sizeof cache_env, "VS_CACHE_PATH=%s", g_cache); envs[nenvs++] = cache_env; }
  const char *names[256], *values[256];
  char *copies[256];
  for (int k = 0; k < nenvs; k++) {
    copies[k] = strdup(envs[k]);
    char *eq = strchr(copies[k], '=');
    if (!eq) { fprintf(stderr, "vs-eve-host: --env %s: NAME=VALUE expected\n", envs[k]); return 2; }
    *eq = 0;
    names[k] = copies[k];
    values[k] = eq + 1;
  }
  wasi_config_set_env(wasi, (size_t)nenvs, names, values);
  wasi_config_inherit_stdin(wasi);
  wasi_config_inherit_stdout(wasi);
  wasi_config_inherit_stderr(wasi);
  for (int k = 0; k < ndirs; k++) {
    char *spec = strdup(dirs[k]), *sep = strstr(spec, "::");
    const char *host = spec, *guest = spec;
    if (sep) { *sep = 0; guest = sep + 2; }
    if (!wasi_config_preopen_dir(wasi, host, guest, WASMTIME_WASI_DIR_PERMS_READ | WASMTIME_WASI_DIR_PERMS_WRITE,
                                 WASMTIME_WASI_FILE_PERMS_READ | WASMTIME_WASI_FILE_PERMS_WRITE)) {
      fprintf(stderr, "vs-eve-host: --dir %s: cannot preopen\n", dirs[k]);
      return 1;
    }
  }
  err = wasmtime_context_set_wasi(cx, wasi);
  if (err) fail("configuring WASI", err, NULL);

  wasmtime_linker_t *linker = wasmtime_linker_new(engine);
  err = wasmtime_linker_define_wasi(linker);
  if (err) fail("defining WASI", err, NULL);
  wasmtime_instance_t inst;
  wasm_trap_t *trap = NULL;
  err = wasmtime_linker_instantiate(linker, cx, module, &inst, &trap);
  if (err || trap) fail("instantiating the program", err, trap);

  wasmtime_extern_t ex;
  if (!wasmtime_instance_export_get(cx, &inst, "memory", 6, &ex) || ex.kind != WASMTIME_EXTERN_SHAREDMEMORY) {
    fprintf(stderr, "vs-eve-host: the program exports no shared memory\n");
    return 1;
  }
  wasmtime_sharedmemory_t *mem = ex.of.sharedmemory;
  uint64_t cur = wasmtime_sharedmemory_size(mem), prev = 0;
  if (cur < PAGES_MAX) {
    err = wasmtime_sharedmemory_grow(mem, PAGES_MAX - cur, &prev);
    if (err) fail("growing the memory to its 2 GiB maximum", err, NULL);
  }
  g_base = wasmtime_sharedmemory_data(mem);
  g_size = wasmtime_sharedmemory_data_size(mem);
  if (g_size < (size_t)DOORBELL + 65536) { fprintf(stderr, "vs-eve-host: memory is %zu B, short of the doorbell\n", g_size); return 1; }
  memset(g_base + DOORBELL, 0, 65536);
  st32(DB_VERSION, 1);
  if (g_cache) {
    int adopted = 0;
    if (!image) { fprintf(stderr, "vs-eve-host: --cache-path: no memory for the image id\n"); return 1; }
    int e = slab_adopt_or_format(image, image_len, &adopted);
    free(image);
    if (e) { fprintf(stderr, "vs-eve-host: --cache-path %s: %s\n", g_cache, strerror(e)); return 1; }
  }

  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_sigaction = on_sigbus;
  sa.sa_flags = SA_SIGINFO;
  sigaction(SIGBUS, &sa, NULL);
  pthread_t th;
  if (pthread_create(&th, NULL, doorbell_thread, NULL) != 0) { fprintf(stderr, "vs-eve-host: no doorbell thread\n"); return 1; }

  if (!wasmtime_instance_export_get(cx, &inst, "_start", 6, &ex) || ex.kind != WASMTIME_EXTERN_FUNC) {
    fprintf(stderr, "vs-eve-host: the program exports no _start\n");
    return 1;
  }
  int status = 0;
  err = wasmtime_func_call(cx, &ex.of.func, NULL, 0, NULL, 0, &trap);
  if (err) {
    if (!wasmtime_error_exit_status(err, &status)) {
      wasm_byte_vec_t msg;
      wasmtime_error_message(err, &msg);
      fprintf(stderr, "vs-eve-host: the program trapped: %.*s\n", (int)msg.size, msg.data);
      status = 134;
    }
  } else if (trap) {
    wasm_byte_vec_t msg;
    wasm_trap_message(trap, &msg);
    fprintf(stderr, "vs-eve-host: the program trapped: %.*s\n", (int)msg.size, msg.data);
    status = 134;
  }
  g_stop = 1;
  pthread_join(th, NULL);
  if (g_cache) msync(g_base, SLAB_CEILING, MS_SYNC);
  fflush(stdout);
  _exit(status);
}
