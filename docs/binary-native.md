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

## 3. Consequences to settle before a spec

1. **`eve.text` on VS counts code points today**; its docstring says so ("UTF-16 code units on the JVM … code points
   on basilisp, jolt and ValueScript"). "Default to Clojure" changes VS to UTF-16 units.
2. **A VS string cannot be `eve.text` as it stands.** `eve.text` counts a CRLF as one character and splits leaves by
   line; Clojure's `count` counts two. The string rope keeps every byte and chunks by size, with line breaks as a
   summary; `eve.text` becomes a view over it.
3. **Lone surrogates.** Clojure strings can hold them; UTF-8 cannot. Either leaves use generalized UTF-8 (WTF-8), or
   a leaf carries an encoding flag with a UTF-16 arm for that rare case.
4. **`compare`.** Clojure orders strings by UTF-16 units; UTF-8 byte order differs above U+FFFF. `compare` needs the
   known fix-up, or its answers differ from Clojure's.
5. **Equality and hash are the content's, never the tree's.** Two ropes of different shape, and a flat value, with
   the same bytes are `=` and hash the same (narcis notes equal content can have different shapes).
6. **SIMD has two refusals today**: VS's link (`lk_inext` reads no `0xfd` opcode) and the native lane's C emitter
   (BUILD-CUTOVER.md §1: "Refused, named: … SIMD"). Word-at-a-time scanning works without either.
7. **i64 in JS.** A JS number is exact to 2^53; a 64-bit view there yields BigInts. What a JS consumer of an i64
   projection receives is undecided.
8. **On disk inside an atom.** narcis keeps the tree itself in the mmap atom (an edit copies one path; undo survives a
   restart). A file written by `spit` is flat UTF-8. Whether an atom's on-disk rope needs anything beyond narcis's
   node layout is open.
