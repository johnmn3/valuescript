#!/usr/bin/env python3
"""rq_direct.py — L04 round 5, the deferred retirement queue: kernel-direct drivers (tooling, not product code; python `wasmtime` over
kernel.wasm alone, the harness of kernel_direct.py: the hold ledger driven exactly as core.vs / program_runtime.vs run it).

What the unit promises (2026-10-14, ledger 2:05 PM ET, item 2: "the deferred retirement queue is in the gap
doc: it's missing, implement it ... until retirement learns to free values stored inside maps and builder blocks"):
  (a) rqa   a collection stored as a map VALUE is freed when the write that replaces it retires (slab regions per 1,000 replacing writes)
  (b) rqb   a linear builder block (handle + data) is freed once no version reaches it
  (c) rqc   the retire's scan never gives up on a block kind that has an arm — builder, atom, closure, vector of closures, list, lazy seq,
            delay, atom cell: a version holding one of them, written 1,000 times at other keys, grows by 0 regions (the measured leak was
            12.7 KB a write on 100 entries); rqs asserts the receipt's `inconclusive` word is 0 for each kind, rqh that what such a block
            references is kept (a node of the replaced version reached through it is NOT released)
  (d) rqd   the hold ledger spends O(regions), not O(leaves), on plain scalar leaves of adopted pages (N9: DEGRADED is no longer reached by
            a per-leaf spend); the region hold stays exact (held while stored, 0 after the replacing swap)
  (l) rql   a kernel list stored in two atoms is one counted structure: a node the second atom's list shares is not freed when the first
            atom lets go (the list arm of the ledger)
  (e) the form-bound collection of closures: `PROBE_RAND_BIND_KINDS=14415 probe_rand.py <kernel> 4 150` (seeds 1, 3, 4 violate on the
            round-4 kernel) — rqe runs the same property kernel-directly for one vector of closures
  (m) rqm   the unified line's M2 parking composed with the queue: a nominee another atom still holds is PARKED, never freed, and freed once the
            second atom's plain release unholds it (the drain re-queues it with its original stamp)
  (p) rqp   a replaced value that SHARES structure with its replacement (a path-copying conj / assoc): own mode frees exactly the nodes the new
            value does not share and the new value reads whole
  (f) rqf   eve.vs _hold_coll's early-out: with no page table a bound small collection costs a box's (red on the first round-5 build)
  (i) rqi   check 5.30 of the unification plan, shape 1 — an UNBOUND argument across a sibling row's eviction, replayed WITHOUT any hold: red by
            construction (a kernel-direct replay has no emitted frame to take one), run BY NAME (not in the default set). The producer is the emitter
            (jit_wasm.vs THE CALL-ARGUMENT HOLDS); its program-level proof is frame_exec.py E8, which RUNS the emitted frames.
  (j) rqj   the same replay WITH the hold the emitted frame takes (r.h where the argument is produced, r.l after the callee's answer): X reads its own
            bytes, the adoption takes another region, nothing is held after — the protocol the emitter's frames execute (green on the unified kernel)
Measurement rules (found by the first run over the rebuilt kernel): values are built garbage-free from ONE shared pool of elements, "freed" is read
exactly after the settle (a freed slot is taken by the next allocation of its class), a churn is judged by growth + the sweep's swept-a-write counter +
reuse of the replaced addresses, and each churn has a plain-retire CONTROL run.
Own mode: a retire made by a writer that OWNS the values it replaces (kernel export retire_tree_diff_own) nominates the replaced value's
own structure. A kernel without the export runs the plain retire (retire_tree_diff_keep) — that is the red-first leg.

usage: rq_direct.py <kernel.wasm> <check>...   checks: rqa rqb rqc rqs rqh rqd rql rqe rqm rqp rqf rqj (default: all but rqi, the unheld replay, which is run by name)
Every FAIL line is a measured red with its numbers; `RESULT` is the last line."""
import ctypes, importlib.util, os, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "kernel_direct.py")); kd = importlib.util.module_from_spec(spec)
sys.modules["kd"] = kd; spec.loader.exec_module(kd)
check = kd.check

def i64w(k, off, v): ctypes.cast(k.base() + off, ctypes.POINTER(ctypes.c_uint64))[0] = v & 0xffffffffffffffff
def zero(k, off, n): ctypes.memset(k.base() + off, 0, n)      # test data: a block just handed out, every live field written (rule 3)

# ---- the block kinds, laid out as the runtime lays them out (program_runtime.vs / closures.vs / core.vs)
TK_CLO, TK_VEC, TK_ACCB, TK_LZSQ, TK_CONS = 1668050720, 1986356000, 1111704385, 1364417100, 1397641027
def mk_atom(k, vol=False):
    b = k.f("alloc_block", 6); zero(k, b, 288)
    i64w(k, b, 0xD7D7D7D7D7D7D7D7 if vol else 0xD6D6D6D6D6D6D6D6)
    i64w(k, b + 8, 0xD7D7D7D7D7D7D7D8 if vol else 0xD6D6D6D6D6D6D6D7)
    return b
def mk_clo(k, caps):
    c = k.f("alloc_block", 3); zero(k, c, 32); k.st(c, TK_CLO); k.st(c + 16, len(caps))
    for i, x in enumerate(caps): k.st(c + 24 + 4 * i, x)
    return c
def mk_lzsq(k, thunk, realized=False, value=0):
    b = k.f("alloc_block", 4); zero(k, b, 64); k.st(b, TK_LZSQ); k.st(b + 16, 3)
    k.st(b + 24, 0 if realized else thunk); k.st(b + 28, 1 if realized else 0); k.st(b + 32, value)
    return b
def mk_cons(k, first, rest):
    b = k.f("alloc_block", 3); zero(k, b, 32); k.st(b, TK_CONS); k.st(b + 16, 2); k.st(b + 24, first); k.st(b + 28, rest)
    return b
