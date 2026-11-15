#!/usr/bin/env python3
"""box_exhaust_direct.py — unify-fix-oob-sentinel, KERNEL-DIRECT (tooling, not product code).

runtime_box_i32 / runtime_box_f64 (runtime.vs, exported by runtime.wasm, layer 2) used to answer alloc_block's negative failure sentinel
UNCHANGED when the slab was out of memory, and their callers treat the answer as a value handle: the compiled pair dereferenced it
(chain22's two dead co_b windows: "memory fault at wasm address 0xfffffffe in linear memory of size 0x7ff10000", frame 0
vs.jit-wasm/w5-arith-rt-n / -wb-slab-byte; oob-window-report-2026-10-15.md s2). The contract (ruling 2026-10-15, option A: runtime.wasm
cannot reach program-runtime's $slab_full line without a new upward edge the import DAG refuses): the box functions NEVER return a sentinel; on an
alloc_block failure the body executes `unreachable`, so the fault is raised AT the box function — frame 0 of the backtrace is runtime_box_i32 /
runtime_box_f64 — instead of at a later load of -1/-2.

kernel.wasm + runtime.wasm over ONE shared memory (as persistence-tiers/kernel_direct_cid.py c_b1 links them; every import
nothing here serves is a stub). Two exhaustions: "cliff" (REGION_CTR, header cell 0, pushed past LAST_SOUND_REGION_SLOT (2046) as
retirement-epochs/kernel_direct.py's claimfail/pinfail model the ceiling) and "grow" (the host refuses memory.grow: a 20-page memory capped at 40 — the
way the chain's dead windows ended); in both every free class-3 block is taken first.

  C0  control (a fresh kernel): box_i32 / box_f64 answer a block whose payload reads back (the success path is as it was)
  S1  with the slab exhausted alloc_block(3) answers a negative number (alloc.vs: -1 when a region cannot be claimed, -2 when a minted page
      serves no block — the pair's dead windows read -2, both shapes here give -1; the value is printed)
  S2  a dereference of that answer faults: a kernel function that loads at its argument (eve_is_nil) traps "out of bounds memory access"
      (what the compiled caller did with the raw handle) — the failure the arm now takes earlier, at the box function
  S3  runtime_box_i32 on the exhausted slab TRAPS inside itself: trap code UNREACHABLE and frame 0 = runtime_box_i32 (not a sentinel
      return, not a later load fault)
  S4  the same for runtime_box_f64
  S5  the trap leaves no state behind: after one class-3 block is freed both box functions answer a block again and its payload reads back

usage: box_exhaust_direct.py <kernel.wasm> <runtime.wasm>
exit 0 iff every check passes."""
import ctypes, importlib.util, os, sys
import wasmtime as w

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "..", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)

REGION_CTR_OFF = 0
PAST_LAST_SOUND_SLOT = 2047        # alloc.vs: slot 2046 is the last sound region; every claim past it fails


def link_runtime(k, rt_path):
    rm = w.Module.from_file(k.engine, rt_path)
    lk = w.Linker(k.engine); lk.allow_shadowing = True
    lk.define(k.store, "env", "memory", k.mem)
    for imp in rm.imports:
        if imp.module == "env": continue
        if imp.name in k.ex:
            lk.define(k.store, imp.module, imp.name, k.ex[imp.name])
        else:
            lk.define_func(imp.module, imp.name, imp.type, lambda *a: 0)
    return lk.instantiate(k.store, rm).exports(k.store)


def attempt(k, fn, *a):
    """('returned', value) | ('failed', text, trap code name | None, (frame-0 function name | None, its function index) | None) — a trap or a raised host error"""
    try:
        return ("returned", fn(k.store, *a))
    except Exception as e:                      # wasmtime.Trap / WasmtimeError: the call did not return
        lines = [x.strip() for x in str(e).strip().splitlines() if x.strip()]
        cause = [x for x in lines if "trap" in x or "fault" in x or "unreachable" in x or "out of memory" in x]
        code = getattr(e, "trap_code", None)
        try: fr = (e.frames[0].func_name, e.frames[0].func_index) if getattr(e, "frames", None) else None
        except Exception: fr = None
        return ("failed", type(e).__name__ + ": " + (cause[-1] if cause else (lines or [""])[0])[:160],
                code.name if code is not None else None, fr)


def fresh_capped(path, max_pages):
    """a kernel whose memory cannot grow past max_pages: the host refuses memory.grow (claim_region answers -1) — the way the
    chain's dead windows ended, at the host's ceiling, not at the region-counter cliff"""
    eng = kd.mk_engine()
    mem = w.SharedMemory(eng, w.MemoryType(w.Limits(20, max_pages), shared=True))   # 20 pages: the header + one 1 MB region
    k = kd.Kern(path, engine=eng, mem=mem); k.set_salt(); return k


def drain_class3(k):
    """take every free class-3 block; answers (blocks taken, the failure sentinel, the last two blocks taken)"""
    taken = 0; last = []
    while True:
        b = k.f("alloc_block", 3)
        if b < 0: return taken, b, last
        taken += 1; last = (last + [b])[-2:]
        if taken > 400_000: raise SystemExit("drain_class3: no failure after 400,000 blocks")


