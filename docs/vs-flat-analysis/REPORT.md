# Flat objects in ValueScript — consolidated report (lane M)

Nov 16 2026. This replaces the first report, kept beside it as `REPORT-phase1.md`.

It is assembled from seven investigations. Two finished (where VS read time goes; the struct defect). Two were cut
off by a server error after banking most of their notes (vendoring Eve; Eve's flat code and the `pack` fix). One was
stopped with its probes run and no write-up (flat heap). Two never ran (1BRC; IR). Nothing here is from memory: every
number names the log it came from under `spikes/`, and is tagged **measured** (on this box), *read* (file and line) or
*cited* (another document's number, not re-run).

## What "flat" means in the numbers below

Two different things. The first version of this report blurred them.

- **A stand-in.** Fixed-width 16-byte rows in one raw memory block, written and read by hand with VS's raw memory
  operations. It is not Eve's format: no symbol table, no shapes, no nodes, no handles. It measures the floor VS can
  reach for packed data. Every "flat" row in §3.2, §3.3 and §3.4 is this stand-in.
- **Eve's flat.** None of it has run on VS in this work. `eve.flat.chunk`, the namespace that holds the readers and
  the packer, did not load on VS on this box (§6). The only Eve flat code measured on VS is five byte-reader functions
  copied out of `eve.flat.chunk` into a test program (§3.5).

**Nothing was made faster.** The request was to make Eve's flat objects fast on VS. What exists is a measurement of
where the time goes and a list of changes. None is built.

## Provenance

| | |
|---|---|
| ValueScript | `johnmn3/valuescript`, `release/vs` at `620dcabb8` — product code is `main` `e62199fce` plus two gate-script fixes |
| Eve | `johnmn3/atom.broker`, `release/eve-0.9.3.2`: read at `67fbb79bf`; the fix is based on `e3f43054b`; the branch has since moved to `5e005dcb9` |
| Tools | wasmtime 45.0.1, wabt 1.0.39, OpenJDK 21.0.12.1, Clojure 1.12.0, babashka 1.13.229; 4 cores, 15 GB |
| Control builds | the link and the kernel rebuild, run on the untouched tree, reproduce the shipped compiler (`d96a5aa5…`) and the shipped kernel (`950b8a43…`) byte for byte (`STATUS.md`) |

## 1. The short version

1. **The floor for packed data in VS is about 10 ns a read.** In the stand-in, reading a field of a packed row costs
   10–13 ns and appending a 16-byte row costs 17 ns. The same data as maps in a vector costs 6,469 ns to read and
   33,400 ns to build, at 1,571 bytes a record against 21. This is what VS can do. It is not what Eve's flat does on
   VS.
2. **Eve's flat is far from that floor, and has not been brought closer.** Five byte readers copied out of Eve's flat
   code and compiled by VS cost 3,110–52,468 ns a read, against 9.6 ns for the same read through VS's memory
   operations. The rest of Eve's flat code did not load on VS here (§6), so it was not measured at all.
3. **One micro-benchmark on atoms; no workload.** An atom whose whole value is one raw 64 KiB block, replaced by
   another such block in a loop, costs 661–857 µs per `reset!`, against 11 µs when the value is a 10,000-map vector.
   The size matches one or two SHA-256 passes over the block; that reading is an inference, not a trace. No workload
   across atoms was run, and no `swap!` on such a block. Big blocks are also slow to allocate (14 µs against 0.5 µs
   at or under 10,240 bytes).
4. **Nothing here measures packing at deref.** A deref costs 1–3 µs today whatever the value's size. The one pack
   number, 20.5 µs a map, is a loop in VS source that reads four keys from each map with ordinary `get` and appends a
   row; almost all of it is VS's map read (4.6 µs a key). It says nothing about a packer inside the kernel, about
   packing once and reusing the result, or about a value that is already flat. An earlier version of this report
   called packing at deref "not affordable" on that basis. That is withdrawn.
5. **Edits, in the stand-in only**: replacing one 4 KiB block of a forty-block vector costs 89–1,030 µs, against
   68–133 µs for a persistent `assoc-in`. Eve's edit-by-reference was not run.
6. **The two fixes.** `eve.flat/pack` is fixed and pushed. The struct fix is written and proven at the kernel level;
   its build status is in §5.1.
7. **Not done.** 1BRC and IR were never measured. Nothing is built for typed columns, the block copier or sister
   types.

## 2. Your 18 points

| # | Your direction | Where it stands |
|---:|---|---|
| 1 | 10× faster flat objects on VS | **Measured, not built.** 14 ranked compiler changes (§4). Seven small ones take helper-shaped and float64 reads from 1,032–3,708 ns to 10–18 ns. A flat read spelled carefully in VS source reaches 10–18 ns today with no change |
| 2 | Not a side library | **Agreed; the measurements say why.** The same read costs 12 ns inline and 2,580 ns behind nested helper functions. The flat read has to be something the compiler emits. The first report's "a `.vs` library" is withdrawn |
| 3 | `deftype` generates flat and persistent sisters | **Not built.** Eve generates the pair on the JVM (`adapters/types/jvm/src/eve/types.clj:87`, *read*); VS's types adapter has no flat half, and the `eve/deftype` expansion cannot run on VS yet (§6). The struct fix (#11) is its prerequisite: sisters can only be interchangeable once an instance is a value |
| 4 | Flat delivery at deref, pure flat heap | **Not built; only stand-in costs measured** (§3.3, §3.4). A deref costs 1–3 µs today whatever it hands out. Packing at deref was not measured |
| 5 | Typed columns | **Not built.** VS's typed arrays hold boxed numbers (§7), so they are not a home for columns. Integer columns through memory operations scan at 7–11 ns an element; float64 columns need change 5 (3,708 ns today) |
| 6 | Kernel block copier | **Not built.** Copying 65,536 bytes costs 2.6–3.2 µs. `System/arraycopy` does not exist on VS and Eve's flat code calls it at 22 sites, so the copier is also what that code needs to compile |
| 7 | Flat at every in-process deref, whole heap, under load | **Partly measured**: single-atom costs in §3.3. Workloads across several atoms under load were not reached |
| 8 | "Kernel IR on a flat substrate" — which IR? Measure it | **Explained (§8), not measured** |
| 9 | Flat in the 1BRC test | **Not measured.** Arithmetic from measured parts in §8 |
| 10 | Construction outside an atom makes a flat value | **Measured as a cost**: 17 ns a row built flat against 33,400 ns a map (§3.2). Not built into the language |
| 11 | Fix the struct defect | **Fix written; proven at the kernel level** (§5.1) |
| 12 | "Not sure what they meant" (the brief's interpreter claim) | The brief described a kernel interpreter (`compile.vs`, `eval.vs`, "the z3d eval tier"). It was deleted on Oct 31 2026 (`.vs-retired-surfaces:46-50`, *read*), and `z3d` appears nowhere in the tree. Nothing depends on it |
| 13, 14 | TeaVM is on current branches, with the cohost integrations | **Confirmed**, and the first report was wrong to say otherwise: atom.broker `lane-m/teavm-u-repl-j6`, `-c1-j6`, `-c10-j6`; cohost `main` (`src/cohost/hosts/teavm.clj`). Nothing was measured on TeaVM |
| 15 | Fix `eve.flat/pack` | **Fixed and pushed** (§5.2). One decision is yours: it moves a flag bit in the chunk format |
| 16 | A flat value may sit inside a VS collection | **Works today as an opaque block, measured** (§3.3): a vector of 4 KiB chunks scans at 21–29 ns a row and compares in 90–518 ns |
| 17 | "VS says no? We have strong equality with Merkle hashing everywhere" | Before the fix VS compared `deftype` instances by identity on purpose, and tests pinned it. The fix makes an instance a value: equal type and fields are `=`, hash alike, and are one map key. Two caveats on "super fast compare" are measured in §3.3 |
| 18 | VS vendors Eve off `release/eve-0.9.3.2`; the flat work comes with it — right? | **Not set up, and not shown to work** (§6). VS reads whichever Eve directory sits beside it and nothing points it at the release branch. Pointed there on this box, Eve's flat code did not load; whether the cause is VS or this box's setup is not established |

## 3. Measurements

### 3.1 Where VS read time goes (`spikes/cost-model/NOTES.md`)

The first report blamed the function call. That was wrong. **A real call costs under 1 ns** (24.2 ns against 23.8 ns
for the same loop without it). The cost is **boxing a number or keeping a value**:

| What one loop iteration does | ns | bytes allocated |
|---|---:|---:|
| no fresh number box | 24.5 | 0 |
| one fresh number box | 547 | 160 |
| two / three / four | 844 / 1,139 / 1,414 | 192 / 224 / 256 |

Between 56 and 69% of the instructions of a boxed read are spent closing the iteration's memory scope; the read
itself is 3–22%.

| Read | ns | Note |
|---|---:|---|
| int32 struct field | 11.2 | inline |
| the same field named `id` | 5,440 | `id` is one of 56 reserved property names: 485× |
| float64 struct field | 1,496 | no inline float64 field |
| byte, 16-, 32-, 64-bit integer through a memory operation | 9.6–11.0 | 0 bytes |
| float64 through a memory operation | 2,709 | no float64 form exists |
| a two-byte read behind one helper, index a local | 17.7 | |
| the same helper, index computed at the call | 1,032 | the compiler boxes the temporary: 58× |
| `nth` of a stored value | 650–671 | the kernel's own row called directly: 91–93 |
| map read by keyword | 4,585 | 13 blocks, 992 bytes |
| protocol method call | 644 | a direct call of the same body: 49–57 |
| a function with `^long` hints | 6,975 | unhinted: 1,632 |

A number above 4,095, or any negative number, is boxed afresh each time: a loop that hands its counter to a call
runs 22.6 times slower from its 4,097th iteration.

### 3.2 Flat against persistent: build, memory, read

10,000 records (`spikes/flat-heap/logs/fh1-table.md`, `fh4-batch1.log`; `spikes/cost-model` t10, 8,192 records).

| | Maps in a vector | Structs in a vector | Flat rows in one block |
|---|---:|---:|---:|
| Build, per record | 33,400–41,300 ns | 6,100–6,250 ns | **17 ns** with the fill loop in its own function; 1,944–6,662 ns when the fill is compiled boxed |
| Allocated while building, per record | 21,446 B | 1,470 B | 16.5 B |
| Kept, per record | 1,565–1,571 B | 391 B | 16–21 B |
| Read one integer field in a scan | 6,469 ns | 825 ns | **10–13 ns** |
| Read one float64 | — | 2,168 ns | 3,708 ns (change 5 fixes this) |
| Point read | — | — | 7–11 ns in one block; 1.3–3.4 µs through a vector of blocks |

### 3.3 Atoms: deref, publish, compare, edit (`fh1`–`fh4`)

Each row is a loop over one operation on one atom or one value. "Flat" is the stand-in block. No workload across
atoms was run.

| Operation | Persistent value (10,000 maps) | Flat |
|---|---:|---:|
| `deref` | 1.0–1.9 µs | 1.5–2.9 µs (one 160,000-byte block) |
| A pack loop written in VS source: four `get`s a map, then a row append | — | 20.5 µs a map, nearly all of it the map reads; not a kernel packer |
| `reset!` | 11 µs | 661–857 µs (64 KiB chunk) |
| `assoc` the value into a map | 8.3–8.9 µs | 329–598 µs (64 KiB chunk) |
| `=` of two equal values built apart | 78–181 ns after the first compare | 1.2–2.1 ms every time (64 KiB chunks); 90–518 ns (vector of forty 4 KiB chunks) |
| First `hash` | 142–228 ms, 62.6 MB allocated | 1.6–2.9 ms (forty 4 KiB chunks) |
| Edit one field | 68–90 µs (`assoc-in`), 78–133 µs (`swap!`) | 89–107 µs as a `swap!`; 214–1,030 µs outside an atom |

Three readings:

- The stand-in block's publish and compare costs match one or two SHA-256 passes over it (65,536 bytes hash in
  318–330 µs). That is an inference from the sizes, not a trace. It describes how VS treats an opaque byte block
  today, not Eve's flat.
- **A double anywhere in a value defeats fast equality.** Two equal 10,000-map vectors holding a double take
  4.5–5.0 ms to compare every time; without a double, 78–181 ns.
- The 716–1,030 µs flat edit outside an atom is not explained. The investigation was stopped before it was followed.

### 3.4 The allocator and chunk size (`fh1`, `fh4`)

| Block payload | Allocate and free |
|---|---:|
| 8 to 10,000 bytes | 520–540 ns |
| 16,384 and 65,536 bytes | 14,400 ns |
| 262,144 to 900,000 bytes | 25,800–27,600 ns |
| Sixteen 10,000-byte blocks | 8.7–10.8 µs |
| One 160,000-byte block | 13–22.5 µs |

VS's allocator has size classes up to 10,240 bytes; anything larger takes a path 27 times slower. Eve's 64 KiB chunk
lands on the slow path. In VS a flat chunk should be at most 10,240 bytes, or the allocator needs classes up to
64 KiB.

### 3.5 Eve's flat code (`spikes/cost-model` t12, `spikes/eve-pin`, `spikes/eve-flat`)

Compiled by VS exactly as Eve writes it for the JVM (the branch VS reads):

| Eve reader | ns a read | bytes allocated |
|---|---:|---:|
| one byte | 3,110 | 697 |
| 16-bit | 8,978 | 2,030 |
| 32-bit unsigned / signed | 21,708 / 26,059 | 4,836 / 5,700 |
| 64-bit | 52,468 | 10,640 |
| the same reads through a VS memory operation | 9.6–9.8 | 0 |

The type hints alone cost 2.5 to 8 times. Eve's flat code is 16 files and 10,733 lines with 231 `^long` hints, 405
`aget`, 255 `aset`, 22 `System/arraycopy`, and 245 JVM-only branches against 0 for VS (*read*, at `67fbb79bf`).

A flat handle written as a `deftype` on VS answers `nth`, `hash` and `str`, and nothing else of the core: `count`
throws, `get` and a keyword call answer `nil`, `seq` throws, `=` is false (`spikes/eve-pin/NOTES.md` §5.1). VS's core
functions do not reach a type's own protocols, so a flat value has to be a kind the kernel's readers know.

On the JVM, after the fix in §5.2: opening a 10,000-row chunk went from 151 to 14.6 µs and packing 10,000 rows from
5.8 to 2.6 s. Reading through a row handle did not improve (2.0–2.5 µs a row; the handle's construction is the cost).

## 4. What to build, in order

Expected effects are measured stand-ins (the same read written the fast way by hand), not built results. The proving
tests are written and red today: 8 answers pass, 9 block-count assertions fail (`spikes/cost-model/proposed-tests/`).

| Order | Unit | Expected effect | Cost |
|---:|---|---|---|
| 1 | Land the struct value fix (§5.1) | an instance is a value; the wrong-key defect is gone | one landing with a kernel rebuild |
| 2 | Seven compiler changes (`jit_wasm.vs`, `wasm/backend.vs`, `analyzer.vs`): type the inliner's temporary; box once at a boxed sink; a declared field beats a reserved name; inline float64 and boolean fields; float64 memory operations; hints that do not slow a function; the list of forms that cannot allocate | helper reads 1,032 → 17.7 ns; float64 reads 1,496–3,708 → 11 ns; reserved names 5,440 → 11 ns; a scan's floor 10 → about 2 ns | one landing, no kernel change |
| 3 | Kernel: a scope that allocated nothing closes without keeping its value | `nth` and `aget` of stored values 650 → about 90 ns | kernel rebuild. **Its soundness is argued, not proven** |
| 4 | Eve's flat code loads on VS: find out why it did not on this box (§6) | Eve's real flat can then be measured on VS, and sped up | unknown until the cause is known |
| 5 | A flat chunk kind in the kernel: at most 10,240 bytes, digest carried with it, known to `count`, `get`, `seq` and `=`; with it the block copier | publish 661 µs → about the 11 µs of any sealed value; `=` 1.2 ms → hundreds of ns | kernel rebuild and a design pass against the memory model |
| 6 | `deftype` emits the flat sister over the same layout | build 6,100 → about 17 ns an instance | compiler, after 2 and 5 |
| 7 | Vendor Eve at a recorded commit with a check, and move VS's network client to Eve's current wire | "VS is Eve" becomes checkable | §6 |
| 8 | 1BRC flat variant; IR census | the two measurements still owed | measurement only |

## 5. The fixes

### 5.1 The struct defect (#11) — `spikes/struct-defect/NOTES.md`

**The defect, re-derived**: `(get {[(P. 1 2)] :hit} [(P. 1 3)])` answered `:hit`. A struct was never given a digest,
so every holder of a struct hashed alike. A struct-keyed `get` and five other map operations also trapped.

**The fix**: six commits, 19 files, +1,878 / −52 lines (`spikes/struct-defect/patches/`). A struct's digest is
SHA-256 over its type's signature and its fields in order. It is computed when the struct is first stored in a
holder. A second defect was fixed on the way: three sites wrote a block's flag word wrongly when the kernel's
encryption is on.

**Proven without a build**, on a test kernel made by replacing only the 19 changed kernel functions in the shipped
kernel:

| Check | Shipped kernel | Fixed |
|---|---:|---:|
| Struct digest rows, against an independent Python model | 1 / 13 | 13 / 13 |
| Flag word rows, encryption off and on | 3 / 8 | 8 / 8 |
| `=`, `hash`, map key through the program runtime | 1 / 4 | 4 / 4 |
| The 15 existing direct kernel tests | — | the same verdicts as before |

**Four existing assertions change**, each because of your sentence on equality: `fixed_layout_struct_test`,
`merkle_eq_test`, `fin_u5_records_test` and `deftype_equals_test` asserted that two instances with equal fields are
not `=`. `deftype_equals_test` stays red for an older, separate defect (a declared `equals` is not consulted by `=`).

**Cost of the fix**, in executed instructions for a two-integer struct: build 822 → 850; first store into a holder
429 → 11,877; later stores 429 → 567; `=` 2,075 → 1,012.

**Built, tested and merged**: `release/vs` is at `03afb7404` (Nov 16, 4:23 AM ET), a fast-forward of twelve commits
from `620dcabb8`. Compiler `981a7da173dd88c5`, runtime core `5abb719fb4988cd7`, kernel `f1ec74f69c3c0d8d`.

| Build step | Result |
|---|---|
| Kernel rebuild | 315 s, valid, built with encryption support as every shipped kernel is |
| Records | one compiler definition (`prog-h-ident-key?`) and the program-runtime module's 5 changed and 6 new definitions; all 2,811 encoded bodies equal an independently assembled copy of the same source; records check: stale 0, doubled 0 |
| Link | valid, 13,986,576 B; no unresolved calls; dispatch check clean |
| Install step | 415 s. It first stopped because the tool looks for the repository in the parent folder; the 1BRC lane's fix for that (`d29818bbb`) is taken as it is and is now on `release/vs` too |

| Test on the built compiler | Result |
|---|---|
| Direct kernel checks | 13 / 13, 8 / 8, 4 / 4; encryption checks 29 / 29 and 20 / 20 |
| `struct_value_test` (13 tests) and `struct_value_digest_test` (4 tests) | 119 and 23 passed, 0 failed |
| The flipped equality rows of the two files this box cannot compile | 17 passed (14 passed, 3 failed before) |
| 47 struct-key operations, one a process | 1 crashes, down from 9; the one left is `.indexOf`, the same before the fix |
| `fixed_layout_struct_test` and 29 more related files | pass |
| `deftype_equals_test` | 6 passed, 1 failed: the older declared-`equals` defect, as before |
| `fin_u15_hash_test`; `merkle_diff_test`, `merkle_sorted_test`, `merkle_phase5_cas_probe_test` | red or uncompilable on the shipped compiler too; unchanged |

| Wall-clock cost | Before | After |
|---|---:|---:|
| Build a two-integer struct | 3,582 ns | 3,641 ns |
| `conj` it onto a vector | 16,973 ns | 14,252 ns |
| `assoc` it into a map | 55,228 ns | 48,511 ns |
| `=` of two equal instances | 137 ns (answered false) | 282 ns (answers true) |
| `hash` of an instance | 1,502 ns | 4,349 ns |

**Not run**: `merkle_eq_test`, `fin_u5_records_test`, `pkt_a6d_types_test` and `net_walk_test` do not compile on this
box before or after the fix (§6); only their changed rows ran, as copies. Two threads sealing one struct at the same
moment is argued in the notes and exercised by no test. The whole suite was not run.

**Behaviour change to know about**: writing a struct to pages or over the network used to write wrong data silently.
It now refuses by name, because a struct has no wire form yet.

**One gate is broken on `release/vs` independent of this fix**: `scripts/check-artifact-freshness` looks for a file
under `vs/` and exits with an error in the standalone repository.

### 5.2 `eve.flat/pack` (#15) — `spikes/eve-flat/NOTES.md`

Pushed to `johnmn3/atom.broker`, branch `claude/vibrant-brown-nkj1q4`, two commits on top of the release tip of the
time (`e3f43054b`). A trial merge with the current tip (`5e005dcb9`) is clean.

| Commit | What |
|---|---|
| `676922f23` | `(open (pack x))` threw a class-cast error. `pack` now answers bytes, as its documentation says; `open` reads bytes, a checked handle or a flat value, and refuses anything else by name. A second defect is fixed with it: the checked reader refused **every** chunk the writer produced, because one flag bit had two meanings. New regression test: 10 tests, 289 assertions |
| `dbe719244` | Type hints only: 264 reflection warnings down to 1. Open 151 → 14.6 µs; pack 5.8 → 2.6 s; a full hash 109 → 30.5 ms |

Flat test suites, one JVM per namespace: 19,300 passing with 8 failures and 4 errors at the tip; 19,341 passing with
4 failures and 1 error after. The remaining five are the tip's own.

**Yours to decide**: the fix moves the root-recipe flag from bit 1 to bit 3 of the chunk's flag word, because the
format document gives bit 1 to the digest. Three golden test rows change. A chunk written with the old bit still
opens.

**Not verified**: any host other than the JVM. The investigation was cut off while checking them. I have not
reviewed the two commits myself.

### 5.3 Gate fixes merged to `release/vs` (`620dcabb8`)

`scripts/check-procedure-current` and `scripts/check-js` assumed VS sits in a `vs/` folder of a parent repository.
In the standalone repository the first always answered UNKNOWN and the second reported 51 false violations. Both now
read their layout from git.

## 6. Vendoring Eve (#18): "all of the new flat stuff will automatically be in there. Right?"

**Not today.** The sentence is right about Eve's source and wrong about what VS compiles and ships
(`spikes/eve-pin/NOTES.md` §6).

- VS holds no copy of Eve. It reads whichever Eve directory stands beside it; the only record of which one is a line
  of the README naming the public release `4a92129`, which has no flat code at all.
- One Eve namespace is compiled into the shipped kernel (`eve.hamt-util`). It answers 39 of 39 probes as the JVM
  does, and its input is identical at both Eve versions, so moving the pin forces no kernel rebuild.
- **On this box, Eve's flat code did not load.** Of 13 Eve namespaces tried with a one-line `(require …)` program,
  3 loaded and 10 were refused; 9 more were never tried (`spikes/eve-pin/NOTES.md` §5.2). `eve.flat.chunk` is among
  the refused. The refusal is the same each time: the `vs` command, run the ordinary way, does not expand a macro
  defined in the code it is compiling, and says macros need its second mode ("the session compile"). I re-ran that
  with a three-line program on `release/vs` `620dcabb8`: refused, exit 75. The second mode needs a small C host
  program that is not built in this checkout (`term/hosts/c/` holds its source and a build script). Two
  investigations that built and tried it saw it crash on a tiny macro program. I have not re-run that, so whether it
  is a VS defect or this box's setup is not established.
- At the release pin flat is inside Eve's core, so a VS that compiled Eve's types would compile the flat code with
  them. But Eve has no VS branch for flat: its handles are JVM classes.

The twelve gaps, in order, each with its failing command, are in §6.2 of the notes. The first five:

| # | Whose | Gap |
|---:|---|---|
| 1 | VS | a user macro expands in the command line's compile |
| 2 | VS | VS's own `Double` and `Float` files use a macro, so naming `Double` fails |
| 3 | VS | the tool that compiles Eve into the kernel cannot run (it stops at gap 1); three of its six sets have no committed output |
| 4 | Eve | Eve's own VS test task cannot find its tests, and accepts an empty run as a pass |
| 5 | VS | the Eve version VS reads is recorded and checked |

Written and banked for gap 5: a manifest and a check (`spikes/eve-pin/proposed/eve-pin.edn`,
`tools/eve-pin-check.py`), and `toolchain/eve-kernel` now takes the same `VS_EVE_ROOT` override as the launcher (on
the lane branch, not on `release/vs`). What VS reads of Eve at the pin is 138 files, 2.7 MB, so a committed copy
would be small.

One gap is a real migration, not a copy: at the release pin Eve's network wire is generation 3 and refuses
generation 2, which is what VS's network client speaks.

## 7. Corrections to the first report

| The first report said | Measured |
|---|---|
| A read behind a call costs 1–7 µs because of the call | The call is under 1 ns. The cost is a boxed number or a kept value |
| The one-line helper did not inline | It is inlined; its copy compiles boxed |
| An int32 field read costs 5,375 ns, more than a float64 | That field was named `id`, a reserved name. An int32 field reads in 11.2 ns |
| VS's typed arrays are a home for packed columns | They hold boxed numbers |
| The TeaVM and cohost claims could not be found | They are on the branches you named |
| Rejected: flat at every deref; IR on a flat substrate; flat 1BRC; construction outside an atom is flat | You overruled these. The first and last are measured here; the middle two are still owed |

## 8. Still owed

- **The request itself (#1)**: Eve's flat objects have not been made faster on VS. They have not yet run on VS here.
- **1BRC (#9)**: not measured. Arithmetic from measured parts: about 14 characters a row at 11 ns each, plus about
  five slot operations at 10 ns, is roughly 200 ns a row with no allocation. The 1BRC lane measured 7,624 ns a row
  (*cited*, `grok/1brc-fold-fix`). This is arithmetic, not a run.
- **IR on a flat substrate (#8)**: three different things were being called "IR". (a) The compiler's live IR: each
  analyzed form is a tree of small fixed-layout blocks, one allocation a node (`src/vs/ir.vs`). (b) The per-form
  records on disk: compiled modules, not IR (9,247 definitions; the link's stream is 1.83 MB). (c) A proposed packed
  IR: one flat chunk a form, so IR could be cached or streamed. The first report meant moving (a) to (c). The
  measurement that decides it is the number of IR nodes a form and the share of compile time spent allocating them.
  It was not taken.
- **Flat heap under load (#7)**: several atoms, several threads.
- **Sister types (#3), typed columns (#5), block copier (#6)**: not built.
- **Review**: neither the struct patch nor the Eve commits has had a second reader.

## 9. Where everything is

| What | Where |
|---|---|
| This report, the status log, every investigation's notes, probes and logs | `johnmn3/valuescript`, branch `lane-m/vs-flat-analysis`, `docs/vs-flat-analysis/` |
| Gate fixes | `johnmn3/valuescript`, `release/vs`, `620dcabb8` |
| The struct fix as patches | `docs/vs-flat-analysis/spikes/struct-defect/patches/` |
| The `pack` fix | `johnmn3/atom.broker`, branch `claude/vibrant-brown-nkj1q4`, `676922f23` and `dbe719244` |
