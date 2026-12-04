#!/usr/bin/env python3
"""L05 C7 kernel-direct: dynamic binding is PER THREAD in the var read path (tooling, not product code).

python `wasmtime` over the committed kernel.wasm and the assembled vars module (vars.wat -> vars.wasm with wabt), one
SHARED memory, one instance pair (kernel + vars) per thread -- what the mesh hosts do: wasm globals are per instance, so
each pair carries its own binding stack (kernel bnd.vs ThreadUnsafe_BND_TOP / _N) while the slab and the var table
(vars.vs, header cell 264) are one. Drives the REAL readers a compiled program's var reads reach (vars.vs vr-get,
vr-find-str; program_runtime.vs $vrc and var_lookup ask kernel/bnd_slot the same way) and the REAL writers (vr-set, the
root; vr-put-absent, the place made once).

    kernel_bindings.py [--kernel <kernel.wasm>] [--vars <vars.wasm>] [--threads N] [--iters N]

Defaults: the tree's vs/src/vs/kernel/wasm/kernel.wasm, and vars.wat assembled into a temp file. Prints PASS/FAIL per
check and `KERNEL-BINDINGS: n/m PASS`; exit 0 only when every check passes. The contract is Clojure's (VSv1
runtime.js _conveyedBindings :5733-5760): `binding` binds for the current thread only, a thread that binds nothing
reads the root, set! of a binding changes that thread's binding, alter-var-root changes the root every unbound thread
reads. The checks named iso/own/root are vs/wasm-threads/tests/progs/bindings.vs's rows one layer down."""
import ctypes, os, subprocess, sys, tempfile, threading
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):   # wasmtime-py 45.0.0 wraps a SharedMemory pointer twice (vs/term/hosts/wasmtime/vs-mesh)
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

HERE = os.path.dirname(os.path.abspath(__file__))
KDIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "src", "vs", "kernel", "wasm"))

def engine():
    c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
    return w.Engine(c)

class Thread:
    """one thread's instances: the kernel (its own globals: its own binding stack) and vars over it, one shared memory"""
    def __init__(self, eng, kmod, vmod, mem):
        self.store = w.Store(eng)
        kl = w.Linker(eng); kl.define(self.store, "env", "memory", mem)
        self.k = kl.instantiate(self.store, kmod).exports(self.store)
        vl = w.Linker(eng); vl.define(self.store, "env", "memory", mem)
        for imp in vmod.imports:
            if imp.module == "env": continue
            if imp.module == "kernel": vl.define(self.store, "kernel", imp.name, self.k[imp.name])
            else:
                def boom(*a, _n=imp.module + "/" + imp.name): raise RuntimeError("stub called: " + _n)
                vl.define(self.store, imp.module, imp.name, w.Func(self.store, imp.type, boom))
        self.v = vl.instantiate(self.store, vmod).exports(self.store)
    def kf(self, n, *a): return self.k[n](self.store, *a)
    def vf(self, n, *a):
        try: f = self.v[n]
        except KeyError: return None          # an older vars module (a negative control) lacks the export: the check fails
        return f(self.store, *a)
    # the binding verbs program_runtime.vs's push-thread-bindings / pop-thread-bindings make (bpush / bpop)
    def bind(self, pairs):
        self.kf("bnd_frame")
        for nm, val in pairs: self.kf("bnd_push", nm, val)
    def unbind(self): return self.kf("bnd_pop_frame")
    def get(self, nm): return self.vf("vr-get", nm)
    def find(self, nm): return self.vf("vr-find-str", nm)
    def root(self, nm): return self.vf("vr-find-root", nm)

