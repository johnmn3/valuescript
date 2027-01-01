;; hamt.vs — persistent hash-array-mapped trie (the kernel map).
;;
;; Kernel invariants this module keeps:
;;
;;   - a child slot is 64 B (EXTCID_CORE, extcid.vs) — ExtCID v3
;;     invariant D (aegis/docs/extcid-v3/FORMAT.md).
;;   - every block carries a 16-byte type-CID per invariant B.
;;   - alloc-then-write-direct under invariant A (no scratch, no
;;     stage-then-commit).
;;
;;   - hm_get publishes results via a caller-provided slab out-buffer
;;     (invariant A).
;;
;; ================================================================
;; Surface, in file order:
;;
;;   layout constants + primitive helpers + hm_count + hm_create;
;;   hm_get           (key-hash lookup path, structured-return via
;;                     caller out-buffer) and the value-return ABI
;;                     readers/writers (hm_get_off / hm_assoc_off /
;;                     hm_dissoc_off);
;;   hm_assoc         (node rebuild: replaced-value, data-to-child,
;;                     added-entry + alloc_bitmap_node), collision
;;                     nodes;
;;   hm_dissoc        (node rebuild: removed-entry, removed-child,
;;                     replaced-child);
;;   the transient HAMT; hm_dump_kv (full-tree flatten for dump/merge
;;   use); hm_keys / hm_vals; the canonical-form verifier.
;;
;; ================================================================
;;
;; Block layout (the same pattern as list.vs / vec.vs):
;;
;; Root block layout (325 B sealed → class 7 = 576 B):
;;   off   0..255  the own header (EXTCID_OWN): its 64-B core — type-CID
;;                 placeholder, INNER_OFFSET, VERSION 3, FLAGS, SHA-256 @32
;;                 — and the extension band 64..255 (EXT: an atom root's
;;                 stamp, a record's attestation; zero otherwise)
;;   off 256       type-tag = T_MAP (0xED)   ← eve.vs T_MAP
;;   off 257..260  count            i32 — total entries
;;   off 261..324  root child slot  64 B (EXTCID_CORE) → the bitmap node
;;   off 325       FLAG byte (ROOT_FLAGS_OFF)        ┐ outside the sealed
;;   off 328..331  unused (an edit id until Act 5 P1) │ payload (257..324)
;;   off 332..335  metadata (ROOT_META_OFF)           │
;;   off 336..     the array-map order (program_runtime)┘
;;
;; Bitmap node layout (header = 269 B before children/hashes/kv):
;;   off   0..255  the own header (EXTCID_OWN; extension zero: invariant G)
;;   off 256       type-tag = T_HAMT_NODE_BITMAP (0x01)
;;                                              ← eve.vs T_HAMT_NODE_BITMAP
;;   off 257..258  flags     u16 — (reserved)
;;   off 259..260  kv_total  u16 — byte length of kv region
;;   off 261..264  data_bm   u32 — bitmap of inline entries
;;   off 265..268  node_bm   u32 — bitmap of child-subtree slots
;;   off 269..     children  cc × 64 B (per-child slots, EXTCID_CORE)
;;                 hashes    dc × 16 B (key hashes for inline entries)
;;                 kv region variable: per entry [klen:i32 kbytes vlen:i32 vbytes]
;; Total node size = 269 + cc*64 + dc*16 + kv_total. Dispatch by
;; size_to_class.
;;
;; Placeholder type-CIDs: invariant B asserts
;; every block carries a non-zero 16-byte type-CID at off 0..15
;; (verify_invariant_b in eve.vs), so the init helpers below write
;; `MAP_ROOT_CID_LO/HI` / `HAMT_NODE_CID_LO/HI` there, as vec.vs does
;; with VEC_ROOT_CID. core.vs's type-byte dispatch reads the map
;; root's leading byte (0x99); the patterns are uniform-byte
;; placeholders chosen distinct from the other collections'
;; (0x55/0x66/0x77/0x88/0xAA/0xBB).
;;
;; Size classes: a 32-child bitmap node is 269 + 32*64 = 2317 B
;; before hashes/kv, which fits class 12 (3200 B); a node past every
;; bitmap class (inline entries with long keys) takes a class-15
;; coalescing block, and one past the u16 kv_total's 65,535 B gets -1
;; (node_class / alloc_node).
;;

(ns vs.kernel.wasm.hamt {:vs/lang true})

(def body
  '[
     ;; ============================================================
     ;; Layout constants
     ;; ============================================================

     ;; Key-hash slice size (xxhash3-128 is 16 bytes).
     (wasm/global HASH_SIZE  16)

     ;; HAMT structural constants.
     (wasm/global SHIFT_STEP 5)      ;; 32-way fan-out (2^5)
     (wasm/global MAX_SHIFT  125)    ;; 25 levels × 5 bits = 125 bits used

     ;; Placeholder type-CIDs written at off 0..15 of fresh blocks so
     ;; eve.vs's verify_invariant_b returns 1. Patterns chosen distinct
     ;; from VEC (0x5555/0x6666/0x7777/0x8888) and META (0xAAAA/0xBBBB).
     (wasm/global MAP_ROOT_CID_LO  :- :i64 -7378697629483820647N)   ;; 0x9999...
     (wasm/global MAP_ROOT_CID_HI  :- :i64 -3689348814741910324N)   ;; 0xCCCC...
     (wasm/global HAMT_NODE_CID_LO :- :i64 -2459565876494606883N)   ;; 0xDDDD...
     (wasm/global HAMT_NODE_CID_HI :- :i64 -1229782938247303442N)   ;; 0xEEEE...

     ;; Root block field offsets (payload after the 257-B
     ;; header: the 256-B own header + 1-B type-tag).
     (wasm/global ROOT_COUNT_OFF      257)   ;; i32 count
     (wasm/global ROOT_CHILD_OFF      261)   ;; the root child's 64-B slot (EXTCID_CORE)
     (wasm/global ROOT_PAYLOAD_SIZE   68)    ;; count(4) + the root child slot(EXTCID_CORE)
     (wasm/global ROOT_BLOCK_SIZE     325)   ;; 257 + ROOT_PAYLOAD_SIZE → class 7 (576 B)
     ;; Root FLAG byte (eve's hmSetFlag /
     ;; hmGetFlag: eve keeps HAMT_FLAG_SLABOBJECT in byte 1 of its root).
     ;; The kernel root has no pad, so the flag byte sits at
     ;; +325: inside the class-7 block (576 B), OUTSIDE the sealed payload
     ;; (257..324), so a flag write never perturbs the root's SHA. Every
     ;; fresh root writes it 0 explicitly (a reused block carries stale
     ;; bytes — rule 12 never scrubs on free); a REBUILT root does not
     ;; inherit it, exactly as eve's hmAssoc/hmDissoc write byte 1 = 0
     ;; on rebuild — the consumer that marks slab objects
     ;; stamps the finished map. Bit 0 is knc-flag-set (a knc SET is a
     ;; map root carrying it): it reaches a parent and a tkr key through
     ;; slot_store's image, not the SHA (eve.vs tier 1,
     ;; sim-fixes-3 F13c).
     (wasm/global ROOT_FLAGS_OFF      325)   ;; ROOT_BLOCK_SIZE: the first byte past the sealed root
     ;; Root METADATA slot (UP1 A5 — the operator's 2026-10-04 ruling: metadata works as in Clojure): an i32, the
     ;; collection's metadata map (0 = none), past the flag byte and +328 (a transient's edit id until Act 5 Phase 1, now
     ;; unused), inside the class-7 block, OUTSIDE the sealed payload — metadata never perturbs the root's SHA, so
     ;; `=`, `hash` and a key ignore it, as Clojure's do. Every fresh root writes it 0 (as the flag byte); the program
     ;; runtime's persistent writes carry it to the root they make ($meta_carry); retire.vs scans it.
     (wasm/global ROOT_META_OFF       332)
     ;; Root HASH-WORD cache (Merkle Phase 3b, re-homed to the v3 layout by
     ;; the re-composition): the root cached int32 `hash` result + its
     ;; validity byte in the block's last 8 bytes, still inside the class-7
     ;; block and OUTSIDE the sealed payload — a cache write never perturbs
     ;; the root SHA, exactly as the flag byte and the meta slot.
     ;; Every fresh root writes both 0 (init_map_root_block, below);
     ;; program_runtime hash_raw consults and stores them, persistent!
     ;; zeroes them again on publication, and a live transient (flag
     ;; bit 32) never consults or stores.
     (wasm/global ROOT_HASH_OFF 568)
     (wasm/global ROOT_HASH_FLAG_OFF 572)
     ;; Bitmap-node header offsets (after the 257-B header).
     (wasm/global NODE_FLAGS_OFF      257)   ;; u16 reserved
     (wasm/global NODE_KVTOTAL_OFF    259)   ;; u16
     (wasm/global NODE_DATA_BM_OFF    261)   ;; u32
     (wasm/global NODE_NODE_BM_OFF    265)   ;; u32
     (wasm/global NODE_CHILDREN_OFF   269)   ;; children region start
     ;; Node payload size = 12 (flags+kv_total+data_bm+node_bm) +
     ;;                     cc*EXTCID_CORE + dc*HASH_SIZE + kv_total.
     ;; Pre-children header: NODE_CHILDREN_OFF - EVE_BLOCK_PAYLOAD_OFF
     ;; = 269 - 257 = 12. Total payload (for seal_block):
     ;; 12 + cc*EXTCID_CORE + dc*HASH_SIZE + kv_total.
     (wasm/global NODE_HEADER_PAYLOAD  12)

     ;; The slot's fields (FORMAT.md §2.1) are extcid.vs's names; eve.vs slot_store writes a slot whole
     ;; (write_extcid_local below).

     ;; ============================================================
     ;; Bitmap + node-field primitives
     ;; ============================================================

     ;; popcount32 — population count: wasm's own i32.popcnt (THE GET'S DESCENT, P 2026-12-09: the parallel bit-sum it
     ;; replaces gave the same count in 12 ops where the instruction is one; alloc.vs already counts bitmap words with it).
     (wasm/defn popcount32 [x]
       (wasm/i32-popcnt x))

     ;; mask_hash — extract a 5-bit slice starting at `shift` bits into
     ;; the 128-bit key hash at `hash_off` (in $data).
     ;; BOUNDS CLAMP — matches eve's hash slicing. At the LAST digest
     ;; byte the `+1` neighbour lies OUTSIDE
     ;; the 16-byte digest, and an unconditional pair-load reads it: measured
     ;; over an all-zero digest with 0xA5 after it, that returned NONZERO at
     ;; shifts 124/125/126/127 (values differing run to run — uninitialised
     ;; neighbour bytes). So, like eve, the last byte is read alone;
     ;; `Math.min(byteIdx, len-1)` is `len-1` throughout that branch, since it
     ;; is only taken when `byteIdx >= len-1`.
     (wasm/defn mask_hash [hash_off shift]
       (wasm/let [byte_idx :- :i32 (wasm/shr-u shift 3)
               bit_off :- :i32 (wasm/bit-and shift 7)
               last_idx :- :i32 (wasm/- (wasm/global-get HASH_SIZE) 1)
               combined :- :i32 0]
         (wasm/if (wasm/>=u byte_idx last_idx)
           (wasm/set! combined
                   (wasm/i32-load8-u (wasm/+ hash_off last_idx) :memory data))
           (wasm/set! combined
                   (wasm/bit-or
                     (wasm/i32-load8-u (wasm/+ hash_off byte_idx) :memory data)
                     (wasm/shl (wasm/i32-load8-u (wasm/+ hash_off (wasm/+ byte_idx 1))
                                           :memory data) 8))))
         (wasm/bit-and (wasm/shr-u combined bit_off) 31)))

     ;; bitpos — 1-hot bit-index for a 5-bit slice.
     (wasm/defn bitpos [hash_off shift]
       (wasm/shl 1 (mask_hash hash_off shift)))

     ;; get_index — slot index (popcount of bitmap bits BELOW the target
     ;; bit) for a given 1-hot bit in a packed bitmap representation.
     (wasm/defn get_index [bitmap bit]
       (popcount32 (wasm/bit-and bitmap (wasm/- bit 1))))

     (wasm/defn- has_bit [bitmap bit]
       (wasm/not= (wasm/bit-and bitmap bit) 0))

     ;; Node field readers.

     (wasm/defn- read_data_bm [node]
       (wasm/i32-load (wasm/+ node (wasm/global-get NODE_DATA_BM_OFF)) :memory data))

     (wasm/defn- read_node_bm [node]
       (wasm/i32-load (wasm/+ node (wasm/global-get NODE_NODE_BM_OFF)) :memory data))

     ;; read_child_off — the `ci`-th child slot's referenced block_off.
     ;; Child slots live at NODE_CHILDREN_OFF + ci*EXTCID_CORE; each slot is
     ;; 64 bytes (FORMAT.md §2.1), resolved through its page-CID by
     ;; eve.vs eve_slot_child.
     (wasm/defn- read_child_off [node ci]
       (wasm/let [extcid_base :- :i32
                 (wasm/+ node (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
                                (wasm/* ci (wasm/global-get EXTCID_CORE))))]
         (eve_slot_child extcid_base)))

     ;; read_key_hash_off — absolute offset of the `di`-th 16 B key hash
     ;; in the node's hash region (immediately after the cc children).
     (wasm/defn- read_key_hash_off [node cc di]
       (wasm/+ node (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
                      (wasm/+ (wasm/* cc (wasm/global-get EXTCID_CORE))
                           (wasm/* di (wasm/global-get HASH_SIZE))))))

     ;; kv_start — absolute offset of the node's kv region (after cc
     ;; children + dc key hashes).
     (wasm/defn- kv_start [node cc dc]
       (wasm/+ node (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
                      (wasm/+ (wasm/* cc (wasm/global-get EXTCID_CORE))
                           (wasm/* dc (wasm/global-get HASH_SIZE))))))

     ;; hashes_equal — 16-byte equality, as two 8-byte words (THE GET'S DESCENT: the same 16 bytes compared, 1 when all
     ;; are equal; a byte loop of 16 compares and branches before. MEASURED before, pair 220fc409133a1236, perf
     ;; --call-graph dwarf of a multimethod loop over {:kind :a} (/dev/shm/p-prof/Gmm.data): 3.9 % of the loop)
     (wasm/defn- hashes_equal [a b]
       (wasm/bit-and (wasm/= (wasm/i64-load a :memory data) (wasm/i64-load b :memory data))
                     (wasm/= (wasm/i64-load (wasm/+ a 8) :memory data) (wasm/i64-load (wasm/+ b 8) :memory data))))

     ;; bytes_equal — arbitrary-length byte comparison: 8 bytes a step while 8 remain, then the tail a byte at a time — the
     ;; same bytes compared as the byte loop it replaces, none past len (THE GET'S DESCENT)
     (wasm/defn- bytes_equal [a b len]
       (wasm/let [i :- :i32 0]
         (wasm/block w
           (wasm/loop wl
             (wasm/br-if w (wasm/>u (wasm/+ i 8) len))
             (wasm/when (wasm/not= (wasm/i64-load (wasm/+ a i) :memory data)
                                   (wasm/i64-load (wasm/+ b i) :memory data))
               (wasm/return 0))
             (wasm/set! i (wasm/+ i 8))
             (wasm/br wl)))
         (wasm/block d
           (wasm/loop cmp
             (wasm/br-if d (wasm/>=u i len))
             (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ a i) :memory data)
                             (wasm/i32-load8-u (wasm/+ b i) :memory data))
               (wasm/return 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br cmp)))
         1))

     ;; skip_to_kv — walk `di` kv entries from `kv_base`. Each entry
     ;; is [klen:i32 kbytes vlen:i32 vbytes].
     (wasm/defn- skip_to_kv [kv_base di]
       (wasm/let [off :- :i32 kv_base
               i :- :i32 0
               klen :- :i32 0
               vlen :- :i32 0]
         (wasm/block d
           (wasm/loop step
             (wasm/br-if d (wasm/>=u i di))
             (wasm/set! klen (wasm/i32-load off :memory data))
             (wasm/set! off (wasm/+ off (wasm/+ 4 klen)))
             (wasm/set! vlen (wasm/i32-load off :memory data))
             (wasm/set! off (wasm/+ off (wasm/+ 4 vlen)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         off))

     ;; ============================================================
     ;; Helpers
     ;; ============================================================

     ;; init_map_root_block — initialize a freshly-allocated root
     ;; block: ExtCID inline header + MAP_ROOT_CID placeholder at
     ;; off 0..15 (overwriting the page-CID slot) + type-tag T_MAP
     ;; at off 256. The off-0 CID write keeps verify_invariant_b
     ;; happy and mirrors vec.vs init_vec_root_block.
     (wasm/defn- init_map_root_block {:return :none} [block]
       (init_block_extcid block)
       (wasm/i64-store (wasm/+ block 0) (wasm/global-get MAP_ROOT_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8) (wasm/global-get MAP_ROOT_CID_HI) :memory data)
       (write_block_type_tag block (wasm/global-get T_MAP))
       (wasm/i32-store8 (wasm/+ block (wasm/global-get ROOT_FLAGS_OFF)) 0 :memory data)
       (wasm/i32-store (wasm/+ block (wasm/global-get ROOT_META_OFF)) 0 :memory data)
       (wasm/i32-store (wasm/+ block (wasm/global-get ROOT_HASH_OFF)) 0 :memory data)
       (wasm/i32-store8 (wasm/+ block (wasm/global-get ROOT_HASH_FLAG_OFF)) 0 :memory data))

     ;; zero_region — fill `len` bytes at `off` with zero. memory.fill
     ;; dispatches to the bulk op when `len` exceeds the per-byte
     ;; cutoff; scalar short fills handle the rest.
     (wasm/defn- zero_region {:return :none} [off len]
       (wasm/when (wasm/zero? len) (wasm/return))
       (wasm/memory-fill off 0 len :memory data))

     ;; ============================================================
     ;; Public: hm_create + hm_count
     ;; ============================================================

     ;; hm_create — allocate a fresh empty root block. Returns the
     ;; block's slab offset. Negative on allocation failure
     ;; (propagated from alloc_block).
     ;;
     ;; The root's child-ExtCID slot is zeroed (all 256 bytes). Readers
     ;; interpret an all-zero ExtCID as "no root child" (empty map).
     (wasm/defn hm_create []
       (wasm/let [root :- :i32 (alloc_block 7)]   ;; class 7 = 576 B (the 325-B sealed root, its flag / edit id / meta, the array-map order)
         (wasm/when (wasm/< root 0) (wasm/return root))
         (init_map_root_block root)
         (wasm/i32-store (wasm/+ root (wasm/global-get ROOT_COUNT_OFF)) 0 :memory data)
         (zero_region (wasm/+ root (wasm/global-get ROOT_CHILD_OFF))
                      (wasm/global-get EXTCID_CORE))
         (seal_block root (wasm/global-get ROOT_PAYLOAD_SIZE))
         root))

     ;; hm_count — read the root's entry count.
     (wasm/defn hm_count [root]
       (wasm/i32-load (wasm/+ root (wasm/global-get ROOT_COUNT_OFF)) :memory data))

     ;; hm_set_flag / hm_get_flag — eve hmSetFlag / hmGetFlag twins over
     ;; the root FLAG byte @ROOT_FLAGS_OFF: OR the bits in; test = any bit.
     ;; Returns root (set) / 0|1 (get).
     (wasm/defn hm_set_flag [root bits]
       (wasm/i32-store8 (wasm/+ root (wasm/global-get ROOT_FLAGS_OFF))
                     (wasm/bit-or (wasm/i32-load8-u (wasm/+ root (wasm/global-get ROOT_FLAGS_OFF))
                                              :memory data)
                               bits)
                     :memory data)
       root)

     (wasm/defn hm_get_flag [root bits]
       (wasm/not= (wasm/bit-and (wasm/i32-load8-u (wasm/+ root (wasm/global-get ROOT_FLAGS_OFF))
                                         :memory data)
                          bits)
               0))

     ;; ============================================================
     ;; Lookup path
     ;; ============================================================

     ;; read_root_child — return the root block's child-node offset,
     ;; or 0 if the root is empty.
     ;;
     ;; Detection: the root's child-ExtCID slot is all-zero when the
     ;; root is empty (hm_create zeroes it). We test the inner_off
     ;; (bytes 16..19 of the ExtCID) for non-zero as the "has child"
     ;; signal; that byte range is never zero for a valid ExtCID
     ;; (it's the block_off, which is always past HEADER_SIZE).
     (wasm/defn- read_root_child [root]
       (wasm/let [ex :- :i32 (wasm/+ root (wasm/global-get ROOT_CHILD_OFF))]
         (eve_slot_child ex)))
     ;; L24: transient root t takes root r's count and child slot (program_runtime.vs tr_dissoc: dissoc! answers a fresh
     ;; persistent root and the transient takes its trie) under the store rule — t holds r's child and lets its own go.
     ;; MEASURED before: the raw copy left a child r's scope had logged to be freed under the transient
     (wasm/defn hm_take_root {:export true} [t r]
       (wasm/let [old :- :i32 0
               new :- :i32 (read_root_child r)]
         (wasm/drop (tally_transient_guard t))   ;; THE OWNER GUARD: t is this thread's live transient
         (wasm/set! old (read_root_child t))
         (wasm/when (wasm/not= old new) (wasm/drop (tally_store t old new)))
         (wasm/memory-copy (wasm/+ t (wasm/global-get ROOT_COUNT_OFF)) (wasm/+ r (wasm/global-get ROOT_COUNT_OFF))
                           (wasm/+ 4 (wasm/global-get EXTCID_CORE)) :memory data)   ;; the count and the child slot
         t))

     ;; node_get — HAMT descent. Returns 1 if the key was
     ;; found at or below `node` (and writes val_off,val_len to
     ;; `out_off`+0 and `out_off`+4); returns 0 on miss.
     ;;
     ;; `kh` is the absolute offset of the 16-byte xxh3_128 key hash.
     ;; `key_off` / `key_len` are the key bytes in $data.
     ;; `shift` is the current bit-offset into the hash (0 at root,
     ;; +5 per level).
     ;; THE GET'S DESCENT (P, 2026-12-09): one loop over the levels where each level was a tail call of its own, and the
     ;; node readers written out in place — read_data_bm, read_node_bm, bitpos/mask_hash, popcount32 (i32.popcnt),
     ;; has_bit, get_index, read_key_hash_off, kv_start, skip_to_kv and hashes_equal (two 8-byte words) — the same loads in
     ;; the same order, the same answer. The native engine inlines no call, so each reader was a call a level. MEASURED
     ;; before (pair 220fc409133a1236, perf --call-graph dwarf of `(mm x)` over {:kind :a}, a multimethod on
     ;; `(fn [x] (:kind x))`, /dev/shm/p-prof/Gmm.data): hm_get 12 % of the loop, its readers' calls about half of it;
     ;; every keyword and integer get (kw-lookup, map-get-int, a multimethod's reader keyword) probes here.
     (wasm/defn- node_get [node kh key_off key_len shift out_off]
       (wasm/let [tag :- :i32 0
               data_bm :- :i32 0
               node_bm :- :i32 0
               bit :- :i32 0
               cc :- :i32 0
               dc :- :i32 0
               ci :- :i32 0
               di :- :i32 0
               child_off :- :i32 0
               stored_hash_off :- :i32 0
               kv_base :- :i32 0
               kv_off :- :i32 0
               stored_key_len :- :i32 0
               stored_key_off :- :i32 0
               stored_val_off :- :i32 0
               stored_val_len :- :i32 0
               bi :- :i32 0
               combined :- :i32 0]
         (wasm/loop level
           (wasm/set! tag (wasm/i32-load8-u (wasm/+ node 256) :memory data))
           (wasm/set! data_bm (wasm/i32-load (wasm/+ node (wasm/global-get NODE_DATA_BM_OFF)) :memory data))
           (wasm/set! node_bm (wasm/i32-load (wasm/+ node (wasm/global-get NODE_NODE_BM_OFF)) :memory data))
           ;; bitpos: 1 << mask_hash(kh, shift) — the 5-bit slice, the last digest byte read alone (mask_hash's clamp)
           (wasm/set! bi (wasm/shr-u shift 3))
           (wasm/if (wasm/>=u bi (wasm/- (wasm/global-get HASH_SIZE) 1))
             (wasm/set! combined
                     (wasm/i32-load8-u (wasm/+ kh (wasm/- (wasm/global-get HASH_SIZE) 1)) :memory data))
             (wasm/set! combined
                     (wasm/bit-or
                       (wasm/i32-load8-u (wasm/+ kh bi) :memory data)
                       (wasm/shl (wasm/i32-load8-u (wasm/+ kh (wasm/+ bi 1)) :memory data) 8))))
           (wasm/set! bit (wasm/shl 1 (wasm/bit-and (wasm/shr-u combined (wasm/bit-and shift 7)) 31)))
           (wasm/set! cc (wasm/i32-popcnt node_bm))
           (wasm/set! dc (wasm/i32-popcnt data_bm))
           ;; P7 (eve/doc/network-atoms/IMPL-PLAN.md §4.5): this thread's read Bloom marks the node the lookup ENDS in (eve.vs
           ;; _rb_note) — a collision bucket, or a bitmap node whose slot for the key holds no child subtree — never one it
           ;; descends through
           (wasm/when (wasm/global-get ThreadUnsafe_EVE_READ_BLOOM)
             (wasm/when (wasm/bit-or (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
                                     (wasm/zero? (wasm/bit-and node_bm bit)))
               (_rb_note node)))
           ;; Collision bucket: scan entries by key
           ;; bytes, as eve's nodeGet does (no hash compare — entries share
           ;; the bucket's hash). ci reused as the count, di as the
           ;; cursor; the bitmap reads above read in-bounds garbage
           ;; off the collision header and go unused in this arm.
           (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
             (wasm/set! ci (wasm/i32-load8-u
                          (wasm/+ node (wasm/global-get HAMTK_COLL_COUNT_OFF))
                          :memory data))
             (wasm/set! di 0)
             (wasm/set! kv_off (wasm/+ node
                                 (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))
             (wasm/block coll_done
               (wasm/loop coll_step
                 (wasm/br-if coll_done (wasm/>=u di ci))
                 (wasm/set! stored_key_len (wasm/i32-load kv_off :memory data))
                 (wasm/set! stored_key_off (wasm/+ kv_off 4))
                 (wasm/set! stored_val_off (wasm/+ stored_key_off stored_key_len))
                 (wasm/set! stored_val_len
                         (wasm/i32-load stored_val_off :memory data))
                 (wasm/when (wasm/= stored_key_len key_len)
                   (wasm/when (bytes_equal key_off stored_key_off key_len)
                     (wasm/i32-store out_off (wasm/+ stored_val_off 4)
                                  :memory data)
                     (wasm/i32-store (wasm/+ out_off 4) stored_val_len
                                  :memory data)
                     (wasm/return 1)))
                 (wasm/set! kv_off (wasm/+ stored_val_off (wasm/+ 4 stored_val_len)))
                 (wasm/set! di (wasm/+ di 1))
                 (wasm/br coll_step)))
             (wasm/return 0))
           ;; If this slot holds a child subtree, descend: the next level, as the tail call was.
           (wasm/when (wasm/bit-and node_bm bit)
             (wasm/set! ci (wasm/i32-popcnt (wasm/bit-and node_bm (wasm/- bit 1))))
             (wasm/set! child_off (read_child_off node ci))
             (wasm/when (wasm/zero? child_off) (wasm/return 0))
             (wasm/set! node child_off)
             (wasm/set! shift (wasm/+ shift (wasm/global-get SHIFT_STEP)))
             (wasm/br level))
           ;; Otherwise try the inline-data slot.
           (wasm/when (wasm/bit-and data_bm bit)
             (wasm/set! di (wasm/i32-popcnt (wasm/bit-and data_bm (wasm/- bit 1))))
             (wasm/set! kv_base (wasm/+ node (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
                                                     (wasm/* cc (wasm/global-get EXTCID_CORE)))))
             (wasm/set! stored_hash_off (wasm/+ kv_base (wasm/* di (wasm/global-get HASH_SIZE))))
             (wasm/when (wasm/not= (wasm/i64-load kh :memory data) (wasm/i64-load stored_hash_off :memory data))
               (wasm/return 0))
             (wasm/when (wasm/not= (wasm/i64-load (wasm/+ kh 8) :memory data)
                                   (wasm/i64-load (wasm/+ stored_hash_off 8) :memory data))
               (wasm/return 0))
             ;; skip_to_kv: walk di kv entries — [klen:4][key][vlen:4][val] each — from the kv region's start
             (wasm/set! kv_off (wasm/+ kv_base (wasm/* dc (wasm/global-get HASH_SIZE))))
             (wasm/set! ci 0)
             (wasm/block sk
               (wasm/loop step
                 (wasm/br-if sk (wasm/>=u ci di))
                 (wasm/set! kv_off (wasm/+ kv_off (wasm/+ 4 (wasm/i32-load kv_off :memory data))))
                 (wasm/set! kv_off (wasm/+ kv_off (wasm/+ 4 (wasm/i32-load kv_off :memory data))))
                 (wasm/set! ci (wasm/+ ci 1))
                 (wasm/br step)))
             (wasm/set! stored_key_len (wasm/i32-load kv_off :memory data))
             (wasm/set! stored_key_off (wasm/+ kv_off 4))
             ;; THE SHORT KEY IN TWO WORDS (P, 2026-12-09): a key of 1 to 16 bytes — a keyword of up to 15 characters with
             ;; its tag, a number's tag and double (9 bytes: the key scratch's integer key) — compared as one or two 8-byte
             ;; words each side, the bytes past key_len masked off: the same bytes $bytes_equal compares, none past key_len
             ;; counted. The words are read only where both keys' 16 bytes lie inside memory (the stored key is followed by
             ;; its value's length and its 64 B slot, so its words are always in its entry); otherwise, and for a longer
             ;; key, $bytes_equal as before. MEASURED before (pair 220fc409133a1236, /dev/shm/p-prof/Gmm.data):
             ;; $bytes_equal 90 of 5,916 samples for the 5-byte key of `(:kind x)`, a call and a byte loop on every hit
             (wasm/when (wasm/= stored_key_len key_len)
               (wasm/when (wasm/if (wasm/bit-and (wasm/bit-and (wasm/>=u key_len 1) (wasm/<=u key_len 16))
                                                 (wasm/bit-and (wasm/<=u (wasm/+ key_off 16) (wasm/shl (wasm/memory-size) 16))
                                                               (wasm/<=u (wasm/+ stored_key_off 16) (wasm/shl (wasm/memory-size) 16))))
                            (wasm/if (wasm/<=u key_len 8)
                              (wasm/= (wasm/bit-and (wasm/bit-xor (wasm/i64-load key_off :memory data)
                                                                  (wasm/i64-load stored_key_off :memory data))
                                                    (wasm/shr-u -1N (wasm/i64-extend-i32-u (wasm/- 64 (wasm/shl key_len 3)))))
                                      0N)
                              (wasm/bit-and
                                (wasm/= (wasm/i64-load key_off :memory data) (wasm/i64-load stored_key_off :memory data))
                                (wasm/= (wasm/bit-and (wasm/bit-xor (wasm/i64-load (wasm/+ key_off 8) :memory data)
                                                                    (wasm/i64-load (wasm/+ stored_key_off 8) :memory data))
                                                      (wasm/shr-u -1N (wasm/i64-extend-i32-u (wasm/- 128 (wasm/shl key_len 3)))))
                                        0N)))
                            (bytes_equal key_off stored_key_off key_len))
                 (wasm/set! stored_val_off (wasm/+ stored_key_off stored_key_len))
                 (wasm/set! stored_val_len
                         (wasm/i32-load stored_val_off :memory data))
                 (wasm/i32-store out_off (wasm/+ stored_val_off 4) :memory data)
                 (wasm/i32-store (wasm/+ out_off 4) stored_val_len :memory data)
                 (wasm/return 1)))
             (wasm/return 0)))
         0))

     ;; hm_get — public key lookup.
     ;;
     ;; Signature:
     ;;   hm_get(root, key_hash_off, key_data_off, key_data_len, out_off)
     ;;     → found?
     ;;
     ;; On hit: writes (val_off, val_len) as two i32s at out_off+0 /
     ;; out_off+4 and returns 1. On miss: returns 0, out_off unchanged.
     ;;
     ;; No scratch cookie slots
     ;; (invariant A: no scratch); caller allocates + passes the 8 B
     ;; out buffer as a slab offset.
     (wasm/defn hm_get [root key_hash_off key_data_off key_data_len out_off]
       (wasm/let [root_node :- :i32 (eve_slot_child (wasm/+ root (wasm/global-get ROOT_CHILD_OFF)))]   ;; read_root_child, in place
         (wasm/when (wasm/zero? root_node) (wasm/return 0))
         (node_get root_node key_hash_off key_data_off key_data_len
                   0 out_off)))

     ;; ============================================================
     ;; hm_get_off (value-return ABI) —
     ;; the resolve-to-offset map reader + the key-marshaling design
     ;; point.
     ;; ============================================================
     ;;
     ;;   hm_get_off(root, key_off) → val_off | NIL_off
     ;;
     ;;   root    : slab offset of a T_MAP root block.
     ;;   key_off : slab offset of a KEY value block.
     ;;   result  : the value block's slab offset on a hit, or a freshly-
     ;;             stamped NIL value block on a miss / alloc failure.
     ;;
     ;; ── KEY-MARSHALING ───────────────────────────────────────────
     ;;
     ;; hm_get wants the key PRE-decomposed into (hash, data, len). The
     ;; runtime convention hands us a single key BLOCK offset, so
     ;; hm_get_off must derive (hash, data_off, len) FROM that block.
     ;;
     ;; The hash must be computed over the key's CANONICAL BYTES, the
     ;; same way the writer (hm_assoc_off) hashed them — otherwise
     ;; lookup misses every entry. key_canonical_span (below) derives
     ;; that span from the key block:
     ;;
     ;;   INT32 key  → the 4-byte i32 payload at (key_off + 16). Off
     ;;   0..15 is the value-block type-CID (Invariant B); the payload is
     ;;   the 4 little-endian bytes at off 16 (the eve type system's
     ;;   primitive-value layout — the same span runtime.vs's arithmetic
     ;;   reads its operands from).
     ;;   STRING key → string_canonical_span (a LEAF's contiguous UTF-8
     ;;   payload; a ROPE traps).
     ;;
     ;; We hash that span with xxh3_128 — the EXACT hasher every
     ;; existing hm caller uses (eval.vs OP_HM_GET / OP_HM_ASSOC:
     ;; `(xxh3_128 key_off key_len hash_off)`).
     ;; The ONLY difference from eval.vs is WHICH bytes we feed it:
     ;; eval.vs hashes the serial wire form (1-byte TAG_INT32 + payload,
     ;; staged in scratch); this block-world ABI hashes the eve-block's
     ;; canonical payload (Invariant B — no scratch, no wire
     ;; form). The writer side (hm_assoc_off) hashes and stores the SAME
     ;; canonical span.
     ;;
     ;; data_off / len passed to hm_get are likewise the canonical span.
     ;; hm_get's node_get re-confirms the match by
     ;; byte-equality over (stored_key vs this span) AFTER the hash
     ;; narrows the slot, so the stored key bytes must also be the
     ;; canonical payload (the writer stores the same span).
     ;;
     ;; ── VALUE RESOLUTION ──────────────────────────────────────────
     ;;
     ;; hm_get writes (val_off, val_len) into the out buffer, where
     ;; val_off points at the value's raw stored bytes inside the node's
     ;; kv region. The writer stores the value as a
     ;; 64-B slot (FORMAT.md §2.1; the same layout vec stores its
     ;; elements with). So val_off is the base of a slot; the value
     ;; block's slab offset is its INNER_OFFSET, resolved through its
     ;; page-CID by eve_slot_child — the resolver read_child_off uses.
     ;; That offset IS the value block — return it, no copy.
     ;;
     ;; ── Key kinds ────────────────────────────────────────────────
     ;; Keys other than INT32 and STRING (keywords, symbols,
     ;; collections) get no span of their own: key_canonical_span
     ;; treats every non-STRING key as the INT32 4-byte payload at
     ;; (off+16), so only INT32 and STRING keys round-trip through
     ;; this path.
     ;;
     ;; Round-trip-stable body shape: VOID-tail convention (let bindings
     ;; → void `wasm/when` sentinels each `(wasm/return …)` → terminal
     ;; `(wasm/unreachable)`), exactly the runtime.vs / vec_nth_off
     ;; convention so the WAT-text fixpoint holds.

     ;; hm_get_off_nil — alloc a 16-B NIL value block (class 2), stamp
     ;; the pinned NIL value-block CID at off 0, return it. The miss
     ;; return for hm_get_off (mirrors vec.vs vec_nth_nil). On alloc
     ;; failure propagates the negative sentinel unchanged.
     (wasm/defn- hm_get_off_nil []
       (wasm/let [nil_block :- :i32 (alloc_block 2)]
         (wasm/when (wasm/< nil_block 0) (wasm/return nil_block))
         (eve_nil_cid nil_block)
         (wasm/return nil_block)
         (wasm/unreachable)))

     ;; key_canonical_span — derive the
     ;; (data_off, len) canonical span of a KEY value block, dispatching on
     ;; the key block's type. STRING keys (LEAF; a ROPE traps) route
     ;; through string_canonical_span (string.vs); every other key kind
     ;; is the INT32 4-byte payload at (key_off+16). The result is packed
     ;; into one i64 exactly like string_canonical_span — bits 63..32 =
     ;; data_off, bits 31..0 = len — so hm_get_off / hm_assoc_off unpack a
     ;; single value with the same (span >>> 32) / (span & 0xffffffff). Both
     ;; callers therefore hash + compare BYTE-IDENTICAL spans for a given
     ;; key, which is what makes assoc-then-get round-trip for string keys.
     ;; (string_is_string + string_canonical_span are in string.vs, spliced
     ;; into the same kernel module by kernel.vs, so the calls resolve by
     ;; name regardless of splice order.)
     (wasm/defn- key_canonical_span {:return :i64} [key_off]
       (wasm/when (string_is_string key_off)
         (wasm/return (string_canonical_span key_off)))
       (wasm/return
         (wasm/bit-or
           (wasm/shl (wasm/i64-extend-i32-u (wasm/+ key_off 16)) 32)
           (wasm/i64-extend-i32-u 4)))
       (wasm/unreachable))

     (wasm/defn hm_get_off [root key_off]
       (wasm/let [span     :- :i64 (key_canonical_span key_off)
               key_data :- :i32 (wasm/i32-wrap-i64 (wasm/shr-u span 32))
               key_len  :- :i32 (wasm/i32-wrap-i64 span)
               buf      :- :i32 (alloc_block 4)   ;; class 4 = 64 B: the 8-B cookie @0, the 16-B key hash @32
               hash_off :- :i32 0
               found    :- :i32 0
               val_off  :- :i32 0
               discard  :- :i32 0]
         ;; Couldn't even stage the read — return NIL.
         (wasm/when (wasm/< buf 0) (wasm/return (hm_get_off_nil)))
         ;; Stage the 16-B xxh3_128 key hash in its own class-3 block.
         ;; (A separate alloc rather than reusing buf's tail: hm_get
         ;; writes the 8-B cookie at buf+0..7 and reads key_data — both
         ;; must stay live across the call, and a 16-B hash + 8-B cookie
         ;; would overlap inside one 32-B block at the wrong moment.)
         ;; perf-1brc 2026-10-25: the hash rides the same call-local block, past the cookie (buf is class 4, 64 B: the
         ;; 8-B cookie @0, the 16-B hash @32 — they never overlap) — one allocation a lookup, not two
         (wasm/set! hash_off (wasm/+ buf 32))
         (xxh3_128 key_data key_len hash_off)
         (wasm/set! found (hm_get root hash_off key_data key_len buf))
         ;; Resolve the value-ExtCID offset (map-internal, survives the
         ;; scratch free) BEFORE freeing buf. val_off is garbage
         ;; on a miss but unused there.
         (wasm/set! val_off (wasm/i32-load buf :memory data))
         ;; Free this call's block (the cookie and the hash are dead now).
         (wasm/set! discard (free_block_off buf))
         ;; Miss → NIL.
         (wasm/when (wasm/zero? found) (wasm/return (hm_get_off_nil)))
         ;; Hit: val_off points at the stored 64-B value slot; resolve
         ;; it → the value block's slab offset and return.
         (wasm/return (eve_slot_child val_off))
         (wasm/unreachable)))

     ;; hm_get_or_off — hm_get_off with the miss answered by the caller's nf (no NIL block minted): ONE probe gives `get`
     ;; with a not-found its presence and its value, where contains? + get probed twice (perf-1brc 2026-10-25: the
     ;; emitter's hash-map-get-arm lowering, two lookups and two key mints a `get`)
     (wasm/defn hm_get_or_off [root key_off nf]
       (wasm/let [span     :- :i64 (key_canonical_span key_off)
               key_data :- :i32 (wasm/i32-wrap-i64 (wasm/shr-u span 32))
               key_len  :- :i32 (wasm/i32-wrap-i64 span)
               ;; the 8-B cookie @0, the 16-B key hash @32 (hm_get_off's layout), in THIS THREAD's 64-B scratch
               ;; (thread_word.vs thw_hm_scratch; rule 12): written by xxh3_128 and hm_get before each read, no reentry
               ;; between (hm_get is a lookup; a page fault unwinds out of this call and its retry writes them again).
               ;; MEASURED before (pair 9556c54e): every `get` with a not-found allocated and freed this block
               buf      :- :i32 (thw_hm_scratch)
               found    :- :i32 0
               val_off  :- :i32 0]
         (wasm/when (wasm/< buf 0) (wasm/return buf))
         (xxh3_128 key_data key_len (wasm/+ buf 32))
         (wasm/set! found (hm_get root (wasm/+ buf 32) key_data key_len buf))
         (wasm/set! val_off (wasm/i32-load buf :memory data))
         (wasm/when (wasm/zero? found) (wasm/return nf))
         (wasm/return (eve_slot_child val_off))
         (wasm/unreachable)))

     ;; hm_contains_key_off — KEY-based presence: returns hm_get's `found`
     ;; flag (1 if the key is in the map, even with a nil value; else 0),
     ;; NOT value-based. Frees its own scratch. This is what `contains?`
     ;; needs to be correct for nil-valued keys WITHOUT a host-side
     ;; full-key-enumeration workaround (which would leak a whole keys-vec per
     ;; miss — a category-B leak in the get-miss path).
     ;; (no caller since 2026-12-22, when hm_contains_key_off's staging became the thread's; kept so no function index moves)
     ;; _hm_get_release(root, hash, key, len, buf) — hm_get, releasing hm_contains_key_off's two staging blocks (buf, hash)
     ;; when a page fault (eve.vs, L14 C6) unwinds through it, then re-throwing it as it came: the caller's retry after the
     ;; page is adopted costs no block.
     (wasm/defn- _hm_get_release [root hash key len buf]
       (wasm/let [e :- :i32 0]
         (wasm/set! e (wasm/block caught :- :i32
                        (wasm/return (wasm/try-table :- :i32 [[:catch gap caught]] (hm_get root hash key len buf)))))
         (wasm/drop (free_block_off buf))
         (wasm/drop (free_block_off hash))
         (wasm/throw gap e)))

     (wasm/defn hm_contains_key_off [root key_off]
       (wasm/let [span     :- :i64 (key_canonical_span key_off)
               key_data :- :i32 (wasm/i32-wrap-i64 (wasm/shr-u span 32))
               key_len  :- :i32 (wasm/i32-wrap-i64 span)
               ;; the 8-B cookie @0, the 16-B key hash @32: THIS THREAD's 64-B scratch, as hm_get_or_off takes it (its
               ;; note holds rule 12's clauses; 2026-12-22 — before, two blocks claimed and freed a probe)
               buf      :- :i32 (thw_hm_scratch)]
         (wasm/when (wasm/< buf 0) (wasm/return 0))
         (xxh3_128 key_data key_len (wasm/+ buf 32))
         (wasm/return (hm_get root (wasm/+ buf 32) key_data key_len buf))
         (wasm/unreachable)))

     ;; ============================================================
     ;; hm_assoc_off (value-return ABI writer) —
     ;; the offset-taking map write, inverse of hm_get_off's resolve.
     ;; ============================================================
     ;;
     ;;   hm_assoc_off(root, key_off, val_off) → new_root
     ;;
     ;;   root    : slab offset of a T_MAP root block.
     ;;   key_off : slab offset of an INT32 or STRING KEY value block.
     ;;   val_off : slab offset of the VALUE block to store.
     ;;   result  : the new map root (a slab offset), or a negative
     ;;             alloc_block sentinel on allocation failure.
     ;;
     ;; THE offset-taking WRITE that EXACTLY mirrors hm_get_off's reads, so
     ;; assoc-then-get round-trips:
     ;;
     ;;   KEY-MARSHALING — identical to hm_get_off's. Hash the key's
     ;;   CANONICAL span (key_canonical_span) with xxh3_128 — the
     ;;   EXACT hasher hm_get_off uses (and eval.vs OP_HM_ASSOC) — and
     ;;   pass that span as key_data/key_len. Storing/looking-up the same
     ;;   canonical span is what makes hm_get_off(root, key) hit the entry
     ;;   hm_assoc_off wrote. The key kinds are the ones hm_get_off
     ;;   documents.
     ;;
     ;;   VALUE-MARSHALING — hm_get_off resolves a stored value as a 64-B
     ;;   slot (eve_slot_child after locating the stored bytes). hm_assoc
     ;;   stores the value bytes VERBATIM (the caller's
     ;;   val_data_off/len, make_single_entry_node). So the
     ;;   value bytes we hand hm_assoc MUST be a slot
     ;;   pointing at val_off — built with the SAME writer the rest
     ;;   of hamt uses for its child slots (write_extcid_local → eve.vs
     ;;   slot_store: the whole 64 B, val_off's image in it), so
     ;;   hm_get_off resolves it straight back to val_off.
     ;;
     ;; Staging spans (this thread's scratch, thread_word.vs thw_hma_scratch; wave 8 — they were
     ;; three blocks claimed and freed per call):
     ;;   val_extcid : @0, EXTCID_CORE (64) B, the value slot.
     ;;   hash_off   : @EXTCID_CORE, the 16-B xxh3_128 key hash.
     ;;   added_flag : @EXTCID_CORE+16, hm_assoc's 4-B count-delta cookie.
     ;;
     ;; Round-trip-stable body shape: VOID-tail convention (let bindings →
     ;; void `wasm/when` sentinels each `(wasm/return …)` → void write_extcid_local
     ;; + xxh3_128 statements → `(wasm/return (hm_assoc …))` → terminal
     ;; `(wasm/unreachable)`), exactly the hm_get_off / runtime.vs convention so
     ;; the WAT-text fixpoint holds.
     (wasm/defn hm_assoc_off [root key_off val_off]
       (wasm/let [span       :- :i64 (key_canonical_span key_off)
               key_data   :- :i32 (wasm/i32-wrap-i64 (wasm/shr-u span 32))
               key_len    :- :i32 (wasm/i32-wrap-i64 span)
               val_extcid :- :i32 0
               hash_off   :- :i32 0
               added_flag :- :i32 0]
         ;; F12: a negative root is the exhaustion sentinel handed
         ;; back in — refuse it with the sentinel itself, never
         ;; descend into it (the export-boundary rule the rest of
         ;; the kernel's surface follows: alloc_block refuses a bad
         ;; class, free_block_off a low offset, claim_region a slot
         ;; past the ceiling — sentinel answers, no traps). The
         ;; guard runs before the first allocation: a refused call
         ;; allocates nothing.
         (wasm/when (wasm/< root 0) (wasm/return root))
         ;; THE ASSOC STAGING IS THE THREAD'S (wave 8, P1): the value slot, the key hash and the count-delta cookie are
         ;; three spans of thread_word.vs thw_hma_scratch — this thread's one block, made once with the tally quiet —
         ;; where each assoc claimed three blocks and freed them on return. Root CLAUDE.md rule 12's four clauses:
         ;; (a) its one name is the ThreadUnsafe_THW_HMA_SCRATCH global of this instance, one instance a thread; (b) it
         ;; holds no value — a slot IMAGE (bytes hm_assoc copies into the node it builds; no reader, slot or count names
         ;; the scratch), the 16-B hash, the 4-B cookie; (c) every byte read is written first in this call:
         ;; write_extcid_local writes the whole slot, xxh3_128 the 16 hash bytes, hm_assoc stores the cookie (0) before it
         ;; reads it (hm_assoc: `i32-store added_flag_off 0` first); (d) kept for the instance's life, freed by nothing —
         ;; the tally, the epoch and the free lists never learn of it. No call under hm_assoc_off runs another
         ;; hm_assoc_off on this thread (a fault is caught and served outside it, then the whole call is retried, every
         ;; span rewritten). Layout: slot @0 (EXTCID_CORE B) · hash @EXTCID_CORE (16 B) · cookie @EXTCID_CORE+16 (4 B).
         ;; MEASURED before (release-2-perf base, a map literal's samples, bench/perfc/runs-2026-11-30/p1-maplit-stacks.txt):
         ;; hm_assoc_off's own alloc_block 2.5-2.8 % and free_block_off 3.2-4.8 % of every sample
         (wasm/set! val_extcid (thw_hma_scratch))
         (wasm/when (wasm/< val_extcid 0) (wasm/return val_extcid))
         (wasm/set! hash_off (wasm/+ val_extcid (wasm/global-get EXTCID_CORE)))
         (wasm/set! added_flag (wasm/+ hash_off 16))
         ;; Build the 64-B value slot pointing at val_off (same writer
         ;; hamt uses for child slots) so hm_get_off resolves it back.
         (write_extcid_local val_extcid val_off)
         ;; Hash the canonical key span — same span/hasher as hm_get_off,
         ;; so an INT32 or STRING key written here hashes identically when
         ;; hm_get_off reads it back.
         (xxh3_128 key_data key_len hash_off)
         ;; hm_assoc COPIES val_extcid's bytes into the new node (and writes
         ;; added_flag); the scratch is dead once it returns, kept for the next.
         (wasm/return (hm_assoc root hash_off key_data key_len
                                val_extcid (wasm/global-get EXTCID_CORE) added_flag))
         (wasm/unreachable)))

     ;; hm_dissoc_off — value-return ABI dissoc.
     ;;
     ;;   hm_dissoc_off(root, key_off) → new_root_off
     ;;
     ;; The value-block counterpart of hm_dissoc, mirroring hm_get_off /
     ;; hm_assoc_off: marshal the key value-block via the same
     ;; key_canonical_span + xxh3_128 path (so a key written by
     ;; hm_assoc_off hashes identically and is found here), then call the
     ;; scratch-ABI hm_dissoc with a throwaway removed_flag slot. Returns
     ;; the new root (or the input root unchanged on a key miss).
     (wasm/defn hm_dissoc_off [root key_off]
       (wasm/let [span     :- :i64 (key_canonical_span key_off)
               key_data :- :i32 (wasm/i32-wrap-i64 (wasm/shr-u span 32))
               key_len  :- :i32 (wasm/i32-wrap-i64 span)
               hash_off :- :i32 0
               rmvd     :- :i32 0]
         ;; F12: as hm_assoc_off — a negative root is refused with
         ;; the sentinel, never descended into.
         (wasm/when (wasm/< root 0) (wasm/return root))
         ;; the key hash @EXTCID_CORE and the removed flag @EXTCID_CORE+16 of THE ASSOC STAGING (hm_assoc_off's note holds
         ;; rule 12's clauses; no call under hm_dissoc runs an *_off assoc on this thread; 2026-12-22 — before, two blocks
         ;; claimed and freed a dissoc)
         (wasm/set! hash_off (thw_hma_scratch))
         (wasm/when (wasm/< hash_off 0) (wasm/return hash_off))
         (wasm/set! hash_off (wasm/+ hash_off (wasm/global-get EXTCID_CORE)))
         (wasm/set! rmvd (wasm/+ hash_off 16))
         (xxh3_128 key_data key_len hash_off)
         (wasm/return (hm_dissoc root hash_off key_data key_len rmvd))
         (wasm/unreachable)))

     ;; ============================================================
     ;; Node constructors
     ;; ============================================================

     ;; init_hamt_node_block — ExtCID inline header + HAMT_NODE_CID
     ;; placeholder at off 0..15 + type-tag T_HAMT_NODE_BITMAP (0x01)
     ;; at off 256. The off-0 CID write keeps invariant B holding for
     ;; bitmap nodes — mirrors vec.vs init_vec_node_block.
     (wasm/defn- init_hamt_node_block {:return :none} [block]
       (init_block_extcid block)
       (wasm/i64-store (wasm/+ block 0) (wasm/global-get HAMT_NODE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ block 8) (wasm/global-get HAMT_NODE_CID_HI) :memory data)
       (write_block_type_tag block (wasm/global-get T_HAMT_NODE_BITMAP)))

     ;; node_total_size — bytes needed for a bitmap node with
     ;; cc children + dc hash entries + kv_total bytes of kv.
     ;; Total = NODE_CHILDREN_OFF (full pre-children header, 269 B)
     ;;       + cc*EXTCID_CORE + dc*HASH_SIZE + kv_total.
     (wasm/defn- node_total_size [cc dc kv_total]
       (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
            (wasm/+ (wasm/* cc (wasm/global-get EXTCID_CORE))
                 (wasm/+ (wasm/* dc (wasm/global-get HASH_SIZE))
                      kv_total))))

     ;; node_payload_size — payload bytes (post-ExtCID, post-type-tag)
     ;; for seal_block: NODE_HEADER_PAYLOAD (=12) + cc*EXTCID_CORE +
     ;; dc*HASH_SIZE + kv_total.
     (wasm/defn- node_payload_size [cc dc kv_total]
       (wasm/+ (wasm/global-get NODE_HEADER_PAYLOAD)
            (wasm/+ (wasm/* cc (wasm/global-get EXTCID_CORE))
                 (wasm/+ (wasm/* dc (wasm/global-get HASH_SIZE))
                      kv_total))))

     ;; write_node_header — lay down the fixed-width header fields at
     ;; the start of a freshly-alloced bitmap node (post-ExtCID +
     ;; type-tag). Header payload = 12 B (flags+kv_total+data_bm+node_bm).
     (wasm/defn- write_node_header {:return :none}
         [block data_bm node_bm kv_total]
       (init_hamt_node_block block)
       ;; flags (u16) + kv_total (u16) packed into an i32 at
       ;; NODE_FLAGS_OFF. Flags stay 0.
       (wasm/i32-store (wasm/+ block (wasm/global-get NODE_FLAGS_OFF))
                    (wasm/shl (wasm/bit-and kv_total 65535) 16) :memory data)
       (wasm/i32-store (wasm/+ block (wasm/global-get NODE_DATA_BM_OFF))
                    data_bm :memory data)
       (wasm/i32-store (wasm/+ block (wasm/global-get NODE_NODE_BM_OFF))
                    node_bm :memory data))

     ;; node_class / alloc_node — a node block of `size` bytes. A node's
     ;; size has no bound below 32 inline entries of its longest key (each
     ;; entry: 16-B hash + 4 + klen + 4 + a 64-B value slot), so a node
     ;; past the largest bitmap class (10,240 B) takes one block from the
     ;; class-15 coalescing page the slab keeps CURRENT in header cell 452
     ;; (program_runtime.vs alloc_sized's cell, by the same protocol: blocks
     ;; come from it until coalesc_alloc_in_page refuses, then a fresh page
     ;; is claimed and installed). The u16 kv_total of the node header
     ;; bounds a node at 65,535 B: past it, -1 (the refusal every node past
     ;; 10,240 B met before). free_block_off releases either kind (it reads
     ;; the page's class). MEASURED (UP1 A5 slice-4 bake, 2026-10-06): 59
     ;; string keys of 116 B made a root of 15 children + 16 entries =
     ;; 10,449 B; size_to_class answered -1 and every assoc into that map
     ;; failed ("a map") — a toolchain link died on its work directory's
     ;; NAME (the keys were paths under it).
     (wasm/defn- node_class [size]
       (wasm/let [class :- :i32 (size_to_class size)]
         (wasm/when (wasm/>= class 0) (wasm/return class))
         (wasm/when (wasm/>u size 65535) (wasm/return -1))
         (wasm/global-get OVERFLOW_CLASS)))

     ;; The class-15 current-page protocol's cells: HSC_C15_CELL is the slab header cell holding the CURRENT class-15
     ;; coalescing page (header-map.vs row HSC_C15_CELL); the spinlock serializing the protocol (cell 584) is alloc.vs's
     ;; alloc_c15_lock — the one implementation (L03 C23); hamt keeps no lock state of its own. alloc_node is their one
     ;; user here.
     (wasm/global HSC_C15_CELL  452)
     ;; Acquire/release the coalescing-page spinlock (CAS 0->1, spin): the local names the caller below uses.
     (wasm/defn- hsc_lock {:return :none} []
       (alloc_c15_lock))
     (wasm/defn- hsc_unlock {:return :none} []
       (alloc_c15_unlock))

     (wasm/defn- alloc_node [class size]
       (wasm/let [pg :- :i32 0
               blk :- :i32 0]
         (wasm/when (wasm/not= class (wasm/global-get OVERFLOW_CLASS))
           (wasm/return (alloc_block class)))
         ;; L03 C22: with an allocator id, the owned protocol — my
         ;; pages, no lock.
         (wasm/when (wasm/not= (alloc_current_thread_id) 0)
           (wasm/return (coalesc_alloc_owned (alloc_current_thread_id) size)))
         ;; Serialize the current-page protocol (cell 452): two workers
         ;; must not bump-alloc from the same page or install competing
         ;; pages (P0-16). The cross-page walk (C20) precedes a claim.
         (hsc_lock)
         (wasm/set! pg (wasm/atomic-load :i32 (wasm/global-get HSC_C15_CELL)))
         (wasm/when pg
           (wasm/set! blk (coalesc_alloc_in_page pg size))
           (wasm/when (wasm/>= blk 0)
             (hsc_unlock)
             (wasm/return blk)))
         (wasm/set! blk (coalesc_alloc_shared_walk size))
         (wasm/when (wasm/>= blk 0)
           (hsc_unlock)
           (wasm/return blk))
         (wasm/set! pg (alloc_coalesc_page 0))
         (wasm/when (wasm/< pg 0)
           (hsc_unlock)
           (wasm/return pg))
         (wasm/atomic-store :i32 (wasm/global-get HSC_C15_CELL) pg)
         (wasm/set! blk (coalesc_alloc_in_page pg size))
         (hsc_unlock)
         blk))

     ;; alloc_bitmap_node — the primitive everything else composes over.
     ;; Pre-computed:
     ;;   data_bm / node_bm: bitmaps for the new node.
     ;;   children_src: $data offset of cc × 64 B (EXTCID_CORE) of children to copy.
     ;;                 0 if cc = 0.
     ;;   hashes_src:   $data offset of dc × 16 B of hashes to copy.
     ;;                 0 if dc = 0.
     ;;   kv_src:       $data offset of kv_total bytes of kv tuples.
     ;;                 0 if kv_total = 0.
     ;; Returns the new block's slab offset, or a negative sentinel
     ;; propagated from alloc_block on failure.
     (wasm/defn alloc_bitmap_node
         [data_bm node_bm children_src hashes_src kv_src kv_total]
       (wasm/let [cc :- :i32 (popcount32 node_bm)
               dc :- :i32 (popcount32 data_bm)
               total :- :i32 (node_total_size cc dc kv_total)
               class :- :i32 (node_class total)
               block :- :i32 0
               write_off :- :i32 0
               children_bytes :- :i32 0
               hashes_bytes :- :i32 0]
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_node class total))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_node_header block data_bm node_bm kv_total)
         (wasm/set! write_off (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)))
         (wasm/set! children_bytes (wasm/* cc (wasm/global-get EXTCID_CORE)))
         (wasm/when children_bytes
           (wasm/memory-copy write_off children_src children_bytes
                          :memory data))
         (wasm/set! write_off (wasm/+ write_off children_bytes))
         (wasm/set! hashes_bytes (wasm/* dc (wasm/global-get HASH_SIZE)))
         (wasm/when hashes_bytes
           (wasm/memory-copy write_off hashes_src hashes_bytes :memory data))
         (wasm/set! write_off (wasm/+ write_off hashes_bytes))
         (wasm/when kv_total
           (wasm/memory-copy write_off kv_src kv_total :memory data))
         ;; Seal the new node before any parent references it.
         (seal_block block (node_payload_size cc dc kv_total))
         block))

     ;; make_single_entry_node — one inline kv entry, no children.
     ;; Caller supplies kh (16 B key hash in $data), key bytes, and
     ;; val bytes; we compute the one-hot data_bm from the hash slice
     ;; at `shift`.
     (wasm/defn- make_single_entry_node
         [kh key_off key_len val_off val_len shift]
       (wasm/let [bit :- :i32 (bitpos kh shift)
               kv_total :- :i32 (wasm/+ 8 (wasm/+ key_len val_len))
               total :- :i32 (node_total_size 0 1 kv_total)
               class :- :i32 (node_class total)
               block :- :i32 0
               hash_dst :- :i32 0
               kv_dst :- :i32 0]
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_node class total))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_node_header block bit 0 kv_total)
         (wasm/set! hash_dst (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)))
         (wasm/memory-copy hash_dst kh (wasm/global-get HASH_SIZE) :memory data)
         (wasm/set! kv_dst (wasm/+ hash_dst (wasm/global-get HASH_SIZE)))
         (wasm/i32-store kv_dst key_len :memory data)
         (wasm/memory-copy (wasm/+ kv_dst 4) key_off key_len :memory data)
         (wasm/i32-store (wasm/+ kv_dst (wasm/+ 4 key_len)) val_len :memory data)
         (wasm/memory-copy (wasm/+ kv_dst (wasm/+ 8 key_len)) val_off val_len
                        :memory data)
         (seal_block block (node_payload_size 0 1 kv_total))
         block))

     ;; ============================================================
     ;; COLLISION NODES — eve's
     ;; NODE_COLLISION 0x03. Where two keys' hashes agree at every
     ;; shift, the map allocates a collision bucket (from
     ;; make_two_entry_node / node_assoc), and every node walker
     ;; dispatches on the tag to handle both kinds. The tag
     ;; (T_HAMT_NODE_COLLISION, eve.vs) and its seal treatment
     ;; ("0 slots — no ExtCIDs", the _seal_walk_slots no-op default)
     ;; live in eve.vs; this section supplies the node kind and
     ;; its arms.
     ;;
     ;; Kernel layout (eve's 36-B header shifted past the 256-B own header
     ;; + tag, the same translation every other node kind got; a collision node holds no slot):
     ;;   [own header 256][tag=0x03@256][count:u8@257][pad:3]
     ;;   [hash:16B@261][pad:16B@277]
     ;;   [entries @293: per entry [klen:i32][kbytes][vlen:i32][vbytes]]
     ;; Entries share the ONE stored hash (they collided on all 128
     ;; bits — with 5-bit slices over a 16-B digest, slice-equality at
     ;; every shift through MAX_SHIFT implies full-hash equality, which
     ;; is also why eve stores a single collisionHash). Same entry
     ;; tuple format as the bitmap kv region, so skip_to_kv walks it
     ;; and hm_dump_kv copies it verbatim.
     ;;
     ;; ONE CONTENT, ONE BUCKET (unit KD, 2026-10-07). A bucket holds
     ;; exactly the map's keys of its one full 128-bit hash, in key-byte
     ;; order (coll_key_before), and sits where that hash's slices lead.
     ;; Every writer keeps it so: make_collision_node_kv orders its two
     ;; entries, collision_assoc inserts at the key's order position,
     ;; collision_dissoc removes in place, and a key of ANY OTHER hash
     ;; that reaches a bucket splits it (collision_split) instead of
     ;; joining it. eve's collisionAssoc (frozen src/vs/eve/hamt.js),
     ;; which this section first mirrored, appended any key that reached
     ;; the bucket — never consulting its hash — so a key sharing only
     ;; the bucket's level prefix was absorbed under the bucket's hash,
     ;; and both orders appended in arrival order: one logical map had
     ;; per-order shapes, kvHashes and SHAs (measured,
     ;; test/aegis/kw3_merkle_parity_test.js "[HAMT-core defect]" and
     ;; the bucket-order test beside it). A bucket's bytes are now one
     ;; function of its entries, so the map's SHA is
     ;; one function of the map's content.
     (wasm/global HAMTK_COLL_COUNT_OFF        257)
     (wasm/global HAMTK_COLL_HASH_OFF         261)
     (wasm/global HAMTK_COLL_ENTRIES_OFF      293)
     (wasm/global HAMTK_COLL_HEADER_PAYLOAD    36)

     ;; alloc_collision_shell — fresh collision block: CID + tag +
     ;; zeroed header pads + count + shared hash (copied from
     ;; hash_off). Entries region left for the caller to fill; caller
     ;; seals. Returns block or negative sentinel.
     (wasm/defn- alloc_collision_shell [count hash_off kv_total]
       (wasm/let [total :- :i32 (wasm/+ (wasm/global-get HAMTK_COLL_ENTRIES_OFF)
                                  kv_total)
               class :- :i32 (node_class total)
               block :- :i32 0]
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_node class total))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (init_block_extcid block)
         (wasm/i64-store (wasm/+ block 0) (wasm/global-get HAMT_NODE_CID_LO)
                      :memory data)
         (wasm/i64-store (wasm/+ block 8) (wasm/global-get HAMT_NODE_CID_HI)
                      :memory data)
         (write_block_type_tag block (wasm/global-get T_HAMT_NODE_COLLISION))
         ;; Full header init (rule 12): count byte + both pad runs.
         (wasm/memory-fill (wasm/+ block (wasm/global-get HAMTK_COLL_COUNT_OFF)) 0
                        (wasm/global-get HAMTK_COLL_HEADER_PAYLOAD)
                        :memory data)
         (wasm/i32-store8 (wasm/+ block (wasm/global-get HAMTK_COLL_COUNT_OFF))
                       count :memory data)
         (wasm/memory-copy (wasm/+ block (wasm/global-get HAMTK_COLL_HASH_OFF))
                        hash_off (wasm/global-get HASH_SIZE) :memory data)
         block))

     ;; coll_key_before — 1 iff the key bytes [a, a+alen) sort before
     ;; [b, b+blen): byte by byte, a proper prefix first — merkle.vs
     ;; mt_cmp's kvHash tie-break order. A bucket keeps
     ;; its entries in this order (the section header).
     (wasm/defn- coll_key_before [a alen b blen]
       (wasm/let [n :- :i32 (wasm/select alen blen (wasm/<u alen blen))
               i :- :i32 0
               x :- :i32 0
               y :- :i32 0]
         (wasm/block d
           (wasm/loop step
             (wasm/br-if d (wasm/>=u i n))
             (wasm/set! x (wasm/i32-load8-u (wasm/+ a i) :memory data))
             (wasm/set! y (wasm/i32-load8-u (wasm/+ b i) :memory data))
             (wasm/when (wasm/not= x y) (wasm/return (wasm/<u x y)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/<u alen blen)))

     ;; coll_put_entry — one [klen:i32][kbytes][vlen:i32][vbytes] tuple at
     ;; dst; answers the offset past it.
     (wasm/defn- coll_put_entry [dst key_off key_len val_off val_len]
       (wasm/i32-store dst key_len :memory data)
       (wasm/memory-copy (wasm/+ dst 4) key_off key_len :memory data)
       (wasm/i32-store (wasm/+ dst (wasm/+ 4 key_len)) val_len :memory data)
       (wasm/memory-copy (wasm/+ dst (wasm/+ 8 key_len)) val_off val_len
                      :memory data)
       (wasm/+ dst (wasm/+ 8 (wasm/+ key_len val_len))))

     ;; make_collision_node_kv — fresh 2-entry bucket (eve
     ;; allocCollisionNode over [existing, incoming]), its two entries
     ;; in key order (coll_key_before). Argument convention matches
     ;; make_two_entry_node: entry a's value comes as a [vlen:i32][vbytes]
     ;; block from a parent's kv region; entry b as (ptr, len) pairs.
     (wasm/defn- make_collision_node_kv
         [hash_off key_a key_a_len val_a_block key_b key_b_len val_b val_b_len]
       (wasm/let [val_a_len :- :i32 (wasm/i32-load val_a_block :memory data)
               kv_total :- :i32 (wasm/+ (wasm/+ 8 (wasm/+ key_a_len val_a_len))
                                     (wasm/+ 8 (wasm/+ key_b_len val_b_len)))
               b_first :- :i32 (coll_key_before key_b key_b_len key_a key_a_len)
               block :- :i32 (alloc_collision_shell 2 hash_off kv_total)
               dst :- :i32 0]
         (wasm/when (wasm/< block 0) (wasm/return block))
         (wasm/set! dst (wasm/+ block (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))
         ;; entry b first when its key sorts first.
         (wasm/when b_first
           (wasm/set! dst (coll_put_entry dst key_b key_b_len val_b val_b_len)))
         ;; entry a: [klen][kbytes] + the val block verbatim.
         (wasm/i32-store dst key_a_len :memory data)
         (wasm/memory-copy (wasm/+ dst 4) key_a key_a_len :memory data)
         (wasm/set! dst (wasm/+ dst (wasm/+ 4 key_a_len)))
         (wasm/memory-copy dst val_a_block (wasm/+ 4 val_a_len) :memory data)
         (wasm/set! dst (wasm/+ dst (wasm/+ 4 val_a_len)))
         ;; else entry b after it: all four fields from the caller's pointers.
         (wasm/when (wasm/zero? b_first)
           (wasm/set! dst (coll_put_entry dst key_b key_b_len val_b val_b_len)))
         (seal_block block (wasm/+ (wasm/global-get HAMTK_COLL_HEADER_PAYLOAD)
                                kv_total))
         block))

     ;; collision_split — the key (kh, key, val) reached the bucket `node`
     ;; at `shift` with a hash OTHER than the bucket's: Clojure's
     ;; HashCollisionNode.assoc nesting. The bucket goes one level down
     ;; under a fresh bitmap node at `shift` — where the two hashes'
     ;; slices at `shift` differ, that node holds the bucket as its one
     ;; child and the key inline; where they agree, a one-child node over
     ;; the split one level deeper (make_two_entry_node's chain, for the
     ;; same reason). The descent that reached the bucket matched every
     ;; slice above `shift` and the hashes differ, so a slice differs by
     ;; MAX_SHIFT and the chain ends. The bucket block itself is shared
     ;; unchanged (immutable: buckets are never stamped), so the map is
     ;; node for node the one node_assoc builds when the key goes in
     ;; before the bucket forms. Fresh nodes are sealed and unowned, as
     ;; make_two_entry_node's chain; added_flag_off is set to 1.
     (wasm/defn- collision_split
         [node kh key_off key_len val_off val_len shift added_flag_off]
       (wasm/let [ch :- :i32 (wasm/+ node (wasm/global-get HAMTK_COLL_HASH_OFF))
               bit_c :- :i32 (bitpos ch shift)
               bit_k :- :i32 (bitpos kh shift)
               sub :- :i32 0
               kv_total :- :i32 0
               total :- :i32 0
               class :- :i32 0
               block :- :i32 0
               dst :- :i32 0]
         (wasm/when (wasm/= bit_c bit_k)
           (wasm/set! sub (collision_split node kh key_off key_len val_off val_len
                                           (wasm/+ shift (wasm/global-get SHIFT_STEP))
                                           added_flag_off))
           (wasm/when (wasm/< sub 0) (wasm/return sub))
           (wasm/set! total (node_total_size 1 0 0))
           (wasm/set! class (node_class total))
           (wasm/when (wasm/< class 0) (wasm/return -1))
           (wasm/set! block (alloc_node class total))
           (wasm/when (wasm/< block 0) (wasm/return block))
           (write_node_header block 0 bit_c 0)
           (write_extcid_local (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)) sub)
           (seal_block block (node_payload_size 1 0 0))
           (wasm/return block))
         ;; the slices differ here: the bucket at bit_c, the key inline at bit_k
         (wasm/set! kv_total (wasm/+ 8 (wasm/+ key_len val_len)))
         (wasm/set! total (node_total_size 1 1 kv_total))
         (wasm/set! class (node_class total))
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_node class total))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_node_header block bit_k bit_c kv_total)
         (wasm/set! dst (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)))
         (write_extcid_local dst node)
         (wasm/set! dst (wasm/+ dst (wasm/global-get EXTCID_CORE)))
         (wasm/memory-copy dst kh (wasm/global-get HASH_SIZE) :memory data)
         (wasm/set! dst (coll_put_entry (wasm/+ dst (wasm/global-get HASH_SIZE))
                                        key_off key_len val_off val_len))
         (wasm/i32-store added_flag_off 1 :memory data)
         (seal_block block (node_payload_size 1 1 kv_total))
         block))

     ;; collision_assoc — a key reaching the bucket `node` at `shift`.
     ;; Its hash the bucket's: replace the matching key's entry, or
     ;; insert a new one at its key-order position (coll_key_before) —
     ;; a fresh node either way (persistent CoW), the stored hash kept.
     ;; Any other hash: collision_split (the section header: ONE CONTENT,
     ;; ONE BUCKET).
     (wasm/defn- collision_assoc
         [node kh key_off key_len val_off val_len shift added_flag_off]
       (wasm/let [cnt :- :i32 (wasm/i32-load8-u
                             (wasm/+ node (wasm/global-get HAMTK_COLL_COUNT_OFF))
                             :memory data)
               entries :- :i32 (wasm/+ node
                                    (wasm/global-get HAMTK_COLL_ENTRIES_OFF))
               old_total :- :i32 (wasm/- (skip_to_kv entries cnt) entries)
               off :- :i32 entries
               i :- :i32 0
               klen :- :i32 0
               vlen :- :i32 0
               hit_off :- :i32 -1
               hit_total :- :i32 0
               ins_off :- :i32 -1
               new_total :- :i32 0
               block :- :i32 0
               dst :- :i32 0
               before :- :i32 0
               after :- :i32 0]
         (wasm/when (wasm/zero? (hashes_equal kh (wasm/+ node (wasm/global-get HAMTK_COLL_HASH_OFF))))
           (wasm/return (collision_split node kh key_off key_len val_off val_len
                                         shift added_flag_off)))
         ;; Scan for an existing entry with these key bytes, and for the
         ;; first entry whose key sorts after them (the insertion point).
         (wasm/block d
           (wasm/loop step
             (wasm/br-if d (wasm/>=u i cnt))
             (wasm/set! klen (wasm/i32-load off :memory data))
             (wasm/set! vlen (wasm/i32-load (wasm/+ off (wasm/+ 4 klen)) :memory data))
             (wasm/when (wasm/bit-and (wasm/= klen key_len) (wasm/= hit_off -1))
               (wasm/when (bytes_equal (wasm/+ off 4) key_off key_len)
                 (wasm/set! hit_off off)
                 (wasm/set! hit_total (wasm/+ 8 (wasm/+ klen vlen)))))
             (wasm/when (wasm/= ins_off -1)
               (wasm/when (coll_key_before key_off key_len (wasm/+ off 4) klen)
                 (wasm/set! ins_off off)))
             (wasm/set! off (wasm/+ off (wasm/+ 8 (wasm/+ klen vlen))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/when (wasm/= ins_off -1) (wasm/set! ins_off off))   ;; past the last entry
         (wasm/if (wasm/= hit_off -1)
           ;; Insert: count+1, the entries before ins_off, the new tuple,
           ;; the entries after it.
           (wasm/do
             (wasm/set! new_total (wasm/+ old_total
                                    (wasm/+ 8 (wasm/+ key_len val_len))))
             (wasm/set! block (alloc_collision_shell
                             (wasm/+ cnt 1)
                             (wasm/+ node (wasm/global-get HAMTK_COLL_HASH_OFF))
                             new_total))
             (wasm/when (wasm/< block 0) (wasm/return block))
             (wasm/set! dst (wasm/+ block
                              (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))
             (wasm/set! before (wasm/- ins_off entries))
             (wasm/set! after (wasm/- old_total before))
             (wasm/when before
               (wasm/memory-copy dst entries before :memory data))
             (wasm/set! dst (coll_put_entry (wasm/+ dst before)
                                            key_off key_len val_off val_len))
             (wasm/when after
               (wasm/memory-copy dst ins_off after :memory data))
             (wasm/i32-store added_flag_off 1 :memory data))
           ;; Replace: same count, hit entry's value swapped.
           (wasm/do
             (wasm/set! new_total (wasm/+ (wasm/- old_total hit_total)
                                    (wasm/+ 8 (wasm/+ key_len val_len))))
             (wasm/set! block (alloc_collision_shell
                             cnt
                             (wasm/+ node (wasm/global-get HAMTK_COLL_HASH_OFF))
                             new_total))
             (wasm/when (wasm/< block 0) (wasm/return block))
             (wasm/set! dst (wasm/+ block
                              (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))
             (wasm/set! before (wasm/- hit_off entries))
             (wasm/set! after (wasm/- old_total (wasm/+ before hit_total)))
             (wasm/when before
               (wasm/memory-copy dst entries before :memory data)
               (wasm/set! dst (wasm/+ dst before)))
             (wasm/i32-store dst key_len :memory data)
             (wasm/memory-copy (wasm/+ dst 4) key_off key_len :memory data)
             (wasm/i32-store (wasm/+ dst (wasm/+ 4 key_len)) val_len :memory data)
             (wasm/memory-copy (wasm/+ dst (wasm/+ 8 key_len)) val_off val_len
                            :memory data)
             (wasm/set! dst (wasm/+ dst (wasm/+ 8 (wasm/+ key_len val_len))))
             (wasm/when after
               (wasm/memory-copy dst (wasm/+ hit_off hit_total) after
                              :memory data))
             (wasm/i32-store added_flag_off 0 :memory data)))
         (seal_block block (wasm/+ (wasm/global-get HAMTK_COLL_HEADER_PAYLOAD)
                                new_total))
         block))

     ;; collision_dissoc — eve collisionDissoc. Sentinels match
     ;; node_dissoc's protocol: -1 not-found, -2 emptied, -3 alloc
     ;; failure, else the fresh node. A 1-entry survivor node is KEPT
     ;; as a collision node, exactly as eve does
     ;; — the parent does not re-inline.
     (wasm/defn- collision_dissoc [node key_off key_len]
       (wasm/let [cnt :- :i32 (wasm/i32-load8-u
                             (wasm/+ node (wasm/global-get HAMTK_COLL_COUNT_OFF))
                             :memory data)
               entries :- :i32 (wasm/+ node
                                    (wasm/global-get HAMTK_COLL_ENTRIES_OFF))
               old_total :- :i32 (wasm/- (skip_to_kv entries cnt) entries)
               off :- :i32 entries
               i :- :i32 0
               klen :- :i32 0
               vlen :- :i32 0
               hit_off :- :i32 -1
               hit_total :- :i32 0
               new_total :- :i32 0
               block :- :i32 0
               dst :- :i32 0
               before :- :i32 0
               after :- :i32 0]
         (wasm/block d
           (wasm/loop step
             (wasm/br-if d (wasm/>=u i cnt))
             (wasm/set! klen (wasm/i32-load off :memory data))
             (wasm/set! vlen (wasm/i32-load (wasm/+ off (wasm/+ 4 klen)) :memory data))
             (wasm/when (wasm/bit-and (wasm/= klen key_len) (wasm/= hit_off -1))
               (wasm/when (bytes_equal (wasm/+ off 4) key_off key_len)
                 (wasm/set! hit_off off)
                 (wasm/set! hit_total (wasm/+ 8 (wasm/+ klen vlen)))))
             (wasm/set! off (wasm/+ off (wasm/+ 8 (wasm/+ klen vlen))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/when (wasm/= hit_off -1) (wasm/return -1))
         (wasm/when (wasm/= cnt 1) (wasm/return -2))
         (wasm/set! new_total (wasm/- old_total hit_total))
         (wasm/set! block (alloc_collision_shell
                         (wasm/- cnt 1)
                         (wasm/+ node (wasm/global-get HAMTK_COLL_HASH_OFF))
                         new_total))
         (wasm/when (wasm/< block 0) (wasm/return -3))
         (wasm/set! dst (wasm/+ block (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))
         (wasm/set! before (wasm/- hit_off entries))
         (wasm/set! after (wasm/- old_total (wasm/+ before hit_total)))
         (wasm/when before
           (wasm/memory-copy dst entries before :memory data)
           (wasm/set! dst (wasm/+ dst before)))
         (wasm/when after
           (wasm/memory-copy dst (wasm/+ hit_off hit_total) after :memory data))
         (seal_block block (wasm/+ (wasm/global-get HAMTK_COLL_HEADER_PAYLOAD)
                                new_total))
         block))

     ;; make_two_entry_node — node holding two distinct KV pairs. If
     ;; the two hash slices at `shift` collide, recurses one level
     ;; down to produce a one-child node whose single child contains
     ;; both entries.
     ;;
     ;; val_a is passed as the absolute offset of a [vlen:i32][vbytes]
     ;; block (from a parent's existing kv region — we extract vlen
     ;; inline). val_b is passed as (val_b_ptr, val_b_len) directly
     ;; from the caller's args.
     (wasm/defn- make_two_entry_node
         [hash_a key_a key_a_len val_a_block
          hash_b key_b key_b_len val_b val_b_len shift]
       (wasm/let [val_a_len :- :i32
                 (wasm/i32-load val_a_block :memory data)
               val_a :- :i32 (wasm/+ val_a_block 4)
               bit_a :- :i32 (bitpos hash_a shift)
               bit_b :- :i32 (bitpos hash_b shift)
               sub_node :- :i32 0
               data_bm :- :i32 0
               di_a :- :i32 0
               di_b :- :i32 0
               kv_total :- :i32 0
               total :- :i32 0
               class :- :i32 0
               block :- :i32 0
               hash_dst :- :i32 0
               kv_dst :- :i32 0]
         ;; Collision at this shift: build a single-child node whose
         ;; child contains both entries at shift+SHIFT_STEP.
         (wasm/when (wasm/= bit_a bit_b)
           ;; Shift exhausted → the two hashes agreed on every slice,
           ;; i.e. all 128 bits: a true hash collision. Was defect (c)'s
           ;; `(wasm/unreachable)`; now the collision bucket eve allocates
           ;; (hash_a is the shared hash — equal to hash_b here).
           (wasm/when (wasm/>u (wasm/+ shift (wasm/global-get SHIFT_STEP))
                         (wasm/global-get MAX_SHIFT))
             (wasm/return (make_collision_node_kv
                         hash_a key_a key_a_len val_a_block
                         key_b key_b_len val_b val_b_len)))
           (wasm/set! sub_node
             (make_two_entry_node hash_a key_a key_a_len val_a_block
                                  hash_b key_b key_b_len val_b val_b_len
                                  (wasm/+ shift (wasm/global-get SHIFT_STEP))))
           (wasm/when (wasm/< sub_node 0) (wasm/return sub_node))
           ;; One-child bitmap node: data_bm=0, node_bm=bit_a.
           (wasm/set! total (node_total_size 1 0 0))
           (wasm/set! class (node_class total))
           (wasm/when (wasm/< class 0) (wasm/return -1))
           (wasm/set! block (alloc_node class total))
           (wasm/when (wasm/< block 0) (wasm/return block))
           (write_node_header block 0 bit_a 0)
           ;; The one child slot, referencing sub_node (write_extcid_local: eve.vs slot_store writes it whole).
           (wasm/set! hash_dst (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)))
           (write_extcid_local hash_dst sub_node)
           (seal_block block (node_payload_size 1 0 0))
           (wasm/return block))

         ;; Distinct slots: build a two-data node. data_bm = a|b;
         ;; hashes + kv sorted by slot index.
         (wasm/set! data_bm (wasm/bit-or bit_a bit_b))
         (wasm/set! di_a (get_index data_bm bit_a))
         (wasm/set! di_b (get_index data_bm bit_b))
         (wasm/set! kv_total (wasm/+ 16 (wasm/+ key_a_len
                                       (wasm/+ val_a_len
                                            (wasm/+ key_b_len val_b_len)))))
         (wasm/set! total (node_total_size 0 2 kv_total))
         (wasm/set! class (node_class total))
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_node class total))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_node_header block data_bm 0 kv_total)
         ;; Hashes region: 2 × 16 B in sorted (di) order.
         (wasm/set! hash_dst (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)))
         (wasm/if (wasm/<u di_a di_b)
           (wasm/do
             (wasm/memory-copy hash_dst hash_a
                            (wasm/global-get HASH_SIZE) :memory data)
             (wasm/memory-copy (wasm/+ hash_dst (wasm/global-get HASH_SIZE))
                            hash_b (wasm/global-get HASH_SIZE) :memory data))
           (wasm/do
             (wasm/memory-copy hash_dst hash_b
                            (wasm/global-get HASH_SIZE) :memory data)
             (wasm/memory-copy (wasm/+ hash_dst (wasm/global-get HASH_SIZE))
                            hash_a (wasm/global-get HASH_SIZE) :memory data)))
         ;; KV region: 2 tuples in the same sorted order.
         (wasm/set! kv_dst (wasm/+ hash_dst (wasm/* 2 (wasm/global-get HASH_SIZE))))
         (wasm/if (wasm/<u di_a di_b)
           (wasm/do
             ;; Entry a first.
             (wasm/i32-store kv_dst key_a_len :memory data)
             (wasm/memory-copy (wasm/+ kv_dst 4) key_a key_a_len :memory data)
             (wasm/i32-store (wasm/+ kv_dst (wasm/+ 4 key_a_len))
                          val_a_len :memory data)
             (wasm/memory-copy (wasm/+ kv_dst (wasm/+ 8 key_a_len))
                            val_a val_a_len :memory data)
             (wasm/set! kv_dst (wasm/+ kv_dst (wasm/+ 8
                                             (wasm/+ key_a_len val_a_len))))
             ;; Then entry b.
             (wasm/i32-store kv_dst key_b_len :memory data)
             (wasm/memory-copy (wasm/+ kv_dst 4) key_b key_b_len :memory data)
             (wasm/i32-store (wasm/+ kv_dst (wasm/+ 4 key_b_len))
                          val_b_len :memory data)
             (wasm/memory-copy (wasm/+ kv_dst (wasm/+ 8 key_b_len))
                            val_b val_b_len :memory data))
           (wasm/do
             ;; Entry b first.
             (wasm/i32-store kv_dst key_b_len :memory data)
             (wasm/memory-copy (wasm/+ kv_dst 4) key_b key_b_len :memory data)
             (wasm/i32-store (wasm/+ kv_dst (wasm/+ 4 key_b_len))
                          val_b_len :memory data)
             (wasm/memory-copy (wasm/+ kv_dst (wasm/+ 8 key_b_len))
                            val_b val_b_len :memory data)
             (wasm/set! kv_dst (wasm/+ kv_dst (wasm/+ 8
                                             (wasm/+ key_b_len val_b_len))))
             ;; Then entry a.
             (wasm/i32-store kv_dst key_a_len :memory data)
             (wasm/memory-copy (wasm/+ kv_dst 4) key_a key_a_len :memory data)
             (wasm/i32-store (wasm/+ kv_dst (wasm/+ 4 key_a_len))
                          val_a_len :memory data)
             (wasm/memory-copy (wasm/+ kv_dst (wasm/+ 8 key_a_len))
                            val_a val_a_len :memory data)))
         (seal_block block (node_payload_size 0 2 kv_total))
         block))

     ;; ============================================================
     ;; Rebuild helpers
     ;;
     ;; Each emits a FRESH bitmap-node block: reads the old node's
     ;; regions directly out of $data, splices one edit in, writes
     ;; the result into a new alloc_block'd block. No scratch staging.
     ;; Old node is NOT freed here — retirement happens via the
     ;; tier-stack eviction path, not this code; callers simply
     ;; publish the new root and let the old one go unreferenced.
     ;; ============================================================

     ;; read_kv_entry_vlen_off — given the kv-region base + entry index
     ;; di, returns the absolute $data offset of the entry's
     ;; [klen:i32][kbytes][vlen:i32][vbytes] tuple. Same as skip_to_kv
     ;; but with a more intention-revealing name at call sites.
     (wasm/defn- entry_off [kv_base di]
       (skip_to_kv kv_base di))

     ;; rebuild_with_replaced_value — same-key update. All bitmaps +
     ;; child slots + hashes stay; only the di-th entry's value region
     ;; changes (possibly a different length).
     (wasm/defn- rebuild_with_replaced_value [node cc dc di val_off val_len]
       (wasm/let [children_bytes :- :i32 (wasm/* cc (wasm/global-get EXTCID_CORE))
               hashes_bytes :- :i32 (wasm/* dc (wasm/global-get HASH_SIZE))
               old_kv_total :- :i32 0
               old_kv_base :- :i32 0
               old_entry_off :- :i32 0
               old_klen :- :i32 0
               old_kv_body_len :- :i32 0    ;; = 4 + klen
               old_vlen :- :i32 0
               old_entry_len :- :i32 0     ;; = 8 + klen + old_vlen
               before_bytes :- :i32 0
               after_bytes :- :i32 0
               new_kv_total :- :i32 0
               new_block :- :i32 0
               new_entry_dst :- :i32 0
               new_vlen_dst :- :i32 0
               data_bm :- :i32 (read_data_bm node)
               node_bm :- :i32 (read_node_bm node)
               src_children :- :i32 (wasm/+ node (wasm/global-get NODE_CHILDREN_OFF))
               src_hashes :- :i32 0
               src_kv :- :i32 0]
         (wasm/set! src_hashes (wasm/+ src_children children_bytes))
         (wasm/set! src_kv (wasm/+ src_hashes hashes_bytes))
         (wasm/set! old_kv_total
           (wasm/bit-or
             (wasm/shr-u (wasm/i32-load (wasm/+ node (wasm/global-get NODE_FLAGS_OFF))
                                  :memory data) 16)
             0))
         (wasm/set! old_kv_base src_kv)
         (wasm/set! old_entry_off (entry_off old_kv_base di))
         (wasm/set! old_klen (wasm/i32-load old_entry_off :memory data))
         (wasm/set! old_kv_body_len (wasm/+ 4 old_klen))
         (wasm/set! old_vlen
           (wasm/i32-load (wasm/+ old_entry_off old_kv_body_len) :memory data))
         (wasm/set! old_entry_len (wasm/+ 8 (wasm/+ old_klen old_vlen)))
         (wasm/set! before_bytes (wasm/- old_entry_off old_kv_base))
         (wasm/set! after_bytes
           (wasm/- old_kv_total (wasm/+ before_bytes old_entry_len)))
         (wasm/set! new_kv_total
           (wasm/+ (wasm/+ before_bytes (wasm/+ 8 (wasm/+ old_klen val_len)))
                after_bytes))
         ;; Alloc the new node and write header + memcopy each region
         ;; directly. No scratch intermediary.
         (wasm/let [total :- :i32 (node_total_size cc dc new_kv_total)
                 class :- :i32 (node_class total)
                 dst_children :- :i32 0
                 dst_hashes :- :i32 0
                 dst_kv :- :i32 0]
           (wasm/when (wasm/< class 0) (wasm/return -1))
           (wasm/set! new_block (alloc_node class total))
           (wasm/when (wasm/< new_block 0) (wasm/return new_block))
           (write_node_header new_block data_bm node_bm new_kv_total)
           (wasm/set! dst_children
             (wasm/+ new_block (wasm/global-get NODE_CHILDREN_OFF)))
           (wasm/when children_bytes
             (wasm/memory-copy dst_children src_children
                            children_bytes :memory data))
           (wasm/set! dst_hashes (wasm/+ dst_children children_bytes))
           (wasm/when hashes_bytes
             (wasm/memory-copy dst_hashes src_hashes
                            hashes_bytes :memory data))
           (wasm/set! dst_kv (wasm/+ dst_hashes hashes_bytes))
           (wasm/when before_bytes
             (wasm/memory-copy dst_kv old_kv_base before_bytes :memory data))
           ;; Write the replaced entry: klen, key bytes, new vlen,
           ;; new val bytes.
           (wasm/set! new_entry_dst (wasm/+ dst_kv before_bytes))
           (wasm/i32-store new_entry_dst old_klen :memory data)
           (wasm/memory-copy (wasm/+ new_entry_dst 4)
                          (wasm/+ old_entry_off 4) old_klen :memory data)
           (wasm/set! new_vlen_dst (wasm/+ new_entry_dst (wasm/+ 4 old_klen)))
           (wasm/i32-store new_vlen_dst val_len :memory data)
           (wasm/memory-copy (wasm/+ new_vlen_dst 4) val_off val_len :memory data)
           (wasm/when after_bytes
             (wasm/memory-copy (wasm/+ new_vlen_dst (wasm/+ 4 val_len))
                            (wasm/+ old_entry_off old_entry_len)
                            after_bytes :memory data))
           (seal_block new_block (node_payload_size cc dc new_kv_total))
           new_block)))

     ;; write_extcid_local — the slot referencing child_block: eve.vs slot_store writes the whole 64-B slot (page-CID,
     ;; INNER_OFFSET, VERSION 3, FLAGS = ACTIVE | the child's seal-equality bits, the child's image @32) and nothing past
     ;; it — a child slot, and the same for a kv VALUE reference (hm_assoc_off), which the node's seal recognises
     ;; (eve.vs _ser_is_ref) and images by its SHA like a child slot. Caller must have already seal_block'd
     ;; child_block (eager-seal contract). eve_core.vs ec_hm_put calls it too.
     (wasm/defn- write_extcid_local {:return :none} [slot_off child_block]
       (slot_store slot_off child_block))

     ;; rebuild_data_to_child — promote a data-bit into a node-bit.
     ;; Used when a new key's hash slice collides with an existing
     ;; inline entry's slice at the current shift: replace the inline
     ;; entry with a child subtree containing both entries.
     ;;
     ;; Caller supplies the already-constructed new_child block_off
     ;; (typically from make_two_entry_node).
     (wasm/defn- rebuild_data_to_child
         [node data_bm node_bm cc dc bit di new_child]
       (wasm/let [new_data_bm :- :i32 (wasm/bit-and data_bm (wasm/bit-xor bit -1))
               new_node_bm :- :i32 (wasm/bit-or node_bm bit)
               new_cc :- :i32 (wasm/+ cc 1)
               new_dc :- :i32 (wasm/- dc 1)
               ci :- :i32 (get_index new_node_bm bit)
               src_children :- :i32 (wasm/+ node (wasm/global-get NODE_CHILDREN_OFF))
               old_children_bytes :- :i32 (wasm/* cc (wasm/global-get EXTCID_CORE))
               old_hashes_bytes :- :i32 (wasm/* dc (wasm/global-get HASH_SIZE))
               old_kv_total :- :i32
                 (wasm/shr-u (wasm/i32-load (wasm/+ node (wasm/global-get NODE_FLAGS_OFF))
                                      :memory data) 16)
               src_hashes :- :i32 0
               src_kv :- :i32 0
               old_entry_off :- :i32 0
               old_klen :- :i32 0
               old_vlen :- :i32 0
               old_entry_len :- :i32 0
               before_kv :- :i32 0
               after_kv :- :i32 0
               new_kv_total :- :i32 0
               before_hash_bytes :- :i32 (wasm/* di (wasm/global-get HASH_SIZE))
               after_hash_bytes :- :i32
                 (wasm/* (wasm/- dc (wasm/+ di 1)) (wasm/global-get HASH_SIZE))
               before_ci_bytes :- :i32 (wasm/* ci (wasm/global-get EXTCID_CORE))
               after_ci_bytes :- :i32
                 (wasm/* (wasm/- cc ci) (wasm/global-get EXTCID_CORE))
               total :- :i32 0
               class :- :i32 0
               block :- :i32 0
               dst_children :- :i32 0
               dst_hashes :- :i32 0
               dst_kv :- :i32 0]
         (wasm/set! src_hashes (wasm/+ src_children old_children_bytes))
         (wasm/set! src_kv (wasm/+ src_hashes old_hashes_bytes))
         (wasm/set! old_entry_off (entry_off src_kv di))
         (wasm/set! old_klen (wasm/i32-load old_entry_off :memory data))
         (wasm/set! old_vlen
           (wasm/i32-load (wasm/+ old_entry_off (wasm/+ 4 old_klen)) :memory data))
         (wasm/set! old_entry_len (wasm/+ 8 (wasm/+ old_klen old_vlen)))
         (wasm/set! before_kv (wasm/- old_entry_off src_kv))
         (wasm/set! after_kv (wasm/- old_kv_total (wasm/+ before_kv old_entry_len)))
         (wasm/set! new_kv_total (wasm/- old_kv_total old_entry_len))
         (wasm/set! total (node_total_size new_cc new_dc new_kv_total))
         (wasm/set! class (node_class total))
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_node class total))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_node_header block new_data_bm new_node_bm new_kv_total)
         (wasm/set! dst_children (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)))
         ;; Children region: insert new_child at slot ci.
         (wasm/when before_ci_bytes
           (wasm/memory-copy dst_children src_children
                          before_ci_bytes :memory data))
         (write_extcid_local (wasm/+ dst_children before_ci_bytes) new_child)
         (wasm/when after_ci_bytes
           (wasm/memory-copy (wasm/+ dst_children
                               (wasm/+ before_ci_bytes (wasm/global-get EXTCID_CORE)))
                          (wasm/+ src_children before_ci_bytes)
                          after_ci_bytes :memory data))
         ;; Hashes region: drop the di-th hash.
         (wasm/set! dst_hashes
           (wasm/+ dst_children (wasm/* new_cc (wasm/global-get EXTCID_CORE))))
         (wasm/when before_hash_bytes
           (wasm/memory-copy dst_hashes src_hashes
                          before_hash_bytes :memory data))
         (wasm/when after_hash_bytes
           (wasm/memory-copy (wasm/+ dst_hashes before_hash_bytes)
                          (wasm/+ src_hashes
                               (wasm/+ before_hash_bytes
                                    (wasm/global-get HASH_SIZE)))
                          after_hash_bytes :memory data))
         ;; KV region: drop the di-th entry.
         (wasm/set! dst_kv
           (wasm/+ dst_hashes (wasm/* new_dc (wasm/global-get HASH_SIZE))))
         (wasm/when before_kv
           (wasm/memory-copy dst_kv src_kv before_kv :memory data))
         (wasm/when after_kv
           (wasm/memory-copy (wasm/+ dst_kv before_kv)
                          (wasm/+ old_entry_off old_entry_len)
                          after_kv :memory data))
         (seal_block block (node_payload_size new_cc new_dc new_kv_total))
         block))

     ;; rebuild_with_added_entry — slot is currently empty at this
     ;; shift; add a new inline kv entry. data_bm gains the bit; cc
     ;; unchanged; dc += 1.
     (wasm/defn- rebuild_with_added_entry
         [node data_bm node_bm cc dc bit
          kh key_off key_len val_off val_len]
       (wasm/let [new_data_bm :- :i32 (wasm/bit-or data_bm bit)
               new_dc :- :i32 (wasm/+ dc 1)
               di :- :i32 (get_index new_data_bm bit)
               children_bytes :- :i32 (wasm/* cc (wasm/global-get EXTCID_CORE))
               old_hashes_bytes :- :i32 (wasm/* dc (wasm/global-get HASH_SIZE))
               old_kv_total :- :i32
                 (wasm/shr-u (wasm/i32-load (wasm/+ node (wasm/global-get NODE_FLAGS_OFF))
                                      :memory data) 16)
               src_children :- :i32 (wasm/+ node (wasm/global-get NODE_CHILDREN_OFF))
               src_hashes :- :i32 0
               src_kv :- :i32 0
               before_hash_bytes :- :i32 (wasm/* di (wasm/global-get HASH_SIZE))
               after_hash_bytes :- :i32
                 (wasm/* (wasm/- dc di) (wasm/global-get HASH_SIZE))
               new_entry_len :- :i32 (wasm/+ 8 (wasm/+ key_len val_len))
               new_kv_total :- :i32 (wasm/+ old_kv_total new_entry_len)
               kv_split_off :- :i32 0   ;; src kv offset where new entry lands
               before_kv_bytes :- :i32 0
               after_kv_bytes :- :i32 0
               total :- :i32 0
               class :- :i32 0
               block :- :i32 0
               dst_children :- :i32 0
               dst_hashes :- :i32 0
               dst_kv :- :i32 0
               new_entry_dst :- :i32 0]
         (wasm/set! src_hashes (wasm/+ src_children children_bytes))
         (wasm/set! src_kv (wasm/+ src_hashes old_hashes_bytes))
         (wasm/set! kv_split_off (entry_off src_kv di))
         (wasm/set! before_kv_bytes (wasm/- kv_split_off src_kv))
         (wasm/set! after_kv_bytes (wasm/- old_kv_total before_kv_bytes))
         (wasm/set! total (node_total_size cc new_dc new_kv_total))
         (wasm/set! class (node_class total))
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_node class total))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_node_header block new_data_bm node_bm new_kv_total)
         (wasm/set! dst_children (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)))
         (wasm/when children_bytes
           (wasm/memory-copy dst_children src_children
                          children_bytes :memory data))
         ;; Hashes: copy before, insert new, copy after.
         (wasm/set! dst_hashes (wasm/+ dst_children children_bytes))
         (wasm/when before_hash_bytes
           (wasm/memory-copy dst_hashes src_hashes
                          before_hash_bytes :memory data))
         (wasm/memory-copy (wasm/+ dst_hashes before_hash_bytes) kh
                        (wasm/global-get HASH_SIZE) :memory data)
         (wasm/when after_hash_bytes
           (wasm/memory-copy (wasm/+ dst_hashes
                               (wasm/+ before_hash_bytes
                                    (wasm/global-get HASH_SIZE)))
                          (wasm/+ src_hashes before_hash_bytes)
                          after_hash_bytes :memory data))
         ;; KV: copy before, insert new, copy after.
         (wasm/set! dst_kv
           (wasm/+ dst_hashes (wasm/* new_dc (wasm/global-get HASH_SIZE))))
         (wasm/when before_kv_bytes
           (wasm/memory-copy dst_kv src_kv before_kv_bytes :memory data))
         (wasm/set! new_entry_dst (wasm/+ dst_kv before_kv_bytes))
         (wasm/i32-store new_entry_dst key_len :memory data)
         (wasm/memory-copy (wasm/+ new_entry_dst 4) key_off key_len :memory data)
         (wasm/i32-store (wasm/+ new_entry_dst (wasm/+ 4 key_len))
                      val_len :memory data)
         (wasm/memory-copy (wasm/+ new_entry_dst (wasm/+ 8 key_len))
                        val_off val_len :memory data)
         (wasm/when after_kv_bytes
           (wasm/memory-copy (wasm/+ new_entry_dst new_entry_len)
                          kv_split_off after_kv_bytes :memory data))
         (seal_block block (node_payload_size cc new_dc new_kv_total))
         block))

     ;; rebuild_with_replaced_child — swap the ci-th child's ExtCID
     ;; slot for a reference to `new_child`. cc/dc/bitmaps unchanged;
     ;; kv unchanged. Copy old children region, overwrite slot ci,
     ;; then hashes + kv as-is.
     (wasm/defn- rebuild_with_replaced_child
         [node data_bm node_bm cc dc ci new_child]
       (wasm/let [children_bytes :- :i32 (wasm/* cc (wasm/global-get EXTCID_CORE))
               hashes_bytes :- :i32 (wasm/* dc (wasm/global-get HASH_SIZE))
               old_kv_total :- :i32
                 (wasm/shr-u (wasm/i32-load (wasm/+ node (wasm/global-get NODE_FLAGS_OFF))
                                      :memory data) 16)
               src_children :- :i32 (wasm/+ node (wasm/global-get NODE_CHILDREN_OFF))
               src_hashes :- :i32 (wasm/+ (wasm/+ node
                                            (wasm/global-get NODE_CHILDREN_OFF))
                                       (wasm/* cc (wasm/global-get EXTCID_CORE)))
               src_kv :- :i32 0
               total :- :i32 (node_total_size cc dc old_kv_total)
               class :- :i32 0
               block :- :i32 0
               dst_children :- :i32 0
               dst_hashes :- :i32 0
               dst_kv :- :i32 0]
         (wasm/set! src_kv (wasm/+ src_hashes hashes_bytes))
         (wasm/set! class (node_class total))
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_node class total))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_node_header block data_bm node_bm old_kv_total)
         (wasm/set! dst_children (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)))
         (wasm/when children_bytes
           (wasm/memory-copy dst_children src_children
                          children_bytes :memory data))
         ;; Overwrite slot ci with the new child's local ExtCID.
         (write_extcid_local (wasm/+ dst_children (wasm/* ci (wasm/global-get EXTCID_CORE)))
                             new_child)
         (wasm/set! dst_hashes (wasm/+ dst_children children_bytes))
         (wasm/when hashes_bytes
           (wasm/memory-copy dst_hashes src_hashes
                          hashes_bytes :memory data))
         (wasm/set! dst_kv (wasm/+ dst_hashes hashes_bytes))
         (wasm/when old_kv_total
           (wasm/memory-copy dst_kv src_kv old_kv_total :memory data))
         (seal_block block (node_payload_size cc dc old_kv_total))
         block))

     ;; ============================================================
     ;; node_assoc — recursive HAMT assoc dispatcher
     ;;
     ;; On return, `added_flag_off` in $data is set to 1 iff a new
     ;; entry was added (vs updating an existing key). Caller uses
     ;; this to decide whether to bump the root's count.
     ;;
     ;; Returns the new child block_off, or a negative sentinel on
     ;; allocation failure (-1 for a node past 65,535 B, node_class;
     ;; the allocators' negative return code otherwise).
     ;; ============================================================

     (wasm/defn- node_assoc
         [node kh key_off key_len val_off val_len shift added_flag_off]
       (wasm/let [tag :- :i32 (wasm/i32-load8-u (wasm/+ node 256) :memory data)
               data_bm :- :i32 (read_data_bm node)
               node_bm :- :i32 (read_node_bm node)
               bit :- :i32 (bitpos kh shift)
               cc :- :i32 (popcount32 node_bm)
               dc :- :i32 (popcount32 data_bm)
               ci :- :i32 0
               di :- :i32 0
               child_off :- :i32 0
               new_child :- :i32 0
               stored_hash_off :- :i32 0
               kv_base :- :i32 0
               entry :- :i32 0
               stored_key_len :- :i32 0
               stored_key_off :- :i32 0]
         ;; Collision bucket: delegate (a key of another hash splits it,
         ;; collision_split). The bitmap loads above read garbage off a
         ;; collision header — in-bounds and unused once this arm returns.
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
           (wasm/return (collision_assoc node kh key_off key_len val_off
                                      val_len shift added_flag_off)))
         ;; Slot is a child subtree: descend.
         (wasm/when (has_bit node_bm bit)
           (wasm/set! ci (get_index node_bm bit))
           (wasm/set! child_off (read_child_off node ci))
           (wasm/when (wasm/zero? child_off) (wasm/return -1))
           (wasm/set! new_child
             (node_assoc child_off kh key_off key_len val_off val_len
                         (wasm/+ shift (wasm/global-get SHIFT_STEP))
                         added_flag_off))
           (wasm/when (wasm/< new_child 0) (wasm/return new_child))
           (wasm/return (rebuild_with_replaced_child
                       node data_bm node_bm cc dc ci new_child)))

         ;; Slot holds an inline entry: either replace-value or split.
         (wasm/when (has_bit data_bm bit)
           (wasm/set! di (get_index data_bm bit))
           (wasm/set! stored_hash_off (read_key_hash_off node cc di))
           (wasm/set! kv_base (kv_start node cc dc))
           (wasm/set! entry (entry_off kv_base di))
           (wasm/set! stored_key_len (wasm/i32-load entry :memory data))
           (wasm/set! stored_key_off (wasm/+ entry 4))
           (wasm/when (hashes_equal kh stored_hash_off)
             (wasm/when (wasm/= stored_key_len key_len)
               (wasm/when (bytes_equal key_off stored_key_off key_len)
                 ;; Same key — replace value.
                 (wasm/i32-store added_flag_off 0 :memory data)
                 (wasm/return (rebuild_with_replaced_value
                             node cc dc di val_off val_len)))))
           ;; Distinct key collides at this shift: split into child.
           ;; eve bitmapAssoc:702 — a collision BUCKET when the shift
           ;; is exhausted OR the full hashes are equal (was defect
           ;; (c)'s second `(wasm/unreachable)`, and the equal-hash case
           ;; previously recursed make_two_entry_node into its trap);
           ;; a two-entry sub-node otherwise.
           (wasm/when (wasm/bit-or (wasm/>u (wasm/+ shift (wasm/global-get SHIFT_STEP))
                                   (wasm/global-get MAX_SHIFT))
                             (hashes_equal kh stored_hash_off))
             (wasm/let [coll_val_block :- :i32
                       (wasm/+ stored_key_off stored_key_len)
                     coll_node :- :i32 0]
               (wasm/set! coll_node
                 (make_collision_node_kv
                   kh stored_key_off stored_key_len coll_val_block
                   key_off key_len val_off val_len))
               (wasm/when (wasm/< coll_node 0) (wasm/return coll_node))
               (wasm/i32-store added_flag_off 1 :memory data)
               (wasm/return (rebuild_data_to_child
                           node data_bm node_bm cc dc bit di coll_node))))
           (wasm/let [stored_val_block :- :i32
                     (wasm/+ stored_key_off stored_key_len)
                   sub_node :- :i32 0]
             (wasm/set! sub_node
               (make_two_entry_node
                 stored_hash_off stored_key_off stored_key_len
                 stored_val_block
                 kh key_off key_len val_off val_len
                 (wasm/+ shift (wasm/global-get SHIFT_STEP))))
             (wasm/when (wasm/< sub_node 0) (wasm/return sub_node))
             (wasm/i32-store added_flag_off 1 :memory data)
             (wasm/return (rebuild_data_to_child
                         node data_bm node_bm cc dc bit di sub_node))))

         ;; Slot empty at this shift: add inline entry.
         (wasm/i32-store added_flag_off 1 :memory data)
         (rebuild_with_added_entry node data_bm node_bm cc dc bit
                                   kh key_off key_len val_off val_len)))

     ;; ============================================================
     ;; Dissoc-side rebuild helpers
     ;; ============================================================

     ;; rebuild_with_removed_entry — delete the di-th inline entry.
     ;; data_bm loses `bit`; dc -= 1; kv_total shrinks by 8 + klen + vlen.
     (wasm/defn- rebuild_with_removed_entry
         [node data_bm node_bm cc dc bit di]
       (wasm/let [new_data_bm :- :i32 (wasm/bit-and data_bm (wasm/bit-xor bit -1))
               new_dc :- :i32 (wasm/- dc 1)
               children_bytes :- :i32 (wasm/* cc (wasm/global-get EXTCID_CORE))
               old_hashes_bytes :- :i32 (wasm/* dc (wasm/global-get HASH_SIZE))
               old_kv_total :- :i32
                 (wasm/shr-u (wasm/i32-load (wasm/+ node (wasm/global-get NODE_FLAGS_OFF))
                                      :memory data) 16)
               src_children :- :i32 (wasm/+ node (wasm/global-get NODE_CHILDREN_OFF))
               src_hashes :- :i32 0
               src_kv :- :i32 0
               old_entry_off :- :i32 0
               old_klen :- :i32 0
               old_vlen :- :i32 0
               old_entry_len :- :i32 0
               before_kv :- :i32 0
               after_kv :- :i32 0
               new_kv_total :- :i32 0
               before_hash_bytes :- :i32 (wasm/* di (wasm/global-get HASH_SIZE))
               after_hash_bytes :- :i32
                 (wasm/* (wasm/- dc (wasm/+ di 1)) (wasm/global-get HASH_SIZE))
               total :- :i32 0
               class :- :i32 0
               block :- :i32 0
               dst_children :- :i32 0
               dst_hashes :- :i32 0
               dst_kv :- :i32 0]
         (wasm/set! src_hashes (wasm/+ src_children children_bytes))
         (wasm/set! src_kv (wasm/+ src_hashes old_hashes_bytes))
         (wasm/set! old_entry_off (entry_off src_kv di))
         (wasm/set! old_klen (wasm/i32-load old_entry_off :memory data))
         (wasm/set! old_vlen
           (wasm/i32-load (wasm/+ old_entry_off (wasm/+ 4 old_klen)) :memory data))
         (wasm/set! old_entry_len (wasm/+ 8 (wasm/+ old_klen old_vlen)))
         (wasm/set! before_kv (wasm/- old_entry_off src_kv))
         (wasm/set! after_kv (wasm/- old_kv_total (wasm/+ before_kv old_entry_len)))
         (wasm/set! new_kv_total (wasm/- old_kv_total old_entry_len))
         (wasm/set! total (node_total_size cc new_dc new_kv_total))
         (wasm/set! class (node_class total))
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_node class total))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_node_header block new_data_bm node_bm new_kv_total)
         (wasm/set! dst_children (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)))
         (wasm/when children_bytes
           (wasm/memory-copy dst_children src_children
                          children_bytes :memory data))
         (wasm/set! dst_hashes (wasm/+ dst_children children_bytes))
         (wasm/when before_hash_bytes
           (wasm/memory-copy dst_hashes src_hashes
                          before_hash_bytes :memory data))
         (wasm/when after_hash_bytes
           (wasm/memory-copy (wasm/+ dst_hashes before_hash_bytes)
                          (wasm/+ src_hashes
                               (wasm/+ before_hash_bytes
                                    (wasm/global-get HASH_SIZE)))
                          after_hash_bytes :memory data))
         (wasm/set! dst_kv
           (wasm/+ dst_hashes (wasm/* new_dc (wasm/global-get HASH_SIZE))))
         (wasm/when before_kv
           (wasm/memory-copy dst_kv src_kv before_kv :memory data))
         (wasm/when after_kv
           (wasm/memory-copy (wasm/+ dst_kv before_kv)
                          (wasm/+ old_entry_off old_entry_len)
                          after_kv :memory data))
         (seal_block block (node_payload_size cc new_dc new_kv_total))
         block))

     ;; rebuild_with_removed_child — drop the ci-th child slot.
     ;; node_bm loses `bit`; cc -= 1. Hashes + kv unchanged.
     (wasm/defn- rebuild_with_removed_child
         [node data_bm node_bm cc dc bit ci]
       (wasm/let [new_node_bm :- :i32 (wasm/bit-and node_bm (wasm/bit-xor bit -1))
               new_cc :- :i32 (wasm/- cc 1)
               old_children_bytes :- :i32 (wasm/* cc (wasm/global-get EXTCID_CORE))
               hashes_bytes :- :i32 (wasm/* dc (wasm/global-get HASH_SIZE))
               old_kv_total :- :i32
                 (wasm/shr-u (wasm/i32-load (wasm/+ node (wasm/global-get NODE_FLAGS_OFF))
                                      :memory data) 16)
               src_children :- :i32 (wasm/+ node (wasm/global-get NODE_CHILDREN_OFF))
               src_hashes :- :i32 0
               src_kv :- :i32 0
               before_ci_bytes :- :i32 (wasm/* ci (wasm/global-get EXTCID_CORE))
               after_ci_bytes :- :i32
                 (wasm/* (wasm/- cc (wasm/+ ci 1)) (wasm/global-get EXTCID_CORE))
               total :- :i32 0
               class :- :i32 0
               block :- :i32 0
               dst_children :- :i32 0
               dst_hashes :- :i32 0
               dst_kv :- :i32 0]
         (wasm/set! src_hashes (wasm/+ src_children old_children_bytes))
         (wasm/set! src_kv (wasm/+ src_hashes hashes_bytes))
         (wasm/set! total (node_total_size new_cc dc old_kv_total))
         (wasm/set! class (node_class total))
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_node class total))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_node_header block data_bm new_node_bm old_kv_total)
         (wasm/set! dst_children (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)))
         (wasm/when before_ci_bytes
           (wasm/memory-copy dst_children src_children
                          before_ci_bytes :memory data))
         (wasm/when after_ci_bytes
           (wasm/memory-copy (wasm/+ dst_children before_ci_bytes)
                          (wasm/+ src_children
                               (wasm/+ before_ci_bytes
                                    (wasm/global-get EXTCID_CORE)))
                          after_ci_bytes :memory data))
         (wasm/set! dst_hashes
           (wasm/+ dst_children (wasm/* new_cc (wasm/global-get EXTCID_CORE))))
         (wasm/when hashes_bytes
           (wasm/memory-copy dst_hashes src_hashes
                          hashes_bytes :memory data))
         (wasm/set! dst_kv (wasm/+ dst_hashes hashes_bytes))
         (wasm/when old_kv_total
           (wasm/memory-copy dst_kv src_kv old_kv_total :memory data))
         (seal_block block (node_payload_size new_cc dc old_kv_total))
         block))

     ;; rebuild_child_to_data — the inverse of rebuild_data_to_child: the
     ;; ci-th child slot (bit) gives way to an INLINE entry — node_bm loses
     ;; bit, data_bm gains it; the entry's 16-B hash (hash_off) and its
     ;; [klen][kbytes][vlen][vbytes] tuple (entry) are copied in at its data
     ;; index. The canonical removal's pull-up (node_dissoc).
     (wasm/defn- rebuild_child_to_data
         [node data_bm node_bm cc dc bit ci hash_off entry]
       (wasm/let [new_data_bm :- :i32 (wasm/bit-or data_bm bit)
               new_node_bm :- :i32 (wasm/bit-and node_bm (wasm/bit-xor bit -1))
               new_cc :- :i32 (wasm/- cc 1)
               new_dc :- :i32 (wasm/+ dc 1)
               di :- :i32 (get_index new_data_bm bit)
               klen :- :i32 (wasm/i32-load entry :memory data)
               entry_len :- :i32 0
               old_children_bytes :- :i32 (wasm/* cc (wasm/global-get EXTCID_CORE))
               old_hashes_bytes :- :i32 (wasm/* dc (wasm/global-get HASH_SIZE))
               old_kv_total :- :i32
                 (wasm/shr-u (wasm/i32-load (wasm/+ node (wasm/global-get NODE_FLAGS_OFF))
                                      :memory data) 16)
               src_children :- :i32 (wasm/+ node (wasm/global-get NODE_CHILDREN_OFF))
               src_hashes :- :i32 0
               src_kv :- :i32 0
               split :- :i32 0
               before_kv :- :i32 0
               after_kv :- :i32 0
               new_kv_total :- :i32 0
               before_ci_bytes :- :i32 (wasm/* ci (wasm/global-get EXTCID_CORE))
               after_ci_bytes :- :i32
                 (wasm/* (wasm/- cc (wasm/+ ci 1)) (wasm/global-get EXTCID_CORE))
               before_hash_bytes :- :i32 (wasm/* di (wasm/global-get HASH_SIZE))
               after_hash_bytes :- :i32 (wasm/* (wasm/- dc di) (wasm/global-get HASH_SIZE))
               total :- :i32 0
               class :- :i32 0
               block :- :i32 0
               dst_children :- :i32 0
               dst_hashes :- :i32 0
               dst_kv :- :i32 0]
         (wasm/set! entry_len (wasm/+ 8 (wasm/+ klen
                                            (wasm/i32-load (wasm/+ entry (wasm/+ 4 klen))
                                                           :memory data))))
         (wasm/set! src_hashes (wasm/+ src_children old_children_bytes))
         (wasm/set! src_kv (wasm/+ src_hashes old_hashes_bytes))
         (wasm/set! split (skip_to_kv src_kv di))
         (wasm/set! before_kv (wasm/- split src_kv))
         (wasm/set! after_kv (wasm/- old_kv_total before_kv))
         (wasm/set! new_kv_total (wasm/+ old_kv_total entry_len))
         (wasm/set! total (node_total_size new_cc new_dc new_kv_total))
         (wasm/set! class (node_class total))
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! block (alloc_node class total))
         (wasm/when (wasm/< block 0) (wasm/return block))
         (write_node_header block new_data_bm new_node_bm new_kv_total)
         (wasm/set! dst_children (wasm/+ block (wasm/global-get NODE_CHILDREN_OFF)))
         ;; Children region: drop slot ci.
         (wasm/when before_ci_bytes
           (wasm/memory-copy dst_children src_children before_ci_bytes :memory data))
         (wasm/when after_ci_bytes
           (wasm/memory-copy (wasm/+ dst_children before_ci_bytes)
                          (wasm/+ src_children (wasm/+ before_ci_bytes (wasm/global-get EXTCID_CORE)))
                          after_ci_bytes :memory data))
         ;; Hashes region: the entry's hash at di.
         (wasm/set! dst_hashes (wasm/+ dst_children (wasm/* new_cc (wasm/global-get EXTCID_CORE))))
         (wasm/when before_hash_bytes
           (wasm/memory-copy dst_hashes src_hashes before_hash_bytes :memory data))
         (wasm/memory-copy (wasm/+ dst_hashes before_hash_bytes) hash_off
                        (wasm/global-get HASH_SIZE) :memory data)
         (wasm/when after_hash_bytes
           (wasm/memory-copy (wasm/+ dst_hashes (wasm/+ before_hash_bytes (wasm/global-get HASH_SIZE)))
                          (wasm/+ src_hashes before_hash_bytes)
                          after_hash_bytes :memory data))
         ;; Kv region: the entry's tuple at di.
         (wasm/set! dst_kv (wasm/+ dst_hashes (wasm/* new_dc (wasm/global-get HASH_SIZE))))
         (wasm/when before_kv
           (wasm/memory-copy dst_kv src_kv before_kv :memory data))
         (wasm/memory-copy (wasm/+ dst_kv before_kv) entry entry_len :memory data)
         (wasm/when after_kv
           (wasm/memory-copy (wasm/+ dst_kv (wasm/+ before_kv entry_len)) split after_kv
                          :memory data))
         (seal_block block (node_payload_size new_cc new_dc new_kv_total))
         block))

     ;; ============================================================
     ;; node_dissoc — recursive HAMT dissoc dispatcher
     ;;
     ;; Sentinel return codes:
     ;;   -1  : key not found (caller aborts; keep original root)
     ;;   -2  : this node became empty (cc=0 and dc=0 after the edit)
     ;;         → parent should drop the child slot entirely
     ;;   -3  : allocation failure
     ;;   ≥0  : new child block_off
     ;; ============================================================

     ;;
     ;; CANONICAL REMOVAL (unit KR, 2026-10-07). A map is one shape per
     ;; content (the collision section's ONE CONTENT, ONE BUCKET; hm_assoc
     ;; builds it): at each slot the keys whose hashes lead there sit as
     ;; one inline entry, a bucket (one hash), or a child node (two or more
     ;; hashes). A removal must leave that shape, so where a child survives
     ;; a removal holding a LONE survivor it gives it back to this slot:
     ;; a bitmap node of one inline entry and no child, or a bucket of one
     ;; entry (its hash the bucket's), comes back inline
     ;; (rebuild_child_to_data); a node of one child that is a bucket gives
     ;; way to that bucket (rebuild_with_replaced_child). Applied at every
     ;; level as the recursion unwinds, a chain collapses all the way up;
     ;; the root's own node stays (hm_assoc's root node holds whatever the
     ;; map is). MEASURED before (KR's kernel, 173,101 B): a map {a b}
     ;; whose keys share only the first 5-bit slice, dissoc b, sealed
     ;; c5993f81… where {a} sealed 8d38954a…; 16 of the 60 keys of an
     ;; int-keyed map left a shape hm_assoc does not build; and in the
     ;; language a map made by dissoc missed an equal map as a key in 7 of
     ;; 199 pairs, `=` saying they were equal.
     ;; THE DISCARDED CHILD (the aegis integration bake, 2026-10-07): the child
     ;; the recursion returns is a block it has just built — no version holds
     ;; it yet. Where the pull-up takes its one entry inline, or the bucket
     ;; under it moves up in its place, that block is in neither the old
     ;; version nor the new one, so the retire diff (old against new) can
     ;; never release it: it is freed here, once the node that supersedes it
     ;; is built (never published, so no reader can hold it — rule 12).
     ;; MEASURED before (vs/test/vs/retire_oracle_rows_test.vs, the merged
     ;; tree): dissoc-then-assoc of a 300-entry map and disj-then-conj of a
     ;; 300-member set each kept 1,293 576-B node blocks live (class 7).
     (wasm/defn- node_dissoc [node kh key_off key_len shift]
       (wasm/let [tag :- :i32 (wasm/i32-load8-u (wasm/+ node 256) :memory data)
               data_bm :- :i32 (read_data_bm node)
               node_bm :- :i32 (read_node_bm node)
               bit :- :i32 (bitpos kh shift)
               cc :- :i32 (popcount32 node_bm)
               dc :- :i32 (popcount32 data_bm)
               ci :- :i32 0
               di :- :i32 0
               child_off :- :i32 0
               new_child :- :i32 0
               stored_hash_off :- :i32 0
               kv_base :- :i32 0
               entry :- :i32 0
               stored_klen :- :i32 0
               stored_key_off :- :i32 0
               c_tag :- :i32 0
               c_dbm :- :i32 0
               c_nbm :- :i32 0
               c_hash :- :i32 0
               c_entry :- :i32 0
               c_grand :- :i32 0
               mid :- :i32 0
               discard :- :i32 0]
         ;; Collision bucket: collision_dissoc's
         ;; sentinels are exactly this fn's protocol (-1/-2/-3/node).
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
           (wasm/return (collision_dissoc node key_off key_len)))
         ;; Child subtree.
         (wasm/when (has_bit node_bm bit)
           (wasm/set! ci (get_index node_bm bit))
           (wasm/set! child_off (read_child_off node ci))
           (wasm/when (wasm/zero? child_off) (wasm/return -1))
           (wasm/set! new_child
             (node_dissoc child_off kh key_off key_len
                          (wasm/+ shift (wasm/global-get SHIFT_STEP))))
           (wasm/when (wasm/= new_child -1) (wasm/return -1))
           (wasm/when (wasm/= new_child -3) (wasm/return -3))
           (wasm/when (wasm/= new_child -2)
             ;; Child became empty; drop it. If that was our last
             ;; child AND we have no data entries, propagate emptiness.
             (wasm/when (wasm/bit-and (wasm/= cc 1) (wasm/zero? dc))
               (wasm/return -2))
             (wasm/let [nb_rem_child :- :i32
                       (rebuild_with_removed_child
                         node data_bm node_bm cc dc bit ci)]
               (wasm/when (wasm/< nb_rem_child 0) (wasm/return -3))
               (wasm/return nb_rem_child)))
           ;; Child survived with a new root. A lone survivor comes back up
           ;; (CANONICAL REMOVAL, above): its one entry inline at this slot,
           ;; or the one bucket under it in its place.
           (wasm/set! c_tag (wasm/i32-load8-u (wasm/+ new_child 256) :memory data))
           (wasm/when (wasm/= c_tag (wasm/global-get T_HAMT_NODE_COLLISION))
             (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ new_child (wasm/global-get HAMTK_COLL_COUNT_OFF))
                                               :memory data)
                             1)
               (wasm/set! c_hash (wasm/+ new_child (wasm/global-get HAMTK_COLL_HASH_OFF)))
               (wasm/set! c_entry (wasm/+ new_child (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))))
           (wasm/when (wasm/= c_tag (wasm/global-get T_HAMT_NODE_BITMAP))
             (wasm/set! c_dbm (read_data_bm new_child))
             (wasm/set! c_nbm (read_node_bm new_child))
             (wasm/when (wasm/bit-and (wasm/= (popcount32 c_dbm) 1) (wasm/zero? c_nbm))
               (wasm/set! c_hash (read_key_hash_off new_child 0 0))
               (wasm/set! c_entry (kv_start new_child 0 1)))
             (wasm/when (wasm/bit-and (wasm/zero? c_dbm) (wasm/= (popcount32 c_nbm) 1))
               (wasm/set! c_grand (read_child_off new_child 0))
               (wasm/when c_grand
                 (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ c_grand 256) :memory data)
                                 (wasm/global-get T_HAMT_NODE_COLLISION))
                   (wasm/set! mid new_child)
                   (wasm/set! new_child c_grand)))))
           ;; The pulled-up entry replaces a 64-B child slot with its hash and
           ;; tuple, which can GROW this node (a 64-B value reference plus the
           ;; key): where the node that builds would pass the node bound
           ;; (node_class: past 65,535 B there is none), the child stays —
           ;; a removal never fails where it succeeded before (that content has
           ;; no canonical node within the bound: hm_assoc cannot build it).
           (wasm/when c_entry
             (wasm/when (wasm/< (node_class
                                  (node_total_size
                                    (wasm/- cc 1) (wasm/+ dc 1)
                                    (wasm/+ (wasm/shr-u (wasm/i32-load (wasm/+ node (wasm/global-get NODE_FLAGS_OFF))
                                                                       :memory data)
                                                        16)
                                            (wasm/+ 8 (wasm/+ (wasm/i32-load c_entry :memory data)
                                                              (wasm/i32-load (wasm/+ c_entry
                                                                                     (wasm/+ 4 (wasm/i32-load c_entry :memory data)))
                                                                             :memory data))))))
                             0)
               (wasm/set! c_entry 0)))
           (wasm/when c_entry
             (wasm/let [nb_pull :- :i32
                       (rebuild_child_to_data
                         node data_bm node_bm cc dc bit ci c_hash c_entry)]
               (wasm/when (wasm/< nb_pull 0) (wasm/return -3))
               (wasm/set! discard (free_block_off new_child))
               (wasm/return nb_pull)))
           ;; Otherwise swap the slot (to the bucket that moved up, if one did).
           (wasm/let [nb_repl_child :- :i32
                     (rebuild_with_replaced_child
                       node data_bm node_bm cc dc ci new_child)]
             (wasm/when (wasm/< nb_repl_child 0) (wasm/return -3))
             (wasm/when mid (wasm/set! discard (free_block_off mid)))
             (wasm/return nb_repl_child)))
         ;; Inline entry.
         (wasm/when (has_bit data_bm bit)
           (wasm/set! di (get_index data_bm bit))
           (wasm/set! stored_hash_off (read_key_hash_off node cc di))
           (wasm/when (wasm/zero? (hashes_equal kh stored_hash_off))
             (wasm/return -1))
           (wasm/set! kv_base (kv_start node cc dc))
           (wasm/set! entry (entry_off kv_base di))
           (wasm/set! stored_klen (wasm/i32-load entry :memory data))
           (wasm/set! stored_key_off (wasm/+ entry 4))
           (wasm/when (wasm/zero?
                     (wasm/bit-and (wasm/= stored_klen key_len)
                                (bytes_equal key_off stored_key_off key_len)))
             (wasm/return -1))
           ;; Match found. Strip the entry. If that was our sole
           ;; state, propagate emptiness.
           (wasm/when (wasm/bit-and (wasm/= dc 1) (wasm/zero? cc))
             (wasm/return -2))
           (wasm/let [nb_rem_entry :- :i32
                     (rebuild_with_removed_entry
                       node data_bm node_bm cc dc bit di)]
             (wasm/when (wasm/< nb_rem_entry 0) (wasm/return -3))
             (wasm/return nb_rem_entry)))
         -1))

     ;; ============================================================
     ;; hm_dissoc — public dissoc entry
     ;;
     ;; Signature:
     ;;   hm_dissoc(root, kh_off, key_off, key_len, removed_flag_off)
     ;;     → new_root_off
     ;;
     ;; On key-not-found: returns the input root unchanged;
     ;; removed_flag_off set to 0.
     ;; On removal: allocates a new root with count decremented;
     ;; removed_flag_off set to 1.
     ;; On alloc failure: returns a negative sentinel.
     ;; ============================================================

     (wasm/defn hm_dissoc
         [root key_hash_off key_data_off key_data_len removed_flag_off]
       (wasm/let [old_count :- :i32 (hm_count root)
               old_root_child :- :i32 (read_root_child root)
               new_child :- :i32 0
               new_root :- :i32 0]
         (wasm/i32-store removed_flag_off 0 :memory data)
         (wasm/when (wasm/zero? old_root_child) (wasm/return root))
         (wasm/set! new_child
           (node_dissoc old_root_child key_hash_off
                        key_data_off key_data_len 0))
         (wasm/when (wasm/= new_child -1) (wasm/return root))
         (wasm/when (wasm/= new_child -3) (wasm/return -1))
         (wasm/i32-store removed_flag_off 1 :memory data)
         ;; Alloc a fresh root.
         (wasm/set! new_root (alloc_block 7))   ;; class 7 = 576 B (the 325-B sealed root, its flag / edit id / meta, the array-map order)
         (wasm/when (wasm/< new_root 0) (wasm/return new_root))
         (init_map_root_block new_root)
         (wasm/i32-store (wasm/+ new_root (wasm/global-get ROOT_COUNT_OFF))
                      (wasm/- old_count 1) :memory data)
         (wasm/if (wasm/= new_child -2)
           ;; Map became empty — root's child slot is all-zero.
           (zero_region (wasm/+ new_root (wasm/global-get ROOT_CHILD_OFF))
                        (wasm/global-get EXTCID_CORE))
           (write_extcid_local (wasm/+ new_root (wasm/global-get ROOT_CHILD_OFF))
                               new_child))
         (seal_block new_root (wasm/global-get ROOT_PAYLOAD_SIZE))
         new_root))

     ;; ============================================================
     ;; hm_assoc — public assoc entry
     ;;
     ;; Signature:
     ;;   hm_assoc(root, kh_off, key_off, key_len, val_off, val_len,
     ;;            added_flag_off) → new_root_off
     ;;
     ;; added_flag_off: 4 B slab buffer. Set to 1 iff a new entry
     ;; was added (count delta). Caller can ignore if it doesn't
     ;; care about the delta.
     ;;
     ;; Returns the new root block_off or a negative sentinel on
     ;; allocation failure.
     ;; ============================================================

     (wasm/defn hm_assoc
         [root key_hash_off key_data_off key_data_len
          val_data_off val_data_len added_flag_off]
       (wasm/let [old_count :- :i32 (hm_count root)
               old_root_child :- :i32 (read_root_child root)
               new_root_child :- :i32 0
               new_root :- :i32 0
               new_count :- :i32 0]
         ;; Phase-1 initialize added flag to 0 (defensive; node_assoc
         ;; always sets it but the empty-root fast path doesn't call
         ;; node_assoc).
         (wasm/i32-store added_flag_off 0 :memory data)
         (wasm/if (wasm/zero? old_root_child)
           (wasm/do
             (wasm/set! new_root_child
               (make_single_entry_node key_hash_off
                                       key_data_off key_data_len
                                       val_data_off val_data_len 0))
             (wasm/when (wasm/< new_root_child 0) (wasm/return new_root_child))
             (wasm/i32-store added_flag_off 1 :memory data))
           (wasm/do
             (wasm/set! new_root_child
               (node_assoc old_root_child key_hash_off
                           key_data_off key_data_len
                           val_data_off val_data_len 0
                           added_flag_off))
             (wasm/when (wasm/< new_root_child 0) (wasm/return new_root_child))))
         ;; Alloc a fresh root block. count bumps by the added flag.
         (wasm/set! new_count
           (wasm/+ old_count (wasm/i32-load added_flag_off :memory data)))
         (wasm/set! new_root (alloc_block 7))   ;; class 7 = 576 B (the 325-B sealed root, its flag / edit id / meta, the array-map order)
         (wasm/when (wasm/< new_root 0) (wasm/return new_root))
         (init_map_root_block new_root)
         (wasm/i32-store (wasm/+ new_root (wasm/global-get ROOT_COUNT_OFF))
                      new_count :memory data)
         ;; new_root_child was sealed by node_assoc / make_single_entry_node;
         ;; write_extcid_local copies its SHA into the slot.
         (write_extcid_local (wasm/+ new_root (wasm/global-get ROOT_CHILD_OFF))
                             new_root_child)
         (seal_block new_root (wasm/global-get ROOT_PAYLOAD_SIZE))
         new_root))

     ;; ============================================================
     ;; TRANSIENT HAMT — the kernel counterpart of eve's
     ;; hmAssocTransient / hmTryUpdateInPlace / hmGetPath (the
     ;; operations behind transient maps: transientMap / assoc! /
     ;; transient get / persistent!).
     ;;
     ;; OWNERSHIP = THE TRANSIENT OWNER PROTOCOL (tally.vs, Act 5 Phase 1):
     ;; nothing in the node. The transient root and every node its writes
     ;; made carry TRANSIENT in their descriptors; their owner is the thread
     ;; that allocated them (page owner against the allocator id). A bitmap
     ;; node that is TRANSIENT and this thread's is OWNED and mutated in
     ;; place; a node that is not TRANSIENT is copied on write (the
     ;; persistent rebuild helpers) and the COPY is marked; a TRANSIENT node
     ;; of another thread's traps (tally_transient_own). Every mutator runs
     ;; the owner guard on the transient root first (tally_transient_guard).
     ;; The node FLAGS u16 @NODE_FLAGS_OFF (the low half of kv_total's word)
     ;; that once held a 16-bit edit id is 0 on every node.
     ;; Collision buckets carry count@257 and are never marked — they
     ;; always take the persistent rebuild (fresh + sealed), exactly as
     ;; eve's collisionAssocTransient does.
     ;; The ROOT is mutated in place (count + child slot) — eve mutates
     ;; the root header in place too.
     ;; SEALS: a stamped or in-place-mutated node has a STALE SHA (its
     ;; flags/kv bytes moved under the seal) until hm_persistent re-seals
     ;; every owned node bottom-up, refreshes the parent slots' SHA
     ;; copies, clears TRANSIENT and seals the root — the kernel form of
     ;; eve's slab._deferSeal. Invariant: an owned node's ancestors are
     ;; all owned (an owned child only ever lands in a parent that was
     ;; itself rebuilt+stamped or is owned), so the bottom-up walk from
     ;; the root child reaches every stale seal.
     ;; ============================================================

     ;; hm_own_node — a fresh BITMAP node of this thread's becomes the transient's own: TRANSIENT on its descriptor
     ;; (tally.vs tally_transient_mark); nothing is written into the node. A collision bucket is never marked.
     (wasm/defn- hm_own_node {:return :none} [node]
       (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ node 256) :memory data)
                       (wasm/global-get T_HAMT_NODE_BITMAP))
         (wasm/return))
       (wasm/drop (tally_transient_mark node)))

     ;; hm_transient(root) → t | negative — an UNSEALED root copy (count +
     ;; child slot + the root FLAG byte, so a set stays a set) the transient
     ;; mutates in place, TRANSIENT on its descriptor. A TRANSIENT source (a
     ;; live transient) is refused — a transient of it would share its owned
     ;; nodes, and two transients of one thread must never reach each other's.
     (wasm/defn hm_transient [root]
       (wasm/let [t :- :i32 0]
         (wasm/when (tally_transient_p root) (wasm/unreachable))
         (wasm/set! t (alloc_block 7))
         (wasm/when (wasm/< t 0) (wasm/return t))
         (init_map_root_block t)
         (wasm/i32-store (wasm/+ t (wasm/global-get ROOT_COUNT_OFF))
                      (hm_count root) :memory data)
         (wasm/memory-copy (wasm/+ t (wasm/global-get ROOT_CHILD_OFF))
                        (wasm/+ root (wasm/global-get ROOT_CHILD_OFF))
                        (wasm/global-get EXTCID_CORE) :memory data)
         (wasm/i32-store8 (wasm/+ t (wasm/global-get ROOT_FLAGS_OFF))
                       (wasm/i32-load8-u (wasm/+ root (wasm/global-get ROOT_FLAGS_OFF)) :memory data)
                       :memory data)
         ;; the metadata slot (ROOT_META_OFF): a sorted map's comparator box, a record's type box, etc.
         ;; rides the transient — otherwise (transient (sorted-map-by cmp)) loses its comparator.
         (wasm/i32-store (wasm/+ t (wasm/global-get ROOT_META_OFF))
                      (wasm/i32-load (wasm/+ root (wasm/global-get ROOT_META_OFF)) :memory data)
                      :memory data)
         (wasm/drop (tally_transient_mark t))   ;; THE TRANSIENT OWNER PROTOCOL: this thread's transient root
         t))

     ;; node_assoc_mut — node_assoc with the transient discipline. Returns
     ;; the node offset that now holds the entry: the SAME node when it
     ;; was owned and mutated in place, a fresh stamped node otherwise;
     ;; negative on allocation failure. added_flag_off as in node_assoc.
     ;; L24: the block a kv value of len bytes at v references — 0 when it is content, not a slot (the tally walker's own
     ;; test, tally.vs tl_kv_edges: a value is an edge only when it is EXTCID_CORE bytes and IS a local reference)
     (wasm/defn- hm_val_ref [v len]
       (wasm/when (wasm/not= len (wasm/global-get EXTCID_CORE)) (wasm/return 0))
       (wasm/when (wasm/zero? (_ser_is_ref v)) (wasm/return 0))
       (rt_slot_off v))

     ;; THE SUPERSEDED OWNED NODE IS RELEASED EXACTLY ONCE, BY ITS PARENT (2026-10-25, the transient-build remainder of
     ;; ExtCID v3 Phase C, C1's R-C1.1: a 100k-key transient build left 153,966,464 B of dead nodes beside the map's
     ;; 30,713,536 B, one old node per rebuild; D55, re-derived 2026-11-10 — the round-1 text at landing/kunit was not
     ;; located, see vs/bench/runs-2026-11-10/kunit-recovery/). Four arms rebuild an OWNED node into a fresh stamped one
     ;; (a value of another length, the two splits, an added entry): the old node is this transient's own, thread-confined
     ;; and unpublished — it is TRANSIENT and this thread's, and an owned node's ancestors are all owned, so after the
     ;; parent's slot write nothing names it. CLAUDE.md rule 12: the writer reclaims what it superseded AT THE WRITE; no
     ;; reader can be pinned on an unpublished node, so no epoch queue — the lost-CAS arm, not the committed-write arm.
     ;; THE RELEASE (D55): the rebuild arms below do NOT free the old node. Its parent releases it, once: the parent's
     ;; tally_store drops it when the parent is counted (tally_store's counted arm, which answers 1); when tally_store
     ;; answers 0 the parent is uncounted and no drop happened, so the parent frees the old node directly — with
     ;; owned-ness captured BEFORE the descent (after a rebuild the old node's descriptor no longer answers for it).
     ;; Before D55 the arms freed it at the write AND a counted parent's tally_store dropped it again: the double
     ;; release of MASTER-PLAN D55 (STATUS entry 28(a): the transient growth path drops a node, counted unheld).
     ;; A node that was NOT owned (copied on write) belongs to the persistent value and is never freed here; its
     ;; reclamation is the retire walk's when the atom's root moves.
     ;; OWNED ONCE (2026-12-18): `owned` is the caller's answer for this node — tally_transient_own(node), which every
     ;; caller already takes BEFORE the descent for D55's release (hm_assoc_mut's old_owned, the child arm's child_owned).
     ;; Before, this function asked again on entry: the same question of the same block, nothing between the two asks (the
     ;; caller's ask, then this call), so the same answer and the same trap. A collision bucket never reads it, as before.
     ;; MEASURED before (pair 84d843e7bb4b9a9b, callgrind of the scoreboard's map-assoc, 400,000 assocs): 6.31
     ;; tally_transient_own an assoc!, 1,946 of its 9,756 instructions; 2.65 of the 6.31 were this second ask
     (wasm/defn- node_assoc_mut
         [node kh key_off key_len val_off val_len shift added_flag_off owned]
       (wasm/let [tag :- :i32 (wasm/i32-load8-u (wasm/+ node 256) :memory data)
               data_bm :- :i32 (read_data_bm node)
               node_bm :- :i32 (read_node_bm node)
               bit :- :i32 (bitpos kh shift)
               cc :- :i32 (popcount32 node_bm)
               dc :- :i32 (popcount32 data_bm)
               ci :- :i32 0
               di :- :i32 0
               child_off :- :i32 0
               child_owned :- :i32 0
               new_child :- :i32 0
               stored_hash_off :- :i32 0
               kv_base :- :i32 0
               entry :- :i32 0
               stored_key_len :- :i32 0
               stored_key_off :- :i32 0
               stored_vlen_off :- :i32 0
               nb :- :i32 0]
         ;; Collision bucket: persistent rebuild (never stamped) — or, for
         ;; a key of another hash, the split's fresh sealed nodes (unowned,
         ;; as make_two_entry_node's chain below them; a later write
         ;; copies them on write).
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
           (wasm/return (collision_assoc node kh key_off key_len val_off
                                      val_len shift added_flag_off)))
         ;; owned: 1 owned · 0 persistent (copy) — the caller's tally_transient_own(node) (another thread's TRANSIENT trapped there)
         ;; Child subtree: descend; an in-place child needs no parent
         ;; write (its slot's SHA copy is refreshed by hm_persistent).
         (wasm/when (has_bit node_bm bit)
           (wasm/set! ci (get_index node_bm bit))
           (wasm/set! child_off (read_child_off node ci))
           (wasm/when (wasm/zero? child_off) (wasm/return -1))
           (wasm/set! child_owned (tally_transient_own child_off))   ;; D55: BEFORE the descent (see the note above)
           (wasm/set! new_child
             (node_assoc_mut child_off kh key_off key_len val_off val_len
                             (wasm/+ shift (wasm/global-get SHIFT_STEP))
                             added_flag_off child_owned))
           (wasm/when (wasm/< new_child 0) (wasm/return new_child))
           (wasm/when (wasm/= new_child child_off) (wasm/return node))
           (wasm/when owned
             ;; L24: the store rule (tally.vs tally_store, K6) — the owned node holds the new child and lets the old go;
             ;; a raw write left a child the step's scope had logged to be freed under the transient (q12)
             (wasm/when (wasm/zero? (tally_store node child_off new_child))
              ;; D55: answer 0 = uncounted parent, no drop of the old child happened — free the superseded
              ;; OWNED child here, exactly once (a not-owned child is the persistent value's, never freed)
              (wasm/when child_owned (wasm/drop (free_block_off child_off))))
             (write_extcid_local
               (wasm/+ node (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
                              (wasm/* ci (wasm/global-get EXTCID_CORE))))
               new_child)
             (wasm/return node))
           (wasm/set! nb (rebuild_with_replaced_child
                        node data_bm node_bm cc dc ci new_child))
           (wasm/when (wasm/< nb 0) (wasm/return nb))
           (hm_own_node nb)
           (wasm/return nb))
         ;; Inline entry: same key → replace (in place when owned and the
         ;; value length is unchanged — eve hmTryUpdateInPlace's test);
         ;; distinct key → split, exactly node_assoc's arms, then stamp.
         (wasm/when (has_bit data_bm bit)
           (wasm/set! di (get_index data_bm bit))
           (wasm/set! stored_hash_off (read_key_hash_off node cc di))
           (wasm/set! kv_base (kv_start node cc dc))
           (wasm/set! entry (entry_off kv_base di))
           (wasm/set! stored_key_len (wasm/i32-load entry :memory data))
           (wasm/set! stored_key_off (wasm/+ entry 4))
           (wasm/when (hashes_equal kh stored_hash_off)
             (wasm/when (wasm/= stored_key_len key_len)
               (wasm/when (bytes_equal key_off stored_key_off key_len)
                 (wasm/i32-store added_flag_off 0 :memory data)
                 (wasm/set! stored_vlen_off (wasm/+ stored_key_off stored_key_len))
                 (wasm/when (wasm/bit-and owned
                                    (wasm/= (wasm/i32-load stored_vlen_off :memory data)
                                         val_len))
                   ;; L24: the store rule (tally.vs tally_store) — the owned node holds the value it now references and
                   ;; lets the one it replaced go. MEASURED before (KS8): the transient's own hold of every value in
                   ;; tr_assoc, beside the published node's, left each value one count over at the transient's free
                   (wasm/drop (tally_store node (hm_val_ref (wasm/+ stored_vlen_off 4) val_len) (hm_val_ref val_off val_len)))
                   (wasm/memory-copy (wasm/+ stored_vlen_off 4) val_off val_len
                                  :memory data)
                   (wasm/return node))
                 (wasm/set! nb (rebuild_with_replaced_value
                              node cc dc di val_off val_len))
                 (wasm/when (wasm/< nb 0) (wasm/return nb))
                 (hm_own_node nb)
                 ;; D55: NOT freed here — the parent releases the superseded owned node exactly once (see the note above node_assoc_mut)
                 (wasm/return nb))))
           (wasm/when (wasm/bit-or (wasm/>u (wasm/+ shift (wasm/global-get SHIFT_STEP))
                                   (wasm/global-get MAX_SHIFT))
                             (hashes_equal kh stored_hash_off))
             (wasm/let [coll_val_block :- :i32
                       (wasm/+ stored_key_off stored_key_len)
                     coll_node :- :i32 0]
               (wasm/set! coll_node
                 (make_collision_node_kv
                   kh stored_key_off stored_key_len coll_val_block
                   key_off key_len val_off val_len))
               (wasm/when (wasm/< coll_node 0) (wasm/return coll_node))
               (wasm/i32-store added_flag_off 1 :memory data)
               (wasm/set! nb (rebuild_data_to_child
                            node data_bm node_bm cc dc bit di coll_node))
               (wasm/when (wasm/< nb 0) (wasm/return nb))
               (hm_own_node nb)
               ;; D55: NOT freed here — the parent releases the superseded owned node exactly once (see the note above node_assoc_mut)
               (wasm/return nb)))
           (wasm/let [stored_val_block :- :i32
                     (wasm/+ stored_key_off stored_key_len)
                   sub_node :- :i32 0]
             (wasm/set! sub_node
               (make_two_entry_node
                 stored_hash_off stored_key_off stored_key_len
                 stored_val_block
                 kh key_off key_len val_off val_len
                 (wasm/+ shift (wasm/global-get SHIFT_STEP))))
             (wasm/when (wasm/< sub_node 0) (wasm/return sub_node))
             (hm_own_node sub_node)
             (wasm/i32-store added_flag_off 1 :memory data)
             (wasm/set! nb (rebuild_data_to_child
                          node data_bm node_bm cc dc bit di sub_node))
             (wasm/when (wasm/< nb 0) (wasm/return nb))
             (hm_own_node nb)
             ;; D55: NOT freed here — the parent releases the superseded owned node exactly once (see the note above node_assoc_mut)
             (wasm/return nb)))
         ;; Slot empty at this shift: add inline entry (size changes, so
         ;; the node is rebuilt even when owned — eve does the same).
         (wasm/i32-store added_flag_off 1 :memory data)
         (wasm/set! nb (rebuild_with_added_entry node data_bm node_bm cc dc bit
                                              kh key_off key_len val_off val_len))
         (wasm/when (wasm/< nb 0) (wasm/return nb))
         (hm_own_node nb)
         ;; D55: NOT freed here — the parent releases the superseded owned node exactly once (see the note above node_assoc_mut)
         nb))

     ;; hm_assoc_mut(t, kh_off, key_off, key_len, val_off, val_len,
     ;;              added_flag_off) → t | negative — the owner guard first
     ;; eve hmAssocTransient: the transient root t (from hm_transient) is
     ;; mutated in place — count bumped by the added flag, child slot
     ;; rewritten only when the child moved. Returns the SAME t.
     (wasm/defn hm_assoc_mut
         [root key_hash_off key_data_off key_data_len
          val_data_off val_data_len added_flag_off]
       (wasm/let [old_child :- :i32 0
               old_owned :- :i32 0
               store_ans :- :i32 0
               new_child :- :i32 0]
         (wasm/drop (tally_transient_guard root))   ;; THE OWNER GUARD: root is this thread's live transient, else trap
         (wasm/set! old_child (read_root_child root))
         (wasm/when old_child (wasm/set! old_owned (tally_transient_own old_child)))   ;; D55: BEFORE the descent
         (wasm/i32-store added_flag_off 0 :memory data)
         (wasm/if (wasm/zero? old_child)
           (wasm/do
             (wasm/set! new_child
               (make_single_entry_node key_hash_off
                                       key_data_off key_data_len
                                       val_data_off val_data_len 0))
             (wasm/when (wasm/< new_child 0) (wasm/return new_child))
             (hm_own_node new_child)
             (wasm/i32-store added_flag_off 1 :memory data))
           (wasm/do
             (wasm/set! new_child
               (node_assoc_mut old_child key_hash_off
                               key_data_off key_data_len
                               val_data_off val_data_len 0
                               added_flag_off old_owned))
             (wasm/when (wasm/< new_child 0) (wasm/return new_child))))
         (wasm/i32-store (wasm/+ root (wasm/global-get ROOT_COUNT_OFF))
                      (wasm/+ (hm_count root)
                           (wasm/i32-load added_flag_off :memory data))
                      :memory data)
         (wasm/when (wasm/not= new_child old_child)
           (wasm/set! store_ans (tally_store root old_child new_child))   ;; L24: the store rule, as node_assoc_mut's owned arm
          ;; D55: answer 0 = uncounted root, no drop happened — free the superseded OWNED child here, once
          (wasm/when (wasm/zero? store_ans)
            (wasm/when old_owned (wasm/drop (free_block_off old_child))))
           (write_extcid_local (wasm/+ root (wasm/global-get ROOT_CHILD_OFF))
                               new_child))
         root))

     ;; hm_assoc_mut_off(t, key_off, val_off) → t | negative — the
     ;; value-block assoc (hm_assoc_off's ABI) into the transient root t:
     ;; the key's canonical span hashed by xxh3_128 and the value as a 64-B
     ;; local reference (a slot), exactly as hm_assoc_off writes them, then
     ;; hm_assoc_mut. The staging is the thread's scratch (the note in the body).
     (wasm/defn hm_assoc_mut_off [t key_off val_off]
       (wasm/let [span       :- :i64 (key_canonical_span key_off)
               key_data   :- :i32 (wasm/i32-wrap-i64 (wasm/shr-u span 32))
               key_len    :- :i32 (wasm/i32-wrap-i64 span)
               val_extcid :- :i32 0
               hash_off   :- :i32 0
               added_flag :- :i32 0]
         ;; F12: as hm_assoc_off — a negative transient root (a
         ;; failed hm_transient handed on) is refused with the
         ;; sentinel, never descended into. The guard runs before
         ;; the first allocation: a refused call allocates nothing.
         (wasm/when (wasm/< t 0) (wasm/return t))
         ;; THE ASSOC STAGING IS THE THREAD'S here too (2026-12-18; hm_assoc_off's wave-8 P1 note above is the rule and
         ;; its four clauses, read against this call): the value slot @0 (EXTCID_CORE B), the key hash @EXTCID_CORE (16 B)
         ;; and the added flag @EXTCID_CORE+16 (4 B) are the same three spans of thread_word.vs thw_hma_scratch. (a) its
         ;; one name is ThreadUnsafe_THW_HMA_SCRATCH; (b) it holds no value — hm_assoc_mut copies the slot IMAGE into the
         ;; node it writes (the in-place memory-copy, or a rebuild's copy) and tally_store counts the block the image
         ;; names, never the scratch; (c) every byte read is written first in this call: write_extcid_local the whole
         ;; slot, xxh3_128 the 16 hash bytes, hm_assoc_mut the flag (its `i32-store added_flag_off 0` before the descent);
         ;; (d) kept for the instance's life. No call under hm_assoc_mut runs another *_off assoc on this thread (the
         ;; descent is node code only: no key is compared by a program's function, bytes_equal and the hash are the
         ;; kernel's), and hm_assoc_off's use ends before it returns, so the two never hold the scratch at once.
         ;; Before (perf-1brc 2026-10-25 had already made the three blocks one): a block claimed and freed an assoc!, and
         ;; inside a scope noted by its log and forgotten at the free. MEASURED (pair 84d843e7bb4b9a9b, callgrind of the
         ;; scoreboard's map-assoc, 400,000 assocs): alloc_block 625 and free_block_off 897 instructions a call, this
         ;; block's pair about 1,500 of an assoc!'s 9,756
         (wasm/set! val_extcid (thw_hma_scratch))
         (wasm/when (wasm/< val_extcid 0) (wasm/return val_extcid))
         (wasm/set! hash_off (wasm/+ val_extcid (wasm/global-get EXTCID_CORE)))
         (wasm/set! added_flag (wasm/+ hash_off 16))
         (write_extcid_local val_extcid val_off)
         (xxh3_128 key_data key_len hash_off)
         (wasm/return (hm_assoc_mut t hash_off key_data key_len
                                    val_extcid (wasm/global-get EXTCID_CORE) added_flag))
         (wasm/unreachable)))

     ;; hm_get_path(root, kh_off, key_off, key_len, out_off) → found
     ;; eve hmGetPath: the lookup that also reports WHERE the value lives
     ;; so assoc! can overwrite it in place. On a hit writes at out_off:
     ;;   +0 leaf node · +4 vlen_off (the [vlen:i32] field's offset; the
     ;;   value bytes follow at +4) · +8 vlen · +12 in_place (1 = bitmap
     ;;   leaf, 0 = collision bucket — eve's `inPlace`).
     (wasm/defn hm_get_path [root key_hash_off key_data_off key_data_len out_off]
       (wasm/let [node :- :i32 (read_root_child root)
               shift :- :i32 0
               tag :- :i32 0
               data_bm :- :i32 0
               node_bm :- :i32 0
               bit :- :i32 0
               cc :- :i32 0
               dc :- :i32 0
               ci :- :i32 0
               di :- :i32 0
               kv_off :- :i32 0
               stored_key_len :- :i32 0
               stored_key_off :- :i32 0
               stored_vlen_off :- :i32 0
               cnt :- :i32 0
               i :- :i32 0]
         (wasm/when (wasm/zero? node) (wasm/return 0))
         (wasm/block done
           (wasm/loop step
             (wasm/set! tag (wasm/i32-load8-u (wasm/+ node 256) :memory data))
             (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
               (wasm/set! cnt (wasm/i32-load8-u
                             (wasm/+ node (wasm/global-get HAMTK_COLL_COUNT_OFF))
                             :memory data))
               (wasm/set! kv_off (wasm/+ node (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))
               (wasm/set! i 0)
               (wasm/block cd
                 (wasm/loop cs
                   (wasm/br-if cd (wasm/>=u i cnt))
                   (wasm/set! stored_key_len (wasm/i32-load kv_off :memory data))
                   (wasm/set! stored_key_off (wasm/+ kv_off 4))
                   (wasm/set! stored_vlen_off (wasm/+ stored_key_off stored_key_len))
                   (wasm/when (wasm/= stored_key_len key_data_len)
                     (wasm/when (bytes_equal key_data_off stored_key_off key_data_len)
                       (wasm/i32-store out_off node :memory data)
                       (wasm/i32-store (wasm/+ out_off 4) stored_vlen_off :memory data)
                       (wasm/i32-store (wasm/+ out_off 8)
                                    (wasm/i32-load stored_vlen_off :memory data)
                                    :memory data)
                       (wasm/i32-store (wasm/+ out_off 12) 0 :memory data)
                       (wasm/return 1)))
                   (wasm/set! kv_off (wasm/+ stored_vlen_off
                                       (wasm/+ 4 (wasm/i32-load stored_vlen_off
                                                          :memory data))))
                   (wasm/set! i (wasm/+ i 1))
                   (wasm/br cs)))
               (wasm/return 0))
             (wasm/set! data_bm (read_data_bm node))
             (wasm/set! node_bm (read_node_bm node))
             (wasm/set! bit (bitpos key_hash_off shift))
             (wasm/set! cc (popcount32 node_bm))
             (wasm/set! dc (popcount32 data_bm))
             (wasm/when (has_bit node_bm bit)
               (wasm/set! ci (get_index node_bm bit))
               (wasm/set! node (read_child_off node ci))
               (wasm/when (wasm/zero? node) (wasm/return 0))
               (wasm/set! shift (wasm/+ shift (wasm/global-get SHIFT_STEP)))
               (wasm/br step))
             (wasm/when (has_bit data_bm bit)
               (wasm/set! di (get_index data_bm bit))
               (wasm/when (wasm/zero? (hashes_equal key_hash_off
                                              (read_key_hash_off node cc di)))
                 (wasm/return 0))
               (wasm/set! kv_off (skip_to_kv (kv_start node cc dc) di))
               (wasm/set! stored_key_len (wasm/i32-load kv_off :memory data))
               (wasm/set! stored_key_off (wasm/+ kv_off 4))
               (wasm/when (wasm/= stored_key_len key_data_len)
                 (wasm/when (bytes_equal key_data_off stored_key_off key_data_len)
                   (wasm/set! stored_vlen_off (wasm/+ stored_key_off stored_key_len))
                   (wasm/i32-store out_off node :memory data)
                   (wasm/i32-store (wasm/+ out_off 4) stored_vlen_off :memory data)
                   (wasm/i32-store (wasm/+ out_off 8)
                                (wasm/i32-load stored_vlen_off :memory data)
                                :memory data)
                   (wasm/i32-store (wasm/+ out_off 12) 1 :memory data)
                   (wasm/return 1)))
               (wasm/return 0))
             (wasm/return 0)))
         0))

     ;; hm_try_update_in_place(leaf, vlen_off, old_vlen, val_off, val_len,
     ;;                        ) → 1 | 0
     ;; eve hmTryUpdateInPlace: the leaf must be a bitmap node OWNED by this
     ;; thread's transient (TRANSIENT and this thread's — another thread's
     ;; traps) and the value length unchanged; then overwrite in place.
     (wasm/defn hm_try_update_in_place
         [leaf vlen_off old_vlen val_off val_len]
       (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ leaf 256) :memory data)
                       (wasm/global-get T_HAMT_NODE_BITMAP))
         (wasm/return 0))
       (wasm/when (wasm/zero? (tally_transient_own leaf)) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i32-load vlen_off :memory data) old_vlen) (wasm/return 0))
       (wasm/when (wasm/not= val_len old_vlen) (wasm/return 0))
       (wasm/memory-copy (wasm/+ vlen_off 4) val_off val_len :memory data)
       1)

     ;; seal_owned — bottom-up: re-seal every node this transient owns,
     ;; refresh the parent slots' SHA copies, clear TRANSIENT. The descent
     ;; stops at the first node that is not TRANSIENT (a persistent subtree
     ;; the transient shares): it visits the owned nodes and reads one
     ;; descriptor per child of each.
     (wasm/defn- seal_owned {:return :none} [node]
       (wasm/let [data_bm :- :i32 0
               node_bm :- :i32 0
               cc :- :i32 0
               dc :- :i32 0
               kv_total :- :i32 0
               i :- :i32 0
               slot :- :i32 0
               child :- :i32 0]
         (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ node 256) :memory data)
                         (wasm/global-get T_HAMT_NODE_BITMAP))
           (wasm/return))
         (wasm/when (wasm/zero? (tally_transient_own node)) (wasm/return))
         (wasm/set! data_bm (read_data_bm node))
         (wasm/set! node_bm (read_node_bm node))
         (wasm/set! cc (popcount32 node_bm))
         (wasm/set! dc (popcount32 data_bm))
         (wasm/set! kv_total
           (wasm/shr-u (wasm/i32-load (wasm/+ node (wasm/global-get NODE_FLAGS_OFF))
                                :memory data) 16))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i cc))
             (wasm/set! slot (wasm/+ node (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
                                         (wasm/* i (wasm/global-get EXTCID_CORE)))))
             (wasm/set! child (eve_slot_child slot))   ;; L14 C6: a shared child may lie in an adopted page
             (wasm/when child
               (seal_owned child)
               (slot_store slot child))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (wasm/drop (tally_transient_clear node))
         (seal_block node (node_payload_size cc dc kv_total))))

     ;; hm_persistent(t, done) → t — eve persistentMap + the deferred
     ;; seals, under the owner guard: owned nodes re-sealed bottom-up,
     ;; TRANSIENT cleared on each, root sealed. done 1 (persistent!) also
     ;; clears the root's TRANSIENT: after it the root is an ordinary
     ;; persistent map (hm_get/hm_assoc) and every publishing store takes
     ;; it. done 0 (dissoc! / disj!, program_runtime.vs tr_dissoc) keeps
     ;; the root a live transient whose nodes are all persistent again.
     (wasm/defn hm_persistent [root done]
       (wasm/let [child :- :i32 0]
         (wasm/drop (tally_transient_guard root))
         (wasm/set! child (read_root_child root))
         (wasm/when child
           (seal_owned child)
           (slot_store (wasm/+ root (wasm/global-get ROOT_CHILD_OFF))
                       child))
         (seal_block root (wasm/global-get ROOT_PAYLOAD_SIZE))
         (wasm/when done (wasm/drop (tally_transient_clear root)))
         root))

     ;; ============================================================
     ;; Exports
     ;; ============================================================

     ;; ============================================================
     ;; hm_dump_kv — iteration
     ;;
     ;; Flattens every (key, val) entry in the map into a caller-
     ;; provided output buffer at `out_off` in $data. Format per
     ;; entry: [klen:i32][key_bytes][vlen:i32][val_bytes]. Returns
     ;; total bytes written.
     ;;
     ;; Order: undefined (depth-first by bitmap slot,
     ;; as everywhere in this file). Callers that want sorted entries sort post-hoc.
     ;; ============================================================

     ;; node_dump_kv — walk a single node's kv region (dc entries)
     ;; then recurse into each child. Returns the updated out cursor.
     (wasm/defn- node_dump_kv [node out]
       (wasm/let [tag :- :i32 (wasm/i32-load8-u (wasm/+ node 256) :memory data)
               data_bm :- :i32 (read_data_bm node)
               node_bm :- :i32 (read_node_bm node)
               cc :- :i32 (popcount32 node_bm)
               dc :- :i32 (popcount32 data_bm)
               kv_total :- :i32
                 (wasm/shr-u (wasm/i32-load (wasm/+ node (wasm/global-get NODE_FLAGS_OFF))
                                      :memory data) 16)
               kv_base :- :i32 (kv_start node cc dc)]
         ;; Collision bucket: its entries are the
         ;; same [klen][kbytes][vlen][vbytes] tuples as the output
         ;; format — copy verbatim, no children to recurse.
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION))
           (wasm/let [coll_cnt :- :i32
                     (wasm/i32-load8-u
                       (wasm/+ node (wasm/global-get HAMTK_COLL_COUNT_OFF))
                       :memory data)
                   coll_entries :- :i32
                     (wasm/+ node (wasm/global-get HAMTK_COLL_ENTRIES_OFF))
                   coll_total :- :i32
                     (wasm/- (skip_to_kv coll_entries coll_cnt)
                          coll_entries)]
             (wasm/when coll_total
               (wasm/memory-copy out coll_entries coll_total :memory data))
             (wasm/return (wasm/+ out coll_total))))
         ;; Copy the full kv region verbatim — the layout already
         ;; matches the output format byte-for-byte.
         (wasm/when kv_total
           (wasm/memory-copy out kv_base kv_total :memory data)
           (wasm/set! out (wasm/+ out kv_total)))
         ;; Recurse into each child.
         (wasm/let [ci :- :i32 0
                 child_off :- :i32 0]
           (wasm/block d
             (wasm/loop step
               (wasm/br-if d (wasm/>=u ci cc))
               (wasm/set! child_off (read_child_off node ci))
               (wasm/when child_off
                 (wasm/set! out (node_dump_kv child_off out)))
               (wasm/set! ci (wasm/+ ci 1))
               (wasm/br step))))
         out))

     (wasm/defn hm_dump_kv [root out_off]
       (wasm/let [root_child :- :i32 (read_root_child root)
               final :- :i32 out_off]
         (wasm/when (wasm/zero? root_child) (wasm/return 0))
         (wasm/set! final (node_dump_kv root_child out_off))
         (wasm/- final out_off)))

     ;; ============================================================
     ;; hm_keys / hm_vals — sequence ops over a map
     ;;
     ;; Walk the HAMT (same depth-first node→children recursion as
     ;; node_dump_kv) and collect each entry's KEY (resp. VALUE) block
     ;; offset into a fresh vector built with vec_create + vec_conj_lin. The linear
     ;; (in-place) conj avoids the O(n^2) intermediate-node garbage a functional
     ;; conj would leave (the vec is freshly built and dropped by callers).
     ;; Returns the vec root offset.
     ;;
     ;; Order is undefined (depth-first by bitmap slot), exactly like
     ;; hm_dump_kv — callers compare as a set, not a sequence.
     ;;
     ;; ── Per-entry resolution (the keys-vs-vals asymmetry) ─────────
     ;; Each inline kv entry is [klen:i32][kbytes][vlen:i32][vbytes]
     ;; (skip_to_kv steps these). The two halves are stored DIFFERENTLY
     ;; (per hm_assoc_off):
     ;;   - VALUE bytes written by hm_assoc_off ARE a 64-B slot
     ;;     (vlen = EXTCID_CORE); the value BLOCK offset is the slot's
     ;;     INNER_OFFSET — the same resolve hm_get_off /
     ;;     read_child_off use, no copy. Other value bytes (raw hm_assoc
     ;;     traffic) are minted as a STRING_LEAF image instead.
     ;;   - KEY bytes are the key's CANONICAL span, NOT an ExtCID.
     ;;     There is no stored back-pointer to the original
     ;;     key block, so `keys` MINTS a fresh STRING_LEAF holding the
     ;;     canonical key bytes (string_create) — a type-reconstructable
     ;;     key image the knc layer decodes on readback.
     ;;
     ;; mint_int32_key (below) builds an INT32 block from 4 key bytes,
     ;; mirroring runtime_count's INT32 result-block construction.
     ;;
     ;; ============================================================

     ;; mint_int32_key — build a fresh INT32 value block from the `klen`
     ;; key bytes at `kbytes_off`. For INT32 keys klen=4; the 4 raw
     ;; payload bytes are copied to off+16 of a freshly-stamped INT32
     ;; block. Returns the block offset (negative on alloc failure).
     (wasm/defn- mint_int32_key [kbytes_off klen]
       (wasm/let [blk :- :i32 (alloc_block 3)]   ;; class 3 = 32 B
         (wasm/when (wasm/< blk 0) (wasm/return blk))
         (eve_int32_cid blk)
         (wasm/memory-copy (wasm/+ blk 16) kbytes_off klen :memory data)
         (seal_block blk (wasm/+ 16 klen))
         (wasm/return blk)
         (wasm/unreachable)))

     ;; node_collect — append every entry's key (select=0) or value
     ;; (select=1) block offset from `node` and its children into the
     ;; vector `vec_root`. Returns the updated vec_root (vec_conj_lin mutates
     ;; in place). Depth-first, matching node_dump_kv.
     (wasm/defn- node_collect [node vec_root select]
       (wasm/let [data_bm :- :i32 (read_data_bm node)
               node_bm :- :i32 (read_node_bm node)
               cc :- :i32 (popcount32 node_bm)
               dc :- :i32 (popcount32 data_bm)
               kv_base :- :i32 (kv_start node cc dc)
               di :- :i32 0
               kv_off :- :i32 0
               klen :- :i32 0
               kbytes :- :i32 0
               vbytes :- :i32 0
               vlen :- :i32 0
               elt :- :i32 0
               ci :- :i32 0
               child_off :- :i32 0]
         ;; Inline kv entries: di in [0, dc).
         (wasm/block dd
           (wasm/loop estep
             (wasm/br-if dd (wasm/>=u di dc))
             (wasm/set! kv_off (skip_to_kv kv_base di))
             (wasm/set! klen (wasm/i32-load kv_off :memory data))
             (wasm/set! kbytes (wasm/+ kv_off 4))
             (wasm/if (wasm/zero? select)
               ;; keys: mint a STRING_LEAF holding the canonical key bytes.
               ;; The canonical span is the key's hash/compare image (int =
               ;; 4 payload bytes; string/keyword = the name bytes), so a
               ;; STRING_LEAF of those bytes is a type-reconstructable key
               ;; image — the knc layer encodes a type prefix into the key
               ;; bytes and decodes it on readback. (mint_int32_key would
               ;; drop non-int key types.)
               (wasm/set! elt (string_create kbytes klen))
               ;; vals: the entry stores [vlen:i32][vbytes]. vbytes is not
               ;; always a slot, so the i32 at +16 cannot be taken as a
               ;; block offset unconditionally. It is one for `hm_assoc_off`
               ;; traffic, which always writes a 64-B slot, but
               ;; RAW `hm_assoc` stores the caller's value bytes VERBATIM at
               ;; any length — and +16 of THOSE is a plausible
               ;; garbage integer that would be returned SILENTLY (it never
               ;; traps).
               ;;
               ;; Discriminate on the slot's own shape: length == EXTCID_CORE
               ;; AND eve.vs _ser_is_ref (the seal's own test: VERSION 3,
               ;; the reserved bytes zero, FLAGS only ACTIVE and the seal bits).
               ;; The length test is checked FIRST and the probe lives inside
               ;; it, so the probe itself can never read past a short value
               ;; (an out-of-bounds read like mask_hash's). Anything else mints
               ;; the value image the same way the key path mints its
               ;; canonical span, which the knc layer decodes on readback,
               ;; instead of handing the caller a fabricated offset.
               (wasm/block vresolve
                 (wasm/set! vlen (wasm/i32-load (wasm/+ kbytes klen) :memory data))
                 (wasm/set! vbytes (wasm/+ (wasm/+ kbytes klen) 4))
                 (wasm/if (wasm/= vlen (wasm/global-get EXTCID_CORE))
                   (wasm/if (_ser_is_ref vbytes)
                     (wasm/set! elt (eve_slot_child vbytes))
                     (wasm/set! elt (string_create vbytes vlen)))
                   (wasm/set! elt (string_create vbytes vlen)))))
             (wasm/set! vec_root (vec_conj_lin vec_root elt))
             (wasm/set! di (wasm/+ di 1))
             (wasm/br estep)))
         ;; Recurse into each child subtree.
         (wasm/block cd
           (wasm/loop cstep
             (wasm/br-if cd (wasm/>=u ci cc))
             (wasm/set! child_off (read_child_off node ci))
             (wasm/when child_off
               (wasm/set! vec_root (node_collect child_off vec_root select)))
             (wasm/set! ci (wasm/+ ci 1))
             (wasm/br cstep)))
         vec_root))

     ;; hm_keys — collect all key blocks into a fresh vector.
     (wasm/defn hm_keys [root]
       (wasm/let [vec_root :- :i32 (vec_create)
               root_child :- :i32 (read_root_child root)]
         (wasm/when (wasm/zero? root_child) (wasm/return vec_root))
         (wasm/return (node_collect root_child vec_root 0))
         (wasm/unreachable)))

     ;; hm_vals — collect all value blocks into a fresh vector.
     (wasm/defn hm_vals [root]
       (wasm/let [vec_root :- :i32 (vec_create)
               root_child :- :i32 (read_root_child root)]
         (wasm/when (wasm/zero? root_child) (wasm/return vec_root))
         (wasm/return (node_collect root_child vec_root 1))
         (wasm/unreachable)))

     ;; ============================================================
     ;; hm_cur_init / hm_cur_next — THE MAP'S STEP (lane D3, 2026-11-23): the entries hm_keys and hm_vals collect, one
     ;; at a time, in their order (node_collect's: a node's inline entries, then its children depth-first), with no
     ;; vector built. MEASURED on CP17 9556c54e (bench/runs-2026-11-23/d3/mapattr.vs, a 100,000-entry map): the key
     ;; vector 1,523 B and the value vector 480 B an entry — reduce-kv 2,087 B an entry against its 1,024 B bar.
     ;;
     ;; cur is the caller's buffer of HM_CUR_BYTES: @+0 the value of the entry last answered, @+4 the depth d, then d
     ;; frames of [node:4][next inline entry:4][next child:4] from @+8. A collision bucket (T_HAMT_NODE_COLLISION) is a
     ;; node whose entries are its bucket's and which has no children (node_dump_kv's reading of one).
     ;;   hm_cur_init(root, cur) — the cursor at the map's first entry; answers 0
     ;;   hm_cur_next(cur)       — the next entry's KEY image (a fresh STRING_LEAF of its canonical bytes, as hm_keys
     ;;                            mints it), its VALUE at cur@+0 (hm_vals' resolution); 0 past the last entry
     ;; The map's nodes are only read: the caller holds the root across the walk (a persistent map's nodes are
     ;; immutable), and the buffer is the caller's, written before it is read, never a value.
     ;; ============================================================
     (wasm/global HM_CUR_DEPTH_MAX 40)
     (wasm/defn hm_cur_init [root cur]
       (wasm/let [rc :- :i32 (read_root_child root)]
         (wasm/i32-store cur 0 :memory data)
         (wasm/if (wasm/zero? rc)
           (wasm/i32-store (wasm/+ cur 4) 0 :memory data)
           (wasm/do
             (wasm/i32-store (wasm/+ cur 4) 1 :memory data)
             (wasm/i32-store (wasm/+ cur 8) rc :memory data)
             (wasm/i32-store (wasm/+ cur 12) 0 :memory data)
             (wasm/i32-store (wasm/+ cur 16) 0 :memory data)))
         (wasm/return 0)
         (wasm/unreachable)))
     (wasm/defn hm_cur_next [cur]
       (wasm/let [d :- :i32 0
               f :- :i32 0
               node :- :i32 0
               i :- :i32 0
               c :- :i32 0
               cc :- :i32 0
               dc :- :i32 0
               base :- :i32 0
               kv_off :- :i32 0
               klen :- :i32 0
               kbytes :- :i32 0
               vlen :- :i32 0
               vbytes :- :i32 0
               elt :- :i32 0
               child :- :i32 0]
         (wasm/block done
           (wasm/loop step
             (wasm/set! d (wasm/i32-load (wasm/+ cur 4) :memory data))
             (wasm/br-if done (wasm/zero? d))
             (wasm/set! f (wasm/+ (wasm/+ cur 8) (wasm/* (wasm/- d 1) 12)))
             (wasm/set! node (wasm/i32-load f :memory data))
             (wasm/set! i (wasm/i32-load (wasm/+ f 4) :memory data))
             (wasm/set! c (wasm/i32-load (wasm/+ f 8) :memory data))
             (wasm/if (wasm/= (wasm/i32-load8-u (wasm/+ node 256) :memory data) (wasm/global-get T_HAMT_NODE_COLLISION))
               (wasm/do
                 (wasm/set! cc 0)
                 (wasm/set! dc (wasm/i32-load8-u (wasm/+ node (wasm/global-get HAMTK_COLL_COUNT_OFF)) :memory data))
                 (wasm/set! base (wasm/+ node (wasm/global-get HAMTK_COLL_ENTRIES_OFF))))
               (wasm/do
                 (wasm/set! cc (popcount32 (read_node_bm node)))
                 (wasm/set! dc (popcount32 (read_data_bm node)))
                 (wasm/set! base (kv_start node cc dc))))
             ;; the node's next inline entry: its key minted, its value resolved — node_collect's arms, verbatim
             (wasm/when (wasm/<u i dc)
               (wasm/i32-store (wasm/+ f 4) (wasm/+ i 1) :memory data)
               (wasm/set! kv_off (skip_to_kv base i))
               (wasm/set! klen (wasm/i32-load kv_off :memory data))
               (wasm/set! kbytes (wasm/+ kv_off 4))
               (wasm/set! vlen (wasm/i32-load (wasm/+ kbytes klen) :memory data))
               (wasm/set! vbytes (wasm/+ (wasm/+ kbytes klen) 4))
               (wasm/if (wasm/= vlen (wasm/global-get EXTCID_CORE))
                 (wasm/if (_ser_is_ref vbytes)
                   (wasm/set! elt (eve_slot_child vbytes))
                   (wasm/set! elt (string_create vbytes vlen)))
                 (wasm/set! elt (string_create vbytes vlen)))
               (wasm/i32-store cur elt :memory data)
               (wasm/return (string_create kbytes klen)))
             ;; else the next child, descended into; else this node is done
             (wasm/if (wasm/<u c cc)
               (wasm/do
                 (wasm/i32-store (wasm/+ f 8) (wasm/+ c 1) :memory data)
                 (wasm/set! child (read_child_off node c))
                 (wasm/when child
                   (wasm/when (wasm/>=u d (wasm/global-get HM_CUR_DEPTH_MAX)) (wasm/unreachable))
                   (wasm/set! f (wasm/+ (wasm/+ cur 8) (wasm/* d 12)))
                   (wasm/i32-store f child :memory data)
                   (wasm/i32-store (wasm/+ f 4) 0 :memory data)
                   (wasm/i32-store (wasm/+ f 8) 0 :memory data)
                   (wasm/i32-store (wasm/+ cur 4) (wasm/+ d 1) :memory data)))
               (wasm/i32-store (wasm/+ cur 4) (wasm/- d 1) :memory data))
             (wasm/br step)))
         (wasm/return 0)
         (wasm/unreachable)))

     ;; ============================================================
     ;; hm_build_entries — THE ONE-PASS BUILD (c-speed U2.1 K6c; PLAN.md §3 Unit 2's hamt.vs row, vs/bench/runs-2026-11-05/
     ;; cspeed/PLAN.md): a map made from N entries in one call, never an assoc per entry.
     ;;
     ;;   hm_build_entries(pairs, n) → a new map root (T_MAP), or a negative allocation sentinel
     ;;
     ;;   pairs : n × [key_off:i32][val_off:i32] — each key an INT32 or STRING key block, each value a block, exactly as
     ;;           hm_assoc_off takes them; a key given more than once keeps its LAST value (the assoc chain's answer).
     ;;
     ;; THE CANONICAL FORM, built directly: the map is the one the hm_assoc_off chain over the same pairs makes, node for
     ;; node, so its root SHA is that chain's and hm_check_canonical answers 0. At a node of shift s the keys that reached
     ;; it fall into runs by their slice at s (mask_hash): a run of one key is an inline entry; a run whose keys share one
     ;; full 128-bit hash is a collision bucket, its keys in key-byte order (coll_key_before — ONE CONTENT, ONE BUCKET);
     ;; any other run is a child node at s + SHIFT_STEP (node_assoc's and make_two_entry_node's shapes: a key whose slice
     ;; another key shares goes one level down, two keys of one hash meet in a bucket where they first share a slot).
     ;; Inline entries and children lie in bit order (rebuild_with_added_entry / rebuild_data_to_child). Every node is
     ;; built whole, its children first, and sealed once (seal_block); every slot — a child's, a value's — is written by
     ;; slot_store (write_extcid_local), byte for byte the slots the chain's staging copies in.
     ;;
     ;; HOW: each key is hashed once (xxh3_128 over key_canonical_span, hm_assoc_off's own) into a 24-B record [hash:16]
     ;; [input index:4] (its last 4 bytes never written, never read); the records are heap-sorted by the hash in SLICE
     ;; order — the slice at shift 0 first, as the descent reads them, so every subtree's keys are one contiguous range
     ;; whose runs ascend by bit — then equal hashes by key bytes, equal keys by input index (the last one wins); one
     ;; recursive pass over the ranges then builds the nodes bottom-up. The records are one work block, written before
     ;; they are read: for at most 24 records this thread's own (thread_word.vs thw_hb_work, rule 12's per-thread
     ;; scratch, as hm_assoc_off's staging), else a call-local block freed before the answer. When the work block cannot be had (an n past what one coalescing page's data region holds — 989,600 B,
     ;; 41,233 records — or the slab full), or the build fails (a node past node_class's 65,535 B), the map is built by
     ;; the assoc chain instead (PLAN.md: "a node past 65,535 B falls back to the generic build"): the same map — or the
     ;; chain's own failure — its superseded paths left to the caller's log.
     ;; ============================================================
     (wasm/defn- _hb_rec [w i]
       (wasm/+ w (wasm/* i 24)))
     ;; _hb_span(pairs, r) → key_canonical_span of record r's key
     (wasm/defn- _hb_span {:return :i64} [pairs r]
       (key_canonical_span (wasm/i32-load (wasm/+ pairs (wasm/shl (wasm/i32-load (wasm/+ r 16) :memory data) 3)) :memory data)))
     ;; _hb_same_key(pairs, a, b) → 1 iff records a and b name one key: one hash, and one span's bytes
     (wasm/defn- _hb_same_key [pairs a b]
       (wasm/let [sa :- :i64 0N
               sb :- :i64 0N]
         (wasm/when (wasm/zero? (hashes_equal a b)) (wasm/return 0))
         (wasm/set! sa (_hb_span pairs a))
         (wasm/set! sb (_hb_span pairs b))
         (wasm/when (wasm/not= (wasm/i32-wrap-i64 sa) (wasm/i32-wrap-i64 sb)) (wasm/return 0))
         (bytes_equal (wasm/i32-wrap-i64 (wasm/shr-u sa 32)) (wasm/i32-wrap-i64 (wasm/shr-u sb 32)) (wasm/i32-wrap-i64 sa))))
     ;; _hb_lt(pairs, a, b) → 1 iff record a sorts before record b: the hashes by the first slice they differ in (the
     ;; lowest differing bit p lies in slice p / 5, every slice below it equal), then the key bytes, then the input index
     (wasm/defn- _hb_lt [pairs a b]
       (wasm/let [d :- :i64 (wasm/bit-xor (wasm/i64-load a :memory data) (wasm/i64-load b :memory data))
               p :- :i32 128
               sa :- :i64 0N
               sb :- :i64 0N]
         (wasm/if (wasm/not= d 0N)
           (wasm/set! p (wasm/i32-wrap-i64 (wasm/i64-ctz d)))
           (wasm/do
             (wasm/set! d (wasm/bit-xor (wasm/i64-load (wasm/+ a 8) :memory data) (wasm/i64-load (wasm/+ b 8) :memory data)))
             (wasm/when (wasm/not= d 0N) (wasm/set! p (wasm/+ 64 (wasm/i32-wrap-i64 (wasm/i64-ctz d)))))))
         (wasm/when (wasm/<u p 128)
           (wasm/set! p (wasm/* 5 (wasm/div-u p 5)))
           (wasm/return (wasm/<u (mask_hash a p) (mask_hash b p))))
         (wasm/set! sa (_hb_span pairs a))
         (wasm/set! sb (_hb_span pairs b))
         (wasm/when (coll_key_before (wasm/i32-wrap-i64 (wasm/shr-u sa 32)) (wasm/i32-wrap-i64 sa)
                                     (wasm/i32-wrap-i64 (wasm/shr-u sb 32)) (wasm/i32-wrap-i64 sb))
           (wasm/return 1))
         (wasm/when (coll_key_before (wasm/i32-wrap-i64 (wasm/shr-u sb 32)) (wasm/i32-wrap-i64 sb)
                                     (wasm/i32-wrap-i64 (wasm/shr-u sa 32)) (wasm/i32-wrap-i64 sa))
           (wasm/return 0))
         (wasm/<u (wasm/i32-load (wasm/+ a 16) :memory data) (wasm/i32-load (wasm/+ b 16) :memory data))))
     ;; _hb_swap(a, b) — two records' written words exchanged (the hash, the index)
     (wasm/defn- _hb_swap {:return :none} [a b]
       (wasm/let [x :- :i64 (wasm/i64-load a :memory data)
               y :- :i64 (wasm/i64-load (wasm/+ a 8) :memory data)
               z :- :i32 (wasm/i32-load (wasm/+ a 16) :memory data)]
         (wasm/i64-store a (wasm/i64-load b :memory data) :memory data)
         (wasm/i64-store (wasm/+ a 8) (wasm/i64-load (wasm/+ b 8) :memory data) :memory data)
         (wasm/i32-store (wasm/+ a 16) (wasm/i32-load (wasm/+ b 16) :memory data) :memory data)
         (wasm/i64-store b x :memory data)
         (wasm/i64-store (wasm/+ b 8) y :memory data)
         (wasm/i32-store (wasm/+ b 16) z :memory data)))
     ;; _hb_sift / _hb_sort — the heap sort (in place, no second buffer) of the n records at w by _hb_lt, ascending
     (wasm/defn- _hb_sift {:return :none} [pairs w i n]
       (wasm/let [l :- :i32 0
               m :- :i32 0]
         (wasm/block d
           (wasm/loop s
             (wasm/set! l (wasm/+ (wasm/* i 2) 1))
             (wasm/br-if d (wasm/>=u l n))
             (wasm/set! m l)
             (wasm/when (wasm/<u (wasm/+ l 1) n)
               (wasm/when (_hb_lt pairs (_hb_rec w l) (_hb_rec w (wasm/+ l 1)))
                 (wasm/set! m (wasm/+ l 1))))
             (wasm/br-if d (wasm/zero? (_hb_lt pairs (_hb_rec w i) (_hb_rec w m))))
             (_hb_swap (_hb_rec w i) (_hb_rec w m))
             (wasm/set! i m)
             (wasm/br s)))))
     (wasm/defn- _hb_sort {:return :none} [pairs w n]
       (wasm/let [i :- :i32 (wasm/shr-u n 1)
               e :- :i32 n]
         (wasm/block hd
           (wasm/loop hl
             (wasm/br-if hd (wasm/zero? i))
             (wasm/set! i (wasm/- i 1))
             (_hb_sift pairs w i n)
             (wasm/br hl)))
         (wasm/block xd
           (wasm/loop xl
             (wasm/br-if xd (wasm/<=u e 1))
             (wasm/set! e (wasm/- e 1))
             (_hb_swap w (_hb_rec w e))
             (_hb_sift pairs w 0 e)
             (wasm/br xl)))))
     ;; _hb_run_end(w, lo, hi, shift) → the end of the run at lo: the records of [lo, hi) after it whose slice at shift is
     ;; its slice (sorted: one contiguous run)
     (wasm/defn- _hb_run_end [w lo hi shift]
       (wasm/let [b :- :i32 (mask_hash (_hb_rec w lo) shift)
               e :- :i32 (wasm/+ lo 1)]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u e hi))
             (wasm/br-if d (wasm/not= (mask_hash (_hb_rec w e) shift) b))
             (wasm/set! e (wasm/+ e 1))
             (wasm/br l)))
         e))
     ;; _hb_run_kind(pairs, w, lo, e) → 1: one key (an inline entry: the run's last record, a key given more than once
     ;; keeping its last value) · 2: two or more keys of one full hash (a bucket) · 3: keys of two or more hashes (a child
     ;; node one level down). Sorted, so one hash at both ends is one hash throughout, and one key at both ends one key
     (wasm/defn- _hb_run_kind [pairs w lo e]
       (wasm/let [a :- :i32 (_hb_rec w lo)
               z :- :i32 (_hb_rec w (wasm/- e 1))]
         (wasm/when (wasm/= (wasm/+ lo 1) e) (wasm/return 1))
         (wasm/when (wasm/zero? (hashes_equal a z)) (wasm/return 3))
         (wasm/if (_hb_same_key pairs a z) 1 2)))
     ;; _hb_key_last(pairs, w, r, e) → the last record of [r, e) naming r's key (equal keys sort adjacent, by input index)
     (wasm/defn- _hb_key_last [pairs w r e]
       (wasm/let [x :- :i32 r]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u (wasm/+ x 1) e))
             (wasm/br-if d (wasm/zero? (_hb_same_key pairs (_hb_rec w r) (_hb_rec w (wasm/+ x 1)))))
             (wasm/set! x (wasm/+ x 1))
             (wasm/br l)))
         x))
     ;; _hb_entry_len(pairs, r) → the bytes of record r's kv tuple: [klen:4][key][vlen:4][the value's 64-B slot]
     (wasm/defn- _hb_entry_len [pairs r]
       (wasm/+ (wasm/+ 8 (wasm/global-get EXTCID_CORE)) (wasm/i32-wrap-i64 (_hb_span pairs r))))
     ;; _hb_put_entry(pairs, dst, r) → the offset past record r's kv tuple, written at dst: its key's canonical bytes and
     ;; its value's slot, written in place by slot_store (hm_assoc_off stages the same slot and copies it in)
     (wasm/defn- _hb_put_entry [pairs dst r]
       (wasm/let [s :- :i64 (_hb_span pairs r)
               kl :- :i32 0
               ix :- :i32 (wasm/i32-load (wasm/+ r 16) :memory data)]
         (wasm/set! kl (wasm/i32-wrap-i64 s))
         (wasm/i32-store dst kl :memory data)
         (wasm/memory-copy (wasm/+ dst 4) (wasm/i32-wrap-i64 (wasm/shr-u s 32)) kl :memory data)
         (wasm/i32-store (wasm/+ dst (wasm/+ 4 kl)) (wasm/global-get EXTCID_CORE) :memory data)
         (write_extcid_local (wasm/+ dst (wasm/+ 8 kl))
                             (wasm/i32-load (wasm/+ pairs (wasm/+ (wasm/shl ix 3) 4)) :memory data))
         (wasm/+ dst (wasm/+ 8 (wasm/+ kl (wasm/global-get EXTCID_CORE))))))
     ;; _hb_bucket(pairs, w, lo, e) → the collision node of the run [lo, e) (one full hash): its distinct keys in key-byte
     ;; order, each with its last value — make_collision_node_kv's / collision_assoc's layout — sealed
     (wasm/defn- _hb_bucket [pairs w lo e]
       (wasm/let [r :- :i32 lo
               x :- :i32 0
               cnt :- :i32 0
               kvt :- :i32 0
               blk :- :i32 0
               dst :- :i32 0]
         (wasm/block cd
           (wasm/loop cl
             (wasm/br-if cd (wasm/>=u r e))
             (wasm/set! x (_hb_key_last pairs w r e))
             (wasm/set! cnt (wasm/+ cnt 1))
             (wasm/set! kvt (wasm/+ kvt (_hb_entry_len pairs (_hb_rec w x))))
             (wasm/set! r (wasm/+ x 1))
             (wasm/br cl)))
         (wasm/when (wasm/>u cnt 255) (wasm/return -1))   ;; the bucket's count is one byte
         (wasm/set! blk (alloc_collision_shell cnt (_hb_rec w lo) kvt))
         (wasm/when (wasm/< blk 0) (wasm/return blk))
         (wasm/set! dst (wasm/+ blk (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))
         (wasm/set! r lo)
         (wasm/block wd
           (wasm/loop wl
             (wasm/br-if wd (wasm/>=u r e))
             (wasm/set! x (_hb_key_last pairs w r e))
             (wasm/set! dst (_hb_put_entry pairs dst (_hb_rec w x)))
             (wasm/set! r (wasm/+ x 1))
             (wasm/br wl)))
         (seal_block blk (wasm/+ (wasm/global-get HAMTK_COLL_HEADER_PAYLOAD) kvt))
         blk))
     ;; _hb_node(pairs, w, lo, hi, shift) → the bitmap node of the records [lo, hi) — every one agreeing with the others on
     ;; the slices below shift — sealed, or a negative sentinel. Two passes over the runs: the shape (bitmaps, counts,
     ;; kv_total), then, into the node so sized, each run in bit order: an inline entry's hash and tuple, a bucket's or a
     ;; child's slot (the child built first: slot_store copies its seal)
     (wasm/defn- _hb_node [pairs w lo hi shift]
       (wasm/let [r :- :i32 lo
               e :- :i32 0
               b :- :i32 0
               k :- :i32 0
               dbm :- :i32 0
               nbm :- :i32 0
               cc :- :i32 0
               dc :- :i32 0
               kvt :- :i32 0
               total :- :i32 0
               class :- :i32 0
               blk :- :i32 0
               ci :- :i32 0
               di :- :i32 0
               kv :- :i32 0
               c :- :i32 0]
         ;; past MAX_SHIFT every slice is fixed, so a run there is one full hash (a bucket or an entry), never a node
         (wasm/when (wasm/>u shift (wasm/global-get MAX_SHIFT)) (wasm/unreachable))
         (wasm/block sd
           (wasm/loop sl
             (wasm/br-if sd (wasm/>=u r hi))
             (wasm/set! e (_hb_run_end w r hi shift))
             (wasm/set! b (wasm/shl 1 (mask_hash (_hb_rec w r) shift)))
             (wasm/if (wasm/= (_hb_run_kind pairs w r e) 1)
               (wasm/do (wasm/set! dbm (wasm/bit-or dbm b))
                        (wasm/set! dc (wasm/+ dc 1))
                        (wasm/set! kvt (wasm/+ kvt (_hb_entry_len pairs (_hb_rec w (wasm/- e 1))))))
               (wasm/do (wasm/set! nbm (wasm/bit-or nbm b))
                        (wasm/set! cc (wasm/+ cc 1))))
             (wasm/set! r e)
             (wasm/br sl)))
         (wasm/set! total (node_total_size cc dc kvt))
         (wasm/set! class (node_class total))
         (wasm/when (wasm/< class 0) (wasm/return -1))
         (wasm/set! blk (alloc_node class total))
         (wasm/when (wasm/< blk 0) (wasm/return blk))
         (write_node_header blk dbm nbm kvt)
         (wasm/set! kv (kv_start blk cc dc))
         (wasm/set! r lo)
         (wasm/block fd
           (wasm/loop fl
             (wasm/br-if fd (wasm/>=u r hi))
             (wasm/set! e (_hb_run_end w r hi shift))
             (wasm/set! k (_hb_run_kind pairs w r e))
             (wasm/if (wasm/= k 1)
               (wasm/do
                 (wasm/memory-copy (read_key_hash_off blk cc di) (_hb_rec w (wasm/- e 1)) (wasm/global-get HASH_SIZE) :memory data)
                 (wasm/set! kv (_hb_put_entry pairs kv (_hb_rec w (wasm/- e 1))))
                 (wasm/set! di (wasm/+ di 1)))
               (wasm/do
                 (wasm/set! c (wasm/if (wasm/= k 2)
                                (_hb_bucket pairs w r e)
                                (_hb_node pairs w r e (wasm/+ shift (wasm/global-get SHIFT_STEP)))))
                 (wasm/when (wasm/< c 0) (wasm/return c))
                 (write_extcid_local (wasm/+ blk (wasm/+ (wasm/global-get NODE_CHILDREN_OFF)
                                                         (wasm/* ci (wasm/global-get EXTCID_CORE))))
                                     c)
                 (wasm/set! ci (wasm/+ ci 1))))
             (wasm/set! r e)
             (wasm/br fl)))
         (seal_block blk (node_payload_size cc dc kvt))
         blk))
     ;; _hb_count(pairs, w, n) → the distinct keys of the n sorted records (equal keys are adjacent): the root's count
     (wasm/defn- _hb_count [pairs w n]
       (wasm/let [i :- :i32 1
               c :- :i32 1]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i n))
             (wasm/when (wasm/zero? (_hb_same_key pairs (_hb_rec w (wasm/- i 1)) (_hb_rec w i)))
               (wasm/set! c (wasm/+ c 1)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         c))
     ;; _hb_chain(pairs, n) → the same map by the assoc chain (hm_assoc_off per pair from hm_create): the build's answer
     ;; when its work block cannot be had
     (wasm/defn- _hb_chain [pairs n]
       (wasm/let [root :- :i32 (hm_create)
               i :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i n))
             (wasm/br-if d (wasm/< root 0))
             (wasm/set! root (hm_assoc_off root
                                           (wasm/i32-load (wasm/+ pairs (wasm/shl i 3)) :memory data)
                                           (wasm/i32-load (wasm/+ pairs (wasm/+ (wasm/shl i 3) 4)) :memory data)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         root))
     (wasm/defn hm_build_entries [pairs n]
       (wasm/let [size :- :i32 0
               cls :- :i32 0
               w :- :i32 0
               i :- :i32 0
               r :- :i32 0
               s :- :i64 0N
               node :- :i32 0
               root :- :i32 0
               own :- :i32 1]
         (wasm/when (wasm/<= n 0) (wasm/return (hm_create)))
         ;; the work block: a bitmap class's block, else one class-15 block (alloc_node's protocol, any size its page holds)
         (wasm/when (wasm/>u n 44739242) (wasm/return (_hb_chain pairs n)))   ;; 24 n past 2^30: no block, no overflow
         ;; THE BUILD'S WORK RECORDS ARE THE THREAD'S (P, 2026-12-10): a build of at most 24 records (576 B) writes them
         ;; into thread_word.vs thw_hb_work — this thread's one block, made once with the tally quiet — where every build
         ;; claimed a block and freed it before its answer. MEASURED before (pair 95dacd8c, stored-map2's call graph,
         ;; /dev/shm/p-prof/st2/Gsm.folded, 9:36–9:40 PM ET 2026-12-09): the work block's alloc and free were ~430 of
         ;; hm_build_entries' 2,043 samples (21 %), 5.6 % of the loop. Root CLAUDE.md rule 12's four clauses: (a) its one
         ;; name is the ThreadUnsafe_THW_HB_WORK global of this instance, one instance a thread; (b) it holds no value —
         ;; a record is a key's 16-B hash and its input index, copies (no reader, slot or count names the block, no value
         ;; word is ever its address); (c) every word read is written first in this call: the hash loop writes record i's
         ;; index and hash for every i < n before _hb_sort reads any (the record's last 4 bytes are never written and
         ;; never read, as before); (d) kept for the instance's life, freed by nothing — the tally, the epoch and the free
         ;; lists never learn of it. No call under hm_build_entries runs another on this thread: a fault in it is an
         ;; exception that abandons the build (pg_hm_build catches it outside, serves it, and runs the whole build again,
         ;; every record rewritten). A larger build, or a refused scratch (-1), takes its own block as before.
         (wasm/set! w -1)
         (wasm/when (wasm/<=u n 24) (wasm/set! w (thw_hb_work)))
         (wasm/if (wasm/>= w 0)
           (wasm/set! own 0)
           (wasm/do
             (wasm/set! size (wasm/* n 24))
             (wasm/set! cls (size_to_class size))
             (wasm/set! w (wasm/if (wasm/>= cls 0)
                            (alloc_block cls)
                            (alloc_node (wasm/global-get OVERFLOW_CLASS) size)))))
         (wasm/when (wasm/< w 0) (wasm/return (_hb_chain pairs n)))
         ;; each key hashed once: the record's index first (_hb_span reads it), then its hash
         (wasm/block hd
           (wasm/loop hl
             (wasm/br-if hd (wasm/>=u i n))
             (wasm/set! r (_hb_rec w i))
             (wasm/i32-store (wasm/+ r 16) i :memory data)
             (wasm/set! s (_hb_span pairs r))
             (xxh3_128 (wasm/i32-wrap-i64 (wasm/shr-u s 32)) (wasm/i32-wrap-i64 s) r)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br hl)))
         (_hb_sort pairs w n)
         (wasm/set! node (_hb_node pairs w 0 n 0))
         (wasm/when (wasm/< node 0)
           (wasm/when own (wasm/drop (free_block_off w)))
           (wasm/return (_hb_chain pairs n)))
         (wasm/set! root (alloc_block 7))   ;; class 7 = 576 B, hm_assoc's root
         (wasm/when (wasm/< root 0)
           (wasm/when own (wasm/drop (free_block_off w)))
           (wasm/return root))
         (init_map_root_block root)
         (wasm/i32-store (wasm/+ root (wasm/global-get ROOT_COUNT_OFF)) (_hb_count pairs w n) :memory data)
         (write_extcid_local (wasm/+ root (wasm/global-get ROOT_CHILD_OFF)) node)
         (seal_block root (wasm/global-get ROOT_PAYLOAD_SIZE))
         (wasm/when own (wasm/drop (free_block_off w)))
         root))
   ])

;; ================================================================
;; THE CANONICAL-FORM VERIFIER (MD-2, docs/merkle/lanes/MD-2-report-2026-10-19.md). A seal decides an answer only over
;; a tree in canonical form — one shape per content, the shape hm_assoc builds (ONE CONTENT, ONE BUCKET; CANONICAL
;; REMOVAL) and vec_conj builds — so a tree that arrives from outside (the wire, another host, a file) is checked
;; before anything trusts its seal. eve_check_canonical(b, mode) walks the tree at b and answers 0 or the first
;; rule it finds broken, as a reason code:
;;    2 CANON_SEAL          a block's SHA (own header @32) is not the SHA-256 of its image at its true size (a truncated
;;                          or stale seal) — on the wire, eve_block_adopt's -2: the bytes do not hash to the key
;;    7 CANON_SLOT          a slot's image (bytes 32..63) is not its child's image (a stale slot digest)
;;    8 CANON_NIL_CHILD     a bitmap's node bit names an empty slot; a vec node has a hole below its last element
;;    9 CANON_LONE          a node below the root node that KR gives back to its parent: one inline entry and no
;;                          child, or a bucket of one entry — but where the pull-up passes the node bound (node_dissoc,
;;                          THE node bound: that content has no canonical node within 65,535 B)
;;   10 CANON_BUCKET_ORDER  a bucket's keys out of key-byte order (coll_key_before), or one key twice
;;   11 CANON_LONE_BUCKET   a node below the root node whose one content is a bucket (KR moves the bucket up)
;;   12 CANON_KEY_HASH      an inline entry's 16-B key hash is not xxh3_128 of its key bytes; a bucket key's is not the
;;                          bucket's hash
;;   13 CANON_PLACE         an entry, a bucket or a child sits where its hash's 5-bit slices do not lead
;;   14 CANON_COUNT         a map root's count is not its entries; a vec root's tail length or a node's occupancy is
;;                          not its count's share
;;   15 CANON_LAYOUT        a field the producers write one way written another: a kind where another belongs, the
;;                          reserved flags or pads, overlapping bitmaps, an empty node, kv_total that is not the
;;                          entries' span, a slot's reserved bytes or FLAGS bits the producers leave zero, a vec
;;                          root's shift
;;   16 CANON_UNRESOLVED    (CANON_M_STRICT) a child this slab does not hold: the tree cannot be checked whole
;; or -1 when its work block could not be allocated. The modes: 0 every resident block (a child this slab does not
;; hold is passed over, and a count is checked only over a whole tree) — vs.net.walk's, through program_runtime.vs
;; rt-check-canonical; CANON_M_STRICT (1) the same, a missing child refused (hm_check_canonical, vec_check_canonical);
;; CANON_M_SHALLOW (2) eve_block_adopt's, before a block is installed: the block alone and the shapes of its resident
;; children (KR's rules, a bucket's order and hashes, a vec root's fields), no seal recomputed (the adopt row has just
;; re-sealed the block against its key, and a child resolves through the SHA table, under its key) and no placement
;; (where a node lies is known only from the root). A tree adopted children first is so checked parent by parent; one
;; adopted root first (the block tier's faults) is checked block by block, and whole when vs.net.walk calls in.
;;
;; The walk only reads: its one work block is call-local (CW_* below, freed before return), nothing is cached across
;; calls and nothing is written into a tree (rule 11: it runs on any thread). Nothing here frees a tree's block
;; (rule 12).
(def canon-body
  '[
     (wasm/global CANON_SEAL          2)
     (wasm/global CANON_SLOT          7)
     (wasm/global CANON_NIL_CHILD     8)
     (wasm/global CANON_LONE          9)
     (wasm/global CANON_BUCKET_ORDER 10)
     (wasm/global CANON_LONE_BUCKET  11)
     (wasm/global CANON_KEY_HASH     12)
     (wasm/global CANON_PLACE        13)
     (wasm/global CANON_COUNT        14)
     (wasm/global CANON_LAYOUT       15)
     (wasm/global CANON_UNRESOLVED   16)
     (wasm/global CANON_M_STRICT      1)
     (wasm/global CANON_M_SHALLOW     2)
     ;; the work block (class 5, 128 B): the entries counted under the map being checked, whether a child was passed
     ;; over, the mode; +16 stays 0 (the block's first 64 bytes double as the scratch slot _slot_image writes a child's
     ;; image into, at EXTCID_SHA_OFF — 32..63, and nothing else — and no slot names offset 0); a key hash or a
     ;; recomputed seal past that slot, at +64 (CW_HASH = EXTCID_CORE)
     (wasm/global CW_COUNT       0)
     (wasm/global CW_PARTIAL     4)
     (wasm/global CW_MODE        8)
     (wasm/global CW_HASH       64)

     ;; _cc_headed(c) → 1 iff c is a v3-headed block (INNER_OFFSET its own offset, VERSION 3, ACTIVE) in an
     ;; allocation that holds a header — _slot_image's tier-1 test
     (wasm/defn- _cc_headed [c]
       (wasm/when (wasm/<u (eve_block_alloc_size c) 288) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i32-load (wasm/+ c (wasm/global-get EXTCID_INNER_OFF)) :memory data) c) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ c (wasm/global-get EXTCID_VERSION_OFF)) :memory data)
                             (wasm/global-get EXTCID_VERSION))
         (wasm/return 0))
       (wasm/bit-and (wasm/i32-load (wasm/+ c (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                     (wasm/global-get EXTCID_F_ACTIVE)))

     ;; _cc_seal(w, b) → 0, CANON_SEAL when b's SHA (@EXTCID_SHA_OFF) is not the SHA-256 of its image at the size its header names
     ;; (_blk_payload: H1's short seal reads as a stale one), CANON_LAYOUT when the header names no size. A digest that
     ;; needs a child this slab does not hold (eve.vs THE SEAL MISS) can be neither made nor checked: _cc_missing's, as an
     ;; absent child slot is.
     (wasm/defn- _cc_seal [w b]
       (wasm/let [pay :- :i32 (_blk_payload b)]
         (wasm/when (wasm/< pay 0) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
         (coll_seal_pending b)   ;; THE PENDING COLLECTION SEAL (eve.vs, P5; U1 before it): a pending block is sealed before it is checked
         (_seal_sha0 b pay (wasm/+ w (wasm/global-get CW_HASH)) 0)
         (wasm/when (wasm/global-get ThreadUnsafe_EVE_SER_MISS)
           (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
           (wasm/return (_cc_missing w)))
         (wasm/if (_sha32_eqx (wasm/+ w (wasm/global-get CW_HASH)) (wasm/+ b (wasm/global-get EXTCID_SHA_OFF)) 0N)
           0
           (wasm/global-get CANON_SEAL))))

     ;; _cc_missing(w) → CANON_UNRESOLVED under CANON_M_STRICT; else 0, the walk marked partial (a child this slab does
     ;; not hold is passed over)
     (wasm/defn- _cc_missing [w]
       (wasm/when (wasm/bit-and (wasm/i32-load (wasm/+ w (wasm/global-get CW_MODE)) :memory data)
                                (wasm/global-get CANON_M_STRICT))
         (wasm/return (wasm/global-get CANON_UNRESOLVED)))
       (wasm/i32-store (wasm/+ w (wasm/global-get CW_PARTIAL)) 1 :memory data)
       0)

     ;; _cc_deep(w) → 1 unless CANON_M_SHALLOW
     (wasm/defn- _cc_deep [w]
       (wasm/zero? (wasm/bit-and (wasm/i32-load (wasm/+ w (wasm/global-get CW_MODE)) :memory data)
                                 (wasm/global-get CANON_M_SHALLOW))))

     ;; _cc_slot(w, s, c) → 0 | CANON_SLOT | CANON_LAYOUT: the 64-B slot s that names the resident child c carries what
     ;; eve.vs slot_store puts there (FORMAT.md §2.1, the slot column) — INNER_OFFSET's high bytes 20..21 zero, VERSION 3
     ;; at 22, the reserved byte 23 and bytes 28..31 zero, FLAGS only ACTIVE and the seal-equality bits — and, at 32..63,
     ;; the child's image (_slot_image), or the 32 zero bytes of a slot written under the defer flag
     ;; (_slot_sha_deferred: the seal folds the image on demand)
     (wasm/defn- _cc_slot [w s c]
       ;; bytes 20..23: INNER_OFFSET's high half (every block offset is below 2^32), VERSION, the reserved byte
       (wasm/when (wasm/not= (wasm/i32-load (wasm/+ s (wasm/+ (wasm/global-get EXTCID_INNER_OFF) 4)) :memory data)
                             (wasm/shl (wasm/global-get EXTCID_VERSION) 16))
         (wasm/return (wasm/global-get CANON_LAYOUT)))
       ;; bytes 28..31: reserved
       (wasm/when (wasm/i32-load (wasm/+ s (wasm/+ (wasm/global-get EXTCID_FLAGS_OFF) (wasm/global-get EXTCID_FLAGS_SIZE)))
                                 :memory data)
         (wasm/return (wasm/global-get CANON_LAYOUT)))
       ;; FLAGS: ACTIVE and the seal-equality bits, nothing else (EXTCID_F_SLOT)
       (wasm/when (wasm/bit-and (wasm/i32-load (wasm/+ s (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                (wasm/bit-xor (wasm/global-get EXTCID_F_SLOT) -1))
         (wasm/return (wasm/global-get CANON_LAYOUT)))
       (wasm/when (_slot_sha_deferred s c) (wasm/return 0))
       (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
       (_slot_image w c)
       (wasm/when (wasm/global-get ThreadUnsafe_EVE_SER_MISS)   ;; no digest can be made of c here (eve.vs THE SEAL MISS)
         (wasm/global-set ThreadUnsafe_EVE_SER_MISS 0)
         (wasm/return (_cc_missing w)))
       (wasm/if (_sha32_eqx (wasm/+ w (wasm/global-get EXTCID_SHA_OFF)) (wasm/+ s (wasm/global-get EXTCID_SHA_OFF)) 0N)
         0
         (wasm/global-get CANON_SLOT)))

     ;; _cc_zero_slot(s) → 1 iff the 64 bytes (EXTCID_CORE) of the slot at s are zero: the empty slot
     (wasm/defn- _cc_zero_slot [s]
       (wasm/let [i :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i (wasm/global-get EXTCID_CORE)))
             (wasm/when (wasm/not= (wasm/i64-load (wasm/+ s i) :memory data) 0N) (wasm/return 0))
             (wasm/set! i (wasm/+ i 8))
             (wasm/br l)))
         1))

     ;; _cc_coll(w, c) → the check of a value a slot names: a map root's tree (_cc_map), a vec root's (_vcc_root), any
     ;; other collection block's own seal; a value block's image was recomputed by its slot's check (_slot_image tiers
     ;; 2-3b), so nothing more
     (wasm/defn- _cc_coll [w c]
       (wasm/when (wasm/zero? (_cc_headed c)) (wasm/return 0))
       (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ c 256) :memory data) (wasm/global-get T_MAP))
         (wasm/when (wasm/= (wasm/i64-load c :memory data) (wasm/global-get MAP_ROOT_CID_LO))
           (wasm/return (_cc_map w c))))
       (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ c 256) :memory data) (wasm/global-get T_VEC))
         (wasm/when (wasm/= (wasm/i64-load c :memory data) (wasm/global-get VEC_ROOT_CID_LO))
           (wasm/return (_vcc_root w c))))
       (_cc_seal w c))

     ;; _cc_value(w, v, idx) → the check of the 64-B kv value at v, walk index idx: a reference the seal images as a slot
     ;; (_ser_kv_values: idx < 32, _ser_is_ref) is held to its value's image and, deep, the value checked (_cc_coll) —
     ;; one whose page this slab does not hold is _cc_missing's, as a child slot's; any other value is content the seal
     ;; takes raw
     (wasm/defn- _cc_value [w v idx]
       (wasm/let [c :- :i32 0
               r :- :i32 0]
         (wasm/when (wasm/>=u idx 32) (wasm/return 0))
         (wasm/when (wasm/zero? (_ser_is_ref v)) (wasm/return 0))
         (wasm/set! c (eve_slot_resolve v))
         (wasm/when (wasm/zero? c) (wasm/return (wasm/global-get CANON_NIL_CHILD)))
         (wasm/when (wasm/< c 0) (wasm/return (_cc_missing w)))
         (wasm/set! r (_cc_slot w v c))
         (wasm/when r (wasm/return r))
         (wasm/when (_cc_deep w) (wasm/return (_cc_coll w c)))
         0))

     ;; _cc_pfx(h, n, plo, phi) → 1 iff the low n bits of the 128-bit key hash at h (little-endian, mask_hash's bit
     ;; order) are (plo, phi): the slices the path from the root fixed, n = the depth's shift (≤ 128)
     (wasm/defn- _cc_pfx [h :- :i32 n :- :i32 plo :- :i64 phi :- :i64]
       (wasm/let [lo :- :i64 (wasm/i64-load h :memory data)
               hi :- :i64 (wasm/i64-load (wasm/+ h 8) :memory data)]
         (wasm/when (wasm/zero? n) (wasm/return 1))
         (wasm/when (wasm/<u n 64)
           (wasm/return (wasm/= (wasm/bit-and lo (wasm/- (wasm/shl 1N (wasm/i64-extend-i32-u n)) 1N)) plo)))
         (wasm/when (wasm/not= lo plo) (wasm/return 0))
         (wasm/when (wasm/>=u n 128) (wasm/return (wasm/= hi phi)))
         (wasm/= (wasm/bit-and hi (wasm/- (wasm/shl 1N (wasm/i64-extend-i32-u (wasm/- n 64))) 1N)) phi)))

     ;; _cc_lone_entry(c) → the kv entry of child c when c is one KR gives back (a bitmap node of one inline entry and
     ;; no child, a bucket of one entry), else 0
     (wasm/defn- _cc_lone_entry [c]
       (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ c 256) :memory data) (wasm/global-get T_HAMT_NODE_COLLISION))
         (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ c (wasm/global-get HAMTK_COLL_COUNT_OFF)) :memory data) 1)
           (wasm/return (wasm/+ c (wasm/global-get HAMTK_COLL_ENTRIES_OFF))))
         (wasm/return 0))
       (wasm/when (wasm/zero? (read_node_bm c))
         (wasm/when (wasm/= (popcount32 (read_data_bm c)) 1)
           (wasm/return (kv_start c 0 1))))
       0)

     ;; _cc_kr(n, cc, dc, kvt, c) → 0 | CANON_LONE | CANON_LONE_BUCKET: the shape KR leaves at a child c of node n
     ;; (node_dissoc, CANONICAL REMOVAL): a lone survivor comes back inline unless the node it would join passes the
     ;; node bound (node_class: past 65,535 B there is none, so the child stays); a node whose one content is a bucket
     ;; gives way to it. c is never the root node: the root's node is a T_MAP root's child.
     (wasm/defn- _cc_kr [n cc dc kvt c]
       (wasm/let [e :- :i32 (_cc_lone_entry c)
               g :- :i32 0
               klen :- :i32 0]
         (wasm/when e
           (wasm/set! klen (wasm/i32-load e :memory data))
           (wasm/when (wasm/<=u (node_total_size (wasm/- cc 1) (wasm/+ dc 1)
                                                 (wasm/+ kvt (wasm/+ 8 (wasm/+ klen (wasm/i32-load (wasm/+ e (wasm/+ 4 klen)) :memory data)))))
                                65535)
             (wasm/return (wasm/global-get CANON_LONE)))
           (wasm/return 0))
         (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ c 256) :memory data) (wasm/global-get T_HAMT_NODE_BITMAP))
           (wasm/when (wasm/zero? (read_data_bm c))
             (wasm/when (wasm/= (popcount32 (read_node_bm c)) 1)
               (wasm/set! g (eve_slot_resolve (wasm/+ c (wasm/global-get NODE_CHILDREN_OFF))))
               (wasm/when (wasm/> g 0)
                 (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ g 256) :memory data) (wasm/global-get T_HAMT_NODE_COLLISION))
                   (wasm/return (wasm/global-get CANON_LONE_BUCKET)))))))
         0))

     ;; _cc_bucket(w, n, shift, plo, phi) → the check of the collision node n at depth shift (-1: unknown) — its
     ;; header pads zero, at least one entry, its keys in strictly ascending key-byte order (KD; a key twice is out of
     ;; order), every key hashing to the bucket's hash, the hash where its slices lead, each value
     (wasm/defn- _cc_bucket [w :- :i32 n :- :i32 shift :- :i32 plo :- :i64 phi :- :i64]
       (wasm/let [cnt :- :i32 (wasm/i32-load8-u (wasm/+ n (wasm/global-get HAMTK_COLL_COUNT_OFF)) :memory data)
               asize :- :i32 (eve_block_alloc_size n)
               end :- :i32 0
               kv :- :i32 0
               k :- :i32 0
               klen :- :i32 0
               vlen :- :i32 0
               pk :- :i32 0
               pl :- :i32 0
               r :- :i32 0]
         ;; the pads (alloc_collision_shell writes the header payload zero, then the count and the hash)
         (wasm/when (wasm/bit-and (wasm/i32-load (wasm/+ n 257) :memory data) -256) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/not= (wasm/i64-load (wasm/+ n 277) :memory data) 0N) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/not= (wasm/i64-load (wasm/+ n 285) :memory data) 0N) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/zero? cnt) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (_cc_deep w)
           (wasm/set! r (_cc_seal w n))
           (wasm/when r (wasm/return r)))
         ;; the entries lie within the block (a class-15 coalescing page reads no size: bounded by the node bound)
         (wasm/set! end (wasm/+ n (wasm/if (wasm/>=u asize 288) asize 65536)))
         ;; their order, first: every pair adjacent in the bucket strictly ascending
         (wasm/set! kv (wasm/+ n (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))
         (wasm/block od
           (wasm/loop ol
             (wasm/br-if od (wasm/>=u k cnt))
             (wasm/when (wasm/>u (wasm/+ kv 8) end) (wasm/return (wasm/global-get CANON_LAYOUT)))
             (wasm/set! klen (wasm/i32-load kv :memory data))
             (wasm/when (wasm/>u klen (wasm/- end (wasm/+ kv 8))) (wasm/return (wasm/global-get CANON_LAYOUT)))
             (wasm/set! vlen (wasm/i32-load (wasm/+ kv (wasm/+ 4 klen)) :memory data))
             (wasm/when (wasm/>u vlen (wasm/- end (wasm/+ kv (wasm/+ 8 klen)))) (wasm/return (wasm/global-get CANON_LAYOUT)))
             (wasm/when k
               (wasm/when (wasm/zero? (coll_key_before pk pl (wasm/+ kv 4) klen))
                 (wasm/return (wasm/global-get CANON_BUCKET_ORDER))))
             (wasm/set! pk (wasm/+ kv 4))
             (wasm/set! pl klen)
             (wasm/set! kv (wasm/+ kv (wasm/+ 8 (wasm/+ klen vlen))))
             (wasm/set! k (wasm/+ k 1))
             (wasm/br ol)))
         ;; then each key's hash, and each value
         (wasm/set! kv (wasm/+ n (wasm/global-get HAMTK_COLL_ENTRIES_OFF)))
         (wasm/set! k 0)
         (wasm/block hd
           (wasm/loop hl
             (wasm/br-if hd (wasm/>=u k cnt))
             (wasm/set! klen (wasm/i32-load kv :memory data))
             (wasm/set! vlen (wasm/i32-load (wasm/+ kv (wasm/+ 4 klen)) :memory data))
             (xxh3_128 (wasm/+ kv 4) klen (wasm/+ w (wasm/global-get CW_HASH)))
             (wasm/when (wasm/zero? (hashes_equal (wasm/+ w (wasm/global-get CW_HASH)) (wasm/+ n (wasm/global-get HAMTK_COLL_HASH_OFF))))
               (wasm/return (wasm/global-get CANON_KEY_HASH)))
             (wasm/when (wasm/= vlen (wasm/global-get EXTCID_CORE))
               (wasm/set! r (_cc_value w (wasm/+ kv (wasm/+ 8 klen)) k))
               (wasm/when r (wasm/return r)))
             (wasm/set! kv (wasm/+ kv (wasm/+ 8 (wasm/+ klen vlen))))
             (wasm/set! k (wasm/+ k 1))
             (wasm/br hl)))
         (wasm/when (wasm/>= shift 0)
           (wasm/when (wasm/zero? (_cc_pfx (wasm/+ n (wasm/global-get HAMTK_COLL_HASH_OFF))
                                           (wasm/if (wasm/>u shift 128) 128 shift) plo phi))
             (wasm/return (wasm/global-get CANON_PLACE))))
         (wasm/i32-store (wasm/+ w (wasm/global-get CW_COUNT))
                         (wasm/+ (wasm/i32-load (wasm/+ w (wasm/global-get CW_COUNT)) :memory data) cnt) :memory data)
         0))

     ;; _cc_node(w, n, shift, plo, phi) → the check of the HAMT node n at depth shift (-1: unknown — no placement) whose
     ;; path fixed the hash bits (plo, phi): a bucket by _cc_bucket; a bitmap node's reserved flags zero, its bitmaps
     ;; disjoint and not both empty, a bitmap node only at shift ≤ 125 (at 125 only the 3 bits left), its seal; each
     ;; inline entry within kv_total, its hash xxh3_128 of its key and where its slices lead, its value; kv_total
     ;; exactly the entries; each node bit a resident child (CANON_NIL_CHILD for an empty slot) whose slot carries its
     ;; image, a node, in the shape KR leaves (_cc_kr) and, deep, checked one level down
     (wasm/defn- _cc_node [w :- :i32 n :- :i32 shift :- :i32 plo :- :i64 phi :- :i64]
       (wasm/let [tag :- :i32 (wasm/i32-load8-u (wasm/+ n 256) :memory data)
               hdr :- :i32 (wasm/i32-load (wasm/+ n (wasm/global-get NODE_FLAGS_OFF)) :memory data)
               kvt :- :i32 0
               dbm :- :i32 0
               nbm :- :i32 0
               cc :- :i32 0
               dc :- :i32 0
               b :- :i32 0
               i :- :i32 0
               h :- :i32 0
               kv :- :i32 0
               end :- :i32 0
               klen :- :i32 0
               vlen :- :i32 0
               s :- :i32 0
               c :- :i32 0
               ct :- :i32 0
               cs :- :i32 -1
               clo :- :i64 0N
               chi :- :i64 0N
               r :- :i32 0]
         (wasm/when (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION)) (wasm/return (_cc_bucket w n shift plo phi)))
         (wasm/when (wasm/not= tag (wasm/global-get T_HAMT_NODE_BITMAP)) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/set! kvt (wasm/shr-u hdr 16))
         (wasm/set! dbm (read_data_bm n))
         (wasm/set! nbm (read_node_bm n))
         (wasm/set! cc (popcount32 nbm))
         (wasm/set! dc (popcount32 dbm))
         (wasm/when (wasm/bit-and hdr 65535) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/bit-and dbm nbm) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/zero? (wasm/bit-or dbm nbm)) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/>= shift 0)
           (wasm/when (wasm/> shift (wasm/global-get MAX_SHIFT)) (wasm/return (wasm/global-get CANON_PLACE)))
           (wasm/when (wasm/= shift (wasm/global-get MAX_SHIFT))
             (wasm/when (wasm/bit-and (wasm/bit-or dbm nbm) -256) (wasm/return (wasm/global-get CANON_PLACE)))))
         (wasm/when (_cc_deep w)
           (wasm/set! r (_cc_seal w n))
           (wasm/when r (wasm/return r)))
         ;; the inline entries, in bit order
         (wasm/set! kv (kv_start n cc dc))
         (wasm/set! end (wasm/+ kv kvt))
         (wasm/block ed
           (wasm/loop el
             (wasm/br-if ed (wasm/>=u b 32))
             (wasm/when (wasm/bit-and dbm (wasm/shl 1 b))
               (wasm/set! h (read_key_hash_off n cc i))
               (wasm/when (wasm/>u (wasm/+ kv 8) end) (wasm/return (wasm/global-get CANON_LAYOUT)))
               (wasm/set! klen (wasm/i32-load kv :memory data))
               (wasm/when (wasm/>u klen (wasm/- end (wasm/+ kv 8))) (wasm/return (wasm/global-get CANON_LAYOUT)))
               (wasm/set! vlen (wasm/i32-load (wasm/+ kv (wasm/+ 4 klen)) :memory data))
               (wasm/when (wasm/>u vlen (wasm/- end (wasm/+ kv (wasm/+ 8 klen)))) (wasm/return (wasm/global-get CANON_LAYOUT)))
               (xxh3_128 (wasm/+ kv 4) klen (wasm/+ w (wasm/global-get CW_HASH)))
               (wasm/when (wasm/zero? (hashes_equal (wasm/+ w (wasm/global-get CW_HASH)) h))
                 (wasm/return (wasm/global-get CANON_KEY_HASH)))
               (wasm/when (wasm/>= shift 0)
                 (wasm/when (wasm/not= (mask_hash h shift) b) (wasm/return (wasm/global-get CANON_PLACE)))
                 (wasm/when (wasm/zero? (_cc_pfx h shift plo phi)) (wasm/return (wasm/global-get CANON_PLACE))))
               (wasm/when (wasm/= vlen (wasm/global-get EXTCID_CORE))
                 (wasm/set! r (_cc_value w (wasm/+ kv (wasm/+ 8 klen)) (wasm/+ cc i)))
                 (wasm/when r (wasm/return r)))
               (wasm/set! kv (wasm/+ kv (wasm/+ 8 (wasm/+ klen vlen))))
               (wasm/set! i (wasm/+ i 1)))
             (wasm/set! b (wasm/+ b 1))
             (wasm/br el)))
         (wasm/when (wasm/not= kv end) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/i32-store (wasm/+ w (wasm/global-get CW_COUNT))
                         (wasm/+ (wasm/i32-load (wasm/+ w (wasm/global-get CW_COUNT)) :memory data) dc) :memory data)
         ;; the children, in bit order
         (wasm/set! b 0)
         (wasm/set! i 0)
         (wasm/block cd
           (wasm/loop cl
             (wasm/br-if cd (wasm/>=u b 32))
             (wasm/when (wasm/bit-and nbm (wasm/shl 1 b))
               (wasm/set! s (wasm/+ n (wasm/+ (wasm/global-get NODE_CHILDREN_OFF) (wasm/* i (wasm/global-get EXTCID_CORE)))))
               ;; a slot's FLAGS hold ACTIVE and the seal-equality bits only: anything else is no slot to resolve
               (wasm/when (wasm/bit-and (wasm/i32-load (wasm/+ s (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                        (wasm/bit-xor (wasm/global-get EXTCID_F_SLOT) -1))
                 (wasm/return (wasm/global-get CANON_LAYOUT)))
               (wasm/set! c (eve_slot_resolve s))
               (wasm/when (wasm/zero? c) (wasm/return (wasm/global-get CANON_NIL_CHILD)))
               (wasm/if (wasm/< c 0)
                 (wasm/do (wasm/set! r (_cc_missing w))
                          (wasm/when r (wasm/return r)))
                 (wasm/do
                   (wasm/set! r (_cc_slot w s c))
                   (wasm/when r (wasm/return r))
                   (wasm/set! ct (wasm/i32-load8-u (wasm/+ c 256) :memory data))
                   (wasm/when (wasm/zero? (wasm/bit-or (wasm/= ct (wasm/global-get T_HAMT_NODE_BITMAP))
                                                       (wasm/= ct (wasm/global-get T_HAMT_NODE_COLLISION))))
                     (wasm/return (wasm/global-get CANON_LAYOUT)))
                   (wasm/set! r (_cc_kr n cc dc kvt c))
                   (wasm/when r (wasm/return r))
                   (wasm/when (_cc_deep w)
                     ;; the child's path: this slice fixed at shift (a 128-bit or over the two words)
                     (wasm/set! cs -1)
                     (wasm/set! clo plo)
                     (wasm/set! chi phi)
                     (wasm/when (wasm/>= shift 0)
                       (wasm/set! cs (wasm/+ shift (wasm/global-get SHIFT_STEP)))
                       (wasm/when (wasm/<u shift 64)
                         (wasm/set! clo (wasm/bit-or plo (wasm/shl (wasm/i64-extend-i32-u b) (wasm/i64-extend-i32-u shift)))))
                       (wasm/when (wasm/>u (wasm/+ shift 5) 64)
                         (wasm/set! chi (wasm/bit-or phi (wasm/if (wasm/>=u shift 64)
                                                           (wasm/shl (wasm/i64-extend-i32-u b) (wasm/i64-extend-i32-u (wasm/- shift 64)))
                                                           (wasm/shr-u (wasm/i64-extend-i32-u b) (wasm/i64-extend-i32-u (wasm/- 64 shift))))))))
                     (wasm/set! r (_cc_node w c cs clo chi))
                     (wasm/when r (wasm/return r)))))
               (wasm/set! i (wasm/+ i 1)))
             (wasm/set! b (wasm/+ b 1))
             (wasm/br cl)))
         0))

     ;; _cc_map(w, r) → the check of the map root r: its CID and tag; its seal; an empty root a zero slot and count 0,
     ;; else a resident bitmap node (the root's own node: KR leaves it whatever the map is) carrying its image, its tree
     ;; checked from shift 0 and, when every block of it was here, the count its entries (CW_COUNT, saved and restored
     ;; around a nested map's)
     (wasm/defn- _cc_map [w r]
       (wasm/let [s :- :i32 (wasm/+ r (wasm/global-get ROOT_CHILD_OFF))
               c :- :i32 0
               x :- :i32 0
               cnt0 :- :i32 (wasm/i32-load (wasm/+ w (wasm/global-get CW_COUNT)) :memory data)
               part0 :- :i32 (wasm/i32-load (wasm/+ w (wasm/global-get CW_PARTIAL)) :memory data)]
         (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ r 256) :memory data) (wasm/global-get T_MAP))
           (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/not= (wasm/i64-load r :memory data) (wasm/global-get MAP_ROOT_CID_LO)) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/not= (wasm/i64-load (wasm/+ r 8) :memory data) (wasm/global-get MAP_ROOT_CID_HI)) (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (_cc_deep w)
           (wasm/set! x (_cc_seal w r))
           (wasm/when x (wasm/return x)))
         ;; a slot's FLAGS hold ACTIVE and the seal-equality bits only: anything else is no slot to resolve
         (wasm/when (wasm/bit-and (wasm/i32-load (wasm/+ s (wasm/global-get EXTCID_FLAGS_OFF)) :memory data)
                                  (wasm/bit-xor (wasm/global-get EXTCID_F_SLOT) -1))
           (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/set! c (eve_slot_resolve s))
         (wasm/when (wasm/zero? c)
           ;; the empty map: hm_create / hm_dissoc write the slot all zero (64 bytes), and the count 0
           (wasm/when (wasm/zero? (_cc_zero_slot s)) (wasm/return (wasm/global-get CANON_LAYOUT)))
           (wasm/when (wasm/i32-load (wasm/+ r (wasm/global-get ROOT_COUNT_OFF)) :memory data) (wasm/return (wasm/global-get CANON_COUNT)))
           (wasm/return 0))
         (wasm/when (wasm/< c 0) (wasm/return (_cc_missing w)))
         (wasm/set! x (_cc_slot w s c))
         (wasm/when x (wasm/return x))
         (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ c 256) :memory data) (wasm/global-get T_HAMT_NODE_BITMAP))
           (wasm/return (wasm/global-get CANON_LAYOUT)))
         (wasm/when (wasm/zero? (_cc_deep w)) (wasm/return 0))
         (wasm/i32-store (wasm/+ w (wasm/global-get CW_COUNT)) 0 :memory data)
         (wasm/i32-store (wasm/+ w (wasm/global-get CW_PARTIAL)) 0 :memory data)
         (wasm/set! x (_cc_node w c 0 0N 0N))
         (wasm/when (wasm/zero? x)
           (wasm/when (wasm/zero? (wasm/i32-load (wasm/+ w (wasm/global-get CW_PARTIAL)) :memory data))
             (wasm/when (wasm/not= (wasm/i32-load (wasm/+ w (wasm/global-get CW_COUNT)) :memory data)
                                   (wasm/i32-load (wasm/+ r (wasm/global-get ROOT_COUNT_OFF)) :memory data))
               (wasm/set! x (wasm/global-get CANON_COUNT)))))
         (wasm/i32-store (wasm/+ w (wasm/global-get CW_COUNT)) cnt0 :memory data)
         (wasm/i32-store (wasm/+ w (wasm/global-get CW_PARTIAL))
                         (wasm/bit-or part0 (wasm/i32-load (wasm/+ w (wasm/global-get CW_PARTIAL)) :memory data)) :memory data)
         x))

     ;; eve_check_canonical(b, mode) → 0, a reason code (above) or -1 (no work block): the tree at block b in canonical
     ;; form — a map root, a HAMT node or bucket (its own subtree, placement unknown), a vec root, a vec node (vec.vs
     ;; _vcc_*); any other block 0 (no rule here: a list, a value)
     (wasm/defn eve_check_canonical [b mode]
       (wasm/let [w :- :i32 (alloc_block 5)
               tag :- :i32 0
               r :- :i32 0]
         (wasm/when (wasm/< w 0) (wasm/return -1))
         (wasm/i32-store (wasm/+ w (wasm/global-get CW_COUNT)) 0 :memory data)
         (wasm/i32-store (wasm/+ w (wasm/global-get CW_PARTIAL)) 0 :memory data)
         (wasm/i32-store (wasm/+ w (wasm/global-get CW_MODE)) mode :memory data)
         (wasm/i32-store (wasm/+ w 12) 0 :memory data)
         (wasm/i32-store (wasm/+ w 16) 0 :memory data)
         (wasm/block done
           (wasm/when (wasm/zero? (_cc_headed b)) (wasm/br done))
           (wasm/set! tag (wasm/i32-load8-u (wasm/+ b 256) :memory data))
           (wasm/when (wasm/= tag (wasm/global-get T_MAP))
             (wasm/set! r (_cc_map w b))
             (wasm/br done))
           (wasm/when (wasm/bit-or (wasm/= tag (wasm/global-get T_HAMT_NODE_BITMAP))
                                   (wasm/= tag (wasm/global-get T_HAMT_NODE_COLLISION)))
             (wasm/set! r (_cc_node w b -1 0N 0N))
             (wasm/br done))
           (wasm/when (wasm/= tag (wasm/global-get T_VEC))
             (wasm/set! r (wasm/if (wasm/= (wasm/i64-load b :memory data) (wasm/global-get VEC_ROOT_CID_LO))
                            (_vcc_root w b)
                            (_vcc_node w b -1 0)))))
         (wasm/drop (free_block_off w))
         r))

     ;; hm_check_canonical(root) → eve_check_canonical over the map root, every block required here
     ;; (CANON_M_STRICT); CANON_LAYOUT for a block that is not a map root
     (wasm/defn hm_check_canonical [root]
       (wasm/when (wasm/zero? (_cc_headed root)) (wasm/return (wasm/global-get CANON_LAYOUT)))
       (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ root 256) :memory data) (wasm/global-get T_MAP))
         (wasm/return (wasm/global-get CANON_LAYOUT)))
       (eve_check_canonical root (wasm/global-get CANON_M_STRICT)))
   ])
