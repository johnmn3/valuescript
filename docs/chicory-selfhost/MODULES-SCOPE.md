# VS as a library of itself — native modules: SCOPE (Stage 5)

Lane `spike/chicory-selfhost` (valuescript). Stage 5 follows the native runner and the universal launcher
(STATUS.md, "Native runner"). This document is the scope; `MODULES-SPEC.md` follows it, then the spike.

## 0. The ask

Operator, 2026-11-23, verbatim:

> "How can we prevent that? VS should come in a number of modules that can be lazily loaded, such that only the
> modules changed (or downstream modules) need to be recompiled. VS itself should be precompiled. A program that
> keeps dynamic compile will include all of VS. A VS static output that is not dynamic could produce a tiny output,
> with only the necessary modules. And after big deps are compiled, they can be cached."

> "yes, we want this to replace the process by which VS builds itself, and make that go much faster. It's the 'VS is
> a library of itself' idea. Each part is a fast compiling module and any part can be immediately updated,
> re-linked and cached at runtime or compile time, all incrementally."

"That" is the native launcher's first-launch cost: 816 s for p.wasm (TeaVM 396 s → 221 MB of C, then `cc`).

## 1. What exists (measured 2026-11-23 on this tree unless cited)

**VS is already cut into modules.** The records tree `records/` holds 9,446 `fn.wasm` records (18,504 `.wasm`
files, 25,587,411 B; median 687 B, p90 2,756 B, max 171,545 B). Each record is its own wasm module exporting
`$entry`, importing the image's memory, table and legs by name (`docs/dynamic-link-abi.md` §2). Each record is valid
while its source span, dependencies, layout family and minter are unchanged (`docs/procedure.md` §1.3,
`records.py check`): VS already knows which records a change makes stale.

**Loading a module is already specified.** `docs/dynamic-link-abi.md` defines `vs.load.module` (instantiate a record
against THE SESSION's memory and table, resolve its imports by exact name, publish its defs through the Var
registry), `vs.load.sync` and `vs.thread.spawn`, with C (`term/hosts/c/vs-embed.c`) and JS embedders. Its implementer
list ends "eventually a statically compiled VS program".

**What is slow is shipping, not editing** (`toolchain/prices.tsv`, the one citable source of a build price):

| leg               | seconds                             | what                                          |
| ----------------- | ----------------------------------- | --------------------------------------------- |
| `t-edit`          | 0.556                               | a form edited in THE SESSION (the fast loop)  |
| `t-dep`           | 0.039                               | a dependent recompiled                        |
| `t-fresh`         | 0.823                               | `wasmtime run` of the precompiled builder     |
| `mint-file`       | 234.5                               | one corpus file minted to records (`core.vs`) |
| `link`            | 1,500 (row; 533 in the landing sum) | `byform-link`: the pair from the records tree |
| `land`            | 435                                 | `byform-land`                                 |
| `landing-records` | 972                                 | linkstream 4 + link 533 + land 435            |
| `kernel-rebuild`  | 1,236                               |                                               |
| `landing-kernel`  | 2,208                               | kernel-rebuild + linkstream + link + land     |

Every landing relinks the whole records tree into one module: `valuescript.wasm` (17,175,363 B; the core
`valuescript-core.wasm` 3,178,299 B). The cost of a landing grows with VS, not with the change.

**The native pipeline is monolithic for a different reason** (STATUS.md, native runner). Endive's build-time
compiler turns guest Wasm into JVM classes, and TeaVM compiles them **together with** Endive, the runner and its
classlib, as one whole program, into one C tree and one executable. Nothing can be compiled apart, nothing can be
loaded later, and every module pays the engine again: the contract module `args-exit.wasm` (324 B) costs 53.7 s
cold (20 s TeaVM → 18 MB of C, then `cc`), p.wasm (1,434,639 B, a static link with all of VS core) 816 s. Warm, both
run at native speed: 6–7 ms (wasmtime 7–9 ms) and 103–131 ms (wasmtime 32–35 ms).

