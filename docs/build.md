# Building ValueScript

ValueScript ships as one committed WebAssembly module, `src/vs/kernel/wasm/valuescript.wasm` (the **builder**), and the
**core** it derives, `src/vs/kernel/wasm/valuescript-core.wasm`. The builder compiles programs; the core is the template
a compiled program is linked over. Both are produced **by form**: the corpus's definitions are compiled one form at a
time into per-def records checked in at `records/`, and the pair is linked from that records tree (the by-form build,
below), which reproduces the committed bytes exactly.

Commands are run from the repository root, and paths in the prose are relative to it (a command recorded before
2026-11-17 ran in atom.broker, where this tree was `vs/`, and keeps that spelling).

## The records release

The records tree also ships as a release: a frozen base jar (`0.9.4` first) plus delta jars, pinned by sha256 in
`release/RELEASE.edn`. The blobs live on `r8-artifacts/records-image` behind `src/vs/main/relstore.vs`.

| verb | what it does |
|---|---|
| `bin/vs hydrate` | fetches, re-verifies (shas, chain, caps) and lays out the pinned release; the first step on a fresh clone (VS_RELEASE_PULL=0: the local store only) |
| `bin/vs upgrade` | the engine pack, then the records release, for a tree with an older release installed; explicit only |
| `bin/vs release cut <library>` | ships a records change as a delta, behind the caps gate |
| `bin/vs release refreeze` | folds the chain into base `a.b.(c+1)` |

The tool is `toolchain/release.vs` (library `src/vs/toolchain/release.vs`). It is compiled once per its sources'
digest into `~/.cache/vs/release/tool/` and run on `vs-aot --host`. Its end-to-end check is
`test/release/e2e.sh <release.wasm>`. See `docs/release/RELEASE-MODEL.md` and `docs/procedure.md` §1a.

## What you need

| tool            | version                                                                | used for                                                                               |
| --------------- | ---------------------------------------------------------------------- | -------------------------------------------------------------------------------------- |
| `wasmtime`      | 45.0.1                                                                 | running everything: the CLI, compiled programs, the build                              |
| Node            | 22 or later                                                            | `npm install` and Veil's browser host; `bin/vs` starts no Node |
| bash, coreutils | —                                                                      | the launcher, the build and the gates                                                  |
| wabt            | 1.0.39 (`npm install wabt@1.0.39`, its `bin/` on `PATH` as `wat2wasm`) | the template cut assembles the kernel's WAT                                            |
| python3         | 3.x                                                                    | the REPL and nREPL hosts (`src/repl/vs-repl`, `src/repl/vs-nrepl`: bare `vs` on the leg), the static gates and `scripts/the-link/` |
| a C compiler    | `cc` (gcc or clang)                                                    | the C embedder `src/term/hosts/c/vs-embed`, built on the first `vs run`; the native front (`cc -o src/engine/aot/out/build src/engine/aot/build.c && src/engine/aot/out/build`) |
| Java            | not needed (21 for the fallback)                                       | nothing above; booting VS on a JVM is a choice: `src/hosts/jvm`, `src/engine/build-runner.sh` |

`npm install` installs the dependencies; it does not put `vs` on `PATH` or in `node_modules/.bin` (measured 2026-11-30, `valuescript@ebbdac9e7:lanes/r1-cli/walkthrough-today.txt`). Put `bin/` on `PATH`, or `npm link` (which writes the global npm prefix).

## Using the CLI

Every verb runs through the builder. Nothing else executes ValueScript.

```
vs -e '(println (+ 1 2))'            # evaluate a form (prints 3)
vs run hello.vs                      # run a program (also: vs hello.vs)
vs count hello.vs                    # count its top-level forms
vs compile hello.vs [-o hello.wasm]  # compile and link a program into a standalone module
vs test [-v] [pattern…]              # the .vs suite (docs/testing.md)
vs edit [--browser] notes.txt        # edit a file in Veil, the code editor, on this terminal or in a browser (src/edit/README.md)
```

The full verb list is `vs --help`; `eval`, `detranspile`, `dwarf`, `src`, `src!`, `inspect`, `build`, `-M` and the REPL
(bare `vs`) are there, and every exit code is in [Exit codes](#exit-codes) below. `docs/release/CLI.md` is the inventory of what
each verb does on each route and the proposed release surface.

`vs run` compiles and links the program exactly as `vs compile` does, in a scratch directory of its own, and runs the
linked module with the working directory preopened at `/`: the output and the exit code are the program's, and a
compile that links nothing reports as `vs compile` does. Every run is multi-threaded over one shared memory, a thread a core:
there is no thread count to give; `--max-threads N` (before the file) or `VS_MAX_THREADS=N` only caps it (`vs eval` takes
`--max-threads` on the native front only). `vs eval` and `vs -e` do the same with the program's last
top-level form wrapped to print its value as the builder's boot interpreter printed it (`scripts/eval-render.vs`:
strings raw, floats to six decimals, `{:a 1 :b 2}`); `-e` drops a final `nil`.

`--long-overflow wrap|throw` — on `run`, `eval`, `compile`, `test` and `bench` before the file, on `-e` after the form
— chooses what `+ - * inc dec` do past the long range in the program compiled: `wrap`, the default, or `throw`
([semantics.md](semantics.md), Numbers). It is a compile option, never an environment variable, and part of every key
compiled code is kept under; any other word exits 2.

`vs compile` writes `<stem>.wasm` beside the source, or the `-o <out>.wasm` path, and its function names beside it
(`<stem>.names` / `<out>.names`; `--debug` attaches them as a `name` section). It writes no other file: the compile
runs on a scratch copy. Every module it writes is VALIDATED before the compile reports success (the ruling of
2026-10-14: validation on by default; the cost is attributed in `valuescript@ebbdac9e7:bench/HIGH_WATER.json`): wasmtime's own validation
of the linked module, the cheapest codegen (`scripts/vs-wasm-leg` `validate_module`). A module the engine refuses is a
compile error, rc 66, stderr `vs: compile: the linked module does not validate: function[<n>] <name>: <reason>`, the
module left in place; `VS_COMPILE_VALIDATE=0` turns the check off, `--validate` is accepted and is the default.
The output is an ordinary WASI module:

```
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ hello.wasm
```

`vs run` and `vs test` run it as native code or on the engine's interpreter. The translator behind both is part of the engine, needs no
Java, and takes a module of any size that fits, with what its largest function needs, in the 4 GB a wasm memory has. A larger one ends with
`this program is too large for VS`, its size and the limit. A function that uses a second memory, which no `.vs` program has unless it writes
its own wasm, runs as native code only: the interpreter refuses it by name rather than read the wrong memory.

