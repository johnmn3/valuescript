;; kostya-base64 — Track 2 port of vs/bench/kostya/base64.js.
;; Variant: rules-faithful (see ../README.md). Codec: hand-rolled
;; over byte arrays — the working representation a VS systems
;; program uses for byte data (a vector-of-boxed-ints version of
;; this port slab-OOM'd at the full size; see README). FNV-1a/64
;; runs on signed-long bit patterns via unchecked-multiply (VS
;; bit ops reject BigInt operands; checked * throws on overflow).
(ns kostya-base64)

(def alphabet
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
;; ASCII codes of the alphabet characters, as data — the encoder
;; writes and hashes these codes.
(def alpha-codes
  [65 66 67 68 69 70 71 72 73 74 75 76 77 78 79 80 81 82 83 84 85
   86 87 88 89 90 97 98 99 100 101 102 103 104 105 106 107 108 109
   110 111 112 113 114 115 116 117 118 119 120 121 122 48 49 50 51
   52 53 54 55 56 57 43 47])
(def pad-code 61)

(def val-table
  ;; code -> sextet value, -1 elsewhere; built once.
  (let [a (byte-array 128)]
    (loop [i 0]
      (when (< i 128) (aset a i -1) (recur (inc i))))
    (loop [i 0]
      (when (< i 64) (aset a (nth alpha-codes i) i) (recur (inc i))))
    a))

(defn alpha-char [idx] (subs alphabet idx (inc idx)))

(def fnv-offset -3750763034362895579) ;; 14695981039346656037 as signed

(defn fnv-step [h b]
  (unchecked-multiply (bit-xor h b) 1099511628211))

(defn fnv-array [^bytes a]
  (loop [i 0 h fnv-offset]
    (if (< i (alength a))
      (recur (inc i) (fnv-step h (bit-and (aget a i) 255)))
      h)))

(defn hexn [v width]
  (let [s (loop [v v out ""]
            (if (or (pos? v) (= 0 (count out)))
              (recur (quot v 16) (str (nth "0123456789abcdef" (rem v 16)) out))
              out))]
    (str (apply str (repeat (- width (count s)) "0")) s)))

(defn hex16 [h]
  (str (hexn (unsigned-bit-shift-right h 32) 8)
       (hexn (bit-and h 4294967295) 8)))

(defn xorshift-fill! [^bytes a]
  (let [n (alength a)]
    (loop [i 0 s 2654435769] ;; 0x9E3779B9
      (if (< i n)
        (let [s1 (bit-and (bit-xor s (bit-and (bit-shift-left s 13) 4294967295)) 4294967295)
              s2 (bit-xor s1 (bit-shift-right s1 17))
              s3 (bit-and (bit-xor s2 (bit-and (bit-shift-left s2 5) 4294967295)) 4294967295)]
          (aset a i (bit-and s3 255))
          (recur (inc i) s3))
        a))))

(defn encode-all
  ;; Returns [encoded-byte-array encoded-fnv].
  [^bytes bytes]
  (let [n (alength bytes)
        out (byte-array (* 4 (quot (+ n 2) 3)))]
    (loop [i 0 o 0 h fnv-offset]
      (if (< i n)
        (let [b0 (bit-and (aget bytes i) 255)
              b1 (if (< (inc i) n) (bit-and (aget bytes (inc i)) 255) 0)
              b2 (if (< (+ i 2) n) (bit-and (aget bytes (+ i 2)) 255) 0)
              i0 (bit-shift-right b0 2)
              i1 (bit-or (bit-shift-left (bit-and b0 3) 4) (bit-shift-right b1 4))
              i2 (bit-or (bit-shift-left (bit-and b1 15) 2) (bit-shift-right b2 6))
              i3 (bit-and b2 63)
              c2 (if (< (inc i) n) (nth alpha-codes i2) pad-code)
              c3 (if (< (+ i 2) n) (nth alpha-codes i3) pad-code)]
          (aset out o (nth alpha-codes i0))
          (aset out (+ o 1) (nth alpha-codes i1))
          (aset out (+ o 2) c2)
          (aset out (+ o 3) c3)
          (recur (+ i 3) (+ o 4)
                 (fnv-step (fnv-step (fnv-step (fnv-step h (nth alpha-codes i0))
                                               (nth alpha-codes i1))
                                     c2)
                           c3)))
        [out h]))))

(defn decode-all [^bytes codes]
  (let [n (alength codes)
        out (byte-array (* 3 (quot n 4)))]
    (loop [i 0 o 0]
      (if (< i n)
        (let [p2 (= (aget codes (+ i 2)) pad-code)
              p3 (= (aget codes (+ i 3)) pad-code)
              v0 (aget val-table (aget codes i))
              v1 (aget val-table (aget codes (inc i)))
              v2 (if p2 0 (aget val-table (aget codes (+ i 2))))
              v3 (if p3 0 (aget val-table (aget codes (+ i 3))))]
          (aset out o (bit-or (bit-shift-left v0 2) (bit-shift-right v1 4)))
          (when-not p2
            (aset out (inc o) (bit-or (bit-shift-left (bit-and v1 15) 4) (bit-shift-right v2 2))))
          (when-not p3
            (aset out (+ o 2) (bit-or (bit-shift-left (bit-and v2 63) 6) v3)))
          (recur (+ i 4) (+ o (if p3 (if p2 1 2) 3))))
        ;; trim to the written length via a copy when padding shrank it
        (let [written o]
          (if (= written (alength out))
            out
            (let [trimmed (byte-array written)]
              (loop [k 0]
                (when (< k written) (aset trimmed k (aget out k)) (recur (inc k))))
              trimmed)))))))

(defn codes->str [^bytes codes from len]
  (loop [k 0 sb ""]
    (if (< k len)
      (let [code (aget codes (+ from k))
            idx (if (= code pad-code) -1 (aget val-table code))]
        (recur (inc k) (str sb (if (= code pad-code) "=" (alpha-char idx)))))
      sb)))

(def args (filter #(not= "--" %) *command-line-args*))
(def size (if (seq args) (parse-long (first args)) 131072))
(def reps (if (next args) (parse-long (second args)) 8192))
(def input-bytes (xorshift-fill! (byte-array size)))

(def result
  (loop [r 0 s-enc 0 s-dec 0 enc nil enc-h 0 dec nil]
    (if (< r reps)
      (let [[e eh] (encode-all input-bytes)
            d (decode-all e)]
        (recur (inc r) (+ s-enc (alength e)) (+ s-dec (alength d)) e eh d))
      [s-enc s-dec enc enc-h dec])))

(println "sums" (nth result 0) (nth result 1))
(println "encoded" (alength (nth result 2)) (hex16 (nth result 3)))
(println "decoded" (alength (nth result 4)) (hex16 (fnv-array (nth result 4))))
(println "input" (hex16 (fnv-array input-bytes)))
(println "head" (codes->str (nth result 2) 0 64))
(println "tail" (codes->str (nth result 2) (max 0 (- (alength (nth result 2)) 16)) 16))
