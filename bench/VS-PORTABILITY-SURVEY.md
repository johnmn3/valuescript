# bench/.vs portability survey — compile-only, no fixes

**Question:** do the 22 April-era `.vs` benchmarks compile under the current artifact, and if not, why?
**Answer:** 9 compile and link (GREEN). 13 do not (all OTHER). **0 RENAME, 0 REMOVED.** No compile failure
is caused by the rename wave or by the no-fingerprints removals.

|          |                                                                                                                                                                                                                |
| -------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Base     | `438fb16d9c4d2f41cdd081e12cf8dc45904a89a5` (tip of `land38-w2-integration`, "Collate no-fingerprints")                                                                                                         |
| Step 0   | `git rev-parse 903bddb8c^{commit}` → `903bddb8c1304b1db17c2d2f33425f9b7cb24d49` after `git fetch --shallow-since=2026-09-20 origin` (an ancestor of the base)                                                  |
| Artifact | `vs/src/vs/kernel/wasm/valuescript.wasm` as committed on the base, sha256 `2188b86bfa099508c6abd95085641796b66caf70bc7acf7ff5029e98479f5f2a` (not rebuilt)                                                     |
| Runtime  | wasmtime 45.0.1, Node v24.21.0, 4 CPUs, 15 GiB                                                                                                                                                                 |
| Command  | `timeout 600 vs/scripts/vs-wasm-leg compile <scratch copy>`, run from the worktree root, `TMPDIR` under `$HOME/workspace`, one attempt per file, files run one at a time                                       |
| Run      | 2026-10-03, 5:04:19 PM to 5:04:36 PM ET (17 s for all 22)                                                                                                                                                      |
| Scratch  | `vs/bench/` copied whole to `$HOME/workspace/survey/scratch/vs/bench/` (siblings kept). Every `.wasm`/`.names` was written there, and the worktree stayed clean (`git status --short` was empty after the run) |

**Path note.** The dispatch names `bench/<file>`. On the base, all 22 files live at `vs/bench/<file>` (the `/vs`
split moved the language tree). It is the same set of 22 files, with no other differences. This report sits beside them.

**Rename map note.** `docs/rename-wave/rename-proposals.md` is not in the base tree. It was deleted by
`54ab4ffd5` ("Tree cleanup…"), an ancestor of the base. Its last version (`54ab4ffd5^`) was read from history.
The in-tree work maps `docs/land38-rename-r3-mapping.md` / `docs/land38-rename-r4-mapping.md` were checked too.

**How each file was graded.** GREEN = rc 0 and `<stem>.wasm` written. In direct `compile` mode the launcher
hands off to wasmtime with no output check, so the runner checked for the file on disk itself. RENAME / REMOVED need an
`X <stage> 0 <pages> <name>` row (rc 75). OTHER is everything else. **No file printed an `X` row**, so
RENAME and REMOVED are empty by the dispatch's own rule. The static check below says the same thing.

## Results

