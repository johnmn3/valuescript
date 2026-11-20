# The dynamic-link ABI — `load-module`, defined once (Act 2 U2.2a)

THE LINK's resolver at run time (model-migration scope §12.4 item 1): instantiate a record module against THE SESSION's
memory and table, resolve its imports by name, publish its defs. Defined once here; implemented per release embedder —
C (the dev-loop host, `vs/term/hosts/c/`), JS (Node and the browser, `vs/term/hosts/node/vs-load-node.mjs`), Clojure /
CLJC after U2.2c's measurement, eventually a statically compiled VS program. Not Python: the Python hosts (`vs-mesh`,
`vs-term`, `session-start.py`, `vs-nrepl`) are read as precedents and never grown.

An embedder supplies imports, instantiates, spawns threads, fills tables and moves bytes. It decides nothing a program
means (vs/CLAUDE.md "Host capabilities"): every name below is resolved by an exact-name rule, every word it passes it
was handed, and the only things it reads out of a program's memory are the bytes and words a request names.

## 1. The group

`load-module` is a named import group of the **second kind** (vs/CLAUDE.md "Host capabilities": a capability wasm
cannot express inside a module — a module cannot instantiate a module). Module name `vs.load`:

| import | type | what the embedder does |
|---|---|---|
| `vs.load.module` | `(ptr len kind) -> status` | §2–§4 on the calling thread, in the caller's store: compile the `len` bytes at `ptr`, resolve, instantiate, take a fn record's row from the shared row word and fill it in every live table (§4), then run a form record (`kind`) once; `status` 0, or the §7 code |
| `vs.load.sync` | `() -> count` | materialize, on the calling thread, every load posted since its last sync (§5); returns how many |
| `vs.thread.spawn` | `(arg) -> tid` | wasi-threads' `thread-spawn` shape: an OS thread, its own store and instance over the one memory (§5), entering the image's `wasi_thread_start(tid, arg)` |

