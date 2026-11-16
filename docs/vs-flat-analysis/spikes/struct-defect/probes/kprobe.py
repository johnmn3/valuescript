#!/usr/bin/env python3
"""kprobe.py — the struct digest defect read at the kernel itself: the committed kernel.wasm driven directly (the
loader of test/core-census/v3_layout.py), no compiler and no program runtime in the path. Tooling, not product code."""
import importlib.util, os, struct, sys, time, hashlib
VS = sys.argv[1] if len(sys.argv) > 1 else "/home/user/valuescript"
_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(VS, "test", "core-census", "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)
print("KP kernel", L.KERNEL_WASM, hashlib.sha256(open(L.KERNEL_WASM, "rb").read()).hexdigest()[:16], os.path.getsize(L.KERNEL_WASM), "B")
k = L.fresh()
F = k.f
def blk(n): 
    b = F("alloc_block", F("size_to_class", n)); assert b > 0, b; return b
def shape(sig, names, types):
    kb = blk(256); sg = blk(256); ko = blk(256); to = blk(64)
    off = 0; ents = b""
    for n in names:
        k.write(kb + off, n); ents += struct.pack("<ii", kb + off, len(n)); off += len(n)
    k.write(sg, sig); k.write(ko, ents); k.write(to, b"".join(struct.pack("<i", t) for t in types))
    s = F("shape_register", sg, len(sig), len(names), ko, to); assert s > 0, s
    return s
def P(sh, x, y):
    s = F("struct_alloc", sh); assert s > 0, s
    F("struct_put", s, 0, x); F("struct_put", s, 1, y); return s
shP = shape(b"user/P|x:1|y:1", [b"x", b"y"], [1, 1])
print("KP shape P id", shP, "count", F("shape_count", shP), "stride", F("shape_stride", shP),
      "shape record own sha", k.sha(shP).hex()[:16], "tag", hex(k.tag(shP)))
a, b, c = P(shP, 1, 2), P(shP, 1, 3), P(shP, 1, 2)
for nm, s in (("a=(1,2)", a), ("b=(1,3)", b), ("c=(1,2)", c)):
    h = k.own(s)
    print("KP struct", nm, "off", s, "cid", k.read(s, 16).hex(), "flags", hex(h["flags"]), "sha", h["sha"].hex()[:24] + "…",
          "tag", hex(k.tag(s)), "shape@260", k.ld(s + 260), "asize", L.asize(k, s))
slot = blk(64)
for nm, s in (("a", a), ("b", b)):
    F("slot_store", slot, s); c0 = k.core(slot)
    print("KP slot_store of", nm, "-> slot sha", c0["sha"].hex()[:24] + "…", "all-zero", not any(c0["sha"]),
          "flags", hex(c0["flags"]), "IDENT", bool(c0["flags"] & L.EXTCID_F_IDENT))
print("KP eve_val_eq(a,b) different fields ->", F("eve_val_eq", a, b), " eve_val_eq(a,c) equal fields ->", F("eve_val_eq", a, c),
      " eve_val_eq(a,a) ->", F("eve_val_eq", a, a))
va = F("vec_conj_off", F("vec_create"), a); vb = F("vec_conj_off", F("vec_create"), b)
print("KP vec roots", va, vb, "sha a", k.sha(va).hex()[:24], "sha b", k.sha(vb).hex()[:24], "EQUAL" if k.sha(va) == k.sha(vb) else "differ",
      "flags", hex(k.flags(va)), hex(k.flags(vb)))
print("KP eve_seal_eq(va,vb,1) ->", F("eve_seal_eq", va, vb, 1), " eve_val_eq(va,vb) ->", F("eve_val_eq", va, vb))
ka, kb_ = F("tkr", a), F("tkr", b)
def leaf(x):
    n = k.ld(x + 16); return k.read(x + 24, n)
print("KP tkr(a)", leaf(ka).hex()[:20] + "…", "tkr(b)", leaf(kb_).hex()[:20] + "…", "same key" if leaf(ka) == leaf(kb_) else "keys differ",
      " fkr(tkr(b)) ->", F("fkr", kb_), "(a is", a, ", b is", b, ")")
kva, kvb = F("tkr", va), F("tkr", vb)
print("KP tkr(vec a) == tkr(vec b):", leaf(kva) == leaf(kvb), " fkr ->", F("fkr", kvb), "(va", va, "vb", vb, ")")
# eve_block_image of a struct
print("KP eve_block_image(a, 0, 0) ->", F("eve_block_image", a, 0, 0), " of vec root ->", F("eve_block_image", va, 0, 0))
# ── timing, python-call overhead subtracted: what one SHA-256 of a struct-sized image costs in this kernel ──
buf = blk(256); out = blk(64); k.write(buf, bytes(range(200)))
def per(n, fn):
    t = time.perf_counter()
    for _ in range(n): fn()
    return (time.perf_counter() - t) / n * 1e9
N = 20000
for _ in range(2000): F("sha256", buf, 49, out)   # warm
base = min(per(N, lambda: F("shape_count", shP)) for _ in range(3))
for ln in (41, 49, 57, 105, 121):
    t = min(per(N, lambda: F("sha256", buf, ln, out)) for _ in range(3))
    print("KP sha256 of", ln, "B:", round(t - base), "ns net of a", round(base), "ns python call (min of 3 x", N, ")")
t = min(per(N, lambda: F("slot_store", slot, a)) for _ in range(3))
print("KP slot_store(slot, struct) today:", round(t - base), "ns net")
ib = k.box(7)
t = min(per(N, lambda: F("slot_store", slot, ib)) for _ in range(3))
print("KP slot_store(slot, int32 box):", round(t - base), "ns net")
t = min(per(N, lambda: F("slot_store", slot, va)) for _ in range(3))
print("KP slot_store(slot, sealed vec root):", round(t - base), "ns net")
def mk(): 
    s = F("struct_alloc", shP); F("struct_put", s, 0, 1); F("struct_put", s, 1, 2); F("free_block_off", s)
t = min(per(N, mk) for _ in range(3))
print("KP struct_alloc + 2 puts + free (4 calls):", round(t - 4 * base), "ns net")
def mkv():
    v = F("vec_conj_off", F("vec_create"), ib)
t = min(per(2000, mkv) for _ in range(3))
print("KP vec_create + vec_conj_off of one int (2 calls; root and leaf sealed):", round(t - 2 * base), "ns net")
print("KP eve_seal_count", F("eve_seal_count"))
print("KP done")
