#!/usr/bin/env python3
"""ks_route_direct.py <kernel.wasm> [<vars.wasm> [<program-runtime.wasm> [<runtime.wasm>]]] — the class-(d) atomic words of eve_core.vs and the vars.vs
identity cache, read across ks_enable / ks_disable and born under the keystream (P0 D2, model-migration Phase 0, [G1],
2026-10-30).

The pin of D2's fix (tooling, not product code: python3, the published `wasmtime` package, kernel.wasm over one shared
memory, fuel-bounded where a call can spin). Each word below sits in block bytes, which ks_migrate XORs in place at the
encryption flip; read or written by a raw atomic it is read as ciphertext. The fix routes every one through ks.vs's
domain-translating ops (ks_atomic_load32/store32/cas32/add32, ks_atomic_load64/store64/cas64), so each check below
reads the plaintext value the semantics give:

  OPS     ks_atomic_store64 and ks_atomic_add32 (ks.vs, the two ops D2 adds): exported; plaintext-domain results with
          the keystream off and on; the i64 word agrees with the lowered domain (ks_load64); off again, memory holds
          the plaintext.
  (L-*)   retired with the lazy.vs IR-thunk node they read (lazy_seq_create / lazy_realize and the ir_lit_i32 thunk:
          model-migration P0 deleted the node with the kernel interpreter, c0915d96b; THE TRAIN composes both).
  E-*     eve_core.vs ec_lz_force (the LAZY's publish cell): `(take 2 (cons 5 (7)))` forced OFF then flipped
          (E-FLIP), made and forced ON on an empty slab (E-BORN), forced ON then flipped OFF (E-OFF).
  V-*     the vars.vs identity cache (vr_cached / vr_cache_fill), given <vars.wasm>: the cut leg's module, i.e. the
          K1 emit of vars.vs (`KERNEL_KEYSTREAM=1 toolchain/dsl-emit … src/vs/kernel/wasm/vars.vs …`, assembled),
          instantiated over the kernel's exports: an entry filled OFF answers after the flip (V-FLIP); an entry filled
          ON is ciphertext in memory and answers after the disable (V-OFF); an overwrite shuts the entry out (V-OVER).
          vars.vs is a cut port module (not in kernel.wasm). Its program/* imports (katom, kcas, leg!buf) are the REAL
          program-runtime's — the K1 emit of src/vs/kernel/wasm/program_runtime.vs, assembled (<program-runtime.wasm>;
          default: program-runtime-k1.wasm beside <vars.wasm>) — and its runtime/* imports the real runtime.wasm
          (<runtime.wasm>; default: the committed src/vs/kernel/wasm/runtime.wasm), both instantiated over this kernel
          in its store, as the cut binds them (each import the export of its name). The registry is an atom of Vars
          (Act 2 U2.1b): vr-set's first intern mints it through program/katom and swaps it with program/kcas, which
          need program-runtime's own internals, so neither may be a stub or a hand twin (Act 5 BUILD 3b, 2026-10-31:
          the stubbed katom trapped V-FLIP's first vr-set). What is left a stub that raises — closures/*, and
          program-runtime's own vars/* and bake/* imports — the V- paths never reach (a raise names it). Without a
          program-runtime module the V- link check FAILS, naming it; no V- row is skipped.

On the shipped kernel de99903175e3abf5 (raw atomics at these sites, no ks_atomic_store64 / add32) the L-, E- and OPS
checks that crossed a flip FAILED (the L- rows since retired with the node); with the shipped cut's vars emit the V- checks that cross a flip FAIL. Prints one PASS /
FAIL line per check, then `KS-ROUTE-DIRECT: <p> passed, <f> failed`; exit 0 only when nothing failed."""
import ctypes, importlib.util, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", ".."))
_s = importlib.util.spec_from_file_location("v3_layout", os.path.join(VS, "test", "core-census", "v3_layout.py"))
L = importlib.util.module_from_spec(_s); _s.loader.exec_module(L)
w = L._wasmtime()

