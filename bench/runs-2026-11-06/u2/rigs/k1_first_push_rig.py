#!/usr/bin/env python3
"""K1 FIRST-PUSH RIG (c-speed U2.0 product 4-K1, 2026-11-06). Which tally_store arm a fresh builder's first push takes,
with and without an open scope log, read off the REAL kernel (kernel.wasm tally.vs) and the bake-cut program runtime
(program_runtime.vs accnew / accpush), driven through their exports as the kernel-direct rigs do
(vs/wasm-threads/tests/kernel_direct_tally.py: World / Thread from kernel_direct_pin_retire_threads.py). Tooling, not
product code (tooling is Python).

The arms (tally.vs tally_store, 1553-1586):
  U4  c uncounted, NOT logged: new held once and RULEHELD set on new; c stays uncounted (never given back)
  K6  c uncounted, LOGGED: c published under the log (its edges walked: tl_edges 'vec ' arm reads the FILL slots,
      retire.vs rt_form_n) then `new` held again -> a block the publish already counted is counted twice
  CNT c counted: new held once
acc_append (program_runtime.vs 17153-17161) writes slot n and fill n+1 BEFORE tally_store d 0 x, so under K6 the
publish's walk already holds x. The rig measures tally_count(x) right after the push and after the scope closes.

usage: k1_first_push_rig.py [--kernel K] [--pr P]   One RESULT line per case, then K1-RIG: n/m PASS.
"""
import argparse, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
sys.path.insert(0, os.path.join(VS, "wasm-threads", "tests"))
import kernel_direct_pin_retire_threads as H

KDIR = os.path.join(VS, "src", "vs", "kernel", "wasm")
RESULTS = []


def result(name, ok, detail):
    RESULTS.append((name, ok))
    print("RESULT %-34s %s  %s" % (name, "PASS" if ok else "FAIL", detail), flush=True)


class Rig:
    def __init__(self, args):
        self.W = H.World(args.kernel, os.path.join(KDIR, "runtime.wasm"), args.pr, 1)
        self.t = self.W.t[0]
        self.K, self.R = self.t.K, self.t.R
        self.K["tally_stats_arm"](1)

    def fresh(self, v): return self.R["runtime_box_i32"](v)          # a fresh INT32 box: a tally block with a descriptor
    def accnew(self): return self.t.pr("rt-accnew")()
    def push(self, h, x): return self.t.pr("rt-accpush")(h, x)
    def data(self, h): return self.W.ld(h + 24)                          # acc_data: the handle's data block @+24
    def count(self, b): return self.K["tally_count"](b)                  # -1 uncounted · 0 parked · k holders
    def ruled(self, b): return self.K["tally_drop_ruled"](b)             # 1 iff RULEHELD stood on b (and drops it)
    def free(self, b): return self.K["alloc_kstat_block_free"](b) == 1

    def quiesce(self):
        """the flush with no reader pinned: two epochs past everything queued, then the flush, twice (the children a
        flush queues)"""
        K = self.K
        for _ in range(2):
            if K["retire_min_safe_epoch"]() == K["retire_epoch_current"]():
                K["retire_epoch_inc"](); K["retire_epoch_inc"]()
            K["tally_flush"]()


def case_no_log(G):
    """A: no scope open (DEPTH 0). The data block is unlogged; the first push takes U4: x held once, RULEHELD"""
    h = G.accnew(); d = G.data(h)
    x1, x2 = G.fresh(11), G.fresh(12)
    G.push(h, x1); c1 = G.count(x1); cd = G.count(d)
    G.push(h, x2); c2 = G.count(x2)
    r1, r2 = G.ruled(x1), G.ruled(x2)                                    # takes the flag and drops: the give-back pstore has
    G.quiesce()
    f1, f2 = G.free(x1), G.free(x2)
    ok = (c1 == 1 and c2 == 1 and cd == -1 and r1 == 1 and r2 == 1 and f1 and f2)
    result("A-no-log-first-push-U4", ok,
           "count(x1)=%d count(x2)=%d count(d)=%d ruleheld(x1)=%d ruleheld(x2)=%d freed-after-ruled-drop=%s/%s"
           % (c1, c2, cd, r1, r2, f1, f2))


