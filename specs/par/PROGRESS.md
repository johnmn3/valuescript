# PAR — the parallel fused reduce (John t71u item 1) — progress at the pause, 2026-11-24 12:45 PM ET

## Design

Every F1 reducible site — `(reduce F INIT CHAIN)` / `(transduce XF F INIT X)`, the map/filter/remove/keep steps F1
already fuses, every step pure by F1's own purity gate — is lowered (analyzer.vs `par-emit`, called from `f1-walk`)
to one run-time choice. On a worker thread, with one processor, or over a seed that is not a counted collection
(vector / line view) of more than MIN elements, it runs F1's sequential fused loop exactly as before. Otherwise it
runs `vs.core/prog-h-fold-site` (the existing ordered engine): the seed is split (`vs.core/split`), each slice runs
the fused steps into a transient vector on a worker, and F is applied on the caller to the slice outputs in source
order from INIT. F is never run per slice, so no algebra (associativity, identity) is assumed of it and the answer is
the sequential answer for any F. Exceptions are captured per slice and rethrown in order; a `reduced` stops the walk.
`(partition-all n coll)` seeds over a counted coll are realized into a vector of partition-all's own chunks, so
`(reduce merge {} (map chunk-fn (partition-all n lines)))` runs chunk-fn on the workers with no pmap in the source.
MIN is 1 when a step names a program defn (heavy element), else 4095. transduce = `(F (reduce-with-steps F INIT X))`.
Nothing matches a literal program shape: the trigger is F1's AST site analysis plus its purity verdicts.

PAR-HOFDATA: F1's purity gate judged every argument of a clojure.core hof as a fn to be called, so a collection
argument that is a local (a defn's parameter) read "unknown" and e.g. `(defn line-sum [line] (reduce + 0 (map int line)))`
was never a pure step. The data positions (colls, reduce/transduce inits, last of into/sequence/sort) are now judged
as values.

ROW and its DEFER lane (the hand-written 1BRC raw-byte template, `rd-tpl-*`) arm only under `VS_ROW=1`. Switches:
`VS_PAR=0` off, `VS_PAR_TRACE=1` (analyzer println; not visible through `vs compile` on this pair — same as
VS_ROW_TRACE; open).

## Commits (source only) on grok/par-fused-reduce, from 4be2616de

- 7f73008b1 carry pair 13's landed sources (analyzer = apply_rowf1 with the purity fix; PSORT; VS_ROW_TRACE forward)
- 84432a215 PAR (analyzer.vs, vs-wasm-leg switches, specs/par/apply_par.py, probes)
- da1f3034f PAR-HOFDATA
- this report + scripts (specs/par/scripts: land-par.sh, build.sh, run.sh, cg.sh, bench-all.sh)

## Landed on the box (scoped analyzer.vs mint, 6K lineage, core_vars never minted; records check stale 0 doubled 0)

| pair                    | builder          | core             | kernel           | runtime          | speed gate                  |
| ----------------------- | ---------------- | ---------------- | ---------------- | ---------------- | --------------------------- |
| PAR                     | 9a03b5f113d46fef | —                | 533eb891         | 7173432c         | 5.74 s vs 5.56 s, 1.03 PASS |
| PAR + HOFDATA (current) | 2584197d49401e07 | 70ea38df8d1caeed | 533eb89131d4cc57 | 7173432cf1c34fae | 5.43 s vs 5.47 s, 0.99 PASS |

Landed files kept at /workspace/jobs/vol/1brc/wpar/delta/pair (box). (The old branch rebuilt them with its own landing script; -z does not carry it.)

## Measured (box, 8 cores). Calm gate = load1 < 3 at row start. No PAR row passed the calm gate on m5.

ns/row is wall / rows; fold-ms is the program's own MAIN line. Every hash below = cfast's (m5 3499125e058dcd12,
v500k 0dbaefdd9d9be356).

Before (pair 13 builder ef7d4a5d, VS_F6=0 so ROW/arm A are off — the honest general path):

| file  | w | ns/row | fold-ms | load1                 | gate                                              |
| ----- | - | ------ | ------- | --------------------- | ------------------------------------------------- |
| v500k | 1 | 7200   | 3474    | 2.79                  | CALM                                              |
| v500k | 4 | 7094   | 3430    | 2.73                  | CALM                                              |
| m5    | 4 | 6857   | 34069   | 2.96 start / 3.16 end | CALM at start (my analyzer mint was running)      |
| m5    | 1 | 7007   | 34799   | 5.76                  | NOT calm (runner bug, since fixed: rows now SKIP) |

Hand-written PAR expansion of vanilla_stream (probes/proto_par2.vs, internals, pair 13 builder; a prototype, NOT vanilla):
v500k 1w 7252 ns/row (load1 2.83 CALM), 4w 5366 (2.83 CALM; v500k has only 2 chunks of 250,000).

After — PAR pair 9a03b5f1, NOT calm (load1 ~9), same-process-load A/B only:

- vanilla_stream.vs v500k fold-ms: VS_PAR=0 1w 2802 / 4w 1601; PAR 1w 2878 / 4w 1541. Note VS_PAR=0 4w is already
  parallel on this builder with F6 on — not yet explained (F6 producer or F5?). No m5 PAR row was taken.
- par_collatz.vs (n=200,000, load1 5.3–5.9): PAR 1w 34,192 ms, 4w 19,436 ms; VS_PAR=0 4w 34,309 ms. All four answers
  = babashka's (best [156159 382], odd-total 12084762, capped 1000162 via `reduced`, long-ones 324 …).
- par_lines.vs (v500k): answers = babashka's (checksum 287949863 with an order-dependent F, longest-name 26,
  neg-count 43078) at 1w/4w, PAR and not; no speedup on 9a03b5f1 → found the purity gap → PAR-HOFDATA.

