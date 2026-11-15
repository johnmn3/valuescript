;; hkdf.vs — HMAC-SHA256 (RFC 2104) and HKDF-SHA256 (RFC 5869) over a CALLER-OWNED work block, streaming through
;; sha256.vs (sha256_stream_init / update / final). The allocator-free twin of enc.vs's hmac_sha256 / hkdf_sha256,
;; which stage their concatenations in alloc_block blocks: this one never concatenates — the key pad, the message
;; and the counter are fed to the hash stream in turn — so it needs no allocator, no message-length bound, and no
;; import, which is what a standalone W5 module (aead_module.vs) takes. Same RFC functions, distinct names, so the
;; kernel can splice both.
;;
;; MEMORY (rules 11 + 12). Every buffer is the caller's; nothing here allocates, holds memory aside or zeroes memory
;; for reuse. The key pad is written whole before it is read (the key, then RFC 2104's zero fill to the block —
;; that fill is the pad's definition, not a scrub). The SHA-256 compression runs in sha256.vs's own fixed bands
;; (SHA_W_BASE / SHA_K_BASE — its existing single-thread contract, unchanged). Not :raw-memory, as sha256.vs is not.
;;
;; THE WORK BLOCK (HKDF_WORK_BYTES = 224, the caller's; contents unspecified after a call):
;;   [0] the key pad K0 ⊕ ipad, then K0 ⊕ opad (64) · [64] the sha256 stream state (108) · [176] T(i) (32, expand
;;   only) · [208] the counter byte (expand only)
;;
;; ── exports ────────────────────────────────────────────────────────────────────────────────────────────────────
;;   hkdf_work_bytes() -> i32                    HKDF_WORK_BYTES (224), for callers sizing `work`.
;;   hmac_sha256_cw(key, key_len, msg, msg_len, out, work) -> 1
;;                                               the 32-byte HMAC-SHA256 tag to out. A key past 64 bytes is
;;                                               hashed first (RFC 2104 §2).
;;   hkdf_sha256_extract(salt, salt_len, ikm, ikm_len, prk, work) -> 1
;;                                               PRK = HMAC(salt, IKM), 32 bytes. salt_len 0 is RFC 5869 §2.2's
;;                                               absent salt (HashLen zeros): HMAC pads a key with zeros to the
;;                                               block either way, so no special case.
;;   hkdf_sha256_expand(prk, info, info_len, out, out_len, work) -> i32
;;                                               OKM = T(1) ‖ T(2) ‖ … cut to out_len, T(i) = HMAC(PRK, T(i-1) ‖
;;                                               info ‖ i), PRK 32 bytes: 1 · -1 out_len > 255 · 32 = 8160 (RFC 5869
;;                                               §2.3's bound; out untouched).
;;   No buffer may overlap `work`; out must not overlap the key / prk (expand reads the PRK every block).

(ns vs.kernel.wasm.hkdf {:vs/lang true})

(def body
  '[
     (wasm/global HMAC_KPAD 0)            ;; 64 B the key pad
     (wasm/global HMAC_ST 64)             ;; 108 B the sha256 stream state
     (wasm/global HKDF_T 176)             ;; 32 B T(i)
     (wasm/global HKDF_CTR 208)           ;; 1 B the block counter i
     (wasm/global HKDF_WORK_BYTES 224)
     (wasm/global HKDF_MAX_OUT 8160)      ;; 255 · HashLen

     (wasm/defn hkdf_work_bytes [] (wasm/global-get HKDF_WORK_BYTES))

     ;; the 64-byte pad XORed with a byte repeated four times in w (0x36363636 makes K0 ⊕ ipad; then 0x6a6a6a6a =
     ;; ipad ⊕ opad turns it into K0 ⊕ opad)
     (wasm/defn- hmac_cw_xor_pad {:return :none} [kp w]
       (wasm/let [i :- :i32 0]
         (wasm/block done
           (wasm/loop nxt
             (wasm/br-if done (wasm/>=u i 64))
             (wasm/i32-store (wasm/+ kp i) (wasm/bit-xor (wasm/i32-load (wasm/+ kp i) :memory data) w) :memory data)
             (wasm/set! i (wasm/+ i 4))
             (wasm/br nxt)))))

     ;; K0 = the key (or sha256 of a key past 64 bytes) zero-filled to 64 bytes; the inner stream begun with
     ;; K0 ⊕ ipad. The message then goes to sha256_stream_update(work + HMAC_ST, …).
     (wasm/defn- hmac_cw_init {:return :none} [work key_off key_len]
       (wasm/let [kp :- :i32 (wasm/+ work (wasm/global-get HMAC_KPAD))
                  st :- :i32 (wasm/+ work (wasm/global-get HMAC_ST))]
         (wasm/if (wasm/>u key_len 64)
           (wasm/do
             (sha256_stream_init st)
             (sha256_stream_update st key_off key_len)
             (sha256_stream_final st kp)
             (wasm/memory-fill (wasm/+ kp 32) 0 32 :memory data))
           (wasm/do
             (wasm/memory-copy kp key_off key_len :memory data)
             (wasm/memory-fill (wasm/+ kp key_len) 0 (wasm/- 64 key_len) :memory data)))
         (hmac_cw_xor_pad kp 909522486)                         ;; 0x36363636
         (sha256_stream_init st)
         (sha256_stream_update st kp 64)))

     ;; the inner hash to out, then H((K0 ⊕ opad) ‖ inner) to out. The second update copies out's 32 bytes into
     ;; the stream's block buffer before the final writes out, so out may hold the inner hash.
     (wasm/defn- hmac_cw_final {:return :none} [work out_off]
       (wasm/let [kp :- :i32 (wasm/+ work (wasm/global-get HMAC_KPAD))
                  st :- :i32 (wasm/+ work (wasm/global-get HMAC_ST))]
         (sha256_stream_final st out_off)
         (hmac_cw_xor_pad kp 1785358954)                        ;; 0x6a6a6a6a: K0 ⊕ ipad -> K0 ⊕ opad
         (sha256_stream_init st)
         (sha256_stream_update st kp 64)
         (sha256_stream_update st out_off 32)
         (sha256_stream_final st out_off)))

     (wasm/defn hmac_sha256_cw [key_off key_len msg_off msg_len out_off work]
       (hmac_cw_init work key_off key_len)
       (sha256_stream_update (wasm/+ work (wasm/global-get HMAC_ST)) msg_off msg_len)
       (hmac_cw_final work out_off)
       1)

     (wasm/defn hkdf_sha256_extract [salt_off salt_len ikm_off ikm_len prk_off work]
       (hmac_sha256_cw salt_off salt_len ikm_off ikm_len prk_off work))

     (wasm/defn hkdf_sha256_expand [prk_off info_off info_len out_off out_len work]
       (wasm/let [st :- :i32 (wasm/+ work (wasm/global-get HMAC_ST))
                  t :- :i32 (wasm/+ work (wasm/global-get HKDF_T))
                  c :- :i32 (wasm/+ work (wasm/global-get HKDF_CTR))
                  done :- :i32 0
                  ctr :- :i32 1
                  n :- :i32 0]
         (wasm/when (wasm/>u out_len (wasm/global-get HKDF_MAX_OUT)) (wasm/return -1))
         (wasm/block fin
           (wasm/loop nxt
             (wasm/br-if fin (wasm/>=u done out_len))
             (hmac_cw_init work prk_off 32)
             (wasm/when (wasm/>u ctr 1) (sha256_stream_update st t 32))    ;; T(i-1); T(0) is empty
             (sha256_stream_update st info_off info_len)
             (wasm/i32-store8 c ctr :memory data)
             (sha256_stream_update st c 1)
             (hmac_cw_final work t)
             (wasm/set! n (wasm/- out_len done))
             (wasm/when (wasm/>u n 32) (wasm/set! n 32))
             (wasm/memory-copy (wasm/+ out_off done) t n :memory data)
             (wasm/set! done (wasm/+ done n))
             (wasm/set! ctr (wasm/+ ctr 1))
             (wasm/br nxt)))
         1))
   ])
