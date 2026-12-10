;; xxhash.vs — xxHash3-128 on slab I/O.
;;
;; All memory goes through $data (no scratch memory), and the
;; 192-byte kSecret table is written by the module itself (no host
;; init).
;;
;; One export: xxh3_128(msg_off, msg_len, out_off) → void
;;
;; Workspace: the 192-byte kSecret lives in the slab header region
;; (XXH_SECRET_BASE 13312, init-once under XXH_INIT_FLAG via CAS —
;; immutable after init, safe to share). All MUTABLE scratch is the
;; calling thread's: xxh3_128 takes thread_word.vs thw_xxh_ws, a 128-byte
;; block made once per thread (rule 12's per-thread scratch; it was a
;; per-call alloc_block 5 / free_block_off until wave 8) and threads it
;; through as `ws`; the 0- and 1-3-byte paths take none. Layout within ws:
;;   ws+0   MUL_HI    8 B: hi-half out of mul64to128
;;   ws+8   MIX32_LO  8 B: mix32B's lo return
;;   ws+16  MIX32_HI  8 B: mix32B's hi return
;;   ws+24  ACC      64 B: 8 × i64 accumulators (long path)
;; Thread-safe by construction: no shared mutable addresses.
;;
;; Known-answer values:
;;   xxh3_128("")    → 99aa06d3014798d8 6001c324468d497f
;;   xxh3_128("abc") → 06b05ab6733a6185 78af5f94892f3950
;;
;; ;; TODO SIMD: accumulate_512's 8-lane i64 xor-mul-add loop vectorizes
;; via v128 i64x2 (four 2-lane rounds per stripe). Defer until xxhash
;; shows up in a hot-path profile.
;;

(ns vs.kernel.wasm.xxhash {:vs/lang true})

