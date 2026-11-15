#!/usr/bin/env python3
"""frame_exec.py — L04 MF1 round 3, M-2: PROGRAM-LEVEL execution of the emitted binding-site holds (tooling, not product code).

A builder carrying the emitter (the committed builder or chain18's gen2 with the corpus's compiler members linked over it:
`toolchain/member-check <work> src/vs/jit_wasm.vs src/vs/jit/runtime_abi.vs src/vs/wasm/backend.vs`, its pairlinked `all.wasm`)
compiles binding_holds_exec_proof.vs one window (`compile pair w0:32`); the frame modules it emits for the four functions are then
INSTANTIATED and RUN, in python `wasmtime`, on one shared memory with the real pieces they call:
  kernel.wasm + runtime.wasm + program-runtime.wasm (assembled from program-runtime.wat: the DSL mirror dsl-port-gate checks) +
  closures.wasm (assembled from closures.wat) — so `r.h` / `r.l` are the REAL legs (leg:r.h = pg_hold_bind, leg:r.l = pg_hold_release,
  over the kernel's eve_region_bind / _unbind) and `u.C1` is the port's own clo1 -> cap_store; `r.bi` boxes an int; `u.W1` (the call of
  the param fn `gp`, the proof's only host call) is served by this file: it hands out adopted-page values, runs a scan under a 64-page
  working-set policy, churns the policy (evict, advance the epoch, adopt) — what a sibling row, another thread or the next form does.
Each test runs inside a unit (rt-unit-begin / rt-unit-end, the rows THE LINK's form-end and task-run! call) and asserts BYTES and the
kernel's hold words (eve_hold_stats: held regions now, holds taken, holds released):
  E1 (B1)  mk-clo: a closure captures a let-bound page value and escapes the let: the capture is a second hold (counts, no dedupe), the
           let's exit gives back one, the capture survives the policy's eviction and adoptions inside the unit; the unit's end releases it
  E2 (B2)  the same closure stored in an atom (retire_hold_begin) outlives the unit: the ledger holds what the closure reaches, a later
           unit's eviction + adoptions cannot reuse the region, the replacing swap releases it
  E3 (M-1) rec-swap: a recur whose args swap two held loop locals: the old values are released only AFTER every new arg is evaluated —
           with the churn run after every release, both values read their own bytes at the end and no region's count dipped to 0
  E4 (b)   bound-scan: a let-bound value across a 140-page scan under a 64-page policy keeps its bytes; claimed stays within 64 + 4 + 1
  E5 (d)   loop-scan: a loop rebinding a page value per iteration stays within 64 + 4 claimed AND reuses (the recur releases), every
           iteration's value reads its own bytes while held, and nothing is held after the loop
  E6 (MF-1, round 4) the REAL legs on a closure read back from a store: form 1 stores a closure over a page value (the ledger holds it) and ends;
           form 2's `(let [f @a] ...)` is leg:r.h on the closure block — pg_hold_bind's prefilter lets a closure through to the kernel, whose
           eve_region_bind descends its captures — the replacing swap releases the ledger, the let-bound closure's capture still reads its own
           bytes across eviction + adoptions, and leg:r.l gives it back. (Needs no builder: the legs are program-runtime.wat's.)
  E7 (MF-3, round 4) the REAL `prog:vs.core/rt-hold-reset` on a persisted ledger: the reset re-takes the ledger's region counts (kernel
           retire_hold_rebuild), so a let's hold of the stored value's child is not stolen by the replacing swap's release. (No builder.)
  N3       the value a loop RETURNS is unheld from the scope's exit, by design (the operator's open item 7: unbound temporaries): pinned in E3.
  E8 (5.30, the call-argument holds; binding_holds_arg_proof.vs, a SECOND proof program: every frame the u.W2 import marks) an ARGUMENT in flight —
           a value one call produced and another consumes, never let-bound — is the form's own data: `(gp (gp 0) (gp 1))`: the first argument is a
           page value X, the second argument is the sibling row (the policy evicts X's page, the epoch moves on), the outer call is the callee (it
           adopts a page, then reads X). The emitted frame holds X where it is produced and gives it back after the callee's answer: X reads
           its own bytes, the adoption takes another region, nothing is held after. Three shapes: arg-flight (two held arguments), arg-let (a let
           local passed as an argument: held ONCE, at its binding — no second hold, taken == released == 1), arg-nest (the inner call's arguments
           in flight beside the outer's: four scratch locals, two page values held at once, released innermost first). RED on the committed
           builder (its emitter has no hold calls at all: the frame has no r.h / r.l import, X reads another page's bytes) and over a member link of
           the UNCHANGED unified emitter (holds at lets only); green over a member link of this unit's emitter. Needs no builder with legs: the legs
           the frames call are program-runtime.wat's, instantiated here.
Red on a builder whose emitter holds at the wrong place and on a kernel / closures that do not carry round 3; green with round 3's.
usage: frame_exec.py <builder.wasm> <kernel.wasm> <runtime.wasm> <program-runtime.wat> <closures.wat> [E1 E2 ...]"""
import glob, importlib.util, os, re, shutil, subprocess, sys, tempfile
import wasmtime as w

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "kernel_direct.py")); kd = importlib.util.module_from_spec(spec)
sys.modules["kd"] = kd; spec.loader.exec_module(kd)
check = kd.check
WT = ["wasmtime", "run", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", "-W", "max-wasm-stack=67108864"]
FEAT = ["--enable-threads", "--enable-exceptions", "--enable-multi-memory"]
PROOF = os.path.join(HERE, "binding_holds_exec_proof.vs")
ARG_PROOF = os.path.join(HERE, "binding_holds_arg_proof.vs")
OWN = lambda i: (i, 0x5eed0000 + i)           # run 1's marked block of page i: +16 the page index, +20 0x5eed0000 + index

def compile_frames(builder, proof=None):
    d = tempfile.mkdtemp(prefix="fx-"); shutil.copy(proof or PROOF, os.path.join(d, "proof.vs"))
    r = subprocess.run(WT + ["--dir", d + "::/", builder, "compile", "pair", "w0:32", "proof.vs"], cwd=d, capture_output=True, text=True, timeout=900)
    mods = sorted(glob.glob(os.path.join(d, "m*.wasm")), key=lambda p: int(re.findall(r"\d+", os.path.basename(p))[0]))
    return d, mods, r

def wat_of(p): return subprocess.run(["wasm2wat"] + FEAT + [p], capture_output=True, text=True).stdout

def frames_of(mods):
    """the host-call frames that call r.h, in program order: mk-clo, rec-swap, bound-scan, loop-scan"""
    out = []
    for m in mods:
        t = wat_of(m)
        imps = re.findall(r'\(import "([^"]+)" "([^"]+)" \(func', t)
        names = [f"{a}.{b}" for a, b in imps]
        # the proof's fn frames import u.W1 (they call the param fn gp); the def-store frames of the same forms (23 imports, no u.W) call r.h too since the
        # call-argument holds — their nested calls hold their temporaries — and are not the frames these tests run
        if "u.W1" in names and "r.h" in names and re.search(r"call %d\b" % names.index("r.h"), t): out.append(m)
    return out

def frames_with(mods, imp):
    """the frame modules that import `imp` (as "mod.name"), in program order"""
    out = []
    for m in mods:
        t = wat_of(m)
        if imp in [f"{a}.{b}" for a, b in re.findall(r'\(import "([^"]+)" "([^"]+)" \(func', t)]: out.append(m)
    return out

def hold_sites(path):
    """(call sites of r.h, call sites of r.l) in a frame module; (0, 0) for a frame that does not import them (an emitter with no hold calls)"""
    t = wat_of(path)
    names = [f"{a}.{b}" for a, b in re.findall(r'\(import "([^"]+)" "([^"]+)" \(func', t)]
    def n(x): return len(re.findall(r"call %d\b" % names.index(x), t)) if x in names else 0
    return n("r.h"), n("r.l")

_ASM = {}
def assemble(wat):
    """wat2wasm of a .wat, once per process: program-runtime.wat is 5 MB of text and every World (E1-E8 build one or more) needs the same module"""
    if wat not in _ASM:
        o = os.path.join(tempfile.mkdtemp(prefix="fxa-"), os.path.basename(wat) + ".wasm")
        r = subprocess.run(["wat2wasm", "--enable-threads", "--enable-exceptions", wat, "-o", o], capture_output=True, text=True)
        assert r.returncode == 0, r.stderr
        _ASM[wat] = o
    return _ASM[wat]

class World:
    """the real pieces on one memory: the kernel (kernel_direct's Kern), runtime, program-runtime, closures — and the policy's churn"""
    def __init__(self, kpath, rpath, ppath_wat, cpath_wat, npages):
        self.W = kd._adopted_world(kpath, npages)
        self.k, self.kdc, self.slots, self.adopt = self.W["k"], self.W["kdc"], self.W["slots"], self.W["adopt"]
        k = self.k; self.store = k.store
        def asm(wat, name):
            return assemble(wat)
        def inst(path, provided):
            m = w.Module.from_file(k.engine, path); args = []
            for im in m.imports:
                if im.module == "env" and im.name == "memory": args.append(k.mem); continue
                if im.name in provided: args.append(provided[im.name]); continue
                def mk(name):
                    def f(*a): raise RuntimeError("stub reached: %s.%s" % name)
                    return f
                args.append(w.Func(k.store, im.type, mk((im.module, im.name))))
            i = w.Instance(k.store, m, args); ex = i.exports(k.store)
            return {e.name: ex[e.name] for e in m.exports}
        self.K = {n: k.ex[n] for n in k.ex._extern_map} if hasattr(k.ex, "_extern_map") else None
        self.K = {e.name: k.ex[e.name] for e in k.module.exports}
        self.C = inst(asm(cpath_wat, "closures.wasm"), self.K)
        self.R = inst(rpath, self.K)
        prov = dict(self.K); prov.update(self.R); prov.update(self.C)
        self.P = inst(asm(ppath_wat, "program-runtime.wasm"), prov)
        self.log = []
    def call(self, d, name, *a): return d[name](self.store, *a)
    def box(self, v): return self.k.box(v)
    def unit_begin(self): return self.call(self.P, "prog:vs.core/rt-unit-begin")
    def unit_end(self, m): return self.call(self.P, "prog:vs.core/rt-unit-end", m)
    def stats(self):
        s = kd._tier_stats(self.k); o = self.k.f("alloc_block", 4); self.k.f("eve_hold_stats", o)
        s["depth"] = self.k.ld(o); self.k.f("free_block_off", o); return s
    def value(self, i): return self.k.f("eve_slot_resolve", self.slots[i])
    def region(self, x): return self.kdc.region_base(x)
    def held(self, x): return self.k.f("eve_region_held", self.region(x))
    def reads(self, x): return (self.k.ld(x + 16), self.k.ld(x + 20))
    def churn(self, evict, adopt_i):
        """a sibling row / another thread / the next form: the policy evicts these values' pages, the epoch moves on, a page is adopted —
        the first region it takes is the oldest evicted one no hold covers"""
        for x in evict: self.k.f("eve_region_release", self.region(x))
        for _ in range(4): self.k.f("retire_epoch_inc")
        return self.adopt(adopt_i)

    def frame(self, path, hooks):
        """instantiate a frame module: r.h / r.l the real legs (wrapped to log), r.bi a box, u.C* the real closures, u.W1 the proof's hook,
        u.d1 the identity (the call the emitter wraps a call result in: measured, one per mk-clo), every other import a stub that raises"""
        m = w.Module.from_file(self.k.engine, path); args = []
        P, C, wd = self.P, self.C, self
        def rh(x):
            r = wd.call(P, "leg:r.h", x); wd.log.append(("h", x)); 
            if hooks.get("after_h"): hooks["after_h"](x)
            return r
        def rl(v, x):
            r = wd.call(P, "leg:r.l", v, x); wd.log.append(("l", x))
            if hooks.get("after_l"): hooks["after_l"](v, x)
            return r
        table = {("r", "h"): rh, ("r", "l"): rl, ("r", "bi"): lambda v: wd.box(v),
                 ("u", "W1"): lambda fn, a: hooks["gp"](a), ("u", "W2"): lambda fn, a, b: hooks["gp2"](a, b), ("u", "d1"): lambda a, tok: a}
        for n in range(5): table[("u", "C%d" % n)] = (lambda nm: (lambda *a: wd.call(C, nm, *a)))("clo%d" % n)
        for im in m.imports:
            if im.module == "env" and im.name == "memory": args.append(self.k.mem); continue
            fn = table.get((im.module, im.name))
            if fn is None:
                def mk(name):
                    def f(*a): raise RuntimeError("stub reached: %s.%s" % name)
                    return f
                fn = mk((im.module, im.name))
            args.append(w.Func(self.store, im.type, fn))
        i = w.Instance(self.store, m, args); e = i.exports(self.store)["$entry"]
        return lambda *a: e(self.store, *a)

def main():
    args = sys.argv[1:]
    builder, kpath, rpath, ppath, cpath = [os.path.abspath(a) for a in args[:5]]
    want = set(args[5:]) or {"E1", "E2", "E3", "E4", "E5", "E6", "E7", "E8"}
    fr = []
    if want & {"E1", "E2", "E3", "E4", "E5"}:
        d, mods, r = compile_frames(builder)
        print(f"INFO frames: compile pair rc {r.returncode}, {len(mods)} modules in {d}", flush=True)
        fr = frames_of(mods)
        check("exec: the builder's emitter calls r.h in the four proof frames (mk-clo, rec-swap, bound-scan, loop-scan)", len(fr) == 4, [os.path.basename(f) for f in fr])
        if len(fr) != 4: print("FRAME-EXEC: FAIL"); sys.exit(1)
    F_CLO, F_REC, F_BOUND, F_LOOP = fr if fr else (None,) * 4
    GP = 0x7fff0   # the param fn's value: the proof's only host call is made through it; the harness's u.W1 ignores it

    if "E1" in want or "E2" in want:
        for tag in ("E1", "E2"):
            if tag not in want: continue
            wd = World(kpath, rpath, ppath, cpath, 12)
            for i in range(3): assert wd.adopt(i) > 0
            X = wd.value(0); PX = wd.region(X)
            mk = wd.frame(F_CLO, dict(gp=lambda a: X))
            mark = wd.unit_begin()
            c = mk(GP)
            cap = wd.k.f("eve_region_held", PX)
            check(f"{tag} (B1): mk-clo returned a closure whose capture is X (the emitted let bound X, u.C1 captured it, r.l ended the let)",
                  wd.call(wd.C, "clo-is", c) == 1 and wd.call(wd.C, "clo-cap-at", c, 0) == X, (c, wd.call(wd.C, "clo-cap-at", c, 0) if wd.call(wd.C, "clo-is", c) else None, X))
            check(f"{tag} (B1): after the let's exit the capture's hold stands: X's region held once (a let local + a capture were two holds, the let's r.l gave one back)",
                  cap == 1, (cap, wd.stats()))
            if tag == "E1":
                adopted = wd.churn([X], 3)
                check("E1 (B1): the policy's eviction of X's page and an adoption inside the unit do not reuse X's region; the closure's capture reads its own bytes",
                      adopted != PX and wd.reads(X) == OWN(0), (hex(adopted), hex(PX), wd.reads(X)))
                wd.unit_end(mark)
                check("E1 (B1): nothing stored the closure — the unit's end releases the capture: nothing held, taken == released", wd.stats()["held"] == 0 and wd.stats()["taken"] == wd.stats()["released"], wd.stats())
            else:
                holder = wd.k.f("alloc_block", 6)
                wd.k.f("retire_hold_begin", holder | 1, 0, c)                    # (swap! a assoc :f c): the atom's ledger hold
                wd.unit_end(mark)
                check("E2 (B2): the unit's end does not take the stored closure's captured region with it", wd.k.f("eve_region_held", PX) >= 1, wd.stats())
                adopted = wd.churn([X], 3)                                       # a later unit: eviction + adoption
                adopted2 = wd.adopt(4)
                check("E2 (B2): a later unit's eviction and adoptions cannot reuse the region; the atom's closure reads its captured bytes",
                      PX not in (adopted, adopted2) and wd.reads(wd.call(wd.C, "clo-cap-at", c, 0)) == OWN(0), (hex(adopted), hex(adopted2), wd.reads(X)))
                wd.k.f("retire_hold_end", c)
                check("E2 (B2): the swap that replaces the version releases it: nothing held", wd.stats()["held"] == 0, wd.stats())

    if "E3" in want:
        wd = World(kpath, rpath, ppath, cpath, 12)
        for i in range(3): assert wd.adopt(i) > 0
        X, Y = wd.value(0), wd.value(1); PX, PY = wd.region(X), wd.region(Y)
        calls = [0]; dips = []; nxt = [3]
        def gp(a):
            calls[0] += 1
            return 1 if calls[0] == 1 else 0                       # the loop continues once: one recur
        def after_l(v, x):                                          # after every release OF THE RECUR (between the loop's first test and its second:
            if calls[0] != 1: return                                # the leaf's releases end the scope — what the loop returns is then unheld, by design):
            for p in (X, Y):                                        # the policy evicts both pages and another page is adopted
                if wd.held(p) == 0: dips.append((wd.log[-1], wd.held(X), wd.held(Y)))
            wd.churn([X, Y], nxt[0]); nxt[0] += 1
        rec = wd.frame(F_REC, dict(gp=gp, after_l=after_l))
        mark = wd.unit_begin()
        ret = rec(X, Y, GP)
        check("E3 (M-1): rec-swap's recur releases each old loop local only after every new arg is evaluated: no region's count read 0 between a release and the rebinding",
              not dips, dips[:2])
        check("E3 (M-1): both swapped values read their own bytes after the churn that followed every release (X and Y; the loop returned Y)",
              wd.reads(X) == OWN(0) and wd.reads(Y) == OWN(1) and ret == Y, (wd.reads(X), wd.reads(Y), ret, Y))
        check("N3 (named limit, open item 7): the value the loop RETURNED (Y) is unheld from the scope's exit — a returned loop value is unheld by design",
              wd.held(Y) == 0, (wd.held(Y), wd.stats()))
        wd.unit_end(mark)
        check("E3 (M-1): the unit's end leaves nothing held; taken == released", wd.stats()["held"] == 0 and wd.stats()["taken"] == wd.stats()["released"], wd.stats())

    if "E4" in want or "E5" in want:
        N = 140
        if "E4" in want:
            wd = World(kpath, rpath, ppath, cpath, N)
            st = {}
            def scan():
                resident = []
                for i in range(1, N):
                    q = wd.adopt(i); assert q > 0, (i, q); resident.append(q)
                    while len(resident) > 63:
                        wd.k.f("eve_region_release", resident.pop(0))
                        for _ in range(3): wd.k.f("retire_epoch_inc")
                st["after"] = wd.stats()
            q0 = wd.adopt(0); assert q0 > 0
            X = wd.value(0); PX = wd.region(X)
            seq = [0]
            def gp(a):
                seq[0] += 1
                if seq[0] == 1: return X
                st["before"] = wd.stats(); scan(); return wd.box(0)
            bs = wd.frame(F_BOUND, dict(gp=gp))
            mark = wd.unit_begin()
            ret = bs(GP)
            a, b = st["before"], st["after"]
            check("E4 (b): a let-bound value keeps its bytes across a 140-page scan under a 64-page policy and the eviction of its page (the frame returned it)",
                  ret == X and wd.reads(X) == OWN(0), (wd.reads(X), ret == X))
            check("E4 (b): during the scan X's region was held once (kernel hold words) and the scan stayed within 64 + 4 + 1 claimed AND reused",
                  b["held"] == 1 and b["claimed"] - a["claimed"] <= 64 + 4 + 1 and b["reuses"] > 0, f"held {b['held']}, claimed +{b['claimed'] - a['claimed']}, reuses {b['reuses']}")
            wd.unit_end(mark)
            check("E4 (b): the let's exit and the unit's end leave nothing held; taken == released", wd.stats()["held"] == 0 and wd.stats()["taken"] == wd.stats()["released"], wd.stats())
        if "E5" in want:
            wd = World(kpath, rpath, ppath, cpath, N)
            i_ = [0]; resident = []; prev = [None]; bad = []; peak = [0]; first = {}
            def gp(a):
                if "s0" not in first: first["s0"] = wd.stats()      # the scan's start: the frame's entry (unit mark, int boxes) is not the scan's claims
                if prev[0] is not None and wd.reads(prev[0]) != OWN(i_[0] - 1): bad.append((i_[0] - 1, wd.reads(prev[0])))
                peak[0] = max(peak[0], wd.stats()["held"])
                if i_[0] >= N: return 0
                q = wd.adopt(i_[0]); assert q > 0, (i_[0], q); resident.append(q)
                x = wd.value(i_[0]); prev[0] = x; i_[0] += 1
                while len(resident) > 64:
                    wd.k.f("eve_region_release", resident.pop(0))
                    for _ in range(3): wd.k.f("retire_epoch_inc")
                return x
            lp = wd.frame(F_LOOP, dict(gp=gp))
            mark = wd.unit_begin()
            lp(GP)
            s1 = wd.stats(); s0 = first["s0"]
            check("E5 (d): a loop rebinding a page value per iteration over 140 pages stays within 64 + 4 claimed AND reuses (each recur released the previous binding)",
                  s1["claimed"] - s0["claimed"] <= 64 + 4 and s1["reuses"] > 0, f"claimed +{s1['claimed'] - s0['claimed']}, reuses {s1['reuses']}")
            check("E5 (d): every iteration's bound value read its own bytes while the loop held it, and at most two regions were held at once (the old and the new binding)",
                  not bad and peak[0] <= 2, (bad[:2], peak[0]))
            wd.unit_end(mark)
            check("E5 (d): the loop's exit leaves nothing held; taken == released", wd.stats()["held"] == 0 and wd.stats()["taken"] == wd.stats()["released"], wd.stats())

    if "E6" in want:
        wd = World(kpath, rpath, ppath, cpath, 12)
        for i in range(3): assert wd.adopt(i) > 0
        X = wd.value(0); PX = wd.region(X)
        mark = wd.unit_begin()
        c = wd.call(wd.C, "clo1", 7, X)                                         # form 1: (swap! a (constantly (fn [] x)))
        holder = wd.k.f("alloc_block", 6); wd.k.f("retire_hold_begin", holder | 1, 0, c)
        wd.unit_end(mark)                                                       # form 1 ends
        check("E6 (MF-1): the stored closure's capture is held by the ledger across form 1's end", wd.k.f("eve_region_held", PX) == 1, wd.stats())
        mark = wd.unit_begin()                                                  # form 2: (let [f @a] ...)
        wd.call(wd.P, "leg:r.h", c)
        check("E6 (MF-1): leg:r.h on a closure block (outside any adopted page) reaches the kernel: its capture's region is held twice (ledger + let)",
              wd.k.f("eve_region_held", PX) == 2, wd.stats())
        wd.k.f("retire_hold_end", c)                                            # the atom's replacing swap
        check("E6 (MF-1): the replacing swap leaves the let's hold of the closure's capture", wd.k.f("eve_region_held", PX) == 1, wd.stats())
        adopted = wd.churn([X], 3); adopted2 = wd.adopt(4)
        check("E6 (MF-1): a later statement's eviction and adoptions cannot reuse the region; the let-bound closure's capture reads its own bytes",
              PX not in (adopted, adopted2) and wd.reads(wd.call(wd.C, "clo-cap-at", c, 0)) == OWN(0), (hex(adopted), hex(adopted2), wd.reads(X)))
        wd.call(wd.P, "leg:r.l", 0, c)                                          # the let's exit
        check("E6 (MF-1): leg:r.l gives it back: nothing held, taken == released", wd.stats()["held"] == 0 and wd.stats()["taken"] == wd.stats()["released"], wd.stats())
        wd.unit_end(mark)

    if "E7" in want:
        wd = World(kpath, rpath, ppath, cpath, 12)
        for i in range(3): assert wd.adopt(i) > 0
        X = wd.value(0); PX = wd.region(X); k = wd.k
        root = k.f("hm_assoc_off", k.f("hm_create"), k.box(7), X)               # run 1: an atom stores a map whose child X is in an adopted page
        holder = k.f("alloc_block", 6); k.f("retire_hold_begin", holder | 1, 0, root)
        check("E7 (MF-3): run 1 — the ledger's hold of the child's region", k.f("eve_region_held", PX) == 1, wd.stats())
        wd.call(wd.P, "prog:vs.core/rt-hold-reset")                            # run 2 starts (THE LINK's run-begin hook)
        check("E7 (MF-3): rt-hold-reset re-takes the ledger's region count of the stored child (the reset zeroes the dead holders', the rebuild restores the ledger's)",
              k.f("eve_region_held", PX) == 1 and k.f("retire_ledger_count", root) == 1, (k.f("eve_region_held", PX), k.f("retire_ledger_count", root)))
        wd.call(wd.P, "leg:r.h", X)                                             # run 2: a let binds X
        k.f("retire_hold_end", root)                                            # the replacing swap
        check("E7 (MF-3, the steal): the swap's ledger release leaves the let's hold of X (held == 1, not 0)", k.f("eve_region_held", PX) == 1, wd.stats())
        adopted = wd.churn([X], 3); adopted2 = wd.adopt(4)
        check("E7 (MF-3): the region is not reused under the let; X reads its own bytes", PX not in (adopted, adopted2) and wd.reads(X) == OWN(0), (hex(adopted), hex(adopted2), wd.reads(X)))
        wd.call(wd.P, "leg:r.l", 0, X)
        check("E7 (MF-3): the let's exit leaves nothing held", wd.stats()["held"] == 0, wd.stats())
    if "E8" in want:
        d8, mods8, r8 = compile_frames(builder, ARG_PROOF)
        fr8 = frames_with(mods8, "u.W2")
        sites = [(os.path.basename(f),) + hold_sites(f) for f in fr8]
        print(f"INFO E8 frames: compile pair rc {r8.returncode}, {len(mods8)} modules in {d8}; the u.W2 frames (arg-flight, arg-let, arg-nest) and their (r.h, r.l) call sites: {sites}", flush=True)
        check("E8: the builder compiled the arg proof to its three frames (arg-flight, arg-let, arg-nest)", len(fr8) == 3, [os.path.basename(f) for f in fr8])
        if len(fr8) != 3: print("FRAME-EXEC: FAIL"); sys.exit(1)
        F_FLIGHT, F_LET, F_NEST = fr8
        lit = lambda wd, a: wd.k.ld(a + 16)                 # the literal a frame passed: an INT32 box's payload (@+16)
        def evict_all(wd, V):                               # the sibling row: its policy run evicts the pages, each eviction moves the epoch
            for v in V: wd.k.f("eve_region_release", wd.region(v))
            for _ in range(4): wd.k.f("retire_epoch_inc")

        # ---- arg-flight: (gp (gp 0) (gp 1)) — X produced, the sibling evicts its page, the callee adopts a page and reads X
        wd = World(kpath, rpath, ppath, cpath, 12)
        for i in range(3): assert wd.adopt(i) > 0
        V = [wd.value(i) for i in range(3)]; P = [wd.region(v) for v in V]; seen = {}
        def gpf(a):
            if lit(wd, a) == 0: return V[0]
            seen["sib"] = wd.held(V[0]); evict_all(wd, V); return wd.box(7)
        def gp2f(a, b):
            seen["held"] = wd.held(a); seen["adopted"] = wd.adopt(10); seen["reads"] = wd.reads(a); return a
        fr = wd.frame(F_FLIGHT, dict(gp=gpf, gp2=gp2f))
        mark = wd.unit_begin(); ret = fr(GP)
        st = wd.stats()
        check("E8 (5.30) arg-flight: the argument X was held (kernel hold word) when the sibling row ran — the hold is taken where X is produced",
              seen.get("sib") == 1, (seen.get("sib"), hold_sites(F_FLIGHT)))
        check("E8 (5.30) arg-flight: X's region is held once while the callee runs", seen.get("held") == 1, (seen.get("held"), hold_sites(F_FLIGHT)))
        check("E8 (5.30) arg-flight: the callee's adoption (after the sibling's eviction of X's page and the epoch moves) does not take X's region, and X reads its own bytes",
              seen.get("adopted") != P[0] and seen.get("reads") == OWN(0),
              f"adoption {hex(seen.get('adopted', 0))} vs X's region {hex(P[0])}, X reads {seen.get('reads')} (its own {OWN(0)})")
        check("E8 (5.30) arg-flight: after the callee's answer the hold is given back: X unheld, taken == released == 1, the answer passed through",
              wd.held(V[0]) == 0 and st["held"] == 0 and st["taken"] == st["released"] == 1 and ret == V[0], (wd.held(V[0]), st, ret == V[0]))
        wd.unit_end(mark)
        check("E8 (5.30) arg-flight: the unit's end leaves nothing held", wd.stats()["held"] == 0 and wd.stats()["taken"] == wd.stats()["released"], wd.stats())

        # ---- arg-let: (let [x (gp 0)] (gp x (gp 1))) — the local is held at its binding and passes as a local: no second hold
        wd = World(kpath, rpath, ppath, cpath, 12)
        for i in range(3): assert wd.adopt(i) > 0
        V = [wd.value(i) for i in range(3)]; P = [wd.region(v) for v in V]; seen = {}
        def gpl(a):
            if lit(wd, a) == 0: return V[0]
            evict_all(wd, V); return wd.box(7)
        def gp2l(a, b):
            seen["held"] = wd.held(a); seen["adopted"] = wd.adopt(10); seen["reads"] = wd.reads(a); return a
        fr = wd.frame(F_LET, dict(gp=gpl, gp2=gp2l))
        mark = wd.unit_begin(); fr(GP); st = wd.stats()
        check("E8 (5.30) arg-let: a let-bound argument is held ONCE — by its binding; passing it as an argument takes no second hold (held 1 in the callee, taken == released == 1)",
              seen.get("held") == 1 and st["held"] == 0 and st["taken"] == st["released"] == 1, (seen.get("held"), st, hold_sites(F_LET)))
        check("E8 (5.30) arg-let: the adoption does not take X's region and X reads its own bytes", seen.get("adopted") != P[0] and seen.get("reads") == OWN(0), (hex(seen.get("adopted", 0)), seen.get("reads")))
        wd.unit_end(mark)

        # ---- arg-nest: (gp (gp 0) (gp (gp 1) (gp 2))) — two page values in flight at once, the sibling row is the innermost argument
        wd = World(kpath, rpath, ppath, cpath, 12)
        for i in range(3): assert wd.adopt(i) > 0
        V = [wd.value(i) for i in range(3)]; P = [wd.region(v) for v in V]; calls = []
        def gpn(a):
            n = lit(wd, a)
            if n < 2: return V[n]
            evict_all(wd, V); return wd.box(7)
        def gp2n(a, b):
            first = not calls
            calls.append(dict(a=a, held0=wd.held(V[0]), held1=wd.held(V[1]), adopted=wd.adopt(3 if first else 4), r0=wd.reads(V[0]), r1=wd.reads(V[1])))
            return wd.box(9) if first else a
        fr = wd.frame(F_NEST, dict(gp=gpn, gp2=gp2n))
        mark = wd.unit_begin(); ret = fr(GP); st = wd.stats()
        check("E8 (5.30) arg-nest: both page values are held at once while the inner callee runs (the outer's first argument and the inner's), and the outer's while the outer runs",
              len(calls) == 2 and calls[0]["a"] == V[1] and (calls[0]["held0"], calls[0]["held1"]) == (1, 1) and calls[1]["a"] == V[0] and calls[1]["held0"] == 1,
              [(c["held0"], c["held1"]) for c in calls])
        # the inner callee holds V0 (the outer's argument) and V1 (its own); V1 is dead once the inner call answered (its hold is given back, by design), so the
        # outer callee is asserted on V0 alone
        check("E8 (5.30) arg-nest: the inner callee's adoption takes neither held value's region and both read their own bytes there; the outer callee's takes not V0's and V0 reads its own bytes",
              len(calls) == 2 and calls[0]["adopted"] not in (P[0], P[1]) and calls[1]["adopted"] != P[0]
              and calls[0]["r0"] == OWN(0) and calls[0]["r1"] == OWN(1) and calls[1]["r0"] == OWN(0),
              [(hex(c["adopted"]), c["r0"], c["r1"]) for c in calls])
        check("E8 (5.30) arg-nest: released innermost first, the answer passed through: nothing held, taken == released == 2", ret == V[0] and st["held"] == 0 and st["taken"] == st["released"] == 2, (st, ret == V[0]))
        wd.unit_end(mark)
    print("FRAME-EXEC:", "PASS" if kd.ok_all else "FAIL")
    sys.exit(0 if kd.ok_all else 1)

main()
