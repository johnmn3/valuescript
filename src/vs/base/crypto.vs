(ns vs.base.crypto
  "vs.base.crypto (was vs.crypto; the base — a program names vs.crypto, the facade over eve.crypto that keeps these names:
   John's layering, INSPECT-SIMULATOR-PLAN U1 L7) — vs.crypto — the kernel's own SHA-256 and AES-256-CTR from a `.vs` program (L16 C6/C7, TL-03). Both run in the code the
   kernel seals blocks and encrypts slabs with (kernel/wasm/sha256.vs, aes.vs), reached through two `program_runtime.vs`
   rows — `vs.core/rt-crypto-sha256` and `vs.core/rt-crypto-aes-ctr` — not through `vs.ir/ir-sha-hex`, which is a separate
   native hasher. Native `.vs` (rule 16): no host interop, no host object; the marshaling is byte strings.

   BYTES. A string IS its bytes (vs/docs/abi.md §Bytes). Every argument below that is `bytes` is a string (its bytes), a
   byte array (`(.getBytes s)`), a vector or a seq of integers — 0..255, or Java's signed -128..127, read mod 256. Every
   result is a byte string. (The one-byte string is `vs.core/byte`, vs/docs/abi.md §Bytes; a user namespace's bare `byte` is Clojure's checked cast.)

     (sha256 bytes)            the 32-byte SHA-256 digest (FIPS 180-4)
     (sha256-hex bytes)        the digest as 64 lowercase hex characters
     (aes-ctr key iv bytes)    bytes XOR the AES-256-CTR keystream (NIST SP 800-38A F.5.5): key 32 bytes, iv the 16-byte
                               initial counter block (the whole block counts, big-endian, as OpenSSL's CTR). CTR is its
                               own inverse: encrypt and decrypt are this one call. A key or iv of another length is
                               refused (ex-info naming the argument), never padded
     (bytes->hex bytes) (hex->bytes s)   lowercase hex, and back (either case in)
     (byte-string x)           x as a byte string

   NOT A MAC. CTR is confidentiality only: it authenticates nothing, and a (key, iv) pair must never repeat. The
   authenticated mode is AES-256-GCM:

     (aead-seal key iv aad bytes)    NIST SP 800-38D, kernel/wasm/gcm.vs: key 32 bytes, iv 12 bytes (96-bit), aad any bytes
                                     (authenticated, not encrypted; \"\" for none) -> ciphertext ‖ tag (the 16-byte tag),
                                     the sealed layout WebCrypto's AES-GCM returns
     (aead-open key iv aad sealed)   -> the plaintext bytes; throws ex-info {:reason :aead/auth-failed} when the tag does
                                     not verify (a wrong key; an altered ciphertext, tag, iv or aad; a sealed input shorter
                                     than the tag) — no plaintext out. A key or iv of another length is refused (ex-info
                                     naming the argument, no :reason), never padded

   TIMING. The AES rounds are aes.vs's table S-box (kernel/wasm/aes.vs): its lookups are indexed by key- and data-dependent
   bytes, so a co-resident cache-timing observer could in principle read them — AES-CTR and AES-GCM here are not constant-time
   end to end (gcm.vs's GHASH is masked, not branched, and its tag compare has no early exit; its header says the same).
   SHA-256 has no secret-dependent index. Key bytes pass through the staging block of one row call and stay in the freed block
   (the kernel forgets memory, it does not scrub it).

   THE IV IS THE CALLER'S. A (key, iv) pair must never repeat (GCM under a repeated pair leaks the XOR of the plaintexts and
   the GHASH key). A compiled program has no entropy source (vs/docs/abi.md), so nothing here makes an iv." {:vs/lang true})

;; ── byte strings ────────────────────────────────────────────────────

(def -byte-strs (atom nil))   ;; the 256 one-byte strings, byte b at index b (a vector), made once on first use: a user
                              ;; namespace's make-array / aget / aset are core.clj's typed Java arrays, not the language's

(defn- -fill-byte-strs! []
  (let [t (__vs-rt-strleaf 256)]
    (loop [b 0]
      (when (< b 256)
        (__vs-rt-strput t b (vs.core/byte b))
        (recur (inc b))))
    (reset! -byte-strs (mapv (fn [b] (.slice t b (inc b))) (range 256)))))   ;; byte slices: bytes >= 0x80 are not chars

(defn- -byte-str [b]
  (when (nil? (deref -byte-strs)) (-fill-byte-strs!))
  (nth (deref -byte-strs) b))

(defn- -refuse [who msg data]
  (throw (ex-info (str who ": " msg) (assoc data :who who))))

(defn- -array? [x] (< 0 (vs.core/rt-arr-kind x)))

(defn- -byte-at
  "element i of the array, vector or seq `x`, as 0..255"
  [who x i get-fn]
  (let [b (get-fn x i)]
    (when (not (and (number? b) (integer? b) (>= b -128) (<= b 255)))
      (-refuse who (str "byte " i " is " (pr-str b) ", not an integer -128..255") {:index i}))
    (if (< b 0) (+ b 256) b)))

(defn byte-string
  "x as a byte string: a string is its own bytes; a byte array, vector or seq of integers is the string of those bytes"
  [x]
  (cond
    (string? x) x
    (binary? x) x   ;; U1b: the binary (B1) as itself — the kernel's crypto rows read it in place and answer a binary
    (nil? x) (-refuse "vs.crypto" "expected bytes, got nil" {})
    (or (vector? x) (-array? x))
      (let [n (count x)
            out (__vs-rt-strleaf n)
            get-fn (if (vector? x) nth aget)]
        (loop [i 0]
          (when (< i n)
            (__vs-rt-strput out i (-byte-str (-byte-at "vs.crypto" x i get-fn)))
            (recur (inc i))))
        (vs.core/rt-strleaf-done out))   ;; V17: sealed by its builder
    (sequential? x) (byte-string (vec x))
    :else (-refuse "vs.crypto" (str "expected bytes (a string, a byte array, a vector or a seq of integers), got "
                                    (pr-str x)) {})))

;; ── hex ─────────────────────────────────────────────────────────────

(def -hex-digits "0123456789abcdef")

(defn bytes->hex
  "the lowercase hex of the bytes of x (two characters a byte)"
  [x]
  (let [s (byte-string x)
        n (.-length s)
        out (__vs-rt-strleaf (* 2 n))]
    (loop [i 0]
      (when (< i n)
        (let [b (.charCodeAt s i)]
          (__vs-rt-strput out (* 2 i) (.substring -hex-digits (quot b 16) (+ 1 (quot b 16))))
          (__vs-rt-strput out (+ 1 (* 2 i)) (.substring -hex-digits (rem b 16) (+ 1 (rem b 16)))))
        (recur (inc i))))
    (vs.core/rt-strleaf-done out)))   ;; V17: sealed by its builder

(defn- -hex-val [c]
  (cond (and (>= c 48) (<= c 57)) (- c 48)
        (and (>= c 97) (<= c 102)) (- c 87)
        (and (>= c 65) (<= c 70)) (- c 55)
        :else (-refuse "vs.crypto/hex->bytes" (str "not a hex digit: " c) {:char c})))

(defn hex->bytes
  "the byte string of a hex string (either case); an odd length or a non-hex character is refused"
  [h]
  (when (not (string? h)) (-refuse "vs.crypto/hex->bytes" "expected a string" {}))
  (let [n (.-length h)]
    (when (odd? n) (-refuse "vs.crypto/hex->bytes" "odd number of hex digits" {:length n}))
    (let [out (__vs-rt-strleaf (quot n 2))]
      (loop [i 0]
        (when (< i n)
          (__vs-rt-strput out (quot i 2)
                          (-byte-str (+ (* 16 (-hex-val (.charCodeAt h i))) (-hex-val (.charCodeAt h (+ i 1))))))
          (recur (+ i 2))))
      (vs.core/rt-strleaf-done out))))   ;; V17: sealed by its builder

;; ── SHA-256 ─────────────────────────────────────────────────────────

(defn sha256
  "the 32-byte SHA-256 digest of bytes, as a byte string (the kernel's sha256.vs)"
  [x]
  (vs.core/rt-crypto-sha256 (byte-string x)))

(defn sha256-hex
  "the SHA-256 of bytes as 64 lowercase hex characters"
  [x]
  (bytes->hex (sha256 x)))

;; ── AES-256-CTR ─────────────────────────────────────────────────────

(defn aes-ctr
  "bytes XOR the AES-256-CTR keystream (NIST SP 800-38A F.5.5): key 32 bytes, iv the 16-byte initial counter block;
   a byte string of the same length. Encrypt and decrypt are this call."
  [key iv x]
  (let [k (byte-string key)
        v (byte-string iv)]
    (when (not= 32 (.-length k)) (-refuse "vs.crypto/aes-ctr" (str "the key is " (.-length k) " bytes, not 32") {:argument :key}))
    (when (not= 16 (.-length v)) (-refuse "vs.crypto/aes-ctr" (str "the iv is " (.-length v) " bytes, not 16") {:argument :iv}))
    (vs.core/rt-crypto-aes-ctr k v (byte-string x))))

;; ── AES-256-GCM ─────────────────────────────────────────────────────

(defn- -aead-args [who key iv aad]
  (let [k (byte-string key)
        v (byte-string iv)
        a (if (nil? aad) "" (byte-string aad))]
    (when (not= 32 (.-length k)) (-refuse who (str "the key is " (.-length k) " bytes, not 32") {:argument :key}))
    (when (not= 12 (.-length v)) (-refuse who (str "the iv is " (.-length v) " bytes, not 12") {:argument :iv}))
    [k v a]))

(defn aead-seal
  "AES-256-GCM seal (NIST SP 800-38D): ciphertext ‖ the 16-byte tag, as a byte string. key 32 bytes, iv 12 bytes, aad any
   bytes (nil or \"\" for none)."
  [key iv aad x]
  (let [[k v a] (-aead-args "vs.crypto/aead-seal" key iv aad)]
    (vs.core/rt-crypto-aead-seal k v a (byte-string x))))

(defn aead-open
  "AES-256-GCM open: the plaintext of a sealed byte string (ciphertext ‖ tag), or ex-info {:reason :aead/auth-failed} when
   the tag does not verify. The tag is checked before any byte is decrypted; nothing of a forged message is returned."
  [key iv aad sealed]
  (let [[k v a] (-aead-args "vs.crypto/aead-open" key iv aad)
        p (vs.core/rt-crypto-aead-open k v a (byte-string sealed))]
    (when (nil? p)
      (throw (ex-info "vs.crypto/aead-open: authentication failed" {:reason :aead/auth-failed :who "vs.crypto/aead-open"})))
    p))