def case_log_open(G):
    """B: a scope open (the elements minted before it). The data block is noted by its log; the first push takes K6 (publish + hold: x1 counted twice),
    the second the counted arm (x2 once). The close frees d, which gives one back: x1 keeps one count for ever"""
    x1, x2 = G.fresh(21), G.fresh(22)                                  # minted BEFORE the scope: no log's count on them
    s = G.K["tally_scope_open"]()
    h = G.accnew(); d = G.data(h)
    G.push(h, x1); c1 = G.count(x1); cd = G.count(d)
    G.push(h, x2); c2 = G.count(x2)
    r1 = G.ruled(x1)
    G.K["tally_scope_close"](s, 0)
    G.quiesce()
    a1, a2 = G.count(x1), G.count(x2)
    f1, f2, fd = G.free(x1), G.free(x2), G.free(d)
    # FIXED by U2.1's K1 (acc_append takes the store rule before the slot write, program_runtime.vs): the K6 publish walks
    # only the slots already present, so x1 is counted ONCE and freed with d at the close. Before the fix: count(x1)=2 at
    # the push and 1 for ever after the close (the measured red, u2/k1-coverage.md §3)
    ok = (c1 == 1 and c2 == 1 and cd == 1 and r1 == 0 and fd and f1 and f2)
    result("B-log-open-first-push-K6", ok,
           "scope=%d count(x1)=%d count(x2)=%d count(d)=%d ruleheld(x1)=%d | after close+flush: d-freed=%s x1 count=%d freed=%s x2 count=%d freed=%s"
           % (s, c1, c2, cd, r1, fd, a1, f1, a2, f2))


def case_log_open_held_first(G):
    """C: a scope open and the HANDLE held before the first push (brief 2.4's rule: the container counted by its holder
    before its first store): d is published by h's hold with fill 0, so the first push takes the counted arm (x once)"""
    x1 = G.fresh(31)                                                   # minted BEFORE the scope
    s = G.K["tally_scope_open"]()
    h = G.accnew(); d = G.data(h)
    G.K["tally_hold"](h)
    cd0 = G.count(d)
    G.push(h, x1); c1 = G.count(x1)
    G.K["tally_drop"](h)
    G.K["tally_scope_close"](s, 0)
    G.quiesce()
    a1, f1 = G.count(x1), G.free(x1)
    ok = (cd0 >= 1 and c1 == 1 and f1)
    result("C-held-before-first-push-CNT", ok,
           "count(d) before push=%d count(x1)=%d | after drop(h)+close+flush: x1 count=%d freed=%s" % (cd0, c1, a1, f1))


def case_log_open_growth(G):
    """D: a scope open, 11 pushes: the 11th lands in a fresh copy (cap 10 -> 20, acc_data_copy + acc_append), whose
    first push is K6 again: after the close x1 and x11 each keep one count for ever; x2..x10 are freed"""
    xs = [G.fresh(40 + i) for i in range(11)]                          # minted BEFORE the scope
    s = G.K["tally_scope_open"]()
    h = G.accnew()
    for x in xs: G.push(h, x)
    counts = [G.count(x) for x in xs]
    G.K["tally_scope_close"](s, 0)
    G.quiesce()
    after = [G.count(x) for x in xs]
    # right after the pushes the copy's K6 publish has walked the ten copied slots too (+1 each) while the old block,
    # freed only at the close, still holds them: x1 = d's edge + d's explicit + d''s edge = 3, x2..x10 = 2, x11 = 2;
    # after the close d and d' are freed (each gives its edges back once): x1 and x11 keep one count, x2..x10 are freed
    # FIXED by U2.1's K1: no element keeps a count after the close — all eleven are freed (before the fix x1 and x11
    # each kept one for ever: the first push of each fresh data block)
    ok = all(G.free(x) for x in xs)
    result("D-log-open-growth-K6-again", ok, "counts after push=%s | after close+flush=%s" % (counts, after))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--kernel", default=os.path.join(KDIR, "kernel.wasm"))
    ap.add_argument("--pr", default=os.path.join(VS, ".work", "bake-cut", "wat", "program-runtime.wasm"))
    args = ap.parse_args()
    G = Rig(args)
    for f in (case_no_log, case_log_open, case_log_open_held_first, case_log_open_growth):
        try:
            f(G)
        except Exception as e:                                           # a trap is a measured answer too
            result(f.__name__, False, "EXC %s: %s" % (type(e).__name__, e))
    n = sum(1 for _, ok in RESULTS if ok)
    print("K1-RIG: %d/%d PASS" % (n, len(RESULTS)), flush=True)
    return 0 if n == len(RESULTS) else 1


if __name__ == "__main__":
    sys.exit(main())
