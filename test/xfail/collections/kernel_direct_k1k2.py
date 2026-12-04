#!/usr/bin/env python3
"""L08 follow-up unit — kernel-direct probe of the two kernel fixes (tooling, not product code).

K1  kmap.vs km_mk_leaf frees the km_alloc_sized staging block string_create copied: tks / tkn / tkb / tkz leave the live-block
    count of class 4 unchanged (a 1,000-call run), and the leaf they answer still holds the key bytes.
K2  retire.vs reads a sorted root's comparator box ('scmp' [tag meta cmp idx]) and its index nodes ('sidx' [tag left right key
    size]): rt_scan_value does not give up on them (the receipt's inconclusive word reads 0), the positional diff releases the
    old box and the index nodes the write retired and keeps the ones the new index shares (at the same position or not), and the
    hold ledger counts the box and the nodes, so a second holder's index survives a sweep.

The shapes are built by hand over the REAL kernel (python `wasmtime`, one shared memory) exactly as program_runtime.vs scmp_mk /
sx_node build them: every word written whole, nothing zeroed. A kernel without the fix reads the opposite on every K1 line and on
the K2 lines marked (needs K2).

usage: kernel_direct_k1k2.py <kernel.wasm> [k1] [k2]      (default: both)"""
import ctypes, importlib.util, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "..", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)

SCMP = 0x706d6373
SIDX = 0x78646973
TK_CLO = 0x636c6f20


def census(k, cls):
    o = k.f("alloc_block", 3)
    k.f("alloc_census", cls, o)
    r = [k.ld(o + 4 * i) for i in range(3)]
    k.f("free_block_off", o)
    return r  # pages, total, used


def used(k, cls):
    return census(k, cls)[2]


def c_k1(path):
    k = kd.fresh(path)
    src = k.f("alloc_block", 4)
    assert src > 0
    for i in range(16):
        k.st(src + 4 * i, 0x41424344)       # "DCBA" x 4 bytes... any bytes
    # warm: every class this loop touches has its page, so the baseline is stable
    for f in (lambda: k.f("tks", src, 3), lambda: k.f("tkn", 3.5), lambda: k.f("tkb", 1), lambda: k.f("tkz")):
        k.f("free_block_off", f())
    for name, mk in (("tks (short keyword text)", lambda: k.f("tks", src, 7)),
                     ("tks (64-byte text: the largest class-4 staging block)", lambda: k.f("tks", src, 63)),
                     ("tkn (a number)", lambda: k.f("tkn", 3.5)),
                     ("tkb (a bool)", lambda: k.f("tkb", 1)),
                     ("tkz (nil)", lambda: k.f("tkz"))):
        u0 = used(k, 4)
        leaves = []
        for _ in range(1000):
            leaves.append(mk())
        # the leaf is a string block of its own (a leaf past 32 bytes lands in class 4 too), freed here: what is left is the staging blocks
        for l in leaves:
            assert k.f("free_block_off", l) == 1
        u1 = used(k, 4)
        kd.check(f"K1 {name}: 1,000 calls (leaves freed) leave class 4 unchanged", u1 == u0, f"class-4 used {u0} -> {u1} (delta {u1 - u0})")
    # the leaf holds the key bytes the staging block held, after the staging block is freed
    leaf = k.f("tks", src, 4)
    got = ctypes.string_at(k.base() + k.f("string_bytes_off", leaf), 5)
    kd.check("K1 tks: the leaf keeps [1]+bytes after the staging block is freed", got == b"\x01DCBA", repr(got))
    kd.check("K1 tks: the leaf's length is len+1", k.f("string_length", leaf) == 5, str(k.f("string_length", leaf)))
    kd.check("K1 tkn: fkn reads the number back from the leaf", k.f("fkn", k.f("tkn", 2.25)) == 2.25)
    return kd.ok_all


# ---------------------------------------------------------------------------------------------------- K2
class Shapes:
    def __init__(s, k):
        s.k = k

    def box(s, meta, cmp, idx):                          # scmp_mk: a fresh 16-B block, written whole
        b = s.k.f("alloc_block", 2); assert b > 0
        s.k.st(b, SCMP); s.k.st(b + 4, meta); s.k.st(b + 8, cmp); s.k.st(b + 12, idx)
        return b

    def node(s, l, r, key):                              # sx_node: a fresh 20-B block in the 32-B class
        n = s.k.f("alloc_block", 3); assert n > 0
        s.k.st(n, SIDX); s.k.st(n + 4, l); s.k.st(n + 8, r); s.k.st(n + 12, key)
        s.k.st(n + 16, (s.size(l) + s.size(r) + 1))
        return n

    def size(s, n):
        return s.k.ld(n + 16) if n else 0

    def root(s, n, off=0, meta=0):                       # a map root with `n` entries and the box in its metadata slot
        r = s.k.mkmap(n, off)
        s.k.st(r + 524, meta)
        return r

    def setmeta(s, root, boxb):
        s.k.st(root + 524, boxb)


