#!/usr/bin/env python3
"""retire_write_port.py -- L17-retire, PORT-DIRECT (tooling, not product code; python `wasmtime` over kernel.wasm + runtime.wasm + the program-runtime module assembled from
program-runtime.wat, box_port.py's harness): what the three program-runtime rows this unit changed leave allocated per call. The program-level proof of the same rows is
`vs/test/vs/retire_write_leak_test.vs` (10 failures on the c26 builder 5d73e484); that file reaches a program only through a builder whose cut carries this module
(L09-G section 7), so THIS driver is the proof that runs over the committed source's own module.

 nilbox   `leg:runtime.box-nil` (the emitter's boxing of a nil literal, of a `when` / `if` with no else, of every statement-position nil): ONE NIL block per slab, under 8 B a
          call (it minted a fresh 32-B block a call: a statement `swap!` runs two nil-valued `when`s). The block is the NIL block (kernel eve_is_nil); a slot a stale slab image
          holds (a non-pointer, a misaligned word, a non-NIL block, an address past the slab) misses and is replaced; the kernel's own runtime_box_nil still mints.
 pin      `rt-epoch-pin` / `rt-epoch-unpin` (the protocol's pin in a cell of its own): past epoch 4,095 a pair at a NEW epoch each time leaves under 8 B (the public pair
          `rt-epoch-begin` / `rt-epoch-end` boxes the token through the direct-mapped memo: INFO prints its figure, ~32 B a new epoch); the cell holds the epoch; the ring
          counts the reader while pinned and not after; unpin answers 1; the public pair is unchanged (the token is the epoch, readable after the end).
 try      `rt-try1` / `rt-try2` / `rt-try3` over a fn object (`constantly 777`): the answers, under 8 B a call (no thunk closure). The program-exception arm needs the
          corpus's closures / bake rows (an ex-info), which this harness does not carry: it is read at program level.

usage: retire_write_port.py <kernel.wasm> <runtime.wasm> <program-runtime.wasm> [nilbox] [pin] [try]   (default: all)
(the program-runtime module: `wat2wasm --enable-threads --enable-exceptions --enable-multi-memory vs/src/vs/kernel/wasm/program-runtime.wat -o <out.wasm>`)"""
import ctypes, os, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern
kpath, rpath, ppath = sys.argv[1:4]
which = sys.argv[4:] or ["nilbox", "pin", "try"]
c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
eng = w.Engine(c); store = w.Store(eng)
mem = w.SharedMemory(eng, w.MemoryType(w.Limits(4096, 32768), shared=True))
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def ld(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0]
def st(o, v): ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0] = v
ok_all = True
def check(name, cond, detail=""):
    global ok_all
    print(("PASS " if cond else "FAIL ") + name + (("  [" + str(detail) + "]") if detail != "" else ""), flush=True)
    if not cond: ok_all = False

def inst(path, provided):
    m = w.Module.from_file(eng, path); a = []
    for im in m.imports:
        key = (im.module, im.name)
        if im.module == "env" and im.name == "memory": a.append(mem); continue
        if im.name in provided: a.append(provided[im.name]); continue
        if im.module == "bake" and im.name == "pr-str":           # the cast message's rendering of the offending value: the empty string is enough here
            a.append(w.Func(store, im.type, lambda *x: 0)); continue
        if im.module == "bake" and im.name in ("other", "empty"):    # literal-kind ids no value of this harness carries
            a.append(w.Func(store, im.type, lambda: -1)); continue
        if im.module == "closures" and im.name == "clo-is":      # no closure block exists in this harness: a map is the callee of the rt-try rows
            a.append(w.Func(store, im.type, lambda x: 0)); continue
        def mk(name):
            def f(*x): raise RuntimeError("stub reached: %s.%s" % name)
            return f
        a.append(w.Func(store, im.type, mk(key)))
    i = w.Instance(store, m, a)
    return {e.name: i.exports(store)[e.name] for e in m.exports}
