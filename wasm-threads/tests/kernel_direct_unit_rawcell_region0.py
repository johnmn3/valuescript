#!/usr/bin/env python3
"""The unit-scan raw-cell keeper probe, region-0 form (F-L04-1's battery extension).

kernel_direct_unit_rawcell.py states the pattern at a raw address in the block
area (700000). Every raw-cell keeper the kernel actually has lives in region 0
— the slab header below 65536, whose cells header-map.vs registers one by one
(the vars registry root at 264 is the pattern's real instance). This twin puts
the keeper cell at 60000, an inert word inside the W7DBG ring's band (the
debugger is off in this world; nothing else reads or writes the word), and
otherwise runs the identical flow: a non-scalar block born inside a unit, kept
ONLY by that cell, must survive the unit's close, the epoch advances, a sweep,
and later allocation churn.

On the 2026-10-17 scan (roots-journal roots only) this block is emitted at the
unit's close and handed back out by the churn — the page-incoherence disease in
miniature. On the F-L04-1 scan (rt_unit_scan walks region-0 cells whose word
names a candidate, in addition to the journals) and on any non-emitting kernel
the block survives.

usage: kernel_direct_unit_rawcell_region0.py <kernel.wasm> <runtime.wasm> <program-runtime.wasm>
Prints `UNIT-RAWCELL-REGION0: PASS` and exits 0 only when the block survives.
"""
import ctypes, sys
HERE = __file__.rsplit("/", 1)[0]
sys.path.insert(0, HERE)
import kernel_direct_unit_reclaim as U


def main(k, r, p):
    R = U.Rig(k, r, p)
    W, t = R.W, R.t
    K = t.K
    try:
        K["unit_init"]()
    except KeyError:
        pass  # a pre-C17 kernel has no unit state to initialise
    m = R.begin()
    blk = K["alloc_block"](8)  # class 8: an 832 B collection-root-sized block
    assert blk > 65536, blk
    ctypes.c_int64.from_address(W.base + blk).value = 0x1122334455667788
    for i in range(8):
        ctypes.c_int32.from_address(W.base + blk + 64 + 4 * i).value = 0x5EED0000 + i
    cell = 60000  # a raw region-0 cell (inert W7DBG-ring word): the "registry cell"
    ctypes.c_int32.from_address(W.base + cell).value = blk
    R.end(m)
    R.settle()
    churn = [K["alloc_block"](8) for _ in range(400)]
    reused = blk in churn
    intact = (ctypes.c_int64.from_address(W.base + blk).value == 0x1122334455667788 and
              all(ctypes.c_int32.from_address(W.base + blk + 64 + 4 * i).value == 0x5EED0000 + i
                  for i in range(8)))
    ok = intact and not reused
    print(f"kept block {blk}: reused-by-churn: {reused}, bytes intact: {intact}")
    print("UNIT-RAWCELL-REGION0: " + ("PASS" if ok else "FAIL — freed under a live region-0 raw-cell reference"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:4]))
