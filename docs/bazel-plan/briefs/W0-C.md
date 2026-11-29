# Brief — Wave 0 Lane C: TeaVM/endive reconciliation (report only)

Plan of record: ~/workspace/bazel-vs-impl/IMPL-PLAN.md (§0, §5 W0-C).
Companion claims under test: ~/workspace/bazel-vs-scoping/SCOPE.md,
~/workspace/wasi-vs-bazel-manybody/SCOPE.md. REPORT ONLY — no code,
no commits, no pushes, no edits to any repo.

STANDING CLAUSES:
- DEFECTS: a defect is a measurement, not a rumor — every defect claim, including the coordinator's list, is UNVERIFIED until you re-derive it at the current pin (tree ancestry/grep, tool versions on the actual PATH, a fresh-staging reproduction, reconcile against any seat where the shape passes), and re-derivation is your first work before any fix is designed. A claim that dies is banked as a correction naming the discriminator — that is a landing. No defect report leaves your lane without its provenance line: tree, tool versions, fresh-repro result.
- INSTALL WHAT'S MISSING: if a tool your work needs is not installed, install it and proceed — "not installed" is a step, never a stop. If an install genuinely fails, report the failure with its output.
- Local-box discipline: no foreground command over ~10 seconds on hatch — detached with a log, or filed to a venue. Bound every grep/find (scoped dirs; exclude .git, node_modules, records). An unbounded recursive grep over ~/src + ~/workspace once stalled an agent 20 minutes and produced nothing — do not repeat it.

BACKGROUND: the scope docs describe a TeaVM Clojure sister carrying
endive (the Chicory successor) as VS's in-guest wasm runner, developed
on a separate "many-body" seat's line. Firsthand checks 2026-11-28
found NO teavm/endive/chicory code in ~/src/valuescript, ~/src/cohost,
or ~/src/eve — only doc mentions. Find where that work actually lives,
or establish that it isn't reachable from here.

WORK:
1. Candidate homes, bounded: (a) remote branches of
   johnmn3/valuescript, johnmn3/cohost.cljc, SeniorCareMarket/eve,
   johnmn3/atom.broker — git ls-remote with name patterns (teavm,
   endive, chicory, many-body, sister) rather than full listings
   where the listing is huge; (b) local checkouts under ~/src —
   branch names + grep of likely paths only, bounded; (c) J
   (j.slaa.us) via ~/workspace/tools/bin/sshj — bounded top-level
   listings of /home/john and /home/john/j (ls only; no recursive
   du/grep on J).
2. For every TeaVM/endive-facing claim in the two scope docs, return a
   verdict: VERIFIED with exact repo/branch/path, NOT FOUND with the
   searches run as evidence, or CONTRADICTED with the discriminator.
3. If a real tree is found: its build entry points (how the sister is
   compiled today), branch tip, pushed/current state, and what a
   teavm_library rule would have to wrap — facts read from the tree.

REPORT: claim-by-claim verdict table with provenance, the tree's
coordinates if found, and the list of scope-doc statements that must
be corrected if the tree is not where the docs assume. Firsthand
reads only — nothing from summaries, including this brief's.