def mk_builder(k, elems, cap=None):
    """a slab vector builder: HANDLE 'ACCB' @0 · kind @12 · 2 @16 · data @24 · len @28 (class 3) and DATA 'vec ' @0 · fill @16 · cap @20 · slots @24+4i"""
    cap = cap or max(10, len(elems)); d = k.f("alloc_block", k.f("size_to_class", 24 + 4 * cap)); assert d > 0
    k.st(d, TK_VEC); k.st(d + 16, len(elems)); k.st(d + 20, cap)
    for i, x in enumerate(elems): k.st(d + 24 + 4 * i, x)
    h = k.f("alloc_block", 3); zero(k, h, 32); k.st(h, TK_ACCB); k.st(h + 16, 2); k.st(h + 24, d); k.st(h + 28, len(elems))
    return h, d
def mk_vec(k, elems):
    v = k.f("vec_create")
    for x in elems: v = k.f("vec_conj_off", v, x)
    return v
def mk_list(k, elems):
    l = k.f("list_create")
    for x in reversed(elems): l = k.f("list_conj_off", l, x)
    return l

def regions(k): return k.ld(0)
def has(k, name): return name in k.ex
def retire(k, old, new, keep, own):
    if own and has(k, "retire_tree_diff_own"): return k.f("retire_tree_diff_own", old, new, keep)
    return k.f("retire_tree_diff_keep", old, new, keep)
def stats(k, old, new, keep=0, own=False):
    s = k.f("alloc_block", 3)
    for i in range(6): k.st(s + 4 * i, 0x5a5a5a5a)
    if own and has(k, "retire_diff_stats_own"): n = k.f("retire_diff_stats_own", old, new, keep, s)
    else: n = k.f("retire_diff_stats", old, new, keep, s)
    r = [k.ld(s + 4 * i) for i in range(6)]; k.f("free_block_off", s); return n, r

class AO(kd.A):
    """kd.A with a retire the writer can declare owning (the replaced values are its own structure)"""
    def write2(s, new, own=False, mark_new=False):
        w = s.w; k = w.k; old = s.cur
        e = k.f("retire_begin_read")
        w.begin(s.holder | 1, old, new)
        s.cur = new
        k.f("retire_epoch_inc")
        w.end(old)
        if mark_new: s.mark = new
        if old != s.mark: retire(k, old, new, s.mark, own)
        k.f("retire_sweep")
        k.f("retire_end_read", e)
def settle(k, rounds=4):
    for _ in range(rounds): k.f("retire_epoch_inc")
    return k.f("retire_sweep")

def map_with(w, n, key, val):
    """an n-key map of boxes with `val` stored at `key`"""
    k = w.k; m = k.mkmap(n)
    return k.f("hm_assoc_off", m, k.box(key), val)

# ================= (c) the scan's arms
KINDS = ["builder", "atom", "closure", "vecclo", "list", "lazyseq", "delay", "atomcell"]
def make_kind(k, kind):
    """a block of the kind and the offsets it references (for the holds-old variant `refs`): returns (value block, mk_with_ref(r) -> a fresh block of the kind referencing r)"""
    b1 = k.box(11)
    if kind == "builder":  return mk_builder(k, [b1, k.box(12)])[0], lambda r: mk_builder(k, [b1, r])[0]
    if kind == "atom":     return mk_atom(k, False), None
    if kind == "closure":  return mk_clo(k, [b1]), lambda r: mk_clo(k, [r])
    if kind == "vecclo":   return mk_vec(k, [mk_clo(k, [b1]), mk_clo(k, [b1])]), lambda r: mk_vec(k, [mk_clo(k, [r])])
    if kind == "list":     return mk_list(k, [k.box(1), k.box(2), k.box(3)]), lambda r: mk_list(k, [k.box(1), r])
    if kind == "lazyseq":  return mk_lzsq(k, mk_clo(k, [b1])), lambda r: mk_lzsq(k, 0, True, r)
    if kind == "delay":
        v = mk_atom(k, True); m = k.f("hm_assoc_off", k.f("hm_create"), k.box(1), k.box(2))
        return k.f("hm_assoc_off", m, k.box(3), v), None
    if kind == "atomcell": return mk_atom(k, True), None
    raise KeyError(kind)

def rqc_one(path, kind, n=1000, warm=60, own=False, keep_mode=False):
    w = kd.W(path); k = w.k
    K, _ = make_kind(k, kind)
    m0 = map_with(w, 100, 100000, K)
    a = AO(w, m0, mark=(m0 if keep_mode else 0))
    def step(i):
        nv = k.f("hm_assoc_off", a.cur, k.box(i % 100), k.box(5000 + i)); a.write2(nv, own=own)
    for i in range(warm): step(i)
    settle(k); r0 = regions(k); c0 = k.counters()
    t0 = time.perf_counter()
    for i in range(n): step(warm + i)
    settle(k); r1 = regions(k); c1 = k.counters()
    return dict(grew=r1 - r0, retired=c1["retired"] - c0["retired"], swept=c1["swept"] - c0["swept"], dt=time.perf_counter() - t0,
                alive=not w.freed(K) if kind not in ("delay",) else True)

def c_rqc(path):
    for kind in KINDS:
        for keep_mode in (False, True):
            r = rqc_one(path, kind, keep_mode=keep_mode)
            print(f"INFO rqc {kind:9s} {'keep' if keep_mode else 'new '}: 1,000 writes grew {r['grew']} regions; retired {r['retired']} swept {r['swept']} ({r['dt']:.1f}s)")
            check(f"rqc {kind} ({'the kept version' if keep_mode else 'the new value'} holds one): 1,000 writes at other keys grow <= 3 regions "
                  f"(the retire does not give up on it) and the block stays", r["grew"] <= 3 and r["alive"] and r["retired"] > 0, r)
    return kd.ok_all

