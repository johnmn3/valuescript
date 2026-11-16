# 06 — Built for cohost: the `:clj` body, Eve as the data backend, threads, code and profile caches

Research report 06 for the TeaVM `:clj`-leg compiler scope. Written 2026-11-10, 10:10–10:40 ET, worktree
`/home/user/mb931` (branch `lane-m/cohost-on-eve-0931`). Probes ran 10:21–10:25 ET on Node v22.23.4 (V8 12.4),
load average 0.33–1.78. Provenance tags: **[ran it]**, **[read in source: path:line]**, **[read in doc: path]**,
**[cited: URL]**, **[inference]**. Read-only on the repo except this file; the probe sources are reproduced in
Appendix A so they can be re-run.

## Summary

The TeaVM body should be a cohost `:clj` seat whose Clojure object graph lives on its own Wasm GC heap (one instance
per thread) and whose shared state lives in Eve, in a **second, imported, shared linear memory** beside TeaVM's own
private memory. I measured that shape on this box: two instances of one compiled module, in two Node workers,
importing one shared memory as memory index 1, ran 2,000,000 concurrent atomic adds and 400,000 contended CAS
increments with exact results, and one instance blocked in `memory.atomic.wait32` was woken by the other's
`memory.atomic.notify` [ran it]. Uncontended atomic adds cost 9.6–13.6 ns and loads 0.6–1.4 ns. The same operations
through a JS import (`Atomics` on the SharedArrayBuffer) cost 13–14 ns per add and 10–11.5 ns per load [ran it].
Route 2's JavaBox device path needed ~210 µs per atomic operation [read in doc: STATUS.md bank 18]. That is about four
orders of magnitude. TeaVM 0.14.1 cannot emit this yet: its Wasm model has one memory and no atomic instructions
[read in source]. But it does support `@Import` natives on the Wasm GC target, so a region adapter can start on
imports and move to direct memory instructions once the fork's emitter learns memory indices and the `0xFE` atomics.
Eve already ships Clojure collection types that implement `clojure.lang` interfaces over slab blocks (`EveHashMap`
implements `IPersistentMap`, `ILookup`, `IFn` and the rest) [read in source: eve/src/eve/map.cljc:1082-1248]. So "Eve-backed
collections" is not new design. It is AOT-compiling Eve's existing deftypes into the TeaVM image and making their
block reads cheap. Eve's own JVM measurements show where the time goes: about 10–15 slab reads per lookup, a
Murmur3 hash, and a linear in-node key/value scan [read in doc: eve/doc/jvm-heap-grade/REPORT.md, STEP3-REPORT.md].
Those are exactly the things an owned compiler can intrinsify: constant offsets, plain loads on published blocks,
compile-time hashing of literal keys, and type-id-guarded dispatch. The code cache and profile store fit Eve as
content-addressed values in atoms, with no counters, journals or scans. Two pieces of the classic VM toolkit do not
fit the memory law literally: per-thread accumulating profile counters, and a per-node key-position cache. I propose
compliant shapes for both and flag them for the operator. The biggest structural finding is upstream of the compiler:
cohost's `:clj` seat boots by `eval` and serves the mailbox by `eval` of form text, and both need run-time class
creation, which TeaVM cannot do (Stage 3). The body should therefore take cohost's facilities AOT, carry `:clj`
branches as pre-compiled functions addressed by content ID, and keep run-time `eval` for the REPL until Stage 3 lands.

---

## 1. What "the `:clj` body" must expose to cohost, and how a TeaVM body does it

### 1.1 The contract today

| Surface | What it is | Where |
|---|---|---|
| Seat key | cohost's JVM adapter names itself `:clj`; the cohost target key for the reference JVM is `:jvm`. IMPL-PLAN's house tag for the JVM seat is `:clj`, and it adds that "no wasm-JVM tag exists anywhere ... and none is invented" | [read in source: cohost.cljc/src/cohost/hosts/jvm.clj:15]; [read in doc: cohost README "Choosing a runtime"]; [read in doc: IMPL-PLAN.md §3] |
| Default flow | Operator 2026-11-09: the JVM body is the default flow (`:jvm` and unconditioned code); `#?(:vs …)` reaches the VS host; `#?(:lpy …)` reaches basilisp. Operator 2026-11-10: "the JVM impl ... will be the `:clj` branch of the cljc flow from the head", and the TeaVM setup "will be the core of our :clj leg" | [read in doc: RULING-DEFAULT-FLOW.md]; task brief |
| Adapter capabilities | about 60 named capabilities (`:eval`, `:read-forms`, var/namespace ops, binding frames, `:thread-spawn`, `:thread-self`, `:realm-submit`, `:doorbell*`, `:http-*`, ...) | [read in source: cohost.cljc/src/cohost/adapter.cljc:28-119] |
| Atom layer | cohost's `clojure.lang.Atom` is filled by Eve atoms through a seat factory `{:make-atom :make-tier-atom :frame-atom :registry-atom :eve-value?}`; the namespace/var registry is itself an Eve atom in a STARTUP domain | [read in source: cohost.cljc/src/cohost/atom.cljc:1-70, 763-775; atom_eve.clj:1-60] |
| Mailbox | `cohost.bodies/call`: request `{:id :from :form <string> :ns}` conj'd onto the callee's `:disk`-tier inbox atom; the callee **evaluates the form text** and assoc's `{:value v}` or `{:error …}` into the replies atom; the caller polls by count | [read in source: multi-bodied/src/cohost/bodies.cljc:1-80] |
| Seals and digests | seal = `{:ptr :blocks :name-hash :digest}`; digest = SHA-256 over canonical codec bytes at a quiesced, epoch-checked root, never raw slab bytes | [read in doc: IMPL-PLAN.md §2.1; STATUS.md bank 16] |
| Region contract | one fixed table: open/map, i32/i64 load-store-CAS-add, byte copy in/out, wait/notify, force | [read in doc: IMPL-PLAN.md §1, §3]; [read in doc: eve/doc/architecture.md "IMemRegion"] |

### 1.2 What changes on a TeaVM body

