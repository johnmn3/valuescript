# Critique: alignment of TEAVM-COMPILER-PLAN.md with the operator and the house rules

Independent critic, 2026-11-10, about 11:15 AM ET, worktree `/home/user/mb931` (branch `lane-m/cohost-on-eve-0931`),
load average 0.11–0.79. Lens: the operator's words, CLAUDE.md rule 12 (memory law), rules 15/17/18/19/24/25, the
RULING-*.md files and IMPL-PLAN.md §5. I read the plan in full (1,098 lines), RULING-V.md, RULING-DEFAULT-FLOW.md,
IMPL-PLAN.md §5, STATUS.md banks 20–22, the relevant parts of research reports 01, 02, 03, 06, 07 and 08, and the
TeaVM 0.14.1 sources named below. I did not edit the plan.

Provenance tags: **[ran it]** = I ran it this session; **[read in source: path:line]**; **[read in doc: path]**;
**[inference]**.

The plan is strong on measurement. It corrects reports 03, 04 and 07 where its own checks disagree, keeps effort
numbers out, and puts a command-and-condition gate on every stage. The required changes below are where it departs
from the operator's words or the house law. They are ranked by how much of the design each one moves.

---

## Required changes (ranked)

### 1. Say where Clojure's global runtime state lives across thread-instances. Today the plan breaks stock semantics.

**What is wrong.** The plan runs one Wasm GC instance per thread, and every Clojure object is confined to its instance
(§3.8; §10 rows "Clojure objects…" and "Clojure's own call-site caches…"). It never says where these live:
namespace mappings, Var roots, protocol impl tables, `MultiFn` method tables, the keyword/symbol intern table and the
class registry. If each instance holds its own copy, then a `def`, `alter-var-root`, `extend` or `defmethod` run on
worker A is invisible on worker B. On the JVM, Var roots and namespace maps are shared by every thread. That is the
`:jvm` reference the plan itself names as the semantics to follow (§7 C7 deliverable 5; §11 "behave exactly as stock
Clojure").

**Evidence.**
- [read in doc: TEAVM-COMPILER-PLAN.md] The word "namespace" appears only for ns-init timing (lines 64, 595).
- Var roots appear only as speculation targets (lines 46, 219, 695). No row of §10 places them.
- G7.1 tests redefinition "against running AOT, T0 and T2 code" on one seat. No gate defines on one worker and calls
  from another.
- [read in doc: CLAUDE.md rule 11] "Slab data is shared. JS heap is not … New data structures should be slab-resident
  if they need to be visible cross-thread."
- [read in doc: IMPL-PLAN.md §5] The memory law, verbatim: "state lives in atoms."

**Change.**
- Add a §3.8 subsection and a §10 row that put the shared runtime tables (namespace mappings, Var roots, protocol and
  multimethod tables, the run-time class registry, and the intern table if it is shared) in Eve atoms.
- Per-instance copies become caches. They are invalidated by the dependency epochs the plan already designs (C7),
  which then serve cross-thread correctness as well as speculation.
- Values that cannot be represented in Eve travel as {fn class, captured Eve values}, the closure-transport shape of
  C10.
- Add gate G7.5: `defn`/`alter-var-root`/`extend`/`defmethod`/`deftype` on worker A, observed on worker B at its next
  call or back-edge, with results equal to the JVM seat run with two threads.

### 2. Drop the JVM-sidecar option and make the body's host surface wasm-only. D2 is already answered.

**What is wrong.** There are three related departures.
- C8 and M9 keep "the fork compiled to wasm (**or JVM sidecar**)" as the run-time compiler body (§3.1 diagram; C8
  deliverable 1; R10).
- The module keeps TeaVM's JS runtime glue and 51 JS imports with no plan to retire them.
- C10's only continuation path is JSPI, a JavaScript-promise API, with "WasmFX later".

**Evidence.**
- RULING-V correction, operator verbatim: "It needs to be in wasm." and "IDK why OpenLDK was brought in. I never
  suggested that." A native JVM process at run time is the same shape that correction removed [read in doc:
  RULING-V.md, CORRECTION].
- Full-WASM directive, operator 2026-06-10: "modules must run under wasmtime and our local wasm runtimes, with no
  permanent JS legs … host imports … must stay optional / WASI-shapeable so modules can instantiate hostless" [read in
  doc: /home/user/mb931/CLAUDE.md, "Session-specific notes"].
