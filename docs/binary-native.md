# Binary-native VS: the operator's decisions and what they add up to (2026-11-24)

A decision record, not an implementation plan. Nothing here is built. `spike/binary-native` (another lane's scoping
spike: a `byte` leaf type-key on the string layout) is not read against this file yet.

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

## 2. What they add up to

Bytes are the base; text is a typed view over bytes; both are persistent.

- **Flat value.** A contiguous run of bytes in linear memory, `(pointer, length)`: the Component Model canonical
  ABI's `list<u8>` (binary) and `string` in `utf8` (text). This is the wire form and the form of every small value.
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

- **On disk inside an atom.** narcis keeps the tree itself in the mmap atom (an edit copies one path; undo survives a
  restart). A file written by `spit` is flat UTF-8. Whether an atom's on-disk rope needs anything beyond narcis's node
  layout is not decided.
- **The leaf width and the flat/rope threshold**: measured, not chosen here.

## 5. Implementation plan, in dependency order

Each phase ends at a done bar measured on a probe pair (kernel or corpus changes) or in THE SESSION (a form the fast
loop serves); Clojure 1.12.0 is the oracle for every semantic row, as for the Clojure-semantics reds.

| phase | what                                                                                                                                                                                                                                                                                          | done bar                                                                                                                                                                                    |
| ----- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| B0    | Read `spike/binary-native` (the other lane's scoping spike: a `byte` leaf type-key on the string layout, `rt-bin-*`, four proofs) against §2-§3; keep what fits, name what does not                                                                                                           | a written verdict per spike commit, in this file                                                                                                                                            |
| B1    | The flat value: binary (immutable, value-equal, never `=` text, signed byte reads) and text as UTF-8 bytes with an all-ASCII flag and a cached UTF-16 unit count; `count` / `subs` / `nth` / `.charAt` / `compare` in UTF-16 units, as Clojure; lone surrogates held; hash and `=` by content | `deftest` rows against Clojure 1.12.0 for every row above, non-BMP and lone-surrogate cases included; the non-UTF-8 byte round trip (`slurp-bytes` / `spit`) cmp-identical with `sha256sum` |
| B2    | Cursors over byte windows: a file or socket read in windows, fields as `(offset, length)` views, typed reads of i32 / i64 / f64 in place, a window dropped when the cursor leaves it, an escaping value copied once                                                                           | vanilla 1BRC through the cursor path: bytes allocated per row and fold ms against today's row fold; a file larger than memory streamed with flat resident memory                            |
| B3    | The persistent rope: wide byte leaves (width measured), per-node summaries (bytes, UTF-16 units, line breaks), structural sharing, a transient builder, auto-compaction to the flat value below a measured threshold; `eve.text`'s line view over it                                          | narcis's `text_test` rows pass over the rope; edit and lookup at a 1,000,000-line document against narcis's figures                                                                         |
| B4    | Atom and wire: the rope as an atom's value (persistent, structurally shared across swaps), flat on the wire, the disk form decided (§4)                                                                                                                                                       | a rope round-trips an mmap atom across a restart; wire bytes equal the flat value's                                                                                                         |
| B5    | SIMD: VS's link reads the `0xfd` prefix (`lk_inext`), the native lane's `ModC.java` translates it; byte scanning moves to it                                                                                                                                                                  | a module with SIMD links and runs under wasmtime and natively; 1BRC fold ms against B2's word-at-a-time                                                                                     |
| B6    | Retire the byte view: the 479 files carrying `{:vs/lang true}`'s byte addressing, the 921 `.charCodeAt` sites and the toolchain's 204 byte-access sites move to binary values and cursors; `#bytes "<hex>"` reader; `#eve/i64` with 64-bit arithmetic over 32-bit halves for JS hosts         | the census at 0 byte-view sites; records.vs and the build tools re-measured against records.py (today 6-50x)                                                                                |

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

The port names the floor as the runtime's per-operation cost, not records.vs: a persistent map assoc ~45 µs, a vector
conj ~9 µs, a lazy-seq step ~28 µs, a byte-string join piece ~7.5 µs, a byte in a loop ~0.5 µs; and `str` / `str/join`
cannot be used on byte data (they drop a leading 0x01 byte and re-encode bytes >= 0x80; B1). So:

- **B2** reads records, sources and module bytes through cursors and views (a record parsed as offsets into its file's
  bytes, never a vector of line strings and a map per leaf), and its done bar adds: `records.vs check` within 2x of
  records.py on the same tree.
- **B6** moves the build tools off the byte-string view onto binary values and cursors, and its done bar adds: every
  records.vs verb, session-start.vs's harvest and vs-build.vs's build within 2x of the Python on the same inputs, with
  their outputs still byte-identical. Where the floor is a runtime cost (assoc, conj, lazy step), the fix is the
  runtime's, named and measured.
