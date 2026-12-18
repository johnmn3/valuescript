(ns javax.crypto.spec.SecretKeySpec
  "javax.crypto.spec.SecretKeySpec — a secret key from its bytes (RAW): (SecretKeySpec. key algorithm) or
   (SecretKeySpec. key offset len algorithm). The bytes are copied at construction, as the JDK copies them; getEncoded
   answers a fresh byte[] of them. ring's cookie store keys its AES cipher and its HmacSHA256 with one."
  {:vs/lang true}
  (:require [vs.interop :as i]
            [javax.crypto.Cipher :as c]))

(defn -make [bs alg]
  (when (nil? bs) (i/throw! "java.lang.IllegalArgumentException" "Missing argument"))
  (when (= 0 (count bs)) (i/throw! "java.lang.IllegalArgumentException" "Empty key"))
  (i/new-object "javax.crypto.spec.SecretKeySpec" {:key bs :alg alg}))

(i/register-class! "javax.crypto.spec.SecretKeySpec"
  {:super "java.lang.Object"
   :interfaces ["java.security.spec.KeySpec" "javax.crypto.SecretKey" "java.security.Key"]
   :ctor (fn ([key alg] (-make (c/-u8 key) alg))
             ([key off len alg] (-make (subvec (c/-u8 key) off (+ off len)) alg)))
   :methods {"getEncoded"   (fn [this] (c/-bytes (get this :key)))
             "getAlgorithm" (fn [this] (get this :alg))
             "getFormat"    (fn [this] "RAW")}})
