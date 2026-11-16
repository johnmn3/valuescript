#!/usr/bin/env python3
"""FRFOLD (box 2026-11-15): the battery red file_range ('RUN-TRIP form 421 vs.core/eve-vector-raw', rows 1-13 rc=1, row 14
FWD lines=0; inherited — same on pairs 7/8/9). Root cause, measured on the pair-9 builder (specs/fold-fix/pair10/probes/
frq.vs, frr.vs): (fold + rf (split-lines (prog--slurp--1 p))) trips in core's prog-h-file-slice-fold, whose try/finally
body closes over SIX locals (range off len fd reducef seed). Core's try lowers its body to a closure, and a closure
environment of 7+ slots is built through the variadic vector path (vs-vector -> eve-vector-raw: declared at core's
head, never defined in a compiled program — the analyzer's own note: '7 arguments trip eve-vector-raw; 6 run').
Every piece alone runs (bw-view, rt-cs-split, prog-h-fold-reduce: R 9 on the probe), and fr-materialise-text's
try (4 captures) runs. Fix at the source: the bracket reads, length-checks and re-stamps the slice's lines inside the
try (captures: range off len fd), and the fold runs AFTER the finally closed the fd — the reduce no longer holds the
file open (a throwing step fn used to leak nothing either way: finally ran; now the fd is simply closed earlier).
OPEN (not fixed here): the try-capture limit itself (any core try closing over 7+ locals trips the same way).
Usage: apply_frfold.py <vs-root>"""
import sys, os
p = os.path.join(sys.argv[1], 'src', 'vs', 'core.vs'); s = open(p, encoding='utf-8').read()
if 'FRFOLD (box 2026-11-15)' in s: sys.exit('apply_frfold: already applied')
old = """      (let [fd (fr-open-stamped range)]
        (try
          (let [path (rt-struct-get range 0)
                text (wasi/path-read path)
                _ (if (rt-num? text) (fr-throw! path (rt-struct-get range 1) (rt-nil) (rt-nil) (rt-nil)) (rt-nil))
                avail (rt-strlen text)
                _ (if (< avail (+ off len)) (fr-throw! path (rt-struct-get range 1) (rt-nil) off (prog--max--2 0 (- avail off))) (rt-nil))
                lines (rt-cs-split (bw-view text off (+ off len)) "\\n" 1)]
            (fr-restamp! range fd)
            (prog-h-fold-reduce reducef seed lines))
          (finally (wasi/close fd)))))))"""
new = """      ;; FRFOLD (box 2026-11-15): the bracket answers the slice's lines (its try closes over range off len fd);
      ;; the fold runs after the finally. With reducef and seed inside, the try's closure had 7 slots and its
      ;; environment went through vs-vector -> eve-vector-raw (unbound in a program): file_range's RUN-TRIP.
      (let [fd (fr-open-stamped range)
            lines (try
                    (let [path (rt-struct-get range 0)
                          text (wasi/path-read path)
                          _ (if (rt-num? text) (fr-throw! path (rt-struct-get range 1) (rt-nil) (rt-nil) (rt-nil)) (rt-nil))
                          avail (rt-strlen text)
                          _ (if (< avail (+ off len)) (fr-throw! path (rt-struct-get range 1) (rt-nil) off (prog--max--2 0 (- avail off))) (rt-nil))
                          ls (rt-cs-split (bw-view text off (+ off len)) "\\n" 1)]
                      (fr-restamp! range fd)
                      ls)
                    (finally (wasi/close fd)))]
        (prog-h-fold-reduce reducef seed lines)))))"""
n = s.count(old)
if n != 1: sys.exit(f'apply_frfold: anchor found {n}x (want 1) — re-base, never force')
open(p, 'w', encoding='utf-8').write(s.replace(old, new)); print('apply_frfold: core.vs prog-h-file-slice-fold re-bracketed (fold after the finally)')
