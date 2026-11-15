#!/usr/bin/env python3
"""probe_capture.py — L04 MF1 round 3, the round-2b audit's B1 and B2 (probes P1 / P2 of audits/L04-mf1-round2b.md), as red-first pins.

Tooling, not product code: python `wasmtime` over kernel.wasm, with the REAL closures module (closures.wat assembled) linked to the
kernel on the same shared memory, so a closure is built by the port's own clo1 -> cap_store and not by a replay of what it calls.

  P1 (B1)  `(defn mk-clo [m] (let [p (get m 0)] (fn [] p)))`: the let binds a page value (r.h), the closure captures it (clo1), the
           let ends (r.l) and the closure — the let's value — escapes. Round 2b: cap_store's eve_region_hold DEDUPED against the let's
           own entry, the let's exit removed it, held 1 -> 0, the page's region was reused and the closure read another page's bytes.
           Round 3 (the ruling: a hold is a COUNT owned by what reaches the value; nothing dedupes): a let local and a capture of the
           same value are two holds; the capture survives the let's exit inside the unit.
  P2 (B2)  the closure outlives the unit: stored in an atom (retire_hold_begin) — the unit's end (eve_hold_release_to) must not take its
           captured value's region with it; the ledger holds what the stored closure REACHES (rt_lg_value descends into a 'clo '
           block's captures) until the swap that replaces it (retire_hold_end), and a later unit's evictions + adoptions cannot reuse it.
  P2b      a closure inside a map the atom stores (children of a fresh root: the same descent), released with the root.
Red on the round-2b kernel + closures (tip aea04716d); green with round 3's.
usage: probe_capture.py <kernel.wasm> [closures.wat]"""
import importlib.util, os, subprocess, sys, tempfile
import wasmtime as w
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "kernel_direct.py")); kd = importlib.util.module_from_spec(spec)
sys.modules["kd"] = kd; sys.argv_saved = sys.argv; spec.loader.exec_module(kd)
KERN = sys.argv[1]
CLO_WAT = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(KERN), "closures.wat")
check = kd.check

