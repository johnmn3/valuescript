# TATWD attribution — Perf-B (2026-11-26)

Box: PB box (cloud container, 4 vCPU, 15 GB, sole tenant). Tools: wasmtime 45.0.1, wabt 1.0.39, python3 3.13.18 —
installed from the official releases this session. Trees: atom.broker tatwd/build-assembly @ ac297888fe (the Nov 11
set), its base 3f1b53d374 (the shipped pair c0ed2a39's source line: 15c3d95204 is its ancestor, 5 commits, vs/src
drift = repl/session.vs + vocab.vs only), and the integration branch claude/zealous-lamport-t99phl @ 2edadd43af
(pair CP25: builder c8bc69ea0e1ade17, core ae58ecbc9c92b980, kernel 2832f96e4d543d8e).

## 1. Reconciliation — the Nov 11 set against the integration tree

Method: for each source patch of the set (tatwd/attribution attr/PLAN.md's table, each read from its source branch),
the patch's distinctive added lines (stripped, > 25 chars, not comments) looked up in the integration tree's target
file; likewise its removed lines still present. Exact-line presence, not a semantic diff — residues were then read by
hand (below).

```
 1 D57    src/vs/kernel/wasm/atom.vs                 plus present 30/30  minus still present 1/1  (E1-E2-atom.vs.patch)
 2 D59    src/vs/kernel/wasm/tally.vs                plus present 116/119  minus still present 6/13  (D59-tally.vs.patch)
 3 TALLY  src/vs/kernel/wasm/tally.vs                plus present 67/67  minus still present 1/5  (E6-E9-tally.vs.patch)
 4 D59    src/vs/kernel/wasm/header-map.vs           plus present 1/1  minus still present 0/1  (D59-header-map.vs.patch)
 5 D57    src/vs/kernel/wasm/program_runtime.vs      plus present 26/43  minus still present 2/6  (E3-E5-E10-E11-D63-program_runtime.vs.patch)
 6 -      src/vs/kernel/wasm/program_runtime.vs      plus present 5/5  minus still present 0/1  (D60-pin-composed-on-E11.patch)
 7 -      src/vs/kernel/wasm/program_runtime.vs      plus present 56/56  minus still present 0/2  (d61-program_runtime.patch)
 8 -      src/vs/kernel/wasm/program_runtime.vs      plus present 1/1  minus still present 0/1  (D48.patch)
 9 -      src/vs/kernel/wasm/program_runtime.vs      plus present 1/1  minus still present 0/1  (D49.patch)
10 -      src/vs/kernel/wasm/program_runtime.vs      plus present 37/37  minus still present 1/1  (E-D17-program_runtime.patch)
11 -      src/vs/kernel/wasm/program_runtime.vs      plus present 5/5  minus still present 1/5  (O1.2-absorb-deopt.patch)
12 -      src/vs/kernel/wasm/program_runtime.vs      plus present 10/10  minus still present 1/3  (F-parse-long-sub.patch)
13 -      src/vs/kernel/wasm/program_runtime.vs      plus present 5/5  minus still present 0/0  (K-ssub-leaf.patch)
14 -      src/vs/kernel/wasm/program_runtime.vs      plus present 33/39  minus still present 0/1  (L-cs-split-leaf.patch)
15 -      src/vs/kernel/wasm/hamt.vs                 plus present 7/7  minus still present 0/6  (D55-hamt.vs.patch)
16 D57    src/vs/core.vs                             plus present 6/6  minus still present 1/7  (E12-core.vs.patch)
17 -      src/vs/core.vs                             plus present 14/14  minus still present 0/5  (combined-core.patch)
18 -      src/vs/analyzer.vs                         plus present 7/8  minus still present 0/0  (D69.patch)
19 SPLICE src/vs/analyzer.vs                         plus present 85/86  minus still present 0/3  (analyzer.vs.patch)
20 -      src/vs/macros.vs                           plus present 1/4  minus still present 3/3  (E-agg-helper-macros.patch)
21 SPLICE src/vs/macros.vs                           plus present 162/175  minus still present 5/21  (macros.vs.patch)
```

Residues read by hand:
- #2 D59 116/119: the three missing lines are the pend chunk's slot-zeroing stores — absent in the tree, consistent
  with rule 12 (never zero; reads bounded by the count word). The `STILL-` lines are the old enqueue bodies kept as the
  new `tl_zq_put_*` heads (same text).
- #5 D57 program_runtime 26/43: E3/E4/E5's per-CAS `alloc_block 4` / `free_block_off` of the displaced slot is replaced
  by stream 7's per-thread CAS scratch (program_runtime.vs ~20468, 2026-11-23, rule 12's four rules quoted there) —
  superseded, improved; `atom_cas_x` is called with the scratch's @128.