(def body
  '[
     ;; Workspace + flag.
     ;;
     ;; Layout note: these sit at 13312+, clear of SHA-256's pad
     ;; scratch. That scratch
     ;; (sha256.vs SHA_PAD_BASE = 4352) extends as far as msg_len +
     ;; padding overhead, and vec-node seal_block calls hash 8201
     ;; bytes (1 type-tag + 8200 payload) → SHA writes through
     ;; 4352 + 8265 ≈ 12617, which would overlap a region at 12288.
     ;; Starting at 13312 keeps SHA scratch and xxhash
     ;; state disjoint with margin for hamt bitmap nodes (similar
     ;; ~8 KB blocks).
     (wasm/global XXH_SECRET_BASE 13312)
     (wasm/global XXH_INIT_FLAG   13592)
     ;; Caller-owned workspace offsets (within the per-call ws block).
     (wasm/global XXH_WS_MUL_HI  0)
     (wasm/global XXH_WS_MIX_LO  8)
     (wasm/global XXH_WS_MIX_HI 16)
     (wasm/global XXH_WS_ACC    24)

     ;; xxHash primes (FPv3.0). i64 literals use the :- :i64 hint and
     ;; N suffix per the DSL's bigint-literal convention.
     ;;
     ;; N-suffix REQUIRED on every i64-context literal ≥ 2^31: a plain
     ;; Number literal round-trips the transpiler's slab as an i32 and
     ;; WRAPS — a kernel.wasm built without the suffix emitted
     ;; `i64.const -1` for the 4294967295 masks in mul64to128 (and
     ;; sign-extended these three PRIME32 globals), making xxh3_128
     ;; non-canonical for every len ≥ 4 path. Every PRIME32/PRIME64
     ;; global here carries the suffix.
     ;;
     (wasm/global PRIME32_1 :- :i64 2654435761N)
     (wasm/global PRIME32_2 :- :i64 2246822519N)
     (wasm/global PRIME32_3 :- :i64 3266489917N)
     (wasm/global PRIME64_1 :- :i64 -7046029288634856825N)
     (wasm/global PRIME64_2 :- :i64 -4417276706812531889N)
     (wasm/global PRIME64_3 :- :i64 1609587929392839161N)
     (wasm/global PRIME64_4 :- :i64 -8796714831421723037N)
     (wasm/global PRIME64_5 :- :i64 2870177450012600261N)
     (wasm/global PRIME_MX1 :- :i64 1609587791953885689N)
     (wasm/global PRIME_MX2 :- :i64 -6939452855193903323N)

     ;; Primitive readers. Inputs live in $data (msg_off path) OR in
     ;; the slab header's XXH_SECRET_BASE region (secret path); both
     ;; use :memory data.

     ;; r32: load 4 LE bytes at `off` (data), zero-extend to i64.
     (wasm/defn- r32 {:return :i64} [off]
       (wasm/i64-extend-i32-u (wasm/i32-load off :memory data)))

     ;; r64: load 8 LE bytes at `off` (data) as i64.
     (wasm/defn- r64 {:return :i64} [off]
       (wasm/i64-load off :memory data))

     ;; s64: load secret[off..off+8] as i64.
     (wasm/defn- s64 {:return :i64} [off]
       (wasm/i64-load (wasm/+ (wasm/global-get XXH_SECRET_BASE) off) :memory data))

     ;; s32: load secret[off..off+4] as zero-extended i64.
     (wasm/defn- s32 {:return :i64} [off]
       (wasm/i64-extend-i32-u
         (wasm/i32-load (wasm/+ (wasm/global-get XXH_SECRET_BASE) off) :memory data)))

     ;; 64×64→128 multiply. Returns lo; writes hi to hi_out (caller-owned).
     (wasm/defn- mul64to128 {:return :i64} [a :- :i64 b :- :i64 hi_out :- :i32]
       (wasm/let [a_lo :- :i64 (wasm/bit-and a 4294967295N)
               a_hi :- :i64 (wasm/shr-u a 32)
               b_lo :- :i64 (wasm/bit-and b 4294967295N)
               b_hi :- :i64 (wasm/shr-u b 32)
               lo_lo :- :i64 (wasm/* a_lo b_lo)
               cross1 :- :i64 (wasm/* a_hi b_lo)
               cross2 :- :i64 (wasm/* a_lo b_hi)
               hi_hi :- :i64 (wasm/* a_hi b_hi)
               carry :- :i64 0
               result_lo :- :i64 0
               result_hi :- :i64 0]
         (wasm/set! carry
           (wasm/shr-u (wasm/+ (wasm/shr-u lo_lo 32)
                         (wasm/+ (wasm/bit-and cross1 4294967295N)
                              (wasm/bit-and cross2 4294967295N)))
                    32))
         (wasm/set! result_lo (wasm/+ lo_lo (wasm/+ (wasm/shl cross1 32) (wasm/shl cross2 32))))
         (wasm/set! result_hi (wasm/+ hi_hi (wasm/+ (wasm/shr-u cross1 32)
                                           (wasm/+ (wasm/shr-u cross2 32) carry))))
         (wasm/i64-store hi_out result_hi :memory data)
         result_lo))

     ;; Fold 64-bit product's 128-bit result via xor of lo ^ hi.
     ;; THE PRODUCT IN LOCALS (P, 2026-12-10): mul64to128's arithmetic written here, its high word never stored — the low
     ;; word is the wrapping product a·b (lo_lo + cross1·2^32 + cross2·2^32 mod 2^64, the same word), the high word the
     ;; same sum of halves and carry. hi_out is no longer read or written (the signature stays: no type moves). Before,
     ;; each fold stored the high word to the thread's workspace and loaded it back, both through the keystream shim.
     ;; len4to8 and len9to16 take a product's high word as (fold ⊕ lo): lo ⊕ hi ⊕ lo = hi.
     (wasm/defn- mul128_fold64 {:return :i64} [a :- :i64 b :- :i64 hi_out :- :i32]
       (wasm/let [a_lo :- :i64 (wasm/bit-and a 4294967295N)
               a_hi :- :i64 (wasm/shr-u a 32)
               b_lo :- :i64 (wasm/bit-and b 4294967295N)
               b_hi :- :i64 (wasm/shr-u b 32)
               lo_lo :- :i64 (wasm/* a_lo b_lo)
               cross1 :- :i64 (wasm/* a_hi b_lo)
               cross2 :- :i64 (wasm/* a_lo b_hi)]
         (wasm/bit-xor (wasm/* a b)
                       (wasm/+ (wasm/* a_hi b_hi)
                               (wasm/+ (wasm/shr-u cross1 32)
                                       (wasm/+ (wasm/shr-u cross2 32)
                                               (wasm/shr-u (wasm/+ (wasm/shr-u lo_lo 32)
                                                                   (wasm/+ (wasm/bit-and cross1 4294967295N)
                                                                           (wasm/bit-and cross2 4294967295N)))
                                                           32)))))))

     ;; 32×32→64 multiply with inputs pre-masked to low 32 bits.
     (wasm/defn- m32to64 {:return :i64} [a :- :i64 b :- :i64]
       (wasm/* (wasm/bit-and a 4294967295N) (wasm/bit-and b 4294967295N)))

     ;; Byte-swap low 32 bits of an i64 (zero-extends).
     (wasm/defn- swap32 {:return :i64} [x :- :i64]
       (wasm/let [v :- :i32 (wasm/i32-wrap-i64 x)]
         (wasm/i64-extend-i32-u
           (wasm/bit-or
             (wasm/bit-or (wasm/shr-u v 24)
                       (wasm/shl (wasm/bit-and (wasm/shr-u v 16) 255) 8))
             (wasm/bit-or (wasm/shl (wasm/bit-and (wasm/shr-u v 8) 255) 16)
                       (wasm/shl (wasm/bit-and v 255) 24))))))

     ;; Byte-swap full 64 bits. (P, 2026-12-10: three mask-and-shift steps — bytes, then halfwords, then words — in place
     ;; of two swap32 calls of four shifts each; the same permutation.)
     (wasm/defn- swap64 {:return :i64} [x :- :i64]
       (wasm/set! x (wasm/bit-or (wasm/bit-and (wasm/shr-u x 8) 71777214294589695N)
                                 (wasm/shl (wasm/bit-and x 71777214294589695N) 8)))
       (wasm/set! x (wasm/bit-or (wasm/bit-and (wasm/shr-u x 16) 281470681808895N)
                                 (wasm/shl (wasm/bit-and x 281470681808895N) 16)))
       (wasm/bit-or (wasm/shr-u x 32) (wasm/shl x 32)))

     ;; XXH64 finalizer.
     (wasm/defn- xxh64_avalanche {:return :i64} [h :- :i64]
       (wasm/set! h (wasm/bit-xor h (wasm/shr-u h 33)))
       (wasm/set! h (wasm/* h (wasm/global-get PRIME64_2)))
       (wasm/set! h (wasm/bit-xor h (wasm/shr-u h 29)))
       (wasm/set! h (wasm/* h (wasm/global-get PRIME64_3)))
       (wasm/set! h (wasm/bit-xor h (wasm/shr-u h 32)))
       h)

     ;; XXH3 short-path avalanche.
     (wasm/defn- xxh3_avalanche {:return :i64} [h :- :i64]
       (wasm/set! h (wasm/bit-xor h (wasm/shr-u h 37)))
       (wasm/set! h (wasm/* h (wasm/global-get PRIME_MX1)))
       (wasm/set! h (wasm/bit-xor h (wasm/shr-u h 32)))
       h)

     ;; 16-byte mix: (in_lo ^ s_lo, in_hi ^ s_hi) → fold64
     (wasm/defn- mix16B {:return :i64} [input_off secret_off hi_out]
       (wasm/let [in_lo :- :i64 (r64 input_off)
               in_hi :- :i64 (r64 (wasm/+ input_off 8))]
         (mul128_fold64 (wasm/bit-xor in_lo (s64 secret_off))
                        (wasm/bit-xor in_hi (s64 (wasm/+ secret_off 8)))
                        hi_out)))

     ;; 32-byte mix: updates two running 64-bit accumulators (lo/hi)
     ;; via two mix16B + two cross-xor-additions. Result written to
     ;; ws+XXH_WS_MIX_LO / ws+XXH_WS_MIX_HI so the caller can read both out.
     (wasm/defn- mix32B {:return :none}
         [lo :- :i64 hi :- :i64 off1 :- :i32 off2 :- :i32 sec_off :- :i32 ws :- :i32]
       (wasm/let [hi_out :- :i32 (wasm/+ ws (wasm/global-get XXH_WS_MUL_HI))]
         (wasm/set! lo (wasm/+ lo (mix16B off1 sec_off hi_out)))
         (wasm/set! lo (wasm/bit-xor lo (wasm/+ (r64 off2) (r64 (wasm/+ off2 8)))))
         (wasm/set! hi (wasm/+ hi (mix16B off2 (wasm/+ sec_off 16) hi_out)))
         (wasm/set! hi (wasm/bit-xor hi (wasm/+ (r64 off1) (r64 (wasm/+ off1 8)))))
         (wasm/i64-store (wasm/+ ws (wasm/global-get XXH_WS_MIX_LO)) lo :memory data)
         (wasm/i64-store (wasm/+ ws (wasm/global-get XXH_WS_MIX_HI)) hi :memory data)))

     (wasm/defn- mix32B_lo {:return :i64} [ws :- :i32]
       (wasm/i64-load (wasm/+ ws (wasm/global-get XXH_WS_MIX_LO)) :memory data))

     (wasm/defn- mix32B_hi {:return :i64} [ws :- :i32]
       (wasm/i64-load (wasm/+ ws (wasm/global-get XXH_WS_MIX_HI)) :memory data))

     ;; Write the 128-bit result as 16 big-endian bytes: hi then lo.
     ;; (P, 2026-12-10: each half byte-swapped and stored as one little-endian word — the same 16 bytes, most significant
     ;; first, in two stores where the loops made sixteen, each through the keystream shim.)
     (wasm/defn- write_be {:return :none} [out :- :i32 hi :- :i64 lo :- :i64]
       (wasm/i64-store out (swap64 hi) :memory data)
       (wasm/i64-store (wasm/+ out 8) (swap64 lo) :memory data))

     ;; len = 0 path
     (wasm/defn- len0 {:return :none} [out]
       (wasm/let [lo :- :i64 (xxh64_avalanche (wasm/bit-xor (s64 64) (s64 72)))
               hi :- :i64 (xxh64_avalanche (wasm/bit-xor (s64 80) (s64 88)))]
         (write_be out hi lo)))

     ;; len = 1..3 path
     (wasm/defn- len1to3 {:return :none} [data_off len out]
       (wasm/let [c1 :- :i64 (wasm/i64-extend-i32-u
                            (wasm/i32-load8-u data_off :memory data))
               c2 :- :i64 (wasm/i64-extend-i32-u
                            (wasm/i32-load8-u (wasm/+ data_off (wasm/shr-u len 1))
                                           :memory data))
               c3 :- :i64 (wasm/i64-extend-i32-u
                            (wasm/i32-load8-u (wasm/+ data_off (wasm/- len 1))
                                           :memory data))
               combinedl :- :i64
                 (wasm/bit-and
                   (wasm/bit-or
                     (wasm/bit-or (wasm/shl c1 16) (wasm/shl c2 24))
                     (wasm/bit-or c3 (wasm/shl (wasm/i64-extend-i32-u len) 8)))
                   4294967295N)
               combinedh :- :i64
                 (wasm/i64-extend-i32-u
                   (wasm/rotl (wasm/i32-wrap-i64 (swap32 combinedl)) 13))
               lo :- :i64 (xxh64_avalanche
                            (wasm/bit-xor combinedl
                                       (wasm/bit-xor (s32 0) (s32 4))))
               hi :- :i64 (xxh64_avalanche
                            (wasm/bit-xor combinedh
                                       (wasm/bit-xor (s32 8) (s32 12))))]
         (write_be out hi lo)))

     ;; len = 4..8 path
     (wasm/defn- len4to8 {:return :none} [data_off len out ws]
       (wasm/let [input_lo :- :i64 (r32 data_off)
               input_hi :- :i64 (r32 (wasm/+ data_off (wasm/- len 4)))
               input_64 :- :i64 (wasm/bit-or input_lo (wasm/shl input_hi 32))
               keyed :- :i64 (wasm/bit-xor input_64
                                        (wasm/bit-xor (s64 16) (s64 24)))
               pm :- :i64 (wasm/+ (wasm/global-get PRIME64_1)
                                   (wasm/shl (wasm/i64-extend-i32-u len) 2))
               ;; the product in locals (mul128_fold64 above): lo the wrapping product, hi the fold ⊕ lo
               m_lo :- :i64 (wasm/* keyed pm)
               m_hi :- :i64 (wasm/bit-xor (mul128_fold64 keyed pm 0) m_lo)]
         (wasm/set! m_hi (wasm/+ m_hi (wasm/shl m_lo 1)))
         (wasm/set! m_lo (wasm/bit-xor m_lo (wasm/shr-u m_hi 3)))
         (wasm/set! m_lo (wasm/bit-xor m_lo (wasm/shr-u m_lo 35)))
         (wasm/set! m_lo (wasm/* m_lo (wasm/global-get PRIME_MX2)))
         (wasm/set! m_lo (wasm/bit-xor m_lo (wasm/shr-u m_lo 28)))
         (wasm/set! m_hi (xxh3_avalanche m_hi))
         (write_be out m_hi m_lo)))

     ;; len = 9..16 path
     (wasm/defn- len9to16 {:return :none} [data_off len out ws]
       (wasm/let [in_lo :- :i64 (r64 data_off)
               in_hi :- :i64 (r64 (wasm/+ data_off (wasm/- len 8)))
               bitflipl :- :i64 (wasm/bit-xor (s64 32) (s64 40))
               bitfliph :- :i64 (wasm/bit-xor (s64 48) (s64 56))
               m_lo :- :i64 0 m_hi :- :i64 0
               h_lo :- :i64 0 h_hi :- :i64 0
               a :- :i64 0]
         ;; the two products in locals (mul128_fold64 above): lo the wrapping product, hi the fold ⊕ lo
         (wasm/set! a (wasm/bit-xor (wasm/bit-xor in_lo in_hi) bitflipl))
         (wasm/set! m_lo (wasm/* a (wasm/global-get PRIME64_1)))
         (wasm/set! m_hi (wasm/bit-xor (mul128_fold64 a (wasm/global-get PRIME64_1) 0) m_lo))
         (wasm/set! m_lo (wasm/+ m_lo (wasm/shl (wasm/i64-extend-i32-u (wasm/- len 1)) 54)))
         (wasm/set! in_hi (wasm/bit-xor in_hi bitfliph))
         (wasm/set! m_hi (wasm/+ m_hi
                           (wasm/+ in_hi
                                (m32to64 in_hi
                                         (wasm/- (wasm/global-get PRIME32_2) 1)))))
         (wasm/set! m_lo (wasm/bit-xor m_lo (swap64 m_hi)))
         (wasm/set! h_lo (wasm/* m_lo (wasm/global-get PRIME64_2)))
         (wasm/set! h_hi (wasm/bit-xor (mul128_fold64 m_lo (wasm/global-get PRIME64_2) 0) h_lo))
         (wasm/set! h_hi (wasm/+ h_hi (wasm/* m_hi (wasm/global-get PRIME64_2))))
         (wasm/set! h_lo (xxh3_avalanche h_lo))
         (wasm/set! h_hi (xxh3_avalanche h_hi))
         (write_be out h_hi h_lo)))

     ;; len = 17..128 path
     (wasm/defn- len17to128 {:return :none} [data_off len out ws]
       (wasm/let [lo :- :i64 (wasm/* (wasm/i64-extend-i32-u len)
                               (wasm/global-get PRIME64_1))
               hi :- :i64 0
               h_lo :- :i64 0 h_hi :- :i64 0]
         (wasm/when (wasm/>u len 32)
           (wasm/when (wasm/>u len 64)
             (wasm/when (wasm/>u len 96)
               (mix32B lo hi (wasm/+ data_off 48)
                             (wasm/+ data_off (wasm/- len 64)) 96 ws)
               (wasm/set! lo (mix32B_lo ws)) (wasm/set! hi (mix32B_hi ws)))
             (mix32B lo hi (wasm/+ data_off 32)
                           (wasm/+ data_off (wasm/- len 48)) 64 ws)
             (wasm/set! lo (mix32B_lo ws)) (wasm/set! hi (mix32B_hi ws)))
           (mix32B lo hi (wasm/+ data_off 16)
                         (wasm/+ data_off (wasm/- len 32)) 32 ws)
           (wasm/set! lo (mix32B_lo ws)) (wasm/set! hi (mix32B_hi ws)))
         (mix32B lo hi data_off (wasm/+ data_off (wasm/- len 16)) 0 ws)
         (wasm/set! lo (mix32B_lo ws)) (wasm/set! hi (mix32B_hi ws))
         (wasm/set! h_lo (wasm/+ lo hi))
         (wasm/set! h_hi (wasm/+ (wasm/+ (wasm/* lo (wasm/global-get PRIME64_1))
                                (wasm/* hi (wasm/global-get PRIME64_4)))
                           (wasm/* (wasm/i64-extend-i32-u len)
                                (wasm/global-get PRIME64_2))))
         (wasm/set! h_lo (xxh3_avalanche h_lo))
         (wasm/set! h_hi (wasm/- 0 (xxh3_avalanche h_hi)))
         (write_be out h_hi h_lo)))

     ;; len = 129..240 path
     (wasm/defn- len129to240 {:return :none} [data_off len out ws]
       (wasm/let [lo :- :i64 0 hi :- :i64 0
               L :- :i64 (wasm/i64-extend-i32-u len)
               i :- :i32 0
               h_lo :- :i64 0 h_hi :- :i64 0]
         (wasm/set! lo (wasm/* L (wasm/global-get PRIME64_1)))
         (wasm/set! hi 0)
         (wasm/set! i 32)
         (wasm/block d1
           (wasm/loop l1
             (wasm/br-if d1 (wasm/>=u i 160))
             (mix32B lo hi (wasm/+ data_off (wasm/- i 32))
                           (wasm/+ data_off (wasm/- i 16))
                           (wasm/- i 32) ws)
             (wasm/set! lo (mix32B_lo ws)) (wasm/set! hi (mix32B_hi ws))
             (wasm/set! i (wasm/+ i 32))
             (wasm/br l1)))
         (wasm/set! lo (xxh3_avalanche lo))
         (wasm/set! hi (xxh3_avalanche hi))
         (wasm/set! i 160)
         (wasm/block d2
           (wasm/loop l2
             (wasm/br-if d2 (wasm/>u i len))
             (mix32B lo hi (wasm/+ data_off (wasm/- i 32))
                           (wasm/+ data_off (wasm/- i 16))
                           (wasm/- i 157) ws)
             (wasm/set! lo (mix32B_lo ws)) (wasm/set! hi (mix32B_hi ws))
             (wasm/set! i (wasm/+ i 32))
             (wasm/br l2)))
         (mix32B lo hi (wasm/+ data_off (wasm/- len 16))
                       (wasm/+ data_off (wasm/- len 32))
                       103 ws)
         (wasm/set! lo (mix32B_lo ws)) (wasm/set! hi (mix32B_hi ws))
         (wasm/set! h_lo (wasm/+ lo hi))
         (wasm/set! h_hi (wasm/+ (wasm/+ (wasm/* lo (wasm/global-get PRIME64_1))
                                (wasm/* hi (wasm/global-get PRIME64_4)))
                           (wasm/* L (wasm/global-get PRIME64_2))))
         (write_be out (wasm/- 0 (xxh3_avalanche h_hi))
                       (xxh3_avalanche h_lo))))

     ;; Long-path: initialize the 8 × i64 accumulator bank (in the caller-owned ws).
     (wasm/defn- acc_init {:return :none} [ws :- :i32]
       (wasm/let [acc :- :i32 (wasm/+ ws (wasm/global-get XXH_WS_ACC))]
         (wasm/i64-store (wasm/+ acc 0)  (wasm/global-get PRIME32_3) :memory data)
         (wasm/i64-store (wasm/+ acc 8)  (wasm/global-get PRIME64_1) :memory data)
         (wasm/i64-store (wasm/+ acc 16) (wasm/global-get PRIME64_2) :memory data)
         (wasm/i64-store (wasm/+ acc 24) (wasm/global-get PRIME64_3) :memory data)
         (wasm/i64-store (wasm/+ acc 32) (wasm/global-get PRIME64_4) :memory data)
         (wasm/i64-store (wasm/+ acc 40) (wasm/global-get PRIME32_2) :memory data)
         (wasm/i64-store (wasm/+ acc 48) (wasm/global-get PRIME64_5) :memory data)
         (wasm/i64-store (wasm/+ acc 56) (wasm/global-get PRIME32_1) :memory data)))

     ;; Process a single 64-byte stripe into the accumulator bank.
     ;; ;; TODO SIMD: 8-lane i64 xor-mul-add vectorizes via v128 i64x2.
     (wasm/defn- accumulate_512 {:return :none} [input_off secret_off ws]
       (wasm/let [i :- :i32 0
               data_val :- :i64 0
               data_key :- :i64 0
               acc_base :- :i32 (wasm/+ ws (wasm/global-get XXH_WS_ACC))
               acc_i_off :- :i32 0
               acc_pair_off :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i 8))
             (wasm/set! data_val (r64 (wasm/+ input_off (wasm/* i 8))))
             (wasm/set! data_key
               (wasm/bit-xor data_val (s64 (wasm/+ secret_off (wasm/* i 8)))))
             (wasm/set! acc_pair_off
               (wasm/+ acc_base (wasm/* (wasm/bit-xor i 1) 8)))
             (wasm/i64-store acc_pair_off
                          (wasm/+ (wasm/i64-load acc_pair_off :memory data)
                               data_val)
                          :memory data)
             (wasm/set! acc_i_off
               (wasm/+ acc_base (wasm/* i 8)))
             (wasm/i64-store acc_i_off
                          (wasm/+ (wasm/i64-load acc_i_off :memory data)
                               (m32to64 (wasm/bit-and data_key 4294967295N)
                                        (wasm/shr-u data_key 32)))
                          :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))))

     (wasm/defn- accumulate {:return :none} [input_off nb_stripes ws]
       (wasm/let [n :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u n nb_stripes))
             (accumulate_512 (wasm/+ input_off (wasm/* n 64)) (wasm/* n 8) ws)
             (wasm/set! n (wasm/+ n 1))
             (wasm/br l)))))

     (wasm/defn- scramble_acc {:return :none} [ws :- :i32]
       (wasm/let [i :- :i32 0
               acc_base :- :i32 (wasm/+ ws (wasm/global-get XXH_WS_ACC))
               acc_off :- :i32 0
               a :- :i64 0
               key :- :i64 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i 8))
             (wasm/set! acc_off
               (wasm/+ acc_base (wasm/* i 8)))
             (wasm/set! key (s64 (wasm/+ 128 (wasm/* i 8))))
             (wasm/set! a (wasm/i64-load acc_off :memory data))
             (wasm/set! a (wasm/bit-xor a (wasm/shr-u a 47)))
             (wasm/set! a (wasm/bit-xor a key))
             (wasm/set! a (wasm/* a (wasm/global-get PRIME32_1)))
             (wasm/i64-store acc_off a :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))))

     (wasm/defn- merge_accs {:return :i64} [secret_off :- :i32 start :- :i64 ws :- :i32]
       (wasm/let [result :- :i64 start
               i :- :i32 0
               a :- :i64 0
               b :- :i64 0
               acc_base :- :i32 (wasm/+ ws (wasm/global-get XXH_WS_ACC))
               hi_out :- :i32 (wasm/+ ws (wasm/global-get XXH_WS_MUL_HI))]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i 4))
             (wasm/set! a (wasm/bit-xor
                         (wasm/i64-load (wasm/+ acc_base
                                          (wasm/* i 16)) :memory data)
                         (s64 (wasm/+ secret_off (wasm/* i 16)))))
             (wasm/set! b (wasm/bit-xor
                         (wasm/i64-load (wasm/+ acc_base
                                          (wasm/+ (wasm/* i 16) 8)) :memory data)
                         (s64 (wasm/+ secret_off (wasm/+ (wasm/* i 16) 8)))))
             (wasm/set! result (wasm/+ result (mul128_fold64 a b hi_out)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (xxh3_avalanche result)))

     (wasm/defn- hash_long_loop {:return :none} [data_off len ws]
       (wasm/let [nb_blocks :- :i32 (wasm/div-u (wasm/- len 1) 1024)
               n :- :i32 0
               nb_stripes :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u n nb_blocks))
             (accumulate (wasm/+ data_off (wasm/* n 1024)) 16 ws)
             (scramble_acc ws)
             (wasm/set! n (wasm/+ n 1))
             (wasm/br l)))
         (wasm/set! nb_stripes
           (wasm/div-u (wasm/- (wasm/- len 1) (wasm/* nb_blocks 1024)) 64))
         (accumulate (wasm/+ data_off (wasm/* nb_blocks 1024)) nb_stripes ws)
         (accumulate_512 (wasm/+ data_off (wasm/- len 64)) 121 ws)))

     (wasm/defn- hash_long {:return :none} [data_off len out ws]
       (wasm/let [L :- :i64 0
               lo :- :i64 0
               hi :- :i64 0]
         (acc_init ws)
         (hash_long_loop data_off len ws)
         (wasm/set! L (wasm/i64-extend-i32-u len))
         (wasm/set! lo (merge_accs 11
                      (wasm/* L (wasm/global-get PRIME64_1)) ws))
         (wasm/set! hi (merge_accs 117
                      (wasm/bit-xor (wasm/* L (wasm/global-get PRIME64_2)) -1) ws))
         (write_be out hi lo)))

     ;; init_secret: write the canonical 192-byte xxHash3 kSecret into
     ;; $data[XXH_SECRET_BASE .. +192]. Guarded by XXH_INIT_FLAG so
     ;; the 48 i32 stores happen exactly once per slab. The atomic
     ;; CAS on the flag serializes concurrent first-time callers; the
     ;; loser spins on the flag going from "init in progress" (-1)
     ;; to "ready" (1). ;; NOTE: spinwait is bounded in practice —
     ;; init is 48 stores (~100 ns); collapse to a plain atomic-store
     ;; once SAB memory model audit passes.
     ;;
     ;; Values are the 48 little-endian i32 words of the canonical
     ;; kSecret from the xxHash reference implementation; each i32
     ;; signed-decimal value was computed once (hex-bytes → LE u32 →
     ;; i32-reinterpret) and pasted here.
     (wasm/defn- init_secret_body {:return :none} []
       (wasm/let [b :- :i32 (wasm/global-get XXH_SECRET_BASE)]
         (wasm/i32-store (wasm/+ b 0)   963444408   :memory data)
         (wasm/i32-store (wasm/+ b 4)   -1102339037 :memory data)
         (wasm/i32-store (wasm/+ b 8)   746652028   :memory data)
         (wasm/i32-store (wasm/+ b 12)  481108471   :memory data)
         (wasm/i32-store (wasm/+ b 16)  -378678050  :memory data)
         (wasm/i32-store (wasm/+ b 20)  -610824061  :memory data)
         (wasm/i32-store (wasm/+ b 24)  -1532739470 :memory data)
         (wasm/i32-store (wasm/+ b 28)  526889911   :memory data)
         (wasm/i32-store (wasm/+ b 32)  1323727307  :memory data)
         (wasm/i32-store (wasm/+ b 36)  2028323020  :memory data)
         (wasm/i32-store (wasm/+ b 40)  2110806658  :memory data)
         (wasm/i32-store (wasm/+ b 44)  561184716   :memory data)
         (wasm/i32-store (wasm/+ b 48)  1950746808  :memory data)
         (wasm/i32-store (wasm/+ b 52)  -1910225929 :memory data)
         (wasm/i32-store (wasm/+ b 56)  -426756640  :memory data)
         (wasm/i32-store (wasm/+ b 60)  1277573761  :memory data)
         (wasm/i32-store (wasm/+ b 64)  -1152243652 :memory data)
         (wasm/i32-store (wasm/+ b 68)  -889142383  :memory data)
         (wasm/i32-store (wasm/+ b 72)  -1956261752 :memory data)
         (wasm/i32-store (wasm/+ b 76)  -1557245157 :memory data)
         (wasm/i32-store (wasm/+ b 80)  -1756863375 :memory data)
         (wasm/i32-store (wasm/+ b 84)  1324944802  :memory data)
         (wasm/i32-store (wasm/+ b 88)  1190074680  :memory data)
         (wasm/i32-store (wasm/+ b 92)  -659759447  :memory data)
         (wasm/i32-store (wasm/+ b 96)  1064762024  :memory data)
         (wasm/i32-store (wasm/+ b 100) 1060412643  :memory data)
         (wasm/i32-store (wasm/+ b 104) -943989511  :memory data)
         (wasm/i32-store (wasm/+ b 108) 491719623   :memory data)
         (wasm/i32-store (wasm/+ b 112) 1272992138  :memory data)
         (wasm/i32-store (wasm/+ b 116) 827962573   :memory data)
         (wasm/i32-store (wasm/+ b 120) -914448440  :memory data)
         (wasm/i32-store (wasm/+ b 124) 1685289177  :memory data)
         (wasm/i32-store (wasm/+ b 128) -2085829142 :memory data)
         (wasm/i32-store (wasm/+ b 132) -1007955148 :memory data)
         (wasm/i32-store (wasm/+ b 136) -6258235    :memory data)
         (wasm/i32-store (wasm/+ b 140) -345828358  :memory data)
         (wasm/i32-store (wasm/+ b 144) 1373441303  :memory data)
         (wasm/i32-store (wasm/+ b 148) 1239085239  :memory data)
         (wasm/i32-store (wasm/+ b 152) 643110611   :memory data)
         (wasm/i32-store (wasm/+ b 156) -1637297111 :memory data)
         (wasm/i32-store (wasm/+ b 160) 1488852523  :memory data)
         (wasm/i32-store (wasm/+ b 164) -56539267   :memory data)
         (wasm/i32-store (wasm/+ b 168) -776406897  :memory data)
         (wasm/i32-store (wasm/+ b 172) -835596166  :memory data)
         (wasm/i32-store (wasm/+ b 176) -1891972283 :memory data)
         (wasm/i32-store (wasm/+ b 180) 671356565   :memory data)
         (wasm/i32-store (wasm/+ b 184) -889464913  :memory data)
         (wasm/i32-store (wasm/+ b 188) 2118142907  :memory data)))

     (wasm/defn- ensure_secret {:return :none} []
       (wasm/let [flag_off :- :i32 (wasm/global-get XXH_INIT_FLAG)
               cur :- :i32 (wasm/atomic-load :i32 flag_off)]
         (wasm/when (wasm/= cur 1) (wasm/return))
         ;; CAS 0 → -1 (in progress). Winner initializes; losers spin.
         (wasm/when (wasm/= (wasm/atomic-rmw-cas :i32 flag_off 0 -1) 0)
           (init_secret_body)
           (wasm/atomic-store :i32 flag_off 1)
           (wasm/return))
         ;; Lost the race. Spin until the flag flips to 1.
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/= (wasm/atomic-load :i32 flag_off) 1))
             (wasm/br l)))))

     ;; Public entry point.
     ;; xxh3_128(data_off, len, out_off) — writes a 16-byte big-endian
     ;; digest to data[out_off..out_off+16]. Ensures the kSecret is
     ;; initialized, then dispatches on length to the appropriate path,
     ;; the paths past 3 bytes over this thread's workspace (below).
     ;; Thread-safe: the workspace is the thread's own, the kSecret is
     ;; immutable after init.
     ;; THE WORKSPACE IS THE THREAD'S (wave 8, the keyword probe): `ws` is thread_word.vs thw_xxh_ws, this thread's 128-B
     ;; block made once with the tally quiet — root CLAUDE.md rule 12's per-thread scratch: (a) its one name is the
     ;; ThreadUnsafe_THW_XXH_WS global of this instance, one instance a thread; (b) it holds no value — mul64to128's high
     ;; half, mix32B's two returns and the long path's eight accumulators, raw i64 words no reader, slot or count names; (c)
     ;; every word is written before it is read in the same call (mul64to128 stores the high half its caller then loads;
     ;; mix32B stores lo / hi before mix32B_lo / _hi read them; acc_init writes the accumulators before accumulate reads
     ;; them), never zeroed; (d) kept for the instance's life, freed by nothing — the tally and the free lists never learn
     ;; of it. xxh3_128 calls nothing that hashes, so no call nests inside another on one thread. The 0- and 1-3-byte paths
     ;; take no workspace at all. MEASURED before (base pair 4ce95931, gdb samples of a keyword-probe loop, 2,000 samples,
     ;; bench/perfc/runs-2026-11-30/p1-kwprobe-stacks.txt): xxh3_128 on the stack in 24.5 % of them, its per-call
     ;; alloc_block 6.9 % and free_block_off 13.5 %, the hash itself (len1to3) 3.0 %
     (wasm/defn xxh3_128 {:return :none} [data_off len out_off]
       (ensure_secret)
       (wasm/when (wasm/zero? len)
         (wasm/do (len0 out_off) (wasm/return)))
       (wasm/when (wasm/<=u len 3)
         (wasm/do (len1to3 data_off len out_off) (wasm/return)))
       (wasm/let [ws :- :i32 (thw_xxh_ws)]
         (wasm/when (wasm/< ws 0) (wasm/return))
         (wasm/when (wasm/<=u len 8)
           (wasm/do (len4to8 data_off len out_off ws) (wasm/return)))
         (wasm/when (wasm/<=u len 16)
           (wasm/do (len9to16 data_off len out_off ws) (wasm/return)))
         (wasm/when (wasm/<=u len 128)
           (wasm/do (len17to128 data_off len out_off ws) (wasm/return)))
         (wasm/when (wasm/<=u len 240)
           (wasm/do (len129to240 data_off len out_off ws) (wasm/return)))
         (hash_long data_off len out_off ws)))
   ])

