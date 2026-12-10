(ns java.io.OutputStream
  "java.io.OutputStream — the abstract byte output stream (UP1 A6b). A concrete stream keeps its fields in one atom,
   the instance's :st, and implements the internal `-writeBytes` [this bs] (a byte string); this class implements
   the Java overloads on it: write (int b) — its low 8 bits — / (byte[]) / (byte[] off len), flush, close. A byte[]
   is a byte string, or any seqable of numbers (the low 8 bits of each)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.IOException]
            [java.io.Reader :as r]
            [java.nio.charset.Charset :as cs]))

(defn -st "the instance's state atom" [this] (get this :st))

(defn -write-bytes [this bs] (i/invoke this "-writeBytes" bs))

(defn -write
  "OutputStream.write, every overload"
  ([this b]
   (cond (number? b) (-write-bytes this (vs.core/byte (bit-and b 255)))
         (nil? b) (i/throw! "java.lang.NullPointerException" nil)
         :else (-write-bytes this (cs/-byte-string b))))
  ([this b off len]
   (let [bs (cs/-byte-string b)]
     (r/-check-range off len (.-length bs))
     (-write-bytes this (.slice bs off (+ off len))))))

(defn nullOutputStream []
  (i/new-object "java.io.OutputStream" {:st (atom {:closed false})}))

(i/register-class! "java.io.Flushable" {:super nil :interfaces []})

(i/register-class! "java.io.OutputStream"
  {:super "java.lang.Object" :interfaces ["java.io.Closeable" "java.io.Flushable"]
   :methods {"-writeBytes" (fn [this bs] (if (get @(-st this) :closed) (i/throw! "java.io.IOException" "Stream closed") nil))
             "write"       -write
             "flush"       (fn [this] nil)
             "close"       (fn [this] (swap! (-st this) assoc :closed true) nil)}})
