# Architecture

ValueScript is a Clojure dialect whose compiler is written in ValueScript and compiled by itself to WebAssembly. The
whole language — reader, analyzer, IR, macros, the wasm emitter, the standard library, the runtime — is one WASI
module, `valuescript.wasm`. It needs nothing but `wasmtime` and the 20 WASI functions it imports.

## The pieces

| piece                | where                                                                                                                                                                           | what it is                                                                                                                                                                                                                                                                                                                                       |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **the corpus**       | `src/vs/{reader,ir,analyzer_scope,macros,analyzer,core,jit_wasm,compiler_utils}.vs`, `src/vs/jit/{wasm_numtype,wasm_builder,runtime_abi}.vs`, `src/vs/wasm/{backend,encode}.vs` | the compiler and `vs.core`, in ValueScript; the thirteen files the builder is compiled from (the UNI frame frames through the IR → DSL backend, `src/vs/wasm/backend.vs`, and writes its module with `src/vs/wasm/encode.vs`; both are compiler members, built with `compiler_utils.vs`: `docs/compiler-members.md`)                                           |
| **the kernel**       | `src/vs/kernel/wasm/*.vs` (the wasm-DSL ports `bake-cut` assembles; the `*.wat` beside them are their mirrors), `kernel.wasm`, `runtime.wasm`                                   | the runtime under every program: the slab allocator, collections, atoms, strings, the interner, the boot sequence, the program runtime's WASI arms, the boot interpreter, closures. Six hand-written WAT modules (`boot`, `slab-io`, `vars`, `program-runtime`, `interpreter`, `closures`) and two modules built from the kernel's `.vs` sources |
| **the frozen pair**  | retired 2026-10-31 with (A)(ii): `vs1_node.wasm`, its manifest and its records are gone from the tree | the link builds its template from the records (`docs/procedure.md` §3, U4.4 (i)); do not reintroduce them |
| **the template cut** | baked by `toolchain/bake-cut`                                                                                                                                                   | the kernel WAT and the frozen pair joined into one module with its symbol table: the template every link starts from                                                                                                                                                                                                                             |
| **the builder**      | `valuescript.wasm`                                                                                                                                                              | the by-form build of the corpus: the corpus compiled per form into the checked-in records tree, the records linked over the cut                                                                                                                                                                                                                  |
| **the core**         | `valuescript-core.wasm`                                                                                                                                                         | the builder's runtime with no compiler in it, written from the builder by its own `core` verb; the template a compiled program is linked over                                                                                                                                                                                                    |
| **the toolchain**    | `toolchain/*.vs`, `src/vs/toolchain/*.vs`, `toolchain/chain`, `toolchain/bake-cut`                                                                                              | the build's logic as `.vs` programs the builder compiles and wasmtime runs: the baker, the stream merge, the drop rules, the link verifier, the seal, the manifests, sha256; the link's steps are driven by `toolchain/byform-link` and `toolchain/byform-land` (`toolchain/chain`, the retired generation chain, is a closed stub)              |
| **the launcher**     | `scripts/vs-wasm-leg`, `bin/vs`                                                                                                                                                 | the CLI: bash that composes `wasmtime run … valuescript.wasm <verb> …`; `bin/vs` only spawns it                                                                                                                                                                                                                                                  |

The modules the bake joins import from one another in layers — the memory ← `kernel.wasm` ← `runtime.wasm` ← the kernel
WATs ← the corpus ← `boot.wat`, the driver — and no kernel WAT imports from the corpus: `closures.wat` applies the
closure chains through its dispatch table, and `program-runtime.wat` reaches `core.vs` members as values by name;
`docs/import-dag.md` has the measured edges and `scripts/check-import-dag` holds them.

## How a program is compiled

`vs compile p.vs` runs four stages inside the builder — **read** (source to forms), **analyze** (macroexpansion,
scope, resolution), **ir**, **emit** (one wasm module per top-level form) — and then **links**:

1. `valuescript.wasm compile pair w0:<all> p.vs` writes the record stream: each form's emitted module and the record
   that names what the module imports.
2. `valuescript-core.wasm pairlink valuescript-core.wasm program p.rec` links the records over the core. Every import
   a form makes is resolved from the core's own symbol table — a member, a closure, an override, a runtime leg — or
   becomes a named trap stub. The link copies the template's functions, types, tags, globals and data, appends the
   program's functions, and keeps only what the program's roots reach.

The output exports `memory` and `_start`; `_start` runs the core's boot, interns the program's leaves, and runs each
top-level form in order. A program that names a compiler namespace links over the builder instead of the core.