def c_rqs(path):
    """the receipt's `inconclusive` word, per kind: a retire whose new value holds the kind reads conclusive"""
    w = kd.W(path); k = w.k
    for kind in KINDS:
        K, _ = make_kind(k, kind)
        m0 = map_with(w, 50, 100000, K)
        m1 = k.f("hm_assoc_off", m0, k.box(7), k.box(777))
        n, r = stats(k, m0, m1, 0)
        check(f"rqs {kind}: the scan of a new value holding it is conclusive (emitted>0, inconclusive 0)", r[3] == 0 and n > 0, f"n={n} receipt={r}")
        m2 = k.f("hm_assoc_off", m1, k.box(8), k.box(778))
        n, r = stats(k, m1, m2, m0)                       # the KEPT version holds it
        check(f"rqs {kind}: the scan of a kept version holding it is conclusive", r[3] == 0 and n > 0, f"n={n} receipt={r}")
    return kd.ok_all

def c_rqh(path):
    """what a block of the kind REFERENCES is kept: the replaced version's root, reached through the new value's block of the kind, is not released.
    Every node of the replaced version is reachable from its root, so a conclusive scan emits NOTHING (emitted 0, inconclusive 0 — the old kernel's
    inconclusive 1 is the red), and after the sweeps the root and its nodes are still there and still read."""
    for kind in KINDS:
        w = kd.W(path); k = w.k
        _, mk_ref = make_kind(k, kind)
        if mk_ref is None: continue
        m1 = k.mkmap(60)
        K = mk_ref(m1)                                       # the block of the kind, referencing the replaced version's root
        m2 = k.f("hm_assoc_off", k.f("hm_assoc_off", m1, k.box(3), k.box(33)), k.box(99999), K)   # (assoc s :prev <kind over s>)
        blocks = w.blocks(m1)                                 # m1's root and every node
        n, r = stats(k, m1, m2, 0)
        # a list holds an inline COPY of a root (list.vs list_conj_off): the copy keeps the real child nodes, and the original root block is dead
        lim = 1 if kind == "list" else 0
        check(f"rqh {kind}: the scan reads through the block of the kind (inconclusive 0) and keeps what it references whole (emitted <= {lim})",
              r[3] == 0 and n <= lim and r[2] > 0, f"n={n} receipt={r}")
        a = AO(w, m1, mark=0)
        a.write2(m2)
        settle(k)
        kept = [b for b in blocks if b != m1 and not w.freed(b)]
        check(f"rqh {kind}: after the sweeps every node of the referenced version is still allocated"
              + ("" if kind == "list" else " (and the root, which still reads)"),
              len(kept) == len(blocks) - 1 and (kind == "list" or (not w.freed(m1) and k.ld(k.f("hm_get_off", m1, k.box(5)) + 16) == 5)),
              f"{len(kept)} of {len(blocks) - 1} nodes kept; root freed={w.freed(m1)}")
    return kd.ok_all

# ================= (a) a collection stored as a map value; (b) a builder block
# Two measurement rules (found by the first run over the rebuilt kernel, 2026-10-14 10:10 PM ET: the kernel freed exactly what it should — swept 4 a write
# against the plain retire's 2 — and the first version of these checks read the TEST's own garbage as the retire's leak): (1) a value is built garbage-free
# (a vec_conj_off chain whose every intermediate is freed at once by the compiler's own mode-2 free, retire_tree_diff_free: a bare conj chain leaves 31 dead
# roots and 31 dead tail leaves a vector, which no retire owns; vec_conj_lin, the array builder's in-place build, leaves ~4 KB of unreachable garbage a
# 32-element build — MEASURED, scratch p7: 1,000 builds, every reachable block freed, still +4 regions; the L06 vec_conj_lin STOP's, not this unit's) from ONE shared pool of element boxes (an element is the program's: the one-level rule keeps it, and the pool makes the test say so), and (2)
# "freed" is read EXACTLY, right after the settle and before anything allocates (a freed slot is taken by the very next allocation of its class, so a
# freed-at-the-end count of a churn run reads reuse as survival); over the churn run the evidence is the slab's growth, the sweep's counter (swept a write)
# and the reuse of the replaced values' own addresses.
def mk_vec_clean(k, elems):
    assert len(elems) <= 32, "mode-2 frees of each intermediate are sound only while the tail leaf has not moved into the trie (<= 32 elements)"
    v = k.f("vec_create")
    for x in elems:
        nv = k.f("vec_conj_off", v, x); k.f("retire_tree_diff_free", v, nv); v = nv
    return v