def stats(k, old, new, keep=0):
    return k.stats(old, new, keep)


def c_k2(path):
    W = kd.W(path); k = W.k; S = Shapes(k)
    # ---- the plan's probe shape: m = {1 2} sorted, m2 = (assoc m 3 :c): the index [1 2] -> [1 2 3] with the left rotation
    k1, k2_, k3 = k.box(1), k.box(2), k.box(3)
    n2 = S.node(0, 0, k2_)
    n1 = S.node(0, n2, k1)                               # old index: 1 with right child 2
    n1b = S.node(0, 0, k1)                               # new index after (assoc m 3): rotate left -> 2 over (1, 3)
    n3 = S.node(0, 0, k3)
    n2b = S.node(n1b, n3, k2_)
    R1 = S.root(2); R2 = k.f("hm_assoc_off", R1, k.box(3), k.box(33)); k.st(R2 + 524, 0)
    B1 = S.box(0, 0, n1); B2 = S.box(0, 0, n2b)
    S.setmeta(R1, B1); S.setmeta(R2, B2)
    # the same write on a HASH map (no box): 2 released (root + its hamt node) -- the baseline the box adds to
    H1 = S.root(2); H2 = k.f("hm_assoc_off", H1, k.box(3), k.box(33))
    nh, rh = stats(k, H1, H2)
    kd.check("K2 baseline: the hash map's write releases root + node", rh[0] == 2 and rh[3] == 0, f"{rh}")
    n, r = stats(k, R1, R2)
    kd.check("K2 scan: the inconclusive word reads 0 over a sorted root's box + index (needs K2)", r[3] == 0, f"receipt {r}")
    kd.check("K2 diff: released = root + hamt node + old box + the 2 old index nodes (5) (needs K2)", r[0] == 5 and r[2] == 5, f"receipt {r}")
    # ---- a value-replacing write carries the box unchanged: same box, same index -> nothing of the box is released
    R3 = k.f("hm_assoc_off", R2, k.box(3), k.box(34)); S.setmeta(R3, B2)
    n, r = stats(k, R2, R3)
    kd.check("K2 shared box: a write that carries the box releases root + node only (2) (needs K2 for the 0 inconclusive)", r[0] == 2 and r[3] == 0, f"receipt {r}")
    # ---- a path-copied index shares its untouched subtrees: only the replaced path is released
    k4 = k.box(4)
    n4 = S.node(0, 0, k4)
    n2c = S.node(n1b, S.node(0, n4, k3), k2_)            # (assoc m 4): 2 over (1 [shared], 3->4 path copy)
    # old index = B2's [n2b: 2 (n1b, n3)]; new = n2c shares n1b, replaces n3 and n2b
    # (the old side is R3, which carries B2: R2 was retired above, and a block retired twice is refused by its QUEUED mark)
    R4 = k.f("hm_assoc_off", R3, k.box(4), k.box(44)); B4 = S.box(0, 0, n2c); S.setmeta(R4, B4)
    n, r = stats(k, R3, R4)
    kd.check("K2 sharing: root + node + old box + n2b + n3 released (5); the shared n1b stays (needs K2)", r[0] == 5 and r[3] == 0, f"receipt {r}")
    kd.check("K2 sharing: n1b (shared, same position) is not freed", not W.freed(n1b))
    # ---- a MOVED subtree: the old tree X(l=P, r=Q); the new one X'(l=Q, r=P) holds both at the other position. Mode 2 frees at once
    #      where a node is not a candidate; the index diff makes a mode-2 node a candidate while the new tree is non-empty
    kP, kQ = k.box(10), k.box(11)
    P = S.node(0, 0, kP); Q = S.node(0, 0, kQ)
    X = S.node(P, Q, k.box(12)); X2 = S.node(Q, P, k.box(12))
    RA = S.root(1); RB = k.f("hm_assoc_off", RA, k.box(1), k.box(2))
    S.setmeta(RA, S.box(0, 0, X)); S.setmeta(RB, S.box(0, 0, X2))
    sb = k.f("alloc_block", 3)
    k.f("retire_free_stats", RA, RB, sb)
    kd.check("K2 moved subtrees (mode 2): P and Q, held by the new index at the other position, stay allocated (needs K2)",
             not W.freed(P) and not W.freed(Q) and W.freed(X), f"P freed={W.freed(P)} Q freed={W.freed(Q)} X freed={W.freed(X)}")
    # ---- a closure that captured nothing is a leaf comparator; one with a capture is not (the scan gives up on any fn-valued child)
    clo0 = k.f("alloc_block", 3); k.st(clo0, TK_CLO); k.st(clo0 + 16, 0); k.st(clo0 + 20, 7)
    clo1 = k.f("alloc_block", 3); k.st(clo1, TK_CLO); k.st(clo1 + 16, 1); k.st(clo1 + 20, 7); k.st(clo1 + 24, 5)
    for nm, c, want in (("capture-free closure comparator", clo0, 0), ("closure comparator with a capture", clo1, 1)):
        RC = S.root(1); RD = k.f("hm_assoc_off", RC, k.box(1), k.box(2))
        S.setmeta(RC, S.box(0, c, 0)); S.setmeta(RD, S.box(0, c, 0))
        n, r = stats(k, RC, RD)
        kd.check(f"K2 comparator: a {nm} reads inconclusive {want}", r[3] == want, f"receipt {r}")
    # ---- a block that is no 'sidx' under a box: unreadable -> inconclusive, nothing released (leak over UAF)
    junk = k.f("alloc_block", 3); k.st(junk, 0x12345678)
    RE = S.root(1); RF = k.f("hm_assoc_off", RE, k.box(1), k.box(2))
    S.setmeta(RE, S.box(0, 0, junk)); S.setmeta(RF, S.box(0, 0, junk))
    n, r = stats(k, RE, RF)
    kd.check("K2 scan: an index slot that is no 'sidx' makes the scan inconclusive", r[3] == 1 and r[0] == 0, f"receipt {r}")
    return kd.ok_all


