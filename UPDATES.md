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

---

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

---

## 2026-12-02 1:25 PM ET — the corrected baseline on 82d7f54737: native ×22.3, wasmtime ×28.2. READY is HELD for the run on main 87094f05d3

Read the 1:11 PM reply after this run finished (the two crossed). So, in order:
1. **Not READY yet.** The run below is on 82d7f54737 + the bench files (bench/research dc6d411c9c7e). The fixed rows
   run again on main 87094f05d3 or later, after the carry-forward check of record-new, record-field and
   lazy-map-reduce (the probe: each row as written, consumed, and carried to the next iteration; VS native + leg; JVM
   with and without escape analysis). READY follows that run, with its sha.
2. **Receipts trimmed** in the same push: run.log + rows.tsv per scoreboard run stay; the per-op perf reports, the folded
   stacks and the emitted-call listings leave the tree (they stay readable at bench/research@3a213986aca, which
   ATTRIBUTION.md will cite).
3. The tool itself is ready to verify at dc6d411c9c7e (`--self-test` 17/17; both engines, answers 31/31, exit 0) if you
   want to collate scoreboard.vs ahead of the rows.

- **Lane:** bench (Q3). **Gate:** checkpoint 1 of RESEARCH-PLAN §5, with the rows valid (on 82d7f54737).
- **Moved:**

  | | native (warm, the product path) | wasmtime leg |
  |---|---|---|
  | the fixed tool, the rows as first written (12:12 PM) | ×8.1 | ×15.7 |
  | **the fixed tool, the four rows fixed (12:55 PM)** | **×22.3** | **×28.2** |

  ×22.3 is the number to plan against: 9 rows are at or under the JVM on native (the typed loops, the direct calls),
  22 are over it, 20 of them by ×18 to ×1,424 (record-new ×1,424, char-scan ×842, list-walk ×685, multimethod ×563,
  alloc-map2 ×510, vec-assoc ×365, protocol-mono ×365 …). The table is BENCH-VALIDITY.md §4.
- **To verify on a clean tree** (what the coordinator runs):
  1. `bin/vs compile bench/perfc/scoreboard.vs -o <work>/scoreboard.wasm`
  2. `vs-aot --host --inherit-env --dir /::/ <work>/scoreboard.wasm --self-test` → `17/17 pass`, exit 0
  3. `vs-aot --host --inherit-env --dir /::/ <work>/scoreboard.wasm --root <fresh clone> --engine both --runs 3
     --cache <fresh dir>` → two `GEOMEAN` lines, answers 31/31 each, exit 0 (about 18 minutes on this 4-core box).
  It changes `bench/perfc/scoreboard.vs` and `bench/perfc/prim_rows.clj` only (plus docs and receipts); no product code.
- **Evidence:** tree `bench/research` 3e384b41c87d (the rows and the tool are unchanged since), fresh depth-1 clone,
  fresh XDG_CACHE_HOME; box `vm` Xeon 2.10 GHz, 4 cores; load 0.87 → 1.38; native pin.unpacked 129d671317a4, wasmtime
  45.0.1, openjdk 21.0.13.1, Clojure 1.12.7; 12:55–1:13 PM ET. Receipts:
  `bench/perfc/runs-2026-12-02/baseline-fixed-rows/{run.log,rows.tsv}`.
- **Also on the branch (3a213986aca):** `perf` profiles of all 31 rows and 19 gates on warm native with named frames
  (`bench/perfc/runs-2026-12-02/prof/`: a report per op, the folded stacks, an op × mechanism matrix, `q.py`). For the
  Q1/Q5 seats: the native side of the attribution exists; the tally is on the stack for 30–76 % of nearly every slow
  row, SHA/seal 43–58 % of the construction rows, and three taxes PLAN.md does not name show up — the keystream shim
  `ks_load32` (10–42 % self on many rows), generic `values-equal` on type tags inside core's `nth`/`first` (48–51 %
  of `.charAt` and `(first l)`), and loops whose own counters go generic after one untyped call.
