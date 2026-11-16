# F6 — FOLD/SPLIT: the parallel fold engine over splittable sources

**Area.** U2.2 rows **F6a** (§1a, `macros.vs`: S1–S4 recognition) and **F6c** (§1d, `core.vs`: `split`, the recipe
column, run-time K, `fold`, `par-xf-apply` and `=>>` on the engine, identity seeding, the ordered combine, deopt,
the `pmap-sync` combiner re-pin). Read-only plan at HEAD `11b29751fb3a` on `claude/vs-1brc-o4c` (verified by
`git ls-remote`; U2.1's pair `61a516abcfb768a3` / core `18129d6590733da6` over kernel `1a625b5a` is installed).
Every line number below is a HEAD line I read. The change list's line numbers are at `3605388ae` and have moved:
`prog-h-xf-par-safe?` cited :7839 is **:6741** at HEAD; `par-xf-apply` cited :19982 is **:18905**;
`prog--pmap-sync--3` cited :7487 is **:6269**; `prog-h-par-dispatch` (brief :7311) is **:6078**.

**Read:** `U2.2-CHANGES.md` §1a F6a, §1d F6c, §1e, §2, §3 · the closing brief
(`docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md`) §2.1, §2.5, §2.6, §2.7, §2.8, §2.9, §4 U2.2,
§6 rulings · `HANDOFF.md` · `U2.1-RESULT.md` §1–§5 · the TUP and LV sibling plans (journal) · PLAN.md
(`vs/bench/runs-2026-11-05/cspeed/PLAN.md`) §2.C (F6), §2.D (F5), C-1.0, D-1.1, D-1.3 · `vs/docs/semantics.md`
§Parallel dispatch (:544–583) · `eve/src/eve/thread/fold.cljc` (fold :476, the ten-times rule :17, `chunk-size`
:179, `swap-cost` :244) · vanilla `vs/bench/1brc/vanilla_1brc.vs` · core.vs and macros.vs at the lines cited.

**State of the world the rows land in.** There is **no `fold` in core.vs at HEAD** (grep: no `prog--fold`, no
reducers section). There is **no F6 recognition anywhere**: macros.vs/analyzer.vs contain no S1–S4, no
`^{:combiner}` read, no monoid or lattice proof. What exists today is the L06 auto-par machinery F6 replaces at
these sites: `auto-walk-fold` (macros.vs:3222, F1's fused serial arms), `flush-par-xfs` (:2584) and
`flush-split-merge` (:2712) emitting `pmap-sync` over 1024-chunks, and in core.vs the mesh dispatch
`prog-h-par-dispatch` (:6078), `prog-h-pmap-eager` (:6151), `par-xf-apply` (:18905) dispatching per 1024-chunk
through `prog-h-xf-par-safe?` (:6741). U2.1 already landed the §2.7 dispatch defect fix: PD joins **every**
future of a batch before rethrowing the first exception (core.vs:6098–6117, the `box` loop) — that row of
PLAN §2.C / brief §2.7 is **done**, and F6 inherits it. `rt-unit-end-hold` / `rt-take` exist (declared
core.vs:302; the future's result is held by `rt-unit-end-hold` and taken at the join, :19013) — the partial
crossing the brief §2.7 names is already the dispatch's mechanism. `fold_par_test` **does not exist** at HEAD
(560 test files; the par tests present are `auto_par_fuse_test.vs`, `par_dispatch_drain_test.vs`,
`pmap_release_test.vs`).

## Rows

| id | files / forms at HEAD | design | test | validate_in |
|---|---|---|---|---|
| **F6-0 the K floor, measured first** (decides F6c-2's floor; no source edit) | New bench programs beside `vs/bench/runs-2026-11-06/u2/`; the dispatch under measure is `prog-h-par-dispatch` core.vs:6078 + `prog-h-future-spawn`/`prog-h-future-join` (mesh hooks, end of core.vs, :19010 ff.) | Decision (g2) is operator-answered (brief §6): K = `(max floor (ceil-div N P))`, the floor set by Eve's ten-times-swap rule **as measured**. Eve's rule (eve/thread/fold.cljc:17–22, :171–191): a chunk is worth dispatching when its work ≥ 10 × its swaps' cost, swaps = a fixed per-swap part + a per-carried-element part, both *measured on the pool*, the element's cost measured by running the head. **No banked VS number exists**: U2.0 item 2d measured only `check-scaling` (serial 3,680 / mesh 1,938 ms, ratio 1.9, `U2.0-CHANGES.md:27`); no swap-cost figure for VS's dispatch is in u1/ or u2/. So the plan measures, on the installed pair, before any F6 lane starts: (1) **swap-us analog** — spawn+join round trip of an empty unit through `prog-h-par-dispatch` on the mesh at W = 4, median of a run long enough to time (Eve's own probe runs to 10 ms or 512 descriptors, fold.cljc:212–216); (2) **carry-ns analog** — the same with a partial of vanilla's table size crossing by `rt-unit-end-hold`/`rt-take`, per element carried; (3) **per-row work** — the fused serial loop's ns/row on vanilla at 500k from U2.1's same-box A/B rig (`u2.1/drivers/ab.sh`), not Unit 1's 9,244 ms (U2.1-RESULT §0: not today's box). floor = Eve's `chunk-size` formula shape with these three numbers: the fewest rows whose work ≥ 10 × (swaps × swap-us + carries × carry-ns × rows). The three numbers and the arithmetic are written into U2.2-CHANGES (rule 22) before F6c is written; a floor that comes out ≥ the natural chunk (250k at 500k/4w) is reported as a finding, not silently capped. | The measurement programs' own outputs, banked as logs; the floor restated in U2.2-CHANGES with its inputs | static (measurement, no pair) |
| **F6a-1 S1–S4 recognition** (macros.vs) | New recognition beside `auto-walk-fold` :3222 and CF's canonical form (CF is §1a's first row; F6a reads the `(rt-reduce CTX SRC XF RF INIT)` CF emits). S1's shape is vanilla's site, `vs/bench/1brc/vanilla_1brc.vs:57`: `(reduce merge-stats {} (pmap fold-chunk (partition-all chunk-lines lines)))` with `fold-chunk` :35, `merge-stats` :38. S2: `(reduce ^{:combiner M} F INIT SEED)`; S3: the same reduce at the end of a `->>` chain (the hook's territory, analyzer.vs:3807 ff. — HOOK's row); S4: the associative reducers (PLAN.md:365; the auto-par-fuse phase-4 tree-reduce shape). At HEAD none of these spellings is recognised: `pmap`+`partition-all` reaches F1's arms or the L06 flush, `^{:combiner}` is read nowhere (grep: the only `combiner` in macros.vs is `expand-pmap-sync` :2466). | Recognition is a **site classifier over the canonical form**, not a new walk: when CF's form is a reduce whose RF/INIT/SEED match one of the four shapes *and* F6a-2/F6a-3 supply the legality proof *and* F6a-4 does not exclude it, the site is marked for the engine (a `VS_F6` site in the expansion, read by F6c's dispatch); otherwise the form stays exactly what CF/ARM/ST emit today. S2/S3's `^{:combiner}` is a Q2 hint: it names the combiner, it is **not** the proof (§6: "A Q2 hint. It names the combiner; purity is still proven") — the purity gate is D1's `purity-infer` (macros.vs, exported :86), kept from Unit 1. S1 recognition is by *shape over the site's own defs* (the five vars of F6a-5 resolved in the unit), never by the names `fold-chunk`/`merge-stats` as strings: a user program with the same shape and different names must take the same path, and vanilla with renamed vars is the same S1. Emission goes through the core's mesh dispatch only (PLAN C-1.1: never `thread-future` directly — a closure posted without `vs.thread` is freed under the worker). | `fold_par_test` (new): S1–S4 equal to serial and to the program under `VS_F6=0`; a renamed-var S1 twin fixture takes the engine (name-independence) | probe-pair (pair 3) |
| **F6a-2 the per-key monoid proof — NEEDS F5's rows** (macros.vs) | Consumes F5a's `agg-walk-form` (new, macros.vs — **absent at HEAD**; F5a is §1a, the F5 reader's row). S1's copied bodies: `add-row` vanilla:30–33, `merge-stats` :38–44. | The proof is F5's, not F6's: F5a's P1 recognition proves `fold-chunk`'s inner `(persistent! (reduce add-row (transient {}) (map parse-line lines)))` is a per-key table fold (brief §2.9 step 3), and P2 proves `merge-stats` is a `reduce-kv` merge that **agrees with `add-row` per component** — min, +, max, +count (PLAN.md:369). F6a needs from the F5 reader's rows, exactly: **(i)** a macros-level predicate F6a can call on the site — *is this reduce's inner fold P1 and its outer merge the agreeing P2, yes/no, and under which table mode*; **(ii)** the proof's failure vocabulary (which component disagreed) so F6a's refusal is nameable in `why`; **(iii)** F5a's `no-fuse` marks respected as a veto upstream of F6a (a `no-fuse` P1/P2 site never reaches the engine); **(iv)** the deopt set the proof assumes (integral Double, key past 8,191 B, cap overflow, per-key `+` overflow — brief §2.7) emitted as the site's run-time door, which is F5p/F4's table machinery, not F6c's. Until F5a's predicate exists with that interface, F6a-1's S1 arm cannot be written — this is the row the build order already encodes (F5 in probe pair 2, F6 in pair 3, U2.2-CHANGES §2). The interface (i)–(iv) is an open decision below: no document I read names the predicate. | `fold_par_test`: the S1 fixtures incl. per-key overflow pairs (F6a-2's proof is what makes regrouping legal; its failure is F6c-6's rerun); `pscr_agg_test` (F5a's test) carries the proof itself | probe-pair (pair 3, on pair 2's F5) |
| **F6a-3 the range-lattice proof for `+` / `*`** (macros.vs / analyzer.vs) | New proof beside F6a-1's classifier. Neighbours at HEAD: F3r′'s range proof is the *emitter's* (jit_wasm.vs :4646–4800 at 3605388ae — the emitter reader's row), a different artifact: it proves a binding's interval across recurs for unchecked arithmetic inside a rung. | PLAN.md:368 states the rule exactly: `+` and `*` are legal combiners/reducers **only when every element is a proven Long and no partial sum (product) can overflow**; Doubles refused. The lattice is over the *source's* proven element range composed through the stage set: a `range` source gives its bounds arithmetically; a byte-window/line source gives parse bounds only through F4/F5's doors (parse-tenths' range is a *program* fact, not a lattice fact — S1 does not use this proof, it uses F6a-2's; the lattice serves S2/S4 spellings over proven sources and `reduce +`/`*` over ranges). Where the composed bound cannot prove `|partial| < 2^63` for every slice grouping, the proof fails and the site is not F6 — regrouping an overflowing `+` changes which overflow throws (C-1.0), so a *run-time* overflow in a partial is not a substitute for the proof where the proof was the legality: it is F6c-6's deopt only for the shapes whose legality is the monoid (S1), not for `+`/`*` sites whose legality is this lattice. Keep the two apart in the classifier's output. The proof's element-Long premise rides the door machinery (rt-long?, DOOR's row; an unmarked integral Double must not satisfy it — PLAN D-1.1, TUP's `rt-long?` risk note). | `fold_par_test`: `[-1 MAX 1]` and `[1 MAX -1]` for S2 (both orders, both slice counts); Double `+` refused (takes the serial form, named in `why`) | probe-pair (pair 3) |
| **F6a-4 the early-stop exclusion** (macros.vs) | The classifier's veto, over the stage set ST owns (descriptor kinds at HEAD, core.vs:6688 ff.: 4 take · 8 take-while are the early-stop kinds in the fused set; 19 the fn stage). `=>>`'s per-chunk path today: macros.vs:4596 (`path-thread`/`transducify-thread`), flushed by `flush-par-xfs` :2584. | Brief §2.7, verbatim rule: **no stage can stop early, and the rf cannot return `reduced`** — `take`, `take-while`, `halt-when`, and any rf the analyzer cannot prove `reduced`-free run the **serial fused arm** instead (a slice past the serial stop point would still compute, and purity does not prove it terminates or does not throw). The veto is checked on the *descriptor kinds + the rf's proof*, not on spellings: kind 4/8 in the stage list vetoes; a kind-19 fn stage vetoes unless its fn is a proven-`reduced`-free core fn (the classifier's table, shared with ST's stage set — one table, two readers, named in Collisions). **The one exemption:** `=>>`'s per-chunk `take` is decision (d), operator-answered — kept as an explicit `:per-chunk` recipe (F6c-3), a documented VSv1 parity (`(=>> (range 3000) (take 3))` answers per-chunk, semantics.md:571–574); the exclusion does not apply to it *because the semantics is the per-chunk one*, and the recipe column is what keeps the two apart. The combine's `reduced`-partial check (F6c-6) pins the exclusion at run time even so. | `fold_par_test`: `(transduce (comp (map #(quot 10 %)) (take 3)) + 0 [1 2 3 0 …])` answers the serial value with no exception; an rf returning `reduced` takes the serial arm | probe-pair (pair 3) |
| **F6a-5 var identity for the copied vars** (macros.vs / analyzer.vs) | The five vars whose bodies the S1 rewrite copies: `add-row` vanilla:30, `parse-line` :25, `parse-tenths` :17, `fold-chunk` :35, `merge-stats` :38 (PLAN D-1.3 named `add-row` only; brief §2.7 extends it to all five). At HEAD the analyzer notes defs as it analyzes them (`f1-note-def!`, analyzer.vs:3870–3871's note: a defn of this unit whose body was inferred, unknown when `^:dynamic`/`^:redef`) — the F1 machinery F6a-5 reads; there is **no** site-entry identity check today. | At site entry the expansion checks each copied var's identity against the var whose body was copied (the recorded def the classifier read). A mismatch — as under `with-redefs` — runs the **original form** (brief §2.7; PLAN D-1.3: refuse dynamic or redefined names). The check is emitted *at the site*, in the expansion, against the live var — not a compile-time-only refusal: `with-redefs` is a run-time act, so a compile-time proof cannot see it (the `fold_par_test` fixture redefines at run time). Dynamic or later-redefined names are refused at recognition time instead (the FWD row's refusal rule, §2.8, shared machinery — see Collisions). Cost: five var reads per site entry, once per program run of the site, never per row. | `fold_par_test`: `with-redefs` on each of `add-row`, `fold-chunk`, `merge-stats` runs the original form (and `parse-line`, `parse-tenths` — the brief §4 list names three; the row's rule is all five, the test should cover all five) | probe-pair (pair 3) |
| **F6c-1 `split` per splittable source** (core.vs, new) | New form, beside the engine (below). Sources at HEAD: vectors (`prog--subvec--3` exists), ranges (arithmetic, no form needed), the string leaf and the line view (LV's rows — **LV-0, the view's representation, is undecided in the sibling LV plan**), the file range (U2.4, gated on §6 (A)'s stamp case). No `split` of this kind exists at HEAD (`prog--split-at--2` :5189, `prog--split-with--2` :16376, `prog--splitv-at--2` :16412 are the Clojure spellings, unrelated). | `split` answers W slices of a splittable source (brief §2.7): a vector by `subvec`; a range arithmetically; a string leaf or line view by **line-aligned byte ranges** (each lo aligned forward to a line start; lim where the trailing empty lines begin — PLAN §2.C's seed rule); a file range by byte offsets aligned forward (U2.4's arm — written as a door that refuses until U2.4, not as a stub that answers wrong). A non-splittable source answers one slice (the whole source) — `split` never throws for shape; the *engine's* conditions (F6a) decide whether splitting was legal. Slices are values the workers read where they are (rule 11/12: a stage record is minted per slice, never shared; no scratch crosses a thread). For the view, `split` reads the view's leaf and (lo, lim) — it depends on LV's representation for how the leaf is reached (LV plan's blocks list names this very dependency: "F6c: `split` over a line view … and F6 seeding from the view's leaf (brief §2.8)"). For S1 the seed is the view over `text`'s leaf: §2.8's elision keeps the `lines` var holding the view, and F6 seeds from the view's leaf without walking the var's value. | `fold_par_test` (slice-boundary cases ride the S1–S4 equality rows); `line_view_test`'s split cases are LV's | both (session for the vector/range arms; probe-pair for the view arm) |
| **F6c-2 the run-time K** (core.vs, new — the engine's chunker) | New, inside the engine's dispatch entry; the existing chunkers it must not be confused with: `prog-h-par-slices` :6146 (pmap-sync's `min(n, 4·max(1,W))` slices of `ceil(n/k)`) and pmap's 1024-chunks (`prog--thread-pmap--2` :6243) — both are *other engines'* rules and stay. | K = `(max floor (ceil-div N P))` with N the source's count, P the slice count W the site runs at, floor from **F6-0's measurement** (written into U2.2-CHANGES before this row is coded — the change list's "measured here first" is this dependency, and it is a *plan-time* measurement, not a tuning pass after the fact). K is computed **at run time** from the actual N and W of the call (a 1k file and a 5M file at the same site take different Ks; `available-processors` is read at the call — `prog--available-processors--0` :19034 answers 1 hostless and is rewired by the thread transform on the mesh). The floor is a *constant of the build* once measured (one number in core.vs with its provenance comment), not a per-call measurement — Eve re-measures per pool because its pools vary; VS's dispatch cost is a property of the pair. If F6-0's floor exceeds N for a site, K = N: one slice, which is the W = 1 path by arithmetic, not by a branch. | `fold_par_test`'s 12.0 fixture at 4 workers (byte-for-byte vs `VS_F6=0`) exercises K at small N; the done bar's IDENTICAL rows at 1k/500k/5M exercise it at scale | probe-pair (pair 3) |
| **F6c-3 the recipe column on the descriptor kinds** (core.vs) | `prog-h-xf-par-safe?` **:6741** at HEAD: answers true iff every stage kind ∈ {1 map, 2 filter, 3 remove, 6 keep, 7 mapcat}; a fn transducer (kind 19) or any stateful kind answers false. The kind table it reads: core.vs:6688–6698 — 1 map · 2 filter · 3 remove · 4 take · 5 drop · 6 keep · 7 mapcat · 8 take-while · 9 drop-while · 10 comp's stage list · 11 partition-all · 12 map-indexed · 13 take-nth · 14 interpose · 15 partition-by · 16 dedupe · 17 distinct · 18 keep-indexed · 19 fn stage. Its callers at HEAD: itself the classifier of `par-xf-apply` :18905 (and ST's/CF's expansions read the same notion — Collisions). | The boolean becomes a **column**: each kind carries its recipe as data (brief §2.7, research §5.5) — **stateless** (map, filter, remove, keep, mapcat: today's true set), **split-merge** (dedupe, distinct: per-slice state, one sequential merger — the shape `flush-split-merge` :2712 already emits for `auto-par>>`), **sequential** (everything else), plus the one explicit **`:per-chunk`** recipe for `=>>`'s documented per-chunk semantics (decision (d)) — that one is a property of the *site*, not of a kind, and the column must be able to say so (a recipe override on the site record, not a twentieth kind). `prog-h-xf-par-safe?` becomes the stateless row of the column: its existing callers keep their answer by reading the column's stateless entry, so L06's pins (`auto_par_fuse_test`, semantics.md's classification) do not move under this row. The engine (F6c-4) reads the column for its stage legality together with F6a-4's veto: recipe says *how* a stage may split; the veto says the *fold* may not split at all when an early-stop stage is present outside the `:per-chunk` site recipe. A stage record is minted per slice from the column's data and never shared across slices (rule 11). | Existing pins stay green (`auto_par_fuse_test` with its "inverts" clause retired — HOOK's row, not this one); `fold_par_test`'s stateful-stage rows (dedupe/distinct over slices equal serial) | both |
| **F6c-4 `fold` with Eve's three arities; the engine** (core.vs, new) | New forms; nothing at HEAD. The arities are Eve's (`eve/src/eve/thread/fold.cljc:476–483`): `(fold reducef coll)` = `(fold reducef reducef coll)`; `(fold combinef reducef coll)`; `(fold n combinef reducef coll)` — n the chunk size (here: K from F6c-2 when n is not given). Ruling (g) (brief §6, answered): `fold` plus `^{:combiner}` are VS's parallel spellings; VS's `=>>` stays VS's; Eve's adapter maps onto `fold`. The dispatch it rides: `prog-h-par-dispatch` :6078 (joins in input order, 32 outstanding, serial branch under 2 units or on a worker — :6116). | One engine, three entries: the explicit `fold` spellings (this row), F6a's recognised sites (which lower to it), and `par-xf-apply`/`=>>` (F6c-5). **W = 1 is the engine, not a fallback** (brief §2.7): W = 1 whenever the conditions hold but `available-processors` is 1 or the thread is a worker — one arm-(a)/(b)/(c) slice over the whole source *with F5 inside it*; this is how vanilla at 1 worker reaches the fused table. With W > 1 the slices run as units through `prog-h-par-dispatch` / `prog-h-future-spawn`. The engine's legality is F6a's output (named/proven combiner + purity + no early stop); `fold` called directly with a combiner takes the combiner as *declared* (the `(g)` spelling is the programmer's assertion, as `r/fold`'s is) while its stages still pass F6a-4's veto and D1 purity — a direct `fold` whose rf returns `reduced` is refused to the serial arm by the same veto, not by a second rule. Deopt and the ordered combine are F6c-6/F6c-7, shared by all three entries. New names follow the corpus rule: `prog--fold--2/3/4` rows with any helper a `prog-h-*` — and inside core.vs only core spellings resolve (U2.1 lesson: `num-long` not `long`, `rt-ident?` not `identical?`; declare forward references; preflight before the mint). | `fold_par_test`: a nested worker and 1 thread take the W = 1 engine (`VS_F5_TRACE` tier 2); a namespace without `vs.thread`; `check-scaling` ≥ 1.6 for the `fold` spelling (done bar) | probe-pair (pair 3) |
| **F6c-5 `par-xf-apply` and `=>>` on the engine** (core.vs / macros.vs) | `par-xf-apply` **:18905** at HEAD: dispatches per 1024-chunk through `prog--thread-pmap-sync--2` when `prog-h-xf-par-safe?`, else one sequential `prog--sequence--2`. `=>>` at HEAD: macros.vs:4596 `path-thread` + `transducify-thread`, flushed per chunk by `flush-par-xfs` :2584 under `pmap-sync`. | `par-xf-apply`'s parallel arm moves from the pmap-sync chunker to the engine: slices from F6c-1/`split` sized by F6c-2/K, stage legality from the recipe column (F6c-3) — which *widens* it honestly: split-merge stages (dedupe, distinct) may now dispatch with their merger where today they fall to the sequential pass, and the answer stays `(sequence xf coll)` exactly (its own docstring's contract, :18898–18903). `=>>` keeps its per-chunk *shape* (decision (d), the `:per-chunk` recipe) but runs on the engine's dispatch instead of the flush's own `pmap-sync` emission, so its futures drain and join by the one audited path (PD). Neither row changes a documented answer: semantics.md:571–574's `=>>` example and par-xf-apply's sequence equality are the pins. | Existing pins: `fin_u6_semantics`, `auto_par_fuse_test`; `fold_par_test`'s `=>>` rows if the planner adds them (the brief §4 list does not name one — see Open decisions) | probe-pair (pair 3) |
| **F6c-6 identity seeding, the ordered combine, deopt** (core.vs, the engine's exit) | New, in the engine. Crossings at HEAD: partials already cross worker scopes by `rt-unit-end-hold` / `rt-take` (:19013, declared :302); an F5 table promotes (mode 1) on its worker (F5p's row). | **Identity seeding** (PLAN C-1.0): each slice starts from the *reducer's identity*, never from INIT; INIT is applied **once, in the outer combine**, with the declared combiner (`into` for `conj`). The bug this row exists to prevent is named in C-1.0: INIT applied W+1 times, and the wrong merge function. **The ordered combine** walks the partials in slice order: a slice that threw is rethrown — every earlier slice completed, so the serial fold reaches that exception first; PD (U2.1) already guarantees every future of the batch was joined before any rethrow reaches here, so no slot strands. The combine still checks for a `reduced` partial and stops there, discarding every later slice's result *and* exception — that check pins F6a-4's exclusion at run time. **Deopt:** any worker's deopt (an integral Double, a key past 8,191 B, a cap overflow, or an overflow in a per-key `+`) discards **every** partial and reruns the **original form as written**, with the user's chunking (brief §2.7: after one worker deopts, `merge-stats` would combine generic Doubles under a different grouping, changing `+` rounding and `min`/`max`'s NaN order; purity is proven, so the rerun is unobservable apart from its time). The original form must therefore survive to run time at every F6 site — the expansion keeps it (the `VS_F6=0` shape *is* the original form; the switch and the deopt target are the same artifact, which is why §1e's switch plumbing is a dependency, not a nicety). | `fold_par_test`: a non-identity INIT; throws in ranges 0, 1 and W−1 surface as the serial fold's; a throw in range 0, then a second fold in the same process; the overflow pairs per key (S1) rerun and answer serial | probe-pair (pair 3) |
| **F6c-7 `pmap-sync`'s combiner contract, re-pinned** (core.vs + the §1e doc ledger) | `prog--pmap-sync--3` **:6269** and `prog--thread-pmap-sync--3` **:6270** at HEAD: `[f c _combiner]` — `(prog-h-pmap-eager f c)`, the combiner accepted and ignored; core.vs:6267–6268's comment says why ("the 3-arity combiner rides the OUTER reduce the auto-par-fuse rewriter emits … never this fn — accepted and ignored (L06 C15)"). The contract as documented: `vs/docs/semantics.md:547–549` ("the 3-arity's combiner is accepted and ignored (it rides the outer reduce the caller writes)"). The rewriter that emits the call: `expand-pmap-sync` macros.vs:2467–2474. §1e's ledger rewrites `docs/semantics.md` §Parallel dispatch. | What "re-pinned" means, minimally and honestly: the combiner stops being *ignored* and becomes the engine's **declared combiner** for the call — when a `pmap-sync` 3-arity call is an F6-eligible site (its outer reduce is the caller's, per the doc), the combiner it names is the one the engine's ordered combine (F6c-6) must use for that site's partials, and a site whose combiner disagrees with the reduce it rides is refused to the original form. For a `pmap-sync` call that is *not* part of a reduce site, the combiner has no partials to combine and the call is what it is today (`prog-h-pmap-eager`) — the re-pin changes the *contract* (the doc and the engine's reading of the argument), and changes behaviour only where the engine engages. Whether the re-pin should go further — making `prog--pmap-sync--3` itself combine with the argument for standalone calls — is an **open decision** below: it would change a VSv1-pinned answer (`fin_u6_semantics`) for a spelling no F6 site needs. The doc rewrite is §1e's, but its text depends on this decision, so the decision is F6's to surface. | `fold_par_test` (a `pmap-sync` 3-arity F6 site whose combiner is not the outer reduce's fn: refused, runs original); pins: `fin_u6_semantics` (pmap semi-lazy) unchanged | probe-pair (pair 3) |

## depends_on

- **F5a (macros.vs `agg-walk-form`, P1/P2)** — F6a-2 cannot be written without its predicate and failure
  vocabulary. Build order already encodes it: F5 in probe pair 2, F6 in probe pair 3 (U2.2-CHANGES §2 step 5).
  What F6 needs from the F5 reader's rows is listed in F6a-2 (i)–(iv).
- **F5p (the table in the port, FRAME check, promote)** — the engine's slices run F5 inside the slice
  (brief §2.7 W = 1: "with F5 inside it"); deopt's door set is the table's. The F5 frame must leave U2.4's
  window room at a fixed offset (filewindow B1) — F5p's constraint, noted so F6's slices do not grow a second
  frame shape.
- **CF + ARM + ST (§1a)** — F6a-1 classifies CF's canonical form; its source arms are ARM's table (the engine's
  slices are arm (a)/(b)/(c) by construction); its stage legality reads ST's stage set. F6a is written against
  their *emitted shapes*, so CF/ARM/ST land in pair 1 and F6 in pair 3 by the build order.
- **LV (the line view)** — F6c-1's view arm and S1's seed read the view's leaf; LV-0 (representation) is
  undecided in the LV plan and gates the view arm's form (not the vector/range arms).
- **HOOK (§1a)** — S3 is recognised at the end of a `->>` chain, which is the hook's emission; HOOK also
  deletes the `auto-par>>` shape and the cost gate that today produce S3-shaped sites by the old route.
  F6a-1 and HOOK touch the same analyzer region (see Collisions).
- **§1e tooling** — `VS_F6` and `VS_F6_FWD` must be added to `GUEST_SWITCHES` (vs-wasm-leg :1557) and the
  cache key, or no switch reaches the guest (Unit 1 measured exactly that defect). `VS_F6=0` is fold_par_test's
  comparison baseline and F6c-6's deopt target shape; without the plumbing neither exists.
- **U2.1's PD fix** — landed (core.vs:6098–6117). F6c-6's ordered combine assumes it.

## blocks

- **Probe pair 3 itself** — F6 is pair 3's payload with HOOK and FWD (U2.2-CHANGES §2 step 5); the unit's
  tests run on it.
- **The done bar's parallel rows:** `check-scaling` ≥ 1.6 for the `fold` spelling; vanilla's fold-ms bars
  (≤ 113 ns/row at 500k/1w, ≤ 30 ns/row at 5M/4w) are reached only through the W = 1 engine at 1 worker and
  the sliced engine at 4.
- **§1e's semantics.md rewrite** — §Parallel dispatch's combiner paragraph cannot be finalised until
  F6c-7's open decision is answered.

## files_owned

- `vs/src/vs/macros.vs` — F6a-1…F6a-5, beside `auto-walk-fold` :3222 (shared with CF, ARM, ST, F5a, HOOK —
  the most-shared file in the unit; see Collisions).
- `vs/src/vs/analyzer.vs` — only if F6a-5's identity read or S3's recognition needs an analyzer-side note
  (the `->>` hook region :3807–3900 is HOOK's; F6a should need no analyzer edit of its own — if it does,
  that is a collision to settle, not a silent co-edit).
- `vs/src/vs/core.vs` — F6c-1…F6c-7: the recipe column at :6741, the new `split`/`fold`/engine forms, the
  `pmap-sync` rows :6269–6270. Shared with LV, TUPc, CF.
- `vs/test/vs/fold_par_test.vs` (new) — the brief §4 list, whole: S1–S4 equal to serial and to `VS_F6=0`;
  a non-identity INIT; `[-1 MAX 1]` and `[1 MAX -1]` for S2 and per key for S1; Double `+` refused; the
  12.0-rows file at 4 workers byte-for-byte against `VS_F6=0`; `with-redefs` on the copied vars runs the
  original form; the early-stop transduce fixture; an rf returning `reduced` takes the serial arm; throws in
  ranges 0, 1, W−1; a throw in range 0 then a second fold in the same process; a nested worker and 1 thread
  take the W = 1 engine (`VS_F5_TRACE` tier 2); a namespace without `vs.thread`; an empty file, 1 row, no
  trailing newline, `\r\n`.
- `vs/bench/runs-2026-11-06/u2/` — F6-0's measurement programs and logs (new files beside the drivers).
- Records of the edited defs (`vs.macros`, `vs.core`).

## collisions

- **macros.vs `auto-walk-fold` :3222 and the walk machinery** — CF rewrites what it emits, ARM replaces its
  three arms with the source-arm table, ST grows the stage set it reads, F5a adds `agg-walk-form` beside it,
  HOOK deletes `-estimate-seed-size` (:2789–2813 at 3605388ae) and the `auto-par>>` shape, F6a adds the site
  classifier. Six rows, one file, three probe pairs (CF/ARM/ST pair 1, F5a pair 2, F6a+HOOK pair 3). One owner
  per *form*: the classifier (F6a) must be written against pair-1's emitted shapes, so F6a's lane starts from
  the pair-1 tree, not from HEAD.
- **analyzer.vs :3807–3900 (the `->>` hook + F1's notes)** — HOOK owns the hook's emission; F6a-1's S3 and
  F6a-5's identity read consume what the hook and `f1-note-def!` record. If F6a needs a new analyzer note,
  it is HOOK's edit or a named hand-off, never a parallel edit of the same region.
- **core.vs `prog-h-xf-par-safe?` :6741** — F6c-3 turns it into the recipe column's stateless row; ST's
  canonical-form expansions and `par-xf-apply`'s classifier read the same predicate. One owner (F6c-3), and
  its answer for existing callers must not move (L06 pins).
- **core.vs the pmap family (:6078–6270)** — F6c-4/F6c-5 route the engine through `prog-h-par-dispatch`;
  LV's 4-worker view test and the mesh thread-safety run exercise the same dispatch. PD's body is U2.1's and
  is **not** re-edited by F6: the engine calls it as it stands.
- **The stage-kind table (core.vs:6688–6698)** — ST (macros side) and F6c-3 (core side) both read the kind
  set; a kind added or renumbered by either breaks the other's table. The kinds are fixed by U2.1's step
  protocol; neither row renumbers.
- **FWD (§1a/§2.8) and F6's S1 seed** — PLAN §2.C's FWD-off route reads `lines`' recorded init to find
  `text`'s leaf; brief §2.8's elision keeps the var holding the view and seeds from the view. Both cannot be
  the seed mechanism for the same site; see Open decisions.
- **`auto_par_fuse_test`** — HOOK retires its "inverts" clause; F6c-5 moves `=>>`'s dispatch under it. The
  test is a shared pin: HOOK's edit and F6c-5's must be sequenced (HOOK and F6 are both pair 3 — one lane
  order inside the pair must be named by the planner).

## risks

- **The K floor is the plan's only unmeasured number.** If F6-0's measurement puts the floor near or above
  the natural chunk at the done bar's sizes, F6's 4-worker bar (≤ 30 ns/row) is unreachable by construction
  and the unit must say so *before* lanes start — that is what the measurement is for. Eve's rule was designed
  for pools whose swaps are atom swaps on a cell; VS's swap is a future spawn+join through the mesh transform,
  a different cost shape (spawn, convey, join, plus the partial's hold/take). The analogy is the brief's
  (decision (g2) names Eve's rule), but the *carry* term may dominate in VS in a way it does not in Eve.
- **Deopt's rerun doubles the site’s worst case.** A site that always deopts (a Double temperature past the
  door on row 1 of every slice) pays the sliced run's partial work plus the full original run. fold_par_test
  pins correctness, not this cost; the done bar's vanilla has no deopt, so the bar does not see it. Named so
  the planner does not promise it away.
- **Var identity vs. the session.** F6a-5's check is a run-time read of live vars; THE SESSION's limits
  (sibling plans' L-notes: a defn of an rt-* name is not reached; frame-create link-renamed) mean the
  with-redefs fixture can only be proven on a compiled probe pair, not in the session — validate_in is
  probe-pair for every F6a row for this reason, not caution.
- **S4's set is undefined in the sources** (Open decisions). If the planner reads S4 widely (every associative
  core fn), F6a-1's classifier grows a table that F6a-3's lattice and the purity gate must each approve; if
  narrowly (`+`/`*` under the lattice only), S4 adds no shapes beyond F6a-3. The row's price differs by the
  reading.
- **U2.1's lessons apply verbatim**: inside vs.core use core spellings (`num-long`, `rt-ident?`), declare
  forward references, run `tools/preflight-mint.py` before every corpus mint, add no `try` in core.vs (it
  lowers into lifted closures and the mesh-hook audit then has to cover them — PD's own note at :6104–6110 is
  the scar), verify on a real pair. Mint prices: macros 112.5 s, core 234.5 s (U2.2-CHANGES §1a/§2).

## unclear (open decisions — named, not decided here)

1. **The K floor's swap analog.** (g2) fixes the formula and names Eve's ten-times-swap rule "as measured in
   U2.0", but no swap-cost number for VS's dispatch is banked anywhere (U2.0 2d banked a scaling ratio, not a
   swap cost). Options: (a) F6-0's protocol as written (spawn+join round trip = swap-us; partial crossing =
   carry-ns; fused-loop ns/row = the element cost) — Eve's formula shape with VS's three measured inputs;
   (b) Eve's own two-part model split differently (convey/hold as a second fixed part). Evidence: fold.cljc
   :179–191's formula takes exactly {:swap-us :swaps :carry-ns :carries :elements :us}; (a) fills it without
   new machinery. The planner picks (a) or names (b)'s extra term before F6-0 runs.
2. **`pmap-sync`'s re-pin: contract-only, or a behaviour change for standalone calls?** Options: (a) F6c-7 as
   written — the combiner binds where the engine engages; a standalone 3-arity call keeps today's eager body;
   (b) `prog--pmap-sync--3` itself combines standalone partials with its argument. Evidence: semantics.md
   :547–549 and core.vs:6267 pin today's contract to VSv1 and `fin_u6_semantics`; no F6 site needs (b);
   (b) changes a pinned answer for a spelling outside the unit's shapes. The §1e doc rewrite cannot be
   finalised until this is answered.
3. **S4's set.** "The associative reducers" (PLAN.md:365; brief §4 U2.2) names no list. Options: (a) the
   lattice-provable `+`/`*` only (S4 ≡ F6a-3's sites in reduce spelling); (b) the known-associative core fns
   of the auto-par-fuse phase-4 tree-reduce (`+`, `*`, `min`, `max`, `conj`, `into`-shaped merges, each under
   its own proof); (c) any rf with a `^{:combiner}` hint (that is S2 — reading S4 as (c) collapses it).
   Evidence: docs/auto-par-fuse/README.md:101 names the phase-4 "tree-reduce for known-associative reducers"
   as the ancestor shape; PLAN §2.C lists S4 beside the lattice rule without a set. The planner must fix the
   set in U2.2-CHANGES before F6a-1 is written (rule 22: a shape found after the freeze is a miss).
4. **`fold`'s home and names in core.vs.** (g) rules the spelling and that Eve's adapter maps onto it, but
   core.vs has no fold today and no document names its rows. Options: (a) `prog--fold--2/3/4` beside the pmap
   family (:6270), helpers `prog-h-fold-*`; (b) a reducers-named section elsewhere in the file. Evidence:
   every other `prog--<name>--<arity>` row sits with its family; the pmap family is the engine's. Minor, but
   the mint preflight (FORWARD-UNDECLARED) needs the names fixed before F6c-4 is written.
5. **F5a's predicate interface for F6a-2.** No document names the macros predicate F6a calls, its failure
   vocabulary, or whether `no-fuse` is a mark on the form or a set the classifier consults. Options are the
   F5 reader's to propose in their F5a row; F6a-2 lists the four things it needs (predicate, vocabulary,
   veto, door set). The planner must join the two rows into one interface line in U2.2-CHANGES before pair 2
   freezes — if F5a lands without it, F6a-2 is written against a guess.
6. **S1's seed mechanism: PLAN's recorded-init read vs §2.8's view seed.** PLAN §2.C (VS_F6_FWD off, the
   default): F6 reads `lines`' recorded init from the def walk, finds `(str/split-lines T)`, and uses T's
   value as the leaf while `lines` is still built as written. Brief §2.8 (the later document): elision keeps
   the `lines` var holding the *view*, and "F6 seeds from the view's leaf without walking the var's value".
   These are different mechanisms with different dependencies (the first needs no LV; the second needs LV's
   view and SPL). Options: (a) §2.8 governs (it is the brief's architecture section and U2.2-CHANGES §1d LV
   makes split-lines answer the view in this same unit); (b) PLAN's route for U2.2, §2.8's when FWD lands.
   Evidence for (a): U2.2-CHANGES F6c's own text says "`fold` … identity seeding" beside LV/SPL in the same
   §1d, and §2.9 step 3 says the engine lowers "over line-aligned byte ranges of the view's leaf". The
   planner names one; F6c-1's view arm is written against the answer.
7. **Does `fold_par_test` gain a `=>>` row?** The brief §4 list (carried in files_owned) has none, but
   F6c-5 moves `=>>`'s dispatch; without a row, its only coverage is the L06 pins written for the old flush.
   Options: (a) add the semantics.md:571–574 example as a fold_par_test row (`(=>> (range 3000) (take 3))`
   byte-equal under the engine and under `VS_F6=0` — noting `VS_F6=0` must restore the *old* flush for the
   comparison to mean anything, which is itself a switch-semantics question); (b) leave `=>>` to the L06
   pins and name the gap. The planner decides; (a) is the only option that proves F6c-5.

## first_steps

1. **Run F6-0** (static; no pair): the three measurement programs on the installed pair `61a516ab`, the
   floor's arithmetic, and the floor written into U2.2-CHANGES with its inputs — before any F6 lane is
   briefed, per the change list's "measured here first".
2. **Join the F5 interface** (with the F5 reader/planner): one line in U2.2-CHANGES naming F5a's predicate,
   its failure vocabulary, the `no-fuse` veto's shape, and the deopt door set (Open decision 5); and fix
   S4's set (Open decision 3) and S1's seed (Open decision 6) in the same edit (rule 22).
3. **Write F6a-1…F6a-5** against the pair-1 tree's emitted shapes (CF/ARM/ST landed), using `purity-infer`
   and the analyzer's def notes; session-check the classifier on vanilla's site and on the renamed-var twin.
4. **Write F6c-3, F6c-1 (vector/range arms), F6c-2, F6c-4, F6c-6** in the session per form; run
   `tools/preflight-mint.py` over core.vs and macros.vs; then F6c-5 and F6c-7. The view arm of F6c-1 waits
   on LV-0's answer.
5. **Write `fold_par_test`** whole from the brief §4 list (plus Open decision 7's row if the planner takes
   it), and hand everything to probe pair 3 with HOOK and FWD, in the intra-pair order the planner names
   for the `auto_par_fuse_test` pin.