GAK_AT = 1024          # 32 bytes in the header band (ks_migration_test.vs uses the same cell)
GAK = b"0123456789abcdef0123456789abcdef"
FUEL_SETUP = 10 ** 12
FUEL_BOUND = 10 ** 8   # a correct call below takes a few thousand instructions; a spin runs until this is gone
M64 = (1 << 64) - 1


npass = nfail = 0
def check(name, cond, detail=""):
    global npass, nfail
    if cond: npass += 1
    else: nfail += 1
    print(("PASS " if cond else "FAIL ") + name + (("  [" + str(detail) + "]") if detail != "" else ""), flush=True)

def u32(v): return v & 0xFFFFFFFF
def s64(v):
    v &= M64
    return v - (1 << 64) if v >> 63 else v

class World:
    """kernel.wasm in its own store and shared memory, fuel metered (set before instantiation: the kernel may run a start fn)"""
    def __init__(self, engine, module):
        self.engine = engine
        self.mem = L.mk_memory(engine)
        self.store = w.Store(engine); self.store.set_fuel(FUEL_SETUP)
        lk = w.Linker(engine); lk.define(self.store, "env", "memory", self.mem)
        self.inst = lk.instantiate(self.store, module)
        self.ex = self.inst.exports(self.store)
    def has(self, n): return n in self.ex
    def f(self, n, *a):
        self.store.set_fuel(FUEL_SETUP)
        return self.ex[n](self.store, *a)
    def bounded(self, fn, *a):
        """call fn(store, *a) under FUEL_BOUND fuel: (result, None) or (None, the trap's reason)"""
        self.store.set_fuel(FUEL_BOUND)
        try:
            return fn(self.store, *a), None
        except Exception as e:  # a wasm trap (fuel, unreachable, out of bounds) or a stub's raise: its reason
            lines = [x.strip() for x in str(e).splitlines() if x.strip()]
            why = next((x for x in lines if "wasm trap" in x or "stub called" in x), None)
            if why is None and "Caused by:" in lines: why = lines[lines.index("Caused by:") + 1]
            return None, "TRAP " + (why or (lines[0] if lines else type(e).__name__))
        finally:
            self.store.set_fuel(FUEL_SETUP)
    def call(self, n, *a): return self.bounded(self.ex[n], *a)
    def base(self): return ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
    def raw32(self, off): return ctypes.cast(self.base() + off, ctypes.POINTER(ctypes.c_uint32))[0]
    def raw64(self, off): return ctypes.cast(self.base() + off, ctypes.POINTER(ctypes.c_uint64))[0]
    def write(self, off, data): ctypes.memmove(self.base() + off, data, len(data))
    def salt(self): self.write(592, os.urandom(32)); return self
    def boot(self):
        r = self.f("eve_bootstrap"); assert r == 1, f"eve_bootstrap -> {r}"; return self
    def enable(self):
        self.write(GAK_AT, GAK); r = self.f("ks_enable", GAK_AT); self.f("ks_sync"); return r
    def disable(self):
        r = self.f("ks_disable"); self.f("ks_sync"); return r
    def box(self, v):
        """an INT32 box written through the shims (the posture's domain)"""
        b = self.f("alloc_block", 3); assert b > 0, b
        self.f("eve_int32_cid", b); self.f("ks_store32", b + 16, v); return b
    def intern(self, text):
        b = self.f("alloc_block", 2); assert b > 0, b
        for i, c in enumerate(text): self.f("ks_store8", b + i, c)
        r = self.f("string_intern", b, len(text)); assert r > 0, r; return r

def world(): return World(ENG, MOD).salt().boot()

def need(k, names, row):
    miss = [n for n in names if not k.has(n)]
    check(f"{row} the kernel exports {' / '.join(names)}", not miss, "absent: " + " ".join(miss) if miss else "")
    return not miss

