;; unit 2 step 0, second gate set: what a PROVEN receiver type would let the emitter do (U2 §2.2 (d), P4b §6 (a))
(ns u2-gates2)
(defrecord R [a b])
(defmulti mm (fn [x] (:kind x)))
(defmethod mm :a [_x] 1)
(defmethod mm :b [_x] 2)
(defn record-field [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
;; -F: the field read at its offset, the record's type proven
(defn record-field-F [n ^R r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (.-a r))) acc)))
(defn multimethod-call [n] (let [a {:kind :a} b {:kind :b}] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (mm (if (even? i) a b)))) acc))))
;; -H: the dispatch by hand (GEOMEAN-LEVERS §6 mm-by-hand): the method table read once, (get ms (:kind x)), the method called
(defn multimethod-H [n] (let [a {:kind :a} b {:kind :b} ms (methods mm)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (let [x (if (even? i) a b)] ((get ms (:kind x)) x)))) acc))))
(defn med [v] (nth (sort v) (quot (count v) 2)))
(defn row [nm n g]
      (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
      (let [ts (loop [i 0 acc []] (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc)) r (g)]
           (println "GATE" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))
(defn -main [& args]
      (let [n (parse-long (first args)) rr (R. (+ 5 (rem n 7)) 2)]
           (row "record-field" n #(record-field n rr)) (row "record-field-F" n #(record-field-F n rr))
           (row "multimethod-call" n #(multimethod-call n)) (row "multimethod-H" n #(multimethod-H n))))
(when (seq *command-line-args*) (apply -main *command-line-args*))
