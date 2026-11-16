#!/usr/bin/env python3
"""kernel_struct_seal.py — THE STRUCT SEAL (lane M struct-defect, 2026-11-16), by direct kernel calls. Tooling, not
product code: python3 -I, the published `wasmtime` package and v3_layout.py's kernel loader.

A fixed-layout deftype instance — a kernel struct block (sstruct.vs) — is a value with a digest: the SHA-256 of THE
STRUCT IMAGE (eve.vs _ser_struct), made on demand by the first holder that images the block (eve.vs _slot_image →
_struct_seal_pending) and published once. Every expected digest below is recomputed HERE, from the values the row
stored and from the format's text, never read back from the kernel:

    digest(shape)  = SHA-256( [T_SSHAPE 0x1D] ‖ the shape's signature bytes )
    digest(struct) = SHA-256( [T_SSTRUCT 0x1A] ‖ digest(shape) ‖ field_0 ‖ field_1 ‖ … )
                     field: 1 int32 → 4 B little-endian · 2 float64 → 8 B IEEE-754 little-endian · 3 boolean → 1 B (0|1)
                            · 4 ref → the child's 32-B image (a struct's: its digest; v3_layout.child_image for the rest)

MEASURED before the change (valuescript e62199fce, kernel.wasm 950b8a43…): every struct's SHA was 32 zero bytes, a
slot naming one carried zeros and IDENT, two vector roots holding structs apart in a field sealed alike (c10293e9…),
eve_val_eq answered 1 for any two structs and tkr gave every struct the key [4][0×32]
(docs/vs-flat-analysis/spikes/struct-defect/probes/kprobe.log). Each row below is red on that kernel.

  SHAPE    the shape record's own SHA is digest(shape); one signature, one record; two signatures apart
  PENDING  struct_alloc and the field writes hash nothing: the SHA field stays zero until a holder images the block
  SEAL     slot_store seals: the slot's SHA and the header's are digest(struct); no IDENT in the slot or the header;
           a second image is the same bytes (set once)
  EQUAL    equal fields, equal digests; a field apart, a digest apart; two types of one field list, digests apart
  FIELDS   every field kind in one shape, with the block's alignment gaps poisoned before the seal: the image holds
           the fields and nothing between them
  F64      a float64 field's bits are its image; ±0.0 and NaN raise DBL, a finite non-zero and an infinity do not;
           eve_val_eq reads the value (0.0 = -0.0, NaN equals nothing)
  REF      a reference field is its child's image — an INT32 box, a string, a vector root (XREP gathered), another
           struct (sealed by the parent's seal); two parents with equal children built apart seal alike
  DEFER    a reference slot written under the defer flag is folded on demand: the same digest as the eager build
  PARENT   vector roots: holding equal instances they seal alike and eve_seal_eq answers 1; apart in a field they
           seal apart and it answers 0 (no IDENT beneath: the seal decides); eve_val_eq agrees
  KEY      kmap.vs tkr: [4][digest(struct)] — one key for equal fields, another for a field apart; fkr answers the
           first interned block
  VALEQ    eve_val_eq of two structs: field by field; another type, another kind: 0
  SET      struct_set's copy is a fresh, pending block; its digest is the changed value's
  GUARD    a field write into a sealed struct traps (sstruct.vs ss_unsealed), the field unchanged

usage: python3 -I vs/test/core-census/kernel_struct_seal.py [ROW…]   (default: all)
       V3_KERNEL=<kernel.wasm> picks the kernel (default vs/src/vs/kernel/wasm/kernel.wasm). Prints `<ROW> PASS` or
       `<ROW> FAIL` per row, then `KERNEL-STRUCT-SEAL: <pass>/<rows> PASS`, and exits 0 only when every row passed."""
