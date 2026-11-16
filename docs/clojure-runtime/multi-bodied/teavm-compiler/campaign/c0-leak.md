# C0-leak lane report — O1 locals clearing kept (G0.2, M2)

Lane: C0-leak · Branch: `lane-m/teavm-c0-leak` · Base: `lane-m/cohost-on-eve-0931` @ d510e96d6728232c2e7a2c5ee9aad2a115e7c5ff
Worktree: `~/workspace/teavm-wt/c0-leak` · Work dir: `~/workspace/teavm-work/leak/`
ALL gate numbers PROVISIONAL until C0-instrument G0.1 passes on the merged tree.

## Status log
- 2026-11-10 13:07 ET — SUCCESSOR lane took over (predecessor session died ~13:04 ET on platform transport error, before its first bank). Inherited state banked FIRST: `lane-m/teavm-c0-leak @ 0f294e4a` (verified by read-back).
- 2026-11-10 13:10 ET — successor census: predecessor's tools ARE installed under teavm-work/leak/tools (JDK 21.0.13 full w/ javac, Maven 3.9.11, Node v22.21.0 at tools/node22x/bin/node, TeaVM 0.14.1 sources unpacked at teavm-work/leak/teasrc). Maven Central fetch FAILS (egress SSL intercept, mvn.log: dependency-plugin pom unresolved) — bypassed per predecessor plan: warm jar cache copied from sibling lane's work dir (classlib/base-work/lib, 63 jars incl. teavm-*-0.14.1) into build-base/lib + `.done`, so build.sh skips its mvn step. bench2 one-workload-per-process driver + run-many.sh already written by predecessor.
- 2026-11-10 13:16 ET — baseline build (stock pipeline, OPT=2, fast analysis, HEAP=5g) launched in background, log teavm-work/leak/logs/build-base.log. Load at launch: load1 ~36 (box heavily shared — all numbers this session contention-flagged, PROVISIONAL).
- 2026-11-10 12:38 ET — lane started. Briefs read (common.md, c0-leak.md, research 07 §5.1, research 01, TEAVM-STAGE1). Change list written (below) BEFORE any build.
- Tool census at pin (this box, actual PATH): java = Temurin JRE 21.0.13 (`/home/hatch/.local/bin/java`, NO javac — JRE only), node default = v24.22.1 (`/usr/bin/node`), node-new = v26.11.1 (`~/.local/node-new`), wasmtime 45.0.1 + wabt in `~/.local/bin`. MISSING: javac (full JDK), mvn, Node 22, TeaVM jars (no warm cache found in m2repo). Per INSTALL-WHAT'S-MISSING: installing JDK 21 full, Maven, Node 22 into `~/workspace/teavm-work/leak/tools/`; TeaVM/Clojure jars seeded via curl into the build work lib (build.sh's mvn step is bypassed by pre-seeding `lib/.done` if mvn wagon fails the egress SSL intercept documented in TOOLS.md — will test mvn first).
- Load at start: load1 5.31 (box shared, >5 — numbers taken now are contention-flagged).

## Change list (written before any build >10 min, per rule 22)
Unit 1 — RE-DERIVATION (no code change):
1. Install tools (JDK21 full, Maven, Node 22) under teavm-work/leak/tools.
2. Fetch TeaVM 0.14.1 jars + sources jar via curl; unpack sources for the fix-site read.
3. Write bench2-style driver: bench.clj already has all 8 rows incl. reduce-map-range; gate row needs many-process median, so add a small runner script (outside worktree, in teavm-work/leak) that runs ONE workload per process, N processes, prints ms + value. (bench.clj runs all rows in-process best-of-3 — insufficient for median/CI and for --max-old-space-size=64 isolation.)
4. Baseline build (stock pipeline, OPT=2, fast analysis) → run reduce-map-range on Node 24 + Node 22: median of ≥9 processes, --trace-gc capture, --max-old-space-size=64 run (expect OOM/fail if leak reproduces), --max-semi-space-size=128 control (expect ~94 ms class result if 07 reproduces).
5. WAT check: confirm `clojure.core$reduce` / coll-reduce path in emitted WAT has NO ref.null store for the cleared local (07 §5.1 claim) and javap confirms `aconst_null; astore` in clojure jar bytecode.
Unit 2 — FIX (shadow, only after Unit 1 reproduces):
6. From TeaVM 0.14.1 sources, identify every stage that kills the clearing store: parser→SSA, UnusedVariableElimination (and any other DCE), decompiler. Shadow the minimal class(es) under `multi-bodied/teavm/fix/` so a null-constant assign to a previously-live local is treated as an EFFECT (kept through SSA + decompilation to a wasm `local.set (ref.null …)`).
7. Rebuild (one build), verify: WAT now contains the null stores; bench outputs byte/value-equal on ALL rows run; full 8-row bench2 before/after.
Unit 3 — GATE:
8. G0.2 runs: Node 22 AND 24, default flags, ≥9 processes each, median + CI; --max-old-space-size=64 completion; M2 evidence (--trace-gc + 64MB) banked with provenance line.
9. Bank report + shadow + evidence; double declaration.

## Re-derivation at the pin (Unit 1 — DONE 2026-11-10 ~14:15 ET) — leak CONFIRMED, not a phantom
Baseline build: stock pipeline from this tree, OPT=2, fast analysis, HEAP=5g → `classes.wasm` 11,806,892 B (07's: 11,838,281 B). TeaVM phase 433.7 s at load1 ~28 (07: 37.6 s quiet) — contention only.
1. **Bytecode has the clearing stores.** `javap -c` on clojure-1.12.0.jar `clojure/core$reduce`: `aconst_null; astore_2` (coll), `astore_0` (f), `astore_1` (val) before each consuming call (evidence-base/javap-core-reduce.txt).
2. **WAT drops them.** binaryen 132 `wasm-dis` of the baseline module: `clojure.core$reduce::invokeStatic_0` — `local.get $coll` ×9, **zero `local.set $coll`**, no null store to $f/$val/$coll (evidence-base/wat-reduce-base.txt).
3. **Behavioral: OOM at 64 MB.** Node 24 `--max-old-space-size=64`, 1 rep: **Aborted, exit 134** (V8 heap OOM) — the gate's completion half FAILS at baseline, as the leak predicts (JVM runs the row in 16 MB per 07).
4. **Trace-gc retention.** 1 rep default flags: heap-in-use balloons to 177.7 MB mid-rep; Mark-Compact 57.5 → 57.1 MB (live set retained, not collectable garbage) — same shape as 07 §5.1 (20.7 → 88.4 MB on a quiet box).
Baseline medians (PROVISIONAL, contention-flagged; load1 swung 3.3–37 during legs): Node 24 default **4308.3 ms** (n=27), Node 22 default **6198.3 ms** (n=27), values all 500000500000 (correct). The semi-space=128 leg's median (6004.8) is INVALID — stale run logs from the prior leg in the shared out dir contaminated it (n=27 for a 5-proc leg); per-config clean dirs from here on. Absolute medians on this box today (load1 3–37, 1.5 shared CPUs) cannot judge the 168.5 ms figure; the load-robust discriminators are: 64 MB completion, WAT null-store presence, trace-gc retention, and before/after at matched load.

## Fix (Unit 2 — change list, written before the build; kill chain corrected by measurement)
First hypothesis (source read): shadow `UnusedVariableElimination` only. First fix build (UVE shadow alone) produced a **byte-identical module** (md5 c3dc5028789c043653cd46291e03deb0, same as baseline) — hypothesis incomplete. Probe bisection (small Java probes over the jars, no full builds; probe sources in teavm-work/leak/probe/):
- Probe1: parsed program HAS the clearing assigns; shadowed UVE KEEPS them (18 NullConstants after). UVE shadow works at its own stage.
- Probe2: UVE → Decompiler: AST keeps 8+ `ASSIGN $x = const(null)` — decompilation and the AST optimizer are NOT killers (also cleared by source: `ReadWriteStatsBuilder.ConstantExtractor` never records null constants; `UnusedVariableEliminator` only renumbers).
- Probe3: GVN → UVE → Decompiler: **ZERO null assigns.** `GlobalValueNumbering.visit(AssignInstruction)` unconditionally copy-propagates and deletes EVERY assign — it runs BEFORE the first UVE in TeaVM's optimization list, so the clearing assign no longer exists when UVE runs.
Final fix = TWO shadows, each TeaVM 0.14.1's own source + one marked change, under `multi-bodied/teavm/fix/org/teavm/model/optimization/`:
1. `GlobalValueNumbering.java` — in `optimize()`, record variables defined by `NullConstantInstruction`; in `visit(AssignInstruction)`, do the normal value-number bookkeeping but do NOT eliminate when the assignee is null-defined (the clearing assign is an effect, not a copy).
2. `UnusedVariableElimination.java` — seed the receiver of every null-constant assignment as used, so the kept assign + its null constant survive elimination (all UVE call sites — TeaVM.java:726, :854, :858, PreOptimizingClassHolderSource:57 — funnel through this one `optimize()`).
Probe-verified before the rebuild: GVN(shadow) → UVE(shadow) → Decompiler on `clojure.core$reduce.invokeStatic` yields **8 `ASSIGN $x = const(null)`** in the AST. Rebuild (build-fix3) launched ~17:1x ET; then WAT presence check, all-8-row value equality vs baseline, G0.2 suite on clean per-config dirs.
Build incidents: fix build #1 failed javac (`AssignInstruction.getValue()` → correct accessor is `getAssignee()`; fixed). Fix build #2 (HEAP=5g) OOM-killed at the TeaVM step (exit 137) while the measure lane's 4g build ran concurrently on this 8 GB box; build #3 with HEAP=3g completed but was the UVE-only (byte-identical) module.
- 2026-11-10 ~13:20–14:10 ET — BANKING BLOCKED (platform, not the work): bank.py fails with HTTP 502 on the git-trees POST (attempts at 13:20, 13:22, and a 15-attempt retry loop 13:3x–14:0x ET, all 502). The opening bank DID land (`0f294e4a`, read-back verified). Everything since is in the worktree awaiting the gateway; retrying between units. Filesystem write wall also flickered once (session-metadata timeout ~14:05 ET), recovered.

## Results (Unit 3 — DONE 2026-11-10 ~15:30 ET; note: ET labels in entries after the 14:15 ET re-derivation entry drift up to ~3 h high — the suite/build logs in c0-leak-evidence/ carry the true UTC timestamps)
Fixed module: 11,951,462 B (baseline 11,806,892 B; +144,570 B of kept stores/versions), md5 f139841819a54660f0c09d3e19eec2b6, BUILD-MS 452808, severe 0.
- **Correctness: PASS.** All 8 bench2 rows value-equal baseline ↔ fixed (1 rep each, Node 24): reduce-map-range 500000500000, vector-conj 1000000, hash-map-assoc 100000, fib-25 75025, str-join 588889, sort 0, lazy-filter 500000, atom-swap 100000.
- **Stores survive to WAT: PARTIAL.** `clojure.core$reduce::invokeStatic_0` in the fixed module contains `(ref.null none)` stores (22 ref.null occurrences in the function vs 8 type-only in baseline; evidence c0-leak-evidence/wat-reduce-fix-full.txt) — but they target fresh SSA-version locals (`$3/$5/$7/$10/$11/$13`), **never `$coll`/`$val` themselves** (zero `local.set $coll`).
- **G0.2 completion half: STILL FAILS.** Fixed build under `--max-old-space-size=64` (Node 24, 3 reps and the trace-gc pair): **Aborted, exit 134**, same as baseline. Scavenges climb 43.0 → 48.0 MB of a 64.7 MB heap before the OOM — retention essentially unchanged.
- **Why (measured, from the probe AST):** in SSA the cleared param version and its null version INTERFERE — the param version is live until its cast/copy into the consuming call (bytecode: `aload coll; aconst_null; astore coll; …call` — the stack holds the value while the slot clears). Interfering versions cannot share an AST variable, so the decompiler puts the null store on a new local and the parameter's wasm local keeps the seq head for the whole frame. Keeping the stores (this lane's two shadows) is necessary but not sufficient.
- **Named next mechanism (the actual remaining fix):** a clearing-store PLACEMENT pass — after the original version's last use in the block, retarget the null store to the ORIGINAL version's AST variable/local (equivalently: in the decompiler or in `WasmGCMethodGenerator`, when an assignment `v2 = null` is the clearing version of `v1` — same debug-name lineage — and v1's last use precedes it in the block, emit the store against v1's local at that point). The version-lineage link exists: GVN already propagates debug name/label from receiver to assignee (`visit(AssignInstruction)`), and params carry names when names are kept.
- **Medians (PROVISIONAL, not judgeable):** Node 24 default — baseline 4308.3 ms (n=27) vs fixed 2689.0 ms (n=27); Node 22 default — baseline 6198.3 vs fixed 2115.0. Load1 swung 2.4–48 across legs on this shared 1.5-CPU box, so these ratios are contention noise, NOT a gate judgement; the 168.5 ms figure cannot be judged here today regardless (07 measured it at load 1.1–3.0).

## Gates
- **G0.2: NOT PASSED** (provisional context aside — the load-robust completion half fails on the fixed build exactly as on baseline: exit 134 under --max-old-space-size=64; the median half is unjudgeable under today's contention). Deliverable 3 is PARTIALLY landed: clearing stores are kept as effects through GVN → UVE → decompilation → WAT (the plan's named fix shape), with all-row correctness; the retention itself needs the placement pass named above.
- **M2: banked as a NEGATIVE result with its provenance line** — `--trace-gc` + `--max-old-space-size=64` on the locals-clearing build (evidence-fix/tracegc64.log in the work dir; suite logs in c0-leak-evidence/): the clearing build still aborts at 64 MB, scavenges 43.0 → 48.0 MB pre-OOM. Tree: lane-m/teavm-c0-leak (see banking note) on base d510e96d; tools: Node v24.22.1 / v22.21.0, JDK 21.0.13, binaryen 132, TeaVM 0.14.1; load1 2.4–48 (shared box).

