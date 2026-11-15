#!/usr/bin/env python3
"""L24 S1 — THE SPIKE, kernel-direct: the kernel's existing scope
ops (tally_scope_open / _keep / _toss, tally_hold / _drop, tally_scope_current) driven by hand in the shapes the per-form
lowering will emit, to prove or refute each design row BEFORE any emitter change. Built on kernel_direct_tally.py's
world (its TD, KScope, trace). Tooling, not product code (tooling is Python). One RESULT line per row,
then SPIKE: n/m PASS. A row that reads FAIL names a kernel change for the work's build list (STATUS), never a workaround.

usage: kernel_scope_spike.py [--kernel K] [--pr P] [row ...]
"""
import argparse, os, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "..", "spike", "atom-domain"))
import spike
from spike import build_map, map_whole
from kernel_direct_tally import TD, KScope, world, churn, st32, result, RESULTS, KDIR


def build_on(S, th, n, base):
    """build_map on another instance (thread): its allocations go to that thread's open log"""
    m = S.map0(th)
    for i in range(n): m = S.passoc(m, S.box(i), S.fresh_box(base + i, th), th=th)
    return m


def freed_of(D, blocks, since):
    fr = D.freed(since)
    return sum(1 for b in blocks if b in fr)


def ks1_keep_on_return(args):
    """R2 (STATUS K1): a value built in a nested scope and RETURNED. (a) the existing sequence — the inner scope keeps
    v, then tosses: v is freed by the toss's flush (the scope's state dropped with it). (b) the parent keeps v AFTER the
    toss: too late (the advancing flush ran). (c) a hold taken before the toss (the parent's, or the mailbox's), the
    parent's keep after, the hand hold dropped: v whole, freed only at the parent's toss. (c) is the shape of the
    `tally_scope_close [s v]` the lowering needs (keep into the parent, then toss) — PASS = (c) holds"""
    S = world(args); D = TD(S); K = D.K
    outer = KScope(D)
    inner = KScope(D); v = inner.build(lambda: build_map(S, 500, 0)); vb = S.reach(v)
    m0 = D.mark(); inner.toss(); a_freed = freed_of(D, vb, m0)
    inner = KScope(D); v3 = inner.build(lambda: build_map(S, 500, 2000)); v3b = S.reach(v3)
    K["tally_hold"](v3)
    m2 = D.mark(); inner.toss(); c_at_toss = freed_of(D, v3b, m2)
    K["tally_scope_keep"](v3); K["tally_drop"](v3); churn(D); c_after = freed_of(D, v3b, m2)
    c_whole = map_whole(S, v3, 500, 2000); c_live = not S.is_free(v3)
    m3 = D.mark(); outer.toss(); c_outer = freed_of(D, v3b, m3)
    st = D.stats()
    # (b) last: it keeps a block the toss already freed (no legitimate sequence does) — its unheld drops are its own
    inner = KScope(D); v2 = inner.build(lambda: build_map(S, 500, 1000)); v2b = S.reach(v2)
    m1 = D.mark(); inner.toss(); b_at_toss = freed_of(D, v2b, m1); K["tally_scope_keep"](v2); churn(D); b_after = freed_of(D, v2b, m1)
    ok = c_at_toss == 0 and c_after == 0 and c_whole and c_live and c_outer == len(v3b) and st["unheld"] == 0
    result("KS1 keep on return", ok,
           "(a) keep-in-inner then toss: %d of %d blocks freed at the toss | (b) parent keeps after the toss: %d freed at the toss, %d after churn | (c) hold before the toss, parent keeps after, hold dropped: %d freed at the toss, %d after churn, whole %s, live %s; freed at the parent's toss %d of %d | unheld %d"
           % (a_freed, len(vb), b_at_toss, b_after, c_at_toss, c_after, c_whole, c_live, c_outer, len(v3b), st["unheld"]))


