(ns perfc.p3-callee-hand)
;; U3 callee proofs, hand gate: prim_rows' closure-call and hof-call as written, against the shape THE INLINER would leave
;; with the callee proven (its body in the caller's frame). args: <n>
(defn f1 [x] (+ x 3))
(defn apply-f [g n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc)))
(defn closure-call [n k] (let [g (fn [x] (+ x k))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc))))
(defn closure-inlined [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (+ i k))) acc)))
(defn hof-call [n] (apply-f f1 n))
(defn hof-inlined [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (+ i 3))) acc)))
(defn t [nm f n]
  (f) (vs.core/start-alloc-tracking)
  (let [t0 (System/nanoTime) r (f) t1 (System/nanoTime)
        al (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]
    (println "ROW" nm r "ns" (/ (double (- t1 t0)) n) "allocs/op" (/ (double al) n))))
(let [n (parse-long (first *command-line-args*))]
  (dotimes [_ 3]
    (t "closure-call" #(closure-call n 7) n)
    (t "closure-inlined" #(closure-inlined n 7) n)
    (t "hof-call" #(hof-call n) n)
    (t "hof-inlined" #(hof-inlined n) n)))