A compile prints one receipt per stage on stdout (forms read, analyzed, lowered to IR, bytes emitted) and the link's
`L <bytes> <functions> <legs> <leaves>` row on stderr. A compile served from the compile cache prints the receipts of the compile that made
the entry (the native front; the leg prints none on a hit). A form the emitter cannot lower stops the compile at that form
(`V <form> 0 <pages> <name>`, exit 77, followed by `G <form> <kind> <def>`: the form's IR node kind and the first def under it, so a gap names its form); a malformed source stops at its read, `X 1 0 <pages> <message> (line L, col C)`,
and an unresolved name in analysis or IR is named as `X <stage> …` — both exit 75. A symbol that no def of the file
binds (a later def may: the compiler takes a file whole) is refused once the file is analyzed, as Clojure refuses it:
`X 2 0 <pages> Unable to resolve symbol: <name> in this context`; a name in a `vs.` namespace is left to the link, which names a
call of one no def of the program and no member of the template serves — `unresolved callee <ns>/<name>, called in <caller>` on
stderr, a row per site, a warning (`vs run` / `vs eval` / `vs test`, which keep their compile output, print one count line `unresolved callees: <n> …` on stderr; `VS_UNRESOLVED=strict`, on every compile path including the in-process one under `VS_LINK_CORE=0`: each row `X 5 0 0 <ns>/<name>: cannot link: unresolved callee, called
in <caller>`, no module, exit 75; `js/<name>` and `vs.interop/<name>` are absent by design and never named; a pair link (the
windowed program compile) is not checked: `scripts/check-unresolved-callees` measures the shipped builder against
`.unresolved-callees`), and an emitter intrinsic (a callee tail the emitter lowers in place — the slab-frame family and the like,
`vs.jit-wasm/w5-intrinsic-callee?`) is bound in any namespace as a call head; used as a value it is refused, `Unable to
resolve symbol: <name> (a compiler intrinsic: it can only be called, not used as a value — wrap it: #(<name> %)) in
this context`. A compiled program that throws past its top level prints `RUN-TRIP form <k> …` and exits 1.
Every exit code is in [Exit codes](#exit-codes).

A compiled program links over the core and carries only what it reaches of it. A program that names one of the
compiler's own namespaces links over the builder instead (`LINK-TEMPLATE valuescript.wasm …` on stderr).

**Large sources.** One compile process holds every form's analysis in a slab capped at 32,768 pages (2 GiB; offsets
are signed i32). A source larger than `VS_COMPILE_WINDOW_BYTES` (default 320 KiB) compiles in windows of about
`VS_COMPILE_WINDOW_SLICE` bytes (128 KiB), one process each, `VS_COMPILE_JOBS` at a time, joined by one link; the
result is the same module the single process would write.

## Exit codes

Every exit code `vs` answers, on every route (the native front, and `scripts/vs-wasm-leg`, which a checkout without the
native front runs). `vs --help` points here.

| Code | Meaning |
|---|---|
| 0.. | the program's own exit code, relayed verbatim (`run`, `eval`, `-e`, `<file.vs>`); `count` / `compile`: the compile's |
| 1 | `vs test`: a file failed or walled, or no file matched · `compile`: an output or scratch file could not be written or moved · a program that throws past its top level (`RUN-TRIP form <k> …`) · a run host failure |
| 2 | usage: an unknown verb or option, a missing or malformed argument, no such file; also `vs mesh` (there is none: `vs run`), and `--workers` / `VS_WORKERS` (gone: `--max-threads N` / `VS_MAX_THREADS`) |
| 3 | the artifact (`src/vs/kernel/wasm/valuescript.wasm`) is absent · `--compile-core` with no core to link over |
| 4 | wasmtime is absent where a verb needs it (`detranspile --dsl`, the leg's runs) |
| 65 | the compile completed (rc 0) but wrote no `<stem>.wasm` |
| 66 | the linked module does not validate (`VS_COMPILE_VALIDATE=0` turns the check off); the failing function is named, the module left in place |
| 67 | `compile --aot`: the native engine could not build the module's object (the engine's last words on stderr) — native front |
| 69 | `detranspile --dsl` where wasm2wat is on PATH: that reading is not ported to the native front (named on stderr) |
| 70 | `compile` / `run` of a program that reaches eve when eve's records make no stream here (named, with the mint's log) — native front |
| 75 | a malformed source (`X 1 …`) or an unresolved name in analysis or IR (`X <stage> …`); with `VS_UNRESOLVED=strict`, an unresolved callee at the link |
| 77 | a form the emitter cannot lower (`V <form> 0 …`, then `G <form> <kind> <def>`) |
| 134 | the program trapped |
| 143 | interrupted (TERM / INT); the compile's or run's scratch directories are removed |

## Rebuilding the artifact: the by-form build

The artifact is produced **by form**. The compiler's resident session compiles a source file's forms one by one;
each definition's compiled output is a **record**, and the records are checked into the tree at `records/` — they
are the compiled state of the corpus, the way object files would be if object files merged cleanly. The shipped
pair is then linked **from the records tree alone**. There is no generation ceremony: no gen-0/1/2/3, no windowed
compile of the corpus, no fixed-point comparison between generations. (The chain that used to produce the pair
this way is retired as a producing path — `toolchain/chain` is a closed stub that refuses to run; the template is
built by `toolchain/byform-link` itself from records every link (U4.4 (i): no cut step), the link's steps live in `toolchain/byform-link` and `toolchain/byform-land`. `vs/toolchain/mint-records` mints the
records of the files a change touches, serially with the tree's lineage builder (`docs/procedure.md` §1 step 3);
there are no universe mints.)

**The records.** `records/<ns>/<def>/`, one directory per definition, percent-escaped names, no file shared by
two definitions, no index file anywhere — the index is derived by walking the tree:

| file                     | what                                                                                                                                                                                                                                                                                                   |
| ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `record`                 | text: the definition's identity, source, span digest, its modules (role, digest, bytes, kind, closure row) and each module's leaves in order, its link class                                                                                                                                           |
| `deps`                   | text: every var its IR reads, one a line, sorted                                                                                                                                                                                                                                                       |
| `built/<dep>@<digest12>` | empty stamp files, one per dependency that has a record here: the digest of that dependency's `record` this record was compiled against — a name, not content, so concurrent updates merge as add/delete pairs                                                                                         |
| `<role>.wasm`            | the definition's modules in canonical form (every leaf address an imported global named by the leaf's name bytes), so the bytes are the same whichever session compiled the def and wherever it sits in its file. **No `.cwasm` is ever written to the tree** — a `.cwasm` is a per-host install cache |
| `pos`                    | text: the module's `vs.pos` marks, relative to the form's first line (debug only)                                                                                                                                                                                                                      |

`toolchain/records.py` is the bridge between the tree and the link: `write` (a session's records into the
layout; a def the session no longer produces from a given source is removed), `stamps` (the final pass), `check`
(stamps vs the current records: stale / doubled), `stream` / `linkstream` (a link stream from the tree — for the
builder link: one run per corpus file in corpus order, the file's definitions in source order, every record
carried; the link's own drophc pass zeroes the drop-hc records there), `bundle` (an install's input), `closure`
(what a program's records reach), `seal` / `verify` (an artifact bound to its records), `stats`.

**The build.** From the records tree, the builder link (`toolchain/byform-link`) runs the link's own passes,
unchanged: `records.py linkstream` → merge2 → drophc → dropdel → pairlink over the **template cut** → seal →
dropdel --verify, then the
smoke. The template is built by `toolchain/byform-link` every link (U4.4 (i)), which runs `toolchain/bake-cut` with `KERNEL_KEYSTREAM=1`
(the K1 build) by default — that flag is the cut leg's: it keys the port modules `bake-cut` emits, and does
not set the mode of `kernel.wasm`, which the cut consumes as a committed input in whatever mode
`scripts/kernel-rebuild`'s own flag built it (the kernel leg; a shipped kernel is K1, read off the binary's
`ks_lowered` export — `docs/procedure.md`, "The kernel's build mode"). `byform-link` places `template.*` in `<work>`, seals its sidecar and records its sha in `template.built`; it is rebuilt every
link and never reused (below). `bake-cut` itself: the kernel's WAT (assembled by wabt) plus the frozen pair
`vs1_node.wasm` — the members the cut takes its kept bodies from — sealed as one module; template members the
stream covers are dropped at link time, the rest kept as real bodies. The land step derives the core from the
builder (the core enactment, below), writes the nine landed files into `src/vs/kernel/wasm/`, and stamps the
manifest `method=by-form`.

