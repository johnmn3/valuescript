/*
 * ab.c — A/B of the dynamic-link ABI's dev protocol (docs/dynamic-link-abi.md §6): the same request stream through
 * vs-embed (wasmtime 45.0.1, src/term/hosts/c/vs-embed) and vs-embed-native (native modules), rows compared with their
 * timing fields blanked. In C (operator, 2026-11-23: no bash or Python in the pipeline); it replaces the M3 agent's
 * ab.py with the same records, stream, symtab and comparison.
 *
 *   cc -o <aot>/out/embed-ab <aot>/test/embed/ab.c
 *   embed-ab --wasm-tools <wasm-tools> --vs-embed <vs-embed> --native <vs-embed-native> --aot <vs-aot> --work <dir>
 *            [--cold]   (--cold: a fresh vs-aot cache under <work>: every record built)
 *
 * The image is image.wat beside this file (a fake THE SESSION answering each request with its script's next rows, plus
 * the members a record reaches); the records below exercise each class of §3 (env.memory; c.<name> of a table, a tag,
 * a global and a by-index function; an exact-name export <mod>.<name>; leg rows → f<i>; a named stub), §4's row and
 * fill (vr-row-alloc through the symtab's function row, tbl grown and set, vr-row-record), a form record run at load,
 * traps (unreachable, divide by zero, out-of-bounds memory, a stub), an exception caught across modules and one
 * uncaught, and a worker thread (spawn, xcall) instantiating every record without an image instance (§5), and the
 * kernel row (kload, kcall, kecall). Exit 0 when the rows match, 1 otherwise (the diff on stdout).
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

#define MEM "(import \"env\" \"memory\" (memory 1 64 shared))"
static const char *RECORDS[] = {
  /* 0: a fn record with a row (invoke.d0-d3); its body calls the leg r.inc twice */
  "(module " MEM " (import \"r\" \"inc\" (func $inc (param i32) (result i32)))\n"
  "      (func $e (export \"$entry\") (param i32) (result i32) (call $inc (call $inc (local.get 0))))\n"
  "      (func (export \"invoke.d0\") (param i32) (result i32) (call $e (local.get 0)))\n"
  "      (func (export \"invoke.d1\") (param i32) (result i32) (i32.mul (local.get 0) (i32.const 10)))\n"
  "      (func (export \"invoke.d2\") (param i32) (result i32) (i32.mul (local.get 0) (i32.const 100)))\n"
  "      (func (export \"invoke.d3\") (param i32) (result i32) (i32.mul (local.get 0) (i32.const 1000))))",
  /* 1: a form record: reads record 0's row from the registry the image keeps, calls 4R+0 and 4R+1 through c.tbl */
  "(module " MEM " (import \"c\" \"tbl\" (table 1 funcref)) (type $t (func (param i32) (result i32)))\n"
  "      (func (export \"$entry\") (result i32) (local $r i32)\n"
  "        (local.set $r (i32.load (i32.const 1024)))\n"
  "        (i32.add (i32.mul (call_indirect (type $t) (i32.const 5) (i32.shl (local.get $r) (i32.const 2))) (i32.const 1000))\n"
  "                 (call_indirect (type $t) (i32.const 5) (i32.add (i32.shl (local.get $r) (i32.const 2)) (i32.const 1))))))",
  /* 2: a leg nothing binds: a named stub */
  "(module (import \"h\" \"n0\" (func $n (param i32) (result i32)))\n"
  "      (func (export \"$entry\") (param i32) (result i32) (call $n (local.get 0))))",
  /* 3: an uncaught VS throw (the image's r.boom throws t0 with the word) */
  "(module (import \"r\" \"boom\" (func $b (param i32) (result i32)))\n"
  "      (func (export \"$entry\") (param i32) (result i32) (call $b (local.get 0))))",
  /* 4: the same throw caught in the record by the image's tag (c.t0) */
  "(module (import \"c\" \"t0\" (tag $t0 (param i32))) (import \"r\" \"boom\" (func $b (param i32) (result i32)))\n"
  "      (func (export \"$entry\") (param i32) (result i32)\n"
  "        (block $h (result i32) (try_table (result i32) (catch $t0 $h) (call $b (local.get 0))) (return))\n"
  "        (i32.add (i32.const 1))))",
  /* 5: unreachable */
  "(module (func (export \"$entry\") (param i32) (result i32) unreachable))",
  /* 6: out of bounds of the session's memory */
  "(module " MEM " (func (export \"$entry\") (param i32) (result i32) (i32.load (i32.const 0x7ffffff0))))",
  /* 7: a form record that traps at load */
  "(module (func (export \"$entry\") (result i32) unreachable))",
  /* 8: the image's global by c.<name> */
  "(module (import \"c\" \"g0\" (global $g (mut i32)))\n"
  "      (func (export \"$entry\") (param i32) (result i32) (i32.add (global.get $g) (local.get 0))))",
  /* 9: a by-index member c.f7 and an exact-name export r.dir */
  "(module (import \"c\" \"f7\" (func $d (param i32) (result i32))) (import \"r\" \"dir\" (func $r (param i32) (result i32)))\n"
  "      (func (export \"$entry\") (param i32) (result i32) (i32.add (call $d (local.get 0)) (call $r (local.get 0)))))",
  /* 10: pure: runs on any thread */
  "(module (func (export \"$entry\") (param i32) (result i32) (i32.mul (local.get 0) (i32.const 3))))",
  /* 11: two parameters; integer divide by zero */
  "(module (func (export \"$entry\") (param i32 i32) (result i32) (i32.div_s (local.get 0) (local.get 1))))",
  /* 12: a second row */
  "(module (func (export \"$entry\") (param i32) (result i32) (local.get 0))\n"
  "      (func (export \"invoke.d0\") (param i32) (result i32) (local.get 0)))",
};
#define NREC (sizeof RECORDS / sizeof *RECORDS)

