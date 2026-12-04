# Where the time goes — research plan for the geomean benches

Commissioned by John, 2026-12-02 ~11:15 AM ET: *"Put together a research plan. We need to put together a research party
to go do a formal analysis of where all the time is going across our geomean tests and that research effort will go
towards creating an optimization impl plan."*

**Output of this research:** one document, `docs/perf-research/OPTIMIZATION-IMPL-PLAN.md`, that orders the work which
takes the scoreboard's geomean down. Every item in it must carry the rows it moves, by a measured amount, and a receipt.
This phase writes no product fixes. A probe or a hand-written gate to measure a hypothesis is allowed, and expected.

## CORRECTIONS (2026-12-02 ~1 PM ET) — read before §0

The bench seat re-measured §0 (main 82d7f54737, fresh clone and cache, one untimed warm-up per engine so the native
program is compiled before timing, 3 processes a side, all 31 answers agree on both engines; receipts
`bench/perfc/runs-2026-12-02/baseline/` on the bench seat's branch). Three of the coordinator's §0 claims were wrong:

1. **§0.2 measured the interpreter, not compiled native code.** The coordinator ran `bin/vs run` once on a cold cache,
   so the native rows were the fallback evaluator while the native build ran in the background. Discriminator: the
   native long-add row reads 0.373 ns once compiled, against 27.2 ns in §0.2. Compiled native code is at or better than
   the JVM: long-add ×0.74, defn-call-long ×0.10, closure-call ×0.02, the double rows ×1.0. **"Native is 10–23× slower"
   is withdrawn.** The real finding is that a cold run executes interpreted, at about 20× slower: see Q7.
2. **Three rows do no work on VS**: kw-lookup, alloc-vec2 and alloc-map2 (0.007 ns an operation). VS's own compiler folds
   the constant literal on both engines, and native C then removes the empty loop. With the value carried to the next
   iteration they cost 751 / 2,107 / 8,188 ns on native: among the worst rows, not the best. The JVM's escape analysis
   erased the same allocations. Fair ratios: ×131, ×671, ×62. So every geomean below that includes these rows is
   flattered: §0.1's ×17.7 (30 rows) included them.
3. **The walk rows are per element**, not per 1,000-element walk as Q6 said: list-walk costs ~5.8 µs a first/next step,
   and `(seq v)` on a 1,000-element vector costs 64 µs.

The baseline that stands (main 82d7f54737, before the views landed):

| engine | geomean, all 31 rows | without the 3 no-work rows |
|---|---|---|
| native (compiled, what users run once warm) | ×8.1 | **×20.1** |
| wasmtime leg | ×15.7 | **×24.7** |

Also from the bench seat: the JVM needs n = 1,000,000 for steady state (every row function reaches C2); kw-eq's JVM side
(0.16 ns) is constant-folded, and the fair version passes the keyword as an argument. Every trip into the runtime costs
hundreds of ns whatever it does (deref 915 ns, char compare 233 ns, against a 0.47 ns defn call). The first perf
attribution: scope close is 41% of a deref, and the kernel's loads go through a per-word check that blocks inlining.

**After the views landed (coordinator, main 87094f05d3, pair ff7d2555465f66ff, wasmtime leg, same box and command as
§0.1, 3 processes a side, 31/31 answers agree, 12:43 PM ET).** The tool prints ×7.1 over 31 rows. That figure is NOT
the result:

| row set (the 30 rows both runs share) | before (f9f7478b2d) | after (87094f05d3) |
|---|---|---|
| all 30 | ×18.1 | ×8.3 |
| without the 3 no-work rows | ×29.4 | ×12.4 |
| also without the 3 rows that now read like an empty loop | ×26.9 | **×21.2** |

record-new (10,692 → 1.0 ns), record-field (801 → 0.8 ns) and lazy-map-reduce (12.5 → 1.4 ns) now cost what an empty
counting loop costs on the leg (0.8–0.9 ns). That is the signature of the three no-work rows. The views may legitimately
remove the allocation (as the JVM's escape analysis does), or the rows may have stopped doing their work. This is unknown
until the carry-forward versions of these rows run (the bench seat's method). The one big move that is plausibly real
is vec-reduce, 1,172 → 19.6 ns. protocol-mono reads slower (1,295 → 2,170 ns), but its spread overlaps.

**Q7 — interpreted mode must be a fallback that hotspots (John, 12-02).** A program run cold executes in the
interpreter (~20× slower than its compiled form) until the native build finishes. Measure when the interpreter runs,
for how long, and whether hot code is moved to native just in time; the impl plan must make the interpreter a short,
self-ending fallback.

**The target (John, 12-02):** take the geomean from ×8.1 to ×0.81 and below, a 10–100× reduction across the board. The
impl plan is judged against the 28-row column on both engines, measured on fixed rows.

## 0. What is already known (measured 2026-12-02, main 1609afb5d2, this coordinator's box: 4 cores, Xeon 2.3 GHz)

> §0 is partly superseded: see CORRECTIONS above. §0.2's native column is interpreter time, not compiled code.

### 0.1 The scoreboard today

Command (test/perf/scoreboard/scoreboard.vs header): VS on the wasmtime leg, one thread, n = 100,000; JVM Clojure 1.12 on
openjdk 21, n = 1,000,000; three processes a side; 31 rows of `test/perf/scoreboard/prim_rows.clj`. Tree f9f7478b2d, builder
fa6ad04c38609363.

- **Geomean VS÷JVM ×17.7 over 30 rows.** The 31st row was lost: the tool crashed with "not a character" on its
  table (the `%.1f` formatting defect Perf-C found on 12-01; its fix is not on main).
- The last full reading on the same pair (Perf-C, 12-01) was ×16.1.
- Every answer agreed (VS = JVM).

Worst rows (VS÷JVM):

| row | ratio | row | ratio |
|---|---|---|---|
| record-new | ×1,584 | record-field | ×253 |
| char-scan | ×895 | atom-swap | ×215 |
| multimethod-call | ×776 | vec-reduce | ×205 |
| list-walk | ×731 | protocol-bi | ×198 |
| vec-assoc | ×477 | map-get-int | ×125 |
| protocol-mono | ×443 | kw-eq | ×88 |
| vec-seq-walk | ×302 | vec-nth | ×70 |

At or better than JVM: long-add, the double rows, lazy-map-reduce, defn and closure calls, small vector and map
allocation, and kw-lookup.

### 0.2 The engine users get is not the engine the scoreboard measures

`bin/vs run test/perf/scoreboard/prim_rows.clj 100000`, one process each, on a fresh depth-1 clone of main 1609afb5d2. Times in
ns per operation:

| row | wasmtime leg | native engine (prebuilt, the product path) | native ÷ wasmtime |
|---|---|---|---|
| long-add | 1.6 | 27.2 | ×17 slower |
| defn-call-long | 2.4 | 25.6 | ×11 slower |
| double-add | 1.1 | 22.9 | ×21 slower |
| protocol-mono | 1,504 | 34,807 | ×23 slower |
| atom-swap | 5,589 | 5,405 | ≈ |
| multimethod-call | 14,237 | 13,783 | ≈ |
| list-walk | 5,169 | 4,918 | ≈ |
| record-new | 13,440 | 9,777 | ×1.4 faster |
| alloc-map2 · alloc-vec2 · kw-lookup | 1.5 · 1.7 · 0.8 | 0.0 · 0.0 · 0.0 | suspicious |

Three findings follow:

1. The runtime-heavy rows cost the same on both engines. The time is in the runtime's operations, not in the backend,
   which agrees with `docs/wave8-perf/PLAN.md` §1.1.
2. On the native engine, plain compiled code (arithmetic, defn calls, a monomorphic protocol call) is 10–23× slower
   than on wasmtime. Users run native, and nobody has measured it.
3. Three native rows read 0.0 ns. Either the work was eliminated or the clock cannot resolve it; the bench must prove
   it measures what it names.

### 0.3 The mechanisms Perf-C already measured (`docs/wave8-perf/PLAN.md` §2, stack samples, 11-30)

- **M1** the scope close on every call and iteration (60% of a protocol call).
- **M2** SHA-256 sealing at construction (32% of a map assoc).
- **M3** the reader's guard on every kernel read (135–150 ns per read).
- **M4** numbers at 65,536 and up, and doubles outside typed loops, become allocated blocks.
- **M5** generic paths where the JVM has one load or one compare.
- **M6** interop numbers leave the fast path.
- **M7** the boxed parallel reduce (fixed).
- **M8** page-expensive, state-dependent allocation.

Planned moves P0–P5 in the same document; P3a, P4 and P5 each wait on a ruling from John.

### 0.4 Built, measured, NOT on main

| branch | what Perf-C measured | why it isn't on main |
|---|---|---|
| perfc/doseq-cursor, perfc/vec-cursor (the cursor stack) | geomean ×16.1 → ×13.1 | never landed |
| perfc/view-type (in-flight view) | ×16.1 → ×7.9 with the cursor stack; record-field ×252 → ×0.3 | READY 12-01 1:42 PM; needs main merged, its pair byform-landed, and a matching engine pack |
| perfc/view-door-land | allocations in its let-loop bench 15,913 → 2 per 1,000 | READY 12-01 8:33 PM; 203 commits behind main, no pair |
| perfc/unshared-atom | museum atom_counter 15,976 → 12.2 ns | source only |
| perfc/records-vs | records tools 82.7 s → 38.5 s (the build, not the scoreboard) | on main 12-02, then its tree was restored away: the front changed with no engine pack |

The measured ×7.9 is the first number the research must reproduce on today's tree. Part of the gap may be a landing
problem, not a research problem.

## 1. Questions the research answers

Each question has an owner, a method and a deliverable. A deliverable without receipts (the command, the tree sha,
the box, the numbers) does not count.

**Q1 — Per-row attribution, on both engines.** For each of the 31 rows, where do its nanoseconds go? Buckets:
- M1 scope close and tally;
- M2 seal;
- M3 guard;
- M4 boxing and allocation of numbers;
- M5 generic dispatch, values-equal and get chains;
- M8 allocation and pages;
- interop;
- call/return overhead;
- the loop itself;
- other (named).

Method:
- Native engine: `perf record -g` (native frames carry names: check that the modules are symbolized first) and
  callgrind instruction counts, the way 1brc measured `vs -e` (46.4M → 21.5M).
- wasmtime: `--profile=perfmap` as in PLAN.md §2.
- At least 200 samples a row, and both engines for every row.

Deliverable: `ATTRIBUTION.md`, a 31-row × bucket table in ns and %, plus the top 10 functions per row.

**Q2 — Why native is 10–23× slower on compiled code.** Candidates to confirm or kill, each with a receipt:
- the C optimization level of the prebuilt packs;
- a per-call trampoline or indirect call in native modules;
- epoch/interrupt or stack checks per iteration;
- a per-call boundary crossing between the engine and a module (`dlopen`ed .so vs inlined);
- how the clang.wasm-built objects differ from host-cc-built ones.

Also why protocol-mono is 34.8 µs native against 1.5 µs. Deliverable: `NATIVE-GAP.md` with the cause per row, a hand
gate showing the fix's effect, and the expected native geomean.

**Q3 — The bench must measure what it claims.** Check:
- the 0.0 ns native rows, and whether the work is dead-code-eliminated (VS and JVM);
- the JVM at n = 1,000,000 against VS at n = 100,000: warm-up and the JIT tier reached, and whether JVM escape
  analysis erases the allocations in alloc-map2 and alloc-vec2;
- spread across processes, and the box's load during runs.

Fix the scoreboard's format crash, and add a `--engine native|wasmtime` switch so the product path is scored.
Deliverable: a scoreboard that prints both engines' geomeans, and `BENCH-VALIDITY.md` (per row: valid, needs a
consumer, or the JVM side is unfair, and why).

**Q4 — Re-measure every unlanded branch on today's tree.** For §0.4, build each branch's probe pair on main 1609afb5d2
merged, and score it on both engines. Separate "already built, needs landing" from "still to build". Deliverable:
`UNLANDED.md`, a table of branch → rows moved → geomean delta → what blocks landing (pair, pack, conflict, a ruling).

**Q5 — Mechanism costs, bounded.** For M1–M5 and M8, the cost on this tree as a share of each row's time (from Q1).
Also the best achievable ns per row if the mechanism were free, measured by a hand gate or a probe, never estimated.
Name what each of P3a, P4 and P5 would buy in geomean terms, so John's rulings are made on numbers. Deliverable:
`MECHANISMS.md`.

**Q6 — Rows nothing in PLAN.md covers.** char-scan (`.charAt` interop at 1.2 µs a character), kw-eq (21.6 ns for an
interned keyword compare), list-walk and vec-seq-walk (first/next, priced per element: see CORRECTIONS 3), and
atom-swap: map each to a mechanism, or name a new one. Deliverable: a section in `ATTRIBUTION.md`.

## 2. The party

| seat | owns | why |
|---|---|---|
| Perf-C | Q1 wasmtime side, Q4, Q5 | wrote PLAN.md and every unlanded branch |
| 1brc (Claude) | Q2 and Q1's native side | built the native engine, the packs and the callgrind method |
| a new Claude seat, "bench" | Q3, Q6 | independent of the code under test |
| coordinator | the impl plan's assembly, landing of whatever Q4 finds ready, receipts check | release manager |

The grok seats return Saturday night. compiled-hosts, which knows ModC and the C emitter, is a natural second seat on Q2
once it's back.

## 3. Rules for the research

- Every number names its tree sha, its engine, the box (cores, load before and after) and the command. Three
  processes, median of medians, as the scoreboard does. One heavy job on a box at a time.
- Measure on a fresh clone of the pinned tree, never a working copy with stale caches. Delete clones after use: a full
  disk wrecked a smoke on 12-02.
- No estimates without a basis (CLAUDE.md rule 19): an expected gain comes from a hand gate or a probe pair, or it is
  written "unknown until measured".
- Research builds no product change. A probe pair for a measurement is fine; no landing comes out of this phase except
  Q4's already-built branches, through the normal READY path.
- Findings that contradict PLAN.md are corrections; bank them with the discriminator.

## 4. The impl plan this produces (shape, fixed now so the research feeds it)

`OPTIMIZATION-IMPL-PLAN.md`, one entry per unit:

- **unit**: what changes, and in which layer (eve, vs.base kernel, emitter, native engine, bench);
- **rows it moves**, before → after, measured by its hand gate;
- **geomean delta** on both engines;
- **depends on**: other units, and any ruling John must make (named with the numbers from Q5);
- **bar**: the gate line that says it is done;
- **owner**.

Ordered by geomean delta per unit of work, with "land what is already built" (Q4) first.

## 5. Checkpoints

1. Q3's scoreboard fixed, and both engines' geomeans on main: the baseline.
2. Q4's table: what landing alone buys.
3. Q1 and Q2 attribution tables.
4. Q5 bounds, and the decisions put to John with numbers.
5. The impl plan.

Each checkpoint is posted to the poster's mailbox with READY or a receipt; the coordinator relays to John.
