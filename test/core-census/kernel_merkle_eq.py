#!/usr/bin/env python3
"""MD-1's kernel-direct rows (docs/merkle/lanes/MD-1-report-2026-10-19.md): `=` by seal and the kernel's structural `=`.
python `wasmtime` over kernel.wasm (and runtime.wasm for runtime_val_eq), through the harness
vs/test-xfail/retirement-epochs/kernel_direct.py, as kernel_merkle_canon.py beside it. Tooling, not product code.

  BITS  the seal-equality bits (extcid.vs EXTCID_F_DBL / IDENT / ALIAS / XREP) a seal gathers into a root's own FLAGS:
        a NaN / 0.0 / -0.0 double DBL (and ALIAS), any other double ALIAS, INT32 and strings none, a nested vector XREP, a
        nested list IDENT; carried up through nested maps; the same under set-defer-seal! (a deferred slot's bits
        computed with its image) and in a second world (ExtCID v3: one seal — the AEGIS_SEAL 1 pass of v2 is gone; the
        second pass builds every tree in a fresh kernel and holds its root SHA to the first's); and no seal moves (the
        root SHA of each tree equals the base kernel's, --base, a kernel of the same layout)
  SEAL  eve_seal_eq(a, b, neg): equal seals 1 (both modes); unequal seals 0 with neg 1, -1 with neg 0; a set against the
        map with its entries 0 before any SHA; DBL / IDENT beneath either -1 for equal seals; ALIAS / XREP beneath either
        -1 for unequal seals; a list, an rb tree, a transient -1; a sorted map (SORTED bit) or a map with a metadata word -1
  C4    eve_val_eq(a, b) (eval.vs IR_OP_VALUE_EQ's answer): vector / list, hash map / rb sorted map, hash set / rb sorted
        set, nested across representations true; #{1} / {1 1}, unequal items false; NaN false, 0.0 / -0.0 true
  EQV   (with --runtime and --pr) the program runtime's own `=` over kernel + runtime + program-runtime
        (vs/wasm-threads/tests/kernel_direct_pin_retire_threads.py World): prog:values-equal (strict 0, $eqv_raw) and
        prog:vs.core/num-equals/2 (strict 1) — equal maps by seal, unequal maps, {1 1} / {1 1.0} (strict 0 true, strict 1
        false), #{1} / {1 1}, [NaN], [0.0] / [-0.0], [[1 2]] / [(1 2)], a set-defer-seal! build; and runtime_val_eq's BOOLs

usage: kernel_merkle_eq.py <kernel.wasm> [--runtime <runtime.wasm> --pr <program-runtime.wasm>] [--base <base kernel.wasm>]
exit 0 iff every row PASS"""
import ctypes, importlib.util, math, os, struct, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", ".."))
spec = importlib.util.spec_from_file_location("kd", os.path.join(VS, "test", "xfail", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)
import wasmtime as w
# ExtCID v3: every header offset, width and flag from A5's v3_layout.py (extcid.vs); every body position its owner's global
_ls = importlib.util.spec_from_file_location("v3_layout", os.path.join(HERE, "v3_layout.py"))
L = importlib.util.module_from_spec(_ls); _ls.loader.exec_module(L)
import glob, re
_G = {}
for _f in sorted(glob.glob(os.path.join(VS, "src", "vs", "kernel", "wasm", "*.vs"))):
    for _ln in open(_f, encoding="utf-8"):
        for _n, _v in re.findall(r"\(wasm/global\s+([A-Z][A-Z0-9_]*)\s+(-?\d+)\s*\)", _ln.split(";;", 1)[0]):
            _G.setdefault(_n, int(_v))

DBL, IDENT, ALIAS, XREP = L.EXTCID_F_DBL, L.EXTCID_F_IDENT, L.EXTCID_F_ALIAS, L.EXTCID_F_XREP
FLOAT64_CID = bytes([0xF6] * 8 + [0xF4] * 8)
ROOT_FLAGS_OFF, ROOT_META_OFF = _G["ROOT_FLAGS_OFF"], _G["ROOT_META_OFF"]

def mem(k, off, n): return ctypes.string_at(k.base() + off, n)
def put(k, off, data): ctypes.memmove(k.base() + off, data, len(data))
def sha(k, blk): return mem(k, blk + L.EXTCID_SHA_OFF, L.EXTCID_SHA_SIZE)
def bits(k, blk): return k.ld(blk + L.EXTCID_FLAGS_OFF) & L.EXTCID_F_SEQ_ALL

ROWS = {"n": 0, "fail": 0}
def row(fam, label, ok, detail=""):
    ROWS["n"] += 1
    if not ok: ROWS["fail"] += 1
    print(("PASS " if ok else "FAIL ") + fam + " " + label + (f"  [{detail}]" if detail else ""), flush=True)
    return ok

def fresh(path):
    k = kd.Kern(path); k.set_salt(); assert k.f("eve_bootstrap") == 1; return k

def dbl(k, d):   # a FLOAT64 box (runtime_box_f64's layout: the CID, the double @+16)
    b = k.f("alloc_block", 3); assert b > 0
    put(k, b, FLOAT64_CID + struct.pack("<d", d) + bytes(8)); return b
def string(k, text):
    d = text.encode(); s = k.f("alloc_block", 6); put(k, s, d)
    r = k.f("string_create", s, len(d)); k.f("free_block_off", s); return r
def vec(k, blocks):
    v = k.f("vec_create")
    for b in blocks: v = k.f("vec_conj_off", v, b)
    return v
def ints(k, xs): return [k.box(x) for x in xs]
def lst(k, blocks):   # (list b0 b1 ...): prepend from the end
    l = k.f("list_create")
    for b in reversed(blocks): l = k.f("list_conj_off", l, b)
    return l
def hmap(k, pairs):
    m = k.f("hm_create")
    for a, b in pairs: m = k.f("hm_assoc_off", m, a, b)
    return m
def hset(k, blocks):
    m = hmap(k, [(b, b) for b in blocks]); k.f("hm_set_flag", m, 1); return m
def slot(k, val):   # a 64-B reference to val, as every slot writer makes one (slot_store writes all of it)
    s = k.f("alloc_block", 4); k.f("slot_store", s, val); return s
def rbmap(k, pairs, is_set=False):
    """an rb sorted map (set) keyed by an INT32's canonical key bytes (hamt.vs key_canonical_span: its 4 payload bytes),
    each value a 64-B reference (a set: no value)"""
    r = k.f("rb_create_set") if is_set else k.f("rb_create")
    kb = k.f("alloc_block", 3); fl = k.f("alloc_block", 3)
    for key, val in pairs:
        k.st(kb, k.ld(key + 16))
        if is_set: r = k.f("rb_assoc", r, kb, 4, 0, 0, fl)
        else:
            s = slot(k, val); r = k.f("rb_assoc", r, kb, 4, s, L.EXTCID_CORE, fl); k.f("free_block_off", s)
        assert r > 0, r
    return r


def bits_rows(path, base):
    first = {}
    for world in (0, 1):
        tag = f"world {world + 1}"
        k = fresh(path); kb = fresh(base) if base else None
        cases = [
            ("[1 2 3]", lambda k: vec(k, ints(k, [1, 2, 3])), 0),
            ('["ab" "cd"]', lambda k: vec(k, [string(k, "ab"), string(k, "cd")]), 0),
            ("[1.5 2.5]", lambda k: vec(k, [dbl(k, 1.5), dbl(k, 2.5)]), ALIAS),
            ("[1 ##NaN]", lambda k: vec(k, [k.box(1), dbl(k, math.nan)]), DBL | ALIAS),
            ("[0.0]", lambda k: vec(k, [dbl(k, 0.0)]), DBL | ALIAS),
            ("[-0.0]", lambda k: vec(k, [dbl(k, -0.0)]), DBL | ALIAS),
            ("[[1 2]] (a nested vector)", lambda k: vec(k, [vec(k, ints(k, [1, 2]))]), XREP),
            ("[(1 2)] (a nested list)", lambda k: vec(k, [lst(k, ints(k, [1, 2]))]), IDENT),
            ("{1 ##NaN}", lambda k: hmap(k, [(k.box(1), dbl(k, math.nan))]), DBL | ALIAS),
            ("{1 {2 [##NaN]}} (nested twice)", lambda k: hmap(k, [(k.box(1), hmap(k, [(k.box(2), vec(k, [dbl(k, math.nan)]))]))]),
             DBL | ALIAS | XREP),
            ("{1 #{2}}", lambda k: hmap(k, [(k.box(1), hset(k, [k.box(2)]))]), 0),
            ("a 100-vector of ints then one NaN (the bit through the trie)", lambda k: vec(k, ints(k, range(100)) + [dbl(k, math.nan)]),
             DBL | ALIAS),
            ("a 100-vector, NaN first (the bit kept by every append)", lambda k: vec(k, [dbl(k, math.nan)] + ints(k, range(100))),
             DBL | ALIAS),
        ]
        for label, build, want in cases:
            r = build(k); got = bits(k, r)
            ok = got == want; det = f"bits {got} want {want}"
            if world:   # the second world: the same tree seals alike (no address reaches a digest)
                same = sha(k, r) == first[label]
                ok = ok and same; det += "" if same else f"; seal {sha(k, r).hex()[:16]} != world 1's {first[label].hex()[:16]}"
            else:
                first[label] = sha(k, r)
            if kb:
                rb = build(kb); same = sha(kb, rb) == sha(k, r)
                ok = ok and same; det += "" if same else f"; seal {sha(k, r).hex()[:16]} != base {sha(kb, rb).hex()[:16]}"
            row("BITS", f"{tag} {label}: root bits {want}" + (", seal = world 1's" if world else "")
                + (", seal = the base kernel's" if kb else ""), ok, det)
        # under the defer flag: the deferred slots' bits come with their images
        if not world:
            k.f("eve_defer_seal_set", 1)
            r = vec(k, ints(k, range(40)) + [dbl(k, math.nan)]); m = hmap(k, [(k.box(1), vec(k, [dbl(k, -0.0)]))])
            k.f("eve_defer_seal_set", 0)
            row("BITS", "defer flag: a 41-vector ending in NaN carries DBL", bits(k, r) & DBL == DBL, f"bits {bits(k, r)}")
            row("BITS", "defer flag: {1 [-0.0]} carries DBL and XREP", bits(k, m) & (DBL | XREP) == DBL | XREP, f"bits {bits(k, m)}")


def seal_rows(path):
    k = fresh(path)
    asc = hmap(k, [(k.box(i), k.box(i)) for i in range(300)])
    desc = hmap(k, [(k.box(i), k.box(i)) for i in reversed(range(300))])
    other = hmap(k, [(k.box(i), k.box(i if i != 7 else -7)) for i in range(300)])
    for neg in (0, 1):
        row("SEAL", f"neg {neg}: equal 300-maps built ascending / descending → 1", k.f("eve_seal_eq", asc, desc, neg) == 1)
    row("SEAL", "neg 1: maps one value apart → 0", k.f("eve_seal_eq", asc, other, 1) == 0)
    row("SEAL", "neg 0: maps one value apart → -1 (strict 0 never decides false)", k.f("eve_seal_eq", asc, other, 0) == -1)
    s1, m1 = hset(k, [k.box(1)]), hmap(k, [(k.box(1), k.box(1))])
    row("SEAL", "#{1} / {1 1}: one SHA, the set bit apart → 0 (both modes)",
        sha(k, s1) == sha(k, m1) and k.f("eve_seal_eq", s1, m1, 0) == 0 and k.f("eve_seal_eq", s1, m1, 1) == 0)
    va, vb = vec(k, ints(k, range(200))), vec(k, ints(k, range(200)))
    sl = k.f("vec_slice", vec(k, ints(k, range(-50, 250))), 50, 250)
    row("SEAL", "vectors: conj-built twice → 1; a vec_slice [50, 250) of a 300-vector → 1",
        k.f("eve_seal_eq", va, vb, 1) == 1 and k.f("eve_seal_eq", va, sl, 1) == 1)
    n1, n2 = vec(k, [dbl(k, math.nan)]), vec(k, [dbl(k, math.nan)])
    row("SEAL", "[NaN] / [NaN]: one seal, DBL → -1 (the walk answers false)", sha(k, n1) == sha(k, n2) and k.f("eve_seal_eq", n1, n2, 1) == -1)
    z1, z2 = vec(k, [dbl(k, 0.0)]), vec(k, [dbl(k, -0.0)])
    row("SEAL", "[0.0] / [-0.0]: seals apart, DBL → -1 (the walk answers true)", sha(k, z1) != sha(k, z2) and k.f("eve_seal_eq", z1, z2, 1) == -1)
    d1, d2 = vec(k, [dbl(k, 1.5)]), vec(k, [dbl(k, 2.5)])
    row("SEAL", "[1.5] / [2.5]: unequal, ALIAS → -1 with neg 1", k.f("eve_seal_eq", d1, d2, 1) == -1)
    x1, x2 = vec(k, [vec(k, ints(k, [1, 2]))]), vec(k, [vec(k, ints(k, [1, 3]))])
    row("SEAL", "[[1 2]] / [[1 3]]: unequal, XREP → -1 with neg 1", k.f("eve_seal_eq", x1, x2, 1) == -1)
    y1, y2 = vec(k, [vec(k, ints(k, [1, 2]))]), vec(k, [vec(k, ints(k, [1, 2]))])
    row("SEAL", "[[1 2]] / [[1 2]]: equal, XREP → 1 (XREP is no step aside for equal seals)", k.f("eve_seal_eq", y1, y2, 1) == 1)
    l1, l2 = lst(k, ints(k, [1, 2])), lst(k, ints(k, [1, 2]))
    row("SEAL", "lists → -1 (not seal-decided)", k.f("eve_seal_eq", l1, l2, 1) == -1)
    row("SEAL", "an rb sorted map → -1", k.f("eve_seal_eq", rbmap(k, [(k.box(1), k.box(1))]), rbmap(k, [(k.box(1), k.box(1))]), 1) == -1)
    t = k.f("vec_transient", 0)
    row("SEAL", "a transient root → -1", k.f("eve_seal_eq", t, va, 1) == -1)
    so1, so2 = hmap(k, [(k.box(1), k.box(1))]), hmap(k, [(k.box(1), k.box(1))])
    k.st(so1 + ROOT_FLAGS_OFF, k.ld(so1 + ROOT_FLAGS_OFF) | 2)
    row("SEAL", "a map carrying the SORTED bit → -1", k.f("eve_seal_eq", so1, so2, 1) == -1)
    me1, me2 = hmap(k, [(k.box(1), k.box(1))]), hmap(k, [(k.box(1), k.box(1))])
    k.st(me1 + ROOT_META_OFF, me2)
    row("SEAL", "a map with a metadata word (a record's, a deftype's) → -1", k.f("eve_seal_eq", me1, me2, 1) == -1)
    mv1 = vec(k, [hmap(k, [(k.box(1), k.box(1))])]); mm = hmap(k, [(k.box(1), k.box(1))]); k.st(mm + ROOT_META_OFF, me2)
    mv2 = vec(k, [mm])
    row("SEAL", "[{1 1}] / [a record {1 1}]: one seal, IDENT beneath (the slot saw the metadata word) → -1",
        sha(k, mv1) == sha(k, mv2) and bits(k, mv2) & IDENT and k.f("eve_seal_eq", mv1, mv2, 1) == -1)
    # timing: the compare against a 100k-map walk is the CLI's (eqtime_transient.vs); here the kernel's own decision
    big1 = hmap(k, [(k.box(i), k.box(i)) for i in range(20000)])
    big2 = hmap(k, [(k.box(i), k.box(i)) for i in reversed(range(20000))])
    t0 = time.perf_counter(); n = 20000
    for _ in range(n): k.f("eve_seal_eq", big1, big2, 1)
    dt = (time.perf_counter() - t0) / n * 1e6
    row("SEAL", f"equal 20k-maps decided by eve_seal_eq: {dt:.2f} µs per call through python (the host call dominates)",
        k.f("eve_seal_eq", big1, big2, 1) == 1)


def c4_rows(path):
    k = fresh(path)
    ve = lambda a, b: k.f("eve_val_eq", a, b)
    v123, l123, l124 = vec(k, ints(k, [1, 2, 3])), lst(k, ints(k, [1, 2, 3])), lst(k, ints(k, [1, 2, 4]))
    row("C4", "[1 2 3] = (1 2 3)", ve(v123, l123) == 1 and ve(l123, v123) == 1)
    row("C4", "[1 2 3] != (1 2 4); != (1 2)", ve(v123, l124) == 0 and ve(v123, lst(k, ints(k, [1, 2]))) == 0)
    big_v, big_l = vec(k, ints(k, range(100))), lst(k, ints(k, range(100)))
    row("C4", "a 100-vector = the 100-list (the vector through its trie)", ve(big_v, big_l) == 1)
    hm, rm = hmap(k, [(k.box(i), k.box(10 * i)) for i in range(40)]), rbmap(k, [(k.box(i), k.box(10 * i)) for i in range(40)])
    row("C4", "a 40-entry hash map = the rb sorted map with its entries", ve(hm, rm) == 1 and ve(rm, hm) == 1)
    rm2 = rbmap(k, [(k.box(i), k.box(10 * i if i != 9 else 0)) for i in range(40)])
    row("C4", "... != the rb map one value apart", ve(hm, rm2) == 0 and ve(rm2, hm) == 0)
    hs, rs = hset(k, ints(k, range(30))), rbmap(k, [(b, None) for b in ints(k, range(30))], is_set=True)
    row("C4", "a 30-member hash set = the rb sorted set", ve(hs, rs) == 1 and ve(rs, hs) == 1)
    row("C4", "... != the rb sorted set one member apart", ve(hs, rbmap(k, [(b, None) for b in ints(k, range(1, 31))], is_set=True)) == 0)
    s1, m1 = hset(k, [k.box(1)]), hmap(k, [(k.box(1), k.box(1))])
    row("C4", "#{1} != {1 1}", ve(s1, m1) == 0 and ve(m1, s1) == 0)
    row("C4", "[##NaN] != [##NaN] (two boxes); a NaN box != itself in a vector of one", ve(vec(k, [dbl(k, math.nan)]), vec(k, [dbl(k, math.nan)])) == 0)
    row("C4", "[0.0] = [-0.0]", ve(vec(k, [dbl(k, 0.0)]), vec(k, [dbl(k, -0.0)])) == 1)
    row("C4", "[1.5] = [1.5] (two boxes)", ve(vec(k, [dbl(k, 1.5)]), vec(k, [dbl(k, 1.5)])) == 1)
    nv, nl = vec(k, [vec(k, ints(k, [1, 2]))]), vec(k, [lst(k, ints(k, [1, 2]))])
    row("C4", "[[1 2]] = [(1 2)] (nested across representations)", ve(nv, nl) == 1)
    mv, rl = hmap(k, [(k.box(1), vec(k, ints(k, [1, 2])))]), rbmap(k, [(k.box(1), lst(k, ints(k, [1, 2])))])
    row("C4", "{1 [1 2]} = the rb map {1 (1 2)}", ve(mv, rl) == 1)
    row("C4", '["ab"] = ["ab"] (two strings)', ve(vec(k, [string(k, "ab")]), vec(k, [string(k, "ab")])) == 1)
    row("C4", "[] = (); {} = {}", ve(k.f("vec_create"), k.f("list_create")) == 1 and ve(k.f("hm_create"), k.f("hm_create")) == 1)


def eqv_rows(path, rtpath, prpath):
    sys.path.insert(0, os.path.join(VS, "toolchain", "wasm-threads", "tests"))
    import kernel_direct_pin_retire_threads as H
    W = H.World(path, rtpath, prpath, 1); t = W.t[0]; K, R, P = t.K, t.R, t.P
    TRUE = -1414812757
    def eq0(a, b): return P["leg:host.value-equals"](a, b) == 1
    def eq1(a, b): return W.ld(P["prog:vs.core/num-equals/2"](a, b)) == TRUE
    def num(x): return R["runtime_box_i32"](x)
    def flo(x):   # a program DOUBLE: runtime_box_f64's FLOAT64 marked UPA2dbl @+8 (program_runtime.vs mk_dbl) — an
        # unmarked integral FLOAT64 is a Long to the program runtime, and -0.0 unmarked a Double (MEASURED: base = here)
        b = R["runtime_box_f64"](x); ctypes.c_int64.from_address(W.base + b + 8).value = 0x206c626432415055; return b
    def pmap(pairs):
        m = t.pr("rt-map0")()
        for a, b in pairs: m = t.pr("rt-passoc")(m, a, b)
        return m
    def pvec(xs):
        v = K["vec_create"]()
        for x in xs: v = K["vec_conj_off"](v, x)
        return v
    def plist(xs):
        l = K["list_create"]()
        for x in reversed(xs): l = K["list_conj_off"](l, x)
        return l
    asc = pmap([(num(i), num(i)) for i in range(300)]); desc = pmap([(num(i), num(i)) for i in reversed(range(300))])
    oth = pmap([(num(i), num(-1 if i == 150 else i)) for i in range(300)])
    row("EQV", "equal 300-maps (ascending / descending rt-passoc): strict 0 and strict 1 true; eve_seal_eq 1",
        eq0(asc, desc) and eq1(asc, desc) and K["eve_seal_eq"](asc, desc, 1) == 1)
    row("EQV", "maps one value apart: strict 0 and strict 1 false", not eq0(asc, oth) and not eq1(asc, oth))
    a1, a2 = pmap([(num(1), num(1))]), pmap([(num(1), flo(1.0))])
    row("EQV", "{1 1} / {1 1.0}: strict 0 true (the walk: seals apart, no negative path), strict 1 false",
        eq0(a1, a2) and not eq1(a1, a2))
    st = pmap([(num(1), num(1))]); K["hm_set_flag"](st, 1)
    row("EQV", "#{1} / {1 1}: false both modes", not eq0(st, a1) and not eq1(st, a1) and not eq1(a1, st))
    n1, n2 = pvec([flo(float("nan"))]), pvec([flo(float("nan"))])
    row("EQV", "[NaN] / [NaN]: false both modes (DBL steps aside)", not eq0(n1, n2) and not eq1(n1, n2))
    z1, z2 = pvec([flo(0.0)]), pvec([flo(-0.0)])
    row("EQV", "[0.0] / [-0.0]: true both modes", eq0(z1, z2) and eq1(z1, z2))
    x1, x2 = pvec([pvec([num(1), num(2)])]), pvec([plist([num(1), num(2)])])
    row("EQV", "[[1 2]] / [(1 2)]: true both modes (XREP / IDENT: the walk)", eq0(x1, x2) and eq1(x1, x2))
    y1, y2 = pvec([pvec([num(1), num(2)])]), pvec([pvec([num(1), num(3)])])
    row("EQV", "[[1 2]] / [[1 3]]: false both modes", not eq0(y1, y2) and not eq1(y1, y2))
    v1, v2 = pvec([num(i) for i in range(500)]), pvec([num(i) for i in range(500)])
    v3 = pvec([num(i) for i in range(499)] + [num(-1)])
    row("EQV", "500-vectors: equal true, one element apart false (strict 1 by seal)",
        eq1(v1, v2) and not eq1(v1, v3) and K["eve_seal_eq"](v1, v3, 1) == 0)
    K["eve_defer_seal_set"](1)
    d1 = pmap([(num(i), num(i)) for i in range(300)]); dv = pvec([num(i) for i in range(500)])
    K["eve_defer_seal_set"](0)
    row("EQV", "a set-defer-seal! build: = the eager build (its root sealed; the seal decides, 1)",
        eq1(d1, asc) and eq0(dv, v1) and K["eve_seal_eq"](d1, asc, 1) == 1)
    TB = R["runtime_val_eq"](v1, v1); tb = W.bytes_at(TB, 16)
    def rve(a, b): return W.bytes_at(R["runtime_val_eq"](a, b), 16) == tb
    row("EQV", "runtime_val_eq: [1 2] = (1 2); #{1} != {1 1}; [0.0] = [-0.0]; [NaN] != [NaN]",
        rve(pvec([num(1), num(2)]), plist([num(1), num(2)])) and not rve(st, a1) and rve(z1, z2) and not rve(n1, n2))


def main():
    a = sys.argv[1:]
    if not a: print(__doc__); sys.exit(2)
    path = a[0]; rt = pr = base = None
    if "--runtime" in a: rt = a[a.index("--runtime") + 1]
    if "--pr" in a: pr = a[a.index("--pr") + 1]
    if "--base" in a: base = a[a.index("--base") + 1]
    t0 = time.time()
    bits_rows(path, base); seal_rows(path); c4_rows(path)
    if rt and pr: eqv_rows(path, rt, pr)
    print(f"KERNEL-MERKLE-EQ: {'PASS' if ROWS['fail'] == 0 else 'FAIL'} {ROWS['n'] - ROWS['fail']}/{ROWS['n']} rows; {time.time() - t0:.1f} s")
    sys.exit(0 if ROWS["fail"] == 0 else 1)

if __name__ == "__main__":
    main()
