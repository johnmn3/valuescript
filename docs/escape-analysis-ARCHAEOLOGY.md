# Escape / destination analysis — archaeology (2026-12-06, eve-release executor)

Asked by John 2026-12-06 3:19 PM ET ("We need to be doing full form analysis"): before building a whole-form escape +
destination analysis, find what the perf lanes already built. Searched: `git fetch --all` (299 remote branches),
`git log --all --grep` for escap / unshared / thread-local / ephemeral / owned / linear / uniquely / destination,
branch names perfc/*, *view*, *unshared*, *p4*, *p5*, *seal*, *zh*, and the analyzer / jit_wasm / macros / core /
program_runtime sources at the work branch tip `262019bc11` (claude/amazing-dijkstra-uj6ahi). atom.broker (/workspace/coord)
and eve were grepped too: nothing there is an escape analysis (atom.broker's `63b29d7d61` per-thread staging block in
hamt.vs is a scratch region, already on this tree's kernel).

Status words: **MERGED** = on the work branch (and so in its source; "built" when a pair's records carry it);
**BUILT-NOT-WIRED** = source exists on a side branch, never merged; **NEVER BUILT** = no source anywhere.
Every row VERIFIED by `git merge-base --is-ancestor <sha> origin/claude/amazing-dijkstra-uj6ahi` at 15:30 ET unless marked.

| # | what | where | proves | status |
|---|------|-------|--------|--------|
| 1 | **ZH — Goose ownership**: an owned, LINEAR reduce / reduce-kv / loop accumulator (seed an empty literal, or a local copied by `transient`) rewritten to its transient twin; in-place `assoc!/conj!` | analyzer.vs §ZH (`zh-lin`, `zh-site`, `zh-loop-site`, ~10441–11010); origin `04bb0eb097`/`6d34a17890` (grok/zero-heap), re-landed in the branch's lineage; P9 local-seed extension 2026-12-02 | single-owner linearity of one accumulator through if/let/cond/nested reduce; refuses any capture (`zh-capture-head?`: fn, lazy-seq, future, loop body, try, user macros) | **MERGED**, on by default (`VS_ZH=0` off) |
| 2 | **zh-sp — release under linearity** for singly-consumed lazy chains | analyzer.vs `zh-sp-*` (~11010–11530); `0c38c72298` | a lazy pipeline consumed once | **MERGED** (`0c38c72298` ON). Its loop-site extension `c9c11b6fe4` (grok/transducers-zhsp-z) **BUILT-NOT-WIRED** |
| 3 | **L21/EM7 last-use frees**: A3 the FRESH bit (a defn that returns only fresh values), A1 the DROP (fresh let binding whose every use is a READ is dropped after the body), A2 SUPERSESSION (loop local recur'd through assoc/conj/…), C2 statement drop, C3 literal input, C4 callee read-only summaries (`lu-noret`) | analyzer.vs §L21 (~20964–); ruling (B) 2026-10-17 | per-binding "every use is a read / no escape" — the closest thing to an escape analysis on the tree, but per let binding, one level, corpus callees only for C4 | **MERGED** |
| 4 | **THE IN-FRAME VIEW** (`dvw_*`): a let-bound literal whose every use is a served read is never built — its reads are the operands (zero-copy, destination = read-only); through a let, a rename and across a call after THE INLINER | program_runtime.vs §IN-FRAME VIEW (18818–19510), `48ffa7064b`, `ea176293ee`, `5c4ac84ee7`, records `19b0cfa18a` (pair 0b715d18) | destination is a read: drives off #3's A1 read-only mark | **MERGED and built** |
| 4b | **THE VIEW, IN FLIGHT** (`rv-form`): a deftype / defrecord value built in the frame is read as its fields held in locals (zero-copy over deftypes) | analyzer.vs 3450–3700, `ec5f17a027` (2026-12-01 9:39 AM ET) | destination is a field read in the frame | **MERGED** (source on the branch; whether the shipped pair's records carry it NOT VERIFIED) |
| 5 | **w5-sc-pure?**: a scope opens only when its body is not pure (literals, locals, if/do over them, raw numeric intrinsics) | jit_wasm.vs 11796 | allocation-freedom of primitives | **MERGED** |
| 6 | **The unshared atom** `ua-let-form`: `(let [a (atom INIT)] …)` touched only by its own frame's statements → loop locals; the counted range `rng-doseq-form` | perfc/unshared-atom `37df550091`, `c93494bdcf`, test `bd9e322f0c` (131 cases, JVM answers), hand gate `6179a74cc6` (perfc/view-spike: c16 atom_counter 15,976 → 12.2 ns/unit) | frame-local non-escape of one atom (no closure, call, collection, other thread receives it) | **BUILT-NOT-WIRED** (source only, never in a pair) |
| 7 | **P4 half (b), per-thread data stack** for scope temporaries (250–380 ns freeing close → 1–2 ns, hand shape) | perfc/p4-scopes `5e63cc7b3c` (doc + probes only) | none — a runtime arena | **NEVER BUILT** (doc/probe only). Refused by PLAN §0 / rule 12 (memory-model.md 131–143); P4b doc §0 replaces it with "prove non-escape → never make it" (= #4) |
| 8 | **P5 seal at the crossing**: a pending block is sealed when its identity is asked for, not at construction | perfc/p5-seal `c620bb48be` (eve.vs/hamt/hmemo/attest prototype) | none needed (lazy seal) | **BUILT-NOT-WIRED**, awaits John's P5 ruling (GEOMEAN-LEVERS §7) |
| 9 | plain-write `vswap!` | GEOMEAN-LEVERS §4.2 P8 / §4.4 | — | **DROPPED** by ruling (a volatile is an ephemeral atom, core.vs 17879; "unsafe under the auto-parallel runtime"). Never built |
| 10 | swap-known-arith-entry `(swap! a + x)` | `864d8ba08a` | compile-time known fn | **MERGED** |
| 11 | P9 vec-conj / persistent! in one call; transients_test allocator pins | `d90a11f94e`, `774c102310` | — | **MERGED** |
| 12 | THE KEYWORD STAGE (keyword stage written in place so the view does not see an unknown-local call) | `3b0c2bc822` | — | **MERGED** |
| 13 | purity inference (`purity-infer`, macros.vs 8653–8803) | macros.vs | effect-freedom of a form | **MERGED** (used by the fold/par gates, not by any escape decision) |
| 14 | a WHOLE-FORM escape classifier (local / read-sink / shared), interprocedural summaries for user defns, map-of-cells (modi's `{:code (volatile! [])}` passed to a helper) | — | — | **NEVER BUILT** |

## What this means for the four fast paths

1. **Transients for unshared collections** — exists (#1, #11) for a linear accumulator of a reduce / loop. Not reached
   by modi because modi's collections live in volatiles inside a map passed to helpers (#14).
2. **Plain-write volatiles / loop-local atoms** — the sound form is not a plain write but no cell at all (#6): the
   atom becomes a local. Exists for atoms only, frame-local only, on a side branch. Extension to volatiles and to a
   map of cells is new work.
3. **Data-stack frees** — the tree's answer is #3 + #4 (drop at last use; a read-only literal never built). A
   per-thread data stack needs John's rule-12 ruling (P4 doc §4, P4b §0). NOTE: `5a3e2909ca` (2026-11-24) records
   "John's ruling — the arena is allowed under this project, fully thread-local unless made thread-safe
   explicitly", which conflicts with PLAN §0's refusal (dated 2026-11-30): **needs John to say which governs.**
4. **Zero-copy views when the destination only reads** — exists (#4), keyed off #3's read-only mark. Seal-at-crossing
   (#8) waits on the P5 ruling.

Regression check: each MERGED mechanism (#1 `zh-on?`, #3 `lu-fresh`, #4 `THE IN-FRAME VIEW`, #5 `w5-sc-pure?`) is
present at the tip with its gate on by default — VERIFIED by grep at 262019bc11. A history pickaxe (`git log -S`) over
the partial (blob:none) clone was stopped after 3 min, so "never reverted in between" is NOT VERIFIED. modi misses these
paths because of its shape (state in a map of volatiles passed to helpers), not because a path regressed.

## Notes from building on it (2026-12-06 4 PM ET)

- The unshared atom (#6) is ported onto this branch by `git apply -3` of `ab73b2a6ff 37df550091 bd9e322f0c c93494bdcf`
  (the format fix `5d7dbc8a44` on that branch is unrelated and not carried). Its dispatch hook now sits before THE VIEW,
  IN FLIGHT and THE COUNTED RANGE in `vs-analyze-list`.
- THE SESSION cannot prove an analyzer rewrite: redefining an analyzer fn in the dev image (`special-form-name?` with a
  counter) is not reached by the session's own compile (counter 0 after compiling a defn) — VERIFIED 3:55 PM ET; and a
  session-compiled fn calling a ≥4-argument fn fails `ArityException (4)` (`accumulator-4 1 2 3 4` from the session) —
  VERIFIED 4:00 PM ET. A compiler rewrite needs a probe pair (procedure.md §1 step 7).

## Results on the probe pair (2026-12-06 6–7 PM ET)

Probe pair: `bin/vs build --link` at a5d029d199 + records 0febbbe173, byform.wasm (link 18:22 ET, ARM-CHECK and
UNRESOLVED-CALLEES CLEAN). The first pair (4fcad500b317092a, 17:49 ET) showed `rem` has no arm in the analyzer's world
(ARM-UNSERVED rem/2 — every `let` failed to compile, `X 2 0 753 rem`); fixed by `esc-even?` (a5d029d199).

- `bin/vs test escape_analysis` on the probe pair: PASS (18:38 ET). On the shipped builder: 18 passed, 2 failed — the
  two allocation pins — so the pins see the rewrite. VERIFIED.
- Allocations, 10,000 writes (base → probe): q-vol 9,871 → 9; q-cellmap-direct 9,653 → 14; r-captured (NEGATIVE, a
  closure reads the cell) 9,650 → 9,872, kept. VERIFIED 18:56 ET.
- Wall, wasmtime, 1–2 M writes, load 12–15 (other agents' jobs): `dotimes` + scalar volatile 3.12 s → 0.56 s (1 M);
  q-vol 9.94 → 1.84 s (2 M); cell map, two scalar volatiles 17.48 → 0.81 s (2 M). VERIFIED 18:58–19:03 ET.
- NOT FIRING / NO GAIN: a cell that holds a COLLECTION (`(volatile! [])` + `conj`), through THE CARRIED LOOP or
  dotimes: v1 15.4 → 12.6 s, v7 13.2 → 11.3 s (1 M), mb7 `modi` 11,852/12,595 → 11,833/16,066 ns/op (two rounds).
  The rewrite gives `(let [v []] (loop [i 0 v v] … (let [v (conj v i)] (recur … v))))`: the cell is gone but the
  vector is still persistent — ZH/P9 does not take this shape as an owned accumulator, so each conj is a path copy.
  Next step: emit the write into the recur argument (`(recur (inc i) (conj v i))`) and seed the loop with the init, so
  ZH's existing linear-loop path makes it a transient. NOT DONE.
- Whole modi, 300-program slice of core/list-vs.txt, wasmtime, 2 runs × 2 rounds: base 45.9 / 39.4 / 27.9 / 29.9 s,
  probe 28.7 / 28.2 / 40.6 / 29.5 s — within load noise, no change claimed. The 300 outputs are byte-identical
  (diff -r, rc 0). VERIFIED.
- `unshared_atom_test` (ported): probe 134 passed, 1 failed `(= 7 7.0)` ("straight 2.5"); the shipped builder fails the
  same assertion (plus its two allocation pins) — a pre-existing numeric bug, not this rewrite. A standalone
  `(q-straight 2.5)` answers 7.0 on both, so it depends on the test file's other call sites. NOT FIXED.
- Delta cut (procedure §1a): `bin/vs release cut vs.analyzer` refuses: `records/vs.analyzer/esc-binders/built has no
  record file naming it` — toolchain/release.vs `delta-from-tree` takes a `built/` stamp's parent directory as the def.
  Also: a delta has no way to delete a stamp (`fold` only overlays), and `bin/vs release …` fails when bin/vs is run by
  a relative path (`cd /` before `${n%/vs}/vs-aot`). These are release-system bugs; reported, not changed.
