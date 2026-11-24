# CF — the canonical form: rows CF, ARM, ST, HOOK, FWD

_Read-only area map for the U2.2 planning workflow, re-run after the original workflow was stopped
(journal line 6: `read:CF` started, no result). Read at HEAD `bb4813bbd43e` on `claude/vs-1brc-o4c`
(= `9fb32dd21` + two banking/doc commits; the analyzer/macros/core blobs are unchanged from
`9fb32dd21`, so line numbers agree with the banked TUP/LV maps where they overlap). Sources read:
`U2.2-CHANGES.md` §1a/§2/§3, the brief (`docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md`)
§2.1, §2.4, §2.5, §2.7, §2.8, §2.9, §4-U2.2, `vs/bench/runs-2026-11-05/cspeed/PLAN.md` §2.C F1,
`U2.1-RESULT.md`, and the code: `vs/src/vs/analyzer.vs` (11,438 lines), `vs/src/vs/macros.vs`
(5,033), `vs/src/vs/core.vs`. Unlike the CHANGES list's 3605388ae lines, every line below is a
HEAD line I read — the CF sites happen to match the frozen list exactly (`auto-walk-has?` :3824,
`f1-on?` :3885, `auto-walk-fold` :3222, `-estimate-seed-size` :2789); HINT's `-leg-slab-body`
already drifted (:1979 → :1973), so every lane re-greps its own rows._