def ks2_unwind(args):
    """R4 (STATUS K2): an inner scope left open (a throw unwound past its toss), then the OUTER scope's toss. The design:
    the thread's open scope is the outer's parent (0 here) afterwards, the inner's blocks freed with the outer's log
    (tl_close_to), the inner's atom dropped. PASS = tally_scope_current reads 0 after the outer toss"""
    S = world(args); D = TD(S); K = D.K
    outer = KScope(D); kept = outer.build(lambda: build_map(S, 100, 0)); kb = S.reach(kept)
    inner = KScope(D); junk = inner.build(lambda: build_map(S, 200, 500)); jb = S.reach(junk)
    m0 = D.mark(); outer.toss()
    cur = K["tally_scope_current"]()
    junk_freed = freed_of(D, jb, m0); kept_freed = freed_of(D, kb, m0)
    inner_atom_free = S.is_free(inner.atom)
    later = KScope(D); w = later.build(lambda: build_map(S, 50, 900)); wb = S.reach(w)
    m1 = D.mark(); later.toss(); later_freed = freed_of(D, wb, m1)
    cur2 = K["tally_scope_current"]()
    st = D.stats()
    ok = cur == 0 and cur2 == 0 and junk_freed == len(jb) and kept_freed == len(kb) and later_freed == len(wb)
    result("KS2 unwinding past an open inner scope", ok,
           "open scope after the outer toss %d (0 = none; the inner left open was %d: stale %s); the inner's %d blocks freed by the outer toss %d; the outer's kept %d freed %d; the inner's atom block free %s; a later scope frees its own %d of %d; open scope after it %d; unheld %d"
           % (cur, inner.atom, cur == inner.atom, len(jb), junk_freed, len(kb), kept_freed, inner_atom_free, later_freed, len(wb), cur2, st["unheld"]))


def ks3_frame_store(args):
    """R3's mechanism (the b24dcf07 failure): a value built in a scope and STORED by a raw i32 store into a frame slot
    (the compiler's frame-set-slot-*, no rule) is freed at the scope's toss under the frame. The store rule by hand —
    the frame holds v (tally_hold) before the store — keeps it; the frame letting go (tally_drop + flush) frees it.
    PASS = the by-hand rule keeps and the drop frees"""
    S = world(args); D = TD(S); K = D.K
    f = K["alloc_block"](5)                                         # a raw frame block of the run's (outside every scope)
    sc = KScope(D); v = sc.build(lambda: build_map(S, 300, 0)); vb = S.reach(v)
    st32(S, f + 24, v)                                              # the inline store, no rule
    m0 = D.mark(); sc.toss(); a_freed = freed_of(D, vb, m0)
    sc = KScope(D); v2 = sc.build(lambda: build_map(S, 300, 1000)); v2b = S.reach(v2)
    K["tally_hold"](v2); st32(S, f + 28, v2)                        # the store rule by hand: the frame holds v2
    m1 = D.mark(); sc.toss(); churn(D); b_freed = freed_of(D, v2b, m1); b_whole = map_whole(S, v2, 300, 1000)
    K["tally_drop"](v2); D.quiesce(); c_freed = freed_of(D, v2b, m1)
    st = D.stats()
    ok = a_freed == len(vb) and b_freed == 0 and b_whole and c_freed == len(v2b) and st["unheld"] == 0
    result("KS3 the frame-store rule", ok,
           "raw store, no rule: %d of %d freed at the toss (the b24dcf07 failure) | the frame holds first: %d freed at the toss, whole after churn %s; the frame lets go: %d of %d freed | unheld %d"
           % (a_freed, len(vb), b_freed, b_whole, c_freed, len(v2b), st["unheld"]))