K = inst(kpath, {})
for i in range(32): ctypes.cast(base() + 592 + i, ctypes.POINTER(ctypes.c_uint8))[0] = os.urandom(1)[0]
if "alloc_set_current_thread_id" in K: K["alloc_set_current_thread_id"](store, 1)
R = inst(rpath, K); prov = dict(K); prov.update(R); P = inst(ppath, prov)

def box(v):
    b = K["alloc_block"](store, 3); K["eve_int32_cid"](store, b); st(b + 16, v); return b
def alloc_bytes():
    """the slab's in-use bytes as core.vs rt-kstat-alloc-bytes reads it: classes 0-14 by live block count x block size, class 15 by its allocated bytes"""
    s = P["prog:vs.core/rt-kstat-classes"](store); a = P["prog:vs.core/rt-kstat-c15"](store)
    t = sum(ld(s + 4 * c) * K["class_to_block_size"](store, c) for c in range(15)) + ld(a + 8)
    P["prog:vs.core/rt-kstat-free"](store, s); P["prog:vs.core/rt-kstat-free"](store, a)
    return t

N = 4000
def per_call(fn):
    fn(); fn()                                      # warm: the first calls fill a cache slot and may open a page
    c0 = alloc_bytes()
    for _ in range(N): fn()
    return (alloc_bytes() - c0) / N
def payload(b): return ld(b + 16)

def classes():
    s = P["prog:vs.core/rt-kstat-classes"](store); t = [ld(s + 4 * c) for c in range(15)]; P["prog:vs.core/rt-kstat-free"](store, s); return t
per_call(lambda: None)      # prime alloc_bytes: its first reading carries a one-time figure of its own that no row below owns
def one_block(label, fn):
    seen = {fn() for _ in range(64)}
    check(f"{label}: ONE block for every answer", len(seen) == 1, f"{len(seen)} distinct blocks in 64 calls")
    return seen
def under8(label, fn):
    p = per_call(fn); check(f"{label}: leaves under 8 B a call", p < 8, f"{p:.1f} B a call"); return p

if "nilbox" in which:
    NIL = P["leg:runtime.box-nil"]
    first = NIL(store, 0)
    check("nilbox: leg:runtime.box-nil answers the NIL block", K["eve_is_nil"](store, first) == 1, f"block {first}")
    one_block("nilbox: leg:runtime.box-nil", lambda: NIL(store, 0))
    under8("nilbox: leg:runtime.box-nil", lambda: NIL(store, 0))
    kn = R["runtime_box_nil"](store, 0)
    check("nilbox: the kernel's own runtime_box_nil still answers a NIL block (the host-side boxer mints)", K["eve_is_nil"](store, kn) == 1, f"block {kn}")
    slot = ld(65532) + 32780
    live = NIL(store, 0); wrong = box(7)
    for what, bad in (("a non-pointer word", 12345), ("a misaligned word", live + 2), ("a non-NIL block", wrong), ("an address past the slab", 0x7FFFFFF0)):
        st(slot, bad)
        r = NIL(store, 0)
        check(f"nilbox: a stale slot ({what}) misses: the answer is a NIL block", K["eve_is_nil"](store, r) == 1, f"slot {bad} -> {r}")
        check(f"nilbox: ... and the slot is replaced by it", ld(slot) == r, f"slot {ld(slot)}")
    one_block("nilbox: after the replacements", lambda: NIL(store, 0))

