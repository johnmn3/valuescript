(ns java.io.Reader
  "java.io.Reader — the abstract character reader (UP1 A6b). A character is a code point (VS text is UTF-8; the JDK's
   UTF-16 units differ only past U+FFFF). A concrete reader keeps its fields in one atom, the instance's :st, and
   implements two internal methods: `-readChars` [this n] — a vector of 1..n code points, nil at end of input,
   java.io.IOException \"Stream closed\" when closed — and `-ready` [this]; this class implements the Java overloads
   on them: read () / (cbuf) / (cbuf off len), skip, ready, mark / reset (unsupported), transferTo. A cbuf is a
   mutable array (aset); a character stored in one is a char (UP1 A1: its own value class)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.IOException]
            [java.nio.charset.Charset :as cs]))

(defn -st "the instance's state atom" [this] (get this :st))

(defn -closed! [] (i/throw! "java.io.IOException" "Stream closed"))

(defn -read-chars
  "`-readChars` of the reader `r`: 1..n code points, nil at end of input"
  [r n]
  (i/invoke r "-readChars" n))

(defn -check-range
  "Objects.checkFromIndexSize(off, len, length): java.lang.IndexOutOfBoundsException when out of range"
  [off len length]
  (if (or (< off 0) (< len 0) (> (+ off len) length))
    (i/throw! "java.lang.IndexOutOfBoundsException"
              (str "Range [" off ", " off " + " len ") out of bounds for length " length))))

(defn -fill-array!
  "stores the code points `v` as characters into the array `cbuf` from `off`; their count"
  [cbuf off v]
  (if (vector? cbuf)
    (i/throw! "java.lang.UnsupportedOperationException" "a vector is not a mutable char array"))
  (loop [k 0]
    (if (< k (count v))
      (do (aset cbuf (+ off k) (char (nth v k))) (recur (inc k)))
      (count v))))

(defn -read
  "Reader.read, every overload, over `-readChars`"
  ([this] (let [v (-read-chars this 1)] (if (nil? v) -1 (first v))))
  ([this cbuf] (i/invoke this "read" cbuf 0 (count cbuf)))
  ([this cbuf off len]
   (-check-range off len (count cbuf))
   (if (= len 0)
     0
     (let [v (-read-chars this len)] (if (nil? v) -1 (-fill-array! cbuf off v))))))

(defn -skip
  "Reader.skip: up to n characters read and dropped; the count"
  [this n]
  (if (< n 0) (i/throw! "java.lang.IllegalArgumentException" "skip value is negative"))
  (loop [left n]
    (if (<= left 0)
      n
      (let [v (-read-chars this (min left 8192))]
        (if (nil? v) (- n left) (recur (- left (count v))))))))

(defn -read-all
  "everything left in the reader `r`, as a string"
  [r]
  (loop [acc []]
    (let [v (-read-chars r 8192)]
      (if (nil? v) (apply str acc) (recur (conj acc (cs/-from-code-points v)))))))

(defn -transfer-to
  "Reader.transferTo: the rest of `this` written to the Writer `out`; the count of characters"
  [this out]
  (loop [n 0]
    (let [v (-read-chars this 8192)]
      (if (nil? v)
        n
        (do (i/invoke out "write" (cs/-from-code-points v)) (recur (+ n (count v))))))))

(defn nullReader []
  (i/new-object "java.io.Reader" {:st (atom {:closed false})}))

(i/register-class! "java.lang.AutoCloseable" {:super nil :interfaces []})
(i/register-class! "java.io.Closeable" {:super nil :interfaces ["java.lang.AutoCloseable"]})
(i/register-class! "java.lang.Readable" {:super nil :interfaces []})

(i/register-class! "java.io.Reader"
  {:super "java.lang.Object" :interfaces ["java.lang.Readable" "java.io.Closeable"]
   :methods {"-readChars"    (fn [this n] (if (get @(-st this) :closed) (-closed!) nil))
             "-ready"        (fn [this] false)
             "read"          -read
             "skip"          -skip
             "ready"         (fn [this] (i/invoke this "-ready"))
             "markSupported" (fn [this] false)
             "mark"          (fn [this limit] (i/throw! "java.io.IOException" "mark() not supported"))
             "reset"         (fn [this] (i/throw! "java.io.IOException" "reset() not supported"))
             "transferTo"    -transfer-to
             "close"         (fn [this] (swap! (-st this) assoc :closed true) nil)}})