**What exists today (the baseline every row builds on).** Unit 1's F1 is a two-file mechanism.
The analyzer (`analyzer.vs:3804-4427`, the WHOLE-PROGRAM HOOK + F1 sections) walks each root-scope
top-level form of a program namespace once (`auto-walk-analyze` :4417): first the F1 walk
(`f1-walk-top` :4404 → `f1-walk` :4362 → `f1-site` :4218), then, if the form still holds an arrow,
the `->>`/`->` walk (`vs.macros/auto-walk-form`). `f1-site` recognises exactly two spellings —
`(reduce F INIT CHAIN)` with CHAIN nested len-3 `map`/`filter`/`remove`/`keep` calls over one seed
(:4218-4231), and `(transduce XF F INIT X)` with XF one len-2 step or a `comp` of them
(:4232-4255) — under the symbol check (the head and step names must resolve to `clojure.core`:
no local, no ns def, not `:refer-clojure`-excluded, no user macro; `f1-core-head?`, and the bare
names the emitter writes must pass too, `f1-emit-names-ok?` :4330) and, for `reduce` only, the
purity gate (`f1-step-pure?` :4213 over `f1-purity`/`f1-arg-purity`; chunked seqs realise ahead,
so an impure step fn refuses the site). A recognised site becomes a SPEC vector
`[mode F INIT kinds fns X direct k helper]` handed to `vs.macros/auto-walk-fold` (`macros.vs:3222`,
SPEC comment :3050-3082), which emits a `let` with three run-time arms: arm 1, a LineRange, as a
generated top-level defn `<top>__line-fold<k>` (`-f1-helper`, :3181ff, fields read via
`-f1-lr-field` :3173 against `-leg-layout` of `vs.core/LineRange`); arm 2, indexed, via
`(vs.core/rt-indexed? s)` (`-f1-arm2` :3140); arm 3, the seq walk (`-f1-arm3` :3149). The step
body is `-f1-body` (:3113): a per-kind `cond` with exactly four kinds (`map`, `filter`, `remove`,
`keep`), a `reduced?` exit at the terminal, and for `transduce` one completion call
`(F r)` after the loop (:3266-3268). Site numbering and helper naming are per-top-level-form and
deterministic (the mx-stamp rule, `f1-walk-top`'s comment). `f1-has?` (:4182) is the cheap
pre-test and fires only on `reduce`/`transduce` heads; `auto-walk-has?` (:3824) fires only on
`->>`/`->`. There is **no** `rt-reduce`, no `acc-unset`, no `agg-walk-form` and no FWD machinery
anywhere in analyzer/macros/core at HEAD (grep: 0 hits each) — CF creates the spelling, ST widens
`-f1-body`'s kind table, HOOK retargets the arrow walk, FWD is greenfield.

## Rows

### CF — normalisation to `(rt-reduce CTX SRC XF RF INIT)`

- **files/forms:** `analyzer.vs`: `auto-walk-has?` :3824, `f1-on?` :3885 (the `VS_F1` switch
  read, :3888), `f1-has?` :4182, `f1-step-kind` :4200, `f1-site` :4218-4255, `f1-emit` :4331,
  `f1-walk` :4362, `f1-walk-top` :4404, `auto-walk-eligible?` :4409, `auto-walk-analyze` :4417;
  the SPEC hand-off to `macros.vs` `auto-walk-fold` :3222. `macros.vs`: `expand-auto-explain`
  :1446 (the diagnostic that must print each spelling's CTX).
- **design (brief §2.5, §2.1):** every reduce-shaped spelling normalises to the one form with its
  CTX tag (`:transduce` / `:reduce` / `:into` / `:run`): nested calls, `->>` chains (HOOK),
  `transduce`, `into` with an xf, `run!`/`doseq` over sequence fns, and `reduce` over
  `sequence`/`eduction` — the last only when the view is the form's own SRC argument, unbound,
  with pure stages (the §2.4 fused-temporary proof; a held `sequence` walks its cache and is
  never re-run). XF is rebuilt from the spelling's chain into a composed transducer (identity
  when there are no stages); the no-init arity `(reduce f coll)` normalises with INIT =
  `acc-unset`, a loop-local terminal state counted after the stages run (first item reaching
  the terminal becomes the accumulator with no call to `f`; a stage completion that flushes —
  `partition-all` — feeds the same terminal). Unit 1's guards are kept verbatim: the
  `clojure.core` symbol check and the purity gate.
- **mechanics against today's code:** (1) `f1-site` gains four site shapes it refuses today:
  `into` (4-arity with xf), `run!`, the 3-form `reduce` (n=3 → `acc-unset`), and seeds that are
  `(sequence …)`/`(eduction …)` calls (today any seed form is accepted as X and the chain walk
  simply ends there — the fused-temporary case must instead decompose the view's xf into the
  stage list and mark the site rerun-licensed, while a seed that is a local/var stays a held
  view and is not fused). (2) `f1-has?` gains the `into`/`run!` heads with arity guards (it is
  the walk's cheap trigger; missing a head means the spelling silently never normalises).
  (3) `doseq` is the hard shape: it is a macro, and `f1-walk` refuses macro-headed forms
  (`mx-macro-for-head`, :4371) because a macro receives its arguments as data. Recognising
  `doseq` over sequence fns therefore needs an explicit head exception at the
  `f1-has?`/`f1-walk` level (before expansion), or recognition inside `macros.vs` where `doseq`
  expands — the row's site list names only the analyzer, so the exception is the reading that
  fits the frozen list. (4) The SPEC contract between the two files changes: `[mode F INIT
  kinds fns X direct k helper]` → the canonical form plus stage records; whoever owns both
  sides (this lane) must move them together, and `auto-explain` must print the new form.
  (5) Completion semantics are CTX-dependent (§2.1's table): `:transduce` calls the completion
  of `(XF RF)` exactly once, also after a `reduced` stop (today's `(F r)` at macros :3266 is
  this, for the one-step case); `:reduce` wraps RF in `completing`-identity — RF's 1-arity is
  never called, the stages' completions flush into RF's 2-arity; `:into` is `:transduce` over
  `conj!`/`conj` with the target's meta kept; `:run` is `:reduce` with a proc RF and INIT nil.
- **test:** `canonical_form_test` (new, `vs/test/vs/canonical_form_test.vs`): each spelling's
  CTX in `auto-explain`; each answer equal to its unfused Clojure form incl. §2.1's completion
  fixtures; completions counted (exactly once on `(xf rf)` for `:transduce`/`:into`, never on
  `rf` for `:reduce`); a local named `map` not rewritten; evaluation order with a printing
  step; a held `sequence` not re-run (`realized?` true, `identical?` holds).
- **validate_in:** probe-pair (probe pair 1, CHANGES §2.3). Baseline answers are session
  probes (see Probes).

### ARM — the source-arm table

- **files/forms:** `macros.vs`: `auto-walk-fold` :3222 (the arm dispatch :3251-3263 today:
  `line-range?` → `rt-indexed?` → seq walk), `-f1-arm2` :3140, `-f1-arm3` :3149, `-f1-helper`
  :3181ff; `analyzer.vs`: `f1-emit`'s helper rule :4345-4350 (arm 1 only where the seed can be
  a LineRange — a symbol or a call, not a literal — and only in a top-level def).
- **design (brief §2.5):** the three arms become the source-arm table, chosen at run time by
  one door test on SRC: **(a)** byte window — string leaf, line view, file range (U2.4), with
  `split-lines` fused in; a partition of a line view is arm (a); **(b)** indexed — vector or
  builder by index, and F-C1a's partition carrier `prog-h-lzpvcells` (`core.vs:7329`, over
  items [i, e) of its parent vector) recognised as arm (b) over the parent's range, reading
  the parent's own items so `identical?` holds; **(c)** range by arithmetic (new); **(d)** the
  cursor walk (today's arm 3, generalised). A hint chooses the specialised arm; the door test
  always stays (Q2 / PLAN D-1.2 — HINT's row, not this lane's, but the door's shape is).
- **mechanics:** arm (a) generalises today's LineRange-only helper defn: the emitted defn
  pattern (`<top>__line-fold<k>`, its own top-level defn so THE INLINER works in its root and
  a user `=` in the other arms cannot veto its unboxed frame) must now serve a STRING_LEAF
  seed and the line view as well; for a string leaf the loop walks F4's window locals and
  materialises with `bw-view` only on escape (today arm 1 calls `vs.core/bw-view` per line,
  :3196). The door gains the view's typekey test (LV's row defines it) and the leaf test
  (DOOR's STRING_LEAF CID row). Arm (b)'s door is `rt-indexed?` (`core.vs:16337`, one line:
  `(prog-h-pred-uvec? x)`) — TUPc extends it to tuples in the same landing, so the door test
  this lane emits is a call whose meaning another lane widens; the F-C1a carrier is a lazy-seq
  cell value at run time, not an indexed value, so recognising it needs a run-time kind test
  on the carrier plus the parent's [i, e) — a contract with core/LV, not a form this lane owns.
  Arm (c) needs the range value's kind test (a finite `(range n)` is an eager builder under a
  lazy carrier today, brief §2.2). Arm (d) is the fallback for every SRC the door refuses,
  including a held view (walks its cache, §2.4).
- **test:** `canonical_form_test` per arm (each arm's answer equal to the unfused form, incl.
  F-C1a partitions as arm (b)); `fold_fusion_test` (exists, must stay green).
- **validate_in:** probe-pair (pair 1, with LV and F4 — CHANGES §2.3 names exactly this
  combination, because arm (a) cannot be written before LV-0 settles the view's
  representation).

### ST — the stage set

- **files/forms:** `macros.vs`: `-f1-body` :3113-3135 (the per-kind `cond` — today `map`,
  `filter`, `remove`, else-`keep`), `-f1-bindings` :3203 (evaluation order), `auto-walk-fold`'s
  views loop :3240 (per-fn temps/beta flags — the state temps join here); `analyzer.vs`:
  `f1-step-kind` :4200 (today: len-3/len-2 `map`/`filter`/`remove`/`keep` only — the
  recognition widening is this lane's analyzer half). The semantic reference for every stage's
  step/completion is core's landed step protocol: the descriptor kind table (`core.vs:6690-
  6712, 7221-7230`), the run records (`prog-h-hof-xfprep` :6755 — five slots a stage: kind,
  arg, state, count lo/hi), `prog-h-hof-xfstep`/`prog-h-hof-xfdone` (the flush).
- **design (brief §2.5; CHANGES row ST):** the lowering adds **every stateless descriptor**
  (kinds 1 `map`, 2 `filter`, 3 `remove`, 6 `keep`, 7 `mapcat` — `cat` is kind 7 with the
  identity fn, `core.vs:13271`); **the stateful ones whose state is a loop local**: 4 `take`,
  5 `drop`, 8 `take-while`, 9 `drop-while`, 12 `map-indexed`, 18 `keep-indexed`, 16 `dedupe`,
  11 `partition-all`, 15 `partition-by`; and `mapcat` as an inner reduce bounded by `reduced`.
  A stateful stage's completion runs at the loop's end under §2.1's CTX rule (a
  `partition-all`/`partition-by` flush feeds the stages after it and then the terminal — for
  `:reduce` into RF's 2-arity, never its 1-arity; the `acc-unset` terminal counts the flush
  too). A kind-19 fn stage (a user `(fn [rf] …)`, `cat`'s general case, anything composed
  with a descriptor — `prog-h-hof-stages`, `core.vs:6713-6721`) is lowered only when it is a
  small pure xf the pass can inline (§2.5); otherwise the form stays on arm (d)'s generic
  step run.
- **mechanics:** each new kind is a new `-f1-body` arm plus, for stateful kinds, extra loop
  bindings minted per stage (counter for take/drop, index for map-indexed/keep-indexed/
  take-nth-shape counts, done-flag for drop-while, last-value + has-last for dedupe, an open
  chunk builder + its flush for partition-all/partition-by) — the run record's five-slot
  layout in core is the shape to mirror as loop locals. Early stop: `take`/`take-while` exit
  through the same `reduced?` terminal test `-f1-body` already emits (:3132-3135); `mapcat`'s
  inner reduce must stop the outer loop on a `reduced` from the inner one, not just skip.
  Recognition and lowering must move together: a kind `f1-step-kind` recognises but
  `-f1-body` cannot emit silently degrades the site to a wrong loop, so the kind list lives
  in exactly one place per file and the two lists are the same list.
- **test:** `canonical_form_test` (the stage rows, incl. the §2.1 fixtures:
  `(transduce (partition-all 2) conj [1 2 3])` → `[[1 2] [3]]`, the no-init `partition-all`
  flush fixture, counted completions).
- **validate_in:** probe-pair (pair 1).

### HOOK — the `->>` hook emits the canonical form; the cost gate and `auto-par>>` die

- **files/forms:** `analyzer.vs`: THE WHOLE-PROGRAM HOOK :3804-3822 (the ruling comment),
  `auto-walk-has?` :3824, `auto-walk-analyze` :4417-4427 (F1 first, then the arrow walk);
  `macros.vs`: `auto-walk-form` :2876, `auto-walk-list` :2888 (the `->>` arm :2894-2900 →
  `expand-auto-par-thread-last*` :2929, which writes the `auto-par>>`/`auto>>` call),
  `expand-auto-par-thread-last` :2830-2835, `-gate-fires?` :2811-2813, `-estimate-seed-size`
  :2789-2809 (DELETE), `m-auto-par-min-size-get/set` :547-553.
- **design (brief §2.5 normalisation; §4-U2.2 hook row; CHANGES row HOOK):** a `->>` chain
  that is reduce-shaped normalises to the canonical form through the same site machinery as
  CF (the hook is where `->>` spellings enter — today the F1 walk never sees inside a `->>`
  chain's eventual shape because the arrow walk rewrites it first into an `auto-par>>` call).
  The compile-time cost gate and the `auto-par>>` shape are deleted: parallel work goes only
  through the F6 engine (F6a/F6c), never through a threaded expansion. `auto_par_fuse`'s
  "inverts" clause is retired (its other pins stand).
- **mechanics:** the deletion is smaller than it looks, and must stay that size.
  `-estimate-seed-size`'s only caller is `-gate-fires?`; its only caller is
  `expand-auto-par-thread-last`; its only walk caller is the `->>` arm via
  `expand-auto-par-thread-last*`. The shared threading machinery the other spellings use —
  `path-thread` :2552, `transducify-thread` :2596, `transducify-auto-par` :2770, the
  `flush-*` group machinery (:2576-2748, which emits `pmap-sync`/`partition-all` for the
  explicit `=>`/`=>>` spellings) — is **not** HOOK's to delete: those are user-typed parallel
  spellings whose engine is F6c's row. What dies is the gate (so `-estimate-seed-size` and
  `-gate-fires?` go, and the done-bar grep `estimate-seed-size` = 0 passes — the string also
  occurs in the comments at :2789-2835, which are rewritten with the forms) and the walk's
  parallel target (`expand-auto-par-thread-last*` stops writing `auto-par>>` for walked
  forms). `m-auto-par-min-size` state (:547) loses its only reader when the gate dies — a
  dead state row to name in the edit, not silently keep. Order inside `auto-walk-analyze`
  matters: F1 already runs before the arrow walk (:4420-4421), so a `->>` chain whose
  threaded result is a reduce spelling must be recognised by the F1 side — i.e. the
  normaliser learns the threaded shape (thread-last insertion) rather than the arrow walk
  expanding first and F1 pattern-matching the expansion.
- **test:** the done-bar greps — no `->>` expansion contains `pmap-sync` or `partition-all`;
  `grep -c 'estimate-seed-size' vs/src/vs/macros.vs` = 0; `auto_par_fuse` with its "inverts"
  clause retired; hostless `thread-last` ≤ 1.1 × `transduce` (done bar — this row is why).
- **validate_in:** probe-pair (pair 3, with F6 and FWD — CHANGES §2.5).

### FWD — the def-elision proof

- **files/forms:** **no existing site.** Grep at HEAD: `F6_FWD`, `F6-FWD`, `def-elision` — 0
  hits in analyzer.vs, macros.vs, core.vs. The nearest machinery is the analyzer's per-unit
  def bookkeeping: `f1-note-def!` / `f1-verdicts` (:3894-3903 — every root-scope defn of a
  program namespace is noted with a purity verdict, redefinition and `^:dynamic` already
  tracked as "unknown"), called from `auto-walk-eligible?` :4411 for every root form, walked
  or not; and the switch-read precedent `f1-on?` :3885-3892 (`System/getenv`, read once, an
  atom). CHANGES (§1a) puts the row in the analyzer/macros table with the site given only as
  "the def-elision proof (§2.8)".
- **design (brief §2.8; RULINGS-2026-11-06 Q1):** when a whole-file `vs compile` proves a
  top-level def's only reader at this epoch is one fold, the compiler may skip building the
  def's value the generic way (`VS_F6_FWD` on by default under the proof; `why` prints
  `F6-FWD <ns>/lines`); refusal on a redefined or dynamic name. For `lines` the proof's
  purchase is typing, not elision of the value: `str/split-lines` answers the line view in
  O(1) (LV/SPL), the var holds the view, F6 seeds from the view's leaf, and the fold's door
  test is decided at compile time and kept as a guard. Every later route to the var
  (`var-get`, `resolve`, `alter-var-root`, a REPL `eval`, a new namespace) sees the vector of
  lines — no stub, no materialise-on-read var. (`text` elision is U2.4, gated on §6 A — not
  this row.)
- **mechanics:** the proof needs what no current pass computes: the unit's def→reader edges.
  The analyzer analyzes one root form at a time (the hook is per-form), so the edges must be
  recorded as forms are analyzed (the `f1-note-def!` precedent — an atom accumulating per-unit
  state, reset per unit) and the proof discharged after the unit's last form, or in the
  compile driver that holds the whole file. The refusal conditions reuse the verdict
  machinery's own facts (a name defined again, a `^:dynamic` name). The `VS_F6_FWD` read has
  no home yet either: the only getenv precedent in the compiler is `f1-on?` (analyzer), and
  TOOL's row only carries the switch through `vs-wasm-leg`'s `GUEST_SWITCHES` — something in
  the compiler must read it, and the frozen list does not say what.
- **test:** `def_elision_world_test` (new): under the proof, `VS_F6_FWD=why` prints
  `F6-FWD <ns>/lines`, live blocks across the def ≤ +1, split-ms ≤ 1 ms; a later `eval`,
  `var-get`, `resolve`, `alter-var-root` on `lines` each see the vector of lines; a `lines`
  redefined later in the unit refuses the proof; `VS_F6_FWD=0` prints nothing and answers
  the same.
- **validate_in:** probe-pair (pair 3).

## depends_on

- **LV (line view)** — ARM(a)'s door test for the view and its partition recognition; FWD's
  `lines` case (the var holds LV's view; SPL's O(1) answer). LV-0 (frame vs slab struct) is
  LV's open decision; ARM(a)'s helper-defn shape cannot be finalised until it settles —
  CHANGES §2 puts CF+ARM+LV in probe pair 1 together for this reason.
- **F4 (byte windows)** — ARM(a) over a string leaf walks F4's window locals; today's arm 1
  materialises every line with `bw-view` (macros :3196), F4 is what removes that where the
  line does not escape.
- **TUP / HINT** — ARM(b)'s door is `rt-indexed?`, which TUPc widens to tuples in this same
  landing (with `cnt` and `prog--nth--2` armed together, per the census rule); HINT's typed
  door chooses the specialised arm inside the door this lane emits (the door test itself
  stays, Q2). CF emits the call; the meaning widens under it.
- **F6a / F6c** — FWD's consumer (the engine seeds from the view's leaf; the var-identity
  checks are F6a's row, §2.7) and the `:run` CTX's engine. HOOK's deletion is only safe
  because F6's engine is the parallel path that replaces `auto-par>>`.
- **U2.1's landed step protocol** (core.vs `prog-h-hof-xfstep`/`xfdone`, the run records) —
  the semantic reference ST's emitted completions must match; U2.1's pair 61a516ab is the
  probe-pair base and the session's baseline.
- **TOOL** — `VS_F6_FWD` (and `VS_F6`) reach the guest only through TOOL's `GUEST_SWITCHES`
  row; FWD's proof is inert until the switch plumbing lands (pair 1 carries the plumbing).

## blocks

- **F5a (`agg-walk-form`)** — P1/P2 recognition reads canonical forms, and its tier-1 helper
  call is legal _inside the fused arm only_: it needs ARM's emitted shape and CF's stage
  records as its input contract. Probe pair 2 is CF+ARM landed first, then F5.
- **F6a / F6c** — S1–S4 recognition and the fold engine consume the canonical form (the
  `(rt-reduce CTX SRC XF RF INIT)` spelling, the CTX tags, the `acc-unset` marker are this
  lane's to define, once, as the cross-lane contract); FWD's edge record is what F6c's
  seeding reads.
- **EMIT (WHY row)** — the why lines must name `<site>__line-fold<k>`: those names are
  minted here (`f1-emit` :4349: `(str top "__line-fold" k)`), and ARM's generalised arm (a)
  must keep the naming or WHY has nothing to read.
- **The done bar's Tables A–C rows** — `transduce`, `thread-last`, `lazy-nested`,
  `eduction`, `sequence` (inline), `reduce-range`, `vec-reduce-plain`, `vec-transduce`,
  `into-xf` at ≤ 10 × the `loop` row, each reported with the arm that ran it; a row on arm
  (d) is a named gap. `thread-last`'s row is HOOK's direct consequence.

## files_owned

- `vs/src/vs/analyzer.vs` — the hook + F1 sections (:3804-4427): `auto-walk-has?`,
  `auto-walk-skip-head?`, `f1-on?`, `f1-has?`, `f1-step-kind`, `f1-site`, `f1-emit`,
  `f1-walk`, `f1-walk-top`, `auto-walk-eligible?`, `auto-walk-analyze`; FWD's proof state
  and the `VS_F6_FWD` read, if the planner lands them analyzer-side (see Unclear D3).
- `vs/src/vs/macros.vs` — `auto-walk-fold` and its `-f1-*` helpers (:3050-3273); the arrow
  walk's `->>` arm (`auto-walk-list` :2888-2900, `expand-auto-par-thread-last*` :2929,
  `expand-auto-par-thread-last` :2830, `-gate-fires?` :2811, `-estimate-seed-size` :2789 —
  deleted); `expand-auto-explain` :1446 (prints the canonical form).
- `vs/test/vs/canonical_form_test.vs` (new); `vs/test/vs/def_elision_world_test.vs` (new,
  FWD); the `auto_par_fuse` "inverts" clause retirement in
  `vs/test/vs/auto_par_fuse_test.vs` (shared with TOOL's test rows — one owner to be named
  by the planner).
- NOT owned: `core.vs` (an `rt-reduce` runtime row, if D1 goes that way, is a new §1d row
  for the planner to assign), the `-leg-*` helpers (HINT/TUP), `agg-walk-form` (F5a).

## risks

- **§1a is one file pair carrying four areas.** CF, F5a, F6a and HINT all edit
  `analyzer.vs`/`macros.vs` (F5a's `agg-walk-form` is a new macros.vs form; HINT's
  `-leg-hint-code`/`-leg-slab-body` are macros.vs :1925/:1973; TUP owns analyzer
  `lit-meta-wrap` :1641 and `native-field-hints` :2636). The forms are disjoint; the files
  are not, and CHANGES §2 mints the five files in ONE call ([price:mint-file] analyzer
  173.9 s, macros 112.5 s). Lanes editing these files in parallel will collide at the mint
  even with disjoint forms — the planner must serialize the edits or land them on one
  branch in sequence.
- **The SPEC→canonical contract is a two-file handshake.** `f1-emit` (analyzer) and
  `auto-walk-fold` (macros) must change in the same edit; a half-landed contract rewrites
  sites into a form the other side cannot read, and the failure mode is a wrong program,
  not a compile error (the walk's output is source).
- **Widening spellings widens the purity question.** The gate exists because chunked seqs
  realise a chunk of step fns ahead of the reducing fn. `into` and `run!`/`doseq` over
  sequence fns have the same chunking on their source side; if their sites are fused
  without the gate, evaluation order against the terminal fn changes observably
  (`canonical_form_test`'s "evaluation order with a printing step" fixture is exactly the
  pin that would catch it — see D4).
- **HOOK's blast radius is the whole auto-par surface.** `auto-walk-form` is also how
  user-typed `auto>`/`auto>>`/`=>` shapes are reached (`expand-by-name` maps the names,
  macros :4463-4785); deleting past the gate + the walk's `auto-par>>` target — into
  `path-thread`/`transducify-*` — breaks spellings HOOK does not own.
- **Determinism.** Site numbers and helper names are fixed by the top-level form alone
  (mx-stamp). Any normalisation that numbers sites across forms, or makes a helper name
  depend on unit state, breaks byte-identical mints; FWD's per-unit edge state must not
  leak into naming.
- **ARM(a) is written against an undecided representation.** If LV-0 goes the frame route,
  arm (a)'s field reads are `rt-field` against a layout (today's `-f1-helper` pattern); if
  the slab-struct route, they are the struct arms. Writing ARM(a) before LV-0's deciding
  probe lands risks a rewrite of the most expensive arm.

## unclear (genuine forks, with evidence)

- **D1 — is `rt-reduce` a runtime value or a compile-time-only spelling?** The brief §2.3
  table maps `reduce`/`transduce` to "`rt-reduce` with CTX", and §2.1 names `rt-reduce*`
  "the native loop" — but the frozen list's §1d (core.vs) has **no `rt-reduce` row**, and
  Unit 1's mechanism never emits a runtime call: the analyzer hands a SPEC to
  `auto-walk-fold`, which emits loops directly. If lowering is total (arm (d) covers every
  canonical form), no core row is needed and `rt-reduce` is a spelling the lowering
  consumes, like the SPEC. If an unlowered canonical form must still run (stages the pass
  cannot inline, a form produced after the lowering pass), a core.vs `rt-reduce` must exist
  and §1d needs a new row (rule 22 amendment). The record supports both readings; the
  planner must pick one before CF is written, because it decides whether CF's deliverable
  includes a core.vs contract.
- **D2 — ST's scope: kinds 13, 14, 17 are in neither the brief's nor CHANGES' list.**
  `take-nth` (13), `interpose` (14) and `distinct` (17) are descriptors (core.vs:7221-7230)
  omitted from row ST's stateful list. The run-record evidence (core.vs:6755-6760) splits
  them: 13's state is a count in two halves — a loop local by the same shape as
  `map-indexed` (named in the row); 14's state is a started flag plus its sep arg — also a
  loop local; 17's state is an unbounded seen-set — **not** a loop local in any bounded
  sense, and §2.7 already classifies `distinct` as split-merge, not stateless/sequential.
  Recommendation on the evidence: 13 and 14 belong in ST by the row's own criterion ("whose
  state is a loop local"); 17 stays out and takes arm (d). But the frozen list is the
  frozen list — including 13/14 is an amendment, and the planner/integrator should make it
  explicitly rather than a lane quietly widening or narrowing the set.
- **D3 — FWD's home, and who reads `VS_F6_FWD`.** CHANGES says "whole-file `vs compile`";
  the analyzer is per-form with per-unit atoms (`f1-verdicts`) as the only precedent for
  unit-scoped state, and the only compiler getenv read is the analyzer's `f1-on?`. Options:
  (i) an analyzer post-pass over recorded edges (fits the `f1-note-def!` precedent; the
  proof then also covers REPL/session compiles of a unit), (ii) the compile driver (fits
  the CHANGES phrasing; the proof then exists only for whole-file compiles — which is
  exactly what `def_elision_world_test` exercises). The choice also decides where the
  `VS_F6_FWD` read lives. Not settled by the record.
- **D4 — does the purity gate extend to the `:into` and `:run` CTXs?** §2.5 says "Unit 1's
  guards are kept (the symbol resolves to `clojure.core`; the purity gate)" without scoping
  the gate by CTX; today the gate is reduce-only, on the chunked-seq argument (analyzer
  :3870-3883). `transduce` sites are ungated today for a stated reason (one element at a
  time, as the fused loop does). `doseq`/`run!` over a `sequence` source is the
  chunked case again — the body proc is side-effecting by definition, and fusing
  interleaves the step fns with it per element instead of per chunk. Decide before
  `canonical_form_test`'s evaluation-order fixture is written, because the fixture pins
  whichever answer is chosen.
- **D5 — HOOK's deletion scope for `expand-auto-par-thread-last`.** The done bar only
  requires: no `pmap-sync`/`partition-all` in `->>` expansions, and `estimate-seed-size`
  gone. Reading (i): the expander survives for user-typed `auto-par>>`, minus the gate
  (it then always takes the parallel shape for a user's own call — a semantics change to a
  user spelling, and the "shape deleted" wording argues against it). Reading (ii): the
  expander becomes the sequential shape everywhere (user `auto-par>>` silently becomes
  `auto>>` — also a semantics change). Reading (iii): the expander and the name die with
  the walk's use (a user `auto-par>>` stops expanding — a breaking removal, but the only
  one where "the `auto-par>>` shape is deleted" is literally true). CHANGES' wording
  supports (iii); the cost of (iii) is a user-facing removal the brief does not discuss.
  Planner's call, before HOOK is written.
- **Double assignment, for the planner (not a design fork):** the original workflow's F6
  prompt also carried FWD; the coordinator's READERS-STATUS assigns FWD to this map
  (CF/ARM/ST/HOOK/FWD). This map covers it; the fold/split map may too. One owner must be
  named in the plan.

## probes (smallest first; REPL/session on the installed pair 61a516ab unless noted)

1. **Baseline spellings.** In THE SESSION: `(auto-explain (reduce + 0 (map inc (filter odd?
   [1 2 3]))))`, the same for `(transduce (comp (map inc) (filter odd?)) + 0 [1 2 3])`, and
   `(macroexpand-1 '(->> [1 2 3] (map inc) (filter odd?)))` — prints today's emitted shape
   (SPEC-driven site; the `auto-par>>` call with the gate) that CF/HOOK replace. Settles
   what already fuses and what the test's "before" answers are, in one eval each.
2. **`rt-reduce` is free.** `(resolve 'vs.core/rt-reduce)` → nil today (grep already says
   no def exists); one eval confirms the name is unbound in a program, so D1's option (ii)
   would be a new def, not a collision.
3. **Held-sequence baseline.** The `canonical_form_test` fixture itself, run unfused today:
   `(let [s (sequence (map inc) [1 2 3])] (reduce + 0 s) (realized? s))` and
   `(identical? (first s) (first s))` — today's answers (cache walked, both true) are the
   answers CF must preserve for held views while changing them for fused temporaries.
4. **doseq's expansion.** `(macroexpand-1 '(doseq [x (map inc xs)] (prn x)))` — shows
   whether a reduce-shaped core form appears post-expansion (a second recognition point)
   or whether recognition must be pre-expansion on the raw `doseq` form (the reading this
   map takes). One eval settles the CF mechanics for the `:run` CTX.
5. **The gate's observable.** A printing step fn under a chunked source:
   `(reduce (fn [a x] (do (print :f x) a)) 0 (map (fn [x] (do (print :g x) x)) (range 40)))`
   — the print order today (chunked: a run of `:g` prints ahead of `:f`) vs the fused
   order (interleaved) is the concrete evidence D4 is decided on; it is also
   `canonical_form_test`'s evaluation-order fixture in embryo.
6. **Kind census for D2.** Print the descriptor kinds of the three omitted stages from a
   program (`(map (fn [x] (rt-xf-kind x)) …)` is core-internal; the user-level equivalent
   is stepping `(sequence (take-nth 2) (range 10))`, `(sequence (interpose :x) [1 2])`,
   `(sequence (distinct) [1 1 2])` and reading their run behaviour) — but D2 is decided on
   the run-record evidence already read (core.vs:6755-6760); this probe is only the
   cheap confirmation that all three are plain descriptors a lowering could carry.

## first_steps

1. Run probes 1-4 in THE SESSION on the installed pair and bank the answers as
   `canonical_form_test`'s baseline (no code changes; this is the row's "before" record).
2. Write the D1-D5 settlements into `U2.2-CHANGES.md` as amendments (rule 22) **before**
   any edit — the frozen list is amended on paper, not in a lane's head; in particular
   D1 decides whether a core.vs `rt-reduce` row exists for the planner to assign, and D2
   fixes ST's kind list.
3. Implement CF+ARM+ST as one two-file edit (analyzer site shapes + the SPEC→canonical
   contract + `auto-walk-fold`'s arm table and `-f1-body` kind arms together), run
   `tools/preflight-mint.py` over both files (U2.1's lesson: names that resolve in a
   program may name nothing inside the corpus; forward references need declares), and
   take it to probe pair 1 — reading `VS_RUNG=why` on arm (a) before F5 is written
   (CHANGES §2.3: any reason other than F5's missing table joins pair 1's list first).

_Scope note for the coordinator: READERS-STATUS.md names `~/workspace/wt/u22-readers/canonical-form.md`
as this map's landing path; the dispatch for this re-run named
`~/workspace/u22-plan-areas/canonical-form.md`, which is where it is written. One of the
two paths should be retired so the planner reads exactly one copy._
