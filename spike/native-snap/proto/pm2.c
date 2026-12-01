#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
/* dlopen interposer: MADV_RANDOM on every mapping of $PM_TRACK right after it is loaded (no readahead on a cold file) */
void *dlopen(const char *f, int fl) {
  static void *(*real)(const char *, int);
  if (!real) real = dlsym(RTLD_NEXT, "dlopen");
  void *h = real(f, fl);
  const char *t = getenv("PM_TRACK");
  FILE *m = t ? fopen("/proc/self/maps", "r") : 0;
  char line[1024];
  while (m && fgets(line, sizeof line, m)) {
    unsigned long lo, hi;
    if (strstr(line, t) && sscanf(line, "%lx-%lx", &lo, &hi) == 2) madvise((void *) lo, hi - lo, MADV_RANDOM);
  }
  if (m) fclose(m);
  return h;
}
