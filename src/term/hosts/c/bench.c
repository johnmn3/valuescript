/* bench.c — the engine microbench of vs-embed (dynamic-link-abi.md §8): the numbers the loader's cost rests on, on the
 * engine the embedder links. It repeats STATUS 2026-10-29 2:45 PM (measured there through wasmtime-py) through the C
 * API: one call in-image (direct), through a table (call_indirect), and into another instance (an imported function);
 * a 200-function module's compile and instantiate; and futex wait / notify between two OS threads, each its own
 * instance over one shared memory. The test modules are WAT text built here — a measurement fixture, not a program. */
#define _GNU_SOURCE
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <wasm.h>
#include <wasmtime.h>

static wasm_engine_t *E;

static long long ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (long long)t.tv_sec * 1000000000LL + t.tv_nsec;
}
static void chk(const char *w, wasmtime_error_t *e, wasm_trap_t *t) {
  if (!e && !t) return;
  wasm_byte_vec_t m = {0};
  if (e) wasmtime_error_message(e, &m); else wasm_trap_message(t, &m);
  fprintf(stderr, "bench: %s: %.*s\n", w, (int)m.size, m.data);
  exit(1);
}
static wasmtime_module_t *wat(const char *src, long long *compile_ns) {
  wasm_byte_vec_t b;
  chk("wat2wasm", wasmtime_wat2wasm(src, strlen(src), &b), NULL);
  wasmtime_module_t *m;
  long long t0 = ns();
  chk("compile", wasmtime_module_new(E, (uint8_t *)b.data, b.size, &m), NULL);
  if (compile_ns) *compile_ns = ns() - t0;
  wasm_byte_vec_delete(&b);
  return m;
}
static wasmtime_func_t fn(wasmtime_context_t *cx, wasmtime_instance_t *in, const char *name) {
  wasmtime_extern_t e;
  if (!wasmtime_instance_export_get(cx, in, name, strlen(name), &e)) { fprintf(stderr, "no export %s\n", name); exit(1); }
  return e.of.func;
}
static int call1(wasmtime_context_t *cx, wasmtime_func_t f, int a) {
  wasmtime_val_t v = {.kind = WASMTIME_I32, .of.i32 = a}, r;
  wasm_trap_t *t = NULL;
  chk("call", wasmtime_func_call(cx, &f, &v, 1, &r, 1, &t), t);
  return r.of.i32;
}

static const char *A =
  "(module (import \"env\" \"memory\" (memory 1 1 shared))"
  " (type $t (func (param i32) (result i32)))"
  " (table (export \"table\") 1 funcref) (elem (i32.const 0) $f)"
  " (func $f (export \"f\") (type $t) (i32.add (local.get 0) (i32.const 1)))"
  " (func (export \"direct\") (param $n i32) (result i32) (local $a i32)"
  "  (loop $l (local.set $a (call $f (local.get $a))) (br_if $l (i32.lt_u (local.get $a) (local.get $n)))) (local.get $a))"
  " (func (export \"indirect\") (param $n i32) (result i32) (local $a i32)"
  "  (loop $l (local.set $a (call_indirect (type $t) (local.get $a) (i32.const 0)))"
  "   (br_if $l (i32.lt_u (local.get $a) (local.get $n)))) (local.get $a))"
  " (func (export \"wait\") (param $addr i32) (result i32) (memory.atomic.wait32 (local.get $addr) (i32.const 0) (i64.const -1)))"
  " (func (export \"wake\") (param $addr i32) (result i32) (i32.atomic.store (local.get $addr) (i32.const 1))"
  "  (memory.atomic.notify (local.get $addr) (i32.const 1))))";
static const char *B =
  "(module (import \"env\" \"memory\" (memory 1 1 shared)) (import \"a\" \"f\" (func $f (param i32) (result i32)))"
  " (func (export \"cross\") (param $n i32) (result i32) (local $a i32)"
  "  (loop $l (local.set $a (call $f (local.get $a))) (br_if $l (i32.lt_u (local.get $a) (local.get $n)))) (local.get $a)))";

typedef struct { wasmtime_module_t *a; wasmtime_sharedmemory_t *shm; int r; long long t; } waiter_t;
static void *waiter(void *arg) {
  waiter_t *w = arg;
  wasmtime_store_t *st = wasmtime_store_new(E, NULL, NULL);
  wasmtime_context_t *cx = wasmtime_store_context(st);
  wasmtime_extern_t im = {.kind = WASMTIME_EXTERN_SHAREDMEMORY, .of.sharedmemory = w->shm};
  wasmtime_instance_t in;
  wasm_trap_t *t = NULL;
  chk("waiter instance", wasmtime_instance_new(cx, w->a, &im, 1, &in, &t), t);
  w->r = call1(cx, fn(cx, &in, "wait"), 64);   /* blocks until the other thread's instance notifies */
  w->t = ns();
  wasmtime_store_delete(st);
  return NULL;
}

