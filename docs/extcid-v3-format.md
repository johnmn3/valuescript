# ExtCID v3 — the block header format (normative)

The layout of every block's header in the slab: the 256-byte own header and the 64-byte slot a parent holds for each
child. The kernel's constants are `src/vs/kernel/wasm/extcid.vs` (invariant A below); `scripts/check-extcid-consts`
holds every other copy to them, and `test/core-census/v3_layout.py --check` holds the kernel's table to this file.
Where the text below says _the policy evaluator_, it means whatever checks a write against a spec before a broker
stores it (a host that stores writes without a policy reads none of the attested fields).

## 2. The format

Two things share the name ExtCID. The **own header** is the first 256 bytes of every block in the slab. The **slot**
is the 64-byte copy of a child's core that a parent holds for each child it references. This file is the reference.

### 2.1 The core — 64 bytes, the first 64 of every own header and the whole of every slot

| bytes  | field        | own header                                            | slot                                                      |
| ------ | ------------ | ----------------------------------------------------- | --------------------------------------------------------- |
| 0..15  | PAGE_CID     | the block's 16-byte type-CID (invariant B, unchanged) | the child's region page-CID (`_slot_page_cid`, unchanged) |
| 16..21 | INNER_OFFSET | the block's own absolute offset (unchanged)           | the child's absolute block offset (unchanged)             |
| 22     | VERSION      | 3                                                     | 3                                                         |
| 23     | reserved     | 0                                                     | 0                                                         |
| 24..27 | FLAGS        | u32, §2.3                                             | u32: ACTIVE, the child's seal-equality bits; nothing else |
| 28..31 | reserved     | 0                                                     | 0                                                         |
| 32..63 | SHA-256      | the block's digest (§2.6)                             | the child's digest; zero while deferred                   |

A slot is the child's core with bytes 0..15 replaced by the page-CID and FLAGS reduced to ACTIVE plus the seal-equality
bits. Nothing of the child's extension is ever copied into a slot: a slot has no descriptor band.

### 2.2 The extension — own header bytes 64..255, meaningful only when FLAGS.EXT is set

| bytes    | field            | size | meaning                                                                                                                                                                                             | HAS bit          |
| -------- | ---------------- | ---- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------- |
| 64..79   | EPOCH            | 16   | the atom's epoch at the write that sealed this block: a record's birth epoch; a root's transition epoch (= previous root's EPOCH + 1; genesis = 1). Little-endian u128; writers use the low 8 bytes | HAS_EPOCH        |
| 80..111  | SPEC_ID          | 32   | the 32-byte id of the policy the write was checked under                                                                                                                                            | HAS_SPEC_ID      |
| 112..143 | GROUP_ROOT       | 32   | the SHA-256 (block digest) of the group record the write was checked against                                                                                                                        | HAS_GROUP        |
| 144..175 | PRINCIPAL_COMMIT | 32   | a 32-byte commitment to the writer, as far as the write's policy lets the writer be known                                                                                                           | HAS_PRINCIPAL    |
| 176..191 | EVALUATOR        | 16   | the first 16 bytes of the checker's release hash                                                                                                                                                    | with HAS_SPEC_ID |
| 192..223 | PREV_ROOT        | 32   | on an atom root: the digest of the root this transition replaced (`old_key`); zero at genesis                                                                                                       | HAS_PREV         |
| 224..255 | spare            | 32   | zero. Every objective's field is placed (§3); this is the only band without a field, declared so here, not "reserved for later"                                                                     | —                |

On blocks without EXT (every interior HAMT and vector node, every scalar block, every value that is not a record or an
atom root) bytes 64..255 are zero and are not read.

### 2.3 FLAGS — u32 at 24..27

