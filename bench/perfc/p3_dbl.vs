(ns perfc.p3-dbl)
;; P3 step 2 probe: a typed double loop, the same loop with its Double constants hoisted out of the loop (the hand shape of a
;; loop whose literals open no scope), and the same loop on longs. args: <n>
(defn dloop [n] (loop [i 0 x 0.25] (if (< i n) (recur (inc i) (+ (* x 0.999) 0.5)) x)))
(defn dloop-hoist [n] (let [a 0.999 b 0.5 x0 0.25] (loop [i 0 x x0] (if (< i n) (recur (inc i) (+ (* x a) b)) x))))
(defn lloop [n] (loop [i 0 x 1] (if (< i n) (recur (inc i) (rem (+ (* x 3) 5) 1000003)) x)))
(defn t [nm f n]
  (let [t0 (System/nanoTime) r (f n) t1 (System/nanoTime)] (println "ROW" nm r (/ (double (- t1 t0)) n))))
(let [n (parse-long (first *command-line-args*))]
  (dotimes [_ 3] (t "dloop" dloop n) (t "dloop-hoist" dloop-hoist n) (t "lloop" lloop n)))
