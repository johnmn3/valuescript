/* cfast.c — the work's FAST C control for the 1BRC shootout (perf-1brc-stream, 2026-10-25): the techniques of the
 * top C / Rust entries — mmap of the whole file, N pthreads over byte ranges cut at newlines, an 8-byte SWAR scan
 * for ';' (the has-zero-byte trick + ctz), the branchless temperature parse (the decimal point found by ctz, the
 * digits gathered by one multiply), a per-thread open-addressing table keyed by a word hash with a full-name compare,
 * and an exact integer-tenths merge. Output byte-identical to jsref.mjs / bench_parallel_wasm.vs (sorted by name,
 * `{name=min/mean/max, ...}` then `stations=N`; the mean is round-half-away-from-zero over integer tenths).
 *
 *   cc -O3 -march=native -pthread -o cfast cfast.c;  ./cfast <file> [--workers N]
 * stderr at exit: `cfast: wall_ms=W workers=N rows=R`.
 */
#define _GNU_SOURCE
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define TBITS 14
#define TSIZE (1 << TBITS)
#define TMASK (TSIZE - 1)

typedef struct { int64_t sum; int32_t min, max, cnt; uint32_t len; const char *name; uint64_t h; } slot_t;
typedef struct { const char *buf; size_t start, end; slot_t *tab; long rows; } job_t;

static inline uint64_t load64(const char *p) { uint64_t w; memcpy(&w, p, 8); return w; }

static void *scan(void *arg) {
  job_t *j = arg;
  const char *b = j->buf;
  slot_t *tab = j->tab;
  size_t p = j->start, end = j->end;
  long rows = 0;
  while (p < end) {
    const char *ls = b + p;
    /* the name: words until the one holding ';' */
    uint64_t h = 0;
    const char *q = ls;
    uint64_t w, t;
    for (;;) {
      w = load64(q);
      uint64_t x = w ^ 0x3B3B3B3B3B3B3B3BULL;
      t = (x - 0x0101010101010101ULL) & ~x & 0x8080808080808080ULL;
      if (t) break;
      h = (h ^ w) * 0x9E3779B97F4A7C15ULL;
      q += 8;
    }
    int pos = __builtin_ctzll(t) >> 3;
    uint64_t mask = pos ? ((1ULL << (pos * 8)) - 1) : 0;
    h = (h ^ (w & mask)) * 0x9E3779B97F4A7C15ULL;
    uint32_t len = (uint32_t)(q + pos - ls);
    /* the temperature: the word after ';' */
    const char *tp = q + pos + 1;
    uint64_t tw = load64(tp);
    int dsp = __builtin_ctzll(~tw & 0x10101000ULL);          /* 12, 20 or 28 */
    int64_t signed_ = ((int64_t)(~tw << 59)) >> 63;          /* -1 for '-', else 0 */
    uint64_t dmask = ~(signed_ & 0xFF);
    uint64_t digits = ((tw & dmask) << (28 - dsp)) & 0x0F000F0F00ULL;
    uint64_t absv = ((digits * 0x640a0001ULL) >> 32) & 0x3FF;
    int32_t temp = (int32_t)((absv ^ signed_) - signed_);
    p = (size_t)(tp - b) + (dsp >> 3) + 3;                   /* past the newline */
    /* the table */
    uint64_t hk = h ^ (h >> 29);
    uint32_t i = (uint32_t)hk & TMASK;
    for (;;) {
      slot_t *s = &tab[i];
      if (s->cnt == 0) {
        s->h = hk; s->len = len; s->name = ls; s->min = temp; s->max = temp; s->sum = temp; s->cnt = 1;
        break;
      }
      if (s->h == hk && s->len == len && memcmp(s->name, ls, len) == 0) {
        if (temp < s->min) s->min = temp;
        if (temp > s->max) s->max = temp;
        s->sum += temp; s->cnt++;
        break;
      }
      i = (i + 1) & TMASK;
    }
    rows++;
  }
  j->rows = rows;
  return NULL;
}

typedef struct { char name[128]; uint32_t len; int64_t sum; int32_t min, max, cnt; } ent_t;
static int cmp_str(const void *a, const void *b) { return strcmp(*(char *const *)a, *(char *const *)b); }
static void fmt_tenths(char *o, int64_t v) {
  int neg = v < 0; int64_t a = neg ? -v : v;
  sprintf(o, "%s%lld.%lld", neg ? "-" : "", (long long)(a / 10), (long long)(a % 10));
}
static int64_t round_div(int64_t a, int64_t b) { int neg = a < 0; int64_t aa = neg ? -a : a; int64_t q = (aa + b / 2) / b; return neg ? -q : q; }

