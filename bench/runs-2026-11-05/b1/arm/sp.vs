(ns sp)
(defn- store-loop [n] (let [a (make-array 1)] (loop [i 0] (if (< i n) (do (aset a 0 (+ 5000 i)) (recur (inc i))) (aget a 0)))))
(println "store" (store-loop 1000000))
