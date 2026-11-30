(ns c11.mapcat-fn-shapes)
;; C11 follow-on probe: which mapcat fn shapes reach a fused, vector-free inner walk today. ROW name answer allocs/el, n = 100,000.
(defn row [nm n f] (f) (let [_ (vs.core/start-alloc-tracking) r (f) rows (vs.core/stop-alloc-tracking)]
  (println "ROW" nm r "allocs/el" (/ (double (reduce + (map :allocs rows))) n))))
(defn s-local [n] (let [g (fn [x] [x (inc x)])] (reduce + 0 (mapcat g (range n)))))
(defn s-vector-call [n] (reduce + 0 (mapcat (fn [x] (vector x (inc x))) (range n))))
(defn s-let-tail [n] (reduce + 0 (mapcat (fn [x] (let [y (inc x)] [x y])) (range n))))
(defn s-anon [n] (reduce + 0 (mapcat #(vector % (inc %)) (range n))))
(let [n 100000] (doseq [[nm f] [["local-fn" s-local] ["vector-call" s-vector-call] ["let-tail" s-let-tail] ["anon-%" s-anon]]] (row nm n #(f n))))
