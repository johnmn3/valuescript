# 1BRC plan — implementation ledger (John's order, 2026-11-13 18:45 ET)

"Impl every step right now. We'll deal with the pair later." All work is
SOURCE in one tree: **~/workspace/1brc-pickup/impl-build/repo/vs** (the
assembly snapshot composed with landings A + A-FIX + B + C + D + E + F by
the collation driver's own manifests — every landing's ASSERTs green at
its own step; the compose-only final sweep is over-strict by construction
and was never the build's gate). No pair has been built from this tree.

## Steps and where they stand

- W0 (combined build + attribution): measurement, not an impl step. The
  D60 discriminator run COMPLETED on J 2026-11-13 (job 20261113T210831):
  pc-rounds variant (epoch pin neutralised) vs Landing A — ratio
  min/min 0.986, median/median 0.958 (n=7 each; variant min 8.793 s,
  A min 8.917 s). Verdict: the epoch pin is a MINOR contributor — it
  accounts for ~1.4 points (min) to ~4.2 points (median) of the ~9-point
  combined-build cost (A vs predecessor 1.092/1.091), NOT the bulk.
  The remainder sits in the rest of the patch set (tally E6–E9,
  D57-kernel, splice machinery) — attribution continues from there.
  Coarse speed-gate on the same run read variant/A 1.01 (PASS at
  tolerance 1.034), consistent. Record: J ~/1brc-jobs/d60-arm/
  (out/GATE-RESULTS.md, out/pc-rounds.log, rounds-out/times.tsv).
- W1 (ladder): exists — specs/ladder.sh + ladder-mac.sh on the specs branch.
- W2a (inlining): ROUTE REFUTED BY TEST 2026-11-13 — the vs-mesh
  `load_inlined` route (CLI precompile at -C inlining=y, then
  Module.deserialize) was implemented and then FAILED its small test:
  deserialize rejects the artifact ("compiled with intra-module
  inlining however the host is configured without intra-module
  inlining") because wasmtime 45's C API exposes no inlining setting
  for the host to declare. The fallback half worked exactly as designed
  (named rejection, plain compile, byte-identical output). The mesh
  edits were REVERTED the same evening; the mesh comment now carries
  the measurement, and impl-tests/test_inlining_wall.py pins the wall
  (a future wasmtime exposing the setter fails that test loudly and
  reopens the route). What follows is the superseded implementation
  note, kept for the record: VS_INLINING=1 precompiles with `wasmtime compile -C inlining=y` and
  deserializes the artifact (cached beside the program, named fallback to
  the plain compile). Python syntax-verified. The package-setter wall
  stands (no Config setter in wasmtime-py 45) — this goes around it, per
  the plan's own stated route.
- W2b (flush/EEK): DEFAULTS FLIPPED 2026-11-13 — boot.vs enc-policy! now
  initializes TALLY_FLUSH_MODE=1 (batched) and EEK_MODE=1
  (skip-when-ks-off); explicit env values still opt out. Per W2b's
  measured recommendation (−38% combined on vanilla 500k).
- W2c (seal): landed in C (Arm 1).
- W3 (windows): landed in B (corpus half) + C (kernel half).
- W4 (unboxed row / F3r intervals): landed in D (incl. errata 3+4).
  PARAM-INTERVAL DOOR (the A3 escalation): CORE IMPLEMENTED
  2026-11-13 — jit_wasm.vs `w5-rng-door-annotation` /
  `w5-rng-door-env`: the fn's IR meta key "rngParams" (one entry per
  parameter: nil or [lo hi], the join of proven call-site ranges) is
  installed under the parameters' R0 keys in the body's entry env,
  wired at every verified env birth: -wuni-param-env-build (the corpus
  path), w4-module-for, wfr-module-for, and backend.vs's wuni fn-env
  chain (via jw/w5-rng-door-env). Gated on VS_F3r; no annotation ⇒ the
  entry env is byte-identical to before. From the seeded env the
  ordinary machinery reads the facts (loop seeds, R4 narrowing, R5's
  counter test now able to close on a parameter bound). The annotation
  is a proof, not a hint: per cspeed D-1.2 its only writer may be
  compiler code that joined proven ranges — the call-site PRODUCER is
  the named remainder (see "Remaining" 1).
- W5 (table tier 2): landed in C (rows) + D (tier verdicts in the agg walk).
- W6 (no tuple / splice flip): landed in B.
- W7 (ranged reads): landed in E.
- W8 (the fold engine fires): **the producer, the P-A hook, the
  source-reduce (S2) hook, D41's seed/merge table, and the D22 roster
  rows were implemented by LANDING E** (file states E-src*, not patches —
  an earlier grep of E's patch dir missed them and the coordinator
  reported W8 unimplemented; that was wrong, corrected here and in
  MEMORY.md). REMAINING GAP CLOSED 2026-11-13: the P-B seed offer —
  `-agg-f6-offer` + `-agg-f6-seed-form` in macros.vs at -agg-try-site:
  a :p2 site over (pmap cfn (partition-all n X)) lowers to
  prog-h-fold-slices over the chunks (chunk fn = slice fn, merge var =
  combinef, INIT the single seed, rerun = the original form), with the
  C-9 identity wrap and __f6cap defns on the walk's caps channel.
  D21 (par-xf-apply over vector/range): NOT WRITTEN — re-derivation is
  blocked locally (see "Probe blockage"); fix site per the design is the
  trip's own producer (split / prog-h-fold-slices-of range arm), never a
  route-around. fold_par_test's D41 rows: E's `d41-direct-seed-rows`
  (fused transduce sites) is the measured-correct form; a direct
  (fold min coll) is a reducers contract violation (E, measured on the
  base pair) — the coordinator's draft rows to that effect were dropped.
- W9 (SWAR + SIMD): landed in D (SWAR) + F (SIMD/op 69, with F's opcode
  corrections). SCAN-RUNG shape 1 WIRED 2026-11-13: bw_scan's second
  fusion in program_runtime.vs now emits one IRCall to
  vs.core/rt-scan16 over the matched (base, ws, we, C) instead of the
  in-place SWAR loop — op 69's first consumer. Shape 2 (bw2-find-nl
  defn-shape fusion selection in bw_root): NOT WRITTEN — its diagnosis
  needs the defn's compiled IR (pair-level evidence); fix surface is
  bw_scan's pattern match against that defn's loop shape.
