(ns javax.crypto.Cipher
  "javax.crypto.Cipher — AES (FIPS-197; 128-, 192- and 256-bit keys) in CBC or ECB mode, PKCS5Padding or NoPadding:
   getInstance \"AES/CBC/PKCS5Padding\", \"AES/ECB/PKCS5Padding\", \"AES/CBC/NoPadding\", \"AES/ECB/NoPadding\" or \"AES\"
   (the JDK's default, ECB with PKCS5Padding); any other transformation is java.security.NoSuchAlgorithmException.
   init (ENCRYPT_MODE / DECRYPT_MODE, a key, an IvParameterSpec or a SecureRandom), update, doFinal, getIV,
   getBlockSize, getOutputSize, getAlgorithm, as the JDK's: a CBC encryption given no IV draws one from the host's
   entropy, a CBC decryption given none is java.security.InvalidKeyException \"Parameters missing\", a bad pad is
   javax.crypto.BadPaddingException. doFinal leaves the cipher initialized as init left it.
   The block cipher is pure .vs over vectors of 0..255: the S-box from GF(2^8) inverses and the affine map, the key
   schedule, and the inverse cipher (the kernel's aes.vs has the forward cipher only, for CTR and GCM). ring's cookie
   session store encrypts every session it writes with AES/CBC/PKCS5Padding."
  {:vs/lang true}
  (:require [vs.interop :as i]
            [java.security.GeneralSecurityException]
            [java.security.SecureRandom :as sr]))

(def ENCRYPT_MODE 1)
(def DECRYPT_MODE 2)
(def WRAP_MODE 3)
(def UNWRAP_MODE 4)

(i/register-class! "javax.crypto.BadPaddingException" {:super "java.security.GeneralSecurityException" :interfaces []})
(i/register-class! "javax.crypto.IllegalBlockSizeException"
  {:super "java.security.GeneralSecurityException" :interfaces []})

;; ── bytes ────────────────────────────────────────────────────────────

(defn -u8
  "x (a byte[], a vector or seq of numbers, a byte string) as a vector of 0..255"
  [x]
  (cond (nil? x) (i/throw! "java.lang.IllegalArgumentException" "Null input buffer")
        (string? x) (mapv (fn [k] (bit-and (.charCodeAt x k) 255)) (range (count x)))
        :else (mapv (fn [b] (bit-and b 255)) (vec x))))

(defn -bytes
  "the vector of 0..255 `xs` as a byte[] of the JVM's signed values"
  [xs]
  (byte-array (mapv (fn [b] (if (> b 127) (- b 256) b)) xs)))

;; ── GF(2^8) and the S-boxes ──────────────────────────────────────────

(defn- -xt [a] (bit-and (bit-xor (bit-shift-left a 1) (if (> a 127) 27 0)) 255))

(defn- -gmul [a b]
  (loop [a a b b p 0]
    (if (= b 0) p (recur (-xt a) (bit-shift-right b 1) (if (odd? b) (bit-xor p a) p)))))

;; powers of the generator 3 and their logarithms: x's inverse is 3^(255 - log x)
(def -exp (loop [v [1] i 1] (if (< i 255) (recur (conj v (-gmul (peek v) 3)) (inc i)) v)))
(def -log (reduce (fn [m i] (assoc m (nth -exp i) i)) (vec (repeat 256 0)) (range 255)))

(defn- -rotl8 [b n] (bit-and (bit-or (bit-shift-left b n) (bit-shift-right b (- 8 n))) 255))

(def -sbox
  (mapv (fn [x]
          (let [b (if (= x 0) 0 (nth -exp (mod (- 255 (nth -log x)) 255)))]
            (bit-xor (bit-xor (bit-xor b (-rotl8 b 1)) (bit-xor (-rotl8 b 2) (-rotl8 b 3)))
                     (bit-xor (-rotl8 b 4) 99))))
        (range 256)))

(def -isbox (reduce (fn [v x] (assoc v (nth -sbox x) x)) (vec (repeat 256 0)) (range 256)))

(defn- -mt [k] (mapv (fn [x] (-gmul x k)) (range 256)))
(def -m2 (-mt 2))
(def -m3 (-mt 3))
(def -m9 (-mt 9))
(def -m11 (-mt 11))
(def -m13 (-mt 13))
(def -m14 (-mt 14))

;; ── the key schedule and the block ───────────────────────────────────

(defn -expand
  "the round keys of `key` (16, 24 or 32 bytes): [rounds, a vector of 16 × (rounds + 1) bytes]"
  [key]
  (let [nk (quot (count key) 4)
        nr (+ nk 6)
        total (* 4 (inc nr))
        sb (fn [x] (nth -sbox x))]
    [nr
     (loop [w (vec key) i nk rcon 1]
       (if (>= i total)
         w
         (let [p (* 4 (dec i))
               t0 (nth w p) t1 (nth w (+ p 1)) t2 (nth w (+ p 2)) t3 (nth w (+ p 3))
               first? (= 0 (mod i nk))
               mid? (and (> nk 6) (= 4 (mod i nk)))
               u (cond first? [(bit-xor (sb t1) rcon) (sb t2) (sb t3) (sb t0)]
                       mid? [(sb t0) (sb t1) (sb t2) (sb t3)]
                       :else [t0 t1 t2 t3])
               q (* 4 (- i nk))]
           (recur (conj w (bit-xor (nth w q) (nth u 0)) (bit-xor (nth w (+ q 1)) (nth u 1))
                        (bit-xor (nth w (+ q 2)) (nth u 2)) (bit-xor (nth w (+ q 3)) (nth u 3)))
                  (inc i)
                  (if first? (-xt rcon) rcon)))))]))

(defn- -ark [s w r]
  (let [o (* 16 r)] (mapv (fn [j] (bit-xor (nth s j) (nth w (+ o j)))) (range 16))))

(defn- -sub [s box] (mapv (fn [x] (nth box x)) s))

;; state byte j is row (mod j 4), column (quot j 4)
(defn- -shift [s]
  (mapv (fn [j] (let [r (mod j 4) c (quot j 4)] (nth s (+ r (* 4 (mod (+ c r) 4)))))) (range 16)))

(defn- -ishift [s]
  (mapv (fn [j] (let [r (mod j 4) c (quot j 4)] (nth s (+ r (* 4 (mod (+ c (- 4 r)) 4)))))) (range 16)))

(defn- -x4 [a b c d] (bit-xor (bit-xor a b) (bit-xor c d)))

(defn- -mix [s]
  (vec (mapcat (fn [c]
                 (let [o (* 4 c) a0 (nth s o) a1 (nth s (+ o 1)) a2 (nth s (+ o 2)) a3 (nth s (+ o 3))]
                   [(-x4 (nth -m2 a0) (nth -m3 a1) a2 a3)
                    (-x4 a0 (nth -m2 a1) (nth -m3 a2) a3)
                    (-x4 a0 a1 (nth -m2 a2) (nth -m3 a3))
                    (-x4 (nth -m3 a0) a1 a2 (nth -m2 a3))]))
               (range 4))))

(defn- -imix [s]
  (vec (mapcat (fn [c]
                 (let [o (* 4 c) a0 (nth s o) a1 (nth s (+ o 1)) a2 (nth s (+ o 2)) a3 (nth s (+ o 3))]
                   [(-x4 (nth -m14 a0) (nth -m11 a1) (nth -m13 a2) (nth -m9 a3))
                    (-x4 (nth -m9 a0) (nth -m14 a1) (nth -m11 a2) (nth -m13 a3))
                    (-x4 (nth -m13 a0) (nth -m9 a1) (nth -m14 a2) (nth -m11 a3))
                    (-x4 (nth -m11 a0) (nth -m13 a1) (nth -m9 a2) (nth -m14 a3))]))
               (range 4))))

(defn -encrypt-block
  "the 16 bytes `in` enciphered under the schedule [nr w] (FIPS-197 §5.1)"
  [[nr w] in]
  (loop [s (-ark in w 0) r 1]
    (if (< r nr)
      (recur (-ark (-mix (-shift (-sub s -sbox))) w r) (inc r))
      (-ark (-shift (-sub s -sbox)) w nr))))

(defn -decrypt-block
  "the 16 bytes `in` deciphered under the schedule [nr w] (FIPS-197 §5.3)"
  [[nr w] in]
  (loop [s (-ark in w nr) r (dec nr)]
    (if (> r 0)
      (recur (-imix (-ark (-sub (-ishift s) -isbox) w r)) (dec r))
      (-ark (-sub (-ishift s) -isbox) w 0))))

(defn- -xor16 [a b] (mapv (fn [j] (bit-xor (nth a j) (nth b j))) (range 16)))

;; ── the cipher object ────────────────────────────────────────────────

(defn- -split-slash [t]
  (loop [k 0 start 0 out []]
    (cond (= k (count t)) (conj out (subs t start k))
          (= 47 (.charCodeAt t k)) (recur (inc k) (inc k) (conj out (subs t start k)))
          :else (recur (inc k) start out))))

(defn -upper
  "s with its ASCII letters upper-cased: an algorithm name's spelling, read here by its own units (no host string method)"
  [s]
  (apply str (map (fn [k] (let [u (.charCodeAt s k)] (char (if (and (>= u 97) (<= u 122)) (- u 32) u)))) (range (count s)))))

(defn getInstance
  "the cipher of the transformation `t`: AES in CBC or ECB mode, PKCS5Padding or NoPadding"
  ([t]
   (let [parts (-split-slash (str t))
         [alg mode pad] (if (= 1 (count parts)) [(nth parts 0) "ECB" "PKCS5PADDING"] parts)
         mode (-upper (or mode "")) pad (-upper (or pad ""))]
     (when-not (and (= 3 (if (= 1 (count parts)) 3 (count parts)))
                    (= "AES" (-upper alg))
                    (or (= mode "CBC") (= mode "ECB"))
                    (or (= pad "PKCS5PADDING") (= pad "NOPADDING")))
       (i/throw! "java.security.NoSuchAlgorithmException" (str "Cannot find any provider supporting " t)))
     (i/new-object "javax.crypto.Cipher"
                   {:t (str t) :cbc (= mode "CBC") :pad (= pad "PKCS5PADDING")
                    :st (atom {:mode 0 :ks nil :iv nil :prev nil :buf []})})))
  ([t provider] (getInstance t)))

(defn- -key-bytes [key]
  (cond (nil? key) (i/throw! "java.security.InvalidKeyException" "No installed provider supports this key: (null)")
        (= "javax.crypto.spec.SecretKeySpec" (i/class-name-of key)) (get key :key)
        :else (-u8 (i/invoke key "getEncoded"))))

(defn- -random-iv []
  (let [b (byte-array 16)] (sr/-next-bytes! b) (-u8 b)))

(defn- -init [this mode key params]
  (let [k (-key-bytes key)
        n (count k)
        cbc (get this :cbc)
        iv (when (and params (= "javax.crypto.spec.IvParameterSpec" (i/class-name-of params))) (get params :iv))]
    (when-not (or (= n 16) (= n 24) (= n 32))
      (i/throw! "java.security.InvalidKeyException" (str "Invalid AES key length: " n " bytes")))
    (when-not (or (= mode 1) (= mode 2))
      (i/throw! "java.lang.UnsupportedOperationException" (str "Unsupported mode " mode)))
    (when (and iv (not cbc))
      (i/throw! "java.security.InvalidAlgorithmParameterException" "ECB mode cannot use IV"))
    (when (and iv (not= 16 (count iv)))
      (i/throw! "java.security.InvalidAlgorithmParameterException" "Wrong IV length: must be 16 bytes long"))
    (when (and cbc (= mode 2) (nil? iv))
      (i/throw! "java.security.InvalidKeyException" "Parameters missing"))
    (let [iv (if (and cbc (nil? iv)) (-random-iv) iv)]
      (reset! (get this :st) {:mode mode :ks (-expand k) :iv iv :prev iv :buf []})
      nil)))

(defn- -run-blocks
  "the cipher's state m run over the whole blocks of xs (a multiple of 16 bytes): [output, the chaining block]"
  [this m xs]
  (let [ks (get m :ks) enc? (= 1 (get m :mode)) cbc (get this :cbc)]
    (loop [k 0 prev (get m :prev) out (transient [])]
      (if (>= k (count xs))
        [(persistent! out) prev]
        (let [blk (subvec xs k (+ k 16))
              o (if enc?
                  (-encrypt-block ks (if cbc (-xor16 blk prev) blk))
                  (let [d (-decrypt-block ks blk)] (if cbc (-xor16 d prev) d)))
              out (reduce conj! out o)]
          (recur (+ k 16) (if cbc (if enc? o blk) prev) out))))))

(defn- -state [this]
  (let [m @(get this :st)]
    (when (= 0 (get m :mode)) (i/throw! "java.lang.IllegalStateException" "Cipher not initialized"))
    m))

(defn- -update [this xs]
  (let [m (-state this)
        buf (into (get m :buf) xs)
        n (count buf)
        ;; a decryption with padding keeps its last whole block back: it may be the pad
        keep (if (and (= 2 (get m :mode)) (get this :pad))
               (let [r (mod n 16)] (if (and (= r 0) (> n 0)) 16 r))
               (mod n 16))
        [out prev] (-run-blocks this m (subvec buf 0 (- n keep)))]
    (reset! (get this :st) (assoc m :buf (subvec buf (- n keep)) :prev prev))
    out))

(defn- -final [this xs]
  (let [m (-state this)
        buf (into (get m :buf) xs)
        n (count buf)
        enc? (= 1 (get m :mode))
        pad? (get this :pad)
        buf (if (and enc? pad?) (let [p (- 16 (mod n 16))] (into buf (repeat p p))) buf)]
    (when (not= 0 (mod (count buf) 16))
      (i/throw! "javax.crypto.IllegalBlockSizeException"
                (if enc?
                  "Input length not multiple of 16 bytes"
                  "Input length must be multiple of 16 when decrypting with padded cipher")))
    (let [[out _] (-run-blocks this m buf)]
      (reset! (get this :st) (assoc m :buf [] :prev (get m :iv)))
      (if (and (not enc?) pad?)
        (let [c (count out)
              p (if (> c 0) (nth out (dec c)) 0)]
          (when (or (< p 1) (> p 16) (> p c) (not (every? (fn [b] (= b p)) (subvec out (- c p)))))
            (i/throw! "javax.crypto.BadPaddingException"
                      "Given final block not properly padded. Such issues can arise if a bad key is used during decryption."))
          (subvec out 0 (- c p)))
        out))))

(defn- -slice [data off len] (subvec (-u8 data) off (+ off len)))

(i/register-class! "javax.crypto.Cipher"
  {:super "java.lang.Object" :interfaces []
   :methods {"init"          (fn ([this mode key] (-init this mode key nil))
                                 ([this mode key params] (-init this mode key params))
                                 ([this mode key params random] (-init this mode key params)))
             "update"        (fn ([this data] (-bytes (-update this (-u8 data))))
                                 ([this data off len] (-bytes (-update this (-slice data off len)))))
             "doFinal"       (fn ([this] (-bytes (-final this [])))
                                 ([this data] (-bytes (-final this (-u8 data))))
                                 ([this data off len] (-bytes (-final this (-slice data off len)))))
             "getIV"         (fn [this] (let [iv (get @(get this :st) :iv)] (when iv (-bytes iv))))
             "getBlockSize"  (fn [this] 16)
             "getOutputSize" (fn [this n] (let [t (+ n (count (get @(get this :st) :buf)))]
                                            (if (get this :pad) (* 16 (inc (quot t 16))) t)))
             "getAlgorithm"  (fn [this] (get this :t))}})
