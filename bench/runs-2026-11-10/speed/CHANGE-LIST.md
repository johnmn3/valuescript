# Vanilla 1BRC speed unit: the change list for one build

Written 2026-11-10 at about 1:45 AM ET by the planner. I worked read-only. I wrote only this file.

- **Tree:** `/home/user/wt/integ` at `2eaff926` (that commit re-encodes the vars port for D54).
- **Installed pair:** `ef1da003b0a1aefe` (`sha256sum < vs/src/vs/kernel/wasm/valuescript.wasm`). D54 had not landed at 1:43 AM ET.
- **Inputs:** the four readers (split, parse, chunks, pscr) and the measurer. Their receipts are under `landing/speed/{split,parse,chunks,pscr,measure}/`.
- **Re-checked here:** every file:line cited below was re-read in the tree. Every measured number was re-read from its receipt file.

**The ask:** the operator, 2026-11-09: "we need to get that vanilla number toward vs vanilla". This unit moves MASTER-PLAN **SB1** (vanilla 1BRC, raw VS). The references are `bench_stream`/`bench_mmap` at 56-73 ns/row and cfast at 20 ns/row.

## 0. The decision

This is **one records-only landing**. `core.vs`, `macros.vs` and `analyzer.vs` are minted. There is no `kernel-rebuild`, no runtime leg and no port re-encode. It carries the four largest **measured** savings, and all four are records-only:

|       | item                                                                                                   | plan unit                       | measured saving                                                 | risk   |
| ----- | ------------------------------------------------------------------------------------------------------ | ------------------------------- | --------------------------------------------------------------- | ------ |
| **A** | `clojure.string/split-lines` answers through the kernel row `rt-cs-split`                              | SB1 (no O-unit; ledger it)      | −2.14…−2.28 µs/line (500k); −11.26 s of 20.77 s split (5M)      | low    |
| **B** | `subs` with 2 or 3 arguments in call position calls the kernel row directly, skipping core's forwarder | SB1, SB8 (no O-unit; ledger it) | −2.12…−2.82 µs/row of the fold                                  | low    |
| **C** | Indexed chunks: a `partition-all` chunk of a vector carries its window, and F5 reads rows by index     | **O2.2**                        | −2.24…−2.63 µs/row of the fold, plus format 2.8 s → 68 ms at 5M | medium |
| **D** | The F5 site takes the stage's `[name t]` vector apart, so it is never built                            | **O6.2** (its F5-site case)     | −2.43 µs/row of the fold                                        | medium |

**Why no kernel item rides:**

