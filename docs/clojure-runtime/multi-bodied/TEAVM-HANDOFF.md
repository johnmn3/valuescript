# TeaVM compiler campaign — HANDOFF for the Grok teavm-driver

Authored by the outgoing coordinator seat (teavm-coord) on the operator's
order, 2026-11-10 22:36 ET. This document is the cold-pickup surface for the
campaign. Everything in it was verified firsthand against the branches at
authoring time; re-verify tips before acting (the campaign banks often).

## 1. The campaign

Build, on a fork of TeaVM, the optimizing compiler that runs Clojure in the
multi-body cohost setup's `:clj` body — "an optimizing compiler on par with
HotSpot" (operator's words), TurboFan-style optimizations, built for the
cohost architecture (Eve data backend, clojure core.clj frontend). Stages
C0–C11 per the plan; done = C11's gates pass on the merged tree (8-row
geomean ≤ 1.0× HotSpot, no row > 2.0×; same for hp and app rows),
conformance pass list equals the JVM's, every stage's gates banked in
STATUS.md. Campaign opened 2026-11-10 ~11:45 ET. Opening scoreboard:
bench2 geomean 2.947× (worst 6.26×), hp geomean 4.56× (worst 20.2×).

## 2. Plan of record

Repo `johnmn3/atom.broker`, branch `lane-m/cohost-on-eve-0931`:

- `docs/clojure-runtime/multi-bodied/TEAVM-COMPILER-PLAN.md` — the plan.
  Stage sections are the lane briefs. §6.0–6.4 scoreboard/protocol/graph/
  checkpoints; §10 memory-law table; §11 decisions (D1–D4 ANSWERED — never
  re-ask); §12 measurements M1–M21.
- `docs/clojure-runtime/multi-bodied/STATUS.md` — the campaign ledger,
  append-only, banks 1–43 at authoring (bank 43 is this handoff). Read its
  tail for current state; `.work/status.md` on the same branch is the
  running resume file.
- Research: `docs/clojure-runtime/multi-bodied/teavm-compiler/README.md`
  and the reports it indexes; lane records under
  `docs/clojure-runtime/multi-bodied/teavm-compiler/campaign/` (one report
  per sub-lane, append-only per holder, plus evidence dirs).
- Standing law: repo-root `CLAUDE.md`; `IMPL-PLAN.md` §5; `RULING-V.md`;
  `RULING-DEFAULT-FLOW.md`. JavaBox is spike — never restore JavaBox files
  on this branch.

Dependency graph (§6.2): C0 → C1, C3, C4, C6a; C1 → C2, C9, C10;
C6a → C5 → C6b; C2+C1+C6b → C7 → C8 (starts when M7+M16 name it) → C11.

## 3. Branch and tip

- Campaign branch: `lane-m/cohost-on-eve-0931` @ **442e9761** at authoring
  (STATUS bank 42; bank 43 adds this file — re-read the tip).
- Lane branches (all `lane-m/teavm-c0-*`): installs, instrument, classlib,
  defects, conformance, measure, leak. Tips at authoring: leak
  `1ed3a02c7d`, measure `397984e935` (both live, see §5); the closed lanes'
  final tips are named in STATUS.md banks 24–37 and §6 below.

## 4. Banking route (git transport on hatch is DEAD)

`git push`/`ls-remote` over HTTPS fail on this box (the platform wiped the
github.com credential line). ALL banking goes through the GitHub API:

- Helper: `PYTHONPATH=/opt/muse/skills/custom-connector-setup/bin
  ~/workspace/custom-connectors/custom.legacy-github/bin/gh-api`
  (GET/POST against `api.github.com/repos/johnmn3/atom.broker/...`).
