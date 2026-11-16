# Eve flat objects in the ValueScript language model — analysis report

Analysis only. Nothing was implemented, landed, or pushed anywhere but this branch. Every figure marked **measured here**
was produced on this box at the pins below; everything else is tagged *read* (source read at the pin) or *cited*
(another document's number, not re-run).

## Provenance

| repo | role | main tip, read from the remote with `git ls-remote` | 
|---|---|---|
| johnmn3/valuescript | analysis base | `e62199fceb2da3d3bcd923637da617f4faf4091e` |
| johnmn3/atom.broker | Eve's development home (`src/eve/flat`, `doc/flat`) | `e8b087ce309398d566d45e438706c292167aee0b` |
| johnmn3/cohost.cljc | stock Clojure on clj* hosts | `508d0e71862d5c4d536222e7a74f711b92252f7a` |
| SeniorCareMarket/eve | public releases, read only | `4a921298168080c2af9f57fcfcdee2db570dec4c` |
| johnmn3/eve.db.ds | context only, not cloned | `c4f4b41b0a8b9a529ad3e01fff7389383c949a4c` |

Tools on the PATH: wasmtime 45.0.1 · OpenJDK 21.0.12.1 · Clojure CLI 1.12.0.1530 · babashka 1.13.229 · node 24.22.1 ·
git 2.43.0. Date: Nov 15 2026, 10:56–11:10 PM US Eastern. Every probe ran in a fresh scratch directory; probe sources
are in the appendix.

## The numbers first

Same box, same 10,000 records (`{:id i :name "station" :score (* 1.5 i) :active true}`), all **measured here**.

**Memory held per record**

| form | bytes per record | against Eve packed |
|---|---:|---:|
| Eve packed chunk (JVM, `eve.flat/pack`, atom.broker `e8b087ce`) | **10.1** | 1× |
| VS vector of longs (one long, for scale) | 125 | — |
| VS deftype, all fields hinted (int32, float64, boolean) | 391 | 39× |
| VS deftype, four unhinted fields | 730 | 72× |
| VS vector of 4-key maps | **1,568** | **155×** |

Building the VS vector of maps allocated 21,449 bytes per record (214 MB for 10,000 records) to keep 1,568.

**Time per read** (read one field of record *i*, add it to a running sum)

| reader | ns per read |
|---|---:|
| JVM, plain heap vector of maps | 70 |
| JVM, Eve flat packed value through row handles | 1,877 |
| VS, struct field `(.-score (nth v i))` | 2,064 |
| VS, map keyword `(:score (nth v i))` | 7,030 |

**Where VS's read time goes** (200,000 reads each)

| VS operation | ns |
|---|---:|
| loop and float add, nothing else | 10 |
| one byte of a byte string, inline `(.charCodeAt s i)` | 15 |
| two-step byte read through one small helper function | 1,072 |
| float64 field of one struct, no vector | 1,498 |
| `nth` of a vector of longs | 1,679 |
| `nth` of a vector of doubles | 2,039 |
| int32 field of one struct | 5,375 |
| keyword read of one 4-key map | 6,034 |

Three things these numbers say, which the rest of the report leans on:

1. **Eve's flat asymmetry is confirmed on the JVM at this pin**: flat point access is 27× slower than heap here
   (FLAT.md says roughly 35×, 1,274–1,878 ns against 37–43 ns). The standing rule holds on Eve's hosts.
2. **The asymmetry's denominator does not exist in VS.** VS has no 40–70 ns heap read. Its own persistent read costs
   1,500–7,000 ns. A flat row-handle read on the JVM (1,877 ns) is already faster than VS's native map read
   (7,030 ns) and level with its struct read. In VS, "navigate the persistent form because it is cheap" is not a
   measured fact.
3. **VS's read cost is not the storage form.** A bare loop is 10 ns and an inline byte read is 15 ns, but any read that
   goes through a call costs 1,000 ns or more. So a flat reader written as ordinary `.vs` functions would cost about
   what the persistent readers cost; a flat reader the compiler inlines would be roughly 100× faster than either.

These are single-run microbenchmarks on one box, not min-of-five. The orders of magnitude are the finding; the third
digit is not.

## Corrections to the brief

Each claim below was checked against the tree and did not hold at this pin.

| claim in the brief | what the tree shows | discriminator |
|---|---|---|
| `compile.vs` lowers forms to kernel IR in 32-byte slab blocks and `eval_ir` in `eval.vs` tree-walks it | That was the kernel interpreter. It was deleted on Oct 31 2026. The files are absent and listed as retired. The one compiler's IR is `src/vs/ir.vs` | `.vs-retired-surfaces:46-50`; `ls src/vs/kernel/wasm/{compile,eval,repl}.*` finds nothing |
| the interpreter is "the z3d eval tier" | `z3d` has zero hits in the tree | `grep -r z3d` |
| TeaVM is VS's `:clj` sister and lives inside VS | TeaVM appears in three comment lines of `scripts/vs-wasm-leg` (spellings it refuses). There is no TeaVM tree | `grep -ril teavm` |
| VS runs stock Clojure through cohost | cohost appears once, as a README dependency pin (`33002018…`, which is not cohost's main tip). No source in the tree names it | `grep -ril cohost` |
| FLAT.md and data-structures.md are "in the Eve tree" | `doc/flat/FLAT.md` is in atom.broker. Public Eve has `doc/data-structures.md` only, and no `eve.flat` | `find` over both checkouts |
| `eve.flat/pack` answers "one byte array" (its own docstring) | It answers a `FlatBatch` handle; `eve.flat/bytes` gives the bytes | **measured here**: the first probe threw `FlatBatch cannot be cast to [B` |

One naming hazard, not an error: `docs/REFREEZE-REPORT.md` in this tree is about the compiler's frozen builder pair.
It has nothing to do with the flat `refreeze` verb. And `vs.net.eve-wire` calls its format "eve's flat EVE form" —
that is Eve's older scalar-and-collection byte form (magic `EE DB`), not the `EVS1` flat container.

## Smoke, measured

- `bin/vs run` of a three-form program (arithmetic, `mapv`, a hinted deftype field read) printed `3 10` and `3`,
  exit 0, 55 seconds for the first compile-link-run on this box; later probes took 4–7 seconds.
- `bin/vs test` over four files: `eve_wire_test` 105 passed, `fixed_layout_deftype_test` 6 passed,
  `fixed_layout_struct_test` 31 passed, `deftype_equals_test` **3 passed, 1 failed** (reproduced twice). That file's own
  docstring says it is banked failing on the shipped pair: a deftype's declared `equals` is registered but `=` never
  consults it. It is not among the receipt's 117 files. It is a known open item, not a new defect, and it bears on
  opportunity 2 below.

## A defect found on the way

**A struct is invisible to its holder's content digest, so a map can answer the wrong key.**

- Provenance: valuescript `e62199fce`, wasmtime 45.0.1, fresh scratch directory, `bin/vs run eq.vs` (appendix).
- Measured: `(= [(P. 1 2)] [(P. 1 3)])` answers `false`, but `(get {[(P. 1 2)] :hit} [(P. 1 3)])` answers `:hit`,
  and `(hash {:k (P. 1 2)})` equals `(hash {:k (P. 1 3)})`. Clojure answers `nil` to that `get`.
- Cause, read: a fixed-layout deftype instance is built by `struct_alloc` and never sealed (`seal_block` appears zero
  times in `src/vs/kernel/wasm/sstruct.vs`), so the 32-byte digest in its header stays empty. A parent's slot copies
  that empty digest, and the map-key lookup goes by digest (`docs/extcid-v3-format.md` §2.8, rows M2 and M7: "equal
  digests mean `=`").
- Second consequence, read and not executed: the page writer lays out a block of a kind it does not know as
  `{:kind :value :slots []}` (`src/vs/tier.vs:248`), so a struct's reference fields are not followed onto the wire.
- This was first written down as an inference in Eve's kernel census (`atom.broker:doc/flat/census/VS-KERNEL-2.md`
  §5). It is now confirmed by execution. It was not fixed here: this lane implements nothing.

It matters to this analysis because a type cannot gain a flat form, or travel, until its identity travels.

## What VS and Eve each have today

Read at the pins; this is the ground the six answers stand on.

**Eve appears in VS three times, and none of them is `eve.flat`.**

1. *The kernel's built-in Eve* — the STM seat. Blocks with a 256-byte own header and 64-byte child slots
   (`docs/extcid-v3-format.md` §2.1–2.2), SHA-256 content identity, the tally for reclamation.
2. *Canonical Eve's `.cljc` compiled by VS* — the allocator, codec and map functions run inside reserved windows of
   the same linear memory that the kernel allocator never touches (`atom.broker:adapters/slab-io/vs/src/eve/slab_io.vs:1-18`).
   `eve-deftype` does not expand on VS at this pin (`atom.broker:hosts.edn:83-86`: "eve/deftype's expansion waits on
   a builder carrying EM4's held half"), so Eve's types, atoms and flat sisters do not run there.
3. *`vs.eve-disk`* — Eve's cross-process disk format written again, byte for byte, in 1,593 lines of `.vs`.

`EVS1` and `eve.flat` have zero hits in the valuescript tree.

**VS already has a fixed-layout type, descended from Eve.** A native `deftype` without mutable fields becomes one
struct block: fields at fixed offsets, read in place (`src/vs/macros.vs:1914-1941`, kernel
`src/vs/kernel/wasm/sstruct.vs:1-30`, ported from Eve's `slab_struct.js`). It carries Eve's own name-derived 32-bit
type word and a layout signature hashed from the type name and each field's name and type code
(`src/vs/macros.vs:1947-1969`). It is not Eve's flat form: it has a 256-byte header, 64-byte reference slots, lives
only in the allocator, and has no wire form.

**VS moves data in seven formats.** `vs.net.eve-wire` (aegis bodies), the `VSNP` snapshot blob
(`src/vs/net/snapshot.vs`), per-block wire images by SHA (`src/vs/net/walk.vs`), value pages
(`src/vs/tier.vs`), Eve's disk files (`src/vs/eve_disk.vs`), JSON frames on the `vs.host` bridge with base64 for bytes
(`docs/architecture.md` §Host capabilities), and the compiler's link records. None is the flat container.

## The six questions

### 1. Value model — duplication and conflict

- **Parallel, not shared.** VS's struct block and Eve's flat sister are the same idea — fixed header, fields read in
  place, one definition — built twice with different bytes. VS's costs 391 bytes for a record Eve packs into 10.
- **Second storage forms VS carries.** A deftype is a struct block *or* a typed map depending on mutability and
  dialect ("the two coexist", `macros.vs:1930`). A record is always a map. Eve's disk format is implemented twice
  (canonical Eve's own code, and `vs.eve-disk`'s byte-for-byte rewrite in `.vs`). Scalars have three
  byte forms: kernel value blocks (`kval.vs`), the `EE DB` wire form, and the kernel serial form (`serial.vs`).
- **Conflict.** The kernel's rule is "collections hold blocks, never values" with identity by SHA-256 of a seal image
  (`extcid-v3-format.md` invariant J, §2.6). Eve's flat digest is SHA-256 over flat bytes
  (`atom.broker:doc/flat/FORMAT-V1.md` §8). Those are two different digests of one logical value. Any flat value
  inside a VS collection needs a rule for which digest its parent carries, or `=` across forms breaks invariant M6.
- **What could be shared.** The scalar bytes. FORMAT-V1 §3 defines a flat scalar as Eve's value bytes without the
  two magic bytes; `vs.net.eve-wire` already encodes and decodes those bytes for nil, booleans, int32, int64,
  strings, keywords, maps, sets and vectors (it refuses doubles by name, `eve_wire.vs:13-15`).

### 2. Kernel IR and slab blocks — one substrate or two machines

Two machines. Rejected as an opportunity.

- The 32-byte-block IR the brief describes is deleted (corrections, above).
- The live IR is small typed nodes, a four-character type key and 4-byte fields from byte 24
  (`src/vs/kernel_collections.vs:2954-2983`, `src/vs/kernel/wasm/node_shapes.vs:12-15`), built and walked by the
  compiler, hash-consed by content (`src/vs/ir.vs:21-25`).
- IR is the most navigated, most picked-at data in the system and is never shipped. The standing rule says never
  freeze that. Nothing measured here argues otherwise.
- The one place the two meet is Eve's own plan: FORMAT-V1 §9 reserves image layout id 2 for "the kernel's ExtCID v3
  blocks". That is a container around kernel blocks, not a shared block format.
- Eve's census already killed co-residence: a 64 KiB chunk cannot sit among allocator blocks (largest fixed class
  10,240 bytes — `alloc.vs:548`, re-read here), and the page writer refuses the large-block class
  (`tier.vs:327`, re-read here).

### 3. The STM seat — should a VS deref deliver flat forms

**Inside a VS process: no.** Rejected.

- Eve hosts deliver flat at deref because a slab-backed value must not leak onto a host heap that outlives the
  epoch pin. VS has no host heap: a deref answers the slab offset of the value block itself, with no copy
  (`src/vs/core.vs:1165-1183`, `runtime_deref`), and the whole runtime is one atom domain
  (`docs/contention-domains.md` §6 and its Oct 20 amendment).
- Flat-at-deref there would add a pack to every deref to solve a leak VS does not have.

**At a domain wall: yes, and it fits the existing frame.** This is opportunity 4.

- A network atom's deref today fetches every block and "DECODES the value … materialized, a fresh VS value"
  (`src/vs/net/remote_atom.vs:20-27`). A disk atom's `value` reads "whole … a fresh VS value"
  (`src/vs/eve_disk.vs:14`). Both are the full-decode path FLAT.md prices as the one not to take.
- `contention-domains.md` §5 already names the alternative: `$`, "a bounded, pinned evaluation region in which lazy
  navigation is permitted … what exits the region materializes." A flat value is that, without the pin: it owns its
  bytes.
- Language consequences if taken: a new value kind every core reader must answer (`get`, `nth`, `count`, `seq`,
  keyword call — today `-c2-get3` dispatches on a type byte, `core.vs:4197`); an explicit materialize verb
  (`eve->clj`); per-atom and dynamic opt-outs, as Eve has; and a rule for `=` and `hash` across forms (question 1's
  conflict).

### 4. Data at scale — the 1BRC pipeline

- **The hot path does not change.** Rejected for the aggregation. The station table is read and updated per row
  (`bench/1brc/idiomatic_1brc_fold.vs:21-33`) — navigated and picked at. Workers share one slab, so nothing between
  them is shipped. The input is already a byte window read in place.
- **What changes is row data that is only scanned.** A parsed batch held as typed columns instead of one small
  vector per line (`idiomatic_1brc_fold.vs:12-17` allocates a tuple per row) removes per-row allocation, and a column
  read is one load instruction in WebAssembly. Measured here: an inline byte read is 15 ns against 1,679–7,030 ns for
  `nth` and keyword reads. Eve's JVM column scan is 21 ns per row (*cited*, FLAT.md §Column reads).
- **The condition is inlining.** The same byte read behind one helper call cost 1,072 ns here. A column door written
  as library functions buys nothing; one the emitter lowers inline — as it already does for struct fields
  (`src/vs/jit_wasm.vs:4808-4912`) — buys about two orders of magnitude. This is opportunity 5.
- VS already has typed-array builders (`core.vs:18960`, element kinds 1–8); the 1BRC benches use them
  (`bench/1brc/solution_slab.vs:14-16`).

### 5. Wire and storage

- VS uses the seven formats listed above. Adopting the flat container would **buy**: one checked gate for untrusted
  bytes instead of per-format decoders; one blob per value instead of one per block for network atoms; 10 bytes per
  record on the wire; and it unblocks Eve's own plan, which is waiting on exactly this — "a flat wire is a generation
  ValueScript's client cannot read until the kernel reads chunks" (`atom.broker:doc/flat/ASSUMPTIONS.md:327-328`,
  IMPL-PLAN risk R5).
- It would **break**, if swapped in blindly: aegis claims, whose signatures cover the `EE DB` bytes and the spec id —
  leave that wire alone; the Merkle rule that no digest moves (`extcid-v3-format.md` §2.8); and the host bridge
  gains nothing while its frames are JSON, because a chunk would still ride as base64.
- The link step's records are compiler-internal module bytes. Rejected: nothing to gain.

### 6. Type definition

- **The definition point exists and is one function.** `deftype` is lowered at macro expansion by
  `expand-deftype-leg-kh*` (`src/vs/macros.vs:1989`), which already computes the layout, the type word and the
  layout signature. Field hints come from `native-field-hints` (`src/vs/analyzer.vs:2636`).
- **What a flat form requires, stage by stage:**
  - *Expansion*: emit, beside the struct constructor, the Eve wire type key and Eve's layout fingerprint, plus a
    second set of field readers over packed bytes — what Eve calls the sister. This is ordinary `.vs` output.
  - *Analyze*: a field read is already rewritten to `(vs.core/rt-field x layout offset kw)` against up to two known
    layouts (`analyzer.vs:2657`, `2957-2958`). A flat layout is a third arm of the same rewrite.
  - *IR*: no new node kind. The read is an ordinary call node.
  - *Emit*: the inline `rt-field` rung (`jit_wasm.vs:4808-4912`) gains a flat arm: an offset-slot load, then the
    field load.
- **What is missing first:** the struct has no content identity (the defect above), and `=` ignores a declared
  `equals` (`deftype_equals_test`). Eve's flat sister compares by type key and fields (fork F2, operator's
  disposition pending). VS would inherit that open question.
- **Two layout identities exist for one idea.** VS hashes `"<type>|<field>:<code>|…"` with Clojure's string hash
  (`macros.vs:1947-1957`); Eve hashes `pr-str` of the type key and each field's name, class and hint with 64-bit
  FNV-1a (`atom.broker:src/eve/flat/sister.cljc:48-60`). They cannot recognise each other's types today.

## Opportunities, ranked by benefit per risk

| rank | opportunity | benefit | risk | touches |
|---:|---|---|---|---|
| 1 | A flat reader and writer as a `.vs` library | high | low | new library files only |
| 2 | Give the struct an identity, then one layout identity with Eve | high | low–medium | kernel seal, `macros.vs` |
| 3 | A generated flat sister for deftype | medium–high | medium | `macros.vs`, `analyzer.vs`, emitter |
| 4 | Flat delivery at domain walls (network and disk atoms) | high | medium–high | `vs.net`, `vs.eve-disk`, core readers |
| 5 | An inlined column door | high for scans | medium | emitter, core |
| 6 | A block copier and run claim in the kernel | medium | high | kernel allocator |

### 1. A flat reader and writer as a `.vs` library

- **Plain name:** VS learns to read and write Eve's packed container, as a library over byte strings.
- **Evidence:** `EVS1` has zero hits in the tree. A byte string is already a first-class VS value addressed by byte
  (`docs/abi.md` §Bytes), and `vs.net.eve-wire` is the precedent — 174 lines, pinned byte-for-byte against Eve's JVM
  output by 105 passing assertions (**measured here**). Eve's plan asks for exactly "a reader in `.vs`"
  (`atom.broker:doc/flat/IMPL-PLAN.md:258-259`).
- **Language model change:** none. No new value kind, no kernel change, no compiler change. A chunk is a byte string.
- **Benefit and its proof:** VS joins Eve's checked wire. Proof: golden bytes — pack the 10,000-record corpus on the
  JVM and in VS and compare byte for byte; open the JVM's bytes in VS and compare values; expect 10.1 bytes per record
  against 1,568 resident.
- **Cost:** the packed reader, writer and checker are about 4,000 lines of `.cljc` on Eve's side (`chunk.cljc` 3,201,
  `check.cljc` 811). The reader and checker come first; the writer second.
