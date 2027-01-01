# Testing

Four layers, from seconds to minutes: the static gates, the CLI's self-test, the `.vs` suite, and the by-form
build — the corpus's per-def records re-linked into the shipped pair, reproducing the committed bytes.

## The `.vs` suite — `vs test`

```
VS_TEST_TIMEOUT=20 bin/vs test -v          # from the repository root; patterns (ERE) narrow it
bin/vs test --jobs 3                       # three files at a time; the verdict lines still print in discovery order
bin/vs test --list                         # the files the suite discovers, one a line
bin/vs test --rebank                       # the whole suite, then the receipt rewritten from it — only from a green run
```

`vs test` discovers every `.vs` and `.cljs` file under `test/` (`VS_TEST_DIR` overrides), and for each one, in a scratch copy:
**compiles** it exactly as `vs compile` does (linked over the core, behind the `clojure.test` prelude when the file
names it, windowed past the size threshold) and **runs** the linked module under wasmtime, the working directory
preopened as `/`. The compile is bounded by `VS_TEST_COMPILE_TIMEOUT` seconds (default 600) and the run by
`VS_TEST_TIMEOUT` seconds (default 60); a file's `;; vs-test-timeout: N` in its first 20 lines raises both. The compile
has its own bound because its time follows the source it composes, not the test: `binary_abi_test.vs` composes 36
`java.*` shim sources and compiles in 101 s alone on four CPUs (2026-12-04), and under `--jobs 3` each compile gets one.

A test has no host: `(vs.host/served)` is empty and every `vs.host` op is refused by name, which the tests of a missing host
rely on (`hi_net_refused_test.vs`, `host_check_world_test.vs`). A file that has to start programs says so in its first 20
lines, `;; vs-test-host: native`, and runs on the native engine with the bridge on (`vs-aot --host`; `test_host_marker_test.vs`).
`native` is the one value: a line that says another is `FAIL`, and names the line. A file that asks for a host without the
line is `WALLED`, and its verdict says what to write; so is one in which no check passed and
every failed one is a refused op (`is` catches the refusal and the file runs on). With another failed check, or one that
passed, it is `FAIL`: each failed check is printed, and the line to write under them. Both are red, exit 1.

| verdict  | when                                                                                                                                                                                                                                                |
| -------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `PASS`   | the run exits 0 and its `N passed, M failed` summary has M = 0 (or it prints no summary)                                                                                                                                                            |
| `FAIL`   | the run exits 0 with M > 0, times out, or exits non-zero otherwise                                                                                                                                                                                  |
| `WALLED` | the compile links nothing (a form the emitter cannot lower, a trip in analysis, a trap, a compile timeout), or the run trips (`RUN-TRIP`), traps, or does not validate — the compiled path's own wall, counted apart so it can never read as a pass |

The summary line is `VS-TEST: files=N pass=P fail=F walled=W`; exit 0 only when F = W = 0 and N > 0, and a pattern
that matches nothing exits 1.

**The legs.** A run with no pattern ends with two more checks after the files, each a named verdict on the summary
line — `VS-TEST: files=N pass=P fail=F walled=W up1-smoke=PASS eval-parity=PASS` — and exit 0 needs both PASS:

| leg           | runs                                                                                                 | PASS when                                                                 |
| ------------- | ---------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------- |
| `up1-smoke`   | `test/up1-conformance/run --smoke --check-receipt test/up1-conformance/receipts/finish-11a577fe.tsv` | the harness exits 0: every selected row's verdict is the pinned receipt's |
| `eval-parity` | `test/eval-parity/run`                                                                            | it exits 0: `EVAL-PARITY: … diff=0 -> PASS`                               |

The legs belong to the default suite: a run with a pattern, or over another suite (`VS_TEST_DIR` set: a scratch copy, `toolchain/test`, `src/repl/test`), has none (its summary is unchanged). `VS_TEST_LEGS=0` skips them; `VS_TEST_LEGS=1` asks for them over a `VS_TEST_DIR` suite; `VS_TEST_UP1_CMD` and
`VS_TEST_EVAL_PARITY_CMD` replace a leg's command (the hermetic pins `tl-07c` and `tl-12c` stub them). The UP1 harness
and the bank are the repository's own — there is no CI leg: nothing waits on a hosted run.

