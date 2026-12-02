#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>
static char exe[256];
static void dump(void) {
  char fn[300]; char buf[1<<16]; size_t n;
  const char *d = getenv("SMAPS_DIR"); if (!d) d = "/tmp/nsm/out";
  ssize_t l = readlink("/proc/self/exe", exe, sizeof exe - 1); if (l < 0) l = 0; exe[l] = 0;
  const char *b = strrchr(exe, '/'); b = b ? b + 1 : exe;
  for (int k = 0; k < 2; k++) {
    snprintf(fn, sizeof fn, "%s/%s.%d.%s", d, b, (int) getpid(), k ? "smaps" : "rollup");
    FILE *o = fopen(fn, "w"); FILE *i = fopen(k ? "/proc/self/smaps" : "/proc/self/smaps_rollup", "r");
    if (o && i) { while ((n = fread(buf, 1, sizeof buf, i)) > 0) fwrite(buf, 1, n, o); }
    if (o) fclose(o); if (i) fclose(i);
  }
  FILE *i = fopen("/proc/self/status", "r"); snprintf(fn, sizeof fn, "%s/%s.%d.status", d, b, (int) getpid());
  FILE *o = fopen(fn, "w"); if (i && o) while ((n = fread(buf, 1, sizeof buf, i)) > 0) fwrite(buf, 1, n, o);
  if (o) fclose(o); if (i) fclose(i);
}
__attribute__((constructor)) static void init(void) { atexit(dump); }