- **Risk:** read speed. As ordinary functions each read will cost about 1,000 ns (measured helper-call cost), so this
  library is for shipping and whole scans, which is what the standing rule allows. Eve's chunk needs a
  hash-identical Murmur3 (`FLAT.md` §Hosts, the babashka gap) — VS needs the same.
- **Contradicts:** nothing settled.

### 2. Give the struct an identity, then one layout identity with Eve

- **Plain name:** fix the measured defect, then make a VS type and an Eve type of the same definition recognise each
  other.
- **Evidence:** the wrong-key `get` above; the two fingerprint schemes in question 6.
- **Language model change:** a deftype instance gains a content digest. Whether two instances with equal fields are
  `=` is a language decision — Clojure says no without a declared `equals`; Eve's sister says yes (F2). It must be
  decided once, for both.
- **Benefit and its proof:** correct map keys today; type identity that can cross a wire. Proof: the `eq.vs` probe
  answers `nil`; a struct round-trips through `write-pages` with its reference fields intact;
  `deftype_equals_test` passes.
- **Cost:** a kernel change (seal the struct, a page-writer arm), so a landing with a kernel rebuild; and every
  digest of a value holding a struct changes — the Merkle rule calls an unplanned digest move a defect, so this is a
  declared re-mint for struct-holding values only.
