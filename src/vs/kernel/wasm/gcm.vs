;; gcm.vs — AES-256-GCM (NIST SP 800-38D) in the kernel: GHASH over GF(2^128) and the GCM mode, on top of aes.vs's
;; AES-256 block function (aes_encrypt_block, aes_expand_key) and its generic-IV CTR keystream (aes_ctr_xor_iv).
;; Rule 16 arm (a): an AEAD is computation wearing a host API — WebCrypto's AES-GCM is never called from .vs.
;;
;; WHAT IT IS. 96-bit IVs only (SP 800-38D §5.2.1.1's recommended length; WebCrypto's 12-byte IV), the full 128-bit
;; tag, additional authenticated data (AAD) of any length. The sealed layout the facade builds from these exports is
;; ciphertext ‖ tag — WebCrypto's AES-GCM output — so a browser holding the same key decrypts what this encrypts.
;;   J0 = IV ‖ 0^31 ‖ 1 ·  C = GCTR_K(inc32(J0), P) ·  S = GHASH_H(A ‖ 0^v ‖ C ‖ 0^u ‖ [len A]_64 ‖ [len C]_64)
;;   T = E_K(J0) ⊕ S ·  H = E_K(0^128)
;; GCTR is aes_ctr_xor_iv from the counter block inc32(J0) = IV ‖ 0^30 ‖ 10. That keystream increments all 128 bits
;; (OpenSSL CTR); GCM's inc32 increments the low 32. They agree here: len is an i32 (< 2^31 bytes, < 2^27 blocks), so
;; the low word runs from 2 to below 2^27 + 2 and never wraps into byte 11.
;;
;; GHASH (gcm_gmul) is SP 800-38D §6.3 Algorithm 1 on two i64 halves read big-endian: 128 steps, each MASKED rather
;; than branched (Z ^= V & -(x_i); V = V >> 1 ^ (R & -(V_127))), so its time does not depend on H or the data. The
;; AES rounds are aes.vs's: a table S-box, whose lookups a co-resident cache-timing observer could in principle read.
;;
;; MEMORY (rules 11 + 12). Nothing here allocates, holds memory aside or zeroes memory for reuse; every buffer is the
;; caller's. The one shared state is aes.vs's S-box, a constants table built once (aes_sbox_ready). The CONTEXT is
;; a GCM_CTX_BYTES (400) block the caller owns — the key schedule and H, written by aes_gcm_init, plus the per-call
;; fields an encrypt / decrypt writes before it reads them. One call at a time per context (it is the call's work).
;;   [0] rk 240 (aes_expand_key) · [240] H 16 · [256] Y 16 (the GHASH accumulator) · [272] J0 16 · [288] E_K(J0),
;;   then the tag 16 · [304] the first counter block 16 · [320] aes_ctr_xor_iv's scratch 48 · [368] the length
;;   block 16 · [384] aes_encrypt_block's tmp 16
;; Every fn is :raw-memory, as aes.vs's are: its buffers are raw regions (under the kernel's K1 keystream build, the
;; same contract as aes_ctr_xor_iv's buffer).
;;
;; ── exports ────────────────────────────────────────────────────────────────────────────────────────────────────
;;   gcm_ctx_bytes() -> i32                     GCM_CTX_BYTES (400), for callers sizing a context.
;;   aes_gcm_init(key, ctx) -> i32              the key schedule of the 32-byte key and H into ctx: 1 · -1 the
;;                                              S-box region could not be had.
;;   aes_gcm_encrypt(ctx, iv, aad, aad_len, buf, len, tag) -> i32
;;                                              buf[0, len) plaintext -> ciphertext IN PLACE; the 16-byte tag to
;;                                              tag: 1 · -1 no S-box. iv: 12 bytes, fresh for every message under
;;                                              a key (a repeated (key, iv) pair forfeits both secrecy and the tag).
;;   aes_gcm_decrypt(ctx, iv, aad, aad_len, buf, len, tag) -> i32
;;                                              the tag over (aad, buf) is checked FIRST, in constant time: 1 ok,
;;                                              buf[0, len) ciphertext -> plaintext in place · 0 the tag does not
;;                                              match — buf untouched, nothing released · -1 no S-box.
;;   gcm_ghash(y, h, data, len)                 Y ← GHASH_H continued over data[0, len) (a final partial block
;;                                              zero-padded) — the validation surface for GHASH alone.
;;   For encrypt / decrypt: iv, aad, buf and tag must not overlap ctx; tag must not overlap buf.

(ns vs.kernel.wasm.gcm {:vs/lang true})

(def body
  '[
     ;; ── the context block (the caller's) ──
     (wasm/global GCM_CTX_BYTES 400)
     (wasm/global GCM_RK    0)     ;; 240 B the AES-256 round keys
     (wasm/global GCM_H   240)     ;; 16 B the hash subkey H = E_K(0^128)
     (wasm/global GCM_Y   256)     ;; 16 B the GHASH accumulator
     (wasm/global GCM_J0  272)     ;; 16 B the pre-counter block J0 = IV ‖ 0^31 ‖ 1
     (wasm/global GCM_EJ  288)     ;; 16 B E_K(J0), then the tag E_K(J0) ⊕ S
     (wasm/global GCM_CB  304)     ;; 16 B GCTR's first counter block inc32(J0)
     (wasm/global GCM_SCR 320)     ;; 48 B aes_ctr_xor_iv's [ctr:16][ks:16][tmp:16]
     (wasm/global GCM_LEN 368)     ;; 16 B [len(A)]_64 ‖ [len(C)]_64, in bits, big-endian
     (wasm/global GCM_TMP 384)     ;; 16 B aes_encrypt_block's tmp

     (wasm/defn gcm_ctx_bytes {:raw-memory true} []
       (wasm/global-get GCM_CTX_BYTES))

     ;; the big-endian number whose eight bytes x holds little-endian (wasm has no byte swap)
     (wasm/defn- gcm_bswap64 {:return :i64 :raw-memory true} [x :- :i64]
       (wasm/let [y :- :i64 x]
         (wasm/set! y (wasm/bit-or (wasm/bit-and (wasm/shr-u y 8) (wasm/i64-const "0x00ff00ff00ff00ff"))
                                   (wasm/shl (wasm/bit-and y (wasm/i64-const "0x00ff00ff00ff00ff")) 8)))
         (wasm/set! y (wasm/bit-or (wasm/bit-and (wasm/shr-u y 16) (wasm/i64-const "0x0000ffff0000ffff"))
                                   (wasm/shl (wasm/bit-and y (wasm/i64-const "0x0000ffff0000ffff")) 16)))
         (wasm/rotl y 32)))

     ;; Y ← Y • H in GF(2^128) (SP 800-38D §6.3 Algorithm 1). A block is a bit string, bit 0 the high bit of byte 0;
     ;; read as two big-endian halves, x_i is the top bit of the half being walked, V_127 the low bit of vl, and
     ;; V >> 1 carries vh's low bit into vl's top. R = 11100001 ‖ 0^120. Masks, never branches, on the bits.
     (wasm/defn- gcm_gmul {:return :none :raw-memory true} [y_off h_off]
       (wasm/let [xh :- :i64 (gcm_bswap64 (wasm/i64-load y_off :memory data))
                  xl :- :i64 (gcm_bswap64 (wasm/i64-load (wasm/+ y_off 8) :memory data))
                  vh :- :i64 (gcm_bswap64 (wasm/i64-load h_off :memory data))
                  vl :- :i64 (gcm_bswap64 (wasm/i64-load (wasm/+ h_off 8) :memory data))
                  zh :- :i64 0
                  zl :- :i64 0
                  w  :- :i64 0
                  m  :- :i64 0
                  c  :- :i64 0
                  second :- :i32 0
                  j :- :i32 0]
         (wasm/set! w xh)
         (wasm/block done
           (wasm/loop half
             (wasm/set! j 0)
             (wasm/block bits_done
               (wasm/loop bit
                 (wasm/br-if bits_done (wasm/>=u j 64))
                 (wasm/set! m (wasm/- 0 (wasm/shr-u w 63)))                 ;; all ones when x_i = 1
                 (wasm/set! zh (wasm/bit-xor zh (wasm/bit-and vh m)))
                 (wasm/set! zl (wasm/bit-xor zl (wasm/bit-and vl m)))
                 (wasm/set! c (wasm/- 0 (wasm/bit-and vl 1)))               ;; all ones when V_127 = 1
                 (wasm/set! vl (wasm/bit-or (wasm/shr-u vl 1) (wasm/shl vh 63)))
                 (wasm/set! vh (wasm/bit-xor (wasm/shr-u vh 1)
                                             (wasm/bit-and c (wasm/i64-const "0xe100000000000000"))))
                 (wasm/set! w (wasm/shl w 1))
                 (wasm/set! j (wasm/+ j 1))
                 (wasm/br bit)))
             (wasm/br-if done second)
             (wasm/set! second 1)
             (wasm/set! w xl)
             (wasm/br half)))
         (wasm/i64-store y_off (gcm_bswap64 zh) :memory data)
         (wasm/i64-store (wasm/+ y_off 8) (gcm_bswap64 zl) :memory data)))

     ;; Y ← GHASH_H continued over data[0, len): each whole 16-byte block XORed into Y (bytewise — two i64 words,
     ;; byte order immaterial to XOR), then Y ← Y • H; a final partial block XORs only its len bytes (its zero pad
     ;; leaves Y's other bytes as they are) and is multiplied the same way.
     (wasm/defn gcm_ghash {:return :none :raw-memory true} [y_off h_off data_off len]
       (wasm/let [i :- :i32 0
                  j :- :i32 0
                  n :- :i32 0]
         (wasm/block full_done
           (wasm/loop full
             (wasm/br-if full_done (wasm/<u (wasm/- len i) 16))
             (wasm/i64-store y_off
                             (wasm/bit-xor (wasm/i64-load y_off :memory data)
                                           (wasm/i64-load (wasm/+ data_off i) :memory data))
                             :memory data)
             (wasm/i64-store (wasm/+ y_off 8)
                             (wasm/bit-xor (wasm/i64-load (wasm/+ y_off 8) :memory data)
                                           (wasm/i64-load (wasm/+ data_off (wasm/+ i 8)) :memory data))
                             :memory data)
             (gcm_gmul y_off h_off)
             (wasm/set! i (wasm/+ i 16))
             (wasm/br full)))
         (wasm/set! n (wasm/- len i))
         (wasm/when n
           (wasm/block tail_done
             (wasm/loop tail
               (wasm/br-if tail_done (wasm/>=u j n))
               (wasm/i32-store8 (wasm/+ y_off j)
                                (wasm/bit-xor (wasm/i32-load8-u (wasm/+ y_off j) :memory data)
                                              (wasm/i32-load8-u (wasm/+ data_off (wasm/+ i j)) :memory data))
                                :memory data)
               (wasm/set! j (wasm/+ j 1))
               (wasm/br tail)))
           (gcm_gmul y_off h_off))))

     ;; aes_gcm_init(key, ctx): the round keys, then H = E_K(0^128) (the zero block is written into H's own slot
     ;; and encrypted in place — aes_encrypt_block copies its input to its output first).
     (wasm/defn aes_gcm_init {:raw-memory true} [key_off ctx_off]
       (wasm/let [rk :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_RK))
                  h :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_H))]
         (wasm/when (wasm/< (aes_expand_key key_off rk) 0) (wasm/return -1))
         (wasm/memory-fill h 0 16 :memory data)
         (wasm/drop (aes_encrypt_block rk h h (wasm/+ ctx_off (wasm/global-get GCM_TMP))))
         1))

     ;; the per-message fields: J0 = IV ‖ 0^31 ‖ 1, the first counter block inc32(J0), E_K(J0) and Y = 0
     (wasm/defn- gcm_prepare {:return :none :raw-memory true} [ctx_off iv_off]
       (wasm/let [j0 :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_J0))
                  cb :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_CB))]
         (wasm/memory-copy j0 iv_off 12 :memory data)
         (wasm/i32-store (wasm/+ j0 12) 16777216 :memory data)    ;; bytes 00 00 00 01
         (wasm/memory-copy cb iv_off 12 :memory data)
         (wasm/i32-store (wasm/+ cb 12) 33554432 :memory data)    ;; bytes 00 00 00 02
         (wasm/drop (aes_encrypt_block (wasm/+ ctx_off (wasm/global-get GCM_RK)) j0
                                       (wasm/+ ctx_off (wasm/global-get GCM_EJ))
                                       (wasm/+ ctx_off (wasm/global-get GCM_TMP))))
         (wasm/memory-fill (wasm/+ ctx_off (wasm/global-get GCM_Y)) 0 16 :memory data)))

     ;; the length block absorbed, then the tag E_K(J0) ⊕ S into the EJ slot
     (wasm/defn- gcm_finish {:return :none :raw-memory true} [ctx_off aad_len len]
       (wasm/let [lb :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_LEN))
                  y :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_Y))
                  ej :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_EJ))]
         (wasm/i64-store lb (gcm_bswap64 (wasm/shl (wasm/i64-extend-i32-u aad_len) 3)) :memory data)
         (wasm/i64-store (wasm/+ lb 8) (gcm_bswap64 (wasm/shl (wasm/i64-extend-i32-u len) 3)) :memory data)
         (gcm_ghash y (wasm/+ ctx_off (wasm/global-get GCM_H)) lb 16)
         (wasm/i64-store ej (wasm/bit-xor (wasm/i64-load ej :memory data) (wasm/i64-load y :memory data)) :memory data)
         (wasm/i64-store (wasm/+ ej 8)
                         (wasm/bit-xor (wasm/i64-load (wasm/+ ej 8) :memory data)
                                       (wasm/i64-load (wasm/+ y 8) :memory data))
                         :memory data)))

     ;; aes_gcm_encrypt: GCTR in place, then GHASH over the AAD and the CIPHERTEXT, then the tag
     (wasm/defn aes_gcm_encrypt {:raw-memory true} [ctx_off iv_off aad_off aad_len buf_off len tag_off]
       (wasm/let [y :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_Y))
                  h :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_H))]
         (wasm/when (wasm/< (aes_sbox_ready) 0) (wasm/return -1))
         (gcm_prepare ctx_off iv_off)
         (wasm/drop (aes_ctr_xor_iv (wasm/+ ctx_off (wasm/global-get GCM_RK)) (wasm/+ ctx_off (wasm/global-get GCM_CB))
                                    buf_off len (wasm/+ ctx_off (wasm/global-get GCM_SCR))))
         (gcm_ghash y h aad_off aad_len)
         (gcm_ghash y h buf_off len)
         (gcm_finish ctx_off aad_len len)
         (wasm/memory-copy tag_off (wasm/+ ctx_off (wasm/global-get GCM_EJ)) 16 :memory data)
         1))

     ;; aes_gcm_decrypt: the tag over (AAD, ciphertext) first; compared as two i64 XORs OR-ed together (no early
     ;; exit); only a matching tag lets GCTR run, so a forged or corrupted message releases no plaintext
     (wasm/defn aes_gcm_decrypt {:raw-memory true} [ctx_off iv_off aad_off aad_len buf_off len tag_off]
       (wasm/let [y :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_Y))
                  h :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_H))
                  ej :- :i32 (wasm/+ ctx_off (wasm/global-get GCM_EJ))
                  diff :- :i64 0]
         (wasm/when (wasm/< (aes_sbox_ready) 0) (wasm/return -1))
         (gcm_prepare ctx_off iv_off)
         (gcm_ghash y h aad_off aad_len)
         (gcm_ghash y h buf_off len)
         (gcm_finish ctx_off aad_len len)
         (wasm/set! diff (wasm/bit-or (wasm/bit-xor (wasm/i64-load ej :memory data) (wasm/i64-load tag_off :memory data))
                                      (wasm/bit-xor (wasm/i64-load (wasm/+ ej 8) :memory data)
                                                    (wasm/i64-load (wasm/+ tag_off 8) :memory data))))
         (wasm/when (wasm/not= diff 0) (wasm/return 0))
         (wasm/drop (aes_ctr_xor_iv (wasm/+ ctx_off (wasm/global-get GCM_RK)) (wasm/+ ctx_off (wasm/global-get GCM_CB))
                                    buf_off len (wasm/+ ctx_off (wasm/global-get GCM_SCR))))
         1))
   ])
