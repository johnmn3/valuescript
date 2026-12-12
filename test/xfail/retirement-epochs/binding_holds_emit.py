#!/usr/bin/env python3
"""binding_holds_emit.py — L04 MF1 round 2b, the emitter's half of THE BINDING-SITE HOLDS (tooling, not product code).

A builder carrying the emitter (the committed builder with the corpus's compiler members linked over it:
`toolchain/member-check <work> src/vs/jit_wasm.vs src/vs/jit/runtime_abi.vs src/vs/wasm/backend.vs`, its `link/all.wasm`)
compiles binding_holds_proof.vs one window (`compile pair w0:32`) and the modules it emits are read back:

  imports   every host-call frame ends its imports with r.h (x)->x and r.l (v,x)->v, then $entry (docs/abi.md "The binding-site holds")
  valid     wasm-validate accepts every module (the new imports, the nested calls, the stack-neutral releases)
  args      (binding_holds_arg_proof.vs, the call-argument holds of check 5.30) a temporary argument — a call, if, do, let or loop typed as a slab offset, not a
            known scalar — is held where it is produced (call r.h, local.tee into a scratch local) and given back after the call's answer (local.get, call r.l,
            the last argument first): the (r.h, r.l) call-site counts of each frame
  sites     a let / loop local whose machine type is a slab offset is held right after its local.set (init, call r.h, local.set)
            and released where its scope ends (the value exit: local.get, call r.l; a loop leaf; the recur: r.l (r.h new) old);
            a loop local the analyzer typed a raw scalar is neither held nor released
  parity    the DSL backend (the default) and the byte emitter (VS_UNI_FRAME=bytes) emit canonically identical modules (leaf
            immediates masked: the two framers intern in a different order). toolchain/dsl-backend-parity is the corpus-wide gate;
            it compiles a driver that needs a newer builder than the committed one, so here the two framers run on the proof

Red on a builder whose emitter predates the holds (the committed builder: no r.h / r.l import in any module), green with them.
usage: binding_holds_emit.py <builder.wasm>"""
import glob, os, re, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ok_all = True
def check(name, cond, detail=""):
    global ok_all
    print(("PASS " if cond else "FAIL ") + name + (("  [" + str(detail) + "]") if detail != "" else ""), flush=True)
    if not cond: ok_all = False

