;; list.vs — persistent linked list.
;;
;; Block layout (ExtCID v3, aegis/docs/extcid-v3/FORMAT.md; every width and offset of the header and the slot is
;; extcid.vs's name):
;;
;;   off   0..255   the own header (EXTCID_OWN): the 64-B core (type-CID placeholder LIST_*_CID @0, INNER_OFFSET @16,
;;                  VERSION 3 @22, FLAGS @24, SHA-256 @32 by seal_block) and the extension band 64..255, zero (a list
;;                  block is never a record: invariant G)
;;   off 256        type-tag = T_LIST (0x13)    ← eve.vs T_LIST
;;   off 257..N     payload
;;
;; Root block (payload 68 B → root total 325 B → class 7 = 576 B, the metadata word past the seal):
;;   off 257..260   count        i32
;;   off 261..324   head slot    64 B (EXTCID_CORE; all-zero when count == 0)
;;   off 332..335   metadata     i32 (LIST_META_OFF; hamt.vs ROOT_META_OFF's offset), outside the sealed payload
;;
;; Node block (payload 132 B → node total 389 B → class 7):
;;   off 257..260   vlen         i32 — EXTCID_CORE: the value region is one slot
;;   off 261..324   next slot    64 B (all-zero at the tail)
;;   off 325..388   value slot   64 B — the ELEMENT, by reference (R-A3.7, A0's Q1 ruling 2026-10-23): the element's
;;                  64-B core as slot_store writes it, INNER_OFFSET its block (a box_i32, a string leaf, a map root,
;;                  any block), the SHA its image. Nothing of the element is copied into the node: a scalar is a block
;;                  the slot points at like any child (IMPL-PLAN R2), so `(first l)` IS the element's block.
;;
;; Block conventions:
;;   - Off 0..15 holds the LIST_ROOT/NODE_CID placeholders below: eve.vs's verify_invariant_b answers 1 on list
;;     blocks, and core.vs's type-byte dispatch reads the root's _LO half.
;;   - Each new block is sealed via `seal_block` before any parent references it — the eager-seal contract on
;;     parent → child references; every slot (head, next, value) is written whole by eve.vs `slot_store`, the child's
;;     image in it, so the node's seal binds its element and its tail by content.
;;
;; Exports:
;;   list_create               → new empty root
;;   list_count(root)          → i32
;;   list_head_off(root)       → node_off (0 if empty)
;;   list_node_next(node)      → node_off (0 if tail)
;;   list_node_ref(node)       → the element block
;;   list_node_vlen(node)      → the element block's byte size
;;   list_node_val_off(node)   → the element block
;;   list_conj_ref(root, blk)  → new_root (prepend blk)
;;   list_conj_off(root, blk)  → new_root (the same: the value-return ABI's name)
;;   list_first(root, out_off) → vlen or -1 (copies the head element's block bytes → out_off)
;;   list_first_off(root)      → elt_off | NIL_off (value-return ABI;
;;                               offset-returning head reader)
;;   list_rest(root)           → new_root (tail; empty root if cnt≤1)

(ns vs.kernel.wasm.list {:vs/lang true})

(def body
  '[
     ;; Placeholder type-CIDs at off 0..15 — see hamt.vs header for
     ;; the rationale (as vec.vs does; keeps verify_invariant_b
     ;; in eve.vs returning 1 on fresh list roots + nodes).
     (wasm/global LIST_ROOT_CID_LO :- :i64 1229782938247303441N)    ;; 0x1111...
     (wasm/global LIST_ROOT_CID_HI :- :i64 2459565876494606882N)    ;; 0x2222...
     (wasm/global LIST_NODE_CID_LO :- :i64 3689348814741910323N)    ;; 0x3333...
     (wasm/global LIST_NODE_CID_HI :- :i64 4919131752989213764N)    ;; 0x4444...

     ;; Root field offsets (the own header + the 1-B type-tag = 257 B before the payload).
     (wasm/global LIST_COUNT_OFF   257)
     (wasm/global LIST_HEAD_OFF    261)
     (wasm/global LIST_ROOT_PAYLOAD 68)    ;; count(4) + head slot(EXTCID_CORE)
     (wasm/global LIST_ROOT_SIZE    325)   ;; 257 + LIST_ROOT_PAYLOAD
     ;; the root's METADATA slot (UP1 A5): past the sealed payload, inside the class-7 block — hamt.vs ROOT_META_OFF's
     ;; offset and contract (0 = none, written 0 by every fresh root)
     (wasm/global LIST_META_OFF     332)
     ;; the root HASH-WORD cache (Merkle Phase 3b, re-homed to the v3
     ;; layout by the re-composition): the cached int32 `hash` result +
     ;; its validity byte, past the metadata slot, still inside the
     ;; class-7 block and OUTSIDE the sealed payload — a cache write never
     ;; perturbs the root SHA. Every fresh root writes both 0
     ;; (init_list_root_block); program_runtime hash_raw consults and stores
     ;; them. Lists have no transient form, so the init zeroing is the only
     ;; hygiene the kind needs.
     (wasm/global LIST_HASH_OFF     336)
     (wasm/global LIST_HASH_FLAG_OFF 340)

     ;; Node field offsets (the value slot begins past the next slot: 261 + EXTCID_CORE).
     (wasm/global LNODE_VLEN_OFF     257)
     (wasm/global LNODE_NEXT_OFF     261)
     (wasm/global LNODE_HEADER_SIZE  325)

     ;; -------- Private helpers --------

     ;; init_list_root_block — initialize a freshly-allocated root
     ;; block: ExtCID inline header + LIST_ROOT_CID placeholder at
     ;; off 0..15 (overwrites page-CID slot) + type-tag T_LIST at
     ;; off 256.
     (wasm/defn- init_list_root_block {:return :none} [block]
       (init_block_extcid block)
       (wasm/i64-store (wasm/+ block 0) (wasm/global-get LIST_ROOT_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8) (wasm/global-get LIST_ROOT_CID_HI) :memory data)
       (write_block_type_tag block (wasm/global-get T_LIST))
       (wasm/i32-store (wasm/+ block (wasm/global-get LIST_META_OFF)) 0 :memory data)
       (wasm/i32-store (wasm/+ block (wasm/global-get LIST_HASH_OFF)) 0 :memory data)
       (wasm/i32-store8 (wasm/+ block (wasm/global-get LIST_HASH_FLAG_OFF)) 0 :memory data))

     ;; init_list_node_block — same shape as init_list_root_block but
     ;; with the LIST_NODE_CID placeholder at off 0..15 so a node
     ;; carries a distinct off-0 pattern from a root. Both still use
     ;; the single T_LIST type-tag at off 256 (matches JS, which
     ;; doesn't distinguish at the type-tag level — structural
     ;; position determines kind).
     (wasm/defn- init_list_node_block {:return :none} [block]
       (init_block_extcid block)
       (wasm/i64-store (wasm/+ block 0) (wasm/global-get LIST_NODE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8) (wasm/global-get LIST_NODE_CID_HI) :memory data)
       (write_block_type_tag block (wasm/global-get T_LIST)))

     ;; write_list_extcid_local — a parent's slot referencing child_block: eve.vs slot_store writes the whole 64-B
     ;; slot (page-CID, INNER_OFFSET, VERSION 3, FLAGS = ACTIVE | the child's seal-equality bits, the child's image)
     ;; and nothing past it. Caller must have already seal_block'd child_block.
     (wasm/defn- write_list_extcid_local {:return :none}
         [slot_off child_block]
       (slot_store slot_off child_block))

     ;; read_extcid_block_off — the slot's child block, 0 if its ACTIVE flag (FLAGS bit 0) is clear.
     (wasm/defn- read_extcid_block_off [slot_off]
       (wasm/when (wasm/zero? (wasm/bit-and (wasm/i32-load (wasm/+ slot_off (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                            (wasm/global-get EXTCID_F_ACTIVE)))
         (wasm/return 0))
       (eve_slot_child slot_off))

     ;; alloc_list_root — fresh root block, class 7 (576 B holds the 325-B sealed root and the metadata word @332).
     ;; Caller writes count + the head slot + seals.
     (wasm/defn- alloc_list_root []
       (wasm/let [block :- :i32 (alloc_block 7)]   ;; class 7 = 576 B
         (wasm/when (wasm/< block 0) (wasm/return block))
         (init_list_root_block block)
         block))

     ;; -------- Public API --------

     (wasm/defn list_create []
       (wasm/let [root :- :i32 (alloc_list_root)]
         (wasm/when (wasm/< root 0) (wasm/return root))
         (wasm/i32-store (wasm/+ root (wasm/global-get LIST_COUNT_OFF))
                      0 :memory data)
         ;; the empty head slot: all 64 bytes zero (its value, written whole)
         (wasm/memory-fill (wasm/+ root (wasm/global-get LIST_HEAD_OFF))
                        0 (wasm/global-get EXTCID_CORE) :memory data)
         ;; Seal: the image is [type_tag][count][the head slot's image] (eve.vs seal_block).
         (seal_block root (wasm/global-get LIST_ROOT_PAYLOAD))
         root))

     (wasm/defn list_count [root]
       (wasm/i32-load (wasm/+ root (wasm/global-get LIST_COUNT_OFF)) :memory data))

     (wasm/defn list_head_off [root]
       (read_extcid_block_off (wasm/+ root (wasm/global-get LIST_HEAD_OFF))))

     (wasm/defn list_node_next [node]
       (read_extcid_block_off (wasm/+ node (wasm/global-get LNODE_NEXT_OFF))))

     ;; ── the element, BY REFERENCE ─────────────────────────────────────
     ;; A node's value region is one 64-B slot naming the element's own block (R-A3.7 under A0's Q1 ruling,
     ;; 2026-10-23): a scalar is a block the slot points at like any child (IMPL-PLAN R2) — a box_i32, a string leaf, a
     ;; keyword, a collection root, a fn, an atom — so the element read back IS the block (`identical?` holds) and
     ;; consing is O(1). vlen is EXTCID_CORE in every node; no element's bytes are copied into a node (the v2 inline
     ;; copy — a bare `[int32_cid][i32]`, a wire form, a second copy of a collection root the retire walk does not
     ;; hold — is gone with its writer). MEASURED before the reference form existed (builder ed732af7): a node could
     ;; only copy, and `(loop … (cons [i i] o))` ran out of memory at 1,000.

     ;; the element block a node names (0 for a node whose value slot is not active)
     (wasm/defn list_node_ref [node]
       (read_extcid_block_off (wasm/+ node (wasm/global-get LNODE_HEADER_SIZE))))

     ;; a node's value length: its element block's byte size
     (wasm/defn list_node_vlen [node]
       (wasm/let [r :- :i32 (list_node_ref node)]
         (wasm/when (wasm/zero? r) (wasm/return 0))
         (list_block_byte_size r)))

     ;; a node's value: its element block
     (wasm/defn list_node_val_off [node]
       (list_node_ref node))

     ;; list_conj_ref — prepend the block `child` (its slot in the new node's value region, above). Returns a fresh root
     ;; block, or the negative alloc sentinel; old root is unaffected.
     (wasm/defn list_conj_ref [root child]
       (list_put root child))

     ;; list_put — the one node writer: a node whose value slot names `child` and whose next slot names the old head,
     ;; every field written (vlen, both slots), sealed, then a fresh root over it
     (wasm/defn- list_put [root child]
       (wasm/let [old_cnt :- :i32 (list_count root)
               old_head :- :i32 (list_head_off root)
               node_payload :- :i32 (wasm/+ (wasm/global-get LIST_ROOT_PAYLOAD) (wasm/global-get EXTCID_CORE))
               node :- :i32 0
               new_root :- :i32 0]
         (wasm/set! node (alloc_block (size_to_class (wasm/+ (wasm/global-get LNODE_HEADER_SIZE)
                                                             (wasm/global-get EXTCID_CORE)))))
         (wasm/when (wasm/< node 0) (wasm/return node))
         (init_list_node_block node)
         (wasm/i32-store (wasm/+ node (wasm/global-get LNODE_VLEN_OFF))
                      (wasm/global-get EXTCID_CORE) :memory data)
         ;; Link next = old head (or the all-zero slot if empty).
         (wasm/if (wasm/zero? old_head)
           (wasm/memory-fill (wasm/+ node (wasm/global-get LNODE_NEXT_OFF))
                          0 (wasm/global-get EXTCID_CORE) :memory data)
           (write_list_extcid_local
             (wasm/+ node (wasm/global-get LNODE_NEXT_OFF)) old_head))
         ;; The value: the element's slot, its image with it, so the node's seal (eve.vs _ser_walk images it as a slot)
         ;; is the value's content: equal lists of equal values key alike
         (write_list_extcid_local (wasm/+ node (wasm/global-get LNODE_HEADER_SIZE)) child)
         ;; Seal the new node before any parent references it.
         (seal_block node node_payload)
         ;; Allocate new root pointing at the new head node.
         (wasm/set! new_root (alloc_list_root))
         (wasm/when (wasm/< new_root 0) (wasm/return new_root))
         (wasm/i32-store (wasm/+ new_root (wasm/global-get LIST_COUNT_OFF))
                      (wasm/+ old_cnt 1) :memory data)
         (write_list_extcid_local
           (wasm/+ new_root (wasm/global-get LIST_HEAD_OFF)) node)
         ;; Seal the new root.
         (seal_block new_root (wasm/global-get LIST_ROOT_PAYLOAD))
         new_root))

     ;; list_first — copy the head element's block bytes (list_node_vlen of them) to out_off in $data. Returns vlen on
     ;; hit, -1 on empty list.
     (wasm/defn list_first [root out_off]
       (wasm/let [head :- :i32 (list_head_off root)
               vlen :- :i32 0
               val_off :- :i32 0]
         (wasm/when (wasm/zero? head) (wasm/return -1))
         (wasm/set! vlen (list_node_vlen head))
         (wasm/set! val_off (list_node_val_off head))
         (wasm/when vlen
           (wasm/memory-copy out_off val_off vlen :memory data))
         vlen))

     ;; list_rest — drop the head. Returns a fresh empty root if the
     ;; input list has count ≤ 1; otherwise a fresh root whose head
     ;; points at the old head's `next`.
     (wasm/defn list_rest [root]
       (wasm/let [cnt :- :i32 (list_count root)
               head :- :i32 0
               next_off :- :i32 0
               new_root :- :i32 0]
         (wasm/when (wasm/<= cnt 1) (wasm/return (list_create)))
         (wasm/set! head (list_head_off root))
         (wasm/set! next_off (list_node_next head))
         (wasm/set! new_root (alloc_list_root))
         (wasm/when (wasm/< new_root 0) (wasm/return new_root))
         (wasm/i32-store (wasm/+ new_root (wasm/global-get LIST_COUNT_OFF))
                      (wasm/- cnt 1) :memory data)
         (wasm/if (wasm/zero? next_off)
           (wasm/memory-fill (wasm/+ new_root (wasm/global-get LIST_HEAD_OFF))
                          0 (wasm/global-get EXTCID_CORE) :memory data)
           (write_list_extcid_local
             (wasm/+ new_root (wasm/global-get LIST_HEAD_OFF)) next_off))
         ;; THE PENDING LIST SEAL (eve.vs, P5 seal at the crossing): the root's SHA written PENDING (32 zero bytes, every
         ;; byte of it initialized here), sealed by whatever first needs its digest (list_seal_pending). The next node it
         ;; points at was sealed when list_put made it.
         (wasm/memory-fill (wasm/+ new_root (wasm/global-get EXTCID_SHA_OFF)) 0 (wasm/global-get EXTCID_SHA_SIZE) :memory data)
         new_root))

     ;; ============================================================
     ;; list_first_off (value-return ABI) —
     ;; the resolve-to-offset reader for lists.
     ;; ============================================================
     ;;
     ;;   list_first_off(root) → elt_off | NIL_off
     ;;
     ;; The ROOT's head slot names the head NODE (list_head_off); the node's value slot names the element's block
     ;; (list_node_val_off), which is returned as it is — a box_i32, a string leaf, a collection root: the element's own
     ;; block, never a copy and never a bare value. A zero head is the empty list, answered with the NIL block (as
     ;; vec_nth_off's miss). Nothing is staged.
     ;;
     ;; Round-trip-stable body shape: VOID-tail convention (let bindings →
     ;; void `wasm/when` sentinels each `(wasm/return …)` → terminal
     ;; `(wasm/unreachable)`), exactly the vec_nth_off / runtime.vs convention
     ;; so the WAT-text fixpoint holds.

     ;; list_first_nil — alloc a 16-B NIL value block (class 2), stamp the
     ;; NIL value-block CID at off 0 (empty payload, the eve type
     ;; system's singleton), return it. The miss return for list_first_off
     ;; (empty list). On alloc failure propagates the negative sentinel
     ;; unchanged. Same as vec.vs vec_nth_nil.
     (wasm/defn- list_first_nil []
       (wasm/let [nil_block :- :i32 (alloc_block 2)]
         (wasm/when (wasm/< nil_block 0) (wasm/return nil_block))
         (eve_nil_cid nil_block)
         (wasm/return nil_block)
         (wasm/unreachable)))

     (wasm/defn list_first_off [root]
       (wasm/let [head :- :i32 (list_head_off root)]
         ;; The empty list (no head node) → NIL.
         (wasm/when (wasm/zero? head) (wasm/return (list_first_nil)))
         ;; The block the head node's value slot names.
         (wasm/return (list_node_val_off head))
         (wasm/unreachable)))

     ;; list_block_byte_size — the FULL allocated byte size of the block at `off` (list_node_vlen's answer, list_first's
     ;; copy length), read from its bitmap page header (PHV2_BLOCK_SIZE i32 @ page+24; alloc.vs). Pages are
     ;; REGION_SIZE(1 MB)-aligned after HEADER_SIZE(64 KB), so page = 65536 + ((off-65536)/1048576)*1048576. A CLASS-15
     ;; page (the coalescing page every block past 10,240 B lives on, alloc.vs alloc_coalesc_page) holds the NOMINAL
     ;; block size 1 in that header word -- it is variable-size -- so its size is its DESCRIPTOR's BLOCK_CAPACITY, found
     ;; the way retire.vs rt_is_retired finds it (find_desc_by_data_off over the page's table); MEASURED kernel-direct
     ;; when this sized the v2 inline copy (kernel_direct.py listc15: a 10,248-B struct read as one byte). An offset the
     ;; page's table does not name (an interior pointer, a stale one) and a region WITHOUT the page magic (the base or
     ;; the middle of a MULTI-REGION block -- program_runtime.vs alloc_sized past 983,040 B writes no page header, and
     ;; its "header word" @+24 is the value's own payload; kernel_direct.py listmr) have no block size to read: they
     ;; answer REGION_SIZE.
     (wasm/defn- list_block_byte_size [off]
       (wasm/let [page :- :i32
                 (wasm/+ 65536
                      (wasm/* (wasm/div-u (wasm/- off 65536) 1048576) 1048576))
               dt_abs :- :i32 0
               idx :- :i32 0]
         (wasm/when (wasm/not= (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_MAGIC)) :memory data)
                               (wasm/global-get PAGE_MAGIC))
           (wasm/return (wasm/global-get REGION_SIZE)))
         (wasm/when (wasm/= (read_class_idx page) (wasm/global-get OVERFLOW_CLASS))
           (wasm/set! dt_abs (wasm/+ page (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_BM_OFF)) :memory data)))
           (wasm/set! idx (find_desc_by_data_off dt_abs
                            (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data)
                            (wasm/- off (wasm/+ page (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_DATA_OFF)) :memory data)))))
           (wasm/when (wasm/>= idx 0)
             (wasm/return (desc_load dt_abs
                                     (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_TOTAL_BLOCKS)) :memory data)
                                     idx (wasm/global-get DESC_BLOCK_CAPACITY))))
           (wasm/return (wasm/global-get REGION_SIZE)))
         (wasm/return (wasm/i32-load (wasm/+ page 24) :memory data))
         (wasm/unreachable)))

     ;; ============================================================
     ;; list_conj_off (value-return ABI writer) —
     ;; the offset-taking list prepend, inverse of list_first_off's resolve.
     ;; ============================================================
     ;;
     ;;   list_conj_off(root, val_off) → new_root
     ;;
     ;;   root    : slab offset of a LIST root block.
     ;;   val_off : slab offset of the VALUE block to prepend.
     ;;   result  : the new list root (a slab offset), or a negative
     ;;             alloc_block sentinel on allocation failure.
     ;;
     ;; The element is held by reference (list_conj_ref): its block is what list_first_off gives back.
     ;;
     ;; Round-trip-stable body shape: VOID-tail convention (no let bindings
     ;; needed → `(wasm/return …)` → terminal `(wasm/unreachable)`), exactly the
     ;; list_first_off / runtime.vs convention so the WAT-text fixpoint holds.
     (wasm/defn list_conj_off [root val_off]
       (wasm/return (list_put root val_off))
       (wasm/unreachable))

     ;; -------- Exports --------
   ])
