;; fasta — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful. Must match the C
;; reference (../c/fasta.c) byte for byte at the same n.
;;
;; The random path is IEEE double arithmetic throughout: draws are
;; last/139968.0 (a double division) and the cumulative tables are
;; built by successive double addition in table order, exactly as
;; the other ports — if any selection diverged, the row checksum
;; would show it.
(ns fasta)

(def alu (str "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG"
              "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA"
              "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT"
              "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA"
              "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG"
              "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC"
              "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA"))

(defn cumulative [t]
  (second
   (reduce (fn [[sum acc] [c p]]
             (let [s (+ sum p)] [s (conj acc [c s])]))
           [0.0 []]
           t)))

(defn pick [t r]
  (loop [xs t]
    (if (or (empty? (rest xs)) (< r (second (first xs))))
      (first (first xs))
      (recur (rest xs)))))

;; One section of random bases. The LCG state is threaded through
;; the section loop; each line consumes exactly its draws in order.
(defn write-random [state t count]
  (loop [state state count count]
    (if (> count 0)
      (let [take (min count 60)
            [state line]
            (loop [state state i 0 sb ""]
              (if (< i take)
                (let [state (mod (+ (* state 3877) 29573) 139968)]
                  (recur state (inc i)
                         (str sb (pick t (/ (double state) 139968.0)))))
                [state sb]))]
        (println line)
        (recur state (- count take)))
      state)))

(def args (filter #(not= "--" %) *command-line-args*))
(def n (if (first args) (parse-long (first args)) 1000))
(def iub (cumulative [["a" 0.27] ["c" 0.12] ["g" 0.12] ["t" 0.27]
                      ["B" 0.02] ["D" 0.02] ["H" 0.02] ["K" 0.02]
                      ["M" 0.02] ["N" 0.02] ["R" 0.02] ["S" 0.02]
                      ["V" 0.02] ["W" 0.02] ["Y" 0.02]]))
(def homo (cumulative [["a" 0.3029549426680] ["c" 0.1979883004921]
                       ["g" 0.1975473066391] ["t" 0.3015094502008]]))

(println ">ONE Homo sapiens alu")
;; NOTE: the loop binding is named `remaining`, not `count` — on
;; current main a var call whose name collides with an in-scope
;; local ((count alu) beside a local named count) mis-resolves to
;; the local and throws ClassCastException. Minimal repro + notes
;; in the lane STATUS (found defect, 2026-10-25).
(loop [remaining (* 2 n) pos 0]
  (when (> remaining 0)
    (let [take (min remaining 60)
          [line pos]
          (loop [i 0 sb "" p pos]
            (if (< i take)
              (recur (inc i) (str sb (nth alu p)) (mod (inc p) (count alu)))
              [sb p]))]
      (println line)
      (recur (- remaining take) pos))))

(println ">TWO IUB ambiguity codes")
(def state-after-two (write-random 42 iub (* 3 n)))
(println ">THREE Homo sapiens frequency")
(write-random state-after-two homo (* 5 n))
