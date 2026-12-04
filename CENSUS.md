# CENSUS — valuescript, syntax-formalization Phase 2

Baseline before any fixing, at branch base origin/main
`6b3cda03e7d2bc451b248bdede1f92b09e81dd3b`. Tool pins: clj-kondo
2026.10.26, cljfmt 0.16.6, Splint 1.25.0, Carve 0.3.5, babashka
1.13.230. Method note: whole-path-set checker passes OOM-kill on
this loaded box (kondo holds its full cross-file analysis; one
pass passed 2.9 GB RSS), so every census below ran chunked per
directory and the chunks are summed — chunk file counts sum to
exactly the file counts they claim to cover. Raw outputs:
~/workspace/syntax-formalization/lanes/vs-spike/ (spike chunks,
census chunks, run logs).

## 1. The .vs spike — parse coverage, claimed exactly

All 2,236 tracked `.vs` files were copied path-preserved with the
extension swapped to `.cljc` and linted by clj-kondo (the fleet
reader). A file is PARSE-FAIL iff kondo reports a `:syntax`
finding in it. Chunk summaries sum to 2,236 files linted.

**Result: 2,221 of 2,236 .vs files parse (99.3%). 15 fail.**

Per directory:

| dir                                 | files | parse-ok | parse-fail |
| ----------------------------------- | ----- | -------- | ---------- |
| test                                | 745   | 741      | 4          |
| src                                 | 405   | 403      | 2          |
| specs                               | 309   | 306      | 3          |
| bench                               | 282   | 279      | 3          |
| test-xfail                          | 168   | 167      | 1          |
| wasm-threads                        | 114   | 114      | 0          |
| toolchain                           | 83    | 81       | 2          |
| veil                                | 46    | 46       | 0          |
| scripts                             | 17    | 17       | 0          |
| test-hosts                          | 14    | 14       | 0          |
| spike                               | 12    | 12       | 0          |
| vendor                              | 11    | 11       | 0          |
| repl                                | 11    | 11       | 0          |
| test-kernels                        | 5     | 5        | 0          |
| test-cljs-thread                    | 5     | 5        | 0          |
| test-browser                        | 4     | 4        | 0          |
| term                                | 2     | 2        | 0          |
| cohost-boot, inspect, test-fixtures | 3     | 3        | 0          |

The 15 parse-fail files, by measured cause:

- **Multi-segment qualified symbols** (VS namespace names contain
  `/`, so a qualified symbol has two slashes; the Clojure reader
  rejects it) — 3 files: `src/vs/kernel/wasm/boot.vs`,
  `src/vs/kernel/wasm/program_runtime.vs`,
  `specs/fold-fix/pair7/fragments/scan/program_runtime-staged.vs`.
- **Delimiter-unbalanced under any reader** (verified with a
  string/comment/char-aware balance scan agreeing with kondo) —
  2 files, both bench: `bench/1brc/solution_parallel.vs` (final
  depth +1), `bench/memcost/regionprobe.vs` (depth −1 at line 20).
  Plus 1 fragment by construction:
  `specs/fold-fix/probes/t_fold_compile.vs` ends mid-`defn`.
- **VS reader extensions the Clojure reader lacks** — 4 files:
  `bench/plb2/auto_bench.vs` (nested `#()`),
  `test/vs/native_reduce_test.vs` and `test/vs/wasm_polyglot_test.vs`
  (emoji char literal), `toolchain/eve-kernel.vs` (`\x` string
  escape).
- **Reader-test fixtures exercising shapes kondo's parser rejects**
  — 3 files: `test/vs/reader_conditional_test.vs`,
  `test-xfail/tests-and-ledgers/tl_01e_blob_large_payload_test.vs`
  (`tl_01e:` symbol), `toolchain/kernel-onedefn.vs` (char-literal
  shape).
- **Read, but kondo's Clojure special-form analysis rejects VS
  shapes** (`:syntax` at analysis level, not reader level) —
  2 files: `specs/fold-fix/cohost-parfuse/emitted/cohost_vanilla8.vs`
  (compiler-emitted code: unquote in binding positions),
  `test/vs/jit_ns_op_require_test.vs` (`(require)` with no libs —
  the shape the test exists to exercise).