**(a) Region access: memory, not files.** Route 2's JavaBox body could only reach the common memory through the one
outward path the unmodified artifact had: file calls on host-registered character devices `/dev/evemem` and
`/dev/eve` [read in source: eve/adapters/region/javabox-dev/src/eve/region.clj:1-40;
multi-bodied/route2-javabox/region-table.mjs:1-55]. That cost ~210 µs per atomic operation [read in doc: STATUS.md
bank 18]. A TeaVM body is our own compiled module, so it can import the Eve memory directly. The Stage 1 module
already imports one memory, `(import "env" "memory" (memory 40 32768))`, with 47 function imports and 2 globals
across the modules `teavm*`, `env` and `wasm:js-string` [ran it: `wasm-tools print` on
`/home/user/w/tvm1/out/bench/classes.wasm`]. That memory belongs to TeaVM's own allocator (`Heap.alloc/release`,
exported as `teavm.malloc/free/realloc`). The Eve region must be a *second* memory:

| Memory | Owner | Shared | Allocator |
|---|---|---|---|
| 0, `env.memory` | TeaVM runtime of this instance | no | TeaVM `Heap`, whose free list is **intrusive** (free records hold `HeapNode` links inside the freed block) [read in source: srcjar/core/org/teavm/runtime/heap/Heap.java:227-256] |
| 1, `eve.region` (proposed) | Eve, across every body, thread and process | yes | Eve's slab allocator: bitmaps plus out-of-band coalescing descriptors [read in doc: eve/doc/architecture.md "The Slab Allocator"] |

The separation is not cosmetic. TeaVM's intrusive free list would break rule 12 ("free lists are external /
out-of-band, never intrusive") if it ever ran over Eve memory. With two memories it cannot [inference from the two
sources above]. TOPOLOGY D-T5 already states the general rule: "a body must never allocate *from* the shared region"
[read in doc: TOPOLOGY.md D-T5].

**Measured feasibility (probe M1, Appendix A).** One Wasm GC module (a struct type plus `struct.new/get`) imports a
private memory and a shared memory `(memory $eve 1 1024 shared)`. It was compiled once and instantiated in two workers
[ran it, three runs, load 1.46–1.78]:

| Measurement | Result |
|---|---|
| 2 × 1,000,000 `i32.atomic.rmw.add` on one word, concurrent | word = 2,000,000, exact in 3/3 runs |
| 2 × 200,000 CAS-increment loops on one word | word = 400,000, exact in 3/3; 205–45,099 retries per worker (real collisions) |
| `memory.atomic.wait32` in worker 0, `memory.atomic.notify` from worker 1 after 300 ms | wait returned 0 ("ok") after 300 ms; notify woke 1 |
| uncontended atomic add | 9.6–13.6 ns/op |
| contended atomic add (both workers on one word) | 10.7–94.1 ns/op |
| plain `i32.load` / `i32.atomic.load` from memory 1, after warm-up | 0.57–0.94 / 0.70–1.37 ns/op |
| same ops through a JS import doing `Atomics.add` / `Atomics.load` on the SAB (probe M2) | 13.0–13.9 / 9.8–11.5 ns/op |

So shared-memory atomics plus wait/notify work across Wasm GC instances on the Node we run, with no device layer.

**(b) TeaVM cannot emit (a) yet.** The Wasm model's memory-access expressions carry no memory index
(`WasmLoadInt32` has alignment, index, offset and subtype only) [read in source:
srcjar/core/org/teavm/backend/wasm/model/expression/WasmLoadInt32.java:20-35]. The expression directory has no atomic
instruction class [read in source: `ls backend/wasm/model/expression`]. The binary renderer writes exactly one memory
import [read in source: backend/wasm/render/WasmBinaryRenderer.java:170-190]. Two staged paths follow:

- **Stage A: an `eve.region` import group.** TeaVM's Wasm GC generator honors `@Import(module, name)` on static
  native methods [read in source: backend/wasm/generate/methods/WasmGCMethodGenerator.java:226, 557-560]. A Java
  class `EveRegion` with `@Import(module="eve", name="i32_cas")`-style natives, satisfied by the embedder over the
  shared buffer, is exactly the fixed `eve.region` table the minimal-embedder ruling already names [read in doc:
  IMPL-PLAN.md §1]. Measured cost: ~10–14 ns per op [ran it, M2]. On Node the satisfier is the JS wrapper (vs/CLAUDE.md:
  "For node, we can use JS"); on wasmtime it is the Python/C-API embedder [read in doc: vs/CLAUDE.md "Host
  capabilities"].
- **Stage B: direct memory instructions.** The fork adds a memory index to `WasmMemoryAccess`, an atomic expression
  family (`0xFE` prefix: load/store/rmw/cmpxchg/wait/notify) and a second memory import. An intrinsic factory then
  lowers `EveRegion.*` to `i32.atomic.*` / `i32.load` on memory 1. TeaVM has the plugin hook for this:
  `TeaVMWasmGCHost.addIntrinsicFactory` / `addIntrinsic` [read in source: backend/wasm/TeaVMWasmGCHost.java:29-31],
  and `AddressIntrinsic` is the existing precedent that lowers `Address` to loads and stores [read in source:
  backend/wasm/intrinsics/AddressIntrinsic.java]. Measured gain over Stage A: loads go from ~10 ns to ~1 ns; adds stay
  about the same [ran it]. Effort: unknown until the emitter patch is written. Its surface is three model classes and
  the renderer's opcode table.

A side note for the fork. With `sharedMemory`, the renderer writes the *minimum* size as both minimum and maximum
(`section.writeLEB(module.getMinMemorySize())` twice) [read in source: WasmBinaryRenderer.java:179-182]. That
limit has to be fixed before any TeaVM-owned shared memory can grow.

**(c) Region layout: Route 2's, not Route 1's.** Route 1 grew windows by allocate-new + copy and never returned the old
allocation. It died at 28 MB of value against a 512 MB memory [read in doc: STATUS.md bank 16]. Route 2's region table
gives each named window a fixed base and a reservation, grows in place, and relies on the OS's lazy commit. It
carried 160 MB [read in source: region-table.mjs:30-45; read in doc: STATUS.md bank 19]. Memory 1 should use the
Route 2 directory layout: header, directory, slot table, data. Every instance then sees one address per window name,
and a grow of a shared `WebAssembly.Memory` is visible to every instance importing it [inference: wasm shared-memory
semantics; teammate report 03 §3.5]. Above 4 GiB, memory64 is required. Its V8 cost is unmeasured here [read in doc:
03-wasm-platform.md §3.6].

**(d) Durability.** Within one process, force means copying dirty windows to files and fsync-ing, with a manifest
rename as the commit point, as Route 2 does [read in source: region-table.mjs:46-55]. Across processes on one machine
there are two ways. One is to map the domain file itself as the shared memory; Node cannot do that without a native
addon (`native/mmap_cas.cc` is Eve's N-API addon for exactly this) [read in doc: eve/doc/architecture.md "On disk"].
The other is to keep the snapshot handshake. Which one Node can do for a WebAssembly.Memory, as opposed to an
ArrayBuffer, is unknown until probed: an mmap'd external buffer cannot back a `WebAssembly.Memory` through any public
V8 API I know of [inference, unverified].

**(e) Digests.** The digest needs SHA-256. TeaVM's classlib has no `java.security.MessageDigest`: the package holds
only access-control classes [read in source: srcjar/classlib/org/teavm/classlib/java/security/]. Eve's `:jvm`
`crypto/java` adapter therefore will not compile as is. The body needs a `crypto/teavm` adapter: a pure-Java
SHA-256, or an import in the region's group [inference].

**(f) Eve's host row.** Eve is portable by construction. A host is a list of adapter roots in `eve/hosts.edn` [read in
doc: eve/adapters/README.md]. The `:jvm` row lists 17 roots [read in source: eve/hosts.edn:5-8]. A `:teavm` row
would keep the shared ones (core/clojure, completion/clojure, coll/jvm, codec/byte-array, int32/jvm, types/jvm,
slab-io/protocol) and replace the four that name JVM facilities TeaVM lacks or cannot run:

- region: the JVM's uses `ByteBuffer`/VarHandle/`FileChannel.map`;
- crypto;
- process: heartbeat timer, `create-exclusive!`;
- thread: `Thread.start` does not run in one instance.

That the remaining roots compile under TeaVM is unknown until built. TeaVM's precise analysis already fails on
clojure.core alone [read in doc: task brief; 01-teavm-internals.md].

**(g) `eval`: the structural gap.** cohost's `:clj` seat does two things at run time that need class creation:

1. **Boot.** `cohost.boot` evaluates each top-level form of stock `core.clj`, rewritten, into the namespace
   `cohost.core` through the adapter's `:eval` [read in source: cohost.cljc/src/cohost/boot.cljc:1-12]. On the JVM,
   `:eval` is `clojure.core/eval` [read in source: adapter.cljc:347], which defines classes.
2. **Serving.** `cohost.bodies` evaluates the request's form text [read in source: bodies.cljc:24-31].

On TeaVM neither works until Stage 3 (one-class compilation or an interpreter) [read in doc: task brief; TEAVM-E1-E2.md].
Proposal, in order of independence from Stage 3:

1. **The head on the TeaVM body is its AOT `clojure.core`.** cohost's `:jvm` target *is* real Clojure: "the real
   `clojure`, which every check compares the other runtimes with" [read in doc: cohost README]. Stage 1's
   `clojure.core` is stock `core.clj` compiled by Clojure's own compiler [read in doc: TEAVM-STAGE1.md]. The cohost
   double boot (`cohost.core` over the host's `clojure.core`) is the shape for non-JVM hosts. On a JVM seat it only
   re-proves the reference. So the TeaVM body takes cohost's **facilities**, not a second core: the atom layer, the
   thread layer, `cohost.bodies` and the registry atom, all AOT-compiled into the image [inference]. This also
   avoids the path bank 20 measured as "fast and WRONG" (a replayed cohost boot on the JVM seat) [read in doc:
   STATUS.md bank 20].
2. **Fill `clojure.lang.Atom` by class shadowing, not codemod.** STATUS bank 19 measured cohost's JVM atom seam as
   half-engaged: `(clojure.lang.Atom. x)` is Eve-backed, `(atom x)` is not [read in doc: STATUS.md bank 19]. The
   TeaVM build already shadows 7 TeaVM classes and stubs 41 JDK classes [read in doc: task brief;
   multi-bodied/teavm/fix, stubs]. Shadowing `clojure.lang.Atom` (and `Agent`, the `Thread`/executor stubs) with
   classes that delegate to cohost's atom/thread layers puts "Eve's facilities behind the Java facade", which is the
   closure-seam ruling cohost.atom cites [read in source: atom.cljc:1-10]. It does so for every caller, including
   direct-linked core fns. Whether a shadowed `clojure.lang.Atom` breaks direct-linked call sites is unknown until
   built.
3. **`:clj` branches as content-addressed functions.** For a `.cljc` program, every `#?(:clj …)` branch is known when
   the TeaVM image is built. The v1 resolver lowering (Phase 3) can compile each branch into the image as a fn named
   by the CID of its form plus its locals, and send `{:call <cid> :args [...] :frame …}` instead of form text
   [inference]. That needs no run-time eval. It adds one request shape to `cohost.bodies`, `{:var sym :args}` /
   `{:cid … :args}`, beside the existing `{:form …}`.
4. **Run-time `eval`** (REPL, form-text requests from other bodies) stays the Stage 3 problem, routed through the
   same code cache as everything else (§4).

### 1.3 Proposed `:clj` body surface (TeaVM), as a table

| cohost surface | TeaVM body implementation | Depends on |
|---|---|---|
| seat key | `:clj` (reader feature); cohost target alias `:jvm`; default flow per the 2026-11-09 ruling with TeaVM in JavaBox's place [inference by substitution] | — |
| region | `eve.region` import group (Stage A) → memory-1 intrinsics (Stage B) | fork emitter for B |
| atom factory | the `cohost.atom-eve-file`/`-sab` hosting pattern [read in doc: IMPL-PLAN.md §2.2] AOT-compiled; `clojure.lang.Atom` shadowed | Eve `:teavm` row |
| registry atom | as today (STARTUP domain); also the restore source for pre-init (§4.4) | — |
| mailbox serve | `{:cid}`/`{:var}` requests now; `{:form}` after Stage 3 | resolver lowering |
| `:thread-*`, `:realm-submit`, `:doorbell*` | §3 | scheduler, continuations |
| digest | `crypto/teavm` SHA-256 | — |
| `:eval` | unsupported until Stage 3; loud refusal naming the gap, never silent | Stage 3 |

---

## 2. Eve-resident data vs Wasm-GC-heap data

### 2.1 The two heaps, and the rule that governs the crossing

- A TeaVM instance's Clojure objects are Wasm GC structs: confined to one instance, one thread, collected by the
  engine [read in doc: 03-wasm-platform.md §3.5 (teammate, [ran it] there)].
- Eve values are trees of blocks in shared linear memory, path-copied on write, reclaimed by the retire walk [read in
  doc: eve/doc/memory-model.md "The model"].
- The crossing is defined already: "an atom's boundary is crossed only by deref and swap"; "plain deref materializes
  recursively"; `$` is "a bounded, pinned evaluation region in which lazy navigation is permitted ... what exits the
  region materializes" [read in doc: vs/docs/contention-domains.md §1, §5]. Eve: "`@a` materializes the value into
  the host's own collections under a pin ... Lazy, zero-copy access ... is `swap!`'s function argument and the read
  region `$`" [read in doc: eve/doc/memory-model.md "Reading eve values"].

So a value **in an Eve atom** is never copied between bodies: every body reads the same blocks in place. A value
**materialized by deref** is a copy into that body's GC heap. That is the contract, not an inefficiency to remove
silently.

### 2.2 Eve-backed Clojure collection types already exist

`eve.map/EveHashMap` is an `eve/deftype` over `[^:int32 cnt ^:int32 root-off]` that implements `Counted`, `Seqable`,
`IMeta`, `IObj`, `ILookup`, `Associative`, `IPersistentMap`, `IPersistentCollection`, `IReduce`, `IReduceInit`,
`IKVReduce`, `IHashEq`, `IFn`, `MapEquivalence` and `IEditableCollection`, with a `TransientEveHashMap` [read in
source: eve/src/eve/map.cljc:1082-1248, 1365-1383]. The vector, set, list, int-map, red-black sorted collections and
RRB vector follow the same pattern [read in doc: eve/doc/architecture.md "System Layers"; collections.md]. Inside a
`$` region or a `swap!` fn they are what Clojure code sees [read in doc: eve/doc/collections.md "How EVE Data
Works"]. **So the TeaVM body does not need new collection types.** It needs Eve's deftypes compiled into the image,
their `ISlabIO` reads reaching memory 1 cheaply, and the compiler treating them as first-class [inference].

### 2.3 Where Eve collection time goes (measured on HotSpot, the reference)

From Eve's JVM heap-grade study (OpenJDK 21, quiet box) [read in doc: eve/doc/jvm-heap-grade/REPORT.md §1-2,
STEP3-REPORT.md §3-4]:

| Operation | Eve before step 3 | Eve after step 3 | stock Clojure |
|---|---|---|---|
| map get, 100-map, direct | 0.77–1.10 µs | 0.40–0.45 µs | ~34 ns |
| vec nth, 1k | ~0.32–0.43 µs | ~0.22 µs | ~35 ns |
| `(get @a k)`, plain deref of 100-map root | 54–65 µs | (not addressed) | ~40 ns |
| same, in an open guard extent | 1.45–1.69 µs | 0.68–0.85 µs | — |
| `swap! inc` | 21–25 µs | (write path not addressed) | ~32 ns |

Anatomy before step 3: "A lookup makes about 10–15 slab reads." Each read went through protocol dispatch, a
class/block decode, a second protocol dispatch, and a volatile VarHandle load. Murmur3 over 6 bytes took 175–250 ns,
and `read-u8` allocated a byte array per call. Decoding the value was ~5% of the lookup [read in doc: REPORT.md §2].
After step 3, two walls remain: (1) one region call per read that the shared/host layering requires, and (2) "the
linear KV scan (the format needs it)": `kv_pos` was 288 of 862 top-frame samples [read in doc: STEP3-REPORT.md §4].

### 2.4 What the owned compiler can do for Eve collections

Each item is an [inference] on how the compiler could serve the measured anatomy. None has been built.

| # | Optimization | Targets (from §2.3) | Memory-law status |
|---|---|---|---|
| C1 | **Region read intrinsics.** `node-u8/i32/bytes-equal` lower to `i32.load8_u/i32.load` on memory 1 at base + constant field offset; no protocol hop, no region object. This removes wall 1 at the compiler, where the shared code cannot name the host. | 10–15 reads per lookup; measured floor ~1 ns/load [ran it], so the loads of a 12-read lookup are on the order of 12 ns | Compliant. Plain loads of published blocks are what STEP3 already licensed: "a published node is written before its pointer is published and read after the reader acquired that pointer" [read in doc: STEP3-REPORT.md §4] |
| C2 | **Slab-qualified offset decode inline.** `[class:3 \| block:29]` → `base[class] + block*size[class]`, bases as instance globals refreshed on region growth (Route 2 layout: bases never move, §1.2c) | every pointer chase | Compliant (globals hold addresses, not values) |
| C3 | **Compile-time key encoding and hashing.** For a literal key (`(:k42 m)`, `(get m "x")`), `serialize-key-bytes` and `portable-hash-bytes` (Murmur3, deterministic on every host) run at compile time; the code carries the hash and the key bytes as constants | hash 58 ns after step 3 (175–250 before) + encode 36 ns [read in doc: REPORT.md §2, STEP3 §3] → 0 for literal keys | Compliant (constants in code) |
| C4 | **Type-id guards as hidden classes.** Every Eve block begins with a type byte (`EveHashMap-type-id 0xED`) [read in source: map.cljc:49]. Speculate on a type id at a call site, guarded by one `u8` load and compare, then inline the HAMT walk; deopt on mismatch (teammate report 02's guard/deopt loop) | protocol dispatch per call | Compliant |
| C5 | **Pin-region inference.** When `(get @a k)`'s deref'd value provably does not escape and is consumed only by reads, the compiler may navigate in place under a pin instead of materializing. This is semantically equal because a pinned epoch's value is immutable. The extent must be bounded: no blocking calls or unbounded loops inside, because an open pin blocks reclamation (measured: 99 blocks held on the zero queue while an extent stayed open) [read in doc: jvm-heap-grade STATUS.md step 2 "Pin-lifetime hazards"] | 54–65 µs → about the 0.7–2 µs guarded class [read in doc: STEP3 §3] | Compliant **if** pins stay the existing epoch pin and are released by the thread that took them (hazard (2) in the same STATUS: pins keyed by thread id) |
| C6 | **Swap fast path.** `swap!` on a known root: `i32.atomic.rmw.cmpxchg` on the slot word, retire plan inline | 21–25 µs `swap! inc` (write path, unaddressed in Eve's study) | Compliant if the walk stays VSv1's exactly: the compiler may inline it, never replace it |
| C7 | **KV position in node.** Removing wall 2 needs a format change (an offset table) or "a per-node position cache (new state)", which the study's author stopped at because "the memory rules ... do not license [it] without a ruling" [read in doc: STEP3 §4] | 33% of lookup samples | **Operator question Q2** |

No copying across bodies: C1–C6 read the shared blocks in place, and nothing in them needs a body-local copy of Eve
data [inference].

### 2.5 What stays on the GC heap

Run-time-only things stay on the GC heap: closures, host objects, transients the program keeps local, lazy seqs in
flight, and anything Eve's codec refuses ("a fn, a host object, an atom: value->eve-bytes throws") [read in source:
cohost/atom.cljc:15-20]. cohost's atom layer already gives a host-only root a "host seat" (`:gate :host`). That
transition is one-way and is refused loudly by tier promotion [read in source: atom.cljc:20-30]. The TeaVM body
inherits that rule unchanged.

---

## 3. Threads

### 3.1 Two options, one choice

| | One instance per thread, Eve in shared linear memory | Shared-everything threads (shared GC structs) |
|---|---|---|
| Status | runs today on Node 22: probe M1 [ran it] | Phase 1; `shared` struct runs on Node 22 only behind `--experimental-wasm-shared`; no engine ships it [read in doc: 03-wasm-platform.md §3.5, teammate [ran it]] |
| Cross-process / cross-host | yes: Eve's bytes are one format on every host [read in doc: eve/doc/architecture.md goal 3] | no: GC structs cannot be mmapped, journaled, or read by a basilisp or let-go body |
| Memory law | Eve's walk governs shared data | a shared mutable object graph outside atoms; contradicts "atoms all the way down" and the contention-domain frame ("what travels between atoms is values") [read in doc: contention-domains.md] |
| Cost | Clojure object graph duplicated per thread; values cross only through Eve | — |

**Recommendation:** one instance per thread, Eve as the only shared data. If shared-everything ships, the one
compatible use is sharing **code** (shared functions, tables, vtables) across instances to cut per-instance
footprint, not sharing data [inference]. That keeps "isomorphic across threads, processes and nodes": the shared data
substrate is the same bytes in every topology.

### 3.2 One compiled module, many instances (the code half of "one cohost")

Measured on the fresh Stage 1 build (`/home/user/w/tvm-fresh/out/classes.wasm`, 11.8 MB, the bench program) [ran
it, two runs, load 0.43–0.99]:

| Path | Time |
|---|---|
| `WebAssembly.compile` of the bytes | 69.5 / 82.1 ms |
| TeaVM `load` from bytes on the main thread (compile + glue + instantiate) | 270.4 / 254.4 ms |
| TeaVM `load` in a worker from the compiled `Module` posted by structured clone | 84.2–105.3 ms |
| `v8.serialize(module)` | returns 2 bytes, i.e. not a serialized module on Node 22 |

So within a process, compile once and instantiate per thread: about 2.5–3× less load time per extra thread.
Across processes, Node 22 offers no wasm code-cache serialization I could use, so the cross-process cache holds wasm
**bytes** (wasm-opt'd), not engine code (§4) [ran it].

### 3.3 Where cohost's scheduler meets continuations

cohost's thread layer is one portable implementation over three leaf capabilities, `:thread-spawn`, `:thread-self`
and the doorbells. Work crosses realms on a seat with several heaps only as data: "its form, the values of the locals
the form names, and the binding frame ... a plain closure is refused" (`:realm-submit`) [read in source:
cohost/thread.cljc:367-391; adapter.cljc:84-89]. On a TeaVM body there are two kinds of thread:

1. **Parallel threads = instances.** A new instance of the same compiled `Module` on a worker. A thunk cannot cross,
   but **its class can**: every instance has the same classes, because they are the same module. So the TeaVM body's
   `:realm-submit` can carry `{fn-class, captured field values as Eve values, binding frame}` with no eval. The
   compiler generates one capture/restore pair per fn class; TeaVM's reflection is too thin to do it generically
   [inference]. A fn that captures an unrepresentable value returns `false`, and the closure runs locally: cohost's
   contract exactly [read in source: thread.cljc:384-391]. This is VS's `__fn:cid + __closureSlots` design with
   classes in place of source [read in doc: /home/user/mb931/CLAUDE.md rule 11]. A run-time-defined fn class must be
   in the code cache (§4) for the receiving instance to late-link it.
2. **Virtual threads = continuations inside one instance.** `future`, `agent` sends and blocking waits on a one-thread
   seat need a continuation per task, scheduled by cohost's pump (TOPOLOGY: "the pump is not a control channel ... it
   belongs to the embedding program") [read in doc: TOPOLOGY.md]. Stage 1 made TeaVM's async primitives synchronous
   ("a contended monitor, `wait` or blocking-queue take ... throw") [read in doc: STATUS.md bank 21]. Virtual
   threads therefore need either the coroutine transform back, selectively for methods reachable from a park point,
   or JSPI. Teammate report 04 found JSPI unflagged on Node 24.22.1 and only the old flagged API on Node 22, and maps
   Loom to JSPI now and WasmFX later [read in doc: 04-jvm-goodies.md summary item 3; 03-wasm-platform.md §3.4].

**The wait rule** (TOPOLOGY D-T1/D-T2, "every wait must be a yielding wait") becomes concrete: an Eve wait on a word
(region `wait32`) or a doorbell wait on a thread that has other runnable continuations parks the continuation and
registers the word with the pump. The pump wakes it with `Atomics.waitAsync` or on notification. Only an instance
with no other runnable continuation may block in `memory.atomic.wait32`, which probe M1 shows working across
instances [ran it; inference for the policy]. In the process/worker binding a blocking wait is sound; in the
one-thread binding it never is. That is TOPOLOGY's topology-parameterized wait discipline, applied to the TeaVM body.

**Carrier/virtual mapping (Loom vocabulary):** carrier thread = instance on a worker; virtual thread = continuation;
park = yield to cohost's pump; unpark = an Eve word changes. Thread identity for Eve's epoch pins is per instance:
pins are keyed by thread id (hazard noted in Eve's guard study) and must be released on the thread that took them
[read in doc: jvm-heap-grade STATUS step 2]. A continuation that migrates between instances while holding a pin is
forbidden. The compiler must reject or release-before-park any pin region (C5) that contains a park point
[inference].

### 3.4 "Runtimes sharing a thread share one cohost program"

Operator: "they might as well somehow be in the one cohost program, with shared cohost facilities between them,
rather than separate instances in memory" [read in doc: RULING-DEFAULT-FLOW.md, 2026-11-09 22:10]. For a TeaVM body
co-resident with VS (the neck) on one thread, I see three levels. The first two are achievable without a language
bridge.

1. **Shared cohost state:** registry, mailbox, thread table and atom domains are Eve atoms. Co-resident bodies
   already share them by construction [read in source: atom.cljc registry; bodies.cljc].
2. **Shared memory:** the TeaVM instance imports VS's shared memory as its memory 1 (VS's Eve region is "an address
   in the program's linear memory") [read in doc: eve/doc/architecture.md region table]. One memory, two modules,
   zero copy [inference from probe M1's two-module shape].
3. **Shared cohost code:** one compiled cohost-facilities module (for example the VS build of cohost's mailbox,
   scheduler and atom layer) whose exports the TeaVM body imports in place of its own copy. That makes the facilities
   literally one program per thread. It also makes the TeaVM body's facilities depend on VS's calling convention and
   values, which are not Wasm GC objects. Feasible as Eve-value-in, Eve-value-out calls; cost unknown until
   prototyped [inference].

---

## 4. Code cache and profile store in Eve

### 4.1 What is cached, keyed by content

| Artifact | Key (CID = SHA-256) | Value | Producer |
|---|---|---|---|
| base image | CID of (input jars' hashes, cohost/Eve source pins, TeaVM fork commit, build flags, frozen profile CID) | wasm bytes (wasm-opt'd), its class-name table, its type-id table | build machine (TeaVM on a stock JVM, ~34 s per build [read in doc: STATUS.md bank 21]) |
| late-linked class module | CID of (base CID, class bytes) | wasm module; E1 showed late-linking works with ~2–5 KB shared type material per module [read in doc: STATUS.md bank 21; TEAVM-E1-E2.md] | Stage 3 compiler |
| optimized method module | CID of (base CID, method, profile snapshot CID, assumption set) | wasm module plus its deopt metadata | tier-2 compiler (teammate report 02) |
| `:clj` branch fn | CID of (form, locals) | class name in a base image | build |
| post-init data | CID of the registry snapshot | Eve value (§4.4) | first boot / build |

The index is an Eve atom in a `:disk`-tier "code" domain: `{cid {:kind … :inputs … :bytes <ref>}}`. Writers
`swap!`; readers deref under a pin. Content addressing makes concurrent identical compiles converge: both writers
produce the same CID, and the second swap is a no-op or a lost CAS that frees its own attempt [read in doc:
eve/doc/architecture.md "Reads and the CAS Loop"]. Over the network tier, Eve's net atoms already move blobs
direct, by SHA-256 key, through presigned URLs, and check every blob against its key [read in doc:
eve/doc/network-atoms/README.md]. Module bytes across nodes are exactly that case. "One cohost, isomorphic across
threads, processes and nodes" therefore maps to one index value read by threads (memory), processes (disk domain) and
nodes (net atom) [inference].

Where the bytes live. On disk they can be Eve byte-array values in the overflow class: a 3.8–13 MB module is far
below the 160 MB value Route 2 carried [read in doc: STATUS.md bank 19]. Store cost in Eve's overflow allocator is
unknown until measured. Across nodes they are blobs (Eve's own rule). I do not recommend a side directory of
`<cid>.wasm` files indexed by an Eve atom for the disk tier. It is workable, but rule 26 forbids out-of-band stand-ins
for Eve functionality, and the disk tier can hold the bytes in band [read in doc: /home/user/atom.broker/CLAUDE.md
rule 26; inference].

### 4.2 Who compiles: a compiler body

TeaVM's in-wasm compiler took 0.67 s per class regardless of size [read in doc: task brief; STATUS.md bank 21]. A
**compiler body** is a TeaVM-compiled instance whose `serve` loop takes `{:compile …}` requests from a mailbox atom
and writes the result CID into the index [inference]. It uses the same `cohost.bodies` data plane as any cross-body
call, so compilation sits off every mutator thread and is shared by every process that sees the domain. Installing
code is per instance:

1. an instance notices that the index or a code-table atom changed, by an epoch check at a safepoint (teammate report
   02's post-call epoch check);
2. it instantiates the module;
3. it swaps its own funcref table slots.

Table slots are engine state, not Eve memory.

### 4.3 Profile store

Proposed shape [inference]:

- **Collection.** Each instance accumulates in a per-thread structure on its own GC heap: call counts, receiver
  type-ids per site, branch counts. It is named `ThreadUnsafeProfile…` per rule 12's naming rule. It is never shared
  and never published as a reference.
- **Publication.** At a tier-up decision, or after N safepoints, the thread **builds an immutable profile value**
  and `swap!`s it into the profile atom for its base CID with `merge-with +` (a G-counter merge, commutative and
  idempotent per publication ID). It then drops its structure and starts a fresh one. Nothing is zeroed or reused.
- **Consumption.** A tier-2 compile reads a **snapshot**, the atom value at a pinned epoch, and records its CID as a
  compile input. A rebuilt image with the same profile CID is byte-reproducible.
- **Sharing.** Disk domain across processes, net atom across nodes. Leyden's training-run cache is the published
  analogue (teammate report 04 item 1).
- **Write rate.** One swap per publication. An Eve `swap!` with a map assoc on a 100-entry root cost 139–185 µs on
  the JVM [read in doc: jvm-heap-grade REPORT §1], so publications must be coarse (per tier-up or per second),
  never per call.

### 4.4 Pre-cache start-up

Measured today: ~350 ms load + ~230 ms namespace init [read in doc: task brief]. Of the load, compile is 70–82 ms and
the rest is glue + instantiate, and a worker from a shared Module loads in 84–105 ms [ran it, §3.2]. The pieces:

- **Bytes:** the base image from the code cache, compiled once per process, shared to workers as a `Module`.
- **Namespace init.** The GC heap cannot be snapshotted in wasm, so Leyden's archived heap has no direct analogue
  [inference]. The registry atom already holds `{ns {var entry}}` with data roots as values and fn roots as host
  residents [read in source: atom.cljc doc]. On a TeaVM body, fn roots are AOT classes (constructible by name), and
  data roots can be read lazily from Eve. Restoring namespaces from the registry instead of running each ns's init
  is plausible. Whether it beats 230 ms is unknown until measured: most of clojure.core init is fn construction
  and interning, not data [inference]. The cheaper first measurement is how much of the 230 ms TeaVM's own
  class-initializer preevaluation could absorb at build time (teammate report 01/04 territory).

---

## 5. The Eve memory law, checked element by element

The law, as bound for this report: atoms all the way down; never zero reused memory; no arenas or scratch buffers
except per-thread `ThreadUnsafe…` scratch that "(a) is a `ThreadUnsafe…` global of the wasm instance, never shared
and never published; (b) holds no value and is never reachable from one — no reader, no slot, no count names it; (c)
is fully overwritten by each use before any read (never zeroed); (d) is thrown away by its thread when done"; free
lists out-of-band; no journals, liveness scans or collectors beside the retire walk; "We reclaim descriptors
immediately after updating an object. We leave the blobs and forget them." [read in doc:
/home/user/mb931/CLAUDE.md rule 12 and /home/user/atom.broker/CLAUDE.md rule 12 (operator 2026-10-17 and 2026-10-29,
verbatim); eve/doc/memory-model.md; vs/docs/contention-domains.md §8].

| Design element | Shape proposed | Verdict |
|---|---|---|
| Eve region as memory 1, TeaVM heap as memory 0 | separation by memory index | **Compliant**, and required: TeaVM's `Heap` free list is intrusive [read in source: Heap.java:227-256] and must never touch Eve memory |
| Region growth | Route 2 reserved windows grown in place | **Compliant**; avoids Route 1's orphaned allocations [read in doc: STATUS bank 16] |
| Region adapter request/reply buffers (Stage A, as the JavaBox device adapter's `req`/`rep`) | per-instance, fully overwritten by each use before any read [read in source: javabox-dev/region.clj:77-84] | **Compliant under the carve-out**; must be renamed `ThreadUnsafe…` |
| Eve collections compiled into the image; intrinsic reads (C1–C4) | read paths only; plain loads on published blocks | **Compliant**: STEP3 already licensed plain loads of published nodes |
| Pin-region inference (C5) | existing epoch pins, bounded, released on the taking thread, never across a park | **Compliant** with those three conditions |
| Inline swap path (C6) | same retire plan/apply, inlined | **Compliant only if** it is VSv1's walk exactly; the compiler may inline the walk, never substitute it |
| Per-node KV position cache (C7) | a write-once, CAS-latched side block, by the precedent of Eve's digest cache (DGS1: "Every field is a write-once latch ... No header ever mutates") [read in source: eve/src/eve/digest.cljc:1-30] | **Operator question Q2** |
| Profile counters | per-thread GC-heap accumulator, published as immutable atom values, dropped not zeroed | **Operator question Q1**: accumulation is read-modify-write, which carve-out (c) does not literally cover |
| Inline caches | **code is the IC**: speculation is compiled into immutable code versions from a published profile snapshot; transitions are a new code CID in the code-table atom; no mutable IC cell is shared or published; each instance swaps its own table slot | **Compliant** [inference]; per-instance table slots are engine state, not Eve memory |
| Deopt metadata, frame states | inside immutable code modules | **Compliant** |
| Code-cache eviction | no LRU counters, no scans: the index is a value, eviction is a `swap!` that drops entries, the retire walk reclaims descriptors, blobs are left and forgotten | **Compliant** per the 2026-10-17 quote. Consequence: forgotten blobs on disk/object store accumulate. **Operator question Q3** for the disk tier |
| Code bytes in Eve | byte-array values in the code domain | **Compliant** (values) |
| Mailbox, registry, thread table | Eve atoms (existing) | **Compliant** (existing) |
| Closure transport (§3.3) | class name + captured values as Eve values; unrepresentable → stays local | **Compliant**: values travel, references never do |
| Epoch minimum via 256 worker slots + heartbeats | existing Eve mechanism, Eve's own recorded divergence D4 ("no counters, no liveness scans" vs slot scan) [read in doc: eve/doc/memory-model.md D4] | **Not added by this design**; inherited. The body must not add another one |
| Journals | none proposed. Profiles are values, not logs; Eve's journal-file adapter stays Eve's for durability | **Compliant** |
| Shared-everything threads, if they ship | code only, never data | **Compliant** as scoped; data sharing through shared GC structs would bypass atoms |

---

## 6. Recommendations, in dependency order

Each item says what it unblocks. Effort is stated only where a basis exists; otherwise "unknown until …".

1. **Eve `:teavm` host row with a Stage A `eve.region` import group** and `crypto/teavm`. Gate: the Route 2 Phase-0
   exchange (8/8 checks, snapshot-join, contention exact) with TeaVM bodies in place of JavaBox, the next unit
   STATUS bank 21 already names. Effort unknown until the Eve `:jvm` roots are built under TeaVM; the first failure
   names the next cost.
2. **Shadow `clojure.lang.Atom` / `Agent` / thread stubs onto cohost's layers**, and AOT cohost's facilities (not its
   double boot). Gate: cohost battery on the TeaVM body against the `:jvm` reference.
3. **Mailbox `{:var}` / `{:cid}` requests and build-time compilation of `:clj` branches.** Gate: the operator's demo
   (default flow on the JVM body, `#?(:vs)` / `#?(:lpy)` reached, digests equal) with no run-time eval.
4. **Fork emitter: memory index + atomics (Stage B)**, then intrinsics C1–C4. Gate: Eve's heap-grade bench
   (`eve/doc/jvm-heap-grade/bench/hotpath.clj` shapes) on the TeaVM body against HotSpot's 0.40–0.45 µs get.
5. **Scheduler/continuations:** worker-instance carriers first (works today, probe M1); in-instance virtual threads
   after the JSPI or coroutine-transform choice (teammate 03/04).
6. **Code index and profile atoms** in a disk domain; compiler body; per-instance code install.
7. **C5 pin-region inference and C6 inline swap**, after the tier-2 IR exists (teammate report 02).

---

## 7. Open questions for the operator

These are the questions I found no standing ruling to answer. Each quotes the rule it turns on.

- **Q1 — Profile counters.** Rule 12's carve-out allows per-thread scratch that "(c) is fully overwritten by each use
  before any read (never zeroed)". A JIT profile is a per-thread accumulator: every increment reads the previous
  count. Proposed shape: an instance-local GC-heap `ThreadUnsafeProfile…`, never shared, published only as an
  immutable value swapped into a profile atom, then dropped (never zeroed or reused). It lives on the engine's GC
  heap, not in Eve memory. Is that within the law, or must profiles be built another way (for example sampled
  per-thread event buffers that are fully overwritten, each publication a fresh value)?
- **Q2 — Per-node key/value position side block.** Eve's step-3 study stopped at "a per-node position cache (new
  state). ... The second is state that the memory rules ('atoms all the way down') do not license without a ruling"
  [read in doc: STEP3-REPORT.md §4]. The digest cache (DGS1) is a sanctioned write-once, CAS-latched side block
  ("No header ever mutates"). May a key/value offset table use the same write-once side-block form? Or is the
  in-format offset table (a format change) the only acceptable route?
- **Q3 — Code-cache growth on the disk tier.** "We leave the blobs and forget them" plus no liveness scans means
  forgotten module bytes accumulate. May a whole code domain of a superseded toolchain generation be deleted as a
  unit (a generation drop decided by build ID, with no reachability question asked)? Or does the disk tier keep
  every generation?

(Not asked, because a ruling answers them: the seat key and default flow, from RULING-DEFAULT-FLOW.md with TeaVM in
JavaBox's place; whether threads come from cohost and Eve, from RULING-V.md's correction; the JS wrapper on Node,
from vs/CLAUDE.md's operator quote of 2026-10-12.)

---

## Appendix A — probe sources (scratch, reproducible)

Scratch directory: `/tmp/claude-0/-home-user/1afe056b-56b2-5888-9bbe-8281a1634c53/scratchpad/mm/`.

**M1 `probe.wat`** (assembled with wasm-tools 1.241.2, validated `--features all`): one struct type; imports
`(memory $priv 1 16)` from `env` and `(memory $eve 1 1024 shared)` from `eve.region`; exports:

- `adds`: a loop of `i32.atomic.rmw.add $eve`;
- `casIncs`: a load + `i32.atomic.rmw.cmpxchg $eve` loop counting retries;
- `plainSum` / `atomicSum`: a loop of `i32.load $eve` / `i32.atomic.load $eve`;
- `wait`: `memory.atomic.wait32 $eve` with a 5 s timeout;
- `storeNotify`: `i32.atomic.store` + `memory.atomic.notify $eve`.

**M1 `run.mjs`:** the main thread compiles once, creates `new WebAssembly.Memory({initial:1, maximum:1024,
shared:true})`, and posts the Module and the memory to two workers. Each worker creates its own private memory,
instantiates, and synchronizes on barrier words. It then runs 1e6 contended adds, 2e5 CAS increments, 1e6
uncontended adds on separate words, and 2e7 plain/atomic loads after a 5e6 warm-up. Worker 0 waits on a word while
worker 1 stores and notifies after 300 ms. Raw output: `run.log` (3 runs, 10:22 ET, load 1.50).

**M2 `imp.wat` / `imp.mjs`:** the same add and load loops calling JS imports that do `Atomics.add` / `Atomics.load`
on a SharedArrayBuffer; 5e6 ops after warm-up. Output: `imp.log` (3 runs, 10:22 ET, load 1.46).

**M3 `share.cjs`:** requires `/home/user/w/tvm-fresh/out/wasm-gc-runtime.js` and wraps `WebAssembly.compile` to
pass a `Module` through. It compiles `classes.wasm` once, times `TeaVM.wasmGC.load` from bytes on the main thread
and from the posted `Module` in two workers, and tries `v8.serialize(module)`. Output: `share-1.err`, `share-2.err`
(10:25 ET, load 0.43–0.99).

## Sources

Local:

- cohost: `/home/user/cohost.cljc/README.md`; `src/cohost/{adapter.cljc, atom.cljc, atom_eve.clj, boot.cljc,
  thread.cljc, hosts/jvm.clj, hosts/cljs_realm.cljs, hosts/cljs_eve.cljs}`.
- Multi-body docs: `/home/user/mb931/docs/clojure-runtime/MULTI-BODY-PLAN.md`;
  `docs/clojure-runtime/multi-bodied/{IMPL-PLAN.md, TOPOLOGY.md, RULING-V.md, RULING-DEFAULT-FLOW.md, STATUS.md
  (banks 16–22)}`.
- Multi-body sources: `/home/user/mb931/multi-bodied/src/cohost/bodies.cljc`;
  `multi-bodied/route2-javabox/region-table.mjs`; `eve/adapters/region/javabox-dev/src/eve/region.clj`.
- Eve 0.9.3.1 (`/home/user/mb931/eve`): `doc/{architecture.md, memory-model.md, collections.md,
  network-atoms/README.md}`; `doc/jvm-heap-grade/{REPORT.md, STATUS.md, STEP3-REPORT.md}`;
  `src/eve/{map.cljc, digest.cljc}`; `hosts.edn`; `adapters/README.md`.
- VS: `/home/user/mb931/vs/docs/{memory-model.md, contention-domains.md}`; `/home/user/mb931/vs/CLAUDE.md`;
  `/home/user/mb931/CLAUDE.md` rule 12.
- TeaVM 0.14.1 sources: `/home/user/w/teavm-spike/smoke/srcjar/core/org/teavm/{backend/wasm/WasmGCTarget.java,
  backend/wasm/TeaVMWasmGCHost.java, backend/wasm/render/WasmBinaryRenderer.java,
  backend/wasm/model/expression/WasmLoadInt32.java, backend/wasm/intrinsics/AddressIntrinsic.java,
  backend/wasm/generate/methods/WasmGCMethodGenerator.java, runtime/heap/Heap.java}`;
  `srcjar/classlib/org/teavm/classlib/java/security/`.
- Stage 1 artifacts: `/home/user/w/tvm1/out/bench/classes.wasm`; `/home/user/w/tvm-fresh/out/{classes.wasm,
  wasm-gc-runtime.js}`.
- Teammate reports: `research/01-teavm-internals.md`, `02-sota-jit.md`, `03-wasm-platform.md`, `04-jvm-goodies.md`.

External: none fetched for this report. Every external claim used here is carried from teammate reports 02–04 with
their citations.
