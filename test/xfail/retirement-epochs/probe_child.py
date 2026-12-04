#!/usr/bin/env python3
"""probe_child.py — L04 MF1 round 3, the round-2b audit's B3 (probe P3 of audits/L04-mf1-round2b.md), as a red-first pin.

Tooling, not product code: python `wasmtime` over kernel.wasm. `(swap! a assoc k x)` with x a value in an ADOPTED page: the new root is
a FRESH map (hm_assoc_off) in this slab's own allocator and x is its child. Round 2b's ledger held the region of the stored ROOT only
(rt_lg_region on the root), so the child's page was not held: held(P) = 0 after the store, the next adoptions reused P and the atom's
child read another page's bytes. Round 3 (the ruling: a root store holds every adopted-page value REACHABLE from the stored root):
the ledger's walkers hold the region of every value, node and child they reach, symmetrically on release.
  P3   a fresh map with the page value as its child: held after the store, bytes intact across eviction + adoptions, released with the root
  P3b  a vector root with the page value as its tail element (the second collection shape)
  P3c  a shared child: two roots hold the same child; releasing one root leaves it held, the second releases it
  P3d  a release of a root never held changes no count (the unpaired release never steals another holder's hold)
Red on the round-2b kernel (tip aea04716d); green with round 3's.
usage: probe_child.py <kernel.wasm>"""
import importlib.util, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "kernel_direct.py")); kd = importlib.util.module_from_spec(spec)
sys.modules["kd"] = kd; spec.loader.exec_module(kd)
KERN = sys.argv[1]
check = kd.check
OWN = (0, 0x5eed0000)
def world(n=12):
    W = kd._adopted_world(KERN, n); k = W["k"]
    for i in range(3): assert W["adopt"](i) > 0
    x = k.f("eve_slot_resolve", W["slots"][0])
    return W, k, x, W["kdc"].region_base(x)
def evict_and_adopt(W, k, P):
    k.f("eve_region_release", P)
    for _ in range(4): k.f("retire_epoch_inc")
    return [W["adopt"](i) for i in range(3, 9)]
def reads(k, x): return (k.ld(x + 16), k.ld(x + 20))

# ---- P3: (swap! a assoc k x) — a fresh map root, the adopted-page block x its child
W, k, x, P = world()
root = k.f("hm_assoc_off", k.f("hm_create"), k.box(7), x)
holder = k.f("alloc_block", 6)
k.f("retire_hold_begin", holder | 1, 0, root)
check("P3 (B3): the stored root is a fresh block of this slab's own allocator, not in an adopted region", W["kdc"].region_base(root) != P, "")
check("P3 (B3): the ledger's hold of the root holds the region of the adopted-page value it REACHES (held(P) >= 1 after the store)",
      k.f("eve_region_held", P) >= 1, k.f("eve_region_held", P))
took = evict_and_adopt(W, k, P)
check("P3 (B3): a later form's adoptions do not reuse the child's region", P not in took, f"{P:#x} in {[hex(t) for t in took]}")
check("P3 (B3): the atom's child reads its own bytes", reads(k, x) == OWN, reads(k, x))
k.f("retire_hold_end", root)
check("P3 (B3): the swap that replaces the version releases it: nothing held, the next adoption takes the region",
      kd._tier_stats(k)["held"] == 0 and W["adopt"](9) == P, kd._tier_stats(k))

# ---- P3b: a vector root, the page value its element
W, k, x, P = world()
if "vec_create" in k.ex and "vec_conj_off" in k.ex:
    vec = k.f("vec_conj_off", k.f("vec_create"), x)
    holder = k.f("alloc_block", 6)
    k.f("retire_hold_begin", holder | 1, 0, vec)
    check("P3b: a vector root's element in an adopted page is held through the vector", k.f("eve_region_held", P) >= 1, k.f("eve_region_held", P))
    k.f("retire_hold_end", vec)
    check("P3b: released with the vector: nothing held", kd._tier_stats(k)["held"] == 0, kd._tier_stats(k))
else:
    print("INFO P3b: no vector constructor export on this kernel; the map shape stands for it", flush=True)

