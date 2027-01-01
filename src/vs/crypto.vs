(ns vs.crypto
  "vs.crypto — cryptography, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1 L7):
     eve.crypto's — hmac-sha256, sha384, sha512, xxh3-128, random-bytes, ed25519 (keys, sign, verify, scalarmult,
     mul-add, map-to-point), x25519, aes256-ctr, aes256-gcm-seal / -open, modpow / modmul / modinv — the same on every eve
     host;
     and what vs.crypto offered — the kernel's own SHA-256, AES-256-CTR and AES-256-GCM (sha256, sha256-hex, aes-ctr,
     aead-seal, aead-open), hex, byte-string — served by vs.base.crypto.
   sha256 takes the binary (the core's B1; the kernel row reads it in place and answers a binary — U1b), a byte string
   or a vector of 0..255 through the base, and eve's binary (eve.bin's Bin) through eve.crypto: one name, each
   representation to its implementation. eve.crypto's names take and answer eve's binaries since eve's U2 (2026-12-09):
   a B1 is read in place, eve's Bin is answered, a vector of 0..255 is refused ({:type :not-binary}) — vs.bin/eve
   makes eve's binary of a B1.
   A program names vs.crypto, never eve.crypto or vs.base.crypto.

   ENTROPY (atom.broker G4, 2026-12-08): random-hex and random-bytes are the host's CSPRNG through vs.host/random-hex
   (the `random` family: the Cloudflare Worker and Durable Object, the browser page; a host that does not serve it refuses
   by name). eve's random-bytes refuses on VS (no entropy source in a compiled program), so vs.crypto's is the host's.

   KDFs AND MACs ON BINARIES (atom.broker G4: the broker's password hashing, Tigris request signing and token
   comparison called these names and nothing defined them): hmac-sha256-bytes / hmac-sha256-hex (RFC 2104 over the
   kernel's SHA-256), pbkdf2-hmac-sha256 (RFC 8018 §5.2), scrypt (RFC 7914) and constant-time-equal?. Arguments are
   bytes as vs.base.crypto reads them (a string is its bytes; a vector of 0..255; a binary); results are binaries
   (U4: were byte strings), joined and cut by vs.base.bin. bytes->hex and byte-vector take a binary as well."
  (:refer-clojure :exclude [])
  (:require [vs.base.crypto :as b]
            [vs.base.bin :as bin]
            [vs.host :as host]
            [eve.bin :as eb]
            [eve.crypto :as e]))

;; eve.crypto
(def hmac-sha256 e/hmac-sha256)
(def aes256-ctr e/aes256-ctr)
(def xxh3-128 e/xxh3-128)
(def ed25519-public-key e/ed25519-public-key)
(def ed25519-sign e/ed25519-sign)
(def ed25519-verify e/ed25519-verify)
(def sha384 e/sha384)
(def sha512 e/sha512)
(def modpow e/modpow)
(def modmul e/modmul)
(def modinv e/modinv)
(def ed25519-scalarmult e/ed25519-scalarmult)
(def ed25519-mul-add e/ed25519-mul-add)
(def x25519 e/x25519)
(def aes256-gcm-seal e/aes256-gcm-seal)
(def aes256-gcm-open e/aes256-gcm-open)
(def ed25519-map-to-point e/ed25519-map-to-point)

