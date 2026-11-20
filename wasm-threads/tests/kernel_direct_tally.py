#!/usr/bin/env python3
"""KERNEL-LEVEL TALLY RIG (atom-domain implementation, Phase 1; plan vs/docs/reclaim/atom-domains-plan.md rev 2). The
spike's shapes (vs/spike/atom-domain/spike.py T1-T9) and the audit's probes (gaps.py G1, G2, G7, and G3-G5, G8 that ride
the same mechanism), run on the REAL BUILT KERNEL: the counts, the deferred release, the flush, the allocation log, the
page labels and the foreign refusal are kernel.wasm's (tally.vs), driven through its exports. Python here only builds
values through the program runtime's rows, reads memory to check what survived, and plays the scope's role (a scope is
a slot atom whose state is a map of its temporaries; the toss drops it). Tooling, not product code (tooling is
Python).

usage: kernel_direct_tally.py [--kernel K] [--runtime R] [--pr P] [test ...]   (no test names: all). One RESULT line per
test, then TALLY: n/m PASS. The program runtime module is wat2wasm of program-runtime.wat (--enable-threads
--enable-exceptions --enable-multi-memory), as the other kernel-direct rigs assemble it.
"""
import argparse, ctypes, os, random, struct, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "spike", "atom-domain"))
import spike                                                    # the layout readers (Slab: node_parts, reach, get, …)
from spike import Slab, build_map, map_whole

KDIR = os.path.join(HERE, "..", "..", "src", "vs", "kernel", "wasm")
RESULTS = []


def result(name, ok, detail):
    RESULTS.append((name, ok))
    print("RESULT %-36s %s  %s" % (name, "PASS" if ok else "FAIL", detail), flush=True)


class Foreign(Exception):
    pass


class TD:
    """the runtime domain as the kernel keeps it: tally_atom_* rows, the reader ring, the flush"""
    STATS = ["holds", "drops", "zeros", "taken", "freed", "ovf", "unheld", "lostfree", "unknown", "published",
             "forgot", "flushes", "entries", "queued"]

    def __init__(self, S, th=0):
        self.S, self.t = S, S.t[th]
        self.K = self.t.K

    def k(self, th=None): return (th or self.t).K

    # every value is built on THIS domain view's own thread (its instance's allocations go to its own open log)
    def box(self, i):
        b = self.t.P["leg:runtime.box-i32"](i)
        if self.K["tally_count"](b) == -1: self.K["tally_permanent"](b)     # the cache's hold (hold_cached)
        return b
    def fresh(self, v): return self.t.R["runtime_box_i32"](v)
    def map0(self): return self.t.pr("rt-map0")()
    def passoc(self, m, k, v): return self.t.pr("rt-passoc")(m, self.box(k), v)
    def dissoc(self, m, k): return self.t.pr("rt-map-dissoc")(m, self.box(k))

    def atom(self, v=None, th=None):
        return self.k(th)["tally_atom_new"](self.map0() if v is None else v)

    def peek(self, a, th=None): return self.k(th)["tally_atom_value"](a)

    def swap(self, a, f, th=None, flush=True, lose=False):
        """one write attempt: pin, log open, read, apply, CAS, log close (won: forget; lost: free the attempt's own),
        unpin, flush. `lose`: the CAS is made to lose (another write lands between the read and the CAS)"""
        K = self.k(th)
        e = K["retire_begin_read"]()
        K["tally_log_open"]()
        old = K["tally_atom_value"](a)
        new = f(old)
        if lose:
            # the interloper: ANOTHER THREAD's whole write lands between this attempt's read and its CAS (its own
            # instance, its own log), so this attempt's CAS loses with its log still open
            other = TD(self.S, 1 if (th or self.t) is self.S.t[0] else 0)
            other.swap(a, lambda o: other.fresh_map_of(o), flush=False)
            r = K["tally_atom_cas"](a, old, new)
        else:
            r = K["tally_atom_cas"](a, old, new)
        freed_lost = K["tally_log_close"](1 if r == 1 else 0)
        K["retire_end_read"](e)
        if flush: self.quiesce(th)
        if r == -2:
            raise Foreign("swap!: value allocated in atom domain %d (foreign); the atom is in domain %d (runtime)"
                          % (K["alloc_page_label"](new), K["alloc_page_label"](a)))
        if r != 1 and not lose:
            raise RuntimeError("lost CAS (single writer)")
        return (new, freed_lost) if lose else new

    def fresh_map_of(self, old):
        return self.S.passoc(old, self.box(999999), self.fresh(999999))

    def drop(self, x, th=None):
        self.k(th)["tally_drop"](x)

    def quiesce(self, th=None):
        """the flush with no reader pinned: two epochs past everything queued, then the flush (which runs again over
        the children it queues). With a reader pinned the epoch gate holds what it may still reach"""
        K = self.k(th)
        if K["retire_min_safe_epoch"]() == K["retire_epoch_current"]():
            K["retire_epoch_inc"](); K["retire_epoch_inc"]()
        return K["tally_flush"]()

    def stats(self):
        K = self.K
        out = K["alloc_block"](4)
        K["tally_stats"](out)
        d = {n: self.S.ld(out + 4 * i) for i, n in enumerate(self.STATS)}
        K["free_block_off"](out)
        return d

    def count(self, b): return self.K["tally_count"](b)
    def is_free(self, b): return self.S.is_free(b)

    # THE FREE TRACE (tally.vs tally_trace): every block the tally freed, in order — "free now" is no witness (a freed
    # block may be handed out again at once), membership here is
    def mark(self): return self.S.ld(self.S.trace + 4)
    def freed(self, since=0):
        n = self.S.ld(self.S.trace + 4)
        assert n <= self.S.trace_cap, "free trace overflow"
        return {self.S.ld(self.S.trace + 8 + 4 * i) for i in range(since, n)}


class Scope:
    """a scope: a slot atom of the runtime domain; its state (a map) holds its temporaries as counted references; the
    toss drops the scope atom and every atom the scope made (an adopted one stays: its adopter holds it)"""
    def __init__(self, D, th=None):
        self.D, self.th = D, th
        self.atom = D.atom(th=th)
        self.made = []

    def put(self, key, builder):
        D = self.D
        return D.swap(self.atom, lambda old: D.passoc(old, key, builder()), th=self.th)

    def get(self, key): return self.D.S.get(self.D.peek(self.atom, self.th), key)

    def make_atom(self, v):
        a = self.D.atom(v, th=self.th); self.made.append(a); return a

    def promote(self, key, target, tkey):
        """ADOPTION IS A STORE: the target's write holds the scope's reference (no copy, no forward table)"""
        D = self.D
        ref = self.get(key)
        D.swap(target, lambda old: D.passoc(old, tkey, ref), th=self.th)
        return ref

    def toss(self):
        D = self.D
        D.drop(self.atom, self.th)
        for a in self.made: D.drop(a, self.th)
        D.quiesce(self.th)


def churn(D, n=3000):
    """fresh allocations that reuse freed slots (no allocator-id switch)"""
    for i in range(n): D.fresh(900000 + i)


PERM = 2147483647


def struct_alloc(K, shape, flags=0):
    """sstruct.vs struct_alloc: [shape flags] since c-speed U2.1 K6a (the constructor writes the flags byte @+257),
    [shape] before it — whichever the kernel under test exports"""
    try:
        return K["struct_alloc"](shape, flags)
    except Exception as e:
        if "parameters provided" not in str(e): raise
        return K["struct_alloc"](shape)


