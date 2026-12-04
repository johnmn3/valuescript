/*
 * guest.wasm: vs_module_test's guest (wasi-sdk, a WASI command): reads Wasm modules from paths it is given, loads
 * them at run time through the vs.module imports (load, call, free: ../../vs-module.h), calls their exports and
 * prints one `<what> <status> <result>` line per step, for the test to compare.
 *
 *   guest <fiblib.wasm> <plus.wasm> [<program.wasm>]
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define IMPORT(n) __attribute__((import_module("vs.module"), import_name(n)))
IMPORT("load") int32_t vsm_load(const void *bytes, int32_t len, const char *name, int32_t name_len);
IMPORT("call") int32_t vsm_call(int32_t h, const char *name, int32_t name_len, const uint64_t *args, int32_t nargs,
                                uint64_t *results, int32_t nresults);
IMPORT("free") int32_t vsm_free(int32_t h);

static uint8_t *slurp(const char *p, int32_t *len) {
  FILE *f = fopen(p, "rb");
  if (!f) { printf("open %s failed\n", p); exit(2); }
  fseek(f, 0, SEEK_END);
  long n = ftell(f);
  fseek(f, 0, SEEK_SET);
  uint8_t *b = malloc((size_t) n);
  if (fread(b, 1, (size_t) n, f) != (size_t) n) { printf("read %s failed\n", p); exit(2); }
  fclose(f);
  *len = (int32_t) n;
  return b;
}
static int32_t load(const char *path, const char *name) {
  int32_t n;
  uint8_t *b = slurp(path, &n);
  int32_t h = vsm_load(b, n, name, (int32_t) strlen(name));
  free(b);
  return h;
}
static int32_t call(int32_t h, const char *fn, const uint64_t *a, int32_t na, uint64_t *r, int32_t nr) {
  return vsm_call(h, fn, (int32_t) strlen(fn), a, na, r, nr);
}

int main(int argc, char **argv) {
  if (argc < 3) { printf("usage: guest <fiblib.wasm> <plus.wasm> [<program.wasm>]\n"); return 64; }
  uint64_t a[2], r[1];
  int32_t h = load(argv[1], "fiblib");
  printf("load-fiblib %d\n", h > 0 ? 0 : h);
  a[0] = 27; r[0] = 0;
  printf("call-fib %d %llu\n", call(h, "fib", a, 1, r, 1), (unsigned long long) r[0]);
  a[0] = 0x100000000ull; a[1] = (uint64_t) -1; r[0] = 0;
  printf("call-add64 %d %llu\n", call(h, "add64", a, 2, r, 1), (unsigned long long) r[0]);
  r[0] = 0;
  { int s = call(h, "half", a, 0, r, 1); double d; memcpy(&d, r, 8); printf("call-half %d %g\n", s, d); }
  r[0] = 0;
  { int s = call(h, "third", a, 0, r, 1); float f; uint32_t b = (uint32_t) r[0]; memcpy(&f, &b, 4); printf("call-third %d %.6f\n", s, f); }
  printf("call-scale %d\n", call(h, "scale", a, 1, r, 1));
  printf("call-missing %d\n", call(h, "nope", a, 0, r, 0));
  printf("call-wrong-count %d\n", call(h, "fib", a, 0, r, 1));
  a[0] = 1;
  printf("call-boom %d\n", call(h, "boom", a, 1, r, 1));
  a[0] = 0; r[0] = 9;
  printf("call-boom-after %d %llu\n", call(h, "boom", a, 1, r, 1), (unsigned long long) r[0]);
  printf("load-same-name %d\n", load(argv[1], "fiblib"));
  int32_t p = load(argv[2], "");
  printf("load-plus %d\n", p > 0 ? 0 : p);
  a[0] = 10; r[0] = 0;
  printf("call-fib_plus1 %d %llu\n", call(p, "fib_plus1", a, 1, r, 1), (unsigned long long) r[0]);
  r[0] = 0;
  call(h, "bump", a, 0, r, 1);
  { uint64_t r2 = 0; int s = call(p, "bump2", a, 0, &r2, 1); printf("call-bump-shared %d %llu %llu\n", s, (unsigned long long) r[0], (unsigned long long) r2); }
  printf("free-plus %d\n", vsm_free(p));
  printf("free-plus-again %d\n", vsm_free(p));
  printf("call-freed %d\n", call(p, "fib_plus1", a, 1, r, 1));
  printf("free-fiblib %d\n", vsm_free(h));
  int32_t h2 = load(argv[1], "fiblib");
  printf("reload-name-after-free %d\n", h2 > 0 ? 0 : h2);
  vsm_free(h2);
  if (argc > 3) {
    fflush(stdout);
    int32_t g = load(argv[3], "");
    printf("load-program %d\n", g > 0 ? 0 : g);
    fflush(stdout);
    int s = call(g, "_start", a, 0, r, 0);
    printf("call-program-start %d\n", s);
  }
  printf("guest-done\n");
  return 0;
}
