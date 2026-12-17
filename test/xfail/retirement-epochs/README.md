# Retirement / Epochs — L04 red-first tests

> **2026-10-17 (ET) — the model is eve's: [`vs/docs/memory-model.md`](../../../docs/memory-model.md).** A committed write reclaims what it
> superseded by VSv1's exact `collectRetireOffsets` walk under the writer's pin; readers pin epochs; the free is
> epoch-gated; a lost CAS frees its own tree; a free forgets the blob. Operator, verbatim: "You have to replicate the
> _exact_ walk." · "We need to stop forgetting that and bolting on non-compatible solutions." A scan budget, a settle,
> a deferred re-scan and a journal reclaim are not part of that model; this file's items are read against it.

Implements the L04 plan §2 (constraints
C1–C19), as corrected 2026-10-12. 19 files: one per constraint (C3 and C15 keep
their honest first-round files; C6 and C14 also have mesh-leg programs under
`vs/wasm-threads/tests/progs/l04_*.vs`, run by L05's harness under
`run.py --host wasmtime` / `--host node`).

Each file header names its constraint id and the §1 red it fails on. Run them with
the test-dir override (from `vs/`):

```
VS_TEST_DIR=test/xfail/retirement-epochs bin/vs test
```

These tests assert the VSv1/Clojure contract. They are red by design until the
producer change lands (master plan §2 rule 5): each failing test proves its gap.
They move to `vs/test/vs/` when green (L16/L17 do the moves). No permanently red
file may enter the default suite; no `t.skip`; no prose-only marker in the
discovered tree.

Open items by design:

- **The retire's scan budget is a size limit (round-2 audit M4; named, not solved).** `RT_SCAN_BUDGET` is 32,768
  visits, about 1.29 per key, shared by the new-value scan and the kept-version scan: an atom holding more than about
  25,400 entries (about 13,100 while a version of it is held) is inconclusive at the root, so every write to it retires
  nothing and its path copies are never reclaimed by this path (RE-1 / C1 hold below the bound only). Measured
  2026-10-12, kernel-direct. Reproduce: `python3 k2.py vs/src/vs/kernel/wasm/kernel.wasm scan` (the thresholds and the
  shared budget) and `... big` (40,000- and 60,000-key maps `n=0`; per-write cost 180 us / 419 us / 3.5 ms at 100 /
  2,000 / 20,000 keys) — `k2.py` is the round-2 audit's driver (coordination scratch `audits/L04r2/k2.py`, a python
  `wasmtime` harness over `kernel.wasm`; copied to `scratchpad/lanes/L04r3/k2.py`). Raising the budget or changing the
  scan (an incremental or per-node-marked reachability) is a design change with a 1BRC-sized cost question (plan C18's
  before/after, needs a gen-1 and L05's hosts); this work does not decide it.

- `l04_c10_held_versions_test.vs` states the contract the ruling of
  2026-10-12 (~4:55 PM ET) fixed: a block lives while any atom root reaches it
  (every place is an atom; a watch log is an atom). It is red on the committed
  builder (stale: no ledger, a watched atom retires nothing) and carries the
  kernel's hold ledger as its mechanism (retire.vs THE HOLD LEDGER). The
  per-top-level-form shape the file used to carry (the rejected answer's test
  arm) is deleted: a-watch-log-survives-its-form -> a-watch-log-holds-its-versions,
  a-defd-snapshot-survives -> a-defd-snapshot-holds,
  a-version-logged-without-a-hand-out-survives-its-form ->
  a-released-hold-lets-the-blocks-go. Kernel-direct evidence (scratch
  `lanes/L04r4/k5.py`, python `wasmtime` over `kernel.wasm`): `watch snap newval
  release two uncounted ghost degraded stress cost`.
- `kernel_direct.py` (round 5): the kernel-direct harness — python `wasmtime` over `kernel.wasm` alone, one shared
  memory, the program-level hold protocol driven exactly as `core.vs` / `program_runtime.vs` / `vars.vs` run it (the round-3
  audit's `k2.py`/`k6.py` merged and extended). `python3 kernel_direct.py <kernel.wasm> <check>...` (checks in its
  docstring; `vars` also needs `--vars <vars.wasm>`, the assembled registry module linked to the kernel, which the harness
  drives through its real `vr-set`). Red on the round-4 kernel (`de5005c5…`), green on the round-5 one: `dup2 dup3 dup4`
  (B1), `queued`, `cap` (M1), `vars` (B2, over the old and the new `vars.wasm`); `kamset` and `unknown` state the new
  protocol's counts and the unknown-fn contract; `lgfree` is a statistical race harness; `mutex4` and `heldsweep` are the
  M5/M2 measurements. `l04_c10_held_versions_test.vs` carries the same contracts as `.vs` deftests (WALLED on the
  committed builder; no gen-1 of this tree exists yet).
- `l04_watch_write_keeps_held_versions_test.vs` and `l04_watch_write_reentry_test.vs` (round 6, the oracle's seed 200:
  `retire_oracle_seeds_watch_test.vs` WALLED with a run trap on the integrated builder): a WATCHED write must retire under
  the escape mark the write found, never under a mark already moved to the new version. Round 4 (C10) let a watched atom
  retire but left two mark moves ahead of the retire — `kcas` marked `new` on a watched atom, `$aretire` ran `amark_now`
  before its diff, and the watch protocol marked `new` before the retire — so every version the program held before the
  write lost what it shared with the replaced one (use-after-free; the next write that walked a re-entered such version
  tripped `rt_node_diff`'s unknown-tag arm). MEASURED on the integrated builder (6387fc254's landing): the first file 1 passed,
  6 failed; the second WALLED (ClassCastException #object[]). Producer: `program_runtime.vs` `$aretire` / `kcas` (no mark
  before the diff), `core.vs` `prog-h-state-aset` / `-commit-loop!` retire BEFORE they notify and mark only what the
  caller holds, `prog-h-state-notify` marks nothing. `kernel_direct.py watchwrite` replays both orders over the real
  `kernel.wasm`: the round-4 order frees what the held version shares (4/4 shapes), the round-6 order keeps it whole.
- MF1 (the ruling of 2026-10-13: a value a form holds always reads its own bytes; `docs/semantics.md`, the working set).
  `kernel_direct.py mf1 hold window bind` — `mf1` replays the guards' protocol (a row answers X, a sibling row's policy evicts X's
  page, the next row faults): X reads its own bytes once the form has BOUND it (the emitter's `r.h`, kernel `eve_region_bind`; a
  row's answer holds nothing since round 2b); `hold` is the unit-lifetime hold list (marks, nesting, eviction proceeding, reuse
  refused); `window` is vs.tier's remap refused for a held slot; `bind` is round 2b's THE BINDING-SITE HOLDS: the mechanism
  (range check, exact counts, the entry leaving the list, the scan limit), proofs (a)-(d) (a 140-page scan under a 64-page
  policy: binding nothing holds nothing, a bound value keeps its bytes, a loop with a let-bound page value per iteration stays
  within 64 + 4 and reuses, an atom-stored value keeps its bytes across a later form), M3 (a persisted slab's stale counts reset
  at a run's start). `../persistence-tiers/port_direct_pin.py <kernel> <runtime> <program-runtime> --hold --scan --units` runs
  the same on the REAL port (the guards, the legs `leg:r.h` / `leg:r.l`, the unit rows). `binding_holds_emit.py <builder>`
  reads the emitter's half back: a builder carrying the emitter compiles `binding_holds_proof.vs` and the modules' imports,
  call sites and byte-identity between the DSL backend and the byte emitter are asserted. `../persistence-tiers/hold_cost.py`
  measures what a binding costs. Red on the round-1 tree (pm_leave held every answer: +144 regions claimed and no reuse for a
  140-page scan; no binding-site legs), green on round 2b's.
- MF1 round 3 (the round-2b audit's B1 B2 B3 M-1 M-2, one root: a hold is owned by whatever REACHES the value and lives as long as
  that owner — a COUNT, nothing dedupes by region; a closure's capture is its own hold, a stored closure and everything a stored
  root reaches is held by the retire ledger until the replacing swap). Red-first pins, each red on the round-2b tip (aea04716d) and green with
  round 3's: `probe_capture.py <kernel> [closures.wat]` (P1 a capture of a let-bound page value survives the let's exit; P2 a closure stored
  in an atom outlives its unit; P2b a closure inside a stored map; through the REAL closures module), `probe_child.py <kernel>` (P3
  `(swap! a assoc k x)` with x an adopted-page child of a fresh root; P3b a vector element; P3c a shared child; P3d an unpaired release; N7
  measured), and `frame_exec.py <builder> <kernel> <runtime> <program-runtime.wat> <closures.wat> [E1..E5]` (M-2: the emitter's frames for
  `binding_holds_exec_proof.vs` — compiled by a builder carrying the emitter — INSTANTIATED and RUN against the real kernel, the real legs
  `leg:r.h` / `leg:r.l`, the real clo1 and the unit rows; E1 B1, E2 B2, E3 M-1 the recur's release order, E4 proof (b), E5 proof (d); bytes and
  the kernel hold words asserted). `binding_holds_emit.py` gained `binding_holds_shape_proof.vs` (a language namespace then, where the
  call-shape scalar exclusion fires under `compile pair`; the unary `(* x)` identity, N8). `../../wasm-threads/tests/hmark_emit.py` tests
  transform.py's worker-task unit emission with a names file that carries the kernel spelling, and MEASURES that no link's own names do.