def ks4_handoff(args):
    """R5 b, c: a value built in a scope on thread 1 (a worker's task) and delivered to thread 0 (main's join). The mesh's
    order today: the worker's toss, THEN the store for the joiner (transform.py $vs_task_run) — (a) measured. The design:
    the result slot HOLDS the value before the producer's toss (the store rule for the mailbox), the receiver's open scope
    keeps it and the slot lets go — (b); (c) the race: the producer tosses and REUSES its free list before the receiver
    reads — without the hold the delivered bytes change; with it no byte changes. PASS = (b) whole and live, freed once
    at the receiver's toss, and (c) 0 bytes changed under the hold"""
    S = world(args); D0 = TD(S, 0); D1 = TD(S, 1); K0 = D0.K; K1 = D1.K; t1 = S.t[1]
    sc1 = KScope(D1); v = sc1.build(lambda: build_on(S, t1, 400, 0)); vb = S.reach(v)
    m0 = D0.mark(); sc1.toss(); a_freed = freed_of(D0, vb, m0)
    sc1 = KScope(D1); v2 = sc1.build(lambda: build_on(S, t1, 400, 1000)); v2b = S.reach(v2)
    K1["tally_hold"](v2)                                            # the mailbox's hold, before the producer's toss
    m1 = D0.mark(); sc1.toss(); b_at_toss = freed_of(D0, v2b, m1)
    sc0 = KScope(D0); K0["tally_scope_keep"](v2); K0["tally_drop"](v2)   # main takes it: its scope keeps, the slot lets go
    churn(D1); b_whole = map_whole(S, v2, 400, 1000); b_live = not S.is_free(v2)
    m2 = D0.mark(); sc0.toss(); b_main = freed_of(D0, v2b, m2)
    trace = [S.ld(S.trace + 8 + 4 * i) for i in range(m1, D0.mark())]
    once = all(trace.count(b) == 1 for b in v2b)
    sc1 = KScope(D1); v3 = sc1.build(lambda: build_on(S, t1, 400, 2000)); v3b = S.reach(v3)
    snap = {b: S.W.bytes_at(b, 32) for b in v3b}   # the own header's first 32 B: every block has them (a 32-B box has no more)
    sc1.toss(); build_on(S, t1, 400, 3000)                          # the producer reuses its free list before main reads
    c_changed = sum(1 for b in v3b if S.W.bytes_at(b, 32) != snap[b])
    sc1 = KScope(D1); v4 = sc1.build(lambda: build_on(S, t1, 400, 4000)); v4b = S.reach(v4)
    snap4 = {b: S.W.bytes_at(b, 32) for b in v4b}
    K1["tally_hold"](v4); sc1.toss(); build_on(S, t1, 400, 5000)
    d_changed = sum(1 for b in v4b if S.W.bytes_at(b, 32) != snap4[b]); d_whole = map_whole(S, v4, 400, 4000)
    d_which = []
    for b in v4b:
        now = S.W.bytes_at(b, 32)
        if now != snap4[b]:
            diffs = [i for i in range(32) if now[i] != snap4[b][i]]
            d_which.append("block %d (root %s, tag %d, count %d) bytes %s: %s -> %s" % (b, b == v4, S.u8(b + 256), K1["tally_count"](b), diffs[:8], snap4[b][diffs[0]:diffs[-1] + 1].hex()[:48], now[diffs[0]:diffs[-1] + 1].hex()[:48]))
    sc0 = KScope(D0); K0["tally_scope_keep"](v4); K0["tally_drop"](v4); sc0.toss()
    st = D0.stats()
    ok = b_at_toss == 0 and b_whole and b_live and b_main == len(v2b) and once and d_changed == 0 and d_whole and st["unheld"] == 0
    result("KS4 the thread hand-off", ok,
           "(a) the mesh's order today, toss then deliver: %d of %d blocks freed before the join | (b) the slot holds before the producer's toss, main keeps + the slot lets go: %d freed at the producer's toss, whole %s, live %s, freed at main's toss %d of %d, each once %s | (c) the race, no hold: %d of %d blocks' bytes changed by the producer's reuse; with the hold: %d changed %s, whole %s | unheld %d"
           % (a_freed, len(vb), b_at_toss, b_whole, b_live, b_main, len(v2b), once, c_changed, len(v3b), d_changed, d_which, d_whole, st["unheld"]))


def ks5_cost(args):
    """R6's kernel-side basis: what one scope open + toss allocates and frees, by class, and its wall time driven from
    Python (an upper bound on the kernel's own cost). PASS = every class's frees equal its allocs"""
    S = world(args); D = TD(S); K = D.K
    out = K["alloc_block"](5); K["alloc_track_start"]()
    t0 = time.time()
    for i in range(10000):
        sc = KScope(D); sc.toss()
    dt = time.time() - t0
    K["alloc_track_stop"](out)
    allocs = [S.ld(out + 4 * i) for i in range(16)]; frees = [S.ld(out + 64 + 4 * i) for i in range(16)]
    K["free_block_off"](out)
    sizes = {}
    for c in range(16):
        if allocs[c]:
            try: sizes[c] = K["class_to_block_size"](c)
            except KeyError: sizes[c] = -1
    per = {c: allocs[c] / 10000.0 for c in range(16) if allocs[c]}
    byts = sum(allocs[c] * sizes[c] for c in sizes if sizes[c] > 0) / 10000.0
    ok = all(abs(allocs[c] - frees[c]) <= 8 for c in range(16))   # the allocator's own storage may keep a few chunks
    result("KS5 the cost of one scope", ok,
           "10,000 open+toss: %.2f us each from Python; allocs per open by class %s (block sizes %s) = %.0f B allocated and freed per open; frees by class %s"
           % (dt * 1e6 / 10000, per, sizes, byts, {c: frees[c] for c in range(16) if frees[c]}))


