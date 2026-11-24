"""late — the late-module linker of a TeaVM image, in Python: multi-bodied/teavm/late/host/late-host.mjs, read and
ported. The in-image compiler (spike.late.LateCompiler) streams a "late object" through late.put and asks late.link
for it: its bridge imports, its static globals, one wasm body per JVM method. Here it is assembled against the
CONTRACT — the closure of the base's rec groups its bridges and tag name, re-indexed, byte for byte the base's shapes,
so its (ref null $java.lang.Object) is the base's — and instantiated with the base's own exports.

The JS host called late functions through JavaScript arrays of functions (L[c][m](...)). Here every late function goes
into ONE funcref table, at a slot the host records per (class, method); every dispatcher — the base's late.c<k> /
late.t<sig> imports and each late module's "late:d:<sig>" / "late:s:<sig>" imports — is a wasm body that asks the host
for the slot (py.slot, i32s only), takes the function ref from the table, casts it to its own signature and calls it
(call_ref). Nothing GC-typed crosses into Python."""

import gcwasm
from gcwasm import uleb, sleb, name, section, I32, I64, F32, F64

SIG = {"I": I32, "J": I64, "F": F32, "D": F64}


class Contract:
    def __init__(self, base):
        self.base = base
        ex = base["exports"]
        k, gf = ex["lr_gf"]
        self.obj_t = base["types"][base["func_types"][gf]]["c"]["ps"][0][2]
        k, tag_i = ex["teavm.javaException"]
        self.tag_t = base["tags"][tag_i]
        self.thr_t = base["types"][self.tag_t]["c"]["ps"][0][2]
        roots = [self.obj_t, self.thr_t, self.tag_t]
        self.bridges = {}
        for nm, (kind, idx) in ex.items():
            if kind == 0 and (nm.startswith("lb") or nm.startswith("lr_")):
                t = base["func_types"][idx]
                self.bridges[nm] = t
                roots.append(t)
        # and the base's own late.* imports (the dispatchers are given bodies of exactly those types)
        for mod, _, kind, t in base["imports"]:
            if kind == 0 and mod == "late":
                roots.append(t)
        self.cl = gcwasm.Closure(base, roots)
        self.payload = self.cl.payload()
        self.obj = self.cl.R(self.obj_t)
        self.thr = self.cl.R(self.thr_t)
        self.tag = self.cl.R(self.tag_t)

    def vt(self, ch, a):
        if ch == "O":
            a.append(0x63)
            sleb(self.obj, a)
        else:
            a.append(SIG[ch])


class Types:
    """a type section: the contract's payload, then this module's own func types by signature string 'PS>RS'"""

    def __init__(self, c):
        self.c = c
        self.own = {}
        self.order = []

    def sig(self, s):
        if s not in self.own:
            self.own[s] = self.c.cl.ntypes + len(self.order)
            self.order.append(s)
        return self.own[s]

    def raw(self, ps, rs):
        key = ("raw", tuple(ps), tuple(rs))
        if key not in self.own:
            self.own[key] = self.c.cl.ntypes + len(self.order)
            self.order.append(key)
        return self.own[key]

    def section(self, m):
        ts = []
        uleb(len(self.c.cl.groups) + len(self.order), ts)
        ts += self.c.payload
        for s in self.order:
            ts.append(0x60)
            if isinstance(s, tuple):
                _, ps, rs = s
                uleb(len(ps), ts)
                ts += list(ps)
                uleb(len(rs), ts)
                ts += list(rs)
            else:
                ps, rs = s.split(">")
                uleb(len(ps), ts)
                for ch in ps:
                    self.c.vt(ch, ts)
                uleb(len(rs), ts)
                for ch in rs:
                    self.c.vt(ch, ts)
        section(1, ts, m)


def dispatch_body(ts, nparams, target_sig, slot_fn, table, prefix):
    """the body of a dispatcher: push params [0, nparams) — the target's arguments — then the slot from `prefix`
    (instructions leaving (c, m) on the stack for py.slot), table.get, ref.cast (ref $target), call_ref"""
    b = []
    for i in range(nparams):
        b.append(0x20)
        uleb(i, b)
    b += prefix
    b.append(0x10)
    uleb(slot_fn, b)
    b += [0x25]
    uleb(table, b)
    t = ts.sig(target_sig)
    b += [0xFB, 0x16]
    sleb(t, b)
    b.append(0x14)
    uleb(t, b)
    b.append(0x0B)
    return b


def sig_char(v):
    if v[0] == "ref":
        return "O"
    return {I32: "I", I64: "J", F32: "F", F64: "D"}[v[1]]