WT = ["wasmtime", "run", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", "-W", "max-wasm-stack=67108864"]
FEAT = ["--enable-threads", "--enable-exceptions", "--enable-multi-memory"]

def compile_pair(builder, proof, uni_bytes=False):
    d = tempfile.mkdtemp(prefix="bh-")
    shutil.copy(proof, os.path.join(d, "proof.vs"))
    cmd = WT + (["--env", "VS_UNI_FRAME=bytes"] if uni_bytes else []) + ["--dir", d + "::/", builder, "compile", "pair", "w0:32", "proof.vs"]
    r = subprocess.run(cmd, cwd=d, capture_output=True, text=True, timeout=900)
    mods = sorted(glob.glob(os.path.join(d, "m*.wasm")), key=lambda p: int(re.findall(r"\d+", os.path.basename(p))[0]))
    return d, mods, r

def wat(path):
    return subprocess.run(["wasm2wat"] + FEAT + [path], capture_output=True, text=True).stdout

def canon(path):
    """the module's text with every leaf immediate (an i32.const of 6+ digits: an interned name's offset, which differs with the
    interning order of the framer that ran) masked — what toolchain/dsl-backend-parity's canonical text does for leaves"""
    return re.sub(r"i32\.const (-?\d{6,})", "i32.const LEAF", wat(path))

def imports(text):
    """the func imports in order: [(module, name)]"""
    return re.findall(r'\(import "([^"]+)" "([^"]+)" \(func', text)

def body_of(text):
    i = text.find("(func $", text.find('(export "$entry"')) if False else -1
    return text

def summary(path):
    t = wat(path)
    imps = imports(t)
    idx = {f"{m}.{n}": i for i, (m, n) in enumerate(imps)}
    rh, rl = idx.get("r.h"), idx.get("r.l")
    # the defined function's body: everything after the last import line
    k = t.rfind('(import ')
    body = t[t.find('\n', k):] if k >= 0 else t
    return dict(text=t, imps=imps, rh=rh, rl=rl, nrh=len(re.findall(r"call %d\b" % rh, body)) if rh is not None else 0,
                nrl=len(re.findall(r"call %d\b" % rl, body)) if rl is not None else 0, body=body, n=len(imps))

# the expected (r.h, r.l) call counts of each fn module of the proof program, by module index (the ns form is module 0, then two modules
# a form: its fn frame, its def's store). A user namespace holds every offset-typed binding but a literal (its `+` / `inc` are
# Clojure's checked operations, not known scalars: measured, the shape-based arithmetic / compare exclusion
# (jit_wasm.vs w5-hold-scalar-node?) does not fire in a `compile pair` — the core-name band it reads is the link's —, the literal
# exclusion does).
# binding_holds_shape_proof.vs spells the core's own raw operations by their qualified names (`vs.core/+` `vs.core/inc` `vs.core/*`;
# until type-system unit N it reached them bare, through the language marker on its ns form), so the call-shape scalar exclusion fires
# under `compile pair` (round 3: the audit's M-2 — in a user namespace they are Clojure's checked
# operations and nothing is excluded by shape). The ns is `vs.hold-shape` (round 4, N4: a language-prefixed name, no allow-list row) and a language
# namespace's ns form had no host-call frame, so the fn modules started at index 1 (round 3's user-looking `hold-shape` had them at 2);
# unmarked, they may move by one: this row is re-measured on unit N's L2 pair. Modules: 1 shape-loop
# (a counter fed by `inc`: scalar-only, held nowhere), 2 shape-num (arithmetic typed raw), 3 shape-id (unary + AND unary *: the identity, both held:
# the audit's N8 — `(* x)` had been classed a scalar, 1 hold), 4 shape-get (held).
EXPECT = {
    # RE-BASED 2026-10-15 (the 5.30 unit), each number MEASURED over a member link of the emitter, not hoped: the unified tip's L12 C4 rung types a loop
    # counter fed by `inc` as an unboxed long local (0xF2: neither held at its init nor at its recur), so hold-loop / hold-scan / hold-tail-let lost the
    # counter's pair per site — measured on a member link of the UNCHANGED unified emitter (the baseline for this unit): 6 -> (2, 2), 8 -> (3, 3),
    # 10 -> (1, 2), where rounds 2b-4 pinned (4, 4) / (5, 5) / (3, 4); 8 gains one pair from the call-argument holds: `(+ acc (count p))`'s argument
    # `(count p)` is a temporary typed as an offset in a user namespace -> (4, 4). Modules 2, 4, 12, 14 are unchanged by both.
    # RE-BASED AGAIN 2026-10-15 after merging the unify tip's L12 C4-1b (the parameter edge): module 6 is hold-loop, whose `n` feeds `(< i n)`, a rung
    # operand, so its frame is GUARDED — the tag test, then the rung body and the boxed body, the loop emitted twice: 2 -> (4, 4). Measured on a member link of
    # the UNCHANGED unify-tip emitter (e8f74a33a: no call-argument holds): 6 -> (4, 4), 8 -> (3, 3), 10 -> (1, 2); this unit's link: 6 -> (4, 4), 8 -> (4, 4), 10 -> (1, 2).
    # RE-BASED FOR MAIN 2026-10-16 (fix wave A, the F11 port of the unit above): main's emitter has no C4 rung, so the rungless
    # rounds 2b-4 pins hold — MEASURED over main's committed builder (no call-argument holds): 6 -> (4, 4), 8 -> (5, 5), 10 -> (3, 4);
    # over a member link of the ported emitter: 8 gains one pair from the call-argument holds (the `(count p)` temporary, the same
    # site as the unify re-base) -> (6, 6); 6 and 10 unchanged. Modules 2, 4, 12, 14 measured unchanged on both.
    # RE-BASED FOR THE LANDED EMITTER 2026-10-17 (landing chain 2): main's emitter now carries BOTH the C4 rung (landed
    # 2026-10-16) and the call-argument holds — the composition the unify line measured on its own link of the same two
    # producers: 6 -> (4, 4), 8 -> (4, 4), 10 -> (1, 2). Rows 8 and 10 therefore leave the rungless fix-wave-A pins
    # (6, 6) / (3, 4) for (4, 4) / (1, 2); row 6 already reads (4, 4) under both compositions. To be re-measured on the
    # landed builder in the landing's verification pass (binding_holds_emit.py <landed builder>).
    "binding_holds_proof.vs": {2: (2, 2), 4: (2, 2), 6: (4, 4), 8: (4, 4), 10: (1, 2), 12: (0, 0), 14: (1, 1)},
    "binding_holds_shape_proof.vs": {1: (0, 0), 2: (0, 0), 3: (2, 2), 4: (1, 1)},
    # THE CALL-ARGUMENT HOLDS (5.30): binding_holds_arg_proof.vs — 2 arg-flight: both arguments `(gp 0)` `(gp 1)` held · 4 arg-let: the let local x (held at its
    # binding, passed as a local: no second hold) + the argument `(gp 1)` · 6 arg-nest: the outer's two arguments and the inner call's two. A builder whose
    # emitter holds at bindings only reads (0, 0) / (1, 1) / (0, 0) here — the red-first.
    "binding_holds_arg_proof.vs": {2: (2, 2), 4: (2, 2), 6: (4, 4)},
}

def main():
    builder = os.path.abspath(sys.argv[1])
    for proof in ("binding_holds_proof.vs", "binding_holds_shape_proof.vs", "binding_holds_arg_proof.vs"):
        d, mods, r = compile_pair(builder, os.path.join(HERE, proof))
        print(f"INFO {proof}: compile pair rc {r.returncode}, {len(mods)} modules in {d}", flush=True)
        check(f"emit {proof}: the builder framed the program (modules written)", len(mods) > 0, (r.returncode, r.stderr[-300:]))
        S = [summary(m) for m in mods]
        host = [s for s in S if s["n"] >= 21]    # the host-call frames; the import-free frames are small
        check(f"emit {proof}: every host-call frame ends its imports with r.h then r.l, $entry after them",
              len(host) > 0 and all(s["rh"] is not None and s["rl"] == s["rh"] + 1 and s["rl"] == s["n"] - 1 for s in host),
              [(s["rh"], s["rl"], s["n"]) for s in host])
        bad = [os.path.basename(m) for m in mods if subprocess.run(["wasm-validate"] + FEAT + [m], capture_output=True, text=True).returncode != 0]
        check(f"emit {proof}: wasm-validate accepts every module", not bad, bad)
        for i, s in enumerate(S):
            print(f"INFO module {i}: imports {s['n']}, r.h at {s['rh']}, calls r.h {s['nrh']}, r.l {s['nrl']}", flush=True)
        for i, want in EXPECT[proof].items():
            check(f"emit {proof}: module {i} calls r.h {want[0]} times and r.l {want[1]} times", i < len(S) and (S[i]["nrh"], S[i]["nrl"]) == want,
                  (S[i]["nrh"], S[i]["nrl"]) if i < len(S) else None)
        d2, mods2, r2 = compile_pair(builder, os.path.join(HERE, proof), True)
        diff = [i for i, (a, b) in enumerate(zip(mods, mods2)) if canon(a) != canon(b)]
        check(f"emit {proof}: the DSL backend and the byte emitter (VS_UNI_FRAME=bytes) emit canonically identical modules",
              len(mods) == len(mods2) and not diff, (len(mods), len(mods2), diff))
    print("BINDING-HOLDS-EMIT:", "PASS" if ok_all else "FAIL")
    sys.exit(0 if ok_all else 1)

main()