import hashlib, importlib.util, os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(HERE, "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)

KDIR = os.path.join(L.VS, "src", "vs", "kernel", "wasm")
_G = re.compile(r"\(wasm/global\s+([A-Za-z0-9_-]+)\s+(-?0x[0-9A-Fa-f]+|-?\d+)\s*\)")

def module_globals(fname):
    out = {}
    with open(os.path.join(KDIR, fname), encoding="utf-8") as f:
        for line in f:
            for name, val in _G.findall(line.split(";", 1)[0]): out.setdefault(name, int(val, 0))
    return out

SS = module_globals("sstruct.vs")
T_SSHAPE, T_SSTRUCT = SS["T_SSHAPE"], SS["T_SSTRUCT"]
INT32, F64, BOOL, REF = SS["SS_T_INT32"], SS["SS_T_F64"], SS["SS_T_BOOL"], SS["SS_T_REF"]
SEQ = L.EXTCID_F_SEQ_ALL
ZERO32 = bytes(32)

def sha256(b): return hashlib.sha256(b).digest()

# ── the model ─────────────────────────────────────────────────────────────────────────────────────────────────────────
def shape_digest(sig): return sha256(bytes([T_SSHAPE]) + sig)

class Val:
    """a struct the row built: its kernel block, and what the model needs to recompute its digest"""
    def __init__(self, blk, sig, types, vals): self.blk, self.sig, self.types, self.vals = blk, sig, types, vals

def field_bytes(k, t, v):
    if t == INT32: return struct.pack("<i", v)
    if t == F64: return struct.pack("<d", v) if not isinstance(v, bytes) else v
    if t == BOOL: return bytes([1 if v else 0])
    return model_digest(k, v) if isinstance(v, Val) else L.child_image(k, v)

def model_image(k, s):
    return bytes([T_SSTRUCT]) + shape_digest(s.sig) + b"".join(field_bytes(k, t, v) for t, v in zip(s.types, s.vals))

def model_digest(k, s): return sha256(model_image(k, s))

# ── the builders ──────────────────────────────────────────────────────────────────────────────────────────────────────
def blk(k, n):
    b = k.f("alloc_block", k.f("size_to_class", max(n, 4))); assert b > 0, b
    return b

def shape(k, sig, fields):
    """register the shape of signature sig over fields [(name bytes, type code)] → its id"""
    n = len(fields)
    kb, sg, ko, to = blk(k, 256), blk(k, len(sig)), blk(k, 8 * n), blk(k, 4 * n)
    off, ents = 0, b""
    for name, _t in fields:
        k.write(kb + off, name); ents += struct.pack("<ii", kb + off, len(name)); off += len(name)
    k.write(sg, sig); k.write(ko, ents); k.write(to, b"".join(struct.pack("<i", t) for _n, t in fields))
    s = k.f("shape_register", sg, len(sig), n, ko, to); assert s > 0, s
    return s

def make(k, sh, sig, types, vals):
    """a struct of shape sh, every field written (a float64 given as 8 raw bytes is stored bit for bit)"""
    s = k.f("struct_alloc", sh); assert s > 0, s
    for i, (t, v) in enumerate(zip(types, vals)):
        if t == F64:
            if isinstance(v, bytes): k.f("struct_put_f64", s, i, 0.0); k.write(k.f("struct_field_addr", s, i), v)
            else: k.f("struct_put_f64", s, i, v)
        elif t == REF: k.f("struct_put", s, i, v.blk if isinstance(v, Val) else v)
        else: k.f("struct_put", s, i, int(v))
    return Val(s, sig, types, vals)

def string(k, text):
    b = blk(k, len(text)); k.write(b, text)
    s = k.f("string_create", b, len(text)); assert s > 0, s
    return s

def image_of(k, v):
    """(the 32-B image a fresh slot carries for the block v, the slot's FLAGS): slot_store into a scratch slot"""
    slot = blk(k, L.EXTCID_CORE)
    k.f("slot_store", slot, v)
    c = k.core(slot)
    return c["sha"], c["flags"]

P_SIG, P2_SIG = b"t.kss/P|x:1|y:1", b"t.kss/P2|x:1|y:1"
P_F = [(b"x", INT32), (b"y", INT32)]
PT = [INT32, INT32]

def row(name, bad):
    """prints the row's verdict; bad: [] or the list of what failed. True when it passed"""
    if bad:
        print(f"{name} FAIL", flush=True)
        for b in bad[:12]: print(f"    {b}", flush=True)
        if len(bad) > 12: print(f"    … {len(bad) - 12} more", flush=True)
        return False
    print(f"{name} PASS", flush=True)
    return True

def want(bad, what, got, exp):
    if got != exp:
        show = lambda x: x.hex() if isinstance(x, (bytes, bytearray)) else repr(x)
        bad.append(f"{what}: {show(got)}, not {show(exp)}")

# ── the rows ──────────────────────────────────────────────────────────────────────────────────────────────────────────
def r_shape(k):
    bad = []
    sh = shape(k, P_SIG, P_F)
    want(bad, "the shape record's SHA", k.sha(sh), shape_digest(P_SIG))
    want(bad, "the shape record's tag", k.tag(sh), T_SSHAPE)
    want(bad, "a second registration of the signature", shape(k, P_SIG, P_F), sh)
    sh2 = shape(k, P2_SIG, P_F)
    if sh2 == sh: bad.append("two signatures share a shape record")
    want(bad, "the other signature's SHA", k.sha(sh2), shape_digest(P2_SIG))
    if k.sha(sh2) == k.sha(sh): bad.append("two signatures share a digest")
    return bad

def r_pending(k):
    bad = []
    sh = shape(k, P_SIG, P_F)
    a = make(k, sh, P_SIG, PT, [1, 2])
    want(bad, "a built struct's SHA before any holder images it", k.sha(a.blk), ZERO32)
    want(bad, "its FLAGS", k.flags(a.blk), L.EXTCID_F_ACTIVE)
    want(bad, "field 0", k.f("struct_get", a.blk, 0), 1)
    want(bad, "field 1", k.f("struct_get", a.blk, 1), 2)
    want(bad, "its SHA after the reads", k.sha(a.blk), ZERO32)
    return bad

def r_seal(k):
    bad = []
    sh = shape(k, P_SIG, P_F)
    a = make(k, sh, P_SIG, PT, [1, 2])
    exp = model_digest(k, a)
    img, fl = image_of(k, a.blk)
    want(bad, "the slot's image", img, exp)
    want(bad, "the header's SHA after the first image", k.sha(a.blk), exp)
    want(bad, "the slot's seal-equality bits", fl & SEQ, 0)
    want(bad, "the header's seal-equality bits", k.flags(a.blk) & SEQ, 0)
    if not k.flags(a.blk) & L.EXTCID_F_ACTIVE: bad.append("the seal dropped ACTIVE")
    want(bad, "a second image", image_of(k, a.blk)[0], exp)
    want(bad, "the header's SHA after the second", k.sha(a.blk), exp)
    scratch = blk(k, L.EXTCID_CORE); k.f("eve_child_image", scratch, a.blk)
    want(bad, "eve_child_image", k.read(scratch + L.EXTCID_SHA_OFF, 32), exp)
    want(bad, "the fields after the seal", (k.f("struct_get", a.blk, 0), k.f("struct_get", a.blk, 1)), (1, 2))
    return bad

def r_equal(k):
    bad = []
    sh, sh2 = shape(k, P_SIG, P_F), shape(k, P2_SIG, P_F)
    a, b, c = (make(k, sh, P_SIG, PT, v) for v in ([1, 2], [1, 3], [1, 2]))
    d = make(k, sh2, P2_SIG, PT, [1, 2])
    ia, ib, ic, idd = (image_of(k, x.blk)[0] for x in (a, b, c, d))
    for nm, got, s in (("a", ia, a), ("b", ib, b), ("c", ic, c), ("d (the other type)", idd, d)):
        want(bad, f"the image of {nm}", got, model_digest(k, s))
    if ia != ic: bad.append("equal fields image apart")
    if ia == ib: bad.append("a field apart images alike")
    if ia == idd: bad.append("two types of one field list image alike")
    if ia == ZERO32: bad.append("the image is 32 zero bytes")
    return bad

def r_fields(k):
    bad = []
    sig = b"t.kss/All|b:3|i:1|c:3|d:2|r:4"
    types = [BOOL, INT32, BOOL, F64, REF]
    sh = shape(k, sig, [(b"b", BOOL), (b"i", INT32), (b"c", BOOL), (b"d", F64), (b"r", REF)])
    want(bad, "the field offsets (eve's layout over an 8-B header)",
         [k.f("shape_field_off", sh, i) for i in range(5)], [8, 12, 16, 24, 32])
    want(bad, "the stride", k.f("shape_stride", sh), 96)
    def mk():
        return make(k, sh, sig, types, [True, -7, False, 1.5, k.box(5)])
    clean, dirty = mk(), mk()
    # the alignment gaps and the tail a builder never writes (rule 12: a reused block's stale bytes): poisoned
    for lo, hi in ((9, 12), (17, 24)):
        k.write(dirty.blk + L.EXTCID_OWN + lo, b"\xa5" * (hi - lo))
    exp = sha256(bytes([T_SSTRUCT]) + shape_digest(sig) + b"\x01" + struct.pack("<i", -7) + b"\x00"
                 + struct.pack("<d", 1.5) + L.child_image(k, clean.vals[4]))
    want(bad, "the model's own image of the instance", model_digest(k, clean), exp)
    want(bad, "the clean instance's image", image_of(k, clean.blk)[0], exp)
    img, fl = image_of(k, dirty.blk)
    want(bad, "the instance with poisoned gaps", img, exp)
    want(bad, "its seal-equality bits (an INT32 box and 1.5 raise none)", fl & SEQ, 0)
    return bad

def r_f64(k):
    bad = []
    sig = b"t.kss/F|d:2"
    sh = shape(k, sig, [(b"d", F64)])
    nan = struct.pack("<Q", 0x7FF8000000000000)
    cases = [("1.5", 1.5, 0), ("0.0", 0.0, L.EXTCID_F_DBL), ("-0.0", -0.0, L.EXTCID_F_DBL),
             ("NaN", nan, L.EXTCID_F_DBL), ("+inf", float("inf"), 0), ("-2.5", -2.5, 0)]
    made = {}
    for nm, v, bits in cases:
        s = make(k, sh, sig, [F64], [v]); made[nm] = s
        img, fl = image_of(k, s.blk)
        want(bad, f"the image of {nm}", img, model_digest(k, s))
        want(bad, f"the slot's bits for {nm}", fl & SEQ, bits)
        want(bad, f"the header's bits for {nm}", k.flags(s.blk) & SEQ, bits)
    if image_of(k, made["0.0"].blk)[0] == image_of(k, made["-0.0"].blk)[0]: bad.append("0.0 and -0.0 image alike (the image follows the bits)")
    def veq(x, y): return k.f("eve_val_eq", made[x].blk, made[y].blk)
    want(bad, "eve_val_eq 0.0 / -0.0", veq("0.0", "-0.0"), 1)
    twin = make(k, sh, sig, [F64], [nan])
    want(bad, "eve_val_eq NaN / another NaN", k.f("eve_val_eq", made["NaN"].blk, twin.blk), 0)
    twin15 = make(k, sh, sig, [F64], [1.5])
    want(bad, "eve_val_eq 1.5 / another 1.5", k.f("eve_val_eq", made["1.5"].blk, twin15.blk), 1)
    want(bad, "eve_val_eq 1.5 / -2.5", veq("1.5", "-2.5"), 0)
    zero2 = make(k, sh, sig, [F64], [0.0])
    want(bad, "eve_val_eq 0.0 / another 0.0", k.f("eve_val_eq", made["0.0"].blk, zero2.blk), 1)
    return bad

def r_ref(k):
    bad = []
    psh = shape(k, P_SIG, P_F)
    sig = b"t.kss/Q|a:4|b:4"
    sh = shape(k, sig, [(b"a", REF), (b"b", REF)])
    RT = [REF, REF]
    # scalars and a string
    q1 = make(k, sh, sig, RT, [k.box(1), string(k, b"station")])
    q2 = make(k, sh, sig, RT, [k.box(1), string(k, b"station")])     # equal children, other blocks
    q3 = make(k, sh, sig, RT, [k.box(1), string(k, b"stati0n")])
    i1, f1 = image_of(k, q1.blk)
    want(bad, "an INT32 box and a string", i1, model_digest(k, q1))
    want(bad, "its bits (neither child raises one)", f1 & SEQ, 0)
    want(bad, "equal children built apart", image_of(k, q2.blk)[0], i1)
    if image_of(k, q3.blk)[0] == i1: bad.append("a string apart in one byte images alike")
    want(bad, "eve_val_eq, equal children", k.f("eve_val_eq", q1.blk, q2.blk), 1)
    want(bad, "eve_val_eq, a string apart", k.f("eve_val_eq", q1.blk, q3.blk), 0)
    # another struct in a field: sealed by the parent's seal
    inner = make(k, psh, P_SIG, PT, [1, 2])
    outer = make(k, sh, sig, RT, [inner, k.box(9)])
    io, fo = image_of(k, outer.blk)
    want(bad, "a struct in a field", io, model_digest(k, outer))
    want(bad, "the inner struct's SHA after the outer's seal", k.sha(inner.blk), model_digest(k, inner))
    want(bad, "the outer's bits", fo & SEQ, 0)
    inner2 = make(k, psh, P_SIG, PT, [1, 3])
    outer2 = make(k, sh, sig, RT, [inner2, k.box(9)])
    if image_of(k, outer2.blk)[0] == io: bad.append("an inner struct apart in a field leaves the outer's image alike")
    inner3 = make(k, psh, P_SIG, PT, [1, 2])
    outer3 = make(k, sh, sig, RT, [inner3, k.box(9)])
    want(bad, "an equal inner struct built apart", image_of(k, outer3.blk)[0], io)
    want(bad, "eve_val_eq through the inner struct, equal", k.f("eve_val_eq", outer.blk, outer3.blk), 1)
    want(bad, "eve_val_eq through the inner struct, apart", k.f("eve_val_eq", outer.blk, outer2.blk), 0)
    # a vector root in a field: its own SHA, and XREP gathered
    v = k.f("vec_conj_off", k.f("vec_create"), k.box(7)); assert v > 0, v
    qv = make(k, sh, sig, RT, [v, k.box(0)])
    iv, fv = image_of(k, qv.blk)
    want(bad, "a vector root in a field", iv, model_digest(k, qv))
    want(bad, "the bits a vector root beneath raises", fv & SEQ, L.EXTCID_F_XREP)
    # a reference field naming no block (nil's sentinel, the word 0): 32 zero bytes in the image, and IDENT — a NIL
    # block images as its CID and `=` equates the two, so a seal comparison steps aside and walks
    nil_img = sha256(bytes([T_SSTRUCT]) + shape_digest(sig) + ZERO32 + L.child_image(k, k.box(9)))
    qn = make(k, sh, sig, RT, [0, k.box(9)])
    im, fn = image_of(k, qn.blk)
    want(bad, "a nil reference field: 32 zero bytes in the image", im, nil_img)
    want(bad, "the slot's bits for it: IDENT", fn & SEQ, L.EXTCID_F_IDENT)
    want(bad, "the header's", k.flags(qn.blk) & SEQ, L.EXTCID_F_IDENT)
    prev = k.f("eve_defer_seal_set", 1)
    qd = make(k, sh, sig, RT, [0, k.box(9)])                # the same under the defer flag, which writes no bit
    k.f("eve_defer_seal_set", prev)
    im, fn = image_of(k, qd.blk)
    want(bad, "a nil reference field written under the defer flag", im, nil_img)
    want(bad, "its bits: IDENT all the same", fn & SEQ, L.EXTCID_F_IDENT)
    return bad

def r_defer(k):
    bad = []
    sig = b"t.kss/Q|a:4|b:4"
    sh = shape(k, sig, [(b"a", REF), (b"b", REF)])
    kids = lambda: [k.box(3), string(k, b"deferred child")]
    eager = make(k, sh, sig, [REF, REF], kids())
    prev = k.f("eve_defer_seal_set", 1)
    lazy = make(k, sh, sig, [REF, REF], kids())
    k.f("eve_defer_seal_set", prev)
    a0 = k.f("struct_field_addr", lazy.blk, 0)
    want(bad, "a reference slot written under the defer flag", k.core(a0)["sha"], ZERO32)
    want(bad, "the deferred build's image", image_of(k, lazy.blk)[0], model_digest(k, lazy))
    want(bad, "the eager build's", image_of(k, eager.blk)[0], model_digest(k, lazy))
    want(bad, "the deferred slot after the seal (the fold writes nothing back)", k.core(a0)["sha"], ZERO32)
    # a PENDING struct under a deferred slot: sealed INSIDE the outer's seal walk — a nested seal, with its own stream
    # state (eve.vs _seal_sha0) and its own seal-equality bits (_struct_seal_pending keeps the outer walk's)
    psh = shape(k, P_SIG, P_F)
    fsig = b"t.kss/F|d:2"
    fsh = shape(k, fsig, [(b"d", F64)])
    prev = k.f("eve_defer_seal_set", 1)
    inner = make(k, psh, P_SIG, PT, [4, 5])
    zero = make(k, fsh, fsig, [F64], [0.0])              # raises DBL in its own FLAGS, and so in its holder's
    outer = make(k, sh, sig, [REF, REF], [inner, zero])
    k.f("eve_defer_seal_set", prev)
    want(bad, "an inner struct before its holder is imaged", (k.sha(inner.blk), k.sha(zero.blk)), (ZERO32, ZERO32))
    img, fl = image_of(k, outer.blk)
    want(bad, "a struct over two pending structs in deferred slots", img, model_digest(k, outer))
    want(bad, "the first inner struct, sealed by the fold", k.sha(inner.blk), model_digest(k, inner))
    want(bad, "the second, likewise", k.sha(zero.blk), model_digest(k, zero))
    want(bad, "the holder's bits: the 0.0 beneath raises DBL, nothing else", fl & SEQ, L.EXTCID_F_DBL)
    want(bad, "the first inner struct's bits: none (the nested seal's bits are its own)", k.flags(inner.blk) & SEQ, 0)
    want(bad, "the second's: DBL", k.flags(zero.blk) & SEQ, L.EXTCID_F_DBL)
    return bad

def r_parent(k):
    bad = []
    sh = shape(k, P_SIG, P_F)
    a, b, c = (make(k, sh, P_SIG, PT, v) for v in ([1, 2], [1, 3], [1, 2]))
    va, vb, vc = (k.f("vec_conj_off", k.f("vec_create"), x.blk) for x in (a, b, c))
    for nm, v in (("a", va), ("b", vb), ("c", vc)):
        if v <= 0: return [f"vec_conj_off of {nm} answered {v}"]
        want(bad, f"the vector of {nm}: its SHA against its own image", k.sha(v), sha256(L.image(k, v)[0]))
        if k.flags(v) & L.EXTCID_F_IDENT: bad.append(f"the vector of {nm} carries IDENT")
    if k.sha(va) != k.sha(vc): bad.append("vectors of equal instances seal apart")
    if k.sha(va) == k.sha(vb): bad.append("vectors of instances apart in a field seal alike")
    want(bad, "eve_seal_eq, equal instances", k.f("eve_seal_eq", va, vc, 1), 1)
    want(bad, "eve_seal_eq, a field apart (strict)", k.f("eve_seal_eq", va, vb, 1), 0)
    want(bad, "eve_val_eq, equal instances", k.f("eve_val_eq", va, vc), 1)
    want(bad, "eve_val_eq, a field apart", k.f("eve_val_eq", va, vb), 0)
    return bad

def leaf(k, x):
    return k.read(x + 24, k.ld(x + 16))

def r_key(k):
    bad = []
    sh = shape(k, P_SIG, P_F)
    a, b, c = (make(k, sh, P_SIG, PT, v) for v in ([1, 2], [1, 3], [1, 2]))
    ka, kb, kc = (k.f("tkr", x.blk) for x in (a, b, c))
    for nm, kx in (("a", ka), ("b", kb), ("c", kc)):
        if kx <= 0: return [f"tkr of {nm} answered {kx}"]
    want(bad, "tkr(a)", leaf(k, ka), b"\x04" + model_digest(k, a))
    want(bad, "tkr(b)", leaf(k, kb), b"\x04" + model_digest(k, b))
    want(bad, "tkr(c), equal fields", leaf(k, kc), leaf(k, ka))
    if leaf(k, ka) == leaf(k, kb): bad.append("a field apart keys alike")
    want(bad, "fkr of the equal key: the first interned block", k.f("fkr", kc), a.blk)
    want(bad, "fkr of the other key", k.f("fkr", kb), b.blk)
    return bad

def r_valeq(k):
    bad = []
    sh, sh2 = shape(k, P_SIG, P_F), shape(k, P2_SIG, P_F)
    a, b, c = (make(k, sh, P_SIG, PT, v) for v in ([1, 2], [1, 3], [1, 2]))
    d = make(k, sh2, P2_SIG, PT, [1, 2])
    want(bad, "itself", k.f("eve_val_eq", a.blk, a.blk), 1)
    want(bad, "equal fields", k.f("eve_val_eq", a.blk, c.blk), 1)
    want(bad, "a field apart", k.f("eve_val_eq", a.blk, b.blk), 0)
    want(bad, "another type of the same fields", k.f("eve_val_eq", a.blk, d.blk), 0)
    want(bad, "an INT32 box", k.f("eve_val_eq", a.blk, k.box(1)), 0)
    want(bad, "an INT32 box, reversed", k.f("eve_val_eq", k.box(1), a.blk), 0)
    v = k.f("vec_conj_off", k.f("vec_create"), k.box(1))
    want(bad, "a vector", k.f("eve_val_eq", a.blk, v), 0)
    want(bad, "pending structs stay pending (the walk reads no digest)", (k.sha(a.blk), k.sha(b.blk)), (ZERO32, ZERO32))
    return bad

def r_set(k):
    bad = []
    sh = shape(k, P_SIG, P_F)
    a = make(k, sh, P_SIG, PT, [1, 2])
    ia = image_of(k, a.blk)[0]
    src = blk(k, 8); k.st(src, 9)
    a2 = k.f("struct_set", a.blk, 1, src); assert a2 > 0, a2
    want(bad, "struct_set's copy before any image", k.sha(a2), ZERO32)
    v2 = Val(a2, P_SIG, PT, [1, 9])
    want(bad, "the copy's image", image_of(k, a2)[0], model_digest(k, v2))
    want(bad, "the source's SHA", k.sha(a.blk), ia)
    want(bad, "the source's field", k.f("struct_get", a.blk, 1), 2)
    return bad

def r_guard(k):
    bad = []
    w = L._wasmtime()
    sh = shape(k, P_SIG, P_F)
    fsig = b"t.kss/G|d:2|x:1"
    fsh = shape(k, fsig, [(b"d", F64), (b"x", INT32)])
    a = make(k, sh, P_SIG, PT, [1, 2])
    g = make(k, fsh, fsig, [F64, INT32], [1.5, 4])
    k.f("struct_put", a.blk, 1, 5); a.vals[1] = 5          # a write before any seal is the builder's
    want(bad, "a write before the seal", k.f("struct_get", a.blk, 1), 5)
    image_of(k, a.blk); image_of(k, g.blk)
    src = blk(k, 8); k.st(src, 77)
    for nm, call in (("struct_put", lambda: k.f("struct_put", a.blk, 0, 9)),
                     ("struct_put_f64", lambda: k.f("struct_put_f64", g.blk, 0, 2.5)),
                     ("struct_set_mut", lambda: k.f("struct_set_mut", a.blk, 0, src))):
        try:
            call(); bad.append(f"{nm} into a sealed struct did not trap")
        except (w.Trap, w.WasmtimeError):
            pass
    want(bad, "the sealed struct's fields", (k.f("struct_get", a.blk, 0), k.f("struct_get", a.blk, 1)), (1, 5))
    want(bad, "its SHA", k.sha(a.blk), model_digest(k, a))
    return bad

ROWS = {"SHAPE": r_shape, "PENDING": r_pending, "SEAL": r_seal, "EQUAL": r_equal, "FIELDS": r_fields, "F64": r_f64,
        "REF": r_ref, "DEFER": r_defer, "PARENT": r_parent, "KEY": r_key, "VALEQ": r_valeq, "SET": r_set, "GUARD": r_guard}

def main(argv):
    names = [a.upper() for a in argv] or list(ROWS)
    for n in names:
        if n not in ROWS: print(f"unknown row {n}; rows: {' '.join(ROWS)}"); return 2
    print(f"kernel {L.KERNEL_WASM} sha256 {hashlib.sha256(open(L.KERNEL_WASM, 'rb').read()).hexdigest()[:16]}", flush=True)
    passed = 0
    for n in names:
        k = L.fresh()
        try: ok = row(n, ROWS[n](k))
        except Exception as e: ok = row(n, [f"raised {type(e).__name__}: {e}"])
        passed += 1 if ok else 0
    print(f"KERNEL-STRUCT-SEAL: {passed}/{len(names)} PASS", flush=True)
    return 0 if passed == len(names) else 1

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
