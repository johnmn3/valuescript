;; enc.vs — the slab-encryption KEY RING in .vs (K-7 of the 2026-09-03
;; pivot, step A): crypto.js's GAK record + EEK epoch-key ring over the root
;; region, BYTE-IDENTICAL layout (existing roots read back; eve readers and
;; this kernel share one record), plus HMAC-SHA256 / HKDF-SHA256 (RFC 5869),
;; the per-block key derivation of crypto.js deriveBlockKey, and the
;; fingerprint (two FNV-1a lanes) that guards user keys. Randomness is a
;; HOST call (pile B): the boot generates GAK / EEK / IV bytes and passes
;; them in; nothing here draws entropy. Header slots are the root REGION's
;; (base = root_off + 64 = ENCRYPTION_REGION_OFFSET), not the kernel header.
;;
;; Record (relative to base): magic@0 'ENCR' · version@4 · key_status@8
;; (0 uninit · 1 auto · 2 user · 3 user-no-store) · algorithm@12 (1 =
;; AES-256-CTR) · gak[32]@16 (zero when not stored) · fingerprint[16]@48 ·
;; eek_head@64 · eek_size@68 · eek ring@72: 64 entries × 60 B
;; (epoch@0 status@4 readers@8 key[32]@12 iv[12]@44 created_ts@56; status
;; 0 free · 1 active · 2 draining · 3 shredded) · eek_pool@3912: one i64,
;; the EEK POOL's word (D-OPT-4, below the ring functions) — past
;; crypto.js's record, so its layout is unchanged.
;;
;; Every fn is :raw-memory (the root region is claimed/plaintext under K1,
;; exactly as crypto.js keeps it plaintext under the eve keystream).
;;
;; L14 C7 wiring (operator ruling 2026-10-13): the record's root_off is no
;; longer a caller-supplied mystery — `enc_root` claims the one root region
;; per slab and publishes its base in the header cell ENC_ROOT_OFF (512,
;; header-map.vs), the same claim-once CAS idiom as eve.vs's _pt_root.
;; boot.vs's boot-init is the caller: entropy (WASI random_get) -> enc_init
;; -> enc_read_gak -> ks_enable, under the boot policy (VS_SLAB_ENCRYPT and
;; the network markers).

(ns vs.kernel.wasm.enc {:vs/lang true})