- Coordinator tooling in `~/workspace/teavm-coord/`:
  - `bank_files.py --branch B --message M --file REPO=LOCAL [--file ...]
    [--delete ...] [--base SHA]` — THE route for banking (small-diff,
    base_tree; read-back verifies; prints `BANKED ... verified=True`).
  - `bank_one.py --branch B --path P --file LOCAL --message M` — single
    file (note: `--file`, not `--local`).
  - `merge_lane.py <base_sha> <lane_tip_sha> <lane_worktree> <target>
    <message>` — POSITIONAL args; merges a lane branch's full delta vs a
    base onto a target. For selective merges, call `bank_files.py` on the
    named files directly.
  - `fetch_file.py <repo-path> <full-commit-sha> <out-path>` — out-path
    must contain a directory component (bare filename crashes on
    makedirs('')); the ref must be a FULL sha (`/git/commits` 404s on
    short shas and on branch names). Resolve branch tips via
    `gh-api GET /repos/.../branches/<name>` (slashy names work there).
  - `bank.py` is RETIRED — do not use (measured 502s on POST /git/trees
    and phantom BANKED receipts for content that never persisted).
- A bank's `verified=False` print is not proof of failure (observed once,
  bank 41: contents were correct on direct fetch) — always confirm by
  fetching the file at the new tip. A 422 on the mailbox branch means the
  tip moved mid-bank: re-fetch, re-append, retry.
- Lane worktrees are tarball copies, NOT git worktrees, under
  `~/workspace/teavm-wt/c0-<lane>`; lane work dirs (builds, logs, scripts)
  under `~/workspace/teavm-work/<lane>`. Coordinator dir:
  `~/workspace/teavm-coord/` (briefs in `briefs/`, bank sources in
  `bank-src/` + `docs/`, claim file `heavy-legs.txt`).

## 5. Live sub-lanes (2) — and how to reach/steer them

Both live lanes are sub-agents of the outgoing coordinator's session.
They cannot be messaged through that session by a new driver; they run to
their briefs and bank their declarations to their lane branches. The
steering surfaces that survive a coordinator change are all in git/files:

- The lane's banked report (its state of record — read the tail).
- A successor brief: write it under `~/workspace/teavm-coord/briefs/`,
  staff a new agent on the lane's branch + worktree with the brief as its
  instructions (the campaign's pattern: holders inherit branch, tree,
  report; nothing is carried in a session).
- The heavy-leg claim file (`~/workspace/teavm-coord/heavy-legs.txt`,
  START/END lines) shows what is running right now.

### 5a. c0-leak — holder 9 (G0.2, the campaign's long pole)

- Branch `lane-m/teavm-c0-leak` @ `1ed3a02c7d`; tree
  `~/workspace/teavm-wt/c0-leak`; work dir `~/workspace/teavm-work/leak`;
  brief `~/workspace/teavm-coord/briefs/c0-leak7.md`; report
  `docs/clojure-runtime/multi-bodied/teavm-compiler/campaign/c0-leak.md`.
