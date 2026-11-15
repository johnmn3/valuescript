;; alloc-pattern — Track 3, the allocator comparison set.
;; Variant: rules-faithful. The VS column: the same fixed
;; allocation pattern as the C reference (../c/alloc_pattern.c),
;; performed with byte-arrays — one slab block per allocation.
;; The pattern card (stream, size mix, keep rule, 3-round ring
;; lifetime, fill, checksum fold order) is binding; see the C
;; file's header for the card text. argv: [rounds] [per-round].
(ns alloc-pattern)

(def offset -3750763034362895579)

(defn fold-byte [h b]
  (unchecked-multiply (bit-xor h b) 1099511628211))

(defn fold-size [h size]
  (loop [i 0 h h]
    (if (< i 8)
      (recur (inc i)
             (fold-byte h (bit-and (unsigned-bit-shift-right size (* 8 i)) 255)))
      h)))

(defn fold-block [h arr size]
  (let [h (fold-size h size)
        h (fold-byte h (bit-and (aget arr 0) 255))
        h (fold-byte h (bit-and (aget arr (quot size 2)) 255))]
    (fold-byte h (bit-and (aget arr (dec size)) 255))))

(def state (atom 2654435769))
(defn draw []
  ;; xorshift32 on a uint32 state: mask to 32 bits after EVERY
  ;; step — C's uint32 wraps per operation, and an unmasked
  ;; 64-bit state leaks high bits into later draws.
  (let [m32 (fn [v] (bit-and v 4294967295))
        s0 @state
        s1 (m32 (bit-xor s0 (bit-shift-left s0 13)))
        s2 (m32 (bit-xor s1 (unsigned-bit-shift-right s1 17)))
        s3 (m32 (bit-xor s2 (bit-shift-left s2 5)))]
    (reset! state s3)
    s3))

(def args (filter #(not= "--" %) *command-line-args*))
(def rounds (if (>= (count args) 1) (parse-long (nth args 0)) 8))
(def per (if (>= (count args) 2) (parse-long (nth args 1)) 30000))

(def fnv (atom offset))
(def total-blocks (atom 0))
(def total-bytes (atom 0))

;; ring of 3 slots; each slot a vector of [arr size] kept pairs
(def ring (atom [[] [] []]))

(loop [round 0 j 0]
  (when (< round rounds)
    (let [kept
          (loop [i 0 j j kept []]
            (if (< i per)
              (let [u (draw)
                    c (rem u 100)
                    size (cond
                           (< c 70) (+ 16 (rem (unsigned-bit-shift-right u 8) 48))
                           (< c 95) (+ 128 (rem (unsigned-bit-shift-right u 8) 896))
                           :else (+ 4096 (rem (unsigned-bit-shift-right u 8) 61440)))
                    keep (draw)
                    arr (byte-array size)
                    v (bit-and (unsigned-bit-shift-right (unchecked-multiply j 2654435761) 24) 255)]
                (loop [k 0]
                  (when (< k size)
                    (aset arr k v)
                    (recur (inc k))))
                (swap! total-blocks inc)
                (swap! total-bytes + size)
                (if (< (rem keep 16) 3)
                  (recur (inc i) (inc j) (conj kept [arr size]))
                  (do (swap! fnv fold-block arr size)
                      (recur (inc i) (inc j) kept))))
              kept))]
      (swap! ring assoc (rem round 3) kept)
      (when (>= round 2)
        (let [slot (rem (inc round) 3)
              old (nth @ring slot)]
          (loop [i 0]
            (when (< i (count old))
              (let [pair (nth old i)]
                (swap! fnv fold-block (first pair) (second pair))
                (recur (inc i)))))
          (swap! ring assoc slot [])))
      (recur (inc round) (+ j per)))))

(def live
  (loop [slot 0 live 0]
    (if (< slot 3)
      (let [old (nth @ring slot)]
        (loop [i 0]
          (when (< i (count old))
            (let [pair (nth old i)]
              (swap! fnv fold-block (first pair) (second pair))
              (recur (inc i)))))
        (recur (inc slot) (+ live (count old))))
      live)))

(defn hex16 [h]
  (let [hex1 (fn [v width]
               (let [s (loop [v v out ""]
                         (if (or (pos? v) (= 0 (count out)))
                           (recur (quot v 16) (str (nth "0123456789abcdef" (rem v 16)) out))
                           out))]
                 (str (apply str (repeat (- width (count s)) "0")) s)))]
    (str (hex1 (unsigned-bit-shift-right h 32) 8)
         (hex1 (bit-and h 4294967295) 8))))

(println "blocks" @total-blocks)
(println "bytes" @total-bytes)
(println "kept_live_at_end" live)
(println "checksum" (hex16 @fnv))
