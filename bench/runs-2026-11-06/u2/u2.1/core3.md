# c-speed U2.1 — lane CORE-3 (the rest of NR, and SP's fn stage in comp)

Written by the integrator at 2026-11-07 00:14 ET from the lane's work files (`core3/`), after the lane's agent stopped
mid-task at its model's usage limit (2026-11-06, late). Its core.vs edits were banked in 36c107f83; its last hunk and its
test extensions in the commit that adds this file. Built and tested as part of the U2.1 pair (`pair/`), not before.

## 1. Done (core.vs)

| row                      | what                                                                                                                                                                                                                                                                          | where                                                                         |
| ------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------- |
| NR range by arithmetic   | a finite Long range is a GENERATOR carrier (`lazy-seq-gen` kind 1, its start / end / step in raw slots 4-7); `reduce` runs `prog-h-reduce-range` — the numbers by arithmetic, the builder never made; the seq, class (`clojure.lang.LongRange`) and chunking stay the thunk's | `lazy-seq-gen`, `prog-h-gen-kind`, `prog-h-reduce-gen`, `prog-h-reduce-range` |
| NR generators as unfolds | `(range)` (count from a start), `iterate` (f from the seed, run once per element taken, the seq's own cache untouched), `cycle` over a delayed coll (realised once), `repeat` (one cell)                                                                                      | `prog-h-reduce-count`, `-iterate`, `-cycle`, `prog-h-cycle-next`              |
| NR lazy cells            | a CHUNK cell is read straight off its cells; a plain cell keeps `first` / `next` — read straight off it MEASURED 7 % slower in THE SESSION (9.42 / 9.50 s against 8.83 / 8.80 s over 10^5 realised cells)                                                                     | `prog--reduce--3`'s lazy loop (the hunk banked with this file)                |
| SP fn stage              | `comp` of a descriptor and a fn transducer is ONE descriptor whose fn stage (kind 19) splits the run — `(xf rf)` applied once to the reducing fn of the stages after it, as Clojure's `comp`; completion runs once per fn stage                                               | `prog-h-hof-xfprep [sg j0 n]`, `prog-h-xf-fnstage-before`, `prog-h-xf-segfn`  |

THE SESSION receipts (`core3/*.out`, rows under `vs/.work/core3/`): a user transducer inside `comp` over 10^4 —
`T-USER-XF-1E4` 1.93 s / 55.4 MB against the descriptor-only `T-XF-1E4` 2.21 s / 65.3 MB (t1); the ring A/B
(`AB-RING-OLD` 0.917 s, `AB-RING-NEW` 0.990 s, same bytes ±256) — the new ring arm is not taken (ab).

Tests: `native_reduce_test.vs` (`a-range-reduces-by-arithmetic`, `generators-reduce-as-unfolds`,
`generators-keep-their-seq-and-class`), `step_protocol_test.vs` (`a-user-transducer-is-a-stage-inside-comp`,
`completion-through-a-fn-stage`, `cat-is-mapcat-identity`). Their verdicts are the pair's (`pair/tests/`).

## 2. Not built in U2.1 — named gaps

Three NR rows need new `program_runtime.vs` exports; the lane edits core.vs only and wrote them as rows for the port's
owner (`core3/port-rows.txt`, 7 `wasm/defn`s and the core.vs text that calls them). Applying them means a second
re-encode of program_runtime (its last: 157 s reference + 444 s census, `build/renc.log`) and rows nobody has run. Under
the trimmed scope (essentials first: the 1BRC path), they are NOT in this pair:

| row                                               | today                                                                                       | rows drafted                                                        |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------- | ------------------------------------------------------------------- |
| string by characters                              | `reduce` over a string walks `(seq s)` — correct, element for element, not by a byte cursor | `rt_str_leaf`, `rt_str_char_b`, `rt_str_cw_b` + `prog-h-reduce-str` |
| list by nodes                                     | `reduce` over a kernel list copies through `$lix`                                           | `port-rows.txt` §2                                                  |
| `re-seq` as a cursor over `re_run` (decision (n)) | the eager `rt_re_seq` builder                                                               | `port-rows.txt` §3                                                  |

None is on the 1BRC fold's path (lines → `parse-line` → a map). They go with the next unit that re-encodes
program_runtime.
