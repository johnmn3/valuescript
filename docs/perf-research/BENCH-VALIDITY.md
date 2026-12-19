# Does the scoreboard measure what it claims? — perf research Q3

Bench seat, 2026-12-02. Owner of RESEARCH-PLAN.md §1 Q3. Every number names its tree, engine, box, command and
process count; "unknown until measured" where nothing was measured.

**The result in one table** (§4, §6: fresh clone, fresh cache, 3 processes a side, answers 31/31 on both engines):

| tree | rows | native (warm; the product path) | wasmtime leg |
|---|---|---|---|
| f9f7478b2d (RESEARCH-PLAN §0.1) | the tool before this work: 30 rows, crashed on its table | not scored | ×17.7 |
| main 82d7f54737 | as first written | ×8.1 | ×15.7 |
| main 82d7f54737 | four rows fixed (§3) | ×22.3 | ×28.2 |
| **main after the views (9f7d6d56725)** | **six rows fixed (§3, §5)** | **×17.2** | **×22.0** |

The ×8.1 was three rows that did no work. **×17.2 native and ×22.0 on the leg are the numbers to plan against.**
Six of the 31 rows had stopped measuring what they name — five because VS folded the work away (kw-lookup,
alloc-vec2, alloc-map2, record-field, record-new; on the two allocation rows the JVM's escape analysis had erased it
too), one because the JVM did (kw-eq) — and are rewritten so the work is required on both sides. Five of the six
fixes make VS look worse.

Box for everything below unless said: session `vm`, Intel Xeon @ 2.10 GHz, 4 cores, 15 GB; wasmtime 45.0.1; openjdk
21.0.13.1; Clojure CLI 1.12.7 (the plan's 1.12.0 was not installed on this box); native engine = the pinned
linux-x86_64 prebuilt (`pin.unpacked` 129d671317a4). Tree: main `82d7f547373586d0a8dc479b41d70905c0c4cd70`, fresh
depth-1 clones, fresh `XDG_CACHE_HOME` per experiment.

## 1. The scoreboard tool (`test/perf/scoreboard/scoreboard.vs`)

| defect | before | after |
|---|---|---|
| crash on a ratio < 0.1 | `(format "%.1f" x)` throws ClassCastException `not a character` for 0.099, 0.0123, 0.0588…, 0.0601…, 0.09999 — **measured on both engines** at 82d7f54737 (`bin/vs run` of a 12-value probe); fine for 0.5, 0.05, 0.03, 0.001, 0, 1e-4, 123.456. The table died on its last row; no geomean line. Cause (Perf-C 12-01, `perfc/view-type`): core.vs `prog-h-fmt-round`. Core's defect, not fixed here (no product code this phase). | the tool formats by integer arithmetic (`fixed`, `f1`: one decimal ≥ 1, three below); `--self-test` checks it on those values: **17/17 pass** |
| one engine only | `VS_ENGINE=wasmtime` forced | `--engine native\|wasmtime\|both` (default both), one set of JVM processes, one GEOMEAN line per engine |
| native side could inherit the shell's engine | — | native unsets `VS_ENGINE`, both unset `VS_WORKERS` (proc-run `:env` nil); `VS_MAX_THREADS=1` on both |
| the native engine's tier was undefined | a fresh cache ran the interpreter (§2) | one untimed **prime** per engine (n = 1000; native under `VS_RUN_ENGINE=native`, which builds the program's object first); the header says so |
| the JVM resolved the tree's `deps.edn` | `clojure` ran with cwd = the tree root, whose deps.edn names private git deps (cohost) | the JVM runs from an empty `mktemp -d` with `deps.edn {}` (as `docs/wave8-perf/RUNBOOK.md` prescribes) |
| a 0.0 ns VS row | `log 0` → the geomean collapses to 0 | the row is printed `0 ns`, counted `unrated` on its engine's geomean line, left out of that geomean |
| the measured tree shared the tool's cache | — | `--cache <dir>`: the VS processes' `XDG_CACHE_HOME` |

## 2. The native engine's tier — a correction to RESEARCH-PLAN.md §0.2

`vs run` on the native engine takes the INTERPRETER tier unless the program's native object is already built
(`src/vs/main/build.vs` `run-engine` / `program-argv`: `vs-interp --promote 1000 --wasm …`; a function is promoted
past 1,000 calls + back-edges by a background build, for its NEXT call — no on-stack replacement). A row's timed loop
is one call, so on a fresh cache the cheap rows are measured interpreted.

**E1** — `bin/vs run test/perf/scoreboard/prim_rows.clj 100000`, `VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1`, one fresh
`XDG_CACHE_HOME`, four sequential processes (p4 with `VS_RUN_ENGINE=native`), 2026-12-02 ~12:00–12:10 PM ET, load
3.00 → 1.07. Receipts: `bench/perfc/runs-2026-12-02/e1/p1..p4.txt`. ns an operation, each process's median of 5:

| row | p1 (fresh cache) | p2 | p3 | p4 (forced native) |
|---|---|---|---|---|
| long-add | 29.92 | 0.374 | 0.373 | 0.373 |
| double-add | 25.67 | 0.620 | 0.621 | 0.617 |
| defn-call-long | 71.21 | 0.468 | 0.466 | 0.493 |
| defn-call-double | 66.20 | 1.875 | 1.827 | 1.832 |
| closure-call | 42.72 | 0.708 | 0.543 | 0.611 |
| hof-call | 42.65 | 0.423 | 0.414 | 0.416 |
| protocol-mono | 46,635 | 1,382 | 1,404 | 1,444 |
| atom-swap | 5,083 | 5,090 | 5,175 | 5,185 |
| list-walk | 5,902 | 5,769 | 5,742 | 6,453 |
| multimethod-call | 15,042 | 15,563 | 16,164 | 16,657 |

- p2 = p3 = p4: once the object is built, the default path IS native from the start.
- RESEARCH-PLAN §0.2's native column (fresh clone, one process: long-add 27.2, defn-call-long 25.6, double-add 22.9,
  protocol-mono 34,807) matches p1 — **the interpreter tier**. Compiled native is 0.37 / 0.47 / 0.62 / 1,382 ns, i.e.
  4×, 5×, 1.8× and 1.1× FASTER than the wasmtime leg's 1.6 / 2.4 / 1.1 / 1,504, not 10–23× slower. Direction of the
  error: the plan's §0.2 finding 2 overstated native's gap; Q2 should start from the warm numbers. (The interpreter
  tier's own cost on a program's first run is a real user-facing cost — a separate question, not the scoreboard's.)
- Rows whose time is in the runtime (atom-swap, list-walk, multimethod-call, record-new…) cost the same in p1 and p2:
  the kernel and core are prebuilt native modules on both tiers; only the program's own code changes tier.

## 3. The rows

### 3.1 kw-lookup, alloc-vec2, alloc-map2 measured no work — on EITHER side. FIXED.

As first written, all three read the bare loop on VS and on the JVM:

- **VS, both engines:** the baseline's native 0.006–0.007 ns (×0.001–0.002) and the leg's 0.918–0.935 ns, which is
  the leg's bare counting loop (long-add 0.925). VS's compiler drops the work: the literal's `count`, and `(:b m)` of a
  literal map, are constants. On native the C compiler then closes `acc += c` to a formula, so no loop runs at all.
- **JVM:** escape analysis erases the allocations. alloc-vec2 0.81 ns, but 23.0 ns with `-XX:-DoEscapeAnalysis`;
  alloc-map2 0.94 against 17.6.

Probe `bench/perfc/v1_rows.clj`: each row as written, a CONSUMED version (the value depends on i and the running
answer, and is read back) and an ESCAPING version (the value is carried to the next iteration and read). Main
82d7f54737, the baseline's clone and cache (warm, primed), one process each, 12:29–12:31 PM ET, load 0.8–1.7. Receipts:
`bench/perfc/runs-2026-12-02/v1/`. ns an operation, median of 5:

| row | VS native | VS leg | JVM n=1e6 | JVM, EA off | native ÷ JVM |
|---|---|---|---|---|---|
| kw-lookup (as written: literal map) | 0.007 | 0.92 | 8.4 | 14.9 | ×0.001 |
| **kw-lookup, map an argument built at run time** | **751** | **873** | **12.1** | 13.9 | **×62** |
| alloc-vec2 (as written: `(count [i i])`) | 0.006 | 0.92 | 0.81 | 23.0 | ×0.007 |
| alloc-vec2, consumed | 2,782 | 2,694 | 3.6 | 21.3 | ×773 (JVM still scalar-replaces) |
| **alloc-vec2, escaping** | **2,107** | **2,471** | **16.1** | 13.8 | **×131** |
| alloc-map2 (as written) | 0.006 | 0.93 | 0.94 | 17.6 | ×0.006 |
| alloc-map2, consumed | 8,724 | 9,362 | 18.1 | 21.1 | ×482 |
| **alloc-map2, escaping** | **8,188** | **9,115** | **12.2** | 19.8 | **×671** |

**Fix (prim_rows.clj, row names kept):**
- kw-lookup takes the map as an argument, built at run time in `-main`: `(zipmap [:a :b :c] (map inc (range 3)))`.
- alloc-vec2 and alloc-map2 are the escaping versions. Only these make both sides build the value: JVM with and
  without escape analysis is 16.1 / 13.8 and 12.2 / 19.8 ns.

Same work on both sides, and it makes VS look WORSE: the three rows go from ×0.001–0.007 to ×62–×671 on native.
Answers: VS native and the VS leg printed the same answer for all nine v1 rows. The JVM ran only at n = 1e6, so its
answers are not comparable here; the fixed rows' answers are checked by the scoreboard's own JVM process at VS's n,
in the next run.

What VS's own compiler does to the literal forms is a real optimization. But a row that measures it measures the
optimizer on a constant, not a lookup or an allocation. On native the bare `+ 2` loop also reaches ~0 ns.

### 3.2 kw-eq was unfair the OTHER way — the JVM folded it. FIXED.

JVM kw-eq 0.163 ns was its bare loop: C2 folds `(= k :a)` where `k` is the constant `:a`. With escape analysis off it
read 3.38 ns (`runs-2026-12-02/v1/jvm-prim.txt`). VS did the compare, 21.5 ns native: `=` of a keyword literal lowers
to `identical?` (analyzer.vs kw-eq-form), still a call. The baseline's ×132 compared a call to nothing.

Gate (`bench/perfc/q6_gates.clj`, `runs-2026-12-02/q6-gates/`; one process an engine), ns an operation:

| | VS native | VS leg | JVM | JVM, EA off | native ÷ JVM |
|---|---|---|---|---|---|
| kw-eq as written (`k` a let constant) | 21.1 | 26.7 | 0.27 | 3.43 | ×78 |
| `(identical? k :a)`, `k` a let constant | 20.6 | 26.0 | 0.27 | 3.04 | ×76 |
| **`(= k :a)`, `k` an argument made at run time** | **24.7** | **26.2** | **1.14** | 3.19 | **×22** |

**Fix (prim_rows.clj, the row name kept):** kw-eq takes the keyword as an argument, made in `-main` by
`(keyword (str "a"))`. Both sides now compare. This one makes VS look better (×132 → ×19–22), because the old row
charged VS for work the JVM had deleted; the three fixes of §3.1 make it look worse by far more.

### 3.2a kw-eq again: JDK 26 deletes the loop. REWRITTEN 2026-12-18.

On an Apple M5 with JDK 26.0.1 the board read `kw-eq 0.590 ns ×7023.8, JVM 0.000 [0.000–0.000]`. The §3.2 row passes
the keyword as an argument, but it is still the same keyword on every iteration, so the compare does not depend on the
loop: JDK 26's C2 moves it out and then removes the loop. Measured on one box (a 4-core Xeon VM, 2026-12-18), the row
as §3.2 left it, n = 1,000,000, ns an iteration:

| JDK | kw-eq as §3.2 left it |
|---|---|
| 21.0.13 | 0.29–1.2 |
| 26.0.2 (Temurin) | 0.0003 |

So ×7023.8 compared VS's loop with no loop. One row at ×7023.8 among 31 moves the geomean by 7023.8^(1/31) = ×1.33:
the same board without it reads ×0.49 where it printed ×0.648.

**Fix (prim_rows.clj, the row name kept):** the keyword compared is carried by the loop and alternates between two
keywords made at run time, `(keyword (str "a"))` and `(keyword (str "b"))`, so the compare is needed on every
iteration on both sides — a hit and a miss in turn. One test an iteration; the answer is the number of hits.

```clojure
(defn ^:balanced kw-eq [n ka kb]
  (loop [i 0 k ka acc 0] (if (< i n) (if (= k :a) (recur (inc i) kb (inc acc)) (recur (inc i) ka acc)) acc)))
```

The JVM runs it in 1.9 ns an iteration on 26.0.2 and 2.5–5 ns on 21.0.13 (the second under a build's load).

This row makes VS look worse, and that part is real. A keyword test that hits is the same word and costs VS under a
nanosecond; a test that MISSES took the whole generic compare — `identical?` as a call, `eq_raw` down to the keyword
arm's byte-by-byte text compare, a boxed boolean decoded: 139 ns a miss on pair 84d843e7bb4b9a9b (a loop of 100,000
tests that all miss; the JVM 2.3–2.5 ns). The row as §3.2 left it never missed, so the board never showed it. The
new row on that pair, same box: VS 112 ns an iteration (the old row 1.0 ns), the JVM 1.9 ns.

**Both causes fixed in the emitter (2026-12-19, same box, n as the board's, ns an iteration; the JVM column is
26.0.2).** Two things made the row slow, and neither was the compare itself:

| | shipped 84d843e7bb4b9a9b | pair c2c35328f4eaa665 | pair 66da11c1468db919 | JVM |
|---|---|---|---|---|
| the row (a hit and a miss in turn) | 113–117 | 43.9 | 1.9–2.1 | 1.9 |
| a loop of tests that all miss | 131–137 | 3.1 | 3.4–3.5 | 2.3–2.5 |
| the row as §3.2 left it (all hits) | 0.97–0.99 | 0.33 | 0.30–0.34 | deleted |

- **The miss** (pair c2c35328f4eaa665, source 2235140137): `(identical? k :a)` against a keyword LITERAL is answered
  inline — the same word is a hit; another keyword whose byte count or first bytes differ from the literal's is a miss,
  with no call (any other case is the test as written). 137 → 3.1 ns a miss.
- **The loop's hold** (pair 66da11c1468db919, `jit_wasm.vs` THE ELIDED LOOP HOLDS NOTHING): the row's loop is pure, so it
  opens no scope — and a loop with no scope held every loop local that is not a number, taking a counted hold and
  dropping one (`r.hs` / `r.ls`, two calls) on each `recur` for `k`. The scope the loop sits in already keeps every
  value its locals can name, exactly as it does for a `let`'s bindings. 43.9 → 1.9–2.1 ns an iteration.

### 3.2b vec-conj, map-assoc, kw-eq: the three worst rows on the operator's M5. FIXED on branch 2026-12-19.

On the operator's Apple M5 (JDK 26.0.1, tree f7957e9f391e, the shipped pair 84d843e7bb4b9a9b) the board read vec-conj
×12.0, map-assoc ×11.5 and kw-eq ×7023.8 (§3.2a: the JVM deleted that row's loop). Measured on one box, the 4-core
Xeon VM, 2026-12-19 4:04–4:07 PM ET, interleaved, two runs each, ns an iteration, as `vs bench` runs them (VS at n =
100,000, the JVM at 1,000,000; JDK 26.0.2, Clojure 1.12.3):

| row | shipped 84d843e7bb4b9a9b | pair 9ff48c81b3ae6314 (build 11) | JVM | build 11 ÷ JVM |
|---|---|---|---|---|
| kw-eq | 68.2–68.5 | 0.774 | 1.44–1.53 | ×0.51–0.54 |
| vec-conj | 274.9–275.1 | 9.48–9.50 | 19.1–22.9 | ×0.41–0.50 |
| map-assoc | 749.3–750.9 | 22.9–23.2 | 79.9–97.0 | ×0.24–0.29 |

What moved them, all on branch `claude/serene-brahmagupta-l9uphf` (probe pairs; the shipped pair is unchanged):

- **The long buffer** (`analyzer.vs` zl-loop-site; `core.vs` prog-h-lbuf-*, prog-h-lmap-*): a loop that conjes longs onto a
  `[]` it owns, or assocs long keys and values into a `{}` it owns, carries a raw long array (address, length,
  capacity) in the accumulator's place, and builds the vector or map only for an exit that reads more than its count.
- **THE CHUNKS** (build 11, 9995cae832): an array is one block, and the allocator gives back no block past 983,040 B —
  122,877 longs. Before, a loop that filled it made a vector of it and went on as written: 447 ns an element for 300,000
  conjs (pair c5e652db6eccf2eb; shipped 455), 4,234 instructions for each element handed over. Now it goes on in
  more arrays of that size, held by a directory the frame binds, freed with it by the counts. Pair 9ff48c81b3ae6314,
  unclaimed loop, ns an element: 2.4 at 100,000, 2.6 at 300,000, 1.5 at 1,000,000 (shipped traps at 1,000,000; the last paragraph).
  The allocator's region count stays flat over 20 calls at each of 122,877, 130,000, 300,000 and 1,000,000.
- **The keyword miss** (`jit_wasm.vs` w5-emit-ident-kw-ne-lit, `backend.vs` d-ident-kw-ne-lit, 67593d7581): a miss
  against an ASCII keyword literal of up to four bytes compares the other keyword's type word, byte count and text
  word against constants, where it re-read the literal's block. A loop of misses 3.1–3.4 → 1.06–1.11 ns (JVM 1.57); the
  row 1.96–1.99 → 0.774.

**What still costs the claimed rows: the σ meter.** The board's rows carry `^:balanced`, so each is a claimed definition
whose certificate bounds σ, and `def-meter!` charges every block (docs/metering.md; injector v1, blocks split at
control flow and at every call), ≈3 ns a charge. The same loops unclaimed, same pair: vec-conj 2.4 ns an element (9.5
claimed), map-assoc 2.2 (22.9 claimed). Rows whose body is inlined into their caller run unmetered (U7's hole), so
they look fast for that reason. What is metered is U7 §7 Q1's decision; it is not changed here.

**Still behind the JVM: the generic collection path.** The rows the buffer does not take — a vector returned whole, a
map with new keys every time, elements that are not longs — still allocate a block per element at ≈1,000 instructions
and free it at ≈1,400. Pair 9ff48c81b3ae6314 against the JVM (ns an element; the JVM at 1,000,000): a returned
vector 182 at 100,000, 367 at 300,000, 766 at 1,000,000 (JVM 25.5–26.5; shipped 416 at 300,000); 100,000 new map keys
4,000 (JVM 188 at 100,000); a vector of keywords 90–110 (JVM 22–24); a keyword-keyed map 390–412 (JVM 27.5–28.8). A
returned map of long keys is ahead: 5.1–36.6 (JVM 92–94).

**A defect on the shipped pair, found here:** a loop that conjes past 122,877 elements takes blocks past 983,040 B, which
the allocator never gives back. Over 20 calls the region count grows 96 → 430 at 122,877 and 548 → 1,194 at 300,000,
and one call of 1,000,000 traps (`unreachable`, memory exhausted). Fixed by THE CHUNKS on the branch; the general fix
(blocks past 983,040 B freeable) is the allocator's.

### 3.3 The JVM at n = 1,000,000; its JIT tier; escape analysis

- **Tier.** `-XX:+PrintCompilation` at n = 1e6 (its extract: `bench/research@3a213986aca:bench/perfc/runs-2026-12-02/v1/jvm-printcomp-prim_rows.txt`): every row function
  reaches tier 4 (C2), both the normal compile and the OSR compile of its loop.
  - The exceptions are vec-reduce and lazy-map-reduce: their own bodies barely loop, and their time is in
    clojure.core's reduce, which compiles.
  - The two helpers `f1` and `fd` stop at tier 3 as standalone methods; they are inlined into their callers.
- **n.** The JVM at n = 1e5 (one process, `jvm-prim.txt`) is slower than its 1e6 median by ×1.3 or more on 15 rows, ×1.8–×17.
  The largest: kw-eq ×17, long-add ×5.9, protocol-bi ×5.9, vec-reduce ×4.5, kw-lookup ×4.5, vec-conj ×3.3,
  record-field ×3.3, multimethod-call ×3.0. So the JVM needs n = 1e6 to be measured at steady state. VS has no JIT and is compiled before its first call
  (native object primed, the leg's Cranelift), so n = 1e5 is its steady state. The asymmetric n is CORRECT: both sides
  at steady state. Whether VS's ns per op moves at 1e6 is unknown until measured. It matters only where a row's data
  grows with n (vec-conj, the escaping alloc rows), and VS has no warm-up tier to amortize.
- **Escape analysis.** Off, the JVM slows on long-add ×17, kw-eq ×21, defn-call-long ×8.3, double-mul-add ×6.8,
  double-add ×6.6, alloc-map2 ×7.0, alloc-vec2 ×6.0, protocol-mono ×5.8. Except for the rows fixed above, that is the
  JVM removing boxes its own unhinted code makes. Example: `(< i n)` with `n` a boxed Long boxes `i` each iteration,
  and EA scalar-replaces it. VS removes the same boxes by typing its loops. Both are legitimate on the same source:
  **valid**.

### 3.4 Spread across processes and box load

From the baseline (`runs-2026-12-02/baseline/run.txt`, 3 processes a side, the box running nothing else):

- **Load:** 1.0–2.1 on 4 cores throughout. Each side's load before and after is in the header.
- **VS spread** (hi ÷ med): within 1.10 on 58 of 62 engine-rows. Widest: native aget-long 1.36 (9.0 → 12.2), native
  hof-call 1.26, leg record-field 1.19, native protocol-mono 1.12.
- **JVM spread** is wider on the cheap rows: closure-call 15.3–30.7, hof-call 3.1–16.2, defn-call-long 4.3–10.6,
  protocol-mono 2.8–5.8, kw-eq 0.163–0.291. The median of 3 is stable enough for a geomean. Any one of those rows'
  ratios is good to about ×2, not to 10 %.
- **Answers:** 31/31 agree on both engines (one JVM process at VS's n).

### 3.5 Per-row verdicts

| verdict | rows |
|---|---|
| **fixed** (measured no work on either side) | kw-lookup, alloc-vec2, alloc-map2 — §3.1 |
| **fixed** (the JVM folded a constant; VS did the work) | kw-eq — §3.2 |
| **valid** | long-add, double-add, double-mul-add, double-cmp, defn-call-long, defn-call-double, closure-call, hof-call, protocol-mono, protocol-bi, multimethod-call, map-get-int, map-assoc, vec-nth, vec-conj, vec-assoc, record-field, record-new, str-concat, char-scan, aget-long, aset-long, list-walk, vec-seq-walk, vec-reduce, lazy-map-reduce, atom-swap |

"Valid" means:
- the answer agrees;
- neither side reads its bare loop when the work is required (the cheap rows were checked against their EA-off JVM
  number and against long-add, the loop floor);
- the JVM is at C2;
- the spread is as §3.4 says.

The double rows read the same on all three engines (0.62 / 1.9 / 1.9 ns). That is a hardware latency chain, not a
fold.

## 4. The corrected baseline

The fixed tool on the fixed rows. Tree: `bench/research` 3e384b41c87d (main 82d7f54737 + the bench files), fresh
depth-1 clone, fresh `XDG_CACHE_HOME`; 3 processes a side after one untimed prime per engine; 12:55–1:13 PM ET; load
0.87 → 1.38 (the research's read-only analysts were reading files on the box during the run; the spreads below are as
tight as §3.4's). Command: `vs-aot --host --inherit-env --dir /::/ scoreboard.wasm --root <clone> --engine both
--runs 3 --cache <fresh>`. Receipts: `bench/perfc/runs-2026-12-02/baseline-fixed-rows/{run.txt,rows.tsv}`.

**GEOMEAN VS÷JVM: native ×22.3 · wasmtime ×28.2 · 31 rows · answers 31/31 on both.**

| row | native ns [lo–hi] | ÷JVM | leg ns | ÷JVM | JVM ns |
|---|---|---|---|---|---|
| record-new | 10,450 [10,387–11,638] | ×1,424 | 12,382 | ×1,688 | 7.3 |
| char-scan | 1,136 [1,133–1,283] | ×842 | 1,382 | ×1,025 | 1.3 |
| list-walk | 5,619 [5,393–6,098] | ×685 | 5,820 | ×709 | 8.2 |
| multimethod-call | 14,500 [14,431–14,781] | ×563 | 16,374 | ×636 | 25.8 |
| alloc-map2 (fixed) | 8,009 [7,748–8,600] | ×510 | 9,207 | ×587 | 15.7 |
| vec-assoc | 26,636 [25,355–26,681] | ×365 | 30,142 | ×413 | 73.0 |
| protocol-mono | 1,408 [1,381–1,458] | ×365 | 1,540 | ×399 | 3.9 |
| vec-seq-walk | 4,266 [4,245–4,632] | ×255 | 4,414 | ×264 | 16.7 |
| record-field | 955 [924–973] | ×234 | 994 | ×244 | 4.1 |
| vec-reduce | 1,284 [1,282–1,399] | ×231 | 1,409 | ×254 | 5.5 |
| atom-swap | 5,298 [5,008–5,347] | ×222 | 5,621 | ×236 | 23.9 |
| alloc-vec2 (fixed) | 2,291 [2,110–2,529] | ×159 | 2,503 | ×174 | 14.4 |
| protocol-bi | 1,393 [1,378–1,478] | ×127 | 1,538 | ×141 | 10.9 |
| map-get-int | 2,875 [2,759–3,013] | ×120 | 2,920 | ×122 | 24.0 |
| kw-lookup (fixed) | 745 [739–749] | ×65 | 849 | ×74 | 11.5 |
| vec-nth | 730 [718–776] | ×64 | 821 | ×72 | 11.4 |
| vec-conj | 1,246 [1,079–1,257] | ×39 | 1,250 | ×39 | 31.9 |
| str-concat | 1,277 [1,269–1,288] | ×22 | 1,481 | ×25 | 58.9 |
| kw-eq (fixed) | 20.0 [19.8–25.9] | ×19 | 26.1 | ×25 | 1.0 |
| map-assoc | 2,080 [2,008–2,276] | ×18 | 2,147 | ×19 | 115.0 |
| aset-long | 8.6 [8.5–9.1] | ×9.0 | 11.6 | ×12 | 0.96 |
| aget-long | 8.9 [8.8–9.0] | ×7.1 | 11.9 | ×9.6 | 1.2 |
| double-add | 0.616 | ×0.99 | 0.622 | ×1.0 | 0.624 |
| double-mul-add | 1.8 | ×0.98 | 1.8 | ×0.98 | 1.9 |
| double-cmp | 1.8 | ×0.98 | 1.9 | ×1.0 | 1.9 |
| long-add | 0.373 | ×0.82 | 1.7 [0.97–1.8] | ×3.7 | 0.454 |
| defn-call-double | 1.9 | ×0.39 | 1.8 | ×0.38 | 4.8 |
| lazy-map-reduce | 8.5 | ×0.39 | 11.1 | ×0.50 | 22.0 |
| hof-call | 0.466 | ×0.11 | 1.3 | ×0.30 | 4.4 |
| defn-call-long | 0.467 | ×0.10 | 1.2 | ×0.25 | 4.9 |
| closure-call | 0.540 | ×0.03 | 1.3 | ×0.07 | 18.9 |

Reading it:
- 9 rows are at or under the JVM on native (the typed loops and the direct calls); 22 are over it, 20 of those by
  ×18 or more. The geomean is those 20 rows.
- Leg ÷ native per row: ×0.98–×1.02 on the double rows and vec-conj (even); ×1.02–×1.22 on the runtime rows (the
  same runtime code on both engines); ×1.30–×1.35 on kw-eq, lazy-map-reduce and the array rows; ×2.5–×2.9 on the
  direct-call rows (closure-call, defn-call-long, hof-call). No row is faster on the leg beyond the spread.
- One leg outlier: long-add read 1.7 ns [0.97–1.8] here against 0.925 [0.922–1.0] in the first baseline — a
  two-level reading on the leg (0.92 or 1.7), cause unknown until measured; it moves the leg's geomean by under 2 %.

## 5. After the views landed (main 87094f05d3): three rows checked again, two fixed

The coordinator's post-views run on the leg (RESEARCH-PLAN.md CORRECTIONS) read record-new 1.0 ns, record-field
0.8 ns and lazy-map-reduce 1.4 ns: the empty-loop signature of §3.1. Probe `bench/perfc/v2_rows.clj`: each row as
written, CONSUMED (the value depends on i and is read), CARRIED to the next iteration, STORED in an atom; the read's
record as an argument, and as one of two chosen by i. Tree `bench/research` 59df329142a (main 9f7d6d56725 merged),
fresh clone and cache, warm, one process an engine, 1:32–1:38 PM ET, load 1.1–2.6; native pin.unpacked
34d051a1eba4. Receipts: `bench/perfc/runs-2026-12-02/v2/`. ns an operation:

| row | VS native | VS leg | JVM | JVM, EA off | native ÷ JVM | |
|---|---|---|---|---|---|---|
| record-field as written (a let-constant record) | 0.007 | 0.93 | 4.6 | 9.0 | ×0.002 | **no work on VS** |
| **record-field, the record an argument** | **909** | **1,044** | **6.0** | 24.5 | **×151** | the fixed row |
| record-field, one of two records by i | 906 | 1,063 | 6.4 | 11.9 | ×142 | |
| record-new as written (reads `:b`, the constant 2) | 0.006 | 0.92 | 12.9 | 21.5 | ×0.0005 | **no work on VS** |
| record-new, consumed (reads `:a` = i) | 0.37 | 0.93 | 8.9 | 24.9 | ×0.04 | the view elides the record: legitimate |
| **record-new, carried** | **11,729** | **14,016** | **17.0** | 16.4 | **×689** | the fixed row |
| record-new, stored in an atom | 13,908 | 16,000 | 19.7 | 17.6 | ×707 | |
| lazy-map-reduce as written | 1.54 | 1.69 | 22.2 | 26.1 | ×0.07 | **valid** |
| lazy-map-reduce, an element fn no closed form replaces | 1.90 | 1.45 | 22.3 | 22.3 | ×0.09 | a real loop |
| the same pipeline over a real vector | 748 | 833 | 16.9 | 17.2 | ×44 | (not the row) |
| alloc-vec2 (carried, §3.1's fix) · stored in an atom | 2,136 · 7,293 | 2,493 · 8,102 | 15.2 · 28.5 | 17.6 · 31.9 | ×140 · ×256 | still built |
| alloc-map2 (carried) · stored in an atom | 8,340 · 10,297 | 9,105 · 11,390 | 21.3 · 24.4 | 20.4 · 26.9 | ×392 · ×422 | still built |
| a bare `(reset! a i)`, to subtract from the stored rows | 1,827 | 2,031 | 13.0 | 14.4 | ×140 | |
| vec-reduce | 16.5 | 23.1 | 7.1 | 5.2 | ×2.3 | was ×231: the range kernel, a real move |

**Verdicts.**
- **record-field: fixed.** As written the record is a compile-time constant and its field folds; the row is an
  empty loop on VS. A field read of a record that exists costs what it did before the views: 909 ns. The row now takes
  the record as an argument made at run time.
- **record-new: fixed.** As written it reads the constant field of a record that never leaves its expression. With
  the field depending on i the view removes the record and the row costs the bare loop (0.37 ns) — the same thing the
  JVM's escape analysis does in part (8.9 ns, 24.9 with it off); that is a legitimate win, and it is not a
  construction. Where the record must exist it costs 11,729 ns carried and 13,908 ns stored, against 17–20 ns. The
  row now carries the record to the next iteration and reads it there, as alloc-vec2 and alloc-map2 do.
- **lazy-map-reduce: valid as written.** 1.5 ns is a real loop: with an element function no closed form can
  replace it costs 1.9 ns. The pipeline over a range is fused and no lazy sequence is built, where the JVM builds
  one (22 ns). The fusion does not reach the same pipeline over a vector (748 ns an element).
- **A defect met on the way** (not this lane's to fix): the first cut of the STORED rows wrote into an object-array
  slot, and on native at n = 100,000 the run ended `out of memory: no memory left in the slab, building a vector. A
  compiled program frees only what an atom's write replaces` (`v2/vs-native-run1-oom.txt`). A value replaced in an
  array slot is not freed. The atom is the store that frees; the stored rows use it.

**The scoreboard has no row that STORES a built value**, and after the views that is the case the frame-local rows
no longer cover. Built and stored through an atom: a record 13,908 ns, a two-key map 10,297, a two-element vector
7,293 (of which the bare `reset!` is 1,827), against the JVM's 20–28 ns. Whether to add such rows is for John and
the coordinator; the numbers are here.

## 6. The baseline on main after the views

The fixed tool, the six rows fixed. Tree: `bench/research` 92e363248739 (main 9f7d6d56725 merged — Perf-C's views
and the cursor stack landed, shipped pair ff7d2555465f66ff — plus the bench files); fresh depth-1 clone, fresh
`XDG_CACHE_HOME`; the tool compiled from that tree (`--self-test` 17/17); one untimed prime per engine, 3 processes a
side; 1:53–2:18 PM ET; load 3.83 at the start (the tool's own compile had just ended) → 1.30; native pin.unpacked
34d051a1eba4. Receipts: `bench/perfc/runs-2026-12-02/baseline-main/{run.txt,rows.tsv,tool.txt}`.

**GEOMEAN VS÷JVM: native ×17.2 · wasmtime ×22.0 · 31 rows · answers 31/31 on both.**

The full per-row table is GEOMEAN-LEVERS.md §2. Against §4's run on 82d7f54737:

- **What the landing moved:** vec-reduce 1,284 → 17.8 ns (×231 → ×3.5: the range kernel) and lazy-map-reduce
  8.5 → 1.4 ns (×0.39 → ×0.06: the fused pipeline). Both are real work done faster (§5).
- **What it did not move:** every other row is within its spread of §4's reading. The record rows read ×957
  (record-new, carried) and ×157 (record-field, the record an argument): what a record that exists costs, unchanged
  by the views.
- 8 rows are at or under the JVM on native; 18 are over it by ×18 or more.
- Read without the fixes, this tree prints about ×7 on the leg (the coordinator's 12:43 PM run, RESEARCH-PLAN.md
  CORRECTIONS): five rows doing no work.

## 7. The stored table — three rows beside the 31

By the coordinator's ruling (12-02, 2:12 PM ET). None of the 31 rows stores a value it builds, and a value that
stays in its frame is what a compiler removes (§3.1, §5). Three rows now measure a value that must exist because it
is stored:

| row | each iteration | answer |
|---|---|---|
| `stored-record` | `(reset! a (R. i 2))` | `(:a @a)` |
| `stored-map2` | `(reset! a {:a i :b i})` | `(:a @a)` |
| `stored-vec2` | `(reset! a [i i])` | `(nth @a 0)` |

- The atom is made in `-main` and passed in, so a compiler that removes a frame-local atom cannot empty these rows.
- `prim_rows.clj` prints them as `SROW` lines after the 31 `ROW` lines; the 31 are unchanged.
- The tool prints them as a second table from the same processes, with its own lines
  `scoreboard: STORED GEOMEAN VS÷JVM ×<g> · engine <e> · 3 rows · <K> processes a side · answers <a>/3`, printed
  BEFORE the headline lines, so the last lines of a run are still the 31 rows'. The headline and the target are the
  31 rows' and nothing else. `--out` gains a last column, `table` (`rows` | `stored`). An answer that differs in
  either table exits 1.

**The run.** Tree `bench/research` e5ec8b40eb4f (main 4df146c14a + the stored rows); fresh depth-1 clone, fresh
`XDG_CACHE_HOME`; the tool compiled from that tree (`--self-test` 17/17); one untimed prime per engine, 3 processes a
side; 2:52–3:21 PM ET; load 2.62 at the start (the tool's compile had just ended) → 1.35; shipped pair
ff7d2555465f66ff, native pin.unpacked 34d051a1eba4. Receipts: `bench/perfc/runs-2026-12-02/stored-table/`.

| row | native ns [lo–hi] | ÷JVM | wasmtime ns [lo–hi] | ÷JVM | JVM ns [lo–hi] |
|---|---|---|---|---|---|
| stored-record | 14,347 [14,142–15,765] | ×602 | 16,240 [15,425–16,650] | ×682 | 23.8 [22.2–24.8] |
| stored-map2 | 10,376 [10,094–10,816] | ×380 | 12,175 [11,777–13,184] | ×446 | 27.3 [25.7–28.8] |
| stored-vec2 | 7,397 [7,312–7,620] | ×280 | 8,083 [7,978–8,553] | ×306 | 26.4 [26.0–28.9] |

**STORED GEOMEAN VS÷JVM: native ×400 · wasmtime ×453 · 3 rows · answers 3/3 on both.** The three agree with the
probe of §5 (13,908 / 10,297 / 7,293 ns native, one process) within 3 %.

**The same run's 31 rows read native ×17.9 · wasmtime ×22.2** against §6's ×17.2 · ×22.0 on the same product code.
The headline of record stays §6's. What moved between the two runs, as the geomean over the 31 rows of this run ÷
§6's run:

| column | this run ÷ §6 | rows that moved most |
|---|---|---|
| JVM | 0.980 | hof-call 6.2 → 10.8 ns, long-add 0.65 → 0.47, record-new 12.7 → 9.1, alloc-map2 17.3 → 13.5, closure-call 19.1 → 15.1, protocol-mono 4.8 → 5.9, kw-lookup 10.9 → 13.1 |
| VS native | 1.022 | protocol-bi 1,488 → 1,915 (its three processes read 1,535 / 1,915 / 1,955: two modes, on the leg too), char-scan 1,168 → 1,355, vec-seq-walk 4,027 → 4,472, alloc-vec2 2,222 → 2,447, kw-eq 21.6 → 19.3 |
| VS wasmtime | 0.991 | long-add 1.33 → 0.93, hof-call 1.39 → 1.23, protocol-bi 1,540 → 1,746 |

- **So a geomean is good to about ±4 % between runs at 3 processes a side.** The JVM column alone moves 2 %: its
  cheap rows read differently from process to process (§3.4), and the median of 3 moves with them. A claimed move
  of the headline smaller than 5 % needs more processes a side (`--runs`), and a lever is judged on its own rows,
  before and after on the same route, not on the headline.
- **This run was also disturbed by the bench seat itself, twice**, and is recorded as it ran: 12 GB of finished
  clones deleted and two caches hard-link-copied while the native side's processes ran (about 3:05–3:12 PM ET), and a
  60-second native-front build in another worktree during the first wasmtime process (3:12–3:13 PM ET). The spread
  columns show it (native record-new hi 14,997 against a median 11,897; atom-swap hi 6,570 against 5,110). The box
  now has one lock every compute job takes (exclusive for a timing run), so a timing run has the box to itself.

## 8. `(rem i 1000)` — what seven rows' index costs

Seven rows index with `(rem i 1000)` (map-get-int, map-assoc, vec-nth, vec-assoc, char-scan, aget-long, aset-long).
Probe `bench/perfc/rem_gates.clj`, main (bench/research 92e363248739 tree, shipped pair ff7d2555465f66ff), warm, one
process an engine, VS at n = 1e5, JVM at n = 1e6, 3:21–3:22 PM ET, load 1.4–1.8. Receipts:
`bench/perfc/runs-2026-12-02/rem-gates/`. ns an iteration:

| gate | loop body | native | wasmtime | JVM |
|---|---|---|---|---|
| long-add | `(+ acc i)` | 0.373 | 1.61 (min 0.94) | 0.616 |
| and-const | `(+ acc (bit-and i 1023))` | 0.432 | 1.06 | 0.734 |
| rem-const | `(+ acc (rem i 1000))` | 9.03 | 10.30 | 0.872 |
| quot-const | `(+ acc (quot i 1000))` | 7.92 | 10.35 | 0.626 |
| aget-rem | `(+ acc (aget a (rem i 1000)))` | 9.00 | 12.29 | 2.27 |
| aget-and | `(+ acc (aget a (bit-and i 1023)))` | 8.76 | 11.11 | 2.45 |
| aset-rem | `(aset a (rem i 1000) i)` | 8.50 | 12.56 | 0.992 |
| aset-and | `(aset a (bit-and i 1023) i)` | 8.59 | 10.77 | 0.324 |

- **The `rem` is not a hardware divide on native.** The emitted C has the divisor as a visible constant and the
  compiled loop multiplies and shifts (the function's disassembly holds `mul` / `imul $0x3e8` and no `idiv`).
- **What `rem` costs is a scope.** The emitted loop of rem-const calls `leg:r.so` at its head and `leg:r.sc` at its
  back-edge; and-const and long-add do not. A typed loop pays about 8.6 ns an iteration on native (9.2 on the leg)
  for dividing by a constant, against the JVM's 0.25. `quot` the same.
- **The rows are fair as written** — both sides do the same `rem` — and for five of the seven it is under 1.5 % of
  the row. On aget-long and aset-long it is one of three separate causes of the iteration's scope (the `aget`, the
  `aset`, the `rem`): with a mask in place of the `rem` the two loops still cost 8.8 and 8.6 ns. The rows are not
  changed; the lever is the emitter's (GEOMEAN-LEVERS.md §4.1 T2).
