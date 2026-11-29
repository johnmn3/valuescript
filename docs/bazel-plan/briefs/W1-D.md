# Brief — Wave 1 Lane D: Layer-2 import proof checker (pure VS)

HELD — dispatch only when the Wave-0 gate is green (W0-A census,
W0-B registry, W0-D named base). Plan of record:
~/workspace/bazel-vs-impl/IMPL-PLAN.md (§3.6 Layer 2, §5 W1-D);
vocabulary: src/vs/cap.vs as landed by W0-B (on your base — if it
is not there, stop and report; this lane consumes the registry,
it does not recreate it).

STANDING CLAUSES:
- DEFECTS: a defect is a measurement, not a rumor — every defect claim, including the coordinator's list, is UNVERIFIED until you re-derive it at the current pin (tree ancestry/grep, tool versions on the actual PATH, a fresh-staging reproduction, reconcile against any seat where the shape passes), and re-derivation is your first work before any fix is designed. A claim that dies is banked as a correction naming the discriminator — that is a landing. No defect report leaves your lane without its provenance line: tree, tool versions, fresh-repro result.
- VS development is the fast loop only (docs/procedure.md §1): one session via toolchain/session-start (the tree's own entry — session-start.vs per the CP33 cutover; use what the base carries and name it), records installed not recompiled, per-form eval + the form's own tests (vs test <pattern>, nothing wider), harvest, records.vs check stale 0 · doubled 0, commit source + changed records together, push small. Decommissioned relink/mint routes stay out.
- Commit to the branch as you go, never only at the end.
- INSTALL WHAT'S MISSING: if a tool, runtime, or host your work needs is not installed, install it and proceed — "not installed" is a step, never a stop. wasm-tools is expected at /home/hatch/.local/bin/wasm-tools; if absent, install it. If an install genuinely fails, report the failure with its output.
- Local-box discipline: no foreground command over ~10 seconds on hatch — detached with a log, or filed to a venue via the job agent, one big job at a time.

BASE (step 0): the branch + hash named in W0-D's report (inserted
at dispatch). Verify by ls-remote; establish your own clean checkout
under ~/workspace/bazel-vs-impl/lanes/proof/ (worktree from a fetched
clone; never the dirty 1brc checkout). Lane branch:
claude/bazel-w1-proof, from that base. If the base cannot be
established, stop and report exactly what failed.

WORK:
1. src/vs/toolchain/build_proof.vs (ns vs.toolchain.build-proof) on
   the existing pure-VS wasm reader (vs.toolchain.wasm — read it
   first; extend it only if the import section is genuinely
   unreadable through it, and name any extension in your report):
   parse a module's import section; map each import to a capability
   via the vs.cap registry (WASI preview1 names → their 0.2
   interfaces; vs.host frame families → their interfaces per the
   capability plan's convergence table in
   ~/workspace/wasi-capability-mapping/IMPL-PLAN.md §6); emit the
   proven capability set as EDN. An import that maps to nothing is
   an UNKNOWN — collected and reported, never silently dropped.
2. toolchain/build-proof.vs: the .vs tool wrapping it (single module
   in → proven set out; tree mode → per-artifact map).
3. Run tree mode over every wasm artifact the current tree ships
   (find them; the census on your base names the build outputs) and
   commit the result as build/proof.edn.
4. Cross-check: for the same artifacts, extract imports with
   wasm-tools and diff against your checker's import lists.

TESTS + GATE: test/vs/build_proof_test.vs — fixtures: a module with
known imports yields exactly the expected proven set; a doctored
module carrying an unmapped import fails with the unknown import
named. Gate: proven set computed for 100% of shipped artifacts;
wasm-tools cross-check agrees on 100% of imports (every disagreement
is a checker bug you fix, or a named adapter case in the report —
there is no third outcome); unknown-import fixture fails as
specified; records check clean; branch pushed + ls-remote read-back.
Report: branch + tip (read back), artifact count, import count,
disagreement count with dispositions, records line. Do not land to
the integration branch — stream 1 coordinates that.
