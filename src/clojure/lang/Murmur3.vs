(ns clojure.lang.Murmur3
  "clojure.lang.Murmur3 — Clojure's hash (UP1 A6a; contract test/up1-conformance/A6-CONTRACT.md), the algorithm
   exactly, in 32-bit int arithmetic: imul splits a factor into 16-bit halves so every product is exact before
   the wrap to 32 bits (bit-or 0); rotl and the shifts are ValueScript's 32-bit bit operations.

   Murmur3.hashOrdered calls Util.hasheq and Util.hasheq calls Murmur3 — a cycle two namespaces cannot spell —
   so the hash core lives here (hasheq*, hash-combine) and clojure.lang.Util's statics delegate to it." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Number :as n]
            [java.lang.Object :as o]
            [java.lang.Double :as d]))

(def C1 -862048943)
(def C2 461845907)

(defn int32
  "x's low 32 bits as a signed int (Java's (int) of a long; unit N: the marked (bit-or x 0) was the 32-bit op)"
  [x]
  (unchecked-int x))

(defn ushr32
  "Java's int >>> n: x taken as its 32 bits, zero-filled from bit 31"
  [x n]
  (unsigned-bit-shift-right (bit-and x 4294967295) n))

(defn imul
  "a * b in 32-bit int arithmetic (Java's int multiply)"
  [a b]
  (let [a (int32 a) b (int32 b)
        p (* a b)]                                                 ; two ints: never past a long
    (int32 p)))

(defn rotl
  "Integer.rotateLeft(x, r)"
  [x r]
  (int32 (bit-or (bit-shift-left (bit-and x 4294967295) r) (ushr32 x (- 32 r)))))

(defn mix-k1 [k1] (imul (rotl (imul k1 C1) 15) C2))

(defn mix-h1 [h1 k1] (int32 (+ (imul (rotl (bit-xor h1 k1) 13) 5) -430675100)))

(defn fmix
  [h1 length]
  (let [h1 (bit-xor h1 length)
        h1 (bit-xor h1 (ushr32 h1 16))
        h1 (imul h1 -2048144789)
        h1 (bit-xor h1 (ushr32 h1 13))
        h1 (imul h1 -1028477387)]
    (bit-xor h1 (ushr32 h1 16))))

(defn hashInt
  "Murmur3.hashInt(int)"
  [input]
  (let [input (int32 input)]
    (if (= input 0) 0 (fmix (mix-h1 0 (mix-k1 input)) 4))))

(defn hashLong
  "Murmur3.hashLong(long): the low then the high 32 bits"
  [input]
  (if (= input 0)
    0
    (let [[hi lo] (n/split64 input)]
      (fmix (mix-h1 (mix-h1 0 (mix-k1 (int32 lo))) (mix-k1 (int32 hi))) 8))))

(defn char-units
  "the UTF-16 code units of a string (a code point past the BMP is a surrogate pair)"
  [s]
  (reduce (fn [acc p]
            (if (> p 65535)
              (let [v (- p 65536)] (conj (conj acc (+ 55296 (quot v 1024))) (+ 56320 (rem v 1024))))
              (conj acc p)))
          [] (map int s)))

(defn hashUnencodedChars
  "Murmur3.hashUnencodedChars(CharSequence): two UTF-16 units a block"
  [input]
  (let [us (char-units (if (string? input) input (str (i/invoke input "toString"))))
        len (count us)
        h1 (loop [k 1 h1 0]
             (if (< k len)
               (recur (+ k 2) (mix-h1 h1 (mix-k1 (bit-or (nth us (- k 1)) (bit-shift-left (nth us k) 16)))))
               h1))
        h1 (if (= (rem len 2) 1) (bit-xor h1 (mix-k1 (nth us (- len 1)))) h1)]
    (fmix h1 (* 2 len))))

(defn mixCollHash
  "Murmur3.mixCollHash(hash, count)"
  [hash cnt]
  (fmix (mix-h1 0 (mix-k1 hash)) cnt))

;; ── the hash core Util delegates to ──────────────────────────────────────────────────────────────────
(defn hash-combine
  "Util.hashCombine(seed, hash): seed ^ (hash + 0x9e3779b9 + (seed << 6) + (seed >> 2)), in int arithmetic"
  [seed h]
  (bit-xor seed (int32 (+ (+ h -1640531527) (+ (bit-shift-left seed 6) (bit-shift-right seed 2))))))

(defn symbol-hasheq
  "Symbol.hasheq of the symbol ns/name: hashCombine(hashUnencodedChars(name), Util.hash(ns))"
  [ns nm]
  (hash-combine (hashUnencodedChars nm) (if (nil? ns) 0 (o/string-hash ns))))

(defn float-box? [x] (and (number? x) (float? x)))

(declare hasheq*)

(defn hashOrdered
  "Murmur3.hashOrdered(Iterable): 31 * hash + hasheq(x) over the elements, mixed with their count"
  [xs]
  (let [[h k] (reduce (fn [acc e] [(int32 (+ (imul 31 (first acc)) (hasheq* e))) (+ (second acc) 1)]) [1 0] xs)]
    (mixCollHash h k)))

(defn hashUnordered
  "Murmur3.hashUnordered(Iterable): the sum of the elements' hasheq, mixed with their count"
  [xs]
  (let [[h k] (reduce (fn [acc e] [(int32 (+ (first acc) (hasheq* e))) (+ (second acc) 1)]) [0 0] xs)]
    (mixCollHash h k)))

(defn hasheq*
  "Util.hasheq: Clojure's hash of x — Murmur3 of a long, of a string's hashCode, of a keyword's or symbol's
   name; a collection's ordered (sequential) or unordered (map, set) mix; Java's hashCode otherwise"
  [x]
  (cond (nil? x) 0
        (string? x) (hashInt (o/string-hash x))
        (number? x) (if (and (integer? x) (not (float-box? x))) (hashLong x) (d/hashCode x))
        (boolean? x) (if x 1231 1237)
        (keyword? x) (int32 (+ (symbol-hasheq (namespace x) (name x)) -1640531527))
        (symbol? x) (symbol-hasheq (namespace x) (name x))
        (map? x) (if (some? (get x :vs-type)) (i/invoke x "hashCode") (hashUnordered (map vec x)))
        (set? x) (hashUnordered x)
        (or (vector? x) (seq? x) (list? x)) (hashOrdered x)
        :else (i/invoke x "hashCode")))

(i/register-class! "clojure.lang.Murmur3" {:super "java.lang.Object" :interfaces []})
