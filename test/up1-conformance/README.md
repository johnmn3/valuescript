# UP1 — Jolt's conformance corpus against ValueScript

The harness runs the portable (`:portability :common`) rows of Jolt's conformance corpus
(`vendor/jolt-conformance/corpus.edn`, vendored byte-for-byte and never edited) through the ValueScript
compiler and reports a verdict per row. It is bash and `.vs` only.

```
test/up1-conformance/run --smoke      # the 23-row smoke subset (smoke.edn), ~25 s
test/up1-conformance/run --all        # all 4,834 :common rows, ~25 min on 4 cores
test/up1-conformance/run --selftest   # the harness's own self-test (also runs before every corpus run)
test/up1-conformance/run --all --match 'numbers / '        # rows whose "suite :: label" matches an ERE
test/up1-conformance/run --all --check-receipt test/up1-conformance/receipts/common.tsv
```

`run --help` prints the full contract. Output goes to `test/up1-conformance/out/<mode>/` (git-ignored):
`results.tsv` (one line per corpus row: id, verdict, detail, suite, label), `summary.txt`, `report.txt` (the
reds grouped by verdict and detail) and `run/<id>/` (each case's program and its compile and run logs).

## How a row becomes a verdict

1. **Self-test.** `selftest.edn` holds 32 synthetic rows in the corpus schema, each naming the verdict the
   harness must give (`:up1/want`). They run through the same path before any corpus run; one disagreement —
   or a diagnostics crash after a verdict — stops the run before a corpus number is printed (exit 3). They pin
   the comparison contract (value-equality, never printed form; map and set order never matter; a seq equals
   its vectorized `:expected`), the negative verdicts (so an `=` that answers true too often cannot read as
   green), both `:throws` paths, laziness of evaluation, and the scanner.
2. **Extract** (`extract.vs`, compiled with `vs compile` and run under wasmtime). It reads the corpus with VS's
   own reader and applies the overlay (`vendor/jolt-conformance-overlay/corpus.edn.d/exclusions.edn`). Rows
   that are not `:common` — 2,146 `:jvm` rows and the 2 rows with no `:portability` (both `java.io`) — are
   recorded as skipped and never compiled. For each `:common` row it writes `cases/<id>.vs`:
   - `case-helpers.vs` (the verdict helpers, in `user`);
   - the row's `:actual`, split at its top-level forms by a text scanner into raw spans (each form with the
     whitespace, comments and `#_` discards before it, so VS's reader sees every byte of the row). A top-level
     `(do …)` is hoisted into its forms, as Clojure's compiler treats a top-level `do`, only when it holds a
     top-level-sensitive form (`def…`, `ns`, `require`, `use`, `import`, `refer`, `alias`, `declare`,
     `extend…`, `load…`); a `do` with none reaches VS whole, so a row about `do` itself is tested on VS's `do`.
     Every span but the last is emitted as its own top-level form, byte for byte — the source is never
     re-printed from read data, which would drop metadata and rewrite `#()`, syntax-quote and literals;
   - `(def up1-a (try [:ok (user/up1-force <last form>)] (catch :default x [:threw x])))` — `up1-force` is
     the oracle's `force-deep` (`certify.clj`): every key, value and element realized inside the same `try`,
     so a raise while realizing the value is a raise, as it is on the JVM — then the same for `:expected`
     (evaluated after `:actual`, as the reference harness does), then `(user/up1-report up1-a up1-e)`.
   The case id is the row's position in the corpus (`c0000`…`c6981`); `manifest.tsv` records every row's
   disposition.
3. **Compile and run**, each case in its own scratch directory, `--jobs` at a time: `vs compile`
   (`scripts/vs-wasm-leg --cli compile`, the entry `bin/vs` spawns — linked over the minimal core and
   windowed past the threshold exactly as `vs test` compiles), then `wasmtime run -W threads=y
   -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir <scratch>::/ case.wasm`, bounded by
   `UP1_COMPILE_TIMEOUT` (60 s) and `UP1_RUN_TIMEOUT` (30 s). Every case is its own process: a trap in one
   cannot touch another.
4. **Verdict.** The program prints `UP1-VERDICT <kind>`, computed in VS by `user/up1-report`:
   - a value row passes when `(= actual expected)` is `true` — the corpus contract
     (`vendor/jolt-conformance/test-conformance/SPEC.md`, "Row schema": "Comparison is value-equality (`=`),
     never string/printed-form"); `:expected` strings are JVM `pr-str` renderings with every seq vectorized,
     so a printed comparison would fail every seq-returning and every multi-key map row by construction;
   - an `:expected :throws` row passes when evaluating `:actual` — realizing it included, as the oracle does —
     raised. The pass's detail names what was raised (`raised: …`), so every `:throws` green can be audited.
   When the program dies before it can print a verdict, the driver names why. An uncaught `throw` reaching
   the top level from one of the row's own hoisted forms (`RUN-TRIP form <k> throw …` with `<k>` in their
   range) is a raise; from any other form it is the harness's, reported as `run-trip`. A **named trip**
   (`RUN-TRIP form <k> <name>` — an unarmed host leg, an unported member) and a **wasm trap** are crashes,
   never raises, so a `:throws` row they end is red.

### Verdicts

| verdict | meaning |
|---|---|
| `pass` | value-equal, or raised as `:throws` asks |
| `fail-value` | both evaluated; `(= actual expected)` is not `true` |
| `fail-threw` | `:actual` raised where a value was expected |
| `fail-nothrow` | `:expected :throws`, `:actual` returned a value |
| `compare-threw` | `=` itself raised |
| `expected-threw` | the `:expected` source raised in VS |
| `compile-gap` | a form the emitter cannot lower (`V <form> 0 …`, rc 77); the detail says whether the form is in `:actual` or `:expected` |
| `compile-trip` | a trip thrown in analyze or IR (`X <stage> …`, rc 75); attributed by compiling `:expected` alone |
| `compile-trap` / `compile-timeout` / `compile-nooutput` | the compiler crashed, ran out of time, or wrote no module |
| `run-trip` | a named trip at run time (`RUN-TRIP form <k> <name>`), detail = the name |
| `run-trap` | a wasm trap, detail = the trap and its innermost frames named through the program's `.names` |
| `run-invalid` / `run-timeout` / `run-noverdict` | the linked module did not validate, ran out of time, or printed no verdict |
| `skip:jvm` / `skip:no-portability` / `skip:overlay-excluded` | not run |

## Determinism

Every case is compiled from the same bytes and run in a fresh process with a fresh scratch directory; the
verdict depends on nothing else but the time bounds. `--receipt <file>` writes the run's verdicts;
`--check-receipt <file>` compares a run with one, row by row, and exits 1 on any difference.
`receipts/common.tsv` is the committed record of the full `:common` run on this branch's artifact;
`receipts/baseline-4913d0bf7.tsv` is the run before any product fix (`.summary.txt` beside each).

## Timing and the perf section

Every row is timed: `timing.tsv` (per row: verdict, compile ms, run ms, suite) and `timing-summary.txt` (per
top-level suite and in total; its first line is `UP1-TIMING:`). The rows run `--jobs` at a time, so a row's time
includes its neighbours' load; the sums over many rows are what is compared.

`perf/` is the perf section: the benchmarks the bench survey compiled GREEN, run on the same artifact with the same
wasmtime invocation, and the gate that holds them.

```
test/up1-conformance/perf/prepare-data            # the 1brc inputs (once per box)
test/up1-conformance/perf/inventory               # what runs, and every missing name of what does not (INVENTORY.md)
test/up1-conformance/perf/run-perf [--tier heavy] # time the runnable rows of perf/benches.tsv
test/up1-conformance/perf/perf-check [--tier heavy] [--conformance <run --all out>] [--bank]   # the gate
```

The numbers and thresholds live in `bench/HIGH_WATER.json` (`up1.*`); `PERF-DISCIPLINE.md` says how they are
used; `perf/KNOWN-ISSUES.md` holds the regressions that are tracked, not fixed.

## The overlay

`vendor/jolt-conformance-overlay/corpus.edn.d/exclusions.edn` is where an *intentional* ValueScript
divergence is recorded: `{:suite … :label … :status :excluded|:re-expect [:expected …] :reason "…"}`. The
extractor refuses the run on an entry without a `:reason`, a stale entry (matches no row) or an ambiguous
label. A product bug is never excluded there — it stays red until it is fixed.

## Known limits of the verdict

- **Keywords are `:`-prefixed strings in VS.** `(= :a ":a")` is `true` and `(pr-str ":a")` prints `:a`, so a
  row whose only difference is keyword-versus-string reads green. The corpus's own equality rows catch the
  defect itself; the harness cannot see past it, because the runtime has no way to tell the two apart.
- **Chars are one-character strings in VS**, with the same consequence for `\a` versus `"a"`.
- **VS's numeric `=`.** `(= 1 1.0)` is `true` (JVM: `false`), so a row whose only difference is integer versus
  double reads green; two equal bigints are never `=` (`(= 18446744073709551616N 18446744073709551616N)` is
  `false`), so a row holding a bigint reads red whatever its subject.
- **A compile-time refusal is a raise only when its diagnostic is a registered deliberate refusal.**
  An `:expected :throws` row passes on a raise the program itself observes (a caught throw, or
  `RUN-TRIP … throw` from a hoisted form) — and, since the bookkeeping lane of 2026-10-26, on a
  compile-time refusal whose diagnostic is in the driver's deliberate-refusal registry
  (`refusal_credit` in `run`): `Cannot recur across try`, `Can only recur from tail position`,
  `Duplicate case test constant:`, `Unrecognized date/time syntax:`, `Invalid number:`. Each registered diagnostic is
  emitted at exactly one compiler site, and only as the refusal of the condition it names, mirroring
  Clojure's own compile-time refusal of the same form — so crediting it cannot mistake VS failing a
  form for its own reasons for a refusal. Every other compile-time refusal stays uncredited: no sound
  rule tells an `unsupported form …` trip or an `Unable to resolve symbol: …` trip from VS failing a
  form for its own reasons (an unported form, a core fn with no body), although the JVM oracle counts
  its CompilerException as a raise. Rows stranded by an uncredited refusal whose behavior is
  nevertheless Clojure's are dispositioned in the overlay, with the reason recorded. The self-test
  pins both directions: registered refusals credited, an unsupported form and an unresolved symbol
  not credited. (History: on the baseline, 4 rows read red this way — `fn*` / `loop*` misuse, an
  unresolved head — and packet A3 added eight more refused at compile time with Clojure's message:
  a malformed `catch` (c0827–c0829) and a `recur` across a `try` (c0830–c0833, and c0867 across
  `binding`, which expands to one).)
- **Any raise satisfies `:throws`** — the corpus contract. A row that raises for another reason than the one
  it tests (a missing feature that raises rather than trips) passes.
- **Compile attribution is one-sided**: `expected:` means the `:expected` form fails to compile on its own;
  the `:actual` may fail too. `actual:` means the `:expected` form compiles alone.
- **Hermetic runs.** A case sees only its scratch directory, so a row that reads one of jolt's own files
  (`(slurp "README.md")`) fails for that reason.
- 157 `:common` rows are listed by upstream's `profile.edn` as non-portable (jolt reader/printer features,
  JVM interop); they run, and `summary.txt` counts them apart, so either denominator can be quoted.
- `UP1-ACTUAL` / `UP1-EXPECTED` are diagnostics, bounded at 32 elements and 6 levels; they are never compared.
  VS's `pr-str` double-encodes non-ASCII text, so those lines can show mojibake for it.
