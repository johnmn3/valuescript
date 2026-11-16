#!/usr/bin/env python3
"""apply_slurp_fix.py <vs-root> [--literal] — splice the SLURP lane's fix into a tree's analyzer.vs.

Routes a program's slurp of a regular file through core's deferred arm (W7):
java-io-form's string branch calls vs.core/prog--slurp--1 instead of the bare
(slurp java-io-f__), which a linked program serves from the kernel row
prog:slurp/1 (the eager whole-file WASI read). See ../DIAGNOSIS.md.

Idempotent, anchor-checked (fermi apply_fix.py pattern): each splice is located
by its anchors in the CURRENT text (the old region or the already-spliced one)
and replaced whole from the fragment files beside this script; an anchor that
is missing or ambiguous stops the run before anything is written.

Fragments:
  analyzer_java_io_slurp.vs — REQUIRED. java-io-form whole region: slurp's
      string branch -> (vs.core/prog--slurp--1 java-io-f__). Covers every
      non-literal source (vanilla's (def text (slurp file)), file_range_test's
      (slurp p), dt_probe). spit unchanged.
  analyzer_java_io_lit.vs — ONLY with --literal. java-io-call? whole region:
      a plain literal (slurp "path") lowers through java-io-form too, instead
      of being served by prog:slurp/1 directly. Separately gated because it
      changes the literal arm's error surface (see DIAGNOSIS.md §Fix, risk L).

Preflight: the tree's kernel must carry Landing E's fd-filestat port row
(prog:wasi/fd-filestat/1 in src/vs/kernel/wasm/program_runtime.vs) — without
it core's file-stamp-of-fd is an unresolved callee at link (measured on fermi
pair 1) and the deferred arm cannot serve. Aborts before writing if absent.

Prints analyzer.vs sha256 before and after.
"""
import hashlib, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
root = sys.argv[1]
want_literal = "--literal" in sys.argv[2:]


def sha(b): return hashlib.sha256(b).hexdigest()[:16]


def one(text, needle, what):
    n = text.count(needle)
    if n != 1:
        sys.exit(f"ANCHOR {what}: {n} occurrences of {needle[:70]!r} (want 1)")
    return text.index(needle)


def frag(name): return open(os.path.join(HERE, name)).read()


# preflight: E's fd-filestat port row must be in the tree's kernel
pr = open(os.path.join(root, "src/vs/kernel/wasm/program_runtime.vs")).read()
if pr.count('"prog:wasi/fd-filestat/1"') == 0 and pr.count("prog:wasi/fd-filestat/1") == 0:
    sys.exit("PREFLIGHT: prog:wasi/fd-filestat/1 row absent from program_runtime.vs "
             "(Landing E-pr-delta not in this tree) — the deferred arm cannot serve; aborting")

p = os.path.join(root, "src/vs/analyzer.vs")
a0 = open(p).read()
a = a0

# fragment 1: the java-io-form region, header comment through the defn's close
if a.count("SLURP LANE 2026-11-14: the string branch calls core's") == 1:
    s = one(a, ";; the lowered form: (let [java-io-f__ f] (if (string? java-io-f__) (vs.core/prog--slurp--1 java-io-f__)\n", "java-io-form start (spliced)")
else:
    s = one(a, ";; the lowered form: (let [java-io-f__ f] (if (string? java-io-f__) (slurp java-io-f__) (vs.interop/-slurp java-io-f__))),\n", "java-io-form start")
e = one(a, ";; a bare name nothing else binds, naming a class (an import, a dotted a.b.C, a default import) → its fqcn; nil outside\n", "java-io-form end")
assert s < e
a = a[:s] + frag("analyzer_java_io_slurp.vs") + a[e:]
one(a, '(vs.reader-host/sym "prog--slurp--1" "vs.core")', "deferred entry binding")
one(a, "(accumulator-2 defer f)", "deferred string branch")

# fragment 2 (optional): java-io-call? — literal slurp lowers too
if want_literal:
    cs = one(a, "(defn java-io-call? [head form scope ns]\n", "java-io-call? start")
    ce = one(a, ";; the lowered form: (let [java-io-f__ f]", "java-io-call? end")
    assert cs < ce
    a = a[:cs] + frag("analyzer_java_io_lit.vs") + a[ce:]
    one(a, '(if (= nm "slurp") true (not (and plain (string-form? src))))', "literal slurp lowering")

if a != a0:
    open(p, "w").write(a)
print(f"src/vs/analyzer.vs: {sha(a0.encode())} -> {sha(a.encode())} "
      f"({'changed' if a != a0 else 'same'}, {len(a) - len(a0):+d} B, literal={'yes' if want_literal else 'no'})")
