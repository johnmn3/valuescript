;; lazy.vs — kernel chunked-seq carrier: the eager 32-wide chunk, its cursor and the chunked cons (below).
;;
;; The IR-thunk lazy node this file once carried (lazy_seq_create / lazy_realize, realized by one eval_ir call) went
;; with the kernel interpreter (model-migration P0, lane claude/mm-p0-interp-retire): nothing but eval.vs made or
;; realized one. What stays is what runtime.wasm imports (lazy_kind, lazy_chunk_data_create / _set, lazy_chunk_create,
;; chunked_cons_create) and the readers over those blocks.
;;
;; Reference: aegis/docs/extcid-v3/FORMAT.md (64-B slots, EXTCID_CORE),
;;            CLAUDE.md §11 (auto-par thread-safety),
;;            CLAUDE.md §12 (eve memory model — no scrub/arena/scratch).
;;
;; Convention note: this module follows atom.vs's COMPACT header (16-byte type_cid at off 0; LAZY_KIND in its low
;; 4 B, bytes 4..15 zero — no full CID, the same way atom.vs has no ATOM_CID), not the collection tier's 256-byte own
;; header (vec.vs / list.vs / hamt.vs).

(ns vs.kernel.wasm.lazy {:vs/lang true})

(def body
  '[
     (wasm/global LAZY_KIND_CHUNK_DATA  2)
     (wasm/global LAZY_KIND_CHUNK       3)
     (wasm/global LAZY_KIND_CC          4)

     ;; ---- LAZY node field offsets ----
     (wasm/global LAZY_KIND_OFF         0)

     (wasm/global LAZY_VAL_PAYLOAD_OFF  16)

     ;; ============================================================
     ;; lazy_stage_local(slot_off, block_off) — the slot referencing block_off: eve.vs slot_store writes all 64 bytes
     ;; (page-CID, INNER_OFFSET, VERSION 3, FLAGS, the child's image) and nothing past them.
     ;; ============================================================
     (wasm/defn- lazy_stage_local {:return :none} [slot_off block_off]
       (slot_store slot_off block_off))

     ;; lazy_deref_local(slot_off) → block_off. Reads INNER_OFFSET.
     ;; Returns 0 for an inactive (all-zero, FLAGS=0) slot.
     (wasm/defn- lazy_deref_local [slot_off]
       (wasm/when (wasm/zero? (wasm/i32-load
                          (wasm/+ slot_off (wasm/global-get EXTCID_FLAGS_OFF))
                          :memory data))
         (wasm/return 0))
       (eve_slot_child slot_off))   ;; L14 C6: through the slot's page CID

     ;; lazy_kind(block) → i32. Reads the kind discriminant. A host
     ;; dispatcher dispatches first/rest on this.
     (wasm/defn lazy_kind [block]
       (wasm/i32-load (wasm/+ block (wasm/global-get LAZY_KIND_OFF)) :memory data))

     ;; ============================================================
     ;; CHUNKED variant (32-wide) — the ChunkedCons fast path.
     ;;
     ;; Unlike the lazy node, a chunk is EAGER: its 32 value slots are
     ;; filled by the producer before any reader sees it, and it is
     ;; immutable thereafter. So chunks need no realize-once CAS — the
     ;; only laziness (and the only place the CAS matters) is the tail
     ;; `more`, which is an ordinary lazy node. This mirrors the host
     ;; ChunkedCons: an eager ArrayChunk + a lazy `_more`.
     ;;
     ;; Three block shapes:
     ;;
     ;;   chunk-data (class 11 = 2,112 B, 32 × 64-B value slots: 24 + 32·64 = 2,072 B):
     ;;     off 0..3      LAZY_KIND = CHUNK_DATA
     ;;     off 24..      32 slots, slot i at +24 + i·EXTCID_CORE
     ;;
     ;;   chunk cursor (class 5 = 128 B; 88 used): a window {off,count} over a chunk-data
     ;;     off 0..3      LAZY_KIND = CHUNK
     ;;     off 16..19    chunk_off   (start index; drop_first bumps it)
     ;;     off 20..23    chunk_count (total elements in the data block)
     ;;     off 24..87    data slot   (→ chunk-data)
     ;;
     ;;   chunked-cons (class 6 = 288 B; 152 used):
     ;;     off 0..3      LAZY_KIND = CC
     ;;     off 24..87    chunk slot  (→ chunk cursor)
     ;;     off 88..151   more slot   (→ tail lazy node,
     ;;                                 or FLAGS=0 ⇒ nil tail)
     ;; ============================================================
     (wasm/global LAZY_CHUNK_WIDTH       32)
     (wasm/global LAZY_CHUNK_DATA_OFF    24)    ;; first value slot
     (wasm/global LAZY_CHUNK_DATA_CLASS  11)    ;; 2112-B class (2072 used: 24 + 32 × EXTCID_CORE)

     (wasm/global LAZY_CHUNK_CLASS       5)     ;; 128-B class (88 used)
     (wasm/global LAZY_CHUNK_OFF_OFF     16)
     (wasm/global LAZY_CHUNK_COUNT_OFF   20)
     (wasm/global LAZY_CHUNK_DATAEXT_OFF 24)

     (wasm/global LAZY_CC_CLASS          6)     ;; 288-B class (152 used)
     (wasm/global LAZY_CC_CHUNK_OFF      24)
     (wasm/global LAZY_CC_MORE_OFF       88)    ;; LAZY_CC_CHUNK_OFF + EXTCID_CORE

     ;; lazy_chunk_data_create() → data_off. A 32-wide value-slot block.
     ;; Slots are left as-is (stale); the producer must set every slot
     ;; it intends to read via lazy_chunk_data_set (CLAUDE.md §12 — the
     ;; builder owns full init; readers bound by chunk_count never touch
     ;; an unset slot).
     (wasm/defn lazy_chunk_data_create []
       (wasm/let [d :- :i32 (alloc_block (wasm/global-get LAZY_CHUNK_DATA_CLASS))]
         (wasm/when (wasm/< d 0) (wasm/return d))
         (wasm/i32-store (wasm/+ d (wasm/global-get LAZY_KIND_OFF))
                      (wasm/global-get LAZY_KIND_CHUNK_DATA) :memory data)
         d))

     ;; lazy_chunk_data_set(data_off, i, value_block_off) → 0/-1.
     ;; Stage value_block_off into slot i (0 ≤ i < 32).
     (wasm/defn lazy_chunk_data_set [data_off i value_block_off]
       (wasm/when (wasm/>=u i (wasm/global-get LAZY_CHUNK_WIDTH)) (wasm/return -1))
       (lazy_stage_local
         (wasm/+ data_off (wasm/+ (wasm/global-get LAZY_CHUNK_DATA_OFF)
                            (wasm/* i (wasm/global-get EXTCID_CORE))))
         value_block_off)
       0)

     ;; lazy_chunk_create(data_off, start, count) → chunk_off.
     (wasm/defn lazy_chunk_create [data_off start count]
       (wasm/let [c :- :i32 (alloc_block (wasm/global-get LAZY_CHUNK_CLASS))]
         (wasm/when (wasm/< c 0) (wasm/return c))
         (wasm/i32-store (wasm/+ c (wasm/global-get LAZY_KIND_OFF))
                      (wasm/global-get LAZY_KIND_CHUNK) :memory data)
         (wasm/i32-store (wasm/+ c (wasm/global-get LAZY_CHUNK_OFF_OFF)) start
                      :memory data)
         (wasm/i32-store (wasm/+ c (wasm/global-get LAZY_CHUNK_COUNT_OFF)) count
                      :memory data)
         (lazy_stage_local (wasm/+ c (wasm/global-get LAZY_CHUNK_DATAEXT_OFF))
                           data_off)
         c))

     ;; lazy_chunk_count(chunk_off) → remaining elements (count - start).
     (wasm/defn lazy_chunk_count [chunk_off]
       (wasm/- (wasm/i32-load (wasm/+ chunk_off (wasm/global-get LAZY_CHUNK_COUNT_OFF))
                        :memory data)
            (wasm/i32-load (wasm/+ chunk_off (wasm/global-get LAZY_CHUNK_OFF_OFF))
                        :memory data)))

     ;; lazy_chunk_nth_off(chunk_off, i) → value_block_off (0 if oob).
     ;; Index relative to the cursor start (like ArrayChunk.nth).
     (wasm/defn lazy_chunk_nth_off [chunk_off i]
       (wasm/let [start :- :i32 (wasm/i32-load
                               (wasm/+ chunk_off
                                    (wasm/global-get LAZY_CHUNK_OFF_OFF))
                               :memory data)
               count :- :i32 (wasm/i32-load
                               (wasm/+ chunk_off
                                    (wasm/global-get LAZY_CHUNK_COUNT_OFF))
                               :memory data)
               abs   :- :i32 (wasm/+ start i)
               data_block :- :i32 0]
         (wasm/when (wasm/>=u abs count) (wasm/return 0))
         (wasm/set! data_block
           (lazy_deref_local
             (wasm/+ chunk_off (wasm/global-get LAZY_CHUNK_DATAEXT_OFF))))
         (wasm/when (wasm/zero? data_block) (wasm/return 0))
         (lazy_deref_local
           (wasm/+ data_block
                (wasm/+ (wasm/global-get LAZY_CHUNK_DATA_OFF)
                     (wasm/* abs (wasm/global-get EXTCID_CORE)))))))

     ;; lazy_chunk_drop_first(chunk_off) → chunk_off' (start+1, shared
     ;; data). O(1) structural share — no element copy. Returns 0 if
     ;; the chunk is already empty.
     (wasm/defn lazy_chunk_drop_first [chunk_off]
       (wasm/let [start :- :i32 (wasm/i32-load
                               (wasm/+ chunk_off
                                    (wasm/global-get LAZY_CHUNK_OFF_OFF))
                               :memory data)
               count :- :i32 (wasm/i32-load
                               (wasm/+ chunk_off
                                    (wasm/global-get LAZY_CHUNK_COUNT_OFF))
                               :memory data)
               data_block :- :i32 0]
         (wasm/when (wasm/>=u start count) (wasm/return 0))
         (wasm/set! data_block
           (lazy_deref_local
             (wasm/+ chunk_off (wasm/global-get LAZY_CHUNK_DATAEXT_OFF))))
         (lazy_chunk_create data_block (wasm/+ start 1) count)))

     ;; chunked_cons_create(chunk_off, more_node_off) → cc_off.
     ;; more_node_off = 0 ⇒ nil tail (more_extcid stays inactive).
     (wasm/defn chunked_cons_create [chunk_off more_node_off]
       (wasm/let [cc :- :i32 (alloc_block (wasm/global-get LAZY_CC_CLASS))]
         (wasm/when (wasm/< cc 0) (wasm/return cc))
         (wasm/i32-store (wasm/+ cc (wasm/global-get LAZY_KIND_OFF))
                      (wasm/global-get LAZY_KIND_CC) :memory data)
         (lazy_stage_local (wasm/+ cc (wasm/global-get LAZY_CC_CHUNK_OFF))
                           chunk_off)
         ;; more: the slot staged when there is a tail, else written all zero (FLAGS=0 ⇒ nil) — written once, whole.
         (wasm/if more_node_off
           (lazy_stage_local (wasm/+ cc (wasm/global-get LAZY_CC_MORE_OFF))
                             more_node_off)
           (wasm/memory-fill (wasm/+ cc (wasm/global-get LAZY_CC_MORE_OFF)) 0
                          (wasm/global-get EXTCID_CORE) :memory data))
         cc))

     ;; chunked_cons_chunk_off(cc_off) → chunk cursor offset.
     (wasm/defn chunked_cons_chunk_off [cc_off]
       (lazy_deref_local (wasm/+ cc_off (wasm/global-get LAZY_CC_CHUNK_OFF))))

     ;; chunked_cons_more_off(cc_off) → tail lazy node (0 = nil tail).
     (wasm/defn chunked_cons_more_off [cc_off]
       (lazy_deref_local (wasm/+ cc_off (wasm/global-get LAZY_CC_MORE_OFF))))

     ;; chunked_cons_first(cc_off, out_off) → bytes (or -1).
     ;; Head = element 0 of the chunk cursor.
     (wasm/defn chunked_cons_first [cc_off out_off]
       (wasm/let [chunk :- :i32 (chunked_cons_chunk_off cc_off)
               vblk  :- :i32 0
               src   :- :i32 0
               sz    :- :i32 0]
         (wasm/when (wasm/zero? chunk) (wasm/return -1))
         (wasm/set! vblk (lazy_chunk_nth_off chunk 0))
         (wasm/when (wasm/zero? vblk) (wasm/return -1))
         (wasm/set! src (wasm/+ vblk (wasm/global-get LAZY_VAL_PAYLOAD_OFF)))
         (wasm/set! sz (serial_sizeof_at src))
         (wasm/when (wasm/< sz 0) (wasm/return -1))
         (wasm/memory-copy out_off src sz :memory data)
         sz))

     ;; chunked_cons_rest(cc_off) → off
     ;;   - chunk has >1 element remaining → a new chunked-cons over
     ;;     (drop_first chunk, same more). Returns its cc_off.
     ;;   - chunk down to its last element → the `more` tail (0 = nil).
     ;; Mirrors the host chunk-rest: stay in the chunk until it drains, then
     ;; hand off to `_more`.
     (wasm/defn chunked_cons_rest [cc_off]
       (wasm/let [chunk :- :i32 (chunked_cons_chunk_off cc_off)
               more  :- :i32 (chunked_cons_more_off cc_off)
               dropped :- :i32 0]
         (wasm/when (wasm/zero? chunk) (wasm/return more))
         (wasm/when (wasm/<= (lazy_chunk_count chunk) 1) (wasm/return more))
         (wasm/set! dropped (lazy_chunk_drop_first chunk))
         (wasm/when (wasm/< dropped 0) (wasm/return more))
         (chunked_cons_create dropped more)))
   ])