def c_rqa(path, n=1000):
    own_x = has(kd.W(path).k, "retire_tree_diff_own")
    # ---- exact: one replacing write, the replaced vector's blocks, immediately after the settle
    for own in (False, True):
        w = kd.W(path); k = w.k
        pool = [k.box(i) for i in range(32)]
        V = mk_vec_clean(k, pool); m0 = map_with(w, 10, 777, V); a = AO(w, m0, mark=0); V2 = mk_vec_clean(k, pool)
        vb = w.blocks(V); a.write2(k.f("hm_assoc_off", a.cur, k.box(777), V2), own=own); settle(k)
        fr = [w.freed(b) for b in vb]
        if own:
            check("rqa: the replaced 32-element vector's own blocks (root and tail leaf) are freed once the write retires and the margin clears",
                  all(fr) and len(vb) == 2, f"own export {own_x}; blocks {[hex(b) for b in vb]} freed {fr}")
            check("rqa: what the replaced vector shared is kept (the element boxes, the new value's blocks)",
                  all(not w.freed(e) for e in pool) and all(not w.freed(b) for b in w.blocks(V2)), "")
        else:
            check("rqa control: the plain retire frees no value (today's rules, byte for byte)", not any(fr), f"freed {fr}")
    # ---- churn: n replacing writes
    res = {}
    for own in (False, True):
        w = kd.W(path); k = w.k
        pool = [k.box(i) for i in range(32)]
        m0 = map_with(w, 10, 777, mk_vec_clean(k, pool)); a = AO(w, m0, mark=0); olds = []
        def step(i):
            v = mk_vec_clean(k, pool); nv = k.f("hm_assoc_off", a.cur, k.box(777), v); olds.append(v); a.write2(nv, own=own)
        for i in range(40): step(i)
        settle(k); r0 = regions(k); c0 = k.counters()
        for i in range(n): step(40 + i)
        settle(k); r1 = regions(k); c1 = k.counters()
        res[own] = dict(grew=r1 - r0, swept=(c1["swept"] - c0["swept"]) / n, distinct=len(set(olds)), st=w.lstats(), cur=k.f("hm_get_off", a.cur, k.box(777)))
    print(f"INFO rqa: {n} replacing writes of a 32-element vector: plain grew {res[False]['grew']} regions (swept {res[False]['swept']:.1f} a write, {res[False]['distinct']} distinct replaced roots); "
          f"own grew {res[True]['grew']} (swept {res[True]['swept']:.1f} a write, {res[True]['distinct']} distinct roots, ledger used {res[True]['st']['used'] if res[True]['st'] else None})")
    check("rqa: 1,000 writes each replacing a map value (a 32-element vector) grow <= 3 regions (the replaced value's root and tail leaf are freed)",
          res[True]["grew"] <= 3, f"grew {res[True]['grew']} regions")
    check("rqa control: the same writes through the plain retire grow the slab (nothing of a value is freed)", res[False]["grew"] >= 8, f"grew {res[False]['grew']} regions")
    check("rqa: the sweep frees the value's two blocks as well as the path's two nodes (swept 4 a write, the plain retire's 2) and the replaced roots' slots are reused",
          res[True]["swept"] >= 3.9 and res[False]["swept"] <= 2.1 and res[True]["distinct"] <= 64, f"swept {res[True]['swept']} vs {res[False]['swept']}; {res[True]['distinct']} distinct roots of {n + 40}")
    check("rqa: the current value reads", res[True]["cur"] > 0)
    return kd.ok_all

def c_rqb(path, n=1000, cap=2000):
    own_x = has(kd.W(path).k, "retire_tree_diff_own")
    # ---- exact
    for own in (False, True):
        w = kd.W(path); k = w.k
        pool = [k.box(i % 50) for i in range(64)]
        h, d = mk_builder(k, pool, 64); m0 = map_with(w, 5, 9, h); a = AO(w, m0, mark=0); h2, d2 = mk_builder(k, pool, 64)
        a.write2(k.f("hm_assoc_off", a.cur, k.box(9), h2), own=own); settle(k)
        if own:
            check("rqb: a replaced builder's handle and data block are both freed once the write retires and the margin clears",
                  w.freed(h) and w.freed(d), f"own export {own_x}; handle freed={w.freed(h)} data freed={w.freed(d)}")
            check("rqb: the new builder and the shared element boxes are kept", not w.freed(h2) and not w.freed(d2) and all(not w.freed(e) for e in pool), "")
        else:
            check("rqb control: the plain retire frees no builder block (today's rules, byte for byte)", not w.freed(h) and not w.freed(d), f"handle freed={w.freed(h)} data freed={w.freed(d)}")
    # ---- churn: n relinearizations of a cap-slot builder
    res = {}
    for own in (False, True):
        w = kd.W(path); k = w.k
        elems = [k.box(i % 50) for i in range(cap)]
        hs = []
        def newb():
            h, d = mk_builder(k, elems, cap); hs.append((h, d)); return h
        m0 = map_with(w, 4, 5, newb()); a = AO(w, m0, mark=0)
        def step(i):
            nv = k.f("hm_assoc_off", a.cur, k.box(5), newb()); a.write2(nv, own=own)
        for i in range(10): step(i)
        settle(k); r0 = regions(k); c0 = k.counters()
        for i in range(n): step(10 + i)
        settle(k); r1 = regions(k); c1 = k.counters()
        res[own] = dict(grew=r1 - r0, swept=(c1["swept"] - c0["swept"]) / n, dd=len(set(d for h, d in hs)), total=len(hs))
    print(f"INFO rqb: {n} relinearizations of a {cap}-slot builder: plain grew {res[False]['grew']} regions (swept {res[False]['swept']:.1f} a write, {res[False]['dd']} distinct data blocks); "
          f"own grew {res[True]['grew']} (swept {res[True]['swept']:.1f} a write, {res[True]['dd']} distinct data blocks of {res[True]['total']})")
    check("rqb: 1,000 passes each replacing a 2,000-slot builder grow <= 3 regions", res[True]["grew"] <= 3, f"grew {res[True]['grew']}")
    check("rqb control: the same passes through the plain retire grow the slab (an 8 KB data block a pass is never freed)", res[False]["grew"] >= 6, f"grew {res[False]['grew']}")
    check("rqb: the sweep frees the handle and the data block as well as the path's nodes (swept 4 a write, the plain retire's 2) and the data blocks' slots are reused",
          res[True]["swept"] >= 3.9 and res[False]["swept"] <= 2.1 and res[True]["dd"] <= 64, f"swept {res[True]['swept']} vs {res[False]['swept']}; {res[True]['dd']} distinct data blocks of {res[True]['total']}")
    # a builder two versions share (one map entry reaches it, the other version too) is not freed while either holds it
    w2 = kd.W(path); k2 = w2.k; h, d = mk_builder(k2, [k2.box(1), k2.box(2)])
    mA = map_with(w2, 5, 9, h); aA = AO(w2, mA, mark=0)
    mB = k2.f("hm_assoc_off", mA, k2.box(1), k2.box(41)); aB = AO(w2, mB, mark=0)    # B's version shares the builder entry with A's
    aA.write2(k2.f("hm_assoc_off", aA.cur, k2.box(9), k2.box(0)), own=True)            # A replaces the builder
    settle(k2)
    check("rqb: a builder another atom's version still reaches is kept (the ledger counts the handle and its data block)",
          not w2.freed(h) and not w2.freed(d), f"handle freed={w2.freed(h)} data freed={w2.freed(d)}")
    return kd.ok_all

