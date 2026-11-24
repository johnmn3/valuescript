# Replacing the VS build — the cutover plan (Stage 5)

Lane `spike/chicory-selfhost` (valuescript), written 2026-11-23, 4:08 PM ET. Operator, verbatim: "And, in parallel,
prepare to replace the entire VS build process with your new faster build process, so that we can get that merged to
main and we can get the rest of the agents on their lanes building on this new faster build system."

Every figure below is a receipt (the file it was read from) or labelled COMPUTED with its basis. Paths are
valuescript-relative; `docs/procedure.md` writes the same tools with a `vs/` prefix (the nested layout).

## 1. Status, plainly (updated 2026-11-23, ~5:15 PM ET; the 4:45 PM ET text is in git)

**Built and measured** (STATUS.md, "The builder runs native", "M2 core", "M1"):

- **The module compiler**: Endive's parser + the C emitter (`emit-c/spike/modc/ModC.java`). One `.wasm` → C (one file,
  or `--split K` parts + giant functions in files of their own) → one native object. It compiles **the builder image
  itself** (17 MB, 18,826 functions) with no refusal, and since ABI 3 everything records need: imported globals,
  tables and tags, table.get/set/size/grow/fill, `memory.atomic.wait/notify`, every import and export kind.
  Refused, named: multi-result functions, table.init/copy, SIMD.
- **ABI 3** (`aot/vsmod.h`, `a774a682a9`): modules that link to modules — every function a `vs_ref` carrying its own
  instance, one memory at a base that never moves (guard pages: no bounds checks on loads and stores), per-thread
  exception chain, per-instance tables/tags/state.
- **The native loader** (`aot/vs-load.c`): instantiates per descriptor, binds imports by exact name, kind and
  signature (providers), WASI with real files (`--dir` preopens, path_open, readdir, filestat, pread, …), wait/notify,
  a 1 GiB guest stack, traps and uncaught exceptions as exit 134. It includes as a library (`VSRT_NO_MAIN`).
