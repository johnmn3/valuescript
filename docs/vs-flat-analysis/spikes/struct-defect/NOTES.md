# struct-defect — the struct digest defect (lane M, phase 2)

Agent id: `struct-defect`. The patch is in `/home/user/vs-kfix` (local branch `lane-m/vs-flat-kfix`, base `77ebaa7a8`
= main `e62199fce` + this lane's two doc commits; six commits, **not pushed**). The same six commits are exported
here as `patches/`. Nothing was built: no `kernel-rebuild`, no link, no land, no mint.

All times US Eastern. Every claim is tagged **measured here** (command + log in this directory), *read* (file:line at
the pin) or *cited*. Line numbers are the patched tree's.

Provenance of every measurement: the shipped pair of valuescript `e62199fce` (`kernel.wasm` sha256 `950b8a43a141e874…`
386,174 B · `valuescript.wasm` `d96a5aa51e72963b…` 13,984,277 B · `runtime.wasm` `e425ed50e309f4ef…`), wasmtime 45.0.1,
wabt 1.0.39, python `wasmtime` for the direct kernel tests; a fresh scratch directory per probe; every program run,
compile and transpile started through `/home/user/lane-tools/bench.sh`.

---

## 0. The result in numbers

| what | before | after the patch | where measured |
|---|---|---|---|
| `test/core-census/kernel_struct_seal.py` (13 rows, kernel-direct) | 1 / 13 | 13 / 13 | committed kernel · probe kernel |
| `test/core-census/kernel_flags_ks.py` (4 rows × keystream off / on) | 3 / 8 | 8 / 8 | committed kernel · probe kernel |
| `test/core-census/program_struct_value.py` (4 rows, program runtime direct) | 1 / 4 | 4 / 4 | committed kernel + base program runtime · probe kernel + patched program runtime |
| every existing direct kernel test (15 files) | — | the same verdict lines on both kernels | `probes/regress.*.summary` |
| `test/vs/struct_value_test.vs` on the shipped pair (5 trapping deftests cut) | 43 pass, 44 fail | not run: needs the build | `probes/prebuild-tests.log` |

"Probe kernel": the committed `kernel.wasm` with the 19 edited or new kernel functions replaced by the kernel leg's own
K1 emit of them from the patched sources (§4.1). It is an instrument, not an artifact.

What the build still has to prove: §5. The one build's change list: §6.

---

## 1. Re-derivation (Nov 15 11:49 PM – Nov 16 1:11 AM ET)

**The defect stands, and it is wider than phase 1 wrote down.** A fixed-layout deftype instance (a kernel struct
block) has an all-zero digest; everything that goes by digest treats it as absent.

### 1.1 The language (the shipped pair)

| # | measured (probe · log) | answer today | the operator's model |
|---|---|---|---|
| 1 | `(get {[(P. 1 2)] :hit} [(P. 1 3)])` (`eq.vs` · `eq.log`) | `:hit` | `nil` |
| 2 | `(= [(P. 1 2)] [(P. 1 3)])` (`eq.vs`) | `false` | `false` |
| 3 | `(= (hash {:k (P. 1 2)}) (hash {:k (P. 1 3)}))` (`eq.vs`) | `true` | `false` |
| 4 | `(= (P. 1 2) (P. 1 2))` (`eq.vs`) | `false` | `true` |
| 5 | root digest of `[(P. 1 2)]` and of `[(P. 1 3)]` (`wire.vs` · `wire.log`) | both `c10293e9…ce3326` | must differ |
| 6 | digest of an instance itself (`wire.vs`) | 64 zeros | type identity + fields |
| 7 | `(vs.merkle/diff-paths {:k (P. 1 2)} {:k (P. 1 3)})` (`wire.vs`) | `[]` | `[[:k]]` (invariant M4) |
| 8 | `(vs.merkle/diff-paths {:k (P. 1 2) :j 1} {:k (P. 1 3) :j 2})` | `[[:j]]` | `[[:k] [:j]]` |
| 9 | `vs.tier/write-pages` over `{:r (Q. "<marker>" [11 22 33])}` (`wire.vs`) | 3 blocks; the marker string is in no written page | the control (a vector in the instance's place) writes 10 blocks, marker present |
| 10 | `(get {(P. 1 2) :hit} (P. 1 2))` (`key.vs` · `key.log`, `keyops.log`) | **trap**: `unreachable` in `vs.core/-c2-get3` | `:hit` |
| 11 | `(= (hash (P. 1 2)) (hash (P. 1 2)))` (`eq2.vs`) | `false` (identity hash) | `true` |
| 12 | `(= @a (P. 1 2))` after `(reset! a (P. 1 2))` (`atom.vs` · `atom.log`) | `false` | `true` |
| 13 | `(compare-and-set! b [(P. 1 3)] :swapped)` with `b` holding `[(P. 1 2)]` (`atom.vs`) | `false` (no wrong swap) | `false` |
| 14 | `(walk-all {:k (Q. "name-in-a-field" [1 2 3])})`, vs.net.walk (`walkprobe.vs` · `walkprobe.log`) | 2 blocks (the map root and its node): the instance left out without a word | the control (a vector in its place) walks to 7 blocks |
| 15 | `(= (value-key {:k (P. 1 2)}) (value-key {:k (P. 1 3)}))` (`walkrows.vs` · `walkrows.log`) | `true` | `false` |

**Keyed operations, one per process** (`keyops.vs` · `keyops.log`, 47 operations): with a struct as the key, `get`,
a map called as a fn, `find`, `update`, `select-keys` and `frequencies` **trap** in `vs.core/-c2-get3`; `contains?`,
`assoc`, `dissoc`, `conj`, `disj`, `keys`, `merge`, `group-by` work but by identity (`(contains? #{(P. 1 2)} (P. 1 2))`
`false`; `(count (distinct [p (P. 1 2) (P. 1 3)]))` with `p` = `(P. 1 2)` is 3). With a struct inside the key the answers are wrong and silent:
`(count (assoc {[(P. 1 2)] :a} [(P. 1 3)] :b))` → `1` and the survivor reads `:b`; `(count (conj #{[(P. 1 2)]}
[(P. 1 3)]))` → `1`; `(keys {[(P. 8 9)] :b})` answers another map's key (`x` = 5: the first block ever interned under
the zero-struct digest); two different types in the holder → `:hit`.

Row 10 is a second, separate defect on the same road (*read* `core.vs:4181-4189`: `-c2-get3` routes only fn / atom /
volatile / Java-array keys to the map's own lookup; the emitter's inline key classifier, `jit_wasm.vs:13025`
`w6k-emit-key-off`, ends in `unreachable` for any other class). Row 13: `compare-and-set!` is not fooled.

**How vectors, maps and records treat the same questions today** (`dbl.vs` · `dbl.log`) — the rules a struct follows
in the patch:

| measured | answer |
|---|---|
| `(= [0.0] [-0.0])` | `true` |
| `(get {[0.0] :hit} [-0.0])` | `:hit` |
| `(= (hash [0.0]) (hash [-0.0]))` | `false` — an existing `=` / `hash` disagreement, not this lane's |
| `(= [##NaN] [##NaN])` | `false` |
| `(get {[##NaN] :hit} [##NaN])` | `:hit` (by digest) |
| `(= [1] [1.0])` · `(get {[1] :hit} [1.0])` | `false` · `nil` |
| `(= [[1 2]] [(list 1 2)])` · `(get {[[1 2]] :hit} [(list 1 2)])` | `true` · `:hit` |
| `(= (R. 1 2) (R. 1 2))` (defrecord) | `true` |
| `(= (R. 1 2) (R2. 1 2))` · `(= (R. 1 2) {:a 1 :b 2})` | `false` · `false` |
| `(get {(R. 1 2) :hit} (R. 1 2))` · `… (R2. 1 2)` · `… {:a 1 :b 2}` | `:hit` · `nil` · `nil` |
| `(= (hash (R. 1 2)) (hash (R. 1 2)))` · `… (R2. 1 2)` | `true` · `false` |

A record is already what the operator describes (its `:vs-type "<ns>/<T>"` entry is inside its map, so inside its
digest). The struct was the one typed value outside that rule.

### 1.2 The kernel alone (direct calls, no program)

**measured here** (`kprobe.py` · `kprobe.log`, on `kernel.wasm` 950b8a43…): the shape record's SHA is zero; a built
struct's SHA is zero; `slot_store` of a struct writes 32 zero bytes and FLAGS `0x81` (ACTIVE | IDENT) into the slot;
`eve_val_eq` answers 1 for two structs **apart in a field**; the vector roots of `(1,2)` and `(1,3)` both seal to
`c10293e9c859…`; `tkr` gives every struct the key `04 00…00` and `fkr` answers the first struct ever keyed;
`eve_block_image(struct)` is -1.

`test/core-census/kernel_struct_seal.py` (the patch's kernel test; every expected digest recomputed in Python from the
format's text, never read back from the kernel) on the committed kernel: **1 of 13 rows** (PENDING alone) —
`probes/kernel_struct_seal.committed.log`.

### 1.3 The program runtime alone (no link)

`test/core-census/program_struct_value.py` instantiates the K1 emit of `program_runtime.vs` over the kernel's memory,
as `test/ks-route/ks_route_direct.py` binds it, and calls its exported `=`, `hash`, map-assoc and map-get on struct
blocks. On the committed kernel with `77ebaa7a8`'s program runtime: **1 of 4 rows** — CONTROL (numbers, strings,
vectors, a map keyed by each) passes; EQ, HASH, KEY fail with the defect's own signatures, e.g. `{[(P. 1 2)] v} read
by [(P. 1 3)]` answers `v` and `[(P. 1 3)] assoc'ed beside [(P. 1 2)]` leaves one key
(`probes/program_struct_value.base.log`).

### 1.4 A second defect found on the way: FLAGS under the keystream

Writing the seal's publish, I read in `ks.vs` that an atomic access is never lowered by the K1 build, and found three
existing sites that take a block's FLAGS word with RAW atomics while every other reader takes it with a lowered
(keystream-translated) load: `eve.vs _seal_bits_store`, `attest.vs _ats_claim`, `attest.vs eve_hdr_flags`.
**measured here** on the committed kernel under `ks_enable` (`test/core-census/kernel_flags_ks.py`, 24 trials a row;
`probes/kernel_flags_ks.on-950b8a43.log`; the counts move with each run's keystream, and with the keystream off every
row is 24 of 24):

- 3 of 24 `[0.0]` vector roots carried `DBL | ALIAS`, 3 of 24 `[INT32]` roots carried no bit; `eve_seal_eq` answered -1
  (walk) for 23 of 24 pairs of equal `[INT32]` roots, and in another run (`probes/ksbits.log`) 1 for a pair of
  `[0.0]` roots — DBL lost, where a NaN would be `=`;
- `seal_block_attested` left its FLAGS on 0 of 24 records and refused a fresh block (-1) in 22 of 24 pairs; **15 of
  24 pairs of equal vectors attested in two different epochs sealed ALIKE** (the band left out of the digest);
- `root_stamp` left its FLAGS on 0 of 24 roots and refused 12; `eve_hdr_flags` read the plain FLAGS 0 times of 24.

Reach (*read*): the keystream is a program-reachable switch (`ks_enable`: `core.vs`, `test/vs/ks_enable_*_test.vs`;
*cited* `docs/procedure.md` §3: "off for local atoms, on for network atoms"). Fixed in the patch's first commit and
proven on the probe kernel (8 / 8).

### 1.5 Corrections banked (claims that died under re-derivation)

1. **"Re-mirror the hand WATs."** There are none: `ls src/vs/kernel/wasm/*.wat` is empty, and `scripts/dsl-port-gate`'s
   header says the eight mirrors were deleted (D10-39, 2026-11-03). The port gate assembles the emitted WAT; nothing is
   re-mirrored. `CLAUDE.md`'s "re-mirror the WAT so the port gate reads IDENTICAL" describes a retired step.
2. **`kernel-provenance.json` does not describe the kernel on disk.** Its evidence names a 2026-10-31 build; the file
   beside it is `950b8a43…`, 386,174 B. *read*, not investigated further.
3. **`compare-and-set!` is not fooled by the zero digest** (row 13).
4. **`.vs-test-receipt.json` is not this pair's**: it names artifact `d0b37d60…`; the pair is `d96a5aa5…`.
5. **"A struct past the bitmap classes falls to identity"** (my own earlier note) is wrong: such a struct cannot be
   allocated. **measured here** (`probes/c15.log`): `size_to_class(10241)` is -1, `struct_alloc` of a 160-ref-field
   shape answers -1; the largest struct that fits (155 ref fields, 10,184 B) sits at an address ≡ 0 mod 16.
6. **My first draft of the seal's publish used raw atomics** on the digest's first word. On the trial probe kernel
   the STRUCT row passed with the keystream off and **failed with it on** — the ciphertext of the zero word read as
   "sealed" and nothing was ever sealed (`probes/kernel_flags_ks.trial-probe.log`). The patch uses `ks_atomic_load64`
   / `ks_atomic_store64`; the final probe passes both.
7. **"The block walk drops an instance in any holder"** was half right. A map holder: measured, row 14. A vector
   holder built fresh throws something else first — see §9 item 2 (a separate defect of vs.net.walk, not fixed here).
8. **The existing direct kernel tests are not all green at this pin** (§4.6): 8 of the 15 files fail or raise on the
   committed kernel for reasons older than this patch. They fail identically on the probe kernel.

---

## 2. Design

The operator's ruling (2026-11-15): *"We have strong equality in VS, with merkle hashing everywhere."* For a struct:
its digest covers its TYPE IDENTITY (qualified name + layout, never a slab address) and its FIELD VALUES; two
instances of one type with equal fields have equal digests, are `=`, hash alike and are one map key; a reference
field contributes its child's digest; a float64 field follows the kernel's number rules.

### 2.1 The seal image, byte by byte

```
digest(shape)  = SHA-256( 0x1D ‖ signature )
                 0x1D       T_SSHAPE, the tag byte the shape record carries at +256
                 signature  the registry's key, UTF-8: "<ns>/<Type>|<field>:<code>|<field>:<code>|…"
                            (core.vs:17038 prog-h-shape-sig; code 1 int32 · 2 float64 · 3 boolean · 4 ref)

image(struct)  = 0x1A ‖ digest(shape) ‖ field_0 ‖ field_1 ‖ …          fields in DECLARATION order
                 0x1A       T_SSTRUCT, the tag byte at +256                          1 B
                 digest(shape)                                                       32 B
                 int32   field   its four bytes, little-endian                        4 B
                 float64 field   its eight IEEE-754 bytes, little-endian              8 B
                 boolean field   one byte, 0 or 1                                     1 B
                 ref     field   the child's 32-byte image (what a parent's slot carries for that child:
                                 a collection's or a struct's digest, a string's content digest, a scalar's
                                 inline image; a deferred slot's computed on demand)  32 B
digest(struct) = SHA-256( image(struct) )
```

NOT in the image: the block's flags byte and pad (+257..259), the shape id word (+260: a slab address), the
alignment gaps between fields (never written by a builder — the FIELDS row poisons them and the digest does not move),
a ref slot's head (page CID, inner offset, version, flags: addressing), the block's own header.

Worked example (Python, `hashlib`): `(deftype P [^:int32 x ^:int32 y])` in namespace `flateq`, instance `(P. 1 2)`:

```
signature      "flateq/P|x:1|y:1"                                             16 B
digest(shape)  4b78a53def212a3a2b67e746902141928dc342bf4c74f65d72bdcd09c3945d13
image (41 B)   1a 4b78a53d…c3945d13 01000000 02000000
digest(struct) 58c1232530aa3644e7c64e0d6a48822e33c4bb420951f0accaad91d6a85248a5
(P. 1 3)       0c030edd0b7c93528e82ec10684f171f892354c6c30e71eb6fc54f7b47f55a9d
```

`digest(shape)` lives in the shape record's own SHA field, written at registration before the registry's swap
publishes the record (`sstruct.vs:124 ss_shape_seal`, called at `sstruct.vs:156`). It is a function of the type's
qualified name and layout only, so it is the same bytes in every process — the portable type identity. Nothing
out-of-band: the digest is in the block's header, the type's in the shape record's header (rule 26).

### 2.2 Where sealing runs, and what each choice costs

Chosen: **on demand, once, at the first reader of the digest.** `struct_alloc` leaves the SHA field zero — pending.
`eve.vs _slot_image` (the one function every digest reader goes through: a parent's `slot_store`, an atom's
`slot_store_root`, a key's `tkr`, a deferred slot's fold, `_veq_scalar`) seals a pending struct child before it copies
the child's SHA (`eve.vs:4283-4288` → `_struct_seal_pending`, `eve.vs:1557`). The pending vector seal (U1) is the
precedent.

Costs, **measured here** in wasmtime fuel — one unit per wasm instruction executed, so exact and load-independent
(`probes/fuel.py`, `fuel-committed.log`, `fuel-probe.log`; the median of 41 instances):

| operation | `P` (2 int32) before → after | `Rec` (int32, float64, boolean, ref) | `W8` (8 refs) |
|---|---|---|---|
| build (`struct_alloc` + a put per field) | 822 → 850 (+14 a field: the write guard) | 11,070 → 11,166 | 4,930 → 5,074 |
| **the first holder** (`slot_store`: the seal) | 429 → 11,877 | 463 → 21,025 | 463 → 48,505 |
| every later holder | 429 → 567 | 463 → 601 | 463 → 601 |
| `eve_val_eq` of two (no hash made) | 2,075 (answered 1, wrongly) → 1,012 | 2,143 → 23,100 ¹ | 2,143 → 21,592 ¹ |
| `tkr` (the map key) | 11,559 → 23,007 | 11,539 → 32,136 | 11,431 → 59,527 |

¹ `eve_val_eq` compares a reference field through the existing scalar path, which images both children; the
program's `=` (`sst_eq` → `eqv_m`) does not use it for strings.

For scale, on the same kernels: `slot_store` of an INT32 box 442 → 446 (+4 on every child image: the two tests that
gate the new arm); building `[1 2]` with two `vec_conj_off` 78,348 → 78,492 (+0.2 %). One SHA-256 block is about
10,000 instructions in this build; `P`'s image is one block (41 B), `Rec`'s two (78 B), `W8`'s five (289 B).

Wall clock is **unknown until the build**: `probes/cost.vs` holds the baseline on the shipped pair (through
`bench.sh`: construct `(P. i j)` 3,582 ns, `conj` it onto a vector 16,973 ns, `assoc` it into a map 55,228 ns,
`(= a b)` 137 ns, `(hash a)` 1,502 ns) and is the run to repeat on the built pair.

The alternatives:

| where | a struct that is never stored, hashed or compared | a stored struct | why not |
|---|---|---|---|
| **on demand (chosen)** | +14 instructions a field write; no hash | one seal at its first holder, +138 at each later one | — |
| eager, in the constructor | one seal for every instance, temporaries included (`P`: 850 → about 12,300 instructions a construction, by the row above) | nothing later | taxes every loop that builds and drops instances; and the constructor is emitted by `macros.vs` (1971-1976), a corpus file a lane never mints |
| at the first `=` / `hash` | — | — | `=` needs no digest (a field walk is exact and cheaper: 1,012); `hash` is a fold of field hashes and never touches SHA-256 |

So: construction pays 14 instructions a field; `=` and `hash` pay no SHA-256 at all; only a holder (a collection, an
atom, a map key) pays the seal, once per instance.

### 2.3 The publish, threads and the keystream

A struct can be visible to two threads while pending (a closure capture conveyed to a worker is no slot), so two
threads may seal it at once. Both compute the same bytes; a third must never copy a half-written digest. The digest is
computed into the caller's own 32 bytes (the slot being written), then published in this order
(`eve.vs:1557-1568`): the seal-equality bits into FLAGS (a CAS loop) → digest bytes 8..31 → digest bytes 0..7 by ONE
atomic store. "Pending" is "the first word reads zero" (an atomic load), so a reader that sees it non-zero reads 32
final bytes and final bits. A digest whose first eight bytes are zero (one in 2^64) stays pending and is recomputed by
each reader, the same bytes each time.

A field write after the seal would leave the digest stale under every parent that copied it, so `struct_put`,
`struct_put_f64` and `struct_set_mut` trap on a sealed block (`sstruct.vs:296 ss_unsealed`). *read*: the language
never does that — the constructor's writes run before the instance is handed on (`macros.vs:1971-1976`), a type with a
`^:mutable` field is not a struct at all (`macros.vs:1936 -leg-slab?`), and `struct_set` copies into a fresh,
pending block (`sstruct.vs:328`).

Both atomics on the digest's first word, and the FLAGS CAS, go through `ks.vs`'s translating atomics, because the
words lie inside a block (keystream class d). A struct's block is 16-aligned (measured, §1.5 item 5), so the word at
+32 is 8-aligned as an atomic i64 requires.

A seal may run inside another block's seal walk (a pending struct under a deferred slot). *read* `eve.vs:1356
_seal_sha0`: its stream state is call-local, so the nested stream cannot disturb the outer one; the outer walk's
seal-equality accumulator is saved and restored around the nested seal. **measured here**: `kernel_struct_seal.py`
DEFER builds a struct over two pending structs in deferred slots and checks all three digests and each block's own
bits.

Concurrency itself is **not exercised by any test here** (§5).

### 2.4 The seal-equality bits

A struct adds no bit of its own: its digest is a function of its content, like a vector's. It raises **DBL** for a
float64 field holding ±0.0 or a NaN (the digest follows the bits, `=` follows the number rules, so a seal comparison
steps aside and walks — the vector rule), **IDENT** for a reference slot naming no block (the nil sentinel images as
32 zero bytes, a NIL block as its CID, and `=` equates the two), and passes up whatever its children raise. Before the
patch a slot naming a struct was IDENT always, which is why `eve_seal_eq` already walked — into an `eve_val_eq` that
answered 1 for any two structs.

### 2.5 `=`, `hash`, the key (program runtime)

- `=` (`eqv_m` → `sst_eq`, `program_runtime.vs:23420-23422`, `:86736`): one shape id (one signature, one record), then
  field by field — int32 and boolean by value, float64 by `f64.ne` (0.0 = -0.0, NaN equals nothing), a reference field
  by `eqv_m` in the caller's mode. A struct against anything else is false. No digest is read or made.
- `hash` (`wide_of` → `wide_struct`, `:13593`, `:86774`): the ordered fold of the fields' hashes — an int32 as the
  Long it reads as, a float64 as the Double, a boolean as the BOOL, a reference as its value — seeded by the first
  16 bytes of `digest(shape)`. So instances `=` hash alike, two types of one field list hash apart, and the number is
  the same in every process (**measured here**: the HASH row repeats in a second kernel instance with another salt
  and other addresses).
- the map key (`k7tokey` and `kcanon_elt` → `sst_canon` → the kernel's `tkr`, `:9919`, `:9956`, `:86817`): the leaf
  `[4][digest(struct)]` over the canonical struct — a copy when a reference field's value is not its canonical block
  (as `kcanon` copies a vector), when a nil field is the sentinel (canonical: the NIL block), or when a float64 field
  is -0.0 (canonical: 0.0, as a Double key is). `(get {(F. 0.0) :hit} (F. -0.0))` is `:hit`, as
  `(get {[0.0] :hit} [-0.0])` is.
- `get` with a struct key (`core.vs:19125 prog-h-ident-key?`): routed to the map's own lookup instead of the
  emitter's inline classifier (the trap of row 10).

### 2.6 The wire

A struct has a digest and **no wire form**: beside its shape id, its header words +4 (the type's word) and +8 (the
layout keyword's offset) are process-local (`program_runtime.vs` `sst_alloc_t`), and `eve_block_image` answers -1 for
it. The page writers wrote it as an opaque value with its reference fields' blocks unwritten (row 9); the block walk
left it out (row 14). The patch makes all three refuse it **by name**: `vs.tier/write-pages` (`tier.vs:248-256`),
`vs.merkle/block-pages` (`merkle.vs:591-595`), `vs.net.walk` (`net/walk.vs:249-260 refuse-struct!`, called from
`value-key` and `walk-block!`). A struct's wire form — its type's identity on the wire, the receiver re-binding shape
id, layout and type word — is a follow-up unit, not designed here.

### 2.7 The memory model (rule 12) and the tally

Nothing is zeroed that was not already initialised by its builder (`init_block_extcid` writes the whole header as the
block's initial value, the SHA field's zero included — that write is what makes "pending" true for a reused block);
no arena and no scratch buffer is added (the seal's stream state is `_seal_sha0`'s existing call-local allocation,
freed before return; the shape's digest uses the one-shot SHA workspace under its existing lock); no free list is
touched; the one `ThreadUnsafe…` global used (`ThreadUnsafe_EVE_SEAL_BITS`) is saved and restored around the nested
seal. The seal writes only the block's own header (FLAGS bits, the SHA field); it changes no slot and no count, so
`tally.vs tl_edges`' struct arm (`:859`) reads what it read before. `sst_canon`'s copy holds a reference field's
value before naming it (`tally_store`, as the constructor's `sst_put` does).

---

## 3. The patch — six local commits on `lane-m/vs-flat-kfix` (not pushed)

`patches/0001…0006` are `git format-patch 77ebaa7a8..HEAD` of these (HEAD `c358893e4`). An earlier five-commit draft
is kept on the local branch `lane-m/vs-flat-kfix-draft1`.

| # | commit | files | kind |
|---|---|---|---|
| 1 | `c64e62b74` kernel: a block's FLAGS word is claimed and read in the plaintext domain (the keystream) | `eve.vs`, `attest.vs` | kernel sources |
| 2 | `3bcf9a395` kernel: a struct is a value with a digest — THE STRUCT SEAL | `sstruct.vs`, `eve.vs`, `docs/extcid-v3-format.md` | kernel sources + the format document |
| 3 | `9ba10fe80` program runtime: THE STRUCT AS A VALUE — `=`, `hash` and the map key | `program_runtime.vs` | a kernel PORT module (per-defn records) |
| 4 | `de6feb66f` core: a struct key reads through the map's own lookup | `core.vs` | a corpus form |
| 5 | `5be5821cc` vs.tier / vs.merkle / vs.net.walk: the wire refuses a fixed-layout instance by name | `tier.vs`, `merkle.vs`, `net/walk.vs`, `docs/semantics.md` | library namespaces (compiled with a program) |
| 6 | `c358893e4` tests | 3 new direct tests, 1 new `.vs` test, 5 changed `.vs` tests | tests |

19 files, 1,878 insertions, 52 deletions against `77ebaa7a8`. The six patch files applied over `77ebaa7a8` give
HEAD's tree exactly (`git apply --cached` into a scratch index: tree `0a886ea654de…` both ways).

### 3.1 Change list, by site

Kernel sources (`src/vs/kernel/wasm/`; reach an artifact only through `scripts/kernel-rebuild`). 19 functions: 7 new,
12 changed — confirmed mechanically by comparing every `(wasm/defn …)` form's text with the base.

| file:line | function | change |
|---|---|---|
| `sstruct.vs:124` | `ss_shape_seal` (new) | the shape's digest into the record's SHA field |
| `sstruct.vs:135` (call at 156) | `shape_register_q` | calls it before the registry's swap publishes the record |
| `sstruct.vs:296` | `ss_unsealed` (new) | traps when the struct already carries its digest |
| `sstruct.vs:305, 319, 340` | `struct_put`, `struct_put_f64`, `struct_set_mut` | the write guard, first statement |
| `eve.vs:1331` | `_seal_bits_store` | FLAGS load + CAS through `ks_atomic_load32` / `ks_atomic_cas32` (commit 1) |
| `eve.vs:1538, 1548, 1557` | `_struct_p`, `_struct_sealed`, `_struct_seal_pending` (new) | THE STRUCT SEAL: test, pending test, seal + publish |
| `eve.vs:3911` | `_ser_struct` (new) | THE STRUCT IMAGE: tag, shape digest, fields |
| `eve.vs:3946` (arm at 3954) | `_ser_walk` | the struct arm, first |
| `eve.vs:4256` (arm at 4283) | `_slot_image` | seals a pending struct child before tier 1 copies its SHA |
| `eve.vs:4377` | `_seq_tier1_bits` | a struct child: its own bits, no IDENT |
| `eve.vs:4785, 5011, 5040` | `_veq_kind`, `_veq_struct` (new), `eve_val_eq` | kind 4 = a struct; field-by-field equality |
| `attest.vs:47, 126` | `_ats_claim`, `eve_hdr_flags` | FLAGS through the translating atomics (commit 1) |

No kernel global is added (856 before and after) and no export: the kernel's export table is unchanged.

The program runtime (`src/vs/kernel/wasm/program_runtime.vs`, a kernel port: assembled from per-defn records). 11
defns: 6 new, 5 changed. The six new ones sit LAST in the module and import nothing, so no existing function's index
moves.

| line | defn | change |
|---|---|---|
| 4363 | `wide_num` | the double leaf moved out to `wide_f64` (same bytes) |
| 9879 (arm at 9919) | `k7tokey` | a struct keys by content: `tkr` over `sst_canon` |
| 9940 (arm at 9956) | `kcanon_elt` | a struct element: `sst_canon` |
| 13535 (arm at 13593) | `wide_of` | a struct: `wide_struct` |
| 23350 (arm at 23420) | `eqv_m` | two structs: `sst_eq`; a struct against anything else: false |
| 86727 … 86817 | `sst_p`, `sst_eq`, `wide_f64`, `wide_struct`, `sst_canon_ref`, `sst_canon` (new) | THE STRUCT AS A VALUE |

Corpus (`src/vs/core.vs:19125`): `prog-h-ident-key?` answers true for a struct. One form.

Libraries (compiled with each program, no build): `src/vs/tier.vs:248-256`, `src/vs/merkle.vs:591-595`,
`src/vs/net/walk.vs:249-260, 306, 336`.

Documents: `docs/extcid-v3-format.md` §2.6 (the struct image, the second declared digest move) and §2.8 (the struct
surface's rows); `docs/semantics.md` (a block's equality is its value; the wire posture).

### 3.2 Tests

New:

- `test/core-census/kernel_struct_seal.py` — 13 rows, kernel-direct, against an independent Python model: SHAPE,
  PENDING, SEAL, EQUAL, FIELDS, F64, REF (a nil field's image and IDENT included), DEFER (deferred slots and a nested
  seal), PARENT, KEY, VALEQ, SET, GUARD.
- `test/core-census/kernel_flags_ks.py` — BITS, ATTEST, STAMP, STRUCT, each with the keystream off and on.
- `test/core-census/program_struct_value.py <program-runtime.wasm>` — CONTROL, EQ, HASH, KEY through the program
  runtime's own exports; needs the port's K1 emit (`scripts/dsl-port-gate program-runtime` leaves it at
  `.work/dsl-port-gate/program-runtime/dsl.wasm`).
- `test/vs/struct_value_test.vs` — 17 deftests, the language's own: the wrong key answers nil, the digest covers the
  type and the fields, the pruned diff reports a changed instance, equal fields are `=` / hash alike / one key / one
  member, a reference field participates, float64 follows the number rules, an atom round trip keeps `=`, a sealed
  instance reads as before, the page writers refuse by name.
- `test/vs/net_walk_test.vs` — one deftest added (`a-fixed-layout-instance-is-refused-by-name`, 7 assertions).

### 3.3 Existing assertions the change flips (each changed in the patch, none silently)

The reason for all four is the operator's sentence: *"We have strong equality in VS, with merkle hashing everywhere."*
Each file's comment quotes it at the changed row.

| file | deftest | was | is |
|---|---|---|---|
| `test/vs/fixed_layout_struct_test.vs` | `identity-equality-and-no-map`, renamed `value-equality-and-no-map` | `(is (not= p (Pt. 1 2)))` | `(is (= p (Pt. 1 2)))`, plus `(not= p (Pt. 1 3))`, `(not= p (Pt2. 1 2))` |
| `test/vs/merkle_eq_test.vs` | `records-and-deftypes` | `(is (false? (= (T. 1) (T. 1))))` · `(is (false? (= [(T. 1)] [(T. 1)])))` | `(is (= (T. 1) (T. 1)))` · `(is (= [(T. 1)] [(T. 1)]))`, plus four rows apart |
| `test/vs/fin_u5_records_test.vs` | (line 59) | `(is (not= t (->Fu5T 1)))` | `(is (= t (->Fu5T 1)))`, plus `(not= t (->Fu5T 2))` |
| `test/vs/deftype_equals_test.vs` | `no-declared-equals-is-identity`, renamed `no-declared-equals-is-value-equality` | `(is (not= (PlainBox. 1) (PlainBox. 1)))` | `(is (= (PlainBox. 1) (PlainBox. 1)))`, plus `(not= (PlainBox. 1) (PlainBox. 2))` |

`deftype_equals_test.vs` pins register #39 (a declared `equals` is not consulted by `=`). Its old red rows used
`EqBox`, whose declared equals happens to be field equality, so they would now pass without #39 being fixed. The file
gains `EqKey`, a type whose declared equals ignores a field, so #39 stays pinned red: the file still FAILS, for #39
only.

*read*, not flipped: `docs/semantics.md` said "`=` is identity" for both deftype representations; it now says value
for a block and identity for the map representation a `^:mutable` field keeps. No other test in the 32 files that
declare a deftype asserts identity equality of instances (searched: `not=`, `false? (=`, `distinct`, `hash`,
`identical?`); `pkt_a6d_types_test.vs` and `struct_deftype_readers_test.vs` assert a DECLARED `hashCode` (42), which
`hash` still dispatches above the runtime (`analyzer.vs:7650`).

---

## 4. Checked without a kernel build — exactly what, and how

### 4.1 The probe kernel

`tools/kdriver.sh` compiles `scripts/kernel-rebuild`'s own driver (`vs-to-wat.vs`, the head of kernel-rebuild's
script) over the patched tree and emits, with `fns <i> 1 --light --keystream`, the K1 text of each named function —
exactly the text the kernel leg would emit for that body. `tools/ksplice.py` puts those texts into the committed
`kernel.wasm`: `wasm2wat`, name every function and global by its position in the source (the position map is checked
against the binary's own export table: 927 exported functions, 0 out of place), replace the 12 changed bodies, append
the 7 new ones, `wat2wasm`, `wasm-validate`.

- driver compiled and linked in 77 s; 1,722 bodies = 1,721 defns + `ks_lowered`; all 19 functions emitted
  (`tools/run2.log`);
- probe kernel: 387,065 B, sha256 `16b90846bef0a6b6d271b1a62ed961d76dcc617dad23544018b6fa28afc6f64e`, validates;
- **the instrument's null test** (`tools/nulltest2.log`): twelve functions the patch does not touch
  (`init_block_extcid struct_alloc struct_get struct_set seal_block vec_seal_pending _ser_slot tkr slot_store
  eve_seal_eq _seal_sha0 shape_register`), emitted the same way and spliced over the committed kernel, give back the
  committed `kernel.wasm` **byte for byte** (950b8a43…, 386,174 B). So the committed kernel is this source's K1 build
  for those bodies, and the probe's 19 bodies are what the kernel leg assembles.

What the probe is not: the rebuilt kernel. Its new functions sit after the committed ones instead of in source order,
so its bytes differ from the build's; nothing is landed from it.

### 4.2 Results on the probe kernel (**measured here**)

| check | result | log |
|---|---|---|
| `kernel_struct_seal.py` | 13 / 13 (1 / 13 on the committed kernel) | `probes/kernel_struct_seal.probe.log` |
| `kernel_flags_ks.py` | 8 / 8 — BITS, ATTEST, STAMP, STRUCT with the keystream off and on (3 / 8 committed) | `probes/kernel_flags_ks.on-probe.log` |
| `program_struct_value.py` over the K1 emit of the patched program runtime | 4 / 4 (1 / 4 with the base pairing) | `probes/program_struct_value.probe.log` |
| the 15 existing direct kernel tests | the same verdict lines as on the committed kernel, file by file | `probes/regress.committed.summary`, `regress.probe.summary` |
| a 160-ref-field shape; a 155-ref-field struct's alignment | refused (-1); ≡ 0 mod 16 | `probes/c15.log` |

### 4.3 The program runtime

`scripts/dsl-port-gate program-runtime` on the patched tree: `EMITTED 1263092 B … defns=2812/2812 … generated=CURRENT`,
rc 0, 179 s — the port transpiles (K1), wabt assembles it and every declared export is present
(`probes/portgate.log`). That module, instantiated over the probe kernel, is what `program_struct_value.py` ran. Its
import list (487) and its export list (1,253) are the base module's exactly (`wasm-objdump`, both lists compared):
no new import, no new upcall, no export moved.

The port's plan (`wat-port plan`), base against patched: of the base's defns, all but five have byte-identical text
(`wide_num`, `k7tokey`, `kcanon_elt`, `wide_of`, `eqv_m`); six are appended at the end; the context text is the base's
with six stubs appended. A defn record names only its own span, so the other records stay valid.

### 4.4 Libraries and the language tests on the shipped pair

The patched tree's tests on the SHIPPED pair — the rows the kernel change turns green must be red here, every other
row green (`probes/prebuild-tests.log`; the same files from the base tree: `probes/base-tests.log`):

| test | patched tree, shipped pair | base tree |
|---|---|---|
| `struct_value_test.vs`, the five deftests that trap there cut | **43 passed, 44 failed** — every failure a defect row; the page writers' three assertions pass | (new file) |
| `vs test fixed_layout_struct_test` | 32 passed, 1 failed — the flipped row | pass |
| `vs test deftype_equals_test` | 4 passed, 3 failed | 3 passed, 1 failed (#39) |
| `vs test fixed_layout_deftype_test`, `struct_deftype_readers_test`, `type_word_test` | pass | — |
| `vs test composite_key_test`, `mm_g1_registry_atoms_test` | — | pass |
| `vs test merkle_eq_test`, `fin_u5_records_test`, `pkt_a6d_types_test` | **WALLED** | **WALLED**, the same message (§9 item 1) |
| the two flipped deftests of `merkle_eq_test.vs` and `fin_u5_records_test.vs`, copied form for form (`probes/flips.vs`) | 14 passed, 3 failed — exactly the three flipped rows | — |
| vs.net.walk's seven rows, through a copy of the namespace without `upload!` (`probes/walkrows.log`) | the two root refusals, the equal-key row and the control pass; the three rows beneath a holder fail (the defect) | `vs test net_walk_test`: **WALLED** (§9 item 1) |

### 4.5 Static gates

`python3 -I test/core-census/v3_layout.py --check` → `LAYOUT OK` (28 annotated lines; the new literal `32` at
`program_runtime.vs:86779` is annotated `EXTCID_SHA_OFF` and held by it). `scripts/check-extcid-consts` → OK.
Every edited `.vs` file reads as balanced forms.

### 4.6 Pre-existing reds, the same on both kernels — do not chase them at the build

`kernel_v3_hamt.py` (raises: `v3_layout` has no `REPO`; with that name fixed in a scratch copy its NODE … STRUCT rows
pass on both kernels and TRANSIENT raises a stale 4-argument call), `kernel_merkle_canon.py`,
`kernel_merkle_verify.py`, `kernel_input_commitment.py` (the same stale call), `kernel_v3_slot.py` (ALIGN: `KeyError
'DESC_SIZE'`; two rows assemble a deleted `program-runtime.wat`), `kernel_v3_vec.py` and `kernel_seal_image.py` 39 / 42
and `kernel_merkle_eq.py` 60 / 61 (rows that predate the pending vector seal and expect a root built under the defer
flag to be sealed). Green on both: `kernel_attestation.py`, `kernel_v3_wire.py` 4 / 4, `kernel_merkle_sorted.py`
22 / 22, `kernel_direct_seals.py`, `ks_flip_direct.py` 29 / 0, `ks_runtime_direct.py` 17 / 0, `ks_route_direct.py`
20 / 0.

---

## 5. What only the build can prove

1. **`core.vs prog-h-ident-key?`** — a corpus form runs only in a linked pair. *read* only. Its rows:
   `struct_value_test.vs` `an-instance-is-a-key-by-its-fields`, `a-key-built-apart-is-the-same-key`.
2. **The language end to end**: constructor → struct → holders → `=` / `hash` / `get` / sets / atoms / `diff-paths`.
   The 44 red assertions of `struct_value_test.vs` and the five cut deftests have never run green.
3. **The rebuilt kernel itself**: function order, indices and bytes differ from the probe's.
4. **The linked pair's own callers of the changed kernel functions** — the corpus and the other port modules call
   `struct_put`, `slot_store`, `eve_val_eq`, `tkr` through the link; the direct tests call them alone.
5. **The port's records**: that the re-encode changes exactly the context record, 5 defn records and adds 6.
6. **Concurrency of the on-demand seal**: two threads imaging one pending struct. Argued in §2.3, run by nothing.
7. **Wall-clock cost** (§2.2): only instruction counts are measured.
8. **vs.net.walk beneath a holder**, and `net_walk_test.vs` at all: that file is WALLED on this box at the base too
   (§9 item 1).
9. **The program runtime's struct arms under the keystream**: the kernel's are measured on and off; the program
   runtime's (plain loads and stores only, K1-lowered by the emitter) are measured off.
10. **The whole suite and the battery**: not run, by this round's rule.

---

## 6. The ONE kernel build — the change list this patch contributes

Frozen inputs from this patch (rule 22: nothing here needs a second build):

| input | what the build does with it | price (`toolchain/prices.tsv`) |
|---|---|---|
| kernel sources `sstruct.vs`, `eve.vs`, `attest.vs` | `KERNEL_KEYSTREAM=1 scripts/kernel-rebuild` in a fresh rebuild dir (`/home/user/lane-tools/kernel-build.sh`), then the census: `ks_lowered` exported | `kernel-rebuild` 1,236 s |
| — | `KERNEL_KEYSTREAM=1 bash scripts/kernel-module-build runtime` (the runtime leg, because the kernel was rebuilt; `runtime.vs` itself is unchanged) | no row |
| port `program_runtime.vs` | re-encode the port's records (`toolchain/kernel-census … k1 …` then `toolchain/kernel-records`): expect the context record `vs.kernel.wasm.program-runtime/module-form` (text + 259 B: six stubs), 5 changed defn records (`wide_num`, `k7tokey`, `kcanon_elt`, `wide_of`, `eqv_m`) and 6 new (`sst_p`, `sst_eq`, `wide_f64`, `wide_struct`, `sst_canon_ref`, `sst_canon`); `scripts/dsl-port-gate program-runtime` must read EMITTED | no row — unknown until run |
| corpus `core.vs` (`prog-h-ident-key?`) | harvest: `python3 toolchain/mint-records <work> <copy-of-records> --into-existing --serial src/vs/core.vs=…`, copy what changed, `records.py check` → `stale 0 · doubled 0` (procedure §1 step 5) | `mint-file` 234.5 s |
| libraries `tier.vs`, `merkle.vs`, `net/walk.vs` | nothing: compiled with each program | — |
| — | `records.py linkstream` → `toolchain/byform-link` (a probe pair, procedure §1 step 7: `/home/user/lane-tools/ctl-link.sh`) | 4 s + 347 s (`probe-pair` row: 360 s) |
| — | a landing adds `byform-land` and the copy of the nine files (procedure §3) | 435 s |

Order matters in one place: the corpus harvest and the port re-encode are done with the **shipped** pair before the
link; the kernel is rebuilt first so the link's template takes the new `kernel.wasm`.

Tests to run on the built pair, and what each must read:

| run | expect |
|---|---|
| `python3 -I test/core-census/kernel_struct_seal.py` | `KERNEL-STRUCT-SEAL: 13/13 PASS` |
| `python3 -I test/core-census/kernel_flags_ks.py` | `KERNEL-FLAGS-KS: 8/8 PASS` |
| `python3 -I test/core-census/program_struct_value.py <the port's K1 emit>` | `PROGRAM-STRUCT-VALUE: 4/4 PASS` |
| `vs test struct_value_test` | every deftest passes (17) |
| `vs test fixed_layout_struct_test` | pass (33 assertions), the flipped row included |
| `vs test merkle_eq_test`, `fin_u5_records_test` (session compile, §9 item 1) | pass, the flipped rows included |
| `vs test deftype_equals_test` | still FAILS: 6 passed, 1 failed — `(= (EqKey. 1 "a") (EqKey. 1 "b"))`, register #39 |
| `vs test fixed_layout_deftype_test`, `struct_deftype_readers_test`, `type_word_test`, `mm_g1_registry_atoms_test`, `composite_key_test` | pass, as before the build |
| `vs test pkt_a6d_types_test`, `net_walk_test` (session compile) | pass; the walk's new deftest included |
| `python3 -I test/ks-flip/ks_flip_direct.py <kernel>`, `test/ks-route/ks_route_direct.py <kernel>`, `test/core-census/kernel_attestation.py <kernel>` | 29 / 0, 20 / 0, pass — as on the committed kernel |
| `vs run probes/cost.vs` through `bench.sh` | the wall-clock cost of §2.2, beside the banked baseline |

Four of these files cannot compile on this box under the CLI's default compile, before the patch or after (§9
item 1): the build seat needs the session compile for them.

---

## 7. Overlap with the two later kernel changes (not designed here — only where they meet this patch)

Both will edit the same functions this patch edits. If they land in the same build, they rebase onto these commits.

**A block copier** (copy a block into a new block):

- `sstruct.vs:328 struct_set` is today's struct copier and shows the rule a copier must keep: a fresh header
  (`init_block_extcid`: INNER_OFFSET re-stamped to the new block, **SHA zero = pending**), then the body. A copier
  that copies the 256-byte header carries the source's digest onto the copy: right only if no field of the copy is
  ever written — and `ss_unsealed` (`sstruct.vs:296`) will trap the first field write into such a copy.
- `eve.vs:4256 _slot_image` / `:1538 _struct_p` decide "is this a struct, is it sealed" from the header (`_hdr_live`:
  INNER_OFFSET == the block's own offset); a copy with a stale INNER_OFFSET reads as not live and images by reference.
- `tally.vs:732 tl_edges` (struct arm `:859`), `:1151 tally_store`: a copied struct's reference fields are new holds.
- `program_runtime.vs:86817 sst_canon` is a second struct copier (the key canon): alloc, the two header words, every
  field. A generic copier could replace its body; its field-by-field form exists because a reference field's slot
  must be re-imaged (`slot_store`), never copied raw.
- `eve.vs:3654 eve_block_adopt`, `:3170 eve_block_image`, `:3121 _blk_payload`: the wire's copy path; a struct is
  refused there today (-1).

**A flat-chunk block kind** (rows of fixed-layout fields in one block):

- the image: `eve.vs:3946 _ser_walk` dispatches on the tag; the new kind needs an arm beside the struct's (`:3954`)
  and should reuse `_ser_struct`'s field rule (`:3911`) and the shape's digest as the row type's identity
  (`sstruct.vs:124 ss_shape_seal` already puts it in the shape record).
- the bits: `eve.vs:4377 _seq_tier1_bits` and the DBL rule for float64 fields (`_ser_struct`).
- pending or eager sealing: `eve.vs:1557 _struct_seal_pending` is the pattern; `_slot_image`'s gate at `:4283` tests
  "CID word 0 and an own header" — a new kind with CID word 0 lands in the same gate and must be told apart by tag.
- any atomic header word: through `ks_atomic_*` (§1.4), never raw.
- `eve_val_eq`: `eve.vs:4785 _veq_kind` numbers the kinds (4 is now a struct).
- the allocator: `alloc.vs:533 size_to_class` ends at 10,240 B; a chunk past it is a class-15 block, which
  `tier.vs:336` refuses to write and which no test here has put a sealed header on.
- the program runtime: `k7tb0` (`:9325`, the type byte 26 = a struct), `eqv_m` (`:23350`), `wide_of` (`:13535`),
  `k7tokey` (`:9879`), `kcanon_elt` (`:9940`) each need the new kind's arm; **new defns go after this patch's six, at
  the module's end, and import nothing new**, or every defn record of the port moves (THE FOLD).
- the corpus: `core.vs:19125 prog-h-ident-key?` (a new kind used as a key meets the same inline classifier,
  `jit_wasm.vs:13025`), `core.vs:17038 prog-h-shape-sig`.
- the wire: `tier.vs:239 -layout`, `merkle.vs:587 pages-value!`, `net/walk.vs:143 slot-positions` / `:184 kind-of`.
- the documents and the model: `docs/extcid-v3-format.md` §2.6 / §2.8, `test/core-census/v3_layout.py:264 layout`,
  `:300 child_image`.

---

## 8. Levers (not taken)

1. **A struct's reference slots written deferred**, so the constructor hashes nothing even for a reference field.
   Today `struct_put` of a ref field runs `slot_store`, which images the child at once: `Rec`'s build is 11,070
   instructions against `P`'s 822, nearly all of it the string field's image. Deferred, the child's image would be
   computed inside the struct's seal — only if a holder ever asks. Effect by the rows above: about -10,000
   instructions a construction with one string field; unknown in wall clock. Risk: every reader of a struct's ref
   slot must take a deferred slot (the seal walk already does: DEFER row).
2. **Promote the probe-kernel tools** (`tools/kdriver.sh`, `tools/ksplice.py`) into the tree: a kernel edit's functions
   executed in about 4.5 minutes (77 s driver + 9 s a function + the splice) instead of after a 1,236 s rebuild.
3. **`eve_val_eq` of a reference field without imaging** (§2.2 note ¹): compare a string field's bytes directly, as
   the program's `=` does.

---

## 9. Open items

1. **Four of the named test files are WALLED on this box, at the base tree too** — **measured here**
   (`probes/base-tests.log`, `probes/net_walk_test.walled.log`): `vs test merkle_eq_test`, `fin_u5_records_test` and
   `pkt_a6d_types_test` stop at `compile rc 75: macroexpand: the macro java.lang.Double/def-nan is not loaded`,
   `net_walk_test` at `… the macro eve.host/defcore is not loaded`. *read* (`analyzer.vs:9485`,
   `scripts/vs-wasm-leg:2028, 2205-2214`): a library namespace that defines and uses its own macro compiles only
   under THE SESSION compile (`VS_CLI_HOST=embed VS_CLI_COMPILE=session`), which runs under the C embedder
   `term/hosts/c/vs-embed` (procedure §1 step 1, "once per box") — not built on this box (only `vs-embed.c` and
   `build` are there). So two of the four flipped files, and the walk's new deftest, have not run as test files
   here; their changed rows ran as copies (§4.4). Building the embedder was not attempted.
2. **vs.net.walk throws on a freshly built vector root** — **measured here** on the shipped pair
   (`probes/walkprobe.log`, the two controls): `(walk-all ["station-string"])` → `walk: the image of block … hashes to
   ea2212b2…, its SHA is 0000…`. *read*: `walk-block!` and `value-key` read the root's SHA raw; a vector built
   linearly is PENDING (U1) until something images it, and `vs.merkle node-sha` (`merkle.vs:140`) seals a
   pending root first where the walk does not. Fix designed, not built (outside this assignment, and its own test
   file cannot run here): an `own-sha` helper in walk.vs that, on a zero SHA, calls `vs.core/rt-child-image` on the
   block and reads again — `node-sha`'s three lines.
3. **Register #39**: a declared `equals` / `hashCode` is still not consulted by `=` inside the runtime, nor by a
   holder's hash. `deftype_equals_test.vs` pins it (still red).
4. **A struct's wire form** (§2.6): not built; the three writers refuse.
5. **`hm_check_canonical`** (*read* `hamt.vs`, `_cc_seal` / `_cc_coll`) still answers CANON_LAYOUT (15) for a tree
   holding a struct. Unchanged; it matters only once a struct can cross the wire.
6. **A deftype with more than 155 un-hinted fields cannot be constructed** (§1.5 item 5): `struct_alloc` → -1.
   Unchanged, measured.
7. **`=` / `hash` disagree for ±0.0** in a float64 field exactly as they do for a Double in a vector (§1.1): `=` true,
   hashes apart. An existing rule, kept; a map key is unaffected (the key canon makes -0.0 into 0.0).
8. **`eve.vs _rb_note`** (about line 472) uses a raw `atomic-rmw-or`; whether its word lies inside a block's
   keystream span was *read*, not measured.
9. **Stale direct tests** (§4.6) and the stale `kernel-provenance.json` / `.vs-test-receipt.json` (§1.5): reported,
   not touched.
10. **A map-represented deftype** (one with a `^:mutable` field) still compares by identity — its cell is state.
    Unchanged, now written in `docs/semantics.md`.
11. **Unifying the layout identity with Eve's** (`eve.flat.sister`'s FNV-1a layout fingerprint, *read* at the pin)
    would be a third declared digest move; not proposed here.

---

## 10. Files in this directory

- `patches/0001…0006-*.patch` — the six commits (`git am` onto `77ebaa7a8`).
- `probes/` — every probe's source and log named above. Re-derivation: `eq eq2 dbl atom wire key keyops kprobe ksbits
  ksattest walkprobe walkrows`. Baselines and results: `kernel_struct_seal.{committed,probe}.log`,
  `kernel_flags_ks.{on-950b8a43,trial-probe,on-probe}.log`, `program_struct_value.{base,probe}.log`,
  `regress.{sh,committed.summary,probe.summary}`, `portgate.log`, `prbase.log`, `prebuild-tests.{sh,log}`, `cut.py`,
  `base-tests.{sh,log}`, `flips.{vs,log}`, `net_walk_test.walled.log`, `cost.{vs,log}`, `fuel.py`,
  `fuel-{committed,probe}.log`, `c15.{py,log}`.
- `tools/` — the probe kernel's instrument: `kdriver.sh`, `ksplice.py`, `run2.sh`, `run2.log`, `nulltest.sh`,
  `nulltest2.log`.

## Log

- Nov 15 11:49 PM ET — started; `eq.vs` re-run on fresh state: byte-identical answers to phase 1.
- 11:54 PM – 12:20 AM — probes `eq2 dbl atom wire key keyops kprobe`; the tables of §1.
- 12:20 – 12:35 AM — read every site; design; first draft of the patch (five commits); `kernel_struct_seal.py` red
  baseline 1 / 13; the keystream FLAGS defect measured (`ksbits`, `ksattest`).
- 12:35 – 12:54 AM — the probe kernel: first transpile, splice tool, trial probe 13 / 13; `kernel_flags_ks.py`
  written (trial probe: STRUCT fails with the keystream on — my raw atomics); final transpile, final probe 13 / 13
  and 8 / 8; port gate EMITTED; `program_struct_value.py` 4 / 4.
- 12:54 – 1:12 AM — regression of the 15 direct tests on both kernels; the base program runtime assembled, red
  baseline 1 / 4; fuel costs; the null test (identical); the walk probes; commits rebuilt as six units.
- 1:12 – 1:25 AM — the pre-build baseline of the language tests on the shipped pair, patched and base trees (four
  files walled on this box in both); the nil reference field pinned in `kernel_struct_seal.py` (13 / 13 again);
  patches exported and checked against HEAD's tree; these notes.
