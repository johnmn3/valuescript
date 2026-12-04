#!/usr/bin/env python3
"""L14 unit 7 round 3, MF-2's root cause (tooling, not product code): does the working-set policy run INSIDE a compiled
program's `persistent!` of a vector transient? That is ONE row — program_runtime.vs `accvec` (rt-accvec: a fresh kernel vector
and n linear conjs). The run-start peak of c9p (14,825 -> 123,017 pages at 300,000 elements, the whole vector at 1,000,000;
probes/peak_trace.vs) was first attributed to "no guard, so no tick inside accvec". MEASURED here, that is wrong for a builder
that carries the guards: each conj is `vjl` -> `pg_vec_conj_lin`, a guarded row, so the policy ticks inside accvec every 4,096
conjs. c9p's excursion is real on the committed builder only because that builder has no guards and c9p drives the policy by
explicit calls; the bounded build is what C9's hook leg measures on a builder with the rows.

Port-direct (as port_direct_pin.py): the REAL `prog:vs.core/rt-accvec` of a program-runtime.wasm assembled from
program-runtime.wat, over kernel.wasm + runtime.wasm; the policy is a host function behind closures.clo-is/clo-invoke0 that
counts its runs. A builder of N boxed ints (rt-accnew, rt-accpush), the policy installed (PR_TIER_POLICY_OFF 164, tick 168 = 0),
one rt-accvec call:
  runs   the policy ran during the call: >= N / 4096 - 1
  value  the vector answers the N items, in order (count, first, last)
  pin    the pin was released on the way out (no ring slot left counting)
usage: accvec_tick.py <kernel.wasm> <runtime.wasm> <program-runtime.wasm> [N, default 20000]"""
import ctypes, os, sys
import wasmtime as w
from wasmtime import _ffi as _ffi


def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

kpath, rpath, ppath = sys.argv[1:4]
N = int(sys.argv[4]) if len(sys.argv) > 4 else 20000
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

POLICY = None
runs = [0]
def clo_is(f): return 1 if POLICY is not None and f == POLICY else 0
def clo_invoke0(f):
    if f == POLICY: runs[0] += 1
    return 0

def inst(path, provided):
    m = w.Module.from_file(eng, path)
    args = []
    for im in m.imports:
        if im.module == "env" and im.name == "memory": args.append(mem); continue
        if im.module == "closures" and im.name == "clo-is": args.append(w.Func(store, im.type, clo_is)); continue
        if im.module == "closures" and im.name == "clo-invoke0": args.append(w.Func(store, im.type, clo_invoke0)); continue
        if im.name in provided: args.append(provided[im.name]); continue
        def mk(name):
            def f(*a): raise RuntimeError("stub reached: %s.%s" % name)
            return f
        args.append(w.Func(store, im.type, mk((im.module, im.name))))
    i = w.Instance(store, m, args)
    return {e.name: i.exports(store)[e.name] for e in m.exports}

K = inst(kpath, {})
for i in range(32): ctypes.cast(base() + 592 + i, ctypes.POINTER(ctypes.c_uint8))[0] = os.urandom(1)[0]
if "alloc_set_current_thread_id" in K: K["alloc_set_current_thread_id"](store, 1)
R = inst(rpath, K)
prov = dict(K); prov.update(R)
P = inst(ppath, prov)
def box(v):
    b = K["alloc_block"](store, 3); K["eve_int32_cid"](store, b); st(b + 16, v); return b

b = P["prog:vs.core/rt-accnew"](store)
for i in range(N): P["prog:vs.core/rt-accpush"](store, b, box(10000 + i))
POLICY = K["alloc_block"](store, 2)
st(164, POLICY)          # PR_TIER_POLICY_OFF
st(168, 0)               # PR_TIER_TICK_OFF
e0 = K["retire_epoch_current"](store)
v = P["prog:vs.core/rt-accvec"](store, b)
cnt = K["vec_count"](store, v)
first = ld(K["vec_nth_off"](store, v, 0) + 16)
last = ld(K["vec_nth_off"](store, v, N - 1) + 16)
st(164, 0)
check(f"ACCVEC the vector answers its {N} items in order", cnt == N and first == 10000 and last == 10000 + N - 1, f"count {cnt}, first {first}, last {last}")
check(f"ACCVEC the working-set policy ran INSIDE the row: >= {max(N // 4096 - 1, 1)} runs over {N} items (persistent! is one row; each conj is a guarded row)"
      "", runs[0] >= max(N // 4096 - 1, 1), f"{runs[0]} runs")
left = [x for x in range(max(K["retire_epoch_current"](store) - 4, 0), K["retire_epoch_current"](store) + 1) if K["retire_readers"](store, x)]
check("ACCVEC the row's pin was released on the way out", not left, left)
print("ACCVEC-TICK:", "PASS" if ok_all else "FAIL")
sys.exit(0 if ok_all else 1)
