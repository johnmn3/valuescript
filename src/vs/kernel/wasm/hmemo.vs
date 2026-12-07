;; hmemo.vs — THE PER-THREAD HASH MEMO (model-migration Phase 3 P2, census V20; scope §14.1(5) EH1, §13 Q3).
;;
;; `hash` of a collection is the int32 fold of its wide hash (program_runtime.vs $hash_fold: an O(n) walk of the whole
;; value). Merkle Phase 3b cached that word IN the root — map @568/@572, vector @412/@416, list @336/@340 — written by
;; the first `hash` after the root was published: a mutable word on a value block (census V20). A value block has none
;; (scope §14.1(1)); the operator's ruling for caches on value blocks is "computed at construction where cheap, else
;; memoized per thread (EH1)" (§13.3). The fold is not cheap at construction — every persistent write would pay an O(n)
;; walk (MEASURED, D2-37 unit 2 /tmp/u2/b20.vs on pair 690665cd: the first `hash` of a 1,000-item vector 1.0 ms, map
;; 2.5 ms, list 1.64 s; the cached one 1.3 µs / 3.9 µs / 8 µs) — so it is memoized per thread here.
;;
;; THE KEY IS THE ROOT'S DIGEST (its own SHA-256 @EXTCID_SHA_OFF): a root's SHA is the pure identity of its content
;; (attest.vs invariant F; eve.vs seal_block, eager on every map, vector and list root), and `hash` is a function of
;; content, so an entry can never be stale and never needs invalidation (scope §13 Q3: "keyed by content ID, never
;; stale"). A root whose SHA is 32 zero bytes is not sealed yet (a pending vector seal, eve.vs THE PENDING VECTOR SEAL)
;; and is never memoized: its hash is folded each time. A live transient's header SHA is its source's, not its content's,
;; so the caller ($hash_raw) never asks for one (the same gate the root cache used: map flag bit 32 at +325; a vector
;; transient never reaches the arm; lists have no transient).
;;
;; CLAUDE.md rule 12's per-thread memo, all four conditions: (a) the table is named by a ThreadUnsafe_ global of this
;; instance — one instance per thread (rule 11) — and its address is never stored anywhere else, never published;
;; (b) it holds no value and is reachable from none: an entry is a digest's bytes and an int32, no pointer; (c) every
;; field is written by its builder before any read — the table's validity words when it is made (a builder initializing
;; its own fields, not a reused block zeroed), an entry's digest and word before its validity word; (d) it is this
;; thread's: a MANUAL-LIFETIME block (retire.vs rt_alloc_manual — no scope's toss frees it, no allocation log, no tally
;; walk, no free list knows it), made on the thread's first collection `hash` and kept for the instance's life. One
;; 3,072-B block per thread that hashes a collection.
;;
;; THE TABLE: 64 entries of 48 B, direct-mapped by the digest's first word (a uniform hash): [valid u32 @0][word u32 @4]
;; [SHA 32 B @8..39][pad @40..47]. A collision replaces the entry (a miss then folds again, as the first `hash` did).
;;
;; Spliced LAST into kernel.vs (after numtower.vs), so every existing function and global keeps its index.

(ns vs.kernel.wasm.hmemo {:vs/lang true})

(def body
  '[
     (wasm/global ThreadUnsafe_HMEMO_TAB {:mut :i32} 0)   ;; this thread's memo table, 0 = not made yet

     ;; _hmemo_tab() → this thread's table, made on first use (0: no block could be made — the caller folds)
     (wasm/defn- _hmemo_tab []
       (wasm/let [t :- :i32 (wasm/global-get ThreadUnsafe_HMEMO_TAB)
               i :- :i32 0]
         (wasm/when t (wasm/return t))
         (wasm/set! t (rt_alloc_manual (size_to_class 3072)))
         (wasm/when (wasm/<= t 0) (wasm/return 0))
         (wasm/block done
           (wasm/loop next
             (wasm/br-if done (wasm/>=u i 3072))
             (wasm/i32-store (wasm/+ t i) 0 :memory data)   ;; entry i/48's validity word: empty
             (wasm/set! i (wasm/+ i 48))
             (wasm/br next)))
         (wasm/global-set ThreadUnsafe_HMEMO_TAB t)
         t))

     ;; _hmemo_entry(b) → the entry of root b's digest in this thread's table, or 0 when b has no digest yet (a pending
     ;; seal: 32 zero bytes — its first 16 read zero) or the thread has no table
     (wasm/defn- _hmemo_entry [b]
       (wasm/let [s :- :i32 (wasm/+ b (wasm/global-get EXTCID_SHA_OFF))
               t :- :i32 0]
         (wasm/when (wasm/zero? (wasm/bit-or (wasm/i64-load s :memory data) (wasm/i64-load (wasm/+ s 8) :memory data)))
           (wasm/return 0))
         (wasm/set! t (_hmemo_tab))
         (wasm/when (wasm/zero? t) (wasm/return 0))
         (wasm/+ t (wasm/* (wasm/bit-and (wasm/i32-load s :memory data) 63) 48))))

     ;; _hmemo_same(e, s) → 1 when entry e holds the digest at s
     (wasm/defn- _hmemo_same [e s]
       (wasm/bit-and
         (wasm/bit-and (wasm/= (wasm/i64-load (wasm/+ e 8) :memory data) (wasm/i64-load s :memory data))
                       (wasm/= (wasm/i64-load (wasm/+ e 16) :memory data) (wasm/i64-load (wasm/+ s 8) :memory data)))
         (wasm/bit-and (wasm/= (wasm/i64-load (wasm/+ e 24) :memory data) (wasm/i64-load (wasm/+ s 16) :memory data))
                       (wasm/= (wasm/i64-load (wasm/+ e 32) :memory data) (wasm/i64-load (wasm/+ s 24) :memory data)))))

     ;; hmemo_has(b) → 1 when this thread memoized the hash word of root b's content (hmemo_word answers it), else 0
     ;; P5 (eve.vs THE PENDING COLLECTION SEAL): `hash` is a crossing — a pending root is sealed first (coll_seal_pending),
     ;; so the memo keys it by its digest as it did when every root was sealed at construction
     (wasm/defn hmemo_has [b]
       (wasm/let [e :- :i32 0]
         (coll_seal_pending b)
         (wasm/set! e (_hmemo_entry b))
         (wasm/when (wasm/zero? e) (wasm/return 0))
         (wasm/when (wasm/zero? (wasm/i32-load e :memory data)) (wasm/return 0))
         (_hmemo_same e (wasm/+ b (wasm/global-get EXTCID_SHA_OFF)))))

     ;; hmemo_word(b) → the memoized word of root b's content; only after hmemo_has(b) answered 1 on this thread
     (wasm/defn hmemo_word [b]
       (wasm/i32-load (wasm/+ (_hmemo_entry b) 4) :memory data))

     ;; hmemo_put(b, w) — the hash word w of root b's content memoized on this thread (nothing when b has no digest
     ;; yet): the entry's digest and word written, then its validity word
     (wasm/defn hmemo_put {:return :none} [b w]
       (wasm/let [e :- :i32 (_hmemo_entry b)]
         (wasm/when (wasm/zero? e) (wasm/return))
         (wasm/memory-copy (wasm/+ e 8) (wasm/+ b (wasm/global-get EXTCID_SHA_OFF)) (wasm/global-get EXTCID_SHA_SIZE)
                           :memory data)
         (wasm/i32-store (wasm/+ e 4) w :memory data)
         (wasm/i32-store e 1 :memory data)))
   ])