- #14 L-cs-split-leaf 33/39, #18 D69 7/8, #19 splice analyzer 85/86, #21 splice macros 162/175: reworked forms (the
  barrier restructured; the split leaf reworked); no missing behaviour found on reading.
- #20 E-agg-helper-macros 1/4: DELIBERATELY REVERTED 2026-11-14 — macros.vs, the comment above `-agg-helper-row`:
  on pair f6f77930 the fused nine-operand `(add-row! tab name v0…v6)` measured 4.96 µs/row vs 0.97 µs for
  `stage!`×4 + `add!` (a nine-operand call takes the many-operand path every row).
- Splice: present and DEFAULT-ON in the integration tree (macros.vs `f5-splice-on?`: off only with VS_F5_SPLICE=0);
  in the Nov 11 set it was default-OFF (assembly analyzer `f5-splice-on?` needs =1). In the refused pair splice could
  cost only compile-time census, not the gate probe's run time.
- The integration kernel 2832f96e exports E9's `tally_scope_keep_strict`: the tally/D59/D57 groups are in the shipped
  kernel, not only in source.

Verdict: of the set, every patch is landed (several improved) except #20, dropped on measurement. Nothing of the set
remains to hand to the landing lane.

Phantom banked: "add-row! (9 args) / add-row-w! (11 args) are not callable from a compiled program" (cohost-parfuse
LOG.md ~l.1901; docs/handoff/streams-2026-11-23.md l.65; macros.vs ~l.6624 — measured on pair 38eb2ee8 / CP17
records) does not reproduce at CP25: a program compiled by c8bc69ea calls (open! 1 0 0 0 0) → a table,
(add-row! t "abc" 1 0 0 0 0 0 0) → 0, (add-row-w! t "xabcx" 1 4 1 0 0 0 0 0 0) → 0, (win-rows) → 1.

## 2. Attribution — the Nov 11 pair's speed-gate cost is D59

Pair rebuilt on the PB box by driver37's steps (tatwd/attribution @ 2ebb26a34c; local clone instead of a GitHub
clone; the load gate disabled on a sole-tenant box — the only two changes): renc census 2902 written / 0 refused /
0 failed (460 s here, 706 s on J), parity 2902/2902, renc-check stale 16 (as J), kernel 38d9f5d024a48702, probe
mint 425 s, linkstream 13 runs · 6,308 definitions · 6,758 modules · 1,926,424 B, builder 55f3e05d56488c1d — the
refused pair, byte for byte.

Gates (toolchain/speed-gate, fastest of 3 alternating rounds):

| pair vs c0ed2a39 | box, load1 | new | previous | ratio |
|---|---|---|---|---|
| Nov 11 55f3e05d, in-land | PB, ~2 (own jobs) | 6.48 | 6.05 | 1.07 STOP |
| Nov 11 55f3e05d, standalone | PB, ~2 (own jobs) | 6.30 | 5.90 | 1.07 STOP |
| Nov 11 55f3e05d, standalone | PB, ~1.0 idle | 6.51 | 6.00 | **1.08 STOP** |
| CP25 c8bc69ea, standalone | PB, ~1.0 idle | 5.03 | 6.30 | **0.80 PASS** |

