;; ed25519.vs — Ed25519 (RFC 8032 §5.1, PureEdDSA) in the kernel DSL: the field GF(2^255 − 19), the twisted Edwards
;; group in extended coordinates, scalars mod L, and the three operations. SHA-512 is sha512.vs, spliced beside this
;; body by every module that splices it (ed25519_module.vs).
;;
;; EXPORTS (all offsets absolute into `data`; w is a CALLER-OWNED work region of ED25519_WORK_BYTES = 4352 bytes,
;; 8-aligned, call-local — allocated and owned by the caller, nothing here holds one aside; rule 12):
;;   ed25519_public_key(seed, out, w)              out[0..32) := A, the public key of the 32-byte secret seed
;;                                                 (RFC 8032 §5.1.5: s = clamp(SHA-512(seed)[0..32)), A = [s]B)
;;   ed25519_sign(seed, msg, len, out, w)          out[0..64) := R ‖ S, the signature of [msg, msg+len) (§5.1.6)
;;   ed25519_verify(pub, msg, len, sig, w) → i32   1 when sig[0..64) is a valid signature of the message under the
;;                                                 32-byte public key pub, else 0 (§5.1.7, cofactorless)
;;   ed25519_scalarmult(s, pt, out, w) → i32       out[0..32) := encode([s]P), s 32 bytes little-endian (all 256 bits),
;;                                                 P = decode(pt); 0 when pt is no point (y ≥ p, no square root, x = 0
;;                                                 with the sign bit set) — eve.net.edwards's :scalarmult, variable-time
;;   ed25519_mul_add(a, pa, b, pb, out, w) → i32   out[0..32) := encode([a]P + [b]Q); 0 when either is no point —
;;                                                 eve.net.edwards's :mul-add, variable-time (the ring signature's rows)
;;   ed25519_map_to_point(u0, u1, out, w, s)       out[0..32) := encode(8·(map(u0) + map(u1))), map RFC 9380's
;;                                                 Elligator 2 to edwards25519 (G.2.1–G.2.2) over the 32-byte
;;                                                 little-endian field elements u0, u1 — hash_to_curve's steps after
;;                                                 hash_to_field (eve.net.ell2's map-to-point); s: 2048 more bytes of
;;                                                 the caller's scratch. Variable-time (public inputs)
;; No argument may overlap w; out must not overlap seed or msg (sign writes R into out before it hashes msg again).
;;
;; VERIFY (§5.1.7), in order — every refusal answers 0:
;;   1. pub's y (bit 255 dropped) must be < p (§5.1.3 step 1: a non-canonical y fails decoding);
;;   2. S = sig[32..64) as a little-endian integer must be < L (non-canonical S is rejected — no malleability);
;;   3. pub must decode to a point (§5.1.3 steps 2–3: u/v has a square root), and x = 0 with the sign bit set fails
;;      (step 4); the decoder yields −A directly (TweetNaCl's unpackneg);
;;   4. k = SHA-512(R ‖ A ‖ M) mod L over the bytes AS RECEIVED; R' = [S]B + [k](−A);
;;   5. valid iff encode(R') = sig[0..32) byte for byte. This is the cofactorless check [S]B = R + [k]A' that §5.1.7
;;      permits in place of the cofactored one, and the byte compare subsumes decoding R: R' has a canonical
;;      encoding, so a non-canonical, off-curve or x = 0 / sign-1 R can never equal it.
;;
;; TIMING. verify is NOT constant time and need not be (public inputs only). public_key and sign follow TweetNaCl's
;; branch-free structure — the field carries are arithmetic, the scalar ladder does a cswap / add / double per bit
;; with no branch or address on a secret bit, pack's final subtraction is a masked select, mod L is branch-free — so
;; no control flow or memory address depends on the seed, the scalar or the nonce. What this cannot promise: the
;; engine's own instruction timing (i64.mul is constant time on x86-64 and arm64 under wasmtime's Cranelift, but no
;; wasm spec guarantees it). Treat sign as structurally constant time, not as a hardened implementation.
;;
;; REPRESENTATION (TweetNaCl's, by design — small, branch-free, and well known): a field element is 16 signed i64
;; limbs of radix 2^16 (128 bytes, limb i at +8i), value Σ limb_i · 2^(16 i) mod p. Multiplication is schoolbook
;; (256 products, the high half folded by 38 since 2^256 ≡ 38) and two carry passes, fully unrolled into locals
;; (ed_fe_mul, generated below). Addition and subtraction are limb-wise with no carry; every value reaching a
;; multiply stays inside the bounds TweetNaCl relies on (|limb| < 2^18, products well inside i64). A point is 4
;; field elements X, Y, Z, T (512 bytes: X @0, Y @128, Z @256, T @384), x = X/Z, y = Y/Z, xy = T/Z; addition is the
;; complete a = −1 formula (add-2008-hwcd-3), used for doubling too. A scalar is 32 bytes little-endian; mod-L
;; reduction is TweetNaCl's modL over 64 signed i64 digits of radix 2^8.
;;
;; CONSTANTS are i64 immediates in code — no constants page, no fixed band: d, 2d, sqrt(−1) and the base point B
;; are written into a caller's field element by generated setters when needed (ed_fe_set_*), L's bytes come from a
;; generated lookup (ed_l). Every byte this file touches is an argument or the caller's work region (rule 11:
;; nothing per-thread, nothing shared). The limbs were derived here, not copied, by Python big integers:
;; d = −121665/121666 mod p, 2d, sqrt(−1) = 2^((p−1)/4) mod p, B = (x, 4/5) with x even (§5.1); they match
;; TweetNaCl's D, D2, I, X, Y tables limb for limb.
;;
;; THE WORK REGION (offsets into w; ED25519_WORK_BYTES = 4352 ≥ 4304 used):
;;   +0     SHA-512 state      848 B  (sha512.vs SHA512_STATE_BYTES)
;;   +848   D                   64 B  SHA-512(seed): the clamped scalar s ‖ the nonce prefix
;;   +912   R                   64 B  SHA-512(prefix ‖ M), then r = it mod L in [0..32)
;;   +976   H                   64 B  SHA-512(R ‖ A ‖ M), then k = it mod L in [0..32)
;;   +1040  A                   32 B  the encoded public key (sign)
;;   +1072  E                   32 B  the encoded R' (verify)
;;   +1104  X                  512 B  64 i64 digits for mod L
;;   +1616  P, +2128 Q, +2640 U 512 B each: points
;;   +3152  T                 1152 B  scratch: nine field elements for a point addition, or pack's / the decoder's
;;
;; Validation (the validation phase, not this file): RFC 8032 §7.1 TEST 1, 2, 3, 1024 and SHA(abc); FIPS 180-4 for
;; sha512.vs; negatives — a flipped message / R / S bit, S + L, a y ≥ p public key, an x = 0 / sign-1 public key.

(ns vs.kernel.wasm.ed25519 {:vs/lang true})

;; ── kernel-build time: the generated bodies ──────────────────────────────────────────────────────────────────────

;; field constants, 16 radix-2^16 limbs, least significant first
(def fe-d      ["0x78a3" "0x1359" "0x4dca" "0x75eb" "0xd8ab" "0x4141" "0x0a4d" "0x0070"
                "0xe898" "0x7779" "0x4079" "0x8cc7" "0xfe73" "0x2b6f" "0x6cee" "0x5203"])
(def fe-d2     ["0xf159" "0x26b2" "0x9b94" "0xebd6" "0xb156" "0x8283" "0x149a" "0x00e0"
                "0xd130" "0xeef3" "0x80f2" "0x198e" "0xfce7" "0x56df" "0xd9dc" "0x2406"])
(def fe-sqrtm1 ["0xa0b0" "0x4a0e" "0x1b27" "0xc4ee" "0xe478" "0xad2f" "0x1806" "0x2f43"
                "0xd7a7" "0x3dfb" "0x0099" "0x2b4d" "0xdf0b" "0x4fc1" "0x2480" "0x2b83"])
(def fe-bx     ["0xd51a" "0x8f25" "0x2d60" "0xc956" "0xa7b2" "0x9525" "0xc760" "0x692c"
                "0xdc5c" "0xfdd6" "0xe231" "0xc0a4" "0x53fe" "0xcd6e" "0x36d3" "0x2169"])
(def fe-by     ["0x6658" "0x6666" "0x6666" "0x6666" "0x6666" "0x6666" "0x6666" "0x6666"
                "0x6666" "0x6666" "0x6666" "0x6666" "0x6666" "0x6666" "0x6666" "0x6666"])
;; RFC 9380 G.2.1's c2 = 2^((p+3)/8) (unreduced: its value ≥ p) and G.2.2's c1 = sqrt(−486664) with sgn0 = 0 — the
;; limbs of eve.net.ell2's C2 / C1-ED, which eve's h2c_test holds to their computations
(def fe-c2     ["0xa09e" "0x4a0e" "0x1b27" "0xc4ee" "0xe478" "0xad2f" "0x1806" "0x2f43"
                "0xd7a7" "0x3dfb" "0x0099" "0x2b4d" "0xdf0b" "0x4fc1" "0x2480" "0xab83"])
(def fe-c1ed   ["0x7e06" "0xff45" "0x04aa" "0xcc6e" "0x1a82" "0x4b7d" "0xd3d1" "0xc5a1"
                "0x4f7e" "0x03fc" "0x08dc" "0xd27b" "0x06bb" "0x60a0" "0xedf4" "0x0f26"])
;; L = 2^252 + 27742317777372353535851937790883648493, little-endian bytes 0..15 (16..30 are 0, 31 is 0x10)
(def l-low     ["0xed" "0xd3" "0xf5" "0x5c" "0x1a" "0x63" "0x12" "0x58"
                "0xd6" "0x9c" "0xf7" "0xa2" "0xde" "0xf9" "0xde" "0x14"])

(defn- sym [prefix i] (symbol (str prefix i)))

(defn- ld
  "(wasm/i64-load base :offset 8k :memory data)"
  [base k]
  (if (zero? k)
    (list 'wasm/i64-load base :memory 'data)
    (list 'wasm/i64-load base :offset (* 8 k) :memory 'data)))

(defn- st
  "(wasm/i64-store base v :offset 8k :memory data)"
  [base k v]
  (if (zero? k)
    (list 'wasm/i64-store base v :memory 'data)
    (list 'wasm/i64-store base v :offset (* 8 k) :memory 'data)))

(defn- sum-of [terms]
  (reduce (fn [acc t] (list 'wasm/+ acc t)) (first terms) (rest terms)))

(defn- column
  "Σ a_i · b_j over i + j = k (the schoolbook product's column k)"
  [k]
  (sum-of (reduce (fn [acc i]
                    (let [j (- k i)]
                      (if (and (>= j 0) (<= j 15))
                        (conj acc (list 'wasm/* (sym "a" i) (sym "b" j)))
                        acc)))
                  [] (range 16))))

(defn- carry-pass
  "TweetNaCl's car25519 over the locals <t>0..<t>15 (carry local `c`): each limb to [0, 2^16), limb 15's carry
   folded into limb 0 times 38 (2^256 ≡ 38 mod p)."
  [t]
  (reduce (fn [acc i]
            (let [ti (sym t i)]
              (into acc
                [(list 'wasm/set! ti (list 'wasm/+ ti 65536))
                 (list 'wasm/set! 'c (list 'wasm/shr ti 16))
                 (if (< i 15)
                   (let [tn (sym t (+ i 1))]
                     (list 'wasm/set! tn (list 'wasm/+ tn (list 'wasm/- 'c 1))))
                   (let [t0 (sym t 0)]
                     (list 'wasm/set! t0 (list 'wasm/+ t0 (list 'wasm/* 38 (list 'wasm/- 'c 1))))))
                 (list 'wasm/set! ti (list 'wasm/- ti (list 'wasm/shl 'c 16)))])))
          [] (range 16)))

;; ed_fe_mul(po, pa, pb): po := pa · pb (TweetNaCl M). Both operands are read whole into locals first, so po may
;; alias either.
(def ^:private fe-mul-fn
  (let [loads (reduce (fn [acc i] (into acc [(sym "a" i) :- :i64 (ld 'pa i) (sym "b" i) :- :i64 (ld 'pb i)]))
                      [] (range 16))
        cols (reduce (fn [acc k] (into acc [(sym "t" k) :- :i64 (column k)])) [] (range 31))
        fold (reduce (fn [acc i]
                       (conj acc (list 'wasm/set! (sym "t" i)
                                       (list 'wasm/+ (sym "t" i) (list 'wasm/* 38 (sym "t" (+ i 16)))))))
                     [] (range 15))
        stores (reduce (fn [acc i] (conj acc (st 'po i (sym "t" i)))) [] (range 16))]
    (list 'wasm/defn- 'ed_fe_mul {:return :none} ['po 'pa 'pb]
      (apply list (into ['wasm/let (reduce into [] [loads cols ['c :- :i64 0]])]
                        (reduce into [] [fold (carry-pass "t") (carry-pass "t") stores]))))))

;; ed_fe_add / ed_fe_sub (po, pa, pb): limb-wise, no carry (TweetNaCl A / Z); po may alias either operand.
(defn- fe-lin-fn [nm op]
  (apply list (into ['wasm/defn- nm {:return :none} ['po 'pa 'pb]]
                    (reduce (fn [acc i] (conj acc (st 'po i (list op (ld 'pa i) (ld 'pb i))))) [] (range 16)))))

;; ed_fe_pack(po, pn): po[0..32) := the canonical little-endian encoding of pn (fully reduced, < p) — TweetNaCl
;; pack25519: three carry passes, then twice a trial subtraction of p whose result is selected by a mask (no branch).
(def ^:private fe-pack-fn
  (let [loads (reduce (fn [acc i] (into acc [(sym "t" i) :- :i64 (ld 'pn i)])) [] (range 16))
        ms (reduce (fn [acc i] (into acc [(sym "m" i) :- :i64 0])) [] (range 16))
        pass (reduce into []
               [[(list 'wasm/set! 'm0 (list 'wasm/- 't0 65517))]                     ;; t0 − 0xffed
                (reduce (fn [acc i]
                          (let [mi (sym "m" i) mp (sym "m" (- i 1))]
                            (into acc
                              [(list 'wasm/set! mi (list 'wasm/- (list 'wasm/- (sym "t" i) 65535)
                                                         (list 'wasm/bit-and (list 'wasm/shr mp 16) 1)))
                               (list 'wasm/set! mp (list 'wasm/bit-and mp 65535))])))
                        [] (range 1 15))
                [(list 'wasm/set! 'm15 (list 'wasm/- (list 'wasm/- 't15 32767)          ;; t15 − 0x7fff − borrow
                                             (list 'wasm/bit-and (list 'wasm/shr 'm14 16) 1)))
                 ;; c := (borrow out) − 1: all ones when t ≥ p (take m), 0 when t < p (keep t)
                 (list 'wasm/set! 'c (list 'wasm/- (list 'wasm/bit-and (list 'wasm/shr 'm15 16) 1) 1))
                 (list 'wasm/set! 'm14 (list 'wasm/bit-and 'm14 65535))]
                (reduce (fn [acc i]
                          (let [ti (sym "t" i)]
                            (conj acc (list 'wasm/set! ti
                                            (list 'wasm/bit-xor ti
                                                  (list 'wasm/bit-and 'c (list 'wasm/bit-xor ti (sym "m" i))))))))
                        [] (range 16))])
        stores (reduce (fn [acc i]
                         (conj acc (if (zero? i)
                                     (list 'wasm/i64-store16 'po 't0 :memory 'data)
                                     (list 'wasm/i64-store16 'po (sym "t" i) :offset (* 2 i) :memory 'data))))
                       [] (range 16))]
    (list 'wasm/defn- 'ed_fe_pack {:return :none} ['po 'pn]
      (apply list (into ['wasm/let (reduce into [] [loads ms ['c :- :i64 0]])]
                        (reduce into [] [(carry-pass "t") (carry-pass "t") (carry-pass "t") pass pass stores]))))))

;; ed_fe_set_<const>(po): po := the constant
(defn- fe-set-fn [nm limbs]
  (apply list (into ['wasm/defn- nm {:return :none} ['po]]
                    (reduce (fn [acc i] (conj acc (st 'po i (list 'wasm/i64-const (nth limbs i))))) [] (range 16)))))

;; ed_l(j) → L's byte j (an i64), 0 ≤ j < 32
(defn- l-tree [lo hi]
  (if (= (- hi lo) 1)
    (list 'wasm/i64-const (nth l-low lo))
    (let [mid (quot (+ lo hi) 2)]
      (list 'wasm/if (list 'wasm/<u 'j mid) (l-tree lo mid) (l-tree mid hi)))))

(def ^:private l-fn
  (list 'wasm/defn- 'ed_l {:return :i64} ['j]
    (list 'wasm/if (list 'wasm/<u 'j 16)
          (l-tree 0 16)
          (list 'wasm/if (list 'wasm/= 'j 31) (list 'wasm/i64-const "0x10") (list 'wasm/i64-const "0")))))

(def ^:private generated
  [fe-mul-fn
   (fe-lin-fn 'ed_fe_add 'wasm/+)
   (fe-lin-fn 'ed_fe_sub 'wasm/-)
   fe-pack-fn
   (fe-set-fn 'ed_fe_set_d fe-d)
   (fe-set-fn 'ed_fe_set_d2 fe-d2)
   (fe-set-fn 'ed_fe_set_sqrtm1 fe-sqrtm1)
   (fe-set-fn 'ed_fe_set_bx fe-bx)
   (fe-set-fn 'ed_fe_set_by fe-by)
   (fe-set-fn 'ed_fe_set_c2 fe-c2)
   (fe-set-fn 'ed_fe_set_c1ed fe-c1ed)
   l-fn])

(def body
  (reduce into []
    [generated
     '[
     ;; ── the work region (offsets into w; the header's table) ──
     (wasm/global ED_W_SHA 0)
     (wasm/global ED_W_D 848)
     (wasm/global ED_W_R 912)
     (wasm/global ED_W_H 976)
     (wasm/global ED_W_A 1040)
     (wasm/global ED_W_E 1072)
     (wasm/global ED_W_X 1104)
     (wasm/global ED_W_P 1616)
     (wasm/global ED_W_Q 2128)
     (wasm/global ED_W_U 2640)
     (wasm/global ED_W_T 3152)

     ;; ── the field ──

     ;; po := v (a small non-negative integer): limb 0 = v, limbs 1..15 = 0 — the value's every limb written
     (wasm/defn- ed_fe_set_small {:return :none} [po v]
       (wasm/let [k :- :i32 8]
         (wasm/i64-store po (wasm/i64-extend-i32-u v) :memory data)
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u k 128))
             (wasm/i64-store (wasm/+ po k) (wasm/i64-const "0") :memory data)
             (wasm/set! k (wasm/+ k 8))
             (wasm/br l)))))

     (wasm/defn- ed_fe_copy {:return :none} [po pa]
       (wasm/memory-copy po pa 128 :memory data))

     ;; swap the n bytes (a multiple of 8: i64 limbs) at p and q when b = 1, keep them when b = 0 — by mask, no branch
     (wasm/defn- ed_cswap {:return :none} [p q b n]
       (wasm/let [c :- :i64 (wasm/- 0 (wasm/i64-extend-i32-u b))
                  k :- :i32 0
                  x :- :i64 0
                  y :- :i64 0
                  t :- :i64 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u k n))
             (wasm/set! x (wasm/i64-load (wasm/+ p k) :memory data))
             (wasm/set! y (wasm/i64-load (wasm/+ q k) :memory data))
             (wasm/set! t (wasm/bit-and c (wasm/bit-xor x y)))
             (wasm/i64-store (wasm/+ p k) (wasm/bit-xor x t) :memory data)
             (wasm/i64-store (wasm/+ q k) (wasm/bit-xor y t) :memory data)
             (wasm/set! k (wasm/+ k 8))
             (wasm/br l)))))

     ;; po := the little-endian 255-bit integer at bytes pn[0..32) (bit 255 dropped) — TweetNaCl unpack25519
     (wasm/defn- ed_fe_unpack {:return :none} [po pn]
       (wasm/let [k :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u k 16))
             (wasm/i64-store (wasm/+ po (wasm/shl k 3)) (wasm/i64-load16-u (wasm/+ pn (wasm/shl k 1)) :memory data)
                             :memory data)
             (wasm/set! k (wasm/+ k 1))
             (wasm/br l)))
         (wasm/i64-store po (wasm/bit-and (wasm/i64-load po :offset 120 :memory data) 32767) :offset 120 :memory data)))

     ;; po := pi^(p−2) = 1/pi (0 for 0) — 254 squarings, the exponent's bits 2 and 4 clear. po must not alias pi.
     (wasm/defn- ed_fe_inv {:return :none} [po pi]
       (wasm/let [a :- :i32 253]
         (ed_fe_copy po pi)
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/< a 0))
             (ed_fe_mul po po po)
             (wasm/when (wasm/bit-and (wasm/not= a 2) (wasm/not= a 4))
               (ed_fe_mul po po pi))
             (wasm/set! a (wasm/- a 1))
             (wasm/br l)))))

     ;; po := pi^((p−5)/8) = pi^(2^252 − 3) — the decoder's square-root power. po must not alias pi.
     (wasm/defn- ed_fe_pow2523 {:return :none} [po pi]
       (wasm/let [a :- :i32 250]
         (ed_fe_copy po pi)
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/< a 0))
             (ed_fe_mul po po po)
             (wasm/when (wasm/not= a 1)
               (ed_fe_mul po po pi))
             (wasm/set! a (wasm/- a 1))
             (wasm/br l)))))

     ;; the low bit of pa's canonical encoding (x's sign); bytes: 32 bytes of scratch
     (wasm/defn- ed_fe_parity [pa bytes]
       (ed_fe_pack bytes pa)
       (wasm/bit-and (wasm/i32-load8-u bytes :memory data) 1))

     ;; 1 when the 32 bytes at x and y differ, else 0
     (wasm/defn- ed_ne32 [x y]
       (wasm/let [k :- :i32 0 acc :- :i64 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u k 32))
             (wasm/set! acc (wasm/bit-or acc (wasm/bit-xor (wasm/i64-load (wasm/+ x k) :memory data)
                                                           (wasm/i64-load (wasm/+ y k) :memory data))))
             (wasm/set! k (wasm/+ k 8))
             (wasm/br l)))
         (wasm/not= acc 0)))

     ;; 1 when pa ≠ pb as field elements (their canonical encodings differ), else 0; bytes: 64 bytes of scratch
     (wasm/defn- ed_fe_neq [pa pb bytes]
       (ed_fe_pack bytes pa)
       (ed_fe_pack (wasm/+ bytes 32) pb)
       (ed_ne32 bytes (wasm/+ bytes 32)))

     ;; ── the group: extended coordinates (X @0, Y @128, Z @256, T @384) ──

     ;; p := p + q — the complete addition for a = −1 (RFC 8032 §5.1.4; TweetNaCl add), doubling included (q may be
     ;; p: every read of p and q precedes the four writes). w: 1152 bytes of scratch (nine field elements).
     (wasm/defn- ed_ge_add {:return :none} [p q w]
       (wasm/let [a :- :i32 w
                  b :- :i32 (wasm/+ w 128)
                  c :- :i32 (wasm/+ w 256)
                  d :- :i32 (wasm/+ w 384)
                  t :- :i32 (wasm/+ w 512)
                  e :- :i32 (wasm/+ w 640)
                  f :- :i32 (wasm/+ w 768)
                  g :- :i32 (wasm/+ w 896)
                  h :- :i32 (wasm/+ w 1024)]
         (ed_fe_sub a (wasm/+ p 128) p)               ;; A = (Y1 − X1)(Y2 − X2)
         (ed_fe_sub t (wasm/+ q 128) q)
         (ed_fe_mul a a t)
         (ed_fe_add b p (wasm/+ p 128))               ;; B = (Y1 + X1)(Y2 + X2)
         (ed_fe_add t q (wasm/+ q 128))
         (ed_fe_mul b b t)
         (ed_fe_mul c (wasm/+ p 384) (wasm/+ q 384))  ;; C = T1 · 2d · T2
         (ed_fe_set_d2 t)
         (ed_fe_mul c c t)
         (ed_fe_mul d (wasm/+ p 256) (wasm/+ q 256))  ;; D = Z1 · 2 · Z2
         (ed_fe_add d d d)
         (ed_fe_sub e b a)                            ;; E = B − A, F = D − C, G = D + C, H = B + A
         (ed_fe_sub f d c)
         (ed_fe_add g d c)
         (ed_fe_add h b a)
         (ed_fe_mul p e f)                            ;; X3 = E F, Y3 = G H, Z3 = F G, T3 = E H
         (ed_fe_mul (wasm/+ p 128) h g)
         (ed_fe_mul (wasm/+ p 256) g f)
         (ed_fe_mul (wasm/+ p 384) e h)))

     ;; r[0..32) := the encoding of point p (§5.1.2): y = Y/Z little-endian, x's low bit in bit 255. w: 1152 B scratch.
     (wasm/defn- ed_ge_pack {:return :none} [r p w]
       (ed_fe_inv (wasm/+ w 256) (wasm/+ p 256))
       (ed_fe_mul w p (wasm/+ w 256))
       (ed_fe_mul (wasm/+ w 128) (wasm/+ p 128) (wasm/+ w 256))
       (ed_fe_pack r (wasm/+ w 128))
       (wasm/i32-store8 r (wasm/bit-xor (wasm/i32-load8-u r :offset 31 :memory data)
                                        (wasm/shl (ed_fe_parity w (wasm/+ w 384)) 7))
                        :offset 31 :memory data))

     ;; p := [s]q for the 32-byte little-endian scalar s, all 256 bits — TweetNaCl's ladder: per bit, from the top,
     ;; a masked swap, q := q + p, p := 2p, the swap undone (no branch, no address on a bit). q is consumed; p must
     ;; not alias q. w: 1152 B scratch.
     (wasm/defn- ed_ge_scalarmult {:return :none} [p q s w]
       (wasm/let [i :- :i32 255 b :- :i32 0]
         (ed_fe_set_small p 0)
         (ed_fe_set_small (wasm/+ p 128) 1)
         (ed_fe_set_small (wasm/+ p 256) 1)
         (ed_fe_set_small (wasm/+ p 384) 0)
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/< i 0))
             (wasm/set! b (wasm/bit-and (wasm/shr-u (wasm/i32-load8-u (wasm/+ s (wasm/shr-u i 3)) :memory data)
                                                    (wasm/bit-and i 7))
                                        1))
             (ed_cswap p q b 512)
             (ed_ge_add q p w)
             (ed_ge_add p p w)
             (ed_cswap p q b 512)
             (wasm/set! i (wasm/- i 1))
             (wasm/br l)))))

     ;; p := [s]B; u: a 512-byte point the base point is built in (consumed); w: 1152 B scratch
     (wasm/defn- ed_ge_scalarbase {:return :none} [p s u w]
       (ed_fe_set_bx u)
       (ed_fe_set_by (wasm/+ u 128))
       (ed_fe_set_small (wasm/+ u 256) 1)
       (ed_fe_mul (wasm/+ u 384) u (wasm/+ u 128))
       (ed_ge_scalarmult p u s w))

     ;; 1 when the 255-bit y of the encoding at s (bit 255 dropped) is < p = 2^255 − 19, else 0 (§5.1.3 step 1)
     (wasm/defn- ed_y_canonical [s]
       (wasm/let [k :- :i32 1]
         (wasm/when (wasm/not= (wasm/bit-and (wasm/i32-load8-u s :offset 31 :memory data) 127) 127)
           (wasm/return 1))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u k 31))
             (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ s k) :memory data) 255)
               (wasm/return 1))
             (wasm/set! k (wasm/+ k 1))
             (wasm/br l)))
         (wasm/<u (wasm/i32-load8-u s :memory data) 237)))

     ;; r := −A for the encoding at pk (§5.1.3 steps 2–4, the result negated: TweetNaCl unpackneg) → 1, or 0 when
     ;; pk decodes to no point (u/v has no square root) or to x = 0 with the sign bit set. The caller has checked
     ;; y < p. w: 1152 B scratch.
     (wasm/defn- ed_ge_unpackneg [r pk w]
       (wasm/let [t :- :i32 w
                  chk :- :i32 (wasm/+ w 128)
                  num :- :i32 (wasm/+ w 256)
                  den :- :i32 (wasm/+ w 384)
                  den2 :- :i32 (wasm/+ w 512)
                  den4 :- :i32 (wasm/+ w 640)
                  den6 :- :i32 (wasm/+ w 768)
                  t2 :- :i32 (wasm/+ w 896)
                  bytes :- :i32 (wasm/+ w 1024)
                  x :- :i32 r
                  y :- :i32 (wasm/+ r 128)
                  z :- :i32 (wasm/+ r 256)
                  sign :- :i32 (wasm/shr-u (wasm/i32-load8-u pk :offset 31 :memory data) 7)]
         (ed_fe_set_small z 1)
         (ed_fe_unpack y pk)
         (ed_fe_mul num y y)                ;; y^2
         (ed_fe_set_d t)
         (ed_fe_mul den num t)              ;; d y^2
         (ed_fe_sub num num z)              ;; u = y^2 − 1
         (ed_fe_add den z den)              ;; v = d y^2 + 1
         (ed_fe_mul den2 den den)
         (ed_fe_mul den4 den2 den2)
         (ed_fe_mul den6 den4 den2)
         (ed_fe_mul t den6 num)
         (ed_fe_mul t t den)                ;; u v^7
         (ed_fe_pow2523 t2 t)               ;; (u v^7)^((p−5)/8)
         (ed_fe_mul t2 t2 num)
         (ed_fe_mul t2 t2 den)
         (ed_fe_mul t2 t2 den)
         (ed_fe_mul x t2 den)               ;; x = u v^3 (u v^7)^((p−5)/8)
         (ed_fe_mul chk x x)
         (ed_fe_mul chk chk den)            ;; v x^2
         (wasm/when (ed_fe_neq chk num bytes)
           (ed_fe_set_sqrtm1 t)
           (ed_fe_mul x x t))               ;; v x^2 = −u: x := x · sqrt(−1)
         (ed_fe_mul chk x x)
         (ed_fe_mul chk chk den)
         (wasm/when (ed_fe_neq chk num bytes)
           (wasm/return 0))                 ;; no square root: not a point
         (ed_fe_set_small t 0)
         (wasm/when (wasm/bit-and (wasm/zero? (ed_fe_neq x t bytes)) sign)
           (wasm/return 0))                 ;; x = 0 with the sign bit set
         (wasm/when (wasm/= (ed_fe_parity x bytes) sign)
           (ed_fe_sub x t x))               ;; the parity matches A's x: negate, for −A
         (ed_fe_mul (wasm/+ r 384) x y)
         1))

     ;; ── scalars mod L ──

     ;; 1 when the 32-byte little-endian integer at s is < L, else 0
     (wasm/defn- ed_sc_canonical [s]
       (wasm/let [k :- :i32 31 x :- :i32 0 y :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/< k 0))
             (wasm/set! x (wasm/i32-load8-u (wasm/+ s k) :memory data))
             (wasm/set! y (wasm/i32-wrap-i64 (ed_l k)))
             (wasm/when (wasm/<u x y) (wasm/return 1))
             (wasm/when (wasm/>u x y) (wasm/return 0))
             (wasm/set! k (wasm/- k 1))
             (wasm/br l)))
         0))

     ;; r[0..32) := (Σ x_i 256^i) mod L for the 64 signed i64 digits at x (512 bytes; rewritten) — TweetNaCl modL
     (wasm/defn- ed_sc_modl {:return :none} [r x]
       (wasm/let [i :- :i32 63
                  j :- :i32 0
                  carry :- :i64 0
                  xi :- :i64 0
                  v :- :i64 0]
         (wasm/block d1
           (wasm/loop l1
             (wasm/br-if d1 (wasm/< i 32))
             (wasm/set! carry (wasm/i64-const "0"))
             (wasm/set! xi (wasm/i64-load (wasm/+ x (wasm/shl i 3)) :memory data))
             (wasm/set! j (wasm/- i 32))
             (wasm/block d2
               (wasm/loop l2
                 (wasm/br-if d2 (wasm/>= j (wasm/- i 12)))
                 ;; x[j] += carry − 16 x[i] L[j − (i − 32)]
                 (wasm/set! v (wasm/+ (wasm/i64-load (wasm/+ x (wasm/shl j 3)) :memory data)
                                      (wasm/- carry (wasm/* (wasm/* 16 xi) (ed_l (wasm/- j (wasm/- i 32)))))))
                 (wasm/set! carry (wasm/shr (wasm/+ v 128) 8))
                 (wasm/i64-store (wasm/+ x (wasm/shl j 3)) (wasm/- v (wasm/shl carry 8)) :memory data)
                 (wasm/set! j (wasm/+ j 1))
                 (wasm/br l2)))
             ;; x[i − 12] += carry; x[i] := 0 (folded)
             (wasm/i64-store (wasm/+ x (wasm/shl j 3))
                             (wasm/+ (wasm/i64-load (wasm/+ x (wasm/shl j 3)) :memory data) carry) :memory data)
             (wasm/i64-store (wasm/+ x (wasm/shl i 3)) (wasm/i64-const "0") :memory data)
             (wasm/set! i (wasm/- i 1))
             (wasm/br l1)))
         (wasm/set! carry (wasm/i64-const "0"))
         (wasm/set! j 0)
         (wasm/block d3
           (wasm/loop l3
             (wasm/br-if d3 (wasm/>=u j 32))
             ;; x[j] += carry − (x[31] >> 4) L[j]
             (wasm/set! v (wasm/+ (wasm/i64-load (wasm/+ x (wasm/shl j 3)) :memory data)
                                  (wasm/- carry (wasm/* (wasm/shr (wasm/i64-load x :offset 248 :memory data) 4)
                                                        (ed_l j)))))
             (wasm/set! carry (wasm/shr v 8))
             (wasm/i64-store (wasm/+ x (wasm/shl j 3)) (wasm/bit-and v 255) :memory data)
             (wasm/set! j (wasm/+ j 1))
             (wasm/br l3)))
         (wasm/set! j 0)
         (wasm/block d4
           (wasm/loop l4
             (wasm/br-if d4 (wasm/>=u j 32))
             (wasm/i64-store (wasm/+ x (wasm/shl j 3))
                             (wasm/- (wasm/i64-load (wasm/+ x (wasm/shl j 3)) :memory data) (wasm/* carry (ed_l j)))
                             :memory data)
             (wasm/set! j (wasm/+ j 1))
             (wasm/br l4)))
         (wasm/set! i 0)
         (wasm/block d5
           (wasm/loop l5
             (wasm/br-if d5 (wasm/>=u i 32))
             (wasm/set! v (wasm/i64-load (wasm/+ x (wasm/shl i 3)) :memory data))
             (wasm/i64-store (wasm/+ x (wasm/shl (wasm/+ i 1) 3))
                             (wasm/+ (wasm/i64-load (wasm/+ x (wasm/shl (wasm/+ i 1) 3)) :memory data) (wasm/shr v 8))
                             :memory data)
             (wasm/i64-store8 (wasm/+ r i) v :memory data)   ;; r[i] = x[i] & 255
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l5)))))

     ;; r[0..32) := (the 64-byte little-endian integer at r) mod L; x: 512 bytes of scratch (TweetNaCl reduce)
     (wasm/defn- ed_sc_reduce {:return :none} [r x]
       (wasm/let [i :- :i32 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i 64))
             (wasm/i64-store (wasm/+ x (wasm/shl i 3)) (wasm/i64-load8-u (wasm/+ r i) :memory data) :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (ed_sc_modl r x)))

     ;; the secret scalar from SHA-512(seed)[0..32) (§5.1.5 step 2): clear the low 3 bits and bit 255, set bit 254
     (wasm/defn- ed_clamp {:return :none} [h]
       (wasm/i32-store8 h (wasm/bit-and (wasm/i32-load8-u h :memory data) 248) :memory data)
       (wasm/i32-store8 h (wasm/bit-or (wasm/bit-and (wasm/i32-load8-u h :offset 31 :memory data) 127) 64)
                        :offset 31 :memory data))

     ;; ── the three operations ──

     (wasm/defn ed25519_public_key {:return :none} [seed out w]
       (wasm/let [d :- :i32 (wasm/+ w (wasm/global-get ED_W_D))]
         (sha512 seed 32 d (wasm/+ w (wasm/global-get ED_W_SHA)))
         (ed_clamp d)
         (ed_ge_scalarbase (wasm/+ w (wasm/global-get ED_W_P)) d (wasm/+ w (wasm/global-get ED_W_U))
                           (wasm/+ w (wasm/global-get ED_W_T)))
         (ed_ge_pack out (wasm/+ w (wasm/global-get ED_W_P)) (wasm/+ w (wasm/global-get ED_W_T)))))

     (wasm/defn ed25519_sign {:return :none} [seed msg len out w]
       (wasm/let [st :- :i32 (wasm/+ w (wasm/global-get ED_W_SHA))
                  d :- :i32 (wasm/+ w (wasm/global-get ED_W_D))
                  r :- :i32 (wasm/+ w (wasm/global-get ED_W_R))
                  h :- :i32 (wasm/+ w (wasm/global-get ED_W_H))
                  a :- :i32 (wasm/+ w (wasm/global-get ED_W_A))
                  x :- :i32 (wasm/+ w (wasm/global-get ED_W_X))
                  p :- :i32 (wasm/+ w (wasm/global-get ED_W_P))
                  u :- :i32 (wasm/+ w (wasm/global-get ED_W_U))
                  t :- :i32 (wasm/+ w (wasm/global-get ED_W_T))
                  i :- :i32 0
                  j :- :i32 0
                  hi :- :i64 0
                  xo :- :i32 0]
         ;; s ‖ prefix = SHA-512(seed); A = [s]B
         (sha512 seed 32 d st)
         (ed_clamp d)
         (ed_ge_scalarbase p d u t)
         (ed_ge_pack a p t)
         ;; r = SHA-512(prefix ‖ M) mod L; R = [r]B → out[0..32)
         (sha512_stream_init st)
         (sha512_stream_update st (wasm/+ d 32) 32)
         (sha512_stream_update st msg len)
         (sha512_stream_final st r)
         (ed_sc_reduce r x)
         (ed_ge_scalarbase p r u t)
         (ed_ge_pack out p t)
         ;; k = SHA-512(R ‖ A ‖ M) mod L
         (sha512_stream_init st)
         (sha512_stream_update st out 32)
         (sha512_stream_update st a 32)
         (sha512_stream_update st msg len)
         (sha512_stream_final st h)
         (ed_sc_reduce h x)
         ;; S = (r + k s) mod L → out[32..64): the 64 digits r[i] (i < 32, 0 above) + Σ k[i] s[j] at i + j
         (wasm/block dz
           (wasm/loop lz
             (wasm/br-if dz (wasm/>=u i 64))
             (wasm/i64-store (wasm/+ x (wasm/shl i 3))
                             (wasm/if (wasm/<u i 32) (wasm/i64-load8-u (wasm/+ r i) :memory data) (wasm/i64-const "0"))
                             :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lz)))
         (wasm/set! i 0)
         (wasm/block di
           (wasm/loop li
             (wasm/br-if di (wasm/>=u i 32))
             (wasm/set! hi (wasm/i64-load8-u (wasm/+ h i) :memory data))
             (wasm/set! j 0)
             (wasm/block dj
               (wasm/loop lj
                 (wasm/br-if dj (wasm/>=u j 32))
                 (wasm/set! xo (wasm/+ x (wasm/shl (wasm/+ i j) 3)))
                 (wasm/i64-store xo (wasm/+ (wasm/i64-load xo :memory data)
                                            (wasm/* hi (wasm/i64-load8-u (wasm/+ d j) :memory data)))
                                 :memory data)
                 (wasm/set! j (wasm/+ j 1))
                 (wasm/br lj)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br li)))
         (ed_sc_modl (wasm/+ out 32) x)))

     (wasm/defn ed25519_verify [pub msg len sig w]
       (wasm/let [st :- :i32 (wasm/+ w (wasm/global-get ED_W_SHA))
                  h :- :i32 (wasm/+ w (wasm/global-get ED_W_H))
                  e :- :i32 (wasm/+ w (wasm/global-get ED_W_E))
                  x :- :i32 (wasm/+ w (wasm/global-get ED_W_X))
                  p :- :i32 (wasm/+ w (wasm/global-get ED_W_P))
                  q :- :i32 (wasm/+ w (wasm/global-get ED_W_Q))
                  u :- :i32 (wasm/+ w (wasm/global-get ED_W_U))
                  t :- :i32 (wasm/+ w (wasm/global-get ED_W_T))]
         (wasm/when (wasm/zero? (ed_y_canonical pub)) (wasm/return 0))
         (wasm/when (wasm/zero? (ed_sc_canonical (wasm/+ sig 32))) (wasm/return 0))
         (wasm/when (wasm/zero? (ed_ge_unpackneg q pub t)) (wasm/return 0))
         ;; k = SHA-512(R ‖ A ‖ M) mod L
         (sha512_stream_init st)
         (sha512_stream_update st sig 32)
         (sha512_stream_update st pub 32)
         (sha512_stream_update st msg len)
         (sha512_stream_final st h)
         (ed_sc_reduce h x)
         ;; R' = [k](−A) + [S]B; valid iff encode(R') = R
         (ed_ge_scalarmult p q h t)
         (ed_ge_scalarbase q (wasm/+ sig 32) u t)
         (ed_ge_add p q t)
         (ed_ge_pack e p t)
         (wasm/zero? (ed_ne32 e sig))))

     ;; ── the group rows of the crypto feature (eve.net.edwards's :scalarmult / :mul-add, which the ring signature —
     ;; eve.aegis.clsag — runs per ring member) ──

     ;; r := A, the point the encoding at pk decodes to (§5.1.3: y < p, u/v a square, not x = 0 with the sign bit set)
     ;; → 1, or 0 when it decodes to no point — eve.net.edwards's decode. unpackneg yields −A: X and T are negated back.
     ;; w: 1152 B scratch.
     (wasm/defn- ed_ge_unpack [r pk w]
       (wasm/when (wasm/zero? (ed_y_canonical pk)) (wasm/return 0))
       (wasm/when (wasm/zero? (ed_ge_unpackneg r pk w)) (wasm/return 0))
       (ed_fe_set_small w 0)
       (ed_fe_sub r w r)
       (ed_fe_sub (wasm/+ r 384) w (wasm/+ r 384))
       1)

     ;; out[0..32) := the encoding of [s]P: s the 32-byte little-endian scalar, all 256 bits (unreduced), P the point
     ;; pt decodes to → 1; 0 with out untouched when pt is no point. Variable-time (public inputs), as eve.net.edwards is.
     (wasm/defn ed25519_scalarmult [s pt out w]
       (wasm/let [p :- :i32 (wasm/+ w (wasm/global-get ED_W_P))
                  q :- :i32 (wasm/+ w (wasm/global-get ED_W_Q))
                  t :- :i32 (wasm/+ w (wasm/global-get ED_W_T))]
         (wasm/when (wasm/zero? (ed_ge_unpack q pt t)) (wasm/return 0))
         (ed_ge_scalarmult p q s t)
         (ed_ge_pack out p t)
         1))

     ;; out[0..32) := the encoding of [a]P + [b]Q: a and b 32-byte little-endian scalars (all 256 bits), P and Q the
     ;; points pa and pb decode to → 1; 0 with out untouched when either is no point. Variable-time (public inputs).
     (wasm/defn ed25519_mul_add [a pa b pb out w]
       (wasm/let [p :- :i32 (wasm/+ w (wasm/global-get ED_W_P))
                  q :- :i32 (wasm/+ w (wasm/global-get ED_W_Q))
                  u :- :i32 (wasm/+ w (wasm/global-get ED_W_U))
                  t :- :i32 (wasm/+ w (wasm/global-get ED_W_T))]
         (wasm/when (wasm/zero? (ed_ge_unpack q pa t)) (wasm/return 0))
         (ed_ge_scalarmult p q a t)
         (wasm/when (wasm/zero? (ed_ge_unpack q pb t)) (wasm/return 0))
         (ed_ge_scalarmult u q b t)
         (ed_ge_add p u t)
         (ed_ge_pack out p t)
         1))

     ;; ── hashing to the curve: RFC 9380's map for edwards25519 (G.2.1 then G.2.2), straight-line ──

     ;; p := map_to_curve_elligator2_edwards25519(u) in extended coordinates, u the field element at pu: the curve25519
     ;; map (G.2.1), then the rational map (G.2.2), its fractions kept as numerators and denominators —
     ;; X = xn·yd, Y = yn·xd, Z = xd·yd, T = xn·yn, no inversion. s: 2048 bytes of scratch (sixteen field elements,
     ;; each slot the 128 bytes after the last). The input is public (a hash of public data): the selections branch.
     (wasm/defn- ed_map_ell2 {:return :none} [p pu s]
       (wasm/let [tv1 :- :i32 s
                  tv2 :- :i32 (wasm/+ tv1 128)
                  tv3 :- :i32 (wasm/+ tv2 128)
                  xd :- :i32 (wasm/+ tv3 128)
                  x1n :- :i32 (wasm/+ xd 128)
                  gxd :- :i32 (wasm/+ x1n 128)
                  gx1 :- :i32 (wasm/+ gxd 128)
                  y11 :- :i32 (wasm/+ gx1 128)
                  y12 :- :i32 (wasm/+ y11 128)
                  y1 :- :i32 (wasm/+ y12 128)
                  x2n :- :i32 (wasm/+ y1 128)
                  y21 :- :i32 (wasm/+ x2n 128)
                  y2 :- :i32 (wasm/+ y21 128)
                  gx2 :- :i32 (wasm/+ y2 128)
                  k :- :i32 (wasm/+ gx2 128)
                  bytes :- :i32 (wasm/+ k 128)
                  py :- :i32 (wasm/+ p 128)
                  pz :- :i32 (wasm/+ py 128)
                  e3 :- :i32 0]
         ;; G.2.1: tv1 = 2u², xd = tv1 + 1, x1n = −J, gxd = xd³, gx1 = (J·tv1·x1n + xd²)·x1n
         (ed_fe_mul tv1 pu pu)
         (ed_fe_add tv1 tv1 tv1)
         (ed_fe_set_small k 1)
         (ed_fe_add xd tv1 k)
         (ed_fe_set_small k 486662)                  ;; k = J
         (ed_fe_set_small x1n 0)
         (ed_fe_sub x1n x1n k)
         (ed_fe_mul tv2 xd xd)
         (ed_fe_mul gxd tv2 xd)
         (ed_fe_mul gx1 k tv1)
         (ed_fe_mul gx1 gx1 x1n)
         (ed_fe_add gx1 gx1 tv2)
         (ed_fe_mul gx1 gx1 x1n)
         ;; tv3 = gxd², tv2 = tv3², tv3 = tv3·gxd·gx1, tv2 = tv2·tv3; y11 = tv2^c4·tv3, y12 = y11·√−1
         (ed_fe_mul tv3 gxd gxd)
         (ed_fe_mul tv2 tv3 tv3)
         (ed_fe_mul tv3 tv3 gxd)
         (ed_fe_mul tv3 tv3 gx1)
         (ed_fe_mul tv2 tv2 tv3)
         (ed_fe_pow2523 y11 tv2)
         (ed_fe_mul y11 y11 tv3)
         (ed_fe_set_sqrtm1 k)                        ;; k = √−1 from here
         (ed_fe_mul y12 y11 k)
         ;; e1 = y11²·gxd == gx1 → y1 = y11, else y12
         (ed_fe_mul tv2 y11 y11)
         (ed_fe_mul tv2 tv2 gxd)
         (ed_fe_copy y1 y12)
         (wasm/when (wasm/zero? (ed_fe_neq tv2 gx1 bytes)) (ed_fe_copy y1 y11))
         ;; x2n = x1n·tv1, y21 = y11·u·c2, y22 = y21·√−1 (into y2), gx2 = gx1·tv1; e2 = y21²·gxd == gx2 → y2 = y21
         (ed_fe_mul x2n x1n tv1)
         (ed_fe_mul y21 y11 pu)
         (ed_fe_set_c2 tv3)
         (ed_fe_mul y21 y21 tv3)
         (ed_fe_mul y2 y21 k)
         (ed_fe_mul gx2 gx1 tv1)
         (ed_fe_mul tv2 y21 y21)
         (ed_fe_mul tv2 tv2 gxd)
         (wasm/when (wasm/zero? (ed_fe_neq tv2 gx2 bytes)) (ed_fe_copy y2 y21))
         ;; e3 = y1²·gxd == gx1 → (xn, y) = (x1n, y1), else (x2n, y2) — kept in x2n and y2
         (ed_fe_mul tv2 y1 y1)
         (ed_fe_mul tv2 tv2 gxd)
         (wasm/set! e3 (wasm/zero? (ed_fe_neq tv2 gx1 bytes)))
         (wasm/when e3
           (ed_fe_copy x2n x1n)
           (ed_fe_copy y2 y1))
         ;; e4 = sgn0(y) == 1; y = −y when e3 ≠ e4
         (wasm/when (wasm/not= e3 (ed_fe_parity y2 bytes))
           (ed_fe_set_small k 0)
           (ed_fe_sub y2 k y2))
         ;; G.2.2 over (xmn, xmd, ymn, ymd) = (x2n, xd, y2, 1): xn = xmn·c1, xd' = xmd·ymn, yn = xmn − xmd,
         ;; yd = xmn + xmd (into y21, gx2, y11, y12); xd'·yd == 0 → (0, 1, 1, 1)
         (ed_fe_set_c1ed tv3)
         (ed_fe_mul y21 x2n tv3)
         (ed_fe_mul gx2 xd y2)
         (ed_fe_sub y11 x2n xd)
         (ed_fe_add y12 x2n xd)
         (ed_fe_mul tv1 gx2 y12)
         (ed_fe_set_small k 0)
         (wasm/when (wasm/zero? (ed_fe_neq tv1 k bytes))
           (ed_fe_set_small y21 0)
           (ed_fe_set_small gx2 1)
           (ed_fe_set_small y11 1)
           (ed_fe_set_small y12 1))
         ;; X = xn·yd, Y = yn·xd', Z = xd'·yd, T = xn·yn (the point's coordinates 128 bytes apart)
         (ed_fe_mul p y21 y12)
         (ed_fe_mul py y11 gx2)
         (ed_fe_mul pz gx2 y12)
         (ed_fe_mul (wasm/+ pz 128) y21 y11)))

     ;; out[0..32) := the encoding of clear_cofactor(map_to_curve(u0) + map_to_curve(u1)) — RFC 9380's edwards25519
     ;; _RO_ suites after hash_to_field: u0, u1 32-byte little-endian field elements (bit 255 dropped). w: the operation's
     ;; work region (ED25519_WORK_BYTES); s: 2048 more bytes of the caller's.
     (wasm/defn ed25519_map_to_point {:return :none} [u0 u1 out w s]
       (wasm/let [p :- :i32 (wasm/+ w (wasm/global-get ED_W_P))
                  q :- :i32 (wasm/+ w (wasm/global-get ED_W_Q))
                  u :- :i32 (wasm/+ w (wasm/global-get ED_W_U))
                  t :- :i32 (wasm/+ w (wasm/global-get ED_W_T))]
         (ed_fe_unpack u u0)
         (ed_map_ell2 p u s)
         (ed_fe_unpack u u1)
         (ed_map_ell2 q u s)
         (ed_ge_add p q t)
         (ed_ge_add p p t)
         (ed_ge_add p p t)
         (ed_ge_add p p t)
         (ed_ge_pack out p t)))
   ]]))
