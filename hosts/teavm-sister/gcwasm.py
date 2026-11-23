"""gcwasm — read a Wasm GC module's type, import, export and tag sections, and write the ADAPTER module the sister
embedder links between the TeaVM image and its Python host functions.

Why an adapter: a host function defined through wasmtime's C API (wasmtime-py is that API) may take and return only
i32, i64, f32, f64, externref and funcref. A TeaVM wasm-gc image imports functions whose parameters and results are
concrete GC references ((ref null $java.lang.Object) and kin). Those imports are given wasm bodies here, in a module
whose type section repeats the image's own rec groups (the closure of the types the imports name, re-indexed, byte for
byte the same shapes — so its $java.lang.Object IS the image's: the canonical-type rule of the GC proposal), and the
bodies hand GC values to the host as i32 handles in an anyref table (or a funcref table for typed function refs) and
take them back by handle. The same construction as the image's late-module linker (multi-bodied/teavm/late/host/
late-host.mjs contractOf), in Python.

Opcodes are the GC proposal's final encodings (0xFB prefix)."""

import struct

# ── reading ─────────────────────────────────────────────────────────────────────────────────────────────────────────


class Reader:
    def __init__(self, b, p=0):
        self.b, self.p = b, p

    def u8(self):
        x = self.b[self.p]
        self.p += 1
        return x

    def uleb(self):
        r = s = 0
        while True:
            x = self.u8()
            r |= (x & 0x7F) << s
            s += 7
            if not x & 0x80:
                return r

    def sleb(self):
        r = s = 0
        while True:
            x = self.u8()
            r |= (x & 0x7F) << s
            s += 7
            if not x & 0x80:
                if x & 0x40:
                    r -= 1 << s
                return r

    def name(self):
        n = self.uleb()
        s = self.b[self.p:self.p + n].decode("utf-8")
        self.p += n
        return s


def _valtype(r):
    x = r.u8()
    if x in (0x63, 0x64):
        return ("ref", x, r.sleb())
    return ("prim", x)


def _storage(r):
    x = r.b[r.p]
    if x in (0x78, 0x77):
        r.p += 1
        return ("prim", x)
    return _valtype(r)


def _comptype(r):
    k = r.u8()
    if k == 0x60:
        ps = [_valtype(r) for _ in range(r.uleb())]
        rs = [_valtype(r) for _ in range(r.uleb())]
        return {"k": k, "ps": ps, "rs": rs}
    if k == 0x5F:
        fs = []
        for _ in range(r.uleb()):
            t = _storage(r)
            fs.append((t, r.u8()))
        return {"k": k, "fs": fs}
    if k == 0x5E:
        t = _storage(r)
        return {"k": k, "t": t, "mut": r.u8()}
    raise ValueError("gcwasm: comptype 0x%x" % k)


def _subtype(r):
    x = r.b[r.p]
    if x in (0x50, 0x4F):
        r.p += 1
        sup = [r.uleb() for _ in range(r.uleb())]
        return {"sub": x, "sup": sup, "c": _comptype(r)}
    return {"sub": 0, "sup": [], "c": _comptype(r)}


def read_module(b):
    """-> {groups, type_group, types, imports [(mod, name, kind, desc)], func_types, exports {name: (kind, idx)},
    tags [typeidx], imported_funcs}"""
    r = Reader(b, 8)
    out = {"groups": [], "type_group": [], "types": [], "imports": [], "func_types": [], "exports": {}, "tags": [],
           "imported_funcs": 0}
    while r.p < len(b):
        sid = r.u8()
        size = r.uleb()
        end = r.p + size
        if sid == 1:
            idx = 0
            for _ in range(r.uleb()):
                grp = {"first": idx, "rec": False, "members": []}
                if r.b[r.p] == 0x4E:
                    r.p += 1
                    grp["rec"] = True
                    for _ in range(r.uleb()):
                        grp["members"].append(_subtype(r))
                else:
                    grp["members"].append(_subtype(r))
                for m in grp["members"]:
                    out["types"].append(m)
                    out["type_group"].append(len(out["groups"]))
                    idx += 1
                out["groups"].append(grp)
        elif sid == 2:
            for _ in range(r.uleb()):
                mod, nm, kind = r.name(), r.name(), r.u8()
                if kind == 0:
                    t = r.uleb()
                    out["func_types"].append(t)
                    out["imported_funcs"] += 1
                    out["imports"].append((mod, nm, 0, t))
                elif kind == 1:
                    vt = _valtype(r)
                    fl = r.u8()
                    mn = r.uleb()
                    mx = r.uleb() if fl & 1 else None
                    out["imports"].append((mod, nm, 1, (vt, mn, mx)))
                elif kind == 2:
                    fl = r.u8()
                    mn = r.uleb()
                    mx = r.uleb() if fl & 1 else None
                    out["imports"].append((mod, nm, 2, (fl, mn, mx)))
                elif kind == 3:
                    vt = _valtype(r)
                    out["imports"].append((mod, nm, 3, (vt, r.u8())))
                elif kind == 4:
                    r.u8()
                    t = r.uleb()
                    out["tags"].append(t)
                    out["imports"].append((mod, nm, 4, t))
        elif sid == 3:
            for _ in range(r.uleb()):
                out["func_types"].append(r.uleb())
        elif sid == 13:
            for _ in range(r.uleb()):
                r.u8()
                out["tags"].append(r.uleb())
        elif sid == 7:
            for _ in range(r.uleb()):
                nm = r.name()
                k = r.u8()
                out["exports"][nm] = (k, r.uleb())
        r.p = end
    return out


