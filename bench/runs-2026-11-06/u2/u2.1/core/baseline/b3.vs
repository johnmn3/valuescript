(ns b3)
(defn a4-count [build] (let [a (atom 0) g (fn [x] (swap! a inc) x)] (build g) @a))
(println "A4FIRST" (a4-count (fn [g] (first (sequence (map g) (range))))) (a4-count (fn [g] (first (sequence (map g) (range 100))))) (a4-count (fn [g] (sequence (map g) (range 100)))) (a4-count (fn [g] (doall (take 3 (sequence (map g) (range 100)))))))
