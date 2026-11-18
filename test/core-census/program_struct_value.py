#!/usr/bin/env python3
"""program_struct_value.py <program-runtime.wasm> [<runtime.wasm>] — THE STRUCT AS A VALUE in the program runtime
(lane M struct-defect, 2026-11-16), by direct calls. Tooling, not product code: python3 -I, the published `wasmtime`
package and v3_layout.py's kernel loader.

A fixed-layout deftype instance is one kernel struct block (sstruct.vs). The program runtime
(src/vs/kernel/wasm/program_runtime.vs) reads it as a value in three places: `=` ($eqv_m → $sst_eq: one type, then
field by field), `hash` ($wide_of → $wide_struct: the type's digest and the fields' hashes) and the map key
($k7tokey → $sst_canon → the kernel's `tkr` over the struct's digest). This drives those three through the module's own
exported entry points — `prog:values-equal`, `prog:vs.core/num-equals/2`, `prog:hash`, `prog:vs.core/rt-map-assoc`,
`k7hmget`, `k7cnt` — on struct blocks built by the kernel calls the constructor makes (shape_register, struct_alloc,
struct_put, struct_put_f64), with no link and no compiled program: the module is instantiated over the kernel's shared
memory exactly as test/ks-route/ks_route_direct.py binds it (kernel/* the kernel's exports, runtime/* the real
runtime.wasm's, every other import a stub that raises naming itself — no row reaches one).

<program-runtime.wasm> is the K1 emit of src/vs/kernel/wasm/program_runtime.vs, assembled — what
`scripts/dsl-port-gate program-runtime` leaves at .work/dsl-port-gate/program-runtime/dsl.wasm (the default here).
V3_KERNEL=<kernel.wasm> picks the kernel (default src/vs/kernel/wasm/kernel.wasm); <runtime.wasm> defaults to the
committed src/vs/kernel/wasm/runtime.wasm.

MEASURED before the change (kernel.wasm 950b8a43… with 77ebaa7a8's program runtime, emitted the same way): CONTROL
passes and EQ, HASH and KEY fail — `=` and `hash` went by the block's address, and a struct key by its address.

  CONTROL  values the change does not touch: numbers, strings and vectors under `=` and `hash`, a map keyed by a
           number, a string and a vector — the harness's own soundness, green before and after
  EQ       `=`: itself; equal fields built apart; a field apart; another type of the same fields; an instance against
           a number, a string, a vector, nil (both orders); float64 fields (0.0 = -0.0, NaN equals nothing); reference
           fields (a string, a number, a vector, another instance, nil's two forms); vectors holding instances; the
           strict mode (num-equals); and no digest is made by any of it
  HASH     `hash`: equal fields alike, a field apart and another type apart; float64 and reference fields; vectors
           holding instances; the same number in a second kernel instance (another salt, other addresses)
  KEY      a map keyed by an instance: found by an equal instance built apart, missed by a field apart and by another
           type; a second equal key replaces the first; 0.0 / -0.0 one key; nil's two forms one key; a vector holding
           an instance as a key; the key made the kernel seal the instance with the digest the format gives it

Prints `<ROW> PASS` or `<ROW> FAIL` per row, then `PROGRAM-STRUCT-VALUE: <pass>/<rows> PASS`; exits 0 only when every
row passed."""
import hashlib, importlib.util, os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))
_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(HERE, "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)
w = L._wasmtime()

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
ZERO32 = bytes(32)
# a program value's typekey, the i32 at +0 of its block (program_runtime.vs $numk, $box_bool)
TK_INT32, TK_TRUE, TK_FALSE = -791621423, -1414812757, -2004318072

def sha256(b): return hashlib.sha256(b).digest()

def boom(name):
    def f(*_a): raise RuntimeError("stub called: " + name)
    return f

class World:
    """one kernel instance, runtime.wasm and the program runtime over its memory"""
    def __init__(self, eng, kmod, rmod, pmod):
        k = self.k = L.Kern(engine=eng, module=kmod)
        k.set_salt(); assert k.f("eve_bootstrap") == 1
        if k.has("alloc_set_current_thread_id"): k.f("alloc_set_current_thread_id", 1)
        kx = {e.name: k.ex[e.name] for e in kmod.exports}
        self.missing = []
        # runtime.wasm as the bake binds it: each function import the kernel export of its name, host.* a trap stub
        args = []
        for imp in rmod.imports:
            if imp.module == "env" and imp.name == "memory": args.append(k.mem)
            elif imp.name in kx: args.append(kx[imp.name])
            else:
                if imp.module != "host": self.missing.append(imp.module + "/" + imp.name)
                args.append(w.Func(k.store, imp.type, boom(imp.module + "/" + imp.name)))
        rx = w.Instance(k.store, rmod, args).exports(k.store)
        self.R = {e.name: rx[e.name] for e in rmod.exports}
        args = []
        for imp in pmod.imports:
            if imp.module == "env" and imp.name == "memory": args.append(k.mem); continue
            src = {"kernel": kx, "runtime": self.R}.get(imp.module)
            if src is not None and imp.name in src: args.append(src[imp.name]); continue
            if imp.module in ("kernel", "runtime"): self.missing.append(imp.module + "/" + imp.name)
            args.append(w.Func(k.store, imp.type, boom(imp.module + "/" + imp.name)))
        px = w.Instance(k.store, pmod, args).exports(k.store)
        self.P = {e.name: px[e.name] for e in pmod.exports}
    def p(self, name, *a): return self.P[name](self.k.store, *a)
    # the readers under test
    def truth(self, r):
        tk = self.k.ld(r) if r >= 65536 else None
        return True if tk == TK_TRUE else False if tk == TK_FALSE else f"not a BOOL box ({r})"
    def num(self, r):
        if 0 <= r < 65536: return r
        assert self.k.ld(r) == TK_INT32, f"not an INT32 box ({r})"
        return self.k.ld(r + 16)
    def eq(self, a, b): return self.truth(self.p("prog:values-equal", a, b))
    def eqs(self, a, b): return self.truth(self.p("prog:vs.core/num-equals/2", a, b))
    def hash(self, x): return self.num(self.p("prog:hash", x))
    def hmap(self): return self.p("prog:hash-map/0")
    def assoc(self, m, key, v): return self.p("prog:vs.core/rt-map-assoc", m, key, v)
    def get(self, m, key, nf): return self.p("k7hmget", m, key, nf)
    def count(self, m): return self.num(self.p("k7cnt", m))
    # the builders: the kernel calls a constructor makes
    def blk(self, n):
        b = self.k.f("alloc_block", self.k.f("size_to_class", max(n, 4))); assert b > 0, b
        return b
    def box(self, v): return self.k.box(v)
    def string(self, text):
        b = self.blk(len(text)); self.k.write(b, text)
        s = self.k.f("string_create", b, len(text)); assert s > 0, s
        return s
    def vec(self, *xs):
        v = self.k.f("vec_create")
        for x in xs: v = self.k.f("vec_conj_off", v, x); assert v > 0, v
        return v
    def nilbox(self):
        b = self.R["runtime_box_nil"](self.k.store, 0); assert b > 0 and self.k.f("eve_is_nil", b), b
        return b
    def shape(self, sig, fields):
        k, n = self.k, len(fields)
        kb, sg, ko, to = self.blk(256), self.blk(len(sig)), self.blk(8 * n), self.blk(4 * n)
        off, ents = 0, b""
        for name, _t in fields:
            k.write(kb + off, name); ents += struct.pack("<ii", kb + off, len(name)); off += len(name)
        k.write(sg, sig); k.write(ko, ents); k.write(to, b"".join(struct.pack("<i", t) for _n, t in fields))
        s = k.f("shape_register", sg, len(sig), n, ko, to); assert s > 0, s
        return s
    def make(self, sh, types, vals):
        k = self.k
        s = k.f("struct_alloc", sh); assert s > 0, s
        for i, (t, v) in enumerate(zip(types, vals)):
            if t == F64:
                if isinstance(v, bytes): k.f("struct_put_f64", s, i, 0.0); k.write(k.f("struct_field_addr", s, i), v)
                else: k.f("struct_put_f64", s, i, v)
            else: k.f("struct_put", s, i, int(v))
        return s

P_SIG, P2_SIG = b"t.psv/P|x:1|y:1", b"t.psv/P2|x:1|y:1"
P_F, PT = [(b"x", INT32), (b"y", INT32)], [INT32, INT32]
F_SIG, F_F = b"t.psv/F|d:2", [(b"d", F64)]
Q_SIG, Q_F, QT = b"t.psv/Q|a:4|b:4", [(b"a", REF), (b"b", REF)], [REF, REF]
NAN = struct.pack("<Q", 0x7FF8000000000000)

def want(bad, what, got, exp):
    if got != exp:
        show = lambda x: x.hex() if isinstance(x, (bytes, bytearray)) else repr(x)
        bad.append(f"{what}: {show(got)}, not {show(exp)}")

def apart(bad, what, a, b):
    if a == b: bad.append(f"{what}: alike ({a!r})")

# ── the rows ──────────────────────────────────────────────────────────────────────────────────────────────────────────
def r_control(W):
    bad = []
    want(bad, "(= 7 7), two boxes", W.eq(W.box(7), W.box(7)), True)
    want(bad, "(= 7 8)", W.eq(W.box(7), W.box(8)), False)
    want(bad, '(= "ab" "ab"), two blocks', W.eq(W.string(b"ab"), W.string(b"ab")), True)
    want(bad, '(= "ab" "ac")', W.eq(W.string(b"ab"), W.string(b"ac")), False)
    want(bad, "(= [1 2] [1 2]), two roots", W.eq(W.vec(W.box(1), W.box(2)), W.vec(W.box(1), W.box(2))), True)
    want(bad, "(= [1 2] [1 3])", W.eq(W.vec(W.box(1), W.box(2)), W.vec(W.box(1), W.box(3))), False)
    want(bad, "(= (hash 7) (hash 7))", W.hash(W.box(7)), W.hash(W.box(7)))
    want(bad, "(= (hash [1 2]) (hash [1 2]))", W.hash(W.vec(W.box(1), W.box(2))), W.hash(W.vec(W.box(1), W.box(2))))
    apart(bad, "(hash [1 2]) and (hash [1 3])", W.hash(W.vec(W.box(1), W.box(2))), W.hash(W.vec(W.box(1), W.box(3))))
    nf, v1, v2, v3 = W.box(-1), W.box(101), W.box(102), W.box(103)
    m = W.assoc(W.assoc(W.assoc(W.hmap(), W.box(7), v1), W.string(b"key"), v2), W.vec(W.box(1), W.box(2)), v3)
    want(bad, "a map of three keys counts", W.count(m), 3)
    want(bad, "a number key", W.get(m, W.box(7), nf), v1)
    want(bad, "a string key built apart", W.get(m, W.string(b"key"), nf), v2)
    want(bad, "a vector key built apart", W.get(m, W.vec(W.box(1), W.box(2)), nf), v3)
    want(bad, "a vector key apart in an element", W.get(m, W.vec(W.box(1), W.box(3)), nf), nf)
    return bad

def r_eq(W):
    bad, k = [], W.k
    sh, sh2, fsh, qsh = W.shape(P_SIG, P_F), W.shape(P2_SIG, P_F), W.shape(F_SIG, F_F), W.shape(Q_SIG, Q_F)
    a, b, c, d = W.make(sh, PT, [1, 2]), W.make(sh, PT, [1, 3]), W.make(sh, PT, [1, 2]), W.make(sh2, PT, [1, 2])
    want(bad, "(= a a)", W.eq(a, a), True)
    want(bad, "equal fields, built apart", W.eq(a, c), True)
    want(bad, "a field apart", W.eq(a, b), False)
    want(bad, "another type of the same fields", W.eq(a, d), False)
    for nm, x in (("an INT32 box", W.box(1)), ("a string", W.string(b"x")), ("a vector", W.vec(W.box(1), W.box(2))), ("nil", 0)):
        want(bad, f"an instance against {nm}", W.eq(a, x), False)
        want(bad, f"{nm} against an instance", W.eq(x, a), False)
    want(bad, "strict: equal fields", W.eqs(a, c), True)
    want(bad, "strict: a field apart", W.eqs(a, b), False)
    f = lambda v: W.make(fsh, [F64], [v])
    want(bad, "float64 1.5 / 1.5", W.eq(f(1.5), f(1.5)), True)
    want(bad, "float64 1.5 / 2.5", W.eq(f(1.5), f(2.5)), False)
    want(bad, "float64 0.0 / -0.0", W.eq(f(0.0), f(-0.0)), True)
    want(bad, "float64 NaN / NaN", W.eq(f(NAN), f(NAN)), False)
    q = lambda x, y: W.make(qsh, QT, [x, y])
    want(bad, "reference fields: a string and a number built apart", W.eq(q(W.string(b"station"), W.box(1)), q(W.string(b"station"), W.box(1))), True)
    want(bad, "a string field apart in a byte", W.eq(q(W.string(b"station"), W.box(1)), q(W.string(b"stati0n"), W.box(1))), False)
    want(bad, "a number field apart", W.eq(q(W.string(b"station"), W.box(1)), q(W.string(b"station"), W.box(2))), False)
    want(bad, "a vector field, equal", W.eq(q(W.vec(W.box(7)), 0), q(W.vec(W.box(7)), 0)), True)
    want(bad, "a vector field apart", W.eq(q(W.vec(W.box(7)), 0), q(W.vec(W.box(8)), 0)), False)
    want(bad, "an instance in a field, equal", W.eq(q(W.make(sh, PT, [1, 2]), W.box(9)), q(W.make(sh, PT, [1, 2]), W.box(9))), True)
    want(bad, "an instance in a field, apart", W.eq(q(W.make(sh, PT, [1, 2]), W.box(9)), q(W.make(sh, PT, [1, 3]), W.box(9))), False)
    want(bad, "a nil field in nil's two forms", W.eq(q(0, W.box(9)), q(W.nilbox(), W.box(9))), True)
    want(bad, "a nil field against a value", W.eq(q(0, W.box(9)), q(W.box(0), W.box(9))), False)
    want(bad, "no digest was made by any `=` above", (k.sha(a), k.sha(b), k.sha(c), k.sha(d)), (ZERO32,) * 4)
    va, vb, vc = W.vec(a), W.vec(b), W.vec(c)
    want(bad, "(= [a] [c])", W.eq(va, vc), True)
    want(bad, "(= [a] [b])", W.eq(va, vb), False)
    want(bad, "(= [a] [d]), another type", W.eq(va, W.vec(d)), False)
    want(bad, "(= [1 a] [1 c])", W.eq(W.vec(W.box(1), a), W.vec(W.box(1), c)), True)
    return bad

def r_hash(W):
    bad = []
    sh, sh2, fsh, qsh = W.shape(P_SIG, P_F), W.shape(P2_SIG, P_F), W.shape(F_SIG, F_F), W.shape(Q_SIG, Q_F)
    a, b, c, d = W.make(sh, PT, [1, 2]), W.make(sh, PT, [1, 3]), W.make(sh, PT, [1, 2]), W.make(sh2, PT, [1, 2])
    want(bad, "(hash a) twice", W.hash(a), W.hash(a))
    want(bad, "equal fields built apart", W.hash(c), W.hash(a))
    apart(bad, "a field apart", W.hash(a), W.hash(b))
    apart(bad, "another type of the same fields", W.hash(a), W.hash(d))
    apart(bad, "the fields in the other order", W.hash(W.make(sh, PT, [2, 1])), W.hash(a))
    f = lambda v: W.make(fsh, [F64], [v])
    want(bad, "float64 1.5 / 1.5", W.hash(f(1.5)), W.hash(f(1.5)))
    apart(bad, "float64 1.5 / 2.5", W.hash(f(1.5)), W.hash(f(2.5)))
    want(bad, "float64 NaN / NaN (one canonical NaN)", W.hash(f(NAN)), W.hash(f(struct.pack("<Q", 0x7FF8000000000001))))
    q = lambda x, y: W.make(qsh, QT, [x, y])
    want(bad, "reference fields built apart", W.hash(q(W.string(b"station"), W.box(1))), W.hash(q(W.string(b"station"), W.box(1))))
    apart(bad, "a string field apart", W.hash(q(W.string(b"station"), W.box(1))), W.hash(q(W.string(b"stati0n"), W.box(1))))
    want(bad, "an instance in a field, equal", W.hash(q(W.make(sh, PT, [1, 2]), W.box(9))), W.hash(q(W.make(sh, PT, [1, 2]), W.box(9))))
    apart(bad, "an instance in a field, apart", W.hash(q(W.make(sh, PT, [1, 2]), W.box(9))), W.hash(q(W.make(sh, PT, [1, 3]), W.box(9))))
    want(bad, "a nil field in nil's two forms", W.hash(q(0, W.box(9))), W.hash(q(W.nilbox(), W.box(9))))
    want(bad, "(hash [a]) / (hash [c])", W.hash(W.vec(a)), W.hash(W.vec(c)))
    apart(bad, "(hash [a]) / (hash [b])", W.hash(W.vec(a)), W.hash(W.vec(b)))
    W.seen = {"(hash 7)": W.hash(W.box(7)), "(hash (P. 1 2))": W.hash(a), "(hash [(P. 1 2)])": W.hash(W.vec(a)),
              "(hash (Q. \"station\" 1))": W.hash(q(W.string(b"station"), W.box(1)))}
    return bad

def r_key(W):
    bad, k = [], W.k
    sh, sh2, fsh, qsh = W.shape(P_SIG, P_F), W.shape(P2_SIG, P_F), W.shape(F_SIG, F_F), W.shape(Q_SIG, Q_F)
    a, b, c, d = W.make(sh, PT, [1, 2]), W.make(sh, PT, [1, 3]), W.make(sh, PT, [1, 2]), W.make(sh2, PT, [1, 2])
    nf, v1, v2, v3 = W.box(-1), W.box(101), W.box(102), W.box(103)
    m0 = W.hmap()
    m1 = W.assoc(m0, a, v1)
    want(bad, "a map of one instance key counts", W.count(m1), 1)
    want(bad, "found by the key itself", W.get(m1, a, nf), v1)
    want(bad, "found by an equal instance built apart", W.get(m1, c, nf), v1)
    want(bad, "missed by a field apart", W.get(m1, b, nf), nf)
    want(bad, "missed by another type of the same fields", W.get(m1, d, nf), nf)
    m2 = W.assoc(m1, b, v2)
    want(bad, "a second key, a field apart", W.count(m2), 2)
    want(bad, "the second key, built apart", W.get(m2, W.make(sh, PT, [1, 3]), nf), v2)
    m3 = W.assoc(m2, c, v3)
    want(bad, "an equal key replaces, the count stays", W.count(m3), 2)
    want(bad, "the replaced value, by the first key", W.get(m3, a, nf), v3)
    want(bad, "the key made the kernel seal the instance: its digest",
         k.sha(a), sha256(bytes([T_SSTRUCT]) + sha256(bytes([T_SSHAPE]) + P_SIG) + struct.pack("<ii", 1, 2)))
    f = lambda v: W.make(fsh, [F64], [v])
    mf = W.assoc(m0, f(0.0), v1)
    want(bad, "{(F. 0.0) v} read by (F. -0.0)", W.get(mf, f(-0.0), nf), v1)
    want(bad, "(F. -0.0) assoc'ed over (F. 0.0): one key", W.count(W.assoc(mf, f(-0.0), v2)), 1)
    want(bad, "(F. 1.5) misses", W.get(mf, f(1.5), nf), nf)
    q = lambda x, y: W.make(qsh, QT, [x, y])
    mq = W.assoc(m0, q(W.string(b"station"), W.box(1)), v1)
    want(bad, "reference fields built apart: one key", W.get(mq, q(W.string(b"station"), W.box(1)), nf), v1)
    want(bad, "a string field apart: a miss", W.get(mq, q(W.string(b"stati0n"), W.box(1)), nf), nf)
    mn = W.assoc(m0, q(0, W.box(9)), v1)
    want(bad, "a nil field in nil's other form: one key", W.get(mn, q(W.nilbox(), W.box(9)), nf), v1)
    mi = W.assoc(m0, q(W.make(sh, PT, [1, 2]), W.box(9)), v1)
    want(bad, "an instance in a field, equal: one key", W.get(mi, q(W.make(sh, PT, [1, 2]), W.box(9)), nf), v1)
    want(bad, "an instance in a field, apart: a miss", W.get(mi, q(W.make(sh, PT, [1, 3]), W.box(9)), nf), nf)
    mh = W.assoc(m0, W.vec(W.make(sh, PT, [1, 2])), v1)
    want(bad, "{[(P. 1 2)] v} read by [(P. 1 2)] built apart", W.get(mh, W.vec(W.make(sh, PT, [1, 2])), nf), v1)
    want(bad, "{[(P. 1 2)] v} read by [(P. 1 3)]", W.get(mh, W.vec(W.make(sh, PT, [1, 3])), nf), nf)
    want(bad, "[(P. 1 3)] assoc'ed beside [(P. 1 2)]: two keys", W.count(W.assoc(mh, W.vec(W.make(sh, PT, [1, 3])), v2)), 2)
    return bad

ROWS = {"CONTROL": r_control, "EQ": r_eq, "HASH": r_hash, "KEY": r_key}

def main(argv):
    prt = os.path.abspath(argv[0]) if argv else os.path.join(L.VS, ".work", "dsl-port-gate", "program-runtime", "dsl.wasm")
    rtp = os.path.abspath(argv[1]) if len(argv) > 1 else os.path.join(KDIR, "runtime.wasm")
    for p in (L.KERNEL_WASM, prt, rtp):
        if not os.path.exists(p): print(f"no such module: {p}"); return 2
    sha = lambda p: hashlib.sha256(open(p, "rb").read()).hexdigest()[:16]
    print(f"kernel {L.KERNEL_WASM} sha256 {sha(L.KERNEL_WASM)} · program-runtime {prt} sha256 {sha(prt)} · runtime {rtp} sha256 {sha(rtp)}", flush=True)
    eng = L.mk_engine()
    kmod, rmod, pmod = (w.Module.from_file(eng, p) for p in (L.KERNEL_WASM, rtp, prt))
    passed, seen = 0, None
    for n, fn in ROWS.items():
        try:
            W = World(eng, kmod, rmod, pmod)
            bad = [f"the module imports a name this kernel or runtime lacks: {' '.join(sorted(set(W.missing))[:8])}"] if W.missing else fn(W)
            if n == "HASH" and not bad:
                # the same numbers in a second kernel instance: another salt, every block at another address
                W2 = World(eng, kmod, rmod, pmod)
                for _ in range(37): W2.box(0)
                bad2 = r_hash(W2)
                if bad2: bad.append(f"the second instance failed its own row: {bad2[0]}")
                for what, h in W.seen.items(): want(bad, f"{what} in a second kernel instance", W2.seen[what], h)
        except Exception as e:
            bad = [f"raised {type(e).__name__}: {e}"]
        if bad:
            print(f"{n} FAIL", flush=True)
            for b in bad[:14]: print(f"    {b}", flush=True)
            if len(bad) > 14: print(f"    … {len(bad) - 14} more", flush=True)
        else:
            print(f"{n} PASS", flush=True); passed += 1
    print(f"PROGRAM-STRUCT-VALUE: {passed}/{len(ROWS)} PASS", flush=True)
    return 0 if passed == len(ROWS) else 1

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
