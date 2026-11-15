#!/usr/bin/env python3
"""L14 unit 7 round 2, the unit-7 audit's M1 — PORT-DIRECT (tooling, not product code): the real program-runtime guards.

kernel.wasm + runtime.wasm + ONE program-runtime module (assembled from a program-runtime.wat: the DSL mirror
dsl-port-gate checks IDENTICAL) on one shared memory, linked as post-string-nth's port_direct_ix.py links them; every
import nothing here serves (bake.* vars.* WASI) is a stub that raises. The working-set POLICY is a Python host function:
the policy cell (PR_TIER_POLICY_OFF 164) holds a marker the closures.clo-is import answers 1 for, and closures.clo-invoke0
runs the policy — so program_runtime.vs's own pm_tick calls it from inside a real guard (leg:r.g -> pg_rt_get).

Run 2 holds adopted pages (the CID-to-region table exists: PAGE_TABLE_ROOT_OFF 148 != 0). The row `leg:r.g` reads a map;
its tick fires (PR_TIER_TICK_OFF 168 = 0); the policy releases three adopted pages (kernel eve_region_release: each
eviction advances the epoch), advances the epoch twice more, and asks the kernel's gate (eve_region_reusable) about the
FIRST eviction's stamp — what the next adoption in the same row would ask (claim_region_reuse: min_safe - stamp >= 2).
  the guard's pin (this round's program_runtime.vs pm_enter): NOT reusable inside the row; reusable once the row returned.
  the d50c9ae guard (no pin; pass its program-runtime.wat as the control): reusable inside the row — the M1 defect: an
  adoption later in that row could take the region one of the row's arguments points into.
The kernel-direct half (kernel_direct_cid.py u7r2) shows that a pinned row's adoption then lands elsewhere and its argument
reads its own bytes, and that without the pin it reads another page's.

Round 3 (the round-2 audit's N-F): `--epoch-wrap` runs the same row with the epoch counter PAST 2^31 (RETIRE_EPOCH_OFF 464 =
0x80000010, the sweep floor just behind it): retire.vs's epoch is an i32 that wraps, so such an epoch reads negative, and a
guard that kept "pin held" as g >= 0 took it for "no pin" — the row ran unpinned and the policy's first eviction was already
reusable inside the row. Fixed at the producer by L04 (dfe4fd22f): retire_begin_read answers a pin TOKEN, the epoch mod 2^31
(the same ring slot: RETIRE_RING_MASK is 2^18 - 1), never negative while pinned; the guard keeps it unchanged.

L04 MF1 (the ruling of 2026-10-13 late evening ET; the coordinator's decision of 2026-10-14): `--hold` runs the REAL
guard over a value in an ADOPTED page — a map this slab built whose value is a block in adopted page P (the raw offset a
compiled form keeps in a local). Round 2b (ruling A of 2026-10-14 12:50 AM ET): the guard's pm_leave holds NOTHING (a row's
answer is not the form's data); the compiled form takes the hold where it BINDS the value — the emitter's r.h after the let /
loop local's local.set, the program-runtime leg `leg:r.h` (pg_hold_bind: kernel eve_region_bind) — and gives it back with r.l
(`leg:r.l`, pg_hold_release: eve_region_unbind). `--hold` asserts: the row held nothing; after r.h P's region is held
(kernel eve_region_held), the policy may still evict P but the next adoption does not take it; r.l (or, for what the unwinding
missed, the unit rows prog:vs.core/rt-unit-begin / rt-unit-end) release it: the adoption after takes P.
`--scan` (proofs (a), (b), (d) on the REAL guard, 140 pages under a 64-page policy, one unit): (a) a scan whose values are
dropped holds nothing — claimed within 64 + 4 and the free list reuses; (b) a value bound before the scan keeps its bytes
across the scan and its page's eviction; (d) a loop with a bound page value per iteration (r.h the new value, r.l the old one
at the recur) stays within 64 + 4 and reuses. Red on the round-2 port (pm_leave held every answer: +144 claimed, 0 reuses; no
leg:r.h), green with this one.

`--units` (M1): the rows the units are built from — form-end (rt-unit-end 0), task-run! / serve (rt-unit-begin / rt-unit-end,
the end after a throw), -window-ready (rt-region-held?), THE LINK's run-begin (rt-hold-reset, M3), the tier receipts
(rt-kstat-tier words 10-12) — executed on the real port.

usage: port_direct_pin.py <kernel.wasm> <runtime.wasm> <program-runtime.wasm> [--expect-defect] [--epoch-wrap] [--hold] [--scan] [--units]"""
import base64, ctypes, importlib.util, os, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("kdc", os.path.join(HERE, "kernel_direct_cid.py"))
kdc = importlib.util.module_from_spec(spec); spec.loader.exec_module(kdc)


