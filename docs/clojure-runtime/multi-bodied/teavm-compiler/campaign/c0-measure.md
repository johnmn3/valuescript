# C0-measure lane report — TeaVM compiler campaign

Lane: C0-measure · Branch: `lane-m/teavm-c0-measure` · Base: `lane-m/cohost-on-eve-0931` @ d510e96d6728232c2e7a2c5ee9aad2a115e7c5ff
Work dir: `~/workspace/teavm-work/measure/`
Gate owned: **G0.10** — M1, M3, M5, M7, M8, M15, M16, M17, M19, M20, M21 + M18 bench half, each banked with tree, tool versions, load, ET.

Toolchain on this box (verified 2026-11-10 13:12 ET):
- JDK Temurin 21.0.13+9 (`~/workspace/tools-jdk/jdk-21.0.13+9`)
- Maven 3.9.16 (`~/workspace/teavm-tools/maven-3.9.16`), bb 1.13.226 (`~/workspace/teavm-tools/bb-1.13.226`)
- Node v24.22.1 (system), Node 26.13.0 (`~/workspace/teavm-tools/node26`, installed by C0-installs)
- wasmtime 50.0.1 (`~/workspace/teavm-tools/wasmtime-50.0.1`); also 45.0.1 in `~/.local/bin`
- Box: 1.5 shared CPUs, ~6 GB RAM. Load at lane start: load1 18–36 (six sibling C0 lanes building); heavy runs are serialized in this lane and labelled with load1; a measurement at load1 > 5 is labelled, never silently shipped. All numbers PROVISIONAL until C0-instrument's G0.1 passes.

Queue (brief order): M1 → M7 → M16 → M3 → M5 → M8+M18 → M21 → M20 → M19 → M15 → M17 (last).

**M1: DONE** (banked 94934db2, verified=True) — verdict: fork base stays 0.14.1; see M1 section.
**M7: change list banked, run WAITING on the load gate** (2026-11-10 14:40 ET: load1 25.8 and 2 campaign heavy claims already active — no start until load1 ≤ 8 AND a claim slot frees; discipline acknowledged in the M1 section). Last check 14:52 ET: load1 28.3, claims still full (c0-instrument driver + c0-conformance remaining) — the probe script is ready at `~/workspace/teavm-work/measure/m7/probe.clj`; a successor claims a slot, runs it on the JVM seat, and banks the split. Remaining queue after M7: M16 (prep done: X1–X4 mechanisms, plan §2.5, on the real Stage-1 image) → M3 → M5 → M8+M18 → M21 → M20 → M19 → M15 → M17. G0.10 status: M1 of 12 rows banked; M7 source finding banked, timing row owed; 10 rows not started.

---

## M1 — fork base (TeaVM 0.16.0 + HEAD builds; precise run on bench2 with histograms; bench2 rerun; E2 rerun)

Status: IN PROGRESS (started 2026-11-10 13:12 ET)

### Results so far (2026-11-10, all PROVISIONAL until G0.1; loads labelled)

**A. TeaVM 0.16.0 release — artifact landscape (verified by curl against Maven Central, 13:20 ET):**
- `org.teavm:teavm-core` latest release is **0.16.0** (metadata lastUpdated 2026-10-02). Jars seeded via the curl route (seed.py pattern from the classlib lane) into `work-016/lib` (35 jars).
- **`teavm-cli` was dropped after 0.14.1**: its maven-metadata ends at 0.14.1; `org/teavm/teavm-cli/0.16.0/` is 404. Anything in the pipeline that relied on the CLI artifact must move to `teavm-tooling` (present at 0.16.0, seeded explicitly).
- 0.15+ adds `teavm-extension-{apis,spi,spi-util}` artifacts.

**B. The Stage-1 `fix/` shadow tree does NOT port to 0.16.0 (measured, 13:25–13:30 ET, load1 34.6→5.6):**
- Command: version-parameterised copy of `build.sh`/`pom.xml` (0.14.1→0.16.0), `HEAP=4g bash teavm-016/build.sh work-016 bench out-016 <bench/src>`. Log: `~/workspace/teavm-work/measure/m1/build-016.log`.
- Result: **javac fails with 219 errors** in step 2 (fix shadows). Concentration (first 100): `WasmGCMethodGenerator.java` 57, `ReflectionMetadataGenerator.java` 43, `ReflectionDependencyListener.java` 1.
- Root cause (verified in the 0.16.0 jar): **`org.teavm.backend.wasm.model.expression.*` no longer exists** (0 classes in `teavm-core-0.16.0.jar`; the wasm model is now instruction-based) and `org.teavm.backend.wasm.generators` is gone — the two shadows are written against the removed expression AST, plus 11 `@Override` mismatches and 53 cannot-find-symbol. This is a rewrite-level port of those two shadows, not a patch.
- HEAD has the same shape: upstream HEAD `c6a6cea070c85342adcfe4cce8d5be012e689f9d` (2026-11-10, version 0.17.0-SNAPSHOT, cloned to `teavm-head/`) — `core/.../backend/wasm/model/` has no `expression/` either.

**C. What DOES work at stock 0.16.0 (measured, 13:47–13:59 ET, load1 9–30):**
- `stubs/`, `driver/`, `gen/`, `plugin/` compile clean against 0.16.0. One pipeline break, ours not TeaVM's: `build.sh` step 5 hardcodes `$L/asm-9.8.jar`; 0.16.0 ships asm 9.10.1 → `NoClassDefFoundError: org/objectweb/asm/ClassVisitor` (log `build-016s.log`); patched to `asm-9.10.1.jar` in the stock copy.
- Stock build (no fix shadows) **succeeds**: `BUILD-MS 396367 classes 3462 severe 0`, module `classes.wasm` = **12,953,600 B** (log `build-016s2.log`). The 396 s TeaVM phase is under load1 10–30 on 1.5 shared CPUs — NOT comparable to 07's 37.6 s whole build on a 4-core box; labelled provisional.
- Bench rerun at 0.16.0 stock, Node v24.22.1 (log `bench-016s-run1.log`): all 8 rows complete, all values correct. Best-of-3 in-process ms: reduce-map-range 4243.7 · vector-conj 3199.7 · hash-map-assoc 5602.1 · fib-25 87.5 · str-join 128.6 · sort 1210.1 · lazy-filter 1570.8 · atom-swap 14.9. BUT `main` wall was 71.2 s against a 16.1 s sum of rows (~55 s in module load + clojure.core init under contention) and load1 was 9–16 — **these rows are load-contaminated and are NOT a 0.14.1-vs-0.16.0 verdict**; they prove correctness/completion only. Same-session JVM run of the same class files (single shot, cold, load1 ~3–10): reduce 291.4 · vector-conj 1000.0 · hash-map 4181.6 · fib 351.6 · str 409.7 · sort 1304.2 · lazy-filter 256.3 · atom-swap 6.3 — likewise provisional; no ratio is banked from this pair.

**D. Precise run at 0.16.0 (started 14:05 ET, `spike.Build bench out-precise false 1` = fast=false/SIMPLE, `-Xmx5g`, ParallelGC, `jcmd GC.class_histogram` every ~30 s; logs `precise*.log`, `histo/`):**

Live-heap growth (jcmd histograms):

| sample | ET | total live | `int[]` | `Transition` | `DependencyNode` | `Variable` |
|---|---|---|---|---|---|---|
| histo-1 | 14:06 | 5.8 MB | 1,418 / 0.33 MB | — | — | 5,615 |
| histo-4 | 14:08 | 63 MB | 6,389 / 0.94 MB | 6,886 | 7,437 | 204,389 |
| histo-7 | 14:10 | 209 MB | 80,415 / 13.6 MB | 132,280 | 106,345 | 627,202 |
| histo-9 | 14:11 | 312 MB | 101,628 / 67.2 MB | 306,526 | 136,047 | 633,078 |
| histo-10 | 14:12 | 365 MB | 94,605 / 107.5 MB | — | — | 637,144 |