## 2. The shape

Three layers, each cached by content:

1. **The engine**, compiled once per toolchain and host, shipped: what a module needs around it — instantiation,
   import resolution by exact name, the WASI calls, the `vs.load` group, thread spawn, futex wait/notify — as
   Endive's runtime through TeaVM's C backend (what `vs-aot` builds today, minus the guest).
2. **The module compiler**: one Wasm module in, one C file out, then the host's `cc` to an object. Endive's analyzer
   (`WasmAnalyzer`: the stack machine to a typed form) with a **C emitter** beside its bytecode one (`Emitters`,
   2,239 lines), so guest code no longer passes through JVM bytecode and TeaVM. A record of 687 B is a small C file
   compiled alone; nothing else is recompiled with it. Key: sha256(module bytes) + toolchain id + compile recipe.
3. **The link**, at either time:
   - **At run time** (dynamic): the engine loads a module's object (`dlopen`), resolves its imports by name against
     the image and the loaded records (dynamic-link ABI §3), fills its table rows and publishes its defs (§4). A
     changed record is one compile and one load; nothing else is touched. A program that keeps the compiler loads all
     of VS this way, from precompiled modules.
   - **At build time** (static): the reachable records' cached objects, linked by the system linker into one
     executable. A program that does not compile at run time ships only what it reaches.

On this, a VS landing becomes: compile the records the change made stale (cache misses only), publish the new
module set. The image stops being a relinked 17 MB module and becomes a set of record CIDs: no relink of the
records tree, no `link` or `land` leg sized by VS.

**Lazily, immediately:** a module whose native object is not cached yet can run at once on Endive's interpreter
(STATUS.md, steps 1–3) while its object compiles; the loader swaps in the native code when it lands. The operator's
"immediately updated" does not wait on `cc`.

## 3. What the shape must carry (from the ABI and the memory model; each is a SPEC item)

- **One memory, shared.** Records import `env.memory` (shared, max 32,768 pages). Natively that is one region every
  module and thread addresses directly; growth must not move it while code holds its base (reserve the maximum,
  commit as it grows), and the bounds rule must hold (guard pages on 64-bit hosts, or explicit checks).
- **Tables and rows.** The image's growable table `tbl` (max 262,144), a record's four-entry row (`invoke.d0–d3`,
  §4.1), `call_indirect` across modules with type checks.
- **Exceptions.** VS uses exnref (`try_table`; SCOPE §0.4: without `-W exceptions=y` the module fails to parse).
  Unwinding must cross module boundaries.
- **Threads.** wasm threads share memory, not tables or code; natively, code is shared and each thread needs only its
  own table view (§5). Atomics and `memory.atomic.wait/notify` map to C11 atomics and futexes.
- **Leaf globals and interning** (§3, `l.<leaf>`): resolved at load by the image's own `vs.load.intern`.
- **THE TALLY and the memory model are inside the Wasm** (`docs/memory-model.md`); the native shape must not move
  any of it into the engine.
- **The embedder rule** (operator, 2026-11-09, dynamic-link ABI §3): the embedder is "this super minimal thing…
  simple and non turing complete", moving bytes and indices and deciding nothing a program means. The engine's
  loader stays that. The module compiler is a compiler, the role Cranelift plays inside wasmtime, and is kept out of
  the loader.

## 4. Forks for the operator

- **FM1 — the module compiler.** Recommended: Endive's analyzer with a new C emitter (the operator's direction:
  building through Endive). Alternative: wabt's `wasm2c` (VS pins wabt 1.0.39; not on this box), whose exnref
  support is unmeasured here.
- **FM2 — the image as a module set.** THE LINK stops producing one module per landing and produces a manifest of
  record CIDs; the static output is a link of reachable records. Both change VS's link: a VS link change, the
  standing clause's STOP case, put here for the operator's ruling.