# ================= (d) N9: the ledger's spend on plain scalar leaves of adopted pages
def c_rqd(path, keys=1500):
    W = kd._adopted_world(path, 8); k, kdc = W["k"], W["kdc"]
    for i in range(3): assert W["adopt"](i) > 0
    x0 = k.f("eve_slot_resolve", W["slots"][0]); P = kdc.region_base(x0)
    # carve `keys` distinct INT32 boxes inside page 0's region (test data written into the adopted image: boxes of the kernel layout)
    leaves = []
    base = x0 + 4096
    for j in range(keys):
        b = base + 64 * j; assert kdc.region_base(b) == P and b + 64 < P + (1 << 20)
        zero(k, b, 64); k.f("eve_int32_cid", b); k.st(b + 16, 100000 + j); leaves.append(b)
    m = k.f("hm_create")
    for j, b in enumerate(leaves): m = k.f("hm_assoc_off", m, k.box(j), b)
    h = k.f("alloc_block", 6)
    held0 = k.f("eve_region_held", P)
    k.f("retire_hold_begin", h | 1, 0, m)
    o = k.f("alloc_block", 4)
    for i in range(16): k.st(o + 4 * i, 0x5EED5EED)
    k.f("retire_ledger_stats", o); used = k.ld(o); degraded = k.ld(o + 4); k.f("free_block_off", o)
    held1 = k.f("eve_region_held", P)
    print(f"INFO rqd: {keys} keys over {keys} distinct adopted-page leaves: ledger used {used} ({used / keys:.2f} an entry a key); region held {held0} -> {held1}; degraded {degraded}")
    check(f"rqd: {keys} distinct adopted-page plain leaves cost no per-leaf ledger entry (used < 0.6 x keys: the nodes' share, not the leaves')",
          used < 0.6 * keys, f"used {used} for {keys} keys")
    check("rqd: the leaves' region is held while the map is stored", held1 >= held0 + 1, f"held {held0} -> {held1}")
    # a second root sharing every leaf, then the first released: the region stays held (the second still reaches them)
    m2 = k.f("hm_assoc_off", m, k.box(5), k.box(5)); h2 = k.f("alloc_block", 6)
    k.f("retire_hold_begin", h2 | 1, 0, m2)
    k.f("retire_hold_end", m)
    held2 = k.f("eve_region_held", P)
    check("rqd: a second root that shares the leaves keeps the region held after the first is released", held2 >= 1, f"held {held2}")
    k.f("retire_hold_end", m2)
    held3 = k.f("eve_region_held", P)
    check("rqd: after the last root is released the region hold is back to its start (no leak, no negative)", held3 == held0, f"held {held0} -> {held3}")
    # a persisted slab's run start (pm_hold_reset: eve_hold_reset zeroes every region count, THEN retire_hold_rebuild re-takes one hold per live ledger
    # entry of an adopted page): the region's one entry is one hold, exactly what the leaf edges took, and the release balances
    h3 = k.f("alloc_block", 6); m3 = k.f("hm_assoc_off", m, k.box(9), k.box(9))
    k.f("retire_hold_begin", h3 | 1, 0, m3)
    hs = k.f("eve_region_held", P)
    k.f("eve_hold_reset"); hz = k.f("eve_region_held", P)
    nb = k.f("retire_hold_rebuild"); hr = k.f("eve_region_held", P)
    k.f("retire_hold_end", m3); he = k.f("eve_region_held", P)
    check("rqd: a run-start reset + rebuild gives the region back exactly one hold for its one ledger entry (not one per leaf), and the release balances",
          hs == held0 + 1 and hz == 0 and hr == 1 and he == 0, f"stored {hs}, reset {hz}, rebuilt {hr} (rebuild answered {nb}), released {he}")
    return kd.ok_all

# ================= (l) the list arm of the ledger
def c_rql(path):
    w = kd.W(path); k = w.k
    L = mk_list(k, [k.box(1), k.box(2), k.box(3)])                       # root, n1 -> n2 -> n3
    n1 = k.f("list_head_off", L); n2 = k.f("list_node_next", n1); n3 = k.f("list_node_next", n2)
    B = k.f("list_rest", L)                                              # B's list: a new root whose head is n2 (n2, n3 shared)
    check("rql: the second list shares the first's second node", k.f("list_head_off", B) == n2, f"head {k.f('list_head_off', B)} vs n2 {n2}")
    aA = AO(w, L, mark=0); aB = AO(w, B, mark=0)
    other = k.mkmap(5)
    aA.write2(other)                                                     # A lets go of its list: R, n1, n2, n3 are dead as A's structure
    settle(k)
    check("rql: the first list's root and head node (held by nobody) are freed", w.freed(L) and w.freed(n1), f"root freed={w.freed(L)} n1 freed={w.freed(n1)}")
    check("rql: the nodes the second atom's list shares are NOT freed (the ledger counted B's list nodes)", not w.freed(n2) and not w.freed(n3),
          f"n2 freed={w.freed(n2)} n3 freed={w.freed(n3)}")
    return kd.ok_all