class Late:
    def __init__(self, store, base, wasmtime_mod):
        self.w = wasmtime_mod
        self.store = store
        self.base = base
        self.c = Contract(base)
        self.buf = bytearray()
        self.slots = {}
        self.table = None
        self.base_exports = None
        self.stats = {"modules": 0, "bytes": 0}

    # the funcref table every late function lives in
    def make_table(self):
        w = self.w
        self.table = w.Table(self.store, w.TableType(w.ValType.funcref(), w.Limits(1, None)), None)
        return self.table

    def slot(self, c, m):
        s = self.slots.get((c, m))
        if s is None:
            print("SISTER-REFUSE late: no function (%d, %d) linked" % (c, m), flush=True)
            return 0
        return s

    # ── the base's late.c<k> / late.t<sig> dispatchers: built into a module of their own, exported by import name ──
    def base_dispatchers(self, names):
        """names: the base's late imports that are dispatchers (c<k>, t<sig>, the type index each has in the base).
        c<k>(c, m, self, a0..ak-1) -> O  calls L[c][m](self, a0..);  t<sig>(c, m, xs...) -> r  calls L[c][m](xs...)"""
        ts = Types(self.c)
        imps = [("py", "slot", 0, ts.raw([I32, I32], [I32]))]
        funcs = []
        for nm, ti in names:
            ft = gcwasm.functype_of(self.base, ti)
            n = len(ft["ps"])
            # the target's signature is the import's after (c, m), every ref an O (t<sig> names spell a receiver 'p')
            target = "".join(sig_char(v) for v in ft["ps"][2:]) + ">" + "".join(sig_char(v) for v in ft["rs"])
            body = []
            for i in range(2, n):
                body.append(0x20)
                uleb(i, body)
            body += [0x20, 0, 0x20, 1, 0x10, 0, 0x25, 0]
            t = ts.sig(target)
            body += [0xFB, 0x16]
            sleb(t, body)
            body.append(0x14)
            uleb(t, body)
            body.append(0x0B)
            funcs.append((self.c.cl.R(ti), body, nm))
        return self._module(ts, imps, funcs, table_import=True)

    def _module(self, ts, imps, funcs, table_import=False, tag_import=False, globals_=b"", start_imports=()):
        m = bytearray(b"\0asm\x01\0\0\0")
        ts.section(m)
        ib = []
        n_imp = len(imps) + (1 if table_import else 0) + (1 if tag_import else 0)
        uleb(n_imp, ib)
        for mod, nm, kind, t in imps:
            name(mod, ib)
            name(nm, ib)
            ib.append(0)
            uleb(t, ib)
        if table_import:
            name("py", ib)
            name("table", ib)
            ib += [0x01, 0x70, 0x00, 0x01]
        if tag_import:
            name("b", ib)
            name("teavm.javaException", ib)
            ib += [0x04, 0x00]
            uleb(self.c.tag, ib)
        section(2, ib, m)
        fb = []
        uleb(len(funcs), fb)
        for t, _, _ in funcs:
            uleb(t, fb)
        section(3, fb, m)
        if globals_:
            section(6, globals_, m)
        eb = []
        uleb(len(funcs), eb)
        nf = len(imps)
        for i, (_, _, e) in enumerate(funcs):
            name(e, eb)
            eb.append(0)
            uleb(nf + i, eb)
        section(7, eb, m)
        cb = []
        uleb(len(funcs), cb)
        for _, body, _ in funcs:
            fbody = body[1:] if body[:1] == [None] else [0] + body
            uleb(len(fbody), cb)
            cb += fbody
        section(10, cb, m)
        return bytes(m)

    # ── the late object -> a module ──
    def assemble(self, u8):
        r = gcwasm.Reader(bytes(u8))
        imports = [r.name() for _ in range(r.uleb())]
        globals_k = [r.u8() for _ in range(r.uleb())]
        funcs = []
        for _ in range(r.uleb()):
            sig = r.name()
            ln = r.uleb()
            funcs.append((sig, r.b[r.p:r.p + ln]))
            r.p += ln
        ts = Types(self.c)
        for sig, _ in funcs:
            ts.sig(sig)
        late_imps = []
        for nm in imports:
            if nm.startswith("late:"):
                k = nm.index(":", 5)
                late_imps.append((nm, nm[5:k], nm[k + 1:]))
                ts.sig(nm[k + 1:])
        m = bytearray(b"\0asm\x01\0\0\0")
        ts.section(m)
        ib = []
        uleb(len(imports) + 1, ib)
        for nm in imports:
            if nm.startswith("late:"):
                k = nm.index(":", 5)
                name("late", ib)
                name(nm, ib)   # the glue module exports each dispatcher under the import's full name
                ib.append(0)
                uleb(ts.sig(nm[k + 1:]), ib)
                continue
            t = self.c.bridges.get(nm)
            if t is None:
                raise ValueError("late: base has no export " + nm)
            name("b", ib)
            name(nm, ib)
            ib.append(0)
            uleb(self.c.cl.R(t), ib)
        name("b", ib)
        name("teavm.javaException", ib)
        ib += [0x04, 0x00]
        uleb(self.c.tag, ib)
        section(2, ib, m)
        fb = []
        uleb(len(funcs), fb)
        for sig, _ in funcs:
            uleb(ts.sig(sig), fb)
        section(3, fb, m)
        if globals_k:
            gb = []
            uleb(len(globals_k), gb)
            for k in globals_k:
                if k == 0:
                    gb.append(0x63)
                    sleb(self.c.obj, gb)
                    gb += [1, 0xD0]
                    sleb(self.c.obj, gb)
                elif k == 1:
                    gb += [0x7F, 1, 0x41, 0]
                elif k == 2:
                    gb += [0x7E, 1, 0x42, 0]
                elif k == 3:
                    gb += [0x7D, 1, 0x43, 0, 0, 0, 0]
                else:
                    gb += [0x7C, 1, 0x44, 0, 0, 0, 0, 0, 0, 0, 0]
                gb.append(0x0B)
            section(6, gb, m)
        eb = []
        uleb(len(funcs), eb)
        for k in range(len(funcs)):
            name("f%d" % k, eb)
            eb.append(0)
            uleb(len(imports) + k, eb)
        section(7, eb, m)
        cb = []
        uleb(len(funcs), cb)
        for _, body in funcs:
            uleb(len(body), cb)
            cb += body
        section(10, cb, m)
        return bytes(m), len(funcs), late_imps

    def glue(self, late_imps):
        """the "late:d:<sig>" / "late:s:<sig>" dispatchers one late module imports.
        d(xs..., c, k): v = lr_vt(xs[0], c, k); L[v >>> 16][v & 0xffff](xs...)     s(xs..., c, m): L[c][m](xs...)"""
        ts = Types(self.c)
        slot_t = ts.raw([I32, I32], [I32])
        lr_vt_t = self.c.bridges["lr_vt"]
        imps = [("py", "slot", 0, slot_t), ("b", "lr_vt", 0, self.c.cl.R(lr_vt_t))]
        funcs = []
        for full, field, sig in late_imps:
            ps, rs = sig.split(">")
            n = len(ps) - 2
            target = ps[:n] + ">" + rs
            if field == "d":
                prefix = [0x20, 0, 0x20, n, 0x20, n + 1, 0x10, 1,      # v = lr_vt(xs0, c, k)
                          0x22, n + 2,                                   # local.tee v
                          0x41, 16, 0x76,                                # v >>> 16
                          0x20, n + 2, 0x41]
                sleb(0xFFFF, prefix)
                prefix += [0x71]                                         # v & 0xffff
                body = dispatch_body(ts, n, target, 0, 0, prefix)
                body = [1, 1, I32] + body   # one local: v
            elif field == "s":
                body = [0] + dispatch_body(ts, n, target, 0, 0, [0x20, n, 0x20, n + 1])
            else:
                raise ValueError("late: dispatcher field " + field)
            funcs.append((ts.sig(sig), [None] + body, full))
        return self._module(ts, imps, funcs, table_import=True)

    def link(self, cls):
        w = self.w
        try:
            mbytes, nf, late_imps = self.assemble(self.buf)
            mod = w.Module(self.store.engine, mbytes)
            gx = None
            if late_imps:
                g = w.Module(self.store.engine, self.glue(late_imps))
                gx = w.Instance(self.store, g, [self.py_slot, self.base_exports["lr_vt"], self.table]).exports(self.store)
            args = []
            for imp in mod.imports:
                if imp.module == "b":
                    args.append(self.base_exports[imp.name])
                else:
                    args.append(gx[imp.name])
            inst = w.Instance(self.store, mod, args)
            ex = inst.exports(self.store)
            for k in range(nf):
                ix = self.table.grow(self.store, 1, ex["f%d" % k])
                self.slots[(cls, k)] = ix
            self.stats["modules"] += 1
            self.stats["bytes"] += len(mbytes)
            if self.stats["modules"] == 1:
                print("LATE-CONTRACT types=%d groups=%d bridges=%d" % (self.c.cl.ntypes, len(self.c.cl.groups),
                                                                      len(self.c.bridges)), flush=True)
            return 0
        except Exception as e:  # noqa: BLE001
            print("LATE-LINK-FAIL class %d %s: %s" % (cls, type(e).__name__, str(e)[:1500]), flush=True)
            return 1
        finally:
            self.buf = bytearray()

    def host_functions(self):
        """the base's prim-typed late imports (put, link, objIdx, thrIdx, s0)"""
        def s0(c, m):
            self.table.get(self.store, self.slot(c, m))(self.store)
        return {"put": lambda b: self.buf.append(b & 255), "link": self.link, "objIdx": lambda: self.c.obj,
                "thrIdx": lambda: self.c.thr, "s0": s0}
