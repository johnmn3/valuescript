#!/usr/bin/env python3
"""EM4 held half (2026-10-20 ET) — ROWS-DIRECT (tooling, not product code): vars.vs `vr-get-tail`, the registry's tail rule
that program_runtime.vs $var_lookup takes on an unqualified miss, EXECUTED with no builder: kernel.wasm + runtime.wasm + the
vars module assembled from vars.wat (the DSL mirror scripts/dsl-port-gate checks IDENTICAL to vars.vs) on one shared memory,
as rows_direct_crypto.py links its modules; vars' imports from program-runtime and closures are stubs that raise.

The defect (declare_value_ref.vs, MEASURED on the committed builder): a namespace's `(declare seq)` registers `<ns>/seq` as a
nil value row, and a bare value read of clojure.core's `seq` in any other namespace — the analyzer spells a core name bare —
missed the registry and took that row by its tail. The rule now answers only a LANGUAGE namespace's row ("vs." or
"clojure."): the corpus's own bare reads (`-ACCB-TK` of vs.jit-wasm) and the core's value defs keep their answer; a user
namespace's row never answers a bare read.

usage: rows_direct_tail.py <kernel.wasm> <runtime.wasm> <vars.wasm> [--expect-defect]      exit 0 only when every check PASSes
  --expect-defect: the rows a pre-fix vars.wat (origin/main's) answers — a user namespace's row by its tail"""
import ctypes, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

FAILS = 0
def check(name, cond, detail=""):
    global FAILS
    print(("PASS " if cond else "FAIL ") + name + ((" [" + str(detail) + "]") if detail != "" else ""), flush=True)
    if not cond: FAILS += 1

kpath, rpath, vpath = sys.argv[1:4]
defect = "--expect-defect" in sys.argv
c = w.Config(); c.signals_based_traps = False; c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
eng = w.Engine(c); store = w.Store(eng)
mem = w.SharedMemory(eng, w.MemoryType(w.Limits(4096, 32768), shared=True))
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def put(o, b): ctypes.memmove(base() + o, b, len(b))

def inst(path, provided):
    m = w.Module.from_file(eng, path)
    args = []
    for im in m.imports:
        if im.module == "env" and im.name == "memory": args.append(mem); continue
        if im.name in provided: args.append(provided[im.name]); continue
        def mk(name):
            def f(*a): raise RuntimeError("stub reached: %s.%s" % name)
            return f
        args.append(w.Func(store, im.type, mk((im.module, im.name))))
    i = w.Instance(store, m, args)
    return {e.name: i.exports(store)[e.name] for e in m.exports}

K = inst(kpath, {})
R = inst(rpath, K)
prov = dict(K); prov.update(R)
V = inst(vpath, prov)

STAGE = K["claim_region"](store)
def mkstr(b):
    b = b.encode()
    put(STAGE, b)
    r = K["string_create"](store, STAGE, len(b)); assert r > 0, r
    return r
def box(i): return R["runtime_box_i32"](store, i)
def vset(name, v): return V["vr-set"](store, mkstr(name), v)
def tail(bare): return V["vr-get-tail"](store, mkstr(bare))

v_user, v_jit, v_core, v_clj, v_first_user, v_first_core = box(41), box(7), box(9), box(11), box(5), box(6)
vset("em4.lib/seq", v_user)                       # a user namespace's declare: `(def seq)` before its defn
vset("vs.jit-wasm/-ACCB-TK", v_jit)               # a pair member's own value def, read bare
vset("vs.core/*vs-probe-print-length*", v_core)   # a core value def, read bare by a user namespace
vset("clojure.core/*vs-probe-depth*", v_clj)
vset("em4.lib/first", v_first_user)               # registered BEFORE the language row of the same tail
vset("vs.core/first", v_first_core)
vset("vsx.lib/near", box(3))                      # "vsx." / "clojurex" lead no language namespace
vset("clojurex/near2", box(4))

check("tail: a pair member's own value def (vs.jit-wasm/-ACCB-TK) answers its bare read", tail("-ACCB-TK") == v_jit)
check("tail: a core value def (vs.core/…) answers", tail("*vs-probe-print-length*") == v_core)
check("tail: a clojure.core row answers", tail("*vs-probe-depth*") == v_clj)
if defect:
    check("tail (defect): a user namespace's row answers a bare read — em4.lib/seq for `seq`", tail("seq") == v_user)
    check("tail (defect): the first registered row wins — em4.lib/first over vs.core/first", tail("first") == v_first_user)
else:
    check("tail: a user namespace's row never answers a bare read (em4.lib/seq for `seq`: 0)", tail("seq") == 0, tail("seq"))
    check("tail: a language row answers where a user row of the same tail came first (vs.core/first)", tail("first") == v_first_core)
    check("tail: 'vsx.' and 'clojurex' lead no language namespace", tail("near") == 0 and tail("near2") == 0)
check("vr-get: a qualified read of the user row is untouched", V["vr-get"](store, mkstr("em4.lib/seq")) == v_user)

print("ROWS-DIRECT-TAIL: %s (%d failing)" % ("PASS" if FAILS == 0 else "FAIL", FAILS), flush=True)
sys.exit(0 if FAILS == 0 else 1)
