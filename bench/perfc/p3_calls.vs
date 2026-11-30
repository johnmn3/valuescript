(ns perfc.p3-calls)
;; P3 step 3 probe: what crosses a call. args: <n>
(defn f1 [x] (+ x 3))
(defn apply-f [g n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc)))
(defn defn-call-long [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (f1 i))) acc)))
(defn closure-call [n k] (let [g (fn [x] (+ x k))] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (g i))) acc))))
(defn hof-call [n] (apply-f f1 n))
(defn id-big [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (identity (+ i 70000)))) acc)))
(defn t [nm f n]
  (let [t0 (System/nanoTime) r (f n) t1 (System/nanoTime)] (println "ROW" nm r (/ (double (- t1 t0)) n))))
(let [n (parse-long (first *command-line-args*))]
  (dotimes [_ 3]
    (t "defn-call-long" defn-call-long n)
    (t "closure-call" #(closure-call % 7) n)
    (t "hof-call" hof-call n)
    (t "identity-big" id-big n)))
