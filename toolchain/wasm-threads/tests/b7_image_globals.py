#!/usr/bin/env python3
"""b7_image_globals.py — U2.2 §1e B7 (filewindow-2 B7, BLOCKING): no `ThreadUnsafe_` global is adopted
into the mesh's globals image (tooling, not product code).

`image_globals` (transform.py) selects the relocated-leaf globals — mutable i32 globals whose every
`global.set` is inside `_start` — and every worker ADOPTS main's copy. A `ThreadUnsafe_` global is
per-instance state by definition (kernel alloc.vs: the ThreadUnsafe_ prefix exists so no caller mistakes
it for shared state); if F5's tier-2 inlining ever puts a bump of e.g. `ThreadUnsafe_THW_PSCR_TOP` into a
top-level arm compiled into `_start`, index-only selection would adopt it and every worker would bump
main's TOP into main's run. The transform therefore resolves global indices to names — from the module's
name section (global-names subsection) or from names carried in the WAT — and EXCLUDES every
`ThreadUnsafe_` global from the image (PLAN §8.2 TOOL-1: mechanism (B) exclude), reporting the exclusion.

Fixture (the hmark_emit.py shape: transform.py as tooling under test):
  a synthetic module with three mutable i32 globals —
    0  $ThreadUnsafe_THW_PSCR_TOP  set only in _start   -> EXCLUDED from the image
    1  $plain_top                  set only in _start   -> adopted (image member)
    2  $mixed_g                    set in _start AND another func -> mixed (per-thread state, as before)
  checked through BOTH name channels:
    (a) the binary channel: wat2wasm --debug-names carries the names in the module's name section;
        the WAT under test is the --no-debug-names text the transform itself produces;
    (b) the WAT channel: the same module's named WAT text (names on the declarations).

usage: b7_image_globals.py        (needs wat2wasm / wasm2wat on PATH)
Prints PASS/FAIL per check and `B7-IMAGE-GLOBALS: PASS|FAIL`; exit 0 only when all pass.
"""
import importlib.util
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TRANSFORM = os.path.join(HERE, "..", "transform.py")

ok_all = True


def check(name, cond, detail=""):
    global ok_all
    print(("PASS " if cond else "FAIL ") + name + (("  [" + str(detail) + "]") if detail != "" else ""), flush=True)
    if not cond:
        ok_all = False


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


spec = importlib.util.spec_from_file_location("transform", TRANSFORM)
transform = importlib.util.module_from_spec(spec)
spec.loader.exec_module(transform)

# every subprocess below (wat2wasm / wasm2wat / the transform / the builder) runs with a wabt that can
# read the current modules first on PATH: the linked module carries try_table, which wabt 1.0.36 rejects (on or before 2026-12-03)
# ("unexpected opcode: 0x1f", measured in this fixture's first --real run) — the repo's wabt 1.0.39 is the
# reader (on this box it is installed in the main checkout's node_modules; a worktree's own install may
# shim 1.0.36). Candidates in order: this tree's node_modules, the main checkout's, the box toolchain.
os.environ["PATH"] = ":".join([
    os.path.join(HERE, "..", "..", "..", "node_modules", ".bin"),
    os.path.expanduser("~/src/atom.broker/node_modules/.bin"),
    os.path.expanduser("~/.local/bin"),
    os.environ.get("PATH", "")])

WAT = """(module
  (global $ThreadUnsafe_THW_PSCR_TOP (mut i32) (i32.const 0))
  (global $plain_top (mut i32) (i32.const 0))
  (global $mixed_g (mut i32) (i32.const 0))
  (func $other
    i32.const 7
    global.set $mixed_g)
  (func $_start (export "_start")
    i32.const 1
    global.set $ThreadUnsafe_THW_PSCR_TOP
    i32.const 2
    global.set $plain_top
    i32.const 3
    global.set $mixed_g))
"""

d = tempfile.mkdtemp(prefix="b7-")
src = os.path.join(d, "m.wat")
open(src, "w").write(WAT)
wasm = os.path.join(d, "m.wasm")
r = run(["wat2wasm", "--debug-names", src, "-o", wasm])
check("b7: fixture assembled (wat2wasm --debug-names)", r.returncode == 0, r.stderr[-200:])
if not ok_all:
    print("B7-IMAGE-GLOBALS: FAIL")
    sys.exit(1)