# ── OPS: the two ops D2 adds ──
def row_ops():
    k = world()
    if not need(k, ["ks_atomic_store64", "ks_atomic_add32"], "OPS"): return
    wd = k.f("alloc_block", 5); assert wd > 0, wd      # a 128-B block (class (d) once its page is keyed)
    a = wd + 16                                         # an i32 word
    q = (wd + 31) & ~7                                  # an 8-aligned i64 word, inside the block, past a
    k.f("ks_atomic_store32", a, 10)
    check("OPS add32 OFF answers the old value; memory holds the sum", k.f("ks_atomic_add32", a, 5) == 10 and k.raw32(a) == 15,
          (k.raw32(a),))
    X, Y, Z = 0x0123456789ABCDEF, 0x1122334455667788, 0x0FEDCBA987654321
    k.f("ks_atomic_store64", q, s64(X))
    check("OPS store64 OFF: memory holds the i64; ks_atomic_load64 reads it", k.raw64(q) == X and (k.f("ks_atomic_load64", q) & M64) == X)
    check("OPS ks_enable over the populated slab", k.enable() == 1)
    got = k.f("ks_atomic_add32", a, 5)
    check("OPS add32 ON answers the old plaintext 15 and adds in the plaintext domain (20); memory is ciphertext",
          got == 15 and k.f("ks_atomic_load32", a) == 20 and k.raw32(a) != 20, (got, k.f("ks_atomic_load32", a), hex(k.raw32(a))))
    k.f("ks_atomic_store64", q, s64(Y))
    check("OPS store64 ON: ks_atomic_load64 and the lowered ks_load64 both read it; memory is ciphertext",
          (k.f("ks_atomic_load64", q) & M64) == Y and (k.f("ks_load64", q) & M64) == Y and k.raw64(q) != Y, hex(k.raw64(q)))
    check("OPS cas64 ON over a store64'd word swaps in the plaintext domain",
          (k.f("ks_atomic_cas64", q, s64(Y), s64(Z)) & M64) == Y and (k.f("ks_atomic_load64", q) & M64) == Z)
    check("OPS ks_disable", k.disable() == 1)
    check("OPS off again: memory holds the plaintext 20 and the i64", k.raw32(a) == 20 and k.raw64(q) == Z,
          (k.raw32(a), hex(k.raw64(q))))

# ── eve_core.vs ──
def lazy57(k):
    """(take 2 (cons 5 (7))): a LAZY over a CONS — eve_core.vs ec_cons, ec_take → ec_lazy_new"""
    nil = k.f("ec_box_nil", 0)
    return k.f("ec_take", k.f("ec_box_i32", 2), k.f("ec_cons", 5, k.f("ec_cons", 7, nil)))

def row_eflip():
    k = world()
    lz = lazy57(k)
    check("E-FLIP ec_first (take 2 (cons 5 (7))) OFF", k.f("ec_first", lz) == 5)
    check("E-FLIP ks_enable over the populated slab", k.enable() == 1)
    r, t = k.call("ec_first", lz)
    check("E-FLIP ec_first of the same LAZY after the flip", t is None and r == 5, t or r)

def row_eborn():
    k = World(ENG, MOD).salt()
    check("E-BORN header cell 0 = 0 before the enable: an empty slab", k.raw32(0) == 0, k.raw32(0))
    check("E-BORN ks_enable over the empty slab", k.enable() == 1)
    k.boot()
    lz = lazy57(k)
    r, t = k.call("ec_first", lz)
    check("E-BORN ec_first of a LAZY made and forced ON", t is None and r == 5, t or r)
    r, t = k.call("ec_first", lz)
    check("E-BORN ec_first again (the published cell)", t is None and r == 5, t or r)