# ================= (e) a let-bound vector of closures
def c_rqe(path):
    """the form binds a VECTOR of closures over an adopted-page value (the leg's eve_region_bind / _unbind): the closures' captures are held; the
    binding's exit gives them back. probe_rand.py runs the randomized version (PROBE_RAND_BIND_KINDS=14415)."""
    W = kd._adopted_world(path, 14); k, kdc = W["k"], W["kdc"]
    for i in range(3): assert W["adopt"](i) > 0
    X = [k.f("eve_slot_resolve", W["slots"][i]) for i in range(3)]; P = [kdc.region_base(x) for x in X]
    held = lambda p: k.f("eve_region_held", p)
    c1 = mk_clo(k, [X[0]]); c2 = mk_clo(k, [X[1]])
    v = mk_vec(k, [c1, c2])
    inner = k.f("hm_assoc_off", k.f("hm_create"), k.box(1), mk_vec(k, [mk_clo(k, [X[2]])]))   # a map holding a vector of closures
    h0 = [held(p) for p in P]
    t = k.f("eve_region_bind", v); t2 = k.f("eve_region_bind", inner)
    h1 = [held(p) for p in P]
    check("rqe: binding a vector of closures holds what the closures capture (two holds)", t == 2 and h1[0] == h0[0] + 1 and h1[1] == h0[1] + 1, f"bind answered {t}; held {h0} -> {h1}")
    check("rqe: binding a map holding a vector of a closure holds the nested capture", t2 == 1 and h1[2] == h0[2] + 1, f"bind answered {t2}; held {h0} -> {h1}")
    u2 = k.f("eve_region_unbind", inner); u = k.f("eve_region_unbind", v)
    h2 = [held(p) for p in P]
    check("rqe: the exit gives every hold back (exact: held == start, no list entry left)", u == 2 and u2 == 1 and h2 == h0, f"unbind answered {u},{u2}; held {h2} vs {h0}")
    return kd.ok_all


# ================= (m) M2's parking composes with the queue
def c_rqm(path):
    """the unified line's M2 (a held list entry is PARKED off the list and re-queued by the release that unholds it) and this unit's nominations in
    one kernel: a nominee the ledger still counts — the replaced value is ALSO stored in a second atom — is parked, not freed; the second atom's
    plain release (no nomination of its own) takes its count to 0, the drain hands the entry back with its original stamp, and the sweep frees it."""
    w = kd.W(path); k = w.k
    V = mk_vec(k, [k.box(i) for i in range(32)])                          # one value, two atoms
    mA = map_with(w, 10, 777, V); mB = map_with(w, 5, 100001, V)
    aA = AO(w, mA, mark=0); aB = AO(w, mB, mark=0)
    vb = w.blocks(V)
    own = has(k, "retire_tree_diff_own")
    aA.write2(k.f("hm_assoc_off", aA.cur, k.box(777), k.box(0)), own=True)       # A lets go of V: nominated (own), counted by B
    settle(k); st = w.lstats()
    live = [b for b in vb if not w.freed(b)]
    check("rqm: a nominee another atom still holds is PARKED, never freed (every block of the value allocated, parked >= 1)",
          len(live) == len(vb) and st["parked"] >= 1, f"own export {own}; {len(live)} of {len(vb)} blocks allocated; parked {st['parked']}; {k.counters()}")
    cur = k.f("hm_get_off", aB.cur, k.box(100001))
    check("rqm: the second atom's value is still the parked nominee, allocated", cur == V and not w.freed(cur), f"cur {cur} V {V}")
    aB.write2(k.f("hm_assoc_off", aB.cur, k.box(100001), k.box(0)), own=False)  # B lets go by a PLAIN write: the release unholds, the drain re-queues
    settle(k); st2 = w.lstats()
    gone = sum(1 for b in vb if w.freed(b))
    check("rqm: when the last holder lets go the drain re-queues the parked nominee and the sweep frees it (all blocks freed, parked back to 0)",
          gone == len(vb) and st2["parked"] == 0, f"{gone} of {len(vb)} freed; parked {st['parked']} -> {st2['parked']}; {k.counters()}")
    return kd.ok_all


# ================= (p) the positional diff of a replaced value against its new counterpart: shared structure is kept
def c_rqp(path):
    """a replaced value that SHARES structure with its replacement (a path-copying conj: the trie of a 100-element vector is the new value's too) —
    own mode frees the nodes the new value does not share and keeps the rest; the new value reads whole, every element, afterwards"""
    w = kd.W(path); k = w.k
    pool = [k.box(i) for i in range(100)]
    V = mk_vec(k, pool); extra = k.box(777)        # a bare conj chain: mk_vec_clean's mode-2 frees would free a tail leaf the next conj MOVES into the trie (a positional diff cannot tell a move)
    V2 = k.f("vec_conj_off", V, extra)                                  # path copy: a new root and tail, the trie shared with V
    vb, v2b = w.blocks(V), w.blocks(V2)
    shared = [b for b in vb if b in set(v2b)]; dead = [b for b in vb if b not in set(v2b)]
    m0 = map_with(w, 10, 777, V); a = AO(w, m0, mark=0)
    a.write2(k.f("hm_assoc_off", a.cur, k.box(777), V2), own=True); settle(k)
    check("rqp: the nodes the replaced vector does not share with its replacement are freed (the old root at least)",
          len(dead) >= 1 and all(w.freed(b) for b in dead), f"V {len(vb)} blocks, V2 {len(v2b)}, shared {len(shared)}, dead {len(dead)} freed {[w.freed(b) for b in dead]}")
    check("rqp: every node the two share is kept", len(shared) >= 1 and all(not w.freed(b) for b in shared), f"{len(shared)} shared, freed {[w.freed(b) for b in shared]}")
    got = [k.ld(k.f("vec_nth_off", V2, i) + 16) for i in range(101)]
    want = [k.ld(b + 16) for b in pool] + [777]
    check("rqp: the new vector reads whole after the sweep (101 elements)", got == want, f"{sum(1 for g, x in zip(got, want) if g != x)} wrong of 101")
    # the same for a MAP value: a 200-key map replaced by its path-copying assoc (a new root and the nodes down one path)
    Mv = k.mkmap(200); Mv2 = k.f("hm_assoc_off", Mv, k.box(5), k.box(555))
    mb, m2b = w.blocks(Mv), w.blocks(Mv2)
    shared = [b for b in mb if b in set(m2b)]; dead = [b for b in mb if b not in set(m2b)]
    a2 = AO(w, map_with(w, 10, 778, Mv), mark=0)
    a2.write2(k.f("hm_assoc_off", a2.cur, k.box(778), Mv2), own=True); settle(k)
    check("rqp: a replaced 200-key map's nodes the new map does not share are freed, the shared ones kept",
          len(dead) >= 2 and all(w.freed(b) for b in dead) and len(shared) >= 1 and all(not w.freed(b) for b in shared),
          f"{len(mb)} blocks, {len(shared)} shared (freed {sum(1 for b in shared if w.freed(b))}), {len(dead)} dead (freed {sum(1 for b in dead if w.freed(b))})")
    bad = [i for i in range(200) if (lambda v: v <= 0 or k.ld(v + 16) != (555 if i == 5 else i))(k.f("hm_get_off", Mv2, k.box(i)))]
    check("rqp: the new map reads whole after the sweep (200 keys)", not bad, f"{len(bad)} wrong of 200")
    return kd.ok_all


