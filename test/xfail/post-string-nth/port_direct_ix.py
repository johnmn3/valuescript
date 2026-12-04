#!/usr/bin/env python3
"""post-string-nth PORT-DIRECT harness (tooling, not product code): timing of the producer rows. kernel.wasm + runtime.wasm + one program-runtime
module (assembled from a program-runtime.wat) on one shared memory; every other import (bake.* closures.* vars.* host.*
WASI) is a stub that raises — a row that reached one would fail loudly. Calls the exported rows themselves:
prog:vs.core/rt-str-char-at, rt-text-count, rt-text-subs3. usage: portdirect.py <kernel.wasm> <runtime.wasm>
<program-runtime.wasm> <label>"""
import ctypes, os, struct, sys, time
import wasmtime as w
from wasmtime import _ffi as _ffi
def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

kpath, rpath, ppath, label = sys.argv[1:5]
c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
eng = w.Engine(c); store = w.Store(eng)
mem = w.SharedMemory(eng, w.MemoryType(w.Limits(4096, 32768), shared=True))
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def ld(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0]
def st(o, v): ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0] = v
def put(o, b): ctypes.memmove(base() + o, b, len(b))

def inst(path, provided):
    m = w.Module.from_file(eng, path)
    args = []
    for im in m.imports:
        key = (im.module, im.name)
        if im.module == "env" and im.name == "memory": args.append(mem); continue
        if im.name in provided: args.append(provided[im.name]); continue
        ty = im.type
        def mk(name):
            def f(*a): raise RuntimeError("stub reached: %s.%s" % name)
            return f
        args.append(w.Func(store, ty, mk(key)))
    i = w.Instance(store, m, args)
    return {e.name: i.exports(store)[e.name] for e in m.exports}

K = inst(kpath, {})
for i in range(32): ctypes.cast(base() + 592 + i, ctypes.POINTER(ctypes.c_uint8))[0] = os.urandom(1)[0]
K["alloc_set_current_thread_id"](store, 1) if "alloc_set_current_thread_id" in K else None
R = inst(rpath, K)
prov = dict(K); prov.update(R)
P = inst(ppath, prov)
char_at = P["prog:vs.core/rt-str-char-at"]; tcount = P["prog:vs.core/rt-text-count"]; subs3 = P["prog:vs.core/rt-text-subs3"]

def box(v):
    if 0 < v < 65536: return v
    b = K["alloc_block"](store, 3); K["eve_int32_cid"](store, b); st(b + 16, v); return b
def unbox(x): return x if 0 < x < 65536 else ld(x + 16)
LEAF = struct.pack("<QQ", 0x9798999A9B9C9D32, 0xAAAAAAAAAAAAAAAA)
def big_leaf(data):
    """a STRING_LEAF over consecutive claimed regions (program_runtime.vs $leaf_big's layout: CID, length, word 0)"""
    n = len(data); need = n + 24; regions = (need + (1 << 20) - 1) >> 20
    b = K["claim_region"](store); prev = b
    for _ in range(regions - 1):
        nx = K["claim_region"](store); assert nx == prev + (1 << 20), (nx, prev); prev = nx
    put(b, LEAF); st(b + 16, n); st(b + 20, 0); put(b + 24, data)
    return b
def cp_of(ch): return ld(ch + 20)

cyc = "aé€𝄞"
A = big_leaf(("abcdefghij" * 650000).encode())
M = big_leaf((cyc * 1525000).encode("utf-8"))              # 6,100,000 chars, 15,250,000 B
print(f"[{label}] leaves: ascii {ld(A+16)} B, mb {ld(M+16)} B")

def reads(s, b0, n):
    t0 = time.perf_counter(); acc = 0
    for i in range(b0, b0 + n):
        r = char_at(store, s, box(i), 0); acc += cp_of(r) if r else 0
    return (time.perf_counter() - t0) * 1000, acc
# correctness first, at sampled indices (old and new must print the same digests)
import hashlib
for nm, s, period, cps in (("ascii", A, 10, [ord(x) for x in "abcdefghij"]), ("mb", M, 4, [ord(x) for x in cyc])):
    idx = [0, 1, 63, 64, 65, 127, 128, 4095, 4096, 99999, 1000003, 3399997, 5999999]
    got = [cp_of(char_at(store, s, box(i), 0)) for i in idx]
    want = [cps[i % period] for i in idx]
    print(f"[{label}] {nm} sampled chars {'OK' if got == want else 'BAD ' + str(got)}")
    end = 6500000 if nm == "ascii" else 6100000
    print(f"[{label}] {nm} char at count -> nf: {char_at(store, s, box(end), 0) == 0}; count {unbox(tcount(store, s))}")
    r = subs3(store, s, box(end - 3), box(end))
    print(f"[{label}] {nm} subs end-3..end: len {ld(r+16)} B {bytes(ctypes.string_at(base()+r+24, ld(r+16))).decode('utf-8')!r}")
for nm, s in (("ascii", A), ("mb", M)):
    for b0 in (100, 10000, 100000, 1000000, 6000000):
        ms, acc = reads(s, b0, 2000)
        t0 = time.perf_counter()
        for i in range(b0, b0 + 200): subs3(store, s, box(i), box(i + 1))
        sm = (time.perf_counter() - t0) * 1000
        print(f"[{label}] {nm} base {b0:>9,}: 2,000 rt-str-char-at {ms:9.1f} ms (acc {acc})  200 rt-text-subs3 {sm:8.1f} ms")
t0 = time.perf_counter(); n = unbox(tcount(store, M)); print(f"[{label}] mb count {n} {(time.perf_counter()-t0)*1000:.1f} ms (second call)")
print(f"[{label}] word @20: ascii {ld(A+20):#x}  mb {ld(M+20):#x}")