Named sample (verdicts from the same runs): `src/vs/core.vs`
PARSE-OK; kernel ports `slab_io.vs`, `vars.vs`, `closures.vs`
PARSE-OK, `boot.vs` + `program_runtime.vs` PARSE-FAIL (above);
`toolchain/session-start.vs` (as .cljc) PARSE-OK;
`veil/veil.vs`, `wasm-threads/mesh.vs` PARSE-OK.

**What parse coverage does NOT mean:** the 2,221 parseable files
carry 20,244 semantic findings under the fleet kondo config
(20,406 findings in total, 162 of them the syntax findings
above; unresolved-symbol/-namespace/-var dominate — kondo has no model
of the VS core library, its macros, or its host interop). Semantic
lint over `.vs` is therefore NOT in the `bb lint` gate: it would
need a VS-core kondo model (the analog of Eve's `:lint-as`
teaching), a project of its own, sized by the 20,244 figure above.
The `.vs` gate remains VS's own suites (`bin/vs test`, the
conformance legs). Any `.vs` edit in this campaign goes through
the fast loop only (docs/procedure.md §1).

## 2. Kondo census — the repo's own Clojure-family sources

191 files (the repo's 190 non-vendor Clojure-family files + the
bb.edn this campaign adds). Findings by chunk:

| chunk                                        | files | errors | warnings | info |
| -------------------------------------------- | ----- | ------ | -------- | ---- |
| test/src-editing (coal-mine)                 | 102   | 41,579 | 4,080    | 90   |
| hosts                                        | 3     | 49     | 49       | 0    |
| test-kernels                                 | 8     | 14     | 1        | 3    |
| specs                                        | 6     | 1      | 9        | 0    |
| test-cljs-thread                             | 1     | 1      | 0        | 0    |
| test/cljs                                    | 14    | 0      | 7        | 1    |
| test/eve-kernel                              | 4     | 0      | 5        | 0    |
| test-xfail                                   | 17    | 0      | 9        | 0    |
| bench                                        | 20    | 0      | 14       | 9    |
| test-browser                                 | 2     | 0      | 3        | 0    |
| test/vs, test-fixtures, ex, deps.edn, bb.edn | 14    | 0      | 0        | 0    |

**Non-coal-mine total: 175 findings.** By type: unresolved-symbol
61, unresolved-var 41, unused-binding 22, unresolved-namespace 10,
redundant-nested-call 8, redefined-var 8, missing-body-in-when 5,
unused-value 4, redundant-primitive-coercion 4, duplicate-require
4, unused-namespace 3, namespace-name-mismatch 2, type-mismatch 1,
invalid-arity 1, redundant-str-call 1.
The hosts chunk (49 errors) is one shape: `hosts/jvm` calls
wasmtime FFI bindings (`w/wasmtime_*`) defined by a macro kondo
cannot see — the media retro's defcfn shape; it needs kondo
teaching (a named config exception) or it is noise, triaged in
the fix campaign.

**Coal-mine: 45,749 findings** (unresolved-symbol 41,424,
unused-binding 1,684, missing-else-branch 1,130, cond-else 480,
redundant-let 157, …). The corpus's checker namespace
`coal-mine.checks` does not exist in this repo — it is supplied
by the src-editing test harness; the corpus files are problem/
solution test data (385,820 lines), not maintained source.
Censused in full here; excluded from the gate paths with this
reason (see §5).

## 3. Splint census (non-coal-mine)

280 warnings. By rule: lint/prefer-method-values 164 (the
hosts/jvm FFI file dominates; Splint prints a literal `CLASS`
placeholder — hand work per site, per the Phase 1 retro),
naming/single-segment-namespace 44, style/prefer-clj-math 9,
style/pos-checks 7, style/prefer-clj-string 6, style/tostring 5,
style/eq-true 5, style/apply-str 5, naming/lisp-case 5,
lint/missing-body-in-when 5, style/plus-one 3, lint/into-literal
3, lint/identical-branches 3, style/eq-zero 2, lint/fn-wrapper 2,
lint/catch-throwable 2, and 1 each: style/not-some-pred,
style/minus-one, style/is-eq-order, style/first-first,
style/eq-false, lint/redundant-str-call, lint/no-op-assignment,
lint/let-when, lint/if-else-nil, lint/dorun-map.
(Coal-mine Splint, by amendment 2026-11-23: 20,461 warnings and
2 errors over 100 of the corpus's 102 files — the 2 errors are
Splint's own unknown-error on problem_61.cljc and problem_97.cljc
(reader literals "1%2" and "1N" in generated data), and the 2
unchecked files are those same files. By rule the mass is
style/eq-zero 3,512, style/apply-str 1,531, lint/into-literal
1,395, lint/if-else-nil 1,312, style/plus-one 1,246,
style/minus-one 1,038, lint/fn-wrapper 1,002,
style/prefer-clj-math 648, and a long tail. Census-only: the
corpus is excluded from the gate either way, per §2.)

