#!/usr/bin/env python3
"""IDXOF (box 2026-11-15): the battery red idiomatic_fold (RUN-TRIP 'vs.core/string?', no output, on every pair since
at least pair 6). A user namespace's 2-arg (.indexOf s x) / (.lastIndexOf s x) is analyzed into
(if (vs.core/string? s) (prog-h-jindex-of s x 0) <interop>); the test was built as a call of the QUALIFIED symbol
vs.core/string? — a var a compiled program does not bind (the program's string? is the row prog--string?--1), so the
test itself trapped at run time ('RUN-TRIP form N vs.core/string?'). Minimal repro (specs/fold-fix/pair10/probes/
idxof.vs): (.indexOf (first (.split text "\\n")) ";") trips on the pair-6 base and on pair 9 alike. Fix at the source:
the test calls the row vs.core/prog--string?--1 (the DEFER arm's vs.core/prog--slurp--1 idiom).
Usage: apply_idxof.py <vs-root>"""
import sys, os
p = os.path.join(sys.argv[1], 'src', 'vs', 'analyzer.vs'); s = open(p, encoding='utf-8').read()
if 'IDXOF (box 2026-11-15)' in s: sys.exit('apply_idxof: already applied')
old = """          (make-if-node
            (vs-analyze (make-list (accumulator-2 (vs.reader-host/sym "string?" "vs.core") t)) scope ns opts)
            (make-call-node (make-var-node (__vs-internId (if (= m "indexOf") "vs.core/prog-h-jindex-of" "vs.core/prog-h-jlast-index-of"))"""
new = """          (make-if-node
            ;; IDXOF (box 2026-11-15): the receiver test calls the string? ROW (vs.core/prog--string?--1, the same idiom
            ;; as the DEFER arm's vs.core/prog--slurp--1) — the qualified symbol vs.core/string? names a var no compiled
            ;; program binds, so the test trapped (idiomatic_fold's RUN-TRIP 'vs.core/string?')
            (vs-analyze (make-list (accumulator-2 (vs.reader-host/sym "prog--string?--1" "vs.core") t)) scope ns opts)
            (make-call-node (make-var-node (__vs-internId (if (= m "indexOf") "vs.core/prog-h-jindex-of" "vs.core/prog-h-jlast-index-of"))"""
n = s.count(old)
if n != 1: sys.exit(f'apply_idxof: anchor found {n}x (want 1) — re-base, never force')
open(p, 'w', encoding='utf-8').write(s.replace(old, new)); print('apply_idxof: analyzer.vs patched (.indexOf receiver test -> prog--string?--1 row)')