;; sha256: one name over every representation
(defn sha256 "the SHA-256 digest: a binary for a binary, a byte string for a byte string or a vector of 0..255 (the
  kernel's row), eve's binary for eve's binary (eve.crypto)" [x] (if (eb/bin? x) (e/sha256 x) (b/sha256 x)))

;; what vs.crypto offered, through the base
(defn byte-string [x] (b/byte-string x))
(defn bytes->hex [x] (if (binary? x) (bin/hex x) (b/bytes->hex x)))
(defn hex->bytes [h] (b/hex->bytes h))
(defn sha256-hex [x] (bin/hex (b/sha256 x)))   ; bin/hex reads a binary digest as well (U4)
(defn aes-ctr [key iv x] (b/aes-ctr key iv x))
(defn aead-seal [key iv aad x] (b/aead-seal key iv aad x))
(defn aead-open [key iv aad sealed] (b/aead-open key iv aad sealed))

;; ── entropy: the host's CSPRNG ──────────────────────────────────────

(defn random-hex
  "n bytes of the host's CSPRNG as 2n lower-case hex digits (vs.host/random-hex, family `random`)"
  [n]
  (host/random-hex n))

(defn- -bin "bytes x (a string's bytes, a binary, a vector of 0..255, a byte array) as a binary" [x]
  (if (binary? x) x (bin/bin (b/byte-string x))))

(defn byte-vector
  "the bytes of x — a string (its bytes), a binary or a vector — as a vector of 0..255 (eve's rows took these before
   eve's U2, 2026-12-09; they take binaries now: random-bytes, vs.bin/eve)"
  [x]
  (bin/ints (-bin x)))

(defn random-bytes
  "n bytes of the host's CSPRNG as eve's binary (eve.bin's Bin over a B1: what eve.crypto's rows and eve.aegis take —
   a seed, a nonce, a key; vs.host/random-hex, family `random`)"
  [n]
  (let [bs (bin/unhex (random-hex n))] (eb/view-bytes bs 0 (count bs))))

;; ── HMAC-SHA256 and PBKDF2 over binaries ───────────────────────────

(defn- -sha256 "the kernel's SHA-256 of the binary x, a binary" [x] (bin/bin (vs.core/rt-crypto-sha256 x)))

(defn- -xor-pad
  "the 64-byte block of key k (a binary of at most 64 bytes, zero-extended) XOR pad, a binary"
  [k pad]
  (let [n (count k)]
    (bin/of-ints (loop [i 0 acc (transient [])]
                   (if (< i 64)
                     (recur (inc i) (conj! acc (bit-xor pad (if (< i n) (binary-ubyte k i) 0))))
                     (persistent! acc))))))

(defn- -hmac-pads
  "HMAC-SHA256's two 64-byte blocks of a key (RFC 2104), [K ⊕ ipad, K ⊕ opad]: a key past the block hashed first"
  [key]
  (let [k (-bin key)
        k (if (> (count k) 64) (-sha256 k) k)]
    [(-xor-pad k 0x36) (-xor-pad k 0x5c)]))

(defn- -hmac "H((K ⊕ opad) ‖ H((K ⊕ ipad) ‖ msg)) of the pads pair and the binary msg" [pads msg]
  (-sha256 (bin/join [(nth pads 1) (-sha256 (bin/join [(nth pads 0) msg]))])))

(defn hmac-sha256-bytes
  "HMAC-SHA256 (RFC 2104) of msg under key, both bytes: the 32-byte MAC as a binary, over the kernel's SHA-256"
  [key msg]
  (-hmac (-hmac-pads key) (-bin msg)))

(defn hmac-sha256-hex
  "HMAC-SHA256 of msg under key as 64 lower-case hex digits"
  [key msg]
  (bin/hex (hmac-sha256-bytes key msg)))

(defn- -xor-into
  "the byte-wise XOR of two equal-length binaries, a binary"
  [x y]
  (let [n (count x)]
    (bin/of-ints (loop [i 0 acc (transient [])]
                   (if (< i n)
                     (recur (inc i) (conj! acc (bit-xor (binary-ubyte x i) (binary-ubyte y i))))
                     (persistent! acc))))))

(defn- -be32 [i] (bin/of-ints [(bit-and (bit-shift-right i 24) 255) (bit-and (bit-shift-right i 16) 255)
                               (bit-and (bit-shift-right i 8) 255) (bit-and i 255)]))

(defn pbkdf2-hmac-sha256
  "PBKDF2 (RFC 8018 §5.2) with HMAC-SHA256: dk-len bytes derived from password and salt over c iterations, a binary.
   The password is every MAC's key, so its two pads are made once"
  [password salt c dk-len]
  (let [p (-hmac-pads password)
        s (-bin salt)
        blocks (quot (+ dk-len 31) 32)
        t (bin/join (mapv (fn [i]
                            (let [u1 (-hmac p (bin/join [s (-be32 i)]))]
                              (loop [j 1 u u1 tt u1]
                                (if (< j c)
                                  (let [u2 (-hmac p u)] (recur (inc j) u2 (-xor-into tt u2)))
                                  tt))))
                          (range 1 (inc blocks))))]
    (if (= (count t) dk-len) t (bin/slice t 0 dk-len))))

