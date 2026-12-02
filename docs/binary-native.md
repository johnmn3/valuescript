# Binary-native VS: the operator's decisions and what they add up to (2026-11-24)

A decision record and its plan. `spike/binary-native` (another lane's scoping spike: a `byte` leaf type-key on the string
layout) is read against this file in §6; B1, the flat value, is §7.

## 1. The decisions (operator, 2026-11-23/24, verbatim)

- "Whatever we do, we need to do one or the other, and go all the way, over fully strings, with a way of doing bytes
  over them and out of them, or over fully bytes, and a way of doing strings over them."
- "We should probably stay within the wasm ecosystem in that regard."
- "In atoms, I want strings to be efficient ropes - similar to what we impl'd in the narcis repo."
- "Under the hood, I'd like VS strings to be persistent like vectors, but with optional line numbers and things needed
  from buffers like narcis."
- "From a 1brc perspective, we want the whole thing to be as allocationless and reclaimless as possible."
- "A high perf projection from i32/i64/f64 to the JVM world and the JS world, via our transducers and cursors, that
  are allocationless until necessary, is what we're driving towards."
- "From disk to atom, we want to go allocationless, like we're doing in 1brc. When it hits the wire it should go as
  flat values, in the atom, persistent, everything in between, allocationless, and on disk, this binary format."
- "We should be able to stream bigger than memory while not holding on to the head."
- "Roped, in atom. Flat, it'll auto compact. Between atom, disk and io, allocationless."
- What a byte reads as, invalid sequences, source-position units: "Clojure" / "Let's do what Clojure does here" /
  "default to clojure, which I think handles utf-16 natively".
- "We don't need to be backward compatible in alpha, pre-release."
- "Transient builder is fine." · "We do want SIMD. We want to accellerate with it." · "We can make tagged reader for
  hex bytes."
- (2026-11-24, on eve and binaries) "Why doesn't eve speak in these binary values natively?"
- (2026-11-24, the design) "Okay, so our deftype has two outputs. A persistent construction And a flat construction
  What I'm proposing: A third, pure-view construction, that is allocationless, like the goose-language. When you
  construct a deftype, it also creates the views over that data that can create the allocationless functions that map
  inputs to outputs, using our transducers-all-the-way-down work. And, WRT the, 'Each host has to be taught what a
  binary is,' what if we just had an eve.bin ns that ships with eve, and all clj*s have to do is plug in their low
  level handlers to the eve.bin adapters and then it'll automatically conform to the bin handling. So, the
  allocationless, third representation of eve objects, will allow for allocationless mapping between flat types and
  persistent types, whenever the atom comms with IO or disk. Whenever it is IO/IO, disk/IO or disk/disk, we should be
  able to do flat-to-flat, or flat-to-any target shape, without allocation involving eve persistent data."

## 2. What they add up to

Bytes are the base; text is a typed view over bytes; both are persistent.

- **Flat value.** Eve's flat form: an `EVS1` chunk (eve `doc/flat/FORMAT-V1.md`; 64 KiB target, 32-byte header,
  little-endian, 8-aligned, read in place, optional per-chunk SHA-256), designed as eve's wire AND storage form; a
  file is `chunk* directory tail`. Binary and text inside it are byte runs (the Component Model canonical ABI's
  `list<u8>` and `string` in `utf8` stay the shape at a component boundary, not the storage format). The VS
  flat-io adapter's chunk is a string leaf today (`adapters/flat-io/vs`); it moves to B1's binary value.
- **Rope.** Past a size threshold a value is a persistent tree of flat leaves, shared structurally like a vector.
  Each node caches its children's summaries, as narcis's `eve.text` nodes cache length and line count
  (`vendor/eve-text/src/eve/text.cljc`). The summaries are byte length, UTF-16 unit length and line-break count. A
  small rope is one leaf, which is the flat value ("it'll auto compact").
- **Clojure's semantics without UTF-16 storage.** `count`, `subs`, `nth` on text answer in UTF-16 code units, as
  Clojure's do; the unit summary makes that O(log n), and O(1) inside an all-ASCII leaf (a leaf flag). Leaves stay
  the UTF-8 bytes the disk holds, which is also what Clojure's own `slurp` / `spit` read and write.
