;; vec.vs — Bagwell-style persistent vector, ExtCID v3 (aegis/docs/extcid-v3/FORMAT.md; every width and header offset
;; below is a name from extcid.vs, invariant A).
;;
;; Block layout (every block: the 256-B own header, the type tag at 256, the body from 257 — invariant C):
;;
;;   off   0..15    placeholder type-CID (VEC_*_CID_LO/HI) — the own header's type-CID (invariant B), read by
;;                  compile.vs (compile_is_list_form), reader.vs and kernel core.vs at off 0..7 to tell a vector.
;;   off  16..63    the rest of the core (§2.1): INNER_OFFSET = the block's own offset @16, VERSION 3 @22,
;;                  FLAGS @24 (ACTIVE; the seal-equality bits), the SHA-256 @32..63 (seal_block)
;;   off  64..255   zero: a vector node or root is never EXT (invariant G); its stream state is not here (K)
;;   off 256        type-tag = T_VEC (0x12)
;;   off 257..      payload
;;
;; A SLOT is a child's 64-byte core (§2.1), written whole by eve.vs slot_store: page-CID @0, the child's offset @16,
;; VERSION 3 @22, FLAGS @24, the child's 32-B image @32. Slots sit at stride EXTCID_CORE; nothing of a vector writer
;; touches a slot's byte +64 (invariant D). An element is ALWAYS a block the slot names — an integer a box_i32 block,
;; a keyword an interned keyword block, every scalar its kernel block (invariant J, R9); a slot never holds a value.
;;
;; Root payload (144 B → root total 401 B → class 7 = 576 B):
;;   off 257..260   count    i32
;;   off 261..264   shift    i32 (tree depth, 0 for tail-only vecs)
;;   off 265..268   tail_len i32 (0..32)
;;   off 269..272   pad (VEC_PAD_OFF): 0, written by every root builder — no owner stamp (Act 5 Phase 1: the owner is the
;;                  descriptor's, tally.vs THE TRANSIENT OWNER PROTOCOL)
;;   off 273..336   tail slot   (VEC_TAIL_OFF, EXTCID_CORE B)
;;   off 337..400   trie slot   (VEC_TRIE_OFF, EXTCID_CORE B)
;;   (past the sealed payload, inside the same class-7 block:)
;;   off 404..407   metadata slot (VEC_META_OFF; 0 = none)
;;   off 408..411   LINEAR-OWNER MARKER (VEC_META_OFF + 4): 1 = every node under this
;;                  root was made by vec_conj_lin from an empty root (so the
;;                  linear conj may free what a deeper adoption's push_tail
;;                  clones away); 0 on every other root. Outside the seal, so
;;                  it never shows in a digest; written 0 by every root builder.
;;
;; Interior / leaf node payload (2056 B → full node total 2313 B → class 12 = 3,200 B):
;;   off 257..260   flags (zero: every node is strict — see VEC_NODE_FLAGS_OFF)
;;   off 261..264   pad (zero)
;;   off 265..      cap × child slot (cap ≤ 32, stride EXTCID_CORE; 32 × 64 = 2048 B)
;;   off 265 + cap × EXTCID_CORE   the stream record (eve.vs vec_leaf_hash / vec_leaf_state_copy, invariant K),
;;                  inside the allocation and outside every digest; vec.vs never writes there.
;; A tail leaf of n slots is allocated size_to_class(265 + n × EXTCID_CORE): class 7 (n ≤ 4), 8 (≤ 8), 9 (≤ 12),
;; 10 (≤ 20), 11 (≤ 28), 12 (≤ 32); cap = eve_vec_node_cap = min(32, (alloc size − 265) / 64). Every class size is a
;; multiple of 64, so 55 B lie past the last slot in classes 7..11 and 887 B in class 12 — the record's room.
;;
;; Block-building pattern (as in list.vs; vec keeps the
;; VEC_*_CID_LO/HI placeholders described above):
;;   - Each new block is sealed via seal_block (eve.vs) before any
;;     parent references it.
;;   - Parent → child slots are written whole by slot_store, the child's image at slot+EXTCID_SHA_OFF (eager seal).

(ns vs.kernel.wasm.vec {:vs/lang true})

(def body
  '[
     ;; Placeholder type-CID constants — KEPT (unlike list.vs which
     ;; dropped them) because compile.vs's `compile_is_list_form` and
     ;; reader.vs's `reader_walk_fn_sugar` discriminate vec form-tree
     ;; blocks from atoms via `i64-load(block) == VEC_ROOT_CID_LO`.
     ;; While that dispatch reads off 0..7 rather than the type-tag at
     ;; off 256, vec blocks must carry these placeholders at off 0..7
     ;; / 8..15 (the ExtCID's page-CID slot, otherwise zero in our
     ;; single-slab kernel).
     (wasm/global VEC_ROOT_CID_LO :- :i64 6148914691236517205N)    ;; 0x5555...
     (wasm/global VEC_ROOT_CID_HI :- :i64 7378697629483820646N)    ;; 0x6666...
     (wasm/global VEC_NODE_CID_LO :- :i64 8608480567731124087N)    ;; 0x7777...
     (wasm/global VEC_NODE_CID_HI :- :i64 -8608480567731124088N)   ;; 0x8888...

     ;; Root field offsets (the body starts at 257, after the own header and the tag — invariant C). The tail and
     ;; trie slots are one EXTCID_CORE apart; the fields after them are derived from that width.
     (wasm/global VEC_COUNT_OFF      257)
     (wasm/global VEC_SHIFT_OFF      261)
     (wasm/global VEC_TAIL_LEN_OFF   265)
     (wasm/global VEC_PAD_OFF        269)   ;; root pad: 0 (no owner stamp; the owner protocol is the descriptor's, tally.vs)
     (wasm/global VEC_TAIL_OFF       273)   ;; the tail slot, EXTCID_CORE B
     (wasm/global VEC_TRIE_OFF       337)   ;; the trie slot = VEC_TAIL_OFF + EXTCID_CORE
     (wasm/global VEC_ROOT_PAYLOAD   144)   ;; count(4)+shift(4)+tail_len(4)+owner(4)+tail slot+trie slot (2 x EXTCID_CORE)
     (wasm/global VEC_ROOT_SIZE      401)   ;; 257 + VEC_ROOT_PAYLOAD → class 7 (576 B)
     ;; the root's METADATA slot (UP1 A5): past the sealed payload (257..400), inside the class-7 block — hamt.vs
     ;; ROOT_META_OFF's contract (0 = none, written 0 by every fresh root)
     (wasm/global VEC_META_OFF       404)
     ;; the root HASH-WORD cache (Merkle Phase 3b, re-homed to the v3
     ;; layout by the re-composition): the cached int32 `hash` result +
     ;; its validity byte, past the linear-owner marker, still inside the
     ;; class-7 block and OUTSIDE the sealed payload — a cache write never
     ;; perturbs the root SHA. Every fresh root writes both 0
     ;; (init_vec_root_block); program_runtime hash_raw consults and stores
     ;; them; a transient vec is retagged (0x1B) and never consults or stores,
     ;; and vec_unmark_transient zeroes both again on publication.
     (wasm/global VEC_HASH_OFF 412)
     (wasm/global VEC_HASH_FLAG_OFF 416)

     ;; -- per-instance current-thread-id (P1-6 owner guard) --------------
     ;; wasm globals are per instance = per thread (ks.vs KS_ON_G
     ;; precedent). 0 = main / unset: single-threaded runs keep owner
     ;; 0 == current 0 and behave exactly as before. The threading host
     ;; sets each worker instance's copy via vec_set_current_thread_id
     ;; (worker ids must be >= 1).
     (wasm/global VEC_CURRENT_THREAD_ID {:mut :i32} 0)

     ;; vec_set_current_thread_id(tid) -> tid: publish this instance's
     ;; thread id (the threading host calls it once per worker instance).
     (wasm/defn vec_set_current_thread_id {:export true :return :i32} [tid]
       (wasm/global-set VEC_CURRENT_THREAD_ID tid)
       tid)

     ;; Interior / leaf node field offsets.
     (wasm/global VEC_NODE_FLAGS_OFF    257)
     (wasm/global VEC_NODE_CHILDREN_OFF 265)
     (wasm/global VEC_NODE_PAYLOAD     2056)   ;; flags(4)+pad(4)+32 slots x EXTCID_CORE
     (wasm/global VEC_NODE_SIZE        2313)   ;; 257 + VEC_NODE_PAYLOAD → class 12 (3,200 B)

     ;; init_vec_root_block — initialize a freshly-allocated root
     ;; block: ExtCID inline header + the placeholder VEC_ROOT_CID at
     ;; off 0..15 (overwriting the page-CID slot for backward dispatch
     ;; compat) + type-tag T_VEC at off 256.
     (wasm/defn- init_vec_root_block {:return :none} [block]
       (init_block_extcid block)
       ;; Overwrite page-CID slot with the placeholder type-CID so
       ;; compile.vs's `compile_is_list_form` (i64-load at off 0)
       ;; continues to dispatch correctly.
       (wasm/i64-store (wasm/+ block 0) (wasm/global-get VEC_ROOT_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8) (wasm/global-get VEC_ROOT_CID_HI) :memory data)
       (write_block_type_tag block (wasm/global-get T_VEC))
       (wasm/i32-store (wasm/+ block (wasm/global-get VEC_META_OFF)) 0 :memory data)
       ;; the linear-owner marker (VEC_META_OFF + 4, +408): the builder initialises every field it owns (rule 12) --
       ;; the class-7 block this root reuses holds whatever its last tenant left there
       (wasm/i32-store (wasm/+ block (wasm/+ (wasm/global-get VEC_META_OFF) 4)) 0 :memory data)
       (wasm/i32-store (wasm/+ block (wasm/global-get VEC_HASH_OFF)) 0 :memory data)
       (wasm/i32-store8 (wasm/+ block (wasm/global-get VEC_HASH_FLAG_OFF)) 0 :memory data))

     (wasm/defn- alloc_vec_root []
       (wasm/let [block :- :i32 (alloc_block (size_to_class (wasm/+ (wasm/global-get VEC_META_OFF) 8)))]   ;; class 7
         (wasm/when (wasm/< block 0) (wasm/return block))
         (init_vec_root_block block)
         block))

     (wasm/defn vec_create []
       (wasm/let [root :- :i32 (alloc_vec_root)]
         (wasm/when (wasm/< root 0) (wasm/return root))
         (wasm/i32-store (wasm/+ root (wasm/global-get VEC_COUNT_OFF))
                      0 :memory data)
         (wasm/i32-store (wasm/+ root (wasm/global-get VEC_SHIFT_OFF))
                      0 :memory data)
         (wasm/i32-store (wasm/+ root (wasm/global-get VEC_TAIL_LEN_OFF))
                      0 :memory data)
         (wasm/i32-store (wasm/+ root (wasm/global-get VEC_PAD_OFF)) 0 :memory data)   ;; the pad (rule 12: every hashed field set)
         (wasm/memory-fill (wasm/+ root (wasm/global-get VEC_TAIL_OFF))
                        0 (wasm/global-get EXTCID_CORE) :memory data)
         (wasm/memory-fill (wasm/+ root (wasm/global-get VEC_TRIE_OFF))
                        0 (wasm/global-get EXTCID_CORE) :memory data)
         ;; the empty root's seal is a constant: the SHA-256 of its seal image (FORMAT.md §2.6: [T_VEC 0x12] ++ 16
         ;; zero bytes ++ the two empty slots' 32-B images = 0x12 ++ 80 zero bytes) = efb6f210…3efe8ca2, written at
         ;; EXTCID_SHA_OFF instead of re-hashed per vector (measured: 2 of 20 timed profile samples were this seal).
         ;; kernel_v3_vec.py VEC checks it against seal_block over the same bytes.
         (wasm/i64-store (wasm/+ root (wasm/global-get EXTCID_SHA_OFF)) 5465209922959619823N :memory data)
         (wasm/i64-store (wasm/+ root (wasm/+ (wasm/global-get EXTCID_SHA_OFF) 8)) 4499978558219657268N :memory data)
         (wasm/i64-store (wasm/+ root (wasm/+ (wasm/global-get EXTCID_SHA_OFF) 16)) 552748415366804442N :memory data)
         (wasm/i64-store (wasm/+ root (wasm/+ (wasm/global-get EXTCID_SHA_OFF) 24)) -6733727798659446396N :memory data)
         root))

     (wasm/defn vec_count [root]
       (wasm/i32-load (wasm/+ root (wasm/global-get VEC_COUNT_OFF)) :memory data))

     ;; ============================================================
     ;; vec_nth — tail-first indexed access.
     ;; ============================================================
     ;;
     ;; Interior / leaf node layout: the header block comment. For an INTERIOR the child slots name the next-level
     ;; node; for a LEAF they name the element's block. vec_nth doesn't distinguish — both get copied through
     ;; `memory.copy EXTCID_CORE` and the caller resolves the returned slot.

     ;; vec_read_extcid_block_off — the block a slot at `extcid_base` names (INNER_OFFSET).
     ;; Same trick as hamt.vs/read_child_off; cross-slab resolution
     ;; (invariant D fetch-on-miss) is not handled here.
     (wasm/defn- vec_read_extcid_block_off [extcid_base]
       (eve_slot_child extcid_base))

     ;; Every node is STRICT: children are left-packed by radix, so child i of a node at shift sh holds elements
     ;; [i·2^sh, (i+1)·2^sh). (An RRB relaxed node — a cumulative-size table at slot+48 — was only ever an older
     ;; kernel's slice / concat product; MD-1 made vec_slice and vec_concat build the strict trie, and a v3 reader
     ;; refuses a v2 page (FORMAT.md §2.3), so no relaxed node reaches a v3 slab, and a v3 slot has no byte past
     ;; its SHA for a size table. The relaxed readers and writers are deleted.)

     ;; vec_slot_addr — address of child slot i of `node`.
     (wasm/defn- vec_slot_addr [node i]
       (wasm/+ node
            (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                 (wasm/* i (wasm/global-get EXTCID_CORE)))))

     ;; vec_slot_child — block offset of child i of `node`.
     (wasm/defn- vec_slot_child [node i]
       (vec_read_extcid_block_off (vec_slot_addr node i)))

     ;; vec_nth — returns 0 on success (out_off populated with the
     ;; EXTCID_CORE-byte slot of the indexed element), -1 on index out of
     ;; bounds.
     ;;
     ;; Signature:
     ;;   vec_nth(root, index, out_off) → 0 | -1
     ;;
     ;; The copied ExtCID is the element-value's ExtCID. Callers that
     ;; want the element's bytes resolve via sio.parseExtCIDAddr (or
     ;; equivalent slab lookup) on the returned ExtCID.
     ;; vec_nth_slot(root, index) → the address of element index's slot in its leaf (the tail or a trie leaf), 0 out of
     ;; range. perf-1brc 2026-10-25: vec_nth and vec_nth_off read the slot where it is — vec_nth_off staged a copy of it
     ;; per element read (an allocation and a free every `nth`: 12 allocator events a row of the vanilla 1BRC fold).
     (wasm/defn vec_nth_slot [root index]
       (wasm/let [cnt :- :i32 (vec_count root)]
         (wasm/when (wasm/< index 0)    (wasm/return 0))
         (wasm/when (wasm/>= index cnt) (wasm/return 0))

         (wasm/let [tail_len   :- :i32
                   (wasm/i32-load (wasm/+ root (wasm/global-get VEC_TAIL_LEN_OFF))
                               :memory data)
                 tail_start :- :i32 (wasm/- cnt tail_len)]
           ;; --- Tail case ---
           (wasm/when (wasm/>= index tail_start)
             (wasm/let [tail_block :- :i32
                       (vec_read_extcid_block_off
                         (wasm/+ root (wasm/global-get VEC_TAIL_OFF)))
                     tail_slot_idx :- :i32 (wasm/- index tail_start)
                     tail_slot_src :- :i32
                       (wasm/+ tail_block
                            (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                 (wasm/* tail_slot_idx (wasm/global-get EXTCID_CORE))))]
               (wasm/return tail_slot_src)))

           ;; --- Trie case: walk down to a leaf ---
           ;;
           ;; Plain radix indexing on `rem` (= index) the whole way down: every node is strict.
           (wasm/let [cursor :- :i32
                     (vec_read_extcid_block_off
                       (wasm/+ root (wasm/global-get VEC_TRIE_OFF)))
                   sh :- :i32
                     (wasm/i32-load (wasm/+ root (wasm/global-get VEC_SHIFT_OFF))
                                 :memory data)
                   rem :- :i32 index]
             (wasm/block done
               (wasm/loop step
                 ;; Leaf reached when shift hits zero.
                 (wasm/br-if done (wasm/zero? sh))
                 (wasm/let [child_idx :- :i32
                           (wasm/bit-and (wasm/shr-u rem sh) 31)
                         child_extcid :- :i32
                           (wasm/+ cursor
                                (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                     (wasm/* child_idx
                                          (wasm/global-get EXTCID_CORE))))]
                   (wasm/set! cursor (vec_read_extcid_block_off child_extcid)))
                 (wasm/set! sh (wasm/- sh 5))
                 (wasm/br step)))
             ;; At the leaf. Slot = rem & 31.
             (wasm/let [slot_idx :- :i32 (wasm/bit-and rem 31)
                     slot_src :- :i32
                       (wasm/+ cursor
                            (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                 (wasm/* slot_idx (wasm/global-get EXTCID_CORE))))]
               slot_src)))))

     (wasm/defn vec_nth [root index out_off]
       (wasm/let [slot :- :i32 (vec_nth_slot root index)]
         (wasm/when (wasm/zero? slot) (wasm/return -1))
         (wasm/memory-copy out_off slot (wasm/global-get EXTCID_CORE) :memory data)
         0))

     ;; ============================================================
     ;; vec_nth_off — value-return ABI reader:
     ;; the resolve-to-offset pathfinder.
     ;; ============================================================
     ;;
     ;;   vec_nth_off(root, index) → elt_off | NIL_off
     ;;
     ;; THE resolve-to-offset PATTERN (the same shape hm_get_off follows;
     ;; list_first_off reads its head node's inline value in place, list.vs):
     ;;
     ;;   1. Alloc a kernel-internal scratch buffer big enough for the
     ;;      raw kernel reader's out-form. For vec that's one slot,
     ;;      EXTCID_CORE B → class 4 (64 B). On alloc failure, fall through to the
     ;;      NIL block (we can't even stage the read).
     ;;   2. Run the EXISTING private/internal kernel reader into that
     ;;      buffer (vec_nth stages the element's slot there).
     ;;      A miss (vec_nth returns -1, out of bounds) → NIL block.
     ;;   3. RESOLVE the staged ExtCID → a slab block OFFSET via the
     ;;      existing private resolver (vec_read_extcid_block_off reads
     ;;      the inner-offset i32 at
     ;;      ExtCID off 16). That offset IS the element value block —
     ;;      return it. No copy, no scratch leak past the wrapper.
     ;;
     ;; This composes two private fns: the raw
     ;; reader (vec_nth) stages the ExtCID; the resolver
     ;; (vec_read_extcid_block_off) turns that ExtCID into a
     ;; block offset. The thin wrapper just bridges the kernel's
     ;; out-buffer/ExtCID ABI to the runtime convention (offset in →
     ;; offset out). The same three steps fan out to every reader: swap
     ;; the raw reader (list_first / hm_get) and its matching ExtCID
     ;; resolver (read_extcid_block_off / hamt read_child_off).
     ;;
     ;; Every slot names a block (invariant J): the element's block is the slot's INNER_OFFSET, resolved directly.
     ;;
     ;; Round-trip-stable body shape: VOID-tail convention (let bindings
     ;; → void `wasm/when` sentinels each `(wasm/return …)` → terminal
     ;; `(wasm/unreachable)`), the same convention runtime.vs uses so the
     ;; WAT-text fixpoint holds.

     ;; vec_nth_nil — alloc a 16-B NIL value block (class 2), stamp the
     ;; NIL value-block CID at off 0 (empty payload, per the eve type system
     ;; singleton), return it. The miss return for vec_nth_off. On alloc
     ;; failure propagates the negative sentinel unchanged.
     (wasm/defn- vec_nth_nil []
       (wasm/let [nil_block :- :i32 (alloc_block 2)]
         (wasm/when (wasm/< nil_block 0) (wasm/return nil_block))
         (eve_nil_cid nil_block)
         (wasm/return nil_block)
         (wasm/unreachable)))

     (wasm/defn vec_nth_off [root index]
       (wasm/let [slot :- :i32 (vec_nth_slot root index)
               elt :- :i32 0]
         ;; Out of bounds → NIL.
         (wasm/when (wasm/zero? slot) (wasm/return (vec_nth_nil)))
         ;; the slot resolved where it lies (perf-1brc 2026-10-25: no staged copy — a page fault throws from here with
         ;; nothing to release)
         (wasm/set! elt (eve_slot_child slot))
         ;; A resolution of 0 names no block: the slot held the nil element — the NIL block, never the raw 0 (MD-3 F2)
         (wasm/when (wasm/zero? elt) (wasm/return (vec_nth_nil)))
         (wasm/return elt)
         (wasm/unreachable)))

     ;; ============================================================
     ;; vec_conj — tail-append + tail-spill.
     ;; ============================================================
     ;;
     ;; Three cases, Bagwell convention:
     ;;
     ;;   A. cnt == 0                  — no tail leaf yet. Alloc one,
     ;;                                  write val at slot 0, set
     ;;                                  cnt=1 / tail_len=1 / shift=0
     ;;                                  (trie still nil).
     ;;
     ;;   B. tail_len < 32             — tail leaf has room. Clone the
     ;;                                  tail, write val at slot
     ;;                                  tail_len, bump cnt + tail_len.
     ;;                                  Trie + shift unchanged.
     ;;
     ;;   C. tail_len == 32            — tail is full. Push it into the
     ;;                                  trie, start a fresh one-slot
     ;;                                  tail with val at slot 0. This
     ;;                                  has three sub-cases tracked by
     ;;                                  the capacity check below:
     ;;                                    C1. trie empty (cnt == 32)
     ;;                                        → new trie is the old
     ;;                                          tail leaf itself;
     ;;                                          shift stays 0.
     ;;                                    C2. trie fits at current
     ;;                                        depth → copy-on-write
     ;;                                        walk via push_tail.
     ;;                                    C3. trie overflow → grow
     ;;                                        tree: new root = 2-slot
     ;;                                        interior over
     ;;                                        old_root + new_path(tail),
     ;;                                        shift += 5.

     ;; A parent's slot for a child is written whole by eve.vs slot_store(slot, child) (FORMAT.md §2.1).

     ;; init_vec_node_block — ExtCID + placeholder VEC_NODE_CID at
     ;; off 0..15 + T_VEC type-tag for vec interior/leaf nodes.
     (wasm/defn- init_vec_node_block {:return :none} [block]
       (init_block_extcid block)
       (wasm/i64-store (wasm/+ block 0) (wasm/global-get VEC_NODE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8) (wasm/global-get VEC_NODE_CID_HI) :memory data)
       (write_block_type_tag block (wasm/global-get T_VEC)))

     ;; Allocate a fresh vec interior/leaf node: the class of VEC_NODE_SIZE (12, 3,200 B; 256 own header + 1 tag
     ;; + 4 flags + 4 pad + 32 slots × EXTCID_CORE, the stream record's room past them). All children initialised
     ;; empty (zero slots — the builder's init, rule 12); caller must seal before any parent references it.
     (wasm/defn- alloc_vec_node []
       (wasm/let [block :- :i32 (alloc_block (size_to_class (wasm/global-get VEC_NODE_SIZE)))]
         (wasm/when (wasm/< block 0) (wasm/return block))
         (init_vec_node_block block)
         ;; Zero flags + pad + all 32 slots (off 257 .. 257 + VEC_NODE_PAYLOAD); the record past them is eve.vs's.
         (wasm/memory-fill (wasm/+ block (wasm/global-get VEC_NODE_FLAGS_OFF))
                        0 (wasm/global-get VEC_NODE_PAYLOAD) :memory data)
         block))

     ;; alloc_vec_leaf(n) — a TAIL leaf sized for n slots:
     ;; 265 + n·EXTCID_CORE bytes rounded up to its class (4, 8, 12, 20, 28 slots for classes 7..11; 29..32 take the
     ;; full class-12 node). (MEASURED at v2 with full-size leaves: 264 full 10,240-B leaves per emitted form,
     ;; 41 of its pages, most under vectors of a few elements.) Every slot
     ;; the allocation holds is initialised empty (builder init, rule 12);
     ;; slots past the allocation do not exist — eve_vec_node_cap bounds
     ;; every walker, and a node's digest covers its occupied slots only
     ;; (eve.vs vec_leaf_hash), so the allocation size never shows in it. A tail leaf reaches
     ;; the trie only when full, so trie nodes stay full-size.
     (wasm/defn- alloc_vec_leaf [n]
       (wasm/let [block :- :i32 (alloc_block (size_to_class (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                                               (wasm/* n (wasm/global-get EXTCID_CORE)))))]
         (wasm/when (wasm/< block 0) (wasm/return block))
         (init_vec_node_block block)
         (wasm/memory-fill (wasm/+ block (wasm/global-get VEC_NODE_FLAGS_OFF))
                        0 (wasm/+ 8 (wasm/* (eve_vec_node_cap block) (wasm/global-get EXTCID_CORE))) :memory data)
         block))

     ;; Clone an existing vec node byte-for-byte through its last slot (265 + cap·EXTCID_CORE B, same class — the
     ;; source's stream record past the slots is not copied: eve.vs vec_leaf_state_copy is its copier). Caller MUST
     ;; seal_block on the clone after mutation before any parent references it (the clone carries the source's SHA
     ;; at EXTCID_SHA_OFF until reseal).
     (wasm/defn- clone_vec_node [src]
       (wasm/let [cap :- :i32 (eve_vec_node_cap src)
               block :- :i32
                 (alloc_block (size_to_class (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                                     (wasm/* cap (wasm/global-get EXTCID_CORE)))))]
         (wasm/when (wasm/< block 0) (wasm/return block))
         (wasm/memory-copy block src (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                              (wasm/* cap (wasm/global-get EXTCID_CORE)))
                        :memory data)
         ;; Re-init the addressing region for the clone's own block_off
         ;; (placeholder type-CID at 0..15 stays as cloned; inner-off
         ;; at 16 needs to be the clone's offset, not the source's).
         (wasm/i32-store (wasm/+ block (wasm/global-get EXTCID_INNER_OFF)) block :memory data)
         block))

     ;; Write val_extcid (an EXTCID_CORE-byte slot) into leaf_off's slot_idx.
     (wasm/defn- vec_write_leaf_val {:return :none}
         [leaf slot_idx val_extcid_src]
       (wasm/memory-copy
         (wasm/+ leaf
              (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                   (wasm/* slot_idx (wasm/global-get EXTCID_CORE))))
         val_extcid_src
         (wasm/global-get EXTCID_CORE) :memory data))

     ;; Build a chain of 1-slot interior nodes from `shift` down to
     ;; 0, putting `leaf_off` at the bottom. Returns the chain's top
     ;; block. For shift=0, just returns the leaf (no wrapping).
     ;; Used by push_tail's grow-path + trie-overflow branch.
     (wasm/defn- new_path [shift leaf_off]
       (wasm/when (wasm/zero? shift) (wasm/return leaf_off))
       (wasm/let [child_off :- :i32 (new_path (wasm/- shift 5) leaf_off)]
         (wasm/when (wasm/< child_off 0) (wasm/return child_off))
         (wasm/let [node :- :i32 (alloc_vec_node)]
           (wasm/when (wasm/< node 0) (wasm/return node))
           (slot_store
             (wasm/+ node (wasm/global-get VEC_NODE_CHILDREN_OFF))
             child_off)
           (seal_block node (wasm/global-get VEC_NODE_PAYLOAD))
           node)))

     ;; Clone an interior (or create one if parent is 0), then at the
     ;; slot determined by cnt + shift either recurse down a new_path
     ;; (if that slot was empty) or recurse into a further push_tail.
     ;; Returns the new parent block offset.
     ;;
     ;; `cnt` is the count BEFORE the current conj (i.e. count of
     ;; elements that will be in the trie *after* the tail is
     ;; pushed, minus 1 so the last-leaf index computes correctly).
     (wasm/defn- push_tail [shift parent_off tail_off cnt]
       ;; A STRICT writer: `idx` is the radix computation `(cnt-1 >>> shift) & 31`; every node is strict.
       (wasm/let [idx :- :i32
                 (wasm/bit-and (wasm/shr-u (wasm/- cnt 1) shift) 31)
               new_parent :- :i32
                 (wasm/if (wasm/zero? parent_off)
                   (alloc_vec_node)
                   (clone_vec_node parent_off))]
         (wasm/when (wasm/< new_parent 0) (wasm/return new_parent))
         (wasm/if (wasm/= shift 5)
           ;; Bottom interior — child IS the tail leaf (caller pre-sealed).
           (wasm/do
             (slot_store
               (wasm/+ new_parent
                    (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                         (wasm/* idx (wasm/global-get EXTCID_CORE))))
               tail_off)
             (seal_block new_parent (wasm/global-get VEC_NODE_PAYLOAD))
             new_parent)
           ;; Higher interior — clone-and-recurse into child at idx.
           (wasm/let [child_slot :- :i32
                     (wasm/+ new_parent
                          (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                               (wasm/* idx (wasm/global-get EXTCID_CORE))))
                   child_block :- :i32
                     (vec_read_extcid_block_off child_slot)
                   new_child :- :i32
                     (wasm/if (wasm/zero? child_block)
                       (new_path (wasm/- shift 5) tail_off)
                       (push_tail (wasm/- shift 5) child_block
                                  tail_off cnt))]
             (wasm/when (wasm/< new_child 0) (wasm/return new_child))
             (slot_store child_slot new_child)
             (seal_block new_parent (wasm/global-get VEC_NODE_PAYLOAD))
             new_parent))))

     ;; Copy the root template + overwrite count, shift, tail_len,
     ;; tail ExtCID pointer, and trie ExtCID pointer. Factors out the
     ;; final "bake a new vec root" step shared by all three conj
     ;; branches.
     (wasm/defn- write_vec_root
         [cnt shift tail_len tail_block trie_block]
       (wasm/let [root :- :i32 (alloc_vec_root)]
         (wasm/when (wasm/< root 0) (wasm/return root))
         (wasm/i32-store (wasm/+ root (wasm/global-get VEC_COUNT_OFF))
                      cnt :memory data)
         (wasm/i32-store (wasm/+ root (wasm/global-get VEC_SHIFT_OFF))
                      shift :memory data)
         (wasm/i32-store (wasm/+ root (wasm/global-get VEC_TAIL_LEN_OFF))
                      tail_len :memory data)
         (wasm/i32-store (wasm/+ root (wasm/global-get VEC_PAD_OFF)) 0 :memory data)   ;; the pad (rule 12)
         ;; each slot written whole: slot_store for a child, zero for none (the builder's init, rule 12)
         (wasm/if tail_block
           (slot_store (wasm/+ root (wasm/global-get VEC_TAIL_OFF)) tail_block)
           (wasm/memory-fill (wasm/+ root (wasm/global-get VEC_TAIL_OFF)) 0 (wasm/global-get EXTCID_CORE) :memory data))
         (wasm/if trie_block
           (slot_store (wasm/+ root (wasm/global-get VEC_TRIE_OFF)) trie_block)
           (wasm/memory-fill (wasm/+ root (wasm/global-get VEC_TRIE_OFF)) 0 (wasm/global-get EXTCID_CORE) :memory data))
         (seal_block root (wasm/global-get VEC_ROOT_PAYLOAD))
         root))

     ;; ── THE CANONICAL RE-PACK (MD-1 unit 1, 2026-10-19) ─────────────────
     ;; A vector's seal must depend only on its elements (MD-0's gate, its
     ;; C3 / C6 rows): its one shape is the conj-built STRICT trie — every
     ;; leaf but the tail full, the last 1..32 elements in the tail, the
     ;; trie vec_strict_shift levels deep, no relaxed flag and no size
     ;; table. A cut whose left edge lands inside the trie (vec_slice) and
     ;; a join (vec_concat) would otherwise leave a non-strict trie.
     ;; vec_pack streams the elements
     ;; into that shape by source-leaf runs: a run that is exactly one whole
     ;; source leaf is SHARED (its digest is already the one the new leaf
     ;; would seal to), any other is copied — the element slots, each
     ;; an element's 64-B core with its image, never an element block. The
     ;; cost is the shape's: O(n / 32) slot writes when the runs fall on
     ;; the source's leaf grid (a join of a vector of 32·k, a cut at 32·k),
     ;; O(n) slot copies when they do not.
     ;; The stream is a VIRTUAL CONCATENATION of up to two sources: element
     ;; p < ca is a's element p, any other is b's element p - ca (b unused
     ;; when the stream never passes ca).

     ;; vec_loc_pack(leaf, off, lc) — vec_locate's answer: the leaf in the
     ;; high word, the index in it and its element count in the low.
     (wasm/defn- vec_loc_pack {:return :i64} [leaf off lc]
       (wasm/bit-or (wasm/shl (wasm/i64-extend-i32-u leaf) 32)
                    (wasm/i64-extend-i32-u (wasm/bit-or (wasm/shl off 8) lc))))

     ;; vec_locate(a, ca, b, p) → vec_loc_pack(leaf, off, lc): the source
     ;; leaf holding stream element p, p's index in it and the leaf's
     ;; element count — one strict descent.
     (wasm/defn- vec_locate {:return :i64} [a ca b p]
       (wasm/let [src :- :i32 a
               tl :- :i32 0
               tot :- :i32 0
               node :- :i32 0
               sh :- :i32 0
               i :- :i32 0
               prev :- :i32 0
               cc :- :i32 0]
         (wasm/when (wasm/>= p ca)
           (wasm/set! src b)
           (wasm/set! p (wasm/- p ca)))
         (wasm/set! tl (wasm/i32-load (wasm/+ src (wasm/global-get VEC_TAIL_LEN_OFF)) :memory data))
         (wasm/set! tot (wasm/- (vec_count src) tl))
         (wasm/when (wasm/>= p tot)
           (wasm/return (vec_loc_pack (vec_read_extcid_block_off (wasm/+ src (wasm/global-get VEC_TAIL_OFF)))
                                      (wasm/- p tot) tl)))
         (wasm/set! node (vec_read_extcid_block_off (wasm/+ src (wasm/global-get VEC_TRIE_OFF))))
         (wasm/set! sh (wasm/i32-load (wasm/+ src (wasm/global-get VEC_SHIFT_OFF)) :memory data))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/zero? sh))
             (wasm/set! i (wasm/bit-and (wasm/shr-u p sh) 31))
             (wasm/set! prev (wasm/shl i sh))
             (wasm/set! cc (vec_strict_child_cnt sh tot i))
             (wasm/set! p (wasm/- p prev))
             (wasm/set! tot cc)
             (wasm/set! node (vec_slot_child node i))
             (wasm/set! sh (wasm/- sh 5))
             (wasm/br l)))
         (vec_loc_pack node p tot)))

     ;; vec_copy_run(a, ca, b, p, dst, n) — the n element slots [p, p+n)
     ;; of the stream into consecutive slots from dst, one descent per
     ;; source leaf. A source leaf shorter than its parent's count says is a
     ;; corrupt vector: a trap, never a short copy.
     (wasm/defn- vec_copy_run {:return :none} [a ca b p dst n]
       (wasm/let [loc :- :i64 0N
               lo :- :i32 0
               off :- :i32 0
               run :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/<= n 0))
             (wasm/set! loc (vec_locate a ca b p))
             (wasm/set! lo (wasm/i32-wrap-i64 loc))
             (wasm/set! off (wasm/bit-and (wasm/shr-u lo 8) 255))
             (wasm/set! run (wasm/- (wasm/bit-and lo 255) off))
             (wasm/when (wasm/<= run 0) (wasm/unreachable))
             (wasm/when (wasm/> run n) (wasm/set! run n))
             (wasm/memory-copy dst (vec_slot_addr (wasm/i32-wrap-i64 (wasm/shr-u loc 32)) off)
                            (wasm/* run (wasm/global-get EXTCID_CORE)) :memory data)
             (wasm/set! dst (wasm/+ dst (wasm/* run (wasm/global-get EXTCID_CORE))))
             (wasm/set! p (wasm/+ p run))
             (wasm/set! n (wasm/- n run))
             (wasm/br l)))))

     ;; vec_strict_leaf(a, ca, b, p, n) — a leaf holding stream elements
     ;; [p, p+n): the source's own leaf when the run is exactly that whole
     ;; leaf (index 0, its count n, n slots occupied, its flags and pad
     ;; zero), else a fresh leaf sized for n (alloc_vec_leaf: the full
     ;; node for 32) with the run copied and its digest made.
     (wasm/defn- vec_strict_leaf [a ca b p n]
       (wasm/let [loc :- :i64 (vec_locate a ca b p)
               lo :- :i32 0
               lf :- :i32 0]
         (wasm/set! lo (wasm/i32-wrap-i64 loc))
         (wasm/set! lf (wasm/i32-wrap-i64 (wasm/shr-u loc 32)))
         (wasm/when (wasm/= lo n)   ;; index 0 and count n
           (wasm/when (wasm/= (vec_node_occupied lf) n)
             (wasm/when (wasm/= (wasm/i64-load (wasm/+ lf (wasm/global-get VEC_NODE_FLAGS_OFF)) :memory data) 0N)
               (wasm/return lf))))
         (wasm/set! lf (alloc_vec_leaf n))
         (wasm/when (wasm/< lf 0) (wasm/return lf))
         (vec_copy_run a ca b p (vec_slot_addr lf 0) n)
         (vec_leaf_hash lf 0 n)
         lf))

     ;; vec_build_strict(a, ca, b, p, sh, cnt) — the strict subtree at
     ;; shift sh holding stream elements [p, p+cnt): a leaf at shift 0,
     ;; else a fresh node whose children, packed from slot 0, hold 2^sh
     ;; elements each (the last the rest), sealed after its slots.
     (wasm/defn- vec_build_strict [a ca b p sh cnt]
       (wasm/let [node :- :i32 0
               per :- :i32 0
               i :- :i32 0
               c :- :i32 0
               child :- :i32 0]
         (wasm/when (wasm/zero? sh) (wasm/return (vec_strict_leaf a ca b p cnt)))
         (wasm/set! node (alloc_vec_node))
         (wasm/when (wasm/< node 0) (wasm/return node))
         (wasm/set! per (wasm/shl 1 sh))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/<= cnt 0))
             (wasm/set! c (wasm/if (wasm/< cnt per) cnt per))
             (wasm/set! child (vec_build_strict a ca b p (wasm/- sh 5) c))
             (wasm/when (wasm/< child 0) (wasm/return child))
             (slot_store (vec_slot_addr node i) child)
             (wasm/set! p (wasm/+ p c))
             (wasm/set! cnt (wasm/- cnt c))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (seal_block node (wasm/global-get VEC_NODE_PAYLOAD))
         node))

     ;; vec_strict_shift(t) — the shift of the strict trie of t elements (t
     ;; a positive multiple of 32): 0 for one leaf, else the least multiple
     ;; of 5 with t <= 32 << shift — vec_conj's C1 / C3 growth exactly.
     (wasm/defn- vec_strict_shift [t]
       (wasm/let [sh :- :i32 5]
         (wasm/when (wasm/<=u t 32) (wasm/return 0))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u sh 30))
             (wasm/br-if d (wasm/<=u t (wasm/shl 32 sh)))
             (wasm/set! sh (wasm/+ sh 5))
             (wasm/br l)))
         sh))

     ;; vec_pack(a, ca, b, p, k) — a fresh vector of stream elements
     ;; [p, p+k) in the strict shape: the tail its last ((k - 1) & 31) + 1
     ;; elements, the trie the rest.
     (wasm/defn- vec_pack [a ca b p k]
       (wasm/let [tl :- :i32 0
               t :- :i32 0
               sh :- :i32 0
               tail :- :i32 0
               trie :- :i32 0]
         (wasm/when (wasm/<= k 0) (wasm/return (vec_create)))
         (wasm/set! tl (wasm/+ (wasm/bit-and (wasm/- k 1) 31) 1))
         (wasm/set! t (wasm/- k tl))
         (wasm/set! tail (vec_strict_leaf a ca b (wasm/+ p t) tl))
         (wasm/when (wasm/< tail 0) (wasm/return tail))
         (wasm/when (wasm/zero? t) (wasm/return (write_vec_root k 0 tl tail 0)))
         (wasm/set! sh (vec_strict_shift t))
         (wasm/set! trie (vec_build_strict a ca b p sh t))
         (wasm/when (wasm/< trie 0) (wasm/return trie))
         (write_vec_root k sh tl tail trie)))

     ;; vec_nonstrict(trie, shift, tree_cnt) — 1 iff a root's trie is not in
     ;; the strict shape: a one-leaf trie (shift 0) that is not full. No v3
     ;; producer makes one (the tail spills only when full; slice and concat
     ;; re-pack), so its callers treat it as a corrupt vector.
     (wasm/defn- vec_nonstrict [trie shift tree_cnt]
       (wasm/when (wasm/zero? trie) (wasm/return 0))
       (wasm/when (wasm/zero? shift) (wasm/return (wasm/not= tree_cnt 32)))
       0)

     ;; ── vec_concat ────────────────────────────────────────────────────
     ;; vec_concat(ra, rb) — the vector of ra's elements then rb's, in the
     ;; strict shape (THE CANONICAL RE-PACK, above): ra's leaves are shared
     ;; whole, rb's too when ra's count is a multiple of 32. An empty side
     ;; answers the other root itself. (Before MD-1 it answered an RRB trie
     ;; that sealed apart from the equal conj-built vector — MD-0's gate,
     ;; its vec_concat rows.)
     (wasm/defn vec_concat [ra rb]
       (wasm/let [ca :- :i32 (vec_count ra)
               cb :- :i32 (vec_count rb)]
         (wasm/when (wasm/zero? ca) (wasm/return rb))
         (wasm/when (wasm/zero? cb) (wasm/return ra))
         (vec_pack ra ca rb 0 (wasm/+ ca cb))))

     ;; vec_conj — append val (an EXTCID_CORE-byte slot at val_extcid_off) to
     ;; the vector, return the new root. Returns -1 / negative sentinel
     ;; from alloc_block on out-of-memory.
     (wasm/defn vec_conj [root_off val_extcid_off]
       (wasm/let [cnt :- :i32 (vec_count root_off)
               tail_len :- :i32
                 (wasm/i32-load (wasm/+ root_off (wasm/global-get VEC_TAIL_LEN_OFF))
                             :memory data)
               shift :- :i32
                 (wasm/i32-load (wasm/+ root_off (wasm/global-get VEC_SHIFT_OFF))
                             :memory data)
               trie_block :- :i32
                 (vec_read_extcid_block_off
                   (wasm/+ root_off (wasm/global-get VEC_TRIE_OFF)))
               tail_block :- :i32
                 (vec_read_extcid_block_off
                   (wasm/+ root_off (wasm/global-get VEC_TAIL_OFF)))]

         ;; --- Case A: empty vec -------------------------------------
         ;; (exact-size tail leaves; a push hashes one slot —
         ;; eve.vs vec_leaf_hash.)
         (wasm/when (wasm/zero? cnt)
           (wasm/let [leaf :- :i32 (alloc_vec_leaf 1)]
             (wasm/when (wasm/< leaf 0) (wasm/return leaf))
             (vec_write_leaf_val leaf 0 val_extcid_off)
             (vec_leaf_hash leaf 0 1)
             (wasm/return (write_vec_root 1 0 1 leaf 0))))

         ;; --- Case B: tail has room --------------------------------
         ;; The new tail holds exactly the old tail's tail_len slots + 1
         ;; (the old leaf's bytes past tail_len — a shared slice leaf's —
         ;; are not carried) and the old leaf's kept digest stream
         ;; (eve.vs vec_leaf_state_copy: the record past the slots), which the new
         ;; slot extends.
         (wasm/when (wasm/<u tail_len 32)
           (wasm/let [cloned_tail :- :i32 (alloc_vec_leaf (wasm/+ tail_len 1))]
             (wasm/when (wasm/< cloned_tail 0) (wasm/return cloned_tail))
             (wasm/memory-copy (wasm/+ cloned_tail (wasm/global-get VEC_NODE_FLAGS_OFF))
                            (wasm/+ tail_block (wasm/global-get VEC_NODE_FLAGS_OFF))
                            (wasm/+ 8 (wasm/* tail_len (wasm/global-get EXTCID_CORE)))
                            :memory data)
             (vec_leaf_state_copy cloned_tail tail_block)
             (vec_write_leaf_val cloned_tail tail_len val_extcid_off)
             (vec_leaf_append_hash cloned_tail (wasm/+ tail_len 1))
             (wasm/return (write_vec_root (wasm/+ cnt 1) shift (wasm/+ tail_len 1)
                                        cloned_tail trie_block))))

         ;; --- Case C: tail full, push to trie -----------------------
         (wasm/let [new_tail :- :i32 (alloc_vec_leaf 1)]
           (wasm/when (wasm/< new_tail 0) (wasm/return new_tail))
           (vec_write_leaf_val new_tail 0 val_extcid_off)
           (vec_leaf_hash new_tail 0 1)

           ;; C1: trie was empty — the pushed tail IS the new trie,
           ;; shift stays 0. Only happens when cnt == 32. The OLD
           ;; tail_block was sealed when originally constructed.
           (wasm/when (wasm/zero? trie_block)
             (wasm/return (write_vec_root (wasm/+ cnt 1) 0 1
                                        new_tail tail_block)))

           ;; A trie that is one PARTIAL leaf at shift 0 is no v3 producer's shape (the tail spills only when
           ;; full; vec_slice and vec_concat re-pack strict): strict-radix addressing beside it would silently
           ;; misaddress, so it is refused loudly.
           (wasm/when (vec_nonstrict trie_block shift (wasm/- cnt 32))
             (wasm/unreachable))

           ;; C2 vs C3: capacity check. At shift S, trie holds at most
           ;; 32 * 2^S elements. cnt is the element count BEFORE the
           ;; push (so the trie currently has cnt - 32 elements; after
           ;; the push it will have cnt). If cnt > 32 * 2^shift, grow.
           ;;
           ;; We compute capacity via shift: cap = 32 << shift. For
           ;; shift=0 (1-leaf trie) → cap=32. For shift=5 → cap=1024.
           ;; For shift=10 → cap=32768. etc.
           ;; C3 path (grow): take it explicitly via wasm/when so both
           ;; the C3 and C2 branches can be value-returning expressions
           ;; (wabt's validator otherwise sees a type mismatch between
           ;; an early-return i32 and a fall-through void).
           (wasm/let [cap :- :i32 (wasm/shl 32 shift)]
             (wasm/when (wasm/> cnt cap)
               ;; C3 — grow tree. New root = 2-slot interior. Slot 0 =
               ;; old trie root (sealed when built). Slot 1 =
               ;; new_path(tail) (new_path seals each level). Shift += 5.
               (wasm/let [new_root_trie :- :i32 (alloc_vec_node)]
                 (wasm/when (wasm/< new_root_trie 0)
                   (wasm/return new_root_trie))
                 (slot_store
                   (wasm/+ new_root_trie (wasm/global-get VEC_NODE_CHILDREN_OFF))
                   trie_block)
                 (wasm/let [grown :- :i32 (new_path shift tail_block)]
                   (wasm/when (wasm/< grown 0) (wasm/return grown))
                   (slot_store
                     (wasm/+ new_root_trie
                          (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                               (wasm/global-get EXTCID_CORE)))
                     grown)
                   (seal_block new_root_trie (wasm/global-get VEC_NODE_PAYLOAD))
                   (wasm/return (write_vec_root (wasm/+ cnt 1)
                                              (wasm/+ shift 5) 1
                                              new_tail
                                              new_root_trie)))))
             ;; C2 — push into existing trie. Bump shift to 5 if it
             ;; was 0 (trie transitions from single-leaf to interior).
             (wasm/let [eff_shift :- :i32 (wasm/if (wasm/zero? shift) 5 shift)
                     new_trie :- :i32
                       (push_tail eff_shift trie_block tail_block cnt)]
               (wasm/when (wasm/< new_trie 0) (wasm/return new_trie))
               (write_vec_root (wasm/+ cnt 1) eff_shift 1
                               new_tail new_trie))))))

     ;; ============================================================
     ;; vec_conj_off — value-return ABI writer:
     ;; the offset→ExtCID write pattern, inverse of vec_nth_off's resolve.
     ;; ============================================================
     ;;
     ;;   vec_conj_off(root, val_off) → new_root
     ;;
     ;;   root    : slab offset of a VEC root block.
     ;;   val_off : slab offset of the VALUE block to append (any eve
     ;;             block; the writer is value-agnostic
     ;;             because it only references the block by inner-offset).
     ;;   result  : the new vec root (a slab offset), or a negative
     ;;             alloc_block sentinel on allocation failure.
     ;;
     ;; THE offset→ExtCID WRITE PATTERN (the same shape list_conj_off /
     ;; hm_assoc_off follow):
     ;;
     ;;   1. Alloc a one-slot staging block (EXTCID_CORE B, class 4).
     ;;      On alloc failure, propagate the negative sentinel.
     ;;   2. Write the slot naming val_off with the SAME writer vec_conj uses
     ;;      for its own child slots (eve.vs slot_store: the whole 64-B core,
     ;;      val_off's image at EXTCID_SHA_OFF), so vec_nth_off resolves it
     ;;      straight back to val_off.
     ;;   3. Call the EXISTING public writer vec_conj(root, staging_slot) —
     ;;      it copies the slot into a leaf slot (vec_write_leaf_val)
     ;;      and bakes the new root.
     ;;   4. Free the staging slot, then return vec_conj's result. Every
     ;;      vec_conj path COPIES the slot (vec_write_leaf_val, cases A/B/C)
     ;;      and none keeps it, so the slot is dead once vec_conj returns —
     ;;      vec_nth_off's buffer and hm_assoc_off's staging are released the
     ;;      same way (CLAUDE.md rule 12 category B). Left unfreed it was a
     ;;      block per persistent conj that nothing could ever reclaim
     ;;      (it belongs to no tree, so an atom's retire never reaches it):
     ;;      measured 16.9 KiB a round of 60 conj-swaps into an atom
     ;;      (FIXES-sf3-f22.md, D1-suspected).
     ;;
     ;; Inverse of vec_nth_off: that reader stages a slot via
     ;; vec_nth and RESOLVES it (vec_read_extcid_block_off) to an offset;
     ;; this writer takes an offset, BUILDS the slot (slot_store)
     ;; and hands it to vec_conj. The same private machinery both ways.
     ;;
     ;; Round-trip-stable body shape: VOID-tail convention (let binding →
     ;; void `wasm/when` sentinel `(wasm/return …)` → void slot_store
     ;; statement → `(wasm/return …)` → terminal `(wasm/unreachable)`), exactly the
     ;; vec_nth_off / runtime.vs convention so the WAT-text fixpoint holds.
     (wasm/defn vec_conj_off [root val_off]
       (wasm/let [slot :- :i32 (alloc_block (size_to_class (wasm/global-get EXTCID_CORE)))   ;; one slot
               r :- :i32 0
               discard :- :i32 0]
         (wasm/when (wasm/< slot 0) (wasm/return slot))
         (slot_store slot val_off)
         (wasm/set! r (vec_conj root slot))
         (wasm/set! discard (free_block_off slot))
         (wasm/return r)
         (wasm/unreachable)))

     ;; ============================================================
     ;; vec_conj_lin(root, val_off) → root — the LINEAR conj: append the
     ;; value block IN PLACE and answer the SAME root offset
     ;; (program-runtime.wat's $vjl calls this). Sound only where no one
     ;; else holds the root: every
     ;; k.vj / k.vp site is a local construction (vec_create, then conj
     ;; into it — the $vjl header names them), which is also why a discarded
     ;; result is still the vector.
     ;;   · a fresh root (no tail leaf, count 0) takes a 1-slot leaf;
     ;;   · a tail with room is written in place; a tail at its allocation's
     ;;     capacity moves to one twice its length and the old leaf, which
     ;;     nothing else holds (the same ownership the in-place writes
     ;;     rest on), is freed once the root points at the new one;
     ;;   · a FULL tail (32) takes the persistent vec_conj_off — the trie
     ;;     walk stays there — whose result is adopted into this root: its
     ;;     count, shift, tail length and the tail and trie slots are copied
     ;;     (the pad @ +269 between them is 0 in both roots: no owner stamp
     ;;     since Act 5 Phase 1), and
     ;;     the persistent root block itself, which nothing else holds, is
     ;;     freed (it was left allocated, unreachable, once per adoption);
     ;;   · a receiver that is not a positive kernel T_VEC is handed to
     ;;     vec_conj_off untouched.
     ;; THE LINEAR-OWNER MARKER (L06-INTERIOR): a deeper adoption (shift >= 5,
     ;; the 97th element on) has push_tail clone the interior nodes down the
     ;; right spine and leave the old ones unreachable, one full node per level
     ;; per adoption (MEASURED at v2: 93 x 10,240 = 952,320 B in a 2,100-element
     ;; build; a full node is class 12, 3,200 B, at v3). Freeing them is sound only when nothing else holds
     ;; them, which the root's thread-id stamp cannot say (it reads 0 on main for
     ;; EVERY root, a persistent one included, and a worker's id says who writes,
     ;; not who built): a persistent vector's trie is shared, path by path, with
     ;; every version derived from it (Q = (pop P) shares P's whole trie).
     ;; So the root carries its own cell, VEC_META_OFF + 4 (+408, outside the
     ;; seal): the FIRST push onto an empty root (the branch below that takes
     ;; its first leaf) sets it to 1 -- from then on every node under the root
     ;; was made by this construction; every root builder writes it 0
     ;; (init_vec_root_block, vec_transient), and a root made any other way
     ;; (write_vec_root: conj, assoc, pop, slice, concat) is therefore 0 and its
     ;; adoptions free nothing. Only the strict, owned, push_tail case frees
     ;; (a trie that grows a new root, an empty or leaf-only
     ;; trie keep every node they had).
     ;; Sealed on every push, as before, but the leaf's digest extends its
     ;; kept stream by the one new slot (eve.vs vec_leaf_append_hash), and
     ;; the root's VEC_ROOT_PAYLOAD is the only whole block re-hashed.
     ;; ============================================================
     ;; vec_seal_lin_root(root) -- seal a linear-construction root. The SHA is
     ;; content-only (IR_OP_VALUE_EQ fast-path #3 compares block SHAs with no
     ;; element-wise fallback): the pad @+269 is 0 (Act 5 Phase 1 retired the
     ;; owner stamp that was masked here and re-stamped after the seal — and
     ;; whose re-stamp a PENDING seal, computed later, would have hashed).
     (wasm/defn- vec_seal_lin_root {:return :none} [root]
       (seal_block root (wasm/global-get VEC_ROOT_PAYLOAD)))

     ;; vec_tail_slot_current(slot, leaf) — 1 when a deferred store of leaf into slot would leave it byte-identical: the
     ;; defer flag set, the slot already naming leaf, its SHA band still zero (a deferred store's; a sealed one never is)
     (wasm/defn- vec_tail_slot_current [slot leaf]
       (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_EVE_DEFER_SEAL)) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i32-load (wasm/+ slot (wasm/global-get EXTCID_INNER_OFF)) :memory data) leaf) (wasm/return 0))
       (wasm/bit-and
         (wasm/bit-and (wasm/= (wasm/i64-load (wasm/+ slot (wasm/global-get EXTCID_SHA_OFF)) :memory data) 0N)
                       (wasm/= (wasm/i64-load (wasm/+ slot (wasm/+ (wasm/global-get EXTCID_SHA_OFF) 8)) :memory data) 0N))
         (wasm/bit-and (wasm/= (wasm/i64-load (wasm/+ slot (wasm/+ (wasm/global-get EXTCID_SHA_OFF) 16)) :memory data) 0N)
                       (wasm/= (wasm/i64-load (wasm/+ slot (wasm/+ (wasm/global-get EXTCID_SHA_OFF) 24)) :memory data) 0N))))
     ;; THE PENDING VECTOR SEAL (U1, perf-1brc-vanilla 2026-10-25; eve.vs vec_seal_pending): the whole linear conj runs
     ;; under this thread's defer flag — every seal of a T_VEC block it would run (the slot's child image, the leaf's
     ;; digest, the root's seal, and the persistent conj's seals when the tail is full) is left PENDING and computed
     ;; once, on demand. MEASURED before (the vanilla 1BRC fold, 200k rows): 26 % of the process inside SHA-256, 95 %
     ;; of it this row's per-push seals.
     (wasm/defn vec_conj_lin [root val_off]
       (wasm/let [prev :- :i32 (eve_defer_seal_set 1)
               r :- :i32 (vec_conj_lin_0 root val_off)]
         (wasm/drop (eve_defer_seal_set prev))
         r))
     (wasm/defn- vec_conj_lin_0 [root val_off]
       (wasm/let [tl :- :i32 0
               leaf :- :i32 0
               r2 :- :i32 0
               nl :- :i32 0
               dropped :- :i32 0
               lin_own :- :i32 0
               lin_otrie :- :i32 0
               lin_oshift :- :i32 0
               lin_ocnt :- :i32 0
               lin_fp :- :i32 0
               lin_fs :- :i32 0
               lin_fc :- :i32 0
               held :- :i32 0
               lc :- :i32 0]
         (wasm/when (wasm/<= root 0) (wasm/return (vec_conj_off root val_off)))
         (wasm/when (wasm/not= (read_block_type_tag root) (wasm/global-get T_VEC))
           (wasm/return (vec_conj_off root val_off)))
         ;; THE OWNER GUARD (Act 5 Phase 1, tally.vs tally_linear_guard; it replaces P1-6's claim-on-first-write stamp at
         ;; +269): a root another thread allocated traps (its page owner is another allocator id) -- lost updates / SHA
         ;; instability stay loud traps, and nothing is written into the block. A root on a shared owner-0 page (an
         ;; instance with no allocator id made it) is no one's to attribute and passes, as the old unclaimed 0 stamp did.
         (wasm/drop (tally_linear_guard root))
         ;; THE STORE RULE FOR A COUNTED ROOT (U1.2, 2026-10-30; memory-model.md THE TALLY: "an in-place store is a write
         ;; (it releases the old element and holds the new one)"). A root some holder already counts — the F15 ledger's
         ;; two VECs, which the var registry holds (program_runtime.vs unr_add: vr-set, then $vjl onto the held root) —
         ;; is written here in place: the leaf it adopts, the element that leaf takes, the tail and trie the full-tail
         ;; path copies in. Nothing counted them, so the scope that allocated them freed them at its toss under the
         ;; root. MEASURED before (pair 5 e77de69812d7b11b, u1e = probe hs1): the leaf __vs-noteDef's push adopted inside
         ;; the scoped analyzer (ns-add-def → note-def, every def of a namespace outside vs.) was freed by tl_lost_free,
         ;; the string intern reused its block, and the ledger's later in-place writes broke an intern node: rc 134 in
         ;; program/strid at prelude form 82. Holding the adopted leaf when the root is counted (discriminator
         ;; c01e0dc82f9fa9d4) framed all 94 forms. An uncounted root (a literal under construction, the case this row
         ;; was written for) is untouched: its first holder's publish counts the whole tree. Read once, before any write.
         (wasm/set! lc (tally_count root))
         (wasm/set! held (wasm/bit-and (wasm/not= lc -1) (wasm/not= lc 0)))
         (wasm/set! tl (wasm/i32-load (wasm/+ root (wasm/global-get VEC_TAIL_LEN_OFF)) :memory data))
         (wasm/set! leaf (vec_read_extcid_block_off (wasm/+ root (wasm/global-get VEC_TAIL_OFF))))
         ;; a fresh root: its first leaf
         (wasm/when (wasm/bit-and (wasm/zero? leaf) (wasm/zero? (vec_count root)))
           (wasm/set! leaf (alloc_vec_leaf 1))
           (wasm/when (wasm/< leaf 0) (wasm/return leaf))
           (wasm/set! tl 0)
           ;; this root is the linear conj's own from its first element: the marker (see above)
           (wasm/i32-store (wasm/+ root (wasm/+ (wasm/global-get VEC_META_OFF) 4)) 1 :memory data))
         ;; a full tail (or a tail-less root with elements): the persistent
         ;; conj, adopted — payload 257..784 copied into this root
         (wasm/when (wasm/bit-or (wasm/zero? leaf) (wasm/>=u tl 32))
           ;; the root as it is BEFORE the persistent conj: what push_tail will clone away is read from it
           (wasm/set! lin_own (wasm/= (wasm/i32-load (wasm/+ root (wasm/+ (wasm/global-get VEC_META_OFF) 4)) :memory data) 1))
           (wasm/set! lin_otrie (vec_read_extcid_block_off (wasm/+ root (wasm/global-get VEC_TRIE_OFF))))
           (wasm/set! lin_oshift (wasm/i32-load (wasm/+ root (wasm/global-get VEC_SHIFT_OFF)) :memory data))
           (wasm/set! lin_ocnt (vec_count root))
           (wasm/set! r2 (vec_conj_off root val_off))
           (wasm/when (wasm/< r2 0) (wasm/return r2))
           ;; count, shift, tail_len (257..268), then the tail and trie slots
           ;; (273..784): the pad between them is 0 in both roots and stays
           (wasm/memory-copy (wasm/+ root (wasm/global-get VEC_COUNT_OFF))
                          (wasm/+ r2 (wasm/global-get VEC_COUNT_OFF))
                          (wasm/- (wasm/global-get VEC_PAD_OFF) (wasm/global-get VEC_COUNT_OFF))
                          :memory data)
           (wasm/memory-copy (wasm/+ root (wasm/global-get VEC_TAIL_OFF))
                          (wasm/+ r2 (wasm/global-get VEC_TAIL_OFF))
                          (wasm/* 2 (wasm/global-get EXTCID_CORE))
                          :memory data)
           ;; a counted root holds what it now names (its publish counted the children it named before; the copied tail
           ;; and trie are new edges): each held, its fresh nodes published through it. A node the old edges already
           ;; counted gains one more — leak over use-after-free (rule 12), never a free
           (wasm/when held
             (wasm/drop (tally_hold (vec_read_extcid_block_off (wasm/+ root (wasm/global-get VEC_TAIL_OFF)))))
             (wasm/drop (tally_hold (vec_read_extcid_block_off (wasm/+ root (wasm/global-get VEC_TRIE_OFF)))))
             ;; ...and releases what it replaced (the model's in-place store: release the old, hold the new — Act 1
             ;; composition, 2026-10-30): the old tail (now a child of the new trie, which the hold above counted) and
             ;; the old trie each lose the root's edge; a count reaching 0 queues it and the flush frees it, so the raw
             ;; free walk below is skipped for a counted root (its nodes are counted: a raw free under a count is the
             ;; d1 defect class). A block nothing counts (-1) is left as it is — a leak, never a free (rule 12)
             (wasm/when (wasm/bit-and (wasm/not= leaf 0) (wasm/not= (tally_count leaf) -1)) (wasm/drop (tally_drop leaf)))
             (wasm/when (wasm/bit-and (wasm/not= lin_otrie 0) (wasm/not= (tally_count lin_otrie) -1))
               (wasm/drop (tally_drop lin_otrie))))
           ;; r2's payload now lives in root; r2 is a block vec_conj_off just
           ;; made and no one else holds
           (wasm/drop (free_block_off r2))
           ;; the interior nodes push_tail cloned away (the marker above): only the strict case that pushes into an
           ;; existing interior trie (vec_conj's C2 -- shift >= 5 and cnt <= 32 << shift; a grown root keeps the old
           ;; trie as a child, an empty trie takes the leaf) on a root this construction built. The walk mirrors push_tail's descent exactly: each level's parent, then the child at
           ;; ((cnt - 1) >>> shift) & 31 while that slot is filled -- top-down, the child read before its parent is freed.
           ;; The siblings stay (the new nodes point at them); the old tail leaf is the trie's now.
           (wasm/when (wasm/bit-and lin_own (wasm/zero? held))
             (wasm/when lin_otrie
               (wasm/when (wasm/>=u lin_oshift 5)
                 (wasm/when (wasm/<= lin_ocnt (wasm/shl 32 lin_oshift))
                   (wasm/set! lin_fp lin_otrie)
                   (wasm/set! lin_fs lin_oshift)
                   (wasm/block fd
                     (wasm/loop fl
                       (wasm/br-if fd (wasm/zero? lin_fp))
                       (wasm/set! lin_fc 0)
                       (wasm/when (wasm/> lin_fs 5)
                         (wasm/set! lin_fc (vec_read_extcid_block_off
                                         (wasm/+ lin_fp (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                                            (wasm/* (wasm/bit-and (wasm/shr-u (wasm/- lin_ocnt 1) lin_fs) 31)
                                                                    (wasm/global-get EXTCID_CORE)))))))
                       (wasm/drop (free_block_off lin_fp))
                       (wasm/set! lin_fp lin_fc)
                       (wasm/set! lin_fs (wasm/- lin_fs 5))
                       (wasm/br fl)))))))
           (vec_seal_lin_root root)
           (wasm/return root))
         ;; the tail at its capacity: move to one twice its length (its
         ;; slots and its kept digest stream)
         (wasm/when (wasm/>=u tl (eve_vec_node_cap leaf))
           (wasm/set! nl (alloc_vec_leaf (wasm/if (wasm/<u tl 16) (wasm/* tl 2) 32)))
           (wasm/when (wasm/< nl 0) (wasm/return nl))
           (wasm/memory-copy (wasm/+ nl (wasm/global-get VEC_NODE_FLAGS_OFF))
                          (wasm/+ leaf (wasm/global-get VEC_NODE_FLAGS_OFF))
                          (wasm/+ 8 (wasm/* tl (wasm/global-get EXTCID_CORE)))
                          :memory data)
           (vec_leaf_state_copy nl leaf)
           (wasm/set! dropped leaf)
           (wasm/set! leaf nl))
         ;; the element's slot, written as every parent → child slot is; the
         ;; leaf's digest extended by it; the root's tail slot and seal
         (slot_store
           (wasm/+ leaf (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                          (wasm/* tl (wasm/global-get EXTCID_CORE))))
           val_off)
         (vec_leaf_append_hash leaf (wasm/+ tl 1))
         ;; the root's tail slot is stored only when it would change (perf-1brc 2026-10-25): under the defer flag a slot
         ;; stored for this same leaf already holds what a store writes, so each push after a literal's first skips it
         (wasm/when (wasm/zero? (vec_tail_slot_current (wasm/+ root (wasm/global-get VEC_TAIL_OFF)) leaf))
           (slot_store (wasm/+ root (wasm/global-get VEC_TAIL_OFF)) leaf))
         (wasm/i32-store (wasm/+ root (wasm/global-get VEC_TAIL_LEN_OFF)) (wasm/+ tl 1) :memory data)
         (wasm/i32-store (wasm/+ root (wasm/global-get VEC_COUNT_OFF))
                      (wasm/+ (vec_count root) 1) :memory data)
         (vec_seal_lin_root root)
         ;; a counted root: a leaf it adopted on this push (fresh, or grown) is uncounted — held, so its publish counts
         ;; every element it carries, this one included; a leaf it already counted takes the element by the store rule
         (wasm/when held
           (wasm/set! lc (tally_count leaf))
           (wasm/when (wasm/= lc -1) (wasm/drop (tally_hold leaf)))
           (wasm/when (wasm/not= lc -1) (wasm/drop (tally_store leaf 0 val_off))))
         ;; the root now points at the grown leaf: the one it replaced is held
         ;; by nothing (the owner-stamped linear root is the only holder) — unless the root is counted: then the root's
         ;; edge to it is released (the in-place store's release half; the flush frees it at 0), never a raw free under
         ;; a count; an uncounted one (-1) under a counted root is left — a leak, never a free (rule 12)
         (wasm/when (wasm/bit-and (wasm/not= dropped 0) held)
           (wasm/when (wasm/not= (tally_count dropped) -1) (wasm/drop (tally_drop dropped))))
         (wasm/when (wasm/bit-and (wasm/not= dropped 0) (wasm/zero? held))
           (wasm/drop (free_block_off dropped)))
         root))

     ;; ============================================================
     ;; vec_pop — drop the last element.
     ;; ============================================================
     ;;
     ;; Inverse of vec_conj. Four cases:
     ;;
     ;;   A. cnt == 0             — return -1 (pop of empty is an error
     ;;                              the caller must handle; we don't
     ;;                              allocate).
     ;;   B. cnt == 1             — return a freshly-minted empty vec
     ;;                              (equivalent to vec_create).
     ;;   C. tail_len > 1         — clone tail, zero the last slot,
     ;;                              dec cnt + tail_len.
     ;;   D. tail_len == 1        — the tail holds the single element
     ;;                              we're popping. The previous leaf
     ;;                              in the trie becomes the new tail.
     ;;                              Two sub-cases:
     ;;                                D1. shift == 0 (single-leaf
     ;;                                    trie) — the trie leaf is
     ;;                                    the new tail, new trie = nil.
     ;;                                D2. shift >= 5 — walk the trie
     ;;                                    to find the last leaf,
     ;;                                    then pop_tail_leaf to
     ;;                                    remove it. Collapse the
     ;;                                    root if it ends up with a
     ;;                                    single child.

     ;; Walk the trie from `node_off` down to the leaf containing
     ;; absolute index `idx`. Assumes idx is in range (trie's capacity).
     ;; find_trie_leaf — each level descends by radix, carrying the LOCAL
     ;; index down (subtract the child's preceding count per level): exactly
     ;; the global-radix walk (left-aligned subtraction of i·2^sh preserves
     ;; the lower radix fields).
     (wasm/defn- find_trie_leaf [node_off shift idx]
       (wasm/let [cursor :- :i32 node_off
               sh :- :i32 shift
               ci :- :i32 0
               prev :- :i32 0]
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/zero? sh))
             (wasm/set! ci (wasm/bit-and (wasm/shr-u idx sh) 31))
             (wasm/set! prev (wasm/shl ci sh))
             (wasm/set! idx (wasm/- idx prev))
             (wasm/set! cursor (vec_read_extcid_block_off
                              (wasm/+ cursor
                                   (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                        (wasm/* ci (wasm/global-get EXTCID_CORE))))))
             (wasm/set! sh (wasm/- sh 5))
             (wasm/br step)))
         cursor))

     ;; Recursively remove the last-leaf slot from the trie rooted at
     ;; parent_off. `cnt` is the TRIE count (elements currently in the
     ;; trie; = overall cnt - tail_len). Returns a freshly-cloned
     ;; parent with the last slot nil'd, OR 0 if the subtree empties.
     ;;
     ;; Caller at shift == 0 is handled by the caller (single-leaf
     ;; trie becomes nil trivially) — this helper assumes shift >= 5.
     (wasm/defn- pop_tail_leaf [shift parent_off cnt]
       ;; STRICT writer: `idx` below is radix (every node is strict).
       (wasm/let [idx :- :i32
                 (wasm/bit-and (wasm/shr-u (wasm/- cnt 1) shift) 31)]
         (wasm/if (wasm/> shift 5)
           ;; Interior level — recurse into child at idx.
           (wasm/let [child_slot :- :i32
                     (wasm/+ parent_off
                          (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                               (wasm/* idx (wasm/global-get EXTCID_CORE))))
                   child_off :- :i32
                     (vec_read_extcid_block_off child_slot)
                   new_child :- :i32
                     (pop_tail_leaf (wasm/- shift 5) child_off cnt)
                   pop_parent :- :i32 (clone_vec_node parent_off)]
             (wasm/when (wasm/< pop_parent 0) (wasm/return pop_parent))
             (wasm/let [new_slot :- :i32
                       (wasm/+ pop_parent
                            (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                 (wasm/* idx (wasm/global-get EXTCID_CORE))))]
               (wasm/if (wasm/zero? new_child)
                 ;; Child subtree emptied — nil the slot. If we were
                 ;; the 0th slot, the whole subtree is empty; propagate.
                 (wasm/do
                   (wasm/memory-fill new_slot 0
                                  (wasm/global-get EXTCID_CORE) :memory data)
                   (wasm/if (wasm/zero? idx)
                     0
                     (wasm/do
                       (seal_block pop_parent
                                   (wasm/global-get VEC_NODE_PAYLOAD))
                       pop_parent)))
                 (wasm/do
                   (slot_store new_slot new_child)
                   (seal_block pop_parent
                               (wasm/global-get VEC_NODE_PAYLOAD))
                   pop_parent))))
           ;; shift == 5 — leaf level. Parent's slot `idx` points at a
           ;; leaf which we want to drop from the trie. If idx == 0,
           ;; the parent only had one leaf — whole subtree empties.
           (wasm/if (wasm/zero? idx)
             0
             (wasm/let [leaf_pop_parent :- :i32 (clone_vec_node parent_off)]
               (wasm/when (wasm/< leaf_pop_parent 0) (wasm/return leaf_pop_parent))
               (wasm/memory-fill
                 (wasm/+ leaf_pop_parent
                      (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                           (wasm/* idx (wasm/global-get EXTCID_CORE))))
                 0 (wasm/global-get EXTCID_CORE) :memory data)
               (seal_block leaf_pop_parent
                           (wasm/global-get VEC_NODE_PAYLOAD))
               leaf_pop_parent)))))

     ;; New tail length after a pop from the trie: every trie leaf is FULL (32 elems) under Bagwell's
     ;; invariant, so it is 32.

     (wasm/defn vec_pop [root_off]
       (wasm/let [cnt :- :i32 (vec_count root_off)]
         (wasm/when (wasm/zero? cnt) (wasm/return -1))

         ;; --- Case B: cnt == 1 — return an empty vec ---
         (wasm/when (wasm/= cnt 1) (wasm/return (vec_create)))

         (wasm/let [tail_len :- :i32
                   (wasm/i32-load (wasm/+ root_off (wasm/global-get VEC_TAIL_LEN_OFF))
                               :memory data)
                 shift :- :i32
                   (wasm/i32-load (wasm/+ root_off (wasm/global-get VEC_SHIFT_OFF))
                               :memory data)
                 tail_block :- :i32
                   (vec_read_extcid_block_off
                     (wasm/+ root_off (wasm/global-get VEC_TAIL_OFF)))
                 trie_block :- :i32
                   (vec_read_extcid_block_off
                     (wasm/+ root_off (wasm/global-get VEC_TRIE_OFF)))]

           ;; --- Case C: tail_len > 1 — shrink tail ---
           (wasm/when (wasm/>u tail_len 1)
             (wasm/let [popped_tail :- :i32 (clone_vec_node tail_block)]
               (wasm/when (wasm/< popped_tail 0) (wasm/return popped_tail))
               (wasm/memory-fill
                 (wasm/+ popped_tail
                      (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                           (wasm/* (wasm/- tail_len 1) (wasm/global-get EXTCID_CORE))))
                 0 (wasm/global-get EXTCID_CORE) :memory data)
               (seal_block popped_tail (wasm/global-get VEC_NODE_PAYLOAD))
               (wasm/return (write_vec_root (wasm/- cnt 1) shift (wasm/- tail_len 1)
                                          popped_tail trie_block))))

           ;; --- Case D: tail_len == 1 — pull a leaf back from trie --
           ;;
           ;; D1: shift == 0 — the trie is the single (full) leaf; it becomes
           ;; the new tail, tail_len = cnt-1 (= 32). New trie = nil.
           (wasm/when (wasm/zero? shift)
             (wasm/return (write_vec_root (wasm/- cnt 1) 0 (wasm/- cnt 1)
                                        trie_block 0)))

           ;; D2: shift >= 5. Walk the trie to the last leaf using the
           ;; index of the LAST remaining element (post-pop: cnt-2), then
           ;; remove that leaf (pop_tail_leaf). Collapse the root down
           ;; one level if the removal left a single child.
           (wasm/let [new_tail_leaf :- :i32
                     (find_trie_leaf trie_block shift (wasm/- cnt 2))
                   new_tail_len :- :i32 32
                   popped_trie :- :i32
                     (pop_tail_leaf shift trie_block (wasm/- cnt 1))]
             (wasm/when (wasm/< popped_trie 0) (wasm/return popped_trie))
             ;; Shift collapse: if popped_trie is an interior with a
             ;; nil slot 1 and shift > 5, the root now has a single
             ;; child — collapse to that child and dec shift. Iterate
             ;; until shift == 5 or the root branches.
             (wasm/let [coll_trie :- :i32 popped_trie
                     coll_shift :- :i32 shift]
               (wasm/block collapse_done
                 (wasm/loop collapse_step
                   ;; Stop at shift == 5: we never collapse a 2+-slot
                   ;; interior at shift 5 down to a single-leaf trie
                   ;; (that would require setting shift=0).
                   ;;
                   ;; Actually DO collapse at shift==5 if the root has
                   ;; only slot 0 occupied — transition back to a
                   ;; shift=0 single-leaf trie. Handle both by
                   ;; checking slot[1].
                   (wasm/br-if collapse_done (wasm/zero? coll_trie))
                   (wasm/let [slot1_off :- :i32
                             (wasm/+ coll_trie
                                  (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                                       (wasm/global-get EXTCID_CORE)))
                           slot1_child :- :i32
                             (vec_read_extcid_block_off slot1_off)]
                     (wasm/br-if collapse_done (wasm/not= slot1_child 0))
                     ;; slot 1 nil — root has a single child at slot 0.
                     ;; Collapse: new trie = child@slot0; dec shift.
                     (wasm/set! coll_trie
                       (vec_read_extcid_block_off
                         (wasm/+ coll_trie
                              (wasm/global-get VEC_NODE_CHILDREN_OFF))))
                     (wasm/set! coll_shift (wasm/- coll_shift 5))
                     ;; Stop collapsing once coll_shift < 0 (we've hit
                     ;; the leaf level and coll_trie IS a leaf now,
                     ;; represented as shift=0).
                     (wasm/br-if collapse_done (wasm/<u coll_shift 5))
                     (wasm/br collapse_step))))
               ;; coll_shift could be 0 if we collapsed all the way to
               ;; the lone leaf; otherwise it's a multi-slot interior.
               ;; tail_len = new_tail_len (32: the pulled leaf is full).
               (write_vec_root (wasm/- cnt 1)
                               (wasm/if (wasm/<u coll_shift 5) 0 coll_shift)
                               new_tail_len
                               new_tail_leaf
                               coll_trie))))))

     ;; ============================================================
     ;; vec_assoc_n — indexed assign.
     ;; ============================================================
     ;;
     ;; Persistent update. Returns a new root with element at `idx`
     ;; replaced by `val_extcid_off`. Returns -1 on out-of-bounds.
     ;;
     ;; Two paths:
     ;;   - idx in tail    → clone tail, write val at slot
     ;;                       (idx - tail_start). Trie unchanged.
     ;;   - idx in trie    → CoW walk from root down to leaf, clone
     ;;                       every interior + the leaf, write val at
     ;;                       leaf[(idx & 31)].

     ;; Recursive trie CoW update. Returns the new subtree's block
     ;; offset, or a negative sentinel on alloc failure.
     ;;
     ;; Uses explicit wasm/return on both branches so the DSL's emit path
     ;; doesn't try to make the top-level `if` value-producing (which
     ;; would emit a `(if (result i32) …)` and trip wabt when the
     ;; branches happen to end in i32s that were already stored via
     ;; local.set elsewhere).
     (wasm/defn- trie_assoc_n {:return :i32}
         [shift node_off idx val_extcid_off]
       (wasm/when (wasm/zero? shift)
         ;; Leaf level — clone + overwrite slot, then seal.
         (wasm/let [assoc_new_leaf :- :i32 (clone_vec_node node_off)]
           (wasm/when (wasm/< assoc_new_leaf 0)
             (wasm/return assoc_new_leaf))
           (wasm/memory-copy
             (wasm/+ assoc_new_leaf
                  (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                       (wasm/* (wasm/bit-and idx 31) (wasm/global-get EXTCID_CORE))))
             val_extcid_off
             (wasm/global-get EXTCID_CORE) :memory data)
           (seal_block assoc_new_leaf (wasm/global-get VEC_NODE_PAYLOAD))
           (wasm/return assoc_new_leaf)))
       ;; Interior: radix on the strict node, recursing with the LOCAL
       ;; remainder (equal to the global-radix math; the leaf's `idx & 31`
       ;; is exactly the fully-subtracted local pos).
       (wasm/let [assoc_child_idx :- :i32
                 (wasm/bit-and (wasm/shr-u idx shift) 31)
               assoc_prev :- :i32
                 (wasm/shl assoc_child_idx shift)
               assoc_child_slot :- :i32
                 (wasm/+ node_off
                      (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                           (wasm/* assoc_child_idx (wasm/global-get EXTCID_CORE))))
               assoc_child_off :- :i32
                 (vec_read_extcid_block_off assoc_child_slot)
               assoc_new_child :- :i32
                 (trie_assoc_n (wasm/- shift 5) assoc_child_off
                               (wasm/- idx assoc_prev) val_extcid_off)
               assoc_new_node :- :i32 (clone_vec_node node_off)]
         (wasm/when (wasm/< assoc_new_child 0) (wasm/return assoc_new_child))
         (wasm/when (wasm/< assoc_new_node 0) (wasm/return assoc_new_node))
         (slot_store
           (wasm/+ assoc_new_node
                (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                     (wasm/* assoc_child_idx (wasm/global-get EXTCID_CORE))))
           assoc_new_child)
         (seal_block assoc_new_node (wasm/global-get VEC_NODE_PAYLOAD))
         assoc_new_node))

     (wasm/defn vec_assoc_n [root_off idx val_extcid_off]
       (wasm/let [cnt :- :i32 (vec_count root_off)]
         (wasm/when (wasm/< idx 0)    (wasm/return -1))
         (wasm/when (wasm/>= idx cnt) (wasm/return -1))

         (wasm/let [tail_len :- :i32
                   (wasm/i32-load (wasm/+ root_off (wasm/global-get VEC_TAIL_LEN_OFF))
                               :memory data)
                 shift :- :i32
                   (wasm/i32-load (wasm/+ root_off (wasm/global-get VEC_SHIFT_OFF))
                               :memory data)
                 tail_block :- :i32
                   (vec_read_extcid_block_off
                     (wasm/+ root_off (wasm/global-get VEC_TAIL_OFF)))
                 trie_block :- :i32
                   (vec_read_extcid_block_off
                     (wasm/+ root_off (wasm/global-get VEC_TRIE_OFF)))
                 tail_start :- :i32 (wasm/- cnt tail_len)]

           ;; --- Tail path ---
           (wasm/when (wasm/>= idx tail_start)
             (wasm/let [assoc_new_tail :- :i32 (clone_vec_node tail_block)]
               (wasm/when (wasm/< assoc_new_tail 0) (wasm/return assoc_new_tail))
               (wasm/memory-copy
                 (wasm/+ assoc_new_tail
                      (wasm/+ (wasm/global-get VEC_NODE_CHILDREN_OFF)
                           (wasm/* (wasm/- idx tail_start)
                                (wasm/global-get EXTCID_CORE))))
                 val_extcid_off
                 (wasm/global-get EXTCID_CORE) :memory data)
               (seal_block assoc_new_tail (wasm/global-get VEC_NODE_PAYLOAD))
               (wasm/return (write_vec_root cnt shift tail_len
                                          assoc_new_tail trie_block))))

           ;; --- Trie path ---
           (wasm/let [assoc_new_trie :- :i32
                     (trie_assoc_n shift trie_block idx val_extcid_off)]
             (wasm/when (wasm/< assoc_new_trie 0) (wasm/return assoc_new_trie))
             (write_vec_root cnt shift tail_len
                             tail_block assoc_new_trie)))))

     ;; ============================================================
     ;; vec_slice — RRB subvec.
     ;; ============================================================
     ;;
     ;;   vec_slice(root, start, end) → new_root | -1
     ;;
     ;; The eve subvec semantics: keep elements [start, end).
     ;; Contract:
     ;;
     ;;   - start < 0 / end > cnt / start > end  → -1.
     ;;   - start == 0 && end == cnt             → the INPUT root,
     ;;     allocation-free.
     ;;   - start == end                          → fresh empty vec.
     ;;
     ;; THE PRODUCT IS THE STRICT SHAPE (MD-1, 2026-10-19): a vector's seal
     ;; depends only on its elements, so a slice answers the vector conj
     ;; would build from the same elements (THE CANONICAL RE-PACK, above
     ;; vec_concat). Two forms reach it:
     ;;   - a cut with start 0, or one inside the tail, keeps the
     ;;     path-trim form: right-trim the trie to `end` (a right cut keeps
     ;;     left-alignment, so a strict trie stays strict), share every
     ;;     subtree left of the cut by pointer, and pull the fragment of
     ;;     the leaf holding element end-1 out as the new tail (sharing
     ;;     the whole leaf block when the cut is exact). New blocks per
     ;;     call: ≤ depth + tail leaf + root — O(log₃₂ n);
     ;;   - a cut whose left edge lands inside the trie, and any cut of a
     ;;     source that is not in the strict shape (vec_nonstrict), is
     ;;     re-packed: vec_pack
     ;;     streams [start, end) into the strict trie — O(n / 32) slot
     ;;     writes for a start on the 32-element leaf grid (whole leaves
     ;;     shared), O(n) slot copies off it (every leaf re-chunked).
     ;; The path-trim form's left trim (vec_slice_left) left RRB relaxed nodes
     ;; and is gone with that shape: MEASURED at 8e6eb848c, MD-0's gate read its vec_slice
     ;; rows apart (318/326) and `(get {(subvec v 50 90) :hit} (vec (range
     ;; 50 90)))` answered nil.
     ;;

     ;; vec_strict_child_cnt — element count of child i of a STRICT
     ;; subtree at `sh` holding `tot` elements: min(2^sh, tot - i·2^sh).
     (wasm/defn- vec_strict_child_cnt [sh tot i]
       (wasm/let [cap :- :i32 (wasm/shl 1 sh)
               remn :- :i32 (wasm/- tot (wasm/shl i sh))]
         (wasm/if (wasm/< cap remn) cap remn)))

     ;; vec_copy_leaf_range — fresh leaf holding `leaf`'s slots
     ;; [from, to) packed from slot 0. 0 ≤ from < to ≤ 32. The slot
     ;; copies move element references (with their images), never
     ;; element blocks.
     (wasm/defn- vec_copy_leaf_range [leaf from to]
       (wasm/let [clr :- :i32 (alloc_vec_node)]
         (wasm/when (wasm/< clr 0) (wasm/return clr))
         (wasm/memory-copy
           (wasm/+ clr (wasm/global-get VEC_NODE_CHILDREN_OFF))
           (vec_slot_addr leaf from)
           (wasm/* (wasm/- to from) (wasm/global-get EXTCID_CORE))
           :memory data)
         (seal_block clr (wasm/global-get VEC_NODE_PAYLOAD))
         clr))

     ;; vec_slice_right — trim the subtree at `node` (shift `sh`,
     ;; `tot` elements) to its first `e` elements, 1 ≤ e ≤ tot.
     ;; Clones the path to the cut, shares everything left of it.
     ;; A right trim preserves left-alignment, so strict nodes stay
     ;; strict.
     (wasm/defn- vec_slice_right {:return :i32} [node sh e tot]
       ;; Whole subtree in range — share by pointer.
       (wasm/when (wasm/= e tot) (wasm/return node))
       ;; Leaf (a full trie leaf, cap 32) — clone, empty the slots from e up.
       (wasm/when (wasm/zero? sh)
         (wasm/let [srl :- :i32 (clone_vec_node node)]
           (wasm/when (wasm/< srl 0) (wasm/return srl))
           (wasm/memory-fill (vec_slot_addr srl e) 0
                          (wasm/* (wasm/- 32 e) (wasm/global-get EXTCID_CORE))
                          :memory data)
           (seal_block srl (wasm/global-get VEC_NODE_PAYLOAD))
           (wasm/return srl)))
       ;; Interior — descend into the child holding element e-1.
       (wasm/let [sri :- :i32 (wasm/shr-u (wasm/- e 1) sh)
               srprev :- :i32 (wasm/shl sri sh)
               srctot :- :i32 (vec_strict_child_cnt sh tot sri)
               srchild :- :i32
                 (vec_slice_right (vec_slot_child node sri)
                                  (wasm/- sh 5) (wasm/- e srprev) srctot)
               srn :- :i32 (clone_vec_node node)]
         (wasm/when (wasm/< srchild 0) (wasm/return srchild))
         (wasm/when (wasm/< srn 0) (wasm/return srn))
         (slot_store (vec_slot_addr srn sri) srchild)
         ;; Nil everything past the cut child.
         (wasm/when (wasm/< sri 31)
           (wasm/memory-fill (vec_slot_addr srn (wasm/+ sri 1)) 0
                          (wasm/* (wasm/- 31 sri) (wasm/global-get EXTCID_CORE))
                          :memory data))
         (seal_block srn (wasm/global-get VEC_NODE_PAYLOAD))
         (wasm/return srn)
         (wasm/unreachable)))

     ;; vec_slice_finish — collapse single-child levels off the
     ;; trimmed trie (same descent vec_pop's collapse uses; children
     ;; are always packed from slot 0), then bake the root.
     (wasm/defn- vec_slice_finish {:return :i32}
         [k shift trie tail_len tail]
       (wasm/let [ct :- :i32 trie
               cs :- :i32 shift]
         (wasm/block coll_done
           (wasm/loop coll_step
             (wasm/br-if coll_done (wasm/<u cs 5))
             (wasm/br-if coll_done (wasm/zero? ct))
             (wasm/let [cslot1 :- :i32 (vec_slot_child ct 1)]
               (wasm/br-if coll_done (wasm/not= cslot1 0))
               (wasm/set! ct (vec_slot_child ct 0))
               (wasm/set! cs (wasm/- cs 5)))
             (wasm/br coll_step)))
         (wasm/return (write_vec_root k
                                   (wasm/if (wasm/<u cs 5) 0 cs)
                                   tail_len tail ct))
         (wasm/unreachable)))

     ;; vec_slice — see the section header above for the contract.
     (wasm/defn vec_slice [root start end]
       (wasm/let [cnt :- :i32 (vec_count root)]
         (wasm/when (wasm/< start 0)    (wasm/return -1))
         (wasm/when (wasm/> end cnt)    (wasm/return -1))
         (wasm/when (wasm/> start end)  (wasm/return -1))
         ;; Whole range — share the input root, allocation-free.
         (wasm/when (wasm/bit-and (wasm/zero? start) (wasm/= end cnt))
           (wasm/return root))
         ;; Empty range — fresh empty vector.
         (wasm/when (wasm/= start end) (wasm/return (vec_create)))

         (wasm/let [tail_len :- :i32
                   (wasm/i32-load (wasm/+ root (wasm/global-get VEC_TAIL_LEN_OFF))
                               :memory data)
                 shift :- :i32
                   (wasm/i32-load (wasm/+ root (wasm/global-get VEC_SHIFT_OFF))
                               :memory data)
                 tail_block :- :i32
                   (vec_read_extcid_block_off
                     (wasm/+ root (wasm/global-get VEC_TAIL_OFF)))
                 trie_block :- :i32
                   (vec_read_extcid_block_off
                     (wasm/+ root (wasm/global-get VEC_TRIE_OFF)))
                 tree_cnt :- :i32 (wasm/- cnt tail_len)
                 k :- :i32 (wasm/- end start)]

           ;; --- Case T: range entirely inside the tail -------------
           (wasm/when (wasm/>= start tree_cnt)
             (wasm/let [ts :- :i32 (wasm/- start tree_cnt)
                     te :- :i32 (wasm/- end tree_cnt)]
               ;; Exact whole tail — share the tail leaf block.
               (wasm/when (wasm/bit-and (wasm/zero? ts) (wasm/= te tail_len))
                 (wasm/return (write_vec_root k 0 tail_len tail_block 0)))
               (wasm/let [tfrag :- :i32
                         (vec_copy_leaf_range tail_block ts te)]
                 (wasm/when (wasm/< tfrag 0) (wasm/return tfrag))
                 (wasm/return (write_vec_root k 0 k tfrag 0)))))

           ;; --- Case P: the left edge inside the trie, or a source --
           ;; not in the strict shape — the canonical re-pack
           ;; (vec_pack). Past here start is 0 and the trie strict.
           (wasm/when (wasm/bit-or (wasm/> start 0)
                                   (vec_nonstrict trie_block shift tree_cnt))
             (wasm/return (vec_pack root cnt 0 start k)))

           ;; --- Case M: range crosses the trie/tail boundary --------
           ;; New tail = prefix of the old tail (whole-block share
           ;; when exact); new trie = the old trie, shared wholesale
           ;; (start is 0 and the right boundary is the full trie).
           (wasm/when (wasm/> end tree_cnt)
             (wasm/let [mtake :- :i32 (wasm/- end tree_cnt)
                     mtail :- :i32
                       (wasm/if (wasm/= mtake tail_len)
                         tail_block
                         (vec_copy_leaf_range tail_block 0 mtake))]
               (wasm/when (wasm/< mtail 0) (wasm/return mtail))
               (wasm/return
                 (vec_slice_finish k shift trie_block mtake mtail))))

           ;; --- Case R: range entirely inside the trie --------------
           ;; Locate the leaf holding element end-1, tracking its
           ;; first-element index (`rbase`) + occupancy (`rtot`); its
           ;; [rbase, end) fragment becomes the new tail, the trie keeps
           ;; [0, rbase) (start is 0, Case P).
           (wasm/let [rcur :- :i32 trie_block
                   rsh :- :i32 shift
                   rrem :- :i32 (wasm/- end 1)
                   rbase :- :i32 0
                   rtot :- :i32 tree_cnt]
             (wasm/block loc_done
               (wasm/loop loc_step
                 (wasm/br-if loc_done (wasm/zero? rsh))
                 (wasm/let [rci :- :i32 (wasm/shr-u rrem rsh)
                         rcprev :- :i32 (wasm/shl rci rsh)]
                   (wasm/set! rtot (vec_strict_child_cnt rsh rtot rci))
                   (wasm/set! rbase (wasm/+ rbase rcprev))
                   (wasm/set! rrem (wasm/- rrem rcprev))
                   (wasm/set! rcur (vec_slot_child rcur rci)))
                 (wasm/set! rsh (wasm/- rsh 5))
                 (wasm/br loc_step)))
             (wasm/let [frag_lo :- :i32
                       (wasm/if (wasm/> start rbase) start rbase)
                     rtail_len :- :i32 (wasm/- end frag_lo)
                     rtail :- :i32
                       (wasm/if (wasm/bit-and (wasm/= frag_lo rbase)
                                        (wasm/= end (wasm/+ rbase rtot)))
                         rcur   ;; exact whole leaf — share the block
                         (vec_copy_leaf_range rcur
                                              (wasm/- frag_lo rbase)
                                              (wasm/- end rbase)))]
               (wasm/when (wasm/< rtail 0) (wasm/return rtail))
               ;; Trie part empty — tail-only result.
               (wasm/when (wasm/= start frag_lo)
                 (wasm/return (write_vec_root k 0 rtail_len rtail 0)))
               (wasm/let [rright :- :i32
                         (vec_slice_right trie_block shift
                                          frag_lo tree_cnt)]
                 (wasm/when (wasm/< rright 0) (wasm/return rright))
                 (wasm/return
                   (vec_slice_finish k shift rright
                                     rtail_len rtail)))))
           (wasm/unreachable))))

     ;; ── vec_from_slots (c-speed U2.1 K6d; PLAN.md §3 Unit 2's vec.vs row, vs/bench/runs-2026-11-05/cspeed/PLAN.md) ──
     ;; vec_from_slots(slots, n) — a fresh vector of the n element SLOTS at slots, slots + EXTCID_CORE, … (each an
     ;; element's 64-B core as eve.vs slot_store writes it: the slot names the element's block, its image the element's
     ;; — invariant J, an element is always a block), built in one call in THE CANONICAL RE-PACK's strict shape (vec_pack):
     ;; the tail its last ((n − 1) & 31) + 1 elements, the trie the rest, vec_strict_shift(T) levels deep, every node
     ;; left-packed — the shape the vec_conj chain over the same elements makes, so the same seals. Each leaf is fresh
     ;; (alloc_vec_leaf: its slots copied in, as vec_copy_run copies a source leaf's, its digest made over them), each
     ;; interior node built after its children and sealed after its slots (vec_build_strict's order), the root by
     ;; write_vec_root. n ≤ 0: an empty vector. A negative answer is the allocator's failure.
     ;; _vfs_leaf(src, cnt, w) → a leaf holding the cnt elements at src, its digest made (vec_strict_leaf's fresh arm).
     ;; w = 0: src holds 64-B SLOTS, copied in; w = 1: src holds 4-B element OFFSETS (vec_from_offs), each slot_store'd
     ;; into its slot as vec_conj_lin stores an element
     (wasm/defn- _vfs_leaf [src cnt w]
       (wasm/let [lf :- :i32 (alloc_vec_leaf cnt)
               i :- :i32 0]
         (wasm/when (wasm/< lf 0) (wasm/return lf))
         (wasm/when (wasm/zero? w)
           (wasm/memory-copy (vec_slot_addr lf 0) src (wasm/* cnt (wasm/global-get EXTCID_CORE)) :memory data))
         (wasm/when w
           (wasm/block d
             (wasm/loop l
               (wasm/br-if d (wasm/>= i cnt))
               (slot_store (vec_slot_addr lf i) (wasm/i32-load (wasm/+ src (wasm/shl i 2)) :memory data))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br l))))
         (vec_leaf_hash lf 0 cnt)
         lf))
     ;; _vfs_build(src, sh, cnt, w) → the strict subtree at shift sh of the cnt elements at src: a leaf at shift 0, else a
     ;; fresh node whose children, packed from slot 0, hold 2^sh elements each (the last the rest) — vec_build_strict's
     ;; walk over a flat source (w as _vfs_leaf: the source's stride is a slot's 64 B or an offset's 4)
     (wasm/defn- _vfs_build [src sh cnt w]
       (wasm/let [node :- :i32 0
               per :- :i32 0
               i :- :i32 0
               c :- :i32 0
               child :- :i32 0]
         (wasm/when (wasm/zero? sh) (wasm/return (_vfs_leaf src cnt w)))
         (wasm/set! node (alloc_vec_node))
         (wasm/when (wasm/< node 0) (wasm/return node))
         (wasm/set! per (wasm/shl 1 sh))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/<= cnt 0))
             (wasm/set! c (wasm/if (wasm/< cnt per) cnt per))
             (wasm/set! child (_vfs_build src (wasm/- sh 5) c w))
             (wasm/when (wasm/< child 0) (wasm/return child))
             (slot_store (vec_slot_addr node i) child)
             (wasm/set! src (wasm/+ src (wasm/* c (wasm/if w 4 (wasm/global-get EXTCID_CORE)))))
             (wasm/set! cnt (wasm/- cnt c))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (seal_block node (wasm/global-get VEC_NODE_PAYLOAD))
         node))
     (wasm/defn- _vf_root [slots n w]
       (wasm/let [tl :- :i32 0
               t :- :i32 0
               sh :- :i32 0
               tail :- :i32 0
               trie :- :i32 0]
         (wasm/when (wasm/<= n 0) (wasm/return (vec_create)))
         (wasm/set! tl (wasm/+ (wasm/bit-and (wasm/- n 1) 31) 1))
         (wasm/set! t (wasm/- n tl))
         (wasm/set! tail (_vfs_leaf (wasm/+ slots (wasm/* t (wasm/if w 4 (wasm/global-get EXTCID_CORE)))) tl w))
         (wasm/when (wasm/< tail 0) (wasm/return tail))
         (wasm/when (wasm/zero? t) (wasm/return (write_vec_root n 0 tl tail 0)))
         (wasm/set! sh (vec_strict_shift t))
         (wasm/set! trie (_vfs_build slots sh t w))
         (wasm/when (wasm/< trie 0) (wasm/return trie))
         (write_vec_root n sh tl tail trie)))
     (wasm/defn vec_from_slots [slots n] (_vf_root slots n 0))
     ;; vec_from_offs(offs, n) — a fresh vector of the n elements whose block offsets are the i32s at offs, offs + 4, …
     ;; (a builder's value slots, program_runtime.vs accvec: persistent! of a transient) in vec_from_slots' strict shape,
     ;; under this thread's defer flag as vec_conj_lin runs (THE PENDING VECTOR SEAL: every leaf, node and the root left
     ;; pending), so the vector — its shape, its slots, its seals when asked — is the one n vec_conj_lin pushes onto a
     ;; fresh root make. P9 vec-conj (2026-12-03; GEOMEAN-LEVERS §4.2: persistent! 30 % of the row): one call over the
     ;; builder's array, not n linear conjs, each with its owner guard, count read and tail-slot test. Nothing is
     ;; counted here (vec_conj_lin's uncounted root: its first holder's publish counts the whole tree); the root's
     ;; linear-owner marker is write_vec_root's 0, so a later vec_conj_lin onto it frees nothing it clones (a leak, never
     ;; a free). A negative answer is the allocator's failure.
     (wasm/defn vec_from_offs [offs n]
       (wasm/let [prev :- :i32 (eve_defer_seal_set 1)
               r :- :i32 (_vf_root offs n 1)]
         (wasm/drop (eve_defer_seal_set prev))
         r))

   ])

;; ================================================================
;; THE CANONICAL-FORM VERIFIER, vectors (MD-2; hamt.vs THE CANONICAL-FORM VERIFIER holds the reason codes, the modes,
;; the work block and eve_check_canonical, which dispatches here). A vector is canonical in the one shape vec_conj
;; builds for its count (and vec_transient / vec_conj_lin / vec_pop / vec_assoc_n leave — MD-0's C3 rows):
;;   - the tail holds count − T elements, T = 32 · ⌊(count − 1) / 32⌋ (the trie's), so 1..32 of them, none when empty;
;;   - the trie is empty while T = 0, one leaf of 32 at shift 0 while T = 32 (vec_conj C1), and otherwise rooted at
;;     the least multiple of 5 with T ≤ 32 << shift (C3 grows the root exactly when the trie passes that);
;;   - every node is strict (flags and pad zero) and left-packed: a node at shift s
;;     holding t elements has ⌈t / (32 << (s − 5))⌉ children, each full but the last — a leaf (s = 0) its t elements;
;;   - every occupied slot below the last names its child (no hole) and carries the child's image; an empty slot is
;;     EXTCID_CORE zero bytes.
(def canon-body
  '[
     ;; _vcc_shift(t) → the trie shift vec_conj gives T = t elements: 0 for one leaf, else the least multiple of 5 with
     ;; t ≤ 32 << shift (bounded at 30: 32 << 30 is past every i32 count)
     (wasm/defn- _vcc_shift [t]
       (wasm/let [s :- :i32 5]
         (wasm/when (wasm/<=u t 32) (wasm/return 0))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u s 30))
             (wasm/br-if d (wasm/<=u t (wasm/shl 32 s)))
             (wasm/set! s (wasm/+ s 5))
             (wasm/br l)))
         s))

     ;; _vcc_node(w, n, sh, t) → the check of vec node n at shift sh holding t elements (sh -1: its level unknown — the
     ;; node alone, eve_block_adopt's): its CID and tag, strict with flags and pad zero,
     ;; its seal, its occupancy t's share (CANON_COUNT), no hole below its last occupied slot, each slot its child's
     ;; image and, deep, each child checked: an interior's a node holding its share, a leaf's an element (_cc_coll)
     (wasm/defn- _vcc_node [w n sh t]
       (wasm/let [flags :- :i32 (wasm/i32-load (wasm/+ n (wasm/global-get VEC_NODE_FLAGS_OFF)) :memory data)
               k :- :i32 0
               full :- :i32 0
               i :- :i32 0
               s :- :i32 0
               c :- :i32 0
               x :- :i32 0]
         (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ n 256) :memory data) (wasm/global-get T_VEC)) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/not= (wasm/i64-load n :memory data) (wasm/global-get VEC_NODE_CID_LO)) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/not= (wasm/i64-load (wasm/+ n 8) :memory data) (wasm/global-get VEC_NODE_CID_HI)) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when flags (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/i32-load (wasm/+ n (wasm/+ (wasm/global-get VEC_NODE_FLAGS_OFF) 4)) :memory data) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (_cc_deep w)
           (wasm/set! x (_cc_seal w n))
           (wasm/when x (wasm/return x)))
         (wasm/set! k (vec_node_occupied n))
         (wasm/when (wasm/>= sh 0)
           (wasm/when (wasm/> sh 0)
             (wasm/set! full (wasm/shl 32 (wasm/- sh 5))))
           (wasm/when (wasm/not= k (wasm/if (wasm/zero? sh) t (wasm/div-u (wasm/+ t (wasm/- full 1)) full)))
             (wasm/return (wasm/global-get CANON_COUNT))))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i k))
             (wasm/set! s (vec_slot_addr n i))
             (wasm/set! c (eve_slot_resolve s))
             (wasm/when (wasm/zero? c) (wasm/return (wasm/global-get CANON_NIL_CHILD)))
             (wasm/if (wasm/< c 0)
               (wasm/do (wasm/set! x (_cc_missing w))
                        (wasm/when x (wasm/return x)))
               (wasm/do
                 (wasm/set! x (_cc_slot w s c))
                 (wasm/when x (wasm/return x))
                 (wasm/when (_cc_deep w)
                   (wasm/when (wasm/> sh 0)
                     (wasm/set! x (_vcc_node w c (wasm/- sh 5)
                                             (wasm/if (wasm/<u i (wasm/- k 1)) full (wasm/- t (wasm/* (wasm/- k 1) full))))))
                   (wasm/when (wasm/zero? sh)
                     (wasm/set! x (_cc_coll w c)))
                   (wasm/when x (wasm/return x)))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         0))

     ;; _vcc_root(w, r) → the check of vec root r: its CID and tag; its seal; its tail length and shift the ones its
     ;; count names (CANON_COUNT / CANON_LAYOUT); an empty tail / trie a zero slot; each present one a resident node carrying its image, checked
     ;; deep for its share
     (wasm/defn- _vcc_root [w r]
       (wasm/let [cnt :- :i32 (wasm/i32-load (wasm/+ r (wasm/global-get VEC_COUNT_OFF)) :memory data)
               sh :- :i32 (wasm/i32-load (wasm/+ r (wasm/global-get VEC_SHIFT_OFF)) :memory data)
               tl :- :i32 (wasm/i32-load (wasm/+ r (wasm/global-get VEC_TAIL_LEN_OFF)) :memory data)
               t :- :i32 0
               s :- :i32 0
               c :- :i32 0
               x :- :i32 0]
         (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ r 256) :memory data) (wasm/global-get T_VEC)) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/not= (wasm/i64-load (wasm/+ r 8) :memory data) (wasm/global-get VEC_ROOT_CID_HI)) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (_cc_deep w)
           (wasm/set! x (_cc_seal w r))
           (wasm/when x (wasm/return x)))
         (wasm/when (wasm/< cnt 0) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when cnt (wasm/set! t (wasm/bit-and (wasm/- cnt 1) -32)))
         (wasm/when (wasm/bit-or (wasm/not= tl (wasm/- cnt t)) (wasm/not= sh (_vcc_shift t)))
           (wasm/when (wasm/not= tl (wasm/- cnt t)) (wasm/return (wasm/global-get CANON_COUNT)))
           (wasm/return (wasm/global-get CANON_LAYOUT)))
         ;; the tail, then the trie
         (wasm/set! s (wasm/+ r (wasm/global-get VEC_TAIL_OFF)))
         (wasm/block tdone
           (wasm/loop twice
             (wasm/set! c (eve_slot_resolve s))
             (wasm/if (wasm/zero? (wasm/if (wasm/= s (wasm/+ r (wasm/global-get VEC_TAIL_OFF))) tl t))
               ;; nothing there: the slot all EXTCID_CORE bytes zero (vec_create / write_vec_root write it so)
               (wasm/do (wasm/when c (wasm/return (wasm/global-get CANON_LAYOUT)))
                        (wasm/when (wasm/zero? (_slot_zero s)) (wasm/return (wasm/global-get CANON_LAYOUT))))
               (wasm/do
                 (wasm/when (wasm/zero? c) (wasm/return (wasm/global-get CANON_NIL_CHILD)))
                 (wasm/if (wasm/< c 0)
                   (wasm/do (wasm/set! x (_cc_missing w))
                            (wasm/when x (wasm/return x)))
                   (wasm/do
                     (wasm/set! x (_cc_slot w s c))
                     (wasm/when x (wasm/return x))
                     (wasm/when (_cc_deep w)
                       (wasm/set! x (wasm/if (wasm/= s (wasm/+ r (wasm/global-get VEC_TAIL_OFF)))
                                      (_vcc_node w c 0 tl)
                                      (_vcc_node w c sh t)))
                       (wasm/when x (wasm/return x)))))))
             (wasm/br-if tdone (wasm/= s (wasm/+ r (wasm/global-get VEC_TRIE_OFF))))
             (wasm/set! s (wasm/+ r (wasm/global-get VEC_TRIE_OFF)))
             (wasm/br twice)))
         0))

     ;; vec_check_canonical(root) → eve_check_canonical over the vec root, every block required here (CANON_M_STRICT);
     ;; CANON_LAYOUT for a block that is not a vec root
     (wasm/defn vec_check_canonical [root]
       (wasm/when (wasm/zero? (_cc_headed root)) (wasm/return (wasm/global-get CANON_LAYOUT)))
       (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ root 256) :memory data) (wasm/global-get T_VEC)) (wasm/return (wasm/global-get CANON_LAYOUT)))
       (wasm/when (wasm/not= (wasm/i64-load root :memory data) (wasm/global-get VEC_ROOT_CID_LO)) (wasm/return (wasm/global-get CANON_LAYOUT)))
       (eve_check_canonical root (wasm/global-get CANON_M_STRICT)))
   ])