After — PAR+HOFDATA pair 2584197d, NOT calm: probes/diag_lines.vs (200k lines, 4w): `(reduce + 0 (map line-sum lines))`
13,583 ms / 0 units spawned (9a03b5f1) → 6,561 ms / 16 units (2584197d). Answers equal.

No bar is claimed. vanilla_stream.vs at m5 is ~7,000 ns/row (honest unarmed) before; PAR at m5 is unmeasured calm.

## Left

1. Calm-gated m5/v500k rows for vanilla_stream (par_van vs seq_van, 1w/4w) and the two probes .
2. Explain the VS_PAR=0 4w parallelism on the PAR pair (which F6/F5 path fires) and make the A/B clean.
3. Scaling is ~1.8–2× on 4 workers where the step allocates (collatz arithmetic too); the per-row costs and allocator
   contention are items 2–4 (line reading, static binding vectors, zero-heap). PAR gives the parallel skeleton.
4. Prefer F6's producer when F has a known combiner (parallel F too); counted ranges as seeds; mapcat/take-while steps
   (F1 kinds); compile-time trace visibility (VS_PAR_TRACE / VS_ROW_TRACE println does not reach `vs compile`).
5. Battery / tests (fold_fusion_test etc.) not run on the PAR pair yet.

## Ported to grok/par-fused-reduce-z (2026-11-24, on claude/zealous-lamport-t99phl @ 6d7de39c9f)