# ---- P3c: two roots share the child; the child stays held until the last root releases
W, k, x, P = world()
r1 = k.f("hm_assoc_off", k.f("hm_create"), k.box(7), x)
r2 = k.f("hm_assoc_off", k.f("hm_create"), k.box(8), x)
ha, hb = k.f("alloc_block", 6), k.f("alloc_block", 6)
k.f("retire_hold_begin", ha | 1, 0, r1); k.f("retire_hold_begin", hb | 1, 0, r2)
check("P3c: two stored roots share one adopted-page child: held", k.f("eve_region_held", P) >= 1, k.f("eve_region_held", P))
k.f("retire_hold_end", r1)
check("P3c: the first root's release leaves it held (the second root still reaches it)", k.f("eve_region_held", P) >= 1, k.f("eve_region_held", P))
took = evict_and_adopt(W, k, P)
check("P3c: ... and it survives the eviction and the adoptions", P not in took and reads(k, x) == OWN, (f"{P:#x}", reads(k, x)))
k.f("retire_hold_end", r2)
check("P3c: the second root's release gives it back: nothing held", kd._tier_stats(k)["held"] == 0, kd._tier_stats(k))

# ---- P3d: a release of a value never held
W, k, x, P = world()
r1 = k.f("hm_assoc_off", k.f("hm_create"), k.box(7), x)
r_unheld = k.f("hm_assoc_off", k.f("hm_create"), k.box(9), x)
ha = k.f("alloc_block", 6); k.f("retire_hold_begin", ha | 1, 0, r1)
before = k.f("eve_region_held", P)
k.f("retire_hold_end", r_unheld)
check("P3d: releasing a root the ledger never held takes no hold of another root (count unchanged)", k.f("eve_region_held", P) == before, (before, k.f("eve_region_held", P)))
# ---- P3e: a value stored just AFTER its page was evicted (the form read x, the policy's tick evicted its page, then the swap stores it):
# the region still carries the page and is not yet reused, so the store must hold it — round 3's ledger resolves an evicted page's
# slot (eve_slot_resolve_held); the retire scan's resolver reads it as no target
W, k, x, P = world()
root = k.f("hm_assoc_off", k.f("hm_create"), k.box(7), x)           # the slot names x's page by CID: built while it is resident
k.f("eve_region_release", P)                                        # the tick evicts it (header EVCT, bytes intact, region on the free list)
for _ in range(4): k.f("retire_epoch_inc")
holder = k.f("alloc_block", 6)
k.f("retire_hold_begin", holder | 1, 0, root)                       # (swap! a assoc k x), after the eviction
check("P3e: a store made after its child's page was evicted holds the child's (still intact) region", k.f("eve_region_held", P) >= 1, k.f("eve_region_held", P))
took = [W["adopt"](i) for i in range(3, 9)]
check("P3e: the adoptions that follow do not reuse it and the child reads its own bytes", P not in took and reads(k, x) == OWN, (f"{P:#x}", reads(k, x)))
k.f("retire_hold_end", root)
check("P3e: the replacing swap releases it", kd._tier_stats(k)["held"] == 0, kd._tier_stats(k))

# ---- N7 / MF-3 (round 4; the round-2b audit's N7, the round-3 audit's MF-3 with probe_n7.py): rt-hold-reset against a persisted ledger.
# A run's start (program_runtime.vs pm_hold_reset: kernel eve_hold_reset, THEN retire_hold_rebuild) zeroes EVERY region hold count (the dead
# holders' unit lists) and re-takes, from the ledger's own live entries, the region counts it took for values an atom stores — the ledger
# is in the slab image (its own region) and is not reset. Round 3 only reset: run 2's ledger still counted the stored value's block while its
# region's hold was gone (1, 0), and the replacing swap's ledger release then STOLE a let's hold of the same value (held(P) 0 while the let
# holds x: the page reused under a live binding).
def run2(kern, with_rebuild=True):
    W, k, x, P = world()
    root = k.f("hm_assoc_off", k.f("hm_create"), k.box(7), x)
    holder = k.f("alloc_block", 6)
    k.f("retire_hold_begin", holder | 1, 0, root)
    kn = kd.Kern(kern, engine=k.engine, mem=k.mem, module=k.module)    # the next run on the slab image: a new instance, the same memory
    return W, k, kn, x, P, root