def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

kpath, rpath, ppath = sys.argv[1:4]
expect_defect = "--expect-defect" in sys.argv
epoch_wrap = "--epoch-wrap" in sys.argv
c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
eng = w.Engine(c); store = w.Store(eng)
mem = w.SharedMemory(eng, w.MemoryType(w.Limits(4096, 32768), shared=True))
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def ld(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0]
def st(o, v): ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0] = v
def put(o, b): ctypes.memmove(base() + o, b, len(b))

ok_all = True
def check(name, cond, detail=""):
    global ok_all
    print(("PASS " if cond else "FAIL ") + name + (("  [" + str(detail) + "]") if detail != "" else ""), flush=True)
    if not cond: ok_all = False

POLICY = None
seen = {}
def clo_is(f): return 1 if POLICY is not None and f == POLICY else 0
def policy():
    """the working-set policy, run by program_runtime.vs pm_tick from inside the row"""
    live = sorted(adopted(), key=lambda e: e[1])
    stamps = [K["eve_region_release"](store, b) for b, _ in live[:3]]
    K["retire_epoch_inc"](store); K["retire_epoch_inc"](store)
    seen["stamps"] = stamps
    seen["reusable_in_row"] = K["eve_region_reusable"](store, stamps[0])
    seen["ran"] = True
    return 0
def clo_invoke0(f):
    return policy() if f == POLICY else 0

def inst(path, provided):
    m = w.Module.from_file(eng, path)
    args = []
    for im in m.imports:
        key = (im.module, im.name)
        if im.module == "env" and im.name == "memory": args.append(mem); continue
        if im.module == "closures" and im.name == "clo-is": args.append(w.Func(store, im.type, clo_is)); continue
        if im.module == "closures" and im.name == "clo-invoke0": args.append(w.Func(store, im.type, clo_invoke0)); continue
        if im.name in provided: args.append(provided[im.name]); continue
        def mk(name):
            def f(*a): raise RuntimeError("stub reached: %s.%s" % name)
            return f
        args.append(w.Func(store, im.type, mk(key)))
    i = w.Instance(store, m, args)
    return {e.name: i.exports(store)[e.name] for e in m.exports}

K = inst(kpath, {})
for i in range(32): ctypes.cast(base() + 592 + i, ctypes.POINTER(ctypes.c_uint8))[0] = os.urandom(1)[0]
if "alloc_set_current_thread_id" in K: K["alloc_set_current_thread_id"](store, 1)
R = inst(rpath, K)
prov = dict(K); prov.update(R)
P = inst(ppath, prov)
get_row = P["leg:r.g"]

def adopted():
    o = K["alloc_block"](store, 14)
    n = K["eve_page_adopted"](store, o, 1279)
    r = [(ld(o + 8 * i), ld(o + 8 * i + 4)) for i in range(min(n, 1279))]
    K["free_block_off"](store, o)
    return r
def box(v):
    b = K["alloc_block"](store, 3); K["eve_int32_cid"](store, b); st(b + 16, v); return b

# run 1 (its own kernel and memory): 8 pages; run 2 (this memory) adopts them -> the CID-to-region table exists
a, pages = kdc.run1_pages(kpath, 8)
t0 = K["claim_region"](store); K["claim_region"](store)
want = K["alloc_block"](store, 2)
for i in range(8):
    tx = base64.b64encode(kdc.mem(a, pages[i][1], kdc.REGION)); put(t0, tx); put(want, pages[i][0][:16])
    assert K["eve_page_adopt_b64"](store, t0, len(tx), want) > 0, i
