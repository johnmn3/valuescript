#!/usr/bin/env python3
"""hmark_emit.py — L04 MF1 round 3 M-2 / round 4 MF-2: transform.py's worker-task UNIT (the `$hmark` emission), tested (tooling, not product code).

transform.py wraps `$vs_run_task` in a hold unit (a task is a unit on its worker, as task-run! and serve are on main): the mark before the
task's closure runs, the release after it settles. ROUND 4 (MF-2): the unit's functions are found as the link's PROGRAM rows
`program/prog:vs.core/rt-unit-begin` () -> i32 and `program/prog:vs.core/rt-unit-end` (i32) -> i32 — rows a link DOES name (the builder's
program-runtime exports, wholesale) — not as the kernel's own functions (`eve_hold_mark` ...), which a link never names (0 of 5,673 rows of a real
link: round 3's measurement, why `$hmark` was inert in every mesh build). The kernel spelling stays as the fallback for a names file that has it.
This test compiles a tiny program with the builder, picks two non-stub functions of the linked module with the rows' signatures (the module is only
transformed and validated here, never run), and runs the transform on
  (a) the link's own names file       -> no unit rows (the committed builder's program-runtime predates them): the warning, no `$hmark`
  (b) the names file + the PROGRAM rows -> `(local.set $hmark (call <begin>))` right before the task's closure is invoked,
      `(drop (call <end> (local.get $hmark)))` right after its status is settled and before the current-task scope is restored; `wasm-validate` accepts
  (c) the names file + the kernel spelling (three ways) -> the same emission (the fallback)
  (d) program rows of the WRONG arity or a stub -> ignored with a note (the warning, no `$hmark`)
MEASURED by the same run, reported as INFO: how many rows of the link's own names file are spelled as the program rows / the kernel functions.
`--live` (red until the builder carries them): the link's OWN names carry both program rows — true of a link made by a builder whose program-runtime
exports `prog:vs.core/rt-unit-begin` / `rt-unit-end` (the chain's gen2 after L04-mf1 is merged: chain20), so a real mesh build's worker task is a unit.
usage: hmark_emit.py [--live]     (the builder: VALUESCRIPT_PATH, else the committed one, through vs/bin/vs)"""
import os, re, shutil, subprocess, sys, tempfile
HERE = os.path.dirname(os.path.abspath(__file__)); VS = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
TRANSFORM = os.path.join(HERE, "..", "transform.py")
FEAT = ["--enable-threads", "--enable-exceptions", "--enable-multi-memory"]
ok_all = True
def check(name, cond, detail=""):
    global ok_all
    print(("PASS " if cond else "FAIL ") + name + (("  [" + str(detail) + "]") if detail != "" else ""), flush=True)
    if not cond: ok_all = False

def run(cmd, **kw): return subprocess.run(cmd, capture_output=True, text=True, **kw)

d = tempfile.mkdtemp(prefix="hmark-")
open(os.path.join(d, "p.vs"), "w").write("(println 1)\n")
r = run([os.path.join(VS, "bin", "vs"), "compile", os.path.join(d, "p.vs"), "-o", os.path.join(d, "p.wasm")], timeout=900)
check("hmark: the builder compiled a program (p.wasm + p.names)", r.returncode == 0 and os.path.exists(os.path.join(d, "p.names")), r.stderr[-300:])
if not ok_all: print("HMARK-EMIT: FAIL"); sys.exit(1)
names = open(os.path.join(d, "p.names")).read()
SPELL = {"eve_hold_mark": ("eve_hold_mark", "vs.kernel/eve_hold_mark", "vs.kernel.wasm.eve/eve_hold_mark"),
         "eve_hold_release_to": ("eve_hold_release_to", "vs.kernel/eve_hold_release_to", "vs.kernel.wasm.eve/eve_hold_release_to"),
         "alloc_release_thread_pages": ("alloc_release_thread_pages", "vs.kernel/alloc_release_thread_pages", "vs.kernel.wasm.alloc/alloc_release_thread_pages")}
PROG = ("program/prog:vs.core/rt-unit-begin", "program/prog:vs.core/rt-unit-end")
rows = {k: sum(1 for ln in names.splitlines() if ln.split("\t")[-1] in v) for k, v in SPELL.items()}
rows.update({p_: sum(1 for ln in names.splitlines() if ln.split("\t")[-1] == p_) for p_ in PROG})
print(f"INFO MEASURED: the link's own p.names ({len(names.splitlines())} rows) carries {rows}: rows spelled as the kernel's hold / release functions and as the program rows rt-unit-begin / rt-unit-end", flush=True)

wat = run(["wasm2wat"] + FEAT + ["--no-debug-names", os.path.join(d, "p.wasm")]).stdout
def pick(sig, skip=()):
    """the first function of the signature whose body is more than a bare `unreachable` (a link stub transform.py refuses as a unit row)"""
    heads = list(re.finditer(r"\(func \(;(\d+);\) \(type \d+\)((?: \(param i32\))*)((?: \(result i32\))?)", wat))
    for k, m in enumerate(heads):
        if (m.group(2).count("param"), m.group(3).count("result")) != sig or int(m.group(1)) in skip: continue
        end = heads[k + 1].start() if k + 1 < len(heads) else len(wat)
        body = re.sub(r"\(;[^;]*;\)", "", wat[m.end():end])
        if re.sub(r"[\s()]", "", body) not in ("unreachable", ""): return int(m.group(1))
