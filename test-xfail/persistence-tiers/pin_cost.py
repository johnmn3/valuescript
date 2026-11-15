#!/usr/bin/env python3
"""L14 unit 7 round 3, the round-2 audit's N-G (tooling, not product code): what a row's pin costs. kernel.wasm on one
shared memory, plus a tiny module whose loops call the kernel's exports from inside wasm (no Python call between them):
`pairs(n)` = n x (retire_begin_read, retire_end_read) — what every guarded read row does once the slab has a CID-to-region
table — and `noop(n)` = n x retire_epoch_current (a plain exported kernel call), so the difference is the pin and the unpin
alone. Single thread, uncontended: the shared ring slot's cache-line contention across a mesh's threads is NOT measured here
(it needs a gen-1 carrying the guards and the mesh harness). The ring is claimed on the first pin: one region.
usage: pin_cost.py <kernel.wasm> [pairs, default 5,000,000]"""
import importlib.util, os, sys, time
import wasmtime as w

HERE = os.path.dirname(os.path.realpath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "..", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)

WAT = """(module
  (import "kernel" "retire_begin_read" (func $b (result i32)))
  (import "kernel" "retire_end_read" (func $e (param i32) (result i32)))
  (import "kernel" "retire_epoch_current" (func $c (result i32)))
  (func (export "pairs") (param $n i32)
    (loop $l (drop (call $e (call $b))) (local.set $n (i32.sub (local.get $n) (i32.const 1))) (br_if $l (local.get $n))))
  (func (export "noop") (param $n i32)
    (loop $l (drop (call $c)) (drop (call $c)) (local.set $n (i32.sub (local.get $n) (i32.const 1))) (br_if $l (local.get $n)))))"""

k = kd.Kern(sys.argv[1]); k.set_salt()
n = int(sys.argv[2]) if len(sys.argv) > 2 else 5_000_000
lk = w.Linker(k.engine); lk.define(k.store, "env", "memory", k.mem); lk.define_instance(k.store, "kernel", k.inst)
m = w.Module(k.engine, w.wat2wasm(WAT))
x = lk.instantiate(k.store, m); ex = x.exports(k.store)
k.f("retire_end_read", k.f("retire_begin_read"))   # the ring's one-time claim is outside the loops
best = {}
for name in ("pairs", "noop", "pairs", "noop", "pairs", "noop"):
    t0 = time.perf_counter(); ex[name](k.store, n); dt = time.perf_counter() - t0
    best[name] = min(best.get(name, dt), dt)
pair_ns = best["pairs"] / n * 1e9
noop_ns = best["noop"] / (2 * n) * 1e9          # one noop loop iteration makes two calls
print(f"PIN-COST: {n:,} iterations, best of 3: retire_begin_read + retire_end_read {pair_ns:.1f} ns per pair; a plain exported kernel "
      f"call (retire_epoch_current) {noop_ns:.1f} ns; the pin and unpin themselves ~{pair_ns - 2 * noop_ns:.1f} ns beyond two such calls "
      f"(single thread, uncontended)")
