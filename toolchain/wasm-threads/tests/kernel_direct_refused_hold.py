#!/usr/bin/env python3
"""Act 5 BUILD 3b kernel-direct: THE REFUSED HOLD (tooling, not product code).

The K0 custody lane's named defect (claude/mm-p2-k0-custody a9eee5baf, STATUS 2026-10-30 08:27 PM ET, point 5): tally.vs
`tally_hold` answered 1 when `tl_hold_one_d` REFUSED the hold (the block is free, or claimed by a flush), and four callers
recorded the refused value and dropped it later -- tally_keep_set (a loop's carry slot), tl_keep_in (a scope's keep
slot, reached by tally_scope_keep and by tally_scope_close's keep into the parent), tally_scope_close (its hand hold) and
tally_side_put (a side row). Each later drop landed on whatever block then sat at that address: the free of an unrelated
LIVE block. The fix (tally.vs): the refusal is answered (tally_hold 0) and recorded by no caller.

python `wasmtime` over ONE kernel instance and its shared memory. A dangling value is made the way a program makes one:
a box held, dropped and flushed until the allocator calls it free. A block allocated next in its class takes the same
address (checked, never assumed); the test holds it as an unrelated live holder would, then runs the caller's later drop.

  h0  the producer: tally_hold of a freed block answers 0 and counts one refusal (stats `unheld` +1); its count reads -1
  h1  tally_keep_set: a carry slot given a freed v, then the block re-allocated at v and held; the slot's replacement
      leaves that block held (count >= 1, not free after the flush)
  h2  tl_keep_in (tally_scope_keep): a scope keeps a freed v; the block re-allocated at v and held; the scope's toss
      leaves it held
  h3  tally_scope_close: a child scope closed with a freed v under a materialized parent; the block re-allocated at v and
      held; the parent's toss leaves it held; the close counted two refusals (its hold and the parent's keep) and no
      drop of a hold never taken (stats `unheld` +2, not +3)
  h4  tally_side_put: a side row given a freed v answers 0 and records nothing (tally_side_get 0); the block re-allocated
      at v and held; the row's replacement leaves it held

usage: kernel_direct_refused_hold.py [<kernel.wasm>] [--only h0,h2,...]
Prints PASS/FAIL per check and `KERNEL-REFUSED-HOLD: n/m PASS`; exit 0 only when every check passes."""
import ctypes, os, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):   # wasmtime-py 45.0.0 wraps a SharedMemory pointer twice (vs/term/hosts/wasmtime/vs-mesh)
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

HERE = os.path.dirname(os.path.abspath(__file__))
KDIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "src", "vs", "kernel", "wasm"))
STATS = ["holds", "drops", "zeros", "taken", "freed", "ovf", "unheld", "lostfree", "unknown", "published",
         "forgot", "flushes", "entries", "queued"]

class K:
    """one kernel instance over a fresh shared memory (a fresh world per check: no check's blocks reach another's)"""
    def __init__(self, kpath):
        c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
        self.eng = w.Engine(c); self.mod = w.Module.from_file(self.eng, kpath)
        self.mem = w.SharedMemory(self.eng, w.MemoryType(w.Limits(2048, 32768), shared=True))
        self.store = w.Store(self.eng)
        L = w.Linker(self.eng); L.define(self.store, "env", "memory", self.mem)
        self.ex = L.instantiate(self.store, self.mod).exports(self.store)
        self.base = ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
        for i in range(32): ctypes.c_uint8.from_address(self.base + 592 + i).value = os.urandom(1)[0]   # the slab's salt
        self.f("alloc_set_current_thread_id", 1)
        self.f("tally_stats_arm", 1)   # 1BRC Unit 1 T1 item 7: the observation-only counters armed before any stats read
    def f(self, n, *a): return self.ex[n](self.store, *a)
    def ld(self, off): return ctypes.c_int32.from_address(self.base + off).value
    def box(self, v, cls=3):
        b = self.f("alloc_block", cls); assert b > 0, b
        self.f("eve_int32_cid", b); ctypes.c_int32.from_address(self.base + b + 16).value = v
        return b
    def is_free(self, b): return self.f("alloc_kstat_block_free", b) == 1
    def flush(self, rounds=4):
        """the flush with no reader pinned: two epochs past everything queued, then the flush (as kernel_direct_tally.py
        TD.quiesce), a few rounds so the children it queues are freed too"""
        for _ in range(rounds):
            if self.f("retire_min_safe_epoch") == self.f("retire_epoch_current"):
                self.f("retire_epoch_inc"); self.f("retire_epoch_inc")
            self.f("tally_flush")
    def stats(self):
        out = self.f("alloc_block", 4)
        self.f("tally_stats", out)
        d = {n: self.ld(out + 4 * i) for i, n in enumerate(STATS)}
        self.f("free_block_off", out)
        return d
    def dangling(self, v=7):
        """a freed box: held (published, count 1), dropped (parked, queued), flushed until the allocator calls it free.
        Made with no scope open (an open scope's log would keep it to the toss); a scope a check needs is opened after,
        materialized by a class-4 box made before, so no class-3 allocation comes between the free and the reuse"""
        b = self.box(v)
        self.f("tally_hold", b); self.f("tally_drop", b)
        for _ in range(8):
            if self.is_free(b): break
            self.flush(1)
        assert self.is_free(b), "the box was not freed by the flush: the rig cannot make a dangling value"
        return b
    def reuse(self, b, v=4242):
        """a box allocated at b's address (the class's next free slot) and held by an unrelated holder; None when the
        allocator hands out another address (the check then reads no reuse, not a pass)"""
        x = self.box(v)
        if x != b: return None
        self.f("tally_hold", x)
        return x