check("PD setup: 8 pages adopted, the slab has a CID-to-region table (cell 148)", ld(148) != 0 and len(adopted()) == 8,
      f"148={ld(148):#x}, {len(adopted())} adopted")
# the row's argument: a map this slab built
m = K["hm_create"](store)
for i in range(20): m = K["hm_assoc_off"](store, m, box(1000 + i), box(7 * i))
POLICY = K["alloc_block"](store, 2)
if epoch_wrap:
    st(464, 0x80000010 - (1 << 32)); st(468, 0x80000008 - (1 << 32))   # RETIRE_EPOCH_OFF, RETIRE_LAST_SWEPT_OFF (header-map.vs)
st(164, POLICY)          # PR_TIER_POLICY_OFF: the installed policy
st(168, 0)               # PR_TIER_TICK_OFF: this entry's tick runs it
r = get_row(store, m, box(1005))
check("PD the row's tick ran the policy from inside the guard (pm_tick -> closures.clo-invoke0)", seen.get("ran") is True)
check("PD the row answers its value (7 * 5)", r > 0 and ld(r + 16) == 35, r)
after = K["eve_region_reusable"](store, seen["stamps"][0]) if seen.get("stamps") else -1
print(f"  port-direct receipt: stamps {seen.get('stamps')}; first eviction reusable inside the row {seen.get('reusable_in_row')}, after it {after}")
if expect_defect:
    check("PD control (the d50c9ae guard, no pin): inside the row the policy's first eviction is ALREADY reusable — an adoption "
          "later in the row could take that region (the M1 defect)", seen.get("reusable_in_row") == 1, seen.get("reusable_in_row"))
else:
    check("PD M1%s: the guard pins the row's epoch — inside the row no region the policy evicts is reusable (2 epochs past its "
          "stamp)" % (" / N-F, the epoch past 2^31 (%#x)" % (ld(464) & 0xffffffff) if epoch_wrap else ""), seen.get("reusable_in_row") == 0,
          seen.get("reusable_in_row"))
    check("PD M1: the row released its pin on the way out — the region is reusable after the row", after == 1, after)
