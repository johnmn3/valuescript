#!/usr/bin/env python3
"""kernel_xxh3.py (tooling, not product code) — the eve.net.xxh3 THREE-WAY check (core down, Phase 1): every case of
xxh3.cases (`<length> <seed>`, the bytes b_i = (i*167 + seed*13 + 7) mod 256) hashed by

  · eve's XXH3-128 compiled INTO a test kernel (eve.net.u64 + eve.net.xxh3 through `valuescript.wasm compile pair` and
    toolchain/eve-kernel: vs/test-kernels/xxh3/vs/eve_kernel_test/eve_net.vs, collated by collator.vs) — its export
    eve_net_xxh3__xxh3_128 handed the bytes as a VS vector of integers (the kernel's own vector, built through
    eve-core's ec_vc / ec_vj, each byte an INT32 box) and answering a vector of 16;
  · the kernel's own XXH3-128 (xxhash.vs xxh3_128(data, len, out): 16 bytes, big-endian, hi then lo);
  · the reference C xxHash (the python `xxhash` package, which bundles it), when installed;

each compared with eve's answer on its reference host, the JVM (xxh3.expected, written by jvm_xxh3.clj).

  python3 kernel_xxh3.py <test-kernel.wasm> <cases> <expected>   exit 0 iff every column answers what the JVM answers
"""
import ctypes, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

try:
    import xxhash
except ImportError:
    xxhash = None

kpath, cases_path, expected_path = sys.argv[1:4]
c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_exceptions = True
eng = w.Engine(c); mod = w.Module.from_file(eng, kpath)
store = mem = x = None
def fresh():
    """a new kernel instance on a new memory: the first, and after a case that trapped"""
    global store, mem, x
    store = w.Store(eng)
    mem = w.SharedMemory(eng, w.MemoryType(w.Limits(64, 32768), shared=True))
    x = w.Instance(store, mod, [mem]).exports(store)
fresh()
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def i32(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0]
def u8(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_uint8))[0]
def put8(o, v): ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_uint8))[0] = v
def call(name, *a): return x[name](store, *a)
def block(cls):
    b = call("alloc_block", cls)
    if b <= 0: raise RuntimeError(f"alloc_block({cls}) refused: {b}")
    return b

def int_of(v):
    """a VS integer value back: a raw scalar, an INT32 block"""
    if 0 < v < 65536: return v
    if i32(v) == -791621423: return i32(v + 16)
    raise RuntimeError(f"<value {v} type word {i32(v)}> is no INT32")

def eve_digest(bs):
    v = call("ec_vc")
    for b in bs:
        v = call("ec_vj", v, call("ec_box_i32", b))
    r = call("eve_net_xxh3__xxh3_128", v)
    n = call("vec_count", r)
    return "".join(f"{int_of(call('vec_nth_off', r, i)) & 255:02x}" for i in range(n))

def kernel_digest(bs):
    d = block(call("size_to_class", max(len(bs), 1)))
    for i, b in enumerate(bs): put8(d + i, b)
    o = block(call("size_to_class", 16))
    call("xxh3_128", d, len(bs), o)
    return "".join(f"{u8(o + i):02x}" for i in range(16))

expected = {}
for l in open(expected_path):
    if " => " in l:
        k, v = l.rstrip("\n").rsplit(" => ", 1); expected[k] = v
cols = {"eve-in-kernel": [0, 0], "kernel-xxh3_128": [0, 0], "reference-C": [0, 0]}
for line in open(cases_path):
    line = line.rstrip("\n")
    if not line: continue
    n, seed = map(int, line.split())
    bs = [(i * 167 + seed * 13 + 7) % 256 for i in range(n)]
    want = expected.get(line)
    got = {}
    for col, fn in (("eve-in-kernel", eve_digest), ("kernel-xxh3_128", kernel_digest)):
        try:
            got[col] = fn(bs)
        except Exception as e:
            got[col] = "TRAP " + str(e).splitlines()[0][:100]
            fresh()
    if xxhash: got["reference-C"] = xxhash.xxh3_128_hexdigest(bytes(bs))
    for col, v in got.items():
        if v == want: cols[col][0] += 1
        else:
            cols[col][1] += 1
            print(f"DIFF {col} {line}\n  got: {v}\n  jvm: {want}")
ok = True
for col, (good, bad) in cols.items():
    if good + bad == 0: continue
    print(f"EVE-KERNEL xxh3 {col}: {good}/{good + bad} cases answer as the JVM")
    ok = ok and bad == 0 and good > 0
sys.exit(0 if ok else 1)