def hold_cached(S):
    """THE BOX CACHE'S HOLD (a Phase 3 census row). leg:runtime.box-i32 (program_runtime.vs cbox_i32) stores every box it
    mints into its cache ($bcache below 4096, $bdm past it) and hands the cached one out again — the cache is a HOLDER,
    and a store into it must count (the store rule). The base program runtime these rigs link predates that row, so the
    rig takes the cache's hold for each box the leg hands out (one already counted is left alone). Without it a scope's
    toss frees a box the cache still hands out (MEASURED on kernel ef979111: S-T4 ML-9 read a map whose cached key box
    the ML-1a task's toss had freed). A block the cache holds is not any value's own: `reach` — the blocks whose fate a
    test checks — leaves it out"""
    K = S.t[0].K
    raw, reach = S.box, S.reach
    def box(v):
        b = raw(v)
        if K["tally_count"](b) == -1: K["tally_permanent"](b)
        return b
    def owned_reach(v, acc=None):
        if acc is not None: return reach(v, acc)               # a recursive step: the shared accumulator
        return {b for b in reach(v) if K["tally_count"](b) != PERM}
    S.box, S.reach = box, owned_reach


def world(args, nthreads=2):
    S = Slab(args.kernel, args.pr, nthreads)
    hold_cached(S)
    S.trace = S.t[0].K["claim_region"]()                      # a 1-MB region: [cap][n][offsets…]
    S.trace_cap = (1048576 - 8) // 4
    ctypes.c_int32.from_address(S.W.base + S.trace).value = S.trace_cap
    ctypes.c_int32.from_address(S.W.base + S.trace + 4).value = 0
    for t in S.t: t.K["tally_trace"](S.trace)
    # THE STATS ARM (tally.vs tally_stats_arm, 1BRC Unit 1 T1 item 7): holds, drops, zeros, taken, published, forgot,
    # flushes and the private free's freed are counted only when armed; armed here, before any check's first D.stats()
    S.t[0].K["tally_stats_arm"](1)
    return S


# ═══ PHASE 1 — the tally core ═════════════════════════════════════════════════════════════════════════════════════════

def t1_zero_copy(args):
    """T1: promotion is adoption — a store: the adopter holds the scope's own blocks; what it allocates is its path copy"""
    S = world(args); D = TD(S)
    parent = D.atom()
    rows = []
    for n in (1000, 10000, 30000):
        sc = Scope(D)
        sc.put(1, lambda: build_map(S, n, 0))
        R = sc.get(1); rreach = S.reach(R)
        before = S.reach(D.peek(parent))
        sc.promote(1, parent, 100 + n % 97)
        after = S.reach(D.peek(parent))
        same = S.get(D.peek(parent), 100 + n % 97) == R
        new_blocks = len(after - before - rreach)
        sc.toss(); churn(D)
        whole = map_whole(S, S.get(D.peek(parent), 100 + n % 97), n, 0)
        rows.append((n, same, new_blocks, len(rreach), whole, D.count(R)))
    ok = all(r[1] and r[4] for r in rows) and max(r[2] for r in rows) <= 8
    result("T1 zero-copy promotion", ok, " | ".join(
        "N=%d adopter holds the scope's own blocks %s; blocks the adoption allocated %d (the result reaches %d); whole after the toss %s; the result's count after the toss %d" % r
        for r in rows))


def t2_toss_reclaims(args):
    """T2: the toss reclaims every leftover (no scan: the scope's hold goes, the counts release the rest)"""
    S = world(args); D = TD(S)
    parent = D.atom()
    sc = Scope(D)
    sc.put(1, lambda: build_map(S, 2000, 0))
    temps, every = [], set()
    for k in range(2, 7):
        sc.put(k, lambda k=k: build_map(S, 300, k * 1000))
        every |= S.reach(sc.get(k))
        for j in range(3):
            sc.put(k, lambda k=k, j=j: S.passoc(sc.get(k), D.box(j), D.fresh(77)))
            every |= S.reach(sc.get(k))
        temps.append(sc.get(k))
    R = sc.get(1)
    every -= S.reach(R)
    sc.promote(1, parent, 7)
    st0 = D.stats()
    sc.toss()
    fr = D.freed()
    still = [b for b in every if b not in fr]
    st1 = D.stats()
    churn(D)
    whole = map_whole(S, S.get(D.peek(parent), 7), 2000, 0)
    ok = not still and whole and st1["unheld"] == 0
    result("T2 toss reclaims leftovers", ok, "leftover blocks %d, still allocated after the toss %d; result whole after churn %s; the toss freed %d; unheld drops %d"
           % (len(every), len(still), whole, st1["freed"] - st0["freed"], st1["unheld"]))


def t3_foreign(args):
    """T3: a value whose root lies on another domain's page (its LABEL) is refused, loudly; the atom keeps its value"""
    S = world(args); D = TD(S); K = D.K
    a = D.atom(build_map(S, 10, 0)); before = D.peek(a)
    me = K["alloc_current_thread_id"]()
    K["alloc_set_current_thread_id"](0x40000000 | (4 << 16) | 1)       # a true domain crossing: domain 4's allocator id
    fv = build_map(S, 10, 500)
    K["alloc_set_current_thread_id"](me)
    try:
        D.swap(a, lambda old: fv); raised = None
    except Foreign as e:
        raised = str(e)
    ok = raised is not None and D.peek(a) == before and map_whole(S, D.peek(a), 10, 0) and K["alloc_page_label"](fv) == 4
    result("T3 foreign value refused", ok, "raised: %s; atom unchanged %s; the foreign root's page label %d, the atom's %d"
           % (raised, D.peek(a) == before, K["alloc_page_label"](fv), K["alloc_page_label"](a)))