**`--jobs N`** runs N files at a time (`VS_TEST_JOBS` is the default, 1 serial). Each file keeps its own scratch
directory and process; the verdict lines print in discovery order, and every file's verdict is the serial run's —
`tl-08a` compares the two summaries and the lines. Run it alone on the box: a file's bound is wall clock, so a loaded box
turns a slow file into a timeout.

**`--rebank`** is the one way the receipt moves. It runs the WHOLE suite (no pattern, legs on) and rewrites
`.vs-test-receipt.json` from that run — the command, the summary, `files`/`pass`/`fail`/`walled`, both legs'
verdicts, the builder's and the core's sha256, the commit, the time (US Eastern) and one `rows` line per file — through a
temporary file and a rename, so the receipt is whole or unchanged. A run that is not `fail=0 walled=0` with both legs
PASS exits 1 and leaves the receipt exactly as it was; `--rebank` with a pattern exits 2. `VS_TEST_RECEIPT` names another
receipt (and is required when `VS_TEST_DIR` is set: a receipt of another tree is never banked as this one's). When the bank
may move: a new baseline is a green full run on the landed builder, banked in the same branch as the change that made the
file count or the rows move; a regression is a red run, which cannot be banked.

**The reclamation work** (`docs/reclaim/README.md` §5, 2026-10-06): with its landing — `kernel.wasm` rebuilt and the
chain's eight files — the suite reads `VS-TEST: files=223 pass=222 fail=0 walled=1` (5:48–6:05 PM ET; the wall is
`epoch_large_scale_test`, for the reason the work's size-classes.md proves); before it, on the builder its base
`6bb84879a` committed, `files=223 pass=217 fail=0 walled=6` (4:41–4:58 PM ET: the five more are the work's own files
that need its rows or pin what it fixes).

**The expected result** is `fail=0 walled=0` with both legs PASS: no file in the discovered tree is red by design
(a test that is red until a work unit lands lives in `test/xfail/<area>/`, which `vs test` never discovers — `test/.vs-test-fixtures`
names `xfail`, `hosts` and `kernels` — and moves into the discovered suite under `test/` when it is green), and `.vs-test-receipt.json` records no FAIL and no WALLED. The numbers below are the
history of the earlier branches — what a past tree measured, not what this one expects.

**An earlier expected result** on a past tree: `VS-TEST: files=214 pass=213 fail=0 walled=1` (measured 2026-10-06, 04:01–04:19
AM ET, `VS_TEST_TIMEOUT=60`, from the repository root, on the `vs src` Phases 1–4 branch — its four new files
`test/vs/src_cmd_test.vs`, `src_eval_test.vs`, `src_registry_test.vs`, `watcher_test.vs` among the passes). The wall is
`test/vs/epoch_large_scale_test.vs` (`WALLED(run trap)`: its fourth test executes `unreachable` in `program/zipmap`), the
same at the branch's base `5afa68c9` (210 files) and earlier at `88be6c9` (`files=206 pass=205 fail=0 walled=1`,
12:32 AM ET) and `3c0c9d390` (`files=204 pass=203 fail=0 walled=1`, 12:15 AM ET) — the parent's
`docs/cljs-compat/design.md` records it. `.vs-test-receipt.json` records every
file's verdict line from the operator-banked run (117 files, banked at `f6ff748f9`); a run is compared with it row by
row, and the files added since have no row there until the receipt is re-banked. `test/vs/toolchain_bake_test.vs`
compiles the whole baker in front of itself and takes about 16 s of its 20 s bound on an idle 4-core machine, so run
the suite alone on the box.

`toolchain/test/file_test.vs` (the file capability) writes into its preopen, so it runs from a scratch directory,
not from the suite.

## The static gates — `scripts/gate-battery`

```
bash scripts/gate-battery        # its price is the `battery` row of toolchain/prices.tsv; RESULT: GREEN / RED
```