st(164, 0)
if "--hold" in sys.argv:
    # X: run 1's marked block (+16 its page index, +20 0x5eed0000 + index) in an adopted page P of this run — the page is decoded
    # whole into its region, so the block's offset inside the region is run 1's
    xi = None
    for idx in range(len(pages)):
        reg1 = pages[idx][1]
        for off in range(64, kdc.REGION, 16):
            if a.ld(reg1 + off + 16) == idx and a.ld(reg1 + off + 20) == 0x5eed0000 + idx:
                xi = (idx, off); break
        if xi: break
    want_cid = bytes(pages[xi[0]][0][:16]) if xi else b""
    Ph = None
    for b_, _ in adopted():
        if bytes(ctypes.string_at(base() + b_ + 4, 16)) == want_cid: Ph = b_; break
    if Ph is None:   # the page holding X was among the three the row's policy evicted: take the first resident one's
        for idx in range(len(pages)):
            for b_, _ in adopted():
                if bytes(ctypes.string_at(base() + b_ + 4, 16)) == bytes(pages[idx][0][:16]):
                    reg1 = pages[idx][1]
                    for off in range(64, kdc.REGION, 16):
                        if a.ld(reg1 + off + 16) == idx and a.ld(reg1 + off + 20) == 0x5eed0000 + idx:
                            xi = (idx, off); Ph = b_; break
                if Ph: break
            if Ph: break
    X = Ph + xi[1]
    OWNX = (xi[0], 0x5eed0000 + xi[0])
    check("PD HOLD setup: X, a block in adopted page P, reads its own bytes", (ld(X + 16), ld(X + 20)) == OWNX, (ld(X + 16), ld(X + 20)))
    # fresh pages to adopt (another run 1: its own salt, so its CIDs are new here); the free list drained first, so the only
    # region the gate can hand out next is the one this leg evicts
    a2, extra = kdc.run1_pages(kpath, 6)
    def adopt_extra(i):
        tx = base64.b64encode(kdc.mem(a2, extra[i][1], kdc.REGION)); put(t0, tx); put(want, extra[i][0][:16])
        return K["eve_page_adopt_b64"](store, t0, len(tx), want)
    for _ in range(4): K["retire_epoch_inc"](store)
    for i in range(3): assert adopt_extra(i) > 0
    hm = K["hm_create"](store)
    hm = K["hm_assoc_off"](store, hm, box(77), X)
    if "prog:vs.core/rt-unit-begin" not in P or "eve_region_held" not in K:
        check("PD HOLD: the port has the unit rows (rt-unit-begin / rt-unit-end) and the kernel eve_region_held", False)
    else:
        mark = P["prog:vs.core/rt-unit-begin"](store)
        got = get_row(store, hm, box(77))
        check("PD HOLD: the row answers X (the raw offset the form keeps)", got == X, f"{got:#x} vs {X:#x}")
        check("PD HOLD: the guard's pm_leave holds NOTHING (a row's answer is not the form's data: ruling A of 2026-10-14)",
              K["eve_region_held"](store, Ph) == 0, K["eve_region_held"](store, Ph))
        q2 = None
        if "leg:r.h" not in P or "leg:r.l" not in P:
            check("PD HOLD: the port exports the binding-site legs leg:r.h / leg:r.l", False)
        else:
            check("PD HOLD: leg:r.h (the form's binding of X: the emitter's call after the local.set) passes X through and HOLDS its region",
                  P["leg:r.h"](store, got) == X and K["eve_region_held"](store, Ph) >= 1, K["eve_region_held"](store, Ph))
        stp = K["eve_region_release"](store, Ph)
        for _ in range(4): K["retire_epoch_inc"](store)
        check("PD HOLD: the policy still evicts P (residency is the bound's)", stp != -1 and ld(Ph) == kdc.EVCT, (stp, hex(ld(Ph) & 0xffffffff)))
        q = adopt_extra(3)
        check("PD HOLD: the next adoption, epoch gate clear, does NOT take the held region; X reads its own bytes",
              q > 0 and q != Ph and (ld(X + 16), ld(X + 20)) == OWNX, f"{q:#x} vs P {Ph:#x}, X {(ld(X + 16), ld(X + 20))}")
        if "leg:r.l" in P:
            check("PD HOLD: leg:r.l (the scope's end) passes the scope's value through and gives X's hold back",
                  P["leg:r.l"](store, 12345, got) == 12345 and K["eve_region_held"](store, Ph) == 0, K["eve_region_held"](store, Ph))
            q2 = adopt_extra(4)
            check("PD HOLD: after r.l the region is claimable again: the next adoption takes P", q2 == Ph, f"{q2:#x} vs P {Ph:#x}")
            # what the unwinding missed: a binding never released (a throw out of the let) is released by the unit's end
            P["leg:r.h"](store, q2 + 128)    # a value in the region the last adoption took
            check("PD HOLD: a binding no r.l gave back (the unwinding skipped it) holds its region until the unit's end",
                  K["eve_region_held"](store, q2) >= 1, K["eve_region_held"](store, q2))
        P["prog:vs.core/rt-unit-end"](store, mark)
        check("PD HOLD: rt-unit-end releases what the unwinding missed (nothing held)", K["eve_region_held"](store, Ph) == 0
              and (q2 is None or K["eve_region_held"](store, q2) == 0), K["eve_region_held"](store, Ph))