| file (under `vs/bench/`)       |  rc |  wall | verdict                  | evidence                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| ------------------------------ | --: | ----: | ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `1brc/auto_1brc.vs`            |  77 | 5.0 s | OTHER: emit gap          | `V 0 0 1713 vs.jit-wasm/emit-gap` · `L 0 1 0 0`. Read receipt `1`: the whole program is one `(auto-ns …)` form (line 11 to EOF). `auto-ns` is in neither `valuescript.names` nor `valuescript.symtab`                                                                                                                                                                                                                                                                                                                                 |
| `1brc/bench_parallel.vs`       |  77 | 0.6 s | OTHER: emit gap          | `V 9 0 1713 vs.jit-wasm/emit-gap` · `L 0 1 0 0`. Forms 0–8 emitted. Form 9 = `(defn process-chunk [buf start end]` (line 14), the hot loop                                                                                                                                                                                                                                                                                                                                                                                            |
| `1brc/bench_parallel_slab.vs`  |  77 | 0.6 s | OTHER: emit gap          | `V 3 0 1713 vs.jit-wasm/emit-gap` · `L 0 1 0 0`. Form 3 = `process-chunk` (line 14): `(typed-array Slot TABLE-SIZE)`, `(js/Array. TABLE-SIZE)`                                                                                                                                                                                                                                                                                                                                                                                        |
| `1brc/bench_parallel_v1.vs`    |  77 | 0.6 s | OTHER: emit gap          | `V 9 0 1713 vs.jit-wasm/emit-gap` · `L 0 1 0 0`. Form 9 = `process-chunk` (line 14): `(v/int-array TABLE-SIZE)`                                                                                                                                                                                                                                                                                                                                                                                                                       |
| `1brc/bench_parallel_v2.vs`    |  77 | 0.6 s | OTHER: emit gap          | `V 3 0 1713 vs.jit-wasm/emit-gap` · `L 0 1 0 0`. Form 3 = `process-chunk` (line 14): `(typed-array Slot TABLE-SIZE)`                                                                                                                                                                                                                                                                                                                                                                                                                  |
| `1brc/bench_xduce.vs`          |   0 | 0.7 s | GREEN                    | `bench_xduce.wasm` 268,565 B · `L 268565 51 4 70`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| `1brc/idiomatic_1brc.vs`       | 134 | 0.6 s | OTHER: reader wall `#js` | trap in stage 1 (no receipt printed). Source `#js [name temp]` (line 64). Trace below (T1)                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| `1brc/idiomatic_1brc_fold.vs`  | 134 | 0.4 s | OTHER: reader wall `#js` | trap in stage 1 (no receipt printed). Source `#js [name temp]` (line 17). Trace T1                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| `1brc/solution.vs`             |  77 | 0.5 s | OTHER: emit gap          | `V 6 0 1649 vs.jit-wasm/emit-gap` · `L 0 1 0 0`. Form 6 = `(defn probe [idx hash namelen temp lstart p buf]` (line 15): `typed-array-nth`, `(set! (.-hash slot) hash)`                                                                                                                                                                                                                                                                                                                                                                |
| `1brc/solution_parallel.vs`    | 134 | 0.4 s | OTHER: malformed source  | trap in stage 1 (no receipt printed). `(defn process-chunk …` opened at line 20 never closes: depth is still 1 at line 81 and at EOF (line 129). Trace below (T2)                                                                                                                                                                                                                                                                                                                                                                     |
| `1brc/solution_slab.vs`        |  77 | 0.6 s | OTHER: emit gap          | `V 3 0 1713 vs.jit-wasm/emit-gap` · `L 0 1 0 0`. Form 3 = `process-chunk` (line 13): `typed-array`, `(js/Map.)`                                                                                                                                                                                                                                                                                                                                                                                                                       |
| `1brc/test_future.vs`          |  77 | 0.5 s | OTHER: emit gap          | `V 5 0 1649 vs.jit-wasm/emit-gap` · `L 0 1 0 0`. Form 5 = `(let [x 100] (def f2 (thread-future (fn [] (+ x 1)))))` (line 10). Form 1 `(def f1 (thread-future (fn [] 42)))` emitted                                                                                                                                                                                                                                                                                                                                                    |
| `1brc/test_parallel_2w.vs`     |  77 | 0.6 s | OTHER: emit gap          | `V 9 0 1713 vs.jit-wasm/emit-gap` · `L 0 1 0 0`. Form 9 = `process-chunk` (line 12)                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| `1brc/test_parallel_simple.vs` |   0 | 0.5 s | GREEN                    | `test_parallel_simple.wasm` 218,288 B · `L 218288 21 4 17`                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| `1brc/xduce_par.vs`            | 134 | 0.4 s | OTHER: reader wall `#js` | trap in stage 1 (no receipt printed). Source `(.set merged name #js [mn sm mx cnt])` (line 82). Trace T1                                                                                                                                                                                                                                                                                                                                                                                                                              |
| `1brc/xduce_st.vs`             |   0 | 0.6 s | GREEN                    | `xduce_st.wasm` 231,375 B · `L 231375 35 4 46`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        |
| `plb2/auto_bench.vs`           |   0 | 0.7 s | GREEN                    | `auto_bench.wasm` 262,675 B · `L 262675 61 4 36`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| `plb2/bedcov.vs`               |   0 | 0.7 s | GREEN                    | `bedcov.wasm` 233,504 B · `L 233504 26 4 31`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| `plb2/matmul.vs`               |   0 | 0.5 s | GREEN                    | `matmul.wasm` 225,996 B · `L 225996 14 4 13`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| `plb2/nqueen.vs`               |   0 | 0.6 s | GREEN                    | `nqueen.wasm` 226,411 B · `L 226411 12 4 12`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| `plb2/sudoku.vs`               |   0 | 0.8 s | GREEN                    | `sudoku.wasm` 243,229 B · `L 243229 20 4 53`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| `router_bench.vs`              |   0 | 0.6 s | GREEN                    | `router_bench.wasm` 230,655 B · `L 230655 39 4 69`. **Correction (2026-10-03):** an earlier version of this row said the `vs.http.router` require was compiled in front. That is wrong. The namespace lives in the parent's `src/vs/stdlib/http/router.vs`, not under `vs/src/`, and `vs-wasm-leg`'s `lib_chain` skips a missing source silently (`[ -f "$p" ] \|\| continue`). The linked program's `.names` holds only `bench.router/*` functions, and `router/router` trips at run time (`RUN-TRIP form 13 vs.http.router/router`) |

