;; ks.vs — the K1 in-kernel keystream shim: ciphertext in RAM.
;;
;; Under the transpiler's `{:keystream? true}` build option every plain
;; load/store/copy/fill on the `data` memory is emitted as a call into this
;; module (transpile.vs `emit :mem-load / :mem-store / :memory-copy /
;; :memory-fill`). Each shim classifies the ADDRESS and either passes the
;; bytes through raw or XORs them with the AES-256-CTR keystream that eve's
;; `sioRead*/sioWrite*` compute for the same bytes (crypto.js
;; `keystreamRangeByCID`: key = GAK, IV = pageCID[0..11] ‖ be32(epoch ^
;; chunk<<8), epoch 0 for every kernel region — kernel_slab.js
;; `_getOrCreateRegion` pins `entry.epoch = 0`). So a kernel-written block is
;; readable by the eve side and vice versa with no translation, which is what
;; retires the F4 fence at its cause.
;;
;; ADDRESS CLASSES (P24-26 ledger, 2026-09-03 K1 design entry):
;;   (a) ptr < HEADER_SIZE                       → raw (kernel header band)
;;   (b) region header lacks PAGE_MAGIC          → raw (claimed region: retire
;;                                                 ring, S-box, this cache)
;;   (c) inner < DATA_OFF (PHV2 +40)             → raw (page header + bitmap +
;;                                                 inline RQ2 queue)
;;   (d) otherwise                               → block bytes: keystream
;; Atomics are never lowered. An atomic word in class (a)–(c) is raw; an atomic word INSIDE a class-(d)
;; span (a wrapper's CAS word, a cache's publish word) goes through ks_atomic_load32/store32/cas32 or the
;; i64 ops below, which translate the domain — a raw atomic there reads ciphertext after ks_migrate (the
;; ks_enable WALL, U5.1 2026-10-30: program_runtime.vs's box-table words, read raw, trapped the flip).
;;
;; RUNTIME SWITCH: header slot KS_ENABLED_OFF (480). 0 → every shim is a raw
;; passthrough (K2 / off posture on the same binary); `ks_enable [gak_off]`
;; expands the key into a claimed region (slot 484), claims the chunk cache
;; (slot 488), zeroes its tags and sets the flag. A plaintext build (option
;; off) never emits these calls at all and carries zero tax.
;;
;; CHUNK CACHE: one claimed 1 MB region. Slot 0's 8 KB holds 127 i32 tags
;; (+0..508) and 127 per-slot 48-byte AES scratch areas (+1024..7120);
;; slots 1..127 hold one 8 KB keystream chunk each, direct-mapped on
;; (regionIdx*131 + chunkIdx) mod 127. A slot is a seqlock: tag == key means
;; valid; WIP (-1) means a filler owns it; a reader re-checks the tag after
;; reading its byte and retries on change. Fills are idempotent (the
;; keystream is a pure function of (cid, chunk)), so a duplicate fill by a
;; racing thread is harmless; per-slot scratch keeps concurrent fills of
;; DIFFERENT slots from clobbering each other.
;;
;; Every defn here carries {:raw-memory true}: the shim's own loads and
;; stores are emitted RAW even in a keystream build — it cannot call itself.
;; aes.vs is raw-memory too (its buffers are class (b)/(c) by contract).
;;
;; Exports: ks_enable [gak_off] → 1 | -1 · ks_disable [] → 1 · ks_enabled []
;; · ks_class [ptr] → 0/1 · ks_load8/16/32/64 · ks_load_f64 · ks_load_f32 · ks_store8/16/32/64
;; · ks_store_f64 · ks_store_f32 · ks_copy [dst src len] · ks_fill [dst byte len].

(ns vs.kernel.wasm.ks {:vs/lang true})

(def body
  '[
     ;; ── header slots (band 452..511; 456/460 alloc, 464..472 retire, 476 aes) ──
     (wasm/global KS_ENABLED_OFF      480)
     (wasm/global KS_RK_BASE_OFF      484)
     (wasm/global KS_CACHE_BASE_OFF   488)
     (wasm/global KS_DATA_KEYED_OFF   528)
     ;; ── layout mirrors alloc.vs ── (the region counter is alloc.vs's own REGION_CTR_OFF, header-map row 0: every
     ;; assembly of this body carries alloc.vs — kernel.vs, ks_module.vs — and a region-0 cell has ONE name)
     (wasm/global KS_PHV2_OWNER        44)
     (wasm/global KS_ADOPTED_OWNER 2147483646)
     (wasm/global KS_HEADER_SIZE    65536)
     (wasm/global KS_REGION_SHIFT      20)     ;; 1 MB regions
     (wasm/global KS_REGION_MASK  1048575)
     (wasm/global KS_PAGE_MAGIC 1346455365)    ;; 'PAGE' LE (alloc.vs PAGE_MAGIC)
     (wasm/global KS_PHV2_CID           4)
     (wasm/global KS_PHV2_DATA_OFF     40)
     ;; ── cache geometry ──
     (wasm/global KS_CHUNK_SHIFT       13)     ;; 8192-byte chunks (crypto.js)
     (wasm/global KS_CHUNK_MASK      8191)
     (wasm/global KS_SLOTS            127)
     (wasm/global KS_SCRATCH_BASE    1024)
     (wasm/global KS_SCRATCH_STRIDE    48)
     (wasm/global KS_TAG_WIP           -1)
     ;; ── per-INSTANCE mirrors (wasm globals are per instance = per thread; the
     ;; memory is shared). The enable flag lives in header slot 480 for every
     ;; thread; each instance mirrors it into KS_ON_G so the flag-off fast path
     ;; is `global.get` + branch instead of an atomic load. ks_enable/ks_disable
     ;; set the mirror for the calling instance; every OTHER instance must call
     ;; ks_sync after attaching (core_surface wires it) — until it does, that
     ;; instance runs passthrough, which is only sound before it touches a block.
     (wasm/global KS_ON_G          {:mut :i32} 0)
     ;; one-entry classification cache: the last page region seen by this
     ;; instance — its base, its DATA_OFF, and whether its header is a page
     (wasm/global KS_LAST_BASE_G   {:mut :i32} -1)
     (wasm/global KS_LAST_DOFF_G   {:mut :i32} 0)

     (wasm/defn ks_enabled {:export true :raw-memory true} []
       (wasm/atomic-load :i32 (wasm/global-get KS_ENABLED_OFF)))

     ;; mirror the shared flag into this instance's global (call after attach)
     (wasm/defn ks_sync {:export true :raw-memory true} []
       (wasm/global-set KS_ON_G (wasm/atomic-load :i32 (wasm/global-get KS_ENABLED_OFF)))
       (wasm/global-get KS_ON_G))

     ;; claim-once + CAS-publish (retire.vs rt_ring_base pattern)
     (wasm/defn- ks_publish_region {:raw-memory true} [slot_off]
       (wasm/let [base :- :i32 (wasm/atomic-load :i32 slot_off)
               prev :- :i32 0]
         (wasm/when (wasm/not= base 0) (wasm/return base))
         (wasm/set! base (claim_low 1))
         (wasm/when (wasm/< base 0) (wasm/return -1))
         (wasm/set! prev (wasm/atomic-rmw-cas :i32 slot_off 0 base))
         (wasm/if (wasm/= prev 0) base prev)))

     ;; ── migration: XOR every installed page region's class-(d) span with
     ;; that page's own keystream, in place, RAW. XOR is symmetric: the same
     ;; walk encrypts plaintext (a fresh enable) and decrypts ciphertext
     ;; (disable, and the first half of a re-key). The walk borrows the
     ;; cache region's last chunk slot (idx KS_SLOTS-1) as its generation
     ;; buffer + scratch: the cache serves nothing while a migration runs —
     ;; enable publishes the flag only after the walk, disable drops it
     ;; only after — under the quiescence contract ks_sync documents
     ;; (enable/disable happen where no instance is mid-block: boot step
     ;; 0.5, the mesh main before spawn, a single-threaded program).
     ;; Skips: regions without PAGE_MAGIC (claimed regions — the key ring,
     ;; this cache, the RK region, the retire ring — are plaintext by
     ;; design), adopted pages (PHV2_OWNER == KS_ADOPTED_OWNER: their bytes
     ;; belong to another slab's key domain, eve.vs PT_ADOPTED_OWNER), and
     ;; a DATA_OFF outside [40, 1 MB) (not a page shape this kernel mints).
     ;; The span starts exactly at the DATA_OFF ks_class reads at +40 for
     ;; every page kind — the walk transforms precisely the bytes the shims
     ;; XOR, no more: the first word is masked so header bytes sharing it
     ;; stay raw.
     (wasm/defn- ks_migrate {:raw-memory true} [rk]
       (wasm/let [cache :- :i32 (wasm/atomic-load :i32 (wasm/global-get KS_CACHE_BASE_OFF))
               gen :- :i32 0
               scratch :- :i32 0
               sink :- :i32 0
               n :- :i32 (wasm/atomic-load :i32 (wasm/global-get REGION_CTR_OFF))
               r :- :i32 0
               base :- :i32 0
               doff :- :i32 0
               firstw :- :i32 0
               wp :- :i32 0
               wend :- :i32 0
               chunk :- :i32 -1
               kw :- :i32 0
               xw :- :i32 0]
         (wasm/set! gen (wasm/+ cache (wasm/shl (wasm/global-get KS_SLOTS) (wasm/global-get KS_CHUNK_SHIFT))))
         (wasm/set! scratch (wasm/+ cache (wasm/+ (wasm/global-get KS_SCRATCH_BASE)
                                                (wasm/* (wasm/- (wasm/global-get KS_SLOTS) 1)
                                                        (wasm/global-get KS_SCRATCH_STRIDE)))))
         (wasm/block regions-done
           (wasm/loop regions
             (wasm/br-if regions-done (wasm/>= r n))
             (wasm/set! base (wasm/+ (wasm/global-get KS_HEADER_SIZE)
                                  (wasm/shl r (wasm/global-get KS_REGION_SHIFT))))
             (wasm/when (wasm/= (region_head base) (wasm/global-get KS_PAGE_MAGIC))
               (wasm/when (wasm/not= (wasm/i32-load (wasm/+ base (wasm/global-get KS_PHV2_OWNER)) :memory data)
                                (wasm/global-get KS_ADOPTED_OWNER))
                 (wasm/set! doff (wasm/i32-load (wasm/+ base (wasm/global-get KS_PHV2_DATA_OFF)) :memory data))
                 (wasm/when (wasm/>= doff (wasm/global-get KS_PHV2_DATA_OFF))
                   (wasm/when (wasm/< doff (wasm/shl 1 (wasm/global-get KS_REGION_SHIFT)))
                     (wasm/set! firstw (wasm/+ base (wasm/bit-and doff (wasm/bit-xor 3 -1))))
                     (wasm/set! wp firstw)
                     (wasm/set! wend (wasm/+ base (wasm/shl 1 (wasm/global-get KS_REGION_SHIFT))))
                     (wasm/set! chunk -1)
                     (wasm/block words-done
                       (wasm/loop words
                         (wasm/br-if words-done (wasm/>= wp wend))
                         (wasm/when (wasm/not= chunk (wasm/shr-u (wasm/- wp base) (wasm/global-get KS_CHUNK_SHIFT)))
                           (wasm/set! chunk (wasm/shr-u (wasm/- wp base) (wasm/global-get KS_CHUNK_SHIFT)))
                           (wasm/set! sink (aes_keystream_chunk rk (wasm/+ base (wasm/global-get KS_PHV2_CID))
                                                              0 chunk gen scratch)))
                         (wasm/set! kw (wasm/i32-load (wasm/+ gen (wasm/bit-and (wasm/- wp base)
                                                                             (wasm/global-get KS_CHUNK_MASK)))
                                                    :memory data))
                         (wasm/set! xw kw)
                         (wasm/when (wasm/= wp firstw)
                           (wasm/when (wasm/not= (wasm/bit-and doff 3) 0)
                             (wasm/set! xw (wasm/bit-and kw (wasm/shl -1 (wasm/* (wasm/bit-and doff 3) 8))))))
                         (wasm/i32-store wp (wasm/bit-xor (wasm/i32-load wp :memory data) xw) :memory data)
                         (wasm/set! wp (wasm/+ wp 4))
                         (wasm/br words)))))))
             (wasm/set! r (wasm/+ r 1))
             (wasm/br regions)))
         1))

     (wasm/defn ks_enable {:export true :raw-memory true} [gak_off]
       (wasm/let [rk :- :i32 (ks_publish_region (wasm/global-get KS_RK_BASE_OFF))
               cache :- :i32 0
               i :- :i32 0
               sink :- :i32 0
               was_on :- :i32 (wasm/atomic-load :i32 (wasm/global-get KS_ENABLED_OFF))
               keyed :- :i32 (wasm/atomic-load :i32 (wasm/global-get KS_DATA_KEYED_OFF))]
         (wasm/when (wasm/< rk 0) (wasm/return -1))
         (wasm/set! cache (ks_publish_region (wasm/global-get KS_CACHE_BASE_OFF)))
         (wasm/when (wasm/< cache 0) (wasm/return -1))
         ;; MIGRATION (the keystream-on trap): flipping the flag re-reads
         ;; every pre-existing class-(d) byte through the keystream, so
         ;; enabling over a slab that already holds data must transform
         ;; that data in place under the same key first — otherwise every
         ;; pointer the slab already contains (free-list links, vars
         ;; chains, the int-box table) reads back XORed and the next core
         ;; operation traps on a wild pointer. A re-key while ON decrypts
         ;; under the RK still in the region before the new key expands.
         (wasm/when (wasm/not= was_on 0) (wasm/set! sink (ks_migrate rk)))
         (wasm/when (wasm/< (aes_expand_key gak_off rk) 0) (wasm/return -1))
         ;; Encrypt in place under the NEW key: always after a re-key
         ;; (the pass above left the data plaintext), and on a fresh
         ;; enable — unless the caller marked the data already keyed
         ;; under this GAK (KS_DATA_KEYED_OFF: boot's enc-policy! sets
         ;; it when the key-ring record already existed — a re-opened
         ;; mapped slab's bytes are ciphertext at rest and must NOT be
         ;; re-encrypted).
         (wasm/when (wasm/not= was_on 0) (wasm/set! sink (ks_migrate rk)))
         (wasm/when (wasm/= was_on 0)
           (wasm/when (wasm/= keyed 0) (wasm/set! sink (ks_migrate rk))))
         (wasm/atomic-store :i32 (wasm/global-get KS_DATA_KEYED_OFF) 0)
         ;; invalidate every slot (a re-enable with a new key must not serve old chunks)
         (wasm/block done
           (wasm/loop nxt
             (wasm/br-if done (wasm/>=u i (wasm/global-get KS_SLOTS)))
             (wasm/atomic-store :i32 (wasm/+ cache (wasm/shl i 2)) 0)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         (wasm/atomic-store :i32 (wasm/global-get KS_ENABLED_OFF) 1)
         (wasm/global-set KS_ON_G 1)
         1))

     (wasm/defn ks_disable {:export true :raw-memory true} []
       (wasm/let [rk :- :i32 (wasm/atomic-load :i32 (wasm/global-get KS_RK_BASE_OFF))
               sink :- :i32 0]
         ;; decrypt in place before the flag drops: after it, every read
         ;; is raw, so the slab's data must be plaintext again first —
         ;; the exact inverse of ks_enable's migration.
         (wasm/when (wasm/not= rk 0) (wasm/set! sink (ks_migrate rk)))
         (wasm/atomic-store :i32 (wasm/global-get KS_ENABLED_OFF) 0)
         (wasm/global-set KS_ON_G 0)
         1))

     ;; region base of an absolute pointer (ptr >= HEADER_SIZE assumed)
     (wasm/defn- ks_region_base {:raw-memory true} [ptr]
       (wasm/+ (wasm/global-get KS_HEADER_SIZE)
            (wasm/bit-and (wasm/- ptr (wasm/global-get KS_HEADER_SIZE))
                       (wasm/bit-xor (wasm/global-get KS_REGION_MASK) -1))))

     ;; 1 iff ptr is class (d): block bytes of a page region. One-entry cache on
     ;; the region base, POSITIVE verdicts only: a region that IS a page never
     ;; changes (its header is immutable once PAGE_MAGIC is published), but a
     ;; region WITHOUT magic may become a page later — page_init's own header
     ;; writes reach this shim before the magic is published (alloc.vs is
     ;; lowered too), and caching that "not a page" verdict made every later
     ;; block in the region read as raw (found by the standalone gate, 2026-09-03).
     (wasm/defn ks_class {:export true :raw-memory true} [ptr]
       (wasm/let [base :- :i32 0]
         (wasm/when (wasm/<u ptr (wasm/global-get KS_HEADER_SIZE)) (wasm/return 0))
         (wasm/set! base (ks_region_base ptr))
         (wasm/when (wasm/not= base (wasm/global-get KS_LAST_BASE_G))
           (wasm/when (wasm/not= (wasm/i32-load base :memory data) (wasm/global-get KS_PAGE_MAGIC))
             (wasm/return 0))
           (wasm/when (region_in_foreign_run ptr) (wasm/return 0))   ;; a run without a page whose bytes read like a header
           (wasm/global-set KS_LAST_DOFF_G
                         (wasm/i32-load (wasm/+ base (wasm/global-get KS_PHV2_DATA_OFF)) :memory data))
           (wasm/global-set KS_LAST_BASE_G base))
         (wasm/if (wasm/<u (wasm/- ptr base) (wasm/global-get KS_LAST_DOFF_G)) 0 1)))

     ;; keystream byte for a class-(d) pointer (cache + seqlock + fill)
     (wasm/defn- ks_byte {:raw-memory true} [ptr]
       (wasm/let [base :- :i32 (ks_region_base ptr)
               region :- :i32 (wasm/shr-u (wasm/- ptr (wasm/global-get KS_HEADER_SIZE))
                                       (wasm/global-get KS_REGION_SHIFT))
               inner :- :i32 (wasm/- ptr base)
               chunk :- :i32 (wasm/shr-u inner (wasm/global-get KS_CHUNK_SHIFT))
               off :- :i32 (wasm/bit-and inner (wasm/global-get KS_CHUNK_MASK))
               key :- :i32 (wasm/+ (wasm/bit-or (wasm/shl region 7) chunk) 1)
               idx :- :i32 (wasm/rem-u (wasm/+ (wasm/* region 131) chunk) (wasm/global-get KS_SLOTS))
               cache :- :i32 (wasm/atomic-load :i32 (wasm/global-get KS_CACHE_BASE_OFF))
               tagp :- :i32 0
               slot :- :i32 0
               t :- :i32 0
               b :- :i32 0
               prev :- :i32 0]
         (wasm/set! tagp (wasm/+ cache (wasm/shl idx 2)))
         (wasm/set! slot (wasm/+ cache (wasm/shl (wasm/+ idx 1) (wasm/global-get KS_CHUNK_SHIFT))))
         (wasm/block done
           (wasm/loop retry
             (wasm/set! t (wasm/atomic-load :i32 tagp))
             (wasm/if (wasm/= t key)
               (wasm/do
                 (wasm/set! b (wasm/i32-load8-u (wasm/+ slot off) :memory data))
                 (wasm/br-if done (wasm/= (wasm/atomic-load :i32 tagp) key))
                 (wasm/br retry))
               (wasm/do
                 (wasm/br-if retry (wasm/= t (wasm/global-get KS_TAG_WIP)))
                 (wasm/set! prev (wasm/atomic-rmw-cas :i32 tagp t (wasm/global-get KS_TAG_WIP)))
                 (wasm/br-if retry (wasm/not= prev t))
                 ;; we own the slot: fill it (epoch 0 for every kernel region)
                 ;; the result (1/-1) is consumed: a value left on the stack
                 ;; inside an if-branch fails wabt's block typing
                 (wasm/set! prev (aes_keystream_chunk (wasm/atomic-load :i32 (wasm/global-get KS_RK_BASE_OFF))
                                                   (wasm/+ base (wasm/global-get KS_PHV2_CID))
                                                   0 chunk slot
                                                   (wasm/+ cache (wasm/+ (wasm/global-get KS_SCRATCH_BASE)
                                                                   (wasm/* idx (wasm/global-get KS_SCRATCH_STRIDE))))))
                 (wasm/atomic-store :i32 tagp key)
                 (wasm/br retry)))))
         b))

     ;; 4-byte keystream word at ptr — the caller guarantees the 4 bytes lie in
     ;; one 8 KB chunk ((inner & 8191) <= 8188); same seqlock as ks_byte.
     (wasm/defn- ks_word {:raw-memory true} [ptr]
       (wasm/let [base :- :i32 (ks_region_base ptr)
               region :- :i32 (wasm/shr-u (wasm/- ptr (wasm/global-get KS_HEADER_SIZE))
                                       (wasm/global-get KS_REGION_SHIFT))
               inner :- :i32 (wasm/- ptr base)
               chunk :- :i32 (wasm/shr-u inner (wasm/global-get KS_CHUNK_SHIFT))
               off :- :i32 (wasm/bit-and inner (wasm/global-get KS_CHUNK_MASK))
               key :- :i32 (wasm/+ (wasm/bit-or (wasm/shl region 7) chunk) 1)
               idx :- :i32 (wasm/rem-u (wasm/+ (wasm/* region 131) chunk) (wasm/global-get KS_SLOTS))
               cache :- :i32 (wasm/atomic-load :i32 (wasm/global-get KS_CACHE_BASE_OFF))
               tagp :- :i32 0
               slot :- :i32 0
               t :- :i32 0
               w :- :i32 0
               prev :- :i32 0]
         (wasm/set! tagp (wasm/+ cache (wasm/shl idx 2)))
         (wasm/set! slot (wasm/+ cache (wasm/shl (wasm/+ idx 1) (wasm/global-get KS_CHUNK_SHIFT))))
         (wasm/block done
           (wasm/loop retry
             (wasm/set! t (wasm/atomic-load :i32 tagp))
             (wasm/if (wasm/= t key)
               (wasm/do
                 (wasm/set! w (wasm/i32-load (wasm/+ slot off) :memory data))
                 (wasm/br-if done (wasm/= (wasm/atomic-load :i32 tagp) key))
                 (wasm/br retry))
               (wasm/do
                 (wasm/br-if retry (wasm/= t (wasm/global-get KS_TAG_WIP)))
                 (wasm/set! prev (wasm/atomic-rmw-cas :i32 tagp t (wasm/global-get KS_TAG_WIP)))
                 (wasm/br-if retry (wasm/not= prev t))
                 (wasm/set! prev (aes_keystream_chunk (wasm/atomic-load :i32 (wasm/global-get KS_RK_BASE_OFF))
                                                   (wasm/+ base (wasm/global-get KS_PHV2_CID))
                                                   0 chunk slot
                                                   (wasm/+ cache (wasm/+ (wasm/global-get KS_SCRATCH_BASE)
                                                                   (wasm/* idx (wasm/global-get KS_SCRATCH_STRIDE))))))
                 (wasm/atomic-store :i32 tagp key)
                 (wasm/br retry)))))
         w))

     ;; keystream word for ptr: the 4-byte fetch when the word sits inside one
     ;; chunk, the byte path when it straddles
     (wasm/defn- ks_word_any {:raw-memory true} [ptr]
       (wasm/if (wasm/<=u (wasm/bit-and (wasm/- ptr (wasm/global-get KS_HEADER_SIZE)) (wasm/global-get KS_CHUNK_MASK)) 8188)
         (ks_word ptr)
         (wasm/bit-or (wasm/bit-or (ks_byte ptr) (wasm/shl (ks_byte (wasm/+ ptr 1)) 8))
                   (wasm/bit-or (wasm/shl (ks_byte (wasm/+ ptr 2)) 16)
                             (wasm/shl (ks_byte (wasm/+ ptr 3)) 24)))))

     ;; The four scalar shims below (ks_load8/32, ks_store8/32) test this
     ;; instance's KS_ON_G inline and, when it is 0, do the raw access with no
     ;; further call; when it is set they classify with ks_class and xor with
     ;; ks_byte / ks_word_any exactly as before. (This was a private `ks_on`
     ;; helper — `KS_ON_G == 0 ? 0 : ks_class(ptr)` — whose call level was 1.87%
     ;; self in the 2026-11-05 1BRC profile; inlined per bench/runs-2026-11-05/
     ;; b1/PLANS.md Area 4 O3-C1. It had no other caller.)

     ;; ── loads ──
     (wasm/defn ks_load8 {:export true :raw-memory true} [ptr]
       (wasm/let [raw :- :i32 (wasm/i32-load8-u ptr :memory data)]
         (wasm/if (wasm/zero? (wasm/global-get KS_ON_G))
           raw
           (wasm/if (wasm/zero? (ks_class ptr)) raw (wasm/bit-xor raw (ks_byte ptr))))))

     ;; T4 (GEOMEAN-LEVERS §4.1, 2026-12-03): the 16- and 64-bit shims test KS_ON_G ONCE and, off, do ONE load or store —
     ;; before, each was two calls of the narrower shim, each with its own test
     (wasm/defn ks_load16 {:export true :raw-memory true} [ptr]
       (wasm/if (wasm/zero? (wasm/global-get KS_ON_G))
         (wasm/i32-load16-u ptr :memory data)
         (wasm/bit-or (ks_load8 ptr) (wasm/shl (ks_load8 (wasm/+ ptr 1)) 8))))

     (wasm/defn ks_load32 {:export true :raw-memory true} [ptr]
       (wasm/let [raw :- :i32 (wasm/i32-load ptr :memory data)]
         (wasm/if (wasm/zero? (wasm/global-get KS_ON_G))
           raw
           (wasm/if (wasm/zero? (ks_class ptr))
             raw
             (wasm/bit-xor raw (ks_word_any ptr))))))

     (wasm/defn ks_load64 {:export true :return :i64 :raw-memory true} [ptr]
       (wasm/if (wasm/zero? (wasm/global-get KS_ON_G))
         (wasm/i64-load ptr :memory data)
         (wasm/bit-or (wasm/i64-extend-i32-u (ks_load32 ptr))
                   (wasm/shl (wasm/i64-extend-i32-u (ks_load32 (wasm/+ ptr 4))) 32))))

     (wasm/defn ks_load_f64 {:export true :return :f64 :raw-memory true} [ptr]
       (wasm/f64-reinterpret-i64 (ks_load64 ptr)))

     (wasm/defn ks_load_f32 {:export true :return :f32 :raw-memory true} [ptr]
       (wasm/f32-reinterpret-i32 (ks_load32 ptr)))

     ;; ── stores ──
     (wasm/defn ks_store8 {:export true :return :none :raw-memory true} [ptr v]
       (wasm/if (wasm/zero? (wasm/global-get KS_ON_G))
         (wasm/i32-store8 ptr v :memory data)
         (wasm/if (wasm/zero? (ks_class ptr))
           (wasm/i32-store8 ptr v :memory data)
           (wasm/i32-store8 ptr (wasm/bit-xor v (ks_byte ptr)) :memory data))))

     (wasm/defn ks_store16 {:export true :return :none :raw-memory true} [ptr v]
       (wasm/if (wasm/zero? (wasm/global-get KS_ON_G))
         (wasm/i32-store16 ptr v :memory data)
         (wasm/do (ks_store8 ptr v)
                  (ks_store8 (wasm/+ ptr 1) (wasm/shr-u v 8)))))

     (wasm/defn ks_store32 {:export true :return :none :raw-memory true} [ptr v]
       (wasm/if (wasm/zero? (wasm/global-get KS_ON_G))
         (wasm/i32-store ptr v :memory data)
         (wasm/if (wasm/zero? (ks_class ptr))
           (wasm/i32-store ptr v :memory data)
           (wasm/i32-store ptr (wasm/bit-xor v (ks_word_any ptr)) :memory data))))

     (wasm/defn ks_store64 {:export true :return :none :raw-memory true} [ptr :- :i32 v :- :i64]
       (wasm/if (wasm/zero? (wasm/global-get KS_ON_G))
         (wasm/i64-store ptr v :memory data)
         (wasm/do (ks_store32 ptr (wasm/i32-wrap-i64 v))
                  (ks_store32 (wasm/+ ptr 4) (wasm/i32-wrap-i64 (wasm/shr-u v 32))))))

     (wasm/defn ks_store_f64 {:export true :return :none :raw-memory true} [ptr :- :i32 v :- :f64]
       (ks_store64 ptr (wasm/i64-reinterpret-f64 v)))

     (wasm/defn ks_store_f32 {:export true :return :none :raw-memory true} [ptr :- :i32 v :- :f32]
       (ks_store32 ptr (wasm/i32-reinterpret-f32 v)))

     ;; ── bulk ──
     ;; memory.copy semantics (overlap-safe): copy backwards when dst > src.
     (wasm/defn ks_copy {:export true :return :none :raw-memory true} [dst src len]
       (wasm/let [i :- :i32 0]
         (wasm/if (wasm/zero? (wasm/global-get KS_ON_G))
           (wasm/memory-copy dst src len :memory data)
           (wasm/if (wasm/>u dst src)
             (wasm/do
               ;; backwards: tail bytes first, then whole words down to 0
               (wasm/set! i len)
               (wasm/block tdone
                 (wasm/loop tnxt
                   (wasm/br-if tdone (wasm/zero? (wasm/bit-and i 3)))
                   (wasm/set! i (wasm/- i 1))
                   (ks_store8 (wasm/+ dst i) (ks_load8 (wasm/+ src i)))
                   (wasm/br tnxt)))
               (wasm/block done
                 (wasm/loop nxt
                   (wasm/br-if done (wasm/zero? i))
                   (wasm/set! i (wasm/- i 4))
                   (ks_store32 (wasm/+ dst i) (ks_load32 (wasm/+ src i)))
                   (wasm/br nxt))))
             (wasm/do
               (wasm/block done2
                 (wasm/loop nxt2
                   (wasm/br-if done2 (wasm/>u (wasm/+ i 4) len))
                   (ks_store32 (wasm/+ dst i) (ks_load32 (wasm/+ src i)))
                   (wasm/set! i (wasm/+ i 4))
                   (wasm/br nxt2)))
               (wasm/block done3
                 (wasm/loop nxt3
                   (wasm/br-if done3 (wasm/>=u i len))
                   (ks_store8 (wasm/+ dst i) (ks_load8 (wasm/+ src i)))
                   (wasm/set! i (wasm/+ i 1))
                   (wasm/br nxt3))))))))

     (wasm/defn ks_fill {:export true :return :none :raw-memory true} [dst byte len]
       (wasm/let [i :- :i32 0]
         (wasm/if (wasm/zero? (wasm/global-get KS_ON_G))
           (wasm/memory-fill dst byte len :memory data)
           (wasm/let [b :- :i32 (wasm/bit-and byte 255)
                   w :- :i32 0]
             (wasm/set! w (wasm/bit-or (wasm/bit-or b (wasm/shl b 8)) (wasm/bit-or (wasm/shl b 16) (wasm/shl b 24))))
             (wasm/block done
               (wasm/loop nxt
                 (wasm/br-if done (wasm/>u (wasm/+ i 4) len))
                 (ks_store32 (wasm/+ dst i) w)
                 (wasm/set! i (wasm/+ i 4))
                 (wasm/br nxt)))
             (wasm/block done2
               (wasm/loop nxt2
                 (wasm/br-if done2 (wasm/>=u i len))
                 (ks_store8 (wasm/+ dst i) b)
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br nxt2)))))))

     ;; -- domain-translating atomic word ops --
     ;; Some kernel structures keep ATOMIC-accessed words inside class-(d)
     ;; page spans (the vars registry's name-index slots and row marks,
     ;; vars.vs): atomics are never lowered, so after ks_migrate XORs the
     ;; span at the encryption flip, a raw atomic load reads ciphertext as
     ;; a value (a row number, a held-value pointer) -- the flip corrupts
     ;; them. These ops keep the atomic instruction and translate the
     ;; domain: when the flag is on and the address is class (d), operands
     ;; and results are XORed with the address's keystream word. XOR with
     ;; a fixed per-address word is a bijection, so a CAS through them is
     ;; exactly the CAS on the plaintext values; when off (or not class
     ;; (d)) they are the plain atomic op, word for word.
     (wasm/defn- ks_xword {:raw-memory true} [ptr]
       (wasm/if (wasm/global-get KS_ON_G)
         (wasm/if (ks_class ptr) (ks_word ptr) 0)
         0))

     (wasm/defn ks_atomic_load32 {:raw-memory true} [ptr]
       (wasm/bit-xor (wasm/atomic-load :i32 ptr) (ks_xword ptr)))

     (wasm/defn ks_atomic_store32 {:raw-memory true :return :none} [ptr v]
       (wasm/atomic-store :i32 ptr (wasm/bit-xor v (ks_xword ptr))))

     (wasm/defn ks_atomic_cas32 {:raw-memory true} [ptr expect new]
       (wasm/let [w :- :i32 (ks_xword ptr)]
         (wasm/bit-xor (wasm/atomic-rmw-cas :i32 ptr
                                            (wasm/bit-xor expect w)
                                            (wasm/bit-xor new w))
                       w)))

     ;; the same translation for an ATOMIC i64 word in a class-(d) span (U5.1, 2026-10-30: rand's splitmix64
     ;; state, program_runtime.vs box table +32808). An atomic i64 is 8-aligned, so its two 4-byte keystream
     ;; words lie in one 8 KB chunk (ks_word's contract), low word first, as ks_load64 reads the pair.
     (wasm/defn- ks_xword64 {:raw-memory true :return :i64} [ptr]
       (wasm/if :- :i64 (wasm/global-get KS_ON_G)
         (wasm/if :- :i64 (ks_class ptr)
           (wasm/bit-or (wasm/i64-extend-i32-u (ks_word ptr))
                        (wasm/shl (wasm/i64-extend-i32-u (ks_word (wasm/+ ptr 4))) 32))
           0N)
         0N))

     (wasm/defn ks_atomic_load64 {:raw-memory true :return :i64} [ptr]
       (wasm/bit-xor (wasm/atomic-load :i64 ptr) (ks_xword64 ptr)))

     (wasm/defn ks_atomic_cas64 {:raw-memory true :return :i64} [ptr :- :i32 expect :- :i64 new :- :i64]
       (wasm/let [w :- :i64 (ks_xword64 ptr)]
         (wasm/bit-xor (wasm/atomic-rmw-cas :i64 ptr
                                            (wasm/bit-xor expect w)
                                            (wasm/bit-xor new w))
                       w)))

     ;; an atomic add in the plaintext domain: the raw rmw-add when untranslated, else a CAS loop over the
     ;; translated word (an add does not commute with the XOR). Answers the value before the add, as rmw-add does.
     (wasm/defn ks_atomic_add64 {:raw-memory true :return :i64} [ptr :- :i32 d :- :i64]
       (wasm/let [w :- :i64 (ks_xword64 ptr)
                  raw :- :i64 0N]
         (wasm/when (wasm/= w 0N) (wasm/return (wasm/atomic-rmw-add :i64 ptr d)))
         (wasm/block done
           (wasm/loop again
             (wasm/set! raw (wasm/atomic-load :i64 ptr))
             (wasm/br-if done (wasm/= (wasm/atomic-rmw-cas :i64 ptr raw
                                                           (wasm/bit-xor (wasm/+ (wasm/bit-xor raw w) d) w))
                                      raw))
             (wasm/br again)))
         (wasm/bit-xor raw w)))

     ;; P0 D2 (model-migration Phase 0, 2026-10-30): the two ops the remaining class-(d) atomic sites need beside
     ;; the ones above — the vars.vs identity cache publishes its i64 key word (vars.vs vr_cache_fill), and lazy.vs's
     ;; realize-once winner bumped its exactly-once count (lazy_realize, since deleted with the kernel interpreter, P0;
     ;; add32 stays the i32 twin of ks_atomic_add64). Same translation, same contract.
     (wasm/defn ks_atomic_store64 {:raw-memory true :return :none} [ptr :- :i32 v :- :i64]
       (wasm/atomic-store :i64 ptr (wasm/bit-xor v (ks_xword64 ptr))))

     ;; the i32 twin of ks_atomic_add64: the raw rmw-add when untranslated, else a CAS loop in the plaintext domain.
     ;; Answers the value before the add, as rmw-add does.
     (wasm/defn ks_atomic_add32 {:raw-memory true} [ptr d]
       (wasm/let [w :- :i32 (ks_xword ptr)
                  raw :- :i32 0]
         (wasm/when (wasm/zero? w) (wasm/return (wasm/atomic-rmw-add :i32 ptr d)))
         (wasm/block done
           (wasm/loop again
             (wasm/set! raw (wasm/atomic-load :i32 ptr))
             (wasm/br-if done (wasm/= (wasm/atomic-rmw-cas :i32 ptr raw
                                                           (wasm/bit-xor (wasm/+ (wasm/bit-xor raw w) d) w))
                                      raw))
             (wasm/br again)))
         (wasm/bit-xor raw w)))
   ])
