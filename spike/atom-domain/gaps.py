#!/usr/bin/env python3
"""GAP PROBES for the atom-domain implementation plan (2026-10-20). Each probe drives the spike's Domain / Scope over the
real kernel and reports whether a shape the plan does not cover breaks the mechanism. Nothing here lands; tooling,
not product code (tooling is Python).

  G1 move between atoms   (let [x (:k @a)] (swap! a dissoc :k) (swap! b assoc :k x)) inside one scope
  G2 move inside one atom (swap! a #(-> % (dissoc 1) (assoc 2 (% 1)))): the walk with and without the orphan rule's
                          read of the new value (memory-model.md model point 3 forbids that read)
  G3 one scope, two adopters: results promoted into two different atoms; the second one drops its value later
  G4 adopted, then dropped by the adopter before the scope's toss
  G5 a long-lived outer scope (a REPL session, a serve loop, a program's main form) around short inner scopes
  G6 owner ids: the 256-id range of a domain, the pages each owner holds, the cost of switching the allocator id

usage: gaps.py [--kernel K] [--pr P] [probe ...]
"""
import argparse, time, ctypes
import spike
from spike import Slab, Domain, Scope, build_map, map_whole, churn, ForeignDomainValue

RESULTS = []
def result(name, gap, detail):
    RESULTS.append((name, gap))
    print("RESULT %-34s %s  %s" % (name, "GAP REPRODUCED" if gap else "holds", detail), flush=True)

def scope_on(D, parent, slot):
    """a scope pinned on a chosen reader slot (the spike rotates slots; a probe that nests scopes must not collide)"""
    Scope.n = slot - 2
    return Scope(D, parent)

def freed(D, blocks): return sum(1 for b in blocks if b in D.freed_offs)

def g1_move_between_atoms(S):
    rows = []
    for did, counting, deferred in ((20, False, False), (21, True, False), (19, True, True)):
        D = Domain(S, did, "runtime"); D.counting = counting; D.deferred = deferred
        frame, a, b = D.atom(), D.atom(), D.atom()
        D.swap(a, lambda old: S.passoc(old, S.box(1), build_map(S, 50, 600)))
        sc = scope_on(D, frame, 2)
        x = S.get(a.peek(), 1)                                                   # the deref: a reference, no `$`
        D.swap(a, lambda old: S.t[0].pr("rt-map-dissoc")(old, S.box(1)))       # a drops it (queued under the pin)
        D.swap(b, lambda old: S.passoc(old, S.box(1), x))                      # b stores it
        sc.toss(); D.flush(); churn(S, a.owner); churn(S, b.owner)
        y = S.get(b.peek(), 1)
        whole = y == x and map_whole(S, y, 50, 600)
        D.swap(b, lambda old: S.t[0].pr("rt-map-dissoc")(old, S.box(1)))    # then b drops it too
        D.flush()
        left = sum(1 for blk in S.reach(x) if blk not in D.freed_offs) if whole else -1
        rows.append(("counts, deferred release" if deferred else "counts" if counting else "diff + owners", whole, x in D.freed_offs, left, D.stats["taken back"]))
    gap = any(not w for _, w, _, _, _ in rows[:2])
    result("G1 move between atoms", gap, " | ".join("%s: b's value whole after the scope's toss and a churn %s (the moved root freed while b held it: %s)%s"
                                                    % (l, w, f and w is False, "; taken back at the flush %d; after b drops it, %d of its blocks never freed" % (t, lf) if l.endswith("release") else "")
                                                    for l, w, f, lf, t in rows))

def g2_move_inside_one_atom(S):
    rows = []
    for did, counting, orphan_reach in ((22, False, True), (23, False, False), (24, True, None)):
        D = Domain(S, did, "runtime"); D.counting = counting
        a = D.atom(lambda: build_map(S, 2000, 0))
        D.swap(a, lambda old: S.passoc(old, S.box(5000), build_map(S, 50, 700)))
        v = S.get(a.peek(), 5000)
        reach_read = [0]
        orig_reach = S.reach
        if orphan_reach is False:                                          # the walk alone: no read of the new value
            def reach_no_live(val, acc=None, _new=[None]):
                return set() if val == S._new_root else orig_reach(val, acc)
            S.reach = reach_no_live
        elif orphan_reach:
            def reach_counting(val, acc=None):
                r = orig_reach(val, acc)
                if val == S._new_root: reach_read[0] += len(r)
                return r
            S.reach = reach_counting
        def move(old):
            m = S.passoc(S.t[0].pr("rt-map-dissoc")(old, S.box(5000)), S.box(5001), S.get(old, 5000))
            S._new_root = m
            return m
        try:
            D.swap(a, move)
        finally:
            S.reach = orig_reach
        D.flush(); churn(S, a.owner)
        w = S.get(a.peek(), 5001)
        whole = w == v and map_whole(S, w, 50, 700)
        label = "counts" if counting else ("walk + orphan rule (reads the new value)" if orphan_reach else "walk alone (memory-model point 3)")
        rows.append((label, whole, reach_read[0]))
    gap = any(not w for _, w, _ in rows)
    result("G2 move inside one atom", gap, " | ".join("%s: moved value whole %s%s" % (l, w, "; blocks the orphan rule read for this one write: %d" % r if r else "")
                                                       for l, w, r in rows))

