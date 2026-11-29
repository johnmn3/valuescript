# Brief — Wave 1 Lane A: the model (bazel.vs.edn schema, validator, lockfile)

HELD — dispatch only when the Wave-0 gate is green (W0-A census,
W0-B registry, W0-D named base). Plan of record:
~/workspace/bazel-vs-impl/IMPL-PLAN.md (§3.1, §5 W1-A). The formats
in §3 are the contract; sibling lanes build against the plan text,
not against your code.

STANDING CLAUSES:
- DEFECTS: a defect is a measurement, not a rumor — every defect claim, including the coordinator's list, is UNVERIFIED until you re-derive it at the current pin (tree ancestry/grep, tool versions on the actual PATH, a fresh-staging reproduction, reconcile against any seat where the shape passes), and re-derivation is your first work before any fix is designed. A claim that dies is banked as a correction naming the discriminator — that is a landing. No defect report leaves your lane without its provenance line: tree, tool versions, fresh-repro result.
- VS development is the fast loop only (docs/procedure.md §1): one session via toolchain/session-start (the tree's own entry — session-start.vs per the CP33 cutover; use what the base carries and name it), records installed not recompiled, per-form eval + the form's own tests (vs test <pattern>, nothing wider), harvest, records.vs check stale 0 · doubled 0, commit source + changed records together, push small. Decommissioned relink/mint routes stay out.
- Commit to the branch as you go, never only at the end.
- INSTALL WHAT'S MISSING: if a tool, runtime, or host your work needs is not installed, install it and proceed — "not installed" is a step, never a stop. If an install genuinely fails, report the failure with its output.
- Local-box discipline: no foreground command over ~10 seconds on hatch — detached with a log, or filed to a venue via the job agent, one big job at a time.

BASE (step 0): the branch + hash named in W0-D's report (inserted
at dispatch). Verify by ls-remote; establish your own clean checkout
under ~/workspace/bazel-vs-impl/lanes/model/ (worktree from a fetched
clone; never the dirty 1brc checkout). Lane branch:
claude/bazel-w1-model, from that base. If the base cannot be
established, stop and report exactly what failed.

WORK:
1. src/vs/toolchain/build_model.vs (ns vs.toolchain.build-model):
   reader + schema validator for bazel.vs.edn per §3.1 (unknown
   capability name in any :caps budget — checked against the vs.cap
   registry — is an error; unknown top-level key is an error), and
   read/write for bazel.lock.edn per §3.2, byte-stable round-trip
   (canonical printing is W1-B's build-keys encoding — consume it if
   landed on your base, else implement the minimal canonical printer
   in build-model and flag the seam in your report).
2. VS's own bazel.vs.edn at the repo root, built from W0-A's census
   (build/census.edn on your base): module name, the sisters actually
   present, cache config per §3.5 defaults, no per-target overrides
   except any the census itself motivates (each override carries a
   comment naming why).
3. build-lock skeleton: bazel.lock.edn for VS itself with :resolved
   and :generated-digest populated as far as the census supports;
   :caps left as the empty map with a comment naming W4 as its owner.

TESTS + GATE: test/vs/build_model_test.vs — valid fixture validates;
each schema violation class fails with the specified error shape;
lockfile write→read→write is byte-identical. Gate: suite green in
the session, records check clean, branch pushed + ls-remote
read-back. Report: branch + tip (read back), test line, records
line, any plan-text ambiguity you had to resolve (name the choice).
Do not land to the integration branch — stream 1 coordinates that.