The battery is tier 2's first runner (`docs/maintenance.md`): it reads a landed pair before it is pushed, and
`scripts/host-smoke` follows it. The table names the gates this document describes; `docs/maintenance.md` lists all 19.

| gate                       | holds                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                              |
| -------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `check-intern-table`       | `intern.vs`'s rows extract, every id in the core band 0x01–0xFF, no duplicate; `core_vars.vs`'s roster extracts                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| `check-imports`            | both shipped artifacts import WASI and nothing else, and their manifests say so                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| `check-abi`                | the shipped artifact exports `memory` + `_start`, carries no custom section, and its table is not a probe's (I1, I2)                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| `check-symbol-fence`       | no tool reads symbol facts from a shipped module's surfaces (I5)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| `check-import-dag`         | every import of the modules the bake joins resolves to its own layer or a lower one — the memory ← `kernel.wasm` ← `runtime.wasm` ← the kernel WATs ← the corpus ← `boot.wat`, the driver — except the kernel WATs' six kept upcalls into the corpus, each a line of the plain allowlist `.import-dag-upcalls` with its reason; `docs/import-dag.md`'s measured block equals the tree's; every module and both artifacts pass wabt 1.0.39 and wasmtime 45.0.1 under the flags of record, and the drivers pass exactly those flags (`docs/import-dag.md`; `--self-test` proves each check can fail) |
| `dsl-port-gate`            | each kernel module `bake-cut` assembles (boot, slab-io, vars, program-runtime, closures, mesh) is emitted from its wasm-DSL port (`src/vs/kernel/wasm/<module>.vs`) by `toolchain/dsl-emit`, assembles under bake-cut's own wabt invocation, and exports every name the port declares; it writes the emitted WATs `check-import-dag` reads, so it runs first |
| `check-dsl-one-definition` | the wasm DSL's surface is defined once, read from the source text of `vs.wasm.transpile`, `vs.wasm.types` and `vs.wasm.parse`: every head of `parse-body-form`'s dispatch is listed once; no op is both a table row and a hand-dispatched case; every node a parser builds has exactly one `emit` method; every hand-dispatched `wasm/<name>` head is in `known-w-bare-names`; every head `vs.wasm.parse` builds is one the transpiler parses, or an ingest-only head named with its reason (`DSL-ONE-DEFINITION: … -> OK`; `--self-test` reads each rule red on a mutated copy)                   |

Every gate is a plain pass/fail check — none keeps a shrink-only baseline. `check-wasm-ratchet` and `check-js`, the port's JS-elimination
gates, retired with maintenance mode (2026-12-04, `docs/maintenance.md`). The battery also prints the freshness line
and the census table.
No workflow runs the battery. Every commit runs tier 1 — `scripts/check-tier1`, which
`scripts/install-git-hooks` wires as the pre-commit hook (`docs/maintenance.md`). `check-import-dag` and `dsl-port-gate` need wabt (`npm install wabt@1.0.39` in `vs/`, or its `bin/`
on `PATH`).