- **FM3 — the `vs` CLI natively.** Today every verb runs `wasmtime … valuescript.wasm` (vs/CLAUDE.md). This replaces
  that with the native engine plus cached modules.
- **FM4 — the bounds rule.** Guard pages (64-bit only; no per-access check, as wasmtime) or explicit checks
  (portable, slower).

## 5. Staging (each stage a unit with its done bar; sizes are not estimated until M1 measures one)

- **M1 — the C ABI and the emitter, on the contract module.** `args-exit.wasm` compiled by the C emitter to its own
  object, loaded by the engine, run. Done: its output and exit code match wasmtime's; the module's compile time and
  the engine's (once) are measured separately.
- **M2 — VS core as one precompiled module.** `valuescript-core.wasm` through M1's path; p.wasm's program part
  against it. Done: `add3 42` / `kerr 7`, warm time against wasmtime's 32–35 ms, cold time against 816 s.
- **M3 — records loaded at run time.** `vs.load.module` natively: one record compiled alone, loaded into the running
  image, its def published, called. Done: the dynamic-link ABI's own measurements (§8) reproduce natively.
- **M4 — a landing on modules.** A one-form change through stream 5's driver: its stale records re-minted (theirs),
  their objects compiled and loaded (this stage), the new set published; measured against `landing-records` (972 s)
  and against stream 5's dev-image + link + land legs (396 + 391 + 322 s).
- **M5 — the static output.** A program's reachable records linked into one executable; its size against p.wasm's
  native 62,652,288 B.
- **M6 — lazy tiers.** A module runs on the interpreter until its object lands. Operator, 2026-11-23, verbatim: "We
  should be able to make the interpreter go faster too, with the precached assets, right? Only uncached stuff gets
  full reinterpretation, right?" Yes, by the module boundary: the tier is per module, so every cached module (VS
  core, the kernel, each unchanged record) runs native and only an uncached one is interpreted — after a one-form
  edit, that form's body and any dependents re-minted with it (stream 5's early cutoff keeps that set small). Calls
  cross the boundary through one interface either way: an interpreted function gets a native trampoline entry, an
  interpreted module's imports bind straight to native functions. The cached assets speed the interpreter's setup
  too: a module's pre-validated form (no parse, no validation; the AOT `.meta` measured 12–34 ms to parse) and its
  import bindings are cached with it. They do not speed the interpreted code itself: on HotSpot, Endive's interpreter
  runs p.wasm's `_start` in 6,968 ms (JFR run, 2026-11-23 3:55 PM ET), against 103–131 ms native (~60×) and wasmtime's
  32–35 ms (~200×), so the tier fits a form until its object lands, not a hot loop; its speed in the native engine
  is not measured. _Correction, banked:_ this item first said "108 s on HotSpot, ~1,000×". That figure is STATUS's
  step-3 row, which ran the same interpreter TeaVM-compiled to WasmGC under Node (image 3,927,672 B), not HotSpot:
  the error overstated the interpreter's cost about 15×. On the same JVM the interpreter is ~13× Endive's own AOT
  code (`_start` 476–556 ms): an ordinary ratio for an interpreter of this design (STATUS.md, "Interpreter"). Done: an
  edited record runs at once, interpreted, its calls into cached modules native; its object lands and replaces it
  without a restart; both times measured.