- Commit 7f73008b1 (carry pair 13's landed sources: ROWF1, PSORT, VS_ROW_TRACE) was NOT carried: the
  integration tip already carries the fold lane's work in its own form, and ROW/applier material stays
  behind per the porting order. PAR (84432a215) and PAR-HOFDATA (da1f3034f) cherry-picked on top.
- Conflicts resolved against the tip: f1-walk's tail keeps the tip's structure with the callee renamed
  f1-emit -> par-or-emit; VS_PAR/VS_PAR_TRACE join GUEST_SWITCHES in scripts/mesh-fast (the tip's single
  home for the list) instead of an inline redefinition in scripts/vs-wasm-leg.
- Follow-up (1:40 PM ET): the old branch's VS_ROW=1 gate on rd-hook? is dropped. On the tip rd-hook? is the
  DEFER / byte-row lane, so gating it would turn a landed tip lane off by default; PAR does not need it. Left
  behind as well: specs/par/apply_par.py (no Python) and specs/par/scripts (old-base bench scripts and an
  own-pair landing script; -z landings go through stream 1). The analyzer's PAR header no longer points at
  apply_par.py. 1brc commits 3d618aad00 (4 GiB offsets) and c6c2362dd0 (stale threads.wasm) are already
  ancestors of the tip, so neither is carried.
- Every number above is from the old base's box-local pairs; none is a -z measurement.
- Open, unchanged: calm-gated m5 rows, the VS_PAR=0 4w parallelism explanation, scaling past ~2x.

## Open item: the VS_PAR=0 4w speedup, explained by reading the source (2026-11-24 1:25 PM ET)

vanilla_stream.vs's site is `(reduce merge-stats {} (map fold-chunk (partition-all chunk-lines lines)))` with `lines`
a unit def `(str/split-lines text)` and `text` a unit def `(slurp file)`. That is exactly F6 DIRECT arm A'
(analyzer.vs `f6-direct-a-site`, the F6 DIRECT note above `f6-direct-l2`). With VS_F6 on, A' rewrites the site to
`vs.core/prog-h-fold-site` over LineRange chunks of the text, one fold-engine unit per chunk, so the site is parallel
with or without PAR. The VS_PAR=0 4w row was taken with F6 on, which is why it was already parallel. PAR is not what
fired there. On this program the honest PAR A/B is under VS_F6=0 (VS_ROW unset): F6 then leaves the site as written,
and the only parallel path is PAR's, over `(vec (partition-all n lines))`. The par_collatz / par_lines probes are not
A' shapes (no partition-all over a split-lines def; F is not a unit-def chunk fold), so their VS_PAR=0 rows are
sequential. That matches collatz: VS_PAR=0 4w 34,309 ms against PAR 1w 34,192 ms.

## A/B on one builder, VS_F6=0, VS_ROW unset (2026-11-24, 1:40-1:58 PM ET)

Builder 2584197d49401e07 (the old base's PAR + HOFDATA pair, box-local; NOT a -z build, since a -z builder needs a
stream-1 landing). vanilla_stream.vs was compiled twice on that one builder: seq_van (VS_PAR=0) and par_van (PAR on).
Chunk-lines are 250,000, as in the ladder. Every row started behind the calm gate (load1 < 3 at start; the per-row load1
line was lost with the log). Every hash equals cfast's (m5 3499125e058dcd12, v500k 0dbaefdd9d9be356). fold-ms is the
program's MAIN line.

| file  | w | seq_van fold-ms | par_van fold-ms | split-ms (caller, both) |
| ----- | - | --------------- | --------------- | ----------------------- |
| v500k | 1 | 2731            | 2636            | ~700                    |
| v500k | 4 | 2674            | 1463            | ~700                    |
| m5    | 1 | 27366           | 26314           | ~7000-7400              |
| m5    | 4 | 26644           | 10300           | ~7000-7400              |

- VS_PAR=0 4w equals 1w here (2674 vs 2731; 26644 vs 27366). With F6 off nothing else parallelises the site, which
  confirms that the earlier PAR-off 4w speedup was F6 arm A'.
- PAR 1w costs nothing against seq (1w par ≤ seq on both files).
- Scaling: m5 4w/1w is 2.55× (20 units of 250,000 lines over 4 workers). v500k's 1.80× is bounded by its 2 units,
  since 2 chunks can reach 2× at most. Part of the old "1.8–2×" was the unit count, not the allocator.
- Under VS_F6=0 the caller's split-lines (7 s at m5) is sequential, so whole-run ns/row at m5 4w is about
  (469 + 7393 + 10300) ms / 5M ≈ 3,630 ns/row (phases), against seq's ≈ 6,820. The next lever for this shape is
  the caller split, which F6's A' already avoids. PAR composes with A' only where A' does not take the site.

## On the integration tip's shipped pair — this box (2026-11-24)

Provenance: worktree of grok/par-fused-reduce-z on claude/zealous-lamport-t99phl @ 6d7de39c9f;
compiles by the tree's `bin/vs`; runs by the tree's vs-embed mesh, store off (VS_MESH_FOLD=0);
load1 1.3-10.4 during the runs (correctness and firing evidence, no timing). Inputs: the NK1 set
(v500k sha e1c7fc016af44afe); the pinned set behind 3499125e/0dbaefdd is not on this box.

Why nothing PAR-attributable can fire through these compiles: the -z port is source-only and the
tip's shipped pair was linked from records that predate it — the pre-port analyzer contains no
par-emit and no VS_PAR reader (grep counts 0 / 0 against the tip's src/vs/analyzer.vs). A program
compile runs the pair's builder, so both switch arms below execute the tip's own analyzer; three
of the four probe pairs (lines, diag, matrix) compile byte-identical with VS_PAR on and off.
PAR's firing on a builder that carries the port is the AB seat's A/B above (old-base builder
2584197d, VS_F6=0: PAR-off sequential at 4w, PAR m5 4w 2.55x). Whether par-emit still fires
under the TIP's F1/F2 walks needs a scoped mint of this branch's analyzer — that is the open
item 1 measurement, not a shipped-pair question.

Correctness on the tip's pair (both switch arms, 1 and 4 workers):

- par_collatz (n=200,000) answers the babashka reference exactly (best [156159 382],
  odd-total 12084762, capped 1000162, long-ones 324 (26623 34239 35497 35655 37503) 199449).
- par_lines (NK1 v500k) is arm-identical (checksum 401982383, longest-name 26, neg-count 43487);
  the banked ref-lines figures are for the pinned v500k — the equality is the property.

The tip's own parallel paths, measured with the diag stats atom (specs/par/probes/matrix.vs,
50k elements, 4 workers; answers equal in all arms): +4 spawned per site in both switch arms
for defn-step/vector, core-step/vector and core-step/line-view seeds; +0 in both for the
defn-step/line-view site (line-sum, whose body is a reduce; diag sum-ms ~138,651 in both arms).
So on the shipped pair a VS_PAR-independent path (not A' — these are not partition-all shapes)
parallelises plain reduce sites, and the line-sum shape stays sequential. The VS_F6=0 matrix
arms are queued to name that path.

## The +4 path named (2026-11-24, this box)

The queued arms ran (matrix, VS_F6=0, both VS_PAR arms, 4 workers): every site spawns +0 —
A, C and D lose their +4 the moment F6 is off, and B stays +0. Answers are identical in every
arm. So the VS_PAR-independent path that parallelises plain reduce sites on the shipped pair
is F6 itself (its fold-engine routes over prog-h-fold-site claim the sites before any other
walk; B's defn step, whose body is a reduce, fails F6's purity gate as it would PAR's).
matrix-par-nof6 and matrix-off compile byte-identical — the shipped pair's analyzer has no
par-emit for VS_PAR to switch — while VS_F6=0 changes the wasm against the F6-on build, so
the switch forwarding itself is proven live. Item 2 is closed on both shapes: vanilla's site
is F6 arm A' (AB seat, above); plain reduce sites are F6's engine routes (this section).
What remains open is only whether the ported par-emit fires under the tip's F1/F2 walks on a
builder that carries it — the scoped-mint measurement.

## The scoped mint is blocked by a kernel-export inconsistency in the tip tree (2026-11-24, J)

Provenance: J clone of this branch @ be1e56c84d (tree at ~/vs on j.slaa.us), wasmtime 45.0.1,
wabt 1.0.39 (the atom.broker node_modules copy), python 3.13.3. The scoped analyzer mint ran
clean (mint-records rc=0; records check stale 0, doubled 0 over the minted copy) and linkstream
over the minted records ran rc=0. byform-link then failed in its template bake:
bake-cut assembled the kernel modules from the kernel-port records, and bake/assemble threw
RUN-TRIP form 351, "bake: kernel.hm_cur_init not a kernel export".

Discriminators, all firsthand: the kernel-port records (3,617) are the tip's committed ones —
the mint touched only vs.analyzer records. The shipped kernel.wasm (sha ad3b0e7f423d5238, the
same file on this box and J) does not export hm_cur_init either. The export's source exists:
src/vs/kernel/wasm/hamt.vs:3051 defines (wasm/defn hm_cur_init [root cur] ...) (lane D3,
2026-11-23), and a record records/vs.kernel.wasm.program-runtime/pg_hm_cur_init exists. So
the tip's committed kernel state does not assemble to the kernel its own bake requires. This
is kernel-port territory (out of this lane's scope, and kernel ports are not fast-loop work);
it blocks any scoped pair build on this tree, for any lane minting here, until the kernel
records/assembly are reconciled. The control reading: over unminted records, linkstream
refuses earlier and for the expected reason — 2 stale records, vs.analyzer/f1-call-purity and
vs.analyzer/f1-walk, exactly the two forms the port rewrote (plus doubled f1-walk-top) — which
confirms the mint was the right and sufficient analyzer step.

Item 1's remaining questions (does par-site? accept vanilla's site under the tip's walks;
fold-chunk's verdict with and without the widening) are therefore being taken at the site
analysis itself, in a fast-loop session with the port's delta forms loaded over the tip's
image — verdict-level evidence, no pair required.

## PAR-HOFDATA gated PAR-locally — the redesign (2026-11-24)

The perf-eval verdict (specs/perf-eval/EVAL.md, origin/perf-eval): with every lane switch
off, HOFDATA alone took vanilla's fold from the base builder's 34 ms to 1,541 ms at v500k
(m5 225-395 ms -> 17,949 ms); F1 judged fold-chunk pure, fused it, its emitted form grew
3,129 B -> 255,831 B, arm A' no longer took the site, and vanilla's compile went 20 s ->
192 s. The widening lived in f1-call-purity, the purity inference every consumer shares —
F1's fusion gates, F6's gates, the transient-local fold — so a judging rule written for
PAR's site analysis silently rewired the default path. Attribution there was by elimination
(HOFDATA has no switch); the mechanism is confirmed in the source here: f1-hof-kids-purity
is called from exactly one place, f1-call-purity's pure-core-hof branch.

The fix (this commit, src/vs/analyzer.vs): the widened judging is gated behind a par-wide
atom that only par-site? holds, set around its step loop with the same save/restore pattern
par-inner already uses. With the flag down, f1-call-purity's branch is the pre-HOFDATA call
verbatim — (f1-kids-purity f 1 locals ns <the tip's own hof? expression>) — so every
non-PAR verdict is the tip's own BY CONSTRUCTION, not by re-measurement: fold-chunk is
exactly as pure as the tip judges it, F1 does not fuse it, A' keeps vanilla's site. With
the flag up (only while PAR judges a candidate site's steps), the widened data-position
judging applies, so PAR keeps the reach HOFDATA was written for (a defn step folding over
its own parameter — the line-sum shape). f1-step-pure?'s other callers (F1's gates, F6's)
never hold the flag and are unaffected.

Verification state, honestly: the edited file parses to 1,164 top-level forms (baseline
1,163 + the par-wide def) and the three edited forms read back as intended. Pair-level
verification is owed at stream 1's landing, because this tree currently cannot build a
pair at all (the kernel-export inconsistency above) — the numbers to answer for are the
eval's: default-path vanilla fold and compile wall with the fix must read at the base
builder's rows (34 ms / 20 s class), and PAR's rows under VS_F6=0 must hold where they
fired before. The alternative the eval lane is carrying, pair 2 (HOFDATA reverted whole),
trades the line-sum reach away entirely; this gating keeps it, at the price of one atom
read per purity call.

The session route was attempted for verdict-level evidence and stopped: the dev session's
exec protocol does not surface eval'd forms' results or prints in a readable row (V/T/P/D
records only), (in-ns ...) enters a fresh empty namespace rather than the image's populated
one, and reader-host names the analyzer declares (make-list) do not resolve in eval'd
forms. Three probe drivers' worth of rows are on J (~/par-probe*.log) if stream 1 wants
the archaeology. Item 4 (scaling pricing) rests on the measurements already banked: the
AB seat's one-builder A/B (m5 4w/1w 2.55x over 20 units; v500k's 1.80x is its 2-unit
bound) and the eval's hot-load rows (inconclusive at load1 30-35). No further pricing is
possible from this lane until a pair can be built on this tree.

## Museum claim (2026-11-24, measurement policy t90u)

The bar is the shape museum (bench/museum, catalog specs/museum/README.md): on one builder, with this lane's switch on
and off (`bench/museum/run.sh <tree> --sets lanes --workers "1 4"`), the claimed categories' allocation counts fall, no
other category's count rises, and every probe's hash matches refs.tsv. Times are information only (with load1).
Vanilla is brc_plain, one exhibit; the 113 / 30 ns/row targets are retired.

Claimed (from the catalog's "should be optimized by" column): **c01** group-by fold (PAR split + merge), **c07**
injest parfusables (PAR across workers for the stateless part), **c08** folds (PAR merge-with), **c13** Rosetta numeric
(mandelbrot only). Switch: VS_PAR. PAR's first-class effect is at 4 workers; at 1 worker its counts must not rise.

Next gap claim: **c20 lazy-chain fusion**. Analysis: deforestation over infinite sources (iterate / range / cycle as
generators, take as a counter), so F1 sees a finite fused loop and PAR can split it by index; c20's iterate_chain is
the first probe.

## Integration-tip verification on shipped pair (2026-11-29, box)

Provenance: branch `grok/par-fused-reduce-z` merged with `origin/claude/zealous-lamport-t99phl` (`1d444569dd`); shipped builder (`records.py check`: `definitions 18634 · stale 0 · doubled 0 · untagged 0 · unpriced 0`).

1. **Probes (`par_collatz`, `par_lines`, `diag_lines`):**
   - `par_collatz.vs` (`n=200000`): answers exact across all arms; `VS_PAR=1 1w fold-ms 29,347 -> 4w 13,927` (2.10x speedup), `VS_PAR=0 1w 45,436 / 4w 108,221`.
   - `par_lines.vs` (`v500k`): identical output across all arms (`lines 500000 checksum 33368234 longest-name 26 neg-count 43595`).
   - `diag_lines.vs` (`4w`): `VS_PAR=1` spawns `stats2 [16 0]` (`sum-ms 54,738`); `VS_PAR=0` spawns `stats2 [0 0]` (`sum-ms 69,014`).
2. **16-chunk scaling on `specs/fold-fix/probes/vanilla_stream.vs` (`m5`, chunk `312500`, `VS_ROW` unset, `cfast` `1574a5dda1af652f...`):**
   - `VS_F6=0, VS_PAR=1`: `1w fold-ms 53,196 (load1 23.80)` -> `4w fold-ms 19,187 (load1 16.96)` (**2.77x** speedup), both match `cfast`.
   - `VS_F6=0, VS_PAR=0`: `1w fold-ms 52,237 (load1 14.28)` -> `4w fold-ms 55,148 (load1 13.53)` (**0.95x**, sequential), both match `cfast`.
   - `VS_F6` unset (default F6 arm A'): `VS_PAR=1 4w fold-ms 13,568 (load1 12.37)`, `VS_PAR=0 4w fold-ms 13,886 (load1 10.42)`, both match `cfast`.
3. **`v500k` (`250000` chunk, `cfast` `5876a4408aec023a...`):**
   - `VS_F6=0, VS_PAR=1`: `1w fold-ms 3,930 (load1 8.21)` -> `4w fold-ms 2,331 (load1 7.99)` (**1.69x** over 2 chunks).
   - `VS_F6=0, VS_PAR=0`: `1w fold-ms 3,696 (load1 7.99)` -> `4w fold-ms 3,881 (load1 7.53)`.
   - `VS_F6` unset: `VS_PAR=1 4w fold-ms 2,510 (load1 7.33)`, `VS_PAR=0 4w fold-ms 2,405 (load1 7.30)`.
4. **Compile wall (`VS_COMPILE_CACHE=0`, `vanilla_stream.vs`):** `VS_PAR=1` 12559 ms vs `VS_PAR=0` 9552 ms.

## Calm-gated and noted-load verification (2026-11-30, box)

Provenance: `grok/par-fused-reduce-z` @ `acc87a7155`; builder = this tree's `src/vs/kernel/wasm/valuescript.wasm` (`f7a16406d0478f27…`). `VALUESCRIPT_PATH` unset. `VS_ENGINE=wasmtime`. `VS_ROW` unset. Hashes are SHA-256 of the `{…}` map line plus the `stations=N` line (no MAIN). cfast on this box's files: v500k `5876a4408aec023a…`, m5 `1574a5dda1af652f…`. Every vanilla row below is IDENTICAL to cfast.

Calm gate used for the short rows was load1 ≤ 4.50 at start, relative to this box's idle band of 3.3–3.8. After 01:19 ET a teavm G01 session 3 held the box at load1 9–17, so the remaining m5 16-chunk rows, default-F6 confirmations, and probes were taken with load noted rather than skipped.

1. **Honest PAR A/B (`vanilla_stream.vs`, `VS_F6=0`, chunk 250000 / 312500):**

   | file  | PAR | w | fold-ms | wall-ms | ns/row | load1 start→end | gate | hash16           |
   | ----- | --- | - | ------- | ------- | ------ | --------------- | ---- | ---------------- |
   | v500k | 0   | 1 | 3520    | 3652    | 7304   | 4.38→4.35       | CALM | 5876a4408aec023a |
   | v500k | 0   | 4 | 3593    | 3688    | 7376   | 4.35→4.80       | CALM | 5876a4408aec023a |
   | v500k | 1   | 1 | 3594    | 3716    | 7432   | 4.14→4.05       | CALM | 5876a4408aec023a |
   | v500k | 1   | 4 | 2392    | 2491    | 4982   | 4.05→4.05       | CALM | 5876a4408aec023a |
   | m5    | 0   | 1 | 38908   | 39078   | 7816   | 4.05→4.82       | CALM | 1574a5dda1af652f |
   | m5    | 0   | 4 | 51491   | 51959   | 10392  | 13.46→12.34     | noted | 1574a5dda1af652f |
   | m5    | 1   | 1 | 37617   | 37953   | 7591   | 12.34→9.75      | noted | 1574a5dda1af652f |
   | m5    | 1   | 4 | 20559   | 20746   | 4149   | 9.75→12.17      | noted | 1574a5dda1af652f |

   v500k (2 units) PAR 1w→4w **1.50x** under the calm gate. m5 16-chunk PAR 1w→4w **1.83x** (37617/20559) with load1 9.75–12.17. VS_PAR=0 4w is sequential (calm v500k 3593 vs 3520; noted m5 51491 is slower than the calm 1w 38908, load 13.46).

2. **Default F6 confirmatory 4w** (F6 DIRECT arm A' is already parallel; PAR is not the firing path). Noted load 11.99–12.56. v500k: PAR=0 fold-ms 2260 / PAR=1 2171. m5: PAR=0 14448 / PAR=1 19237 (PAR=1 slower at this load; not a PAR claim).

3. **Probes** (noted load 11–17; answers exact on every arm):
   - `par_collatz.vs` (n=200000): `best [156159 382]`, `odd-total 12084762`, `capped 1000162`, `long-ones 324 (26623 34239 35497 35655 37503) 199449`. VS_PAR=0: 1w 27720 / 4w 29351 (no speedup). VS_PAR=1: 1w 34003 / 4w 19058 (**1.78x**).
   - `par_lines.vs` (this box's v500k.txt): `lines 500000 checksum 33368234 longest-name 26 neg-count 43595` on all four arms (independent check agrees; committed `ref-lines-v500k.txt` is from a different file). Timings at load1 12–17 are noisy and are not a scaling claim: VS_PAR=0 1w 65076 / 4w 43138; VS_PAR=1 1w 67083 / 4w 53459.

4. **Compile wall** (`VS_COMPILE_CACHE=0`, load1 ~5–6): vanilla_stream VS_PAR=0 / VS_F6=0 32320 ms, VS_PAR=1 / VS_F6=0 36157 ms; default-F6 33676 / 39107; par_collatz 39719 / 50848; par_lines 33792 / 40246.

5. **Tests:** `test/vs/fold_par_test.vs` on this tree's builder (`VS_ENGINE=wasmtime`, `VALUESCRIPT_PATH` unset): `VS_PAR=1` 78 passed, 0 failed (`VS-TEST: files=1 pass=1 fail=0 walled=0`, load1 14.01); `VS_PAR=0` 78 passed, 0 failed (load1 12.96).