mark_idx, rel_idx = pick((0, 1)), pick((1, 1))
wrong_idx = pick((1, 1), skip=(rel_idx,))      # an (i32) -> i32 function standing in for a unit row of the WRONG arity (begin takes none)
check("hmark: the linked module has a () -> i32 and an (i32) -> i32 function to stand in for the kernel's pair", mark_idx is not None and rel_idx is not None, (mark_idx, rel_idx))

# transform.py assembles its text with wat2wasm WITHOUT names and deletes the text (`os.unlink(wat_path)`): the test runs the script in this
# interpreter's child with that one unlink held back, so the emitted text (`$hmark`, `$vs_invoke_guarded`) is what is read; the module it
# assembled is validated as written
RUNNER = ("import os, runpy, sys\n_u = os.unlink\nos.unlink = lambda p: None if str(p).endswith('._tmp.wat') else _u(p)\n"
          "sys.argv = sys.argv[1:]\nrunpy.run_path(sys.argv[0], run_name='__main__')\n")
def transform(tag, names_text):
    nm = os.path.join(d, f"{tag}.names"); open(nm, "w").write(names_text)
    out = os.path.join(d, f"{tag}.threads.wasm")
    r = run([sys.executable, "-c", RUNNER, TRANSFORM, os.path.join(d, "p.wasm"), nm, out], timeout=300)
    tmp = out + "._tmp.wat"
    w = open(tmp).read() if os.path.exists(tmp) else ""
    v = run(["wasm-validate"] + FEAT + [out]) if os.path.exists(out) else None
    return r, w, v

ra, wa, va = transform("a", names)
check("hmark (a): with the link's own names (a builder whose program-runtime predates the unit rows) the transform says the worker task is not a hold unit", "rt-unit-begin / rt-unit-end" in ra.stderr and "worker task is not a hold unit" in ra.stderr, ra.stderr[-200:])
check("hmark (a): ... and emits no $hmark call", ra.returncode == 0 and "(local.set $hmark (call" not in wa and "(local.get $hmark)" not in wa, ra.returncode)
PAT = (r"\(local\.set \$hmark \(call (\d+)\)\)\s*\(call \$vs_invoke_guarded[^\n]*\n\s*\(local\.set \$st\)\s*\(local\.set \$res\)\s*"
       r"\(drop \(call (\d+) \(local\.get \$hmark\)\)\)\s*\(global\.set \$vs_cur_task \(local\.get \$saved\)\)")
def unit_case(tag, label, extra):
    rb, wb, vb = transform(tag, names.rstrip("\n") + extra)
    m = re.search(PAT, wb)
    check(f"hmark ({tag}): {label}: the task's closure runs between `(local.set $hmark (call <begin>))` and `(drop (call <end> (local.get $hmark)))`, "
          f"the release before the current-task scope is restored",
          rb.returncode == 0 and m is not None and (int(m.group(1)), int(m.group(2))) == (mark_idx, rel_idx),
          (rb.returncode, m.groups() if m else None, (mark_idx, rel_idx)))
    check(f"hmark ({tag}): no warning that the task is not a hold unit, and wasm-validate accepts the transformed module",
          "worker task is not a hold unit" not in rb.stderr and vb is not None and vb.returncode == 0, (vb.stderr[-200:] if vb else None))
unit_case("b", "the link's PROGRAM rows (prog:vs.core/rt-unit-begin / rt-unit-end)", f"\n{mark_idx}\t{PROG[0]}\n{rel_idx}\t{PROG[1]}\n")
for si in range(3):
    unit_case(f"c{si}", f"the kernel spelling `{SPELL['eve_hold_mark'][si]}` (the fallback)",
              f"\n{mark_idx}\t{SPELL['eve_hold_mark'][si]}\n{rel_idx}\t{SPELL['eve_hold_release_to'][si]}\n")
if wrong_idx is not None:
    rd, wd_, vd = transform("d", names.rstrip("\n") + f"\n{wrong_idx}\t{PROG[0]}\n{rel_idx}\t{PROG[1]}\n")
    check("hmark (d): a program row of the wrong arity (rt-unit-begin taking a parameter) is ignored with a note: the warning, no $hmark",
          rd.returncode == 0 and "does not take 0 i32 parameter" in rd.stderr and "(local.set $hmark (call" not in wd_, (rd.returncode, rd.stderr[-250:]))
if "--live" in sys.argv:
    check("hmark --live: the link's OWN names carry the program rows prog:vs.core/rt-unit-begin and rt-unit-end (else a real mesh build's worker task "
          "is not a hold unit: red until the builder's program-runtime exports them — a gen2 built after L04-mf1 is merged)",
          rows[PROG[0]] >= 1 and rows[PROG[1]] >= 1, rows)
print("HMARK-EMIT:", "PASS" if ok_all else "FAIL")
sys.exit(0 if ok_all else 1)