def link_closures(k):
    """the assembled closures module on the kernel's memory, its `kernel` imports served by the kernel instance"""
    out = os.path.join(tempfile.mkdtemp(prefix="clo-"), "closures.wasm")
    r = subprocess.run(["wat2wasm", "--enable-threads", "--enable-exceptions", CLO_WAT, "-o", out], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    mod = w.Module.from_file(k.engine, out)
    lk = w.Linker(k.engine); lk.define(k.store, "env", "memory", k.mem); lk.define_instance(k.store, "kernel", k.inst)
    ex = lk.instantiate(k.store, mod).exports(k.store)
    return lambda name, *a: ex[name](k.store, *a)

def world():
    W = kd._adopted_world(KERN, 12); k = W["k"]
    for i in range(3): assert W["adopt"](i) > 0
    x = k.f("eve_slot_resolve", W["slots"][0])
    return W, k, x, W["kdc"].region_base(x)

def evict_and_adopt(W, k, P):
    """a later part of the program (the same unit for P1, a later unit for P2): the policy evicts P's page, the epoch moves on, and
    adoptions of other pages claim regions — the region of an evicted page that no hold covers is the first one taken"""
    k.f("eve_region_release", P)
    for _ in range(4): k.f("retire_epoch_inc")
    return [W["adopt"](i) for i in range(3, 9)]

def reads(k, x): return (k.ld(x + 16), k.ld(x + 20))
OWN = (0, 0x5eed0000)

# ---- P1: a closure captures a let-bound page value and escapes the let (the same unit)
W, k, x, P = world(); clo1 = link_closures(k)
k.f("eve_region_bind", x)                                  # (let [p <page value>]      r.h
c = clo1("clo1", 7, x)                                             # (fn [] p)                   u.C1 -> clo1 -> cap_store
held_cap = k.f("eve_region_held", P)
k.f("eve_region_unbind", x)                                # the let's value exit        r.l
check("P1 (B1): the closure's capture is its own hold — two holds of one region while the let is open (a let local + a capture: counts, no dedupe)",
      held_cap == 2, held_cap)
check("P1 (B1): the let's exit gives back the let's hold only: the capture's hold stands", k.f("eve_region_held", P) == 1, k.f("eve_region_held", P))
took = evict_and_adopt(W, k, P)
check("P1 (B1): the policy's eviction of the page and later adoptions in the same unit do not reuse its region", P not in took, f"{P:#x} in {[hex(t) for t in took]}")
check("P1 (B1): the closure's captured value reads its own bytes", reads(k, x) == OWN and k.f("eve_region_held", P) >= 1, reads(k, x))
# the unit's end: the capture's hold is released with the unit (a closure that is not stored dies with it)
k.f("eve_hold_release_to", 0)
check("P1 (B1): nothing stored the closure: the unit's end releases the capture", k.f("eve_region_held", P) == 0, k.f("eve_region_held", P))

# ---- P2: the closure outlives the unit — stored in an atom, read by a later unit
W, k, x, P = world(); clo1 = link_closures(k)
mark = k.f("eve_hold_mark")                                # unit (form 1) starts
c = clo1("clo1", 7, x)                                             # (swap! a assoc :f (fn [] p)) — p a parameter here: the capture is the only hold
holder = k.f("alloc_block", 6)
k.f("retire_hold_begin", holder | 1, 0, c)                 # the atom's ledger hold of the stored closure
k.f("eve_hold_release_to", mark)                           # form 1 ends (rt-unit-end)
check("P2 (B2): the form's end does not take the stored closure's captured region with it (the ledger holds what the closure reaches)",
      k.f("eve_region_held", P) >= 1, k.f("eve_region_held", P))
took = evict_and_adopt(W, k, P)                            # a later form: the policy evicts, other pages are adopted
check("P2 (B2): a later form's adoptions cannot reuse the region", P not in took, f"{P:#x} in {[hex(t) for t in took]}")
check("P2 (B2): the atom's closure reads its captured value's own bytes", reads(k, x) == OWN, reads(k, x))
k.f("retire_hold_end", c)                                  # the swap that replaces the stored version
check("P2 (B2): the swap that replaces the version releases the capture's region: nothing held", kd._tier_stats(k)["held"] == 0, kd._tier_stats(k))
check("P2 (B2): ... and the next adoption takes it", W["adopt"](9) == P, "")

# ---- P2b: a closure that is a CHILD of the stored root (swap! a assoc :f (fn [] p)); two holders of one root release one at a time
W, k, x, P = world(); clo1 = link_closures(k)
c = clo1("clo1", 7, x)
root = k.f("hm_assoc_off", k.f("hm_create"), k.box(7), c)
h1, h2 = k.f("alloc_block", 6), k.f("alloc_block", 6)
k.f("retire_hold_begin", h1 | 1, 0, root); k.f("retire_hold_begin", h2 | 1, 0, root)
k.f("eve_hold_release_to", 0)
check("P2b: a closure inside a stored map holds its captured region (the ledger descends through the map into the closure)",
      k.f("eve_region_held", P) >= 1, k.f("eve_region_held", P))
took = evict_and_adopt(W, k, P)
check("P2b: later adoptions cannot reuse it and the capture reads its own bytes", P not in took and reads(k, x) == OWN, (f"{P:#x}", reads(k, x)))
k.f("retire_hold_end", root)
check("P2b: one of two holders releasing leaves the region held", k.f("eve_region_held", P) >= 1, k.f("eve_region_held", P))
k.f("retire_hold_end", root)
check("P2b: the last holder releasing gives it back: nothing held", kd._tier_stats(k)["held"] == 0, kd._tier_stats(k))
# ---- P4 (MF-1, round 4: the round-3 audit's X19): a closure a form HOLDS but neither made nor stored. Form 1 stores the closure c (captures
# page value x) in an atom and ends; form 2 `(let [f @a] ...)` binds it (r.h = eve_region_bind): the closure block lives in this slab's own
# allocator, so round 3's bind held nothing of what it captures; the atom's replacing swap then released the ledger's hold and the let-bound
# closure's capture read another page's bytes (3,1592590339). Round 4: eve_region_bind / _unbind descend a 'clo ' block's captures.
W, k, x, P = world(); clo1 = link_closures(k)
m = k.f("eve_hold_mark"); c = clo1("clo1", 7, x)
h = k.f("alloc_block", 6); k.f("retire_hold_begin", h | 1, 0, c); k.f("eve_hold_release_to", m)    # form 1 stores it, ends
check("P4 (MF-1): the stored closure's capture is held by the ledger across form 1's end", k.f("eve_region_held", P) == 1, k.f("eve_region_held", P))
m2 = k.f("eve_hold_mark")                                                                           # form 2 starts
bound = k.f("eve_region_bind", c)                                                                   # (let [f @a]   r.h
check("P4 (MF-1): binding the closure holds what it captures (r.h answers the holds taken, >= 1; round 3 answered 0)", bound >= 1, bound)
check("P4 (MF-1): ... the page's region is held twice now (the ledger's hold and the let's)", k.f("eve_region_held", P) == 2, k.f("eve_region_held", P))
k.f("retire_hold_end", c)                                                                           # the atom's replacing swap
check("P4 (MF-1): the replacing swap releases the ledger's hold; the let's hold of the closure's capture stands", k.f("eve_region_held", P) == 1, k.f("eve_region_held", P))
took = evict_and_adopt(W, k, P)
check("P4 (MF-1): the policy's eviction and later adoptions cannot reuse the region; the let-bound closure's capture reads its own bytes",
      P not in took and reads(k, x) == OWN, (f"{P:#x}", reads(k, x)))
un = k.f("eve_region_unbind", c)                                                                    # the let's value exit   r.l
check("P4 (MF-1): the let's exit gives the capture's hold back (r.l answers the holds released >= 1); nothing held; the hold list is back at the unit's mark",
      un >= 1 and kd._tier_stats(k)["held"] == 0 and k.f("eve_hold_mark") == m2, (un, kd._tier_stats(k), k.f("eve_hold_mark"), m2))
check("P4 (MF-1): ... and the next adoption takes the region", W["adopt"](9) == P, "")

# ---- P4b: a closure capturing a closure capturing x, the outer one stored, read back and bound — the descent is recursive and symmetric
W, k, x, P = world(); clo1 = link_closures(k)
m = k.f("eve_hold_mark"); inner = clo1("clo1", 7, x); outer = clo1("clo1", 9, inner)
check("P4b: building the outer closure over the inner one holds x once per capture reached (inner's own + outer's descent into it)", k.f("eve_region_held", P) == 2, k.f("eve_region_held", P))
h = k.f("alloc_block", 6); k.f("retire_hold_begin", h | 1, 0, outer); k.f("eve_hold_release_to", m)
check("P4b: the stored outer closure holds x through the inner one (ledger: one entry in x's page)", k.f("eve_region_held", P) == 1, k.f("eve_region_held", P))
m2 = k.f("eve_hold_mark"); k.f("eve_region_bind", outer)
check("P4b: the let's bind of the outer closure reaches x through the inner closure", k.f("eve_region_held", P) == 2, k.f("eve_region_held", P))
k.f("retire_hold_end", outer)
took = evict_and_adopt(W, k, P)
check("P4b: after the replacing swap the let-bound outer closure's capture's capture reads its own bytes", P not in took and reads(k, x) == OWN, (f"{P:#x}", reads(k, x)))
k.f("eve_region_unbind", outer)
check("P4b: the let's exit releases it all: nothing held, the list back at its mark", kd._tier_stats(k)["held"] == 0 and k.f("eve_hold_mark") == m2, (kd._tier_stats(k), k.f("eve_hold_mark"), m2))

# ---- P4c: exact counts and an exact list: a closure with FOUR captures of one value — bind is four holds, unbind is the same four, in reverse
# order (the top of the hold list each time, so the 32-entry unbind scan is never the limit); a closure over non-page values holds nothing
W, k, x, P = world(); clo1 = link_closures(k)
m = k.f("eve_hold_mark")
c4 = clo1("clo4", 7, x, x, x, x)
if True:
    k.f("eve_hold_release_to", m); m = k.f("eve_hold_mark")
    b = k.f("eve_region_bind", c4)
    check("P4c: binding a closure of four captures of one value takes four holds (a count each: nothing dedupes)", b == 4 and k.f("eve_region_held", P) == 4, (b, k.f("eve_region_held", P)))
    u = k.f("eve_region_unbind", c4)
    check("P4c: unbinding it releases the same four and pops the same four list entries", u == 4 and k.f("eve_region_held", P) == 0 and k.f("eve_hold_mark") == m, (u, k.f("eve_region_held", P), k.f("eve_hold_mark"), m))
W, k, x, P = world(); clo1 = link_closures(k)
cn = clo1("clo1", 7, k.box(5))
check("P4d: a closure capturing a non-page block holds nothing: bind and unbind answer 0, no list entry",
      k.f("eve_region_bind", cn) == 0 and k.f("eve_region_unbind", cn) == 0 and k.f("eve_hold_mark") == 0, k.f("eve_hold_mark"))
print("PROBE-CAPTURE:", "PASS" if kd.ok_all else "FAIL")
sys.exit(0 if kd.ok_all else 1)