int bench_main_with(wasm_engine_t *engine) {
  E = engine;
  wasmtime_store_t *st = wasmtime_store_new(E, NULL, NULL);
  wasmtime_context_t *cx = wasmtime_store_context(st);
  wasm_memorytype_t *mt = NULL;
  chk("memory type", wasmtime_memorytype_new(1, true, 1, false, true, 16, &mt), NULL);
  wasmtime_sharedmemory_t *shm;
  chk("shared memory", wasmtime_sharedmemory_new(E, mt, &shm), NULL);
  wasmtime_module_t *ma = wat(A, NULL), *mb = wat(B, NULL);
  /* VS_BENCH_EMIT=<dir>: the fixtures' bytes for the JS embedder's bench (vs-load-node.mjs --bench <dir>) */
  const char *emit = getenv("VS_BENCH_EMIT");
  if (emit) {
    const char *src[2] = {A, B}, *nm[2] = {"a.wasm", "b.wasm"};
    for (int i = 0; i < 2; i++) {
      wasm_byte_vec_t b;
      chk("wat2wasm", wasmtime_wat2wasm(src[i], strlen(src[i]), &b), NULL);
      char path[4200];
      snprintf(path, sizeof path, "%s/%s", emit, nm[i]);
      FILE *f = fopen(path, "wb");
      if (f) { fwrite(b.data, 1, b.size, f); fclose(f); }
      wasm_byte_vec_delete(&b);
    }
  }
  wasmtime_extern_t mem = {.kind = WASMTIME_EXTERN_SHAREDMEMORY, .of.sharedmemory = shm};
  wasmtime_instance_t ia, ib;
  wasm_trap_t *t = NULL;
  chk("A", wasmtime_instance_new(cx, ma, &mem, 1, &ia, &t), t);
  wasmtime_extern_t bi[2] = {mem, {.kind = WASMTIME_EXTERN_FUNC, .of.func = fn(cx, &ia, "f")}};
  chk("B", wasmtime_instance_new(cx, mb, bi, 2, &ib, &t), t);
  const int N = 20000000;
  const char *names[3] = {"direct", "indirect", "cross"};
  wasmtime_func_t fs[3] = {fn(cx, &ia, "direct"), fn(cx, &ia, "indirect"), fn(cx, &ib, "cross")};
  for (int k = 0; k < 3; k++) {
    long long best = -1;
    for (int run = 0; run < 3; run++) {
      long long t0 = ns();
      int r = call1(cx, fs[k], N);
      long long d = ns() - t0;
      if (r != N) { fprintf(stderr, "bench: %s returned %d\n", names[k], r); return 1; }
      if (best < 0 || d < best) best = d;
    }
    printf("CALL %s %.3f ns/call (best of 3, %d calls)\n", names[k], (double)best / N, N);
  }
  /* host -> wasm: one call of a tiny export from C (the embedder's per-request cost floor) */
  {
    wasmtime_func_t f = fn(cx, &ia, "f");
    long long t0 = ns();
    for (int i = 0; i < 100000; i++) call1(cx, f, i);
    printf("HOSTCALL %.1f ns/call (100000 host->wasm calls)\n", (double)(ns() - t0) / 100000);
  }
  /* a 200-function module: compile, instantiate (STATUS 2:45 PM: 8.26 ms, 98 us under wasmtime-py) */
  {
    size_t cap = 1 << 20, n = 0;
    char *s = malloc(cap);
    n += sprintf(s + n, "(module (import \"env\" \"memory\" (memory 1 1 shared))");
    for (int i = 0; i < 200; i++)
      n += sprintf(s + n, " (func (export \"f%d\") (param i32) (result i32) (i32.add (i32.mul (local.get 0) (i32.const %d)) (i32.load (i32.const %d))))", i, i + 3, (i % 16) * 4);
    sprintf(s + n, ")");
    long long ct = 0, best_c = -1, best_i = -1;
    wasmtime_module_t *m200 = NULL;
    for (int run = 0; run < 5; run++) {
      if (m200) wasmtime_module_delete(m200);
      m200 = wat(s, &ct);
      if (best_c < 0 || ct < best_c) best_c = ct;
      wasmtime_instance_t i200;
      long long t0 = ns();
      chk("200 instance", wasmtime_instance_new(cx, m200, &mem, 1, &i200, &t), t);
      long long d = ns() - t0;
      if (best_i < 0 || d < best_i) best_i = d;
    }
    wasm_byte_vec_t b;
    wasmtime_wat2wasm(s, strlen(s), &b);
    if (emit) {
      char path[4200];
      snprintf(path, sizeof path, "%s/m200.wasm", emit);
      FILE *f = fopen(path, "wb");
      if (f) { fwrite(b.data, 1, b.size, f); fclose(f); }
    }
    printf("MOD200 %zu B: compile %.2f ms, instantiate %.1f us (best of 5)\n", b.size, best_c / 1e6, best_i / 1e3);
    wasm_byte_vec_delete(&b);
    free(s);
  }
  /* futex: a second OS thread's instance waits on a word; this thread's instance stores and notifies */
  {
    waiter_t w = {ma, shm, -9, 0};
    pthread_t pt;
    pthread_create(&pt, NULL, waiter, &w);
    struct timespec d = {0, 50 * 1000000};
    nanosleep(&d, NULL);   /* let the waiter park first; the wake below still lands if it has not (the word is 1) */
    long long t0 = ns();
    int woke = call1(cx, fn(cx, &ia, "wake"), 64);
    pthread_join(pt, NULL);
    printf("FUTEX wait->%d (0 = woken) notify woke %d, wake->resume %.1f us, across two threads' instances over one memory\n",
           w.r, woke, (w.t - t0) / 1e3);
  }
  wasmtime_store_delete(st);
  return 0;
}