def export_funcs(path):
    """{export name: function index} read from the module's Export section (runtime.wasm carries no name section, so wasmtime reports a frame
    by index: `<unknown>!<wasm function N>`; the export section is what names N)"""
    d = open(path, "rb").read(); at = 8
    def leb(at):
        v = 0; sh = 0
        while True:
            c = d[at]; at += 1; v |= (c & 0x7f) << sh; sh += 7
            if not c & 0x80: return v, at
    while at < len(d):
        sid = d[at]; size, at = leb(at + 1); end = at + size
        if sid == 7:
            n, at = leb(at); out = {}
            for _ in range(n):
                ln, at = leb(at); name = d[at:at + ln].decode(); at += ln
                kind = d[at]; idx, at = leb(at + 1)
                if kind == 0: out[name] = idx
            return out
        at = end
    return {}


EXPORTS = {}


def is_box_trap(got, name):
    """the failure arm: a trap (code UNREACHABLE) whose frame 0 is the box function itself — by name when the module has a name section, else
    by the function index the module exports it under"""
    if got[0] != "failed" or got[2] != "UNREACHABLE" or not got[3]: return False
    return got[3][0] == name or got[3][1] == EXPORTS.get(name)


def scenario(kpath, rpath, tag):
    if tag == "cliff":                            # REGION_CTR past the last sound slot: every later claim refuses
        k = kd.fresh(kpath); r = link_runtime(k, rpath); k.box(1)
        k.st(REGION_CTR_OFF, PAST_LAST_SOUND_SLOT)
    else:                                         # "grow": the host refuses memory.grow past 40 pages (20 are backed at start: the header and one region)
        k = fresh_capped(kpath, 40); r = link_runtime(k, rpath); k.box(1)
    taken, sentinel, last = drain_class3(k)
    print(f"INFO [{tag}] slab exhausted: region counter {k.ld(REGION_CTR_OFF)}; "
          f"{taken} class-3 blocks taken; alloc_block(3) -> {sentinel}", flush=True)
    kd.check(f"S1 [{tag}] with the slab exhausted alloc_block(3) answers a negative sentinel (alloc.vs: -1 refused claim, -2 page minted but no block)",
             sentinel < 0, sentinel)
    for name, arg, label in (("runtime_box_i32", 5, "S3"), ("runtime_box_f64", 1.5, "S4")):
        got = attempt(k, r[name], arg)
        print(f"INFO [{tag}] {name}({arg}) on the exhausted slab: {got}", flush=True)
        kd.check(f"{label} [{tag}] {name} traps INSIDE itself on the exhausted slab (trap code UNREACHABLE, frame 0 = {name}; not a sentinel "
                 f"return, not a later load fault)", is_box_trap(got, name), got)
    # S5: the trap left no state behind — two blocks freed, both box functions answer again
    for b in last: k.f("free_block_off", b)
    bi = attempt(k, r["runtime_box_i32"], 7); bf = attempt(k, r["runtime_box_f64"], 2.5)
    ok = (bi[0] == "returned" and bi[1] > 0 and r["runtime_unbox_i32"](k.store, bi[1]) == 7
          and bf[0] == "returned" and bf[1] > 0 and r["runtime_unbox_f64"](k.store, bf[1]) == 2.5)
    kd.check(f"S5 [{tag}] after two blocks are freed both box functions answer a block again (the trap left no state behind)", ok, (bi, bf))
    kf = kd.fresh(kpath)                          # a load at the raw sentinel faults whatever the slab holds: a fresh store, so a trap
    deref = attempt(kf, kf.ex["eve_is_nil"], sentinel)   # in the exhausted one is not the first this process sees
    print(f"INFO [{tag}] a kernel load at the sentinel (eve_is_nil({sentinel})): {deref}", flush=True)
    kd.check(f"S2 [{tag}] a dereference of the sentinel faults (what a caller of the old sentinel return did: the failure the arm now takes at the box)",
             deref[0] == "failed" and "out of bounds" in deref[1], deref)


def main(kpath, rpath):
    EXPORTS.update(export_funcs(rpath))
    # C0 — the success path, on a kernel that still has memory
    k0 = kd.fresh(kpath); r0 = link_runtime(k0, rpath)
    bi = r0["runtime_box_i32"](k0.store, 5); bf = r0["runtime_box_f64"](k0.store, 1.5)
    kd.check("C0 control: box_i32(5) answers a block and its payload reads back 5 (the success path)",
             bi > 0 and r0["runtime_unbox_i32"](k0.store, bi) == 5, bi)
    kd.check("C0 control: box_f64(1.5) answers a block and its payload reads back 1.5",
             bf > 0 and r0["runtime_unbox_f64"](k0.store, bf) == 1.5, bf)
    for tag in ("cliff", "grow"):
        scenario(kpath, rpath, tag)
    print("BOX-EXHAUST-DIRECT:", "PASS" if kd.ok_all else "FAIL")
    return 0 if kd.ok_all else 1


if __name__ == "__main__":
    if len(sys.argv) != 3: sys.exit(__doc__)
    sys.exit(main(sys.argv[1], sys.argv[2]))
