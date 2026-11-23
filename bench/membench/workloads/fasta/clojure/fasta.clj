;; fasta — Benchmarks Game task, from the published spec.
;; Lane C Track 1 port. Variant: rules-faithful. Must match the C
;; reference (../c/fasta.c) byte for byte at the same n: LCG draws
;; are IEEE doubles, cumulative tables built by successive addition
;; in table order.
;;
;; Run: clojure -M fasta.clj [n]

(ns fasta)

(def alu (str "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG"
              "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA"
              "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT"
              "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA"
              "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG"
              "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC"
              "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA"))

(def last-state (atom 42))

(defn gen-random []
      (let [v (mod (+ (* @last-state 3877) 29573) 139968)]
           (reset! last-state v)
           (/ (double v) 139968.0)))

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

(defn write-lines [^StringBuilder sb gen count]
      (loop [count count]
            (when (> count 0)
                  (let [take (min count 60)]
                       (dotimes [_ take] (.append sb (gen)))
                       (.append sb "\n")
                       (recur (- count take))))))

(defn -main [& _]
      (let [arg (first *command-line-args*)
            n (if arg (Integer/parseInt arg) 1000)
            iub (cumulative [["a" 0.27] ["c" 0.12] ["g" 0.12] ["t" 0.27]
                             ["B" 0.02] ["D" 0.02] ["H" 0.02] ["K" 0.02]
                             ["M" 0.02] ["N" 0.02] ["R" 0.02] ["S" 0.02]
                             ["V" 0.02] ["W" 0.02] ["Y" 0.02]])
            homo (cumulative [["a" 0.3029549426680] ["c" 0.1979883004921]
                              ["g" 0.1975473066391] ["t" 0.3015094502008]])
            sb (StringBuilder.)]
           (.append sb ">ONE Homo sapiens alu\n")
           (let [pos (atom 0)]
                (write-lines sb (fn [] (let [c (nth alu @pos)]
                                            (swap! pos #(mod (inc %) (count alu)))
                                            (str c)))
                             (* 2 n)))
           (.append sb ">TWO IUB ambiguity codes\n")
           (write-lines sb (fn [] (pick iub (gen-random))) (* 3 n))
           (.append sb ">THREE Homo sapiens frequency\n")
           (write-lines sb (fn [] (pick homo (gen-random))) (* 5 n))
           (print (str sb))
           (flush)))

(-main)
