# STATUS — valuescript syntax-formalization Phase 2 lane

Branch: `syntax/formalization-1`, fresh clone at
~/workspace/syntax-formalization/lanes/valuescript.
Base: origin/main `6b3cda03e7d2bc451b248bdede1f92b09e81dd3b`
(git ls-remote verified at dispatch; local HEAD matched after a
quota-truncated first checkout was restored with `git reset --hard`).

## Tree shape at base (git ls-files, records/ excluded unless noted)

- Total tracked files: 101,877 — of which `records/` is 94,422
  generated record files (wasm + digest-named stamps). NOT source;
  outside every lint path by construction.
- `.vs` sources: 2,236 (src 405, test 745, specs 309, bench 282,
  test-xfail 168, wasm-threads 114, toolchain 83, veil 46, rest
  scattered). .vs is NOT Clojure-reader text — coverage comes from
  the spike (step 2), claimed exactly as n of 2,236.
- Clojure-family (.clj/.cljc/.cljs/.edn), non-records: 409 files.
  Of those, vendor/ holds 219 (vendor/eve 127, vendor/cljs 91, +1)
  — byte-synced vendored trees; census counts them separately and
  CENSUS.md carries the named-exception proposal. The repo's own
  Clojure-family sources: 190 files (test 126 incl. the
  test/src-editing coal-mine fixture corpus 102, bench 20,
  test-xfail 17, test-kernels 8, specs 6, test-fixtures 5,
  hosts 3, test-browser 2, test-cljs-thread 1, ex 1, deps.edn 1).
- JS (.js/.mjs/.cjs): 75 — bench references, admitted host wrappers,
  the bench geomean harness. The repo's JS admission gate
  (scripts/check-js) retired with maintenance mode, 2026-12-04
  (docs/maintenance.md); the fleet tool that applies is dprint (JSON/Markdown legs). No kondo/Splint/cljfmt surface exists
  for JS — recorded honestly in CENSUS.md.
- Python 296, shell 282: toolchain sources; no fleet checker applies
  (the pinned stack has no py/sh leg) — counted in CENSUS.md as
  out-of-stack, not silently skipped.
- No bb.edn existed at base; CLAUDE.md exists (repo conduct file);
  no AGENTS.md existed (docs/procedure.md already refers to one).

## Steps

- [x]0. Clone, verify tip, branch.
- [x]1. Fleet templates installed byte-identical (.cljfmt.edn,
  .clj-kondo/config.edn, .splint.edn — cmp-verified against
  ~/workspace/syntax-formalization/templates/); AGENTS.md
  verbatim from template (the .vs coverage paragraph is added
  after the spike, step 2); bb.edn created with the fleet tasks
  adapted to the real lint paths above + the Splint pin task
  (narcis wiring). Commit.
- [x]2. Spike (.vs parse coverage) + census → CENSUS.md. Commit.
  SPIKE DONE: clj-kondo 2026.10.26 reader parses 2,221 of 2,236
  .vs files (99.3%); 15 parse-fail, classified in CENSUS.md.
  Method: whole-tree passes OOM-killed twice on this loaded box
  (kondo holds the full cross-file analysis; RSS passed 2.9 GB),
  so the measurement ran as 20 per-directory passes over a
  path-preserving .vs→.cljc copy tree; chunk summaries sum to
  exactly 2,236 files linted. CENSUS DONE: kondo non-coal-mine
  175 findings; Splint 280; Carve 27; cljfmt 66/88 unformatted;
  coal-mine censused (45,749 kondo) and excluded from gate paths
  as a fixture corpus with the reason written; vendor censused
  (1,632) and excluded as byte-synced trees, reason written.
  bb.edn lint paths now name the gate set exactly; AGENTS.md
  gained the repo-specific .vs coverage paragraph. Coal-mine
  cljfmt/Splint/Carve runs still in flight at this commit —
  CENSUS.md says so and is amended when they land.