- **Cursors.** A source (a file, a socket, an atom's rope) offers a cursor: a position and a step over byte windows
  (`docs/transducers-from-the-ground-up.md` §5.2). Fields are `(offset, length)` views of the current window; nothing
  is allocated until a value escapes the step. Typed views read i32 / i64 / f64 in place.
- **Bigger than memory.** A cursor holds one window; a window is dropped when the cursor leaves it. A view must not
  outlive its window: a value that escapes is copied (a station name, once per new key).
- **Binary.** Immutable, value-equal, never equal to text. A byte reads signed (−128..127), as Clojure's; an unsigned
  read is a named function. A transient builder freezes into the value.
- **Source form.** `#bytes "0a1b…"`: the bytes in hex, no layout. Typed data prints as its numbers under its own tag.
  Disk and wire never carry hex.

## 3. Settled by the operator (2026-11-24), and the work each one is

None of these was a real choice: each follows from "default to Clojure" and the decisions above.

1. **UTF-16 units, as Clojure.** VS's `eve.text` counts code points today (its docstring: "code points on basilisp,
   jolt and ValueScript"); VS's text moves to UTF-16 units.
2. **One generic string type** (operator: "a generically useful string type, that acts more like a vector, but works
   well in editor buffers and as general purpose, high performance strings as well. The can be much longer leafs than
   vectors than 32 maybe, since its typed data"). Leaves are byte chunks far wider than a vector's 32, every byte
   kept, line breaks a cached summary; `eve.text`'s line view (CRLF one break, lines per leaf) is built over it.
3. **Lone surrogates: "Follow clojure behavior".** A string can hold one. Leaves carry it (generalized UTF-8, or a
   per-leaf UTF-16 arm): an implementation choice, measured when built.
4. **`compare`: "Fix it up, to work like clojure".** Text orders by UTF-16 units; the byte comparison gets the known
   fix-up above U+FFFF.
5. **Equality and hash are the content's**, never the tree's shape.
6. **SIMD is two unfinished parts of our own tools, not a limit of wasm or C.** Verified at 4e0f32e3d0: VS's linker
   walks instructions in `lk_inext` (src/vs/kernel/wasm/boot.vs), which reads the `0xfc` and `0xfe` opcode prefixes
   and not `0xfd`, SIMD's, so a module using SIMD stops the link (`die 81`); the native lane's wasm-to-C translator
   (spike/chicory-selfhost/emit-c/spike/modc/ModC.java) lists SIMD among the instructions it does not translate yet.
   Both are work items. Word-at-a-time scanning needs neither and comes first.
7. **i64 in a JS host** (operator: "A cljs or similar consumer can let it ride their runtime as a `#eve/i64` or
   something. Like we do with the rest of our types that don't have host representations. Then we give it a 2^64 impl
   using js bit shift stuff"). A tagged value with its own 64-bit arithmetic over two 32-bit halves.

## 4. Still open

- **On disk** (operator, 2026-11-24: "I actually wanted to store eve data structures as 'flat values' on disk. They're
  designed to be an efficient wire format... That was the plan for them."): the disk form is eve's flat `EVS1`
  chunks. Open inside that: FORMAT-V1 §12 defers the persistent spine over chunk leaves and the directory's zone maps,
  so a flat value larger than a chunk is rewritten whole on any interior edit; the rope (B3) is that spine, its leaves
  chunks. One binary encoding (operator, same day: "the scalar binary blob that gets written in to the disk atom
  persistent blob store should be the same as we store in flat data and on disk. Those binary on disk types should not
  be different."): a binary value's bytes are the same in an atom's blob store, a flat chunk and a file, moved by
  copy, never re-encoded. Per eve `doc/flat/STATUS.md:84` the research ran on no disk domain and no second process; IMPL-PLAN H1 is
  the disk-domain lane.
- **The leaf width and the flat/rope threshold**: measured, not chosen here.
- **eve speaks binary natively: `eve.bin`** (operator, 2026-11-24, §1). One namespace in eve's shared code owns a
  binary's semantics — the value, `=` and hash by content over its `0x28` bytes, compare, slice, signed and unsigned
  reads — over eve's existing per-host byte seams (eve.flat-io's chunk handlers, eve.slab-io's block reads), so a host
  conforms by plugging in its low-level byte handlers and nothing else. A binary is a view where its run lies (a flat
  chunk, a slab block, an mmap'd domain); host byte arrays appear only by explicit conversion. It replaces the
  per-host recognition patch (round A's first (b)). Design and change list: §7.2.
- **"Like the goose-language"** — the operator's reference for the third, pure-view construction (§1), identified by
  the coordinator (2026-11-24): Goose, by Wouter van Oortmerssen (`https://aardappel.github.io/goose/`; the spec
  `docs/goose_spec.html`, `docs/design/serialization.html`, `docs/design/root_structs.html`, read live for §5.2's
  quotes). §5.2 builds B2 on its five techniques, each mapped to this tree.

## 5. Implementation plan, in dependency order

Each phase ends at a done bar measured on a probe pair (kernel or corpus changes) or in THE SESSION (a form the fast
loop serves); Clojure 1.12.0 is the oracle for every semantic row, as for the Clojure-semantics reds.

| phase | what                                                                                                                                                                                                                                                                                          | done bar                                                                                                                                                                                                        |
| ----- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| B0    | Read `spike/binary-native` (the other lane's scoping spike: a `byte` leaf type-key on the string layout, `rt-bin-*`, four proofs) against §2-§3; keep what fits, name what does not                                                                                                           | a written verdict per spike commit, in this file                                                                                                                                                                |
| B1    | The flat value: binary (immutable, value-equal, never `=` text, signed byte reads) and text as UTF-8 bytes with an all-ASCII flag and a cached UTF-16 unit count; `count` / `subs` / `nth` / `.charAt` / `compare` in UTF-16 units, as Clojure; lone surrogates held; hash and `=` by content | `deftest` rows against Clojure 1.12.0 for every row above, non-BMP and lone-surrogate cases included; the non-UTF-8 byte round trip (`slurp-bytes` / `spit`) cmp-identical with `sha256sum`                     |
| B2    | THE VIEW, deftype's third construction (operator, §1; replaces the hand-written cursors) — §5.2                                                                                                                                                                                               | vanilla 1BRC through views, bytes allocated per row measured, fold ms against today's row fold; a file larger than memory streamed with flat resident memory; `records.vs check` within 2x of records.py (§5.1) |
| B3    | The persistent rope: wide byte leaves (width measured), per-node summaries (bytes, UTF-16 units, line breaks), structural sharing, a transient builder, auto-compaction to the flat value below a measured threshold; `eve.text`'s line view over it                                          | narcis's `text_test` rows pass over the rope; edit and lookup at a 1,000,000-line document against narcis's figures                                                                                             |
| B4    | Atom and wire: the rope as an atom's value (persistent, structurally shared across swaps), flat on the wire, the disk form decided (§4)                                                                                                                                                       | a rope round-trips an mmap atom across a restart; wire bytes equal the flat value's                                                                                                                             |
| B5    | SIMD: VS's link reads the `0xfd` prefix (`lk_inext`), the native lane's `ModC.java` translates it; byte scanning moves to it                                                                                                                                                                  | a module with SIMD links and runs under wasmtime and natively; 1BRC fold ms against B2's word-at-a-time                                                                                                         |
| B6    | Retire the byte view: the 479 files carrying `{:vs/lang true}`'s byte addressing, the 921 `.charCodeAt` sites and the toolchain's 204 byte-access sites move to binary values and cursors; `#bytes "<hex>"` reader; `#eve/i64` with 64-bit arithmetic over 32-bit halves for JS hosts         | the census at 0 byte-view sites; records.vs and the build tools re-measured against records.py (today 6-50x)                                                                                                    |

### 5.1 The build tools are a named use case of B2 and B6

The `.vs` build tools (records.vs, session-start.vs, vs-build.vs; `docs/build-as-library.md` §8) are byte-identical to
the Python they replace and still 3-14x slower, and B2 and B6 must close that, not only 1BRC. MEASURED (the records
port, 2026-11-24, wasmtime; native `vs-aot --host` about 1.4x faster):

| verb                                   | records.vs | records.py |
| -------------------------------------- | ---------- | ---------- |
| check (whole tree)                     | 72.9 s     | 9.5 s      |
| stamps                                 | 37.5 s     | 3.8 s      |
| write --forms (eve group, 1,362 units) | 45.3 s     | 3.2 s      |
| write whole-file (7 corpus files)      | 243 s      | 19.8 s     |
| linkstream                             | 71 s       | ~4 s       |
| evestream (full closure)               | 116 s      | ~5 s       |

UPDATE 2026-12-01 (Perf-C; receipts `bench/perfc/records-speed/RECEIPTS.md`): records.py is deleted (John: the Python
records tool is never run again), so its column is history. On the tree of 18,850 definitions, wasmtime, this box:
check 82.7 s -> 38.5 s (median of three; records.py measured 11.6-11.8 s warm here before its deletion), linkstream
69.5 s -> 50.3 s, evestream 141.7 s -> 113.0 s, bundle 25.3 s -> 18.1 s, every output byte-identical to the build
before. The floor named below turned out to be two costs a program can avoid, measured
(`bench/perfc/records-speed/micro*.vs`): (1) a loop runs unboxed, 10-20 ns a byte, only while its body is byte reads,
arithmetic, `<` / `>=` in if / cond, nested loops of the same and an aget / aset of an int-array parameter — a let, an
and, an or, an = or a call in the body puts every iteration on the boxed path, 360-1,080 ns a byte; (2) a persistent
map assoc (40 us) or set conj (36 us) a record, where an array table reads in 2.2 us. `vs.toolchain.scan/form-end` is
the first shared piece written to that shape: the four source splitters run 11-40x faster with it.

The port names the floor as the runtime's per-operation cost, not records.vs: a persistent map assoc ~45 µs, a vector
conj ~9 µs, a lazy-seq step ~28 µs, a byte-string join piece ~7.5 µs, a byte in a loop ~0.5 µs; and `str` / `str/join`
cannot be used on byte data (they read a string led by 0x01 as the symbol carrier's `\x01ns\x00name`, dropping the
0x01 and reading a later 0x00 as `/`; bytes >= 0x80 pass unchanged — the coordinator's correction, re-derived in §7). So:

- **B2** reads records, sources and module bytes through cursors and views (a record parsed as offsets into its file's
  bytes, never a vector of line strings and a map per leaf), and its done bar adds: `records.vs check` within 2x of
  records.py on the same tree.
- **B6** moves the build tools off the byte-string view onto binary values and cursors, and its done bar adds: every
  records.vs verb, session-start.vs's harvest and vs-build.vs's build within 2x of the Python on the same inputs, with
  their outputs still byte-identical. Where the floor is a runtime cost (assoc, conj, lazy step), the fix is the
  runtime's, named and measured.

### 5.2 B2: THE VIEW — deftype's third construction, on Goose's five techniques

`eve/deftype` emits, beside the persistent type and the flat sister, a VIEW type: the schema plus an offset over bytes
that already exist (a window of a file or socket, a slab block, a flat chunk), no owned memory, every field read in
place. Views feed transducers whose sink is a flat builder, so IO/IO, disk/IO and disk/disk are flat-to-flat (or flat to
any target shape) with no persistent allocation; persistent structure is built only on entry to an atom. `eve.bin`
(§7.2) is the first view: a binary is its run where it lies. The design takes five techniques from Goose (§4), quoted
from the live spec (read 2026-11-24):

1. **The root rule.** Goose §9.1: "A reference/slice must not outlive the variable that owns its target, and must never
   observe its target at a wrong type. … This outlives-rule is the only "borrow checker" the language has." §9.2:
   "Every reference/slice value has one or more static roots. Each root is a local or global variable, or a temporary
   …, that bounds the scope the target lives in." Here a view's root is its window, block or chunk. THE ANALYZER checks
   statically that a view never escapes its root — stored into an atom, captured by a closure, returned past the
   window; where that cannot be proven the value is copied once at the boundary (`eve.bin/own`). §2's "a view must not
   outlive its window" becomes a compile-time check, not a convention; until the check exists, the runtime rule holds
   it (a block view carries its read's pin, `eve.bin/pinned`; a host without a GC hook copies).
2. **Destination-passing construction.** Goose §4.3: "A constructed nonfixed value is built directly in its receiving
   storage, including through calls and the selected branch of an if/match/case-dispatch." Here the pipeline's sink —
   a flat builder over the output buffer (eve.flat-io's `buf`), or an atom's block on `swap!` — is passed down and every
   step writes into it, so flat-to-flat has no intermediate value.
3. **Compile-time function values.** Goose §7.6: "Function values are compile-time entities passed as generic parameters,
   not runtime data." Here a transducer pipeline known at its call site fuses into one allocationless loop (the
   analyzer's fold walk and the auto-par-fuse rewrite already do part of this); a pipeline composed at run time falls
   back to the ordinary path.
4. **Narrow self-relative offsets, 0 = null.** Goose §3.9: a relative reference is "stored as a narrow offset instead
   of an address", self-relative by default, and "Both forms can be made optional … which reserves offset 0 for null."
   FORMAT-V1 already does this inside a 64 KiB chunk (u16 offsets, WIDE u32).
5. **Bump scratch freed at scope exit.** Goose §1.2: "Each data stack is a bump pointer. Growth never moves memory";
   values "are pushed in lifetime order and popped en masse when the owning scope exits." Here: rule 12's per-thread
   scratch for a builder (`ThreadUnsafe…`, never published, fully overwritten before any read, thrown away by its
   thread) — never an arena the tally or the epoch knows about.

Where this design goes past Goose:

- **Verify, then VIEW.** Goose's `from_bytes` "checks the prefix, runs the verifier over the payload, and then copies
  the payload into the result's element region" (serialization.html §5); only `bytes_of` "copies nothing". Here eve's
  verifier (`open-checked` / `enter-checked-extent!`) answers a view, not a copy.
- **Sharing.** Goose has single owners. Eve's persistent tier keeps structural sharing and THE TALLY; views are the IO
  and disk tier, and a persistent value is built from a view only on entry to an atom.

The view type offers no way to be stored, only read or written into a builder (rule 12's discipline). Its done bars are
B2's row above. Its first measurement is §7.3's.

## 6. B0 verdict: `spike/binary-native` read against §2-§3 (2026-11-23)

The spike is six commits over main `6b3cda03e7` (2026-11-23 11:21-11:47 AM ET), written and never built or run: its J job
(`run-on-j.sh`) was filed and no log came back. Read commit by commit at `9a622fc8a9`:

- **`05740c5f1f`** STATUS opened, base recorded — **drop**: a lane log of another box; nothing in it binds this tree.
- **`e4b4a35809`** SPEC: the census (479 `{:vs/lang true}` files, 921 `.charCodeAt` sites, …), the layout, decisions
  D1-D7, five forks — **adapt**. Keep the census (it is §5 B6's count), D1 (a binary is the flat-bytes leaf under its
  own type-CID, typekey `'byte'`), D4 (the symbol carrier unchanged), D5 (`=` binary-binary by bytes, never = text, its
  own hash arm) and forks 1, 2, 4 (not the byte-array kind, not a prefix byte; the predicate is `binary?`). Drop D2 and
  D3 where they contradict §1-§3: D2 makes a char a code point and refuses invalid UTF-8 as text, where the operator
  ruled UTF-16 units and lone surrogates held ("default to clojure"); D3's lossy `slurp` is a change no row of B1 asks
  for. D6's printed `#bytes"…"` waits for §2's tagged reader (B6).
- **`34e6171e8c`** STATUS: the construction path — **keep** as a reading: the leaf is CID @0, length @16, word @20, bytes
  @24, and `string_is_string` compares the CID, so a binary is no string with no other change.
- **`e3871956dd`** the code: kernel `binary_create` / `binary_is_binary` (string.vs), kval `fvk` arm 21,
  `rt-bin-of/str/?/len/byte/slice`, an `eq_raw` binary arm, spit verbatim, core `bytes` / `byte` answering binaries,
  `binary?`, `slurp-bytes` — **adapt**. Keep the CID (LO `0xC1C2C3C462797465`, HI `0xC8C8…`), `rt-bin?/of/str/len`, the
  `eq_raw` arm, spit's binary arm, `binary?` and `slurp-bytes`. Move the constructor into the program_runtime port
  (`alloc_sized`, as `leaf_new` builds a string): `binary_create` in string.vs rebuilds the kernel for a body the port
  already has the pieces of, and the spike's `rt-bin-of` traps past 10,216 bytes (`string_create`'s cap) where a file
  is any size. Drop `bytes` and `byte` answering binaries: the 236 `(bytes …)` sites and every `{:vs/lang true}` caller
  read the result as a string (`.charCodeAt`, `.-length`, `=` against text) — that is B6's migration, not a flag day in
  B1; the binary is built by its own name, `binary`. Drop the unsigned `rt-bin-byte` as the only read (§2: a byte reads
  signed; the unsigned read is a named fn). The kval arm and `typekey-bytes` wait for B4 (eve's codec).
- **`a9c3f90e1f`** proofs `test/vs/binary_native_spike_test.vs` and the J driver — **adapt**: the round-trip and class
  rows carry into `test/vs/b1_binary_test.vs` (with signed reads, hash, a split pair kept apart in bytes); the
  wasm-through-binary row waits for B6 (`wasm/parse` reads strings); the driver is bash for another box and is dropped
  (§7 says how B1 is proved here).
- **`9a622fc8a9`** STATUS: the J job filed — **drop**: no result exists.

What the spike lacks for B1 is every text row: its strings keep VS's code-point chars, so `(count "😀")` stays 1 where
Clojure's is 2. Missing, each a §3 item: the **UTF-16 unit count** (the leaf's index word caches code points); **count,
subs, nth, `.charAt`, seq and index-of in UTF-16 units**, a 4-byte sequence two units and a cut through it a lone
surrogate; **lone surrogates held** (the port's `utf8_width` refuses `ED A0-BF`, so `(str (char 0xD83D))` counts 3);
**a pair joined from its halves is the pair**, so `=` and hash by content hold; **`compare` as Clojure** past a lone
surrogate (the comparator read a BMP char against a pair's second unit as 0). The **all-ASCII flag** exists already as
the index word's state 1 (program_runtime.vs THE INDEX WORD); B1 keeps it and moves the word's count to UTF-16 units.

## 7. B1: the flat value (2026-11-23/24)

**The change list** (rule 22: frozen before the probe pair's build; one build carries all of it):

1. `src/vs/kernel/wasm/program_runtime.vs` (a kernel port: K1 re-encode; no kernel source changes, so no `kernel.wasm`
   rebuild):
   1. `utf8_width`: `ED A0-BF xx` is a character (a lone surrogate, one UTF-16 unit).
   2. Units: `str_ccount`, `six_class` (the index word's count) and `rt-str-cidx` count UTF-16 units; `six_table`'s
      entries are unit positions (byte offset << 1, | 1 for a pair's low half), walked by the new `str_uwalk`;
      `str_upos` replaces `str_cpos` in `subs` and `rt-str-char-at`; `u16_char` answers a pair's surrogate chars;
      `u16_slice` cuts a pair; `str_chars` (seq), `rt-first-char` and `rt-reduce-str` yield units.
   3. `bytes_cmp` compares unit streams past the first differing byte (`u16_cmp_from`).
   4. Text joins join a lone high surrogate with a following lone low one (`wtf8_pair`, `wtf8_join`): `scat`,
      `scatn` (`str` of 3-8 parts) and `pstr_all` (`apply str`, through `pconcat_txt`). `rt-bytes` (`bytes`) keeps a
      verbatim copy (`bcat`).
   5. The binary value: `binp`, `bin_new`, `bin_eq` (an `eq_raw` arm), `wide_bin` (a `wide_of` arm, tags 98 / 99),
      spit's binary arm; rows `rt-bin?`, `rt-bin-of`, `rt-bin-str`, `rt-bin-len`, `rt-bin-ubyte`.
2. `src/vs/core.vs`: `binary` (arities 0-3 and the spread row), `binary?`, `binary-ubyte`, `slurp-bytes`,
   `prog-h-bin-nth` (signed); binary arms in `nth` (2, 3), `count` and `char-count`.
3. `src/vs/core_vars.vs`: the four names in the roster — so the vars port's context record re-encodes (its
   `roster-source`).
4. Tests: `test/vs/b1_text_utf16_test.vs`, `test/vs/b1_binary_test.vs`.

**The build** (procedure.md §1 step 7, a probe pair): program_runtime and vars K1-re-encoded (census k1 · dsl-emit ·
wat2wasm · parity · kernel-records), core.vs harvested, `records.py check` stale 0, `records.py linkstream`, one
`toolchain/byform-link` at the default `:direct` policy; the named tests run with `VALUESCRIPT_PATH` at its image.

**The oracle.** Clojure 1.12.0 on the JVM (JDK 21), fetched by the Clojure CLI:
`clojure -J-Dfile.encoding=UTF-8 -Sdeps '{:deps {org.clojure/clojure {:mvn/version "1.12.0"}}}' -M -e '(load-file
"test/vs/b1_text_utf16_test.vs") (clojure.test/run-tests (quote b1-text-utf16-test))'` — 64 assertions, 0 failures:
the text test runs unchanged on the JVM. The binary test's signed reads are Clojure's: `(vec (.getBytes "é€" "UTF-8"))`
is `[-61 -87 -30 -126 -84]` and `(vec (byte-array (map unchecked-byte [1 0 255 195 40 128])))` is
`[1 0 -1 -61 40 -128]`. Clojure has no binary value, so the binary equality and hash rows are §2's. On the shipped
pair `a1e26109` before B1, `b1_text_utf16_test`: 24 passed, 40 failed.

**The line between binary and text: U+0001 and bytes past 0x7f through `str`** (the coordinator's rows, 2026-11-24, from
the records.vs port; `test/vs/b1_text_u0001_test.vs`, 31 rows, Clojure 1.12.0: 31 of 31). Re-derived on the shipped
pair `a1e26109` (a user namespace, `vs run`, 12:00 AM ET):

- **A leading U+0001 is dropped — real.** `(def u1 (str (char 1) "ab"))` counts 3, then `(str u1)` 2, `(str u1 "c")`
  3, `(str "x" u1 "c")` 4, `(clojure.string/join [u1 "c"])` 3, `(apply str [u1 "c" "d" "e"])` 5,
  `(with-out-str (print u1))` 2, and `(= u1 (str u1))` false; Clojure answers 3, 4, 5, 4, 6, 3 and true. The producer
  is the symbol carrier: a program symbol is a string whose first byte is 0x01 (abi.md §Bytes), and `str` and the
  printers ($coerce_str / $pstr1) render such a string as the symbol it carries. Text that begins with U+0001 and the
  symbol `ab` are the same bytes, so no arm of `str` can tell them apart; the fix is a symbol value class of its own, as
  keywords got theirs in UP1 A1 (`'kwlf'`) — the reader's and the emitter's symbol literals (jit_wasm.vs `-w1istr`),
  `symbol` / `symbol?` / `name` / `namespace`, the printers, `=`, hash, map keys and the merkle arm. Not built in B1.
  The coordinator's repro (12:3x AM ET) is the same producer: `(str (char 1) "va" (char 200) (char 0) "z")` reads back as
  the symbol `va\u00c8/z` — its 0x01 dropped, its NUL the symbol's `/` — so `count` is 7 for Clojure's 8,
  `clojure.string/join` and `apply str` lose a byte a piece, and `compare` with a string throws "Cannot compare"; a
  string LITERAL `"\u0001va-x"` is read as the symbol `va-x` and walls the compile (rc 75, `Unable to resolve symbol:
  va-x`), so the test spells it `(str (char 1) "va-x")`.
- **Bytes past 0x7f re-encoded — not reproduced** in a user namespace: `(str (vs.core/byte 200) "z")` keeps the bytes
  `[200 122]`, as do `str` of three parts, `clojure.string/join` and `apply str`; text past ASCII (`"é" "漢" "😀"`)
  passes through `str`, `join`, `apply str` and `print` unchanged (the six non-ASCII rows pass on the shipped pair).
  It waits for the records.vs port's exact form (its namespace is `{:vs/lang true}`; the byte view is B6's).
- **Binary takes no text path**: `(binary 1 200 "A")` reads `[1 -56 65]` (`test/vs/b1_binary_test.vs`).

**The probe pair and its results** (2026-11-24, 12:31 AM ET). Two builds, the budget's two:

1. Build 1 (11:45 PM - 12:08 AM ET): program_runtime K1 re-encode (census 144 s, 3,056/3,056 defns, parity 3,056/3,056
   equal) · vars (35/35) · core.vs harvested · `records.py check` stale 0 · linkstream 4 s · `byform-link` refused
   first: `bake: kernel.hm_cur_init not a kernel export` — the tree's program_runtime imports `kernel/hm_cur_init`
   (lane D3) and the shipped `kernel.wasm` `ad3b0e7f` does not export it, so no pair links from this tree's records over
   the shipped kernel. The kernel leg ran (`KERNEL_KEYSTREAM=1 kernel-rebuild`, fresh dir, window 160; census:
   `ks_lowered` and `hm_cur_init` present, `kernel.wasm` `cc4bbbed80e69ea2` 402,859 B; runtime leg `cba89232d69736b6`,
   K1), swapped in for the link only and restored after. Image `38414f10b7ec9d3f`: `b1_text_utf16` 63/64 — the one
   red, `(compare "\ud83d" "😀")` -2 for Clojure's -1, the prefix length counted from a pair's low half one unit long.
2. Build 2 (12:21-12:31 AM ET), the one fix (`u16_cmp_from`: the units left from a low half are one less): re-encode
   (parity 3,056/3,056), check stale 0, linkstream, `byform-link` over the same kernel leg: **byform VALID: 17,961,813 B
   sha 35e268ee607ca807**, 287 s, ARM-CHECK CLEAN; the unresolved-callees read (re-run on the real path: the link's
   own read went through the work root's symlink and wasmtime refused it) 0 UNRESOLVED, 1 STALE
   (`vs.analyzer-scope/char-code-at-0`, a line to delete, not a callee). No speed gate ran (a probe pair, no land).

On image `35e268ee607ca807` (`VALUESCRIPT_PATH`, `vs test`):

| test                                                                                     | result     | against Clojure 1.12.0                                                                                                                                                                                                                                                                                             |
| ---------------------------------------------------------------------------------------- | ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `b1_text_utf16_test`                                                                     | 64/64      | Clojure 64/64; the shipped pair 24/64                                                                                                                                                                                                                                                                              |
| `b1_binary_test`                                                                         | 32/32      | the signed reads are Clojure's `byte[]` reads                                                                                                                                                                                                                                                                      |
| round trip witness                                                                       | equal      | `sha256sum` of the file the test spat back from `slurp-bytes` = printf's 18 bytes: `06fc76335d2b5206…97cae2be` both, `cmp` rc 0                                                                                                                                                                                    |
| `b1_text_u0001_test`                                                                     | 8/31       | Clojure 31/31; the 23 red rows are the symbol carrier (above), not B1's to fix within its two builds                                                                                                                                                                                                               |
| `numerics_strings_test`                                                                  | pass       | re-pinned to Clojure's units (`(count "𝄞")` 2, `(nth "𝄞ab" 0)` 55348, `index-of` 3, the bounds message's length 4)                                                                                                                                                                                                 |
| `pkt_a1_values`, `subs_call_route`, `string_seq`, `tatwd_u2_kernel_rows`, `fin_u15_hash` | pass       | the first three re-pinned to UTF-16 units; the hash pins stand (bytes unchanged)                                                                                                                                                                                                                                   |
| `string_units_pairing`, `host_interop_g13`                                               | 1 red each | the byte view's `(.indexOf "héllo" "l")` answers 2 for 3 — red on the shipped pair too (re-derived), not B1's                                                                                                                                                                                                      |
| `native_reduce_test`                                                                     | WALLED     | `run: form 155 quot` in `realisation-counts` (`sequence` / `map` / `range`, no string); on the shipped pair, with and without the core, it runs. No record B1 changed names `quot`; unattributed — the probe carries the rebuilt kernel `cc4bbbed` and the branch's records, so the split needs a probe without B1 |

**Gaps, named.** A binary as a map or set key keys by identity (`$k7tokey`'s fall-through; its key arm and `$k7_fromkey`'s
read-back land with B4's codec). `(str binary)` renders `#object[]` and `pr-str` has no `#bytes` form (B6). `bytes`,
`byte`, the host byte methods and every `{:vs/lang true}` caller keep the byte view (B6). The surrogate join covers
`str` (2-8 parts), `apply str` and every concatenation through `$scat` / `$scatn` / `$pstr_all`; `clojure.string/join`,
a StringBuilder and `format` copy verbatim, so a pair split by them reads as two lone halves. Shape for B2: a binary's
byte reads (`nth`, `binary-ubyte`, `count`) read in place at an offset — nothing in B1's API copies a field out, and
there is deliberately no slice yet: B2's views are `(offset, length)` over one value.

**The harvest at this pin re-wrote 16 late-body records.** `python3 vs/toolchain/session-start.py harvest
src/vs/core.vs=src/vs/core.vs` (shipped builder `a1e26109`) wrote each core record that carried `order 1000000` /
`1000001` (`num-float?` and six more `num-*?` predicates, `num-parse-double`, `prog-h-throwable`, `prog-h-load-ns`,
`prog-h-var-field-miss!`, `rt-scan16`, `-host-method-call-3`..`6`) with the installed module and a recompiled one side by
side (`fn` + `fn.1`, the same bytes for twelve) and its `order` line dropped; twelve then marked `a1e26109` diverged from
`3535c2e5`, and `records.py check` read 431 records STALE. Reproduced twice. None of their sources changed, so the 16
records and the `built/` stamps naming them were restored from HEAD (the restore leaves `char-count`, whose source B1
changed, as the harvest wrote it), and the check read stale 0. Not root-caused here.

**Round 2 (the coordinator, 2026-11-24 ~12:50 AM ET): the symbol value class, and native_reduce's wall.**

The census of the 0x01 lead, measured at `2f30959e44` before any change (`grep` over `src/vs` and `toolchain`):

| site                                                                                                                                     | count                   |
| ---------------------------------------------------------------------------------------------------------------------------------------- | ----------------------- |
| `reader-symbol?` — the compiler's symbol test                                                                                            | 1,495 sites in 21 files |
| its NATIVE arm (jit_wasm.vs:8521: typekey-string @+0, byte0 @+24 == 0x01), inlined into every compiled caller                            | 1 emitter arm           |
| `rt-sym?` (core.vs and the vs.* libraries)                                                                                               | 78 sites in 20 files    |
| `$is_sym_marker` (program_runtime.vs: =, compare, hash, keys, printers, `str`)                                                           | 38 sites                |
| `(char 1)` / `"\u0001"` / `(.charCodeAt s 0) 1` spellings of the marker                                                                  | 19 + 5 + 4 sites        |
| the reader's symbol and string-literal tokens (reader.vs), the merkle arm `[1][0x01 text]`, intern.vs's fixed ids, boot.vs's interpreter | the producers           |

What it says about the build: the compiler's own forms carry symbols as 0x01-led strings, and a string literal is a plain
string in the same tree — so `"\u0001va-x"` is the symbol `va-x` inside the compiler, before any runtime row sees it.
A symbol class of its own must therefore change the compiler's form model, and the emitter's inlined `reader-symbol?`
arm sits in every compiled caller (1,495 sites): records minted by the shipped emitter keep the old arm. A pair built
from them answers false for every new-class symbol the new reader makes. So the change is a two-generation landing —
the new emitter and reader minted by the shipped pair (gen 1), then the universe and the eve family re-minted by gen 1
(gen 2: [price:mint-universe] 469 s per mint plus the eve closure), then the link — not a probe build. It is not
started in this round: one probe build, two at most, cannot carry it, and a half-moved form model is a broken compiler.

**This round's build list** (rule 22, frozen before the build): no source change. One link, the attribution of
`native_reduce_test`'s `run: form 155 quot`: the tree before B1 (`e42a833864`, the B0 doc commit; B1's records absent)
linked over the same kernel leg (`cc4bbbed80e69ea2`, runtime `cba89232d69736b6`), then `native_reduce_test` and its
`realisation-counts` deftest alone on that image. The `vs.analyzer-scope/char-code-at-0` line leaves
`.unresolved-callees` in the same commit (the shipped pair, which still carries that site, reads 1 UNRESOLVED against
it until a landing replaces the pair).

**The attribution** (12:51 AM ET): the tree before B1 (`e42a833864`, an archive) linked over the same kernel leg —
`byform VALID: 17,945,581 B sha f18430d01ab2c8d5`, 313 s, ARM-CHECK CLEAN — walls `native_reduce_test` identically:
`WALLED(run: form 155 quot)`. Not B1. The producer, read statically: the arm check lists `ARM-UNSERVED quot/2 x6:
vs.analyzer/f6-apar-merge-once, vs.core/prog-h-xv-resume, vs.core/child-sha` on that image, against `x4` (no
`prog-h-xv-resume`) on the shipped builder. TATWD lane D3 (`ae9d6e990c`) wrote `(quot (- (rt-hof-len r) 1) 5)` into
core.vs's `prog-h-xv-resume`, the pull's resume of a view run (`(sequence (map g) (range 100))`); its record
(`cadba6a27f`) sends `quot` by name, which no arm of the builder serves, so the call reaches the template's `TRIP!quot`.
core.vs spells its integer quotient `prog--quot--2` (lines 6579, 6697, 6727): the fix is that spelling at both core.vs
sites (`prog-h-xv-resume`, `child-sha`). `f6-apar-merge-once`'s `(quot j 2)` (analyzer.vs) is unserved on the shipped
builder too; it is left for the analyzer's next mint.

**The fix's build list** (rule 22): core.vs `prog-h-xv-resume` and `child-sha` (`quot` → `prog--quot--2`); a file mint
of core.vs (`VS_DECOMMISSIONED_FLOW=1 mint-records --into-existing --serial`: the harvest is the session-start agent's
to fix), `records.py check` stale 0, linkstream, one `byform-link` over the kernel leg `cc4bbbed`; then
`native_reduce_test`, `b1_text_utf16`, `b1_binary`, `b1_text_u0001`, `declared_rest_call_test`. The arity fix
(`dfs_va`, `claude/zealous-lamport-t99phl` at `6e84e0a8d6`) is merged first and rides this build.

The file mint (215 s, builder `a1e26109`) changed 2,842 paths of a copy of the tree — the whole of `vs.core` re-minted,
the unchanged definitions' outputs and provenance lines among them. Only what the edit changed was taken (procedure.md
§1 step 5): the records of `prog-h-xv-resume` (its `quot` is now `prog--quot--2`'s inlined body, leaves `rt-num`,
`prog-h-div0`, `rt-trunc-div`, …) and `child-sha`, and the one `built/` stamp naming them; `records.py check` stale 0.

**Round 2's results** (1:04-1:07 AM ET), image **byform VALID: 17,962,606 B sha 1a829b5d447e95bb** (link 309 s, over the
kernel leg `cc4bbbed` / `cba89232`, restored after; ARM-CHECK CLEAN, `quot/2` unserved now only at
`f6-apar-merge-once`; UNRESOLVED-CALLEES 1,084 sites CLEAN without the `char-code-at-0` line): `native_reduce_test`
104/104 (was WALLED), `b1_text_utf16` 64/64, `b1_binary` 32/32 (the round trip's sha256 equal to printf's again),
`declared_rest_call_test` 12/12 (the arity fix), `numerics_strings` 62/62, `string_seq` 48/48, `pkt_a1_values`
169/169; `b1_text_u0001` 8/31 — the symbol class, above, not built. `records.py stamps` added the one stamp B1's
order-line restore had dropped (`prog--slurp-bytes--1` → `prog-h-throwable@4de0e1a22b52`, the restored record's
digest): genuine, committed.

**Round 3: the symbol class — the design and the frozen change list** (the coordinator, 2026-11-24 ~1:15 AM ET: build
it as procedure.md §1's two-generation landing). Read at `7755c7e66b`.

_Why the class marks TEXT, not symbols._ Symbols reach a builder through paths no runtime row sees: the bake's leaf
images and THE LINK's `leg!sintern` (which "never reads the mark") materialize the compiler's own symbol literals, and the
kernel's `string_intern` / `string_create` build every interned one. A symbol mark would leave those unmarked, and the
new inlined `reader-symbol?` would then refuse the compiler's own symbols — a broken generation 2. The rare value is
the other one: text whose first byte is 0x01. So a symbol stays exactly today's leaf (`\x01[ns\0]name`, STRING_LEAF CID,
index word 0), and TEXT that begins with 0x01 carries the mark `TXT1` in its index word @+20 (`0x54585405`: ≡ 1 mod 4
and > 1, a value none of THE INDEX WORD's states takes; outside every seal and CID, so content images are unchanged).
Generation 1 stays compatible by construction: its inlined test (typekey + byte0) still answers true for every symbol.

_The change list_ (rule 22; frozen before generation 1):

1. program_runtime.vs (appended defns after `dfs_va` and the arity agent's; in-place edits where named):
   1. `txt1_mark` / `txt1p`: set / read the mark; `$is_sym_marker` adds `(not (txt1p x))` — its 38 callers (`=`'s
      class, `compare`'s class 4, `hash`'s `wide_sym`, `str` / the printers' `$sym_named`, `$textp`, `rt-sym?`) follow.
   2. Text builders mark a 0x01-led result: `$leaf_of_buf`, `$leaf_seal` (every builder that ends in it: `$scat`,
      `$scatn`, `$pconcat_tab`, `$pconcat_txt`, `$bcat`, `$slurp0_in`, `rt-strleaf-done`), and the bare `string_create`
      sites in `$str_csub` / `$u16_slice`, `$ssub` (`rt-ssub`, `rt-ssub-r`), `$slc` (`.substring`), `rt-bin-str`.
   3. Symbol builders that go through those builders clear it: `$sym2` (`sym1`, `reader-symbol`, `vs.reader-host/sym`),
      `$mksym2` (`symbol`, `gensym`, the eve codec's symbols), `rt-sym-copy`.
   4. `leg!intern`: a 0x03-escaped string literal whose text begins with 0x01 is a fresh marked leaf, never interned
      (the intern table holds that text's symbol); `lit_mark` escapes a string literal led by 0x01 (as 0x02-0x04 are).
   5. `$eq_raw`'s string arm: a symbol and a text of the same bytes are unequal (`txt1p` differs).
   6. Map keys: `$k7tokey` escapes a marked text with 0x03 (`[1][0x03][text]`, `$str_key`'s own escape); `$k7_fromkey`
      reads it back as marked text and an unescaped 0x01 key as a symbol.
2. jit_wasm.vs: the inlined `reader-symbol?` arm (`w5-emit-call-pred`, :8521) adds `i32.load offset=20 != TXT1`;
   `-w1-lit-mark` escapes a kind-4 literal led by 0x01. (`runtime.vs`'s `runtime_sym_name` / `_ns` read a symbol's
   bytes only; unchanged.)
3. merkle.vs: a marked text images as `[1][0x03 text]`, never as the symbol's `[1][0x01 text]`.
4. analyzer.vs: `f6-apar-merge-once`'s `(quot j 2)` → `prog--quot--2`.
5. Unchanged, by the census: reader.vs (its symbols are `reader-symbol`, row `sym2`), core.vs (`rt-sym?` callers),
   macros.vs (`vs.reader-host/sym`), intern.vs (comments), boot.vs (its 0x01 stores are wasm bytecode, not leaves),
   backend.vs, toolchain/records.vs and vs-build.vs (their `"\u0001…"` are text, now read as text).

_The chain:_ program_runtime K1 re-encode · the generation-1 mint of jit_wasm.vs, merkle.vs, analyzer.vs (and the
records they invalidate) by the shipped pair · probe link 1 (kernel leg `cc4bbbed`) · the universe and the eve
closure minted by generation 1 into a scratch copy (eve-mint under `library`) · link 2 · the named tests on generation
2 · one core.vs file mint by generation 2 against generation 1's (the fixed-point line).

**Round 3: the build (2026-11-24, from 1:16 AM ET).** Merged `claude/zealous-lamport-t99phl` at `ef55c727bd`.

_The list, corrected where the build's reading of the sites refuted it_ (rule 22: these corrections were made before the
re-encode that carries them, and the one census started before the last of them was stopped and restarted):

- **Item 1.2 — "`$leaf_of_buf` and every builder that ends in `$leaf_seal` mark a 0x01-led result" is wrong for the
  module's own symbols.** `$mklit` (a literal of up to 16 bytes, through `$leaf_of_buf`) builds 40 0x01-led values (call sites) that
  are symbols or registry keys — `(var x)`'s head (`$vq`), `#uuid` / tagged-literal heads (`$vat`), and every
  `"\x01va:"` / `"\x01mf:"` / `"\x01ru:"` key — and `$scat` / `$scatn` / `$pconcat_tab` concatenate them with names
  (`$va_leaf`, `$mf_key`, `$mksym2`, …). Marking every 0x01-led result made `(var x)` a list headed by text. So: `$mklit`
  and `$bw_lit4` clear the mark (a module literal is never text); `$leaf_of_buf` marks as listed (every raw byte source:
  a char's text, a file, a binary, a decode, a slice); **the concatenations follow THE LEAD RULE** — text when the first
  non-empty piece is TXT1 (`$scat`, `$scatn`, `$pconcat_tab`, `$pconcat_txt`, and `$st`, the `u.f2 str` row, which the list
  did not name); **the slices follow THE SLICE RULE** — from byte 0, text when the source is; from a later byte, text when
  0x01-led (`$ssub`, `$slice_str` under `$slc`); `$bcat` and rt-strleaf-done mark any 0x01-led result (a byte join is
  never a symbol). `$leaf_seal` itself is unchanged: each caller marks before it seals (the mark and a classification
  share the word, and a mark written over a 'cpix' table would leak the table).
- **`rt-strput` (not in the list):** `vs.toolchain.bytes/join-bytes` — the coordinator's repro — builds its leaf with
  `rt-strleaf` + `rt-strput` and never calls rt-strleaf-done, so nothing marked it. A piece put at byte 0 now leads the
  leaf (THE LEAD RULE, applied after the bytes are written).
- **`$wa_leaf` (not in the list)** builds the wide arm's private `\x01wa…` leaf through `$leaf_of_stg`: cleared, as `$sym2`.
- **Item 2 — "the inlined `reader-symbol?` arm" is one of three.** jit_wasm.vs inlines the same isSym byte test in
  `w5-emit-kwsym-pred` (`quote-keyword-or-symbol?`, ir.vs) and `w5-emit-stringlit-pred` (`string-literal?`,
  analyzer_scope.vs); all three now add `i32.load offset=20 != TXT1`. `-w1-lit-mark`'s new 0x01 arm joins with
  `vs.core/rt-scat`, not `str`: `str` would render a 0x01-led leaf the string table hands back unmarked as the symbol it
  reads as, its 0x01 dropped.
- **Item 3 — merkle.vs needs no code change.** `decode-key` already reads `[1][0x03 …]` as an escaped string
  (UNDECODED, the fall-back) and `plain-string?` already refuses a 0x01 lead; the key comment names the escape (outside
  every form: no record moves).
- **Item 1.6:** a TXT1 text of 1,950 bytes or more keys content-addressed (`$pg_tkr`), the same key as the symbol of its
  bytes — a named gap, with the collection keys' interning (`$kcanon_elt` interns a string element by its bytes, so a
  TXT1 text inside a vector key keys as its symbol) and eve's images (the word is outside every image, so a TXT1 text
  stored in an atom reads back as the symbol of its bytes: B4's codec).

**Round 3 STOPPED (operator's pivot, 2026-11-24 1:57 AM ET): the symbol class stays an open, named defect with the
frozen change list above and its corrections.** The exact step reached:

1. The kernel leg rebuilt (`KERNEL_KEYSTREAM=1 scripts/kernel-rebuild`, fresh dir, window 160; 1:17:51-1:21:15 AM ET,
   204 s): `kernel.wasm` **`cc4bbbed80e69ea2`** 402,859 B, census `ks_lowered` and `hm_cur_init` present — byte-equal to
   round 1's leg. `runtime.wasm` was not rebuilt: round 1's runtime leg over this kernel is `cba89232d69736b6`, the shipped
   file's own bytes. The shipped `kernel.wasm` `ad3b0e7f423d5238` / `runtime.wasm` `cba89232d69736b6` were never swapped
   out (no link ran).
2. The sources of the corrected list are written: program_runtime.vs (the TXT1 defns appended after `dfs_va`; the
   in-place edits above), jit_wasm.vs (three arms, `-w1-lit-mark`), analyzer.vs (`f6-apar-merge-once`'s `quot`), merkle.vs
   (the comment). They are banked in the commit that adds this paragraph and **reverted in the next commit**, so the
   branch's records read clean for the next unit: re-apply that commit to resume.
3. The program_runtime K1 re-encode was started twice and stopped both times in its census (the first to add
   `rt-strput`'s lead rule before any record was written — rule 22; the second by the pivot, at ~430 of 3,065 defns). No
   record was written: `records/` is unchanged; `kernel-encode-parity` never ran.
4. Not reached: the generation-1 mint of jit_wasm.vs / analyzer.vs, probe link 1, the universe + eve mint, link 2, the
   tests, the fixed-point line. No generation image exists.

Resume at the chain's first step: the K1 re-encode of program_runtime (census · dsl-emit · wat2wasm · parity ·
kernel-records), then the rest as listed. One expectation to re-derive there: the coordinator's repro line
(`8 1 0 122 255 true`) does not match the units this tree's `$utf8_width` gives `y1` (`[1 118 97 200 0 122 81 255]`,
the u0001 test's own row), which answer `.charCodeAt` 3 / 4 / 7 as 200 / 0 / 255.

### 7.1 Round 4 — the binary scalar on disk: ONE encoding (2026-11-24, from 1:57 AM ET)

The operator, 2026-11-24, verbatim: "I actually wanted to store eve data structures as 'flat values' on disk. They're
designed to be an efficient wire format." · "the scalar binary blob that gets written in to the disk atom persistent
blob store should be the same as we store in flat data and on disk. Those binary on disk types should not be
different." · "Pivot the binary agent towards moving their work on to flat values on disk."

#### 7.1.1 The census, re-derived

Provenance: eve at `claude/zealous-lamport-t99phl` `1161aa3615a2` (read in place); VS at this branch (`338f1d341a`);
OpenJDK 21.0.13, Clojure CLI 1.12.0.1530; a fresh disk domain per run. The JVM rows are one run of a read-only probe
over eve's tree (a `byte[]` of `01 00 ff c3 28 80`, sha256 `f5cc11d9a2a2346e…`), 2:01-2:03 AM ET.

| #  | where                                                                                               | encoding of a run of bytes                                                                                                                                                          | re-derived         |
| -- | --------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------ |
| E1 | eve slab / atom, JS + squint codecs                                                                 | `[EE DB][1B][subtype u8][len u32][raw]` — `FAST_TAG_TYPED_ARRAY`, subtype 1 for a `Uint8Array` (`serialize.cljc:72-74`; `codec.cljs:231`, squint `:245`)                            | read (no Node run) |
| E2 | eve slab / atom, the JVM codec (and bb, CLR, basilisp, jank, glojure — `adapters/codec/byte-array`) | **none**: a `byte[]` falls to `:else`, a reference — `value->eve-bytes` answered `eedb15 <realm> <handle>` (tag `0x15`), which a disk domain refuses                                | MEASURED           |
| E3 | eve disk atom on the JVM, `swap! a assoc :b bytes`                                                  | the value is frozen into the atom's flat form: `(:b @a)` came back an `eve.flat.chunk.FlatColVec` `[1 0 -1 -61 40 -128]` — a typed i8 column, not bytes, not `=` to the `byte[]`    | MEASURED           |
| E4 | eve flat chunk (FORMAT-V1 §3)                                                                       | `[28][len varint][bytes]` — `chunk/pack` of `{:b bytes}` wrote `… 28 06 0100ffc32880 …`; `unpack` gave back a `byte[]`, `Arrays/equals` true (`chunk.cljc:197-212`, `:241`, `:251`) | MEASURED           |
| E5 | eve flat chunk, a typed array other than bytes                                                      | a COL node, kind = Eve's subtype code (FORMAT-V1 §5); a `0x1B` scalar is sized by the reader (`chunk.cljc:240`) but refused by `open-checked` (`check.cljc:355`)                    | read               |
| E6 | eve `EveArray`                                                                                      | its own slab blocks: `0x1C` pointer, `0x1D` block `[1D][subtype][pad][count u32][elements]`                                                                                         | read               |
| V1 | VS's B1 binary value                                                                                | a block: the `byte` type-CID @0, the count @16, 0 @20, the bytes @24 (`program_runtime.vs` `$bin_new`)                                                                              | B1 round 2         |
| V2 | VS, the binary's hash image                                                                         | `[EE DB][62][len u8][bytes]` / `[EE DB][63][len u32][bytes]` — private tags (`$wide_bin`), a fourth scalar form                                                                     | read               |
| V3 | VS, eve's host bytes on VS (`byte-array`, what the vendored portable `eve.flat-io` uses as a chunk) | a Java-array emulation, `rt-arr` kind 1 (`core.vs` `prog--byte-array--1`) — not B1's binary, not a string leaf                                                                      | read               |
| V4 | VS, eve's flat-io VS root                                                                           | a 4-line stub that says "a chunk is a VS string leaf" (`adapters/flat-io/vs/src/eve/flat_io.vs`); on no classpath — VS runs the portable root (V3)                                  | read               |
| V5 | VS, the disk-domain participant `vs.eve-disk`                                                       | `eve-bytes` has no binary arm (it writes what eve's JVM writer writes: E2's gap)                                                                                                    | read               |
| V6 | VS byte-view strings (`bytes`, `vs.net.bytes`, `vs.toolchain.bytes`)                                | string leaves holding bytes — B6's                                                                                                                                                  | B1                 |

So today a run of bytes has six shapes across the two trees (E1, E2's reference, E3's i8 column, E4, V1/V2, V3), and
the only hop that keeps the bytes as bytes end to end is E4.

#### 7.1.2 The one encoding

**A binary scalar is `[28][len varint][bytes]` — FORMAT-V1 §3's bytes scalar — and with Eve's two magic bytes in front,
`[EE DB 28][len varint][bytes]`, everywhere a scalar has the magic: a slab block, an atom's value (inline or the `0x19`
out-of-line block `[01][EE DB 28 …]`), a map key, the digest's input.** FORMAT-V1 §3's rule is the model: a scalar's
flat bytes, its key bytes and its digest bytes are one string, and slab ↔ chunk is a copy. The bytes themselves are
never transformed at any hop: the payload a binary value holds is the run after the varint, and moving it between a
slab block, a chunk, a file and a VS binary value is one `memcpy` of that run plus the 1-6 header bytes.

Why `0x28`, not `0x1B` subtype 1:

1. It is the one already in the ruled storage format. FORMAT-V1 §3 adds it as "the scalar Eve lacks"; the flat writer
   and reader carry it on every host (E4), and `open-checked` already refuses `0x1B` in a chunk (E5). Choosing `0x1B`
   would re-open the ruled format; choosing `0x28` changes only the slab side, which today has no JVM encoding at all
   (E2) and a JS one (E1) that no disk domain shares with the JVM.
2. A binary is not a typed array. `0x1B` is a numeric vector with an element type; its flat form is a typed COL
   (FORMAT-V1 §5, kind = the same subtype codes), aligned to its element size, which a scalar's payload cannot be. A
   run of bytes has no element type and no alignment to keep.
3. The varint length is the flat format's own (1 byte up to 127, against `0x1B`'s fixed 5), and it is the length every
   flat reader already parses.

Typed arrays against FORMAT-V1's columns: a `0x1B` scalar stays the slab's form of a typed array (subtypes 2-11, and
subtype 1 read as before); in a chunk a typed array is a COL node of the same subtype code and `0x1B` is not written.
A `Uint8Array` on JS is the host's bytes (`chunk.cljc` `host-bytes?`), so it becomes `0x28` in the slab too; `0x1B`
subtype 1 is still READ, as bytes, so slab data written before this change reads back the same. The JVM disk atom's
freeze of a `byte[]` into an i8 column (E3) is the same defect as E2 from the other side: a `byte[]` freezes as the
`0x28` scalar, as `chunk/pack` already writes it.

VS: B1's binary value (V1) keeps its block; its payload @24 is exactly the run, so it enters and leaves every eve form
by one copy. Its hash and key image (V2) becomes `[EE DB 28][len varint][bytes]` — the private `62`/`63` tags go. On VS,
eve's host bytes (V3) become B1's binary: the flat-io VS root's chunk is a binary value, and the codec's and the flat
writer's `host-bytes?` arm on VS is `binary?`.

#### 7.1.3 The change list (rule 22: frozen before any build)

eve (`claude/zealous-lamport-t99phl`, `/home/user/eve`):

1. `serialize.cljc`: `FAST_TAG_BYTES 0x28` — `[EE DB 28][len varint][bytes]`, with the tag table's comment.
2. `adapters/codec/byte-array` (JVM, bb, CLR, basilisp, jank, glojure, and VS through the vendored copy): encode a host
   byte array (`host-bytes?` moved out of `chunk.cljc` into the codec's reach, VS's arm `binary?`) as `0x28`; decode
   `0x28` to a fresh host byte array (VS: a binary). The `:else` reference arm no longer sees one.
3. `adapters/codec/js` and `squint`: a `Uint8Array` writes `0x28` (was `0x1B` subtype 1); `0x28` decodes to a
   `Uint8Array`; `0x1B` subtype 1 still decodes, as before.
4. `chunk.cljc` `scalar-body`: the host-bytes arm becomes the codec's bytes less the magic (the same bytes it writes
   today — one writer, not two); the disk atom's freeze path (E3) packs a `byte[]` as that scalar, never as a COL.
5. Fixtures (FORMAT-V1 §11): `eve-bytes.edn` rows `{:note "bytes" :value #eve/bytes "0100ffc32880" :bytes
   "eedb28060100ffc32880"}`, an empty run (`"eedb2800"`) and one past 127 bytes (a two-byte varint);
   `flat-bytes.edn` a row `{:b #eve/bytes …}` whose chunk carries `28 06 …`; the `#eve/bytes` reader in each host's
   fixture test.
6. Tests named by the change: `eve.eve-bytes-fixture-test`, `eve.flat.chunk-test` (flat-bytes), the flat-io
   conformance test, and a new JVM round-trip test: a `byte[]` → disk atom `swap!` → deref → `chunk/pack` → file →
   read → `unpack`, the scalar's bytes sha256-equal at every hop and `Arrays/equals` at every hop.
7. `adapters/flat-io/vs`: the VS root, its chunk a B1 binary (reads through `binary-ubyte`, the writer a binary built
   in place) — FLAT-IO.md's contract, the conformance test over it.

VS (this branch):

8. `program_runtime.vs` `$wide_bin`: the image `[EE DB 28][len varint][bytes]` (K1 re-encode).
9. `src/vs/eve_disk.vs` `eve-bytes` / `eve-value`: a binary arm, `0x28` both ways.
10. `vendor/eve`: re-vendored from eve's commit carrying 1-7 (`scripts/check-vendor-eve --from`), the eve family
    re-minted (`toolchain/eve-mint`, the landing's step) — a landing, after eve's commit exists.
11. Tests: `b1_binary` 32/32 (unchanged rows); a VS round trip — `(binary …)` → `vs.eve-disk` atom `update!` → `value` →
    frozen to a chunk → `spit`-ed with `slurp-bytes` back — the scalar's bytes `cmp`-equal at every hop, `=` at every
    hop; and the same domain read by the JVM (the cross-host hop).

#### 7.1.5 Eve items 1-6 landed on eve (2026-11-24 ~7:15 AM ET, the coordinator, in /home/user/eve)

eve `claude/zealous-lamport-t99phl` `af8fd4e` (pushed): `FAST_TAG_BYTES 0x28`; the byte-array codec writes a host
byte array as `[EE DB 28][len varint][bytes]` in `value->eve-bytes` and `value+sio->eve-bytes` and reads it back as a
fresh byte array; the js and squint codecs write a `Uint8Array` as `0x28` and read it in both decoders (`0x1B` still
reads); three `#eve/bytes` rows in `eve-bytes.edn` (`:clj :bb :cljs`); `eve.bytes-scalar-test` (JVM). Item 4 needed no
code: `scalar-body`'s bytes arm already writes the codec's bytes less the magic, and the test pins the two equal. Item
7 (the VS flat-io root) moves to the VS side with items 8-11.

MEASURED: `clojure -M:jvm-test` over `eve.bytes-scalar-test`, `eve.eve-bytes-fixture-test`, `eve.flat.chunk-test`: 15
tests, 402 assertions, 0 failures — a persistent disk atom's `swap! assoc :b <byte[]>` now derefs to the bytes (before:
a `FlatColVec` i8 column), and the domain's own files hold `eedb28060100ffc32880` verbatim; `bb test:bb
eve.eve-bytes-fixture-test`: 75 rows, 0 failures. Then (same morning, after `npm install --ignore-scripts`): the js codec's rows on nbb (`bb test:nbb`) and on shadow-cljs Node: 56 rows, 129 assertions, 0 failures each. Squint not measured: `bb test:squint` stops compiling `eve.alpha` ("Protocol not found: ICounted") on eve's main `db0334c` without this change too (re-derived in a clean worktree), so its runner never starts. Eve's branch was then rebased onto main `db0334c`: the bytes commit is `8e46085` (was `af8fd4e`); the `:lpy-wasi` row dropped `adapters/journal-file/vshost`, as main removed the journal-file adapters (`d72cb21`); the JVM run re-measured on the rebase: 15 tests, 402 assertions, 0 failures.

#### 7.1.4 State at the end of this round

**Blocked at the first eve edit: this session cannot run git in `/home/user/eve`.** The session is isolated in its VS
worktree; `git -C /home/user/eve …` and `cd /home/user/eve && git …` are refused by the harness ("a worktree-isolated
agent's git operations must target its own worktree"), so items 1-7 cannot be committed on eve's branch from here, and
items 8-11 wait on them (10 needs eve's commit; 8, 9 and 11 are written against 1's bytes). Not done here: any edit,
build or test. What exists: the census above (E2, E3, E4 measured), the decision, this list.

#### 7.1.6 Round 5 — VS items 7-11 (2026-11-24, from 2:11 AM ET)

Merged `claude/zealous-lamport-t99phl` at `47750edbac`, then at `0a7e2f314b` (the session calling convention: its
program_runtime.vs and boot.vs defns are in this round's inputs). Eve's bytes-scalar commit is `8e46085` (rebased from
`af8fd4e` onto eve main `db0334c`, content unchanged). A correction to §7.1.5's heading: eve's commit is dated 07:10 UTC,
2:10 AM ET, not 7:15 AM ET.

**The change list** (rule 22: the one build input, program_runtime.vs, frozen at 2:18 AM ET before its census; the rest
compile per test and move no record):

1. Item 8, `program_runtime.vs` `$wide_bin` (edited in place; no new defn): the binary's hash image is
   `[EE DB 28][len varint][bytes]` — the private tags 98 / 99 are gone. K1 re-encode of program_runtime (census k1 ·
   dsl-emit · wat2wasm · kernel-encode-parity · kernel-records), `records.py check` stale 0.
2. Item 9, `src/vs/eve_disk.vs` (a default module compiled with each program; no record): `enc-scalar`'s binary arm
   (`enc-bin`: tag 40, the varint, the bytes by `mmap/bytes!`), `dec-value`'s tag 40 (`dec-bin`: a fresh binary of the
   run), `eve-coll?` refuses a binary.
3. Item 11, tests: `test/vs/eve_disk_test.vs` `binary-is-eves-bytes-scalar` (the codec bytes, a two-byte varint, read
   back, and the HAMT key hash — each value eve's JVM's, measured); `test-hosts/eve-mmap/progs/binary_disk.vs` (under
   vs-eve-host: binary → atom → value → the chunk's bytes node → spit → slurp-bytes, and the JVM's write read back) with
   its JVM half `binary_disk_jvm.clj` (run from an eve checkout); `b1_binary_test` unchanged.
4. Item 10, the re-vendor (`python3 scripts/vendor.py sync` with `deps.edn` at eve `8e46085`): committed after the probe
   link, so the link's records and their sources agree; the eve family's re-mint is the landing's.
5. Item 7, `specs/eve-patches/flat_io.vs`: eve's VS flat-io root, its chunk a B1 binary — for eve to commit.

**The build:** the kernel leg rebuilt (`KERNEL_KEYSTREAM=1 scripts/kernel-rebuild`, fresh dir, window 160), swapped in for
the link only; `records.py linkstream`; one `toolchain/byform-link` at the default `:direct` policy; the shipped
`kernel.wasm` restored after. The named tests run with `VALUESCRIPT_PATH` at the probe image.

**Round 5's results** (MEASURED 2026-11-24, 2:18-3:58 AM ET; box load 6-17 from other sessions' jobs):

| step                                                          | result                                                                                                                                                                                                                                                                                                                                                                       |
| ------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| item 8, K1 re-encode at `0a7e2f314b`                          | census 3,062/3,062 written (stopped once by the harness's 30-minute background limit at 2,715 chunks and resumed for the 348 left, 521 s) · `kernel-encode-parity` 3,062/3,062 equal · kernel-records: `wide_bin` and `module-form` moved · `records.py check` stale 0 — `bd50487b6d`                                                                                        |
| the kernel leg                                                | `kernel.wasm` **`cc4bbbed80e69ea2`** 402,859 B (218 s), byte-equal to rounds 1 and 3; swapped in for the two links only, the shipped `ad3b0e7f423d5238` restored after each                                                                                                                                                                                                  |
| the probe link (`:direct`)                                    | **byform VALID: 17,963,271 B sha `ff28d5568771bf97`**, 310 s, ARM-CHECK CLEAN                                                                                                                                                                                                                                                                                                |
| the macro image (`:redef`, `BYFORM_LINK_PURPOSE=macro-image`) | **byform VALID: 18,430,882 B sha `174885f7fb8789ac`**, 314 s — a second link: every compile reaching the eve family needs THE SESSION's image, and `vs-wasm-leg`'s own macro-image link over the shipped kernel fails (`bake: kernel.hm_cur_init not a kernel export`, re-derived twice)                                                                                     |
| `b1_binary_test`                                              | **32/32** (hash rows included: the image is now `[EE DB 28][varint][bytes]`)                                                                                                                                                                                                                                                                                                 |
| `eve_disk_test` (with `binary-is-eves-bytes-scalar`)          | **WALLED** at the file's own 180 s compile bound, twice. Re-derived: `vs: eve's records make no stream (rc 1)` — `RECORDS-BUNDLE: 4762 link-flavored fn modules … re-mint their sources with toolchain/eve-mint (loader flavor: invoke.d0-d3)`, so the compile builds the whole eve closure (128 sources, 4,715 definitions) from source in THE SESSION. Not run, not passed |
| `binary_disk.vs` under vs-eve-host, and the JVM hop           | **not reached**: its `vs compile` (900 s bound) ended rc 124 at the same step. So the round trip, `cmp`, the JVM read of a VS-written domain and the reverse are not measured. The JVM half is: eve's `chunk/pack {:b 01 00 ff c3 28 80}` (104 bytes, the node at 86) and the byte[] key hash 67316247, pinned in the tests                                                  |
| item 7, `specs/eve-patches/flat_io.vs`                        | 112/112 ported conformance rows on `ff28d556` (the file's header names them and what was not run)                                                                                                                                                                                                                                                                            |
| the lane at `2302057827` merged                               | the records conflict (`module-form`) taken from the lane, never hand-merged; no defn re-encoded (every defn's bytes match a record); the merged port's parity **3,068/3,068 equal**; `records.py check` **stale 0 over 15,311** — `5094ddadf8`                                                                                                                               |
| item 10, the re-vendor from eve `8e46085`                     | `vendor.py sync`: 150 files taken, 0 local edits, 0 conflicts — 42 modified, 9 added, 1 deleted (`133dc5382e`). Then **stale 514** (below)                                                                                                                                                                                                                                   |
| `bb lint`                                                     | rc 0 (errors 0, warnings 0)                                                                                                                                                                                                                                                                                                                                                  |

**The defect named here, not fixed: `(apply binary xs)` walls past 3 pieces.** On `ff28d556`, `(count (apply binary
(range n)))` answers for n 0-3 and throws `Wrong number of args (n) passed to a fn` from 4 on (16 and 200 measured);
the direct `(binary 1 2 3 4 5)` answers 5. The first-class value of `binary` carries arities 0-3 and no variadic arm.
B1's, not this round's: its fix is the core fn-value table (the vars port's roster) re-encoded and a relink, a build this
round did not carry. The tests build a multi-byte binary from a byte-array piece (`(binary (byte-array …))`), which
`binary` already reads; no test here tests `apply`.

**The eve family the re-vendor makes stale** (`records.py check`, 514 records, every one eve-family, by source): `flat/chunk.cljc`
169 · `deftype_proto/alloc.cljc` 64 · `atom.cljc` 61 · `flat_io.cljc` (portable) 36 · `deftype_proto/vocab.cljc` 25 ·
`map.cljc` 20 · `tally.cljc` 18 · `vec.cljc` 16 · `array.cljc` 13 · `obj/impl.cljc` 12 · `journal_file.cljc`
(unsupported, deleted upstream: 12, "its source … is gone") · `codec.cljc` (byte-array) 11 · `flat/sister.cljc` 11 ·
`guard.clj` 9 · `deftype_proto/data.cljc` 8 · `list.cljc` 7 · `set.cljc` 7 · `deftype_proto/serialize.cljc` 4 ·
`deftype_proto/emission.cljc`, `deftype_proto/macros.cljc`, `deftype_proto/proto_map.cljc` 2 each · `xxh3.cljc`,
`deftype/macros.cljc`, `deftype/slab_runtime.cljc`, `deftype_proto.cljc`, `deftype_proto/sio.cljc` 1 each. The closure
moves with it (`toolchain/eve-closure.txt`, the landing's): `adapters/journal-file/unsupported` leaves (gone from
hosts.edn's `:vs` row); `eve.fast-proto` (required by `deftype_proto/data.cljc` and the byte-array codec), `eve.jlog`
(by `atom.cljc`), `eve.fsync` (by `deftype_proto/alloc.cljc`) and `eve.crc32` (by those two) enter. The vendored tree
also takes eve's `src/eve/flat/pack_plain.js` (`check-js`: admitted). The re-vendor is the branch's last code commit
and separable: reverted, the branch reads stale 0.

**What the landing carries for items 9 and 11 to be measured:** the eve family re-minted loader-flavored at `8e46085`
(with the closure above and item 7's root on eve's side, plus `host-bytes?` / the byte-array codec's `:vs` arm
`binary?`), the pair landed over the rebuilt kernel (`hm_cur_init`); then `eve_disk_test`, `binary_disk.vs` under
vs-eve-host and `binary_disk_jvm.clj read` / `write` run as written.

### 7.2 Round A — eve.bin, `(apply binary xs)`, the re-vendor, the symbol class's generation 1 (2026-11-24, from 10:00 AM ET)

Branch `binary-finish` off `claude/zealous-lamport-t99phl` at `7de190a6ca`; eve at `claude/zealous-lamport-t99phl`
`4804aab` (its vendored files byte-equal to `8e46085`'s, compared file by file).

#### 7.2.1 (b) redirected: eve speaks binary natively — `eve.bin`

The per-host recognition patch (a `:vs` arm in `host-bytes?`) is dropped (§1, the operator's two messages). Eve gets a
binary value of its own, in its shared code, written once over the byte seams each host already plugs in; the design is
eve's `doc/flat/BIN.md` (beside FORMAT-V1 §3, which now points at it). In short:

- `src/eve/bin.cljc`, one `eve/host-deftype` `Bin [c sio blk off n pin]`: a VIEW of a `0x28` run where it lies — a
  flat-io chunk (`c`: the JVM's byte[], JavaScript's Uint8Array, VS's B1 binary), or a block of an eve domain (`sio`,
  `blk`; a heap slab or an mmap'd disk domain). `count`; `nth` signed; `ubyte` unsigned; `seq` signed; `=` by content
  and never to text or a host array; hash = the HAMT key hash of `[EE DB 28][len varint][run]`; `compare` unsigned
  lexicographic; `slice` a view; `of-bytes` / `->bytes` the only host-array edges; `own` the escape copy.
- Decoding never copies the run: the byte-array codec's `0x28` arm (was `enc/copy-of-range` into a byte[]) answers a
  view of its own buffer; `chunk/unpack`'s `scalar-at` a view of the chunk; `eve.map`'s HAMT get (both descents) a
  block view (`bin-at`: the tag and varint read in place, no `node-bytes` of the value). The JS and squint codecs view
  their decode buffer and copy once from a SharedArrayBuffer slab (no pin there).
- Lifetime (§2, Goose's root rule §5.2): `eve.view`'s `wrap` hands a block view the read's cell (`pinned`); on a
  read-end-C host (no GC hook — VS's `gc/none`) it is copied once (`own`).
- Layering: the codec and the flat reader load below eve.deftype's macros, so they reach `eve.bin` through
  `serialize`'s binary slot (`register-bin!`); `eve.map` and `eve.view` require `eve.bin`. A `0x28` decode with no
  `eve.bin` loaded throws `:eve/no-bin`.
- VS: `hosts.edn`'s `:vs` row takes `adapters/flat-io/vs/src` (item 7's root: a chunk is a B1 binary) before portable,
  so an eve binary on VS views a VS binary. A VS byte-array handed to `fio/chunk` is copied once into a binary (B6).

**MEASURED on the JVM** (OpenJDK 21.0.13, Clojure CLI 1.12.0.1530, eve `4804aab` + this patch in a scratch copy,
`clojure -M:jvm-test`): `eve.bytes-scalar-test` (rewritten for the binary: its semantics; codec, chunk, file and
disk-atom hops; **the disk atom's `(:b @a)` is a block view — `slab-view?` true — equal to the bytes written, and
`own` copies it once**), with `eve.eve-bytes-fixture-test` (75 rows), `eve.flat.chunk-test`, `build-test`,
`contract-test`, `column-test`, `flat-smoke-test`, `char-key-test` and `keyring-test`: **59 tests, 10,461 assertions, 0
failures** (1:40 PM ET). Two reds on the way, fixed at their producer: `chunk-test`'s round trip compared a host byte[]
with what it now reads back (its `value=` takes the binary of the same bytes), and `build-test`'s
`direct-build-fallback` mapped over a binary (`Bin` is `Seqable`: its signed bytes, as a `byte[]`'s seq). A wider run
of 19 namespaces in one JVM ends in the same OutOfMemoryError cascade on eve `4804aab` unpatched (86 errors there, the
same tests; `place-exact-on-loss-and-throw` red on both); `image-read-speed`'s 1.2x bound is red on the unpatched tree
too under this box's load (map ratio 1.28 / 1.33 / 1.37 unpatched; 1.30 / 1.67 / 0.78 patched — timing, not the
patch). **nbb** (the JS codec's arm, eve.bin on SCI): `eve.eve-bytes-fixture-test` 56 rows, 129 assertions, 0
failures — after one fix: `enc/copy-of-range` is the JVM encoding's alone, so `eve.bin` copies through
`make-bytes` + `arraycopy`, which every encoding adapter has (12 of 12).

#### 7.2.2 (c) `(apply binary xs)`: re-derived, and its producer

Re-derived on the `:redef` dev image of the tree's records (`/home/user/valuescript/.claude/worktrees/agent-a8623dacc8fed50e5/.work/c4/img/link/byform.wasm`, `vs run`):
`(let [f binary] (f 1 2 3 4))`, `(f … 8 args)` and `(apply binary (range 16))` throw "Wrong number of args (n) passed to a
fn"; `(binary 1 2 3 4 5)` answers 5. The same class: `distinct?` at 4 and 5 args and `(apply distinct? [1 2 3 4 5])`
throw; `str`, `max`, `vector`, `hash-set`, `concat`, `juxt`, `interleave`, `hash-map`, `max-key` (6) answer. The
producer is not the vars port's table: a four-plus-arg call through a value is rewritten to `apply`
(program_runtime.vs `$sv_callv`), and `apply` past three args reaches core.vs `prog-h-hof-applyall`, which serves
`concat` / `str` / `vector` by name and hands every other core fn value to `rt-calln` — whose `$calln` gates a core fn
value out of the packed call (`clo_core`) to the arity error. The symtab rows of `binary` and `juxt` are alike (an
`arity` row `0+` / `1+`, members `--&` with one param), so the link was never the gap. The fix: core.vs
`prog-h-hof-applyrest`, the spread row `prog--<name>--&` over every arg for `binary`, `distinct?` and `format` (format
measured at 2-3 args only), with a `declare` of the two spread rows defined later in the file (the first harvest
refused: `Unable to resolve symbol: prog--binary--&`, 1 E row).

#### 7.2.3 The change list (rule 22: frozen at 12:14 PM ET, before the census)

1. `src/vs/kernel/wasm/program_runtime.vs`: generation 1 of the symbol class, round 3's corrected list re-applied
   (`4a3e068959`, the revert of `338f1d341a`). K1 re-encode: census · dsl-emit · wat2wasm · parity · kernel-records.
2. `src/vs/jit_wasm.vs` (the three inlined isSym arms, `-w1-lit-mark`), `src/vs/analyzer.vs` (`f6-apar-merge-once`'s
   `quot`), `src/vs/merkle.vs` (a comment): harvested through THE SESSION (generation 1's emitter, minted by the
   shipped builder's lineage), every caller built against an edited form recompiled with it.
3. `src/vs/core.vs`: (c), `prog-h-hof-applyrest`; harvested.
4. `records.py check` stale 0; `records.py linkstream`; ONE `byform-link` at the `:redef` policy over the kernel leg
   `/home/user/w/kleg` (`cc4bbbed80e69ea2` / `cba89232d69736b6`, swapped in for the link only, the shipped files and
   their shas restored after): the probe image serves THE SESSION (the eve mint) and the tests.
5. After the link, never before it (the link reads the records the sources make): (e) the re-vendor from eve `8e46085`
   (the revert of `4217e66cbd`) with eve's patch overlaid (`eve.bin`, serialize, the byte-array codec, chunk, map,
   view, `hosts.edn`, the VS flat-io root), and `toolchain/eve-closure.txt` (journal-file/unsupported out; fast-proto,
   jlog, fsync, crc32 and `eve.bin` in; the VS flat-io root in portable's place).
6. The eve family minted loader-flavored (`toolchain/eve-mint`, `library`, the family replaced) by the probe image into
   a SCRATCH copy of `records/` — not a landing.
7. Tests on the probe image, with the scratch records: (a) `test-hosts/eve-mmap/progs/binary_disk.vs` under
   vs-eve-host and `binary_disk_jvm.clj` both ways (VS writes, the JVM reads; the JVM writes, VS reads), `cmp` and `=`
   at every hop; `eve_disk_test`; `b1_binary`; `b1_text_utf16` 64/64; the (c) rows; `b1_text_u0001` (generation 1:
   not expected at 31/31 until round B's generation 2).

#### 7.2.4 Round A's results (MEASURED 2026-11-24, 12:14 PM - ET as noted; box load 12-25 from other sessions' jobs)

| step                                                          | result                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| ------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| program_runtime K1 census                                     | 3,076/3,076 written, **304 s** with `KERNEL_CENSUS_CHUNK=40` (forty defns a process). The default one-a-process run was stopped at 208 of 3,076 after 13 min (~20 a minute under load 20: ~2.5 h), its strategy changed, not its bound (rule 7)                                                                                                                                                                                                                            |
| parity · kernel-records                                       | `kernel-encode-parity` **3,076/3,076 equal** (759 s, dsl-emit under load) · kernel-records: 33 records moved (25 changed defns with the context record, 8 new TXT1 defns); `records.py check` stale 6 = exactly the six edited forms                                                                                                                                                                                                                                       |
| harvest (shipped builder `a1e26109`)                          | core.vs + jit_wasm.vs 765 s, analyzer.vs 446 s: **stale 0 over 15,320**. Three refusals on the way: a path the harvest reads from its cwd; core.vs's first `applyrest` named two spread rows defined later (`Unable to resolve symbol`, 1 E row: a `declare`); core + analyzer + jit_wasm in one session died at analyzer's load (`rc=74`, no message), each file alone passed. `char-count`'s record restored from HEAD (the harvest's `order 1000000` defect, round 1's) |
| the probe link (`:redef`, kernel leg `cc4bbbed` / `cba89232`) | **byform VALID: 18,433,873 B sha `677a1aac16333e5b`**, 814 s, ARM-CHECK CLEAN (unserved 9); the shipped `kernel.wasm` `ad3b0e7f423d5238` and `runtime.wasm` `cba89232d69736b6` restored and re-read after                                                                                                                                                                                                                                                                  |
| `b1_binary_test`                                              | **32 passed, 0 failed**                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| `b1_text_utf16_test`                                          | **64 passed, 0 failed**                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| `b1_text_u0001_test`                                          | **31 passed, 0 failed — on generation 1** (8/31 before). The rows it holds go through program_runtime's rows (TXT1) and code this image's emitter compiled; round B's generation 2 is for the universe, whose records keep the old inlined isSym arm                                                                                                                                                                                                                       |
| (c)                                                           | `(let [f binary] (f 1 2 3 4 5))` 5, eight args 8, `(apply distinct? [1 2 3 4 5])` true, `distinct?` at 5 args true; `str`, `max-key`, `format` (2-3), `juxt` unchanged                                                                                                                                                                                                                                                                                                     |
| `numerics_strings_test`, `string_seq_test`                    | not judged: walled at `vs test`'s 120 s / 60 s bounds with the eve mint running beside them (load 20)                                                                                                                                                                                                                                                                                                                                                                      |

**Generation 1 does not compile eve's family in THE SESSION** (MEASURED 2:38-2:58 PM ET, `toolchain/eve-mint` over the
132-file closure on image `677a1aac16333e5b`, `session lazy macros library`): 4 E rows by request 1,164 of 3,709, where
the same posture on a pre-generation-1 image (`/home/user/w/probe3.sh`'s lib75, 2026-11-23) answered 0 —

| request | file · form                                                             | E row                                                                                   |
| ------- | ----------------------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| 987     | `adapters/core/vs/.../host.vs` · `(defcore)`                            | `name: not a string, symbol or keyword: ()`                                             |
| 1,062   | `src/eve/fast_proto.cljc` · `(java.util.concurrent.ConcurrentHashMap.)` | `No matching ctor found for class java.util.concurrent.ConcurrentHashMap taking 0 args` |
| 1,158   | `src/eve/deftype_proto/data.cljc` · `(extend-default IEveSio …)`        | `Wrong number of args (4) passed to a fn`                                               |
| 1,164   | `src/eve/deftype_proto/data.cljc` · `(defn type-key-of …)`              | `Unreadable form (line 1, col 3)`                                                       |

None of the four files spells a 0x01 lead. **CORRECTION (3:30 PM ET, the second build below): request 1,062 is not
generation 1's** — it reproduces on the image without generation 1 (`14f69bc8e6aff6bc`, as request 1,066 once the
closure carries `ConcurrentHashMap.vs`), while `vs run` of `(java.util.concurrent.ConcurrentHashMap.)` on that same
image answers. It is the re-vendor's: `eve.fast-proto` (new in eve 8e46085) constructs a ConcurrentHashMap in its
`:clj` arm, and inside THE SESSION (`library`, the class's multi-arity `:ctor` fn loaded as a record) the 0-arg
construction finds no ctor. The other three (987, 1,158, 1,164) did not appear on that image by request 1,066; they
are generation 1's — code the generation-1 emitter compiled meeting records whose inlined isSym arm reads byte 0 only —
and round B's to clear. The eve mint on generation 1 was stopped at the fourth E row (a mint requires 0). An earlier start of the same mint gave every
record `load no-row` (1,445 X rows): the image's `.symtab` sidecar had not been copied beside it, so `vr-row-alloc`
had no export to resolve — fixed by copying the sidecar, not a product defect.

**Round A's second build (rule 22, its list written at 2:58 PM ET before it started):** the tree WITHOUT generation 1,
for (a) — an archive of `fac46ad81e` with `program_runtime.vs`, `jit_wasm.vs`, `analyzer.vs`, `merkle.vs` and their
record directories taken from `7de190a6ca` (`records.py check` stale 0 over 15,312: (c)'s core records stand, built
by the shipped builder), linkstream, one `:redef` `byform-link` over the same kernel leg in the archive's own kernel
directory; then the re-vendor + eve.bin + the closure into that tree, `eve-mint` by that image into its records,
and item 7's tests there.

### 7.3 Handoff: round B and B2 (the VIEW) — exact next steps (written 2026-11-24 at the coordinator's wind-down)

Not started by this lane. Branch `binary-finish`; the scratch receipts it names are in its `.work/bn/` (`roundA.sh`,
`roundA-a.sh`, `status.md`) and `/home/user/w/{bnB,bnS,bnimg}`.

**Round B — generation 2 of the symbol class (TXT1), to b1_text_u0001 31/31 with eve compiling.**

1. Re-derive §7.2.4's four eve-mint E rows on generation 1's image (`677a1aac16333e5b`, the `:redef` link of
   `fac46ad81e`'s records over the kernel leg `/home/user/w/kleg`): one THE SESSION request each (host.vs's
   `(defcore)`, fast_proto.cljc's `(java.util.concurrent.ConcurrentHashMap.)`, data.cljc's `(extend-default …)` and
   `(defn type-key-of …)`) after loading the closure up to them. Name each producer: a 0x01-led value built by
   generation-1 code (TXT1-marked) meeting a test the shipped emitter inlined (`reader-symbol?`, `quote-keyword-or-symbol?`,
   `string-literal?`: byte 0 only), or a registry key spelled as text. Fix at the producer, in program_runtime.vs or the
   emitter, before any mint.
2. Generation 2 = the universe re-minted by generation 1 (procedure.md §1 step 5, `mint-records` under
   `VS_DECOMMISSIONED_FLOW=1` with the reason named; [price:mint-universe] per mint), so every record's inlined isSym
   arm reads the TXT1 word; `records.py check` stale 0.
3. One `:redef` probe link over the kernel leg; `eve-mint` of the 132-file closure (E 0 required) into a scratch copy
   of `records/`; then `b1_text_u0001` (31/31 already on generation 1, §7.2.4), `b1_text_utf16` 64/64, `b1_binary`
   32/32, `numerics_strings`, `string_seq`, `eve_disk_test`, item 7's (a) on that image; the fixed-point line (one core.vs
   file mint by generation 2 against generation 1's records).
4. Round 3's named gaps stand: a TXT1 text of 1,950 bytes or more keys as its symbol (`$pg_tkr`), a TXT1 text inside a
   collection key keys as its symbol (`$kcanon_elt`), eve's images drop the word (B4's codec).

**B2 — the VIEW construction (§5.2), its first unit and its first measurement.**

1. Measure first (rule 18): `records.vs check` on the same tree, this box, the same load window, against records.py's
   last measurement — the done bar is within 2x (§5.1: 72.9 s against 9.5 s, wasmtime; records.py is deleted and
   never re-run, so its figures are history: 11.6-11.8 s warm on 2026-12-01, when records.vs check was 82.7 s; 38.5 s
   after the 2026-12-01 speed work). And vanilla 1BRC's bytes allocated per row
   and fold ms on today's row fold (the baseline the view path is graded against).
2. The first view is `eve.bin` (§7.2.1): a binary is already a view (chunk or block, offset, length) with a pin. The next
   unit is the generated one: `eve/deftype` emits a view type — the schema, a source (`fio` chunk or slab block) and an
   offset, field reads in place, no owned memory, no store path (it offers only reads and a write into a flat builder)
   — and eve.view's `wrap` answers it where it answers a sister today. Its proof: a deftype record read out of a disk
   atom on the JVM is a view (as `eve.bytes-scalar-test`'s `slab-view?` row), and copying it out allocates once.
3. Then the pipeline: a transducer over views whose sink is `fio/buf` (Goose's destination-passing, §5.2 item 2) —
   flat-to-flat with no persistent allocation — measured on 1BRC (bytes per row) before records.vs adopts it.
4. On VS: the B1 binary has no view arm yet (a binary decoded from a VS byte-array or a slab block is copied once into a
   binary, §7.2.1). A view arm (`[CID][count @16][VIEW mark @20][addr @24]`, read through one `bin_data`) is a
   program_runtime change that touches THE TALLY (a view must hold its parent): read `docs/memory-model.md` first.

**Round A's close (4:05 PM ET, the coordinator's wind-down): (a) is not measured on this pin.** The second build: the
tree without generation 1 (`fac46ad81e`'s archive with the four sources and their records from `7de190a6ca`, stale 0
over 15,312), `:redef` link over the kernel leg — **byform VALID: 18,433,587 B sha `14f69bc8e6aff6bc`**, then THE
TWO-TIMES STOP at 1,048 s (2x `link-redef`'s 524 s, box load ~20) killed it after the VALID line and before its arm
check, so its arm check is unread. `eve-mint` of the 133-file closure (with `ConcurrentHashMap.vs`) on that image:
3,713 requests, every one answered, **2 E rows**, so the mint writes no records (a mint requires 0):

| request | file · form                        | E row                                                                                                                                                 |
| ------- | ---------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1,066   | `src/eve/fast_proto.cljc` · form 1 | `No matching ctor found for class java.util.concurrent.ConcurrentHashMap taking 0 args` (THE SESSION only; `vs run` on the same image constructs one) |
| 3,638   | `src/eve/atom.cljc` · form 129     | `java.lang.System/getProperty` thrown by name: no class or row serves it in THE SESSION                                                               |

Both are the re-vendor's (eve 8e46085 code meeting VS), not eve.bin's and not generation 1's; they are the next
unit's first step, before `binary_disk.vs` / `binary_disk_jvm.clj` (`.work/bn/roundA-a.sh`: compile, vswrite,
jvmread, jvmwrite, vsread, cmp) and `eve_disk_test` can run: (1) why a record-loaded `register-class!` `:ctor`
multi-arity fn answers no 0-arg arity in THE SESSION (re-derive with one request after loading
`java/util/concurrent/ConcurrentHashMap.vs`); (2) `System/getProperty` for `atom.cljc` (a `java.lang.System` prelude
row, or the closure's file that registers it). The JVM half of (a) is ready (`binary_disk_jvm.clj chunk` ran on eve
with eve.bin: codec `eedb28060100ffc32880`, key hash 67316247; its chunk's bytes 32-63 differ from the pin in
`binary_disk.vs`, which compares that pin with itself, so no row there reads the difference).

### 7.4 Round B, step 1 — generation 1's quoted-symbol literal (QSYM) (2026-11-24, from 6:35 PM ET)

**The defect (MEASURED on generation 1, `677a1aac16333e5b` and `2edf4adcfddbcac2`).** A quoted symbol in loaded code reads
back as the wrong leaf: `(defmacro m [] (list 'quote 'zz))` → `Unable to resolve symbol: rn:2`; `(str 'abc)` →
`"r/ls"`; `(string? 'zz)` false; `(symbol "zz")` is right. defcore's `names` `'[…]` is exactly that, hence the eve-mint's
E rows from request 1,009 on (`name: not a string, symbol or keyword: ()`, then `extend-default`'s arity rows).

**The producer.** `irquotefromenc` (and `qnode`'s leaf arm, a symbol inside quoted data) emit a quoted symbol as
`irlitstr`: a kind-4 LIT_STRING of the symbol's 0x01-led marker leaf. The intern table is content-addressed, so at
`$lit_mark` / `-w1-lit-mark` a symbol and a 0x01-led string are one leaf of one kind. Round 3's 0x01 arm (§7.2.3 item

1. escapes it `0x03 0x01 name`; `leg!intern` strips the 0x03, sees the 0x01 and answers `leaf_of_buf` — a fresh TXT1
   text, never the interned symbol.

**The change list (rule 22: frozen at 7:20 PM ET, before the re-encode; a generation-1 item):**

1. `src/vs/kernel/wasm/program_runtime.vs`: `$irlitq` (the module's last defn, so no defn's index moves) — a quoted
   string leaf that is 0x01-led and not TXT1 is a symbol: kind 4 with `valueHi` 1 (QSYM); `irquotefromenc` and `qnode`
   use it; `$w1istr` never marks a QSYM. K1 re-encode: census · dsl-emit · wat2wasm · parity · kernel-records.
2. `src/vs/jit_wasm.vs` `-w1istr`: never marks a QSYM; harvested.
3. `valueHi` is hashed by `$cid_rawf`, so an IR content id with a quoted symbol moves: generation 2's re-mint (§7.3
   round B item 2) carries it.
4. Not 7de190a6ca's revert: generation 1 stays; the fix is at the producer.

**The second producer (MEASURED 2026-11-24 7:37-8:10 PM ET, eve-mint on the QSYM image `97b02757a52ddc12`).** Requests
1-1,012 clean (defcore's request now passes), then from 1,013 (`eve.host/lock-slot`) `Wrong number of args (4)` and the
names defcore writes unresolved: every variadic `defmacro` answers an arity error; `(def f (fn ([& a] …)))` RUN-TRIPs under
`vs run` on that image (the shipped pair runs it). Its compiled module holds the literal `"\x03\x01vaprobe-c/mm5"`: the rest
arm's private leaf `0x01"va"+name` (`$va_leaf`) is a 0x01-led kind-4 literal too, escaped by round 3's arm, read back as a
fresh TXT1 text — not the name the arm is published under. QSYM was one producer of a class: the escape must ask whether
the literal IS a text, and only the producer can tell (the intern table is content-addressed).

5. (frozen 8:12 PM ET, before the re-encode) `program_runtime.vs` `$irlitstr`: `valueHi` 2 (QTXT) when its leaf is a TXT1
   text; `$w1istr` and `jit_wasm.vs` `-w1istr` escape a 0x01-led kind-4 literal only when `valueHi` is 2 — a symbol
   (QSYM) or a private 0x01 leaf is a name and is never escaped. K1 re-encode, harvest, relink, eve-mint.
6. (OPEN, recorded 2026-11-25 12:03 AM ET; a generation-1 item, not yet re-derived to its producer) generation 1
   (`bc30d78d4951ab74`, the `:redef` link of `7c3dc25ec4`'s records) compiling `toolchain/bake.vs` IN-PROCESS (its
   core is not usable: no manifest names it) writes an invalid module — `the linked module does not validate:
   function[5089] invoke/d0: type mismatch: expected i32 but nothing on stack` (wasm-validate: `type mismatch in return`
   at 0x1b3cfe, 0x1b3d30; bake.wasm sha `fccf3fc36b340569`, on every records tree and with `VS_EVE_STREAM=0`). The
   shipped pair compiles the same file valid both ways (over its core `db0b14243a8fb0cc`, `VS_LINK_CORE=0` in-process
   `932fe3af250490f1`). Repro: `VALUESCRIPT_PATH=<g1t>/byform.wasm bin/vs compile toolchain/bake.vs`. The function at
   5089 holds a 13,341-byte body under the `invoke/d0` entry's name (the entries are runtime_abi.vs
   `invoke-bodies`), so a body or the code section's count is out of step in that emit; the gen-2 link (which bakes with
   the shipped pair) is unaffected.
7. (OPEN, MEASURED 2026-11-25 ~3:00 AM ET; generation 1 and 2) THE FIXED-POINT LINE: `mint-records … --builder
   <generation 2 7f6b907654ed379a> core` into a scratch root (2,783 definitions, 461 s, stale 0) against the tree's
   generation-1 records (`f9b27e9283`): every module byte-identical (8,303 files identical, 2,783 `record` files differ
   only in their `minter` line), but 342 of 2,707 `pos` sidecars differ — both generations write a source-position row
   the shipped pair's mint does not (`vs.core/-c2-get2`: shipped `b0+9 …`, `b0+21 …`; generation 1 adds
   `b0+5 2 -10 16 -10 42`, generation 2 `b0+5 2 -17 8 -17 17`). A negative relative line is no position: a node built by
   generation-1 code carries a position the reader never gave it. The eve closure's mint is a fixed point on generation 2
   (6,696 records equal but the minter line).
   RE-DERIVED (2026-11-25 ~3:50 AM ET, read from the source and the two rows; no fix run yet): the stray row is the
   PREVIOUS form's position. `-c2-get2` is core.vs line 3991, a one-line defn; the preceding defn is `-c2-conj-vals`
   (lines 3971-3983). Generation 1's `-10 16 -10 42` is absolute line 3980 cols 16-42, `(conj-slab-arm coll vals2)`.
   Generation 2's `-17 8 -17 17` is line 3973 cols 8-17, `(= tb 22)`. Both are inside `-c2-conj-vals`. Others of the
   342 are the same class mid-body (`prog-h-coll-merge-with` `b0+507`: the tree's `2 8 49 8 57`, generation 2's
   `2 -15 30 -15 41`). The producer is program_runtime.vs THE SOURCE-LOCATION TABLE. The table is keyed by a block's
   offset. `lt_put_st` keeps the FIRST record put for a key ("already present -> nothing to do"), and
   `srcposset_st` / `rtlocmacro` / `rt-pos-link` return early when the key already has one. THE SESSION empties the
   table (boot.vs `ses_unit`, `vs-clear-ir-source-positions`) only once no root is pending. Under THE DEFERRED EMIT a
   whole core.vs unit stays pending, so the table outlives the blocks it names. A freed analyzed or IR node's block,
   reused by a later form's node, keeps the earlier form's record: the new node's own record is refused, or a node with
   none reads the stale one. Which blocks get reused depends on the allocator, so generation 1, generation 2 and the
   shipped pair each write different rows. The fix belongs in program_runtime.vs: a fresh node's put replaces a key's
   record, and a node with no record clears it (`lt_set`). Then the kernel re-encode (K1), the `:redef` relink and the
   core mint on generation 1 and generation 2 for the fixed-point compare.
   FIXED IN PART (5a432d44a6: $srcposset_st, $rtloclink, $lt_set_st, $srcpositions_st; 416053db67: $rtposlink; K1 parity
   3077/3077 each time). MEASURED 2026-11-25 04:0x-04:3x AM ET, the core mint into scratch roots. Each image is a
   `:redef` link of the tree over kernel leg cc4bbbed (VALID, UNRESOLVED CLEAN, ARM-CHECK CLEAN). In every row the mint
   has E 0 and stale 0, and its modules and records (the minter line aside) are byte-identical to generation 2's.
   The count is of core `pos` sidecars with a negative-line row, out of 2,707:

   | minter                                            | pos files with a negative-line row |
   | ------------------------------------------------- | ---------------------------------- |
   | the shipped mint (611885cb75, 3535c2e5)           | 407                                |
   | the tree (generation 1, bc30d78d)                 | 834                                |
   | generation 2 (7f6b907654ed379a)                   | 830                                |
   | + 5a432d44a6 (05434b9935a5a5f1)                   | 323                                |
   | + 416053db67 (1a0f55276ea2ded7, bn-work/fp3-root) | 300                                |
   | + 1666efc0a3 (cacccc4bf111ea8b, bn-work/fp5-root) | 0                                  |

   core.vs is byte-identical between 611885cb75 and the tree, so the class is not generation 1's: the shipped mint has
   it too, in other sidecars. Its `-c2-get2` happens to be clean, but 407 of its files are not. fp3's `pos` sidecars
   differ from the tree's (generation 1) in 935 files and from the shipped mint's in 1,737 (one file missing there). The
   fixed point holds on modules and records. 300 files remained after 416053db67, `-c2-get2`'s
   `b0+5 2 -17 8 -17 17` among them: nodes no put ever places (an analyzed node built with no loc, a node a later pass
   makes) read a freed block's key, which no fresh-put rule reaches.
   FIXED (1666efc0a3, program_runtime.vs only; no boot.vs change was needed): THE ENTRY LIVES AS LONG AS ITS BLOCK. A
   placed key carries its record as its tally SIDE ROW too (tally.vs ML-13: dropped by the block's free, never read by
   the block reused at its address), and `$lt_get_st` counts an entry only while that row still names it. A key on no
   allocator page is never freed, so its entry stands alone. `__vs-srcPositions`' list keeps the record placed, not the
   node. MEASURED 2026-11-25 05:4x-05:5x AM ET: K1 re-encode, `:redef` link cacccc4bf111ea8b (VALID, UNRESOLVED CLEAN,
   ARM-CHECK CLEAN), core mint E 0, stale 0. 0 of 2,706 `pos` files have a negative-line row, and modules and records
   (minter aside) are identical to fp3's. `prog--bit-and--1` loses its only, stale, row and so its sidecar. All 98 `clo-…`
   closure sections go too. A user probe (bn-work/i7/clo.vs) has no closure rows on either image, and shipped and fp3
   give the same closure different rows over byte-identical modules. So those rows were reused-address luck: closure
   bodies are never placed (OPEN as item 8 below, not this item). source_loc_test 13/0 (shipped, g1t, this image; 12/1
   on 1a0f55276ea2). srcloc_leak_test is 2/1 on every builder, shipped included (pre-existing). Re-counted by the same
   rule, bn-work/ship-core/records gives 777 rather than the 407 row above; the 407 is not reproduced. The `pos` sidecar
   is debug-only (records.py: no record digest, stamp or seal reads it), so no stamp moves either way.
8. **OPEN — a lifted closure's body is never placed in the source-location table.** MEASURED 2026-11-25 (bn-work/i7):
   on every image, user code (`(fn [x] (+ x n))` with a capture, bn-work/i7/clo.vs) gets no `clo-…` pos section, and
   core's 98 `clo-…` sections on fp3 (99 shipped) carried a freed block's record at a reused address: shipped and fp3
   give the same closure different rows over byte-identical modules, and the lifetime-tied table (1666efc0a3) drops
   all of them. The producer is the closure lift: the nodes the closure's module is emitted from are made by no
   `vs-ir-node` / `rt-pos-link` put. Not re-derived further; `pos` is debug-only.
   RE-DERIVED to its producer (2026-11-25 10:58 AM ET, read from the source at `1ea5e5b77d`): boot.vs `$clo_scan`
   lifts each nested fn through program_runtime.vs `$clolift` and emits the result with `$e4_emit`, which does flush
   the module's marks (`$srcflush`). But `$clolift` builds the lifted body with `$cl_cp`, which copies every IR node
   into a fresh block (`ppblk` + `memory-copy`) to renumber its slots, and the emitter's marks (`$rtposenter`) read
   each node's own record (`$lt_get`): the copies have none, so the `clo-…` module gets no `vs.pos`. The leaf shapes
   (IRQuote, IRLiteral, IRSymRef, IRVarRef, IRNs) are returned as they are and keep theirs.
   THE FIX (source only, UNPROVEN until the K1 re-encode it rides — the one program_runtime re-encode the integration
   merge already needs): `$cl_pos [b x]`, the module's last defn (no function index moves), places the copy `b` at the
   record of the node it copies (`$lt_put`, as the inliner's `$srcinl` does for its copy); `$cl_cp`'s six node-copy
   returns (IRLocal, IRFn, IRCatch, IRNew / IRDef, IRInterop, the general shape) go through it. Its proof: a user
   closure (`(fn [x] (+ x n))` with a capture) gets a `clo-` `vs.pos` section whose rows are the fn's own lines, and
   core's `clo-` sections read the same rows on two builders over byte-identical modules.
   FIXED, MEASURED (2026-11-25 1:15-1:25 PM ET): K1 re-encode `fca331ac1b` (3,089/3,089 parity equal), the `:redef` dev
   image `d5616167f0773779` of the tree's records (VALID, UNRESOLVED-CALLEES and ARM-CHECK CLEAN), then `mint-records
   --builder <it> core` into a scratch root (459 s, rc 0): its core `pos` sidecars carry **341 `clo-` sections in 242
   files (2,589 rows, 0 with a negative line, 0 negative rows anywhere)** against the shipped builder's 109 in 95 (the
   reused-address rows); **all 3,163 core modules byte-identical to the tree's records** — the fix moves only the
   debug sidecar. Not run: the second builder of the bar above (the rows on another image over the same modules) and
   the user-closure probe; both read the same table this mint shows filled.

### 7.5 Takeover (2026-11-25): this lane's dev image, and the named override

The lane changed hands (the previous agent is out of quota); its local trees, images and `/workspace/bn-notes`
are gone, and the work is re-derived from this doc and the branch. Venue: the heavy legs run on the J box
(4 cores) per the operator's order; this seat's box keeps the editing, the session and git.

The branch's records differ from the shipped pair's manifest `sourceCommit` (`204d9ec934`) — mint3's eve-family
re-mint (`a7f54c3739` and after) moved them — so the `:redef` guard in `toolchain/byform-link` refuses a dev
image over them. The lane's one dev image (procedure.md §1 step 1) is therefore linked with
`VS_DECOMMISSIONED_FLOW=1`, the reason named here as the guard requires: this is not a per-change relink — the
image is linked once, over the branch's current records, and every change from here goes through THE SESSION
in it; Round B's universe mint (§7.3 step 2) runs under the same named override, as §7.3 itself prescribes.
Staging proof at the takeover pin (`59282ef4e5`): the kernel leg rebuilt fresh on J (KERNEL_KEYSTREAM=1,
46 windows, 1,807 bodies) assembles to `cc4bbbed80e69ea2` (402,859 B) — byte-identical to the kernel leg of
rounds 1/3/5 — with `ks_lowered` present; `records.py linkstream` over the branch records is clean.
