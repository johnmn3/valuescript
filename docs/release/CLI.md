# The `vs` command line: inventory, proposed surface, gap table (release unit R1)

R1 of the RELEASE campaign (coordinator, 2026-11-30 9:19 AM ET; John: "the CLI API must be fully polished and the
packaging and dev experience smoothed for release"). The order is: **inventory** every verb the shipped CLI really
has, then **propose one coherent verb set**, then list the **gaps** (exists / renamed / missing). **No implementation
until Toby's plan (R0) accepts the surface.** This file changes no code.

Cut from integration `claude/zealous-lamport-t99phl` @ `3bfc095ecd` and merged with integration @ `0345be93d3` (Wave 7) when it moved. The run-cache fix (`claude/fix-run-cache-key` @
`bead75e737`) has not landed and is **not merged here**: nothing in this inventory depends on it, and the timings below
are the ones a user gets on integration.

Receipts are in `lanes/r1-cli/inv/`:
- the help texts (`help.txt` from the leg, `native_help.txt` from the native front, `scripts_vs-wasm-leg_--help.txt`,
  `bin_vs_test_--help.txt`, `repl_vs-repl_--help.txt`, `repl_vs-nrepl_--help.txt`, `vs-aot_help.txt`,
  `bin_vs_-Sdescribe.txt`);
- the probe matrices (`probes-leg.txt`, `probes-native.txt`: one command a row, its exit code, wall time, and the
  first lines of stdout and stderr), run from a scratch directory with the programs `hello.vs`, `exit3.vs`,
  `throw.vs`, `bad.vs`, `unres.vs`, `last.vs` and `dep/` (a `deps.edn` with `:paths ["src"]` and one library).

The box was shared with other lanes while these ran (load average 17–25). Wall times are given so that a cold
compile can be told from a warm run; they are not benchmarks.

## 1. The entry points that ship

| entry point | what it is | how a user reaches it | receipt |
| --- | --- | --- | --- |
| `bin/vs` (also the npm `bin` names `vs` and `valuescript`) | a bash launcher with three routes, in this order: (1) THE RUN CACHE's hand-off (`scripts/mesh-fast`): `vs run <file>` and `vs <file.vs>` start the cached program directly; (2) the **native front** (`src/engine/aot/out/vs`, a C launcher over `src/vs/main/front.wasm`), when it is built and `VS_ENGINE` is not `wasmtime`; (3) otherwise the **leg**, `scripts/vs-wasm-leg --cli` (5,307 lines of bash on wasmtime) | `npm install` / `npm link`, or the path | `bin/vs` |
| `scripts/vs-wasm-leg` | the bash CLI; `--help` is a 429-line contract (verbs, the compile / run / eval / test contracts, exit codes, 28 environment variables) | directly, or as route (3) | `scripts_vs-wasm-leg_--help.txt` |
| `src/engine/aot/out/vs` | the native front: `vs.main` (`src/vs/main.vs`), a ValueScript program, run by `vs-aot` | built by `cc -o aot/out/build aot/build.c && aot/out/build`, which is documented only in `docs/binary-native-STATUS.md` and `docs/chicory-selfhost/STATUS.md` | `native_help.txt` |
| `aot/out/vs-aot` | the universal native launcher: `vs-aot <module.wasm> [args]`, `--build`, `--built`, `--ir`, `--modc`, `--law`, `--toolchain-id`, plus `--host`, `--term`, `--inherit-env`, `--dir`, `--env` (used by `docs/examples/` and the REPL host) | the examples tell users to type it (`docs/examples/reagami_counter/README.md`) | `vs-aot_help.txt` |
| `aot/out/vs-load`, `vs-term`, `vs-interp`, `vs-embed-native`, `vs-boot` | internal hosts that the front spawns | not meant to be typed | `aot/build.c` header |
| `src/repl/vs-repl` | the terminal REPL (Python 3 host over a wasmtime engine) | bare `vs` on the leg; README tells users to type `vs/repl/vs-repl` | `repl_vs-repl_--help.txt` |
| `src/repl/vs-nrepl` | the nREPL server for Calva (Python 3) | `vs/repl/vs-nrepl [--port N]` (src/repl/README.md, src/repl/CALVA.md) | `repl_vs-nrepl_--help.txt` |
| `toolchain/vs-build.vs` | the compiler's self-build (records mint, link, land) | `vs build …` on the native front only | `native_build_help.txt` |
| `package.json` scripts | `npm test` = `bin/vs test`; `vendor` = `python3 scripts/vendor.py` | `npm install` | `package.json` |
| `bazel.vs.edn` + `bazel/rules_vs` | the Bazel build description and rules; since Wave 7 a `.vsjar` carries `META-INF/vs/caps.edn` (its proven caps) | Bazel, not `vs` (never run locally by the lanes) | `bazel/rules_vs/docs/DESIGN.md`, `test/vs/build_jar_test.vs` |
| `bb.edn` | lint tasks only (splint, clj-kondo) | `bb …` | `bb.edn` |

## 2. Verb inventory: what each verb really does today

Columns: **leg** = a fresh checkout (no native build); **native** = the native front built. An exit code is shown as
`rc`. "Cold" means the first compile of a program; "warm" means the run cache was hit.

| verb / spelling | flags | leg | native | exit codes (measured) | receipt / notes |
| --- | --- | --- | --- | --- | --- |
| `vs run <file.vs> [args…]` | `--max-threads N` (before the file; caps the threads, native front) — `--workers N` **removed** 2026-11-30 on both routes (refused, rc 2, naming `--max-threads`) | compiles, links and runs it multi-threaded; the first ever run also builds the C embedder and **prints gcc warnings on the user's stderr** (`mesh.c:699 'dbt' set but not used`) | the same through the front | 0 · program's code (3) · 1 for an uncaught throw (`RUN-TRIP …`) · 75 for a read or resolve error · 2 for usage | `probes-*.txt`; cold 60–140 s at load 22, warm 0.1–0.2 s |
| `vs <file.vs> [args…]` | none | the same as `run` | the same | the same | |
| `vs eval <file.vs>` | `--max-threads N` (native front) — `--workers` removed as for `run` | runs it, then prints the last value | the same | as `run` | |
| `vs -e '<form>' [-q] [-- args]` / `--eval` | `-q` | evaluates one form; a nil result is not printed | the same | as `run` | `-e` and `-M -e` print the same |
| `vs count <file.vs>` | none | prints the number of top-level forms | the same | 0, 2 | |
| `vs compile <file.vs>` | `-o/--out`, `--aot` (in the leg's contract, **not in either help's usage line**), `--sourcemap`, `--debug`, `--validate`, `--repl`/`--no-repl`, `--print-sources` (native only, **in no help**) | writes `<stem>.wasm` and `<stem>.names`; **prints nothing on success** although docs/build.md says it prints "one receipt per stage on stdout" | the same | 0 · 75 · 77 (a gap) · 65 (no output) · 66 (does not validate) · 2 | |
| `vs detranspile <module.wasm>` | `-o`, `--map`, `--mappings`, `--dsl` | reads the module back through its source map | the same | 0, 2 | |
| `vs dwarf <module.wasm>` | `-o`, `--comp-dir` | DWARF from the source map | the same | 0, 2 | |
| `vs test [pattern…]` | `-v`, `-j/--jobs N`, `--rebank`, `--list` | **the compiler's own suite** under `test/` (`VS_TEST_DIR` overrides); it is not a project's tests | the same | 0 · 1 (a file failed) · 2 | `bin_vs_test_--help.txt` |
| ~~`vs mesh <file.vs>`~~ | — | **removed** 2026-11-30 (John "fix it"): rc 2, "there is no `vs mesh` … run it with `vs run <file.vs>`"; gone from the leg's help | the same refusal | 2 on both | `lanes/r1-cli/fix-pass.txt` |
| `vs build …` | `--plan`, `--jobs`, `--link`, `--land`, `--kernel`, `--tests`; `mint`, `eve-mint` | `unknown verb 'build'` rc 2 | **the compiler's self-build** (records), not a project build; `vs build --help` prints from `vs.main.help` without compiling (G5, fixed 2026-11-30; it compiled the build tool for over 60 s) | 2 on the leg | `native_build_help.txt` |
| `vs edit <file>` | `--debug`, `--browser`, `--dom`, `--port`, `--no-open` | Veil, the editor | the same | 0, 2 | |
| `vs inspect` | `--port`, `--no-open` | the local network dashboard; in `vs --help` since G20 (2026-11-30) | the same | 0, 2 | |
| `vs src …` / `vs src! …` | 16 subverbs (`find`, `refs`, `callers`, `overview`, `history`, `rename!`, …) | structural source editing; native: `vs src --help` prints without compiling (G5, fixed); the frozen leg still compiles first (over 60 s) | the same | | `bin_vs_src_--help.txt` (timed out at 60 s) |
| `vs` (no arguments), `vs --repl`, `vs -M -r` | none | the REPL: `src/repl/vs-repl` (needs **Python 3**) | the REPL: `src/repl/host.vs` on `vs-aot --term` | | 1brc: **the REPL leaves `*command-line-args*` unbound** |
| `vs repl` | | `unknown verb 'repl'` rc 2 | the same | 2 | the REPL has no verb of its own |
| `vs -M [-e …] [-i …] [file \| -] [args]` | the clj grammar | runs | runs | the clj table (the program's code, 1 a throw, 2 usage) | |
| `vs -Sdeps`, `-Spath`, `-X`, `-T`, `-m`, `--report`, `-J…` | | **refused by name**, rc 2 ("parity row P8 / P22 / P31 …") | the same | 2 | the deps resolver is missing |
| `vs -Sdescribe` | | describe EDN; **`:config-files` lists `deps.edn` twice** | the same | 0 | `bin_vs_-Sdescribe.txt` |
| `vs -h/--help/-?`, `vs -V/--version` | | `vs 0.0.1` | the same | 0 | |
| any other word | | `vs: unknown verb '<w>' (see \`vs --help\`)` | the same | 2 | |
| `new`, `deps`, `lib`, `publish`, `package`, `install`, `caps`, `fmt`, `doc` | | unknown verb, rc 2 | the same | 2 | the proposed verbs that are missing |

### Project layout and `deps.edn`

- `vs run dep/app.vs`, where `dep/deps.edn` is `{:paths ["src"]}` and the library is `dep/src/my/lib.vs`: see
  `probes-*.txt`, last row. 1brc reported the gap: **`vs run` ignores `deps.edn :paths`**.
- The REPL and nREPL do read `deps.edn :paths`, `:local/root` and fetched git deps (src/repl/CALVA.md).
- So `vs run` and `vs repl` resolve a project differently.

### Exit codes today

| code | meaning | source |
| --- | --- | --- |
| 0 | success | |
| 1 | `vs test`: a file failed, walled, or nothing matched · a compiled program threw (`RUN-TRIP`) · compile: an output could not be written | leg contract |
| 2 | usage · unknown verb or option · no such file | leg contract |
| 3 | the artifact is absent | leg contract |
| 4 | wasmtime is absent | leg contract |
| 65 | the compile finished but wrote no module | leg contract |
| 66 | the linked module does not validate | leg contract |
| 69 | "THE WAIT", a stub for unported verbs: **dead code** (no caller of `wait` remains in `src/vs/main.vs`), but its header still describes it | `src/vs/main.vs:26`, `:224` |
| 75 | the source is malformed, or a name is unresolved (`X …`) | compiler, relayed |
| 77 | a form the emitter cannot lower (`V …`) | compiler, relayed |
| 134 | a trap | runtime, relayed |
| 143 | interrupted | leg contract |
| program's own | `vs run`, `vs eval`, `vs -e` relay the program's exit code | |

The leg's `--help` is the only place the table is written. `vs --help` names only "Any other verb or option exits 2".

### Environment

- `vs.main` reads **86** environment names (`src/vs/main.vs` `env-names`); the leg reads **63** `VS_*` names.
- The leg's ENVIRONMENT section documents 28. `vs --help` names four (`VS_MAX_THREADS` — `VS_WORKERS` until 2026-11-30, now refused —, `VS_COMPILE_VALIDATE`, `VS_REPL`,
  `VS_REPL_ATTACH`).
- Most are internal switches: `VS_F1` … `VS_F6_FWD`, `VS_RUNG`, `VS_TUPLE`, … A switch no compiler source reads any more
  (`VS_F2`, `VS_F4`, `VS_F6_LINES`, `VS_LINEVIEW`, `VS_ROW`) is refused by its name, exit 2, since 2026-12-26.
- No documented user-facing set exists.

## 3. Documentation claims checked against the CLI

| doc | claim | reality |
| --- | --- | --- |
| README.md, Layout | "`bin/vs` the CLI: spawns scripts/vs-wasm-leg" | `bin/vs` runs the hand-off, then the native front, then the leg |
| README.md | "Programs compile to standalone WASI modules … runs under `wasmtime`" | true for `vs compile`. `vs run` runs on the C embedder or natively, not under the `wasmtime` CLI |
| docs/build.md, What you need | "Node 22 or later — `bin/vs` only: it spawns the launcher" | `bin/vs` is bash and spawns no Node (since 2026-11-16, per its own header). Node is used by `vs mesh --host node` and `veil` |
| docs/build.md | not stated | requirements that are missing from its table: Python 3 for the REPL / nREPL and `npm postinstall` (`scripts/vendor.py`); a C compiler for the embedder built on first use; Java 21 for the native build |
| docs/build.md, Using the CLI | "`vs compile` … prints one receipt per stage on stdout … and the link's `L …` row on stderr" | `vs compile hello.vs -o hello.wasm` printed nothing, rc 0 (`probes-leg.txt`) |
| docs/build.md | lists `-e`, `run`, `count`, `compile`, `test` and `edit` | `eval`, `detranspile`, `dwarf`, `src`, `src!`, `inspect`, `build`, `-M` and the REPL are missing; `--workers` is missing |
| `vs --help` (both routes) | "Every verb executes through src/vs/kernel/wasm/valuescript.wasm" | on the native route the verbs run through the native image, not `valuescript.wasm` under wasmtime |
| `vs --help` (leg) | lists `vs mesh` | the native front refuses `mesh` |
| `vs --help` (native) | lists `vs build` | the leg refuses `build` |
| `vs --help` (both) | no `inspect`, no `compile --aot`, no `--print-sources` | the verbs exist (`--print-sources` on the native front only) |
| src/repl/README.md | "until then bare `vs` still execs `vs-repl`" | true on the leg only; on the native front bare `vs` runs `src/repl/host.vs` |
| docs/examples/reagami_counter/README.md | the user types `vs-aot --host --inherit-env --dir /::/ run.wasm <vsroot>` | the example's run needs an internal launcher and its flags; it has no `vs run` spelling |

## 4. The six pre-existing main_test FAILs

`test/vs/main_test.vs` fails 6 of 234 assertions on integration. The receipt is
`lanes/r1-cli/inv/main_test-6fails.txt` (copied from `claude/fix-run-cache-key`).

| # | assertion | CLI surface? | cause | owner |
| --- | --- | --- | --- | --- |
| 1 | `help-and-version`: the help's verb set; the front has `vs build`, the leg's `usage` does not | **yes** | the help text has **two copies**, the leg's heredoc and `vs.main/usage-text`, and they drift | R1 (the fix is one help source; see §5) |
| 2 | `help-and-version`: the `vs edit` block; the front's copy lost the line "edit <file> in Veil, the code editor: …" | **yes** | the same drift | R1 |
| 3 | `git-aliases-defaults-and-java`: `alias-libs` returns 14 libraries where 3 were expected | no: composition | the library chain (`vs.cap`, `vs.host.*`, eve adapters) grew | lib-chain / R3 |
| 4 | the same test: `default-libs` first three libraries vs `()` | no | the same | lib-chain / R3 |
| 5 | the same test: the last default library is `eve_disk.vs` vs `nil` | no | the same | lib-chain / R3 |
| 6 | the same test: the default library count, 21 vs 0 | no | the same | lib-chain / R3 |

R1 does not fix these until the surface is accepted. Rows 1–2 disappear with the surface's single help source.

## 5. The proposed surface: one verb set

**Principles**
- The **user's verbs are about a project**: the directory holding `deps.edn`, found by walking up from the working
  directory.
- The **compiler's own maintenance verbs move under one prefix**, `vs dev …`, so that `vs build` and `vs test` can mean
  the user's build and the user's tests.
- **Help comes from one source.** Every verb's options are `vs.cli` specs, and `vs --help`, `vs <verb> --help` and the
  doc are generated from those specs. `--help` never compiles anything.
- **Exit codes, one table, the same on every route:**

| code | meaning |
| --- | --- |
| 0 | success |
| 1 | the work failed: a test failed, a program threw, the build broke |
| 2 | usage |
| 3 | missing toolchain (artifact, wasmtime, cc) |
| 64–78 (sysexits) | reserved for a named class only |
| 75 / 77 | compile errors, kept as today |
| program's code | for `run` |

- **The surface does not depend on the leg** (coordinator, 11:11 AM ET). `scripts/vs-wasm-leg` is frozen: every new verb and every fix (R2's `deps.edn :paths` included) lives in `.vs`, in `vs.main` and the programs it runs. On a tree without the native front the leg keeps today's verbs only, and a new verb answers `vs <verb>: needs the native front (vs doctor)`, rc 3. G2 (`mesh`) and G1 (help drift) are fixed on the `.vs` side: the leg's help stops being the source the front is tested against.
- **Errors have one shape:** `vs <verb>: <what>` plus one hint line, `(see \`vs <verb> --help\`)`.
- **One spelling per flag across verbs:** `-o/--out`, `-j/--jobs`, `--max-threads` (a cap, not a count; John 11:22), `-v/--verbose`, `-q/--quiet`,
  `--port`, `--no-open`, `--json` (machine output, for `deps`, `caps`, `test`, `-Sdescribe`).

| verb | what it does | today | owner of the work |
| --- | --- | --- | --- |
| `vs new <name> [--template app\|lib]` | create a project: `deps.edn`, `bazel.vs.edn`, `caps.edn`, `src/<name>/core.vs`, `test/<name>/core_test.vs` | missing | R1 (verb); R6 (templates = `docs/examples/`) |
| `vs run [<file.vs> \| -m <ns>] [args…]` | run from source on the project's classpath (`deps.edn :paths` + deps); `-w N` | exists; ignores `deps.edn`; no `-m` | R1 (surface); R2 (classpath, IDE fast loop) |
| `vs eval <file>`, `vs -e '<form>'` | as today | exists | R1 |
| `vs repl [--nrepl [--port N]]` | the REPL, or the nREPL server for editors; `*command-line-args*` bound | bare `vs` / `vs-repl` / `vs-nrepl`; no verb; unbound args | R1 (verb); R2 (IDE) |
| `vs test [pattern…]` | **the project's** tests (`test/` under the project), `-j`, `-v`, `--list` | runs only the compiler's own suite | R1 (verb); R3 (project test discovery) |
| `vs build [--static \| --dynamic] [-o dir]` | build the project: modules to `target/`; `--static` a minimal-deps binary; `--dynamic` a binary with the REPL in it | the name is taken by the compiler's self-build | R4 (static / dynamic); R1 (verb, flags) |
| `vs compile <file.vs>` | one file to one module (kept; the low-level verb) | exists | R1 |
| `vs deps [tree \| path \| fetch]` | resolve, list and fetch `deps.edn` deps (also answers `-Spath` and `-Sdeps`, which are refused today) | missing (refused by name) | R3 |
| `vs publish [--dry-run] [--remote <url>] [--tag vX.Y.Z]` | check, tag and push a library, then print its `deps.edn` git coordinate (G33); git is the package store per R3; build and push a library (content-addressed jar or wasm bundle per BUILD-CUTOVER's packaging ruling) | missing | R3 |
| `vs package [--installer]` | a distributable: the app plus precompiled wasm; the installer natively compiles on the target | missing | R5 |
| `vs install <pkg \| path>` | install a package and native-compile it as the last step | missing | R5 |
| `vs caps [show \| check \| grant <cap>]` | read and check `caps.edn` grants and budgets for the project | missing (only `caps.inferred.edn` in fixtures and Bazel rules) | R1 (verb); owner of caps TBD (R6 shows it) |
| `vs inspect`, `vs edit`, `vs src`, `vs src!` | developer tools, kept | exist | R1 (help only) |
| `vs dwarf`, `vs detranspile` | module tools; move under `vs tool …`, keeping the old spellings with a one-line deprecation note | exist | R1 |
| `vs dev build`, `vs dev test`, `vs dev mint`, … | the compiler's own build and suite (today's `vs build` and `vs test`) | `vs build` and `vs test` | R1 (rename); stream 1 (callers in scripts, CI and docs) |
| `vs mesh` | gone from the front (operator 2026-11-27) and the leg (John 11:20 "fix it"): rc 2 naming `vs run` | done (§9) | R1 (doc) |
| `vs -M`, `vs -Sdescribe` | the clj grammar, kept; the resolver spellings answered by `vs deps` once R3 lands | exist | R1 / R3 |
| `vs --help`, `vs <verb> --help`, `vs --version` | generated from the specs; instant | the help has two copies; `src` and `build` compile before helping | R1 |
| `vs doctor` | check the toolchain (wasmtime, cc, java, the native front built or not, the cache dirs) and print what is missing | missing (`-Sdescribe` is part of it) | R1 |

## 6. Gap table

| # | gap | kind | evidence | owner |
| --- | --- | --- | --- | --- |
| G1 | The help has two copies (the leg's heredoc and `vs.main/usage-text`) and they drift: main_test FAILs 1–2; `mesh` vs `build` | exists, inconsistent | §4, `diff help.txt native_help.txt` | R1 |
| G2 | `vs mesh` is still a verb on the leg. The leg is frozen (11:11 AM ET), so it stays until the leg retires; the native front already refuses it | exists (frozen) | `probes-leg.txt` (rc 0) vs native rc 2 | R1 |
| G3 | `vs build` is the compiler's self-build, and the leg refuses it | renamed → `vs dev build` | `probes-leg.txt`, `native_build_help.txt` | R1 + stream 1 |
| G4 | `vs test` runs only the compiler's suite | renamed → `vs dev test`; new project `vs test` | `bin_vs_test_--help.txt` | R1 + R3 |
| G5 | `vs build --help` and `vs src --help` compile a program before helping (>60 s) | exists, wrong | `native_build_help.txt`, `bin_vs_src_--help.txt` (rc 124) | R1 |
| G6 | `vs run` ignores `deps.edn :paths`; the REPL honors it | exists, inconsistent | 1brc; `probes-*.txt` `dep/app.vs` | R2 |
| G7 | The REPL leaves `*command-line-args*` unbound, and `vs -M -r args` is refused | exists, wrong | 1brc; `src/vs/main.vs` clj-main | R1 / R2 |
| G8 | No `vs repl` verb; nREPL only as `src/repl/vs-nrepl` (Python) | missing | `probes-*.txt` | R1 / R2 |
| G9 | No `vs new` | missing | `probes-*.txt` | R1 / R6 |
| G10 | No `vs deps`; `-Sdeps`, `-Spath` refused | missing | `probes-*.txt` | R3 |
| G11 | No `vs lib publish` | missing | | R3 |
| G12 | No static or dynamic distribution verb | missing | | R4 |
| G13 | No `vs package` or `vs install` | missing | | R5 |
| G14 | No `vs caps`. Caps exist only inside the Bazel rules (Wave 7: a `.vsjar`'s `META-INF/vs/caps.edn` equals the lock's proven `:caps`); there is no project-level `caps.edn` and no CLI reads one | missing | `test/vs/build_jar_test.vs`, `bazel/rules_vs` | R1 (verb) over the rules_vs caps model; R6 shows it |
| G15 | The exit codes are written only in the leg's `--help`; dead code 69 ("THE WAIT") in `vs.main` | exists, undocumented | §2 | R1 |
| G16 | The first run prints gcc warnings on the user's stderr (the embedder is built on first use) | exists, wrong | `probes-leg.txt` row 2 | R1 (quiet build) / R5 (prebuilt) |
| G17 | `vs compile` prints the stage receipts only on a cold compile; a compile served from the cache prints nothing (rc 0), and the docs say every compile prints them | doc or behavior wrong | `walkthrough-today.txt` (cold, then `-o out.wasm` silent), `probes-*.txt` | R1 |
| G18 | `vs run unres.vs` prints a stray `2` line on stderr before the `X 2 …` row | exists, wrong | `probes-leg.txt` | R1 |
| G19 | `-Sdescribe` lists `deps.edn` twice in `:config-files` | exists, wrong | `bin_vs_-Sdescribe.txt` | R1 |
| G20 | `compile --aot`, `--print-sources` and `vs inspect` are in no `vs --help` | undocumented | §2 | R1 |
| G21 | The native front (the fast route) is not installed by any documented step; the only build line is in STATUS docs | missing | §1 | R5 (installers); R1 (`vs doctor` names it) |
| G22 | docs/build.md's requirements are wrong: it says Node is needed for `bin/vs` and omits Python 3, cc and Java | doc wrong — **doc repaired on release/r1-cli** (§8) | §3 | R1 |
| G23 | README Layout says `bin/vs` spawns vs-wasm-leg | doc wrong — **doc repaired on release/r1-cli** (§8) | §3 | R1 |
| G24 | 86 environment names, with no documented user set | undocumented | §2 | R1 |
| G25 | The examples tell the user to type `vs-aot --host …` | missing spelling (`vs run`) | `docs/examples/reagami_counter/README.md` | R6 (with R1's `vs run`) |
| G26 | The `--workers` flag is accepted only before the file and has no short form; `eval --workers` is in the native help only | inconsistent | `src/vs/main.vs` split-file-args | R1 |
| G27 | The REPL on the leg and the nREPL need Python 3 (the rules: no new Python) | exists | `repl_vs-repl_--help.txt` | R2 / R7 |
| G28 | `npm install` does not put `vs` in `node_modules/.bin` (docs/build.md says it does) and dirties `package-lock.json` in a fresh clone | doc wrong — **doc repaired on release/r1-cli** (§8) | `walkthrough-today.txt` | R1 (doc) / R5 (install) |
| G29 | A cold `vs compile` prints about 20 internal diagnostic lines (`LINK-TEMPLATE`, 15 × `MESH-REPOINT`, `MESH tcb_base=…`) besides the documented receipts | exists, noisy | `walkthrough-today.txt` | R1 |
| G30 | Stale numbers: the README says the suite is `files=91` (`vs test --list` lists 812); its Eve pin `e6cddc906` (v0.9.3.2) differs from `vendor/eve/PIN` `37213957073f` | doc wrong — **doc repaired on release/r1-cli** (§8) | `walkthrough-today.txt` | R1 (doc) |
| G31 | A fresh machine waits minutes for the first run: `vs -e` took 157 s (cold, load 30); the native front's `vs --repl` and `vs build --plan` passed 300 s compiling their engine and tool, with only one line saying so | exists, slow | `walkthrough-today.txt`, `probes-native.txt` | R5 (precompiled) / R2 |
| G32 | Building a library takes two commands: `vs compile src/<ns>.vs -o out/vs/<ns>.wasm`, then `vs run $VS/toolchain/vs-lib.vs build` (R3 walkthrough, coordinator 11:11 AM ET). The target is ONE command: **`vs build`** in a library project (its `bazel.vs.edn` `:library` targets) compiles every namespace, proves and enforces the caps budgets, locks and writes the jar | missing (one verb) | `bazel-grok/jolt-clj-body-r3-lib` `docs/release/LIBRARIES.md` | R1 (verb) / R3 (work: `toolchain/vs-lib.vs`) |
| G33 | Publishing takes `vs run $VS/toolchain/vs-lib.vs check` and then a manual `git init / commit / tag / push` and `git rev-parse` for the sha. The target is ONE command: **`vs publish [--remote <url>] [--tag vX.Y.Z]`**, which runs the check, tags, pushes and prints the git coordinate a consumer pastes into `deps.edn` (`vs lib publish` in §5 becomes `vs publish`) | missing (one verb) | the same | R1 (verb) / R3 (work) |
| G34 | A consumer runs `clojure -Spath` and then `VS_CLJ_ROOTS="$(clojure -Spath)" vs run …`: `vs` has no resolver, and `vs run` ignores `deps.edn` (G6, G10). The target is `vs run` resolving `deps.edn` itself, with `vs deps` to fetch | missing | the same | R2 (`:paths`) / R3 (git deps) |
| G35 | The library tool is typed as a program path (`vs run $VS/toolchain/vs-lib.vs new …`); its first run compiles it (378 s in R3's walkthrough) | missing spelling | the same | R1 (`vs new`, `vs build`, `vs publish` dispatch to it) / R5 (precompiled) |

## 7. The walkthrough (gate)

R1's gate is a fresh-machine walkthrough: the documented commands, run on a clean checkout, do what the doc says.

**Today's documented commands.** These are README.md and docs/build.md's "What you need" and "Using the CLI". The
transcript, with every command, its output, exit code and wall time, is `lanes/r1-cli/walkthrough-today.txt`.

- **Setup:** a fresh `git clone` of `release/r1-cli` @ `b88405a96a` into `/tmp/r1-walk/repo` (58 s, 1.5 GB) and an
  empty `HOME`, with no XDG or `VS_*` variables set. The time was 10:43–10:49 AM ET, with load average 26–40 (shared
  box).
- **Route:** the native front is not built in a fresh clone, so every verb ran on the leg.
- **npm link stand-in:** `npm link` would write the shared global npm prefix, so `repo/bin` was put first on `PATH`
  instead.

| step (doc) | result | matches the doc? |
| --- | --- | --- |
| prerequisites: wasmtime 45.0.1, node 22+, python3, wat2wasm | all present on the box (wasmtime 45.0.1, node 24, Python 3.13) | yes (a truly bare machine was not available) |
| `npm install` links `vs` into `node_modules/.bin` | rc 0, postinstall `vendor.py` ran, **no `node_modules/.bin/vs`**, `package-lock.json` modified | **no** (G28) |
| `vs -e '(println (+ 1 2))'  # 3` | `3`, rc 0, 157 s cold | yes (slow: G31) |
| `vs compile hello.vs  # hello.wasm` | `hello.wasm` + `hello.names`, rc 0; stage receipts plus about 20 internal lines | yes (noisy: G29) |
| `vs run hello.vs` | `hello`, rc 0, 54 s; the C embedder built on first use, **gcc warnings on stderr** | yes (noisy: G16) |
| `vs hello.vs` | `hello`, rc 0, 78 ms (run cache) | yes |
| `vs count hello.vs` | `1`, rc 0 | yes |
| `vs compile hello.vs -o out.wasm` | `out.wasm` + `out.names`, rc 0; **no receipts** (served from the compile cache) | partly (G17) |
| `wasmtime run -W threads=y … --dir .::/ hello.wasm` | `hello`, rc 0 | yes |
| `vs eval hello.vs` | `hello` then `nil`, rc 0 | yes |
| `vs test [-v] [pattern…]` | `--list` gives 812 files (README says 91: G30); `vs test -v 'test/vs/cli_test\.vs$'` PASS 131/0, `VS-TEST: files=1 pass=1 fail=0 walled=0` | yes for the pattern; the full suite was not run (812 files at load 26–40) |
| `vs edit notes.txt` | not run: it needs a terminal | not checked |

**Verdict.** Every documented command a user can type ran and did what it says, except two:

- **`npm install`** did not link `vs` into `node_modules/.bin`, as docs/build.md says it does (G28).
- **`vs compile`'s receipts** are printed only on a cold compile (G17).

The output was also noisy (G16, G29) and the first run slow (G31). The walkthrough of the **proposed** surface (§5)
follows its implementation, once Toby's plan accepts it.

## 8. Repaired on this branch: documentation only

The coordinator's 9:19 AM ET order stands: **no implementation until Toby's plan accepts the surface.** These edits
correct documents that are wrong about today's behavior. No code or behavior changed.

| gap | file | the repair |
| --- | --- | --- |
| G23 | README.md, Layout | `bin/vs`: the run cache's hand-off, else the native front when built, else the leg |
| G30 | README.md | the suite row: 812 files (`vs test --list`) plus the banked receipt's real numbers (files=117, 2026-10-04); the Eve pin and the cohost pin taken from `deps.edn` (`37213957073f`, `f0961074bd61`) |
| G22 | docs/build.md, What you need | Node is for `npm install` and Veil, not `bin/vs`; added python3's real uses (REPL / nREPL / postinstall), `cc` (the embedder, the native front, with its build line) and Java 21 (the native front) |
| G28 | docs/build.md | `npm install` does not link `vs`; put `bin/` on `PATH` or `npm link` |
| G17 (doc half) | docs/build.md | the stage receipts print on a compile that runs; a cache hit prints nothing |
| G20 (doc half) | docs/build.md | points to `vs --help`, `scripts/vs-wasm-leg --help` and this file for the verbs the section omits |

These are the only producer fixes R1 has made. Every other gap waits on R0's acceptance of §5. Of the main_test FAILs,
1 and 2 are help drift and are fixed by G1's single help source; 3–6 are composition (lib-chain / R3).

## 9. The fix pass (11:17 AM ET), the mesh verb (John 11:19/11:20) and the worker count (John 11:22)

Producer fixes on `release/r1-cli`, each with its test. Receipts: `lanes/r1-cli/fix-pass-native.txt` (the native front)
and `lanes/r1-cli/walkthrough-fixpass.txt` (a fresh clone, the leg). main_test: **266 passed, 4 failed** (was 228 / 6):
FAILs 1–2 (help drift) are gone; 3–6 are the composition FAILs (lib-chain, R3), unchanged
(`lanes/r1-cli/inv/main_test-after-fixpass.txt`).

| gap | fix (producer) | test |
| --- | --- | --- |
| G1 | `src/vs/main/help.vs` (`vs.main.help`) is the one living source of `vs --help`, `vs test --help`, `vs src --help` and `vs build --help`; vs.main, vs.src-cmd and toolchain/vs-build.vs read it. The frozen leg's heredoc is the other copy | main_test `help-and-version`: the blocks that differ from the leg's are named (`vs run`, `vs eval`, `vs -e`, `vs compile`, `vs -V`; front-only `vs build`, `vs inspect`), every other block byte-equal |
| G2 | `vs mesh` refuses, rc 2: "there is no `vs mesh`: every `vs run` is multi-threaded, a thread a core — run it with `vs run <file.vs>`", on the front (vs.main/plan) and on the leg (`cli_entry`, edited for this change only per John 11:20), and leaves both helps | main_test `the-run-threads` (the front's plan; the leg's `mesh)` line and help, read from the file); receipts on both routes |
| G5 | `vs build --help` and `vs src --help` / `vs src` / `vs src! --help` answer from vs.main.help without compiling (0.4–0.7 s, was over 60 s) on the native front. **Leg: skipped** (frozen; its `vs src --help` still compiles) | main_test `help-without-a-compile` |
| G15 | 69 is reachable (`detranspile --dsl` with wasm2wat on PATH), so it stays documented; THE WAIT's dead stub (`wait-exit`, `waits-on`, `wait`) is removed and the header says what 69 means today; build.vs's stale "not served, exit 69" comment says 70. Every exit code is in docs/build.md "Exit codes", which `vs --help`'s last line names | main_test: the help names `docs/build.md, 'Exit codes'` |
| G16 | **Skipped.** The first run's gcc warnings come from `src/term/hosts/c/build` (bash), run by the frozen leg and the hand-off; no .vs path builds the embedder (`vs.main.run/embed-build!` has no caller) | — |
| G17 | a compile cache entry keeps the compile's receipts (stdout, stderr); a hit prints them (native front). The leg prints none on a hit (frozen) | main_test `the-compile-cache-keeps-receipts`; receipt: the second `vs compile g17.vs` prints `1 1 1 353` and the `V…L` rows |
| G18 | `compile-file :quiet` captured stdout and stderr into one log, so a failed `vs run` printed the forms-read receipt `2` on stderr above its `X 2 …` row; stdout is now kept apart (`:receipts`). `vs compile` still prints `2` on **stdout** — the documented receipt. Leg: unchanged (frozen) | receipt: `vs run unres.vs` → only the `X 2` row |
| G19 | `-Sdescribe` `:config-files` deduplicated (`distinct`) | main_test: `/w` run in `/w` lists `/w/deps.edn` once |
| G20 | `--aot`, `--print-sources` and `vs inspect` are in `vs --help` (no new flags) | main_test `help-and-version` |
| G26 → John 11:22 | `--workers N` and `VS_WORKERS` are gone: refused, rc 2, "is gone: a run takes a thread a core; cap the threads with --max-threads N (or VS_MAX_THREADS=N)". A run takes a thread a core (`getconf _NPROCESSORS_ONLN`); `--max-threads N` before the file, or `VS_MAX_THREADS`, only caps it. bin/vs's hand-off drops its `run --workers` case and leaves capped runs to the front | main_test `the-run-threads` (default plan has no count, `--max-threads` parsed and checked, `--workers`/`--workers=`/`VS_WORKERS` refused); receipts: `cores.vs` prints 8 on 8 cores with no flag, 2 under `--max-threads 2`, 1 under `VS_MAX_THREADS=1` |
| G29 | **Not changed.** Re-measured with a clean env: the `MESH-REPOINT` / `MESH tcb_base` lines came from `VS_LINK_MESH=1` leaked from my shell into the 10:43 walk (a disclosed contamination), not a default. A clean cold compile prints the stage rows `V S E Z I B`, the `L` row and `LINK-TEMPLATE` on stderr. No existing verbose switch exists for `compile` to put them behind, and a new one is a surface change for §5 | — |

### Single-threaded-era artifacts: the sweep

| artifact | where | done |
| --- | --- | --- |
| `vs mesh` verb | front dispatch, leg `cli_entry`, both helps, CLI.md, bench/1brc comments (3), bench/museum comment | refused with a pointer to `vs run`; removed from helps and docs; bench comments now say `vs run …` |
| `--workers N` | front (run, eval), bin/vs hand-off, CLI.md, docs/semantics.md (§ pmap, `available-processors`) | front refuses it; bin/vs case removed; docs/semantics.md still describes the mesh host's `--workers N` (an internal host flag) — left, listed |
| `VS_WORKERS` | front env-names, run.vs `run-workers`, bin/vs hand-off guard | refused on the front; the hand-off skips when it is set so the front refuses it |
| "a worker a core" wording | docs/examples/reagami_counter/README.md | "a thread a core" |
| leg `--workers`, `VS_WORKERS` | scripts/vs-wasm-leg (`split_file_args`, `run_default_mesh`, its help) | **removed** (John 1:15 PM ET, same way as mesh): refused with the front's words; `--max-threads N` / `VS_MAX_THREADS` cap a thread-a-core run; the leg's `vs run` help block is now the front's. Receipt: leg `run cores.vs` 8, `--max-threads 2` 2, `VS_MAX_THREADS=1` 1 |
| plumbing that keeps the name | `vs-embed mesh --cache-entry`/`--run-cache` (C), `--cli mesh` with `VS_MESH_RUN_CACHE_SKIP=1` (mesh.c → leg), `cli_mesh`, `run_default_mesh`, `VS_MESH_*`, `vs.main.run/mesh-run`, `mesh-host-argv`, the kernel's `mesh` port | internal, not user-facing; renaming is risky (C, the cache keys, the kernel) — listed, not renamed |
| `docs/mesh-in-the-link.md` | `--workers 1`, `VS_WORKERS=1` as the single-threaded contract | a design record, left as history |

Leg lines that still answer `mesh`: `cli_entry`'s `mesh)` case (now `[ "${VS_MESH_RUN_CACHE_SKIP:-}" = 1 ] || die … 2`,
then `cli_mesh` for the run cache's miss only), `cli_mesh` itself (~4351), and `run_default_mesh`'s direct call
(`cli_mesh "$1" --workers "$w"`, ~2891).