Futex wait and notify need no import: `memory.atomic.wait32/64` and `memory.atomic.notify` on the shared memory work
between instances in different stores and OS threads (measured here, §8: a wait in one thread's instance woken by a
notify from another's, 180 µs wake-to-resume). The embedder's part is only to create every instance over the one
`SharedMemory`.

The image declares the group with a `.vs` fallback that fails loudly where it is absent (the rule for every group);
the shipped artifacts do not import it (§9).

**Today's image calls none of these** (builder `84f500c18547ac32`: 21 imports, all `wasi_snapshot_preview1`; exports
`memory` and `_start`). Until U2.1's cut wires them, the C embedder serves loads at the image's **read point**: the
image's `fd_read(0)` is the embedder's (it is where the session waits for its next request), and a load requested on
the embedder's stdin runs there — on the image's thread, inside its store, between two requests. That is the same
place `vs.load.module` will run (the caller's thread and store); only who asks differs.

## 2. What a load receives

- **The module bytes** of one record: a session-emitted module (the session writes each module stage 4 emits into its
  preopen as `m<k>.wasm`, boot.vs `write_mb`; its V row's fifth field is the request's first module index `k`, its D
  row's sixth the record count after it), or a minted record's `vs/records/<ns>/<name>/fn.wasm`. Each exports one
  function, `$entry`.
- **Its kind** — a fn (its `$entry` is the fn; held, never run at load) or a form (a def's publication or a top-level
  form; its zero-parameter `$entry` runs at load: THE LINK's `_start` order, boot.vs THE LINK). The `record` line of a
  minted record carries it; for a session module the image passes it to `vs.load.module`. The dev embedder's
  read-point loads, which no image call carries, take it from `$entry`'s type: parameters → fn, none → form (exact
  for every module the session emits except a zero-arity `defn`'s fn, which it would run at load: named, §10).
- **Its import list**, read from the module itself. A session module imports, measured on `(defn idf [x] x)`'s two
  modules: `env.memory` (shared, max 32768 pages) and 27 functions — `r.bi r.bf r.hs r.ls r.so r.sc r.ss r.cy`,
  `h.c0-2 h.g h.n0-2`, `u.d0-6 u.tr u.m1 u.mp`, `k.vc k.vj` — and **no globals**: its compile-heap constants are
  raw `i32.const` addresses of leaves the session interned, valid as they stand in THE SESSION's memory. A minted
  record (`vs/records/vs.core/-atom%3f/fn.wasm`) adds `l.*` leaf globals (`l.js/kr.runtime_atom_p`,
  `l.values-equal`): THE LEAF RELOCATION moved its constants out for a link into a different memory.

## 3. How each import resolves

One rule per class, in this order; nothing is guessed.

| class | resolves to |
|---|---|
| `env.memory` | the session's shared memory (the image's exported `memory`, a `SharedMemory`) |
| `c.<name>` — U2.1's by-index members `c.f<i>` `c.g<i>` `c.t<i>` and the table `c.tbl` | the calling thread's image instance's export `<name>` (`f<i>`, `g<i>`, `t<i>`, `tbl`: U2.1's generation exports every function, global and tag by index, and its growable table, max 262144). The embedder strips the module name and asks for the field — it never maps an index to a meaning |
| any other function `<mod>.<name>` — the session modules' legs `r.* h.* u.f* u.d* u.tr u.m* k.*` | the calling instance's export of exactly the name `<mod>.<name>`; else the image's **leg row** of that key in its sealed symbol table (`<image stem>.symtab`: `VSYMSEAL` + 44 B + `VSYM`; nrows @16, rows @20, pool @32; a 24-byte row = key offset u32, key length u16, kind u8 (5 = leg), n u8, function index i32) → the image's export `f<index>`. The row's binding is THE LINK's; the embedder moves the index, nothing more. Measured on U2.1's probe pair `f2bd75f1172f880d`: 106 leg rows with a function, leaving 4 imports of a session module unbound (`h.n0-2`, `u.mp`: binding none) → stubs |
| the call-direct slots `u.d0-8` | the same rule: the image's `u.dN` leg row. In EVERY pair link (U2.3's `:redef`, `pairlink … redef`, and since 2026-11-09 the shipped `:direct` link too — the paragraph after this table) `u.d0`–`u.d3` name the VAR-ROUTED member THE LINK writes (`DIRECT/redef-<n>`, boot.vs `$lk_dredef`): `(a0 … an-1, name)` → `v = leg:redef-var(name)` (program_runtime.vs: the registry's own read, `vr-find-str` — this thread's binding, the identity pass, then content — and the value only when it is a fn, else 0) → `v ? apply-value-n(v, a…) : dispatch-<n>(a…, name)` (the pair's name-first `u.f<n>` dispatcher, the image's own body). The image's own cross-form calls of a stream def at n ≤ 3 take the same route with their `:direct` body as the fallback, so a redefinition published through the Var (`vr-set`, §4.3) reaches every caller. **Deviation from this row's first text** ("→ its var's slot → the slot's table index → `call_indirect`"): the Var's VALUE is applied through `apply-value-n` (a CLO block's `clo-invoke<k>` is that `call_indirect` on row R), and a Var that holds no fn falls back to the static body instead of a fn value minted for the name — `leg:host.var-or-fn-value` mints one on every miss after walking the registry (`vr-get-tail`), which a per-call route cannot pay (2026-10-31). **`u.d4`–`u.d8` (D0-32, claude/mm-fnval-arity, rides the next cut):** `$lk_dredef` makes a member at n = 4 … 8 too and `$st_succ` binds those rows to it. Before, they kept the template's binding — the name-first `u.f4`–`u.f6` (the name read from `a0`: MEASURED on the dev image d5b8d09f, a loaded `(str "a" "b" "c" "d")` threw `text=a`) or none at 7 and 8 (`LEG!u.d7`, `LEG!u.d8`) — so no loaded record could call any fn with four or more arguments. Past 3 the member has **no Var route** (no `apply-value-4+` leg exists): the canonical name, the by-name route (`fn-fi`), then `dispatch-<n>` (`throw-<n>` at 7 and 8, where the pair has no dispatcher), so a call of an IMAGE fn reaches it. **Open:** a SESSION fn of arity ≥ 4 has no row (the emitter's `invoke-entries?` is ≤ 3, and a row is four table entries, `invoke.d0`–`d3`: closures.vs `clo-invoke<k>`, THE LINK's row prologue, `vr-row-alloc`'s base, the embedders' fill), so it is reached neither by name from another record nor as a value, and its redefinition reaches no caller. Under `:direct` (the shipped link) the loader runs on THE SESSION's pair as it does on the dev image (`compile_session`: `--exec-load abi`), and the rows name the same nine members (below); a `:direct` pair's member has no by-name route — THE DENSE REGION is a `:redef` link's |
| a leaf global `l.<leaf>` | the calling instance's export `l.<leaf>` if it has one; otherwise the embedder writes the leaf's text (the import's own field name) into the image's per-thread `ThreadUnsafeLoadScratch` (an image export; rule 12's four rules) and creates an immutable i32 global holding what the image's `vs.load.intern(len)` returns — interning is the image's, the embedder moves the bytes |
| anything else | §7 |

**The `u.d<n>` convention is the image's, in every pair (2026-11-09).** MEASURED 2026-11-09 (root-cause unit wf_49aa75d6-51d,
skeptic CONFIRMED; STATUS-CLOJURE-RUNTIME.md entry 4): on the shipped `:direct` pair the image's `u.d<n>` leg rows named the
name-FIRST dispatcher `leg:utility.call-by-name-<n>` — the same function as `u.f<n>` (fi 4619 on the control pair `01d1210f`,
4727 on finisher pair 3 `2f21adca`; `valuescript.symtab` in this tree: `u.d1` and `u.f1` both fi 4727, `u.d7`/`u.d8` none) — while
every session-compiled record calls `u.d<n>` with the name LAST, `(a0 … an-1, name)`. Every loaded direct call therefore
reached a dispatcher that read its first ARGUMENT as the name and threw it; a defmacro's def record throws the macro's own
name (§10a's misreading, corrected there), its Var is never interned, and the first use of any user macro in THE SESSION took
the not-loaded path (~4 min of memory growth, then a trap in the allocator) — on every pair and both load paths. THE LINK
already built the nine name-last members (`$lk_dredef L -1 n`, boot.vs), rewrote the `u.d<n>` rows to them (`$st_succ`) and
allocated their cache (L+1012, `$lk_dinit`), all under `(lk_redef L)` — the `:redef` policy — so a `:direct` pair carried
none. Since 2026-11-09 the three are every PAIR link's (boot.vs `$link`, `$st_succ`, `$lk_dinit`: the gate is "a pair link
and not a DELTA", stg+4040 and stg+4112): **the image carries the nine name-last `u.d0`–`u.d8` members in every pair**,
`:direct` included, at the cost of nine functions. A `:direct` pair's member is the Var route (n ≤ 3 `redef-var` then
`apply-value-n`; 4–8 the packed call through `redef-pack`), the canonical name (the dispatcher's arms at n, by content), then
the pair's name-first dispatcher (`dispatch-<n>`; `throw-<n>` at 7 and 8), with no by-name route: `fn-fi`'s hit is applied
through THE DENSE REGION (`$lk_region`, one funcref slot per function of the output, ~25k), and lifting that region into
every shipped image was dropped as gratuitous — the region and the by-name route stay a `:redef` link's (`$lk_dredef` asks
the `fn-fi` leg under `(lk_redef L)` only, so no placeholder is recorded and `$lk_region` sizes no region). Measured and
rejected the same night: an embedder-side `u.d<n>` adapter. A static argument rotation alone fails (the dispatcher lacks the
session's names); rotation plus the image's own `fn-fi` answer passes the two-macro reproducer (rc 0, 784 ms) but hangs
variadic core calls at ≥ 4 args (`(+ 1 2 3 4 5)`, `(max …)`) and reaches no `u.d8` (`LEG!u.d8`) — covering those is the
member's rest packing and Var-first order re-implemented in C, on a thread-unsafe global. The convention is the image's,
never an embedder adapter: the embedder moves the row's index, nothing more. The operator's ruling that decides it
(2026-11-09, ~1:25–1:30 AM ET; STATUS-CLOJURE-RUNTIME.md entry 4 and `.work/status.md` 01:30 ET), verbatim:

> "Why I just don't want is for VS to be built in some other language than VS or wasm. But wasm needs an embbedder... So we
> want the embedder to be this super minimal thing.. Also, it needs to be formalizable eventually. Because the whole VS
> runtime, as wasm, will be meterable. And formally specifyable. And the embedder will be part of that whole runtime model
> that has to be proven one day. Eventually we'll _will_ spit out some wasmc version of the embedder written in VS, so it's
> all fully specifiable. But in the meantime, it has to be simple and non turing complete... But I'm okay with it having some
> moving and deciding, in the non-turing complete sense of the expression."

## 4. A def's publication (U2.1's design, `claude/mm-u2.1-hooks` @ `d984b6988`)

1. **The row.** A fn record that exports `invoke.d0`…`invoke.d3` gets one row `R` from **the shared row word** — slab
   header cell 664 (`VARS_ROW_NEXT_OFF`), a plain i32 in the shared memory, so every instance reads the same address —
   through the image's export `vr-row-alloc(base)` (vars.vs), `base` = `tbl`'s minimum ÷ 4 (the image's own rows: 453
   at today's 1,812, the same in every instance); `-1` when the 65,536-row space is spent (the load is refused, `no-row`).
   The row is allocated once per record (on the loading thread) and is the same on every thread.
2. **The fill, the loading thread first.** The embedder instantiates the record against the memory and the image's own
   exports (§3), grows this instance's `tbl` to ≥ 4R+4 and `table.set`s 4R…4R+3 to the record's `invoke.d0–d3`; then
   the same on every live thread — each its own instantiation of the record, its own table.
3. **The publication, after every live table holds the row.** The def's form record runs at load, once, on the loading
   thread: the def's value — a fn value whose cid is R — publishes through `vr-set` (the var's one word in the var
   registry, an atom of the runtime domain; the index rides the value), so a redefinition is a swap, never a patch, and
   no thread reads a cid its table lacks. Every other thread holds the form record's instance and never runs it.
4. **Which records are loaded** (R → the record's bytes / CID) is runtime state: the loaded-record registry, an atom of
   the runtime domain (Act 1's lesson; rule 26) — never a list in the embedder. U2.1 does not build it; until it
   exists the dev embedders hold the compiled modules they were handed (a cache of `wasmtime_module_t` /
   `WebAssembly.Module`, not the registry) and a new thread instantiates those.

## 5. Threads

The wasm threads proposal shares memory, not tables or code: every thread is its own instance over the one slab, with
its own funcref table. The embedder owns thread spawn, per-thread instantiation, each table's fill and futex
wait/notify.

- **Memory (U2.1):** the image is the **session copy** (`vs/toolchain/session-copy.vs`: the builder with its memory
  turned into the import `env.memory`; the stock `wasmtime run` cannot supply one — U2.1 measured `unknown import:
  env::memory has not been defined`). The embedder creates one `SharedMemory` with the import's own limits (266 …
  32,768 pages, shared) and instantiates every image instance over it — the first included. An image that defines and
  exports its memory (today's builder) gets one instance; the embedder takes its exported memory.
- **A thread's instance at start:** a new store; the image instantiated over the one `SharedMemory`, its `_start`
  never run; then **every loaded record, in load order, each at its row**; then the image's
  `wasi_thread_start(tid, arg)`. The image must carry **no active data segment that a running thread mutates**:
  instantiation re-executes active segments into the shared memory. Today's builder has 7 active segments of 7,760 (addresses 0, 508, 65508 — one word each — and
  149 KB at 16,867,120; `wasm-objdump -x -j Data`); a second instance of it over a live session rewrites them. With
  today's builder (it defines its memory, so a second instance of it would be a second memory) the embedders' extra
  threads instantiate the loaded records over the memory **without** an image instance (their legs are stubs, §7) —
  enough to call a loaded fn from a second thread, not enough for a record that calls a leg. With U2.1's session copy
  vs-embed instantiates the image per thread (`worker_image`), and the 7 active segments then rewrite the live
  memory at each spawn: **a defect named for U2.1's cut** — passive segments, or a proof they are never written.
- **At a load, for the threads already running:** the loader posts the record (its compiled module and row) to each
  thread's queue; each materializes it at its next `vs.load.sync` (called by the image's dispatcher, §4) — in the dev
  embedder, the thread's job queue.

## 6. The embedders and their dev protocol

| embedder | engine | where | state |
|---|---|---|---|
| C | wasmtime 45.0.1 C API, the prebuilt `libwasmtime.a` (release c-api tarball, sha256 `641417c7…`; no Rust build) | `vs/term/hosts/c/vs-embed.c` (+ `bench.c`, `build`, `t-edit`) | runs the builder's `session` under WASI with threads, shared memory and exceptions; serves loads at the read point; spawns threads |
| JS | V8 (Node 24.22.1) | `vs/term/hosts/node/vs-load-node.mjs` (+ `--bench <dir>` over the C bench's fixture bytes) | the image in a Worker under `node:wasi`; its `fd_read(0)` the read point (requests and jobs through a `SharedArrayBuffer` ring and job words — a Worker blocked in `Atomics.wait` reads no message); `spawn` = a Worker given the image's shared `WebAssembly.Memory` and every compiled `WebAssembly.Module`, instantiating each at start and on each load (a `WebAssembly.Table` cannot cross Workers). Same requests, rows, §3 rule and §4 fill as the C embedder; an image that imports `env.memory` needs `--memory <initial>:<maximum>` (JS reflection gives no limits), and a spawned Worker then instantiates the image itself, unstarted (its WASI unserved: a leg reaching WASI there throws). The browser (the page's Workers, a WASI shim in place of `node:wasi`, `vs/term/hosts/browser/worker.js`'s precedent): not built — §10 |
| Clojure / CLJC | chosen on U2.2c's measurement | — | — |

The dev protocol (the session's own seam, boot.vs THE SEAM: a request is `<op> <id> <n>\n` + n bytes; rows
`<tag> <id> <f> <a> <b> <c> <d> <text>`). `eval load inst stat dump quit` are moved to the image unchanged and its rows
back unchanged. The loader's ops:

| op | payload | does |
|---|---|---|
| `ecall` | `<argc> <a1> … <aN>\n<source>` | eval the source in THE SESSION, load every module the request emitted on every live thread, run each form record at load, call the last fn record whose `$entry` takes `argc` parameters with the words — one request |
| `call` | `<k> <a1> …` | call loaded record `k` on the session thread |
| `spawn` | — | a new thread (§5); it instantiates every loaded record at start |
| `xcall` | `<t> <k> <a1> …` | call record `k` on thread `t` |
| `kload` | `<file> <k>` | THE KERNEL ROW (model-migration U4.4b item 4): the one-defn kernel module THE SESSION's kernel arm wrote at `<file>` (preopen-relative; `toolchain/kernel-onedefn.vs`) loaded as kernel record `k` on every live thread — held, never run; its imports by §3's rule plus the kernel names below; its row R from `vr-row-alloc` (the one row space), `tbl` 4R+0 set to the defn **at its own type** (raw words, not `invoke.d0–d3`; 4R+1…3 stay null), then on the loading thread `vr-row-record(k, R)` — the registry's entry and, when the session named `k` (`__vs-kernel-rowname`), the publication (§4.3: `vr-set(name, clo0(R))`, the name's cell armed). A `k` already loaded is refused: a redefinition is a new record, its own row |
| `kcall` | `<k> <a1> …` | call kernel record `k` THROUGH its row — `tbl[4R+0]` on the session thread, at its type (an i64 parameter takes the word sign-extended) — the entry THE KERNEL CELL's prologue reaches (A-LINK (i)); row `R <id> 0 <k> <word> <ns> <R> kernel` |
| `kecall` | `<file> <k> <argc> <a1> …\n<source>` | ONE kernel-file edit: the source evaluated in THE SESSION (the arm's `emit!` writes `<file>` and names `k`), then `kload`, then `kcall` — row `D <id> 1 <eval µs> <load µs> <call µs> <total µs> kecall` |

A kernel record's imports (kernel-onedefn's names), after §3's rows: a global `g.<port-ns>/<g>` is the image's export
`g:<port-ns>/<g>`, a tag `t.<port-ns>/<t>` its `t:<port-ns>/<t>`, a table `env.<name>` its export `<name>` (A-LINK (i)
exports them in `:redef` links; nothing found refuses the load); a function — a ks shim `kernel.<f>`, a port callee
`k.<port-ns>/<f>`, a callee the port imports `<module>.<f>` — the image's export of the field `<f>` or its function row
(kind 3) keyed `<f>`: the link's own binding of a kernel name (bake.vs host-kernel-exports today; A-LINK (i)'s kernel
member rows), else a named stub. MEASURED 2026-10-31 on the dev image d5b8d09f (no kernel member rows): every callee of
vars.vs `vr-find-str` (bnd_n, bnd_slot, vr-find-root and the fourteen ks shims) a stub, the shipped body's call `X …
kcall LEG!kernel.bnd_n` — what A-LINK (i) binds.

The C embedder shadows `fd_read` for fd 0 (the read point); every other fd is WASI's own, read through a three-line
trampoline module in the image's store (it imports the shared memory and the original `fd_read`, exports the memory and
a `fd_read` that calls through) — WASI's `fd_read` reads its CALLER's `memory` export, and called straight from a host
callback it has none: until 2026-10-31 every `slurp` in THE SESSION under vs-embed trapped `fd_read: missing required
memory export` (MEASURED on d5b8d09f).

Rows: `L <id> <thread> <k> <compile µs> <instantiate µs> <stubs> <arity>:<held|ran|ran-trapped> [<trap>]`,
`R <id> <thread> <k> <result word> <call ns>`, `X <id> <thread> <k> … <load|call> <why>`, and
`D <id> <modules> <eval µs> <load µs> <call µs> <total µs> ecall` (the request done).

## 7. Failure modes

- A function import nothing exports becomes a **named trap stub** that traps `LEG!<mod>.<name>` when called — THE
  LINK's rule (`LEG!<leg-name>`), so a record that never calls the leg runs.
- A memory, table or global import nothing supplies **refuses the load**: `X … load UNRESOLVED!<mod>.<name>`
  (`vs.load.module` status 2). A compile or link error refuses it with the engine's message (status 1).
- A trap in a form record's `$entry` at load is reported on the L row (`ran-trapped <trap>`) and leaves the record
  loaded; a trap in a call is an X row. Neither ends the session.

## 8. Measurements (verified here, 2026-10-30, this 4-core box, no cut running; `vs/term/hosts/c/build`)

`vs-embed bench` (Cranelift, the C API; 20 M calls, best of 3): direct call **0.75 ns**, `call_indirect` **1.47 ns**,
cross-instance (an imported function of another instance) **1.27 ns**; host→wasm call 234 ns; a 200-function module
(4,550 B) compiles in **11.5 ms** and instantiates in **18 µs**; futex wait woken from another thread's instance,
**180 µs** wake-to-resume. Winch (`--winch`, exceptions off): 1.88 / 3.20 / 2.20 ns, 10.8 ms, 22 µs. **Winch cannot run
the image**: wasmtime 45.0.1 refuses the exceptions proposal under Winch ("the wasm_exceptions feature is not supported
on this compiler configuration"), and the image needs it — so the engine that ships, and the one T-edit is measured on,
is Cranelift.

**V8** (`node vs/term/hosts/node/vs-load-node.mjs --bench <dir>` over the same fixture bytes, `VS_BENCH_EMIT=<dir>
vs-embed bench`): direct **0.32 ns** (inlined), `call_indirect` **1.52 ns**, cross-instance **1.34 ns**; host→wasm
16.7 ns; the 200-function module: `new WebAssembly.Module` 0.01 ms — V8 compiles lazily, so the cost moves to each
function's first call — instantiate 148 µs; futex across two Workers' instances 293 µs including the message's latency.
So on both engines a cross-instance call costs what an in-image indirect call costs: the loader is per load, never on
the call path.

**T-edit** (`vs/term/hosts/c/t-edit`, `date`-timed around one `ecall` per edit, warm session): **121–175 ms** end to
end over five edits of one def — compile in THE SESSION 110–164 ms (the session's own D row), load 3.0–3.5 ms (two
modules: compile 1.0–1.6 ms each, instantiate 59–139 µs each), first call 3–4 µs. Against the 1 s bar: under it by
~6×. The first request of a session also pays the image's own start (~650 ms).
Under the JS embedder (`VS_EMBED_HOST=node vs/term/hosts/c/t-edit`, same five edits): **56–95 ms** — compile in THE
SESSION 55–72 ms (the builder under V8), load 1.1–4.8 ms (module 24–142 µs, instantiate 33–88 µs each), first call
7–64 µs (V8's lazy tier-in).

## 9. Threat model (rule 9)

The loader is a door; this is what stands at it.

- **Who may load.** Only the image's own code (`vs.load.module`) and, in the dev embedder, whoever can write the
  embedder's stdin — the local user who started the session. The dev embedder opens no socket. A loaded record is
  code of the same authority as source typed into the session: the loader is not a boundary between the user and the
  session, and nothing in it pretends to be.
- **What a loaded record may reach.** Exactly its imports: the whole session memory (every value in the slab, read and
  write — no isolation between records, as between forms of one program), the members the image exports, and the
  table. No WASI: the embedder never hands a record a WASI import; the file system and clocks are reachable only
  through the image's own preopen and its own legs.
- **The shipped link is `:direct`.** Shipped artifacts import `wasi_snapshot_preview1` only (vs/CLAUDE.md); they import
  no `vs.load` group, so no embedder serves a load to them, and an image without the group cannot be made to load.
  The dev image (`:redef`, U2.3) is local.

## 10a. On U2.1's probe pair (`f2bd75f1172f880d`, 2026-10-30 3:10 PM ET)

- Legs resolve (above); forms that call legs run: `(defn te [x] [x x])` → `R … 24310352` (a vector), `[x [x 1]]` →
  `R … 24332816` — T-edit 124 / 164 ms for those edits.
- **The publication throws.** A def's form record calls `u.d1("user/idf", vs.core/rt-var-of-fn)` first — the name LAST,
  `(a0, name)` — and the function this pair's `u.d1` leg row named (`f6952`) is the name-FIRST dispatcher
  `leg:utility.call-by-name-1`, `u.f1`'s own: it read a0, the def's own name `user/idf`, as the callee's name and threw it.
  **CORRECTED 2026-11-09** (root-cause unit wf_49aa75d6-51d, skeptic CONFIRMED; §3's paragraph): the thrown word was the
  call's first ARGUMENT, not a missing name — this bullet's first reading ("no var `user/idf` exists, because the fn record,
  exporting only `$entry`, has no row: nothing put it in the table and no fn value names it") was wrong, and the same
  misreading sent the 2026-11-09 macro wall's first diagnosis after record-index drift (refuted). The same throw ended every
  direct call from a loaded record whose row named the dispatcher (`count`, `str`, `+`: each threw its first argument). The
  fix is THE LINK's — the nine name-last `u.d<n>` members in every pair (§3). Separately true of this builder: a row needs
  the record to export `invoke.d0–d3` (the emitter's, U2.3) and `vr-row-alloc` in the image (**absent from this builder**:
  no function in it reads or CASes cell 664 — the cut kept only `vr_store`'s write of 0 there; the by-index exports cover
  only the functions it kept).
- **The second thread.** This builder still defines its memory, so a worker gets no image instance and a record that
  calls a leg traps there `LEG!r.so` (§5).
- **The active segments, reproduced:** the same 7; at run time `@0` (init 17) reads 86→87 and `@65508` (init
  17,016,448) reads 86,107,744 — both mutated by the running session; `@508` unchanged. A second image instance would
  reset two live words.

## 10. Gaps, named (2026-10-30, against builder `84f500c18547ac32`)

- **The legs.** The image exports `memory` and `_start` only, so every leg import is a trap stub: a form record's
  publication traps at its first leg (`L … 0:ran-trapped LEG!r.so`, every edit in §8), and a fn that calls a leg
  (`(defn h3 [x] (inc x))`: `X … call LEG!r.so`, measured) traps when it reaches it. Only fns whose bodies call no leg (`x`,
  `(do x)`, `(let [y x] y)`) run today. Closed by U2.1's published members (branch `claude/mm-u2.1-hooks`, not yet
  pushed when this was written).
- **The table, the row word and the publication.** Today's image exports no `tbl`, no `f<i>`, no `vr-row-alloc`, and no
  record exports `invoke.d*`: the embedders carry §3's `c.*` rule, §4's fill and §5's imported memory (vs-embed.c
  `table_fill`, `worker_image`), **none exercised** until U2.1's cut; records are called by the embedder's `call`, not
  through a var (U2.1, U2.3). The loaded-record registry atom (§4.4) is unbuilt.
- **The image's own calls** (`vs.load.module`, `vs.load.sync`, `vs.thread.spawn`) are not wired in boot.vs; the read
  point stands in for `vs.load.module` and the embedder's `spawn` op for `vs.thread.spawn`.
- **Per-thread image instances** wait on the active segments (§5).
- **The browser embedder** is not built: `vs-load-node.mjs` is Node's (`node:wasi`, `node:fs`); the browser's is the
  same code over the page's Workers with a WASI shim and the module bytes fetched, never compiled on a main thread.
- **A zero-arity defn's fn record** would be run at load by the read-point kind rule (§2); `vs.load.module`'s `kind`
  argument closes it.
