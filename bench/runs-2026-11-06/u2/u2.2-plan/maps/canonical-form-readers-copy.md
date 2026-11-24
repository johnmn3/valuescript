# U2.2 area map — CF: canonical form (analyzer.vs / macros.vs)

**Scope.** Change-list §1a rows CF, ARM, ST, HOOK, FWD: the normalisation of every
reduce-shaped spelling to `(rt-reduce CTX SRC XF RF INIT)`, the source-arm table the
canonical form lowers into, the stage set the lowering accepts, the `->>` hook's
retargeting onto the canonical form (with the compile-time cost gate and the
`auto-par>>` shape deleted), and the def-elision proof of brief §2.8.

**HEAD.** `claude/vs-1brc-o4c` at `11b29751fb3a` (verified via `git ls-remote`;
all line numbers below are HEAD lines read at that commit, via `git grep` /
`git show` — no worktree edits, no commits).

**Read.** U2.2-CHANGES.md §1a (the five rows) and its §0 corrections; closing brief
`docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md` §2.1 (step protocol

- the CTX table + completion rules), §2.4 (views; the fused-temporary rule), §2.5
  (the canonical form), §2.8 (def-elision ruling); HANDOFF.md and the U2.1 lessons it
  carries (core spellings inside vs.core; declare forward references; mint preflight
  before every corpus mint; a try in core.vs lowers into lifted closures; verify a fix
  on a real pair); the banked TUP and LV maps (format + collision partners).

**Fidelity of the change list at HEAD.** §1a's cited lines still land: analyzer
`auto-walk-has?` :3824, `f1-on?` :3885, the hook comment block :3805–3819 (change
list says :3807–3869 for the hook + F1 header together; at HEAD the F1 header
comment runs :3858–3884), macros `auto-walk-fold` :3222, `-estimate-seed-size`
:2789. U2.1 barely moved this area. Two facts the map depends on, verified by grep
at HEAD: **`(rt-reduce …)` exists nowhere** — not in macros.vs, analyzer.vs,
core.vs or program_runtime.vs; the canonical form is a U2.2 creation, and today
Unit 1's walk emits the fused loop directly, with no intermediate form. And the
three tests split: `fold_fusion_test.vs` and `auto_par_fuse_test.vs` exist
(`vs/test/vs/`); `canonical_form_test` and `def_elision_world_test` do not — both
are new, as the change list says.

---

## Rows

### CF-1 — detection: the trigger learns the new spellings

- **Files/forms.** analyzer.vs: `auto-walk-has?` :3824–3841 (today it answers true
  only for a form holding `->>` / `->`, skipping `auto-walk-skip-head?` heads
  :3821–3823 and quoted / `no-fuse` forms); `f1-has?` :4182 (the F1 site detector
  for `(reduce …)` / `(transduce …)` chains of map/filter/remove/keep);
  `f1-on?` :3885–3892 + `f1-mode` (the VS_F1 switch, kept); the walk gate at
  :4411 and `auto-walk-analyze` :4416–4426 (F1 first, then the arrow walk via
  `vs.macros/auto-walk-form`).