- **M6′ — the tier is a JIT with a memory.** Operator, 2026-11-23, verbatim: "Seems like we should be marrying with
  the hotspot, such that the interpreter automatically compiles hot paths down, to make them go faster." So the
  interpreter counts per function — at call entry and loop back-edges, never per instruction (Endive's per-instruction
  `onExecution` hook is the wrong place) — and a function past its threshold is compiled in the background by the
  module compiler (C emitter + the host's `cc`, one small object, `dlopen`), the precedent being CRuby's MJIT, which
  used gcc/clang as its JIT backend the same way. The swap is one row: VS already calls through table rows
  (`invoke.d0–d3`) and funcref tables, so the next call runs native. Unlike HotSpot, which forgets its code at exit,
  every compiled hot function is cached by content (body hash + toolchain id + compile recipe): the next run, and any
  host sharing the cache, starts native. Open: a function already inside a long loop gains only from its next call
  until there is on-stack replacement at loop headers (HotSpot has it; later here); the threshold waits on M1's
  measured compile time of one function.

The expected deltas are named per stage in the SPEC once M1 has measured a record's compile time; this scope
states none it has not measured.

## 6. The engine split: TeaVM and Endive as dependencies, compiled once, loaded when needed

Operator, 2026-11-23, verbatim: "Yeah, if possible, teavm and endive can be separately compiled, aot deps, that are
JIT compiled only when needed by certain programs."

So the engine of §2 is not one blob. It is three dependencies, each precompiled once per toolchain and host,
cached like any module, and loaded only by a program that needs it:

| dependency              | what it is                                                                                      | which programs load it                                                                                                                |
| ----------------------- | ----------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| **the loader**          | instantiate, resolve imports by exact name, tables and rows, WASI, the `vs.load` group, threads | every program; the only part a static output carries                                                                                  |
| **the module compiler** | Endive's analyzer + C emitter (Java → TeaVM C → native), driving the host's `cc`                | a program that compiles modules at run time (a VS that keeps `eval`, the dev session, a landing): its "JIT", run on a cache miss only |
| **the JVM sister**      | TeaVM's classlib and a program's JVM-only classes                                               | a program that makes JVM calls (stream 6's sister, below)                                                                             |

A static VS output loads the loader and its own reachable records, nothing else; a dynamic one adds the module
compiler; a cohost program adds the sister.

## 7. The parallel lanes, and where this stage sits (read 2026-11-23, 3:42 PM ET)

`docs/handoff/streams-2026-11-23.md` on `claude/zealous-lamport-t99phl` (tip `08de13021c`) and
`claude/gracious-babbage-0odvl3` (tip `66815deeae`) lists eight streams; two meet this stage. The third branch the
operator named, `claude/blissful-ritchie-cp130i`, is on none of the four remotes this session reaches
(valuescript, atom.broker, cohost.cljc, eve) and was not read.

- **Stream 5, build as a library of itself (plan item G, `docs/build-as-library.md`).** The compile side: one form is
  the unit, keyed by (source span bytes, its dependencies' keys, the minter) — `records.py check`'s staleness; ready
  forms scheduled over the DAG on every core; early cutoff on byte-equal output; one `vs build` driver written in
  `.vs` (step 8). Measured there: the CP17 landing chain ~6,900 s, the eve mint 74% of it, the dev image 396 s, the
  link 391 s, the land 322 s, every stage on one core of four. Its link still makes one pair per landing.
- **Stream 6, the sister runtime.** TeaVM as a wasm image (123,792 functions; wasmtime compiles it in 136 s)
  instantiated inside the VS module for JVM-only calls over the cohost.bodies mailbox: the JVM sister of §6, at the
  wasm level.

**What this stage takes from them, and does not redo:** stream 5's unit and key are this stage's module and its
cache key (a record's native object is keyed by the record's own key, plus the module compiler's toolchain id and
the host's compile recipe); its `vs build` is the driver that asks for native objects. This stage does not build a
scheduler, a mint, or a driver.

**What this stage adds that no stream covers:** the module compiler (Wasm → C → object, per record), the loader
(records loaded as native modules at run time, the dynamic-link ABI natively), and the link at build time. Against
stream 5's chain these replace the legs sized by VS rather than by the change: the dev image (396 s) and the link +
land (391 + 322 s) become loads of the stale records' objects and a new manifest (FM2). The eve mint (74%) is
compile work inside the VS compiler; native execution helps it only once native code beats wasmtime's, which it
does not yet (103–131 ms against 32–35 ms on p.wasm).