- [x]3. Baseline gate before formatting (named `vs test` subset).
  BASELINE (this box, measured 2026-11-22): `bin/vs test
  'test/vs/reader'` → files=4 pass=0 fail=0 walled=4;
  `bin/vs test 'burndown_probe'` → files=5 pass=0 fail=0
  walled=5; a direct `bin/vs compile` of one small reader test
  did not finish in 240 s. Every compile walls at the harness's
  60 s/file timeout on hatch's 1.5 shared CPUs — the known
  hatch shape (cf. the Nov suite baseline's 21 walled). WALLED
  is not a verdict: the baseline is "no file measured", and the
  post-format gate is the identical subsets compared
  verdict-for-verdict. Logs: vs-spike/baseline-gate*.log.
- [x]4. Format pass, own commit; gate again. DONE: `bb fmt`
  reformatted exactly 66 files (the census count), pure
  formatting; post-format gate identical to baseline (4 walled
  - 5 walled, verdict-for-verdict).
- [x]5. Fix campaign by rule class, pipeline edits, gate per
  batch. DONE, one commit per class: A (eve-kernel ns-less
  script artifacts + real unused-require fixes), B (redundant
  nested calls/coercions), C (bench ns-less harness artifacts),
  D (unused bindings → _-forms), E (sp1 probe fixture), K1/K2
  (Splint faithful rewrites + reasoned disables), F
  (unresolved-namespace: 3 real requires + runtime-namespace
  ignores), G/M (defc kondo hook + FFI constant naming), H
  (eve-deftype :lint-as + generated-case ignores in the .cases
  sources), I (namespace-name-mismatch: one file renamed to the
  underscore convention, one fixture ignore), N (Splint
  :excludes exceptions for prefer-method-values and
  single-segment-namespace, every file named in .splint.edn),
  O (Carve: 26 kept by name in .carve/ignore, 2 dead vars
  deleted). Every chunk recounts to kondo 0/0 and Splint 0;
  carve-report exits 0. Findings banked along the way: kondo's
  verdicts on the ns-less scripts are cache/visit-order
  dependent (the final recount runs cold-cache); numbers.cases
  and the committed numbers.cljc diverge in content at base
  (left untouched, reported in RETRO).
- [x]6. Gates on: dprint.json (own commit), .githooks/pre-commit,
  fmt twice no-op, `bb lint` exit 0. dprint.json pinned
  byte-identical to the Phase 1 repos'; docs format pass
  formatted exactly the 236 files the check flagged. NOTE: the
  docs leg needs dprint ≥ 0.55 for npm: plugin specifiers
  (Phase 1 used 0.65.0); this box's dprint was a 0.50.2 install
  that canonicalizes npm: specs as paths — 0.65.0 is now
  installed in ~/.local/bin. Full `bb lint` cold-cache run:
  see the log entry below.
- [x]7. RETRO.md; push branch; final report. RETRO.md written
  (fleet proposals: prefer-method-values and
  single-segment-namespace exceptions, the Splint 1.25
  config-shape correction, the dprint ≥0.55 pin correction,
  the kondo teaching cookbook; findings: the numbers.cases ↔
  numbers.cljc content divergence, the two unbalanced bench
  .vs files). Branch pushed at the tip recorded in the final
  report to the coordinator.

## Log

- 2026-11-23 ~03:00 ET — FULL GATE GREEN: `bb lint` cold-cache
  exits 0 (all five legs). The first full run caught 3
  shared-user-namespace duplicate-require warnings the
  per-chunk recounts could not see (levenshtein.clj, replay.clj)
  — fixed with the established reasoned ignores; the second
  full run reached lint-docs and failed on this file's own
  post-format-pass edit (STATUS.md itself), formatted; the
  third run is the green one. Post-format VS subsets re-run:
  reader files=4 walled=4, burndown files=5 walled=5 —
  verdict-for-verdict identical to the step-3 baseline.
  Coal-mine census amendments: Splint landed (20,461 warnings
  - 2 errors over 100 of 102 files, CENSUS.md §3); Carve
    amended as a floor (29 vars over 4 of 6 chunks — whole-corpus
    carve aborts with no report) and cljfmt as not-completing on
    this box (killed at 143 once; a second run reached 5 files,
    all unformatted) — CENSUS.md §§4–5 carry the measured states.
    Environment: dprint 0.65.0 installed in ~/.local/bin (the
    box's 0.50.2 cannot resolve npm: plugin specifiers; kept at
    vs-spike/dprint-0.50.2.bak).
- 2026-11-22 ~19:40 ET — BOX INCIDENT (not a repo defect): writes
  to /home/hatch failed with EDQUOT for ~25 minutes (device showed
  27G free; /home/hatch is a btrfs subvolume — a subvolume qgroup
  cap hit by the aggregate of all seats' work; even appends to
  existing files failed, /tmp unaffected). Writes recovered on
  their own; device usage had dropped ~1G at recovery. Census v1's
  test/ chunk had already been killed pre-incident for OOM-climbing
  (2.3 GB RSS — chunked finer in census v2, by subdirectory).
- 2026-11-22 ~18:35 ET — FLEET TEMPLATE CORRECTION applied:
  templates/cljfmt.edn now sets `:sort-ns-references? false`
  (Phase 1 media retro: sorting :require lists reorders namespace
  load order — semantics, not formatting; the break was proven by a
  reader-normalized form-tree diff). This lane had copied the
  pre-correction template in step 1; .cljfmt.edn re-copied from the
  corrected template and cmp-verified byte-identical. Committed
  separately so the sync is auditable.
  Also banked from the media RETRO (items 4–5): kondo's unused-*
  family systematically false-positives on portable .cljc —
  references inside only some #? arms don't count (minimal repros
  in the media lane's RETRO.md). Expect the same shape in VS's
  cljc-adjacent sources; triage with repros, never blanket
  suppressions.
- 2026-11-22 ~18:20 ET — clone's first checkout was truncated by a
  "Disk quota exceeded" error mid-checkout (df showed 27G free
  after; the reset completed the full 101,877-file tree, status
  clean). Provenance note only; tree verified clean at base tip.
