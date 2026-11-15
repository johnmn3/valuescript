#!/usr/bin/env python3
"""The by-name box cache under the unit-end reclaim (memory-leak-hunt 2026-10-20), port-direct (tooling, not product code).

program_runtime.vs $bcache (header cell 65532) is a table of POINTERS: 4096 INT32 + 4096 FLOAT64 box pointers, the two BOOL
boxes, and the anchors of $bdm (the direct-mapped memo of INT32 boxes past 4096), $fnval and $kw_intern. The unit scan's
keeper sweep (retire.vs rt_unit_scan) marks the table block itself outright and reads nothing through it. A box the cache
mints inside a unit is that unit's birth; if nothing else reaches it, the scan emits it, the sweep frees it, and the cache
keeps answering it — a freed block handed to every later caller of that value.

  The cache's contract under the unit reclaim is WEAK (retire.vs rt_unit_scan, THE BOX CACHE IS WEAK): a box the scan
  releases leaves its slot, and the next crossing of that value mints afresh. So after a unit that minted a small
  INT32 box, a $bdm box and a BOOL box ended, the epoch advanced, the list was swept and the allocator churned:
  b1  the small INT32 box the cache answers for 3007 is an intact INT32 3007 box
  b2  the $bdm box it answers for 123457 is an intact INT32 123457 box
  b3  the BOOL box it answers for true is an intact BOOL true block
  b4  none of the three is a block the allocator handed out during the churn (the cache never answers a released
      block that someone else now owns)

usage: kernel_direct_boxcache_unit.py <kernel.wasm> <runtime.wasm> <program-runtime.wasm>
Prints `BOXCACHE-UNIT: n/m PASS`; exit 0 only when every check passes."""
import ctypes, os, sys
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import kernel_direct_pin_retire_threads as H

results = []
def check(name, cond, detail=""):
    results.append(bool(cond))
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)

def main():
    k, r, p = sys.argv[1:4]
    W = H.World(k, r, p, 1); t = W.t[0]
    b0 = t.K["alloc_block"](3); t.K["eve_int32_cid"](b0); int32_cid = W.bytes_at(b0, 16); t.K["free_block_off"](b0)
    box = t.P["leg:runtime.box-i32"]
    t.pr("rt-hold-reset")()
    def settle():
        for _ in range(3): t.pr("rt-epoch-inc")()
        t.pr("rt-sweep")()
    def reclaimed(): return W.ld(t.pr("rt-kstat-unit-reclaimed")() + 16)
    def unit(fn):
        m = t.pr("rt-unit-begin")(); x = fn(); t.pr("rt-unit-end")(m); return x
    def intact(b, v): return W.bytes_at(b, 16) == int32_cid and W.ld(b + 16) == v

    r0 = reclaimed()
    bbool = t.P["leg:runtime.box-bool"]
    small = unit(lambda: box(3007))
    big = unit(lambda: box(123457))
    tru = unit(lambda: bbool(1))
    tru_cid = W.bytes_at(tru, 16)
    settle()
    print(f"INFO unit reclaimed +{reclaimed() - r0}; small box {small}, big box {big}, true box {tru}", flush=True)
    fresh = set()
    for _ in range(4000):
        b = t.K["alloc_block"](3); fresh.add(b)
        ctypes.memset(W.base + b, 0x5A, 32)
    s2, g2, t2 = box(3007), box(123457), bbool(1)
    check("b1 the small INT32 box the cache answers is an intact 3007", intact(s2, 3007), f"{s2} (was {small})")
    check("b2 the $bdm box the cache answers is an intact 123457", intact(g2, 123457), f"{g2} (was {big})")
    check("b3 the BOOL box the cache answers is an intact true", W.bytes_at(t2, 16) == tru_cid, f"{t2} (was {tru})")
    hit = [b for b in (s2, g2, t2) if b in fresh]
    check("b4 the cache answers no block the allocator handed out in the churn", not hit, f"reused {hit}")
    n = sum(results)
    print(f"BOXCACHE-UNIT: {n}/{len(results)} PASS")
    sys.exit(0 if n == len(results) else 1)

if __name__ == "__main__":
    main()