The corpus — the compiler and `vs.core`, the thirteen files the artifact is compiled from — is `reader.vs`, `ir.vs`,
`analyzer_scope.vs`, `macros.vs`, `analyzer.vs`, `core.vs`, `src/vs/jit/wasm_numtype.vs`, `src/vs/jit/wasm_builder.vs`,
`jit_wasm.vs`, `src/vs/jit/runtime_abi.vs`, `compiler_utils.vs`, `src/vs/wasm/backend.vs` and `src/vs/wasm/encode.vs` under `src/vs/`
(the last three since the UNI frame frames through the IR → DSL backend; a landing before it was compiled from the
first ten). The manifest records the commit they were compiled from, and the manifest writer refuses to land a
working tree whose corpus differs from that commit.

**Working incrementally.** A source edit does not need a build: recompile the affected forms in a session, write
their records, and the tree is current — `records.py check` reads the stamps against the records and names any
that are stale or doubled. A token-swap edit moves exactly one record. Programs and tests run against the shipped
builder throughout; the pair itself moves only at a landing (below).

**The UNI frame and the backend.** `vs.jit.runtime-abi/wuni-module-for`, the frame boot.wat tries first for every root,
frames through `vs.wasm.backend/uni-module` (the frame's module as a `(wasm/module …)` form) and writes the form with
`vs.wasm.encode/write-uni-module!`; the byte emitter it replaces is `wuni-module-for-bytes`. `VS_UNI_FRAME=bytes` in a
compile's environment (`scripts/vs-wasm-leg` forwards it to wasmtime with `--env`) frames every root through the byte
emitter instead — the A/B. Session compiles frame through the backend; `VS_UNI_FRAME=bytes` remains the A/B against
the byte emitter over the same forms. The backend and the
encoder run inside the builder as compiler members, in the dialect `docs/compiler-members.md` measures.

**The core and its modules (the core enactment, 2026-10-19).** The core is the measured self-hosting core, not the
builder's whole runtime: `toolchain/core-set.tsv` names what it keeps (the layering analysis's core set, this tree's
re-measure, the program runtime), and `toolchain/core-modules.vs` writes `valuescript-core.modules` from the builder —
the builder functions the core leaves out, by module (`lib`: the library rows the roster does not keep; `rx`: the regex
engine, whose boundary `program_runtime.vs` names `rx:`), and the names a program must leave in its record stream to
need each. `vs compile` links a program that needs none over the core; one that needs some over the core verb's output
with only the OTHER modules dropped, derived once per builder into the cache (`scripts/vs-wasm-leg`, THE CORE'S
MODULES). An edit to `core-set.tsv` changes the landed core, so it is planned as a landing, like a corpus edit.
clojure.string's literal operations stay the core's: `replace`, `replace-first` and `split` reach the engine only through
their regex arms, so naming them needs `rx` only beside a run-time reader (a pattern read from text); a regex literal,
`re-pattern` and the `re-*` functions need it outright (`core-modules.vs`, THE STRING ROWS).

**On-disk atoms, a default module (ruling D1, 2026-10-19).** Neither `vs.eve-disk` nor the `vs.mmap` it stands on is in
the core (their primitives, the `mmap/*` rows, are: D4). A program that names either by its qualified name
(`vs.eve-disk/named-atom`) needs no `require`: the launcher composes the module in front of it as a require would
(`scripts/vs-wasm-leg`, THE DEFAULT MODULES), and a program that names neither composes nothing.