if "--scan" in sys.argv:
    N = 140
    aN, pagesN = kdc.run1_pages(kpath, N)
    def adoptN(i):
        tx = base64.b64encode(kdc.mem(aN, pagesN[i][1], kdc.REGION)); put(t0, tx); put(want, pagesN[i][0][:16])
        return K["eve_page_adopt_b64"](store, t0, len(tx), want)
    def xin(i, q):   # run 1's marked block of page i, in the region q this run adopted it into
        reg1 = pagesN[i][1]
        for off in range(64, kdc.REGION, 16):
            if aN.ld(reg1 + off + 16) == i and aN.ld(reg1 + off + 20) == 0x5eed0000 + i: return q + off
        return None
    def tier():
        o = K["alloc_block"](store, 4); K["eve_region_stats"](store, o)
        r = [ld(o + 4 * i) for i in range(13)]; K["free_block_off"](store, o)
        return dict(reuses=r[6], claimed=r[8], held=r[10], taken=r[11])
    def scan(mode):
        # a fresh stretch of the slab: drain nothing — only the DELTAS of claimed / reuses are asserted
        res = []; xs = []; prev = None; own_ok = True; s0 = tier()
        for i in range(N):
            q = adoptN(i); assert q > 0, (i, q)
            res.append(q); X = xin(i, q); xs.append(X)
            hmx = K["hm_create"](store); hmx = K["hm_assoc_off"](store, hmx, box(77), X)
            got = get_row(store, hmx, box(77))           # the REAL guard answers X (pm_enter .. pm_leave: unpin, no hold)
            assert got == X, (hex(got), hex(X))
            if mode == "loop":
                P["leg:r.l"](store, P["leg:r.h"](store, got), prev if prev is not None else 0)   # recur: hold new, release old
                prev = got
                own_ok = own_ok and (ld(X + 16), ld(X + 20)) == (i, 0x5eed0000 + i)
            elif mode == "keep0" and i == 0:
                P["leg:r.h"](store, got)
            while len(res) > 64:                          # the policy: the oldest past 64 resident is evicted
                K["eve_region_release"](store, res.pop(0))
                for _ in range(3): K["retire_epoch_inc"](store)
        return s0, tier(), xs, own_ok
    m0 = P["prog:vs.core/rt-unit-begin"](store)
    sa0, sa1, _, _ = scan(None)
    check("PD SCAN (a): the real guard over a 140-page scan under a 64-page policy, values dropped: claimed within 64 + 4 AND the free "
          "list reuses — pm_leave holds no answer", sa1["claimed"] - sa0["claimed"] <= 64 + 4 and sa1["reuses"] - sa0["reuses"] > 0 and sa1["held"] == 0,
          f"claimed +{sa1['claimed'] - sa0['claimed']}, reuses +{sa1['reuses'] - sa0['reuses']}, held {sa1['held']}")
    P["prog:vs.core/rt-unit-end"](store, m0)
    if "leg:r.h" in P and "leg:r.l" in P:
        # fresh pages for (b) and (d): another run 1, its own CIDs
        aN, pagesN = kdc.run1_pages(kpath, N)
        sb0, sb1, xsb, _ = scan("keep0")
        reg = (xsb[0] & ~0xFFFFF) if False else None
        check("PD SCAN (b): X_0, bound (leg:r.h) before the scan, keeps its bytes across the scan and the eviction of its page",
              (ld(xsb[0] + 16), ld(xsb[0] + 20)) == (0, 0x5eed0000) and sb1["held"] >= 1 and sb1["claimed"] - sb0["claimed"] <= 64 + 4 + 1,
              f"{(ld(xsb[0] + 16), ld(xsb[0] + 20))}, claimed +{sb1['claimed'] - sb0['claimed']}, held {sb1['held']}")
        P["leg:r.l"](store, 0, xsb[0])
        aN, pagesN = kdc.run1_pages(kpath, N)
        sd0, sd1, xsd, own = scan("loop")
        check("PD SCAN (d): a loop with a bound page value per iteration (r.h new, r.l old at the recur) stays within 64 + 4 claimed AND reuses; "
              "every iteration's value reads its own bytes", sd1["claimed"] - sd0["claimed"] <= 64 + 4 and sd1["reuses"] - sd0["reuses"] > 0 and own,
              f"claimed +{sd1['claimed'] - sd0['claimed']}, reuses +{sd1['reuses'] - sd0['reuses']}, own {own}")
        P["leg:r.l"](store, 0, xsd[-1])   # the loop's exit
        check("PD SCAN (d): the loop's exit gives the last binding back: nothing held", tier()["held"] == 0, tier())
    else:
        check("PD SCAN (b)(d): the port exports the binding-site legs leg:r.h / leg:r.l", False)