How the gapped forms were located: each `V <k>` index was matched to a source line by a static scan that
uses `vs-wasm-leg`'s own `form_starts` rules. The scan's form count equals the artifact's read receipt
(stdout line 1) in all 9 gapped files (for example 24 = 24 and 17 = 17). The receipt names the form but not
the construct inside it that gapped (`vs.jit-wasm/emit-gap` is the generic thrower). Finding the construct
would mean compiling pieces of the file, which this survey did not do.

The first file's 5.0 s vs 0.4–0.8 s for the rest is a first-run cost. Its cause was not measured.

### T1: the `#js` reader wall (3 files, identical trace)

The first 5 stderr lines, then the trap line:

```
Error: failed to run main module `<checkout>/vs/src/vs/kernel/wasm/valuescript.wasm`

Caused by:
    0: failed to invoke command default
    1: error while executing at wasm backtrace:
    2: wasm trap: wasm `unreachable` instruction executed
```

Frames mapped through the committed `valuescript.names`, from the top of the stack down: `program/vat` (3575) ← `vs.reader/vs-read-tagged` (6787)
← `vs.reader/vs-read-dispatch` (6784) ← `vs.reader/vs-read-form` (6780) ← `vs.reader/vs-read-until` (18) ←
`vs.reader/vs-read-list` (6781) ← … ← `vs.reader/read-string-all` (6778) ← `_start`. The wall is
deliberate. From `vs/src/vs/kernel/wasm/program-runtime.wat:2213`:

```
;; "inst" / "js" — NEEDS-NEW-BLOCK walls (loud; see the header)
...
(if (call $tag_is (local.get $tag) (i32.const 2) (i64.const 0x736a))
  (then unreachable))
```

These three files are the only benchmarks that contain `#js`, and all three trap.

### T2: unbalanced source (1 file)

The first 5 stderr lines match T1, with the same `unreachable` trap line. Mapped frames: `leg:utility.call-by-name-2` (4768) ←
`vs.reader/vs-read-until` (18) ← `vs.reader/vs-read-list` (6781) ← `vs.reader/vs-read-form` (6780) ←
`vs.reader/vs-read-all` (6779) ← `vs.reader/read-string-all` (6778) ← `_start`. `vs-read-until`'s only
2-argument call that fires on end-of-file is `(eof-error! reader closer)` (`reader.vs:172`), and the artifact
carries that name only as a stub: `valuescript.names` row `4926 TRIP!vs.reader/eof-error!`. A delimiter-depth scan
(strings, `;` comments and `\` escapes handled) puts `solution_parallel.vs` at depth 1 from line 81 (`out)))`,
the end of `process-chunk`) to EOF. All 21 other files end at depth 0. The `defn` is one `)` short, so the
rest of the file is read as its body. This is a defect in the benchmark itself and not a portability issue. It also shows a
diagnostics gap: a plain "EOF inside a list" reader error comes out as a bare wasm `unreachable` with no
file or line. That gap was not fixed (this task is survey-only).

## Summary

| bucket                                     | count | files                                                                                                 |
| ------------------------------------------ | ----: | ----------------------------------------------------------------------------------------------------- |
| GREEN                                      |     9 | bench_xduce, test_parallel_simple, xduce_st, auto_bench, bedcov, matmul, nqueen, sudoku, router_bench |
| RENAME                                     |     0 | —                                                                                                     |
| REMOVED                                    |     0 | —                                                                                                     |
| OTHER                                      |    13 | emit gap rc 77: 9 · `#js` reader wall rc 134: 3 · malformed source rc 134: 1                          |
| (contract violation: rc 0 with no `.wasm`) |     0 | —                                                                                                     |
| (timeout)                                  |     0 | —                                                                                                     |

