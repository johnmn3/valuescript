# RETRO — valuescript, syntax-formalization Phase 2

Branch `syntax/formalization-1` on johnmn3/valuescript, base
`6b3cda03e7d2` (origin/main at dispatch). 21 commits: templates,
spike + census, baseline, format pass, fix batches A–O, gates.
Final state: `bb lint` exits 0 cold-cache over the gate paths —
clj-kondo 0 errors / 0 warnings, Splint 0, Carve report clean,
cljfmt check clean, dprint check clean. No `.vs` file was changed
by this lane (verified: the base→tip diff over `*.vs` is empty).

## The .vs coverage verdict (the spike, CENSUS.md §1)

clj-kondo's reader parses **2,221 of 2,236** `.vs` files (99.3%).
The 15 failures are named in CENSUS.md with causes: multi-segment
qualified symbols (VS namespace names contain `/`) in three
kernel files, VS reader extensions (nested `#()`, emoji char
literals, `\x` escapes), reader-test fixtures whose subject is
malformed input, one emitted-code file, one fragment that ends
mid-defn by construction — and two genuinely delimiter-unbalanced
bench files, verified with a string/comment/char-aware balance
scan independent of kondo: `bench/1brc/solution_parallel.vs`
(depth +1) and `bench/memcost/regionprobe.vs` (depth −1 at
line 20). Those two are reported here as findings for the repo;
this lane did not touch them (bench subjects; a lint-driven edit
is not the fast loop's business without a semantics call).

Parse coverage is not semantic coverage: under the fleet config
the parseable files carry 20,244 semantic findings, because
kondo has no model of VS core. Closing that needs a VS-core
kondo model (the `.vs` equivalents of the defc hook and the
eve-deftype `:lint-as` below, at language scale) — a project of
its own, sized in CENSUS.md. The branch's AGENTS.md states the
law exactly: `.vs` is not in the `bb lint` gate; the `.vs` gate
is `bin/vs test`; `.vs` edits go through the fast loop only.

## Census → zero accounting (non-coal-mine gate paths)

- clj-kondo: 175 findings → 0. Real fixes: 3 missing
  `clojure.string`/`clojure.java.io` requires, unused bindings
  renamed, redundant nested calls flattened, one no-op
  self-rebinding deleted, one file renamed to the ns↔file
  underscore convention. Teaching: the `defc` analyze-call hook
  (49 + 41 findings in hosts/jvm) and `:lint-as` for
  `eve.deftype/eve-deftype` (14 in test-kernels). The rest are
  per-form ignores with the reason written at the site, in three
  recurring shapes: ns-less standalone scripts analyzed as one
  shared `user` namespace (duplicate-require / redefined-var
  artifacts), VS-runtime namespaces the cljs test harness loads
  before the file (`vs.dom`, `vs.cljs`), and generated kernel
  cases whose subject is the very form flagged (fixes live in
  the `.cases` sources, not the generated files).
- Splint: 280 warnings → 0. ~90 faithful rewrites (predicates,
  `clojure.math`, `str/join`, wrappers), 7 per-form disables
  with reasons, and two named exceptions (next section).
- Carve: 27 vars → 0 reported: 26 kept by name in
  `.carve/ignore` (five reasoned groups: runner entry points
  resolved by symbol, probe libs loaded by name from `.vs`,
  EM4 entries, analyzer fixtures, class-load libs), 2 deleted
  as genuinely dead (`vs.host.wasmtime/i32`,
  `replicant-test/logged`), 1 already deleted with the lisp-case
  batch (`EXTERN_TABLE`).
- cljfmt: 66 of 88 files unformatted → all formatted; a second
  `bb fmt` is a no-op.
- dprint: 236 of 267 Markdown files unformatted → formatted;
  check clean.
- Coal-mine corpus (censused, excluded as fixture data with the
  reason in CENSUS.md): kondo 45,749; Splint 20,461 warnings +
  2 errors (Splint's own reader failures on generated data
  literals) over 100 of 102 files; Carve 29 vars over the four
  of six chunks that completed (whole-corpus carve aborts with
  no report); the cljfmt corpus check does not complete on
  this box (killed on one run, still crawling on a second —
  every file it reached is unformatted). All three legs are
  amended into CENSUS.md with their measured states.
- Vendor (219 files, byte-synced): censused (kondo 1,632) and
  excluded with the reason written, as in Phase 1.

Baseline honesty: VS's own gate on this box is the harness's
60 s/file wall — the named subsets (`bin/vs test
'test/vs/reader'`, `'burndown_probe'`) read files=4 walled=4
and files=5 walled=5 **before and after** the campaign,
verdict-for-verdict identical. No test file was measured to
pass or fail on this box at either end; nothing in the branch
claims otherwise. The repo-side evidence that the edits are
semantics-free is the pipeline discipline (form-level replaces,
gate recount after every batch) plus the two compile-level
checks that did run here: the JVM `clojure.math` require proof
and babashka's method-value support check.

## Fleet proposals (from this repo's evidence)

1. **`lint/prefer-method-values` needs a fleet answer.** In
   this repo 155 of 160 suggestions print a literal `CLASS`
   placeholder — Splint cannot name the receiver's class, so
   the suggestion is not actionable as printed, and the
   receivers are overloaded Panama FFM calls, JS-host values
   with no JVM class, and reference-mirroring ports. This repo
   excepts 18 files by name through the rule's `:excludes`
   (reason in `.splint.edn`). If the fleet keeps the rule on,
   expect every FFI- or JS-heavy repo to file the same
   exception.
2. **`naming/single-segment-namespace` vs leaf test/bench
   namespaces.** All 44 flagged namespaces here are tests,
   fixtures, probes, pages, scripts, or Benchmarks Game ports
   whose names are harness-visible identities; the repo's
   source namespaces are all segmented. Excepted per file
   (44 `:excludes` entries, reason in `.splint.edn`). A fleet
   carve-out for test/bench trees would retire most entries.
3. **Splint 1.25 has no per-path config.** A path-keyed
   `.splint.edn` (the shape Phase 1 notes describe for sp1)
   is silently inert — verified against the 1.25.0 sources:
   local config keys are the global map, genre symbols, and
   rule symbols only. Per-file exceptions are a rule's
   `:excludes` matchers (regexes over the path; dots must be
   EDN-escaped as `\\.`). Per-form disables are
   `#_{:splint/disable [rule]}` discards. The metadata form
   `^{:splint/disable [...]}` also works for Splint but
   **breaks kondo**, which analyzes the metadata's rule
   symbols as namespace references (and keyword rule names
   are not recognized by Splint). Template docs should carry
   the two working shapes.
4. **dprint's pin should read 0.65.0.** `npm:` plugin
   specifiers landed in dprint 0.55; a 0.50.2 install (what
   this box had) canonicalizes `npm:@dprint/markdown@0.29.0`
   as a file path and the docs leg cannot run. Phase 1's
   narcis used 0.65.0. Any fleet text pinning 0.50.2 is
   wrong.
5. **Kondo teaching shapes that worked, for the fleet
   cookbook:** an analyze-call hook that rewrites a defining
   macro call to `(def name (fn [params] (throw ...)))`
   (params counted from the macro's signature forms) covers
   FFI definers whose argument forms are values, not
   bindings — used here for `vs.host.wasmtime/defc`, the
   media lane's `jolt.ffi/defcfn` shape. `:lint-as
   {eve.deftype/eve-deftype clojure.core/deftype}` covers
   Eve's deftype in test code — but the durable fix is Eve
   shipping clj-kondo exports for `eve.deftype`, which the
   Eve Phase 2 lane owns; this repo's config line is marked
   as the stopgap it is.

## Lessons banked

- **Kondo verdicts on ns-less scripts are visit-order and
  cache dependent.** Files analyzed as one shared `user`
  namespace flag duplicate-require / redefined-var on
  whichever file the analyzer visits second; a warm `.cache`
  from a vendor run made an Eve var (`ea/$`) read unresolved
  that a cold run accepts. Per-chunk recounts hid two
  duplicates the full-gate run caught. Final recounts must be
  cold-cache and full-gate; the cache is gitignored here for
  the same reason (it was swept into one commit by `git add
  -A` mid-campaign and untracked in the next).
- **A linter's fully-qualified suggestion is not
  require-free — re-measured.** Splint's `clojure.math/sqrt`
  suggestion throws `ClassNotFoundException` on a bare JVM
  run without `(require 'clojure.math)` (proof-run here).
  The kondo recount belongs in the same commit as any
  Splint-driven rewrite.
- **Generated files: annotations live in the generator's
  source or they die.** Regenerating the codec probes with
  `gen-probes` silently dropped hand-added ignores that
  existed only in the generated `.cljc` files; the fix
  campaign now keeps them in the `.cases` rows. Also found:
  `numbers.cases` line 2 reads `(int \a)` where the committed
  `numbers.cljc` reads `(unchecked-int \b)` — source and
  generated file diverge in content at base (`gen-probes
  --check` fails on all seven sets; six differ only by
  layout). This lane left `numbers.cljc` exactly as committed
  — regenerating would change a measured case — and reports
  the divergence for the repo to resolve.
- **Carve's internal kondo does not resolve this repo's
  hook file** (it warns `hooks/vs_host_wasmtime not found`
  where the standalone kondo resolves it). The carve report
  is still complete for defs it can see, but a var defined
  only through a hook-taught macro would be invisible to
  carve rather than reported. The gate's kondo leg is
  unaffected.
