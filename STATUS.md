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
  the bench geomean harness. The repo's own JS gate is
  scripts/check-js (admission rule); the fleet tool that applies is
  dprint (JSON/Markdown legs). No kondo/Splint/cljfmt surface exists
  for JS — recorded honestly in CENSUS.md.
- Python 296, shell 282: toolchain sources; no fleet checker applies
  (the pinned stack has no py/sh leg) — counted in CENSUS.md as
  out-of-stack, not silently skipped.
- No bb.edn existed at base; CLAUDE.md exists (repo conduct file);
  no AGENTS.md existed (docs/procedure.md already refers to one).

## Steps

- [x] 0. Clone, verify tip, branch.
- [x] 1. Fleet templates installed byte-identical (.cljfmt.edn,
      .clj-kondo/config.edn, .splint.edn — cmp-verified against
      ~/workspace/syntax-formalization/templates/); AGENTS.md
      verbatim from template (the .vs coverage paragraph is added
      after the spike, step 2); bb.edn created with the fleet tasks
      adapted to the real lint paths above + the Splint pin task
      (narcis wiring). Commit.
- [ ] 2. Spike (.vs parse coverage) + census → CENSUS.md. Commit.
- [ ] 3. Baseline gate before formatting (named `vs test` subset).
- [ ] 4. Format pass, own commit; gate again.
- [ ] 5. Fix campaign by rule class, pipeline edits, gate per batch.
- [ ] 6. Gates on: dprint.json (own commit), .githooks/pre-commit,
      fmt twice no-op, `bb lint` exit 0.
- [ ] 7. RETRO.md; push branch; final report.

## Log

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
