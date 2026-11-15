// ruler_probe.c — F10 residency design probe (probe scale, not product code).
//
// Question: for the slab's per-region page files (1 MiB each, MAP_SHARED, the exact
// geometry vs-eve-host maps), what do the two candidate rulers report?
//   (a) mincore over each region's mapping      — the shipped ruler (op_resident)
//   (b) /proc/self/pagemap present bits         — the page-table ruler (proposed)
// Scenarios mirror the c9p mechanism from fix wave C's diagnosis: drop (the host's
// OP_EVICT sequence), one-page touch (an allocator walk's contact with a region),
// scattered touches (a sum's leaves + walk), a header-area walk, a full read.
// Build: cc -O2 -o ruler_probe ruler_probe.c ; run in a scratch dir on disk.
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <time.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <signal.h>

#define PAGE 4096
#define REGION (1024*1024)
#define PAGES_PER_REGION (REGION/PAGE)   // 256

static int N;                 // region count
static uint8_t *base;         // contiguous mapping of all regions
static int *fds;

static void die(const char *m) { perror(m); exit(1); }

static void drop_region(int k) {          // op_evict's exact sequence, one region
  uint8_t *a = base + (size_t)k * REGION;
  if (msync(a, REGION, MS_SYNC) != 0) die("msync");
  if (madvise(a, REGION, MADV_DONTNEED) != 0) die("madvise");
  if (posix_fadvise(fds[k], 0, REGION, POSIX_FADV_DONTNEED) != 0) die("fadvise");
}
static void drop_all(void) { for (int k = 0; k < N; k++) drop_region(k); }

// ruler (a): the shipped host logic — one mincore per region, count set bits.
static long count_mincore(long *per_region) {
  unsigned char vec[PAGES_PER_REGION];
  long total = 0;
  for (int k = 0; k < N; k++) {
    if (mincore(base + (size_t)k * REGION, REGION, vec) != 0) die("mincore");
    long in = 0;
    for (int i = 0; i < PAGES_PER_REGION; i++) if (vec[i] & 1) in++;
    per_region[k] = in; total += in;
  }
  return total;
}

// ruler (b): one pread of /proc/self/pagemap over the whole span, count bit 63.
static int pm_fd = -1;
static uint64_t *pm_buf;
static long count_pagemap(long *per_region) {
  if (pm_fd < 0) { pm_fd = open("/proc/self/pagemap", O_RDONLY); if (pm_fd < 0) die("pagemap open"); }
  size_t pages = (size_t)N * PAGES_PER_REGION;
  off_t off = ((uintptr_t)base / PAGE) * 8;
  size_t got = 0;
  while (got < pages * 8) {
    ssize_t r = pread(pm_fd, (char *)pm_buf + got, pages * 8 - got, off + got);
    if (r <= 0) die("pagemap pread");
    got += (size_t)r;
  }
  long total = 0;
  for (int k = 0; k < N; k++) {
    long in = 0;
    for (int i = 0; i < PAGES_PER_REGION; i++)
      if (pm_buf[(size_t)k * PAGES_PER_REGION + i] >> 63 & 1) in++;
    per_region[k] = in; total += in;
  }
  return total;
}

static void faults(long *maj, long *min) {
  struct rusage ru; getrusage(RUSAGE_SELF, &ru); *maj = ru.ru_majflt; *min = ru.ru_minflt;
}

static double now_s(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return ts.tv_sec + ts.tv_nsec / 1e9; }

static void report(const char *name, long *mc, long *pm) {
  static long a[65536], b[65536];
  long maj0, min0, maj1, min1; faults(&maj0, &min0);
  long tm = count_mincore(a), tp = count_pagemap(b);
  faults(&maj1, &min1);
  long mx_m = 0, mx_p = 0;
  for (int k = 0; k < N; k++) { if (a[k] > mx_m) mx_m = a[k]; if (b[k] > mx_p) mx_p = b[k]; }
  printf("%-28s mincore: total=%6ld  avg/region=%6.1f  max=%3ld | pagemap: total=%6ld  avg/region=%6.1f  max=%3ld | faults dMaj=%ld dMin=%ld\n",
         name, tm, (double)tm / N, mx_m, tp, (double)tp / N, mx_p, maj1 - maj0, min1 - min0);
  *mc = tm; *pm = tp;
}