def g3_two_adopters(S):
    rows = []
    for did, counting in ((25, False), (26, True)):
        D = Domain(S, did, "runtime"); D.counting = counting
        a, b = D.atom(), D.atom()
        sc = scope_on(D, a, 2)                                             # the spike's scope names ONE adopter
        sc.put(1, lambda: build_map(S, 50, 100)); sc.put(2, lambda: build_map(S, 50, 200))
        v2 = sc.get(2); v2b = S.reach(v2)
        sc.promote(1, a, 1); sc.promote(2, b, 1)                           # a request updating two atoms
        sc.toss(); D.flush()
        D.swap(b, lambda old: S.t[0].pr("rt-map-dissoc")(old, S.box(1)))  # b drops its value later
        D.flush()
        rows.append((counting, len(v2b) - freed(D, v2b), len(v2b), map_whole(S, S.get(a.peek(), 1), 50, 100)))
    gap = any(left for _, left, _, _ in rows)
    result("G3 one scope, two adopters", gap, " | ".join("%s: after b dropped its adopted value, %d of %d blocks never freed; a's value whole %s"
                                                          % ("counts" if c else "diff + owners + forward", l, n, w) for c, l, n, w in rows))

def g4_adopted_then_dropped(S):
    rows = []
    for did, counting in ((27, False), (28, True)):
        D = Domain(S, did, "runtime"); D.counting = counting
        a = D.atom()
        sc = scope_on(D, a, 2)
        sc.put(1, lambda: build_map(S, 50, 300)); v = sc.get(1); vb = S.reach(v)
        sc.promote(1, a, 7)
        D.swap(a, lambda old: S.passoc(old, S.box(7), S.fresh_box(1)))     # the adopter replaces it, scope still open
        sc.toss(); D.flush()
        rows.append((counting, len(vb) - freed(D, vb), len(vb)))
    gap = any(left for _, left, _ in rows)
    result("G4 adopted, dropped before the toss", gap, " | ".join("%s: %d of %d blocks never freed" % ("counts" if c else "diff + owners + forward", l, n)
                                                                   for c, l, n in rows))

def g5_outer_scope(S):
    rows = []
    for did, counting, held in ((29, False, False), (30, True, False), (18, True, True)):
        D = Domain(S, did, "runtime"); D.counting = counting; D.deferred = held
        frame, a = D.atom(), D.atom()
        D.swap(a, lambda old: S.passoc(old, S.box(1), build_map(S, 30, 0)))
        outer = scope_on(D, frame, 7)                                      # the session / serve loop / main form
        if held: D.unpin(outer.pin_slot)                                   # the arm under test: scopes do not pin; what a
        f0 = D.stats["freed"]                                              # scope keeps, it holds (a count)
        for i in range(200):                                               # 200 inputs or requests, each its own scope
            sc = scope_on(D, frame, 1 + i % 6)
            if held: D.unpin(sc.pin_slot)
            sc.put(1, lambda i=i: build_map(S, 20, i))
            D.swap(a, lambda old, i=i: S.passoc(old, S.box(1), build_map(S, 30, 1000 * i)))
            sc.toss()
        during = D.stats["freed"] - f0
        queued = sum(len(o) for _, o in D.queue)
        outer.toss(); D.flush()
        rows.append(("counts, scopes hold instead of pinning" if held else "counts" if counting else "diff + owners", during, queued, D.stats["freed"] - f0 - during))
    gap = any(d == 0 and q > 0 for _, d, q, _ in rows[:2])
    result("G5 long-lived outer scope", gap, " | ".join("%s: blocks freed while the outer scope was open %d; queued %d; freed at its toss %d"
                                                         % (l, d, q, f) for l, d, q, f in rows))

def g8_deref_held_by_scope(S):
    """G5's alternative, against T7's shape: the scope does NOT pin; the deref'd value it keeps is stored in its scope
    atom (a counted holder). The source replaces it; it must stay whole until the toss and be freed there"""
    D = Domain(S, 34, "runtime"); D.counting = True; D.deferred = True
    frame, a = D.atom(), D.atom()
    D.swap(a, lambda old: S.passoc(old, S.box(1), build_map(S, 200, 800)))
    sc = scope_on(D, frame, 2); D.unpin(sc.pin_slot)
    held = S.get(a.peek(), 1); hb = S.reach(held)
    sc.put(1, lambda: held)                                                # the local is frame data: a holder
    D.swap(a, lambda old: S.passoc(old, S.box(1), build_map(S, 5, 0)))      # the source replaces it
    D.flush(); churn(S, frame.owner)
    during = map_whole(S, held, 200, 800) and not any(x in D.freed_offs for x in hb)
    sc.toss(); D.flush()
    after = all(x in D.freed_offs for x in hb)
    result("G8 deref held by the scope atom", not (during and after), "no scope pin: the held value whole after the source's write and a churn %s; freed at the toss %s (%d blocks)" % (during, after, len(hb)))