**Freshness.** `scripts/check-artifact-freshness` checks the committed builder against the committed corpus: its
manifest describes its bytes, every corpus file hashes to what the build compiled, no kept or orphaned template
member's source has changed, both sidecars are sealed for these bytes, and the core re-derived from the builder is
byte-identical to the committed core. Its line ends `-> FRESH` or `-> STALE`; `--require-fresh` exits 1 on STALE;
`--self-test` proves each check can fail. For a by-form landing (the manifest's `method=by-form`) the battery
prints this line, not gated, and it reads with the by-form reason: a by-form build makes no generation claim, so
the binding currency checks are the records tree's own — `records.py check` (no stale, no doubled stamps) and
`records.py verify` (the sealed artifact is the tree's current records).

## The CLI's self-test

```
bash scripts/vs-wasm-leg --self-test
```

The launcher's contract, asserted end to end: `run` and a bare path answer through the artifact, compiling and linking
the program as `vs test` does — a `try` whose handler calls core fns, `let`, `str`, `=` and a read against the working
directory run, an uncaught throw is a `RUN-TRIP` (exit 1), a symbol nothing binds is the compile's refusal (exit 75),
and no scratch directory stays behind; an unknown verb or option exits 2, named; `vs compile` completes with its four
receipts and writes a module that runs, and `-o` names where it is written; on every compile path a `<stem>.wasm` and
`<stem>.names` kept beside the source survive `-o` elsewhere byte for byte, nothing else lands beside the source or
stays in TMPDIR, a compile that fails leaves an existing module and the `-o` path as they were, and `-o <the source>`
exits 2; an absent artifact or wasmtime exits 3 / 4; `-e` and `eval` print the last value as documented, through the
compiled path (`-e '(println (= 1 1))'` prints `true`); `vs test` tells PASS, FAIL and WALLED apart, never writes the
test tree, and exits 1 on no match; the windowed compile writes the in-process bytes; a program links over the core,
and over the builder when it names a compiler namespace; THE SOURCE MAP (docs/sourcemap.md): a compile's module
carries its map (`VS_SOURCEMAP=0` none) and a form's code maps to its line and column, `--sourcemap`'s text reads back
through `vs detranspile` and compiles to the same bytes, a map-less module is refused, `vs dwarf` appends the line
table, a trap's frames are printed through the map, and a module with no map reads back as wasm DSL.

## `-e` and `eval` against the boot interpreter's answers

```
bash test/eval-parity/run
```

`vs -e` and `vs eval` ran the builder's boot interpreter until they moved onto the compiled path. `bank.tsv` holds that
interpreter's answer to each of the 167 cases in `cases.txt`, in both modes (rc, stdout, the stderr report);
`divergences.tsv` pins the compiled path's answer for each row that is no longer the interpreter's, with the reason —
a trap the interpreter ended in, a value or an order the compiled language gives differently, a value the interpreter
had no printer for, or a defect found on the compiled path (pinned, so it stays in view until fixed). A row that is
neither is a `DIFF`; the run ends `EVAL-PARITY: rows=334 same=260 listed=74 diff=0 -> PASS`. `run --bank <out>`
re-banks from the tree.

## The toolchain's own checks

| command                             | proves                                                                                                                                                                                                           |
| ----------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `bash toolchain/check-fixtures`  | the wasm reader's facts for every module in `toolchain/fixtures/` equal the expected facts byte for byte                                                                                                         |
| `bash toolchain/check-linktools` | each link tool (`merge2`, `validate`, `kept`, `streamdiff`, `scan-leaflike`, `dropdel`) reproduces the expected outputs in `toolchain/fixtures/linktools/` byte for byte                                         |
| `bash toolchain/wat-roundtrip`   | each of the six kernel WATs bake-cut assembles survives the WAT → VS → WAT round trip: its round trip assembles to its own bytes, and is its own round trip (`WAT-ROUNDTRIP: 6/6`; about two minutes on 4 cores) |

The suite carries their fast halves: `toolchain_wasm_test.vs`, `toolchain_linktools_test.vs`,
`toolchain_bake_test.vs`.

## The by-form build: the self-hosting proof

The strongest test of the compiler is that it compiles itself — per form. A resident session compiles the corpus's
forms one by one and writes each definition's record into `records/`; the shipped pair is then linked from that
records tree alone (`toolchain/records.py linkstream`, then the link's passes over the template cut), and a
rebuild from the same tree reproduces the committed pair byte for byte. `vs/toolchain/mint-records` is how
records are minted — the files a change touches, in the per-form flow; a full-set re-mint of the whole tree is a
whole-tree re-mint, the coordinator's call, never a work unit's. `docs/build.md` has the procedure.

A landing is cross-checked by re-deriving it: `records.py check` reads the tree's stamps clean, `records.py verify`
binds the sealed pair to the tree's current records, `scripts/check-artifact-freshness` re-derives the core from
the committed builder, and the symtab tool's `verify` (`toolchain/symtab.vs`) must accept both sealed sidecars.
(The pre-flip chain — gen-1/2/3 with gen-3 == gen-2 as the fixed point and a `compare` stage reading `REPRODUCED` —
is retired as a producing path and as a check; build checks run only via this per-form flow.)