/* a kernel record (THE KERNEL ROW, ABI §6 kload/kcall): one function at its own type; its global g.p/gg is the
 * image's g:p/gg, its callee kernel.f7 the image's export of the field f7 */
static const char *KERNEL =
  "(module (import \"g\" \"p/gg\" (global $g (mut i32))) (import \"kernel\" \"f7\" (func $d (param i32) (result i32)))\n"
  "  (func (export \"kd\") (param i64 i32) (result i64)\n"
  "    (i64.add (i64.add (i64.extend_i32_s (global.get $g)) (local.get 0)) (i64.extend_i32_s (call $d (local.get 1))))))";

static char STREAM[8192];
static size_t NSTREAM;
static void req(const char *op, int id, const char *payload) {
  NSTREAM += (size_t) snprintf(STREAM + NSTREAM, sizeof STREAM - NSTREAM, "%s %d %zu\n%s", op, id, strlen(payload), payload);
}
static void stream(void) {
  req("ecall", 1, "1 5\n(defn a [x] x)");          /* m0, m1: row, fill, form runs; calls m0(5) */
  req("ecall", 2, "2 1 0\n(defn b [x] x)");        /* m2…m12; calls the last two-parameter record, m11(1, 0) */
  req("call", 3, "2 5"); req("call", 4, "3 9"); req("call", 5, "4 9"); req("call", 6, "5 1");
  req("call", 7, "6 1"); req("call", 8, "8 3"); req("call", 9, "9 3"); req("call", 10, "10 4");
  req("call", 11, "11 7 2"); req("call", 12, "12 41");
  req("stat", 13, "");
  req("spawn", 14, "");
  req("xcall", 15, "1 10 4"); req("xcall", 16, "1 0 5"); req("xcall", 17, "1 5 0"); req("xcall", 18, "1 6 0");
  req("call", 19, "10 6");
  req("kload", 20, "k900.wasm 900"); req("kcall", 21, "900 5 3"); req("kcall", 22, "900 -9 1");
  req("kload", 23, "k900.wasm 900");               /* a k already loaded is refused */
  req("kecall", 24, "k901.wasm 901 2 4 1\n(kernel-edit)");   /* eval, kload, kcall through its row: 7 + 4 + 2 */
  req("quit", 25, "");
}