def is_gc_ref(v):
    """a valtype the C API cannot carry: a ref to a CONCRETE type, or an abstract GC heap type"""
    if v[0] == "prim":
        return v[1] not in (0x7F, 0x7E, 0x7D, 0x7C, 0x6F, 0x70)
    _, nullable, ht = v
    if ht >= 0:
        return True
    return ht not in (-0x11, -0x10)   # extern, func


# ── writing ─────────────────────────────────────────────────────────────────────────────────────────────────────────


def uleb(n, a):
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            a.append(b | 0x80)
        else:
            a.append(b)
            return a


def sleb(n, a):
    while True:
        b = n & 0x7F
        n >>= 7
        if (n == 0 and not b & 0x40) or (n == -1 and b & 0x40):
            a.append(b)
            return a
        a.append(b | 0x80)


def name(s, a):
    bs = s.encode("utf-8")
    uleb(len(bs), a)
    a.extend(bs)
    return a


def section(sid, body, a):
    a.append(sid)
    uleb(len(body), a)
    a.extend(body)


class Closure:
    """the rec-group closure of a set of the base's type indices, re-indexed from 0"""

    def __init__(self, base, roots):
        self.base = base
        want = set()

        def need(ti):
            if ti < 0:
                return
            g = base["type_group"][ti]
            if g in want:
                return
            want.add(g)
            for m in base["groups"][g]["members"]:
                for s in m["sup"]:
                    need(s)
                c = m["c"]
                vs = c["ps"] + c["rs"] if c["k"] == 0x60 else [f[0] for f in c["fs"]] if c["k"] == 0x5F else [c["t"]]
                for v in vs:
                    if v[0] == "ref":
                        need(v[2])

        for t in roots:
            need(t)
        self.groups = sorted(want)
        self.remap = {}
        n = 0
        for g in self.groups:
            grp = base["groups"][g]
            for i in range(len(grp["members"])):
                self.remap[grp["first"] + i] = n
                n += 1
        self.ntypes = n

    def R(self, ti):
        return self.remap[ti]

    def enc_v(self, v, a):
        if v[0] == "ref":
            a.append(v[1])
            sleb(v[2] if v[2] < 0 else self.R(v[2]), a)
        else:
            a.append(v[1])

    def payload(self):
        a = []
        for g in self.groups:
            grp = self.base["groups"][g]
            if grp["rec"]:
                a.append(0x4E)
                uleb(len(grp["members"]), a)
            for m in grp["members"]:
                if m["sub"]:
                    a.append(m["sub"])
                    uleb(len(m["sup"]), a)
                    for s in m["sup"]:
                        uleb(self.R(s), a)
                c = m["c"]
                a.append(c["k"])
                if c["k"] == 0x60:
                    uleb(len(c["ps"]), a)
                    for v in c["ps"]:
                        self.enc_v(v, a)
                    uleb(len(c["rs"]), a)
                    for v in c["rs"]:
                        self.enc_v(v, a)
                elif c["k"] == 0x5F:
                    uleb(len(c["fs"]), a)
                    for t, mut in c["fs"]:
                        self.enc_v(t, a)
                        a.append(mut)
                else:
                    self.enc_v(c["t"], a)
                    a.append(c["mut"])
        return a