Method: the probe compiled by each pair with `vs compile` (its `.names` sidecar), rewired so `proc_exit` returns
(the guest profiler writes only on a normal return): the import renamed to a no-op module preloaded as `pb`, the
`unreachable` after `_start`'s last proc_exit turned into `return`; profiled with `wasmtime --profile=guest,…,1ms`.
Kernel frames (the probe's low function indices carry no names) named by matching each function's opcode sequence
against the pair's own kernel rebuilt with names (`kernel-rebuild` → `wat2wasm --debug-names`; each rebuild byte-
identical to the pair's kernel.wasm when assembled without names: be933774137c179e for c0ed2a39, 2832f96e4d543d8e for
CP25, 38d9f5d024a48702 for Nov 11).

Inclusive ms, c0ed2a39 → Nov 11 (1 sample = 1 ms; the two runs were taken at different loads, so compare frames, not
totals):

```
total A 7349 ms  B 7220 ms  delta -129 (-1.8%)
 incl A  incl B   dIncl  self A  self B   dSelf  name
      0     499    +499       0     225    +225  K:tl_zp_pend_d
    152     618    +466      52      43      -9  K:tl_enqueue_d
    588    1020    +432      75      78      +3  K:tl_drop_yd
    632    1062    +430      52      35     -17  K:tally_drop
    863    1281    +418      31      25      -6  K:tl_drop_y
   1249    1649    +400      38      45      +7  K:tally_keep_set
      0     384    +384       0      82     +82  K:tl_zp_drain
```

New frames: `tl_zp_pend_d` and `tl_zp_drain` (both D59), ~880 ms; `tl_enqueue_d` grows by the pend it now calls.
`tally_hold` does not move (E6–E9's count CAS costs nothing visible); no D57 atom frame and no splice frame is on the
probe's path. Counters over the probe (`rt-kstat-tally`): freed 2,003,124 (Nov 11) vs 2,003,083 (c0ed2a39), failed
pends 0, advancing flush calls ~1.0M in both — the pending path frees nothing extra here.

Root cause (producer): D59's `tl_enqueue_d` / `tl_enqueue_u0` have their arms swapped. `tl_zq_put_*` answers 1 when
the entry is queued and 0 when the queue refuses; the enqueue answered 1 on a refusal (no entry anywhere — the block
keeps QUEUED and is never freed) and pended every put that queued (a second entry per zero, which the next drain claims
and re-puts). Live at the integration tip (tally.vs 1198–1201, 1224–1227 @ e73fe8a5e4) and in CP25's kernel 2832f96e.
Fix: swap the arms (branch perfb/d59-enqueue).

## 3. The fix — perfb/d59-enqueue @ 30a6d50350

Two arms swapped back in tally.vs (`tl_enqueue_d`, `tl_enqueue_u0`); nothing else. `records.py check` on that tree:
definitions 17,611 · stale 0 · doubled 0 (tally.vs is a kernel source: it reaches a pair through the landing's kernel
leg). Probe pair over the integration tip e73fe8a5e4, procedure §3 on the PB box: kernel b131cc7434c28290 (K1,
ks_lowered), runtime.wasm byte-identical to the committed one, linkstream 6,966 defs · 7,503 modules, ARM-CHECK
CLEAN, builder 2661d48aa300d503, core a436cb1d6329934c, SYMTAB-VERIFY OK on both.

| gate, PB box idle (load1 0.6–1.4) | new | previous | ratio |
|---|---|---|---|
| in-land vs CP25 c8bc69ea | 3.69 | 3.87 | 0.95 PASS |
| standalone vs CP25 | 3.84 | 3.99 | 0.96 PASS |
| standalone vs c0ed2a39 | 3.76 | 6.47 | 0.58 PASS |

Named tests, same files on the fix pair and on CP25: reduced_tag_tally, pmap_release, retire_oracle_seeds,
d2_stream_alloc, wbuf_record PASS on both; kcas_displaced_old (11/1) and retire_oracle_pins (30/1) fail identically
on both (the same retire_oracle_pins assertion — seed 501's oracle-budgeted validators case, identical page budgets;
byte-identical runner output for kcas_displaced_old): pre-existing at CP25.

Disposition: land the fix (one kernel source, two lines). Nothing else of the Nov 11 set is outstanding (§1).