def g6_owner_ids(S):
    K = S.t[0].K
    D = Domain(S, 31, "runtime")
    made, refused_at = [], None
    for i in range(300):
        a = D.atom(lambda: build_map(S, 3, i))
        try:
            D.swap(a, lambda old: S.passoc(old, S.box(9), S.fresh_box(9)))
        except ForeignDomainValue:
            refused_at = i; break
        made.append(a)
    def pages_of(atoms):
        pages = {}
        for a in atoms:
            for blk in S.reach(a.a):
                p = K["page_of"](blk); pages[p] = S.ld(p + 28)
        return len(pages), sum(pages.values())
    per_owner = pages_of(made[:200])
    S2 = Slab(ARGS.kernel, ARGS.pr)
    D2 = Domain(S2, 32, "runtime"); one = D2.new_owner()
    shared = [D2.atom(lambda i=i: build_map(S2, 3, i), owner=one) for i in range(200)]
    K2 = S2.t[0].K; pg = {}
    for a in shared:
        for blk in S2.reach(a.a):
            p = K2["page_of"](blk); pg[p] = S2.ld(p + 28)
    one_owner = (len(pg), sum(pg.values()))
    t0 = time.perf_counter()
    for i in range(200): S.set_owner(D.did * 256 + 1 + i % 2)
    t_switch = (time.perf_counter() - t0) / 200
    t0 = time.perf_counter()
    for i in range(200): K["alloc_current_thread_id"]()
    t_call = (time.perf_counter() - t0) / 200
    S.set_owner(D.did * 256)
    gap = refused_at is not None or per_owner[1] > 4 * one_owner[1]
    result("G6 owner ids", gap, "the domain's own atoms refused as foreign from atom #%s (ids past did*256+255 land in the next domain's range) | 200 atoms of 3 entries, an owner each: %d pages, %.1f MiB | the same 200 under one owner: %d pages, %.2f MiB | one allocator-id switch %.0f us (a plain export call %.1f us)"
           % (refused_at, per_owner[0], per_owner[1] / 2**20, one_owner[0], one_owner[1] / 2**20, t_switch * 1e6, t_call * 1e6))

def g7_lost_cas_walk(S):
    """memory-model.md model point 5: a lost CAS frees its own tree by THE WALK with old and new exchanged. An attempt
    that stored another atom's value (a reference, no `$`) is measured here without losing a CAS: the exchanged walk
    is computed and its blocks are classified"""
    D = Domain(S, 33, "runtime")
    a, b = D.atom(), D.atom()
    D.swap(a, lambda old: S.passoc(old, S.box(1), build_map(S, 50, 900)))
    M = S.get(a.peek(), 1); mb = S.reach(M)
    S.set_owner(b.owner)
    b_old = b.peek(); attempt = S.passoc(b_old, S.box(1), M)               # b's attempt: store a's value
    S.set_owner(D.did * 256)
    named = S.diff(attempt, b_old)                                         # the exchanged walk: what it would free
    of_a = len(named & mb); own = {x for x in named if S.owner(x) == b.owner}
    result("G7 lost-CAS walk, shared value", of_a > 0, "the exchanged walk names %d blocks; %d of them are a's live value (a's 50-entry map has %d blocks); the attempt's own: %d"
           % (len(named), of_a, len(mb), len(own)))

PROBES = [g1_move_between_atoms, g2_move_inside_one_atom, g3_two_adopters, g4_adopted_then_dropped, g5_outer_scope, g6_owner_ids,
          g7_lost_cas_walk, g8_deref_held_by_scope]

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--kernel", default=spike.KERNEL)
    ap.add_argument("--pr", default=spike.PROGRAM_RUNTIME)
    ap.add_argument("--deferred-release", action="store_true", help="the counts arms release at the flush (G1's fix)")
    ap.add_argument("probes", nargs="*")
    ARGS = ap.parse_args()
    spike.DEFERRED = ARGS.deferred_release
    for f in [f for f in PROBES if not ARGS.probes or any(f.__name__.startswith(n) for n in ARGS.probes)]:
        S = Slab(ARGS.kernel, ARGS.pr)
        try:
            f(S)
        except Exception as e:
            import traceback; traceback.print_exc()
            result(f.__name__, True, "EXCEPTION %s: %s" % (type(e).__name__, e))
    print("GAPS: %d of %d probes reproduce a gap" % (sum(1 for _, g in RESULTS if g), len(RESULTS)))