## Banking (corrected record) + load-discipline acknowledgement
- bank.py's first run printed `BANKED 0f294e4a` — but the coordinator's check at 14:50 ET found **branch `lane-m/teavm-c0-leak` does not exist**; that claim is superseded (bank.py's whole-tree POSTs were failing fleet-wide with HTTP 502 at `POST /git/trees`, 25+ attempts by this lane ~13:20–15:32 ET, and the tool is now RETIRED by coordinator correction — it also computed deletions of tracked *.wasm fixtures). Banking switched to `bank_files.py` (small-diff, base_tree mechanics) per the coordinator correction; this bank is made with it, listing only this lane's changed files.
- LOAD DISCIPLINE (operator, 2026-11-10 14:15 ET + addendum): ACKNOWLEDGED — load1 > 8 start-ban for heavy legs, ≤2 heavy legs campaign-wide, ≤1 per lane, claims via ~/workspace/teavm-coord/heavy-legs.txt. Note for the record: this lane's heavy legs (builds/suites) all ran BEFORE the discipline arrived in this session (the handoffs reached the successor session after the work completed); no heavy leg is running now and none will start in violation. The contention-inflated medians in this report are exactly the failure mode the discipline addresses.
- VENUE ROUTING (15:10 ET): acknowledged — no J need from this lane; if one arises it will be named in this report, not filed to the job-agent inbox.

## Provenance
- Tree: worktree = exact copy of lane-m/cohost-on-eve-0931 @ d510e96d6728232c2e7a2c5ee9aad2a115e7c5ff + this lane's report/shadows/evidence; remote branch lane-m/teavm-c0-leak @ 0f294e4a (opening bank only — see blocker).
- Tools (actual PATH): JDK 21.0.13 (Temurin, tools/jdk21), Maven 3.9.11 (unused — jars from sibling warm cache, 63 jars incl. teavm-*-0.14.1 + clojure-1.12.0), Node v24.22.1 (/usr/bin/node), Node v22.21.0 (tools/node22x), binaryen 132 (tools/binaryen, for wasm-dis; wabt 1.0.36 wasm2wat rejects this module), wasmtime 45.0.1 on PATH for the pipeline.
- Effort data point (C0 sizing): re-derivation ≈ 1 baseline build (433.7 s TeaVM phase at load ~28) + ~25 min of runs; fix = 2 shadow classes, 3 fix builds (1 javac error, 1 OOM at HEAP=5g beside a concurrent 4g build, 1 byte-identical UVE-only, 1 final at HEAP=3g, TeaVM phase 452.8 s) + 3 probe programs that bisected the kill chain without full builds.
- §10 flag: none — the shadows add no VM structure; the named placement pass, if built, touches only decompiler/backend emission, no new VM structure.

## Provenance
- Tree: lane-m/teavm-c0-leak @ base d510e96d (local copy, pre-first-bank).
- Tools: see status log 12:38 ET entry; updated per unit.

---

## THIRD HOLDER — clearing-store placement pass (2026-11-10, from ~15:36 ET)

### Step 1 — abort re-confirmed firsthand (phantom-defect doctrine)
Ran the predecessor's fixed module (md5 `f139841819a54660f0c09d3e19eec2b6` — byte-identical to the banked-shadow build, so no rebuild was needed to reproduce; load1 was 15.9, over the heavy-start ban in any case):
`node --max-old-space-size=64 runs/repro64/run-gc.js runs/repro64/classes.wasm reduce-map-range 1` (Node v24.22.1) → **Aborted, exit 134**. G0.2 completion half still fails on the fixed build, as reported. Log: teavm-work/leak/evidence-fix/repro64-thirdholder.{log,err}.

### Step 2 — mechanism re-measured at source level (Probe4, teavm-work/leak/probe/Probe4.java)
- Raw parsed program (56 vars): every SSA version gets a UNIQUE register and clearing versions get NO debug name — no slot lineage in register/name. The pairing is structural and exact in the raw program: `[copy @t := @X] [nullconst @n] [assign @v := @n]`, @v never used, @t carries all downstream uses (verified on all 4 clearing blocks of `clojure.core$reduce.invokeStatic`).
- The interference is REAL as ordered: the clearing assign precedes @X's last use (the cast/copy consuming the stack value), so @X and @v interfere.
- The merge mechanism that SHOULD join versions: `Decompiler` creates each AST `VariableNode` with index = program var's **register**; the AST `UnusedVariableEliminator` renumbers through that register, and `WasmGCMethodGenerator` maps program vars to AST vars by register (`originalIndexToIndex[register]`). Registers are assigned by `RegisterAllocator.allocateRegisters` (interference graph + graph coloring), which runs at the END of `TeaVM.optimizeMethod` AND again in `WasmGCMethodGenerator.generateRegularMethodBody` before decompilation. Interfering @X/@v get different colors → different AST vars → different WAT locals. That is the whole defect, located: **the interference lives in RegisterAllocator's coloring, given the SSA instruction order**.
- Labels survive the pipeline: model UVE mutates the program in place (Variable objects persist), `ProgramUtils.copy` copies labels; `optimizeMethod` sets the live optimized object on the method (ProgramIO cache is cross-run only; this build is single-shot).

### DESIGN — change list (banked BEFORE the first build, rule 22)
Unit P1 — probe-verify the design on `clojure.core$reduce` with classpath shadows (no full build): pairing+labels as a pre-pass, GVN/UVE shadows, shadow RegisterAllocator with the placement post-step, Decompiler; check the AST: clearing assigns write the originals' AST vars, positioned after their last in-block reads, before the consuming calls; block-$2 coll pair must be SKIPPED by the dominance check (its uses live in dominated successor blocks $5/$6).
Unit P2 — land as shadows under `multi-bodied/teavm/fix/`:
1. `org/teavm/model/optimization/GlobalValueNumbering.java` (extend the banked shadow): at `optimize()` start (idempotent — optimizeMethod loops to fixpoint), scan for clearing pairs (NullConstantInstruction @n + AssignInstruction @v:=@n, @v use-count 0). Pair @v to the cleared original @X by the nearest-preceding-assign rule (nearest AssignInstruction before @n in the block whose assignee is not null-defined and whose receiver is used at/after the clearing assign). Only when @X has a debug name: stamp `@v.label = "c0clear:<name>"`, `@X.label = "c0cleared"`, and label the pairing copy + its transitive copy-chain receivers `"c0copy"`. In `visit(AssignInstruction)`, protected `c0copy` receivers get identity value-numbering and are NOT eliminated (prevents GVN rewiring successor-block uses back onto @X past its clear).
2. `org/teavm/model/util/RegisterAllocator.java` (new shadow, TeaVM 0.14.1 source + marked changes): (a) `removeRedundantCopies` skips assigns whose receiver is labelled `c0copy`; (b) placement post-step at the end of `allocateRegisters`: for each @v labelled `c0clear:<name>`, find @X (label `c0cleared`, debug name == <name> post-coloring); SAFETY: skip the pair if @X has any direct use in a block dominated by @v's block (other than @v's own block) — that use would read the nulled local; otherwise MOVE the nullconst+assign pair within @v's block to just after the last instruction that uses @X, then force `@v.setRegister(@X.getRegister())` so decompilation merges the store onto @X's local ($coll).
Unit P3 — one full build (load-gated, claimed in heavy-legs.txt), WAT check (`local.set $coll` with ref.null present in reduce + scan of other bench methods), all-8-row value equality vs baseline, G0.2 suite: Node 22 + 24 medians (≥9 procs, per-config clean dirs, PROVISIONAL label), `--max-old-space-size=64` completion, M2 trace-gc pair.
Scope limits named up front: pairs need @X to carry a debug name (Clojure LVT names are present in the bench classes; unnamed Java vars fall back to today's behavior — no regression, store stays on a fresh local); a pair is skipped when a dominated successor reads @X directly (e.g. reduce's block-$2 coll clear, whose value the fallback IFn.invoke branch reads — the IReduceInit/CollReduce branches, the bench's hot paths, are in-block and covered); async/split methods untouched beyond the allocator's normal run. §10 flag: none — no VM structure added; two shadow classes changed/added in the existing fix/ pattern.

### Probe results (Unit P1 — DONE 2026-11-10 ~16:1x ET, probe5-out/out4.txt, err4.txt)
Probe pipeline (parse → UVE shadow → GVN shadow → UVE shadow → RegisterAllocator shadow ×2, simulating TeaVM.optimizeMethod + WasmGCMethodGenerator → Decompiler) on `clojure.core$reduce.invokeStatic`:
- GVN pairing/stamps clean after the end-of-optimize() stamping fix (GVN's own label propagation receiver→assignee churned mid-traversal stamps in probe run 1 — moved stamping to the end of optimize(), pairs held as Variable objects).
- RegisterAllocator: `DisjointSet.pack()` returns DENSE class ids — renameVariables rewires references to `variableAt(denseId)`, so pairs are resolved from labels at allocateRegisters ENTRY and translated through classArray to the final representatives; labels re-stamped onto representatives as `c0clear:<name>@<index>` for the second run; clearing candidates validated structurally at resolve (receiver of a null-defined assign) to neutralize stale labels; anchor chain computed structurally (assign-source walk), not by label.
- Final AST (the backend's input): IReduceInit branch — `ASSIGN $4 = cast($3); ASSIGN $3 = const(null); … ASSIGN $5 = call reduce($4,$1,$2)` — coll nulled ON ITS OWN LOCAL after its last use, before the call. IFn.invoke branch — invoke first, then `$1 = null`, `$2 = null`. Block-$2 path — copy, then `$3 = const(null)`. CollReduce branch — f nulled on $1 after the call; val's clear there lands on a dead shared register (see warts).
- Warts (named, retention-irrelevant): in block $3, f/val clearing versions are never placed (not in either run's placed list) and their dead stores color-share onto coll's (dead) register — interference-safe by construction; block $7 val likewise. The gate's retention is the collection; coll is placed on every path that clears it except the dominance-vetoed block-$2→$5/$6 flow, whose coll clear is skipped BY DESIGN (successors read coll's representative directly; veto is the safety rule working).
- Allocator debug tally over both runs: placed coll(block3)×2, f(block5)×2, val(block5)×2, f(block7), val(block7); skipped: coll (dominated use — block $2 pair, expected), f (dominated, one pair), val (dominated, one pair).

### Build 1 FAILED + fix (2026-11-10 ~16:24 ET) — protection dangling-assignee defect, found by the build, fixed at probe scale
First placement build (claimed 16:21 ET at load1 5.89, HEAP=3g) FAILED in `LoopInvariantMotion` → `PhiUpdater`: `AssertionError: Variable used before definition: @c0cleared at $3` on `clojure.core.ArrayChunk.reduce` (log: teavm-work/leak/logs/build-fix2.log). Re-derived at probe scale (Probe7/8/9, teavm-work/leak/probe/): after my GVN, var $5 (the loop-carried `ret` version, defined by a copy from the invoke result) was used in blocks 3/4/5 with NO definition. Cause: a protected copy whose assignee was itself an eliminated copy — GVN rewires an assign's assignee only through elimination, which protection skips, so the kept copy pointed at a variable whose definition had been eliminated. Fix (in the GVN shadow's protection branch): materialize the assignee through `replaceMap` before identity-mapping the receiver. Probe7 then runs the full optimization list ×2 iterations on ArrayChunk.reduce with the use/def check green after every pass; Probe5 (reduce) placement AST unchanged. This is exactly the class of method (loop-carried cleared locals) the gate depends on — the build's own PhiUpdater assertion is a fleet-wide checker for it on the next build.

### Build 2 compiled, CRASHED at runtime + fix (2026-11-10 ~16:33 ET) — safety condition was dominance, must be reachability
Placement build 2 (BUILD-EXIT 0, module 11,972,551 B) crashed on EVERY run at startup: `RuntimeError: dereferencing a null pointer` at `java.lang.String::length` ← `String::startsWith` ← `clojure.core$load::invokeStatic` (evidence-fix/f2-run64.err) — a String local nulled while still needed. Root cause is a logical hole in the allocator post-step's safety rule as designed: it vetoed only uses in blocks DOMINATED by the clearing block. A use in a block merely REACHABLE from the clearing block — a merge block after a branch, or a loop head via a back-edge (which dominates the clear, not vice versa) — also executes after the store and reads the nulled local. Fix: veto on CFG reachability from the clearing block (any direct use of the target's representative in a reachable block ≠ the clearing block; in-block uses are ordered by the move). Probe5 (reduce) placements are unchanged under the stricter rule (coll block 3, f/val block 5, coll block 2 all still placed). Rebuild follows; the gate suite's value-equality section runs the module at startup, so a recurrence fails in the first minute, not silently.

### Build 3 compiled, CRASHED at startup again (2026-11-10 ~16:56 ET) — second hole: the target register is SHARED; fix = free-point scan
Build 3 (reachability fix in; BUILD-EXIT 0, module 11,973,622 B) crashed identically at startup (`String::length` ← `startsWith` ← `clojure.core$load::invokeStatic`; evidence-fix/f2-run64.err, overwritten by build 3's suite). The reachability hypothesis was therefore wrong or incomplete — bisected against ground truth (binaryen wasm-dis extracts of the working predecessor module vs build 3):
- `clojure.core$reduce::invokeStatic_0` in build 3 is CORRECT: `(local.set $3 (local.get $coll)) (local.set $coll (ref.null none)) … (call_ref $45 (local.get $3) … $reduce …)` — the store lands on $coll after its last read, before the `.reduce` call. Placement itself works in the real coloring.
- `clojure.core$load::invokeStatic` differs: build 3 nulls `$paths` at entry where the predecessor build did not, and the two modules' load bodies are otherwise semantically parallel — the crash is a placement in load or a callee writing null into a local that graph coloring SHARES with another live variable.
ROOT CAUSE (the general hole): forcing @v onto @X's register writes null into a local shared with every variable that does not interfere with @X. A sharer whose range merely ENDS before @X's last use is safe, but a sharer DEFINED between @X's last use and the moved store (or live into the block from a phi) is LIVE at the store point and gets clobbered — neither the dominance nor the reachability rule sees it, because the victim is not @X. FIX (banked 26fc3186): the placement post-step now runs a fresh `LivenessAnalyzer` over the final program and, per pair, walks the clearing block backwards from live-out recording every position where the target register is live; the store is placed at the FIRST register-free position at/after the anchor (the anchor position itself counts when the anchor reads only chain copies, not @X directly — @X's local is dead once its value is copied out). No free position in the block → pair skipped (falls back to predecessor behavior for that local: safe, still leaky there). Probe5 with the scan: coll(block 3) still placed (after the invoke in the probe's coloring, where the cast receiver temp itself shares coll's register pre-invoke — the probe pipeline's coloring differs from the real build's, where the WAT above shows the pre-invoke placement), f/val placements unchanged.

### Build 4 compiled, CRASHED at startup — third hole: the label channel itself + the phi-free second run (2026-11-10 ~17:27 ET)
Build 4 (free-point scan in; BUILD-EXIT 0, module 11,981,824 B) crashed at startup with a NEW signature: `JavaError: Don't know how to create ISeq from: clojure.lang.Keyword` at `clojure.lang.RT::seq` ← `clojure.core$concat$fn__5577::invoke` (evidence-fix/f2-run64.err) — wrong VALUE in a local, not a null. Bisect at build scale: GVN shadow + stock allocator (out-bgvn) runs clean (RUN-EXIT 0, value 500000500000) — the GVN side (protection + stamping) is exonerated; the allocator post-step is the culprit. Instrumented debug build (C0LEAK_DEBUG=1, per-pair decisions with method names; 5,481 decisions) + Probe11 (the failing method through the pass list + allocator ×2) measured two compounding defects:
1. **The label identity channel degrades across the pipeline.** In run 1 the allocator resolved ZERO pairs for fn__5577 from labels: GVN's own `visit(AssignInstruction)` label propagation smears `c0clear:` onto value-carrying versions (the `seq()` result var carried it), and the stamped `c0cleared` target is eliminated/merged by later passes before the allocator reads it. Labels as identity do not survive 13 passes + fixpoint iterations.
2. **The second allocator run is non-SSA.** Stock `RegisterAllocator` clears every phi at the end of a run (RegisterAllocator.java:105), so the WasmGC generator's run sees slot-like, multiply-defined variables. There the post-step's "first assign with receiver == vF" search can seize a non-clearing assign, and its anchor/move logic re-derives placement from a program shape that no longer supports it.
FIX (banked 1b139fdf): (a) SSA-run pairs are RE-DERIVED STRUCTURALLY at allocator entry, mirroring the GVN pairing rule on the current program (labels ignored); (b) SSA-ness is sampled at allocateRegisters entry (before the phi clear); phi-free runs get a conservative protocol — only pairs the first run placed (exact `@`-form pins: label + pinned target index + structural validation), NO move, re-force the register only when a fresh LivenessAnalyzer walk shows the target register free immediately after the store's current position; (c) the clearing-assign search now requires a null-defined assignee in both runs. Accepted scope limit: merge-free (phi-free) methods never get placement (fallback = predecessor behavior); the measured leak lives in phi-carrying methods. Probes after the fix: fn__5577 — run 1 places, run 2 re-forces (block 9); reduce — coll(block 3) placed + re-forced, AST unchanged and correct; ArrayChunk use/def checks green.

### Build 5 compiled, CRASHED at startup — fourth hole: the safety checks' own inputs were wrong (2026-11-10 ~18:2x ET)
Build 5 (structural resolve + conservative run 2; module 11,983,196 B) crashed with build 4's exact signature (seq(Keyword) in fn__5577), and its fn__5577 WAT was byte-identical to build 4's — the placed store still sat after `chunk_cons`, nulling the return value. A faithful probe (Probe13: the exact ADVANCED pass list to fixpoint, the generator's WasmGCVariableCategoryProvider, a verbatim copy of the generator's eliminateMultipleNullConstantUsages between the two allocator runs) REPRODUCED the bad program shape, and dissection found the safety machinery's inputs were corrupted, not its logic:
1. **Stock `LivenessAnalyzer` misreports the phi-free program.** For fn__5577 block 9 it reports liveOut={} where a hand-rolled dataflow proves the chunk_cons result ($21) is live into the exit block. Both the free-point scan and the run-2 re-force check were seeded from that analyzer, so "register free" was certified at points where the register's value flowed to the return. (The analyzer is SSA-shaped; on the multiply-defined second-run program its live ranges collapse.)
2. **`ProgramUtils.buildControlFlowGraph2` is not a block CFG.** It builds TWO nodes per block (entry/exit, dominator-graph shape — GVN's `dominates(a*2+1, b*2)` was the tell). The reachability veto walked it with block indexes, i.e. over the wrong graph; correct reachability uses `buildControlFlowGraph` (v1: node index == block index, includes try→handler edges).
FIX (banked 01c1ebb6): the post-step computes its own textbook SSA liveness (phi incomings as source-block uses, phi receivers + exception variables as defs) over the v1 CFG and uses it for the free-point scan, the run-2 re-force check, and (via v1) the reachability veto. Faithful-probe verdicts after the fix: fn__5577 — both s pairs now correctly SKIP ("no register-free point": the register is genuinely occupied by the value flow end-to-end; the AST is semantically correct, chunk_cons result reaches RETURN); reduce — coll(block 3) still PLACED + re-forced, f/val placed; ArrayChunk use/def green.

### Build 6 — correctness GREEN, completion still aborts (2026-11-10 ~18:40 ET)
Build 6 (01c1ebb6 code; module 11,982,508 B): **all 8 bench rows value-equal** (reduce-map-range 500000500000, vector-conj 1000000, hash-map-assoc 100000, fib-25 75025, str-join 588889, sort 0, lazy-filter 500000, atom-swap 100000) — the startup crashes are gone. But `--max-old-space-size=64` still aborts (exit 134, Node 22 and 24). WAT inspection: reduce's IReduce branch carried the $coll null, but the ELSE branch (the one a LazySeq actually takes, into coll-reduce) did not — its pair was skipped ("no register-free point"): the coll copy in that block is colored onto coll's own register and live through the whole block, so no register-free point exists. That measurement produced the chain-copy separation (next section).

### Build 7 — separation lands; every frame 07 indicted is cleared; completion STILL aborts — residual root measured (2026-11-10 ~18:56 ET)
Build 7 (3992d052; BUILD-EXIT 0, module 11,997,175 B, BUILD-MS 75482, claimed 18:51 ET at load1 3.12). Chain-copy separation: when the only live blockers on the target register at a candidate point are the target's own chain copies, the post-step recolors those copies to a fresh register (new maximum — collision-free) and places the store. Verified in WAT (evidence: wat-reduce-build7.txt): reduce 2-arity now nulls $coll in BOTH branches (IReduce: `$coll_2 := $coll; $coll := null`; else: `$coll_4 := $coll` separated, `$coll := null` before the coll-reduce call). seq-reduce (both arities), naive-seq-reduce (param s nulled, loop local advances), interface-or-naive-reduce (params nulled before the naive call) all carry their clears (evidence: wat-seq-reduce0-build7.txt, wat-naive-seq-reduce-build7.txt).
Results: value-equality 8/8 again; **64MB completion still aborts** (Node 24 exit 134 ×3 reps, Node 22 exit 134; M2 trace aborts after 18 GC events — the walk gets further than build 6's 12). Heap ladder on this module: completes at 96/128/192 MB, aborts at 64 MB.
Isolation bench (bench3, same shadow build; evidence: bench3-isolation.log), all at --max-old-space-size=64: `range-direct` exit 0 (99.3 ms), `seq-range` exit 0 (142.1 ms), `gate-row` exit 134, `count-map` exit 134, `seq-map` exit 134, **`manual-walk` exit 0** (hand loop, first/next over (seq (map inc (range 1e6))), 527.6 ms, correct value), **`manual-rest` exit 0** (hand loop, seq/rest over the LazySeq, 151.3 ms, correct). A hand-written loop walks the identical map seq in bounded memory on this very build — the seq machinery does not inherently retain; the retainer is in the library walker stack.
RESIDUAL ROOT (measured in wat-seq-reduce0-build7.txt): in `clojure.core.protocols$seq_reduce::invokeStatic_0`, two locals hold the head/tail across the internal-reduce call for the walk's whole duration: (1) `$coll` — the decompiler register-merged the `(next s)` ARGUMENT VALUE into coll's local (`(local.set $coll (call next (local.get $coll)))`, then $coll is the call's first argument); it roots LazySeq1 → CC1 → the whole realized chain. (2) `$s_6` — the copy of `s` materialized for the `(first s)` call; s itself is nulled (placement ✓) but the copy is never nulled or overwritten, rooting CC0. Both are bytecode OPERAND-STACK transients: no `aconst_null; astore` exists for them in the bytecode (the invoke consumes the stack slot), so there is no clearing store for the placement mechanism to keep or place. On the JVM they never root (stack slots die at the invoke; precise stack maps); in the decompiled Wasm they are frame locals for the call's duration. This is a decompiler-layer mechanism, distinct from O1's indicted one (dropped clearing stores in SSA) — the brief's scope boundary ("If the placement pass proves impossible in the shadow layer… that is a named-blocker return"). The natural follow-on unit, for the coordinator to scope: post-call dead-local nulling in the allocator post-step (synthesize a null store for a variable immediately after its last use when its register would otherwise carry it across a subsequent call in the same frame) — the liveness/chain/separation machinery built here is exactly its substrate.
Medians (PROVISIONAL — this box runs the whole fleet; load1 reached 9.85 during the median sections; 07's 168.5/94.0 figures are quiet-box numbers and these are not judgeable against them): Node 24 (v24.22.1): n=27, median 930.6 ms, min 497.2, max 1682.5. Node 22 (v22.21.0): n=27, median 1010.7 ms, min 518.2, max 1500.3. M2 provenance: build 7 module (11,997,175 B) from branch lane-m/teavm-c0-leak @ 3992d052, TeaVM 0.14.1, JDK 21.0.13, binaryen 132; trace in evidence (m2-tracegc64-build7.log), suite log in evidence (gate-suite-build7.log). Venue note for the coordinator: the median half of G0.2 needs a quiet venue (J or a drained hatch window) to be judged; the completion half is venue-independent and is blocked as named above, not by contention.

---

## FOURTH HOLDER — post-call dead-local nulling (2026-11-10, from ~19:29 ET)

### Step 1 — abort re-derived firsthand at the inherited pin (phantom doctrine)
Inherited module is build 7, byte-identical by size/md5 to the banked record: `out-fix2/classes.wasm` 11,997,175 B, md5 `7d67523c0bee89870cfa62820ba1f4d9` (branch `lane-m/teavm-c0-leak` @ 99e5f66e, code 3992d052). Repro (load1 1.98, 2026-11-10 19:29 ET):
- `node --max-old-space-size=64 run-gc.js classes.wasm reduce-map-range 1` (Node v24.22.1) → **Aborted, exit 134**.
- Same command, Node v22.21.0 (tools/node22x) → **Aborted, exit 134**.
G0.2 completion half still fails at the pin, as reported. Logs: teavm-work/leak/runs/repro4/ (module copy), /tmp/repro4-n{24,22}.log this session.

### Step 2 — retainer shape re-measured at model level (Probe13 faithful pipeline, Probe15 run)
Ran the predecessor's faithful-pipeline probe (ADVANCED pass list to fixpoint → allocator run 1 → eliminateMultipleNullConstantUsages → allocator run 2 → Decompiler) on `clojure.core.protocols$seq_reduce` (both invokeStatic overloads), classpath = build-fix2 shadow classes + warm jar cache. Output: teavm-work/leak/probe15-out/seqred.txt. In the 2-arity overload (WAT `invokeStatic_0`), the in-reach targets are exact instances of the briefed shape class — same-block, single-def, reference copies whose last use precedes a subsequent call in the block and which are not live-out of the block:
- Block 6: `$23` (r28) — Assign copy of `s`, last use as the `first` Invoke argument at pos 6; the recursive IFn Invoke at pos 9 follows; block live-out = {$26} only. This is WAT `$s_6`.
- Block 8: `$31` (r2) — Assign copy of `s`, last use as the `first` Invoke argument at pos 5; the `internal_reduce` Invoke at pos 6 follows; not live-out.
Named residual risk (measured, not assumed): the `(next s)` result and its cast (model `$17`/`$27`, WAT `$coll`/`$5`) are used AS ARGUMENTS of the long delegation calls themselves — in the model there is no position after their last use and before the call (a pre-call store would pass null; a post-call store does not unroot during the call). If the gates still fail after the dead-copy shape lands, that argument-holder class is the named residual, localizable in the new module's WAT, and its fix lives at Wasm emission (push arg, null the local, then call), outside the allocator post-step's reach.

### DESIGN — change list (banked BEFORE the first build, rule 22)
Unit N1 — probe-verify on `clojure.core.protocols$seq_reduce` + `clojure.core$reduce` + `clojure.core$concat$fn__5577` (the build-4 crash method) with classpath shadows (no full build): the AST/WAT-shape shows synthesized null stores on the two target copies above, positioned after their last use and before the subsequent call; fn__5577 and reduce placements from the banked pass unchanged; ArrayChunk use/def checks green.
Unit N2 — land in the existing shadow `multi-bodied/teavm/fix/org/teavm/model/util/RegisterAllocator.java` only (GVN/UVE shadows untouched):
1. Entry (allocateRegisters): resolve run-1-synthesized pairs for the phi-free second run from labels `c0postnull@<target var index>` on assign receivers, validated structurally (receiver of a null-defined assign in the current program) — same @-pin protocol as `c0clear:` pairs. `removeRedundantCopies` additionally skips receivers labelled `c0postnull:` (else run 2 merges the synthesized store away).
2. Post-step `applyPostCallNulling`, run at the end of `applyClearingPlacement`'s call site, reusing the banked machinery (own textbook liveness `computeLiveOuts` over the v1 CFG — stock LivenessAnalyzer stays banned — plus per-position register-live scans):
   - SSA (first) run only, synthesis: for each block, each final representative V such that (a) V is reference-typed (category of V's class is ValueType.Object/Array — categories threaded in from allocateRegisters), (b) V is defined exactly once, in this block, by an AssignInstruction (a copy — the dead-copy shape; call results and params are NOT synthesized in this unit), (c) every direct use of V is in this block at a position ≤ lastUse, V has no phi uses and is not in the block's live-out, (d) a call (InvokeInstruction/InvokeDynamicInstruction) exists in this block after lastUse, (e) at the insertion point (immediately after the last-use instruction) no OTHER variable on V's register is live (free-point scan over own liveness; chain copies of V are not present by construction — V's uses are all in-block — but any live sharer vetoes), (f) no use of V in any exception handler of this block. On pass: create a NullConstantInstruction + AssignInstruction pair (new variables; assign receiver forced onto V's register, labelled `c0postnull@<V's pre-rename index>`), inserted immediately after the last-use instruction.
   - Phi-free (second) run: no synthesis, no move — for each @-pinned synthesized pair, locate the assign (receiver == representative, assignee null-defined), verify with own liveness that the target register is free immediately after the store's current position, then force the assign receiver onto the target representative's register. Any check fails → skip (fallback = predecessor behavior for that local).
3. Scope limits named up front: single-def Assign copies only; merge-free (phi-free in run 1) methods get nothing (accepted predecessor limit); the (next s) argument-holder class above is explicitly out of this unit's shape. §10 flag: none — no VM structure added; one shadow class changed.
Unit N3 — one full build (load-gated, claimed in heavy-legs.txt, HEAP=3g, detached + log), then gates: (a) 64 MB completion 3 reps × Node 22 + 24; (b) isolation suite at 64 MB (gate-row/count-map/seq-map must flip to 0; range-direct/seq-range/manual-walk/manual-rest stay 0); (c) all 8 bench rows value-equal; (d) WAT re-verification that O1 clearing stores still land on `$coll` in both `clojure.core$reduce` branches, plus WAT check that the synthesized stores land on the target locals in `seq_reduce`.

### Unit N1/N2 — DONE 2026-11-10 ~19:5x ET (probe-verified, landed in the shadow)
Design correction measured in probe16 (banked as a correction to the design note above): the allocator's `categories` are NOT model ValueTypes — the WasmGC provider returns `org.teavm.backend.wasm.types.PreciseValueType` (or a plain Object sentinel), so every candidate died on the drafted instanceof check. Reference-typedness is instead derived backend-agnostically from the copy chain (walk assign assignees to a variable whose single definition declares its type — invoke result / cast target / field type — or to a method parameter; unproven → skip). All other design points stand as banked.
Implementation: `RegisterAllocator.java` only — `resolvePostNullPairs` (pin label `c0postnull@<targetIdx>[:<blockerIdx,...>]`, structurally validated), `applyPostCallNulling` (SSA-run synthesis + phi-free re-force with stamped-blocker separation), `removeRedundantCopies` skip for `c0postnull` receivers, and a `c0copy` stamp on the target copy (when unlabelled) so run 2's copy merging cannot fold it into its assignee's slot family. Free-point separation generalized: a live sharer of the target register that is single-instruction-defined is recolored to a fresh register and stamped into the pin (the consuming call's own result is the common blocker — seq_reduce block 8's `(first s)` result).
Probe verdicts (Probe13 faithful pipeline, classpath shadows; teavm-work/leak/probe16-out-*):
- `clojure.core.protocols$seq_reduce` 2-arity: run 1 synthesizes all four targets — block 5 coll copy (after `next`, before `classOf`), block 6 `$23`/`$s_6` (after `first`, on its own register), block 8 `$32` s-copy (after `first`, before `internal_reduce`, blocker `$35` separated). Run-2 AST ground truth: IR branch `ASSIGN $2 = const(null)` between `first($2)` and `internal_reduce(...)`; generic branch's copy is overwritten by the `first` result on the same AST var; `(next s)` copy nulled after `next` returns.
- `clojure.core$reduce`: additional in-shape syntheses (coll/f copies in blocks 3/5), all re-forced in run 2; 19 null assigns in AST.
- `clojure.core$concat$fn__5577` (the build-4 crash method): pipeline + decompile clean, no bad placement.
- `clojure.core.ArrayChunk.reduce` (the build-1 PhiUpdater method): clean.
Next: Unit N3 full build + gates.

### Build N1 FAILED at generation (2026-11-10 ~19:41 ET) + guard fix, probe-verified
Build N1 (claimed 19:3x ET, load1 3.55; module 12,020,557 B produced but **BUILD-EXIT 2, severe 1**): one method of 3,441 failed generation — `WasmGCMethodGenerator.generateRegularMethodBody` → `Program.variableAt(-1)` (an AST variable with no program-variable representative). Census of the build log: exactly ONE method in the whole build had a postnull separated blocker with index ≤ 3 — `clojure.core$defmacro$add_args__5537.invoke`, blocker `$1` off register 1 — and it is the failed method (its name heads the diagnostic's call-location trace). Mechanism: variable $1 is a PARAMETER object; the decompiler/generator build the function's parameter variables from program variables 0..paramCount and their registers, so recoloring a parameter object off its register breaks the representative map. A different object merely sharing a parameter register is safe (the parameter object keeps the register). FIX (probe-verified): separation in both runs hard-vetoes when the blocker's INDEX ≤ paramCount (pair falls back to predecessor behavior for that local). Re-probe: add_args — `$18` pair now skips ("register 1 live at insertion"), `$23` pair still synthesized + re-forced; seq_reduce decisions unchanged (all targets, incl. block 8's `$32` whose blocker is object $35 on register 2 — not a parameter object). Rebuild follows as build N2.

### Build N2 + GATES (2026-11-10 ~20:42–20:52 ET) — dead-copy shape LANDED and WAT-verified; G0.2 completion still blocked by the named argument-holder class
Build N2 (guard fix in; claimed ~20:0x ET; BUILD-EXIT 0, **severe 0**, module 12,020,756 B, md5 `8d23e871eeb42e273da16121a264a650`, BUILD-MS 51225). Evidence: c0-leak-evidence/gate-suite-build-n2.log, c0-leak-evidence/wat-seq-reduce0-build-n2.txt.
- **(c) value-equality: PASS.** All 8 rows equal (reduce-map-range 500000500000, vector-conj 1000000, hash-map-assoc 100000, fib-25 75025, str-join 588889, sort 0, lazy-filter 500000, atom-swap 100000), startup clean — the build-2/3/4/5 crash class does not recur.
- **(d) no O1 regression: PASS.** WAT: `clojure.core$reduce::invokeStatic_0` carries 7 `local.set $coll`, with `(ref.null none)` stores to `$coll` in BOTH branches, plus a new postnull store on the `$coll_3` copy.
- **Postnull stores verified in WAT** (`clojure.core.protocols$seq_reduce::invokeStatic_0`, evidence wat file): the `(next s)` argument copy `$coll` is nulled immediately after the `next` call returns (line ~53); the generic branch's s-copy `$s_8` (the build-7 `$s_6`) is nulled immediately after `first($s_8)`, before the long call (line ~156); the VecSeq branch's s-copy is nulled after `first` via the same shape. The briefed dead-copy shape class is closed.
- **(a) 64 MB completion: STILL FAILS** — exit 134, 3/3 reps Node v24.22.1 and 3/3 reps Node v22.21.0. Heap ladder (Node 24): N2 completes at 72 MB (build 7: aborts 64, completes 96 per predecessor; 80 in today's ladder) — the dead-copy nulling removed a measured slice of retention, not the bulk.
- **(b) isolation: controls unchanged, targets unchanged.** range-direct/seq-range/manual-walk/manual-rest exit 0; gate-row/count-map/seq-map exit 134 (bench3 rebuild, BUILD-EXIT 0).
- **NAMED BLOCKER — the `(next s)` argument holder, WAT-proven, outside the allocator post-step's reach.** In the same WAT function, the generic branch's long call is `(local.set $coll (call_ref $46 (local.get $temp__5821__auto__8245) (local.get $coll_5) (local.get $f_7) (local.get $s) …))` where `$coll_5` was defined by `(local.set $coll_5 (call next (local.get $coll)))`: `$coll_5` holds the walk's tail at position 1 for the whole recursive walk, rooting ChunkedCons `more` → every realized chunk (the VecSeq branch has the same shape in `$6` across `VecSeq::internal_reduce`). Its last use IS the long call — as an argument. In the SSA model there is no program point after that use and before the call: a store inserted before the invoke would be read BY the invoke (it would pass null), and a store after it does not unroot during it. The fix lives at Wasm emission, in the generator: when an invocation argument is a local whose last use is that invocation, emit `local.get` for the argument, then `local.set (ref.null)` for the local, then the remaining arguments and the call — the value travels on the operand stack, the caller local is dead before control transfers (exactly the JVM's stack-slot semantics this leak has always been about). That is a `WasmGCMethodGenerator` shadow (or a decompiler AST transform with backend cooperation), a new unit for the coordinator to scope; the allocator substrate built across holders 3–4 (own liveness, separation, pins) is what its safety checks will need.
- Provenance: tree lane-m/teavm-c0-leak @ 18bb92b8 (shadow as banked) on base d510e96d; tools Node v24.22.1 / v22.21.0, JDK 21.0.13, binaryen 132, TeaVM 0.14.1; loads: repro 1.98, builds claimed at 3.55 / ~2.5, gate suite 4.60 (all ET 2026-11-10). §10 flag: none — no VM structure added; one shadow class changed. G0.2 median half not judged (coordinator's quiet-venue item, per brief).

---

## FIFTH HOLDER — null-after-get at Wasm emission (2026-11-10, from ~20:47 ET)

### Step 1 — abort + WAT shape re-derived firsthand at the inherited pin (phantom doctrine)
Inherited module = build N2, byte-identical to the banked record: `out-n2/classes.wasm` 12,020,756 B, md5 `8d23e871eeb42e273da16121a264a650` (branch `lane-m/teavm-c0-leak` @ 175d0820). Repro (load1 ~2.0, 2026-11-10 20:50 ET):
- `node --max-old-space-size=64 out-n2/run-gc.js out-n2/classes.wasm reduce-map-range 1` (Node v24.22.1) → **Aborted, exit 134** (V8 heap OOM).
- Same command, Node v22.21.0 → **Aborted, exit 134**.
WAT shape verified firsthand by binaryen 132 `wasm-dis` of the actual module (not only the banked extract): in `clojure.core.protocols$seq_reduce::invokeStatic_0`, `$coll_5` is set once from `(call next …)` and read at classOf / ref.is_null / struct.get / isSupertypes / copy-to-`$6` — all in strictly preceding statements — and its LAST read is the recursive `call_ref $46` argument; no read of `$coll_5` exists after that call. No loops in the function. In the same function the VecSeq branch passes `$6` (a copy of `$coll_5`) as `(ref.cast … (local.get $6))` to `clojure.core.VecSeq::internal_reduce` — that call site is the brief's second named site ($6 inside `internal_reduce` itself is set-null at entry and never read in N2 — dead, not a retainer).

### Emission-class verification (holder 4's naming, checked firsthand)
`WasmGCMethodGenerator` (TeaVM 0.14.1 stock = 711 lines; the fix/ shadow is stock + the Stage-1 spike fix) does not itself build invocation arguments: it runs the second RegisterAllocator run, decompiles, and drives `WasmGCGenerationVisitor`; argument expressions are built by `BaseWasmGenerationVisitor.generateInvocation` and rendered by `WasmBinaryRenderingVisitor` (arguments in order, then the function-reference operand for `call_ref` — writer order verified in source). The visitor sees one invocation at a time and has no whole-function view, so last-use cannot be proven there. The last point where the complete emitted body exists as one tree is `WasmGCMethodGenerator.generateRegularMethodBody` after `visitor.generate(...)` — the pass therefore lives in the EXISTING `WasmGCMethodGenerator` shadow as a post-pass over `function.getBody()`. That is the emission layer the brief orders, in the class the brief names.

### DESIGN — change list (banked BEFORE the first build, rule 22)
Unit E1 — the pass, in `multi-bodied/teavm/fix/org/teavm/backend/wasm/generate/methods/WasmGCMethodGenerator.java` only (GVN/UVE/RegisterAllocator shadows untouched):
- After `visitor.generate(ast.getBody(), target)`, when the method is NOT suspend (async methods skipped wholesale — CoroutineTransformation rewrites bodies/frames afterwards), run `applyNullAfterGet(function)`.
- Transform: for each `WasmCall` / `WasmCallReference` / `WasmIndirectCall` node, for each argument that is a bare `WasmGetLocal` or a `WasmCast` chain whose sole leaf read is one `WasmGetLocal` of local L, if L qualifies (below), replace the argument with `WasmBlock(false)` typed as the argument's own result type, body = [original argument, `WasmSetLocal(L, WasmNullConstant((WasmType.Reference) L.getType()))`]. The block evaluates the argument (value stays on the stack), the set consumes only its own null operand (stack-neutral), and the block yields the argument value — so the call receives identical operands in identical order, and L is null BEFORE the call executes and before any later argument is evaluated. This is exactly `local.get $x; local.set $x (ref.null <type of $x>); <remaining args>; call` at the argument's own position.
- Census: one structural walk of the function body recording every `WasmGetLocal` with its ancestor chain (parent identity + comparable child key per level), every call node's argument reads, loop ancestors, and catch-body membership. Supported expression types are enumerated from the 0.14.1 model sources (all types with expression children in `org.teavm.backend.wasm.model.expression`); an unsupported type anywhere in the function aborts the pass for that method (fallback = today's emission for that method).
- Qualification of (call C, argument i, local L) — the safety conditions:
  (i) LAST USE means the whole invocation: every other get of L in the function must be (E1) inside C itself at an argument position < i, or (E2) strictly before the candidate get under the structural order — sequence lists by index; `WasmConditional` condition < then/else with then ∥ else incomparable; `WasmTry` body < catches, catches ordered; call arguments ordered with arguments < function-reference/selector operand; `WasmSwitch` selector < cases, cases incomparable; children of all other multi-child nodes incomparable. A get in a later argument of C, in C's function-reference/selector, or anywhere not E1/E2 disqualifies. Corollary: at most one candidate per local per function can qualify (a second would be a later get for the first).
  (ii) EXCEPTION PATHS: a get of L in a `WasmCatch` body is ordered AFTER the try body, never E2-before a candidate inside it — any handler read of L disqualifies a candidate whose call can throw into that handler (in WasmGC every call can throw only to an enclosing try, which is exactly this relation). A candidate inside a catch body qualifies only when all other gets are E1/E2; try-body gets are E2-before it (they executed, at most partially, before the catch ran and never execute after it).
  (iii) REFERENCE-TYPED ONLY: `L.getType() instanceof WasmType.Reference && isNullable()`; the emitted null is a `WasmNullConstant` of L's own declared Reference type (the typed null for that local). Numeric and non-nullable locals are never touched.
  (iv) EVALUATION ORDER preserved: the get stays at the argument's own position (inside the wrapping block); only the set is inserted, immediately after it, in the same argument slot. No other node is moved, added, or removed.
  LOOP RULE (the one place structural order ≠ temporal order): if the candidate is inside a loop body, any other get of L inside that same loop — other than E1 — disqualifies: a back-edge re-executes "earlier" reads after the call. (Both gate sites are loop-free in seq_reduce's function.)
  Liveness basis: the banked textbook substrate (holders 3–4) is a backward dataflow over the model Program's v1 CFG; at this layer the Program no longer exists (it has been decompiled and rendered to Wasm locals), and stock `LivenessAnalyzer` is both model-level and proven wrong on the phi-free second run — neither can run here. The pass implements the same backward-liveness semantics directly on the emitted tree and is strictly MORE conservative than liveness: it demands a proof that every other read is strictly-before (E1/E2), where liveness would also accept reads killed by redefinition. What is proven about the final tree is what executes.
- Debug: per-candidate decisions printed to stderr under `C0LEAK_DEBUG` (same env the allocator shadow uses).
Unit E2 — one full build (load-gated, claimed in heavy-legs.txt, HEAP=3g, detached + log), then the brief's gates: (a) 64 MB completion 3 reps × Node 22 + 24; (b) isolation suite at 64 MB (bench3 build; gate-row/count-map/seq-map flip to 0, controls stay 0); (c) 8/8 value-equal; (d) WAT no-regression (O1 $coll stores + postnull stores still emitted); (e) WAT verification of get → typed-null set → call at both named sites ($coll_5 at the generic-branch call_ref; $6 at the VecSeq internal_reduce call).
Scope limits named up front: bare-get and cast-chain arguments only; argument expressions with side effects or multiple gets are never wrapped; suspend methods and methods with unsupported expression types are skipped; if (a) still fails with this shape closed, the return names the next retainer with the same WAT/isolation rigor. §10 flag: none — no VM structure added; one shadow class changed.

---

## FIFTH HOLDER — RESULTS (2026-11-10 ET)

**Verdict: mechanism DELIVERED and sound at general scope; gate (a) NOT flipped. Holder 4's
argument-holder hypothesis is REFUTED as the residual retainer (banked as a correction under the
phantom-defect doctrine): the shape was closed at both named sites and at 15,223 sites module-wide,
and the 64 MB completion threshold moved by 0 MB (72 MB before, 72 MB after). The next retainer is
named below with its discriminator. G0.2 completion half: NOT PASSED.**

### What was built
Null-after-get at WASM emission, in the existing shadow
`multi-bodied/teavm/fix/org/teavm/backend/wasm/generate/methods/WasmGCMethodGenerator.java`
(holder 4's named seam, verified firsthand: arguments are built by
`BaseWasmGenerationVisitor.generateInvocation`; the shadow's `generateRegularMethodBody` post-pass
rewrites the emitted `WasmFunction` body). For an invocation argument that is a bare `WasmGetLocal`
or a cast chain over one get, whose local is reference-typed and nullable, the argument is wrapped
in a typed block `[original argument, WasmSetLocal(L, typed null)]` at its own position — stream
order: get → set-null → remaining arguments → call/funcref. Qualification is a full-function
structural census of every get occurrence of the local (ancestor chains): every other occurrence
must be in an earlier argument of the same call (E1) or structurally strictly-before (E2: sequence
index; condition < then/else as incomparable siblings; try body < catches; call args ordered and
before the funcref/selector operand). Suspend methods and methods containing an unsupported
expression type are skipped whole. Decisions logged under `C0LEAK_DEBUG` (prefix `c0leak-emit:`).
Two soundness fixes were found by bisection during this session and are part of the mechanism:
1. **Loop veto** (bisected via builds E3/E4): a candidate get inside a loop body is re-executed by
   the back-edge; nulling it starves the next iteration's read of the SAME get (E1/E3 crash:
   `PersistentHashMap$BitmapIndexedNode::assoc` null deref — the `$addedLeaf` candidate inside
   assoc's pack loop; E4 crash: `bench2::main_$caller` `$0` inside its copy loop). All in-loop
   candidates are disqualified (7,310 vetoes in the general build).
2. **Occurrence identity** (bisected via build E6 trace): TeaVM's generator REUSES one
   `WasmGetLocal` object at several tree positions — a call_ref's receiver get is the same object
   inside the function-reference struct-get (`Array::newInstance`'s `$7` ClassInfo). Identity-keyed
   bookkeeping conflated the occurrences and nulled a local the funcref operand then read
   (E5 crash). The pass now identifies occurrences by ancestor chain, never by node identity.

### Gate receipts (tree: branch lane-m/teavm-c0-leak; tools: Node v24.22.1 / v22.21.0, JDK 21.0.13,
TeaVM 0.14.1, binaryen 132 `wasm-dis`; loads at claim time 2.0–4.5, all legs claimed in heavy-legs.txt)
Delivered build **E7** (general scope — no `C0LEAK_EMIT_SCOPE`), `~/workspace/teavm-work/leak/out-e7/`:
BUILD-EXIT 0, severe 0, module 12,085,485 B, md5 `dac70e64939b9b79c915fae89c656aa6`,
15,223 null-after-get sites. (E2, the protocols-scoped build, md5 `f54744f79ac4dbbd41678485eda95efb`,
184 sites, gave the same gate outcomes and was the first (e) verification.)
- (a) **FAIL.** 64 MB reduce-map-range: exit 134, 3/3 Node 24 and 3/3 Node 22 (log
  `evidence-fix/gate-e7.log`, work dir). Ladder: completes 72 MB (498.0 ms, value 500000500000) and
  80 MB — threshold identical to inherited N2.
- (b) **FAIL (unchanged).** bench3 isolation build on the E7 configuration (module md5
  `98eba7a75874eb991d7a915961fe1b12`, 15,207 sites), 64 MB Node 24, 1 rep (log
  `evidence-fix/isolation-e7.log`): range-direct exit 0 (499999500000), seq-range exit 0
  (499999500000), manual-walk exit 0 (500000500000), manual-rest exit 0 (1000000);
  gate-row exit 134, count-map exit 134, seq-map exit 134 — identical to N2.
- (c) **PASS 8/8** on E7: reduce-map-range 500000500000, vector-conj 1000000, hash-map-assoc 100000,
  fib-25 75025, str-join 588889, sort 0, lazy-filter 500000, atom-swap 100000. E7 is also the first
  general-scope build that runs at all (E1/E3/E5 crashed at startup; see bisection above).
- (d) **PASS.** `clojure.core$reduce::invokeStatic` WAT census N2 → E7: `local.set $coll` 14 → 16,
  of which null stores 8 → 10 (O1 stores retained, emission sets added); seq_reduce ref.null stores
  11 → 19 (holder-4 postnull stores retained). No regression.
- (e) **PASS, both named sites, on E2 and re-verified on E7** (extract banked:
  `c0-leak-evidence/wat-seq-reduce-e7.txt`). Generic branch call_ref stream: get `$coll_5` →
  set `$coll_5` (ref.null) → get `$f_7` → set `$f_7` null → get `$s` → funcref block leads with
  set `$s` null → call_ref. VecSeq branch: cast(get `$6`) → set `$6` (ref.null) → get `$coll` →
  get `$f_6` (with its own null set) → call `VecSeq::internal_reduce`.

### Correction banked (phantom-defect doctrine)
Holder 4's claim "the remaining retainer is the (next s) argument holder" is REFUTED as the
residual retainer by direct measurement: closing that exact shape — WAT-verified at both named
sites (E2) and at every qualifying site in the module (E7) — changed the 64 MB threshold by 0 MB
and flipped no isolation row. Provenance: tree lane-m/teavm-c0-leak @ the inherited pin + this
session's shadow; tools as above; fresh repro at every build (no reused staging — each build has
its own out dir). The argument holder was A real retention shape (it is closed now, and the
mechanism is sound and general), but it was never the binding one at 64 MB.

### Next retainer (named, with discriminator)
The library walk's own suspended frames. Firsthand WAT facts: `seq_reduce::invokeStatic_0` contains
**zero** `(loop` — the per-step walk is `call_ref` recursion through the step fn's vtable, so the
walk accumulates suspended WasmGC frames where the JVM runs the same source as a bytecode loop
(recur). Two root layers, both live for the whole walk:
1. **Dispatch-frame parameter locals.** clojure.core$reduce → coll-reduce → seq-reduce frames are
   suspended for the entire reduction, each holding the head seq in a coll/s parameter. Where such
   a local is read again later in program order — seq_reduce's `$coll` is reused as the result
   accumulator (final `(local.get $coll)` at the function tail) — no sound argument-position null
   exists, so the head LazySeq is rooted for the whole walk; the head reaches the entire realised
   prefix through LazySeq's realization cache (`LazySeq.s`) and the forward next/more links.
2. **The step frames themselves.** Each suspended step frame's seq local chains forward to the
   frontier; the bottom frame transitively roots every realised node.
Discriminator (isolation, E7): the IDENTICAL map seq walked by a single frame whose seq local is
overwritten each iteration completes at 64 MB (manual-walk, manual-rest exit 0); every library walk
of it (reduce, count) exits 134 — count-map failing rules out reduce-specific shapes.
Next unit for the coordinator: a use-def/set-dominance-aware clearing at the IR layer (holder-3
layer, where overwrite dominance is known) for parameter locals whose later reads are all
overwrite-dominated — seq_reduce's `$coll` is the named first target — or loop-lowering of the
step recursion. The emission pass as delivered is the wrong layer for this residue: it cannot see
redefinitions. Blocker for general G0.2: none beyond this — the mechanism is sound at full scope;
the remaining work is the IR-layer unit above, not a repair of this one.

### Files banked by this holder
- This report (results section).
- The shadow `WasmGCMethodGenerator.java` (final: scope-env bisection switch retained for future
  holders, loop veto, occurrence identity, debug decisions).
- `c0-leak-evidence/wat-seq-reduce-e7.txt` (both gate-(e) sites + postnull stores, E7 module),
  `c0-leak-evidence/gate-e7.log`, `c0-leak-evidence/isolation-e7.log`.
Work-dir logs (not banked): `~/workspace/teavm-work/leak/logs/build-e{1..7}.log`,
`evidence-fix/gate-e2.log` (E2 gates: (c) 8/8, (a) 134 ×6, ladder 72 MB).

---

## SIXTH HOLDER — probe-first: clear seq_reduce's $coll at its overwrite point (2026-11-10, from ~21:33 ET)

### Step 0 design — change list (banked BEFORE the first build, rule 22)
Inherited pin re-derived: branch lane-m/teavm-c0-leak @ b5776bf3; N2 module
out-n2/classes.wasm 12,020,756 B (holder 4's record); E7 WAT extract re-read
firsthand (c0-leak-evidence/wat-seq-reduce-e7.txt): in
`clojure.core.protocols$seq_reduce::invokeStatic_0`, $coll (parameter 0) is
overwritten with the `(seq coll)` result, that head value occupies $coll for
the whole delegation call (the only store to $coll in the generic-branch
block is the call-result assignment `(local.set $coll (call_ref $46 …))`),
and the function tail returns `(local.get $coll)`. No argument-position null
can touch it (holder 5's model, confirmed in the WAT). The probe clears the
parameter's storage immediately BEFORE the overwriting invoke — after the
head value's last use, before control transfers for the whole walk.
Unit Q1 — probe-verify with the faithful pipeline (Probe13: ADVANCED pass
list to fixpoint → allocator run 1 → eliminateMultipleNullConstantUsages →
allocator run 2 → Decompiler) on `clojure.core.protocols$seq_reduce`
invokeStatic (both overloads), classpath shadows, no full build: the AST
must show a null assign on $coll's AST variable immediately before the
delegation invoke in the generic branch; reduce/fn__5577/ArrayChunk
placements from the banked passes unchanged.
Unit Q2 — the probe, in the existing shadow
`multi-bodied/teavm/fix/org/teavm/model/util/RegisterAllocator.java` only,
gated on env `C0LEAK_PROBE` (banked shadow inert without it):
1. New post-step `applyProbeClearing`, called after applyPostCallNulling.
   Keyed to methodId `clojure.core.protocols$seq_reduce.invokeStatic`,
   target P = program variable 1 (parameter 0, `coll`; descriptor type
   must be reference). SSA run synthesis: for each InvokeInstruction whose
   result R is colored onto P's register (the accumulator-overwrite
   shape), let V be the register's occupant — the last variable defined
   on P's register in the block before the invoke, else the unique
   live-in variable on that register. Conditions: V is not in
   liveBefore[invoke position] under this class's own textbook liveness
   over the v1 CFG (dead at the insertion point on every path; v1 CFG
   carries try→handler edges, so handler reads veto through liveness);
   V is not used by the invoke itself; same-register ⇒ same coloring
   category ⇒ reference-typed. On pass: insert NullConstantInstruction +
   AssignInstruction (receiver forced onto P's register, pin label
   `c0probe@1`) immediately before the invoke.
2. Phi-free run: no synthesis — pinned stores are re-forced onto P's
   representative register only when no variable on that register is live
   immediately after the store (postnull's run-2 validation, no
   separation in probe scope). Pins resolved at allocateRegisters entry
   (`resolveProbePairs`, mirroring resolvePostNullPairs, structurally
   validated: receiver of a null-defined assign).
3. `removeRedundantCopies` skip list learns the `c0probe` prefix (the
   synthesized assign's receiver must survive run-2 copy merging, same
   channel as c0postnull).
Unit Q3 — ONE full build in the N2 state (holder 5's emission pass
disabled via C0LEAK_EMIT_SCOPE=__none__, 0 sites; GVN/UVE/allocator
shadows as banked + probe; C0LEAK_PROBE=1; HEAP=3g; load-gated, claimed
in heavy-legs.txt, detached + log). Measures, in order: (i) value sanity
— all 8 bench rows, 1 rep, default heap (a broken module must not be
misread as "unmoved"); (ii) heap ladder Node 24 — 64 MB ×3 (the
discriminator vs N2's 72 MB threshold), then 72 MB control, then lower
rungs if 64 flips; (iii) only if the threshold moves below 72 MB or a
row flips: Node 22 ×3 at 64 MB + bench3 isolation build + full gates,
then the general mechanism per the brief (design note first). If NOTHING
moves: STOP — bank the probe + numbers, re-derive the retainer from the
probe build's WAT, and scope alternate B (loop-lowering) with
javap/backend evidence. No general mechanism on an unmoved probe.
Scope limits named up front: one method, one parameter, InvokeInstruction
sites only; no separation in run 2 (a vetoed re-force is a skipped site,
reported); suspend/async paths untouched (this allocator post-step does
not distinguish them — seq_reduce is not a suspend method; the probe is
method-keyed). §10 flag: none — no VM structure added; one shadow class
changed.

---

## SIXTH HOLDER — RESULTS (2026-11-10 ET)

**Verdict: PROBE UNMOVED — STOP per the brief. The specified probe (clear
seq_reduce's $coll at its overwrite point) was built and measured: threshold
identical to N2 (completes 72 MB, aborts 64 MB, both nodes). No general
mechanism was built. The retainer is RE-DERIVED below with a new
discriminator, and alternate B is scoped with feasibility evidence — B's
premise is itself refuted by the same evidence.**

### What was built and measured
Probe in the RegisterAllocator shadow only, env-gated `C0LEAK_PROBE`,
keyed to `clojure.core.protocols$seq_reduce.invokeStatic`, target =
parameter 0 (`coll`): at each invoke whose result is colored onto the
parameter's register, insert a null store to that register immediately
before the invoke once the register's occupant is dead (own liveness,
v1 CFG). Faithful-pipeline probe (Probe13) verified the shape at model
level: synthesized at both overloads' overwrite sites, re-forced in run
2, AST shows the null on $coll's variable immediately before the
delegation invoke; fn__5577 clean.
Build Q1 (N2 state: emission pass disabled via C0LEAK_EMIT_SCOPE=__none__;
HEAP=3g; BUILD-EXIT 0, severe 0; module 12,020,764 B, md5
`2b685340e387cd968f12343fb14dd788`; builds Q2/Q3 with temporary run-2
instrumentation produced byte-identical modules). Run-1 decisions in the
real build matched the probe exactly (2 synthesized, 2 vetoes, 1 skip).
WAT outcome in the real module: the store landed at the tail fallback
site (invokeStatic_0's coll-reduce call_ref $32 — Q1 has two consecutive
$coll nulls there, N2 has one) but NOT at the generic-branch delegation
(call_ref $46). Measured pipeline fact behind that delta: in this
pipeline the allocator post-steps execute exactly ONCE per method
(instrumented entry trace: 2 entries total for seq_reduce, both SSA;
zero run-2-only decision lines fleet-wide in the build log) — the
"second run" of holders 3-5's pin protocols is a faithful-probe
artifact of Probe13's replica, not of spike.Build's generation path.
And at the $46 site the store would have been redundant anyway: $coll is
already null there in N2 (placement nulls it immediately after the
`(next s)` call — verified by direct WAT read of Q1/N2).
Gates on Q1 (evidence: c0-leak-evidence/gate-q1.log):
- Value sanity: PASS 8/8 (500000500000, 1000000, 100000, 75025, 588889,
  0, 500000, 100000), startup clean.
- Ladder: 64 MB exit 134 ×3 Node v24.22.1 and ×3 Node v22.21.0;
  72 MB exit 0. **Threshold unmoved (72 MB, as N2).**
Per the brief's stop rule, the general use-def/set-dominance mechanism
was NOT built.

### Re-derived retainer (fresh WAT + a new discriminator)
Full walk traced from source (clojure/core/protocols.clj in the 1.12.0
jar) + WAT: bench fn (stack-only, no locals) → clojure.core$reduce
2-arity → coll-reduce dispatch → seq-reduce 2-arity (one delegation) →
internal-reduce IChunkedSeq impl (recur loop per chunk) → ArrayChunk
reduce (Java loop per chunk). Every seq-holding local in seq-reduce and
core/reduce that holders 3-5 named is null during the walk in E7
($coll, $coll_5, $f_7, $coll_6, $coll_8 — verified site by site in the
E7 WAT this session). One holder survives every mechanism:
**`$coll_4` in `clojure.core$reduce::invokeStatic` (2-arity)** — set
once from $coll, last read at the copy into $coll_6, **never nulled in
N2, Q1 or E7** (evidence: c0-leak-evidence/wat-corereduce-2ar-q1.txt;
the E7 extract differs only by $coll_6's post-get null). It holds the
head LazySeq in a SUSPENDED frame for the whole walk; the LazySeq's
realization cache roots the entire realised prefix. Sibling: `$coll_5`
in the 3-arity (same copy-chain shape, also never nulled). Why no
mechanism reached it: its last use is a local COPY, not a call argument
(emission pass's shape class excludes it), there is no bytecode clearing
store for that version (placement has nothing to place), and postnull's
single-def/phi/free-point conditions did not admit its model version.
NEW DISCRIMINATOR (bench3, E7-config build, 64 MB, Node 24; evidence:
c0-leak-evidence/isolation-b3q.log): a hand loop holding the head in a
dead local of the WALKING frame completes (manual-hold-head exit 0,
214.4 ms, correct value); the identical walk with the head held by a
SUSPENDED CALLER frame aborts (manual-hold-head-caller exit 134).
Controls intact (range-direct/seq-range/manual-walk/manual-rest exit
0; gate-row/count-map/seq-map exit 134). The binding class is:
**a dead head-holding copy in a suspended dispatch frame whose last use
is a copy, not a call.**
NAMED NEXT UNIT for the coordinator: extend dead-local nulling to
last-use-is-a-copy sites — at the emission layer, holder 5's census
already proves last-use for ANY get; the missing transform is: a
qualifying last-use get that is the direct value of a WasmSetLocal copy
gets a null set of its local appended immediately after that statement
in the enclosing list (first sites: $coll_4 in core$reduce 2-arity,
$coll_5 in the 3-arity, then the count chain's equivalent copy in
core$count). Expected gate: gate (a) flips or the unit returns the next
holder by the same census.

### Alternate B — scoped, premise refuted (feasibility evidence)
B asked for loop-lowering of seq_reduce's step recursion. Evidence:
(1) javap of `clojure.core.protocols$seq_reduce` (clojure-1.12.0.jar):
both invokeStatic overloads are straight-line delegation — seq, classOf
dispatch, one IFn.invoke / InternalReduce.internal_reduce call, areturn;
no goto loop and NO per-step self-recursion exists in this method to
lower. The per-step engine is internal-reduce's IChunkedSeq recur
(already a bytecode loop → already a Wasm (loop) plus ArrayChunk.reduce's
Java loop. (2) Backend: grep of the TeaVM 0.14.1 WasmGC backend sources
finds no return_call / tail-call lowering at all — a scoped lowering
would be new backend machinery (call → return_call for self-tail-calls)
aimed at a recursion that does not exist in the target method. B is
therefore NOT the next unit; the copy-site nulling above is. If a
tail-call lowering is ever scoped, its real targets are the protocol
dispatch chains (IFn.invoke wrappers), not seq-reduce.

### Files banked by this holder
- This report (design + results sections).
- The shadow `RegisterAllocator.java` (probe post-step
  `applyProbeClearing` + `resolveProbePairs` + `c0probe` added to
  removeRedundantCopies' skip list; env-gated, inert without
  C0LEAK_PROBE; temporary diagnosis prints removed, javac-verified).
- Evidence: `c0-leak-evidence/gate-q1.log` (8/8 values + ladder),
  `c0-leak-evidence/isolation-b3q.log` (9-row discriminator run),
  `c0-leak-evidence/wat-corereduce-2ar-q1.txt` ($coll_4 site),
  `c0-leak-evidence/wat-seq-reduce-q1.txt` (probe build's invokeStatic_0).
Provenance: tree lane-m/teavm-c0-leak @ b5776bf3 + this session's shadow
on base d510e96d; tools Node v24.22.1 / v22.21.0, JDK 21.0.13, binaryen
132, TeaVM 0.14.1; loads at claim time 1.4-2.1 (all heavy legs claimed in
heavy-legs.txt); times America/New_York, 2026-11-10 21:33-21:57 ET.
G0.2 completion half: NOT PASSED (threshold 72 MB, unchanged). §10 flag:
none — no VM structure added; one shadow class changed.

---

## SEVENTH HOLDER — copy-site dead-local nulling: STEP 0 PROBE (2026-11-10, from ~21:59 ET)

### Inherited pin re-derived (phantom doctrine)
- Lane report + holder-6 evidence read firsthand. Retainer WAT
  (c0-leak-evidence/wat-corereduce-2ar-q1.txt) re-read: in
  `clojure.core$reduce::invokeStatic` (2-arity), `$coll_4` is set once
  from `$coll`; reads: copy to `$7`, `ref.is_null` + class struct.get
  inside the dispatch block, copy to `$8` (a branch that exits the
  function via `br $block2`), `classOf` for the cached-class store, and
  finally the copy into `$coll_6` — after which NO read of `$coll_4`
  exists in the function. Nulling immediately after the `$coll_6` copy
  is therefore after the last use on the only path that reaches it;
  paths that exit earlier never reach the store and don't need it
  (their frames are leaving). N2 module on disk is byte-identical to
  the banked record: out-n2/classes.wasm 12,020,756 B, md5
  8d23e871eeb42e273da16121a264a650 (re-md5'd this session).

### Step 0 — change list (banked BEFORE the probe build, rule 22)
Probe by the most direct sound-enough mechanism: a WAT-level patch of
the N2 module (binaryen 132 wasm-dis / wasm-as round-trip). This
isolates exactly the two named locals with zero compiler changes; if
the ladder/isolation moves, the general mechanism is built at the
emission layer per the brief (holder 5's census framework); if not,
STOP + re-derive.
1. Disassemble out-n2/classes.wasm; extract BOTH
   `clojure.core$reduce` invokeStatic functions; locate $coll_4's
   last-use copy (into $coll_6, 2-arity) and $coll_5's equivalent
   (3-arity) from the actual N2 WAT (not only the Q1 extract).
2. Insert `(local.set $coll_4 (ref.null none))` immediately after the
   $coll_6 copy statement, and the $coll_5 twin after its last-use
   copy. No other edit. Reassemble to out-p1/classes.wasm (+ runtime
   JS copied from out-n2); wasm-validate.
3. Control: an UNPATCHED wasm-dis/wasm-as round-trip module (out-rt)
   run through the same ladder — a round-trip artifact must not be
   misread as a probe result.
4. Measures, in order: (i) value sanity — all 8 bench rows, 1 rep,
   default heap, on the patched module; (ii) heap ladder Node 24:
   64 MB x3, then 72 MB control, then lower rungs if 64 flips;
   (iii) only if the threshold drops below 72 MB or a row flips:
   Node 22 x3 at 64 MB + bench3 isolation (patched out-b3n module,
   same two insertions) + full gates (a)-(e) on the generalized build.
   If NOTHING moves: STOP, bank probe + numbers, re-derive the
   retainer from the patched module's behaviour, return.
Scope limits: probe touches exactly two locals in one method family;
typed null is `(ref.null none)` matching the locals' declared
`(ref null $java.lang.Object)` (same form as every existing clearing
store in this module). Section-10 flag: none.

## SEVENTH HOLDER — RESULTS (2026-11-10 ET)

**Verdict: STEP 0 PROBE UNMOVED — STOP per the brief. No general
mechanism built. Gate (a) NOT passed: 64 MB still aborts. Holder 6's
retainer claim is REFUTED as the binding retainer (banked as a
correction, phantom-defect doctrine), and the stacked two-frame
variant is refuted with it. The re-derived retainer is named below.**

### What was measured
Probe by WAT patch of the N2 module (binaryen 132 wasm-dis/wasm-as
round-trip; the module's three custom sections — name,
teavm.memoryRequirements, teavm.imports — re-attached verbatim after
reassembly, without which the runtime under-sizes linear memory).
Insertions, each verified present in the assembled module by
re-disassembly: `(local.set $coll_4 (ref.null none))` immediately
after `(local.set $coll_6 (local.get $coll_4))` in
`clojure.core$reduce::invokeStatic` (2-arity), and
`(local.set $coll_5 (ref.null none))` after
`(local.set $coll_8 (local.get $coll_5))` in the 3-arity.
CONTROL: an unpatched round-trip module (out-rt) reproduces N2
exactly — value 500000500000, 64 MB exit 134, 72 MB exit 0 — so the
round-trip is faithful and the probe numbers are the patch's.
Patched module (out-p1, 11,787,802 B with customs, md5
a05d4ff669b544609ca823857d953af7): value-equality PASS 8/8
(500000500000, 1000000, 100000, 75025, 588889, 0, 500000, 100000);
ladder Node 24: 64 MB exit 134 x3, 66 MB exit 134 x2, completes
72 MB; Node 22: 64 MB exit 134 x3. Threshold IDENTICAL to N2 (72 MB).
Fine ladder at the noisy 68 MB rung: patched 0/0 vs RT-control 0/134
— any effect is <= ~2 MB, inside rep noise, zero at 66/64.
Isolation on the identically patched bench3 module (out-b3p):
gate-row/count-map/seq-map exit 134; range-direct/seq-range/
manual-walk/manual-rest exit 0 — no flips. (The two hold-head
discriminator rows do not exist in the N2-config bench3 binary —
"unknown workload", exit 1; they live only in holder 6's E7-config
build. Not a probe artifact.)
Evidence: c0-leak-evidence/probe-p1-gate.log,
c0-leak-evidence/isolation-b3p.log.

### Stacked probe (the re-derivation's own test — also UNMOVED)
Hypothesis: the prefix is rooted redundantly at TWO stacked dispatch
frames — core$reduce's $coll_4 (nulled only in this probe) and
seq_reduce's $coll_5, the (next s) tail held as the internal-reduce
call argument (nulled only in holder 5's E7, where $coll_4 was never
nulled — its last use is a copy, outside the emission shape). No
prior build had ever nulled both. Stacked module (out-p2): the two
copy-site nulls PLUS $coll_5 wrapped at the $46 call_ref argument in
holder 5's exact emitted shape (get -> typed-null set inside a
result block). Result: value correct; 64 MB exit 134 x3, 66 MB exit
134 x2. Hypothesis REFUTED: both frames nulled together move 0 MB.

### Re-derived retainer (correction banked)
Holder 6's claim — "$coll_4 is THE surviving retainer; the binding
class is a dead head-holding copy in a suspended dispatch frame" —
dies under this measurement: closing that exact site (WAT-verified),
alone and stacked with the seq_reduce argument holder, changes the
64 MB threshold by 0 MB and flips no isolation row. Provenance:
tree lane-m/teavm-c0-leak @ cf713c52 (inherited pin; N2 module md5
re-verified 8d23e871eeb42e273da16121a264a650); tools Node
v24.22.1/v22.21.0, binaryen 132; fresh modules per arm (out-rt,
out-p1, out-p2, out-b3p), no reused staging.
What the union of ALL builds now proves: every seq-holding local in
the dispatch stack ABOVE internal-reduce has been nulled in at least
one measured build — placement (h3), postnull (h4), emission
argument pass at 15,223 sites (h5), this probe's copy sites, and the
stacked combination — and the threshold has never moved below
72 MB. The binding retainer is therefore NOT a dispatch-frame local.
It lives at or below internal-reduce's step engine: the per-step
call_ref recursion through the step fn (holder 5's layer 2 — zero
`(loop` in seq_reduce; the walk accumulates suspended frames whose
shape no single named local census has yet indicted), or in the
LazySeq realization cache structure itself under V8's WasmGC
old-space accounting. The controls still bound the claim:
manual-walk/manual-rest walk the IDENTICAL seq in ONE frame at
64 MB, so the seq machinery does not inherently retain — the
retention is a property of the library walk's frame structure,
not of any one frame's locals.
NAMED NEXT UNIT for the coordinator: a root-path measurement, not
another nulling pass — a V8 heap snapshot (or --trace-gc-object-stats
/ sampling heap profile) of the patched module at ~60 MB, diffed
against manual-walk's snapshot at the same live size, naming the
retaining path from GC roots to the realised LazySeq prefix. Every
nulling hypothesis so far was derived from WAT shape alone; seven
holders in, the census method has exhausted the dispatch stack.
Until that path is named, further dead-local nulling in this stack
is expected to move 0 MB.
G0.2 completion half: NOT PASSED (threshold 72 MB, unchanged).
Median half: not judged (coordinator's quiet-venue item).
Section-10 flag: none — no code changed in the tree this unit;
the probe lived entirely in WAT patches of built modules under
~/workspace/teavm-work/leak (out-p1, out-p2, out-rt, out-b3p).
Provenance: loads 0.87-1.45 at claim time (all legs claimed in
heavy-legs.txt); times America/New_York, 2026-11-10 21:59-22:1x ET.

---

## EIGHTH HOLDER — ROOT-PATH MEASUREMENT (2026-11-10, from ~22:10 ET)

**RETAINER VERDICT (first, per the brief): the binding retainer is the
REALIZED PREFIX of the (map inc (range)) seq itself — 872,927 boxed
`java.lang.Long`s (34,917,080 B) plus 27,274 chunk triples (LazySeq
1,963,728 B + ChunkedCons 1,745,536 B + ArrayChunk 1,309,152 B) plus
their chunk arrays (`$Array<Object>$Data` 40,010 × 8,911,488 B) —
~50 MB of walk data, ALL of it hanging off ONE root: a single stack
slot. Retainer path (BFS over reversed snapshot edges; all 10 sampled
paths — 4 Long, 3 ArrayChunk, 3 LazySeq — terminate identically):
(GC roots) → (Stack roots) element:19 → ChunkedCons id=7289 →
internal:79 → head LazySeq id=410037 → ($s → ChunkedCons →
$_more_0 → LazySeq) × 27,274 → ArrayChunk.$chunk → $Array →
$Array$Data → element → Long. The slot holds a ChunkedCons (the
REALIZED head, post-seq/sval), not any LazySeq-typed coll/s local
holders 3–7 nulled. That is why the union of nulling builds never
moved the threshold: every nulled local was upstream of, or a
different local than, the one stack slot that roots the chain — and
the chain is singly rooted, so this one slot is the whole leak.**

### Method (what actually worked on this Node/toolchain)
- SUBJECT capture: `node --max-old-space-size=64
  --heapsnapshot-near-heap-limit=3` on the N2 module (md5 re-verified
  `8d23e871eeb42e273da16121a264a650`), Node v24.22.1. One snapshot at
  the heap brink (172,686,534 B file, 2,525,649 nodes, 7,249,535
  edges, total self_size 80.0 MB). Side observation: with near-limit
  snapshotting enabled the run COMPLETED (exit 0, value
  500000500000) — the snapshot's forced major GCs reclaim enough that
  the live set fits; the snapshot is the would-be-abort state.
- WasmGC census representation (found on the snapshot, per the
  brief): WasmGC structs appear as `[object] $<class> (wasm)` nodes
  (self_size = struct size), fields as `property:$<field>` edges,
  array elements as `element:<i>` edges. Census/retainer tooling
  (numpy flat-array parse + reversed-edge BFS) banked in evidence:
  census.py, retainer.py, snapwrap.js, snapafter.js.
- CONTROL captures: near-limit NEVER fires for manual-walk (36–64 MB
  — its WasmGC growth does not trip the JS-heap-based trigger), so
  the control was captured by the v8-module wrapper host instead:
  external-memory-triggered snapshots (ext 5.5/6.5/6.8/7.1 MB, 20-rep
  run) and a timer snapshot 900 ms after main start (guaranteed
  mid-walk). Live heap-stats trace of the control walk (10 ms
  sampling): used_heap ~8 MB flat, external_memory oscillating
  4–7.2 MB — the control's entire walk footprint is ~7 MB.
  WasmGC accounting note: WasmGC objects count under
  `external_memory` in getHeapStatistics, NOT used_heap_size (the
  first wrapper version, keyed on used_heap_size, never fired —
  banked as a method correction in snapwrap.js).

### Census diff (subject brink vs every control capture)
| type | subject @ brink | control (all captures) |
|---|---|---|
| $java.lang.Long (wasm) | 872,927 × 34,917,080 B | 0 |
| $Array<java.lang.Object>$Data (wasm) | 40,010 × 8,911,488 B | 0 |
| $clojure.lang.LazySeq (wasm) | 27,274 × 1,963,728 B | 0 |
| $clojure.lang.ChunkedCons (wasm) | 27,274 × 1,745,536 B | 0 |
| $clojure.lang.ArrayChunk (wasm) | 27,274 × 1,309,152 B | 0 |
| total self_size / nodes | 80.0 MB / 2,525,649 | 10.7–21.6 MB / ~95k |
27,274 chunks × 32 = 872,768 ≈ the Long count: at the brink, ~87% of
the 1M-element seq stands realized AND retained. The subject's own
load-phase staged snapshot (ext 6 MB) is census-identical to the
control (zero walk types) — the walk types are the walk's product,
not baseline. Full CSVs in ~/workspace/teavm-work/leak/snap8/
(subj-census.csv 19 MB; ctrl*.csv ~1.1 MB each); tops banked as
c0-leak-evidence/holder8-census-tops.txt; retainer extract banked as
holder8-retainer-extract.txt; raw snapshots in
~/workspace/teavm-work/leak/snap8/{subj,ctrl,subj-staged,ctrl-nl}/.

### Cheap arms (evidence: holder8-arms.log)
(a) CONTROL FLOOR: manual-walk completes at 48 MB, aborts at
32/24/16 MB (exit 134); manual-rest same floor (48 yes, 32 no).
Subject floor 72 MB → the library walk's excess over the hand walk
is ~24 MB of heap-limit headroom, and the hand walk's own 48 MB
floor against a ~7 MB live footprint says ~41 MB of BOTH rows'
limits is V8 WasmGC accounting overhead (young-gen/external churn),
not live data — named, not chased, per arm (b).
(b) GC-ACCOUNTING PROBE: subject at --max-old-space-size=64 under
--max-semi-space-size=16/64/128, min+max-semi=8,
--scavenger-max-new-space-capacity-mb=8/64, --single-generation,
--semi-space-growth-factor=4, --trace-memory-reducer: exit 134,
ALL of them, no code change. NO flag flips the row → the binding
family is NOT semi-space/GC-scheduling accounting; it is the
reachability measured above. (The snapshot-completion side
observation cuts the other way only for forced-full-GC timing, not
for any flag arm.)

### Fix unit scoped FROM the evidence (next holder)
The chain is singly rooted by one stack slot holding the realized
head ChunkedCons (id=7289) at/below the chunked dispatch. Scope:
(1) IDENTIFY the frame: the candidate set is enumerable in the N2
WAT — frames that hold a ChunkedCons/IChunkedSeq-typed local across
the recursive internal-reduce step (protocols' IChunkedSeq
internal-reduce branch's seq'd local; ChunkedCons's own
internal_reduce/chunked-more path) — discriminate by a WAT-patch
probe in holder-7 style: null the candidate local after its last
use in ONE candidate frame at a time; the probe that collapses the
brink census's Long count (re-run the near-limit snapshot census —
a 1-command discriminator) names the frame. (2) FIX at that frame's
layer (post-call nulling of the realized-head local once the step
call has consumed it, i.e. holder 4's shape applied to the
ChunkedCons-typed local, or loop-lowering of that recur with the
head local overwritten per iteration). Expected gate if the root is
cut: the prefix becomes unreachable as it is consumed, Long census
at the brink collapses to frontier size (~one chunk), and the
64 MB row flips — with the residual floor then set by the ~48 MB
accounting overhead arm (a) measured, which is a separate,
engine-level question the coordinator may scope after.
G0.2 completion half: NOT PASSED (unchanged — this unit is a
measurement; no pipeline code changed). §10 flag: none.
Provenance: tree lane-m/teavm-c0-leak @ 2b608962 (inherited pin);
N2 module md5 8d23e871eeb42e273da16121a264a650 re-verified; tools
Node v24.22.1, binaryen 132 (prior holders), JDK 21.0.13; loads
0.87–1.95 at claim time (heavy leg claimed in heavy-legs.txt);
times America/New_York, 2026-11-10 22:10–22:2x ET.

---

## NINTH HOLDER — cut the single root: STEP 0 ENUMERATION + DESIGN (2026-11-10, from ~22:25 ET)

### Inherited pin re-derived (phantom doctrine)
- Briefs (c0-leak7.md, common.md) + lane report (all 8 holders) +
  holder8 evidence (retainer extract, census tops, census.py) read
  firsthand. N2 module md5 re-verified `8d23e871eeb42e273da16121a264a650`;
  E7 module md5 re-verified `dac70e64939b9b79c915fae89c656aa6`
  (12,085,485 B, holder 5's general emission build).
- KEY RE-DERIVATION: holder 8's census/retainer measurement was taken on
  the **N2** module. On N2 the walk stack holds the realized prefix at
  SEVERAL stack slots (BFS returns the SHORTEST root path per sample —
  all 10 samples terminating at one slot proves that slot is a shortest
  root, not the only root). Holder 5's E7 emission build subsequently
  cut the ChunkedCons-typed argument holders (seq_reduce $coll_5,
  InternalReduce G-dispatcher $gf__seq__8235_8 copy, CollReduce
  G-dispatcher copies, fn__8262 param $1, seq_reduce_0 $coll_2,
  seq_reduce 3-arity $s_5 — each verified firsthand in e7.wat this
  session) — and E7 was never census'd. The brief's Step-0 candidate
  frames (protocols IChunkedSeq branch's seq'd local; ChunkedCons
  chunked-more path) are, on E7, already cut or clean (below). The
  census oracle must therefore run on the **E7 base**, not N2.

### Step 0 — candidate enumeration (N2+E7 WAT read firsthand, this session)
Walk stack for reduce-map-range (bench closure -> core$reduce ->
CollReduce protocol fn + G dispatcher -> CollReduce LazySeq impl
fn__8262 -> seq_reduce -> InternalReduce protocol fn + G dispatcher
fn__8229$G__8224__8238 -> IChunkedSeq impl fn__8270 (loop) ->
ArrayChunk::reduce (loop) -> step fn; per chunk: chunk-next ->
ChunkedCons::chunkedNext/chunkedMore -> LazySeq::seq/sval -> map fn):
- fn__8270 (IChunkedSeq internal-reduce impl): LOOP frame; $1 (s)
  overwritten per iteration at loop top (seq) and bottom (chunk-next);
  $19 (chunk-first) holds only the current chunk across the reduce
  call and is overwritten next iteration. CLEAN — the manual-walk
  shape already. No patch point.
- ChunkedCons::chunkedNext ($1 = chunkedMore result, then seq call)
  and ChunkedCons::more / LazySeq::seq/sval: short frames, do not span
  the walk. EXCLUDED.
- fn__8270's $19 across ArrayChunk::reduce: holder-5-disqualified
  (funcref operand reads $19's vt after the argument) but retention is
  current-chunk only. EXCLUDED.
- seq_reduce (both arities), CollReduce/InternalReduce G dispatchers
  (cached paths), fn__8262::invoke_0, core$reduce::invoke/invoke_0:
  every early-seq local is nulled at/inside its consuming call ON E7
  (verified site by site in e7.wat). CUT ALREADY.
- **SURVIVORS on E7 — exactly two locals, both in core$reduce, both
  the holder-6/7 copy-site class (last use is a local COPY, so the
  emission pass's invocation-argument shape never reaches them, and
  no bytecode clearing store exists for the placement pass):**
  - **A (gate path): `clojure.core$reduce::invokeStatic` (2-arity)
    `$coll_4`** — set from $coll; reads: copy to $7, ref.is_null,
    class struct.get, classOf (cached-class store), copy to $8
    (unreachable branch), and finally copy into $coll_6 — after which
    NO read exists. $coll_6 is nulled inside the coll-reduce
    call_ref $45's argument evaluation (E7 wrap), but $coll_4 itself
    is NEVER nulled/overwritten: it holds the input LazySeq (whose
    realized $s is the head ChunkedCons) across the whole walk.
  - **B (off-gate-path control): `clojure.core$reduce::invokeStatic_0`
    (3-arity) `$coll_5`** — identical shape: last use is the copy into
    $coll_8; never nulled. The 2-arity gate row does not execute this
    function, so B alone must NOT move the gate row; if it does, the
    path trace above is wrong.
  Holder 7 nulled A+B on the **N2** base (unmoved) — but on N2 at
  least four other early holders (above) were still live, so that
  probe could not discriminate A. The union E7 + A has never existed.

### Step 0 — probe plan (WAT patch on the E7 base, holder-7 method)
1. Fresh wasm-dis of out-e7/classes.wasm (binaryen 132); RT control =
   unpatched round-trip (dis->as + the module's three custom sections
   re-attached verbatim); RT must reproduce E7 exactly (value, 64 MB
   exit 134, census Long ~ baseline for E7).
2. Probe A: insert `(local.set $coll_4 (ref.null none))` immediately
   after `(local.set $coll_6 (local.get $coll_4))` in
   core$reduce::invokeStatic. Probe B: twin insertion for $coll_5
   after `(local.set $coll_8 (local.get $coll_5))` in invokeStatic_0.
   Probe A+B: both. Each insertion verified by re-disassembly.
3. Judge each probe by, in order: (i) value sanity — reduce-map-range
   (and all 8 rows for the winning probe) default heap; (ii) plain
   64 MB exit x3, Node 24; (iii) the census oracle — near-limit
   snapshot (--heapsnapshot-near-heap-limit=3, 64 MB, Node 24) +
   census.py: brink Long count ~873k = still rooted; frontier scale
   (~32-1k) = cut. Bank each candidate's verdict.
4. If A (or A+B) collapses the census: Step 1 design (below) is built
   as a full pipeline build and gated (a)-(e) per the brief. If no
   probe moves the census: STOP, bank verdicts, re-derive — the root
   is then not a WAT local in this stack at all (next suspect class:
   the LazySeq $s realization cache rooted from a non-frame slot,
   e.g. a Var/global or the map fn's captured environment).

### Step 1 — design (banked BEFORE the Step-1 build, per the brief)
Form follows candidate A's use pattern: the local's last use is a
COPY, and the long call follows in the same statement list. The fix
is holder 6's named transform at holder 5's layer: extend the
emission pass in the existing `WasmGCMethodGenerator` shadow with a
copy-site shape — for a `WasmSetLocal` statement whose value is a
bare `WasmGetLocal` of local L (or a cast chain over one get of L),
where L qualifies under holder 5's census (every other get of L is
E1/E2-strictly-before this statement; reference-typed + nullable;
no handler read; LOOP VETO: the statement is not inside a loop body
and no other get of L is inside a loop that could re-execute), append
`WasmSetLocal(L, typed null)` immediately after that statement in the
enclosing statement list. Soundness conditions unchanged from the
lane's history: whole-function last use over the emitted tree
(textbook-liveness semantics, strictly-before proof — stock
LivenessAnalyzer stays banned), loop veto, handler reads disqualify,
typed nulls from L's own declared type. Scope: bare-get / cast-chain
copy values only; suspend methods and unsupported-expression methods
skipped whole (holder 5's existing guards). Section-10 flag: none —
no VM structure added; one shadow class extended.
Provenance: tree lane-m/teavm-c0-leak @ a7334d69 (task pin; report
inherited tip 2b608962 + holder-8 section); tools Node v24.22.1 /
v22.21.0, binaryen 132, JDK 21.0.13, TeaVM 0.14.1; load1 2.18-3.71 at
session start; times America/New_York, 2026-11-10 ~22:25-22:3x ET.

## Holder 9 — Step-0 RESULTS (2026-11-10 ~22:31–24:0x ET)

**G0.2 completion half: NOT PASSED.** Every probed build still aborts
at 64 MB (exit 134, Node 24; Node 22 same where run) and every brink
census stays at ~874–883k Longs. No Step-1 pipeline build was made:
the Step-0 discrimination refuted the banked Step-1 design's target
(see §5), and building it would have repeated holders 5–9. The return
is the census-level proof + exact retaining sites + rescoped design,
per the brief's fallback clause.

### 1. Oracle re-based to E7
Holder 8's census was on N2. All holder-9 probes ran on the E7 base
(most-cut build; never census'd before). Round-trip control (binaryen
reassembly + original custom sections): exit 134 ×3 at 64 MB, brink
Long-equivalent count 874,168 — faithful to E7. Working reassembly
flags: binaryen `--enable-gc --enable-reference-types --enable-threads
--enable-bulk-memory --enable-multivalue --enable-sign-ext
--enable-nontrapping-float-to-int --enable-mutable-globals
--enable-exception-handling --enable-tail-call --enable-simd`
(`--all-features` emits modules Node rejects: unknown import kind
0x7e). Binaryen round-trip garbles type names in snapshots
(ChunkedCons 64 B row = `$clojure.core$with_bindings (wasm)`, LazySeq
72 B = `$canon1753 (wasm)`, Long 40 B =
`$VT<clojure.lang.ITransientAssociative> (wasm)`); counts/sizes/field
positions are the discriminators there. Tools in `h9_patch.py`,
`run-h9-step0*.sh` in the work dir.

### 2. Candidate verdicts (E7 base, Node 24, values correct everywhere)
| variant | patch | 64 MB exit | brink Long-equiv |
|---|---|---|---|
| rt | none (control) | 134 ×3 | 874,168 |
| pa | A: core$reduce::invokeStatic (2-arity) $coll_4 null after copy into $coll_6 | 134 ×3 | 882,468 |
| pb | B: invokeStatic_0 (3-arity) $coll_5 null after copy (off-path control) | 134 ×3 | 876,467 |
| pab | A+B | 134 ×3 | 873,988 |
| pt | 4 @caller thunk arg nulls (§3) | 134 ×3 | 882,251 |
| pta | pt + A | 134 ×3 | 882,603 |
Insertions verified by re-disassembly in every variant. A, B and the
thunks are each real holders of the head value; none is the last root.
**A and B are banked as refuted candidates** (copy-site nulling at
core$reduce does not move G0.2), as are the four thunk locals.

### 3. Root enumeration (h9_roots2.py: multi-source reverse BFS from
Long samples → per-(Stack roots)-child forward Long reach)
- N2 (holder 8's snapshot): 11 Long-retaining stack edges, all to 2
  objects: head ChunkedCons ×4 slots, head LazySeq ×7 slots. No heap
  object points to either — stack-only retention.
- pta (most-cut probe): 6 retaining edges to 3 objects, identities
  proven by field drill (h9_edges.py): **LazySeq 7305** (head map
  result; $s → 7303, $fn null/realized) in 3 slots; **ChunkedCons
  7303** (head; chunk = array off=0 end=32) in 1 slot; **ChunkedCons
  7287** in 2 slots — a *dropFirst rewrap of chunk 1*: same backing
  array as 7303's chunk, off=1 end=32, same $_more (LazySeq 2).
  7287 is the `(next coll)` value of the 2-arity reduce entry — the
  actual traversal root. Each of the 3 objects reaches 882,595 Longs.
  Chain linearity re-verified mid-chain: every mid ChunkedCons/LazySeq
  has exactly ONE incoming edge (its chain predecessor).

### 4. Dynamic attribution (CDP inspector, h9_inspect*.mjs, on the
true-name E7 module; chunk identity by drilling $chunk → array →
element[0]'s Long value, so head = first=1n vs current chunk
first=37697n/141217n/362465n at the sampled pauses)
Mid-walk, the ONLY live locals holding head values are the four
@caller thunk argument locals:
- fn__8270::invoke@caller $1 = ChunkedCons(first=1n)
- fn__8229$G__8224__8238::invoke@caller $1 = ChunkedCons(first=1n)
- fn__8262::invoke@caller_0 $1 = LazySeq→CC(first=1n)
- fn__8203$G__8198__8216::invoke@caller_0 $1 = LazySeq→CC(first=1n)
seq_reduce::invokeStatic_0, fn__8262::invoke_0, G8216::invoke_0 and
fn__8270's body hold NO live head locals during the walk (the body
holds the current chunk only; E7's cuts in the dispatcher bodies are
effective). Operand-stack scopes are empty at pauses. Transient
advance-chain frames (LazySeq::force/seq, ChunkedCons::chunkedNext,
chunk_next, map fn) hold current/unrealized objects only.

### 5. The retaining slots are in-flight call ARGUMENT areas — local
nulling is refuted as a mechanism class (the triad)
(i) pt's WAT (wat-scratch/e7-h9-pt.wat, fn__8270::invoke@caller): the
patch is exactly `(local.get $1) (local.set $1 (ref.null none))` as
the call's argument block — the null executes before the call.
(ii) CDP inspector on the pt module mid-walk: the thunk $var1 locals
read NULL.
(iii) The pta heap snapshot nevertheless shows the same frames' stack
areas still holding 7287/7305 as (Stack roots) children, and the
census is unmoved.
Conclusion: the GC-retaining slots are the argument/parameter areas
of the in-flight calls — written by the call itself, rooted for the
callee's whole activation, distinct from the caller's local slots.
No store to a local, before or after the call, can clear them. This
one mechanism explains the lane's entire history: holders 3–9 landed
six WAT-verified nulling mechanisms and none moved the 72 MB
threshold, because all of them targeted local slots. It also fits
holder 8's manual-walk control (48 MB floor): the walk is driven by a
loop in ONE frame whose seq local is overwritten per chunk — no head
value is ever parked as the argument of a long-running call.
Frame-area attribution on pta (slots fingerprinted between
WasmTrustedInstanceData markers; edge names from h9_edges.py):
7287 at stack edges 79 (fn__8270@caller area) and 105
(G8238@caller area); 7303 at edge 114 (seq_reduce area — the
`(seq coll)` outgoing argument); 7305 at edges 116 (seq_reduce
parameter area), 140 (fn__8262@caller area), 164 (G8216@caller
area). core$reduce's frame area is CLEAN on pta (A + the E7 cuts
sufficed there — its copies were local-slot retention, now cut).

### 6. Step 1 — rescoped design (the banked copy-site design is
refuted by §5 and was NOT built)
The fix must change WHAT IS PASSED into the long-running traversal,
not what is stored in locals around it. The head seq currently
crosses five argument boundaries, each parking a copy for the whole
walk: core$reduce → G8216 thunk/body → fn__8262 thunk/body →
seq_reduce → G8238 thunk → fn__8270. Scoped fix, at the
protocols/generator boundary:
(a) Collapse the entry chain for the IChunkedSeq/IReduceInit path:
seq_reduce seq's the coll into a LOCAL of the driving frame and the
chunk loop runs driven from that frame (fn__8270's body already has
the right internal shape — a loop overwriting its coll local); the
G-dispatcher + CollReduce layers must not each re-pass the seq as a
call argument into the next long call. Concretely: a direct
internal-reduce entry from the frame that performed `(seq coll)`,
with dispatch resolved BEFORE the seq'd value is taken, so the
seq'd head lives only in the looping frame's overwritten local.
(b) Generator side: the @caller thunk layer is implicated as the
arg-area writer (thunks are byte-identical in N2 and E7 — holder 5's
pass never covered them); if (a) is done in protocols.cljc, thunk
coverage for the remaining generic paths should still be audited,
but thunk-local nulling (pt) is proven NOT to be a fix and must not
be re-landed as one.
Rejected en route: a `--no-liftoff` discriminator (is arg-area
retention a Liftoff frame-layout artifact?) — TurboFan's eager
compile of the 12 MB module OOM-killed the box twice; abandoned,
not retried. If a future holder revives it, run it on J or with a
stubbed module, not on hatch.
Gates on any fixed build remain (a)–(e) per the brief; none are
claimable from this session.

### Provenance / receipts
Tree: plain copy at task pin lane-m/teavm-c0-leak @ a7334d69 (report
path docs/clojure-runtime/multi-bodied/teavm-compiler/campaign/
c0-leak.md). Modules: E7 out-e7/classes.wasm md5
dac70e64939b9b79c915fae89c656aa6; N2 md5
8d23e871eeb42e273da16121a264a650. Probes in out-h9-{rt,pa,pb,pab,pt,
pta}/; censuses snap9/*-census.csv; snapshots snap9/<variant>/;
inspector logs logs/h9-inspect*.log; WAT wat-scratch/e7-h9-*.wat.
Tools: Node v24.22.1 (/usr/bin/node), v22.21.0 (tools/node22x),
binaryen 132, JDK 21.0.13, TeaVM 0.14.1. Load1 ≤ 3.71 at all heavy
starts (claim in heavy-legs.txt, holder9-step0-probes). Times
America/New_York, 2026-11-10.

## TENTH HOLDER — collapse the argument chain: STEP 0 PROBE (2026-11-10, from ~23:15 ET)

### Inherited pin re-derived (phantom doctrine)
Tree: ~/workspace/teavm-wt/c0-leak @ lane-m/teavm-c0-leak acbecf60
(holder 9's bank). Holder 9 §5/§6 read firsthand: retaining slots are
in-flight call ARGUMENT areas; the head crosses five argument
boundaries (core$reduce → G8216 → fn__8262 → seq_reduce → G8238 →
fn__8270); local nulling refuted as a class. Census baseline to
re-derive on this probe build: holder 9's E7 round-trip control read
874,168 brink Long-equiv at 64 MB, exit 134 ×3 (Node 24).

### Source facts re-derived this session (clojure-1.12.0.jar, javap + protocols.clj)
- ChunkedCons implements ONLY IChunkedSeq — NO IReduceInit, NO
  reduce method (javap, this session). The brief's "call its
  internal-reduce (IReduceInit)" therefore names the InternalReduce
  PROTOCOL path, not a method on the seq: protocols.clj
  extend-protocol InternalReduce, clojure.lang.IChunkedSeq branch —
  the recur loop `(recur (chunk-next s) f ret)` with
  `(.reduce (chunk-first s) f val)` per chunk — is fn__8270's body.
- IChunk itself declares reduce(IFn, Object) — the per-chunk call is
  directly expressible in source.
- Chain at source level: core/reduce → CollReduce dispatch
  (LazySeq/ASeq branch → protocols seq-reduce) → InternalReduce
  dispatch → IChunkedSeq method (fn__8270).

### Step 0 — change list (banked BEFORE the probe build, rule 22)
New bench variant ONLY (work dir src/bench4/bench4.clj; NOT shipped
bench2, NOT library code), built with the tree's current pipeline
(E7 state) via build.sh, mirroring build-b3.sh (HEAP=3g, OPT=2):
1. `gate-row` — control: `(reduce + (map inc (range 1000000)))`.
   Expect 64 MB exit 134 + census ≈874k (re-bases the oracle on
   this build).
2. `call-coll-reduce` — seq into a local, then
   `clojure.core.protocols/coll-reduce s + 0` (skips core$reduce
   only; bisect rung 1).
3. `call-internal-reduce` — seq into a local, then
   `clojure.core.protocols/internal-reduce s + 0` (the brief's
   Step-0 form: skips core$reduce/coll-reduce/seq-reduce; keeps the
   InternalReduce dispatch → fn__8270).
4. `loop-chunk` — the §6 end-state shape in source: seq into the
   driving frame's loop local, chunk loop inline in that frame
   (`(recur (chunk-next s) (.reduce (chunk-first s) + acc))`);
   the head crosses ZERO long-call argument boundaries.
5. `manual-walk` — holder 8's floor control (48 MB class).
All rows must print value 500000500000.
Measures per row: 64 MB exit ×3 Node 24 (+ Node 22 ×3 on gate-row
and any row that exits 0); brink census (holder 8 method:
--heapsnapshot-near-heap-limit=3 at --max-old-space-size=64,
snap8/census.py) on gate-row + each collapsed candidate.
Verdict rule (brief): census collapses and/or 64 MB exits 0 on a
collapsed row → mechanism PROVEN, proceed to Step 1 design note
(inlining policy on the shadowed DefaultInliningStrategy). Nothing
moves on ANY collapsed row → STOP, bank probe, re-derive.
FORBIDDEN observed: no thunk-local nulling; no --no-liftoff on hatch.

### Step 0 — RESULTS (2026-11-10 23:21–23:26 ET; build-b4/out-b4,
module md5 687172e479dc7368b993e3b83b83d8e4, 12,066,511 B, severe 0;
Node v24.22.1 / v22.21.0; load1 ≤ 4.31 at all starts)
All five rows value-correct (500000500000) at default heap.
| row | 64 MB N24 ×3 | 64 MB N22 ×3 | brink Longs |
|---|---|---|---|
| gate-row (stock chain) | 134 ×3 | 134 ×3 | 902,661 |
| call-coll-reduce | 134 ×3 | — | 881,770 |
| call-internal-reduce | 134 ×3 | — | 882,723 |
| loop-chunk | **0 ×3** | **0 ×3** | no snapshot* |
| manual-walk (floor ctl) | 0 ×3 | 0 ×3 | — |
*loop-chunk census runs produced NO heapsnapshot at 64 MB **or at
48 MB** (--heapsnapshot-near-heap-limit=3): the walk never approached
either limit; loop-chunk also exits 0 ×3 at 48 MB. Frontier scale by
absence — the realized prefix is no longer retained at all.
VERDICT — the §6 collapse mechanism is PROVEN, with a sharpening the
coordinator should bank: merely CALLING internal-reduce directly
from the seq'ing frame (call-internal-reduce — the brief's literal
Step-0 form) does NOT collapse anything (134 ×3, census unmoved):
the InternalReduce protocol dispatch (fn__8229$G__8224__8238) still
interposes its own frame between the seq and fn__8270 and parks the
head in its argument area for the whole walk. What collapses is the
§6 END STATE: fn__8270's chunk loop running in the frame that took
the seq, the head living only in that frame's per-chunk-overwritten
loop local (loop-chunk). Any compiler fix must therefore eliminate
EVERY interposed frame on the seq→loop path — including the
protocol-dispatch thunks — not merely shorten the entry chain.
Proceeding to Step 1 per the brief.

### Step 1 — DESIGN NOTE (banked BEFORE the Step-1 build, per brief)
Route: the inlining policy. The campaign's shadowed
DefaultInliningStrategy exists ONLY in the c0-classlib tree
(multi-bodied/teavm/fix/org/teavm/model/optimization/
DefaultInliningStrategy.java, O17a-3 named exception =
isBoxingValueOf, read firsthand this session) — it is NOT in this
lane's tree or the campaign base; Step 1 imports that file into this
tree's fix/ verbatim and extends it there (collation is the
coordinator's; §10 flag: none — an inlining-policy extension of an
existing shadow, as the brief states).
Named chain (class names from clojure-1.12.0.jar, verified this
session; WAT names are the same strings):
- clojure.core$reduce — invokeStatic, invokeStatic_0 (static entry)
- clojure.core.protocols$fn__8203$G__8198__8216 — CollReduce
  protocol dispatch fn (all invoke arities)
- clojure.core.protocols$fn__8262 — coll-reduce impl (ASeq/LazySeq
  branch → seq-reduce)
- clojure.core.protocols$seq_reduce — seq-reduce (both arities)
- clojure.core.protocols$fn__8229$G__8224__8238 — InternalReduce
  protocol dispatch fn (all invoke arities)
- clojure.core.protocols$fn__8270 — IChunkedSeq internal-reduce
  impl (the chunk loop)
Extension: in tryInline, a named-chain predicate checked FIRST —
before the depth refusal, the onceUsedOnly refusal and the
complexity thresholds — returning an InliningStepImpl without
charging the caller's complexity budget (the set is six small fn
classes; the charge exemption is what "force" means here, mirroring
how O17a-3 bypasses onceUsedOnly for valueOf).
Soundness: (1) Inlining splices callee bodies verbatim at the call
site; instruction and effects order are unchanged by construction.
(2) Dispatch order: the protocol class tests / MethodImplCache
lookups inside the G-fn bodies still execute in the same order,
strictly BEFORE fn__8270's loop body runs — dispatch is resolved
before the traversal begins, exactly as §6(a) requires; the seq is
taken where the stock code takes it (inside seq-reduce), and after
full collapse that frame IS the driving frame. (3) No
self-inlining: fn__8270's loop is a compiled recur (intra-method
loop), not a self-call; no named method calls itself; the named
set's call graph is a DAG (reduce → G8216 → fn__8262 → seq_reduce
→ G8238 → fn__8270). IChunk.reduce (ArrayChunk) is NOT in the set.
(4) The known expressibility risk, named in advance: the links
between these classes are IFn.invoke interface calls, and the
G-fns select the impl through a runtime MethodImplCache field.
TeaVM's Inlining consults the strategy only with an already
resolved target MethodReference (strategy interface read firsthand:
tryInline(MethodReference, ProgramReader, InliningContext)); if
devirtualization cannot resolve the cache-dispatched callsites to
the named impls, tryInline is never consulted for them and the
chain survives in WAT — that outcome is the measured form of the
brief's fallback trigger, and the WAT diff is the discriminator.
Code-size cost: measured on the Step-1 build (bench2 module bytes
vs E7's 12,020,764 B) and reported with the gates.
Gates on the Step-1 build: brief (a)–(e) on bench2.

### Step 1 — RESULTS (2026-11-10 23:28–23:35 ET; build-fix1/out-fix1,
BUILD-EXIT 0, severe 0, module 12,153,458 B = E7 +132,694 B / +1.1%)
**G0.2 completion half: NOT PASSED. The inlining route is measured
inexpressible for this chain — this is the brief's fallback return:
probe proof (Step 0, above) + the exact inliner limitation + a
scoped transform design (below). No silent route switch was made.**
- Gate (a): reduce-map-range at 64 MB exit **134 ×3 Node 24,
  134 ×3 Node 22** — FAIL, unchanged.
- Gate (c): all 8 bench2 rows value-equal on the Step-1 build
  (500000500000, 1000000, 100000, 75025, 588889, 0, 500000,
  100000) — the inlining that did occur is correctness-clean.
- Gate (e): brink census on the Step-1 build = **874,244 Longs** —
  the unmoved baseline (~874k), not frontier scale.
- Gates (b)/(d): not claimable on a build failing (a); the WAT
  no-regression surface is unchanged outside the inlined sites
  (chain functions byte-identical in name/shape, see below).
- WAT discriminator (wasm-dis of out-fix1 vs holder 9's E7 WAT):
  the force-inline DID fire where a target is statically resolved —
  call sites of `clojure.core$reduce::invokeStatic` fell 18 → 1
  (inlined into 17 callers; that plus the imported O17a-3 valueOf
  exception is the +132,694 B). Below that entry the chain is
  structurally INTACT: `clojure.core.protocols$fn__8270::invoke`
  remains a standalone function, still reached through its
  invoke@caller thunk; G8216/fn__8262/seq_reduce/G8238 shapes
  unchanged (name/reference counts identical to E7).

### The exact inliner limitation (measured, not asserted)
DefaultInliningStrategy.tryInline is consulted only with a
MethodReference the optimizer has ALREADY resolved for a call site
(strategy source read firsthand). The chain's links below
core$reduce are clojure.lang.IFn.invoke interface calls whose
receivers are (i) protocol-fn singletons reached through Vars and
(ii) inside the protocol fns, an implementation chosen AT RUNTIME
by clojure.lang.MethodImplCache from the argument's class and
invoked through the @caller thunk layer. TeaVM's devirtualization
(ClassInference) cannot narrow those receivers to the named impl
classes — the impl choice is heap data (a cache field), not a
static type — so no resolved target ever reaches tryInline for
G8216 → fn__8262 → seq_reduce → G8238 → fn__8270, and a permission
predicate, however permissive, is never consulted there. The one
statically-resolved link (the direct-linked invokeStatic entry)
inlined cleanly and changed nothing, because the retention lives
entirely below it (holder 9 §5 edges: thunk + seq_reduce areas).

### Scoped transform design (the route Step 1 falls back to)
A bespoke TeaVM model-optimization pass in fix/ (alongside the
existing shadows; a §10 row is the coordinator's call — flagged
here), pattern-matched to the one proven shape, NOT a general
inliner change:
1. Site: `clojure.core$reduce.invokeStatic` (2-arity) and
   `invokeStatic_0` (3-arity), at the point of the CollReduce
   protocol call. These are statically-resolved, direct-linked
   entry points (proven by the 18→1 inline count).
2. Rewrite: replace the protocol call with an explicit dispatch
   ladder IN THE SAME ORDER the protocol performs it, all tests
   strictly before any traversal effect: (a) coll instanceof
   IReduceInit → the stock `.reduce` call; (b) else seq the coll
   into a local of THIS frame; seq instanceof IChunkedSeq →
   fn__8270.invoke's program spliced INLINE at this site (locals
   renamed; its recur loop becomes a loop in this frame, the seq
   local overwritten per chunk — the loop-chunk shape transplanted
   into core$reduce); (c) else the original protocol call,
   byte-identical fallback (covers ASeq/LazySeq-naive, Iterable,
   nil, map KeySeq/ValSeq branches and any future impl).
   Soundness: branch (b)'s test is exactly InternalReduce's
   dispatch key for fn__8270 (the IChunkedSeq extend-protocol
   branch — unique impl for that interface in protocols.clj), and
   it executes before the loop, so dispatch-before-traversal
   (§6(a)) holds; effects order on every path is stock order.
3. Why this clears the roots: during the walk the only suspended
   frames are the caller's (a direct static boundary — holder 9's
   edge census shows NO retaining edge at the bench→reduce
   boundary once the callee's copies are handed off) and
   core$reduce's own frame, whose seq local is the spliced loop's
   overwritten variable. No @caller thunk and no protocol-fn frame
   is interposed; nothing parks the head in an argument area.
4. Cost/risk, named: IR splicing with correct phi/label handling
   is the holders 3–5 emission battle class — budget a probe-first
   unit: splice into a WAT-patched E7 module first (holder 7/9
   method) to prove the shape at 64 MB BEFORE writing the pass;
   the pass itself is then mechanical. Code-size cost bounded by
   one copy of fn__8270's body (~1.6 KB class) per reduce entry.
The extended DefaultInliningStrategy used for this attempt is
banked as EVIDENCE (c0-leak-evidence/
holder10-DefaultInliningStrategy.java) and was REMOVED from this
tree's fix/ — the lane pipeline is back at the E7 state, so a
future holder does not silently inherit the invokeStatic/valueOf
inlining deltas (the valueOf exception is the classlib lane's item
to collate, not this lane's).

### Provenance / receipts
Tree: ~/workspace/teavm-wt/c0-leak @ lane-m/teavm-c0-leak acbecf60
+ this holder's report/evidence (fix/ restored to E7 state).
Modules: bench4 out-b4/classes.wasm md5
687172e479dc7368b993e3b83b83d8e4 (12,066,511 B); Step-1 bench2
out-fix1/classes.wasm 12,153,458 B (E7: 12,020,764 B). Evidence:
c0-leak-evidence/holder10-{bench4.clj, run-step0.sh, measures.log,
frontier.log, fix1-record.log, DefaultInliningStrategy.java};
work-dir logs h10-*.log; censuses snap10/*-census.csv; WAT
wat-scratch/fix1.wat vs e7-h9.wat. Tools: Node v24.22.1
(/usr/bin/node), v22.21.0 (tools/node22x), binaryen 132,
JDK 21.0.13, TeaVM 0.14.1, Clojure 1.12.0. Load1 ≤ 4.31 at all
heavy starts (claims in heavy-legs.txt: holder10-step0-probe,
holder10-step1-inlining). Times America/New_York, 2026-11-10.
