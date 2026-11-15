#!/usr/bin/env python3
"""L09 PORT-DIRECT (tooling, not product code) — the program-runtime rows the census adds, run for real: kernel.wasm +
runtime.wasm + ONE program-runtime module (assembled from program-runtime.wat, the DSL mirror dsl-port-gate checks IDENTICAL)
on one shared memory, linked as test-xfail/persistence-tiers/port_direct_pin.py and test-xfail/post-string-nth/port_direct_ix.py
link them; every import nothing here serves (bake.* vars.* closures.* WASI) is a stub that raises. The rows are called by their
export names (prog:mmap/f32/1 …), their operands boxed as the runtime boxes them.

  C8  mmap/f32 + mmap/f32!: DataView's getFloat32 / setFloat32 (the value rounded to the nearest binary32, ties to even,
      widened exactly), at any alignment, sharing one address space with the narrow and wide arms (CC-REN-08/09, CC-MEM-12/13)
  C8  mmap/i64!: -1 stores all ones; mmap/u8!/u16!/i32! keep the value's low bytes (CC-MEM-02/04/10)
  C14 rt-f32: a float array's element — the binary32 nearest, as a Double (CC-MISC-07)
  C13 rt-kstat-seals answers the kernel's eve_seal_count (the receipt's reader)

usage: port_direct_census.py <kernel.wasm> <runtime.wasm> <program-runtime.wasm>"""
import ctypes, math, os, struct, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

kpath, rpath, ppath = sys.argv[1:4]
c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
eng = w.Engine(c); store = w.Store(eng)
mem = w.SharedMemory(eng, w.MemoryType(w.Limits(4096, 32768), shared=True))
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def ld(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0]
def st(o, v): ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0] = v
def raw(o, n): return ctypes.string_at(base() + o, n)
def put(o, b): ctypes.memmove(base() + o, b, len(b))

ok_all = True
def check(name, cond, detail=""):
    global ok_all
    print(("PASS " if cond else "FAIL ") + name + (("  [" + str(detail) + "]") if detail != "" else ""), flush=True)
    if not cond: ok_all = False

def inst(path, provided):
    m = w.Module.from_file(eng, path)
    args = []
    for im in m.imports:
        key = (im.module, im.name)
        if im.module == "env" and im.name == "memory": args.append(mem); continue
        if im.name in provided: args.append(provided[im.name]); continue
        def mk(name):
            def f(*a): raise RuntimeError("stub reached: %s.%s" % name)
            return f
        args.append(w.Func(store, im.type, mk(key)))
    i = w.Instance(store, m, args)
    return {e.name: i.exports(store)[e.name] for e in m.exports}

K = inst(kpath, {})
for i in range(32): ctypes.cast(base() + 592 + i, ctypes.POINTER(ctypes.c_uint8))[0] = os.urandom(1)[0]
if "alloc_set_current_thread_id" in K: K["alloc_set_current_thread_id"](store, 1)
R = inst(rpath, K)
prov = dict(K); prov.update(R)
P = inst(ppath, prov)
row = lambda n: P["prog:" + n]

def box_i(v):
    if 0 < v < 65536: return v
    return R["runtime_box_i32"](store, v) if -2**31 <= v < 2**31 else R["runtime_box_i64"](store, v)
def box_d(v): return R["runtime_box_f64"](store, float(v))
def unbox_d(x): return R["runtime_unbox_f64"](store, x)
def unbox_i(x): return x if 0 < x < 65536 else R["runtime_unbox_i32"](store, x)
def unbox_l(x):
    """a Long as mk_lng answers it: an INT32 block in i32 range, an f64 box up to 2^53, else a LONG box (i64 at +24)"""
    if 0 < x < 65536: return x
    if ld(x) == -791621423: return ld(x + 16)
    if raw(x + 8, 8) == b"UPA2lng ": return struct.unpack("<q", raw(x + 24, 8))[0]
    return int(unbox_d(x))

win = unbox_i(row("mmap/reserve!/1")(store, box_i(65536)))
check("setup: mmap/reserve! answers a window", win > 65536, win)