- MF1 round 4 (the round-3 audit's MF-1 MF-2 MF-3 and nits; one root again: a hold is owned by whatever REACHES the value). Red-first pins
  (`fb187915b`, each red on the merged tip kernel 8c6bedb4…): `probe_capture.py` P4 / P4b / P4c / P4d (a closure a form BINDS — read back from an atom by a
  later form — holds what it captures: bind and unbind descend the capture slots, recursively, exactly, in reverse order; a closure over non-page values holds
  nothing), `probe_child.py` N7 -> MF-3 (the run-start rebuild of the ledger's region counts: `retire_hold_rebuild` after `eve_hold_reset`; the STEAL clause of
  probe_n7.py; one hold per ledger ENTRY, a shared child included; no ledger -> 0), `frame_exec.py` E6 / E7 (the REAL legs on a bound closure; the REAL
  `rt-hold-reset`; neither needs a builder) and N3 in E3 (the value a loop returns is unheld by design), `probe_rand.py <kernel> [seeds=30] [steps=150]`
  (3 atoms swapping shared maps / closures / vectors of closures while a form binds page values and closures and the policy churns: held >= 1 and own bytes
  for everything reachable, nothing held at the end). `change-list-round3.txt` / `change-list-round4.txt` are the rule-22 change lists (N2), written before each
  build. `binding_holds_shape_proof.vs` is the namespace `vs.hold-shape` (N4: no allow-list row; since type-system unit N it
  spells the core's raw operations `vs.core/+` … instead of carrying the language marker). `../../wasm-threads/tests/hmark_emit.py` now tests the
  program-row lookup (`program/prog:vs.core/rt-unit-begin` / `rt-unit-end`) and the kernel-spelling fallback.
- Round 5 (the deferred retirement queue; the ruling of 2026-10-14, ledger 2:05 PM ET item 2). `rq_direct.py <kernel> [rqa rqb rqc rqs rqh rqd rql rqe rqm rqp rqf]`
  (kernel-direct; red-first on the unified kernel e5421865…, `change-list-round5.txt` + its AMENDMENT 1 are the rule-22 lists): (a) `rqa` a collection stored as a map value is freed when
  the write replacing it retires (exact: right after the settle; churn: growth, swept a write, reuse; a plain-retire control that grows); (b) `rqb` a builder block (handle + data) likewise,
  and kept while another atom's version reaches it; (c) `rqs` / `rqc` / `rqh` the retire's scan has an arm for builder, atom, closure, vector of closures, list, lazy seq, delay and atom
  cell (the receipt's `inconclusive` word is 0, 1,000 writes at other keys grow 0 regions, what the block references stays whole); (d) `rqd` the ledger spends one entry per REGION, not per
  leaf, on plain leaves of adopted pages (N9), and a run-start reset + rebuild gives the region exactly one hold back; `rql` a list stored in two atoms is one counted structure; `rqe` a
  form-bound vector / map of closures holds their captures (the round-4 probe_rand finding, `PROBE_RAND_BIND_KINDS=14415 probe_rand.py`); `rqm` the unified line's M2 parking composed with the
  queue (a nominee another atom holds is parked, then freed by that atom's plain release); `rqp` a replaced value that SHARES structure with its replacement keeps every shared node and
  the new value reads whole (vector via conj, map via assoc); `rqf` a binding of a small collection costs a box's when no page was ever adopted (eve.vs `_hold_coll`'s early-out; red on
  build 1). Measurement rules, from the first run over the rebuilt kernel (the kernel was right and the first drivers read the test's own garbage and slot reuse as a leak): build values
  garbage-free from ONE shared pool of elements, read "freed" exactly after the settle, judge a churn by growth + swept a write + reuse, and keep a plain-retire control.
  `rqi` is check 5.30 of the unification plan, shape 1, run BY NAME (it is red by design): an UNBOUND argument across a sibling row's eviction reads another page's bytes — an OPEN producer
  gap, named in the work doc. `rq_port.py <kernel> <runtime> <program-runtime.wasm>` runs the real rows: `rt-atom-retire-owned!` against the control `rt-atom-retire!`, and the legs' prefilter.
  `rq_cost.py <kernel> [pairs]` is the cost and byte accounting of binding a collection (a world with no page table and one with adopted pages) and of storing one. Own mode (kernel
  `retire_tree_diff_own`, row `rt-atom-retire-owned!`) is a DECLARATION by a writer that owns the values it replaces — no program holds them; the plain retire keeps today's rules — because
  freeing a value a program can hold needs the binding-site holds of slab memory the ruling's remedy has not yet reached (retire.vs THE DEFERRED RETIREMENT QUEUE).
- 5.30, the call-argument holds (the unification plan's check 5.30, shape 1: an argument in flight across a sibling row's eviction; the coordinator's ruling (i) on L04 round 5 —
  the fix is emitter-emitted holds at offset-typed call arguments, mechanism A extended to arguments in flight; jit_wasm.vs THE CALL-ARGUMENT HOLDS, `vs.wasm.backend`'s twin, `vs/docs/abi.md`).
  `rq_direct.py <kernel> rqi` is the kernel-direct replay WITHOUT any hold (red by construction: no emitted frame in a kernel-direct driver; run by name) and `rqj` the same replay WITH the
  hold the emitted frame takes (green on the unified kernel: no kernel change). The program-level proof is `frame_exec.py ... E8`: `binding_holds_arg_proof.vs` (a plain program, no host-typed
  binding but the control's) compiled by a builder carrying the emitter and its frames RUN against the real kernel and the real legs — arg-flight `(gp (gp 0) (gp 1))`, arg-let (a let local
  passed as an argument takes no second hold), arg-nest (two page values in flight at once). `binding_holds_emit.py` reads the same frames back (call-site counts, byte emitter == DSL
  backend, wasm-validate). No `.vs` deftest: a hostless single-process run adopts no page (every tier deftest here is a tamper or a two-run driver), so the contract is only observable
  where a page IS adopted — E8 / rqj; the builder-bound leg is a `vs test` of a deftest harness over a builder carrying the legs (chain24's gen-2), which the call-argument holds make
  trap on any builder WITHOUT them (every compiled call with a call argument holds, not only a let).
- `l04_watch_var_value_read_marks_test.vs` (unification merge, 2026-10-14): a value-position read of a var reads its own row (a registry of
  four or more rows, a var past row 0) and takes the row's read mark once (vars.vs `vr_mark`; `js/kr.retire_ledger_stats` word 2 `holds`). It pins
  the deletion of `$vrc`, the var-read cache that strode 8-byte rows over the 12-byte registry rows and answered without the mark. MEASURED on the
  committed builder (fbfaac950's): `FAIL (12 passed, 3 failed)`, walled=0 — the three hold-count assertions; it moves to `vs/test/vs/` when a
  builder cut from the unified tree passes it.
- `l04_c19` (RE-13) MOVED to `vs/test/vs/` (2026-10-19, the D-OPT-4 work): 6 passed, 0 failed on the builder at
  3659ca036 and on f08cb09's (the batched key draw); its rows are carried by every landed builder since.
- `l04_c16`/`l04_c17`/`l04_c18` (RE-14) encode contracts
  whose producers are blocked on cross-work pieces outside L04's owned files
  (see the file headers): they are red for
  those named reasons, not for the single-thread retire path, which
  `l04_c01`–`l04_c13` cover.

Disposition of the first round's 19 files (L04 plan §3): kept as-is — `re_m4a`,
`re_m4b`, `re_nf3` (honest, red on the shipped builder); rewritten into `l04_*` —
`re_c1a`, `re_c2b`, `re_m1a`, `re_m5`, `re_m8`, `re_m10` (C1/C2), `re_m1b` (C1 cap),
`re_c3`, `re_m3` (C7), `re_m6`, `re_m7` (C8), `re_c1b` (C6 mesh), `re_m9`, `re_nf1`
(C9, behavioural through the new row); deleted — `re_c2a`, `re_m2` (structural over
the hand mirror; C11's gate lines replace them).