def t4_uaf_classes(args):
    """T4: the work's use-after-free classes as tally shapes (the caches' and tables' blocks are PERMANENT holds: the
    sites that mint them call tally_permanent, emulated here — Phase 2 wires the sites)"""
    S = world(args); D = TD(S); K = D.K
    frame = D.atom()
    # ML-1a: a cached box (the cache holds it forever) used as a scope temporary; the scope tossed
    cached = S.box(3007); K["tally_permanent"](cached); m1a = D.mark()
    sc = Scope(D); sc.put(1, lambda: D.passoc(D.map0(), 2, cached)); sc.toss(); churn(D)
    r1 = cached not in D.freed(m1a) and S.box(3007) == cached and S.ld(cached + 16) == 3007
    # ML-1b: an intern-table insert (the table holds it forever) used as a scope temporary; control: no table hold
    def intern(text):
        buf = K["alloc_block"](6); ctypes.memmove(S.W.base + buf, text, len(text))
        return K["string_intern"](buf, len(text))
    leaf = intern(b"tally/interned-held-by-the-table"); K["tally_permanent"](leaf); m1b = D.mark()
    sc = Scope(D); sc.put(1, lambda: D.passoc(D.map0(), 2, leaf)); sc.toss(); churn(D)
    r1b = intern(b"tally/interned-held-by-the-table") == leaf and leaf not in D.freed(m1b)
    # the control, after Phase 3 Unit A: the kernel's intern (string.vs) holds every leaf it hands out for the run, so an
    # insert the rig never held survives the toss and is still the table's (before Unit A the toss freed it: the hazard)
    cleaf = intern(b"tally/interned-not-held-by-the-table"); mc = D.mark()
    sc = Scope(D); sc.put(1, lambda: D.passoc(D.map0(), 2, cleaf)); sc.toss(); churn(D)
    control_held = cleaf not in D.freed(mc) and intern(b"tally/interned-not-held-by-the-table") == cleaf
    # ML-9: a form's local (held by the form's scope) across a task scope's toss
    form = Scope(D)
    form.put(1, lambda: build_map(S, 64, 500000)); local = form.get(1)
    task = Scope(D); task.put(1, lambda: build_map(S, 200, 7000)); task.put(2, lambda: D.fresh(5)); task.toss(); churn(D)
    r9 = map_whole(S, local, 64, 500000)
    form.toss()
    # ML-10: an atom's map written 50 times in each of 120 scopes
    a = D.atom(build_map(S, 200, 0)); r10 = True
    for u in range(1, 121):
        sc = Scope(D)
        for i in range(50):
            D.swap(a, lambda old, u=u, i=i: S.passoc(old, D.box((u * 50 + i) % 200), D.fresh(100000 + u * 50 + i)))
        sc.put(1, lambda u=u: build_map(S, 20, u)); sc.toss()
        if S.count(D.peek(a)) != 200: r10 = False; break
    # ML-11: slab structs whose ref fields hold the scope's boxes, as scope temporaries; the shape is a registry row
    sig = b"x:4|y:4"; sb = K["alloc_block"](6); ctypes.memmove(S.W.base + sb, sig, len(sig))
    kx = K["alloc_block"](6); ctypes.memmove(S.W.base + kx, b"xy", 2)
    kt = K["alloc_block"](6)
    for i, (o, l) in enumerate([(kx, 1), (kx + 1, 1)]):
        ctypes.c_int32.from_address(S.W.base + kt + 8 * i).value = o
        ctypes.c_int32.from_address(S.W.base + kt + 8 * i + 4).value = l
    tt = K["alloc_block"](6)
    for i in range(2): ctypes.c_int32.from_address(S.W.base + tt + 4 * i).value = 4
    shape = K["shape_register"](sb, len(sig), 2, kt, tt); K["tally_permanent"](shape); m11 = D.mark()
    sc = Scope(D)
    def mk_struct(i):
        st = struct_alloc(K, shape)
        K["struct_put"](st, 0, D.fresh(10 * i)); K["struct_put"](st, 1, D.fresh(10 * i + 1))
        return st
    for i in range(1, 6):
        sc.put(i, lambda i=i: mk_struct(i))
    tb = S.reach(D.peek(sc.atom)) - {shape}
    structs_seen = sum(1 for b in tb if S.is_struct(b))
    sc.toss()
    fr = D.freed(m11)
    nf11 = [b for b in tb if b not in fr]
    r11 = structs_seen == 5 and not nf11 and shape not in fr
    st = D.stats()
    ok = r1 and r1b and control_held and r9 and r10 and r11 and st["unheld"] == 0
    result("T4 the use-after-free classes", ok, "ML-1a cached box intact %s | ML-1b table-held insert intact %s (control: an insert the rig never held kept by the kernel's intern %s) | ML-9 form local whole %s | ML-10 120 scopes, map whole %s | ML-11 5 structs + ref fields reclaimed, shape intact %s (structs %d, blocks %d, not freed %d: %s; shape freed %s) | unheld drops %d"
           % (r1, r1b, control_held, r9, r10, r11, structs_seen, len(tb), len(nf11), [(b, D.count(b), S.ld(b)) for b in nf11[:4]], shape in fr, st["unheld"]))


def t5_share(args):
    """T5: b stores a's M by reference (no `$`); BOTH write inside it; a drops; b's map whole with its write; b drops;
    every block of the three versions freed"""
    S = world(args); D = TD(S)
    a, b = D.atom(), D.atom()
    D.swap(a, lambda old: D.passoc(old, 1, build_map(S, 100, 300)))
    M = S.get(D.peek(a), 1)
    D.swap(b, lambda old: D.passoc(old, 1, M))
    shared = D.count(M)
    def inside(old, edits):
        m = S.get(old, 1)
        for k, v in edits: m = S.passoc(m, D.box(k), D.fresh(v))
        return D.passoc(old, 1, m)
    D.swap(b, lambda old: inside(old, [(5, 9005), (100, 400)]))
    D.swap(a, lambda old: inside(old, [(7, 8007)]))
    Mb, Ma = S.get(D.peek(b), 1), S.get(D.peek(a), 1)
    every = S.reach(M) | S.reach(Mb) | S.reach(Ma)
    a_view = map_whole(S, Ma, 100, 300) and S.ld(S.get(Ma, 7) + 16) == 8007 and S.ld(S.get(Ma, 5) + 16) == 305
    st0 = D.stats()
    D.swap(a, lambda old: D.dissoc(old, 1))
    churn(D)
    Mb = S.get(D.peek(b), 1)
    fr_a = D.freed()
    b_whole = (map_whole(S, Mb, 101, 300) and S.ld(S.get(Mb, 5) + 16) == 9005 and S.ld(S.get(Mb, 7) + 16) == 307
               and not any(x in fr_a for x in S.reach(Mb)))
    D.swap(b, lambda old: D.dissoc(old, 1))
    fr = D.freed()
    left = [x for x in every if x not in fr]
    st1 = D.stats()
    ok = shared == 2 and a_view and b_whole and not left and st1["unheld"] == 0
    result("T5 cross-atom share", ok, "M's count once b stored it %d; both wrote inside it (a's view intact %s); after a dropped its copy b's map whole with b's write %s; after b dropped it %d of %d blocks still allocated; incs %d decs %d over the drops; unheld %d"
           % (shared, a_view, b_whole, len(left), len(every), st1["holds"] - st0["holds"], st1["drops"] - st0["drops"], st1["unheld"]))


def t6_reader(args):
    """T6: a reader on ANOTHER THREAD pins (retire_begin_read) and reads a scope temporary; the toss queues it; it reads
    whole while pinned and is freed after the unpin"""
    S = world(args); D = TD(S)
    sc = Scope(D)
    sc.put(1, lambda: build_map(S, 300, 4000))
    t1 = S.t[1]
    e = t1.K["retire_begin_read"]()
    held = S.get(t1.K["tally_atom_value"](sc.atom), 1); hb = S.reach(held)
    m0 = D.mark()
    sc.toss(); churn(D)
    during = map_whole(S, held, 300, 4000, t1) and not any(b in D.freed(m0) for b in hb)
    t1.K["retire_end_read"](e)
    D.quiesce()
    after = all(b in D.freed(m0) for b in hb)
    result("T6 cross-thread reader pin", during and after, "held value whole while pinned %s; freed after the unpin %s (%d blocks)" % (during, after, len(hb)))


def t7_deref_held(args):
    """T7 (ML-2's shape) as G8: a scope reads an atom's value with no `$` and keeps it — as a counted reference in its
    state, no scope-long pin; the atom replaces it; whole until the toss, freed there"""
    S = world(args); D = TD(S)
    a = D.atom(); D.swap(a, lambda old: D.passoc(old, 1, build_map(S, 200, 800)))
    sc = Scope(D)
    held = S.get(D.peek(a), 1); hb = S.reach(held)
    sc.put(1, lambda: held)
    m0 = D.mark()
    D.swap(a, lambda old: D.passoc(old, 1, build_map(S, 5, 0)))
    churn(D)
    during = map_whole(S, held, 200, 800) and not any(x in D.freed(m0) for x in hb)
    sc.toss()
    after = all(x in D.freed(m0) for x in hb)
    result("T7 deref held across the source's write", during and after, "held value whole until the toss %s; freed at the toss %s (%d blocks)" % (during, after, len(hb)))


