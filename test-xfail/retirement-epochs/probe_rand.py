#!/usr/bin/env python3
"""probe_rand.py — L04 MF1 round 4: the randomized hold-symmetry property (the round-3 audit's probe_rand.py, adopted as a gate; tooling, not product code).

Three atoms swap structurally-shared maps whose values are page values, nested maps, vectors, closures over page values and vectors of
closures (the ledger's holds, retire_hold_begin / _end), while a FORM binds page values and closures (eve_region_bind / _unbind: the
let's holds, a closure's captures reached — MF-1) and the policy's churn evicts pages and adopts others. Invariants, checked after every step:
  (I1) every page value a held root or a bound value reaches has held(P) >= 1 and reads its own bytes
  (I2) after every holder is released and every binding unbound, nothing is held (no leak, no negative count, taken == released).
The form binds kinds 1 (a page value) and 4 (a closure over one) — MF-1's scope. PROBE_RAND_BIND_KINDS=14415 adds kind 5 (a VECTOR of closures bound by a
let): it reports violations, MEASURED and NAMED (a let-bound collection holds nothing of the closures inside it: their captures are raw offsets; the
descent of eve_region_bind is the closure's own, a collection walk is the ledger's) — the documented limit, not a gate.
usage: probe_rand.py <kernel.wasm> [seeds=30] [steps=150] [closures.wat]"""
import importlib.util, os, random, subprocess, sys, tempfile
import wasmtime as w
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "kernel_direct.py")); kd = importlib.util.module_from_spec(spec)
sys.modules["kd"] = kd; spec.loader.exec_module(kd)
KERN = sys.argv[1]
SEEDS = int(sys.argv[2]) if len(sys.argv) > 2 else 30
STEPS = int(sys.argv[3]) if len(sys.argv) > 3 else 150
CLO_WAT = sys.argv[4] if len(sys.argv) > 4 else os.path.join(os.path.dirname(KERN), "closures.wat")

def link_closures(k):
    out = os.path.join(tempfile.mkdtemp(prefix="clo-"), "closures.wasm")
    r = subprocess.run(["wat2wasm", "--enable-threads", "--enable-exceptions", CLO_WAT, "-o", out], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    mod = w.Module.from_file(k.engine, out)
    lk = w.Linker(k.engine); lk.define(k.store, "env", "memory", k.mem); lk.define_instance(k.store, "kernel", k.inst)
    ex = lk.instantiate(k.store, mod).exports(k.store)
    return lambda name, *a: ex[name](k.store, *a)

class H: pass
BIND_KINDS = tuple(int(c) for c in os.environ.get("PROBE_RAND_BIND_KINDS", "1441").replace(",", ""))   # 1 a page value, 4 a closure over one; 5 (a vector of closures) is the named limit

def run(seed, steps):
    rnd = random.Random(seed)
    W = kd._adopted_world(KERN, 14); k = W["k"]
    for i in range(3): assert W["adopt"](i) > 0
    X = [k.f("eve_slot_resolve", W["slots"][i]) for i in range(3)]
    P = [W["kdc"].region_base(x) for x in X]
    OWN = lambda i: (i, 0x5eed0000 + i)
    reads = lambda x: (k.ld(x + 16), k.ld(x + 20))
    held = lambda p: k.f("eve_region_held", p)
    ok = lambda i: reads(X[i]) == OWN(i)
    nxt = [3]; bad = []
    clo1 = link_closures(k)
    holders = []
    for _ in range(3):
        o = H(); o.id = k.f("alloc_block", 6); o.root = None; o.keys = {}; holders.append(o)
    bound = []                                   # (value, reach) the form's let bindings
    def reach(o):
        s = set()
        for v in o.keys.values(): s |= v
        return s
    def val(kind):
        """a value and the page indices it reaches; a closure's creation holds (cap_store) are released at once, so only the ledger's and the form's
        explicit binds protect it — the unit is not what keeps it (the MF-1 shape)"""
        m = k.f("eve_hold_mark"); v, r = val0(kind); k.f("eve_hold_release_to", m); return v, r
    def val0(kind):
        live = [i for i in range(3) if ok(i)]
        if kind == 0 or not live: return k.box(rnd.randrange(1000)), set()
        i = rnd.choice(live)
        if kind == 1: return X[i], {i}
        if kind == 2: return k.f("hm_assoc_off", k.f("hm_create"), k.box(rnd.randrange(50)), X[i]), {i}
        if kind == 3: return k.f("vec_conj_off", k.f("vec_create"), X[i]), {i}
        c = clo1("clo1", 7, X[i])
        if kind == 4: return c, {i}
        return k.f("vec_conj_off", k.f("vec_create"), c), {i}
    def swap(o):
        key = rnd.randrange(6)
        v, r = val(rnd.randrange(6))
        base = o.root if o.root is not None else k.f("hm_create")
        new = k.f("hm_assoc_off", base, k.box(key), v)
        if o.root is None: k.f("retire_hold_begin", o.id | 1, 0, new)
        else: k.f("retire_hold_begin", o.id | 1, o.root, new); k.f("retire_hold_end", o.root)
        o.root = new; o.keys[key] = r
    def churn():
        i = rnd.randrange(3)
        k.f("eve_region_release", P[i])
        for _ in range(4): k.f("retire_epoch_inc")
        if nxt[0] < 14: W["adopt"](nxt[0]); nxt[0] += 1
    for step in range(steps):
        op = rnd.random()
        if op < 0.45: swap(rnd.choice(holders))
        elif op < 0.65 and nxt[0] < 14: churn()
        elif op < 0.75:
            o = rnd.choice(holders)
            if o.root is not None:               # a holder drops its value (a fresh empty map): release old, hold new
                new = k.f("hm_create"); k.f("retire_hold_begin", o.id | 1, o.root, new); k.f("retire_hold_end", o.root); o.root = new; o.keys = {}
        elif op < 0.9:                           # the form binds a page value or a closure over one (r.h)
            v, r = val(rnd.choice(BIND_KINDS))
            if r: k.f("eve_region_bind", v); bound.append((v, r))
        elif bound:                              # a let's exit (r.l)
            v, r = bound.pop(rnd.randrange(len(bound))); k.f("eve_region_unbind", v)
        live = set().union(*[reach(o) for o in holders], *[r for _, r in bound]) if (holders or bound) else set()
        for i in live:
            if held(P[i]) < 1 or not ok(i): bad.append((step, i, held(P[i]), reads(X[i])))
    for o in holders:
        if o.root is not None: k.f("retire_hold_end", o.root)
    for v, r in bound: k.f("eve_region_unbind", v)
    k.f("eve_hold_release_to", 0)                # the unit's end (closure-capture temporaries)
    st = kd._tier_stats(k)
    print(f"seed {seed} steps {steps}: violations {len(bad)} {bad[:3]}; end held {st['held']} taken {st['taken']} released {st['released']}", flush=True)
    return (not bad) and st["held"] == 0

fails = [s for s in range(1, SEEDS + 1) if not run(s, STEPS)]
print(f"PROBE-RAND: {'PASS' if not fails else 'FAIL'} ({SEEDS} seeds x {STEPS} steps; failing seeds {fails})")
sys.exit(0 if not fails else 1)
