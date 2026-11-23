# CTIME4 STATUS — the compile-time blowup fix lane (fourth seat; append-only, newest last)

Seat: hatch (coordination/source only — hatch is RULED OUT as a compile vehicle:
a 29-byte file did not compile in 240 s there). Compiles run on heron via
lane-m/heron-mailbox dispatches. Times America/New_York. Base: pair-6 sources
~/workspace/1brc-pickup/fermi/pair6/tree/vs, pair builder fff078ba / core
6f665968 / kernel 2a4912a5.

## 2026-11-14 ~16:57 ET — lane stood up; three predecessor records read in full

Inherited (CTIME + CTIME2 + CTIME3 STATUS.md, read whole):

- (b) ex-info blowup is DEAD (hv1 ≈ vanilla_main on every axis; the "425
  windows" figure belongs to the hand-def shape).
- (a) the poison is fold-chunk__aggl. Heron round 2 (RESULT #9, receipts at
  43612c2c, specs/fold-fix/ctime/results2/) named it: every probe containing
  fold-chunk__aggl runs 428–433 vrows / 83–86 s; a11 = __aggl ONLY over
  vanilla: 428 vrows, 83 s, peak 2721, gaps 0. Controls: vanilla_main
  23 vrows / 8 s; a1 (line-skip) 24; a9 (skip+cuts) 25; a6 (__aggl def
  alone, no site) 79 vrows / 13 s. So the def alone costs ~3.4× rows, and
  the def + a real program body costs ~18× — the interaction term is part
  of the mechanism, not noise.
- V-row semantics (from vs-wasm-leg's own awk): $3 = emitted amount
  (0 = gap), $4 = peak pages. a3's firstV starts at offset 47 (control's
  409), lastV range ends 370.
- Windowed-compile mechanics (shell leg): windows cut at form starts,
  stages 1–3 re-run over the WHOLE source per window, emit-deaths halve
  and retry down to one form; that driver's ceiling is ~2× form count, so
  428 rows on a ~20-form file must come from the pair-driven path
  (bin/vs compile) multiplying windows another way.

WORK: (1) read a11/a3 .vrows.txt + .log.txt in full, discriminate the
multiplication (restarts vs halving vs slab-bound); (2) read
fold-chunk__aggl's source + the pair-path windowed driver, name the
mechanism; (3) fix as anchor-checked fragments + applier against pair-6
sources, ≤7 fixed params, source-level proof; (4) acceptance compile
(a11 + hand_vanilla3, COLD cache — runner must move ~/.cache/vs/compile
aside first) filed to heron; acceptance = vrows ~25, wall ~vanilla's,
hash-correct output.

## 2026-11-14 ~17:20 ET — step 1+2: receipts read in full; THE MECHANISM IS NAMED

Receipts (43612c2c, results2/) downloaded to this lane's receipts/ and read
whole: SUMMARY, TAILS, run.log, all 10 .log.txt + .vrows.txt, .names for
vanilla_main/a6/a11.

The discrimination the brief asked for, from the V rows themselves:

- NOT a halving cascade: gaps ($3==0) = 0 in every probe; ranges do not
  shrink; window indices run consecutively 0..429 (two unprinted, 1 and 378).
- NOT slab-bound emit: $4 (peak pages) is never pinned — it creeps ~2
  pages/form (a11 1569→2721), the signature of ONE process emitting many
  ordinary forms sequentially, each paying ordinary per-form cost
  (a11: 83 s / 430 forms ≈ 193 ms; vanilla: 8 s / 23 ≈ 348 ms).
- The counts ARE form counts: the leg prints the compile process's first
  three stdout receipts [forms, forms, forms] + the emit sum (= Σ $3,
  verified: vanilla 22,458; a6 76,151; a11 543,086). Without the poison the
  count equals the source's top-level form count EXACTLY (vanilla 23/23,
  a1 24/24, a9 25/25 — counted reader-accurately). a5 proves V rows are the
  unit's forms in source order: its rows 0..16 match vanilla's sizes
  byte-for-byte, then X "Unable to resolve symbol: fold-chunk__aggl" at the
  referencing form.
- a6 and a11 share a byte-identical 74-row V prefix; a3/a8/a11 share 421
  rows. a11's own forms emit LAST, in source order, at vanilla's sizes +ε
  (name-index growth). So the unit is [a composed prelude] + [the program's
  own forms], and the prelude is a function of the program's TEXT.