- **The builder runs native, byte-identical to wasmtime**: `count` 289–318 ms against 739–791 ms; `compile pair` (the
  CLI's own invocation) 12 output files sha256-identical. p.wasm 18.2–18.4 ms against wasmtime's ~35–50.
- **The launcher on emit-c** (`aot/vs-aot`, `aot/vs-aot-build`): no TeaVM; p.wasm cold 31.2 s, warm 46–78 ms.
- **The CLI's engine seam** (`aot/vs-engine`): installed as `wasmtime` first on PATH, every `vs` verb's modules and the
  fast loop's session run their cached native builds; misses and other subcommands go to wasmtime unchanged.

**Not built yet:**

- **The builder's cached native build under the final emitter** — its one build waits on the giant-function policy
  (two functions are the build's wall: `pl:init` 552 s, `invoke/d1` 205 s at -O2; the cause, measured: GCC's
  points-to pass). Then: the CLI and the fast loop A/B'd native against wasmtime (`vs test`, a harvest).
- **M3, the dev protocol natively** (records loaded into the running native image: §3 resolution, §4 rows, §5
  threads) — in progress, background agent, `wip/m3-native-embed`.
- **M6/M6′, the interpreter tier and hot-function promotion** — in progress, background agent, `wip/m6-interp`.
- **C2, the image as a module set**; **M4, a landing on modules**; **M5, static outputs** — after M3.
- **No bash or Python in the pipeline** (operator, 2026-11-23 ~6:00 PM ET, verbatim: "Are those in the plan? I don't
  want any bash or python in our pipeline... I thought you were making the whole pipeline incremental and fast, such
  that vs is a library of itself. Is that not ready? We should probably finish that work before doing a 2.7 hour
  rebuild, if such a rebuild is even necessary at that point."). MEASURED in this tree (shebangs under `scripts/`,
  `toolchain/`, `bin/`): bash 48 files / 11,211 lines, Python 37 files / 14,786 lines — the CLI front
  (`scripts/vs-wasm-leg` 4,724 lines) and the build/landing tools (`records.py` 1,717, `session-start.py` 707,
  `pmint2.py` 622, `mint-records`, `byform-link`/`-land`, …). The plan before this ruling removed only the Python
  build tools (C9, stream 5's) and — this line's own earlier text, CORRECTED — kept the bash CLI front "not rewritten",
  running native through an engine seam. That seam (`aot/vs-engine`) is a measuring tool, not the pipeline; the
  full-suite A/B on it is not run (the ruling's second half). The target is §3 with nothing outside VS but the
  native launcher/loader (C) and the module compiler.

**What already makes the build faster is stream 5's**, measured in `docs/build-as-library.md` on
`claude/zealous-lamport-t99phl` (tip `08de13021c`): the parallel whole-file mint (J3: two changed files in one file's
wall, 404 s against 547 s of serial sessions; J2 cold universe 59,465 files, 0 differ), the split eve mint byte-equal
to serial (60 files 556 → 294 s, 75 files 1,410 → 613 s), and `toolchain/vs-build` (step 6, 114 lines, bash).

**One fact changes the order of this plan.** Records already load as separate modules at run time on wasmtime: the
dev session's loader (`docs/dynamic-link-abi.md` §8, measured 2026-10-30) compiles a record module in **1.0–1.6 ms**
under Cranelift and instantiates it in **59–139 µs**; one edit end to end is **121–175 ms**. So "the image as a set of
cached modules, no relink" (FM2) does not wait on this lane's native engine: it can be built on the loader that
ships today, and the native engine joins later as a second embedder of the same ABI.

## 2. The VS build as it runs today

| leg                         | tool                                                                               | in → out                                                           | price (receipt)                                                                                        |
| --------------------------- | ---------------------------------------------------------------------------------- | ------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------ |
| lane edit (THE FAST LOOP)   | `term/hosts/c/vs-embed --exec-load abi … session exec lazy session.vs`; `vs src!`  | a form → its records in the running dev image                      | `t-edit` 0.556 s; `t-dep` 0.039 s (prices.tsv)                                                         |
| lane harvest                | `python3 toolchain/session-start.py harvest <path>=<logical>`                      | session → records for a file                                       | 22.3 s for `core.vs`, one form (procedure.md §1 step 5)                                                |
| file mint (landing re-mint) | `toolchain/mint-records` (`pmint2.py`, `records.py`)                               | builder + sources → records                                        | `mint-file` 234.5 s; `mint-universe` 469 s (prices.tsv); 1,426 s serial universe (build-as-library §1) |
| dev image                   | `BYFORM_LINK_POLICY=redef toolchain/byform-link`                                   | records → `:redef` image, once per landing                         | `link-redef` 524 s (prices.tsv); 396–628 s (build-as-library §1)                                       |
| eve mint                    | `toolchain/eve-mint` (`eve-mint-par` on stream 5's branch)                         | dev image + 128 eve files → eve records                            | 5,081 s session, 74% of the chain (build-as-library §1)                                                |
| kernel                      | `KERNEL_KEYSTREAM=1 scripts/kernel-rebuild`; `scripts/kernel-module-build runtime` | kernel sources → `kernel.wasm`, `runtime.wasm`                     | `kernel-rebuild` 1,236 s (prices.tsv)                                                                  |
| linkstream                  | `python3 toolchain/records.py linkstream <root> <stream>`                          | records → stream                                                   | `linkstream` 4 s                                                                                       |
| link                        | `toolchain/byform-link <work> <stream>`                                            | stream + kernel → `byform.{wasm,symtab,names,rec}` (17 MB builder) | `link` row 1,500 s (highest receipt); 533 s in the landing sum; 391 s CP17 (build-as-library §1)       |
| land                        | `toolchain/byform-land <work> <source-commit>`                                     | pair → the nine landed files                                       | `land` 435 s; 322 s CP17                                                                               |
| copy + callees              | copy into `src/vs/kernel/wasm/`; `bash scripts/check-unresolved-callees`           | —                                                                  | —                                                                                                      |
| named tests                 | `vs test <the change's own tests>`                                                 | landed pair → VS-TEST lines                                        | ~380 s, 11 tests serial (build-as-library §1)                                                          |

Sums (prices.tsv): `landing-records` **972 s**, `landing-kernel` **2,208 s**, `t-ship` 968 s. The CP17 chain's
critical path was **~6,900 s**, every stage on one core of four (build-as-library §1). The shipped CLI runs every verb
as `wasmtime run … valuescript.wasm <mode> <file>` (`scripts/vs-wasm-leg --help`).

## 3. The target: VS as a library of itself

MODULES-SCOPE §2, §6. The unit is one form's record; a record is one Wasm module; the image is a set of record CIDs.

- **Stays, and is stream 5's:** the mint (forms → records), its key (source span bytes, the dependencies' keys, the
  minter — `records.py check`), the DAG scheduler with early cutoff, the `vs build` driver and its `.vs` port (step 8).
- **Disappears:** the dev image as a link (396–628 s) and, at a landing, `byform-link` + `byform-land` (391 + 322 s on
  CP17): a session and the CLI start from the manifest and load records (the `vs.load.module` ABI, §2–§5), never from
  one relinked 17 MB module. A landing publishes the manifest and the stale records' modules.
- **Changes:** the eve mint loads its macros from the manifest image, not a dev image built for it.
- **Added by this lane:** the module compiler (Endive's parser + a C emitter: one record → one object, cached by the
  record's key + toolchain id + compile recipe); the native loader (the same ABI as `vs-embed`, its rules unchanged:
  "the embedder … simple and non turing complete", 2026-11-09); the build-time link (a static output = the reachable
  records' objects, MODULES-SCOPE M5); the per-module interpreter tier and its JIT that keeps compiled hot functions
  (M6, M6′).
- **The CLI is VS code, loaded early in the chain** (operator, 2026-11-23 ~6:10 PM ET, verbatim: "The cli front should
  be mostly handlable and extendable via stuff like https://github.com/clojure/tools.cli … So we can have that be one
  of the earlier modules in the load chain, after the launcher." then "Well, maybe we should make it vs code, below the
  cohost level"). The chain: the native launcher (C) → the image's kernel and core records → `vs.cli`, option parsing
  with tools.cli's `parse-opts` contract and option-spec format, written in `.vs` (VS sits below cohost, so the CLI
  depends on neither cohost nor a Maven fetch; MEASURED: cohost resolves `org.clojure/tools.cli` as a Maven
  dependency — `dev/cli-demo/deps.edn` 1.2.245 — and this tree holds no copy) → `vs.main`, the `vs` command:
  argv through `vs.cli`, each verb a VS function in a module loaded when asked for (compile, run, test, src, …).
  Retires `scripts/vs-wasm-leg` (4,724 lines of bash) and `bin/vs` (the launcher is the executable).
- **Dependencies loaded when needed** (MODULES-SCOPE §6): the loader always; the module compiler only for a program
  that compiles at run time; the JVM sister (stream 6) only for JVM calls.

## 4. Equivalence gates — all must hold before any lane switches

| gate                                                 | command                                                                                                        | state                                                                                               |
| ---------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------- |
| procedure current                                    | `bash scripts/check-procedure-current` → CURRENT                                                               | exists                                                                                              |
| records one lineage                                  | `python3 toolchain/records.py check records` → `stale 0 · doubled 0`                                           | exists                                                                                              |
| records byte-identical where the old path makes them | the mint's own merge refusal + `toolchain/fixed-point run <root> <builder> <work>` (`equal` = all)             | exists (background check, procedure.md §4)                                                          |
| artifact freshness                                   | `scripts/check-artifact-freshness`                                                                             | exists; must learn to read a manifest image — **new**                                               |
| price rows                                           | `scripts/check-prices` — every new leg gets a `prices.tsv` row with a receipt before procedure.md cites it     | exists                                                                                              |
| unresolved callees                                   | `bash scripts/check-unresolved-callees` (gate 12)                                                              | exists for a pair; for a manifest image the loader's named stubs (ABI §7) must be counted — **new** |
| the arm check                                        | `unresolved arms` inside `byform-link`                                                                         | exists for a pair; manifest form **new**                                                            |
| speed                                                | `toolchain/speed-gate <new-pair-dir> <previous-pair-dir> <work>` → PASS (tolerance per its header)             | exists for pairs; manifest image vs the last shipped pair **new**                                   |
| fresh start                                          | the image's first `_start` from cold, against `t-fresh` 0.823 s                                                | **new** (§7, the load-all cost)                                                                     |
| named tests                                          | `vs test <pattern>` for the tests the procedure's landings name (stream 1's 14 on CP18) on the new path        | the runner exists; running it on a manifest image is **new**                                        |
| native ≡ wasmtime                                    | every module the corpus tests compile: same stdout and exit code under the native loader and wasmtime          | **new** (this lane; the contract module first, M1)                                                  |
| hooks                                                | `scripts/check-wasm-ratchet`, `scripts/check-js`, `scripts/check-import-dag` (via `scripts/install-git-hooks`) | exist                                                                                               |

## 5. Cutover steps, in dependency order

Each step changes no lane's command until its done bar holds. "Lanes" = every lane following procedure.md §1.

| step                                                                                                                                                                                                                                                                                                                                                                                          | owner                         | done bar                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | commands that change                                                                                                       |
| --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| C0 — merge this lane's tools as new files                                                                                                                                                                                                                                                                                                                                                     | this lane → operator          | §6 below                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      | none                                                                                                                       |
| C1 — stream 5 steps 4–7: link/land checks side by side, `toolchain/vs-build`, named tests `--jobs 4`                                                                                                                                                                                                                                                                                          | stream 5                      | `vs-build --land` produces the same nine files as linkstream + link + land on one tree (byte-equal)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           | landing lane: `records.py linkstream` + `byform-link` + `byform-land` → `toolchain/vs-build --land <work> <source-commit>` |
| C2 — the image as a module set, **decided 2026-11-23 ~7:08 PM ET: incremental static** (operator's choice among measured options, verbatim: "Incremental static (Recommended)" — "Keep THE LINK; make the native compile incremental (name-stable symbols, per-namespace bundles cached by content). No VS core change; keeps inlining; dynamic loading stays for edits to a running image.") | this lane                     | a landed builder's native build reuses every unchanged bundle's object: after a records-only landing only the bundles holding changed functions compile (MEASURED, `5ddb471716`, STATUS "C2: the incremental native build": the builder after a records-only landing 81.3 s — 189 of 974 files compiled, 785 from the object cache — against 253.6 s cold; after a kernel landing 25.1 s, 3 files; 98.9 % of bodies unchanged CP12 → CP13 with calls and globals named — the earlier 82.2 % is CORRECTED there); the named build's verbs byte-identical to wasmtime's (**met**: `count`, `compile pair`, 12 files identical; no runtime cost) | none (inside the native build); boot-from-records (the earlier C2 text) is not pursued: STATUS, "C2's direction, measured" |
| C3 — M1, M2: the module compiler and native loader on the contract module, then VS core                                                                                                                                                                                                                                                                                                       | this lane                     | native ≡ wasmtime on the contract module (**M1: done**), then p.wasm (`add3 42` / `kerr 7`); per-module compile time measured (M1: 236 ms emit + 494 ms cc for 324 B) and given a `prices.tsv` row                                                                                                                                                                                                                                                                                                                                                                                                                                            | none                                                                                                                       |
| C4 — M3: records loaded natively (`vs.load.module` in the native loader)                                                                                                                                                                                                                                                                                                                      | this lane                     | the ABI §8 measurements reproduced natively; T-edit within its 1 s bar                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        | lane session: `vs-embed --exec-load abi …` → the native loader, not yet designed; only after C7's speed bar                |
| C5 — M4: a landing on modules                                                                                                                                                                                                                                                                                                                                                                 | stream 5's driver + this lane | a one-form change landed by recompiling its stale records only; wall against `landing-records` 972 s                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          | landing: `vs-build` gains the module compile, not yet designed                                                             |
| C6 — M5: static outputs                                                                                                                                                                                                                                                                                                                                                                       | this lane                     | a program's reachable records linked into one executable; size and speed against p.wasm's native 62,652,288 B                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 | `vs compile <file.vs> -o <out>` gains a native output, not yet designed                                                    |
| C7 — the CLI natively (FM3)                                                                                                                                                                                                                                                                                                                                                                   | operator flip                 | native warm ≥ wasmtime warm on the speed gate; every §4 gate green                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | `vs` verbs stop running `wasmtime run … valuescript.wasm`; not yet designed                                                |
| C8 — M6, M6′: interpreter tier and its JIT                                                                                                                                                                                                                                                                                                                                                    | this lane                     | an edited record runs at once interpreted, swaps to native without a restart; both times measured                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             | none (inside the loader)                                                                                                   |
| C9 — stream 5 step 8: the build in `.vs`                                                                                                                                                                                                                                                                                                                                                      | stream 5                      | each Python tool deleted at byte-identical records                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            | `records.py` / `session-start.py` / `pmint2.py` / `mint-records` → `vs build`; not yet designed                            |

C1 and C3 are independent and run side by side; C2 needs only C1; C4–C6 need C3; C7 needs C3–C5 and the speed bar.

### 5a. `vs.main` — the port map of the bash front (MEASURED: `scripts/vs-wasm-leg`, 4,724 lines, 132 functions)

`vs.main` is a VS program the launcher runs; `vs.cli` (merged, `40f3bb1fd6`) parses its argv. What the bash does,
grouped by what each group needs, in the order it can land:

1. **The front** — `cli_entry`, `cli_file_verb`, `split_file_args`, `unknown_option`, `usage`, `version`, the verb
   table (`-e`, `run`, `eval`, `count`, `compile`, `detranspile`, `dwarf`, `test`, `edit`, `inspect`, `src`, `mesh`, the
   `clj`/`clojure.main` grammar `cli_clj`/`clj_main`). Needs only `vs.cli`. Program arguments after the file pass through
   verbatim, `--` included (the bash strips them: STATUS, vs.cli's gap 5).
2. **Program composition** — `lib_chain`, `lib_path`, `lib_roots`, `requires_of`, `ns_requires*`, `java_libs` /
   `java_*`, `cljs_libs`, `alias_libs`, `default_libs`, `carried_data`, `git_deps` / `git_fetch_root`, `eve_stream_*`,
   `foreign_dirs`, `prelude_of`: reading ns forms and files to decide what a program is composed of. Pure computation
   over files: VS code over `vs.file` and the reader, no host capability beyond reading files (git fetch: a host
   capability — a named import group with a loud `.vs` fallback, vs/CLAUDE.md).
3. **The compile** — `compose_argv`, `compile_here`, `compile_windowed`, `window_cuts`, `link_stream`, `core_variant`,
   `compile_cache_*`, `validate_module`, `attach_names`/`attach_begin`/`attach_end`: today `wasmtime run valuescript.wasm
   compile pair …` subprocesses; in `vs.main` direct calls of the compiler in the same image — **needs `vs.main` inside the
   image that holds the compiler**: the builder (`valuescript.wasm`, built natively and incrementally since C2 — STATUS
   "C2: the incremental native build") with `vs.main`'s records loaded into its session (M3) or carried by it (a
   landing). (This line said "needs C2 (the image holding the compiler, booted from records)" until 2026-11-23 8:04 PM
   ET; C2 was decided incremental static, so the compile never waited on a boot from records.)
4. **The run** — `run_program`, `run_eval_file_bb`, `eval_source`, `trap_frames`, `launch_repl`, `repl_*`: the linked
   program's module run — loaded into the running image (M3) or handed to the launcher (`vs-aot`); a process spawn is a
   host capability (a named import group).
5. **The test runner** — `test_mode`, `test_one`, `test_leg`, `test_rebank`, `test_kernel_modules`: discovery, compile,
   run, verdicts, the receipt — VS code over groups 2–4.
6. **The UI hosts** — `edit` / `inspect` / `mesh` launch Python (`term/hosts/wasmtime/vs-term`,
   `term/hosts/browser/serve.py`, `vs-mesh`) and Node (`wasm-threads/mesh.mjs`): under the ruling those hosts are ported
   too — C (the native launcher's host) — a separate retirement, after 1–5.

## 6. Merge to main

**What the branch carries** (`git diff --stat origin/main...HEAD` at `922196ea43`): 62 files, 17,923 insertions, 0
deletions — `spike/chicory-selfhost/` 56 files, `docs/chicory-selfhost/` 6 files, nothing else; 32 commits on main's
tip `6b3cda03e7` (main is an ancestor). No path overlaps the lanes' branches (`claude/zealous-lamport-t99phl`,
`claude/gracious-babbage-0odvl3`: 0 shared paths); the lanes' base is `claude/pensive-einstein-3n121g` (`db433ce18d`),
which main trails (stream 1 owns that merge).

**What must be true before the operator lands it:**

- procedure.md §2: the composed tree swept, `git grep -l -E '<{6}|>{6}' <commit>` clean beyond the prose baseline.
- The hooks' fast gates on it: `scripts/check-wasm-ratchet`, `scripts/check-js` (the spike holds no `.js`/`.mjs`:
  checked), `scripts/check-import-dag`. This clone has no hooks installed: run them before the merge.
- The spike's tools sit beside the old ones and change no lane's build. Nothing in procedure.md points at them until a
  cutover step (§5) flips it with its gates green; `check-procedure-current` stays CURRENT because the branch touches
  none of the files it tracks.
- Its toolchain is outside valuescript: the TeaVM sister (atom.broker `8023e82ae`, `multi-bodied/teavm`) with this
  lane's patches applied (`apply-sister-patches.sh`), Java 21, Maven, gcc. A lane needs it only from C3 on.

**What the operator decides** (MODULES-SCOPE §4), with the rulings already given:

- FM1, the module compiler — ruled: "I said we're building through wasm through chicory/endive in VS." M1 uses
  Endive's parser with a new C emitter.
- FM2, the image as a module set — ruled: "yes, we want this to replace the process by which VS builds itself … Each
  part is a fast compiling module and any part can be immediately updated, re-linked and cached at runtime or compile
  time, all incrementally."
- FM3, the CLI natively — ruled in direction: "Can't our endive act as the wasmtime? With a small c loader?" and "Yes.
  Impl that. That's the shape we want for our aot." The flip itself (C7) waits on the speed bar, unmet today (~3×).
- FM4, the bounds rule — not ruled in words; the lane's stated default (guard pages on 64-bit hosts, explicit checks
  elsewhere) stands, and "Proceed with those impls" followed it.
- Merging to main and fast-forwarding it are the operator's (stream 1: "needs the operator's approval of the push").

## 7. Risks and open items

| risk                                                                                                                                                                                                                                                                | how it is measured                                                                                                                                                   |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| The native path stays slower than wasmtime (today ~3× warm), so C7 never meets its bar                                                                                                                                                                              | `speed-gate` and the warm ledger each cutover step; STATUS.md's profile (guest code dominates; wasmtime's own instruction count unknown — it exits 1 under valgrind) |
| Per-record native compile is too slow for T-edit (cc latency unmeasured)                                                                                                                                                                                            | M1's first receipt: emit + `cc` wall for one record, median and p90 over the records tree (median record 687 B, p90 2,756 B)                                         |
| A manifest image starts slower than one precompiled module: COMPUTED 15,164 definitions (CP18, an upper bound on fn records) × 1.06–1.74 ms (compile + instantiate, ABI §8) ≈ 16–26 s uncached, ≈ 0.9–2.1 s with compiled modules cached, against `t-fresh` 0.823 s | the fresh-start gate (§4), measured on the manifest image, cached and uncached                                                                                       |
| Var-routed calls (`:redef`-style loading) are slower than the shipped `:direct` pair's direct calls                                                                                                                                                                 | `speed-gate` manifest image vs the last shipped pair; not measured here                                                                                              |
| The row space: 65,536 rows (ABI §4.1) for every loaded fn record                                                                                                                                                                                                    | `records.py stats` count of fn records against it at C2                                                                                                              |
| Exceptions (exnref) and threads across natively loaded modules                                                                                                                                                                                                      | M2/M3 done bars; the ABI §5 thread tests natively                                                                                                                    |
| The kernel's K1 mode (procedure.md §3: a shipped kernel is always K1) survives the module set                                                                                                                                                                       | the census (`ks_lowered` export) on whatever kernel module the manifest names                                                                                        |
| The toolchain lives outside valuescript (sister, Maven)                                                                                                                                                                                                             | a fresh-box tier-3 build from pinned inputs, timed, before C3 is offered to lanes                                                                                    |
| Two plans for one goal drift (this lane's stages vs stream 5's steps)                                                                                                                                                                                               | this file's §5 is the joint order; each step's done bar is checked by the step's owner and recorded in STATUS.md and build-as-library.md together                    |
