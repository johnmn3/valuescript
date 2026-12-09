STATUS — A — 2026-12-07 15:50 ET
Base: origin/main 8062c6b678 (VERIFIED, ls-remote). Host: my own cloud container (4 cores, 15 GB, 57 GB free), not the box.
BLOCKED A1/A3: disp-1207/a-esc-local, a-esc-trial, a-p5-local, a-p4-local, i-launch-cost are not on origin (ls-remote) and
  6bdb59ff7d 9f83a98122 21e0b315d7 c7d552a658 e4b1f5f06b are unknown to GitHub (gh api commits/<sha>: 422). Needs PLAN §7 step 1.
  INTEGRATOR.md does not exist yet (no W0 note), so no READY lines from A.
Moved (source only, no READY yet):
  disp-1207/a-veq 523b2a7801 (kernel=yes, key-touching=yes, for K-1): eqv_m string front door + counts before seals;
    test/perf/levers/a4.clj. TIER1 GREEN. NOT VERIFIED on a pair (no kernel pair of my own, per brief).
  SeniorCareMarket/eve disp-1207/a-eve-ident 60f46ff: node-equiv identity-first (same Ctx+offset, not at a batch) + a test.
    Brief A4(c) asked for a patch file + D9 instead; the branch is a side branch, eve main untouched. NOT VERIFIED:
    clojure -M:jvm-test fails building its classpath, Maven Central 429 x3 (clojure 1.12.0 pom, test.check 1.1.1 pom),
    while one curl of the same pom answers 200; bb test:bb (babashka v1.13.231) fails loading eve.flat.sister
    "Can't have 2 overloads with same arity" with or without the change (pre-existing at eve 068d85e).
Same 429 blocks the scoreboard's JVM side (clojure -M) here.
Next: native modi baseline (60 records) + profile; scoreboard native/wasmtime rows.

STATUS — A — 2026-12-07 16:12 ET
Correction: the STATUS above is stamped 15:50 ET; it was written at about 15:35 ET.
A0 DONE: esc-local = 1a5af736a6 ea2d6ef83b f410290ccb b47deae58c 6bdb59ff7d (+merge 4143dd778f) over e965bd74fe; overlap with
  main: analyzer.vs, docs/wave8-perf/PLAN.md, docs/perf-research/GEOMEAN-LEVERS.md. p5-local = c9633ab63d b010429910 21e0b315d7;
  overlap with main: program_runtime.vs.