# ================= (f) a binding of a small collection costs nothing when no page was ever adopted
_PAIRS_WAT = """(module
  (import "kernel" "eve_region_bind" (func $b (param i32) (result i32)))
  (import "kernel" "eve_region_unbind" (func $u (param i32) (result i32)))
  (func (export "pairs") (param $n i32) (param $v i32)
    (loop $l (drop (call $b (local.get $v))) (drop (call $u (local.get $v))) (local.set $n (i32.sub (local.get $n) (i32.const 1))) (br_if $l (local.get $n)))))"""
def bind_ns(k, v, n=100000, reps=3):
    """best-of-reps nanoseconds per (eve_region_bind + eve_region_unbind) pair of v, the loop running inside wasm (no Python call between the two)"""
    import wasmtime as wt
    lk = wt.Linker(k.engine); lk.define(k.store, "env", "memory", k.mem); lk.define_instance(k.store, "kernel", k.inst)
    ex = lk.instantiate(k.store, wt.Module(k.engine, wt.wat2wasm(_PAIRS_WAT))).exports(k.store)
    best = None
    for _ in range(reps):
        t0 = time.perf_counter(); ex["pairs"](k.store, n, v); dt = time.perf_counter() - t0
        best = dt if best is None else min(best, dt)
    return best / n * 1e9

def c_rqf(path):
    """eve.vs _hold_coll: a slab with no page table has never adopted a page, so a closure's captures cannot lie in one and a bound collection needs no
    reading. Measured on the first round-5 build (scratch rq_cost.py): a let-bound vector of two boxes cost 246 ns a bind + unbind against a box's 37 ns, eight
    elements 1,100 ns — every program that binds a small vector paid it. Here: the same loop is within a few times a box's, whatever the collection's size,
    when nothing was ever adopted (a generous ratio, the box's own cost is ~35 ns and a box is the noise floor)."""
    W = kd._adopted_world(path, 4); k, kdc = W["k"], W["kdc"]          # pages exist to adopt, none adopted yet: no page table
    w = None
    b = bind_ns(k, k.box(7))
    mm = k.f("hm_create")
    for i in range(8): mm = k.f("hm_assoc_off", mm, k.box(i), k.box(100 + i))
    vals = [("vec2", mk_vec(k, [k.box(i) for i in range(2)])), ("vec8", mk_vec(k, [k.box(i) for i in range(8)])),
            ("vec64", mk_vec(k, [k.box(i) for i in range(64)])), ("map8", mm),
            ("clo2", mk_vec(k, [mk_clo(k, [k.box(1)]), mk_clo(k, [k.box(2)])]))]
    for name, v in vals:
        t = bind_ns(k, v)
        print(f"INFO rqf: {name} bind + unbind {t:.1f} ns vs a box's {b:.1f} ns (load average {os.getloadavg()[0]:.1f})")
        check(f"rqf: {name} with no page table: bind + unbind within 4x a box's", t <= 4 * b + 30, f"{t:.1f} ns vs box {b:.1f} ns")
    # a table created between a bind and its unbind: the unbind takes nothing it did not take (the held count and the list's depth are unchanged)
    v = mk_vec(k, [mk_clo(k, [k.box(1)]), mk_clo(k, [k.box(2)])])
    t_bind = k.f("eve_region_bind", v)
    assert W["adopt"](0) > 0
    X = k.f("eve_slot_resolve", W["slots"][0]); P = kdc.region_base(X)
    k.f("eve_region_bind", X)
    def depth():
        o = k.f("alloc_block", 3); k.f("eve_hold_stats", o); d = k.ld(o); k.f("free_block_off", o); return d
    d0, h0 = depth(), k.f("eve_region_held", P)
    u = k.f("eve_region_unbind", v)
    check("rqf: a table created between a bind and its unbind: the unbind releases nothing it did not take (another binding's hold stays)",
          t_bind == 0 and u == 0 and depth() == d0 and k.f("eve_region_held", P) == h0 == 1, f"bind {t_bind}, unbind {u}, depth {d0}->{depth()}, held {h0}->{k.f('eve_region_held', P)}")
    k.f("eve_region_unbind", X)
    check("rqf: the other binding's own unbind then gives its hold back", k.f("eve_region_held", P) == 0 and depth() == d0 - 1, f"held {k.f('eve_region_held', P)} depth {depth()}")
    return kd.ok_all