- Any `program_runtime.vs` change makes this landing a port re-encode.
- MASTER-PLAN §5 then requires carrying every change queued for that port (step 5a: O1.2's `absorb!` deopt, D17, the O1.4/O2.5 PSCR work, D48, D49, D52), or naming each one left out.
- The largest kernel candidate is the PSCR fused row. Its saving is a WAT-model estimate, not an in-situ measurement.
- So that work is the next unit, measured on a probe pair first (§5).

## 1. Baseline (measured on this box, pair `ef1da003`, output hash checked on every run)

> The installed pair when the build runs is `756da5f952c5649d` (D54's landing, 95d81147). G0 compiled the old set on it (`landing/speed/g0/`), and G4's old/new pairs run against that. The ef1da003 rows below are the readers' receipts.

| run                                                | split-ms                       | fold-ms               | format-ms       | wall                         | receipt                 |
| -------------------------------------------------- | ------------------------------ | --------------------- | --------------- | ---------------------------- | ----------------------- |
| 500k, plain wasmtime, 1 thread, 3 reps, 1:15 AM ET | 1,907 / 1,998 / 2,038          | 5,241 / 5,455 / 5,558 | 260 / 288 / 332 | 7.66-7.96 s                  | `measure/refrun.log`    |
| 500k, plain wasmtime, 11:36 PM ET                  | 2,049 / 2,086                  | 5,592 / 5,703         | 297 / 355       | 8.07-9.06 s                  | `split/van/van500k.log` |
| 5M, vs-mesh, 1 worker, 11:38 PM ET                 | 20,766                         | 56,649                | 2,648           | 80.99 s                      | `split/van/mesh5m.log`  |
| 5M, task statement (entry 27)                      | 21,900                         | 57,600                | 2,900           | 83.4 s (50.8 s at 4 workers) | MASTER-PLAN SB1         |
| bench_stream, 500k, vs-mesh, 1 worker              | WORKER 29-30 ms (58-60 ns/row) |                       |                 | 0.19-0.21 s                  | `measure/refrun.log`    |
| cfast, 500k, 1 worker                              |                                |                       |                 | 10-11 ms                     | `measure/refrun.log`    |

The expected hashes are `f43829e4791bc3f2` (v500k) and `7db216cc818c52a3` (m5). The hash is the sha256 of the `^{` and `^stations=` lines, cut to 16 hex characters.

**Where the 500k fold goes in situ.** These figures come from the measurer, at 1:04-1:07 AM ET with the box idle, as min/median ns per row. They sum to fold-pa's 11,116/11,371 within 0.3%.

| component                                                              | ns/row        | item that removes it                             |
| ---------------------------------------------------------------------- | ------------- | ------------------------------------------------ |
| seq walk of fresh partition-all chunks                                 | 2,786 / 2,954 | **C**                                            |
| `str/index-of ";"`                                                     | 180 / 257     | —                                                |
| the two `subs` in parse-line                                           | 2,550 / 2,593 | **B** (also the 2.09 `subs` inside parse-tenths) |
| parse-tenths                                                           | 2,247 / 2,385 | —                                                |
| the `[name t]` vector, its two `(nth y i nil)` and the parse-line call | 2,234 / 2,045 | **D**                                            |
| table path (open!, helper, 4 stage!, add!)                             | 1,144 / 1,107 | —                                                |

The split at 500k is 3,814/3,996 ns per line. Of that, the call is 2,960/2,966 and the var's seal is 1,138/1,188.

## 2. Every candidate, ranked by measured saving per unit of risk

| #   | candidate (reader)                                                                                                          | where                                               | saving and basis                                                                             | risk                                                         | build                | this build?         |
| --- | --------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------- | -------------------------------------------------------------------------------------------- | ------------------------------------------------------------ | -------------------- | ------------------- |
| A   | split-lines through the kernel row (split F1)                                                                               | core.vs:12349-12355                                 | **measured** 2.14-2.28 µs/line at 500k; 2.25 at 5M                                           | low                                                          | records-only         | **yes**             |
| B   | `subs` in call position → kernel rows (parse fix 1)                                                                         | analyzer.vs:1071-1081                               | **measured** 2.12-2.82 µs/row                                                                | low                                                          | records-only         | **yes**             |
| C   | O2.2 indexed chunks (chunks)                                                                                                | core.vs + macros.vs                                 | **measured** 2.24-2.63 µs/row fold, plus 0.45-0.55 µs/row format                             | medium                                                       | records-only         | **yes**             |
| D   | O6.2 at the F5 site (parse fix 2)                                                                                           | macros.vs                                           | **measured** 2.43 µs/row                                                                     | medium                                                       | records-only         | **yes**             |
| E   | PSCR fused row `add-row!` plus D17 (pscr fix 1)                                                                             | program_runtime.vs pscr_add :88847, macros -agg-row | **estimated** 0.5-0.7 µs/row (WAT model × in-situ factor); the path costs 1.1 µs/row in situ | medium                                                       | port re-encode       | next unit           |
| E2  | `(add-row! tab y)` reading the vector (pscr fix 2)                                                                          | program_runtime.vs                                  | superseded by D (no vector is left)                                                          | —                                                            | port re-encode       | no                  |
| F   | `rt-parse-long-sub` (parse fix 3)                                                                                           | program_runtime.vs f870 :21561                      | reasoned ≈0.9 µs/row once B lands                                                            | moderate                                                     | port re-encode       | next unit           |
| G-J | one index-of row / an early char exit in `eqv_m` / a text arm for `first` / negative boxes from the table (parse fixes 4-7) | program_runtime.vs :24831, :19214, core.vs:4887     | micro-measured ≈0.3 / 0.11 / 0.12 / 0.03 µs/row                                              | low                                                          | port re-encode       | next unit           |
| K   | `rt-ssub` leaf fast path (split F3)                                                                                         | program_runtime.vs:19780                            | 0 for vanilla once A lands                                                                   | low                                                          | port re-encode       | next unit           |
| L   | `cs_split` leaf arm plus a vec.vs leaf builder (split F2)                                                                   | program_runtime.vs:25304, vec.vs:1676               | **estimated** 0.75 → ~0.3 µs/line (profile shares)                                           | medium                                                       | kernel-rebuild       | kernel unit         |
| M   | SHA: streaming state, `read_be32` (split F4a)                                                                               | sha256.vs, eve.vs:2773                              | unknown until a probe pair; the seal is ~0.9 µs/line                                         | low-medium                                                   | kernel-rebuild       | kernel unit         |
| N   | seal policy for var roots (split F4b)                                                                                       | eve.vs:4211-4218                                    | at most 4.4 s at 5M; this is an eve content-addressing change                                | high                                                         | kernel-rebuild       | design unit         |
| O   | parallel or fused split (split F5; F6 FWD; O2.3)                                                                            | analyzer.vs:5140-5250                               | at most the whole serial split at 4 workers                                                  | high                                                         | design               | design unit         |
| P   | elide the fn-body scope in forwarders (parse fix 1b)                                                                        | jit_wasm.vs:9754-9772                               | ~1 µs per forwarder call that returns a fresh value                                          | medium; re-mints what the pair emits differently             | records (emitter)    | later               |
| Q   | windows and PSCR window keys (parse fix 8, O2.3)                                                                            | program_runtime.vs, macros.vs:5446-5466             | ≈0.45 µs per substring removed                                                               | medium-high                                                  | port re-encode       | O2.3                |
| R   | K1 INLINE for program_runtime (pscr fix 4)                                                                                  | wasm/transpile.vs:3783-3785, :3847-3851             | model 230-320 ns/row on the table path                                                       | toolchain-wide                                               | port re-encode (all) | later               |
| S   | `-C inlining=y`                                                                                                             | host flag                                           | fold 9.1-9.7 → 7.0-7.4 µs/row (pscr)                                                         | none                                                         | none                 | D-OPT-3 governs     |
| T   | delete the tier-2 machine (D40, pscr fix 5)                                                                                 | macros.vs:5226-5283                                 | 0 (unreachable: tier is the literal 1, :5977-5978)                                           | none                                                         | records-only         | with step 5a / O1.4 |
| U   | O2.2's count arm (`o22-apply.py` step (e))                                                                                  | core.vs:19721                                       | 0 for vanilla                                                                                | low; adds a test to every call that reaches `prog--count--1` | records-only         | **left out**        |

## 3. The build's four items

### A. split-lines through the kernel row (core.vs; records-only)

**Where:**

- `vs/src/vs/core.vs:12349-12355`, `prog--clojure-string--split-lines`.
- Its comment at :12343-12348.

**Change:**

- The body becomes `(rt-cs-split s "\n" 1)` for every input. Today that call is already the arm for ropes, `""` and non-strings (:12354-12355). The `line-range-leaf?` / `line-range-lines` arm goes.
- Rewrite the comment to carry the measurement. Today's comment says "one native \n find and one copy a line". What actually runs per line is `rt-str-find`, then `rt-ssub` (a staging block plus a guarded read per byte), then `rt-accpush`, inside a tally scope per iteration. `rt-accvec` then makes a second copy. That costs 3.18 µs/line for the call alone at 5M, against 0.78 for `rt-cs-split` (`split/p3/p3-5m.log`).

**Saves (measured, vancs vs vanilla, interleaved, both runs CORRECT):**

| run                                | split-ms (vanilla → vancs)  | change                | other                | receipt                 |
| ---------------------------------- | --------------------------- | --------------------- | -------------------- | ----------------------- |
| 500k, plain wasmtime, 11:36 PM ET  | 2,086 → 948 and 2,049 → 981 | −2.28 / −2.14 µs/line | —                    | `split/van/van500k.log` |
| 5M, vs-mesh, 1 worker, 11:38 PM ET | 20,766 → 9,502              | −11.26 s              | wall 80.99 → 70.40 s | `split/van/mesh5m.log`  |

The SHA that `rt-struct-set-mut` takes of the whole text when it builds the LineRange (about 0.3 s at 5M) goes too.

**Semantics pin:**

- Move `speed/pins/split_lines_contract_test.vs` into `vs/test/vs/`. It holds p4's 22 cases with the JVM answers: `""`, `"\n"`, `"\r\n"`, `"a\r"`, `"a\r\r\n"`, `"\n\na"`, `"a\n\n\n"`, `"\r"`, `"a\n\r\nb"`, `"\r\n\r\n"`, non-ASCII, and a 20,000-byte line. It also checks that the answer is a vector of strings equal to `rt-cs-split`'s, and checks count, nth, peek and subvec.
- Existing tests: `clojure_string_test`, `line_view_test`, `line_range_seq_test` (its :4 already names split-lines as `rt-cs-split` with crlf 1), `bytewin_test`, `fold_fusion_test`.

**Does not change:**

- What split-lines answers: a vector of plain strings. The 22 cases agree three ways.
- `line-range-of`, `line-view-of` and the LineRange seq rows. F1's line-range door still takes them.
- `rt-cs-split` itself.
- The def's seal: 4,412 ms of the 9,034 ms def at 5M remains (items M and N).

### B. `subs` in call position calls the kernel rows (analyzer.vs; records-only)

**Where:** `vs/src/vs/analyzer.vs`, the generic call path at :1071-1081.

**Change:** after the head is analyzed, rewrite the head var when all of these hold:

- The head is the var node `vs.core/char-subs`. Today that node is produced only by `text-core-name` (:9246-9249) or `text-full-name` (:9229-9245), from a bare or qualified `subs`.
- The call has exactly 2 or 3 operands.
- The namespace is a user one, by the same test text-core-name applies: `text-chars-ns?` and not `cljs-lowering?`.
- The namespace carries no `--vs-redef/subs` mark (`mark-redef-vars!` :3277).

The rewritten head is `(make-var-node (__vs-internId "vs.core/rt-text-subs2") …)` for 2 operands, or `rt-text-subs3` for 3. These are the rows the forwarders call (core.vs:12375-12376). Their exports are program_runtime.vs:23256 and :23258.

These cases are untouched:

- value position, such as `(map subs …)`;
- 1 operand, or 4 or more;
- the `.substring` arm (:9522);
- every lang namespace, for example the generated `repl/vocab.vs`, which is `{:vs/lang true}` and calls `vs.core/char-subs` by name.

**Saves (measured, `parse/e2e/h.vs` variant A vs B):**

- 500k, plain wasmtime, the last three interleaved reps, both hashes exact.
- fold-ms 6,261 / 5,892 / 6,442 → 4,834 / 4,894 / 4,849.
- That is a median of −1,412 ms (−2.82 µs/row) and a min-to-min of −1,058 ms (−2.12 µs/row).
- Micro (p4x): parse-line 7,257 → 4,196 ns.
- What disappears: core's forwarder `prog--vs-core--char-subs--2` / `--3` opens its own fn-body tally scope (jit_wasm.vs:9754-9772). It hands the fresh string over to the caller's scope: p6x measured +980 ns per fresh return. There are 4.09 calls per row (the fifth is `(subs s 1)` on the 8.66% of rows that are negative).

**Semantics pin:** write a new `vs/test/vs/subs_call_route_test.vs` covering:

- 2- and 3-operand `subs` on ASCII and non-ASCII: `(subs "héllo" 1 3)` is `"él"`, `(subs "héllo" 2)` is `"llo"`.
- Both ends of a string.
- A nil end gives NullPointerException.
- `(subs s 2 1)` gives StringIndexOutOfBoundsException with "begin 2, end 1, length 3".
- A nil string gives NPE; a non-string gives ClassCastException with today's message.
- `(map subs ["abc"] [1])` and `(apply subs ["abc" 1 2])`.
- A local named `subs` and a namespace def named `subs` keep their own.
- `(with-redefs [subs …] (subs "abc" 1))`: measure its answer on the current pair first, then pin that answer.

Existing pins: `pkt_a1_values_test` (:147-148), `numerics_strings_test` (:99-101), `pkt_a6a_string_test`, `core_fn_arity_test` (:48, :68, :80), `nth_errors_test`.

Compile-time witnesses:

- Vanilla still lowers: `add-row__agg` is in its names. The F1/F5 purity verdicts read source symbol names (`f1-call-purity`, analyzer.vs:4258-4278), so the route cannot make a stage "unknown". The parse reader measured the opposite case: `e2e/vanilla_r.vs`, with the rows spelled in source, lost F5.
- Vanilla's fold closure calls `rt-text-subs3` / `rt-text-subs2`, not `prog--vs-core--char-subs--3` / `--2`.

**Does not change:**

- Which rows run: the forwarders called exactly these rows.
- Exceptions and arity errors.
- Value-position `subs`.
- The `count` and index-of routes.
- The forwarders themselves. Deleting them needs `prog:vs.core/char-subs/2|3` rows, which is a port re-encode.
- No corpus record emits differently, because the route applies to user namespaces only.

### C. O2.2 indexed chunks (core.vs + macros.vs; records-only)

**Where (core.vs):**

- `lazy-seq-gen-w` is new, beside `lazy-seq-gen-v` (:1522-1536). It is the same 8-slot LZSQ frame, kind 5. Slot 5 holds `(rt-addr v)`, slots 6-7 hold `p` and `q` as raw ints, and the force closure holds `v`.
- `rt-window-parts` is new, beside `rt-range-parts` (:6761). It answers `[v lo hi]` for a kind-5 carrier, `[c 0 (rt-vcount c)]` for a kernel VEC (`rt-vec?`), and false otherwise.
- `prog-h-reduce-window` is new, and `prog-h-reduce-gen` (:6815-6823) gets a kind-5 arm.
- `prog-h-lzpartvec` (:7722-7728) makes each chunk with `(lazy-seq-gen-w (fn [] (prog-h-lzpvcells v i e)) nil 5 v i e)`. The thunk is the same as today's.

**Where (macros.vs):**

- `-agg-loop` (:5347-5392) gets a window door ahead of the `rt-indexed?` door.
- `-agg-window-arm` is new. It walks blocks of 4096 rows with the index carried as halves `h, l < 4096`, so no number is boxed per step. It reads each row with `(vs.core/rt-hof-at v h l)` (export at program_runtime.vs:26663). A deopt continues with `(drop (- (+ (* 4096 h) l) lo) s)`.

**The code to use:**

- `speed/o22-apply.py`, dry-run in `speed/o22-dry/`, which is pending review (task #34).
- Leave out its step (e), the `prog--count--1` kind-5 arm (§5).
- Fold in the review's confirmed findings.

**Saves (measured, `chunks/fold_hw.vs` vs `fold_pa.vs`):** `fold_hw` is the window arm written by hand with the landed helper and cap verbatim; `fold_pa` is vanilla. Every run's hash is exact.

| run                                                             | fold-ms (fold_pa → fold_hw)                                                                       | format-ms                      | wall            | receipt                    |
| --------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- | ------------------------------ | --------------- | -------------------------- |
| 500k, plain wasmtime, ×3 interleaved, 12:23-12:24 AM ET         | 5,681 / 5,945 / 5,993 → 4,655 / 4,774 / 4,560 (median −1,290 ms = −2.58 µs/row; min-to-min −2.24) | 270 / 351 / 297 → 50 / 80 / 49 | —               | `chunks/runfold-w500k.log` |
| 5M, vs-mesh, 1 worker, ×1 each, 12:27-12:30 AM ET, load 3.5-4.6 | 56,176 → 43,026 (−13.15 s)                                                                        | 2,809 → 68                     | 80.47 → 64.24 s | `chunks/runmesh-m5-1w.log` |

The format drop comes from the chunk cells no longer being made, so their deferred frees go too.

**Semantics pin:**

- Move `speed/pins/partition_all_window_test.vs` into `vs/test/vs/`. It covers:
  - reduce over a chunk with an init, without one, and with `reduced`;
  - count values;
  - a fused fold equal to the unfused one;
  - a deopt in the middle of a window equal to the unfused fold;
  - the **execution witness**: `(realized? chunk)` is false after a fused fold. That row is red on the current pair, which is its purpose.
- Existing tests: `partition_all_slice_test` (the chunk's own semantics: LazySeq, not counted, `=`, hash, printing), `pmap_release_test`, `fold_fusion_test`, the `lagg-probes/agg-fire.vs` and `agg-consts.vs` probes, and the `pscr_*` tests.

**Does not change:**

- What a chunk is to its readers:
  - `seq?` is true;
  - with a nil cname, class reads `clojure.lang.LazySeq` (core.vs:15119-15121);
  - `counted?` and `chunked-seq?` are false (:6705-6716, :5473-5478);
  - `=`, hash, printing and `conj` are unchanged;
  - ~~`realized?` is false before a walk.~~ Superseded by review finding 1 (implement:C, 2026-11-10): a chunk answers `realized?` **true**, Clojure's answer for a segment (`(doall (take n s))`). The carrier's own `vs.core/lazy-realized?` flag stays false through a fused fold or a reduce, which is the pin's execution witness.
- The seq walk, which uses the same thunk.
- `partition-all` over a non-vector, or with step ≠ n.
- pmap's hand-off (core.vs:6341-6411; measured below 0.3% of a chunk's fold).
- F1's door (macros.vs:3256; vanilla has no such site).
- `count` of a chunk, which realizes it exactly as today.

**Risk (medium):**

1. **Required arm.** `prog-h-reduce-gen`'s else arm reads every kind above 3 as a cycle, so the kind-5 arm is mandatory. Without it, `prog--reduce--3` and `--2` (:6824-6870), which dispatch on `(< 0 kind)`, would answer wrongly.
2. **Other gen-kind readers.** Those at :6469, :6490, :6576 and :19753 test kind 1 only, so kind 5 takes their generic arms. The kernel treats every LZSQ frame by its slot count (program_runtime.vs:24308-24312; retire.vs:174).
3. **Retention.** The force closure holds `v` for the chunk's life, as `lazy-seq-gen-v`'s closure does. A walked chunk that a caller keeps now keeps the source vector alive; today it does not. The gate records maxrss (§8).
4. **Rule 11.** The carrier is written once, lives in the slab, and is only read after that.
5. **Rule 12.** One 64-byte frame per chunk; no scratch buffer and no arena.

### D. O6.2's F5-site case: the stage's tail vector taken apart at the site (macros.vs; records-only)

> **2026-11-10, after the build's fix review: D lands OFF by default (`VS_F5_SPLICE=1` turns it on).** The adversarial review of the fix agent's admission guard (wc2698m3m) confirmed splices still admitted where the answer differs from no-fuse:
>
> - a def or declare inside a fn or let body between the stage and the site;
> - a meaning shift earlier in the site's own root form;
> - a return `:tag` in the attr map;
> - a metadata-only redefinition;
> - a same-text re-def under a new ns context.
>
> MASTER-PLAN §6 requires a default-on rewrite to keep Clojure's answers, so the default stays off. The machinery lands: macros.vs `f5-splice-on?` / `f5-splice-force!`, agg_stage_splice_test's walk rows, and a second pin run with the switch on. The default flips when an allowlist barrier makes admission sound by construction (next unit).
>
> SB1 loses D's −2.43 µs/row until then. The candidate gate records the splice-on vanilla run as D's own delta.

**Where (macros.vs):**

- The decision is made in `-agg-try-site` (:5860). That is where `defs`, `qprefix` and `locals` are in hand, beside the `-agg-stage-pure?` test.
- It is carried as a fifth element of `cf` through `agg-emit-site` (:5398) and `-agg-loop` (:5347), then as a seventh element of `rg` into `-agg-row` (:5284-5326). This respects the 7-fixed-parameter limit.
- The stage gets its own capture def through `-agg-cap-defn` (:5504), deduplicated the way the step's caps are (:5956-5976).
- The guard in `agg-emit-site` becomes `(if (if (identical? (deref (var step)) step__aggcap) (identical? (deref (var stage)) stage__aggcap) false) lowered orig)`.

**Change:** splice only when every condition below holds. Otherwise emit today's form.

- The last stage is `map` over a bare symbol.
- Its unit def, found by `(-agg-defs-find defs (str qprefix nm))` (:4558), has the verdict "pure" and no `:dynamic`, `:twice-defined` or `:macro` flag.
- `-agg-defn-parts` (:4632) gives exactly one params vector, holding one plain symbol.
- Following only `let`, `let*`, `if` with an else branch, and `do`, every tail of the body is a 2-element vector literal `[e0 e1]`.
- The body has no `recur`, `loop`, `fn`, `fn*`, `letfn` or `try`.
- No free symbol of the body is bound in the site's `locals`, and none contains `__agg`.
- No name the body binds appears in the row's deopt, next or helper forms. Those forms use bare `reduce`, `transient`, `persistent!`, `no-fuse`, `map`, the step and the stage (`-agg-deopt-form` :5330, `-agg-chain-form` :5194).

When it splices, the form changes like this:

- **Today (:5313-5320):** `(let [y (stage x)] (let [k (nth y 0 nil) v (nth y 1 nil)] …))`.
- **After:** `(let [<param> x] <body>)`, where each tail `[e0 e1]` becomes `(let [k__aggK e0 v__aggK e1] <today's helper call and (= o 2) test>)`.

**Saves (measured, `h.vs` variant B vs C):** C is B with parse-line's vector taken apart at the site by hand.

- fold-ms 4,834 / 4,894 / 4,849 → 4,962 / 3,634 / 3,617.
- That is a median of −1,215 ms and a min-to-min of −1,217 ms: −2.43 µs/row, hash exact.
- On the first three reps, which ran under heavier contention, C was faster in all three, by 2.0-2.5 s.
- Micro (p4x):
  - the vector: −1.29 µs/row (`leg:k.vc` and two `leg:k.vp`, its `rt-drop-own` retire walk, and its toss);
  - the two `(nth y i nil)` reads: −0.32 µs/row.
- The measurer's in-situ component is 2,045/2,234 ns/row.

**Semantics pin:** write a new `vs/test/vs/agg_stage_splice_test.vs` covering:

- **Vanilla's shape splices**, and its output equals `(no-fuse …)`.
- **Each refusal shape answers exactly as `(no-fuse …)`:**
  - a multi-arity stage;
  - a variadic stage;
  - a destructuring parameter;
  - a tail that is not a literal;
  - a 3-element literal;
  - an `if` without an else;
  - a stage from another namespace;
  - a stage that binds a local named `map`;
  - a site local that shadows a free symbol of the body;
  - a `^:dynamic` stage;
  - a body containing `loop` or `recur`.
- **Redefining the stage at run time** (alter-var-root) gives output equal to `(no-fuse …)`.
  - Measure this row on the current pair first. THE INLINER already inlines a call-position stage, so if the row is red today it is a pre-existing defect: name it.
  - D's guard closes that defect for spliced stages.
- **A stage that throws on row k** (a line with no `;`) raises the same exception class and message as `(no-fuse …)`.
- **A deopt in the middle of a chunk** (a Double) gives output equal to `(no-fuse …)`.
- The `row-of` stage in `partition_all_window_test` splices too.

Compile-time witnesses:

- `vs.macros/agg-walk-form` (the tool that printed `diag/walk.out`) shows no `(nth y__agg…)` read for vanilla.
- `parse-line__aggcap` is in vanilla's names.
- `check-compiler-lints` CAPTURE-BY-SYMBOL holds the new cap to `(deref (var …))`.

**Does not change:**

- The stage's defn: it is still compiled, and the deopt and the guard's fallback call it through its var.
- The helper and its doors: `rt-int32?` and `string?` (:5446-5466).
- The deopt continuation, which recomputes row i through the original chain; the stage is pure.
- F5's recognition.
- Tails that are not literals: the vector is built as today.
- O6.2's general return shapes (per-defn summaries along def-use edges, which depend on O3.2 and O6.1).

**Risk (medium):** this is a splice at source level. Evaluation order is e0 then e1, as the vector literal evaluated them. Nothing outside the lowering's own two reads ever saw the vector.

## 4. What else rides, by rule

These rules follow CLAUDE.md rule 22 and procedure §3.

- **D54:** if it has not landed when this build's records freeze, its committed vars-port records (`2eaff926`) ride this landing. Its pin, row `d54-var-intern-race` in `vs/wasm-threads/tests/run.py`, joins the named tests. If it has landed, its pair is the lineage builder and the baseline.
- **D56** (`core.vs prog-h-state-swap-loop!`, `.work/status.md` 1:12 AM ET): it rides only if its trap verification is done before the freeze, since core.vs is minted anyway. Otherwise it stays out, named as unverified.
  - **VERIFIED 2026-11-10 2:20 AM ET → RIDES.** The trap (trapL run 7) put D57's refused drop under `prog-h-state-swap-loop!`'s scope, reached from `prog-h-type-note!`'s `swap!`. With the loop's unpinned opening `(rt-atom-peek a)` removed from the compiled probe (d54Lnp), vanilla 5M/4w gave unheld 0 in 10 of 10 runs, against unheld=1 in runs 3, 4 and 8 of 10 on pair 756da5f9 (`d54/probe/{landed5m,nopeek5m}`).
  - The edit is `landing/speed/d56-apply.py`. In both swap loops the operand check becomes `(when (not (-atom-or-volatile? a)) (rt-atom-peek a))`, which is katom_ref's exact accept set and reads no value. The existing pins `swap_non_atom_pin_test` and `collate_a4a3dsl_test`'s `the-atom-rows-refuse-a-non-atom` keep the non-atom error.
- **D60, D56's class** (added 2026-11-10 2:55 AM ET, measured): every `rt-atom-peek` outside the writer's pin, on an atom another thread writes.
  - Memoize from 4 threads (`landing/d56/race.vs`, memo mode, 3000 per thread) was BAD in 5 of 6 runs on pair 756da5f9: one crash, an IllegalStateException, two ClassCastExceptions, and a refused hold. With `prog-h-memo-call`'s four compiled peeks patched to `kderef` (`landing/d56/memopatch.py`), 6 of 6 were clean with unheld 0.
  - **Rides:** `prog-h-memo-call` reads its cache with `(js/kr.runtime_deref cache)` and stores with Clojure's own `(swap! mem assoc args ret)`, i.e. `(prog--swap!--4 cache prog--assoc--3 args v)`; the audit showed the blind write it replaces could lose entries.
  - **Also rides:** the 48 D60 edits audit `wfogtmh59` confirmed (72 sites: FIX 48, KEEP-PINNED 15, KEEP-LOCAL 5, DECIDED 4, UNKNOWN 0) and the 4 D64 edits. They are in `landing/d56/audit/edits.json`, applied by `landing/d56/stage/d60-audit-apply.py`. All 52 match the speed core.vs exactly once, and the combined set balances (2909 forms).
  - The hot-path sites (a pin per op) are not on vanilla's, bench_stream's or bench_mmap's per-row paths, so G4/G5 measure no change from them.
  - The pin is mesh row `d56-unpinned-peek-race`: memo and note modes ×3 each, each requiring `ok= true` and unheld=0. Its files are staged at `landing/d56/stage/`.
  - The kernel-level pin inside `rt-atom-peek` is the kernel unit's (`landing/kunit/`).
- **D64, the leaked pin on the entries the 2026-11-07 fix missed** (added 2026-11-10 3:05 AM ET; found by the audit's cast-in-pin finder, verified here by execution on 756da5f9). A caught error from any of these entries leaves allocation about 120-140× slower for the rest of the run:
  - a statement `(swap! nil conj 1)`;
  - `(add-watch nil …)` and `(set-validator! {} nil)`;
  - `(aget arr nil)` and `(nth arr 1e10)`.

  **Rides:** the operand check (or index cast) before the pin in `prog-h-state-commit-loop-w!`, `prog-h-atom-meta-swap!`, `prog-h-ea-aget` and `prog-h-ea-nth`, with the audit's verified edits. The pin is five cases appended to `swap_non_atom_pin_test` (`landing/d56/stage/pin-leak-tests.vs`).
- **The REPL's vocabulary rows** (added by implement:A+B, measured): `vs.repl.eval` interprets the analyzer's output through `vs.repl.vocab`. B's route emits `vs.core/rt-text-subs2/3`, so `repl/vocab.vs` and `repl/gen-vocab.py` gain those two rows. Without them a REPL `(subs s b)` answers "Unable to resolve symbol" (measured on the current pair).
  - `vocab.vs` has no records, so no mint. G2 adds the REPL suite (`VS_TEST_DIR=vs/repl/test vs test session_test output_test`) and `hi_repl_vocab_current_test`.
- **A documentation correction** (no mint): vs/CLAUDE.md's kernel-port bullet says the hand `*.wat` mirrors are held byte-equal by `dsl-port-gate`. They are deleted (0 `.wat` in `src/vs/kernel/wasm`; the gate's header says "mirrors after retarget"). The fix is `landing/d56/stage/claudemd-ports.py`.
- **Nothing else rides.** D61 (a variadic defn read through its var), D62 and D63 were measured during the implementation (`.work/status.md` 2:50 AM ET). They go to the next corpus unit with their pins.

## 5. Left out of this build, each with its reason

| left out                                                             | reason                                                                                                                                                                                              | where it goes                                                                                    |
| -------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------ |
| E PSCR fused row `add-row!` plus D17                                 | Needs a `program_runtime.vs` re-encode carrying §5 step 5a's batch (O1.2 `absorb!` deopt, D17, O1.4/O2.5, D48, D49, D52). Its saving is a WAT-model estimate; the table path is 1.1 µs/row in situ. | Next unit: one program_runtime re-encode, measured on a probe pair first (procedure §1 step 7).  |
| F-J, K parse fixes 3-7, split F3                                     | Port re-encode. Savings are reasoned or micro-measured (≈0.9 / 0.3 / 0.11 / 0.12 / 0.03 µs/row); F3 saves 0 for vanilla once A lands.                                                               | The same step 5a re-encode.                                                                      |
| E2 `(add-row! tab y)`                                                | Superseded by D.                                                                                                                                                                                    | —                                                                                                |
| L, M split F2 and F4a                                                | Kernel sources (vec.vs, sha256.vs, eve.vs). F2 is an estimate; F4a is unknown until a probe pair. SHA digests must stay byte-identical (they are wire keys).                                        | One `KERNEL_KEYSTREAM=1` kernel-rebuild unit with D55 (hamt.vs) and the flush TOCTOU (tally.vs). |
| N F4b seal policy                                                    | Changes eve's CAS-equality rule (slot_store_root's comment, eve.vs:4211-4218).                                                                                                                      | Design unit.                                                                                     |
| O split F5, Q O2.3 windows                                           | Design work. F6 has never fired (MASTER-PLAN §3). O2.3's bar is SB1 and SB4 together (§9).                                                                                                          | O2.3.                                                                                            |
| P forwarder scope elision (jit_wasm.vs)                              | Changes emitted code for every forwarder, which re-mints what the pair emits differently (procedure §1 step 5). B covers vanilla's case.                                                            | Later.                                                                                           |
| R K1 INLINE in program_runtime                                       | Re-emits all of program_runtime (wasm/transpile.vs).                                                                                                                                                | Later.                                                                                           |
| S `-C inlining=y`                                                    | D-OPT-3 governs (vs-wasm-leg:313-334). vs-mesh's wasmtime-py has no setter (vs-mesh:187-190).                                                                                                       | —                                                                                                |
| T tier-2 deletion (D40)                                              | 0 ns/row.                                                                                                                                                                                           | Step 5a / O1.4 (D40's closing cell).                                                             |
| U O2.2's count arm (o22-apply step (e))                              | Saves 0 for vanilla, and adds a gen-kind test to every call that reaches `prog--count--1`. `count` of a chunk stays correct, because it realizes the chunk exactly as today.                        | The next core.vs unit, with an SB2 case.                                                         |
| F1's window door (macros.vs:3256); `partitionv-all` over `vec_slice` | No vanilla site (SB2).                                                                                                                                                                              | O1.3 / SB2.                                                                                      |

## 6. Expected vanilla after the build, with its basis

**500k, plain wasmtime, 1 thread** (baseline wall 7.66-7.96 s):

| phase     | baseline    | expected after                   | basis                                                                           |
| --------- | ----------- | -------------------------------- | ------------------------------------------------------------------------------- |
| split-ms  | 1,907-2,086 | **≈950-1,000**                   | A, measured: vancs 948-981 ms against vanilla's 2,049-2,086 in the same session |
| fold-ms   | 5,241-5,558 | **≈1.3-2.5 s** (≈2.7-5.0 µs/row) | two derivations, below                                                          |
| format-ms | 260-332     | **≈50-80**                       | C, measured: fold_hw 49-80                                                      |
| wall      | 7.66-7.96 s | **≈2.4-4.0 s**                   | sum of the phases (slurp 0.04-0.06 s) plus today's 0.1-0.4 s process overhead   |

The two fold derivations:

- **(i) From the h.vs measurements.** Variant C carries B and D on the seq arm and measured 3,617-3,634 ms. Subtracting C's measured −1,121…−1,433 ms gives 2.2-2.5 s.
- **(ii) From vanilla's own fold.** Vanilla measured 10,482/10,910 ns/row. Subtracting the three measured deltas (C −2.58, B −2.12…−2.82, D −2.43 µs/row) gives 2.65-3.78 µs/row, or 1.3-1.9 s.

**5M, vs-mesh, 1 worker** (baseline 80.99 s: split 20,766, fold 56,649, format 2,648):

| phase  | baseline  | expected after                     | basis                                                                                                                                                                                                      |
| ------ | --------- | ---------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| split  | 20,766 ms | **≈9.5 s**                         | A, measured 9,502 ms                                                                                                                                                                                       |
| fold   | 56,649 ms | **≈14-25 s**                       | the 500k per-row range from derivations (i) and (ii), 2.7-5.0 µs/row, × 5M. Subtracting C's measured −13.15 s at 5M and B's and D's 500k per-row deltas from 56.2-56.6 s gives 17-21 s, inside that range. |
| format | 2,648 ms  | **≈0.07 s**                        | C, measured 68 ms                                                                                                                                                                                          |
| wall   | 80.99 s   | **≈24-35 s**, about 4.8-7.0 µs/row | sum of the phases                                                                                                                                                                                          |

That is about 2.3-3.5× faster than today's 16.2-16.7 µs/row, and still about 65-125× slower than bench_mmap/bench_stream's 56-73 ns/row.

**4 workers:** no prediction. D54 is open, and the chunk reader measured about 1.7× scaling on both arms at 500k. The gate measures it.

**Assumptions the gate tests:**

- The three fold deltas add. B and D were measured one after the other on the same harness (A→B→C), so their sum is measured. C was measured on today's row.
- The per-row costs at 5M equal those at 500k. The measurer showed this holds for split.

**What remains after the build.** These per-row costs are what the next units target:

| remaining cost                           | per row                                              | next unit                        |
| ---------------------------------------- | ---------------------------------------------------- | -------------------------------- |
| split                                    | ≈1.9 µs/line (call 0.78, seal ≈0.9)                  | kernel unit L/M, design unit N/O |
| table path                               | ≈1.1 µs                                              | E                                |
| remaining substrings                     | 4.09 per row at ≈0.45-0.5 µs direct, plus their toss | F, Q                             |
| index-of ×2, `first`, `=`, parse-long ×2 | ≈0.7 µs                                              | G-J                              |
| window walk                              | ≈0.2-0.4 µs (chunk reader p6)                        | —                                |

## 7. Build steps, in order

The long build is the last step.

0. **Freeze.**
   - Freeze this list, D54's state and the D56 decision.
   - The box runs this build alone (vs/CLAUDE.md, "Heavy jobs run alone").
   - Before freezing, merge origin/main and check that `bash vs/scripts/check-procedure-current` reads CURRENT.

1. **Write.**
   - A: core.vs.
   - B: analyzer.vs.
   - C: `o22-apply.py` minus step (e), plus review #34's findings.
   - D: macros.vs.
   - Move the two drafted pins into `vs/test/vs/`.
   - Write `subs_call_route_test.vs` and `agg_stage_splice_test.vs`. Measure B's with-redefs row and D's redefinition row on the **current** pair first.

2. **Fast-path unit gates** (procedure §1 steps 2-4; no pair).
   - **THE SESSION in the dev image:**
     - Evaluate A's and C's core.vs forms and call them: the 22 split cases, and `rt-window-parts`, reduce, and `realized?` on chunks.
     - Call `vs.macros/agg-walk-form` on vanilla's forms. The FORM must show the window door and the spliced body, with no `(nth y__agg…)` read.
     - Analyze `(subs s 0 i)` in a user namespace (the head is `rt-text-subs3`) and in a lang namespace (unchanged).
   - **Static checks:** `vs/scripts/check-lowering-surface` (the new emissions are `vs.core/rt-window-parts`/1, `vs.core/rt-hof-at`/3, `vs.core/prog-h-lzpvcells`/3 (the deopt continuation, finding 3), `vs.core/rt-text-subs2`/2 and `vs.core/rt-text-subs3`/3; implement:C measured PASS at 106 live names), `check-compiler-lints`, `check-member-arity`, `check-import-dag`.

3. **Harvest** (procedure §1 step 5).
   - Mint `core.vs`, `macros.vs` and `analyzer.vs` serially with the lineage builder.
   - Copy exactly what changed.
   - `records.py check vs/records` must read `stale 0 · doubled 0`.
   - Commit the sources, records, pins and the ledger moves (§9), then push.

4. **Landing** (procedure §3).
   - `records.py linkstream`, then `byform-link`, then `byform-land`.
   - Copy the nine files and settle `.unresolved-callees`.
   - Run `vs test` on the named tests (§8, G2), then the measurements in §8.
   - No kernel-rebuild, runtime leg, port re-encode, battery, whole suite or second link.

5. **A red result.** Fix it at its producer, re-mint the changed records, relink over the same work, and rerun the named tests. Charge any rebuild for a foreseeable change as lost time (rule 22).

## 8. The gate

**G0, the old set, before the landing on the installed pair.**

- Compile `vanilla_1brc.vs`, `bench_stream.vs` and `bench_mmap.vs`, and thread-transform them with `python3 -I vs/wasm-threads/transform.py`.
- Keep these binaries with the reader harnesses already built under `speed/`: `split/van/vancs.vs`, `parse/e2e/h.vs`, `chunks/fold_{pa,hw}.vs` and `measure/measure.vs`.
- Record the pair id.

**G1, build checks (hard).**

- The drivers' own checks: link preflight, dropdel `--verify`, the VALID compile, unresolved callees, the arm check, and both seals.
- `records.py check` reads `stale 0 · doubled 0`.
- `check-procedure-current` reads CURRENT.
- `check-lowering-surface`, `check-compiler-lints`, `check-member-arity` and `check-import-dag` pass.

**G2, named tests (hard).**

- The new tests: `split_lines_contract_test`, `partition_all_window_test`, `subs_call_route_test`, `agg_stage_splice_test`.
- The existing pins:
  - strings and chars: `clojure_string_test`, `line_view_test`, `line_range_seq_test`, `bytewin_test`, `pkt_a1_values_test`, `numerics_strings_test`, `pkt_a6a_string_test`, `core_fn_arity_test`, `nth_errors_test`;
  - folds and chunks: `fold_fusion_test`, `partition_all_slice_test`, `pmap_release_test`;
  - PSCR: `pscr_run_reuse_test`, `pscr_log_growth_test`, `pscr_large_key_test`, `pscr_promote_pad_test`;
  - the lagg probes: `agg-fire.vs` must read `:all-pass`, including its execution witness, the 3,000-call region pin and the overflow row. `agg-consts.vs` must read `:all-pass`. `agg-validate.vs` may add no new red; its c9 row is the existing D19.
- D54's run.py row, if D54 rides this landing.
- Added 2026-11-10 with the riders:
  - the run.py rows `d56-unpinned-peek-race`, `d54-var-intern-race`, `l07-atom-swap-contention-converges`, `u22-lv-concurrent-nth` and `f5-mesh-pscr-flat`;
  - `swap_non_atom_pin_test` and `collate_a4a3dsl_test`, which keep the non-atom cast with no pin leaked;
  - the REPL suite (`VS_TEST_DIR=vs/repl/test` session_test output_test) and `hi_repl_vocab_current_test`.
- **D57's closure (hard):** vanilla 5M rows at 4 workers ×10 with `VS_MESH_TALLY_STATS=1`. Every run must be correct with unheld=0. The landed D54 pair showed unheld=1 in 3 of 10.

**G3, vanilla correctness (hard).**

- **Hashes.** Build the new `vanilla_1brc` at 500k and run it:
  - plain wasmtime ×3, then vs-mesh at 1 worker ×3 and at 4 workers ×3, all with chunk-lines 250000 (the SB1 recipe);
  - every run must hash `f43829e4791bc3f2`;
  - 5M on vs-mesh at 1 worker ×1 must hash `7db216cc818c52a3`;
  - 5M at 4 workers ×2 only if D54 has landed; otherwise record the result against open D54.
- **Rewrite-off equality.** Vanilla compiled with `VS_F5=0` gives exactly the same output (the rewrite-off equality, MASTER-PLAN §6).
- **Compile-time witnesses:**
  - `add-row__agg` is in vanilla's names. ~~`parse-line__aggcap`~~: capture defs never appear in `.names` (implement:D measured 0 aggcap lines even where `add-row__aggcap` is emitted). The stage cap's witness is `agg-walk-form`'s CAP output plus `agg_stage_splice_test`'s walk rows;
  - the fold closure calls `rt-text-subs3` / `rt-text-subs2`;
  - `agg-walk-form` shows the window door and no `(nth y__agg…)`.
- **Execution witness:** `vs.core/lazy-realized?` stays false through the fused fold and the reduces, and the live-block delta is under 1000 (asserted in the `<` direction only). These are `partition_all_window_test`'s rows: 40 pass / 5 fail on the installed pair, where the 5 are exactly the pre-O2.2 rows; 45 / 0 is expected on the new pair. `realized?` itself answers true (finding 1).

**G4, timings: hard bar plus expected values.**

The hard bar (MASTER-PLAN §4: a unit that names SB1 lowers fold-ms against the previous pair, and no timed case is slower than with its rewrite off):

- At 500k on plain wasmtime, run old and new vanilla in 3 interleaved pairs, waiting for an idle box with a 1-second sampler (the `measure/refrun.sh` pattern).
- In **every** pair, the new run's split-ms, fold-ms and format-ms must each be lower than the old run's.
- The new F5-on fold must be faster than the new `VS_F5=0` fold.

The expected values are reported with any gap stated first (rule 18):

| run              | split       | fold       | format       | wall                              |
| ---------------- | ----------- | ---------- | ------------ | --------------------------------- |
| 500k             | ≈0.95-1.0 s | ≈1.3-2.5 s | ≈0.05-0.08 s | —                                 |
| 5M, 1 worker, ×1 | ≈9.5 s      | ≈14-25 s   | ≈0.07 s      | ≈24-35 s, against the old 80.99 s |

Also record vs-mesh at 1 and 4 workers at 500k for SB1's row, and maxrss for old and new at 5M with 1 worker, from `resource.getrusage(RUSAGE_CHILDREN)` in a `python3 -I` wrapper (this box has no `/usr/bin/time`). C's retention change shows there.

**Attribution:**

- Regenerate `measure.vs` with `measure/gen.py` and run it on the new pair with the box idle.
- The seq-walk row should give way to the window walk at about 0.4 µs/row or less.
- The `[name t]` + nths row should be about 0.
- The two-subs row should be about 2 × the direct-row cost.
- An item that comes in under its expected delta is re-measured on the new pair with its reader's own harness: `vancs.vs` for A, `h.vs` A/B/C for B and D, `fold_hw` vs `fold_pa` for C. The report states the gap first.

**G5, hand-written benches unchanged (hard: new within old's run-to-run spread).**

Run old and new interleaved:

- `bench_stream`: vs-mesh, 1 worker, 500k, block 8388608. The old WORKER time is 29-30 ms.
- `bench_mmap`: `VS_MESH_MMAP=1`, 5M, 1 and 4 workers. MASTER-PLAN records 0.32 s and 0.10 s.
- cfast is the C reference only: 10-11 ms at 500k.

**Not in the gate** (procedure §3): the battery, the whole suite, a second link, a universe mint.

## 9. Ledger moves that go in the same commit (rules 13, 14, 18)

- **MASTER-PLAN §2, SB1 row:** the new pair's 1- and 4-worker wall and fold at 500k, and the 5M row.
- **MASTER-PLAN §4:**
  - O2.2: DONE, with its measurement, and the count arm named as left out.
  - O6.2: the F5-site case is delivered; the general return shapes stay with O3.2 and O6.1.
  - Record A and B as SB1/SB8 work of this unit, since neither has an O-number.
- **MASTER-PLAN §5:** record that step 6 began with O2.2 and the O6.2 F5-site case, and that step 5a's re-encode now also carries E, F-J and K.
- **`STATUS-CLOJURE-RUNTIME.md`:** one entry for the landing, with G3 and G4's numbers.

## 10. Receipts (all under `/tmp/claude-0/-home-user/0194aa4f-6eb4-5759-8933-3c73db4afd78/scratchpad/landing/speed/`)

- `split/`:
  - `van/van500k.log`, `van/mesh5m.log`, `van/vancs.vs`;
  - `p3/p3-5m.log`;
  - `p4/p4.vs` (22 cases);
  - `p2/p2.tree.txt` (the split profile).
- `parse/`:
  - `e2e/h.vs`, `e2e/h-{A,B,C,V}-*.out` (re-hashed here: all `f43829e4791bc3f2`);
  - `p4x.500k.out`, `p6x.500k.out`;
  - `e2e/vanilla_r.vs` (rows written in source lose F5).
- `chunks/`:
  - `fold_hw.vs`, `fold_pa.vs`, `fold_sv.vs`;
  - `runfold-w500k.log`, `runfold-500k.log`, `runmesh-m5-1w.log`, `runmesh-w500k.log`;
  - `o22-sketch.vs`.
- `pscr/`: `pb.dis`, `b3/`, `b4/`, `model/` (the WAT model for item E).
- `measure/`:
  - `final-v3.txt` (the decomposition table), `refrun.log` (the 1:15 AM ET references), `measure.vs`, `gen.py`;
  - `prof/` (the in-situ profile).
- `o22-apply.py` and `o22-dry/` (the drafted C); `pins/` (the drafted pins for A and C).
