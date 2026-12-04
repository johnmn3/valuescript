#!/usr/bin/env python3
"""L04 MF1 round 2b (tooling, not product code): what the binding-site holds cost, per binding. kernel.wasm on one shared
memory, plus a tiny module whose loops call the kernel's exports from inside wasm (no Python call between them), as
pin_cost.py measures a row's pin:
  noop(n)    n x 2 retire_epoch_current   — a plain exported kernel call (the baseline)
  miss(n)    n x (eve_region_bind v, eve_region_unbind v) over a value in this slab's OWN allocator — what r.h + r.l cost for
             nearly every let the corpus compiles (the range check answers 0: no count, no list)
  hit(n)     n x (eve_region_bind x, eve_region_unbind x) over a value in an ADOPTED page — a hold taken and given back (the
             count atomics and the list entry)
Single thread, uncontended. The program-runtime legs r.h / r.l add one wasm-to-wasm call each over these exports and a prefilter
that answers 0 without calling them for a value outside any adopted page: port_direct_pin.py --cost measures the legs themselves.
usage: hold_cost.py <kernel.wasm> [pairs, default 5,000,000]"""
import importlib.util, os, sys, time
import wasmtime as w

HERE = os.path.dirname(os.path.realpath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "..", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)

WAT = """(module
  (import "kernel" "eve_region_bind" (func $b (param i32) (result i32)))
  (import "kernel" "eve_region_unbind" (func $u (param i32) (result i32)))
  (import "kernel" "retire_epoch_current" (func $c (result i32)))
  (func (export "pairs") (param $n i32) (param $v i32)
    (loop $l (drop (call $b (local.get $v))) (drop (call $u (local.get $v))) (local.set $n (i32.sub (local.get $n) (i32.const 1))) (br_if $l (local.get $n))))
  (func (export "noop") (param $n i32)
    (loop $l (drop (call $c)) (drop (call $c)) (local.set $n (i32.sub (local.get $n) (i32.const 1))) (br_if $l (local.get $n)))))"""

W = kd._adopted_world(sys.argv[1], 4)
k = W["k"]
for i in range(2): assert W["adopt"](i) > 0
x = k.f("eve_slot_resolve", W["slots"][0])
own = k.f("alloc_block", 4)
n = int(sys.argv[2]) if len(sys.argv) > 2 else 5_000_000
lk = w.Linker(k.engine); lk.define(k.store, "env", "memory", k.mem); lk.define_instance(k.store, "kernel", k.inst)
m = w.Module(k.engine, w.wat2wasm(WAT))
ex = lk.instantiate(k.store, m).exports(k.store)
best = {}
for name, v in (("noop", None), ("miss", own), ("hit", x)) * 3:
    t0 = time.perf_counter()
    if name == "noop": ex["noop"](k.store, n)
    else: ex["pairs"](k.store, n, v)
    dt = time.perf_counter() - t0
    best[name] = min(best.get(name, dt), dt)
noop_ns = best["noop"] / (2 * n) * 1e9
miss_ns = best["miss"] / n * 1e9
hit_ns = best["hit"] / n * 1e9
print(f"HOLD-COST: {n:,} iterations, best of 3: a plain exported kernel call {noop_ns:.1f} ns; bind + unbind of a value outside "
      f"any adopted page (the common let) {miss_ns:.1f} ns per pair ({miss_ns / 2:.1f} ns per call); bind + unbind of a value in an "
      f"adopted page {hit_ns:.1f} ns per pair (single thread, uncontended; the legs r.h / r.l add one wasm-to-wasm call each)")
