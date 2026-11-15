(ns q1-leak-classes
  "L24 isolation probe for the deftest reds r1a/r1b/r1d: per-class (allocs frees) of each shape, and pages across
   200 builds inside one form. Run on both builders.")
(defn build [n] (reduce (fn [m i] (assoc m i (* i 10))) {} (range n)))
(defn classes [s]
  (loop [i 0 acc []]
    (if (< i 16)
      (recur (inc i) (let [a (vs.core/rt-kstat-at s i) f (vs.core/rt-kstat-at s (+ 16 i))]
                       (if (or (> a 0) (> f 0)) (conj acc [i a f (- a f)]) acc)))
      acc)))
(defn tracked [f]
  (vs.core/rt-alloc-track-start)
  (f)
  (let [s (vs.core/rt-alloc-track-stop) r (classes s)]
    (vs.core/rt-kstat-free s)
    r))
(println "Q1 empty" (tracked (fn [] 1)))
(println "Q1 build2000" (tracked (fn [] (count (build 2000)))))
(println "Q1 build2000" (tracked (fn [] (count (build 2000)))))
(println "Q1 build200" (tracked (fn [] (count (build 200)))))
(println "Q1 build20" (tracked (fn [] (count (build 20)))))
(println "Q1 range2000" (tracked (fn [] (count (range 2000)))))
(println "Q1 reduce+range" (tracked (fn [] (reduce + (range 2000)))))
(println "Q1 reduce-conj" (tracked (fn [] (count (reduce (fn [v i] (conj v i)) [] (range 2000))))))
(println "Q1 assoc-loop" (tracked (fn [] (count (loop [i 0 m {}] (if (< i 2000) (recur (inc i) (assoc m i (* i 10))) m))))))
(println "Q1 scalar-loop-1000" (tracked (fn [] (loop [i 0 s 0] (if (< i 1000) (recur (inc i) (let [a (* i 2) b (+ a 1)] (+ s (- b a)))) s)))))
(println "Q1 scalar-loop-10" (tracked (fn [] (loop [i 0 s 0] (if (< i 10) (recur (inc i) (let [a (* i 2) b (+ a 1)] (+ s (- b a)))) s)))))
(println "Q1 scalar-let" (tracked (fn [] (let [a (* 3 2) b (+ a 1)] (- b a)))))
(println "Q1 mul-only" (tracked (fn [] (* 3 2))))
(let [c1 (count (build 2000)) p1 (vs.core/rt-memory-pages)]
  (println "Q1 pages start" p1)
  (loop [i 0]
    (when (< i 200)
      (let [c (count (build 2000))]
        (when (= 0 (mod i 20)) (println "Q1 iter" i "c" c "pages" (vs.core/rt-memory-pages))))
      (recur (inc i))))
  (println "Q1 pages end" (vs.core/rt-memory-pages)))
