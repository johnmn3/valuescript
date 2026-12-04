#!/usr/bin/env python3
"""c-speed U2.0 K5 kernel-direct: THE SCRATCH BACKSTOPS (tooling, not product code).

Brief docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md §3 K5; PLAN.md §2.A "Backstops"
(vs/bench/runs-2026-11-05/cspeed/PLAN.md:85-183). A per-thread scratch run is claimed and marked exactly like an
mm_reserve window: every region recorded foreign (region_foreign_mark), the first region's base words 'FRGN' (+0, the
foreign magic, alloc.vs:165) and 'PSCR' (+8), the run count at +4. No scratch address may become a value word, so a
scratch address that reaches a counted store must TRAP, not be "held nothing":

  b1  tally_hold  (U1_DERIVE clear: tl_hold_d,    tally.vs d = 0 arm, :1353-1360)   on an address in the marked run
  b2  tally_hold  (U1_DERIVE set:   tl_hold_d_u0, tally.vs d = 0 arm, :1319-1327)   same address, U1_OFF mask 16
  b3  tally_permanent (tally.vs:1587)                                                same address
  b4  eve_region_bind (eve.vs:2379 -> closures.vs:445-447)                           same address
  b5  control: an unmarked foreign run (FRGN, no PSCR: an mm_reserve window) keeps answering 0 to tally_hold in both
      modes, to tally_permanent and eve_region_bind (the backstop reads FRGN + PSCR, never FRGN alone)
  b6  control, the bounds check: an address past the memory's size and an unaligned-base probe answer 0 and do not
      trap from the backstop's region-base read (a trap_code of MemoryOutOfBounds is a FAIL)
  b7  K2 (STATUS-CLOJURE-RUNTIME.md entry 5 B (4)): an address in the run's SECOND region — its base holds the -1
      tombstone, not 'FRGN' — traps in all four callers like b1-b4; the shipped backstop read only v's own region base and
      answered nothing there (eve.vs _pscr_backstop)
  b8  control for b7: a -1 base word that is not a PSCR run's interior keeps answering 0 — the second region of an
      FRGN-only window (no PSCR), a foreign region past a 2-region PSCR run's count, and a -1 in a region no run records
  globals_per_instance  each mesh instance reads its OWN ThreadUnsafe_THW_PSCR_* globals (thread_word.vs). NOT-YET
      while the kernel carries no such global or accessor (no thw_pscr* export, no THW_PSCR name in the binary).

No PSCR mark word exists in the kernel today (grep PSCR vs/src/vs/kernel/wasm/*.vs: none), so the rig marks the run as
PLAN.md §2.A specifies: tombstone at every region base after the first, run count at +4, 'PSCR' at +8, 'FRGN' at +0
stored last, region_foreign_mark over the run. The U1_DERIVE mode is the U1_OFF mask word at slab offset 972
(header-map.vs:175; derive = bit 16, set = the pre-Unit-1 arm tl_hold_d_u0), written here before any call.

usage: kernel_direct_pscr_backstop.py [<kernel.wasm>] [--only b1,b3,b7,globals_per_instance]
Prints PASS/FAIL/NOT-YET per check and `KERNEL-PSCR-BACKSTOP: n/m PASS (k NOT-YET)`; exit 0 only when all pass."""
import ctypes, os, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):   # wasmtime-py 45.0.0 wraps a SharedMemory pointer twice (vs/term/hosts/wasmtime/vs-mesh)
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

HERE = os.path.dirname(os.path.abspath(__file__))
KDIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "src", "vs", "kernel", "wasm"))
FRGN, PSCR, U1_OFF, DERIVE = 1313296966, 0x52435350, 972, 16   # 'FRGN' LE; 'PSCR' LE (bytes P S C R)
REGION, WASM_PAGE = 1 << 20, 1 << 16

class K:
    """one kernel instance over a fresh shared memory"""
    def __init__(self, kpath):
        c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
        self.eng = w.Engine(c); self.mod = w.Module.from_file(self.eng, kpath); self.kpath = kpath
        self.mem = w.SharedMemory(self.eng, w.MemoryType(w.Limits(2048, 32768), shared=True))
        self.store = w.Store(self.eng)
        self.L = w.Linker(self.eng); self.L.define(self.store, "env", "memory", self.mem)
        self.ex = self.L.instantiate(self.store, self.mod).exports(self.store)
        self.base = ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
        for i in range(32): ctypes.c_uint8.from_address(self.base + 592 + i).value = os.urandom(1)[0]   # the slab's salt
        self.f("alloc_set_current_thread_id", 1)
    def f(self, n, *a): return self.ex[n](self.store, *a)
    def ld(self, off): return ctypes.c_uint32.from_address(self.base + off).value
    def st(self, off, v): ctypes.c_uint32.from_address(self.base + off).value = v & 0xffffffff
    def mode(self, derive_set):
        self.st(U1_OFF, DERIVE if derive_set else 0)
    def run(self, k=2, pscr=True):
        """a foreign run of k regions marked as PLAN.md §2.A: tombstones, count, 'PSCR', 'FRGN' last; the first region's
        base, an address 64 KiB into it (where tables start)"""
        b = self.f("claim_regions", k); assert b > 0, b
        for i in range(1, k): self.st(b + i * REGION, 0xFFFFFFFF)   # a non-page tombstone at every later region base
        self.st(b + 4, k)
        if pscr: self.st(b + 8, PSCR)
        assert self.f("region_foreign_mark", b, k) == 1, "region_foreign_mark refused the run"
        self.st(b, FRGN)                                             # 'FRGN' stored last
        return b, b + 65536 + 64

