# For the coordinator — the Bazel build-out in VS: plan, order, and your part in it

Coordinator — this apprises you of a new campaign John has ordered
and this seat has begun, so you can hold its landing order. It is
not a lane dispatch. The plan of record is
`~/workspace/bazel-vs-impl/IMPL-PLAN.md`; its companions are
`~/workspace/bazel-vs-scoping/SCOPE.md`,
`~/workspace/wasi-vs-bazel-manybody/SCOPE.md`, and
`~/workspace/wasi-capability-mapping/` (MAPPING.md, IMPL-PLAN.md).
Read the impl plan before staffing anything from it.

## What is being built

The Bazel-shaped build system for the VS/cohost many-body world,
with the WASI capability model projected over the whole graph.
Two engines, one model: host Bazel (engine A) runs native tools;
an in-VS session engine (engine B) runs REPL-time work; identical
target graphs, identical action keys, one content-addressed cache
across three tiers. Records stay the identity/addressing layer;
the action/cache unit defaults to the namespace (John's
granularity ruling, 2026-11-28: `:unit :ns` default, `:record` /
`:lib` per target, ns digest = hash of sorted record digests).
Outputs are jars of wasm carrying capability manifests, JIT'd at
the execution point (endive). Full Bazel never runs in-guest —
the blockers are the full JRE and fork/exec; guest actions are
capability-granted wasm instead. Decisions D1/D2 from the
capability plan are locked and bind this campaign.

## The order you are holding

Eight waves; lanes inside a wave run in parallel, each in its own
fresh worktree on the fast loop; **a wave starts only when the
previous wave's gate is green** — the gate, not the calendar, is
the join. Landings go through stream 1 per procedure.md §3, as
today. The waves, with their hard gates:

- **Wave 0 — ground truth.** Census of every current build step
  in VS/cohost/eve as would-be targets; `vs.cap` registry frozen
  (vocabulary only); TeaVM/endive reconciliation against the
  many-body line's real tree; base & cache reconciliation.
  Gate: census complete or every omission named; registry
  landed; TeaVM claims firsthand.
- **Wave 1 — the model in code.** `bazel.vs.edn` schema +
  validator, action keys + unit digests, target generator,
  Layer-2 wasm import proof checker (pure VS, on the existing
  `vs.toolchain.wasm` reader). Pure and additive — nothing about
  how VS builds today changes. Gate: all four green on VS's own
  tree; keys deterministic across processes.
- **Wave 2 — CAS tiers 1–2 + engine B, VS leg only.** The fast
  loop formalized as keyed actions. Gate: scripted REPL session
  produces the exact expected action log; a second identical
  session is all cache hits (proven from the log, not the
  clock); DP-1 and DP-2 (below) decided on measurements taken
  in this wave.
- **Wave 3 — engine A.** Bazel 8.x/Bzlmod on a build venue
  (never hatch; output base on the big disk with a budget + GC
  policy from day one — the J-disk lesson), generated Starlark,
  rules_vs in its own repo, sister runtimes as artifacts.
  Gate: the miniature project (below) builds under Bazel,
  second build all hits, and the **three-way key-equality
  proof** — engine A, engine B, and the generator's key table
  produce identical action keys. That proof is what makes
  "one model" a fact.
- **Wave 4 — sister rules + capability enforcement.** TeaVM,
  Basilisp, Go, jank rules; Layer-1 taggers per sister; the
  drift rule (proven caps must be a subset of inferred, else
  the build fails naming the capability) and per-leg budgets
  (D2) enforced. Gate: negative fixtures fail as specified —
  doctored module, budget-violating library.
- **Wave 5 — remote cache + trust tiers.** bazel-remote;
  networked/fetch actions write only the lower-trust instance.
  Gate: cold machine builds the Wave-4 project from tier 3;
  poison-tier negative test green.
- **Wave 6 — engine B, sister legs at the REPL.** Edit a
  namespace, exactly its dependent legs across all sisters
  rebuild and reload; host dispatch on cache miss; in-guest
  actions on endive with the tool-world grant check (and the
  refusal explanation + host fallback when the grant doesn't
  cover the tool). `vs.host` convergence lands here.
  Gate: the live-session demonstration on the miniature.
- **Wave 7 — packaging & execution.** `vs_wasm_jar` + manifests;
  basis-keyed JIT cache with grant shape in the key.
  Gate: one jar, three execution points (JVM+endive JIT,
  wasmtime, VS+endive-in-TeaVM interpreted), identical results,
  caps enforced at all three; JIT-vs-interpreter benched on a
  real leg before any performance claim.

