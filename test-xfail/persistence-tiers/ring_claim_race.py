#!/usr/bin/env python3
"""L14 unit 7 round 3, the round-2 audit's N-H (tooling, not product code): what the readers ring's first claim costs when N
threads make their first pin at once.

retire.vs `rt_ring_base` claims the ring lazily: `claim_region`, THEN a CAS of RETIRE_RING_BASE_OFF from 0; the loser keeps the
winner's ring and its own claimed region stays idle ("claim_region has no un-claim"). With every read row pinning once the slab
has an adopted page (program_runtime.vs pm_enter), the first pin of N threads can race. This script MEASURES the leak: N
threads (python threads over one shared memory, each calling the kernel's retire_begin_read through its own instance) released
by a barrier, `trials` fresh kernels; per trial the leaked regions = regions claimed - 1 (the ring's own).

  bound     at most N - 1 regions per slab lifetime (each losing claimer holds exactly one); asserted: observed <= N - 1
  receipt   the distribution over the trials (how many trials leaked 0, 1, ... regions)

The ring is retire.vs's (L04's file): single-claimant (a CAS before the claim) would also need a 'claiming' state every reader
of the cell treats as 'no ring yet'; the leak is bounded and named instead (vs/docs/semantics.md, the working set).
usage: ring_claim_race.py <kernel.wasm> [threads, default 4] [trials, default 60]"""
import importlib.util, os, sys, threading
import wasmtime as w

HERE = os.path.dirname(os.path.realpath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "..", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)

path = sys.argv[1]
n = int(sys.argv[2]) if len(sys.argv) > 2 else 4
trials = int(sys.argv[3]) if len(sys.argv) > 3 else 60
RING_BASE_OFF = 472                                    # header-map.vs RETIRE_RING_BASE_OFF
REGION_COUNT_OFF = 0                                   # the slab's claimed-region count (eve's header cell 0)

# a helper module imports the kernel's exports and spins on a gate word in the shared memory, then makes its first pin: every
# thread is inside the spin when the gate opens, so the pins start within a few instructions of each other
GATE_WAT = """(module
  (import "env" "memory" (memory 1 32768 shared))
  (import "k" "begin" (func $begin (result i32)))
  (func (export "pin") (param $gate i32) (result i32)
    (loop $spin (br_if $spin (i32.eqz (i32.atomic.load (local.get $gate)))))
    (call $begin)))"""
dist = {}
errs = []
base = kd.fresh(path)
for t in range(trials):
    k0 = kd.fresh(path)
    eng, mod, mem = k0.engine, k0.module, k0.mem
    gate = k0.f("alloc_block", 2)                      # (the first allocation claims its class's first region: before c0)
    k0.st(gate, 0)
    c0 = k0.ld(REGION_COUNT_OFF)
    ready = threading.Barrier(n + 1)
    got = []

    def run(i):
        try:
            k = kd.Kern(None, eng, mem, mod)
            h = w.Instance(k.store, w.Module(eng, GATE_WAT), [mem, k.ex["retire_begin_read"]]).exports(k.store)
            ready.wait()
            got.append(h["pin"](k.store, gate))
        except Exception as ex:                        # a thread that traps is a finding, not a skip
            errs.append(repr(ex))
    ts = [threading.Thread(target=run, args=(i,)) for i in range(n)]
    for th in ts: th.start()
    ready.wait()
    k0.st(gate, 1)                                     # the gate opens: every thread is (about to be) in its spin
    for th in ts: th.join()
    leaked = (k0.ld(REGION_COUNT_OFF) - c0) - 1
    ring = k0.ld(RING_BASE_OFF)
    dist[leaked] = dist.get(leaked, 0) + 1
    if ring <= 0 or len(got) != n or any(g < 0 for g in got):
        errs.append(f"trial {t}: ring {ring}, pins {got}")
print(f"  ring first-claim race: {n} threads x {trials} fresh kernels: regions leaked per trial (claimed - 1): "
      + ", ".join(f"{k}: {v} trials" for k, v in sorted(dist.items())))
kd.check("RING-RACE: every thread got a pin and the ring exists", not errs, "; ".join(errs[:2]))
kd.check(f"RING-RACE N-H: the leak is bounded by N - 1 = {n - 1} regions per slab lifetime (each losing claimer holds exactly one)",
         max(dist) <= n - 1 and min(dist) >= 0, str(dist))
print("RING-CLAIM-RACE:", "PASS" if kd.ok_all else "FAIL")
sys.exit(0 if kd.ok_all else 1)