;; ── scrypt (RFC 7914) ───────────────────────────────────────────────
;; THE STATE IS RAW LONG ARRAYS: a 128·r-byte block is a row of 16·r longs, two little-endian 32-bit words a long (word 2k
;; the low half of long k, 2k+1 the high). A (long-array n) is flat i64s, and in a frame whose array parameters are raw
;; long arrays and whose other parameters are longs (jit_wasm.vs THE ARRAY EDGE) every read, step and write of -block-mix!
;; is a machine load, an i64 operation and a store: no box, no call, no allocation in the loops. Every number there is
;; written to keep that: masks are literals (a Var's value is untyped) and the frame takes its arrays as parameters.
;; V — the memory ROMix is hard on, 128·r·N bytes, 16 MiB at N = 16384, r = 8 — is held in pieces of whole rows, each a
;; block the allocator takes back (PIECE-LONGS).
;; THE MEMORY IS THE CALL'S OWN: `scrypt` makes X, Y and V, fresh, and hands them to nobody, so two threads hashing at
;; once hold two sets; ROMix writes every row of V before it reads one; the arrays go back to the allocator when the call
;; lets them go, and the next hash is served from them. Nothing is kept aside between calls.

;; NO MACRO IN THIS FILE: what follows is three macros written out, and they stay written out. A macro in a source a
;; program requires sends the whole program to THE SESSION's slower compile, whether it calls the macro or not (vs.main.build
;; macro-source?), so with them every program over vs.crypto or vs.signing paid for scrypt's helpers (2026-12-26). A fn in
;; their place is a call, or its frame is boxed. Where a line repeats, it is one of these:
;;   a Salsa20 step, a <- a XOR ((b + c) mod 2^32 rotated left n):
;;     (let [z (bit-and (+ b c) 0xffffffff)] (bit-xor a (bit-or (bit-shift-left z n) (unsigned-bit-shift-right z (- 32 n)))))
;;     a may carry stray bits above its low 32: a sum is masked before it is rotated, and only the low 32 bits of any word
;;     are ever read
;;   two result words in one long, x0 + the low word of a and x1 + the high word of a, each mod 2^32:
;;     (bit-or (bit-and (+ x0 a) 0xffffffff) (bit-shift-left (+ x1 (unsigned-bit-shift-right a 32)) 32))
;;   the long at p + i of src XOR, under the mask m, the one at t + i of v:
;;     (bit-xor (aget src (+ p i)) (bit-and (aget v (+ t i)) m))