**The vendored eve: edits, contributions, and the version bump.** eve is VS's internal system, carried as source
under `vendor/eve/` (its `src/`, `hosts.edn`, LICENSE, NOTICE and the adapter roots its `:vs` row names). It is declared
in `deps.edn` under `:cohost/vendor`, never `:deps`, and `vendor/eve/PIN` records the eve commit it was last synced to,
file by file (git blob ids). An `eve.*` namespace resolves only for a requirer inside VS's own trees
(`scripts/vs-wasm-leg`, THE INTERNAL EVE: on the source path, `lib_path`; on the artifact's, `missing_ns`). The tool is
cohost's `tools/vendor.py` at `deps.edn` `:cohost/vendor-tool`; `python3 scripts/vendor.py <cmd>` fetches it with
plain git and runs it (cohost.cljc `VENDORING.md`). `npm install` does not run it: the vendored sources are in the tree.

- **Fix eve:** edit the files under `vendor/eve/` directly. A fix that must hold only on VS goes in a reader
  conditional, `#?(:vs …)` (the VS reader reads `.cljc` with `:vs`; other hosts skip it). `python3 scripts/vendor.py
  status` / `diff` show the edits against the pin.
- **Send it upstream:** `python3 scripts/vendor.py contribute eve/eve --branch <name>` pushes the edits as one commit
  on top of the pinned eve commit (`--patch <file>` writes it instead).
- **Bump eve:** set `:git/sha` (and `:version`), then `python3 scripts/vendor.py sync`. Each file is merged three ways.
  Files VS never touched take eve's new version, and edits eve already took disappear. A real clash is left with
  conflict markers and named (exit 4). `python3 scripts/vendor.py check` must read OK. `VS_EVE_ROOT=<eve checkout>`
  runs a program against an unvendored eve first, for eve work.
- **Any change under `vendor/eve/`** (edit or bump) re-mints eve's records in the same commit
  (`vs build eve-mint <tree> toolchain/eve-closure.txt records <work>`, on the dev image). THE SERVED STREAM (below) is built from them and refuses a
  stale one. Run the eve probes the change names (`bin/vs run valuescript@ebbdac9e7:specs/eve-surface/probes/{mxp,at}.vs`,
  `valuescript@ebbdac9e7:specs/macro/probes/flat1.vs`).

**eve vendored as records: THE SERVED STREAM (valuescript@ebbdac9e7:specs/eve-surface/EVE-IN-LANDING-PLAN.md E3/E4; `scripts/vs-wasm-leg`,
THE SERVED STREAM).** eve's closure — `toolchain/eve-closure.txt`, 155 sources: eve's sources and adapters, the public
facades with macros over them, `vs.interop`, the class files their Java spellings load — is vendored in `records/` beside the compiler's thirteen,
minted once by `vs build eve-mint` (one source form a request through THE SESSION over the macro image, so each
file's macros are live for the next; a top-level statement is a record named `<ns>/__form<j>`, a later one of the same form `<ns>/__form<j>.<k>`) and held by the
provenance rule like every record (`records.py check`). A source on the list that no record names is a stale line of that
check under its own name: the list and the mint of its sources land together, for a tree with the one and not the other
builds no stream, and every program over it stops. It is PROGRAM code, not the builder's: a namespace the builder
carries runs as a compiler member on the builder's own core, so the builder link skips eve's sources (`records.py
linkstream`). A program takes it as a **record stream**: `toolchain/served-stream records` (`records.py evestream`)
writes eve's records as one run — closure order, each source's records in form order — in seconds, compiling nothing,
with a manifest under `${XDG_CACHE_HOME:-~/.cache}/vs-hosts/eve-stream/<key>/` (`files.sha256`, `namespaces`,
`macros`, `forms`). The key is the records tree's git id, the closure list and `vendor/eve/PIN`; `files.sha256` catches
an edit of any source, and a record whose span matches no form of its current source refuses the stream (re-mint).

A program of VS's own trees whose require chain reaches a served `eve.*` namespace then composes none of the stream's
sources, takes the compile it would take without eve, and links the stream as run 0 with its own runs numbered after it
— the stream is closed under requires, so nothing in it needs a source that stays. A program that defines a macro of
its own, or calls a served macro, is not served (an expansion needs the macro's fn in the running compiler): it
composes eve's sources and compiles through THE SESSION as before. `VS_EVE_STREAM=0` is the wasmtime leg's A/B switch;
the native command refuses it (exit 2), since it would change nothing there;
`scripts/vs-wasm-leg --eve-stream [<file>]` prints the stream's state and whether a file's compile is served. The
stream is this box's, built from the records by the first compile that needs it; it is not one of the nine landed
files.

**Landing a new artifact.** A corpus edit is planned as a landing: the by-form build run once over the merged tree.
The steps, their prices and the landing's validation — the build's own checks plus the tests the change names, nothing
appended — are `docs/procedure.md` §3; this section only says what the tools do. There is no cut step (U4.4 (i)):
`records.py linkstream` lays
out the link stream; `toolchain/byform-link <work> <stream>` builds its template from records, then runs the link's passes over it
(dropdel → pairlink over that template → seal → dropdel --verify); `toolchain/byform-land` derives the core from
the builder as the core enactment describes (below) and writes the pair, its symtabs, names and manifests with
`method=by-form` in the manifest — a by-form build does not claim the retired chain's generation freshness. The same
commit settles `.unresolved-callees` against the committed builder (`bash scripts/check-unresolved-callees`).

**Independent checks of a landing** (reads of an existing landing, not landing steps): `docs/procedure.md` §4.
The Python twins of the manifest, seal and digest tools (`write-manifest.py`, `symtab.py`, `member-src.py`,
`kept.py`) were retired once each `.vs` port was byte-identical to it — the last run on the Phases 1–4 landing
(`613a3c58`): both manifests and both seals identical.

## The frozen pair (a committed input, not a ceremony)

`src/vs/kernel/wasm/vs1_node.wasm`, `vs1_node.manifest.json` and `vs1_node.records` are the frozen pair: the
template cut takes the member bodies it keeps from the module, and the link starts from them. They are committed
inputs to every build — leave their bytes alone outside a landing. A landing that must move them (a corpus change
the cut's kept members no longer serve) re-derives them as part of that landing's by-form build and commits the
result with it; there is no standalone freeze/mint step in the current procedure.

The pre-flip ceremony that produced the pair — `toolchain/mint` run over a chain generation's record stream, and
`vs1-freeze` before it — is retired. The tools remain in `toolchain/` so a pre-flip landing can be re-proved from
its own commit; their measured history (the mint of 2026-10-19 from landing A's builder, the freeze at
`5405283e`) is in this file's git history and in the landing reports, and is not procedure.

## Measuring the emit stage

```
scripts/corpus-emit [--out <dir>] [--window N] [--posture plain] [-j N] [file …]
```

One wasmtime process per corpus file runs the builder's `compile pair <file>` — the pair-compile posture —
over the whole file: read, analyze, IR, and the emit of every top-level form. Each file's row is `WHOLE` (every form
emitted), `GAPS` (the walk completed; each gapped form is named, with the name its trip carried), `WALL` (the process
died at the slab's end; the form it died in is named, with the pages the form before it left), `DIED`, `X` (a trip
thrown in analyze or IR) or `TIME`, and the run ends with one line,
`CORPUS-EMIT: posture=pair artifact=… corpus-emit=<n>/10 forms=<emitted>/<read> …`; only `WHOLE` counts. `--out` keeps
each process's output and a table per file of every form's module bytes, the pages after it and its page delta.
`--window N` reads the windowed emit instead (forms `[S, S+N)` a process; the row says `windows=<k>xN`). `--posture
plain` runs the bare `compile <file>` verb, which no product path uses and whose loop modules are not the linked ones
(the script's header says why). `VALUESCRIPT_PATH` measures another builder — a builder landed from another commit, say.

On the committed landing every corpus file emits whole in one process (re-measured on builder `945fae70a`, 17 s): `corpus-emit=10/10`, 2,899 of 2,899 forms,
the largest file `jit_wasm.vs` peaking at 8,401 of the slab's 32,768 pages; all ten files in about 30 s on 4 cores.

## Sizes

Measured on the committed landing (source `8d158a2e`,: main's corpus at `8f4ab6c4b`
plus the program runtime's catch-all arms in its DSL port and two producer fixes — src/repl/OUTPUT-CONTROL.md §9–10;
`wasm-objdump -h`):

| module                                                             |     bytes |      code |    data | functions |
| ------------------------------------------------------------------ | --------: | --------: | ------: | --------: |
| `valuescript.wasm` (builder: the compiler, `vs.core`, the runtime) | 2,356,575 | 1,852,408 | 461,622 |    10,138 |
| `valuescript-core.wasm` (core: the runtime programs link over)     |   805,265 |   558,425 | 233,839 |     4,685 |

Main's artifact before it (gen `945fae70`, source `e9aa768ce`) read 2,152,846 / 1,642,949 / 466,284 / 10,033 and
759,952 / 516,488 / 232,159 / 4,611: builder +203,729 B (code +209,459, data −4,662, +105 functions), core +45,313 B
(code +41,937, data +1,680, +74 functions). That bake was the first of main's sources since `e9aa768ce`: the growth is
the fixes merged after it (sim-fixes D1/D2a/D2b/D2c/D7, dfound F1–F14) baked, not one change — the catch-all arms
measured +126 B of code and +80 B of data per module when the REPL work baked them alone (`77723682a`, a landing main
never carried: the REPL collation kept `945fae70`), and the two producer fixes moved the builder −310 B and the core not
at all (`d8f85d63` → `a3bf1a9e`). A linked program carries an index-keeping stub for every core function it does not
reach (5 B each, MEASURED on the REPL work's landing): a two-form program (`(ns two) (println (+ 1 2))`) links
155,474 B here and 152,160 B on `945fae70` — +3,314 B: 74 more functions (4,623 → 4,697, the core's +74), the
function section +1,662, code +1,565, data +53 (`wasm-objdump -h`, both linked on this box).

The core's floor is about 0.5 MB, an estimate rather than a measurement: kernel closure, allocator, interner, minimal
boot, minimal dispatch and data, below which there is no runtime left to ship. The core measures 805,265 B — 1.61× that
floor, 305,265 B above it.

**The core stays minimal.** The `core` verb keeps what the core's roots reach by THE LINK's arm-precise walk; a closure
enters the core only through a closure-chain arm whose cid code the core keeps can mint (the mint rule). Where the walk
cannot see a mint's cid it falls back to keeping every arm — every closure of the builder and the compiler namespaces
behind them. MEASURED on main's corpus at `c0cd68b6` before boot.wat read a constant thunk's call as its constant: the
core 899,480 B (90 `vs.analyzer`, 52 `vs.ir`, 31 `vs.jit.wasm-numtype`, 16 `vs.analyzer-scope`, 13 `vs.jit-wasm`
functions) and `(println "hi")` linked over it 416,135 B, against 763,759 B and 152,400 B with it. The walk's
`E <arms> <bytes> <mint rule off> <entries rooted>` receipt names the fallback; the land step refuses a core
whose walk took one, and gate 10 of `scripts/gate-battery` (`scripts/check-core-minimal`) holds the shipped pair to it:
no member of the compiler's namespaces in the core, and `(println "hi")` linked over it printing `hi` in at most
227,876 B, the merge-defects work's landing hello itself, re-based at the measured value with no headroom by the
ruling of 2026-10-06 (the script's header has the bound's measured basis and its history — 167,394 B until
the A4+A3+DSL collation's landing linked hello at 167,628 B, then that hello plus 10 %, 184,391 B, until the
A5+A2+source-map and compiler + WAT collations linked it at 188,748 B and 189,940 B, then the UP1 final collation at
203,407 B, then the UP1 finish work at 215,750 B, then the mega-merge at 227,861 B, then the merge-defects work at
227,876 B; given a
land directory, its stream and the `core` verb's receipts, it also checks the closures' owners and the receipt).

## Rebuilding the kernel

`kernel.wasm`, an input of the template cut, is rebuilt from its `.vs` sources by `scripts/kernel-rebuild <out.wat>`,
which compiles `src/vs/kernel/wasm/vs-to-wat.vs` with the builder and runs it fragment by fragment into the module's WAT
(about two minutes on a 4-core machine; it writes the WAT only). The WAT names its memory in loads and stores, so wabt
assembles it with multi-memory on: `wat2wasm --enable-threads --enable-exceptions --enable-multi-memory <out.wat> -o
src/vs/kernel/wasm/kernel.wasm` — over unchanged sources that reproduces the committed `kernel.wasm` byte for byte
(measured 2026-10-04, sim-fixes-3 F13: 1011 bodies, 26 windows, 129 s). The standalone kernel module `field_bn254.wasm` (committed) is built from its wasm-DSL wrapper (`src/vs/kernel/wasm/<name>_module.vs`) by
`scripts/kernel-module-build <name>`; `--check` rebuilds and compares with the committed module. `runtime.wasm`, the other kernel input, is committed.
A kernel change reaches a pair through the cut: rebuild `kernel.wasm` (with `KERNEL_KEYSTREAM=1` set on
`kernel-rebuild` itself — the kernel leg's own flag, the only one that decides the kernel binary's mode; the
cut's flag of the same name keys the cut's port modules and cannot change a kernel already built; census the
result before cutting: a shipped kernel carries the `ks_lowered` export), then `toolchain/byform-link <work> <stream>` (it builds its template from records) over the unchanged
records — the same two steps carry a change to a kernel module's `.vs` port (re-mirror its hand WAT first: the port gate).

The six other kernel modules — `boot`, `slab-io`, `vars`, `program-runtime`, `interpreter`, `closures` — are written in
the wasm DSL (VS-DSL phase 2): `src/vs/kernel/wasm/<module>.vs` (`-` written `_` in the file name; the ns is
`vs.kernel.wasm.<module>`), each holding `module-form`, a `(wasm/module …)` form. They are the editable sources.
`bake-cut` writes each one's WAT with `toolchain/dsl-emit` (vs2wat through transpile's fragment seam, one window of defns
a process: boot and program-runtime do not fit one slab) and assembles it with `wat2wasm`. Four functions of
`program_runtime.vs` — the NODE type-descriptor family — are generated from `kernel_collections.vs`'s NODE shape table by
`vs.kernel.wasm.node-shapes`, between `BEGIN GENERATED` / `END GENERATED` markers; `bake-cut` refuses a section that
differs from what the table generates today.

The ports came from the hand-written WATs (`toolchain/wat-port-gen`: `vs.wasm.parse/wat->vs-raw`, with every comment
carried beside the forms it annotates), which stay in the tree as their reference. `scripts/dsl-port-gate [<module>…]`
holds each port to it: the port's WAT and the hand WAT, assembled with bake-cut's `wat2wasm` flags, must be the same
bytes — `DSL-PORT <module> IDENTICAL`, and `DSL-PORT: 6/6 identical` over the six (for program-runtime, its generated
section must also be current). The W4 round trip of the hand WATs (`toolchain/wat-roundtrip`) reads them too.

## Phase 5 — DSL surface growth

The wasm DSL has two directions: `vs.wasm.transpile` (`src/vs/wasm/transpile.vs`, DSL → WAT text) and
`vs.wasm.parse` (`src/vs/wasm/parse.vs`, WAT → DSL). Phase 5 grows its surface by what the IR → DSL backend
(`vs.wasm.backend`, VS-DSL phase 4) needs past the six kernel WATs, one increment at a time, each by the same recipe:

1. **Spec** — the form and the WAT it stands for, written as a fixture that is vs2wat's own text for the form, in the
   P5 header of `test/vs/wasm/phase_w4_roundtrip_test.vs`.
2. **Implement** — both directions: the transpiler parses and emits the form; the reader lifts the WAT back to it.
3. **Round trip** — a W4 deftest holds the four checks of `both-ways` (emit: `(vs2wat dsl) = X`; ingest:
   `(wat->vs-raw X) = dsl`; `(vs2wat (wat->vs-raw X)) = X`; `(vs2wat (wat->vs X)) = X`), the fixture assembles with
   `wat2wasm --enable-threads --enable-exceptions`, and the six kernel WATs still round-trip byte for byte.
4. **One definition** — `scripts/check-dsl-one-definition` reads the new head as dispatched once, by a table row or by
   hand (not both), with one `emit` method for its node, its bare name in `known-w-bare-names`, and every head the
   reader builds one the transpiler parses.
5. **Gates** — the battery (`scripts/gate-battery`, whose gate 9 is the one-definition check).

| increment | form                                                                                                                                                                                                                                                                                  | transpile.vs                                                                                                                                                                                                                                                                                                                                                                                                | parse.vs                                                                                                                                                                                                                                                                                                                                                               | pinned by                                                                                       |
| --------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| 1         | `(wasm/loop L :- T body…)` — a loop's result type written out: the backend's emitter writes `loop (result T)` for every loop                                                                                                                                                          | `parse-loop` takes `:- T` as the loop's result (without it, T is the body's last value-producing form's) and emits `loop $L (result T)`                                                                                                                                                                                                                                                                     | `parse-block-or-loop-wat` writes `:- T` when the body never falls through (it leaves by `br` / `return` only, so there is no value form to read T off)                                                                                                                                                                                                                 | `g-p5-loop-declared-result`                                                                     |
| 2         | `(wasm/set-all! [x…] e…)` — every value pushed, then the locals set last first: a multi-arg recur's stacked sets (`w5-emit-recur`)                                                                                                                                                    | `parse-set-all!` (as many exprs as locals, each at its local's type) / `emit :set-all` → `e1 … ek (local.set xk) … (local.set x1)`                                                                                                                                                                                                                                                                          | `seq->vs` folds a run of k operand-less `(local.set $x)` after k pushed values into one `wasm/set-all!`; the head is in `void-heads`                                                                                                                                                                                                                                   | `g-p5-set-all`                                                                                  |
| 3         | the hardened reader's surface (docs/sourcemap.md, `vs detranspile` of a module that embeds no source): `(wasm/data name? {:memory m :offset e}? "…"…)` · `(wasm/start f)` · multi-value results `{:return [T…]}` / `:- [T…]` with `(wasm/values e…)` · `(wasm/unknown-op "<WAT>")` | `parse-data-form` / `emit :data`, `parse-start-form` / `emit :start` (printed after the exports, also by `emit-exports-str`), `result-types?` / `result-paren` in the func, import, type and block parsers and printers, `parse-values` / `emit :values` (no drops), `parse-unknown-op` / `emit :unknown-op` (the text; never dropped) and `parse-unknown-field` (a module field's, printed among its kind) | `data-decl->vs`, `start->vs`, `result-type` / `values-group`; in the best-effort reading only (`wat->vs` given `{:best-effort? true}`, and `wat->vs-window`), a form it does not lift kept as `wasm/unknown-op` — `wat->vs` without it and the faithful ingest refuse as before; `wat->vs-window` reads a module too large for one process a window of funcs at a time | `g-dt-*` in `phase_w4_roundtrip_test.vs`; `detranspile_foreign_test.vs` (clang 18's `fib.wasm`) |

The commands that pinned both increments, and their verdict lines:

```
VS_TEST_TIMEOUT=20 bin/vs test -v 'vs/wasm/'     # PASS vs/wasm/phase_w4_roundtrip_test.vs (150 passed, 0 failed);
                                                     # VS-TEST: files=16 pass=16 fail=0 walled=0
wat2wasm --enable-threads --enable-exceptions <X>   # each g-p5 fixture assembles; under wasmtime countdown(3) = 7,
                                                     # swap-sub(10, 3) = -7
WAT_RT_JOBS=2 bash toolchain/wat-roundtrip       # WAT-ROUNDTRIP: 6/6 (BYTES identical, text at its FIXPOINT)
python3 scripts/check-dsl-one-definition         # DSL-ONE-DEFINITION: dispatched heads=123 table rows=63
                                                     # emit methods=69 heads parse.vs builds=138 -> OK
python3 scripts/check-dsl-one-definition --self-test   # five SELF-TEST PASS rows (each rule read red), then
                                                     # check-dsl-one-definition --self-test: PASS
bash scripts/gate-battery                        # PASS  9 check-dsl-one-definition
```

At the commit these landed on (ec8aa961), the battery reads `RESULT: RED` for two gates outside this phase: the
same commit's in-progress cut of the kernel's upward imports edited `boot.wat`, `interpreter.wat` and
`program-runtime.wat` ahead of their DSL ports (`DSL-PORT: 3/6 identical`, those three DIFFERS) and of
`docs/import-dag.md`'s measured block (`check-import-dag -> FAILED (DOC)`). Gates 1–6 and 9 pass.

The W4 file's compile measured 14.8 s here with the two deftests, against 12.8 s before them (load average 4.6 on
4 cores); at a load average of 8.5 it overran the 20 s bound once and read `WALLED(compile rc 124)`, so run it on a
quiet box, as the suite is.

When it was written, the one-definition check found `f64-reinterpret-i64` / `i64-reinterpret-f64` missing from
`known-w-bare-names` (added) and a dead `atomic-rmw-cmpxchg` entry in parse.vs's `void-heads` (removed).

### The encoder's columns, and the backend as members

`dsl-backend-parity` reads two columns beside PARITY. **ENCODE**: every framed root's form is written by
`vs.wasm.encode` (`e<k>.wasm`) and compared with the byte emitter's module (`o<k>.wasm`) byte for byte —
`encode-identical`, `encode-bytes` (the bytes differ, the canonical text does not), `encode-differs`, `encode-err` (the
encoder refused the form). **SURFACE**: a root the backend gaps on as `dsl-surface` (a throw in a typed operand, which
vs2wat cannot spell) is framed again under gap-mode 2, as the builder frames it, and the encoder's module (`se<k>.wasm`)
is compared with the byte emitter's (`so<k>.wasm`): `surface-encode=<identical>/<n>`. An ENCODE or SURFACE difference
fails the gate as a DIFFERS does.

The driver names the compiler's namespaces, so its link resolves them to the builder's members, and its byte emitter is
the builder's `wuni-module-for` under `VS_UNI_FRAME=bytes` (the script passes `--env`): over the committed builder the
gate reads the backend the UNI frame runs. Before a landing, `toolchain/member-check` links the worktree's three into a
copy of the builder, and the gate runs over them as members:

```
bash toolchain/member-check <dir> src/vs/compiler_utils.vs src/vs/wasm/backend.vs src/vs/wasm/encode.vs
VALUESCRIPT_PATH=<dir>/link/all.wasm bash toolchain/dsl-backend-parity [<source.vs>…]
```

MEASURED on the landed builder (`a50672e3`, the work, 2026-10-05: the members the UNI frame
runs), over every source, four shards side by side:

```
DSL-BACKEND-PARITY: sources=168 roots=6625 framed=5847 parity=5845 differs=0 invalid=1 diverge=0 gaps=778
  encode-identical=5847 encode-bytes=0 encode-differs=0 encode-err=0 surface-encode=3/3 asm-crash=1
gap kinds: current-frame=739 uni-never=36 dsl-surface=3 to-port=0   (summed over the four shards)
```

Every gap is one the byte emitter has too or a frame UNI never takes. The INVALID root is `pkt_a6a_math_test.vs`
root 33, an emitter defect: the byte emitter's own module fails `wasm-validate` the same way (`type mismatch in call,
expected [i32, i32] but got [i32, f64]`), and the encoder writes it byte for byte; it holds the gate's exit at 1 here
as it did before the port. The ASM-CRASH is `float_read_test.vs` root 30 (above), its ENCODE bytes identical.

### The L3b leg: the reader over the backend's twins

`DSL_PARITY_L3B=1 bash toolchain/dsl-backend-parity` takes every PARITY root's twin — the current framer's module
`o<k>.wasm`, written out by `wasm2wat --enable-threads --enable-exceptions --generate-names --fold-exprs` — through the
reader (`vs.wasm.parse/wat->vs`), re-emits it with `vs2wat`, assembles it and compares it with the backend's module
(`toolchain/dsl-parity.py compare`): `L3B-PARITY` when the lifted program is the backend's, the two one program. The
reader is not a corpus file, so a reader edit reaches the leg through `vs compile` at once: no chain.
A miss names its stage — `L3B-MISS <src> root <k> at <stage>: <first error line>`, the stage wasm2wat, lift,
wat2wasm or compare — and `l3b misses by stage: …` follows the totals line (7a1b9a2f).

**Before** (the reader at 8d5ca9d0; 2026-10-03, 8:57–9:16 PM ET). The 88 default sources ran as four driver processes
side by side, each with its own `DSL_PARITY_WORK`, the sources dealt by size (one process is single-core: 224 s for
`phase_w4_roundtrip_test.vs` alone, load ~1); the totals are the shards' sum. One shard of that run lost a compile race
on `toolchain/dsl-backend.wasm` and ran nothing — the driver now compiles a copy in its work dir (62ff92f0) — so its 23
sources were rerun as four more shards.

```
DSL-BACKEND-PARITY: sources=88 roots=3199 framed=2837 parity=2837 differs=0 invalid=0 diverge=0 gaps=362 l3b-parity=0/2837
l3b misses by stage: wasm2wat=0 lift=2799 wat2wasm=0 compare=38
```

Wall 13:02 for 65 sources on three shards, 5:15 for the other 23 on four; peak RSS 957 MB in one process.

| class | misses | what wasm2wat writes, and how the reader misread it                                                                                                                                                                                                     |
| ----- | -----: | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| A     |  1,108 | an import's signature by type use alone, `(import "u" "d1" (func $u.d1 (type $t3)))`: read as no params and an i32 result, so a call to it trips vs2wat (`arity mismatch`, 1,070) and an uncalled one assembles under the wrong signature (compare, 38) |
| B     |  1,728 | every `if` labeled, `(if $I0 (result i32) …)`: the label shifts the block type and the condition one place, so `(result i32)` is read as a body form (`unhandled body form result`, 1,654) or the label as the condition (`unbound symbol I0`, 74)      |
| C     |      1 | an instruction wasm2wat cannot fold because a statement sits between its operands — `(i32.eqz (if …)) (local.set $l2 …) (i32.ge_u …) (i32.or)` — read as a call with operands it does not have (`host.construct-1`)                                     |

**The fixes**, each at the reader (`src/vs/wasm/parse.vs`, with its W4 pins), each its own commit carrying the leg's
count before and after it. Between commits the count is the fast loop: the leg's last three stages (lift, wat2wasm,
compare) rerun with the driver's own wasmtime and wabt flags over every twin the BEFORE run kept (`o<k>.wat`,
`d<k>.wasm`: 2,837 roots, four at a time, 657–706 s a run), the lifter compiled from that commit's reader; the last
count is the driver's own (below). After A + B the leg's 1,800 misses were read again, by their first error line or
first differing line — no A or B among them:

| misses after A + B | what the lift did                                                                                                                                                                                                                                                                                                                                                                     | class |
| -----------------: | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----- |
|      1,664 compare | the backend binds every local to its zero and writes its sets as statements, `(wasm/let [l1 0 …] (wasm/do (wasm/set! l1 X) … expr))`, and the lift re-emitted its valued fns inside `(block (result i32) …)`: the reader read sets (D) or first-use tees (T) as let inits, and vs2wat emits a valued let with an init in such a block (1,662); a zero init read so went unemitted (2) | D, T  |
|            64 lift | an init naming a local from its own on — `(local.tee $l3 …)` inside `$l1`'s — read as an unknown local                                                                                                                                                                                                                                                                                | D     |
|             1 lift | `(local.set $l2 (unreachable))` folded into a valued let's init, which vs2wat cannot type (`wasm/let binding k lacks :- <type>`)                                                                                                                                                                                                                                                      | D     |
|            70 lift | the BEFORE run's class C, on 70 twins: a call read with no arguments (`arity mismatch, expected 2..6 got 0`, 55) or a binop with an operand missing (`host.construct-1`, 15)                                                                                                                                                                                                          | C     |
|             1 lift | the 241 KB twin (`toolchain_wasm_test.vs` root 15) ran the lifter's 2 GiB slab out (`wasm unreachable`)                                                                                                                                                                                                                                                                               | M     |

| commit   | class | the fix                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       | l3b-parity                              | pinned by                                                 |
| -------- | ----- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------- | --------------------------------------------------------- |
| 841dbecb | A + B | `import->vs` reads a type use through the module's func types (`module->vs` builds the map, by `$name` and by index); `parse-if-wat` skips an if's label, and `func->vs` refuses a body where a branch names one (`wasm/if` has no label)                                                                                                                                                                                                                                                                                                     | 0 → 1,037                               | `g-l3b-wasm2wat-spelling`                                 |
| 1d5361f4 | D     | each reading made only where vs2wat re-emits what it read: `split-leading-local-sets` pairs a void fn's leading sets only, never a zero init, never an init naming a local from its own on; `do-sets-to-let` folds a run into a let only where the let is void (`body-void?`, vs2wat's own let typing read off the DSL), its targets the defn's let-bound locals and no init a zero; vs2wat's valued let, `(block (result T) (local.set $x v) … rest)`, lifts back to its `wasm/let` directly (`value-let-block-once`, the first uplift pass) | 1,037 → 2,390                           | `g-l3b-valued-fn-statements`, `g-rt-implicit-do-let-body` |
| c421556a | T     | the tee-to-let hoist retired (below)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          | 2,390 → 2,765                           | `parse_l3b_tee_hoist_test` g1                             |
| 60f8ebd7 | C     | `seq->vs` reads a sequence holding an unfolded instruction on a stack of the DSL forms its statements built (`stack-seq->vs`): the instruction takes its operands off it — their count from `stack-arity`, a call's from the module's signatures (`call-sigs`) — and a statement between two operands rides with the one after it in a `wasm/do`: the same instructions in the same order                                                                                                                                                     | 2,765 → 2,836                           | `g-l3b-stack-style`                                       |
| 55042f04 | M     | below                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         | 2,836 → 2,837 (the driver's run, below) | the leg (the reading is unchanged)                        |

D took 1,353 of the 1,729 D/T misses through and T 375 of the other 376; the last, `wbuf_record_test.vs` root 37 (one
of the 64), read as class C once D let it through. The 241 KB twin moved too: with D its lift got through the uplift
and tripped on class C in vs2wat, and with C it ran the slab out again. So C took 71 of the 72 it then held, and M the
last.

**The tee-to-let hoist is retired — a spec change.** `wat->vs` hoisted a let-bound local's first-use tee into the
let's init, `(wasm/let [x 0] … (wasm/local-tee x v) …)` → `(wasm/let [x v] … x …)`, and so re-emitted another
program: the init a `local.set` at the let's head, the tee a `local.get`. No restriction of it keeps the program (a
tee is one instruction, the hoist's set and get two), and the backend writes such a tee in every `(if (nil? x) …)`
test. `parse_l3b_tee_hoist_test` g1 now pins the first-use tee staying a tee with its init 0; g2 and g3 (the shapes the
hoist declined) read as before; `single-use-tee-elim` stays (no twin tees a local it never reads).

**M, measured.** The lifter's slab never frees before the process exits, and the 241 KB twin ran its 2 GiB out. Peak
RSS by stage on it: slurp 104 MB, tokenize 209, parse-sexpr 307, the raw read 1,379, the lifted read past 2,087 (the
trap). Micro-probes of the reader's primitives, 200,000 calls each: `(seq v)` of an 8-element vector ran the slab out;
`count`, `first`, a destructuring, `=` and a 21-arm `cond` stayed under 35 MB. The fix: `head` and `atom-val` count
and destructure instead of walking `seq`; `walk-tree` and `try-loop-sugar` share a subtree a rewrite left alone
(`map-kids`, `same-form?` — equality, as a compiled program has no identity test: `identical?` reads as the host leg's
`strict-equal?`) and the per-defn appliers return an unchanged defn as it was (`defn-with-body`); the L3c rename reads
a symbol's synthesized-name shape by character codes; `dead-type-elim` collects every symbol in one walk; the
declared-locals walk merges only at a binding vector. After, on the same twin: the raw read 1,024 MB, the lift
1,805 MB in 10 s; the 98 KB twin's lift 1,161 → 893 MB.

**After** (the reader at 55042f04; 2026-10-03, 10:55–11:17 PM ET). The same four-shard run over the same 88
sources:

```
DSL-BACKEND-PARITY: sources=88 roots=3206 framed=2843 parity=2843 differs=0 invalid=0 diverge=0 gaps=363 l3b-parity=2843/2843
l3b misses by stage: wasm2wat=0 lift=0 wat2wasm=0 compare=0
```

Wall 22:01 for the 88 sources on four shards, against the BEFORE run's 13:02 + 5:15: every lift now runs to its end and
every root goes on to wat2wasm and compare (38 did before). Peak RSS 1,716 MB in one process. Against the BEFORE run, 87
sources count the same, row for row; `phase_w4_roundtrip_test.vs` reads `roots=229 framed=224 parity=224 gaps=5` against
`222 / 218 / 218 / 4`: its three new deftests, at the file's end, are its roots 222–228, six of them in parity and root
223 a frame gap of the class its roots 29, 31 and 130 already read (`w5-emit-typed: type 1314148953 (the current frame
gaps)`). Every framed root is L3B-PARITY; no root is left missed. wat2wasm stayed at 0 in both runs: no lifted text
crashed wabt, so the driver gained no ASM-CRASH clause for the leg.

The commands, and the checks run once at the end on 55042f04 under the heavy lock (this ledger is the only change
after it):

```
DSL_PARITY_L3B=1 bash toolchain/dsl-backend-parity     # the leg, the 88 default sources, one process; the runs
                                                          # above split them over four, each with its own
                                                          # DSL_PARITY_WORK=vs/.work/l3b-<tag>-<s>, and sum the rows
# the fast loop, per PARITY root k of a kept work dir <w> (paths under vs/; lift.wasm is `bin/vs compile` of the
# driver's lift.vs, the reader under test), four roots at a time:
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir vs::/ lift.wasm <w>/o<k>.wat <w>/x<k>.wat
wat2wasm --enable-threads --enable-exceptions <w>/x<k>.wat -o <w>/x<k>.wasm
python3 toolchain/dsl-parity.py compare <w>/d<k>.wasm <w>/x<k>.wasm
python3 scripts/check-dsl-one-definition               # DSL-ONE-DEFINITION: dispatched heads=123 table rows=63
                                                          # emit methods=69 heads parse.vs builds=138 -> OK
python3 scripts/check-dsl-one-definition --self-test   # five SELF-TEST PASS rows, then
                                                          # check-dsl-one-definition --self-test: PASS
WAT_RT_JOBS=2 bash toolchain/wat-roundtrip             # WAT-ROUNDTRIP: 6/6 (bytes identical and text at its
                                                          # fixpoint) — 212 s
VS_TEST_TIMEOUT=20 bin/vs test -v 'vs/wasm/'           # PASS vs/wasm/phase_w4_roundtrip_test.vs (159 passed,
                                                          # 0 failed); VS-TEST: files=16 pass=16 fail=0 walled=0
                                                          # — 121 s
```

## Appendix: the build-step census (Bazel build-out, Wave 0 lane A)

The census of every current build step in this tree and its two sister trees lives at
`build/census.edn`: one row a would-be target, in the schema `{:step :file :kind :does
:inputs :outputs :tool}`, plus an `:out-of-scope` list naming every build-shaped file that
is not a step, with its reason. It was taken at the integration base
`f739af1e27b7b3ad110ad3982c21c9c5dd690ef9` (2026-11-28). The valuescript section is the
output of a tool in the tree, `toolchain/build-census.vs`, which enumerates the tree from
itself — the walked directories, each file's own head (a `.vs` file's ns docstring, a
script's first comment, its shebang), `package.json`'s scripts, `bb.edn`'s tasks, and the
landing steps in `docs/procedure.md` §3's table. The cohost and eve sections are hand rows
in the same schema. Re-running the tool at a later base is the refresh.

The counts: 202 rows — 191 in this tree (105 scripts, 74 `.vs` tools, 9 landing steps read
out of the procedure, 3 host builds), 6 in cohost (`src/cohost/build.clj`,
`build_jank.clj`, the launcher, and the three bb tasks that produce artifacts), 5 in eve
(three npm scripts and two scripts under `scripts/`). 47 out-of-scope entries. The gate
that closes the census is an independent sweep (build-shaped files across the three trees:
`*.sh`, `Makefile`, `bb.edn`, `build.*`, `*-cut`, `*-link`, `*-land`, `package.json`
scripts, `*.py` under `toolchain/`): 385 files swept, 14 of them census rows, every other
one covered by an out-of-scope entry — the bulk being spec, bench and test harness scripts
(338 in this tree), which run experiments and suites rather than build the tree.

What the census shows, beyond the count:

- There is no single build driver. The build is ~200 steps across bash, Python, `.vs`
  tools and bb tasks; the only composed entry is the landing, `vs build --land`, whose
  nine steps the census rows as `:land-*`.
- Eleven steps exist twice under one base name — a Python or shell original beside its
  `.vs` port (`records.py`/`records.vs`, `kernel-records`, `eve-kernel`, `served-stream`,
  `serving-table`, `wat-port-gen`, `wat-roundtrip`, `gen-net-fixtures`, and the
  `cljs-ns`/`core-modules` awk twins). The census disambiguates them by extension suffix;
  which twin is live is a Wave 1 question, not a census one.
- `toolchain/README.md` is partly stale at this base: it documents `mint-records`,
  `pmint.py` and `session-start.py`, none of which exist here — their roles are carried by
  `toolchain/vs-build.vs` and `toolchain/session-start.vs`.
- The TeaVM sister runs on VS's native engine (`src/engine/sister-c/`, since 2026-12-05): its
  Java goes through TeaVM 0.14.1's C target to wasm32-wasip1 and its host calls are vs.host
  bridge frames the native host serves. The Python/wasmtime embedder that hosted the wasm-gc
  image (`src/hosts/teavm-sister/`) was removed then.