def t8_scope_atoms(args):
    """T8 (ML-12, d_atom_fresh): atoms a scope makes are held by the scope; the toss drops them and each one's whole
    value goes; one adopted atom (its handle stored by the frame: a holder) survives, whole"""
    S = world(args); D = TD(S)
    frame = D.atom()
    sc = Scope(D)
    made = []
    for i in range(20):
        a = sc.make_atom(build_map(S, 30, 1000 * i))
        for j in range(5):
            D.swap(a, lambda old, j=j: S.passoc(old, D.box(j), D.fresh(7000 + j)))
        sc.put(100 + i, lambda a=a: a)
        made.append(a)
    blocks = set()
    for a in made[1:]: blocks |= S.reach(a)
    keep = made[0]; kb = S.reach(keep)
    sc.promote(100, frame, 1)
    m0 = D.mark()
    sc.toss(); fr = D.freed(m0); churn(D)
    still = [b for b in blocks - kb if b not in fr]
    kv = D.peek(keep)
    whole = S.count(kv) == 30 and S.ld(S.get(kv, 29) + 16) == 29 and S.ld(S.get(kv, 0) + 16) == 7000
    st = D.stats()
    ok = not still and whole and st["unheld"] == 0
    result("T8 atoms a scope creates", ok, "19 dropped atoms: %d of %d blocks still allocated after the toss; the adopted atom's value whole %s; unheld %d"
           % (len(still), len(blocks - kb), whole, st["unheld"]))


def t9_exact(args):
    """T9: on an atom nothing shares, the tally frees exactly what the write-time diff names (VSv1's positional walk +
    the replaced value: spike.Slab.diff), write by write; its cost; the count table empty afterwards"""
    S = world(args); D = TD(S)
    # FRESH key blocks: the cache's boxes are held by the cache (hold_cached), so a tree keyed by them shares every key
    # with it — this shape is the UNSHARED tree, so its keys are its own; each write reuses the key block the map holds
    keys = [S.fresh_box(i) for i in range(10000)]
    m = S.map0()
    for i, kb in enumerate(keys): m = S.passoc(m, kb, S.fresh_box(i))
    a = D.atom(m)
    D.quiesce()
    st0 = D.stats()
    rnd = random.Random(7); same = True; freed_total = 0; mism = []
    for w in range(200):
        k = rnd.randrange(10000)
        old = D.peek(a)
        m0 = D.mark()
        new = D.swap(a, lambda o, k=k, w=w: S.passoc(o, keys[k], D.fresh(20000 + w)))
        named = S.diff(old, new)                      # the positional walk + the value arm (eve's orphan rule never fires: nothing moved)
        freed = D.freed(m0)
        freed_total += len(freed)
        if freed != named: same = False; mism.append((w, len(named), len(freed)))
    st1 = D.stats()
    whole = S.count(D.peek(a)) == 10000
    incs, decs = st1["holds"] - st0["holds"], st1["drops"] - st0["drops"]
    ok = same and whole and st1["entries"] == 0 and st1["queued"] == 0
    result("T9 counts on an unshared atom", ok, "200 writes into a 10,000-entry map: blocks the diff names %d, the tally freed them all write by write %s%s; cost %.1f incs + %.1f decs a write (plus %.1f blocks made counted); count-table entries after %d; queue %d; the map whole %s"
           % (freed_total, same, (" (mismatches %s)" % mism[:3]) if mism else "", incs / 200, decs / 200,
              (st1["published"] - st0["published"]) / 200, st1["entries"], st1["queued"], whole))


def g1_move_between_atoms(args):
    """G1: (let [x (:k @a)] (swap! a dissoc :k) (swap! b assoc :k x)) — x held by the scope (its binding is frame data);
    and the deferred-release arm: no scope hold, one pinned operation spanning the move (a's drop queues x at 0, b's store
    takes it back before any flush can free it); and the two-thread version of that arm"""
    rows = []
    for arm in ("scope holds x", "deferred release, one pin", "two threads", "x is a's whole value"):
        S = world(args); D = TD(S)
        a, b = D.atom(), D.atom()
        D.swap(a, lambda old: D.passoc(old, 1, build_map(S, 50, 600)))
        st0 = D.stats()
        if arm == "x is a's whole value":
            # x IS the slot's value: a's write drops it to 0 (queued); b's store under the same pin TAKES IT BACK (0 -> 1)
            D.swap(a, lambda old: S.get(old, 1))
            K = D.K
            e = K["retire_begin_read"]()
            x = D.peek(a)
            D.swap(a, lambda old: D.map0(), flush=False)
            D.swap(b, lambda old: D.passoc(old, 1, x), flush=False)
            K["retire_end_read"](e); D.quiesce()
        elif arm == "scope holds x":
            sc = Scope(D)
            x = S.get(D.peek(a), 1); sc.put(1, lambda: x)
            D.swap(a, lambda old: D.dissoc(old, 1))
            D.swap(b, lambda old: D.passoc(old, 1, x))
            sc.toss()
        else:
            K = D.K
            e = K["retire_begin_read"]()                          # the move's reader pin
            x = S.get(D.peek(a), 1)
            D.swap(a, lambda old: D.dissoc(old, 1))             # x -> 0, queued (the pin holds the gate)
            if arm == "two threads":
                D2 = TD(S, 1); D2.swap(b, lambda old: D2.passoc(old, 1, x))
            else:
                D.swap(b, lambda old: D.passoc(old, 1, x))     # taken back: 0 -> 1
            K["retire_end_read"](e); D.quiesce()
        fr0 = D.freed()
        churn(D)
        y = S.get(D.peek(b), 1)
        xb = S.reach(x)
        whole = y == x and map_whole(S, y, 50, 600) and not any(q in fr0 for q in xb)
        m1 = D.mark()
        D.swap(b, lambda old: D.dissoc(old, 1))
        fr1 = D.freed(m1)
        left = [q for q in xb if q not in fr1]
        st1 = D.stats()
        rows.append((arm, whole, st1["taken"] - st0["taken"], len(left), len(xb)))
    ok = all(r[1] and r[3] == 0 for r in rows)
    result("G1 move between atoms", ok, " | ".join("%s: b's value whole after the scope / flush and a churn %s; taken back %d; after b drops it %d of %d blocks still allocated" % r for r in rows))


def g2_move_inside_one_atom(args):
    """G2: a value moved between two keys of one atom survives, with no read of the new value's reach (the publish
    visits only the blocks the write made; the moved value gains one increment)"""
    S = world(args); D = TD(S)
    a = D.atom(build_map(S, 2000, 0))
    D.swap(a, lambda old: D.passoc(old, 5000, build_map(S, 50, 700)))
    v = S.get(D.peek(a), 5000)
    st0 = D.stats()
    D.swap(a, lambda old: S.passoc(D.dissoc(old, 5000), D.box(5001), S.get(old, 5000)))
    st1 = D.stats()
    vb = S.reach(v); fr = D.freed()
    churn(D)
    w = S.get(D.peek(a), 5001)
    whole = w == v and map_whole(S, w, 50, 700) and not any(x in fr for x in vb)
    result("G2 move inside one atom", whole, "moved value whole %s; the move's tally work: %d blocks made counted, %d increments, %d decrements (the orphan rule read 2,761 blocks of the new value for this write, gaps-results-2026-10-20)"
           % (whole, st1["published"] - st0["published"], st1["holds"] - st0["holds"], st1["drops"] - st0["drops"]))


