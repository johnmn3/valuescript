#!/usr/bin/env python3
"""Unit-birth attribution probe (defect F11 follow-up, 2026-10-19; tooling, not product code).

Question: the c1 accumulation shape — a large value built inside a unit (a form /
task) and dropped, never published to an atom — is reclaimed by WHICH mechanism?

  U) unit leg: unit_push / build a 20,000-element vec / unit_close, root dropped.
     Per iteration: the new vec's root offset, unit_completed, unit_reclaimed,
     deferred-queue pending. If unit births were reclaimed at close, root offsets
     recycle in a bounded band and unit_reclaimed advances.
  C) control leg: the same vecs, each retired against its successor through
     retire_diff_stats + deferred drives + sweep (the F11 settle path). The
     ground truth is the sweep counter: every predecessor's candidates must
     be swept (647/iter). (Root offsets are NOT a reuse signal in this
     allocator — it allocates from class frontiers and recycles at region
     granularity — so they are printed for information only.)

The U leg is EXPECTED-RED on any kernel whose unit scan is disabled: it is
the red-first measurement for the unit-reclaim follow-up, and flips when a
safe unit-end reclaim lands.

Usage: kernel_direct_unitbirths.py <kernel.wasm>
"""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import kernel_direct as kd

path = sys.argv[1]
N = 20000
ITERS = 8

def build(k, pool):
    v = k.f("vec_create")
    for x in pool:
        v = k.f("vec_conj_off", v, x)
    return v

def dq_pending(k):
    try:
        return k.f("retire_deferred_pending")
    except Exception:
        return -1

# ---- U: unit births -----------------------------------------------------------
k = kd.fresh(path)
pool = [k.box(i) for i in range(N)]          # built before unit_init: not journaled
print(f"INFO unit_init -> {k.f('unit_init')}", flush=True)
roots = []
t0 = time.time()
for i in range(ITERS):
    k.f("unit_push")
    v = build(k, pool)
    k.f("unit_close")
    roots.append(v)
    print(f"INFO U iter {i}: root={v} completed={k.f('unit_completed')} "
          f"reclaimed={k.f('unit_reclaimed')} dq_pending={dq_pending(k)}", flush=True)
span = roots[-1] - roots[0]
rec = k.f('unit_reclaimed')
print(f"INFO U root span over {ITERS} iters: {span} (informational) in {time.time()-t0:.1f}s", flush=True)
print(("PASS U unit births reclaimed at close" if rec > 0 else
       "RED  U unit births are NOT reclaimed at unit close (expected while the unit scan is disabled)")
      + f"  [reclaimed={rec} after {k.f('unit_completed')} units, dq_pending={dq_pending(k)}]", flush=True)

# ---- C: control — the same shape through the settle path ----------------------
k2 = kd.fresh(path)
pool2 = [k2.box(i) for i in range(N)]
prev = build(k2, pool2)
roots2 = [prev]
freed_total = 0
for i in range(ITERS):
    v = build(k2, pool2)
    n, r = k2.stats(prev, v, 0)
    steps = 0
    while k2.f("retire_deferred_pending") > 0 and steps < 200:
        k2.f("retire_deferred_drive", 32768); steps += 1
    for _ in range(3): k2.f("retire_epoch_inc")
    freed_total += k2.f("retire_sweep")
    roots2.append(v)
    prev = v
    print(f"INFO C iter {i}: root={v} receipt_emitted={n} cands={r[2]} freed_total={freed_total}", flush=True)
span2 = max(roots2) - min(roots2)
want = 647 * ITERS
print(("PASS C settle path frees every predecessor" if freed_total == want else "FAIL C settle path under-freed")
      + f"  [freed_total={freed_total} of {want}, root span (informational)={span2}]", flush=True)