def wf32(off, v): row("mmap/f32!/2")(store, box_i(win + off), box_d(v))
def rf32(off): return unbox_d(row("mmap/f32/1")(store, box_i(win + off)))
f32 = lambda x: struct.unpack("<f", struct.pack("<f", x))[0]

# CC-REN-09/08: setFloat32 rounds to the nearest binary32, getFloat32 widens it exactly
wf32(0, 0.1)
check("C8 f32 write 0.1 reads 0.10000000149011612 (the binary32 nearest, widened)", rf32(0) == 0.10000000149011612, rf32(0))
check("C8 f32 write stores the four bytes of the binary32", raw(win, 4) == struct.pack("<f", 0.1), raw(win, 4).hex())
wf32(8, 16777217.0)
check("C8 f32 write ties to even: 2^24+1 -> 2^24", rf32(8) == 16777216.0, rf32(8))
wf32(16, 1e40)
check("C8 f32 write of 1e40 reads Infinity (binary32 overflow)", math.isinf(rf32(16)) and rf32(16) > 0, rf32(16))
wf32(24, float("nan"))
check("C8 f32 write of NaN reads NaN", math.isnan(rf32(24)))
wf32(32, -0.0)
check("C8 f32 write of -0.0 keeps the sign", math.copysign(1.0, rf32(32)) < 0, rf32(32))
# CC-MEM-13: unaligned
wf32(43, 3.5)
check("C8/CC-MEM-13 f32 at an unaligned offset (3 mod 4) round-trips", rf32(43) == 3.5, rf32(43))
# CC-MEM-12: one address space — a u32 written as the f32's bits reads back the same bits through narrow reads
wf32(48, 1.0)
b = [unbox_i(row("mmap/u8/1")(store, box_i(win + 48 + i))) for i in range(4)]
check("C8/CC-MEM-12 the f32 1.0 is the bytes [0 0 128 63] read through the u8 arm", b == [0, 0, 128, 63], b)
row("mmap/u8!/2")(store, box_i(win + 52), box_i(0x1FF))
check("CC-MEM-02 u8 store keeps the low 8 bits (0x1FF -> 255)", unbox_i(row("mmap/u8/1")(store, box_i(win + 52))) == 255)
row("mmap/u16!/2")(store, box_i(win + 56), box_i(0x1FFFF))
check("CC-MEM-10 u16 store keeps the low 16 bits (0x1FFFF -> 65535)", unbox_i(row("mmap/u16/1")(store, box_i(win + 56))) == 65535)
row("mmap/i64!/2")(store, box_i(win + 64), box_i(-1))
check("C8 i64 store of -1 is eight 0xFF bytes", raw(win + 64, 8) == b"\xff" * 8, raw(win + 64, 8).hex())
check("C8 i64 read of those bytes is -1", unbox_l(row("mmap/i64/1")(store, box_i(win + 64))) == -1)
# the narrow ops did not disturb the neighbours
check("C8 the earlier f32 at +0 is intact after the other stores", rf32(0) == 0.10000000149011612)

# C14: rt-f32
r = lambda v: unbox_d(row("vs.core/rt-f32")(store, box_d(v)))
check("C14 rt-f32 0.1 = 0.10000000149011612", r(0.1) == 0.10000000149011612, r(0.1))
check("C14 rt-f32 is its own fixed point (a float element reads back as stored)", r(r(0.1)) == r(0.1))
check("C14 rt-f32 16777217.0 = 16777216.0 (ties to even)", r(16777217.0) == 16777216.0)

# C13: rt-kstat-seals boxes the kernel's counter
def kbox(v):
    b = K["alloc_block"](store, 3); K["eve_int32_cid"](store, b); st(b + 16, v); return b
v = K["vec_create"](store)
for i in range(100): v = K["vec_conj_off"](store, v, kbox(i))
n0 = K["eve_seal_count"](store)
s = unbox_i(row("vs.core/rt-kstat-seals")(store))
check("C13 rt-kstat-seals answers eve_seal_count after a 100-element eager build (a non-zero count)", s == n0 and n0 > 0, (s, n0))

print("PORT-DIRECT-CENSUS:", "PASS" if ok_all else "FAIL")
sys.exit(0 if ok_all else 1)
