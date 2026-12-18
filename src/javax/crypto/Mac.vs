(ns javax.crypto.Mac
  "javax.crypto.Mac — HmacSHA256 (RFC 2104 over the kernel's SHA-256): getInstance \"HmacSHA256\" (any other algorithm is
   java.security.NoSuchAlgorithmException), init with a key, update with a byte, a byte[] or a slice of one, doFinal
   (with a last byte[] or none) answering the 32-byte MAC as a byte[] and resetting the input, reset, getMacLength,
   getAlgorithm. ring's cookie session store signs every session it writes with it."
  {:vs/lang true}
  (:require [vs.interop :as i]
            [vs.base.crypto :as b]
            [java.security.GeneralSecurityException]
            [javax.crypto.Cipher :as c]))

(defn- -sha256 [xs]
  (let [r (b/sha256 (b/byte-string xs))]
    (if (string? r) (mapv (fn [k] (.charCodeAt r k)) (range (count r))) (c/-u8 r))))

(defn -hmac
  "HMAC-SHA256 of the bytes msg under the bytes key (vectors of 0..255): 32 bytes"
  [key msg]
  (let [k (if (> (count key) 64) (-sha256 key) key)
        k (into k (repeat (- 64 (count k)) 0))
        pad (fn [x] (mapv (fn [b] (bit-xor b x)) k))]
    (-sha256 (into (pad 92) (-sha256 (into (pad 54) msg))))))

(defn getInstance
  "the MAC of the algorithm `alg`: HmacSHA256"
  ([alg]
   (when-not (= "HMACSHA256" (.toUpperCase (str alg)))
     (i/throw! "java.security.NoSuchAlgorithmException" (str "Algorithm " alg " not available")))
   (i/new-object "javax.crypto.Mac" {:alg "HmacSHA256" :st (atom {:key nil :buf []})}))
  ([alg provider] (getInstance alg)))

(defn- -state [this]
  (let [m @(get this :st)]
    (when (nil? (get m :key)) (i/throw! "java.lang.IllegalStateException" "MAC not initialized"))
    m))

(defn- -add [this xs] (let [m (-state this)] (reset! (get this :st) (assoc m :buf (into (get m :buf) xs))) nil))

(defn- -key [key]
  (cond (nil? key) (i/throw! "java.security.InvalidKeyException" "Missing key")
        (= "javax.crypto.spec.SecretKeySpec" (i/class-name-of key)) (get key :key)
        :else (c/-u8 (i/invoke key "getEncoded"))))

(defn- -final [this]
  (let [m (-state this)]
    (reset! (get this :st) (assoc m :buf []))
    (c/-bytes (-hmac (get m :key) (get m :buf)))))

(i/register-class! "javax.crypto.Mac"
  {:super "java.lang.Object" :interfaces []
   :methods {"init"         (fn ([this key] (reset! (get this :st) {:key (-key key) :buf []}) nil)
                                ([this key params] (reset! (get this :st) {:key (-key key) :buf []}) nil))
             "update"       (fn ([this x] (-add this (if (number? x) [(bit-and x 255)] (c/-u8 x))))
                                ([this x off len] (-add this (subvec (c/-u8 x) off (+ off len)))))
             "doFinal"      (fn ([this] (-final this))
                                ([this x] (-add this (c/-u8 x)) (-final this)))
             "reset"        (fn [this] (swap! (get this :st) assoc :buf []) nil)
             "getMacLength" (fn [this] 32)
             "getAlgorithm" (fn [this] (get this :alg))}})
