#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
/* at exit: the resident pages of every mapping whose path contains $PM_TRACK, as "<perm> <file offset of page>" */
static void pmdump(void) {
  const char *t = getenv("PM_TRACK"), *o = getenv("PM_OUT");
  if (!t || !o) return;
  FILE *m = fopen("/proc/self/maps", "r"), *out = fopen(o, "w");
  int pm = open("/proc/self/pagemap", O_RDONLY);
  char line[1024];
  while (m && out && pm >= 0 && fgets(line, sizeof line, m)) {
    if (!strstr(line, t)) continue;
    unsigned long lo, hi, off; char perm[8];
    if (sscanf(line, "%lx-%lx %7s %lx", &lo, &hi, perm, &off) != 4) continue;
    for (unsigned long a = lo; a < hi; a += 4096) {
      uint64_t e; if (pread(pm, &e, 8, (a / 4096) * 8) != 8) break;
      if (e >> 63) fprintf(out, "%s %lx\n", perm, off + (a - lo));
    }
  }
  if (m) fclose(m); if (out) fclose(out); if (pm >= 0) close(pm);
}
__attribute__((constructor)) static void init(void) { atexit(pmdump); }
