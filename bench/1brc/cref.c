/* cref.c — the same-box native control for the 1BRC lanes (perf-1brc-revive, 2026-10-24).
 *
 * A plain, fast C implementation of the bench's algorithm: the input read into one buffer, N pthreads over byte
 * ranges with the bench's chunk rule (a range past the first starts at the line after the first newline at or after
 * start-1; a row belongs to the range its first byte is in), FNV-1a over the name bytes, an open-addressing table of
 * 4096 slots per thread, temperatures as integer tenths, an exact merge, and the bench's output byte for byte
 * (`{name=min/mean/max, ...}` sorted by the whole entry string, the mean round-half-away-from-zero over integer
 * tenths, then `stations=N`). Matches on the full name bytes. No SIMD, no SWAR: the straightforward scalar program
 * a competent entry would write — the "fastest language" line this box can draw without a tuned shootout entry.
 *
 *   cc -O2 -pthread -o cref cref.c && ./cref <file> [--workers N]
 * stderr at exit: `cref: wall_ms=W workers=N rows=R`.
 */
#define _GNU_SOURCE
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

#define TABLE 4096
#define MASK 4095

typedef struct { uint32_t hash; int32_t min, max, count, nameoff, namelen; int64_t sum; } slot_t;
typedef struct { const unsigned char *buf; size_t start, end; slot_t *table; long rows; } job_t;

static void *scan(void *arg) {
  job_t *j = arg;
  const unsigned char *b = j->buf;
  size_t end = j->end, pos;
  slot_t *t = j->table;
  if (j->start > 0) { size_t i = j->start - 1; while (i < end && b[i] != 10) i++; pos = i + 1; }
  else pos = j->start;
  long rows = 0;
  while (pos < end) {
    size_t lstart = pos, p = pos;
    uint32_t h = 0x811c9dc5u;
    while (b[p] != ';') { h = (h ^ b[p]) * 0x01000193u; p++; }
    int32_t namelen = (int32_t)(p - lstart);
    size_t tp = p + 1;
    int neg = b[tp] == '-';
    if (neg) tp++;
    int32_t d1 = b[tp] - '0';
    tp++;
    int twodig = b[tp] != '.';
    int32_t val = twodig ? d1 * 100 + (b[tp] - '0') * 10 + (b[tp + 2] - '0') : d1 * 10 + (b[tp + 1] - '0');
    int32_t temp = neg ? -val : val;
    size_t nl = tp + (twodig ? 3 : 2);
    uint32_t idx = h & MASK;
    for (;;) {
      slot_t *s = &t[idx];
      if (s->count == 0) {
        s->hash = h; s->min = temp; s->max = temp; s->count = 1; s->nameoff = (int32_t)lstart; s->namelen = namelen; s->sum = temp;
        break;
      }
      if (s->hash == h && s->namelen == namelen && memcmp(b + s->nameoff, b + lstart, namelen) == 0) {
        if (temp < s->min) s->min = temp;
        if (temp > s->max) s->max = temp;
        s->count++; s->sum += temp;
        break;
      }
      idx = (idx + 1) & MASK;
    }
    rows++;
    pos = nl + 1;
  }
  j->rows = rows;
  return NULL;
}

typedef struct { char *name; int32_t min, max; int64_t sum, count; char *entry; } station_t;

static void fmt_tenths(char *out, int64_t v) {
  int neg = v < 0; int64_t a = neg ? -v : v;
  sprintf(out, "%s%lld.%lld", neg ? "-" : "", (long long)(a / 10), (long long)(a % 10));
}
static int64_t round_div(int64_t a, int64_t b) {
  int neg = a < 0; int64_t aa = neg ? -a : a; int64_t q = (aa + b / 2) / b; return neg ? -q : q;
}
static int cmp_entry(const void *x, const void *y) {
  return strcmp(((const station_t *)x)->entry, ((const station_t *)y)->entry);
}

int main(int argc, char **argv) {
  const char *file = NULL; int workers = 1;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "--workers") && i + 1 < argc) workers = atoi(argv[++i]);
    else if (strcmp(argv[i], "--")) file = argv[i];
  }
  if (!file) { fprintf(stderr, "usage: cref <file> [--workers N]\n"); return 2; }
  struct timespec t0, t1; clock_gettime(CLOCK_MONOTONIC, &t0);
  FILE *f = fopen(file, "rb"); if (!f) { perror("open"); return 1; }
  struct stat st; fstat(fileno(f), &st); size_t len = (size_t)st.st_size;
  unsigned char *buf = malloc(len + 64); if (!buf) { perror("malloc"); return 1; }
  size_t got = fread(buf, 1, len, f); fclose(f);
  if (got != len) { fprintf(stderr, "short read\n"); return 1; }
  memset(buf + len, 0, 64);
  size_t cs = (len + workers - 1) / workers;
  job_t *jobs = calloc(workers, sizeof(job_t)); pthread_t *th = calloc(workers, sizeof(pthread_t)); int nj = 0;
  for (int i = 0; i < workers; i++) {
    size_t s = (size_t)i * cs, e = (size_t)(i + 1) * cs < len ? (size_t)(i + 1) * cs : len;
    if (s >= len) break;
    jobs[nj].buf = buf; jobs[nj].start = s; jobs[nj].end = e; jobs[nj].table = calloc(TABLE, sizeof(slot_t));
    pthread_create(&th[nj], NULL, scan, &jobs[nj]); nj++;
  }
  /* merge: a flat list keyed by name */
  station_t *stations = calloc(TABLE * 4, sizeof(station_t)); int ns = 0; long rows = 0;
  for (int i = 0; i < nj; i++) {
    pthread_join(th[i], NULL); rows += jobs[i].rows;
    for (int k = 0; k < TABLE; k++) {
      slot_t *s = &jobs[i].table[k]; if (!s->count) continue;
      int found = -1;
      for (int m = 0; m < ns; m++)
        if ((int)strlen(stations[m].name) == s->namelen && !memcmp(stations[m].name, buf + s->nameoff, s->namelen)) { found = m; break; }
      if (found < 0) {
        stations[ns].name = strndup((const char *)buf + s->nameoff, s->namelen);
        stations[ns].min = s->min; stations[ns].max = s->max; stations[ns].sum = s->sum; stations[ns].count = s->count; ns++;
      } else {
        station_t *d = &stations[found];
        if (s->min < d->min) d->min = s->min; if (s->max > d->max) d->max = s->max; d->sum += s->sum; d->count += s->count;
      }
    }
  }
  for (int m = 0; m < ns; m++) {
    char a[32], b2[32], c[32];
    fmt_tenths(a, stations[m].min); fmt_tenths(b2, round_div(stations[m].sum, stations[m].count)); fmt_tenths(c, stations[m].max);
    stations[m].entry = malloc(strlen(stations[m].name) + 100);
    sprintf(stations[m].entry, "%s=%s/%s/%s", stations[m].name, a, b2, c);
  }
  qsort(stations, ns, sizeof(station_t), cmp_entry);
  fputs("{", stdout);
  for (int m = 0; m < ns; m++) { if (m) fputs(", ", stdout); fputs(stations[m].entry, stdout); }
  printf("}\nstations=%d\n", ns);
  clock_gettime(CLOCK_MONOTONIC, &t1);
  fprintf(stderr, "cref: wall_ms=%ld workers=%d rows=%ld\n",
          (long)((t1.tv_sec - t0.tv_sec) * 1000 + (t1.tv_nsec - t0.tv_nsec) / 1000000), nj, rows);
  return 0;
}
