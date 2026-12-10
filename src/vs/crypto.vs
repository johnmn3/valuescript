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

   KDFs AND MACs ON BYTE STRINGS (atom.broker G4: the broker's password hashing, Tigris request signing and token
   comparison called these names and nothing defined them): hmac-sha256-bytes / hmac-sha256-hex (RFC 2104 over the
   kernel's SHA-256), pbkdf2-hmac-sha256 (RFC 8018 §5.2), scrypt (RFC 7914) and constant-time-equal?. Arguments are
   bytes as vs.base.crypto reads them (a string is its bytes; a vector of 0..255); results are byte strings, joined
   with vs.core/rt-bytes and cut with vs.core/rt-ssub (str re-encodes binary pieces as text: vs.base.net.bytes)."
  (:refer-clojure :exclude [])
  (:require [vs.base.crypto :as b]
            [vs.base.bin :as vb]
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
(defn bytes->hex [x] (b/bytes->hex x))
(defn hex->bytes [h] (b/hex->bytes h))
(defn sha256-hex [x] (b/sha256-hex x))
(defn aes-ctr [key iv x] (b/aes-ctr key iv x))
(defn aead-seal [key iv aad x] (b/aead-seal key iv aad x))
(defn aead-open [key iv aad sealed] (b/aead-open key iv aad sealed))

;; ── entropy: the host's CSPRNG ──────────────────────────────────────

(defn random-hex
  "n bytes of the host's CSPRNG as 2n lower-case hex digits (vs.host/random-hex, family `random`)"
  [n]
  (host/random-hex n))

(defn byte-vector
  "the bytes of x — a string (its bytes), a binary or a vector — as a vector of 0..255 (eve's rows took these before
   eve's U2, 2026-12-09; they take binaries now: random-bytes, vs.bin/eve)"
  [x]
  (let [s (b/byte-string x)
        n (.-length s)]
    (loop [i 0 acc (transient [])]
      (if (< i n) (recur (inc i) (conj! acc (.charCodeAt s i))) (persistent! acc)))))

(defn random-bytes
  "n bytes of the host's CSPRNG as eve's binary (eve.bin's Bin over a B1: what eve.crypto's rows and eve.aegis take —
   a seed, a nonce, a key; vs.host/random-hex, family `random`)"
  [n]
  (let [bs (vb/unhex (random-hex n))] (eb/view-bytes bs 0 (count bs))))

;; ── HMAC-SHA256 and PBKDF2 over byte strings ────────────────────────

(defn- -xor-pad
  "the 64-byte block of key k (a byte string of at most 64 bytes, zero-extended) XOR pad, a byte string"
  [k pad]
  (let [n (.-length k)]
    (b/byte-string (loop [i 0 acc (transient [])]
                     (if (< i 64)
                       (recur (inc i) (conj! acc (bit-xor pad (if (< i n) (.charCodeAt k i) 0))))
                       (persistent! acc))))))

(defn hmac-sha256-bytes
  "HMAC-SHA256 (RFC 2104) of msg under key, both bytes: the 32-byte MAC as a byte string — H((K ⊕ opad) ‖ H((K ⊕ ipad)
   ‖ msg)) over the kernel's SHA-256, a key past the 64-byte block hashed first"
  [key msg]
  (let [k (b/byte-string key)
        k (if (> (.-length k) 64) (b/sha256 k) k)]
    (b/sha256 (vs.core/rt-bytes (-xor-pad k 0x5c) (b/sha256 (vs.core/rt-bytes (-xor-pad k 0x36) (b/byte-string msg)))))))

(defn hmac-sha256-hex
  "HMAC-SHA256 of msg under key as 64 lower-case hex digits"
  [key msg]
  (b/bytes->hex (hmac-sha256-bytes key msg)))

(defn- -xor-into
  "the byte-wise XOR of two equal-length byte strings, a byte string"
  [x y]
  (let [n (.-length x)]
    (b/byte-string (loop [i 0 acc (transient [])]
                     (if (< i n)
                       (recur (inc i) (conj! acc (bit-xor (.charCodeAt x i) (.charCodeAt y i))))
                       (persistent! acc))))))

(defn- -be32 [i] (b/byte-string [(bit-and (bit-shift-right i 24) 255) (bit-and (bit-shift-right i 16) 255)
                                 (bit-and (bit-shift-right i 8) 255) (bit-and i 255)]))

(defn pbkdf2-hmac-sha256
  "PBKDF2 (RFC 8018 §5.2) with HMAC-SHA256: dk-len bytes derived from password and salt over c iterations, a byte string"
  [password salt c dk-len]
  (let [p (b/byte-string password)
        s (b/byte-string salt)
        blocks (quot (+ dk-len 31) 32)
        t (loop [i 1 acc ""]
            (if (> i blocks)
              acc
              (let [u1 (hmac-sha256-bytes p (vs.core/rt-bytes s (-be32 i)))
                    ti (loop [j 1 u u1 tt u1]
                         (if (< j c)
                           (let [u2 (hmac-sha256-bytes p u)] (recur (inc j) u2 (-xor-into tt u2)))
                           tt))]
                (recur (inc i) (vs.core/rt-bytes acc ti)))))]
    (if (= (.-length t) dk-len) t (vs.core/rt-ssub t 0 dk-len))))