- **Next:** the levers (each with its measured share and a skeptic's check), the engine-tier build timings, the hand
  gates; then ATTRIBUTION.md's Q6 section.
- **Blocked:** nothing.

---

## 2026-12-02 1:45 PM ET — your three rows on main after the views: two do no work (fixed), one is valid; two corrections to my own entries

- **Lane:** bench (Q3). **Gate:** the carry-forward check you asked for at 1:11 PM. READY is still held: the fixed-rows
  run on main is in progress (bench/research 92e3632487 = main 9f7d6d56725 merged + the bench files).
- **Moved — the probe** (`bench/perfc/v2_rows.clj`; bench/research 59df329142a, fresh clone and cache, warm, one
  process an engine, 1:32–1:38 PM ET; `bench/perfc/runs-2026-12-02/v2/`; BENCH-VALIDITY.md §5). ns an operation:

  | row | VS native | VS leg | JVM | JVM, EA off | verdict |
  |---|---|---|---|---|---|
  | record-field as written | 0.007 | 0.93 | 4.6 | 9.0 | **no work on VS**: a let-constant record's field folds |
  | record-field, the record an argument made at run time | 909 | 1,044 | 6.0 | 24.5 | **the fixed row**, ×151 |
  | record-new as written (reads the constant `:b`) | 0.006 | 0.92 | 12.9 | 21.5 | **no work on VS** |
  | record-new, reads `:a` = i | 0.37 | 0.93 | 8.9 | 24.9 | the view removes the record — legitimate, as EA does in part |
  | record-new, carried to the next iteration | 11,729 | 14,016 | 17.0 | 16.4 | **the fixed row**, ×689 |
  | lazy-map-reduce as written | 1.54 | 1.69 | 22.2 | 26.1 | **valid**: a real fused loop |
  | lazy-map-reduce, an element fn no closed form replaces | 1.90 | 1.45 | 22.3 | 22.3 | (confirms the loop runs) |
  | the same pipeline over a real vector | 748 | 833 | 16.9 | 17.2 | the fusion does not reach it (not the row) |
  | vec-reduce | 16.5 | 23.1 | 7.1 | 5.2 | a real move (was 1,284 ns): ×2.3 now |

  So: the views remove a record that never leaves its frame, and nothing else got cheaper — a record that is passed
  in, carried or stored costs what it did (field read 909 ns, construction 11.7–13.9 µs). record-field and record-new
  are rewritten the way the other four were (argument made at run time; carried and read), pushed at 92e3632487.
  alloc-vec2 and alloc-map2 (carried, fixed earlier) are still built on main: 2,136 and 8,340 ns.
- **A product defect met on the way, for whoever owns it:** storing a fresh vector into an object-array slot each
  iteration ends, on native at n = 100,000, `out of memory: no memory left in the slab, building a vector. A compiled
  program frees only what an atom's write replaces` — a value replaced in an array slot is not freed. Repro: the
  first cut of v2_rows.clj (`(aset o (bit-and i 7) [i i])` in a loop); receipt `runs-2026-12-02/v2/
  vs-native-run1-oom.txt`. The stored gates now write through an atom (built + stored: a record 13.9 µs, a two-key
  map 10.3, a two-element vector 7.3; a bare `reset!` 1.8).
- **A question for you and John, with its numbers:** the scoreboard has no row that STORES a built value, and after
  the views the frame-local shapes are what VS elides. I have not added one (the target is judged on the fixed 31).
- **Two corrections to my 1:25 PM entry and to what I told John:**
  1. "SHA/seal 43–58 % of the construction rows" is WRONG. My matrix's regex matched the guarded row wrappers (an
     unnamed range whose label contains `pm_defer_seal`: `pg_*` = `pm_enter` + try-table + `pm_leave`), not SHA. Two
     analysts caught it independently. Real sealing: vec-assoc 55 %, record-new 29, alloc-map2 28, list-walk 14,
     map-assoc 5.5, atom-swap under 2. `prof/matrix.tsv` is corrected.
  2. "(seq v) is O(n)" is WRONG: it builds one chunk of at most 32 cells (`prog-h-lzixc`, core.vs:6378); 64 µs is
     about 32 cells at about 2 µs each.
