# The kernel's import DAG

The template cut is baked from modules that each declare what they need as wasm imports: the kernel's two modules
built from `.vs`, the six hand-written WATs and the frozen pair. `bake.vs` resolves every import by its namespace to
one provider (`resolve-one`), and the providers stack in layers — the memory, `kernel.wasm`, `runtime.wasm`, the five
kernel WATs, the corpus, and `boot.wat`, the driver — each importing from the ones below it. This page states the rule,
the edges measured from the tree, the upward imports the tree keeps, and the toolchain features every module stays
within. `scripts/check-import-dag` enforces all four, and `scripts/gate-battery` runs it.

## The layers

```
the memory ← kernel.wasm ← runtime.wasm ← the kernel WATs ← the corpus ← the driver
```

`A ← B` reads _B imports from A_. A module imports from the layers below it; the five kernel WATs also import from each
other, because the bake links them as one unit. An import that resolves above its importer's layer — or, below layer 3,
into its own — is **upward**.

| layer | modules                                                                                                    | what they import                                                                                                                                                                                                                                                                                                                           | how the bake resolves it                                                                                                                                                |
| ----: | ---------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
|     0 | the memory                                                                                                 | — (`env.memory` is what every module imports)                                                                                                                                                                                                                                                                                              | the cut defines the memory itself, so no artifact imports one                                                                                                           |
|     1 | `kernel.wasm`, built from the kernel's `.vs` sources by `scripts/kernel-rebuild`                           | the memory, and no function                                                                                                                                                                                                                                                                                                                | `load-inputs` refuses a `kernel.wasm` with a function import                                                                                                            |
|     2 | `runtime.wasm`, committed                                                                                  | `kernel.wasm`'s functions, under the kernel's `.vs` module names (`alloc`, `atom`, …); `host.*` functions                                                                                                                                                                                                                                  | `plan-closures-linked` resolves each by its name alone, against `kernel.wasm`'s exports, and refuses a body of the cut that reaches a `host.*`                          |
|     3 | the kernel WATs: `slab-io` `vars` `program-runtime` `closures` (`.wat`), assembled by `toolchain/bake-cut` | layers 0–2; each other, through `program` `vars` `closures` (`slab-io` has no namespace, so nothing imports it); WASI; `bake.*`, a bake-time constant — an interned name's offset, no code. No function of the corpus: the closure chains are `closures.wat`'s dispatch table, and `core.vs` members are reached as values by name (below) | `resolve-one`; a namespace it does not know is a link error                                                                                                             |
|     4 | the corpus — the ten `.vs` files; in the cut, the frozen pair `vs1_node.wasm`                              | the memory, and the pair's host legs (`u.*` `h.*` `k.*`; `r` is the fourth leg module)                                                                                                                                                                                                                                                     | `map-vs1-func`, through `leg-names.json` and `ground.json`: a layer 1–3 body, a synthesized dispatcher, or a named trap stub                                            |
|     5 | the driver: `boot.wat` (`_start` and `core-main`), assembled by `toolchain/bake-cut` with the five         | layers 0–4: `kernel.*`, `program.*`, WASI, and `compiler.*` — the reader, analyzer, IR, emitter and runtime-ABI members whose stages the `compile` verb drives                                                                                                                                                                             | `resolve-one`; nothing imports `boot.wat` — it has no namespace, and every host leg of the pair grounds into `program-runtime` (`ground.json`'s targets), never into it |

The rule as first written — _memory ← kernel.wasm ← six modules ← corpus_ — leaves out `runtime.wasm` and puts `boot`
among the kernel. The measurement puts `runtime.wasm` between `kernel.wasm` and the kernel WATs (it imports from the
one, and their `runtime.*` imports resolve to it), and `boot` above the corpus: it calls the compiler's stages by name
and nothing calls it, so it is the driver, not a kernel module — its `compiler.*` imports point down.

## The measured edges

Read from the modules' bytes — the six WATs as `wat2wasm` 1.0.39 assembles them under bake-cut's flags, the rest as
committed — and each import resolved to the export that provides it, the way the bake resolves it. The last column is
the direction and the provider's layer: `↓` below, `→` the same layer, `↑` above; `host` is WASI or a host import,
`const` a bake-time constant. The block is `scripts/check-import-dag --table`, and the gate fails when the page
differs from it; after an edge changes, `--write-doc` rewrites the block.

<!-- check-import-dag --table: begin -->

| layer | module                | namespace                                                  | resolves to                                                              |       |
| ----: | --------------------- | ---------------------------------------------------------- | ------------------------------------------------------------------------ | ----- |
|     1 | `kernel.wasm`         | `env`                                                      | the memory                                                               | ↓ 0   |
|     2 | `runtime.wasm`        | `env`                                                      | the memory                                                               | ↓ 0   |
|     2 | `runtime.wasm`        | `alloc` `atom` `eve` `hamt` `kernel` `list` `string` `vec` | `kernel.wasm`, by name                                                   | ↓ 1   |
|     2 | `runtime.wasm`        | `host`                                                     | the host: no body of the cut may reach it                                | host  |
|     3 | `slab-io.wat`         | `env`                                                      | the memory                                                               | ↓ 0   |
|     3 | `slab-io.wat`         | `kernel`                                                   | `kernel.wasm`                                                            | ↓ 1   |
|     3 | `vars.wat`            | `env`                                                      | the memory                                                               | ↓ 0   |
|     3 | `vars.wat`            | `kernel`                                                   | `kernel.wasm`                                                            | ↓ 1   |
|     3 | `vars.wat`            | `runtime`                                                  | `runtime.wasm`                                                           | ↓ 2   |
|     3 | `vars.wat`            | `closures`                                                 | `closures.wat`                                                           | → 3   |
|     3 | `vars.wat`            | `program`                                                  | `program-runtime.wat`                                                    | → 3   |
|     3 | `program-runtime.wat` | `env`                                                      | the memory                                                               | ↓ 0   |
|     3 | `program-runtime.wat` | `kernel`                                                   | `kernel.wasm`                                                            | ↓ 1   |
|     3 | `program-runtime.wat` | `runtime`                                                  | `runtime.wasm`                                                           | ↓ 2   |
|     3 | `program-runtime.wat` | `closures`                                                 | `closures.wat`                                                           | → 3   |
|     3 | `program-runtime.wat` | `vars`                                                     | `vars.wat`                                                               | → 3   |
|     3 | `program-runtime.wat` | `wasi_snapshot_preview1`                                   | WASI                                                                     | host  |
|     3 | `program-runtime.wat` | `bake`                                                     | bake-time constants: interned names' offsets                             | const |
|     3 | `closures.wat`        | `env`                                                      | the memory                                                               | ↓ 0   |
|     3 | `closures.wat`        | `kernel`                                                   | `kernel.wasm`                                                            | ↓ 1   |
|     3 | `mesh.wat`            | `env`                                                      | the memory                                                               | ↓ 0   |
|     3 | `mesh.wat`            | `kernel`                                                   | `kernel.wasm`                                                            | ↓ 1   |
|     3 | `mesh.wat`            | `program`                                                  | `program-runtime.wat`                                                    | → 3   |
|     3 | `mesh.wat`            | `link` `program`                                           | link stubs: bodies the bake synthesizes, THE LINK writes the mesh link's | const |
|     5 | `boot.wat`            | `env`                                                      | the memory                                                               | ↓ 0   |
|     5 | `boot.wat`            | `kernel`                                                   | `kernel.wasm`                                                            | ↓ 1   |
|     5 | `boot.wat`            | `runtime`                                                  | `runtime.wasm`                                                           | ↓ 2   |
|     5 | `boot.wat`            | `program`                                                  | `program-runtime.wat`                                                    | ↓ 3   |
|     5 | `boot.wat`            | `vars`                                                     | `vars.wat`                                                               | ↓ 3   |
|     5 | `boot.wat`            | `compiler`                                                 | corpus members, by name                                                  | ↓ 4   |
|     5 | `boot.wat`            | `wasi_snapshot_preview1`                                   | WASI                                                                     | host  |
|     5 | `boot.wat`            | `bake`                                                     | bake-time constants: interned names' offsets                             | const |

The upward imports (0): none — no kernel WAT imports from the corpus, and `vs/.import-dag-upcalls` keeps no line.

Inside layer 3: `vars` → `closures`, `program-runtime` · `program-runtime` → `closures`, `vars` · `mesh` → `program-runtime` — both ways: `program-runtime` ↔ `vars` · imported by none: `slab-io`, `mesh`.

<!-- check-import-dag --table: end -->

The pair stands for the corpus. A generation's own records are linked by THE LINK over the cut's symbol table — each
import becomes a member, a closure, an override, a runtime leg or a named trap stub (`docs/architecture.md`) — and
reading them needs a compile, which this gate does not run.

## The upward imports

None: no kernel WAT imports from the corpus, and `vs/.import-dag-upcalls` keeps no line. The six the tree kept last
went in the defect sweep of 2026-10-04 (below, "What was removed").

The list stays the gate's mechanism. An upcall the kernel must make is one line of `vs/.import-dag-upcalls` —
`<module> <namespace>.<name>` and the reason. The gate holds the list to the tree:

- an upward import not on the list fails (`UPWARD`): a new name, a new namespace, or a module that made none starting to;
- a listed upcall the tree no longer makes fails (`STALE`) until its line is removed;
- a listed line without its reason fails (`KEPT`);
- only a kernel WAT's import of the corpus (layer 3 → 4) can be listed: an upward import out of `kernel.wasm` or
  `runtime.wasm` always fails.

The list is a plain allowlist, not a baseline: there is nothing to lower and no tool that edits it. Adding a line is a
hand edit whose commit says why the kernel must call up; removing one is part of the change that drops the upcall.

### What was removed, and how

The tree once made 37 upward imports. They went five ways:

- **Dead code deleted.** `program-runtime.wat`'s def framer (`$defmod` and its `__vs-w-set-def-store-funcidx` writer
  `$wbsdsf`) served `vs.jit.runtime-abi/def-module-for` as a host leg of the pair, through `ground.json`; no member of
  the pair calls that name and the driver calls the compiler's own `def-module-for`, so the framer, its seven
  `compiler.*` imports (`vs.jit-wasm/emit-wat-def`, `vs.jit-wasm/w4-module-for` and five `vs.jit.wasm-builder` section
  framers) and its `ground.json` row went together. `prog:vs.core/rt-read-all` and its `vs.reader/read-string-all`
  import went too: `core.vs`'s `read-string` calls `vs.reader/read-string-all` itself. In `interpreter.wat`, the five
  members-census arms (the reader, analyzer, IR and `vs.core/vs-json-escape-str` addressable by qualified name, each
  walled at its first ungrounded bridge) and their imports were deleted, and with them `members.init`, the member-value
  installer the bake synthesized as a no-op, and `bake.vs`'s arm that made it. `boot.wat`'s `vs.analyzer/vs-analyze-all`
  import had no caller.