- Operator 2026-10-12: "We have a wasmtime host. And we have a node host. For node, we can use JS." The same file
  adds: "A wrapper supplies imports and moves bytes; it decides nothing a program means" [read in source:
  vs/CLAUDE.md:64-69].
- IMPL-PLAN §5, the minimal-embedder ruling: "the embedder decides nothing a program means. Widening the table is a
  ruling question" [read in doc: IMPL-PLAN.md §5].
- The bench module has 51 imports: `teavmJso` 26, `wasm:js-string` 7, `teavm` 6, `teavmMath` 3, `teavmMemory` 3,
  `teavmConsole` 2, `teavmDate` 2, `teavmAsync` 1, `env` 1 [ran it: `wasm-tools print
  /home/user/w/tvm1/out/bench/classes.wasm`].
- The glue, `wasm-gc-runtime.js`, is 1,174 lines [ran it: `unzip -p …/teavm-core-0.14.1.jar …/wasm-gc-runtime.js |
  wc -l`].
- The glue does program computation. Keyword interning goes through JS `WeakRef` (15.2% of hash-map) [read in doc:
  07 §5.3]. Math goes through `teavmMath`. Console encoding goes through `teavmConsole`, which is where the open
  `println` defect sits.
- wasmtime is not installed on this box [ran it: `which wasmtime` → exit 127].

**Change.**
- Remove "or JVM sidecar" from §3.1, C8, R10 and M9. M9 becomes "fork-in-wasm compile latency", measured.
- Move D2 into §11's "already answered" list: the `:clj` body runs on both hosts.
- Add to C1:
  - an import inventory, classifying each of the 51 imports as either a byte mover or computation;
  - moving the computation into the module (intern table, math, console encoding, string operations on the
    non-js-string path);
  - gate **G1.9**: the image instantiates and runs bench2 under wasmtime with a non-JS embedder (install wasmtime
    first; IMPL-PLAN §5 says "not installed is a step, never a stop").
- C10 needs a continuation path that runs on wasmtime. Candidates: stack switching, available at Tier 3 on x86_64
  Linux [read in doc: 03 §3]; or the selective coroutine transform. JSPI stays as the Node fast path.
- C11's "non-V8 host speculation layer if D2 requires it" becomes a committed deliverable. Report 03 §4.5 says
  Cranelift does no profile-guided speculation.

### 3. §10 rates TeaVM's memory-0 allocator "Compliant". It is not: we own it, and it has an intrusive free list.

**What is wrong.** Row 1 of §10 says TeaVM's intrusive free list in memory 0 is "Compliant; the separation is
required." Rule 12 does not limit itself to Eve memory. It "appl[ies] to every allocator, builder, and pool in the tree
… any new one". Once we hard-fork TeaVM (C1 deliverable 1), its allocator is in our tree.

**Evidence.**
- TeaVM's `Heap` threads `HeapNode` records through freed blocks and coalesces neighbours through those records
  [read in source: core/org/teavm/runtime/heap/Heap.java:227-256 (`allocFromFreeRecord`), `release` below it]. That is
  an intrusive free list.
- Its only Wasm GC user is `ByteBuffer.allocateDirect` [read in source:
  classlib/org/teavm/classlib/java/nio/TByteBuffer.java:52-61].
- Memory is released when a JS finalization registry fires (`TJSBufferHelper.WasmGC.register` →
  `TByteBufferNative.release` → `Heap.release`) [read in source: TByteBuffer.java:59-60;
  TByteBufferNative.java:52-60]. That is a host-side liveness mechanism outside the retire walk.
- CLAUDE.md rule 12 bullet 3: "Free lists are external / out-of-band, never intrusive."

**Change.**
- Re-verdict the row as **non-compliant; replaced in C1**.
- Back direct buffers either with GC byte arrays, or with Eve blocks built through Eve builders (the plan's own
  Panama row: "allocation only through Eve builders").
- Delete memory 0's `Heap` from the fork, which also removes the 3 `teavmMemory` imports.
- Whether anything in the Clojure image reaches `Heap.alloc` is unknown until someone greps the call graph of the
  image's `Heap.alloc` callers. Make that the first step.