def ks6_marker_at_a_chain(args):
    """L24 (found on the scratch pair, 3:50 PM ET): a child scope opened exactly when its atom's allocation CHAINS the parent's
    log to a new chunk. tally_scope_open read the child's log MARKER (the parent's newest chunk) BEFORE tally_atom_new, so
    the marker named the old chunk and the child's close walked past its own log and closed the PARENT's log as lost —
    freeing the parent's live, uncounted temporaries (a reduce's accumulator cells: `(reduce (fn [a x] (conj a x)) []
    (range 30))` answered nil). One chance in 2,556 per open with the 10-KB chunk; one in 28 with K3's first chunk.
    PASS = the parent's temporaries survive a child's close at every fill of the parent's log from 20 to 40 notes"""
    S = world(args); D = TD(S); K = D.K
    bad = []
    for fill in range(20, 41):
        parent = KScope(D)
        temps = [D.fresh(5000 + i) for i in range(fill)]            # the parent's uncounted temporaries, noted in its log
        child = KScope(D)                                           # its atom's allocation is the parent's next note
        v = D.fresh(7777)
        K["tally_scope_close"](child.atom, v)
        freed = [t for t in temps if S.is_free(t)]
        cur = K["tally_scope_current"]()
        if freed or cur != parent.atom:
            bad.append((fill, len(freed), cur == parent.atom))
        parent.toss()
    result("KS6 the child's marker at the parent's chain", not bad,
           "fills 20..40 of the parent's log, one child close each: parents whose temporaries were freed by the child's close %s (fill, freed, open scope intact)" % (bad if bad else "none"))


def ks7_chain_under_a_marker(args):
    """L24 (found on the cut-#3 pair, 4:14 PM ET): a scope whose MARKER is non-zero (it opened under a scope whose log is open:
    every defn's body scope under a form) keeps 30 values — its keep block chains at 27, a CAS of the scope atom. The
    atom's slot image is made of the keep block's first bytes (the marker among them, +12), so a marker written after the
    mint fails that CAS: tl_keep_in trapped `unreachable` under the closure of (reduce (fn [m i] (assoc m i …)) {} (range
    2000)) inside a defn. PASS = 30 keeps into a scope under an open parent, every value whole, and KS6's parent unharmed"""
    S = world(args); D = TD(S); K = D.K
    outer = KScope(D)
    temps = [D.fresh(9000 + i) for i in range(5)]                 # the outer's log is open and non-empty: the inner's marker is its chunk
    inner = KScope(D)
    vals = []
    try:
        for i in range(30):
            g = KScope(D); v = build_map(S, 3, i * 10); K["tally_scope_close"](g.atom, v); vals.append(v)
        ok = all(not S.is_free(x) and map_whole(S, x, 3, j * 10) for j, x in enumerate(vals))
        inner.toss()
        ok = ok and all(not S.is_free(t) for t in temps) and K["tally_scope_current"]() == outer.atom
        detail = "30 closes into a scope under an open parent: every value whole %s; the parent's temporaries live after the inner toss %s" % (ok, all(not S.is_free(t) for t in temps))
    except Exception as e:
        ok = False; detail = "TRAP at keep %d: %s" % (len(vals) + 1, str(e).splitlines()[0][:120])
    result("KS7 the keep block's chain under a marker", ok, detail)