- **Design.** Brief §2.5's normalisation list is wider than both detectors:
  nested calls (`(reduce f (map g (filter p xs)))` — already F1's chain shape),
  `->>` chains (HOOK-1), `transduce` (F1), `into` **with an xf** (new — a 3-arity
  `into` with a transducer argument is not an F1 site today), `run!` / `doseq`
  **over sequence fns** (new), and `reduce` over `sequence` / `eduction` (new,
  gated by §2.4's fused-temporary proof: the view expression must be the canonical
  form's own SRC argument, inline, bound to no local/var/def, stages passing the
  purity gate; a `^:pure` mark alone never licenses the rerun). Unit 1's guards
  are kept verbatim: the symbol check (the name resolves to clojure.core —
  bare-and-unbound-locally, not defined in this ns, core-referred, no user macro;
  the emitter's own bare names pass the same check or the site is left as written)
  and the purity gate (reduce only; transduce needs none — it applies its
  transducers one element at a time, as the fused loop does). The gate at :4411
  grows the new site classes; `auto-walk-busy` / `auto-walk-off?`
  (^{:vs/auto-walk false}) semantics are unchanged.
- **Test.** `canonical_form_test` (new): each spelling is detected and each
  non-site (2-arity reduce, multi-collection map, a shadowed `reduce`, a held
  `sequence` not in SRC position, `into` without an xf) is left as written.
- **validate_in:** both (detection is static; the fused-temporary proof's
  negatives need compiled runs).

### CF-2 — the canonical form and its CTX

- **Files/forms.** analyzer.vs: the F1 site walk :4331–4351 (a site's parts are
  walked first, then `vs.macros/auto-walk-fold` is called with the spec vector);
  macros.vs: `auto-walk-fold` :3222–3266 (today's spec is
  `[mode f init kinds fns x direct k helper]`, mode ∈ {reduce, transduce}).
- **Design.** The spec becomes the canonical form `(rt-reduce CTX SRC XF RF
  INIT)`: CTX ∈ {:transduce, :reduce, :into, :run} (brief §2.1's table — each
  tag is one completion contract: :transduce calls `(XF RF)`'s completion exactly
  once, even after an early `reduced`; :reduce wraps RF in `completing … identity`
  so RF's 1-arity is never called and stage completions flush into RF's 2-arity;
  :into is transduce with `conj!`/transient or `conj` by the target's
  editability, metadata kept; :run is :reduce with RF = the proc fn and INIT
  nil). XF is the composed transducer, possibly identity; the stage list
  (`kinds`/`fns` today) becomes the descriptor list ST-1 defines. INIT may be
  the `acc-unset` marker for `(reduce f coll)`: brief §2.1's terminal counting
  (no item → `(f)`; first item becomes the accumulator uncalled; one item → the
  item; a stage completion that flushes, e.g. partition-all, feeds the same
  terminal) — new semantics in the emitter's terminal arm (see D6). The
  normalisation itself is one retarget of the existing machinery: F1 already
  decomposes a site into exactly [mode, f, init, kinds, fns, x, direct, k,
  helper]; CF renames mode → CTX, adds the :into/:run decompositions (into's
  target becomes INIT-side data, run!/doseq's proc becomes RF), and keeps the
  per-step `direct`/beta machinery in `-f1-apply` :3121ff and `-f1-beta` :3104ff.
- **Test.** `canonical_form_test` (new): each spelling's CTX read back in
  `auto-explain` (macros.vs `expand-auto-explain` :1446 — the explain path must
  learn to print the canonical form), and each spelling's answer equal to its
  unfused Clojure form, incl. brief §2.1's fixture rows for the reduce/into
  CTXs (no-1-arity user fn under :reduce; `(reduce + [])` → 0; single-item
  no-init never calls f; meta kept by :into).
- **validate_in:** both.

### ARM-1 — the source-arm table (the emitter's arms, generalised)

- **Files/forms.** macros.vs: `auto-walk-fold` :3222–3266 builds today's arms as
  `(if (rt-indexed? s) -f1-arm2 -f1-arm3)` plus, when a helper exists, an outer
  `(if (line-range? s) (helper …) arms)`; `-f1-arm2` :3156–3164 (indexed: count
  hoisted, items by `nth`); `-f1-arm3` :3165–3177 (cursor walk: `seq`/`first`/
  `next`); `-f1-helper` :3178–3211 (arm 1's own generated defn — the byte-window
  arm's Unit 1 shape); `-f1-body` :3131–3154 (the per-step body, shared by all
  arms); `-f1-bindings` :3212–3221.
- **Design.** The three arms become the table of brief §2.5: **(a) byte window**
  — string leaf, line view, file range, with `split-lines` fused in; a partition
  of a line view is arm (a) too. Today this is the helper-defn arm only
  (LineRange); it generalises to the LV area's line view and F4's byte windows.
  **(b) indexed** — vector or builder by index (= today's arm 2), plus F-C1a's
  partition carrier recognised over its parent's range (elements are the
  parent's own items, so `identical?` holds; the carrier is left as it was —
  brief §2.5 records the `realized?` difference as pre-existing, Appendix A
  S1-B2). **(c) range** — by arithmetic; new, no Unit 1 equivalent. **(d) cursor
  walk** — the generic fallback (= today's arm 3). The lowering applies only
  when the canonical form's stages are known descriptors or small pure user xfs
  it can inline (§2.5); anything else is not lowered (see D1 for what it becomes
  instead). Typing of the fused body is the emitter area's F3 rows, not this
  map's; this map owns which arm is emitted, not how the arm's slots are typed.
- **Test.** `canonical_form_test` per arm (the arm chosen is observable via
  `auto-explain` / the VS_RUNG why-lines) + `fold_fusion_test` (exists) for the
  fused answers.
- **validate_in:** probe-pair.

### ARM-2 — the run-time door test

- **Files/forms.** macros.vs: the door as emitted today — `(vs.core/rt-indexed?
  s)` heading the arm choice in `auto-walk-fold` :3247–3250, and
  `(vs.core/line-range? s)` heading the helper arm :3252–3255. The door fns
  themselves are core.vs / program_runtime.vs forms (TUP area's DOOR row owns
  `rt-indexed?`'s tuple answer; LV area owns the line view's door).
- **Design.** One door test on SRC at run time chooses the arm (brief §2.5;
  PLAN.md D-1.2: hints choose the specialised arm, the door test always stays —
  the HINT row is §1a but belongs to the tuple map's citations; nothing in this
  map changes it). The table's door grows arms: byte-window door (string leaf /
  line view / file range) before indexed, range door before the cursor
  fallback. Order matters and is part of the design: a line view must not fall
  into (b) or (d); a partition carrier must reach (b) over its parent's range,
  not (d); a tuple must reach (b) once TUP-1 arms `rt-indexed?` for kind 4.
  Compile-time-decided doors (FWD-1's proof) keep the door as a guard.
- **Test.** `canonical_form_test` (door order: one source per arm, incl. a
  partition of a line view → (a), F-C1a's carrier → (b), a range → (c), a list
  → (d)); `door_tuple_test` (TUP area) covers the tuple face of the same door.
- **validate_in:** probe-pair.

### ST-1 — the stage set

- **Files/forms.** macros.vs: `-f1-body` :3131–3154 (today's per-kind arms are
  exactly map / filter / remove / keep, `:else` = keep); analyzer.vs: the F1
  header :3858–3884 (the chain grammar: CHAIN = map|filter|remove|keep steps)
  and `f1-has?` :4182 (which spellings count as steps). Neighbouring, and NOT
  this row's: `-par-safe-head?` :2661–2671 (auto-par>>'s parallel-safe set:
  map filter remove keep mapcat cat random-sample replace) and
  `-split-merge-head?` :2696 (distinct / dedupe / take) — see D4.
- **Design.** Brief §2.5: Unit 1's four stay; the lowering adds **every
  stateless descriptor**; the **stateful ones whose state is a loop local** —
  `take`, `drop`, `take-while`, `drop-while`, `map-indexed`, `keep-indexed`,
  `dedupe`, `partition-all`, `partition-by`; and **`mapcat` as an inner reduce
  bounded by `reduced`**. A stateful stage's completion runs at the loop's end
  under §2.1's CTX rule (under :reduce it flushes into RF's 2-arity; under
  :transduce into the composed step's 1-arity, exactly once). In `-f1-body`
  terms: each new kind is a new arm carrying its state in loop locals (the
  loop's binding vector grows; `partition-*` carry their partial partition),
  and the terminal arm gains the completion flush before the final RF call.
  The descriptor set itself — what a "descriptor" is and how a stage's
  completion is represented — is core.vs's step protocol (U2.1 landed the
  `rt-call0/1/2` shape); this row owns the emitter's acceptance list and the
  loop shapes, not the descriptors' definitions (see Collisions).
- **Test.** `canonical_form_test`: one fused site per new stage, answer equal
  to the unfused form, counted completions (a stateful stage's completion
  fires exactly once, incl. after an early `reduced` from a later stage);
  `transduce` fixtures from brief §2.1 (partition-all flush, halt-when).
- **validate_in:** both.

### HOOK-1 — the `->>` hook emits the canonical form

- **Files/forms.** analyzer.vs: the whole-program hook :3805–3819 (comment) +
  `auto-walk-analyze` :4416–4426; macros.vs: `auto-walk-form` :2876–2884,
  `auto-walk-list` :2885–2924 (`->>` → `expand-auto-par-thread-last*`,
  `->` → an `(auto> …)` call), `expand-auto-par-thread-last*` :2929 (emits the
  macro CALL `(auto-par>> x forms…)` or `(auto>> …)` so `auto-explain` and
  `macroexpand-1` see the walk's decision).
- **Design.** A `->>` chain is one of §2.5's normalisation spellings: under
  the retargeted hook, the chain decomposes into stages + a terminal
  (transduce-shaped or into-shaped by its head) and is written as the
  canonical form with its CTX, through the same site machinery as CF-1/CF-2 —
  not as an `(auto-par>> …)` call. `->` chains keep threading semantics (they
  are not folds); what changes for them is only what HOOK-2 removes (nothing
  in the `auto>` path is cost-gated today). The hook's placement rules are
  unchanged: root-scope forms of static program namespaces only, vs.* never
  walked, `auto-walk-busy` prevents re-walking, ns/require/defmacro forms
  never walked. F1 still runs first (its sites are written as the author
  wrote them).
- **Test.** `canonical_form_test`: a `->>` chain's CTX in `auto-explain`;
  no walked expansion contains `auto-par>>`; answers equal to the un
  ...[truncated 13571 chars]