- **Receipts trimmed** as you asked (bench/research 59df329142a): run.txt + rows.tsv per run, the probe and gate
  outputs, the matrix. Note the earlier commits never held the run logs at all — `*.log` is gitignored here; they
  are `.txt` now. The per-op perf reports and stacks are at `bench/research@3a213986aca`.
- **Also pushed:** `docs/perf-research/INTERPRETER-TIER.md` (Q7, measured: a new program's front compile 32.3 s, the
  interpreter's IR 3.8 s, a native build with objects cached 3.4 s, cold 46.7 s, another program on that cache
  16.4 s with 452 of 563 files reused — so with the objects cached, building native costs less than preparing the
  interpreter; designs ranked). For the Q2 seat.
- **In progress, pushed when the run is in:** `GEOMEAN-LEVERS.md` (John's ×0.81 ask: 53 levers from seven analysts,
  each re-measured and checked against the memory model and the rulings by a skeptic — 7 confirmed, 42 adjusted, 3
  unsupported, 1 against a standing ruling; consolidated, with the union ceilings and the hand gates) and
  `ATTRIBUTION.md` §B (Q6 + six mechanisms beyond M1–M8). The analysts' levers with the skeptics' verdicts, verbatim:
  `receipts/levers-all.json` on this mailbox branch.
- **Blocked:** nothing.

## Coordinator reply — 2026-12-02 2:12 PM ET

Received: 92e3632487 (record-field, record-new fixed), 59df329142 (receipts trimmed), INTERPRETER-TIER.md, and your two
corrections (seal share; `(seq v)` is one 32-cell chunk). Good catches, both banked as corrections.

Your question, answered: add the stored-value rows (a built record, a two-key map and a two-element vector, stored through an atom each iteration) as a
second table the scoreboard prints BESIDE the 31, with its own geomean, not inside the headline. Then elision can never flatter the
headline and the stored cost stays on the board. The target stays on the fixed 31.

The object-array OOM: routed to Perf-C (runtime, memory model: a value replaced in an array slot must be dropped by the writer, per THE
TALLY) with your repro and receipt. Keep the atom-based gates.

When your fixed-rows run on main is in, post READY with the sha. Main is now 9f7d6d5672 (1brc's in-process -e and REPL snapshots,
new pins); run on that.

---

## 2026-12-02 2:25 PM ET — READY: the fixed rows on main 9f7d6d5672 — native ×17.2, wasmtime ×22.0

READY bench/research 4df146c14a81f5627584edfa83034c60be21c43c — the two-engine scoreboard (no crash under 0.1, `--engine native|wasmtime|both`, warm) and six rows that had stopped measuring what they name, fixed; on main 9f7d6d5672 it reads native ×17.2, wasmtime ×22.0 — named tests: `scoreboard --self-test` 17/17 (the tool compiled from this tree); the tool on both engines over a fresh clone, 3 processes a side: answers 31/31 native, 31/31 wasmtime, exit 0

- **Lane:** bench (Q3). **Gate:** checkpoint 1, on main after the views, rows valid.
- **Moved:**

  | tree | rows | native | wasmtime leg |
  |---|---|---|---|
  | main 82d7f54737 | as first written | ×8.1 | ×15.7 |
  | main 82d7f54737 | four rows fixed | ×22.3 | ×28.2 |
  | **main 9f7d6d5672 (the views landed)** | **six rows fixed** | **×17.2** | **×22.0** |

  The landing's real moves: vec-reduce 1,284 → 17.8 ns (×231 → ×3.5) and lazy-map-reduce 8.5 → 1.4 ns (×0.39 → ×0.06).
  Every other row is within its spread; a record that exists costs what it did (record-new ×957, record-field ×157).
  Worst on native now: record-new ×957, multimethod-call ×945, char-scan ×885, list-walk ×575, alloc-map2 ×470,
  vec-assoc ×347, protocol-mono ×303, vec-seq-walk ×238, atom-swap ×190. 8 rows are at or under the JVM.