| bit    | value             | name                    | meaning                                                                                                                                              |
| ------ | ----------------- | ----------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0      | 1                 | ACTIVE                  | as today                                                                                                                                             |
| 1      | 2                 | HAS_EPOCH               | VSv1's meaning restored (v2 used this bit for EMBEDDED; the embedded form is retired and no v3 reader may interpret bit 1 as anything but HAS_EPOCH) |
| 2      | 4                 | HAS_SPEC_ID             |                                                                                                                                                      |
| 3      | 8                 | HAS_PREV                | VSv1's HAS_MERKLE position; the band keeps its role as the root's one 32-byte link                                                                   |
| 4      | 16                | HAS_GROUP               |                                                                                                                                                      |
| 5      | 32                | HAS_PRINCIPAL           |                                                                                                                                                      |
| 6..9   | 64, 128, 256, 512 | DBL, IDENT, ALIAS, XREP | MD-1's seal-equality bits, values unchanged                                                                                                          |
| 10     | 1024              | EXT                     | the extension band is meaningful (records and atom roots)                                                                                            |
| 11     | 2048              | ATTESTED                | own header bytes 64..191 are part of this block's digest (records)                                                                                   |
| 12..31 | 0                 | —                       | must be zero                                                                                                                                         |

A v2 header (VERSION 2 at byte 32) is refused by every v3 reader; there is no in-place migration, as there was none from
C.1 to C.2 (layout doc §"Migration").

### 2.4 Invariants

- **A. One source of truth.** Every constant of this layout is defined once, in `src/vs/kernel/wasm/extcid.vs`, and
  referenced by name. No module keeps its own copy of a width or an offset. If the kernel splice cannot share a global across modules, the per-module names are kept byte-equal by
  `scripts/check-extcid-consts` (on every commit) — never a second value.
- **B. Type-CID in the own header's 0..15** — unchanged.
- **C. The body starts at 256** for every ExtCID-headed block — collections, records, atom roots: every block whose own
  header is the §2.1 core plus the extension. Flat value blocks (J) have no ExtCID header; their payload starts at 16.
- **D. Child pointer size is 64** (hamt.vs invariant E restated). A slot occupies bytes 0..63 of its position and nothing
  past it; the next slot begins at +64.
- **E. The seal image of a slot is its SHA (32 bytes).** Its head (0..31) is never hashed. The parent's digest binds the
  child through those 32 bytes alone.
- **F. A block's own header is outside its digest, except the attested band.** When ATTESTED is set, bytes 64..191 are
  fed to the digest after the payload (§2.6). PREV_ROOT (192..223) is never in a digest.
- **G. EXT only on records and atom roots.** A record is a block the writer's policy names as one; an atom root is the
  block the atom's slot references. An interior node, a scalar, a group entry's value, never. This is what keeps structural sharing intact: a value's identity never depends on when or by
  whom a _different_ block was written.
- **H. Records are ATTESTED; roots are not.** A record's digest includes who, when and under which spec it was written
  (a message is a self-attesting block; two equal texts written in two epochs are two messages). A root's digest is the
  pure identity of the state (`=` by seal holds across epochs; `old_key`/`new_key` are value digests); its transition
  facts are checked by the policy evaluator against the root's header.
- **I. No writer, no field.** Every extension field has exactly one writer in the kernel (§2.5) and is read by the policy evaluator.
  A field no path writes is not kept "for later".
- **J. Scalars are blocks, integers included; collections hold blocks, never values.** A slot's address band holds an
  address and nothing else (R9). A scalar is a flat value block of its kind: the kernel's existing box_i32 / FLOAT64 /
  NIL / BOOL blocks, a string block, an interned keyword block — a 16-byte type-CID followed by the payload, with no
  ExtCID header and no SHA band of its own. Its identity is the SHA-256 of its bytes, which the parent's slot carries at
  32 (the slot image's flat tier), so equality, the map-key canon and the pruned diff treat a scalar exactly as a headed
  block. A program's static literal is such a block, owned by the program and never asked of the allocator. The 256-byte
  own header belongs to ExtCID-headed blocks only (C).
  **G against J.** A record value that is a scalar is a flat value block under J: no ExtCID header, so no EXT, no
  attestation band and no record header. The new root's own header binds the transition (EPOCH, SPEC_ID, EVALUATOR,
  PREV_ROOT). A record header is checked only on a value that is a map or a vector.
- **K. The vector's stream state lives in the tail record in every mode** — `WHERE THE STREAM STATE LIVES` (eve.vs:1963)
  with `cap*64`; the own header's 64..255 of a vector node is zero (G).