A source that names `clojure.test` is compiled behind its prelude (`src/vs/kernel/wasm/vs1_clojure_test.vs`); a source that
requires a library under `src/vs/` (say `vs.file`) is compiled behind that library's source.

## How `vs run` starts a program

`vs run p.vs` compiles by definition and links nothing. Each definition of the program and of its libraries, and each top-level
statement, is kept as a record (`~/.cache/vs/run-records/<compiler>/<program>/`): its wasm module, what it was compiled
against, and what its load did. A launch goes:

1. **What changed.** Every file is split into its forms, and each form's text and dependencies are compared with its records
   (`vs.toolchain.records`). A session of the dev image compiles the definitions whose records do not answer, and nothing
   else; what ran before the edited file is installed from its records.
2. **Machine code.** `vs-aot --records` gives each record its native object, found by the record's bytes and the module
   compiler's id, whatever program holds it. Only a record without one is compiled.
3. **The run list** names the objects and the records in load order (`vs.toolchain.records` program-run): a form's functions,
   then its statements, as the link publishes them.
4. **The run.** `vs-embed-native mesh <ready-made core> --records <run list>` instantiates THE READY-MADE CORE and the records.
   A call by name is bound once, to the program's own function of that name and count, else the core's (`fn-fi`), else to the
   call through its member that the record itself carries (a name the program redefines, a rest parameter). These are
   the link's own rules. Then the list runs from top to bottom.

A launch with nothing changed stats the files the last launch named and goes straight to 4 (`~/.cache/vs/run-launch/`).

THE READY-MADE CORE (`src/vs/kernel/wasm/valuescript-run.wasm`, its `.run` list and its `.key`) is the default core linked for
threads with the policy `host`: its members ask for a definition that comes later. A landing makes it with the dev image
(`vs build --run-core <work>`); it is valid for one pair and one records tree, which its key names.
Beside it stands THE WHOLE STREAM (`valuescript-run.stream`), the records of every source VS serves. A launch selects its
program's part from it (`docs/build.md`, THE SERVED STREAM) and never makes one: where it is missing, the launch names the
missing folder as a defect of the engine pack and stops.
In it lies the core's own bundle (`core.vsrb`, its sources in `core.srcs`), one for every program. A first launch starts its
compile session with it before it reads the program's sources (`src/vs/main/open_session.vs`), and gives the session the rest
of the program's part once that is selected. The session gets, byte for byte, the request stream one begun later gets.
The records of a first launch are written a file at a time (`src/vs/main/run.vs` harvest-by-file!): after each file the
session hands out what that file made (`part`) and goes on with the next, while the front writes the file's records and stamps
(`src/vs/toolchain/records.vs` write-part!). They are, byte for byte, those one write of the whole session makes. A launch
killed on the way leaves the files it finished; the next one compiles the others.
What a later launch asks of a file (`<tree>/units`, `src/vs/main/plan.vs`) is kept as the file is written, and its records'
native objects are begun then, in batches, one build at a time (`src/vs/main/beside.vs`); the launch's own `vs-aot --records`
makes what is left.

Beside it lies THE PACK'S SHELF (`valuescript-run.library`): the records of VS's own files that a program may load and the
stream does not carry (`toolchain/run-library.vs`), made by the same `vs build --run-core`. It is a library store
(`src/vs/main/library_store.vs`) of the factory's: a first launch takes these files' records from it and compiles only the
rest. To be the same on every machine, a records tree is keyed by the session image's bytes, its marks by the default core's,
and VS's own files are named in it from VS's root (`vs%src%…`).

A program linked whole remains for `vs compile`, for a program on the builder (`VS_CORE=vs`), and for a program whose records do
not hold a whole file: that launch says so on stderr.

## How the builder is built: the by-form build and THE LINK

The builder is made by compiling the corpus per form and linking the records over the template cut: a resident
session compiles each form on its own and writes the definition's record into the checked-in records tree
(`records/`); `records.py linkstream` lays the records out as the link stream, and the link step
(`toolchain/byform-link`) is deterministic: `merge2` orders the records in corpus order; `drophc` keeps the
template's body for members whose record would call a host leg; `dropdel` drops template members whose defining
form no longer exists; `pairlink` links; the result is sealed and `dropdel --verify` proves no dropped member is
reachable. A rebuild from the same records tree reproduces the builder byte for byte — that reproduction is the
by-form build's check; there is no generation ceremony and no fixed-point comparison (the pre-flip gen-0→gen-3
chain is retired, and `toolchain/chain` is a closed stub). `toolchain/byform-land` lands the builder as
`valuescript.wasm`, and `valuescript.wasm core valuescript.wasm` writes the core from it.