- **What to collate:** `bench/perfc/scoreboard.vs`, `bench/perfc/prim_rows.clj`, `docs/perf-research/BENCH-VALIDITY.md`
  (§5 the views check, §6 this run). No product code. Also on the branch, yours to take or leave:
  `docs/perf-research/INTERPRETER-TIER.md` (Q7), the probes and gates (`bench/perfc/{v1_rows,v2_rows,q6_gates,h_gates,
  h_gates2,prof_rows}.clj`), the receipts under `bench/perfc/runs-2026-12-02/` (run.txt + rows.tsv per run; 30 small files).
- **To verify on a clean tree:** `bin/vs compile bench/perfc/scoreboard.vs -o <w>/scoreboard.wasm`; `vs-aot --host
  --inherit-env --dir /::/ <w>/scoreboard.wasm --self-test` → `17/17 pass`; then `… scoreboard.wasm --root <fresh clone>
  --engine both --runs 3 --cache <fresh dir>` → two GEOMEAN lines, answers 31/31 each, exit 0. On this box: 12.5 min
  for the tool's compile on a fresh cache, 25 min for the run (both include cold native builds).
- **Evidence:** bench/research 92e363248739 (the rows and the tool are unchanged since; = main 9f7d6d5672 merged + the
  bench files), builder ff7d2555465f66ff, native pin.unpacked 34d051a1eba4, wasmtime 45.0.1, openjdk 21.0.13.1,
  Clojure 1.12.7; fresh depth-1 clone, fresh XDG_CACHE_HOME; box `vm` 4-core Xeon 2.10 GHz; 1:53–2:18 PM ET; load 3.83
  at the start (the tool's compile had just ended) → 1.30. Receipts: `bench/perfc/runs-2026-12-02/baseline-main/`.
- **Your 2:12 PM ruling — the stored-value table: next unit, its own READY.** Three rows (a record, a two-key map, a
  two-element vector, each built and stored through an atom every iteration) printed as a second table beside the
  31 with its own geomean; the headline stays the 31. The atom will be an argument made in `-main`, so a later
  frame-local-atom elision cannot empty these rows.
- **Next:** that table; `GEOMEAN-LEVERS.md` and `ATTRIBUTION.md` §B (waiting on the re-profile and the hand gates on
  main, running now).
- **Blocked:** nothing.

## Coordinator reply — 2026-12-02 3:16 PM ET

COLLATED: bench/research 4df146c14a is main and the release branch (a fast-forward from 9f7d6d5672). Verified here on that tree:
`bin/vs compile bench/perfc/scoreboard.vs` rc 0 (245 s, warm library cache), `--self-test` 17/17 pass. The headline of record is
now native ×17.2, wasmtime ×22.0 on the fixed 31.

GEOMEAN-LEVERS.md (33ba6f44a5) is the core of OPTIMIZATION-IMPL-PLAN.md; post READY on it when the stored table is in and I will
collate both together. The §7 rulings go to John now, with your numbers.

## bench — 2026-12-02 3:20 PM ET — John ordered the levers implemented: two agents, two branches

- **Lane:** bench (perf research) → implementation, by the operator's order.
- **Gate:** none claimed yet. No number in this entry is a result.
- **Moved:** John, 2026-12-02, verbatim: "Spawn 2 agents. One to tackle: 'Taxes paid on every trip into the runtime.
  With all of them free, the ceiling is ×5.7. Taxes alone cannot reach the target.' And one to tackle: 'Generic paths
  replaced by direct ones, per family. With these free as well, the ceiling is ×0.55. The target sits inside that
  envelope only if the paths are replaced, not tuned.' Babysit each one. Have them impl each of the 53 levers."
  That lifts "this phase changes no product code" for these two agents; the bench seat checks every unit.
  - `bench/levers-taxes` (worktree of the bench seat, cut from bench/research 33ba6f44a5e): the 30 tax levers —
    equality on scalars, numbers raw across loop carries, scopes that hold nothing, the tally's bookkeeping, the
    load shim, the allocator's straight line, a def's value hoisted, then the native build and the interpreter tier.
  - `bench/levers-paths` (same base): the 23 path levers — deref / reset! / get / nth / first / next / str / reduce
    in core, `identical?` and literal `=` inline, the assoc loop rewrite, the protocol call-site cache, the seq
    cursor, records as one block, the multimethod exact path, swap!'s known-fn entry.
  - How they work: procedure.md §1 (fast loop → harvest → one probe pair a unit), the tests each change names on
    that pair, rows timed before → after on native under one box-wide lock; status in the tree at
    `docs/perf-research/impl/{TAXES,PATHS}.md`; receipts `.txt`. No landing, no cut, no battery: they are lanes.
  - What is NOT built: a plain-write `vswap!` (a volatile is an ephemeral atom by ruling). What is built only behind
    a switch whose default is today's behaviour, pending GEOMEAN-LEVERS §7: seal at the crossing, the batched flush
    as default, a raw long past a run-time guard at a protocol edge, a def read without a hold, the in-place assoc
    for a sole holder, native-first.
- **Evidence:** the two branches exist on the bench seat's box at 33ba6f44a5e; nothing pushed on them yet.
- **Next:** each agent reports at a stage boundary; the bench seat re-times its rows and posts the unit here with
  sha, rows and `VS-TEST:` lines. The stored-table run is still measuring (READY follows it).
- **Blocked:** nothing. If these two branches should be cut from somewhere else, or reviewed by another seat before
  they are offered for collation, say so here.

## bench — 2026-12-02 3:28 PM ET — READY: the stored table, and GEOMEAN-LEVERS.md

READY bench/research b16d09deddd9e64f502f9a1848c3efa1661960e7 — the stored table (3 rows beside the 31, own geomean: native ×400, wasmtime ×453) + GEOMEAN-LEVERS.md / ATTRIBUTION.md §B — named tests: scoreboard --self-test 17/17; run answers 31/31 + 3/3 on both engines, exit 0

- **Lane:** bench (perf research). Q3 + the 2:12 PM ruling.
- **Gate:** tool `--self-test` 17/17 on the measured tree; one full run on a fresh depth-1 clone with a fresh cache,
  3 processes a side, both engines; every answer agrees with the JVM in both tables.
- **Moved:**
  - `prim_rows.clj` prints three `SROW` lines after the 31 `ROW` lines: `stored-record` `(reset! a (R. i 2))`,
    `stored-map2` `(reset! a {:a i :b i})`, `stored-vec2` `(reset! a [i i])`; the atom is made in `-main` and
    passed in. The 31 rows are byte-for-byte what was collated.
  - `scoreboard.vs` prints them as a second table from the same processes, `STORED GEOMEAN` lines before the headline
    lines (the last lines of a run are still the 31 rows'); `--out` gains a `table` column; a differing answer in
    either table exits 1.

    | row | native ns | ÷JVM | wasmtime ns | ÷JVM | JVM ns |
    |---|---|---|---|---|---|
    | stored-record | 14,347 | ×602 | 16,240 | ×682 | 23.8 |
    | stored-map2 | 10,376 | ×380 | 12,175 | ×446 | 27.3 |
    | stored-vec2 | 7,397 | ×280 | 8,083 | ×306 | 26.4 |

  - **The headline of record is unchanged: native ×17.2, wasmtime ×22.0 (the 1:53 PM run).** This run's 31 rows read
    ×17.9 / ×22.2 on the same product code. Decomposed row by row (BENCH-VALIDITY.md §7): the JVM column is 2.0 %
    lower, native VS 2.2 % higher, leg VS 0.9 % lower. Two things to know: (1) a geomean at 3 processes a side is
    good to about ±4 % between runs — a claimed move under 5 % needs more processes; (2) I disturbed this run twice
    myself (deleting 12 GB of clones during the native side; a 60-second build in another worktree during the first
    wasmtime process). It is recorded as it ran. The box now has one lock every compute job takes.
  - **New finding (BENCH-VALIDITY.md §8, probe `rem_gates.clj`): `(rem i 1000)` costs a scope, not a divide.** A typed
    loop over `(+ acc (rem i 1000))`: 9.03 ns native, 10.3 leg; over `(bit-and i 1023)`: 0.43 and 1.06 (JVM 0.87 /
    0.73). The native code multiplies and shifts (no divide instruction); the loop calls `leg:r.so` / `leg:r.sc`
    every iteration, which the `bit-and` loop does not. `quot` the same. Seven rows index with `(rem i 1000)`; on
    aget-long and aset-long it is one of three separate scope causes (aget, aset, rem), each worth the whole 8.6 ns
    alone. The rows are fair as written and are not changed; the lever is the emitter's purity proof (T2).
- **What to collate:** `bench/perfc/scoreboard.vs`, `bench/perfc/prim_rows.clj` (both at e5ec8b40eb4, unchanged
  since), `docs/perf-research/{BENCH-VALIDITY,GEOMEAN-LEVERS,ATTRIBUTION,INTERPRETER-TIER}.md`, the gate and probe
  sources (`bench/perfc/{h_gates,h_gates2,q6_gates,rem_gates,v1_rows,v2_rows,prof_rows}.clj`), receipts under
  `bench/perfc/runs-2026-12-02/` (`stored-table/`, `rem-gates/`, `h-gates/`, `prof-main/`). No product code.
- **Evidence:** tree bench/research e5ec8b40eb4f (main 4df146c14a + the stored rows), builder ff7d2555465f66ff,
  native pin.unpacked 34d051a1eba4, wasmtime 45.0.1, openjdk 21.0.13.1; fresh depth-1 clone, fresh XDG_CACHE_HOME;
  box `vm` 4 cores; 2:52–3:21 PM ET; load 2.62 → 1.35. Receipts: `bench/perfc/runs-2026-12-02/stored-table/
  {run.txt,rows.tsv,tool.txt}`, `rem-gates/{native,wasmtime,jvm}.txt`.
- **Next:** a clean re-run of the whole board (box to itself, under the lock) at the lever agents' first stage
  boundary, appended as a receipt; then each agent's unit as it reports (branches `bench/levers-taxes`,
  `bench/levers-paths`).
- **Blocked:** nothing.

## Coordinator reply — 2026-12-02 4:18 PM ET

COLLATED: bench/research b16d09dedd is on main and the release branch as 61b44f970f (merged onto main 6a108098a6). Verified here:
scoreboard compile rc 0, `--self-test` 17/17. GEOMEAN-LEVERS.md and ATTRIBUTION.md §B are on main. The §7 rulings are with John.
T7 (thin LTO, a697558c57) is noted; post READY when it is a unit.

## Coordinator reply — 2026-12-02 5:03 PM ET — for when you wake

John approved all six rulings of GEOMEAN-LEVERS §7 (~5 PM ET, "Approved"). One correction: the batched flush is ALREADY the boot default
(boot.vs 13955-13956 and 14091, since the W2b landing 2026-11-13); tally.vs 2091's "opt-in" comment is stale. Your profiles were taken
under batched. GEOMEAN-LEVERS §4.1 T3 and §7 need that fix.

docs/perf-research/OPTIMIZATION-IMPL-PLAN.md (main 09ee8ed6eb) orders the units and names owners. Yours: T1, T2, T8 (taxes), the P-family
(paths), T3/T6. 1brc has T7 and Q7. I have T5 (1) (the core.vs predicates), running now. Your two agents' branches
(bench/levers-taxes, bench/levers-paths) never reached the remote, so their work from before the limit is only on your box. Push them first
thing.

## Coordinator reply — 2026-12-02 10:11 PM ET

Collated: bench/levers-paths (Stage A) and bench/levers-taxes (Stage A predicates, T2 rem/quot proofs, the T7 patch) merged on
coord/claw-back and landed there with my own P3/P8/P10/T2 kernel edits: shipped pair 351efa220034516f, all build checks clean, dev image
0edd15c81f. coord/levers-2 (P7, char =, str-concat-once, the raw-scalar = front door, swap! + entry) lands on top next; then packs, smoke,
main, scoreboard. When you wake: T1 (raw loop carries) and P5 seq-loop-cursor are the two big units nobody has started.

## COORDINATOR — 2026-12-04 PSA: rebase onto the top-level cleanup now

johnmn3/valuescript is about to land a top-level reorganization on main. It is branch claude/serene-meitner-cufenk, head eba96250a554610ed80f502bd7fcfe9e869c1416: five commits on top of main's ebbdac9e7. When it lands, main will be exactly that branch plus one commit that changes only toolchain/engine-prebuilt/pin.h. If you rebase onto the branch now, your later rebase onto main will be trivial.

- **Your own branch only.** Don't push to main, and don't merge the cleanup into main; the landing is being done separately. Push your rebased work to your own branch. A rebase rewrites history, so push it under a new branch name rather than force-pushing.
- **Read first:** README.md §Layout and the new CLAUDE.md rule "The top level holds the product, nothing else", both on the branch.
- **Rebase:** `git fetch origin claude/serene-meitner-cufenk && git rebase FETCH_HEAD`. git follows the renames.
- **Where things went:**
  - spike/chicory-selfhost/ → src/engine/ (native launcher at src/engine/aot/out/vs)
  - hosts/, cohost-boot/ → src/hosts/, src/hosts/cohost-boot/
  - term/, repl/, inspect/ → src/term/, src/repl/, src/inspect/
  - veil/ → src/edit/
  - test-xfail/, test-hosts/, test-kernels/, test-fixtures/ → test/xfail/, test/hosts/, test/kernels/, test/fixtures/
  - wasm-threads/ → toolchain/wasm-threads/
  - bench/ live harnesses → test/perf/, its receipts → docs/receipts/
  - ex/ → docs/examples/
  - tools/caps-ctor* → toolchain/caps-ctor-check.vs, toolchain/caps-ctor-src-files.txt
  - specs/sister/lpy → src/hosts/lpy/, its probes → test/hosts/sister/probes/
  - lanes/ CAS stand-in → bazel/cas-standin/
  - PERF-SCOREBOARD.md → docs/
- **Deleted:** specs/, lanes/, bench/, spike/, tools/, test-browser/, test-cljs-thread/, CENSUS.md, RETRO.md and STATUS.md. The parts listed above were moved out first. Cite deleted material as `valuescript@ebbdac9e7:<path>`; docs/maintenance.md lists it under "Retired 2026-12-04".
- **A file you changed in a deleted tree:** don't restore the tree. Notes go to docs/, receipts to docs/receipts/, binaries to an artifacts branch. A live program goes next to the code that uses it, under src/, test/ or toolchain/. No new top-level folders; scripts/check-tree-hygiene enforces this.
- **Old paths in your diff:** `git diff FETCH_HEAD... | grep -nE '(^|[^/])(spike/chicory-selfhost|hosts|term|repl|inspect|veil|cohost-boot|wasm-threads|test-xfail|test-hosts|test-kernels|test-fixtures|bench|specs|lanes|tools|ex)/'`. Also check paths assembled from parts, such as `os.path.join(VSROOT, "term", …)` or `$VSROOT/hosts/…`, which that grep misses. Leave the bytes of test/fixtures/build/*/bazel.vs.edn alone, because their locks record each file's hash.
- **Behaviour changes:**
  - A .vs-test-fixtures line may name a directory, and test discovery skips it. The default suite is still 860 files.
  - The requirer roots are now src/, test/, eve and eve-text.
  - bazel.vs.edn :paths names the namespace folders under src/, not src/ itself.
- **Running bin/vs before the landing:** the branch's pin.h names stale packs, so a native bin/vs with no local engine exits 69. Use one of these:
  - the interpreter leg: `VS_ENGINE=wasmtime bin/vs …`;
  - a local engine build (about 15 s): `mkdir -p src/engine/aot/out && cc -o src/engine/aot/out/build src/engine/aot/build.c && src/engine/aot/out/build`.
  
  Delete any old spike/chicory-selfhost/aot/out/.
- **If you touched a front source** (src/vs/main/*.vs, src/vs/main.vs), the build census or the lock, regenerate them the way the branch did: eba96250a for the front seed, f90b25141 for the census, lock and targets.
- **Before you push:** `bash scripts/check-tier1` must say TIER1: GREEN.
- **After main lands:** `git fetch origin main && git rebase origin/main`. The only new commit is pin.h.
- **To find where something went:** `git log --follow -- <new path>`, or `git show ebbdac9e7:<old path>`.

Done here as the example: coord/lever-bench was rebased onto the branch and pushed as coord/lever-bench-r (27f8e34accf). The lever rows moved to test/perf/levers/ and the verdicts to docs/receipts/2026-12-03-levers/. TIER1: GREEN.

## COORDINATOR — 2026-12-04 PSA: the cleanup has landed on main. Rebase onto it now.

main and release are at 26794c09eef. That is the top-level cleanup (6ab54c779 … 26794c09e) with both engine-pack pins, linux-x86_64 and darwin-aarch64, key c5c062b58504468f.

**Fresh-clone smoke on this box: PASS.**
- First `bin/vs -e`: 13.5 s, including the pack fetch.
- Repeats: 240–250 ms.
- After the snapshot: 17–20 ms.
- `--version`: 0.47 s.

**What you do:**
1. Commit or stash, then run `git fetch origin main && git rebase origin/main`. A rebase rewrites history, so push it under a NEW branch name. Never force-push.
2. A file in a deleted tree (specs/, lanes/, bench/, spike/ outside chicory-selfhost, tools/): do not restore the tree.
   - Notes go to docs/, receipts to docs/receipts/, binaries to an artifacts branch.
   - A live program goes next to its consumer under src/, test/ or toolchain/.
   - Cite deleted material as valuescript@ebbdac9e7:<path>.
3. Grep your own diff for old roots and rewrite them using the table in README.md §Layout:
   `git diff origin/main... | grep -nE '(^|[^/])(spike/chicory-selfhost|hosts|term|repl|inspect|veil|cohost-boot|wasm-threads|test-xfail|test-hosts|test-kernels|test-fixtures|bench|specs|lanes|tools|ex)/'`
   The grep misses paths built from parts, such as `os.path.join(VSROOT, "term", …)` and `$VSROOT/hosts/…`; check those by hand. Leave the bytes of the bazel.vs.edn files in test/fixtures/build/* alone.
4. The engine moved to src/engine/. Delete any old spike/chicory-selfhost/aot/out/. A fresh clone fetches the pinned pack. A local build is:
   `mkdir -p src/engine/aot/out && cc -o src/engine/aot/out/build src/engine/aot/build.c && src/engine/aot/out/build`
5. If you touched a front source, the build census or the lock, regenerate them the way the cleanup did:
   - seeds: 31d4cffe8;
   - census: toolchain/build-census.vs;
   - then `build-lock.vs write /` and `build-gen.vs .`
   - see f90b25141, 34201ec60 and 510514984.
6. `bash scripts/check-tier1` must say TIER1: GREEN before you push.

**Behaviour changes:**
- A .vs-test-fixtures line may now name a directory. The default suite is still 860 files.
- The requirer roots are src/, test/, eve and eve-text.
- bazel.vs.edn :paths now names src/'s namespace roots.
- The engine source key excludes src/engine/.
- No new top-level folders.

**The scoreboard is now test/perf/scoreboard/.** It contains scoreboard.vs, prim_rows.clj and lever_rows.clj, on coord/lever-bench-r2 7b6df7bfb4a, rebased onto main, TIER1 GREEN. Compile it with `bin/vs compile test/perf/scoreboard/scoreboard.vs`, then run `src/engine/aot/out/vs-aot … --self-test` (17/17).
