# AGENTS.md — working in this repo

## The gate

`bb lint` is the gate: clj-kondo (default fail level — warnings
fail), Splint, Carve report, cljfmt check, and dprint check, all with
the fleet-pinned tool versions. Run it before you consider any work
done; fix findings to zero and re-run. The repo's own tests/boot
smoke also stay green — a lint-clean tree is not a compiling tree,
so run the repo gate after every batch of fixes, not only at the
end.

## Editing Clojure code — one pipeline

1. **clj-replace** makes form-level changes (it matches the old form
   ignoring layout; write the new form for content, never style).
2. **clj-paren-repair** (clojure-mcp-light) repairs structure if an
   edit unbalanced parens — then the fleet **`cljfmt fix`** renders
   the format of record. (The repair tool bundles an older cljfmt;
   its internal formatting is never the final word.)
3. **clj-kondo** lints the edited file; the edit is not done until
   kondo is no worse than before it.

Non-form edits (comments, docstrings, single tokens) may be plain
text edits; if they change a file's layout, the format pass still
runs.

## Where work lands: main

**Landed means on `main`** (John, 2026-12-07 1:30 AM ET: "Get things on main so I'm no longer fucking with branches. That's what we mean by landed"). Work starts from `main`; a finished change is pushed to `main` as a normal fast-forward (fetch and merge `origin/main` first; TIER1 GREEN; never force, never `--no-verify`, no PRs), and engine packs and pins travel with any change to the source key in that same push.

## Shipping a records change: the release (deltas)

A records change ships as a **delta** over the pinned records release (base **0.9.5**; deltas 0.9.5.1, 0.9.5.2, …). The flow is: merge → `bin/vs hydrate` → edit
and harvest → `bin/vs release cut <library>` → `bin/vs release push` → TIER1 → commit `release/RELEASE.edn` with the
records → push. A fresh clone with nothing installed starts with `bin/vs hydrate` (fetch + verify the pinned release; no engine replacement); `bin/vs upgrade` (the engine pack, then hydrate) is for a tree that already has an older release installed. Both are explicit. A cut refused for caps, or because the tree is behind
another delta, is fixed at its cause (merge and rebuild, or a reviewed caps edit), never worked around. Refreezes are
coordinated, one at a time. See `docs/release/RELEASE-MODEL.md` (AGENTS quickstart) and `docs/procedure.md` §1a.

## The rules are fleet rules

`.cljfmt.edn`, `.clj-kondo/config.edn`, and `.splint.edn` in this
repo are byte-identical copies of the fleet templates — CI, editors,
and agent tools all read these same files, so system-wide and
edit-local rules cannot drift. Never edit them here to make this
repo pass: a rule change is proposed to the fleet templates and
propagates to every repo. Per-repo exceptions live in the config
file's header, named, with the reason written.

## No cheats

- Warnings fail. Never pass `--fail-level error`, demote a linter
  level, or add an `:exclude` to make the gate pass.
- A suppression (`#_{:clj-kondo/ignore …}`, a Splint disable, a
  Carve keep-list entry) is allowed only with the reason written at
  the site or in the commit — a suppression without a reason is
  reverted.
- Fixes fix the code: delete the unused var, correct the arity,
  rename the shadowed binding. Never hide a finding.
- Tool versions are pinned (clj-kondo 2026.10.26 · cljfmt 0.16.6 ·
  Splint 1.25.0 · clojure-mcp-light 0.2.2); Splint needs babashka
  ≥ 1.12.205 on PATH.

## This repo: the .vs coverage law

ValueScript sources (`.vs`, 2,236 files) are not Clojure-reader
text. Measured Nov 22 2026 (CENSUS.md §1): clj-kondo's reader
parses **2,221 of 2,236**; the 15 failures are named in CENSUS.md
with their causes (multi-segment qualified symbols, VS reader
extensions, reader-test fixtures, two genuinely unbalanced bench
files). `.vs` files are NOT in the `bb lint` gate — parse coverage
is not semantic coverage: 20,244 semantic findings stand between
the fleet config and a `.vs` gate, and closing them needs a
VS-core kondo model, a project of its own. The `.vs` gate is VS's
own: `bin/vs test` and the conformance legs. Any change to a `.vs`
source goes through the fast loop only (docs/procedure.md §1) —
never a lint-driven edit, never a relink-per-change.