if "--units" in sys.argv:
    # M1 (the L04-mf1 audit): the program rows the units are built from, EXECUTED on the real port — form-end (core.vs
    # prog--vs--form-end--0 is (rt-unit-end 0), called by THE LINK after each top-level form), task-run! and vs.http.server/serve
    # (rt-unit-begin ... rt-unit-end mark, the end in a finally), vs.tier -window-ready (rt-region-held?), THE LINK's run-begin
    # (prog--vs--run-begin--0 is (rt-hold-reset)), the tier receipts (rt-kstat-tier words 10-12 -> vs.tier/kstat-tier). The .vs
    # bodies of those callers are one or two calls of these rows; they run under a builder carrying them (the next chain's gen-1).
    for nm in ("prog:vs.core/rt-unit-begin", "prog:vs.core/rt-unit-end", "prog:vs.core/rt-region-held?", "prog:vs.core/rt-hold-reset",
               "prog:vs.core/rt-kstat-tier", "leg:r.h", "leg:r.l"):
        if nm not in P:
            check(f"PD UNITS: the port exports {nm}", False); break
    else:
        aU, pgU = kdc.run1_pages(kpath, 6)
        def adoptU(i):
            tx = base64.b64encode(kdc.mem(aU, pgU[i][1], kdc.REGION)); put(t0, tx); put(want, pgU[i][0][:16])
            return K["eve_page_adopt_b64"](store, t0, len(tx), want)
        rg = [adoptU(i) for i in range(4)]            # four adopted regions: a value in each is q + 128
        v = [q + 128 for q in rg]
        held = lambda i: K["eve_region_held"](store, rg[i])
        isheld = lambda i: P["prog:vs.core/rt-region-held?"](store, box(rg[i]))
        # form-end: the form binds A (r.h), the form ends: THE LINK's call is (rt-unit-end 0)
        P["leg:r.h"](store, v[0])
        check("PD UNITS form-end: the form's binding holds its region, rt-region-held? says so (a different answer from an unheld region's)",
              held(0) == 1 and isheld(0) != isheld(1), (held(0), isheld(0), isheld(1)))
        P["prog:vs.core/rt-unit-end"](store, box(0))
        check("PD UNITS form-end: (rt-unit-end 0) — THE LINK's form-end — releases it; rt-region-held? now answers as for an unheld region",
              held(0) == 0 and isheld(0) == isheld(1), (held(0), isheld(0), isheld(1)))
        # task-run!: a task nested in the form releases only its own; a throw (no r.l) is released by the task's end
        P["leg:r.h"](store, v[1])                                           # the form's own binding
        m = P["prog:vs.core/rt-unit-begin"](store)                          # task-run! / serve: (let [m (rt-unit-begin)] ...)
        P["leg:r.h"](store, v[2]); P["leg:r.h"](store, v[3])                # the task's bindings (one never given back: a throw out of its let)
        P["leg:r.l"](store, 0, v[2])
        check("PD UNITS task-run!: inside the task the form's binding and the task's unreleased one are held, the released one is not",
              (held(1), held(2), held(3)) == (1, 0, 1), (held(1), held(2), held(3)))
        P["prog:vs.core/rt-unit-end"](store, m)                              # (finally (rt-unit-end m))
        check("PD UNITS task-run! / serve: the unit's end releases the task's own (the throw's) and only that: the form's stays held",
              (held(1), held(3)) == (1, 0), (held(1), held(3)))
        P["prog:vs.core/rt-unit-end"](store, box(0))
        check("PD UNITS: the form's end releases the rest", held(1) == 0, held(1))
        # -window-ready: a held slot is refused (rt-region-held?) whatever the epoch gate says
        P["leg:r.h"](store, v[0])
        stampW = K["eve_region_release"](store, rg[0])
        for _ in range(4): K["retire_epoch_inc"](store)
        check("PD UNITS -window-ready: the epoch gate alone would let the slot be remapped (rt-region-reusable?), the hold says not ready",
              K["eve_region_reusable"](store, stampW) == 1 and isheld(0) != isheld(1) and held(0) == 1, (stampW, held(0)))
        P["prog:vs.core/rt-unit-end"](store, box(0))
        check("PD UNITS -window-ready: after the unit's end the slot is ready", held(0) == 0 and isheld(0) == isheld(1), held(0))
        # the tier receipts: words 10 (regions held now) 11 (holds taken) 12 (holds released) of rt-kstat-tier
        def kst():
            blk = P["prog:vs.core/rt-kstat-tier"](store)
            r = (ld(blk + 40), ld(blk + 44), ld(blk + 48)); K["free_block_off"](store, blk); return r
        k0 = kst(); P["leg:r.h"](store, v[2]); k1 = kst(); P["leg:r.l"](store, 0, v[2]); k2 = kst()
        check("PD UNITS kstat: rt-kstat-tier words 10-12 move with a binding (held +1, taken +1; then held back, released +1)",
              (k1[0] - k0[0], k1[1] - k0[1], k2[0] - k0[0], k2[2] - k0[2]) == (1, 1, 0, 1), (k0, k1, k2))
        # M3: a run's start — THE LINK's run-begin hook is (rt-hold-reset); a persisted slab's stale count is cleared
        P["leg:r.h"](store, v[3])
        check("PD UNITS M3: a stale hold (a holder that died with the previous run) is counted", held(3) == 1, held(3))
        P["prog:vs.core/rt-hold-reset"](store)
        check("PD UNITS M3: (rt-hold-reset) — THE LINK's run-begin — clears every count and counter", held(3) == 0 and kst() == (0, 0, 0), (held(3), kst()))