### 4. Settle what the head is, and schedule "one cohost program per thread"

**What is wrong (a): the plan contradicts itself about cohost's boot.**
- §3.11 says "The cohost double boot (`cohost.core` evaluated over the host's core) is not used on this body."
- §3.1's diagram says "cohost boot run HERE (not at run time)", and C3 deliverable 1 says "cohost boot runs at build
  time and is AOT-compiled into the image."
- The operator asked for the layered stack and for one cohost everywhere:
  - "we should be able to run clojure/cohost/clojure/javabox/wasm, and just use the cohost reference jvm target";
  - "the code between all those runtime's could be the same cohost version and code" [read in doc:
    RULING-DEFAULT-FLOW.md, 2026-11-09 ~22:10 ET].
- Dropping cohost's boot makes the `:clj` body the one runtime whose core is not cohost's booted core. That breaks the
  isomorphism.

**What is wrong (b): operator intent item 3 has no stage.**
- Item 3 is "Sharing a thread means sharing a cohost … rather than separate instances in memory."
- §3.11 says only "Its cost is unknown until prototyped." No stage, gate or measurement delivers it.
- Report 06 §3.4 lays out the three levels.
- STATUS bank 20 records points 2 and 3 of the intent as "not started" [read in doc: STATUS.md bank 20].

**Change.**
- Make §3.11 and C3 agree: cohost's boot runs at build time over the AOT core, and its booted result is the head,
  snapshotted (O8).
- Add a C3 gate: the cohost battery runs on the snapshot image and its result equals cohost-from-source on the stock
  JVM (221/221).
- Add a measured deliverable for level 3 (one cohost-facilities module shared by co-resident bodies on one thread).
  Give it a gate and an M-number: a co-resident VS + TeaVM pair on one thread running one copy of the mailbox,
  scheduler and atom layer, with resident size and call cost recorded.

### 5. Five §11 "operator decisions": three are already answered or rest on a misreading (rule 24)

- **D2 (non-V8 hosts): answered.** See change 2: the 2026-10-12 quote, the 2026-06-10 full-WASM directive, and "one
  cohost, isomorphic across … nodes". Apply it; do not ask it.
- **D3 (profile counters): answered.**
  - The operator's own words on 2026-10-29: "I'm okay with using some memo tricks that are kept safe per thread … If
    we keep good acumen to throw away arenas when we're done with them, or other ticks, that keep things thread safe,
    I'm okay with it" [read in source: /home/user/atom.broker/CLAUDE.md:399-405].
  - The plan already treats other per-instance mutable GC-heap state as outside Eve memory: `__cached_class__`,
    vtable slots and epoch globals (§10).
  - The plan needs counters regardless: OSR fires from "a T0/T1 loop counter" (§3.7 item 5), and the deopt-loop cap
    counts deopts (item 6).
  - The default event buffer has an append cursor, which is itself read-modify-write.
  - So D3 is not optional, and the counter shape (per-instance, never published, folded into a fresh value) falls
    under the operator's "memo tricks kept safe per thread." Apply it, and keep the (a)–(d) conditions.
- **D5 (code-domain growth): the premise is a misreading.**
  - The plan reads "We leave the blobs and forget them" as "superseded module bytes accumulate."
  - The memory model says the opposite: "A free clears the block's bitmap bit or merges its class-15 descriptor …
    the bytes stay exactly as they were" [read in source: vs/docs/memory-model.md:51-53]. "Forget" means the bytes are
    not scrubbed. Their space is reused.
  - The recommended remedy, deleting a whole code domain by build ID, is a manual unit lifetime, the arena shape rule
    12 bans ("not by a manual lifetime an arena would impose").
  - Withdraw D5. Replace it with a measurement: drop index entries by `swap!` on the `:disk` code domain, then confirm
    after the flush that the space is reused.
- **D1 (engine floor): an engineering choice, not an operator question.**
  - "Node is fine" leaves the version to the team. Node 24 is installed [ran it: plan §2.4].
  - Once D2 is applied, JSPI cannot be the only continuation path anyway.
  - Decide it in the plan and record the reason.
