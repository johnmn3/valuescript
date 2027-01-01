;; eve.vs — Eve type-def registry + bootstrap, and the kernel-wide
;; block helpers (type tags, ExtCID init, seal_block, the eve-form
;; serializer, method/protocol registries).
;;
;; Type-def registry:
;;
;;   1. Pins a placeholder META_TYPE_CID constant (two i64 halves).
;;      The canonical value would be SHA-256(canonical META_TYPE bytes)
;;      truncated to 128 bits; that is not computed, so the constant
;;      is an obviously-bogus pattern that makes any accidental
;;      shipped-as-real value visible.
;;
;;   2. Declares TYPE_DEF_REGISTRY_ATOM at a fixed slab-header $data
;;      offset (EVE_REGISTRY_ATOM_OFF = 192). Matches alloc.vs's
;;      header-offset pattern (REGION_CTR_OFF=0, CUR_PAGE_OFF=64,
;;      PAGE_CID_CTR_OFF=128). A mutable wasm global would also work
;;      but `atomic-store` to a fixed slab slot keeps the runtime
;;      state observable under the same memory model as the page
;;      table — cross-thread readers get a coherent registry-atom
;;      reference via atomic-load from that slot.
;;
;;   3. Defines the type-def block shape (the eve type system's):
;;
;;        off   0..15   type_cid       16 B — = META_TYPE_CID for all
;;                                             type-def blocks (they
;;                                             are themselves instances
;;                                             of the META_TYPE type).
;;        off  16..31   base_type_cid  16 B — parent / base type-CID.
;;                                             For built-in primitives
;;                                             this is META_TYPE_CID
;;                                             (self-describing root);
;;                                             for Vec<T> etc. this is
;;                                             the parametric base's
;;                                             type-CID.
;;        off  32..287  shape_root    256 B — reserved band for the fields
;;                                             HAMT root. Zero
;;                                             for primitives (empty
;;                                             field set).
;;        off 288..543  meta          256 B — reserved band for the optional
;;                                             metadata HAMT. Zero for
;;                                             built-ins.
;;        off 544..551  vtable_root + frozen_flag (two i32).
;;
;;      Total = 552 B (TYPE_DEF_BLOCK_SIZE), class 7 (576 B).
;;
;;   4. eve_bootstrap() creates the registry HAMT, registers the
;;      built-in primitives (nil, bool, the scalars and the
;;      parametric-base collections — one eve_register_primitive call
;;      each) and installs the registry atom.
;;
;; Core exports:
;;
;;   eve_type_def_size()                         → i32   (= 552)
;;   eve_build_type_def(out_block_off,
;;                      base_type_cid_off)       → void
;;   eve_type_cid_of(block_off)                  → type_cid_ptr (= block_off)
;;   eve_bootstrap()                             → ok? (1 on success, 0 on fail)
;;
;; Properties these hold (a gate-test plan):
;;
;;   1. eve_type_def_size returns exactly TYPE_DEF_BLOCK_SIZE.
;;   2. eve_build_type_def(out, base_cid_off):
;;      - Pre-fill `out` with 0xCD so we can see writes.
;;      - Place 16 known bytes at base_cid_off.
;;      - After the call:
;;        * data[out .. out+16]   == META_TYPE_CID bytes (placeholder
;;          expected: the two i64 constants declared here, LE).
;;        * data[out+16 .. out+32] == the 16 B from base_cid_off.
;;        * data[out+32 .. out+288]  == zero (256 B).
;;        * data[out+288 .. out+544] == zero (256 B).
;;   3. eve_type_cid_of(block_off) returns block_off (tautology that
;;      documents the invariant: type-CID = first 16 B of any block).
;;   4. eve_bootstrap() returns 1; atomic-load at EVE_REGISTRY_ATOM_OFF
;;      yields a non-zero atom_off; atom_read_epoch of that offset
;;      is 0; atom_deref of that offset into a scratch-free destination
;;      succeeds (returns 1).
;;
;; Invariant A reminder: all memory access in this module uses
;; `:memory data`; no `env/scratch` import anywhere.
;;
;; THE ExtCID v3 LAYOUT (aegis/docs/extcid-v3/FORMAT.md; every constant is extcid.vs's, referenced by name).
;; The OWN HEADER is the first EXTCID_OWN bytes of every block: its CORE (bytes 0..63 — the type-CID, INNER_OFFSET,
;; VERSION 3, FLAGS, the SHA-256 at EXTCID_SHA_OFF) and its EXTENSION (64..255, meaningful only under FLAGS.EXT: a
;; record's attested band, a root's stamp — attest.vs writes them). A SLOT is the EXTCID_CORE-byte copy of a child's
;; core a parent holds: the child's page-CID, INNER_OFFSET, VERSION, FLAGS (ACTIVE and the child's seal-equality
;; bits), the child's 32-byte image (slot_store). There is one seal: seal_block, the SHA-256 of the block's image
;; (each slot imaged as its 32-byte SHA), with the attested band after it when FLAGS.ATTESTED is set.
;; THE PAGE_CID MAPPING. Kernel blocks are addressed by ABSOLUTE slab offset
;; = region base + in-region offset (region base = 65536 + floor((off -
;; 65536) / 1 MB) * 1 MB). A slot's INNER_OFFSET keeps the absolute
;; offset — every kernel reader resolves it so — and its PAGE_CID names the
;; region: the 16-byte PAGE_CID of the region's page header v2 (alloc.vs,
;; region base + 4). A block's OWN header keeps its type-CID at 0..15
;; (invariant B). Details at the block-header helpers, seal_block, the vec
;; leaf digest and slot_store below.

(ns vs.kernel.wasm.eve {:vs/lang true})

(def body
  '[
     ;; ============================================================
     ;; META_TYPE_CID — placeholder pinned constant.
     ;;
     ;; Canonical derivation (not done): META_TYPE's canonical bytes
     ;; encode a self-describing type whose base_type_cid points at
     ;; itself — the only base case in the system. The real value would
     ;; be `SHA-256(canonical_meta_type_bytes) | truncate-128`, as
     ;; eve_compute_primitive_type_cid derives primitive type-CIDs;
     ;; replacing the two placeholder halves below with that digest's
     ;; halves would make META_TYPE_CID canonical.
     ;;
     ;; Layout in memory (little-endian, i64 pair):
     ;;   bytes 0..7  = META_TYPE_CID_LO
     ;;   bytes 8..15 = META_TYPE_CID_HI
     ;;
     ;; Placeholder pattern 0xAAAA… / 0xBBBB… — deliberately bogus so
     ;; any accidental shipped-as-real value is visible at a glance.
     ;; ============================================================

     ;; NOTE: placeholder halves, not the SHA-256-truncate-128 halves
     ;; of canonical META_TYPE bytes.
     ;;
     ;; -6148914691236517206N == 0xAAAAAAAAAAAAAAAA as signed i64.
     ;; -4919131752989213765N == 0xBBBBBBBBBBBBBBBB as signed i64.
     ;; i64 globals require the :- :i64 type annotation and N suffix —
     ;; see xxhash.vs PRIME64_* for the same pattern.
     (wasm/global META_TYPE_CID_LO :- :i64 -6148914691236517206N)
     (wasm/global META_TYPE_CID_HI :- :i64 -4919131752989213765N)

     ;; ============================================================
     ;; BOOL value-block CIDs — pinned singleton constants.
     ;;
     ;; Used by the runtime comparisons. Per the eve type system's
     ;; bootstrap built-ins, BOOL_TRUE and BOOL_FALSE are two
     ;; DISTINCT singletons with empty payload — a BOOL value block is
     ;; just its 16-byte type-CID at off 0, no payload. A comparison op
     ;; (runtime_lt/gt/le/ge/eq/not_eq) returns one of these two
     ;; singleton blocks; the predicate selects which CID is stamped.
     ;;
     ;; A value-block CID hashes the value's canonical bytes (not the
     ;; "bool" type name), so it differs from the bool TYPE-CID that
     ;; eve_compute_primitive_type_cid("bool") yields — which is exactly
     ;; why runtime.vs cannot ground these by mirroring an operand or
     ;; recomputing a type-CID. The
     ;; kernel pins them here as constants so runtime.vs can read a real
     ;; 16-byte value-block CID cheaply via eve_bool_cid, with NO scratch
     ;; / string staging on the runtime side (Invariant A).
     ;;
     ;; Canonical derivation (not done, same status as META_TYPE_CID):
     ;; the real value-block CID would be SHA-256(canonical BOOL_TRUE/
     ;; _FALSE value bytes) | truncate-128, from a value-CID
     ;; canonicalisation pipeline that does not exist. These
     ;; are obviously-bogus pinned patterns so any accidental
     ;; shipped-as-real value is visible at a glance, as with the
     ;; META_TYPE_CID placeholder:
     ;;   -8608480567731124088N == 0x8888888888888888 as signed i64.
     ;;   -7378697629483820647N == 0x9999999999999999 as signed i64.
     ;;   -6076574518398440533N == 0xABABABABABABABAB as signed i64.
     ;;   -4268070197446523708N == 0xC4C4C4C4C4C4C4C4 as signed i64.
     ;; The two singletons MUST be distinct (true ≠ false as content),
     ;; so each gets its own LO/HI pair.
     (wasm/global BOOL_FALSE_CID_LO :- :i64 -8608480567731124088N)
     (wasm/global BOOL_FALSE_CID_HI :- :i64 -7378697629483820647N)
     (wasm/global BOOL_TRUE_CID_LO  :- :i64 -6076574518398440533N)
     (wasm/global BOOL_TRUE_CID_HI  :- :i64 -4268070197446523708N)

     ;; ============================================================
     ;; INT32 type-CID — pinned constant.
     ;;
     ;; Used by the runtime collection readers. The
     ;; arithmetic ops mirror an *operand's* own INT32 type-CID into
     ;; the result block — they always have an
     ;; INT32 operand to copy from. The reader `runtime_count`,
     ;; by contrast, manufactures a fresh i32 from a kernel `*_count`
     ;; with NO INT32 operand in hand to mirror — so it needs a clean
     ;; kernel source for the 16-byte INT32 type-CID, exactly as the
     ;; comparisons need eve_bool_cid for the BOOL CID. This pins it
     ;; and exposes eve_int32_cid(out_cid_off) to stamp it.
     ;;
     ;; Unlike BOOL (two distinct value singletons), INT32 is a single
     ;; primitive TYPE-CID stamped on every INT32 block regardless of
     ;; the i32 payload — so one LO/HI pair, no per-value variants.
     ;;
     ;; Canonical derivation (not done, same status as META_TYPE_CID /
     ;; BOOL_*_CID): the real INT32 type-CID would be SHA-256(canonical
     ;; "int32" type bytes) | truncate-128. Until a value-CID
     ;; canonicalisation pipeline exists, an obviously-bogus pinned
     ;; pattern so any accidental shipped-as-real value is visible:
     ;;   -3399988123389603631N == 0xD0D0D0D0D0D0D0D1 as signed i64.
     ;;   -3110627571200329453N == 0xD4D4D4B46E117913 as signed i64.
     (wasm/global INT32_TYPE_CID_LO :- :i64 -3399988123389603631N)
     (wasm/global INT32_TYPE_CID_HI :- :i64 -3110627571200329453N)

     ;; ============================================================
     ;; NIL value-block CID — pinned constant.
     ;;
     ;; Used by the value-return ABI. The
     ;; offset-returning collection readers (vec_nth_off, and the
     ;; list_first_off / hm_get_off fan-out) must return SOMETHING on a
     ;; miss — an out-of-bounds index, a key not present. That is a NIL
     ;; value-block singleton, exactly
     ;; analogous to the BOOL_TRUE/_FALSE singletons: a 16-byte block
     ;; that is just its type-CID at off 0 with EMPTY payload.
     ;;
     ;; Like BOOL, NIL is a singleton VALUE (Clojure `nil`), so its CID
     ;; hashes the canonical nil value bytes — distinct from any type-CID
     ;; and from the BOOL singletons. One LO/HI pair (no per-value
     ;; variant: there is exactly one nil).
     ;;
     ;; Canonical derivation (not done, same status as META_TYPE_CID /
     ;; BOOL_*_CID / INT32_TYPE_CID): the real value-block CID would be
     ;; SHA-256(canonical nil value bytes) | truncate-128. Until a
     ;; value-CID canonicalisation pipeline exists, an
     ;; obviously-bogus pinned pattern so any accidental shipped-as-real
     ;; value is visible at a glance:
     ;;   -1519143629599610134N == 0xEAEAEAEAEAEAEAEA as signed i64.
     ;;   -1229782938247303442N == 0xEEEEEEEEEEEEEEEE as signed i64.
     (wasm/global NIL_VALUE_CID_LO :- :i64 -1519143629599610134N)
     (wasm/global NIL_VALUE_CID_HI :- :i64 -1229782938247303442N)

     ;; ============================================================
     ;; CLOSURE type-CID — pinned constant.
     ;;
     ;; Used by compiled code. A compiled VS fn is a slab
     ;; value-block — the FN_CLOSURE shape of the value ABI,
     ;; the closure representation: `[CLOSURE_CID:16][table_index:4][env_off:4]` (24 B). The
     ;; 16-byte type-CID at off 0 marks the block as a closure (Invariant
     ;; B — every block self-describes via its leading type-CID); the
     ;; `table_index` selects a funcref in the shared `clofns` table and
     ;; `env_off` points at the captured-environment value block (0 = no
     ;; captures). runtime_make_closure stamps this CID; runtime_apply
     ;; reads index+env back out and `call_indirect`s.
     ;;
     ;; Canonical derivation (not done, same status as META_TYPE_CID /
     ;; BOOL_*_CID / INT32_TYPE_CID / NIL_VALUE_CID): the real type-CID
     ;; would be SHA-256(canonical "closure" type bytes) | truncate-128.
     ;; Until a value-CID canonicalisation pipeline exists, an
     ;; obviously-bogus pinned pattern so any accidental shipped-as-real
     ;; value is visible at a glance:
     ;;   0xC10C10C10C10C10C as signed i64 == -4536232303351774964N.
     ;;   0xC1051C1051C1051C as signed i64 == -4538190193089247972N.
     (wasm/global CLOSURE_CID_LO :- :i64 -4536232303351774964N)
     (wasm/global CLOSURE_CID_HI :- :i64 -4538190193089247972N)

     ;; ============================================================
     ;; Type-def block layout — field offsets + size.
     ;;
     ;; Uses size class 7 (576 B) from alloc.vs. Two i32 slots at
     ;; off 544..551 hold the
     ;; vtable HAMT root (extend-type) and the frozen flag,
     ;; so TYPE_DEF_BLOCK_SIZE is 552 with 24 B slack.
     ;; ============================================================

     (wasm/global TYPE_DEF_TYPE_CID_OFF      0)
     (wasm/global TYPE_DEF_BASE_CID_OFF     16)
     (wasm/global TYPE_DEF_SHAPE_ROOT_OFF   32)
     (wasm/global TYPE_DEF_META_OFF        288)
     (wasm/global TYPE_DEF_VTABLE_ROOT_OFF 544)   ;; vtable HAMT root
     (wasm/global TYPE_DEF_BLOCK_SIZE      552)
     (wasm/global TYPE_DEF_CLASS_IDX         7)   ;; class 7 = 576 B
                                               ;; (24 B slack beyond
                                               ;; TYPE_DEF_BLOCK_SIZE)

     (wasm/global TYPE_CID_BYTES            16)

     ;; ============================================================
     ;; Registry-atom slot. Stored at a fixed $data header offset
     ;; (inside alloc.vs's 64 KB metadata region), NOT as a mutable
     ;; wasm global. Rationale: matches alloc.vs's slab-header
     ;; pattern (REGION_CTR_OFF=0, CUR_PAGE_OFF=64, PAGE_CID_CTR_OFF=
     ;; 128); cross-thread readers atomic-load it with the same
     ;; memory model as the page table.
     ;;
     ;; Occupies 4 bytes at offset 192 (PAGE_CID_CTR is i32 at 128;
     ;; 132..191 is free; 192 is the next 64-B-aligned header slot).
     ;; The header block is 64 KB per alloc.vs HEADER_SIZE, so there
     ;; is no contention with block-allocated regions.
     ;; ============================================================

     (wasm/global EVE_REGISTRY_ATOM_OFF    192)

     ;; ============================================================
     ;; eve_type_def_size() → i32
     ;;
     ;; Returns TYPE_DEF_BLOCK_SIZE (552) — the logical size of a
     ;; type-def block. Callers pass TYPE_DEF_CLASS_IDX (7) to
     ;; alloc_block / alloc_typed_block to claim a block; the 576-B
     ;; class leaves 24 B headroom.
     ;; ============================================================

     (wasm/defn eve_type_def_size []
       (wasm/global-get TYPE_DEF_BLOCK_SIZE))

     ;; ============================================================
     ;; eve_build_type_def(out_block_off, base_type_cid_off)
     ;;
     ;; Populate a pre-allocated type-def block at out_block_off:
     ;;
     ;;   - off 0..15   : META_TYPE_CID (two i64 halves, LE).
     ;;   - off 16..31  : 16 B copied from data[base_type_cid_off..].
     ;;   - off 32..287 : zero (the shape_root band; no writer).
     ;;   - off 288..543: zero (the meta band; no writer).
     ;;
     ;; Caller is responsible for:
     ;;   - Having already called alloc_block(TYPE_DEF_CLASS_IDX) (or
     ;;     alloc_typed_block with a meta_type_cid_off) to obtain
     ;;     out_block_off.
     ;;   - Publishing out_block_off via a swap over the registry
     ;;     atom once this populates (the eve type system's
     ;;     "transactional swap").
     ;;
     ;; No return value. Writes go straight to $data; no scratch.
     ;; ============================================================

     (wasm/defn eve_build_type_def {:return :none} [out_block_off base_type_cid_off]
       ;; Write META_TYPE_CID header. Two 8-byte stores cover the
       ;; 16-byte truncated digest field.
       (wasm/i64-store out_block_off
                    (wasm/global-get META_TYPE_CID_LO)
                    :memory data)
       (wasm/i64-store (wasm/+ out_block_off 8)
                    (wasm/global-get META_TYPE_CID_HI)
                    :memory data)
       ;; Copy base_type_cid (16 B) from caller-provided offset.
       (wasm/memory-copy (wasm/+ out_block_off (wasm/global-get TYPE_DEF_BASE_CID_OFF))
                      base_type_cid_off
                      (wasm/global-get TYPE_CID_BYTES)
                      :memory data)
       ;; Zero the shape_root band (the type-def's own layout, 32..287: no
       ;; writer fills it — primitives have no fields). Its width is the
       ;; type-def layout's, META_OFF − SHAPE_ROOT_OFF.
       (wasm/memory-fill (wasm/+ out_block_off (wasm/global-get TYPE_DEF_SHAPE_ROOT_OFF))
                      0
                      (wasm/- (wasm/global-get TYPE_DEF_META_OFF) (wasm/global-get TYPE_DEF_SHAPE_ROOT_OFF))
                      :memory data)
       ;; Zero the meta band (288..543, VTABLE_ROOT_OFF − META_OFF). Built-ins
       ;; carry no user metadata.
       (wasm/memory-fill (wasm/+ out_block_off (wasm/global-get TYPE_DEF_META_OFF))
                      0
                      (wasm/- (wasm/global-get TYPE_DEF_VTABLE_ROOT_OFF) (wasm/global-get TYPE_DEF_META_OFF))
                      :memory data)
       ;; Zero vtable_root + frozen_flag (8 B at
       ;; off 544..551). One i64-store covers both i32 slots.
       (wasm/i64-store (wasm/+ out_block_off
                         (wasm/global-get TYPE_DEF_VTABLE_ROOT_OFF))
                    0N
                    :memory data))

     ;; ============================================================
     ;; eve_type_cid_of(block_off) → type_cid_ptr
     ;;
     ;; Per invariant B, the 16-byte type-CID is the first 16 bytes
     ;; of every slab block; this helper returns block_off unchanged.
     ;; Exists as an explicit documented surface so later layers can
     ;; dispatch through `eve_type_cid_of` rather than assuming the
     ;; layout inline (and so a SIMD-accelerated equality path can
     ;; attach here later without churning every call site).
     ;; ============================================================

     (wasm/defn eve_type_cid_of [block_off]
       block_off)

     ;; ============================================================
     ;; eve_bootstrap() → ok?
     ;;
     ;; Build and install the type-def registry.
     ;;
     ;;   1. hm_create an empty HAMT as the registry root.
     ;;
     ;;   2. Register the built-in primitives — nil, bool, the scalars
     ;;      and the parametric-base collections (vec / list / map /
     ;;      set) — one eve_register_primitive call each: the name is
     ;;      written into EVE_BOOT_NAME_BUF, a type-def block is built
     ;;      with base_type_cid = META_TYPE_CID, and the registry maps
     ;;      the name to the type-def block offset.
     ;;
     ;;   3. Wrap the registry HAMT root in a 256-B local ExtCID
     ;;      (inner_off = root, VERSION = 2, FLAGS = active) staged in
     ;;      EVE_REG_EXTCID_BUF.
     ;;
     ;;   4. atom_alloc the registry atom with that ExtCID as its
     ;;      initial value.
     ;;
     ;;   5. atomic-store the resulting atom_off into
     ;;      EVE_REGISTRY_ATOM_OFF so cross-thread readers can
     ;;      discover the registry entry point via atomic-load.
     ;;
     ;; Returns 1 on success; 0 if any allocation / assoc failed.
     ;;
     ;; The primitive inventory is a subset of the eve type system's
     ;; full built-in list; more primitives are added the same way (one
     ;; register call each).
     ;;
     ;; ============================================================

     ;; L14 header cells (header-map.vs rows; the 196..451 "zero-ExtCID scratch" EVE_ZERO_EXTCID_OFF reserved here before
     ;; had no use and no row — deleted, as the registry's note asked):
     ;;   PAGE_TABLE_ROOT_OFF 148 — the CID-to-region table's region base (C6; the page table section below)
     ;; The defer-seal flag (C5 / L09 C13) is NOT a header cell (152 is retired): it is per thread — a wasm global, one per
     ;; instance, so a transduce on one mesh worker defers only that worker's writes, and nested transduces restore it in
     ;; order (eve_defer_seal_set answers the previous value).
     (wasm/global PAGE_TABLE_ROOT_OFF 148)
     (wasm/global ThreadUnsafe_EVE_DEFER_SEAL {:mut :i32} 0)
     ;; L09 C13's receipt: this thread's count of child images written into a parent's reference to a child (slot_store's
     ;; eager copy, the write the defer flag skips) or computed for a reader (eve_child_image), a wasm global like the flag
     ;; (per instance, never a header cell). NOT counted: an atom's own reference (slot_store_root: always eager, flag or not)
     ;; and the seal folds (_ser_deferred: a seal reads the child's own sealed SHA for a deferred
     ;; reference, a read of what VSv1 cached per block, and the flag changes nothing about it -- MEASURED kernel-direct: a
     ;; build under the flag runs MORE _slot_image calls than the eager build, every parent seal folding its deferred
     ;; children again). eve_seal_count answers it; the program_runtime row rt-kstat-seals boxes it
     (wasm/global ThreadUnsafe_EVE_SEALS {:mut :i32} 0)
     ;; THE SEAL-EQUALITY BITS (EXTCID_F_SEQ_ALL's, at the FLAGS bits) the walk in progress gathered: _ser_slot ORs each
     ;; slot's in, seal_block / the vec node digest zero it first and store it into the block's own FLAGS after. Per
     ;; instance, as the defer flag: each thread's seals are its own (rule 11).
     (wasm/global ThreadUnsafe_EVE_SEAL_BITS {:mut :i32} 0)
     ;; THE SEAL MISS: the first DEFERRED slot the walk in progress could not image — its child's page not resident here
     ;; (_ser_deferred) — or 0. A digest or an image folded over such a slot is over 32 zero bytes, not the child's image,
     ;; so none is ever kept. THE RULE: whoever starts a seal walk clears this word first and reads it after; a miss set
     ;; means NOTHING IS WRITTEN — no SHA, no seal-equality bit, no vector stream record — and the block stays pending. A
     ;; seal that runs inside another's walk keeps the outer walk's miss, or hands its own up (coll_seal_pending), so the
     ;; slot named is the one whose child is missing, never one whose child is here and pending itself: a serve always
     ;; brings something in. A reader that a page-fault guard surrounds takes the miss (_ser_miss_serve), faults its child
     ;; in and walks again: seal_block, eve_seal_now, eve_block_image, attest.vs, kmap.vs tkr. Per instance, as the defer
     ;; flag; it holds an offset, never a value (rule 12), and one an unguarded slot_store left is read by nobody.
     ;; NAMED LIMIT: the missing children of ONE block must be resident together, under one pin, for its seal; a page
     ;; window smaller than that faults by name. Children already sealed keep their digest, so depth adds nothing.
     (wasm/global ThreadUnsafe_EVE_SER_MISS {:mut :i32} 0)
     (wasm/global PT_ADOPTED_OWNER 2147483646)   ;; PHV2_OWNER of an adopted page: no thread's id, never 0 (L14 F5)
     (wasm/global PT_SPIN_LIMIT 16777216)         ;; a bounded wait on another thread's table write (L14 round 3)
     (wasm/global PT_EVICTED_MAGIC 1413699141)    ;; 'EVCT' LE: the magic an evicted adopted region's header carries (L14 unit 7)
     ;; this thread's nested page-fault serves (program_runtime.vs pm_serve: a tier whose own reads fault re-enters it);
     ;; per instance, as the defer flag (L14 unit 7: the round-3 audit's unbounded re-entrancy)
     (wasm/global ThreadUnsafe_EVE_PM_DEPTH {:mut :i32} 0)
     ;; this thread's HOLD LIST (L04 MF1): the regions the values its form / task / request holds lie in — the top chunk
     ;; (a class-9 block, 0 none) and the entries on the list. Per instance: a hold is the holder's registration, released
     ;; by the same thread at its unit's end (eve_hold_release_to)
     (wasm/global ThreadUnsafe_EVE_HOLD_TOP {:mut :i32} 0)
     (wasm/global ThreadUnsafe_EVE_HOLD_DEPTH {:mut :i32} 0)
     ;; this thread's READ BLOOM (P7, eve/doc/network-atoms/IMPL-PLAN.md §4.5, §9 A10): the 512-B Bloom a program's swap!
     ;; hands in (program_runtime.vs rt-read-tracking!), 0 off. Per instance, as the defer flag: each worker marks its own.
     (wasm/global ThreadUnsafe_EVE_READ_BLOOM {:mut :i32} 0)

     (wasm/defn eve_seal_count []
       (wasm/global-get ThreadUnsafe_EVE_SEALS))

     ;; eve_child_image(blk, child) — L09 C13: the child's 32-byte image computed now, the bytes slot_store would have
     ;; written eagerly, into blk + EXTCID_SHA_OFF (blk at least EXTCID_CORE bytes: the image goes where a slot's SHA is, so
     ;; the scratch is _slot_image's own destination shape); counted, as an eager write is. Answers 1 when no image can be
     ;; made yet — THE SEAL MISS below: a child's page is not here, the 32 bytes are zero — else 0. It never faults.
     (wasm/defn eve_child_image [blk child]
       (_seal_count_bump)
       (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
       (wasm/drop (_slot_image blk child))
       (wasm/not= (wasm/global-get ThreadUnsafe_EVE_SER_MISS) 0))
     (wasm/defn- _seal_count_bump {:return :none} []
       (wasm/global-set ThreadUnsafe_EVE_SEALS (wasm/+ (wasm/global-get ThreadUnsafe_EVE_SEALS) 1)))

     ;; eve_defer_seal_set(v) → the previous value: this thread's defer-seal flag (core.vs set-defer-seal!, transduce)
     (wasm/defn eve_defer_seal_set [v]
       (wasm/let [p :- :i32 (wasm/global-get ThreadUnsafe_EVE_DEFER_SEAL)]
         (wasm/global-set ThreadUnsafe_EVE_DEFER_SEAL (wasm/not= v 0))
         p))

     ;; eve_read_bloom_swap(b) → the read Bloom this thread had installed (0 none); b (a 512-B block, 0 = off) installed
     (wasm/defn eve_read_bloom_swap [b]
       (wasm/let [o :- :i32 (wasm/global-get ThreadUnsafe_EVE_READ_BLOOM)]
         (wasm/global-set ThreadUnsafe_EVE_READ_BLOOM b)
         o))

     ;; _rb_note(node) — node's SHA (EXTCID_SHA_OFF) into this thread's read Bloom, when one is installed: bloom.js's rule (0621c9989
     ;; src/vs/eve/bloom.js bloomHashes / bloomAddAtomic) — four little-endian u32 of the SHA's bytes 0..15, each mod 4096,
     ;; bit h of the 128 u32 words (word h >> 5, bit h & 31), set by an atomic or. hamt.vs node_get marks the node a map
     ;; lookup ENDS in (the node whose kv answered, or where the key's absence was decided) and no node it only passed:
     ;; every lookup passes the root's nodes and every winning swap retires them, so marking those would make every two
     ;; swaps conflict (§9 A10).
     (wasm/defn- _rb_note {:return :none} [node]
       (wasm/let [bl :- :i32 (wasm/global-get ThreadUnsafe_EVE_READ_BLOOM)
               i :- :i32 0
               h :- :i32 0]
         (wasm/when (wasm/zero? bl) (wasm/return))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i 4))
             (wasm/set! h (wasm/bit-and (wasm/i32-load (wasm/+ node (wasm/+ (wasm/global-get EXTCID_SHA_OFF) (wasm/shl i 2)))
                                                         :memory data)
                                         4095))
             (wasm/drop (wasm/atomic-rmw-or :i32 (wasm/+ bl (wasm/shl (wasm/shr-u h 5) 2)) (wasm/shl 1 (wasm/bit-and h 31))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))))

     ;; eve_pm_depth(delta) → this thread's nested page-fault serves after adding delta (pm_serve: +1 before it asks the
     ;; tier, -1 when the tier answers or throws)
     (wasm/defn eve_pm_depth [delta]
       (wasm/global-set ThreadUnsafe_EVE_PM_DEPTH (wasm/+ (wasm/global-get ThreadUnsafe_EVE_PM_DEPTH) delta))
       (wasm/global-get ThreadUnsafe_EVE_PM_DEPTH))

     (wasm/global EVE_CANONICAL_SCRATCH_LEN  1024)
     (wasm/global EVE_NAME_HASH_SCRATCH      7200)
     (wasm/global EVE_VAL_SCRATCH            7216)
     (wasm/global EVE_ADDED_FLAG             7220)
     (wasm/global EVE_META_TYPE_CID_BYTES    7224)
     (wasm/global EVE_BOOT_NAME_BUF          7240)
     (wasm/global EVE_REG_EXTCID_BUF         7272)

     ;; eve_meta_type_cid_bytes_off — return the offset of the 16-byte
     ;; serialization of META_TYPE_CID, materializing it on first call.
     ;; Same two-i64-store pattern as the type-def header, just into a
     ;; header-scratch slot instead of a block.
     (wasm/defn- eve_meta_type_cid_bytes_off []
       (wasm/let [off :- :i32 (wasm/global-get EVE_META_TYPE_CID_BYTES)]
         (wasm/i64-store off
                      (wasm/global-get META_TYPE_CID_LO) :memory data)
         (wasm/i64-store (wasm/+ off 8)
                      (wasm/global-get META_TYPE_CID_HI) :memory data)
         off))

     ;; ============================================================
     ;; eve_register_primitive(reg_root, name_off, name_len)
     ;;
     ;; Allocate a type-def block for a primitive whose canonical
     ;; bytes are `[META_TYPE_CID:16][name_len:i32 LE:4][name_utf8:N]`,
     ;; assoc the entry into the name-keyed registry HAMT, and return
     ;; the new HAMT root.
     ;;
     ;; HAMT key: name UTF-8 bytes (raw — no wire-form prefix; this
     ;;          is a kernel-internal HAMT, not eval-mediated).
     ;; HAMT val: 4-byte LE typedef_block_off.
     ;;
     ;; The type-def block's first 16 bytes are META_TYPE_CID (per
     ;; eve_build_type_def — every type-def IS-A META_TYPE instance).
     ;; The primitive's specific type-CID (e.g., INT32_CID) is the
     ;; lookup-key derivation (recompute via eve_compute_primitive_type_cid
     ;; for callers that want it; cheap because SHA-256 of a ~25-byte
     ;; canonical-bytes blob is microseconds).
     ;;
     ;; Returns the new HAMT root, or a negative sentinel propagated
     ;; from alloc_block / hm_assoc on failure.
     ;; ============================================================
     (wasm/defn- eve_register_primitive [reg_root name_off name_len]
       (wasm/let [typedef_blk :- :i32 (rt_alloc_manual
                                     (wasm/global-get TYPE_DEF_CLASS_IDX))
               base_cid :- :i32 0
               name_hash :- :i32 (wasm/global-get EVE_NAME_HASH_SCRATCH)
               val_off :- :i32 (wasm/global-get EVE_VAL_SCRATCH)
               added_flag :- :i32 (wasm/global-get EVE_ADDED_FLAG)
               new_root :- :i32 0]
         (wasm/when (wasm/< typedef_blk 0) (wasm/return typedef_blk))
         ;; Populate the type-def block. base_type_cid = META_TYPE_CID
         ;; for primitives (they're rooted directly at the meta type).
         (wasm/set! base_cid (eve_meta_type_cid_bytes_off))
         (eve_build_type_def typedef_blk base_cid)
         ;; HAMT value = 4-byte LE typedef_block_off.
         (wasm/i32-store val_off typedef_blk :memory data)
         ;; Hash the name (raw UTF-8) for the HAMT key.
         (xxh3_128 name_off name_len name_hash)
         ;; Assoc into the registry.
         (wasm/set! new_root
           (hm_assoc reg_root name_hash name_off name_len
                     val_off 4 added_flag))
         new_root))

     ;; ============================================================
     ;; There is no separate eve_register_primitive_named wrapper:
     ;; the bootstrap lays each name's UTF-8 bytes into
     ;; EVE_BOOT_NAME_BUF and calls eve_register_primitive with that
     ;; buffer directly.
     ;;
     ;; ============================================================

     (wasm/defn eve_bootstrap []
       (wasm/let [reg_root :- :i32 0
               name_buf :- :i32 (wasm/global-get EVE_BOOT_NAME_BUF)
               extcid   :- :i32 (wasm/global-get EVE_REG_EXTCID_BUF)
               atom_off :- :i32 0]
         ;; Step 1: create an empty HAMT to serve as the registry root.
         (wasm/set! reg_root (hm_create))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; Step 2: register built-in primitives. The inventory below
         ;; covers the most-used scalars + the four parametric-base
         ;; collections (vec / list / map / set). Each name is written
         ;; into EVE_BOOT_NAME_BUF and registered via
         ;; eve_register_primitive. The eve type system's full built-in
         ;; inventory (~50 types) would extend this list following
         ;; the same pattern (one register call per primitive); these
         ;; 14 cover what deftype slot-type resolution needs.
         ;;

         ;; "nil" (3 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 110 :memory data) ;; 'n'
         (wasm/i32-store8 (wasm/+ name_buf 1) 105 :memory data) ;; 'i'
         (wasm/i32-store8 (wasm/+ name_buf 2) 108 :memory data) ;; 'l'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 3))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "bool" (4 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0)  98 :memory data) ;; 'b'
         (wasm/i32-store8 (wasm/+ name_buf 1) 111 :memory data) ;; 'o'
         (wasm/i32-store8 (wasm/+ name_buf 2) 111 :memory data) ;; 'o'
         (wasm/i32-store8 (wasm/+ name_buf 3) 108 :memory data) ;; 'l'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 4))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "int32" (5 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 105 :memory data) ;; 'i'
         (wasm/i32-store8 (wasm/+ name_buf 1) 110 :memory data) ;; 'n'
         (wasm/i32-store8 (wasm/+ name_buf 2) 116 :memory data) ;; 't'
         (wasm/i32-store8 (wasm/+ name_buf 3)  51 :memory data) ;; '3'
         (wasm/i32-store8 (wasm/+ name_buf 4)  50 :memory data) ;; '2'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 5))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "int64" (5 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 105 :memory data) ;; 'i'
         (wasm/i32-store8 (wasm/+ name_buf 1) 110 :memory data) ;; 'n'
         (wasm/i32-store8 (wasm/+ name_buf 2) 116 :memory data) ;; 't'
         (wasm/i32-store8 (wasm/+ name_buf 3)  54 :memory data) ;; '6'
         (wasm/i32-store8 (wasm/+ name_buf 4)  52 :memory data) ;; '4'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 5))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "float32" (7 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 102 :memory data) ;; 'f'
         (wasm/i32-store8 (wasm/+ name_buf 1) 108 :memory data) ;; 'l'
         (wasm/i32-store8 (wasm/+ name_buf 2) 111 :memory data) ;; 'o'
         (wasm/i32-store8 (wasm/+ name_buf 3)  97 :memory data) ;; 'a'
         (wasm/i32-store8 (wasm/+ name_buf 4) 116 :memory data) ;; 't'
         (wasm/i32-store8 (wasm/+ name_buf 5)  51 :memory data) ;; '3'
         (wasm/i32-store8 (wasm/+ name_buf 6)  50 :memory data) ;; '2'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 7))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "float64" (7 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 102 :memory data) ;; 'f'
         (wasm/i32-store8 (wasm/+ name_buf 1) 108 :memory data) ;; 'l'
         (wasm/i32-store8 (wasm/+ name_buf 2) 111 :memory data) ;; 'o'
         (wasm/i32-store8 (wasm/+ name_buf 3)  97 :memory data) ;; 'a'
         (wasm/i32-store8 (wasm/+ name_buf 4) 116 :memory data) ;; 't'
         (wasm/i32-store8 (wasm/+ name_buf 5)  54 :memory data) ;; '6'
         (wasm/i32-store8 (wasm/+ name_buf 6)  52 :memory data) ;; '4'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 7))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "bytes" (5 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0)  98 :memory data) ;; 'b'
         (wasm/i32-store8 (wasm/+ name_buf 1) 121 :memory data) ;; 'y'
         (wasm/i32-store8 (wasm/+ name_buf 2) 116 :memory data) ;; 't'
         (wasm/i32-store8 (wasm/+ name_buf 3) 101 :memory data) ;; 'e'
         (wasm/i32-store8 (wasm/+ name_buf 4) 115 :memory data) ;; 's'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 5))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "keyword" (7 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 107 :memory data) ;; 'k'
         (wasm/i32-store8 (wasm/+ name_buf 1) 101 :memory data) ;; 'e'
         (wasm/i32-store8 (wasm/+ name_buf 2) 121 :memory data) ;; 'y'
         (wasm/i32-store8 (wasm/+ name_buf 3) 119 :memory data) ;; 'w'
         (wasm/i32-store8 (wasm/+ name_buf 4) 111 :memory data) ;; 'o'
         (wasm/i32-store8 (wasm/+ name_buf 5) 114 :memory data) ;; 'r'
         (wasm/i32-store8 (wasm/+ name_buf 6) 100 :memory data) ;; 'd'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 7))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "symbol" (6 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 115 :memory data) ;; 's'
         (wasm/i32-store8 (wasm/+ name_buf 1) 121 :memory data) ;; 'y'
         (wasm/i32-store8 (wasm/+ name_buf 2) 109 :memory data) ;; 'm'
         (wasm/i32-store8 (wasm/+ name_buf 3)  98 :memory data) ;; 'b'
         (wasm/i32-store8 (wasm/+ name_buf 4) 111 :memory data) ;; 'o'
         (wasm/i32-store8 (wasm/+ name_buf 5) 108 :memory data) ;; 'l'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 6))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "fn" (2 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 102 :memory data) ;; 'f'
         (wasm/i32-store8 (wasm/+ name_buf 1) 110 :memory data) ;; 'n'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 2))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "vec" (3 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 118 :memory data) ;; 'v'
         (wasm/i32-store8 (wasm/+ name_buf 1) 101 :memory data) ;; 'e'
         (wasm/i32-store8 (wasm/+ name_buf 2)  99 :memory data) ;; 'c'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 3))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "list" (4 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 108 :memory data) ;; 'l'
         (wasm/i32-store8 (wasm/+ name_buf 1) 105 :memory data) ;; 'i'
         (wasm/i32-store8 (wasm/+ name_buf 2) 115 :memory data) ;; 's'
         (wasm/i32-store8 (wasm/+ name_buf 3) 116 :memory data) ;; 't'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 4))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "map" (3 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 109 :memory data) ;; 'm'
         (wasm/i32-store8 (wasm/+ name_buf 1)  97 :memory data) ;; 'a'
         (wasm/i32-store8 (wasm/+ name_buf 2) 112 :memory data) ;; 'p'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 3))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; "set" (3 bytes)
         (wasm/i32-store8 (wasm/+ name_buf 0) 115 :memory data) ;; 's'
         (wasm/i32-store8 (wasm/+ name_buf 1) 101 :memory data) ;; 'e'
         (wasm/i32-store8 (wasm/+ name_buf 2) 116 :memory data) ;; 't'
         (wasm/set! reg_root (eve_register_primitive reg_root name_buf 3))
         (wasm/when (wasm/< reg_root 0) (wasm/return 0))

         ;; Step 3: the registry atom's slot for the HAMT root (slot_store_root
         ;; writes all EXTCID_CORE bytes: page-CID, INNER_OFFSET, VERSION,
         ;; FLAGS, the root's image).
         (slot_store_root extcid reg_root)

         ;; Step 4: alloc the registry atom with the populated ExtCID.
         (wasm/set! atom_off (atom_alloc extcid))
         (wasm/when (wasm/< atom_off 0) (wasm/return 0))

         ;; Step 5: publish atom_off through the slab-header slot.
         (wasm/atomic-store :i32
                         (wasm/global-get EVE_REGISTRY_ATOM_OFF)
                         atom_off)
         1))

     ;; ============================================================
     ;; Field-bearing canonical-bytes pipeline (user types).
     ;;
     ;; For a user type `(deftype Point [^:int32 x, ^:int32 y])`:
     ;;
     ;;   canonical bytes =
     ;;     [META_TYPE_CID:16]
     ;;     [name_len:i32 LE:4][name_utf8:N]
     ;;     [field_count:i32 LE:4]
     ;;     [...per-field canonical bytes, sorted by field-name UTF-8]
     ;;
     ;; Per-field canonical bytes (one entry):
     ;;     [field_name_len:i32 LE:4][field_name_utf8:M]
     ;;     [field_type_cid:16]
     ;;     [encoding_tag:i32 LE:4]
     ;;     [offset:i32 LE:4]
     ;;
     ;; The caller pre-lays-out the concatenated, lex-sorted per-field
     ;; canonical-bytes blob and passes it as (fields_canon_off,
     ;; fields_canon_len). This keeps the kernel side stateless re:
     ;; sort order — the compile-time deftype walker (compile.vs) is
     ;; responsible for the sort.
     ;;
     ;; Canonical-bytes layout is the eve type system's for
     ;; the field-bearing case. The primitive scheme (no
     ;; field_count) and this field-bearing scheme (with field_count)
     ;; deliberately produce different CIDs even for the same name —
     ;; primitives without fields vs. user types with fields are
     ;; distinct in the canonical encoding.
     ;; ============================================================

     (wasm/global EVE_ENCODING_EXTCID_REF       1)
     (wasm/global EVE_ENCODING_INLINE_BYTES     2)
     (wasm/global EVE_ENCODING_INLINE_ARRAY     3)

     ;; eve_field_canon_size(name_len) → i32
     ;;
     ;; Returns the byte size of a single field's canonical bytes
     ;; for a field whose name has `name_len` UTF-8 bytes:
     ;;   4 (name_len header) + name_len + 16 (type_cid)
     ;;     + 4 (encoding_tag) + 4 (offset)
     ;;   = 28 + name_len.
     (wasm/defn eve_field_canon_size [name_len]
       (wasm/+ 28 name_len))

     ;; ============================================================
     ;; register_user_type via atom-swap.
     ;;
     ;; eve_alloc_user_typedef(type_cid_off) → typedef_blk_off
     ;;
     ;; Allocate a type-def block for a user type and populate its
     ;; header. The type-CID at offset 0 is META_TYPE_CID (every
     ;; type-def IS-A META_TYPE instance, per the spec); the
     ;; base_type_cid at offset 16 is the user type's specific CID
     ;; (loaded from type_cid_off). shape_root + meta slots are
     ;; zeroed here (field lookups for deftype'd structs go through
     ;; the field-HAMT below; meta is user-extensible).
     ;;
     ;; Returns the typedef block_off, or a negative sentinel from
     ;; alloc_block on failure.
     ;;
     ;; Note: this is the user-type counterpart to bootstrap's
     ;; eve_register_primitive, which uses META_TYPE_CID as the
     ;; base_type_cid. For user types we use the user-CID itself —
     ;; a deftype'd user type IS-A user-CID instance, not a
     ;; META_TYPE one. (Conventionally, "Point" instances have
     ;; POINT_CID at off 0 of their value blocks; the type-def
     ;; block describing Point has META_TYPE_CID at off 0.)
     ;; ============================================================
     (wasm/defn eve_alloc_user_typedef [type_cid_off]
       (wasm/let [typedef_blk :- :i32 (rt_alloc_manual
                                     (wasm/global-get TYPE_DEF_CLASS_IDX))]
         (wasm/when (wasm/< typedef_blk 0) (wasm/return typedef_blk))
         ;; eve_build_type_def writes META_TYPE_CID at off 0 and
         ;; copies base_type_cid (16 B) from the caller's offset to
         ;; off 16. For user types, base_type_cid IS the user's
         ;; computed CID — the user type roots at itself in the
         ;; type-CID graph (matches the placeholder convention used
         ;; by the primitives, which also self-root via
         ;; META_TYPE_CID as their base).
         (eve_build_type_def typedef_blk type_cid_off)
         typedef_blk))

     ;; ============================================================
     ;; eve_bool_cid(val, out_cid_off) → void
     ;;
     ;; Stamp the 16-byte BOOL value-block CID for the boolean `val`
     ;; into out_cid_off: BOOL_FALSE_CID if `val` is 0, BOOL_TRUE_CID
     ;; otherwise. Two i64 stores cover the 16-byte CID, same shape as
     ;; eve_meta_type_cid_bytes_off.
     ;;
     ;; This is the clean kernel surface runtime.vs's comparison ops
     ;; (runtime_lt/gt/le/ge/eq/not_eq) use to obtain a
     ;; real BOOL value-block CID without any scratch / string staging
     ;; on the runtime side (Invariant A). A BOOL block is 16 B
     ;; (empty payload, a singleton): the comparison
     ;; allocs a block, calls this to write off 0, and returns it.
     ;;
     ;; No scratch: writes go straight to the caller-provided out_cid_off
     ;; in $data. The CID halves come from the pinned BOOL_*_CID globals.
     ;;
     ;; Implemented in the proven void-statement style used across this
     ;; module (write-then-conditional-overwrite via `wasm/when`, no value-
     ;; producing `wasm/if`/`wasm/do`): unconditionally stamp BOOL_FALSE_CID,
     ;; then overwrite with BOOL_TRUE_CID when `val` is truthy. Avoids a
     ;; value-typed branch so the WAT-text round-trip stays simple.
     ;; ============================================================
     (wasm/defn eve_bool_cid {:return :none} [val out_cid_off]
       ;; Default: BOOL_FALSE_CID (two i64 halves cover the 16-byte CID).
       (wasm/i64-store out_cid_off
                    (wasm/global-get BOOL_FALSE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ out_cid_off 8)
                    (wasm/global-get BOOL_FALSE_CID_HI) :memory data)
       ;; Truthy → overwrite with BOOL_TRUE_CID.
       (wasm/when val
         (wasm/i64-store out_cid_off
                      (wasm/global-get BOOL_TRUE_CID_LO) :memory data)
         (wasm/i64-store (wasm/+ out_cid_off 8)
                      (wasm/global-get BOOL_TRUE_CID_HI) :memory data)))

     ;; ============================================================
     ;; eve_int32_cid(out_cid_off) → void
     ;;
     ;; Stamp the 16-byte INT32 type-CID (two i64 halves) into
     ;; out_cid_off. The clean kernel surface runtime.vs's reader
     ;; `runtime_count` uses to build a fresh INT32 result
     ;; block when it has NO INT32 operand to mirror — the i32 it
     ;; returns comes from a kernel `*_count`, not from a slab operand.
     ;; Mirrors eve_bool_cid: writes straight to the caller-provided
     ;; out_cid_off in $data, no scratch / string staging (Invariant A).
     ;; Single CID (no per-value variant): every INT32 block carries
     ;; the same type-CID regardless of its i32 payload.
     ;; ============================================================
     (wasm/defn eve_int32_cid {:return :none} [out_cid_off]
       (wasm/i64-store out_cid_off
                    (wasm/global-get INT32_TYPE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ out_cid_off 8)
                    (wasm/global-get INT32_TYPE_CID_HI) :memory data))

     ;; ============================================================
     ;; eve_nil_cid(out_cid_off) → void
     ;;
     ;; Stamp the 16-byte NIL value-block CID (two i64 halves) into
     ;; out_cid_off. The clean
     ;; kernel surface the offset-returning readers (vec_nth_off — and
     ;; the list_first_off / hm_get_off fan-out) use to stamp a NIL
     ;; result block on a miss (out-of-bounds index, key-not-present)
     ;; without any scratch / string staging (Invariant A). A NIL block
     ;; is 16 B (empty payload, a singleton): the reader
     ;; allocs a class-2 (16 B) block, calls this to write off 0, and
     ;; returns it. Mirrors eve_bool_cid / eve_int32_cid exactly — a
     ;; single CID (one nil), no per-value variant.
     ;; ============================================================
     (wasm/defn eve_nil_cid {:return :none} [out_cid_off]
       (wasm/i64-store out_cid_off
                    (wasm/global-get NIL_VALUE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ out_cid_off 8)
                    (wasm/global-get NIL_VALUE_CID_HI) :memory data))

     ;; ============================================================
     ;; eve_closure_cid(out_cid_off) → void
     ;;
     ;; Stamp the 16-byte CLOSURE type-CID (two i64 halves) into
     ;; out_cid_off. The clean kernel
     ;; surface runtime.vs's runtime_make_closure uses to mark a freshly
     ;; allocated 24-byte FN_CLOSURE block as a closure value. Mirrors
     ;; eve_int32_cid / eve_nil_cid exactly — writes straight to the
     ;; caller-provided out_cid_off in $data, no scratch / string staging
     ;; (Invariant A). Single CID (no per-value variant): every closure
     ;; block carries the same type-CID regardless of its table-index /
     ;; env payload.
     ;; ============================================================
     (wasm/defn eve_closure_cid {:return :none} [out_cid_off]
       (wasm/i64-store out_cid_off
                    (wasm/global-get CLOSURE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ out_cid_off 8)
                    (wasm/global-get CLOSURE_CID_HI) :memory data))

     ;; ============================================================
     ;; eve_is_nil(block_off) → i32 (1 if NIL value block, else 0)
     ;;
     ;; For `contains?`: the NIL DISCRIMINANT — the read
     ;; counterpart of eve_nil_cid (which STAMPS a NIL block). A value
     ;; block is the NIL singleton iff its 16-byte type-CID equals the
     ;; pinned NIL_VALUE_CID; since a NIL block is content-addressed by
     ;; that single CID (empty payload, a singleton),
     ;; the LOW i64 of the CID at off 0 is a sufficient discriminant —
     ;; exactly the single-word check string.vs's string_is_string uses
     ;; on STRING_LEAF_CID_LO. runtime_contains? needs this to answer
     ;; "did hm_get_off return the NIL miss block or a real value?"
     ;; WITHOUT scratch / string staging (Invariant A): a plain i64 load
     ;; + compare against the kernel-pinned NIL_VALUE_CID_LO global.
     ;; (Reading both halves would be byte-exact but redundant — the LO
     ;; word alone collides only with another value whose CID shares the
     ;; same 64-bit prefix as NIL, which no shipped value-block CID does.)
     ;; ============================================================
     (wasm/defn eve_is_nil {:return :i32} [block_off]
       (wasm/let [lo :- :i64 (wasm/i64-load block_off :memory data)]
         (wasm/return (wasm/= lo (wasm/global-get NIL_VALUE_CID_LO)))
         (wasm/unreachable)))

     ;; ============================================================
     ;; Invariant-B verification.
     ;;
     ;; "Every value in the slab is a content-addressed self-describing
     ;;  block. Block bytes start with a 16-byte type-CID."
     ;;   — the eve type system, "Block layout"
     ;;
     ;; Every kernel-collection block shape (vec root, list root, list
     ;; node, HAMT root, HAMT bitmap node, RB sorted-map root, RB node,
     ;; type-def block) writes its placeholder type-CID at offset 0
     ;; via its dedicated alloc helper:
     ;;
     ;;   vec.vs        init_vec_root_block      (VEC_ROOT_CID)
     ;;   list.vs       init_list_root_block     (LIST_ROOT_CID)
     ;;                 init_list_node_block     (LIST_NODE_CID)
     ;;   hamt.vs       init_map_root_block      (MAP_ROOT_CID)
     ;;                 init_hamt_node_block     (HAMT_NODE_CID)
     ;;   rb.vs         init_rb_root_block / init_rb_node_block
     ;;   eve.vs        eve_build_type_def       (META_TYPE_CID)
     ;;
     ;; The CIDs are uniform-byte placeholders (0x1111… / 0xCCCC…
     ;; etc.), not SHA-256-derived; what invariant B
     ;; cares about is that off 0..15 is non-zero.
     ;;
     ;; Header-scratch slots (within HEADER_SIZE = 64 KB):
     ;;   7792..7795  EVE_VERIFY_FAIL_KIND (4 B i32)
     ;;   7796..7863  EVE_VERIFY_NAME_BUF (68 B — small key buffer)
     ;;   7864..7867  EVE_VERIFY_VAL_BUF (4 B — small value buffer)
     ;; ============================================================
     (wasm/global EVE_VERIFY_FAIL_KIND      7792)
     (wasm/global EVE_VERIFY_NAME_BUF       7796)
     (wasm/global EVE_VERIFY_VAL_BUF        7864)

     ;; The retained EMERGENCY seal save area (F12, 2026-10-16): one
     ;; per THREAD since model-migration V06 (P5): THE SEAL RESERVE,
     ;; SEAL_EMERG_SIZE bytes at a fixed offset of the thread's EH1
     ;; region (alloc.vs eh1_seal_reserve) — no slab block, no header
     ;; cell (SEAL_EMERG_BASE 34480 and the partition locks 34484 /
     ;; 34488 are retired, header-map.vs). It exists for one moment: a
     ;; per-call seal allocation (_seal_sha0's stream state, or
     ;; _ser_deferred's image temp) draws the allocator's -1
     ;; exhaustion sentinel — at the 2 GiB frontier that is a
     ;; legitimate outcome the whole tree answers with the sentinel,
     ;; and a seal must not convert it into a trap (the defect that
     ;; killed mkmap at ~71k keys: hm_assoc_off → hm_assoc →
     ;; node_assoc → rebuild → seal_block → unreachable). Layout:
     ;; [+0 .. +1536) the seal's work state (_seal_sha0 and _vec_leaf_hash
     ;; take its first SER_W_SHA bytes), [+1536 .. +1664) the deferred
     ;; slot's image temp (_ser_deferred: EXTCID_CORE bytes of it). A partition is one thread's, so it takes no lock: a
     ;; per-thread busy flag marks it held (ThreadUnsafe_EVE_SEAL_EMERG_M / _T). Rule 12's per-thread scratch, all four
     ;; conditions: rooted only in ThreadUnsafe_ALLOC_EH1, never published; it holds no value and nothing names it; every
     ;; use overwrites what it reads (the stream's init or its record copy, _slot_image's image), never cleared; thrown
     ;; away with the EH1 region at thread exit — never a block, so neither the allocator's lifetime rules nor the
     ;; tally's walk know it. Re-entry on a held partition has no graceful form and is an attributed unreachable: the
     ;; work state is held across _ser_walk, which reaches _ser_deferred → _slot_image → coll_seal_pending → a nested
     ;; seal (the slab-wide spinlock spun forever on its own thread's hold there). Engaged ONLY on allocation failure:
     ;; the hot path stays the per-call alloc/free above.
     (wasm/global ThreadUnsafe_EVE_SEAL_EMERG_M {:mut :i32} 0)
     (wasm/global ThreadUnsafe_EVE_SEAL_EMERG_T {:mut :i32} 0)
     (wasm/global SEAL_EMERG_TEMP_OFF       1536)
     (wasm/global SEAL_EMERG_SIZE           1664)

     ;; verify_invariant_b(block_off) → 1 if the 16-byte type-CID at
     ;; block_off..block_off+15 is non-zero (both i64 halves), 0 if
     ;; all-zero. Caller passes a non-negative block_off that came
     ;; from one of the kernel-collection alloc helpers.
     (wasm/defn verify_invariant_b [block_off]
       (wasm/let [lo :- :i64 (wasm/i64-load block_off :memory data)
               hi :- :i64 (wasm/i64-load (wasm/+ block_off 8) :memory data)]
         (wasm/when (wasm/= lo 0N)
           (wasm/when (wasm/= hi 0N)
             (wasm/return 0)))
         1))

     ;; verify_invariant_b_smoke() → 1 if every block shape exercised
     ;; here carries a non-zero type-CID at off 0; 0 if any shape
     ;; violates the invariant.
     ;;
     ;; Exercises seven shapes:
     ;;   1. fresh vec_create root           (VEC_ROOT_CID)
     ;;   2. fresh list_create root          (LIST_ROOT_CID)
     ;;   3. fresh hm_create root            (MAP_ROOT_CID)
     ;;   4. fresh rb_create root            (SORTED_MAP_CID)
     ;;   5. list node post-list_conj_off    (LIST_NODE_CID)
     ;;   6. HAMT bitmap node post-hm_assoc  (HAMT_NODE_CID)
     ;;   7. type-def block post-eve_alloc_user_typedef (META_TYPE_CID)
     ;;
     ;; The failing shape is surfaced via EVE_VERIFY_FAIL_KIND (1..7
     ;; for each shape's index; 0 = no failure). Returns 1 only if
     ;; all seven shapes pass. Used by an invariant-B gate to
     ;; assert invariant B holds end-to-end across the kernel API.
     (wasm/defn verify_invariant_b_smoke []
       (wasm/let [vec_root :- :i32 0
               list_root :- :i32 0
               hm_root :- :i32 0
               rb_root :- :i32 0
               list_after :- :i32 0
               list_node_off :- :i32 0
               hm_after :- :i32 0
               hm_node_off :- :i32 0
               name_buf :- :i32 (wasm/global-get EVE_VERIFY_NAME_BUF)
               val_buf :- :i32 (wasm/global-get EVE_VERIFY_VAL_BUF)
               name_hash :- :i32 (wasm/global-get EVE_NAME_HASH_SCRATCH)
               added_flag :- :i32 (wasm/global-get EVE_ADDED_FLAG)
               typedef_blk :- :i32 0]
         ;; Default fail-kind = 0 (no failure yet).
         (wasm/i32-store (wasm/global-get EVE_VERIFY_FAIL_KIND) 0
                      :memory data)
         ;; 1. vec root.
         (wasm/set! vec_root (vec_create))
         (wasm/when (wasm/< vec_root 0) (wasm/return 0))
         (wasm/when (wasm/zero? (verify_invariant_b vec_root))
           (wasm/i32-store (wasm/global-get EVE_VERIFY_FAIL_KIND) 1
                        :memory data)
           (wasm/return 0))
         ;; 2. list root.
         (wasm/set! list_root (list_create))
         (wasm/when (wasm/< list_root 0) (wasm/return 0))
         (wasm/when (wasm/zero? (verify_invariant_b list_root))
           (wasm/i32-store (wasm/global-get EVE_VERIFY_FAIL_KIND) 2
                        :memory data)
           (wasm/return 0))
         ;; 3. HAMT root.
         (wasm/set! hm_root (hm_create))
         (wasm/when (wasm/< hm_root 0) (wasm/return 0))
         (wasm/when (wasm/zero? (verify_invariant_b hm_root))
           (wasm/i32-store (wasm/global-get EVE_VERIFY_FAIL_KIND) 3
                        :memory data)
           (wasm/return 0))
         ;; 4. RB root.
         (wasm/set! rb_root (rb_create))
         (wasm/when (wasm/< rb_root 0) (wasm/return 0))
         (wasm/when (wasm/zero? (verify_invariant_b rb_root))
           (wasm/i32-store (wasm/global-get EVE_VERIFY_FAIL_KIND) 4
                        :memory data)
           (wasm/return 0))
         ;; 5. list node — conj a block (the empty list root itself, held by reference), walk via its head slot.
         (wasm/set! list_after (list_conj_off list_root list_root))
         (wasm/when (wasm/< list_after 0) (wasm/return 0))
         (wasm/set! list_node_off
           (wasm/i32-load (wasm/+ (wasm/+ list_after
                                 (wasm/global-get LIST_HEAD_OFF))
                            (wasm/global-get EXTCID_INNER_OFF)) :memory data))
         (wasm/when (wasm/zero? list_node_off) (wasm/return 0))
         (wasm/when (wasm/zero? (verify_invariant_b list_node_off))
           (wasm/i32-store (wasm/global-get EVE_VERIFY_FAIL_KIND) 5
                        :memory data)
           (wasm/return 0))
         ;; 6. HAMT bitmap node — assoc a key/val, walk via root_child.
         (wasm/i32-store8 (wasm/+ name_buf 0) 107 :memory data)     ;; 'k'
         (wasm/i32-store8 (wasm/+ name_buf 1) 49 :memory data)      ;; '1'
         (wasm/i32-store8 val_buf 121 :memory data)              ;; 'y'
         (xxh3_128 name_buf 2 name_hash)
         (wasm/set! hm_after
           (hm_assoc hm_root name_hash name_buf 2 val_buf 1 added_flag))
         (wasm/when (wasm/< hm_after 0) (wasm/return 0))
         (wasm/set! hm_node_off
           (wasm/i32-load (wasm/+ (wasm/+ hm_after
                                 (wasm/global-get ROOT_CHILD_OFF))
                            (wasm/global-get EXTCID_INNER_OFF)) :memory data))
         (wasm/when (wasm/zero? hm_node_off) (wasm/return 0))
         (wasm/when (wasm/zero? (verify_invariant_b hm_node_off))
           (wasm/i32-store (wasm/global-get EVE_VERIFY_FAIL_KIND) 6
                        :memory data)
           (wasm/return 0))
         ;; 7. type-def block — alloc + verify META_TYPE_CID at off 0.
         (eve_meta_type_cid_bytes_off)
         (wasm/set! typedef_blk
           (eve_alloc_user_typedef
             (wasm/global-get EVE_META_TYPE_CID_BYTES)))
         (wasm/when (wasm/< typedef_blk 0) (wasm/return 0))
         (wasm/when (wasm/zero? (verify_invariant_b typedef_blk))
           (wasm/i32-store (wasm/global-get EVE_VERIFY_FAIL_KIND) 7
                        :memory data)
           (wasm/return 0))
         1))

     ;; ============================================================
     ;; Block-header helpers.
     ;;
     ;; Block layout:
     ;;
     ;;   off   0..255   the OWN HEADER (EXTCID_OWN; IMPL-PLAN.md §2, extcid.vs names every field):
     ;;     the CORE, bytes 0..63 (EXTCID_CORE) — and the whole of every SLOT:
     ;;       0..15   PAGE_CID_OFF: in a block's OWN header its 16-byte type-CID (invariant B: every
     ;;               collection init overwrites it); in a SLOT the child's region page-CID
     ;;       16..21  INNER_OFFSET: the ABSOLUTE block_off (an own header: its own; a slot: the child's)
     ;;       22      VERSION = 3 (23 reserved, 0)
     ;;       24..27  FLAGS: ACTIVE, the HAS bits, the seal-equality bits, EXT, ATTESTED (a slot: ACTIVE and its
     ;;               child's seal-equality bits only); 28..31 reserved, 0
     ;;       32..63  SHA-256 (seal_block; a slot: the child's 32-byte image, zero while deferred)
     ;;     the EXTENSION, bytes 64..255 — meaningful only under FLAGS.EXT (records and atom roots; attest.vs writes
     ;;       it): EPOCH, SPEC_ID, GROUP_ROOT, PRINCIPAL_COMMIT, EVALUATOR, PREV_ROOT, the spare band; zero otherwise
     ;;   off 256        type-tag (1 byte; T_LIST=0x13 etc., below)
     ;;   off 257..N     payload
     ;;
     ;; THE PAGE_CID MAPPING (L14 C5). The kernel addresses blocks by ABSOLUTE
     ;; slab offset: absolute offset = region base + in-region offset, with
     ;; region base = 65536 + floor((off - 65536) / 1 MB) * 1 MB (alloc.vs
     ;; REGION_SIZE after HEADER_SIZE), and each region's page header v2
     ;; carries the 16-byte PAGE_CID that names it (alloc.vs next_page_cid:
     ;; [seq+1 LE u64 | 0 u64], at region base + 4). A child slot therefore
     ;; carries PAGE_CID = the child's region page-CID (which region) and
     ;; INNER_OFFSET = the child's ABSOLUTE offset, as every kernel reader
     ;; resolves it (the in-region offset is INNER_OFFSET - region base). A
     ;; cross-slab reader maps PAGE_CID to its copy of that region and
     ;; rebases. Both are addressing: the seal image leaves a slot's head out,
     ;; so they never reach a ;; digest.
     ;; ============================================================

     ;; Collection type-tag values (shared with the host).
     (wasm/global T_VEC      0x12)
     (wasm/global T_LIST     0x13)
     (wasm/global T_ARRAYMAP 0x16)
     (wasm/global T_ATOM     0xA0)
     (wasm/global T_MAP      0xED)
     (wasm/global T_SET      0xEE)
     ;; HAMT-internal node tags (eve's seal node tags).
     (wasm/global T_HAMT_NODE_BITMAP    0x01)
     (wasm/global T_HAMT_NODE_COLLISION 0x03)
     ;; LLRB sorted-map kernel-internal tags (the kernel's sorted
     ;; maps use
     ;; the dedicated rb.vs LLRB impl).
     (wasm/global t-rb-root  0x14)
     (wasm/global T_RB_NODE  0x15)
     (wasm/global T_WBT_NODE 0x19)

     ;; The ExtCID v3 layout's constants are extcid.vs's (EXTCID_*: the own header, the core / slot, the extension, the
     ;; FLAGS bits), spliced into the one kernel module; eve.vs keeps no copy of a width, an offset or a flag value
     ;; (invariant A).
     ;;
     ;; THE SEAL-EQUALITY BITS (MD-1, 2026-10-19): FLAGS bits 6..9 (EXTCID_F_DBL / IDENT / ALIAS / XREP, the mask
     ;; EXTCID_F_SEQ_ALL) say when a seal does NOT decide `=` for what lies beneath a block: slot_store writes them into a
     ;; slot for its child (_slot_image's answer), a seal gathers its slots' into its block's own FLAGS (_ser_slot →
     ;; ThreadUnsafe_EVE_SEAL_BITS). FLAGS is outside every image (a slot's head and a block's own header are never
     ;; hashed), so no seal moves.
     ;;   DBL   a double that is NaN or ±0.0: its image follows its bits, `=` does not (NaN ≠ NaN, 0.0 = -0.0)
     ;;   IDENT a value not imaged by its content: tier 0 / 4 (a rope, fn, atom, regex, var, reader form, handle); a
     ;;         list (its nodes hold their values by reference or as copies); a map root carrying the SORTED bit or a
     ;;         metadata word (a sorted collection's ordered index / comparator box, a record's or deftype's type box —
     ;;         `=` reads the kind there; sorted `=` is never seal-decided, D-MD-4: docs/merkle/sorted-identity.md); an
     ;;         rb / wbt / transient / any other tier-1 block that is not a vector or map; a raw inline kv value; a
     ;;         deferred child a seal could not resolve; an adopted block (eve_block_adopt)
     ;;   ALIAS a scalar whose `=` class has a second encoding: every number but INT32 (a Long is an INT32, an unmarked
     ;;         integral FLOAT64 or a LONG box; a BigInt; a BigDecimal), a keyword FORM 'keyw' (the program keyword is
     ;;         'kwlf'). MEASURED at 8e6eb848c: `(= [5] [5N])`, `(= [5] [(Long/parseLong "5")])` true, sealed apart
     ;;   XREP  a nested vector: `=` equates it with the list of the same items, which seals apart (MEASURED:
     ;;         `(= [[1 2]] [(list 1 2)])` true, sealed apart)
     ;; Equal seals answer `true` unless DBL or IDENT lies beneath either side (EXTCID_F_SEQ_POS); unequal seals answer
     ;; `false` (a user namespace's `=` only) unless any does (EXTCID_F_SEQ_ALL) — eve_seal_eq.

     ;; Block-level field offsets (the body: the type tag at EXTCID_OWN, the payload after it).
     (wasm/global EVE_BLOCK_TYPE_TAG_OFF   256)
     (wasm/global EVE_BLOCK_PAYLOAD_OFF    257)

     ;; init_block_extcid(block_off) — initialize the own header (bytes 0..EXTCID_OWN-1) of a freshly-allocated block,
     ;; every byte written (the builder's full init, rule 12 — a reused block keeps its stale bytes):
     ;;   - 0..15 zero: the collection init that follows writes the block's type-CID there (invariant B), so a block's
     ;;     own header never carries its page-CID — only the slots that reference it do
     ;;   - INNER_OFFSET = block_off (absolute; bytes 20..21 zero), VERSION = EXTCID_VERSION, byte 23 zero
     ;;   - FLAGS = ACTIVE, bytes 28..31 zero
     ;;   - the SHA zero until seal_block runs; the extension (64..255) zero: no EXT, no HAS bit (attest.vs's writers
     ;;     fill it on a record or an atom root)
     (wasm/defn init_block_extcid {:return :none} [block_off]
       (wasm/memory-fill block_off 0 (wasm/global-get EXTCID_OWN) :memory data)
       (wasm/i32-store (wasm/+ block_off (wasm/global-get EXTCID_INNER_OFF)) block_off :memory data)
       (wasm/i32-store8 (wasm/+ block_off (wasm/global-get EXTCID_VERSION_OFF)) (wasm/global-get EXTCID_VERSION)
                        :memory data)
       (wasm/i32-store (wasm/+ block_off (wasm/global-get EXTCID_FLAGS_OFF)) (wasm/global-get EXTCID_F_ACTIVE)
                       :memory data))

     ;; write_block_type_tag(block_off, tag) — write a single-byte
     ;; type-tag at off 256.
     (wasm/defn write_block_type_tag {:return :none} [block_off tag]
       (wasm/i32-store8 (wasm/+ block_off
                          (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF))
                     tag :memory data))

     ;; read_block_type_tag(block_off) → tag — read the single-byte
     ;; type-tag at off 256 of a block.
     (wasm/defn read_block_type_tag [block_off]
       (wasm/i32-load8-u (wasm/+ block_off
                           (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF))
                      :memory data))

;; ------------------------------------------------------------
     ;; THE SEAL IMAGE — what seal_block hashes (IMPL-PLAN.md §2.6, the ExtCID v3 digest).
     ;;
     ;; A block's digest is the SHA-256 of its IMAGE: [type_tag:1][payload] from block + EXTCID_OWN, every slot in it
     ;; replaced by the child's 32-byte image — the SHA field of the slot (EXTCID_SHA_OFF .. +EXTCID_SHA_SIZE: what
     ;; slot_store copied from the child; a DEFERRED slot's computed on demand, _ser_deferred). A slot's head (page-CID,
     ;; INNER_OFFSET, VERSION, FLAGS: addressing — two slabs holding the same content put the children at different
     ;; offsets) never reaches an image: the parent binds each child through those 32 bytes alone (invariant E).
     ;; Bytes between and after the slots (counts, bitmaps, key hashes, kv entries) are content, fed raw. THE PHYSICAL
     ;; SLOT DOES NOT CHANGE: every field stays where it is in memory and in the block; only the hash input is narrower.
     ;; So two byte-different-but-content-identical blocks produce the same SHA-256, the SHA-256 of the WIRE IMAGE
     ;; (WIRE.md §7) eve_block_image cuts and eve_block_adopt rebuilds a block from.
     ;;
     ;; digest(B) = SHA-256(image(B))                         when FLAGS.ATTESTED is clear
     ;; digest(B) = SHA-256(image(B) ‖ hdr[64..191])          when FLAGS.ATTESTED is set (a record, attest.vs)
     ;; The block's own header is outside its digest except that band (invariant F); PREV_ROOT is never in a digest.
     ;;
     ;; ONE WALK. seal_block streams the image through the serializer's walk (_ser_walk / _ser_slot) into SHA-256
     ;; (_seal_sha0); the vec node digest (_vec_leaf_hash) feeds each slot through _ser_slot. The walk only reads the
     ;; block: nothing is masked in place, no addressing byte is parked.
     ;;
     ;; Per-kind slot inventory — the walk's tag dispatch, every position its owner's global:
     ;;   T_LIST root             — 1 slot at LIST_HEAD_OFF
     ;;   T_LIST node             — the next slot at LNODE_NEXT_OFF; its value, always by reference: the slot at
     ;;                             LNODE_HEADER_SIZE (vlen EXTCID_CORE)
     ;;   T_VEC  root             — 2 slots at VEC_TAIL_OFF (tail), VEC_TRIE_OFF (trie)
     ;;   T_VEC  node             — up to 32 slots at VEC_NODE_CHILDREN_OFF + i × EXTCID_CORE (children); its digest
     ;;                             covers its occupied slots (_vec_leaf_hash)
     ;;   T_MAP  root, T_SET root — 1 slot at ROOT_CHILD_OFF (root child). (The T_SET root was hashed raw before unit KR,
     ;;                             2026-10-07: its SHA folded the child's address — two equal sets built in two
     ;;                             orders sealed apart. Its bitmap nodes carry tag 0x01 and walk as
     ;;                             T_HAMT_NODE_BITMAP's children; its collision nodes, tag 0x02, hold no slot and are
     ;;                             hashed whole.)
     ;;   T_HAMT_NODE_BITMAP      — cc slots at NODE_CHILDREN_OFF + i × EXTCID_CORE (cc = popcount(node_bm at
     ;;                             NODE_NODE_BM_OFF)), then each kv VALUE that is a reference (_ser_kv_values)
     ;;   T_HAMT_NODE_COLLISION   — 0 slots; each kv VALUE that is a reference (_ser_kv_values)
     ;;   t-rb-root               — 1 slot at RB_ROOT_NODE_OFF (root_node)
     ;;   T_RB_NODE               — 2 slots at RB_LEFT_OFF (left), RB_RIGHT_OFF (right)
     ;;   T_USER_INSTANCE         — 0 slots (fields are 9 B tagged-value)
     ;;   T_ATOM                  — atom blocks don't go through seal_block.
     ;;   T_ARRAYMAP              — kernel currently routes maps via T_MAP; ArrayMap blocks are not produced here.
     ;; ------------------------------------------------------------

     ;; _sha32_zero(x) → 1 iff the 32 bytes at x + EXTCID_SHA_OFF are zero: a block no seal has run over, or a slot whose
     ;; image is deferred (the core's SHA field is at one place in a block's own header and in a slot)
     (wasm/defn- _sha32_zero [x]
       (wasm/let [s :- :i32 (wasm/+ x (wasm/global-get EXTCID_SHA_OFF))]
         (wasm/= (wasm/bit-or (wasm/bit-or (wasm/i64-load s :memory data) (wasm/i64-load (wasm/+ s 8) :memory data))
                              (wasm/bit-or (wasm/i64-load (wasm/+ s 16) :memory data) (wasm/i64-load (wasm/+ s 24) :memory data)))
                 0N)))

     ;; _slot_sha_deferred(slot, inner) — 1 iff the slot's SHA field is 32 zero bytes and it references a block
     ;; (inner != 0): a slot written under the defer flag (slot_store, L14 C5), whose content image a seal computes on
     ;; demand. An eager slot's image is never all zero for a non-zero child (tier 0 carries the handle at +16 of the
     ;; image); were one so, recomputing it yields the same bytes — the seal is unchanged either way.
     (wasm/defn- _slot_sha_deferred [slot inner]
       (wasm/when (wasm/zero? inner) (wasm/return 0))
       (_sha32_zero slot))

     ;; _seal_emerg_m() → THE SEAL RESERVE's work-state partition (SER_W_SHA bytes from its start), marked held by this
     ;; thread; _seal_emerg_t() → its image-temp partition (SEAL_EMERG_TEMP_OFF on), marked held. An unreachable when the
     ;; reserve cannot be had: no EH1 region could be claimed (the first seal of an id-less instance arriving at
     ;; exhaustion), or this thread already holds the partition (a nested emergency, above). Released by clearing the
     ;; flag; the bytes are left as they are (rule 12).
     (wasm/defn- _seal_emerg_m []
       (wasm/let [r :- :i32 (eh1_seal_reserve)]
         (wasm/when (wasm/bit-or (wasm/zero? r) (wasm/global-get ThreadUnsafe_EVE_SEAL_EMERG_M)) (wasm/unreachable))
         (wasm/global-set ThreadUnsafe_EVE_SEAL_EMERG_M 1)
         r))
     (wasm/defn- _seal_emerg_t []
       (wasm/let [r :- :i32 (eh1_seal_reserve)]
         (wasm/when (wasm/bit-or (wasm/zero? r) (wasm/global-get ThreadUnsafe_EVE_SEAL_EMERG_T)) (wasm/unreachable))
         (wasm/global-set ThreadUnsafe_EVE_SEAL_EMERG_T 1)
         (wasm/+ r (wasm/global-get SEAL_EMERG_TEMP_OFF))))

     ;; seal_block(block_off, payload_size) — the SHA-256 of the block's IMAGE (THE SEAL IMAGE above: [type_tag:1] and the
     ;; payload_size payload bytes from block_off + EXTCID_OWN, each slot as its 32-byte image), followed by the attested
     ;; band hdr[64..191] when the block's FLAGS has ATTESTED, into the block's SHA field (EXTCID_SHA_OFF). Sealing is the
     ;; structural moment a block transitions from "under construction" to "immutable + content-addressed."
     ;; Path-copying mutations seal each new node before installing it in the parent's child slot.
     ;;
     ;; The block's own header is NOT in the hash — that's the addressing region of the block itself — except the
     ;; attested band (invariant F), and neither is any slot's addressing head: value-equality (eval.vs's
     ;; IR_OP_VALUE_EQ, eve_seal_eq comparing the SHA fields) is content-only — `(= [1 2 3] [1 2 3])` returns true
     ;; even when the two vecs were allocated at different block_offs and so their inner children landed at
     ;; different addresses.
     ;;
     ;; THE ATTESTED BRANCH (A1 ↔ A2 contract, HEADER-RESTORE-STATUS.md A1 2026-10-23 8:35 PM ET §2). FLAGS is read at
     ;; entry. ATTESTED clear: SHA-256(image), a T_VEC node (payload_size = VEC_NODE_PAYLOAD) by its kept stream
     ;; (_vec_leaf_hash). ATTESTED set: SHA-256(image ‖ the EXTCID_ATTEST_SIZE bytes at EXTCID_ATTEST_OFF), one stream,
     ;; the band read at seal time, for every tag (an ATTESTED block never takes the vector stream). seal_block writes
     ;; the digest and, in FLAGS, only the seal-equality bits (EXTCID_F_SEQ_ALL, gathered from the block's slots by the
     ;; walk — _seal_bits_store; a vec node's digest stores its own); ACTIVE, the HAS bits, EXT, ATTESTED and bits
     ;; 12..31 are left as found, and bytes 64..255 are never written. (attest.vs seal_block_attested, which makes a
     ;; block ATTESTED, hashes through _seal_sha0 itself: its digest comes before its claim.)
     ;; THE SEAL MISS (ThreadUnsafe_EVE_SER_MISS, above): a walk that met a deferred slot whose child is not resident
     ;; folded 32 zero bytes for it — a digest of no content. seal_block never keeps one: it takes the miss and faults the
     ;; child in (_ser_miss_serve: eve_slot_child, THE PAGE FAULT the row's pg_* guard serves before it retries the row),
     ;; then seals again. A builder meets such a slot only by COPYING slot bytes out of a block another slab wrote (a path
     ;; copy of an adopted node — hamt.vs rebuild_*, collision_*, make_two_entry_node; vec.vs push_tail, pop_tail_leaf,
     ;; trie_assoc_n, vec_copy_leaf_range, vec_slice_right; hm_persistent's seal of a transient's copied root slot): a
     ;; slot this slab wrote (slot_store) names a child it resolved when it wrote it. Every row reaching those builders reads the source node's children through
     ;; eve_slot_child and is guarded already (program_runtime.vs THE PAGE FAULT'S CATCH SITE). The pending seals
     ;; (coll_seal_pending, sstruct_seal_pending) run from any slot_store, guarded or not, and so never fault: over a miss
     ;; they publish nothing and hand it up.
     (wasm/defn seal_block {:return :none} [block_off payload_size]
       (wasm/block done
         (wasm/loop again
           (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
           (_seal_block_walk block_off payload_size)
           (wasm/br-if done (wasm/zero? (_ser_miss_serve)))
           (wasm/br again))))

     ;; _ser_miss_serve() → 1 when THE SEAL MISS was served (its child resolves now: walk again), 0 when there was none.
     ;; The miss is taken (cleared) first; eve_slot_child answers the child, or throws THE PAGE FAULT — nothing is held
     ;; across the throw: the walk's work block was freed before this runs. A deferred slot carries no scalar band, so
     ;; the block pages' box refault never answers for it: a child it answers is one eve_slot_resolve finds now.
     (wasm/defn- _ser_miss_serve []
       (wasm/let [s :- :i32 (wasm/global-get ThreadUnsafe_EVE_SER_MISS)]
         (wasm/when (wasm/zero? s) (wasm/return 0))
         (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
         (wasm/>u (eve_slot_child s) 0)))

     ;; _seal_block_walk(block_off, payload_size) — one seal: the digest (THE SEAL IMAGE) into the SHA field, as above;
     ;; a miss is left in ThreadUnsafe_EVE_SER_MISS for the caller.
     (wasm/defn- _seal_block_walk {:return :none} [block_off payload_size]
       (wasm/let [f :- :i32 (wasm/i32-load (wasm/+ block_off (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)]
         (wasm/global-set ThreadUnsafe_EVE_SEAL_BITS 0)
         (wasm/when (wasm/zero? (wasm/bit-and f (wasm/global-get EXTCID_F_ATTESTED)))
           ;; SEAL AT THE CROSSING (wave-8 P5 prototype; the section THE PENDING COLLECTION SEAL below): a collection
           ;; block — a map root, a HAMT bitmap or collision node, a list root or node, a vector root or node — is not
           ;; sealed where it is built. Its SHA field is written as 32 zero bytes, PENDING, and whatever needs its digest
           ;; seals it then, once (coll_seal_pending). Before (U1) only a T_VEC block under the defer flag was left
           ;; pending. Deferred only when the on-demand seal (over _blk_payload's size) hashes exactly what this call
           ;; would: the sizes agree, or the block is a vec node sealed by its stream (VEC_NODE_PAYLOAD: the stream
           ;; covers its occupied slots, which is _blk_payload's cut — hamt.vs _cc_seal holds the two equal). Anything
           ;; else is sealed here as before. An ATTESTED block is never deferred.
           (wasm/when (coll_pending_p block_off 0)
             (wasm/when (wasm/bit-or (wasm/bit-and (wasm/= (read_block_type_tag block_off) (wasm/global-get T_VEC))
                                                   (wasm/= payload_size (wasm/global-get VEC_NODE_PAYLOAD)))
                                     (wasm/= (_blk_payload block_off) payload_size))
               (vec_mark_pending block_off)
               (wasm/return)))
           ;; A T_VEC interior / leaf node hashes through its kept stream — the image of its occupied slots — and keeps
           ;; the stream state in its tail record so the next append hashes one slot, not the node.
           (wasm/when (wasm/bit-and (wasm/= (read_block_type_tag block_off) (wasm/global-get T_VEC))
                                    (wasm/= payload_size (wasm/global-get VEC_NODE_PAYLOAD)))
             (_vec_leaf_hash block_off 0 (vec_node_occupied block_off))
             (wasm/return)))
         (_seal_sha0 block_off payload_size (wasm/+ block_off (wasm/global-get EXTCID_SHA_OFF)) 0)
         (_seal_bits_store block_off)))

     ;; _seal_bits_store(blk) — the seal-equality bits the walk gathered (ThreadUnsafe_EVE_SEAL_BITS) into blk's own
     ;; FLAGS, every other bit kept: FLAGS is never hashed, so no seal moves.
     ;; D10 (model-migration scope §7, Phase 3): FLAGS has a second writer, attest.vs _ats_claim, which sets EXT /
     ;; ATTESTED / HAS bits with one CAS on the same word (root_stamp on a published atom root; a deferred vector seal,
     ;; vec_seal_pending, can seal such a root after it is published). A plain load-then-store here could drop bits a
     ;; claim set between the two, so this is _ats_claim's CAS loop: only the SEQ bits change, every other bit a racing
     ;; writer set is kept, and a lost CAS retries. MEASURED before: a plain i32-load / i32-store (census D10).
     (wasm/defn- _seal_bits_store {:return :none} [blk]
       (wasm/let [a :- :i32 (wasm/+ blk (wasm/global-get EXTCID_FLAGS_OFF))
               fl :- :i32 0]
         (wasm/block done
           (wasm/loop again
             (wasm/set! fl (ks_atomic_load32 a))
     ;; IN THE PLAINTEXT DOMAIN (lane M struct-defect, 2026-11-16): FLAGS lies inside a block — class (d) of ks.vs —
     ;; and every reader of it is a lowered load, so the load and the CAS go through ks.vs ks_atomic_load32 /
     ;; ks_atomic_cas32, which translate the keystream. MEASURED before, with raw atomics, on kernel.wasm 950b8a43…
     ;; under ks_enable (docs/vs-flat-analysis/spikes/struct-defect/probes/ksbits.py): 1 of 24 vector roots carried its
     ;; bits — a `[0.0]` root read 0x1, 0x101, 0x201 … where 0x141 (DBL | ALIAS) belongs, an `[7]` root 0x101, 0x181,
     ;; 0x301 … where 0x1 does — and eve_seal_eq answered 1 for two `[0.0]` roots (DBL lost: a NaN would be `=`).
     ;; The raw CAS computed (ciphertext & ~SEQ) | bits, which reads back as bits XOR the keystream's bits 6..9.
             (wasm/br-if done
               (wasm/= (ks_atomic_cas32 a fl
                         (wasm/bit-or (wasm/bit-and fl (wasm/bit-xor (wasm/global-get EXTCID_F_SEQ_ALL) -1))
                                      (wasm/global-get ThreadUnsafe_EVE_SEAL_BITS)))
                       fl))
             (wasm/br again)))))

     ;; _seal_bits_or(b) — b into the bits the walk in progress gathers.
     (wasm/defn- _seal_bits_or {:return :none} [b]
       (wasm/global-set ThreadUnsafe_EVE_SEAL_BITS (wasm/bit-or (wasm/global-get ThreadUnsafe_EVE_SEAL_BITS) b)))

     ;; _seal_sha0(blk, payload_size, out) — blk's digest (THE SEAL IMAGE: _ser_walk, then the attested band when blk's
     ;; FLAGS has ATTESTED) into the 32 bytes at out, nothing of blk written: seal_block's general arm (out = blk's SHA
     ;; field), the adopt path's check of a rebuilt block, hamt.vs's canonical verifier, attest.vs eve_seal_verify.
     ;; Thread-safety: the stream state is call-local — rt_alloc_manual (SER_W_SHA bytes, freed before return — rule
     ;; 12), never a fixed address. F12: on the exhaustion sentinel the seal runs on the retained emergency block under
     ;; its spinlock instead of trapping — a seal never fails. The unreachable remains for the one case with no graceful
     ;; form: the emergency block itself cannot be made, which requires the first seal in a slab to arrive when 2 KB
     ;; cannot be allocated at all — no block could have been built to seal.
     ;; band: the EXTCID_ATTEST_SIZE attested bytes to hash after the image, wherever they lie (attest.vs
     ;; seal_block_attested digests a record before it claims the header), or 0: blk's own, when its FLAGS say ATTESTED.
     ;; A digest over THE SEAL MISS is no digest: the caller cleared the word, and reads it before it uses out.
     (wasm/defn- _seal_sha0 {:return :none} [blk payload_size out band]
       (wasm/let [w :- :i32 (rt_alloc_manual (size_to_class (wasm/global-get SER_W_SHA)))
               emerg :- :i32 0]
         (wasm/when (wasm/< w 0)
           (wasm/set! w (_seal_emerg_m))
           (wasm/set! emerg 1))
         (sha256_stream_init w)
         (_ser_walk w 1 blk payload_size)
         (wasm/when (wasm/zero? band)
           (wasm/when (wasm/bit-and (wasm/i32-load (wasm/+ blk (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                    (wasm/global-get EXTCID_F_ATTESTED))
             (wasm/set! band (wasm/+ blk (wasm/global-get EXTCID_ATTEST_OFF)))))
         (wasm/when band (sha256_stream_update w band (wasm/global-get EXTCID_ATTEST_SIZE)))
         (sha256_stream_final w out)
         (wasm/if emerg
           (wasm/global-set ThreadUnsafe_EVE_SEAL_EMERG_M 0)
           (wasm/drop (free_block_off w)))))

     ;; ============================================================
     ;; The INCREMENTAL vec node digest: there is no full re-seal of a full node per conj. MEASURED (v2, with full
     ;; re-seals): 21 of 24 timed samples inside SHA-256 over the whole node on every push.
     ;;   digest(node) = SHA-256( [tag:1][flags:4][pad:4]
     ;;                           ++ for each occupied slot i (0..n-1): image(slot_i) )
     ;; — THE SEAL IMAGE of the node (image(slot) is _ser_slot's: the child's 32-byte image), cut at the last occupied
     ;; slot: a partial node's digest does not depend on how many empty slots its allocation holds (an exact-size tail
     ;; leaf and a full one with the same elements seal alike). The stream state is kept so an append hashes at most
     ;; two slots and a finalize — never the node again. Every reader of a digest sees a sealed block: nothing is
     ;; deferred.
     ;;
     ;; WHERE THE STREAM STATE LIVES (invariant K): in a RECORD just past the node's last slot,
     ;;   r = node + VEC_NODE_CHILDREN_OFF + cap × EXTCID_CORE (cap = eve_vec_node_cap),
     ;; inside the allocation and outside every digest; the node's own header bytes 64..255 stay zero (invariant G).
     ;; The record (VLH_SIZE = 53 B):
     ;;   r+0   H[8]  32 B  the SHA-256 chaining value after slot n-1
     ;;   r+32  n     i32   the slots it covers — always EVEN: the stream 9 + 32n bytes then leaves exactly 9 pending
     ;;                     (an odd n would leave 41, which the 55-B minimum tail room cannot hold beside the rest)
     ;;   r+36  tag   8 B   the first 8 bytes of the digest the node carried when the record was written: the record
     ;;                     is valid only while the node still carries it, so a fresh, cloned or stale-tailed node
     ;;                     (rule 12: blocks come back as-is) restarts
     ;;   r+44  buf   9 B   the stream's pending bytes
     ;; A digest of `to` slots resumes from the record when it covers `from` or `from − 1` slots and records the state
     ;; at the even count to & ~1 (one SHA-256 block holds two images, so the resumed walk of at most two slots costs
     ;; the compressions one slot from an odd state would).
     ;; MEASURED tail room per class [alloc.vs size_to_class; cap = min(32, (size − 265) >> 6)]: class 7 (576 B) cap
     ;; 4 · class 8 (832) cap 8 · class 9 (1088) cap 12 · class 10 (1600) cap 20 · class 11 (2112) cap 28: 55 B each;
     ;; class 12 (3200) cap 32: 887 B; class 13 (4224): 1,911 B; class 14 (10240): 7,927 B. 53 ≤ 55: every node keeps
     ;; its record.
     ;; ============================================================
     (wasm/global VLH_H       0)
     (wasm/global VLH_N      32)
     (wasm/global VLH_TAG    36)
     (wasm/global VLH_BUF    44)
     (wasm/global VLH_BUFLEN  9)    ;; the pending bytes at an even count (9 + 32n ≡ 9 mod 64)
     (wasm/global VLH_SIZE   53)    ;; the record's bytes

     ;; vec_node_occupied(node) — one past the last slot in use (a written slot carries VERSION at +EXTCID_VERSION_OFF;
     ;; an empty one is all zero).
     (wasm/defn vec_node_occupied [node]
       (wasm/let [n :- :i32 (eve_vec_node_cap node)]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/zero? n))
             (wasm/br-if d (wasm/i32-load8-u (wasm/+ node (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                                                  (wasm/+ (wasm/* (wasm/- n 1) (wasm/global-get EXTCID_CORE))
                                                                          (wasm/global-get EXTCID_VERSION_OFF))))
                                             :memory data))
             (wasm/set! n (wasm/- n 1))
             (wasm/br l)))
         n))

     ;; _vec_rec(node) — the address of node's stream record (past its last slot)
     (wasm/defn- _vec_rec [node]
       (wasm/+ node (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                            (wasm/* (eve_vec_node_cap node) (wasm/global-get EXTCID_CORE)))))

     ;; vec_leaf_hash(node, from, to) — extend the node's kept stream from slot `from` to slot `to` (from = 0 restarts
     ;; it at the header) and write the digest of slots 0..to-1 into the node's SHA field.
     (wasm/defn vec_leaf_hash {:return :none} [node from to]
       ;; THE PENDING VECTOR SEAL (U1): under the defer flag the node is left pending; its digest is computed on demand
       ;; (a pending node's stream restarts from slot 0: _vec_leaf_hash resumes only over a sealed digest)
       (wasm/when (_vec_defer_p node)
         (vec_mark_pending node)
         (wasm/return))
       (_vec_leaf_hash node from to))

     ;; vec_leaf_append_hash(node, n) — slot n-1 was just written: extend the kept stream by it when the record holds
     ;; slots 0..n-2 (or 0..n-3), else rebuild (_vec_leaf_hash makes that test against the record).
     (wasm/defn vec_leaf_append_hash {:return :none} [node n]
       (wasm/when (_vec_defer_p node)   ;; THE PENDING VECTOR SEAL (U1), as vec_leaf_hash
         (vec_mark_pending node)
         (wasm/return))
       (_vec_leaf_hash node (wasm/- n 1) n))

     ;; ── THE PENDING VECTOR SEAL (U1, perf-1brc-vanilla 2026-10-25) ────────────────────────────────────────────────
     ;; Under this thread's defer flag (ThreadUnsafe_EVE_DEFER_SEAL) a T_VEC block — a root or a node — is not sealed:
     ;; its SHA field is written as 32 zero bytes, PENDING, and its slots are deferred slots (slot_store under the flag).
     ;; A linear construction (vec.vs vec_conj_lin) runs under the flag, so a vector pays its digest once, when something
     ;; needs it, not on every push. Whatever needs the digest seals the block then: _slot_image (a parent's slot image,
     ;; a key's kmap.vs tkr, _ser_deferred) and hamt.vs _cc_seal call coll_seal_pending first; that seal folds the block's
     ;; deferred slots on demand (_ser_slot → _ser_deferred → _slot_image → here again for a pending child), so a pending
     ;; tree seals top-down into the bytes the eager tree had. eve_seal_eq answers -1 (walk) for a zero SHA. An ATTESTED
     ;; block never defers. MEASURED before this (the vanilla 1BRC fold, 200k rows, serial, ExtCID v2): 26 % of the
     ;; process in SHA-256, 95 % of it the linear conj's per-push seals (the root re-sealed, the leaf stream extended, the
     ;; child imaged — per push).
     ;; _vec_defer_p(blk) — P5: a vector node is left pending (not only under the defer flag) unless ATTESTED, when it is
     ;; a kind the on-demand seal recognises (coll_pending_p's kind test: a block left pending that no reader would seal
     ;; would carry a zero digest for ever)
     (wasm/defn- _vec_defer_p [blk]
       (wasm/bit-and (wasm/zero? (wasm/bit-and (wasm/i32-load (wasm/+ blk (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                               (wasm/global-get EXTCID_F_ATTESTED)))
                     (coll_pending_p blk 0)))
     ;; vec_mark_pending(blk) — the PENDING marker: the builder writes blk's SHA field as 32 zero bytes (a field the
     ;; builder initialises, not a scrub: a path copy or a reused block may hold a stale digest there — rule 12)
     (wasm/defn- vec_mark_pending {:return :none} [blk]
       (wasm/memory-fill (wasm/+ blk (wasm/global-get EXTCID_SHA_OFF)) 0 (wasm/global-get EXTCID_SHA_SIZE) :memory data))

     ;; ── THE PENDING COLLECTION SEAL (wave-8 P5 prototype, docs/wave8-perf/P5-seal.md) ─────────────────────────────
     ;; A collection block is sealed when its identity is asked for — a parent's slot image (_slot_image: `=` of a
     ;; parent, a key's canon, an atom's commit), `=` by seal (eve_seal_eq), the hash memo, a verifier, the canon
     ;; checker — not when it is built. MEASURED before (stack samples, shipped pair f7a16406, 130 a row): a map assoc
     ;; loop had sha256_stream_update on the stack in 32 % of samples and seal_block in 43 %. eve's own builders already
     ;; work this way (vendor/eve eve.digest: the digest computed on first need and latched write-once).
     ;; PENDING is the SHA field's FIRST WORD reading zero (an atomic load, ks.vs class (d)); the on-demand seal is the
     ;; PUBLISHED seal (_sst_seal_publish, K2): the image hashed into call-local state, words 1..3 stored, word 0 LAST
     ;; with one atomic store, the seal-equality bits by _seal_bits_store's CAS. Two threads sealing one pending block
     ;; write the same bytes; a reader that sees word 0 non-zero sees the whole digest.
     ;; coll_pending_p(blk, want) → 1 iff blk is its own ExtCID-headed block (INNER_OFFSET = blk, the test _slot_image's
     ;; tier 1 makes) of a collection kind sealed on demand — CID a map root's, a HAMT node's, a list root's or node's, a
     ;; vec root's or node's; tag T_MAP, T_HAMT_NODE_BITMAP, T_HAMT_NODE_COLLISION, T_LIST or T_VEC; an allocation that
     ;; holds a header (288 B) — and, when want is non-zero, its SHA's first word reads zero (atomically): PENDING. With
     ;; want 0 it answers the kind alone (seal_block: a builder's block may hold a stale digest until it is marked). The
     ;; cheapest test leads: the CID word. (In vec_is_pending's place, so every later function keeps its index.)
     (wasm/defn coll_pending_p [blk want]
       (wasm/let [lo :- :i64 0N
               tag :- :i32 0]
         (wasm/when (wasm/<u blk (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/>u blk (wasm/- (wasm/* (wasm/memory-size) 65536) 288)) (wasm/return 0))
         (wasm/set! lo (wasm/i64-load blk :memory data))
         (wasm/when (wasm/bit-and
                      (wasm/bit-and (wasm/bit-and (wasm/not= lo (wasm/global-get MAP_ROOT_CID_LO))
                                                  (wasm/not= lo (wasm/global-get HAMT_NODE_CID_LO)))
                                    (wasm/bit-and (wasm/not= lo (wasm/global-get LIST_ROOT_CID_LO))
                                                  (wasm/not= lo (wasm/global-get LIST_NODE_CID_LO))))
                      (wasm/bit-and (wasm/not= lo (wasm/global-get VEC_ROOT_CID_LO))
                                    (wasm/not= lo (wasm/global-get VEC_NODE_CID_LO))))
           (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i32-load (wasm/+ blk (wasm/global-get EXTCID_INNER_OFF)) :memory data) blk)
           (wasm/return 0))
         (wasm/set! tag (read_block_type_tag blk))
         (wasm/when (wasm/zero? (wasm/bit-or (wasm/bit-or (wasm/= tag (wasm/global-get T_MAP)) (wasm/= tag (wasm/global-get T_LIST)))
                                             (wasm/bit-or (wasm/= tag (wasm/global-get T_VEC))
                                                          (wasm/bit-or (wasm/= tag (wasm/global-get T_HAMT_NODE_BITMAP))
                                                                       (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))))))
           (wasm/return 0))
         (wasm/when (wasm/<u (eve_block_alloc_size blk) 288) (wasm/return 0))
         (wasm/when (wasm/zero? want) (wasm/return 1))
         (wasm/= (ks_atomic_load64 (wasm/+ blk (wasm/global-get EXTCID_SHA_OFF))) 0N)))
     ;; coll_seal_pending(blk) — a pending collection block sealed now (the PUBLISHED seal over _blk_payload's size),
     ;; with the defer flag off for the seal and the walk's seal-equality accumulator kept across it: this seal may run
     ;; INSIDE another block's seal walk (_ser_deferred → _slot_image → here), which reads the nested block's bits
     ;; through _slot_image's tier 1. Its own deferred slots fold on demand (_ser_slot → _ser_deferred), so a pending
     ;; tree seals top-down into the bytes the eager tree had. A sealed block, any other block, or one _blk_payload
     ;; cannot size: nothing. (In vec_seal_pending's place — U1's pending vector seal, which this generalizes.)
     ;; THE PAD IS CONTENT (Act 5 BUILD 3b, X3c / U8): a vec root's +269 word is the pad every root builder writes 0 (vec.vs
     ;; VEC_PAD_OFF), so nothing is saved, zeroed and put back around the seal. THE SEAL MISS: over a miss blk stays
     ;; pending (_sst_seal_publish writes nothing) and the miss is HANDED UP: the outer walk's own, when it had one, else
     ;; this one. So a miss at any depth reaches the walk that started, every block between stays pending, and a sibling
     ;; that needed no missing child is sealed for good. Never faults: a slot_store outside any guard may run it.
     (wasm/defn coll_seal_pending {:return :none} [blk]
       (wasm/let [p :- :i32 0
               prev :- :i32 0
               bits :- :i32 0
               miss :- :i32 0]
         (wasm/when (wasm/zero? (coll_pending_p blk 1)) (wasm/return))
         (wasm/set! p (_blk_payload blk))
         (wasm/when (wasm/< p 0) (wasm/return))
         (wasm/set! bits (wasm/global-get ThreadUnsafe_EVE_SEAL_BITS))
         (wasm/set! miss (wasm/global-get ThreadUnsafe_EVE_SER_MISS))
         (wasm/set! prev (eve_defer_seal_set 0))
         (_sst_seal_publish blk p)
         (wasm/drop (eve_defer_seal_set prev))
         (wasm/when miss (wasm/global-set ThreadUnsafe_EVE_SER_MISS miss))
         (wasm/global-set ThreadUnsafe_EVE_SEAL_BITS bits)))

     ;; (THE PENDING LIST SEAL, `list_seal_pending`, stood here for list.vs list_rest's fresh root — GEOMEAN-LEVERS §4.2 P5
     ;; — a LIST_ROOT block, which coll_seal_pending seals. After coll_seal_pending it had nothing to do, until a seal
     ;; could end over THE SEAL MISS: on a root left pending its _seal_block_walk would take the block for a builder's and
     ;; mark it pending again, over a digest another thread may just have published. Deleted 2026-12-25; its two places
     ;; hold the next two.)

     ;; _image_unsealed(dst, c) → the seal-equality bits: the 32-byte image of an ExtCID-headed block c whose own SHA reads
     ;; zero after its pending seal ran (_slot_image's tier 1), written at dst. A LOCAL block of a kind sealed on demand is
     ;; one its seal left pending over THE SEAL MISS: 32 zero bytes and no bit, a deferred slot's content — the miss is
     ;; handed up already, and the parent's seal computes both; of any other kind (a transient) nothing seals it: the
     ;; zeros, with IDENT, as before. A block on an ADOPTED page was still pending when its page was cut (vs.base.net.pages
     ;; save!, stores written between 2026-12-09 and 2026-12-25): its digest is computed here from its content, for this
     ;; reader alone, with IDENT, for its bits were never gathered into its FLAGS; a miss under it is handed up as
     ;; coll_seal_pending's. (A page adopted at the very address its writer had it reads as local, its INNER_OFFSET its
     ;; own: coll_seal_pending seals such a block in place, into the digest computed here.) A block no size is known for (a
     ;; slab struct, whose shape record is another slab's) keeps the zeros, with IDENT. (In list_is_pending's place: every
     ;; later function keeps its index.)
     (wasm/defn- _image_unsealed [dst c]
       (wasm/let [p :- :i32 -1
               prev :- :i32 0
               bits :- :i32 0
               miss :- :i32 0]
         (wasm/memory-fill dst 0 (wasm/global-get EXTCID_SHA_SIZE) :memory data)
         (wasm/when (wasm/= (wasm/i32-load (wasm/+ c (wasm/global-get EXTCID_INNER_OFF)) :memory data) c)
           (wasm/return (wasm/if (wasm/bit-or (coll_pending_p c 1) (_sst_is_pending c)) 0 (wasm/global-get EXTCID_F_IDENT))))
         (wasm/set! p (_blk_payload c))
         (wasm/when (wasm/< p 0) (wasm/return (wasm/global-get EXTCID_F_IDENT)))
         (wasm/set! bits (wasm/global-get ThreadUnsafe_EVE_SEAL_BITS))
         (wasm/set! miss (wasm/global-get ThreadUnsafe_EVE_SER_MISS))
         (wasm/set! prev (eve_defer_seal_set 0))
         (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
         (_seal_sha0 c p dst 0)
         (wasm/drop (eve_defer_seal_set prev))
         (wasm/global-set ThreadUnsafe_EVE_SEAL_BITS bits)
         (wasm/when (wasm/global-get ThreadUnsafe_EVE_SER_MISS)
           (wasm/when miss (wasm/global-set ThreadUnsafe_EVE_SER_MISS miss))
           (wasm/memory-fill dst 0 (wasm/global-get EXTCID_SHA_SIZE) :memory data)
           (wasm/return 0))
         (wasm/global-set ThreadUnsafe_EVE_SER_MISS miss)
         (wasm/global-get EXTCID_F_IDENT)))
     ;; eve_seal_now(blk) — THE CROSSING'S SEAL: a pending collection block or slab struct sealed now, its miss SERVED —
     ;; the child faulted in and the seal run again until there is none. It throws THE PAGE FAULT, holding nothing, so
     ;; only a guarded row calls it (program_runtime.vs pg_seal_now: rt-child-image, rt-slot-text, rt-kstat-slot).
     ;; A block still unsealed after that lies on an adopted page (_image_unsealed): its image is made once here, for its
     ;; misses alone, so the row's own image of it meets none. A sealed block or any other value: nothing. Answers 0.
     ;; (In list_seal_pending's place: every later function keeps its index.)
     (wasm/defn eve_seal_now [blk]
       (wasm/let [t :- :i32 0]
         (wasm/when (wasm/<u blk (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/>u blk (wasm/- (wasm/* (wasm/memory-size) 65536) 288)) (wasm/return 0))
         (wasm/when (wasm/zero? (_hdr_live blk)) (wasm/return 0))
         (wasm/block done
           (wasm/loop again
             (wasm/br-if done (wasm/not= (wasm/i64-load (wasm/+ blk (wasm/global-get EXTCID_SHA_OFF)) :memory data) 0N))
             (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
             (coll_seal_pending blk)
             (sstruct_seal_pending blk)
             (wasm/when (wasm/bit-and (wasm/zero? (wasm/global-get ThreadUnsafe_EVE_SER_MISS))
                                      (wasm/= (wasm/i64-load (wasm/+ blk (wasm/global-get EXTCID_SHA_OFF)) :memory data) 0N))
               (wasm/set! t (rt_alloc_manual (size_to_class (wasm/global-get EXTCID_CORE))))
               (wasm/when (wasm/> t 0)
                 (wasm/drop (_slot_image t blk))
                 (wasm/drop (free_block_off t))))
             (wasm/br-if done (wasm/zero? (_ser_miss_serve)))
             (wasm/br again)))
         0))

     ;; ── THE PENDING STRUCT SEAL (c-speed U2.1 K6b; PLAN.md §2.B 2 "Content address" and B-1.0) ──────────────────────
     ;; No seal ever ran over a slab struct (sstruct.vs: init_block_extcid writes its SHA field as 32 zero bytes, and no
     ;; builder seals), so _slot_image's tier 1 copied the zero SHA into every parent slot: every struct, and every tuple,
     ;; carried ONE digest — an atom CAS compared equal digests across different values (a lost update), and a hash memo
     ;; keyed by digest collided. MEASURED (u2/rigs/k6a.log): two structs of different content imaged A == B == zero. A
     ;; struct is now sealed at its first image read, once, as a pending vector is (vec_seal_pending): a T_SSTRUCT block
     ;; whose SHA field is all zero is PENDING. Its digest is THE SEAL IMAGE of its body (_ser_walk's T_SSTRUCT arm,
     ;; _ser_struct): [tag][flags][pad][shape] and each field's own bytes in the shape's order, a REF field as its slot's
     ;; 32-byte image — the alignment gaps and the tail padding to the stride, which no builder writes (rule 12: stale
     ;; bytes, never zeroed), left out. So equal content seals equal and different content apart. The in-place writers
     ;; (sstruct.vs struct_put*, struct_set_mut) are the builder's, before the block is published and imaged; a write
     ;; after the first image read is not re-sealed. Two threads sealing one pending struct write the same bytes.
     ;; _sst_is_pending(blk) → 1 iff blk is a slab struct (sstruct.vs: CID word 0, its own offset @+16 — tally.vs tl_edges'
     ;; test — tag T_SSTRUCT @+256, an allocation of at least 288 B: tier 1's own bound) whose SHA's FIRST WORD reads zero.
     ;; On every image read (_slot_image), so the cheapest test leads: CID word 0 is non-zero for every collection, box,
     ;; string and FORM frame, one load (blk + 288 inside the memory, proved first, covers every word read here).
     ;; THE PUBLISHED SEAL (K2, STATUS-CLOJURE-RUNTIME entry 5 B (2)): word 0 is read with one atomic load, and the seal
     ;; (_sst_seal_publish) stores it LAST, after words 1..3 — so a struct whose word 0 is zero is pending whatever its tail
     ;; holds, and a non-zero word 0 means the whole digest is in place. Before, the test was _sha32_zero over all four
     ;; words and the seal 32 plain byte stores: a reader on another thread between the first store and the last took the
     ;; half-written digest for sealed and copied it (kernel_direct_sstruct_seal_publish.py p1). The SHA field is a
     ;; class-(d) word (ks.vs: block bytes under the keystream; atomics are never lowered), so the atomic load and store
     ;; are ks.vs's ks_atomic_load64 / ks_atomic_store64, which translate the domain as the lowered plain accesses do.
     (wasm/defn- _sst_is_pending [blk]
       (wasm/when (wasm/<u blk (wasm/global-get HEADER_SIZE)) (wasm/return 0))
       (wasm/when (wasm/>u blk (wasm/- (wasm/* (wasm/memory-size) 65536) 288)) (wasm/return 0))
       (wasm/when (wasm/i32-load blk :memory data) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i32-load (wasm/+ blk 16) :memory data) blk) (wasm/return 0))
       (wasm/when (wasm/not= (read_block_type_tag blk) (wasm/global-get T_SSTRUCT)) (wasm/return 0))
       (wasm/when (wasm/<u (eve_block_alloc_size blk) 288) (wasm/return 0))
       (wasm/= (ks_atomic_load64 (wasm/+ blk (wasm/global-get EXTCID_SHA_OFF))) 0N))
     ;; _sst_seal_publish(blk, payload_size) — seal_block's general arm for a pending struct, the digest PUBLISHED (K2):
     ;; THE SEAL IMAGE is hashed as _seal_sha0 hashes it (the stream state call-local, F12's reserve on exhaustion) but
     ;; finalized into the stream state's own first 32 bytes — sha256_stream_final reads each state word before it writes
     ;; that word's bytes, so the state is its own output — then stored into the block's SHA field: words 1..3 first,
     ;; word 0 LAST with one atomic store (ks_atomic_store64: the field is keystreamed block bytes, ks.vs class (d)).
     ;; _sst_is_pending's atomic load of word 0 (ks_atomic_load64) pairs with it: a reader that sees word 0
     ;; non-zero sees the three words stored before it; one that sees zero seals the block itself and writes the same
     ;; bytes (two threads sealing one pending struct still write the same bytes). The seal-equality bits are stored as
     ;; seal_block stores them (_seal_bits_store), after the digest. A struct is never deferred and never a T_VEC, so
     ;; seal_block's two other arms do not apply here. THE SEAL MISS is cleared before the walk; one met by it means the
     ;; stream hashed 32 zero bytes for a child: nothing of it is stored, blk stays pending, and the miss is left for the
     ;; caller. So a thread that cannot reach a child never writes over the seal of one that can.
     (wasm/defn- _sst_seal_publish {:return :none} [blk payload_size]
       (wasm/let [w :- :i32 (rt_alloc_manual (size_to_class (wasm/global-get SER_W_SHA)))
               emerg :- :i32 0
               sha :- :i32 (wasm/+ blk (wasm/global-get EXTCID_SHA_OFF))]
         (wasm/when (wasm/< w 0)
           (wasm/set! w (_seal_emerg_m))
           (wasm/set! emerg 1))
         (wasm/global-set ThreadUnsafe_EVE_SEAL_BITS 0)
         (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
         (sha256_stream_init w)
         (_ser_walk w 1 blk payload_size)
         (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_EVE_SER_MISS))
           (wasm/when (wasm/bit-and (wasm/i32-load (wasm/+ blk (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                    (wasm/global-get EXTCID_F_ATTESTED))
             (sha256_stream_update w (wasm/+ blk (wasm/global-get EXTCID_ATTEST_OFF)) (wasm/global-get EXTCID_ATTEST_SIZE)))
           (sha256_stream_final w w)
           (wasm/i64-store (wasm/+ sha 8) (wasm/i64-load (wasm/+ w 8) :memory data) :memory data)
           (wasm/i64-store (wasm/+ sha 16) (wasm/i64-load (wasm/+ w 16) :memory data) :memory data)
           (wasm/i64-store (wasm/+ sha 24) (wasm/i64-load (wasm/+ w 24) :memory data) :memory data)
           (ks_atomic_store64 sha (wasm/i64-load w :memory data)))
         (wasm/if emerg
           (wasm/global-set ThreadUnsafe_EVE_SEAL_EMERG_M 0)
           (wasm/drop (free_block_off w)))
         (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_EVE_SER_MISS)) (_seal_bits_store blk))))
     ;; sstruct_seal_pending(blk) — a pending slab struct sealed now (_sst_seal_publish over its body: payload stride − 1
     ;; bytes past the tag), with the defer flag off and the walk's seal-equality accumulator kept across it, as
     ;; vec_seal_pending (this seal may run inside another block's seal walk). A body the block cannot hold (a stride
     ;; past its allocation) is left unsealed. Any other block: nothing.
     (wasm/defn sstruct_seal_pending {:return :none} [blk]
       (wasm/let [prev :- :i32 0
               bits :- :i32 0
               miss :- :i32 0
               stride :- :i32 0]
         (wasm/when (wasm/zero? (_sst_is_pending blk)) (wasm/return))
         (wasm/set! stride (shape_stride (struct_shape blk)))
         (wasm/when (wasm/<u stride 8) (wasm/return))
         (wasm/when (wasm/>u (wasm/+ 256 stride) (eve_block_alloc_size blk)) (wasm/return))
         (wasm/set! bits (wasm/global-get ThreadUnsafe_EVE_SEAL_BITS))
         (wasm/set! miss (wasm/global-get ThreadUnsafe_EVE_SER_MISS))   ;; kept, or this seal's own handed up (coll_seal_pending)
         (wasm/set! prev (eve_defer_seal_set 0))
         (_sst_seal_publish blk (wasm/- stride 1))
         (wasm/drop (eve_defer_seal_set prev))
         (wasm/when miss (wasm/global-set ThreadUnsafe_EVE_SER_MISS miss))
         (wasm/global-set ThreadUnsafe_EVE_SEAL_BITS bits)))

     ;; _vec_leaf_hash(node, from, to) — the one vec node digest: [tag+flags+pad:9] then each occupied slot's image
     ;; (_ser_slot over the stream state alone: SHA only, no out cursor — a deferred slot's image computed on demand).
     ;; The stream resumes from the record when it holds m = from or from − 1 slots (m even, m > 0) of THIS node (its tag
     ;; is the digest the node still carries, a sealed one), else it restarts at the header; the walk records the state
     ;; at to & ~1 slots, then finalizes into the node. The work state is call-local (rt_alloc_manual, freed before
     ;; return — rule 12); F12: the exhaustion sentinel takes the emergency block under its lock, never a trap. THE SEAL
     ;; MISS is cleared here: no caller runs this inside another block's walk (a nested seal is coll_seal_pending's, which
     ;; goes through _sst_seal_publish and keeps the outer miss) — one that did would have to keep the outer miss as it
     ;; does. A miss met leaves the node PENDING — its SHA 32 zero bytes, no bit stored — and its record holding no slot,
     ;; so no later append resumes the bad stream.
     (wasm/defn- _vec_leaf_hash {:return :none} [node from to]
       (wasm/let [r :- :i32 (_vec_rec node)
               w :- :i32 0
               emerg :- :i32 0
               m :- :i32 0
               sfrom :- :i32 0
               i :- :i32 0
               h :- :i32 0]
         (wasm/set! w (rt_alloc_manual (size_to_class (wasm/global-get SER_W_SHA))))
         (wasm/when (wasm/< w 0)
           (wasm/set! w (_seal_emerg_m))
           (wasm/set! emerg 1))
         ;; resume, or restart at the header
         (wasm/when (wasm/> from 0)
           (wasm/set! m (wasm/i32-load (wasm/+ r (wasm/global-get VLH_N)) :memory data))
           (wasm/when (wasm/> m 0)
             (wasm/when (wasm/zero? (wasm/bit-and m 1))
               (wasm/when (wasm/<=u m from)
                 (wasm/when (wasm/<=u from (wasm/+ m 1))
                   (wasm/when (wasm/zero? (_sha32_zero node))
                     (wasm/when (wasm/= (wasm/i64-load (wasm/+ r (wasm/global-get VLH_TAG)) :memory data)
                                        (wasm/i64-load (wasm/+ node (wasm/global-get EXTCID_SHA_OFF)) :memory data))
                       (wasm/set! sfrom m))))))))
         (wasm/if sfrom
           (wasm/do
             (wasm/memory-copy w (wasm/+ r (wasm/global-get VLH_H)) 32 :memory data)
             (wasm/i32-store (wasm/+ w (wasm/global-get SHA_ST_LEN_LO))
                             (wasm/+ (wasm/global-get VLH_BUFLEN) (wasm/* sfrom (wasm/global-get EXTCID_SHA_SIZE)))
                             :memory data)
             (wasm/i32-store (wasm/+ w (wasm/global-get SHA_ST_LEN_HI)) 0 :memory data)
             (wasm/memory-copy (wasm/+ w (wasm/global-get SHA_ST_BUF)) (wasm/+ r (wasm/global-get VLH_BUF))
                               (wasm/global-get VLH_BUFLEN) :memory data)
             (wasm/i32-store (wasm/+ w (wasm/global-get SHA_ST_BUFLEN)) (wasm/global-get VLH_BUFLEN) :memory data))
           (wasm/do
             (sha256_stream_init w)
             (sha256_stream_update w (wasm/+ node (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF))
                                   (wasm/- (wasm/global-get VEC_NODE_CHILDREN_OFF) (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF)))))
         ;; the seal-equality bits resume with the stream: slots 0..sfrom-1's are the node's own (vec_leaf_state_copy
         ;; carries them to a clone), the walk adds the rest's
         (_vec_bits_resume node sfrom)
         (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
         (wasm/set! m (wasm/bit-and to -2))
         (wasm/set! i sfrom)
         (wasm/block d
           (wasm/loop l
             ;; the record: the state BEFORE slot m (what the next append extends), every field written
             (wasm/when (wasm/= i m)
               (wasm/memory-copy (wasm/+ r (wasm/global-get VLH_H)) w 32 :memory data)
               (wasm/i32-store (wasm/+ r (wasm/global-get VLH_N)) m :memory data)
               (wasm/memory-copy (wasm/+ r (wasm/global-get VLH_BUF)) (wasm/+ w (wasm/global-get SHA_ST_BUF))
                                 (wasm/global-get VLH_BUFLEN) :memory data))
             (wasm/br-if d (wasm/>=u i to))
             (wasm/set! h (wasm/+ node (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                               (wasm/* i (wasm/global-get EXTCID_CORE)))))
             (wasm/drop (_ser_slot w 1 h h (wasm/+ h (wasm/global-get EXTCID_CORE))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (wasm/if (wasm/global-get ThreadUnsafe_EVE_SER_MISS)
           (wasm/do
             (vec_mark_pending node)
             (wasm/i32-store (wasm/+ r (wasm/global-get VLH_N)) 0 :memory data))
           (wasm/do
             (_seal_bits_store node)
             (sha256_stream_final w (wasm/+ node (wasm/global-get EXTCID_SHA_OFF)))
             ;; the record is tagged with the digest it produced
             (wasm/i64-store (wasm/+ r (wasm/global-get VLH_TAG))
                             (wasm/i64-load (wasm/+ node (wasm/global-get EXTCID_SHA_OFF)) :memory data)
                             :memory data)))
         (wasm/if emerg
           (wasm/global-set ThreadUnsafe_EVE_SEAL_EMERG_M 0)
           (wasm/drop (free_block_off w)))))

     ;; _vec_bits_resume(node, from) — the seal-equality bits a vec node digest resumes from: none when it walks from slot
     ;; 0, else the node's own (those of its slots 0..from-1, stored by the digest that covered them or carried to a
     ;; clone by vec_leaf_state_copy — a superset when a clone holds fewer slots than its source: never a missing bit).
     (wasm/defn- _vec_bits_resume {:return :none} [node from]
       (wasm/global-set ThreadUnsafe_EVE_SEAL_BITS
                        (wasm/if (wasm/zero? from)
                          0
                          (wasm/bit-and (wasm/i32-load (wasm/+ node (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                        (wasm/global-get EXTCID_F_SEQ_ALL)))))

     ;; vec_leaf_state_copy(dst, src) — carry src's kept digest stream to dst, a fresh tail leaf holding a copy of src's
     ;; leading slots (vec.vs vec_conj case B, vec_conj_lin's move), so dst's next append hashes one slot: src's record
     ;; (to dst's record position — the two leaves' caps differ), src's SHA into dst's header (the digest the record is
     ;; tagged with; dst's own seal overwrites it) and src's seal-equality bits.
     (wasm/defn vec_leaf_state_copy {:return :none} [dst src]
       ;; src's seal-equality bits, which the stream's slots carry: dst's next digest resumes them
       (wasm/i32-store (wasm/+ dst (wasm/global-get EXTCID_FLAGS_OFF))
                    (wasm/bit-or (wasm/bit-and (wasm/i32-load (wasm/+ dst (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                               (wasm/bit-xor (wasm/global-get EXTCID_F_SEQ_ALL) -1))
                                 (wasm/bit-and (wasm/i32-load (wasm/+ src (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                               (wasm/global-get EXTCID_F_SEQ_ALL)))
                    :memory data)
       (wasm/memory-copy (_vec_rec dst) (_vec_rec src) (wasm/global-get VLH_SIZE) :memory data)
       (wasm/memory-copy (wasm/+ dst (wasm/global-get EXTCID_SHA_OFF)) (wasm/+ src (wasm/global-get EXTCID_SHA_OFF))
                         (wasm/global-get EXTCID_SHA_SIZE) :memory data))

     ;; ============================================================
     ;; THE SERIALIZER — the one walk of THE SEAL IMAGE.
     ;;
     ;; _ser_walk walks a block's image ONCE and feeds every image byte to the sinks its ps argument names: the SHA-256
     ;; stream (sha256.vs; ps bit 0), and the image's own bytes, written at an out cursor (ps bit 1) or only counted
     ;; there (ps bit 2) — eve_block_image's two passes. Nothing is masked in place and no save area is held: a run the
     ;; image leaves out is passed over (_ser_skip_to), so the block is only read.
     ;;
     ;; THE IMAGE (THE SEAL IMAGE, at seal_block's notes) is [type_tag:1][payload] from block + EXTCID_OWN with, for every
     ;; slot of the tag dispatch (_ser_walk: the slots, and the kv values that are references — _ser_is_ref), the
     ;; slot imaged by _ser_slot as its 32-byte SHA field:
     ;;   [0..32)   left out  the addressing head (page-CID, INNER_OFFSET, VERSION, FLAGS)
     ;;   [32..64)  content   the child's 32-B image (slot_store; a deferred slot's computed, _ser_deferred)
     ;; So the parent binds each child through the child's image, which binds the child's whole content; equality never
     ;; depends on where a child sits. Kinds the walk does not dispatch (T_WBT_*, set collision nodes — slot-free, their
     ;; bytes all content — t-rb-set-root, a transient vec root) are hashed raw; the kernel-layout T_SET root is walked
     ;; like a T_MAP root since unit KR (its one slot at ROOT_CHILD_OFF).
     ;;
     ;; The work block is call-local: rt_alloc_manual at entry, free_block_off before return (rule 12 — no save area, no
     ;; held scratch). Its layout: +0 the 108-B SHA-256 stream state (sha256.vs SHA_ST_*) · +108 the out cursor (i32;
     ;; eve_block_image's passes only).
     ;; ============================================================
     (wasm/global SER_W_OUT      108)
     (wasm/global SER_W_SHA      112)

     ;; _ser_out(w, ps, src, len) — the image sink: len image bytes from src (src 0: zeros) written at the out cursor
     ;; w+SER_W_OUT when ps bit 1 is set, the cursor moved past them when bit 1 or 2 is.
     (wasm/defn- _ser_out {:return :none} [w ps src len]
       (wasm/let [o :- :i32 (wasm/i32-load (wasm/+ w (wasm/global-get SER_W_OUT)) :memory data)]
         (wasm/when (wasm/bit-and ps 2)
           (wasm/if src
             (wasm/memory-copy o src len :memory data)
             (wasm/memory-fill o 0 len :memory data)))
         (wasm/i32-store (wasm/+ w (wasm/global-get SER_W_OUT)) (wasm/+ o len) :memory data)))

     ;; _ser_raw(w, ps, src, len) — feed len image bytes at src to the SHA-256 stream at w (ps bit 0) and the image
     ;; sink (ps bits 1, 2: _ser_out).
     (wasm/defn- _ser_raw {:return :none} [w ps src len]
       (wasm/when len
         (wasm/when (wasm/bit-and ps 1) (sha256_stream_update w src len))
         (wasm/when (wasm/bit-and ps 6) (_ser_out w ps src len))))

     ;; _ser_raw_to(w, ps, cur, x, end) → the new cursor: image [cur, min(x, end)) as content; _ser_skip_to(cur, x, end)
     ;; passes [cur, min(x, end)) over — bytes the image leaves out. The walk is a cursor over block + EXTCID_OWN .. end
     ;; (the sealed range), so a slot cut by `end` is cut exactly where the sealed range stops.
     (wasm/defn- _ser_raw_to [w ps cur x end]
       (wasm/when (wasm/>u x end) (wasm/set! x end))
       (wasm/when (wasm/>u x cur)
         (_ser_raw w ps cur (wasm/- x cur))
         (wasm/set! cur x))
       cur)

     (wasm/defn- _ser_skip_to [cur x end]
       (wasm/when (wasm/>u x end) (wasm/set! x end))
       (wasm/when (wasm/>u x cur) (wasm/set! cur x))
       cur)

     ;; _ser_deferred(w, ps, h) → 1 when it fed the content image of the DEFERRED slot at h (_slot_sha_deferred: written
     ;; under the defer flag, its SHA field 32 zero bytes), computed now from the child (_slot_image, the bytes
     ;; slot_store would have written eagerly) in place of the zeros — so the digest of the same content is the eager
     ;; digest (L14 C5 / L09 C13) and the slot still reads 32 zero bytes after: VSv1 never wrote an on-demand SHA back
     ;; into the parent (1b37d45e:src/vs/eve/hamt.js:157-168). 0 when the child is not resident (eve_slot_resolve):
     ;; nothing fed and the slot recorded as THE SEAL MISS (ThreadUnsafe_EVE_SER_MISS, the first one a walk meets) —
     ;; the walk's digest or image is then over 32 zero bytes, and its caller discards it, faults the child in and walks
     ;; again (_ser_miss_serve). MEASURED before (atom.broker e2e lane B3, remove-member, 2026-12-08): a path copy of an
     ;; adopted HAMT node kept its deferred :messages slot, whose page the writer had not faulted in; seal_block folded the
     ;; zeros (header f1d44ef7…), the cut faulted the page in and imaged the child (da546302…), and the broker refused the
     ;; opening (claim/opening-hash) — five nodes, each header the SHA of its image with its deferred bands zeroed. The
     ;; image is computed into a call-local EXTCID_CORE-byte block (_slot_image writes its SHA field), freed before
     ;; returning; F12: the exhaustion sentinel takes the emergency block's temp partition under its spinlock, never a trap.
     (wasm/defn- _ser_deferred [w ps h]
       (wasm/let [c :- :i32 (eve_slot_resolve h)
               t :- :i32 0
               emerg :- :i32 0]
         (wasm/when (wasm/<= c 0)
           (_seal_bits_or (wasm/global-get EXTCID_F_IDENT))   ;; not resident: what lies beneath is unknown here
           (wasm/when (wasm/bit-and (wasm/< c 0) (wasm/zero? (wasm/global-get ThreadUnsafe_EVE_SER_MISS)))
             (wasm/global-set ThreadUnsafe_EVE_SER_MISS h))
           (wasm/return 0))
         (wasm/set! t (rt_alloc_manual (size_to_class (wasm/global-get EXTCID_CORE))))
         (wasm/when (wasm/< t 0)
           (wasm/set! t (_seal_emerg_t))
           (wasm/set! emerg 1))
         (_seal_bits_or (_slot_image t c))
         (_ser_raw w ps (wasm/+ t (wasm/global-get EXTCID_SHA_OFF)) (wasm/global-get EXTCID_SHA_SIZE))
         (wasm/if emerg
           (wasm/global-set ThreadUnsafe_EVE_SEAL_EMERG_T 0)
           (wasm/drop (free_block_off t)))
         1))

     ;; _ser_slot(w, ps, cur, h, end) → the cursor past the EXTCID_CORE-byte slot at h: the content before it, [cur, h),
     ;; fed raw, then the slot's image — its SHA field, the head left out (the table above). With cur = h and end = h +
     ;; EXTCID_CORE it images one whole slot (_vec_leaf_hash). FLAGS is read only when the slot's whole head lies in the
     ;; sealed range; past a cut head nothing of the slot is fed.
     (wasm/defn- _ser_slot [w ps cur h end]
       (wasm/let [sha :- :i32 (wasm/+ h (wasm/global-get EXTCID_SHA_OFF))
               f :- :i32 0]
         (wasm/set! cur (_ser_raw_to w ps cur h end))
         (wasm/when (wasm/>u sha end)
           (wasm/return (_ser_skip_to cur (wasm/+ h (wasm/global-get EXTCID_CORE)) end)))
         ;; the slot's seal-equality bits (slot_store wrote its child's; a deferred slot's are computed with its image,
         ;; _ser_deferred)
         (wasm/set! f (wasm/i32-load (wasm/+ h (wasm/global-get EXTCID_FLAGS_OFF)) :memory data))
         (_seal_bits_or (wasm/bit-and f (wasm/global-get EXTCID_F_SEQ_ALL)))
         (wasm/set! cur (_ser_skip_to cur sha end))
         (wasm/when (wasm/<=u (wasm/+ sha (wasm/global-get EXTCID_SHA_SIZE)) end)
           (wasm/when (_slot_sha_deferred h (wasm/i32-load (wasm/+ h (wasm/global-get EXTCID_INNER_OFF)) :memory data))
             (wasm/when (_ser_deferred w ps h)
               (wasm/set! cur (wasm/+ sha (wasm/global-get EXTCID_SHA_SIZE))))))
         (wasm/set! cur (_ser_raw_to w ps cur (wasm/+ sha (wasm/global-get EXTCID_SHA_SIZE)) end))
         (wasm/return (_ser_skip_to cur (wasm/+ h (wasm/global-get EXTCID_CORE)) end))
         (wasm/unreachable)))

     ;; _eve_region_base(off) — base of the 1-MB region holding slab offset off. A mask, not a divide: REGION_SIZE is a
     ;; power of two, and the native engine reads it as a global, so `div-u` by it was a hardware divide on every slot
     ;; resolve (MEASURED 2026-12-09, perf on the lk3 kw-lookup probe: eve_slot_resolve 3–16 % of the row).
     (wasm/defn- _eve_region_base [off]
       (wasm/+ (wasm/global-get HEADER_SIZE)
               (wasm/bit-and (wasm/- off (wasm/global-get HEADER_SIZE))
                             (wasm/- 0 (wasm/global-get REGION_SIZE)))))

     ;; _eve_page_cid_ok(off) — 1 iff off is a slab block position whose
     ;; region header is mapped: off ≥u HEADER_SIZE and off ≤u memory − 32 —
     ;; slot_store's tier-0 bound. A negative handle is a u32 near 2^32: it
     ;; passes the low test and fails the high one. The high test is never
     ;; written off + 32 ≤u memory: that sum wraps for a handle and passed,
     ;; so slot_store(s, -5) read the page header at 0xFFF10000 (MEASURED
     ;; 2026-10-23 over A0's A34 kernel: kernel_v3_slot.py SLOT trapped).
     ;; Every guard in this file that bounds a caller's offset has the
     ;; non-wrapping form. Its region base ≤ off, so base + 20 is mapped too.
     (wasm/defn- _eve_page_cid_ok [off]
       (wasm/when (wasm/<u off (wasm/global-get HEADER_SIZE)) (wasm/return 0))
       (wasm/return (wasm/<=u off (wasm/- (wasm/* (wasm/memory-size) 65536) 32)))
       (wasm/unreachable))

     ;; _eve_page_cid_to(dst, off) — the 16-B PAGE_CID of off's region at dst
     ;; (alloc.vs page header v2, PHV2_PAGE_CID), or 16 zero bytes when off is
     ;; not a slab block position (a handle, an opaque image).
     (wasm/defn- _eve_page_cid_to {:return :none} [dst off]
       (wasm/when (_eve_page_cid_ok off)
         ;; L14 C5: only a region that carries a page header names a page — a block deep inside a multi-region
         ;; coalescing run lies in a region whose first bytes are payload, not a CID, so its slot carries none
         ;; L14 unit 7: an EVICTED region (eve_region_evict: the magic word changed, every other byte kept) still names its
         ;; page — a slot a writer mints for a child it holds there carries the CID, so the read resolves through the table
         ;; once the page is reloaded elsewhere (a zero CID would read the region as local after its reuse)
         (wasm/when (wasm/or (wasm/= (wasm/i32-load (_eve_region_base off) :memory data) (wasm/global-get PAGE_MAGIC))
                             (wasm/= (wasm/i32-load (_eve_region_base off) :memory data) (wasm/global-get PT_EVICTED_MAGIC)))
           (wasm/memory-copy dst (wasm/+ (_eve_region_base off) (wasm/global-get PHV2_PAGE_CID)) 16 :memory data)
           (wasm/return)))
       (wasm/memory-fill dst 0 16 :memory data))

     ;; eve_slot_check(slot) → 1 | 0 — L14 C6: a child pointer is page-addressed (VSv1: 1b37d45e:src/vs/eve/sio.js:713
     ;; parseExtCIDAddr resolved a slot through its page CID). 1 when the slot's PAGE_CID names the region its INNER_OFFSET lies
     ;; in — the child is where the slot says — or when the slot carries no CID (all 16 bytes zero: a slot written before
     ;; C5, an empty slot, an image slot) or its offset is not a slab block position (a handle, an opaque image: nothing to
     ;; resolve). 0 when the CID names another page: the slot points into memory that is not the page it was written for.
     ;; The check is two 8-byte loads on each side (the region header is one cache line the whole region shares).
     (wasm/defn eve_slot_check [slot]
       (wasm/let [inner :- :i32 (wasm/i32-load (wasm/+ slot (wasm/global-get EXTCID_INNER_OFF)) :memory data)
               lo :- :i64 (wasm/i64-load slot :memory data)
               hi :- :i64 (wasm/i64-load (wasm/+ slot 8) :memory data)
               region :- :i32 0]
         (wasm/when (wasm/and (wasm/= lo 0N) (wasm/= hi 0N)) (wasm/return 1))
         (wasm/when (wasm/zero? (_eve_page_cid_ok inner)) (wasm/return 1))
         ;; a region of a foreign run (alloc.vs region_in_foreign_run, the record alone: its first bytes may be a mapped
         ;; file's, past the file's end a SIGBUS) carries no page of this slab, so the CID names another page: 0, unread
         (wasm/when (region_in_foreign_run inner) (wasm/return 0))
         (wasm/set! region (wasm/+ (_eve_region_base inner) (wasm/global-get PHV2_PAGE_CID)))
         (wasm/return (wasm/and (wasm/= lo (wasm/i64-load region :memory data))
                          (wasm/= hi (wasm/i64-load (wasm/+ region 8) :memory data))))
         (wasm/unreachable)))

     ;; ============================================================
     ;; L14 C6 / C18 — THE PAGE TABLE AND THE PAGE FAULT (VSv1: 1b37d45e:src/vs/eve/sio.js:713 parseExtCIDAddr resolved a
     ;; slot through its page CID to a page in the pool, then the inner offset inside it).
     ;;
     ;; A child slot names its child by PAGE_CID@0 (the 16-B CID of the 1-MB region the child was written in) and
     ;; INNER_OFFSET@16 (its absolute offset in the slab that wrote it; its page-relative offset is inner - the region
     ;; base of inner, the same arithmetic in every slab: HEADER_SIZE + k * REGION_SIZE). Resolution, eve_slot_resolve:
     ;;   1. no CID (16 zero bytes): a local slot — written by a kernel before C5, an image slot, a handle, or empty;
     ;;      INNER_OFFSET is the child, except an ACTIVE slot with inner 0 and a non-zero SHA field: a
     ;;      reference by content only (vs.net.blob-io's unresolved slot) — not resident, a page fault;
     ;;   2. the region at INNER_OFFSET carries that CID: the child is where the slot says (the common case; two 8-B
     ;;      compares against the region header the whole region shares);
     ;;   3. else the CID-TO-REGION TABLE (below): the page was adopted into this slab at another region (a tier reloaded
     ;;      it, run 2 read run 1's pages) — the child is that region + the page-relative offset;
     ;;   4. else the page is not resident: eve_slot_resolve answers -1 and eve_slot_child THROWS the page fault.
     ;;
     ;; THE PAGE FAULT is a wasm exception on the kernel's tag 0, declared below with the boot's (tag $gap (param i32))
     ;; shape: the bake merges every module into one with exactly one tag (bake.vs tag-payload), so this `throw` and
     ;; boot.vs / vars.vs / program_runtime.vs's ride the same tag (measured, L14 follow-up unit 0: the bake refuses a tag
     ;; IMPORT, kind 4, and shares by declaration). The payload is a 32-B MARKER block (class 3), every field written:
     ;;   +0 'vpm ' (1987079456, the 'vsx ' / 'vst ' convention: a program value never starts with it) · +4 INNER_OFFSET
     ;;   · +8..23 the PAGE_CID · +24 the slot · +28 the region base of INNER_OFFSET (0 for an offset below the header).
     ;; program_runtime.vs catches it at its read rows, asks the tier (its PR_PAGE_TIER_OFF fn), adopts the page
     ;; (eve_page_adopt_b64) and retries the read; a fault no tier serves becomes java.lang.IllegalStateException naming the
     ;; CID. Readers stay plain on the hit path: no sentinel is tested by any reader — the one check is here.
     ;;
     ;; THE CID-TO-REGION TABLE: one region, claimed on first use (claim_low; PAGE_TABLE_ROOT_OFF 148 holds its base, 1
     ;; while a thread initializes it, 0 before), an open-addressed hash of PT_SLOTS entries keyed by CID bytes 4..7 (salted
     ;; SHA bytes: uniform). Header (64 B): +0 'PTBL' · +4 entries · +8 adoptions · +12 faults thrown · +16 table hits ·
     ;; +20 evictions · +24 reloads (an evicted CID registered again) · +28 adopted pages resident (registered, not
     ;; evicted) · +32 the registration sequence · +36..63 reserved (written 0). Entry (32 B): +0 state (0 empty · 1 being
     ;; written · 2 ready, atomic) · +4 region base · +8 the registration's sequence number (the policy's oldest-first
     ;; order) · +12..15 reserved (written 0) · +16..31 CID. Insert is lock-free: CAS state 0 -> 1, write the fields,
     ;; atomic-store 2; a reader skips a state-1 entry. Entries are never removed: a stale entry names a region whose
     ;; header no longer carries the CID (the page was EVICTED, its region perhaps reused for another page) and is skipped
     ;; by the CID check below; registering that CID again takes the entry over (CAS 2 -> 1, the new base, 2: a reload).
     ;;
     ;; EVICTION (L14 unit 7 — the working-set bound, plan C9 / C16 / C17): an ADOPTED page (owned by no thread: nothing of
     ;; this slab's allocator lives in it) leaves memory by eve_region_evict — its header's magic becomes 'EVCT' (one CAS;
     ;; every other byte stays, the CID included), so no resolution answers it again (step 2 and the table both check the
     ;; magic): the next read that reaches it faults and the tier reloads it at another region. eve_region_release
     ;; also hands the region to alloc.vs's free list, stamped with the epoch of the eviction (retire_epoch_inc), and
     ;; eve_page_adopt_b64 claims from that list (claim_region_reuse) before the bump moves — once min_safe - stamp >= 2
     ;; (retire_min_safe_epoch: no pinned reader can still see it). A read row's guard pins an epoch for the row
     ;; (retire_begin_read), so no region evicted during the row is reused before the row ends. Across rows no pin is the
     ;; contract: a value a form holds is the form's own data and always reads its own bytes (operator ruling 2026-10-13
     ;; late evening ET, master plan §8); the build that can break that (MF1: a held value's page evicted, its region
     ;; reused) is a conformance bug fixed at the producer in L04, not by a program pinning.
     ;; Every live field of the fresh table is written before it is published (the header words and each entry's state word;
     ;; an entry's other fields are written when it is inserted) — rule 12: a claimed region is not assumed zero.
     ;; ============================================================
     (wasm/tag gap [:i32])
     (wasm/global PT_SLOTS 16384)
     (wasm/global PT_MASK 16383)
     (wasm/global PT_HDR 64)
     (wasm/global PT_MAGIC 1279415376)          ;; 'PTBL' little-endian
     (wasm/global PAGE_MISS_MARK 1987079456)    ;; 'vpm ' as program_runtime.vs spells its markers
     ;; THE SHA TABLE (P8, eve/doc/network-atoms/IMPL-PLAN.md §4.4, §9 A9): a wire key (the SHA-256 a block is stored under,
     ;; WIRE.md §7) → the block adopted under it. One region, claimed on first use (SHA_TABLE_ROOT_OFF 180: 0 none, 1 being
     ;; initialized, else the base), an open-addressed hash of ST_SLOTS entries keyed by the key's first u32. Header (128 B):
     ;; +0 'STBL' · +4 entries · +8 the block pages' generation counter · +12 block pages made · +16 reserved · +20 value
     ;; entries · +24..63 reserved · +64..123 the current block page of each class 0..14 (BLOCK PAGES below) · +124
     ;; reserved — every word written 0 when the table is made. Entry (48 B): +0 state (0 empty · 1 being written · 2
     ;; ready, atomic) · +4 the block offset (atomic) · +8 the kind (ST_KIND_COLL a collection block · ST_KIND_VALUE a
     ;; value block) · +12 the generation of the block page the block lies in · +16..47 the key. A key names a
     ;; collection block by its own SHA (the core's bytes from EXTCID_SHA_OFF, §2.1), a SET root by that SHA XOR 0xEE…
     ;; (the band its parent carries), a value block
     ;; (a string, keyword, char, flat number) by the SHA-256 of its canonical bytes (_val_canon_sha).
     (wasm/global ST_SLOTS 16384)
     (wasm/global ST_MASK 16383)
     (wasm/global ST_HDR 128)
     (wasm/global ST_ENTRY 48)
     (wasm/global ST_MAGIC 1279545427)          ;; 'STBL' little-endian
     (wasm/global SHA_TABLE_ROOT_OFF 180)
     (wasm/global ST_KIND_COLL 0)
     (wasm/global ST_KIND_VALUE 1)
     ;; a char's typekey 'chlf' (program_runtime.vs UP1 A1: its code point @20 is content)
     (wasm/global EVE_TK_CHLF 1667787878)
     ;; the UP1 A2 marks a program number's FLOAT64 box carries in its CID's high word @8 (program_runtime.vs fmark): a
     ;; DOUBLE "UPA2dbl " (its double @16) and a LONG "UPA2lng " (the double @16, the exact i64 @24)
     (wasm/global EVE_UPA2_DBL_HI :- :i64 2336350489177837653N)
     (wasm/global EVE_UPA2_LNG_HI :- :i64 2334956342793556053N)

     ;; _pt_root(create) → the table's region base, or 0 (none yet and !create, or claim_low failed)
     (wasm/defn- _pt_root [create]
       (wasm/let [t :- :i32 0
               r :- :i32 0
               i :- :i32 0
               w :- :i32 0]
         (wasm/block done
           (wasm/loop spin
             (wasm/set! t (wasm/atomic-load :i32 (wasm/global-get PAGE_TABLE_ROOT_OFF)))
             (wasm/br-if done (wasm/>u t 1))
             ;; another thread is initializing the table: wait for it, bounded — a thread that died there leaves no table
             (wasm/set! w (wasm/+ w 1))
             (wasm/when (wasm/>u w (wasm/global-get PT_SPIN_LIMIT)) (wasm/return 0))
             (wasm/when (wasm/zero? create) (wasm/return 0))
             (wasm/when (wasm/zero? t)
               (wasm/when (wasm/zero? (wasm/atomic-rmw-cas :i32 (wasm/global-get PAGE_TABLE_ROOT_OFF) 0 1))
                 (wasm/set! r (claim_low 1))
                 (wasm/when (wasm/< r 0)
                   (wasm/atomic-store :i32 (wasm/global-get PAGE_TABLE_ROOT_OFF) 0)
                   (wasm/return 0))
                 (wasm/i32-store r (wasm/global-get PT_MAGIC) :memory data)
                 (wasm/set! i 4)
                 (wasm/block hd
                   (wasm/loop hl
                     (wasm/br-if hd (wasm/>=u i (wasm/global-get PT_HDR)))
                     (wasm/i32-store (wasm/+ r i) 0 :memory data)
                     (wasm/set! i (wasm/+ i 4))
                     (wasm/br hl)))
                 (wasm/set! i 0)
                 (wasm/block ed
                   (wasm/loop el
                     (wasm/br-if ed (wasm/>=u i (wasm/global-get PT_SLOTS)))
                     (wasm/i32-store (wasm/+ r (wasm/+ (wasm/global-get PT_HDR) (wasm/* i 32))) 0 :memory data)
                     (wasm/set! i (wasm/+ i 1))
                     (wasm/br el)))
                 (wasm/atomic-store :i32 (wasm/global-get PAGE_TABLE_ROOT_OFF) r)
                 (wasm/return r)))
             (wasm/br spin)))
         t))

     ;; _pt_settled(e) → entry e's state once no thread is writing it (a state-1 entry waited for, bounded: one left at 1
     ;; reads as 1 — skipped, as before — so a reader never misses a page another thread is registering)
     (wasm/defn- _pt_settled [e]
       (wasm/let [st :- :i32 0
               w :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/set! st (wasm/atomic-load :i32 e))
             (wasm/br-if d (wasm/not= st 1))
             (wasm/set! w (wasm/+ w 1))
             (wasm/br-if d (wasm/>u w (wasm/global-get PT_SPIN_LIMIT)))
             (wasm/br l)))
         st))

     ;; _pt_find(lo, hi) → the region base the table holds for CID (lo, hi), or 0. A hit is checked against the region's
     ;; own header (PAGE_MAGIC and the CID), so an entry whose region was reused names nothing.
     (wasm/defn- _pt_find [lo :- :i64 hi :- :i64]
       (wasm/let [t :- :i32 (_pt_root 0)
               i :- :i32 0
               n :- :i32 0
               e :- :i32 0
               st :- :i32 0
               b :- :i32 0]
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/set! i (wasm/bit-and (wasm/i32-wrap-i64 (wasm/shr-u lo 32N)) (wasm/global-get PT_MASK)))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u n (wasm/global-get PT_SLOTS)))
             (wasm/set! e (wasm/+ t (wasm/+ (wasm/global-get PT_HDR) (wasm/* i 32))))
             (wasm/set! st (_pt_settled e))
             (wasm/br-if d (wasm/zero? st))
             (wasm/when (wasm/= st 2)
               (wasm/when (wasm/= lo (wasm/i64-load (wasm/+ e 16) :memory data))
                 (wasm/when (wasm/= hi (wasm/i64-load (wasm/+ e 24) :memory data))
                   (wasm/set! b (wasm/i32-load (wasm/+ e 4) :memory data))
                   (wasm/when (wasm/= (wasm/i32-load b :memory data) (wasm/global-get PAGE_MAGIC))
                     (wasm/when (wasm/= lo (wasm/i64-load (wasm/+ b (wasm/global-get PHV2_PAGE_CID)) :memory data))
                       (wasm/when (wasm/= hi (wasm/i64-load (wasm/+ b (wasm/+ (wasm/global-get PHV2_PAGE_CID) 8)) :memory data))
                         (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 16) 1))
                         (wasm/return b)))))))
             (wasm/set! i (wasm/bit-and (wasm/+ i 1) (wasm/global-get PT_MASK)))
             (wasm/set! n (wasm/+ n 1))
             (wasm/br l)))
         0))

     ;; _pt_find_any(lo, hi) → the region base the table holds for CID (lo, hi) whose header still carries that CID, resident (PAGE_MAGIC) OR
     ;; EVICTED (PT_EVICTED_MAGIC: eve_region_evict turns the magic and nothing else, so the page's bytes and its CID stay until the
     ;; region is reused), or 0. A reused region carries another CID and names nothing. The hold ledger's resolver (retire.vs
     ;; rt_lg_slot_off, L04 MF1 round 3): a stored value's child whose page the policy evicted is still reachable — and its region still
     ;; held — until the swap that replaces the version. No hit is counted (the fault path's statistic is the faults').
     (wasm/defn- _pt_find_any [lo :- :i64 hi :- :i64]
       (wasm/let [t :- :i32 (_pt_root 0)
               i :- :i32 0
               n :- :i32 0
               e :- :i32 0
               st :- :i32 0
               b :- :i32 0
               m :- :i32 0]
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/set! i (wasm/bit-and (wasm/i32-wrap-i64 (wasm/shr-u lo 32N)) (wasm/global-get PT_MASK)))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u n (wasm/global-get PT_SLOTS)))
             (wasm/set! e (wasm/+ t (wasm/+ (wasm/global-get PT_HDR) (wasm/* i 32))))
             (wasm/set! st (_pt_settled e))
             (wasm/br-if d (wasm/zero? st))
             (wasm/when (wasm/= st 2)
               (wasm/when (wasm/= lo (wasm/i64-load (wasm/+ e 16) :memory data))
                 (wasm/when (wasm/= hi (wasm/i64-load (wasm/+ e 24) :memory data))
                   (wasm/set! b (wasm/i32-load (wasm/+ e 4) :memory data))
                   (wasm/when (wasm/>=u b (wasm/global-get HEADER_SIZE))
                     (wasm/when (wasm/<=u b (wasm/- (wasm/* (wasm/memory-size) 65536) 64))
                       (wasm/set! m (wasm/i32-load b :memory data))
                       (wasm/when (wasm/or (wasm/= m (wasm/global-get PAGE_MAGIC)) (wasm/= m (wasm/global-get PT_EVICTED_MAGIC)))
                         (wasm/when (wasm/= lo (wasm/i64-load (wasm/+ b (wasm/global-get PHV2_PAGE_CID)) :memory data))
                           (wasm/when (wasm/= hi (wasm/i64-load (wasm/+ b (wasm/+ (wasm/global-get PHV2_PAGE_CID) 8)) :memory data))
                             (wasm/return b)))))))))
             (wasm/set! i (wasm/bit-and (wasm/+ i 1) (wasm/global-get PT_MASK)))
             (wasm/set! n (wasm/+ n 1))
             (wasm/br l)))
         0))

     ;; _pt_holds(b, lo, hi) — 1 iff region b (an entry's base) is mapped, carries PAGE_MAGIC and the CID (lo, hi): the
     ;; entry still names its page (an evicted region carries 'EVCT'; a reused one another CID)
     (wasm/defn- _pt_holds [b :- :i32 lo :- :i64 hi :- :i64]
       (wasm/when (wasm/<u b (wasm/global-get HEADER_SIZE)) (wasm/return 0))
       (wasm/when (wasm/>u b (wasm/- (wasm/* (wasm/memory-size) 65536) 64)) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i32-load b :memory data) (wasm/global-get PAGE_MAGIC)) (wasm/return 0))
       (wasm/when (wasm/not= lo (wasm/i64-load (wasm/+ b (wasm/global-get PHV2_PAGE_CID)) :memory data)) (wasm/return 0))
       (wasm/= hi (wasm/i64-load (wasm/+ b (wasm/+ (wasm/global-get PHV2_PAGE_CID) 8)) :memory data)))

     ;; eve_page_lookup(cid) → the region base the table holds for the 16-B CID at cid, or 0
     (wasm/defn eve_page_lookup [cid]
       (_pt_find (wasm/i64-load cid :memory data) (wasm/i64-load (wasm/+ cid 8) :memory data)))

     ;; _pt_own_region(base) — every page header of the adopted region (its base and each sub-page a size class cut it
     ;; into, alloc.vs region_sub_size) is stamped PT_ADOPTED_OWNER: the run that wrote the page may have had this thread's
     ;; id, or 0 (an orphan), and either would hand the adopted bytes to this slab's allocator (L14 F5)
     ;; The region leaves the foreign-region record here (alloc.vs region_foreign_clear): a page slot of a reserve! run
     ;; (vs.tier's window-tier, pm_serve's registration) holds a page from now on, read as any adopted page. It leaves it
     ;; last, once every header in it names its owner: until then a region walk of another thread steps over it.
     (wasm/defn- _pt_own_region {:return :none} [base]
       (wasm/let [s :- :i32 (region_sub_size base)
               k :- :i32 0]
         (wasm/when (wasm/zero? s) (wasm/set! s (wasm/global-get REGION_SIZE)))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u k (wasm/global-get REGION_SIZE)))
             (wasm/when (wasm/= (wasm/i32-load (wasm/+ base k) :memory data) (wasm/global-get PAGE_MAGIC))
               (wasm/atomic-store :i32 (wasm/+ (wasm/+ base k) (wasm/global-get PHV2_OWNER)) (wasm/global-get PT_ADOPTED_OWNER)))
             (wasm/set! k (wasm/+ k s))
             (wasm/br l))))
       (region_foreign_clear base))

     ;; eve_page_register(base) → the region the table holds for base's page CID: base itself when this call registered it,
     ;; another region when a thread registered that CID first (the caller's region is then the refused one) · 0 no table
     ;; / table full · -1 base is not a region carrying a page header (PAGE_MAGIC). A registered region is ADOPTED: its
     ;; PHV2_OWNER becomes PT_ADOPTED_OWNER, no thread's id and never 0 — the allocator's walks (scan_pages_for_free,
     ;; adopt_orphan_page) hand nothing out of it and no thread adopts it as an orphan (L14 F5).
     (wasm/defn eve_page_register [base]
       (wasm/let [t :- :i32 0
               lo :- :i64 0N
               hi :- :i64 0N
               i :- :i32 0
               n :- :i32 0
               e :- :i32 0
               st :- :i32 0
               b :- :i32 0]
         (wasm/when (wasm/<u base (wasm/global-get HEADER_SIZE)) (wasm/return -1))
         (wasm/when (wasm/>u (wasm/+ base (wasm/global-get REGION_SIZE)) (wasm/* (wasm/memory-size) 65536)) (wasm/return -1))
         (wasm/when (wasm/not= (wasm/i32-load base :memory data) (wasm/global-get PAGE_MAGIC)) (wasm/return -1))
         (wasm/set! t (_pt_root 1))
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/set! lo (wasm/i64-load (wasm/+ base (wasm/global-get PHV2_PAGE_CID)) :memory data))
         (wasm/set! hi (wasm/i64-load (wasm/+ base (wasm/+ (wasm/global-get PHV2_PAGE_CID) 8)) :memory data))
         (wasm/set! i (wasm/bit-and (wasm/i32-wrap-i64 (wasm/shr-u lo 32N)) (wasm/global-get PT_MASK)))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u n (wasm/global-get PT_SLOTS)))
             (wasm/set! e (wasm/+ t (wasm/+ (wasm/global-get PT_HDR) (wasm/* i 32))))
             (wasm/set! st (_pt_settled e))
             (wasm/when (wasm/= st 2)
               (wasm/when (wasm/= lo (wasm/i64-load (wasm/+ e 16) :memory data))
                 (wasm/when (wasm/= hi (wasm/i64-load (wasm/+ e 24) :memory data))
                   (wasm/set! b (wasm/i32-load (wasm/+ e 4) :memory data))
                   ;; the CID's entry: its region, while that region still carries the page
                   (wasm/when (_pt_holds b lo hi) (wasm/return b))
                   ;; a STALE entry (the page was evicted; its region may hold another page now): this region takes it
                   ;; over — a reload (L14 unit 7). A writer that lost the CAS re-reads the entry.
                   (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 e 2 1) 2)
                     (_pt_own_region base)
                     (wasm/i32-store (wasm/+ e 4) base :memory data)
                     (wasm/i32-store (wasm/+ e 8) (wasm/+ (wasm/atomic-rmw-add :i32 (wasm/+ t 32) 1) 1) :memory data)
                     (wasm/atomic-store :i32 e 2)
                     (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 24) 1))
                     (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 28) 1))
                     (wasm/return base))
                   (wasm/br l))))
             (wasm/when (wasm/zero? st)
               (wasm/when (wasm/zero? (wasm/atomic-rmw-cas :i32 e 0 1))
                 (_pt_own_region base)
                 (wasm/i32-store (wasm/+ e 4) base :memory data)
                 (wasm/i32-store (wasm/+ e 8) (wasm/+ (wasm/atomic-rmw-add :i32 (wasm/+ t 32) 1) 1) :memory data)
                 (wasm/i32-store (wasm/+ e 12) 0 :memory data)
                 (wasm/i64-store (wasm/+ e 16) lo :memory data)
                 (wasm/i64-store (wasm/+ e 24) hi :memory data)
                 (wasm/atomic-store :i32 e 2)
                 (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 4) 1))
                 (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 28) 1))
                 (wasm/return base))
               ;; lost the slot to another writer: read it again (it may be this CID)
               (wasm/br l))
             (wasm/set! i (wasm/bit-and (wasm/+ i 1) (wasm/global-get PT_MASK)))
             (wasm/set! n (wasm/+ n 1))
             (wasm/br l)))
         0))

     ;; _pt_refuse(r) — a claimed region that holds no page this slab adopts (bytes that are not a page, the wrong CID,
     ;; a CID another thread adopted first, a full table): marked a FOREIGN RUN of one region (alloc.vs FOREIGN_MAGIC 'FRGN'
     ;; and the count 1, the count first), so every region walk steps over it and nothing is ever allocated from it or
     ;; resolved into it (L14 F5). Its other bytes stay as the decode wrote them. The run is recorded out of band too
     ;; (alloc.vs region_foreign_mark, THE FOREIGN-REGION RECORD: region_in_foreign_run answers 1 for it until
     ;; claim_region_reuse hands the region out again).
     (wasm/defn- _pt_refuse {:return :none} [r]
       (wasm/drop (region_foreign_mark r 1))
       (wasm/i32-store (wasm/+ r 4) 1 :memory data)
       (wasm/atomic-store :i32 r 1313296966))

     ;; _pt_release_refused(r) — _pt_refuse, then r back on alloc.vs's free list (L14 unit 7: the FRGN leak). No reader was
     ;; ever handed an address in it (it was never registered), so nothing is waited for: its stamp is two epochs behind
     ;; the lowest pinned epoch now (_pt_min_safe - 2), past claim_region_reuse's gate at once (L14 unit 7 round 2, the
     ;; audit's N3: stamped with the current epoch it waited on two more increments, and a slab that never evicts made
     ;; none — the FRGN leak stayed). A push the list refuses leaves it claimed and FRGN, as before.
     (wasm/defn- _pt_release_refused {:return :none} [r]
       (_pt_refuse r)
       (wasm/drop (region_free_push r (wasm/- (_pt_min_safe) 2))))

     ;; _pt_min_safe() → retire_min_safe_epoch, and the sweep floor (RETIRE_LAST_SWEPT_OFF) advanced to it — what
     ;; retire_sweep does after its own scan (RE-M10, eve's setLastSwept). L14 unit 7 round 2 (the audit's N6): every
     ;; adoption from the free list asks for min_safe, which scans the ring from the floor to the current epoch once any
     ;; reader has pinned; every eviction advances the epoch and nothing advanced the floor in a program that reads without
     ;; writing atoms, so each adoption scanned every epoch since the last sweep (MEASURED, kernel_direct_cid.py n6). The
     ;; floor moves to the answer — the lowest pinned epoch, or the current one — so the next scan starts there.
     (wasm/defn- _pt_min_safe []
       (wasm/let [ms :- :i32 (retire_min_safe_epoch)]
         (wasm/drop (retire_set_last_swept ms))
         ms))

     ;; _b64v(c) → the 6-bit value of base64 character c (the standard and the URL alphabet), -2 for '=' (padding), -3
     ;; for whitespace (skipped), -1 for anything else
     (wasm/defn- _b64v [c]
       (wasm/when (wasm/and (wasm/>=u c 65) (wasm/<=u c 90)) (wasm/return (wasm/- c 65)))
       (wasm/when (wasm/and (wasm/>=u c 97) (wasm/<=u c 122)) (wasm/return (wasm/- c 71)))
       (wasm/when (wasm/and (wasm/>=u c 48) (wasm/<=u c 57)) (wasm/return (wasm/+ c 4)))
       (wasm/when (wasm/or (wasm/= c 43) (wasm/= c 45)) (wasm/return 62))
       (wasm/when (wasm/or (wasm/= c 47) (wasm/= c 95)) (wasm/return 63))
       (wasm/when (wasm/= c 61) (wasm/return -2))
       (wasm/when (wasm/<=u c 32) (wasm/return -3))
       -1)

     ;; eve_b64_decode(src, len, dst, cap) → bytes written at dst, or -2 when the text is not base64 or decodes past cap.
     ;; The base64 text (len bytes at src; standard or URL alphabet, '=' padding ends it, whitespace skipped) decoded with
     ;; no staging: every byte written is a decoded byte.
     (wasm/defn eve_b64_decode [src len dst cap]
       (wasm/let [p :- :i32 src
               o :- :i32 0
               acc :- :i32 0
               nb :- :i32 0
               v :- :i32 0
               end :- :i32 (wasm/+ src len)]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u p end))
             (wasm/set! v (_b64v (wasm/i32-load8-u p :memory data)))
             (wasm/set! p (wasm/+ p 1))
             (wasm/br-if d (wasm/= v -2))
             (wasm/when (wasm/= v -1) (wasm/return -2))
             (wasm/when (wasm/>= v 0)
               (wasm/set! acc (wasm/bit-or (wasm/shl acc 6) v))
               (wasm/set! nb (wasm/+ nb 6))
               (wasm/when (wasm/>=u nb 8)
                 (wasm/set! nb (wasm/- nb 8))
                 (wasm/when (wasm/>=u o cap) (wasm/return -2))
                 (wasm/i32-store8 (wasm/+ dst o) (wasm/bit-and (wasm/shr-u acc nb) 255) :memory data)
                 (wasm/set! o (wasm/+ o 1))))
             (wasm/br l)))
         o))

     ;; eve_page_adopt_b64(src, len, want) → the region the page now lives in, or: -1 no region (claim_region failed) ·
     ;; -2 the text is not base64 or decodes past one region · -3 the bytes are not a page (no PAGE_MAGIC, shorter than
     ;; its header) · -4 its header CID is not the 16 B at want (want 0: not checked) · -5 the table is full. The base64
     ;; text at src (len bytes) is decoded straight into a freshly claimed region (eve_b64_decode, no staging copy), its
     ;; header checked, and the region registered under its CID. The region comes from alloc.vs's free list when a region
     ;; there is past its epoch gate (claim_region_reuse: an evicted page's region no pinned reader can see), else from the
     ;; bump (L14 unit 7). A refused page's region is marked FRGN and goes back on that list (the round-3 audit's FRGN leak:
     ;; it stayed claimed for ever) — every byte the decode wrote, nothing scrubbed.
     (wasm/defn eve_page_adopt_b64 [src len want]
       (wasm/let [r :- :i32 0
               o :- :i32 0
               h :- :i32 0]
         ;; a page some thread already adopted under this CID: that region, no claim (L14 round 3: claim after the table)
         (wasm/when want
           (wasm/set! h (eve_page_lookup want))
           (wasm/when h (wasm/return h)))
         (wasm/set! r (wasm/if (region_free_len) (claim_region_reuse (_pt_min_safe)) (claim_region)))
         (wasm/when (wasm/< r 0) (wasm/return -1))
         (wasm/set! o (eve_b64_decode src len r (wasm/global-get REGION_SIZE)))
         (wasm/when (wasm/< o 0) (_pt_release_refused r) (wasm/return -2))
         (wasm/when (wasm/<u o 64) (_pt_release_refused r) (wasm/return -3))
         (wasm/when (wasm/not= (wasm/i32-load r :memory data) (wasm/global-get PAGE_MAGIC)) (_pt_release_refused r) (wasm/return -3))
         (wasm/when want
           (wasm/when (wasm/not= (wasm/i64-load (wasm/+ r (wasm/global-get PHV2_PAGE_CID)) :memory data)
                                 (wasm/i64-load want :memory data))
             (_pt_release_refused r)
             (wasm/return -4))
           (wasm/when (wasm/not= (wasm/i64-load (wasm/+ r (wasm/+ (wasm/global-get PHV2_PAGE_CID) 8)) :memory data)
                                 (wasm/i64-load (wasm/+ want 8) :memory data))
             (_pt_release_refused r)
             (wasm/return -4)))
         (wasm/set! h (eve_page_register r))
         (wasm/when (wasm/<= h 0) (_pt_release_refused r) (wasm/return -5))
         ;; another thread adopted this CID between the lookup and the registration: its region, ours refused
         (wasm/when (wasm/not= h r) (_pt_release_refused r) (wasm/return h))
         (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ (_pt_root 0) 8) 1))
         r))

     ;; eve_page_b64_chunk(base, from, n, dst) → characters written: the base64 text (standard alphabet, '=' padded) of
     ;; the n bytes at base + from (n a multiple of 3, or the region's last bytes), into dst (4 * ceil(n / 3) bytes).
     ;; The exporter's half of the tier: a program saves a page as text in chunks a 10,240-B block holds.
     (wasm/defn eve_page_b64_chunk [base from n dst]
       (wasm/let [p :- :i32 (wasm/+ base from)
               end :- :i32 (wasm/+ base (wasm/+ from n))
               q :- :i32 dst
               a :- :i32 0
               k :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u p end))
             (wasm/set! k (wasm/- end p))
             (wasm/set! a (wasm/shl (wasm/i32-load8-u p :memory data) 16))
             (wasm/when (wasm/>u k 1) (wasm/set! a (wasm/bit-or a (wasm/shl (wasm/i32-load8-u (wasm/+ p 1) :memory data) 8))))
             (wasm/when (wasm/>u k 2) (wasm/set! a (wasm/bit-or a (wasm/i32-load8-u (wasm/+ p 2) :memory data))))
             (wasm/i32-store8 q (_b64c (wasm/bit-and (wasm/shr-u a 18) 63)) :memory data)
             (wasm/i32-store8 (wasm/+ q 1) (_b64c (wasm/bit-and (wasm/shr-u a 12) 63)) :memory data)
             (wasm/i32-store8 (wasm/+ q 2) (wasm/if (wasm/>u k 1) (_b64c (wasm/bit-and (wasm/shr-u a 6) 63)) 61) :memory data)
             (wasm/i32-store8 (wasm/+ q 3) (wasm/if (wasm/>u k 2) (_b64c (wasm/bit-and a 63)) 61) :memory data)
             (wasm/set! p (wasm/+ p 3))
             (wasm/set! q (wasm/+ q 4))
             (wasm/br l)))
         (wasm/- q dst)))

     ;; _b64c(v) → the standard-alphabet character of the 6-bit value v
     (wasm/defn- _b64c [v]
       (wasm/when (wasm/<u v 26) (wasm/return (wasm/+ v 65)))
       (wasm/when (wasm/<u v 52) (wasm/return (wasm/+ v 71)))
       (wasm/when (wasm/<u v 62) (wasm/return (wasm/- v 4)))
       (wasm/if (wasm/= v 62) 43 47))

     ;; eve_page_stats(out) — six i32s at out, every one written: table entries · adoptions · faults thrown · table hits ·
     ;; the table's region base (0: none yet) · this slab's region count (REGION_CTR_OFF). The page receipts of
     ;; program_runtime.vs rt-kstat-pages.
     (wasm/defn eve_page_stats {:return :none} [out]
       (wasm/let [t :- :i32 (_pt_root 0)]
         (wasm/i32-store out (wasm/if t (wasm/atomic-load :i32 (wasm/+ t 4)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 4) (wasm/if t (wasm/atomic-load :i32 (wasm/+ t 8)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 8) (wasm/if t (wasm/atomic-load :i32 (wasm/+ t 12)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 12) (wasm/if t (wasm/atomic-load :i32 (wasm/+ t 16)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 16) t :memory data)
         (wasm/i32-store (wasm/+ out 20) (wasm/atomic-load :i32 (wasm/global-get REGION_CTR_OFF)) :memory data)))

     ;; eve_region_evict(base) → the epoch the eviction is stamped with (retire_epoch_inc, the post-increment epoch: a
     ;; reader that pinned before it may still hold an address in the region), or -1 when base is not the base of a
     ;; resident ADOPTED page (owner PT_ADOPTED_OWNER: a page of this slab's own allocator is never evicted here — its
     ;; blocks are handed out, freed and queued by address). One CAS turns the header's PAGE_MAGIC into PT_EVICTED_MAGIC;
     ;; no other byte is written (rule 12), so a reader already inside the page reads it whole until the region is reused.
     ;; The region stays the caller's (a window slot of vs.mmap's value window, remapped once eve_region_reusable says so).
     (wasm/defn eve_region_evict [base]
       (wasm/let [t :- :i32 0
               s :- :i32 0]
         (wasm/when (wasm/<u base (wasm/global-get HEADER_SIZE)) (wasm/return -1))
         (wasm/when (wasm/bit-and (wasm/- base (wasm/global-get HEADER_SIZE)) (wasm/- (wasm/global-get REGION_SIZE) 1))
           (wasm/return -1))
         (wasm/when (wasm/>u (wasm/+ base (wasm/global-get REGION_SIZE)) (wasm/* (wasm/memory-size) 65536)) (wasm/return -1))
         (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/+ base (wasm/global-get PHV2_OWNER))) (wasm/global-get PT_ADOPTED_OWNER))
           (wasm/return -1))
         ;; a block page still being filled is refused (BLOCK PAGES: its writers bump into it); it ages out once replaced
         (wasm/when (_bp_page_p base)
           (wasm/when (_bp_current_p base) (wasm/return -1)))
         (wasm/when (wasm/not= (wasm/atomic-rmw-cas :i32 base (wasm/global-get PAGE_MAGIC) (wasm/global-get PT_EVICTED_MAGIC))
                               (wasm/global-get PAGE_MAGIC))
           (wasm/return -1))
         (wasm/set! s (retire_epoch_inc))
         (wasm/set! t (_pt_root 0))
         (wasm/when t
           (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 20) 1))
           (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 28) -1)))
         s))

     ;; eve_region_release(base) → eve_region_evict, then the region onto alloc.vs's free list under that stamp: the next
     ;; adoption claims it (claim_region_reuse) once no pinned reader can see it. -1 as eve_region_evict.
     (wasm/defn eve_region_release [base]
       (wasm/let [s :- :i32 (eve_region_evict base)]
         (wasm/when (wasm/= s -1) (wasm/return -1))
         (wasm/drop (region_free_push base s))
         s))

     ;; eve_region_reusable(stamp) → 1 iff a region evicted under stamp can be written again: min_safe - stamp >= 2
     ;; (retire_min_safe_epoch — the lowest epoch a reader pins — and retire_sweep's margin). A PREDICATE: it reads the
     ;; gate and writes no gate state (the sweep floor stays where it was; the one write under it is retire.vs's statistics
     ;; counter RT_CNT_RING_SLOTS_OFF, which retire_min_safe_epoch adds its visited ring slots to) — L14 unit 7 round 3 (the round-2 audit's N-D): round 2 had it advance the sweep floor
     ;; (_pt_min_safe), so a question moved retire.vs's state. The floor advance belongs to a CALLER that makes many
     ;; checks: the adoption claim (_pt_min_safe, above) and a window tier's recycle (vs.tier -window-recycle!:
     ;; rt-epoch-swept! of rt-epoch-min-safe), each once per run rather than once per question.
     (wasm/defn eve_region_reusable [stamp]
       (wasm/>= (wasm/- (retire_min_safe_epoch) stamp) 2))

     ;; eve_region_stats(out) — thirteen i32 at out (a 64-B block), every one written: adopted pages resident · evictions ·
     ;; reloads · registrations · the free list's entries · its pushes · its reuses · its refused pushes · this slab's
     ;; claimed regions (REGION_CTR_OFF) · table entries · regions held now · holds taken · holds released (L04 MF1,
     ;; alloc.vs THE HOLD COUNTS). The working-set receipts (program_runtime.vs rt-kstat-tier).
     (wasm/defn eve_region_stats {:return :none} [out]
       (wasm/let [t :- :i32 (_pt_root 0)]
         (wasm/i32-store out (wasm/if t (wasm/atomic-load :i32 (wasm/+ t 28)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 4) (wasm/if t (wasm/atomic-load :i32 (wasm/+ t 20)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 8) (wasm/if t (wasm/atomic-load :i32 (wasm/+ t 24)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 12) (wasm/if t (wasm/atomic-load :i32 (wasm/+ t 32)) 0) :memory data)
         (region_free_stats (wasm/+ out 16))
         (wasm/i32-store (wasm/+ out 32) (wasm/atomic-load :i32 (wasm/global-get REGION_CTR_OFF)) :memory data)
         (wasm/i32-store (wasm/+ out 36) (wasm/if t (wasm/atomic-load :i32 (wasm/+ t 4)) 0) :memory data)
         (region_hold_stats (wasm/+ out 40))))

     ;; ============================================================
     ;; HELD VALUES (L04 MF1 — the operator ruling of 2026-10-13, late evening ET: a value a form holds between rows is the
     ;; form's own data and always reads its own bytes; a held value's backing transition goes through the same
     ;; arbitration as every other cross-thread change, never silent to the holder. The coordinator's decision of
     ;; 2026-10-14 under it: the plan's hold ledger (L04 C10) extended to the tier.)
     ;; The value a row answers is a raw offset the compiled form keeps in a local (measured: leg:r.g -> program_runtime.vs
     ;; pg_rt_get a0 -> runtime_get loads the block header at a0). When the form BINDS it (a let / loop local whose static
     ;; type is a slab offset) and it lies in an ADOPTED page, the region is HELD (alloc.vs THE HOLD COUNTS) from the
     ;; binding (eve_region_bind, called by the emitter's r.h) until the binding's scope ends (eve_region_unbind, r.l) — L04
     ;; MF1 round 2b, the coordinator's ruling A of 2026-10-14: a row's answer holds nothing, so a unit that scans N pages
     ;; holds no region. What a throw's unwinding skips stays on this thread's list and is released by the registration
     ;; lifetime of the unit: the top-level form, the task, the request (eve_hold_release_to the unit's mark). A value an
     ;; atom, var, def, map or side table stores holds NO region: the hold ledger that held those (retire.vs rt_lg_region)
     ;; is deleted (memory-model.md, the ledger row), so a program with units runs the policy only when no unit is open
     ;; (program_runtime.vs pm_policy_at_rest / pm_tick: MEASURED 2026-12-05, a mid-unit eviction under a value the unit
     ;; still read — a chat01 cas-root refused claim/foreign-block). The policy may still EVICT the page (the header's
     ;; magic only: every other byte stays, so the holder reads its own bytes); the region's REUSE, the transition that
     ;; would replace those bytes, is refused while it is held (claim_region_reuse; a window tier's recycle asks
     ;; eve_region_held). Not an epoch pin: only the regions of values the form holds are held; every other
     ;; evicted region is reused as before.
     ;; THE LIST is this thread's (ThreadUnsafe_EVE_HOLD_TOP / _DEPTH): chunks of class 9 (1,088 B) — +0 the previous
     ;; chunk (0 none) · +4 entries in this chunk · +8 reserved (written 0) · +12 reserved (written 0) · from +16 up to
     ;; HOLD_PER_CHUNK region bases. One count per entry: the list and the counts move together, and NOTHING DEDUPES BY
     ;; REGION BASE (round 3, the round-2b audit's B1: a hold is a COUNT owned by whatever reaches the value — a let local and a
     ;; closure's capture of the same value are two holds, and the let's exit gives back one). A thread that dies holding
     ;; leaks the regions (leak over use-after-free, as the ledger's DEGRADED).
     ;; ============================================================
     (wasm/global HOLD_PER_CHUNK 268)
     (wasm/global HOLD_UNBIND_SCAN 32)

     ;; _hold_region(off) → the region base of an ADOPTED page (owner PT_ADOPTED_OWNER, magic PAGE or EVCT) off lies in,
     ;; else 0: a block of this slab's own allocator, a header cell, an immediate, an offset past memory
     (wasm/defn- _hold_region [off]
       (region_adopted_base off))

     ;; _hold_push(b) — the entry for a hold whose count region_hold_add already took: onto this thread's list, a new top
     ;; chunk when there is none or it is full. A chunk that cannot be allocated keeps the count without an entry: the
     ;; region is never reused again (leak over use-after-free). The two words a new chunk's header writes 0 (+8, +12) are
     ;; the chunk's own LIVE header words — written explicitly like every other field of the block just handed to the chunk,
     ;; never a scrub of a freed or reused block (rule 3); the entries are written one at a time as they are pushed.
     (wasm/defn- _hold_push {:return :none} [b]
       (wasm/let [t :- :i32 (wasm/global-get ThreadUnsafe_EVE_HOLD_TOP)
               n :- :i32 0
               c :- :i32 0]
         (wasm/when t (wasm/set! n (wasm/i32-load (wasm/+ t 4) :memory data)))
         (wasm/when (wasm/or (wasm/zero? t) (wasm/>=u n (wasm/global-get HOLD_PER_CHUNK)))
           (wasm/set! c (rt_alloc_manual 9))
           (wasm/when (wasm/<= c 0) (wasm/return))
           (wasm/i32-store c t :memory data)
           (wasm/i32-store (wasm/+ c 4) 0 :memory data)
           (wasm/i32-store (wasm/+ c 8) 0 :memory data)
           (wasm/i32-store (wasm/+ c 12) 0 :memory data)
           (wasm/global-set ThreadUnsafe_EVE_HOLD_TOP c)
           (wasm/set! t c)
           (wasm/set! n 0))
         (wasm/i32-store (wasm/+ t (wasm/+ 16 (wasm/shl n 2))) b :memory data)
         (wasm/i32-store (wasm/+ t 4) (wasm/+ n 1) :memory data)
         (wasm/global-set ThreadUnsafe_EVE_HOLD_DEPTH (wasm/+ (wasm/global-get ThreadUnsafe_EVE_HOLD_DEPTH) 1))))

     ;; BINDING-SITE HOLDS (L04 MF1 round 2b — the coordinator's ruling A of 2026-10-14 12:50 AM ET, under the operator
     ;; ruling): the compiled form takes the hold where a value becomes its DATA — after the local.set of a let / loop
     ;; binding whose static type is a slab offset (the emitter's `r.h` leg, program_runtime.vs pg_hold_bind) — and gives
     ;; it back where the binding's scope ends (`r.l`: every value exit of the let, the recur that rebinds a loop local, a
     ;; loop's exit). Exact, one count per binding: no dedupe (a hold taken twice is released twice), so a loop that
     ;; binds one page value per iteration and releases it at the recur holds one region at a time (the 64+4 bound
     ;; holds, and the evicted regions are reused). A hold the unwinding missed (a throw out of the let) stays on the
     ;; list and is released by the unit's end (eve_hold_release_to), as the row holds were.
     ;; A CLOSURE BINDING HOLDS WHAT IT CAPTURES (round 4, the round-3 audit's MF-1 / X19: a hold is owned by whatever REACHES the
     ;; value). A let / param local bound to a program closure ('clo ': closures.vs, capture count @+16, captures from +24) lies in this
     ;; slab's own allocator, never in an adopted page, so the range check above found nothing to hold — and a closure a form holds but
     ;; neither made (cap_store's holds die with the unit that made it) nor stored (the ledger's descent ends at the swap that replaces
     ;; the version) read another page's bytes once its captures' regions were reused. eve_region_bind / _unbind now DESCEND the
     ;; captures: each capture that lies in an adopted page is one hold (a count, pushed on the list), a capture that is itself a
     ;; closure is descended in turn (HOLD_CLO_DEPTH levels; a deeper capture is not held — named). The unbind walks the captures in
     ;; REVERSE of the bind's order, so each release finds its entry at the top of the list (the 32-entry scan is not the limit for
     ;; a closure's own captures). The captures are immutable after construction (closures.vs writes them once, in clo_new's arms), so
     ;; the bind and the unbind read the same set.
     ;; eve_region_bind(off) → the number of holds taken: 1 when off lies in an adopted page and its region's hold count was raised and
     ;; the hold pushed on this thread's list; for a closure, the sum over its captures; else 0 — a range check, no allocation unless
     ;; a chunk is needed
     (wasm/global HOLD_CLO_DEPTH 64)
     (wasm/global HOLD_TK_CLO 1668050720)
     (wasm/global HOLD_CLO_HDR 24)

     ;; _hold_clo_capc(off) → the capture count of the program closure at off, or -1 when off is not a readable closure block: an
     ;; immediate, an unaligned or out-of-memory offset, a block whose first word is not 'clo ', a count the block does not fit
     (wasm/defn- _hold_clo_capc [off]
       (wasm/let [n :- :i32 0
               end :- :i32 (wasm/shl (wasm/memory-size) 16)]
         (wasm/when (wasm/<u off (wasm/global-get HEADER_SIZE)) (wasm/return -1))
         (wasm/when (wasm/not= (wasm/bit-and off 3) 0) (wasm/return -1))
         (wasm/when (wasm/>u (wasm/+ off (wasm/global-get HOLD_CLO_HDR)) end) (wasm/return -1))
         (wasm/when (wasm/not= (wasm/i32-load off :memory data) (wasm/global-get HOLD_TK_CLO)) (wasm/return -1))
         (wasm/set! n (wasm/i32-load (wasm/+ off 16) :memory data))
         (wasm/when (wasm/>u n 65535) (wasm/return -1))
         (wasm/when (wasm/>u (wasm/+ off (wasm/+ (wasm/global-get HOLD_CLO_HDR) (wasm/shl n 2))) end) (wasm/return -1))
         n))

     ;; THE SCRATCH BACKSTOP (c-speed U2.1 K5; PLAN.md §2.A "Backstops", vs/bench/runs-2026-11-05/cspeed/PLAN.md:85-183). A
     ;; per-thread scratch run (vs.ThreadUnsafePscr) is claimed and marked exactly like an mm_reserve window — every region
     ;; recorded foreign (region_foreign_mark), a non-page tombstone at every later region base, the run count @+4, 'PSCR'
     ;; @+8 and 'FRGN' @+0 stored last — and holds no value: no address in it may become a value word (rule 12 (b)). So a
     ;; scratch address that reaches a counted store (tally.vs tl_hold_d / tl_hold_d_u0, tally_hold's d = 0 arms), a
     ;; permanent hold (tally_permanent) or a region bind (_hold_bind_at below) TRAPS here instead of being "held
     ;; nothing". Each caller reaches it only for a word it does not describe. Bounds first, tl_desc's own guards in its
     ;; order: at least HEADER_SIZE (the base below cannot wrap), 4-aligned (no block address is otherwise), v + 32 inside
     ;; the memory; then the region base is v's own (a mask: region-aligned and 64 KiB-aligned, so its +0..+11 lie inside
     ;; the memory) and only its +0 and +8 are read — the words tl_desc and region_adopted_base already read there (a
     ;; non-page region base is raw under the keystream: ks.vs class (b)). A foreign run without 'PSCR' (an mm_reserve
     ;; window, _pt_refuse's region) answers as before: nothing traps.
     ;; THE LATER REGIONS OF A RUN (K2, STATUS-CLOJURE-RUNTIME entry 5 B (4)): past a run's first MiB every region base
     ;; holds the -1 tombstone, not 'FRGN', and the backstop read only v's own base — an address in a grown run's second
     ;; region or beyond answered "held nothing" like any garbage word (vs/wasm-threads/tests/kernel_direct_pscr_backstop.py
     ;; b7 is the pin). Now a -1 base is followed back: only a region the foreign record names can be a run's, so the
     ;; record is asked first (no byte read), then the walk steps back one region at a time over the tombstones to the
     ;; first base holding another word, which must be the run's own — 'FRGN', 'PSCR', and a region count (+4) that
     ;; reaches v. A -1 that is a window's data, or a foreign region past a run's count, answers as before (b8).
     (wasm/defn- _pscr_backstop {:return :none} [v]
       (wasm/let [region :- :i32 0]
         (wasm/when (wasm/<u v (wasm/global-get HEADER_SIZE)) (wasm/return))
         (wasm/when (wasm/bit-and v 3) (wasm/return))
         (wasm/when (wasm/>u v (wasm/- (wasm/shl (wasm/memory-size) 16) 32)) (wasm/return))
         (wasm/set! region (wasm/+ (wasm/global-get HEADER_SIZE)
                                   (wasm/bit-and (wasm/- v (wasm/global-get HEADER_SIZE))
                                                 (wasm/- 0 (wasm/global-get REGION_SIZE)))))
         (wasm/when (wasm/= (wasm/i32-load region :memory data) -1)
           (wasm/when (wasm/zero? (region_in_foreign_run v)) (wasm/return))
           (wasm/block found
             (wasm/loop back
               (wasm/when (wasm/<=u region (wasm/global-get HEADER_SIZE)) (wasm/return))
               (wasm/set! region (wasm/- region (wasm/global-get REGION_SIZE)))
               (wasm/br-if found (wasm/not= (wasm/i32-load region :memory data) -1))
               (wasm/br back)))
           (wasm/when (wasm/not= (wasm/i32-load region :memory data) 1313296966) (wasm/return))              ;; 'FRGN'
           (wasm/when (wasm/not= (wasm/i32-load (wasm/+ region 8) :memory data) 1380143952) (wasm/return))   ;; 'PSCR'
           (wasm/when (wasm/>=u v (wasm/+ region (wasm/* (wasm/i32-load (wasm/+ region 4) :memory data)
                                                        (wasm/global-get REGION_SIZE))))
             (wasm/return))                                                                                  ;; past the run
           (wasm/unreachable))
         (wasm/when (wasm/not= (wasm/i32-load region :memory data) 1313296966) (wasm/return))              ;; 'FRGN'
         ;; 'PSCR' — or 'DSTK' (thread_word.vs THE DATA STACK, P4): a temporary that reached a store not taught to promote it
         (wasm/when (wasm/bit-and (wasm/not= (wasm/i32-load (wasm/+ region 8) :memory data) 1380143952)
                                  (wasm/not= (wasm/i32-load (wasm/+ region 8) :memory data) 1263817540))
           (wasm/return))
         (wasm/unreachable)))

     (wasm/defn- _hold_bind_at [off depth]
       (wasm/let [b :- :i32 (_hold_region off)
               n :- :i32 0
               i :- :i32 0
               acc :- :i32 0]
         (wasm/when b
           (wasm/when (wasm/< (region_hold_add b 1) 0) (wasm/return 0))
           (_hold_push b)
           (wasm/return 1))
         ;; no adopted page: a scratch address (the bound word, or a closure's capture) traps (K5), before any byte of the
         ;; run is read as a closure
         (_pscr_backstop off)
         (wasm/when (wasm/>=u depth (wasm/global-get HOLD_CLO_DEPTH)) (wasm/return 0))
         (wasm/set! n (_hold_clo_capc off))
         (wasm/when (wasm/< n 0) (wasm/return 0))
         (wasm/block dn
           (wasm/loop step
             (wasm/br-if dn (wasm/>=u i n))
             (wasm/set! acc (wasm/+ acc (_hold_bind_at (wasm/i32-load (wasm/+ off (wasm/+ (wasm/global-get HOLD_CLO_HDR) (wasm/shl i 2))) :memory data)
                                                      (wasm/+ depth 1))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         acc))

     (wasm/defn eve_region_bind [off]
       (_hold_bind_at off 0))

     ;; _hold_unbind_region(b) → 1 when a hold of region base b was found on this thread's list and released, else 0
     ;; (no list; the entry is not among the top HOLD_UNBIND_SCAN of the top chunk — it stays held to the unit's end, which is a
     ;; leak of one hold, never an early release). The entry leaves the list by taking the top entry's place (the stack stays dense;
     ;; an entry that moves down is released no earlier than before). An emptied top chunk is freed when an earlier chunk exists; the
     ;; last chunk stays (no allocation per hold/release pair).
     (wasm/defn- _hold_unbind_region [b]
       (wasm/let [t :- :i32 (wasm/global-get ThreadUnsafe_EVE_HOLD_TOP)
               n :- :i32 0
               i :- :i32 0
               p :- :i32 0]
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/set! n (wasm/i32-load (wasm/+ t 4) :memory data))
         (wasm/set! i n)
         (wasm/block miss
           (wasm/loop scan
             (wasm/br-if miss (wasm/zero? i))
             (wasm/br-if miss (wasm/>=u (wasm/- n i) (wasm/global-get HOLD_UNBIND_SCAN)))
             (wasm/set! i (wasm/- i 1))
             (wasm/when (wasm/= (wasm/i32-load (wasm/+ t (wasm/+ 16 (wasm/shl i 2))) :memory data) b)
               (wasm/drop (region_hold_add b -1))
               (wasm/i32-store (wasm/+ t (wasm/+ 16 (wasm/shl i 2)))
                               (wasm/i32-load (wasm/+ t (wasm/+ 16 (wasm/shl (wasm/- n 1) 2))) :memory data) :memory data)
               (wasm/i32-store (wasm/+ t 4) (wasm/- n 1) :memory data)
               (wasm/global-set ThreadUnsafe_EVE_HOLD_DEPTH (wasm/- (wasm/global-get ThreadUnsafe_EVE_HOLD_DEPTH) 1))
               (wasm/when (wasm/zero? (wasm/- n 1))
                 (wasm/set! p (wasm/i32-load t :memory data))
                 (wasm/when p
                   (wasm/drop (free_block_off t))
                   (wasm/global-set ThreadUnsafe_EVE_HOLD_TOP p)))
               (wasm/return 1))
             (wasm/br scan)))
         0))

     (wasm/defn- _hold_unbind_at [off depth]
       (wasm/let [b :- :i32 (_hold_region off)
               n :- :i32 0
               i :- :i32 0
               acc :- :i32 0]
         (wasm/when b (wasm/return (_hold_unbind_region b)))
         (wasm/when (wasm/>=u depth (wasm/global-get HOLD_CLO_DEPTH)) (wasm/return 0))
         (wasm/set! n (_hold_clo_capc off))
         (wasm/when (wasm/< n 0) (wasm/return 0))
         (wasm/set! i n)
         (wasm/block dn
           (wasm/loop step
             (wasm/br-if dn (wasm/zero? i))
             (wasm/set! i (wasm/- i 1))
             (wasm/set! acc (wasm/+ acc (_hold_unbind_at (wasm/i32-load (wasm/+ off (wasm/+ (wasm/global-get HOLD_CLO_HDR) (wasm/shl i 2))) :memory data)
                                                        (wasm/+ depth 1))))
             (wasm/br step)))
         acc))

     ;; eve_region_unbind(off) → the number of holds released: 1 when a hold of off's region was found on this thread's list and
     ;; released, else 0; for a closure, the sum over its captures (in reverse of the bind's order)
     (wasm/defn eve_region_unbind [off]
       (_hold_unbind_at off 0))

     ;; eve_hold_reset() → 1 when a hold table existed and was reset (alloc.vs region_hold_reset): a run's start (THE LINK's
     ;; run-begin hook, program_runtime.vs rt-hold-reset) — a slab image a previous run left carries counts of holders that
     ;; died with it (M3)
     (wasm/defn eve_hold_reset []
       ;; BOOTINTERN (box 2026-11-16): a run's start closes the boot intern batch (string.vs) before its first form
       (wasm/drop (string_intern_batch_close))
       (region_hold_reset))

     ;; eve_hold_mark() → this thread's hold-list depth: a unit's start (a top-level form, a task, a request) keeps it and
     ;; hands it to eve_hold_release_to at its end, so a unit nested in another releases only what it pushed
     (wasm/defn eve_hold_mark []
       (wasm/global-get ThreadUnsafe_EVE_HOLD_DEPTH))

     ;; eve_hold_release_to(mark) → the entries released: this thread's list popped down to depth mark, each entry's hold
     ;; released (alloc.vs region_hold_add -1: the region becomes claimable by the first claim after its last release);
     ;; an emptied chunk is freed (free_block_off; never scrubbed). A mark at or above the depth releases nothing.
     (wasm/defn eve_hold_release_to [mark]
       (wasm/let [t :- :i32 (wasm/global-get ThreadUnsafe_EVE_HOLD_TOP)
               d :- :i32 (wasm/global-get ThreadUnsafe_EVE_HOLD_DEPTH)
               n :- :i32 0
               p :- :i32 0
               r :- :i32 0]
         (wasm/when (wasm/< mark 0) (wasm/set! mark 0))
         (wasm/block done
           (wasm/loop again
             (wasm/br-if done (wasm/<=u d mark))
             (wasm/br-if done (wasm/zero? t))
             (wasm/set! n (wasm/i32-load (wasm/+ t 4) :memory data))
             (wasm/when (wasm/zero? n)
               (wasm/set! p (wasm/i32-load t :memory data))
               (wasm/drop (free_block_off t))
               (wasm/set! t p)
               (wasm/global-set ThreadUnsafe_EVE_HOLD_TOP t)
               (wasm/br again))
             (wasm/set! n (wasm/- n 1))
             (wasm/drop (region_hold_add (wasm/i32-load (wasm/+ t (wasm/+ 16 (wasm/shl n 2))) :memory data) -1))
             (wasm/i32-store (wasm/+ t 4) n :memory data)
             (wasm/set! d (wasm/- d 1))
             (wasm/set! r (wasm/+ r 1))
             (wasm/when (wasm/zero? n)
               (wasm/set! p (wasm/i32-load t :memory data))
               (wasm/drop (free_block_off t))
               (wasm/set! t p)
               (wasm/global-set ThreadUnsafe_EVE_HOLD_TOP t))
             (wasm/br again)))
         (wasm/global-set ThreadUnsafe_EVE_HOLD_DEPTH d)
         r))

     ;; eve_region_held(off) → the hold count of the region off lies in (0: not held). A window tier's recycle asks it
     ;; before it remaps a slot over another page (vs.tier -window-ready, row rt-region-held?).
     (wasm/defn eve_region_held [off]
       (wasm/when (wasm/<u off (wasm/global-get HEADER_SIZE)) (wasm/return 0))
       (region_held (_eve_region_base off)))

     ;; eve_hold_stats(out) — four i32 at out, every one written: this thread's hold-list depth · regions held now (every
     ;; thread) · holds taken · holds released
     (wasm/defn eve_hold_stats {:return :none} [out]
       (wasm/i32-store out (wasm/global-get ThreadUnsafe_EVE_HOLD_DEPTH) :memory data)
       (region_hold_stats (wasm/+ out 4)))

     ;; eve_page_adopted(out, cap) → how many adopted pages are resident (the table's ready entries whose region still
     ;; carries their page), writing the first cap of them at out as [region base:i32][registration sequence:i32] — the
     ;; working-set policy's candidates, oldest = the lowest sequence. Reads the table's region only (no walk of the slab's
     ;; regions, so an eve-mmap slab's evicted regions are not faulted back in).
     (wasm/defn eve_page_adopted [out cap]
       (wasm/let [t :- :i32 (_pt_root 0)
               i :- :i32 0
               n :- :i32 0
               e :- :i32 0
               b :- :i32 0]
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i (wasm/global-get PT_SLOTS)))
             (wasm/set! e (wasm/+ t (wasm/+ (wasm/global-get PT_HDR) (wasm/* i 32))))
             (wasm/when (wasm/= (wasm/atomic-load :i32 e) 2)
               (wasm/set! b (wasm/i32-load (wasm/+ e 4) :memory data))
               (wasm/when (_pt_holds b (wasm/i64-load (wasm/+ e 16) :memory data) (wasm/i64-load (wasm/+ e 24) :memory data))
                 (wasm/when (wasm/<u n cap)
                   (wasm/i32-store (wasm/+ out (wasm/shl n 3)) b :memory data)
                   (wasm/i32-store (wasm/+ out (wasm/+ (wasm/shl n 3) 4)) (wasm/i32-load (wasm/+ e 8) :memory data) :memory data))
                 (wasm/set! n (wasm/+ n 1))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         n))

     ;; eve_region_cid_page(cid) → the region base in this slab whose page header carries the 16-B CID at cid, by a walk
     ;; over the claimed regions, else the table's answer, else 0 — the exporter finds a page by the CID a slot names.
     (wasm/defn eve_region_cid_page [cid]
       (wasm/let [n :- :i32 (wasm/atomic-load :i32 (wasm/global-get REGION_CTR_OFF))
               k :- :i32 0
               b :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u k n))
             (wasm/set! b (wasm/+ (wasm/global-get HEADER_SIZE) (wasm/* k (wasm/global-get REGION_SIZE))))
             (wasm/br-if d (wasm/>u (wasm/+ b 64) (wasm/* (wasm/memory-size) 65536)))
             ;; alloc.vs region_head: a region that holds no page answers 0, and no byte of it is believed — a large text's or
             ;; a work buffer's bytes may read like a page header (a page's own text decoded in memory does), and a foreign
             ;; run's are a mapped file's (a read past the file's end faults, SIGBUS)
             (wasm/when (wasm/= (region_head b) (wasm/global-get PAGE_MAGIC))
               (wasm/when (wasm/= (wasm/i64-load (wasm/+ b (wasm/global-get PHV2_PAGE_CID)) :memory data)
                                  (wasm/i64-load cid :memory data))
                 (wasm/when (wasm/= (wasm/i64-load (wasm/+ b (wasm/+ (wasm/global-get PHV2_PAGE_CID) 8)) :memory data)
                                    (wasm/i64-load (wasm/+ cid 8) :memory data))
                   (wasm/return b))))
             (wasm/set! k (wasm/+ k 1))
             (wasm/br l)))
         (eve_page_lookup cid)))

     ;; ── THE SHA TABLE (P8): the table, the canonical value image, a block's wire image, adoption, the by-content arm ──
     ;; (eve/doc/network-atoms/IMPL-PLAN.md §4.4, §9 A9.) A block on the wire is its WIRE IMAGE (WIRE.md §7): a collection
     ;; block's SEAL IMAGE, exactly the bytes seal_block hashed ([tag][payload], every inner slot as its bands 48..112, a
     ;; deferred slot's content image filled), stored under its own SHA @80 — a SET root's under that SHA XOR 0xEE…, the band its
     ;; parent carries for it; a value block's canonical bytes (_val_canon_sha), stored under their SHA-256. eve_block_image
     ;; cuts the image of a block of this slab; eve_block_adopt rebuilds the block from one; a slot that names a block by
     ;; content (CID 0, inner 0, ACTIVE, the key @80) is answered through this table, else it is the by-SHA fault.

     ;; _st_root(create) → the table's region base, or 0 (none yet and !create, or claim_low failed); the page
     ;; table's _pt_root, cell SHA_TABLE_ROOT_OFF
     (wasm/defn- _st_root [create]
       (wasm/let [t :- :i32 0
               r :- :i32 0
               i :- :i32 0
               w :- :i32 0]
         (wasm/block done
           (wasm/loop spin
             (wasm/set! t (wasm/atomic-load :i32 (wasm/global-get SHA_TABLE_ROOT_OFF)))
             (wasm/br-if done (wasm/>u t 1))
             (wasm/set! w (wasm/+ w 1))
             (wasm/when (wasm/>u w (wasm/global-get PT_SPIN_LIMIT)) (wasm/return 0))
             (wasm/when (wasm/zero? create) (wasm/return 0))
             (wasm/when (wasm/zero? t)
               (wasm/when (wasm/zero? (wasm/atomic-rmw-cas :i32 (wasm/global-get SHA_TABLE_ROOT_OFF) 0 1))
                 (wasm/set! r (claim_low 1))
                 (wasm/when (wasm/< r 0)
                   (wasm/atomic-store :i32 (wasm/global-get SHA_TABLE_ROOT_OFF) 0)
                   (wasm/return 0))
                 (wasm/i32-store r (wasm/global-get ST_MAGIC) :memory data)
                 (wasm/set! i 4)
                 (wasm/block hd
                   (wasm/loop hl
                     (wasm/br-if hd (wasm/>=u i (wasm/global-get ST_HDR)))
                     (wasm/i32-store (wasm/+ r i) 0 :memory data)
                     (wasm/set! i (wasm/+ i 4))
                     (wasm/br hl)))
                 (wasm/set! i 0)
                 (wasm/block ed
                   (wasm/loop el
                     (wasm/br-if ed (wasm/>=u i (wasm/global-get ST_SLOTS)))
                     (wasm/i32-store (wasm/+ r (wasm/+ (wasm/global-get ST_HDR) (wasm/* i (wasm/global-get ST_ENTRY)))) 0 :memory data)
                     (wasm/set! i (wasm/+ i 1))
                     (wasm/br el)))
                 (wasm/atomic-store :i32 (wasm/global-get SHA_TABLE_ROOT_OFF) r)
                 (wasm/return r)))
             (wasm/br spin)))
         t))

     ;; _sha32_eqx(a, b, x) → 1 iff the 32 bytes at a, each 8-byte word XOR x, equal the 32 bytes at b (x 0: plain
     ;; equality; x 0xEE…: a set root's own SHA against the key its parent carries for it)
     (wasm/defn- _sha32_eqx [a :- :i32 b :- :i32 x :- :i64]
       (wasm/when (wasm/not= (wasm/bit-xor (wasm/i64-load a :memory data) x) (wasm/i64-load b :memory data)) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/bit-xor (wasm/i64-load (wasm/+ a 8) :memory data) x) (wasm/i64-load (wasm/+ b 8) :memory data))
         (wasm/return 0))
       (wasm/when (wasm/not= (wasm/bit-xor (wasm/i64-load (wasm/+ a 16) :memory data) x) (wasm/i64-load (wasm/+ b 16) :memory data))
         (wasm/return 0))
       (wasm/= (wasm/bit-xor (wasm/i64-load (wasm/+ a 24) :memory data) x) (wasm/i64-load (wasm/+ b 24) :memory data)))

     ;; _set_root_p(b) → 1 iff b is a map root (tag 0xED under MAP_ROOT_CID) whose flag byte @517 carries knc-flag-set
     ;; (bit 0): the one block kind a parent images by its SHA XOR 0xEE… (_slot_image tier 1). The flag byte is read only
     ;; once the tag and the CID name a map root (a class-7 block, 576 B, holds it).
     (wasm/defn- _set_root_p [b]
       (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ b 256) :memory data) (wasm/global-get T_MAP)) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i64-load b :memory data) (wasm/global-get MAP_ROOT_CID_LO)) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i64-load (wasm/+ b 8) :memory data) (wasm/global-get MAP_ROOT_CID_HI)) (wasm/return 0))
       (wasm/bit-and (wasm/i32-load8-u (wasm/+ b (wasm/global-get ROOT_FLAGS_OFF)) :memory data) 1))

     ;; _val_kind(v) → 1 a STRING_LEAF, 2 a flat-bytes value (a typekey _slot_flat_kind knows @0: a keyword, a char, a
     ;; bigint, a bigdec, a ratio), 3 a kernel keyword (string.vs string_to_keyword, eve_core.vs ec_kw_new: the full
     ;; KEYWORD_CID, a count ≥ 2 @16, ':' first @24 — its kind and its name), 0 any other block — the value blocks a
     ;; parent images by content (tiers 3, 3b) and the table can hold. Read off the head at v (the byte @24 only under a
     ;; count ≥ 2); a flat value's bytes 4..15 are not read (lit_bytes leaves them unwritten). An IR node shares the
     ;; keyword CID (ir.vs); _slot_image tells it apart by its allocation class.
     (wasm/defn- _val_kind [v]
       (wasm/when (wasm/= (wasm/i64-load v :memory data) (wasm/global-get STRING_LEAF_CID_LO))
         (wasm/when (wasm/= (wasm/i64-load (wasm/+ v 8) :memory data) (wasm/global-get STRING_LEAF_CID_HI))
           (wasm/return 1)))
       (wasm/when (wasm/= (wasm/i64-load v :memory data) (wasm/global-get KEYWORD_CID_LO))
         (wasm/when (wasm/= (wasm/i64-load (wasm/+ v 8) :memory data) (wasm/global-get KEYWORD_CID_HI))
           (wasm/when (wasm/>=u (wasm/i32-load (wasm/+ v 16) :memory data) 2)
             (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ v 24) :memory data) (wasm/global-get KEYWORD_LEAD_BYTE))
               (wasm/return 3)))))
       (wasm/when (_slot_flat_kind (wasm/i32-load v :memory data)) (wasm/return 2))
       0)

     ;; _val_canon_sha(v, kind, n, dst) — the SHA-256 of value block v's CANONICAL bytes into the 32 bytes at dst: its head
     ;; [CID or typekey 16][count n @16][word @20] then the n bytes @24, every head byte that is not content hashed as 0 —
     ;; a STRING_LEAF's index word @20 (program_runtime.vs THE INDEX WORD, a classification cache), a flat value's bytes
     ;; 4..15 (tier 3b's head: lit_bytes writes only the typekey and the count) and its word @20 but a char's (its code
     ;; point, content). The image a parent's slot carries for v (_slot_image tiers 3 / 3b), the key its blob is stored
     ;; under (WIRE.md §7), and the bytes eve_block_adopt rebuilds a value block from. The stream runs in the one-shot
     ;; sha256's own state under its lock (sha_compress's schedule region is shared), so nothing is allocated: total.
     (wasm/defn- _val_canon_sha {:return :none} [v kind n dst]
       (wasm/let [st :- :i32 (wasm/global-get SHA_PAD_BASE)]
         (sha_workspace_lock)
         (sha256_stream_init st)
         (wasm/if (wasm/not= kind 2)   ;; a string, a kernel keyword: [CID][count] then 4 zeros
           (wasm/do (sha256_stream_update st v 20)
                    (sha256_stream_zeros st 4))
           (wasm/do (sha256_stream_update st v 4)
                    (sha256_stream_zeros st 12)
                    (sha256_stream_update st (wasm/+ v 16) 4)
                    (wasm/if (wasm/= (wasm/i32-load v :memory data) (wasm/global-get EVE_TK_CHLF))
                      (sha256_stream_update st (wasm/+ v 20) 4)
                      (sha256_stream_zeros st 4))))
         (wasm/when n (sha256_stream_update st (wasm/+ v 24) n))
         (sha256_stream_final st dst)
         (sha_workspace_unlock)))

     ;; _val_image_kind(src, len) → the value kind (_val_kind) of a CANONICAL value image of len bytes at src, or 0: a
     ;; count @16 of exactly len − 24, a STRING_LEAF's word @20 zero, a flat value's bytes 4..15 zero and its word @20
     ;; zero unless it is a char's. A collection image's first byte is its tag (0x01 0x03 0x12 0x13 0xED), which neither
     ;; the STRING_LEAF CID's (0x32), the keyword CID's (0xDD) nor a typekey's ('f' 'w' 'n' 'c' 'o') is. The count is
     ;; read first, so _val_kind's byte @24 lies inside the image.
     (wasm/defn- _val_image_kind [src len]
       (wasm/let [k :- :i32 0]
         (wasm/when (wasm/<u len 24) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i32-load (wasm/+ src 16) :memory data) (wasm/- len 24)) (wasm/return 0))
         (wasm/set! k (_val_kind src))
         (wasm/when (wasm/zero? k) (wasm/return 0))
         (wasm/when (wasm/= k 2)
           (wasm/when (wasm/not= (wasm/i32-load (wasm/+ src 4) :memory data) 0) (wasm/return 0))
           (wasm/when (wasm/not= (wasm/i64-load (wasm/+ src 8) :memory data) 0N) (wasm/return 0))
           (wasm/when (wasm/not= (wasm/i32-load src :memory data) (wasm/global-get EVE_TK_CHLF))
             (wasm/when (wasm/not= (wasm/i32-load (wasm/+ src 20) :memory data) 0) (wasm/return 0)))
           (wasm/return 2))
         (wasm/when (wasm/not= (wasm/i32-load (wasm/+ src 20) :memory data) 0) (wasm/return 0))
         k))

     ;; _st_holds(b, key, kind) → 1 iff the block at b may answer for key: a value block (kind 1) of a value kind — never
     ;; retired (retire.vs's owned-blob rule takes a class-15 STRING_LEAF only; an adopted one is at most class 14), so
     ;; never reused under its entry — or a live ExtCID-headed collection block (_hdr_live: INNER_OFFSET = b, VERSION 3,
     ;; ACTIVE) whose own SHA is the key (a set root's, XOR 0xEE…) — and in every case only while the block page b lies in is resident and
     ;; of generation gen (BLOCK PAGES: an evicted or reused page names nothing; the next read faults the block in again).
     (wasm/defn- _st_holds [b key kind gen]
       (wasm/when (wasm/<u b (wasm/global-get HEADER_SIZE)) (wasm/return 0))
       (wasm/when (wasm/>u b (wasm/- (wasm/* (wasm/memory-size) 65536) 32)) (wasm/return 0))
       (wasm/when (wasm/zero? gen) (wasm/return 0))
       (wasm/when (wasm/not= (_bp_gen b) gen) (wasm/return 0))
       (wasm/when (wasm/= kind (wasm/global-get ST_KIND_VALUE))
         (wasm/when (wasm/>u b (wasm/- (wasm/* (wasm/memory-size) 65536) 24)) (wasm/return 0))
         (wasm/return (wasm/not= (_val_kind b) 0)))
       (wasm/when (wasm/>u b (wasm/- (wasm/* (wasm/memory-size) 65536) 288)) (wasm/return 0))
       (wasm/when (wasm/zero? (_hdr_live b)) (wasm/return 0))
       (wasm/if (_set_root_p b)
         (_sha32_eqx (wasm/+ b (wasm/global-get EXTCID_SHA_OFF)) key -1229782938247303442N)
         (_sha32_eqx (wasm/+ b (wasm/global-get EXTCID_SHA_OFF)) key 0N)))

     ;; _hdr_live(b) → 1 iff the bytes at b are a live v3 own header — INNER_OFFSET = b (the init_block_extcid
     ;; self-reference), VERSION = EXTCID_VERSION, FLAGS.ACTIVE — the structural header probe (the caller proves b's
     ;; core mapped). A v2 header (VERSION 2 at byte 32) is refused (FORMAT.md §2.3: no in-place migration).
     ;; A block on an ADOPTED page (K5, B0's build; B5's reproducer, 2026-10-24 1:41 PM ET): the page was written in another
     ;; slab and decoded here into a region at another base, so its INNER_OFFSET is the WRITER's own offset — never b, but
     ;; the same offset within its region (the writer's 0x0232a330 and this slab's 0x0342a330 are both 0x1a330 past their
     ;; region base: HEADER_SIZE + k * REGION_SIZE in every slab). Such a header is live when that in-region offset is b's
     ;; and b's region is an adopted page (alloc.vs region_adopted_base: PHV2_OWNER PT_ADOPTED_OWNER, magic PAGE or EVCT) —
     ;; its tier-1 image is then its own SHA, as in the slab that wrote it. A value kind cannot forge it: its word @16 is a
     ;; count, refused below HEADER_SIZE and by _val_kind past it. A local block keeps the self-reference rule unchanged.
     (wasm/defn- _hdr_live [b]
       (wasm/let [i :- :i32 (wasm/i32-load (wasm/+ b (wasm/global-get EXTCID_INNER_OFF)) :memory data)]
         (wasm/when (wasm/not= i b)
           (wasm/when (wasm/<u i (wasm/global-get HEADER_SIZE)) (wasm/return 0))
           (wasm/when (wasm/<u b (wasm/global-get HEADER_SIZE)) (wasm/return 0))
           (wasm/when (wasm/not= (wasm/bit-and (wasm/- i (wasm/global-get HEADER_SIZE)) (wasm/- (wasm/global-get REGION_SIZE) 1))
                                 (wasm/bit-and (wasm/- b (wasm/global-get HEADER_SIZE)) (wasm/- (wasm/global-get REGION_SIZE) 1)))
             (wasm/return 0))
           ;; a value block (_val_kind: a string, a keyword, a flat value) carries no own header: a class-15 string's count
           ;; @16 can pass HEADER_SIZE and land on b's in-region offset
           (wasm/when (_val_kind b) (wasm/return 0))
           (wasm/when (wasm/zero? (region_adopted_base b)) (wasm/return 0)))
         (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ b (wasm/global-get EXTCID_VERSION_OFF)) :memory data)
                               (wasm/global-get EXTCID_VERSION))
           (wasm/return 0))
         (wasm/bit-and (wasm/i32-load (wasm/+ b (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                       (wasm/global-get EXTCID_F_ACTIVE))))

     ;; _st_probe(t, key, x) → the address of the ready entry of table t whose key is the 32 bytes at key XOR x, or 0
     (wasm/defn- _st_probe [t :- :i32 key :- :i32 x :- :i64]
       (wasm/let [i :- :i32 (wasm/bit-and (wasm/bit-xor (wasm/i32-load key :memory data) (wasm/i32-wrap-i64 x))
                                         (wasm/global-get ST_MASK))
               n :- :i32 0
               e :- :i32 0
               st :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u n (wasm/global-get ST_SLOTS)))
             (wasm/set! e (wasm/+ t (wasm/+ (wasm/global-get ST_HDR) (wasm/* i (wasm/global-get ST_ENTRY)))))
             (wasm/set! st (_pt_settled e))
             (wasm/br-if d (wasm/zero? st))
             (wasm/when (wasm/= st 2)
               (wasm/when (_sha32_eqx key (wasm/+ e 16) x) (wasm/return e)))
             (wasm/set! i (wasm/bit-and (wasm/+ i 1) (wasm/global-get ST_MASK)))
             (wasm/set! n (wasm/+ n 1))
             (wasm/br l)))
         0))

     ;; _st_find(key) → the offset of the block adopted under key while it still answers for it (_st_holds), or 0
     (wasm/defn- _st_find [key]
       (wasm/let [t :- :i32 (_st_root 0)
               e :- :i32 0
               b :- :i32 0]
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/set! e (_st_probe t key 0N))
         (wasm/when (wasm/zero? e) (wasm/return 0))
         (wasm/set! b (wasm/atomic-load :i32 (wasm/+ e 4)))
         (wasm/when (wasm/zero? (_st_holds b key (wasm/i32-load (wasm/+ e 8) :memory data) (wasm/i32-load (wasm/+ e 12) :memory data)))
           (wasm/return 0))
         b))

     ;; _st_insert(key, off, kind) → off (registered now, or a dropped / stale entry of this key taken over), the block
     ;; another thread registered first under this key while it still answers for it, or 0 (no table, or a full one).
     ;; The page table's protocol: an entry is claimed by CAS 0→1 (or a stale one 2→1), written, then published 2. off lies
     ;; in a block page (BLOCK PAGES); its generation is recorded with it.
     (wasm/defn- _st_insert [key off kind]
       (wasm/let [t :- :i32 (_st_root 1)
               g :- :i32 (_bp_gen off)
               i :- :i32 0
               n :- :i32 0
               e :- :i32 0
               st :- :i32 0
               b :- :i32 0]
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/when (wasm/zero? g) (wasm/return 0))
         (wasm/set! i (wasm/bit-and (wasm/i32-load key :memory data) (wasm/global-get ST_MASK)))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u n (wasm/global-get ST_SLOTS)))
             (wasm/set! e (wasm/+ t (wasm/+ (wasm/global-get ST_HDR) (wasm/* i (wasm/global-get ST_ENTRY)))))
             (wasm/set! st (_pt_settled e))
             (wasm/when (wasm/= st 2)
               (wasm/when (_sha32_eqx key (wasm/+ e 16) 0N)
                 (wasm/set! b (wasm/atomic-load :i32 (wasm/+ e 4)))
                 (wasm/when (_st_holds b key (wasm/i32-load (wasm/+ e 8) :memory data) (wasm/i32-load (wasm/+ e 12) :memory data))
                   (wasm/return b))
                 (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 e 2 1) 2)
                   (wasm/i32-store (wasm/+ e 8) kind :memory data)
                   (wasm/i32-store (wasm/+ e 12) g :memory data)
                   (wasm/atomic-store :i32 (wasm/+ e 4) off)
                   (wasm/atomic-store :i32 e 2)
                   (wasm/return off))
                 (wasm/br l)))
             (wasm/when (wasm/zero? st)
               (wasm/when (wasm/zero? (wasm/atomic-rmw-cas :i32 e 0 1))
                 (wasm/i32-store (wasm/+ e 8) kind :memory data)
                 (wasm/i32-store (wasm/+ e 12) g :memory data)
                 (wasm/memory-copy (wasm/+ e 16) key 32 :memory data)
                 (wasm/atomic-store :i32 (wasm/+ e 4) off)
                 (wasm/atomic-store :i32 e 2)
                 (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 4) 1))
                 (wasm/when (wasm/= kind (wasm/global-get ST_KIND_VALUE))
                   (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 20) 1)))
                 (wasm/return off))
               (wasm/br l))
             (wasm/set! i (wasm/bit-and (wasm/+ i 1) (wasm/global-get ST_MASK)))
             (wasm/set! n (wasm/+ n 1))
             (wasm/br l)))
         0))

     ;; ── BLOCK PAGES (Phase 3 unit 3.2, eve/doc/network-atoms/reports/phase-3.md items 1-3) ──────────────────────────
     ;; An adopted block (eve_block_adopt) and every scalar box _adopt_slot makes for its slots live in a BLOCK PAGE: a
     ;; region written as an ADOPTED page, so the page tier's machinery governs it unchanged — vs.tier's :memory policy
     ;; evicts it oldest-registered first (rt-kstat-adopted lists it), eve_region_evict turns its magic to EVCT, a held
     ;; value's region is not reused (L04 MF1, alloc.vs THE HOLD COUNTS), and claim_region_reuse hands it out again past its
     ;; epoch gate. Its header is a page's: PAGE_MAGIC · the CID 'BLKP' ‖ region slot ‖ generation ‖ 'BLKP' (+4..19: the
     ;; generation a slab-wide counter, the two markers make it no content CID) · class index (+20) · block size (+24, what
     ;; eve_block_alloc_size reads: one class per page) · page size REGION_SIZE (+28: the allocator's walks see one page,
     ;; owned by PT_ADOPTED_OWNER, and skip it) · data offset BP_DATA (+40) · owner (+44) · the cursor (+60, PHV2_NEXT_FIT,
     ;; advanced by CAS). One current page per class 0..14, its base in the SHA table header (+64 + 4 × class: 0 none, 1
     ;; being made, else the base); a full page is replaced. A block page is never freed block by block (rt_emit refuses an
     ;; adopted region, region_foreign_p): it leaves memory whole, and every byte of it can be had again — a block by its
     ;; key (the by-SHA fault), a box from the slot that names it (_bp_box_refault).
     (wasm/global BP_MAGIC 1347112002)          ;; 'BLKP' little-endian
     (wasm/global BP_DATA 256)
     (wasm/global ST_CUR_BASE 64)               ;; the SHA table header's current-page cells, one per class 0..14
     (wasm/global ST_GEN_OFF 8)                 ;; the SHA table header's generation counter
     (wasm/global ST_PAGES_OFF 12)              ;; the SHA table header's count of block pages made

     ;; _bp_page_p(base) → 1 iff the region at base carries a block page's CID markers (resident or evicted)
     (wasm/defn- _bp_page_p [base]
       (wasm/and (wasm/= (wasm/i32-load (wasm/+ base 4) :memory data) (wasm/global-get BP_MAGIC))
                 (wasm/= (wasm/i32-load (wasm/+ base 16) :memory data) (wasm/global-get BP_MAGIC))))

     ;; _bp_register(base) → base, registered in the page table under its block-page CID: the entry of an earlier
     ;; generation in the same region (the same CID low word, 'BLKP' ‖ region slot) is taken over, so the table holds at
     ;; most one entry per region slot for block pages and never fills with dead ones; 0 when there is no table or it is
     ;; full. Every registration takes a fresh sequence (the policy's age). eve_page_register's protocol (CAS 0→1 or 2→1,
     ;; written, published 2).
     (wasm/defn- _bp_register [base]
       (wasm/let [t :- :i32 (_pt_root 1)
               lo :- :i64 (wasm/i64-load (wasm/+ base (wasm/global-get PHV2_PAGE_CID)) :memory data)
               hi :- :i64 (wasm/i64-load (wasm/+ base (wasm/+ (wasm/global-get PHV2_PAGE_CID) 8)) :memory data)
               i :- :i32 0
               n :- :i32 0
               e :- :i32 0
               st :- :i32 0]
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/set! i (wasm/bit-and (wasm/i32-wrap-i64 (wasm/shr-u lo 32N)) (wasm/global-get PT_MASK)))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u n (wasm/global-get PT_SLOTS)))
             (wasm/set! e (wasm/+ t (wasm/+ (wasm/global-get PT_HDR) (wasm/* i 32))))
             (wasm/set! st (_pt_settled e))
             (wasm/when (wasm/= st 2)
               (wasm/when (wasm/= lo (wasm/i64-load (wasm/+ e 16) :memory data))
                 (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 e 2 1) 2)
                   (wasm/i32-store (wasm/+ e 4) base :memory data)
                   (wasm/i32-store (wasm/+ e 8) (wasm/+ (wasm/atomic-rmw-add :i32 (wasm/+ t 32) 1) 1) :memory data)
                   (wasm/i64-store (wasm/+ e 24) hi :memory data)
                   (wasm/atomic-store :i32 e 2)
                   (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 28) 1))
                   (wasm/return base))
                 (wasm/br l)))
             (wasm/when (wasm/zero? st)
               (wasm/when (wasm/zero? (wasm/atomic-rmw-cas :i32 e 0 1))
                 (wasm/i32-store (wasm/+ e 4) base :memory data)
                 (wasm/i32-store (wasm/+ e 8) (wasm/+ (wasm/atomic-rmw-add :i32 (wasm/+ t 32) 1) 1) :memory data)
                 (wasm/i32-store (wasm/+ e 12) 0 :memory data)
                 (wasm/i64-store (wasm/+ e 16) lo :memory data)
                 (wasm/i64-store (wasm/+ e 24) hi :memory data)
                 (wasm/atomic-store :i32 e 2)
                 (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 4) 1))
                 (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 28) 1))
                 (wasm/return base))
               (wasm/br l))
             (wasm/set! i (wasm/bit-and (wasm/+ i 1) (wasm/global-get PT_MASK)))
             (wasm/set! n (wasm/+ n 1))
             (wasm/br l)))
         0))

     ;; _bp_make(cls) → a fresh block page of class cls, registered, or -1 (no table, no region, a full page table). The
     ;; region comes as eve_page_adopt_b64's does: the free list past its epoch gate, else the bump. Every live header
     ;; word is written (rule 12: a reused region is not assumed zero), PAGE_MAGIC last — the page is a page from then on.
     (wasm/defn- _bp_make [cls]
       (wasm/let [t :- :i32 (_st_root 1)
               r :- :i32 0
               g :- :i32 0]
         (wasm/when (wasm/zero? t) (wasm/return -1))
         (wasm/set! r (wasm/if (region_free_len) (claim_region_reuse (_pt_min_safe)) (claim_region)))
         (wasm/when (wasm/< r 0) (wasm/return -1))
         (wasm/set! g (wasm/+ (wasm/atomic-rmw-add :i32 (wasm/+ t (wasm/global-get ST_GEN_OFF)) 1) 1))
         (wasm/i32-store (wasm/+ r 4) (wasm/global-get BP_MAGIC) :memory data)
         (wasm/i32-store (wasm/+ r 8) (wasm/div-u (wasm/- r (wasm/global-get HEADER_SIZE)) (wasm/global-get REGION_SIZE)) :memory data)
         (wasm/i32-store (wasm/+ r 12) g :memory data)
         (wasm/i32-store (wasm/+ r 16) (wasm/global-get BP_MAGIC) :memory data)
         (wasm/i32-store (wasm/+ r (wasm/global-get PHV2_CLASS_IDX)) cls :memory data)
         (wasm/i32-store (wasm/+ r (wasm/global-get PHV2_BLOCK_SIZE)) (class_to_block_size cls) :memory data)
         (wasm/i32-store (wasm/+ r (wasm/global-get PHV2_PAGE_SIZE)) (wasm/global-get REGION_SIZE) :memory data)
         (wasm/i32-store (wasm/+ r (wasm/global-get PHV2_TOTAL_BLOCKS)) 0 :memory data)
         (wasm/i32-store (wasm/+ r (wasm/global-get PHV2_BM_OFF)) 0 :memory data)
         (wasm/i32-store (wasm/+ r (wasm/global-get PHV2_DATA_OFF)) (wasm/global-get BP_DATA) :memory data)
         (wasm/atomic-store :i32 (wasm/+ r (wasm/global-get PHV2_OWNER)) (wasm/global-get PT_ADOPTED_OWNER))
         (wasm/i32-store (wasm/+ r (wasm/global-get PHV2_VERSION)) 0 :memory data)
         (wasm/i32-store (wasm/+ r (wasm/global-get PHV2_LABEL)) 0 :memory data)
         (wasm/i32-store (wasm/+ r (wasm/global-get PHV2_RQ_OFF)) 0 :memory data)
         (wasm/atomic-store :i32 (wasm/+ r (wasm/global-get PHV2_NEXT_FIT)) (wasm/global-get BP_DATA))
         (wasm/atomic-store :i32 r (wasm/global-get PAGE_MAGIC))
         (wasm/when (wasm/not= (_bp_register r) r)
           (_pt_release_refused r)
           (wasm/return -1))
         (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t (wasm/global-get ST_PAGES_OFF)) 1))
         r))

     ;; _bp_alloc(cls) → the offset of a fresh block of class cls (0..14) in that class's current block page — a new page
     ;; when it is full or there is none — or -1. The page's cursor moves by CAS; the cell goes 0 → 1 → base (a new page)
     ;; and base → 1 → base' (a full one replaced), a thread that finds 1 spinning (PT_SPIN_LIMIT) as _st_root's.
     (wasm/defn- _bp_alloc [cls]
       (wasm/let [t :- :i32 (_st_root 1)
               sz :- :i32 (class_to_block_size cls)
               cell :- :i32 0
               p :- :i32 0
               cur :- :i32 0
               w :- :i32 0]
         (wasm/when (wasm/zero? t) (wasm/return -1))
         (wasm/when (wasm/<= sz 0) (wasm/return -1))
         (wasm/set! cell (wasm/+ t (wasm/+ (wasm/global-get ST_CUR_BASE) (wasm/* cls 4))))
         (wasm/block done
           (wasm/loop spin
             (wasm/set! p (wasm/atomic-load :i32 cell))
             (wasm/when (wasm/>u p 1)
               (wasm/set! cur (wasm/atomic-load :i32 (wasm/+ p (wasm/global-get PHV2_NEXT_FIT))))
               (wasm/when (wasm/<=u (wasm/+ cur sz) (wasm/global-get REGION_SIZE))
                 (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 (wasm/+ p (wasm/global-get PHV2_NEXT_FIT)) cur (wasm/+ cur sz)) cur)
                   (wasm/return (wasm/+ p cur)))
                 (wasm/br spin))
               ;; full: this thread replaces it (another that lost the CAS re-reads the cell)
               (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 cell p 1) p)
                 (wasm/set! p (_bp_make cls))
                 (wasm/atomic-store :i32 cell (wasm/if (wasm/> p 0) p 0))
                 (wasm/when (wasm/<= p 0) (wasm/return -1)))
               (wasm/br spin))
             (wasm/when (wasm/zero? p)
               (wasm/when (wasm/zero? (wasm/atomic-rmw-cas :i32 cell 0 1))
                 (wasm/set! p (_bp_make cls))
                 (wasm/atomic-store :i32 cell (wasm/if (wasm/> p 0) p 0))
                 (wasm/when (wasm/<= p 0) (wasm/return -1)))
               (wasm/br spin))
             (wasm/set! w (wasm/+ w 1))
             (wasm/when (wasm/>u w (wasm/global-get PT_SPIN_LIMIT)) (wasm/return -1))
             (wasm/br spin)))
         -1))

     ;; _bp_current_p(base) → 1 iff base is the current block page of its class: eve_region_evict refuses it (a page still
     ;; being filled is never evicted under its writers; it ages out once it is full and replaced)
     (wasm/defn- _bp_current_p [base]
       (wasm/let [t :- :i32 (_st_root 0)
               cls :- :i32 (wasm/i32-load (wasm/+ base (wasm/global-get PHV2_CLASS_IDX)) :memory data)]
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/when (wasm/>u cls 14) (wasm/return 0))
         (wasm/= (wasm/atomic-load :i32 (wasm/+ t (wasm/+ (wasm/global-get ST_CUR_BASE) (wasm/* cls 4)))) base)))

     ;; _bp_gen(off) → the generation of the resident block page off lies in, or 0 (not a resident block page). Its callers
     ;; hand it a block _bp_alloc placed (_st_insert) or an SHA-table entry's offset (_st_holds), which may be STALE: its
     ;; page evicted, the region reused by an adoption that refused it (_pt_refuse: recorded foreign). No caller can name a
     ;; region of a reserve! window (those come from the bump, never from the free list a block page goes back to); the
     ;; record is asked first all the same, so a region it names is answered 0 unread (alloc.vs region_in_foreign_run).
     (wasm/defn- _bp_gen [off]
       (wasm/let [r :- :i32 (_eve_region_base off)]
         (wasm/when (region_in_foreign_run off) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/atomic-load :i32 r) (wasm/global-get PAGE_MAGIC)) (wasm/return 0))
         (wasm/when (wasm/zero? (_bp_page_p r)) (wasm/return 0))
         (wasm/i32-load (wasm/+ r 12) :memory data)))

     ;; _bp_slot_p(slot) → 1 iff the slot's CID names a block page (its two 'BLKP' markers): every such slot was minted
     ;; for a child in a block page — by _adopt_slot for a box, or by a local writer (_eve_page_cid_to) for any adopted
     ;; child — and its SHA field (EXTCID_SHA_OFF) is that child's image (_slot_image tiers 1-3b): the key the child was adopted
     ;; under, or a scalar's inline bytes. So a block-page slot is resolved by its band when its page is gone.
     (wasm/defn- _bp_slot_p [slot]
       (wasm/and (wasm/= (wasm/i32-load slot :memory data) (wasm/global-get BP_MAGIC))
                 (wasm/= (wasm/i32-load (wasm/+ slot 12) :memory data) (wasm/global-get BP_MAGIC))))

     ;; _bp_scalar_band_p(slot) → 1 iff the slot's SHA field is a tier-2 scalar image: its span dispatch answers (_tier2_span)
     ;; and the pad past the payload is zero — the bytes _adopt_slot copies into a box
     (wasm/defn- _bp_scalar_band_p [slot]
       (wasm/let [b :- :i32 (wasm/+ slot (wasm/global-get EXTCID_SHA_OFF))
               span :- :i32 0
               i :- :i32 0]
         (wasm/set! span (_tier2_span (wasm/i64-load b :memory data) (wasm/i64-load (wasm/+ b 8) :memory data)))
         (wasm/when (wasm/< span 0) (wasm/return 0))
         (wasm/set! i (wasm/+ 16 span))
         (wasm/block pad
           (wasm/loop pl
             (wasm/br-if pad (wasm/>=u i (wasm/global-get EXTCID_SHA_SIZE)))
             (wasm/when (wasm/i32-load8-u (wasm/+ b i) :memory data) (wasm/return 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br pl)))
         1))

     ;; _bp_slot_resolve(slot) → for a block-page slot whose page is gone: the block adopted under its band (the SHA
     ;; table: a child adopted again, by this read's fault or another's), or -1 — a scalar's band names no block
     ;; (eve_slot_child rebuilds its box), any other band not adopted yet is the by-SHA fault (_page_fault)
     (wasm/defn- _bp_slot_resolve [slot]
       (wasm/let [b :- :i32 0]
         (wasm/when (_bp_scalar_band_p slot) (wasm/return -1))
         (wasm/set! b (_st_find (wasm/+ slot (wasm/global-get EXTCID_SHA_OFF))))
         (wasm/if (wasm/zero? b) -1 b)))

     ;; _bp_box_refault(slot) → a box rebuilt from a block-page slot's own scalar band, or -1 (not one, or no block page
     ;; to put it in). The slot is not patched (eve_slot_resolve's reason: no atomic store reaches a slot at any offset),
     ;; so each read of it after its page is gone takes a box from the current class-3 page — reclaimed with that page.
     (wasm/defn- _bp_box_refault [slot]
       (wasm/let [x :- :i32 0]
         (wasm/when (wasm/zero? (_bp_slot_p slot)) (wasm/return -1))
         (wasm/when (wasm/zero? (_bp_scalar_band_p slot)) (wasm/return -1))
         (wasm/set! x (_bp_alloc 3))
         (wasm/when (wasm/< x 0) (wasm/return -1))
         (wasm/memory-copy x (wasm/+ slot (wasm/global-get EXTCID_SHA_OFF)) (wasm/global-get EXTCID_SHA_SIZE) :memory data)
         x))

     ;; eve_block_stats(out) — four i32 at out, every one written: the SHA table's entries · its value entries · block
     ;; pages made · the generation counter (program_runtime.vs rt-kstat-blocks)
     (wasm/defn eve_block_stats {:return :none} [out]
       (wasm/let [t :- :i32 (_st_root 0)]
         (wasm/i32-store out (wasm/if t (wasm/atomic-load :i32 (wasm/+ t 4)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 4) (wasm/if t (wasm/atomic-load :i32 (wasm/+ t 20)) 0) :memory data)
         (wasm/i32-store (wasm/+ out 8) (wasm/if t (wasm/atomic-load :i32 (wasm/+ t (wasm/global-get ST_PAGES_OFF))) 0) :memory data)
         (wasm/i32-store (wasm/+ out 12) (wasm/if t (wasm/atomic-load :i32 (wasm/+ t (wasm/global-get ST_GEN_OFF))) 0) :memory data)))

     ;; _blk_payload(b) → the sealed payload size of collection block b (seal_block's payload_size: the bytes after its
     ;; tag), or -1 for a block this cannot size. By its tag, and for a T_VEC / T_LIST by its type CID — every size its
     ;; owner's global: a map root ROOT_PAYLOAD_SIZE, a list root LIST_ROOT_PAYLOAD; a list node its header past the
     ;; payload start (LNODE_HEADER_SIZE − EVE_BLOCK_PAYLOAD_OFF) + its value's length (LNODE_VLEN_OFF); a vec root
     ;; VEC_ROOT_PAYLOAD; a vec node its header (VEC_NODE_CHILDREN_OFF − EVE_BLOCK_PAYLOAD_OFF) + EXTCID_CORE × its
     ;; occupied slots (a node's digest covers its occupied slots only, vec_leaf_hash); a bitmap node by its header
     ;; (node_payload_size, kv_total the u16 @NODE_KVTOTAL_OFF); a collision node by its entries (each [klen 4][k][vlen
     ;; 4][v] from HAMTK_COLL_ENTRIES_OFF), read within its allocation.
     (wasm/defn- _blk_payload [b]
       (wasm/let [tag :- :i32 (wasm/i32-load8-u (wasm/+ b (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF)) :memory data)
               asize :- :i32 0
               n :- :i32 0
               k :- :i32 0
               p :- :i32 (wasm/global-get HAMTK_COLL_ENTRIES_OFF)
               klen :- :i32 0
               vlen :- :i32 0]
         (wasm/when (wasm/= tag (wasm/global-get T_MAP)) (wasm/return (wasm/global-get ROOT_PAYLOAD_SIZE)))
         (wasm/when (wasm/= tag (wasm/global-get T_LIST))
           (wasm/when (wasm/= (wasm/i64-load b :memory data) (wasm/global-get LIST_ROOT_CID_LO))
             (wasm/return (wasm/global-get LIST_ROOT_PAYLOAD)))
           (wasm/return (wasm/+ (wasm/- (wasm/global-get LNODE_HEADER_SIZE) (wasm/global-get EVE_BLOCK_PAYLOAD_OFF))
                                (wasm/i32-load (wasm/+ b (wasm/global-get LNODE_VLEN_OFF)) :memory data))))
         (wasm/when (wasm/= tag (wasm/global-get T_VEC))
           (wasm/when (wasm/= (wasm/i64-load b :memory data) (wasm/global-get VEC_ROOT_CID_LO))
             (wasm/return (wasm/global-get VEC_ROOT_PAYLOAD)))
           (wasm/return (wasm/+ (wasm/- (wasm/global-get VEC_NODE_CHILDREN_OFF) (wasm/global-get EVE_BLOCK_PAYLOAD_OFF))
                                (wasm/* (wasm/global-get EXTCID_CORE) (vec_node_occupied b)))))
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_BITMAP))
           (wasm/return (node_payload_size (popcount32 (wasm/i32-load (wasm/+ b (wasm/global-get NODE_NODE_BM_OFF)) :memory data))
                                           (popcount32 (wasm/i32-load (wasm/+ b (wasm/global-get NODE_DATA_BM_OFF)) :memory data))
                                           (wasm/bit-and (wasm/i32-load (wasm/+ b (wasm/global-get NODE_KVTOTAL_OFF)) :memory data)
                                                         65535))))
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
           (wasm/set! asize (eve_block_alloc_size b))
           (wasm/set! n (wasm/i32-load8-u (wasm/+ b (wasm/global-get HAMTK_COLL_COUNT_OFF)) :memory data))
           (wasm/block d
             (wasm/loop l
               (wasm/br-if d (wasm/>=u k n))
               (wasm/when (wasm/>u (wasm/+ p 8) asize) (wasm/return -1))
               (wasm/set! klen (wasm/i32-load (wasm/+ b p) :memory data))
               (wasm/when (wasm/>u klen (wasm/- asize (wasm/+ p 8))) (wasm/return -1))
               (wasm/set! vlen (wasm/i32-load (wasm/+ b (wasm/+ p (wasm/+ 4 klen))) :memory data))
               (wasm/when (wasm/>u vlen (wasm/- asize (wasm/+ p (wasm/+ 8 klen)))) (wasm/return -1))
               (wasm/set! p (wasm/+ p (wasm/+ 8 (wasm/+ klen vlen))))
               (wasm/set! k (wasm/+ k 1))
               (wasm/br l)))
           (wasm/return (wasm/- p (wasm/global-get EVE_BLOCK_PAYLOAD_OFF))))
         -1))

     ;; eve_block_image(b, dst, cap) → the length of collection block b's WIRE IMAGE, written at dst when dst is not 0 (a
     ;; size query when it is) — THE SEAL IMAGE seal_block hashed (_ser_walk: [tag][payload], each inner slot as its
     ;; 32-byte image, a DEFERRED slot's content image computed as the seal folds it, a vec node cut at its last
     ;; occupied slot); sha256 of it is b's SHA (the attested band, outside the image, is not on the wire: an ATTESTED
     ;; record's digest is checked with its header, attest.vs eve_seal_verify) — or a negative: -1 a block this cannot image
     ;; (not ExtCID-headed, or a kind without a size: a sorted map, the T_SET layout), -2 a block allocation failed, -3
     ;; cap is short. Two passes of the walk, the first counting the image (ps 4), the second writing it (ps 2), over a
     ;; call-local SER_W_SHA work block: b is only read, so a published block is never written, whoever reads it meanwhile.
     (wasm/defn eve_block_image [b dst cap]
       (wasm/let [pay :- :i32 0
               len :- :i32 0
               w :- :i32 0]
         (wasm/when (wasm/<u b (wasm/global-get HEADER_SIZE)) (wasm/return -1))
         (wasm/when (wasm/>u b (wasm/- (wasm/* (wasm/memory-size) 65536) 288)) (wasm/return -1))
         (wasm/when (wasm/zero? (eve_ser_is_extcid_headed b)) (wasm/return -1))
         (wasm/set! pay (_blk_payload b))
         (wasm/when (wasm/< pay 0) (wasm/return -1))
         ;; THE PENDING SEAL (coll_seal_pending): the image cut here is the block's seal image, and its reader checks it
         ;; against the SHA @EXTCID_SHA_OFF (vs.base.net.walk walk-block!) — a pending block is sealed first, as _cc_seal
         ;; seals one before it checks. MEASURED before (2026-12-08, pair 0d6e0e4e0ee, net_walk_test.vs): the walk of
         ;; (read-string "[1 2 3]"), a linear build, threw "the image of block … hashes to b894f1a5…, its SHA is 0000…"
         ;; THE SEAL MISS (seal_block): a seal or an image over a deferred slot whose child is not resident would carry 32
         ;; zero bytes for it — the miss is served (its child faulted in), then the block sealed and its image cut again,
         ;; both by walks that met none: the image is the header's, and no zero band in it stands for a child
         (wasm/block done
           (wasm/loop again
             (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
             (coll_seal_pending b)
             (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_EVE_SER_MISS))
               (wasm/set! w (rt_alloc_manual (size_to_class (wasm/global-get SER_W_SHA))))
               (wasm/when (wasm/< w 0) (wasm/return -2))
               (wasm/i32-store (wasm/+ w (wasm/global-get SER_W_OUT)) 0 :memory data)
               (_ser_walk w 4 b pay)
               (wasm/set! len (wasm/i32-load (wasm/+ w (wasm/global-get SER_W_OUT)) :memory data))
               (wasm/when dst
                 (wasm/if (wasm/>u len cap)
                   (wasm/set! len -3)
                   (wasm/do (wasm/i32-store (wasm/+ w (wasm/global-get SER_W_OUT)) dst :memory data)
                            (_ser_walk w 2 b pay))))
               (wasm/drop (free_block_off w)))
             (wasm/br-if done (wasm/zero? (_ser_miss_serve)))
             (wasm/br again)))
         len))

     ;; _tier2_span(lo, hi) → the payload bytes of a scalar a slot images inline (_slot_image tier 2: [type CID 16]
     ;; [payload][zeros]) by its 16-byte CID — 0 nil / false / true, 4 an INT32, 8 a FLOAT64 / LONG box and a program
     ;; DOUBLE (a FLOAT64 box marked UPA2dbl @8: its double @16), 16 a program LONG (marked UPA2lng: the double @16, the
     ;; exact i64 @24) — or -1 for every other CID
     (wasm/defn- _tier2_span [lo :- :i64 hi :- :i64]
       (wasm/when (wasm/= lo (wasm/global-get NIL_VALUE_CID_LO))
         (wasm/when (wasm/= hi (wasm/global-get NIL_VALUE_CID_HI)) (wasm/return 0)))
       (wasm/when (wasm/= lo (wasm/global-get BOOL_FALSE_CID_LO))
         (wasm/when (wasm/= hi (wasm/global-get BOOL_FALSE_CID_HI)) (wasm/return 0)))
       (wasm/when (wasm/= lo (wasm/global-get BOOL_TRUE_CID_LO))
         (wasm/when (wasm/= hi (wasm/global-get BOOL_TRUE_CID_HI)) (wasm/return 0)))
       (wasm/when (wasm/= lo (wasm/global-get INT32_TYPE_CID_LO))
         (wasm/when (wasm/= hi (wasm/global-get INT32_TYPE_CID_HI)) (wasm/return 4)))
       (wasm/when (wasm/= lo (wasm/global-get EVE_FLOAT64_CID_LO))
         (wasm/when (wasm/= hi (wasm/global-get EVE_FLOAT64_CID_HI)) (wasm/return 8))
         (wasm/when (wasm/= hi (wasm/global-get EVE_UPA2_DBL_HI)) (wasm/return 8))
         (wasm/when (wasm/= hi (wasm/global-get EVE_UPA2_LNG_HI)) (wasm/return 16)))
       (wasm/when (wasm/= lo (wasm/global-get EVE_LONG_CID_LO))
         (wasm/when (wasm/= hi (wasm/global-get EVE_LONG_CID_HI)) (wasm/return 8)))
       -1)

     ;; _adopt_slot(s) → 1, or 0 when a box could not be allocated: one inner slot of an adopted block, as the image
     ;; expansion lays it down (_ax_slot: the head 0..31 zero, the SHA field the image's), made a slot the kernel reads.
     ;; Its SHA field a SCALAR's inline image (tier 2, its pad zero) → the value is rebuilt from it — a fresh 32-B box
     ;; [CID][payload][zeros] — and the slot points at it as slot_store's does (INNER_OFFSET, the box's region page-CID,
     ;; VERSION, ACTIVE); any other image is a content address (a collection's SHA, a set root's SHA XOR 0xEE…, a value's
     ;; canonical SHA) → a REFERENCE BY CONTENT (page-CID 0, INNER_OFFSET 0, VERSION, ACTIVE), which eve_slot_resolve
     ;; answers through the SHA table or as the by-SHA fault. An empty slot (its SHA zero too) is left as it is, as is a
     ;; slot whose head is not zero (none the expansion makes).
     (wasm/defn- _adopt_slot [s]
       (wasm/let [sha :- :i32 (wasm/+ s (wasm/global-get EXTCID_SHA_OFF))
               span :- :i32 0
               i :- :i32 0
               x :- :i32 0]
         (wasm/when (wasm/not= (wasm/i64-load s :memory data) 0N) (wasm/return 1))
         (wasm/when (wasm/not= (wasm/i64-load (wasm/+ s 8) :memory data) 0N) (wasm/return 1))
         (wasm/when (wasm/not= (wasm/i64-load (wasm/+ s 16) :memory data) 0N) (wasm/return 1))
         (wasm/when (wasm/not= (wasm/i64-load (wasm/+ s 24) :memory data) 0N) (wasm/return 1))
         (wasm/when (_sha32_zero s) (wasm/return 1))
         (wasm/set! span (_tier2_span (wasm/i64-load sha :memory data) (wasm/i64-load (wasm/+ sha 8) :memory data)))
         (wasm/when (wasm/>= span 0)
           (wasm/set! i (wasm/+ 16 span))
           (wasm/block pad
             (wasm/loop pl
               (wasm/br-if pad (wasm/>=u i (wasm/global-get EXTCID_SHA_SIZE)))
               (wasm/when (wasm/i32-load8-u (wasm/+ sha i) :memory data) (wasm/set! span -1) (wasm/br pad))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br pl))))
         (wasm/when (wasm/>= span 0)
           (wasm/set! x (_bp_alloc 3))   ;; 32 B, in the block pages beside the block (BLOCK PAGES)
           (wasm/when (wasm/< x 0) (wasm/return 0))
           (wasm/memory-copy x sha (wasm/global-get EXTCID_SHA_SIZE) :memory data)
           (wasm/i32-store (wasm/+ s (wasm/global-get EXTCID_INNER_OFF)) x :memory data)
           (_eve_page_cid_to s x))
         (wasm/i32-store8 (wasm/+ s (wasm/global-get EXTCID_VERSION_OFF)) (wasm/global-get EXTCID_VERSION) :memory data)
         (wasm/i32-store (wasm/+ s (wasm/global-get EXTCID_FLAGS_OFF)) (wasm/global-get EXTCID_F_ACTIVE) :memory data)
         1))

     ;; _adopt_kv(kv, n, end) → 1, 0 when a box could not be allocated, -6 when the entries overrun end or fall short of
     ;; it: the n kv entries from kv ([klen 4][k][vlen 4][v], hamt.vs node_get's layout), each EXTCID_CORE-byte value
     ;; through _adopt_slot (the expansion lays down every other as it came)
     (wasm/defn- _adopt_kv [kv n end]
       (wasm/let [k :- :i32 0
               klen :- :i32 0
               vlen :- :i32 0
               v :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u k n))
             (wasm/when (wasm/>u (wasm/+ kv 8) end) (wasm/return -6))
             (wasm/set! klen (wasm/i32-load kv :memory data))
             (wasm/when (wasm/>u klen (wasm/- end (wasm/+ kv 8))) (wasm/return -6))
             (wasm/set! vlen (wasm/i32-load (wasm/+ kv (wasm/+ 4 klen)) :memory data))
             (wasm/set! v (wasm/+ kv (wasm/+ 8 klen)))
             (wasm/when (wasm/>u vlen (wasm/- end v)) (wasm/return -6))
             (wasm/when (wasm/= vlen (wasm/global-get EXTCID_CORE))
               (wasm/when (wasm/zero? (_adopt_slot v)) (wasm/return 0)))
             (wasm/set! kv (wasm/+ v vlen))
             (wasm/set! k (wasm/+ k 1))
             (wasm/br l)))
         (wasm/when (wasm/not= kv end) (wasm/return -6))
         1))

     ;; _adopt_slots(b, len) → 1, 0 when a box could not be allocated, -6 when the block's own layout does not fit it:
     ;; every inner slot of the adopted block b (its len bytes from the type tag, the image expanded) through
     ;; _adopt_slot, at the positions the seal's walk dispatches — a map root's ROOT_CHILD_OFF · a list root's
     ;; LIST_HEAD_OFF, a list node's LNODE_NEXT_OFF and its reference at LNODE_HEADER_SIZE · a vec root's VEC_TAIL_OFF and
     ;; VEC_TRIE_OFF · a vec node's slots from VEC_NODE_CHILDREN_OFF · a bitmap node's children from NODE_CHILDREN_OFF and
     ;; its kv values · a collision node's kv values
     (wasm/defn- _adopt_slots [b len]
       (wasm/let [tag :- :i32 (wasm/i32-load8-u (wasm/+ b (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF)) :memory data)
               end :- :i32 (wasm/+ b (wasm/+ (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF) len))
               i :- :i32 0
               n :- :i32 0
               cc :- :i32 0
               dc :- :i32 0]
         (wasm/when (wasm/= tag (wasm/global-get T_MAP))
           (wasm/return (_adopt_slot (wasm/+ b (wasm/global-get ROOT_CHILD_OFF)))))
         (wasm/when (wasm/= tag (wasm/global-get T_LIST))
           (wasm/when (wasm/= (wasm/i64-load b :memory data) (wasm/global-get LIST_ROOT_CID_LO))
             (wasm/return (_adopt_slot (wasm/+ b (wasm/global-get LIST_HEAD_OFF)))))
           (wasm/when (wasm/zero? (_adopt_slot (wasm/+ b (wasm/global-get LNODE_NEXT_OFF)))) (wasm/return 0))
           ;; a list node holds its value by reference (_adopt_expand rebuilds no other form)
           (wasm/return (_adopt_slot (wasm/+ b (wasm/global-get LNODE_HEADER_SIZE)))))
         (wasm/when (wasm/= tag (wasm/global-get T_VEC))
           (wasm/when (wasm/= len (wasm/+ 1 (wasm/global-get VEC_ROOT_PAYLOAD)))
             (wasm/when (wasm/zero? (_adopt_slot (wasm/+ b (wasm/global-get VEC_TAIL_OFF)))) (wasm/return 0))
             (wasm/return (_adopt_slot (wasm/+ b (wasm/global-get VEC_TRIE_OFF)))))
           (wasm/set! n (wasm/div-u (wasm/- len (wasm/- (wasm/global-get VEC_NODE_CHILDREN_OFF) (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF)))
                                    (wasm/global-get EXTCID_CORE)))
           (wasm/block vd
             (wasm/loop vl
               (wasm/br-if vd (wasm/>=u i n))
               (wasm/when (wasm/zero? (_adopt_slot (wasm/+ b (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                                                     (wasm/* i (wasm/global-get EXTCID_CORE))))))
                 (wasm/return 0))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br vl)))
           (wasm/return 1))
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_BITMAP))
           (wasm/set! cc (popcount32 (wasm/i32-load (wasm/+ b (wasm/global-get NODE_NODE_BM_OFF)) :memory data)))
           (wasm/set! dc (popcount32 (wasm/i32-load (wasm/+ b (wasm/global-get NODE_DATA_BM_OFF)) :memory data)))
           (wasm/block hd
             (wasm/loop hl
               (wasm/br-if hd (wasm/>=u i cc))
               (wasm/when (wasm/zero? (_adopt_slot (wasm/+ b (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
                                                                     (wasm/* i (wasm/global-get EXTCID_CORE))))))
                 (wasm/return 0))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br hl)))
           (wasm/return (_adopt_kv (wasm/+ b (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
                                                    (wasm/+ (wasm/* cc (wasm/global-get EXTCID_CORE)) (wasm/* dc 16))))
                                   dc end)))
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
           (wasm/return (_adopt_kv (wasm/+ b (wasm/global-get HAMTK_COLL_ENTRIES_OFF))
                                   (wasm/i32-load8-u (wasm/+ b (wasm/global-get HAMTK_COLL_COUNT_OFF)) :memory data) end)))
         -6))

     ;; ── THE IMAGE EXPANSION: a wire image back to the block layout ──
     ;; The image carries each slot as its 32-byte image (THE SEAL IMAGE); the block carries the EXTCID_CORE-byte slot.
     ;; The expansion walks an image with _ser_walk's tag dispatch and lays the block down from it: content runs copied,
     ;; each slot's 32 image bytes at its SHA field with its head zero (_adopt_slot then rehydrates the head). Every
     ;; position below is the block's (its owner's global) less EVE_BLOCK_TYPE_TAG_OFF, the cursor's origin. The image
     ;; does not carry a slot's FLAGS, so the expansion takes every slot for a reference: an EXTCID_CORE-byte kv value at
     ;; an index the walk images as a slot is a reference's 32-byte image (hm_assoc_off stores every value it writes as
     ;; one), and a vec node is dense (vec.vs: every slot below its occupied count is written), so a 32-B run of zeros in
     ;; one — an empty slot — is no image this adopts (-6). A list node holds its value by reference (vlen EXTCID_CORE);
     ;; an image of any other value region is refused (-6). Anything the walk would image
     ;; otherwise rebuilds a block whose own image is not the one adopted, which _adopt_coll's re-seal refuses (-2).
     ;; The expansion of one slot adds EXTCID_CORE − EXTCID_SHA_SIZE bytes (_ax_grow).

     ;; _ax_grow() → the bytes one slot's expansion adds (its head)
     (wasm/defn- _ax_grow []
       (wasm/- (wasm/global-get EXTCID_CORE) (wasm/global-get EXTCID_SHA_SIZE)))

     ;; _ax_pos(x) → block position x (an owner's global) as a cursor position (from the type tag)
     (wasm/defn- _ax_pos [x]
       (wasm/- x (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF)))

     ;; _ax_at(b, p) → where block byte p (from the type tag) lies, 0 when b is 0 (the measuring pass writes nothing)
     (wasm/defn- _ax_at [b p]
       (wasm/if b (wasm/+ b (wasm/+ (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF) p)) 0))

     ;; _ax_raw(src, s, dst, n) — n content bytes of the image at src+s, copied to dst when dst ≠ 0
     (wasm/defn- _ax_raw {:return :none} [src s dst n]
       (wasm/when dst
         (wasm/when n (wasm/memory-copy dst (wasm/+ src s) n :memory data))))

     ;; _ax_slot(src, s, dst) — the reference slot whose 32 image bytes lie at src+s, laid down as the EXTCID_CORE-byte
     ;; slot at dst when dst ≠ 0: the head zero, the SHA field the image's — every byte written (rule 12)
     (wasm/defn- _ax_slot {:return :none} [src s dst]
       (wasm/when dst
         (wasm/memory-fill dst 0 (wasm/global-get EXTCID_SHA_OFF) :memory data)
         (wasm/memory-copy (wasm/+ dst (wasm/global-get EXTCID_SHA_OFF)) (wasm/+ src s) (wasm/global-get EXTCID_SHA_SIZE)
                           :memory data)))

     ;; _ax_zero32(a) → 1 iff the 32 image bytes at a are zero
     (wasm/defn- _ax_zero32 [a]
       (wasm/= (wasm/bit-or (wasm/bit-or (wasm/i64-load a :memory data) (wasm/i64-load (wasm/+ a 8) :memory data))
                            (wasm/bit-or (wasm/i64-load (wasm/+ a 16) :memory data) (wasm/i64-load (wasm/+ a 24) :memory data)))
               0N))

     ;; _slot_zero(s) → 1 iff the EXTCID_CORE bytes of the slot at s are all zero: an empty slot (vec_create /
     ;; write_vec_root write one so) — the canonical-form verifiers' test (vec.vs, hamt.vs)
     (wasm/defn- _slot_zero [s]
       (wasm/let [i :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i (wasm/global-get EXTCID_CORE)))
             (wasm/when (wasm/not= (wasm/i64-load (wasm/+ s i) :memory data) 0N) (wasm/return 0))
             (wasm/set! i (wasm/+ i 8))
             (wasm/br l)))
         1))

     ;; _ax_kv(src, len, b, s, p, n, idx0) → the block's length, or -6: the n kv entries of a HAMT node from image byte s
     ;; (block byte p) to the image's end — _ser_kv_values's walk in reverse: each entry's [klen][key][vlen] content,
     ;; then its value — an EXTCID_CORE-byte value at walk index idx0 + k < 32 as a reference slot (32 image bytes), any
     ;; other as its vlen raw bytes; past index 32 (a collision bucket of more than 32 keys sharing all 128 hash bits)
     ;; the walk images nothing as a slot, so the rest is content
     (wasm/defn- _ax_kv [src len b s p n idx0]
       (wasm/let [k :- :i32 0
               klen :- :i32 0
               vlen :- :i32 0]
         (wasm/block done
           (wasm/loop l
             (wasm/br-if done (wasm/>=u k n))
             (wasm/br-if done (wasm/>=u (wasm/+ idx0 k) 32))
             (wasm/when (wasm/>u (wasm/+ s 8) len) (wasm/return -6))
             (wasm/set! klen (wasm/i32-load (wasm/+ src s) :memory data))
             (wasm/when (wasm/>u klen (wasm/- len (wasm/+ s 8))) (wasm/return -6))
             (wasm/set! vlen (wasm/i32-load (wasm/+ src (wasm/+ s (wasm/+ 4 klen))) :memory data))
             (_ax_raw src s (_ax_at b p) (wasm/+ 8 klen))
             (wasm/set! s (wasm/+ s (wasm/+ 8 klen)))
             (wasm/set! p (wasm/+ p (wasm/+ 8 klen)))
             (wasm/if (wasm/= vlen (wasm/global-get EXTCID_CORE))
               (wasm/do
                 (wasm/when (wasm/>u (wasm/+ s (wasm/global-get EXTCID_SHA_SIZE)) len) (wasm/return -6))
                 (_ax_slot src s (_ax_at b p))
                 (wasm/set! s (wasm/+ s (wasm/global-get EXTCID_SHA_SIZE))))
               (wasm/do
                 (wasm/when (wasm/>u vlen (wasm/- len s)) (wasm/return -6))
                 (_ax_raw src s (_ax_at b p) vlen)
                 (wasm/set! s (wasm/+ s vlen))))
             (wasm/set! p (wasm/+ p vlen))
             (wasm/set! k (wasm/+ k 1))
             (wasm/br l)))
         (_ax_raw src s (_ax_at b p) (wasm/- len s))
         (wasm/+ p (wasm/- len s))))

     ;; _adopt_expand(src, len, b) → the block's length (1 + its payload: the bytes from the type tag), or -6 when the
     ;; image does not fit its kind's layout — with b 0 a measuring pass, else the block laid down from b's type tag (THE
     ;; IMAGE EXPANSION). In cursor positions (block position − EVE_BLOCK_TYPE_TAG_OFF), with g = _ax_grow():
     ;;   T_MAP root, T_LIST root   [tag][4] · the slot at ROOT_CHILD_OFF / LIST_HEAD_OFF · the rest as content
     ;;   T_LIST node (reference)   [tag][vlen = EXTCID_CORE] · the next slot at LNODE_NEXT_OFF · the value slot at
     ;;                             LNODE_HEADER_SIZE
     ;;   T_VEC root                [tag][16] · tail at VEC_TAIL_OFF · trie at VEC_TRIE_OFF (image 1 + VEC_ROOT_PAYLOAD − 2g)
     ;;   T_VEC node (9 + 32n, n ≤ 32) [tag][8] · n slots from VEC_NODE_CHILDREN_OFF, none of them 32 zero bytes
     ;;   T_HAMT_NODE_BITMAP        [tag][12] · cc children from NODE_CHILDREN_OFF · dc 16-B key hashes · the kv entries
     ;;   T_HAMT_NODE_COLLISION     [tag][36] · the kv entries at HAMTK_COLL_ENTRIES_OFF
     (wasm/defn- _adopt_expand [src len b]
       (wasm/let [tag :- :i32 (wasm/i32-load8-u src :memory data)
               g :- :i32 (_ax_grow)
               h :- :i32 0
               v :- :i32 0
               s :- :i32 0
               p :- :i32 0
               i :- :i32 0
               n :- :i32 0
               cc :- :i32 0
               dc :- :i32 0]
         (wasm/when (wasm/bit-or (wasm/= tag (wasm/global-get T_MAP)) (wasm/= tag (wasm/global-get T_LIST)))
           (wasm/set! h (_ax_pos (wasm/if (wasm/= tag (wasm/global-get T_MAP))
                                   (wasm/global-get ROOT_CHILD_OFF)
                                   (wasm/global-get LIST_HEAD_OFF))))
           (wasm/when (wasm/<u len (wasm/+ h (wasm/global-get EXTCID_SHA_SIZE))) (wasm/return -6))
           ;; a list node: its value region holds a reference (vlen EXTCID_CORE: the value's 32 image bytes a second slot)
           (wasm/when (wasm/= tag (wasm/global-get T_LIST))
             (wasm/when (wasm/= len (wasm/+ h (wasm/* 2 (wasm/global-get EXTCID_SHA_SIZE))))
               (wasm/when (wasm/not= (wasm/i32-load (wasm/+ src (_ax_pos (wasm/global-get LNODE_VLEN_OFF))) :memory data)
                                     (wasm/global-get EXTCID_CORE))
                 (wasm/return -6))
               (wasm/set! v (_ax_pos (wasm/global-get LNODE_HEADER_SIZE)))
               (_ax_raw src 0 (_ax_at b 0) h)
               (_ax_slot src h (_ax_at b (_ax_pos (wasm/global-get LNODE_NEXT_OFF))))
               (_ax_slot src (wasm/+ h (wasm/global-get EXTCID_SHA_SIZE)) (_ax_at b v))
               (wasm/return (wasm/+ v (wasm/global-get EXTCID_CORE)))))
           (_ax_raw src 0 (_ax_at b 0) h)
           (_ax_slot src h (_ax_at b h))
           (_ax_raw src (wasm/+ h (wasm/global-get EXTCID_SHA_SIZE)) (_ax_at b (wasm/+ h (wasm/global-get EXTCID_CORE)))
                    (wasm/- len (wasm/+ h (wasm/global-get EXTCID_SHA_SIZE))))
           (wasm/return (wasm/+ len g)))
         (wasm/when (wasm/= tag (wasm/global-get T_VEC))
           (wasm/when (wasm/= len (wasm/- (wasm/+ 1 (wasm/global-get VEC_ROOT_PAYLOAD)) (wasm/* 2 g)))
             (wasm/set! h (_ax_pos (wasm/global-get VEC_TAIL_OFF)))
             (_ax_raw src 0 (_ax_at b 0) h)
             (_ax_slot src h (_ax_at b h))
             (_ax_slot src (wasm/+ h (wasm/global-get EXTCID_SHA_SIZE)) (_ax_at b (_ax_pos (wasm/global-get VEC_TRIE_OFF))))
             (wasm/return (wasm/+ 1 (wasm/global-get VEC_ROOT_PAYLOAD))))
           (wasm/set! h (_ax_pos (wasm/global-get VEC_NODE_CHILDREN_OFF)))
           (wasm/when (wasm/<u len h) (wasm/return -6))
           (wasm/when (wasm/rem-u (wasm/- len h) (wasm/global-get EXTCID_SHA_SIZE)) (wasm/return -6))
           (wasm/set! n (wasm/div-u (wasm/- len h) (wasm/global-get EXTCID_SHA_SIZE)))
           (wasm/when (wasm/>u n 32) (wasm/return -6))
           (_ax_raw src 0 (_ax_at b 0) h)
           (wasm/block vd
             (wasm/loop vl
               (wasm/br-if vd (wasm/>=u i n))
               (wasm/set! s (wasm/+ h (wasm/* i (wasm/global-get EXTCID_SHA_SIZE))))
               (wasm/when (_ax_zero32 (wasm/+ src s)) (wasm/return -6))
               (_ax_slot src s (_ax_at b (wasm/+ h (wasm/* i (wasm/global-get EXTCID_CORE)))))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br vl)))
           (wasm/return (wasm/+ h (wasm/* n (wasm/global-get EXTCID_CORE)))))
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_BITMAP))
           (wasm/set! h (_ax_pos (wasm/global-get NODE_CHILDREN_OFF)))
           (wasm/when (wasm/<u len h) (wasm/return -6))
           (wasm/set! cc (popcount32 (wasm/i32-load (wasm/+ src (_ax_pos (wasm/global-get NODE_NODE_BM_OFF))) :memory data)))
           (wasm/set! dc (popcount32 (wasm/i32-load (wasm/+ src (_ax_pos (wasm/global-get NODE_DATA_BM_OFF))) :memory data)))
           (_ax_raw src 0 (_ax_at b 0) h)
           (wasm/set! s h)
           (wasm/set! p h)
           (wasm/block hd
             (wasm/loop hl
               (wasm/br-if hd (wasm/>=u i cc))
               (wasm/when (wasm/>u (wasm/+ s (wasm/global-get EXTCID_SHA_SIZE)) len) (wasm/return -6))
               (_ax_slot src s (_ax_at b p))
               (wasm/set! s (wasm/+ s (wasm/global-get EXTCID_SHA_SIZE)))
               (wasm/set! p (wasm/+ p (wasm/global-get EXTCID_CORE)))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br hl)))
           (wasm/when (wasm/>u (wasm/* dc 16) (wasm/- len s)) (wasm/return -6))
           (_ax_raw src s (_ax_at b p) (wasm/* dc 16))
           (wasm/set! s (wasm/+ s (wasm/* dc 16)))
           (wasm/set! p (wasm/+ p (wasm/* dc 16)))
           (wasm/return (_ax_kv src len b s p dc cc)))
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
           (wasm/set! h (_ax_pos (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))
           (wasm/when (wasm/<u len h) (wasm/return -6))
           (_ax_raw src 0 (_ax_at b 0) h)
           (wasm/return (_ax_kv src len b h h
                                (wasm/i32-load8-u (wasm/+ src (_ax_pos (wasm/global-get HAMTK_COLL_COUNT_OFF))) :memory data)
                                0)))
         -6))

     ;; _adopt_value(src, len, key) → a fresh value block holding the canonical image (the table's kind 1) registered under
     ;; key, the block another thread registered first, or a negative (-1, -3, -4 as eve_block_adopt). Its allocation (a
     ;; block page's, BLOCK PAGES) has its bytes past the image written 0 (a char's bytes past its count read as zero); one
     ;; that loses the registration stays in its page, reclaimed with it.
     (wasm/defn- _adopt_value [src len key]
       (wasm/let [cls :- :i32 (size_to_class len)
               b :- :i32 0
               size :- :i32 0
               r :- :i32 0]
         (wasm/when (wasm/< cls 0) (wasm/return -3))
         (wasm/set! b (_bp_alloc cls))
         (wasm/when (wasm/<= b 0) (wasm/return -1))
         (wasm/set! size (class_to_block_size cls))
         (wasm/memory-copy b src len :memory data)
         (wasm/when (wasm/>u size len)
           (wasm/memory-fill (wasm/+ b len) 0 (wasm/- size len) :memory data))
         (wasm/set! r (_st_insert key b (wasm/global-get ST_KIND_VALUE)))
         (wasm/when (wasm/zero? r) (wasm/return -4))
         r))

     ;; _adopt_coll(src, len, key, d, setp, band) → the collection block rebuilt from its wire image (d its digest, setp 1
     ;; for a set root; band 0, or the address of a RECORD's 128 attested bytes — attest.vs eve_block_adopt_record, d then
     ;; SHA-256(image ‖ band), FORMAT.md §2.6), registered under key (kind 0) — the block another thread registered first
     ;; — or a negative (-1, -2, -3, -4, -6 as eve_block_adopt). The header is written as the kind's own constructor writes it (init_block_extcid,
     ;; then its type CID @0 — what core.vs's type-byte dispatch and the program runtime's $mapp / $vecp / $listp read —
     ;; with the meta words past the payload a constructor zeroes: a root's flag byte @ROOT_FLAGS_OFF, knc-flag-set for a
     ;; set, its edit id, its metadata @ROOT_META_OFF, a vec root's), the image EXPANDED from the type tag
     ;; (_adopt_expand: the kind's layout, every length check below made on the block's length, never the image's),
     ;; every byte past it to the class size 0; a vec node takes the full node every trie node is (VEC_NODE_SIZE: vec.vs
     ;; alloc_vec_node; a tail leaf may be smaller, never must be). Then its inner slots are rehydrated (_adopt_slots) and
     ;; the block is sealed again over them — a vec node's kept stream rebuilt (_vec_leaf_hash), any other block's image
     ;; walked (_seal_sha0) — into its own SHA, which must be d: the block rebuilt is one whose image is the image
     ;; adopted. Last, before it is registered, the block is checked canonical (eve_check_canonical, CANON_M_SHALLOW): a
     ;; refusal leaves it in its page, as above.
     (wasm/defn- _adopt_coll [src len key d setp band]
       (wasm/let [tag :- :i32 (wasm/i32-load8-u src :memory data)
               lo :- :i64 0N
               hi :- :i64 0N
               n :- :i32 0
               node :- :i32 0
               cls :- :i32 0
               b :- :i32 0
               size :- :i32 0
               r :- :i32 0
               blen :- :i32 (_adopt_expand src len 0)]
         (wasm/when (wasm/< blen 0) (wasm/return -6))
         (wasm/block kind
           (wasm/when (wasm/= tag (wasm/global-get T_MAP))
             (wasm/when (wasm/not= blen (wasm/+ 1 (wasm/global-get ROOT_PAYLOAD_SIZE))) (wasm/return -6))
             (wasm/set! lo (wasm/global-get MAP_ROOT_CID_LO))
             (wasm/set! hi (wasm/global-get MAP_ROOT_CID_HI))
             (wasm/br kind))
           (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_BITMAP))
             (wasm/when (wasm/not= blen
                                   (wasm/+ 1 (node_payload_size
                                               (popcount32 (wasm/i32-load (wasm/+ src (_ax_pos (wasm/global-get NODE_NODE_BM_OFF)))
                                                                          :memory data))
                                               (popcount32 (wasm/i32-load (wasm/+ src (_ax_pos (wasm/global-get NODE_DATA_BM_OFF)))
                                                                          :memory data))
                                               (wasm/bit-and (wasm/i32-load (wasm/+ src (_ax_pos (wasm/global-get NODE_KVTOTAL_OFF)))
                                                                            :memory data)
                                                             65535))))
               (wasm/return -6))
             (wasm/set! lo (wasm/global-get HAMT_NODE_CID_LO))
             (wasm/set! hi (wasm/global-get HAMT_NODE_CID_HI))
             (wasm/br kind))
           (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
             (wasm/set! lo (wasm/global-get HAMT_NODE_CID_LO))
             (wasm/set! hi (wasm/global-get HAMT_NODE_CID_HI))
             (wasm/br kind))
           (wasm/when (wasm/= tag (wasm/global-get T_VEC))
             (wasm/when (wasm/= blen (wasm/+ 1 (wasm/global-get VEC_ROOT_PAYLOAD)))
               (wasm/set! lo (wasm/global-get VEC_ROOT_CID_LO))
               (wasm/set! hi (wasm/global-get VEC_ROOT_CID_HI))
               (wasm/br kind))
             (wasm/set! n (wasm/div-u (wasm/- blen (_ax_pos (wasm/global-get VEC_NODE_CHILDREN_OFF))) (wasm/global-get EXTCID_CORE)))
             (wasm/set! node 1)
             (wasm/set! lo (wasm/global-get VEC_NODE_CID_LO))
             (wasm/set! hi (wasm/global-get VEC_NODE_CID_HI))
             (wasm/br kind))
           (wasm/when (wasm/= tag (wasm/global-get T_LIST))
             (wasm/when (wasm/= blen (wasm/+ 1 (wasm/global-get LIST_ROOT_PAYLOAD)))
               (wasm/set! lo (wasm/global-get LIST_ROOT_CID_LO))
               (wasm/set! hi (wasm/global-get LIST_ROOT_CID_HI))
               (wasm/br kind))
             (wasm/when (wasm/not= (wasm/i32-load (wasm/+ src (_ax_pos (wasm/global-get LNODE_VLEN_OFF))) :memory data)
                                   (wasm/- blen (_ax_pos (wasm/global-get LNODE_HEADER_SIZE))))
               (wasm/return -6))
             (wasm/set! lo (wasm/global-get LIST_NODE_CID_LO))
             (wasm/set! hi (wasm/global-get LIST_NODE_CID_HI))
             (wasm/br kind))
           (wasm/return -6))
         (wasm/when setp
           (wasm/when (wasm/not= tag (wasm/global-get T_MAP)) (wasm/return -6)))
         (wasm/set! cls (size_to_class (wasm/if node
                                         (wasm/global-get VEC_NODE_SIZE)
                                         (wasm/+ (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF) blen))))
         (wasm/when (wasm/< cls 0) (wasm/return -3))
         (wasm/set! b (_bp_alloc cls))   ;; BLOCK PAGES: a failure below leaves it in its page, reclaimed with it
         (wasm/when (wasm/<= b 0) (wasm/return -1))
         (wasm/set! size (class_to_block_size cls))
         (init_block_extcid b)
         (wasm/i64-store b lo :memory data)
         (wasm/i64-store (wasm/+ b 8) hi :memory data)
         (wasm/drop (_adopt_expand src len b))
         (wasm/when (wasm/>u size (wasm/+ (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF) blen))
           (wasm/memory-fill (wasm/+ b (wasm/+ (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF) blen)) 0
                             (wasm/- size (wasm/+ (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF) blen)) :memory data))
         (wasm/when setp (wasm/i32-store8 (wasm/+ b (wasm/global-get ROOT_FLAGS_OFF)) 1 :memory data))
         (wasm/set! r (_adopt_slots b blen))
         (wasm/when (wasm/not= r 1) (wasm/return (wasm/if (wasm/zero? r) -1 r)))
         ;; a RECORD: its band and its ATTESTED bits written by attest.vs's one writer before the seal, which hashes
         ;; image ‖ band (_seal_sha0); a block that is not a map or vector root is never a record (invariant G)
         (wasm/when band
           (wasm/when (wasm/zero? (_ats_adopt_band b band)) (wasm/return -6)))
         (wasm/if node
           (_vec_leaf_hash b 0 n)
           (_seal_sha0 b (wasm/- blen 1) (wasm/+ b (wasm/global-get EXTCID_SHA_OFF)) 0))
         (wasm/when (wasm/zero? (_sha32_eqx (wasm/+ b (wasm/global-get EXTCID_SHA_OFF)) d 0N)) (wasm/return -2))
         ;; MD-2: the block in canonical form before it is installed (hamt.vs THE CANONICAL-FORM VERIFIER, its shallow
         ;; mode: the block and the shapes of its children this slab already holds) — refused with its reason, negated
         (wasm/set! r (eve_check_canonical b (wasm/global-get CANON_M_SHALLOW)))
         (wasm/when r (wasm/return (wasm/if (wasm/< r 0) r (wasm/- 0 r))))
         ;; MD-1: an adopted block's seal-equality bits are not known (its slots are rebuilt references, no child's
         ;; bits): IDENT, so no `=` is decided by its seal, nor by a parent's
         (wasm/i32-store (wasm/+ b (wasm/global-get EXTCID_FLAGS_OFF))
                      (wasm/bit-or (wasm/i32-load (wasm/+ b (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                   (wasm/global-get EXTCID_F_IDENT))
                      :memory data)
         (wasm/set! r (_st_insert key b (wasm/global-get ST_KIND_COLL)))
         (wasm/when (wasm/zero? r) (wasm/return -4))
         r))

     ;; eve_block_adopt(src, len, key) → the offset of the block adopted under the 32-byte key at key from the len-byte
     ;; WIRE IMAGE at src (WIRE.md §7), or a negative: -1 an allocation failed · -2 the image does not hash to the key ·
     ;; -3 no size class holds the block · -4 the table is full · -6 not an image this adopts (malformed, or a kind it
     ;; cannot rebuild: a sorted map, the T_SET layout) · -7 … -17 a collection block not in canonical form, refused
     ;; before it is installed (hamt.vs THE CANONICAL-FORM VERIFIER: its reason code, negated — -9 a lone survivor KR
     ;; pulls up, -10 a bucket out of key order, -8 a nil child under a set bit, …). A key already adopted answers its
     ;; block, nothing allocated. A
     ;; VALUE image (_val_image_kind: canonical string / keyword / char / flat number bytes) is rebuilt as that value block
     ;; (_adopt_value); a COLLECTION image as the block it was cut from (_adopt_coll), its key sha256(image) — or, for a map
     ;; root, sha256(image) XOR 0xEE…, which names it a SET root (WIRE.md §7: the band a parent carries for a set).
     (wasm/defn eve_block_adopt [src len key]
       (wasm/let [b :- :i32 0
               d :- :i32 0
               r :- :i32 0
               setp :- :i32 0]
         (wasm/set! b (_st_find key))
         (wasm/when b (wasm/return b))
         (wasm/when (wasm/zero? len) (wasm/return -6))
         (wasm/set! d (alloc_block 3))   ;; 32 B: the image's digest
         (wasm/when (wasm/< d 0) (wasm/return -1))
         (sha256 src len d)
         (wasm/when (_val_image_kind src len)
           (wasm/set! r (_sha32_eqx d key 0N))
           (wasm/drop (free_block_off d))
           (wasm/when (wasm/zero? r) (wasm/return -2))
           (wasm/return (_adopt_value src len key)))
         (wasm/set! r (_sha32_eqx d key 0N))
         (wasm/when (wasm/zero? r)
           (wasm/when (wasm/= (wasm/i32-load8-u src :memory data) (wasm/global-get T_MAP))
             (wasm/when (_sha32_eqx d key -1229782938247303442N)
               (wasm/set! setp 1)
               (wasm/set! r 1))))
         (wasm/when (wasm/zero? r)
           (wasm/drop (free_block_off d))
           (wasm/return -2))
         (wasm/set! r (_adopt_coll src len key d setp 0))
         (wasm/drop (free_block_off d))
         r))

     ;; eve_block_lookup(key) → the offset of the block adopted under the 32-byte key at key, or 0
     (wasm/defn eve_block_lookup [key]
       (_st_find key))

     ;; _st_resolve(slot) → a reference by content (CID 0, inner 0, ACTIVE, a key in its SHA field) answered through the SHA table: the
     ;; adopted block's offset, or -1 (not resident: the by-SHA fault, program_runtime.vs pm_serve asks the block tier).
     ;; The slot is NOT patched: a patch is a store of the inner offset and the CID, and a slot lies at any offset (a map
     ;; root's child @261) where no atomic store can go, so a reader racing a patch could read half of it. Every read of a
     ;; child goes through eve_slot_child / eve_slot_resolve, so each one asks the table: one probe.
     (wasm/defn- _st_resolve [slot]
       (wasm/let [b :- :i32 (_st_find (wasm/+ slot (wasm/global-get EXTCID_SHA_OFF)))]
         (wasm/if (wasm/zero? b) -1 b)))

     ;; eve_slot_resolve(slot) → the child's block offset in THIS slab, 0 for an empty slot, or -1 when the page the slot
     ;; names is not resident (steps 1-4 above). Never throws, never reads the child: the reclaimer's resolver (retire.vs
     ;; rt_slot_off — a page that is not here has nothing of this slab's to reclaim) and the fault's own test.
     (wasm/defn eve_slot_resolve [slot]
       (wasm/let [inner :- :i32 (wasm/i32-load (wasm/+ slot (wasm/global-get EXTCID_INNER_OFF)) :memory data)
               lo :- :i64 (wasm/i64-load slot :memory data)
               hi :- :i64 (wasm/i64-load (wasm/+ slot 8) :memory data)
               r :- :i32 0
               f :- :i32 0
               b :- :i32 0]
         (wasm/when (wasm/and (wasm/= lo 0N) (wasm/= hi 0N))
           ;; L14 F7: a slot inside an ADOPTED page that carries no CID names no page here — its offset is the other
           ;; slab's, and reading it as this slab's would read the wrong memory: not resident (a fault), never local
           (wasm/when inner
             (wasm/when (_eve_page_cid_ok inner)
               (wasm/when (_pt_in_adopted slot) (wasm/return -1)))
             (wasm/return inner))
           ;; inner 0, no CID: empty, unless it is an ACTIVE reference by content (its SHA field set)
           (wasm/set! f (wasm/i32-load (wasm/+ slot (wasm/global-get EXTCID_FLAGS_OFF)) :memory data))
           (wasm/when (wasm/zero? (wasm/bit-and f (wasm/global-get EXTCID_F_ACTIVE))) (wasm/return 0))
           ;; P8: a SHA set — the block adopted under it (the SHA table), else the by-SHA fault
           (wasm/when (wasm/zero? (_sha32_zero slot)) (wasm/return (_st_resolve slot)))
           (wasm/return 0))
         ;; a CID with an offset below the slab header (or 0) names no position in any page: not resident
         (wasm/when (wasm/<u inner (wasm/global-get HEADER_SIZE)) (wasm/return -1))
         ;; P, 2026-12-09: _eve_region_base's mask written out, and region_in_foreign_run's first test (no list region:
         ;; NO_PAGE_ANY_OFF's word 0 answers 0 before any other load) made here, so a slab with no such run pays
         ;; neither call; with one, the call answers as before. MEASURED before on pair 220fc409133a1236, stored-map2
         ;; (/dev/shm/p-prof/Gsm.data): eve_slot_resolve 87 self of 3,583 samples, _eve_region_base 25
         (wasm/set! r (wasm/+ (wasm/global-get HEADER_SIZE)
                              (wasm/bit-and (wasm/- inner (wasm/global-get HEADER_SIZE))
                                            (wasm/- 0 (wasm/global-get REGION_SIZE)))))
         ;; K4 (B0's build): the slot's INNER_OFFSET is its WRITER's, so the region at it in THIS slab may lie in a foreign
         ;; run — a vs.mmap window, past its file's end a SIGBUS on the first load (the broker's ring cast-vote, B2 1:46 PM
         ;; ET). The foreign-region record answers first (alloc.vs region_in_foreign_run, no byte of the region read): such
         ;; a region holds no page of this slab, so the child is not local and resolution goes on to the table / the fault.
         (wasm/when (wasm/<=u inner (wasm/- (wasm/* (wasm/memory-size) 65536) 32))
           (wasm/when (wasm/if (wasm/zero? (wasm/atomic-load :i32 (wasm/global-get NO_PAGE_ANY_OFF)))
                        1
                        (wasm/zero? (region_in_foreign_run inner)))
             (wasm/when (wasm/= (wasm/i32-load r :memory data) (wasm/global-get PAGE_MAGIC))
               (wasm/when (wasm/= lo (wasm/i64-load (wasm/+ r (wasm/global-get PHV2_PAGE_CID)) :memory data))
                 (wasm/when (wasm/= hi (wasm/i64-load (wasm/+ r (wasm/+ (wasm/global-get PHV2_PAGE_CID) 8)) :memory data))
                   (wasm/return inner))))))
         ;; a block page that is gone (evicted, or its region reused under a new generation): by the slot's band
         (wasm/when (_bp_slot_p slot) (wasm/return (_bp_slot_resolve slot)))
         (wasm/set! b (_pt_find lo hi))
         (wasm/when b (wasm/return (wasm/+ b (wasm/- inner r))))
         -1))

     ;; eve_slot_resolve_held(slot) → eve_slot_resolve for a HOLD: the child's block offset in THIS slab, 0 for an empty slot, -1 when no
     ;; region of this slab carries the page the slot names — resident OR evicted (the region of an evicted page still carries its CID
     ;; and every byte until it is reused, and it is not reused while it is held: alloc.vs claim_region_reuse). Never throws, never reads
     ;; the child. retire.vs's hold ledger resolves a stored value's children with it (rt_lg_slot_off, L04 MF1 round 3): a value stored
     ;; while its page was resident must still be reachable, to be released, after the policy evicted the page — and a value stored just
     ;; AFTER its page was evicted (the form read it, the tick evicted, the swap stores it) is reachable at all — while eve_slot_resolve
     ;; answers -1 for both (a page that is not resident has nothing of this slab's to reclaim: right for the retire scan, wrong for a hold).
     ;; NAMED LIMIT (L04 MF1 round 4, the round-3 audit's N10 — a TOCTOU, a leaked hold and never a use-after-free): this answers the
     ;; offset, and the ledger's region_hold_add takes the hold AFTER it. Another thread's claim_region_reuse (which reads the hold
     ;; word 0 under the free list's lock and then takes the region) can land between the two: the hold then pins the NEW occupant
     ;; of the region and the child is uncounted (the ledger's entry exists, its page is not the one stored). Nothing reads a freed
     ;; byte through it — a later read of such a child re-faults by CID — the cost is one region held until the entry's release.
     ;; Closing it is not cheap: the hold word and the claim are not one atomic word (region_hold_add is an add, the claim a check
     ;; under the list lock), so hold-first-then-verify still races the claimer's own check; a real close is a CLAIMED bit in the hold
     ;; word that region_hold_add's add would have to CAS against, and that claim_region_reuse sets by CAS 0 -> CLAIMED — an alloc.vs
     ;; protocol change on the hot path of every hold, not taken here.
     (wasm/defn eve_slot_resolve_held [slot]
       (wasm/let [inner :- :i32 (wasm/i32-load (wasm/+ slot (wasm/global-get EXTCID_INNER_OFF)) :memory data)
               lo :- :i64 (wasm/i64-load slot :memory data)
               hi :- :i64 (wasm/i64-load (wasm/+ slot 8) :memory data)
               r :- :i32 0
               m :- :i32 0
               b :- :i32 0]
         (wasm/when (wasm/and (wasm/= lo 0N) (wasm/= hi 0N))
           (wasm/return (eve_slot_resolve slot)))
         (wasm/when (wasm/<u inner (wasm/global-get HEADER_SIZE)) (wasm/return -1))
         (wasm/set! r (_eve_region_base inner))
         ;; K4: the foreign-region record before any load at the region (as eve_slot_resolve)
         (wasm/when (wasm/<=u inner (wasm/- (wasm/* (wasm/memory-size) 65536) 32))
           (wasm/when (wasm/zero? (region_in_foreign_run inner))
             (wasm/set! m (wasm/i32-load r :memory data))
             (wasm/when (wasm/or (wasm/= m (wasm/global-get PAGE_MAGIC)) (wasm/= m (wasm/global-get PT_EVICTED_MAGIC)))
               (wasm/when (wasm/= lo (wasm/i64-load (wasm/+ r (wasm/global-get PHV2_PAGE_CID)) :memory data))
                 (wasm/when (wasm/= hi (wasm/i64-load (wasm/+ r (wasm/+ (wasm/global-get PHV2_PAGE_CID) 8)) :memory data))
                   (wasm/return inner))))))
         (wasm/set! b (_pt_find_any lo hi))
         (wasm/when b (wasm/return (wasm/+ b (wasm/- inner r))))
         -1))

     ;; _pt_in_adopted(a) — 1 iff slab offset a lies in a region this slab adopted (eve_page_register's PT_ADOPTED_OWNER)
     (wasm/defn- _pt_in_adopted [a]
       (wasm/let [b :- :i32 0]
         (wasm/when (wasm/<u a (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/>u a (wasm/- (wasm/* (wasm/memory-size) 65536) 64)) (wasm/return 0))
         ;; a region of a foreign run is no page this slab adopted: 0 from the record, unread (K4)
         (wasm/when (region_in_foreign_run a) (wasm/return 0))
         (wasm/set! b (_eve_region_base a))
         ;; an EVICTED region was an adopted page (eve_region_evict refuses every other)
         (wasm/when (wasm/= (wasm/i32-load b :memory data) (wasm/global-get PT_EVICTED_MAGIC)) (wasm/return 1))
         (wasm/when (wasm/not= (wasm/i32-load b :memory data) (wasm/global-get PAGE_MAGIC)) (wasm/return 0))
         (wasm/= (wasm/atomic-load :i32 (wasm/+ b (wasm/global-get PHV2_OWNER))) (wasm/global-get PT_ADOPTED_OWNER))))

     ;; _page_fault(slot) — throws the page fault for slot (the marker above). An allocation failure is the one trap.
     (wasm/defn- _page_fault {:return :none} [slot]
       (wasm/let [m :- :i32 (rt_alloc_manual 3)
               inner :- :i32 (wasm/i32-load (wasm/+ slot (wasm/global-get EXTCID_INNER_OFF)) :memory data)
               t :- :i32 (_pt_root 1)]
         (wasm/when (wasm/< m 0) (wasm/unreachable))
         (wasm/when t (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/+ t 12) 1)))
         (wasm/i32-store m (wasm/global-get PAGE_MISS_MARK) :memory data)
         (wasm/i32-store (wasm/+ m 4) inner :memory data)
         (wasm/i64-store (wasm/+ m 8) (wasm/i64-load slot :memory data) :memory data)
         (wasm/i64-store (wasm/+ m 16) (wasm/i64-load (wasm/+ slot 8) :memory data) :memory data)
         ;; a block-page slot (BLOCK PAGES) faults BY CONTENT: no tier holds a block page, so the marker carries CID zero
         ;; and pm_serve asks the block tier for the band's key, as for a reference by content
         (wasm/when (_bp_slot_p slot)
           (wasm/i64-store (wasm/+ m 8) 0N :memory data)
           (wasm/i64-store (wasm/+ m 16) 0N :memory data))
         (wasm/i32-store (wasm/+ m 24) slot :memory data)
         (wasm/i32-store (wasm/+ m 28) (wasm/if (wasm/<u inner (wasm/global-get HEADER_SIZE)) 0 (_eve_region_base inner))
                         :memory data)
         (wasm/throw gap m)))

     ;; eve_slot_child_release(slot, blk) — eve_slot_child, releasing the call-local block blk (a staging copy the slot sits
     ;; in) when the page fault unwinds through it, then re-throwing it as it came.
     (wasm/defn eve_slot_child_release [slot blk]
       (wasm/let [e :- :i32 0]
         (wasm/set! e (wasm/block caught :- :i32
                        (wasm/return (wasm/try-table :- :i32 [[:catch gap caught]] (eve_slot_child slot)))))
         (wasm/drop (free_block_off blk))
         (wasm/throw gap e)))

     ;; eve_slot_child(slot) → the child's block offset — the one reader every kernel collection reads a child slot
     ;; through (hamt, vec, vec_transient, list, set, rb, wbt, sstruct, lazy, ir, the eve registries). A page that is not
     ;; resident is the page fault (above), thrown before any byte of the wrong memory is read as a block.
     ;; A box slot whose block page is gone is answered by a box rebuilt from the slot itself (_bp_box_refault, BLOCK
     ;; PAGES) — no tier holds a block page.
     (wasm/defn eve_slot_child [slot]
       (wasm/let [r :- :i32 (eve_slot_resolve slot)]
         (wasm/when (wasm/= r -1)
           (wasm/set! r (_bp_box_refault slot))
           (wasm/when (wasm/= r -1) (_page_fault slot)))
         r))

     ;; _ser_is_ref(v) — 1 iff the EXTCID_CORE-byte kv value at v is a child reference, the slot slot_store writes:
     ;; INNER_OFFSET's high bytes zero, VERSION = EXTCID_VERSION, byte 23 zero, FLAGS = ACTIVE plus seal-equality bits
     ;; only, bytes 28..31 zero. A slot is known by its shape, never by where its child is: its image is its SHA field
     ;; (FORMAT §2.4 E), whatever page it names and whether that page is here. K7 (B0's build; B5 2:57 PM ET): the test
     ;; also asked eve_slot_resolve of a slot carrying a page-CID, and answered 0 when the page was not resident — a slot
     ;; an assoc copied from an adopted node, naming a page this slab never faulted in (vs.tier adopts a page when a read
     ;; faults it, and an assoc reads no value) or one it evicted. The walk then hashed that slot raw, its page-CID and
     ;; INNER_OFFSET with it, and OR'd IDENT: a digest carrying addressing, which eve refuses (eve.net.pages images every
     ;; 64-byte kv value, as this kernel's own expansion, _ax_kv, reads every one back as a slot). A page's residency is no
     ;; property of the value, so no seal asks it.
     (wasm/defn- _ser_is_ref [v]
       (wasm/let [f :- :i32 0]
         (wasm/when (wasm/i32-load8-u (wasm/+ v (wasm/+ (wasm/global-get EXTCID_INNER_OFF) 4)) :memory data) (wasm/return 0))
         (wasm/when (wasm/i32-load8-u (wasm/+ v (wasm/+ (wasm/global-get EXTCID_INNER_OFF) 5)) :memory data) (wasm/return 0))
         (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ v (wasm/global-get EXTCID_VERSION_OFF)) :memory data)
                               (wasm/global-get EXTCID_VERSION))
           (wasm/return 0))
         (wasm/when (wasm/i32-load8-u (wasm/+ v (wasm/+ (wasm/global-get EXTCID_VERSION_OFF) 1)) :memory data) (wasm/return 0))
         (wasm/when (wasm/i32-load (wasm/+ v (wasm/+ (wasm/global-get EXTCID_FLAGS_OFF) (wasm/global-get EXTCID_FLAGS_SIZE)))
                                   :memory data)
           (wasm/return 0))
         ;; the seal-equality bits are slot_store's: not part of the test
         (wasm/set! f (wasm/bit-and (wasm/i32-load (wasm/+ v (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                    (wasm/bit-xor (wasm/global-get EXTCID_F_SEQ_ALL) -1)))
         (wasm/= f (wasm/global-get EXTCID_F_ACTIVE))))

     ;; _ser_kv_values(w, ps, cur, kv_off, n, idx0, end) → cursor: each of the n kv entries' values (at most up to walk
     ;; index 32, within end) that is a reference — an EXTCID_CORE-byte value _ser_is_ref accepts — imaged as a slot; every
     ;; other value is content. The cursor then runs on past the walked entries.
     (wasm/defn- _ser_kv_values [w ps cur kv_off n idx0 end]
       (wasm/let [k    :- :i32 0
               klen :- :i32 0
               vlen :- :i32 0
               v    :- :i32 0]
         (wasm/block done
           (wasm/loop l
             (wasm/br-if done (wasm/>=u k n))
             (wasm/br-if done (wasm/>=u (wasm/+ idx0 k) 32))
             (wasm/br-if done (wasm/>u (wasm/+ kv_off 8) end))
             (wasm/set! klen (wasm/i32-load kv_off :memory data))
             (wasm/br-if done (wasm/>u klen (wasm/- end (wasm/+ kv_off 8))))
             (wasm/set! vlen (wasm/i32-load (wasm/+ kv_off (wasm/+ 4 klen)) :memory data))
             (wasm/set! v (wasm/+ kv_off (wasm/+ 8 klen)))
             (wasm/br-if done (wasm/>u vlen (wasm/- end v)))
             ;; (nested: _ser_is_ref reads a whole core, which a shorter value does not have)
             (wasm/if (wasm/= vlen (wasm/global-get EXTCID_CORE))
               (wasm/if (_ser_is_ref v)
                 (wasm/set! cur (_ser_slot w ps cur v end))
                 (_seal_bits_or (wasm/global-get EXTCID_F_IDENT)))
               (_seal_bits_or (wasm/global-get EXTCID_F_IDENT)))   ;; raw inline value bytes: content, not a child's image
             (wasm/set! kv_off (wasm/+ v vlen))
             (wasm/set! k (wasm/+ k 1))
             (wasm/br l)))
         cur))

     ;; _ser_list_value(w, ps, cur, node, end) → cursor: a list node's value — always by reference (list.vs, A3 under A0's
     ;; Q1 ruling): the EXTCID_CORE-byte slot at LNODE_HEADER_SIZE (vlen EXTCID_CORE), imaged as the slot it is.
     (wasm/defn- _ser_list_value [w ps cur node end]
       (_ser_slot w ps cur (wasm/+ node (wasm/global-get LNODE_HEADER_SIZE)) end))

     ;; _ser_walk(w, ps, blk, payload_size) — the whole image of a block, dispatched on its tag — the one dispatch the
     ;; seal, the wire image and the adopt path's expansion share (T_VEC root vs node by payload size; HAMT bitmap
     ;; children then kv values; HAMT collision kv values; one slot for T_LIST / T_MAP / T_SET / t-rb-root and a list
     ;; node's value region; two for T_RB_NODE), then the rest of the sealed range as content. Every position is its
     ;; owner's global.
     ;; _ser_struct(w, ps, blk, cur, end) → the cursor at end: a slab struct's image (c-speed U2.1 K6b, THE PENDING STRUCT
     ;; SEAL): its header [tag][flags][pad][shape] (blk + 256 .. + 264, every byte struct_alloc writes), then each field of
     ;; its shape in order — a REF field (type 4) its slot imaged by _ser_slot (the child's 32-byte image, the head left
     ;; out), any other its own ss_type_size bytes raw. The gap before a field (its alignment) and the tail after the last
     ;; one (the stride's rounding) are passed over: no builder writes them, so their stale bytes never reach a digest.
     (wasm/defn- _ser_struct [w ps blk cur end]
       (wasm/let [sh :- :i32 (struct_shape blk)
               n :- :i32 0
               i :- :i32 0
               t :- :i32 0
               a :- :i32 0]
         (wasm/set! n (shape_count sh))
         (wasm/set! cur (_ser_raw_to w ps cur (wasm/+ blk 264) end))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i n))
             (wasm/set! t (shape_field_type sh i))
             (wasm/set! a (struct_field_addr blk i))
             (wasm/set! cur (_ser_skip_to cur a end))
             (wasm/if (wasm/= t 4)
               (wasm/set! cur (_ser_slot w ps cur a end))
               (wasm/set! cur (_ser_raw_to w ps cur (wasm/+ a (ss_type_size t)) end)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (_ser_skip_to cur end end)))

     (wasm/defn- _ser_walk {:return :none} [w ps blk payload_size]
       (wasm/let [tag :- :i32 (read_block_type_tag blk)
               end :- :i32 (wasm/+ blk (wasm/+ (wasm/global-get EVE_BLOCK_PAYLOAD_OFF) payload_size))
               cur :- :i32 (wasm/+ blk (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF))
               n   :- :i32 0
               i   :- :i32 0
               cc  :- :i32 0
               dc  :- :i32 0]
         (wasm/when (wasm/= tag (wasm/global-get T_VEC))
           (wasm/if (wasm/= payload_size (wasm/global-get VEC_ROOT_PAYLOAD))
             (wasm/do
               (wasm/set! cur (_ser_slot w ps cur (wasm/+ blk (wasm/global-get VEC_TAIL_OFF)) end))
               (wasm/set! cur (_ser_slot w ps cur (wasm/+ blk (wasm/global-get VEC_TRIE_OFF)) end)))
             (wasm/do
               (wasm/set! n (eve_vec_node_cap blk))
               (wasm/block vd
                 (wasm/loop vl
                   (wasm/br-if vd (wasm/>= i n))
                   (wasm/set! cur (_ser_slot w ps cur (wasm/+ blk (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                                                          (wasm/* i (wasm/global-get EXTCID_CORE))))
                                             end))
                   (wasm/set! i (wasm/+ i 1))
                   (wasm/br vl))))))
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_BITMAP))
           (wasm/set! cc (popcount32 (wasm/i32-load (wasm/+ blk (wasm/global-get NODE_NODE_BM_OFF)) :memory data)))
           (wasm/set! dc (popcount32 (wasm/i32-load (wasm/+ blk (wasm/global-get NODE_DATA_BM_OFF)) :memory data)))
           (wasm/block hd
             (wasm/loop hl
               (wasm/br-if hd (wasm/>= i cc))
               (wasm/set! cur (_ser_slot w ps cur (wasm/+ blk (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
                                                                      (wasm/* i (wasm/global-get EXTCID_CORE))))
                                         end))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br hl)))
           (wasm/set! cur (_ser_kv_values w ps cur
                                          (wasm/+ blk (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
                                                              (wasm/+ (wasm/* cc (wasm/global-get EXTCID_CORE)) (wasm/* dc 16))))
                                          dc cc end)))
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
           (wasm/set! cur (_ser_kv_values w ps cur (wasm/+ blk (wasm/global-get HAMTK_COLL_ENTRIES_OFF))
                                          (wasm/i32-load8-u (wasm/+ blk (wasm/global-get HAMTK_COLL_COUNT_OFF)) :memory data)
                                          0 end)))
         (wasm/when (wasm/bit-or (wasm/= tag (wasm/global-get T_MAP)) (wasm/= tag (wasm/global-get T_SET)))
           (wasm/set! cur (_ser_slot w ps cur (wasm/+ blk (wasm/global-get ROOT_CHILD_OFF)) end)))
         (wasm/when (wasm/= tag (wasm/global-get t-rb-root))
           (wasm/set! cur (_ser_slot w ps cur (wasm/+ blk (wasm/global-get RB_ROOT_NODE_OFF)) end)))
         (wasm/when (wasm/= tag (wasm/global-get T_LIST))
           ;; a root's head, a node's next: the one slot at LIST_HEAD_OFF = LNODE_NEXT_OFF (list.vs: a list node and
           ;; its root share the slot's position)
           (wasm/set! cur (_ser_slot w ps cur (wasm/+ blk (wasm/global-get LIST_HEAD_OFF)) end))
           ;; a list node: its value, the slot at LNODE_HEADER_SIZE (_ser_list_value)
           (wasm/when (wasm/>u payload_size (wasm/- (wasm/global-get LNODE_HEADER_SIZE) (wasm/global-get EVE_BLOCK_PAYLOAD_OFF)))
             (wasm/set! cur (_ser_list_value w ps cur blk end))))
         (wasm/when (wasm/= tag (wasm/global-get T_RB_NODE))
           (wasm/set! cur (_ser_slot w ps cur (wasm/+ blk (wasm/global-get RB_LEFT_OFF)) end))    ;; left
           (wasm/set! cur (_ser_slot w ps cur (wasm/+ blk (wasm/global-get RB_RIGHT_OFF)) end)))   ;; right
         ;; a slab struct (c-speed U2.1 K6b): its header and its fields, the gaps and the tail left out (_ser_struct)
         (wasm/when (wasm/= tag (wasm/global-get T_SSTRUCT))
           (wasm/set! cur (_ser_struct w ps blk cur end)))
         (wasm/drop (_ser_raw_to w ps cur end end))))

     ;; ============================================================
     ;; Scalar value-block CIDs that live
     ;; in runtime.vs, redeclared here for _slot_image's
     ;; tier-2 span dispatch. MUST match runtime.vs RT_FLOAT64_TYPE_CID
     ;; and RT_LONG_TYPE_CID —
     ;; runtime.wasm is a separate module writing these CIDs into the
     ;; shared slab; the kernel cannot import its globals. Same
     ;; redeclaration precedent as the program runtime's own copies of a kernel constant.
     (wasm/global EVE_FLOAT64_CID_LO :- :i64 -651061555542690058N)   ;; 0xF6F6F6F6F6F6F6F6
     (wasm/global EVE_FLOAT64_CID_HI :- :i64 -795741901218843404N)   ;; 0xF4F4F4F4F4F4F4F4
     (wasm/global EVE_LONG_CID_LO    :- :i64 -723401728380766731N)   ;; 0xF5F5F5F5F5F5F5F5
     (wasm/global EVE_LONG_CID_HI    :- :i64 -868082074056920077N)   ;; 0xF3F3F3F3F3F3F3F3

     ;; eve_block_alloc_size — the FULL allocated byte size of the
     ;; block at `off`, read from its bitmap page header
     ;; (PHV2_BLOCK_SIZE i32 @ page+24; alloc.vs). Pages are
     ;; REGION_SIZE(1 MB)-aligned after HEADER_SIZE(64 KB). Same as
     ;; list.vs list_block_byte_size — redeclared here
     ;; because eve.vs sits upstream of list.vs in the kernel's
     ;; logical layering. Class-15 (coalescing) pages may report 0
     ;; here — that routes the child to the value tiers below, which
     ;; read nothing past its first 16 bytes: safe for any block.
     (wasm/defn- eve_block_alloc_size [off]
       (wasm/let [page :- :i32
                 (wasm/+ 65536
                      (wasm/* (wasm/div-u (wasm/- off 65536) 1048576) 1048576))]
         (wasm/return (wasm/i32-load (wasm/+ page 24) :memory data))
         (wasm/unreachable)))

     ;; THE CHILD IMAGE (_slot_image, slot_store's) — the eager-seal
     ;; contract on parent → child references: the parent's slot carries
     ;; the child's 32-byte TYPED CONTENT-IMAGE in its SHA field
     ;; (EXTCID_SHA_OFF) so two parents that point at the same child
     ;; carry byte-identical bytes in their slots, and (the seal image
     ;; takes the SHA field alone) a parent's own seal is
     ;; a pure function of child content wherever the child itself is
     ;; content-addressable.
     ;;
     ;; DESIGN: VALUE blocks ([type_cid:16][payload…])
     ;; have no ExtCID header, so copying
     ;; the child's SHA field unconditionally would overread
     ;; a 32 B float box (junk "SHA" from neighboring allocations
     ;; poisoning the parent's seal; a hard trap when the box lay
     ;; within 112 B of the un-grown memory frontier — measured as a
     ;; trap in readStringAll). Five tiers, total over every
     ;; child kind:
     ;;
     ;;   1. Sealed ExtCID-headed child — copy its own SHA-256 from
     ;;      its SHA field. Detected by a STRUCTURAL HEADER
     ;;      PROBE, not a CID table (placeholder CIDs collide across
     ;;      modules: KEYWORD ≡ HAMT_NODE ≡ IR_LIT/IR_CALL; SYMBOL_LO
     ;;      ≡ VEC_NODE_LO): alloc size ≥ 288 (class 6 — the smallest
     ;;      class that fits the 256-B header, so the reads below are
     ;;      always in-bounds) ∧ _hdr_live: INNER_OFFSET == child (the
     ;;      init_block_extcid self-reference; clones re-stamp it) ∧
     ;;      VERSION == 3 ∧ FLAGS.ACTIVE. Value kinds cannot forge the
     ;;      first: leaf strings/keywords/symbols cap at 10,216 B
     ;;      payload < 65,536 ≤ any block offset (len@16 never equals
     ;;      self). A v2-headed block (VERSION 2 at byte 32) fails it.
     ;;      A SET — a kernel MAP root (MAP_ROOT_CID, T_MAP) carrying
     ;;      knc-flag-set, bit 0 of the root FLAG byte @ROOT_FLAGS_OFF
     ;;      (hamt.vs; kernel_collections.vs knc-flag-set, program-
     ;;      runtime.wat $setof) — images as that SHA with every byte
     ;;      XOR 0xEE. A set stores each member as a map entry and the
     ;;      flag lies outside the root's sealed payload (257..516), so
     ;;      its own SHA is the SHA of the map with the same entries:
     ;;      imaged alike, `#{1}` and `{1 1}` were one key (tkr) and
     ;;      sealed one parent (sim-fixes-3 F13c). Only bit 0 makes a
     ;;      kind: the SORTED bit and its key class (bits 1-4) and eve's
     ;;      SLABOBJECT (0x80) do not. The XOR keeps the image injective
     ;;      and content-addressed (equal sets image alike); the root's
     ;;      own SHA, and so the seal, are unchanged. The flag byte is
     ;;      read only when the block's allocation holds it (asize ≥
     ;;      518; a root is class 7, 576 B — a 288-B block's +517 is a
     ;;      neighbour's byte, or past the memory).
     ;;   2. Scalar value child (NIL / BOOL_FALSE / BOOL_TRUE span 0 ·
     ;;      INT32 span 4 · LONG / FLOAT64 span 8, a program DOUBLE — a
     ;;      FLOAT64 box marked UPA2dbl — span 8, a program LONG — marked
     ;;      UPA2lng: the double @16, the exact i64 @24 — span 16; full
     ;;      16-byte CID match, _tier2_span) — the VALUE IMAGE
     ;;      [type_cid:16][payload:span][zeros:16-span]. Content-
     ;;      deterministic and collision-free; no hashing on the conj hot
     ;;      path (rule 11). (P8, IMPL-PLAN.md §9 A9: the marked boxes took
     ;;      tier 4 before — `(= [2.5] [2.5])` held only structurally — and
     ;;      a wire image cannot carry a local offset.)
     ;;   3. STRING_LEAF child (full 16-byte CID match) — the SHA-256 of
     ;;      its CANONICAL bytes (_val_canon_sha: [CID:16][len:4][0:4]
     ;;      [payload:len], the 20..23 index word never read), the key the
     ;;      string's blob is stored under on the wire (WIRE.md §7; P8, §9
     ;;      A1/A9 — the band was [type_cid:16][xxh3_128 of the payload:16],
     ;;      content-derived but no address a store can be held to), so a
     ;;      string a program builds still images like the interned literal
     ;;      of the same bytes (sim-fixes-2 F13: `(get {["ab"] 1} [(str "a"
     ;;      "b")])` missed). Only when the payload lies in the live
     ;;      memory (len ≤u memory − child − 24; tier 0 proved child+32,
     ;;      so it cannot wrap), else tier 4.
     ;;   3b. FLAT-BYTES value child — a block whose i32 TYPEKEY @+0 is
     ;;      one of the six VALUE-SEMANTICS classes laid out [typekey:4]
     ;;      [12 B][byte count @16][4 B][bytes @24] whose bytes ARE the
     ;;      value (_slot_flat_kind: KEYWORD 'keyw', BIGINT 'bign', BIGDEC
     ;;      'bdec', RATIO 'rato' — kval.vs tvk / tvg, knc, the program
     ;;      runtime's literals — and the program runtime's own keyword
     ;;      'kwlf' and char 'chlf') — the SHA-256 of its canonical bytes
     ;;      [typekey:4][zeros:12][count:4][0, a char's code point:4]
     ;;      [bytes], tier 3's construction.
     ;;      The head is built from the 4-byte typekey, not read: writers
     ;;      other than kval.vs (the program runtime's $lit_bytes, knc's
     ;;      -flat-bytes-block) leave bytes 4..15 as the allocator left
     ;;      them. Same bound as tier 3, else tier 4. Before it (unit KD,
     ;;      2026-10-07) these took tier 4: one keyword built twice imaged
     ;;      …10112100… / …50132100…, so a map holding one sealed
     ;;      per allocation — measured,
     ;;      test/aegis/kw3_merkle_parity_test.js "[eve.vs _slot_image /
     ;;      kval.vs defect]".
     ;;      A REGEX ('rgxp': kval.vs tvr, the program runtime's #"…"
     ;;      literals) has the same flat layout but is NOT in this tier: it
     ;;      takes tier 4, its IDENTITY. ValueScript compares regexes by
     ;;      identity, as Clojure compares its Patterns — `(= #"a+" #"a+")`
     ;;      is false, `(let [r #"a+"] (= r r))` true (measured on the
     ;;      builder) — and a collection is keyed (tkr), deduplicated and
     ;;      sealed by the images of its children, so a key or set member
     ;;      holding a regex must meet only a key holding THAT regex
     ;;      object, as `=` does. Unit KD put 'rgxp' in this tier
     ;;      (2026-10-07) and the two disagreed — over a builder baked from
     ;;      that kernel `(get {[#"a+"] :hit} [#"a+"])` answered :hit while
     ;;      `(= [#"a+"] [#"a+"])` stayed false; unit KR restored identity
     ;;      (vs/test/vs/composite_key_test.vs pins the language's answers).
     ;;      CONSEQUENCE FOR AEGIS: a block that holds a regex — every
     ;;      collection above it — images and seals PER OBJECT, by design: an aegis
     ;;      commitment over a regex value is per-process (the block
     ;;      address) and is not supported; a commitment that must be
     ;;      reproducible carries the pattern as a string.
     ;;   4. Any other value child — the REFERENCE IMAGE
     ;;      [type_cid:16][block_off:4][zeros:12]. Deterministic per
     ;;      (type, block); NOT content-addressed (a regex — its identity,
     ;;      above — a rope, a compiler keyword / symbol leaf — string.vs
     ;;      KEYWORD_CID, which IR_LIT / IR_CALL share — a reader FORM
     ;;      block, a fn, an atom, a var).
     ;;
     ;; TIER 0 / TOTALITY. `child_block` is not always a block: a
     ;; demote-on-handle wrapper can hand this leg a raw HANDLE (a
     ;; NEGATIVE i32), and garbage offsets are reachable
     ;; from any mis-staged slot.
     ;; A guard runs BEFORE any child read:
     ;; child must sit in the slab's block range (≥ HEADER_SIZE, and
     ;; +32 within the live memory bound, both UNSIGNED so a negative
     ;; handle fails the low test rather than wrapping). Out-of-range ⇒
     ;; the OPAQUE image [zeros:16][block_off:4][zeros:12], written with
     ;; ZERO child reads. Every real allocated block passes the guard
     ;; (its 32 B live inside a mapped page), so no legitimate child —
     ;; including a 32 B float box at the memory frontier, the overread
     ;; case above — is demoted by it. **The function therefore cannot trap
     ;; on ANY (slot, child) pair: that trap class is closed by
     ;; construction, not by avoiding the caller.**
     ;;
     ;; Full-init: every one of the 32 image bytes is written on every
     ;; call (rule 12 — the explicit zero pads are field init, as
     ;; slot_store writes every byte of a slot, not a scrub). No scratch, no new
     ;; state; reads only child bytes the guard proved mapped.
     ;;
     ;; THE SLOT STORE (IMPL-PLAN.md §2.1, R-A1.1). Every slot writer (vec.vs, list.vs, hamt.vs write_extcid_local and
     ;; its inline twin, rb.vs, wbt.vs, vec_transient.vs, program-runtime's pvassoc) and every refresh (hm_persistent,
     ;; vec_persistent, $vjl) comes through slot_store, which writes the WHOLE slot — all EXTCID_CORE bytes, nothing at
     ;; or past slot + EXTCID_CORE (invariant D): a full init (rule 12), so no caller pre-fills or stamps a slot.
     ;;   [0..16)  PAGE_CID: the page-CID of the child's region (_eve_page_cid_to: 16 zero bytes for a child that is not a
     ;;            slab block position — a handle, an opaque offset — or whose region carries no page header)
     ;;   [16..22) INNER_OFFSET = child (an i32 at EXTCID_INNER_OFF, its two high bytes zero)
     ;;   [22]     VERSION = EXTCID_VERSION; [23] zero
     ;;   [24..28) FLAGS = EXTCID_F_ACTIVE | the child's seal-equality bits (_slot_image's answer); [28..32) zero
     ;;   [32..64) the child's 32-byte image (_slot_image, the tiers above)
     ;; L14 C5 (VSv1 1b37d45e:src/vs/eve/vec.js:280-296; L09 C13): with this thread's defer flag set (eve_defer_seal_set:
     ;; core.vs set-defer-seal! and transduce) the image is NOT copied — the SHA field is written as 32 zero bytes and
     ;; FLAGS as ACTIVE alone; the page-CID is filled as always. A seal over the parent folds the image on demand
     ;; (_ser_deferred, from _ser_slot), so content addressing is unchanged; a reader that wants the image computes it
     ;; (kmap.vs tkr calls _slot_image itself). A non-deferred store counts as a seal (eve_seal_count).
     ;; THE NIL CHILD (race-nk LOG 2026-11-17, R8 8b8f1407): a child of 0 — the rows' nil — is imaged EAGERLY under the
     ;; flag too. Deferred, its slot kept FLAGS = ACTIVE alone, and no seal ever filled its bits: _slot_sha_deferred
     ;; answers 0 for inner 0, so _ser_deferred never reaches it — and the parent's seal then lacked the IDENT bit tier 0
     ;; gives, so eve_seal_eq decided two equal maps UNEQUAL by their SHAs (MEASURED: `(persistent! (assoc! (transient {})
     ;; :x (get {} :q)))` not `=` to {:x nil}; assoc_odd_args_test's dangling key). Tier 0 reads no child byte, so the
     ;; eager image costs what the deferred store saved: nothing.
     ;; P5 (THE PENDING COLLECTION SEAL): a slot naming a PENDING collection block (coll_is_pending) is written deferred
     ;; too, flag or not — imaging it here would seal the child where it is built, the cost P5 moves to the crossing.
     ;; A pending child is never 0, so THE NIL CHILD's rule below is untouched.
     (wasm/defn slot_store {:return :none} [slot child]
       (_slot_head slot child)
       (wasm/if (wasm/bit-or (wasm/bit-and (wasm/not= (wasm/global-get ThreadUnsafe_EVE_DEFER_SEAL) 0) (wasm/not= child 0))
                             (coll_pending_p child 1))
         ;; deferred: no image and no bits — the seal over the parent computes both (_ser_deferred)
         (wasm/memory-fill (wasm/+ slot (wasm/global-get EXTCID_SHA_OFF)) 0 (wasm/global-get EXTCID_SHA_SIZE) :memory data)
         (wasm/do (_seal_count_bump)
                  (_slot_bits_store slot (_slot_image slot child)))))

     ;; slot_store_root(slot, child) — an ATOM's slot (runtime.vs runtime_atom / swap / volatile, program_runtime.vs
     ;; k_extcid, the eve registries): slot_store without the defer flag — the page CID and the content image always. An
     ;; atom CAS compares the digest band (EXTCID_SHA_OFF, 32 B) of the slot it expects with the one installed (atom.vs
     ;; extcid_digest_equal — main's merkle-phase5: an equal-but-rebuilt root is the same root to CAS), and its
     ;; expected slot is minted again from the value it read; a slot whose SHA depended on the flag would make a swap!
     ;; that straddles set-defer-seal! fail its CAS for ever.
     ;; LANDING C (W2c Arm 1): that determinism invariant is now carried by compare-time resolution, not by
     ;; eagerness — a VAR ROOT (atom.vs atom_alloc_root, runtime.vs runtime_atom / runtime_volatile) is written
     ;; PENDING by slot_store_root_deferred below, and atom_cas_x resolves a zero band in a validated copy
     ;; before comparing (atom.vs). slot_store_root itself is unchanged and still writes every CAS-minted slot
     ;; (k_extcid, tl_extcid, the runtime swap/reset/cas staging slots) and the registry root (:697): slots
     ;; minted FOR a compare stay eager, so at most one side of any compare is ever pending.
     (wasm/defn slot_store_root {:return :none} [slot child]
       (_slot_head slot child)
       (_slot_bits_store slot (_slot_image slot child)))

     ;; slot_store_root_deferred(slot, child) — a VAR ROOT's slot, written pending (W2c Arm 1): _slot_head as
     ;; slot_store_root writes it (page CID, INNER_OFFSET, VERSION, FLAGS = ACTIVE alone — _slot_bits_store
     ;; skipped) and the SHA band zero, byte-identical to a deferred slot_store slot (L14 C5): zero SHA already
     ;; means "image not yet computed; compute on demand" everywhere else in this file. The image resolves at
     ;; first compare (atom.vs atom_cas_x, in a copy — the installed slot is never written by a reader), at
     ;; seal-fold (_ser_deferred, unchanged), or at publish/naming (program_runtime.vs rt-slot-text). A root
     ;; that is only ever derefed never pays its seal at all.
     (wasm/defn slot_store_root_deferred {:return :none} [slot child]
       (_slot_head slot child)
       (wasm/memory-fill (wasm/+ slot (wasm/global-get EXTCID_SHA_OFF)) 0 (wasm/global-get EXTCID_SHA_SIZE) :memory data))

     ;; _slot_head(slot, child) — a slot's head, bytes 0..31, every byte written: the page-CID of child's region,
     ;; INNER_OFFSET = child (its high bytes zero), VERSION, byte 23 zero, FLAGS = ACTIVE, bytes 28..31 zero. The
     ;; seal-equality bits join FLAGS with the image (_slot_bits_store). Bytes 0..31 are addressing: the seal image leaves
     ;; them out, so the page-CID never reaches a digest. A destination whose page's class cannot hold a slot (_slot_room_ok)
     ;; is a caller's defect that would overwrite its neighbour: it traps here, before any byte is written.
     (wasm/defn- _slot_head {:return :none} [slot child]
       (wasm/when (wasm/zero? (_slot_room_ok slot)) (wasm/unreachable))
       (_eve_page_cid_to slot child)
       (wasm/i64-store (wasm/+ slot (wasm/global-get EXTCID_INNER_OFF))
                       (wasm/bit-or (wasm/i64-extend-i32-u child)
                                    (wasm/shl (wasm/i64-extend-i32-u (wasm/global-get EXTCID_VERSION))
                                              (wasm/i64-extend-i32-u (wasm/* 8 (wasm/- (wasm/global-get EXTCID_VERSION_OFF)
                                                                                       (wasm/global-get EXTCID_INNER_OFF))))))
                       :memory data)
       (wasm/i64-store (wasm/+ slot (wasm/global-get EXTCID_FLAGS_OFF))
                       (wasm/i64-extend-i32-u (wasm/global-get EXTCID_F_ACTIVE))
                       :memory data))

     ;; _slot_room_ok(slot) — 0 iff slot lies in a page of a size class too small to hold an EXTCID_CORE-byte slot
     ;; (size_to_class(EXTCID_CORE) and above hold one: the v2 test asked for a 256-B slot, class 6), so a slot is never
     ;; written past such a destination's end. Read by
     ;; CLASS (PHV2_CLASS_IDX), not block size: a class-15 coalescing page records a nominal block size of 1. A slab
     ;; header-band staging slot passes.
     (wasm/defn- _slot_room_ok [slot]
       (wasm/when (wasm/<u slot (wasm/global-get HEADER_SIZE)) (wasm/return 1))
       (wasm/return (wasm/>=u (wasm/i32-load (wasm/+ (_eve_region_base slot) (wasm/global-get PHV2_CLASS_IDX))
                                       :memory data)
                           (size_to_class (wasm/global-get EXTCID_CORE))))
       (wasm/unreachable))

     ;; _slot_flat_kind(tk) — 1 iff the i32 typekey tk names a flat-bytes
     ;; value class with VALUE semantics (tier 3b): 'keyw' 'bign' 'bdec'
     ;; 'rato' (the kernel_collections.vs TYPEKEY_* family) and the program
     ;; runtime's 'kwlf' / 'chlf' ($kw_mk / $ch_mk), each the i32 its block
     ;; stores @+0 (little-endian: 'keyw' is 0x6b657977). Not 'rgxp'
     ;; (0x72677870): a regex is compared by identity and images by
     ;; reference (tier 4 — the header's tier 3b note).
     (wasm/defn- _slot_flat_kind [tk]
       (wasm/bit-or
         (wasm/bit-or (wasm/= tk 0x6b657977)
                      (wasm/bit-or (wasm/= tk 0x6269676e) (wasm/= tk 0x62646563)))
         (wasm/bit-or (wasm/= tk 0x7261746f)
                      (wasm/bit-or (wasm/= tk 0x6b776c66) (wasm/= tk 0x63686c66)))))

     ;; _slot_image(slot_off, child_block) → the child's seal-equality bits
     ;; (EXTCID_F_SEQ_ALL's, by its tier: _seq_tier1_bits / _seq_tier2_bits /
     ;; _seq_flat_bits; tiers 0 and 4 IDENT) — the 32-B image at slot + EXTCID_SHA_OFF (the
     ;; tiers above).
     (wasm/defn- _slot_image
         [slot_off child_block]
       (wasm/let [ub     :- :i32 0
               dst    :- :i32 (wasm/+ slot_off
                                   (wasm/global-get EXTCID_SHA_OFF))
               asize  :- :i32 0
               cid_lo :- :i64 0N
               cid_hi :- :i64 0N
               span   :- :i32 -1
               slen   :- :i32 0
               tk     :- :i32 0]
         ;; Tier 0 — not a slab block reference (handle / garbage): the
         ;; opaque image, no child reads at all.
         ;; (child_block > memory − 32, not child_block + 32 > memory: a negative sentinel near 2^32 wraps the sum and
         ;; passed — B-tier, a -1 conj'd as a string read the page header of 0xFFF10000)
         (wasm/when (wasm/or (wasm/<u child_block (wasm/global-get HEADER_SIZE))
                       (wasm/>u child_block
                             (wasm/- (wasm/* (wasm/memory-size) 65536) 32)))
           (wasm/i64-store dst 0N :memory data)
           (wasm/i64-store (wasm/+ dst 8) 0N :memory data)
           (wasm/i32-store (wasm/+ dst 16) child_block :memory data)
           (wasm/memory-fill (wasm/+ dst 20) 0 12 :memory data)
           (wasm/return (wasm/global-get EXTCID_F_IDENT)))
         ;; a pending child is sealed now, once, before its image is read; one THE SEAL MISS leaves pending images as 32
         ;; zero bytes (_image_unsealed), the miss in ThreadUnsafe_EVE_SER_MISS for whoever keeps the image
         (coll_seal_pending child_block)   ;; THE PENDING COLLECTION SEAL (P5): a pending map, HAMT node, list or vector
         ;; THE PENDING STRUCT SEAL (c-speed U2.1 K6b): so is a pending slab struct, so tier 1 copies its content's SHA
         (sstruct_seal_pending child_block)
         (wasm/set! asize (eve_block_alloc_size child_block))
         (wasm/set! cid_lo (wasm/i64-load child_block :memory data))
         (wasm/set! cid_hi (wasm/i64-load (wasm/+ child_block 8) :memory data))
         ;; Tier 1 — sealed ExtCID-headed child: copy its own SHA.
         ;; asize ≥ 288 also certifies the child's whole core is inside the
         ;; block's own allocation, so the 32 B SHA read below is in-bounds
         ;; (the tier-0 guard proved child + 32 mapped, so _hdr_live's reads
         ;; of INNER_OFFSET / VERSION / FLAGS are too).
         (wasm/when (wasm/and (wasm/>=u asize 288) (_hdr_live child_block))
           (wasm/memory-copy dst
                          (wasm/+ child_block
                               (wasm/global-get EXTCID_SHA_OFF))
                          (wasm/global-get EXTCID_SHA_SIZE)
                          :memory data)
           ;; no digest there: pending over a miss, or on a page written before it was sealed — never a zero SHA copied
           ;; as if it were one, nor a set's 0xEE… put over it
           (wasm/when (wasm/= (wasm/i64-load dst :memory data) 0N)
             (wasm/set! ub (_image_unsealed dst child_block))
             (wasm/when (wasm/= (wasm/i64-load dst :memory data) 0N) (wasm/return ub)))
           ;; A SET root images as its SHA XOR 0xEE… (the header's tier 1).
           ;; Nested whens, not wasm/and (a bitwise and: every operand is
           ;; read): the flag byte @+517 is read only inside a block whose
           ;; allocation holds it.
           (wasm/when (wasm/>=u asize 518)
             (wasm/when (wasm/and (wasm/= (wasm/i32-load8-u (wasm/+ child_block
                                                             (wasm/global-get EVE_BLOCK_TYPE_TAG_OFF))
                                                      :memory data)
                                       (wasm/global-get T_MAP))
                            (wasm/and (wasm/= cid_lo (wasm/global-get MAP_ROOT_CID_LO))
                                   (wasm/= cid_hi (wasm/global-get MAP_ROOT_CID_HI))))
               (wasm/when (wasm/bit-and (wasm/i32-load8-u (wasm/+ child_block
                                                              (wasm/global-get ROOT_FLAGS_OFF))
                                                       :memory data)
                                     1)
                 (wasm/i64-store dst
                              (wasm/bit-xor (wasm/i64-load dst :memory data)
                                            -1229782938247303442N)   ;; 0xEEEEEEEEEEEEEEEE
                              :memory data)
                 (wasm/i64-store (wasm/+ dst 8)
                              (wasm/bit-xor (wasm/i64-load (wasm/+ dst 8) :memory data)
                                            -1229782938247303442N)
                              :memory data)
                 (wasm/i64-store (wasm/+ dst 16)
                              (wasm/bit-xor (wasm/i64-load (wasm/+ dst 16) :memory data)
                                            -1229782938247303442N)
                              :memory data)
                 (wasm/i64-store (wasm/+ dst 24)
                              (wasm/bit-xor (wasm/i64-load (wasm/+ dst 24) :memory data)
                                            -1229782938247303442N)
                              :memory data))))
           (wasm/return (wasm/bit-or ub (_seq_tier1_bits child_block asize))))
         ;; Tier 2 — scalar span dispatch (full 16-byte CID compares; _tier2_span, which _adopt_slot reads a band back by).
         (wasm/set! span (_tier2_span cid_lo cid_hi))
         ;; Image head — the child's own 16-byte type-CID.
         (wasm/i64-store dst cid_lo :memory data)
         (wasm/i64-store (wasm/+ dst 8) cid_hi :memory data)
         ;; Tier 2 tail — payload bytes + explicit zero pad.
         (wasm/when (wasm/>= span 0)
           (wasm/when span
             (wasm/memory-copy (wasm/+ dst 16) (wasm/+ child_block 16) span
                            :memory data))
           (wasm/when (wasm/<u span 16)
             (wasm/memory-fill (wasm/+ dst (wasm/+ 16 span)) 0 (wasm/- 16 span)
                            :memory data))
           (wasm/return (_seq_tier2_bits child_block cid_hi span)))
         ;; Tiers 3 / 3b — a STRING_LEAF and a flat-bytes value (a keyword, a char, a bigint, a bigdec, a ratio): the
         ;; SHA-256 of its canonical bytes (_val_canon_sha) — the key its blob is stored under on the wire (WIRE.md §7,
         ;; IMPL-PLAN.md §9 A1/A9: the band was [CID][xxh3_128 of the bytes], content-derived but no address a store can be
         ;; held to). Its count must lie inside the slab, as before. A kernel keyword (kind 3) is one only in the
         ;; allocation class its constructors give it, size_to_class(24 + count): an IR node shares its CID (ir.vs)
         ;; and is imaged by identity (tier 4).
         (wasm/set! tk (_val_kind child_block))
         (wasm/when (wasm/= tk 3)
           (wasm/set! slen (wasm/i32-load (wasm/+ child_block 16) :memory data))
           (wasm/when (wasm/>u (wasm/+ 24 slen) asize) (wasm/set! tk 0))
           (wasm/when (wasm/not= (size_to_class (wasm/+ 24 slen)) (size_to_class asize)) (wasm/set! tk 0)))
         (wasm/when tk
           (wasm/set! slen (wasm/i32-load (wasm/+ child_block 16) :memory data))
           (wasm/when (wasm/<=u slen (wasm/- (wasm/- (wasm/* (wasm/memory-size) 65536)
                                               child_block)
                                          24))
             (_val_canon_sha child_block tk slen dst)
             (wasm/return (_seq_flat_bits child_block tk))))
         ;; Tier 4 tail — block_off + explicit zero pad.
         (wasm/i32-store (wasm/+ dst 16) child_block :memory data)
         (wasm/memory-fill (wasm/+ dst 20) 0 12 :memory data)
         (wasm/global-get EXTCID_F_IDENT)))

     ;; _seq_tier1_bits(c, asize) — the seal-equality bits a slot takes for a sealed ExtCID-headed child c (tier 1): the
     ;; child's own (gathered by its seal), and by its kind: a vector ROOT adds XREP (`=` crosses to the list of its
     ;; items, which seals apart); a MAP root (a set's too) adds nothing — unless it carries the SORTED bit or a metadata
     ;; word (@ROOT_META_OFF: a sorted map's comparator box, a record's or deftype's type box — `=` reads the kind
     ;; there, outside the seal), which add IDENT; a vector or HAMT NODE adds nothing (structure: its bits are its
     ;; slots'); any other kind (a list root or node — every element held by reference in a slot, A3's list ruling — an
     ;; rb / wbt tree, a transient, an instance) adds IDENT.
     (wasm/defn- _seq_tier1_bits [c asize]
       (wasm/let [b :- :i32 (wasm/bit-and (wasm/i32-load (wasm/+ c (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                         (wasm/global-get EXTCID_F_SEQ_ALL))
               tag :- :i32 (read_block_type_tag c)
               lo :- :i64 (wasm/i64-load c :memory data)]
         (wasm/when (wasm/= tag (wasm/global-get T_VEC))
           (wasm/when (wasm/= lo (wasm/global-get VEC_ROOT_CID_LO))
             (wasm/return (wasm/bit-or b (wasm/global-get EXTCID_F_XREP))))
           (wasm/return b))
         (wasm/when (wasm/bit-or (wasm/= tag (wasm/global-get T_HAMT_NODE_BITMAP))
                                 (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION)))
           (wasm/return b))
         (wasm/when (wasm/= tag (wasm/global-get T_MAP))
           (wasm/when (wasm/>=u asize (wasm/+ (wasm/global-get ROOT_META_OFF) 4))   ;; the meta word lies in the allocation
             (wasm/when (wasm/= lo (wasm/global-get MAP_ROOT_CID_LO))
               (wasm/when (wasm/zero? (wasm/bit-and (wasm/i32-load8-u (wasm/+ c (wasm/global-get ROOT_FLAGS_OFF)) :memory data)
                                                    2))
                 (wasm/when (wasm/zero? (wasm/i32-load (wasm/+ c (wasm/global-get ROOT_META_OFF)) :memory data))
                   (wasm/return b))))))
         (wasm/bit-or b (wasm/global-get EXTCID_F_IDENT))))

     ;; _seq_tier2_bits(c, hi, span) — the bits a slot takes for a scalar imaged inline (tier 2; _tier2_span's span):
     ;; every number but INT32 is ALIAS (span 8 / 16: a FLOAT64 — unmarked, a program DOUBLE or a program LONG — or a
     ;; LONG); a double that is NaN or ±0.0 (a FLOAT64 unmarked or a program DOUBLE, its value @+16) is DBL as well,
     ;; read by its bits: magnitude 0, or past the infinities. NIL, the BOOLs and INT32 add nothing.
     (wasm/defn- _seq_tier2_bits [c :- :i32 hi :- :i64 span :- :i32]
       (wasm/let [m :- :i64 0N]
         (wasm/when (wasm/<u span 8) (wasm/return 0))
         (wasm/when (wasm/= span 8)
           (wasm/when (wasm/bit-or (wasm/= hi (wasm/global-get EVE_FLOAT64_CID_HI)) (wasm/= hi (wasm/global-get EVE_UPA2_DBL_HI)))
             (wasm/set! m (wasm/bit-and (wasm/i64-load (wasm/+ c 16) :memory data) 9223372036854775807N))
             (wasm/when (wasm/bit-or (wasm/= m 0N) (wasm/> m 9218868437227405312N))   ;; 0 · past 0x7FF0000000000000
               (wasm/return (wasm/bit-or (wasm/global-get EXTCID_F_DBL) (wasm/global-get EXTCID_F_ALIAS))))))
         (wasm/global-get EXTCID_F_ALIAS)))

     ;; _seq_flat_bits(c, kind) — the bits a slot takes for a value imaged by the SHA of its canonical bytes (tiers 3 /
     ;; 3b; _val_kind's kind): a string adds nothing; of the flat kinds a BigInt, a BigDecimal, a Ratio and a keyword
     ;; FORM 'keyw' are ALIAS (an `=` value with another encoding: a Long, another scale, the program keyword 'kwlf'),
     ;; a program keyword and a char add nothing; a kernel keyword (kind 3) is ALIAS (`=` to the program keyword
     ;; 'kwlf' of its name, which images apart — MD-1).
     (wasm/defn- _seq_flat_bits [c kind]
       (wasm/let [tk :- :i32 0]
         (wasm/when (wasm/= kind 3) (wasm/return (wasm/global-get EXTCID_F_ALIAS)))
         (wasm/when (wasm/not= kind 2) (wasm/return 0))
         (wasm/set! tk (wasm/i32-load c :memory data))
         (wasm/when (wasm/bit-or (wasm/bit-or (wasm/= tk 0x6b657977) (wasm/= tk 0x6269676e))
                                 (wasm/bit-or (wasm/= tk 0x62646563) (wasm/= tk 0x7261746f)))
           (wasm/return (wasm/global-get EXTCID_F_ALIAS)))
         0))

     ;; _slot_bits_store(slot, b) — a slot's seal-equality bits: b into its FLAGS, every other bit kept (the slot's head
     ;; is outside every image, so its parent's seal does not move).
     (wasm/defn- _slot_bits_store {:return :none} [slot b]
       (wasm/i32-store (wasm/+ slot (wasm/global-get EXTCID_FLAGS_OFF))
                    (wasm/bit-or (wasm/bit-and (wasm/i32-load (wasm/+ slot (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                               (wasm/bit-xor (wasm/global-get EXTCID_F_SEQ_ALL) -1))
                                 b)
                    :memory data))

     ;; eve_vec_node_cap(node) — the child slots a T_VEC node's allocation
     ;; holds at stride EXTCID_CORE: 32 for the full node, fewer for an
     ;; exact-size tail leaf (VEC_NODE_CHILDREN_OFF + EXTCID_CORE·n bytes
     ;; rounded to its class; vec.vs alloc_vec_leaf) — the slots that fit
     ;; before the stream record (_vec_rec). An allocation too small for one
     ;; slot is a nominal size (a class-15 coalescing page records 1): 32.
     (wasm/defn eve_vec_node_cap [node]
       (wasm/let [asize :- :i32 (eve_block_alloc_size node)
               n :- :i32 0]
         (wasm/when (wasm/<u asize (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF) (wasm/global-get EXTCID_CORE)))
           (wasm/return 32))
         (wasm/set! n (wasm/div-u (wasm/- asize (wasm/global-get VEC_NODE_CHILDREN_OFF)) (wasm/global-get EXTCID_CORE)))
         (wasm/if (wasm/<u n 32) n 32)))

     ;; ============================================================
     ;; EVE-FORM SERIALIZER over a value-block (the marshaling step
     ;; set.vs's *_val entry points use). This
     ;; is the kernel `serialize_value` + `serialize_key_content`: given
     ;; a kernel VALUE-BLOCK offset ([type_cid:16][payload…]) or an
     ;; ExtCID-headed collection block, produce eve's serial wire form
     ;; (eve's serializeValue — [0xEE 0xDB][tag][payload]), the
     ;; byte form the set/map data slots store and compare.
     ;;
     ;; Split as SIZE + WRITE (the string_canonical_span two-step, not
     ;; a packed i64: lengths here can exceed what a span packs next to
     ;; a fresh-block alloc): callers size, alloc, then write. Both
     ;; dispatch identically; write assumes dst capacity ≥ the sized
     ;; length. No seal, no scratch inside — the caller owns (and
     ;; frees) the destination block, hm_get_off's staging discipline.
     ;;
     ;; Dispatch mirrors _slot_image's tiers: the STRUCTURAL
     ;; HEADER PROBE picks out ExtCID-headed (collection/node) blocks —
     ;; serialize_value emits their EXTCID_CORE-byte core verbatim (eve's
     ;; encodeRefExtCID at the v3 width: a reference is the core) — then
     ;; full-CID scalar dispatch, then the string-shaped family by the
     ;; single-word _LO discriminant string.vs established.
     ;;
     ;; DIVERGENCES (scalar scope — the element kinds the set reader
     ;; handles are int32 + string):
     ;;   - FLOAT64 blocks always emit TAG_FLOAT64 (eve's tagged
     ;;     Number-object arm). A PLAIN host number that happens to
     ;;     be integral serializes as TAG_INT32 in eve; a kernel writer
     ;;     that boxes an integral f64 therefore hashes differently
     ;;     from its int. No kernel set/map writer boxes integral f64s,
     ;;     so there is no integral-fold arm.
     ;;   - LONG emits TAG_INT32 when the i64 payload fits (LE prefix
     ;;     bytes ARE the int32 form), else refuses -2 (eve has no
     ;;     lossless big-integer tag; TAG_FLOAT64 would silently round).
     ;;   - STRING_ROPE refuses -2 (non-contiguous; there is no
     ;;     string_flatten — see string_canonical_span).
     ;;   - serialize_key_content refuses ExtCID-headed blocks with -3:
     ;;     the recursive content walk (eve's _serializeCollContent
     ;;     — sorted-entry byte images) is not implemented, so
     ;;     collection elements are not supported (see set.vs header).
     ;; Sentinels: -2 unsupported value kind, -3 collection key-content;
     ;; negatives from allocators pass through the CALLERS, never minted
     ;; here (these two fns allocate nothing).
     ;; ============================================================
     (wasm/global EVE_SER_MAGIC0     0xEE)
     (wasm/global EVE_SER_MAGIC1     0xDB)
     (wasm/global EVE_SER_TAG_FALSE  0x01)
     (wasm/global EVE_SER_TAG_TRUE   0x02)
     (wasm/global EVE_SER_TAG_INT32  0x03)
     (wasm/global EVE_SER_TAG_FLOAT64 0x04)
     (wasm/global EVE_SER_TAG_STR_SHORT 0x05)
     (wasm/global EVE_SER_TAG_STR_LONG  0x06)

     ;; The tier-1 structural header probe, factored. TRUE iff the block
     ;; carries a live v3 own header — a collection block (A0 ruling Q1: no
     ;; scalar block carries one): alloc size ≥ 288 (the smallest class that
     ;; holds the EXTCID_OWN-byte header, so the reads are in-bounds) ∧
     ;; _hdr_live (INNER_OFFSET self-reference, VERSION 3 at
     ;; EXTCID_VERSION_OFF, FLAGS.ACTIVE) — _slot_image tier 1's exact test.
     ;; A v2 header (VERSION 2 at byte 32) answers 0: no v3 reader accepts it.
     (wasm/defn- eve_ser_is_extcid_headed [val_off]
       (wasm/let [asize :- :i32 (eve_block_alloc_size val_off)]
         (wasm/when (wasm/<u asize 288) (wasm/return 0))
         (wasm/return (_hdr_live val_off))
         (wasm/unreachable)))

     ;; i64 fits-int32 probe with no signed-i64 comparisons: wrap to
     ;; i32, sign-extend back, equal iff the value round-trips.
     (wasm/defn- eve_ser_long_fits_i32 [val_off]
       (wasm/let [v :- :i64 (wasm/i64-load (wasm/+ val_off 16) :memory data)]
         (wasm/return (wasm/= (wasm/i64-extend-i32-s (wasm/i32-wrap-i64 v)) v))
         (wasm/unreachable)))

     (wasm/defn serialize_value_size {:return :i32} [val_off]
       (wasm/let [cid_lo :- :i64 (wasm/i64-load val_off :memory data)
               cid_hi :- :i64 (wasm/i64-load (wasm/+ val_off 8) :memory data)
               slen   :- :i32 0]
         (wasm/when (eve_ser_is_extcid_headed val_off) (wasm/return (wasm/global-get EXTCID_CORE)))
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get NIL_VALUE_CID_LO))
                        (wasm/= cid_hi (wasm/global-get NIL_VALUE_CID_HI)))
           (wasm/return 0))
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get BOOL_FALSE_CID_LO))
                        (wasm/= cid_hi (wasm/global-get BOOL_FALSE_CID_HI)))
           (wasm/return 3))
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get BOOL_TRUE_CID_LO))
                        (wasm/= cid_hi (wasm/global-get BOOL_TRUE_CID_HI)))
           (wasm/return 3))
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get INT32_TYPE_CID_LO))
                        (wasm/= cid_hi (wasm/global-get INT32_TYPE_CID_HI)))
           (wasm/return 7))
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get EVE_FLOAT64_CID_LO))
                        (wasm/= cid_hi (wasm/global-get EVE_FLOAT64_CID_HI)))
           (wasm/return 11))
         ;; wasm/when + return chain (the fn's own idiom), NOT a two-arm
         ;; wasm/if of returns: the transpiler types a diverging if by its
         ;; arms' operand type, so a statement-position (wasm/if … (wasm/return
         ;; 7) (wasm/return -2)) emits (if (result i32) …) inside the []-
         ;; typed when branch and wat2wasm rejects the stitched module
         ;; (measured).
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get EVE_LONG_CID_LO))
                        (wasm/= cid_hi (wasm/global-get EVE_LONG_CID_HI)))
           (wasm/when (eve_ser_long_fits_i32 val_off)
             (wasm/return 7))
           (wasm/return -2))
         ;; String-shaped family (leaf layout: len i32 @16, payload
         ;; @24; keyword/symbol payloads INCLUDE their canonical lead
         ;; byte, exactly the bytes eve's string form carries).
         (wasm/when (wasm/bit-or
                   (wasm/= cid_lo (wasm/global-get STRING_LEAF_CID_LO))
                   (wasm/bit-or
                     (wasm/= cid_lo (wasm/global-get KEYWORD_CID_LO))
                     (wasm/= cid_lo (wasm/global-get SYMBOL_CID_LO))))
           (wasm/set! slen (wasm/i32-load (wasm/+ val_off
                                         (wasm/global-get STRING_LEN_OFF))
                                    :memory data))
           (wasm/when (wasm/<=u slen 255)
             (wasm/return (wasm/+ 4 slen)))
           (wasm/return (wasm/+ 7 slen)))
         (wasm/return -2)
         (wasm/unreachable)))

     ;; serialize_value_write — same dispatch, emits the form at
     ;; dst_off (raw bytes, caller-owned scratch). Returns the length
     ;; written, or the same negative sentinels as _size. Every payload
     ;; is a straight byte copy from the value block — the block's LE
     ;; payload bytes ARE the serial form's LE payload bytes, so no
     ;; float/int re-encoding happens anywhere here.
     (wasm/defn serialize_value_write {:return :i32} [val_off dst_off]
       (wasm/let [cid_lo :- :i64 (wasm/i64-load val_off :memory data)
               cid_hi :- :i64 (wasm/i64-load (wasm/+ val_off 8) :memory data)
               slen   :- :i32 0]
         (wasm/when (eve_ser_is_extcid_headed val_off)
           (wasm/memory-copy dst_off val_off (wasm/global-get EXTCID_CORE) :memory data)
           (wasm/return (wasm/global-get EXTCID_CORE)))
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get NIL_VALUE_CID_LO))
                        (wasm/= cid_hi (wasm/global-get NIL_VALUE_CID_HI)))
           (wasm/return 0))
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get BOOL_FALSE_CID_LO))
                        (wasm/= cid_hi (wasm/global-get BOOL_FALSE_CID_HI)))
           (wasm/i32-store8 dst_off (wasm/global-get EVE_SER_MAGIC0) :memory data)
           (wasm/i32-store8 (wasm/+ dst_off 1) (wasm/global-get EVE_SER_MAGIC1)
                         :memory data)
           (wasm/i32-store8 (wasm/+ dst_off 2) (wasm/global-get EVE_SER_TAG_FALSE)
                         :memory data)
           (wasm/return 3))
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get BOOL_TRUE_CID_LO))
                        (wasm/= cid_hi (wasm/global-get BOOL_TRUE_CID_HI)))
           (wasm/i32-store8 dst_off (wasm/global-get EVE_SER_MAGIC0) :memory data)
           (wasm/i32-store8 (wasm/+ dst_off 1) (wasm/global-get EVE_SER_MAGIC1)
                         :memory data)
           (wasm/i32-store8 (wasm/+ dst_off 2) (wasm/global-get EVE_SER_TAG_TRUE)
                         :memory data)
           (wasm/return 3))
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get INT32_TYPE_CID_LO))
                        (wasm/= cid_hi (wasm/global-get INT32_TYPE_CID_HI)))
           (wasm/i32-store8 dst_off (wasm/global-get EVE_SER_MAGIC0) :memory data)
           (wasm/i32-store8 (wasm/+ dst_off 1) (wasm/global-get EVE_SER_MAGIC1)
                         :memory data)
           (wasm/i32-store8 (wasm/+ dst_off 2) (wasm/global-get EVE_SER_TAG_INT32)
                         :memory data)
           (wasm/memory-copy (wasm/+ dst_off 3) (wasm/+ val_off 16) 4 :memory data)
           (wasm/return 7))
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get EVE_FLOAT64_CID_LO))
                        (wasm/= cid_hi (wasm/global-get EVE_FLOAT64_CID_HI)))
           (wasm/i32-store8 dst_off (wasm/global-get EVE_SER_MAGIC0) :memory data)
           (wasm/i32-store8 (wasm/+ dst_off 1) (wasm/global-get EVE_SER_MAGIC1)
                         :memory data)
           (wasm/i32-store8 (wasm/+ dst_off 2) (wasm/global-get EVE_SER_TAG_FLOAT64)
                         :memory data)
           (wasm/memory-copy (wasm/+ dst_off 3) (wasm/+ val_off 16) 8 :memory data)
           (wasm/return 11))
         (wasm/when (wasm/and (wasm/= cid_lo (wasm/global-get EVE_LONG_CID_LO))
                        (wasm/= cid_hi (wasm/global-get EVE_LONG_CID_HI)))
           (wasm/when (wasm/zero? (eve_ser_long_fits_i32 val_off))
             (wasm/return -2))
           ;; LE i64's low 4 bytes are exactly the int32 image.
           (wasm/i32-store8 dst_off (wasm/global-get EVE_SER_MAGIC0) :memory data)
           (wasm/i32-store8 (wasm/+ dst_off 1) (wasm/global-get EVE_SER_MAGIC1)
                         :memory data)
           (wasm/i32-store8 (wasm/+ dst_off 2) (wasm/global-get EVE_SER_TAG_INT32)
                         :memory data)
           (wasm/memory-copy (wasm/+ dst_off 3) (wasm/+ val_off 16) 4 :memory data)
           (wasm/return 7))
         (wasm/when (wasm/bit-or
                   (wasm/= cid_lo (wasm/global-get STRING_LEAF_CID_LO))
                   (wasm/bit-or
                     (wasm/= cid_lo (wasm/global-get KEYWORD_CID_LO))
                     (wasm/= cid_lo (wasm/global-get SYMBOL_CID_LO))))
           (wasm/set! slen (wasm/i32-load (wasm/+ val_off
                                         (wasm/global-get STRING_LEN_OFF))
                                    :memory data))
           (wasm/i32-store8 dst_off (wasm/global-get EVE_SER_MAGIC0) :memory data)
           (wasm/i32-store8 (wasm/+ dst_off 1) (wasm/global-get EVE_SER_MAGIC1)
                         :memory data)
           (wasm/if (wasm/<=u slen 255)
             (wasm/do
               (wasm/i32-store8 (wasm/+ dst_off 2)
                             (wasm/global-get EVE_SER_TAG_STR_SHORT)
                             :memory data)
               (wasm/i32-store8 (wasm/+ dst_off 3) slen :memory data)
               (wasm/memory-copy (wasm/+ dst_off 4)
                              (wasm/+ val_off (wasm/global-get STRING_BYTES_OFF))
                              slen :memory data)
               (wasm/return (wasm/+ 4 slen)))
             (wasm/do
               (wasm/i32-store8 (wasm/+ dst_off 2)
                             (wasm/global-get EVE_SER_TAG_STR_LONG)
                             :memory data)
               (wasm/i32-store (wasm/+ dst_off 3) slen :memory data)
               (wasm/memory-copy (wasm/+ dst_off 7)
                              (wasm/+ val_off (wasm/global-get STRING_BYTES_OFF))
                              slen :memory data)
               (wasm/return (wasm/+ 7 slen)))))
         (wasm/return -2)
         (wasm/unreachable)))

     ;; serialize_key_content_* — eve's serializeKeyContent:
     ;; identical to serialize_value for every non-Ref value (scalars
     ;; and strings are already content-based), and CONTENT-recursive
     ;; for collections — which is not implemented, so an
     ;; ExtCID-headed block refuses -3 here rather than emit the
     ;; offset-based ExtCID (which would make structurally equal
     ;; collections at different offsets hash apart — the exact bug
     ;; serializeKeyContent exists to prevent).
     (wasm/defn serialize_key_content_size {:return :i32} [val_off]
       (wasm/when (eve_ser_is_extcid_headed val_off) (wasm/return -3))
       (wasm/return (serialize_value_size val_off))
       (wasm/unreachable))

     (wasm/defn serialize_key_content_write {:return :i32} [val_off dst_off]
       (wasm/when (eve_ser_is_extcid_headed val_off) (wasm/return -3))
       (wasm/return (serialize_value_write val_off dst_off))
       (wasm/unreachable))

     ;; ============================================================
     ;; `=` BY SEAL, AND THE KERNEL'S STRUCTURAL `=` (MD-1, 2026-10-19)
     ;;
     ;; eve_seal_eq is the one place a seal decides `=`: the program runtime's compiled `=` (program_runtime.vs $eqv_m),
     ;; and runtime.vs runtime_val_eq ask it, and walk when it answers -1. eve_val_eq is the
     ;; kernel's structural `=`, the walk the latter takes.
     ;; ============================================================

;; _seq_root_kind(x) → 1 a vector root · 2 a HAMT map or set root · 0 any other block or value (a list — its nodes
     ;; hold their values by reference or as copies — an rb / wbt tree, a scalar, an offset outside the slab): the roots
     ;; whose seals are canonical (MD-0's gate).
     (wasm/defn- _seq_root_kind [x]
       (wasm/let [tag :- :i32 0
               lo :- :i64 0N]
         (wasm/when (wasm/<u x (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         ;; every byte read below, by eve_seal_eq and _att_differ — a map root's meta word the last — lies in the memory
         (wasm/when (wasm/>u (wasm/+ x (wasm/+ (wasm/global-get ROOT_META_OFF) 4)) (wasm/* (wasm/memory-size) 65536))
           (wasm/return 0))
         (wasm/set! tag (read_block_type_tag x))
         (wasm/set! lo (wasm/i64-load x :memory data))
         (wasm/when (wasm/= tag (wasm/global-get T_VEC))
           (wasm/return (wasm/= lo (wasm/global-get VEC_ROOT_CID_LO))))
         (wasm/when (wasm/= tag (wasm/global-get T_MAP))
           (wasm/when (wasm/= lo (wasm/global-get MAP_ROOT_CID_LO)) (wasm/return 2)))
         0))

     ;; _att_differ(a, b) → 1 iff either side is a collection root carrying ATTESTED in its own FLAGS (a record, attest.vs)
     ;; and the two differ in the ATTESTED bit or in the attested band (EXTCID_ATTEST_SIZE bytes at EXTCID_ATTEST_OFF):
     ;; two records equal in their entries but attested apart — two equal texts written in two epochs — are two
     ;; messages (IMPL-PLAN.md §2.4 H), in every `=` mode (A0 ruling 2026-10-23 on A2's item 4). Interior nodes, roots and
     ;; scalars are never ATTESTED (G, H): for them this is 0.
     (wasm/defn- _att_differ [a b]
       (wasm/let [fa :- :i32 0
               fb :- :i32 0]
         (wasm/when (_seq_root_kind a)
           (wasm/set! fa (wasm/bit-and (wasm/i32-load (wasm/+ a (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                       (wasm/global-get EXTCID_F_ATTESTED))))
         (wasm/when (_seq_root_kind b)
           (wasm/set! fb (wasm/bit-and (wasm/i32-load (wasm/+ b (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                       (wasm/global-get EXTCID_F_ATTESTED))))
         (wasm/when (wasm/zero? (wasm/bit-or fa fb)) (wasm/return 0))
         (wasm/when (wasm/not= fa fb) (wasm/return 1))
         (wasm/return (wasm/zero? (bytes_equal (wasm/+ a (wasm/global-get EXTCID_ATTEST_OFF))
                                               (wasm/+ b (wasm/global-get EXTCID_ATTEST_OFF))
                                               (wasm/global-get EXTCID_ATTEST_SIZE))))
         (wasm/unreachable)))

     ;; eve_seal_eq(a, b, neg) → 1 · 0 · -1 (MD-1 C1 / C2 / C4): `=` of two collection roots decided by their seals, or
     ;; -1 when the seals do not decide it and the caller walks.
     ;;   - FIRST, two sides attested apart (_att_differ: either carries ATTESTED and the bit or the attested band
     ;;     differs) → 0, in both neg modes: two records are two messages (§2.4 H).
     ;;   - Both a VECTOR root, or both a MAP root (_seq_root_kind) — two kinds apart, or anything else, -1.
     ;;   - Two maps whose knc-flag-set bits differ → 0: a set and the map with the same entries share a SHA (the flag
     ;;     lies outside the seal; Clojure's `(= #{1} {1 1})` is false). Asked BEFORE any SHA.
     ;;   - A map carrying the SORTED bit or a metadata word (a sorted map's comparator box, a record's or deftype's type
     ;;     box) → -1: sorted collections are never seal-decided, and `=` reads a record's kind outside the seal.
     ;;   - Either SHA zero (a block no seal has run over) → -1.
     ;;   - DBL or IDENT beneath either (FLAGS, EXTCID_F_SEQ_POS) → -1. Then equal SHAs → 1: sound up to SHA-256
     ;;     collision resistance (D-MD-1).
     ;;   - neg 0 (the language's own namespaces, whose `=` equates 1 and 1.0) → -1. Any seal-equality bit beneath
     ;;     either (EXTCID_F_SEQ_ALL) → -1. Else unequal SHAs → 0: sound by canonical form (MD-0's gate) — every value
     ;;     whose `=` crosses an encoding is under a bit.
     (wasm/defn eve_seal_eq [a b neg]
       (wasm/let [ka :- :i32 (_seq_root_kind a)
               bits :- :i32 0]
         (wasm/when (_att_differ a b) (wasm/return 0))
         (wasm/when (wasm/zero? ka) (wasm/return -1))
         (wasm/when (wasm/not= ka (_seq_root_kind b)) (wasm/return -1))
         (wasm/when (wasm/= ka 2)
           (wasm/when (wasm/bit-and (wasm/bit-xor (wasm/i32-load8-u (wasm/+ a (wasm/global-get ROOT_FLAGS_OFF)) :memory data)
                                                  (wasm/i32-load8-u (wasm/+ b (wasm/global-get ROOT_FLAGS_OFF)) :memory data))
                                    1)
             (wasm/return 0))
           (wasm/when (wasm/bit-and (wasm/bit-or (wasm/i32-load8-u (wasm/+ a (wasm/global-get ROOT_FLAGS_OFF)) :memory data)
                                                 (wasm/i32-load8-u (wasm/+ b (wasm/global-get ROOT_FLAGS_OFF)) :memory data))
                                    2)
             (wasm/return -1))
           (wasm/when (wasm/bit-or (wasm/i32-load (wasm/+ a (wasm/global-get ROOT_META_OFF)) :memory data)
                                   (wasm/i32-load (wasm/+ b (wasm/global-get ROOT_META_OFF)) :memory data))
             (wasm/return -1)))
         ;; P5: `=` is a crossing — a pending root is sealed here, once (coll_seal_pending), so `=` stays seal-decided;
         ;; one THE SEAL MISS leaves pending reads zero below: the walk decides, and its reads fault the child in
         (coll_seal_pending a)
         (coll_seal_pending b)
         (wasm/when (_sha32_zero a) (wasm/return -1))
         (wasm/when (_sha32_zero b) (wasm/return -1))
         (wasm/set! bits (wasm/bit-or (wasm/i32-load (wasm/+ a (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                      (wasm/i32-load (wasm/+ b (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)))
         (wasm/when (wasm/bit-and bits (wasm/global-get EXTCID_F_SEQ_POS)) (wasm/return -1))
         (wasm/when (_sha32_eqx (wasm/+ a (wasm/global-get EXTCID_SHA_OFF))
                                (wasm/+ b (wasm/global-get EXTCID_SHA_OFF)) 0N)
           (wasm/return 1))
         (wasm/when (wasm/zero? neg) (wasm/return -1))
         (wasm/when (wasm/bit-and bits (wasm/global-get EXTCID_F_SEQ_ALL)) (wasm/return -1))
         0))

     ;; _veq_kind(x) → 1 sequential (a vector root, a list root) · 2 map (a HAMT root without knc-flag-set, an rb sorted
     ;; map root) · 3 set (a HAMT root with it, an rb sorted set root) · 0 anything else (a value compared by its image)
     (wasm/defn- _veq_kind [x]
       (wasm/let [tag :- :i32 0
               lo :- :i64 0N]
         (wasm/when (wasm/<u x (wasm/global-get HEADER_SIZE)) (wasm/return 0))
         (wasm/when (wasm/>u (wasm/+ x (wasm/+ (wasm/global-get ROOT_META_OFF) 4)) (wasm/* (wasm/memory-size) 65536))
           (wasm/return 0))
         (wasm/set! tag (read_block_type_tag x))
         (wasm/set! lo (wasm/i64-load x :memory data))
         (wasm/when (wasm/= tag (wasm/global-get T_VEC)) (wasm/return (wasm/= lo (wasm/global-get VEC_ROOT_CID_LO))))
         (wasm/when (wasm/= tag (wasm/global-get T_LIST)) (wasm/return (wasm/= lo (wasm/global-get LIST_ROOT_CID_LO))))
         (wasm/when (wasm/= tag (wasm/global-get T_MAP))
           (wasm/when (wasm/= lo (wasm/global-get MAP_ROOT_CID_LO))
             (wasm/return (wasm/if (wasm/bit-and (wasm/i32-load8-u (wasm/+ x (wasm/global-get ROOT_FLAGS_OFF)) :memory data) 1)
                            3 2)))
           (wasm/return 0))
         (wasm/when (wasm/= lo (wasm/global-get SORTED_MAP_CID_LO))
           (wasm/when (wasm/= tag (wasm/global-get t-rb-root)) (wasm/return 2))
           (wasm/when (wasm/= tag (wasm/global-get t-rb-set-root)) (wasm/return 3)))
         0))

     ;; _veq_seq_count(x) — a sequential's count (a vector root's, a list root's)
     (wasm/defn- _veq_seq_count [x]
       (wasm/if (wasm/= (read_block_type_tag x) (wasm/global-get T_VEC)) (vec_count x) (list_count x)))

;; _veq_vec_elem(v, i) → element i of the vector root v: the block its slot references (every element is a block)
     (wasm/defn- _veq_vec_elem [v i]
       (wasm/let [loc :- :i64 (vec_locate v (vec_count v) 0 i)]
         (eve_slot_child (vec_slot_addr (wasm/i32-wrap-i64 (wasm/shr-u loc 32))
                                        (wasm/bit-and (wasm/shr-u (wasm/i32-wrap-i64 loc) 8) 255)))))

;; _veq_list_elem(node) → a list node's value as a block: list.vs holds every value by reference (A3, A0's Q1 ruling),
     ;; and list_node_val_off answers the block itself.
     (wasm/defn- _veq_list_elem [node]
       (list_node_val_off node))

;; _veq_elem(x, y) — two elements (_veq_vec_elem / _veq_list_elem), two blocks: by eve_val_eq.
     (wasm/defn- _veq_elem [x y]
       (eve_val_eq x y))

     ;; _veq_seq(a, b) — two sequentials: one count, then element by element in order (a vector by index, a list by its
     ;; node chain), each pair by _veq_elem.
     (wasm/defn- _veq_seq [a b]
       (wasm/let [n :- :i32 (_veq_seq_count a)
               i :- :i32 0
               va :- :i32 (wasm/= (read_block_type_tag a) (wasm/global-get T_VEC))
               vb :- :i32 (wasm/= (read_block_type_tag b) (wasm/global-get T_VEC))
               la :- :i32 0
               lb :- :i32 0
               x :- :i32 0
               y :- :i32 0]
         (wasm/when (wasm/not= n (_veq_seq_count b)) (wasm/return 0))
         (wasm/when (wasm/zero? va) (wasm/set! la (list_head_off a)))
         (wasm/when (wasm/zero? vb) (wasm/set! lb (list_head_off b)))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i n))
             (wasm/if va
               (wasm/set! x (_veq_vec_elem a i))
               (wasm/do (wasm/set! x (_veq_list_elem la)) (wasm/set! la (list_node_next la))))
             (wasm/if vb
               (wasm/set! y (_veq_vec_elem b i))
               (wasm/do (wasm/set! y (_veq_list_elem lb)) (wasm/set! lb (list_node_next lb))))
             (wasm/when (wasm/zero? (_veq_elem x y)) (wasm/return 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         1))

;; _veq_ref(v) → the child block an EXTCID_CORE-byte value names (VERSION 3, ACTIVE, INNER_OFFSET set), else 0
     (wasm/defn- _veq_ref [v]
       (wasm/let [f :- :i32 (wasm/i32-load (wasm/+ v (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)]
         (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ v (wasm/global-get EXTCID_VERSION_OFF)) :memory data)
                               (wasm/global-get EXTCID_VERSION))
           (wasm/return 0))
         (wasm/when (wasm/zero? (wasm/bit-and f (wasm/global-get EXTCID_F_ACTIVE))) (wasm/return 0))
         (wasm/when (wasm/zero? (wasm/i32-load (wasm/+ v (wasm/global-get EXTCID_INNER_OFF)) :memory data))
           (wasm/return 0))
         (eve_slot_child v)))

     ;; _veq_vbytes(va, la, vb, lb) — two stored map values: two EXTCID_CORE-byte references by their blocks
     ;; (eve_val_eq), any other pair by its bytes
     (wasm/defn- _veq_vbytes [va la vb lb]
       (wasm/let [x :- :i32 0
               y :- :i32 0]
         (wasm/when (wasm/bit-and (wasm/= la (wasm/global-get EXTCID_CORE))
                                  (wasm/= lb (wasm/global-get EXTCID_CORE)))
           (wasm/set! x (_veq_ref va))
           (wasm/set! y (_veq_ref vb))
           (wasm/when (wasm/bit-and (wasm/not= x 0) (wasm/not= y 0))
             (wasm/return (eve_val_eq x y))))
         (wasm/when (wasm/not= la lb) (wasm/return 0))
         (bytes_equal va vb la)))

     ;; _veq_entry(b, kh, kp, kl, vp, vl, set, out) — one entry of a (its key's 16-B hash at kh, 0 when a is an rb tree;
     ;; its key bytes; its stored value) found in b by its key bytes — a HAMT by hm_get (the hash computed into out+8
     ;; when a had none), an rb tree by rb_get — and, for a map, its value equal to b's. out: 24 B, the lookups' answer.
     (wasm/defn- _veq_entry [b kh kp kl vp vl set out]
       (wasm/let [found :- :i32 0]
         (wasm/if (wasm/= (read_block_type_tag b) (wasm/global-get T_MAP))
           (wasm/do
             (wasm/when (wasm/zero? kh)
               (xxh3_128 kp kl (wasm/+ out 8))
               (wasm/set! kh (wasm/+ out 8)))
             (wasm/set! found (hm_get b kh kp kl out)))
           (wasm/set! found (rb_get b kp kl out)))
         (wasm/when (wasm/zero? found) (wasm/return 0))
         (wasm/when set (wasm/return 1))
         (_veq_vbytes vp vl (wasm/i32-load out :memory data) (wasm/i32-load (wasm/+ out 4) :memory data))))

     ;; _veq_kv(b, kh, kv, set, out) → the cursor past the [klen][key][vlen][value] entry at kv, or 0 when it is not in b
     (wasm/defn- _veq_kv [b kh kv set out]
       (wasm/let [kl :- :i32 (wasm/i32-load kv :memory data)
               vp :- :i32 0
               vl :- :i32 0]
         (wasm/set! vp (wasm/+ kv (wasm/+ 4 kl)))
         (wasm/set! vl (wasm/i32-load vp :memory data))
         (wasm/when (wasm/zero? (_veq_entry b kh (wasm/+ kv 4) kl (wasm/+ vp 4) vl set out)) (wasm/return 0))
         (wasm/+ vp (wasm/+ 4 vl))))

     ;; _veq_hnode(node, b, set, out) — every entry under the HAMT node found in b (_veq_entry): a collision bucket's
     ;; entries under its one hash, a bitmap node's inline entries under theirs, then its children
     (wasm/defn- _veq_hnode [node b set out]
       (wasm/let [n :- :i32 0
               i :- :i32 0
               cc :- :i32 0
               kv :- :i32 0
               c :- :i32 0]
         (wasm/when (wasm/= (read_block_type_tag node) (wasm/global-get T_HAMT_NODE_COLLISION))
           (wasm/set! n (wasm/i32-load8-u (wasm/+ node (wasm/global-get HAMTK_COLL_COUNT_OFF)) :memory data))
           (wasm/set! kv (wasm/+ node (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))
           (wasm/block d
             (wasm/loop l
               (wasm/br-if d (wasm/>=u i n))
               (wasm/set! kv (_veq_kv b (wasm/+ node (wasm/global-get HAMTK_COLL_HASH_OFF)) kv set out))
               (wasm/when (wasm/zero? kv) (wasm/return 0))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br l)))
           (wasm/return 1))
         (wasm/set! cc (popcount32 (read_node_bm node)))
         (wasm/set! n (popcount32 (read_data_bm node)))
         (wasm/set! kv (kv_start node cc n))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i n))
             (wasm/set! kv (_veq_kv b (read_key_hash_off node cc i) kv set out))
             (wasm/when (wasm/zero? kv) (wasm/return 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (wasm/set! i 0)
         (wasm/block d2
           (wasm/loop l2
             (wasm/br-if d2 (wasm/>=u i cc))
             (wasm/set! c (read_child_off node i))
             (wasm/when c
               (wasm/when (wasm/zero? (_veq_hnode c b set out)) (wasm/return 0)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l2)))
         1))

     ;; _veq_rnode(node, b, set, out) — every entry of the rb subtree found in b (_veq_entry), in key order
     (wasm/defn- _veq_rnode [node b set out]
       (wasm/when (wasm/zero? node) (wasm/return 1))
       (wasm/when (wasm/zero? (_veq_rnode (node_left node) b set out)) (wasm/return 0))
       (wasm/when (node_has_value node)
         (wasm/when (wasm/zero? (_veq_entry b 0 (node_key_off node) (node_key_len node)
                                            (node_val_off node) (node_val_len node) set out))
           (wasm/return 0)))
       (_veq_rnode (node_right node) b set out))

     ;; _veq_map(a, b, set) — two maps (two sets: set 1, keys only): one count, then every entry of a in b
     (wasm/defn- _veq_map [a b set]
       (wasm/let [ha :- :i32 (wasm/= (read_block_type_tag a) (wasm/global-get T_MAP))
               n :- :i32 0
               out :- :i32 0
               r :- :i32 1
               c :- :i32 0]
         (wasm/set! n (wasm/if ha (hm_count a) (rb_count a)))
         (wasm/when (wasm/not= n (wasm/if (wasm/= (read_block_type_tag b) (wasm/global-get T_MAP)) (hm_count b) (rb_count b)))
           (wasm/return 0))
         (wasm/when (wasm/zero? n) (wasm/return 1))
         (wasm/set! out (alloc_block 3))   ;; 32 B: the lookups' (val_off, val_len) and a computed key hash; freed below
         (wasm/when (wasm/< out 0) (wasm/unreachable))
         (wasm/if ha
           (wasm/do (wasm/set! c (read_root_child a))
                    (wasm/when c (wasm/set! r (_veq_hnode c b set out))))
           (wasm/set! r (_veq_rnode (rb_root_node a) b set out)))
         (wasm/drop (free_block_off out))
         r))

     ;; _veq_scalar(a, b) — two values that are not collections, by their 32-B images (_slot_image: the seal's own view
     ;; of a value — content for a scalar, a string, a keyword; identity for a tier-4 value), except two doubles (a
     ;; FLOAT64, unmarked or a program DOUBLE) when either is NaN or ±0.0 (DBL): by value — NaN equals nothing, 0.0
     ;; equals -0.0.
     (wasm/defn- _veq_scalar [a b]
       (wasm/let [t :- :i32 (alloc_block (size_to_class (wasm/* 2 (wasm/global-get EXTCID_CORE))))   ;; two images; freed below
               u :- :i32 0
               ba :- :i32 0
               bb :- :i32 0
               r :- :i32 0]
         (wasm/when (wasm/< t 0) (wasm/unreachable))
         (wasm/set! u (wasm/+ t (wasm/global-get EXTCID_CORE)))
         (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
         (wasm/set! ba (_slot_image t a))
         (wasm/set! bb (_slot_image u b))
         ;; THE SEAL MISS: an image without its digest equals nothing — the child is faulted in (this walk's other reads
         ;; fault the same way) and both are read again
         (wasm/when (wasm/global-get ThreadUnsafe_EVE_SER_MISS)
           (wasm/drop (free_block_off t))
           (wasm/drop (_ser_miss_serve))
           (wasm/return (_veq_scalar a b)))
         (wasm/if (wasm/bit-and (wasm/bit-or ba bb) (wasm/global-get EXTCID_F_DBL))
           ;; (nested: a and b are read as FLOAT64 boxes only once both images say they are)
           (wasm/if (wasm/bit-and (_veq_dbl_p t) (_veq_dbl_p u))
             (wasm/set! r (wasm/= (wasm/f64-load (wasm/+ a 16) :memory data)
                                  (wasm/f64-load (wasm/+ b 16) :memory data)))
             (wasm/set! r 0))
           (wasm/set! r (_sha32_eqx (wasm/+ t (wasm/global-get EXTCID_SHA_OFF)) (wasm/+ u (wasm/global-get EXTCID_SHA_OFF)) 0N)))
         (wasm/drop (free_block_off t))
         r))

;; _veq_dbl_p(s) → 1 iff the image at s + EXTCID_SHA_OFF is a double's (tier 2: the FLOAT64 CID, unmarked or a
     ;; program DOUBLE)
     (wasm/defn- _veq_dbl_p [s]
       (wasm/let [m :- :i32 (wasm/+ s (wasm/global-get EXTCID_SHA_OFF))]
         (wasm/when (wasm/not= (wasm/i64-load m :memory data) (wasm/global-get EVE_FLOAT64_CID_LO)) (wasm/return 0))
         (wasm/bit-or (wasm/= (wasm/i64-load (wasm/+ m 8) :memory data) (wasm/global-get EVE_FLOAT64_CID_HI))
                      (wasm/= (wasm/i64-load (wasm/+ m 8) :memory data) (wasm/global-get EVE_UPA2_DBL_HI)))))

     ;; eve_val_eq(a, b) → 1 · 0 (MD-1 C4; H5): the kernel's structural `=`, what runtime.vs
     ;; runtime_val_eq answer. Identity; the seals when they decide (eve_seal_eq, its negative path on: the kernel's
     ;; values compare by their images below, so unequal seals over no seal-equality bit are unequal content); else by
     ;; kind (_veq_kind): sequential against sequential (a vector, a list) item by item; map against map, set against
     ;; set (a HAMT, an rb tree) entry by entry; two kinds apart 0 — a set is never a map; a value by its image
     ;; (_veq_scalar). First of all, two records attested apart are unequal (_att_differ). A type-tag mismatch is never an answer on its own (H5: `(= [1 2] '(1 2))`, a hash map and a sorted
     ;; map with the same entries, were false here).
     (wasm/defn eve_val_eq [a b]
       (wasm/let [r :- :i32 0
               ka :- :i32 0]
         (wasm/when (wasm/= a b) (wasm/return 1))
         ;; two records attested apart are two messages, whatever their entries (_att_differ, §2.4 H)
         (wasm/when (_att_differ a b) (wasm/return 0))
         (wasm/set! r (eve_seal_eq a b 1))
         (wasm/when (wasm/>= r 0) (wasm/return r))
         (wasm/set! ka (_veq_kind a))
         (wasm/when (wasm/not= ka (_veq_kind b)) (wasm/return 0))
         (wasm/when (wasm/= ka 1) (wasm/return (_veq_seq a b)))
         (wasm/when (wasm/= ka 2) (wasm/return (_veq_map a b 0)))
         (wasm/when (wasm/= ka 3) (wasm/return (_veq_map a b 1)))
         (_veq_scalar a b)))

     ;; ============================================================
     ;; Exports — the public surface is the (wasm/defn …) set above.
     ;; ============================================================
   ])