def g7_lost_cas(args):
    """G7: a lost CAS over an attempt that stored another atom's value frees ONLY its allocation log's blocks (the
    attempt's own path copy) — never a walk with old and new exchanged, which names the other atom's live value"""
    S = world(args); D = TD(S)
    a, b = D.atom(), D.atom()
    D.swap(a, lambda old: D.passoc(old, 1, build_map(S, 50, 900)))
    M = S.get(D.peek(a), 1); mb = S.reach(M)
    b_old = D.peek(b)
    seen = {}
    def attempt(old):
        n = D.passoc(old, 1, M); seen["n"] = n; return n
    (_, freed_lost) = D.swap(b, attempt, lose=True)
    own = S.reach(seen["n"]) - mb - S.reach(b_old)
    fr = D.freed()
    a_whole = map_whole(S, S.get(D.peek(a), 1), 50, 900) and not any(x in fr for x in mb)
    own_freed = all(x in fr for x in own)
    # Phase 3 Unit A: tally_atom_cas holds the candidate BEFORE its CAS, so a lost attempt's candidate is counted and its
    # drop frees it at the flush; the log close frees the rest of what the attempt allocated (here nothing). The bar is
    # unchanged in substance: exactly the attempt's own blocks are freed, nothing of the winner's or of a's live value
    b_live = not any(x in fr for x in S.reach(D.peek(b)))
    ok = a_whole and own_freed and b_live
    result("G7 lost CAS frees its log", ok, "the attempt's own %d blocks all freed %s (by its log close %d, the rest by the drop of its held candidate at the flush); a's live value (%d blocks) whole %s; the winner's value whole %s"
           % (len(own), own_freed, freed_lost, len(mb), a_whole, b_live))


def g6_page_labels(args):
    """G6 (owners shrink to page labels): no allocator-id per atom — 200 three-entry atoms sit on a handful of pages
    (the spike measured 1,000 pages / 62.5 MiB with an owner per atom, 8 pages / 1.81 MiB under one); and the tally's
    swap, scope and free paths make no allocator-id switch (static: tally.vs calls no alloc_set_current_thread_id)"""
    S = world(args); D = TD(S); K = D.K
    me = K["alloc_current_thread_id"]()
    atoms = [D.atom(build_map(S, 3, i)) for i in range(200)]
    for a in atoms: D.swap(a, lambda old: D.passoc(old, 9, D.fresh(9)))
    pages = {}
    for a in atoms:
        for blk in S.reach(a) | S.reach(D.peek(a)):
            p = K["page_of"](blk); pages[p] = S.ld(p + 28)
    src = open(os.path.join(KDIR, "tally.vs")).read()
    switches = src.count("alloc_set_current_thread_id")
    same_id = K["alloc_current_thread_id"]() == me
    ok = len(pages) <= 16 and switches == 0 and same_id
    result("G6 page labels, not owners", ok, "200 three-entry atoms (each written once): %d pages, %.2f MiB; allocator-id switches in tally.vs: %d; the thread's id unchanged %s"
           % (len(pages), sum(pages.values()) / 2**20, switches, same_id))


# ═══ PHASE 2 — scopes are atoms (the kernel's scope API: tally_scope_open / _keep / _toss, tally_deref) ════════════════

class KScope:
    """the kernel's scope: open pushes a slot atom on this thread's scope stack; keep stores into it (a hold); toss pops,
    drops it, flushes. Nothing here is Python bookkeeping: the rig only calls the rows"""
    def __init__(self, D):
        self.D = D; self.K = D.K
        self.atom = self.K["tally_scope_open"]()
    def keep(self, v): return self.K["tally_scope_keep"](v)
    def build(self, builder):
        """a temporary built in the scope: the build is one attempt (its log), then the scope keeps the result"""
        K = self.K
        K["tally_log_open"](); v = builder(); K["tally_log_close"](1)
        return self.keep(v)
    def toss(self): return self.K["tally_scope_toss"](self.atom)


def s2_toss_reclaims(args):
    """Phase 2 T2: a scope keeps a 2,000-entry result and five 300-entry temporaries (each rebuilt three times); the
    parent ADOPTS the result by a store; the toss reclaims every leftover; the result is whole"""
    S = world(args); D = TD(S); K = D.K
    parent = D.atom()
    sc = KScope(D)
    R = sc.build(lambda: build_map(S, 2000, 0))
    every = set()
    for k in range(2, 7):
        t = sc.build(lambda k=k: build_map(S, 300, k * 1000)); every |= S.reach(t)
        for j in range(3):
            t = sc.build(lambda t=t, j=j: S.passoc(t, D.box(j), D.fresh(77))); every |= S.reach(t)
    every -= S.reach(R)
    D.swap(parent, lambda old: D.passoc(old, 7, R))            # adoption is a store
    m0 = D.mark(); freed_n = sc.toss(); fr = D.freed(m0)
    still = [b for b in every if b not in fr]
    churn(D)
    whole = map_whole(S, S.get(D.peek(parent), 7), 2000, 0) and not any(b in fr for b in S.reach(R))
    st = D.stats()
    ok = not still and whole and st["unheld"] == 0 and K["tally_scope_current"]() == 0
    result("S-T2 scope toss reclaims leftovers", ok, "leftover blocks %d, still allocated after the toss %d; the toss freed %d; the adopted result whole %s; unheld %d; scope stack empty %s"
           % (len(every), len(still), freed_n, whole, st["unheld"], K["tally_scope_current"]() == 0))


def s3_foreign(args):
    """Phase 2 T3: inside a scope, a store of a value another domain allocated is refused, naming both domains; the atom
    unchanged; the scope's own temporaries unaffected"""
    S = world(args); D = TD(S); K = D.K
    sc = KScope(D)
    a = D.atom(build_map(S, 10, 0)); before = D.peek(a)
    mine = sc.build(lambda: build_map(S, 20, 100))
    me = K["alloc_current_thread_id"]()
    K["alloc_set_current_thread_id"](0x40000000 | (4 << 16) | 1)
    fv = build_map(S, 10, 500)
    K["alloc_set_current_thread_id"](me)
    try:
        D.swap(a, lambda old: fv); raised = None
    except Foreign as e:
        raised = str(e)
    ok = raised is not None and "domain 4" in raised and "domain 0" in raised and D.peek(a) == before and map_whole(S, mine, 20, 100)
    sc.toss()
    result("S-T3 foreign store refused", ok, "raised: %s; the atom unchanged %s" % (raised, D.peek(a) == before))


def s8_scope_atoms(args):
    """Phase 2 T8: atoms a scope makes are kept by it; the toss reclaims each with its whole value; the one a parent
    adopted (its handle stored) survives, whole"""
    S = world(args); D = TD(S); K = D.K
    frame = D.atom()
    sc = KScope(D)
    made = []
    for i in range(20):
        a = sc.keep(D.atom(build_map(S, 30, 1000 * i)))
        D.drop(a)                                               # the creator's hold goes to the scope: it keeps the atom
        for j in range(5):
            D.swap(a, lambda old, j=j: S.passoc(old, D.box(j), D.fresh(7000 + j)))
        made.append(a)
    blocks = set()
    for a in made[1:]: blocks |= S.reach(a)
    keep = made[0]; kb = S.reach(keep)
    D.swap(frame, lambda old: D.passoc(old, 1, keep))          # adoption of the atom handle: a store
    m0 = D.mark(); sc.toss(); fr = D.freed(m0)
    still = [b for b in blocks - kb if b not in fr]
    kv = D.peek(keep)
    whole = S.count(kv) == 30 and S.ld(S.get(kv, 29) + 16) == 29 and S.ld(S.get(kv, 0) + 16) == 7000
    st = D.stats()
    ok = not still and whole and st["unheld"] == 0
    result("S-T8 atoms a scope creates", ok, "19 dropped atoms: %d of %d blocks still allocated after the toss; the adopted atom whole %s; unheld %d"
           % (len(still), len(blocks - kb), whole, st["unheld"]))