MECHANISM (one paragraph): the blowup is a launcher prelude-composition
defect in scripts/vs-wasm-leg, not a compiler defect. bin/vs compile
textually scans the program (java_scan, an awk in the leg) for Java
spellings and composes a source prelude of every file the spellings name,
compiled as ONE unit with the program (interop.vs's own docstring: "a
library, compiled in front of a program that uses it (vs-wasm-leg's
prelude)"). The hand-written fold-chunk__aggl defn — the fold walk's
lowered output pasted into a program — calls vs.ThreadUnsafePscr/open!,
close! and to-persistent!. java_scan's class-token rule matches the dotted
name vs.ThreadUnsafePscr against its fqcn pattern (lowercase segments +
Capitalized last segment) and records an F finding; java_roots turns ANY
F finding into interop=1 and composes vs.interop — even though no class
file src/vs/ThreadUnsafePscr.vs exists (the F line for the file itself is
existence-gated; the interop flag is not) and the name is the language's
own program-runtime namespace, whose vars the analyzer resolves as prog:
runtime exports, never through the Java lowering. That is a6: 6 own +
interop.vs's exactly-74 forms = 80, 13 s. In a11 the program also
contains vanilla's (def text (slurp file)): java_scan records O slurp,
and java_roots' io rule — io && (interop || …) → compose
clojure.java.io — fires only because the false F finding set interop.
clojure.java.io (39 forms) drags its require closure of java.io /
java.net / java.nio.charset shim files: the closure counted form-by-form
over the tree (BFS from io.vs's :require list) totals exactly 406 forms
including interop's 74. a11: 24 + 406 = 430 forms, 83 s. a3: 25 + 406 =
431 ✓. a8: 25 + 406 = 431 indices (429 V rows + 2 unprinted) ✓. Vanilla
never trips: its only candidate spelling, System/nanoTime, is a JAVA_ARMS
program-runtime arm (verified in analyzer_scope.vs), and its slurp is
inert while interop=0. Knock-on at link: the prelude's names pull the
rx+lib template (a6 too), +2,074 functions / +2 MB out — a consequence,
not the cost driver; the cost is 406 extra forms × per-form analyze/emit.
(b) stays dead (hv1 ≈ vanilla on every axis, CTIME2's verdict).

FIX SHAPE: in java_roots' composition awk, an F / Q / I finding naming a
class in the vs. tree composes nothing and sets no interop — the same
exclusion the R rule already applies to vs.* namespaces in the same awk
(substr($2,1,3) != "vs."). The analyzer never lowers a vs.-namespaced var
through vs.interop; a vs.* dotted-Capitalized token is a VS runtime
namespace, never a Java class. Guard at the single decision point covers
F, I and Q (Q also feeds ncls in the io rule).

## 2026-11-14 ~17:32 ET — step 3: the fix, source-proven

fragments/apply_fix.py + fragments/vs_wasm_leg_java_roots_guard.txt:
in java_roots' composition awk, an F / I / Q finding naming a class in the
vs. tree composes nothing and sets no interop (substr($2,1,3) != "vs." —
the same exclusion the R rule in the same awk already draws). Anchors =
the two rule lines at leg lines 1313-1314 (pair-6 pin c04105272ddd…);
patched leg sha256 9a2511db0134….

prove_fix.py — PROOF PASS (19/19):

- splice: apply rc=0; second apply idempotent (no change); --reverse
  restores the pin byte-for-byte; bash -n clean on both legs. (First run
  caught a real defect in my own fragment: an apostrophe in the awk
  comment terminated the awk single-quoted string — bash -n failed it;
  comment rewritten apostrophe-free, re-proven.)
- composition (java_tables/java_scan/java_roots extracted verbatim from
  each leg; VSROOT = impl-build tree, which carries analyzer_scope.vs +
  the src tree the pair-6 overlay does not pin — the heron acceptance is
  the authoritative run on the branch tree): a6/a11/v1 compose NOTHING
  under the fixed leg (orig: 1-2 root files + chains); vanilla_main
  composes nothing under either; j1 (File. ctor), j2 (Class/forName
  string), j3 (slurp + genuine File.) compose IDENTICALLY under both legs.
  Scanner evidence (the leg's own --java-scan): a6/a11 carry
  "F vs.ThreadUnsafePscr" x4; vanilla carries none (S System nanoTime =
  JAVA_ARMS arm; O slurp inert at interop=0).

## 2026-11-14 ~17:50 ET — step 4: acceptance filed to heron as DISPATCH #15

Payload pushed to claude/upbeat-fermi-4xc6x4 at 2d706728 (read-back
verified 8/8 sha256): specs/fold-fix/ctime/ctime4/{apply_fix.py,
vs_wasm_leg_java_roots_guard.txt, prove_fix.py, run-ctime4.sh,
probes/{j1,j2,j3,v1}.vs}.
run-ctime4.sh: stages pair-6 (hash-asserted), asserts the leg pin before
and the proven fixed sha after applying, MOVES ~/.cache/vs/compile ASIDE
before compiling (the brief's cold-cache requirement; heron's own round-2
UPDATE #9 caught a warm cache voiding a pass), compiles vanilla_main /
a11 / hand_vanilla3 / v1 / j1 / j3, checks vanilla's output sha256 against
round 2's banked results2/vanilla_main.wasm, and runs a11.wasm vs
vanilla_main.wasm on a fixture (wasmtime route, vs run fallback).
DISPATCH #15 filed on lane-m/heron-mailbox (next free number per the
seat's own AVAILABLE note; mailbox tip a29dd478, read-back verified).
Acceptance: a11 forms=24 vrows=24 wall near vanilla's; hand_vanilla3
forms <= 30; v1 forms=4; vanilla forms=23 + output hash unchanged;
j1 >= 80 / j3 >= 400 forms (genuine Java still composes); RUN-CHECK PASS.
RESULT #15 pending the seat's run — collect from the mailbox +
specs/fold-fix/ctime/ctime4/results4/ at 2d706728's successor commits.