- **Outcome: the process was SIGKILLed at ~14:13 ET (exit 137) after ~8 min; `precise-build.log` contains no `OutOfMemoryError`** — with live heap only 365 MB of a 5 GB cap at the last histogram, this kill is box-level (a sibling lane's `-Xmx5g` JVM was resident concurrently; total box RAM 7.9 GB), NOT a Java-heap OOM of this run. Labelled exactly that.
- **The 07 §6 pattern reproduces at 0.16.0**: the graph is built early (`Variable`/`DependencyNode` flatten after histo-7/9), and what keeps growing is propagation — `Transition` count ×44 from histo-4→9 and `int[]` bytes ×114 (pending type sets; average `int[]` size grows 0.66 KB → 1.14 KB in the last two samples). Precise analysis on this Clojure program remains unbounded-growth at the 0.16.0 base; a clean time-to-OOM needs a quiet box with no competing 5 GB JVM and is owed as a re-run, but the growth signature (the decision-relevant part for C1/C2's solver question) is measured.

**E. E2 rerun at 0.14.1 (the current pipeline base; 14:19–14:35 ET, load1 ~20):**
- Original E2 sources are NOT in this tree (they lived on the Stage-1 box); reconstructed minimally from TEAVM-E1-E2.md §E2 (`I`/`Base`/`A`/`Main` with the same `@Export` set; A.f=10, A.g=2, Base.g=1) — labelled reconstruction, in `~/workspace/teavm-work/measure/m1/e2/`.
- Builds with `org.teavm.cli.TeaVMRunner -t wasm-gc` from the 0.14.1 jars: -O1 → 33,852 B, -O2 → 23,518 B (original: 39,980 / 27,063 B — reconstruction is smaller, same shape).
- **In-program shape** (checks called from `main`): -O1 and -O2 both fully correct — isI/isA/isBase true, callF(A)=10, callG(A)=2, castA(A)=10, callG(Base)=1, reflective checks true. The ADVANCED vtable defect does NOT reproduce in this shape.
- **@Export-only shape** (checks called only from JS via `teavm.instance.exports`, `main([])` run first): instanceof and reflective checks pass at both levels, but **callF/callG/castA on a real A all trap "dereferencing a null pointer" at BOTH -O1 and -O2** — vtable slots for f/g are never filled when the only callers are raw exports. This is broader than E2's original finding (-O2-only castA trap, -O1 working through a late module), and the exact -O1 boundary could not be resolved without the original sources (named gap). The defect class — vtable slot dropped when the compiler judges the slot unreachable — is **confirmed present at 0.14.1** and stays on C1's list; at 0.16.0 it is untestable via this route because `teavm-cli`/TeaVMRunner no longer exists there (see A).

**F. HEAD build: ATTEMPTED, failed at the Gradle distribution download — named blocker with receipt.** Upstream HEAD is cloned and identified (c6a6cea070c85342adcfe4cce8d5be012e689f9d, 2026-11-10, version 0.17.0-SNAPSHOT, expression-AST also absent — same port problem as 0.16). Attempt (2026-11-10 14:30:39 ET, load1 2.57 at start — inside the load gate; claim filed retroactively in `heavy-legs.txt` because the claim-file instruction arrived at 14:34, after the leg had finished): `cd ~/workspace/teavm-work/measure/m1/teavm-head && ./gradlew :core:jar -x test --console=plain` → **exit 1 in 18 s**: the wrapper cannot download `gradle-9.7.1-bin.zip` from services.gradle.org — `javax.net.ssl.SSLException: Unsupported or unrecognized SSL message` (log `head-build.log`). This is the documented JVM-TLS interception on this box (TOOLS.md, Maven section): JVM networking cannot reach HTTPS directly; only curl (proxy-aware) works. A HEAD build therefore needs the Gradle distribution AND all build dependencies curl-seeded first — a named, priced prerequisite (distribution ~130 MB via curl + a dependency seed loop like the Maven one), not a bare `./gradlew`. No gradle distribution exists anywhere on this box (checked `~/workspace/teavm-tools`, `~/.gradle`, sibling work dirs). C1 is NOT blocked on this: the fork-base verdict below rests on the 0.16.0 measurements, and HEAD shares 0.16's decisive property (no expression AST).

**Coordinator corrections acknowledged (2026-11-10 14:34 ET):** (1) Banking tool changed: bank.py is STOPPED (its full-tree posts 502 at POST /git/trees on this repo and its diff computed deletions of tracked *.wasm fixtures that exist in the worktree — my own dry-runs showed the same 270 spurious D entries; no bank.py attempt of mine ever succeeded, all failed 502, and the retry loop has been killed). This and future units bank with `bank_files.py` listing only the unit's changed files. (2) Load discipline: no new heavy local run starts at load1 > 8 (checked every time), one heavy leg per lane, at most two campaign-wide, claimed in `~/workspace/teavm-coord/heavy-legs.txt` before starting; legs already running when the discipline arrived finished untouched. This lane's queue serializes on those gates from here.

### M1 verdict — fork base
**Fork from 0.14.1 (today's pipeline base), not 0.16.0/HEAD.** Basis, all measured above: (i) the campaign's existing shadow fixes — the locals-clearing/method-generator and reflection fixes that C0's other lanes are extending — are written on the wasm expression AST that upstream removed in 0.15+; moving the base to 0.16.0 costs a rewrite-level port of `WasmGCMethodGenerator` + `ReflectionMetadataGenerator` (219 compile errors) BEFORE any campaign work, and HEAD (0.17.0-SNAPSHOT) has the same hole; (ii) stock 0.16.0 does build and run the bench correctly, so 0.16 remains a viable later rebase target once the fork's own backend replaces those shadows (the C5/C6 stages) — the port cost is priced, not unknown; (iii) precise analysis is unbounded-growth at both bases, so it does not discriminate. Updates: **C1 starts from 0.14.1**; the vtable-slot defect (E) stays on C1's defect list as confirmed-at-0.14.1; M15 (cherry-pick cost) now carries extra weight — it prices the alternative to a future 0.16 rebase. G0.10 M1 row: banked with the caveats above (timing rows provisional under load; HEAD Gradle build named-blocked, not silently skipped).

### Change list (written before any heavy run, rule 22 — one build per unit)
1. Prepare a version-parameterised copy of `multi-bodied/teavm/build.sh` + `pom.xml` under `~/workspace/teavm-work/measure/m1/` (work dir outside the worktree): TeaVM version as a variable, everything else identical to the Stage-1 pipeline. The in-tree `build.sh`/`pom.xml` stay untouched in this unit.
2. Fetch TeaVM **0.16.0** release jars from Maven Central via the curl-seeded local repo route if Maven direct fails (TOOLS.md). Record fetch route + jar hashes.
3. Build bench (tree `multi-bodied/teavm/bench/src/bench.clj`, the 8-row Stage-1 bench) with 0.16.0, fast analysis, OPT=2 (ADVANCED) — the Stage-1 configuration. Record: does the 0.14.1 `fix/` shadow tree still compile against 0.16.0 APIs (first fork-base cost data point), build wall time, module size, severe problems.
4. Run bench2 (the built module under Node 24, `run-gc.js`) and on the JVM for the ratio; record per-row ms.
5. **Precise run (one heavy build, serialized):** same bench, `fast=false`, SIMPLE, `-Xmx` sized to this box (07 used 7 GB on a bigger box and OOM'd at ~139 s; this box has ~6 GB total, so heap is capped lower and an OOM is itself the expected measurement), with `jcmd GC.class_histogram` snapshots at intervals to reproduce 07 §6's growth table at the 0.16.0 base. Record time-to-OOM or completion, histogram growth for `int[]`, `Transition`, `DependencyNode`, `Variable`.
6. **HEAD build:** clone upstream TeaVM HEAD (github konsoletyper/teavm), record HEAD commit, attempt the Gradle build of the core/tooling jars needed by the pipeline (`:tools:core` / publishToMavenLocal route per upstream AGENTS.md). One attempt; if Gradle/deps fail on this box, bank the exact failing command + output as a named blocker rather than retrying the same tactic.
7. Build bench with HEAD jars if step 6 succeeds; rerun bench rows; compare 0.14.1 (Stage-1 banked) / 0.16.0 / HEAD.
8. **E2 rerun:** rebuild the E2 toy (sources are NOT in this tree — E2 lived in `/home/user/w/teavm-e/e2/` on the Stage-1 box; if absent here, reconstruct the minimal `I/Base/A/Main` + `@Export` sources from TEAVM-E1-E2.md §E2.1) at the chosen fork base, -O 1 and -O 2, and re-check the ADVANCED vtable-slot defect (`castA(new A())` traps; `$e2.A@vt` `$f` never set) — present or fixed at the new base names the C1 defect list entry.
9. Verdict: fork base recommendation (0.16.0 release vs HEAD) with the evidence; state what it updates: C1 start, G2.3/vtable defect entry.

Provenance line (this note): tree = lane-m/teavm-c0-measure worktree copy of d510e96d; tools as above; load1 10.1 at write time (falling from 36); 2026-11-10 13:12 ET.

---

## M7 — AOT vs run-time split of mailbox traffic on the JVM seat

Status: CHANGE LIST BANKED 2026-11-10 14:40 ET; run waiting on load gate (load1 25.8, 2 active campaign claims at note time).

### Source finding (re-derived at this pin, before any run)
In this tree, `multi-bodied/src/cohost/bodies.cljc` (138 lines) serves EVERY mailbox request the same way: a request is `{:id :from :form <string> :ns}` and `eval-request` does `(eval (read-string form))` in the seat's stock Clojure (bodies.cljc:91–105; `serve-once!`/`serve-loop!` at :114–138). The `{:cid}`/`{:var}` dispatch shapes in research 06 §1.3 are a PROPOSAL — they do not exist in this tree's serve loop. So on the JVM seat today, **100% of mailbox-served work arrives as run-time-compiled form text**; the AOT share of served traffic is 0% by construction. What M7 must still measure is the TIME split inside that eval path: how much of a request's serve time is read+compile (the part 3a/AOT addressing removes or relocates) vs execution of the compiled result (the part that stays). That split, over representative form shapes, is what sizes 3a and C8's start.

### Change list (one heavy leg, claimed + load-gated before it starts)
1. Probe script (in `~/workspace/teavm-work/measure/m7/`, banked as evidence): a JVM-seat Clojure program that loads the tree's own `cohost.bodies` and drives `serve-once!` over Eve-atom mailbox atoms on a temp dir — the real serve path, not a re-implementation.
2. Traffic mix (representative form shapes, ~200 requests): (a) small pure computations (`(+ 1 2)`-class, data literals, map/vector transforms over literal data); (b) fn-defining forms (`(defn f [x] …)` + a call in the same form); (c) core-fn workloads (reduce/map/filter over ranges, the bench shapes at small n); (d) ns/state forms (def + deref). Each form is served K times: first serve = cold eval; repeats measure eval-path overhead on already-defined vars.
3. Split method: per request, time (i) `read-string`, (ii) `eval` (compile+execute), (iii) a post-hoc re-invocation of the form's resulting fn/value where the form defines one (pure execution, no compile). Report compile share = (eval − re-invoke) / eval per shape, plus totals. JVM warm-up: the whole mix runs twice, second pass is the reported one; JIT state labelled.
4. Seat: Clojure CLI 1.12.6.1673 (`~/.local/bin/clojure`), JDK 21.0.13, `CLJ_CONFIG=~/workspace/eve-env/cljconfig` (m2repo route). Dependencies of bodies.cljc (Eve atoms) resolved from the tree — if the full Eve-backed mailbox atoms cannot be constructed on the JVM seat in bounded effort, the probe falls back to in-memory atoms implementing the same mailbox-atoms interface and the substitution is NAMED in the result (the eval path under measurement is identical; only the atom transport differs).
5. Deliverable: per-shape and aggregate compile-vs-execute split with provenance (tree, versions, load1, ET); the 3a/C8 consequence stated (run-time share material or not, per plan §6.3/C8 start condition).

Provenance line (this note): tree = worktree copy of d510e96d, bodies.cljc read firsthand at the lines cited; tools as in the header; load1 25.8 at write time (run NOT started); 2026-11-10 14:40 ET.

**Venue routing change acknowledged (coordinator note, 2026-11-10 15:10 ET):** this lane files NOTHING to the job-agent inbox itself. Venue needs are named here for the campaign coordinator to request through the fleet coordinator. This lane has filed no venue jobs to date. **Venue need named (one):** the M1 precise-analysis clean re-run — the local attempt was box-killed (SIGKILL, live heap 365 MB of 5 GB) with a sibling 5 GB JVM resident, so a clean time-to-OOM + full histogram growth table at the 0.16.0 stock base wants a quiet venue (J). Job spec: run `spike.Build bench out-precise false 1` (fast=false/SIMPLE) from the M1 stock-0.16 pipeline (work dir `~/workspace/teavm-work/measure/m1/work-016s` + `run-precise.sh` in `~/workspace/teavm-work/measure/m1/`, histograms every ~30 s, heap sized to the venue), deliverable = the growth table + exit mode (OOM vs completion) banked into this report. Local alternative: re-run here when the box is quiet (load1 ≤ 8 sustained and no competing ≥5 GB JVM) — whichever the coordinator prefers; it must not double-run. M7 status at this note (15:06 ET): a claim slot is free (conformance leg ended 15:05) but load1 is 28.0, so the start-ban still binds; probe remains ready.

---

## SUCCESSOR SESSION NOTE (2026-11-10 15:03–15:12 ET, PROVISIONAL)

Successor C0-measure lane opened 15:03 ET, inheriting branch @ 1538ec72 and this report. Read: common.md, c0-measure.md, M1 report in full. Venue-routing amendment received 15:10 ET (coordinator note): **J-bound M-runs are NOT filed to the job-agent inbox by this lane anymore** — the need is named in this report (job, script/tree, deliverable) and the campaign coordinator routes it through the fleet coordinator / muse seat. Local heavy legs + load discipline unchanged.

**Load gate status at successor start:** load1 2.68 at 15:02 ET, then fleet-wide saturation: 5.17 → 26–28 sustained 15:04–15:12 ET (two campaign TeaVM builds running — classlib baseline, defects hp — plus unrelated fleet work). No heavy leg started by this lane; campaign claim slots: c0-conformance leg ENDED 15:05:08 ET; c0-instrument driver claim (START 14:37 ET) still open in heavy-legs.txt with no END at last check. M7 probe is ready and is the next run the moment load1 ≤ 8 and a claim slot is free.

**M18 flag-default findings (from C0-installs' banked --v8-options captures, `~/workspace/teavm-work/c0-installs/v8opts-node24.22.1.txt` / `v8opts-node26.13.0.txt`, extracted 15:08 ET — light, no run):**
- Node 24.22.1 (V8): `--wasm-deopt` default **OFF** (`--no-wasm-deopt`); `--wasm-inlining-call-indirect` default **OFF**.
- Node 26.13.0: `--wasm-deopt` default **ON** (deopts-per-function-limit 10 vs 50 on 24); `--wasm-inlining-call-indirect` default **ON**.
- So Node 26 flips both engine features on by default — the M8/M18 bench half (bench2+hp on the leak lane's 0.14.1 image at `~/workspace/teavm-work/leak/out-base/classes.wasm`, Node 24 ± flags, Node 26 defaults ± flags) is what prices whether that default flip moves rows outside the floor. Bench half still owed, load-gated.

**M15 prep (light git analysis on the already-cloned HEAD tree, `~/workspace/teavm-work/measure/m1/teavm-head` @ c6a6cea):** upstream 2026-11-01→11-10 = 50 commits (same count for the trailing month 2026-10-10→11-10 — all 50 fall in Nov by committer date except a few Oct-authored). Hot areas: points-to analysis (3 commits incl. pending-types memory, directly M1-D-adjacent), ClassHierarchy, DominatorWalker/CFG-2, classlib fixes (console streams #1336 — touches the file family our JsConsolePrintStream shadow replaces; monitor/wait, Formatter, String). Formal M15 classification (commits touching our 7 fix-shadow files + stub tree vs clean cherry-picks, with a sampled cherry-pick attempt) still owed in queue order.

**M1 remainder noted:** precise-analysis clean time-to-OOM on a quiet box still owed (queued in M1 section D); it needs a window with no competing 5 GB JVM — same load gate as M7, after M7.

---

## M7 — RESULT (measured 2026-11-10 15:10–15:12 ET, PROVISIONAL until G0.1)

**Run:** heavy claim `m7-jvm-probe` (START 15:10 ET load1 6.46, END 15:13 ET). Seat: Clojure CLI 1.12.6.1673, JDK 21.0.13, `CLJ_CONFIG=~/workspace/eve-env/cljconfig`. Log: `~/workspace/teavm-work/measure/m7/m7-run.log`. Load during run: 5.65 at start → 2.34 at end (load1 spiked back to ~14 after) — labelled provisional.

**Correction to the predecessor's prep:** `probe.clj` as banked **does not compile** — it references `m7f`/`m7g` in its own namespace at file-compile time, before the eval'd forms create them (`Unable to resolve symbol: m7f`, exit 1; full trace in the log). The timing split was therefore measured with the successor's `probe2.clj` (banked alongside this report as `campaign/m7-probe2.clj`): same shapes, same read-string+eval path as `bodies.cljc:91–105`, but pure execution is measured for **every** shape by compiling the form once into a fn and timing calls to it; medians of 15 reps, warmup pass discarded. The named substitution from the change list stands (in-memory transport stand-in — in fact probe2 needs no mailbox at all; the measured code is the eval path itself, identical in behaviour).

**Measured pass (medians, ms):**

| shape | read | eval (compile+exec) | exec (compiled fn) | compile share |
|---|---|---|---|---|
| small-arith `(+ 1 2)` | 0.010 | 0.470 | 0.0002 | 99.9% |
| small-data | 0.028 | 4.050 | 0.017 | 99.6% |
| defn-call | 0.028 | 4.862 | 0.023 | 99.5% |
| defn-call-2 | 0.028 | 16.463 | 0.018 | 99.9% |
| core-workload (reduce/map 100k) | 0.020 | 11.901 | 3.991 | 66.5% |
| core-workload2 (filter 100k) | 0.015 | 56.465 | 1.927 | 96.6% |
| state-form (def atom, swap!) | 0.023 | 12.751 | 0.0015 | 100.0% |
| string-form | 0.021 | 4.680 | 0.479 | 89.8% |
| **aggregate (sum)** | **0.19** | **111.6** | **6.46** | **≈94% compile** |

Warmup pass shows the same shape at larger magnitude (first-eval class loading: eval 9.8–124 ms/shape). Per-shape variance is real on two rows (defn-call-2, core-workload2 medians move between passes under load) — the aggregate conclusion does not depend on them: in both passes, for 7 of 8 shapes, compile ≥ 90% of eval time.

**Verdict (M7 row of G0.10):** on the JVM seat today, mailbox traffic is 100% `{:form}` run-time-compiled (source finding, predecessor) and **≈94% of its serve time is read+compile, of which read-string is <0.2% — it is essentially all Clojure compiler time**; the execution that AOT addressing (`{:cid}`/`{:var}`) cannot remove is ≈6%. **Consequences:** (1) the run-time share is material — overwhelmingly — so **C8's M7 start condition is met on the M7 side** (M16 re-run on the chosen Node floor is the other half); (2) 3a/AOT addressing targets the right 94%: a `{:cid}`/`{:var}` hit costs ~the exec column, i.e. a ~10–100× serve-time cut on small forms and ~1.1–15× on workload forms; (3) R5 (T0 too slow for the mailbox mix) is the live risk this prices: any T0/interpreter path must beat ~4–16 ms per form of JVM compile to win on latency for small forms. Numbers PROVISIONAL until G0.1 passes on the merged tree.

Provenance: tree = lane-m/teavm-c0-measure worktree copy of d510e96d (+ successor banks); tools as above; load1 5.65→2.34 during the run; 2026-11-10 15:10–15:12 ET.

**Queue state after M7:** M1 DONE, M7 DONE (source + timing). Next: M16, then M3, M5, M8+M18 (bench half; flag defaults already extracted in the successor note), M21, M20, M19, M15 (prep banked), M17 last. M1 remainder (precise-run clean time-to-OOM, quiet box) still owed.

---

## M16 — change list (written 2026-11-10 ~15:16 ET, before any run, rule 22)

Topology probe on the real Stage-1 image. Image: the leak lane's 0.14.1 pipeline build `~/workspace/teavm-work/leak/out-base/classes.wasm` (12 MB, bench program — the same pipeline/base C1 forks from; the instrument lane's own bench2 build was still in flight at write time and is not waited on).

1. **Census (light):** `wasm-objdump -x/-d` counts of `call_indirect` vs `call_ref` in the real image — settles which form TeaVM's unstable sites actually take at 0.14.1 (research 03 says TeaVM emits no `call_indirect` on its probes; verify on the real image).
2. **Worker topology (one claimed leg, serialized configs):** Node `worker_threads` script in `~/workspace/teavm-work/measure/m16/`: each worker loads the image and runs bench `main`; the hot row is reduce-map-range. Configs: 1 worker vs 4 workers concurrent in one process; Node 24 default, Node 24 `--wasm-deopt --wasm-inlining-call-indirect`, Node 26 default, Node 26 `--no-wasm-deopt` (Node 22 if a 22 binary is present on the box). Report per-worker row times + main wall; pollution factor = 4-worker median / 1-worker median for the hot row.
3. **Swap mechanism re-run (X4 shape, current engines):** recreate research 03 §4.3's `base.wat`/`opt.wat` late-swap probe from its description (base calls through a mutable funcref global; a late module installs a new target; loop timed before/after swap) and run it on Node 24 default, Node 24 `--wasm-deopt`, Node 26 default. Question: does wasm-deopt (default ON in Node 26) remove the 3.7× stale-inline penalty measured on Node 22 — i.e. are unstable sites safe to leave to the engine on the Node 26 floor, or does §3.12's design rule stand unchanged?
4. **Named gap, stated up front:** a late-linked-fn swap *inside* the TeaVM bench image itself is not run — the bench image has no late-link hook, and building one is the E1/E2 harness ported onto the bench program (a build unit belonging with C1/C5, not a measurement this lane can fake). Steps 2+3 measure the two halves of M16's question (cross-worker pollution on the real image; swap staleness on the mechanism) and the report will say exactly that.

Provenance: tree = lane-m/teavm-c0-measure @ 58053a95; image as above; run ET/load recorded with the result.

---

## M16 — PARTIAL RESULT: swap arm (measured 2026-11-10 15:28–15:31 ET, PROVISIONAL)

Claim `m16-topology-swap` (START 15:28 ET load1 3.10, END 15:31 ET). Log: `~/workspace/teavm-work/measure/m16/m16-run.log`. Scripts banked with this report (`campaign/m16-swap.js`, `m16-base.wat`, `m16-opt.wat`, `m16-topo.js`).

**Tooling findings first (they cost the census arm):** (i) wabt 1.0.36 (`~/.local/bin`) and 1.0.39 (atom.broker `node_modules`) both **reject the real Stage-1 image** at offset 0x13 (`expected valid field type (got -0x9)`) — no disassembly, no census from wabt; binaryen-js `wasm-dis` on the 12 MB image aborted on this box. The swap WAT pair was therefore compiled with binaryen 132 `wasm-as --all-features` (from a tarball already in /tmp), which also accepted the standard `call_ref $fn` syntax wabt's folded parser rejects. **Census (call_indirect vs call_ref counts in the real image) is still owed** — needs a disassembler that parses this module (binaryen native, or V8 `--print-wasm-code` sampling); named, not substituted.

**Swap arm (X4 recreation, research 03 §4.3 shape):** base module's hot loop (1e7 calls) dispatches through a mutable funcref global (`call_ref`) and through a table (`call_indirect`); a late-instantiated module then writes a new target into both. One run per config (absolute before-times vary 13–195 ms across configs — tiering state at swap time differs; the *after* times and the within-run ratio are the signal):

| config | call_ref before | call_ref after | ratio | call_indirect before | after | ratio |
|---|---|---|---|---|---|---|
| Node 24.22.1 default | 195.6 | 399.5 | **2.04×** | 406.0 | 426.4 | 1.05 |
| Node 24 `--wasm-deopt` | 13.2 | 294.8 | **22.4×** | 301.8 | 169.9 | 0.56 |
| Node 24 `--wasm-deopt --wasm-inlining-call-indirect` | 84.5 | 1174.7 | **13.9×** | 1095.4 | 1125.8 | 1.03 |
| Node 26.13.0 default (deopt ON) | 99.2 | 486.8 | **4.91×** | 695.3 | 554.5 | 0.80 |
| Node 26 `--no-wasm-deopt` | 19.9 | 476.6 | **23.9×** | 603.3 | 413.1 | 0.68 |

Install cost (compile+instantiate+install of the late module): 0.7–11.5 ms in-process on these tiny modules (research measured 0.32 ms on Node 22; the spread here is first-config warm-up).

**Reading:** the post-swap `call_ref` penalty is present in **every** config — never below 2×, and 14–24× whenever the pre-swap loop was fully speculatively inlined (the fast before-times are exactly the poisoned cases). **`--wasm-deopt` does NOT rescue unstable sites** — on Node 24 it makes the ratio *worse* (22×, because the before-state gets faster, not because the after-state recovers), and Node 26's defaults (deopt on) still pay 4.9×. `call_indirect` never pays a swap penalty (0.56–1.05) on any config, because V8 does not speculate on it without the flag, and even with `--wasm-inlining-call-indirect` the penalty is absent (1.03). **Consequence for C5/§3.12: the design rule stands unchanged on the Node 26 floor — unstable (swappable) sites must not be left to engine speculation in `call_ref` form; the `call_indirect` form is swap-safe at ~the measured non-speculated cost.** This also feeds C8's start (with M7): run-time code installed into swappable slots should dispatch via the non-speculated form or our own guarded inlining, never bare `call_ref`.

**Topo arm status:** the 1-vs-4 worker run on the real image **failed on a runner bug, not a measurement**: bench `main` ends via `System/exit`, which the TeaVM runtime surfaces in a worker as a thrown `Error: System.exit in a TeaVM body`; the first version of `topo.js` treated it as failure and discarded the rows. Runner fixed (that exact error is now treated as normal completion; banked as `m16-topo.js`). Re-run is queued behind the load gate (load1 25 at fix time; conformance + instrument claims active). Node 22 is **not** at `/opt/node22/bin/node` on this box despite an earlier find hit (that path did not exist at run time) — Node 22 rows will use whichever 22 binary the installs manifest names, or be recorded as absent.

Provenance: tree = lane-m/teavm-c0-measure @ 65b23432 + this bank; image = leak lane out-base `classes.wasm` md5 c3dc5028789c043653cd46291e03deb0 (topo arm only); tools: Node 24.22.1 / 26.13.0, binaryen 132 wasm-as; load1 2.85 at leg start; 2026-11-10 15:28–15:31 ET.

---

## M15 — RESULT: cherry-pick cost over one upstream month (measured 2026-11-10 15:32–15:36 ET, PROVISIONAL)

**Window:** the trailing upstream month 2026-10-11 → 2026-11-10 on master (HEAD c6a6cea) = **50 commits** (the clone's committer dates put all 50 in Nov 1–10; there were no other commits in the window). Method: every commit's file list classified against this campaign's replaced-code set — the 7 `fix/` shadows + the 41 `stubs/` classes of the Stage-1 pipeline (basenames, `T`-prefix stripped and unstripped). Classifier + raw file lists: `~/workspace/teavm-work/measure/m15/` (classify.py, month-files.txt).

**Classification:**
- **A — direct shadow hit: 7 commits (14%).** Of those: 4 are `TeaVMTool.java` option-plumbing commits (SPI extension points a807252, checked-division flag plumbing in e54eb98, asyncs-off-by-default 3d8ed09, assertion removal a7837f3) — each forces a small re-merge of our TeaVMTool shadow's option surface; 1 is the SPI restructure 2aee18d touching `ReflectionDependencyListener.java` (76 files); 1 is **f29a889, the classlib console-stream fix (#1336) touching `JsConsolePrintStream.java` — a fix we actively want** (println-adjacent); 1 is **6df39ce, a 4,228-file tree-wide commit** (bootstrap-compiler restructure) that hits every shadow by construction — cherry-picking it is meaningless; it is a rebase-event, not a pick.
- **B — hot-area (dependency analysis / wasm backend / classlib impl / model optimizations, not directly shadowed): 7 commits (14%).** Includes the three points-to commits (bbc601c, 00c0c9b, 94c5482/cb1f6e0 dependency-analyzer exception visibility) — the exact code M1-D showed growing unboundedly, i.e. upstream is actively fixing the analysis our C2 solver decision cares about.
- **C — clean of replaced code: 36 commits (72%).**

**Sampled picks onto the fork base (0.14.1 tag fetched into the clone; scratch branch, `--no-commit`, conflicts counted):**
- f29a889 (A, console fix): **applies clean, 0 conflicts** (1 file modified + its new test).
- 802ce1b (C, immutable-map lookup fix): **applies clean, 0 conflicts**.
- bbc601c (B, points-to domain merge fix): **1 conflicted file of 2** (`Transition.java` UU; `DependencyNode.java` merged) — a hand-merge of one file, minutes-scale.

**Verdict (M15 row of G0.10):** cherry-pick cost over one upstream month is **low and bounded**: ~72% of upstream motion never touches replaced code; the recurring cost is (i) TeaVMTool option plumbing re-merges (4/month, small), (ii) ~1 hand-merge per hot-area analysis fix, (iii) rare tree-wide restructures (1/month here) which are rebase events, not picks. This **supports M1's fork-from-0.14.1 + cherry-pick policy (plan §11 D-rec)**: a monthly pick pass is an hours-scale task, dominated by the dependency-analysis fixes we want anyway — and it prices the alternative to a future 0.16 rebase (M1-B: 219-error shadow rewrite) as far more expensive than staying and picking. R11 (fork drift) is real but slow: the drift concentrates in `dependency/` + `TeaVMTool`, both named.

Provenance: tree = upstream clone `~/workspace/teavm-work/measure/m1/teavm-head` @ c6a6cea + tag 0.14.1 fetched 15:35 ET; classifier as above; load1 6.2–13.2 during the (light) git work; 2026-11-10 15:32–15:36 ET. Sample = 3 of 50 commits, one per class — labelled a sample, not a census of pick outcomes.

---

## M16 — ADDENDUM: swap arm with reps (measured 2026-11-10 15:34–15:35 ET, PROVISIONAL; supersedes the single-run swap table above)

Re-run in the post-restart quiet window (load1 8.7→3 at leg start; claim `m16-topo-rerun+m3-cpuprof`), 3 reps per config, medians:

| config | call_ref ratio reps | **median** | call_indirect ratio reps | **median** |
|---|---|---|---|---|
| Node 24.22.1 default | 25.6 / 17.0 / 11.8 | **17.0×** | 0.87 / 1.10 / 0.73 | **0.87** |
| Node 24 `--wasm-deopt` | 39.9 / 30.3 / 17.0 | **30.3×** | 0.89 / 1.01 / 0.47 | **0.89** |
| Node 26.13.0 default (deopt ON) | 5.1 / 10.7 / 68.2 | **10.7×** | 0.85 / 0.61 / 0.74 | **0.74** |
| Node 26 `--no-wasm-deopt` | 21.4 / 7.7 / 16.7 | **16.7×** | 0.80 / 0.19 / 0.90 | **0.80** |

The single-run reading stands and hardens: **post-swap `call_ref` penalty median 10.7–30.3× in every config; `--wasm-deopt` never rescues it (worst median, 30.3×, is Node 24 + deopt); `call_indirect` never pays a penalty (medians 0.74–0.89).** §3.12's design rule is confirmed on current engines incl. the Node 26 floor.

**Topo arm — second attempt also invalid as a hot-row measurement, root cause found:** the leak image's `main` is the `bench2` namespace, which requires argv (`<workload> <reps>`) and exits immediately on no args. The topo runner passed no args, so its per-worker walls (1w 3.1–6.7 s; 4w 6.4–7.4 s) measured **load + clojure.core init + immediate exit**, not the hot reduce. Those walls are, however, a real *startup-contention* data point for free: 4 concurrent instances cost ≈1.0–1.3× the single instance's startup wall on Node 24/26 defaults — instantiation/init does not serialize catastrophically across workers. Runner fixed to pass `reduce-map-range 2`; the hot-row topo re-run is queued behind the load gate and M16 stays PARTIAL until it and the census land.

**M3 first attempt invalid, same root cause:** `--cpu-prof` over `run-gc.js` with no workload arg profiled only startup + the `unknown workload` exit (4.48 s profile, `js-to-wasm` 27.5%, GC 10.6% — a startup profile, not a bench profile). It is **not** banked as M3. The corrected M3 (per-workload profiles: hash-map-assoc, fib-25, sort, reduce-map-range, lazy-filter) is scripted at `~/workspace/teavm-work/measure/m3/run-m3.sh` and runs with the topo re-run.

---

## M16 — RESULT: topo arm (measured 2026-11-10 15:40–15:41 ET, PROVISIONAL) — M16 COMPLETE except census

Claim `m16-topo-fixed+m3` (load1 7.97→3.9 during topo). Runner fixed (bench2 argv `reduce-map-range 2`); rows are the last (warmed) rep per worker. Log: `~/workspace/teavm-work/measure/m16/topo2-run.log`.

| config | 1 worker row | 4 workers rows (per worker) | 4w median | contention |
|---|---|---|---|---|
| Node 24.22.1 default | 479.6 ms | 977 / 1162.6 / 1416.6 / 2390.7 | 1289.6 | **2.69×** |
| Node 24 `--wasm-deopt --wasm-inlining-call-indirect` | 1624.1 ms | 2284.8 / 2591.6 / 3662 / 4082.2 | 3126.8 | **1.93×** |
| Node 26.13.0 default | 835.5 ms | 1221.5 / 2297.3 / 2305.4 / 2411.2 | 2301.4 | **2.75×** |

**Reading:** this box has 1.5 shared CPUs; four CPU-bound workers dividing them predict a per-worker slowdown of ≈4/1.5 = **2.67×** from core sharing alone. Measured medians: 2.69× (Node 24 default) and 2.75× (Node 26 default) — **concurrent instances on the real image cost exactly the core-sharing bound; there is no additional cross-worker speculation pollution in the no-swap topology** (the deopt+ci config's 1.93× comes with a slow 1-worker baseline — single-run variance, named). The pollution hazard is therefore specifically the *swap* event (swap arm: 10.7–30.3× on the polluted site), not steady-state multi-worker execution. **Consequences:** C5's targets are the unstable-site forms (per the swap arm), not worker isolation; G5.6's setup (install on one worker, measure the clean worker) remains the right gate shape and its 2.4–4.1× reference is consistent with a swap-pollution, not contention, effect. Together with M7, **C8's start conditions are now both met on the measurement side** (M7: run-time share ≈94% of mailbox serve time; M16: topology + site-form answers on Node 24 and the Node 26 floor).

**Still owed inside M16: the call_indirect/call_ref census of the real image** (tooling-blocked, see swap-arm section: wabt 1.0.36/1.0.39 reject the module; binaryen-js wasm-dis aborts on it). One route not yet tried: binaryen **native** wasm-opt (the npm package is JS/wasm itself) or a section-walking opcode counter in Python. Named as the single open M16 item; everything else in M16 is banked.

Provenance: tree = lane-m/teavm-c0-measure @ 7ebe8a65 + this bank; image = leak out-base `classes.wasm` md5 c3dc5028789c043653cd46291e03deb0; Node 24.22.1 / 26.13.0; load1 7.97→3.93; 2026-11-10 15:40–15:41 ET. Single run per config — variance named, medians over the 4 workers only.

---

## M3 — RESULT: fresh `--cpu-prof` attribution (measured 2026-11-10 15:41–15:44 ET, PROVISIONAL)

Same claim and image as M16 topo (leak lane BASE image = pre-leak-fix pipeline, Node 24.22.1, `--cpu-prof` per workload, one process per workload; loads 1.4–3.3 — the quietest window of the day). Aggregator banked as `campaign/m3-agg.js`; full aggregates in `~/workspace/teavm-work/measure/m3/agg-*.txt`, raw profiles `prof-<workload>/`. Shares are self-time % of the whole profile (startup ≈1–3% + idle 6–16% included; hot-function shares are therefore lower bounds).

| workload (profile total) | #1 | #2 | #3 | also named |
|---|---|---|---|---|
| reduce-map-range (15.5 s) | **GC 36.7%** | map fn invoke 8.4% | Numbers::ops 4.1% | Long.valueOf 3.3%, protocols fn 3.9%, js-to-wasm 4.6% |
| hash-map-assoc (22.0 s) | **GC 19.3%** | Keyword::intern 11.3% | PHM ArrayNode::assoc 9.7% | WeakRef deref 7.7% + createWeakRef 3.6% (=11.3%), BitmapIndexedNode::assoc 7.6%, Array::clone 5.6%, String::length 4.0% |
| fib-25 (12.9 s) | Numbers::minus 9.2% | fib invokeStatic 8.1% | js-to-wasm 7.1% | GC 5.8%, Numbers::ops 5.2%, add_1 3.8%, **teavm@classObject 2.2%**, Math::addExact 1.4% |
| sort (17.9 s) | **Arrays::sort self 26.5%** | js-to-wasm 7.5% | GC 7.1% | Numbers::compare 6.6% + LongOps::lt 6.2% (boxed compare ≈12.8% beside sort's self-time), teavm@classObject 1.4% |
| lazy-filter (10.2 s) | js-to-wasm 12.8% | GC 12.1% | filter fn invoke 8.0% | ChunkedCons::next 3.3%, Array::clone 0.9% |

**Residual split for C4 and the C0 checkpoint (the M3 deliverable):**
1. **GC / allocation pressure is the top term on 3 of 5 rows** (36.7 / 19.3 / 12.1%) and present everywhere — on this BASE image (pre-leak-fix). After C0-leak's G0.2 lands, this profile must be re-taken on the merged tree; the C4 sizing should use the post-leak residual, not this one.
2. **Boxed-number machinery** (Numbers ops/minus/add/compare/lt + Long.valueOf) ≈ 8–18% on the numeric rows — C4's unboxing/specialization target, unchanged from 07.
3. **WeakRef round-trips ≈11.3% of hash-map-assoc** (deref 7.7 + create 3.6) — the O17 classlib target, confirmed fresh. But note the difference from 07: **CHM `getEntry` does not appear in this profile's top-30 at all** — 07's 34% CHM+WeakRef figure was the hp workload's shape; bench2's hash-map-assoc spends its classlib time on Keyword::intern (11.3%, the workload interns a fresh keyword per assoc) + PHM assoc internals (17.3% combined). C4/classlib should not size CHM work from the 07 number alone.
4. **Type tests are small but present**: teavm@classObject 2.2% (fib) / 1.4% (sort); @isSupertypes ≤0.6% where visible — G0.6's bar (absent) is not yet met, but the term is ~2%, not 07's 5–8%.
5. **Arrays::sort self-time 26.5%** with boxed compare ≈12.8% beside it — G0.5's sort term confirmed as the single biggest function-level target after GC.

Provenance: tree/image/tools as M16 topo above; aggregator = self-time over V8 samples (1 ms nominal); loads 3.31→1.40 across the five runs; 2026-11-10 15:41–15:44 ET.

---

## M5 — change list (written 2026-11-10 ~15:50 ET, before any run, rule 22)

**Subject:** leak lane BASE image `classes.wasm` (raw TeaVM 0.14.1 output, no binaryen pass yet — 07's subject was the post-`-O2` module; the trap is a property of the module's export shape, and the raw module is the cleaner bisect subject; the difference is named). Tool: binaryen 132 `wasm-opt` (JS build, from the /tmp tarball — RAM/time on a 12 MB GC module is itself a first data point; native binaryen is absent on this box).

**Bisect arms** (each arm = one wasm-opt run + one Node correctness run `reduce-map-range 1`, value must be 500000500000; trap-at-entry is the failure signature from 07 §4.1):
1. `-O3` alone — control; must run.
2. `--closed-world -O3` — 07's trapping arm; must trap (repro at this pin).
3. `--closed-world -O0` — the flag with no optimization passes: isolates *flag semantics* (type/visibility rewriting) from *passes*.
4. `--closed-world` + one type pass at a time, each at `-O2`: `--type-ssa`, `--type-merging`, `--type-refining`, `--remove-unused-types`. (GUFA is arm 5, separate unit — 473.6 s in 07.)
5. `--gufa` arm (one build, serialized, claimed separately): `--closed-world --type-ssa --gufa -O3 --type-merging --type-refining` = 07's full pipeline minus nothing; run only if arms 2–4 leave the breaker ambiguous between GUFA and interactions.
6. **Payoff:** the largest closed-world sub-pipeline that still runs correctly gets a bench2 subset (reduce, hash-map, sort, lazy-filter) vs the `-O2` control module; payoff stated against the noise floor, per S-4's decision rule (if it exceeds the floor, C4's O18 is sealed-types-only vs removed gets its input).

**Queue status at this bank (2026-11-10 ~15:50 ET):** DONE — M1, M7, M15, M3. M16 complete except the image census (tooling-blocked, named). Scripted and waiting on the load gate: M5 (this list), M8+M18 bench (`run-m8m18.sh`), M21 (`run-m21.sh`, JFR profile of the one-class build), M16 census retry via Python section-walker (planned), M20 (module compiled), M19 (modules compiled + hand-encoded hint sections validate in V8). M17 not started (last, per brief). M1 remainder (precise-run quiet time-to-OOM) still owed — needs the quietest window; will be attempted once, detached, when load1 < 3 sustains.

---

## M16 — CENSUS (measured 2026-11-10 15:47–15:49 ET) — M16 NOW COMPLETE

The tooling block is cleared: binaryen 132 `wasm-dis` (JS build) **did** disassemble the full 12 MB image on the post-restart box (96 MB of text; the earlier abort was the /tmp-full/OOM period, not the module). Counts over the complete disassembly of the leak BASE image (md5 c3dc5028789c043653cd46291e03deb0):

- **`call_indirect`: 0**
- **`call_ref`: 17,756**
- direct `call`: 153,830
- `return_call` / `return_call_ref`: 0

**Verdict:** the real Stage-1 image contains **no `call_indirect` at all** — every indirect/virtual dispatch (17,756 sites, ~10% of all calls) is a `call_ref`, i.e. precisely the form the swap arm showed paying a 10.7–30.3× post-swap speculation penalty, and there is no `call_indirect` population to fall back on without a codegen change. This sharpens the C5 consequence: §3.12's unstable-site rule is not about a minority site form — the fork's dispatch is uniformly in the speculation-exposed form, so C5 must either (a) make the targets at swappable sites non-speculated (slot/global dispatch the engine treats as unstable-by-construction), or (b) introduce `call_indirect` (or an equivalent non-speculated form) at exactly the swappable subset (Var-root, protocol, late-linked) while keeping `call_ref` for stable sites. M16 is **complete**: census + topo + swap arms all banked.

Provenance: disassembly by binaryen 132 wasm-dis of the image above, 2026-11-10 15:47 ET, counts by grep over the full text (file deleted after counting; reproducible from the image + tool). wabt's rejection of this module (1.0.36 and 1.0.39, offset 0x13) stands as a tooling note for C1: the campaign's WAT tooling needs binaryen, not wabt, for this module class.

---

## M20 — RESULT: loop chunk size (measured 2026-11-10 15:55 ET, PROVISIONAL)

Claim legA (with M8/M18, M19). Module: hand-written WAT (`campaign/m20-chunk.wat`, banked) — a trivial step function (`acc*31+i`) called per iteration; `unchunked` = one activation looping internally; `chunked(N)` = a driver calling a separate chunk function every N iterations (the §3.7 loop-chunking shape). Totals 1e5 (short) and 1e8 (long, entered once). Loads during M20: ~6–11 (labelled).

| total | unchunked | chunk 1e3 | chunk 1e4 | chunk 1e5 | chunk 1e6 |
|---|---|---|---|---|---|
| **Node 24, long 1e8** | 1398.9 | **613.8** | 696.2 | 710.1 | 796.3 |
| **Node 26, long 1e8** | 1183.7 | **527.3** | 695.8 | 683.8 | 603.8 |
| Node 24, short 1e5 | 0.6 | 2.8 | 0.8 | 0.5 | 0.5 |
| Node 26, short 1e5 | 0.7 | 2.2 | 0.2 | 0.3 | 0.2 |

**Verdict (M20 row of G0.10):** (1) The no-OSR penalty is real and large: a long loop entered once runs **1.8–2.3× slower** unchunked than chunked on both engines — the unchunked loop never leaves the baseline tier (X5), the chunk function tiers up on its second call. Loop chunking (O20) is confirmed as a mechanism, priced. (2) On the long loop, **smaller chunks are monotonically better** down to 1e3 (the driver-call overhead is dwarfed by getting the chunk body tiered early and keeping it hot). (3) On the short loop, chunk=1e3 costs ~4× (2.8 vs 0.6 ms — pure driver overhead on a trivial body); chunk ≥1e4 is free. **Input to C4/G4.6: default chunk N in the 1e3–1e4 band** — for real Clojure loop bodies (10–100× heavier than this probe's step) the overhead term shrinks proportionally, favouring the 1e3 end; a trip-count guard (don't chunk provably-short loops) removes the short-loop cost entirely. R16 is answered: chunking is the fix, N ≈ 1e3–1e4.

Provenance: tree @ dacac4ec + this bank; tools Node 24.22.1 / 26.13.0, binaryen 132 wasm-as; single run per cell after one warm-up (values identical across arms — correctness checked by the accumulator); 2026-11-10 15:55 ET.

---

## M19 — RESULT: compilation-hints probe (measured 2026-11-10 15:54–15:55 ET, PROVISIONAL)

**Arms:** one probe module (hot loop, branch taken ~0.1% of iterations, `campaign/m19-probe.wat`) in three byte-variants: no section; + hand-encoded `metadata.code.branch_hint` section with the **correct** hint (condition likely false, meaning=0); + the **wrong** hint (meaning=1). Encoder banked (`campaign/m19-encode.py`); format per the branch-hinting proposal Overview (offset from locals start, found by scanning the function body for the `eqz; if` sequence). All three variants instantiate in V8 (the section is accepted, not rejected). 7 reps of 3e8 iterations after warm-up; medians:

| engine | no hint | correct hint | wrong hint |
|---|---|---|---|
| Node 24.22.1 | 838.3 ms | 596.7 ms | 629.2 ms |
| Node 26.13.0 | 833.0 ms | 604.3 ms | 921.8 ms |

Rep spreads are wide (505–3041 ms across arms — this box, loads 8–16 during the leg).

**Verdict (M19 row of G0.10):** Node 26 shows the direction-sensitive pattern (correct < none < wrong) — weak evidence its V8 reads the section; Node 24 does not (wrong ≈ correct, both below none — an undifferentiated layout effect or noise). **No arm moves decisively outside the noise floor, so G5.8's keep-bar is NOT met by this probe**: O21 stays P2/unproven; emitting `branch_hint` from profile data is cheap and harmless (accepted everywhere, possibly worth ~25% on branchy code on Node 26) but cannot be claimed as a win. `call_targets` was **not** probed (its Phase-2 binary format is not implemented in any engine on this box to our knowledge — named gap; the research §3.8 question about Node's `--experimental-wasm-compilation-hints` reading the new format remains open and is C5-sized, not C0-sized). If the coordinator wants one more M19 arm, the decisive version is: same probe on a quiet box with 25+ reps — est. 10 min in a load1<3 window.

Provenance: as M20; loads 8–16 labelled; 2026-11-10 15:54 ET.

---

## M8 + M18 — RESULT: engine deopt / Node 26 bench half (measured 2026-11-10 15:48–15:54 ET, PROVISIONAL)

Flag-default facts were banked in the successor note (Node 24: `--wasm-deopt` OFF, `--wasm-inlining-call-indirect` OFF by default; Node 26: **both ON by default**, deopt-per-function limit 10 vs 50). Bench half: all 8 bench2 rows on the leak BASE image, 4 configs, statistic = median of the last 3 in-process reps (early reps are tier-up/GC warm-up — rep 1 is routinely 2–10× the warmed reps). **Loads were asymmetric**: Node 24 default ran at load1 1.9–5.7; the later configs ran at 9–17 as the fleet returned. Raw rows: `~/workspace/teavm-work/measure/m8m18/summary.txt`.

| workload | N24 default | N24 +deopt+CI | N26 default | N26 features off |
|---|---|---|---|---|
| reduce-map-range | 1264.4 | 1291.5 | 1494.8 | 731.4 |
| vector-conj | 2597.2 | 1704.2 | 1704.6 | 1584.1 |
| hash-map-assoc | 4076.4 | 1777.3 | 3198.1 | 1989.9 |
| fib-25 | 400.9 | 91.7 | 325.4 | 80.3 |
| str-join | 183.3 | 928.3 | 419.9 | 862.1 |
| sort | 828.4 | 687.4 | 740.5 | 807.5 |
| lazy-filter | 1279.9 | 963.1 | 999.9 | 303.6 |
| atom-swap | 7.4 | 21.8 | 20.8 | 7.7 |

**Verdict (M8 + M18 rows of G0.10): no engine-config effect is measurable at this bench's current noise floor.** The table contradicts itself (the features-off Node 26 config, measured at the *highest* load, "wins" four rows; str-join swings 5× between configs with no mechanism). Rep-to-rep variance within a config (commonly 2–5×, driven by GC and tier-up timing) exceeds every between-config delta. This is precisely the floor G0.1 exists to fix, and M8/M18's bench half should be **re-run under the instrument lane's harness at the C0 checkpoint** before any number from it is quoted. What *is* established for the §11.2 engine-floor decision: (i) Node 26 flips both features on by default (banked flag facts); (ii) M16 showed Node 26 defaults do not worsen the topology (contention = core-sharing bound; swap penalty is a codegen-form problem, not an engine-default problem); (iii) nothing measured here contradicts Node 26 as the floor. **Recommendation input to the coordinator: adopt Node 26 as the engine floor on (i)+(ii), with the bench-delta question explicitly deferred to the checkpoint re-run** — do not let this table's noise argue either way. The hp half of M18 is still owed (the instrument lane's hp image was killed by the 15:34 platform restart mid-build; when out-hp exists, the same 4-config script runs against it in ~6 min).

Provenance: tree @ dacac4ec + this bank; image = leak BASE `classes.wasm` md5 c3dc5028789c043653cd46291e03deb0; Node 24.22.1 / 26.13.0; loads per config as above; 2026-11-10 15:48–15:54 ET.

---

## M17 — prep banked (2026-11-10 15:57–16:02 ET); build NOT started (RAM + load gate)

Per install-what's-missing: **Oracle GraalVM 25.0.4+7.1** (graalvm-jdk-25, 363 MB) downloaded via curl from download.oracle.com and extracted at `~/workspace/teavm-work/measure/m17/graalvm-jdk-25.0.4+7.1`. Verified firsthand: `bin/native-image` present, and **`lib/svm/tools/svm-wasm` exists in this build** — the Web Image tool is available without a separate `gu install`. Note vs the plan: research 08 said "Oracle GraalVM 25.1+"; this box's "latest" from Oracle's 25 line is 25.0.4 LTS and it *does* carry svm-wasm — the spike proceeds on it, version named in every result.

**Change list for the spike (one build, claimed, when load1 ≤ 8 AND free RAM ≥ ~4 GB — at prep time only 2.4 GB was available, so the build waits):**
1. Input jar: bench2's compiled classes (`~/workspace/teavm-work/leak/build-base/c/app`, gen-class `bench2`) + clojure-1.12.0 / spec.alpha / core.specs jars from the same pipeline lib dir, as the native-image classpath with main class `bench2`.
2. Build: `native-image --tool:svm-wasm -J-Xmx3g -cp <cp> bench2 -o m17-bench` (exact flags adjusted to the tool's reported interface on first attempt; build wall, peak RSS, output size recorded).
3. Run: the produced .wasm under Node 24 with the same bench2 workload args (reduce-map-range / hash-map-assoc / fib-25 / sort, reps as M3), via a minimal JS host if the tool emits one, else `TeaVM`-independent raw instantiation per Web Image's documented embedding.
4. Compare: per-row times vs TeaVM's rows from M8/M18's table (same image family, same box) + the §6.0 geomean framing. **If Web Image's rows beat TeaVM's outside the noise floor, STOP and surface at the top of the return (D2 opens)** — per the brief.
5. Failure is a result: if svm-wasm refuses Clojure (closed-world/reachability on clojure.core's dynamic loading is the known risk — bench2 is AOT-compiled with direct linking, which is the favourable case), bank the exact failure output as the M17 verdict.

---

## HOLDER 3 PICKUP (2026-11-10 ~16:17 ET, PROVISIONAL)

Holder 3 of the C0-measure seat, inheriting branch @ f3f9bb28 and this report whole. Banked state confirmed: M1 DONE, M7 DONE, M15 DONE, M3 DONE, M16 COMPLETE (census landed), M19 DONE, M20 DONE, M8+M18 bench half DONE. Not redone.

**Verified firsthand at pickup:**
- **M17 prep is real:** `~/workspace/teavm-work/measure/m17/graalvm-jdk-25.0.4+7.1/bin/native-image` present; `lib/svm/tools/svm-wasm` present. Build NOT started. Gate check at pickup: load1 6.39 instant / 13.82 (5-min), available RAM ~1.6 GB — the M17 start gate (load1 ≤ 8 AND free RAM ≥ ~4 GB) is **NOT met**; two sibling heavy legs (c0-classlib, c0-conformance) are resident. M17 waits.
- **M18 hp half is now runnable:** the instrument lane's hp image EXISTS — `~/workspace/teavm-work/instrument/out-hp/classes.wasm` (12,163,274 B, built 16:03 ET, with run-gc.js). The same 4-config script runs against it when this lane's heavy slot frees (~6 min est. from holder 2's note).
- **Holder 2's unbanked tail (16:04–16:14 ET, found in heavy-legs.txt + work dir, NOT in this report):** legB (16:04 ET) and legB2 (16:06 ET) attempted M21 + M5 arms. Outcomes: (i) **M21's 3 JFR runs are INVALID as a profile** — every build log shows `org.teavm.cli.TeaVMRunner` printing its usage text and exiting 0; the JFR files record a failed invocation, not a build. Root cause not yet pinned (arg form is the suspect; teavm-cli-0.14.1.jar and the e2 classes dir both verified present). M21 is re-run with a corrected invocation. (ii) **M5 arm ctrl-O3: wasm-opt exit 0** (4,017,782 B output) but the Node correctness run failed — `CompileError: invalid heap type 'exact', enable with --experimental-wasm-custom-descriptors` — the -O3 output uses custom descriptors; the run step needs that Node flag. Named fix, not a trap-at-entry result. (iii) **legB2 is STILL RUNNING detached at pickup**: its cw-O3 wasm-opt arm (timeout 1200 s) is live, cw-O0 queued behind it in the same script (`run-legB.sh`); log `~/workspace/teavm-work/measure/legB2.log`. This lane does not start another heavy leg until legB2 ends.

**Queue from pickup:** legB2 completion → M21 corrected re-run → M5 corrected Node runs + remaining per-pass arms + payoff (change list already banked above) → M18-hp → M17 build when its gate allows → M1 precise-run clean time-to-OOM (still owed, quiet-box; venue need already named in the M7 section). G0.10 remains open.

Provenance: tree = lane-m/teavm-c0-measure @ f3f9bb28 + this bank; tools as header; load1 6.39/13.82, avail RAM ~1.6 GB; 2026-11-10 ~16:17 ET.

---

## M5 — RESULT: closed-world trap bisect (measured 2026-11-10 16:04–17:04 ET, PROVISIONAL) — M5 COMPLETE

**Tooling wall found and cleared first (it invalidates holder 2's legB arms as measurements):** binaryen 132 `--all-features` output cannot be instantiated by Node 24's V8 at all, for two independent reasons: (i) **custom descriptors** — 'exact' heap types (`CompileError: invalid heap type 'exact'`, even with `--experimental-wasm-custom-descriptors`, which then fails differently); (ii) **compact imports** — `--all-features` packs same-module imports into one entry (byte-verified: the two `teavmMemory` global imports heapOffset/maxSize emitted as one compact entry), which V8 rejects as `unknown import kind 0x7e`. The JS and native binaryen 132 builds produce **byte-identical** output (ctrl-O3 md5 819b31cd… both) — the encoding is binaryen-132-with-all-features, not a corrupt build. Native binaryen 132 was installed via curl (`~/workspace/teavm-work/measure/m5/binaryen-native/`, 111 MB tarball from GitHub releases) per install-what's-missing; it is also ~4–6× faster per arm than the JS build. **Runnable feature set (used for every arm below): `--all-features --disable-custom-descriptors --disable-compact-imports`.** Control proof: `-O3` with that set RUNS — `ROW reduce-map-range 601.6 value 500000500000` (correct value). Any future binaryen use in this campaign needs those two disables on Node 24; named for C1.

**Bisect (subject: leak BASE image md5 c3dc5028789c043653cd46291e03deb0; correctness = `reduce-map-range 1` prints value 500000500000; trap signature = `RuntimeError: unreachable` at entry, 07 §4.1's shape):**

| arm | size (B) | result |
|---|---|---|
| ctrl -O3 (no closed-world) | 3,989,359 | **RUNS** (601.6 ms) |
| --closed-world -O0 | 6,116,757 | **RUNS** (2487.6 ms) |
| --closed-world -O1 | 4,005,807 | **TRAPS** |
| --closed-world -O2 | 3,875,549 | **TRAPS** |
| --closed-world -O3 | 4,018,300 | **TRAPS** |
| --closed-world --type-ssa -O2 | 6,061,931 | **TRAPS** |
| --closed-world --type-merging -O2 | 3,873,005 | **TRAPS** |
| --closed-world --type-refining -O2 | 3,875,549 | **TRAPS** |
| --closed-world --remove-unused-types -O2 | 3,875,549 | **TRAPS** |

**Reading:** the closed-world *flag* is innocent — at -O0 (flag semantics, no passes) the module runs correctly. The trap appears at **every** optimizing level (-O1 and up) and with **every** individual type pass at -O2; the -O2/-O3 outputs converge to near-identical sizes (3,875,549 B for three arms), i.e. the standard optimizing pipeline's type rewriting under closed-world assumptions is itself the breaker — no single pass is isolable as the culprit from this side, and the GUFA arm (change-list arm 5) was therefore NOT run: its precondition (ambiguity between GUFA and interactions) does not hold, since non-GUFA arms already trap. The defect statement for C1/C4: *binaryen's closed-world type rewriting (any pass that specializes the TeaVM class hierarchy under a sealed-world assumption) produces a module that traps at entry; the flag alone does not.* Root-causing which TeaVM type idiom breaks (a cast/ref.test the rewriting invalidates) is fork-side work (C4/O18), not a measurement this lane can fake.

**Payoff (change-list arm 6; bench subset, reps printed by bench2, loads 3.2–8.0, PROVISIONAL):** the largest closed-world pipeline that runs is -O0, and it is **uniformly slower** than the plain -O3 control — reduce-map-range 2012–4108 vs 1020–1177 ms; hash-map-assoc 1707–8031 vs 1184–2579; sort 1997–4489 vs 590–1107; lazy-filter 402–1289 vs 201–512. **Payoff is negative at this pin.** Per S-4's decision rule, O18's input: closed-world through binaryen is not a win to harvest in C0 — it is a defect to root-cause in the fork (C4), and until then the pipeline stays open-world -O2/-O3.

Provenance: tree = lane-m/teavm-c0-measure @ 7377cb83 + this bank; tools: binaryen 132 native (version_132) + JS build for the md5 comparison, Node 24.22.1; legs legB/legB2 (holder 2, invalid arms), legC (stopped), legD/legE (holder 3); loads per arm in `~/workspace/teavm-work/measure/m5c.log` / `m5d.log` / `m5e.log`; 2026-11-10 16:45–17:04 ET for the valid arms.

---

## M21 — RESULT: profile of the one-class build (measured 2026-11-10 17:05–17:16 ET, PROVISIONAL) — M21 COMPLETE

**Runner archaeology (three failure modes, each measured, before the working form):** holder 2's legB/legB2 JFR files record failed invocations (usage print / `/usr/bin/time` absent / `bc` absent in successive script versions). Holder 3's diagnosis: (i) `-p` with only the program classes → `WasmGCDependencies.contributeFiber` NPE (`fiberClass` null — the runner's program class source does NOT fall back to the JVM `-cp` once `-p` is present); (ii) `-p` plus the TeaVM jars → NPE in `RenamingResourceMapper/ClassMappings.apply` (`className` null) from the same `contributeFiber` path; (iii) **working form: no `-p` at all, program classes on the JVM `-cp`** (`-cp "$LIB/*:$SRC/classes"`) — the runner takes its class source from the JVM classpath. Also: the system `jfr` binary is not on PATH in non-login shells; the tools-JDK copy (`~/workspace/tools-jdk/jdk-21.0.13+9/bin/jfr`) is the working one (an earlier "samples=0" reading was this, not an empty recording).

**Subject:** the E2 one-class program (`e2.Main`, the M1-E toy) built by TeaVMRunner `-t wasm-gc -O1` at 0.14.1 — the smallest real TeaVM build in the campaign. 3 runs, JFR `settings=profile`, loads 18.6→2.1 across the leg (labelled; shares, not absolutes, are the deliverable):

| run | wall | build-complete | analyzing | compiling | classes / methods |
|---|---|---|---|---|---|
| 1 | 41.3 s | 31.4 s | 24.8 s | 4.0 s | 82 / 889 |
| 2 | 34.3 s | 26.9 s | 20.2 s | 5.3 s | 82 / 889 |
| 3 | 51.7 s | 41.2 s | 28.4 s | 8.7 s | 82 / 889 |

**Verdict (M21 row of G0.10):** (1) **The one-class build's cost is ~75–85% dependency ANALYSIS** (class loading, ASM parsing, dependency-graph construction over the closure), ~15–25% compiling/rendering. The "one-class" program still pays for an 82-class / 889-method closure — there is no small-build fast path in the stock runner; the fixed cost is the closure analysis, which is exactly what C1's incremental/cached build work (the runner's `-c` cache dir exists but is unused by our pipeline) would have to attack. (2) **The JFR top-frame profile is flat**: 191–217 execution samples per run, no method above ~6% in any run; the leaders rotate among `PhiUpdater`, ASM `ClassReader`, `ProgramParser`, `ZipFile$Source.get` (jar reading), `Arrays.copyOf`, HPPC sets — i.e. the analysis cost is broad-based parsing + graph plumbing + jar I/O, with **no single hotspot** whose optimization moves the build time materially. (3) Absolute times here (27–41 s build-complete) are NOT comparable to the research figure (0.67 s): this box is 1.5 shared CPUs at load1 2–19 during the leg vs the research box; the *split* (≈80/20 analysis/compile, flat profile) is the portable result, and it says the 0.67 s is ~0.5 s of the same analysis on a quiet 4-core box — build-time work in C1 should target caching/incrementality, not a hot method.

Provenance: tree = lane-m/teavm-c0-measure @ 1e5ee2d6 + this bank; tools: JDK 21.0.13 (system java + tools-JDK jfr), teavm-cli 0.14.1 from the pipeline lib; logs `~/workspace/teavm-work/measure/m21g.log`, JFRs `m21/m21g-{1,2,3}.jfr`; 2026-11-10 17:09–17:16 ET.

---

## M18 — hp half RESULT (measured 2026-11-10 17:15–17:34 ET, PROVISIONAL) — M18 COMPLETE

Image: instrument lane's `~/workspace/teavm-work/instrument/out-hp/classes.wasm` (md5 2b8ea3250a18ceb3922faa4aecea9309; built 16:03 ET from the base pipeline). Same 4 engine configs as the bench half; statistic = median of the last 3 in-process reps; raw rows in `~/workspace/teavm-work/measure/m18hp/*.out` (130 ROWs per config). Loads were asymmetric in the same direction as the bench half: N24 default ran first at load1 17–22, later configs at 5–13.

**Two findings:**
1. **The suite truncates at row 27 of 33 in every config**: the run dies at `reflective-call` with the C0 deliverable-5 defect — `Reflector.<clinit>` → `isJava8` → `String.equals` on the null `System.getProperty("java.version")` (`RuntimeError: dereferencing a null pointer`, identical stack in all 4 configs). 26 workloads × 5 reps banked per config; the 7 tail rows (reflective-call, hinted-call, dynamic-var-deref, redef-var-call, atom-swap, str-build, delay-deref) are **unmeasurable on this image** — the image's main takes no workload filter (arg 1 is reps; a name there throws a radix error), so the tail cannot be reached until the Reflector fix (G0.4, C0-defects/classlib lanes' work) lands in the pipeline that builds this image. The crash's config-independence is itself recorded: it is a classlib defect, not an engine effect.
2. **No engine-config effect is measurable on the 26 banked rows either**: per-row spread across configs has median 4.08× (max 17.3×, `boxed-double-+`), and the ordering tracks run order/load, not flags — N24 default (highest load) is the slowest column on 21 of 26 rows, including rows where the bench half showed the opposite ordering. This **confirms the bench-half verdict from the hp side**: rep-to-rep + load variance swamps every config delta at the current floor; the M8/M18 bench-delta question stays deferred to a re-run under the instrument lane's harness at the C0 checkpoint. The §11.2 recommendation input is unchanged: **adopt Node 26 as the engine floor** on the banked flag facts (both features default-on) + M16 (topology unaffected; swap penalty is codegen-form), with no number in either half of M18 arguing either way.

Provenance: tree = lane-m/teavm-c0-measure @ cda5fd87 + this bank; tools Node 24.22.1 / 26.13.0; loads per config in `m18hp/summary.txt`; 2026-11-10 17:15–17:34 ET.

**Queue state after M18:** DONE — M1, M3, M5, M7, M8, M15, M16, M18 (both halves), M19, M20, M21. REMAINING — M17 build (gate: load1 ≤ 8 AND free RAM ≥ ~4 GB; at this bank load1 ~12, avail RAM ~1.7 GB — not met), M1 remainder (precise-run clean time-to-OOM, quiet box / J venue need already named).

---

## HOLDER 3 CLOSE-OUT (2026-11-10 ~18:08 ET, PROVISIONAL) — G0.10: 11 of 12 M rows banked; M17 gate-blocked

**Banked by holder 3 (this session, 16:15–18:08 ET):**
- **M5 COMPLETE** (@ 1e5ee2d6): closed-world bisect on a runnable toolchain — binaryen 132 `--all-features` output is V8-unrunnable for two independent reasons (custom descriptors; compact-imports packing — byte-verified, JS/native builds byte-identical); runnable set = `--all-features --disable-custom-descriptors --disable-compact-imports` (native binaryen 132 installed via curl). Verdict: flag innocent at -O0; traps at every optimizing level and every individual type pass; payoff of the only running cw pipeline (-O0) is negative vs plain -O3 on all 4 subset rows. GUFA arm not run (its ambiguity precondition does not hold).
- **M21 COMPLETE** (@ cda5fd87): one-class build profiled — 75–85% dependency analysis, flat JFR (no method > ~6%), no hotspot; the TeaVMRunner `-p` failure modes (fiberClass null / ClassMappings NPE) and the working no-`-p` form are named in the section for C1.
- **M18 hp half COMPLETE** (@ d1dcacb3) — M18 now complete both halves: 26 workloads × 5 reps × 4 configs banked; suite truncates at reflective-call in every config (the G0.4 Reflector defect in this image; 7 tail rows unmeasurable until that fix reaches the image's pipeline); no engine-config effect measurable (spread tracks load order) — bench-half verdict confirmed from the hp side; Node 26 floor recommendation stands.
- Pickup (@ 7377cb83): holder 2's unbanked legB/legB2 tail recovered from heavy-legs.txt + work dir (M21 invalid, M5 arms unrunnable, legB2 still running) — nothing banked was redone.

**REMAINING (exactly two items):**
1. **M17 build — NOT STARTED, gate-blocked, mechanism armed.** Prep + inputs re-verified by holder 3 (GraalVM 25.0.4+7.1 native-image + svm-wasm present; bench2 app classes + clojure-1.12.0/spec/core.specs jars present in the leak build-base tree). Build script ready: `~/workspace/teavm-work/measure/run-m17.sh` (change-list steps 1–2; wall + peak-RSS sampled; failure output = the verdict per step 5). Start gate (banked): load1 ≤ 8 AND avail RAM ≥ ~4 GB, two consecutive minutes. **The gate never opened during holder 3's watch (17:35–18:06 ET, 32 checks): load1 was often fine (0.8–8) but available RAM peaked at 3,541 MB and sat mostly at 0.6–2.9 GB while sibling lanes cycled heavy legs (c0-leak, c0-defects chains) — log `~/workspace/teavm-work/measure/m17-gatewatch.log`.** A gatewatch is ARMED (pid 74499 at bank time, 180 checks ≈ 3 h from 18:06 ET): on two consecutive gate passes it files the legH claim in heavy-legs.txt and launches run-m17.sh detached (log `~/workspace/teavm-work/measure/m17.log`, build log `m17/build.log`). Whoever holds the seat when it lands banks: build outcome + (on success) change-list steps 3–4 (run the produced .wasm on the 4 named bench2 rows under Node 24, compare vs M8/M18's TeaVM rows; **if Web Image beats TeaVM outside the noise floor, STOP and surface at the top of the return — D2 opens**). If the gatewatch lapses without firing, re-arm it in the next quiet window; do not lower the RAM gate — a 3 GB-heap native-image start at <4 GB available is the M1 precise-run box-kill pattern.
2. **M1 remainder — precise-run clean time-to-OOM still owed** (unchanged from holder 1/2): needs a quiet box with no competing ≥5 GB JVM, or the J venue — the venue need (job spec, script, deliverable) is already named in the M7 section of this report for the campaign coordinator to route. The growth signature (the decision-relevant part) is already banked in M1-D.

**G0.10 status: M1 ✓ (remainder above), M3 ✓, M5 ✓, M7 ✓, M8 ✓, M15 ✓, M16 ✓, M17 ✗ (gate-blocked, armed), M18 ✓, M19 ✓, M20 ✓, M21 ✓.** All holder-3 numbers PROVISIONAL until C0-instrument's G0.1 passes on the merged tree.

Provenance: tree = lane-m/teavm-c0-measure @ d1dcacb3 + this bank; tools as header + native binaryen 132 + GraalVM 25.0.4+7.1 (verified, unused); 2026-11-10 18:08 ET.

---

## HOLDER 4 PICKUP (2026-11-10 20:39 ET, PROVISIONAL) — unit: M17 corrected retry + M1 remainder spec

Holder 4 of the C0-measure seat, inheriting branch @ f6752dacefcf and this report whole. Banked state confirmed: 11 of 12 G0.10 rows DONE (M1 with remainder, M3, M5, M7, M8, M15, M16, M18 both halves, M19, M20, M21). Not redone.

**Verified firsthand at pickup:**
- **Holder 3's armed gatewatch DID fire** at 19:10 ET 2026-11-10 (gatewatch log check 64: load1 4.66, availMB 5539, two consecutive passes) and launched legH (`START c0-measure legH-m17-webimage` in heavy-legs.txt). The build **failed at [1/8] Initializing, native-image exit 1, wall 25.2 s, peak RSS 645.38 MB** — NOT a resource kill, NOT the closed-world refusal. Verbatim from `~/workspace/teavm-work/measure/m17/build.log` (preserved by holder 4 as `m17/build-attempt1.log` before any retry overwrites it):
  `Error: 'wasm-as' not found on the system path. Please extend the PATH environment variable so that it provides a Wasm assembler executable called 'wasm-as'.` / `Error: A custom path to the wasm-as executable can be set with the -H:WasmAsPath=<path> command-line option`
- **wasm-as exists on this box, verified firsthand:** `~/workspace/teavm-work/measure/m5/binaryen-native/bin/wasm-as --version` → `wasm-as version 132 (version_132)` (native binaryen 132, installed by holder 3 for M5). The defect was PATH only.
- **Corrected retry prepared:** `run-m17.sh` now exports `PATH=<binaryen-native>/bin:$PATH` AND passes `-H:WasmAsPath=<binaryen-native>/bin/wasm-as` to native-image (both routes, so a PATH scrub inside the tool cannot recur). Everything else in the script is holder 3's banked change list unchanged (GraalVM 25.0.4+7.1, `-J-Xmx3g`, classpath = leak build-base bench2 app classes + clojure-1.12.0/spec/core.specs jars, main class `bench2`, `-o m17-bench`).
- **Stale legH claim closed** by holder 4 in heavy-legs.txt (END line, 2026-11-10 20:40 ET, naming the wasm-as failure).
- **Gate at pickup:** load1 3.06–4.64 (passes ≤ 8) but avail RAM 1,213–1,372 MB — the ≥ ~4 GB RAM gate is **NOT met** (host-level available memory is volatile on this shared box; it read 5,539 MB at the 19:10 fire). A holder-4 gatewatch is ARMED (`~/workspace/teavm-work/measure/m17-gatewatch4.sh`, log `m17-gatewatch4.log`, 180 checks ≈ 3 h from 20:40 ET): on two consecutive gate passes (load1 ≤ 8 AND avail ≥ 4,096 MB, 60 s apart) it files the `legH2-m17-webimage-retry` claim and launches the corrected `run-m17.sh` detached (log `~/workspace/teavm-work/measure/m17-retry.log`, build log `m17/build.log`). The RAM gate is NOT lowered.

## M1 REMAINDER — precise-run clean time-to-OOM: exact J-venue job spec (drafted 2026-11-10 by holder 4, for the coordinator to route)

Status of the item: the growth signature is banked (M1-D above: `Transition` ×44, `int[]` bytes ×114 histo-4→9; process SIGKILLed at ~8 min with live heap only 365 MB of a 5 GB cap while a sibling 5 GB JVM was resident — a box kill, not a Java OOM). What remains is exactly one number set: **clean time-to-OOM (or completion) + the full histogram growth table with no competing ≥5 GB JVM resident.** Holder 4 did NOT take it on hatch: the M1 quiet-window bar (load1 < 3 sustained AND avail RAM ≥ 6 GB) never held during this seat (avail peaked ~1.4 GB at pickup; the box carries sibling lanes' JVMs). The spec below is the deliverable; routing is the campaign coordinator's via the fleet coordinator (this lane files nothing to the job-agent inbox itself, per the 2026-11-10 15:10 ET routing note).

**J job spec (exact):**
- **Venue:** J (j.slaa.us) via the job-agent router, filed by the campaign coordinator. One job, no parallel sibling JVM ≥ 5 GB on the venue for the job's duration.
- **Inputs (from hatch, all present and verified by holder 4):** the M1 stock-0.16.0 pipeline work dir `~/workspace/teavm-work/measure/m1/work-016s/` (compiled driver/stubs/plugin/table/res/app classes + `lib/` with the 0.16.0 jars and clojure-1.12.0/spec.alpha-0.5.238/core.specs.alpha-0.4.74) and the runner script `~/workspace/teavm-work/measure/m1/run-precise.sh`. The script is self-contained except two hatch-local paths the venue copy must repoint: `JAVA_HOME`/`PATH` → the venue's JDK 21 (script currently names `~/workspace/tools-jdk/jdk-21.0.13+9`), and the `cd` target → the staged work dir. No other edits: heap, GC, histogram cadence and class are the measurement.
- **Command (as in run-precise.sh):** `java -Xmx5g -XX:+UseParallelGC -cp "$W/c/driver:$W/c/stubs:$W/c/plugin:$W/c/table:$W/c/res:$W/c/app:<clojure jars>:$W/lib/*" spike.Build bench out-precise false 1` (fast=false / SIMPLE = precise analysis), with `jcmd <pid> GC.class_histogram` snapshots every ~20 s into `histo/histo-<n>.txt` + `histo/times.txt` (ET timestamps + load), run detached with the full log preserved.
- **Deliverables (banked back into this report's M1 section):** (1) exit mode — Java `OutOfMemoryError` vs completion vs external kill, with the exact exit line; (2) wall time from start to exit; (3) the histogram growth table (total live, `int[]` count/bytes, `Transition`, `DependencyNode`, `Variable` per sample) in the M1-D format; (4) provenance: venue, JDK version, load at start/end, ET start/end.
- **Acceptance:** a run whose only ≥5 GB JVM is this one. If the venue run is also externally killed, that fact + the killer evidence is the banked result and the item re-queues — it does not silently pass.
- **Do-not-double-run:** if the coordinator instead grants a genuine hatch quiet window (load1 < 3 sustained, avail ≥ 6 GB, claim filed, detached + log), the same script runs there and the J job is withdrawn; exactly one venue executes it.

Provenance (pickup + spec): tree = lane-m/teavm-c0-measure @ f6752dacefcf + this bank; tools: wasm-as/binaryen 132 native (verified above), GraalVM 25.0.4+7.1, Node v24.22.1, JDK 21.0.13; load1 3.06–4.64, avail RAM 1.2–1.4 GB at pickup; 2026-11-10 20:39–20:45 ET. All numbers PROVISIONAL until G0.1 passes.

---

## M17 — RESULT: GraalVM Web Image spike (measured 2026-11-10 19:10 + 23:14–23:26 ET, PROVISIONAL) — M17 COMPLETE, verdict banked

**Attempt 1 (holder 3's armed gatewatch, fired 19:10 ET, load1 4.66 / avail 5,539 MB):** build failed at [1/8] Initializing, native-image exit 1, wall 25.2 s, peak RSS 645.38 MB — `'wasm-as' not found on the system path` (verbatim in the pickup section above; log preserved as `m17/build-attempt1.log`). A PATH defect, not a product result.

**Attempt 2 — the one corrected retry (holder 4):** `wasm-as` verified firsthand (`~/workspace/teavm-work/measure/m5/binaryen-native/bin/wasm-as --version` → `wasm-as version 132 (version_132)`); `run-m17.sh` corrected to put binaryen-native/bin on PATH **and** pass `-H:WasmAsPath=<…>/wasm-as`. Gatewatch history: holder 4's watch ran 20:40–22:44 ET (125 checks; load1 mostly 0.7–5, avail RAM 0.2–3.4 GB — host-level pressure outside this cell; the ≥4,096 MB gate never held for two consecutive minutes) and was **killed by a platform restart at ~22:45 ET** (box uptime 1 min on re-check); re-armed immediately (fresh 180-check watch, log `m17-gatewatch4.log`). **The re-armed watch FIRED at check 29, 23:14:04 ET** (checks 28–29: load1 4.14/3.99, avail 6,528/6,163 MB — two consecutive passes), filed claim `legH2-m17-webimage-retry` and launched the corrected build detached.

**Build: SUCCESS.** `native-image exit 0, wall 177.7 s, peak RSS ~1.78 GB` (build's own line: `Peak RSS: 1.78GB`; script-sampled 1,740,120 KB). All 8 steps completed: analysis found **3,628 types, 4,915 fields, 17,699 methods reachable** (1,118 types / 464 methods registered for reflection); the feared closed-world refusal of Clojure did **NOT** occur at analysis time. Artifacts (`~/workspace/teavm-work/measure/m17/`): `m17-bench.js` 94,680 B (JS host), `m17-bench.js.wasm` 9,800,364 B (image 9.90 MB total: 6.62 MB image heap / 3.28 MB other data), `m17-bench.js.wat` 224 MB (build info). Full log: `m17/build.log`; driver log: `~/workspace/teavm-work/measure/m17-retry.log`. LOAD-START 3.99/4.12/3.06 freeMB=6163; LOAD-END 6.13/5.38/3.75.

**Run (change-list steps 3–4): all 4 named bench2 rows FAIL at startup under Node v24.22.1** — `node m17-bench.js <row> <reps>` (reps as M8: reduce-map-range 3, hash-map-assoc 3, fib-25 10, sort 5), each **exit 1 in <1 s**, identical output (20 lines; raw files `~/workspace/teavm-work/measure/m17-run/<row>.out`). Verbatim (fib-25.out, frames elided here only for the JS backtrace helpers — full text in the raw file):

```
Exception in thread "main" java.lang.ExceptionInInitializerError
Caused by: java.io.FileNotFoundException: Could not locate clojure/core__init.class, clojure/core.clj or clojure/core.cljc on classpath.
```

**Reading:** bench2's gen-class main bootstraps `clojure.core` at runtime; Clojure's RT locates `clojure/core__init.class` **as a classpath resource**, and this native-image build embedded no jar resources (no resource-config / `-H:IncludeResources` was in the banked change list — the build's image heap holds the clojure *classes* as code, 638.53 kB attributed to clojure-1.12.0.jar in the origin table, but the resource lookup path has nothing to find). So the spike's shape is: **Web Image compiles the Clojure bench cleanly (closed-world analysis passes — the M17 prep's named risk does not materialize) and the image starts under Node, but cannot bootstrap clojure.core without resource configuration.** The known-class fix (embed `clojure/**` resources via resource-config, rebuild) is a **third build iteration and is outside this unit's cap** (brief: one corrected retry; a second distinct failure is the verdict, no third iteration) — it is named here as the exact follow-up if the coordinator wants M17 extended; it is NOT run.

**D2 check:** Web Image produced **no row times at all**, so it does not beat TeaVM's M8/M18 rows (N24 default medians: reduce-map-range 1264.4, hash-map-assoc 4076.4, fib-25 400.9, sort 828.4 ms) on any row, inside or outside the noise floor. **D2 does NOT open.** No STOP condition triggered.

**M17 verdict (G0.10 row):** GraalVM Web Image (Oracle GraalVM 25.0.4+7.1, svm-wasm) is a *plausible but unproven* Clojure host at this pin: AOT compilation of the full clojure.core bench succeeds in 177.7 s at 1.78 GB peak on this box, but the stock invocation yields an image that cannot start the Clojure runtime (unembedded resources). Cost of the next probe is priced: one rebuild with resource-config + the same 4-row run (~5 min of box time in a gate window).

Provenance: tree = lane-m/teavm-c0-measure @ 397984e9 + this bank; tools: GraalVM 25.0.4+7.1 native-image + svm-wasm, binaryen 132 native (wasm-as version_132), Node v24.22.1; loads/avail as above; 2026-11-10 23:14–23:26 ET.

---

## HOLDER 4 CLOSE-OUT (2026-11-10 23:30 ET, PROVISIONAL) — G0.10: 12 of 12 M rows banked

**Banked by holder 4 (this session, 20:39–23:30 ET):**
- **Pickup + M1 remainder J-venue job spec** (@ 397984e9): holder 3's gatewatch fire and the wasm-as attempt-1 failure verified firsthand; stale legH claim closed; M17 corrected retry prepared (PATH + `-H:WasmAsPath`, wasm-as 132 verified) and gatewatch armed; the exact J job spec for the M1 precise-run clean time-to-OOM drafted in full (command, inputs, deliverables, acceptance, do-not-double-run) for the coordinator to route — the hatch quiet-window alternative did not occur during this seat (avail RAM < 3.5 GB for all but the 23:14 fire window, which M17 held; load1 < 3 sustained with avail ≥ 6 GB never co-occurred).
- **M17 COMPLETE** (section above): attempt 2 build exit 0 (177.7 s, 1.78 GB peak, 9.90 MB image); all 4 bench rows exit 1 at clojure.core resource bootstrap — second distinct failure = the verdict per the brief's cap; the resource-config rebuild is named, priced, and NOT run. **D2 does not open** (no Web Image row times exist to beat TeaVM's).

**Stretch — M18 hp tail rows: CHECKPOINT-OWED, not attempted.** Precondition check by holder 4: the stretch requires rebuilding the hp image from the *current campaign tip* with the G0.4 Reflector fix merged (branch lane-m/cohost-on-eve-0931). This seat's worktree is the d510e96d-based copy (pre-fix pipeline — rebuilding there would re-produce the image that truncates at reflective-call, a phantom measurement), and the coordinator's local wt (`~/workspace/teavm-coord/wt`) could not be verified firsthand to carry the fix in `multi-bodied/teavm/fix/` (grep for the java.version property fix: no hits there at 23:25 ET). Named for the coordinator: supply/confirm the merged-tip tree, then the rebuild + 7 rows × 4 configs runs as its own claimed heavy leg (~6 min of runs on top of one hp pipeline build).

**G0.10 status: M1 ✓ (remainder = J spec banked above, awaiting coordinator routing), M3 ✓, M5 ✓, M7 ✓, M8 ✓, M15 ✓, M16 ✓, M17 ✓ (verdict above), M18 ✓ (hp tail rows checkpoint-owed as stretch, above), M19 ✓, M20 ✓, M21 ✓.** All holder-4 numbers PROVISIONAL until C0-instrument's G0.1 passes on the merged tree.

Provenance: tree = lane-m/teavm-c0-measure @ 397984e9 + this bank; tools as M17 section; 2026-11-10 23:30 ET.

---

## HOLDER 5 — M17 FINAL ITERATION: resource-inclusion rebuild + D2 comparison (change list banked BEFORE the build, 2026-11-10 23:26 ET, PROVISIONAL)

Holder 5 of the C0-measure seat, inheriting branch @ d85ece9b and the report whole. G0.10 is COMPLETE (12/12, holder 4). This unit is ONLY the M17 comparison plan decision D2 needs: ONE resource-inclusion rebuild (the last M17 iteration — no fourth build under any outcome), then the 4 named rows vs TeaVM.

**Resource set chosen from the classpath jars' ACTUAL listings (measured before building, 2026-11-10 23:26 ET):**
- Classpath (run-m17.sh, unchanged): `leak/build-base/c/app` (bench2 classes only, no resources) + `clojure-1.12.0.jar` + `spec.alpha-0.5.238.jar` + `core.specs.alpha-0.4.74.jar`.
- `clojure-1.12.0.jar` non-class resources: 49 `.clj` files, ALL under `clojure/` (`clojure/core.clj`, `core_print.clj`, `core_deftype.clj`, `core_proxy.clj`, `gvec.clj`, `string.clj`, `set.clj`, `walk.clj`, `data.clj`, `edn.clj`, …) + `clojure/version.properties`. Zero `.cljc`.
- `spec.alpha-0.5.238.jar`: 3 `.clj`, all under `clojure/` (`clojure/spec/alpha.clj`, `clojure/spec/gen/alpha.clj`, `clojure/spec/test/alpha.clj`).
- `core.specs.alpha-0.4.74.jar`: 1 `.clj` (`clojure/core/specs/alpha.clj`).
- Every resource bench2's bootstrap can read lives under `clojure/`; RT's failing probe (`clojure/core__init.class`, `clojure/core.clj`, `clojure/core.cljc`) is inside that tree.

**Change list (exactly this, nothing else):**
1. `run-m17.sh` copied to `run-m17-res.sh`: identical to holder 4's corrected script (GraalVM 25.0.4+7.1 native-image `--tool:svm-wasm`, `-J-Xmx3g`, binaryen-native/bin on PATH + `-H:WasmAsPath`, same classpath, main `bench2`) PLUS one option: `-H:IncludeResources=clojure/.*` (regex form verified against the GraalVM launcher's own on-disk native-image.properties, which uses `-H:IncludeResources=com/oracle/svm/driver/launcher/.*`). Output renamed `-o m17-bench-res` so attempt-2 artifacts are not overwritten.
2. Build ONCE under the banked start gate (load1 <= 8 AND avail RAM >= 4096 MB, two consecutive checks 60 s apart; gatewatch armed, RAM gate NOT lowered). Record wall, peak RSS, artifact sizes, reachable counts.
3. Run the 4 named rows under Node v24.22.1, same invocation and reps as holder 4 / M8: `node m17-bench-res.js <row> <reps>` — reduce-map-range 3, hash-map-assoc 3, fib-25 10, sort 5. Statistic = median of the last 3 in-process reps (M8/M18). Raw outputs banked in `~/workspace/teavm-work/measure/m17-run-res/`.
4. Verdict vs TeaVM N24 default (PROVISIONAL): reduce-map-range 1264.4, hash-map-assoc 4076.4, fib-25 400.9, sort 828.4 ms. Geomean < 1.0x clearly with no row catastrophically worse = D2 OPENS (STOP, top of return). Within noise / worse = "no measurable win, D2 does not open". A NEW distinct run failure = the final M17 verdict, banked verbatim. No fourth build under any outcome.

Provenance (change list): tree = lane-m/teavm-c0-measure @ d85ece9b + this bank; tools: GraalVM 25.0.4+7.1, binaryen 132 native, Node v24.22.1; load1 3.06, avail RAM 6,129 MB at change-list time; 2026-11-10 23:26 ET. All numbers PROVISIONAL until G0.1 passes.

## M17 FINAL ITERATION — RESULT (measured 2026-11-10 23:27–23:33 ET, PROVISIONAL) — M17 CLOSED, final verdict banked

**Resource rebuild: SUCCESS.** Gatewatch armed 23:26 ET, FIRED at check 2, 23:27:32 ET (checks 1–2: load1 3.78/4.08, avail 6,404/6,265 MB — two consecutive passes; claim `legH3-m17-webimage-resources` filed in heavy-legs.txt and END-logged at build completion). `run-m17-res.sh` = holder 4's corrected script + `-H:IncludeResources=clojure/.*` + output `m17-bench-res`. Build: **native-image exit 0, script wall 275.1 s** (build's own line: `Finished generating 'm17-bench-res' in 4m 29s`), **peak RSS 1.87 GB** (build's line; script-sampled 1,827,928 KB), reachable counts IDENTICAL to attempt 2 (**3,628 types, 4,915 fields, 17,699 methods; 1,118 types / 464 methods registered for reflection**). Resources embedded: **4,269 resources, 9.76 MB byte[] for embedded resources; image heap 17.31 MB**. Artifacts (`~/workspace/teavm-work/measure/m17/`): `m17-bench-res.js` 94,680 B, `m17-bench-res.js.wasm` **20,643,990 B** (attempt 2: 9,800,364 B), `m17-bench-res.js.wat` 262,245,766 B. Logs: `m17/build-res.log`, driver `~/workspace/teavm-work/measure/m17-res.log` (note: that driver's tail still reads attempt 2's `build.log` — a script cosmetic; build-res.log is authoritative). LOAD-START 4.08/3.75/3.54 freeMB=6262; LOAD-END 8.88/5.78/4.30.

**Run: all 4 named rows FAIL at startup on a NEW, DISTINCT cause** — `node m17-bench-res.js <row> <reps>` under Node v24.22.1 (reps 3/3/10/5 as M8), each **exit 1 in 0.8–1.3 s**; the four stderr files are **byte-identical** (md5 ecb697c017b57adf5a2867a682953989, 30 lines each; raw: `~/workspace/teavm-work/measure/m17-run-res/<row>.err`, summary.txt alongside). Verbatim cause chain (all 4 rows):

```
Exception in thread "main" java.lang.ExceptionInInitializerError
Caused by: clojure.lang.Compiler$CompilerException: Syntax error compiling . at (clojure/core.clj:20:8).
Caused by: java.lang.ClassNotFoundException: clojure.lang.PersistentList
```

**Reading:** the resource fix WORKED as far as it went — RT now LOCATES `clojure/core.clj` (holder 4's FileNotFoundException is gone; the embedded 4,269 resources are found) and begins **compiling clojure.core from source at runtime**. That compile dies at its first form-level class resolution (core.clj:20:8): `clojure.lang.PersistentList` is not loadable by name in the closed-world image — runtime source compilation resolves classes through class-by-name loading that the AOT image's reachability/reflection set (built around bench2's AOT-compiled entry) does not satisfy. This is a categorically different wall from both prior attempts (attempt 1: wasm-as PATH; attempt 2: unembedded resources): it is the closed-world vs runtime-compiler wall, and clearing it would need reachability/reflection metadata for Clojure's runtime compiler path — a further iteration the brief explicitly caps out.

**Final M17 verdict (G0.10 row, per the brief's cap — THIS WAS THE LAST M17 ITERATION, no fourth build):** GraalVM Web Image (Oracle GraalVM 25.0.4+7.1, svm-wasm) AOT-compiles the full Clojure bench cleanly (275.1 s, 1.87 GB peak) and, with `clojure/**` resources embedded, starts and locates clojure.core — but cannot bootstrap it: runtime source compilation of core.clj fails on closed-world class-by-name resolution (`ClassNotFoundException: clojure.lang.PersistentList` at core.clj:20:8). **Web Image produced no row times.**

**D2 check:** with no Web Image row times, there is nothing to beat TeaVM's N24 default rows (reduce-map-range 1264.4, hash-map-assoc 4076.4, fib-25 400.9, sort 828.4 ms, PROVISIONAL). **D2 does NOT open.** No STOP condition triggered.

## HOLDER 5 CLOSE-OUT (2026-11-10 23:33 ET, PROVISIONAL)

- **Unit complete, exactly as briefed:** resource set chosen from the classpath jars' actual listings BEFORE building (banked @ 8c87dc5e); ONE rebuild under the unchanged start gate (fired 23:27 ET, RAM gate not lowered); the 4 named rows run under Node v24.22.1 with the M8 reps; final verdict = the NEW distinct run failure above, banked verbatim. No fourth build was made or will be made by this lane.
- **M17 arc, complete:** attempt 1 PATH defect (wasm-as) → attempt 2 build success, resource-lookup failure (FileNotFoundException) → attempt 3 (final) build success with 4,269 resources embedded, resource lookup cured, bootstrap dies one layer deeper on closed-world class-by-name resolution during runtime compilation of core.clj. Each layer was measured, none was a rumor.
- **G0.10 remains 12/12 COMPLETE** (holder 4); this unit closes the M17 comparison D2 needed: **no measurable win exists — D2 does not open.**

Provenance: tree = lane-m/teavm-c0-measure @ d85ece9b + holder-5 banks (change list @ 8c87dc5e, this bank); tools: GraalVM 25.0.4+7.1 native-image + svm-wasm, binaryen 132 native (wasm-as version_132), Node v24.22.1; loads/avail as above; 2026-11-10 23:27–23:33 ET. All numbers PROVISIONAL until C0-instrument's G0.1 passes on the merged tree.