def row_eoff():
    k = world()
    check("E-OFF ks_enable", k.enable() == 1)
    lz = lazy57(k)
    check("E-OFF ec_first forced ON", k.f("ec_first", lz) == 5)
    check("E-OFF ks_disable over the populated slab", k.disable() == 1)
    r, t = k.call("ec_first", lz)
    check("E-OFF ec_first of the same LAZY after the disable", t is None and r == 5, t or r)

# ── the vars.vs identity cache ──
def boom(name):
    def f(*a): raise RuntimeError("stub called: " + name)
    return f

def inst_over(k, mod, provided, missing):
    """mod instantiated in the kernel's store over its memory: each import the export of its name in provided[module]
    (a kernel/* import this kernel lacks is noted in missing), every other import a stub that raises naming itself"""
    args = []
    for imp in mod.imports:
        if imp.module == "env" and imp.name == "memory": args.append(k.mem); continue
        src = provided.get(imp.module)
        if src is not None and imp.name in src: args.append(src[imp.name]); continue
        if imp.module == "kernel": missing.append(imp.name)
        args.append(w.Func(k.store, imp.type, boom(imp.module + "/" + imp.name)))
    return w.Instance(k.store, mod, args).exports(k.store)

def link_vars(k, path):
    """vars over this kernel, its program/* the real program-runtime's and its runtime/* the real runtime.wasm's"""
    if not PRT or not os.path.exists(PRT): return None, ["(no program-runtime module: " + str(PRT) + ")"]
    missing = []
    kx = {e.name: k.ex[e.name] for e in MOD.exports}
    rx = inst_over(k, RTM, {"kernel": kx}, missing)
    rxd = {e.name: rx[e.name] for e in RTM.exports}
    px = inst_over(k, PRM, {"kernel": kx, "runtime": rxd}, missing)
    pxd = {e.name: px[e.name] for e in PRM.exports}
    mod = w.Module.from_file(ENG, path)
    vx = inst_over(k, mod, {"kernel": kx, "runtime": rxd, "program": pxd}, missing)
    if missing: return None, sorted(set(missing))
    return vx, []

def vx_for(k, row):
    vx, missing = link_vars(k, VARS)
    check(f"{row} the vars module links over this kernel", vx is not None, "kernel lacks: " + " ".join(missing) if missing else "")
    return vx

def entry_of(k, s):
    """the cache entry vr_cached reads for name leaf s, and the key it compares (vars.vs vr_cached; cells 272 / 268 raw)"""
    c = k.raw32(272)
    return c + (((s >> 4) & 511) << 4), (s | (k.raw32(268) << 32)) & M64

def vcall(k, vx, n, *a): return k.bounded(vx[n], *a)

def row_vflip():
    k = world(); vx = vx_for(k, "V-FLIP")
    if vx is None: return
    name = k.intern(b"user/d2-flip"); val = k.box(77)
    r, t = vcall(k, vx, "vr-set", name, val); check("V-FLIP vr-set", t is None and r == val, t or r)
    r, t = vcall(k, vx, "vr-get", name); check("V-FLIP vr-get (fills the cache)", t is None and r == val, t or r)
    r, t = vcall(k, vx, "vr-cached", name); check("V-FLIP vr-cached OFF: a hit", t is None and r == val, t or r)
    check("V-FLIP ks_enable over the populated slab", k.enable() == 1)
    r, t = vcall(k, vx, "vr-cached", name); check("V-FLIP vr-cached after the flip: still a hit", t is None and r == val, t or r)
    r, t = vcall(k, vx, "vr-get", name); check("V-FLIP vr-get after the flip", t is None and r == val, t or r)