(defn- -block-mix!
  "scryptBlockMix (RFC 7914 §4): row dr of dst := the mix of row sr of src — with m -1, of that row XOR row vr of v; with
   m 0, v is read and changes nothing — rows of w = 16·r longs. The 2r 64-byte blocks in order: block k is Salsa20/8 (RFC
   7914 §3) of input block k XOR the result before it (for k = 0, the input's last block), written where the shuffle puts
   it — the even k to the row's first half, the odd to its second. src and dst may be one array when the rows differ.
   ROMix's XOR is done here, in the frame that holds raw arrays only: a fn of its own is small enough to be copied into
   its caller (THE INLINER, 64 nodes), and -ro-mix!'s frame, which holds an array of arrays, runs its loops boxed —
   MEASURED: 2 s a hash"
  [src sr v vr m dst dr w]
  (let [nb (quot w 8)
        half (bit-shift-right nb 1)
        so (* sr w)
        vo (* vr w)
        do0 (* dr w)]
    (loop [k 0]
      (when (< k nb)
        (let [s (+ so (* 8 k))
              t (+ vo (* 8 k))
              d (+ do0 (* 8 (+ (bit-shift-right k 1) (* half (bit-and k 1)))))
              j (- k 1)
              p (if (= k 0) (+ so (- w 8)) (+ do0 (* 8 (+ (bit-shift-right j 1) (* half (bit-and j 1))))))
              q (+ vo (- w 8))
              a0 (bit-xor (bit-xor (aget src (+ s 0)) (bit-and (aget v (+ t 0)) m)) (if (= k 0) (bit-xor (aget src (+ p 0)) (bit-and (aget v (+ q 0)) m)) (aget dst (+ p 0))))
              a1 (bit-xor (bit-xor (aget src (+ s 1)) (bit-and (aget v (+ t 1)) m)) (if (= k 0) (bit-xor (aget src (+ p 1)) (bit-and (aget v (+ q 1)) m)) (aget dst (+ p 1))))
              a2 (bit-xor (bit-xor (aget src (+ s 2)) (bit-and (aget v (+ t 2)) m)) (if (= k 0) (bit-xor (aget src (+ p 2)) (bit-and (aget v (+ q 2)) m)) (aget dst (+ p 2))))
              a3 (bit-xor (bit-xor (aget src (+ s 3)) (bit-and (aget v (+ t 3)) m)) (if (= k 0) (bit-xor (aget src (+ p 3)) (bit-and (aget v (+ q 3)) m)) (aget dst (+ p 3))))
              a4 (bit-xor (bit-xor (aget src (+ s 4)) (bit-and (aget v (+ t 4)) m)) (if (= k 0) (bit-xor (aget src (+ p 4)) (bit-and (aget v (+ q 4)) m)) (aget dst (+ p 4))))
              a5 (bit-xor (bit-xor (aget src (+ s 5)) (bit-and (aget v (+ t 5)) m)) (if (= k 0) (bit-xor (aget src (+ p 5)) (bit-and (aget v (+ q 5)) m)) (aget dst (+ p 5))))
              a6 (bit-xor (bit-xor (aget src (+ s 6)) (bit-and (aget v (+ t 6)) m)) (if (= k 0) (bit-xor (aget src (+ p 6)) (bit-and (aget v (+ q 6)) m)) (aget dst (+ p 6))))
              a7 (bit-xor (bit-xor (aget src (+ s 7)) (bit-and (aget v (+ t 7)) m)) (if (= k 0) (bit-xor (aget src (+ p 7)) (bit-and (aget v (+ q 7)) m)) (aget dst (+ p 7))))]
          (loop [n 0
                 x0 a0 x1 (unsigned-bit-shift-right a0 32) x2 a1 x3 (unsigned-bit-shift-right a1 32)
                 x4 a2 x5 (unsigned-bit-shift-right a2 32) x6 a3 x7 (unsigned-bit-shift-right a3 32)
                 x8 a4 x9 (unsigned-bit-shift-right a4 32) x10 a5 x11 (unsigned-bit-shift-right a5 32)
                 x12 a6 x13 (unsigned-bit-shift-right a6 32) x14 a7 x15 (unsigned-bit-shift-right a7 32)]
            (if (< n 4)
              (let [;; column round
                    x4 (let [z (bit-and (+ x0 x12) 0xffffffff)] (bit-xor x4 (bit-or (bit-shift-left z 7) (unsigned-bit-shift-right z 25))))
                    x8 (let [z (bit-and (+ x4 x0) 0xffffffff)] (bit-xor x8 (bit-or (bit-shift-left z 9) (unsigned-bit-shift-right z 23))))
                    x12 (let [z (bit-and (+ x8 x4) 0xffffffff)] (bit-xor x12 (bit-or (bit-shift-left z 13) (unsigned-bit-shift-right z 19))))
                    x0 (let [z (bit-and (+ x12 x8) 0xffffffff)] (bit-xor x0 (bit-or (bit-shift-left z 18) (unsigned-bit-shift-right z 14))))
                    x9 (let [z (bit-and (+ x5 x1) 0xffffffff)] (bit-xor x9 (bit-or (bit-shift-left z 7) (unsigned-bit-shift-right z 25))))
                    x13 (let [z (bit-and (+ x9 x5) 0xffffffff)] (bit-xor x13 (bit-or (bit-shift-left z 9) (unsigned-bit-shift-right z 23))))
                    x1 (let [z (bit-and (+ x13 x9) 0xffffffff)] (bit-xor x1 (bit-or (bit-shift-left z 13) (unsigned-bit-shift-right z 19))))
                    x5 (let [z (bit-and (+ x1 x13) 0xffffffff)] (bit-xor x5 (bit-or (bit-shift-left z 18) (unsigned-bit-shift-right z 14))))
                    x14 (let [z (bit-and (+ x10 x6) 0xffffffff)] (bit-xor x14 (bit-or (bit-shift-left z 7) (unsigned-bit-shift-right z 25))))
                    x2 (let [z (bit-and (+ x14 x10) 0xffffffff)] (bit-xor x2 (bit-or (bit-shift-left z 9) (unsigned-bit-shift-right z 23))))
                    x6 (let [z (bit-and (+ x2 x14) 0xffffffff)] (bit-xor x6 (bit-or (bit-shift-left z 13) (unsigned-bit-shift-right z 19))))
                    x10 (let [z (bit-and (+ x6 x2) 0xffffffff)] (bit-xor x10 (bit-or (bit-shift-left z 18) (unsigned-bit-shift-right z 14))))
                    x3 (let [z (bit-and (+ x15 x11) 0xffffffff)] (bit-xor x3 (bit-or (bit-shift-left z 7) (unsigned-bit-shift-right z 25))))
                    x7 (let [z (bit-and (+ x3 x15) 0xffffffff)] (bit-xor x7 (bit-or (bit-shift-left z 9) (unsigned-bit-shift-right z 23))))
                    x11 (let [z (bit-and (+ x7 x3) 0xffffffff)] (bit-xor x11 (bit-or (bit-shift-left z 13) (unsigned-bit-shift-right z 19))))
                    x15 (let [z (bit-and (+ x11 x7) 0xffffffff)] (bit-xor x15 (bit-or (bit-shift-left z 18) (unsigned-bit-shift-right z 14))))
                    ;; row round
                    x1 (let [z (bit-and (+ x0 x3) 0xffffffff)] (bit-xor x1 (bit-or (bit-shift-left z 7) (unsigned-bit-shift-right z 25))))
                    x2 (let [z (bit-and (+ x1 x0) 0xffffffff)] (bit-xor x2 (bit-or (bit-shift-left z 9) (unsigned-bit-shift-right z 23))))
                    x3 (let [z (bit-and (+ x2 x1) 0xffffffff)] (bit-xor x3 (bit-or (bit-shift-left z 13) (unsigned-bit-shift-right z 19))))
                    x0 (let [z (bit-and (+ x3 x2) 0xffffffff)] (bit-xor x0 (bit-or (bit-shift-left z 18) (unsigned-bit-shift-right z 14))))
                    x6 (let [z (bit-and (+ x5 x4) 0xffffffff)] (bit-xor x6 (bit-or (bit-shift-left z 7) (unsigned-bit-shift-right z 25))))
                    x7 (let [z (bit-and (+ x6 x5) 0xffffffff)] (bit-xor x7 (bit-or (bit-shift-left z 9) (unsigned-bit-shift-right z 23))))
                    x4 (let [z (bit-and (+ x7 x6) 0xffffffff)] (bit-xor x4 (bit-or (bit-shift-left z 13) (unsigned-bit-shift-right z 19))))
                    x5 (let [z (bit-and (+ x4 x7) 0xffffffff)] (bit-xor x5 (bit-or (bit-shift-left z 18) (unsigned-bit-shift-right z 14))))
                    x11 (let [z (bit-and (+ x10 x9) 0xffffffff)] (bit-xor x11 (bit-or (bit-shift-left z 7) (unsigned-bit-shift-right z 25))))
                    x8 (let [z (bit-and (+ x11 x10) 0xffffffff)] (bit-xor x8 (bit-or (bit-shift-left z 9) (unsigned-bit-shift-right z 23))))
                    x9 (let [z (bit-and (+ x8 x11) 0xffffffff)] (bit-xor x9 (bit-or (bit-shift-left z 13) (unsigned-bit-shift-right z 19))))
                    x10 (let [z (bit-and (+ x9 x8) 0xffffffff)] (bit-xor x10 (bit-or (bit-shift-left z 18) (unsigned-bit-shift-right z 14))))
                    x12 (let [z (bit-and (+ x15 x14) 0xffffffff)] (bit-xor x12 (bit-or (bit-shift-left z 7) (unsigned-bit-shift-right z 25))))
                    x13 (let [z (bit-and (+ x12 x15) 0xffffffff)] (bit-xor x13 (bit-or (bit-shift-left z 9) (unsigned-bit-shift-right z 23))))
                    x14 (let [z (bit-and (+ x13 x12) 0xffffffff)] (bit-xor x14 (bit-or (bit-shift-left z 13) (unsigned-bit-shift-right z 19))))
                    x15 (let [z (bit-and (+ x14 x13) 0xffffffff)] (bit-xor x15 (bit-or (bit-shift-left z 18) (unsigned-bit-shift-right z 14))))]
                (recur (+ n 1) x0 x1 x2 x3 x4 x5 x6 x7 x8 x9 x10 x11 x12 x13 x14 x15))
              (let [o0 (bit-or (bit-and (+ x0 a0) 0xffffffff) (bit-shift-left (+ x1 (unsigned-bit-shift-right a0 32)) 32))
                    o1 (bit-or (bit-and (+ x2 a1) 0xffffffff) (bit-shift-left (+ x3 (unsigned-bit-shift-right a1 32)) 32))
                    o2 (bit-or (bit-and (+ x4 a2) 0xffffffff) (bit-shift-left (+ x5 (unsigned-bit-shift-right a2 32)) 32))
                    o3 (bit-or (bit-and (+ x6 a3) 0xffffffff) (bit-shift-left (+ x7 (unsigned-bit-shift-right a3 32)) 32))
                    o4 (bit-or (bit-and (+ x8 a4) 0xffffffff) (bit-shift-left (+ x9 (unsigned-bit-shift-right a4 32)) 32))
                    o5 (bit-or (bit-and (+ x10 a5) 0xffffffff) (bit-shift-left (+ x11 (unsigned-bit-shift-right a5 32)) 32))
                    o6 (bit-or (bit-and (+ x12 a6) 0xffffffff) (bit-shift-left (+ x13 (unsigned-bit-shift-right a6 32)) 32))
                    o7 (bit-or (bit-and (+ x14 a7) 0xffffffff) (bit-shift-left (+ x15 (unsigned-bit-shift-right a7 32)) 32))]
                (aset dst d o0) (aset dst (+ d 1) o1) (aset dst (+ d 2) o2) (aset dst (+ d 3) o3)
                (aset dst (+ d 4) o4) (aset dst (+ d 5) o5) (aset dst (+ d 6) o6) (aset dst (+ d 7) o7)
                nil))))
        (recur (+ k 1))))))

(defn- -copy-row!
  "the first w longs of dst := those of src"
  [dst src w]
  (loop [k 0]
    (when (< k w)
      (aset dst k (bit-or (aget src k) 0))
      (recur (+ k 1)))))

(defn- -integerify
  "Integerify(x) mod n (RFC 7914 §5): x's last 64-byte block as a little-endian integer, n a power of two"
  [x n w]
  (bit-and (aget x (- w 8)) (- n 1)))

(defn- -ro-mix!
  "scryptROMix (RFC 7914 §5) of the row x of w longs, in place: v holds n rows, c a piece (row j is row (rem j c) of
   (aget v (quot j c))), and y one, all written here before they are read. Row i of V is mixed straight into row i + 1;
   then n steps, x and y by turns (n is even)"
  [x y v c n w]
  (-copy-row! (aget v 0) x w)
  (loop [i 1]
    (when (< i n)
      (let [j (- i 1) s (aget v (quot j c)) sr (rem j c)]
        (-block-mix! s sr s sr 0 (aget v (quot i c)) (rem i c) w))
      (recur (+ i 1))))
  (let [j (- n 1) s (aget v (quot j c)) sr (rem j c)]
    (-block-mix! s sr s sr 0 x 0 w))
  (loop [i 0]
    (when (< i n)
      (let [j (-integerify x n w)] (-block-mix! x 0 (aget v (quot j c)) (rem j c) -1 y 0 w))
      (let [j (-integerify y n w)] (-block-mix! y 0 (aget v (quot j c)) (rem j c) -1 x 0 w))
      (recur (+ i 2)))))

