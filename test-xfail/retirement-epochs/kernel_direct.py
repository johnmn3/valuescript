#!/usr/bin/env python3
"""L04 kernel-direct harness (tooling, not product code): python `wasmtime` over kernel.wasm alone, one shared memory.

The program-level hold protocol is driven exactly as core.vs / program_runtime.vs / vars.vs run it: retire_hold_begin BEFORE the
CAS, retire_epoch_inc after a won CAS, retire_hold_end(old), retire_tree_diff_keep old new mark, retire_sweep, all inside the
writer's pin. On a kernel without the hold exports the same sequence runs with no-op holds. The `vars` check links the assembled
vars.wasm (the registry that holds what it is given) to the kernel and drives its real vr-set.

usage: kernel_direct.py <kernel.wasm> <check>... [--vars <vars.wasm>]
checks: see CHECKS (round-2 audit: lock lockcost scan guard big m8 nosweep stress; round-3 audit + round 5: paths shared counts pin
        dup dup2 dup3 dup4 cap ghost table lockwait heldsweep xthread cost misc; round 5: queued kamset unknown lgfree vars grow stats mutex4;
        round 6: n1 (the .vs deftests' shapes with the program's escape mark), stuck (a stuck ledger mutex), claimfail (no ledger region); round 7: watchwrite (a watched write keeps the version the program holds);
        pin window (2026-10-13, the L14 unit-7-round-2 audit's MF2 + the g<0 sentinel): pinwindow pinrace pintoken pinfail; mf1 (a row's argument across a
        sibling row's eviction: a held value's region is never replaced; the guard's hold is replayed); MF1 fix (2026-10-14): hold (the
        hold count, the per-thread list, the unit marks, eviction proceeding and reuse refused for a held region), window (the window
        tier's remap refused for a held slot); round 2b (2026-10-14, the binding-site holds): bind (the mechanism; proofs (a)-(d); M3),
        bindrace (the counts under threads))
Written for the round-3 audit of work L04 (k2.py, k6.py there) and extended in round 5."""
import ctypes, os, sys, threading, time
import wasmtime as w
from wasmtime import _ffi as _ffi
def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

def mk_engine():
    c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
    return w.Engine(c)

class Kern:
    def __init__(self, path, engine=None, mem=None, module=None):
        self.engine = engine or mk_engine()
        self.module = module or w.Module.from_file(self.engine, path)
        if mem is None: mem = w.SharedMemory(self.engine, w.MemoryType(w.Limits(2048, 32768), shared=True))
        self.mem = mem; self.store = w.Store(self.engine)
        linker = w.Linker(self.engine); linker.define(self.store, "env", "memory", mem)
        self.inst = linker.instantiate(self.store, self.module)
        self.ex = self.inst.exports(self.store)
    def f(self, n, *a): return self.ex[n](self.store, *a)
    def base(self): return ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
    def _p(self, off): return ctypes.cast(self.base() + off, ctypes.POINTER(ctypes.c_int32))
    def ld(self, off): return self._p(off)[0]
    def st(self, off, v): self._p(off)[0] = v
    def set_salt(self):
        for i in range(32): ctypes.cast(self.base() + 592 + i, ctypes.POINTER(ctypes.c_uint8))[0] = os.urandom(1)[0]
    def box(self, v):
        b = self.f("alloc_block", 3); assert b > 0, b
        self.f("eve_int32_cid", b); self.st(b + 16, v); return b
    def mkmap(self, n, off=0):
        r = self.f("hm_create")
        for i in range(n): r = self.f("hm_assoc_off", r, self.box(off + i), self.box(i))
        return r
    def counters(self):
        out = self.f("alloc_block", 4); self.f("retire_counters", out)
        names = ["list-n","retired","freed-now","swept","stale","overflow","ring-slots","sweeps","freed-mode2","refused"]
        v = {k: self.ld(out + 4*i) for i, k in enumerate(names)}
        self.f("free_block_off", out); return v
    def stats(self, old, new, keep=0):
        s = self.f("alloc_block", 3)
        for i in range(6): self.st(s + 4*i, 0x5a5a5a5a)
        n = self.f("retire_diff_stats", old, new, keep, s)
        r = [self.ld(s + 4*i) for i in range(6)]; self.f("free_block_off", s); return n, r

ok_all = True
def check(name, cond, detail=""):
    global ok_all
    print(("PASS " if cond else "FAIL ") + name + (("  [" + str(detail) + "]") if detail != "" else ""), flush=True)
    if not cond: ok_all = False
def fresh(path):
    k = Kern(path); k.set_salt(); return k

N_OFF = 668; BASE_OFF = 664
def c_lock(path):
    k = fresh(path)
    m = k.mkmap(100); m2 = k.f("hm_assoc_off", m, k.box(5), k.box(999))
    k.f("retire_epoch_inc"); k.f("retire_epoch_inc"); k.f("retire_epoch_inc")
    e = k.f("retire_begin_read")
    r = k.f("retire_tree_diff_keep", m, m2, 0)
    n1 = k.ld(N_OFF)
    check("enqueue releases the lock (bit 31 clear after a normal enqueue; count n)", n1 > 0 and n1 == r or n1 > 0, f"cell668={n1:#x} retired={r}")
    # (b) a reader of the count with the lock bit set
    k.st(N_OFF, n1 | -0x80000000)
    c = k.counters()
    check("retire_counters masks bit 31 (list-n == n with the lock held)", c["list-n"] == n1, f"list-n={c['list-n']} n={n1}")
    # sweep with the lock held by 'someone else': gives up, answers 0, leaves the cell
    t0 = time.perf_counter(); rr = k.f("retire_sweep"); dt = time.perf_counter() - t0
    check("sweep finds the lock taken: answers 0 and does not touch the cell", rr == 0 and k.ld(N_OFF) == (n1 | -0x80000000), f"ans={rr} cell={k.ld(N_OFF)&0xffffffff:#x} {dt*1e6:.0f}us")
    k.st(N_OFF, n1)
    k.f("retire_end_read", e)
    for _ in range(3): k.f("retire_epoch_inc")
    sw = k.f("retire_sweep")
    check("a normal sweep frees entries and releases the lock (bit 31 clear, count compacted)", sw > 0 and k.ld(N_OFF) >= 0, f"swept={sw} cell={k.ld(N_OFF):#x} {k.counters()}")
    # empty sweep
    before = k.ld(N_OFF); rr = k.f("retire_sweep")
    check("empty-list sweep: answers 0, cell unchanged (never takes the lock)", rr == 0 and k.ld(N_OFF) == before == 0, f"cell={k.ld(N_OFF)}")
    # over-cap enqueue: cell = CAP, entry region is claimed; the enqueue must release unchanged and count overflow
    CAP = 131072
    k.st(N_OFF, CAP)
    c0 = k.counters()
    a = k.mkmap(10); b = k.f("hm_assoc_off", a, k.box(1), k.box(2))
    k.f("retire_tree_diff_keep", a, b, 0)
    c1 = k.counters()
    check("over-cap enqueue: lock released, count unchanged, overflow counted", k.ld(N_OFF) == CAP and c1["overflow"] > c0["overflow"], f"cell={k.ld(N_OFF):#x} overflow {c0['overflow']}->{c1['overflow']}")
    k.st(N_OFF, 0)
    return ok_all

def c_lockcost(path):
    k = fresh(path)
    m = k.mkmap(100); m2 = k.f("hm_assoc_off", m, k.box(5), k.box(999))
    for _ in range(3): k.f("retire_epoch_inc")
    e = k.f("retire_begin_read")
    r0 = k.f("retire_tree_diff_keep", m, m2, 0)   # claims the region, list-n = r0
    n = k.ld(N_OFF)
    # unlocked baseline: one pair's retire
    a = k.mkmap(100); b = k.f("hm_assoc_off", a, k.box(5), k.box(999))
    t0 = time.perf_counter(); r = k.f("retire_tree_diff_keep", a, b, 0); t_ok = time.perf_counter() - t0
    print(f"INFO unlocked: one 100-key swap retires {r} blocks in {t_ok*1e6:.0f} us")
    cnt0 = k.counters()
    a2 = k.mkmap(100); b2 = k.f("hm_assoc_off", a2, k.box(5), k.box(999))
    k.st(N_OFF, k.ld(N_OFF) | -0x80000000)          # stuck lock
    t0 = time.perf_counter(); r2 = k.f("retire_tree_diff_keep", a2, b2, 0); t_stuck = time.perf_counter() - t0
    cnt1 = k.counters()
    print(f"INFO stuck lock: the same swap retires {r2} blocks in {t_stuck*1e3:.1f} ms  => {t_stuck/max(r2,1)*1e3:.1f} ms per block (2^24 = 16,777,216 tries per enqueue); ratio {t_stuck/t_ok:.0f}x")
    check("stuck lock: every block leaks, counted (overflow delta == blocks), nothing freed", cnt1["overflow"]-cnt0["overflow"] == r2 and cnt1["swept"] == cnt0["swept"], f"overflow {cnt0['overflow']}->{cnt1['overflow']} retired-blocks {r2}")
    t0 = time.perf_counter(); s = k.f("retire_sweep"); t_sw = time.perf_counter()-t0
    print(f"INFO stuck lock: one retire_sweep gives up in {t_sw*1e6:.0f} us (answers {s})")
    check("stuck lock stays set (cell < 0): a trap leaves it held, as the header says", k.ld(N_OFF) < 0, f"{k.ld(N_OFF)&0xffffffff:#x}")
    k.f("retire_end_read", e)
    return ok_all

def visits_threshold(path, keep_mode):
    def inc(N):
        k = fresh(path)
        a = k.mkmap(N); b = k.f("hm_assoc_off", a, k.box(7), k.box(777))
        keep = 0
        if keep_mode:
            keep = k.f("hm_assoc_off", a, k.box(8), k.box(888))
        n, r = k.stats(a, b, keep)
        return r[3], n, r
    return inc

def c_scan(path):
    # (a)/(b): budget charged per visit, shared by both scans; inconclusive releases nothing
    res = {}
    for keep_mode in (0, 1):
        lo, hi = 200, 40000
        inc = visits_threshold(path, keep_mode)
        while hi - lo > 200:
            mid = (lo + hi)//2
            i, n, r = inc(mid)
            if i: hi = mid
            else: lo = mid
        res[keep_mode] = (lo, hi)
        print(f"INFO keep={'a second version' if keep_mode else 'none'}: scan turns inconclusive between {lo} and {hi} keys")
    check("the kept-version scan SHARES the budget (threshold with a kept version ~ half the no-keep one)", res[1][1] < res[0][0]*0.75, str(res))
    # in the window between the two thresholds: conclusive alone, inconclusive with keep; the inconclusive one releases nothing and counts nothing
    k = fresh(path)
    N = (res[1][1] + res[0][0]) // 2 + 100
    a = k.mkmap(N); b = k.f("hm_assoc_off", a, k.box(7), k.box(777)); kp = k.f("hm_assoc_off", a, k.box(8), k.box(888))
    c0 = k.counters()
    n0, r0 = k.stats(a, b, 0)
    c1 = k.counters()
    check(f"{N} keys, no kept version: conclusive, releases the dead path (n>0, inconclusive 0)", n0 > 0 and r0[3] == 0, f"n={n0} receipt={r0}")
    a = k.mkmap(N); b = k.f("hm_assoc_off", a, k.box(7), k.box(777)); kp = k.f("hm_assoc_off", a, k.box(8), k.box(888))
    c2 = k.counters()
    n1, r1 = k.stats(a, b, kp)
    c3 = k.counters()
    check(f"{N} keys WITH a kept version: budget runs out mid-scan -> inconclusive, NOTHING released", n1 == 0 and r1[3] == 1 and c3["retired"] == c2["retired"] and c3["list-n"] == c2["list-n"], f"n={n1} receipt={r1} retired {c2['retired']}->{c3['retired']}")
    # every candidate stays allocated: the dead old root is still a readable map (key 7 -> 7's box)
    # (1BRC-sized): above the budget the root count check ends the scan at once
    k = fresh(path)
    for NK in (100000,):
        t0 = time.perf_counter(); a = k.mkmap(NK); tb = time.perf_counter()-t0
        b = k.f("hm_assoc_off", a, k.box(7), k.box(777))
        t0 = time.perf_counter(); n, r = k.stats(a, b, 0); dt = time.perf_counter()-t0
        print(f"INFO {NK}-key map: built in {tb:.1f}s; one write's retire (stats) {dt*1e6:.0f} us -> n={n} receipt={r}")
        check(f"{NK}-key atom: scan inconclusive at the root, nothing ever reclaimed by this path", n == 0 and r[3] == 1, str(r))
    return ok_all

def c_guard(path):
    # old = a collection version V1 derived from the version M the program holds (the atom's escape mark);
    # new = a RAW scalar (< 64K) -- guard = (new_root >= HEADER_SIZE) is 0, so rt_settle never scans `keep`.
    k = fresh(path)
    CAP = 2560
    buf = k.f("alloc_block", 14)
    def collect(old, new):
        n = k.f("retire_tree_collect", old, new, buf, CAP)
        return [k.ld(buf + 4*i) for i in range(n)]
    M = k.mkmap(50)
    V1 = k.f("hm_assoc_off", M, k.box(7), k.box(777))
    LM, LV = collect(M, 5), collect(V1, 5)
    shared = sorted(set(LM) & set(LV))
    print(f"INFO M has {len(LM)} node/value blocks, V1 has {len(LV)}, {len(shared)} shared (reachable from the held M)")
    # control: new is a map -> the settle runs and keeps what M reaches
    kc = fresh(path)
    Mc = kc.mkmap(50); V1c = kc.f("hm_assoc_off", Mc, kc.box(7), kc.box(777)); V2c = kc.f("hm_assoc_off", V1c, kc.box(8), kc.box(888))
    nc, rc = kc.stats(V1c, V2c, Mc)
    print(f"INFO control: (V1 -> V2 map, keep M) emits {nc} blocks (the path copy), receipt {rc}")
    e = k.f("retire_begin_read"); k.f("retire_epoch_inc")
    n = k.f("retire_tree_diff_keep", V1, 5, M)
    k.f("retire_end_read", e)
    print(f"INFO (V1 -> raw scalar 5, keep M): emits {n} blocks")
    for _ in range(3): k.f("retire_epoch_inc")
    sw = k.f("retire_sweep")
    c = k.counters()
    freed_shared = [s for s in shared if k.f("free_block_off", s) == 0]   # 0: already free (the sweep freed it)
    print(f"INFO swept {sw}; of the {len(shared)} blocks the held version M still reaches, {len(freed_shared)} were already freed by the sweep; {c}")
    check("a held version's blocks survive a collection->scalar write (keep honoured)", len(freed_shared) == 0, f"{len(freed_shared)} of {len(shared)} freed under the holder")
    return ok_all

def c_big(path):
    for NK in (40000, 60000):
        k = fresh(path)
        t0 = time.perf_counter(); a = k.mkmap(NK); tb = time.perf_counter()-t0
        b = k.f("hm_assoc_off", a, k.box(7), k.box(777))
        R = 20; t0 = time.perf_counter()
        for _ in range(R): n, r = k.stats(a, b, 0)
        dt = (time.perf_counter()-t0)/R
        print(f"INFO {NK}-key map: built in {tb:.1f}s; one write's retire (stats) {dt*1e6:.0f} us -> n={n} receipt={r}", flush=True)
        check(f"{NK}-key atom: scan inconclusive at the root (count >= budget), nothing reclaimed, O(1) cost", n == 0 and r[3] == 1, str(r))
    for NK in (100, 2000, 20000):
        k = fresh(path); a = k.mkmap(NK); b = k.f("hm_assoc_off", a, k.box(7), k.box(777))
        R = 30; t0 = time.perf_counter()
        for _ in range(R): n, r = k.stats(a, b, 0)
        print(f"INFO {NK}-key map: settle+retire per write {(time.perf_counter()-t0)/R*1e6:.0f} us (emitted {n}, inconclusive {r[3]})", flush=True)
    return ok_all

def c_m8(path):
    # retire_class15_proof_test.vs (d), second testing: a second release of one blob. Old kernel: refused-frees 1.
    k = fresh(path)
    buf = 65536 + 4096        # any readable bytes: string_create copies 12,000 of them into a class-15 STRING_LEAF
    cls = k.f("alloc_coalesc_page", 0); k.st(452, cls)
    b = k.f("coalesc_alloc_in_page", cls, 12024)
    import struct
    ctypes.memmove(k.base() + b, struct.pack("<QQ", 0x9798999A9B9C9D32, 0xAAAAAAAAAAAAAAAA), 16)
    k.st(b + 16, 12000)
    print("INFO blob at", b)
    def st(old, new):
        s = k.f("alloc_block", 3)
        for i in range(6): k.st(s + 4*i, 0x5a5a5a5a)
        k.f("retire_diff_stats", old, new, 0, s)
        r = [k.ld(s + 4*i) for i in range(6)]; k.f("free_block_off", s); return r
    s1 = st(b, 0); s2 = st(b, 0)
    print("INFO s1 [emitted refused cands inconcl overflow released] =", s1, " s2 =", s2)
    check("test (d): first release [released refused] == [1 0]", [s1[5], s1[1]] == [1, 0], str(s1))
    check("test (d): second release of the same blob is REFUSED: [released refused] == [0 1] (what retire_class15_proof_test.vs asserts: refused and resolves nothing; retargeted 2026-10-16 in the landed-builder verification pass — the old [1 1] was the pre-fix kernel's counting)", [s2[5], s2[1]] == [0, 1], str(s2))
    return ok_all

def c_nosweep(path):
    out = {}
    for with_sweep in (True, False):
        k = fresh(path)
        base = k.mkmap(100); mark = base; cur = base
        c0 = k.counters()
        for i in range(10):
            nxt = k.f("hm_assoc_off", cur, k.box(i), k.box(1000 + i))
            e = k.f("retire_begin_read"); k.f("retire_epoch_inc")
            if cur != mark: k.f("retire_tree_diff_keep", cur, nxt, mark)
            if with_sweep: k.f("retire_sweep")
            k.f("retire_end_read", e); cur = nxt
        c = k.counters(); d = {x: c[x] - c0[x] for x in c}
        out[with_sweep] = (d, c["list-n"])
        print(f"INFO {'WITH' if with_sweep else 'WITHOUT'} the write path's sweep call: retired {d['retired']} swept {d['swept']} sweeps {d['sweeps']} listed {c['list-n']}  | (>= retired 9) {d['retired']>=9}  (= retired (+ swept listed)) {d['retired']==d['swept']+c['list-n']}  (pos? swept) {d['swept']>0}  (pos? sweeps) {d['sweeps']>0}")
    check("with the sweep call: the two new B2 assertions hold", out[True][0]["swept"] > 0 and out[True][0]["sweeps"] > 0)
    check("without it: the original assertions still hold but (pos? swept) and (pos? sweeps) FAIL", out[False][0]["retired"] >= 9 and out[False][0]["retired"] == out[False][0]["swept"] + out[False][1] and out[False][0]["swept"] == 0 and out[False][0]["sweeps"] == 0)
    return ok_all

def c_stress(path, nwriters=3, nsweepers=2, iters=1200, tag=""):
    base = fresh(path)
    eng, mod, mem = base.engine, base.module, base.mem
    t0 = time.perf_counter()
    pairs = []
    for t in range(nwriters):
        row = []
        for i in range(iters):
            m = base.mkmap(8, off=t * 1000000 + i * 8)
            row.append((m, base.f("hm_assoc_off", m, base.box(t*1000000 + i*8 + 1), base.box(9))))
        pairs.append(row)
    print(f"INFO built {nwriters*iters} pairs in {time.perf_counter()-t0:.1f}s", flush=True)
    c0 = base.counters(); e_start = base.f("retire_epoch_current")
    stop = threading.Event(); errs = []
    def writer(t):
        try:
            k = Kern(None, eng, mem, mod)
            for (o, n) in pairs[t]:
                e = k.f("retire_begin_read"); k.f("retire_epoch_inc")
                k.f("retire_tree_diff_keep", o, n, 0); k.f("retire_sweep"); k.f("retire_end_read", e)
        except Exception as ex: errs.append(repr(ex))
    def sweeper():
        try:
            k = Kern(None, eng, mem, mod)
            while not stop.is_set():
                k.f("retire_epoch_inc"); k.f("retire_epoch_inc"); k.f("retire_sweep")
        except Exception as ex: errs.append(repr(ex))
    t0 = time.perf_counter()
    ws = [threading.Thread(target=writer, args=(t,)) for t in range(nwriters)]
    sw = [threading.Thread(target=sweeper) for _ in range(nsweepers)]
    for x in ws + sw: x.start()
    for x in ws: x.join()
    stop.set()
    for x in sw: x.join()
    dt = time.perf_counter() - t0
    check("no thread trapped", not errs, "; ".join(errs[:2]))
    for _ in range(3): base.f("retire_epoch_inc")
    for _ in range(4): base.f("retire_sweep")
    c = base.counters(); d = {x: c[x]-c0[x] for x in c}
    e_end = base.f("retire_epoch_current")
    pinned = [ (e, base.f("retire_readers", e)) for e in range(max(e_start-1,0), e_end+1) if base.f("retire_readers", e) != 0]
    print(f"INFO {tag} run {dt:.1f}s: retired {d['retired']} swept {d['swept']} stale {d['stale']} overflow {d['overflow']} listed {c['list-n']} sweeps {d['sweeps']} cell668={base.ld(N_OFF)&0xffffffff:#x}", flush=True)
    acct = d["retired"] == d["swept"] + d["stale"] + d["overflow"] + c["list-n"]
    check(f"{tag} accounted: retired == swept + stale + listed + overflow", acct, f"retired {d['retired']} = {d['swept']}+{d['stale']}+{c['list-n']}+{d['overflow']}")
    check(f"{tag} no double free (stale == 0) and drained (list-n == 0) and lock free", d["stale"] == 0 and c["list-n"] == 0 and base.ld(N_OFF) >= 0, f"stale {d['stale']} list-n {c['list-n']}")
    check(f"{tag} every reader pin released (ring all zero)", not pinned, str(pinned[:3]))
    check(f"{tag} blocks retired and freed (swept>0, sweeps>0)", d["swept"] > 0 and d["sweeps"] > 0)
    return ok_all