results, notyet = [], []
def check(name, cond, detail=""):
    results.append(bool(cond))
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)

def call(k, fn, *a):
    """('trap', code) | ('ret', value) | ('err', text)"""
    try: return ("ret", k.f(fn, *a))
    except w.Trap as e: return ("trap", str(e.trap_code))
    except Exception as e: return ("err", (str(e).strip().splitlines() or [repr(e)])[0][:120])

def premise(k, b, a):
    """the address is one the tally does not describe and the allocator walks as foreign, the premise of K5's red"""
    return (k.f("region_in_foreign_run", a) == 1 and k.f("tally_count", a) == -1 and k.ld(b) == FRGN
            and (k.ld(b + 8) == PSCR))

def is_backstop(r): return r[0] == "trap" and "OutOfBounds" not in r[1]

def one(name, label, fn, derive=None):
    k = K(KP); b, a = k.run()
    if derive is not None: k.mode(derive)
    ok = premise(k, b, a)
    r = call(k, fn, a)
    check("%s %s on a PSCR+FRGN run address traps" % (name, label), ok and is_backstop(r),
          "premise %s, got %s %s" % (ok, r[0], r[1]))

def b1(): one("b1", "tally_hold (U1_DERIVE clear, tl_hold_d)", "tally_hold", False)
def b2(): one("b2", "tally_hold (U1_DERIVE set, tl_hold_d_u0)", "tally_hold", True)
def b3(): one("b3", "tally_permanent", "tally_permanent")
def b4(): one("b4", "eve_region_bind", "eve_region_bind")

def b5():
    outs = []
    for d in (False, True):
        k = K(KP); b, a = k.run(pscr=False); k.mode(d)
        outs.append(("hold-d%d" % d, call(k, "tally_hold", a)))
        outs.append(("perm-d%d" % d, call(k, "tally_permanent", a)))
        outs.append(("bind-d%d" % d, call(k, "eve_region_bind", a)))
    check("b5 control: an FRGN-only run (no PSCR) keeps answering 0, never traps",
          all(r == ("ret", 0) for _, r in outs), " ".join("%s=%s" % (n, r[1]) for n, r in outs))

def b6():
    k = K(KP); b, a = k.run()
    past = 0x7FFFFFF0          # 16 B under the 2 GiB ceiling, far past the current size, 4-aligned
    outs = []
    for d in (False, True):
        k.mode(d)
        for fn in ("tally_hold", "tally_permanent", "eve_region_bind"):
            outs.append((fn + "-d%d" % d, call(k, fn, past)))
            outs.append((fn + "-d%d-odd" % d, call(k, fn, a + 1)))   # unaligned, inside the run
    bad = [(n, r) for n, r in outs if r[0] == "trap" and "OutOfBounds" in r[1]]
    check("b6 control: an address past the memory's size answers without a region-base out-of-bounds trap",
          not bad and all(r[0] != "err" for _, r in outs),
          "; ".join("%s=%s %s" % (n, r[0], r[1]) for n, r in outs if n.endswith("d0") or n.endswith("odd"))[:240])

