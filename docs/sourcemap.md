# The source map

Every module a compile links carries its own source map, embedded: where each byte of the program's code came from
in the source, and — with `vs compile --sourcemap` — the source's text itself. No sidecar file: a module copied
anywhere still reads back to its source. This page is the format, the path a position takes from the reader to the
module, and the tools that read it back.

## What a compiled module carries

One custom section, `sourceMappingURL`, after every section the link writes. Its payload is a WebAssembly name — a
ULEB128 byte count and the bytes — holding a URL, `data:application/json;base64,<the map's JSON in base64>`: the
section a browser's developer tools read a WebAssembly module's source map from (Chrome's convention), with the map
inside the URL instead of beside the module.

The JSON is a [source map v3](https://sourcemaps.info/spec.html):

| field            | what it holds                                                                                                                                                                                                                                                                                                                                                                   |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `version`        | 3                                                                                                                                                                                                                                                                                                                                                                               |
| `file`           | none — a module's bytes never depend on the name it is written under (`vs compile p.vs -o q.wasm` and `-o r.wasm` write the same bytes); the tool's `--file` adds one                                                                                                                                                                                                           |
| `sources`        | the compiled file first, by its path from the output's directory (`p.vs`, `../src/p.vs`); then each prelude piece a mapping names — a required library by its path under `vs/` (`src/vs/wasm/parse.vs`), clojure.test's runtime (`src/vs/kernel/wasm/vs1_clojure_test.vs`), `<prelude>` for the carried namespaces' defs and the `(ns user)` the launcher adds                  |
| `sourcesContent` | with `--sourcemap` only: the compiled file's text, byte for byte, then `null` for each prelude piece; a page build (`VS_SOURCEMAP_EMBED=1`, below) every source's text, and with `VS_SOURCEMAP_HYDRATE=1` one more source, `wasm-dsl/<file>`: the functions no source covers, read back from the module as wasm DSL                                                       |
| `names`          | the macros whose expansions mapped code came from (a mapping's fifth field: the breadcrumb, below)                                                                                                                                                                                                                                                                              |
| `mappings`       | one generated line (a module has no lines); a segment's generated column is a **byte offset into the module**. Segments ascend; a four- or five-field segment says the code from its offset on came from `source:line:col` (0-based in the encoding); a one-field segment says the code from there on maps to no source (a function's prologue, the code between two functions) |
| `x_vs_funcs`     | an extension: `[funcidx, code offset, name]` for each of the program's functions (the template's are not listed) — the code offset is past the locals; the name is THE LINK's (`user/fib`, a def's qualified name; `form3`, a top-level form's module). A tool reads a mapping as _(funcidx, offset in the function)_ through it whatever bytes precede the function            |

Two tiers, as ruled:

- **the mappings** — always: every compile THE WINDOWED COMPILE or THE MINIMAL CORE links (`vs compile`, `vs run`,
  `vs eval`, `-e`, `vs test`), so a trap in any program can be read back to its line. A map that cannot be attached
  fails the compile, named; `VS_SOURCEMAP=0` attaches none. The in-process compile (an artifact with no core beside it)
  writes no windows, so its module carries no map.
- **the text** — `vs compile --sourcemap`: the compiled file's text as `sourcesContent`, so `vs detranspile` gives the
  source back. The text is the file as it was compiled, byte for byte (below, _Gaps_, on the canonical form).

The builder, the core and every generation carry no custom section (docs/abi.md, I2); only a program does.

## How a position reaches the map

| stage   | what happens                                                                                                                                                                                                                                                                                                            | where                                                                                                                                                                                           |
| ------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| read    | the reader places every collection form it reads — list, vector, map, set, and the reader macros that read as one (`'x`, `` `x ``, `~x`, `~@x`, `@x`, `^m x`, `#(…)`) — in THE SOURCE-LOCATION TABLE: line, column, end line, end column (from 1), and which file (the prelude or the source; a line is the file's own) | `reader.vs` `vs-read-form` → `attach-loc` → program-runtime `$al`                                                                                                                               |
| analyze | the analyzed node takes its form's record; a macro's expansion that the reader never placed takes the macro call's record and the macro's name                                                                                                                                                                          | `analyzer.vs` `vs-with-loc` → `rt-loc-link`; `vs-analyze-macro-call` → `rt-loc-macro`                                                                                                           |
| IR      | each IR node takes its analyzed node's record                                                                                                                                                                                                                                                                           | `ir.vs` `vs-record-ir-pos` → `__vs-srcPosSet`; read in-module by `vs-get-ir-source-positions`                                                                                                   |
| emit    | where an IR node's code begins, a mark: the module's byte length and the node's record; where it ends, a mark putting the enclosing node's record back                                                                                                                                                                  | `jit_wasm.vs` `w5-emit-typed` · `w5-emit-test` · `w5-emit-tail` · `emit-ir-node` → `rt-pos-enter` / `rt-pos-leave`                                                                              |
| module  | the module's marks appended to it as its `vs.pos` section                                                                                                                                                                                                                                                               | `boot.vs` `$e4_emit` → program-runtime `$srcflush`                                                                                                                                              |
| link    | THE LINK copies each module's functions into the program and no custom section — it re-encodes call, type and global immediates, relocates a leaf constant to its global, and turns a direct call's `i32.const <name> · call` into one `call`                                                                           | `boot.vs` `$lk_prog`, `$lk_rewrite`, `$lk_dpatch`                                                                                                                                               |
| map     | each record module's marks carried into the program by walking the module's function bodies beside the program's, instruction by instruction (never by arithmetic), and the map appended                                                                                                                                | `toolchain/attach-sourcemap.vs`, started by `vs-wasm-leg` `attach_begin` beside the link (it reads the windows' records, then waits on its stdin); `attach_end` says `go` once the link is done |

The table is an identity hash over block offsets — a form, an analyzed node and an IR node are distinct blocks — rooted
at slab-header cell 144 (`alloc.vs` and `eve.vs` leave 132..191 free). Recording is on only inside a compile verb
(`$srcbegin`, boot.vs, before the read), or after `vs.reader/rt-loc-begin` in a program that compiles in-process
(test/vs/source_loc_test.vs); otherwise `read-string` places nothing and allocates nothing for it.

**Recording never moves an emitted byte.** Nothing in the table interns a string, and the marks read the module's
byte length only. The chain holds it: gen 2 is compiled by gen 1, whose reader places nothing (the cut's emitter
neutralized its `attach-loc`), gen 3 by gen 2, which places every form — and gen 3 == gen 2, byte for byte.

**Explicit metadata wins.** The reader fills only the keys a form lacks; an explicit `^{:line n :column m}` (or
`:col`) on a form is its position, as Clojure reads it (`__vs-attachMeta` → `$atm`).

**The macro breadcrumb.** A form a macro returns is new — the reader never saw it — so it takes the position of the
macro call, and the macro's name rides with it: `(when (pos? x) (f x))` maps `(if (pos? x) (do (f x)) nil)`'s code
to the `when` form's line with `names` entry `when` as the segment's fifth field. Forms inside the expansion that the
reader did place — `(pos? x)`, `(f x)`, the call's own arguments — keep their own positions, so the mapping is as
fine as the source the user wrote. It is carried in both tiers: the marks hold the name, so the mappings-only map has
it. An inlined call is a breadcrumb too: THE INLINER (program-runtime, `$il_call`) replaces a call to a small defn of
the same namespace with a copy of its body, and the copy takes the call's position with the callee's name
(`$srcinl`) — so a trap inside it reads `t.vs:6:5 · user/step · in user/divide`, where the call was written.

### The `vs.pos` section

A record module's (`m<k>.wasm`, beside `p.rec` in a `compile pair` window) — never a program's. Every integer an
unsigned LEB128:

```
version (1) · files (2) · the prelude's name (a byte count, the bytes; empty when there is none) · the source's name
n · n marks, each: byte offset in this module · file + 1 (0: no source from here on; 1 the prelude; 2 the source)
                   · line · column · end line · end column · the macro's name (empty when none)
```

A line of the prelude is the prelude's own; the launcher writes the prelude's pieces beside it (`pre.map`, a line
`<first line>\t<label>` a piece), and attach-sourcemap reads a prelude line through them.

## Reading it back: `vs detranspile`

```
vs detranspile p.wasm                 # the source's text (a --sourcemap compile), to stdout
vs detranspile p.wasm -o back/p.vs    # ... to a file
vs detranspile p.wasm --map           # the map's JSON
vs detranspile p.wasm --mappings      # one mapping a line: <module offset> <funcidx>+<offset> <source>:<line>:<col>[ <macro>]
vs detranspile foreign.wasm           # a module with no embedded text: wasm DSL (wasm2wat on PATH); --dsl forces it
```

A module with no map is refused for `--map` / `--mappings` (exit 1, named); a module whose map embeds no text — or
any module, with `--dsl` — reads back as wasm DSL (below, _A module that embeds no text_).

**The round trip.** `vs compile --sourcemap p.vs -o p.wasm`, then `vs detranspile p.wasm -o back/p.vs`, then
`vs compile --sourcemap back/p.vs -o back/p.wasm`: `back/p.wasm` is `p.wasm`, byte for byte — the compile is
deterministic, the text is the same bytes, and the map names the source by its path from the output's directory.
MEASURED (2026-10-05, 8:37 PM ET, builder `6f6fe8c7`): an 11-line `p.vs` (two defns, a `when`) compiles to 164,558 B,
sha256 `89cf43d7…f43a3`; `vs detranspile` gives `p.vs` back byte for byte; its compile is the same 164,558 B, the same
sha256. The output's own name is in no byte: `vs compile p.vs -o q.wasm` and `-o r.wasm` write the same module. Its mappings resolve every form to its line and column — `(- n 2)` at `p.vs:4:27`, the `when` expansion at
`p.vs:7:3` with `names` entry `when`.

## A trap's frames in the source

`vs run`, `vs eval` and `-e` stream the program's stderr as it writes it and keep a copy; when the program traps, the
frames of wasmtime's backtrace are printed again after it, read through the program's map (toolchain/detranspile.vs
`--trace`, its names through `<stem>.names`):

```
vs: the trap's frames in the source:
  0: - · program/prog:vs.core/rt-trap
  1: - · vs.core/prog--quot--2
  2: t.vs:6:5 · user/step · in user/divide
  3: t.vs:7:5 · user/step
  …
  7: t.vs:10:10 · form3
  8: - · _start
```

`-` is code the map does not cover — the core's own functions, the driver. A frame's offset is the instruction
wasmtime reports for it (the trap's, else the call's), and the mapping that covers it is the last one at or before it.

## DWARF: `vs dwarf`

```
vs dwarf p.wasm                 # p.dwarf.wasm: the module, identical, with .debug_abbrev · .debug_info · .debug_line
vs dwarf p.wasm -o q.wasm --comp-dir /src/project
```

Derived from the map, a post-pass (toolchain/dwarf.vs): one compile unit, a `DW_TAG_subprogram` per program function
(its name, its code's range, its first mapped line), and one line-table sequence with a row per mapping — DWARF 4,
addresses relative to the Code section's contents, as WebAssembly DWARF puts them. It carries what the map carries:
breakpoints by line and the source listing, never variables (the map has none). A module with no map, or one with
DWARF already, is refused.

## In a browser: Chrome

Chrome reads a WebAssembly module's source map from its `sourceMappingURL` section and its DWARF from `.debug_*`
sections. MEASURED (2026-10-05, headless Chromium 141 — Playwright's chromium-1194 — on the 11-line `p.vs` above): V8
over the DevTools protocol, and DevTools itself — the front end Chromium bundles (`/devtools/inspector.html`), opened
against the page and asked, through its own modules, what its Sources panel holds:

| module                                                             | V8's `Debugger.scriptParsed`                                                                                       | DevTools' Sources panel                                                                                                                                                                                                                             |
| ------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `p.wasm`, `--sourcemap`                                            | `debugSymbols: [{type: SourceMap, externalURL: data:application/json;base64,…}]`, `sourceMapURL` the same data URL | `wasm › p.vs` in the navigator, its text the embedded text; a breakpoint on line 2 is set at byte 119218 (DevTools' own `uiLocationToRawLocations`); `_start` pauses there, in `$func5032` (`user/fib`), and DevTools shows the pause at `p.vs:2:3` |
| `p.wasm`, the default (mappings only)                              | the same; the map has no `sourcesContent`                                                                          | `wasm › p.vs` listed, the breakpoint and the pause the same (byte 119218, `p.vs:2:3`); the file's text "Could not load content" — `p.vs` resolves against the module's `wasm://wasm/` URL, which nothing serves                                     |
| `p.dwarf.wasm` (`vs dwarf`)                                        | `debugSymbols: [{type: SourceMap, …}, {type: EmbeddedDWARF}]`                                                      | as `p.wasm`: DevTools reads the map. `llvm-dwarfdump --verify`: no errors; the line table is the map's 25 rows                                                                                                                                      |
| `p.dwarf.wasm` without its `sourceMappingURL` section (DWARF only) | `debugSymbols: [{type: EmbeddedDWARF}]`                                                                            | the module's disassembly, no `p.vs`: DevTools shows DWARF through the C/C++ DevTools Support (DWARF) extension, which the headless run does not have                                                                                                |

So source mapping works in DevTools itself, at both tiers. `vs dwarf`'s DWARF is valid and V8 hands it to DevTools;
showing it in the Sources panel takes that extension (the gap below).

## A page build in DevTools

A program a page runs (aegis's chat client, any `--page` of atom.broker's `scripts/deploy-app`) is debugged in the
browser it runs in, with nothing served beside it: DevTools resolves a map's `sources` against the module's
`wasm://wasm/<hash>` URL, which nothing serves, so a source without text in the map shows "Could not load content".
MEASURED before (2026-12-05, aegis's client.wasm, 43,226 functions, 8,997,600 B linked): it carried no map at all —
the link over the served eve stream ran with `VS_SOURCEMAP=0` — and the tool as it was, run over the same link, mapped
74 functions (a 750,773 B map, no text): only the program's own windows were walked.

A page build is `vs compile --debug --sourcemap` with two switches (atom.broker's `build_client.py` and `deploy-app`
set both; `VS_SOURCEMAP_EMBED=0` / `VS_SOURCEMAP_HYDRATE=0` turn either off), and plain `vs compile`
keeps its default:

| switch                  | what the map gains                                                                                                                                                                                                                                                                                                                                                                                                           |
| ----------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `--debug`               | the module's `name` section: DevTools' call stack names every frame (`vs.core/prog--mapv`, `devtools-sm/tick`)                                                                                                                                                                                                                                                                                                               |
| `--sourcemap`           | the compiled file's own text (the switch's ordinary meaning, above) |
| `VS_SOURCEMAP_EMBED=1`  | `--embed`: every other source's text (a prelude piece as the prelude holds it, a library or core file by its path under the tree), and `--records`: the functions no window's marks cover — the template's (vs.core, the reader, the kernel ports) and THE SERVED STREAM's (eve's) — walked against the records tree they were linked from (`records/<ns>/<def>/`), a record with no `pos` mapped at its function's entry |
| `VS_SOURCEMAP_HYDRATE=1` | the functions still with no source read back from the module itself as wasm DSL (below): one more source, `wasm-dsl/<file>`                                                                                                                                                                                                                                                                                                 |

`VS_SOURCEMAP_RECORDS=1` / `=0` turns the records pass on or off by itself.

**Hydration: the functions no source covers, read from the module.** The tool's first pass writes those functions —
THE LINK's dropped members (`unreachable · end`) left out — as window modules of 400 (`--unmapped <dir>`: each window
its functions, their types, the memories, tables and globals, and every callee outside it an import named by its
label); `vs compile` reads each back (`wasm2wat --enable-all --no-check --generate-names --fold-exprs`, then
toolchain/detranspile-wasm.vs `hydrate` — vs.wasm.parse/wat->vs-hydrate, the faithful best-effort reading, a `defn` a
function, its locals' `let` on a line and each statement a line under it), VS_COMPILE_JOBS windows at a time; a
second pass of the tool (`--hydrated <dir>`) adds the text as one source and maps each `defn`'s head to the function's
entry and each body line to the instruction its WAT statement starts at, when the reading kept one form a statement
(the index's instruction count agrees with the body's), else the head alone. A window that does not read adds nothing.

Where it runs was decided by measurement: at build time, in the module. Chrome's DevTools fetches a source map's
resources itself, through the DevTools protocol (`Network.loadNetworkResource`), not through the page, so a page's
service worker cannot answer for a source. MEASURED (2026-12-05, headless Chromium of Playwright's chromium-1243, a page
whose service worker answers `/hyd/a.vs`): the page's own `fetch` of it was answered by the service worker;
`Network.loadNetworkResource` of the same URL went past it to the server (`404`, `net::ERR_HTTP_RESPONSE_CODE_FAILURE`).
And a deployed map's sources resolve against the module's `wasm://wasm/` URL, which nothing serves. Text built into the map is the one place DevTools reads it from with no server, no extension
and no page code.

MEASURED (2026-12-05, aegis's client.wasm as above; the box shared with a kernel build, load ~7 on 4 cores):

|                                         | before        | `--embed --records` | and hydrated                           |
| --------------------------------------- | ------------- | ------------------- | -------------------------------------- |
| functions mapped (of 14,002 THE LINK kept) | 74          | 4,007 (from source) | 13,999: 4,007 source, 9,992 wasm DSL   |
| sources with text                       | 0             | 57 of 57            | 58 of 58                               |
| mappings                                | —             | 86,634              | 189,536                                |
| map (JSON)                              | 750,773 B     | 3,417,647 B         | 18,181,255 B (13,698,606 B DSL text)   |
| module · gzip -9                        | 8,997,600 · 1,493,640 B | 13,554,519 · 2,850,201 B | 33,239,331 · 4,957,546 B |
| the tool                                | —             | 59 s (records 20.5 s) | + 25 windows read back: 75 s + 679 s, two at a time; second pass 140 s |

Of the 9,992 functions read back: 2,927 top-level forms (`form<k>`, the template's and the served stream's), 2,409
unnamed (the kernel's and THE LINK's), 1,856 `ROW`, 803 `program/…`, and the library namespaces compiled in THE
SESSION for this program whose window modules carry no position marks and whose defs the records tree does not hold
(201 `vs.cap/…`, 73 `vs.host.wasi/…`, 51 `eve.aegis.regions/…`, and fewer of each other). 9,700 of them map a body form
a line.

**What maps to no line.** Three functions, each past what one reading holds (a body over 65,536 B, or nested over 64
deep), are counted and left out — on aegis's client THE LINK's `invoke/d1` (371,227 B), `invoke/d2` (37,129 B) and
`_start` (238,844 B); DevTools shows their disassembly. THE LINK's 29,224 dropped members are `unreachable` and never
run.

Pinned by test/hosts/browser/devtools_sourcemap_test.py: progs/devtools_sm.vs compiled as a page build, run on the
page's thread, driven over the DevTools protocol in headless Chromium — every source has its text; breakpoints at the
map's offsets for a line of the program, of vs.core (`mapv`) and of eve (`crc32-portable`, crc32.cljc) are hit and map
back to their lines; a breakpoint on a hydrated body line is hit where V8 resolves it (the next breakable instruction
when the line's code opens with a `block`) and maps back to that line; the paused call stack names its functions.

## A module that embeds no text: wasm DSL

`vs detranspile` of a module whose map embeds no text — or of any module with `--dsl`, a foreign compiler's too —
reads it back as wasm DSL: `wasm2wat --generate-names --fold-exprs` (wabt, on PATH) of the module, lifted by
`vs.wasm.parse/wat->vs` (toolchain/detranspile-wasm.vs) into one `(wasm/module …)`, a form a paragraph. The reader
was hardened for it:

| defect, before                                                                                                                            | now                                                                                                                                                                                                                                                                                                                                 |
| ----------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| a form the reader did not know threw (`wat->vs: unhandled body form`, `… does not count: call`, an import or global kind it did not read) | in the best-effort reading (`wat->vs` given `{:best-effort? true}`, `vs detranspile`'s), the instruction, the sequence, the func or the module field stays where it was as `(unknown-op "<its WAT>")`; vs2wat writes that text back. `wat->vs` without it and the faithful ingest (`wat->vs-raw`, the kernel ports) still refuse it |
| `(result T1 T2)` read as `T1` — a multi-value result's other types dropped (funcs, types, imports, blocks)                                | `{:return [T1 T2]}` / `:- [T1 T2]`, the body's last values as `(wasm/values …)`; vs2wat writes `(result T1 T2)` and the values with no drop. A multi-value operand (`(i32.add (call $two))`) stays as `(unknown-op …)`                                                                                                              |
| `(data …)` dropped — a C module's `.rodata` / `.data` gone                                                                                | `(wasm/data name? {:memory m :offset <expr>}? "bytes"…)`, active or passive, the strings as written; vs2wat writes `(data …)`                                                                                                                                                                                                       |
| `(start $f)` dropped                                                                                                                      | `(wasm/start f)`; vs2wat writes `(start $f)`                                                                                                                                                                                                                                                                                        |
| a module past one process's slab (tree-sitter.wasm, 205 KB → 3.7 MB of WAT) ran out of memory                                             | past `VS_DETRANSPILE_WINDOW` bytes it is read in windows, one process each: the fields once, then the funcs — lifted, else read without the lift's post-passes, else kept as their WAT                                                                                                                                              |
| a module without a name section (`call 1`, `global.set 0`) did not read                                                                   | `--generate-names` names every function, global, type, label and local; the lifted reading renames the synthesized `p<N>` / `l<N>` / `B<N>` to short names                                                                                                                                                                          |

Pinned by `test/vs/wasm/phase_w4_roundtrip_test.vs` (`g-dt-*`: both directions, the four checks of P1's fixtures)
and `test/vs/wasm/detranspile_foreign_test.vs` (clang 18's `fib.wasm`, `test/vs/wasm/foreign/`).

## Gaps

- **The canonical text.** The ruling is that the embedded text be `vsfmt`-canonicalized. `vs.vsfmt` (and the
  `vs.cst` grammar it walks) are JS-era sources: compiled hostless, `vs.vsfmt/format-string` stops at its first
  `js/` call (`RUN-TRIP form 30 js/Object.create`; the two files hold 115 `js/` sites). Until they are ported, the
  embedded text is the file as compiled — which is also what the mappings' lines and columns index, so nothing maps
  into a reformatted text.
- **The cost of the post-link writer.** The map is attached by a process of its own (the prompt's post-link writer),
  started beside THE LINK: it finds itself in the tool cache, starts, and reads the windows' records and modules while
  the link runs (~120 ms here), then waits on its stdin; once the link is done only what it does with the linked
  module follows it — the code section read, the walk, the write (~35 ms on `nqueen.vs`; the tool's start alone is
  ~44 ms). MEASURED (2026-10-05, idle box, `test/up1-conformance/perf/perf-check` gate tier, interleaved runs; each
  figure a `vs compile`, the median of three, ms):

  |             | base 54bb8b91         | the attach after the link | `VS_SOURCEMAP=0` | the attach beside the link |
  | ----------- | --------------------- | ------------------------- | ---------------- | -------------------------- |
  | `hello.vs`  | 817 · 870 · 883 · 885 | 913 · 1027                | 853              | 853 · 865 · 921            |
  | `nqueen.vs` | 842 · 882 · 907 · 910 | 1005 · 1139               | 891              | 925 · 927 · 937            |

  Beside the link the map costs nothing measurable on `hello.vs` and ~3–5% on `nqueen.vs`. The gate's own verdict on
  this box is red for base 54bb8b91 too: its compiles run ~50% over `HIGH_WATER.json`'s banked 579 / 603 ms (an
  older artifact's figures). Writing the mappings inside THE LINK, which already walks every instruction it copies,
  would remove the rest — a kernel change this work did not make.
- **Nodes a kernel pre-pass rebuilds.** Besides the inliner's copies (mapped, above), the link posture's pre-pass
  builds nodes of its own — hoisted literals, boxed captures (`$clobox`'s `$sv_walk` / `$cb_walk`); their code maps to
  the nearest enclosing form that has a record.
- **The in-process compile** (an artifact with no core beside it) writes no windows, so its module carries no map.
- **A multi-value operand** (`(i32.add (call $two))`, two values one instruction's operands) reads back as
  `(unknown-op …)`; the DSL has no form for it.
- **The lifted reading's memory.** Every intermediate form of its fixpoint is kept until the process exits: a window
  holding a large function runs out of slab, and its functions fall back to the plain reading, then to their WAT.
  MEASURED (2026-10-05, 9:18 PM ET): tree-sitter.wasm (205 KB, 277 functions, 3.7 MB of WAT) reads back whole in
  272 s, 46 windows four at a time — 273 functions as `defn`s, 4 kept as their WAT: `$ts_query_new` (212,500 B of
  WAT), `$ts_query__parse_pattern`, `$ts_parser_parse_wasm` (839,621 B) and `$ts_tree_get_changed_ranges_wasm`. The
  lift's hunger is per function, not per window: alone, `$stack_node_add_link` (22,998 B of WAT) peaks at 1.93 GB
  resident and lifts; `$ts_parser__do_all_potential_reductions` (30,980 B) reaches 2.02 GB and does not. In four
  windows (funcs 62–64, 135–141, 256–257, 258–276) that end of the slab shows as a trap, not as the runtime's
  "out of memory": `unreachable` in `nth` under the lift's `count-reads`, or
  `memory fault at wasm address 0xfff10000 in linear memory of size 0x7ff10000` inside the kernel. The fallback is the
  same.
- **DWARF in DevTools' Sources panel** needs the C/C++ DevTools Support (DWARF) extension; without it DevTools shows
  a DWARF-only module's disassembly (measured above) — with the map beside the DWARF, as `vs dwarf` leaves it,
  DevTools reads the map.
- **The default tier's text in DevTools.** A map without `sourcesContent` names `p.vs`, which DevTools resolves
  against the module's `wasm://wasm/` URL: it lists the file, sets a breakpoint by line and shows a pause at its line,
  and has no text to show ("Could not load content"). `--sourcemap` embeds the compiled file's text; a page build
  (`--sourcemap` with `VS_SOURCEMAP_EMBED=1`) every source's (§"A page build in DevTools").
- **A page build's price.** Hydration reads every window back in a process of its own (on aegis's client: 25 windows,
  12 s to 170 s each, 754 s two at a time on a shared box) and runs the tool a second time (140 s; its JSON writer
  alone 41 s over the 13.7 MB of read-back text), which repeats the first pass's walks; the module grows 3.7 times
  (1.49 MB to 4.96 MB gzipped). A hydrated function is named by THE LINK's label, else `f<index>`; its locals and
  callees keep wasm2wat's generated names.
