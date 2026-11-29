# Brief — Wave 0 Lane D: base & cache reconciliation (report only)

Plan of record: ~/workspace/bazel-vs-impl/IMPL-PLAN.md (§5 W0-D, §7
DP-2). REPORT ONLY — no merges, no pushes, no edits to any repo.
Your report names the campaign's base; Wave 1 does not start until
it lands.

STANDING CLAUSES:
- DEFECTS: a defect is a measurement, not a rumor — every defect claim, including the coordinator's list, is UNVERIFIED until you re-derive it at the current pin (tree ancestry/grep, tool versions on the actual PATH, a fresh-staging reproduction, reconcile against any seat where the shape passes), and re-derivation is your first work before any fix is designed. A claim that dies is banked as a correction naming the discriminator — that is a landing. No defect report leaves your lane without its provenance line: tree, tool versions, fresh-repro result.
- INSTALL WHAT'S MISSING: if a tool your work needs is not installed, install it and proceed — "not installed" is a step, never a stop. If an install genuinely fails, report the failure with its output.
- Local-box discipline: no foreground command over ~10 seconds on hatch — detached with a log. The full records check is a long run: detached, logged, never foreground. An out-of-tree records check is not a verdict — check in-tree or not at all.

THE QUESTION: on 2026-11-28 the operator ordered the main merge by
route (a), the full eve-mint; the report of record says the merge
landed — main and integration brought to one tip, merged tree
checking at 18,634 definitions, stale 0 · doubled 0, provenance
carry applied. But git ls-remote on johnmn3/valuescript at
2026-11-28 14:52 ET read: main = 94aa6c80a6cd586e4fd53da510d8ae5354e3b115,
claude/zealous-lamport-t99phl = f739af1e27b7b3ad110ad3982c21c9c5dd690ef9,
1brc = 5e76f093be3b86c6c994615e6aa7397a98d56a5a. The two tips are NOT
the same hash. Reconcile this.

WORK:
1. In a scratch clone under ~/workspace/bazel-vs-impl/lanes/base-recon/
   (fetch both branches with enough history for ancestry — the
   ~/src/valuescript checkout is a blobless partial clone whose log
   traversal fails; do not rely on it): merge-base of main and
   integration; whether either tip is an ancestor of the other;
   commits each side holds that the other lacks (subjects + counts);
   which side carries the eve-mint merge (evidence: the merge commit,
   the five java.io files whose records went stale pre-merge).
2. Run toolchain/records.py check on the tree you identify as the
   merged base (detached, logged, in-tree) and report definition
   count + stale/doubled firsthand. If the full check is not feasible
   in this lane, say so plainly and give the strongest check you did
   run, named as such.
3. Name THE BASE: exact branch + full hash, with the ancestry
   evidence. If neither current tip is the merged tree, say which tip
   lanes branch from, and why, in those terms.
4. DP-2 evidence: ~/.cache/vs-session/ layout and keying (read the
   session-start cache code in the tree — session-start.vs per the
   CP33 cutover, .py if that is what the base carries; name which);
   ~/.cache/cohost/aot/ existence and layout on this box; where
   src/cohost/aot.cljc actually lives (NOT in this box's ~/src/cohost
   @ coord/b11 — find the repo/branch, via ls-remote + targeted fetch
   of that one file if needed). Conclude with an evidence-based
   recommendation: tier-2 CAS beside the existing caches (plan
   default) vs generalizing aot.cljc. Recommendation only — the
   decision is recorded at Wave 2.

REPORT: ancestry verdict with hashes + commit subjects, the
records-check result (or its named limitation), the named base
(branch + full hash), DP-2 evidence + recommendation. Firsthand
reads only — verify the merge account, do not repeat it.