- **Member values.** `program-runtime.wat` reaches `pr-str` and `first` as values, not imports: `bake.pr-str` and
  `bake.first` are bake-time constants (each member's interned name; `bake.vs` `z3v-value-names` lists both), the
  runtime builds the member's closure with `closures.wat`'s `clo0` and applies it with `clo-invoke1` — through the
  `invoke.d1` chain, not a new edge. `core.vs`'s generic `get` (`vs.core/-c2-get3`) and `nth` (`vs.core/coll-nth-total`)
  go the same way, with no closure block: their names are not interned in the frozen pair, so the bake interns them
  (`bake.vs` `kernel-value-names`, `value-interns`: data and `bake.*` constants only — no var row, no name-keyed leg
  arm), arms each in the `invoke.d3` chain, and `program-runtime.wat`'s `$vs1_get3` / `$vs1_nth_total` apply the name
  through `closures.wat`'s `clo-value-invoke3`. One definition stays `core.vs`'s; THE LINK's walk sees each name reach
  the chain's cid (§5.9), so a program keeps exactly those arms.
- **Through the dispatch table.** `closures.wat`'s `invoke.d0`–`d3` were imports the bake resolved to its four cid
  compare chains. They are `closures.wat`'s dispatch table now (`closures.wat` §C5): the module declares one funcref
  table of four entries and applies entry k by `call_indirect` (`clo-invoke<k>`); the bake writes the cut's table
  (min = max = 4) and its one active elem segment over the four chains, in THE LINK's own shape, so every link keeps
  them as its template's row 0 and appends its rows after them. Each chain opens with THE LINK's row prologue
  (`$lk_rowpro`'s bytes) as a linked template's do. THE LINK's walk reads a constant-index `call_indirect` outside the
  chains as the call of that entry's function (§5.9), so the minimal core's mint rule holds (`E … 0 0`).
- **Ported natively.** `core.vs`'s `carrier-head` (force a lazy head to its realized value) is `program-runtime.wat`'s
  `$cv_lzhead`.
- **Re-layered.** `boot.wat`'s thirteen `compiler.*` imports are the driver calling the compiler's stages. They are
  not upcalls: `boot` is layer 5, above the corpus it drives, and nothing imports it.

## The feature floor

Every module of the DAG and both shipped artifacts stay inside the pinned toolchain, under the flags of record:

| tool     | version | runs                                                        | flags of record                                                                                                          |
| -------- | ------- | ----------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| wabt     | 1.0.39  | `wat2wasm` over each WAT; `wasm-validate` over every module | `--enable-threads --enable-exceptions` — `toolchain/bake-cut`'s                                                          |
| wasmtime | 45.0.1  | `wasmtime compile` over every module                        | `-W threads=y -W shared-memory=y -W exceptions=y` — `scripts/vs-wasm-leg`'s (`max-wasm-stack` is a limit, not a feature) |

A module passes when both tools accept it, and the three steps are not redundant. Measured on the pinned tools:
`wat2wasm` assembles a 64-bit memory without `--enable-memory64`, and only `wasm-validate` refuses it; a legacy
`try`/`catch_all` passes wabt under `--enable-exceptions`, and only wasmtime refuses it (it compiles `try_table`, not
the legacy form); `return_call` fails at `wat2wasm` (no `--enable-tail-call`). SIMD passes both, so it is inside this
floor; keeping it out of the cut is one of the bake's own rules (boot.wat's header lists them: no globals, no
`call_indirect` but `closures.wat`'s through its dispatch table, no data or start sections, no SIMD), which `bake.vs`
checks at cut time.

The gate also holds the flags of record still: `bake-cut` must assemble exactly the six with exactly the wabt flags
above, and `bake-cut`, `toolchain/chain` and `scripts/vs-wasm-leg` must pass exactly the `-W` features above. Widening
the floor is one change to the gate and to those files together.

## Running the gate

```
python3 vs/scripts/check-import-dag               # every check; gate 7 of scripts/gate-battery
python3 vs/scripts/check-import-dag --table       # the measured block, printed
python3 vs/scripts/check-import-dag --write-doc   # rewrite this page's block from the tree
python3 vs/scripts/check-import-dag --self-test   # the negative controls: each must read red
```

It needs python3, wabt 1.0.39 on `PATH` or in `vs/node_modules/.bin` (`npm install wabt@1.0.39` in `vs/`), and
wasmtime 45.0.1 (`WASMTIME_BIN`, else `PATH`). Another version is not the pinned toolchain: the gate exits 2 without
judging. It prints one line per module — its imports by direction — and a summary ending `-> OK` or
`-> FAILED (<tags>)`, then each failure on its own line:

| tag          | what failed                                                                                                                   |
| ------------ | ----------------------------------------------------------------------------------------------------------------------------- |
| `UPWARD`     | an import resolves above its importer's layer (or, below layer 3, into its own) and is not a line of `vs/.import-dag-upcalls` |
| `UNRESOLVED` | an import that no provider exports, or a namespace the bake does not resolve: the bake would refuse the cut                   |
| `STALE`      | a line of `vs/.import-dag-upcalls` the tree no longer makes, or no list at all                                                |
| `KEPT`       | a line of `vs/.import-dag-upcalls` that does not say why the upcall is kept                                                   |
| `DOC`        | this page's measured block differs from the tree                                                                              |
| `FEATURE`    | the pinned wabt or wasmtime refuses a module under the flags of record                                                        |
| `FLAGS`      | bake-cut, the chain or the launcher passes other flags than the floor's, or bake-cut assembles other modules                  |

The self-test runs the tree, which must pass, and then one mutation per check, each of which must fail with the tag it
targets: an upcall added to `slab-io.wat`; a function import in a stand-in `kernel.wasm`, and in a stand-in
`runtime.wasm`; a namespace the bake does not resolve, a name `kernel.wasm` does not export, and `members.init` (no
longer synthesized), and `invoke.d0` in `closures.wat` (the bake resolves no `invoke` namespace); an allowlist line the
tree does not make, and an upcall made in `slab-io.wat` and listed without its reason; a row removed from this
page's block; a tail call, a 64-bit memory and a legacy `try`; one more wabt flag in bake-cut, and one more `-W` feature
in the launcher.