`toolchain/chain` runs all of it; `docs/build.md` has the commands.

## Memory: the slab

All values live in linear memory — one shared memory, defined in the module (never imported), at least 268 pages and at
most 32,768 (2 GiB; slab offsets are signed i32, so the ceiling cannot rise). The slab is paged and every block is
content-addressed: maps and sets are HAMTs, vectors are RRB tries, lists and lazy sequences are slab blocks, strings
are `STRING_LEAF` blocks interned by content. A symbol is a string leaf led by `0x01`. Nothing a program computes lives
outside the slab. Allocation pages are owned: an instance with its allocator id set claims pages stamped with
that id and serves its own blocks from them with plain (non-atomic) bitmap operations — foreign frees arrive
through a per-page return queue — and a thread's first pages in a class are sub-pages of one region
(64 KB, graduating 256 KB, then 1 MB) whose unclaimed siblings stay adoptable by the other threads.

A compile keeps what it reads for the run: it runs in the run's scope, which holds a block once (RUN-KEPT) and never
lets go. It frees only what its own scoped forms toss — the shipped builder is minted scoped (model-migration Act 1).
A large source compiles in windows (`VS_COMPILE_WINDOW_BYTES`, default 320 KiB), each a fresh process.

**The model is eve's, and its reclamation mechanism is THE TALLY** ([`memory-model.md`](memory-model.md), read it
first). Inside the runtime domain the writer keeps holder counts on every write:

- an atom's slot holds the new value before the CAS publishes it, and a won CAS advances the epoch once and drops the
  version it replaced;
- a block whose count reaches zero is only queued, under the epoch, on the zero queue; the flush frees it once no
  pinned reader can reach it, and only if its count is still zero;
- a lost CAS frees what it allocated that no holder took;
- a free reclaims the descriptor (a bitmap bit, a class-15 descriptor) and forgets the blob (its bytes stay, never
  zeroed).

VSv1's `collectRetireOffsets` walk is the history the model came from. What survives of it is the frame-local
positional diff (`retire.vs`): a frame's own last-use frees, only of blocks no holder counts, and its census. No
reachability scan, visit budget, journal reclaim or collector is part of it.

A compiled program frees through the tally (`src/vs/kernel/wasm/tally.vs`), in three ways:

- **A scope's toss.** Every fn body and loop iteration of the compiled frame opens a scope and closes it with its value
  (L24). A let opens none, nor does a form the analyzer proves allocates nothing. The close keeps the value into the
  parent and frees every block the scope's log noted that no holder took.
- **An atom's committed write** (`swap!`, `reset!`, a won `compare-and-set!`). It drops the version it replaced, and
  its gated flush frees what has reached zero two epochs behind the oldest pinned reader. A lost CAS releases its
  candidate into the innermost scope, which frees it at its toss unless a holder took it.
- **A frame's own last use.** The analyzer's `rt-drop-own` / `rt-supersede` run the positional diff in mode 2, which
  frees at once only a block no holder counts (`retire.vs`).

A block whose count reaches zero is queued, never freed by the drop that zeroed it. The flush frees it only if its
count is still zero, and only then drops its children.

What runs while no scope is open — a compile's own bookkeeping, a program's top level, a REPL — is the run's scope. It
keeps what it reads by holding it once (RUN-KEPT) and never lets go.

What is allocated at once must fit under the 2 GiB ceiling. Running out prints `out of memory: no memory left in the
slab, building <what>` on stderr before the trap.

A running program reads these banks itself with `vs.memstat` (`src/vs/memstat.vs`): the regions claimed, each size
class's live blocks and pages, class 15, the epoch counters, the allocator's counters, and per-class alloc/free laps.
`ebbdac9e7:bench/memcost/` prices single operations with it.

## Host capabilities

The module's only outward edges are its imports, and the shipped artifacts import exactly the 22 functions of
`wasi_snapshot_preview1` that `docs/abi.md` lists (measured 2026-12-08 by `check-imports`: "22 WASI of 22" for the
builder and the core; 20 on 2026-10-14, before `fd_pread` and `fd_pwrite`): arguments, environment, preopened files,
positioned reads and writes, the six file-system calls (`path_*`, `fd_readdir`), stdout/stderr, the clock,
`poll_oneoff`, `proc_exit` and `random_get` (the page-CID boot salt, L14 unit 3, 989fbb97e). Any further host capability is either a **named import group**
satisfied by an embedder for its target, with a `.vs` fallback that fails loudly where the group is absent — never
computation hidden behind a host call — or, where a frame can carry it, an op of the **`vs.host` bridge**.
Arithmetic, strings, regexes, UTF-8, collections and dispatch are all ValueScript or WAT inside the module.

