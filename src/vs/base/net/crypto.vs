(ns vs.base.net.crypto
  "vs.base.net.crypto (was vs.net.blob-crypto; the base — a program names vs.net.crypto, the facade over eve.net.crypto that keeps these names: John's layering, INSPECT-SIMULATOR-PLAN U1 L8) — vs.net.blob-crypto — blob encryption with a per-block key (L14 C8, G11), byte-identical to VSv1's crypto.js
   `encryptBlob` / `decryptBlob` and to the kernel's own enc.vs / aes.vs (the same functions, in `.vs` that a program
   can call; the kernel's are not program-callable until a surface is added to the runtime).

     block key = HKDF-SHA256(ikm = the 32-byte GAK, salt = the block's 16-byte nonce,
                             info = page-id:u16 BE ‖ slot-idx:u32 BE, L = 32)        (an all-zero nonce — a
                             crypto-shredded block — derives no key: nil)
     IV        = SHA-256(block key)[0..16)
     cipher    = AES-256-CTR from the IV, the whole 16-byte counter incremented big-endian per block (OpenSSL CTR,
                 NIST SP 800-38A F.5.5); encrypting and decrypting are the one transform.

   Two blocks of the same plaintext under different (nonce, page, slot) get different keys, so different ciphertexts.
   CTR alone does not authenticate: a flipped ciphertext byte flips a plaintext bit. A blob is addressed by the SHA-256 of
   its plaintext (vs.net.blob-io), so `decrypt-blob` takes that address and throws `blob authentication failed` when the
   plaintext it recovers does not hash to it — the check VSv1's fetch path made.

   Bytes are vectors of 0..255 in and out of the primitives; the blob functions take a byte string (a string whose
   characters are bytes) or a vector and answer a byte string. A ctx is {:gak :nonce :page-id :slot-idx} (also the
   plain-object spelling {\"gak\" … \"pageId\" … \"slotIdx\" …}); gak and nonce are byte strings or vectors.

   Computation, not a host call (rule 16 arm a): AES, HKDF, HMAC and SHA-256 are written here and in vs.net.s3-sign.
   Speed: AES here runs on persistent vectors — the correctness path (its measured cost is in the L14 ledger); a hot
   path wants the kernel's aes.vs behind a program-level export." {:vs/lang true}
  (:require [vs.net.s3-sign :as s3]
            [vs.base.net.bytes :as bytes]))

;; ── bytes ───────────────────────────────────────────────────────────

(defn- -ints [x]
  (cond (nil? x) []
        (bytes/byte-string? x) (mapv (fn [i] (.charCodeAt x i)) (range (.-length x)))   ; .-length: count is the character count
        :else (vec x)))

(defn- -bytes-str [v] (bytes/of-ints v))   ;; a byte join (U1b: `str` is a text join, which drops a leading 0x01 and rewrites a split surrogate pair)
(defn- -bs [x] (if (bytes/byte-string? x) x (bytes/of-ints (-ints x))))

;; ── AES-256 (FIPS-197) ──────────────────────────────────────────────

(defn- -rotl8 [x n] (bit-and (bit-or (bit-shift-left x n) (bit-shift-right x (- 8 n))) 255))

;; the S-box by the generator walk over GF(2^8): p runs through powers of 3, q through their inverses
(defn- -build-sbox []
  (loop [p 1 q 1 sb (assoc (vec (repeat 256 0)) 0 99)]
    (let [p2 (bit-and (bit-xor (bit-xor p (bit-shift-left p 1)) (if (not= 0 (bit-and p 128)) 27 0)) 255)
          q1 (bit-and (bit-xor q (bit-shift-left q 1)) 255)
          q2 (bit-and (bit-xor q1 (bit-shift-left q1 2)) 255)
          q3 (bit-and (bit-xor q2 (bit-shift-left q2 4)) 255)
          q4 (bit-xor q3 (if (not= 0 (bit-and q3 128)) 9 0))
          x  (bit-xor (bit-xor (bit-xor (bit-xor q4 (-rotl8 q4 1)) (-rotl8 q4 2)) (-rotl8 q4 3)) (-rotl8 q4 4))
          sb2 (assoc sb p2 (bit-xor x 99))]
      (if (= p2 1) sb2 (recur p2 q4 sb2)))))

(def -SBOX (-build-sbox))

(defn- -sub-word [w] (mapv (fn [b] (nth -SBOX b)) w))

(def -RCON [1 2 4 8 16 32 64])

;; key expansion for a 32-byte key: 60 four-byte words, as 15 round keys of 16 bytes
(defn- -expand-key [key]
  (let [w0 (mapv (fn [i] (subvec key (* 4 i) (+ (* 4 i) 4))) (range 8))
        ws (loop [i 8 w w0]
             (if (< i 60)
               (let [prev (nth w (- i 1))
                     t (cond (= 0 (mod i 8))
                             (let [rot [(nth prev 1) (nth prev 2) (nth prev 3) (nth prev 0)]
                                   sub (-sub-word rot)]
                               (assoc sub 0 (bit-xor (nth sub 0) (nth -RCON (- (quot i 8) 1)))))
                             (= 4 (mod i 8)) (-sub-word prev)
                             :else prev)
                     base (nth w (- i 8))]
                 (recur (+ i 1) (conj w (mapv (fn [a b] (bit-xor a b)) base t))))
               w))]
    (mapv (fn [r] (vec (mapcat identity (subvec ws (* 4 r) (+ (* 4 r) 4))))) (range 15))))

(def -SHIFT (mapv (fn [i] (let [r (mod i 4) c (quot i 4)] (+ r (* 4 (mod (+ c r) 4))))) (range 16)))

(defn- -xtime [x] (bit-and (bit-xor (bit-shift-left x 1) (if (not= 0 (bit-and x 128)) 27 0)) 255))

(defn- -mix-col [a0 a1 a2 a3]
  (let [x0 (-xtime a0) x1 (-xtime a1) x2 (-xtime a2) x3 (-xtime a3)]
    [(bit-xor (bit-xor (bit-xor x0 (bit-xor x1 a1)) a2) a3)
     (bit-xor (bit-xor (bit-xor a0 x1) (bit-xor x2 a2)) a3)
     (bit-xor (bit-xor (bit-xor a0 a1) x2) (bit-xor x3 a3))
     (bit-xor (bit-xor (bit-xor x0 a0) (bit-xor a1 a2)) x3)]))

(defn- -sub-shift [st]
  (mapv (fn [i] (nth -SBOX (nth st (nth -SHIFT i)))) (range 16)))

(defn- -mix [st]
  (vec (mapcat (fn [c] (-mix-col (nth st (* 4 c)) (nth st (+ (* 4 c) 1)) (nth st (+ (* 4 c) 2)) (nth st (+ (* 4 c) 3))))
               (range 4))))

(defn- -ark [st rk] (mapv (fn [a b] (bit-xor a b)) st rk))

(defn aes256-encrypt-block
  "one 16-byte block under a 32-byte key (vectors of 0..255)"
  [key block]
  (let [rks (-expand-key key)
        st (-ark block (nth rks 0))
        st (loop [r 1 st st]
             (if (< r 14)
               (recur (+ r 1) (-ark (-mix (-sub-shift st)) (nth rks r)))
               st))]
    (-ark (-sub-shift st) (nth rks 14))))

(defn- -ctr-inc [ctr]
  (loop [i 15 c ctr]
    (if (< i 0)
      c
      (let [b (bit-and (+ (nth c i) 1) 255)
            c2 (assoc c i b)]
        (if (not= b 0) c2 (recur (- i 1) c2))))))

(defn aes256-ctr
  "data XOR the AES-256-CTR keystream from the 16-byte iv under a 32-byte key: the cipher in both directions — a
   vector of bytes, as before. The kernel's AES-256-CTR row does the work (U1b inventory: this ran the cipher in VS over
   persistent vectors, a block at a time, though the kernel has the row); -aes256-ctr-vs is the reference it replaced."
  [key iv data]
  (bytes/ints (vs.core/rt-crypto-aes-ctr (-bs key) (-bs iv) (-bs data))))

(defn- -aes256-ctr-vs
  [key iv data]
  (let [rks (-expand-key key)
        n (count data)
        enc (fn [blk]
              (let [st (-ark blk (nth rks 0))
                    st (loop [r 1 st st]
                         (if (< r 14) (recur (+ r 1) (-ark (-mix (-sub-shift st)) (nth rks r))) st))]
                (-ark (-sub-shift st) (nth rks 14))))]
    (loop [i 0 ctr (vec iv) out []]
      (if (< i n)
        (let [ks (enc ctr)
              m (min 16 (- n i))]
          (recur (+ i 16) (-ctr-inc ctr)
                 (into out (map (fn [j] (bit-xor (nth data (+ i j)) (nth ks j))) (range m)))))
        out))))

;; ── HKDF-SHA256 (RFC 5869) ──────────────────────────────────────────

(defn hmac-sha256 [key msg] (s3/hmacSha256 (vec key) (vec msg)))

(defn hkdf-sha256
  "n bytes of RFC 5869 extract-then-expand; an empty salt is 32 zero bytes (the RFC's default)"
  [ikm salt info n]
  (let [salt (if (zero? (count salt)) (vec (repeat 32 0)) (vec salt))
        prk (hmac-sha256 salt ikm)]
    (loop [t [] out [] ctr 1]
      (if (>= (count out) n)
        (subvec out 0 n)
        (let [t2 (hmac-sha256 prk (conj (into (vec t) info) ctr))]
          (recur t2 (into out t2) (+ ctr 1)))))))

;; ── the per-block key and IV ────────────────────────────────────────

(defn- -key-of [ctx camel kebab]
  (let [v (get ctx kebab)
        v (if (nil? v) (get ctx camel) v)
        v (if (nil? v) (get ctx (str ":" (name kebab))) v)]
    v))

(defn derive-block-key
  "the 32-byte key of one block (vector), nil for an all-zero nonce (a crypto-shredded block)"
  [gak nonce page-id slot-idx]
  (let [nonce (-ints nonce)]
    (if (every? zero? nonce)
      nil
      (hkdf-sha256 (-ints gak) nonce
                   [(bit-and (unsigned-bit-shift-right page-id 8) 255) (bit-and page-id 255)
                    (bit-and (unsigned-bit-shift-right slot-idx 24) 255) (bit-and (unsigned-bit-shift-right slot-idx 16) 255)
                    (bit-and (unsigned-bit-shift-right slot-idx 8) 255) (bit-and slot-idx 255)]
                   32))))

(defn blob-iv
  "the 16-byte IV of a block key: SHA-256(key)[0..16)"
  [block-key]
  (subvec (s3/hexToBytes (s3/sha256Hex (vec block-key))) 0 16))

(defn ctx-block-key
  "the block key a ctx {:gak :nonce :page-id :slot-idx} names (nil: shredded)"
  [ctx]
  (derive-block-key (-key-of ctx "gak" :gak) (-key-of ctx "nonce" :nonce)
                    (or (-key-of ctx "pageId" :page-id) 0) (or (-key-of ctx "slotIdx" :slot-idx) 0)))

;; ── blobs ───────────────────────────────────────────────────────────

(defn crypt-blob
  "the AES-256-CTR transform of a blob under its ctx's block key: encrypts a plaintext, decrypts a ciphertext (the same
   transform); a byte string. Throws when the ctx names a shredded block."
  [ctx bytes]
  (let [k (ctx-block-key ctx)]
    (if (nil? k)
      (throw (ex-info "blob-crypto: the block's nonce is all zero (crypto-shredded): no key" {}))
      (vs.core/rt-crypto-aes-ctr (-bs k) (-bs (blob-iv k)) (-bs bytes)))))   ;; the kernel's row, byte string out

(defn encrypt-blob [ctx plain] (crypt-blob ctx plain))

(defn decrypt-blob
  "the plaintext of a ciphertext. With `sha` (the 64-character hex SHA-256 the blob is addressed by) the recovered
   plaintext must hash to it, else this throws `blob authentication failed`."
  ([ctx cipher] (crypt-blob ctx cipher))
  ([ctx cipher sha]
   (let [plain (crypt-blob ctx cipher)]
     (if (= (bytes/hex (vs.core/rt-crypto-sha256 (if (bytes/byte-string? plain) plain (-bytes-str plain)))) sha)
       plain
       (throw (ex-info (str "blob authentication failed: the recovered bytes do not hash to " sha) {:sha sha}))))))