W, k, kn, x, P, root = run2(KERN)
before = (kn.f("retire_ledger_count", root), kn.f("eve_region_held", P))
check("N7: run 2 on the persisted image sees the ledger's count of the root AND the region hold (1, 1)", before == (1, 1), before)
kn.f("eve_hold_reset")
check("N7: eve_hold_reset alone zeroes the region counts (the ledger is untouched) — the state the rebuild starts from", (kn.f("retire_ledger_count", root), kn.f("eve_region_held", P)) == (1, 0), (kn.f("retire_ledger_count", root), kn.f("eve_region_held", P)))
have = "retire_hold_rebuild" in kn.ex
check("MF-3: the kernel exports retire_hold_rebuild (called by pm_hold_reset right after eve_hold_reset; eve.vs cannot call it: retire imports eve)", have, "")
if have:
    n = kn.f("retire_hold_rebuild")
    check("MF-3: the rebuild re-takes one region hold per live ledger entry of an adopted page: answers 1 (the child's entry), held(P) == 1, the ledger count untouched",
          n == 1 and kn.f("eve_region_held", P) == 1 and kn.f("retire_ledger_count", root) == 1, (n, kn.f("eve_region_held", P), kn.f("retire_ledger_count", root)))
kn.f("eve_region_bind", x)                                          # a let in run 2 binds x (r.h)
check("MF-3: run 2's let binds x: two holds (the ledger's, rebuilt, and the let's)", kn.f("eve_region_held", P) == 2, kn.f("eve_region_held", P))
kn.f("retire_hold_end", root)                                       # the replacing swap releases the stored version (ledger -> 0)
check("MF-3 (the STEAL, probe_n7.py): the replacing swap's release takes the ledger's hold only — the let still holds x (held(P) == 1, round 3: 0)",
      kn.f("eve_region_held", P) == 1, kn.f("eve_region_held", P))
took = [W["adopt"](i) for i in range(3, 9)]
kn.f("eve_region_release", P)
for _ in range(4): kn.f("retire_epoch_inc")
took += [W["adopt"](i) for i in range(9, 12)]
check("MF-3: the adoptions of a later form do not reuse the let-held region; x reads its own bytes", P not in took and reads(kn, x) == OWN, (f"{P:#x}", reads(kn, x)))
kn.f("eve_region_unbind", x)
check("MF-3: the let's exit leaves nothing held", kd._tier_stats(kn)["held"] == 0, kd._tier_stats(kn))
# a shared child: two stored roots reach it; the ledger has ONE entry for it (count 2), so the rebuild takes ONE region hold and the first
# release leaves it held
W, k, kn, x, P, root = run2(KERN)
r2 = k.f("hm_assoc_off", k.f("hm_create"), k.box(8), x)
k.f("retire_hold_begin", k.f("alloc_block", 6) | 1, 0, r2)
kn.f("eve_hold_reset")
if have:
    kn.f("retire_hold_rebuild")
    check("MF-3: a child shared by two stored roots is one ledger entry: one region hold after the rebuild", kn.f("eve_region_held", P) == 1, kn.f("eve_region_held", P))
    kn.f("retire_hold_end", root)
    check("MF-3: the first root's release leaves it held; the second gives it back", kn.f("eve_region_held", P) == 1, kn.f("eve_region_held", P))
    kn.f("retire_hold_end", r2)
    check("MF-3: ... nothing held after the second", kd._tier_stats(kn)["held"] == 0, kd._tier_stats(kn))
# no ledger yet (a fresh image): the rebuild is a no-op that answers 0 and does not make one
W, k, x, P = world()
if have:
    check("MF-3: with no ledger the rebuild answers 0 and holds nothing", k.f("retire_hold_rebuild") == 0 and kd._tier_stats(k)["held"] == 0, kd._tier_stats(k))
print("PROBE-CHILD:", "PASS" if kd.ok_all else "FAIL")
sys.exit(0 if kd.ok_all else 1)
