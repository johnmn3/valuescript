#!/usr/bin/env python3
"""kernel_flags_ks.py — A BLOCK'S ATOMIC HEADER WORDS UNDER THE KEYSTREAM (lane M struct-defect, 2026-11-16), by direct
kernel calls. Tooling, not product code: python3 -I, the published `wasmtime` package and v3_layout.py's kernel loader.

The K1 build lowers every plain load, store and copy of a block's bytes to a keystream-translating shim (ks.vs); an
ATOMIC access is never lowered, so an atomic word inside a block must be read and written through ks_atomic_load32 /
ks_atomic_cas32 / ks_atomic_load64 / ks_atomic_store64, or it reads and writes CIPHERTEXT while every plain reader of
the same word reads the translated view. Two header words are atomic: FLAGS (the seal-equality bits, eve.vs
_seal_bits_store; the attestation claims, attest.vs _ats_claim; eve_hdr_flags) and the SHA field's first word (THE
STRUCT SEAL's pending / published signal, eve.vs _struct_sealed and _struct_seal_pending).

MEASURED before the change (valuescript e62199fce, kernel.wasm 950b8a43…, the keystream ON —
docs/vs-flat-analysis/spikes/struct-defect/probes/ksbits.log and ksattest.log): 1 of 24 vector roots carried the
seal-equality bits its content raises, and eve_seal_eq answered 1 (sealed alike, no walk) for two [0.0] roots;
seal_block_attested left the claimed FLAGS on 0 of 24 records, refused some with -1, and 11 of 24 pairs of equal
vectors attested in two different epochs sealed ALIKE; root_stamp left its FLAGS on 0 of 24 roots; eve_hdr_flags read
the plain FLAGS on 0 of 24. With the keystream OFF every one of those was 24 of 24. So on that kernel the three
rows below pass OFF and fail ON; STRUCT fails in both (there was no struct seal).

Every row runs twice, the keystream OFF and ON, in a fresh kernel instance each; every read and write of a block's
bytes here goes through the kernel's own translating accessors (ks_load8 / ks_load32 / ks_store8 / …), which are the
plain view in both modes.

  BITS    a vector root of one double 0.0 carries ACTIVE | DBL | ALIAS and one of an INT32 ACTIVE alone, 24 roots each;
          eve_seal_eq answers -1 (walk) for two equal [0.0] roots and 1 for two equal INT32 roots
  ATTEST  seal_block_attested: rc 0, FLAGS ACTIVE | EXT | ATTESTED | HAS_EPOCH | HAS_SPEC_ID, eve_hdr_flags reads
          them, eve_seal_verify 1, and two equal vectors attested in two epochs seal APART — 24 pairs
  STAMP   root_stamp: rc 0, FLAGS ACTIVE | EXT | HAS_EPOCH | HAS_SPEC_ID | HAS_PREV — 24 roots
  STRUCT  THE STRUCT SEAL: the shape record's digest; a built struct pending; the first holder's image is
          SHA-256([0x1A] ‖ digest(shape) ‖ fields) in the slot and the header, published once; equal fields alike, a
          field apart or another type apart; a 0.0 float64 field raises DBL; a struct in a reference field; vector
          roots of structs under eve_seal_eq; the map key [4][digest]; eve_val_eq; a write after the seal traps

usage: python3 -I vs/test/core-census/kernel_flags_ks.py [ROW…]   (default: all)
       V3_KERNEL=<kernel.wasm> picks the kernel. Prints `<ROW>/<OFF|ON> PASS` or `FAIL` per run, then
       `KERNEL-FLAGS-KS: <pass>/<runs> PASS`, and exits 0 only when every run passed."""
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
FLOAT64_CID = bytes([0xF6] * 8 + [0xF4] * 8)
TRIALS = 24

def sha256(b): return hashlib.sha256(b).digest()