def s4_uaf_classes(args):
    """Phase 2: the five use-after-free classes through the scope API (the cache's and table's blocks are their PERMANENT
    holds; a form's local is kept by the form's scope; a task scope nests inside it)"""
    S = world(args); D = TD(S); K = D.K
    form = KScope(D)
    cached = S.box(3007); K["tally_permanent"](cached); m1a = D.mark()
    task = KScope(D); task.build(lambda: D.passoc(D.map0(), 2, cached)); task.keep(cached); task.toss(); churn(D)
    r1 = cached not in D.freed(m1a) and S.box(3007) == cached and S.ld(cached + 16) == 3007
    def intern(text):
        buf = K["alloc_block"](6); ctypes.memmove(S.W.base + buf, text, len(text))
        return K["string_intern"](buf, len(text))
    leaf = intern(b"tally/scope-interned-held-by-the-table"); K["tally_permanent"](leaf); m1b = D.mark()
    task = KScope(D); task.build(lambda: D.passoc(D.map0(), 2, leaf)); task.toss(); churn(D)
    r1b = intern(b"tally/scope-interned-held-by-the-table") == leaf and leaf not in D.freed(m1b)
    local = form.build(lambda: build_map(S, 64, 500000)); m9 = D.mark()     # ML-9: the form's local, kept by the form scope
    task = KScope(D); task.build(lambda: build_map(S, 200, 7000)); task.keep(D.fresh(5)); task.toss(); churn(D)
    r9 = map_whole(S, local, 64, 500000) and not any(b in D.freed(m9) for b in S.reach(local))
    a = D.atom(build_map(S, 200, 0)); r10 = True                         # ML-10: an atom written in 120 task scopes
    for u in range(1, 121):
        task = KScope(D)
        for i in range(50):
            D.swap(a, lambda old, u=u, i=i: S.passoc(old, D.box((u * 50 + i) % 200), D.fresh(100000 + u * 50 + i)))
        task.build(lambda u=u: build_map(S, 20, u)); task.toss()
        if S.count(D.peek(a)) != 200: r10 = False; break
    sig = b"x:4|y:4"; sb = K["alloc_block"](6); ctypes.memmove(S.W.base + sb, sig, len(sig))   # ML-11: slab structs
    kx = K["alloc_block"](6); ctypes.memmove(S.W.base + kx, b"xy", 2)
    kt = K["alloc_block"](6)
    for i, (o, l) in enumerate([(kx, 1), (kx + 1, 1)]):
        ctypes.c_int32.from_address(S.W.base + kt + 8 * i).value = o
        ctypes.c_int32.from_address(S.W.base + kt + 8 * i + 4).value = l
    tt = K["alloc_block"](6)
    for i in range(2): ctypes.c_int32.from_address(S.W.base + tt + 4 * i).value = 4
    shape = K["shape_register"](sb, len(sig), 2, kt, tt); K["tally_permanent"](shape); m11 = D.mark()
    task = KScope(D); tb = set()
    for i in range(1, 6):
        def mk(i=i):
            st = struct_alloc(K, shape); K["struct_put"](st, 0, D.fresh(10 * i)); K["struct_put"](st, 1, D.fresh(10 * i + 1)); return st
        tb |= S.reach(task.build(mk))
    tb.discard(shape)
    task.toss(); fr = D.freed(m11)
    r11 = sum(1 for b in tb if S.is_struct(b)) == 5 and all(b in fr for b in tb) and shape not in fr
    form.toss()
    st = D.stats()
    ok = r1 and r1b and r9 and r10 and r11 and st["unheld"] == 0
    result("S-T4 the five UAF classes", ok, "ML-1a %s | ML-1b %s | ML-9 %s | ML-10 %s | ML-11 %s | unheld %d" % (r1, r1b, r9, r10, r11, st["unheld"]))


def s_g1_let_swap_swap(args):
    """Phase 2 G1: (let [x (:k @a)] (swap! a dissoc :k) (swap! b assoc :k x)) inside a scope — the deref is pinned only
    until the scope keeps what it read (tally_deref); x lives in b after the toss; then b drops it and it is freed"""
    S = world(args); D = TD(S); K = D.K
    a, b = D.atom(), D.atom()
    D.swap(a, lambda old: D.passoc(old, 1, build_map(S, 50, 600)))
    sc = KScope(D)
    m = K["tally_deref"](a)                                   # @a, kept by the scope (the pin is over)
    x = S.get(m, 1)
    D.swap(a, lambda old: D.dissoc(old, 1))
    D.swap(b, lambda old: D.passoc(old, 1, x))
    m0 = D.mark(); sc.toss(); fr = D.freed(m0)
    churn(D)
    xb = S.reach(x)
    whole = S.get(D.peek(b), 1) == x and map_whole(S, x, 50, 600) and not any(q in fr for q in xb)
    m1 = D.mark(); D.swap(b, lambda old: D.dissoc(old, 1)); fr1 = D.freed(m1)
    left = [q for q in xb if q not in fr1]
    ok = whole and not left
    result("S-G1 let / swap! / swap!", ok, "x whole in b after the scope's toss %s; after b drops it %d of %d blocks still allocated" % (whole, len(left), len(xb)))


def s_g3_two_adopters(args):
    """G3: one scope's two results adopted by two atoms (one request updating two atoms); b drops its value later"""
    S = world(args); D = TD(S)
    a, b = D.atom(), D.atom()
    sc = KScope(D)
    r1 = sc.build(lambda: build_map(S, 50, 100)); r2 = sc.build(lambda: build_map(S, 50, 200)); v2b = S.reach(r2)
    D.swap(a, lambda old: D.passoc(old, 1, r1)); D.swap(b, lambda old: D.passoc(old, 1, r2))
    sc.toss()
    m0 = D.mark(); D.swap(b, lambda old: D.dissoc(old, 1)); fr = D.freed(m0)
    left = [x for x in v2b if x not in fr]
    ok = not left and map_whole(S, S.get(D.peek(a), 1), 50, 100)
    result("S-G3 one scope, two adopters", ok, "after b dropped its adopted value %d of %d blocks never freed; a's value whole %s" % (len(left), len(v2b), map_whole(S, S.get(D.peek(a), 1), 50, 100)))


def s_g4_adopted_then_dropped(args):
    """G4: a value adopted, then dropped by the adopter before the scope's toss: freed at the toss"""
    S = world(args); D = TD(S)
    a = D.atom()
    sc = KScope(D)
    v = sc.build(lambda: build_map(S, 50, 300)); vb = S.reach(v)
    D.swap(a, lambda old: D.passoc(old, 7, v))
    D.swap(a, lambda old: D.passoc(old, 7, D.fresh(1)))
    m0 = D.mark(); sc.toss(); fr = D.freed(m0)
    left = [x for x in vb if x not in fr]
    result("S-G4 adopted, dropped before the toss", not left, "%d of %d blocks never freed" % (len(left), len(vb)))


