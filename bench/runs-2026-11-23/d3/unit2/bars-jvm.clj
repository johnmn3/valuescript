(println (= (concat (range 40) (range 40) (range 40)) (sequence (mapcat (fn [_] (range 40))) [1 2 3])))
(println (vec (sequence (mapcat range) [1 2 3])))
(println (count (sequence (mapcat (fn [x] (repeat 100 x))) [1 2 3])))
(println (vec (sequence (comp (mapcat (fn [_] (range 3))) (partition-all 2)) [1 2])))
(println (vec (sequence (comp (mapcat range) (mapcat (fn [x] [x]))) [1 2 3 4])))
(println (vec (sequence (comp (mapcat (fn [_] (range 100))) (take 3)) [1 2])))
(println (reduce + 0 (sequence (comp (mapcat (fn [x] (range x))) (map inc)) [100 0 40])))
(println (nth (sequence (mapcat (fn [x] [x (* 10 x)])) (range 100)) 21))
(println (first (sequence (mapcat (fn [_] (range 100000))) [1 2 3])))
(let [f (fn ([] :zero) ([a] [:one a]) ([a b] [:two a b]) ([a b c] [:three a b c]) ([a _b _c d & more] [:many a d more]))
      g (fn ([a] [:one a]) ([a b & more] [:rest a b more]))
      h (fn ([a b] (+ a b)) ([a] a))]
     (println (f) (f 1) (f 1 2) (f 1 2 3) (f 1 2 3 4 5 6) (g 1) (g 1 2) (g 1 2 3) (h 2 3) (h 2) (mapv h [1 3 5]) (reduce h [2 3 4]))
     ;; deliberate arity probes: each call must throw an ArityException, which the line prints
     #_{:clj-kondo/ignore [:invalid-arity]}
     (println (try (g) :no (catch Exception e (class e))) (try (h 1 2 3) :no (catch Exception e (class e))))
     (let [h (fn ([a] a) ([a x] (+ a x)))] (println (loop [i 0 acc 0] (if (< i 10000) (recur (inc i) (h (bit-and i 63) 1)) acc)))))