if "pin" in which:
    while K["retire_epoch_current"](store) < 6000: K["retire_epoch_inc"](store)
    if "prog:vs.core/rt-epoch-pin" not in P:
        check("pin: the module exports rt-epoch-pin / rt-epoch-unpin", False, "absent: the protocol's pins ride the public pair")
        def old_pair():
            K["retire_epoch_inc"](store); x = P["prog:vs.core/rt-epoch-begin"](store); P["prog:vs.core/rt-epoch-end"](store, x)
        p = per_call(old_pair)
        check("pin: the public pair at a new epoch past 4,095 leaves under 8 B a call", p < 8, f"{p:.1f} B a call (the memo's new box)")
        which = [x for x in which if x != "pin"]
    else:
        PIN, UNPIN = P["prog:vs.core/rt-epoch-pin"], P["prog:vs.core/rt-epoch-unpin"]
        cur = K["retire_epoch_current"](store)
        e = PIN(store)
        check("pin: rt-epoch-pin answers a cell holding the epoch it pinned", payload(e) == cur, f"cell {payload(e)} epoch {cur}")
        check("pin: the ring counts the reader while pinned", K["retire_readers"](store, payload(e)) == 1, f"readers {K['retire_readers'](store, payload(e))}")
        tok = payload(e)
        r = UNPIN(store, e)
        check("pin: rt-epoch-unpin answers 1", payload(r) == 1, f"payload {payload(r)}")
        check("pin: ... and the ring no longer counts the reader", K["retire_readers"](store, tok) == 0, f"readers {K['retire_readers'](store, tok)}")
        e2 = PIN(store); UNPIN(store, e2); e3 = PIN(store); UNPIN(store, e3)
        check("pin: the cell is FREED with the pin (the next pin reuses its slot)", e3 == e2 or e3 == e, f"{e} {e2} {e3}")
        def new_epoch_pair():
            K["retire_epoch_inc"](store); x = PIN(store); UNPIN(store, x)
        under8("pin: a pin / unpin pair at a NEW epoch (past 4,095)", new_epoch_pair)
        def old_pair():
            K["retire_epoch_inc"](store); x = P["prog:vs.core/rt-epoch-begin"](store); P["prog:vs.core/rt-epoch-end"](store, x)
        p = per_call(old_pair); print(f"INFO  pin: the public pair rt-epoch-begin / -end at a new epoch past 4,095: {p:.1f} B a call (the memo's new box: why the protocol takes its own cell)")
        cur = K["retire_epoch_current"](store)
        b = P["prog:vs.core/rt-epoch-begin"](store)
        check("pin: the public rt-epoch-begin still answers the epoch as the token", payload(b) == cur, f"token {payload(b)} epoch {cur}")
        en = P["prog:vs.core/rt-epoch-end"](store, b)
        check("pin: ... and rt-epoch-end answers 1, the token readable after the end", payload(en) == 1 and payload(b) == cur, f"end {payload(en)} token {payload(b)}")

if "try" in which:
    if "prog:vs.core/rt-try1" not in P:
        check("try: the module exports rt-try1 / rt-try2 / rt-try3", False, "absent: the guarded regions ride rt-try0 over a closure (64 B, class 4, a call)")
        print(f"RESULT {'ALL PASS' if ok_all else 'SOME FAIL'}"); sys.exit(1)
    T1, T2, T3 = P["prog:vs.core/rt-try1"], P["prog:vs.core/rt-try2"], P["prog:vs.core/rt-try3"]
    MARK = 1987278880
    f = P["prog:vs.core/rt-fobj-cst"](store, box(777))          # constantly 777: a fn object, a fn of any arity
    a1, a2, a3 = box(12001), box(12002), box(12003)
    r = T1(store, f, a1)
    check("try: rt-try1 (a fn of one argument) answers its value", ld(r) != MARK and payload(r) == 777, f"payload {payload(r)}")
    r = T2(store, f, a1, a2)
    check("try: rt-try2 answers its value", ld(r) != MARK and payload(r) == 777, f"payload {payload(r)}")
    r = T3(store, f, a1, a2, a3)
    check("try: rt-try3 answers its value", ld(r) != MARK and payload(r) == 777, f"payload {payload(r)}")
    under8("try: rt-try1", lambda: T1(store, f, a1))
    under8("try: rt-try2", lambda: T2(store, f, a1, a2))
    under8("try: rt-try3", lambda: T3(store, f, a1, a2, a3))
    # the program-exception arm (a fn that throws: the marker answered, a trip going on as it came) builds an ex-info through closures.clo0 and the
    # corpus's bake rows, which this harness does not carry: it is read at program level (the atoms' validator / watch / swap!-fn throw deftests of the
    # member-link runs: vs/test/vs/retire_write_leak_test.vs's siblings and test-xfail/retirement-epochs l04_watch_*), and by reading: try_post is rt-try0's own lines
print(f"RESULT {'ALL PASS' if ok_all else 'SOME FAIL'}"); sys.exit(0 if ok_all else 1)
