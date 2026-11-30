# ZH (zero-heap, item 4) — progress report, paused 2026-11-24 12:55 PM ET

Paused at John's 12:44 PM ET order. Source on `grok/zero-heap`; design and sources are in `README.md` beside this file.

## The goose method (sources)

Goose, Wouter van Oortmerssen's language (https://github.com/aardappel/goose). It has no heap, no GC and no refcounts.

- Every dynamic value is owned by one variable and lives on one of N compiler-assigned bump-pointer _data stacks_.
- At most one growable value sits on top of each stack, so growth is in place and nothing moves.
- Scope exit frees with one store.
- Results are built at their destination.

Sources: spec §1.2–1.3 (https://aardappel.github.io/goose/docs/goose_spec.html), the C++/Rust translation guide
(github docs/) and the prior-art survey (https://aardappel.github.io/goose/docs/design/prior_art.html). Not MIT's
Goose (the Go-to-Coq verifier).

## Built and landed

The ownership half: an owned, linear reduce / reduce-kv accumulator is updated in place. This is the analyzer pass
`zh_block.vs`, which runs after F5 and before F1. It rewrites such a fold to
`(persistent! (reduce F! (transient INIT) C))`, found by AST linearity analysis with no shape matching. `VS_ZH=0`
turns it off.

- Landing: a scoped analyzer mint (10150 definitions, stale 0, doubled 0) on pair 13 (kernel 533eb891, runtime
  7173432c) gave builder **666b24d87d44c51e** and core **79b02df73a53e305**.
- Land speed gate: 5.76 s vs 5.63 s, ratio 1.02 (tolerance 1.034), PASS.
- Banked at `/workspace/jobs/vol/1brc/wzh/delta/pair`.

## Measured (box; heap counts are vs.memstat lap! blocks; load1 shown; NOT calm unless stated)

Allocation probes, 200k rows, 1 worker. All result hashes are equal between ZH on and off:

| probe (as written)                 | VS_ZH=0 allocs / bytes    | ZH on allocs / bytes    | hand transient twin     |
| ---------------------------------- | ------------------------- | ----------------------- | ----------------------- |
| freq_p `(update m k (fnil inc 0))` | 9,253,545 / 1,886,513,664 | 6,408,845 / 412,024,000 | 3,808,844 / 245,623,680 |
| vec_p `(conj v x)`                 | 1,113,173 / 300,457,824   | 630,093 / 71,214,688    | 630,093 / 71,214,688    |
| merge_p reduce-kv merge            | 643,276 / 170,262,080     | 355,731 / 60,101,888    | 355,731 / 60,101,632    |

- Load during these rows was 3.4–8.9. ms are not bar numbers: freq_p took 11,085 ms off and 5,388 ms on.
- sem_q (transient semantics) printed the same output with ZH on and off.

PLAIN `vanilla_stream.vs` (922d1f63a), m5. Hashes equal cfast's (3499125e058dcd12) in every row:

- ROW armed (2 `__row-run`, 2 `__zh` names): fold allocs 24,299 with ZH on vs 23,686 off (+613, +120 KB).
  - Calm rows at load1 2.98 (12:10 PM ET): m5 60 ns/row at 1w and 34 at 4w; v500k 294 and 286.
  - The ZH-off calm rows were not run (calm gate not reached; load 4.5–8).
- ROW off (VS_F6=0), the general path, at load1 5.1–5.6: fold allocs 43,400,002 with ZH on vs 43,556,283 off
  (−0.36%); 7,168 vs 7,302 ns/row at 1w.
  - Vanilla's per-row cost is substring and vector building (items 2 and 3). The merge ZH rewrites is a tiny share.

Battery (pair7-battery-linux.sh, same pair): **17/26 with ZH on vs 18/26 with VS_ZH=0. NOT green.**

- 8 rows fail with ZH off too: they are pre-existing on pair 13, whose battery had never been run.
- One regression with ZH on: `file_range_test.vs` and `idiomatic_1brc_fold.vs` fail to **compile** (rc=75, log tail
  `X 2 0 <n> rem`). The idiomatic_fold row is blank. With ZH off, file_range is 37/1 and idiomatic_fold runs.
- Logs: `wzh/delta/battery-zh1/`, `wzh/delta/logs/driver.log`.

## Left

1. Fix the rc=75 compile regression at its producer (the ZH rewrite of a site in file_range_test / idiomatic fold),
   then re-run the battery to the 18/26 control or better.
2. Calm-gate rows for vanilla with ZH off. A heap-count win on vanilla needs items 2 and 3 (per-row substrings and
   vectors).
3. freq_p still makes 2.6M more allocations than its twin: `(fnil inc 0)` is rebuilt per row by the `update`
   rewrite. The fix is to hoist a pure fn argument.
4. Extend to loop/recur accumulators and to update-in / assoc-in.
5. The data-stack / region half (non-escaping values on a bump stack, freed at scope exit) is NOT built. It conflicts
   with memory-model.md's "No arenas" ruling (2026-10-29) and needs John's ruling on rule-12 persistent scratch.

## On the integration branch (grok/zero-heap-z, 2026-11-24 afternoon)

The two commits above were cherry-picked onto claude/zealous-lamport-t99phl 6d7de39c9f7 cleanly, with no records/. On
this branch the pass is source, not an applier: the block is in `src/vs/analyzer.vs` and VS_ZH is in
`scripts/mesh-fast`. apply_zh.py, zh-linux.sh and zh_block.vs are deleted, and no own landing is made.

- **The rc=75 `X … rem` compiles.** The block's cond-arity test called core `rem`, which compiler code cannot call.
  It is now `(= 0 (bit-and (- n 1) 1))`, the analyzer's own parity idiom (lu-let-form). The new loop code halves by
  counting (zh-half), not with quot. This is not verified by a build yet: it needs the stream 1 landing.
- **The fnil rebuild per row.** THE HOIST builds update's constant fn builder once (README).
- **New sites.** loop/recur accumulators and assoc-in / update-in accumulators (README).

## ZH lane verification at the integration tip (2026-11-24, this seat)

Provenance: tree grok/zero-heap-z @ c481425a05b6 over claude/zealous-lamport-t99phl
@ 6d7de39c9f; worktree ~/workspace/1brc-z/zh-wt; scratch probe tree
~/workspace/1brc-z/zh-work/vs. Every claim below was re-derived at this pin.

**Item 1 — the rc=75 `X … rem` compiles: producer found, fix read firsthand.**
The old-base defect re-derives textually: the pre-port block (grok/zero-heap's
zh_block.vs, line 156) had zh-lin-cond call core `rem` — `(= (rem (- n 1) 2) 0)` —
inside compiler code, which cannot call core rem; any linear step under a `cond`
(the two battery programs' folds) tripped the compiler with `X … rem`. On this
branch the same test (analyzer.vs:8983) reads `(= 0 (bit-and (- n 1) 1))` — the
same parity ((n−1) even ⟺ n odd), the analyzer's own idiom; zh-half (9086) counts
pairs instead of calling quot, and zh-tail-cond / zh-loop-site use the same
bit-and parity. A word scan of the whole ZH region (analyzer.vs 8780–9350) finds
no rem / quot / mod call left in compiler code. The branch diff against the tip
is only the ZH block, its eligibility gate and dispatch, the two switch lists,
and this lane's docs/probes — no records. Build-level proof (both programs
compile with VS_ZH on; battery at the control line) is recorded below when the
probe pair exists.

**Item 4 — scoping, as built by c481425a05b6 and read firsthand.**
The port built the two extensions instead of only scoping them; their gates, as
written, are conservative in the same style as the fold sites:

- loop/recur (zh-loop-site, zh-tail, zh-exit): the seed must be an empty
  collection literal bound to a plain name no other binding shadows; every tail
  (through if / if-let / if-some / let / do / cond with a keyword last test) must
  be a recur whose accumulator argument is linear (zh-lin), whose earlier
  arguments only read the accumulator and whose later arguments never name it,
  or an exit — an exit that is the accumulator becomes (persistent! a), an exit
  naming it is wrapped so it reads the persistent value, any other exit passes
  as written. A tail the walk does not recognize leaves the whole loop as
  written.
- assoc-in / update-in (zh-lin-in): only the outer level goes in place —
  (let [t T! k' k] (assoc! t k' INNER)) — with INNER the ordinary persistent
  assoc-in / update-in on (get t k'), or the value / hoisted fn call at one key.
  The path must be a non-empty vector literal; anything else is not a site.
  Both stand or fall by the same evidence as the fold sites: the battery and the
  allocation probes below. The Goose bump-stack / data-stack half remains NOT
  built: it is an arena in VS's terms and conflicts with docs/memory-model.md's
  "No arenas" ruling (2026-10-29); it needs John's ruling and has not been given
  it. Nothing in this lane builds it.

**RULING (John, 2026-11-24 15:16 ET) — the arena is allowed under this
project.** John's words: "We can allow it under this project — the arena must
be built according to these semantics. Fully thread local unless made thread
safe explicitly." This supersedes the closing sentences of the item-4 scoping
above for THIS project; the memory-model ruling stands elsewhere.

Binding semantics for the build:

- The arena is FULLY THREAD-LOCAL by default: per-thread bump state; a value
  allocated in one thread's arena is never reachable from another thread — no
  cross-thread pointers into another thread's arena, ever.
- A thread-safe arena exists only when a site makes it thread-safe
  EXPLICITLY — named / opted-in at the site, in the source, where a reader can
  see it. Nothing is silently shared: no site becomes shared by inference, by
  escaping analysis failing to prove locality, or by a default flipping. An
  unproven site stays thread-local or is not an arena site at all.
- The design (written before any build, on the fast loop like everything
  else) must state: the per-thread bump state's shape and lifetime (scope
  exit frees with one store, per the Goose method), what an explicit
  thread-safe arena costs (synchronization on bump / free, contention under
  the fold's workers) and where it may be requested.

Sequencing: item 1's build-level proof (probe pair → the two compiles →
battery at the ZH-off control line → allocation A/B) stays FIRST and
blocking. The arena is a new item after it, under the same generality rules:
no shape keyed to a literal program, allocation counts first, timings only
behind the calm gate.

## Item 1 — build-level proof COMPLETE on the rebased branch (2026-11-24)

Provenance: tree grok/zero-heap-z @ f4c61039d43 (merge of integration tip
b18c0adf1b9c + the memory-model ruling commit); probe pair built on J
(4 cores) with wasmtime 45.0.1, wabt 1.0.39, node v24.4.1: builder
d569eba85816b462 · core 9f218e056fc18496 · kernel 6cc7602c7d4de711 (the
rebuilt kernel, byte-identical to CP19's kernel leg, linked per John's
pivot until CP19 lands; the merged tree's shipped kernel ad3b0e7f423d5238
still lacks hm_cur_init — byform-link RUN-TRIPs on it, template.log form
351, re-derived firsthand on J). Records settled by session harvest
(stale 0 · doubled 0, 15,427 definitions).

- The two formerly-failing compiles are DEAD: file_range_test.vs and
  idiomatic_1brc_fold.vs compile rc=0 at VS_ZH=1 and VS_ZH=0 (were rc=75,
  the zh-lin-cond rem call; the branch source uses bit-and parity).
- Allocation A/B (one pair, hashes equal on/off, sem_q byte-identical):
  freq_p 3,812,769 on vs 7,257,469 off (−47.5%); vec_p 725,928 on = its
  hand twin exactly (off 1,309,009); merge_p 195,867 on vs twin 195,869
  (off 323,098). Identical numbers on the old base and the rebased pair.
- Vanilla (NK1 inputs, J): all 16 ladder rows hash = cfast (m5
  4ca733e3dfa80073, v500k 9259dd6c5f124c92), ZH on = ZH off on every hash.
- Battery (pair7 consumer battery, this staging): zh0 17/26, zh1 17/26 —
  row-identical EXCEPT fold_par (next section). The other non-passes are
  ZH-independent (pscr_cce_probe stop-at-106=0, hint_census m1 rc=1,
  ctime-v4 rc=1, door absent in this staging, w12-devimg gated off) and
  read the same at ZH off on both bases.

### The fold_par regression — ZH-on-only, deterministic, site named

Battery fold_par-original and fold_par-rewrites: 67 passed / 1 failed at
VS_ZH=0; 66 passed / 2 failed at VS_ZH=1. The extra failure is one
with-redefs row: with fold-chunk redefined to (fn [_] {}), the no-fuse
spelling of (reduce merge-stats {} (pmap fold-chunk (partition-all 64
s1-lines))) answered the full 7-station map — the original fold-chunk
ran — where the rebind requires {} (the JVM Clojure 1.12.0 reading is
banked in the test's own comment). The fused spelling honored the
rebind. Determinism: standalone reruns on the rebased pair read 66/2 at
VS_ZH=1 (2/2) and 67/1 at VS_ZH=0; independent seats report the same
split (every failing run ZH-on, every ZH-off run passing; SBV's battery
69/69 green). The compile of the test file at VS_ZH=1 contains exactly
ONE __zh name: fold-par-test/merge-stats__zh — ZH synthesizes a
transient-step variant of merge-stats (whose body is a reduce-kv over
its second argument with the first as init) for the merge reduce sites.
Status: BLOCKS the SBV+ZH package (coordinator, 2026-11-24 21:11 ET).
Main-perf owns the re-derivation; if it convicts the zh rewrite, the fix
is this lane's, at the producer, ahead of the arena design.

### Corrections banked by this seat

- The inherited probe-pair driver's linkstream call passed the repo root
  as the records root (records.py expects the records dir itself): the
  stream came out empty. Never fired locally (the driver only ever
  queued). Proven shape (pair21.sh): run from inside vs/, `records.py
  linkstream records <stream>`, byform-link with KERNEL_KEYSTREAM=1.
- The fnil hoist did NOT fully close the freq gap: freq_p under ZH is
  3,812,769 allocs vs the hand twin's 2,212,768 (both modes). The residue
  is the per-row fn call of the hoisted (fnil inc 0) through the update
  rewrite — the twin inlines (inc (get m k 0)) and calls no fn. An
  efficacy item (update sites with a literal pure fn argument), not a
  defect: ZH's contract — fewer allocations, identical semantics — holds.

## Museum claims (John, 2026-11-24 19:50 ET)

This lane claims, from the catalog's "should be optimized by" column:

- c01 group-by fold (brc_plain, sales_rollup, log_status) — ZH map +
  entry reuse. Catalog baseline allocs/unit: 42.7 / 396 / 130.
- c08 folds (sum_frequencies, group_merge, reduce_kv) — ZH transient
  accumulators. Baselines: 144 / 79 per unit; reduce_kv at size m is the
  zipmap trap (CP20's, not this lane's).
- c11 accumulators (conj_into, assoc_build, update_in_nested) — ZH
  transients. Baselines: 20 / 40 / 75 per unit.
- c13 sieve only (of Rosetta numeric) — ZH set (disj). Baseline: 48
  allocs/unit.
- c14 Rosetta text (word_freq, anagrams, levenshtein) — ZH frequencies /
  group-by. Baselines per pair: word_freq 486, anagrams 239,
  levenshtein 3,163 (its DP row vector is LIN's part of the row).

The bar, per category on one builder (run.sh --sets lanes --workers
"1 4"): claimed categories' allocation counts fall with VS_ZH on, no
other category's count rises, every probe's hash matches refs.tsv;
times carry load1 as information only. c22's lazy-chain slab traps
(fib_lazy, seq_combinators, lazy_seq_deep) are this lane's discriminator
item: the classification is the deliverable, and the fix is judged on
those probes passing with hash = refs.tsv. Their exhibit pin is main
b14aafbcf9 (the baseline that names the failure); measurement runs on
the integration lineage only.

## Museum claim — second seat's lines (2026-11-24, measurement policy t90u)

The bar is the shape museum (bench/museum, catalog specs/museum/README.md): on one builder, with this lane's switch on
and off (`bench/museum/run.sh <tree> --sets lanes --workers "1 4"`), the claimed categories' allocation counts fall, no
other category's count rises, and every probe's hash matches refs.tsv. Times are information only (with load1).
Vanilla is brc_plain, one exhibit; the 113 / 30 ns/row targets are retired.

Claimed: **c01** (map + entry reuse), **c03** (group-by), **c04** (frequencies), **c08** (transient accumulators),
**c11** accumulators, **c13** (sieve's set), **c14** (frequencies / group-by). Switch: VS_ZH. c22's lazy-chain slab
trap is a known red, fixed by ZH's discriminator.

Next gap claim: **c16 swap! on an unshared atom**. Analysis: LIN with escape analysis: an atom created in a fn and
never passed out is owned, so swap! / reset! become in-place updates of a local (a transient behind it) with no CAS;
the same proof covers c05.

(Merge note, 2026-11-24: the two claim sets above were written by two
seats of this lane in parallel — the first per John's 19:50 ET steer
(c01/c08/c11/c13-sieve/c14, with per-category baselines), the second
adding c03 and c04 and the c16 gap claim. Both stand; the union is the
lane's claim set.)

## The fold_par fix — judgment and re-prove (2026-11-25, successor seat)

**Authorship, plainly:** the fix is the grok seat's commit b032ae7419c
("zero-heap: guard cloned step vars and hoisted builders against runtime
redefinition"). This lane wrote no second fix. This lane's re-derivation
— at its own pin, firsthand, before the fix landed — agreed on the
producer (ZH's rewrite) and the site (the synthesized
`merge-stats__zh` clone at the merge reduce sites), and the dead seat's
switch probes named the hop precisely: pre-fix, with VS_ZH=1, the
wr_probe R5-mergestats row reads false at default switches, **true**
with VS_F6=0, **true** with VS_F1=0, false with VS_PAR=0, false for the
pmap→map variant. The rebind leak at the ZH-rewritten site requires F1
and F6 both active. WAT shape: the zh1 build calls the `merge-stats__zh`
thunk directly (×4) where zh0 applies the combine step as a value
(utility.apply-value-2 ×4).

**What the fix does.** Every var ZH's rewrite consumes by substitution
is registered (`zh-push-var!`): step fns cloned by zh-step, and hoisted
builder heads plus their symbol args. Per unit, the fix emits one
capture def per registered var, `NAME__zhcap = (deref (var NAME))`, and
wraps each rewritten reduce/reduce-kv site and each rewritten loop site
in a guard: if every consumed var's current root is `identical?` to its
capture, the fast (rewritten) form runs; otherwise the ORIGINAL site
runs — for reduce sites with the step replaced by `(deref (var STEP))`,
so F1/F6/PAR cannot capture-freeze the step in the fallback branch
either. Hoisting additionally refuses, statically, any head or argument
carrying the analyzer's own `--vs-redef/` marker (the mark
`with-redefs`/`with-redefs-fn` targets already carry per namespace), and
`zh-const-arg?` refuses marked args.

**Judgment: the fix closes the mechanism, not just the fold_par
shape.** The substitution points in the ZH pass are exactly three —
zh-step clones at reduce/reduce-kv sites, zh-step clones inside loop
bodies, and zh-hoist at update/get sites — and each is covered: clones
are guarded at runtime at their consuming site (the loop guard collects
vars from the whole body walk, so sites nested in a loop body are
covered by the loop's guard with the original loop as fallback), and
hoists are guarded when they occur inside a reduce/loop site and
refused statically everywhere else via the `--vs-redef/` marker.
**One bounded residual, named for the coordinator, not silently
patched:** a hoist at a bare (non-site) position whose builder or
argument var is rebind-targeted only from a *different* namespace
carries no marker in this namespace, so the static refusal cannot see
it and no runtime guard encloses it. That visibility limit is the tip's
own — the analyzer's other redef consumers (the F1 purity gate among
them) consult the same per-namespace marker — so the fix's coverage
matches the discipline the tip itself keeps. If a cross-namespace
rebind of a core builder at a bare update site is ever shown to matter,
the closing move is to give zh-hoist's registration a top-form guard as
well; no evidence names that shape today.

**Re-prove (this seat, firsthand, on the rebuilt pair — builder
b0121fec794f7676 · core 9f218e056fc18496 · kernel 6cc7602c7d4de711;
records after harvest: stale 0 · doubled 0, 15,435 defs, +8 over
pre-fix, exactly the fix's new defns):**

- fold_par_test standalone: VS_ZH=1 **67 passed / 1 failed** (pre-fix
  66/2); VS_ZH=0 67/1. The 1 is `par_spawned-waits-3s` in both modes —
  ZH-independent (it is the pre-fix zh0 battery's 1 as well).
- zh_with_redefs_test (the fix's own regression test): 14/0 with
  VS_ZH=1; 14/0 with VS_ZH=0.
- wr_probe: R5-mergestats **true** with VS_ZH=1 (false pre-fix); all
  rows true in both modes.
- Allocation A/B, hashes equal on/off: freq_p 3,812,771 vs 7,257,471
  (−47.5%); vec_p 725,928 vs 1,309,009 (−44.5%); merge_p 195,874 vs
  323,098 (−39.4%) — the item-1 numbers reproduced on the fixed pair.
- Item-1 compiles (file_range_test, idiomatic_1brc_fold): rc=0 in both
  modes.
- Vanilla, NK1 inputs, all hashes against the cfast references: ZH on
  — m5 1w/4w 4ca733e3dfa80073, v500k 1w/4w 9259dd6c5f124c92; ZH off —
  identical hashes. All 8 rows match.
- Battery (pair7, this staging): zh1 fold_par-original 67/1 and
  fold_par-rewrites 67/1 — back to the control reading; zh0 on the same
  pair and staging reads fold_par 67/1 in both variants as well. The
  remaining non-pass rows are the known ZH-independent set
  (pscr_cce_probe, hint_census m1, ctime-v4, door-absent staging gap,
  w12 gated, ladder env). The zh0 control battery on the same pair and
  staging was still running when this was banked; every row it had
  completed was row-identical to zh1 — ladder (env fail), fold_par
  67/1 ×2, fold_site 30/0, agg_splice 28/0 ×2, pscr_cce_probe
  FORM-OK=7 / stop-at-106=0, pscr_agg-removals 167/0,
  split_lines_contract 92/0, file_range 38/0, file_range_row14 FWD
  lines=0, bytewin_d 126/0 (13 of 26 rows; the hint/idiomatic/canonical
  tail was still running and its diff completes with that run).

**Vehicle notes (staging/env defects, not pair defects).** (1) A zh0
battery launch that inherits a bare PATH dies instantly at every
consumer — `bin/vs` exits 4, "wasmtime absent" — that run is void; the
control battery above was relaunched with PATH set. (2) The pair7
ladder's transform step fails in this staging unless the lane's pyshim
leads PATH (`python3 -I` hides the user-site wasmtime module the
transform falls back to, and the wasm-hosted wat2wasm 1.0.39 chokes on
the 43 MB WAT); the same failure litters every prior seat's J checks
logs (16 TCB-sidecar crashes apiece). The vanilla rows above were run
by repairing that env by hand — same ladder, same built wasms, pyshim
on PATH.

## Arena design (John's project ruling, 2026-11-24 15:16 ET) — design only

The ruling stands verbatim in docs/memory-model.md beside rule 12:
"We can allow it under this project - the arena must be built according
to these semantics. Fully thread local unless made thread safe
explicitly." Rule 12's own block stands unchanged above it: a per-thread
scratch is allowed when it (a) is a `ThreadUnsafe…` global of the wasm
instance, never shared and never published; (b) holds no value and is
never reachable from one; (c) is fully overwritten by each use before
any read; (d) is thrown away by its thread when done, never adopted by
the allocator's lifetime rules or the tally's walk. This design keeps
the arena inside those clauses and inside the ruling.

**Shape.** The arena is a per-thread bump region owned by the ZH pass's
rewritten sites — the second half of zero-heap, after the transient
rewrite. Per wasm thread: one arena state (base, cursor, high-water) in
`ThreadUnsafe…` globals of the instance, mirroring the F5
`vs.ThreadUnsafePscr` precedent. Allocation is a cursor bump: no free
list, no tally entry, no epoch — nothing about an arena block is known
to the allocator, per clause (d) and rule 12's line that anything
needing the tally, the epoch, or a free list is not built. Arena blocks
are laid out exactly as eve blocks (the persistent-scratch shape), so a
value that escapes is *copied in* at the boundary — never adopted, never
referenced in place.

**Confinement (no cross-thread pointers).** A site is arena-eligible
only when the same linearity/escape analysis that licenses the
transient rewrite proves the arena-allocated shapes thread-confined for
the site's activation. Escape happens exactly one way: copy-in at the
site boundary (the `persistent!` move is the existing model — the
transient's contents are copied into counted blocks; the arena cursor
then resets). A future/pmap boundary is an escape point: a value that
crosses to another thread is copied in first. No pointer into another
thread's arena can exist, because no arena address ever becomes a value
word — the same backstop rule 12 keeps for scratch.

**Lifetime and reset.** Arena lifetime is one rewritten site activation
(a reduce / loop-step region). The cursor is saved at site entry and
restored at exit — thrown away whole, per clause (d); reused space is
overwritten by construction before any read, per clause (c); nothing is
zeroed (rule 12: never zero on reuse). If a site activation outgrows
the region, that activation falls back to counted allocation — never a
trap, never a wrap.

**The explicit thread-safe variant.** The default is always
thread-local. Where a site must build shared structure (the PAR combine
shape: per-worker partials merged into one result), the site names the
thread-safe form explicitly — working name `arena/ts`, priced and named
at the site, never inferred: an atomic-bump shared region whose blocks,
once published, are immutable, and which escape by the same copy-in
rule. No other sharing exists.

**Interaction with the rest of ZH.** Arena selection is part of the
same rewrite, so the with-redefs guard/fallback discipline applies
unchanged: the fallback (original) form never touches the arena.
Unprovable confinement means the site is simply not arena-selected —
the transient rewrite remains its treatment.

**First target and open questions.** The first measured target is the
freq_p residue banked earlier in this file (ZH 3,812,771 allocs vs the
hand twin's 2,212,768): per-row update temporaries the transient
rewrite still allocates as counted blocks. Open for the build phase,
named not decided: region sizing (fixed per-thread region vs throwaway
segments — a segment is discarded whole, never adopted); the mesh
worker model's ThreadUnsafe discipline at spawn/join; the price of the
`arena/ts` atomic bump measured against the copy-in cost it replaces.

## Battery tail — the zh0/zh1 full diff on the fixed pair (2026-11-25, successor seat)

The zh0 control battery (VS_ZH=0) on the fixed pair completed
2026-11-25 ~00:55 ET: battery rc=0, verdict consumers this pass 13/26,
skipped none (log battery-fix-zh0b.log on J, staging batt-zh0; the
earlier battery-fix-zh0.log run is VOID — bare PATH, bin/vs exits 4,
the banked vehicle defect; battery-zh1-fix.log is void for the same
reason). The zh1 arm is battery-zh1-fix2.log (13/26, same builder /
core / kernel; its driver log carries three appended passes — the
13/26 pass is the last one).

Row-by-row diff of all 26 consumer rows (driver logs, timestamps
stripped): 25 rows byte-identical. The one differing row, edge_probe,
differs only in a trailing log annotation — zh1 prints
"EDGE fails= 0" in the detail field, zh0 leaves it empty — and its
verdict is the same in both modes: pass 1w=0 4w=0 (expect 64/64).
fold_par-original and fold_par-rewrites read 67/1 in BOTH modes (the
1 = par_spawned-waits-3s, the ZH-independent timing row named in the
re-prove above). No row is worse with VS_ZH=1 than with VS_ZH=0
anywhere in the battery; the 13 non-passing rows are the same
ZH-independent set in both modes. With this diff the re-prove is
complete: the fix changes no battery row, and the item-1 evidence
(alloc A/B, vanilla = cfast) stands reproduced on the fixed pair.

Provenance: pair builder b0121fec794f7676, core 9f218e056fc1, kernel
6cc7602c (CP19 K1); wabt 1.0.39, wasmtime 45.0.1, J (load1 ~4-5
during the runs; rows are pass/fail counts, not timings).

## C22 lazy-chain discriminator — classification (2026-11-25, successor seat)

Method: deaths reproduced on the exhibit tree (~/zh-work/base-vs,
builder a1e26109de831770, pin main b14aafbcf9) through the museum
runner at size m, then bracketed by direct runs on the harness's own
invocation (bin/vs run <probe> <n>, VS_F6=0; route proven at
fib_lazy n=100000: allocs 25,605,215 = the desk 256.05/unit).
Signatures read from the trap output the runner files
(museum-work/fail-<probe>-<n>.err). The slab ceiling is the shipped
module's memory maximum: 32768 pages = 2 GiB (wasm-objdump -x on
base-vs valuescript.wasm). wabt 1.0.39, wasmtime 45.0.1, J.

- **fib_lazy — MEMORY OOM (the lazy-chain mode).** rc 134 at m;
  trap output carries "out of memory". Bracket: passes at 250000
  (allocs 64,321,099), dies at 500000 with the same OOM signature —
  death between 64M and 128M allocations, against the 2 GiB ceiling.
- **seq_combinators — MEMORY OOM.** rc 134 at m, "out of memory"
  present. Passes at 500000 with 208,760,408 allocations — the
  highest passing total measured on any probe tonight, which kills
  any allocation-count-cap theory: the wall is retained BYTES, not
  allocation count. Death bracket (500000, 1000000] units.
- **lazy_seq_deep — MEMORY OOM.** rc 134 at m (baseline row and
  tonight's repro agree), "out of memory" present. Passes at
  500000 (allocs 125,694,630); death bracket (500000, 1000000].
- **reduce_kv — ZIPMAP MODE, not a lazy-chain death.** rc 134 at
  m; NO "out of memory" text; the trap backtrace names
  program/zipmap, called from museum.reduce-kv/run at
  reduce_kv.vs:6 — the probe dies inside its zipmap construction,
  at CP20's array->hash promotion defect, before any reduce-kv
  work runs. It leaves the lazy-chain set and joins the zipmap
  exhibit; nothing about its death is an accumulator finding.
  zipmap_big (the control) shows the identical signature: rc 134,
  program/zipmap in the backtrace, no OOM text.
- **iterate_nth — NOT A TRAP at this pin (correction).** rc 0 at
  m in the Nov 24 baseline row AND in tonight's repro. The c22
  catalog groups it with the failing rows; the rows themselves say
  otherwise. Discriminator: results.tsv baseline row 2026-11-24
  03:31 PM ET rc=0, reproduced 2026-11-25 12:59 AM ET rc=0.
  fib_lazy's iterate half alone reaches 1M — the fib death needs
  the lazy-seq half's retention combined with it.

The three OOM deaths share one shape: a lazy chain consumed once
whose realized prefix stays resident in the slab while the consumer
walks it, so retained bytes grow linearly to the 2 GiB ceiling,
where memory.grow fails and the allocator traps. On the JVM the
same probes stream and pass (their refs.tsv hashes are the JVM
answers). The fix path is this lane's, per the ruling: the
linearity treatment ZH already applies to accumulators, extended
to the singly-consumed lazy spine so walked cells are reclaimed as
the walk passes. Judged on fib_lazy, seq_combinators and
lazy_seq_deep passing at size m with hash = refs.tsv and no other
museum row changing. No fix code is in this classification; the
classification is the deliverable.

## The lazy-spine fix — mechanism proof (2026-11-25, successor seat)

Re-derivation at the exhibit pin (builder a1e26109de831770, tree
~/zh-work/base-vs, pin main b14aafbcf9, VS_F6=0, direct runs
bin/vs run; wabt 1.0.39, wasmtime 45.0.1, J). The banked
classification stands in effect — the three chains die of retained
bytes at the 2 GiB ceiling — but the mechanism is narrower than
"the realized prefix stays resident", and the consumer is
exonerated:

- Live-bytes curves (vs.memstat: per-class live blocks x block
  sizes + class-15 bytes, sampled inside the walk): the
  counter+take chain grows +80 MB per 100k steps (~802 B/step);
  the fib pipeline (filter over take over fib-seq) ~1,000 B per
  fib step (class census at n=250000: 64 B class +2,499,451,
  128 B +624,852, 32 B +311,443 = 249.9 MB retained); the
  partition/interleave/map chain ~1,700 B/step. All dead linear.
  Frees run throughout (~10 blocks/step: replaced LZST states,
  scope-tossed temporaries), but each step's terminal web —
  carrier frame, its atom, the realized LZST state, the cons
  cell, the force and thunk closures — never reaches count zero:
  every web block is held by its predecessor (the tally reads the
  LZSQ edges at slots 0 and 2; the realized state holds the cell;
  the cell's rest holds the next carrier) and the head carrier is
  held by the enclosing scope's allocation log (tally.vs: a block
  an open log notes is kept by that log for every frame inside its
  scope), so the flush's freeing cascade never starts.
- The consumer's shape is not a factor (correction to any
  consumer-side theory): (reduce + chain) and a hand-written loop
  over the same fib chain at n=250000 allocate the same
  (22,827,773 vs 22,578,101) and grow live bytes IDENTICALLY,
  class for class. The bare counter chain passes at n=1000000
  under reduce, a hand loop and nth alike (73.8M / 71.9M / 44.0M
  allocs): it fits under the ceiling; it does not stream. The
  deaths are per-shape web weight x steps, summed over a probe's
  walks inside one fn body.

The fix — ZH's linearity treatment extended to the spine. Where a
lazy pipeline is singly consumed (each carrier forced once, never
touched after the walk passes it), each layer releases the
carrier it has just stepped past: one committed atom write —
reset! of the carrier's atom (slot 2 of the LZSQ frame) to nil —
drops the realized state; the state drops the cons cell; the cell
drops the next carrier's chain hold; the tally flush frees the
web inside its normal lag. A passed carrier is never forced again
(linearity), so the tombstone is unobservable; realize-once holds
for every carrier ahead of the frontier.

Miniature (hand-written releasing pipeline compiled by the base
builder, no analyzer change; probes ~/zh-work/spine/x-rel-fib.vs):
releasing take / filter / walker over the fib chain. At n=250000
the sum is 62506264819512, byte-identical to the plain walk's;
live-bytes plateau at ~3.98 MB (baseline 1.97 MB) against the
plain walk's ~250 MB retained at the same n. At n=1000000 the
plateau holds (~3.96 MB at 150k outputs; the plain walk reads
302 MB there). vs.core/frame-slot-offset and vs.core/lazy-seq?
are callable from program code; reset! on a carrier's atom is a
plain committed write. Next: the same helpers for map /
interleave / partition (lazy_seq_deep's shapes), the
seq_combinators last-use question (its bound chains are read
again by take-last / take 5 — only its final pipeline is a
last-use site), then the analyzer implementation: zh-spine sites
in analyzer.vs under VS_ZH, with the fold fix's guard discipline
(captured vars, original-form fallback).

## 2026-11-25 ~02:20 ET — releasing-pipeline miniature extended: lazy_seq_deep shape proven at 500k and at the bar size 1M; seq_combinators walk attribution

Hand-written releasing variants (same code as the fib miniature, base
builder a1e26109, VS_F6=0, direct bin/vs run):

- lazy_seq_deep shape (r-take over counter; r-partition-3-1 over
  r-take over r-interleave of [(range) (cycle [7 11 13])], both walks
  releasing): at n=500000 the result is [124999750000 93757124970],
  byte-identical to the plain reference at the same size, final
  live-bytes 4,003,621 (plain at 500k retains its webs; at 1M it dies).
  At n=1000000 — the museum's dying size — it completes:
  [499999500000 375014249964], live-bytes flat at ~3.99 MB through both
  walks, final 4,003,621. Walk 1 checks exactly (sum 0..999999).
  Cycle carriers are safe to release: a corrupted cycle would change
  walk 2's sum loudly; it matches the plain computation at 500k and
  the same code path runs at 1M.
- seq_combinators shape with ONLY its final pipeline releasing
  (r-count over r-distinct over r-map over the bound `tagged`; walks 1
  and 3 plain): at n=500000 the result is [104168416654 1000 833338],
  byte-identical to plain. Live-bytes: after walk 1 (plain) 1,375,409,477;
  after walk 2 (releasing) 999,707,301 — the releasing walk added no
  retention of its own. So seq_combinators' wall is walk 1's retention
  (the inline count-of-take-of-map-over-range is a v1 site; the bound
  `mixed` chain is re-read by take-last / take 5 and is NOT linear —
  its retention is semantic, to be measured separately), not the
  distinct/map pipeline.

## 2026-11-25 ~03:35 ET — spine sites fire; two defects found (one mine, one pre-existing)

Mine (fixed): the first spine pair (builder 66a27095b7a2aa2e) failed every
spine site with "Unable to resolve symbol: run__zhsp-rel in this context".
Discriminator (hand files vv/vw on the pair): inside the zh-splice
(do helpers... form), a defn may only reference names defined BEFORE it
(and itself); the site emitted the walker before rel, and the walker
references rel. Fix: zh-sp-use! emits rel first, always; the mutually
recursive mapcat helper pair is merged into one self-recursive
TOP__zhsp-mc. Fixed pair 7a5edcc38df5d4c8: single-site probes exact
(reduce over take over range = 190; count = 20), and the 15-case
correctness vector (every helper: take, take-while, drop, filter, map,
mapcat x2 shapes, partition 3 and 3/2, interleave, concat, distinct,
count over iterate, cycle) is identical with VS_ZH on and off:
[3382 10945 7 7 34 81 4 1 12 24 5 23 3 100 49]. (The partition rows
match this implementation's drop-the-partial-window semantics in both
arms.) Existing machinery re-verified on the pair: freq_p allocs
3,812,788 on vs 7,257,469 with VS_ZH=0, hash identical. NOTE: zh-on?
is on unless VS_ZH="0" exactly.

Pre-existing (NOT mine; named for the coordinator): with the walk forced
into a defn holding (reduce + (map * cs bs)) — a no-init reduce over a
multi-source map — compilation throws ClassCastException
"PersistentVector cannot be cast to Number". Reproduced on the BASE
builder a1e26109 (pin main b14aafbcf9, no spine code) with a fresh
staging (spine/tlb2.vs: the same defn plus a dummy (reduce + 0 [1]) to
force zh-has?). Provenance: tree main b14aafbcf9, builder
a1e26109de831770, fresh repro tlb2.vs on the exhibit tree. The throw is
in the existing zh walk's no-init-reduce path, not in zh-sp code
(zh-sp-site refuses the shape: the map's sources are let-bound symbols).
My zh-has? widening (zh-sp-shape?) initially admitted this shape as a
possible spine site; narrowed so the widening only admits the shapes
zh-sp-site itself handles (a multi-source map coll is excluded), which
restores the pre-existing exposure surface exactly.

## 2026-11-25 ~05:05 ET — the lazy spine, implemented and committed (0c38c722985); the bar met where the walk reaches, two named boundaries

IMPLEMENTATION (branch grok/zero-heap-z @ 0c38c722985, source +
records, stale 0 / doubled 0, 15481 definitions): zh-sp sites in
src/vs/analyzer.vs, VS_ZH-gated, off arm untouched. A terminal walk
(reduce, no-init reduce, count, last) over a pipeline is rewritten to
releasing variants (TOP__zhsp-rel/-take/-take-while/-drop/-filter/
-map/-mc/-part/-interleave/-concat/-distinct/-reduce/-reduce1/
-count/-last) when zh-sp-fresh? proves every layer and the source
fresh: literals, core constructors (range, iterate, cycle, repeat,
repeatedly, list, vec, vector), (lazy-seq …) / (cons …) with a fresh
tail, combinator chains whose sources are all fresh, and calls to
fresh-chain defns (plain single-arity defns whose one body is a
fresh chain; recursion by induction; dynamic / macro / twice-defined
/ redef-marked refused). Each releasing layer, having extracted an
element and the rest, drops the handed seq's realized state with one
committed write — (reset! (vs.core/frame-slot-offset s 2) nil) — so
the tally frees the passed web as consumption advances. The site is
guarded like every zh site (combinator, terminal and producer vars
captured; a rebind routes to the form as written). Two splice laws
were learned by measurement and are now in the code's comments: a
defn inside the splice may only reference names defined before it
(and itself) — rel is emitted first, and mapcat is one self-recursive
helper, not a mutually recursive pair; and zh-on? is on unless
VS_ZH="0" exactly.

PROVEN on the lane probe pair (builder 3bfc97381f1c1bac, core
9f218e056fc18496, kernel CP19 6cc7602c7d4de711), all firsthand:
- correctness: single-site probes exact (reduce over take over range
  = 190, count = 20, both arms); the 15-case vector (every helper,
  incl. partition 3 and 3/2, mapcat over vectors and over ranges,
  interleave of a defn chain with (range), concat, distinct, count
  over iterate, cycle) identical with VS_ZH on and off:
  [3382 10945 7 7 34 81 4 1 12 24 5 23 3 100 49].
- engagement: the same fib walk compiled in direct, let and
  call-nested body positions plateaus at ~4.7 MB live bytes after
  250k steps (vs ~252 MB plain); helper names present in the compiled
  program's name section (run__zhsp-rel/-take/-filter/-reduce).
- item 1 keeps its banked A/B (hashes equal in every row): freq_p
  3,812,788 / 7,257,469; vec_p 725,928 / 1,309,009; merge_p 195,874 /
  323,098 (the merge_p off arm reads 483,494 under VS_F6=0 — the ROW
  switch, not this change; under the banked conditions it reads
  323,098 exactly).
- vanilla NK1 = cfast in both arms (m5 4ca733e3dfa80073, v500k
  9259dd6c5f124c92, at 1 and 4 workers, ZH on and VS_ZH=0).
- fold_par: PASS with VS_ZH on and with VS_ZH=0 (VS_TEST_TIMEOUT
  raised; the 60 s default cap walls the compile on this loaded box
  in both arms — a harness bound, not a failure).
- the hand-written miniature (the design's proof, banked earlier):
  fib chain exact at 250k and 1M in ~4 MB; lazy_seq_deep shape exact
  at 500k and complete at 1M, [499999500000 375014249964], ~4 MB.

BOUNDARY 1 — THE WALK DOES NOT REACH A SITE INSIDE A LITERAL FN
BODY. fib_lazy's and lazy_seq_deep's walks sit inside vector
literals that are their run defns' direct bodies, and there the
rewrite does not engage (compiled name section: 0 zhsp names; live
bytes after the walk ~252 MB, the plain reading). Measured boundary,
all on the pair: a site fires in a direct list body, a let body, a
let init, a vector inside a call, a vector inside a do, and a do
inside a body vector — and does not fire in a vector or map that is
the fn's direct body (sole or among body forms). The same boundary
blocks the EXISTING transient treatment identically (freq-shaped
site in a vector body: 8,160,384 allocs, the untreated reading; in a
do: 3,812,435, the treated reading), so it is a pre-existing
property of the walk pipeline, not a zh-sp defect. It does not yield
to VS_F1=0 or VS_F5=0, and a zh-walk-level normalization (wrapping
the literal body in a do, zh-body-lit-wrap, still in the tree) does
not reach it either — the fn form the walk effectively processes is
not the surface expansion. The mechanism lives in the agg/f6
pipeline's treatment of literal fn bodies; it is stream 1's engine
room, named here with its evidence rather than dug into further from
this lane. When it closes, fib_lazy's and lazy_seq_deep's sites
engage with no further zh-sp change: their shapes are already
admitted and proven in every reachable position. Until then those
two probes reproduce the baseline OOM at size m on this pair, and
the c22 bar is met for them only by the hand-written miniature.

BOUNDARY 2 — seq_combinators HAS NO LINEAR SITE IN ITS CURRENT
TEXT. Its chains are let-bound (a, b, mixed, windows, sums, tagged)
and multiply read: tagged is consumed in full by two walks, mixed's
head is re-read after its full consumption (take 5), so no walk is
singly-consumed and zh-sp-site correctly refuses every one. Its
retention is semantic, not a linearity failure; the mechanism that
could move it is rematerialization (recompute a bound chain at its
last use instead of retaining it), a different treatment, named
here and not widened into silently.

CORRECTION to the 7e9143d019 entry: the ClassCastException on
(reduce + (map * cs bs)) is NOT in the zh walk. It reproduces on the
base builder a1e26109 with VS_ZH=0 (spine/te.vs: the map alone over
vs.memstat call sources throws; spine/td.vs under a reduce throws;
literal-source variants pass). Provenance: pin main b14aafbcf9,
builder a1e26109de831770, ZH off, fresh repros in ~/zh-work/spine.
The defect sits in a default-on walk's handling of map over
non-literal sources; it is named for the coordinator, and zh-sp
neither causes nor widens it (zh-sp-shape? stays narrowed to zh-sp
shapes regardless).
