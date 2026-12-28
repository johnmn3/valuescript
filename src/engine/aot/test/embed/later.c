/*
 * later.c — A DEFINITION'S NATIVE CODE IS BUILT AT ITS FIRST CALL (vs-embed-native.c, the stored records' delta frame).
 * A request brings five stored records: functions 0, 1, 3 and 4 and a top-level statement, 2. The image then calls 0
 * twice through its row. What is asked:
 *   1. the answers are the functions' own, at every arity, the first call and a later one through a copied ref included;
 *   2. the cache holds native code for the image, 0 and 2, and none for 1, 3 and 4, which nothing called;
 *   3. a worker thread, which gets instances of its own, has them all;
 *   4. record 4 cannot be built (its body calls a function it has not): placed, it is no error; called, the session ends
 *      with a line that names it, and answers nothing.
 *
 *   cc -o later later.c && later --wat2wasm <wat2wasm> --native <vs-embed-native> --aot <vs-aot> --work <a fresh dir>
 * Exit 0 when every check passed.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define MEM "(import \"env\" \"memory\" (memory 1 64 shared))"
#define FN(body, tail) \
  "(module " MEM " (func $e (export \"$entry\") (param i32 i32) (result i32) " body ")\n" \
  "  (func (export \"invoke.d0\") (param i32 i32) (result i32) (call $e (local.get 0) (local.get 1)))\n" \
  "  (func (export \"invoke.d1\") (param i32 i32 i32) (result i32) (i32.add (local.get 2) (i32.const 100)))\n" \
  "  (func (export \"invoke.d2\") (param i32 i32 i32 i32) (result i32) (i32.add (local.get 3) (i32.const 200)))\n" \
  "  (func (export \"invoke.d3\") (param i32 i32 i32 i32 i32) (result i32) (i32.add (local.get 4) (i32.const 300)))" tail ")"
static const char *RECORDS[] = {
  FN("(i32.add (local.get 0) (local.get 1))", ""),
  FN("(i32.sub (local.get 0) (local.get 1))", ""),
  "(module " MEM " (func (export \"$entry\") (result i32) (i32.const 7)))",
  FN("(i32.mul (local.get 0) (local.get 1))", ""),
  FN("(call 99 (local.get 0))", ""),
};
static const int KIND[] = {1, 5, 2, 1, 1};
#define NREC ((int) (sizeof RECORDS / sizeof *RECORDS))

/* the session: at its first request it hands the five records over, calls record WHICH's row and writes the answers */
static const char *IMAGE =
  "(module (import \"wasi_snapshot_preview1\" \"fd_read\" (func $r (param i32 i32 i32 i32) (result i32)))\n"
  " (import \"wasi_snapshot_preview1\" \"fd_write\" (func $w (param i32 i32 i32 i32) (result i32)))\n"
  " (memory (export \"memory\") 2 64 shared) (table $t (export \"tbl\") 8 4096 funcref)\n"
  " (type $d0 (func (param i32 i32) (result i32))) (type $d1 (func (param i32 i32 i32) (result i32)))\n"
  " (type $d2 (func (param i32 i32 i32 i32) (result i32))) (type $d3 (func (param i32 i32 i32 i32 i32) (result i32)))\n"
  " (data (i32.const 16384) \"\\1b_vshost [1,\\22session\\22,\\22delta\\22,\\22s1\\22,0,0]\\1b\\\\\")\n"
  " (data (i32.const 16500) \"A \") (data (i32.const 16510) \"D 1 0 0 0 0 0\\n\")\n"
  " (func (export \"f2\") (param $base i32) (result i32) (local $r i32)\n"
  "   (local.set $r (i32.load (i32.const 664))) (if (i32.eqz (local.get $r)) (then (local.set $r (local.get $base))))\n"
  "   (i32.store (i32.const 664) (i32.add (local.get $r) (i32.const 1))) (local.get $r))\n"
  " (func (export \"f3\") (param i32 i32) (result i32)\n"
  "   (i32.store (i32.add (i32.const 1024) (i32.shl (local.get 0) (i32.const 2))) (local.get 1)) (local.get 1))\n"
  " (func $say (param $p i32) (param $n i32) (i32.store (i32.const 2048) (local.get $p)) (i32.store (i32.const 2052) (local.get $n))\n"
  "   (drop (call $w (i32.const 1) (i32.const 2048) (i32.const 1) (i32.const 2064))))\n"
  " (func $read (result i32) (i32.store (i32.const 2048) (i32.const 4096)) (i32.store (i32.const 2052) (i32.const 4096))\n"
  "   (drop (call $r (i32.const 0) (i32.const 2048) (i32.const 1) (i32.const 2064))) (i32.load (i32.const 2064)))\n"
  /* a row "A ddddd": the number in five digits */
  " (func $num (param $v i32) (local $i i32) (call $say (i32.const 16500) (i32.const 2)) (local.set $i (i32.const 3004))\n"
  "   (i32.store8 (i32.const 3005) (i32.const 10))\n"
  "   (loop $l (i32.store8 (local.get $i) (i32.add (i32.const 48) (i32.rem_u (local.get $v) (i32.const 10))))\n"
  "     (local.set $v (i32.div_u (local.get $v) (i32.const 10))) (local.set $i (i32.sub (local.get $i) (i32.const 1)))\n"
  "     (br_if $l (i32.ge_u (local.get $i) (i32.const 3000)))) (call $say (i32.const 3000) (i32.const 6)))\n"
  " (func (export \"_start\") (local $e i32) (drop (call $read)) (call $say (i32.const 16384) (i32.const %d)) (drop (call $read))\n"
  "   (local.set $e (i32.shl (i32.load (i32.const %d)) (i32.const 2)))\n"
  /* a copy of the row's second arity, taken before any call */
  "   (table.set $t (i32.const 1) (table.get $t (i32.add (local.get $e) (i32.const 1))))\n"
  "   (call $num (call_indirect (type $d0) (i32.const 20) (i32.const 22) (local.get $e)))\n"
  "   (call $num (call_indirect (type $d0) (i32.const 30) (i32.const 3) (local.get $e)))\n"
  "   (call $num (call_indirect (type $d1) (i32.const 0) (i32.const 0) (i32.const 1) (i32.add (local.get $e) (i32.const 1))))\n"
  "   (call $num (call_indirect (type $d1) (i32.const 0) (i32.const 0) (i32.const 5) (i32.const 1)))\n"
  "   (call $num (call_indirect (type $d2) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2) (i32.add (local.get $e) (i32.const 2))))\n"
  "   (call $num (call_indirect (type $d3) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3) (i32.add (local.get $e) (i32.const 3))))\n"
  "   (call $say (i32.const 16510) (i32.const 14))\n"
  "   (loop $q (br_if $q (call $read)))))";

