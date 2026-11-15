;; sarr.vs — the slab-array genus in the kernel (K-6 of the 2026-09-03
;; pivot, step A): eve slab_array.js's contiguous mixed-value array with an
;; offset table (O(1) indexed access to variable-size serialized elements,
;; amortized O(1) push, 2× growth). Layout after the kernel block header
;; (+0..255 ExtCID, +256 tag T_SARR 0x1C):
;;   +257 count:i32 · +261 capacity:i32 · +265 data_off:i32 (relative to
;;   +257, eve's byte 0) · +269 data_used:i32 · +273 data_cap:i32 ·
;;   +277 owner:i32 (creating thread id, 0 = unclaimed; P1-8) ·
;;   +281 offset table: capacity × i32 (byte offset into the data region)
;;   · data region: packed serialized elements.
;; P1-8: every mutating op (sarr_push/pop/set/grow) traps (unreachable)
;; when the sarr's owner != this instance's thread id
;; (SARR_CURRENT_THREAD_ID, a per-instance mutable wasm global, 0 =
;; main); sarr_create stamps the creating thread.
;; Elements are opaque byte strings (the .vs wrapper serializes / decodes,
;; as eve's serializeValue does). In-place push when both the slot table
;; and the data region have room; otherwise sarr_grow mints a 2× block
;; (the caller re-points its handle — eve's Proxy target swap).
;; Rule 12: every header field is written on mint; the data region beyond
;; data_used is never read.

(ns vs.kernel.wasm.sarr {:vs/lang true})

(def body
  '[
     (wasm/global T_SARR        0x1C)
     (wasm/global SA_COUNT      257)
     (wasm/global SA_CAP        261)
     (wasm/global SA_DATA_OFF   265)
     (wasm/global SA_DATA_USED  269)
     (wasm/global SA_DATA_CAP   273)
     (wasm/global SA_OWNER      277)   ;; creating thread id (0 = unclaimed); P1-8 owner stamp
     (wasm/global SA_TABLE      281)
     (wasm/global SA_HDR         24)   ;; 20 + the 4-B owner field (P1-8)

     ;; ── per-instance current-thread-id (P1-8 owner guard) ─────────────
     ;; wasm globals are per instance = per thread (ks.vs KS_ON_G
     ;; precedent). 0 = main / unset: single-threaded runs keep owner
     ;; 0 == current 0 and behave exactly as before. The threading host
     ;; sets each worker instance's copy via sarr_set_current_thread_id
     ;; (worker ids must be >= 1).
     (wasm/global SARR_CURRENT_THREAD_ID {:mut :i32} 0)

     ;; sarr_set_current_thread_id(tid) -> tid: publish this instance's
     ;; thread id (the threading host calls it once per worker instance).
     (wasm/defn sarr_set_current_thread_id {:export true :return :i32} [tid]
       (wasm/global-set SARR_CURRENT_THREAD_ID tid)
       tid)

     ;; sarr_guard_owner(s) -- the P1-8 owner guard: trap (unreachable)
     ;; unless this instance's thread owns the sarr.
     (wasm/defn- sarr_guard_owner {:return :none} [s]
       (wasm/when (wasm/not= (wasm/i32-load (wasm/+ s (wasm/global-get SA_OWNER)) :memory data)
                             (wasm/global-get SARR_CURRENT_THREAD_ID))
         (wasm/unreachable)))

     (wasm/defn- sa_i32 [s off] (wasm/i32-load (wasm/+ s off) :memory data))
     (wasm/defn sarr_count [s] (sa_i32 s (wasm/global-get SA_COUNT)))
     (wasm/defn sarr_capacity [s] (sa_i32 s (wasm/global-get SA_CAP)))
     (wasm/defn- sa_data_base [s] (wasm/+ s (wasm/+ (wasm/global-get SA_TABLE) (wasm/* (sarr_capacity s) 4))))
     (wasm/defn sarr_is [s] (wasm/if (wasm/= (wasm/i32-load8-u (wasm/+ s 256) :memory data) (wasm/global-get T_SARR)) 1 0))

     ;; sarr_create(capacity, data_cap) → s (empty)
     (wasm/defn sarr_create [capacity data_cap]
       (wasm/let [total :- :i32 (wasm/+ (wasm/global-get SA_TABLE) (wasm/+ (wasm/* capacity 4) data_cap))
               blk :- :i32 (alloc_block (size_to_class total))]
         (wasm/when (wasm/< blk 0) (wasm/return blk))
         (init_block_extcid blk)
         (write_block_type_tag blk (wasm/global-get T_SARR))
         (wasm/i32-store (wasm/+ blk (wasm/global-get SA_COUNT)) 0 :memory data)
         (wasm/i32-store (wasm/+ blk (wasm/global-get SA_CAP)) capacity :memory data)
         (wasm/i32-store (wasm/+ blk (wasm/global-get SA_DATA_OFF)) (wasm/+ (wasm/global-get SA_HDR) (wasm/* capacity 4)) :memory data)
         (wasm/i32-store (wasm/+ blk (wasm/global-get SA_DATA_USED)) 0 :memory data)
         (wasm/i32-store (wasm/+ blk (wasm/global-get SA_DATA_CAP)) data_cap :memory data)
         (wasm/i32-store (wasm/+ blk (wasm/global-get SA_OWNER)) (wasm/global-get SARR_CURRENT_THREAD_ID) :memory data)
         blk))

     ;; element i: offset (absolute) and length
     (wasm/defn sarr_nth_off [s i]
       (wasm/+ (sa_data_base s) (wasm/i32-load (wasm/+ s (wasm/+ (wasm/global-get SA_TABLE) (wasm/* i 4))) :memory data)))
     (wasm/defn sarr_nth_len [s i]
       (wasm/let [cnt :- :i32 (sarr_count s)
               start :- :i32 (wasm/i32-load (wasm/+ s (wasm/+ (wasm/global-get SA_TABLE) (wasm/* i 4))) :memory data)]
         (wasm/if (wasm/<u (wasm/+ i 1) cnt)
           (wasm/- (wasm/i32-load (wasm/+ s (wasm/+ (wasm/global-get SA_TABLE) (wasm/* (wasm/+ i 1) 4))) :memory data) start)
           (wasm/- (sa_i32 s (wasm/global-get SA_DATA_USED)) start))))

     ;; sarr_grow(s, min_cap, min_data) → s' with ≥ the requested room (2× of
     ;; the current, at least the minimums); elements copied packed.
     (wasm/defn sarr_grow [s min_cap min_data]
       (sarr_guard_owner s)
       (wasm/let [cnt :- :i32 (sarr_count s)
               cap :- :i32 (wasm/* (sarr_capacity s) 2)
               used :- :i32 (sa_i32 s (wasm/global-get SA_DATA_USED))
               dcap :- :i32 (wasm/* (sa_i32 s (wasm/global-get SA_DATA_CAP)) 2)
               n :- :i32 0]
         (wasm/when (wasm/<u cap min_cap) (wasm/set! cap min_cap))
         (wasm/when (wasm/<u dcap min_data) (wasm/set! dcap min_data))
         (wasm/set! n (sarr_create cap dcap))
         (wasm/when (wasm/< n 0) (wasm/return n))
         (wasm/memory-copy (wasm/+ n (wasm/global-get SA_TABLE)) (wasm/+ s (wasm/global-get SA_TABLE)) (wasm/* cnt 4) :memory data)
         (wasm/memory-copy (sa_data_base n) (sa_data_base s) used :memory data)
         (wasm/i32-store (wasm/+ n (wasm/global-get SA_COUNT)) cnt :memory data)
         (wasm/i32-store (wasm/+ n (wasm/global-get SA_DATA_USED)) used :memory data)
         n))

     ;; sarr_push(s, elem_off, elem_len) → s (in place) or s' (grown). The
     ;; caller compares the result with s to learn whether its handle moved.
     (wasm/defn sarr_push [s elem_off elem_len]
       (sarr_guard_owner s)
       (wasm/let [cnt :- :i32 (sarr_count s)
               used :- :i32 (sa_i32 s (wasm/global-get SA_DATA_USED))
               t :- :i32 s]
         (wasm/when (wasm/bit-or (wasm/>=u cnt (sarr_capacity s))
                           (wasm/>u (wasm/+ used elem_len) (sa_i32 s (wasm/global-get SA_DATA_CAP))))
           (wasm/set! t (sarr_grow s (wasm/+ cnt 1) (wasm/+ used elem_len)))
           (wasm/when (wasm/< t 0) (wasm/return t)))
         (wasm/i32-store (wasm/+ t (wasm/+ (wasm/global-get SA_TABLE) (wasm/* cnt 4))) used :memory data)
         (wasm/memory-copy (wasm/+ (sa_data_base t) used) elem_off elem_len :memory data)
         (wasm/i32-store (wasm/+ t (wasm/global-get SA_DATA_USED)) (wasm/+ used elem_len) :memory data)
         (wasm/i32-store (wasm/+ t (wasm/global-get SA_COUNT)) (wasm/+ cnt 1) :memory data)
         t))

     ;; sarr_pop(s) → s, in place (count−1; the data region shrinks to the
     ;; popped element's start). -1 on empty.
     (wasm/defn sarr_pop [s]
       (sarr_guard_owner s)
       (wasm/let [cnt :- :i32 (sarr_count s)]
         (wasm/when (wasm/zero? cnt) (wasm/return -1))
         (wasm/i32-store (wasm/+ s (wasm/global-get SA_DATA_USED))
                      (wasm/i32-load (wasm/+ s (wasm/+ (wasm/global-get SA_TABLE) (wasm/* (wasm/- cnt 1) 4))) :memory data) :memory data)
         (wasm/i32-store (wasm/+ s (wasm/global-get SA_COUNT)) (wasm/- cnt 1) :memory data)
         s))

     ;; sarr_set(s, i, elem_off, elem_len) → s': a rebuilt copy with element
     ;; i replaced (eve's "other mutators always rebuild").
     (wasm/defn sarr_set [s i elem_off elem_len]
       (sarr_guard_owner s)
       (wasm/let [cnt :- :i32 (sarr_count s)
               used :- :i32 (sa_i32 s (wasm/global-get SA_DATA_USED))
               old_len :- :i32 (sarr_nth_len s i)
               new_used :- :i32 (wasm/+ (wasm/- used old_len) elem_len)
               n :- :i32 0
               j :- :i32 0
               pos :- :i32 0
               len :- :i32 0]
         (wasm/when (wasm/>=u i cnt) (wasm/return -1))
         (wasm/set! n (sarr_create (sarr_capacity s) (wasm/if (wasm/>u new_used (sa_i32 s (wasm/global-get SA_DATA_CAP))) (wasm/* new_used 2) (sa_i32 s (wasm/global-get SA_DATA_CAP)))))
         (wasm/when (wasm/< n 0) (wasm/return n))
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u j cnt))
             (wasm/i32-store (wasm/+ n (wasm/+ (wasm/global-get SA_TABLE) (wasm/* j 4))) pos :memory data)
             (wasm/if (wasm/= j i)
               (wasm/do (wasm/memory-copy (wasm/+ (sa_data_base n) pos) elem_off elem_len :memory data)
                     (wasm/set! pos (wasm/+ pos elem_len)))
               (wasm/do (wasm/set! len (sarr_nth_len s j))
                     (wasm/memory-copy (wasm/+ (sa_data_base n) pos) (sarr_nth_off s j) len :memory data)
                     (wasm/set! pos (wasm/+ pos len))))
             (wasm/set! j (wasm/+ j 1))
             (wasm/br nxt)))
         (wasm/i32-store (wasm/+ n (wasm/global-get SA_COUNT)) cnt :memory data)
         (wasm/i32-store (wasm/+ n (wasm/global-get SA_DATA_USED)) pos :memory data)
         n))
   ])
