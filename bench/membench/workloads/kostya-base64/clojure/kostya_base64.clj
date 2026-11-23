;; kostya-base64 — Track 2 port of vs/bench/kostya/base64.js.
;; Variant: rules-faithful (see ../README.md). Codec: the JDK's
;; java.util.Base64 via interop.
;;
;; Run: clojure -M kostya_base64.clj [size] [reps]

(ns kostya-base64
    (:import [java.util Base64]
             [java.nio.charset StandardCharsets]))

(defn xorshift-bytes [size]
  ;; s is kept as a positive long in [0, 2^32) with explicit masks
  ;; (an unchecked-int seed would sign-extend and poison the
  ;; shifts — the stream must match the uint32 reference exactly).
      (let [buf (byte-array size)
            mask32 4294967295]
           (loop [i 0 s 2654435769]
                 (if (< i size)
                     (let [s1 (bit-xor s (bit-and (bit-shift-left s 13) mask32))
                           s2 (bit-xor s1 (bit-shift-right s1 17))
                           s3 (bit-xor s2 (bit-and (bit-shift-left s2 5) mask32))]
                          (aset buf i (unchecked-byte (bit-and s3 0xFF)))
                          (recur (inc i) s3))
                     buf))))

(defn fnv1a [^bytes p]
  ;; unchecked-multiply: FNV needs 64-bit wraparound, and
  ;; clojure.core/* would promote to BigInt on overflow instead.
      (loop [i 0 h -3750763034362895579]
            (if (< i (alength p))
                (recur (inc i) (unchecked-multiply (bit-xor h (bit-and (aget p i) 0xFF)) 1099511628211))
                h)))

(defn hex16 [h]
      (format "%016x" h))

(defn -main [& args]
      (let [size (if (seq args) (Integer/parseInt (first args)) 131072)
            reps (if (next args) (Integer/parseInt (second args)) 8192)
            buf (xorshift-bytes size)
            encoder (Base64/getEncoder)
            decoder (Base64/getDecoder)
            [s-enc s-dec enc dec]
            (loop [r 0 s-enc 0 s-dec 0 enc nil dec nil]
                  (if (< r reps)
                      (let [e (.encodeToString encoder buf)
                            d (.decode decoder e)]
                           (recur (inc r) (+ s-enc (count e)) (+ s-dec (alength d)) e d))
                      [s-enc s-dec enc dec]))]
           (println "sums" s-enc s-dec)
           (println "encoded" (count enc) (hex16 (fnv1a (.getBytes enc StandardCharsets/US_ASCII))))
           (println "decoded" (alength dec) (hex16 (fnv1a dec)))
           (println "input" (hex16 (fnv1a buf)))
           (println "head" (subs enc 0 64))
           (println "tail" (subs enc (max 0 (- (count enc) 16))))))

(apply -main *command-line-args*)
