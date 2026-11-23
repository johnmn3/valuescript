# Binary-native for ValueScript — SPEC (spike)

Branch: `spike/binary-native` · Base: `6b3cda03e7d2bc451b248bdede1f92b09e81dd3b` (origin `main`,
ls-remote-verified 2026-11-23) · Status: Phase 1 (scope + spec). Phase 2 (implementation) and
Phase 3 (breakage census + sizing) follow on this branch; see STATUS.md and CENSUS.md.

## 0. The order

Move VS from *binary-as-string* to a *native binary type*: a distinct value class whose values are
byte sequences, so that text (strings) and binary data stop sharing one representation and one set
of index units.

Today (docs/abi.md §Bytes): "A binary value is an ordinary string, addressed by byte through the
host methods." The kernel states it in its own words (src/vs/kernel/wasm/program_runtime.vs, the
BYTES section): "a binary value is an ordinary string — byte-addressed, `count` bytes long, **no
new leaf kind** (a STRING_LEAF is length-prefixed raw bytes)."

The price, already named in docs/semantics.md ("Strings: three index units"): one value is read in
three index units — chars (code points), UTF-8 bytes, and the `{:vs/lang true}` byte view — an
index must pair with its own view, and the mixed form "slices wrong, silently" on non-ASCII text.
UP1 A1 (operator, 2026-10-04) already confined the char view to user namespaces; the byte view
survives in host methods and the language's own namespaces because binary work has nowhere else
to live. This spec gives it somewhere to live.

## 1. Census — where the string-as-binary contract is observable

Counts measured at the base pin in this clone (`grep -rn` over `src toolchain test veil`,
2026-11-23; files = distinct files, sites = matching lines):

