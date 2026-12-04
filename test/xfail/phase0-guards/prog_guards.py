#!/usr/bin/env python3
"""prog_guards.py — Phase 0's program-runtime guards D7 and D9 (model-migration scope §7), read on the port module itself.

  python3 -I prog_guards.py <program-runtime.wasm> [<kernel.wasm>]

program_runtime.vs is a CUT-leg port module: a program reaches a change to it only through a cut, which a lane does not
make. So this driver links the module the way the cut's link does, without a cut: ONE store, ONE shared memory, the
kernel (kernel.wasm, default the committed one), runtime.wasm, closures and vars (their hand WATs, assembled here) and
program-runtime, each import bound to the module that exports it; vars' two upcalls into the program are late-bound
trampolines; an import nothing exports (the cut's `bake` constants, the host's `host` upcalls) is a stub that TRAPS with
its name, so a path that needs one says so instead of answering. WASI from the wasmtime package. Then it calls the
exports a program's calls reach, with raw-scalar operands (an integer in 1..65535 is a program integer as it is; 0 is
nil, so no operand is 0):

  D7  prog:vs.core/rt-stream-std with k = 3, 5 and 0 (raw 0 is nil, which uzp reads as 0) — RED: it answers a stream
      (k = 3 took the LONG literal cache's seat +32844, k = 5 the word +32852 past the 32,852-byte box table, k = 0 the
      foreign thread's binding base +32832); GREEN: refused (IllegalArgumentException thrown). Control: k = 1 answers
      *out*'s stream.
  D9  the nine atomic arms on header addresses: load-i32 64, store-i32! 516 7, cas-i32! 516 7 9, add-i32! 516 3,
      load-i64 25600, store-i64! 25608 5, cas-i64! 25608 5 6, wait-i32 516 1 1, notify! 516 1 — RED: an arm answers (a store
      that lands is read back from the memory); GREEN: every one refused and the words unchanged. Control: a window
      ((mmap/reserve! 4096)) takes store-i32! / load-i32 / cas-i32! / add-i32! and answers.

Prints one line per call, then `PROG-GUARDS D7 GREEN|RED …` and `PROG-GUARDS D9 GREEN|RED …`. Exit 0 both GREEN, 1 a RED,
2 a module this cannot drive. Python + the wasmtime package (45.x) only. Tooling, not product code.
"""
import ctypes
import os
import subprocess
import sys
import tempfile

import wasmtime
from wasmtime import _ffi as ffi

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
KDIR = os.path.join(VS, "src", "vs", "kernel", "wasm")


def _shm_as_extern(self):
    # wasmtime-py 45.0.0 wraps a SharedMemory's pointer once too often (kernel_guards.py, MEASURED 2026-10-30)
    return ffi.wasmtime_extern_t(ffi.WASMTIME_EXTERN_SHAREDMEMORY, ffi.wasmtime_extern_union(sharedmemory=self.ptr()))


wasmtime.SharedMemory._as_extern = _shm_as_extern


def assemble(wat, out):
    subprocess.run(["wat2wasm", "--enable-threads", "--enable-exceptions", wat, "-o", out], check=True)
    return out


class Stub(Exception):
    pass