- **Risk:** medium. Sealing costs a SHA-256 per struct built; measure construction cost before and after.
- **Contradicts:** nothing, but it forces Eve's open fork F2 to a disposition.

### 3. A generated flat sister for deftype

- **Plain name:** one `deftype`, two storage forms, as Eve has.
- **Evidence:** question 6 — the definition point, the analyzer rewrite and the inline emit rung all exist for the
  struct form.
- **Language model change:** a type's instances can be struct-backed or bytes-backed; `instance?`, field reads and
  protocol methods answer both. Construction outside any atom stays the struct in VS (VS has no "outside the
  domain" to be flat in — question 3), so flat arrives by an explicit `freeze` or from a wire.
- **Benefit and its proof:** 39× less memory than the struct for scanned data (391 against 10.1 bytes, measured);
  inlined field reads over bytes. Proof: field-read time on a flat instance against the struct's 1,498 ns.
- **Cost:** corpus changes to `macros.vs`, `analyzer.vs` and the emitter — a landing, not a lane.
- **Risk:** medium. Needs 1 and 2 first.
- **Contradicts:** the settled line "construction outside an atom produces the flat variant" does not map onto VS,
  where every construction is inside the runtime domain. This report recommends VS not copy it, and says so here
  rather than leaving it implicit.

### 4. Flat delivery at domain walls

- **Plain name:** derefing a network or disk atom hands back the flat value instead of rebuilding the whole tree.
- **Evidence:** question 3. Today both derefs fully materialize.
- **Language model change:** the largest of any item here — a new value kind in every core reader, `eve->clj`,
  opt-outs, cross-form equality.
- **Benefit and its proof:** a deref costs one blob fetch and no block builds; resident size drops up to 155×.
  Proof: time and bytes for a deref of the 10,000-record value before and after; then a scan; then 1,000 point reads,
  which is where it must not lose.
- **Cost:** VS-side core work plus Eve-side storage of chunks as blobs (Eve's Wave 3, not built).
- **Risk:** medium–high. Code that navigates a delivered value pays per read. On Eve's hosts that is the 27–35×
  penalty. **On VS the measurement argues the penalty may not exist**: VS's persistent read is already 1,500–7,000 ns.
  That is an argument to measure, not a result — no VS flat reader exists to time.
- **Contradicts:** nothing in the flat model. It does require an operator ruling that a flat value may sit inside a
  VS collection (invariant J says collections hold blocks; Eve's own equivalent, fork F3, is still open).

### 5. An inlined column door

- **Plain name:** typed columns the compiler reads with one load instruction.
- **Evidence:** 15 ns inline byte read against 1,072 ns through a helper and 1,679–7,030 ns for persistent reads
  (measured here); the existing inline struct rung.
- **Language model change:** a column type with a declared element type; `nth` on it lowers inline.
- **Benefit and its proof:** scans around 100× faster than vectors of maps. Proof: sum one field over 10,000 rows —
  today 70 ms as maps; the target is under 1 ms.
- **Cost:** emitter and core work; a landing.
- **Risk:** medium; it overlaps the typed-array builders already in core, so it should extend them, not add a rival.
- **Contradicts:** nothing.

### 6. A block copier and run claim in the kernel

- **Plain name:** the kernel's version of Eve's `place` — lay a run of blocks down in one claim.
- **Evidence:** storing a foreign-domain value is refused, not copied (`src/vs/kernel/wasm/tally.vs:1721-1723`
  answers −2), although the frame says "a crossing copies". Eve's census found no copier and proposed a run entry
  (`VS-KERNEL-2.md`, O10 options 2 and 3).
- **Benefit:** makes the boundary rule executable and gives flat values a fast way into an atom.
- **Cost and risk:** kernel allocator work under rule 12's scrutiny; high. Eve's own `place` misses its speed gate by
  about 300× (*cited*, FLAT.md §Placement), so there is no proven fast design to port.
- **Contradicts:** nothing, if done as a run entry inside the allocator. The bump-region variants would contradict
  the no-arena rule and the operator's Oct 18 determination.

## Investigated and rejected

| idea | killed by |
|---|---|
| Flat forms at every VS deref | VS deref is already copy-free and VS has no host heap to protect (`core.vs:1165-1183`; `contention-domains.md` §6) |
| Kernel IR on a flat substrate | the IR named in the brief is deleted; live IR is navigated and never shipped |
| A chunk living among allocator blocks without a copy | largest fixed class is 10,240 bytes; page writer refuses the large class (`alloc.vs:548`, `tier.vs:327`) |
| Flat for the 1BRC aggregation table | it is updated per row, and workers share the slab, so nothing is shipped |
| Replacing the aegis wire with the flat container | claim signatures and spec ids cover the current bytes |
| Running canonical `eve.flat` on VS as-is | `eve-deftype` does not expand on VS at this pin (`hosts.edn:83-86`), and the sister generator lives in that expansion |
| Flat for link records | compiler-internal module bytes; no reader would benefit |
| "Construction outside an atom is flat" for VS | VS has no outside: every value is born in the runtime domain |

## Recommended sequence

1. **The library reader, then writer (opportunity 1).** No landing, no rule touched, and it answers the open
   measurement everything else depends on: what a flat read actually costs in VS.
2. **Run the deciding measurement** with that reader: point read, scan and full decode of the 10,000-record corpus,
   flat against VS persistent, same box. If flat point reads land near the persistent 1,500–7,000 ns, the standing
   asymmetry is overturned *for VS* and opportunity 4 becomes much safer. If they land far above, 4 stays strictly
   opt-in.
3. **Fix the struct's identity (opportunity 2).** It is a correctness defect regardless of flat.
4. **Unify layout identity with Eve**, and settle fork F2 once for both.
5. **The generated sister and the inlined column door (opportunities 3 and 5)** — one landing, since both extend the
   same emit rung.
6. **Flat delivery at domain walls (opportunity 4)**, gated on step 2's result and an operator ruling on flat values
   inside collections.
7. **The kernel copier (opportunity 6)** last, and only if step 6 shows atom entry is the bottleneck.

## Open questions for the operator

- May a flat value sit inside a VS collection as one block, and which digest does its parent carry? (Eve's fork F3,
  VS's invariant J.)
- Are two deftype instances with equal fields `=`? (Eve's fork F2; VS's failing `deftype_equals_test`.)
- Should VS reach flat by porting the reader to `.vs` (recommended, and what Eve's plan assumes) or by waiting for
  canonical `eve-deftype` to expand on VS?

## Appendix — probe sources

All run as `bin/vs run <file>` from a fresh scratch directory; the JVM probe with the Clojure CLI over
atom.broker's `src` and its `:jvm` adapter roots.

`mem2.vs` (memory per element):

```clojure
(ns flatmem (:require [vs.memstat :as m]))
(deftype Rec [^:int32 id ^:float64 score ^:boolean active])
(deftype RecR [id name score active])
(def sink (atom nil))
(defn measure [what n f]
  (reset! sink nil)
  (m/lap!)
  (reset! sink (f n))
  (let [lap (m/lap!) [a fr] (m/lap-bytes lap)]
    (println (str "FLATMEM " what " n=" n ": alloc " a " B, kept " (- a fr) " B, kept/elem " (quot (- a fr) n) " B"))))
(measure "vector of longs" 10000 (fn [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v i)) (persistent! v)))))
(measure "vector of 4-key maps" 10000
  (fn [n] (loop [i 0 v (transient [])]
            (if (< i n) (recur (inc i) (conj! v {:id i :name "station" :score (* 1.5 i) :active true})) (persistent! v)))))
(measure "vector of hinted deftype (int32,float64,boolean)" 10000
  (fn [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v (Rec. i (* 1.5 i) true))) (persistent! v)))))
(measure "vector of unhinted 4-field deftype" 10000
  (fn [n] (loop [i 0 v (transient [])] (if (< i n) (recur (inc i) (conj! v (RecR. i "station" (* 1.5 i) true))) (persistent! v)))))
```

Output: `longs … kept/elem 125 B` · `4-key maps: alloc 214490848 B, kept 15687456 B, kept/elem 1568 B` ·
`hinted deftype … kept/elem 391 B` · `unhinted … kept/elem 730 B`.

`eq.vs` (the defect):

```clojure
(ns flateq)
(deftype P [^:int32 x ^:int32 y])
(println "vec holding struct, different fields, =:" (= [(P. 1 2)] [(P. 1 3)]))        ; false
(println "hash equal for different fields:" (= (hash {:k (P. 1 2)}) (hash {:k (P. 1 3)})))  ; true
(println "get from map keyed by struct-holding vec:" (get {[(P. 1 2)] :hit} [(P. 1 3)]))    ; :hit
```

`time.vs` / `time2.vs` / `time3.vs` (read times) — each reader is a `loop` over 10,000 elements, repeated 20 times,
timed with `(System/nanoTime)`:

```clojure
(defn scan-maps [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (:score (nth v i)))) s)))
(defn scan-recs [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (.-score (nth v i)))) s)))
(defn loop-only [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s 1.5)) s)))
(defn nth-only  [v n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (nth v i))) s)))
(defn byte-scan [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s i))) a)))
(defn u16-at [s i] (+ (.charCodeAt s i) (* 256 (.charCodeAt s (+ i 1)))))
(defn offset-slot-read [s n] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (.charCodeAt s (u16-at s (* 2 (bit-and i 1023)))))) a)))
(defn struct-f64 [r n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (.-score r))) s)))
(defn struct-i32 [r n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (.-id r))) s)))
(defn map-get [m n] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (:score m))) s)))
```

`evepack.clj` (JVM):

```clojure
(require '[eve.flat :as flat])
(def n 10000)
(def recs (mapv (fn [i] {:id i :name "station" :score (* 1.5 i) :active true}) (range n)))
(defn scan [v] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (double (:score (nth v i))))) s)))
(let [p (flat/pack recs) b (flat/bytes p) f (flat/open b)]
  (println "packed bytes" (alength ^bytes b))   ; 101440
  (println "= plain:" (= f recs)))              ; true
;; scan timed min-of-5 after 3 warm-ups: heap 70 ns, flat 1877 ns per element-read
```