## 4. Carve census (non-coal-mine)

27 vars reported: hosts 2 (`vs.host.wasmtime/i32`,
`vs.host.wasmtime/EXTERN_TABLE`), specs 8 (macro-probe fixture
libs: `sp1.lib/e1..e5,c3`, `t/f`, `t/g`), test-kernels 8
(`eve-kernel-test.*/run` — runner entry points), test-xfail 5
(fixture vars), test/vs 6 (class-load fixture libs loaded by
name), test/cljs 1 (`replicant-test/logged`). Triage per var in
the fix campaign; entry points and by-name fixtures are the
`.carve/ignore`-with-reason shape, never silent deletion.
(Coal-mine Carve, by amendment 2026-11-23: a whole-corpus
carve run aborts with no report (exit 1, no output — measured
twice). Run in six chunks of ~17 files, four chunks completed
with 29 vars reported (8 + 13 + 8 + 0); the last two chunks
were still running on the lane's box at amendment time, so 29
is a floor, not the corpus total. Census-only, like the
Splint count: the corpus is excluded from the gate either
way.)

## 5. cljfmt census

66 of 88 covered non-coal-mine files unformatted (per chunk:
bench 19/20, test/cljs 14/14, test-xfail 10/17, test-kernels 8/8,
test/eve-kernel 4/4, hosts 2/3, test/vs 2/6, specs 2/6,
test-browser 2/2, ex 1/1, test-cljs-thread 1/1, bb.edn 1/1,
test-fixtures 0/5, deps.edn 0/1). Coal-mine (by amendment
2026-11-23): the whole-corpus check does not complete on this
box — the first run was killed (exit 143) after ~15 minutes,
and a second run had emitted full diffs for only the first 5
of 102 files after ~35 minutes under load, every one of them
unformatted (the diffs run to hundreds of KB per file: the
corpus's layout is nowhere near the fleet format). The exact
unformatted count is therefore not measured; the census-era
observation stands — nearly every corpus file is unformatted.
Census-only: the corpus is excluded from the gate either way.

## 6. Vendor — the named exception, with its census

`vendor/` holds 219 Clojure-family files (vendor/eve 127,
vendor/cljs 91, hosts/jvm/deps.edn 1): byte-synced vendored trees
governed by deps.edn's `:cohost/vendor` manifest and
`scripts/vendor.py check`. Kondo over vendor/: 891 errors, 681
warnings, 60 info (1,632 findings; unresolved-symbol 643,
invalid-arity 238, unused-binding 218, …). **Exception proposed
in writing:** vendor/ stays out of this repo's gate paths —
editing vendored files to please this repo's linter breaks the
vendor sync, and each vendored tree's home repo runs the fleet
gate itself (Eve's own Phase 2 lane owns vendor/eve's source
repo). The counts above stay on record so the exception is a
measured one, not a blind spot.

The same exception covers dprint (`dprint.json` `"excludes": ["vendor/**"]`, added 2026-11-23 with the operator's
approval): a vendored tree's Markdown is byte-synced too, and `vendor/eve-text/PIN` pins its README by hash, so
formatting it here would break the pin. Measured when added: one vendored Markdown file failed `dprint check`
(`vendor/eve-text/README.md`). `bench/jolt/` (an upstream copy of jolt's benchmark suite) is excepted from Splint
the same way — its reason is in `.splint.edn`'s header.

## 7. Out-of-stack surfaces, counted not skipped

- JS (.js/.mjs/.cjs): 75 files. No fleet checker reads JS; the
  repo's admission gate (`scripts/check-js`) retired with maintenance mode, 2026-12-04
  (`docs/maintenance.md`). dprint
  covers Markdown + JSON in this campaign's docs leg.
- Python: 296 files; shell: 282 files. The pinned fleet stack
  has no Python/shell leg; counted here so the gap is explicit.
- `records/`: 94,422 generated files — build output, never source.
