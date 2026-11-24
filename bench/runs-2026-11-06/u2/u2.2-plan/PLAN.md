# U2.2 PLAN-DRAFT — lanes, order, contracts, decisions

_Planner draft at branch `claude/vs-1brc-o4c` HEAD `6567536a` (maps read at
`11b29751fb3a` / `bb4813bbd43e` / `9fb32dd21` — every lane re-greps its own rows before
editing; line numbers below are the maps' HEAD lines). Inputs: U2.2-CHANGES.md (frozen),
the eight area maps (CF ×2, F6/FWD, EMIT, TOOL, F4, F5, LV, TUP), U2.1-RESULT.md §5.
Nothing here amends the frozen list: every (c) item in §4 that changes a row's shape must
be written into U2.2-CHANGES.md (rule 22) before the affected lane starts._

## 1. The lanes

Disjointness rule: one owner per **form**, not per file. `analyzer.vs`/`macros.vs`,
`core.vs` and `program_runtime.vs` are each edited by several lanes, but no form has two
editors; consumers named in §3 read a form, they never edit it. Lanes that must touch a
shared form in two different pairs (seqkind family, core dispatchers) are **one lane
spanning both pairs**, so the form still has exactly one editor across the unit.

### L-TOOL — tooling, drivers, ledgers (no mint; live on edit)

- **Rows:** §1e SW (nine switches), B7 (`transform.py`), DRV (driver repoint), LEDG
  coordination.
- **Owns:** `vs/scripts/vs-wasm-leg` — `GUEST_SWITCHES` :1557, header list :377-381
  (cache-key `switches` line :2516 follows the array, no second edit);
  `vs/wasm-threads/transform.py` — `image_globals` :267-297 + report :1027-1031 only
  (U2.4 shares this file; no rewrite); a new B7 fixture under `vs/wasm-threads/tests/`;
  the repointed U2.2 driver set (banked drivers' `S=` ×8 and `ab.sh`'s `V=` point at a
  dead session's scratchpad — repoint once, under `~/workspace`, never `/tmp`).
- **Done-when:** `--print-argv compile` run **once per switch, switch set**, shows the
  `--env` pair (self-test case 1 is self-referential, leg :3374 — it cannot catch a
  missing name); `--self-test`; B7 fixture (synthetic + one real mesh-linked WAT);
  `pair.sh` on the unchanged tree reproduces U2.1's installed-pair shape.
- **validate_in:** static / both (end-to-end switch proof rides pair 1).

### L-WALK — canonical form, source arms, stage set (analyzer/macros walk core)

- **Rows:** CF, ARM, ST (§1a).
- **Owns:** `analyzer.vs` — `f1-on?` :3885, `f1-has?` :4182, `f1-step-kind` :4200,
  `f1-site` :4218-4255, `f1-emit` :4331, `f1-walk` :4362, `f1-walk-top` :4404,
  `auto-walk-eligible?` :4409, `f1-note-def!`/`f1-verdicts` :3894-3903 (read by
  L-HOOKFWD/L-ENGINE, edited only here if a note shape changes);
  `macros.vs` — `auto-walk-fold` :3222, `-f1-body` :3113, `-f1-arm2` :3140,
  `-f1-arm3` :3149, `-f1-helper` :3181ff, `-f1-bindings` :3203, the SPEC comment block
  :3050-3082, `expand-auto-explain` :1446; tests `canonical_form_test.vs` (new),
  `fold_fusion_test` (pin, stays green).
- **Does NOT own:** `auto-walk-analyze` (L-HOOKFWD), `agg-walk-form` (L-AGG), the F6
  classifier (L-ENGINE), `-leg-*` (L-HINT), the arrow arm (L-HOOKFWD).
- **Done-when:** `canonical_form_test` — every spelling's CTX in `auto-explain`, answers
  equal to unfused Clojure forms incl. §2.1 completion fixtures, completions counted,
  held `sequence` not re-run, one source per arm (a)/(b)/(c)/(d) incl. partition of a
  line view → (a), F-C1a carrier → (b); pair-1 step: `VS_RUNG=why` on arm (a) shows no
  reason other than F5's missing table.
- **validate_in:** both (session baselines first; the gate is probe-pair).

### L-AGG — F5a aggregation recognition (macros, new forms only)

- **Rows:** F5a (§1a).
- **Owns:** `macros.vs` — `agg-walk-form` (new) + its emission helpers, tier-1 helper
  `add-row__agg`, the site-entry var-identity check form (shared shape, §3 C-9);
  `analyzer.vs` — `f5-on?` (new, beside `f1-on?` :3885, `System/getenv` pattern) if the
  gate lands analyzer-side (see DEC F5-1/F5-4 seam note); test `pscr_agg_test.vs` (new,
  PLAN.md:782-806 carried whole, serial parts pair 2).
- **Consumes, never edits:** `auto-walk-fold`'s arm table (L-WALK), `rt-long?`
  (L-SEQPORT), op 68 (L-EMIT), the PSCR port rows (L-PSCR).
- **Done-when:** `pscr_agg_test` recognition/refusal fixtures: P1/P2 sites recognised,
  windowed compile refusing a missing step defn, `with-redefs` of `add-row` runs the
  original form, `^:dynamic`/twice-defined refused; pair-2 gate: `VS_F5_TRACE` tier 2
  taken at 1 worker on serial wasmtime.
- **validate_in:** probe-pair.

### L-ENGINE — F6 parallel fold (F6-0 measurement, F6a classifier, F6c core engine)

- **Rows:** F6-0 (measurement, no source edit), F6a, F6c (§1a/§1d); `docs/semantics.md`
  §Parallel dispatch text (§1e, wording gated on DEC F6-2).
- **Owns:** `macros.vs` — the S1–S4 site classifier (new forms beside `auto-walk-fold`),
  the range-lattice proof, the early-stop veto, var-identity emission for the five copied
  vars (`add-row`, `parse-line`, `parse-tenths`, `fold-chunk`, `merge-stats`);
  `core.vs` — `split` (new), `fold` (new, `prog--fold--2/3/4` + `prog-h-fold-*` beside
  the pmap family), the engine, `prog-h-xf-par-safe?` :6741 → recipe column (its answer
  for existing callers must not move), `par-xf-apply` :18905, `prog--pmap-sync--3`
  :6269 / `prog--thread-pmap-sync--3` :6270;
  `vs/bench/runs-2026-11-06/u2/` F6-0 measurement programs + logs;
  test `fold_par_test.vs` (new, brief §4 list whole).
- **Does NOT own:** `prog-h-par-dispatch` :6078 (U2.1's PD body — called as it stands),
  `path-thread`/`transducify-thread`/`flush-par-xfs` (L-HOOKFWD's neighbourhood; `=>>`
  moves onto the engine's dispatch by editing `par-xf-apply` + the flush's target only
  under the §3 C-10 contract), `agg-walk-form` (L-AGG).
- **Done-when:** F6-0's three numbers + floor arithmetic written into U2.2-CHANGES
  **before** F6c is coded; `fold_par_test` — S1–S4 equal serial and `VS_F6=0`, renamed-var
  S1 twin takes the engine, non-identity INIT, `[-1 MAX 1]`/`[1 MAX -1]`, Double `+`
  refused, 12.0 fixture byte-for-byte at 4 workers, `with-redefs` on all five vars, throws
  in ranges 0/1/W−1, W=1 engine on a nested worker (`VS_F5_TRACE` tier 2), done-bar
  `check-scaling` ≥ 1.6 for `fold`.
- **validate_in:** probe-pair (pair 3); F6-0 static.

### L-HOOKFWD — the `->>` hook retarget, cost-gate deletion, def-elision proof

- **Rows:** HOOK, FWD (§1a). **FWD has exactly one owner: this lane** (the fold/split
  map's prompt also carried FWD; the CF map covers it too — both are superseded by this
  assignment).
- **Owns:** `analyzer.vs` — the whole-program hook comment :3804-3822, `auto-walk-has?`
  :3824, `auto-walk-analyze` :4417-4427 (dispatch order: FWD edge recording → F1 →
  arrow walk → agg arm, §3 C-11); FWD's per-unit edge state + the `VS_F6_FWD` read
  (analyzer-side, DEC CF-3 notwithstanding — if the operator rules driver-side, this
  lane still owns it, in the driver);
  `macros.vs` — `auto-walk-form` :2876, `auto-walk-list` :2888 (`->>` arm :2894-2900),
  `expand-auto-par-thread-last*` :2929, `expand-auto-par-thread-last` :2830,
  `-gate-fires?` :2811, `-estimate-seed-size` :2789 (**deleted**), `m-auto-par-min-size`
  state :547-553 (dead with the gate — named in the edit, not silently kept);
  tests `def_elision_world_test.vs` (new) and the `auto_par_fuse_test` "inverts"-clause
  retirement (this lane edits that test; L-ENGINE sequences after it inside pair 3).
- **Never deletes:** `path-thread` :2552, `transducify-thread` :2596,
  `transducify-auto-par` :2770, the `flush-*` group machinery :2576-2748 — user-typed
  `=>`/`=>>` spellings, L-ENGINE's engine is their target, not this lane's knife.
- **Done-when:** done-bar greps (no `->>` expansion contains `pmap-sync`/`partition-all`;
  `grep -c 'estimate-seed-size' vs/src/vs/macros.vs` = 0); hostless `thread-last` ≤ 1.1 ×
  `transduce`; `def_elision_world_test` — `VS_F6_FWD=why` prints `F6-FWD <ns>/lines`,
  live blocks across the def ≤ +1, split-ms ≤ 1 ms, later `eval`/`var-get`/`resolve`/
  `alter-var-root` each see the vector of lines, redefined `lines` refuses, `=0` silent
  and equal.
- **validate_in:** probe-pair (pair 3).

### L-EMIT — jit_wasm.vs + wasm/backend.vs twins

- **Rows:** F3r′, OP68, WHY (§1b); F3e's emitter half is verification-only (the IR half
  is L-PORTPASS's); F2's emitter consumers are verified, edited only if pair 1's why-read
  names one.
- **Owns:** `jit_wasm.vs` — `w5-rung-opname` :3441-3472, `w5-rung-call-mt` :3497ff,
  `w5-rung-mt-static` :3645-3675 (the static mirror gains **every** op/typing arm in the
  same edit), guard/fold region :3397-3430 + :3616-3640 (`w5-rung-intfold?` new beside
  `w5-rung-nilfold?`), the range proof :4655-4830 (`w5-range-safe?` + carried-interval
  env keys), why fns :2196-2211, emit dispatch :4950-4961, value-typing sites :2798,
  :7699; `wasm/backend.vs` — `d-emit-rung` dispatch :1237-1239, `d-rung-test`
  :1391-1417, `d-emit-as` :852-869. Records vs.jit-wasm, vs.wasm.backend.
  Analysis lands once in jit_wasm.vs (backend consumes it via `jw/`); emission lands
  twice, form for form.
- **Done-when:** `rung_range_test` (exists) — new provable loop-carried rows pass **and**
  the unproven rows (`cursor-from`, `acc-steps`, `acc-down`) still throw
  ArithmeticException at the same edges; landing bar `bench_mmap_plain` ≤ 1.10 ×
  `bench_mmap` worker ms at 5M (today 1.21×), same-box A/B via U2.1's `ab.sh`/`measure.sh`;
  `rung_demote_split_test` (new) + `rung_undemote_test` stay green (with L-PORTPASS's
  F3e); WHY's test is a compile, not a deftest: `VS_RUNG=why` on vanilla/bench_mmap
  prints `fold-chunk__line-fold1/2`, not `fn/2`; OP68 exercised through `bytewin_test` /
  `pscr_agg_test` (no OP68-specific file exists).
- **validate_in:** both (WHY's name-source experiment is static, on the installed pair
  `61a516ab`; the rest probe-pair).

### L-PORTPASS — the clobox pre-pass sequence + F4 byte windows (port, pair 1)

- **Rows:** F3e (IR half), F2 (`sr_root`), F4 (`bw_root`, `rt-text-ascii-base`) (§1b/§1c).
- **Owns:** `program_runtime.vs` — `clobox` :15991 (the **only** editor of this form:
  sequence inliner → F3e unique-slot → F2 `sr_root` → F4 `bw_root`, after
  `(il_root root)` :16003, before `sv_walk`; fresh slots from `$sv_fresh` :13015 seeded
  at :15995-15999; `iltmpl` :15984 stays inliner-only), the text rows :22176-22184,
  INDEX WORD section :86469-87033 (`rt-text-ascii-base` new export), leaf fast paths
  :23730-23810 (`leaf_addr`, `$lf_find`, `cs_find` — read, edited only if DEC F4-2
  rules the port-call scan); test `bytewin_test.vs` (new), `sra_tuple_test.vs` (new),
  `rung_demote_split_test.vs` (new, with L-EMIT).
- **Done-when:** `bytewin_test` — door admits leaf / refuses rope + non-string, every
  rewrite equal to its unfused answer on ASCII **and multibyte** fixtures, needle at
  last byte / past `we` / empty / <8 windows, WINDOW PHI sign shape (`"+5"`/`"-5"`, no
  materialisation), nil index throws NPE (the class), ascii-base read-only pin (word
  still 0 after the call on an unclassified big leaf; stale-word small block refused,
  PLAN C-1.3); `sra_tuple_test` — values + exceptions identical on/off incl.
  out-of-range index keeping IndexOutOfBoundsException, drops deleted, IRDo order kept;
  `scripts/dsl-port-gate program-runtime` prints EMITTED.
- **validate_in:** probe-pair (pair 1).

### L-SEQPORT — the shared port dispatchers: LVp (kind 5, pair 1) → TUP + DOOR (kind 4, pair 2)

One lane, two waves, because these forms serve both kinds and may have only one editor.

- **Rows:** LVp, TUP (TUP-1…TUP-5), DOOR (§1c).
- **Owns (port):** `seqkind` :23599-23605, `seqn` :23606-23608, `seqat` :23609-23611,
  `eqv_m` :23638-23712, `wide_of` :13542-13601, `coll_hash` :13604-13610, `hc_kind`
  :13317-13321, `pitems` :19995-20023, `cnt` :8845-8863, `kcanon` :9981, `k7tokey`
  :9891, `nclass` :3565, `cmp_class` :19189-19203, `pcompare` :19319 (+ VEC-only arm
  :19341-19352), `leg_ifnp` :24338-24341, `leg_collp` :24330-24334, `passoc` :21633,
  `accconj` :17220 (trap stays; promote is core-side), the K4p walker block
  :23383-23589 (parameterised over (leaf lo hi lim) for LVp-3), `tupp` + export
  `prog:vs.core/rt-tuple?` (new, near `sst_lidp` :86044), `sst_get` :85706, `sst_put`
  :85750, `sst_read` :86038, `sst_alloc_t` :86029 (**arity 3→4 in one edit with both
  callers**: `macros.vs` `-leg-slab-body` call :1982 — edited by L-HINT under this
  lane's contract §3 C-5 — and `core.vs` `line-range` call :16244 — edited by L-CORE
  under the same contract), the per-arity shape cell (home per DEC TUP-4), `rt-long?`
  (new export, beside :25430-25440 or `rt_long_of` :86077), the STRING_LEAF CID constant
  row (one row, read once per site by F4/F5 emitted code; today hard-coded at 9 sites).
- **Pair-1 delivery:** kind 5 only — seqkind/seqn/seqat, class/compare/call/count,
  `=`/hash via K4p walkers natively (never through seqat), port promotes. **Pair-2
  delivery:** kind 4 (`tupp`, t=5 arms, flags operand, shape cells, census arms/promotes:
  32 port arm + 5 promote rows remapped), DOOR.
- **Done-when:** `line_view_test` port rows on pair 1 (`check-import-dag` green, port
  gate EMITTED); `door_tuple_test` on pair 2 incl. `=`/hash vs vector, tuples as map
  keys/set members, compare/sort, `(t 0)`, `^long` field round trip + overflow throw;
  static: `kernel_direct_sstruct_tuple.py` `code5_alloc_flags` turns GREEN; pins
  `line_range_seq_test`, `fixed_layout_*`, `struct_deftype_readers_test`,
  `deftype_equals_test` stay green (flag-0 structs still kind 0).
- **validate_in:** probe-pair (pairs 1 and 2 respectively).

### L-CORE — core.vs views and tuples: LV + SPL (pair 1) → TUPc (pair 2)

One lane, two waves — same one-editor reason as L-SEQPORT (§3 C-4).

- **Rows:** LV, SPL (§1d, pair 1); TUPc (§1d, pair 2).
- **Owns (core.vs):** the line view's new forms beside THE LINE RANGE :16186-16337
  (constructor, `prog-h-*` door — never an `rt-*` session defn, LV L3), its caches,
  `prog--clojure-string--split-lines` :11907 (SPL), the LV census/gap core rows (LV-2
  read arms incl. the corrected `peek` :5231 and `prog--first` :4764→`vs-first`
  :1876/:1892 dispositions, LV-3 promotes); then TUPc: `prog-h-tuple?` (new, declared
  beside `prog-h-struct?` in the :246 declare, `rt-tuple?` in the rt-* declares
  :271-317, first use :430), `prog-h-pred-vec?` :5299-5304, `prog-h-struct?` :16117,
  the 21 TUPc-2 forms / 23 rows, TUPc-3 promotes + the found misses
  (`prog-h-conj-seqv` :4878 else-branch, `prog--subvec--2` :8730).
- **Shared-form contract (§3 C-4):** the core dispatchers both waves touch —
  `prog-h-pred-vec?`, `prog--nth--2` :5027, `-c2-get3` :3188, `-c2-nth2` :3213,
  `-c2-nth3` :3222, `vs-count` :422, `as-host-array` :724, `prog--first`,
  `prog-h-lzchunked?` :5892, `vs-pr-str` :2517 — are edited **only by this lane**:
  pair 1 writes the kind-5 arms, pair 2 adds the kind-4 arms in the same forms.
  `rt-indexed?` :16337 needs no edit (it is `pred-uvec?`; it turns true for tuples the
  moment `pred-vec?` does — so `cnt` + `prog--nth--2` must be armed in the same pair,
  §0 item 5's rule).
- **Also owns:** `line-range`'s `sst_alloc_t` call-site edit (:16244, flags 0) under
  L-SEQPORT's C-5 contract; the amended `lineview-census.tsv` (LV first step: add the
  93 tuple-census sites, `pcompare` :19341, `leg_collp` :24330, `prog--into--3` :7046 /
  `prog-h-editable?` :7052; correct `pfirst`/`peek`) and, with L-SEQPORT, the remapped
  `tuple-census.tsv` (+3 missed sites: `kcanon_elt` :9946, `prog--subvec--2`,
  `prog-h-conj-seqv` :4878).
- **Done-when:** `line_view_test` (new) — `identical?` across reads and across
  port/core walkers, nth past 4,096, peek = last line, `(first (map f lines))` realises
  32, subvec/partition elements `identical?` to the parent's, promotes
  (conj/assoc/pop/with-meta/transient/vec), the 4-worker concurrent nth on a vs-mesh
  program + `run.py` row (a serial `vs test` runs futures one at a time — it cannot
  carry this row); SPL done bar: split-ms at 500k ≤ 1 ms, and with `(count lines)`
  printed, ≤ 1 ms + correct count; vector deftest set under `VS_LINEVIEW=force` —
  noting the force rerun exercises nothing by itself (0 of those files call
  split-lines), so `line_view_test` carries the vector-protocol battery;
  `door_tuple_test` core rows on pair 2 + the whole vector deftest set under
  `VS_TUPLE=force` (test set per DEC TUP-1).
- **validate_in:** both.

### L-PSCR — F5p port table + mesh obligations (pair 2, mesh leg pair 3)

- **Rows:** F5p (§1c), F5-MESH.
- **Owns:** `program_runtime.vs` — the `vs.ThreadUnsafePscr/*` rows (new names only:
  claim F5p-1, `open!`/`close!` + FRAME check + frame layout F5p-2, the one
  probe-and-update row F5p-3, `pscr_promote` F5p-5, deopt-by-promotion + `absorb!`
  F5p-6, `stats` F5p-7); `vs/wasm-threads/tests/run.py` — the F5-MESH rows (shared
  file, these rows only). No kernel row: K5/K6e/K6 surface is landed (F5-0,
  `thread_word.vs:100-135`, `_pscr_backstop`, `hm_build_entries` :3298).
- **Done-when:** `pscr_agg_test` (L-AGG's file, this lane's fixtures green): lifetime
  (grow/close/reopen ×100, flat regions, no byte changed past the old run), out-of-order
  close traps, store-order + reserve-then-commit, promotion equality n = 0,1,7,8,9,413,
  10,000 in tuple and `VS_STAB_VEC` arms, deopt fixtures; mesh leg (its own route, not
  a probe pair): 4 workers × 50 tasks tables open, `@(future @(future …))`, claimed
  regions flat after 200 tasks; done-bar `stats`: 1 region/worker flat at 500k + 5M/4w,
  `VS_TALLY_STATS` 0 tally ops/row on the table path.
- **validate_in:** probe-pair (pair 2 serial parts; mesh leg on pair 3).

### L-HINT — field hints and the typed-literal arm (pair 2)

- **Rows:** HINT (§1a).
- **Owns:** `analyzer.vs` — `native-field-hints` :2636-2652, `lit-meta-wrap`
  :1641-1650; `macros.vs` — `-leg-coerce` :1916, `-leg-hint-code` :1925,
  `-leg-size` :1961 (**code 5 → 8**; today it falls to 64 and disagrees with the
  kernel's `ss_type_size(5)` = 8), `-leg-align` :1958, `-leg-slab-body` :1973 incl.
  its `sst_alloc_t` call :1982 → `-list5` passing flags 0 (under L-SEQPORT's C-5
  contract — the three arity sites change in one edit or the link fails).
- **Done-when:** `door_tuple_test` hint rows — `:tag long`→`int64`/code 5,
  `:tag double`→`float64`; `^long` field round trip; `(nth ^Stats [1.5 2 3 4] 0)` is
  1.5 (B-2.1); the door test stays (Q2: a hint chooses the arm, never replaces the
  door test).
- **validate_in:** probe-pair (pair 2).

## 2. Order and probe pairs

Pre-wave (no pair): **L-TOOL** lands SW + DRV first (pair 1 assembled with an unedited
leg reads every switch-gated row as a false pass); the dev image is re-made from U2.1's
landed records (the box's `vs/.work/dev/dev-image.wasm` predates the landing — §2 step 1
is impossible without it); **LV-0 probe** (§4, DEC LV-4) runs on the installed pair and
its answer is written into U2.2-CHANGES; both censuses are re-grepped/remapped at HEAD
and amended (rule 22); WHY's static name-source experiment runs (DEC EMIT-6).

| Wave              | Rows (CHANGES §2)                                                              | Lanes in parallel                                                                                                | Why this order                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| ----------------- | ------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Pair 1** (§2.3) | CF, ARM, ST, F2, F4, LV, SPL, switch plumbing (+ LVp, F3e-IR, WHY — see below) | L-TOOL (done pre-wave), L-WALK, L-PORTPASS, L-SEQPORT (kind 5), L-CORE (LV/SPL), L-EMIT (WHY + F3e verification) | ARM(a) cannot be written before LV-0 settles the view's representation — they land together so the why-read can judge both. LVp rides pair 1 although §2.3 names only LV/SPL: LV's `=`/hash/seq go through the port (DEC LV-6, settled). F3e precedes F2 inside `clobox` (PLAN.md:62 sequence). WHY precedes pair 1's own step — the `VS_RUNG=why` read on arm (a) is meaningless while every frame prints `fn/<arity>`. Gate: why-read names **no reason other than F5's missing table**; anything else joins pair 1's list before F5 is written. |
| **Pair 2** (§2.4) | + F5, TUP, DOOR, HINT                                                          | L-AGG, L-PSCR, L-SEQPORT (kind 4 + DOOR), L-CORE (TUPc), L-HINT, L-EMIT (OP68, F3r′ start)                       | F5's tier emission needs ARM's landed arm table + CF's stage records (pair 1) as its input contract. OP68 lands with F5, its only consumer (tier-1 key base is `rt-addr`). TUPc rides pair 2 although §2.4 doesn't name it: `rt-indexed?` may answer true for a tuple only with `cnt` and `prog--nth--2` armed in the same landing (§0 item 5; DEC TUP-9, settled). The `sst_alloc_t` arity edit (port + macros + core callers) is one atomic edit across L-SEQPORT/L-HINT/L-CORE in this wave.                                                    |
| **Pair 3** (§2.5) | + F6, HOOK, FWD — the tests run on it                                          | L-ENGINE, L-HOOKFWD, L-PSCR (mesh leg), L-EMIT (F3r′ bar)                                                        | F6a-2 cannot be written without F5a's predicate (pair 2). HOOK's deletion is safe only because F6's engine is the parallel path replacing `auto-par>>`. FWD's consumer is F6c's seeding. Inside the pair: L-HOOKFWD retires the `auto_par_fuse` "inverts" clause **before** L-ENGINE moves `=>>`'s dispatch under that test. F3r′'s test file runs here; its bar is graded at the landing.                                                                                                                                                         |

Session-first (§2.1/§2.2): every `core.vs` row goes per-form in THE SESSION first
(L-CORE, L-ENGINE's core rows); compiler/emitter/macro rows go to the probe pairs. The
five-file mint (core, analyzer, macros, jit_wasm, backend + port records) is one call —
lanes editing the shared files in parallel collide at the mint even with disjoint
forms, so each wave's edits land on the wave branch **in sequence** (L-WALK → L-AGG →
L-ENGINE → L-HOOKFWD order within macros/analyzer; L-CORE sole core editor except
L-ENGINE's engine forms, sequenced after L-CORE's wave rows).

## 3. Cross-lane contracts

- **C-1 Canonical form (owner L-WALK).** The one spelling `(rt-reduce CTX SRC XF RF
  INIT)`, CTX ∈ {:transduce, :reduce, :into, :run} with brief §2.1's completion table
  (:transduce — `(XF RF)` completion exactly once, incl. after `reduced`; :reduce — RF
  wrapped in `completing … identity`, RF's 1-arity never called, stage completions flush
  into RF's 2-arity; :into — :transduce over `conj!`/`conj` by editability, meta kept;
  :run — :reduce with proc RF, INIT nil). No-init `(reduce f coll)` carries INIT =
  `acc-unset` (first terminal item becomes the accumulator uncalled; a stage-completion
  flush feeds the same terminal). XF = composed descriptor list or identity. Consumers:
  L-AGG (recognition input, DEC F5-1), L-ENGINE (classifier input), L-HOOKFWD (`->>`
  normalises through the same site machinery, never via `auto-par>>`).
- **C-2 Source-arm table + door order (owner L-WALK).** Arms (a) byte window → (b)
  indexed → (c) range → (d) cursor walk, chosen by **one run-time door test on SRC**;
  a hint chooses the specialised arm, the door test always stays (Q2 / D-1.2). A line
  view or its partition never falls to (b)/(d); F-C1a's carrier (`prog-h-lzpvcells`,
  core.vs:7329) reaches (b) over its parent's range; a tuple reaches (b) once kind 4 is
  armed (pair 2). Helper defns are named `<top>__line-fold<k>`, numbered per top-level
  form (mx-stamp determinism — no name may depend on unit state). Arm (a)'s spelling
  set is frozen jointly by L-WALK + L-PORTPASS: exactly the shapes `bw_root` rewrites
  (F4-2's set); a spelling outside it silently keeps a call/materialisation.
- **C-3 seqkind kinds (owners: L-SEQPORT for the port form, L-CORE for core arms).**
  **kind 4 = tuple, kind 5 = line view** — fixed for every consumer (`seqkind`,
  `seqn`, `seqat`, `cnt` :8862, `pitems`, `eqv_m`, `coll_hash`, `hc_kind`, `wide_of`,
  `kcanon`→promote). Tuple test = the ONE row both `seqkind` (:23599) and
  `prog-h-tuple?` call: `tupp`/`rt-tuple?` reading +257 (0x80|n uniform — test 0x80
  first, n ≤ 127; 0x40 typed; 0 plain struct). Line-view `=`/hash walk lines natively
  via K4p's walkers parameterised over (leaf lo hi lim) — never through `seqat` (that
  would cache every line for one `=`).
- **C-4 Shared core dispatchers (owner L-CORE).** Listed in L-CORE above. LV (kind 5)
  and TUPc (kind 4) arms coexist in these forms; no other lane edits them. Pair tests
  read `rt-seqn`/`rt-seqat` with the kind, never a literal 1; `(rt-vcount x)` becomes
  `(rt-seqn x k)` where a tuple/view can reach it.
- **C-5 `sst_alloc_t` arity (owner L-SEQPORT).** `[shape w lay]` → `[shape w lay
  flags]`, defn name and export string kept (the K6a rig reads them by regex). Both
  callers pass 0 in the same edit: `macros.vs` :1982 (L-HINT), `core.vs` :16244
  (L-CORE). Any lane renaming it must also clear `toolchain/serving-names.txt` +
  `.unresolved-callees` — the plan keeps the name, so neither moves.
- **C-6 Typekeys / flags (owner L-SEQPORT).** Tuple body = struct block layout from
  +256: tag 26 at +256, flags byte at **+257** (ledger line: code 5, seqkind 4 and 5,
  +257). Code 5 = i64 field, size 8, align 7 (`-leg-size(5)` = 8 is part of the
  contract, L-HINT). Line-view typekey: **unsettled until LV-0** (DEC LV-4) — census D1
  assumes a typekey FRAME with type-byte −1; the struct route is type-byte 26. No lane
  writes a view door against either number before the probe.
- **C-7 F4 window (owner L-PORTPASS).** A window is three i64 locals `[base ws we]`,
  `base` = leaf + 24; never named in any slot (rule 12). `bw_root`'s window locals must
  survive `sr_root` as three i64 locals, not a re-boxed vector (F2 runs before F4 in
  `clobox`). `rt-text-ascii-base` is read-only: atomic load of the INDEX WORD @+20,
  word = 1 → leaf + 24, anything else → 0; never classify, never CAS, never write.
  F5's key reads go through `key-base`/`key-len`, lowered by `bw_root` on a window to
  `ws` / `we − ws` (their definition home is DEC F4-4).
- **C-8 F5 frame layout (owner L-PSCR; emission constraint on L-AGG).** One PSCR frame
  per fused arm (PLAN.md:137 FRAME check — every `vs.ThreadUnsafePscr/*` row traps
  unless its table is the current FRAME; frames LIFO; `open!` saves RUN/TOP/END/FRAME
  in the header, `close!` restores **all four**). **filewindow B1:** U2.4's file window
  is a fixed-capacity sub-allocation **at the frame's base**; the table bump-allocates
  **above** it from the first allocation, and growth bumps above it too; a line longer
  than the window is a deopt, never growth. (The offset's home/value is DEC F5-2 — the
  layout promise, not the number, is what U2.2 fixes.) Header 128 B: 'PTAB', cap
  (4,096 default), mask, count, nf, stride, shape, flags; ctrl/slots/log absolute
  addresses; saved previous RUN/TOP/END/FRAME; the P2 combiner spec, one byte per field
  (0 min, 1 checked `+`, 2 max, 3 `unchecked-add`, 4 `bit-or`, 5 `bit-and`) — never a
  value word. Slots 64 B: +0 h32, +4 key-text address **inside the table's key record**,
  +8 key length, +12 entry index, +16 tag 0x1A, +17 flags (0x84 uniform / 0x40 typed),
  +20 shape, +24+8i field i; body from slot +16 is byte-for-byte a struct block's +256
  onward, so promotion is a `memory.copy`. Tier 2 inlines **loads** of TOP, never sets
  (B7): every `ThreadUnsafe_THW_PSCR_*` write goes through `thw_pscr_*_set` or a port
  bump row. Promotion modes 0/1/2 and the `VS_STAB_VEC` arm are C-8 data for L-AGG +
  L-ENGINE (workers promote mode 1 before results cross threads; main absorbs, then
  promotes once; no scratch crosses a thread).
- **C-9 Var-identity check (owner of the form: L-AGG; users: L-AGG, L-ENGINE).** One
  emitted check shape in macros: at site entry, compare each copied var's root with the
  value captured at compile time; mismatch → run the original form. L-AGG uses it for
  `add-row`; L-ENGINE for all five vars. `^:dynamic` or twice-defined names are refused
  at recognition time (shared with FWD's refusal rule).
- **C-10 Recipe column (owner L-ENGINE).** Descriptor kinds (core.vs:6688-6698, fixed
  by U2.1's step protocol — neither ST nor F6 renumbers): each kind carries a recipe —
  **stateless** (1 map, 2 filter, 3 remove, 6 keep, 7 mapcat — today's
  `prog-h-xf-par-safe?` true set, which becomes the column's stateless row),
  **split-merge** (16 dedupe, 17 distinct), **sequential** (everything else), plus
  **`:per-chunk`** as a _site_ recipe (decision (d): `=>>`'s documented per-chunk
  semantics, semantics.md:571-574), never a twentieth kind. L-WALK's ST stage list and
  L-ENGINE's F6a-4 veto read the same table: kinds 4 take / 8 take-while veto a fold
  (plus `halt-when` and any rf not proven `reduced`-free), `:per-chunk` sites exempt.
- **C-11 Hook dispatch order (owner L-HOOKFWD).** Per root form: FWD edge recording
  (`f1-note-def!` precedent) → F1/CF sites → arrow walk → agg arm. Whether the agg arm
  runs before CF normalisation or reads its output is DEC F5-1; the order slot is this
  contract's, the answer is the decision's. Helper/site naming stays per-form
  deterministic regardless of FWD's per-unit state.
- **C-12 Switches (owner L-TOOL; readers own their getenv).** §1e names, appended after
  `VS_RUNG` in `GUEST_SWITCHES`: `VS_F2 VS_F4 VS_F5 VS_F5_TRACE VS_TUPLE VS_STAB_VEC
  VS_LINEVIEW VS_F6 VS_F6_FWD`. Vocabularies (brief :1158-1159): `VS_TUPLE`
  auto/force, `VS_LINEVIEW` auto/force, `VS_F6` `0` = original form, `VS_F6_FWD` on
  under the proof / `why` prints / `0` off. Readers follow the `f1-on?` pattern
  (`analyzer.vs:3888`, `System/getenv`, read once). `VS_F5_TRACE`'s content (tier
  taken; boxed frame = test failure) is L-AGG's; who prints it is DEC EMIT-7.
- **C-13 WHY naming (owner L-EMIT; names minted by L-WALK).** Why lines name
  `<def>/<arity>` and fused helpers `<site>__line-fold<k>`; the names are minted in
  `f1-emit` :4349 (`(str top "__line-fold" k)`) — L-WALK's generalised arm (a) must
  keep that naming or L-EMIT has nothing to read. `w5-why-cur` (SCOPE-OPEN, :9926)
  must stay consistent with whatever name source DEC EMIT-6 selects.

## 4. Consolidated open-decision list

Dispositions: **(a)** SETTLED-BY-RECORD (citation + the answer it dictates) ·
**(b)** SETTLED-BY-PROBE (the deciding probe is named) · **(c)** OPERATOR-ONLY
(genuine fork; options stated; evidence missing named). Count: **(a) 11 · (b) 6 ·
(c) 46** of 63 entries (two entries each merge an LV+TUP duplicate, counted once).

### CF reconciliation — the two CF maps disagree, and it matters

The `u22-readers` copy and the `u22-plan-areas` copy are **not two readings of one
map**; the union below is what the plan folds in, with the supported reading named:

1. **Completeness.** The readers copy (13,066 B) ends mid-sentence in HOOK-1's test
   with a literal `...[truncated 13571 chars]` as its last line — it has **no HOOK-2,
   no FWD row, no collisions, no decision list**. The plan-areas copy (415 lines) is
   complete (CF/ARM/ST/HOOK/FWD + D1–D5 + probes) and its header states it is the
   re-run after the original workflow stopped with `read:CF` producing no result.
   **Supported reading: the plan-areas copy is operative**; the readers copy is used
   only where it is more detailed and not contradicted (ARM-2's door-order test,
   ST-1's neighbour sets).
2. **D-numbering collides.** Readers-copy body references: D1 = "what an unlowered
   canonical form becomes" (= plan-areas D1), D4 referenced from ST-1's neighbour
   sets (`-par-safe-head?` :2661, `-split-merge-head?` :2696), D6 referenced from
   CF-2 = the `acc-unset` terminal's home. Plan-areas: D4 = purity-gate scope,
   D5 = HOOK deletion scope, **no D6 or D7 text exists in either copy**. D-numbers are
   not portable across copies; §4 cites them as CF-Dn (plan-areas) vs CF-RDn
   (readers-only references). The tasking expectation of "CF D1–D7" cannot be met
   from the record: D7's text is in neither file (evidence missing — the truncated
   tail of the readers copy is the only place it could have lived).
3. **Line drift.** Readers at `11b29751fb3a`, plan-areas at `bb4813bbd43e`
   (= `9fb32dd21` + two doc commits; analyzer/macros/core blobs unchanged, per its
   header). Form lines differ accordingly: `-f1-body` :3131 vs :3113, `-f1-arm2`
   :3156 vs :3140, `-f1-arm3` :3165 vs :3149, `-f1-helper` :3178 vs :3181,
   `-f1-bindings` :3212 vs :3203. The frozen list's CF sites match the plan-areas
   copy exactly. **Plan rule: the plan-areas lines are cited; every lane re-greps.**
4. **validate_in.** Readers: CF-1 `both`, ST-1 `both`. Plan-areas: CF `probe-pair`,
   ST `probe-pair` (session work demoted to baseline probes). Not a contradiction of
   substance — the plan adopts: session for baselines, **probe-pair is the gate**
   (L-WALK `validate_in: both`).
5. **Stage semantics reference.** Readers: "U2.1 landed the `rt-call0/1/2` shape."
   Plan-areas names the actual record: descriptor kind table core.vs:6690-6712,
   7221-7230; run records `prog-h-hof-xfprep` :6755 (five slots/stage);
   `prog-h-hof-xfstep`/`xfdone`. **Supported: plan-areas** (named forms + lines);
   L-WALK/L-ENGINE mirror the five-slot layout as loop locals.
6. **Partition doors.** Readers ARM-1/ARM-2: partition of a line view → (a), F-C1a
   carrier → (b). LV's map adds: vanilla's partition carrier over a _view_ is arm
   (a)'s shape to recognise. Both stand, distinguished by parent: view parent → (a),
   vector parent (`prog-h-lzpvcells`) → (b). Written into C-2.
7. **HOOK shape.** Readers split HOOK-1 (retarget) / HOOK-2 (gate deletion);
   plan-areas treats HOOK as one row. Plan follows plan-areas (one row, one lane,
   pair 3) — the split was descriptive, not a seam.
8. **FWD double assignment.** Flagged in the plan-areas copy itself (the F6 prompt
   also carried FWD). Settled by assignment, not by record: **L-HOOKFWD owns FWD**
   (§1); L-ENGINE consumes its edge record via C-11.

### CF (plan-areas D1–D5 + readers-only references + mechanics)

- **CF-D1** `rt-reduce`: runtime value in core.vs, or compile-time-only spelling the
  lowering consumes? (plan-areas D1; readers D1 same question). Evidence both ways:
  brief §2.3/§2.1 name `rt-reduce*` "the native loop"; CHANGES §1d has **no**
  `rt-reduce` row and Unit 1's mechanism emits loops directly (grep: 0 hits in
  analyzer/macros/core). **(c) OPERATOR-ONLY** — pick before L-WALK starts; (i) adds a
  §1d core row (rule-22 amendment), (ii) makes lowering total with arm (d) as the
  universal fallback.
- **CF-D2** ST scope for kinds 13 `take-nth`, 14 `interpose`, 17 `distinct` — in
  neither the brief's nor CHANGES' ST list (core.vs:7221-7230). Run-record evidence
  (core.vs:6755-6760): 13/14 state is loop-local by the row's own criterion; 17's
  seen-set is unbounded and §2.7 already classifies `distinct` as split-merge.
  **(c) OPERATOR-ONLY** — including 13/14 amends the frozen list; the evidence
  recommends 13/14 in, 17 out (arm (d) / C-10 split-merge), but a lane may not widen
  the set quietly.
- **CF-D3** FWD's home + who reads `VS_F6_FWD`: analyzer post-pass over recorded
  edges (`f1-note-def!` precedent; also covers session compiles) vs compile driver
  (CHANGES' "whole-file `vs compile`" phrasing; proof exists only for whole-file
  compiles — which is all `def_elision_world_test` exercises). **(c) OPERATOR-ONLY.**
  L-HOOKFWD owns either way (§1).
- **CF-D4** Does the purity gate extend to :into and :run CTXs? Brief §2.5 keeps
  "Unit 1's guards" unscoped; today the gate is reduce-only (analyzer :3870-3883) on
  the chunked-seq argument; `doseq`/`run!` over a `sequence` source is the chunked
  case again and the proc is side-effecting by definition. **(c) OPERATOR-ONLY** —
  decide before `canonical_form_test`'s evaluation-order fixture is written; the
  fixture pins whichever answer is chosen. (Probe 5 in the plan-areas copy — print
  order under a chunked source — is the evidence to bring to the operator.)
- **CF-D5** HOOK deletion scope for `expand-auto-par-thread-last`: (i) survives for
  user-typed `auto-par>>` minus the gate, (ii) becomes the sequential shape
  everywhere, (iii) dies with the walk's use (a user `auto-par>>` stops expanding).
  CHANGES' "the `auto-par>>` shape deleted" supports (iii); the brief never discusses
  a user-facing removal. **(c) OPERATOR-ONLY.**
- **CF-RD4** (readers-only) Do `-par-safe-head?` :2661-2671 and `-split-merge-head?`
  :2696 merge into ST's kind list / the C-10 recipe column, or stay L06-private
  tables? Readers ST-1 names them "NOT this row's" and defers to its (lost) D4.
  **(c) OPERATOR-ONLY** — evidence missing: the readers copy's own D4 text is in the
  truncated tail.
- **CF-RD6** (readers-only) The `acc-unset` terminal's new semantics (brief §2.1
  terminal counting) live in "the emitter's terminal arm" (readers CF-2) — i.e. in
  `auto-walk-fold`'s terminal (L-WALK) vs a core runtime arm (would follow CF-D1's
  answer). **(c) OPERATOR-ONLY** — decided with CF-D1; no independent record.
- **CF-D7** **No text exists in either CF copy** (see reconciliation ¶2).
  **(c) OPERATOR-ONLY** — evidence missing entirely; the operator/integrator must
  supply or strike the item before the decision list is called complete.
- **CF-D8** `doseq` recognition point: `f1-walk` refuses macro-headed forms
  (`mx-macro-for-head` :4371), so `doseq` over sequence fns needs a pre-expansion
  head exception in the analyzer, or recognition inside `macros.vs` where `doseq`
  expands. **(a) SETTLED-BY-RECORD** — CHANGES §1a's CF row names only
  analyzer/macros walk sites and the plan-areas reading that fits the frozen list is
  the analyzer-side exception; answer: pre-expansion exception at
  `f1-has?`/`f1-walk`, confirmed by its probe 4 (`macroexpand-1` of a `doseq` form
  in THE SESSION) before the fixture is written.

### F6 / fold-split (7)

- **F6-1** K floor's swap analog: (g2) fixes K = `(max floor (ceil-div N P))` and
  names Eve's ten-times rule "as measured in U2.0", but no VS swap-cost number is
  banked (U2.0 2d banked a 1.9 scaling ratio only). (a) F6-0's protocol
  (spawn+join = swap-us, partial crossing = carry-ns, fused-loop ns/row = element
  cost; Eve fold.cljc:179-191's formula shape) vs (b) a differently split two-part
  model. **(c) OPERATOR-ONLY** — pick (a) or name (b)'s extra term before F6-0 runs.
- **F6-2** `pmap-sync` re-pin: contract-only (combiner binds where the engine
  engages; standalone 3-arity keeps today's eager body) vs behaviour change
  (`prog--pmap-sync--3` combines standalone partials). Evidence: semantics.md:547-549
  - core.vs:6267-6268 pin today's contract to VSv1 / `fin_u6_semantics`; no F6 site
    needs (b). **(c) OPERATOR-ONLY** — the §1e semantics.md rewrite cannot be finalised
    until answered.
- **F6-3** S4's set: "the associative reducers" names no list (PLAN.md:365; brief §4).
  (a) lattice-provable `+`/`*` only, (b) auto-par-fuse phase-4's known-associative set
  (`+ * min max conj`, into-shaped merges; docs/auto-par-fuse/README.md:101),
  (c) any `^{:combiner}` rf (= S2, collapses). **(c) OPERATOR-ONLY** — fix the set in
  U2.2-CHANGES before F6a-1 is written; the row's price differs by the reading.
- **F6-4** `fold`'s home/names in core.vs. **(a) SETTLED-BY-RECORD** — corpus
  convention is a code fact: every `prog--<name>--<arity>` row sits with its family
  and the pmap family (:6078-6270) is the engine's; answer: `prog--fold--2/3/4`
  beside the pmap family, helpers `prog-h-fold-*` (also the preflight's need:
  FORWARD-UNDECLARED requires the names fixed before F6c-4 is written).
- **F6-5** F5a's predicate interface for F6a-2: predicate, failure vocabulary,
  `no-fuse` veto shape, deopt door set — named by **no** document. **(c)
  OPERATOR-ONLY** (planner joins L-AGG + L-ENGINE on one interface line in
  U2.2-CHANGES before pair 2 freezes; if F5a lands without it, F6a-2 is written
  against a guess).
- **F6-6** S1's seed: PLAN §2.C's recorded-init read (find `(str/split-lines T)`, use
  T's leaf) vs brief §2.8's view seed (var holds the view; F6 seeds from the view's
  leaf). **(a) SETTLED-BY-RECORD** — §2.8 is the brief's architecture section and the
  later document; CHANGES §1d puts LV/SPL in this same unit ("`fold` … identity
  seeding" beside them) and §2.9 step 3 lowers "over line-aligned byte ranges of the
  view's leaf". Answer: §2.8 governs; L-ENGINE's view arm is written against LV.
- **F6-7** Does `fold_par_test` gain a `=>>` row? Brief §4's list has none, but F6c-5
  moves `=>>`'s dispatch; without a row only the L06 pins (written for the old flush)
  cover it — and `VS_F6=0` restoring the old flush for comparison is itself a
  switch-semantics question. **(c) OPERATOR-ONLY.**

### TOOL (OD-1–OD-6)

- **TOOL-1** B7 mechanism: (A) emitter discipline only (tier 2 never inlines a
  `ThreadUnsafe_` set; transform.py unchanged — spends nothing but leaves no
  tripwire), (B) transform gains a name channel and _excludes_, (C) same channel,
  transform _refuses_ (FATAL). transform.py selects by index alone (:283-297); its
  `.names` sidecar carries no kernel names by design (:986-988, L05).
  **(c) OPERATOR-ONLY** — first build the fixture against a real linked module's WAT
  (TOOL first step 2): if no name channel exists in the real artifact, B/C are
  unimplementable as written and the fork collapses to A.
- **TOOL-2** `VS_STAB_VEC` reader: no row anywhere says where it is read; the done
  bar (§3 line 1, IDENTICAL under `VS_STAB_VEC=1`) is untestable until assigned.
  **(c) OPERATOR-ONLY** — owner is fixed by this plan (L-AGG decides, per TUP's
  `depends_on`: "F5a decides where VS_STAB_VEC is read"); the read site (macros
  compile-time vs port run-time) is the open half, shared with DEC F5-4.
- **TOOL-3** `VS_LINEVIEW` read mechanics: values fixed (auto/force, brief
  :1158-1159), reading form named by no row; core.vs has no getenv call and whether
  `System/getenv` (port export :21202) resolves inside vs.core is UNREAD; the U1
  precedent is a boot cell. **(c) OPERATOR-ONLY** — L-CORE specifies; L-TOOL forwards
  the value verbatim either way.
- **TOOL-4** Self-test strength: CHANGES' checks (`--print-argv`, `--self-test` case
  1. cannot catch a missing array member (case 1 builds its expectation from
     `guest_env_args` itself, :3374). Accept as-is, or add a case (set `VS_F5`, assert
     `--env VS_F5=` in `--print-argv` output + cache key changes)? **(c) OPERATOR-ONLY**
     — (B) makes Unit 1's measured defect mechanically unrepeatable.
- **TOOL-5** Driver repoint ownership: tooling lane / coordinator-as-setup / each
  lane itself. **(c) OPERATOR-ONLY** — this plan provisionally assigns L-TOOL (row
  DRV) because every probe-pair validation rides `pair.sh`; (C) re-derives the same
  fix six times.
- **TOOL-6** Dev-image remake: not a §1e row, but §2 step 1 and every
  `validate_in: both` row silently degrade to pair-only without it.
  **(c) OPERATOR-ONLY** (scheduling) — this plan puts it in the pre-wave (§2).

### EMIT (D1–D8)

- **EMIT-1** Where F2/F3e-IR live: clobox (port) vs analyzer vs jit_wasm pre-pass.
  **(a) SETTLED-BY-RECORD** — PLAN.md:62 gives the explicit sequence + file:line
  (inliner → F3e → F2 → F4 inside `clobox`, after `(il_root root)`) and the brief §4
  files both under Ports; (b)/(c) have no document. Answer: `clobox`,
  `program_runtime.vs` — L-PORTPASS owns; no kernel rebuild follows (clobox is port
  code). Consequence priced in §7.
- **EMIT-2** F3e lands: retire or keep `w5-rung-undemote?` (jit :2244-2250)?
  **(b) SETTLED-BY-PROBE** — `rung_demote_split_test` + `rung_undemote_test` on pair
  1 decide what is observable: if every split frame the emitter half rescued is
  rescued by the pass, retirement is free; any residue keeps it as fallback.
- **EMIT-3** F3r′ storage + narrowing scope: per-slot env keys (both twins share the
  env; backend :864 consumes `jw/w5-range-safe?` with it) vs node-keyed side table
  (jit-only — backend cannot see it, a parity defect) vs recompute-at-emit; scope
  (i) seed+join, (ii) + loop-test narrowing, (iii) + PLAN's scan-bound rule.
  **(b) SETTLED-BY-PROBE** — storage is forced by the twin argument (env keys; the
  side table is eliminated by code fact, backend.vs:858-866), and scope is decided
  by the bar itself: the 5M same-box A/B (`bench_mmap_plain` ≤ 1.10 × `bench_mmap`)
  at each scope step — (i) alone does not move the cursor, whose bound comes from
  the scan, so the probe sequence is (i)→(iii) until the bar moves or scope is
  exhausted and the gap is reported.
- **EMIT-4** Op 68 gating: gated on a new F3-style bit / `VS_F5`, or ungated like
  ops 62-64 (precedents both ways in the same table: 65/66 on F3d, 67 on F3h).
  **(c) OPERATOR-ONLY.** (The operand restriction is **not** open: long-only is
  forced by `pm_addr`'s semantics — a raw scalar answers itself, a Double answers
  its box's offset.)
- **EMIT-5** int? fold scope: guarded parameters only (CHANGES' wording) vs any
  long-typed operand (nilfold's precedent). A parameter's slot does not type 0xF2
  under `w5-rung-mt` (it enters boxed; only the guard alias at :3423-3426 is the
  long), so the general form may be reachable only at the guard alias; ceiling
  `w5-guard-has?` caps at 8 params (:3407). **(c) OPERATOR-ONLY.**
- **EMIT-6** WHY name source: (a) repair slot-49 (`w5-why-def-set!` /
  `uni-self-name-off`, after checking the check-pass-vs-emit ordering suspicion —
  memoised check walk :2089 vs per-member set :12717), (b) cid naming via
  runtime_abi def-module-for stamps, (c) defName in `irfnmeta` (port change, every
  frame's meta moves). **(b) SETTLED-BY-PROBE** — the static experiment: a
  `VS_RUNG=why` compile of `bench_mmap.vs` on the installed pair `61a516ab`, reading
  which of the three sources the fold frames actually carry, before any edit.
- **EMIT-7** Who prints `VS_F5_TRACE`: macros at tier choice (L-AGG), emitters at
  tier-2 arm emission (L-EMIT), or port at execution (excluded by the gate's
  phrasing — it is read at compile time beside `VS_RUNG=why`). Choice-time and
  emission-time traces disagree exactly when a chosen tier fails to emit — the case
  the gate cares about. **(c) OPERATOR-ONLY.**
- **EMIT-8** Pair assignment for §1b's rows (§2 names only F2). **(a)
  SETTLED-BY-RECORD** — derived from §2's own steps: F3e + WHY → pair 1 (§2.3's step
  reads `VS_RUNG=why` on arm (a); PLAN.md:62 puts F3e before F2 in pair 1's
  sequence); OP68 → pair 2 (§2.4 carries F5, its only consumer); F3r′ → pair 3 for
  its test (§2.5 "the tests run on it"), bar graded at the landing.

### F4 / byte-windows (D1–D6)

- **F4-1** What gates `bw_root`: unconditional like the inliner (no `VS_` string
  exists anywhere in program_runtime.vs today), compiler-side read
  (`w5-f3-read-mask` pattern) with the port pass always on, or a new in-kernel env
  read (no precedent in the file). The done bar's `VS_F4=0` A/B needs _some_ off
  position. **(c) OPERATOR-ONLY.**
- **F4-2** Fused scan: port call on `$lf_find` :23746 (no emitter work; a call per
  scan, against §2.4's "one call-free loop") vs emitter-inline SWAR with `i64.ctz`
  (PLAN :63 + brief's "inline scan"; needs an emitter row the frozen list does not
  name — a rule-22 miss to record if chosen). **(c) OPERATOR-ONLY.**
- **F4-3** Inline scan's final-word discipline: mask to valid length (PLAN :347 —
  stated for the _file-range_ source) vs `$lf_find`'s bound discipline (load only
  when `i + 8 ≤ n`, byte tail). Both sound for a leaf window. **(c) OPERATOR-ONLY.**
- **F4-4** `key-base`/`key-len` home: core.vs beside `bw-view`, a port export, or
  pure macros-side rewrite targets with no definition. PLAN :358 names the
  primitives; no §1a/§1c row names their definition site, and F4-6's lowering
  differs by the answer. **(c) OPERATOR-ONLY.**
- **F4-5** `rt-text-ascii-base` placement (rt-text rows :22176 vs INDEX WORD section
  :86469 — the section header argues for the section) + the small-leaf arm: scan
  inside ascii-base (read-only still holds) vs answer 0 and let the door scan
  inline (today's `six_class` caller pattern, gate :22101). The stale-word hazard
  (INDEX WORD header :86478-86480; PLAN C-1.3) constrains both. **(c)
  OPERATOR-ONLY** — `bytewin_test`'s rows differ by the answer.
- **F4-6** Fused door's pin discipline: the door _is_ `leaf_addr` :23738 (pin held
  across the loop, `pm_enter`/`pm_unpin` as in `cs_find` :23793) vs `bw_root` emits
  its own admission under the F5 frame's existing pin. The arm-1 comment
  (macros.vs:3081) names the base computation but no pin. **(c) OPERATOR-ONLY.**

### F5 / aggregation-tables (D-F5-1–D-F5-6)

- **F5-1** Which form `agg-walk-form` recognises: (i) the agg arm runs **before** CF
  normalisation in the hook and stamps its sites `no-fuse` (PLAN §2.D's forms are
  source text; P2's trigger is a source-level shape), or (ii) it reads CF's
  **canonical** form (review table D-2.2/A-2.2: "F5 recognises the pattern after
  F1"; one walk is cheaper). **(c) OPERATOR-ONLY** — the C-11 order slot is fixed;
  this decides what fills it, before L-AGG is written.
- **F5-2** B1's fixed offset — home and value: no doc names the capacity number and
  it is U2.4's block size to choose (fw2 B3 sizes it block + carry + 8). (i) a
  layout constant fixed in U2.2's port rows now, (ii) the bump base is a word
  `open!` computes as frame base + a window constant owned by the F4/U2.4 rows.
  **(c) OPERATOR-ONLY** — U2.2 must not silently pick (i) at a guessed value; C-8
  fixes only the layout promise.
- **F5-3** Tier 1's site spelling: (a) a `loop` over `first`/`next`, or (b)
  `reduce` with a generated step closure deopting through `reduced` (PLAN §2.D
  says the frozen list names the winner; CHANGES' F5a row does not — verified).
  **(b) SETTLED-BY-PROBE** — measure both spellings on probe pair 2 (u0 §E measured
  both over the lazy pipeline; the fused-arm numbers are the missing ones) and
  write the winner into U2.2-CHANGES before the freeze.
- **F5-4** Where `VS_STAB_VEC` is read + where `pscr_promote`'s mode operand comes
  from (explicit operand vs three rows; port read at promotion time vs baked at
  compile time like `VS_F1`). The choices interact: baked = recompile for the A/B
  gate, port read = rerun. **(c) OPERATOR-ONLY** — owner L-AGG (with TOOL-2).
- **F5-5** The state machine's two homes: tier 2 always fully inline (port row only
  for tier 1 / `absorb!`) vs inline-the-probe + call-the-port for reserve/commit
  (one more call/row, priced against the ≈55 ns bar). Also: does tier 2 fall back
  to the port row for nf > 5 / stride-128 shapes? **(c) OPERATOR-ONLY** — and
  whichever way, the plan needs a named agreement mechanism between the two texts
  (today's fixtures separate the tiers only thinly).
- **F5-6** Combiner spec packing F5a→F5p: `open!` argument (packed i64 for nf ≤ 8),
  a word in the generated defn's closure, or a second generated row per site.
  **(c) OPERATOR-ONLY** — small, but every P2 site crosses this seam.

### LV (unclear array, 10 bullets → 11 entries; LV-7/LV-9 merge TUP duplicates)

- **LV-1** Cache location: closure slot (LZSQ precedent, core.vs:1405-1418 /
  `cv_lzhead` program_runtime.vs:21733-21739) vs a cache built in the port itself.
  CHANGES puts the caches in core.vs, LVp puts `seqat` in the port, K4 forbids an
  upcall (brief :802) — the port must read the **same** cache or `identical?` fails
  across walkers. **(c) OPERATOR-ONLY.**
- **LV-2** Claim protocol: brief §2.4:385-386 (claim-first, loser spins) vs
  §2.4:446-449 (loser frees what it made). **(a) SETTLED-BY-RECORD** — CHANGES §1d
  LV states it outright: caches sit "under `lazy-force`'s claim / publish CAS (the
  loser frees what it materialised)", matching `lazy-force`'s own note
  (core.vs:1588-1590, "a losing racer never publishes"). Answer: claim/publish,
  loser frees.
- **LV-3** The +1-live-block bar (brief :607, :1219-1220) vs a frame + per-chunk
  atoms: eager chunk atoms (15,625 at 500k) cannot meet split ≤ 1 ms, and core.vs
  has no atomic CAS on a block word for lazily installing a cache root.
  **(c) OPERATOR-ONLY** — the construction shape (cache root on first read is
  L-CORE's design constraint; whether the bar or the shape yields is the fork).
- **LV-4** Representation: typekey FRAME (census D1, type-byte −1) vs slab struct
  (type-byte 26). **(b) SETTLED-BY-PROBE — the LV-0 probe**: one compiled program
  on the installed pair `61a516ab` building each candidate over the 500k text,
  reading construction ms against the ≤ 1 ms bar and live blocks after a scope
  drops the view (are leaf + caches freed?). THE SESSION cannot run it
  (frame-create is link-renamed there; `vs.memstat`/`lap!` not served). The frame
  route additionally costs a `tally.vs` kernel edit + rebuild (U2.1-CHANGES.md:51's
  named charge, 1,236 + 360 s) and a generic value-form row is unsafe with raw-int
  slots (tally.vs:990-995); the struct route pays the 11 struct-gated core sites +
  `cnt`'s refusal (:8862) + K6b's seal. The probe's answer is written into
  U2.2-CHANGES before any LV code.
- **LV-5** K4k's slot-store promotion (U2.1-CHANGES.md:51's premise that "U2.2's LVp
  row carries the promotion"; CHANGES' LVp row does not list it). **(a)
  SETTLED-BY-RECORD** — code fact: `eve.vs` `_seq_root_kind` (:4644-4658) checks the
  root CID and answers 0 for any frame or struct, and a frame images by identity
  (core.vs:1417-1418); promoting at `reset!`/`swap!` would make
  `(identical? @(atom lines) lines)` false. Answer: **no promotion row exists**;
  U2.1-CHANGES.md:51's premise is discharged as unneeded.
- **LV-6** LVp's pair: §2 names LV/SPL for pair 1, no pair for LVp. **(a)
  SETTLED-BY-RECORD** — LVp is §1c's port half of the LV row and LV's `=`, hash and
  seq go through the port, so pair 1's LV delivery is untestable without it.
  Answer: LVp rides pair 1 (L-SEQPORT's first wave).
- **LV-7** (= TUP-7) "eve FORMAT.md" (§1e) matches no file: candidates
  `vs/docs/extcid-v3-format.md`, `eve/doc/unification/FORMAT-DECISIONS.md` (the
  only FORMAT.md in the tree is `aegis/docs/extcid-v3/FORMAT.md`, with no
  typekey/seqkind section); neither candidate records seqkind or +257 today.
  **(c) OPERATOR-ONLY** — one entry for both maps' duplicates.
- **LV-8** `VS_LINEVIEW` semantics: only "force: split-lines always answers the
  view" is defined (brief :444-445); `auto` is undefined, there is no off value for
  an A/B, and the read mechanics are TOOL-3. **(c) OPERATOR-ONLY.**
- **LV-9** (= TUP-8) `vs/CLAUDE.md` says re-mirror the WAT so the port gate reads
  IDENTICAL. **(a) SETTLED-BY-RECORD** — `scripts/dsl-port-gate:3-6` is the code
  fact: the hand mirrors were deleted (D10-39) and the gate prints **EMITTED**.
  Answer: EMITTED everywhere in this plan; the CLAUDE.md sentence is stale.
- **LV-10a** UNREAD code facts: what `litkind` answers for a FORM frame
  (`leg_collp` :24330-24334); whether `prog-h-seq-plain` chunks kind 5; what
  `prog-h-not-stack` (:5216) does with a view; which `tally_store` arm a fresh
  struct's `rt-struct-set-mut` takes (tally.vs:1553-1580). **(c) OPERATOR-ONLY** —
  evidence missing (four small reads, none done); LV-4's answer decides which of
  these are live questions.
- **LV-10b** Where U1's 34 ms for `line-range-of`'s O(1) build goes (u1/RESULT.md:91,
  against the ≤ 1 ms bar, unattributed). **(b) SETTLED-BY-PROBE** — the LV-0 probe
  reads construction ms for both candidates on the same 500k text; its numbers are
  the attribution this item lacks.

### TUP (unclear array, 12 bullets; TUP-7/TUP-8 merged into LV-7/LV-9 above)

- **TUP-1** `VS_TUPLE=force`: mechanism and "the whole vector deftest set" both
  undefined (brief :445, :1181; PLAN :738, :769; CHANGES :61). TUP's proposed
  mechanism (typed-literal arm treats every vector literal ≤ 127 elements as
  uniform-hinted, `rt-long?` checks each element) and candidate test files are
  labelled UNREAD as the intended set. **(c) OPERATOR-ONLY** — freeze both before
  the build; PLAN.md:203's rider stands (a red forced rerun makes `VS_STAB_VEC=1`
  the default before the freeze).
- **TUP-2** Typed-tuple meta: PLAN.md:734 lists "the per-shape meta constant";
  CHANGES TUPc omits it; census row :22802 says `(meta tuple)` is nil; `root_meta`
  answers nil for a struct (:22856-22859). Both cannot hold for a typed tuple.
  **(c) OPERATOR-ONLY.**
- **TUP-3** int64 store semantics: PLAN.md:190 "checked `num-long`" vs PLAN.md:205
  "the hint never coerces" vs Clojure's `^long` cast (truncates 1.5 → 1). Which
  does `sst_put`'s t=5 arm follow? **(c) OPERATOR-ONLY.**
- **TUP-4** Per-arity shape cell's home: header-map.vs retired offsets
  (500/564/572/632) vs a port-owned table vs a `ThreadUnsafe_` wasm global (rule 12
  applies if so); header-map.vs:8 says "No lane picks a header cell", and a shape
  needs n key names for `shape_register` (sstruct.vs:144-148). **(c)
  OPERATOR-ONLY** — L-SEQPORT cannot write TUP-4 until answered.
- **TUP-5** A tuple's +4 type word / +8 layout: the 0 `init_block_extcid` writes
  (eve.vs:1173-1179) gives `tw_of` 0 → the miss path answers "vector"
  (macros.vs:2151-2167); a typed tuple must never stamp its deftype's layout or
  `rt-field` (:86054) reads its fields by name. **(c) OPERATOR-ONLY.**
- **TUP-6** How `door_tuple_test` makes uniform tuples: PLAN.md:79 schedules no
  tuple op and offers no user constructor. **(c) OPERATOR-ONLY** — the test cannot
  be written until a construction path is named.
- **TUP-9** §2 step 4 names TUP, DOOR, HINT for pair 2 but not TUPc. **(a)
  SETTLED-BY-RECORD** — §0 item 5 + §1d's TUPc row: `rt-indexed?` answers true for a
  tuple only in the landing where `cnt` and `prog--nth--2` are armed, and TUPc's
  test is pair 2's `door_tuple_test`. Answer: TUPc rides pair 2 (L-CORE's second
  wave).
- **TUP-10** Stale lines in CHANGES (seqkind :23340 → :23599; `rt-indexed?` :17414 →
  :16337; cache line :2512 → :2516). **(a) SETTLED-BY-RECORD** — code fact at HEAD,
  verified by both TUP and TOOL maps independently. Answer: re-grep wins; the plan
  cites HEAD lines throughout.
- **TUP-11** core.vs:3207-3208 says the link aliases a bare `nth` to `-c2-nth2`,
  while the census names `prog--nth--2` — which does ARM's arm (b) reach? UNREAD.
  **(c) OPERATOR-ONLY** — evidence missing (one read); L-CORE arms **both** in the
  meantime, so the answer changes no lane's shape, only a comment.
- **TUP-12** Typed-literal class door for code 1 (int32) and code 3 (boolean):
  PLAN.md:205 defines it only for Long and Double. **(c) OPERATOR-ONLY.**

## 5. U2.1's gaps ride where

From U2.1-RESULT.md §5, each gap assigned or explicitly excluded:

| Gap (§5)                                                                                                                               | Rides                         | Why                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| -------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Map rows** — `map-reduce-kv` 2,109 B, `map-reduce-entries` 3,258 B per entry vs < 1,024 bar                                          | **NOT-U2.2** (split below)    | §5 names two next steps; neither is a CHANGES row.                                                                                                                                                                                                                                                                                                                                                                                           |
| ↳ cheaper MapEntry via the tuple                                                                                                       | **NOT-U2.2**                  | TUP's MAPENTRY analysis: feasible but **not in the frozen list**; a 392 B struct rounds to the 576-B class, taking entries 3,258 → ≈2,679 B — still above the bar; needs a third tuple kind (typed, REF fields, per-ref `tally_store`), a flag keeping `mentp`/class apart from a `[k v]` tuple, and turns two census "none" rows into arms. It is not on the 1BRC path. Recommendation carried: a later unit's row on this basis (rule 22). |
| ↳ per-step key decoding from the kernel's key vector (two port exports, ≈690 B/entry expected)                                         | **NOT-U2.2**                  | Named in §5 as a next step; no §1c row carries it and no lane above owns `hm_keys` decoding.                                                                                                                                                                                                                                                                                                                                                 |
| **`sst_alloc_t` flags operand** (sstruct-tuple's RED row)                                                                              | **L-SEQPORT, pair 2** (TUP-3) | It _is_ a CHANGES row (§1c TUP: "the flags operand (U2.1's K6a)"); the kernel half landed in U2.1, the rig `code5_alloc_flags` turns GREEN on this lane's static check. The three-site arity edit is contract C-5.                                                                                                                                                                                                                           |
| **K7** — transduce kept 105.6 B/element vs < 4 B (and `iterate-take-lazy`'s kept 792 B, same retention)                                | **NOT-U2.2**                  | §5: the per-chunk tally scope measured +125 % of the step loop against a 5 % bar and **was not applied** — the fix route itself failed its measurement, and CHANGES carries no K7/tally-scope row. Needs a re-measured design, not a lane.                                                                                                                                                                                                   |
| **K8 local multi-arity fn** — 2.06× vs 2× bar (0 B/call; the last 3 % is the `afn_pick` list walk)                                     | **NOT-U2.2**                  | No CHANGES row touches `afn_pick` or multi-arity dispatch; it is a 3 % miss on a landed mechanism, not a U2.2 shape.                                                                                                                                                                                                                                                                                                                         |
| **CORE-3's three NR rows** (string by characters, list by nodes, `re-seq` as a cursor)                                                 | **NOT-U2.2**                  | §5: they need **new program_runtime exports**; the rows are drafted in `u2.1/core3/port-rows.txt` but CHANGES §1c carries no such row. Correct today through `seq`. They are a port-row amendment (rule 22) if the operator wants them in a later unit.                                                                                                                                                                                      |
| **cat over a lazy inner coll** (walks its cells; ≈ +30 % on xf_bench3's juxt-first-sequence-mapcat row, reviewer estimate, unmeasured) | **NOT-U2.2**                  | No CHANGES row; ST's `mapcat`/`cat` lowering (L-WALK) is over the fused arms, not the lazy-cell walk §5 names, and the +30 % is an estimate with no measurement behind it.                                                                                                                                                                                                                                                                   |
| Older-than-U2.1 reds (`up1_value_model`, `async_protocol_pins` on `strict-equal?`; `pkt_b3_bodies` on `java.lang.Double/def-nan`)      | **NOT-U2.2**                  | §5: red in the same form on Unit 1's pair; pre-existing, no row. They stay named so pair-3's test run is not read as regressing them.                                                                                                                                                                                                                                                                                                        |

## 6. U2.1 lessons checklist

_Verbatim in every lane brief above; a lane that cannot check a line stops and reports
rather than working around it._

- [ ] **Core spellings inside vs.core:** `num-long`, not `long`; `rt-ident?`, not
      `identical?` — names that resolve in a program may name nothing inside the corpus
      (U2.1 charged 30 min, three stops, to exactly this).
- [ ] **Declare forward references** and **run `tools/preflight-mint.py` before every
      corpus mint** (FORWARD-UNDECLARED / FORWARD-NEW; the preflight exists because of a
      6-minute mint stop and a 3-minute relink stop).
- [ ] **A `try` in core.vs lowers into lifted closures** — add no `try` in core.vs;
      if one is unavoidable, the mesh-hook audit (transform.py HOOK_CALLERS) must cover
      the lifted `clo-*` functions. (The F5 arm's `try`/`finally` is program code, not
      core — the lesson binds only where a part lands in core.vs, and none is planned.)
- [ ] **THE SESSION runs the old kernel/pair** — emitter and kernel-port changes
      (L-EMIT, L-PORTPASS, L-SEQPORT, L-PSCR) validate on **probe pairs**, never on
      session behaviour; session-first applies to core.vs forms only.
- [ ] **Deleted names come off `toolchain/serving-names.txt` and
      `.unresolved-callees`** in the same edit (32 stale serving names stopped a link in
      8 s in U2.1). Applies to HOOK's deletions and any rename; `sst_alloc_t` keeps its
      name precisely so neither file moves for it.
- [ ] **`frame-create` is link-renamed in THE SESSION** — session probes of frame
      shapes need `ses-frame-create` doubles (u2.1/core.md L2), and any measurement
      needing real frames or `vs.memstat`/`lap!` (LV-0, WHY's experiment) runs as a
      compiled program on the installed pair, not in the session.

## 7. Risks that change the plan

- **LV-0 goes the frame route → a kernel rebuild enters a unit that carries none.**
  Charge 1,236 + 360 s (U2.1-CHANGES.md:51) plus a `tally.vs` value-form row, and
  L-CORE/L-SEQPORT's pair-1 start slips behind it; the struct route instead adds 11
  struct-gated core sites to L-CORE's pair-1 scope. Either answer changes pair 1's
  price and one lane's shape — which is why the probe is pre-wave, not parallel.
- **F6-0's floor lands at or above the natural chunk (250k at 500k/4w).** Then the
  4-worker done bar (≤ 30 ns/row) is unreachable by construction and the unit must
  say so **before** L-ENGINE is briefed — F6-0 is a pre-lane measurement for exactly
  this reason, and a capped floor is a finding, not a tuning choice.
- **The clobox sequence concentrates three passes in one form (EMIT-1's answer).**
  F3e → F2 → F4 in `clobox` means L-PORTPASS is a serial bottleneck for pair 1 and
  the port re-encode (≈ 601 s measured 2026-11-06, a price CHANGES §2 does not carry
  — rule 19 gap) is on pair 1's critical path; a port breakage found in pair 1 is
  L-PORTPASS's to name before pair 2's port work (L-SEQPORT/L-PSCR) starts on the
  same file.
- **macros.vs/analyzer.vs carry six areas.** CF/ARM/ST, F5a, F6a, HINT, HOOK and FWD
  all edit these two files across three pairs, and §2 mints them in one call
  (173.9 + 112.5 s). Disjoint forms prevent textual collision; they do not prevent
  mint collision — the wave-sequenced landing order in §2 is load-bearing, and any
  lane that starts from HEAD instead of the previous pair's tree (L-ENGINE's
  classifier above all) invalidates it.
- **The SPEC→canonical contract is a two-file handshake.** `f1-emit` (analyzer) and
  `auto-walk-fold` (macros) change in the same edit or the walk rewrites sites into
  a form the other side cannot read — and the failure is a **wrong program**, not a
  compile error, because the walk's output is source. This is why CF+ARM+ST are one
  lane despite spanning two files.
- **Tier-2/tier-1 divergence (F5).** Tier 2 is an inline copy of the probe-and-update
  state machine; tier 1 and `absorb!` call the port's row. A drift between the two
  texts passes both fixture sets and is still wrong; DEC F5-5's answer determines
  whether the plan needs a cross-tier fixture row added to `pscr_agg_test` — if it
  stays unanswered, pair 2 freezes with the risk unpriced.
- **WHY's route (b)/(c) changes L-EMIT's file set.** Route (c) (defName in
  `irfnmeta`) moves WHY into `program_runtime.vs`, colliding with L-PORTPASS/
  L-SEQPORT's pair-1 file and changing every frame's meta shape the other lanes'
  tests pin. The static probe (DEC EMIT-6) runs pre-wave precisely so this is known
  before lanes are staffed.
- **Unfused-path memory is the maxrss bar's real risk.** Any door miss, `VS_F6=0`
  run or deopt rerun fills LV's string cache at ≈ today's vector cost (323 MB at
  500k; U2.0-RESULT.md:57) against done-bar maxrss 98 MiB at 500k/1w. The bar
  therefore grades the door's _hit rate on vanilla_, not the table's size (≈303 KB)
  — a single missed door on vanilla's path fails the unit's headline numbers, which
  is why pair 1's why-read gate (§2) exists.

## 8. Coordinator review — decision dispositions (successor lane, 2026-11-07)

PLAN-DRAFT §§1–7 are adopted. §4's dispositions stand except where this section
overrides. The planner marked 46 items (c) OPERATOR-ONLY under a strict rule; on
review, most are settled by the record, by precedent in the same subsystem, by
coordinator assignment, or by a cheap read/probe assigned as a lane's first step.
Only three items remain genuinely operator-flagged, each with a default applied so
no lane waits; one item is struck as nonexistent. Rule-22 amendments implied by
these dispositions are written into U2.2-CHANGES.md in the same bank.

### 8.1 Closed since the draft

- **LV-4 (representation)** — SETTLED BY THE LV-0 PROBE, banked as
  `LV0-DECISION.md`: **slab struct** (type-byte 26 genus, own shape). Frame build
  25 µs but raw frames are never freed (`tally.vs:1062-1068`) and freeing one
  needs an unbudgeted tally row + kernel rebuild; struct build ≥34× over the
  ≤1 ms bar is attributable to three per-build `rt-var-find`s (core.vs:16216-16252),
  so LV-1's constructor MUST hold shape/word/lay once. C-6's line-view typekey is
  therefore the struct route's. Census D1's frame assumption is superseded;
  seqkind kind 5 stands.
- **LV-10b (the 34 ms attribution)** — closed by the same probe: the cost is the
  per-build var finds, not the block. See LV0-DECISION.md.

### 8.2 Resolved by record / precedent (lanes proceed; flippable by the operator)

- **CF-D1** — `rt-reduce` is a **compile-time-only spelling** the lowering
  consumes; arm (d) is the universal fallback, so lowering is total. Grounds: the
  frozen list carries no §1d core row for it (adding one is the operator's
  amendment, not a lane's); Unit 1's landed mechanism emits loops directly (grep:
  0 `rt-reduce` in analyzer/macros/core). **CF-RD6** follows: the `acc-unset`
  terminal lives in `auto-walk-fold`'s terminal arm (L-WALK).
- **CF-D2** — kinds **13 `take-nth` / 14 `interpose` IN** (they meet the list's
  own criterion: state loop-local in the run record, core.vs:6755-6760); kind
  **17 `distinct` OUT** (split-merge per §2.7 / C-10). Rule-22 amendment written.
- **CF-D3** — FWD lives **analyzer-side** (post-pass over recorded edges;
  `f1-note-def!` precedent in the same file; C-11 already fixes edge recording in
  the analyzer hook). L-HOOKFWD owns it.
- **CF-D4** — the purity gate **extends to :into and :run**: the gate only
  refuses fusion when purity is unproven, and refusal is always the correct
  unfused program; the chunked-seq reordering hazard is identical in those CTXs.
  `canonical_form_test`'s evaluation-order fixture pins it.
- **CF-RD4** — `-par-safe-head?` / `-split-merge-head?` **stay L06-private** in
  U2.2; no frozen row authorises merging them into C-10. Deferred cleanup.
- **F4-3** — final-word discipline = **`$lf_find`'s** (load only when
  `i + 8 ≤ n`, byte tail). The landed primitive's discipline governs; a masked
  past-end load can fault at a page edge.
- **F4-5** — `rt-text-ascii-base` goes in the **INDEX WORD section** (its header
  is the section's subject); small-leaf arm: **answer 0, door scans inline**
  (today's `six_class` caller pattern).
- **F4-6** — the door **is `leaf_addr`** (pin held across the loop,
  `pm_enter`/`pm_unpin` as in `cs_find` :23793). Same-file precedent.
- **F6-1** — K-floor model **(a)**: F6-0's protocol as written (Eve
  fold.cljc:179-191 formula shape). No second model is named anywhere.
- **F6-2** — pmap-sync re-pin is **contract-only (a)**: the combiner binds where
  the engine engages; standalone 3-arity keeps today's body. The VSv1 pin
  (`fin_u6_semantics`, semantics.md:547-549) is itself the record: standalone
  behaviour IS VSv1 behaviour. §1e's semantics.md rewrite proceeds on (a).
- **F6-3** — S4's set is **(b) auto-par-fuse phase-4's known-associative set**
  (`+ * min max conj`, into-shaped merges; docs/auto-par-fuse/README.md:101) —
  the tree's existing tested set. Rule-22 amendment written.
- **TOOL-1** — B7 mechanism is **(B) exclude**: U2.2-CHANGES §1e's own text
  requires the transform.py exclusion + report assertion, indices from the
  kernel's name section or the link map (B7 amendment). The fixture verifies it.
- **EMIT-4** — op 68 is **gated on `VS_F5`** (its only consumer's switch; the
  65/66-on-F3d, 67-on-F3h precedent: feature ops carry their feature's gate).
- **EMIT-5** — int? fold scope = **guarded parameters only** (the frozen list's
  wording governs).
- **TUP-2** — typed-tuple meta is **nil**: census row :22802 + `root_meta`'s
  struct answer are code facts; PLAN.md:734's "per-shape meta constant" does not
  survive them. A meta for tuples is a later amendment if ever wanted.
- **LV-7 (= TUP-7)** — settled by lookup: no `eve/FORMAT.md` exists
  (`git ls-files | grep FORMAT`). The ledger entry's home is
  **`eve/doc/unification/FORMAT-DECISIONS.md`** (the eve tree's FORMAT decisions
  ledger). L-TOOL's first step verifies its scope covers slab struct layout; if
  not, the entry goes to `vs/docs/extcid-v3-format.md` and the lane notes why.
- **F5-1** — `agg-walk-form` recognises **CF's canonical form** (review table
  D-2.2/A-2.2: "F5 recognises the pattern after F1"; C-1 makes the canonical
  form L-AGG's input contract; hook order C-11: FWD → CF → agg). Verification
  step, L-AGG's first: confirm on one P1 site in THE SESSION that the canonical
  form retains the recognisable shape; a contradiction is banked with evidence
  and escalated, not worked around.

### 8.3 Resolved by coordinator assignment / design default (contract text)

- **TOOL-4** — **add the self-test case** (set `VS_F5`, assert the `--env` pair
  in `--print-argv` output and a cache-key change). Unit 1's measured defect
  becomes mechanically unrepeatable; this is test infrastructure, not semantics.
- **TOOL-5 / TOOL-6** — L-TOOL owns the driver repoint and the dev-image remake,
  both pre-wave (already §2). Scheduling calls, not forks.
- **F4-1** — two-layer gate: `bw_root` runs unconditionally like the inliner;
  the `VS_F4=0` A/B position is at the **site** — under `VS_F4=0` the walk emits
  the original call shapes (the `f1-on?` getenv pattern), so no window spelling
  reaches the port. L-PORTPASS verifies the F1 precedent read in its first step.
- **F4-4** — `key-base`/`key-len` are **macros-side rewrite targets with no
  runtime definition**, lowered by `bw_root` on a window to `ws` / `we − ws`
  (C-7); a non-window context refuses at the door (original form).
- **F5-2** — **(ii)**: `open!` computes the bump base as frame base + a window
  constant owned by the F4/U2.4 rows, named in ONE port constant; F5p hard-codes
  it nowhere else. C-8's layout promise is what U2.2 fixes.
- **F5-4 (= TOOL-2)** — `VS_STAB_VEC` is **read port-side in `pscr_promote`**
  (its only consumer): the done bar grades it by rerun (IDENTICAL under
  `VS_STAB_VEC=1`), and a runtime representation choice belongs at runtime, not
  baked per compile. `pscr_promote`'s mode stays an explicit internal operand.
- **F5-5** — tier 2 is **fully inline** (the ≈55 ns/row share of the done bar
  leaves no room for a per-row port call; PLAN §2.D's tier 2 IS the inlined
  state machine). Stride/nf are site constants at compile time, so tier 2 needs
  no nf>5 fallback. The cross-tier fixture row IS added to `pscr_agg_test`
  (§7's unpriced risk is retired by the fixture, not by hope).
- **F5-6** — the combiner spec crosses as **`open!` arguments**: packed bytes
  (one byte/field, C-8's enum), one i64 for fields 0–7 and a second for 8–15,
  defaulting 0. Never a value word.
- **F6-5 → new contract C-14 (owner L-AGG, consumer L-ENGINE).** L-AGG publishes
  the recognition as a named predicate in macros.vs over canonical forms,
  answering the site kind + the refusal vocabulary as keywords shared with
  F5a's own refusals; the `no-fuse` mark F5 stamps is the same mark F6a-2 reads
  as its veto. L-AGG's first banked deliverable is this interface line in its
  STATUS; L-ENGINE codes against the banked line, not a guess.
- **F6-7** — `fold_par_test` **gains a `=>>` row** (a moved dispatch with no
  test row is how regressions ship); `VS_F6=0` restores the old flush for `=>>`
  exactly as for `fold` (C-12's vocabulary).
- **EMIT-7** — `VS_F5_TRACE` is printed by the **emitters at tier-2 arm
  emission** (L-EMIT): the gate cares about the tier actually emitted, and
  choice-time (macros) and emission-time disagree exactly in the failure case.
- **LV-1** — caches live in **core.vs under the LZSQ closure-slot precedent**
  (core.vs:1405-1418), per CHANGES §1d's placement; the port reads the same
  cache through the same `rt-*` accessors `seqat` already uses for core seq
  internals. `line_view_test`'s cross-walker `identical?` rows are the proof.
- **LV-8** — `VS_LINEVIEW`: **auto = door-gated** (the view is used when the
  door proves the source shape), **force = always**. No off value exists
  because the view is a representation: answers are identical either way, so no
  correctness A/B needs one (the done bar's A/Bs are `VS_F6=0` / `VS_STAB_VEC`).
- **TUP-1** — `VS_TUPLE=force` mechanism = **the TUP map's proposal** (typed-
  literal arm treats vector literals ≤127 elements as uniform-hinted, each
  element door-checked); the test set is the vector deftest files the TUP map
  listed + `door_tuple_test`, with L-CORE naming the exact files in its STATUS
  before the run. PLAN.md:203's rider governs a red rerun.
- **TUP-4** — the per-arity shape cell's home is a **port-owned table**
  (L-SEQPORT), registered via `shape_register` with n key names
  (sstruct.vs:144-148). Retired header offsets stay retired; no `ThreadUnsafe_`
  global (rule 12).
- **TUP-5 → contract.** The tuple test (+257 flags) precedes type-word
  classification at every site a tuple can reach; a typed tuple's +8 carries
  the tuple layout word, **never** its deftype's layout (else `rt-field` reads
  fields by name). L-SEQPORT + L-CORE both code to this line.
- **TUP-6** — `door_tuple_test` constructs uniform tuples via
  **`VS_TUPLE=force` literals** (TUP-1's mechanism) and typed tuples via
  `^Stats` typed literals. No user constructor is needed.
- **TUP-12** — the typed-literal door **refuses codes 1 (int32) and 3
  (boolean)** in U2.2: literals keep today's representation (correct, untupled).
  Extending the door is a later unit's row.

### 8.4 Converted to a lane first-step read/probe (evidence was missing)

- **LV-10a** — four small reads (`litkind` on a FORM frame; `prog-h-seq-plain`
  on kind 5; `prog-h-not-stack` on a view; the `tally_store` arm a fresh
  struct's `rt-struct-set-mut` takes): L-CORE/L-SEQPORT first steps, answers
  banked in their STATUS. With LV-0 = struct, the tally_store read is live; the
  frame reads are answered for the record.
- **TUP-11** — one read (link alias: bare `nth` → `-c2-nth2` vs
  `prog--nth--2`): L-CORE first step; both are armed meanwhile (plan §4 stands).
- **TOOL-3** — one session probe: does `System/getenv` resolve inside vs.core?
  If yes, the `f1-on?` pattern; if no, a boot cell per the U1 precedent.
  L-CORE runs it before writing the `VS_LINEVIEW` reader.
- **F4-2** — **port call on `$lf_find` first** (no new emitter row; the frozen
  list names none). Pair 1's bytewin/fold measurements decide: if the call
  measurably costs the row budget, an emitter-inline SWAR row comes back as a
  rule-22 amendment request **with the measurements attached**.

### 8.5 Operator-flagged (defaults applied; nothing blocks on these)

- **CF-D5** — HOOK deletion scope. DEFAULT: **(iii)** per U2.2-CHANGES' text
  ("the `auto-par>>` shape deleted"). This is the one user-facing removal in
  the unit (a user-typed `auto-par>>` would stop expanding); it lands in
  **pair 3**, so the operator has pairs 1–2 to flip it to (i)/(ii).
- **TUP-3** — int64 store semantics. DEFAULT: **checked `num-long`** (PLAN
  :190, the arm-specific statement; throws on out-of-range AND on fractional
  values — no silent truncation), consonant with the operator's checked-
  arithmetic ruling. PLAN :205 / Clojure's truncating `^long` cast is the other
  reading. Flagged as a genuine semantic fork; the fixture pins the default.
- **LV-3** — the +1-live-block bar **stands as the operator wrote it**
  (brief :607, :1219-1220); L-CORE designs cache-root-on-first-read under it.
  Escalation happens only on a measured failure, with numbers.

### 8.6 Struck

- **CF-D7** — **no such decision exists**: neither CF copy contains D7 text
  (plan-areas carries D1–D5; the readers copy's D-references are D1/D4/D6, all
  dispositioned above). The tasking expectation of "CF D1–D7" does not match
  the record. Struck, not escalated.

### 8.7 Remaining (b) probes (unchanged from §4)

EMIT-2 (pair-1 demote tests), EMIT-3 (scope by the 5M A/B bar, steps (i)→(iii)),
EMIT-6 (pre-wave static name-source compile on the installed pair), F5-3
(tier-1 spelling measured on pair 2, winner written into CHANGES before the
freeze).
