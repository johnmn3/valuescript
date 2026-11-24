;; carrier_cost.vs — what a line chunk costs on its way to a worker, by the value that carries it (25 chunks over the
;; 6.85 MB text, ms): a LineRange struct (vs.core/line-range: a ref slot, hashed), a vector [text lo hi], a generator
;; carrier (vs.core/lazy-seq-gen-w: the text held by the force closure, lo / hi raw words) — each built, then handed
;; through pmap to a fn that reads one number back, then conj'd into one vector.
(ns carrier-cost)
(def file (first (filter #(not= "--" %) *command-line-args*)))
(defn ms [t0] (/ (quot (- (System/nanoTime) t0) 10000) 100.0))
(defn -main []
  (let [text (slurp file)
        n (count text)
        step (quot n 25)]
    (println "bytes" n)
    (dotimes [r 3]
      (let [t0 (System/nanoTime)
            vs (loop [i 0 acc []] (if (< i 25) (recur (inc i) (conj acc [text (* i step) (* (inc i) step)])) acc))
            a (ms t0)
            t1 (System/nanoTime)
            sa (reduce + 0 (pmap (fn [v] (nth v 1)) vs))
            b (ms t1)
            t2 (System/nanoTime)
            cs (loop [i 0 acc []]
                 (if (< i 25)
                   (recur (inc i) (conj acc (vs.core/lazy-seq-gen-w (fn [] nil) nil 9 text (* i step) (* (inc i) step))))
                   acc))
            c (ms t2)
            t3 (System/nanoTime)
            sb (reduce + 0 (pmap (fn [g] (vs.core/frame-slot-int g 6)) cs))
            d (ms t3)
            t4 (System/nanoTime)
            ls (loop [i 0 acc []] (if (< i 25) (recur (inc i) (conj acc (vs.core/line-range text (* i step) (* (inc i) step) n))) acc))
            e (ms t4)
            t5 (System/nanoTime)
            sc (reduce + 0 (pmap (fn [l] (nth (vs.core/prog-h-line-parts l) 1)) ls))
            f (ms t5)]
        (println "round" r "vectors build" a "pmap" b "| carriers build" c "pmap" d "| line-ranges build" e "pmap" f (= sa sb sc))))))
(-main)
