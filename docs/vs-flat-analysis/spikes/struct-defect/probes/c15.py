import importlib.util, os, struct, sys
_s = importlib.util.spec_from_file_location("v3_layout", "/home/user/vs-kfix/test/core-census/v3_layout.py")
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)
k = L.fresh()
print("size_to_class(10240)", k.f("size_to_class", 10240), "size_to_class(10241)", k.f("size_to_class", 10241))
try: print("alloc_block(-1) ->", k.f("alloc_block", -1))
except Exception as e: print("alloc_block(-1) raised", type(e).__name__, str(e).split("\n")[0][:120])
# a shape of 160 reference fields: stride 8 + 160*64 = 10,248 -> block 10,504 B > class 14
n = 160
def blk(sz):
    b = k.f("alloc_block", k.f("size_to_class", max(sz, 4))); assert b > 0; return b
sig = b"t.c15/Big|" + b"|".join(b"f%d:4" % i for i in range(n))
kb, sg, ko, to = blk(1024), blk(len(sig)), blk(8 * n), blk(4 * n)
off, ents = 0, b""
for i in range(n):
    nm = b"f%d" % i; k.write(kb + off, nm); ents += struct.pack("<ii", kb + off, len(nm)); off += len(nm)
k.write(sg, sig); k.write(ko, ents); k.write(to, struct.pack("<i", 4) * n)
sh = k.f("shape_register", sg, len(sig), n, ko, to)
print("shape of 160 ref fields ->", sh, "stride", k.f("shape_stride", sh) if sh > 0 else None)
try: print("struct_alloc ->", k.f("struct_alloc", sh))
except Exception as e: print("struct_alloc raised", type(e).__name__, str(e).split("\n")[0][:160])
# the largest struct that fits: 155 ref fields -> stride 9,928 + 8 -> block 10,192 B (class 14); its address mod 16
n2 = 155
sig2 = b"t.c15/Fit|" + b"|".join(b"f%d:4" % i for i in range(n2))
sg2, ko2, to2 = blk(len(sig2)), blk(8 * n2), blk(4 * n2)
k.write(sg2, sig2); k.write(ko2, ents[:8 * n2]); k.write(to2, struct.pack("<i", 4) * n2)
sh2 = k.f("shape_register", sg2, len(sig2), n2, ko2, to2)
s2 = k.f("struct_alloc", sh2)
print("155 ref fields: stride", k.f("shape_stride", sh2), "struct_alloc ->", s2, "address mod 16:", s2 % 16 if s2 > 0 else None)
al = [k.f("struct_alloc", k.f("shape_register", sg2, len(sig2), n2, ko2, to2)) % 16 for _ in range(5)]
print("five more, address mod 16:", al)