int main(int argc, char **argv) {
  const char *dir = argv[1];
  N = atoi(argv[2]);
  fds = malloc(sizeof(int) * N);
  pm_buf = malloc(sizeof(uint64_t) * (size_t)N * PAGES_PER_REGION);
  char path[512];
  // reserve one contiguous span, then replace it region by region with MAP_FIXED file mappings (the host's shape)
  base = mmap(NULL, (size_t)N * REGION, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  if (base == MAP_FAILED) die("reserve");
  char wbuf[PAGE]; memset(wbuf, 0x5a, sizeof wbuf);
  for (int k = 0; k < N; k++) {
    snprintf(path, sizeof path, "%s/page.%04d.bin", dir, k);
    fds[k] = open(path, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (fds[k] < 0) die("open");
    // fill the file through the fd (page cache only; nothing mapped yet)
    for (int i = 0; i < PAGES_PER_REGION; i++) if (write(fds[k], wbuf, PAGE) != PAGE) die("write");
    uint8_t *m = mmap(base + (size_t)k * REGION, REGION, PROT_READ | PROT_WRITE,
                      MAP_SHARED | MAP_FIXED, fds[k], 0);
    if (m == MAP_FAILED) die("map region");
  }
  volatile uint8_t sink = 0;
  long mc, pm;
  printf("== N=%d regions of 1 MiB, files filled via write(), mappings just made ==\n", N);
  report("S0 mapped, untouched", &mc, &pm);
  // read every page through the mapping (the process truly holds everything)
  for (int k = 0; k < N; k++) for (int i = 0; i < PAGES_PER_REGION; i++) sink += base[(size_t)k * REGION + (size_t)i * PAGE];
  report("S5 full read via mapping", &mc, &pm);
  drop_all();
  report("S1 after evict (drop)", &mc, &pm);
  // walk contact: ONE page touched per region (its first page)
  for (int k = 0; k < N; k++) sink += base[(size_t)k * REGION];
  report("S2 touch page 0 only", &mc, &pm);
  drop_all();
  // header-area walk: read the first byte of each of the first 32 pages (the modeled header area)
  for (int k = 0; k < N; k++) for (int i = 0; i < 32; i++) sink += base[(size_t)k * REGION + (size_t)i * PAGE];
  report("S4 touch pages 0..31", &mc, &pm);
  drop_all();
  // scattered touches: 8 single pages spread across each file (a sum's leaves landing + headers)
  static const int offs[8] = {0, 37, 74, 111, 148, 185, 222, 255};
  for (int k = 0; k < N; k++) for (int j = 0; j < 8; j++) sink += base[(size_t)k * REGION + (size_t)offs[j] * PAGE];
  report("S3 touch 8 scattered pages", &mc, &pm);
  drop_all();
  report("S6 after evict again", &mc, &pm);
  // END-break miniature: evict, then the walk touch, then measure (the checker's view after a policy exit-path walk)
  for (int k = 0; k < N; k++) sink += base[(size_t)k * REGION];
  report("S6b walk touch after evict", &mc, &pm);

  // ANOTHER process reads the files (cross-process atoms are the product): fork a child that maps the same
  // files and reads page 100 of each; the parent then measures ITS OWN residency both ways.
  drop_all();
  int pipefd[2]; if (pipe(pipefd) != 0) die("pipe");
  pid_t pid = fork();
  if (pid == 0) {
    char b;
    for (int k = 0; k < N; k++) {
      char p2[512]; snprintf(p2, sizeof p2, "%s/page.%04d.bin", dir, k);
      int fd = open(p2, O_RDONLY); if (fd < 0) _exit(2);
      uint8_t *m = mmap(NULL, REGION, PROT_READ, MAP_SHARED, fd, 0);
      if (m == MAP_FAILED) _exit(3);
      sink += m[100 * PAGE];
    }
    if (write(pipefd[1], "x", 1) != 1) _exit(4);
    sleep(5); _exit(0);
  }
  char b; if (read(pipefd[0], &b, 1) != 1) die("pipe read");
  report("S7 child read page 100", &mc, &pm);
  kill(pid, SIGKILL); int st; waitpid(pid, &st, 0);

  // ---- scan cost at this N: medians over 51 scans
  double tmc[51], tpm[51];
  for (int r = 0; r < 51; r++) {
    static long a[65536], b[65536];
    double t0 = now_s(); count_mincore(a); tmc[r] = now_s() - t0;
    t0 = now_s(); count_pagemap(b); tpm[r] = now_s() - t0;
  }
  // smaps comparison: sum Rss over our VMAs by text parse
  double tsm[51];
  for (int r = 0; r < 51; r++) {
    double t0 = now_s();
    FILE *f = fopen("/proc/self/smaps", "r"); char line[512]; long rss = 0, lines = 0;
    uintptr_t lo = (uintptr_t)base, hi = lo + (size_t)N * REGION, cur = 0; int inrange = 0;
    while (fgets(line, sizeof line, f)) {
      lines++;
      unsigned long s, e;
      if (sscanf(line, "%lx-%lx", &s, &e) == 2) { cur = s; inrange = (s >= lo && s < hi); continue; }
      if (inrange && strncmp(line, "Rss:", 4) == 0) rss += strtol(line + 4, NULL, 10);
    }
    fclose(f); tsm[r] = now_s() - t0; (void)rss; (void)lines;
  }
  // crude median = middle of a small bubble pass
  for (int i = 0; i < 51; i++) for (int j = i + 1; j < 51; j++) {
    if (tmc[j] < tmc[i]) { double t = tmc[i]; tmc[i] = tmc[j]; tmc[j] = t; }
    if (tpm[j] < tpm[i]) { double t = tpm[i]; tpm[i] = tpm[j]; tpm[j] = t; }
    if (tsm[j] < tsm[i]) { double t = tsm[i]; tsm[i] = tsm[j]; tsm[j] = t; }
  }
  printf("scan cost at N=%d (median of 51): mincore loop %.3f ms | pagemap pread+count %.3f ms | smaps parse %.3f ms\n",
         N, tmc[25] * 1e3, tpm[25] * 1e3, tsm[25] * 1e3);
  printf("sink=%u\n", sink);
  return 0;
}