def row_voff():
    k = world()
    check("V-OFF ks_enable", k.enable() == 1)
    vx = vx_for(k, "V-OFF")
    if vx is None: return
    name = k.intern(b"user/d2-off"); val = k.box(78)
    r, t = vcall(k, vx, "vr-set", name, val); check("V-OFF vr-set ON", t is None and r == val, t or r)
    r, t = vcall(k, vx, "vr-get", name); check("V-OFF vr-get ON (fills the cache)", t is None and r == val, t or r)
    r, t = vcall(k, vx, "vr-cached", name); check("V-OFF vr-cached ON: a hit", t is None and r == val, t or r)
    e, key = entry_of(k, name)
    check("V-OFF the entry's key word is ciphertext in memory (the keystream domain, as the block's lowered init)",
          e > 65536 and k.raw64(e) != key, (hex(e), hex(k.raw64(e)), hex(key)))
    check("V-OFF ks_disable over the populated slab", k.disable() == 1)
    check("V-OFF memory holds the plaintext key after the disable", k.raw64(e) == key, (hex(k.raw64(e)), hex(key)))
    r, t = vcall(k, vx, "vr-cached", name); check("V-OFF vr-cached after the disable: still a hit", t is None and r == val, t or r)

def row_vover():
    k = world(); check("V-OVER ks_enable", k.enable() == 1)
    vx = vx_for(k, "V-OVER")
    if vx is None: return
    name = k.intern(b"user/d2-over"); v1 = k.box(1); v2 = k.box(2)
    vcall(k, vx, "vr-set", name, v1); vcall(k, vx, "vr-get", name)
    r, t = vcall(k, vx, "vr-cached", name); check("V-OVER a hit for the first value", t is None and r == v1, t or r)
    r, t = vcall(k, vx, "vr-set", name, v2); check("V-OVER the overwrite", t is None and r == v2, t or r)
    r, t = vcall(k, vx, "vr-cached", name); check("V-OVER the entry is shut out by the version (a miss)", t is None and r == 0, t or r)
    r, t = vcall(k, vx, "vr-get", name); check("V-OVER vr-get answers the new value", t is None and r == v2, t or r)
    r, t = vcall(k, vx, "vr-cached", name); check("V-OVER the refill hits the new value", t is None and r == v2, t or r)

if __name__ == "__main__":
    if len(sys.argv) < 2: print(__doc__); sys.exit(2)
    KERNEL = os.path.abspath(sys.argv[1]); VARS = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else None
    PRT = (os.path.abspath(sys.argv[3]) if len(sys.argv) > 3
           else (os.path.join(os.path.dirname(VARS), "program-runtime-k1.wasm") if VARS else None))
    RTP = os.path.abspath(sys.argv[4]) if len(sys.argv) > 4 else os.path.join(VS, "src", "vs", "kernel", "wasm", "runtime.wasm")
    import hashlib
    sha = lambda p: hashlib.sha256(open(p, "rb").read()).hexdigest()[:16]
    print(f"KS-ROUTE-DIRECT kernel {KERNEL} sha256 {sha(KERNEL)}" + (f" · vars {VARS} sha256 {sha(VARS)}" if VARS else " · no vars module")
          + (f" · program-runtime {PRT} sha256 {sha(PRT)} · runtime {RTP} sha256 {sha(RTP)}" if VARS and PRT and os.path.exists(PRT) else ""), flush=True)
    c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
    c.consume_fuel = True
    ENG = w.Engine(c); MOD = w.Module.from_file(ENG, KERNEL)
    RTM = w.Module.from_file(ENG, RTP) if VARS else None
    PRM = w.Module.from_file(ENG, PRT) if VARS and PRT and os.path.exists(PRT) else None
    rows = [row_ops, row_eflip, row_eborn, row_eoff]
    if VARS: rows += [row_vflip, row_voff, row_vover]
    for row in rows:
        try:
            row()
        except Exception as e:
            check(f"{row.__name__} ran to its end", False, f"{type(e).__name__}: {str(e).strip()[:200]}")
    print(f"KS-ROUTE-DIRECT: {npass} passed, {nfail} failed ({os.path.basename(KERNEL)}"
          + (f", {os.path.basename(VARS)}" if VARS else "") + ")", flush=True)
    sys.exit(0 if nfail == 0 else 1)