static char W[PATH_MAX];
static int fails;
static void die(const char *a, const char *b) { fprintf(stderr, "later: %s%s\n", a, b); exit(2); }
static void ok(int c, const char *what) { printf("%s %s\n", c ? "  pass" : "  FAIL", what); if (!c) fails++; }
static void put(const char *path, const void *b, size_t n) {
  FILE *f = fopen(path, "wb");
  if (!f || fwrite(b, 1, n, f) != n) die("cannot write ", path);
  fclose(f);
}
static char *slurp(const char *path) {
  static char b[1 << 20];
  FILE *f = fopen(path, "rb");
  size_t n = f ? fread(b, 1, sizeof b - 1, f) : 0;
  if (f) fclose(f);
  b[n] = 0;
  return b;
}
static int sh(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
#include <stdarg.h>
static int sh(const char *fmt, ...) {
  char c[8 * PATH_MAX];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(c, sizeof c, fmt, ap);
  va_end(ap);
  int st = system(c);
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
}
static void wat(const char *w2w, const char *name, const char *text) {
  char p[PATH_MAX + 80];
  snprintf(p, sizeof p, "%s/%s.wat", W, name);
  put(p, text, strlen(text));
  if (sh("'%s' --no-check --enable-threads '%s' -o '%s/%s.wasm'", w2w, p, W, name)) die("cannot assemble ", name);
}
static void put32(uint8_t *b, uint32_t v) { memcpy(b, &v, 4); }
static void symtab(void) {   /* the two function rows the embedder reads (ab.c symtab) */
  const char *key[] = {"vr-row-alloc", "vr-row-record"};
  const int fi[] = {2, 3};
  uint8_t b[256] = "VSYM";
  char p[PATH_MAX + 80];
  uint32_t pool = 0;
  put32(b + 16, 2); put32(b + 20, 36); put32(b + 32, 84);
  for (int k = 0; k < 2; k++) {
    uint8_t *r = b + 36 + 24 * k;
    put32(r, pool);
    r[4] = (uint8_t) strlen(key[k]);
    r[6] = 3; r[7] = 255;
    put32(r + 8, (uint32_t) fi[k]);
    memcpy(b + 84 + pool, key[k], strlen(key[k]));
    pool += (uint32_t) strlen(key[k]);
  }
  snprintf(p, sizeof p, "%s/image.symtab", W);
  put(p, b, 84 + pool);
}
/* is native code there for a module: its place in the cache, as vs-aot answers it */
static int built(const char *aot, const char *name) { return sh("'%s' --built '%s/%s.wasm' > /dev/null 2>&1", aot, W, name) == 0; }

int main(int argc, char **argv) {
  const char *w2w = 0, *nat = 0, *aot = 0, *work = 0;
  for (int i = 1; i + 1 < argc; i += 2) {
    if (!strcmp(argv[i], "--wat2wasm")) w2w = argv[i + 1];
    else if (!strcmp(argv[i], "--native")) nat = argv[i + 1];
    else if (!strcmp(argv[i], "--aot")) aot = argv[i + 1];
    else if (!strcmp(argv[i], "--work")) work = argv[i + 1];
    else die("unknown argument ", argv[i]);
  }
  if (!w2w || !nat || !aot || !work) die("usage: ", "later --wat2wasm W --native N --aot A --work D");
  mkdir(work, 0755);
  if (!realpath(work, W)) die("bad --work ", work);
  char p[PATH_MAX + 80], img[8192];
  snprintf(p, sizeof p, "%s/cache", W);
  setenv("VS_AOT_CACHE", p, 1);
  for (int k = 0; k < NREC; k++) { char nm[16]; snprintf(nm, sizeof nm, "m%d", k); wat(w2w, nm, RECORDS[k]); }
  symtab();
  {   /* the frame's stream: per record tag 5, its number, tag 1, 0, its kind, no body, no names, 0; then tag 2 */
    uint8_t b[128];
    size_t n = 0;
    for (int k = 0; k < NREC; k++) { uint8_t r[] = {5, (uint8_t) k, 1, 0, (uint8_t) KIND[k], 0, 0, 0}; memcpy(b + n, r, sizeof r); n += sizeof r; }
    b[n++] = 2;
    snprintf(p, sizeof p, "%s/s1", W);
    put(p, b, n);
  }
  int flen = (int) strlen("._vshost [1,\"session\",\"delta\",\"s1\",0,0].\\");
  for (int which = 0; which <= 4; which += 4) {
    snprintf(img, sizeof img, IMAGE, flen, 1024 + 4 * which);
    wat(w2w, "image", img);
    snprintf(p, sizeof p, "%s/req", W);
    const char *rq = which ? "go 1 0\nquit 4 0\n" : "go 1 0\nspawn 2 0\nquit 4 0\n";
    if (!which) {   /* the worker is asked apart: its instances build every record */
      put(p, "go 1 0\nquit 4 0\n", 16);
      int rc = sh("timeout 300 '%s' --engine '%s' --exec-load abi --dir '%s::/' '%s/image.wasm' session < '%s' > '%s/rows' 2> '%s/err'", nat, aot, W, W, p, W, W);
      snprintf(p, sizeof p, "%s/rows", W);
      const char *o = slurp(p);
      printf("record 0 called: exit %d\n%s", rc, o);
      ok(rc == 0 && strstr(o, "A 00042\nA 00033\nA 00101\nA 00105\nA 00202\nA 00303\n") != NULL, "the functions' own answers, at every arity");
      ok(!strstr(o, "delta-error"), "a record that nobody can build is no error until it is called");
      ok(built(aot, "m0") && built(aot, "m2"), "native code for what was called and for the statement");
      ok(!built(aot, "m1") && !built(aot, "m3"), "none for the functions nothing called");
    } else {
      put(p, rq, strlen(rq));
      int rc = sh("timeout 300 '%s' --engine '%s' --exec-load abi --dir '%s::/' '%s/image.wasm' session < '%s' > '%s/rows' 2> '%s/err'", nat, aot, W, W, p, W, W);
      snprintf(p, sizeof p, "%s/rows", W);
      int none = !strstr(slurp(p), "A 0");
      snprintf(p, sizeof p, "%s/err", W);
      const char *e = strstr(slurp(p), "record 4: its native code could not be made at its first call");
      printf("record 4 called: exit %d\n", rc);
      ok(rc != 0 && rc != 124 && none && e, "called, it ends the session with a line that names it, and no answer");
    }
  }
  {   /* a good set and a worker: every record is loaded there, called on both threads */
    wat(w2w, "m4", RECORDS[3]);
    snprintf(img, sizeof img, IMAGE, flen, 1024);
    wat(w2w, "image", img);
    snprintf(p, sizeof p, "%s/req", W);
    const char *rq = "go 1 0\nspawn 2 0\nxcall 3 8\n1 1 50 8call 5 7\n3 6 700quit 4 0\n";
    put(p, rq, strlen(rq));
    int rc = sh("timeout 300 '%s' --engine '%s' --exec-load abi --dir '%s::/' '%s/image.wasm' session < '%s' > '%s/rows' 2> '%s/err'", nat, aot, W, W, p, W, W);
    snprintf(p, sizeof p, "%s/rows", W);
    const char *o = slurp(p);
    int a = 0, b = 0;
    for (const char *l = strstr(o, "\nR 3 1 1 "); l; l = NULL) a = strstr(l, "42") != NULL;
    for (const char *l = strstr(o, "\nR 5 0 3 "); l; l = NULL) b = strstr(l, "4200") != NULL;
    printf("a worker beside it: exit %d\n%s", rc, o);
    ok(rc == 0 && a && b, "a worker's instances, and a call the embedder makes itself");
  }
  printf(fails ? "LATER RED %d\n" : "LATER GREEN\n", fails);
  return fails != 0;
}
