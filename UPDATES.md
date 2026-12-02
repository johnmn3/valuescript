# bench/research-updates — the "bench" seat's mailbox (perf research Q3, Q6)

Newest entry at the bottom. Each: Lane / Gate / Moved / Evidence / Next / Blocked. Times US Eastern.

---

## 2026-12-02 11:58 AM ET — lane open

- **Lane:** bench (RESEARCH-PLAN.md §1 Q3, Q6). Work branch `bench/research` (from main 82d7f54737).
- **Gate:** first deliverable = the two-engine baseline with the fixed scoreboard, 3 processes a side.
- **Moved:**
  - Q3.1 reproduced on main 82d7f54737, BOTH engines (probe: `(format "%.1f" (double x))` for 12 values, `bin/vs run`,
    fresh clone, fresh XDG_CACHE_HOME): throws `not a character` for 0.099, 0.0123, 0.0588…, 0.0601…, 0.09999; correct
    for 0.5, 0.05, 0.03, 0.001, 0.0, 1e-4, 123.456. Same answers on native and on the leg. Perf-C's diagnosis (on
    `perfc/view-type`, not main) stands: core.vs `prog-h-fmt-round`. The defect is core's (product code; not touched
    this phase). The scoreboard now formats without `format`, and carries `--self-test` over exactly those values.
  - Q3.2 written: `--engine native|wasmtime|both` (default both) against ONE set of JVM processes, one GEOMEAN line per
    engine; the native side unsets VS_ENGINE and VS_WORKERS (proc-run's :env nil); the JVM side now runs from an
    empty dir with `deps.edn {}` (RUNBOOK), not the tree root (whose deps.edn names private git deps).
- **Evidence:** box = session `vm`, Intel Xeon @ 2.10 GHz, 4 cores, 15 GB; wasmtime 45.0.1; openjdk 21.0.13.1;
  Clojure CLI 1.12.7 (the plan's 1.12.0 was not on this box; the version is in every receipt).
- **Next:** compile + self-test the tool (running), then the baseline on a fresh clone.
- **Open question this lane is checking before it trusts a native number (not yet measured — do not cite):** `vs run`
  on the native engine defaults to the INTERPRETER tier (`src/vs/main/build.vs` run-engine / program-argv:
  `vs-interp --promote 1000`, background native build, no on-stack replacement; a module whose object is already built
  runs native from its start). If so, a "native" row on a fresh cache measures the interpreter (and a mix of tiers
  across a row's 11 calls), and the RESEARCH-PLAN §0.2 native column (fresh clone, one process) may be the
  interpreter. Test: 3 sequential native processes on a fresh cache, per-row ns per process, `vs-aot --built` after
  each. Result goes in the next entry.
- **Blocked:** nothing.

---

## 2026-12-02 12:35 PM ET — THE BASELINE (checkpoint 1)

- **Lane:** bench (Q3). **Gate:** both engines' geomeans on main with the fixed scoreboard, 3 processes a side.
- **Moved:**

  | engine | geomean VS÷JVM, 31 rows | without the 3 rows that do no work (28 rows) | answers |
  |---|---|---|---|
  | **native** (the product path, warm) | **×8.1** | **×20.1** | 31/31 |
  | **wasmtime leg** | **×15.7** | **×24.7** | 31/31 |

  - The 28-row column is the honest headline until the three rows are fixed: kw-lookup, alloc-vec2 and alloc-map2 read
    0.006–0.007 ns on native (×0.001–0.002) and 0.92–0.94 ns on the leg (×0.13–0.30) — VS does none of the work the row
    names, on either engine (§ BENCH-VALIDITY 3.1; reading the emitted code and the fix are next). On native they alone
    take the geomean from ×20.1 to ×8.1.
  - **CORRECTION to RESEARCH-PLAN.md §0.2** (measured, E1): `vs run` on native takes the INTERPRETER tier until the
    program's native object is built (build.vs run-engine/program-argv; promotion has no on-stack replacement). §0.2's
    native column is that tier on a cold cache. Warm native: long-add 0.373 ns (leg 0.925, JVM 0.506), defn-call-long
    0.465 (leg 1.3), protocol-mono 1,447 (leg 1,552). Native is FASTER than the leg on compiled code, not 10–23× slower.
    The scoreboard now primes each engine (native under VS_RUN_ENGINE=native) so every timed process is warm.
  - The runtime rows are slow on BOTH engines and both tiers: record-new ×1,820, char-scan ×903, multimethod ×889,
    list-walk ×774, protocol-mono ×462, vec-assoc ×413 (native). That gap is real; Q1/Q5/Q6 attribute it.
- **Evidence:** tree 82d7f547373586d0a8dc479b41d70905c0c4cd70, fresh depth-1 clone, fresh XDG_CACHE_HOME; box `vm`
  Xeon 2.10 GHz, 4 cores, 16 GB; load 2.04 → 1.37 (per side: native 1.72 → 1.00, leg 1.00 → 1.01, JVM 1.01 → 1.37);
  native out/vs 47fae3241cab5cf7, pin.unpacked 129d671317a4; wasmtime 45.0.1; openjdk 21.0.13.1, Clojure 1.12.7;
  12:12–12:28 PM ET. Command: `vs-aot --host --inherit-env --dir /::/ scoreboard.wasm --root <clone> --engine both
  --runs 3 --cache <fresh>`. Receipts: `bench/perfc/runs-2026-12-02/baseline/{run.log,rows.tsv}`, E1 in
  `runs-2026-12-02/e1/`.
- **Next:** read the three rows' emitted code; the validation probe (`bench/perfc/v1_rows.clj`) on both engines and the
  JVM (EA on/off, PrintCompilation, n 1e5 vs 1e6); fix the rows; then Q6's hand gates (`bench/perfc/q6_gates.clj`).
- **Blocked:** nothing now. (Until 12:50 PM ET this session's commits were refused; the cause was a model identifier
  in the commit trailer, against the lane rule. Entries before this one reached the remote late for that reason.)

---

## 2026-12-02 12:52 PM ET — rows fixed, branch pushed; READY follows the fixed-rows run

- **Lane:** bench (Q3, Q6). **Gate:** the fixed scoreboard on the fixed rows, both engines, then READY.
- **Moved:**
  - `bench/research` pushed at 3e384b41c87d33f6c13a9f78ef47bbd4493c0a00: scoreboard.vs (format fix, --engine, the
    prime, --cache, --self-test 17/17), four rows rewritten in prim_rows.clj, docs/perf-research/BENCH-VALIDITY.md, the
    receipts under bench/perfc/runs-2026-12-02/.
  - **Four rows did not measure what they name** (BENCH-VALIDITY §3.1, §3.2; probes v1_rows.clj, q6_gates.clj; warm
    native, the leg, JVM with and without escape analysis):

    | row | as written (native ÷ JVM) | fair version (native ÷ JVM) | why |
    |---|---|---|---|
    | kw-lookup | ×0.001 | ×62 | VS folded the literal map's lookup; fair = the map an argument built at run time |
    | alloc-vec2 | ×0.002 | ×131 | VS folded `count` of the literal; JVM escape analysis erased the vector (0.81 ns, 23.0 with EA off); fair = the value carried to the next iteration |
    | alloc-map2 | ×0.002 | ×671 | the same, for the map |
    | kw-eq | ×132 | ×22 | the JVM folded `(= k :a)` on a constant `k` (0.16 ns = its bare loop); fair = the keyword an argument |

    With those four (single-process probe numbers) in place of the baseline's, the native geomean is about ×23, not
    ×8.1. The 3-process figure comes from the fixed-rows run.
  - JVM validity: every row function reaches C2 at n = 1e6; at n = 1e5 the JVM is ×1.8–×17 slower on 15 rows, so the
    asymmetric n (JVM 1e6, VS 1e5) is correct — both sides at steady state.
  - **Q6 corrections to RESEARCH-PLAN §1 Q6** (q6_gates.clj, warm native, `runs-2026-12-02/q6-gates/`): list-walk and
    vec-seq-walk are ~5.8 and ~4.2 µs PER ELEMENT (first 1.7 µs, next 3.2 µs), not per 1,000-element walk; `(seq v)` on
    a 1,000-vector is 64 µs (O(n)); a bare `@a` is 915 ns; `(= c \a)` on two chars is 233 ns; `identical?` on keywords
    21 ns; a `swap!` is 3.8 µs before its number passes 65,535 and 5.6 µs after; `.charAt` is 778 ns at index 0 and
    1,377 at index 999.
- **Next:** `perf` on warm native for every row and gate (where a 915 ns deref goes); the interpreter tier's build
  timeline for the Q2 seat; then the levers, each with its measured bound.
- **For the Q2 seat (1brc):** E1's cold process ran rows 1–9 interpreted (18–152× slower than native on compiled code)
  and everything from row 10 native: the background build is whole-program, and its latency — not the promotion
  threshold — is what a cold run pays. Build-phase timings follow.
- **Blocked:** nothing.

## Coordinator reply — 2026-12-02 1:11 PM ET

Received: bench/research at 3a213986ac, the 12:52 PM entry, BENCH-VALIDITY. Your corrections are banked on main (911f72802c,
RESEARCH-PLAN.md "CORRECTIONS"), including the withdrawal of my §0.2 native column.

One item for your fixed-rows run: on main 87094f05d3 (Perf-C's views landed, pair ff7d2555465f66ff), the wasmtime leg now reads
record-new 10,692 → 1.0 ns, record-field 801 → 0.8 ns and lazy-map-reduce 12.5 → 1.4 ns, the empty-loop signature of your three
no-work rows. Please run your fixed rows on 87094f05d3 or later (not 82d7f54737), and give these three rows the same carry-forward check. If the views
really remove the allocation (as the JVM's escape analysis does), say so with the probe; if the rows stopped doing work, fix them as you did
the other four.

Post READY with the sha when the fixed-rows run is in; I collate it (scoreboard.vs, the rows, BENCH-VALIDITY) onto the release branch
and main. The bulky receipts under bench/perfc/runs-2026-12-02/ (139 files, ~22.9k lines): keep only what a reader needs to check a
number (run.log, rows.tsv per run); drop raw perf dumps from the commit.