def ks8_store_into_a_logged_container(args):
    """L24 K6 (2026-10-24): a container its scope's log noted (a transient made in the outer scope), written inside 40
    nested scopes — each a step that allocates the trie nodes and the value it stores. The store rule must hold what the
    container stores although the container was never held (tally_store publishes it under its log). MEASURED before
    (vs/spike/l24/q12_shapes_uaf.vs): the reduce over a transient map trapped — each step's toss freed the nodes it had
    written into the transient. PASS = the transient whole after the nested tosses and churn, and the outer toss frees
    every block it reaches"""
    S = world(args); D = TD(S); K = D.K; P = S.t[0].pr
    outer = KScope(D)
    # tr_new's steps without its edit-id counter (that reads the var registry, a stub in this world): the kernel's
    # unsealed root copy, the live bit (+325 bit 5), an edit id at +328
    t = K["hm_transient"](S.map0())
    w = S.ld(t + 324); st32(S, t + 324, (w & ~(0xff << 8)) | ((((w >> 8) & 159) | 32) << 8)); st32(S, t + 328, 7)
    for i in range(40):
        inner = KScope(D)
        P("rt-transient-assoc")(t, S.box(i), S.fresh_box(5000 + i))
        inner.toss()
    churn(D)
    whole = map_whole(S, t, 40, 5000)
    tb = S.reach(t)
    m0 = D.mark(); outer.toss(); D.quiesce(); freed = freed_of(D, tb, m0)
    st = D.stats()
    ok = whole and freed == len(tb) and st["unheld"] == 0
    result("KS8 a store into a logged container", ok,
           "a transient written in 40 nested scopes: whole after their tosses and churn %s; the outer toss frees %d of the %d blocks it reaches; unheld %d"
           % (whole, freed, len(tb), st["unheld"]))


def ks9_loop_carry(args):
    """L24 K7 (2026-10-24): a loop's carry — the carry scope's slot 0 holds the carried value, replaced at each of 20
    iterations (each built in its own iteration scope, then the iteration tossed), then a throw out of the loop: an
    iteration left open and the carry scope tossed by the catcher. MEASURED before (vs/spike/l24/q11_loop_throw.vs): the
    carried holds a throw skipped kept 17 blocks a round. PASS = each carried value whole after its iteration's toss, each
    replaced one freed, and the carry scope's toss frees the last carried value and the open iteration's blocks"""
    S = world(args); D = TD(S); K = D.K
    outer = KScope(D)
    v0 = outer.build(lambda: build_map(S, 50, 0))
    C = KScope(D)
    K["tally_keep_set"](C.atom, 0, v0)
    prev = v0; prev_ok = True; whole_ok = True
    for it in range(1, 21):
        I = KScope(D)
        K["tally_log_open"](); v = build_map(S, 50, it * 100); K["tally_log_close"](1)
        K["tally_keep_set"](C.atom, 0, v)
        I.toss(); churn(D)
        whole_ok = whole_ok and map_whole(S, v, 50, it * 100)
        if it > 1: prev_ok = prev_ok and S.is_free(prev)
        prev = v
    vb = S.reach(prev)
    I = KScope(D); junk = I.build(lambda: build_map(S, 30, 9000)); jb = S.reach(junk)
    m0 = D.mark(); C.toss(); D.quiesce()
    last_freed = freed_of(D, vb, m0); junk_freed = freed_of(D, jb, m0)
    cur = K["tally_scope_current"]()
    outer.toss()
    st = D.stats()
    ok = whole_ok and prev_ok and last_freed == len(vb) and junk_freed == len(jb) and cur == outer.atom and st["unheld"] == 0
    result("KS9 a loop's carry", ok,
           "20 iterations: every carried value whole after its toss %s, every replaced one freed %s; the carry scope's toss frees the last %d of %d and the open iteration's %d of %d; the open scope after it is the outer %s; unheld %d"
           % (whole_ok, prev_ok, last_freed, len(vb), junk_freed, len(jb), cur == outer.atom, st["unheld"]))


