# eve compiled once with VS — implementation plan

Written 2026-11-18, ~6:30 AM ET, for a fresh agent. Repo `johnmn3/valuescript`, branch `claude/optimistic-cray-i901zo`
(merge its latest first; push only there). eve-side changes: `SeniorCareMarket/eve`, branch
`claude/optimistic-cray-i901zo` (it holds S2's `types/vs` change, `aac940b`). Conduct: `CLAUDE.md` here and the
parent's (times in US Eastern; estimates measured or cited, never invented; re-derive a defect at the current commit
before fixing it; a red gate is fixed at its producer, never by weakening the gate). Read, in order, before any
command: this file; `specs/eve-surface/IMPL-PLAN.md` (the spike: §0 the operator's ruling, §4 its results and S7's
report); `docs/procedure.md` §1 and §3; `docs/build.md` (the corpus).

## 0. Why (the spike's deciding measurement)

The spike (IMPL-PLAN §4, S7) found that eve, used as a library, is compiled **per program**, and that this decides the
architecture:

- `scripts/vs-wasm-leg` `macro_source` (line ~2318) sends a program through THE SESSION when any file in its require
  chain holds a `(defmacro`. Ten of eve's source files do, so one `eve.*` require puts eve's whole tree (~2,900 forms by
  the session's `V` rows) in front of every compile.
- Measured on the pair `957a9f002edca167` (wasmtime 45.0.1, 4-core box): eve `flat1` ~24 min end to end (the macro
  image already linked); each S1 matrix probe 17–25 min; `eve_disk_test` / `net_remote_atom_test` WALL on their
  60 s / 180 s compile bounds before and after S0 (reconciled). A plain program compiles in ~45 s.
- `lib_chain` already skips any namespace the artifact carries (`art_has_ns`, line ~464): such a namespace links by
  name and is never recompiled in front of a program — how `vs.core` and the compiler's namespaces work.

**The goal:** eve's vendored namespaces (and the VS libraries they require) compiled ONCE, at a landing, into the
records the pair is linked from — so a program requiring eve takes the plain route and links eve by name. That is the
operator's "compiled with VS" (IMPL-PLAN §0), and S7's named first post-spike unit.

**The scoreboard** (each unit names its delta against these, measured in E0):
1. compile time of a program requiring eve (`flat1`, `probes/mxf.vs`): ~24 min / ~25 min → target: the plain-program
   class (~45 s), with the number reported whatever it is;
2. compile time of a program NOT requiring eve (`probes/ct.vs`, the speed probe): must not regress past the speed
   gate's tolerance (1.034);
3. the S1 / S3 probes that never reached a row (`mxp.vs`, `mxp2.vs`, `at.vs`): 0 rows → rows printed (any verdict);
4. the user surface stays closed: a user program's `(:require [eve.map])` still refused (rc 75).

## 1. What is known going in (re-derive each before relying on it)

- **Defect D1 (blocks everything below; it will hit the mint too).** THE SESSION faults compiling eve's prelude at the
  form after `eve.vec/conj!-owned` — `vendor/eve/src/eve/vec.cljc:672–693`, the `do` holding
  `(eve/host-deftype TransientEveVector [^:volatile-mutable v sio] …)` with `set!` bodies. Under
  `VS_EMBED_NO_SIGNALS=1 VS_EMBED_TRAP_TRACE=1`: `out of bounds memory access` after a deep recursion of two functions;
  without it, wasmtime's `assertion failed: fault.is_none()` (`store.rs:2556`). A compile-error row precedes it:
  `E 5 2931 2 … vs.core/set-disj-arm` on `eve.vec/collect-retire-diff-offsets`. Deterministic: `mxp.vs` twice,
  `at.vs` once (logs were `/home/user/w/s1b/{mxp,at}.log` on the spike's box — gone with it; re-run to see them).
  The records mint compiles through the same session, so it would fault at the same form, once.
- **Defect D2.** eve `flat1` / the flat matrix: `deref: not an atom or volatile` inside a flat handle's
  count / seq / assoc / dissoc. Cause unknown. Hypothesis (UNVERIFIED): `defmaphandle` (`flat/chunk.cljc:2390`) marks
  `_h` / `_d` mutable by `(with-meta f {:unsynchronized-mutable true})` inside a syntax-quote; VS keeps a mutable field
  in a cell its methods deref, and the mark may not survive the macro. D1's type also has a mutable field: one cause is
  possible. Not this plan's unit — fix it only if E1's root cause is shown to be the same.
- **Defect D3.** `vs.core/host-instance` is declared (core.vs line 201) and never defined; `vs-instance?` calls it.
  It stops the flat matrix at `conj`. Not this plan's unit.
- **Session trap frames** are indices into the record modules the session loaded; `byform.names` does not cover them.
  Locate a session fault by the last `V` row, or improve the trace (an instrument fix is in scope if E1 needs it).
- **The corpus** is the 13 `.vs` files, named in `toolchain/records.py` `CORPUS_ORDER` (line ~896),
  `toolchain/byform-land` `CORPUS` (line 58), `docs/build.md`; `linkstream` refuses records from a source outside
  `CORPUS_ORDER`. The landing's core is derived by `core-modules` against `toolchain/core-set.tsv` (1,830 `keep` rows):
  a builder member not kept goes to the lib module, which programs still link (`valuescript-core+rx+lib.wasm`).
- **eve needs more than eve.** `vendor/eve/adapters/types/vs/src/eve/types.vs` requires `vs.interop` — a library
  compiled per program today, not corpus. Every `vs.*` library eve's chain composes has to come along, or the chain
  still walks sources. E0 measures that closure.
- **eve's files are `.cljc`** (read with `:clj` features — `read_dialect` / `file_dialect` in `vs-wasm-leg`; the
  `.vs` adapters as `.vs`). The corpus today is all `.vs`; the mint's handling of a `.cljc` source is unmeasured.
- **S0's gate has a hole that this plan opens.** `missing_ns` (`vs-wasm-leg`) treats a namespace the artifact carries
  as served (`art_has_ns`) without asking `eve_internal_requirer`. Once eve is in the artifact, a user's
  `(:require [eve.map])` would resolve. E5 closes it.

## 2. Units (in order; each with its done bar and expected delta)

### E0 — Baseline, measured (no code change)
- On the current pair: `vs run` of `probes/ct.vs` (compile + run wall), the speed probe (byform-land's SPEED-GATE
  figure), and `flat1` under `VS_SESSION_PRELUDE=whole VS_CLI_HOST=embed` with the macro image already linked — record
  the compile part separately from the run part (the session's last `V` row's time vs the program's first output).
- The closure: every source file `lib_chain` composes for a probe that requires `eve.flat.chunk`, `eve.map`, `eve.vec`,
  `eve.atom` (`scripts/vs-wasm-leg --print-argv` shows the composition; or call `lib_chain` from a harness). Count forms
  and files, split eve / `vs.*` library / other.
- **Done bar:** a table in §4 below. Delta: none (it is the baseline).

### E1 — D1 fixed at its producer
- Re-derive on the current pair: run `probes/mxp.vs` under `VS_EMBED_NO_SIGNALS=1 VS_EMBED_TRAP_TRACE=1
  VS_SESSION_PRELUDE=whole VS_CLI_HOST=embed`; confirm the fault at the `TransientEveVector` form.
- Reduce it: a probe in `specs/eve-surface/probes/` that reproduces the fault without eve's whole tree — start from a
  plain `deftype` with a `^:volatile-mutable` field and `set!` in a method, then through `eve/host-deftype`
  (eve.types's expansion), then the `do` wrapping with the following `defn`. The session compiles a probe that defines
  macros in minutes, not tens of minutes. Name the two recursing functions (if the trace cannot, fix the trace: have
  the session report the names of the record modules it loaded).
- Fix where the reduction points (VS's deftype / mutable-field lowering, the session, or the macro expansion) — not in
  eve unless eve is wrong by Clojure's semantics. Check whether D2 shares the cause; fix it in the same unit only if it
  does.
- **Done bar:** the reduced probe passes; `mxp.vs` and `at.vs` compile past `eve.vec` and print rows (any verdict);
  the change's own tests; a landing if the fix is in the corpus (procedure §3; one build, change list first).
- Delta: scoreboard 3 — 0 rows → rows.

### E2 — Choose the carrier (measure, then decide; write the decision here)
- (A) **eve in the corpus**: eve's vendored namespaces and their `vs.*` library closure join `CORPUS_ORDER` and
  byform-land's `CORPUS`; their records live in `records/`; the builder carries them; `core-modules` leaves what the
  core set does not keep in the lib module. All machinery exists; the builder grows by eve's code.
- (B) **a separate eve module**: eve's records linked into a library module beside the core (as `rx` / `lib` are),
  versioned with the eve pin. Keeps the builder smaller; needs `art_has_ns` (or its equivalent) to see the module's
  namespaces and the link to take a third input.
- Recommended start: (A) — it is the existing path end to end. Switch to (B) only on a measured reason (E4's builder
  size or the speed gate).
- **Done bar:** the choice and its reason recorded in §4.

### E3 — eve's namespaces minted into records
- Extend the corpus lists (`records.py` `CORPUS_ORDER`, `byform-land` `CORPUS`, `docs/build.md`, and every other
  reader of the corpus list — `grep -rn "jit_wasm.vs" toolchain scripts docs` finds them) with E0's closure, in
  dependency order after `vs.core`.
- Make the mint read a `.cljc` source with the dialect `vs-wasm-leg` gives it (`:clj` features; `VS_HOST_ROOTS`'s rule
  for eve's adapter roots) — measure first whether `mint-records <work> <root> --serial <path>=<logical>` already does.
- Mint each added file (`toolchain/mint-records … --serial`; the lane's file mint is DECOMMISSIONED — this is a
  landing's mint: set `VS_DECOMMISSIONED_FLOW=1` and name the reason in the commit, procedure §1 step 5) into the
  records tree; `records.py check vs/records` must read `stale 0 · doubled 0`.
- eve's macros: the namespaces that define them must be in the macro posture the session's compile uses, so a program
  calling an eve macro still compiles (measure with a probe that calls one).
- **Done bar:** records for every added file, `check` clean, `linkstream` accepts them.

### E4 — The landing, and the scoreboard
- Change list first (rule 22). Then procedure §3: `linkstream` → `KERNEL_KEYSTREAM=1 byform-link` → `byform-land
  <commit>` → copy the nine files → `check-unresolved-callees`. Install the nine into a scratch worktree and run the
  tests there before the copy (the spike's way: `git worktree add`, copy, `bin/vs run`).
- Measure: builder size (before / after), core size, SPEED-GATE; compile + run of `ct.vs`; compile time of `flat1`,
  `mxf.vs`, `mxp.vs`, `at.vs` (each should now take the plain route: confirm by the absence of the session's `V` rows
  and of the macro-image link). Re-run the S1 / S2 / S3 probes and record their rows.
- If a price row (`link`, `land`) is passed by 2× because the corpus grew, that is a diagnosis (procedure, THE
  TWO-TIMES STOP): name what grew and add a receipted row; never raise a bound without a receipt.
- **Done bar:** landed; scoreboard 1 and 2 measured and recorded; 3 re-measured.

### E5 — S0's gate kept closed
- `missing_ns` and `lib_chain`: an `eve.*` namespace the artifact carries is served only for an internal requirer
  (`eve_internal_requirer`), the same rule as `lib_path`'s.
- **Done bar:** `vs run` of a user file outside the tree with `(:require [eve.map])` → rc 75 with the `Could not
  locate` row; the same from `specs/` compiles. Delta: scoreboard 4 holds.

### E6 — The eve version bump, written down
- `scripts/check-vendor-eve --from <eve checkout>` re-vendors at a new pin; with eve in the records, a bump must also
  re-mint eve's files and land. Write that as a short section of `docs/procedure.md` (or `docs/build.md`) and test it
  once by re-vendoring S2's eve commit (`aac940b`) — which is also S2's measurement (`mxp2.vs` against the new pair).
- **Done bar:** the doc section; S2's probe rows recorded.

## 3. Out of scope (named so they are not picked up by drift)

D2 and D3 unless E1 shows a shared cause; S4 (`slab/vs`) and S5 (`coll/vs`) — sized in IMPL-PLAN §4; the
compile-down's retirement (S6's inventory); `println`'s quoting and `.charCodeAt` (IMPL-PLAN §1.5). Never deploy.

## 4. Results (fill in, newest last)

-