;; ── scrypt (RFC 7914) ───────────────────────────────────────────────
;; Words are unsigned 32-bit values held as integers in [0, 2^32): every sum is masked, every rotation re-masked.
;; The working blocks are arrays of words (make-array): X (32r), Y (32r), the 16-word Salsa state T, and V (N·32r) —
;; the memory ROMix is hard on, 128·r·N bytes of words (16 MiB at N = 16384, r = 8), held only for the call.

(def ^:private M32 4294967295)

(defn- -salsa8!
  "Salsa20/8 core (RFC 7914 §3) on the 16 words of array t, in place: t := t + rounds(t), word-wise mod 2^32"
  [t]
  (let [r (fn [a n] (let [a (bit-and a M32)]
                      (bit-and (bit-or (bit-shift-left a n) (unsigned-bit-shift-right a (- 32 n))) M32)))]
    (loop [k 0
           x0 (aget t 0) x1 (aget t 1) x2 (aget t 2) x3 (aget t 3) x4 (aget t 4) x5 (aget t 5) x6 (aget t 6)
           x7 (aget t 7) x8 (aget t 8) x9 (aget t 9) x10 (aget t 10) x11 (aget t 11) x12 (aget t 12)
           x13 (aget t 13) x14 (aget t 14) x15 (aget t 15)]
      (if (< k 4)
        (let [;; column round
              x4 (bit-xor x4 (r (+ x0 x12) 7)) x8 (bit-xor x8 (r (+ x4 x0) 9))
              x12 (bit-xor x12 (r (+ x8 x4) 13)) x0 (bit-xor x0 (r (+ x12 x8) 18))
              x9 (bit-xor x9 (r (+ x5 x1) 7)) x13 (bit-xor x13 (r (+ x9 x5) 9))
              x1 (bit-xor x1 (r (+ x13 x9) 13)) x5 (bit-xor x5 (r (+ x1 x13) 18))
              x14 (bit-xor x14 (r (+ x10 x6) 7)) x2 (bit-xor x2 (r (+ x14 x10) 9))
              x6 (bit-xor x6 (r (+ x2 x14) 13)) x10 (bit-xor x10 (r (+ x6 x2) 18))
              x3 (bit-xor x3 (r (+ x15 x11) 7)) x7 (bit-xor x7 (r (+ x3 x15) 9))
              x11 (bit-xor x11 (r (+ x7 x3) 13)) x15 (bit-xor x15 (r (+ x11 x7) 18))
              ;; row round
              x1 (bit-xor x1 (r (+ x0 x3) 7)) x2 (bit-xor x2 (r (+ x1 x0) 9))
              x3 (bit-xor x3 (r (+ x2 x1) 13)) x0 (bit-xor x0 (r (+ x3 x2) 18))
              x6 (bit-xor x6 (r (+ x5 x4) 7)) x7 (bit-xor x7 (r (+ x6 x5) 9))
              x4 (bit-xor x4 (r (+ x7 x6) 13)) x5 (bit-xor x5 (r (+ x4 x7) 18))
              x11 (bit-xor x11 (r (+ x10 x9) 7)) x8 (bit-xor x8 (r (+ x11 x10) 9))
              x9 (bit-xor x9 (r (+ x8 x11) 13)) x10 (bit-xor x10 (r (+ x9 x8) 18))
              x12 (bit-xor x12 (r (+ x15 x14) 7)) x13 (bit-xor x13 (r (+ x12 x15) 9))
              x14 (bit-xor x14 (r (+ x13 x12) 13)) x15 (bit-xor x15 (r (+ x14 x13) 18))]
          (recur (inc k) x0 x1 x2 x3 x4 x5 x6 x7 x8 x9 x10 x11 x12 x13 x14 x15))
        (do (aset t 0 (bit-and (+ (aget t 0) x0) M32)) (aset t 1 (bit-and (+ (aget t 1) x1) M32))
            (aset t 2 (bit-and (+ (aget t 2) x2) M32)) (aset t 3 (bit-and (+ (aget t 3) x3) M32))
            (aset t 4 (bit-and (+ (aget t 4) x4) M32)) (aset t 5 (bit-and (+ (aget t 5) x5) M32))
            (aset t 6 (bit-and (+ (aget t 6) x6) M32)) (aset t 7 (bit-and (+ (aget t 7) x7) M32))
            (aset t 8 (bit-and (+ (aget t 8) x8) M32)) (aset t 9 (bit-and (+ (aget t 9) x9) M32))
            (aset t 10 (bit-and (+ (aget t 10) x10) M32)) (aset t 11 (bit-and (+ (aget t 11) x11) M32))
            (aset t 12 (bit-and (+ (aget t 12) x12) M32)) (aset t 13 (bit-and (+ (aget t 13) x13) M32))
            (aset t 14 (bit-and (+ (aget t 14) x14) M32)) (aset t 15 (bit-and (+ (aget t 15) x15) M32))
            t)))))

