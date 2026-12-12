# U1 step 1 — the pass-firing trace (U1 §2.8): session receipt

Date: 2026-12-11, ET. Branch `ts/unit-1` on `johnmn3/valuescript`, base
`118cc688a50526619d609927228062b6a15b89a3`. All answers below are from a dev-image
session (`session exec lazy` on `valuescript-dev.wasm`), measured this day; no
`vs build` was run (the harvest fix `4329607cdf1` is not yet merged into this
branch — owed before any build, not before this commit).

## What was built

- `vs.analyzer`: `pass-trace-arm!`, `pass-trace-take!`, `pass-fire!`,
  `pass-trace-on?`, `pass-trace-env?` before `vs-analyze-list`. A fire records
  `"<pass> <ns/def>"`; the def is the root's `f1-top-name` as held in
  `f1-walk-q`. `VS_PASS_TRACE=1` arms the trace and prints each fire.
- Hooks: `ls/ua/rv/rd/iife/sr` arms of `vs-analyze-list` (line-source, esc,
  view-in-flight, counted-range, iife, sbv); `vs-let-core` (sbv on the sf arm,
  l21 on the lf arm); `vs-loop` (l21); `auto-walk-analyze` (ksr, f5, c9, zh, f1 —
  each fires when that stage's answer is not `identical?` to its input, a stated
  choice: a walk that rebuilds an equal form counts as firing); the `rd-hook?`
  arm of `vs-analyze` (defer); `par` at the `par-site?` judgment.
- `vs.jit-wasm`: `rung-trace-arm!`, `rung-trace-take!`, `rung-fire!`;
  `w5-rung-env` fires the rung arm.
- `ty-anode-shape` (U1 §2.3) with `ty-lit-kind`, `ty-shape-kids`,
  `ty-shape-bindings`, `ty-shape-catches`, `ty-shape-arities` in the new
  `;; ══ THE TYPE FACTS (type-system U1)` section at the end of `analyzer.vs` —
  step 1 lands it because `u1_pass_trace_test`'s no-change case calls it.

## Session answers (per-form eval route; every step-1 form installed, zero E rows)

- Arm, fire, take: `(pass-trace-arm! true)`, `(pass-fire! "probe")`,
  `(pass-trace-take!)` answered `["probe"]`.
- A root `let` of the unshared-cell shape, analyzed armed, recorded `"esc"`;
  a direct `vs-analyze-list` call on that let recorded `"esc"`.
- `u1_pass_trace_test`'s cases, driven as the test drives them: a plain defn
  recorded `[]`; disarmed, the q-vol source recorded `[]`; `ty-anode-shape` of
  the q-vol analysis answered identically armed and disarmed (`true`).

## What is NOT verified, and why

- The q-vol case (`esc t/q-vol` recorded through a defn body) answered `[]` in
  the per-form route. A poison test settles the route, not the code: with
  `pass-fire!` redefined to throw, analyzing a root let threw, and analyzing
  `(fn [n] (let …))` did not throw — under `session exec lazy`, call sites
  inside image-compiled handlers keep the image's bodies (boot.vs's `ses_redef`
  passage documents the lazy pending-redefinition behavior), so a session
  redefinition cannot reach a defn's body. The case is decidable on the step-7
  probe pair, or in a whole-file session load: `jit_wasm.vs` loaded whole in
  455 s with 0 errors; the `analyzer.vs` whole-file load was still running when
  this step was committed on the coordinator's order and its verdict will be
  added here when it lands.
- Amendment (2026-12-11, ~10:2x PM ET): the whole-file load finished
  (2,995 s total). `jit_wasm.vs` loaded whole in 411 s, 0 errors;
  `analyzer.vs` loaded whole in 2,981 s, 0 errors — the file as committed
  through step 2 compiles whole in a session. The load's own case driver
  then errored before any case ran ("name: not a string, symbol or
  keyword: #object[]" in the driver forms; one case form of the driver's
  was itself unbalanced), so the q-vol case remains undecided by this
  route and stands as this receipt already leaves it: the step-7 probe
  pair, running the test itself, decides it.
- Root naming: the test drives `vs-analyze` with nil opts, where
  `auto-walk-eligible?` is false, so the walk never sets `f1-walk-q`.
  `vs-analyze` is therefore split into `vs-analyze-root` plus a thin wrapper
  that names a root-scope def form itself (the same `f1-top-name` computation,
  held for that root's analysis only, never over a name the walk set). Every
  other reader of `f1-walk-q` is guarded by `auto-walk-busy` or is itself a
  trace, so no analysis answer changes. §2.8's text names only the walk as the
  name's source; this addition is reported to the coordinator with this receipt.

## Recorded deviations and gaps

- **The rung records `"rung"` with no `<ns/def>`** — at emission time no
  definition name is in scope in `vs.jit-wasm` (the analyzer's `f1-walk-q` is
  reset before stage 3 emits), and `vs.jit-wasm` cannot call `vs.analyzer` (the
  analyzer requires it). The rung records into its own atom;
  `pass-trace-take!` drains and appends it. Accepted for step 1 (John,
  2026-12-11 19:43 ET); if step 4's table needs the name, it is fixed then.
- Hook census (this lane's `step1-census.md`, verified at the base commit)
  places `par`'s fire at the `par-emit` call rather than the `par-site?`
  judgment used here, counts five l21 sites (this step hooks the two in
  `vs-let-core`/`vs-loop`; A3, C2 `lu-stmt-form`, C3 `lu-literal-form` are not
  hooked), and gives sites for zh-sp (`zh-sp-site` via `zh-walk-top`) and
  f6-lin/direct (inside `f6-direct-top`) that this step leaves unhooked, as it
  does view-in-frame. These are open step-1 gaps, recorded here rather than
  silently absorbed.