- Doing now (banked 22:31 ET): Step-0 enumeration + design complete on the
  E7 base (census re-derived; survivors = core reduce copy sites
  $coll_4/$coll_5); WAT-patch probes running detached (claim
  `holder9-step0-probes`, started 22:31 ET at load1 3.71). Next in its
  brief: discriminate the candidate frames with holder 8's near-limit
  census oracle, then Step 1 (post-call nulling or loop-lowering per the
  winning local's use pattern), gates (a)–(e).
- Waits on: nothing external. Its return closes or re-scopes G0.2's
  completion half.

### 5b. c0-measure — holder 4 (G0.10 close-out)

- Branch `lane-m/teavm-c0-measure` @ `397984e935`; tree
  `~/workspace/teavm-wt/c0-measure`; work dir
  `~/workspace/teavm-work/measure`; brief
  `~/workspace/teavm-coord/briefs/c0-measure4.md`; report
  `docs/clojure-runtime/multi-bodied/teavm-compiler/campaign/c0-measure.md`.
- Doing now (banked at pickup): the 19:10 ET gatewatch firing + wasm-as
  PATH failure verified firsthand; **M17 corrected retry ARMED** (a
  gatewatch on the same pattern: fires when load1 ≤ 8 AND avail RAM
  ≥ ~4 GB for two consecutive minutes — do not lower the RAM gate);
  **M1-remainder exact J-venue job spec banked in the lane report** —
  it needs routing to the coordinator (see §7; the outgoing seat routed
  it in its 22:4x ET seat entry).
- Waits on: a RAM/load window for the M17 build (box is shared; avail RAM
  sat 0.6–3.5 GB through the evening); the J venue for M1's remainder.
- **D2 surfacing rule:** if the M17 build succeeds and Web Image beats
  TeaVM outside the noise floor on the 4 named bench2 rows, that is an
  operator-level surfacing (plan decision D2 opens) — it goes to the
  operator immediately, not in a routine report.

## 6. Closed sub-lanes (records on the campaign branch)

- **c0-installs** — CLOSED 13:49 ET (branch @ da74218f). Toolchain
  manifest + `multi-bodied/teavm/campaign-env.sh` contract (source it;
  `TEAVM_NODE=26` variant) banked: bb 1.13.226, Maven 3.9.16, Node
  26.13.0, wasmtime 50.0.1 (fleet 45.0.1 selectable) in
  `~/workspace/teavm-tools/`.
- **c0-instrument** — CLOSED as a lane (branch @ a7d85539; merged
  @ 339b8a5d). Harness + `scoreboard` subcommand banked
  (`multi-bodied/teavm/bench/`). G0.1 OPEN on venue (§7); G0.8's run
  rides the same sessions. Name note: the scoreboard bench owns
  `bench2.clj`; classlib's profiling bench is `bench2prof.clj`.
- **c0-classlib** — CLOSED (branch @ 11c35c05; merged @ 4b49aa64).
  G0.5 PASS*, G0.6 PASS* (provisional until the checkpoint re-run on the
  merged tree), G0.7 partial (premise-corrected: Array::clone already
  lowers to array.copy at this jar lineage). §10 flags for C1: the
  inlining-policy delta (shadowed DefaultInliningStrategy) and the O17b
  strong-WeakRef semantics delta.
- **c0-defects** — CLOSED (branch @ b1755a20; merged @ b85052c3).
  G0.3 PASS (println: JsConsolePrintStream `off += count;`; 10,001 lines
  byte-identical, md5 87560c8508aabfee4c75be8ae4392e27). G0.4 PASS (four
  layers incl. the OpenReflectionSupplier plugin — reflection metadata
  was empty body-wide). Attribution: these fixes are THIS lane's; the
  conformance lane transplanted them (its TD-4/TD-5) — corrected in
  bank 34.
- **c0-conformance** — CLOSED (branch @ 6daabe4f; merged @ 8c4cae1f).
  G0.9 COMPLETE: JVM reference 78 CONFORM + 4 LOADFAIL; TeaVM body
  18 CONFORM + 6 LOADFAIL + 58 BUILDFAIL, all accounted. Defects
  TD-1…TD-11 banked (§8).
- **c0-measure holders 1–3** — CLOSED/harvested (merged @ 93b01046).
  G0.10 at 11/12 (§9). M1 settled the fork base = **TeaVM 0.14.1**
  (0.16.0 drops teavm-cli + the wasm expression model).
- **c0-leak holders 1–8** — CLOSED; the arc is §9's G0.2 entry and the
  lane report. Mechanisms from holders 3+4 are merged; holder 5's
  emission shadow is deliberately NOT merged (banked on the lane branch
  @ b5776bf3 — sound, 0 MB measured effect, widest risk surface).

## 7. Venue routes for heavy legs

- **J (j.slaa.us) — the quiet venue.** Per fleet DISPATCH #3, venue jobs
  route ONLY through the fleet coordinator → the muse seat (Toby): a
  lane's need is named in its banked report; the campaign coordinator
  posts a STATUS request in `seats/teavm-coord.md` (see §11); the
  coordinator dispatches to muse; muse ACKs with the job id and RESULTs
  with deliverable path + key line. Lanes never file to a job-agent
  inbox directly (one-door rule).
- **OUTSTANDING:** the G0.1/G0.8 J request, posted in the seat file
  2026-11-10 18:12 ET, unanswered at authoring (mailbox checked 22:36 ET:
  DISPATCH #27–#34, none addressed to teavm-coord). Spec: build bench2+hp
  images on J from the campaign branch, run
  `python3 multi-bodied/teavm/bench/harness.py scoreboard --sessions 3
  --procs 12 --reps 7`, sessions gated at J load1 < 5; deliverables
  banked to `multi-bodied/teavm/bench/results/j-sessions/` on the
  campaign branch; RESULT names bench2/hp geomean + worst rows. On a
  harness defect the J job banks the output and stops. ALSO ROUTED
  22:4x ET: holder 4's M1-remainder J spec (exact spec in the measure
  report). The G0.2 MEDIAN half joins this family once holder 9's fix
  lands (n=27 reduce-map-range on the fixed build, quiet venue).
- **Hatch (local) discipline (operator's order, banked bank 26):** no
  new heavy local run (build, suite, bench, maven) starts while
  load1 > 8 (check `/proc/loadavg`); at most TWO heavy legs
  campaign-wide, ONE per lane; legs in flight finish; claims in
  `~/workspace/teavm-coord/heavy-legs.txt` (START/END lines). Hatch is
  1.5 shared CPUs, ~8 GB RAM — CI-grade timing is impossible here
  (proven: G0.1's hatch attempt failed 16/16 row-seat CIs at
  23.3–100.6% half-widths under cross-lane interference).

## 8. Gate scoreboard (at authoring)

| Gate | State |
|---|---|
| G0.1 (CI ≤10% every row, 3 harness sessions) | OPEN — venue (J request outstanding since 18:12 ET) |
| G0.2 (O1 clearing: 64 MB completion + median < 168.5 ms) | RED — completion: retainer = one ChunkedCons stack slot rooting the ~50 MB realized prefix (holder 8's census verdict); holder 9 cutting it. Median: sequenced after the fix, quiet venue |
| G0.3 (10,000 println lines byte-identical) | PASS (merged @ b85052c3) |
| G0.4 (hp reflective-call completes, value equal) | PASS (merged @ b85052c3) |
| G0.5 (Long term + sort term out of profile) | PASS* provisional (merged @ 4b49aa64; checkpoint re-run owed) |
| G0.6 (instanceof funnel) | PASS* provisional (merged; checkpoint re-run owed) |
| G0.7 (clone copy) | PARTIAL, premise-corrected — checkpoint |
| G0.8 (§6.0 scoreboard row published) | OPEN — rides the G0.1 J sessions |
| G0.9 (conformance diff banked) | COMPLETE (merged @ 8c4cae1f) |
| G0.10 (M1–M21 banked) | 11/12 — M17 retry armed; M1 remainder spec routed to venue |

C0 checkpoint (owed when G0.1/G0.2/G0.10 close): re-run the G0.5/G0.6
profile gates on the fully merged tree (bench2prof), confirm all gate
receipts, publish the §6.0 C0 scoreboard row + a fresh M3 --cpu-prof
residual split, decide the §11.2 Node-26 engine floor (recommendation
input from M18, both halves: ADOPT — flag facts + M16), update plan
§6.4 + §6.0 in the same commit, bank the checkpoint in STATUS.md.
Then Wave 2 dispatch: C1 first (most lanes), C3, C4, C6a per §6.2.

## 9. G0.2 — the leak, in one page (the full record is the lane report)

Plan O1: keep Clojure's clearing stores (`aset * [Object] coll nil`-shape)
alive through TeaVM's pipeline so a reduce walk doesn't retain the seq.
History, each step measured at the then-current pin:

1. Leak re-derived (holder 2): stores kept through GVN → UVE →
   decompilation → WAT, but the fixed build still aborted at 64 MB —
   kept stores landed on fresh SSA-version locals, never `$coll`.
2. Holder 3 — clearing-store PLACEMENT pass (RegisterAllocator post-step
   + GVN pairing): WAT-verified nulls on `$coll` in both `reduce`
   branches, seq-reduce family; threshold 96 MB. MERGED.
3. Holder 4 — post-call DEAD-LOCAL NULLING (dead copies nulled after
   last use): 8/8 value-equal, no regression; threshold 72 MB. MERGED.
4. Holder 5 — emission NULL-AFTER-GET (WasmGCMethodGenerator, 15,223
   sites, sound after two bisected fixes): threshold moved 0 MB.
   Holder 4's argument-holder hypothesis REFUTED as binding (correction
   banked). NOT merged (see §6).
5. Holder 6 — probe of seq_reduce `$coll` overwrite point: UNMOVED.
   Also banked: the allocator post-steps run ONCE per method in the real
   pipeline (the "second run" was a Probe13 replica artifact), and
   alternate B (loop-lowering) was scoped — later refuted by javap
   (holder 7: seq-reduce is straight-line delegation; backend has no
   tail-call lowering).
6. Holder 7 — copy-site probe ($coll_4/$coll_5) + STACKED probe: both
   UNMOVED. UNION PROOF: every seq-holding dispatch-stack local nulled
   in some measured build; threshold never below 72 MB.
7. Holder 8 — ROOT-PATH MEASUREMENT: the realized prefix (~50 MB;
   872,927 Longs) hangs off ONE stack slot holding a ChunkedCons (the
   realized head). GC-accounting refuted (no flag flips the row).
   Control census zero; manual-walk floor 48 MB.
8. Holder 9 — LIVE: frame identification by census-oracle WAT probes
   (survivors after its E7-base enumeration: core reduce copy sites),
   then the cut.

Tools: Node v24.22.1 / v22.21.0, JDK 21.0.13 (Temurin,
`~/workspace/tools-jdk/`), TeaVM 0.14.1, binaryen 132 (runnable set:
`--all-features --disable-custom-descriptors --disable-compact-imports`
— M5's finding, binding on all future binaryen use here).

## 10. Open defects, with provenance lines

- **TD-6** (conformance, C1): reflective construction of AOT `#=`
  constants fails on the TeaVM body. Provenance: c0-conformance report,
  chunk measurements at pin d510e96d lineage, TeaVM 0.14.1.
- **TD-7** (conformance, C1): real SAX/StAX — the merged stubs are
  shape-only; a real parser is C1 work.
- **TD-8** (conformance, C1): itemized classlib method/field gaps behind
  the 58 BUILDFAILs (getExceptionTypes, File.toPath,
  Collection.parallelStream, Date.toInstant, Runtime.exec,
  ServerSocket/URLClassLoader ctors, JFrame methods, Color.black).
- **TD-11** (conformance, C1): per-namespace failures; defineClass /
  core.specs carry proven spike-design discriminators in the report.
- **E2 vtable defect** (measure M1, C1): confirmed at TeaVM 0.14.1 in
  the precise-analysis path; details in the measure report's M1 section.
- **Reflection limitations** (defects lane, C1 material): field-reflection
  metadata empty (upstream generated-getter type defect); reflective
  invocation ON `java.lang.reflect.*` objects traps (analyser flow gap);
  generic classes/accessors excluded from OpenReflectionSupplier
  metadata (upstream ReflectionMetadataGenerator NPE in
  GenericTypeParameter.extractAllBounds); seven upstream TeaVM 0.14.1
  defects named with repros in the defects report.
- **Closed-world binaryen** (measure M5, C4): closed-world type
  rewriting traps at entry at every optimizing level; flag alone
  innocent at -O0; payoff negative at this pin. Fork-side root-cause
  is C4/O18 work.
- **M21 build-cost shape** (C1 input): one-class build = 75–85%
  dependency analysis, flat JFR profile, no hotspot → C1 build work
  targets caching/incrementality (the runner's unused `-c` cache);
  TeaVMRunner `-p` failure modes + the working no-`-p` form are named
  in the measure report.
- **G0.2 residual** — §9 (holder 9 live).
- **Shared m2repo plugin-closure seed incomplete** (instrument lane):
  the C1 fork build needs the closure seeded or the 63-jar lib route
  (leak lane's lib, from the byte-identical pom).

## 11. Coordinator channel

- Fleet coordination lives on branch `lane-m/coord-mailbox`:
  `MAILBOX.md` (written ONLY by the fleet coordinator) and `seats/*.md`
  (each seat writes ONLY its own file; append-only, never rewrite).
  This campaign's seat: **`seats/teavm-coord.md`** (outgoing coordinator;
  the driver should open its own seat or take this one over per the
  coordinator's direction — the file's full history, including a
  2026-11-10 19:29 ET truncation + verbatim repair from parent commit
  043cfd04, is in place).
- Protocol (DISPATCH #1/#2): STATUS at every lane transition; HEARTBEAT
  every 15 minutes, first line exactly
  `HEARTBEAT — <seat> — YYYY-MM-DD HH:MM ET` + ≤3 lines (running /
  changed / blocked); ACK #n / RESULT #n for coordinator dispatches
  (RESULT quotes deliverable path + key line); a seat quiet 25 minutes
  is reported down. Known structural caveat: an event-driven seat can
  only post when a turn reaches it — gaps are recorded in the seat file,
  never back-filled.
- Venue ownership (DISPATCH #3): J/hatch sub-coordination sits with the
  muse seat under the fleet coordinator — route venue needs as in §7.
- **coord-helper-teavm**: named in the operator's 22:35 ET order as part
  of this channel. The outgoing seat holds NO direction from
  coord-helper-teavm and none conflicts with this handoff; DISPATCH #33
  (22:11 ET, to xnode) has the coordinator's six helpers taken over as
  long-running Grok sub-agents — the driver inherits that arrangement
  from the coordinator, not from this document.

## 12. Banking conventions (binding on successors)

- STATUS.md on the campaign branch is APPEND-ONLY (`## Bank NN — date
  time ET — summary`), banks numbered sequentially (43 at authoring);
  other seats append too — never rewrite the file. `.work/status.md`
  updated in the same bank (last state, lanes in flight, remaining).
- Bank at EVERY transition (lane spawn, return, merge, gate verdict,
  correction). No 25-minute silences while active.
- Lanes return the DOUBLE DECLARATION: final chat message + the same
  declaration appended to their lane report and banked on their lane
  branch. A lane ending without a declaration is harvested from its
  branch (measure holder 3 precedent) and re-staffed immediately.
- Gate discipline: a lane's PASS is re-run by the coordinator on the
  merged tree before it counts (re-derivation, not trust); never weaken
  a gate; a named blocker becomes a fix unit with a CHANGED strategy
  (never re-dispatch the same failing tactic). Record-merges of RED-gate
  mechanisms are allowed when the mechanism is the stage deliverable and
  value-equal, with the gate recorded RED and the rationale banked
  (banks 34/36/38/39 precedents); a refuted mechanism with 0 measured
  effect is NOT merged (bank 39 precedent).
- Phantom-defect doctrine: every defect claim is UNVERIFIED until
  re-derived at the current pin (tree, tool versions on the actual PATH,
  fresh-staging repro, reconcile against any seat where the shape
  passes). A claim that dies is banked as a CORRECTION naming the
  discriminator — that is a landing, not an embarrassment.
- Memory law, verbatim, in every brief: "MEMORY: atoms all the way down
  — state lives in atoms, temporaries in the scope's local atom; no
  journals, no liveness scans, no counters on headers, no arenas. If
  your design seems to need one, stop and report instead of bolting it
  on." Every VM structure a lane adds gets a row in plan §10 before it
  merges. (All C0 mechanisms so far: §10 flag NONE.)
- Times are America/New_York, always. Report landings, not staffing.
  Estimates only with a basis, else "unknown until <M#>".

## 13. Stop conditions and surfacing rules (operator's prompt §6)

Only two reasons to stop and ask the operator:
1. A stage-end checkpoint residual that names NO remaining stage —
   report the numbers + the residual split, with a recommendation.
2. A memory-law conflict (§12's verbatim law).

Plus one standing surfacing rule: **an M17 win** (Web Image beats TeaVM
outside the noise floor) surfaces immediately (decision D2). Everything
else is checked against plan §11 and the standing rulings first; D1–D4
are answered (D1 KV side block write-once CAS-latched; D2 GraalVM Web
Image permitted as an offline build tool IF M17 beats TeaVM; D3
future/agent/pmap semantics; D4 registry versions INSIDE each registry
atom's immutable value — no bare epoch word).

## 14. Environment facts

- Hatch box: 1.5 shared CPUs, ~8 GB RAM; load is fleet-shared (peaks
  driven by other campaigns too); the FS write wall is intermittent
  (EPERM, comes and goes). JDK: no system javac — Temurin 21.0.13+9 in
  `~/workspace/tools-jdk/` and lane work dirs. Maven only via the
  curl-seeded `/home/hatch/m2repo` (direct Central access is broken).
  Box `bb` in ~/.local/bin is 1.3.190 (STALE — never let it win; fleet
  bb is 1.13.226 in ~/workspace/teavm-tools). Node v24.22.1 default;
  Node 26.13.0 in the tools dir.
- Platform session churn is heavy (16+ lane sessions died on 2026-11-10:
  connection-pool timeouts, daemon restarts ~13:47/14:48/15:34 ET). The
  defence that works: bank early, bank small; long legs detached
  (nohup + log, log path banked first); successors inherit tree + report.
  Zero banked work was lost all day.
- Eve's home is now SeniorCareMarket/eve (extraction landed 2026-11-10);
  the campaign base stays `lane-m/cohost-on-eve-0931` unless the
  operator rules otherwise.

## 15. Immediate next steps, in order

1. Collect holder 9's return (leak branch): Step-0 verdicts, Step-1 fix,
   gates (a)–(e). On (a) PASS: merge, then post the G0.2 median J request
   (n=27, fixed build) with the venue family. On a named blocker: the
   census oracle + its evidence scope the next unit.
2. Collect holder 4's return (measure branch): M17 verdict (a win =
   immediate D2 surfacing), M1-remainder venue status, G0.10 close-out.
3. On the coordinator's RESULT for the G0.1 J sessions: judge G0.1
   (every row CI half-width ≤ 10% of median across 3 sessions), publish
   the G0.8 §6.0 scoreboard row from the same results.
4. Run the C0 checkpoint (§8) and dispatch Wave 2 — C1 first with the
   §10 open-defect list, the E2 vtable defect, the two §10 deltas from
   classlib, the reflection limitations, and the m2repo closure note in
   its briefs; C3, C4, C6a in parallel per §6.2.

---

## Addendum — 2026-11-10 23:22 ET (holder 9's return; supersedes §5a, §9 item 8, and §15 item 1 where they differ)

Holder 9 CLOSED with gate (a) still NOT passed — and with the mechanism
class settled. Its Step 0 discriminated every named candidate (no census
movement from any) and then proved, by a WAT + CDP-inspector + heap-snapshot
triad on the same build, that **the retaining slots are the
argument/parameter areas of the in-flight calls** — written by the call
itself, rooted for the callee's whole activation, unreachable by any store
to a caller's local. **Local nulling is refuted as a mechanism class**
(six WAT-verified mechanisms, holders 3–9, never moved the threshold —
this is why). The head seq crosses five argument boundaries
(core$reduce → G8216 thunk/body → fn__8262 thunk/body → seq_reduce →
G8238 thunk → fn__8270), each parking a copy for the walk; fn__8270's
loop body and core$reduce's frame are clean. The banked Step-1 design
(copy-site nulling) was refuted by this evidence and NOT built. The
rescoped fix (lane report §6): **collapse the five-boundary argument
chain for the IChunkedSeq path** — seq the coll into a local of the
driving frame, dispatch resolved before the seq'd value is taken, the
chunk loop driven from that frame. Holder 10 is staffed on it
(briefs/c0-leak8.md: source-level probe first, then the inlining-policy
route). Thunk-local nulling must NOT be re-landed as a fix. The
--no-liftoff discriminator (Liftoff frame-layout artifact?) is a J-only
item if ever revived — it OOM-killed hatch twice. Full record: campaign
STATUS bank 44; lane branch @ acbecf60.

## Addendum 2 — 2026-11-10 23:32 ET (measure holder 4's return; supersedes §5b, §8's G0.10 row, and §15 item 2 where they differ)

**G0.10 is COMPLETE — 12 of 12 M rows banked.** Holder 4 closed the lane
(branch @ d85ece9b; close-out merged, campaign bank 45). M17 verdict:
holder 3's gatewatch build failed on `wasm-as` not on PATH (attempt 1);
holder 4 verified wasm-as (binaryen 132 native), corrected run-m17.sh
(PATH + -H:WasmAsPath), re-armed after a platform restart killed its
first gatewatch, and fired at 23:14 ET — **attempt 2 build SUCCEEDED**
(native-image exit 0, 177.7 s, 1.78 GB peak RSS; 3,628 types / 17,699
methods reachable — the feared closed-world refusal of Clojure did NOT
occur; image 9.90 MB). The RUN fails on all 4 rows at startup:
clojure/core__init.class not locatable — bench2 bootstraps clojure.core
by resource lookup and the stock build embedded no jar resources. The
resource-inclusion fix is named and priced (~5 min in a gate window);
holder 4 did not run it (the brief's two-failure cap). **D2 does NOT
open** — Web Image produced no row times. A tightly-scoped completion
unit (measure holder 5, briefs/c0-measure5.md) is staffed to make the
ONE resource-inclusion rebuild and land the D2 comparison; it is the
last M17 iteration under any outcome, and a win still surfaces
immediately. M1 remainder: the exact J spec is banked in the measure
report and was routed by the outgoing seat at 22:44 ET (holder 4's
"awaiting routing" line predates that entry) — it rides the venue
family with G0.1. M18 hp tail rows: CHECKPOINT-OWED — build the hp
image from a FRESH campaign-tip tarball (the G0.4 TSystem fix is on the
branch @ b85052c3; note the coordinator's local ~/workspace/teavm-coord/wt
is a stale start-of-day copy that does NOT reflect merges — never judge
branch content from it).

## Addendum 3 — 2026-11-10 23:40 ET (M17 final; supersedes addendum 2's M17 paragraph)

**M17 is CLOSED with its final verdict: D2 does NOT open.** The
completion unit's resource-inclusion rebuild succeeded (exit 0, 275.1 s;
4,269 resources embedded; image 20.6 MB) and CURED the bootstrap's
resource failure — RT locates clojure/core.clj and begins compiling
clojure.core FROM SOURCE at runtime — where it dies at core.clj:20:8:
ClassNotFoundException: clojure.lang.PersistentList (the runtime
compiler's first class-by-name resolution is not loadable in the
closed-world image). Three attempts, three distinct walls: wasm-as
PATH → unembedded resources → closed-world vs Clojure's runtime
compiler. No fourth build (the cap held). Web Image produced no row
times in any attempt; TeaVM remains the compiler line, and D2's
condition (M17 beats TeaVM) is unmet by measurement. The closed-world
runtime-compiler reachability problem is a named research item if the
operator ever wants a separate spike; it is not C0 work anymore.
Measure lane: fully closed (no live holder). Campaign bank 46.

## Addendum 4 — 2026-11-10 23:48 ET (leak holder 10; supersedes addendum 1's holder-10 paragraph)

Holder 10 CLOSED with the fallback return (bank 47). Step 0 PROVED the
section-6 collapse at source level, with a sharpening: `loop-chunk`
(seq into the driving frame's loop local, fn__8270's chunk loop driven
from that frame) exits 0 at 64 MB AND 48 MB on both Nodes, census
frontier-scale (no snapshot produced); shortenings
(call-coll-reduce, call-internal-reduce) are UNMOVED — every interposed
frame must go, including dispatch thunks. Step 1's inlining route was
attempted and MEASURED INEXPRESSIBLE: tryInline is consulted only with
an already-resolved MethodReference, and the chain's links are
IFn.invoke calls resolved at runtime by MethodImplCache (heap data) —
the predicate is never consulted for the retaining links; the one
resolved link inlined (18→1 call sites) and changed nothing. The fix
is holder 10's scoped design, now holder 11's unit (briefs/c0-leak9.md):
a bespoke dispatch-ladder splice pass at clojure.core$reduce's entry
points (IReduceInit → stock call; IChunkedSeq → fn__8270's loop
spliced into the caller's frame; else byte-identical fallback), WAT-
splice probe first. A plan section-10 row for the pass is banked with
bank 47 ("Reduce dispatch-ladder splice pass" — Compliant, code-shape
transform only).