class View:
    """a kernel instance and the plain view of its blocks: the keystream ON or OFF, every byte through the kernel's
    own translating accessors"""
    def __init__(self, ks_on):
        self.k = L.fresh(); self.f = self.k.f
        if ks_on:
            key = self.f("alloc_block", 3)
            self.put(key, b"0123456789abcdef0123456789abcdef")
            rc = self.f("ks_enable", key); self.f("ks_sync")
            assert rc == 1 and self.f("ks_enabled") == 1, f"ks_enable answered {rc}"
    def put(self, off, data):
        for i, c in enumerate(data): self.f("ks_store8", off + i, c)
    def get(self, off, n): return bytes(self.f("ks_load8", off + i) & 255 for i in range(n))
    def u32(self, off): return self.f("ks_load32", off) & 0xFFFFFFFF
    def flags(self, b): return self.u32(b + L.EXTCID_FLAGS_OFF)
    def sha(self, b): return self.get(b + L.EXTCID_SHA_OFF, L.EXTCID_SHA_SIZE)
    def blk(self, n):
        b = self.f("alloc_block", self.f("size_to_class", max(n, 4))); assert b > 0, b
        return b
    def ibox(self, v):
        b = self.f("alloc_block", 3); self.f("eve_int32_cid", b); self.f("ks_store32", b + 16, v)
        return b
    def fbox(self, v):
        b = self.f("alloc_block", 3); self.put(b, FLOAT64_CID)
        self.f("ks_store64", b + 16, struct.unpack("<q", struct.pack("<d", v))[0])
        return b
    def vec1(self, x):
        v = self.f("vec_conj_off", self.f("vec_create"), x); assert v > 0, v
        return v

def want(bad, what, got, exp):
    if got != exp:
        show = lambda x: x.hex() if isinstance(x, (bytes, bytearray)) else repr(x)
        bad.append(f"{what}: {show(got)}, not {show(exp)}")

def tally(bad, what, got, exp):
    """got: one value per trial; every one must be exp"""
    wrong = [g for g in got if g != exp]
    if wrong:
        seen = sorted({(hex(g) if isinstance(g, int) and g > 9 else repr(g)) for g in wrong})
        bad.append(f"{what}: {len(got) - len(wrong)} of {len(got)} right (expected {hex(exp) if isinstance(exp, int) and exp > 9 else exp!r}; saw {', '.join(seen[:8])})")

# ── the rows ──────────────────────────────────────────────────────────────────────────────────────────────────────────
def r_bits(V):
    bad, fz, fi, ez, ei = [], [], [], [], []
    for _ in range(TRIALS):
        vz, vi = V.vec1(V.fbox(0.0)), V.vec1(V.ibox(7))
        fz.append(V.flags(vz) & 0xFFF); fi.append(V.flags(vi) & 0xFFF)
        ez.append(V.f("eve_seal_eq", vz, V.vec1(V.fbox(0.0)), 1)); ei.append(V.f("eve_seal_eq", vi, V.vec1(V.ibox(7)), 1))
    tally(bad, "FLAGS of a [0.0] root", fz, L.EXTCID_F_ACTIVE | L.EXTCID_F_DBL | L.EXTCID_F_ALIAS)
    tally(bad, "FLAGS of an [INT32] root", fi, L.EXTCID_F_ACTIVE)
    tally(bad, "eve_seal_eq of two equal [0.0] roots (DBL beneath: walk)", ez, -1)
    tally(bad, "eve_seal_eq of two equal [INT32] roots", ei, 1)
    return bad

def _record(V, epoch):
    c = V.blk(128); V.put(c, struct.pack("<Q", epoch) + bytes(120))
    return c

def r_attest(V):
    bad, rcs, fl, hf, apart, ver = [], [], [], [], [], []
    exp = L.EXTCID_F_ACTIVE | L.EXTCID_F_EXT | L.EXTCID_F_ATTESTED | L.EXTCID_F_HAS_EPOCH | L.EXTCID_F_HAS_SPEC_ID
    for _ in range(TRIALS):
        r1, r2 = V.vec1(V.ibox(7)), V.vec1(V.ibox(7))
        rcs.append((V.f("seal_block_attested", r1, _record(V, 5), 0), V.f("seal_block_attested", r2, _record(V, 6), 0)))
        fl.append(V.flags(r1) & 0xFFF); hf.append(V.f("eve_hdr_flags", r1) & 0xFFF)
        apart.append(V.sha(r1) != V.sha(r2)); ver.append(V.f("eve_seal_verify", r1))
    tally(bad, "seal_block_attested's answers for the pair", rcs, (0, 0))
    tally(bad, "FLAGS of an attested record", fl, exp)
    tally(bad, "eve_hdr_flags of it", hf, exp)
    tally(bad, "two equal vectors attested in two epochs seal apart", apart, True)
    tally(bad, "eve_seal_verify of the record", ver, 1)
    return bad

def r_stamp(V):
    bad, rcs, fl = [], [], []
    exp = L.EXTCID_F_ACTIVE | L.EXTCID_F_EXT | L.EXTCID_F_HAS_EPOCH | L.EXTCID_F_HAS_SPEC_ID | L.EXTCID_F_HAS_PREV
    for _ in range(TRIALS):
        r = V.vec1(V.ibox(7))
        sp = V.blk(64); V.put(sp, bytes(range(48)))
        rcs.append(V.f("root_stamp", r, 0, 9, sp, sp + 32)); fl.append(V.flags(r) & 0xFFF)
    tally(bad, "root_stamp's answer", rcs, 0)
    tally(bad, "FLAGS of a stamped root", fl, exp)
    return bad