if "--cost" in sys.argv:
    # what a binding costs through the REAL legs: a tiny module whose loop calls leg:r.h and leg:r.l from inside wasm (no Python
    # between the calls), over a value outside every adopted page (nearly every let: the leg's prefilter answers) and over one in an
    # adopted page (a hold taken and given back); the baseline is a plain exported kernel call (retire_epoch_current)
    import time
    n = 3_000_000
    WATC = """(module
      (import "p" "h" (func $h (param i32) (result i32)))
      (import "p" "l" (func $l (param i32 i32) (result i32)))
      (import "p" "u" (func $u (result i32)))
      (func (export "pairs") (param $n i32) (param $x i32)
        (loop $k (drop (call $l (call $h (local.get $x)) (local.get $x))) (local.set $n (i32.sub (local.get $n) (i32.const 1))) (br_if $k (local.get $n))))
      (func (export "noop") (param $n i32) (param $x i32)
        (loop $k (drop (call $u)) (drop (call $u)) (local.set $n (i32.sub (local.get $n) (i32.const 1))) (br_if $k (local.get $n)))))"""
    mc = w.Module(eng, w.wat2wasm(WATC))
    xc = w.Instance(store, mc, [P["leg:r.h"], P["leg:r.l"], K["retire_epoch_current"]]).exports(store)
    adopted_x = ([b_ for b_, _ in adopted()] or [0])[0] + 128
    own = box(7)
    best = {}
    for name, x in (("noop", own), ("miss", own), ("hit", adopted_x)) * 3:
        t0 = time.perf_counter(); xc["noop" if name == "noop" else "pairs"](store, n, x); dt = time.perf_counter() - t0
        best[name] = min(best.get(name, dt), dt)
    print(f"PORT-COST: {n:,} iterations, best of 3: a plain exported kernel call (retire_epoch_current) {best['noop'] / (2 * n) * 1e9:.1f} ns; r.h + r.l over a value outside any "
          f"adopted page (the common let) {best['miss'] / n * 1e9:.1f} ns per binding (hold + release); over a value in an adopted page "
          f"{best['hit'] / n * 1e9:.1f} ns per binding (single thread, uncontended)")
print("PORT-DIRECT-PIN:", "PASS" if ok_all else "FAIL")
sys.exit(0 if ok_all else 1)