def s_g5_outer_scope(args):
    """G5: a long-lived outer scope (a session, a serve loop, a main form) around 200 short scopes, each keeping a
    20-entry map while the atom is rewritten: with no scope-life pin, the inner scopes' blocks and the atom's old
    versions are freed while the outer scope is still open"""
    S = world(args); D = TD(S); K = D.K
    a = D.atom()
    D.swap(a, lambda old: D.passoc(old, 1, build_map(S, 30, 0)))
    outer = KScope(D)
    outer.build(lambda: build_map(S, 10, 99))
    st0 = D.stats(); m0 = D.mark()
    for i in range(200):
        sc = KScope(D)
        sc.build(lambda i=i: build_map(S, 20, i))
        D.swap(a, lambda old, i=i: D.passoc(old, 1, build_map(S, 30, 1000 * i)))
        sc.toss()
    st1 = D.stats(); during = st1["freed"] - st0["freed"]          # frees, not distinct offsets (a slot is reused and freed again)
    outer.toss(); at_toss = D.stats()["freed"] - st1["freed"]
    ok = during >= 200 * 40 and st1["queued"] < 100
    result("S-G5 long-lived outer scope", ok, "blocks freed while the outer scope was open %d; queued then %d; freed at its toss %d"
           % (during, st1["queued"], at_toss))


def s_g8_deref_kept(args):
    """G8 / T7: no scope pin; the deref'd value is kept by the scope (tally_deref); the source replaces it; whole until
    the toss and freed there"""
    S = world(args); D = TD(S); K = D.K
    a = D.atom(); D.swap(a, lambda old: D.passoc(old, 1, build_map(S, 200, 800)))
    sc = KScope(D)
    held = S.get(K["tally_deref"](a), 1); hb = S.reach(held)
    m0 = D.mark()
    D.swap(a, lambda old: D.passoc(old, 1, build_map(S, 5, 0)))
    churn(D)
    during = map_whole(S, held, 200, 800) and not any(x in D.freed(m0) for x in hb)
    sc.toss()
    after = all(x in D.freed(m0) for x in hb)
    result("S-G8 deref kept by the scope", during and after, "held value whole after the source's write and a churn %s; freed at the toss %s (%d blocks)" % (during, after, len(hb)))


def st32(S, o, v): ctypes.c_int32.from_address(S.W.base + o).value = v


def i1_intermediates(args):
    """Phase 3 I-1 (THE BAR): building a value inside a scope allocates intermediates no holder ever takes (each passoc's
    superseded root and path copy). The build is a won attempt: its log is spliced onto the scope's; the toss closes the
    scope's log LOST and frees every noted block no holder took — the intermediates — and the flush frees the value the
    scope kept. Measured over the scope's WHOLE life (open → build → toss): blocks allocated minus blocks freed equals the
    bitmap leaves made for regions the build touched first (one 8-KB leaf per 1-MB region per bitmap, made once — the
    only blocks a scope's life may leave). The key boxes are cached first (the cache holds them: hold_cached)"""
    S = world(args); D = TD(S); K = D.K
    for i in range(2000): S.box(i)
    def leaves():
        r = S.ld(800)
        # every tally bitmap's leaf directory: counted, logged, run-kept, side-row, log-held (tally.vs TALLY_R_*DIR; the
        # log-held one is Unit E's — MEASURED on kernel e7de36be: its leaves were the whole residue, the frees unchanged)
        return 0 if r <= 1 else sum(1 for d in (1024, 9216, 17408, 25600, 33792) for i in range(2048) if S.ld(r + d + 4 * i))
    rows = []
    # seven builds (Unit E): the log-held bitmap's leaves move where the warm-ups' regions end. MEASURED on kernel e7de36be
    #: builds 3 and 4 each first touched one region (65, then 25) — a counted and a log-held leaf,
    # their residue exactly those 2 — and builds 5-7 left 0 with no new leaf: the steady state the last row reads
    for n in (100, 2000, 2000, 2000, 2000, 2000, 2000):
        l0 = leaves()
        out = K["alloc_block"](5)
        K["alloc_track_start"]()
        sc = KScope(D)
        st0 = D.stats()
        v = sc.build(lambda n=n: build_map(S, n, 0))
        reach = len(S.reach(v))
        sc.toss(); st1 = D.stats()
        K["alloc_track_stop"](out)
        allocs = sum(S.ld(out + 4 * i) for i in range(16)); frees = sum(S.ld(out + 64 + 4 * i) for i in range(16))
        K["free_block_off"](out)
        rows.append((n, allocs, frees, allocs - frees, leaves() - l0, reach, st1["lostfree"] - st0["lostfree"], st1["freed"] - st0["freed"]))
    # rows 1-2 are the warm-ups: their residue past the leaves is the allocator's own class-14 storage growing to a new
    # peak of freed blocks (MEASURED on ef979111: 20 blocks at the first scope, 2 at the first 2,000-entry one)
    ok = all(r[3] == r[4] for r in rows[2:]) and rows[-1][3] == 0
    result("I-1 build intermediates freed at the toss", ok, " | ".join(
        "a %d-entry map built in a scope: %d blocks allocated over the scope's life, %d freed -> %d left (%d new bitmap leaves); the value reached %d; the toss's log close freed %d (no holder took them), its flush %d" % r
        for r in rows))


def s_store(args):
    """Phase 3: an IN-PLACE store into a counted container (a 'vec ' FORM block standing for a volatile's cell or a
    transient's node) holds what it stores and lets go of what it replaced (tally_store); the replaced value is freed at
    the flush, the stored one outlives the scope that allocated it while its container's holder holds the container; a
    store into an uncounted container no log noted is its publish's to count (answers 0); L24 K6 (2026-10-24): an
    uncounted container its scope's log noted (a transient made in the scope) is published under that log, so the store
    holds what it stores (answers 1)"""
    S = world(args); D = TD(S); K = D.K
    a = D.atom()
    cu = K["alloc_block"](4)                                      # allocated outside any scope: no log notes it
    for o, v in ((0, 1986356000), (4, 0), (8, 0), (12, 0), (16, 4), (20, 0), (24, 0), (28, 0), (32, 0), (36, 0)): st32(S, cu + o, v)
    sc = KScope(D)
    ru = K["tally_store"](cu, 0, D.fresh(1))                      # cu uncounted, unlogged: nothing to count yet
    c = K["alloc_block"](4)                                       # 64 B: ['vec '][0][0][0][count 4][cap 0][4 slots]
    for o, v in ((0, 1986356000), (4, 0), (8, 0), (12, 0), (16, 4), (20, 0), (24, 0), (28, 0), (32, 0), (36, 0)): st32(S, c + o, v)
    r0 = K["tally_store"](c, 0, D.fresh(1))                       # c uncounted, logged by sc: published (K6)
    D.swap(a, lambda old: D.passoc(old, 1, c))                    # a holds c: counted
    v1 = build_map(S, 20, 100); b1 = S.reach(v1)
    K["tally_store"](c, 0, v1); st32(S, c + 24, v1)
    v2 = build_map(S, 20, 200); b2 = S.reach(v2)
    r1 = K["tally_store"](c, v1, v2); st32(S, c + 24, v2)
    m0 = D.mark(); sc.toss(); fr = D.freed(m0)
    churn(D)
    kept = ru == 0 and r0 == 1 and r1 == 1 and all(x in fr for x in b1) and not any(x in fr for x in b2) and map_whole(S, v2, 20, 200)
    m1 = D.mark(); D.swap(a, lambda old: D.dissoc(old, 1)); fr1 = D.freed(m1)
    gone = all(x in fr1 for x in b2) and c in fr1
    K["free_block_off"](cu)
    st = D.stats()
    ok = kept and gone and st["unheld"] == 0
    result("S-STORE in-place store (tally_store)", ok, "uncounted unlogged container answers %d, uncounted logged one %d; the replaced value freed %s, the stored one whole after the toss %s; freed with its container %s; unheld %d"
           % (ru, r0, all(x in fr for x in b1), kept, gone, st["unheld"]))


