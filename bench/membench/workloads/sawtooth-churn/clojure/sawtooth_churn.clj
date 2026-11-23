;; sawtooth-churn — Lane C Track 3 port. Variant: idiomatic
;; (per plan Amendment 3: the Clojure column is this program as it
;; would actually be written on the JVM — persistent-collection
;; churn: each round's retained slice is a persistent vector of
;; persistent vectors, built by conj; the previous round's slice is
;; dropped whole simply by rebinding, and the GC reclaims it).
;;
;; Fairness is by the parameter card in ../README.md (published in
;; the lane STATUS 2026-10-25): one xorshift32 stream, draw order
;; size / payload / keep (k mod 16 < 3), FNV-1a-over-words checksum.
;; All stream values are uint32 held in longs (always non-negative,
;; < 2^32), so every shift and mod below is the unsigned operation.

(ns sawtooth-churn)

(def mask32 0xFFFFFFFF)

(defn xs-step [s]
      (let [s (bit-xor s (bit-and mask32 (bit-shift-left s 13)))
            s (bit-xor s (unsigned-bit-shift-right s 17))
            s (bit-xor s (bit-and mask32 (bit-shift-left s 5)))]
           s))

(defn word-count [u]
      (let [c (mod u 100)
            hi (unsigned-bit-shift-right u 8)]
           (cond (< c 70) (+ 2 (mod hi 3))
                 (< c 95) (+ 8 (mod hi 24))
                 :else (+ 64 (mod hi 64)))))

(defn build-object
      "One burst object. Returns [state' payload keep?] — the stream
  state after the keep draw is the keep draw itself (each draw's
  value IS the new state, exactly as in the C reference)."
      [s]
      (let [u (xs-step s)
            w (word-count u)
            [s' payload] (loop [s u i 0 v []]
                               (if (< i w)
                                   (let [x (xs-step s)]
                                        (recur x (inc i) (conj v x)))
                                   [s v]))
            k (xs-step s')]
           [k payload (< (mod k 16) 3)]))

(defn checksum [retained]
      (reduce (fn [h obj]
                  (reduce (fn [h w]
                              (bit-and mask32 (* (bit-xor h w) 16777619)))
                          h obj))
              2166136261 retained))

(defn -main [& _]
      (let [args *command-line-args*
            rounds (if (first args) (Long/parseLong (first args)) 24)
            burst (if (second args) (Long/parseLong (second args)) 200000)]
           (loop [r 0 s 0x9E3779B9 _prev nil]
                 (if (< r rounds)
                     (let [[s' retained total-words]
                           (loop [s s i 0 ret [] tw 0]
                                 (if (< i burst)
                                     (let [[s2 obj keep?] (build-object s)]
                                          (recur s2 (inc i)
                                                 (if keep? (conj ret obj) ret)
                                                 (if keep? (+ tw (count obj)) tw)))
                                     [s ret tw]))]
                          (printf "round %d retained %d words %d checksum %08x\n"
                                  r (count retained) total-words (checksum retained))
                          (recur (inc r) s' retained))
                     (printf "done rounds=%d objects=%d\n" rounds (* rounds burst))))
           (flush)))

(-main)