class World:
    def __init__(self, kpath, vpath, nthreads):
        self.eng = engine()
        self.kmod = w.Module.from_file(self.eng, kpath); self.vmod = w.Module.from_file(self.eng, vpath)
        self.mem = w.SharedMemory(self.eng, w.MemoryType(w.Limits(2048, 32768), shared=True))
        # every instance first (instantiation re-runs the kernel's active data segments into the shared memory, as the
        # mesh hosts order it: vs-mesh / mesh.mjs instantiate every thread before main runs)
        self.t = [Thread(self.eng, self.kmod, self.vmod, self.mem) for _ in range(nthreads)]
        base = ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
        for i in range(32): ctypes.c_uint8.from_address(base + 592 + i).value = os.urandom(1)[0]   # the slab's salt
        self.base = base
    def write(self, off, data): ctypes.memmove(self.base + off, data, len(data))
    def name(self, text):
        a = self.t[0]; b = a.kf("alloc_block", 2); self.write(b, text)
        r = a.kf("string_intern", b, len(text)); a.kf("free_block_off", b); assert r > 0, r; return r
    def fresh_name(self, text):
        """a name string NOT interned: a second string of the same bytes (the readers compare names by content)"""
        a = self.t[0]; b = a.kf("alloc_block", 2); self.write(b, text)
        r = a.kf("string_intern", b, len(text)); assert r > 0, r; return r
    def box(self, v, t=None):
        a = t or self.t[0]; b = a.kf("alloc_block", 3); assert b > 0, b
        a.kf("eve_int32_cid", b); ctypes.c_int32.from_address(self.base + b + 16).value = v; return b
    def newmap(self, n, off=0):
        a = self.t[0]; r = a.kf("hm_create")
        for i in range(n): r = a.kf("hm_assoc_off", r, self.box(off + i), self.box(i))
        return r
    def unbox(self, b): return ctypes.c_int32.from_address(self.base + b + 16).value if b and b > 0 else None
    def held(self, b): return self.t[0].kf("retire_ledger_count", b)

results = []
def check(name, cond, detail=""):
    results.append(bool(cond))
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)