I32, I64, F32, F64, EXTERNREF, FUNCREF, ANYREF = 0x7F, 0x7E, 0x7D, 0x7C, 0x6F, 0x70, 0x6E
_prim = {I32: "i32", I64: "i64", F32: "f32", F64: "f64", EXTERNREF: "externref", FUNCREF: "funcref"}


def functype_of(base, ti):
    return base["types"][ti]["c"]


def heap_kind(base, v):
    """'func' for a function ref (stored in the funcref table), 'any' for a GC object ref, None otherwise"""
    if v[0] == "prim" and v[1] == FUNCREF:
        return "func"
    if v[0] != "ref":
        return None
    ht = v[2]
    if ht >= 0:
        return "func" if base["types"][ht]["c"]["k"] == 0x60 else "any"
    if ht in (-0x10, -0x0D):
        return "func"
    if ht in (-0x11, -0x0E):
        return None
    return "any"


# ── the adapter ─────────────────────────────────────────────────────────────────────────────────────────────────────


def needs_adapter(base, ti):
    """True when a function type cannot be a C-API host function's: a GC ref anywhere, or a NON-NULL extern/func ref
    (the C API's externref and funcref are nullable, and a nullable result is no subtype of a non-null one)"""
    c = functype_of(base, ti)
    for v in c["ps"] + c["rs"]:
        if v[0] == "ref" and (is_gc_ref(v) or v[1] == 0x64):
            return True
    # a function ref handed to the host: kept in the adapter's funcref table, the host given its handle. A funcref
    # that crossed into Python and back no longer tests as its own type (measured 2026-11-23: defineFunction's
    # ref.func 8594, type 11211 = (func (param externref)), ref.test'ed -1 against every type of the image)
    for v in c["ps"]:
        if (v[0] == "prim" and v[1] == FUNCREF) or (v[0] == "ref" and v[2] in (-0x10,)):
            return True
    return False


def host_valtype(base, v):
    """the C-API type a relayed value crosses as: GC object refs and typed function refs as i32 handles, extern refs
    as externref (nullable), numbers as themselves"""
    hk = heap_kind(base, v)
    if hk == "func":
        return I32
    if v[0] == "prim":
        return v[1]
    if hk in ("any", "func"):
        return I32
    return EXTERNREF


ARRAY_SPECIALS = {("wasm:js-string", "fromCharCodeArray"), ("wasm:js-string", "intoCharCodeArray")}
NOOP_SPECIALS = {("teavm", "decorateException")}


def js_callable_types(base, max_params=8):
    """{n: [type indices]} — the image's function types a JavaScript caller can call with n arguments: every param an
    extern ref (nullable), the result none or one nullable extern ref (JSO's exported functions, defineFunction's)"""
    out = {}
    ext = lambda v: (v[0] == "prim" and v[1] == EXTERNREF) or (v[0] == "ref" and v[1] == 0x63 and v[2] == -0x11)
    for ti, t in enumerate(base["types"]):
        c = t["c"]
        if c["k"] != 0x60 or len(c["ps"]) > max_params:
            continue
        if all(ext(v) for v in c["ps"]) and (not c["rs"] or (len(c["rs"]) == 1 and ext(c["rs"][0]))):
            out.setdefault(len(c["ps"]), []).append(ti)
    return out