(def body
  '[
     (wasm/global ENC_BASE_OFF        64)
     (wasm/global ENC_ROOT_OFF       512)
     ;; THE SWITCHES (1BRC Unit 1, header-map.vs): eek_pool_fill's call counter (atomic add; read by tally.vs tally_knobs)
     (wasm/global EEK_CNT_FILL_OFF   908)
     (wasm/global ENC_MAGIC_VAL       1162756946)   ;; 0x454E4352 'ENCR'
     (wasm/global ENC_MAGIC            0)
     (wasm/global ENC_VERSION          4)
     (wasm/global ENC_KEY_STATUS       8)
     (wasm/global ENC_KEY_ALGORITHM   12)
     (wasm/global ENC_GAK_BYTES       16)
     (wasm/global ENC_GAK_FINGERPRINT 48)
     (wasm/global ENC_EEK_RING_HEAD   64)
     (wasm/global ENC_EEK_RING_SIZE   68)
     (wasm/global ENC_EEK_RING_START  72)
     (wasm/global EEK_ENTRY_SIZE      60)
     (wasm/global EEK_EPOCH            0)
     (wasm/global EEK_STATUS           4)
     (wasm/global EEK_READER_COUNT     8)
     (wasm/global EEK_KEY_BYTES       12)
     (wasm/global EEK_IV_BYTES        44)
     (wasm/global EEK_CREATED_TS      56)
     (wasm/global EEK_MAX_ENTRIES     64)
     (wasm/global EEK_FREE 0) (wasm/global EEK_ACTIVE 1) (wasm/global EEK_DRAINING 2) (wasm/global EEK_SHREDDED 3)
     ;; the EEK pool (D-OPT-4): the word at base + ENC_EEK_POOL (72 + 64 × 60, the ring's end; 8-aligned, the root region
     ;; being 64 KB-aligned) and the batch it names — a BATCH AREA of the key ring's own claimed region (model-migration P5,
     ;; census V21: "into the key ring's claimed region, beside the EEK ring head it already hangs off"), never an
     ;; allocator block: ENC_EEK_BATCH_N areas of ENC_EEK_BATCH_SIZE B from base + ENC_EEK_BATCHES (base + 188,288 B at
     ;; the end, inside the 1 MiB region), each epoch@0 · done@4 · claim@8 (0 free, 1 a filler's) · the draw@16, 64 × 44 B.
     ;; A batch was a class-12 allocator block before (rt_alloc_manual): key draws sat on W1-exportable allocator pages
     (wasm/global ENC_EEK_POOL      3912)
     (wasm/global ENC_EEK_BATCHES   3968)   ;; 64-B aligned, past the pool word
     (wasm/global ENC_EEK_BATCH_N     64)   ;; areas: at most one a filling thread holds, plus each batch with an unfinished slice
     (wasm/global ENC_EEK_BATCH_SIZE 2880)   ;; 16 + 64 × 44, rounded up to 64
     (wasm/global EEK_POOL_BATCH      64)   ;; slices per draw — and THE BOUND: a slice keys only an epoch within 64 of its draw's
     (wasm/global EEK_POOL_SLICE      44)   ;; key 32 B, then IV 12 B
     (wasm/global ENC_EEK_BATCH_EPOCH  0)
     (wasm/global ENC_EEK_BATCH_DONE   4)
     (wasm/global ENC_EEK_BATCH_CLAIM  8)
     (wasm/global ENC_EEK_BATCH_DRAW  16)
     (wasm/global KEY_STATUS_AUTO 1) (wasm/global KEY_STATUS_USER 2) (wasm/global KEY_STATUS_USER_NO_STORE 3)
     (wasm/global KEY_ALG_AES_256_CTR 1)

     ;; ── fingerprint: crypto.js _fingerprint (two FNV-1a lanes, 16 B) ──
     (wasm/defn enc_fingerprint {:export true :return :none :raw-memory true} [key_off key_len out_off]
       (wasm/let [h1 :- :i32 -2128831035     ;; 0x811c9dc5
               h2 :- :i32 16777619        ;; 0x01000193
               i :- :i32 0]
         (wasm/block done
           (wasm/loop nxt
             (wasm/br-if done (wasm/>=u i key_len))
             (wasm/set! h1 (wasm/* (wasm/bit-xor h1 (wasm/i32-load8-u (wasm/+ key_off i) :memory data)) 16777619))
             (wasm/set! h2 (wasm/* (wasm/bit-xor h2 (wasm/i32-load8-u (wasm/+ key_off (wasm/- (wasm/- key_len 1) i)) :memory data)) -2128831035))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         (wasm/i32-store out_off h1 :memory data)
         (wasm/i32-store (wasm/+ out_off 4) h2 :memory data)
         (wasm/i32-store (wasm/+ out_off 8) (wasm/bit-xor h1 h2) :memory data)
         (wasm/i32-store (wasm/+ out_off 12) (wasm/* h1 h2) :memory data)))

     (wasm/defn- enc_base {:raw-memory true} [root_off] (wasm/+ root_off (wasm/global-get ENC_BASE_OFF)))

     ;; enc_root() -> the key ring's root region base, claiming the region
     ;; on first call; 0 on failure (claim_region refused, or a peer's
     ;; claim unsettled inside the spin bound). The header cell reads
     ;; 0 = none, 1 = being claimed, else the region base — the _pt_root
     ;; idiom (eve.vs). The record itself lives at base + ENC_BASE_OFF.
     (wasm/defn enc_root {:export true :raw-memory true} []
       (wasm/let [t :- :i32 0
               r :- :i32 0
               w :- :i32 0]
         (wasm/block done
           (wasm/loop spin
             (wasm/set! t (wasm/atomic-load :i32 (wasm/global-get ENC_ROOT_OFF)))
             (wasm/br-if done (wasm/>u t 1))
             (wasm/set! w (wasm/+ w 1))
             (wasm/when (wasm/>u w 1000000) (wasm/return 0))
             (wasm/when (wasm/zero? t)
               (wasm/when (wasm/zero? (wasm/atomic-rmw-cas :i32 (wasm/global-get ENC_ROOT_OFF) 0 1))
                 (wasm/set! r (claim_region))
                 (wasm/when (wasm/< r 0)
                   (wasm/atomic-store :i32 (wasm/global-get ENC_ROOT_OFF) 0)
                   (wasm/return 0))
                 (eek_pool_init r)
                 (wasm/atomic-store :i32 (wasm/global-get ENC_ROOT_OFF) r)
                 (wasm/return r)))
             (wasm/br spin)))
         t))

     ;; enc_init(root_off, key_off, status) → 1 = this call initialised the
     ;; record · 0 = already initialised (caller then enc_read_gak) · -1 =
     ;; bad status. key_off: the 32-byte GAK (host-generated or user); status
     ;; 1 auto / 2 user / 3 user-no-store (fingerprint only, gak zero).
     ;; The magic is claimed by CAS so exactly one initialiser wins across
     ;; threads (crypto.js initEncryption).
     (wasm/defn enc_init {:export true :raw-memory true} [root_off key_off status]
       (wasm/let [base :- :i32 (enc_base root_off)
               prev :- :i32 0
               i :- :i32 0
               e :- :i32 0]
         (wasm/when (wasm/bit-or (wasm/<u status 1) (wasm/>u status 3)) (wasm/return -1))
         (wasm/set! prev (wasm/atomic-rmw-cas :i32 (wasm/+ base (wasm/global-get ENC_MAGIC)) 0 (wasm/global-get ENC_MAGIC_VAL)))
         (wasm/when (wasm/not= prev 0) (wasm/return 0))
         (wasm/i32-store (wasm/+ base (wasm/global-get ENC_VERSION)) 1 :memory data)
         (wasm/i32-store (wasm/+ base (wasm/global-get ENC_KEY_ALGORITHM)) (wasm/global-get KEY_ALG_AES_256_CTR) :memory data)
         (wasm/if (wasm/= status (wasm/global-get KEY_STATUS_USER_NO_STORE))
           (wasm/memory-fill (wasm/+ base (wasm/global-get ENC_GAK_BYTES)) 0 32 :memory data)
           (wasm/memory-copy (wasm/+ base (wasm/global-get ENC_GAK_BYTES)) key_off 32 :memory data))
         (enc_fingerprint key_off 32 (wasm/+ base (wasm/global-get ENC_GAK_FINGERPRINT)))
         (wasm/i32-store (wasm/+ base (wasm/global-get ENC_EEK_RING_HEAD)) -1 :memory data)
         (wasm/i32-store (wasm/+ base (wasm/global-get ENC_EEK_RING_SIZE)) 0 :memory data)
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u i (wasm/global-get EEK_MAX_ENTRIES)))
             (wasm/set! e (wasm/+ base (wasm/+ (wasm/global-get ENC_EEK_RING_START) (wasm/* i (wasm/global-get EEK_ENTRY_SIZE)))))
             (wasm/i32-store (wasm/+ e (wasm/global-get EEK_STATUS)) (wasm/global-get EEK_FREE) :memory data)
             (wasm/i32-store (wasm/+ e (wasm/global-get EEK_READER_COUNT)) 0 :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         ;; the key status is published LAST: readers spin on it (crypto.js)
         (wasm/atomic-store :i32 (wasm/+ base (wasm/global-get ENC_KEY_STATUS)) status)
         1))

     ;; enc_status(root_off) → key status (1/2/3), 0 while a peer is still
     ;; initialising, -1 when the root carries no encryption record.
     (wasm/defn enc_status {:export true :raw-memory true} [root_off]
       (wasm/let [base :- :i32 (enc_base root_off)]
         (wasm/when (wasm/not= (wasm/atomic-load :i32 (wasm/+ base (wasm/global-get ENC_MAGIC))) (wasm/global-get ENC_MAGIC_VAL))
           (wasm/return -1))
         (wasm/atomic-load :i32 (wasm/+ base (wasm/global-get ENC_KEY_STATUS)))))

     ;; enc_read_gak(root_off, user_key_off, out_off) → 1 = 32-byte GAK
     ;; written to out_off · 0 = not encrypted · -2 = user key required
     ;; (user_key_off = 0) · -3 = fingerprint mismatch (crypto.js readGAK).
     (wasm/defn enc_read_gak {:export true :raw-memory true} [root_off user_key_off out_off]
       (wasm/let [base :- :i32 (enc_base root_off)
               st :- :i32 (enc_status root_off)
               fp :- :i32 0
               i :- :i32 0]
         (wasm/when (wasm/<= st 0) (wasm/return 0))
         (wasm/when (wasm/= st (wasm/global-get KEY_STATUS_AUTO))
           (wasm/memory-copy out_off (wasm/+ base (wasm/global-get ENC_GAK_BYTES)) 32 :memory data)
           (wasm/return 1))
         (wasm/when (wasm/zero? user_key_off) (wasm/return -2))
         ;; compare the user key's fingerprint against the stored one
         (wasm/set! fp (alloc_block 3))
         (wasm/when (wasm/< fp 0) (wasm/return fp))
         (enc_fingerprint user_key_off 32 fp)
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u i 16))
             (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ fp i) :memory data)
                             (wasm/i32-load8-u (wasm/+ base (wasm/+ (wasm/global-get ENC_GAK_FINGERPRINT) i)) :memory data))
               (wasm/set! i (free_block_off fp))
               (wasm/return -3))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         (wasm/set! i (free_block_off fp))
         (wasm/memory-copy out_off user_key_off 32 :memory data)
         1))

     ;; ── EEK ring (crypto.js allocEpochKey / findEpochKey / eekAddReader /
     ;;    eekRemoveReader / drainEpochKeys / eekRingSummary) ──
     (wasm/defn- eek_entry {:raw-memory true} [root_off idx]
       (wasm/+ (enc_base root_off) (wasm/+ (wasm/global-get ENC_EEK_RING_START) (wasm/* idx (wasm/global-get EEK_ENTRY_SIZE)))))

     ;; eek_alloc(root_off, epoch, key_off, iv_off, ts) → entry index. key
     ;; (32 B) and iv (12 B) are host-generated. Head advances by CAS; size
     ;; saturates at 64.
     (wasm/defn eek_alloc {:export true :raw-memory true} [root_off epoch key_off iv_off ts]
       (wasm/let [base :- :i32 (enc_base root_off)
               old_head :- :i32 0
               new_head :- :i32 0
               e :- :i32 0
               old_size :- :i32 0]
         (wasm/block d
           (wasm/loop spin
             (wasm/set! old_head (wasm/atomic-load :i32 (wasm/+ base (wasm/global-get ENC_EEK_RING_HEAD))))
             (wasm/set! new_head (wasm/rem-u (wasm/+ old_head 1) (wasm/global-get EEK_MAX_ENTRIES)))
             (wasm/br-if d (wasm/= (wasm/atomic-rmw-cas :i32 (wasm/+ base (wasm/global-get ENC_EEK_RING_HEAD)) old_head new_head) old_head))
             (wasm/br spin)))
         (wasm/set! e (eek_entry root_off new_head))
         ;; Publish order: all key material FIRST, status LAST via
         ;; atomic-store, so a concurrent eek_find never observes ACTIVE
         ;; with torn (partially-copied) key bytes.
         (wasm/i32-store (wasm/+ e (wasm/global-get EEK_EPOCH)) epoch :memory data)
         (wasm/i32-store (wasm/+ e (wasm/global-get EEK_READER_COUNT)) 0 :memory data)
         (wasm/memory-copy (wasm/+ e (wasm/global-get EEK_KEY_BYTES)) key_off 32 :memory data)
         (wasm/memory-copy (wasm/+ e (wasm/global-get EEK_IV_BYTES)) iv_off 12 :memory data)
         (wasm/i32-store (wasm/+ e (wasm/global-get EEK_CREATED_TS)) ts :memory data)
         (wasm/atomic-store :i32 (wasm/+ e (wasm/global-get EEK_STATUS)) (wasm/global-get EEK_ACTIVE))
         (wasm/block d2
           (wasm/loop spin2
             (wasm/set! old_size (wasm/atomic-load :i32 (wasm/+ base (wasm/global-get ENC_EEK_RING_SIZE))))
             (wasm/br-if d2 (wasm/>=u old_size (wasm/global-get EEK_MAX_ENTRIES)))
             (wasm/br-if d2 (wasm/= (wasm/atomic-rmw-cas :i32 (wasm/+ base (wasm/global-get ENC_EEK_RING_SIZE)) old_size (wasm/+ old_size 1)) old_size))
             (wasm/br spin2)))
         new_head))

     (wasm/defn- eek_cap {:raw-memory true} [root_off]
       (wasm/let [n :- :i32 (wasm/i32-load (wasm/+ (enc_base root_off) (wasm/global-get ENC_EEK_RING_SIZE)) :memory data)]
         (wasm/if (wasm/>u n (wasm/global-get EEK_MAX_ENTRIES)) (wasm/global-get EEK_MAX_ENTRIES) n)))

     ;; eek_find(root_off, epoch) → entry index of the active/draining key for
     ;; `epoch`, or -1. The key bytes are at (eek_entry_off + 12), iv at +44.
     (wasm/defn eek_find {:export true :raw-memory true} [root_off epoch]
       (wasm/let [cap :- :i32 (eek_cap root_off)
               i :- :i32 0
               e :- :i32 0
               st :- :i32 0]
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u i cap))
             (wasm/set! e (eek_entry root_off i))
             (wasm/set! st (wasm/i32-load (wasm/+ e (wasm/global-get EEK_STATUS)) :memory data))
             (wasm/when (wasm/= (wasm/i32-load (wasm/+ e (wasm/global-get EEK_EPOCH)) :memory data) epoch)
               (wasm/when (wasm/bit-or (wasm/= st (wasm/global-get EEK_ACTIVE)) (wasm/= st (wasm/global-get EEK_DRAINING)))
                 (wasm/return i)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         -1))

     ;; eek_entry_off(root_off, idx) → the entry's slab offset (key @+12, iv @+44).
     (wasm/defn eek_entry_off {:export true :raw-memory true} [root_off idx]
       (eek_entry root_off idx))

     (wasm/defn- eek_shred {:return :none :raw-memory true} [e]
       (wasm/memory-fill (wasm/+ e (wasm/global-get EEK_KEY_BYTES)) 0 32 :memory data)
       (wasm/memory-fill (wasm/+ e (wasm/global-get EEK_IV_BYTES)) 0 12 :memory data)
       (wasm/i32-store (wasm/+ e (wasm/global-get EEK_STATUS)) (wasm/global-get EEK_SHREDDED) :memory data))

     ;; eek_add_reader(root_off, idx) -> 1: registered as a reader;
     ;; 0: the entry was shredded between eek_find and this call (the
     ;; increment was undone) — the caller must NOT use the key.
     ;; Revalidates status after the atomic-rmw-add to close the
     ;; eek_drain TOCTOU: drain shreds at reader_count==0, so a find
     ;; followed by add can land on a shredded entry.
     (wasm/defn eek_add_reader {:export true :return :i32 :raw-memory true} [root_off idx]
       (wasm/let [e :- :i32 (eek_entry root_off idx)
               st :- :i32 0]
         (wasm/atomic-rmw-add :i32 (wasm/+ e (wasm/global-get EEK_READER_COUNT)) 1)
         ;; Revalidate: if the entry was shredded (or freed) under us,
         ;; undo the increment and refuse.
         (wasm/set! st (wasm/atomic-load :i32 (wasm/+ e (wasm/global-get EEK_STATUS))))
         (wasm/when (wasm/bit-or (wasm/= st (wasm/global-get EEK_SHREDDED))
                              (wasm/= st (wasm/global-get EEK_FREE)))
           (wasm/atomic-rmw-add :i32 (wasm/+ e (wasm/global-get EEK_READER_COUNT)) -1)
           (wasm/return 0))
         1))

     (wasm/defn eek_remove_reader {:export true :return :none :raw-memory true} [root_off idx]
       (wasm/let [e :- :i32 (eek_entry root_off idx)
               old :- :i32 (wasm/atomic-rmw-add :i32 (wasm/+ e (wasm/global-get EEK_READER_COUNT)) -1)]
         (wasm/when (wasm/= old 1)
           (wasm/when (wasm/= (wasm/i32-load (wasm/+ e (wasm/global-get EEK_STATUS)) :memory data) (wasm/global-get EEK_DRAINING))
             (eek_shred e)))))

     ;; eek_drain(root_off, min_epoch) → shredded count: active keys older than
     ;; min_epoch are shredded when unread, else marked draining (the last
     ;; reader's eek_remove_reader shreds them).
     (wasm/defn eek_drain {:export true :raw-memory true} [root_off min_epoch]
       (wasm/let [cap :- :i32 (eek_cap root_off)
               i :- :i32 0
               e :- :i32 0
               shredded :- :i32 0
               x :- :i32 0]
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u i cap))
             (wasm/set! e (eek_entry root_off i))
             (wasm/when (wasm/bit-and (wasm/< (wasm/i32-load (wasm/+ e (wasm/global-get EEK_EPOCH)) :memory data) min_epoch)
                                (wasm/= (wasm/i32-load (wasm/+ e (wasm/global-get EEK_STATUS)) :memory data) (wasm/global-get EEK_ACTIVE)))
               (wasm/if (wasm/zero? (wasm/atomic-load :i32 (wasm/+ e (wasm/global-get EEK_READER_COUNT))))
                 (wasm/do (eek_shred e) (wasm/set! shredded (wasm/+ shredded 1)))
                 (wasm/set! x (wasm/atomic-rmw-cas :i32 (wasm/+ e (wasm/global-get EEK_STATUS)) (wasm/global-get EEK_ACTIVE) (wasm/global-get EEK_DRAINING)))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         shredded))

     ;; eek_summary(root_off, out_off): six i32 at out_off — head, size,
     ;; active, draining, shredded, free (crypto.js eekRingSummary).
     (wasm/defn eek_summary {:export true :return :none :raw-memory true} [root_off out_off]
       (wasm/let [base :- :i32 (enc_base root_off)
               cap :- :i32 (eek_cap root_off)
               i :- :i32 0
               st :- :i32 0
               active :- :i32 0 draining :- :i32 0 shredded :- :i32 0 free :- :i32 0]
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u i cap))
             (wasm/set! st (wasm/i32-load (wasm/+ (eek_entry root_off i) (wasm/global-get EEK_STATUS)) :memory data))
             (wasm/if (wasm/= st (wasm/global-get EEK_ACTIVE)) (wasm/set! active (wasm/+ active 1))
               (wasm/if (wasm/= st (wasm/global-get EEK_DRAINING)) (wasm/set! draining (wasm/+ draining 1))
                 (wasm/if (wasm/= st (wasm/global-get EEK_SHREDDED)) (wasm/set! shredded (wasm/+ shredded 1))
                   (wasm/set! free (wasm/+ free 1)))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         (wasm/i32-store out_off (wasm/i32-load (wasm/+ base (wasm/global-get ENC_EEK_RING_HEAD)) :memory data) :memory data)
         (wasm/i32-store (wasm/+ out_off 4) (wasm/i32-load (wasm/+ base (wasm/global-get ENC_EEK_RING_SIZE)) :memory data) :memory data)
         (wasm/i32-store (wasm/+ out_off 8) active :memory data)
         (wasm/i32-store (wasm/+ out_off 12) draining :memory data)
         (wasm/i32-store (wasm/+ out_off 16) shredded :memory data)
         (wasm/i32-store (wasm/+ out_off 20) free :memory data)))

     ;; ── the EEK POOL (D-OPT-4; operator ruling 2026-10-19: BATCH) ──
     ;; program_runtime.vs eek_issue keys every won CAS's epoch. It used to draw that key and IV with a WASI random_get of
     ;; its own, per swap (260 ns wasmtime / 515 ns Node a call: docs/optimization/optimization-plan-2026-10-19.md S5).
     ;; Now one random_get draws 64 epochs' worth (64 × 44 B) into a batch area of the key ring's region, and each swap's
     ;; epoch takes the next unserved slice. THE BOUND: key material is drawn at most 64 epochs ahead of the epoch it keys — a slice
     ;; serves `epoch` only when |epoch − the batch's draw epoch| < EEK_POOL_BATCH (64); a batch that has fallen out of
     ;; that window (epochs advanced without swaps, or a mapped slab's batch from an earlier boot) is shredded unserved and
     ;; a fresh one drawn. No reuse: a slice is served to the one call whose CAS on the pool word claimed it, copied into
     ;; the ring by eek_alloc, and shredded at once; a batch's area is released by the call that counts its 64th slice done
     ;; (claimed and shredded), so no claimant reads an area a new draw has taken. Nothing outside these functions reads the pool: the
     ;; ring rows (eek_find / eek_summary, the eek-count and eek-key-hash rows) see a key only once its epoch holds it.
     ;; The word (base + ENC_EEK_POOL, i64): the batch area in the high half (0 = none drawn yet), the next unserved
     ;; slice in the low half (EEK_POOL_BATCH = all served). The shred is the crypto shred of key bytes (eek_shred's),
     ;; not a memory-reuse zero. The areas (model-migration P5, census V21) are fields of the key ring's record, as its
     ;; EEK ring entries are: written by the region's builder (eek_pool_init, before enc_root publishes the region), then
     ;; each by the protocol — a filler claims a free area by CAS of its claim word, its draw is served slice by slice, the
     ;; 64th slice counted done releases it. No allocator page holds a key draw, so W1 (a page export) never carries one;
     ;; nothing outside these functions names an area, and a claim word is the only state an area adds.
     (wasm/defn- eek_pool_word {:raw-memory true} [root_off]
       (wasm/+ (enc_base root_off) (wasm/global-get ENC_EEK_POOL)))

     ;; batch area i of the root region at root_off
     (wasm/defn- eek_batch_area {:raw-memory true} [root_off i]
       (wasm/+ (wasm/+ (enc_base root_off) (wasm/global-get ENC_EEK_BATCHES)) (wasm/* i (wasm/global-get ENC_EEK_BATCH_SIZE))))

     ;; the pool's fields of a root region just claimed, written by its builder before enc_root publishes it (rule 12: a
     ;; claimed region comes back with whatever bytes it held; a field whose first value is 0 is written 0 here): the pool
     ;; word (no batch drawn) and every batch area's claim word (free). An area's other fields are its filler's to write
     (wasm/defn- eek_pool_init {:return :none :raw-memory true} [root_off]
       (wasm/let [i :- :i32 0]
         (wasm/i64-store (eek_pool_word root_off) 0N :memory data)
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u i (wasm/global-get ENC_EEK_BATCH_N)))
             (wasm/i32-store (wasm/+ (eek_batch_area root_off i) (wasm/global-get ENC_EEK_BATCH_CLAIM)) 0 :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))))

     ;; eek_pool_block() → a batch area of the key ring's region (ENC_ROOT_OFF's; its draw at +ENC_EEK_BATCH_DRAW) claimed
     ;; for the caller's next batch by CAS of its claim word from free, or < 0: no ring yet, or every area in use (more
     ;; fillers and unfinished batches at once than ENC_EEK_BATCH_N) — eek_issue then keys no epoch this time, as it does
     ;; for a failed draw. The area is released by the call that counts its 64th slice done (eek_pool_shred), never freed:
     ;; no allocator, no allocation log and no scope's toss knows it
     (wasm/defn eek_pool_block {:export true :raw-memory true} []
       (wasm/let [root :- :i32 (wasm/atomic-load :i32 (wasm/global-get ENC_ROOT_OFF))
               a :- :i32 0
               i :- :i32 0]
         (wasm/when (wasm/<=u root 1) (wasm/return -1))
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u i (wasm/global-get ENC_EEK_BATCH_N)))
             (wasm/set! a (eek_batch_area root i))
             (wasm/when (wasm/zero? (wasm/atomic-rmw-cas :i32 (wasm/+ a (wasm/global-get ENC_EEK_BATCH_CLAIM)) 0 1))
               (wasm/return a))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         -1))

     ;; slices [i, i + n) of the batch area blk shredded and counted done; the call that counts the 64th releases the area
     ;; (its claim word back to free, after the shred and the count: the next filler that claims it writes every field)
     (wasm/defn- eek_pool_shred {:return :none :raw-memory true} [blk i n]
       (wasm/let [old :- :i32 0]
         (wasm/memory-fill (wasm/+ (wasm/+ blk (wasm/global-get ENC_EEK_BATCH_DRAW)) (wasm/* i (wasm/global-get EEK_POOL_SLICE))) 0
                           (wasm/* n (wasm/global-get EEK_POOL_SLICE)) :memory data)
         (wasm/set! old (wasm/atomic-rmw-add :i32 (wasm/+ blk (wasm/global-get ENC_EEK_BATCH_DONE)) n))
         (wasm/when (wasm/= (wasm/+ old n) (wasm/global-get EEK_POOL_BATCH))
           (wasm/atomic-store :i32 (wasm/+ blk (wasm/global-get ENC_EEK_BATCH_CLAIM)) 0))))

     ;; eek_pool_issue(root_off, epoch) → 1: `epoch` has its key and IV in the ring (eek_alloc) from the pool's next
     ;; slice — no host call; 0: the pool has no slice for it (none drawn yet, all 64 served, or the batch was drawn 64 or
     ;; more epochs away — its unserved slices are then shredded here), and the caller draws a batch (eek_pool_fill).
     (wasm/defn eek_pool_issue {:export true :raw-memory true} [root_off epoch]
       (wasm/let [p :- :i32 (eek_pool_word root_off)
               w :- :i64 0
               blk :- :i32 0
               i :- :i32 0
               j :- :i32 0
               d :- :i32 0
               s :- :i32 0]
         (wasm/block got
           (wasm/loop claim
             (wasm/set! w (wasm/atomic-load :i64 p))
             (wasm/set! blk (wasm/i32-wrap-i64 (wasm/shr-u w 32)))
             (wasm/set! i (wasm/i32-wrap-i64 w))
             (wasm/when (wasm/bit-or (wasm/zero? blk) (wasm/>=u i (wasm/global-get EEK_POOL_BATCH))) (wasm/return 0))
             (wasm/br-if got (wasm/= (wasm/atomic-rmw-cas :i64 p w (wasm/+ w 1)) w))
             (wasm/br claim)))
         ;; slice i of blk is this call's alone; blk lives until its 64th slice is counted, so its header reads safely
         (wasm/set! d (wasm/- epoch (wasm/i32-load (wasm/+ blk (wasm/global-get ENC_EEK_BATCH_EPOCH)) :memory data)))
         (wasm/when (wasm/bit-or (wasm/>= d (wasm/global-get EEK_POOL_BATCH)) (wasm/<= d (wasm/- 0 (wasm/global-get EEK_POOL_BATCH))))
           ;; outside the bound: the rest of the batch (what no other call has claimed) is claimed and shredded before
           ;; this slice is counted (until then blk cannot be freed, so a word naming blk names this batch)
           (wasm/block gone
             (wasm/loop rest
               (wasm/set! w (wasm/atomic-load :i64 p))
               (wasm/br-if gone (wasm/not= (wasm/i32-wrap-i64 (wasm/shr-u w 32)) blk))
               (wasm/set! j (wasm/i32-wrap-i64 w))
               (wasm/br-if gone (wasm/>=u j (wasm/global-get EEK_POOL_BATCH)))
               (wasm/when (wasm/= (wasm/atomic-rmw-cas :i64 p w (wasm/bit-or (wasm/shl (wasm/shr-u w 32) 32)
                                                                          (wasm/i64-extend-i32-u (wasm/global-get EEK_POOL_BATCH)))) w)
                 (eek_pool_shred blk j (wasm/- (wasm/global-get EEK_POOL_BATCH) j))
                 (wasm/br gone))
               (wasm/br rest)))
           (eek_pool_shred blk i 1)
           (wasm/return 0))
         (wasm/set! s (wasm/+ (wasm/+ blk (wasm/global-get ENC_EEK_BATCH_DRAW)) (wasm/* i (wasm/global-get EEK_POOL_SLICE))))
         (wasm/drop (eek_alloc root_off epoch s (wasm/+ s 32) 0))
         (eek_pool_shred blk i 1)
         1))

     ;; eek_pool_fill(root_off, epoch, blk, errno) → 1: `epoch` has its key and IV in the ring from slice 0 of the batch
     ;; the caller drew into blk (an eek_pool_block area whose draw, 64 × 44 B at +ENC_EEK_BATCH_DRAW, one WASI
     ;; random_get filled, answering errno); the batch becomes the pool's when the pool holds no unserved slice, else
     ;; (another thread's batch got there first) its other 63 slices are shredded and the area released. 0: errno is not
     ;; 0 — a failed draw issues NO key (never a predictable one, as before the pool): whatever the host wrote is
     ;; shredded, the area released.
     (wasm/defn eek_pool_fill {:export true :raw-memory true} [root_off epoch blk errno]
       (wasm/let [p :- :i32 (eek_pool_word root_off)
               w :- :i64 0
               b :- :i32 0]
         (wasm/drop (wasm/atomic-rmw-add :i32 (wasm/global-get EEK_CNT_FILL_OFF) 1))   ;; THE SWITCHES: one per batch drawn
         (wasm/i32-store (wasm/+ blk (wasm/global-get ENC_EEK_BATCH_EPOCH)) epoch :memory data)
         (wasm/i32-store (wasm/+ blk (wasm/global-get ENC_EEK_BATCH_DONE)) 0 :memory data)
         (wasm/when (wasm/not= errno 0)
           (eek_pool_shred blk 0 (wasm/global-get EEK_POOL_BATCH))
           (wasm/return 0))
         (wasm/drop (eek_alloc root_off epoch (wasm/+ blk (wasm/global-get ENC_EEK_BATCH_DRAW))
                               (wasm/+ blk (wasm/+ (wasm/global-get ENC_EEK_BATCH_DRAW) 32)) 0))
         (wasm/memory-fill (wasm/+ blk (wasm/global-get ENC_EEK_BATCH_DRAW)) 0 (wasm/global-get EEK_POOL_SLICE) :memory data)
         (wasm/i32-store (wasm/+ blk (wasm/global-get ENC_EEK_BATCH_DONE)) 1 :memory data)
         ;; published by the CAS (seq-cst): the header and the draw are written before it
         (wasm/block lost
           (wasm/loop install
             (wasm/set! w (wasm/atomic-load :i64 p))
             (wasm/set! b (wasm/i32-wrap-i64 (wasm/shr-u w 32)))
             (wasm/br-if lost (wasm/bit-and (wasm/not= b 0) (wasm/<u (wasm/i32-wrap-i64 w) (wasm/global-get EEK_POOL_BATCH))))
             (wasm/when (wasm/= (wasm/atomic-rmw-cas :i64 p w (wasm/bit-or (wasm/shl (wasm/i64-extend-i32-u blk) 32) 1)) w)
               (wasm/return 1))
             (wasm/br install)))
         (eek_pool_shred blk 1 (wasm/- (wasm/global-get EEK_POOL_BATCH) 1))
         1))

     ;; ── HMAC-SHA256 / HKDF-SHA256 / derive_block_key ──
     ;; hmac_sha256(key_off, key_len, msg_off, msg_len, out_off): the
     ;; concatenations are staged in a per-call block (rule 12: no scratch
     ;; region; a fresh block, freed on return). msg_len is bounded by the
     ;; one-shot sha256's padding buffer (SHA_PAD_LIMIT − 73).
     (wasm/defn hmac_sha256 {:export true :raw-memory true} [key_off key_len msg_off msg_len out_off]
       (wasm/let [blk :- :i32 (alloc_block (size_to_class (wasm/+ 96 msg_len)))
               k0 :- :i32 0        ;; 32-byte (hashed or raw) key, then 64-byte padded
               i :- :i32 0
               r :- :i32 0]
         (wasm/when (wasm/< blk 0) (wasm/return blk))
         ;; blk layout: [kpad:64][msg or inner-hash:max(msg_len,32)]
         (wasm/memory-fill blk 0 64 :memory data)
         (wasm/if (wasm/>u key_len 64)
           (sha256 key_off key_len blk)
           (wasm/memory-copy blk key_off key_len :memory data))
         ;; inner: (K ^ ipad) || msg
         (wasm/set! i 0)
         (wasm/block d1 (wasm/loop n1 (wasm/br-if d1 (wasm/>=u i 64))
           (wasm/i32-store8 (wasm/+ blk i) (wasm/bit-xor (wasm/i32-load8-u (wasm/+ blk i) :memory data) 54) :memory data)
           (wasm/set! i (wasm/+ i 1)) (wasm/br n1)))
         (wasm/memory-copy (wasm/+ blk 64) msg_off msg_len :memory data)
         (sha256 blk (wasm/+ 64 msg_len) out_off)
         ;; outer: (K ^ opad) || inner_hash    (ipad ^ opad = 0x36 ^ 0x5c = 0x6a)
         (wasm/set! i 0)
         (wasm/block d2 (wasm/loop n2 (wasm/br-if d2 (wasm/>=u i 64))
           (wasm/i32-store8 (wasm/+ blk i) (wasm/bit-xor (wasm/i32-load8-u (wasm/+ blk i) :memory data) 106) :memory data)
           (wasm/set! i (wasm/+ i 1)) (wasm/br n2)))
         (wasm/memory-copy (wasm/+ blk 64) out_off 32 :memory data)
         (sha256 blk 96 out_off)
         (wasm/set! r (free_block_off blk))
         1))

     ;; hkdf_sha256(ikm_off, ikm_len, salt_off, salt_len, info_off, info_len,
     ;;             out_off, out_len) — RFC 5869 extract + expand, out_len ≤ 255·32.
     (wasm/defn hkdf_sha256 {:export true :raw-memory true} [ikm_off ikm_len salt_off salt_len info_off info_len out_off out_len]
       (wasm/let [blk :- :i32 (alloc_block (size_to_class (wasm/+ 128 info_len)))
               prk :- :i32 0
               t :- :i32 0
               tin :- :i32 0
               tlen :- :i32 0
               done :- :i32 0
               ctr :- :i32 1
               n :- :i32 0
               r :- :i32 0]
         (wasm/when (wasm/< blk 0) (wasm/return blk))
         ;; blk: [prk:32][T:32][T(i-1)||info||ctr : 32+info_len+1]
         (wasm/set! prk blk) (wasm/set! t (wasm/+ blk 32)) (wasm/set! tin (wasm/+ blk 64))
         (wasm/if (wasm/zero? salt_len)
           (wasm/do (wasm/memory-fill tin 0 32 :memory data)
                 (wasm/set! r (hmac_sha256 tin 32 ikm_off ikm_len prk)))
           (wasm/set! r (hmac_sha256 salt_off salt_len ikm_off ikm_len prk)))
         (wasm/set! tlen 0)
         (wasm/block d
           (wasm/loop nxt
             (wasm/br-if d (wasm/>=u done out_len))
             (wasm/when tlen (wasm/memory-copy tin t 32 :memory data))
             (wasm/memory-copy (wasm/+ tin tlen) info_off info_len :memory data)
             (wasm/i32-store8 (wasm/+ tin (wasm/+ tlen info_len)) ctr :memory data)
             (wasm/set! r (hmac_sha256 prk 32 tin (wasm/+ tlen (wasm/+ info_len 1)) t))
             (wasm/set! n (wasm/- out_len done))
             (wasm/when (wasm/>u n 32) (wasm/set! n 32))
             (wasm/memory-copy (wasm/+ out_off done) t n :memory data)
             (wasm/set! done (wasm/+ done n))
             (wasm/set! tlen 32)
             (wasm/set! ctr (wasm/+ ctr 1))
             (wasm/br nxt)))
         (wasm/set! r (free_block_off blk))
         1))

     ;; derive_block_key(gak_off, nonce_off, page_id, slot_idx, out_off) → 1,
     ;; or 0 for an all-zero nonce (crypto-shredded block — crypto.js
     ;; deriveBlockKey returns null). info = page_id:u16 BE ‖ slot_idx:u32 BE.
     (wasm/defn derive_block_key {:export true :raw-memory true} [gak_off nonce_off page_id slot_idx out_off]
       (wasm/let [i :- :i32 0
               nz :- :i32 0
               info :- :i32 (alloc_block 3)
               r :- :i32 0]
         (wasm/when (wasm/< info 0) (wasm/return info))
         (wasm/block d (wasm/loop nxt (wasm/br-if d (wasm/>=u i 16))
           (wasm/set! nz (wasm/bit-or nz (wasm/i32-load8-u (wasm/+ nonce_off i) :memory data)))
           (wasm/set! i (wasm/+ i 1)) (wasm/br nxt)))
         (wasm/when (wasm/zero? nz) (wasm/set! r (free_block_off info)) (wasm/return 0))
         (wasm/i32-store8 info (wasm/shr-u page_id 8) :memory data)
         (wasm/i32-store8 (wasm/+ info 1) page_id :memory data)
         (wasm/i32-store8 (wasm/+ info 2) (wasm/shr-u slot_idx 24) :memory data)
         (wasm/i32-store8 (wasm/+ info 3) (wasm/shr-u slot_idx 16) :memory data)
         (wasm/i32-store8 (wasm/+ info 4) (wasm/shr-u slot_idx 8) :memory data)
         (wasm/i32-store8 (wasm/+ info 5) slot_idx :memory data)
         (wasm/set! r (hkdf_sha256 gak_off 32 nonce_off 16 info 6 out_off 32))
         (wasm/set! r (free_block_off info))
         1))

     ;; blob_iv(block_key_off, out_off): IV = sha256(block_key)[0:16]
     ;; (crypto.js _deriveIV) — pair with aes_expand_key + aes_ctr_xor_iv for
     ;; encryptBlob / decryptBlob.
     (wasm/defn blob_iv {:export true :raw-memory true} [block_key_off out_off]
       (wasm/let [h :- :i32 (alloc_block 3)
               r :- :i32 0]
         (wasm/when (wasm/< h 0) (wasm/return h))
         (sha256 block_key_off 32 h)
         (wasm/memory-copy out_off h 16 :memory data)
         (wasm/set! r (free_block_off h))
         1))
   ])