The shared end-to-end fixture from Wave 1 on is **the
miniature**: one `.cljc` library with a tiny Java dep, a tiny
Python dep, a tiny Go dep, and a VS-only namespace, under
`test-fixtures/build/`. No lane gates on a project that exists
only in its own tree.

## Base state — read firsthand by this seat, 2026-11-28 14:52 ET

`git ls-remote` on johnmn3/valuescript: `main` =
94aa6c80a6cd, integration (`claude/zealous-lamport-t99phl`) =
f739af1e27b7, `1brc` = 5e76f093be3b. Note: the Nov-28 merge
report says main and integration were brought to one tip by the
eve-mint merge (merged tree 18,634 definitions, stale 0 ·
doubled 0); the two tips as read now are **not** the same hash.
Do not treat either as the verified merged base until Wave 0
lane D establishes ancestry and names the base — that is
precisely its job, and no Wave-1+ dispatch goes out before it
reports. Wave 0 lanes A and B branch from the integration tip
above (the standing landing target); if it has moved when a
lane starts, the lane takes the current tip and names it.

## What this seat has already started (2026-11-28)

Wave 0 lanes A (census) and B (registry freeze) are staffed
from this seat today, each with the standing clauses below in
its brief. Wave 0 lanes C (TeaVM/endive reconciliation) and D
(base & cache reconciliation) are not yet staffed — staff them
from whichever seat can reach the many-body line's tree (C) and
the cohost branches (D) soonest; both are report/reconciliation
work, no code. Tell this seat when C and D report; Wave 1
staffing waits on the full Wave-0 gate.

## Decision points — route these, don't let lanes settle them

- **DP-1 (Wave 2, by measurement):** engine B's unit graph
  derived from the analyzer's var graph vs a maintained second
  graph. The analyzer is *not* edited unless DP-1's measurement
  says so — it is the only analyzer change the plan contemplates.
- **DP-2 (Waves 0/2, by evidence):** tier-2 CAS beside
  `~/.cache/cohost/aot/` (default) vs generalizing `aot.cljc`.
  No cohost edit on the default.
- **DP-3 (Wave 6):** sister reload default `:wait-crossing` vs
  `:proceed-stale` — John's call, with the working system in
  front of him.
- **Wave 3 start:** the `rules_vs` repo's home and landing
  route — John's call. Nothing public without his fresh word,
  as always.
- **Wave 4+:** signing policy for declared-caps manifests of
  dynamic-reach deps — John's call before the first such dep
  is admitted; the drift rule contains them meanwhile.
- Copy-first eve-mint landings (if any arise) need the
  provenance carry (AGENTS.md, Nov 28) — records check alone is
  never a landing verdict, here as everywhere.

## Standing clauses every lane brief in this campaign carries

- DEFECTS: a defect is a measurement, not a rumor — every defect claim, including the coordinator's list, is UNVERIFIED until you re-derive it at the current pin (tree ancestry/grep, tool versions on the actual PATH, a fresh-staging reproduction, reconcile against any seat where the shape passes), and re-derivation is your first work before any fix is designed. A claim that dies is banked as a correction naming the discriminator — that is a landing. No defect report leaves your lane without its provenance line: tree, tool versions, fresh-repro result.
- The fast loop is the only VS dev flow (procedure.md §1):
  one session via `toolchain/session-start.vs`, records
  installed not recompiled, per-form eval + the form's own
  tests (`vs test <pattern>`, nothing wider), harvest, records
  check stale 0 · doubled 0, commit source + changed records
  together, push small. The decommissioned relink/mint routes
  stay out. Kernel files, macros/emitter rules other code
  compiles from, and session/loader-refused forms are not
  fast-loop work — this campaign touches none of them anyway:
  the change surface is new `.vs` namespaces/tools plus
  `session.vs` (Wave 2) and `host.vs` (Wave 6) only.
- Commit to the branch as you go, never only at the end.
- INSTALL WHAT'S MISSING: if a tool, runtime, or host your work
  needs is not installed, install it and proceed — "not
  installed" is a step, never a stop. If an install genuinely
  fails, report the failure with its output.
- CP33: new tools are `.vs` tools. The only non-VS code in the
  campaign is engine A's Starlark, which lives in `rules_vs`,
  never in the VS tree's `toolchain/`.
- Venue discipline: local runs inside ~10 s stay local;
  anything heavier goes through the job agent to J / bilbo /
  frodo, one big job at a time; host Bazel never runs on hatch.
- The Harmony binds: vendored eve/cohost are never forked;
  sister runtimes are build *targets*, never second copies.

## Reporting

Report this campaign in the stream as open items only, by
landing (gate green, artifact, number), per the standing
format. A wave that has not met its gate is "not landed",
however much code exists. This seat reports Wave 0 A/B
landings to you as they come; hold the wave order from there.