- **D4 (key/value side block): genuine, but drop the word "sanctioned" until it is quoted.**
  - The DGS1 header says only "decided 2026-10-25", with no operator quote [read in source:
    eve/src/eve/digest.cljc:1-3].
  - CLAUDE.md rule 16 allows "sanctioned" only when cited from an operator ruling, quoted verbatim.
  - Keep D4 as the one open question, scoped to Eve's format.

### 6. The memory-law table (§10) is missing structures and cites rule text this worktree does not contain

**Structures the plan creates that §10 omits:**

| Structure (where the plan makes it) | Issue |
|---|---|
| OSR / tier-up loop counters (§3.7 item 5; O20) | read-modify-write counters; not in the table; see D3 above |
| Deopt-loop cap counts per region (§3.7 item 6) | Where do they live? If the recompile decision is shared across instances, the count must be an Eve atom value, not per instance |
| Event-buffer append cursor (§3.5) | read-modify-write; the row claims "each slot written whole" but is silent on the cursor |
| T0 self-specialising site state (§3.6: "specialises per site (Truffle's lesson)") | mutable per-site IC state; contradicts the "code is the IC … no mutable IC cell" row unless confined per instance and named `ThreadUnsafe…` |
| `satisfies?` memo (O12: "immutable per-protocol map published by CAS") | Which atom: Eve or GC-heap? Not in the table |
| Keyword/symbol intern table (O17: "JS-free"; 07 suggests "eve-backed") | weak entries need a reclaim rule; an Eve-backed weak table would need a liveness question, which rule 12 bans. Must be decided in the table |
| `LazySeq`/`Delay` wait word (C10 item 6) | per-object wait state; place and verdict missing |
| Code-install epoch check (§3.10) | how an instance learns of a code-table change (a poll of an Eve atom?); not in the table |
| Shared Clojure runtime tables (change 1) | not in the table |

**Citation defects:**
- §10 cites "operator quotes of 2026-10-17 and 2026-10-29" and "the carve-out (a)–(d)", linking `../../../CLAUDE.md`,
  which is `/home/user/mb931/CLAUDE.md`. That file has no 2026-10-29 text: `grep -n 2026-10-29` finds nothing there
  [ran it].
- The carve-out is at `/home/user/atom.broker/CLAUDE.md:399` [ran it].
- The plan's "rule 26" (line 909) is likewise absent from the worktree's CLAUDE.md [ran it: grep].

**Change.** Add the rows. Cite the carve-out and rule 26 by the file and line that hold them, or quote them verbatim
in the plan.

### 7. Add the scoreboard, give each stage an expected delta and the measurement that sizes it, and fix the noise floor (rules 15, 18, 19)

**What is wrong.**
- **No scoreboard trajectory.** The operator's scoreboard is the TeaVM/HotSpot ratio, 2.947× geomean on the 8 Stage-1
  rows today [ran it: recomputed from the §2.2 table; jolt/JVM 1.294×]. It appears only at C11.
- **No expected deltas.** No stage states the delta it expects with a basis. Example: G4.5 asks only that rows "move
  by more than the noise floor".
- **Effort is left unknown and then not measured.** §12 correctly says effort is unknown, but rule 19 continues: "then
  go read or measure X." Of the 15 M-measurements, only M14 settles an effort ("the C1 analysis estimate"). The rest
  retire risks. C2–C11 have no measurement that turns their effort into a number.
- **The noise floor is accepted as a law.** The plan sets "a change smaller than … 25%, or 45% … counts as no change"
  (§6 bench protocol). G11 needs geomean ≤ 1.0, but a 25–46% floor cannot tell 1.0 from 1.25. Two rows are too short
  to measure at all: atom-swap at 1.4–1.8 ms and fib at 7.6–16.4 ms. Rule 15: "The verification framework is YOURS to
  fix … A test harness you wrote is not a law of physics."

**Change.**
- Add a §6.0 scoreboard table: one row per stage, holding the geomean and worst-row ratio over hp (33) + bench2 (8) +
  Eve hotpath. Show today's value, each stage's expected delta (a measured basis, such as the 07 semi-space bound for
  C1, or "unknown until M#"), and the achieved value.
- Give every C-stage a sizing measurement: a prototype unit timed on the box, the way M14 sizes C1.
- Make the harness fix part of C1:
  - workloads long enough to measure (scale atom-swap and fib);
  - more processes;
  - a reported confidence interval;
  - a quiet-box requirement. IMPL-PLAN §5: "'calm' requires a banked load1 < 5."