**The `vs.host` bridge** (`src/vs/host.vs`; the same protocol as the `vs.dom` page bridge, whose reader it shares).
A program's network, storage and timer calls are frames on its stdout — `ESC _ vshost SP <json [rid, family, verb,
arg …]> ESC \` — and answers and events return on its stdin as JSON lines (`{"t":"ans","r":rid,"v":…}`, `{"t":"http",
…}`). No import is added and the builder is unchanged, so the same program runs under the stock `wasmtime` CLI, Node,
a Cloudflare Worker or Durable Object and the browser page. A host announces itself with the WASI environment
`VS_HOST=<name>` and `VS_HOST_OPS=<family,…>` (the table below); with no host nothing is served and every request
fails loudly (`no host serves op family :fetch`). Every op a program can name that a host does not serve is a line of
`.host-unserved`, with its reason; `scripts/check-host-unserved` (tier 1) reads each wrapper's announcement and op table
and holds the list exact.

**Bytes cross as bytes** (U1, 2026-12-09). A body is never base64 text on the bridge when the program asks for bytes. A
frame `ESC _ vshost SP #<n> SP <json> ESC \` is followed by `n` raw bytes — its op's one binary argument (B1,
`vs.base.bin`), written `null` in the json and handed to the op as its last argument; an answer line that says
`"bytes":<n>` is followed by `n` raw bytes, which the program's reader (`vs.host/feed!`) takes by count and files as a
binary under the message's `"bytes"` — one kernel copy of what `fd_read` brought in. `vs.host/fetch` uses both: `:as
:bytes` answers `:body` as a binary, and a binary `:body` is sent as the frame's tail. Every host that serves `fetch`
serves them (the five below); `:as :b64` / `:body-as :b64` stay for their callers. It is a bridge op, not an import
group: the bytes still move over fd 0 and fd 1, so the stock `wasmtime` CLI's WASI carries them unchanged.

**The hosts**, and what language each is in (2026-10-12: "We have a wasmtime host. And we have a node host.
For node, we can use JS. For wastime, we don't want to pay the rust build/confusion cost." and "we need a JS wrapper for
the Worker and DO hosts … That's part of the port."):

| host                               | language                                                                                              | where                                                                                             | serves                                                       |
| ---------------------------------- | ----------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- | ------------------------------------------------------------ |
| wasmtime                           | Python over the stock CLI (the published `wasmtime` package where more is needed)                     | `src/term/hosts/wasmtime/vs-term` (`--bridge`); `src/repl/vs-nrepl` serves the REPL, no vs.host op            | `net`, `fetch`, `timer`, `random`                            |
| Node                               | JavaScript                                                                                            | `src/term/hosts/node/vs-serve-node.mjs` (+ `worker.mjs`), `vs-term-node.mjs`, `toolchain/wasm-threads/mesh.mjs` | `http`, `fetch`, `timer`, `random`, `ws`                     |
| browser                            | JavaScript                                                                                            | `src/term/hosts/browser/` (`dom.js` the page bridge)                                                  | the `vs.dom` ops, `opfs`, `idb`, `timer`, `fetch`, `worker`, `random`, `evedom`, and each family a page names a module for (`window.vsHostModules`: `prove`) |
| Cloudflare Worker / Durable Object | JavaScript (JSPI: `fd_read` and `poll_oneoff` are suspending imports, `_start` is a promising export) | `src/hosts/cloudflare/{wasi,worker,do}.mjs`, built by `scripts/build-cf-worker`                       | `http` (with `forward` to an object), `fetch`, `timer`, `kv`, `do`, `binding`, `analytics`, `random`; in an object also `sql`, `idb`, `ws` and `timer alarm` |
| native                             | C (`vs-aot --host`, the host `vs run` gives a program)                                                | `src/engine/aot/vs-bridge*.h`                                                                         | `proc`, `net`, `fetch`, `timer`, `sql`                       |

No host is written in Rust. A wrapper decides nothing a program means: it supplies the imports, moves bytes and makes
the platform call an op names; what a request means, how a handler answers it and what a response is are `.vs`
(`src/vs/http_server.vs`, over `src/vs/base/http_server.vs`). Its acceptance drivers are `test/hosts/`.

## What is not here

There is no JavaScript runtime and no JavaScript compiler: `bin/vs` is a spawn-and-relay shim and loads nothing from
`src/vs`. The JavaScript that remains is host wrappers (Node, the browser, Cloudflare), bench harnesses and browser
tests. The port's JS-elimination gates (`check-wasm-ratchet`, `check-js`) retired with it on 2026-12-04
(`docs/maintenance.md`).