# the struct seal's model (kernel_struct_seal.py's, over the fields this row stores)
def shape_digest(sig): return sha256(bytes([T_SSHAPE]) + sig)

class Val:
    def __init__(self, blk, sig, types, vals): self.blk, self.sig, self.types, self.vals = blk, sig, types, vals

def field_bytes(t, v):
    if t == INT32: return struct.pack("<i", v)
    if t == F64: return struct.pack("<d", v)
    if t == BOOL: return bytes([1 if v else 0])
    assert isinstance(v, Val), "this row stores structs alone in a reference field"
    return digest(v)

def digest(s):
    return sha256(bytes([T_SSTRUCT]) + shape_digest(s.sig) + b"".join(field_bytes(t, v) for t, v in zip(s.types, s.vals)))

def shape(V, sig, fields):
    n = len(fields)
    kb, sg, ko, to = V.blk(256), V.blk(len(sig)), V.blk(8 * n), V.blk(4 * n)
    off, ents = 0, b""
    for name, _t in fields:
        V.put(kb + off, name); ents += struct.pack("<ii", kb + off, len(name)); off += len(name)
    V.put(sg, sig); V.put(ko, ents); V.put(to, b"".join(struct.pack("<i", t) for _n, t in fields))
    s = V.f("shape_register", sg, len(sig), n, ko, to); assert s > 0, s
    return s

def make(V, sh, sig, types, vals):
    s = V.f("struct_alloc", sh); assert s > 0, s
    for i, (t, v) in enumerate(zip(types, vals)):
        if t == F64: V.f("struct_put_f64", s, i, v)
        elif t == REF: V.f("struct_put", s, i, v.blk)
        else: V.f("struct_put", s, i, int(v))
    return Val(s, sig, types, vals)

def image_of(V, b):
    slot = V.blk(L.EXTCID_CORE)
    V.f("slot_store", slot, b)
    return V.get(slot + L.EXTCID_SHA_OFF, L.EXTCID_SHA_SIZE), V.flags(slot)

