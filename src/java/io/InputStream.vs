(ns java.io.InputStream
  "java.io.InputStream — the abstract byte input stream (UP1 A6b). Inside the shims bytes are a VS byte string
   (vs/docs/abi.md, Bytes); a byte[] this answers (readAllBytes, readNBytes) is java.nio.charset.Charset/-byte-array's
   vector of signed numbers. A concrete stream keeps its fields in one atom, the
   instance's :st, and implements the internal `-readBytes` [this n] — a byte string of 1..n bytes, nil at end of
   input — and `-available`; this class implements the Java overloads on them: read () -> 0..255 or -1 / (b) /
   (b off len) into a mutable array (signed byte values, as Java's byte[] holds), readAllBytes, readNBytes, skip,
   skipNBytes, available, mark / reset (unsupported), transferTo, close."
  (:require [vs.interop :as i]
            [java.io.IOException]
            [java.io.EOFException]
            [java.io.Reader :as r]
            [java.nio.charset.Charset :as cs]))

(defn -st "the instance's state atom" [this] (get this :st))

(defn -read-bytes
  "`-readBytes` of the stream `in`: 1..n bytes, nil at end of input"
  [in n]
  (i/invoke in "-readBytes" n))

(defn -signed [b] (if (> b 127) (- b 256) b))

(defn -fill-array!
  "stores the bytes of the byte string `bs` as signed values into the array `b` from `off`; their count"
  [b off bs]
  (if (or (vector? b) (string? b))
    (i/throw! "java.lang.UnsupportedOperationException" "not a mutable byte array"))
  (loop [k 0]
    (if (< k (vs.core/byte-count bs))
      (do (aset b (+ off k) (-signed (.charCodeAt bs k))) (recur (inc k)))
      (vs.core/byte-count bs))))

(defn -read
  "InputStream.read, every overload"
  ([this] (let [bs (-read-bytes this 1)] (if (nil? bs) -1 (.charCodeAt bs 0))))
  ([this b] (i/invoke this "read" b 0 (count b)))
  ([this b off len]
   (r/-check-range off len (count b))
   (if (= len 0)
     0
     (let [bs (-read-bytes this len)] (if (nil? bs) -1 (-fill-array! b off bs))))))

(defn -read-n
  "up to `n` bytes (fewer only at end of input), a byte string"
  [this n]
  (loop [acc [] got 0]
    (if (>= got n)
      (apply bytes acc)
      (let [bs (-read-bytes this (min (- n got) 8192))]
        (if (nil? bs) (apply bytes acc) (recur (conj acc bs) (+ got (vs.core/byte-count bs))))))))

(defn -read-all
  "every byte left in the stream `this`, a byte string"
  [this]
  (loop [acc []]
    (let [bs (-read-bytes this 8192)]
      (if (nil? bs) (apply bytes acc) (recur (conj acc bs))))))

(defn -skip [this n]
  (loop [left n]
    (if (<= left 0)
      (max n 0)
      (let [bs (-read-bytes this (min left 8192))]
        (if (nil? bs) (- n left) (recur (- left (vs.core/byte-count bs))))))))

(defn -transfer-to
  "the rest of `this` written to the OutputStream `out`; the count of bytes"
  [this out]
  (loop [n 0]
    (let [bs (-read-bytes this 8192)]
      (if (nil? bs) n (do (i/invoke out "write" bs) (recur (+ n (vs.core/byte-count bs))))))))

(defn nullInputStream []
  (i/new-object "java.io.InputStream" {:st (atom {:closed false})}))

(i/register-class! "java.io.InputStream"
  {:super "java.lang.Object" :interfaces ["java.io.Closeable"]
   :methods {"-readBytes"    (fn [this n] (if (get @(-st this) :closed) (r/-closed!) nil))
             "-available"    (fn [this] 0)
             "read"          -read
             "readAllBytes"  (fn [this] (cs/-byte-array (-read-all this)))
             "readNBytes"    (fn ([this n]
                                  (if (< n 0) (i/throw! "java.lang.IllegalArgumentException" "len < 0"))
                                  (cs/-byte-array (-read-n this n)))
                                 ([this b off len]
                                  (r/-check-range off len (count b))
                                  (-fill-array! b off (-read-n this len))))
             "skip"          -skip
             "skipNBytes"    (fn [this n] (if (< (-skip this n) n) (i/throw! "java.io.EOFException" nil)) nil)
             "available"     (fn [this] (i/invoke this "-available"))
             "markSupported" (fn [this] false)
             "mark"          (fn [this limit] nil)
             "reset"         (fn [this] (i/throw! "java.io.IOException" "mark/reset not supported"))
             "transferTo"    -transfer-to
             "close"         (fn [this] (swap! (-st this) assoc :closed true) nil)}})