- Add gate **G1.10**: the measured floor is below the smallest delta any later gate must resolve.

### 8. Rule-19 violations, by quote

Each needs its basis in the same sentence, or "unknown until <measurement>".

| Line | Quote | Problem |
|---|---|---|
| 258 | "That gap is the size of the prize for C7." | moves V8's Dart microbenchmark ratio (1.19→1.59) onto Clojure; report 02:188 itself qualifies it "on that workload" |
| 296, 862 | "every shipped system that runs new code inside a Wasm sandbox pairs an interpreter with fresh modules" / "Every shipped sandboxed dynamic runtime …" | a universal claim built on three cited examples |
| 224 | "jank built a **comparable** Clojure-level SSA IR in about six weeks" | "comparable" has no basis; report 08:352 adds "Our effort: unknown until a design doc names the op set and we prototype 2–3 passes", which the plan dropped (also line 861) |
| 861 | "Nobody has one targeting this path." | no citation |
| 885 | "The order is cheapest first" | §12 says effort is unknown for every stage, so the order has no cost basis |
| 952 | "so the door stays open at no extra cost now" | no measurement |
| 865 | "Memory law; nothing to build" | the GC row on wasmtime (change 2) and the memory-0 replacement (change 3) are builds |
| 450, 864 | "V8 already inlines 99% of observed sites" | the 16,807/194 count comes from `--trace-wasm-inlining` on two workloads, fib and lazy-filter [read in doc: 07-measure.md:162]; say so |
| G2.2 | "≤ 10× the JVM's per-shape figure" | the 10× factor has no stated source, against the plan's own line 13 ("Each one names the measured reference it is drawn from") |
| G9.3 | "≤ 2 µs" | the reference is 0.68–0.85 µs guarded; 2 µs has no basis |
| G3.1 | "≤ 0.58 ×" | borrowed from JEP 483's PetClinic, an unrelated workload. As an acceptance bar it is allowed, but the operator said start-up was "stupid slow", so state why the bar is not set from our own M13 |

### 9. "All the new JVM goodies" and "not going to go half ass": no feature may be parked without a stage

**What is wrong.** §5 marks seven features P3 ("P3 = defer", line 416): Amber, the general MethodHandle runtime,
structured concurrency, the Class-File API, the Vector API, the aegraph and custom descriptors. Four of them have Stage
"—". The MethodHandle runtime is "build only on a named consumer". Custom descriptors wait for an external ship date.

**Evidence.** The operator's words; and CLAUDE.md rule 16, "Agents may not mint deferral labels … 'deferred' may be
cited from an existing operator ruling."

**Change.** Give every §5 row a stage and a gate.
- Where a feature depends on an engine feature that has not shipped (custom descriptors, WasmFX), gate the feature
  behind the engine flag on Node 24 or wasmtime and measure it now, rather than parking it.
- The named consumer for MethodHandles exists today: Java libraries called from `:clj` branches.

### 10. Carry IMPL-PLAN §5's standing law into C1

The plan does not mention three items of that law:
- **Journal doctrine:** "the journal-file adapter is part of every body's seat … a body demonstrated without its
  journal engaged is a probe result, not a product body." C1 deliverable 8 (the Eve `:teavm` host row) has no EVJ1
  adapter. The plan uses "journal" only in "no journal" [ran it: grep].
- **Install what's missing:**
  - R5/M7 list `bb` and the Clojure CLI as "neither is here". That is a step, not a risk.
  - wasmtime is the same case (change 2).
- **Numbers:** "startup is measured as the product ships … cold figures as medians of ≥3". G3.1/G3.2 should use cold
  medians, not best-of.

**Change.**
- Add EVJ1 to the `:teavm` seat with a gate: the journal engaged in the G1.7 exchange.
- Install the missing tools in C1.
- Restate the start-up gates in medians.

### 11. Both topologies are deliverables (RULING-V); only Route 2 has a gate