def ks10_nested_inline_keep(args):
    """D7-34 (the F1 regression): the D7-32 lazy keep stores a scope's FIRST kept value INLINE in its 20-B frame
    (at +16). The outer scope's first (and only) keep is v1, so v1 sits in the outer frame's inline slot; a nested
    scope then materializes — its frame push must land AFTER the outer's whole 20 bytes. If the push advances the
    frame-stack pointer by 16 instead of 20 (the pre-fix tl_scope_mat), the inner frame's keep-word store lands on
    the outer's inline slot, the inner's toss clears that same word to 0, and the outer's toss drops 0: v1's hold
    is never dropped and its blocks never free. PASS = both scopes tossed and churned, v1's and v2's blocks are
    ALL freed (their counts back to baseline) and no drop was unheld"""
    S = world(args); D = TD(S); K = D.K
    outer = KScope(D); v1 = outer.build(lambda: build_map(S, 50, 0)); v1b = S.reach(v1)
    inner = KScope(D); v2 = inner.build(lambda: build_map(S, 50, 1000)); v2b = S.reach(v2)
    m0 = D.mark(); inner.toss(); outer.toss(); churn(D)
    v1_freed = freed_of(D, v1b, m0); v2_freed = freed_of(D, v2b, m0)
    cur = K["tally_scope_current"]()
    st = D.stats()
    ok = v1_freed == len(v1b) and v2_freed == len(v2b) and cur == 0 and st["unheld"] == 0
    result("KS10 nested scope over an inline keep", ok,
           "the outer's inline-kept %d blocks freed %d after both tosses; the inner's %d freed %d; open scope after %d; unheld %d"
           % (len(v1b), v1_freed, len(v2b), v2_freed, cur, st["unheld"]))


def ks11_inline_then_promote(args):
    """D9-3 (the lazy keep's promotion, kernel-direct; scope_per_form_test.vs's d7b cannot build n distinct keeps in ONE
    scope from .vs — every deref keeps in its own scope, MEASURED). Values built and kept by an outer scope; then, per
    row, a fresh scope keeps k of them and the class-5 allocations are counted around the keeps alone (alloc_track):
    k=1 → 0 blocks (the inline keep, tally.vs tl_keep_in's zero arm), the same value kept twice → 0 (the inline dedupe),
    k=2 → 1 block (the promotion carries the inline value over), k=3 → 1 (appended to that block). Each value's count is
    its base + 1 while kept and back to its base after the toss. PASS = blocks (0 0 1 1), counts restored, unheld 0"""
    S = world(args); D = TD(S); K = D.K
    outer = KScope(D)
    vs = [outer.build(lambda i=i: build_map(S, 20, 1000 * i)) for i in range(3)]
    base = [D.count(v) for v in vs]
    out = K["alloc_block"](5)
    rows = []
    for ks in ([0], [0, 0], [0, 1], [0, 1, 2]):
        sc = KScope(D)
        K["alloc_block"](4)   # a logged allocation materializes the scope (frame + log) BEFORE the window (tl_log_note)
        K["alloc_track_start"]()
        for j in ks: sc.keep(vs[j])
        K["alloc_track_stop"](out)
        c5 = S.ld(out + 4 * 5)
        held = [D.count(vs[j]) - base[j] for j in sorted(set(ks))]
        sc.toss(); churn(D)
        back = all(D.count(v) == b for v, b in zip(vs, base))
        rows.append((len(ks), len(set(ks)), c5, held, back))
    K["free_block_off"](out)
    whole = all(map_whole(S, v, 20, 1000 * i) for i, v in enumerate(vs))
    outer.toss()
    st = D.stats()
    ok = [r[2] for r in rows] == [0, 0, 1, 1] and all(h == [1] * len(h) for _, _, _, h, _ in rows) \
        and all(r[4] for r in rows) and whole and st["unheld"] == 0
    result("KS11 inline keep, then one promoted block", ok, " | ".join(
        "%d keeps of %d distinct: class-5 allocs %d, counts over base %s, restored after the toss %s" % r for r in rows)
        + "; values whole %s; unheld %d" % (whole, st["unheld"]))


TESTS = [ks1_keep_on_return, ks2_unwind, ks3_frame_store, ks4_handoff, ks5_cost, ks6_marker_at_a_chain, ks7_chain_under_a_marker,
         ks8_store_into_a_logged_container, ks9_loop_carry, ks10_nested_inline_keep,
         ks11_inline_then_promote]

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
    print("SPIKE: %d/%d PASS" % (sum(1 for _, ok in RESULTS if ok), len(RESULTS)))
