#!/usr/bin/env python3
"""Deferred-retirement kernel-direct probe (work; tooling, not product code).

Drives kernel.wasm alone through the retirement-epochs harness idiom:
  A) the 60k disjoint-vector swap (wave A's F11 measurement shape): the settle's
     receipt must read as today's inconclusive drop (emitted 0, inconclusive 1),
     but a job must be pending afterwards; driving it must complete the descent
     and the sweep must then free ~all of the predecessor's blocks.
  B) the same swap at 5,000 elements (below the budget): the settle must stay
     synchronous — no job, blocks emitted at once (the common path is unchanged).
  C) a backlog of three large swaps: while the queue is non-empty later settles
     enqueue unscanned; driving drains them FIFO and every predecessor frees.
Usage: probe_dq.py <kernel.wasm>
"""
import sys, time
import os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import kernel_direct as kd

path = sys.argv[1]
ok = True
def check(name, cond, detail=""):
    global ok
    print(("PASS " if cond else "FAIL ") + name + (("  [" + str(detail) + "]") if detail != "" else ""), flush=True)
    if not cond: ok = False

def dq_stats(k):
    out = k.f("alloc_block", 4)
    k.f("retire_deferred_stats", out)
    names = ["qlen", "enqueued", "completed", "dropped", "steps", "visits", "head_items", "head_state"]
    v = {n: k.ld(out + 4 * i) for i, n in enumerate(names)}
    k.f("free_block_off", out)
    return v

def mk_vec_shared(k, pool, order):
    v = k.f("vec_create")
    for i in order:
        nv = k.f("vec_conj_off", v, pool[i])
        pass  # intermediates stay allocated: conj_off reuses the tail in place
        v = nv
    return v

def sweep_all(k):
    for _ in range(3): k.f("retire_epoch_inc")
    return k.f("retire_sweep")

# ---- A: the 60k disjoint swap -------------------------------------------------
N = 60000
k = kd.fresh(path)
t0 = time.time()
pool = list(range(N))
v1 = mk_vec_shared(k, pool, range(N))
v2 = mk_vec_shared(k, pool, range(N - 1, -1, -1))
print(f"INFO built two disjoint {N}-element vecs in {time.time()-t0:.1f}s (v1={v1} v2={v2})", flush=True)
n, r = k.stats(v1, v2, 0)
print(f"INFO swap receipt: emitted={n} receipt[emitted refused cands inconcl overflow released]={r}", flush=True)
check("A1 settle receipt is the inconclusive drop of today (emitted 0, inconclusive 1)", n == 0 and r[3] == 1, r)
cands = r[2]
try:
    d = dq_stats(k)
    print("INFO deferred stats after settle:", d, flush=True)
    check("A2 a job is pending (queue length 1, enqueued 1)", d["qlen"] == 1 and d["enqueued"] == 1, d)
    steps = 0
    while k.f("retire_deferred_pending") > 0 and steps < 200:
        k.f("retire_deferred_drive", 32768)
        steps += 1
    d = dq_stats(k)
    print(f"INFO after {steps} drives:", d, flush=True)
    check("A3 the descent completed (completed 1, dropped 0)", d["completed"] == 1 and d["dropped"] == 0, d)
    c0 = k.counters()
    sw = sweep_all(k)
    c1 = k.counters()
    print(f"INFO sweep freed {sw}; counters swept {c0['swept']} -> {c1['swept']}, retired-list n {c1['list-n']}", flush=True)
    check("A4 the predecessor's blocks were actually freed by the sweep (>= 90% of candidates)",
          sw >= int(0.9 * cands), f"swept {sw} of {cands} candidates")
except Exception as e:
    check("A deferred exports exist and the queue drains", False, f"{type(e).__name__}: {e}")

# ---- B: a small swap stays synchronous ---------------------------------------
k2 = kd.fresh(path)
pool2 = list(range(5000))
w1 = mk_vec_shared(k2, pool2, range(5000))
w2 = mk_vec_shared(k2, pool2, range(4999, -1, -1))
n, r = k2.stats(w1, w2, 0)
print(f"INFO small swap receipt: emitted={n} r={r}", flush=True)
check("B1 the 5k swap settles synchronously (emitted > 0, inconclusive 0)", n > 0 and r[3] == 0, r)
try:
    check("B2 no job was enqueued for it", k2.f("retire_deferred_pending") == 0)
except Exception as e:
    check("B2 deferred exports exist", False, str(e))

# ---- C: a backlog of large swaps drains in order -----------------------------
k3 = kd.fresh(path)
pool3 = list(range(N))
vers = [mk_vec_shared(k3, pool3, range(N))]
for j in range(3):
    vers.append(mk_vec_shared(k3, pool3, range(N - 1, -1, -1) if j % 2 == 0 else range(N)))
tot_cands = 0
for j in range(3):
    n, r = k3.stats(vers[j], vers[j + 1], 0)
    tot_cands += r[2]
    print(f"INFO backlog swap {j}: receipt emitted={n} inconcl={r[3]} cands={r[2]}", flush=True)
d = dq_stats(k3)
print("INFO backlog deferred stats:", d, flush=True)
check("C1 all three swaps enqueued and none dropped (the entry pace may complete an earlier job meanwhile)",
      d["enqueued"] == 3 and d["dropped"] == 0 and d["qlen"] + d["completed"] == 3, d)
steps = 0
while k3.f("retire_deferred_pending") > 0 and steps < 600:
    k3.f("retire_deferred_drive", 32768)
    steps += 1
d = dq_stats(k3)
print(f"INFO backlog after {steps} drives:", d, flush=True)
check("C2 the backlog drained (completed 3, dropped 0)", d["completed"] == 3 and d["dropped"] == 0, d)
sw = sweep_all(k3)
print(f"INFO backlog sweep freed {sw} of {tot_cands} total candidates", flush=True)
check("C3 the backlog's blocks were freed (>= 90%)", sw >= int(0.9 * tot_cands), f"{sw}/{tot_cands}")

print("PROBE", "PASS" if ok else "FAIL", flush=True)
sys.exit(0 if ok else 1)
