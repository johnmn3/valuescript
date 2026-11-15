;; sha512.vs — FIPS 180-4 SHA-512 over a CALLER-OWNED state block (the hash Ed25519 is defined over, RFC 8032 §5.1;
;; ed25519.vs splices beside it).
;;
;; EXPORTS (all offsets are absolute byte offsets into `data`):
;;   sha512(msg, len, out, st)            one shot: the 64-byte digest of [msg, msg+len) at out
;;   sha512_stream_init(st)               st := the empty hash
;;   sha512_stream_update(st, msg, len)   absorb [msg, msg+len) — any split of a message across calls gives the
;;                                        one-shot's digest
;;   sha512_stream_final(st, out)         pad, write the 64-byte big-endian digest at out; CONSUMES st (re-init first)
;;
;; THE STATE BLOCK — SHA512_STATE_BYTES = 848, allocated and owned by the caller, call-local (nothing here holds one
;; aside; rule 12). Layout:
;;   st+0    H[8]     64 B  the chaining value, 8 × u64 (native little-endian words)
;;   st+64   COUNT     8 B  u64, the bytes absorbed so far (the length field is COUNT·8 as 128 bits: messages up to
;;                          2^64 − 1 bytes)
;;   st+72   BUFLEN    4 B  i32, 0..127: the pending partial block's byte count
;;   st+76   —         4 B  unused
;;   st+80   BUF     128 B  the pending partial block (message bytes, then the padding sha512_stream_final writes)
;;   st+208  W[80]   640 B  the message schedule, rewritten whole by every compression (work, part of the block)
;; The message must not overlap st; out may be anywhere outside st.
;;
;; CONSTANTS. The 80 round constants K are i64 immediates in code: sha512_k(i) is a balanced binary decision tree
;; over i (7 compares), generated below from the table `k512` at kernel-build time. The initial value is eight
;; immediates in sha512_stream_init. No constants page, no fixed band: every byte this file touches is the caller's
;; state block or the caller's message / output (thread-safe by construction, rule 11). Both tables were derived
;; here, not copied: K = the first 64 bits of the fractional parts of the cube roots of the first 80 primes, the IV
;; the same of the square roots of the first 8 (FIPS 180-4 §4.2.3, §5.3.5), by integer roots in Python.
;;
;; Known answers (FIPS 180-4 examples):
;;   sha512("")    → cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce
;;                   47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e
;;   sha512("abc") → ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a
;;                   2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f

(ns vs.kernel.wasm.sha512 {:vs/lang true})

;; K[0..80), FIPS 180-4 §4.2.3, as WAT i64 hex literals
(def k512
  ["0x428a2f98d728ae22" "0x7137449123ef65cd" "0xb5c0fbcfec4d3b2f" "0xe9b5dba58189dbbc"
   "0x3956c25bf348b538" "0x59f111f1b605d019" "0x923f82a4af194f9b" "0xab1c5ed5da6d8118"
   "0xd807aa98a3030242" "0x12835b0145706fbe" "0x243185be4ee4b28c" "0x550c7dc3d5ffb4e2"
   "0x72be5d74f27b896f" "0x80deb1fe3b1696b1" "0x9bdc06a725c71235" "0xc19bf174cf692694"
   "0xe49b69c19ef14ad2" "0xefbe4786384f25e3" "0x0fc19dc68b8cd5b5" "0x240ca1cc77ac9c65"
   "0x2de92c6f592b0275" "0x4a7484aa6ea6e483" "0x5cb0a9dcbd41fbd4" "0x76f988da831153b5"
   "0x983e5152ee66dfab" "0xa831c66d2db43210" "0xb00327c898fb213f" "0xbf597fc7beef0ee4"
   "0xc6e00bf33da88fc2" "0xd5a79147930aa725" "0x06ca6351e003826f" "0x142929670a0e6e70"
   "0x27b70a8546d22ffc" "0x2e1b21385c26c926" "0x4d2c6dfc5ac42aed" "0x53380d139d95b3df"
   "0x650a73548baf63de" "0x766a0abb3c77b2a8" "0x81c2c92e47edaee6" "0x92722c851482353b"
   "0xa2bfe8a14cf10364" "0xa81a664bbc423001" "0xc24b8b70d0f89791" "0xc76c51a30654be30"
   "0xd192e819d6ef5218" "0xd69906245565a910" "0xf40e35855771202a" "0x106aa07032bbd1b8"
   "0x19a4c116b8d2d0c8" "0x1e376c085141ab53" "0x2748774cdf8eeb99" "0x34b0bcb5e19b48a8"
   "0x391c0cb3c5c95a63" "0x4ed8aa4ae3418acb" "0x5b9cca4f7763e373" "0x682e6ff3d6b2b8a3"
   "0x748f82ee5defb2fc" "0x78a5636f43172f60" "0x84c87814a1f0ab72" "0x8cc702081a6439ec"
   "0x90befffa23631e28" "0xa4506cebde82bde9" "0xbef9a3f7b2c67915" "0xc67178f2e372532b"
   "0xca273eceea26619c" "0xd186b8c721c0c207" "0xeada7dd6cde0eb1e" "0xf57d4f7fee6ed178"
   "0x06f067aa72176fba" "0x0a637dc5a2c898a6" "0x113f9804bef90dae" "0x1b710b35131c471b"
   "0x28db77f523047d84" "0x32caab7b40c72493" "0x3c9ebe0a15c9bebc" "0x431d67c49c100d4c"
   "0x4cc5d4becb3e42b6" "0x597f299cfc657e2a" "0x5fcb6fab3ad6faec" "0x6c44198c4a475817"])