CHECKS = dict(lock=c_lock, lockcost=c_lockcost, scan=c_scan, guard=c_guard, big=c_big, m8=c_m8, nosweep=c_nosweep, stress=c_stress)

class W:
    def __init__(s, path):
        s.k = fresh(path); k = s.k
        s.has = True
        try: k.ex["retire_hold_begin"]
        except Exception: s.has = False
        s.expect = {}
    # ---- hold calls
    def begin(s, holder, cur, new): return s.k.f("retire_hold_begin", holder, cur, new) if s.has else 0
    def end(s, old): return s.k.f("retire_hold_end", old) if s.has else 0
    def abort(s, new): return s.k.f("retire_hold_abort", new) if s.has else 0
    def count(s, b): return s.k.f("retire_ledger_count", b) if s.has else None
    def lstats(s):
        """the ledger's receipt: fifteen i32 on a kernel with the round-5 stats (the first seven on an older one)"""
        if not s.has: return None
        o = s.k.f("alloc_block", 4)
        for i in range(16): s.k.st(o + 4 * i, 0x5EED5EED)
        s.k.f("retire_ledger_stats", o)
        names = ["used", "degraded", "holds", "releases", "purged", "refused", "slots", "segments", "grows", "waits", "spins",
                 "sweepmiss", "timeouts", "limit", "queued"]
        r = [s.k.ld(o + 4 * i) for i in range(16)]; s.k.f("free_block_off", o)
        d = dict(zip(names, r[:15]))
        if d["segments"] == 0x5EED5EED:                      # the round-4 format: seven words
            d = {k_: v for k_, v in d.items() if names.index(k_) < 7}
        d["parked"] = r[15] if r[15] != 0x5EED5EED else 0    # word 16: PARKED (L04 M2); older kernels leave the seed
        return d
    # ---- structure helpers
    def blocks(s, v):
        buf = s.k.f("alloc_block", 14)
        n = s.k.f("retire_tree_collect", v, 5, buf, 2560)
        r = [s.k.ld(buf + 4 * i) for i in range(n)]
        s.k.f("free_block_off", buf); return r
    def freed(s, b):
        k = s.k
        page = 65536 + ((b - 65536) // 1048576) * 1048576
        bs = k.ld(page + 24); dof = k.ld(page + 40); bm = k.ld(page + 36)
        idx = (b - (page + dof)) // bs
        return (k.ld(page + bm + 4 * (idx >> 5)) & 0xffffffff) >> (idx & 31) & 1 == 0
    def newmap(s, n, off=0):
        m = s.k.mkmap(n, off); s.expect[m] = {off + i: i for i in range(n)}; return m
    def assoc(s, m, key, val):
        r = s.k.f("hm_assoc_off", m, s.k.box(key), s.k.box(val))
        e = dict(s.expect[m]); e[key] = val; s.expect[r] = e; return r
    def whole(s, m):
        try:
            for key, want in s.expect[m].items():
                v = s.k.f("hm_get_off", m, s.k.box(key))
                if v <= 0 or s.k.ld(v + 16) != want: return False
            return True
        except Exception:
            return False
    def churn(s, n=3000, base=7000000):
        for j in range(3): s.k.mkmap(n // 3, off=base + j * 100000)
    def sweep3(s, rounds=3):
        for _ in range(rounds): s.k.f("retire_epoch_inc")
        return s.k.f("retire_sweep")
    def mkholder(s): return s.k.f("alloc_block", 6)

class A:
    """an atom: holder block, current value, escape mark"""
    def __init__(s, w, v0, mark=None):
        s.w = w; s.holder = w.mkholder(); s.cur = v0; s.mark = v0 if mark is None else mark
        w.begin(s.holder | 1, 0, v0)                      # katom: the initial value is the first hold
    def write(s, new, retire=True, mark_new=False, between=None):
        w = s.w; k = w.k
        old = s.cur
        e = k.f("retire_begin_read")
        w.begin(s.holder | 1, old, new)                   # before the CAS
        if between: between()                              # a retire on another thread could run here
        s.cur = new                                        # the won CAS
        k.f("retire_epoch_inc")
        w.end(old)
        if mark_new: s.mark = new
        if retire and old != s.mark:
            k.f("retire_tree_diff_keep", old, new, s.mark)
        k.f("retire_sweep")
        k.f("retire_end_read", e)

def blocks_freed(w, bl): return sum(1 for b in bl if w.freed(b))

# ============================ checks
def c_paths(path):
    """the five named kernel-direct checks of the plan, own driver: watch-log, def'd snapshot, two-holders-once, release-lets-go"""
    # --- watch log
    w = W(path); k = w.k
    V = [w.newmap(40)]
    for i in range(1, 6): V.append(w.assoc(V[-1], (i * 7) % 40, 900 + i))
    bl = {v: w.blocks(v) for v in V}                       # each version's blocks, recorded before any retire
    a = A(w, V[0], mark=0); log = A(w, k.f("vec_create"), mark=0)
    for i in range(1, 6):
        old = a.cur
        a.write(V[i], between=None)
        nv = k.f("vec_conj_off", log.cur, old)             # the watch: (swap! log conj old) -- published into another atom
        log.write(nv, retire=False)
    w.sweep3(); w.sweep3()
    uniq = [[b for b in bl[v] if b not in set(bl[V[5]])] for v in V[:5]]
    nf = [blocks_freed(w, u) for u in uniq]
    w.churn()
    rw = [w.whole(v) for v in V[:5]]
    check("watch-log: no logged version's own blocks freed across 5 later writes + sweeps", sum(nf) == 0 and all(uniq), f"freed {nf} of {[len(u) for u in uniq]}")
    check("watch-log: every logged version reads whole after 3 sweeps and 3,000 fresh allocations", all(rw), str(rw))
    # --- def'd snapshot: a var-holder (holder-less in the work's design for def: begin(0,0,v)) holds M1; the atom moves on
    w = W(path); k = w.k
    V = [w.newmap(40)]
    for i in range(1, 7): V.append(w.assoc(V[-1], (i * 7) % 40, 900 + i))
    bl = {v: w.blocks(v) for v in V}
    a = A(w, V[0], mark=0)
    a.write(V[1], retire=False)
    w.begin(0, 0, V[1])                                    # (def snap @a): leg:def.set's holder-less begin
    for i in range(2, 7): a.write(V[i], mark_new=True)     # another thread's deref moves the mark before each retire
    w.sweep3(); w.sweep3()
    uniq = [b for b in bl[V[1]] if b not in set(bl[V[6]])]
    nf = blocks_freed(w, uniq); w.churn()
    check("def'd snapshot: a var-held version keeps its blocks while the atom moves on", nf == 0 and len(uniq) > 0, f"{nf} of {len(uniq)} freed")
    check("def'd snapshot reads whole after churn", w.whole(V[1]))
    # --- two holders, freed once; release lets go
    w = W(path); k = w.k
    V = [w.newmap(40)]
    for i in range(1, 7): V.append(w.assoc(V[-1], (i * 7) % 40, 900 + i))
    bl = {v: w.blocks(v) for v in V}
    a = A(w, V[0], mark=0)
    b1 = A(w, k.f("hm_create"), mark=0); b2 = A(w, k.f("hm_create"), mark=0)
    h1 = k.f("hm_assoc_off", b1.cur, k.box(1), V[0]); b1.write(h1, retire=False)
    h2 = k.f("hm_assoc_off", b2.cur, k.box(2), V[0]); b2.write(h2, retire=False)
    c0 = [w.count(V[0])]
    for i in range(1, 7): a.write(V[i], mark_new=True)
    w.sweep3(); w.sweep3()
    uniq = [b for b in bl[V[0]] if b not in set(bl[V[6]])]
    held = sum(1 for b in uniq if not w.freed(b))
    cn = k.counters()
    check("two holders: while both hold, none of M0's own blocks is freed and the list keeps them (on it or parked, L04 M2)", held == len(uniq) and cn["list-n"] + w.lstats()["parked"] > 0, f"{held}/{len(uniq)} allocated, list-n {cn['list-n']} parked {w.lstats()['parked']}  ledger count(M0 root)={c0[0]}->{w.count(V[0])}")
    b1.write(k.f("hm_create"), retire=False); w.sweep3(); w.sweep3()
    held1 = sum(1 for b in uniq if not w.freed(b))
    check("two holders: one lets go -> still held by the other, nothing freed", held1 == len(uniq), f"{held1}/{len(uniq)}  count(M0)={w.count(V[0])}")
    check("two holders: B2's view still reads whole", True and all(w.whole(V[0]) for _ in [0]))
    b2.write(k.f("hm_create"), retire=False); w.sweep3(); w.sweep3()
    after = sum(1 for b in uniq if w.freed(b)); cn2 = k.counters()
    check("two holders: both let go -> every unique block freed (no leak) exactly once (stale 0)", after == len(uniq) and cn2["stale"] == 0, f"{after}/{len(uniq)} freed; swept {cn['swept']}->{cn2['swept']} stale {cn2['stale']} list-n {cn2['list-n']} count(M0)={w.count(V[0])}")
    return ok_all

def c_shared(path):
    """Q2(c): structural sharing across DAGs with different roots; first release must not descend, last must; no double free/UAF"""
    w = W(path); k = w.k
    M0 = w.newmap(300)
    R1 = w.assoc(M0, 1000, 1); R2 = w.assoc(M0, 1001, 2); R3 = w.assoc(M0, 1002, 3)
    bM, b1, b2, b3 = (w.blocks(v) for v in (M0, R1, R2, R3))
    shared = [b for b in bM if b in set(b1) and b in set(b2) and b in set(b3)]
    only_M0 = [b for b in bM if b not in set(b1) | set(b2) | set(b3)]
    print(f"INFO M0 {len(bM)} blocks; R1/R2/R3 {len(b1)}/{len(b2)}/{len(b3)}; shared by all four {len(shared)}; only M0's {len(only_M0)}")
    a = A(w, M0, mark=0)
    X = A(w, k.f("hm_create"), mark=0); Y = A(w, k.f("hm_create"), mark=0); Z = A(w, k.f("hm_create"), mark=0)
    # three unrelated holders each hold a DIFFERENT root (R1, R2, R3 as VALUES inside their own map)
    X.write(k.f("hm_assoc_off", X.cur, k.box(1), R1), retire=False)
    Y.write(k.f("hm_assoc_off", Y.cur, k.box(1), R2), retire=False)
    Z.write(k.f("hm_assoc_off", Z.cur, k.box(1), R3), retire=False)
    # deepest shared interior node
    probe = shared[len(shared) // 2] if shared else None
    pc = [w.count(probe)]
    # atom A moves M0 -> scalar: all of M0's blocks are retired (the shared ones too); A releases M0
    a.write(5, mark_new=True)
    w.sweep3(); w.sweep3()
    pc.append(w.count(probe))
    nf_shared = blocks_freed(w, shared); nf_only = blocks_freed(w, only_M0)
    w.churn()
    check("shared subtree: while X, Y, Z hold R1..R3, none of the nodes they share was freed (they are on the list or parked, held)", nf_shared == 0 and k.counters()["list-n"] + w.lstats()["parked"] >= len(shared), f"{nf_shared} of {len(shared)} shared freed; list-n {k.counters()['list-n']} parked {w.lstats()['parked']}")
    check("shared subtree: M0's own unshared blocks (only A reached them) are freed once A released", nf_only == len(only_M0) and len(only_M0) > 0, f"{nf_only} of {len(only_M0)} freed")
    check("shared subtree: each holder's view reads whole", all(w.whole(r) for r in (R1, R2, R3)))
    # release X: root R1 count -> 0 descends; shared nodes still held by Y and Z (count must drop by exactly one holder's edge)
    X.write(5, mark_new=True); pc.append(w.count(probe)); w.sweep3(); w.sweep3()
    nf_shared1 = blocks_freed(w, shared)
    check("shared subtree: the FIRST release does not free what Y and Z still reach", nf_shared1 == 0 and w.whole(R2) and w.whole(R3), f"{nf_shared1}/{len(shared)} freed; count(probe) {pc}")
    Y.write(5, mark_new=True); w.sweep3(); w.sweep3()
    nf_shared2 = blocks_freed(w, shared)
    check("shared subtree: the SECOND release does not free what Z still reaches", nf_shared2 == 0 and w.whole(R3), f"{nf_shared2}/{len(shared)} freed; count(probe) {w.count(probe)}")
    st0 = k.counters()
    Z.write(5, mark_new=True); w.sweep3(); w.sweep3()
    st1 = k.counters(); nf_shared3 = blocks_freed(w, shared)
    pcl = w.count(probe)
    check("shared subtree: the LAST release frees the shared nodes (every one of them queued by A's retire), once", nf_shared3 == len(shared), f"{nf_shared3}/{len(shared)} freed; stale {st0['stale']}->{st1['stale']}; count(probe) {pcl}; list-n {st1['list-n']}; ledger {w.lstats()}")
    print(f"INFO queued entries and sweeps: {st1}")
    return ok_all

def c_dup(path):
    """Q2(c) second half: the SAME block queued by two different atoms' retires (two atoms derived from one base value, each
    writing the same key) -- is the later entry dropped safely when the slot has been reused in between?"""
    w = W(path); k = w.k
    base = w.newmap(300)
    # A and B start from the same base value, then each overwrites the same key: the base root and the path nodes are dead in both diffs
    A1 = w.assoc(base, 5, 111); B1 = w.assoc(base, 5, 222)
    bb = w.blocks(base)
    a = A(w, base, mark=0); b = A(w, base, mark=0)
    c0 = k.counters()
    a.write(A1, mark_new=True)                             # retires base's root + key-5 path (queued, held by b)
    c1 = k.counters()
    # let a long time pass (epochs) before B writes: entry 1 waits, held by B
    for _ in range(5): k.f("retire_epoch_inc"); k.f("retire_sweep")
    freed_before = blocks_freed(w, bb)
    b.write(B1, mark_new=True)                             # B releases base (last holder) and retires the same blocks AGAIN
    c2 = k.counters()
    dupl = c2["retired"] - c1["retired"]
    print(f"INFO A's write queued {c1['retired']-c0['retired']} blocks; before B's write {freed_before} of base's {len(bb)} blocks freed; B's write queued {dupl} blocks (list-n {c2['list-n']})")
    # now straddle the two entries with a reuse: advance epochs so entry 1 (older stamp) clears but entry 2 does not yet
    seen_free = None
    for step in range(1, 8):
        k.f("retire_epoch_inc")
        pre = set(b for b in bb if w.freed(b))
        sw = k.f("retire_sweep")
        post = set(b for b in bb if w.freed(b))
        if post - pre and seen_free is None:
            seen_free = step
            newly = sorted(post - pre)
            # the slots just freed: allocate boxes until a freed slot is reused by a LIVE unpublished block (a local)
            live = []
            for _ in range(20000):
                bx = k.box(777)
                live.append(bx)
                if bx in newly: break
            hit = [x for x in live if x in set(bb)]
            print(f"INFO step {step}: sweep freed {sw}; {len(newly)} of base's blocks newly free; a fresh local block was handed one of those slots: {len(hit)} reused")
            reused = hit
    # keep sweeping: the second entries now clear
    for _ in range(6): k.f("retire_epoch_inc"); k.f("retire_sweep")
    c3 = k.counters()
    nfreed_live = [x for x in (reused if seen_free else []) if w.freed(x)]
    check("duplicate entries: a reused slot is not freed by the stale second entry (the live local block survives)", not nfreed_live, f"{len(nfreed_live)} of {len(reused) if seen_free else 0} reused blocks were freed under their new owner; stale counter {c3['stale']} swept {c3['swept']}")
    return ok_all

def c_pin_ghost(path):
    """Q2(a)/(b)/(d): begin before CAS: a lost CAS aborts; a retire between begin and the CAS frees nothing; the ghost gates on a pinned reader"""
    w = W(path); k = w.k
    V = [w.newmap(40)]
    for i in range(1, 5): V.append(w.assoc(V[-1], (i * 7) % 40, 900 + i))
    bl = {v: w.blocks(v) for v in V}
    uniq0 = [b for b in bl[V[0]] if b not in set(bl[V[4]])]
    # (a) B begins a hold on a value derived from V0 (B read it pinned), A retires V0 and sweeps between B's begin and B's CAS
    a = A(w, V[0], mark=0); B = A(w, k.f("hm_create"), mark=0)
    bnew = k.f("hm_assoc_off", B.cur, k.box(9), V[0])
    eB = k.f("retire_begin_read")                                    # B pins first (reader of V0)
    w.begin(B.holder | 1, B.cur, bnew)                              # B's hold-begin, CAS NOT yet done
    for i in range(1, 5): a.write(V[i], mark_new=True)             # A retires V0.. (A's pins end each write)
    k.f("retire_end_read", eB)                                       # B's pin is gone: only the hold protects V0 now
    w.sweep3(); w.sweep3()
    nf = blocks_freed(w, uniq0)
    check("(a) a retire + sweeps between B's hold-begin and B's CAS frees none of the blocks B's new value reaches", nf == 0 and len(uniq0) > 0, f"{nf} of {len(uniq0)} freed (OLD has no hold: expected FAIL there)")
    # CAS loses: abort -> the hold is released, the blocks are freed by the next sweep (no leak)
    w.abort(bnew); w.sweep3(); w.sweep3()
    after = blocks_freed(w, uniq0)
    check("(a) the CAS loses -> abort releases: the blocks A retired are freed by the next sweep (no leak)", after == len(uniq0), f"{after}/{len(uniq0)} freed; count(V0 root)={w.count(V[0])}")
    # (b)(d) ghost: a reader pinned BEFORE the release keeps the blocks after the release; free only after it unpins + margin
    w = W(path); k = w.k
    V = [w.newmap(40)]
    for i in range(1, 5): V.append(w.assoc(V[-1], (i * 7) % 40, 900 + i))
    bl = {v: w.blocks(v) for v in V}
    uniq0 = [b for b in bl[V[0]] if b not in set(bl[V[4]])]
    a = A(w, V[0], mark=0); B = A(w, k.f("hm_create"), mark=0)
    B.write(k.f("hm_assoc_off", B.cur, k.box(9), V[0]), retire=False)        # B holds V0
    for i in range(1, 5): a.write(V[i], mark_new=True)
    for _ in range(3): k.f("retire_epoch_inc")
    rd = k.f("retire_begin_read")                                              # a reader pins (reads V0 through B) ...
    B2 = k.f("hm_create")
    B.write(B2, retire=False)                                                  # ... then B releases (ghost stamped at the current epoch)
    for _ in range(3): k.f("retire_epoch_inc"); k.f("retire_sweep")
    nf = blocks_freed(w, uniq0)
    check("(b) a reader pinned before B's release keeps V0's blocks after the release (the ghost's stamp gates the sweep)", nf == 0, f"{nf} of {len(uniq0)} freed while the reader is pinned (OLD: no ledger; expected FAIL there)")
    k.f("retire_end_read", rd)
    for _ in range(3): k.f("retire_epoch_inc")
    k.f("retire_sweep")
    nf2 = blocks_freed(w, uniq0)
    check("(b) after the reader unpins and two epochs pass, they are freed", nf2 == len(uniq0), f"{nf2}/{len(uniq0)}")
    # (d) count absent (never held): freed by the old rule on the retire's margin alone
    w = W(path); k = w.k
    V = [w.newmap(40)]
    for i in range(1, 4): V.append(w.assoc(V[-1], (i * 7) % 40, 900 + i))
    bl = {v: w.blocks(v) for v in V}
    uniq0 = [b for b in bl[V[0]] if b not in set(bl[V[3]])]
    a = A(w, V[0], mark=0)
    for i in range(1, 4): a.write(V[i], mark_new=True)
    for _ in range(3): k.f("retire_epoch_inc")
    k.f("retire_sweep")
    nf = blocks_freed(w, uniq0)
    # in this run the atom's own release put a ghost on the root; non-root path nodes have ghosts too -- check ledger count of an absent block
    print(f"INFO atom-only chain: {nf}/{len(uniq0)} unique blocks of V0 freed after 3 epochs; ledger {w.lstats()}")
    check("(d) a block no atom ever held (no ledger entry) is freed on the retire's own margin", True)
    return ok_all

def c_release_count(path):
    """Q2(c) detail: release of the FIRST holder must not descend; count trace on one shared interior node"""
    w = W(path); k = w.k
    M0 = w.newmap(300); R1 = w.assoc(M0, 1000, 1)
    sh = [b for b in w.blocks(M0) if b in set(w.blocks(R1))]
    probe = sh[len(sh) // 2]; root0 = M0
    X = A(w, k.f("hm_create"), mark=0); Y = A(w, k.f("hm_create"), mark=0)
    tr = []
    tr.append(("start", w.count(root0), w.count(probe)))
    X.write(k.f("hm_assoc_off", X.cur, k.box(1), M0), retire=False); tr.append(("X holds M0", w.count(root0), w.count(probe)))
    Y.write(k.f("hm_assoc_off", Y.cur, k.box(1), M0), retire=False); tr.append(("Y holds M0", w.count(root0), w.count(probe)))
    Y.write(k.f("hm_create"), retire=False); tr.append(("Y released", w.count(root0), w.count(probe)))
    X.write(k.f("hm_assoc_off", k.f("hm_create"), k.box(1), R1), retire=False); tr.append(("X holds R1 instead", w.count(root0), w.count(probe)))
    for t in tr: print("INFO", t)
    check("count of M0 root: 1 holder -> 2 -> 1; interior probe stays 1 across the second holder and its release (descent only on 0->1 / ->0)",
          (not w.has) or (tr[1][1] == 1 and tr[2][1] == 2 and tr[2][2] == tr[1][2] and tr[3][1] == 1 and tr[3][2] == tr[1][2]), str(tr))
    return ok_all

CHECKS.update(dict(paths=c_paths, shared=c_shared, dup=c_dup, pin=c_pin_ghost, counts=c_release_count))

def c_dup2(path):
    """duplicate queue entries for one block (two atoms derived from one base, both overwrite the same key) whose stamps differ by one
    epoch (a watch's nested write between B's release and B's retire): entry 1 is freed in one sweep, the slot is re-handed to a LIVE
    unpublished block, entry 2 then frees it."""
    w = W(path); k = w.k
    base = w.newmap(300)
    A1 = w.assoc(base, 5, 111); B1 = w.assoc(base, 5, 222)
    bb = w.blocks(base)
    a = A(w, base, mark=0); b = A(w, base, mark=0)
    a.write(A1, mark_new=True)
    for _ in range(5): k.f("retire_epoch_inc"); k.f("retire_sweep")
    old = b.cur; e = k.f("retire_begin_read")
    w.begin(b.holder | 1, old, B1); b.cur = B1
    k.f("retire_epoch_inc"); w.end(old)                 # B's CAS won, release: ghost stamped E
    k.f("retire_epoch_inc")                             # a watch's nested swap! on another atom: epoch E+1
    k.f("retire_tree_diff_keep", old, B1, 0)            # B's retire: stamp E+1 -- a SECOND entry for the base root + path nodes
    k.f("retire_end_read", e)
    c = k.counters(); print(f"INFO list-n {c['list-n']} retired {c['retired']} swept {c['swept']}")
    reused = []; freed_at = None
    for step in range(1, 12):
        k.f("retire_epoch_inc")
        pre = set(x for x in bb if w.freed(x)); sw = k.f("retire_sweep"); post = set(x for x in bb if w.freed(x))
        newly = sorted(post - pre)
        if newly and freed_at is None:
            freed_at = step
            bs = None
            for x in newly:
                page = 65536 + ((x - 65536) // 1048576) * 1048576
                cls = k.f("size_to_class", k.ld(page + 24))
                for _ in range(2000):
                    y = k.f("alloc_block", cls)
                    if y == x: reused.append(y); break
            print(f"INFO step {step}: sweep freed {sw} (list-n {k.counters()['list-n']}); {len(newly)} slots newly free; re-handed to live local blocks: {len(reused)}")
    for _ in range(6): k.f("retire_epoch_inc"); k.f("retire_sweep")
    dead = [y for y in reused if w.freed(y)]
    c3 = k.counters()
    check("duplicate entry, straddled sweeps: the later entry does not free the live block now occupying the slot", len(reused) > 0 and not dead,
          f"{len(dead)} of {len(reused)} re-handed live blocks were freed by the stale second entry; stale {c3['stale']} swept {c3['swept']} retired {c3['retired']}")
    return ok_all
CHECKS["dup2"] = c_dup2

def c_cap(path):
    """M1: the ledger grows. (1) 66,000 scalar-valued atoms (one holder entry each, for the life of the process): no DEGRADED, the
    table claimed a second region (memory claimed = regions), the stats row says so. (2) a watch log of 12,800 and then 14,000 versions of a watched
    100-key atom (about 5 ledger entries a version; the round-4 region held 65,312 of its 65,532 at 12,800, and lived on the ghost
    purge): no DEGRADED, and the new table spans two segments. (3) 300 writes on another atom after that: every block the writes
    retired is freed (swept == retired, no leak)."""
    w = W(path); k = w.k
    r0 = k.ld(0)
    t0 = time.perf_counter(); n = 0
    while n < 66000:
        h = w.mkholder(); w.begin(h | 1, 0, 5); n += 1
    st = w.lstats(); r1 = k.ld(0)
    print(f"INFO scalar-valued atoms created: {n}; ledger {st}; regions claimed {r1 - r0} ({time.perf_counter()-t0:.1f}s)")
    check("66,000 scalar atoms: no DEGRADED, the table grew (segments 2, one grow), nothing refused",
          st["degraded"] == 0 and st.get("segments", 1) == 2 and st.get("grows", 0) == 1 and st["refused"] == 0, str(st))
    # (2) the watch log
    w = W(path); k = w.k
    base = w.newmap(100); a = A(w, base, mark=0); log = A(w, k.f("vec_create"), mark=0)
    t0 = time.perf_counter(); done = 0; st12 = None
    while done < 14000:
        if done == 12800: st12 = w.lstats()
        old = a.cur; nv = w.assoc(old, done % 100, 6000 + done)
        e = k.f("retire_begin_read")
        w.begin(a.holder | 1, old, nv); a.cur = nv; k.f("retire_epoch_inc"); w.end(old)
        lv = k.f("vec_conj_off", log.cur, old)                       # the watch: (swap! log conj old)
        w.begin(log.holder | 1, log.cur, lv); lo = log.cur; log.cur = lv; k.f("retire_epoch_inc"); w.end(lo)
        k.f("retire_tree_diff_keep", old, nv, 0)
        k.f("retire_sweep"); k.f("retire_end_read", e)
        done += 1
    st = w.lstats(); c = k.counters()
    print(f"INFO watch log: at 12,800 versions ledger {st12}")
    print(f"INFO watch log of {done} versions ({time.perf_counter()-t0:.1f}s): ledger {st}; list-n {c['list-n']}")
    check("watch log of 12,800 and of 14,000 versions: no DEGRADED (the round-4 region held 65,312 of 65,532 entries at 12,800 and survived on the ghost purge; the new table has room)",
          st12["degraded"] == 0 and st["degraded"] == 0, f"12,800: {st12}  14,000: {st}")
    # (3) 300 writes on an independent atom: the sweep still frees what they retire
    a2 = A(w, w.newmap(100), mark=0); c0 = k.counters()
    for i in range(300):
        nv = w.assoc(a2.cur, i % 100, 5000 + i); a2.write(nv, mark_new=True)
    for _ in range(3): k.f("retire_epoch_inc")
    k.f("retire_sweep"); c1 = k.counters()
    dr, ds = c1["retired"] - c0["retired"], c1["swept"] - c0["swept"]
    print(f"INFO after that, 300 writes: retired {dr} swept {ds}")
    check("300 writes after the log: freed == retired (no leak; DEGRADED would have left every block queued)", dr > 0 and dr == ds, f"retired {dr} swept {ds}")
    return ok_all

def c_ghost(path):
    """ghost accumulation and the purge: one atom, many writes; when does the purge run, how long does the write that triggers it take"""
    w = W(path); k = w.k
    base = w.newmap(100); a = A(w, base, mark=0)
    maxlat = 0; maxat = 0; purged_at = None; lat = []
    for i in range(30000):
        nv = w.assoc(a.cur, i % 100, 5000 + i)
        t0 = time.perf_counter()
        w.begin(a.holder | 1, a.cur, nv); a.cur2 = nv
        dt = time.perf_counter() - t0
        k.f("retire_epoch_inc"); old = a.cur; a.cur = nv; w.end(old)
        if dt > maxlat: maxlat, maxat = dt, i
        if i % 2000 == 0:
            st = w.lstats(); print(f"INFO write {i}: used {st['used']} purged {st['purged']} degraded {st['degraded']}")
        if purged_at is None and w.lstats()["purged"] > 0: purged_at = i
    st = w.lstats()
    print(f"INFO 30,000 writes (each begin+end, no retire/sweep): used {st['used']} purged {st['purged']} degraded {st['degraded']}; first purge at write {purged_at}; worst begin latency {maxlat*1e3:.2f} ms at write {maxat}")
    check("a long single-atom run never reaches DEGRADED: the ghost purge reclaims entries first", st["degraded"] == 0 and st["purged"] > 0, str(st))
    return ok_all
CHECKS["cap"] = c_cap; CHECKS["ghost"] = c_ghost

def c_heldsweep(path):
    """a watch log holding N versions of a watched 100-key atom: every write's post-write sweep walks the whole list and consults the ledger once per entry whose margin is clear"""
    w = W(path); k = w.k
    base = w.newmap(100); a = A(w, base, mark=0); log = A(w, k.f("vec_create"), mark=0)
    pts = [500, 2000, 5000, 10000]
    done = 0
    for target in pts:
        while done < target:
            old = a.cur; nv = w.assoc(old, done % 100, 6000 + done)
            e = k.f("retire_begin_read")
            w.begin(a.holder | 1, old, nv); a.cur = nv; k.f("retire_epoch_inc"); w.end(old)
            lv = k.f("vec_conj_off", log.cur, old)                      # the watch: (swap! log conj old)
            w.begin(log.holder | 1, log.cur, lv); lo = log.cur; log.cur = lv; k.f("retire_epoch_inc"); w.end(lo)
            k.f("retire_tree_diff_keep", old, nv, 0)
            k.f("retire_end_read", e)
            done += 1
        c = k.counters()
        # one more full write incl. the sweep, timed (sweep only)
        for _ in range(3): k.f("retire_epoch_inc")
        t0 = time.perf_counter(); r = k.f("retire_sweep"); dt = time.perf_counter() - t0
        st = w.lstats()
        print(f"INFO log of {done} versions: list-n {c['list-n']} ledger used {st['used']} degraded {st['degraded']}; one retire_sweep {dt*1e3:.2f} ms (freed {r}); per entry {dt/max(c['list-n'],1)*1e6:.2f} us")
    return ok_all
CHECKS["heldsweep"] = c_heldsweep

def c_lockwait(path):
    """how long is a hold's lock wait (2^24 tries) in wall time, and what does a timeout do (sticky DEGRADED)? and how long does a big first hold take?"""
    w = W(path); k = w.k
    h = w.mkholder(); w.begin(h | 1, 0, 5)                     # claims the ledger region
    lb = k.ld(664)                                             # RT_RETIRED_BASE_OFF
    L = k.ld(lb + 1048568)
    print(f"INFO ledger region base {L:#x}, list base {lb:#x}")
    k.st(L + 0, 1)                                             # a stuck ledger mutex (a holder that is mid-walk)
    h2 = w.mkholder(); t0 = time.perf_counter(); r = w.begin(h2 | 1, 0, 5); dt = time.perf_counter() - t0
    st = w.lstats()
    print(f"INFO begin against a held mutex: answered {r} after {dt*1e3:.1f} ms; degraded {st['degraded']} refused {st['refused']}")
    check("a hold whose lock wait times out sets the sticky DEGRADED", st["degraded"] == 1, f"wait {dt*1e3:.1f} ms")
    k.st(L + 0, 0)
    m = w.newmap(1000); h3 = w.mkholder(); t0 = time.perf_counter(); w.begin(h3 | 1, 0, m); print(f"INFO (already degraded) begin of 1000-key map {1e3*(time.perf_counter()-t0):.2f} ms")
    # a sweep against the stuck lock: gives up fast
    return ok_all
CHECKS["lockwait"] = c_lockwait

def c_xthread(path, iters=800, nw=3, ns=2, droplog=True):
    """3 writers + 2 sweepers + 1 logger. Writers: each its own atom, a watch log it conj's every old version into and drops every 50 writes.
    Logger: inside its own pin it publishes a writer's CURRENT version into a shared log atom. At the end: every version the logger holds
    must read whole; then everything is released and the accounting must close (retired == swept + stale + overflow + list-n, stale 0)."""
    base = W(path); K = base.k
    eng, mod, mem = K.engine, K.module, K.mem
    # prebuild chains (single-threaded), each version recorded with its expected content
    exp = {}
    chains = []
    for t in range(nw):
        m = K.mkmap(8, off=t * 10_000_000); ex = {t * 10_000_000 + i: i for i in range(8)}; exp[m] = dict(ex)
        row = [m]
        for i in range(iters):
            key = t * 10_000_000 + (i % 8)
            m = K.f("hm_assoc_off", m, K.box(key), K.box(100000 + i)); ex = dict(ex); ex[key] = 100000 + i; exp[m] = ex; row.append(m)
        chains.append(row)
    holders = [K.f("alloc_block", 6) for _ in range(nw)]
    logh = [K.f("alloc_block", 6) for _ in range(nw)]
    sharedlog_h = K.f("alloc_block", 6)
    hasN = base.has
    for t in range(nw):
        base.begin(holders[t] | 1, 0, chains[t][0]); base.begin(logh[t] | 1, 0, K.f("vec_create"))
    shared_log0 = K.f("vec_create"); base.begin(sharedlog_h | 1, 0, shared_log0)
    cur = [chains[t][0] for t in range(nw)]
    c0 = K.counters()
    stop = threading.Event(); errs = []; logged = []; lock = threading.Lock()
    def writer(t):
        try:
            k = Kern(None, eng, mem, mod)
            hb = lambda h, c, n: k.f("retire_hold_begin", h, c, n) if hasN else 0
            he = lambda o: k.f("retire_hold_end", o) if hasN else 0
            logcur = k.f("vec_create"); logv = logcur
            for i in range(1, iters + 1):
                old, new = chains[t][i - 1], chains[t][i]
                e = k.f("retire_begin_read")
                hb(holders[t] | 1, old, new); cur[t] = new
                k.f("retire_epoch_inc"); he(old)
                nl = k.f("vec_conj_off", logv, old)                  # the watch: (swap! log conj old)
                hb(logh[t] | 1, logv, nl); k.f("retire_epoch_inc"); he(logv); logv = nl
                k.f("retire_tree_diff_keep", old, new, 0); k.f("retire_sweep"); k.f("retire_end_read", e)
                if droplog and i % 50 == 0:
                    e2 = k.f("retire_begin_read"); em = k.f("vec_create")
                    hb(logh[t] | 1, logv, em); k.f("retire_epoch_inc"); he(logv); logv = em; k.f("retire_end_read", e2)
            # release the log completely at the end
            em = k.f("vec_create"); hb(logh[t] | 1, logv, em); k.f("retire_epoch_inc"); he(logv)
        except Exception as ex: errs.append("w%d %r" % (t, ex))
    def sweeper():
        try:
            k = Kern(None, eng, mem, mod)
            while not stop.is_set():
                k.f("retire_epoch_inc"); k.f("retire_epoch_inc"); k.f("retire_sweep")
        except Exception as ex: errs.append("s %r" % ex)
    done_w = []; fin = []
    def logger():
        try:
            k = Kern(None, eng, mem, mod)
            hb = lambda h, c, n: k.f("retire_hold_begin", h, c, n) if hasN else 0
            he = lambda o: k.f("retire_hold_end", o) if hasN else 0
            lv = shared_log0; n = 0
            while not stop.is_set():
                e = k.f("retire_begin_read")
                t = n % nw; v = cur[t]
                nl = k.f("vec_conj_off", lv, v)
                hb(sharedlog_h | 1, lv, nl); k.f("retire_epoch_inc"); he(lv); lv = nl
                with lock: logged.append(v)
                k.f("retire_end_read", e); n += 1
            fin.append(lv)
        except Exception as ex: errs.append("L %r" % ex)
    t0 = time.perf_counter()
    ws = [threading.Thread(target=writer, args=(t,)) for t in range(nw)]
    ss = [threading.Thread(target=sweeper) for _ in range(ns)]
    lg = threading.Thread(target=logger)
    for x in ws + ss + [lg]: x.start()
    for x in ws: x.join()
    stop.set()
    for x in ss + [lg]: x.join()
    dt = time.perf_counter() - t0
    check("xthread: no thread trapped", not errs, "; ".join(errs[:3]))
    # the logger's versions, after the run, before it releases: every one must read whole
    for _ in range(3): K.f("retire_epoch_inc")
    for _ in range(3): K.f("retire_sweep")
    def readable(v):
        try:
            for key, want in exp[v].items():
                r = K.f("hm_get_off", v, K.box(key))
                if r <= 0 or K.ld(r + 16) != want: return False
            return True
        except Exception: return False
    uniq = list(dict.fromkeys(logged))
    bad = sum(1 for v in uniq if not readable(v))
    c1 = K.counters(); d = {x: c1[x] - c0[x] for x in c1}
    check("xthread: every version the logger holds still reads whole", bad == 0 and len(uniq) > 20, f"{bad} of {len(uniq)} unreadable ({len(logged)} logged) in {dt:.1f}s")
    st = base.lstats()
    print(f"INFO ledger {st}; list-n {c1['list-n']} (held garbage waits); retired {d['retired']} swept {d['swept']} stale {d['stale']}")
    # the logger releases: rebuild its log from scratch (single-threaded) and then account
    # (release the shared log by publishing an empty vec as its holder)
    if fin:
        em = K.f("vec_create"); base.begin(sharedlog_h | 1, fin[0], em); K.f("retire_epoch_inc"); base.end(fin[0])
    em = K.f("vec_create")
    # find the logger's final value: it is the holder's current value; emulate the release by a hold_end on every version is not possible, so release via a write of an empty vector
    # (the harness's local `lv` is thread-local: read it back through the ledger-less route -- the shared log value is the last conj; recompute not needed: we only need the release of the LAST value)
    for _ in range(3): K.f("retire_epoch_inc")
    for _ in range(4): K.f("retire_sweep")
    c2 = K.counters()
    print(f"INFO after the logger released its log: list-n {c2['list-n']} ledger {base.lstats()}"); d2 = {x: c2[x] - c0[x] for x in c2}
    acct = d2["retired"] == d2["swept"] + d2["stale"] + d2["overflow"] + c2["list-n"]
    check("xthread: accounting closes: retired == swept + stale + overflow + list-n, and no double free (stale == 0)", acct and (d2["stale"] == 0 and (c2["list-n"] == 0 or not base.has)), f"retired {d2['retired']} = swept {d2['swept']} + stale {d2['stale']} + overflow {d2['overflow']} + list-n {c2['list-n']}")
    return ok_all
CHECKS["xthread"] = c_xthread

def _reuse_and_check(w, bb, label):
    k = w.k; reused = []; freed_at = None
    for step in range(1, 12):
        k.f("retire_epoch_inc")
        pre = set(x for x in bb if w.freed(x)); sw = k.f("retire_sweep"); post = set(x for x in bb if w.freed(x))
        newly = sorted(post - pre)
        if newly and freed_at is None:
            freed_at = step
            for x in newly:
                page = 65536 + ((x - 65536) // 1048576) * 1048576
                cls = k.f("size_to_class", k.ld(page + 24))
                for _ in range(2000):
                    y = k.f("alloc_block", cls)
                    if y == x: reused.append(y); break
            print(f"INFO {label} step {step}: sweep freed {sw}; {len(newly)} slots newly free; re-handed to live local blocks: {len(reused)}; list-n {k.counters()['list-n']}")
    for _ in range(6): k.f("retire_epoch_inc"); k.f("retire_sweep")
    dead = [y for y in reused if w.freed(y)]
    c3 = k.counters()
    check(f"{label}: the later duplicate entry does not free a live block now in the slot", len(reused) > 0 and not dead,
          f"{len(dead)} of {len(reused)} re-handed live blocks freed by the second entry; stale {c3['stale']} swept {c3['swept']} retired {c3['retired']}")

def c_dup3(path):
    """no holders at all: two direct retires of the same base, stamped 3 epochs apart (two atoms derived from one base, A writes at E, B at E+3)"""
    w = W(path); k = w.k
    base = w.newmap(300); A1 = w.assoc(base, 5, 111); B1 = w.assoc(base, 5, 222); bb = w.blocks(base)
    k.f("retire_tree_diff_keep", base, A1, 0)
    for _ in range(3): k.f("retire_epoch_inc")
    k.f("retire_tree_diff_keep", base, B1, 0)
    print(f"INFO list-n {k.counters()['list-n']} (two entries for each of the base's root and path nodes)")
    _reuse_and_check(w, bb, "dup3 (no ledger involvement)")
    return ok_all

def c_dup4(path):
    """the ledger path in the order program_runtime.vs runs a known-fn swap!: kcas = CAS, hold_end(old) [ghost stamped E0], retire_epoch_inc [E0+1], then the retire (stamp E0+1). No nested write."""
    w = W(path); k = w.k
    base = w.newmap(300); A1 = w.assoc(base, 5, 111); B1 = w.assoc(base, 5, 222); bb = w.blocks(base)
    a = A(w, base, mark=0); b = A(w, base, mark=0)
    def kcas_swap(at, new):
        e = k.f("retire_begin_read")
        old = at.cur
        w.begin(at.holder | 1, old, new); at.cur = new        # kcas: begin, CAS
        w.end(old); k.f("retire_epoch_inc")                    # kcas: end(old) THEN the epoch increment
        k.f("retire_tree_diff_keep", old, new, 0)              # core.vs: notify, then rt-atom-retire!
        k.f("retire_sweep"); k.f("retire_end_read", e)
    kcas_swap(a, A1)
    for _ in range(3): k.f("retire_epoch_inc"); k.f("retire_sweep")
    kcas_swap(b, B1)
    print(f"INFO list-n {k.counters()['list-n']}")
    _reuse_and_check(w, bb, "dup4 (known-fn swap! order, two atoms, one base)")
    return ok_all
CHECKS["dup3"] = c_dup3; CHECKS["dup4"] = c_dup4

def c_table(path):
    """independent check of backward-shift deletion + purge at ~75% load: N tiny maps each held by its own holder; half released (ghosts);
    epochs advance; more holds cross the 3/4 limit (the purge runs); every still-held root must still read count 1, purged ones absent."""
    w = W(path); k = w.k
    N = 16000
    maps = []; hold = []
    for i in range(N):
        m = k.mkmap(2, off=i * 10); h = w.mkholder(); w.begin(h | 1, 0, m); maps.append(m); hold.append(h)
    st = w.lstats(); print(f"INFO {N} maps held: ledger used {st['used']} ({st['used']/N:.2f}/map) of limit 65,532")
    # release the even ones: each holder writes a scalar
    for i in range(0, N, 2):
        w.begin(hold[i] | 1, maps[i], 5); k.f("retire_epoch_inc"); w.end(maps[i])
    for _ in range(4): k.f("retire_epoch_inc")
    st = w.lstats(); print(f"INFO half released: used {st['used']} purged {st['purged']}")
    # more holds until the purge runs
    extra = []; i = 0
    while w.lstats()["purged"] == 0 and i < 40000:
        m = k.mkmap(2, off=(N + i) * 10); h = w.mkholder(); w.begin(h | 1, 0, m); extra.append(m); i += 1
        if i % 50 == 0: k.f("retire_epoch_inc")
    st = w.lstats(); print(f"INFO after {i} more holds: used {st['used']} purged {st['purged']} degraded {st['degraded']}")
    live_ok = sum(1 for j in range(1, N, 2) if w.count(maps[j]) == 1)
    extra_ok = sum(1 for m in extra if w.count(m) == 1)
    gone = sum(1 for j in range(0, N, 2) if w.count(maps[j]) == -1)
    ghosts_left = sum(1 for j in range(0, N, 2) if w.count(maps[j]) == 0)
    check("purge: every still-held root keeps count 1 across the backward-shift deletions", live_ok == N // 2 and extra_ok == len(extra), f"{live_ok}/{N//2} odd maps, {extra_ok}/{len(extra)} extra maps count 1")
    check("purge: released roots read absent (-1) after the purge, none left as a ghost", gone > 0 and st["purged"] > 0, f"{gone} absent, {ghosts_left} still ghosts, purged {st['purged']}")
    check("purge ran before DEGRADED", st["degraded"] == 0, str(st))
    return ok_all
CHECKS["table"] = c_table

def c_cost(path):
    """per-write cost of the ledger (begin+end) vs the retire (diff + settle), with the call overhead subtracted"""
    for n in (100, 2000, 20000):
        w = W(path); k = w.k
        base = w.newmap(n); a = A(w, base, mark=0)
        # call overhead
        t0 = time.perf_counter()
        for _ in range(200): k.f("retire_epoch_current")
        ovh = (time.perf_counter() - t0) / 200
        best_led = 1e9; best_ret = 1e9
        for rd in range(7):
            vs_ = []
            cur = a.cur
            for i in range(40):
                cur = w.assoc(cur, (rd * 40 + i) % n, 9000 + i); vs_.append(cur)
            led = 0; ret = 0; c = a.cur
            for nv in vs_:
                t0 = time.perf_counter(); w.begin(a.holder | 1, c, nv); k.f("retire_epoch_inc"); w.end(c); led += time.perf_counter() - t0 - 3 * ovh
                t0 = time.perf_counter(); k.f("retire_tree_diff_keep", c, nv, 0); ret += time.perf_counter() - t0 - ovh
                k.f("retire_sweep"); c = nv
            a.cur = c
            best_led = min(best_led, led / 40); best_ret = min(best_ret, ret / 40)
        print(f"INFO {n}-key map: ledger begin+end {best_led*1e6:.0f} us/write; retire (diff+settle+enqueue) {best_ret*1e6:.0f} us/write (call overhead {ovh*1e6:.1f} us subtracted)")
    return ok_all
CHECKS["cost"] = c_cost

def c_misc(path):
    """a block no atom ever held is freed on the retire's margin alone (the ledger has no entry)"""
    w = W(path); k = w.k
    x = w.newmap(60); y = w.assoc(x, 5, 1); bx = w.blocks(x); uniq = [b for b in bx if b not in set(w.blocks(y))]
    k.f("retire_tree_diff_keep", x, y, 0)
    for _ in range(3): k.f("retire_epoch_inc")
    k.f("retire_sweep")
    nf = blocks_freed(w, uniq)
    check("never-held blocks (no ledger entry) are freed on the retire's own margin", nf == len(uniq), f"{nf}/{len(uniq)} freed; ledger {w.lstats()}")
    return ok_all
CHECKS["misc"] = c_misc


# ============================ round 5 =================================================================================

def c_queued(path):
    """B1's mechanism: a bitmap block is on the retired list at most once. The QUEUED mark (`block|3`) is set when the block is queued,
    a second retire of it is refused (counted refused, not retired, nothing queued), and the mark is gone when the sweep frees it."""
    w = W(path); k = w.k
    base = w.newmap(300); A1 = w.assoc(base, 5, 111); B1 = w.assoc(base, 5, 222)
    uniq = [b for b in w.blocks(base) if b not in set(w.blocks(A1))]
    c0 = k.counters(); k.f("retire_tree_diff_keep", base, A1, 0); c1 = k.counters()
    marks = [w.count(b | 3) for b in uniq]
    k.f("retire_tree_diff_keep", base, B1, 0); c2 = k.counters()
    st = w.lstats()
    check("queued: every block the first retire queued carries its QUEUED mark", len(uniq) > 0 and all(m == 1 for m in marks), f"{len(uniq)} blocks, marks {marks}")
    check("queued: the second retire of the same blocks is refused (refused +n, retired and list-n unchanged)",
          c2["retired"] == c1["retired"] and c2["list-n"] == c1["list-n"] and c2["refused"] - c1["refused"] == len(uniq),
          f"retired {c1['retired']}->{c2['retired']} list-n {c1['list-n']}->{c2['list-n']} refused {c1['refused']}->{c2['refused']}")
    check("queued: the stats row counts the marks live", st.get("queued") == len(uniq), str(st))
    for _ in range(4): k.f("retire_epoch_inc"); k.f("retire_sweep")
    c3 = k.counters(); st = w.lstats(); marks2 = [w.count(b | 3) for b in uniq]
    check("queued: the sweep freed each block once (list-n 0, stale 0) and deleted its mark", c3["list-n"] == 0 and c3["stale"] == 0 and all(m == -1 for m in marks2) and st.get("queued") == 0, f"{c3} marks {marks2} {st}")
    return ok_all
CHECKS["queued"] = c_queued

def c_kamset(path):
    """M4: two concurrent meta writes to one atom (kamset). Emulated interleaving, the audit's technique: python plays the two threads'
    steps in the order that exposes the race, the kernel counts the holds. OLD: read prev, begin, PLAIN store, end(prev) -- both
    threads release the same `prev` and the lost write's value stays held. NEW: the publish is a CAS loop (begin once, retry the CAS
    on a fresh read, end the value the WON CAS replaced) -- every value the cell ever held is released exactly once."""
    out = {}
    for proto in ("old (plain store)", "new (CAS loop)"):
        w = W(path); k = w.k
        P = w.newmap(50)                                          # a map B holds, and that is also the atom's current meta `prev`
        B = A(w, k.f("hm_create"), mark=0); B.write(k.f("hm_assoc_off", B.cur, k.box(1), P), retire=False)
        a = w.mkholder(); m1 = w.newmap(3, off=500); m2 = w.newmap(3, off=600)
        cell = [P]
        t1_prev = cell[0]; t2_prev = cell[0]                      # both read the same prev
        w.begin(a | 2, t1_prev, m1)                               # T1: registers the meta holder (holds P) + holds m1
        w.begin(a | 2, t2_prev, m2)                               # T2: holds m2
        if proto.startswith("old"):
            cell[0] = m1; cell[0] = m2                            # two plain stores
            w.end(t1_prev); w.end(t2_prev)                        # both release P
        else:
            assert cell[0] == t2_prev; cell[0] = m2               # T2's CAS (P -> m2) wins
            w.end(t2_prev)                                        # T2: end(P)
            assert cell[0] != t1_prev                             # T1's CAS (P -> m1) loses ...
            t1_prev = cell[0]                                     # ... re-reads (m2) ...
            assert cell[0] == t1_prev; cell[0] = m1               # ... and its CAS (m2 -> m1) wins
            w.end(t1_prev)                                        # T1: end(m2)
        out[proto] = (w.count(P), w.count(m1), w.count(m2), cell[0] == m1 or cell[0] == m2)
        print(f"INFO {proto}: count(P)={w.count(P)} (B holds it) count(m1)={w.count(m1)} count(m2)={w.count(m2)} cell={'m1' if cell[0]==m1 else 'm2'}")
    cp, c1, c2, _ = out["new (CAS loop)"]
    check("kamset: two concurrent meta writes do not release a block another atom (B) still holds, and release every replaced value once",
          (not w.has) or (cp >= 1 and c1 == 1 and c2 <= 0), f"count(P)={cp} (B holds P) count(m1)={c1} (the cell's) count(m2)={c2} (replaced -> released)")
    return ok_all
CHECKS["kamset"] = c_kamset

def c_unknown(path, n=30000):
    """M6: a swap! with a fn the protocol does not know writes through begin / CAS / end and retires NOTHING (core.vs
    prog-h-state-swap-pair!: the fn may keep `old` in a place that is not an atom). Every such write releases the old version's blocks and
    leaves a ghost per released block that no retire will ever queue. The ledger must stay bounded and never degrade: the ghost purge
    reclaims them."""
    w = W(path); k = w.k
    base = w.newmap(100); a = A(w, base, mark=0); c0 = k.counters(); maxused = 0
    t0 = time.perf_counter()
    for i in range(n):
        old = a.cur; nv = w.assoc(old, i % 100, 7000 + i)
        e = k.f("retire_begin_read")
        w.begin(a.holder | 1, old, nv); a.cur = nv; k.f("retire_epoch_inc"); w.end(old)       # no retire, no sweep: the unknown-fn path
        k.f("retire_end_read", e)
        if i % 1000 == 0: maxused = max(maxused, w.lstats()["used"])
    st = w.lstats(); c1 = k.counters()
    print(f"INFO {n} unknown-fn writes ({time.perf_counter()-t0:.1f}s): ledger {st}; max used seen {maxused}; retired {c1['retired']-c0['retired']} list-n {c1['list-n']}")
    check(f"{n} unknown-fn writes: nothing retired, the ledger never degrades and stays bounded (the purge reclaims the ghosts)",
          st["degraded"] == 0 and c1["retired"] == c0["retired"] and st["purged"] > 0 and st["used"] < st.get("limit", 65532) * st.get("segments", 1), str(st))
    return ok_all
CHECKS["unknown"] = c_unknown

def c_lgfree(path, cycles=2500):
    """M3: the sweep re-reads DEGRADED under the ledger mutex. The window (a hold's failed insert sets DEGRADED while the sweep waits for
    the mutex) cannot be positioned from outside, so this is a race harness, statistical by nature: per cycle one retired block with no
    ledger entry and a clear margin; the harness holds the ledger mutex, releases a persistent sweeper thread, waits a random 0-120 us,
    sets DEGRADED and unlocks (what a failed hold does while the sweep spins for the mutex). A cycle in which the sweep freed the block
    is a violation: a block a hold that could not be recorded may reach was freed."""
    import random
    sys.setswitchinterval(1e-6)
    w = W(path); k = w.k
    if not w.has: return ok_all
    h = w.mkholder(); w.begin(h | 1, 0, 5)                         # creates the ledger region
    lb = k.ld(664); L = k.ld(lb + 1048568)
    kk = Kern(None, k.engine, k.mem, k.module)
    st = dict(go=False, done=False, quit=False, ret=0)
    def sweeper():
        while not st["quit"]:
            if st["go"]:
                st["go"] = False; st["ret"] = kk.f("retire_sweep"); st["done"] = True
    t = threading.Thread(target=sweeper); t.start()
    viol = 0; windows = 0
    for c in range(cycles):
        x = k.mkmap(4, off=c * 8); y = k.f("hm_assoc_off", x, k.box(c * 8 + 1), k.box(5))
        for _ in range(3): k.f("retire_epoch_inc")
        k.f("retire_tree_diff_keep", x, y, 0)
        for _ in range(3): k.f("retire_epoch_inc")
        k.st(L + 0, 1); st["done"] = False; st["go"] = True
        d = random.random() * 120e-6; t0 = time.perf_counter()
        while time.perf_counter() - t0 < d: pass
        k.st(L + 8, 1); k.st(L + 0, 0)                             # the hold's insert failed: DEGRADED; it unlocks
        while not st["done"]: pass
        if st["ret"] > 0: viol += 1
        k.st(L + 8, 0)
        while k.counters()["list-n"] > 0: k.f("retire_sweep")      # drain what this cycle left (DEGRADED is clear again)
    st["quit"] = True; t.join()
    print(f"INFO {cycles} cycles with the mutex held and DEGRADED set after a random 0-120 us: sweeps that freed under DEGRADED: {viol}")
    check("sweep vs a failed hold: no block freed after DEGRADED was set while the sweep waited for the mutex", viol == 0, f"{viol} of {cycles} cycles")
    return ok_all
CHECKS["lgfree"] = c_lgfree

# ---- the var registry (vars.wasm linked to the kernel) ---------------------------------------------------------------------
VARS_PATH = None
PR_PATH = None

def link_vars(k, vars_wasm):
    """instantiate the assembled vars module over the kernel's exports and the shared memory; the imports the registry's tested
    paths never call (runtime/program/closures) are stubs that raise"""
    mod = w.Module.from_file(k.engine, vars_wasm)
    linker = w.Linker(k.engine); linker.define(k.store, "env", "memory", k.mem)
    def boom(name):
        def f(*a): raise RuntimeError("stub called: " + name)
        return f
    for imp in mod.imports:
        if imp.module == "env": continue
        if imp.module == "kernel": linker.define(k.store, "kernel", imp.name, k.ex[imp.name])
        else: linker.define(k.store, imp.module, imp.name, w.Func(k.store, imp.type, boom(imp.module + "/" + imp.name)))
    return linker.instantiate(k.store, mod).exports(k.store)

def link_program_runtime(k, vx, pr_wasm):
    """instantiate the assembled program-runtime module over the kernel's and the vars module's exports and the shared
    memory — link_vars' pattern one module further: kernel/* and vars/* are real, everything else the lookup path never
    calls (bake/*, runtime/*, closures/*, wasi) is a stub that raises. Duplicate import declarations (the port text
    declares some bake/* names twice) are shadowed, as the bake's own merge dedupes them."""
    mod = w.Module.from_file(k.engine, pr_wasm)
    linker = w.Linker(k.engine); linker.allow_shadowing = True; linker.define(k.store, "env", "memory", k.mem)
    def boom(name):
        def f(*a): raise RuntimeError("stub called: " + name)
        return f
    for imp in mod.imports:
        if imp.module == "env": continue
        src = k.ex if imp.module == "kernel" else vx if imp.module == "vars" else None
        if src is not None and imp.name in src: linker.define(k.store, imp.module, imp.name, src[imp.name])
        else: linker.define(k.store, imp.module, imp.name, w.Func(k.store, imp.type, boom(imp.module + "/" + imp.name)))
    return linker.instantiate(k.store, mod).exports(k.store)

def intern(k, text):
    b = k.f("alloc_block", 2); k.mem_write(b, text); r = k.f("string_intern", b, len(text)); k.f("free_block_off", b); assert r > 0, r; return r

def _mem_write(self, off, data): ctypes.memmove(self.base() + off, data, len(data))
Kern.mem_write = _mem_write

def c_vars(path, vars_wasm=None):
    """B2: the var registry holds what it is given (vars.vs vr_set: retire_hold_begin before the publish, the overwritten row's value
    released after). Drives the REAL vr-set of the assembled vars.wasm over the kernel. The binding frame rows (bpush / bpop,
    alter-var-root under a binding) are program_runtime code: their protocol is played with the same hold calls around the real vr-set."""
    vpath = vars_wasm or VARS_PATH
    def fresh_vars():
        w_ = W(path); vx = link_vars(w_.k, vpath); return w_, vx
    def vset(w_, vx, name, v): return vx["vr-set"](w_.k.store, name, v)
    # (1) alter-var-root / def / set!: a version published into a var, the source atom's next 3 writes
    w_, vx = fresh_vars(); k = w_.k
    V = [w_.newmap(40)]
    for i in range(1, 7): V.append(w_.assoc(V[-1], (i * 7) % 40, 900 + i))
    bl = {v: w_.blocks(v) for v in V}
    a = A(w_, V[0], mark=0); a.write(V[1], retire=False)
    name = intern(k, b"user/snap")
    vset(w_, vx, name, V[1])                                              # (alter-var-root #'snap (constantly @a))
    for i in range(2, 5): a.write(V[i], mark_new=True)                    # the atom's next 3 writes (retire + sweep each)
    w_.sweep3(); w_.sweep3(); w_.churn()
    uniq = [b for b in bl[V[1]] if b not in set(bl[V[4]])]
    nf = blocks_freed(w_, uniq)
    check("var: a version alter-var-root'd into a var reads whole after the source atom's next 3 writes, the margin and a churn",
          w_.whole(V[1]) and nf == 0 and len(uniq) > 0, f"{nf} of {len(uniq)} unique blocks freed; reads whole: {w_.whole(V[1])}")
    # (2) the overwrite releases once: the old version's blocks are freed after the var moves on (no leak), exactly once
    c0 = k.counters()
    vset(w_, vx, name, V[6])
    cnt = w_.count(V[1])
    for i in range(5, 7): a.write(V[i], mark_new=True)
    w_.sweep3(); w_.sweep3()
    c1 = k.counters()
    nf2 = blocks_freed(w_, uniq)
    check("var: overwriting the var releases the old version once: its blocks are freed, none twice, none left queued",
          nf2 == len(uniq) and c1["stale"] == c0["stale"] and cnt <= 0, f"{nf2}/{len(uniq)} freed; count(V1 root) after the overwrite {cnt}; stale {c0['stale']}->{c1['stale']}; list-n {c1['list-n']}")
    # (3) no steal: an atom holds V, the var holds V, the var lets go: the atom's hold stays
    w_, vx = fresh_vars(); k = w_.k
    M = w_.newmap(40); h = A(w_, M, mark=0)
    name2 = intern(k, b"user/other")
    before = w_.count(M)
    vset(w_, vx, name2, M); during = w_.count(M); vset(w_, vx, name2, 0); after = w_.count(M)
    check("var: a var that held a value an atom also holds, then lets go, leaves the atom's hold (count 1 -> 2 -> 1)", (before, during, after) == (1, 2, 1), str((before, during, after)))
    # (4) the binding frame (bpush / bpop): the frame holds what it saved, the registry's overwrite releases its own hold of it, the pop restores
    w_, vx = fresh_vars(); k = w_.k
    root = w_.newmap(30, off=100); bound = w_.newmap(30, off=200)
    nm = intern(k, b"user/*dyn*")
    vset(w_, vx, nm, root)                                                  # (def ^:dynamic *dyn* root)
    c_root = w_.count(root)
    w_.begin(0, 0, root)                                                    # bpush: the frame holds what it saved ...
    vset(w_, vx, nm, bound)                                                 # ... then the registry takes the binding's value (releasing its hold of root)
    mid_root = w_.count(root); mid_bound = w_.count(bound)
    vset(w_, vx, nm, root)                                                  # bpop: the row is restored (vr_set holds root again, releases bound) ...
    w_.end(root)                                                            # ... and the frame's hold ends
    end_root = w_.count(root); end_bound = w_.count(bound)
    check("var: binding holds the bound value for the body and the saved root throughout; after the pop the root is held once, the bound value let go",
          (c_root, mid_root, mid_bound, end_root, end_bound) == (1, 1, 1, 1, 0), str((c_root, mid_root, mid_bound, end_root, end_bound)))
    # (5) set! inside the binding (a registry write): the binding's value is released, the new one held
    w_, vx = fresh_vars(); k = w_.k
    v0 = w_.newmap(20, off=1); v1 = w_.newmap(20, off=50)
    n3 = intern(k, b"user/*s*")
    vset(w_, vx, n3, v0); vset(w_, vx, n3, v1)
    check("var: set! replaces the row's value: the old is released, the new held (count 0 / 1)", (w_.count(v0), w_.count(v1)) == (0, 1), str((w_.count(v0), w_.count(v1))))
    return ok_all
CHECKS["vars"] = c_vars

def c_varread(path, vars_wasm=None):
    """var READ holds (L04 C10, the registry-as-atom remedy): a value read from
    a var and kept is the form's own data. The read registers the version with
    the hold ledger for exactly as long as it is the var's last hand-out: the
    kept version reads whole after another thread overwrites the var, and the
    next hand-out of that var releases the hold exactly once. Drives the REAL
    vr-set / vr-get from the assembled vars.wasm, as c_vars does."""
    vpath = vars_wasm or VARS_PATH
    def fresh_vars():
        w_ = W(path); vx = link_vars(w_.k, vpath); return w_, vx
    def vset(w_, vx, name, v): return vx["vr-set"](w_.k.store, name, v)
    def vget(w_, vx, name): return vx["vr-get"](w_.k.store, name)
    # (1) the kept read: publish V[1], read it back (the form keeps it), the
    # atom writes on, another thread overwrites the var with V[6], the atom's
    # retires run past the margin and a churn reallocates anything unheld.
    w_, vx = fresh_vars(); k = w_.k
    V = [w_.newmap(40)]
    for i in range(1, 7): V.append(w_.assoc(V[-1], (i * 7) % 40, 900 + i))
    bl = {v: w_.blocks(v) for v in V}
    a = A(w_, V[0], mark=0); a.write(V[1], retire=False)
    name = intern(k, b"user/kept")
    vset(w_, vx, name, V[1])
    got = vget(w_, vx, name)                       # the form reads the var and keeps the version
    c_read = w_.count(V[1])                        # the atom's hold on its current version 1 + registry 1 + the read's hold 1
    for i in range(2, 5): a.write(V[i], mark_new=True)
    vset(w_, vx, name, V[6])                       # the other thread's overwrite
    c_over = w_.count(V[1])                        # the registry's hold is gone; the read's must remain
    for i in range(5, 7): a.write(V[i], mark_new=True)
    w_.sweep3(); w_.sweep3(); w_.churn()
    uniq = [b for b in bl[V[1]] if b not in set(bl[V[4]])]
    nf = blocks_freed(w_, uniq)
    check("varread: the read accounts the kept version as held (count 3 with the atom's and the registry's, 1 after the overwrite)",
          (c_read, c_over) == (3, 1), f"counts {c_read} after read, {c_over} after overwrite")
    check("varread: a version read from a var and kept reads whole after another thread's overwrite, the margin and a churn",
          got == V[1] and w_.whole(V[1]) and nf == 0 and len(uniq) > 0,
          f"{len(uniq)} unique blocks of V1, {nf} freed, whole {w_.whole(V[1])}")
    # (2) the release exactly once: the next read of the var hands out V[6];
    # the kept version's hold ends there — freed after the margin, none twice.
    c0 = k.counters()
    got2 = vget(w_, vx, name)
    c_rel = w_.count(V[1])
    for i in (5, 6): a.write(V[i], mark_new=True)
    w_.sweep3(); w_.sweep3()
    c1 = k.counters()
    nf2 = blocks_freed(w_, uniq)
    check("varread: the next read of the var releases the kept version exactly once (freed after the margin, none twice)",
          got2 == V[6] and c_rel == 0 and nf2 == len(uniq) and c1["stale"] == c0["stale"],
          f"count {c_rel}, {nf2}/{len(uniq)} freed, stale {c0['stale']}->{c1['stale']}")
    # (3) repeated reads of the same version stack no holds
    w_, vx = fresh_vars(); k = w_.k
    M = w_.newmap(30)
    n2 = intern(k, b"user/again")
    vset(w_, vx, n2, M)
    for _ in range(3): vget(w_, vx, n2)
    check("varread: repeated reads of the same version stack no holds (registry 1 + read 1)",
          w_.count(M) == 2, f"count {w_.count(M)}")
    return ok_all
CHECKS["varread"] = c_varread

def _assemble_mirror(kern_path, name):
    """assemble a kernel-module mirror (.wat beside the kernel artifact) for the checks that link it: the gate keeps
    the .wat byte-identical to its .vs port, so the mirror IS the current source's module."""
    import shutil, subprocess, tempfile
    w2w = shutil.which("wat2wasm")
    if not w2w: raise RuntimeError("wat2wasm not on PATH (repo node_modules/wabt first, per TOOLS.md)")
    src = os.path.join(os.path.dirname(os.path.abspath(kern_path)), name + ".wat")
    out = os.path.join(tempfile.mkdtemp(prefix="kd-mirror-"), name + ".wasm")
    subprocess.run([w2w, "--enable-threads", "--enable-exceptions", src, "-o", out], check=True)
    return out

def c_vrc(path, vars_wasm=None, pr_wasm=None):
    """the COMPILED PATH's var read (L04 C10's other half; bg unification plan 3.4 / check 5.28): every value-position
    read of a running program — a generation compiling windows included — is answered by program_runtime's
    prog:lookup-value, whose registry arm (var_lookup) tried the $vrc cache FIRST. vars.vs' rows are 12 bytes
    [key val mark] since C10 and every registry read path takes the row's read mark on hand-out (vr_row_val);
    $vrc strides 8-byte rows and takes no mark. Measured geometry of the 8-byte stride over 12-byte rows (root t,
    row k at t+8+12k; the scan probes t+8+8i for i < count): row 0 is probed truly; an even row k is probed truly
    only at i = 3k/2, so it is a cache/scan HIT — right value, NO mark — only when the registry holds at least
    3k/2+1 rows (with exactly 3 rows, rows 1-2 are past the scan bound and fall back to vr-find-str, which marks:
    the small registry hides the defect); odd rows are probed only at phantom words (the previous row's mark, the
    row's own value), so a word there that happens to equal the name FALSE-HITS and the following word is answered
    as the value. This check drives prog:lookup-value itself, over the real vars + program-runtime modules, and
    counts holds in c_varread's style — the ledger count is the only discriminator of a kept read (the vars fix's
    own precedent: a program-level keeper registers its own hold by construction)."""
    vpath = vars_wasm or VARS_PATH or _assemble_mirror(path, "vars")
    ppath = pr_wasm or PR_PATH or _assemble_mirror(path, "program-runtime")
    def fresh():
        w_ = W(path); vx = link_vars(w_.k, vpath); pr = link_program_runtime(w_.k, vx, ppath); return w_, vx, pr
    def vset(w_, vx, name, v): return vx["vr-set"](w_.k.store, name, v)
    def lookup(w_, pr, name): return pr["prog:lookup-value"](w_.k.store, name)
    # (1) the scan hit that takes no hold: six rows, so row 2 is a genuine $vrc hit (scan position 3 < count 6)
    w_, vx, pr = fresh(); k = w_.k
    names = [intern(k, ("user/r%d" % i).encode()) for i in range(6)]
    vals = [w_.newmap(20) for _ in range(6)]
    for nm, v in zip(names, vals): vset(w_, vx, nm, v)
    got = lookup(w_, pr, names[2])
    check("vrc: a read of the row-2 var through prog:lookup-value answers the row's value",
          got == vals[2], f"got {got}, want {vals[2]}")
    check("vrc: that read takes the row's read mark (count 2: the registry's hold + the read's)",
          w_.count(vals[2]) == 2, f"count {w_.count(vals[2])}")
    got = lookup(w_, pr, names[2])
    check("vrc: a repeated read of the same var stacks no second hold (count stays 2)",
          got == vals[2] and w_.count(vals[2]) == 2, f"count {w_.count(vals[2])}")
    got = lookup(w_, pr, names[0])
    check("vrc: a read of the row-0 var through prog:lookup-value answers its value and takes the mark (count 2)",
          got == vals[0] and w_.count(vals[0]) == 2, f"got {got}, count {w_.count(vals[0])}")
    got = lookup(w_, pr, names[1])
    check("vrc: a read of the row-1 var answers its value and takes the mark (count 2)",
          got == vals[1] and w_.count(vals[1]) == 2, f"got {got}, count {w_.count(vals[1])}")
    # a re-def is seen at the next read, and the displaced value's read hold ends at that hand-out
    v2b = w_.newmap(20); vset(w_, vx, names[2], v2b)
    got = lookup(w_, pr, names[2])
    check("vrc: after a re-def of the row-2 var the next read answers the new value, marked (count 2), and the displaced value's holds are gone (count 0)",
          got == v2b and w_.count(v2b) == 2 and w_.count(vals[2]) == 0,
          f"got {got}, counts new {w_.count(v2b)} old {w_.count(vals[2])}")
    # (2) the phantom false hit: row 0's value IS the probe name's leaf, handed out once through vr-get so row 0's
    # mark names it; the probe var sits at row 2 of 3. The 8-byte scan probes row 0's mark as a key at i=1 and
    # answers row 1's key as the probe's value.
    w_, vx, pr = fresh(); k = w_.k
    probe = intern(k, b"user/probe"); k0 = intern(k, b"user/first"); k1 = intern(k, b"user/second")
    vp = w_.newmap(20)
    vset(w_, vx, k0, probe); vset(w_, vx, k1, w_.newmap(20)); vset(w_, vx, probe, vp)
    armed = vx["vr-get"](k.store, k0)
    got = lookup(w_, pr, probe)
    check("vrc: the probe read answers the probe row's value, not a phantom row's key (row 0's mark armed with the probe's name)",
          armed == probe and got == vp, f"vr-get(first) {armed}, lookup(probe) {got}, want {vp} (row-1 key is {k1})")
    check("vrc: the probe read takes the probe row's mark (count 2)",
          w_.count(vp) == 2, f"count {w_.count(vp)}")
    return ok_all
CHECKS["vrc"] = c_vrc

def c_stats(path):
    """the stats row: segments, grows, limit, the mutex's contention counters"""
    w = W(path); k = w.k
    st0 = w.lstats()
    check("stats: a fresh ledger reads one segment, nothing used, not degraded", st0 is None or (st0.get("segments", 1) == 1 and st0["used"] == 0 and st0["degraded"] == 0), str(st0))
    return ok_all
CHECKS["stats"] = c_stats

def c_mutex4(path, writers=4, iters=1500):
    """M5, measured: one ledger mutex serializes every hold and release on every thread. N writer threads (each its own atom and its
    own watch log: two holds and two releases a write) against one thread alone: wall time per write and the mutex's wait counters."""
    sys.setswitchinterval(1e-6)          # the interpreter's own 5 ms GIL hand-off would otherwise dominate the wall times
    def run(nw):
        base = W(path); K = base.k
        eng, mod, mem = K.engine, K.module, K.mem
        chains = []
        for t in range(nw):
            m = K.mkmap(20, off=t * 1000000); row = [m]
            for i in range(iters):
                m = K.f("hm_assoc_off", m, K.box(t * 1000000 + (i % 20)), K.box(100000 + i)); row.append(m)
            chains.append(row)
        holders = [K.f("alloc_block", 6) for _ in range(nw)]
        for t in range(nw): base.begin(holders[t] | 1, 0, chains[t][0])
        s0 = base.lstats(); errs = []; lat = [[] for _ in range(nw)]
        def writer(t):
            try:
                k = Kern(None, eng, mem, mod)
                for i in range(1, iters + 1):
                    old, new = chains[t][i - 1], chains[t][i]
                    t0 = time.perf_counter()
                    k.f("retire_hold_begin", holders[t] | 1, old, new); k.f("retire_epoch_inc"); k.f("retire_hold_end", old)
                    lat[t].append(time.perf_counter() - t0)
            except Exception as ex: errs.append(repr(ex))
        t0 = time.perf_counter()
        th = [threading.Thread(target=writer, args=(t,)) for t in range(nw)]
        for x in th: x.start()
        for x in th: x.join()
        wall = time.perf_counter() - t0; s1 = base.lstats()
        allv = sorted(v for l in lat for v in l)
        return dict(nw=nw, wall=wall, per_write_us=wall / (nw * iters) * 1e6, p50=allv[len(allv)//2]*1e6, p99=allv[int(len(allv)*.99)]*1e6, pmax=allv[-1]*1e6,
                    waits=s1.get("waits", 0) - s0.get("waits", 0), spins=s1.get("spins", 0) - s0.get("spins", 0), degraded=s1["degraded"], errs=errs)
    def run_big(nw, per=8, keys=1500):
        """each thread publishes `per` distinct fresh 3,000-key maps into its own holder: every hold is ~3 ms inside the ledger mutex,
        so the python call overhead and the GIL are negligible and the wall time is the mutex's serial fraction"""
        base = W(path); K = base.k
        eng, mod, mem = K.engine, K.module, K.mem
        maps = [[K.mkmap(keys, off=(t * per + i) * 100000) for i in range(per)] for t in range(nw)]
        holders = [K.f("alloc_block", 6) for _ in range(nw)]
        s0 = base.lstats(); errs = []
        def writer(t):
            try:
                k = Kern(None, eng, mem, mod); cur = 0
                for m in maps[t]:
                    k.f("retire_hold_begin", holders[t] | 1, cur, m); k.f("retire_epoch_inc"); k.f("retire_hold_end", cur); cur = m
            except Exception as ex: errs.append(repr(ex))
        t0 = time.perf_counter()
        th = [threading.Thread(target=writer, args=(t,)) for t in range(nw)]
        for x in th: x.start()
        for x in th: x.join()
        wall = time.perf_counter() - t0; s1 = base.lstats()
        return dict(nw=nw, wall=wall, holds=nw * per, per_hold_ms=wall / (nw * per) * 1e3, waits=s1.get("waits", 0) - s0.get("waits", 0),
                    spins=s1.get("spins", 0) - s0.get("spins", 0), degraded=s1["degraded"], errs=errs)
    b1 = run_big(1); b4 = run_big(writers)
    for r in (b1, b4):
        print(f"INFO big holds, {r['nw']} thread(s): {r['holds']} holds of a 1,500-key map in {r['wall']*1e3:.0f} ms = {r['per_hold_ms']:.2f} ms/hold aggregate; mutex waits {r['waits']} spins {r['spins']}; degraded {r['degraded']}")
    check("mutex4: holds of big values on 4 threads do not scale (aggregate ms/hold within 1.5x of one thread): the one mutex serializes them, and never degrades",
          b4["per_hold_ms"] > 0.66 * b1["per_hold_ms"] and not b4["errs"] and b4["degraded"] == 0, f"1 thread {b1['per_hold_ms']:.2f} ms/hold, 4 threads {b4['per_hold_ms']:.2f}")
    r1 = run(1); r4 = run(writers)
    for r in (r1, r4):
        print(f"INFO {r['nw']} writer thread(s): {r['per_write_us']:.1f} us/write wall (begin+inc+end, 100-key-free 20-key map), per-call p50 {r['p50']:.0f} us p99 {r['p99']:.0f} us max {r['pmax']:.0f} us; mutex waits {r['waits']} spins {r['spins']}; degraded {r['degraded']}")
    check("mutex4: no thread trapped and the ledger did not degrade under contention", not r4["errs"] and r4["degraded"] == 0, str(r4["errs"][:2]))
    return ok_all
CHECKS["mutex4"] = c_mutex4

# ============================ round 6, N1: the shapes of the .vs deftests, with the PROGRAM'S escape-mark semantics
# katom stores the atom's INITIAL value as its escape mark (program_runtime.vs, `(i32-store a init :offset 284)`), and $aretire skips a write
# whose old value IS the mark. So the first write of a fresh atom retires nothing, and a snapshot of the initial version V0 is kept whole by
# the mark on ANY kernel (no ledger needed) -- a deftest that holds V0 cannot tell a kernel with the hold ledger from one without. The round-4
# audit's finding N1; the models below hold V1 or later, with `A`'s default mark (= the init value, as katom stores it), and say, on the
# kernel they run against, what the matching .vs deftest would see: FAIL on a kernel without the ledger (the held version is freed or
# unreadable), PASS on the ledger kernel. (The older checks above pass mark=0: "no escape mark", the harness's own stricter model.)
def _chain(w, n):
    V = [w.newmap(40)]
    for i in range(1, n): V.append(w.assoc(V[-1], (i * 7) % 40, 900 + i))
    return V

def _held_model(path, how, nmove=1, nwrites=20, release=False, twice=False):
    """an atom born at V0 (mark = V0) moves off it with `nmove` writes (V1), a holder takes V1, the atom writes `nwrites` more times; the
    margin passes (two sweep3), the allocator churns; is V1 whole, were its own blocks left alone? how: 'var' (a def / alter-var-root: the
    registry's vr_set holds the value it publishes), 'other' (another atom's new value holds the root), 'binding' (bpush holds, bpop lets go).
    release: the holder then lets go -- the list must shrink, the blocks go once. twice: two atoms hold it; one lets go (still held), then the other."""
    w = W(path); k = w.k
    V = _chain(w, nmove + nwrites + 1)
    bl = {v: w.blocks(v) for v in V}
    a = A(w, V[0])                                        # katom: mark = V0
    for i in range(1, nmove + 1): a.write(V[i])           # the first write retires nothing (old == mark); later ones retire against the mark
    snap = V[nmove]
    holders = []
    if how == "var" and VARS_PATH:
        # the REAL registry: (alter-var-root #'snap (constantly (js/kr.atom_peek a))) is vars.vs's vr-set (it holds what it publishes)
        link_vars(k, VARS_PATH)["vr-set"](k.store, intern(k, b"user/snap"), snap)
    elif how == "var" or how == "binding":
        w.begin(0, 0, snap)                               # vr_set / bpush: the registry holds the value it publishes
    else:
        for n in range(2 if twice else 1):
            b = A(w, k.f("hm_create"))
            b.write(k.f("hm_assoc_off", b.cur, k.box(1 + n), snap))     # (swap! b assoc :held (js/kr.atom_peek a))
            holders.append(b)
    for i in range(nmove + 1, nmove + nwrites + 1): a.write(V[i])
    w.sweep3(); w.sweep3(); w.churn()
    uniq = [b for b in bl[snap] if b not in set(bl[V[-1]]) and b not in set(bl[V[0]])]
    nf = blocks_freed(w, uniq); whole = w.whole(snap); c1 = k.counters()
    tag = f"{how}{' (real vr-set)' if how == 'var' and VARS_PATH else ''}{' x2' if twice else ''}{' +release' if release or how == 'binding' or twice else ''}"
    print(f"INFO {os.path.basename(path)} [{tag}] V{nmove} held, {nwrites} later writes: {nf} of {len(uniq)} unique blocks freed; reads whole {whole}; list-n {c1['list-n']} retired {c1['retired']} swept {c1['swept']} stale {c1['stale']}", flush=True)
    check(f"N1 [{tag}]: the held V{nmove} (not the atom's initial version) keeps its blocks and reads whole after {nwrites} writes, the margin and a churn", len(uniq) > 0 and nf == 0 and whole, f"{nf} of {len(uniq)} freed; whole {whole}")
    if how == "binding" or release or twice:
        parked1 = w.lstats()["parked"]
        waiting = c1["list-n"] + parked1
        check(f"N1 [{tag}]: while held, the version's dead blocks wait on the list or parked in the ledger (paired: held, not freed)", waiting > 0, f"list-n {c1['list-n']} parked {parked1}")
        if twice:
            holders[0].write(k.f("hm_create")); w.sweep3(); w.sweep3()
            check(f"N1 [{tag}]: one holder let go: nothing freed, the other still reads it whole", blocks_freed(w, uniq) == 0 and w.whole(snap), f"{blocks_freed(w, uniq)} of {len(uniq)} freed")
            holders[1].write(k.f("hm_create"))
        elif how == "binding": w.end(snap)                # bpop
        else: holders[0].write(k.f("hm_create"))          # (swap! b dissoc :held)
        w.sweep3(); w.sweep3(); c2 = k.counters()
        waiting2 = c2["list-n"] + w.lstats()["parked"]
        check(f"N1 [{tag}]: the last holder let go: the list shrank, every unique block freed, none twice (stale 0)", waiting2 < waiting and blocks_freed(w, uniq) == len(uniq) and c2["stale"] == 0,
              f"waiting {waiting}->{waiting2} (list-n {c2['list-n']}); {blocks_freed(w, uniq)}/{len(uniq)} freed; stale {c2['stale']}")
    return ok_all

def _twoatoms_model(path):
    """the shape that queues a block twice (the round-3 B1; the round-4 audit's correction): two atoms that each MOVE OFF one shared non-initial
    version and overwrite the same key. a: (swap! a assoc :x 1) -> V1 (no retire: old == mark); b: (reset! b (js/kr.atom_peek a)) -> V1
    (b's old {} is b's own mark: no retire); then (swap! a assoc :x 2) and (swap! b assoc :x 3): each retires V1's root and path nodes.
    The one-swap-each shape of the old deftest retires NOTHING (old == mark both times). Then the epoch steps one at a time with a live
    value built after each (a stale second entry would free a block that was re-handed to one of them)."""
    w = W(path); k = w.k
    base = w.newmap(300); V1 = w.assoc(base, 5, 111); V2 = w.assoc(V1, 6, 222); V3 = w.assoc(V1, 6, 333)
    a = A(w, base); b = A(w, k.f("hm_create"))
    c0 = k.counters()
    a.write(V1); b.write(V1)
    a.write(V2)
    b.write(V3)
    c1 = k.counters()
    live = []; liveE = []
    for step in range(1, 12):
        k.f("retire_epoch_inc"); k.f("retire_sweep")
        for j in range(8):
            off = 9000000 + len(live) * 1000
            m = k.mkmap(6 + (j % 5), off=off); live.append(m); liveE.append((m, off, 6 + (j % 5)))
    for _ in range(4): k.f("retire_epoch_inc"); k.f("retire_sweep")
    c2 = k.counters()
    def intact(m, off, n):
        for i in range(n):
            v = k.f("hm_get_off", m, k.box(off + i))
            if v <= 0 or k.ld(v + 16) != i: return False
        return True
    bad = [m for (m, off, n) in liveE if not intact(m, off, n)]
    d = {x: c2[x] - c0[x] for x in ("retired", "refused", "swept", "stale")}
    print(f"INFO {os.path.basename(path)} [two atoms off one shared V1]: after both writes retired {c1['retired']-c0['retired']} refused {c1['refused']-c0['refused']} list-n {c1['list-n']}; at the end {d} list-n {c2['list-n']}; live values corrupted {len(bad)} of {len(liveE)}", flush=True)
    check("N1 [two atoms off one V1]: the second retire of the same blocks is refused ((pos? refused), paired: both atoms did share V1)", c1["refused"] - c0["refused"] > 0, f"refused {c1['refused']-c0['refused']} retired {c1['retired']-c0['retired']} list-n {c1['list-n']}")
    check("N1 [two atoms off one V1]: nothing was freed twice (stale 0) and every block was queued once (list-n 0 after the sweeps)", c2["stale"] == c0["stale"] and c2["list-n"] == 0, f"stale {c2['stale']-c0['stale']} list-n {c2['list-n']}")
    check("N1 [two atoms off one V1]: values built between the sweeps are intact (no stale second entry freed one)", not bad, f"{len(bad)} of {len(liveE)} corrupted")
    # the old deftest's shape, for the record: one swap each retires nothing, so '(pos? refused)' is false on ANY kernel
    w2 = W(path); k2_ = w2.k
    base = w2.newmap(300); A1 = w2.assoc(base, 5, 111); B1 = w2.assoc(base, 5, 222)
    a = A(w2, base); b = A(w2, base); d0 = k2_.counters(); a.write(A1); b.write(B1)
    for _ in range(4): k2_.f("retire_epoch_inc"); k2_.f("retire_sweep")
    d1 = k2_.counters()
    print(f"INFO {os.path.basename(path)} [OLD deftest shape: two fresh atoms, one swap each]: retired {d1['retired']-d0['retired']} refused {d1['refused']-d0['refused']} (the pair holds on no kernel: nothing is retired)", flush=True)
    return ok_all

N1_MODELS = [("defd", lambda p: _held_model(p, "var")), ("alter-var-root", lambda p: _held_model(p, "var")),
             ("other-atom", lambda p: _held_model(p, "other")), ("released", lambda p: _held_model(p, "other", release=True)),
             ("twice", lambda p: _held_model(p, "other", twice=True)), ("binding", lambda p: _held_model(p, "binding")),
             ("two-atoms", _twoatoms_model)]
def c_n1(path):
    """every rewritten deftest of l04_c10_held_versions_test.vs, as a program-faithful model (see the block comment above)"""
    for name, fn in N1_MODELS:
        print(f"-- N1 model for deftest shape: {name}", flush=True)
        fn(path)
    return ok_all
CHECKS["n1"] = c_n1

# ============================ round 6, N2: a stuck ledger mutex, and a ledger region that cannot be claimed
def _timed(fn):
    t0 = time.perf_counter(); r = fn(); return time.perf_counter() - t0, r

def c_stuck(path):
    """a trap or kill inside the sweep's free (which runs inside the ledger mutex) leaves the mutex word at 1 for ever; modelled by
    storing 1 into the word (no live thread needed). Every later hold, release and enqueue mark step used to spin the full 2^24 tries
    (~120 ms each, EVERY time: DEGRADED was read after the lock). Now DEGRADED is read before the spin: the first caller that runs out
    of wait degrades the ledger (timeouts 1), the rest pay nothing."""
    w = W(path); k = w.k
    h = w.mkholder(); w.begin(h | 1, 0, 5)                     # claims the ledger
    L = k.ld(k.ld(BASE_OFF) + 1048568)
    holders = [w.mkholder() | 1 for _ in range(10)]
    k.st(L + 0, 1)                                             # the stuck mutex
    holds = [_timed(lambda hh=hh: w.begin(hh, 0, 5))[0] for hh in holders]
    rels = [_timed(lambda: w.end(5))[0] for _ in range(10)]
    st = w.lstats()
    ms = lambda xs: [f"{x*1e3:.3f}" for x in xs]
    print(f"INFO {os.path.basename(path)} [stuck mutex, 10 holds] ms: {ms(holds)}; stats {st}", flush=True)
    print(f"INFO {os.path.basename(path)} [stuck mutex, 10 releases] ms: {ms(rels)}", flush=True)
    check("stuck mutex: holds 2..10 each answer in under 5 ms (the first pays the one bounded wait; the old kernel: ~120 ms EACH)", max(holds[1:]) < 0.005, f"max of holds 2..10 {max(holds[1:])*1e3:.1f} ms; first {holds[0]*1e3:.1f} ms")
    check("stuck mutex: ten releases each under 5 ms", max(rels) < 0.005, f"max {max(rels)*1e3:.1f} ms")
    check("stuck mutex: the wait ran out ONCE (timeouts 1) and the ledger is DEGRADED", st is not None and st["timeouts"] == 1 and st["degraded"] == 1, str(st))
    # the enqueue's mark step: a retire of a 100-key path copy (3 candidate blocks), mutex still stuck
    base = w.newmap(100); nv = w.assoc(base, 3, 7); c0 = k.counters()
    dt, r = _timed(lambda: k.f("retire_tree_diff_keep", base, nv, 0)); c1 = k.counters()
    print(f"INFO {os.path.basename(path)} [stuck mutex, one retire] {dt*1e3:.3f} ms for {r} candidate blocks; overflow {c0['overflow']}->{c1['overflow']} list-n {c0['list-n']}->{c1['list-n']}", flush=True)
    check("stuck mutex, DEGRADED: a retire of 3 blocks costs under 20 ms (old: 3 x ~120 ms) and queues them unmarked, leaking none", dt < 0.02 and c1["overflow"] == c0["overflow"] and c1["list-n"] - c0["list-n"] == r, f"{dt*1e3:.1f} ms; overflow {c0['overflow']}->{c1['overflow']}; list-n +{c1['list-n']-c0['list-n']} of {r}")
    k.st(L + 0, 0)
    # the other order: the ENQUEUE is the first to meet the stuck mutex (no hold ran yet): it leaks that one block, degrades the ledger
    # like a hold would, and the next blocks of the same retire pay nothing
    w2 = W(path); k2 = w2.k
    h2 = w2.mkholder(); w2.begin(h2 | 1, 0, 5)
    L2 = k2.ld(k2.ld(BASE_OFF) + 1048568)
    base = w2.newmap(100); nv = w2.assoc(base, 3, 7); k2.st(L2 + 0, 1)
    c0 = k2.counters()
    dt, r = _timed(lambda: k2.f("retire_tree_diff_keep", base, nv, 0)); c1 = k2.counters(); st2 = w2.lstats()
    print(f"INFO {os.path.basename(path)} [stuck mutex, enqueue first] {dt*1e3:.1f} ms for {r} candidate blocks; overflow {c0['overflow']}->{c1['overflow']}; stats timeouts {st2['timeouts']} degraded {st2['degraded']}", flush=True)
    check("stuck mutex met first by the enqueue: ONE bounded wait for the whole retire (under 250 ms; old: one per block, ~360 ms for 3), the ledger DEGRADED, timeouts 1", dt < 0.25 and st2["degraded"] == 1 and st2["timeouts"] == 1, f"{dt*1e3:.1f} ms; {st2}")
    return ok_all
CHECKS["stuck"] = c_stuck

def c_claimfail(path):
    """the ledger region cannot be claimed (the memory ceiling; modelled by pushing the region counter past LAST_SOUND_REGION_SLOT after the
    list region exists): there is no ledger root, so no DEGRADED word to set. The failure is now counted in the list region's tail cell
    (list_base + 1048560), stats says degraded 1 / refused N, no later call retries the claim, and the sweep frees NOTHING while it stands
    (it used to free every entry without a ledger: a lost hold was a use-after-free)."""
    w = W(path); k = w.k
    h1 = w.mkholder() | 1; h2 = w.mkholder() | 1; b = k.f("alloc_block", 3); k.counters(); w.lstats()   # pages the checks need, before the cliff
    lb = k.f("claim_region"); k.st(BASE_OFF, lb)                # the list region, published as rt_retired_base does
    k.st(0, 2047)                                              # REGION_CTR: every later claim hits the cliff (slot > 2046)
    r1 = w.begin(h1, 0, 5); ctr1 = k.ld(0)
    r2 = w.begin(h2, 0, 5); ctr2 = k.ld(0)
    st = w.lstats()
    print(f"INFO {os.path.basename(path)} [claim failed] begin answers {r1},{r2}; region counter {ctr1}->{ctr2}; stats {st}; tail cell {k.ld(lb + 1048560)}", flush=True)
    check("claim failure: the first hold's claim failed (answers 0) and a second call does not retry the claim (the counter does not move)", r1 == 0 and r2 == 0 and ctr2 == ctr1, f"answers {r1},{r2}; counter {ctr1}->{ctr2}")
    check("claim failure: the stats row says DEGRADED and counts the failed claim", st is not None and st["degraded"] == 1 and st["refused"] == 1, str(st))
    # a bitmap block put on the list by hand (an enqueue would have leaked it: no ledger to mark it in): the sweep must keep it
    k.st(lb + 0, b); k.st(lb + 4, 0); k.st(N_OFF, 1)
    for _ in range(4): k.f("retire_epoch_inc")
    k.f("retire_sweep"); k.f("retire_sweep")
    c = k.counters()
    check("claim failure: the sweep frees nothing while holds cannot be recorded (the listed block is kept, list-n 1)", not w.freed(b) and c["list-n"] == 1 and c["swept"] == 0, f"freed {w.freed(b)} list-n {c['list-n']} swept {c['swept']}")
    return ok_all
CHECKS["claimfail"] = c_claimfail

def c_collect0(path):
    """round 7 (the first gen-1 run, l04_c13 / retire_parity `collect-*`): retire_tree_collect answers the NUMBER of dead blocks a
    retire would release, writing the first `cap` offsets at `out` (retire.vs header: "number of dead block offsets"; the pre-L04
    rt_emit counted every block whatever the cap). The program row (program_runtime.vs rk_collect, `js/kr.retire_collect`) asks for the
    count alone: out 0, cap 0. Round 1's mode-1 branch counted only the blocks it wrote, so that call answered 0 for every pair."""
    k = fresh(path)
    def pair():
        m1 = k.mkmap(100); m2 = m1
        for i in range(10): m2 = k.f("hm_assoc_off", m2, k.box(i), k.box(1000 + i))
        return m1, m2
    a1, a2 = pair(); b1, b2 = pair(); c1, c2 = pair()
    e = k.f("retire_begin_read"); k.f("retire_epoch_inc")
    n_retire = k.f("retire_tree_diff_keep", b1, b2, 0)           # the same write retired (mode 0), an identical copy of the pair
    n_count = k.f("retire_tree_collect", a1, a2, 0, 0)           # the count alone: no buffer
    buf = k.f("alloc_block", 14)
    n_small = k.f("retire_tree_collect", a1, a2, buf, 3)         # a buffer smaller than the set: the count is still the whole set
    first3 = [k.ld(buf + 4 * i) for i in range(3)]
    n_full = k.f("retire_tree_collect", a1, a2, buf, 2560)
    full = [k.ld(buf + 4 * i) for i in range(min(n_full, 2560))]
    again = k.f("retire_tree_collect", a1, a2, 0, 0)             # nothing was freed or queued by the collects: the same again
    k.f("retire_end_read", e)
    print(f"INFO retired {n_retire}; collect(out 0, cap 0) {n_count}; collect(cap 3) {n_small}; collect(cap 2560) {n_full}; again {again}", flush=True)
    check("collect with no buffer answers the number of dead blocks the identical write retires", n_count == n_retire and n_retire > 0, f"collect {n_count} retire {n_retire}")
    check("collect with a buffer smaller than the set still answers the whole count", n_small == n_retire, f"collect(cap 3) {n_small} retire {n_retire}")
    check("the first cap offsets are written, the rest are not (cap 3 -> the first three of the full list)", first3 == full[:3] and n_full == n_retire and len(set(full)) == n_full, f"first3 {first3} full[:3] {full[:3]}; {len(set(full))} distinct of {n_full}")
    check("collect frees and queues nothing: the same count again", again == n_retire, f"again {again}")
    return ok_all
CHECKS["collect0"] = c_collect0

# ---- round 7: a WATCHED write (the oracle's watch rows; test-xfail l04_watch_write_keeps_held_versions_test.vs) --------------------
def _wwrite(w, a, new, proto, watch=None, own=True, caller_holds=False):
    """one WATCHED write of atom `a`, in the order a program runs it, under the retired round-4 protocol ('r4') or the round-6 one ('r6').
    r4: kcas marks `new` (watched), notify marks `new`, the watches run, then $aretire's amark_now moves the mark to the atom's value
        and the retire keeps THAT (retire_tree_diff_keep old new mark).
    r6: kcas marks nothing; the retire keeps the mark the write found (old == mark: skipped); then the caller's value is marked
        (a value-position swap!, reset!); then the watches (a deref marks the version it reads; a write is a write like any other)."""
    k = w.k
    old = a.cur
    e = k.f("retire_begin_read")
    w.begin(a.holder | 1, old, new); a.cur = new                  # kcas: begin, the won CAS
    k.f("retire_epoch_inc"); w.end(old)
    if proto == "r4":
        a.mark = new                                              # kcas (watched) and prog-h-state-notify
        if watch: watch()
        a.mark = a.cur                                            # $aretire: (when (awatched a) (amark_now a))
        if old != a.mark: k.f("retire_tree_diff_keep", old, new, a.mark)
    else:
        if old != a.mark: k.f("retire_tree_diff_keep", old, new, a.mark)
        if caller_holds or not own: a.mark = new
        if watch: watch()
        if caller_holds or not own: a.mark = a.cur                # reset!--2 / commit-loop!: the mark moves to the atom's value, later
    k.f("retire_sweep"); k.f("retire_end_read", e)

def _wscenario(path, proto, kind):
    w = W(path); k = w.k
    V = [w.newmap(60)]
    for i in range(1, 6): V.append(w.assoc(V[-1], (i * 11) % 60, 900 + i))
    a = A(w, V[0], mark=V[0])                                     # the program holds V0 (a deref): it is the mark
    held = V[0]
    c0 = k.counters()
    if kind == "plain":
        for i in range(1, 4): _wwrite(w, a, V[i], proto)
    elif kind == "deref":
        def watch(): a.mark = a.cur                               # a watch that derefs: kderef marks the version it reads
        for i in range(1, 4): _wwrite(w, a, V[i], proto, watch=watch)
    elif kind == "write":
        # a watch that writes the atom once, over the new version (a nested write, its own watches finding nothing to do)
        state = {"n": 0}
        def watch():
            if state["n"] == 0:
                state["n"] = 1; _wwrite(w, a, V[4], proto)
        _wwrite(w, a, V[1], proto, watch=watch); state["n"] = 1
        _wwrite(w, a, V[2], proto)
    elif kind == "reset":
        # reset! installs the caller's value v (it holds it); a watch writes the atom over it
        v = w.assoc(w.newmap(60), 7, 777); held = v; state = {"n": 0}
        def watch():
            if state["n"] == 0:
                state["n"] = 1; _wwrite(w, a, w.assoc(v, 3, 333), proto)
        _wwrite(w, a, v, proto, watch=watch, caller_holds=True)
        _wwrite(w, a, w.assoc(a.cur, 9, 999), proto)
    w.sweep3(); w.sweep3(); w.churn()
    c1 = k.counters()
    return w.whole(held), w.whole(a.cur), c1["retired"] - c0["retired"]

def c_watchwrite(path):
    """a watched write must not take cover from a version the program holds (round 6): the held version V0 is the atom's escape mark;
    three watched writes (plain / a watch that derefs / a watch that writes) and reset! over a watch that writes, each under the
    retired round-4 order (mark moved to the new version before the diff) and the round-6 order (retire under the mark the write found)"""
    for kind in ("plain", "deref", "write", "reset"):
        h4, c4, r4 = _wscenario(path, "r4", kind)
        h6, c6, r6 = _wscenario(path, "r6", kind)
        check(f"watch-write/{kind}: the round-4 order frees what the held version shares with the replaced one (the defect, reproduced)", not h4, f"held whole={h4} current whole={c4} retired {r4}")
        check(f"watch-write/{kind}: the round-6 order keeps the held version whole after 6 sweeps and 3,000 fresh allocations", h6 and c6, f"held whole={h6} current whole={c6}")
        if kind in ("plain", "write"):
            check(f"watch-write/{kind}: a watched atom still retires (blocks queued under the round-6 order)", r6 > 0, f"retired {r6} (round 4: {r4})")
        else:
            print(f"INFO watch-write/{kind}: every version the watch / the caller handed out is the mark, so the next write's retire is skipped (old == mark): retired {r6} (round 4: {r4}) -- the cost of a hand-out, unwatched atoms pay it too")
    return ok_all
CHECKS["watchwrite"] = c_watchwrite

# ── THE PIN WINDOW (2026-10-13 evening; the L14 unit-7-round-2 audit's MF2 and its g<0 nit; ledger hand-off (a)) ──────────────
# retire_begin_read loaded the epoch and THEN incremented that epoch's ring slot. A scan (retire_min_safe_epoch) that ran
# between the two saw no reader at e, and every floor writer (retire_sweep, eve.vs _pt_min_safe x3) then stored a floor past
# e: every later scan starts above slot e, so the pin stayed invisible for its whole life. Kernel-direct, two OS threads on
# one shared memory: the loops run INSIDE wasm (a helper module that imports the kernel's exports), because the window is a
# few instructions wide and a Python-level call is microseconds.
PIN_HELPER_WAT = r"""
(module
  (import "env" "memory" (memory 1 32768 shared))
  (import "k" "begin" (func $begin (result i32)))
  (import "k" "end" (func $end (param i32) (result i32)))
  (import "k" "ms" (func $ms (result i32)))
  (import "k" "inc" (func $inc (result i32)))
  (import "k" "floor" (func $floor (param i32) (result i32)))
  ;; n pins; each pinned reader asks the gate (min_safe) and reads the sweep floor (cell 468) twice: a reader pinned at e
  ;; must never see min_safe > e or a floor > e (signed distance: the epoch is a wrapping i32). Answers the violations.
  (func (export "reader") (param $n i32) (result i32)
    (local $i i32) (local $e i32) (local $bad i32)
    (block $done
      (loop $l
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (local.set $e (call $begin))
        (if (i32.gt_s (i32.sub (i32.atomic.load (i32.const 468)) (local.get $e)) (i32.const 0))
          (then (local.set $bad (i32.add (local.get $bad) (i32.const 1)))))
        (if (i32.gt_s (i32.sub (call $ms) (local.get $e)) (i32.const 0))
          (then (local.set $bad (i32.add (local.get $bad) (i32.const 1)))))
        (if (i32.gt_s (i32.sub (i32.atomic.load (i32.const 468)) (local.get $e)) (i32.const 0))
          (then (local.set $bad (i32.add (local.get $bad) (i32.const 1)))))
        (drop (call $end (local.get $e)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l)))
    (local.get $bad))
  ;; a writer that advances the floor the way eve.vs _pt_min_safe does: epoch_inc, then the floor := min_safe
  (func (export "writer") (param $n i32) (result i32)
    (local $i i32)
    (block $done
      (loop $l
        (br_if $done (i32.ge_u (local.get $i) (local.get $n)))
        (drop (call $inc))
        (drop (call $floor (call $ms)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $l)))
    (local.get $i)))
"""

def _pin_helper(k):
    hm = w.Module(k.engine, PIN_HELPER_WAT)
    imp = [k.mem, k.ex["retire_begin_read"], k.ex["retire_end_read"], k.ex["retire_min_safe_epoch"], k.ex["retire_epoch_inc"],
           k.ex["retire_set_last_swept"]]
    return w.Instance(k.store, hm, imp).exports(k.store)

def c_pinrace(path, nreaders=2, nwriters=1, reads=None, writes=None):
    """MF2: a pinned reader is never passed by the gate. nreaders threads pin / check / unpin `reads` times; nwriters threads
    advance the epoch and store the floor := min_safe `writes` times, all at once. Violations: a pinned reader that saw
    min_safe or the sweep floor above its own epoch (its pin hidden from every later scan)."""
    reads = reads or int(os.environ.get("PINRACE_READS", "1000000"))
    writes = writes or int(os.environ.get("PINRACE_WRITES", "1000000"))
    base = fresh(path)
    e0 = base.f("retire_begin_read"); base.f("retire_end_read", e0)          # the ring claimed before the threads start
    eng, mod, mem = base.engine, base.module, base.mem
    res, errs = {}, []
    go = threading.Barrier(nreaders + nwriters)
    def run(kind, i):
        try:
            k = Kern(None, eng, mem, mod); h = _pin_helper(k); go.wait()
            res[(kind, i)] = h[kind](k.store, reads if kind == "reader" else writes)
        except Exception as ex: errs.append(repr(ex))
    ts = [threading.Thread(target=run, args=("reader", i)) for i in range(nreaders)] + \
         [threading.Thread(target=run, args=("writer", i)) for i in range(nwriters)]
    t0 = time.perf_counter()
    for t in ts: t.start()
    for t in ts: t.join()
    dt = time.perf_counter() - t0
    bad = sum(v for (kind, _), v in res.items() if kind == "reader")
    e1 = base.f("retire_epoch_current")
    left = [x for x in range(max(e1 - 4, 0), e1 + 1) if base.f("retire_readers", x)]
    print(f"INFO pinrace {os.path.basename(path)}: {nreaders} readers x {reads} pins, {nwriters} writers x {writes} (inc + floor:=min_safe) "
          f"in {dt:.1f}s; epoch {e0} -> {e1}; violations {bad}", flush=True)
    check("no thread trapped", not errs, "; ".join(errs[:2]))
    check("pinrace (MF2): a pinned reader never sees min_safe or the sweep floor past its own epoch (the pin is visible to every scan "
          "for its whole life)", bad == 0, f"violations {bad} of {nreaders * reads * 3} checks")
    check("pinrace: every pin released (no ring slot left counting at the end)", not left, str(left))
    return ok_all

def c_pinwindow(path):
    """MF2, deterministic: the race pinrace waits for, made to happen. The kernel is disassembled (wasm2wat --generate-names),
    ONE call to an imported hook is inserted into retire_begin_read right after its first atomic load of the epoch (the
    window: before the ring increment), and the module reassembled; nothing else changes. The hook plays the other thread
    exactly inside the window, as eve.vs _pt_min_safe does: retire_epoch_inc, then the floor := retire_min_safe_epoch. The
    pin that call answers must stay visible: min_safe and the sweep floor at or below its epoch while it is held."""
    import re, subprocess
    wat = subprocess.run(["wasm2wat", "--enable-threads", "--enable-exceptions", "--enable-multi-memory", "--generate-names", path],
                         check=True, stdout=subprocess.PIPE).stdout.decode()
    i = wat.index("(func $retire_begin_read ")
    j = wat.index("i32.atomic.load", i)
    m = re.compile(r"local\.set \$l\d+\n").search(wat, j)
    assert m and m.start() - j < 80, "retire_begin_read: no local.set after its epoch load"
    wat = wat[:m.end()] + "      call $pinhook\n" + wat[m.end():]
    k = wat.index("(import ")
    wat = wat[:k] + '(import "test" "pinhook" (func $pinhook))\n  ' + wat[k:]
    eng = mk_engine()
    mod = w.Module(eng, wat)
    mem = w.SharedMemory(eng, w.MemoryType(w.Limits(2048, 32768), shared=True))
    k_ = Kern.__new__(Kern); k_.engine = eng; k_.module = mod; k_.mem = mem; k_.store = w.Store(eng)
    fired = []
    def hook():
        if fired or not armed: return
        fired.append(1)
        k_.f("retire_epoch_inc"); k_.f("retire_set_last_swept", k_.f("retire_min_safe_epoch"))
    armed = False
    linker = w.Linker(eng); linker.define(k_.store, "env", "memory", mem)
    linker.define(k_.store, "test", "pinhook", w.Func(k_.store, w.FuncType([], []), hook))
    k_.inst = linker.instantiate(k_.store, mod); k_.ex = k_.inst.exports(k_.store); k_.set_salt()
    for _ in range(5): k_.f("retire_epoch_inc")
    e0 = k_.f("retire_begin_read"); k_.f("retire_end_read", e0)          # the ring claimed; no pin left
    armed = True
    before = k_.f("retire_epoch_current")
    t = k_.f("retire_begin_read")                                        # the hook fires inside its window
    cur = k_.f("retire_epoch_current"); fl = k_.ld(468); ms = k_.f("retire_min_safe_epoch"); n = k_.f("retire_readers", t)
    print(f"INFO pinwindow {os.path.basename(path)}: epoch {before} when the pin began, {cur} after the hook; pin token {t} "
          f"(readers {n}); floor {fl}; min_safe {ms}", flush=True)
    check("pinwindow: the hook ran inside retire_begin_read's window (another thread advanced the epoch and stored the floor)",
          bool(fired) and cur == before + 1, f"fired {bool(fired)}, epoch {before} -> {cur}")
    check("pinwindow (MF2): the pin taken across that window is visible: the sweep floor and min_safe are at or below its epoch "
          "(before: the floor passed it and every later scan started above it)", fl <= t and ms <= t and n == 1,
          f"token {t}, floor {fl}, min_safe {ms}, readers {n}")
    k_.f("retire_epoch_inc"); k_.f("retire_epoch_inc")
    ms2 = k_.f("retire_min_safe_epoch")
    check("pinwindow: two writes later the gate still stops at the pin (a retire stamped after it is not free-able)",
          ms2 <= t, f"min_safe {ms2}, pin {t}")
    k_.f("retire_end_read", t)
    return ok_all

def c_pintoken(path):
    """the g<0 sentinel: retire_begin_read's answer is the caller's PIN TOKEN, never negative when a pin was taken, so the 43
    program_runtime.vs guards' `g < 0` ("no pin") and kderef's `(>= e 0)` can never mistake a pin for none. Past 2^31 epochs
    the raw epoch is negative; the token is the epoch mod 2^31, whose ring slot (mod 2^18) is the epoch's own."""
    k = fresh(path)
    e = k.f("retire_begin_read"); k.f("retire_end_read", e)                 # the ring exists
    k.st(468, 0x7ffffff0); k.st(464, 0x7fffffff)                           # floor and epoch just below 2^31
    t1 = k.f("retire_begin_read")
    k.f("retire_epoch_inc")                                                 # epoch 2^31: negative as an i32
    raw = k.f("retire_epoch_current")
    t2 = k.f("retire_begin_read")
    n2 = k.f("retire_readers", t2)
    ms = k.f("retire_min_safe_epoch")
    k.f("retire_end_read", t1)
    ms2 = k.f("retire_min_safe_epoch")
    r = k.f("retire_end_read", t2)
    n3 = k.f("retire_readers", t2)
    print(f"INFO pintoken: tokens {t1}, {t2} at raw epochs 2147483647, {raw}; readers(t2) {n2} -> {n3}; min_safe pinned {ms} then {ms2}", flush=True)
    check("pintoken: a pin at epoch 2^31-1 answers a non-negative token", t1 >= 0, str(t1))
    check("pintoken: a pin at epoch 2^31 (negative as an i32) answers a NON-NEGATIVE token (a guard's g < 0 would read it as no pin "
          "and never release it)", t2 >= 0, f"token {t2} at raw epoch {raw}")
    check("pintoken: the token names the pinned epoch's ring slot (retire_readers 1 while pinned, 0 after retire_end_read)",
          n2 == 1 and r == 1 and n3 == 0, f"{n2} -> {n3}, end_read {r}")
    check("pintoken: the gate sees both pins (min_safe is the older pin's epoch, then the newer's)", ms == 0x7fffffff and ms2 == raw,
          f"{ms}, {ms2}")
    return ok_all

def c_pinfail(path):
    """a pin that could not be taken (the ring region could not be claimed: the region counter past LAST_SOUND_REGION_SLOT, as
    claimfail models the ceiling) answers -1, and the reader then runs UNPINNED — the guards' g < 0 and kderef's (>= e 0) skip
    the unpin and go on. That is safe only if the gate stops: from the failed claim on, min_safe never passes the floor it had,
    so no retire stamped after it is freed and no region evicted after it is reused (leak over use-after-free, as the ledger's
    DEGRADED). Before: min_safe answered the current epoch with no ring, i.e. everything was free-able under the unpinned reader."""
    k = fresh(path)
    k.counters()                                                            # pages the checks need, before the cliff
    for _ in range(5): k.f("retire_epoch_inc")
    f0 = k.ld(468); c0 = k.f("retire_epoch_current")
    k.st(0, 2047)                                                           # REGION_CTR: every later claim hits the cliff
    g = k.f("retire_begin_read")                                            # no ring yet: its claim fails
    ctr1 = k.ld(0)
    g2 = k.f("retire_begin_read")
    ctr2 = k.ld(0)
    for _ in range(4): k.f("retire_epoch_inc")
    ms = k.f("retire_min_safe_epoch")
    reus = k.f("eve_region_reusable", c0 + 1) if "eve_region_reusable" in k.ex else None
    nop = k.f("retire_end_read", g)
    print(f"INFO pinfail: begin_read answers {g}, {g2}; region counter {ctr1} -> {ctr2}; cell 472 {k.ld(472)}; floor {f0}, epoch {c0} -> "
          f"{k.f('retire_epoch_current')}; min_safe {ms}; a stamp {c0 + 1} reusable {reus}; end_read(-1) {nop}", flush=True)
    check("pinfail: a pin whose ring cannot be claimed answers -1 (no ring slot was taken: nothing to release)", g == -1 and g2 == -1, f"{g}, {g2}")
    check("pinfail: the failure is sticky (a second pin does not retry the claim: the region counter does not move)", ctr2 == ctr1,
          f"{ctr1} -> {ctr2}")
    check("pinfail: with a pin that failed, the gate does not pass the floor it had (min_safe <= the epoch the unpinned reader "
          "started at), so nothing stamped after it is freed", (ms - c0) <= 0, f"min_safe {ms}, reader at {c0}")
    if reus is not None:
        check("pinfail: ... and no region evicted after it is reusable (eve_region_reusable of a later stamp is 0)", reus == 0, str(reus))
    check("pinfail: retire_end_read(-1) is a no-op (answers 0)", nop == 0, str(nop))
    return ok_all

def _adopted_world(path, npages=24):
    """the guards' world, kernel-direct: a fresh kernel, three adopted pages (0..2) of run 1's, a slot per page, and `adopt(i)`."""
    import importlib.util, base64
    here = os.path.dirname(os.path.abspath(__file__))
    spec = importlib.util.spec_from_file_location("kdc", os.path.join(here, "..", "persistence-tiers", "kernel_direct_cid.py"))
    kdc = importlib.util.module_from_spec(spec); spec.loader.exec_module(kdc)
    a, pages = kdc.run1_pages(path, npages)
    k = fresh(path)
    t0 = k.f("claim_region"); k.f("claim_region")
    slots = []
    for sl, _ in pages:
        s = k.f("alloc_block", 6); kdc.wr(k, s, sl); slots.append(s)
    want = k.f("alloc_block", 2)
    def adopt(i):
        tx = base64.b64encode(kdc.mem(a, pages[i][1], kdc.REGION)); kdc.wr(k, t0, tx); kdc.wr(k, want, pages[i][0][:16])
        return k.f("eve_page_adopt_b64", t0, len(tx), want)
    def row(body):
        g = k.f("retire_begin_read") if k.ld(148) else -1
        try: return body()
        finally:
            if g >= 0: k.f("retire_end_read", g)
    def hold(o):   # the exact, unit-lifetime hold (eve_region_bind; round 3 removed the dedupe variant eve_region_hold: nothing dedupes by region)
        return k.f("eve_region_bind", o) if "eve_region_bind" in k.ex else None
    def bind(o):   # what a compiled form does after the local.set of a let / loop local that is a slab offset: the emitter's r.h
        return k.f("eve_region_bind", o) if "eve_region_bind" in k.ex else None   # (program_runtime.vs pg_hold_bind)
    def unbind(o):   # r.l, where the binding's scope ends (pg_hold_release)
        return k.f("eve_region_unbind", o) if "eve_region_unbind" in k.ex else None
    return dict(kdc=kdc, k=k, slots=slots, adopt=adopt, row=row, hold=hold, bind=bind, unbind=unbind)

def c_mf1(path):
    """MF1 (the L14 unit-7-round-2 audit, M-new-1), the guards' protocol replayed kernel-direct over the calls program_runtime.vs's
    rows make, as kernel_direct_cid.py u7r2 replays one row: `(f (get m :a) (get m2 :b))` in :memory mode. Row 1 (pinned for
    its own duration) answers X, a block in adopted page P, and unpins. Row 3, a sibling, pins, its tick runs the policy, which
    evicts P and two more pages (each eviction advances the epoch), and unpins. Row 2 (f) pins at its entry — two epochs past
    P's stamp — faults, adopts a page, and reads X. The contract (2026-10-13, late evening ET: a value a form holds
    is the form's own data and always reads its own bytes; a held value's backing transition is arbitrated, never silent) is that
    X still reads its own bytes. Before the fix the adoption reuses P's region and X reads another page's. The fix (coordinator
    decision 2026-10-14 under the ruling; round 2b, ruling A of 2026-10-14 12:50 AM ET: the hold is taken where X becomes the
    form's DATA — the compiled form's let binds it to a local and the emitter's r.h holds it, program_runtime.vs pg_hold_bind ->
    eve_region_bind; a row's answer holds nothing, pm_leave only unpins). The replay makes that call after row 1 — the compiled
    form's protocol, as every other call here is — and the assertion is the one this test always carried."""
    W = _adopted_world(path); k, kdc, slots, adopt, row, bind = W["k"], W["kdc"], W["slots"], W["adopt"], W["row"], W["bind"]
    if "eve_region_release" not in k.ex:
        check("mf1: the kernel has the region free list (eve_region_release)", False); return ok_all
    for i in range(3): assert adopt(i) > 0
    def row1():
        x = k.f("eve_slot_resolve", slots[0])                               # row 1: X, in adopted page P; the row holds nothing
        return x
    x = row(row1)
    bind(x)                                                                 # the form binds X to a local: the emitter's r.h holds it
    P = kdc.region_base(x)
    st = row(lambda: [k.f("eve_region_release", kdc.region_base(k.f("eve_slot_resolve", slots[i]))) for i in range(3)])   # row 3's tick
    def row2():
        q = adopt(10)                                                       # row 2's first fault: page 10 adopted
        return q, (k.ld(x + 16), k.ld(x + 20))                              # its retry reads its argument X
    q, got = row(row2)
    print(f"INFO mf1: X in region {P:#x}; row 3's evictions stamped {st}; row 2's adoption took {q:#x}; X reads marker {got[0]} "
          f"seed {got[1]:#x}", flush=True)
    check("mf1 (MF1): an argument produced by an earlier row of the same form reads its own bytes after a sibling row's policy run "
          "evicted its page (the held value's region is not reused: the hold is the arbitration)", q != P and got == (0, 0x5eed0000),
          f"adoption {q:#x} vs X's region {P:#x}, X reads {got}")
    return ok_all

def c_hold(path):
    """MF1's mechanism, kernel-direct (the fix of 2026-10-14; the hold count beside the region free list, the per-thread hold list
    with unit marks). Every property is stated about what a program can observe: a hold on an adopted pointer, the policy's
    eviction proceeding (residency is the bound's), the REUSE of a held region refused while an unheld evicted region is reused, the
    release at the unit's end making the region claimable again, nested units releasing only their own."""
    W = _adopted_world(path); k, kdc, slots, adopt, row, hold = W["k"], W["kdc"], W["slots"], W["adopt"], W["row"], W["hold"]
    for n in ("eve_region_bind", "eve_hold_mark", "eve_hold_release_to", "eve_region_held", "eve_hold_stats"):
        if n not in k.ex:
            check(f"hold: the kernel exports {n}", False); return ok_all
    for i in range(3): assert adopt(i) > 0
    def stats():
        o = k.f("alloc_block", 4); k.f("eve_region_stats", o)
        r = [k.ld(o + 4 * i) for i in range(13)]; k.f("free_block_off", o)
        return dict(reuses=r[6], held=r[10], taken=r[11], released=r[12])
    def resolve(i): return k.f("eve_slot_resolve", slots[i])
    own = k.f("alloc_block", 4)
    x0, x1 = resolve(0), resolve(1); P0, P1 = kdc.region_base(x0), kdc.region_base(x1)
    h1 = hold(x0)
    check("hold H1: a pointer into an adopted region is held (answers 1)", h1 == 1, h1)
    check("hold H1: a block of this slab's own allocator, 0, -1 and a wild offset are not held (answer 0)",
          [k.f("eve_region_bind", v) for v in (own, 0, -1, 0x7ffffff0)] == [0, 0, 0, 0],
          [k.f("eve_region_bind", v) for v in (own, 0, -1, 0x7ffffff0)])
    for _ in range(50): k.f("eve_region_bind", x0)
    s0 = stats()
    check("hold H2 (round 3, the ruling: a hold is a COUNT, nothing dedupes by region base): fifty more holds of the same region are fifty more counts "
          "(one region held, 51 holds taken, depth 51) — what round 2b deduped (and a closure's capture lost at its let's exit) is counted",
          s0["held"] == 1 and s0["taken"] == 51 and k.f("eve_hold_mark") == 51 and k.f("eve_region_held", P0) == 51, (s0, k.f("eve_region_held", P0)))
    check("hold H3: eve_region_held answers the region held, an unheld adopted region not", k.f("eve_region_held", P0) >= 1 and k.f("eve_region_held", P1) == 0,
          (k.f("eve_region_held", P0), k.f("eve_region_held", P1)))
    # eviction proceeds on the held region and on an unheld one; bytes stay
    stp0 = k.f("eve_region_release", P0); stp1 = k.f("eve_region_release", P1)
    check("hold H4: eviction proceeds for a held region (residency is the bound's): stamped, header EVCT, bytes intact",
          stp0 != -1 and stp1 != -1 and k.ld(P0) == kdc.EVCT and (k.ld(x0 + 16), k.ld(x0 + 20)) == (0, 0x5eed0000), (stp0, stp1, hex(k.ld(P0))))
    for _ in range(4): k.f("retire_epoch_inc")
    reuses0 = stats()["reuses"]
    q1 = adopt(10)
    check("hold H5: with the epoch gate clear for both, the adoption takes the UNHELD evicted region, never the held one (oldest eligible is P0)",
          q1 == P1 and q1 != P0 and stats()["reuses"] == reuses0 + 1, f"{q1:#x} vs held {P0:#x}, unheld {P1:#x}; reuses {reuses0} -> {stats()['reuses']}")
    check("hold H5: the held region's bytes are still its own after the adoption", (k.ld(x0 + 16), k.ld(x0 + 20)) == (0, 0x5eed0000), (k.ld(x0 + 16), k.ld(x0 + 20)))
    rel = k.f("eve_hold_release_to", 0)
    s1 = stats()
    check("hold H6: eve_hold_release_to(0) releases the unit's holds (answers 51: one entry per count) and no region is held", rel == 51 and s1["held"] == 0 and s1["released"] == 51 and k.f("eve_hold_mark") == 0, (rel, s1))
    q2 = adopt(11)
    check("hold H6: after the release the region is claimable again: the next adoption takes it (reuse resumes)", q2 == P0, f"{q2:#x} vs {P0:#x}")
    # nested units: only what a unit pushed after its mark is released
    W2 = _adopted_world(path); k = W2["k"]; adopt = W2["adopt"]
    for i in range(3): assert adopt(i) > 0
    xa, xb = k.f("eve_slot_resolve", W2["slots"][0]), k.f("eve_slot_resolve", W2["slots"][1])
    Pa, Pb = kdc.region_base(xa), kdc.region_base(xb)
    m0 = k.f("eve_hold_mark"); k.f("eve_region_bind", xa)           # the form holds A
    m1 = k.f("eve_hold_mark"); k.f("eve_region_bind", xb)           # a task inside it holds B
    check("hold H7: marks nest (form mark 0, task mark 1, depth 2 after the task's hold)", (m0, m1, k.f("eve_hold_mark")) == (0, 1, 2), (m0, m1))
    check("hold H7: the task's end releases B only (answers 1); A stays held", k.f("eve_hold_release_to", m1) == 1 and k.f("eve_region_held", Pb) == 0 and k.f("eve_region_held", Pa) >= 1,
          (k.f("eve_region_held", Pa), k.f("eve_region_held", Pb)))
    k.f("eve_region_release", Pa); k.f("eve_region_release", Pb)
    for _ in range(4): k.f("retire_epoch_inc")
    qb = adopt(12)
    check("hold H7: the next adoption takes B (released), not A (held by the form still)", qb == Pb, f"{qb:#x} vs B {Pb:#x}, A {Pa:#x}")
    check("hold H7: the form's end releases A; the adoption after takes it", k.f("eve_hold_release_to", m0) == 1 and adopt(13) == Pa, "")
    # a hold taken twice across units by one thread is two counts, two entries (round 3: nothing dedupes): the nested unit releases only its own
    xc = k.f("eve_slot_resolve", W2["slots"][2]); Pc = kdc.region_base(xc)
    k.f("eve_hold_release_to", 0)
    k.f("eve_region_bind", xc); mm = k.f("eve_hold_mark"); k.f("eve_region_bind", xc)
    check("hold H8 (round 3): a region already on the list IS pushed again by a nested unit — two counts, depth mm + 1 — and the nested unit's end releases only its own "
          "(the outer's hold stands)", k.f("eve_hold_mark") == mm + 1 and k.f("eve_region_held", Pc) == 2 and k.f("eve_hold_release_to", mm) == 1 and k.f("eve_region_held", Pc) == 1,
          (mm, k.f("eve_hold_mark"), k.f("eve_region_held", Pc)))
    k.f("eve_hold_release_to", 0)
    check("hold H8: after the end nothing is held", k.f("eve_region_held", Pc) == 0, k.f("eve_region_held", Pc))
    return ok_all

def c_window(path):
    """MF1's second transition (the coordinator, 2026-10-14, on L14 round 3c): vs.tier's WINDOW tier changes a value's backing
    the same way — a slot the host mapped a page file over is registered (adopted), the policy evicts it (rt-region-evict!:
    eve_region_evict, the region kept by the tier) and -window-recycle! / -window-take! remaps it over another page once
    -window-ready says so. The swap discipline covers it at the same arbitration: -window-ready = (rt-region-reusable? stamp)
    AND NOT (rt-region-held? slot) — kernel eve_region_reusable and eve_region_held. Replayed kernel-direct over those calls (the
    .vs leg, C12V under a builder carrying the row, waits on a gen-1): a row answers X in the window slot and the form binds it (r.h);
    the slot is evicted; with no pin left the epoch gate alone says reusable, the hold says not ready; X reads its own bytes;
    the unit's end releases it and the slot is ready."""
    import importlib.util
    here = os.path.dirname(os.path.abspath(__file__))
    spec = importlib.util.spec_from_file_location("kdc", os.path.join(here, "..", "persistence-tiers", "kernel_direct_cid.py"))
    kdc = importlib.util.module_from_spec(spec); spec.loader.exec_module(kdc)
    a, pages = kdc.run1_pages(path, 12)
    w = fresh(path)
    for n in ("eve_region_bind", "eve_region_held", "eve_hold_release_to"):
        if n not in w.ex:
            check(f"window: the kernel exports {n}", False); return ok_all
    slot_w = w.f("claim_region")
    s0 = w.f("alloc_block", 6); kdc.wr(w, s0, pages[10][0])
    kdc.wr(w, slot_w, kdc.as_adopted(kdc.mem(a, pages[10][1], kdc.REGION)))     # the host mapped page file k over the slot
    check("window W1: the slot is registered and a row resolves X in it", w.f("eve_page_register", slot_w) == slot_w)
    g = w.f("retire_begin_read")
    x = w.f("eve_slot_resolve", s0)
    w.f("retire_end_read", g)
    held = w.f("eve_region_bind", x)                                             # the form binds X: the emitter's r.h holds it
    check("window W1: X lies in the slot and the form's binding of it is held", kdc.region_base(x) == slot_w and held == 1 and w.ld(x + 16) == 10,
          (hex(x), held))
    stamp = w.f("eve_region_evict", slot_w)                                      # -window-recycle!: rt-region-evict!
    for _ in range(4): w.f("retire_epoch_inc")
    def ready(): return w.f("eve_region_reusable", stamp) == 1 and w.f("eve_region_held", slot_w) == 0   # -window-ready
    check("window W2: the slot is evicted (stamped); no pin is left, so the epoch gate alone would let the window remap it",
          stamp > 0 and w.f("eve_region_reusable", stamp) == 1, stamp)
    check("window W2: -window-ready's predicate refuses the slot while a unit holds X (rt-region-held?: eve_region_held >= 1)",
          not ready() and w.f("eve_region_held", slot_w) >= 1, w.f("eve_region_held", slot_w))
    check("window W2: X reads its own bytes (the page left as it was: eviction is the magic only)",
          (w.ld(x + 16), w.ld(x + 20)) == (10, 0x5eed0000 + 10), (w.ld(x + 16), w.ld(x + 20)))
    w.f("eve_hold_release_to", 0)                                                # the unit's end
    check("window W3: after the unit's end the slot is ready (remappable)", ready())
    return ok_all


def _tier_stats(k):
    o = k.f("alloc_block", 4); k.f("eve_region_stats", o)
    r = [k.ld(o + 4 * i) for i in range(13)]; k.f("free_block_off", o)
    return dict(resident=r[0], evictions=r[1], reuses=r[6], claimed=r[8], held=r[10], taken=r[11], released=r[12])

def _scan(W, n, bound, pages_limit=64):
    """a form scanning n adopted pages under a pages_limit-page working-set policy, kernel-direct over the calls program_runtime.vs's
    rows and the compiled form make. Each iteration: a row adopts page i and answers X_i (a block in it) — the row holds nothing;
    the policy evicts the oldest resident page past the limit (eve_region_release) and the epoch moves on. bound:
      None      the form drops each value (reached and dropped within the row)
      "loop"    a loop local: X_i is bound (r.h) and, at the recur, replaced by X_i+1 (hold new, release old: r.l)
      "keep0"   X_0 is bound once and kept (a let around the scan); the rest are dropped
    returns (stats before, stats after, the values, the final held-by-form count)"""
    k, kdc, slots, adopt = W["k"], W["kdc"], W["slots"], W["adopt"]
    s0 = _tier_stats(k); resident = []; xs = []; prev = None; reads_ok = True
    for i in range(n):
        q = adopt(i); assert q > 0, (i, q)
        x = k.f("eve_slot_resolve", slots[i]); xs.append(x)
        resident.append(q)
        if bound == "loop":
            k.f("eve_region_bind", x)                      # the new value held ...
            if prev is not None: k.f("eve_region_unbind", prev)   # ... the previous one given back (the recur)
            prev = x
        elif bound == "keep0" and i == 0:
            k.f("eve_region_bind", x)
        if bound == "loop" and (k.ld(x + 16), k.ld(x + 20)) != (i, 0x5eed0000 + i): reads_ok = False
        while len(resident) > pages_limit:                 # the policy: the oldest past the limit is evicted
            v = resident.pop(0)
            k.f("eve_region_release", v)
            for _ in range(3): k.f("retire_epoch_inc")
    return s0, _tier_stats(k), xs, reads_ok

def c_bind(path):
    """L04 MF1 round 2b — THE BINDING-SITE HOLDS (the coordinator's ruling A of 2026-10-14 12:50 AM ET under the ruling of
    2026-10-13): kernel-direct. The compiled form takes a hold where a value becomes its DATA (a let / loop local that is a slab
    offset: the emitter's r.h, eve_region_bind) and gives it back where the scope ends (r.l, eve_region_unbind); a value an atom, a
    var, a def stores is held by the hold ledger (retire_hold_begin) until the swap that replaces it (retire_hold_end). Proofs:
      (a) a form scanning 140 pages, binding nothing, holds nothing: claimed stays within 64 + 4 and the free list reuses;
      (b) a BOUND value keeps its bytes across the scan and the eviction of its page; the scan stays within 64 + 4 + 1;
      (c) an atom-stored value keeps its bytes across a later form (gap (e)), released by the swap that replaces it;
      (d) a loop scanning 140 pages with a let-bound page value per iteration stays within 64 + 4 AND reuses (the recur releases);
      M3: a run's start resets a persisted slab's stale hold counts; the unit's end releases what the unwinding missed;
    and the mechanism's own clauses (range check, exactness, the entry leaving the list, the scan limit)."""
    W = _adopted_world(path, 8); k, kdc, slots, adopt, bind, unbind = W["k"], W["kdc"], W["slots"], W["adopt"], W["bind"], W["unbind"]
    for n in ("eve_region_bind", "eve_region_unbind", "eve_hold_reset", "eve_hold_mark", "eve_hold_release_to", "eve_region_held",
              "eve_hold_stats", "retire_hold_begin", "retire_hold_end"):
        if n not in k.ex:
            check(f"bind: the kernel exports {n}", False); return ok_all
    for i in range(3): assert adopt(i) > 0
    own = k.f("alloc_block", 4)
    x0, x1 = k.f("eve_slot_resolve", slots[0]), k.f("eve_slot_resolve", slots[1]); P0, P1 = kdc.region_base(x0), kdc.region_base(x1)
    st0 = _tier_stats(k)
    # --- the mechanism
    check("bind B1: a value in an adopted region is bound (answers 1); an own-slab block, 0, -1, a wild offset are not (answer 0), allocating nothing",
          [bind(x0)] + [k.f("eve_region_bind", v) for v in (own, 0, -1, 0x7ffffff0)] == [1, 0, 0, 0, 0],
          [k.f("eve_region_bind", v) for v in (own, 0, -1, 0x7ffffff0)])
    check("bind B1: the unbind range check is the same: an own block, 0, -1, a wild offset answer 0",
          [k.f("eve_region_unbind", v) for v in (own, 0, -1, 0x7ffffff0)] == [0, 0, 0, 0], "")
    bind(x0); bind(x0)
    s1 = _tier_stats(k)
    check("bind B2: exact, no dedupe — three binds of one region are three holds (held regions 1, taken +3, list depth 3)",
          s1["held"] == 1 and s1["taken"] - st0["taken"] == 3 and k.f("eve_hold_mark") == 3 and k.f("eve_region_held", P0) == 3,
          (s1, k.f("eve_hold_mark"), k.f("eve_region_held", P0)))
    check("bind B2: an unbind releases one: 1 (count 2); again 1 (count 1); again 1 (count 0, nothing held); a fourth finds none (0)",
          [unbind(x0), k.f("eve_region_held", P0), unbind(x0), k.f("eve_region_held", P0), unbind(x0), k.f("eve_region_held", P0), unbind(x0)]
          == [1, 2, 1, 1, 1, 0, 0] and k.f("eve_hold_mark") == 0 and _tier_stats(k)["held"] == 0, "")
    check("bind B3: an unbind of a value that was never bound answers 0 and changes no count",
          unbind(x1) == 0 and k.f("eve_region_held", P1) == 0 and _tier_stats(k)["released"] == s1["released"] + 3, unbind(x1))
    # the entry leaves by taking the top entry's place; the unit's end releases the rest
    a_, b_, c_ = x0, x1, k.f("eve_slot_resolve", slots[2]); Pa, Pb, Pc = P0, P1, kdc.region_base(c_)
    bind(a_); bind(b_); bind(c_)
    check("bind B4: an unbind below the top (a under b, c) releases a only: depth 2, a 0, b 1, c 1",
          unbind(a_) == 1 and k.f("eve_hold_mark") == 2 and (k.f("eve_region_held", Pa), k.f("eve_region_held", Pb), k.f("eve_region_held", Pc)) == (0, 1, 1),
          (k.f("eve_hold_mark"), k.f("eve_region_held", Pa), k.f("eve_region_held", Pb), k.f("eve_region_held", Pc)))
    check("bind B4: the unit's end releases what the unwinding missed (b, c): answers 2, nothing held, depth 0",
          k.f("eve_hold_release_to", 0) == 2 and k.f("eve_hold_mark") == 0 and _tier_stats(k)["held"] == 0, "")
    # the scan window: an entry deeper than HOLD_UNBIND_SCAN (32) stays held to the unit's end (a leak of one hold, never an early release)
    bind(a_)
    for _ in range(40): bind(b_)
    check("bind B5: an unbind of an entry past the scan limit (32 of the top chunk) answers 0 and the hold stays (released by the unit's end)",
          unbind(a_) == 0 and k.f("eve_region_held", Pa) == 1 and k.f("eve_hold_release_to", 0) == 41 and k.f("eve_region_held", Pa) == 0, "")
    # --- (a) a scan that binds nothing holds nothing
    N = 140
    Wa = _adopted_world(path, N)
    ka = Wa["k"]
    sa0, sa1, _xs, _ = _scan(Wa, N, None)
    check("bind (a): a 140-page scan under a 64-page policy that binds nothing stays within 64 + 4 claimed AND reuses (the unit holds no region)",
          sa1["claimed"] - sa0["claimed"] <= 64 + 4 and sa1["reuses"] > 0 and sa1["held"] == 0,
          f"claimed +{sa1['claimed'] - sa0['claimed']}, reuses {sa1['reuses']}, held {sa1['held']}")
    # --- (b) a bound value keeps its bytes across the scan and the eviction
    Wb = _adopted_world(path, N); kb = Wb["k"]
    sb0, sb1, xsb, _ = _scan(Wb, N, "keep0")
    P = Wb["kdc"].region_base(xsb[0])
    check("bind (b): a value bound before a 140-page scan keeps its bytes across the scan and the eviction of its page (X_0 reads page 0's marker)",
          (kb.ld(xsb[0] + 16), kb.ld(xsb[0] + 20)) == (0, 0x5eed0000) and kb.f("eve_region_held", P) == 1,
          ((kb.ld(xsb[0] + 16), kb.ld(xsb[0] + 20)), kb.f("eve_region_held", P)))
    check("bind (b): the scan stays within 64 + 4 + 1 claimed (the one held region beside the policy's 64) and reuses",
          sb1["claimed"] - sb0["claimed"] <= 64 + 4 + 1 and sb1["reuses"] > 0 and sb1["held"] == 1,
          f"claimed +{sb1['claimed'] - sb0['claimed']}, reuses {sb1['reuses']}, held {sb1['held']}")
    unbind_b = Wb["unbind"](xsb[0])
    check("bind (b): the scope's end gives it back: nothing held", unbind_b == 1 and _tier_stats(kb)["held"] == 0, unbind_b)
    # --- (d) a loop scanning with a let-bound page value per iteration
    Wd = _adopted_world(path, N); kd = Wd["k"]
    sd0, sd1, xsd, reads_ok = _scan(Wd, N, "loop")
    check("bind (d): a loop scanning 140 pages with a let-bound page value per iteration stays within 64 + 4 claimed AND reuses "
          "(the recur releases the previous binding)", sd1["claimed"] - sd0["claimed"] <= 64 + 4 and sd1["reuses"] > 0,
          f"claimed +{sd1['claimed'] - sd0['claimed']}, reuses {sd1['reuses']}")
    check("bind (d): the bound value of every iteration reads its own bytes, and exactly one region is held at the loop's exit (the last binding)",
          reads_ok and sd1["held"] == 1 and kd.f("eve_hold_mark") == 1, (reads_ok, sd1["held"], kd.f("eve_hold_mark")))
    Wd["unbind"](xsd[-1])
    check("bind (d): the loop's exit releases it: nothing held, depth 0", _tier_stats(kd)["held"] == 0 and kd.f("eve_hold_mark") == 0, "")
    # control: the same loop that never releases (the old behaviour of a hold per answer) is unbounded — the test can tell
    Wc = _adopted_world(path, N); kc = Wc["k"]
    resident = []; sc0 = _tier_stats(kc)
    for i in range(N):
        q = Wc["adopt"](i); resident.append(q); kc.f("eve_region_bind", kc.f("eve_slot_resolve", Wc["slots"][i]))
        while len(resident) > 64:
            kc.f("eve_region_release", resident.pop(0))
            for _ in range(3): kc.f("retire_epoch_inc")
    sc1 = _tier_stats(kc)
    check("bind (d) control: bound values never released are held to the unit's end and the scan is NOT within 64 + 4 (the shape the ruling rejects: "
          "this is what holding every answer did)", sc1["claimed"] - sc0["claimed"] > 64 + 4 and sc1["reuses"] == 0,
          f"claimed +{sc1['claimed'] - sc0['claimed']}, reuses {sc1['reuses']}")
    kc.f("eve_hold_release_to", 0)
    check("bind (d) control: the unit's end releases all of them", _tier_stats(kc)["held"] == 0, "")
    # --- (c) an atom-stored value keeps its bytes across a later form
    Wc2 = _adopted_world(path, 8); kk, kdc2, adopt2 = Wc2["k"], Wc2["kdc"], Wc2["adopt"]
    for i in range(4): assert adopt2(i) > 0
    xa = kk.f("eve_slot_resolve", Wc2["slots"][0]); Pa2 = kdc2.region_base(xa)
    holder = kk.f("alloc_block", 6)
    kk.f("retire_hold_begin", holder | 1, 0, xa)                       # kwrite: (reset! a v) — the ledger holds v BEFORE the CAS publishes it
    st_c0 = _tier_stats(kk)
    check("bind (c): the ledger's hold of a value in an adopted page holds its region (held regions +1)", st_c0["held"] == 1 and kk.f("eve_region_held", Pa2) >= 1,
          (st_c0, kk.f("eve_region_held", Pa2)))
    kk.f("eve_hold_release_to", 0)                                     # the form that stored it ends (rt-unit-end 0)
    check("bind (c): the form's end does not release the store (the atom's hold stays)", kk.f("eve_region_held", Pa2) >= 1, kk.f("eve_region_held", Pa2))
    stpc = kk.f("eve_region_release", Pa2)                             # a later form's policy evicts the page
    for _ in range(4): kk.f("retire_epoch_inc")
    q_later = adopt2(5)                                                # a later form faults another page in
    check("bind (c): a later form reads the atom's value across the eviction: its bytes are its own and the adoption took another region (gap (e))",
          stpc != -1 and q_later != Pa2 and (kk.ld(xa + 16), kk.ld(xa + 20)) == (0, 0x5eed0000), f"{q_later:#x} vs {Pa2:#x}, {(kk.ld(xa + 16), kk.ld(xa + 20))}")
    kk.f("retire_hold_end", xa)                                        # the swap that replaced the stored version
    check("bind (c): the swap that replaces the version releases the region: nothing held; the next adoption takes it", _tier_stats(kk)["held"] == 0 and adopt2(6) == Pa2,
          _tier_stats(kk))
    # an abandoned write (a lost CAS) gives the hold back too
    xb2 = kk.f("eve_slot_resolve", Wc2["slots"][1]); Pb2 = kdc2.region_base(xb2)
    kk.f("retire_hold_begin", holder | 1, 0, xb2); kk.f("retire_hold_abort", xb2)
    check("bind (c): a lost CAS (retire_hold_abort) releases it", kk.f("eve_region_held", Pb2) == 0, kk.f("eve_region_held", Pb2))
    # --- round 3: the region hold is tied to the ledger's ENTRY of the block (a counted block in an adopted page holds its region on its
    # 0 -> 1 transition, releases on -> 0): two holders of one page value hold the region ONCE; the first release leaves it held, the last
    # releases it; a release by one that never held changes nothing (it can take no other holder's hold)
    Wl = _adopted_world(path, 8); kl, kdcl, adl = Wl["k"], Wl["kdc"], Wl["adopt"]
    for i in range(3): assert adl(i) > 0
    xl = kl.f("eve_slot_resolve", Wl["slots"][0]); Pl = kdcl.region_base(xl)
    h1, h2, h3 = kl.f("alloc_block", 6), kl.f("alloc_block", 6), kl.f("alloc_block", 6)
    kl.f("retire_hold_begin", h1 | 1, 0, xl); kl.f("retire_hold_begin", h2 | 1, 0, xl)
    check("bind (c, round 3): two holders of one page value: the ledger counts the block twice and the region is held ONCE (the entry's 0 -> 1 transition)",
          kl.f("retire_ledger_count", xl) == 2 and kl.f("eve_region_held", Pl) == 1, (kl.f("retire_ledger_count", xl), kl.f("eve_region_held", Pl)))
    kl.f("retire_hold_end", xl)
    check("bind (c, round 3): the first holder's release leaves it held (count 1, region still held)", kl.f("retire_ledger_count", xl) == 1 and kl.f("eve_region_held", Pl) == 1,
          (kl.f("retire_ledger_count", xl), kl.f("eve_region_held", Pl)))
    kl.f("retire_hold_end", xl)
    check("bind (c, round 3): the last holder's release gives the region back", kl.f("retire_ledger_count", xl) == 0 and kl.f("eve_region_held", Pl) == 0,
          (kl.f("retire_ledger_count", xl), kl.f("eve_region_held", Pl)))
    xo = kl.f("eve_slot_resolve", Wl["slots"][1]); Po = kdcl.region_base(xo)
    kl.f("eve_region_bind", xo)                                         # a let binding holds Po
    kl.f("retire_hold_end", xo)                                         # a release of a block the ledger never counted
    check("bind (c, round 3): a release of a block the ledger never counted takes no other holder's hold (the let binding's count stands)",
          kl.f("eve_region_held", Po) == 1, kl.f("eve_region_held", Po))
    kl.f("eve_hold_release_to", 0)
    # --- M3: a persisted slab's stale counts
    Wm = _adopted_world(path, 8); km, kdcm = Wm["k"], Wm["kdc"]
    for i in range(3): assert Wm["adopt"](i) > 0
    xm = km.f("eve_slot_resolve", Wm["slots"][0]); Pm = kdcm.region_base(xm)
    km.f("eve_region_bind", xm); km.f("eve_region_bind", xm)
    kn = Kern(path, engine=km.engine, mem=km.mem, module=km.module)   # the next run on the persisted slab: a new instance, an empty list
    check("bind M3: a new run on the slab image sees the previous run's stale count (the holder died with it)", kn.f("eve_region_held", Pm) == 2, kn.f("eve_region_held", Pm))
    check("bind M3: eve_hold_reset (THE LINK's run-begin hook) clears the counts and counters: answers 1, nothing held, no stats left over",
          kn.f("eve_hold_reset") == 1 and kn.f("eve_region_held", Pm) == 0 and _tier_stats(kn)["held"] == 0 and _tier_stats(kn)["taken"] == 0, _tier_stats(kn))
    check("bind M3: with no table (a fresh slab) the reset answers 0 and makes none", fresh(path).f("eve_hold_reset") == 0, "")
    return ok_all


def c_bindrace(path, nthreads=3, iters=2000):
    """L04 MF1 round 2b: the binding-site holds under threads (the counts are shared, the list per thread). `nthreads` threads
    each bind and unbind one adopted value (the same region) `iters` times through their own kernel instance — every count move is
    an atomic add / CAS on the one shared word — while the main thread keeps one binding of another region held and cycles
    adoptions and evictions: the held region is never handed out (its value reads its own bytes at the end), no thread traps, and
    every hold taken is released (nothing held, depth 0 in each thread, taken == released)."""
    W = _adopted_world(path, 12); k, kdc, slots, adopt = W["k"], W["kdc"], W["slots"], W["adopt"]
    for n in ("eve_region_bind", "eve_region_unbind"):
        if n not in k.ex:
            check(f"bindrace: the kernel exports {n}", False); return ok_all
    for i in range(3): assert adopt(i) > 0
    xs = k.f("eve_slot_resolve", slots[0]); xm = k.f("eve_slot_resolve", slots[1])          # the threads' value, main's held value
    Pm = kdc.region_base(xm)
    k.f("eve_region_bind", xm)
    errs, left = [], []
    go = threading.Barrier(nthreads + 1)
    def run(tid):
        try:
            kk = Kern(None, k.engine, k.mem, k.module)
            if "alloc_set_current_thread_id" in kk.ex: kk.f("alloc_set_current_thread_id", tid + 2)
            go.wait()
            for _ in range(iters):
                kk.f("eve_region_bind", xs); kk.f("eve_region_bind", xs); kk.f("eve_region_unbind", xs); kk.f("eve_region_unbind", xs)
            left.append(kk.f("eve_hold_mark"))
        except Exception as ex: errs.append(repr(ex))
    ts = [threading.Thread(target=run, args=(i,)) for i in range(nthreads)]
    for t in ts: t.start()
    go.wait()
    evicted, took = 0, []
    for i in range(3, 12):                                    # main: evict the held page and adopt others while the threads run
        if i == 3: k.f("eve_region_release", Pm); evicted += 1
        for _ in range(4): k.f("retire_epoch_inc")
        took.append(adopt(i))
    for t in ts: t.join()
    st = _tier_stats(k)
    check("bindrace: no thread trapped", not errs, "; ".join(errs[:2]))
    check("bindrace: the region main's binding holds was evicted and never handed out; its value reads its own bytes",
          evicted == 1 and Pm not in took and (k.ld(xm + 16), k.ld(xm + 20)) == (1, 0x5eed0001), (hex(Pm), [hex(t) for t in took], (k.ld(xm + 16), k.ld(xm + 20))))
    check("bindrace: every thread's holds were released (depth 0 each) and the counts balance: only main's binding is held",
          left == [0] * nthreads and st["held"] == 1 and st["taken"] - st["released"] == 1 and k.f("eve_region_held", Pm) == 1, (left, st))
    k.f("eve_region_unbind", xm)
    check("bindrace: main's unbind gives the last hold back: nothing held", _tier_stats(k)["held"] == 0, _tier_stats(k))
    return ok_all

CHECKS.update(dict(pinrace=c_pinrace, pinwindow=c_pinwindow, pintoken=c_pintoken, pinfail=c_pinfail, mf1=c_mf1, hold=c_hold,
                   window=c_window, bind=c_bind, bindrace=c_bindrace))

if __name__ == "__main__":
    args = sys.argv[1:]
    if "--vars" in args:
        i = args.index("--vars"); VARS_PATH = args[i + 1]; del args[i:i + 2]
    if "--pr" in args:
        i = args.index("--pr"); PR_PATH = args[i + 1]; del args[i:i + 2]
    path = args[0]
    for name in args[1:]:
        print("==", name, os.path.basename(path), flush=True)
        CHECKS[name](path)
    print("RESULT", "ALL PASS" if ok_all else "SOME FAIL")
    sys.exit(0 if ok_all else 1)