- **L. A wire page is a value page.** A client or a dialect posts pages it built for the post, holding exactly the
  blocks the posted root reaches that the receiver does not hold (deferred to by digest otherwise), with
  addresses rewritten and digests unchanged. A page of the program's own memory is never posted or served: it
  carries whatever the program held. The policy evaluator refuses a posted page set that holds a block the new root does
  not reach; the auditor checks that every block in the store is reachable from a stored
  root and that no secret of the run appears in it.
  **As built**: a wire page is a value page _built by digest_. `vs.tier/write-pages` writes exactly the blocks the
  write adds — those the posted root reaches that the receiver does not hold; a held block is deferred to by its digest —
  each address rewritten to its place in the written page, every digest unchanged. A client posts only the writer's
  pages, and a broker serves only the pages it stored from posts. The policy evaluator refuses a posted page that holds a
  live block the new root does not reach. An auditor over the stored pages
  checks three things: every page a reachable slot names is present for every stored root; every live block in the
  store is reachable from a stored root; no secret of the writer (keys, seeds, plaintexts) appears in a stored page.
  A client that posts its own heap pages instead leaks whatever its heap held, which is why L is an invariant.

### 2.5 Field by field — the VSv1 field, its v3 occupant, writer and readers

| VSv1 field (v2 offset)                  | v3                                         | writer                                                                    | readers                                                                                           | in the digest         |
| --------------------------------------- | ------------------------------------------ | ------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- | --------------------- |
| PAGE_CID (0)                            | PAGE_CID (0)                               | collection init (own); `_slot_page_cid` (slot)                            | `eve_slot_resolve`, the page table                                                                | no                    |
| INNER_OFFSET (16)                       | INNER_OFFSET (16)                          | the block builder; `slot_store`                                           | every deref; the retire walk (`retire.vs` address-only diff)                                      | no                    |
| VERSION (32, 8 B)                       | VERSION (22, 1 B) = 3                      | the block builder                                                         | `eve_ser_is_extcid_headed`, every slot guard                                                      | no                    |
| FLAGS (40, 8 B)                         | FLAGS (24, 4 B)                            | the builder (ACTIVE), the seal (seal-equality bits, EXT, ATTESTED, HAS_*) | `eve_seal_eq`, `eve_val_eq`, kmap canon, the policy evaluator                                     | no                    |
| EPOCH (48)                              | EPOCH (64)                                 | `seal_block_attested` (records), `root_stamp` (roots)                     | the policy evaluator: the replay window (old+1)                                                   | records yes, roots no |
| SPEC_ID (64, 16 B)                      | SPEC_ID (80, 32 B) + EVALUATOR (176, 16 B) | same                                                                      | the policy evaluator: C3 (a write is valid only under the exact spec and evaluator release)       | records yes, roots no |
| SHA-256 (80)                            | SHA-256 (32)                               | `seal_block`                                                              | everything: identity, `=`, the pruned diff, the map-key canon, CAS keys                           | it _is_ the digest    |
| POSEIDON (112, 48 B)                    | retired                                    | —                                                                         | its only reader was the circuit; its purpose, a digest of the payload, is SHA's                   | —                     |
| MERKLE_ROOT (160)                       | PREV_ROOT (192)                            | `root_stamp`                                                              | the policy evaluator: the chain (`prev == old_key`); history in-band                              | no                    |
| GROUP_ROOT (192)                        | GROUP_ROOT (112)                           | `seal_block_attested`                                                     | the policy evaluator: which group record the write was checked against; a record's reader         | yes                   |
| PRINCIPAL_COMMIT (224)                  | PRINCIPAL_COMMIT (144)                     | `seal_block_attested`                                                     | the policy evaluator: the writer's commitment                                                     | yes                   |
| the embedded value (112..255 of a slot) | retired (R2)                               | —                                                                         | vec-nth, core_get, kmap canon, type-introspection, variadic rest lists → all read the child block | —                     |
| the vector stream state (own 144..251)  | the tail record                            | `_vec_leaf_hash0/1`, `vec_leaf_state_copy`                                | the same                                                                                          | no                    |

Labels: a group record is a block, so GROUP_ROOT needs no new domain-separation label (it is a block digest).

### 2.6 The digest (v3)

For a block with payload `P` (type tag at 256 through the end of the sealed payload) whose slots are `s_1..s_n`:

```
image(B)   = [tag][payload with each slot s_i replaced by SHA(s_i), 32 bytes][deferred slot: its image computed on demand, as today]
digest(B)  = SHA-256( image(B) )                                   when ATTESTED is clear
digest(B)  = SHA-256( image(B) ‖ hdr[64..191] )                     when ATTESTED is set
```

`hdr[64..191]` is EPOCH ‖ SPEC_ID ‖ GROUP_ROOT ‖ PRINCIPAL_COMMIT ‖ EVALUATOR, 128 bytes, in header order. The vector
stream (K) keeps its chaining state over slot images exactly as `_vec_leaf_hash0/1` do today, over 32-byte images.
The seal-equality bits are computed as MD-1 computes them and stay outside the image.

**Every digest in the system changed once, at v3's landing** (the v2 image hashed a child's EPOCH and
SPEC_ID bands, 32 zero bytes, before its SHA; v3 hashes the SHA alone). The golden digests in the tests were re-minted then,
once, and are never re-minted again. The _rules_ those tests check (two processes agree; three build orders agree; the diff reads ≤ depth+1 nodes) are unchanged
and must still hold (§2.8).

### 2.7 Retired by v3

Names added to `.vs-retired-surfaces` in the commit that deletes them (never brought back):

- kernel: `EVE_EXTCID_FLAG_EMBEDDED`, `CORE_EMBED_OFF`, `CORE_EMBED_VLEN_CAP`, `core_stage_embedded`, the vec-conj
  "embedded path", `AEGIS_SEAL`, `aegis_seal_mode`, `aegis_seal_mode_get`, `_slot_descriptor`, `_ser_seal`'s Poseidon
  absorb, `hm_sidecar_root`, `hm_sidecar_root_to`, `EVE_EXTCID_POSEIDON_OFF/SIZE`, `EVE_EXTCID_MERKLE_OFF`,
  `VEC_LH_ST`, the v2 offsets (`EVE_EXTCID_SHA256_OFF 80` …).

### 2.8 Merkle equality — the standing requirement

The digest in every header is not a policy field. It is the identity by which every value in VS is equal to another,
across build orders, representations, processes, dialects and hosts, and by which a diff reads only what changed. This
buildout moves the digest (§2.6), the slot, the scalar tier and the wire; none of that may weaken what the digest
already guarantees, and the new surfaces must give the same guarantee. The invariants, each with the tests that prove it and the
rows the newer surfaces add:

|    | invariant                                                                                                                                                                                                                                                                                                   | the tests                                                                                                                                                                                                         | the newer surfaces' rows                                                                                                                                                                                                                                                                          |
| -- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| M1 | **Build-order and representation independence.** Two values that are `=` have equal root digests however they were built: three insertion orders, transient then persistent, a vector through its trie or its list, a map through assoc or into                                                             | `kernel_merkle_canon.py` (three build orders), `merkle_eq_test.vs` 76/76, `kernel_merkle_eq.py` (BITS / SEAL / C4 / EQV), `canon_values.vs`, `canon_keys.vs`, `cross_representation_eq.vs`, `eqtime_transient.vs` | —                                                                                                                                                                                                                                                                                                 |
| M2 | **No collision by construction.** Equal digests mean `=`: the image covers everything that determines the value — each slot by its SHA, a flat value by its bytes, an attested record by its band (§2.6); what byte-equality cannot decide, the four seal-equality bits say (DBL, IDENT, ALIAS, XREP, MD-1) | `kernel_seal_image.py` 65/65, `kernel_merkle_eq.py`, `kernel_input_commitment.py` 22/22                                                                                                                           | attested records: `attestation_test.vs` (a flipped band byte changes the digest; two equal texts in two epochs are not `=`; a stamped root `=` its unstamped twin)                                                                                                                                |
| M3 | **Sorted collections are never seal-decided** (D-MD-4): their `=` walks the entries                                                                                                                                                                                                                         | `merkle_sorted_test.vs`, `kernel_merkle_sorted.py` 45/45                                                                                                                                                          | —                                                                                                                                                                                                                                                                                                 |
| M4 | **The pruned diff is exact.** The diff of two trees reads only the changed paths, never a path whose digests agree, and reports every path `=` would                                                                                                                                                        | `merkle_diff_test.vs` (3,145 after M1), `diff-stats` 100k 1-key → 4 nodes                                                                                                                                         | a policy's changed-keys check rides it (`diff-paths`)                                                                                                                                                                                                                                             |
| M5 | **Caches and deferral are invisible to identity.** A deferred slot, the vector's digest-stream record, a re-seal, an interned keyword, a cached box: none changes a digest                                                                                                                                  | `exp2_stream.py` SAME, DEFER rows of `kernel_v3_slot.py`, `exp2_bands.py`                                                                                                                                         | no digest changes under per-form compile scopes                                                                                                                                                                                                                                                   |
| M6 | **Across the wire, the store and every host.** A value written by one process or dialect, posted as pages, adopted and resolved by another, has the same root digest and is `=`; the two sealers (the kernel's and eve's `.cljc`) agree on every block, records included                                    | `exp4_bands.sh`, `kernel_v3_wire.py` WIRE-EQ, the `KERNEL->EVE` / `CROSS` rows                                                                                                                                    | the page writer: addresses rewritten, every digest unchanged (`WRITER-EQ`: the posted root's digest equals the client's, the adopted value `=` the original); a store: a stored root's digest equals the posted root's, read back in another process (`STORE-EQ`); the chain walks by digest only |
| M7 | **The map-key canon is the digest.** A collection as a key or a member is found by its digest under every representation (`[4][sha]`, kmap `tkr`)                                                                                                                                                           | `canon_keys.vs` (`(get {(subvec v 50 90) :hit} (vec (range 50 90)))` → `:hit`), the kernel battery's `canon`, `map-values`, `set-image`, `string-image`                                                           | —                                                                                                                                                                                                                                                                                                 |