(defn- -block-mix!
  "scryptBlockMix (RFC 7914 §4) of the 2r 16-word blocks of x into y (both arrays of 32r words), t the Salsa state"
  [x y t r]
  (let [last (* 16 (dec (* 2 r)))]
    (loop [k 0] (when (< k 16) (aset t k (aget x (+ last k))) (recur (inc k))))
    (loop [i 0]
      (when (< i (* 2 r))
        (let [bi (* 16 i)
              yo (* 16 (if (even? i) (quot i 2) (+ r (quot i 2))))]
          (loop [k 0] (when (< k 16) (aset t k (bit-xor (aget t k) (aget x (+ bi k)))) (recur (inc k))))
          (-salsa8! t)
          (loop [k 0] (when (< k 16) (aset y (+ yo k) (aget t k)) (recur (inc k))))
          (recur (inc i)))))
    y))

(defn- -ro-mix!
  "scryptROMix (RFC 7914 §5) of the 32r words of x, in place (N a power of two)"
  [x r n]
  (let [w (* 32 r)
        v (make-array (* n w))
        y (make-array w)
        t (make-array 16)
        jw (* 16 (dec (* 2 r)))
        copy! (fn [dst doff src soff] (loop [k 0] (when (< k w) (aset dst (+ doff k) (aget src (+ soff k))) (recur (inc k)))))]
    (loop [i 0]
      (when (< i n)
        (copy! v (* i w) x 0)
        (-block-mix! x y t r)
        (copy! x 0 y 0)
        (recur (inc i))))
    (loop [i 0]
      (when (< i n)
        (let [j (bit-and (aget x jw) (dec n))
              vo (* j w)]
          (loop [k 0] (when (< k w) (aset x k (bit-xor (aget x k) (aget v (+ vo k)))) (recur (inc k))))
          (-block-mix! x y t r)
          (copy! x 0 y 0)
          (recur (inc i)))))
    x))

(defn scrypt
  "scrypt (RFC 7914 §6): dk-len bytes derived from password and salt (bytes), cost n (a power of two above 1), block
   size r, parallelization p — a byte string. Memory: 128·r·n bytes of words for the call"
  [password salt n r p dk-len]
  (when (or (< n 2) (not (zero? (bit-and n (dec n)))))
    (throw (ex-info "vs.crypto/scrypt: n must be a power of two above 1" {:n n})))
  (let [w (* 32 r)
        bb (pbkdf2-hmac-sha256 password salt 1 (* p 128 r))
        x (make-array w)
        out (loop [i 0 acc ""]
              (if (< i p)
                (let [off (* i 128 r)]
                  (loop [k 0]
                    (when (< k w)
                      (let [o (+ off (* 4 k))]
                        (aset x k (+ (.charCodeAt bb o) (* 256 (.charCodeAt bb (+ o 1)))
                                     (* 65536 (.charCodeAt bb (+ o 2))) (* 16777216 (.charCodeAt bb (+ o 3))))))
                      (recur (inc k))))
                  (-ro-mix! x r n)
                  (recur (inc i)
                         (vs.core/rt-bytes acc (b/byte-string
                                   (loop [k 0 acc2 (transient [])]
                                     (if (< k w)
                                       (let [v (aget x k)]
                                         (recur (inc k) (-> acc2 (conj! (bit-and v 255)) (conj! (bit-and (bit-shift-right v 8) 255))
                                                            (conj! (bit-and (bit-shift-right v 16) 255))
                                                            (conj! (bit-and (bit-shift-right v 24) 255)))))
                                       (persistent! acc2)))))))
                acc))]
    (pbkdf2-hmac-sha256 password out 1 dk-len)))

;; ── comparison ──────────────────────────────────────────────────────

(defn constant-time-equal?
  "are bytes a and b equal — every byte of the longer read, the difference OR-accumulated, no early exit (the time
   depends on the lengths only)"
  [a b]
  (let [x (b/byte-string a)
        y (b/byte-string b)
        nx (.-length x)
        ny (.-length y)
        n (max nx ny)]
    ;; WORKAROUND, kept only while the compiler defect stands: a predicate as a loop's tail answers 1 / 0, not a
    ;; boolean (MEASURED 2026-12-08, vs_crypto_kdf_test: (true? 1)). Producer: jit_wasm.vs w5-nilbool-kind sees no
    ;; IRLoop and no recur arm, so backend.vs d-emit-as-boxed boxes the loop's i32 as a number. Repro:
    ;; test/vs/loop_tail_pred_test.vs. When that fix lands, put (zero? acc) back as the loop's tail.
    (zero? (loop [i 0 acc (if (= nx ny) 0 1)]
             (if (< i n)
               (recur (inc i) (bit-or acc (bit-xor (if (< i nx) (.charCodeAt x i) 0) (if (< i ny) (.charCodeAt y i) 0))))
               acc)))))