## What porting looks like

**Which bucket dominates: OTHER (13/22). Within it, most failures are the emitter on the 1brc hot loop.** 7 of the 9 gaps
are the main-loop `defn` (`process-chunk` ×6, `probe` ×1). In each of those files the forms before it emitted, so the
gap is in the loop body and not in the program's setup. These loops are written in the April
JS-host style. Example (`solution_slab.vs:13`):

```
(defn process-chunk [buf start end]
  (let [table (typed-array Slot TABLE-SIZE)
        ...
        names (js/Map.)]
```

The other two gaps have different shapes. `auto_1brc.vs` is one `(auto-ns …)` form, and `auto-ns` is in neither of the
artifact's name tables. `test_future.vs` gaps on a `def` nested in a `let` (`(let [x 100] (def f2 …))`), while
the top-level `(def f1 (thread-future (fn [] 42)))` emitted, and `test_parallel_simple.vs` (GREEN) emits a
`thread-future` closure that captures `let` locals. _Inference, not verified:_ the construct that gaps is the non-top-level
`def`, not the future or the capture.

**The RENAME bucket is empty, so there is nothing in it to judge as mechanical or not, and the reason matters.** The rename
wave renamed the compiler's internals, not the language the benchmarks are written in. A typical proposals row:

```
| `kk` | `kernel` | kernel.wasm's exports: allocator, collections, atoms |
```

R4's families are the same kind (`__vs-` drop, `w/`→`wasm/`, `knc`, `wb`). A scan of all 22 files for every
old-surface token in the proposals doc and in R4 (`__vs`, `kk/`, `f1/`, `vs1`, `w/`, `kc_`, `kv_`, `z3*/`, `kr/`,
`bk/`, `leg:`, `knc`, `wb-`, `u6`, `z3m`) finds **zero hits**. The only code-level qualified names in the
benchmarks are `v/int-array`, `r/fold` and `router/router`. None of them is a compiler namespace, so the
no-fingerprints removals (270 dead compiler functions) cannot be what these files hit, and they aren't. Renaming will
not be the porting cost for this set.

**The porting cost is semantic.** It shows up in three places:

1. **Emitter coverage of the April idioms** (typed arrays of deftype slots, `set!` on fields, `.toString`
   on a byte buffer, `js/Map.`). Each one is either a bench rewrite or an emitter arm. Which one can only be known
   per construct, and this survey did not isolate constructs.
2. **`#js` literals are a reader wall by design.** `#js [name temp]` has to change representation (for example to a
   vector). That changes the data, so it is not a name swap.
3. **Host-era APIs are invisible at compile time, so GREEN means "compiles and links", not "runs".**
   `test_parallel_simple.vs` linked GREEN while calling `(file-bytes file)` (line 3), and `file-bytes` is in
   neither `valuescript.names` nor `valuescript.symtab`. Unknown call-position names are bound by name through the
   call-by-name legs: every GREEN output carries the same 1,908 `TRIP!` rows it inherits from the template, and no
   new stub is added per program. So an unresolved name only shows up when the program runs. All 9 GREEN files call
   JS interop or host-era names (for example `js/parseInt` in matmul/nqueen/sudoku/bedcov, `js/Date.now` in
   auto_bench/xduce_st/router_bench, `file-bytes`/`thread-future` in bench_xduce/test_parallel_simple). Whether
   those resolve on the hostless artifact is **not known until a run pass**, which is out of scope here. Expect
   some of the 9 GREEN files to fail at run time. **Follow-up (2026-10-03, measured):** all 9 fail at run
   time on both execution paths.

Provenance: rc, wall time, receipts, `V`/`L` rows, trap traces and the GREEN `.wasm` files were all verified
here, from this run. Mapping trace indices to names, locating forms and checking delimiter depth are static reads of
committed files, also verified here. The two items marked _inference_ are not verified.

## Reproduce

```
export PATH=/opt/node24/bin:$PATH TMPDIR=$HOME/workspace/survey/tmp
cp -a vs/bench $HOME/workspace/survey/scratch/vs/bench
timeout 600 vs/scripts/vs-wasm-leg compile $HOME/workspace/survey/scratch/vs/bench/<file>.vs
```