(defn- -row-of-bytes!
  "row x := the w little-endian longs at byte off of the binary b"
  [x w b off]
  (loop [k 0]
    (when (< k w)
      (let [q (+ off (* 8 k))]
        (aset x k (loop [i 7 a 0]
                    (if (< i 0) a (recur (- i 1) (bit-or (bit-shift-left a 8) (long (binary-ubyte b (+ q i)))))))))
      (recur (+ k 1)))))

(defn- -bytes-of-row
  "the bytes of the w longs of row x, little-endian, appended to the transient vector acc"
  [x w acc]
  (loop [k 0 acc acc]
    (if (< k (* 8 w))
      (recur (+ k 1) (conj! acc (bit-and (unsigned-bit-shift-right (aget x (bit-shift-right k 3)) (* 8 (bit-and k 7))) 255)))
      acc)))

(def ^:private PIECE-LONGS
  "the longs of one piece of V at most: a long array of this many is the largest block the allocator takes back
   (program_runtime.vs alloc_sized: 24 + 8 · 122877 = 983,040 B; a longer one is claimed in whole regions that stay
   claimed — MEASURED: V in one array grew the memory 17 MB a hash and never reused it)"
  122877)

(defn scrypt
  "scrypt (RFC 7914 §6): dk-len bytes derived from password and salt (bytes), cost n (a power of two above 1), block
   size r, parallelization p — a binary. Memory: 128·r·n bytes for the call, one V for the p blocks in turn"
  [password salt n r p dk-len]
  (when (or (< n 2) (not (zero? (bit-and n (dec n)))))
    (throw (ex-info "vs.crypto/scrypt: n must be a power of two above 1" {:n n})))
  (let [n (long n) r (long r) p (long p)
        w (* 16 r)
        bb (pbkdf2-hmac-sha256 password salt 1 (* p 128 r))
        x (long-array w)
        y (long-array w)
        c (long (max 1 (quot PIECE-LONGS w)))
        v (object-array (mapv (fn [i] (long-array (* w (min c (- n (* i c)))))) (range (quot (+ n c -1) c))))
        out (loop [i 0 acc (transient [])]
              (if (< i p)
                (do (-row-of-bytes! x w bb (* i 128 r))
                    (-ro-mix! x y v c n w)
                    (recur (inc i) (-bytes-of-row x w acc)))
                (bin/of-ints (persistent! acc))))]
    (pbkdf2-hmac-sha256 password out 1 dk-len)))

;; ── comparison ──────────────────────────────────────────────────────

(defn constant-time-equal?
  "are bytes a and b equal — every byte of the longer read, the difference OR-accumulated, no early exit (the time
   depends on the lengths only)"
  [a b]
  (let [x (-bin a)
        y (-bin b)
        nx (count x)
        ny (count y)
        n (max nx ny)]
    ;; WORKAROUND, kept only while the compiler defect stands: a predicate as a loop's tail answers 1 / 0, not a
    ;; boolean (MEASURED 2026-12-08, vs_crypto_kdf_test: (true? 1)). Producer: jit_wasm.vs w5-nilbool-kind sees no
    ;; IRLoop and no recur arm, so backend.vs d-emit-as-boxed boxes the loop's i32 as a number. Repro:
    ;; test/vs/loop_tail_pred_test.vs. When that fix lands, put (zero? acc) back as the loop's tail.
    (zero? (loop [i 0 acc (if (= nx ny) 0 1)]
             (if (< i n)
               (recur (inc i) (bit-or acc (bit-xor (if (< i nx) (binary-ubyte x i) 0) (if (< i ny) (binary-ubyte y i) 0))))
               acc)))))