def s_stale_xthread(args):
    """Phase 3, retargeted by Unit E (THE LOG'S HOLD): a value thread 0's open scope made, stored, and superseded by
    ANOTHER THREAD's write is kept by thread 0's log until thread 0's toss — thread 0's frames may still read it (before,
    thread 1's flush freed it under them: the cross-scope use-after-free, ux3) — and the toss frees each of its blocks
    exactly once: the logged bit, cleared at every free, stays the witness that no log entry frees a block twice"""
    S = world(args); D = TD(S); D1 = TD(S, 1); K = D.K
    a = D.atom()
    sc = KScope(D)                                                # thread 0's scope: its log notes thread 0's blocks
    x = build_map(S, 30, 4000); xb = S.reach(x)
    D.swap(a, lambda old: D.passoc(old, 1, x))                    # a holds x (the log's hold beside the slot's)
    m0 = D.mark()
    D1.swap(a, lambda old: D1.dissoc(old, 1))                     # thread 1 replaces it: the slot's hold goes, the log's stays
    by1 = [b for b in xb if b in D.freed(m0)]
    whole = map_whole(S, x, 30, 4000)                             # thread 0 still reads x whole
    m1 = D.mark(); sc.toss()
    frl = [S.ld(S.trace + 8 + 4 * i) for i in range(m1, D.mark())]   # the free trace in order: a twice-freed block shows twice
    once = all(frl.count(b) == 1 for b in xb)
    st = D.stats()
    ok = not by1 and whole and once and st["unheld"] == 0
    result("S-STALE cross-thread supersede, then the toss", ok, "x's %d blocks freed by thread 1's write %d; x whole on thread 0 after it %s; freed once each by thread 0's toss %s; unheld %d"
           % (len(xb), len(by1), whole, once, st["unheld"]))


def s_unwind(args):
    """Phase 3: a write attempt whose log is left open inside a scope (an exception unwound past its close): the toss
    closes it with the scope's own — what it allocated is freed, nothing the enclosing scope keeps is touched — and the
    enclosing scope's log is innermost again"""
    S = world(args); D = TD(S); K = D.K
    outer = KScope(D)
    kept = outer.build(lambda: build_map(S, 40, 100)); kb = S.reach(kept)
    sc = KScope(D)
    K["tally_log_open"]()                                         # the attempt's log, never closed: f threw
    junk = build_map(S, 60, 200); jb = S.reach(junk)
    m0 = D.mark(); sc.toss(); fr = D.freed(m0)
    r1 = all(x in fr for x in jb) and not any(x in fr for x in kb) and map_whole(S, kept, 40, 100)
    t = build_map(S, 25, 300); tb = S.reach(t)                    # noted in the outer scope's log again
    m1 = D.mark(); outer.toss(); fr1 = D.freed(m1)
    r2 = all(x in fr1 for x in tb) and all(x in fr1 for x in kb)
    ok = r1 and r2 and K["tally_scope_current"]() == 0
    result("S-UNWIND attempt log left open", ok, "the abandoned attempt's %d blocks freed at the inner toss, the outer's kept value untouched %s; the outer's later temporary and kept value freed at its toss %s"
           % (len(jb), r1, r2))


# ═══ c-speed U2.1 K3 — `reduced` as a typekey row (brief §3 K3; u2/U2.1-CHANGES.md §1a K3) ═════════════════════════════

RDCD, FORM_MARK = 1145259090, 1297239878        # 'RDCD' LE (core.vs prog--reduced--1's frame-create typekey); 'FORM' (tally.vs TALLY_FORM_MARK)


def t10_reduced(args):
    """T10: a `reduced` is a one-slot RDCD FORM frame — 'RDCD' @0, the FORM mark @+4, the typekey's complement @+8, count 1
    @+16, slot 0 (the value) @+24: program_runtime.vs $fcre's words, as core.vs prog--reduced--1 makes it. Built in a scope:
    a frame holding a 20-entry map, and a reduced of a reduced of a fresh box. The tally reads the frame's slot
    (tally_reads 1: 'RDCD' is a value form, tally.vs tl_value_form), so the scope's keep holds each frame and, through slot
    0, what it holds; nothing is freed while the scope is open (a churn reuses freed slots); the toss frees each frame and
    then its value, every block. RED before K3: 'RDCD' was unlisted — tl_rawformp walked the slot when held and
    tl_freeable refused the frame, so the frame and everything it held were never freed"""
    S = world(args); D = TD(S); K = D.K
    def rdcd(x):
        f = K["alloc_block"](3)                                   # 32 B: the 28-B frame; the words $fcre writes, each one
        for o, v in ((0, RDCD), (4, FORM_MARK), (8, ~RDCD), (16, 1), (24, x)): st32(S, f + o, v)
        return f
    sc = KScope(D)
    m0 = D.mark()
    f1 = sc.build(lambda: rdcd(build_map(S, 20, 300)))
    x1 = S.ld(f1 + 24); xb = S.reach(x1)
    f2 = sc.build(lambda: rdcd(rdcd(D.fresh(77))))
    f2i = S.ld(f2 + 24); bx = S.ld(f2i + 24)
    every = xb | {f1, f2, f2i, bx}
    reads = (K["tally_reads"](f1), K["tally_reads"](f2), K["tally_reads"](f2i))
    counts = (D.count(f1), D.count(f2), D.count(f2i), D.count(bx))
    churn(D)
    during = (map_whole(S, x1, 20, 300) and S.ld(bx + 16) == 77 and S.ld(f2i) == RDCD
              and not any(b in D.freed(m0) for b in every))
    m1 = D.mark(); sc.toss(); fr = D.freed(m1)
    left = [b for b in every if b not in fr]
    st = D.stats()
    ok = reads == (1, 1, 1) and during and not left and st["unheld"] == 0 and K["tally_scope_current"]() == 0
    result("T10 a reduced frame and what it holds", ok, "tally_reads of the three frames %s (1: a value form); counts while kept (outer, nested outer, nested inner, box) %s; whole while the scope was open %s; after the toss %d of %d blocks still allocated %s; unheld %d"
           % (reads, counts, during, len(left), len(every), [(b, D.count(b), S.ld(b)) for b in left[:4]], st["unheld"]))


TESTS = [t1_zero_copy, t2_toss_reclaims, t3_foreign, t4_uaf_classes, t5_share, t6_reader, t7_deref_held, t8_scope_atoms,
         t9_exact, g1_move_between_atoms, g2_move_inside_one_atom, g6_page_labels, g7_lost_cas,
         s2_toss_reclaims, s3_foreign, s8_scope_atoms, s4_uaf_classes, s_g1_let_swap_swap, s_g3_two_adopters,
         s_g4_adopted_then_dropped, s_g5_outer_scope, s_g8_deref_kept, i1_intermediates, s_store, s_stale_xthread,
         s_unwind, t10_reduced]

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--kernel", default=os.path.join(KDIR, "kernel.wasm"))
    ap.add_argument("--pr", default=os.path.join(KDIR, "program-runtime.wasm"))
    ap.add_argument("tests", nargs="*")
    args = ap.parse_args()
    spike.RUNTIME = os.path.join(KDIR, "runtime.wasm")
    sel = [f for f in TESTS if not args.tests or any(f.__name__.startswith(n) for n in args.tests)]
    for f in sel:
        t0 = time.time()
        try:
            f(args)
        except Exception as e:
            import traceback; traceback.print_exc()
            result(f.__name__, False, "EXCEPTION %s: %s" % (type(e).__name__, e))
        print("  (%s: %.1fs)" % (f.__name__, time.time() - t0), flush=True)
    print("TALLY: %d/%d PASS" % (sum(1 for _, ok in RESULTS if ok), len(RESULTS)))
