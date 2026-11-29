# Brief — Wave 1 Lane B: action keys & unit digests (determinism)

HELD — dispatch only when the Wave-0 gate is green (W0-A census,
W0-B registry, W0-D named base). Plan of record:
~/workspace/bazel-vs-impl/IMPL-PLAN.md (§3.3, §3.4, §5 W1-B). The
key formats in §3 are the contract for every later wave and for
engine A — treat any ambiguity as a stop-and-report, not a choice,
unless the choice is provably invisible outside this lane.

STANDING CLAUSES:
- DEFECTS: a defect is a measurement, not a rumor — every defect claim, including the coordinator's list, is UNVERIFIED until you re-derive it at the current pin (tree ancestry/grep, tool versions on the actual PATH, a fresh-staging reproduction, reconcile against any seat where the shape passes), and re-derivation is your first work before any fix is designed. A claim that dies is banked as a correction naming the discriminator — that is a landing. No defect report leaves your lane without its provenance line: tree, tool versions, fresh-repro result.
- VS development is the fast loop only (docs/procedure.md §1): one session via toolchain/session-start (the tree's own entry — session-start.vs per the CP33 cutover; use what the base carries and name it), records installed not recompiled, per-form eval + the form's own tests (vs test <pattern>, nothing wider), harvest, records.vs check stale 0 · doubled 0, commit source + changed records together, push small. Decommissioned relink/mint routes stay out.
- Commit to the branch as you go, never only at the end.
- INSTALL WHAT'S MISSING: if a tool, runtime, or host your work needs is not installed, install it and proceed — "not installed" is a step, never a stop. If an install genuinely fails, report the failure with its output.
- Local-box discipline: no foreground command over ~10 seconds on hatch — detached with a log, or filed to a venue via the job agent, one big job at a time.

BASE (step 0): the branch + hash named in W0-D's report (inserted
at dispatch). Verify by ls-remote; establish your own clean checkout
under ~/workspace/bazel-vs-impl/lanes/keys/ (worktree from a fetched
clone; never the dirty 1brc checkout). Lane branch:
claude/bazel-w1-keys, from that base. If the base cannot be
established, stop and report exactly what failed.

WORK:
1. src/vs/toolchain/build_keys.vs (ns vs.toolchain.build-keys):
   canonical EDN encoding (defined once, here — sorted map keys,
   sorted sets, explicit string escaping, no locale dependence) and
   sha256 over it via vs.toolchain.sha256; unit digests per §3.3
   (per-sister native-record digest inputs; ns digest = hash of the
   sorted member record digests); action keys per §3.4 (rule +
   version, tool id + digest, cmd, declared env sorted, input unit
   digests sorted, sister configuration, unit, :grant map).
2. test/vs/build_keys_test.vs: same logical input in different
   insertion orders and in fresh processes yields identical keys;
   flipping any single key field (including one grant facet) changes
   the key; unit digest changes iff a member record digest changes.
3. Add gate check-action-key-determinism as a .vs tool
   (toolchain/check-action-key-determinism.vs, per the pure-VS
   constraint — scripts/gate-battery is not extended): runs the
   determinism suite twice in separate processes and diffs the
   emitted key table.

GATE: determinism suite green, the new gate tool green,
records check clean, branch pushed + ls-remote read-back.
Report: branch + tip (read back), the key table's hash from both
processes (they must match — quote both), records line, and any
canonicalization edge you found (name it; encoding edges are
exactly what this lane exists to surface). Do not land to the
integration branch — stream 1 coordinates that.