int main(int argc, char **argv) {
  const char *file = NULL; int n = 1;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "--workers")) n = atoi(argv[++i]);
    else file = argv[i];
  }
  if (!file) { fprintf(stderr, "usage: cfast <file> [--workers N]\n"); return 2; }
  struct timespec t0, t1; clock_gettime(CLOCK_MONOTONIC, &t0);
  int fd = open(file, O_RDONLY); if (fd < 0) { perror("open"); return 1; }
  struct stat st; fstat(fd, &st); size_t len = st.st_size;
  /* 8 bytes of slack past the end for the word loads: map one extra page (the file's tail page is zero-filled by the
   * kernel; a file whose size is a page multiple gets an anonymous page mapped after it) */
  char *buf = mmap(NULL, len + 4096, PROT_READ, MAP_PRIVATE, fd, 0);
  if (buf == MAP_FAILED) { perror("mmap"); return 1; }
  if ((len & 4095) == 0) mmap(buf + len, 4096, PROT_READ, MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0);
  madvise(buf, len, MADV_SEQUENTIAL | MADV_WILLNEED);
  job_t *jobs = calloc(n, sizeof *jobs); pthread_t *th = malloc(n * sizeof *th);
  size_t cs = len / n, s = 0;
  for (int i = 0; i < n; i++) {
    size_t e = (i == n - 1) ? len : s + cs;
    if (e < len) { while (e < len && buf[e - 1] != '\n') e++; }
    jobs[i].buf = buf; jobs[i].start = s; jobs[i].end = e; jobs[i].tab = calloc(TSIZE, sizeof(slot_t));
    s = e;
  }
  for (int i = 0; i < n; i++) pthread_create(&th[i], NULL, scan, &jobs[i]);
  long rows = 0;
  for (int i = 0; i < n; i++) { pthread_join(th[i], NULL); rows += jobs[i].rows; }
  /* the merge: by name */
  ent_t *ents = calloc(TSIZE, sizeof(ent_t)); int ne = 0;
  for (int i = 0; i < n; i++) for (int k = 0; k < TSIZE; k++) {
    slot_t *sl = &jobs[i].tab[k]; if (!sl->cnt) continue;
    int f = -1;
    for (int m = 0; m < ne; m++) if (ents[m].len == sl->len && !memcmp(ents[m].name, sl->name, sl->len)) { f = m; break; }
    if (f < 0) { f = ne++; memcpy(ents[f].name, sl->name, sl->len); ents[f].len = sl->len; ents[f].min = sl->min; ents[f].max = sl->max; ents[f].sum = sl->sum; ents[f].cnt = sl->cnt; }
    else { if (sl->min < ents[f].min) ents[f].min = sl->min; if (sl->max > ents[f].max) ents[f].max = sl->max; ents[f].sum += sl->sum; ents[f].cnt += sl->cnt; }
  }
  /* the entries as strings, sorted as strings (the bench's `(sort entries)`: "Porto Alegre=" before "Porto=") */
  char **strs = malloc(ne * sizeof(char *));
  char a[32], m[32], z[32];
  for (int i = 0; i < ne; i++) {
    strs[i] = malloc(ents[i].len + 100);
    memcpy(strs[i], ents[i].name, ents[i].len);
    fmt_tenths(a, ents[i].min); fmt_tenths(m, round_div(ents[i].sum, ents[i].cnt)); fmt_tenths(z, ents[i].max);
    sprintf(strs[i] + ents[i].len, "=%s/%s/%s", a, m, z);
  }
  qsort(strs, ne, sizeof(char *), cmp_str);
  char *out = malloc(ne * 240 + 64), *o = out; *o++ = '{';
  for (int i = 0; i < ne; i++) {
    if (i) { *o++ = ','; *o++ = ' '; }
    size_t l = strlen(strs[i]); memcpy(o, strs[i], l); o += l;
  }
  o += sprintf(o, "}\nstations=%d\n", ne);
  fwrite(out, 1, o - out, stdout);
  clock_gettime(CLOCK_MONOTONIC, &t1);
  fprintf(stderr, "cfast: wall_ms=%ld workers=%d rows=%ld\n", (t1.tv_sec - t0.tv_sec) * 1000 + (t1.tv_nsec - t0.tv_nsec) / 1000000, n, rows);
  return 0;
}