def c_k2ledger(path):
    """the hold ledger counts the box and the index nodes: a second atom holding the same sorted value keeps them through the first
    atom's swap + sweeps (needs K2: without it the ledger has no entry for them and the sweep frees them under the second holder).
    A block's count is its counted parent edges (a hold descends on 0 -> 1 only): the root carries the two holders, the box, the
    index root and the leaf are each reached once, by their parent."""
    w = kd.W(path); k = w.k; S = Shapes(k)
    k1, k2_ = k.box(1), k.box(2)
    n2 = S.node(0, 0, k2_); n1 = S.node(0, n2, k1)
    base = S.root(2); bx = S.box(0, 0, n1); S.setmeta(base, bx)
    ha = w.mkholder(); hb = w.mkholder()
    w.begin(ha | 1, 0, base); w.begin(hb | 1, 0, base)                    # two atoms from one base value
    for nm, blk in (("the box", bx), ("the index root", n1), ("the index leaf", n2)):
        kd.check(f"K2 ledger: {nm} is counted (count 1 -- its one parent edge) (needs K2)", w.count(blk) == 1, f"count {w.count(blk)}")
    # atom A swaps to a new sorted value whose index shares nothing with the base's
    nxt = k.f("hm_assoc_off", base, k.box(9), k.box(99)); S.setmeta(nxt, S.box(0, 0, S.node(0, 0, k1)))
    e = k.f("retire_begin_read")
    w.begin(ha | 1, base, nxt); k.f("retire_epoch_inc"); w.end(base)
    k.f("retire_tree_diff_keep", base, nxt, 0)
    k.f("retire_end_read", e)
    for nm, blk in (("the box", bx), ("the index root", n1), ("the index leaf", n2)):
        kd.check(f"K2 ledger: after A's swap {nm} is still counted (B holds the base) (needs K2)", w.count(blk) == 1, f"count {w.count(blk)}")
    for _ in range(6): k.f("retire_epoch_inc")
    for _ in range(4): k.f("retire_sweep")
    kd.check("K2 ledger: B's box and index survive A's retire and the sweeps (needs K2)", not (w.freed(bx) or w.freed(n1) or w.freed(n2)),
             f"box freed={w.freed(bx)} root freed={w.freed(n1)} leaf freed={w.freed(n2)}")
    # B swaps away too: nobody holds them any more and the sweep frees them
    nxt2 = k.f("hm_assoc_off", base, k.box(8), k.box(88)); S.setmeta(nxt2, S.box(0, 0, S.node(0, 0, k1)))
    e = k.f("retire_begin_read")
    w.begin(hb | 1, base, nxt2); k.f("retire_epoch_inc"); w.end(base)
    k.f("retire_tree_diff_keep", base, nxt2, 0)
    k.f("retire_end_read", e)
    for _ in range(8): k.f("retire_epoch_inc")
    for _ in range(4): k.f("retire_sweep")
    kd.check("K2 ledger: once the last holder lets go, the sweep frees the box and the index (needs K2)", w.freed(bx) and w.freed(n1) and w.freed(n2),
             f"box freed={w.freed(bx)} root freed={w.freed(n1)} leaf freed={w.freed(n2)}")
    return kd.ok_all


CHECKS = {"k1": c_k1, "k2": c_k2, "k2ledger": c_k2ledger}

if __name__ == "__main__":
    args = sys.argv[1:]
    path = args[0]
    names = args[1:] or ["k1", "k2", "k2ledger"]
    for nm in names:
        print("==", nm, os.path.basename(path), flush=True)
        CHECKS[nm](path)
    print("RESULT", "ALL PASS" if kd.ok_all else "SOME FAIL")
    sys.exit(0 if kd.ok_all else 1)