def r_struct(V):
    bad = []
    w = L._wasmtime()
    P_SIG, P2_SIG = b"t.kfk/P|x:1|y:1", b"t.kfk/P2|x:1|y:1"
    P_F, PT = [(b"x", INT32), (b"y", INT32)], [INT32, INT32]
    sh, sh2 = shape(V, P_SIG, P_F), shape(V, P2_SIG, P_F)
    want(bad, "the shape record's SHA", V.sha(sh), shape_digest(P_SIG))
    want(bad, "the other shape's SHA", V.sha(sh2), shape_digest(P2_SIG))
    a, b, c = (make(V, sh, P_SIG, PT, v) for v in ([1, 2], [1, 3], [1, 2]))
    d = make(V, sh2, P2_SIG, PT, [1, 2])
    want(bad, "a built struct's SHA before any holder images it", V.sha(a.blk), ZERO32)
    want(bad, "its FLAGS", V.flags(a.blk) & 0xFFF, L.EXTCID_F_ACTIVE)
    want(bad, "eve_val_eq of two pending structs, equal fields", V.f("eve_val_eq", a.blk, c.blk), 1)
    want(bad, "eve_val_eq, a field apart", V.f("eve_val_eq", a.blk, b.blk), 0)
    want(bad, "eve_val_eq, another type", V.f("eve_val_eq", a.blk, d.blk), 0)
    want(bad, "still pending after the walk", V.sha(a.blk), ZERO32)
    ia, fa = image_of(V, a.blk)
    want(bad, "the slot's image", ia, digest(a))
    want(bad, "the header's SHA after the first image", V.sha(a.blk), digest(a))
    want(bad, "the slot's seal-equality bits", fa & SEQ, 0)
    want(bad, "the header's FLAGS after the seal", V.flags(a.blk) & 0xFFF, L.EXTCID_F_ACTIVE)
    want(bad, "a second image", image_of(V, a.blk)[0], digest(a))
    want(bad, "the fields after the seal", (V.f("struct_get", a.blk, 0), V.f("struct_get", a.blk, 1)), (1, 2))
    ib, ic, idd = (image_of(V, x.blk)[0] for x in (b, c, d))
    want(bad, "the image of a field apart", ib, digest(b))
    want(bad, "the image of equal fields built apart", ic, ia)
    want(bad, "the image of the other type", idd, digest(d))
    if len({ia, ib, idd}) != 3: bad.append("a field apart or another type images alike")
    # a float64 field: its bits are its image; 0.0 raises DBL in the slot and in the header, 1.5 raises nothing
    fsig = b"t.kfk/F|d:2|ok:3"
    fsh = shape(V, fsig, [(b"d", F64), (b"ok", BOOL)])
    for v, bits in ((1.5, 0), (0.0, L.EXTCID_F_DBL)):
        s = make(V, fsh, fsig, [F64, BOOL], [v, True])
        img, fl = image_of(V, s.blk)
        want(bad, f"the image of a float64 field {v}", img, digest(s))
        want(bad, f"the slot's bits for {v}", fl & SEQ, bits)
        want(bad, f"the header's bits for {v}", V.flags(s.blk) & SEQ, bits)
    # a struct in a reference field: sealed by its holder's seal
    qsig = b"t.kfk/Q|a:4|n:1"
    qsh = shape(V, qsig, [(b"a", REF), (b"n", INT32)])
    inner = make(V, sh, P_SIG, PT, [7, 8])
    outer = make(V, qsh, qsig, [REF, INT32], [inner, 9])
    want(bad, "a struct in a reference field", image_of(V, outer.blk)[0], digest(outer))
    want(bad, "the inner struct's SHA after the outer's seal", V.sha(inner.blk), digest(inner))
    outer2 = make(V, qsh, qsig, [REF, INT32], [make(V, sh, P_SIG, PT, [7, 8]), 9])
    want(bad, "an equal inner struct built apart", image_of(V, outer2.blk)[0], digest(outer))
    want(bad, "eve_val_eq through the inner struct", V.f("eve_val_eq", outer.blk, outer2.blk), 1)
    # holders: vector roots
    va, vb, vc = V.vec1(a.blk), V.vec1(b.blk), V.vec1(c.blk)
    if V.sha(va) != V.sha(vc): bad.append("vector roots of equal instances seal apart")
    if V.sha(va) == V.sha(vb): bad.append("vector roots of instances apart in a field seal alike")
    want(bad, "eve_seal_eq of the equal roots", V.f("eve_seal_eq", va, vc, 1), 1)
    want(bad, "eve_seal_eq of the roots a field apart", V.f("eve_seal_eq", va, vb, 1), 0)
    for nm, v in (("a", va), ("b", vb)):
        if V.flags(v) & L.EXTCID_F_IDENT: bad.append(f"the vector root of {nm} carries IDENT")
    # the map key
    ka, kb, kc = (V.f("tkr", x.blk) for x in (a, b, c))
    leaf = lambda x: V.get(x + 24, V.u32(x + 16)) if x > 0 else b""
    want(bad, "tkr(a)", leaf(ka), b"\x04" + digest(a))
    want(bad, "tkr(c), equal fields", leaf(kc), leaf(ka))
    want(bad, "tkr(b)", leaf(kb), b"\x04" + digest(b))
    # a write after the seal
    try:
        V.f("struct_put", a.blk, 0, 99); bad.append("struct_put into a sealed struct did not trap")
    except (w.Trap, w.WasmtimeError):
        pass
    want(bad, "the sealed struct's field after the refused write", V.f("struct_get", a.blk, 0), 1)
    want(bad, "its SHA", V.sha(a.blk), digest(a))
    return bad

ROWS = {"BITS": r_bits, "ATTEST": r_attest, "STAMP": r_stamp, "STRUCT": r_struct}

def main(argv):
    names = [a.upper() for a in argv] or list(ROWS)
    for n in names:
        if n not in ROWS: print(f"unknown row {n}; rows: {' '.join(ROWS)}"); return 2
    print(f"kernel {L.KERNEL_WASM} sha256 {hashlib.sha256(open(L.KERNEL_WASM, 'rb').read()).hexdigest()[:16]}", flush=True)
    passed = runs = 0
    for n in names:
        for on in (0, 1):
            runs += 1; label = f"{n}/{'ON' if on else 'OFF'}"
            try: bad = ROWS[n](View(on))
            except Exception as e: bad = [f"raised {type(e).__name__}: {e}"]
            if bad:
                print(f"{label} FAIL", flush=True)
                for b in bad[:12]: print(f"    {b}", flush=True)
                if len(bad) > 12: print(f"    … {len(bad) - 12} more", flush=True)
            else:
                print(f"{label} PASS", flush=True); passed += 1
    print(f"KERNEL-FLAGS-KS: {passed}/{runs} PASS", flush=True)
    return 0 if passed == runs else 1

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