- W10 (start-up): landed in F.
- W11 (the door specialises): its interval half IS the parameter door
  above (a defn's parameters specialised by proven ranges at the door).
  The type half — dual bodies from one IR picked by a run-time door
  test per value (cspeed §2.B ¶3) — NOT WRITTEN: the composed jit_wasm
  has the F3f long binding edge and the rung's guarded-parameter
  aliases, but no dual-body parameter edge to extend; building one is
  pair-witness work, named in "Remaining" 1.
- W12 (answers by content): IMPLEMENTED 2026-11-13 — core.vs
  prog-h-fold-cache + fold-cache-arm! + prog-h-fold-slice-key, consulted
  inside prog-h-fold-slices: armed, a slice with a content key (line
  view: leaf+bounds; range: arithmetic; vector: content root) reuses its
  banked partial; unarmed (default) the engine is byte-identical in
  behavior. Exceptions/deopts never cached.

## Remaining (named, with fix surfaces)

1. **The door's call-site producer + W11's type half.** The door core
   is implemented (W4 entry above): what remains is the PRODUCER that
   computes "rngParams" — a per-unit pass joining w5-rng-proven
   argument intervals over every direct call site of each def, with
   the def's reachability closed (a def reachable from outside the
   unit, passed as a value, or applied dynamically gets NO annotation
   for the unproven parameters). Its home is the analyzer's per-unit
   pass family (the f6-emitted/agg-emitted atoms are the pattern),
   with one open staging question only a pair-level trace settles:
   call sites in defs analyzed AFTER the callee must still reach the
   callee's annotation before its body is compiled (two-pass unit
   analysis, or the annotation joins a later re-mint). W11's type
   half (dual-body parameter edge) shares that trace. Acceptance
   witness for both: the A2-style census — a defn whose parameters
   carry proven intervals emits ZERO checked-row calls on the
   parameter-derived ops, and rung_range_test's unproven rows
   (acc-steps with an unannotated n) still throw.