static void die(const char *a, const char *b) { fprintf(stderr, "ab: %s%s\n", a, b); exit(2); }
static void put(const char *path, const void *b, size_t n) {
  FILE *f = fopen(path, "wb");
  if (!f || fwrite(b, 1, n, f) != n) die("cannot write ", path);
  fclose(f);
}
static char *slurp(const char *path, size_t *n) {
  FILE *f = fopen(path, "rb");
  long L;
  char *b;
  *n = 0;
  if (!f) return 0;
  fseek(f, 0, SEEK_END);
  L = ftell(f);
  fseek(f, 0, SEEK_SET);
  b = malloc((size_t) L + 1);
  if (fread(b, 1, (size_t) L, f) != (size_t) L) { fclose(f); free(b); return 0; }
  b[L] = 0;
  *n = (size_t) L;
  fclose(f);
  return b;
}

/* run argv, stdin from in_path (or none), stdout/stderr to files; its exit code; 124 past `limit` seconds */
static int run(char *const argv[], const char *in_path, const char *out_path, const char *err_path, int limit,
               char **env) {
  posix_spawn_file_actions_t fa;
  pid_t pid;
  int st;
  posix_spawn_file_actions_init(&fa);
  if (in_path) posix_spawn_file_actions_addopen(&fa, 0, in_path, O_RDONLY, 0);
  if (out_path) posix_spawn_file_actions_addopen(&fa, 1, out_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (err_path) posix_spawn_file_actions_addopen(&fa, 2, err_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  fflush(stdout);
  if (posix_spawnp(&pid, argv[0], &fa, 0, argv, env ? env : environ) != 0) { posix_spawn_file_actions_destroy(&fa); return 127; }
  posix_spawn_file_actions_destroy(&fa);
  struct timespec t0, now, nap = {0, 5000000};
  clock_gettime(CLOCK_MONOTONIC, &t0);
  for (;;) {
    pid_t r = waitpid(pid, &st, WNOHANG);
    if (r == pid) break;
    if (r < 0 && errno != EINTR) return 127;
    clock_gettime(CLOCK_MONOTONIC, &now);
    if (now.tv_sec - t0.tv_sec >= limit) { kill(pid, SIGKILL); waitpid(pid, &st, 0); return 124; }
    nanosleep(&nap, 0);
  }
  return WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
}

/* an unsealed VSYM image: nrows @16, rows @20, pool @32; 24-byte rows (key off u32, key len u16, kind u8, n u8, fi
 * i32, 12 zero bytes) */
static void symtab(const char *path) {
  struct { const char *key; int kind, fi; } rows[] = {{"r.inc", 5, 2}, {"r.boom", 5, 3}, {"vr-row-alloc", 3, 4}, {"vr-row-record", 3, 5}};
  int n = (int) (sizeof rows / sizeof *rows);
  unsigned char b[1024];
  memset(b, 0, sizeof b);
  memcpy(b, "VSYM", 4);
  uint32_t nrows = (uint32_t) n, rowoff = 36, pooloff = 36 + 24 * (uint32_t) n, pool = 0;
  memcpy(b + 16, &nrows, 4);
  memcpy(b + 20, &rowoff, 4);
  memcpy(b + 32, &pooloff, 4);
  for (int k = 0; k < n; k++) {
    unsigned char *r = b + rowoff + 24 * k;
    uint16_t kl = (uint16_t) strlen(rows[k].key);
    int32_t fi = rows[k].fi;
    memcpy(r, &pool, 4);
    memcpy(r + 4, &kl, 2);
    r[6] = (unsigned char) rows[k].kind;
    r[7] = 255;
    memcpy(r + 8, &fi, 4);
    memcpy(b + pooloff + pool, rows[k].key, kl);
    pool += kl;
  }
  put(path, b, pooloff + pool);
}

/* a row with its timing fields blanked: L compile/instantiate µs, R call ns, X call ns, D the µs columns */
static void norm(char *line, char *out, size_t cap) {
  char *f[64], buf[4096];
  int n = 0;
  snprintf(buf, sizeof buf, "%s", line);
  if (!(strlen(buf) >= 1 && isupper((unsigned char) buf[0]) && (buf[1] == ' ' || buf[1] == 0))) { snprintf(out, cap, "%s", line); return; }
  for (char *p = buf;;) {
    f[n++] = p;
    char *sp = strchr(p, ' ');
    if (!sp || n == 64) break;
    *sp = 0;
    p = sp + 1;
  }
  char t = f[0][0];
  int numeric3 = 0;
  if (n > 3) { char *q = f[3]; if (*q == '-') q++; numeric3 = *q != 0; for (; *q; q++) if (!isdigit((unsigned char) *q)) numeric3 = 0; }
  if (t == 'L' && n > 5) { f[4] = "_"; f[5] = "_"; }
  else if (t == 'R' && n > 5) f[5] = "_";
  else if (t == 'X' && n > 4) f[4] = "_";
  else if (t == 'D' && n > 7 && numeric3) { f[3] = f[4] = f[5] = f[6] = "_"; }
  out[0] = 0;
  for (int k = 0; k < n; k++) {
    if (k) strncat(out, " ", cap - strlen(out) - 1);
    strncat(out, f[k], cap - strlen(out) - 1);
  }
}
static char **lines(char *s, int *n) {
  char **v = 0;
  int cap = 0;
  *n = 0;
  for (char *p = s; p && *p;) {
    char *e = strchr(p, '\n');
    if (e) *e = 0;
    if (*n == cap) { cap = cap ? cap * 2 : 64; v = realloc(v, (size_t) cap * sizeof *v); }
    v[(*n)++] = p;
    p = e ? e + 1 : 0;
  }
  return v;
}

int main(int argc, char **argv) {
  const char *wt = 0, *vse = 0, *nat = 0, *aot = 0, *work = 0;
  int cold = 0;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "--wasm-tools") && i + 1 < argc) wt = argv[++i];
    else if (!strcmp(argv[i], "--vs-embed") && i + 1 < argc) vse = argv[++i];
    else if (!strcmp(argv[i], "--native") && i + 1 < argc) nat = argv[++i];
    else if (!strcmp(argv[i], "--aot") && i + 1 < argc) aot = argv[++i];
    else if (!strcmp(argv[i], "--work") && i + 1 < argc) work = argv[++i];
    else if (!strcmp(argv[i], "--cold")) cold = 1;
    else die("unknown argument ", argv[i]);
  }
  if (!wt || !vse || !nat || !aot || !work) die("usage: ", "embed-ab --wasm-tools W --vs-embed E --native N --aot A --work D [--cold]");
  char w[PATH_MAX], here[PATH_MAX], p[PATH_MAX + 64], q[PATH_MAX + 64], img[PATH_MAX + 32];
  mkdir(work, 0755);
  if (!realpath(work, w)) die("bad --work ", work);
  /* the cases beside this file's source: the executable's sibling test/embed under <aot-src> (aot/out/embed-ab) */
  {
    char self[PATH_MAX];
    ssize_t r = readlink("/proc/self/exe", self, sizeof self - 1);
    if (r <= 0) die("cannot find this executable", "");
    self[r] = 0;
    *strrchr(self, '/') = 0;
    snprintf(here, sizeof here, "%s/../test/embed", self);
  }
  if (cold) { snprintf(p, sizeof p, "%s/cache", w); setenv("VS_AOT_CACHE", p, 1); }
  snprintf(img, sizeof img, "%s/image.wasm", w);
  snprintf(p, sizeof p, "%s/image.wat", here);
  { char *a[] = {(char *) wt, "parse", p, "-o", img, 0}; if (run(a, 0, 0, 0, 60, 0)) die("cannot assemble ", p); }
  snprintf(p, sizeof p, "%s/image.symtab", w);
  symtab(p);
  const char *sides[] = {"wasmtime", "native"};
  for (int s = 0; s < 2; s++) {
    char d[PATH_MAX + 32];
    snprintf(d, sizeof d, "%s/%s", w, sides[s]);
    mkdir(d, 0755);
    for (size_t k = 0; k < NREC; k++) {
      snprintf(p, sizeof p, "%s/r%zu.wat", w, k);
      put(p, RECORDS[k], strlen(RECORDS[k]));
      snprintf(q, sizeof q, "%s/m%zu.wasm", d, k);
      char *a[] = {(char *) wt, "parse", p, "-o", q, 0};
      if (run(a, 0, 0, 0, 60, 0)) die("cannot assemble ", p);
    }
    snprintf(p, sizeof p, "%s/k900.wat", w);
    put(p, KERNEL, strlen(KERNEL));
    snprintf(q, sizeof q, "%s/k900.wasm", d);
    { char *a[] = {(char *) wt, "parse", p, "-o", q, 0}; if (run(a, 0, 0, 0, 60, 0)) die("cannot assemble ", p); }
    { size_t n; char *b = slurp(q, &n); snprintf(p, sizeof p, "%s/k901.wasm", d); put(p, b, n); free(b); }
  }
  /* the image's native build, by vs-aot */
  char so[PATH_MAX];
  {
    snprintf(p, sizeof p, "%s/image.so.path", w);
    char *a[] = {(char *) aot, "--build", img, 0};
    if (run(a, 0, p, 0, 300, 0)) die("vs-aot --build failed for ", img);
    size_t n;
    char *b = slurp(p, &n);
    if (!b) die("no path from vs-aot --build", "");
    b[strcspn(b, "\r\n")] = 0;
    snprintf(so, sizeof so, "%s", b);
    free(b);
  }
  stream();
  snprintf(p, sizeof p, "%s/stream.bin", w);
  put(p, STREAM, NSTREAM);
  /* wasmtime 45.0.1 under vs-embed: an out-of-bounds trap in a call made from a host callback (the read point) ends in
   * the engine's own assertion `fault.is_none()` (trap::from_runtime_box; MEASURED, request 7) unless traps are
   * explicit checks — vs-embed's VS_EMBED_NO_SIGNALS diagnostic, which this A/B therefore turns on */
  char *outs[2];
  int nl[2];
  char **ls[2];
  for (int s = 0; s < 2; s++) {
    char dir[PATH_MAX + 64], rows[PATH_MAX + 32], err[PATH_MAX + 32];
    snprintf(dir, sizeof dir, "%s/%s::/", w, sides[s]);
    snprintf(rows, sizeof rows, "%s/%s.rows", w, sides[s]);
    snprintf(err, sizeof err, "%s/%s.err", w, sides[s]);
    int rc;
    if (s == 0) {
      setenv("VS_EMBED_NO_SIGNALS", "1", 1);
      char *a[] = {(char *) vse, "--dir", dir, img, "session", 0};
      rc = run(a, p, rows, err, 120, 0);
      unsetenv("VS_EMBED_NO_SIGNALS");
    } else {
      char *a[] = {(char *) nat, "--so", so, "--engine", (char *) aot, "--dir", dir, img, "session", 0};
      rc = run(a, p, rows, err, 120, 0);
    }
    size_t n;
    outs[s] = slurp(rows, &n);
    if (!outs[s]) outs[s] = strdup("");
    ls[s] = lines(outs[s], &nl[s]);
    printf("%s: exit %d, %d rows (%s)\n", sides[s], rc, nl[s], rows);
  }
  int same = nl[0] == nl[1], m = nl[0] > nl[1] ? nl[0] : nl[1];
  for (int i = 0; i < m; i++) {
    char x[4096], y[4096];
    if (i < nl[0]) norm(ls[0][i], x, sizeof x); else snprintf(x, sizeof x, "<none>");
    if (i < nl[1]) norm(ls[1][i], y, sizeof y); else snprintf(y, sizeof y, "<none>");
    if (!strcmp(x, y)) printf("  = %s\n", x);
    else { same = 0; printf("  ≠ %s\n      native: %s\n", x, y); }
  }
  printf(same ? "ROWS MATCH\n" : "ROWS DIFFER\n");
  return same ? 0 : 1;
}
