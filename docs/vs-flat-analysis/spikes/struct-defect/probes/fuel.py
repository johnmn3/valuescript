#!/usr/bin/env python3
"""fuel.py <kernel.wasm> — what a struct costs in the kernel, in wasmtime FUEL (one unit a wasm instruction executed,
deterministic: no clock, no load on the box matters): construction, the first holder (the seal), a second holder,
eve_val_eq, the key. Run on the committed kernel and on the probe kernel. A measurement instrument, not product code."""
import ctypes, hashlib, importlib.util, os, struct, sys
_s = importlib.util.spec_from_file_location("v3_layout", "/home/user/vs-kfix/test/core-census/v3_layout.py")
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)
w = L._wasmtime()
K = sys.argv[1]
c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
c.consume_fuel = True
eng = w.Engine(c)
mod = w.Module.from_file(eng, K)
BIG = 10 ** 13

class Kern:
    def __init__(self):
        self.mem = L.mk_memory(eng); self.store = w.Store(eng); self.store.set_fuel(BIG)
        lk = w.Linker(eng); lk.define(self.store, "env", "memory", self.mem)
        self.ex = lk.instantiate(self.store, mod).exports(self.store)
        self.write(592, os.urandom(32)); assert self.f("eve_bootstrap") == 1
    def f(self, n, *a): return self.ex[n](self.store, *a)
    def base(self): return ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
    def write(self, off, data): ctypes.memmove(self.base() + off, data, len(data))
    def read(self, off, n): return ctypes.string_at(self.base() + off, n)
    def cost(self, n, *a):
        before = self.store.get_fuel(); r = self.f(n, *a)
        return before - self.store.get_fuel(), r
    def box(self, v):
        b = self.f("alloc_block", 3); self.f("eve_int32_cid", b); self.write(b + 16, struct.pack("<i", v)); return b
k = Kern()
INT32, F64, BOOL, REF = 1, 2, 3, 4
def blk(n): return k.f("alloc_block", k.f("size_to_class", max(n, 4)))
def shape(sig, fields):
    n = len(fields); kb, sg, ko, to = blk(1024), blk(len(sig)), blk(8 * n), blk(4 * n)
    off, ents = 0, b""
    for name, _t in fields:
        k.write(kb + off, name); ents += struct.pack("<ii", kb + off, len(name)); off += len(name)
    k.write(sg, sig); k.write(ko, ents); k.write(to, b"".join(struct.pack("<i", t) for _n, t in fields))
    return k.f("shape_register", sg, len(sig), n, ko, to)
def med(xs): xs = sorted(xs); return xs[len(xs) // 2]
def string(t):
    b = blk(len(t)); k.write(b, t); return k.f("string_create", b, len(t))

def measure(label, sig, fields, vals_of):
    """per instance: build (struct_alloc + one put a field), the first slot_store of it, a second slot_store, then
    eve_val_eq of two fresh equal ones and tkr of a fresh one — the median of 41 instances each"""
    sh = shape(sig, fields); types = [t for _n, t in fields]
    build, first, second, veq, key = [], [], [], [], []
    def make():
        vals = vals_of(); total, s = k.cost("struct_alloc", sh)
        for i, (t, v) in enumerate(zip(types, vals)):
            total += (k.cost("struct_put_f64", s, i, v) if t == F64 else k.cost("struct_put", s, i, v))[0]
        return total, s
    for _ in range(41):
        b, s = make(); build.append(b)
        slot = blk(64)
        first.append(k.cost("slot_store", slot, s)[0]); second.append(k.cost("slot_store", blk(64), s)[0])
        _, a2 = make(); _, b2 = make()
        veq.append(k.cost("eve_val_eq", a2, b2)[0])
        _, c2 = make(); key.append(k.cost("tkr", c2)[0])
    img = 33 + sum({INT32: 4, F64: 8, BOOL: 1, REF: 32}[t] for t in types)
    print(f"FUEL {label}: image {img} B ({(img + 9 + 63) // 64} SHA-256 block(s)) · build {med(build)} · first holder (slot_store) {med(first)} · "
          f"second holder {med(second)} · eve_val_eq of two {med(veq)} · tkr of one {med(key)}")

print(f"kernel {os.path.basename(K)} sha256 {hashlib.sha256(open(K, 'rb').read()).hexdigest()[:16]}")
# reference points: an INT32 box into a slot; a 2-element vector built (its incremental seal runs in each conj)
slot = blk(64); print("FUEL reference: slot_store of an INT32 box", med([k.cost("slot_store", blk(64), k.box(i))[0] for i in range(41)]))
def vec2():
    v = k.f("vec_create"); a, v = k.cost("vec_conj_off", v, k.box(1)); b, v = k.cost("vec_conj_off", v, k.box(2)); return a + b, v
print("FUEL reference: [1 2] built by two vec_conj_off", med([vec2()[0] for _ in range(41)]),
      "· slot_store of that root", med([k.cost("slot_store", blk(64), vec2()[1])[0] for _ in range(41)]))
measure("P [^:int32 x ^:int32 y]", b"t.fuel/P|x:1|y:1", [(b"x", INT32), (b"y", INT32)], lambda: [1, 2])
measure("Rec [^:int32 id ^:float64 score ^:boolean active name]", b"t.fuel/Rec|id:1|score:2|active:3|name:4",
        [(b"id", INT32), (b"score", F64), (b"active", BOOL), (b"name", REF)], lambda: [7, 1.5, 1, string(b"station")])
measure("Q [a b] (an INT32 box and a 7-byte string)", b"t.fuel/Q|a:4|b:4", [(b"a", REF), (b"b", REF)], lambda: [k.box(1), string(b"station")])
measure("W8 (8 reference fields, INT32 boxes)", b"t.fuel/W8|" + b"|".join(b"f%d:4" % i for i in range(8)),
        [(b"f%d" % i, REF) for i in range(8)], lambda: [k.box(i) for i in range(8)])
measure("I16 (16 int32 fields)", b"t.fuel/I16|" + b"|".join(b"f%d:1" % i for i in range(16)),
        [(b"f%d" % i, INT32) for i in range(16)], lambda: list(range(16)))
print("FUEL done")
