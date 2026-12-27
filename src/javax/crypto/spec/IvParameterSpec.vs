(ns javax.crypto.spec.IvParameterSpec
  "javax.crypto.spec.IvParameterSpec — an initialization vector: (IvParameterSpec. iv) or (IvParameterSpec. iv offset
   len). The bytes are copied at construction; getIV answers a fresh byte[] of them."
  {:vs/lang true}
  (:require [vs.interop :as i]
            [javax.crypto.Cipher :as c]))

(defn -make [bs]
  (i/new-object "javax.crypto.spec.IvParameterSpec" {:iv bs}))

(i/register-class! "javax.crypto.spec.IvParameterSpec"
  {:super "java.lang.Object"
   :interfaces ["java.security.spec.AlgorithmParameterSpec"]
   :ctor (fn ([iv] (when (nil? iv) (i/throw! "java.lang.NullPointerException" "IV missing"))
                   (-make (c/-u8 iv)))
             ([iv off len] (-make (subvec (c/-u8 iv) off (+ off len)))))
   :methods {"getIV" (fn [this] (c/-bytes (get this :iv)))}})
