;; PAR generality probe 1 — numeric folds over a vector, no 1BRC shapes. Plain idiomatic Clojure: reduce over map /
;; keep / filter chains; an early `reduced`; a destructuring combine. Prints one line per answer.
;;   par_collatz <n>
(ns par-collatz)

(def n (or (parse-long (or (first (filter #(not= "--" %) *command-line-args*)) "")) 200000))

(defn collatz-len [x]
  (loop [x x c 0]
    (if (= x 1) c (recur (if (even? x) (quot x 2) (+ 1 (* 3 x))) (inc c)))))

(def v (vec (range 1 (inc n))))

(def t0 (System/nanoTime))
(def best (reduce (fn [[bn bl] [x l]] (if (> l bl) [x l] [bn bl])) [0 0] (map (fn [x] [x (collatz-len x)]) v)))
(def odd-total (reduce + 0 (keep #(when (odd? %) (collatz-len %)) v)))
(def capped (reduce (fn [a l] (if (> a 1000000) (reduced a) (+ a l))) 0 (map collatz-len v)))
(def long-ones (reduce conj [] (filter #(> (collatz-len %) 300) v)))
(def t1 (System/nanoTime))
(println "best" best)
(println "odd-total" odd-total)
(println "capped" capped)
(println "long-ones" (count long-ones) (take 5 long-ones) (last long-ones))
(println "TIME fold-ms" (quot (- t1 t0) 1000000))