def build_adapter(base, adapt, extra_exports=(), js_types=None):
    """adapt: [(module, name, typeidx)] — the base's imports to give wasm bodies.
    Returns (adapter wasm bytes, host_imports [(py_name, (params), (results))], export names {(module, name): export})
    Every relayed import calls host function "<module>.<name>" of the converted signature. The adapter also exports
    hold_any / get_any (the anyref handle table), and run_fn1 (call a held one-arg typed function ref on a held object),
    for the host's pump."""
    roots = set(t for _, _, t in adapt)
    for ts_ in (js_types or {}).values():
        roots.update(ts_)
    for _, _, t in adapt:
        c = functype_of(base, t)
        for v in c["ps"] + c["rs"]:
            if v[0] == "ref" and v[2] >= 0:
                roots.add(v[2])
    cl = Closure(base, sorted(roots))
    own = {}
    own_list = []

    def own_type(ps, rs):
        key = (tuple(ps), tuple(rs))
        if key not in own:
            own[key] = cl.ntypes + len(own_list)
            own_list.append(key)
        return own[key]

    host = []   # (py_name, ps, rs)
    host_idx = {}

    def host_fn(nm, ps, rs):
        if nm not in host_idx:
            host_idx[nm] = len(host)
            host.append((nm, tuple(ps), tuple(rs)))
            own_type(ps, rs)
        return host_idx[nm]

    # the helpers' host functions first (their indices are fixed before any relay's)
    for nm, ps, rs in [("sb_push", [I32], []), ("sb_take", [], [EXTERNREF]), ("str_len", [EXTERNREF], [I32]),
                       ("str_char", [EXTERNREF, I32], [I32]), ("nomatch", [I32], [])]:
        host_fn("py." + nm, ps, rs)
    for mod, nm, t in adapt:
        if (mod, nm) in ARRAY_SPECIALS or (mod, nm) in NOOP_SPECIALS:
            continue
        c = functype_of(base, t)
        host_fn(mod + "." + nm, [host_valtype(base, v) for v in c["ps"]], [host_valtype(base, v) for v in c["rs"]])
    nimp = len(host)
    # internal functions: hold_any (anyref)->i32, hold_fn (funcref)->i32, get_any (i32)->anyref
    ANYREF_T = ("prim", ANYREF)
    t_hold_any = own_type([ANYREF], [I32])
    t_hold_fn = own_type([FUNCREF], [I32])
    t_get_any = own_type([I32], [ANYREF])
    F_HOLD_ANY, F_HOLD_FN, F_GET_ANY = nimp, nimp + 1, nimp + 2
    funcs = []   # (typeidx, locals [(n, valtype byte)], body bytes, export name or None)

    def hold_body(table):
        # 0 for null (slot 0 stays null), else the new slot: table.grow returns the old size
        return [0x20, 0, 0xD1, 0x04, 0x40, 0x41, 0, 0x0F, 0x0B, 0x20, 0, 0x41, 1, 0xFC, 15, table, 0x0B]

    funcs.append((t_hold_any, [], hold_body(0), "hold_any"))
    funcs.append((t_hold_fn, [], hold_body(1), "hold_fn"))
    funcs.append((t_get_any, [], [0x20, 0, 0x25, 0, 0x0B], "get_any"))

    def cast(ht, nullable, a):
        # ref.cast (null) ht
        a += [0xFB, 0x17 if nullable else 0x16]
        sleb(ht if ht < 0 else cl.R(ht), a)

    exports = {}
    for mod, nm, t in adapt:
        c = functype_of(base, t)
        body = []
        locs = []
        if (mod, nm) in NOOP_SPECIALS:
            body.append(0x0B)
        elif (mod, nm) == ("wasm:js-string", "fromCharCodeArray"):
            # (arr $chars, start, end) -> (ref extern): push each char, take the string
            arr_t = c["ps"][0][2]
            body += [0x02, 0x40, 0x03, 0x40,                         # block loop
                     0x20, 1, 0x20, 2, 0x4E, 0x0D, 1,                 # start >= end -> break
                     0x20, 0, 0x20, 1, 0xFB, 0x0D]                    # array.get_u $chars arr i
            uleb(cl.R(arr_t), body)
            body += [0x10, host_idx["py.sb_push"],
                     0x20, 1, 0x41, 1, 0x6A, 0x21, 1, 0x0C, 0, 0x0B, 0x0B,
                     0x10, host_idx["py.sb_take"], 0xD4, 0x0B]
        elif (mod, nm) == ("wasm:js-string", "intoCharCodeArray"):
            # (str, arr $chars, start) -> i32: n chars written
            arr_t = c["ps"][1][2]
            locs = [(2, I32)]   # local 3 = n, local 4 = i
            body += [0x20, 0, 0x10, host_idx["py.str_len"], 0x21, 3, 0x41, 0, 0x21, 4,
                     0x02, 0x40, 0x03, 0x40,
                     0x20, 4, 0x20, 3, 0x4E, 0x0D, 1,
                     0x20, 1, 0x20, 2, 0x20, 4, 0x6A,
                     0x20, 0, 0x20, 4, 0x10, host_idx["py.str_char"],
                     0xFB, 0x0E]
            uleb(cl.R(arr_t), body)
            body += [0x20, 4, 0x41, 1, 0x6A, 0x21, 4, 0x0C, 0, 0x0B, 0x0B, 0x20, 3, 0x0B]
        else:
            for i, v in enumerate(c["ps"]):
                body += [0x20]
                uleb(i, body)
                hk = heap_kind(base, v)
                if hk == "any":
                    body += [0x10]
                    uleb(F_HOLD_ANY, body)
                elif hk == "func":
                    body += [0x10]
                    uleb(F_HOLD_FN, body)
            body += [0x10]
            uleb(host_idx[mod + "." + nm], body)
            if len(c["rs"]) > 1:
                raise ValueError("gcwasm: multi-value relay " + mod + "." + nm)
            for v in c["rs"]:
                hk = heap_kind(base, v)
                if hk == "any":
                    body += [0x25, 0]
                    cast(v[2], v[1] == 0x63, body)
                elif hk == "func":
                    raise ValueError("gcwasm: a typed function ref result " + mod + "." + nm)
                elif v[0] == "ref" and v[1] == 0x64:
                    body.append(0xD4)   # ref.as_non_null
            body.append(0x0B)
        ex = "a." + mod + "." + nm
        exports[(mod, nm)] = ex
        funcs.append((cl.R(t), locs, body, ex))
    # run_fn1(obj handle, fn handle): call a held typed function ref of type (ref null $T) -> [] on a held object
    for nm, fti in extra_exports:
        fc = functype_of(base, fti)
        p0 = fc["ps"][0]
        body = [0x20, 0, 0x25, 0]
        cast(p0[2], True, body)
        body += [0x20, 1, 0x25, 1]
        cast(fti, False, body)
        body += [0x14]
        uleb(cl.R(fti), body)
        body.append(0x0B)
        funcs.append((own_type([I32, I32], []), [], body, nm))

    # call<n>(f handle, a0..an-1 externref) -> externref: the image's JS-callable functions called from the host.
    # wasmtime 45's C API aborts type-checking a host call of a function whose type sits in the image's rec groups
    # (crates/environ/src/types.rs:1264, measured 04:12 ET); here the call is wasm's: ref.test each candidate type,
    # ref.cast, call_ref. A function of no candidate type traps (unreachable).
    for n, cands in sorted((js_types or {}).items()):
        body = [0x20, 0, 0x25, 1, 0x21, n + 1]       # the held function ref (handle -> funcref table) into a local
        for ti in cands:
            body += [0x20, n + 1, 0xFB, 0x14]
            sleb(cl.R(ti), body)
            body += [0x04, 0x40]                     # if
            for i in range(n):
                body.append(0x20)
                uleb(i + 1, body)
            body += [0x20, n + 1, 0xFB, 0x16]
            sleb(cl.R(ti), body)
            body.append(0x14)
            uleb(cl.R(ti), body)
            if not functype_of(base, ti)["rs"]:
                body += [0xD0, 0x6F]                 # ref.null extern
            body += [0x0F, 0x0B]                     # return, end
        body += [0x41]
        sleb(n, body)
        body += [0x10]
        uleb(host_idx["py.nomatch"], body)          # the host names it, then
        body += [0x00, 0x0B]                         # unreachable
        funcs.append((own_type([I32] + [EXTERNREF] * n, [EXTERNREF]), [(1, FUNCREF)], body, "call%d" % n))

    m = bytearray(b"\0asm\x01\0\0\0")
    ts = []
    uleb(len(cl.groups) + len(own_list), ts)
    ts += cl.payload()
    for ps, rs in own_list:
        ts.append(0x60)
        uleb(len(ps), ts)
        ts += list(ps)
        uleb(len(rs), ts)
        ts += list(rs)
    section(1, ts, m)
    ib = []
    uleb(len(host), ib)
    for nm, ps, rs in host:
        name("py", ib)
        name(nm, ib)
        ib.append(0)
        uleb(own[(ps, rs)], ib)
    section(2, ib, m)
    fb = []
    uleb(len(funcs), fb)
    for t, _, _, _ in funcs:
        uleb(t, fb)
    section(3, fb, m)
    tb = []
    uleb(2, tb)
    tb += [ANYREF, 0, 1, FUNCREF, 0, 1]
    section(4, tb, m)
    eb = []
    ex_list = [(e, nimp + i) for i, (_, _, _, e) in enumerate(funcs) if e]
    uleb(len(ex_list), eb)
    for e, fi in ex_list:
        name(e, eb)
        eb.append(0)
        uleb(fi, eb)
    section(7, eb, m)
    cb = []
    uleb(len(funcs), cb)
    for _, locs, body, _ in funcs:
        fbody = []
        uleb(len(locs), fbody)
        for n, vt in locs:
            uleb(n, fbody)
            fbody.append(vt)
        fbody += body
        uleb(len(fbody), cb)
        cb += fbody
    section(10, cb, m)
    return bytes(m), host, exports