# ================= (i) 5.30 — an UNBOUND argument across a sibling row's eviction (OPEN, named: red by design)
def c_rqi(path):
    """the unification plan's check 5.30, shape 1 (the unification plan of 2026-10-14, section 3.1): `(f (get m :a) (get m2 :b))`
    — row 1 answers X (a block of adopted page P) and unpins, and X is NOT bound by a let (an argument in flight: no r.h, so no hold); row 3, a sibling, runs the
    policy and evicts P and two more pages; row 2 (f) pins, faults, adopts a page and reads X. kernel_direct.py `mf1` is this replay WITH the binding hold (the
    compiled form's let) and passes; this is the same replay without it. Round 2b's design takes the hold where a value becomes the form's data and a row's answer
    holds nothing (the round-1 audit's B1: holding every answer for the unit claimed +144 regions over a 140-page scan); the answer-hold the other line carried
    (`pm_leave`) is gone with the unification. RESULT TODAY: the adoption reuses P's region and X reads another page's bytes — an OPEN producer gap against the
    ruling (a value a form holds always reads its own bytes; an argument in flight is the form's data), not closed by this round: the queue's own mode is OFF for
    every program writer, so this round neither widens nor narrows it. Exact failing command:
        python3 vs/test-xfail/retirement-epochs/rq_direct.py <kernel.wasm> rqi        (exit 1 while the gap is open; INFO line prints the numbers)"""
    W = kd._adopted_world(path); k, kdc, slots, adopt, row = W["k"], W["kdc"], W["slots"], W["adopt"], W["row"]
    for i in range(3): assert adopt(i) > 0
    x = row(lambda: k.f("eve_slot_resolve", slots[0]))                     # row 1's answer, held by nothing
    P = kdc.region_base(x)
    st = row(lambda: [k.f("eve_region_release", kdc.region_base(k.f("eve_slot_resolve", slots[i]))) for i in range(3)])
    def row2():
        q = adopt(10); return q, (k.ld(x + 16), k.ld(x + 20))
    q, got = row(row2)
    print(f"INFO rqi: X in region {P:#x}; row 3's evictions stamped {st}; row 2's adoption took {q:#x}; X reads marker {got[0]} seed {got[1]:#x} (its own: 0, 0x5eed0000)", flush=True)
    check("rqi (5.30, OPEN GAP): an UNBOUND argument produced by an earlier row reads its own bytes after a sibling row's policy run evicted its page",
          q != P and got == (0, 0x5eed0000), f"adoption {q:#x} vs X's region {P:#x}, X reads {got}")
    return kd.ok_all

# ================= (j) 5.30 — the same replay with the hold the emitted frame takes
def c_rqj(path):
    """rqi's replay with the call-argument hold (jit_wasm.vs THE CALL-ARGUMENT HOLDS; the unification plan's check 5.30, shape 1): the compiled frame calls r.h on X
    where X is produced (leg:r.h = pg_hold_bind -> kernel eve_region_bind) and r.l after the callee's answer (leg:r.l = pg_hold_release -> eve_region_unbind), so the
    sibling row's policy run still evicts X's page (residency is the bound's) but the callee's adoption cannot take X's region. The kernel calls here are exactly
    the legs' (kernel_direct.py `mf1` is the same replay for a let-bound X). The emitted frames themselves are run by frame_exec.py E8."""
    W = kd._adopted_world(path); k, kdc, slots, adopt, row = W["k"], W["kdc"], W["slots"], W["adopt"], W["row"]
    for i in range(3): assert adopt(i) > 0
    x = row(lambda: k.f("eve_slot_resolve", slots[0]))                     # row 1's answer: the argument X
    P = kdc.region_base(x)
    took = k.f("eve_region_bind", x)                                        # r.h, right where X is produced
    st = row(lambda: [k.f("eve_region_release", kdc.region_base(k.f("eve_slot_resolve", slots[i]))) for i in range(3)])   # the sibling row's policy run
    during = k.f("eve_region_held", P)
    def row2():
        q = adopt(10); return q, (k.ld(x + 16), k.ld(x + 20))
    q, got = row(row2)                                                      # the callee: pins, adopts, reads X
    still = k.f("eve_region_held", P)
    gave = k.f("eve_region_unbind", x)                                      # r.l, after the callee's answer
    print(f"INFO rqj: X in region {P:#x}; r.h took {took}; row 3's evictions stamped {st}; held {during} while the sibling and the callee ran; row 2's adoption took {q:#x}; X reads marker {got[0]} seed {got[1]:#x}; r.l gave {gave}", flush=True)
    check("rqj (5.30): an argument held where it is produced (r.h) reads its own bytes after a sibling row's policy run evicted its page — the callee's adoption does not take its region",
          q != P and got == (0, 0x5eed0000) and took == 1 and during == 1 == still, f"adoption {q:#x} vs X's region {P:#x}, X reads {got}, held {during}/{still}")
    check("rqj (5.30): r.l after the answer gives the hold back: X's region is claimable again (held 0, the next adoption takes it)",
          gave == 1 and k.f("eve_region_held", P) == 0, f"gave {gave}, held {k.f('eve_region_held', P)}")
    return kd.ok_all

CHECKS = dict(rqa=c_rqa, rqb=c_rqb, rqc=c_rqc, rqs=c_rqs, rqh=c_rqh, rqd=c_rqd, rql=c_rql, rqe=c_rqe, rqm=c_rqm, rqp=c_rqp, rqf=c_rqf, rqi=c_rqi, rqj=c_rqj)
if __name__ == "__main__":
    path = sys.argv[1]; names = sys.argv[2:] or [n for n in CHECKS if n != "rqi"]
    for n in names:
        print(f"==== {n}", flush=True); t0 = time.perf_counter()
        CHECKS[n](path); print(f"==== {n} done in {time.perf_counter() - t0:.1f}s", flush=True)
    print("RESULT " + ("ALL PASS" if kd.ok_all else "SOME FAIL")); sys.exit(0 if kd.ok_all else 1)
