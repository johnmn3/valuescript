#!/usr/bin/env python3
"""check_slurp_anchors.py <vs-root> — the SLURP ride-order hazard check, named.

SLURP's fragments were proven against the IMPL-BUILD analyzer; the pair-6 analyzer
(9b68e6ff53f32e2f) differs from it by fermi's analyzer fix set (~808 diff lines —
DOOR lane's base census). This check re-verifies the REQUIRED fragment's anchors
against the analyzer text it is actually about to splice, at the point in the ride
order where the SLURP step runs:
  start anchor (java-io-form region head)  exactly 1
  end anchor (region tail comment)         exactly 1, after the start
  spliced marker                           0 (or the whole check reports the
                                             already-spliced state instead)
  preflight row prog:wasi/fd-filestat/1    present in program_runtime.vs
Exit 0 + a SLURP-ANCHOR-CHECK: PASS line, or exit 1 naming every count. A miss is
the correct outcome to surface: the fragment gets re-based, never forced — the
applier's own anchor/preflight aborts remain the backstop either way.
"""
import hashlib, os, sys

root = sys.argv[1]
a = open(os.path.join(root, "src/vs/analyzer.vs")).read()
pr = open(os.path.join(root, "src/vs/kernel/wasm/program_runtime.vs")).read()
START = ";; the lowered form: (let [java-io-f__ f] (if (string? java-io-f__) (slurp java-io-f__) (vs.interop/-slurp java-io-f__))),\n"
END = ";; a bare name nothing else binds, naming a class (an import, a dotted a.b.C, a default import) → its fqcn; nil outside\n"
MARKER = "SLURP LANE 2026-11-14: the string branch calls core's"
ns, ne, nm = a.count(START), a.count(END), a.count(MARKER)
nf = pr.count("prog:wasi/fd-filestat/1")
sha = hashlib.sha256(a.encode()).hexdigest()[:16]
order = (a.index(START) < a.index(END)) if (ns == 1 and ne == 1) else False
if nm == 1 and nf >= 1:
    print(f"SLURP-ANCHOR-CHECK: already-spliced analyzer {sha} (marker present, fd-filestat rows={nf}) — PASS")
    sys.exit(0)
ok = ns == 1 and ne == 1 and nm == 0 and order and nf >= 1
print(f"SLURP-ANCHOR-CHECK: analyzer {sha} start={ns} end={ne} ordered={order} "
      f"spliced-marker={nm} fd-filestat={nf} — {'PASS' if ok else 'FAIL'}")
sys.exit(0 if ok else 1)