def main():
    if len(sys.argv) < 2:
        print(__doc__.split("\n\n")[1]); return 2
    pr_path = sys.argv[1]
    k_path = sys.argv[2] if len(sys.argv) > 2 else os.path.join(KDIR, "kernel.wasm")
    cfg = wasmtime.Config()
    cfg.wasm_threads = True
    cfg.shared_memory = True
    cfg.wasm_exceptions = True
    cfg.cranelift_opt_level = "none"                     # a driver: compile fast, one core
    cfg.parallel_compilation = False
    eng = wasmtime.Engine(cfg)
    st = wasmtime.Store(eng)
    wasi = wasmtime.WasiConfig()
    wasi.inherit_stdout(); wasi.inherit_stderr()
    st.set_wasi(wasi)
    shm = wasmtime.SharedMemory(eng, wasmtime.MemoryType(wasmtime.Limits(256, 32768), shared=True))
    base = ctypes.addressof(shm.data_ptr().contents)
    tmp = tempfile.mkdtemp(prefix="prog-guards-")
    mods = {
        "kernel": wasmtime.Module.from_file(eng, k_path),
        "runtime": wasmtime.Module.from_file(eng, os.path.join(KDIR, "runtime.wasm")),
        "closures": wasmtime.Module.from_file(eng, assemble(os.path.join(KDIR, "closures.wat"), os.path.join(tmp, "closures.wasm"))),
        "vars": wasmtime.Module.from_file(eng, assemble(os.path.join(KDIR, "vars.wat"), os.path.join(tmp, "vars.wasm"))),
        "program": wasmtime.Module.from_file(eng, pr_path),
    }
    linker = wasmtime.Linker(eng)
    linker.define_wasi()
    exports = {}          # module name -> {export name -> extern}
    late = {}             # program exports, bound after the program is instantiated
    stubs_hit = []

    def stub(modname, name, ty):
        def f(*args):
            stubs_hit.append("%s.%s" % (modname, name))
            raise Stub("STUB %s.%s (no module exports it here)" % (modname, name))
        return wasmtime.Func(st, ty, f)

    def trampoline(name, ty):
        def f(*args):
            return late[name](st, *args)
        return wasmtime.Func(st, ty, f)

    def resolve(who, imp):
        m, n, ty = imp.module, imp.name, imp.type
        if m == "env" and isinstance(ty, wasmtime.MemoryType):
            return shm
        if m == "wasi_snapshot_preview1":
            return None                                   # the linker's WASI
        if who == "vars" and m == "program":
            return trampoline(n, ty)
        for src in ([m] if m in exports else []) + ["kernel"]:
            if n in exports.get(src, {}):
                return exports[src][n]
        return stub(m, n, ty)

    for who in ("kernel", "runtime", "closures", "vars", "program"):
        mod = mods[who]
        externs = []
        for imp in mod.imports:
            e = resolve(who, imp)
            if e is None:
                e = linker.get(st, imp.module, imp.name)
            externs.append(e)
        inst = wasmtime.Instance(st, mod, externs)
        exports[who] = {ex.name: inst.exports(st)[ex.name] for ex in mod.exports}
    P = exports["program"]
    late.update(P)

    def rd(off, n=4):
        return int.from_bytes(ctypes.string_at(base + off, n), "little", signed=True)

    def call(name, *args):
        n0 = len(stubs_hit)
        try:
            return ("answered", P[name](st, *args))
        except Exception as e:                            # a trap, or the IllegalArgumentException thrown
            if len(stubs_hit) > n0:                       # a stub's trap is no refusal: the path needs a missing import
                return ("stub", stubs_hit[-1])
            return ("refused", "%s: %s" % (type(e).__name__, str(e).splitlines()[0][:140] if str(e) else ""))

    red7 = red9 = und = 0
    print("prog_guards: program-runtime %s · kernel %s" % (pr_path, k_path))
    # ---- D7
    k_ctl = call("prog:vs.core/rt-stream-std", 1)
    print("  D7 control rt-stream-std 1 (*out*): %s %s" % k_ctl)
    for k in (3, 5, 0):
        how, v = call("prog:vs.core/rt-stream-std", k)
        bad = how == "answered"
        red7 += bad
        und += how == "stub"
        print("  D7 rt-stream-std %d: %s %s%s" % (k, how, v, "  <- RED: a stream minted into a neighbour's seat" if bad else ""))
    # ---- D9: a window first (the control), then the header band
    how, w = call("prog:mmap/reserve!/1", 4096)
    print("  D9 control reserve! 4096: %s %s" % (how, w))
    if how == "answered":
        ctl = [call("prog:mmap/store-i32!/2", w, 7), call("prog:mmap/load-i32/1", w),
               call("prog:mmap/cas-i32!/3", w, 7, 9), call("prog:mmap/add-i32!/2", w, 1)]
        print("  D9 control window store/load/cas/add: %s" % " · ".join("%s %s" % c for c in ctl))
    rows = [("load-i32 64", "prog:mmap/load-i32/1", (64,), None),
            ("store-i32! 516 7", "prog:mmap/store-i32!/2", (516, 7), (516, 4)),
            ("cas-i32! 516 7 9", "prog:mmap/cas-i32!/3", (516, 7, 9), (516, 4)),
            ("add-i32! 516 3", "prog:mmap/add-i32!/2", (516, 3), (516, 4)),
            ("load-i64 25600", "prog:mmap/load-i64/1", (25600,), None),
            ("store-i64! 25608 5", "prog:mmap/store-i64!/2", (25608, 5), (25608, 8)),
            ("cas-i64! 25608 5 6", "prog:mmap/cas-i64!/3", (25608, 5, 6), (25608, 8)),
            ("wait-i32 516 1 1", "prog:mmap/wait-i32/3", (516, 1, 1), None),
            ("notify! 516 1", "prog:mmap/notify!/2", (516, 1), None)]
    for label, name, args, word in rows:
        before = rd(*word) if word else None
        how, v = call(name, *args)
        after = rd(*word) if word else None
        moved = word is not None and after != before
        bad = how == "answered"
        red9 += bad
        und += how == "stub"
        print("  D9 %-20s %s %s%s%s" % (label, how, v, (" · word %d -> %d" % (before, after)) if word else "",
                                         "  <- RED: the arm answered on the slab itself" if bad else ""))
        if moved and not bad:
            print("  D9 %s: refused but the word MOVED" % label); red9 += 1
    v = lambda red: "RED" if red else ("UNDECIDED" if und else "GREEN")
    print("PROG-GUARDS D7 %s %d/3 neighbour seats taken" % (v(red7), red7))
    print("PROG-GUARDS D9 %s %d/9 atomic arms answered on the slab%s" % (v(red9), red9,
          (" · stubs reached: " + " ".join(sorted(set(stubs_hit)))) if stubs_hit else ""))
    return 1 if red7 or red9 or und else 0


if __name__ == "__main__":
    sys.exit(main())
