#!/usr/bin/env python3
"""kernel_eve.py (tooling, not product code) — eve's code compiled INTO the kernel (core down), run inside kernel.wasm:
every case of hamt_util.cases answered by the kernel's own eve.hamt-util (src/vs/kernel/wasm/eve_hamt_util.vs, generated
from eve/src by toolchain/eve-kernel over eve_core.vs) and compared with eve's reference host, the JVM
(hamt_util.expected, written by jvm_ref.clj through eve's own JVM adapters).

kernel.wasm is instantiated alone on one shared memory, as test/aegis/helpers/kernel_build.mjs instantiates it (its one
import is env.memory; the SharedMemory extern workaround is vs/test-xfail/core-census/port_direct_census.py's) — again
after a case that traps, so a trap is that case's alone. Each
operand is a VS value built in the kernel's memory by the kernel's own exports — an integer by eve-core's ec_mk_lng (the
representation VS boxes it in) — and each answer is read back as a VS value (INT32 / raw scalar / FLOAT64 / `lng`-marked long, or a BOOL).

  python3 kernel_eve.py <kernel.wasm> <cases> <expected>      exit 0 iff every case answers what the JVM answers
"""
import ctypes, struct, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

kpath, cases_path, expected_path = sys.argv[1:4]
c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_exceptions = True
eng = w.Engine(c); mod = w.Module.from_file(eng, kpath)
store = mem = x = None
def fresh():
    """a new kernel instance on a new memory: the first, and after a case that trapped (its slab is left as the trap left it)"""
    global store, mem, x
    store = w.Store(eng)
    mem = w.SharedMemory(eng, w.MemoryType(w.Limits(64, 32768), shared=True))
    x = w.Instance(store, mod, [mem]).exports(store)
fresh()
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def i32(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0]
def i64(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int64))[0]
def f64(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_double))[0]
def put32(o, v): ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0] = v
def call(name, *a): return x[name](store, *a)

def num(v):
    """a VS integer value, as VS boxes it (eve-core's own ec_mk_lng)"""
    return call("ec_mk_lng", v)

def read(v):
    """a VS value back: an integer, or true / false"""
    if 0 < v < 65536: return str(v)
    tk = i32(v)
    if tk == -791621423: return str(i32(v + 16))
    if tk == -1414812757: return "true"
    if tk == -2004318072: return "false"
    if tk == -151587082:
        if i64(v + 8) == 0x20676e6c32415055: return str(i64(v + 24))
        return str(int(f64(v + 16)))
    return f"<value {v} type word {tk}>"

FNS = {"popcount32": "eve_hamt_util__popcount32",
       "mask-hash": "eve_hamt_util__mask_hash", "bitpos": "eve_hamt_util__bitpos", "has-bit?": "eve_hamt_util__has_bit_p",
       "node-bit": "eve_hamt_util__node_bit", "get-index": "eve_hamt_util__get_index"}
expected = {}
for l in open(expected_path):
    if " => " in l:
        k, v = l.rstrip("\n").rsplit(" => ", 1); expected[k] = v
ok = bad = 0
for line in open(cases_path):
    line = line.rstrip("\n")
    if not line: continue
    f, *args = line.split(" ")
    n = [int(a) for a in args]
    try:
        operands = [num(a) for a in n]
        got = read(call(FNS[f], *operands))
    except Exception as e:
        got = "TRAP " + str(e).splitlines()[0][:120]
        fresh()
    want = expected.get(line)
    if got == want:
        ok += 1
    else:
        bad += 1; print(f"DIFF {line}\n  kernel: {got}\n  jvm:    {want}")
print(f"EVE-KERNEL hamt-util: {ok}/{ok + bad} cases answer as the JVM")
sys.exit(0 if bad == 0 and ok > 0 else 1)