| surface | measure | count |
|---|---|---|
| namespaces marked `{:vs/lang true}` (byte-view `count`/`subs`) | files | 479 |
| `.charCodeAt` (byte-at through the host view) | files / sites | 163 / 921 |
| `.-length` on strings (byte count) | sites | 486 |
| `.substring` / `.slice` (byte slices) | sites | 474 |
| `.indexOf` / `.lastIndexOf` (byte indexes) | sites | 341 |
| `(bytes …)` construction sites | sites | 236 |
| `(slurp …)` sites (all / in toolchain) | sites | 187 / (of 71 toolchain slurp+spit) |
| `(spit …)` sites | sites | 90 |
| `.getBytes` | sites | 22 |
| `(byte-array …)` (the existing typed byte array) | sites | 34 |
| `bytes?` (= byte-array kind, Clojure's meaning) | sites | 46 |
| `string?` call sites (its answer changes for binary inputs) | sites | 438 |
| `vs.net.bytes` (the byte-string utility namespace) | requiring files | 35 |

Named hot spots:

- **IO / round-trip identity.** abi.md §Bytes: "Invalid UTF-8, NUL and a `0x01` lead are bytes like
  any other, so a file read and written back is the same file." `slurp` answers a *deferred text*
  (core.vs, `prog--slurp--1`: a cell over the file's stamp, no read until forced) whose bytes are
  the file's bytes; `spit` writes a string verbatim (program_runtime.vs BYTES comment).
- **The bake reads wasm through strings.** toolchain/core-modules.vs:145:
  `(wasm/parse (slurp bpath))` — a wasm module parsed straight out of slurp's answer;
  toolchain counts/subs/charCodeAt over module bytes: 204 `charCodeAt` sites in toolchain alone.
- **The symbol carrier.** At the program layer a symbol is a string leaf whose first byte is
  0x01 (`\x01[ns\0]name`); a keyword a `:`-led string. `string?` (core.vs `prog--string?--1`) is
  `rt-str? ∧ ¬rt-sym? ∧ ¬rt-kw?` — at that layer symbols and keywords are distinguished from
  strings by *content*, not by type-key. `bytes`, `spit`, `.-length`, `.charCodeAt`,
  `.substring` and `=` "never interpret it" (abi.md §Bytes). (Layer note, Phase 2 reading:
  the Eve kernel's own blocks give keywords/symbols their own CIDs — KEYWORD_CID / SYMBOL_CID
  in string.vs, byte-identical layout, distinct 16-byte type-CID. The marker-string encoding
  is the compiler/JIT layer's rep for *program* symbols. D4 is stated against both layers.)
- **Equality / hash / content addressing.** `=` on strings compares bytes. The merkle layer
  (src/vs/merkle.vs:26) images a value as `[1][text]` a string, `[1][':' text]` a keyword,
  `[1][0x01 text]` a symbol — text-led values are discriminated by their first byte inside one
  arm. A binary value has no arm today; imaged as a string it would collide with the string of
  the same bytes.
- **The JS sister.** On the JS host a VS string leaf decodes through `TextDecoder`
  (src/vs/kernel_collections.vs `-knc-decode`) and crosses as a JS string, zero-conversion;
  `vs.net.bytes` (35 requiring files) is a library of byte operations *over strings*
  (`len` is `(.-length s)`, `byte-string?` classifies text by its lead byte).
- **The reader / printer.** String literals read as string leaves (interned leaf kind LIT_STRING);
  the printers "copy every byte they do not escape", so a string "reads back as itself" — including
  bytes that are not valid UTF-8 text.

## 2. The representation, as it actually is

Two different things are called "bytes" today, and the spec's central choice is between them:

1. **The flat-bytes leaf.** A string is an inline leaf value: `@+0` type-key i32, `@+16` byte
   length, `@+24` content bytes (src/vs/jit_wasm.vs, the `reader-symbol?` arm:
   "type-key i32@+0 == typekey-string (-1684234958), length i32@+16, byte0 u8@+24"). Type-keys
   live in src/vs/kernel_collections.vs: string `0x9b9c9d32`, keyword `'keyw'`, regex `'rgxp'`,
   bigint `'bign'` — and, the precedent that matters, **BIGDEC (`'bdec'`) and RATIO (`'rato'`)
   already ride the flat-bytes layout as their own type-keys**: "@+0 type-key · @+16 byte-length ·
   @+24 content". Leaves are immutable, content-compared, content-addressed, internable.
   Long strings are ropes (runtime.vs: "discriminant == typekey-string 0x9b9c9d32 only, a rope's
   0xbdbdbea9") — a second discriminant the string family already maintains.
2. **The typed byte array.** `(byte-array n)` builds a *mutable builder accumulator*
   (core.vs `prog--byte-array--1` → `prog-h-arr-1 1`; kind 1 of `rt-arr-kind`), the Java-array
   family: `aset` writes in place (with the eventually-linear machinery in `prog--aset--3`),
   equality is identity, `bytes?` tests exactly this kind. It is Clojure's `byte[]`, faithfully —
   and it is not a value type.

## 3. Decisions

### D1 — Binary is a new flat-bytes leaf type-key: `'byte'` (0x62797465)

A binary value is a leaf with the string layout — `@+0` type-key = `'byte'`, `@+16` byte length,
`@+24` content — and no other layout change. It is immutable, content-compared, content-addressed,
exactly like a string, and distinguishable from a string by the one word that already
discriminates every leaf class.

**FORK 1 — reuse the typed byte-array kind 1 as the binary type. Rejected.** Kind 1 is a mutable
accumulator with identity equality: making `bytes` answer one would silently change `=` on its
result (today content), make it unusable as a map key / set member by content, exclude it from
merkle content addressing, and hand every holder a mutable alias of everyone else's data. The
migration would then be a semantics change disguised as a representation change. The typekey
route has direct precedent in the same layout family (BIGDEC, RATIO).

**FORK 2 — discriminate binary inside the string type-key by a flag/prefix byte (the symbol
carrier's own trick). Rejected.** The 0x01/':' content discrimination is precisely the mechanism
whose cost this work removes: it makes the class of a value a function of its first content byte,
so a text that leads with the marker "cannot come back" (merkle.vs:150) and every consumer must
re-derive the class. A type-key costs one new arm in each typekey dispatch (kval `fvk` gains the
`'byte'` arm; the JIT's typekey matches gain a binary arm only where binary is served) and buys a
class test that is one word compare, everywhere, forever.

### D2 — String semantics after the split: strings are text

Target contract (the migration's end state; the spike implements the starred slice):

- A string is text: a sequence of chars (code points); its bytes are its UTF-8 encoding.
  `count`, `subs`, `nth`, `get`, `seq`, `clojure.string/*` read chars **in every namespace** —
  the `{:vs/lang true}` byte-view exception for `count`/`subs` ends; toolchain code moves to
  binary (D6). *
- Byte-oriented host methods (`.-length`, `.charCodeAt`, `.indexOf`, `.substring`, `.slice`)
  keep their byte semantics **on binary values**. On strings they are withdrawn at full
  migration (the JS sister keeps them as host interop on JS strings, which is what they are —
  host methods, not VS semantics). *
- Invalid UTF-8 is not a string. Byte sources answer binary (D3); turning binary into a string
  is an explicit decode: `binary->string` (strict: throws on malformed input) and
  `binary->string-lossy` (TextDecoder replacement semantics, matching `-knc-decode` today).
  The reader refuses a string literal whose bytes are not well-formed UTF-8 (literals in source
  are text by construction; this bites only generated/escaped bytes, which is the point).
- `(apply str (seq s))` is `s` still holds — the chars partition the bytes of a *valid* text,
  which is now every string there is.

### D3 — The IO contract

- `slurp` answers **text**: the file's bytes decoded as UTF-8 (lossy at full migration — the
  decode TextDecoder already performs on the JS sister; strictness is available by reading
  binary and decoding strictly). Its deferred/lazy shape is unchanged.
- **`slurp-bytes`** (new, vs.core) answers a **binary**: the file's bytes, byte-identical,
  no decode. Round-trip identity — "a file read and written back is the same file" — moves
  from `slurp`/`spit` to `slurp-bytes`/`spit`, where it belongs.
- `spit` accepts a string (writes its UTF-8 bytes) **or a binary** (writes its bytes verbatim). *
- `(bytes & pieces)` answers a **binary**. * A piece may be: a binary (itself), a string (its
  UTF-8 bytes), a number (one byte, `byte_of`'s current rule), or a byte array (copied out).
  The 0x01-led-piece caveat disappears: pieces are never interpreted, and a binary whose first
  byte is 0x01 is not a symbol, because it is not a string.
- `(.getBytes s)` / `(.getBytes s "UTF-8")` stays a **byte array** — it is a Java method
  (src/java/lang/String.vs), its byte[] answer is the Java contract Clojure programs expect,
  and it does not move. The VS-native spelling of "a string's bytes as a binary" is
  `(bytes s)`: one piece, bridged. (Corrected in Phase 2: the first draft of this section
  assigned .getBytes to binary; the shim's contract is Java's, and `(bytes s)` already
  covers the need.)

**FORK 3 — keep `slurp` byte-faithful and add `slurp-text`. Rejected.** It preserves the trap:
the default read of a file would still hand text tools a byte bag, and every text consumer would
have to opt out of binary one call at a time. Clojure's `slurp` returns a String; VS's `slurp`
returning text is the conforming default, with the byte-faithful read one explicit name away.

**FORK 4 — name the predicate `bytes?`. Rejected by fact:** `bytes?` is taken — it is Clojure's
predicate and already answers "byte-array kind 1" (`prog--bytes?--1`). The new predicate is
**`binary?`**. *

### D4 — The symbol carrier: unchanged

Symbols and keywords stay string leaves discriminated by lead byte. They are *text-shaped*
values (names), the reader/printer/intern machinery over them is large (intern.vs fixed ids,
jit_wasm's native `isSym` arm, merkle's `[1][0x01 text]` arm), and binary gives them nothing:
no symbol is binary data. What changes is only that the *confusion* ends — a binary that starts
with 0x01 is not a symbol, a string that starts with 0x01 still is, and `symbol?`/`string?`
never have to ask a binary anything. (`rt-str?` is false of a binary leaf: its type-key is not
the string key.)

### D5 — Equality, hash, ordering, content addressing

- `(= binary binary)` compares bytes. `(= string binary)` is **false even when the bytes are
  identical** — they are different types with different contracts, as `(= 1 1.0)`-style
  cross-type equality is refused elsewhere in the tower. * Hash agrees: binary hashes its
  type-key with its bytes (a string and a binary of the same bytes may collide — allowed —
  but the spec's reference hash seeds them apart, following the merkle arm below).
- Merkle/content addressing gains its own arm: `[1]['byte' text]`-style — a binary images
  under its type-key, never under the string arm, so a binary and the string of the same bytes
  have different content addresses. (Exact arm spelling is the merkle layer's, set in Phase 2
  against src/vs/merkle.vs's table.)
- `compare` on binaries: byte-wise lexicographic (Clojure's `compare` on byte arrays throws;
  VS's sorted keys already accept strings — binary joins that family as a byte order). Named
  here so Phase 3 can pin it; not in the spike slice.

### D6 — Reader / printer

- No binary literal in the spike. Construction is by `bytes`, `slurp-bytes`, `.getBytes`,
  and `vs.net.bytes` (D7). **FORK 5 — add a `#bytes"…"` literal now. Deferred, not rejected:**
  a literal needs an encoding decision (raw escapes vs hex vs base64) that is an operator
  taste call and a reader/compiler change (LIT kind, interning); nothing in the minimal path
  needs it. The specified form when it comes: `#bytes"<hex>"`, readably round-tripping D6's
  printed form.
- Printer: `pr-str` of a binary answers `#bytes"<lowercase hex>"` — readable in shape, and
  *not yet* readable by the reader until FORK 5 lands; the spike prints it and CENSUS names
  the gap. `str` of a binary is its lossy text decode (the text view); the byte view is
  `vs.net.bytes/hex` and friends. `print`/`println` use `str`, as for other values.

### D7 — `vs.net.bytes` and the `{:vs/lang true}` toolchain: the migration story

- `vs.net.bytes` is re-founded on binary: its functions take and answer binaries
  (`len` = binary byte length, `ints` = the bytes as a vector, `hex`/`unhex` between binary
  and text). Its 35 requiring files are the migration's first ring — most are already
  byte-shaped work (net, crypto, wire formats) whose strings were binaries in everything
  but type.
- The toolchain namespaces (`{:vs/lang true}`, 479 files) keep working during migration
  because the marker's byte-view `count`/`subs` are re-pointed at binary operands rather
  than removed in one step: the bake's wasm path (core-modules.vs:145) becomes
  `(wasm/parse (slurp-bytes bpath))` and `wasm/parse` takes binary. The marker itself is
  retired only when the last byte-view `count`/`subs` on a *string* is gone — Phase 3 sizes
  this; the spike migrates only the one bake call path its proof (c) exercises.
- The JS sister: a binary leaf decodes to a JS `Uint8Array` (not a JS string) when it
  crosses through kernel_collections' `to-val` family; string leaves keep crossing as
  JS strings. Zero-conversion survives for text; binary pays one copy, which is the honest
  price of JS having two types where VS had one.

## 4. The spike slice (Phase 2 — nothing wider)

End-to-end, minimal path only:

1. Kernel/runtime: the `'byte'` type-key recognized where leaves are classified
   (kval `fvk` arm; `rt-bin?`); a constructor that stamps it — `rt-bin-of` (string leaf →
   binary leaf, byte copy under the new key, re-sealed so its content address is a binary's)
   and binary→string-bytes for output (`rt-bin-bytes`).
2. core.vs: `prog--bytes--0..8` and the apply path answer `(rt-bin-of (rt-bytes …))`;
   `binary?`; `slurp-bytes`; `spit` accepts binary; `.getBytes` answers binary;
   host byte methods (`.-length`, `.charCodeAt`, `.substring`, `.slice`) answer on binary
   exactly as they answer on strings today.
3. `wasm/parse` accepts a binary (the bake's miniature path).
4. Proofs (banked under proofs/): (a) a file with NULs, invalid UTF-8 and a 0x01 lead read by
   `slurp-bytes` and written by `spit`, hash-identical; (b) the same content through `slurp`
   behaves per D2/D3 (text, lossy where malformed) and is *not* `=` to the binary; a string
   and a binary of identical bytes are not `=`; (c) a wasm module read via `slurp-bytes`
   parses as before; (d) the UP1 A1 string pins (`numerics_strings_test.vs` `ns3-*`,
   `string_units_pairing_test.vs`) still pass.

Explicitly NOT in the slice: the reader literal (FORK 5), `{:vs/lang true}` retirement,
`vs.net.bytes` re-founding beyond what proof (c) needs, ropes for binary (a long binary is a
flat leaf in the slice; the rope question is sized in Phase 3), JS-sister `Uint8Array`
crossing beyond classification, `compare` on binaries.

## 5. Prices (toolchain/prices.tsv, named before running)

This is kernel work: `program_runtime.vs` is a named kernel port (procedure.md §1), so the
fast loop does not apply and each build iteration is a landing-shaped price:
kernel-rebuild 1,236 s · linkstream 4 s · link 533–1,500 s · land 435 s —
[price:landing-kernel] 2,208 s ≈ 37 min per full iteration (a probe pair without a kernel
change is [price:probe-pair] 360 s). Phase 2 budgets **two** kernel iterations; if the slice
is not green after the second, the lane stops and banks the measured blocker with its price
rather than burning a third.