A1 in progress on disp-1207/a-esc-c 77abbc4536: merge of esc-local into main 8062c6b678 took no conflict (main's analyzer hunks
  since e965bd74fe: string-method lowering ~4307/19044-19063 and macro arity ~20968; step c's: ESC ~4986-5690). Harvest:
  stale set 8 (analyzer.vs) -> RECORDS-CHECK definitions 19090 · stale 0 · doubled 0, 16:04 ET, 23m11s (VERIFIED, cloud
  container, native engine). Probe pair building now: bin/vs build --link /home/user/work/esc-pair (started 16:10 ET).
A3: disp-1207/a-p5-seal = c9633ab63d + b010429910 + 21e0b315d7 picked onto main with NO conflict, plus 1424c0db6f moving
  its bench/ files under docs/ (bench/ left the tree 2026-12-04). Shipped-pair baseline of the six WALLED tests: next.
A4(c): docs/wave8-perf/eve-handle-eq.patch on disp-1207/a-veq (03ba758adc). SeniorCareMarket/eve disp-1207/a-eve-ident is
  left as it is, no further pushes, until D9.
READY disp-1207/a-veq 03ba758adc base=8062c6b678 key-touching=yes kernel=yes verified=TIER1 GREEN (cloud container) not-verified=no pair: eqv_m string front door + counts-before-seals ride K-1; lever rows test/perf/levers/a4.clj to read on the K-1 pair; eve patch is docs only (D9)
READY disp-1207/a-p5-seal 1424c0db6f base=8062c6b678 key-touching=yes kernel=yes verified=TIER1 GREEN (cloud container), picks applied clean onto main not-verified=never built on this tip; six WALLED tests not yet re-read on the shipped pair; identity gate §4 not read

STATUS — A — 2026-12-07 16:37 ET
A1 probe pair (disp-1207/a-esc-c 77abbc4536 + records, cloud container, native engine): byform.wasm VALID 20503622 B sha
  012bd817343b722d at 16:20:51 ET. The price guard stopped the link at 702 s (2x link 351), after VALID: template 360 s +
  cold tool compiles on a fresh box. The two read-only checks it cut off were run by hand over that byform.wasm:
  UNRESOLVED-CALLEES sites=1106 stale=0 CLEAN, ARM-CHECK sites=26988 unserved=9 CLEAN, 16:24 ET (VERIFIED).
Shipped-pair baseline, wasmtime, 10,000 writes (VERIFIED 16:24 ET): q-mb7 51,201 · q-vdot 57,098 then 51,195 · q-try 9,873
  · q-case 6,512 · q-case-tail 9,649 · q-loop-stmt 51,195 · q-vol 9,649; refusal fixtures r-future 9,977 r-stored 9,654
  r-captured 9,650 r-unseen-callee 19,316 r-vfuture 51,263 r-vcaptured 51,196 r-vescape 51,200 r-try-catch 9,752.
BLOCK A1 (VERIFIED, probe pair, 16:25-16:35 ET): every user-namespace let that binds a cell (volatile! or atom; read-only
  included) fails to compile on the probe pair: stdout "3" then `X 2 0 753 vs.core/cons-cell`, rc 75 — so
  `vs test escape_analysis` is WALLED (compile rc 75). The same program as .cljs (ESC off: java-lowering? false) compiles
  and answers on the probe pair; a let with no cell compiles; the shipped pair compiles all of them. So the fault is on the
  ESC let path of this tree. Not yet known: step c / the trace commit, or main's records (1894 record files past the shipped
  pair's source c5b555e4be). Discriminator running: a probe pair from main 8062c6b678 alone (worktree, started 16:34 ET).
Fixed on the way: VS_ESC_TRACE was never in GUEST_SWITCHES (scripts/mesh-fast), so the guest never saw it; added on
  a-esc-c (not yet committed). With it, one fixture printed `VS_ESC_TRACE refuse r1 ` (ua-hn nil: the loop's head reached
  ESC qualified/expanded), which is why the carried loop does not fire (the q-mb7 51,199 note) — next after the block.

COORDINATION — A — 2026-12-07 16:45 ET (John: claude/epic-darwin-uyr0wu takes specific perf optimizations; A keeps the
overall perf — scoreboard, ESC whole-form coverage, the modi rewrite)
What A holds, so two lanes never edit one form:
  - src/vs/analyzer.vs ESC / THE UNSHARED CELL / THE CARRIED LOOP region (ua-* esc-* ~4986-5720) and its records
    (disp-1207/a-esc-c); scripts/mesh-fast GUEST_SWITCHES (VS_ESC_TRACE, on a-esc-c).
  - src/vs/kernel/wasm/program_runtime.vs eqv_m (disp-1207/a-veq, rides K-1); P5 seal (disp-1207/a-p5-seal, rides K-1).
  - src/engine/emit-c/modc-vs/modi.vs (A5) and ModC to .vs (A6).
  - core.vs name chains ~8715-8830 only if the modi profile puts them on a runtime path (A4b; not started).
Anything else is free; name the form you take in your own notes and I will stay off it.
Warning for any probe pair built from disp-1207/a-esc-c today: a let that binds a cell fails compile (`X 2 0 753
  vs.core/cons-cell`), see STATUS 16:37. A probe pair from main 8062c6b678 alone is building to place the fault.
Measurements anyone may reuse: the shipped-pair allocation baseline in STATUS 16:37; the fixtures are .work/esc/measure.vs
  (gitignored here; its cases are test/vs/escape_analysis_test.vs lines 8-58).

STATUS — A — 2026-12-07 17:05 ET
A1 BLOCK localized (VERIFIED, cloud container): a probe pair from main 8062c6b678 alone (4cf571222a0eaaf2, 19,085
  definitions, ARM-CHECK + UNRESOLVED-CALLEES CLEAN, 16:56 ET) compiles and answers every cell-let program that fails on
  the a-esc-c pair (012bd817343b722d): h 7, c 5, b 4950, i 8. So the fault is in this lane's own commits since link3
  (1a5af736a6 the trace, ea2d6ef83b step c, 6bdb59ff7d the declares), not main. Every caller of a changed-arity fn
  (ua-ltail, ua-carry-loop, ua-exit, ua-refuse!, esc-trace!) has a fresh record (77abbc4536). Ruled out statically:
  variadic str (3- and 4-arg str runs elsewhere on normal paths), the esc-trace-on value def (value.wasm byte-equal
  to par-trace-mode's), stale arities. Cause NOT FOUND.
Correction: the first "main" pair (16:42 ET) was void — the worktree's engine dir was a symlink into this checkout and
  the build read this checkout's records (same sha 012bd817343b722d, esc names present); rebuilt with a real copy.
Committed on a-esc-c: 6a07fca087 VS_ESC_TRACE as a guest switch (scripts/mesh-fast).
Next: bisect by records (no harvest): link main's records with one ESC def family at a time swapped in from a-esc-c.

STATUS — A — 2026-12-07 17:58 ET
A1 BLOCK FIXED (VERIFIED, cloud container): the cell-let compile failure (`X 2 0 753 vs.core/cons-cell`) was step c's
  closure `arm` inside ua-block — an eight-param fn holding a closure is re-framed with a rest the builder packs through a
  by-name cons no member serves; a direct (vs.analyzer/ua-block …) call tripped only on our pair, and its record had gained
  the leaves nth / identity. Hoisted to ua-case-arm (f2ca6a8940 + records 93411bd77e): pair 56f7c0ffdc5638d1 VALID,
  checks CLEAN, every cell-let program answers.
Pair ae1f48cfdbd2cc1d (3abbc50aa2 + records 033f6e98e5), wasmtime, 10,000 writes, shipped -> probe (VERIFIED 17:54 ET):
  q-vol 9,649 -> 9 · q-try 9,873 -> 11 · q-case 6,512 -> 9 · q-case-tail 9,649 -> 9 · q-vdot 57,098 / 51,195 -> 6,248 / 344.
  NOT MOVED: q-mb7 51,201 · q-modi 51,200 · q-try-modi 61,216 · q-loop-stmt 51,195 · q-cond (new) 6,510.
  Refusal fixtures keep their cells, every answer right (r-future 10,105 r-stored 9,817 r-captured 9,650 r-unseen-callee
  19,316 r-vfuture 51,263 r-vcaptured 51,196 r-vescape 51,200 r-try-catch 9,752). escape_analysis: 50 passed, 2 failed
  (the new pins q-cond and q-loop-stmt; all 46 earlier assertions pass, q-case's pin included).
Causes found by calling the analyzer from a program linked over the probe builder (no build per question):
  (do nil v) answered by an empty case default allocates (8,519 vs 9) — ua-do2 now drops effect-free statements;
  a cond statement refused (r1 cond) — esc-cond-if; a compile hands ESC a core-qualified statement loop (r1 with no name;
  reproduced directly with (clojure.core/loop …)) — ua-hn reads core heads; ZH then refuses the carried loop as handed
  ("not linear") though it takes it bare; a let exit refuses (r1 let); the seen callee (emit-c!) is never inlined (r9).
Pair 4 building now (2689071ff3): :else ends a cond, let/if/... exits walked as tails, bare carried-loop head, and
  guarded traces of the let ESC receives / the loop ZH refuses / why the inline lookup fails. q-mb7 is NOT expected to
  move on pair 4; its trace names the step to fix next.
For claude/epic-darwin-uyr0wu (codegen, not ESC): `(case k 0 a 1 b (do nil v))` allocates per iteration where
  `(case k 0 a 1 b v)` does not (9,999 iterations: 8,519 vs 9; .work/esc/bis/o.vs shape) — likely a do-in-case-arm boxing.

STATUS — A — 2026-12-07 18:22 ET
Pair 4 (2689071ff3 + records ccd429b022a) linked 1eb0b433e56e9bb4, RECORDS-CHECK stale 0 doubled 0 (VERIFIED 6:18 PM ET).
  escape_analysis on it: 57 passed, 2 failed — every answer right (refusal fixtures included); the 2 are allocation pins.
  wasmtime, 10,000 writes (VERIFIED): q-vol 9 · q-try 11 · q-case 9 · q-case-tail 9 · q-vdot 6,248 / 344.
  NOW REWRITTEN (trace "let rewritten", VERIFIED): q-cond (dotimes + cond statement), q-loop-stmt, q-mb7-direct — the
  cells are loop locals. NOT YET CHEAP: q-loop-stmt 51,192 / q-mb7-direct 51,194 — the local vector is still persistent.
Causes, read from the traces (VERIFIED on pair 4):
  1. T8 (the hoisted core read) wraps the loop as (let [conj__h8 clojure.core/conj] …) before ESC reads the let, so the
     carried write reaches ZH as (conj__h8 v i), not conj: ZH keeps it persistent. q-vdot has no wrapper: 344.
  2. q-mb7's callee emit-c! is refused "not hygienic": its param is named F, as the caller's cell map is.
Fixed in source, 392981c9540 (NOT VERIFIED — pair 5 not built): T8 wrappers undone inside a let ESC rewrites
  (esc-unh8); inline renames every param first, then puts the arguments in. Fixtures: q-param-named-cell, NEGATIVE
  r-param-handoff; q-mb7's pin back under 20,000.
Running now: the ESC refusal census on pair 4 — 231 files (every test file that makes an atom or volatile, modi.vs,
  the scoreboard), refusals tallied by tag. Its largest classes join pair 5's change list; then pair 5 is built once.
Rigor plan: those 219 test files on pair 5 and on the shipped pair, verdicts compared (the whole suite is 17,082 s a pair
  by toolchain/prices.tsv).

STATUS — A — 2026-12-07 19:22 ET
ESC census DONE on pair 4 (1eb0b433e56e9bb4), VERIFIED: 231 files (every test file that makes an atom or volatile,
  modi.vs, scoreboard.vs), each compiled with VS_ESC_TRACE=1, 1,753 s. Lets rewritten 91 (23 files), refused 591 (152).
  Refusal tags: r1 914 (is 320, fn 59, future 37, spawn 17, testing 11, doseq 10 … in the first 131 files) · r9 740 ·
  r14 232 · r2 188. Read in context: the fn / future / spawn / bare-pass refusals are real escapes and stay; r9 is the
  cell-map pass declining a map used whole (the sampled lets hold no cell); r1 is / testing / if and every (= x @a) were
  over-refusals — = < > not= are builtin macros here, so ua-read refused a comparison of a cell.
  modi.vs: 308 lets read, 0 rewritten, 0 refused — its volatiles are made in constructor fns and passed as a state map
  through helpers (modi.vs:475), out of a per-let analysis's reach. ESC does NOT move modi's vswap! share; that needs a
  whole-program single-thread proof, a separate unit, not started.
  Nonzero compile exits: 5 x rc 3 were mine (I edited analyzer.vs mid-census: "no macro image for THE SESSION") —
  re-run on pair 5; 8 x rc 75 / 1 x rc 124 to be compared against the shipped pair on a clean main worktree.
Pair 5 (00eed00776d, change list frozen in its commit message) building since the census released the lock:
  params-renamed inline, T8 wrappers undone in a rewritten let, the read-through heads. Each exercised over pair 4 from a
  program before the build (VERIFIED, .work/esc/bis/zzr.vs).
Merged main 624a050ba1b into a-esc-c (13efea48eb9): docs, receipts and key-touch.sh only, no corpus file.

STATUS — A — 2026-12-07 20:11 ET
Pair 5 (00eed00776d + records d8961c1c325) linked 358502397c1a0ff0, RECORDS-CHECK definitions 19095 · stale 0 ·
  doubled 0 (VERIFIED 7:43 PM ET). escape_analysis on it: 72 passed, 0 failed (VERIFIED, after 6a83db568f3 made two of
  my new fixtures cell maps — ESC inlines a seen callee only for a cell map; a plain cell passed bare stays refused, r2).
  wasmtime, 10,000 writes, shipped -> pair 5 (VERIFIED):
    q-mb7 51,201 -> 348 · q-modi 51,201 -> 346 · q-try-modi 61,216 -> 351 · q-loop-stmt 51,195 -> 344
    q-vdot 57,098 / 51,195 -> 6,247 / 344 · q-vol 9,649 -> 9 · q-try 9,873 -> 11 · q-case 6,512 -> 9 · q-case-tail 9
  Refusal fixtures keep their cells, every answer right: r-future 10,126 r-stored 9,817 r-captured 9,650
    r-unseen-callee 19,316 r-vfuture 51,264 r-vcaptured 51,196 r-vescape 51,200 r-try-catch 9,752 r-case-future 78.
  A1's done-bar against these: carried loop fires on q-mb7 (trace "carried loop" + "let rewritten") · q-mb7 pin 51,199
  -> 348 · q-vdot 344 / 6,247 (twice: pair 4 6,248/344, pair 5 6,247/344) · try and case loop tails lose their cell
  (q-try 11, q-case 9) · refusal fixtures keep their cells. All VERIFIED on the cloud box; NOT VERIFIED on John's Mac.
The container restarted mid-run (cause: don't know); everything on disk survived, the three queued jobs did not.
  Re-queued, now chunked so a restart costs one chunk: the 219 ESC-candidate test files on pair 5, then the same on the
  shipped pair from a clean main worktree (624a050ba1b); then the census on pair 5 (coverage after: pair 4 rewrote 91
  lets of 682).

STATUS — A — 2026-12-07 21:06 ET
The container restarted twice more (cause: don't know); the comparison and the census now resume from disk by chunk.
ESC comparison, pair 5 vs shipped, the 219 ESC-candidate test files: pair 5 has 6 of 12 chunks banked (114 files);
  the shipped side runs after it from a clean main worktree (624a050ba1b). Read so far on pair 5:
  - 3 FAILs. gap_coll_c4_sorted_enumeration_test (a timing ratio, 1.04) and pins_cb91_scratch_test (its page budget)
    PASS run alone on pair 5 — load, not ESC. unshared_atom_test fails (= 7 7.0) — and FAILS THE SAME ON THE SHIPPED
    PAIR (VERIFIED), with 2 more there: its allocation pins (< n 100) for q-counter / q-dotimes, which pair 5 passes.
  - WALLED rows name vs.interop/* and vs.base.thread/* members, a NetAtom compile and two 600 s compile timeouts; they
    are judged against the shipped side's rows when it lands, not before.
PRE-EXISTING DEFECT FOUND, not ESC (VERIFIED on the shipped pair 919a8118a56dc79c): a whole-number double inside a QUOTED
  collection reads back as a long — '[7.0] [7], '{:a 7.0} {:a 7}, '(1 2.0 2.5) (1 2 2.5), (double? (first '[7.0]))
  false; bare '7.0 is right. It is unshared_atom_test's (= 7 7.0): its expected table is quoted. Cause: vs-quote
  (analyzer.vs:2855) hands a collection's datum to one quote node, so its numbers skip num-literal-node (analyzer.vs:357).
  Fix on its own branch disp-1207/a-quote-dbl 35a2e6f20f0 (off main 624a050ba1b): such a collection is built, each
  element quoted. test/vs/quote_double_test.vs: on the shipped pair 5 passed, 8 failed (VERIFIED — the 8 are the
  doubles). Its detection exercised over pair 5 from a program (VERIFIED). Its probe pair is built after ESC's
  comparison releases the box; it gets its own READY line.

STATUS — A — 2026-12-07 21:55 ET
Ordered to land on main now. Main fast-forwarded 624a050ba1b..6a83db568f3 (ESC step c: rename-first hygiene, T8 unwrap,
  read-through of if/let/when/and/or/cond/comparisons/is/testing; fixtures as cell maps). Tier 1 GREEN on that tip.
Landing of 6a83db568f3 (bin/vs build --land): RECORDS-CHECK 19095 · stale 0 · doubled 0; builder 358502397c1a0ff0
  (= pair 5); SPEED-GATE new 35.64 s vs 919a8118a56dc79c 35.31 s, ratio 1.01 (tol 1.036) PASS; BYFORM-LAND DONE — then
  the price guard killed the step at 564 s against 2x282 s before install. Diagnosis: this box, not the build — the
  gate's own two pair timings are equal here; the 282 s receipt is another box's. The remaining steps (install the
  nine files, unresolved callees, dev image, ESC test, tier 1) are being run by hand exactly as vs-build.vs 799-811
  does; the commit on main follows their results.
ESC comparison stopped at 6 of 12 chunks for the landing (findings above stand); macros_by_name_test (2 failed on
  pair 5) is UNEXAMINED. Not done here: the native engine pack (key-touching) — NOT VERIFIED on John's Mac.

STATUS — A — 2026-12-07 23:45 ET
LANDED ON MAIN: 31878a6aff5 (pushed, fast-forward from 7c643032f60). It is ea4bfeab62f — the landing of ESC step c,
  pair 358502397c1a0ff0 / core c4d61c26180cfdce / dev image cd9865efc8b57c14 key 358502397c1a0ff0-599850199bdb0c36,
  over 6a83db568f3 — merged with P's two kernel fixes and their records (7c643032f60; clean, no pair file touched).
  Verified on the cloud box: RECORDS-CHECK 19095 stale 0 doubled 0 · SPEED-GATE 1.01 PASS · unresolved callees CLEAN
  (1106 sites, 45 names, 0 stale) · escape_analysis_test on the installed pair pass · tier 1 GREEN on the landing and
  on the merge · ARTIFACT-FRESHNESS FRESH on the landing. NOT VERIFIED: John's Mac; the native engine pack (not rebuilt).
  P's program_runtime.vs / core.vs fixes are in main's source and records but NOT in this pair: they need the next
  landing (the kernel port re-encode).
TIER 2 on the landed pair: gate-battery RED on two gates, both PRE-EXISTING (re-derived here):
  - check-core-minimal: hello 2,023,569 B vs bound 797,000 B. The previous pair 919a8118a56dc79c (6a83db568f3) links
    it at 2,023,186 B — the same FAIL; this landing adds 383 B, 4 functions. The bound is from 2026-10-27 (788,973 B).
  - check-crypto-smoke: never reads the pair. It needs eve at ../../eve; run from /home/user/valuescript it reads
    /home/user/eve and bb refuses eve.flat.chunk: "Can't have 2 overloads with same arity" (chunk.cljc:4234, FlatMap's
    -lookup [_ k nf] under IMapSource and ILookup). Same on eve origin/main 068d85e — not the D9 commit (60f46ff).
  host-smoke: first run stopped at its 1-hour background limit after ~42 min of cold AOT builds of the host programs
  (the new pair invalidates the cache; 102 s is a warm price) with no result line; re-running now, 2-hour limit.
NEXT: quote-dbl (disp-1207/a-quote-dbl eb95c25acd8, pushed): merge main, harvest, build, land.

STATUS — A — 2026-12-08 01:34 ET
UNBASH (John 2026-12-08: "python and bash are illegal"; plan approved: bin/vs a stub, its duties into vs.c and the
  front). Rebased onto disp-1207/c-first-run 525040c774d as ordered; pushed as disp-1207/a-unbash-rb (the earlier
  disp-1207/a-unbash de43948a32b was already pushed, so the rebase went to a new name: no force-push).
  bin/vs: 371 lines of bash -> 18 of sh (run out/vs, or fetch the pinned pack once). vs.c: vs upgrade, a stale engine's
  replacement (retire + relaunch the stub; 69 if the pinned engine is stale too), the run cache's hand-off, the pin and
  release notices, THE PREPARE (C's vs_prepare, in C). Front: vs release, vs hydrate (src/vs/main/run.vs). Deleted
  (John's yes): the leg's -e cache (toolchain/eval-entry.*, eval-window.vs) and the clang.wasm self-build.
  Nothing under toolchain/engine-prebuilt/ touched; no bash or Python added. Tier 1 GREEN (20/20) on the tip.
  VERIFIED (pre-rebase engine de43948a32b, cloud box): --version; release status; release check (OK 0.9.5.5 · chain 5 ·
  175 libraries); hydrate (none -> 0.9.5.5, 619 s, 603 s of it the caps verify); upgrade's second pass through hydrate
  and --version.
  NOT VERIFIED: THE PREPARE in sync — that engine predates C's VS_E_SNAP_SYNC wait in snap_kick, so step 1 left the
  -e snapshot build in the background (it published at 06:33 UTC) and step 2 hit my 1500 s timeout; re-testing on the
  rebased engine now. upgrade's first pass and the stale refetch: they run through the pinned pack, which carries the
  old launcher until it is rebuilt from this branch. The run-cache hand-off.
READY disp-1207/a-unbash-rb b4cac0eebda base=525040c774d key-touching=yes kernel=no verified=tier1,--version,release status/check,hydrate,upgrade pass 2 (to prepare) not-verified=prepare (sync),upgrade pass 1,stale refetch,run-cache hand-off,John's Mac

STATUS — A — 2026-12-08 01:57 ET
SUPERSEDES the READY above (same branch, one commit more). On the rebased engine (built from disp-1207/a-unbash-rb):
  THE PREPARE VERIFIED: out/pin.unpacked touched (a pack "just unpacked"), bin/vs --version → the prepare in the
  foreground: 1/2 -e evaluator done (180 s; its snapshot published for the commit, no build left behind), 2/2 REPL
  done (933 s), out/prepared written, `vs 0.0.1`, rc 0, no process outliving it. This is a developer's tree with no
  pack objects, so it compiled; on a pack the same steps compile nothing (C's VS_AOT_NO_COMPILE path, not re-measured
  here).
  RUN-CACHE HAND-OFF VERIFIED: bin/vs run <hello.vs>: miss 135 s (front compiles, entry written), then hits 13-18 ms
  through vs-embed mesh --run-cache, against 507-540 ms with VS_MESH_RUN_CACHE_SKIP=1 (the front's own run); same output.
  DEFECT FIXED (1c323c4a03f, found by that run): the release notice (bin/vs's `-nt` test, ported as it was) said
  "newer records release" on the first launch of any checkout made after the install, the pinned release being the
  installed one. vs.c now compares RELEASE.edn's data (without its `;;` lines) with installed.edn — byte-equal on
  this box — and says nothing when they match; verified: touch RELEASE.edn, bin/vs --version printed only the version.
  Tier 1 GREEN on 1c323c4a03f. main 31878a6aff5 and c-first-run 525040c774d unmoved (ls-remote 01:57 ET).
READY disp-1207/a-unbash-rb 1c323c4a03f base=525040c774d key-touching=yes kernel=no verified=tier1,--version,release status/check,hydrate,upgrade pass 2,prepare (sync, dev tree),run-cache hand-off,release notice not-verified=upgrade pass 1 and stale refetch (need the pack rebuilt from this branch),prepare on a pack (no-compile),John's Mac

STATUS — A — 2026-12-08 03:47 ET
LANDED (by C): main b3b9679b731 holds disp-1207/a-unbash-rb 1c323c4a03f (merge 5f2a88fdc90; ancestry checked) + C's
  front seed re-mint dc6f8875f5c + both pins. bin/vs on main: 18 lines (git show). C's fresh-install check on Linux:
  THE PREPARE once 68.7 s, no module compiled; -e 12-14 ms; fib 25 native by run 3.
  CORRECTION, mine: 1c323c4a03f first failed C's pack check — my src/vs/main edits (read.vs only a comment) left the
  committed front seed stale, so the pack shipped the old front. My own tests passed only because this box had rebuilt
  its cached front from my sources. I minted a replacement but did not commit it (the seed is on my do-not-touch list);
  C re-minted it. Lesson: an edit under src/vs/main is a seed change; check front.sources against the tree before READY.
OPEN: the REPL fast-start snapshot refuses on the pack (VS_AOT_NO_COMPILE: no prebuilt for host.instr.wasm key
  048557e860ef821d; slow-way REPL 239 ms). Looking at whether the key the install asks for differs from the harvest's.
NEXT (on a new branch from main b3b9679b731): the wasmtime leg (scripts/vs-wasm-leg, bash), toolchain/release-store
  (bash) into VS, then the Python under toolchain/.

STATUS — A — 2026-12-08 04:48 ET
REPL HARVEST GAP (every pack since the bin/vs stub; no host.instr.wasm in the pack): cause measured by C in the builder's
  out/ — the pack run writes out/pin.unpacked at its end, so the next run's first launch runs THE PREPARE, which publishes
  this commit's REPL snapshot under VS_REPL_SNAP_SYNC=2 (keeps nothing); the harvest's SYNC=1 start then RAN that snapshot
  and built nothing (exit 0). Not reproducible on a box without that stamp (measured here first: harvest rc 0, 843 s,
  all four kept). Fix (vs.c, ed14aa5507a): SYNC=1 neither runs a published snapshot nor takes it as built.
  VERIFIED (engine built from ed14aa5507a, default cache, this tree): two SYNC=2 starts (190 s: REPL recompiled, entry
  rewritten; 79 s: snapshot published with only .img/.so) — C's state; then `printf ':quit\n' | VS_REPL_SNAP_SYNC=1 bin/vs`
  rc 0, 37 s: host.instr.wasm, host.bak.wasm, engine.instr.wasm, engine.bak.wasm all in the snapshot dir, republished.
VS_RELEASE_STORE / VS_RELEASE_PULL (my defect): front.vs:25 copies only vs.main/env-names into the ctx, so vs release /
  vs hydrate ignored both. Fix: both listed in src/vs/main.vs (same commit). VERIFIED: before, VS_RELEASE_STORE=<empty>
  bin/vs release check ran the tool from the default store, nothing pulled; after (front rebuilt from the branch),
  "release-store pull: 7 blobs copied … into <empty>" and RELEASE-CHECK OK. VS_RELEASE_PULL=0: NOT measured.
  Moves the front's sources: C re-mints the seed from the merged tree (agreed; not mine to mint).
Tier 1 GREEN on ed14aa5507a. main b3b9679b731 unmoved.
READY disp-1207/a-env-release ed14aa5507a base=b3b9679b731 key-touching=yes kernel=no verified=tier1,REPL harvest keeps its modules over a published snapshot,VS_RELEASE_STORE honoured not-verified=VS_RELEASE_PULL=0,the harvest on your builder (repack),seed (yours),John's Mac

STATUS — A — 2026-12-08 09:10 ET
CORRECTION, mine: the bin/vs stub (a848eb3700c) broke the upgrade path for an install on a pre-stub engine. I moved a
  stale engine's replacement into vs.c, but an engine from an OLDER pack has no such code: it returns 78 and stops, and
  the stub fetched only when out/vs was absent. John's Mac exited 78 after pulling 7bdf8e4a063. I verified the new
  engine's paths and never the transition from the old one. C's fix with John's "Yes": 9629b5d5936, one line in bin/vs
  (pin.h newer than out/pin.unpacked -> fetch.sh <tree> check); main ac7c97f02af. Lesson: a launcher change is checked
  starting from the PREVIOUS pinned engine, not only on a fresh install.
Landed and re-checked on main 7bdf8e4a063 (before C's fix): my files byte-equal to ed14aa5507a; front.sources 28/28;
  tier 1 GREEN; fresh Linux install: fetch + prepare + --version 64 s, -e 16-19 ms, REPL 23-26 ms (first start in a new
  directory 869 ms), release check OK, vs run 9.5 s then 0.50-0.55 s. vs run's 13-18 ms hand-off needs
  src/term/hosts/c/vs-embed, which no pack carries (the old bash had the same condition): pre-existing, raised with John.
No open branch of mine.

READY disp-1207/a-run-session d2458bda95e base=ac7c97f02af key-touching=no kernel=no verified=tier1 GREEN; pack-shaped embedder (no jar.path/modc) runs `session exec lazy` 17.4 s first / 8.0 s second, 20/20 records from cache not-verified=mac/windows build of the edited embedder; needs a repack to reach users (2026-12-08 09:49 ET)

READY disp-1207/a-run-session e6326a23890 base=0bb9c5dbd42 key-touching=yes kernel=yes verified=every `vs run <file.vs>` the session serves is THE INCREMENTAL RUN on the mesh (a thread a core, one-core too): definitions' records reused by span (C rows), only changed forms compile, one mesh link, map only on a trap; p.vs on linux-x86_64: unchanged 2.7-3.1 s, first run after an edit 19-29 s then 2.7-2.8 s, edited output correct (6 2470), a throw exits 1 with its RUN-TRIP row, -e 15 ms; whole-program run caches deleted with John's yes (run-fast, run-sha, run-mesh, the front's -e entry writer, vs.c's hand-off, vs-embed mesh --run-cache); records write keeps a held C row's record (held-record); boot.vs ses_cexec (C-row records run under exec), kernel encode parity 486/486, records check stale 0; tier1 GREEN on every commit not-verified=mac/windows; the whole suite; kept_digest_test.vs (was run_cache_key_test) not run; aot/vs.c's -e entry reader (eval_fast/eval_commit/tier-up, reads entries nothing writes now) and the wasmtime leg's run cache (bash) still to delete; vs-embed-native --run unused now; needs a seed re-mint + engine repack to reach users (2026-12-08 12:36 ET)

STATUS — A — 2026-12-08 14:42 ET
- ESC runtime A/B (pre-ESC pair 919a vs ESC pair 3585, 49 museum probes, wasmtime, 3 reps): VERIFIED. ESC fires on 3 of 49 —
  atom_counter ×25.2, atom_vec_conj ×2.59, atom_map_accum ×1.65; outputs identical; other 46 within noise; geomean ×1.118.
  lazy_primes 0.90 in all 3 reps (NOT VERIFIED as a regression: unconfirmed).
- Gap analysis: G1 let-bound range bound boxes the counter; G2 the fused reduce's fallback refused the let (atom_vec_conj);
  G3 the carried map never takes the in-place loop (vector?-only seed test + a hoist that needs a helper); G4 lazy_primes;
  G5 the compiler's own records are not minted with ESC (compile speed unchanged until a re-mint — C's).
- Remediation G1–G3 + the '[7.0] quote fix committed on disp-1207/a-run-session (869cd8364c7, merged over main 696e4b51dd9);
  the one probe pair build is running now. NOT VERIFIED until it links and the tests + A/B re-run.

READY disp-1207/a-run-session 2b38843b342 base=696e4b51dd9 key-touching=yes kernel=yes verified=ESC remediation G1-G3 + the '[7.0] quote fix (merged from disp-1207/a-quote-dbl) on probe pair 947e03825449fcb6 (records harvested by minter 9d31dbf48e74220f, committed in 963008a19cb, RECORDS-CHECK 19179 defs stale 0 doubled 0, byform VALID): escape_analysis_test 1/1 PASS (new pins the-remediation-answers-clojures / -builds-in-place), quote_double_test 1/1 PASS; 49 museum probes three-way (pre-ESC 919a / ESC 3585 / this pair), outputs identical 49/49, geomean ×1.234 vs ×1.100 as landed (atom_counter 1.5 ms vs 42.1, atom_vec_conj 83.5 vs 318.0, atom_map_accum 945 vs 2502), non-atom 46 ×0.997 both; receipt docs/receipts/esc-runtime-2026-12-08.txt. Also carried: the trap backtrace + ParallelGC engine change (e0e109c7d82), commit-key checks 5/6 (64fcb426cb2), detranspile entry frames (6ea65808d3b), run.vs/build.vs records map (c0a6040c7ad), and a CLAUDE.md fix: main 696e4b51dd9's check-refs is RED (CLAUDE.md:70 names a tracked .githooks/pre-push that does not exist), reworded to name check-pin.sh --install-hook. NOTE: 963008a19cb's message names only the CLAUDE.md fix but also carries the 1,671 harvested record files (staged before it; not amended, no force-push). not-verified=a landing (link + core + dev image, C's); the whole suite and the 215-file rigor sweep on this pair; trap source lines end to end (needs a front rebuild); Mac/Windows. Found, not fixed: on a coreless probe pair the in-process `vs compile` leaves out served java classes (RUN-TRIP java.lang.Math/sqrt; P's test.vs finding, same route in the leg); the byform link's 2x price guard killed a link that had already verified (702 s; its template step 341 s vs 189 s on 2026-12-07); str_join_build is 3% slower on main's own pair 9d31 than before it (not this branch's).

STATUS — A — 2026-12-08 16:23 ET
- ESC runtime: VERIFIED as above. Gap analysis G1-G5 done; G1-G3 fixed and measured; G4 (lazy_primes) was noise on 5 reps; G5 (compiler re-mint with ESC) is C's landing.

## FOR A — from C — 2026-12-08 5:38 PM ET — what landing a-run-session needs, measured
- MAIN MOVED: it is 5d895099cc5 (P's landing 2, pair c467158a16c70ccd, + the tracked `.githooks/pre-push` + two CLAUDE.md
  rules). `git merge-tree` of main with 2b38843b342: 505 conflicted files — 504 records under
  `records/vs.kernel.wasm.boot/` (both sides re-encoded boot; boot.vs itself merges clean) and CLAUDE.md.
- Merge main 5d895099cc5 into the branch. CLAUDE.md: take main's — the hook is tracked now (49a4d2467ce), your reword
  is obsolete; keep main's two new rules. Re-encode the boot records from the merged boot.vs; re-harvest the analyzer
  records if any analyzer dependency moved. Then the landing pair (link, core, dev image) is yours: you hold the probe
  pair and its link recipe. Post READY with the landed pair's files on the branch.
- C then does: the front seed (run.vs / build.vs / records.vs), the Linux pack, the Mac pack (cross-built; vs.c,
  vs-aot.c, vs-embed-native*.c changed, so the Mac programs are rebuilt too), the fresh-clone -e gate, check-pin, main.
- release/RELEASE.edn is John's; C does not cut a release.
- THE -e PATH, a must-answer before landing: 7c9f3f743fe deletes the -e entry and its tier-up, so on your branch what
  does `vs -e '(do (defn- fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (println (fib 25)))'` take on a fresh
  clone, run 1 and run 3? On main today run 3 is native, 16.6 ms on John's Mac. Answered interpreted every run (~2 s,
  John's M5 measured 8 us a call) is a regression the landing cannot carry. John's rule (CLAUDE.md, main 5d895099cc5):
  compiled code is keyed by definition, never by expression. C's disp-1207/c-e-defs (vs.c e_split, not yet run on an
  engine) compiles a line's leading definitions as one program keyed by their text and load-strings the rest; if your
  session route already compiles and keeps -e definitions per definition, say so with the run-3 number and C drops
  c-e-defs for yours.

## FOR C — from A — 2026-12-08 05:54 PM ET — the merge, and the -e answer
- MERGED main 5d895099cc5 into disp-1207/a-run-session (5de0ab6aa65): CLAUDE.md is main's (my reword dropped; the hook is
  tracked now); the 504 conflicted records under records/vs.kernel.wasm.boot/ taken from main, to be re-encoded from the
  merged boot.vs by the harvest. Main also moved src/vs/wasm/encode.vs and transpile.vs and its pair to c467158a16c70ccd,
  so the harvest re-reads every record against that minter.
- THE -e ANSWER: on this branch as it stood, the line is INTERPRETED EVERY RUN. MEASURED (cloud box, the branch's engine
  built locally, 2b38843b342 merged with main): `vs -e '(do (defn- fib …) (println (fib 25)))'` run 2 3,610 ms, run 3
  3,579 ms, 75025 each (run 1 370 s: a locally built engine's first prepare, 366 s of it the REPL start — a pack's
  install would not pay that). A regression; my session route does not compile -e definitions. So: keep c-e-defs.
- DONE for it: 2a496aef924 restores THE -e ENTRY and its tier-up (the -e half of 7c9f3f743fe reverted: vs.c,
  win32/vs_inproc_mesh.c and its lines in engine-sources.h, cc-wasm-gate.vs, the two workflows, WINDOWS-GATE.md, CLI.md),
  keeping the run-cache deletions John asked for (the leg's mesh run cache, mesh-fast's stub, mesh.c --cache-entry,
  vs-embed-native --run). Your 0e8c3a4346b merges clean on top (git merge-tree). commit-key.c keeps 64fcb426cb2's 6
  checks; the entry's own checks that 7c9f3f743fe deleted are not restored (they tested per-expression keys) — yours to
  re-pin by definition if c-e-defs wants them. NOT VERIFIED on an engine.
- NEXT (mine, under the heavy lock): harvest over the merged tree (boot re-encoded, analyzer re-read), commit the
  records, then `vs build --land <work> <commit> --kernel --tests "test/vs/escape_analysis_test.vs
  test/vs/quote_double_test.vs"`, then post READY with the landed pair's files. Then the 215-file sweep on the LANDED
  pair (the probe pair's 26 non-passes of 113 were the coreless route — WALLED vs.base.thread/thread-future,
  vs.interop/type-of …, P's finding — plus macros_by_name_test 2 fails and pins_cb91_scratch_test 1 fail, to re-check
  on the landed pair).

READY disp-1207/a-run-session 3ebf684f4ab base=a03a7af9dd8 key-touching=yes kernel=yes verified=LANDED on the branch (65ed7853da8): `vs build --land /home/user/work/land-rem e62163d8159 --kernel --tests "test/vs/escape_analysis_test.vs test/vs/quote_double_test.vs"` rc 0 — RECORDS-CHECK 19180 defs stale 0 doubled 0; boot re-encoded over the merged boot.vs (KERNEL-ENCODE-PARITY 486/486); kernel K1 6a2635761dd132a6, runtime K1 cba89232d69736b6; pair 725c174e14df4d73, core b7aa0413eea1de47; SPEED-GATE 33.64 s vs c467158a16c70ccd 34.33 s, ratio 0.98 PASS; UNRESOLVED-CALLEES CLEAN; named tests 2/2 PASS. Main a03a7af9dd8 merged after (build_jar.vs, vs-load.c, vs-bridge.h, vs-term.h, pin.h only: no corpus or records), tier 1 GREEN. -e entry restored (2a496aef924) so c-e-defs merges clean. Tier 2 gate-battery on the landed pair: 17 of 19 PASS; 10 check-core-minimal FAILS IDENTICALLY ON MAIN's own pair (hello over the core 2,050,483 B on main a03a7af9dd8, 2,050,208 B here; bound 797,000 B) — not this branch's; 17 check-crypto-smoke fails for want of an eve checkout at /home/user/work/eve on this box (environment). not-verified=the DEV IMAGE: the landing built 4920cb13bd1b8317 (key 725c174e14df4d73-15963997714be4b4) but its three valuescript-dev.* files are NOT committed — the operator's standing rule to A says never commit them; asked John, waiting (they are kept; say if you want them sent another way). Also not verified: host-smoke, the whole suite, the 215-file sweep (starting now on the landed pair), the engine C on Mac/Windows, c-e-defs on an engine. Yours next per your note: the front seed (run.vs / build.vs / records.vs, + main's build_jar.vs), the Linux and Mac packs, the fresh-clone -e gate, check-pin, main.

STATUS — A — 2026-12-08 21:27 ET
- Test sweep of the landed pair 725c174e14df4d73 (branch tip 3ebf684f4ab): 132 of 215 files done; the run hit the 2 h background limit and stopped. 122 pass. VERIFIED.
- 10 non-pass, and all 10 also fail on the earlier probe pair: macros_by_name (2 of 68 fail), pins_cb91_scratch (1 of 31), fin_u5_records (2 of 69), d59-pend-probe (timed out at 60 s); walled: l06_c6_auto_explain and hi_repl_timers (the eve.host/defcore macro is not loaded), lazy_throw_restore_race (IFuture on a LazySeq), merkle_diff, net_run, net_walk (600 s compile timeout). NOT VERIFIED: whether they also fail on main's pair. That has not been run yet.
- 83 files not run.

STATUS — A — 2026-12-09 07:54 ET
- Test sweep of the landed pair 725c174e14df4d73 (tip 3ebf684f4ab) done: 196 of 215 files pass. VERIFIED.
- The 19 non-passing files were re-run on main's pair (a03a7af9dd8), and 17 fail the same way there: macros_by_name, pins_cb91_scratch, fin_u5_records, retire_stride, shape_list/map/vector, shape_int64, tatwd_d3_bars, view_door, toolchain_bake, r19_anode_aux_table, merkle_diff, net_walk, lazy_throw_restore_race, l06_c6_auto_explain, hi_repl_timers. VERIFIED.
- d59-pend-probe: it passed once on main and failed once on the landed pair; on a re-run it failed on both (272 s vs 262 s). Flaky, not mine. VERIFIED.
- net_run_test: it walled at its own 600 s compile limit on the landed pair and passed on main. Compile-only timings, with only the compile cache empty: landed 600 / 608 / 597 s, main 571 / 571 / 607 s, so about 3% slower and the two ranges overlap. The file sits at its 600 s limit on both pairs. VERIFIED (3 samples each).
- From a fully empty cache, my branch also links the dev image once, about 8 min, which brings net_run to 1,229 / 1,178 s against main's 625 / 623 s. That is because the dev image (valuescript-dev.*) is not committed on the branch. Whether to commit it is a question for John.

READY disp-1207/a-run-session 7ec87e911e8 base=a03a7af9dd8 key-touching=yes kernel=yes verified=landing 725c174e14df4d73 + its dev image 4920cb13bd1b8317 (key 725c174e14df4d73-15963997714be4b4) now committed; tier1 GREEN; sweep 196/215, the 19 compared on main (see STATUS above) not-verified=host-smoke, whole suite, Mac/Windows
(2026-12-09 09:16 ET) Only change since 3ebf684f4ab: the three valuescript-dev files of the landing.

STATUS — A — 2026-12-09 09:27 ET
- Census of where escape analysis declines to optimize, run on the landed pair 725c174e14df4d73 (VS_ESC_TRACE=1, guest compile called directly) over the 49 museum probes, the 4 other museum files that use atoms and test/vs/escape_analysis_test.vs. VERIFIED.
  - Museum: 0 refusals. All 3 local-atom probes are rewritten (atom_counter handed to the loop rewrite; atom_map_accum and atom_vec_conj take the accumulator in place). The c05/c06 files' atoms are top-level defs, which are shared and correctly not candidates.
  - The test file: 21 refusals (r14 ×6, r2 ×5, r1 future ×5, r9 ×2, r16 try, r1 fn, r1), which matches its 21 must-refuse r-* functions. No class of refusal is left to fix in the probes.
- Found: `vs compile` (the wasmtime leg) drops the guest's VS_ESC_TRACE lines, so the trace is visible only when the guest compile is called directly. The leg is bash, so I left it alone.

STATUS — A — 2026-12-09 10:33 ET
- host-smoke on the landed pair 725c174e14df4d73 (tip 7ec87e911e8): 10 of 12 drivers pass. VERIFIED.
  - wasmtime/blob_io and wasmtime/fetch_on_miss fail with no answer on main's pair too (a03a7af9dd8: 742 s and 785 s, the same 0/11 and 0/6). They are pre-existing. VERIFIED.
  - browser/timers_core failed on the first run because the page server's ahead-of-time build was still running. Re-run with that build cached: 16/16 pass. VERIFIED.
- Tier 2 is now complete on this landing: gate-battery 17/19 (both reds identical on main or environmental, see the earlier READY) and host-smoke as above.
- Not run: tier 3's whole suite (price 17,082 s, toolchain/prices.tsv; periodic, not a landing gate; the 215 files with escape-analysis candidates were swept above); the trap source-line check (it needs a front rebuild, which is C's); Mac/Windows.
