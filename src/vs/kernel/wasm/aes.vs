;; aes.vs — AES-256-CTR keystream for slab encryption, in the kernel.
;;
;; The operator ruling of 2026-09-03 keeps slab encryption as a supported
;; mode with BOTH routes user-selectable: K1 (ciphertext in RAM — every
;; kernel block access through the keystream) and K2 (plaintext in RAM —
;; the cipher at page-out/page-in). Both need one thing first: the cipher
;; itself, in `.vs`, in the kernel (rule 16 arm (a): a cipher is
;; computation wearing a host API; `createCipheriv` is never called from
;; `.vs`). This module is that cipher.
;;
;; BYTE-COMPATIBLE WITH EVE'S KEYSTREAM (src/vs/eve/crypto.js
;; `keystreamRangeByCID` / `_aesChunk`), so slabs and page files encrypted
;; by the JS today decrypt under the kernel tomorrow:
;;   key       = the 32-byte GAK
;;   IV(chunk) = pageCID[0..11] ‖ u32_BE(epoch ^ (chunkIdx << 8))
;;   chunk     = 8192 bytes = 512 AES blocks; the counter is the FULL 16-byte
;;               block, incremented big-endian per block (OpenSSL CTR — a
;;               carry out of the low u32 propagates into byte 11, so we
;;               increment all 16 bytes, never just the low word)
;;   keystream = AES-256-ECB(counter); ciphertext = plaintext XOR keystream
;;
;; LAYOUT / STATE. The S-box (256 B) is the module's only shared state: built
;; on first use into a claimed region and published through header slot 476
;; (the retire ring's claim/CAS-publish pattern, retire.vs rt_ring_base —
;; the loser of a publish race keeps an idle region, never an unsafe table,
;; because the table is COMPLETE before the CAS). Everything else is
;; caller-owned: the expanded key (240 B, `aes_expand_key` writes it where
;; the caller says) and the 48-byte scratch every CTR entry point takes
;; ([ctr:16][ks:16][tmp:16]) — rule 12: no module-held scratch, no arenas.
;;
;; Exports:
;;   aes_expand_key     [key_off rk_off]                 → 1  (240 B of round keys at rk_off)
;;   aes_encrypt_block  [rk_off in_off out_off tmp_off]  → 1  (one ECB block; the FIPS-197 KAT surface)
;;   aes_ctr_xor        [rk_off cid_off epoch page_off len buf_off scratch_off]
;;                      → 1  (buf[0..len) ^= keystream for page bytes [page_off, page_off+len))
;;   aes_keystream_chunk [rk_off cid_off epoch chunk_idx out_off scratch_off]
;;                      → 1  (the 8192-byte chunk eve's _aesChunk caches; the parity surface)
;;   aes_sbox_ready     []                               → table base (>0) or -1 if no region
;; All return -1 when the S-box region cannot be claimed.

(ns vs.kernel.wasm.aes {:vs/lang true})

(def body
  '[
     ;; ── header slot (alloc.vs header band 452..511; 456/460 alloc, 464/468/472 retire) ──
     (wasm/global AES_SBOX_BASE_OFF   476)
     (wasm/global AES_ROUNDS           14)     ;; AES-256
     (wasm/global AES_RK_WORDS         60)     ;; 4 * (AES_ROUNDS + 1)
     (wasm/global AES_CHUNK_SHIFT      13)     ;; 8192-byte keystream chunks (crypto.js _KS_CHUNK_SHIFT)
     (wasm/global AES_CHUNK_MASK     8191)

     ;; ── GF(2^8) helpers ──
     (wasm/defn- aes_xtime {:raw-memory true} [x]
       (wasm/bit-and (wasm/bit-xor (wasm/shl x 1)
                             (wasm/bit-and (wasm/- 0 (wasm/shr-u x 7)) 27))
                  255))

     (wasm/defn- aes_rotl8 {:raw-memory true} [x n]
       (wasm/bit-and (wasm/bit-or (wasm/shl x n) (wasm/shr-u x (wasm/- 8 n))) 255))

     ;; Build the Rijndael S-box at `base` (256 B): walk GF(2^8)* by the
     ;; generator 3 (p *= 3, q /= 3 keep p*q == 1) and apply the affine map.
     (wasm/defn- aes_build_sbox {:return :none :raw-memory true} [base]
       (wasm/let [p :- :i32 1
               q :- :i32 1
               x :- :i32 0]
         (wasm/block done
           (wasm/loop nxt
             ;; p = p * 3 in GF(2^8)
             (wasm/set! p (wasm/bit-and (wasm/bit-xor p
                                    (wasm/bit-xor (wasm/shl p 1)
                                               (wasm/bit-and (wasm/- 0 (wasm/shr-u p 7)) 27)))
                                  255))
             ;; q = q / 3 in GF(2^8)
             (wasm/set! q (wasm/bit-xor q (wasm/shl q 1)))
             (wasm/set! q (wasm/bit-xor q (wasm/shl q 2)))
             (wasm/set! q (wasm/bit-xor q (wasm/shl q 4)))
             (wasm/set! q (wasm/bit-and q 255))
             (wasm/set! q (wasm/bit-xor q (wasm/bit-and (wasm/- 0 (wasm/shr-u q 7)) 9)))
             ;; affine transform
             (wasm/set! x (wasm/bit-xor q
                         (wasm/bit-xor (aes_rotl8 q 1)
                                    (wasm/bit-xor (aes_rotl8 q 2)
                                               (wasm/bit-xor (aes_rotl8 q 3) (aes_rotl8 q 4))))))
             (wasm/i32-store8 (wasm/+ base p) (wasm/bit-xor x 99) :memory data)
             (wasm/br-if done (wasm/= p 1))
             (wasm/br nxt)))
         (wasm/i32-store8 base 99 :memory data)))

     ;; The published S-box base: claim + build + CAS-publish once per slab.
     (wasm/defn aes_sbox_ready {:export true :raw-memory true} []
       (wasm/let [base :- :i32 (wasm/atomic-load :i32 (wasm/global-get AES_SBOX_BASE_OFF))
               prev :- :i32 0]
         (wasm/when (wasm/not= base 0) (wasm/return base))
         (wasm/set! base (claim_region))
         (wasm/when (wasm/< base 0) (wasm/return -1))
         (aes_build_sbox base)
         (wasm/set! prev (wasm/atomic-rmw-cas :i32 (wasm/global-get AES_SBOX_BASE_OFF) 0 base))
         (wasm/if (wasm/= prev 0) base prev)))

     (wasm/defn- aes_sub {:raw-memory true} [sbox b]
       (wasm/i32-load8-u (wasm/+ sbox b) :memory data))

     ;; ── key expansion (FIPS-197 §5.2, Nk = 8) ──
     ;; Words are 4 consecutive bytes; w[i] lives at rk_off + 4*i.
     (wasm/defn aes_expand_key {:export true :raw-memory true} [key_off rk_off]
       (wasm/let [sbox :- :i32 (aes_sbox_ready)
               i :- :i32 8
               prev :- :i32 0
               back :- :i32 0
               dst :- :i32 0
               t0 :- :i32 0
               t1 :- :i32 0
               t2 :- :i32 0
               t3 :- :i32 0
               r :- :i32 0]
         (wasm/when (wasm/< sbox 0) (wasm/return -1))
         (wasm/memory-copy rk_off key_off 32 :memory data)
         (wasm/block done
           (wasm/loop nxt
             (wasm/br-if done (wasm/>=u i (wasm/global-get AES_RK_WORDS)))
             (wasm/set! prev (wasm/+ rk_off (wasm/* (wasm/- i 1) 4)))
             (wasm/set! back (wasm/+ rk_off (wasm/* (wasm/- i 8) 4)))
             (wasm/set! dst  (wasm/+ rk_off (wasm/* i 4)))
             (wasm/set! t0 (wasm/i32-load8-u prev :memory data))
             (wasm/set! t1 (wasm/i32-load8-u (wasm/+ prev 1) :memory data))
             (wasm/set! t2 (wasm/i32-load8-u (wasm/+ prev 2) :memory data))
             (wasm/set! t3 (wasm/i32-load8-u (wasm/+ prev 3) :memory data))
             (wasm/if (wasm/zero? (wasm/rem-u i 8))
               (wasm/do
                 ;; RotWord: [t1 t2 t3 t0]; SubWord; Rcon into byte 0
                 (wasm/set! r t0)
                 (wasm/set! t0 (aes_sub sbox t1))
                 (wasm/set! t1 (aes_sub sbox t2))
                 (wasm/set! t2 (aes_sub sbox t3))
                 (wasm/set! t3 (aes_sub sbox r))
                 (wasm/set! t0 (wasm/bit-xor t0 (wasm/shl 1 (wasm/- (wasm/div-u i 8) 1)))))
               (wasm/when (wasm/= (wasm/rem-u i 8) 4)
                 (wasm/set! t0 (aes_sub sbox t0))
                 (wasm/set! t1 (aes_sub sbox t1))
                 (wasm/set! t2 (aes_sub sbox t2))
                 (wasm/set! t3 (aes_sub sbox t3))))
             (wasm/i32-store8 dst (wasm/bit-xor t0 (wasm/i32-load8-u back :memory data)) :memory data)
             (wasm/i32-store8 (wasm/+ dst 1) (wasm/bit-xor t1 (wasm/i32-load8-u (wasm/+ back 1) :memory data)) :memory data)
             (wasm/i32-store8 (wasm/+ dst 2) (wasm/bit-xor t2 (wasm/i32-load8-u (wasm/+ back 2) :memory data)) :memory data)
             (wasm/i32-store8 (wasm/+ dst 3) (wasm/bit-xor t3 (wasm/i32-load8-u (wasm/+ back 3) :memory data)) :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))
         1))

     ;; ── round steps over a 16-byte state in memory (column-major: s[r + 4c]) ──
     (wasm/defn- aes_add_round_key {:return :none :raw-memory true} [st rk]
       (wasm/let [i :- :i32 0]
         (wasm/block done
           (wasm/loop nxt
             (wasm/br-if done (wasm/>=u i 16))
             (wasm/i32-store8 (wasm/+ st i)
                           (wasm/bit-xor (wasm/i32-load8-u (wasm/+ st i) :memory data)
                                      (wasm/i32-load8-u (wasm/+ rk i) :memory data))
                           :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))))

     (wasm/defn- aes_sub_bytes {:return :none :raw-memory true} [st sbox]
       (wasm/let [i :- :i32 0]
         (wasm/block done
           (wasm/loop nxt
             (wasm/br-if done (wasm/>=u i 16))
             (wasm/i32-store8 (wasm/+ st i) (aes_sub sbox (wasm/i32-load8-u (wasm/+ st i) :memory data)) :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br nxt)))))

     ;; ShiftRows: row r rotates left by r → new s[r+4c] = old s[r + 4((c+r) mod 4)]
     (wasm/defn- aes_shift_rows {:return :none :raw-memory true} [st tmp]
       (wasm/let [r :- :i32 0
               c :- :i32 0]
         (wasm/block done_r
           (wasm/loop nxt_r
             (wasm/br-if done_r (wasm/>=u r 4))
             (wasm/set! c 0)
             (wasm/block done_c
               (wasm/loop nxt_c
                 (wasm/br-if done_c (wasm/>=u c 4))
                 (wasm/i32-store8 (wasm/+ tmp (wasm/+ r (wasm/* c 4)))
                               (wasm/i32-load8-u (wasm/+ st (wasm/+ r (wasm/* (wasm/rem-u (wasm/+ c r) 4) 4))) :memory data)
                               :memory data)
                 (wasm/set! c (wasm/+ c 1))
                 (wasm/br nxt_c)))
             (wasm/set! r (wasm/+ r 1))
             (wasm/br nxt_r)))
         (wasm/memory-copy st tmp 16 :memory data)))

     (wasm/defn- aes_mix_columns {:return :none :raw-memory true} [st]
       (wasm/let [c :- :i32 0
               col :- :i32 0
               a0 :- :i32 0
               a1 :- :i32 0
               a2 :- :i32 0
               a3 :- :i32 0]
         (wasm/block done
           (wasm/loop nxt
             (wasm/br-if done (wasm/>=u c 4))
             (wasm/set! col (wasm/+ st (wasm/* c 4)))
             (wasm/set! a0 (wasm/i32-load8-u col :memory data))
             (wasm/set! a1 (wasm/i32-load8-u (wasm/+ col 1) :memory data))
             (wasm/set! a2 (wasm/i32-load8-u (wasm/+ col 2) :memory data))
             (wasm/set! a3 (wasm/i32-load8-u (wasm/+ col 3) :memory data))
             (wasm/i32-store8 col
                           (wasm/bit-xor (aes_xtime a0)
                                      (wasm/bit-xor (wasm/bit-xor (aes_xtime a1) a1)
                                                 (wasm/bit-xor a2 a3)))
                           :memory data)
             (wasm/i32-store8 (wasm/+ col 1)
                           (wasm/bit-xor a0
                                      (wasm/bit-xor (aes_xtime a1)
                                                 (wasm/bit-xor (wasm/bit-xor (aes_xtime a2) a2) a3)))
                           :memory data)
             (wasm/i32-store8 (wasm/+ col 2)
                           (wasm/bit-xor a0
                                      (wasm/bit-xor a1
                                                 (wasm/bit-xor (aes_xtime a2)
                                                            (wasm/bit-xor (aes_xtime a3) a3))))
                           :memory data)
             (wasm/i32-store8 (wasm/+ col 3)
                           (wasm/bit-xor (wasm/bit-xor (aes_xtime a0) a0)
                                      (wasm/bit-xor a1 (wasm/bit-xor a2 (aes_xtime a3))))
                           :memory data)
             (wasm/set! c (wasm/+ c 1))
             (wasm/br nxt)))))

     ;; One ECB block: out = AES-256(rk, in). tmp is 16 caller-owned bytes.
     (wasm/defn aes_encrypt_block {:export true :raw-memory true} [rk_off in_off out_off tmp_off]
       (wasm/let [sbox :- :i32 (aes_sbox_ready)
               round :- :i32 1]
         (wasm/when (wasm/< sbox 0) (wasm/return -1))
         (wasm/memory-copy out_off in_off 16 :memory data)
         (aes_add_round_key out_off rk_off)
         (wasm/block done
           (wasm/loop nxt
             (wasm/br-if done (wasm/>=u round (wasm/global-get AES_ROUNDS)))
             (aes_sub_bytes out_off sbox)
             (aes_shift_rows out_off tmp_off)
             (aes_mix_columns out_off)
             (aes_add_round_key out_off (wasm/+ rk_off (wasm/* round 16)))
             (wasm/set! round (wasm/+ round 1))
             (wasm/br nxt)))
         (aes_sub_bytes out_off sbox)
         (aes_shift_rows out_off tmp_off)
         (aes_add_round_key out_off (wasm/+ rk_off (wasm/* (wasm/global-get AES_ROUNDS) 16)))
         1))

     ;; ── CTR counter handling (eve's IV shape, OpenSSL's 128-bit increment) ──
     (wasm/defn- aes_ctr_iv {:return :none :raw-memory true} [ctr cid_off epoch chunk_idx]
       (wasm/let [v :- :i32 (wasm/bit-xor epoch (wasm/shl chunk_idx 8))]
         (wasm/memory-copy ctr cid_off 12 :memory data)
         (wasm/i32-store8 (wasm/+ ctr 12) (wasm/shr-u v 24) :memory data)
         (wasm/i32-store8 (wasm/+ ctr 13) (wasm/bit-and (wasm/shr-u v 16) 255) :memory data)
         (wasm/i32-store8 (wasm/+ ctr 14) (wasm/bit-and (wasm/shr-u v 8) 255) :memory data)
         (wasm/i32-store8 (wasm/+ ctr 15) (wasm/bit-and v 255) :memory data)))

     (wasm/defn- aes_ctr_inc {:return :none :raw-memory true} [ctr]
       (wasm/let [i :- :i32 15
               b :- :i32 0]
         (wasm/block done
           (wasm/loop nxt
             (wasm/set! b (wasm/bit-and (wasm/+ (wasm/i32-load8-u (wasm/+ ctr i) :memory data) 1) 255))
             (wasm/i32-store8 (wasm/+ ctr i) b :memory data)
             (wasm/br-if done (wasm/not= b 0))
             (wasm/br-if done (wasm/zero? i))
             (wasm/set! i (wasm/- i 1))
             (wasm/br nxt)))))

     ;; buf[0..len) ^= keystream(page bytes [page_off, page_off+len)).
     ;; scratch: [ctr:16][ks:16][tmp:16] caller-owned.
     (wasm/defn aes_ctr_xor {:export true :raw-memory true} [rk_off cid_off epoch page_off len buf_off scratch_off]
       (wasm/let [sbox :- :i32 (aes_sbox_ready)
               ctr :- :i32 scratch_off
               ks :- :i32 (wasm/+ scratch_off 16)
               tmp :- :i32 (wasm/+ scratch_off 32)
               i :- :i32 0
               p :- :i32 page_off
               blk :- :i32 0
               inb :- :i32 0
               n :- :i32 0
               j :- :i32 0]
         (wasm/when (wasm/< sbox 0) (wasm/return -1))
         (wasm/block done
           (wasm/loop nxt
             (wasm/br-if done (wasm/>=u i len))
             (aes_ctr_iv ctr cid_off epoch (wasm/shr-u p (wasm/global-get AES_CHUNK_SHIFT)))
             (wasm/set! blk (wasm/shr-u (wasm/bit-and p (wasm/global-get AES_CHUNK_MASK)) 4))
             (wasm/block adv_done
               (wasm/loop adv
                 (wasm/br-if adv_done (wasm/zero? blk))
                 (aes_ctr_inc ctr)
                 (wasm/set! blk (wasm/- blk 1))
                 (wasm/br adv)))
             (aes_encrypt_block rk_off ctr ks tmp)
             (wasm/set! inb (wasm/bit-and p 15))
             (wasm/set! n (wasm/- 16 inb))
             (wasm/when (wasm/>u n (wasm/- len i)) (wasm/set! n (wasm/- len i)))
             (wasm/set! j 0)
             (wasm/block x_done
               (wasm/loop x_nxt
                 (wasm/br-if x_done (wasm/>=u j n))
                 (wasm/i32-store8 (wasm/+ buf_off (wasm/+ i j))
                               (wasm/bit-xor (wasm/i32-load8-u (wasm/+ buf_off (wasm/+ i j)) :memory data)
                                          (wasm/i32-load8-u (wasm/+ ks (wasm/+ inb j)) :memory data))
                               :memory data)
                 (wasm/set! j (wasm/+ j 1))
                 (wasm/br x_nxt)))
             (wasm/set! i (wasm/+ i n))
             (wasm/set! p (wasm/+ p n))
             (wasm/br nxt)))
         1))

     ;; K-7 (2026-09-03 pivot, step A): generic-IV CTR — buf[0..len) ^=
     ;; AES-CTR keystream under the 16-byte IV at iv_off, counter starting
     ;; AT that IV (block 0 = E(iv), block 1 = E(iv+1) …; full 128-bit
     ;; increment). This is crypto.js encryptBlob / decryptBlob's cipher
     ;; (IV = sha256(blockKey)[0:16], derived by the caller); nothing about
     ;; page CIDs or epochs. scratch: [ctr:16][ks:16][tmp:16] caller-owned.
     (wasm/defn aes_ctr_xor_iv {:export true :raw-memory true} [rk_off iv_off buf_off len scratch_off]
       (wasm/let [sbox :- :i32 (aes_sbox_ready)
               ctr :- :i32 scratch_off
               ks :- :i32 (wasm/+ scratch_off 16)
               tmp :- :i32 (wasm/+ scratch_off 32)
               i :- :i32 0
               n :- :i32 0
               j :- :i32 0]
         (wasm/when (wasm/< sbox 0) (wasm/return -1))
         (wasm/memory-copy ctr iv_off 16 :memory data)
         (wasm/block done
           (wasm/loop nxt
             (wasm/br-if done (wasm/>=u i len))
             (aes_encrypt_block rk_off ctr ks tmp)
             (aes_ctr_inc ctr)
             (wasm/set! n 16)
             (wasm/when (wasm/>u n (wasm/- len i)) (wasm/set! n (wasm/- len i)))
             (wasm/set! j 0)
             (wasm/block x_done
               (wasm/loop x_nxt
                 (wasm/br-if x_done (wasm/>=u j n))
                 (wasm/i32-store8 (wasm/+ buf_off (wasm/+ i j))
                               (wasm/bit-xor (wasm/i32-load8-u (wasm/+ buf_off (wasm/+ i j)) :memory data)
                                          (wasm/i32-load8-u (wasm/+ ks j) :memory data))
                               :memory data)
                 (wasm/set! j (wasm/+ j 1))
                 (wasm/br x_nxt)))
             (wasm/set! i (wasm/+ i n))
             (wasm/br nxt)))
         1))

     ;; The full 8192-byte keystream chunk (crypto.js _aesChunk's unit).
     (wasm/defn aes_keystream_chunk {:export true :raw-memory true} [rk_off cid_off epoch chunk_idx out_off scratch_off]
       (wasm/let [sbox :- :i32 (aes_sbox_ready)
               ctr :- :i32 scratch_off
               tmp :- :i32 (wasm/+ scratch_off 32)
               b :- :i32 0]
         (wasm/when (wasm/< sbox 0) (wasm/return -1))
         (aes_ctr_iv ctr cid_off epoch chunk_idx)
         (wasm/block done
           (wasm/loop nxt
             (wasm/br-if done (wasm/>=u b 512))
             (aes_encrypt_block rk_off ctr (wasm/+ out_off (wasm/shl b 4)) tmp)
             (aes_ctr_inc ctr)
             (wasm/set! b (wasm/+ b 1))
             (wasm/br nxt)))
         1))
   ])