def globals_per_instance():
    k = K(KP)
    exports = [e.name for e in k.mod.exports]
    acc = [n for n in exports if n.startswith("thw_pscr")]
    with open(KP, "rb") as fh: blob = fh.read()
    named = blob.count(b"THW_PSCR")
    if not acc and not named:
        notyet.append("globals_per_instance")
        print("NOT-YET globals_per_instance  [no thw_pscr* export, %d 'THW_PSCR' names in %s; thread_word.vs appends no "
              "ThreadUnsafe_THW_PSCR_* global yet]" % (named, os.path.basename(KP)), flush=True)
        return
    # the globals exist: two instances of the kernel over ONE shared memory; a write through one instance's accessor
    # must not be read through the other's, and each reads its own start value
    getters = [n for n in acc if not n.endswith("_set")]
    if not getters:
        check("globals_per_instance (raised)", False, "accessor exports %s carry no getter" % acc); return
    g = getters[0]; s = g + "_set"
    ex2 = k.L.instantiate(k.store, k.mod).exports(k.store)
    a0, b0 = k.f(g), ex2[g](k.store)
    if s in k.ex:
        k.f(s, 12345)
        a1, b1_ = k.f(g), ex2[g](k.store)
    else: a1, b1_ = a0, b0
    check("globals_per_instance each mesh instance reads its own ThreadUnsafe_THW_PSCR_* globals",
          a0 == b0 and b1_ == b0 and (s not in k.ex or a1 == 12345),
          "%s start %s/%s, after a write via instance 1: %s/%s" % (g, a0, b0, a1, b1_))

def premise2(k, b, a):
    """a second-region address of the marked run: recorded foreign, undescribed by the tally, its own base the tombstone"""
    return (k.f("region_in_foreign_run", a) == 1 and k.f("tally_count", a) == -1 and k.ld(b + REGION) == 0xFFFFFFFF
            and k.ld(b) == FRGN and k.ld(b + 8) == PSCR)

def b7():
    outs = []
    for label, fn, derive in (("tally_hold/tl_hold_d", "tally_hold", False), ("tally_hold/tl_hold_d_u0", "tally_hold", True),
                              ("tally_permanent", "tally_permanent", None), ("eve_region_bind", "eve_region_bind", None)):
        k = K(KP); b, _ = k.run(k=2)
        if derive is not None: k.mode(derive)
        a = b + REGION + 64                                          # 64 B into the run's second region
        ok = premise2(k, b, a)
        outs.append((label, ok, call(k, fn, a)))
    check("b7 a PSCR+FRGN run address in the run's SECOND region (tombstoned base) traps in every caller",
          all(ok and is_backstop(r) for _, ok, r in outs),
          "; ".join("%s premise %s got %s %s" % (l, ok, r[0], r[1]) for l, ok, r in outs))

def b8():
    outs = []
    # (i) the second region of an FRGN-only window (no PSCR), tombstoned like a run
    k = K(KP); b, _ = k.run(k=2, pscr=False)
    outs.append(("frgn-only-region1", call(k, "tally_hold", b + REGION + 64)))
    # (ii) a tombstoned foreign region right past a PSCR run's count: three regions claimed and recorded foreign as one
    # run, tombstones at both later bases, but the run header counts 2 — the walk back from the third region's -1 reaches
    # the run's 'FRGN'+'PSCR' base, whose count ends before the address (region_foreign_mark claims the list region on its
    # first call, so a separate claim is never adjacent to the run: the run itself must carry the extra region)
    k = K(KP); b = k.f("claim_regions", 3); assert b > 0, b
    for i in (1, 2): k.st(b + i * REGION, 0xFFFFFFFF)
    k.st(b + 4, 2); k.st(b + 8, PSCR)
    assert k.f("region_foreign_mark", b, 3) == 1, "region_foreign_mark refused the run"
    k.st(b, FRGN)
    outs.append(("past-run-count", call(k, "tally_hold", b + 2 * REGION + 64)))
    # (iii) a -1 base in a region nothing records foreign
    k = K(KP); d = k.f("claim_regions", 1); assert d > 0
    k.st(d, 0xFFFFFFFF)
    outs.append(("unrecorded", call(k, "tally_hold", d + 64)))
    check("b8 control: a -1 base word outside a PSCR run's interior keeps answering 0, never traps",
          all(r == ("ret", 0) for _, r in outs), " ".join("%s=%s %s" % (n, r[0], r[1]) for n, r in outs))

CHECKS = {"b1": b1, "b2": b2, "b3": b3, "b4": b4, "b5": b5, "b6": b6, "b7": b7, "b8": b8,
          "globals_per_instance": globals_per_instance}

def main():
    global KP
    a = sys.argv[1:]
    only = None
    if "--only" in a:
        i = a.index("--only"); only = a[i + 1].split(","); del a[i:i + 2]
    KP = a[0] if a else os.path.join(KDIR, "kernel.wasm")
    print("kernel %s" % KP, flush=True)
    for n, fn in CHECKS.items():
        if only and n not in only: continue
        try: fn()
        except Exception as e:
            check(n + " (raised)", False, (str(e).strip().splitlines() or [repr(e)])[-1][:200])
    print("KERNEL-PSCR-BACKSTOP: %d/%d PASS (%d NOT-YET)" % (sum(results), len(results) + len(notyet), len(notyet)), flush=True)
    sys.exit(0 if results and all(results) and not notyet else 1)

if __name__ == "__main__":
    main()