def main():
    args = sys.argv[1:]
    def opt(flag, dflt):
        if flag in args:
            i = args.index(flag); v = args[i + 1]; del args[i:i + 2]; return v
        return dflt
    kpath = opt("--kernel", os.path.join(KDIR, "kernel.wasm"))
    vpath = opt("--vars", None)
    nthr = int(opt("--threads", "4")); iters = int(opt("--iters", "5000"))
    if vpath is None:
        vpath = os.path.join(tempfile.mkdtemp(prefix="kbind."), "vars.wasm")
        subprocess.run(["wat2wasm", "--enable-threads", "--enable-exceptions", "--enable-multi-memory",
                        os.path.join(KDIR, "vars.wat"), "-o", vpath], check=True)

    W = World(kpath, vpath, max(2, nthr)); A, B = W.t[0], W.t[1]
    x = W.name(b"user/*x*"); x2 = W.fresh_name(b"user/*x*")
    r1 = W.box(1); A.vf("vr-set", x, r1)                       # (def ^:dynamic *x* 1)
    check("root: a var set on one thread reads the same root on every thread", W.unbox(B.get(x)) == 1 and W.unbox(A.get(x)) == 1)
    check("no binding in force on a fresh thread (bnd_n = 0)", A.kf("bnd_n") == 0 and B.kf("bnd_n") == 0)

    v5 = W.box(5); A.bind([(x, v5)])                           # worker A: (binding [*x* 5] ...)
    check("own: A reads its binding (vr-get)", W.unbox(A.get(x)) == 5)
    check("own: A reads its binding by a name string of the same bytes (vr-find-str, content-compared)", W.unbox(A.find(x2)) == 5)
    check("iso: B, which bound nothing, reads the ROOT while A's binding is in force (bindings.vs iso= 1)",
          W.unbox(B.get(x)) == 1 and W.unbox(B.find(x)) == 1, f"B reads {W.unbox(B.get(x))}")
    check("root: vr-find-root answers the table's row under A's binding", W.unbox(A.root(x)) == 1)
    # the hold protocol on a collection value (the ledger records collection roots, as vars.vs vr_set's holds do)
    m = W.newmap(20, off=300); c0 = W.held(m); A.bind([(x, m)]); c1 = W.held(m); A.unbind(); c2 = W.held(m)
    check("a binding holds its value while bound and releases it at the pop (ledger count: none / 1 / 0; -1 = no entry)",
          c0 <= 0 and c1 == 1 and c2 <= 0, f"count before/bound/after {c0}/{c1}/{c2}")

    v3 = W.box(3); v4 = W.box(4); B.bind([(x, v4)])            # worker B binds its own
    check("own: two threads each read their own binding (bindings.vs own= [3 4] one layer down)",
          W.unbox(A.get(x)) == 5 and W.unbox(B.get(x)) == 4)
    A.bind([(x, v3)])                                          # A nests a frame
    check("A's newest frame shadows its older binding", W.unbox(A.get(x)) == 3 and W.unbox(B.get(x)) == 4)
    A.unbind()
    check("pop: A reads its older binding again", W.unbox(A.get(x)) == 5)
    p = A.kf("bnd_slot", x); A_set = W.box(55); ctypes.c_int32.from_address(W.base + p).value = A_set   # set! of A's binding (rt-var-set-binding!: the slot bnd_slot answers)
    check("set!: replacing A's binding's value changes A only (B's binding and the root stand)",
          W.unbox(A.get(x)) == 55 and W.unbox(B.get(x)) == 4 and W.unbox(A.root(x)) == 1)
    ctypes.c_int32.from_address(W.base + p).value = v5
    A.unbind()
    check("pop: A reads the root again; B still its binding", W.unbox(A.get(x)) == 1 and W.unbox(B.get(x)) == 4)
    check("pop with no frame open answers 0 and changes nothing", A.unbind() == 0 and A.kf("bnd_n") == 0)
    r9 = W.box(9); A.vf("vr-set", x, r9)                      # (alter-var-root #'*x* (constantly 9)) on A
    check("root: alter-var-root reaches every unbound thread, never a bound one",
          W.unbox(A.get(x)) == 9 and W.unbox(B.get(x)) == 4 and W.unbox(B.root(x)) == 9)
    B.unbind()
    check("pop: B reads the new root", W.unbox(B.get(x)) == 9)

    # a frame of 300 pairs (3 class-9 blocks of 135): every name found, popped in one call, blocks freed
    names = [W.name(b"user/*v%d*" % i) for i in range(300)]
    vals = [W.box(1000 + i) for i in range(300)]
    A.bind(list(zip(names, vals)))
    ok = all(W.unbox(A.find(names[i])) == 1000 + i for i in range(0, 300, 7))
    check("a 300-pair frame across three blocks: every name answers its value", ok and A.kf("bnd_n") == 301)
    A.unbind()
    check("one pop drops the whole frame", A.kf("bnd_n") == 0 and A.find(names[5]) == 0)

    # REAL threads (the package's calls release the GIL): every thread binds *x* to its own value, reads it back and
    # pops, `iters` times, while the others do the same -- no thread may ever read another's binding or the root
    vals = [W.box(100 + i, W.t[i]) for i in range(len(W.t))]
    bad = [0] * len(W.t); go = threading.Barrier(len(W.t))
    def run(i):
        t = W.t[i]; mine = vals[i]; go.wait()
        for _ in range(iters):
            t.bind([(x, mine)])
            if t.get(x) != mine: bad[i] += 1
            t.unbind()
            if W.unbox(t.get(x)) != 9: bad[i] += 1
    th = [threading.Thread(target=run, args=(i,)) for i in range(len(W.t))]
    for q in th: q.start()
    for q in th: q.join()
    check(f"concurrent: {len(W.t)} OS threads x {iters} bind/read/pop, never another thread's binding nor a stale root",
          sum(bad) == 0, f"wrong reads per thread {bad}")

    # vr-put-absent (C13/C16's place made once): every thread makes the same new rows at once; one value lands per row
    # and every thread answers it
    rows = [W.name(b"user/ place-%d" % i) for i in range(200)]
    got = [[0] * len(rows) for _ in W.t]; go2 = threading.Barrier(len(W.t))
    mine = [[W.box(i * 1000 + j, W.t[i]) for j in range(len(rows))] for i in range(len(W.t))]
    def put(i):
        t = W.t[i]; go2.wait()
        for j, nm in enumerate(rows): got[i][j] = t.vf("vr-put-absent", nm, mine[i][j])
    th = [threading.Thread(target=put, args=(i,)) for i in range(len(W.t))]
    for q in th: q.start()
    for q in th: q.join()
    agree = all(len({got[i][j] for i in range(len(W.t))}) == 1 for j in range(len(rows)))
    stored = all(A.root(rows[j]) == got[0][j] for j in range(len(rows)))
    check(f"vr-put-absent: {len(W.t)} threads racing on {len(rows)} new rows -- one value lands per row and all answer it",
          agree and stored)

    n = sum(results)
    print(f"KERNEL-BINDINGS: {n}/{len(results)} PASS (kernel {os.path.basename(kpath)}, {len(W.t)} threads)")
    sys.exit(0 if n == len(results) else 1)

if __name__ == "__main__":
    main()
