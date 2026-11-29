# Brief — Wave 1 Lane C: target generator (census → targets)

HELD — dispatch only when the Wave-0 gate is green (W0-A census,
W0-B registry, W0-D named base). Plan of record:
~/workspace/bazel-vs-impl/IMPL-PLAN.md (§3.1 target shape, §5 W1-C).
Inputs are W0-A's census (build/census.edn on your base) and the
source trees themselves; the bazel.vs.edn schema is W1-A's lane —
build against the plan's §3.1 text, not against W1-A's code.

STANDING CLAUSES:
- DEFECTS: a defect is a measurement, not a rumor — every defect claim, including the coordinator's list, is UNVERIFIED until you re-derive it at the current pin (tree ancestry/grep, tool versions on the actual PATH, a fresh-staging reproduction, reconcile against any seat where the shape passes), and re-derivation is your first work before any fix is designed. A claim that dies is banked as a correction naming the discriminator — that is a landing. No defect report leaves your lane without its provenance line: tree, tool versions, fresh-repro result.
- VS development is the fast loop only (docs/procedure.md §1): one session via toolchain/session-start (the tree's own entry — session-start.vs per the CP33 cutover; use what the base carries and name it), records installed not recompiled, per-form eval + the form's own tests (vs test <pattern>, nothing wider), harvest, records.vs check stale 0 · doubled 0, commit source + changed records together, push small. Decommissioned relink/mint routes stay out.
- Commit to the branch as you go, never only at the end.
- INSTALL WHAT'S MISSING: if a tool, runtime, or host your work needs is not installed, install it and proceed — "not installed" is a step, never a stop. If an install genuinely fails, report the failure with its output.
- Local-box discipline: no foreground command over ~10 seconds on hatch — detached with a log, or filed to a venue via the job agent, one big job at a time.

BASE (step 0): the branch + hash named in W0-D's report (inserted
at dispatch). Verify by ls-remote; establish your own clean checkout
under ~/workspace/bazel-vs-impl/lanes/gen/ (worktree from a fetched
clone; never the dirty 1brc checkout). Lane branch:
claude/bazel-w1-gen, from that base. If the base cannot be
established, stop and report exactly what failed.

WORK:
1. src/vs/toolchain/build_gen.vs (ns vs.toolchain.build-gen) + the
   .vs tool toolchain/build-gen.vs wrapping it: walk ns forms
   (require lists, #? features) over a project's :paths; emit one
   target per namespace — label, srcs, per-sister applicability from
   the #? features present, deps from requires resolved to targets,
   :unit default :ns — merged with bazel.vs.edn's :targets overrides
   (overrides win; a target the generator cannot see that an override
   names is an error, not a silent extra).
2. Run it over VS itself; write the output to build/targets.edn
   (checked in, digest-stamped with the census + bazel.vs.edn
   digests it was generated from).
3. Hand-check a 10-namespace sample spanning vs/, vs.net/*,
   vs.http/*: for each, verify label, srcs, deps, and sister
   applicability against the source by eye, and record the sample +
   verdicts in the lane report (the sample is part of the gate).

TESTS + GATE: test/vs/build_gen_test.vs on a fixture tree
(under test-fixtures/build/ if W0/W1-A created it, else a local
fixture in the test) — reader-conditional legs produce the right
per-sister targets; an override changes exactly its target;
regeneration over an unchanged tree is byte-stable. Gate: suite
green, sample 10/10, regeneration byte-stable, records check clean,
branch pushed + ls-remote read-back. Report: branch + tip (read
back), target count for VS itself, sample verdicts, records line.
Do not land to the integration branch — stream 1 coordinates that.