**The rule.** A change that moves a digest for any reason but §2.6's one re-mint is a defect, and a new surface that
carries a value adds its `-EQ` row in the change that adds the surface.

## 3. U2.2 ledger entries — slab struct layout, seqkind, the persistent scratch (2026-11-07)

_Home (PLAN §8.2 LV-7, settled by lookup + scope check, L-TOOL): U2.2-CHANGES §1e names "eve FORMAT.md", which
matches no file. The candidates were `eve/doc/unification/FORMAT-DECISIONS.md` and this file. FORMAT-DECISIONS.md
is the authority for **Eve's on-disk file format** (the coop `.slab`/`.root` files, flat-collection tags, eve-deftype
type ids); it records no sstruct field codes, no seqkind kinds and no VS slab block layout, so its scope does not
cover slab struct layout. The entries below are VS slab-format facts, so they live here, in the VS block format's
normative ledger._

- **sstruct field code 5 = a 64-bit integer (i64) field**: size 8, align 7 (`-leg-size(5)` = 8 is part of the
  contract; the typed-literal door refuses field codes 1 (int32) and 3 (boolean) in U2.2, code 5 is the widening
  arm). The int64 store is checked (`num-long` semantics: throws on out-of-range and on fractional values).
- **seqkind kind 4 = tuple; kind 5 = line view** — fixed for every consumer (`seqkind`, `seqn`, `seqat`, `cnt`,
  `pitems`, `eqv_m`, `coll_hash`, `hc_kind`, `wide_of`, `kcanon`→promote). The tuple test is the one row both
  `seqkind` and `prog-h-tuple?` call.
- **The tuple body is a struct block layout from +256**: tag 26 at +256, **flags byte at +257** — `0x80|n` uniform
  (test 0x80 first, n ≤ 127), `0x40` typed, `0` a plain struct. The tuple test reads +257.
- **The persistent-scratch run header** (F5's `vs.ThreadUnsafePscr` runs, rule 12's per-thread scratch in eve
  shape): `'FRGN'` at +0 (1313296966), the run count at +4, `'PSCR'` at +8 (1380143952). A run not in exactly
  this shape is not a run the backstop and the tally agree on.
- **The line-view typekey is a slab struct, not a frame**: the view is a struct of the type-byte 26 genus with its
  own shape (LV-0 decided, `valuescript@ebbdac9e7:bench/runs-2026-11-06/u2/u2.2-plan/LV0-DECISION.md`); the census's typekey-frame
  assumption (type-byte −1) is superseded. seqkind kind 5 stands.
