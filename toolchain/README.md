# vs/toolchain — the build toolchain as `.vs` programs the artifact runs

The bake / cut toolchain is `.vs` programs that the artifact compiles and runs on itself. This directory is their home: each tool is a `.vs` program, compiled by `vs compile` and run under
wasmtime, file in, file out. No JavaScript, no Python.

| path | what |
|---|---|
| `vs/src/vs/toolchain/wasm.vs` | `vs.toolchain.wasm` — the wasm binary reader every tool shares (below). It lives under `vs/src` because `vs compile` resolves a `:require` only there (`vs-wasm-leg` `lib_chain`: `$VSROOT/src/<ns>.vs`) |
| `vs/src/vs/toolchain/callgraph.vs` · `facts.vs` | `vs.toolchain.callgraph` — THE LINK's by-name trampolines, the call graph, roots and reach — and `vs.toolchain.facts` — the stable text form (below). Built on the reader, each in a namespace of its own: a program that requires the reader compiles the reader alone |
| `wasm-facts.vs` | module in, facts out: `wasm-facts <module.wasm> <facts.txt> [<trampolines.txt>]` |
| `fixtures/` | the reader's fixture corpus and each fixture's expected facts (below) |
| `check-fixtures` | runs `wasm-facts` over every fixture and compares each output with its expected facts byte for byte |
| `vs/src/vs/toolchain/bake.vs` | `vs.toolchain.bake` — the cut baker, with its flags of record (below) |
| `bake.vs` | the baker's three steps: `bodies <wat-dir> <bodies>` (the census first) · `emit <wat-dir> <bodies> <out.wasm>` · `seal <out.wasm> <manifest.json> <sha256 of the cut> <the nine gen sha256s>` |
| `sha256.vs` + `vs/src/vs/toolchain/sha256.vs` | `sha256 <file>`: a file's sha256, lowercase hex — the working words in loop bindings and the schedule in an int array, so a multi-MB module hashes in one process (`vs.ir/ir-sha-hex` trapped past ~3 MB). The library is P6-4's; both lanes carry it byte for byte |
| `symtab.vs` + `vs/src/vs/toolchain/seal.vs` | the sealed table's tool: `rows <symtab>` (one row a line, tab-separated) · `stats <symtab>` (the counts, I8's among them) · `flags <symtab> [<sha256>]` (check-abi's: exit 1 unless the sidecar was sealed for that module) · `seal <module> <image> <sha256> [-o out]` · `verify <module> <sidecar> <image> <sha256>`: the sealed sidecar (`VSYMSEAL`) and its digest. rows, stats, seal and verify print byte for byte what symtab.py's verbs of those names printed. The image is the module's own `symtab -` output, captured by the caller; a table's rows are read through `vs/src/vs/toolchain/symtab.vs` (P6-4's reader) |
| `attach-names.vs` | `attach-names <module.wasm> <names> [-o <out.wasm>]`: the debug copy — the module's bytes, identical, with its names file attached as a `name` section (default out `<stem>.debug.wasm`; a module that already carries one is refused); `vs compile --debug` runs it. The names are read by `vs.toolchain.symtab` as the file holds them: a name ending in a CR keeps it (attach-names.py's text-mode read took that CR for the line's end) |
| `symbolize.vs` | `symbolize <names> < log`: a log's `<wasm function N>` and `function[N]` read back as names through a names file (`function[N]::<name>`; an index the file does not name stays) — vs-wasm-leg's `symbolize` does the same in awk |
| `attach-sourcemap.vs` + `vs/src/vs/toolchain/sourcemap.vs` | THE SOURCE MAP (vs/docs/sourcemap.md): `attach-sourcemap <linked.wasm> <names> <source> [-o <out>] [--file <name>] [--content <path>] [--prelude-map <map>] <window-dir>…` — each window's record modules' position marks (their `vs.pos` sections) carried through THE LINK by walking each module's body beside the program's, then the module's bytes, identical, with the source map appended as the custom section `sourceMappingURL` (a base64 JSON data URL); every `vs compile` runs it beside the link: `--wait` reads the windows' records while the link runs, then waits on stdin for `go`. `vs.toolchain.sourcemap` is the shared library: base64, the mappings' VLQ, the v3 JSON, the `vs.pos` reader, the map read back |
| `detranspile.vs` | `detranspile <module.wasm> [-o <out>] [--map \| --mappings \| --trace <log> [--names <names>]]`: a module read back through its map — the embedded source text, the map's JSON, its mappings one a line, or a wasm backtrace's frames as `<source>:<line>:<col> · <function>`; `vs detranspile` and `vs run`'s trap report run it |
| `detranspile-wasm.vs` | `detranspile-wasm <in.wat> [-o <out>]` and `plan` · `preamble` · `funcs` · `plain` · `raw`: a module that embeds no text read back as wasm DSL — `vs.wasm.parse/wat->vs`'s best-effort reading (`{:best-effort? true}`) over `wasm2wat --generate-names --fold-exprs` text, whole or a window of funcs per process; `vs detranspile` drives it |
| `dwarf.vs` | `dwarf <module.wasm> [-o <out.wasm>] [--comp-dir <dir>]`: DWARF 4 derived from the module's map — `.debug_abbrev`, `.debug_info` (a subprogram per program function), `.debug_line` (a row per mapping); `vs dwarf` runs it |
| `manifest.vs` + `vs/src/vs/toolchain/manifest.vs` | `byform …` · `core …` · `members <file.vs> <out>` · `digests [--code] <tree> <names> <out>` (and `builder …`, the retired generation-era verb, kept for re-proving pre-flip manifests): the landed build's two manifests (byte-identical to write-manifest.py's until that twin was retired), and the member digests — `digests` is one line a named member over a corpus tree, plain or of their code (a docstring set aside: `undoc`, the rule of the pair manifest's `sourceDigests`), which `scripts/check-artifact-freshness` runs. Git's facts arrive as argv (full shas, the corpus extracted per commit, `<path> <sha256>` digests) |
| `drophc.vs` | `drophc <stream-dir>`: the DROP_HC member rule |
| `unresolved.vs` | `unresolved <module.wasm> <names> [<allow-file>]`: the call sites a linked module binds to a name-throwing stub (`DIRECT/throw-<n>`) — a callee no module defines — read from its bytes and names file, against the declared list `vs/.unresolved-callees`; `scripts/check-unresolved-callees` (gate 12) runs it on the shipped builder. `unresolved arms <module.wasm> <names>` (D9-32, THE ARM CHECK, run by `byform-link`): every name a `DIRECT/dispatch-<n>` site sends by name through a u.f<n> dispatcher that a plain member of the module could serve (tail `<name>`, `vs-<name>`, `-c2-<name><digits>`, or the qualified member) has exactly one kind-6 arm at that n in the module's sealed `<stem>.symtab`, else `ARM-MISSING` / `ARM-DOUBLE` and exit 1 |
| `core-minimal.vs` | the check of `vs/scripts/check-core-minimal` (gate 10; its header has the four rules and the bound): NAMES, OWNERS (the stream's closure owners, kept's rule), RULE and LINK decided and printed here, byte for byte the lines the Python check printed. The script compiles it, runs LINK's three wasmtime processes (a program starts none) into a facts directory, runs it and copies what it wrote for stderr to stderr |
| `core-modules.vs` + `core-set.tsv` | THE CORE'S MODULES (the core enactment): `core-modules <builder.wasm> <core-set.tsv> <out>` — the builder functions the core leaves out, by module (`lib` the library rows the roster does not keep; `rx` the regex engine's `rx:` boundary), and the names that need each, as `valuescript-core.modules` (`drop <module> <funcidx> <name>` / `leaf <module> <name>`); `core-set.tsv` is the roster (the measured self-hosting core, its provenance in its header). The by-form land step runs it, then `core drop`; `scripts/vs-wasm-leg` reads the index to link a program over the template that carries the modules it needs |
| `chain` | RETIRED — a closed stub: it refuses every invocation (exit 2) and names the by-form replacement. It implemented THE LINK's generation chain (`cut\|gen1\|gen2\|gen3\|land\|compare\|all`); the gen-1/2/3 fixed-point ceremony is RETIRED as a producing path (2026-10-22) and the shipped pair is produced by-form from `vs/records/` (`vs/docs/build.md`). The file's body is kept as the ceremony's record and as the text `scripts/check-import-dag` reads; the maintained copies of its link/land steps are `byform-link` / `byform-land` below |
| `byform-link` | `byform-link <chain-work> <stream-dir>`: THE BY-FORM BUILDER LINK — the current build's link step: the stream from `records.py linkstream` through the link's passes (drophc, the dropdel/pairlink rounds over the cut, the symtab seal, dropdel --verify, the VALID compile, the unresolved-callees read) to `<chain-work>/byform.{wasm,symtab,names,rec}` |
| `byform-land` | `byform-land <chain-work> <source-commit>`: THE BY-FORM LAND — the current build's land step over the by-form artifact: the builder manifest (the manifest tool's `byform` verb), the core derived by core-modules + the builder's own `core` verb, both seals verified; writes `<chain-work>/land/` with the nine landed files (the copy into `vs/src/vs/kernel/wasm` is a separate step) |
| `price-guard` | sourced by `byform-link` / `byform-land`: THE TWO-TIMES STOP — the driver runs under `timeout` at twice its `prices.tsv` row and is killed past it, the stop printed and appended to `vs/.work/price-stops.log` (exit 124) |
| `prices.tsv` | THE PRICE LEDGER — the measured wall clock of every build leg, each row dated with the receipt it was read from; the only citable build price (`vs/docs/procedure.md`, held to it by `vs/scripts/check-prices`) |
| `fixed-point` | `fixed-point run <records-root> <builder> <work> [--link <cut-work>]` / `fixed-point compare <a> <b>`: THE FIXED-POINT CHECK (Act 3 [G3]) — the builder re-mints its own records (per-definition output digests compared, each disagreeing record named with both producers) and optionally relinks the pair over the same cut; a background verification, never a lane or landing step (`docs/procedure.md` §4) |
| `records.py` | THE RECORDS TOOL (the by-form build's tree↔stream bridge): moves bytes between a session's record stream and the checked-in per-def layout under `vs/records/` (`write`, `stamps`, `check`), tags each record with the layout family its modules bake (`layout`, `census`, `family`: Act 3 U3.3), lays out the builder link's stream from the tree alone (`linkstream`), and binds artifacts to the tree (`bundle`, `closure`, `seal`, `verify`, `stats`). Every decision — what a def's records are, its leaves, its deps — is the session's or THE LINK's; this file only re-encodes them. Its header is the layout's specification (`vs/docs/build.md`, "Rebuilding the artifact") |
| `mint-records` | `mint-records <work-dir> <out-root> [--builder <wasm>] [--jobs N] [--serial] [--fresh] [--into-existing] core\|universe\|<path>=<logical>…`: THE RECORDS MINT — a records tree minted from source, **parallel by default** (below, "Minting the records tree"). The serial path is the named fallback (`--serial`, or `VS_MINT=serial`) and the reference checker |
| `pmint.py` · `pmint2.py` | the parallel mint drivers `mint-records` runs: round 1 (fixed shards + transitive kind-1/2 closure, serial merge) and round 2 (digest-keyed `.cwasm` boot-once per builder, a DP partition over the records' own dependency rows, thread-pooled merge tail). They import `records.py` read-only; their lane originals are frozen in `docs/port-gap-closure/coordination/data/accel-parallel-mint{,-2}/` |
| `session-start.py` | `session-start.py [opts] exec\|serve\|prepare`: THE startup path for a resident session that needs core — records **installed, not recompiled** (below, "Starting a session with core"). Modes: `exec` batch-drives the started session, `serve` proxies stdin/stdout to it (the protocol stream untouched), `prepare` partitions + builds the caches and prints the plan as JSON |
| `bake-cut` | `bake-cut <out.wasm> <manifest.json>`: the cut of the tree's inputs — the kernel modules assembled from their DSL ports, the three steps, the sha256s between them |
| `mint` + `mint.vs` | RETIRED pair ceremony (2026-10-22): `mint <work-dir> <chain-work-dir> [<rev>] [--land]` minted the frozen pair from a chain generation's record stream. Kept so a pre-flip landing can be re-proved from its own commit; not part of the current build — the pair is a committed input the by-form build re-derives at a landing when it must move (`vs/docs/build.md`, "The frozen pair") |
| `vs1-freeze` + `vs1-freeze.vs` | RETIRED pair ceremony (2026-10-22): `vs1-freeze <work-dir> [<rev>] [--land]` respelled a pair to the corpus's names at a freeze-input commit. Kept for re-proving pre-flip landings; not part of the current build (`vs/docs/build.md`, "The frozen pair") |
| `merge2.vs` · `validate.vs` · `kept.vs` · `streamdiff.vs` · `scan-leaflike.vs` · `dropdel.vs` | THE LINK's file tools (below, "THE LINK's file tools") |
| `vs/src/vs/toolchain/stream.vs` · `validate.vs` · `code.vs` · `corpus.vs` · `symtab.vs` · `sha256.vs` · `text.vs` · `bytes.vs` | their libraries: bake.vs's byte layer for manifest and seal, whose closure cannot hold all of bake (`vs.toolchain.bytes`; `byform-link`'s preflight holds the copy to bake.vs's section byte for byte), the record stream as tables (`vs.toolchain.stream`), is a module valid (`vs.toolchain.validate`, wasm-validate's verdict), a record module's code as `wasm-objdump -d` prints it (`vs.toolchain.code`), the corpus files of a worktree — integer literals, tokens, defining forms — and the sort, search and string index the lookups ride on (`vs.toolchain.corpus`), a module's sealed table and names file (`vs.toolchain.symtab`), sha256 (`vs.toolchain.sha256`), the literal forms the tools print (`vs.toolchain.text`) |
| `check-linktools` | the file tools' parity gate: each tool compiled and run over `fixtures/linktools`, its output and files compared with the Python tools' byte for byte |
| `wat-port-gen` + `wat-port-gen.vs` | `wat-port-gen <name>…`: a kernel WAT converted to its wasm-DSL port, `src/vs/kernel/wasm/<name>.vs` (`-` → `_`; ns `vs.kernel.wasm.<name>`) — `vs.wasm.parse/wat->vs-raw` one window of fields per process, every statement printed beside its WAT so the comments come along; program-runtime's NODE type-descriptor family from `vs.kernel.wasm.node-shapes` over `kernel_collections.vs`, never from its WAT. The gate is `scripts/dsl-port-gate` |
| `dsl-emit` | `dsl-emit <driver.wasm> <port.vs> <out.wat> <work-dir>`: a port's WAT as vs-to-wat writes it, one window of defns per process (`src/vs/kernel/wasm/wat-port.vs` `plan` · `fns` · `preamble` · `exports`, stitched by transpile's fragment seam); run by `bake-cut` and `scripts/dsl-port-gate` |
| `wat-roundtrip` + `wat-roundtrip.vs` | `wat-roundtrip [<name>…]`: the WAT → VS → WAT round trip (`vs.wasm.parse/wat->vs-raw`, then vs-to-wat's steps) of the six kernel WATs `bake-cut` assembles — per WAT, wat2wasm assembles the round trip to the original's bytes, and the round trip of the round trip is the same text. One window of funcs per process (`plan` · `fns` · `preamble` · `exports`, stitched by transpile's fragment seam): the whole of boot.wat or program-runtime.wat does not fit one slab; a module in vs-to-wat's own layout (every func named, each export at its func) gets the reduced window — its other fields, the window's funcs and exports, and the signatures they name — or program-runtime.wat's cut module alone runs the slab out |
| `wat-roundtrip-corpus` + `wat-roundtrip-corpus.vs` | `wat-roundtrip-corpus <testsuite-dir>`: the same round trip over every module a WebAssembly spec testsuite checkout's top-level `.wast` files declare valid (`wast2json --enable-all`, then `wasm2wat --enable-all --fold-exprs`), in batches of small modules per process; one verdict a module (PASS · BYTES · NOASM · NOFIX · ERR · DIED) and the tally. The corpus is fetched, never committed |

## Running a tool
```
vs/bin/vs compile vs/toolchain/wasm-facts.vs -o /tmp/wasm-facts.wasm
wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir .::/ \
  /tmp/wasm-facts.wasm valuescript.wasm valuescript.facts
```
A tool reads and writes only inside its preopened directory (`--dir <d>::/`; a leading `/` in a path names the same
tree). Its arguments arrive as `*command-line-args*`.

## Minting the records tree (`mint-records`)

A full re-mint of the records tree from source — the `core` set (`src/vs/core.vs`), the `universe` set (the
thirteen corpus files), or an explicit list of `<path>=<logical>` file specs — is one command:

```
vs/toolchain/mint-records <work-dir> <out-root> core
vs/toolchain/mint-records <work-dir> <out-root> --jobs 4 universe
```

**The default path is the parallel mint** (lane C round 2, `pmint2.py`): workers boot once per builder on a
digest-keyed `.cwasm` cache (in `<work-dir>/cache`, keyed by the builder's sha256; built once, ~9.6 s, then
every start is ~0.42 s), the schedule is a DP partition over the records' own kind-1/2 dependency rows (every
definition owned by exactly one worker; `PMINT2_RATE_FACTOR` tunes the partition's cost predictions only), and
the merge tail (cross-copy verification, renames, stamps) is thread-pooled — `records.py check` stays serial
inside it as the reference implementation. Measured on the 4-core build server (medians of 3, cold): core
125 s serial → 81 s wired; universe 398 s → 192 s. The binding constraint is the box's concurrency curve
(~2.4 effective cores for this workload), not the driver.

**The serial fallback is named and always available**: `--serial` (or `VS_MINT=serial`) runs the L1 path —
one whole-file session per file at jobs 1, `records.py write` + `stamps` + `check`. It is also the reference:
every parallel mint is verified byte-identical against a serial tree before `mint-records` returns, with ONE
permitted difference class — the known prefix-sensitive cid def `vs.analyzer/mx-fn-value`, whose diffs (its own
directory, or stamp names referencing it) are classified, printed as `MINT-RECORDS-CID-EXCEPTION`, and accepted
under the merge's owner-copy rule; any other difference fails the mint.

The parallel schedule is derived from a serial **reference dump** kept in `<work-dir>` (`serial/`,
`serial-rows.json`, `root-serial/`). A later mint over the same work dir reuses each file's dump while the
builder's sha256 is unchanged and that file's copied source is byte-identical to the live source — workers
compile those copies, so the guard is what makes reuse sound. Changed files alone are re-minted serially into
the reference (their slices reconciled, the tree re-stamped and re-checked); a changed builder or file set
re-mints it whole, and a one-off from-scratch mint pays it once. On such a cold run the freshly minted serial
tree is itself the product (it is the reference, verified by construction) and the dump is banked; the
verified parallel path takes over from the next mint in that work dir. `<out-root>` must be
empty (a mint's tree is the whole product); `--into-existing` overrides with per-def replacement. Re-minting
into the checked-in tree is the caller's act: mint into a scratch root, verify, then land the tree.

## Starting a session with core (`session-start.py`)

A resident session that will compile against `vs.core` otherwise pays the source price (~120 s of per-form
compilation). `session-start.py` is the standard entry: it partitions the startup set against the current
sources by `records.py`'s freshness rules, installs the fresh records from a digest-keyed bundle (`inst`),
re-presents only the stale files' forms, and only then serves. Measured: install 10.3 s, or 0.71 s with the
builder's precompiled `.cwasm`, against 119.7 s from source. The caches live outside the tree
(`$XDG_CACHE_HOME/vs-session` or `~/.cache/vs-session`; `VS_SESSION_CACHE` or `--cache` moves them): the
install bundle keyed by the fresh set's name+record digests, the builder `.cwasm` keyed by the builder's
sha256 — invalidation is the key, nothing else. `--no-cwasm` is the opt-out from the precompiled builder;
`--ns` widens the startup set beyond `vs.core`. `serve` proxies the session protocol stream untouched (the
START report, JSON, goes to stderr in every mode).

## The reader (`vs.toolchain.wasm`)
A module is its bytes as a string: `slurp` reads a file byte for byte, `.charCodeAt` reads one byte. Offsets below
are byte offsets into the module; `f` is a function index (imports first), `i` an entry's index in its section.

- **LEB128:** `uleb`, `sleb` (the value at an offset), `leb-end` (the offset after it), `enc-u`, `enc-s` (the bytes of
  a value, a vector).
- **`parse`** locates every section and reads types, imports (every kind: function, table, memory, global, tag),
  functions, globals, exports, start, element segments (every flag form), code bodies and the custom sections by name
  (the LAST section of a name wins, as THE LINK's `$lk_tparse` keeps it). It refuses (an `ex-info` naming the defect)
  bytes that are not a module: the magic or version, a section that overruns the module, a type form other than
  `0x60`, an unknown import kind, a const expression with an opcode outside `i32/i64/f32/f64.const`, `global.get`,
  `ref.null`, `ref.func`, a code section whose body count differs from the function section's. The map carries
  `:sections` `[[id start end header]]`, `:customs` `{name [payload-start end section-index]}`, `:imports` (maps),
  `:nimp`, `:ndef`, `:start`, `:elem-funcs`, `:global-funcs`; the per-function and per-entry tables are read through
  the accessors: `func-count`, `func-type`, `type-range`, `nparams`, `body` (`[entry-start body-start body-end]`;
  `body-start`, `body-end`), `code-start` (past the locals), `export` / `export-name` / `export-kind` /
  `export-index`, `global-range`, `func-exports`, `func-names` (an array over the function indices, from the name
  section), `vs-calls`, `section`. `refuse` throws the `ex-info` that names a defect.
- **`instr-end`** — the one instruction decoder: the offset after the instruction at an offset, or −1 at an opcode the
  walk does not carry. It carries exactly what THE LINK carries: MVP, sign extension, saturating truncation, bulk memory,
  reference types, atomics, legacy exceptions (`try` / `catch` / `catch_all` / `delegate` / `rethrow`), `throw`,
  `throw_ref`, `try_table`, tail calls, and memargs with the multi-memory index. SIMD (`0xfd`) is not carried.
- **On the decoder:** `walk` (a body's `call` / `return_call` / `ref.func` targets in order as `[opcode target]`, and
  whether the walk reached the body's closing `end` exactly), `walk-range`, `refs` (the functions and globals a body
  names, and whether it calls indirectly — the bake's `bodyRefs`), and `reduce-sites` (the bake's `walkBody`: a fold
  over every immediate a rewrite patches — a call's or ref.func's function, a call_indirect's type and table, a block
  type index, a global, an i32.const — each given as its LEB128's offset, `site-value` reading it; nothing allocated a
  site). `walk-into` writes a body's calls into an int array as edges (`edge-of`; `edge-op` and `edge-target` read one,
  `edge-pairs` a run of them as `[opcode target]`) — the call graph's walk.

## The call graph (`vs.toolchain.callgraph`)
Built on the reader, in a namespace of its own: a program that requires the reader — the bake, the manifest writer,
most of THE LINK's file tools — compiles the reader alone. MEASURED 2026-10-02 on the bake's suite file
(`toolchain_bake_test.vs`, `vs-wasm-leg --compile-core` alone; the suite bounds it at 20 s): 17.15 s with these forms
in the reader's namespace (one suite run walled), 14.1 s without.

- **THE LINK's by-name trampolines** (`CALL/utility.call-by-name-<n>`): `arms` reads the linear layout ($lk_trampfill:
  each arm `local.get 0 · i32.const k | global.get g · i32.eq · if` … `end`, returning, throwing the name, or
  remapping local 0 to a canonical twin), `buckets` the content-bucketed layout ($lk_bkbody: `block $tail`, the guard and
  hash prologue, a block per used bucket, `br_table`, each bucket's arms and `br $tail`), `trampoline` whichever applies
  (a body in neither layout is read whole), and `live-arms` the shadowing rule: an arm that ends the call on operand X
  shadows every later arm on X, unless a remap in between wrote X into local 0 (a remap writes a baked constant, so it
  re-opens a `const` operand only). `trampolines` names them: the module's own table's set when given, else the name
  section's `trampoline-prefix` names. Since Phase 3a no module the chain makes carries one (the builder's and the
  core's tables read `tramps [-1 × 9]`); `tiny.wasm` carries both layouts.
- **`call-graph`** — every defined function's edges, as one int array: function f's edges are `:edges`
  [`(aget :offsets f)`, `(aget :offsets (+ f 1))`), each `target × 4 + kind` (`edge-op`, `edge-target`; `out-edges`
  reads one function's as `[opcode target]`), with `:ok`, `:bad` and the discount's counts. A trampoline contributes its
  prologue's calls, its live arms' calls and its tail's; `#{}` discounts nothing. It refuses an edge to a function the
  module does not have. **`roots`** (the exports' functions, the start function, element segments, global inits — or,
  with the module's table `{:rows [{:fi :kind :key}] :slots [[name fi]]}`, `_start`, every row's function and every
  slot's) and **`reach`** (breadth-first parents from the roots: an int array, `-1` a root, `-2` unreached; `reached`
  lists the reached functions).

## Memory
A tool runs in the program's slab (at most 32,768 pages of 64 KiB, 2 GiB) and nothing it allocates is reclaimed, so the
reader and the call graph keep every per-function and per-edge table in int arrays and build their output once.
MEASURED on the base `f63cad2c8` (programs compiled by `vs/bin/vs compile`, pages from the program runtime's memory
size), per operation: `int-array` of 100,000 slots 16 pages (10 B a slot), `aset` ~50 B, `.charCodeAt` ~73 B, a `cons`
~1.2 KB, a 2-element vector literal ~2.2 KB, a vector `conj` ~6–11 KB, a map `assoc` or set `conj` ~25 KB, a vector
`assoc` ~33 KB, a four-key map literal ~19 KB; loop arithmetic on locals allocates nothing. So the builder's call graph
(9,920 functions) is two int arrays, never a collection of `[op x]` vectors; `wasm-facts` writes the builder's 1.4 MB
of facts in about 5 s. `trampoline` reads each arm of a trampoline as a map (~19 KB), which `facts` prints from;
`call-graph` reads the same layouts and shadowing rule over int arrays (an arm's operand, kind and calls; the closed
operands and the buckets' homes in open-addressed int tables), because a link's nine bucketed trampolines hold
thousands of arms: MEASURED on gen-1's link (4,156,462 B, 2,263 shadowed arms over 9 bucketed trampolines) the map form
ran past 32,768 pages and the int-array form builds the graph in 661 MB (`check-fixtures` 12/12 unchanged).

## The facts (`vs.toolchain.facts`) — the stable text form `wasm-facts` writes
One fact a line, fields separated by one space, in this order. Numbers are decimal; a byte string is one field: a byte
in `0x21`–`0x7e` other than `"` and `\` as itself, any other byte as `\` and two lowercase hex digits, the empty string
as `""`.

| line | meaning |
|---|---|
| `wasm-facts 1` | the format and its version |
| `bytes <n>` | the module's size |
| `section <i> <id> <header> <start> <end>` | every section in file order: its id, the offset of its id byte, its content range |
| `custom <i> <payload-start> <end> <name>` | a custom section the reader keeps (the last of its name), by section index |
| `type <t> <hex>` | every function type, its bytes in hex (`60` · params · results) |
| `import <i> <module> <name> <desc>` | every import; `<desc>` is `func <type>` · `table <reftype-hex> <flags> <min> <max\|->` · `memory <flags> <min> <max\|->` · `global <valtype-hex> <mut>` · `tag <attribute> <type>` |
| `func <f> import <type> <nparams>` | every imported function |
| `func <f> def <type> <nparams> <entry> <body-start> <body-end> <code-start>` | every defined function: its code entry (the size LEB), its body, its first instruction past the locals |
| `export <i> <name> <kind> <index> <entry-start> <entry-end>` | every export |
| `start <f>` / `start none` | the start function |
| `global <g> <start> <end> <hex>` | every global's entry (valtype · mutability · init expression) |
| `global-funcs <f>…` | the functions global inits name (`ref.func`), in order |
| `elem-funcs <f>…` | the functions element segments name, in order |
| `name <f> <name>` | the name section's function names, by index |
| `vs-call <i> <t> <arity> <funcidx> <row-start> <row-end> <name>` | the `vs-calls` section's rows |
| `walk <f> ok\|bad <op>:<target>…` | every defined function's walk: `ok` when it reaches the body's closing `end`; each call as its opcode in hex (`10` call, `12` return_call, `d2` ref.func) and target |
| `tramp <f> linear\|bucketed groups <n> arms <n> live <n> shadowed <n> tail <offset> pre <op>:<target>…` | every trampoline |
| `arm <f> <group> <i> const\|global <operand> ret\|throw\|remap <target\|-> <op>:<target>…` | every arm of a trampoline, by bucket |
| `graph <f> <op>:<target>…` | a trampoline's edges in the call graph (a function that is none has its `walk` edges) |
| `graph-bad <f>…` | the functions whose walk failed |
| `discount shadowed <n> tramps <n> bucketed <n>` | the arms the discount left out, the trampolines, those bucketed |
| `root <f> export <name>` / `start` / `element-segment` / `global-init` | the module's roots, in the order `roots` finds them, each with its first reason |
| `reach <f> <parent\|->` | every reachable function by index, with its breadth-first parent (`-` for a root) |
| `reached <n> of <functions>` | the reachable count |

## The fixtures (`fixtures/`)
Each `<fixture>.wasm` has its expected facts `<fixture>.facts`; `tiny.wasm` also has `tiny.tramps.facts`, its facts with
the trampolines taken from `tiny.tramps` instead of the name section. The corpus: the committed builder and core
(`valuescript.wasm`, `valuescript-core.wasm`), the frozen pair (`vs1_node.wasm`), `kernel.wasm` and `runtime.wasm`
(the bake's inputs), four compiled programs (`hello.wasm` = `(println "hello")`, and three suite files'), one record
module of a `compile pair` (`clojure_string_test.m38.wasm`), and `tiny.wasm`, assembled from `tiny.wat` with wabt:
every reader path no real module reaches (the list is at the head of `tiny.wat`).

The expected facts were first written by an independent reader, `vs/scripts/the-link/wasmlite.py`; this reader
reproduces them byte for byte on every fixture.

## The bake (`bake-cut`)
`vs/toolchain/bake-cut <out.wasm> <manifest.json>` (paths relative to `vs/`) cuts the template every landing starts from:
the frozen pair (`src/vs/kernel/wasm/vs1_node.wasm` and its manifest), `kernel.wasm`, `runtime.wasm`, `leg-names.json`,
`ground.json`, the six hand-written WATs, the corpus sources the def-literal rows come from, and `core_vars.vs` +
`intern.vs` (the core-name roster). It writes `<out>.wasm`, `<out>.names`, `<out>.symtab` (the VSYMSEAL sidecar) and the
manifest, for the flags of record (`--host-trap-stubs --own-memory --named-traps --closures-clo-remove --slab-io-map-arms
--slab-io-map-remove --gap-throws`); that configuration is the only one it cuts.

**The cut's inputs.** The cut's code is the frozen pair's: its analyzer reads a bare name as core by the roster, and its
emitter lowers a primitive by the name its key strings spell. The pair is a committed input spelled under the
corpus's names, so the cut compiles the corpus itself from the same sources every build reads.

**The input contract.** The six kernel modules' wasm-DSL ports (`src/vs/kernel/wasm/{boot,slab_io,vars,program_runtime,
interpreter,closures}.vs`, VS-DSL phase 2) are the editable sources. A `.vs` program runs no assembler, so `bake-cut`
writes each port's WAT first (`dsl-emit`: vs-to-wat through transpile's fragment seam, one window of defns per process) and
assembles it with wabt 1.0.39 (`wat2wasm --enable-threads --enable-exceptions`); the baker reads the modules. Before the
modules, it checks that `program_runtime.vs`'s generated NODE section is what `vs.kernel.wasm.node-shapes` makes of
`kernel_collections.vs`'s shape table today (`wat-port.vs generated`). The manifest's `gen` hashes the ports. The
hand-written WATs they were ported from stay in the tree as the reference `scripts/dsl-port-gate` holds each port to
(byte-identical assembled modules) and the W4 round trip reads (`wat-roundtrip`); they are no longer the cut's input.

**The steps.** A program's slab is 2 GiB and nothing is reclaimed, so the bake runs as processes: `bake bodies`
rewrites every body of the cut (the member redirects, the raw-use repair, the index maps) and ends at ~20,000 of 32,768
pages; `bake emit` re-plans (~12,000 pages), reads those bodies and writes the module and its names; `sha256` hashes the
cut and each of the nine inputs the manifest names, one process each (the tool hashes one file);
`bake seal` reads the cut, the pair's manifest and the hashes and writes the sealed table and the manifest. On the
committed tree the four steps take 1 min 19 s.

**The census.** `bake bodies` first walks every body of the pair with an abstract stack: each closure a `u.C<k>` call mints is a marker that rides the stack, the locals
and a block's one result, and is reported where it is consumed — handed to a host import (a handoff, unless the import
is resolved in-module before the closure legs or the callee name is an early member arm of its `u.f<n>` leg) or
returned (RESULT-ABI). It prints its report lines (the `[p23-bake]` lines `bake-cut` surfaces) and
**refuses** when a RESULT-ABI member has no row in `result-abi-dispositions`: the refusal's lines name every such member
(printed whole — a trip shows only its message's first 133 bytes), then the bake trips. No byte of the cut depends on
it, so `bake emit` skips it. The walk keeps its stack, block snapshots and marker locals in one int array. A cid prints
as its first eight UTF-16 units. The reader refuses an import that is neither a function nor the
memory (`import kind <k> unsupported here`).

**What the bake learned about the compiled path** (each measured by a program of its own): a list node seals its value with a sha256 and refuses a string past 8,192 B, and a kernel list stops
growing past ~1 GB of slab, so bodies ride arrays; a `(:k m)` lookup costs ~700 B and `nth` ~370 B, so the hot loops
read int-arrays; a defn past six parameters, an `if` joining an f64-typed arithmetic result with an integer literal,
and `or` as a `cond` test over numeric branches compile to invalid wasm (wasmtime refuses the module, never silently);
a `let` binding that is `nil` or a raw loop integer, returned from a `cond`, comes back as a block's address.


## Landing and the declared list (gate 12)
A landing (vs/docs/build.md, "Landing a new artifact") produces and re-proves the nine files it copies into
`src/vs/kernel/wasm/` — the by-form build over the merged tree (`records.py linkstream`, the link's passes over the
template cut, the core derived from the builder), never a chain run. One tracked file moves with them: `vs/.unresolved-callees`, the call sites the
landed builder binds to a name-throwing stub, each with a class. Gate 12 (`scripts/check-unresolved-callees`, `unresolved.vs`)
reads that list against the COMMITTED builder, so (1) it goes STALE the moment a landed builder carries a defn the list names as
TREE — today `vs.core/struct-get-arm` — and (2) it fails on any NEW stub name a landed build introduces. That is the gate
working, and the landing / integration commit therefore edits `vs/.unresolved-callees` in the same change: delete the lines the
gate reads STALE, add a line (class + reason) only for a name the new corpus legitimately leaves to a stub, and run
`bash vs/scripts/check-unresolved-callees` on the landed tree before committing, and `VALUESCRIPT_PATH=<the landed builder> bash vs/test/silent-link/run`
(the link's own harness: red by design on a builder that predates the check, 6/17; expected 17/17 on one that carries it).

## THE LINK's file tools
THE LINK's file tools, `.vs` programs, file in, file out, each run compiled
(`vs/bin/vs compile <tool>.vs`, then `wasmtime run … --dir <d>::/ <tool>.wasm <args>`, every path inside `<d>`):

| tool | arguments | what it prints / writes |
|---|---|---|
| `merge2` | `<out-dir> <window-dir>…` | one record stream from completed windows: `<out-dir>/all.rec` and the re-numbered `m<k>.wasm`, an invalid module written empty; a window with no `p.rec` refused |
| `validate` | `<module.wasm>…` | each module's verdict, `<path> 0` or `<path> 1 <reason>` — `wasm-validate --enable-all`'s |
| `kept` | `<stream-dir>` | the records whose module is empty or missing — the members the link keeps from the template — and `KEPT <n> of <records>` |
| `streamdiff` | `<streamA> <streamB>` | the record counts, then name, leaf-list and code differences (each module's code as `wasm-objdump -d` prints it, an `i32.const` naming one of the record's own leaves read as the leaf's bytes) |
| `scan-leaflike` | `<stream-dir> <repo>` | the leaf-like constants no leaf table holds, and the leaves at an integer literal of the corpus under `<repo>/vs/src/vs` (the repo is given, not found through git) |
| `dropdel` | `<template.wasm> <stream-dir> <repo> [--force-drop <names>]` · `--verify <template.wasm> <linked.wasm> <stream-dir> [<template-sha256> <linked-sha256>]` | the drop list `<stream-dir>/dropdel.txt` (orphaned template members whose defining form the corpus no longer has, past the guard; and RETYPED members — a template body the stream defines its name under another type, which `$lk_repoint` therefore never replaces, dropped when it holds an orphan the guard would otherwise keep, so the orphan can go with it: `# retyped <names>` in the list, the generation's def takes the name's row; and DECLARED names — `vs/.dropdel-declared`, `name  # CLASS reason`, the corpus-token guard waived for a name whose token is only a binding name, every other guard still applying); `--verify` proves the link left none reachable (exit 3: only reached members failed, appended to `dropdel-keep.txt`) — given the two files' digests (the chain hashes them with `sha256`, each in a process of its own), it does not hash them itself. The negative control dropdel.py read from `DROPDEL_FORCE_DROP` is the argument `--force-drop`. The repo is an argument (the Python defaulted to the clone) |

**merge2's out dir is the caller's.** A `.vs` program has no directory operations, so `merge2` writes `all.rec` and `m<k>.wasm` into a directory that must already exist and be empty. Who
creates it, what "empty" means and what happens when it is not are the chain drivers' to decide.

**The validator** (`vs.toolchain.validate`) gives `wasm-validate --enable-all`'s verdict (wabt 1.0.39) over the
features the toolchain's modules are built from (its doc names them, and wabt's own readings it keeps); a module using
SIMD, GC, typed function references or an object file's custom sections is refused. Compared with wasm-validate over
every fixture module, window and probe (`validate.txt`, `validate-probes.txt`), the nine committed artifacts (the
builder in 4.2 s), and 1,690 single- and multi-byte mutations of record modules and five kernel modules — no verdict
differs.

**The parity oracle** is `fixtures/linktools/` (its README): reference outputs over synthetic windows, streams,
validator cases and a pinned corpus. `bash vs/toolchain/check-linktools` compiles each tool, runs every case and
compares (`CHECK-LINKTOOLS: cases=<n> identical=<k> -> OK`).

**Memory.** A generation's stream holds thousands of records, and a tool's slab reclaims nothing, so the record
fields are int arrays (`vs.toolchain.stream`), two modules' code is compared instruction by instruction without
printing either (`vs.toolchain.code`), and the corpus lookups are a hash index or a sorted array over int arrays
(`vs.toolchain.corpus`) — never a persistent set of every literal or token, and never `compare` over bytes (a token
such as `:require` is a keyword to the runtime: below). MEASURED at generation scale (gen-1: template 2,018,299 B, a
stream of 3,464 records, 411 candidates, a 4,156,462-byte link): merge2 620 MB, dropdel 1,550 MB, `--verify` 1,846 MB
(and at the thirteen-file corpus, a 4,794,754-byte gen-1 link, `--verify` ran out of the 2 GiB slab: hashing the link
and the template in the proof costs ~1.1 GB, ~160 B a byte; handed the chain's digests it peaks at 1,030 MB, and the
drop list at 1,491 MB) —
the corpus read once, a key hashed only when its length, first and last byte match one, a record module's `$entry` type
read from its headers (not `parse`), each module read once; each byte read
(`.charCodeAt`) costs ~60 B and each `aget` ~30 B, so a pass over the corpus (2.4 MB) is ~210 MB. Not served on the
compiled path, so not used: `reduced` (core builds it with `js-obj`: `RUN-TRIP … vs.core/js-obj`) and `to-array` of a
set (`RUN-TRIP`).

**Bytes are not strings to the runtime.** The program runtime spells a symbol as the string `\x01[ns\0]name` and a
keyword as a `:`-led string of two or more bytes, so a byte string that begins that way is taken for one (MEASURED at
`9e71c7445`: `(keyword? (str ":" "ab"))` → `true`; `(compare "\u0001ab" "ab")` → `RUN-TRIP … Cannot compare`).
`str` (and `str/join`) rewrite a piece whose first byte is 0x01 — every record entry's tag is (`(str (subs b 0 6))` of
`01 00 00 00 00 2f` writes `2f 2f 2f 2f 2f`); `spit` of such a string is exact. So the tools compare bytes with
`.charCodeAt`, and merge2 writes its stream into a leaf (`__vs-rt-strleaf` / `__vs-rt-strput`), as the bake does. The
defect is the runtime's.
