# Does the scoreboard measure what it claims? — perf research Q3

Bench seat, 2026-12-02. Owner of RESEARCH-PLAN.md §1 Q3. Every number names its tree, engine, box, command and
process count; "unknown until measured" where nothing was measured.

**The result in one table** (§4: fresh clone, fresh cache, 3 processes a side, answers 31/31 on both engines):

| | native (warm; the product path) | wasmtime leg |
|---|---|---|
| RESEARCH-PLAN §0.1, the tool before this work (30 rows; crashed on its table) | not scored | ×17.7 |
| the fixed tool, the rows as first written | ×8.1 | ×15.7 |
| **the fixed tool, the four rows fixed** | **×22.3** | **×28.2** |

The ×8.1 was three rows that did no work; the ×22.3 is the number to plan against.

Box for everything below unless said: session `vm`, Intel Xeon @ 2.10 GHz, 4 cores, 15 GB; wasmtime 45.0.1; openjdk
21.0.13.1; Clojure CLI 1.12.7 (the plan's 1.12.0 was not installed on this box); native engine = the pinned
linux-x86_64 prebuilt (`pin.unpacked` 129d671317a4). Tree: main `82d7f547373586d0a8dc479b41d70905c0c4cd70`, fresh
depth-1 clones, fresh `XDG_CACHE_HOME` per experiment.

## 1. The scoreboard tool (`bench/perfc/scoreboard.vs`)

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

**E1** — `bin/vs run bench/perfc/prim_rows.clj 100000`, `VS_MAX_THREADS=1 VS_MESH_RUN_CACHE_SKIP=1`, one fresh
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