;; H(0), FIPS 180-4 §5.3.5
(def iv512
  ["0x6a09e667f3bcc908" "0xbb67ae8584caa73b" "0x3c6ef372fe94f82b" "0xa54ff53a5f1d36f1"
   "0x510e527fade682d1" "0x9b05688c2b3e6c1f" "0x1f83d9abfb41bd6b" "0x5be0cd19137e2179"])

(defn- k-tree
  "K[lo..hi) as a decision tree over the i32 local `i`: (wasm/if (wasm/<u i mid) <lo half> <hi half>), leaves i64."
  [lo hi]
  (if (= (- hi lo) 1)
    (list 'wasm/i64-const (nth k512 lo))
    (let [mid (quot (+ lo hi) 2)]
      (list 'wasm/if (list 'wasm/<u 'i mid) (k-tree lo mid) (k-tree mid hi)))))

(def ^:private k-fn
  (list 'wasm/defn- 'sha512_k {:return :i64} ['i] (k-tree 0 80)))

(def ^:private init-fn
  (apply list
    (into ['wasm/defn 'sha512_stream_init {:return :none} ['st]]
      (reduce into []
        [(reduce (fn [acc k]
                   (conj acc (if (zero? k)
                               (list 'wasm/i64-store 'st (list 'wasm/i64-const (nth iv512 k)) :memory 'data)
                               (list 'wasm/i64-store 'st (list 'wasm/i64-const (nth iv512 k)) :offset (* 8 k)
                                     :memory 'data))))
                 [] (range 8))
         '[(wasm/i64-store st (wasm/i64-const "0") :offset 64 :memory data)   ;; COUNT
           (wasm/i32-store st 0 :offset 72 :memory data)]]))))                ;; BUFLEN

(def body
  (reduce into []
    [[k-fn init-fn]
     '[
     ;; the byte-reversed word: a big-endian u64 read through a little-endian load (and back)
     (wasm/defn- sha512_bswap {:return :i64} [x :- :i64]
       (wasm/set! x (wasm/bit-or (wasm/shl (wasm/bit-and x (wasm/i64-const "0x00ff00ff00ff00ff")) 8)
                                 (wasm/bit-and (wasm/shr-u x 8) (wasm/i64-const "0x00ff00ff00ff00ff"))))
       (wasm/set! x (wasm/bit-or (wasm/shl (wasm/bit-and x (wasm/i64-const "0x0000ffff0000ffff")) 16)
                                 (wasm/bit-and (wasm/shr-u x 16) (wasm/i64-const "0x0000ffff0000ffff"))))
       (wasm/rotl x 32))

     ;; one 128-byte block at blk into the chaining value at st (FIPS 180-4 §6.4.2); W lives in the state block
     (wasm/defn- sha512_compress {:return :none} [st blk]
       (wasm/let [w :- :i32 (wasm/+ st 208)
                  i :- :i32 0
                  a :- :i64 (wasm/i64-load st :memory data)
                  b :- :i64 (wasm/i64-load st :offset 8 :memory data)
                  c :- :i64 (wasm/i64-load st :offset 16 :memory data)
                  d :- :i64 (wasm/i64-load st :offset 24 :memory data)
                  e :- :i64 (wasm/i64-load st :offset 32 :memory data)
                  f :- :i64 (wasm/i64-load st :offset 40 :memory data)
                  g :- :i64 (wasm/i64-load st :offset 48 :memory data)
                  h :- :i64 (wasm/i64-load st :offset 56 :memory data)
                  x :- :i64 0
                  y :- :i64 0
                  t1 :- :i64 0
                  t2 :- :i64 0]
         ;; W[0..16): the block's big-endian words
         (wasm/block d0
           (wasm/loop l0
             (wasm/br-if d0 (wasm/>=u i 16))
             (wasm/i64-store (wasm/+ w (wasm/shl i 3))
                             (sha512_bswap (wasm/i64-load (wasm/+ blk (wasm/shl i 3)) :memory data)) :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l0)))
         ;; W[16..80): σ1(W[t-2]) + W[t-7] + σ0(W[t-15]) + W[t-16]
         (wasm/block d1
           (wasm/loop l1
             (wasm/br-if d1 (wasm/>=u i 80))
             (wasm/set! x (wasm/i64-load (wasm/+ w (wasm/shl (wasm/- i 15) 3)) :memory data))
             (wasm/set! y (wasm/i64-load (wasm/+ w (wasm/shl (wasm/- i 2) 3)) :memory data))
             (wasm/i64-store (wasm/+ w (wasm/shl i 3))
               (wasm/+ (wasm/+ (wasm/i64-load (wasm/+ w (wasm/shl (wasm/- i 16) 3)) :memory data)
                               (wasm/bit-xor (wasm/bit-xor (wasm/rotr x 1) (wasm/rotr x 8)) (wasm/shr-u x 7)))
                       (wasm/+ (wasm/i64-load (wasm/+ w (wasm/shl (wasm/- i 7) 3)) :memory data)
                               (wasm/bit-xor (wasm/bit-xor (wasm/rotr y 19) (wasm/rotr y 61)) (wasm/shr-u y 6))))
               :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l1)))
         ;; the 80 rounds
         (wasm/set! i 0)
         (wasm/block d2
           (wasm/loop l2
             (wasm/br-if d2 (wasm/>=u i 80))
             ;; T1 = h + Σ1(e) + Ch(e,f,g) + K[t] + W[t]
             (wasm/set! t1
               (wasm/+ (wasm/+ h (wasm/bit-xor (wasm/bit-xor (wasm/rotr e 14) (wasm/rotr e 18)) (wasm/rotr e 41)))
                       (wasm/+ (wasm/bit-xor (wasm/bit-and e f) (wasm/bit-and (wasm/bit-xor e -1) g))
                               (wasm/+ (sha512_k i) (wasm/i64-load (wasm/+ w (wasm/shl i 3)) :memory data)))))
             ;; T2 = Σ0(a) + Maj(a,b,c)
             (wasm/set! t2
               (wasm/+ (wasm/bit-xor (wasm/bit-xor (wasm/rotr a 28) (wasm/rotr a 34)) (wasm/rotr a 39))
                       (wasm/bit-xor (wasm/bit-xor (wasm/bit-and a b) (wasm/bit-and a c)) (wasm/bit-and b c))))
             (wasm/set! h g)
             (wasm/set! g f)
             (wasm/set! f e)
             (wasm/set! e (wasm/+ d t1))
             (wasm/set! d c)
             (wasm/set! c b)
             (wasm/set! b a)
             (wasm/set! a (wasm/+ t1 t2))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l2)))
         (wasm/i64-store st (wasm/+ (wasm/i64-load st :memory data) a) :memory data)
         (wasm/i64-store st (wasm/+ (wasm/i64-load st :offset 8 :memory data) b) :offset 8 :memory data)
         (wasm/i64-store st (wasm/+ (wasm/i64-load st :offset 16 :memory data) c) :offset 16 :memory data)
         (wasm/i64-store st (wasm/+ (wasm/i64-load st :offset 24 :memory data) d) :offset 24 :memory data)
         (wasm/i64-store st (wasm/+ (wasm/i64-load st :offset 32 :memory data) e) :offset 32 :memory data)
         (wasm/i64-store st (wasm/+ (wasm/i64-load st :offset 40 :memory data) f) :offset 40 :memory data)
         (wasm/i64-store st (wasm/+ (wasm/i64-load st :offset 48 :memory data) g) :offset 48 :memory data)
         (wasm/i64-store st (wasm/+ (wasm/i64-load st :offset 56 :memory data) h) :offset 56 :memory data)))

     (wasm/defn sha512_stream_update {:return :none} [st msg len]
       (wasm/let [buf :- :i32 (wasm/+ st 80)
                  blen :- :i32 (wasm/i32-load st :offset 72 :memory data)
                  take :- :i32 0]
         (wasm/i64-store st (wasm/+ (wasm/i64-load st :offset 64 :memory data) (wasm/i64-extend-i32-u len))
                         :offset 64 :memory data)
         ;; top up a pending partial block first
         (wasm/when (wasm/bit-and (wasm/not= blen 0) (wasm/not= len 0))
           (wasm/set! take (wasm/- 128 blen))
           (wasm/when (wasm/>u take len) (wasm/set! take len))
           (wasm/memory-copy (wasm/+ buf blen) msg take :memory data)
           (wasm/set! blen (wasm/+ blen take))
           (wasm/set! msg (wasm/+ msg take))
           (wasm/set! len (wasm/- len take))
           (wasm/when (wasm/= blen 128)
             (sha512_compress st buf)
             (wasm/set! blen 0)))
         ;; whole blocks straight from the message
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/<u len 128))
             (sha512_compress st msg)
             (wasm/set! msg (wasm/+ msg 128))
             (wasm/set! len (wasm/- len 128))
             (wasm/br step)))
         ;; the remainder into the buffer
         (wasm/when len
           (wasm/memory-copy (wasm/+ buf blen) msg len :memory data)
           (wasm/set! blen (wasm/+ blen len)))
         (wasm/i32-store st blen :offset 72 :memory data)))

     ;; the padding (0x80, zeros, the 128-bit big-endian bit length) as message bytes in BUF, then the digest
     (wasm/defn sha512_stream_final {:return :none} [st out]
       (wasm/let [buf :- :i32 (wasm/+ st 80)
                  blen :- :i32 (wasm/i32-load st :offset 72 :memory data)
                  n :- :i64 (wasm/i64-load st :offset 64 :memory data)
                  k :- :i32 0]
         (wasm/i32-store8 (wasm/+ buf blen) 128 :memory data)
         (wasm/set! blen (wasm/+ blen 1))
         (wasm/when (wasm/>u blen 112)
           (wasm/memory-fill (wasm/+ buf blen) 0 (wasm/- 128 blen) :memory data)
           (sha512_compress st buf)
           (wasm/set! blen 0))
         (wasm/memory-fill (wasm/+ buf blen) 0 (wasm/- 112 blen) :memory data)
         ;; bit length = COUNT · 8: high word COUNT >> 61, low word COUNT << 3
         (wasm/i64-store buf (sha512_bswap (wasm/shr-u n 61)) :offset 112 :memory data)
         (wasm/i64-store buf (sha512_bswap (wasm/shl n 3)) :offset 120 :memory data)
         (sha512_compress st buf)
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u k 64))
             (wasm/i64-store (wasm/+ out k) (sha512_bswap (wasm/i64-load (wasm/+ st k) :memory data)) :memory data)
             (wasm/set! k (wasm/+ k 8))
             (wasm/br l)))))

     (wasm/defn sha512 {:return :none} [msg len out st]
       (sha512_stream_init st)
       (sha512_stream_update st msg len)
       (sha512_stream_final st out))
   ]]))