# (a) the binary channel: names from the module's name section; WAT as the transform reads it.
names = transform.global_names_from_wasm(wasm)
check("b7: name section resolves the ThreadUnsafe_ global's index",
      names.get(0) == "ThreadUnsafe_THW_PSCR_TOP", names)
wat = run(["wasm2wat", "--enable-threads", "--enable-exceptions", "--no-debug-names", wasm]).stdout
img, start, mixed, excluded = transform.image_globals(wat, transform.func_spans(wat), names)
check("b7: ThreadUnsafe_ global set only in _start is EXCLUDED from the image", 0 not in img and excluded == [0],
      f"img={img} excluded={excluded}")
check("b7: ordinary _start-only global is still adopted", img == [1], f"img={img}")
check("b7: mixed global (set in _start and elsewhere) still lands in mixed", mixed == [2], f"mixed={mixed}")
check("b7: report invariant — no excluded index is in the image", not (set(excluded) & set(img)))

# (b) the WAT channel: the same module in the transform's own text shape (index comments, as
# --no-debug-names emits) but with names carried on the global declarations.
WAT_NAMED = """(module
  (type (;0;) (func))
  (func (;0;) (type 0)
    i32.const 7
    global.set 2)
  (func (;1;) (type 0)
    i32.const 1
    global.set 0
    i32.const 2
    global.set 1
    i32.const 3
    global.set 2)
  (global (;0;) $ThreadUnsafe_THW_PSCR_TOP (mut i32) (i32.const 0))
  (global (;1;) $plain_top (mut i32) (i32.const 0))
  (global (;2;) $mixed_g (mut i32) (i32.const 0))
  (export "_start" (func 1)))
"""
img2, start2, mixed2, excluded2 = transform.image_globals(
    WAT_NAMED, transform.func_spans(WAT_NAMED), transform.global_names_from_wat(WAT_NAMED))
check("b7: WAT-carried names exclude the ThreadUnsafe_ global too",
      img2 == [1] and mixed2 == [2] and excluded2 == [0],
      f"img={img2} mixed={mixed2} excluded={excluded2}")

# (c) the real mesh-linked module (with --real; the synthetic cases above are the default run):
# a program compiled by the installed pair, transformed by transform.py's own CLI exactly as
# cli_mesh runs it. The transform must succeed, its globals-image report must agree with an
# independent image_globals read of the same module, and no ThreadUnsafe_ global may be in it.
if "--real" in sys.argv:
    vs_bin = os.path.join(HERE, "..", "..", "..", "bin", "vs")
    env = dict(os.environ)  # PATH already normalised at module load (see above)
    prog = os.path.join(d, "p.vs")
    open(prog, "w").write("(def box (atom 0))\n(println (swap! box inc))\n")
    r = run([vs_bin, "compile", prog, "-o", os.path.join(d, "p.wasm")], timeout=900, env=env)
    check("b7-real: the builder compiled a real program (p.wasm + p.names)",
          r.returncode == 0 and os.path.exists(os.path.join(d, "p.names")), r.stderr[-300:])
    if ok_all:
        r = run([sys.executable, TRANSFORM, os.path.join(d, "p.wasm"), os.path.join(d, "p.names"),
                 os.path.join(d, "p.threads.wasm")], timeout=900, env=env)
        check("b7-real: transform.py runs the real module end to end", r.returncode == 0, r.stderr[-300:])
        m = re.search(r"globals image: (\d+) relocated-leaf globals", r.stderr)
        check("b7-real: the report names the globals image size", m is not None, r.stderr[-200:])
        wat_r = run(["wasm2wat", "--enable-threads", "--enable-exceptions", "--no-debug-names",
                     os.path.join(d, "p.wasm")], env=env).stdout
        img_r, _s, _mx, ex_r = transform.image_globals(
            wat_r, transform.func_spans(wat_r), transform.global_names_from_wasm(os.path.join(d, "p.wasm")))
        check("b7-real: independent read agrees with the transform's report",
              m is not None and int(m.group(1)) == len(img_r), f"report={m.group(1) if m else None} read={len(img_r)}")
        check("b7-real: no ThreadUnsafe_ global in the real module's image",
              not (set(ex_r) & set(img_r)), f"excluded={ex_r}")

print("B7-IMAGE-GLOBALS: " + ("PASS" if ok_all else "FAIL"))
sys.exit(0 if ok_all else 1)