**What is wrong.** RULING-V, operator verbatim: "We want both options implemented. Single shared host and multiple
hosts sharing common memory between them." The ruling was made about the JVM body, which this plan replaces. G1.7
gates only "the Route 2 Phase-0 exchange". Route 1, one host holding the body beside VS, has no gate. R14 (an mmap'd
domain cannot back a `WebAssembly.Memory` across processes) is Route 2's open question and is parked at C9.

**Change.** Add a Route 1 gate to C1: the TeaVM body co-resident with the VS host in one process over one memory.
Name R14's probe as the Route 2 gate's precondition in C1, not C9.

### 12. A measured defect on the plan's own path is missing (rule 25, "bugs are the work")

**What is wrong.** The plan AOT-compiles cohost into the image (§3.11). STATUS bank 20 measured that AOT-compiled
cohost fails one battery case on a stock JVM: "`clojure.core.Eduction cannot be cast to clojure.lang.IReduce` … it
comes from cohost being AOT-compiled. Cause not found yet" (220/221) [read in doc: STATUS.md bank 20].

**Change.** Add it to C1's defect list, beside `println` and `Reflector`, with gate: cohost battery 221/221 from the
AOT jar on the stock JVM and on the TeaVM body.

### 13. Correct the provenance tags

**Secondhand tagged as firsthand.** Eight places tag a teammate report's reading as **[read in source]**: lines 322,
401, 402, 405, 537, 859, 882, 972 (for example "[read in source: 03, flag-definitions.h:2188]" and "[read in source:
01 §5]"). The plan's author did not read those sources. Tag them [read in doc: NN] or [cited: NN].

**Undefined tags.** Line 84 uses "[computed: 08]" and line 290 "[read in source]" with no path. Neither fits the
defined tag set. I recomputed the line-84 figures: 2.947× and 1.294× [ran it], so the numbers stand; only the tags
need fixing.

### 14. Map the C-stages onto the plans already in force (rule 25, "read the plan in the plan's words")

**What is wrong.** The plan adds C1–C11, W1–W9, M1–M15, O1–O25, D1–D5 and R1–R15. It says only that C-stages "do not
collide with Stage 1/2/3 of TEAVM-PLAN". It does not say:
- which C-stage closes TEAVM-PLAN Stage 2 ("settle the run-time class question cheaply") and Stage 3;
- which C-stage closes IMPL-PLAN §4's work packages (a) Phase 0, (b) Route 1, (c) Route 2, (e) Phase 3 resolver
  lowering. The default-flow demo, "run on the default JVM flow, branch to `:vs` and `:lpy`, same domain, digests
  equal", is that work package's gate.

**Change.** Add a short table: existing plan item → C-stage and gate → superseded or continued. Without it, a reader
of STATUS.md cannot tell what the next unit is.

### 15. State how "eve data backend" is read, and what that reading rests on

**What is wrong.** The plan takes "eve data backend" to mean that Eve holds shared data while every Clojure value
stays a GC-heap object (§3.8–3.9). That is a defensible reading. Report 06 §3.1 argues for it, and the measured costs
support it: Eve map get is 0.40–0.45 µs against 34 ns stock [read in doc: plan O19]. But the plan presents the reading
without stating it. Rule 11 points the other way for anything cross-thread.

**Change.** State the reading in §3.9, with the measurement that decides it and the conditions under which it would be
revisited (for example, if G9.2 reaches its bar).

---

## Optional improvements

- **G11: add start-up and time-to-peak.** HotSpot parity as the operator meant it plausibly includes warm-up
  [inference]. Add time-to-first-result and time-to-steady-state rows next to the warm geomean.
- **G9.4: replace code review with a differential run.** "Code review against `collectRetireOffsets`" is not a
  measurement. Add a run that compares the retire sets the TeaVM body produces with VSv1's walk on the same (old, new)
  roots.
- **Stage-A cost is stated two ways.** §3.9 says "10–14 ns per op"; G9.1's reference says "import 9.8–11.5 ns". Pick
  one, with its run.
- **Run M8 and the wasmtime check first.** Their cost is unknown until they are run once. Run M8 (Node 24 with
  `--wasm-deopt`) and change 2's wasmtime check before committing to the C-stage order, because their results reshape
  C7/C8 and C11.
- **Name the rebuild discipline.** GUFA takes 473.6 s and precise analysis about 300 s [ran it: 07]. Name rule 22
  (one build per unit, change list first) for any stage gate that needs those builds.