2. **D21 re-derivation + fix** — probe blocked locally (below).
3. **SCAN-RUNG shape 2** — bw2 fusion selection; needs the compiled IR
   of the bw2-find-nl defn shape (pair-level evidence).
4. **D2 semi rows** (12 bytewin_d rows, str/replace product vs raw-leaf
   scan, base-lineage): fix surface is the bw producers' semi arm;
   diagnosis needs the bytewin_d run (pair-level evidence).
5. **fold-door.sh fetch + VS_F6 guest-switch witness** — step-1 errands
   from W8's BUILD.md; the witness needs a built pair.

## Probe blockage (why D21 has no local repro yet)

Three pre-existing toolchain warts on hatch, all reproduced on the
PRISTINE assembly tree (not caused by any edit in this ledger):
- `vs run` of a program pulling lib:par-xf-apply dies in the lib-template
  reader: RecursionError in scripts/cljs-ns (form/ws), then
  "Unmatched delimiter: } (line 7739, col 78)" against macros.vs.
  Raising Python's recursion limit removes the first, not the second.
- wasm-threads/transform.py dies with IndexError on a plain
  `vs compile` output module (the bench build's modules differ).
- vs-mesh refuses the untransformed module (no TCB sidecar).
The pair-based test harness (how every landing proved its gates) is the
working probe route; it needs a built pair, which the operator has
deferred ("we'll deal with the pair later").

## Drafting copies

- ~/workspace/1brc-pickup/fold-work/vs — the coordinator's W8 drafting
  copy. Its P-A hook / producer / D41 drafts are SUPERSEDED by Landing
  E's versions in the composed tree (do not apply its macros/analyzer
  diffs anywhere). Its P-B draft was ported into the composed tree
  (seed-only form, above). Its vanilla_1brc.vs is the fold transplant —
  a hand rewrite, NOT the requirement (John's correction, 2026-11-13).
- The composed tree's git log carries one commit per landing from the
  collation driver; the 2026-11-13 additions are uncommitted worktree
  edits on top (macros.vs, core.vs, program_runtime.vs, boot.vs,
  vs-mesh).

## Small-test vehicle findings (2026-11-13 evening, measured on J + Mac)
- The dev image (redef link of the impl records) builds BYTE-IDENTICAL on J and
  macOS: ee0829288156bc47, 16,458,456 B. Mint of the five corpus files reads
  stale 0 on both boxes. core_vars.vs is NOT a corpus file — never mint it
  (linkstream refuses its records); the roster reaches builds only through
  kernel-records at bake time.
- A new core defn (fold-cache-arm!) is IN the image (byform.names carries it)
  but UNRESOLVABLE by any compiler whose roster predates it: core-name
  resolution runs through the kernel-baked roster. Session route = compile
  the forms into vs.core in-session (fast-loop installation); pair route =
  the bake with the roster row added (landing errand, still owed).
- The VS test dialect is NOT clojure.test/run-tests: deftest bodies run at
  load, `is` calls report-pass!/report-fail!, supplied by compiling
  vs1_clojure_test.vs in front of the file (vs-wasm-leg's rule). Session
  driver v3 evals that prelude into the test ns and reads its counters.
- Census flaw (both boxes): the serial census mint's full-tree check reads
  the overlaid-but-unminted kernel ports' records stale (972 rows:
  vs.kernel.wasm.boot + program-runtime spans). Fix in both sheets:
  git-checkout the two ports + core_vars before the census mint.
- byform-link on macOS needs a GNU-stat shim (its digest memo keys on
  `stat -L -c`); run-mac.sh v3 carries one. The C embedder does not build
  on John's Mac yet (reason in his embed-build.log, requested).

## P-B diagnosis + fix (2026-11-13 ~23:00 ET, from source)
- Why the offer never fired: agg's own admission refuses EVERY P2 merge —
  -agg-admit (macros.vs) answers :p2-unwired for any non-P1 extraction
  ("A P2 merge is not lowered", C-14 header). agg-recognise therefore
  returns kind=nil for every seed site, and the offer sat behind
  (nil? kind) in -agg-try-site — a branch seed sites can never reach.
  merge-stats itself FITS the merge grammar (merge-extract admits it);
  the seed gate was never the blocker. Also measured: a site inlined in
  a deftest body vs in a defn makes no difference here — both were
  walked and refused at admit (census3, defn-bodied s1-site).
- Fix (impl macros.vs, -agg-try-site): on the emit pass, a nil kind
  whose refusal is exactly :p2-unwired now runs -agg-f6-offer (kind
  forced :p2) before answering :go; every other refusal is untouched.
  Proof job on J: 20261114T035753 (re-mint macros, relink dev image,
  pb session test + scoped census grep for prog-h-fold-slices).
- fold_par_test's S1 rows share this shape: their sites were equally
  unreachable pre-fix (the battery asserts values, so it never showed).

## P-B replaced by the DIRECT WALK (2026-11-13 ~23:05 ET, John's directive)
John: "Walk every fucking form. Look at the name in the operator
position. Is it a `reduce` word? You know what to do." The seed offer
and the :p2-unwired hook are DELETED (macros.vs is byte-identical to
the composed HEAD again, plus one 10-line parse: f6-merge-form?).
New: analyzer.vs f6-direct — a walk over every form in agg-walk-top's
result handling. Operator `reduce`:
  A. (reduce rf init (pmap cfn (partition-all n src))), rf a unit
     defn that parses as a merge (the parse is the one soundness
     check), cfn any unit defn → (prog-h-fold-slices rf (fn [c]
     (cfn c)) (partition-all n src) init (fn [] site)), C-9 identity
     wrap over rf+cfn, cap defns in the fresh-defs assembly.
  B. (reduce combiner init (range …)) → split's slices folded from
     the combiner identity, combined seeded once with init.
Quote/comment/no-fuse subtrees and binder-shadowed rf/cfn are left
as written. Proof job on J: 20261114T040538 (fresh staging; the
earlier offer-proof job 20261114T035753 is moot — its emission shape
is the only part the direct walk shares).

## The auto-par pass — f6-apar (2026-11-13 ~23:40 ET, John's injest/VSv1 directive)
John: study injest's code walking + the VSv1 auto-par-fuse machinery;
"Unroll the whole namespace. Unroll all threads in the namespace.
Reorganize the namespaces lets and bindings for optimal folding. Then
reroll everything everywhere into injest's `=>` threads." Studied
firsthand (injest impl.cljc pre-transducify-thread; VSv1 macros.js
auto section: _unwindToSteps → _classifySteps → _rewindGroups, Phase 3
cross-binding fusion). Implemented in analyzer.vs as f6-apar, inside
the f6-direct walk: threads and nested stage chains unroll to
(seed, steps, terminal); stateless+pure steps (f6-stage-recipe +
inferPurity) fold through prog-h-fold-slices with split on the seed;
a terminal (reduce rf init?) folds with rf; a step-only chain rerolls
as (sequence (comp steps…) seed); (transduce xf rf init C) folds with
C's stages first. Let reorganization: a single-use binding whose RHS
unrolls is inlined into exactly one seed slot (later rebindings and
binder crossings refuse). Shipped at specs tip 33357b27 with
impl_apar_test.vs. NOT yet run anywhere — its proof waits on the pb
diagnosis below (same staging).

## Proof job 040538 (direct-walk image) — ran 2026-11-13 ~23:44 ET
Mint CLEAN 5510 stale 0 (5496 + 14 direct-walk defns); dev image
31d95fccc80c8595 linked. Sheet verdicts VOID as evidence: the clone
predated the sheet fixes (serial full-tree census, old driver), pb
load=WALL, door never ran. The pb wall was chased down separately:

## The pb hang — diagnosis (2026-11-14 ~00:00–01:45 ET, J session probes)
- Bisect over the pb file's first defn (parse-tenths) on image 31d95f:
  let+first OK, subs OK, shadowing binding OK, parse-long arithmetic
  OK. The trigger is a QUALIFIED call through an UNDECLARED alias:
  (defn pt [s] (str/index-of s ".")) in a namespace with no
  [clojure.string :as str] require HANGS (>120 s). With the alias
  declared, spelled clojure.string/index-of, or called by its internal
  name vs.core/prog--clojure-string--index-of, it compiles at once.
  Resolving the var alone (def pt2 str/index-of) is fine; a qualified
  call to vs.core/inc is fine; VS_F6=0 made no difference (env
  passthrough to the guest unverified — that arm is inconclusive).
- CONTROL: the same undeclared-alias form on the PRISTINE SHIPPED PAIR
  (c0ed2a39) also times out (>150 s). The pathology is PRE-EXISTING
  resolver behavior in a bare session namespace, NOT a fold-pass
  defect.
- Why the sheet hit it: session_tests.py STRIPPED each file's ns form
  (its own header said so) and in-ns'd instead — the files' :require
  aliases never took effect in-session. The real compile path (mint)
  evaluates the ns form; the pb file mints clean. DRIVER FIXED:
  the ns form is evaluated, never stripped; per-eval timeout added.
- With the ns form evaluated, the pb load gets further and the
  embedder DIES: "wasm trap: wasm `unreachable` instruction executed"
  (stderr captured on the rerun). Which form traps is NOT yet named:
  the one form-at-a-time probe had a splitter bug (it ignored
  comments, so its first "form" was a blob starting mid-header-comment
  — that result is void). formprobe.py (comment/string-aware) is
  written; the Mac sheet now runs it automatically when pb does not
  pass whole. TRAP BISECT = the Mac run's output.
- W12 install error (finally captured by the fixed driver):
  "Unable to resolve symbol: rt-ident? in this context" — rt-ident? is
  a KERNEL export (program_runtime f1103o), bound at pair-compile time
  through core.vs's declare block. In-session installs of core forms
  need the same declares: proven ((declare rt-ident?) then a defn
  using it compiles and runs). DRIVER FIXED: the W12 install evals
  every (declare …) form extracted from core.vs before the W12 forms.
  W12 verdict itself still owed (the rerun died at pb before w12's
  rows could print — no: w12 ran FIRST and printed install=WALL; with
  the declare fix its rows are owed from the Mac run).

## Hatch write fault — characterized (2026-11-14 ~02:2x ET)
The local mint saga's root: on hatch, process file writes fail with
EPERM in TIME WINDOWS (minutes long): inside a window, 300/300 probe
writes fail (python, bash cp, rsync — every route), files land at
0 bytes; outside it, everything works. File-tool writes land during
windows. It killed three local attempts (a mint's shutil copies, a
records cp -r mid-tree, an rsync that failed on one file 4× then
passed on the 5th). A VM replacement (up 7 min at check) killed a
fourth. Mitigation built: run-local.sh stages with stamps + retries,
shim/sitecustomize.py retries shutil copies through windows. Local
loop shelved on John's order (2026-11-14 ~02:42 ET: wrap it up for
the Mac) — run-local.sh + shim remain in impl-tests/ if resumed.

## Mac wrap-up (2026-11-14 ~02:47 ET, shipped, read-back verified)
specs/impl-tests on lane-m/1brc-landing-specs: session_tests.py
(fixed driver, sha 4242e749…), formprobe.py (new, sha 68e429b3…),
run-mac.sh (session output tee'd; pb form-bisect fallback; embed-build
log tail inline on failure; apar census added; sha 42307c6e…). All
three PUTs read back MATCH via the contents API. John's run of
run-mac.sh is the next proof: session rows (w12/pb/door/apar),
PB-CENSUS, APAR-CENSUS, and the form bisect if pb traps.