results = []
def check(name, cond, detail=""):
    results.append(bool(cond))
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)

def live(k, x):
    c = k.f("tally_count", x)
    return (not k.is_free(x)) and c >= 1, c

def h0(kp):
    k = K(kp); b = k.dangling()
    u0 = k.stats()["unheld"]
    r = k.f("tally_hold", b)
    u1 = k.stats()["unheld"]
    check("h0 the producer: tally_hold of a freed block answers 0, one refusal counted, nothing counted",
          r == 0 and u1 - u0 == 1 and k.f("tally_count", b) == -1 and k.is_free(b),
          "answer %d, unheld +%d, count %d, free %s" % (r, u1 - u0, k.f("tally_count", b), k.is_free(b)))

def h1(kp):
    k = K(kp)
    keep0 = k.box(1, 4); b = k.dangling()
    s = k.f("tally_scope_open")
    k.f("tally_keep_set", s, 1, keep0)                              # the carry scope materialized by its first keep
    k.f("tally_keep_set", s, 0, b)                                  # the carry slot given the dangling value
    x = k.reuse(b)
    if x is None: check("h1 tally_keep_set: a refused carry value is not recorded", False, "no reuse at %d" % b); return
    k.f("tally_keep_set", s, 0, 0)                                  # the slot's replacement: drops what it recorded
    k.flush()
    ok, c = live(k, x)
    k.f("tally_scope_toss", s); k.flush()
    ok2, c2 = live(k, x)
    check("h1 tally_keep_set: a refused carry value is not recorded (the block later at its address stays held)",
          ok and ok2, "after the replacement: count %d free %s; after the toss: count %d free %s"
          % (c, k.is_free(x), c2, k.is_free(x)))

def h2(kp):
    k = K(kp)
    keep0 = k.box(1, 4); b = k.dangling()
    s = k.f("tally_scope_open")
    k.f("tally_scope_keep", keep0)                                  # the scope materialized by its first keep
    k.f("tally_scope_keep", b)                                      # tl_keep_in given the dangling value
    x = k.reuse(b)
    if x is None: check("h2 tl_keep_in: a refused keep is not recorded", False, "no reuse at %d" % b); return
    k.f("tally_scope_toss", s); k.flush()
    ok, c = live(k, x)
    check("h2 tl_keep_in (tally_scope_keep): a refused keep is not recorded (the scope's toss leaves the block held)",
          ok, "after the toss: count %d free %s" % (c, k.is_free(x)))

def h3(kp):
    k = K(kp)
    keep0 = k.box(1, 4); b = k.dangling()
    p = k.f("tally_scope_open")
    k.f("tally_scope_keep", keep0)                                  # the parent materialized
    c_ = k.f("tally_scope_open")
    u0 = k.stats()["unheld"]
    r = k.f("tally_scope_close", c_, b)                             # the child closed with the dangling value
    u1 = k.stats()["unheld"]
    x = k.reuse(b)
    if x is None: check("h3 tally_scope_close: a refused value is not recorded", False, "no reuse at %d" % b); return
    k.f("tally_scope_toss", p); k.flush()
    ok, c = live(k, x)
    check("h3 tally_scope_close: refused twice (its hold, the parent's keep), no drop of a hold never taken, nothing "
          "recorded (the parent's toss leaves the block held)",
          ok and r == b and u1 - u0 == 2, "answer %s, unheld +%d, after the parent's toss: count %d free %s"
          % (r == b, u1 - u0, c, k.is_free(x)))

def h4(kp):
    k = K(kp)
    y = k.box(1); k.f("tally_hold", y)                              # the row's owner: a live, counted block
    b = k.dangling()
    r = k.f("tally_side_put", y, b)
    g = k.f("tally_side_get", y)
    x = k.reuse(b)
    if x is None: check("h4 tally_side_put: a refused value is no row", False, "no reuse at %d" % b); return
    z = k.box(2)
    k.f("tally_side_put", y, z)                                     # the row's replacement: drops what it recorded
    k.flush()
    ok, c = live(k, x)
    check("h4 tally_side_put: a refused value answers 0 and is no row (the row's replacement leaves the block held)",
          r == 0 and g == 0 and ok, "answer %d, row %d, after the replacement: count %d free %s"
          % (r, g, c, k.is_free(x)))

CHECKS = {"h0": h0, "h1": h1, "h2": h2, "h3": h3, "h4": h4}

def main():
    a = sys.argv[1:]
    only = None
    if "--only" in a:
        i = a.index("--only"); only = a[i + 1].split(","); del a[i:i + 2]
    kp = a[0] if a else os.path.join(KDIR, "kernel.wasm")
    print("kernel %s" % kp, flush=True)
    for n, fn in CHECKS.items():
        if only and n not in only: continue
        try: fn(kp)
        except Exception as e:
            check(n + " (raised)", False, (str(e).strip().splitlines() or [repr(e)])[-1][:200])
    print("KERNEL-REFUSED-HOLD: %d/%d PASS" % (sum(results), len(results)), flush=True)
    sys.exit(0 if results and all(results) else 1)

if __name__ == "__main__":
    main()
