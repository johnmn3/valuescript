#!/usr/bin/env python3
"""champ_order.py — predict a VS HAMT's iteration order for a set of string keys (race-nk VSF, 2026-11-17).
The hash is the kernel's own: kernel.wasm's exported xxh3_128 over the key's payload bytes (hamt.vs key_canonical_span
= string_canonical_span). The order is hamt.vs's canonical form: at a node of shift s the keys fall into runs by
mask_hash(s) (5 bits at s; the last digest byte read alone); a run of one key is an inline entry, a run of keys sharing
one full 128-bit hash is a collision bucket (key-byte order), any other run a child at s+5; a node iterates its inline
entries in bit order, then its children in bit order (node_dump_kv / hm_keys).
   python3 champ_order.py <keys-file one per line> → the predicted order, one per line"""
import sys, wasmtime
from wasmtime import _ffi as ffi

# the repo's own override for wasmtime-py 45's SharedMemory extern (term/hosts/wasmtime/vs-mesh:53-58)
def _as_extern(self):
    union = ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return ffi.wasmtime_extern_t(ffi.WASMTIME_EXTERN_SHAREDMEMORY, union)
wasmtime.SharedMemory._as_extern = _as_extern

def kernel_hasher():
    c = wasmtime.Config()
    for a in ('shared_memory', 'wasm_exceptions', 'wasm_threads', 'wasm_multi_memory', 'wasm_bulk_memory', 'wasm_reference_types', 'wasm_tail_call'):
        setattr(c, a, True)
    e = wasmtime.Engine(c); st = wasmtime.Store(e)
    m = wasmtime.Module.from_file(e, '/home/user/valuescript/src/vs/kernel/wasm/kernel.wasm')
    mt = m.imports[0].type
    mem = wasmtime.SharedMemory(e, mt) if mt.is_shared else wasmtime.Memory(st, mt)
    inst = wasmtime.Instance(st, m, [mem])
    ex = inst.exports(st)
    for nm in ('eve_hamt_util__xxh3_secret_bytes__init', 'eve_hamt_util__xxh3_secret__init', 'eve_hamt_util__xxh3_128_native_impl__init'):
        if nm in ex:
            try: ex[nm](st)
            except Exception as er: sys.stderr.write(f'init {nm}: {er}\n')
    f = ex['xxh3_128']
    base, out = 1 << 20, (1 << 20) - 64
    def h(b):
        if mt.is_shared:
            mem.data_ptr()  # noqa
            import ctypes
            p = mem.data_ptr()
            ctypes.memmove(ctypes.addressof(p.contents) + base, b, len(b))
            f(st, base, len(b), out)
            return bytes((ctypes.c_ubyte * 16).from_address(ctypes.addressof(p.contents) + out))
        mem.write(st, b, base); f(st, base, len(b), out); return bytes(mem.read(st, out, out + 16))
    return h

def mask(hh, s):
    bi, bo = s >> 3, s & 7
    comb = hh[15] if bi >= 15 else (hh[bi] | (hh[bi + 1] << 8))
    return (comb >> bo) & 31

def order(keys, H):
    recs = [(H[k], k) for k in keys]
    out = []
    def emit(rs, s):
        runs = {}
        for r in rs: runs.setdefault(mask(r[0], s), []).append(r)
        for b in sorted(runs):
            if len(runs[b]) == 1: out.append(runs[b][0][1])
        for b in sorted(runs):
            run = runs[b]
            if len(run) > 1:
                if all(r[0] == run[0][0] for r in run):
                    out.extend(sorted((r[1] for r in run), key=lambda k: k.encode()))
                else:
                    emit(run, s + 5)
    emit(recs, 0)
    return out

if __name__ == '__main__':
    keys = [l.rstrip('\n') for l in open(sys.argv[1], encoding='utf-8') if l.rstrip('\n')]
    h = kernel_hasher()
    H = {k: h(k.encode()) for k in keys}
    for k in order(keys, H): print(k)
