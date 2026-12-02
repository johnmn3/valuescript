;; rem_gates — bench seat, perf research: is `(rem i 1000)` what the two array rows spend their loop on? The emitted
;; C of a typed loop computes it as i64_rem_s over two locals; if the C compiler cannot see the divisor is the
;; constant 1000 it is a hardware 64-bit divide, where the JVM multiplies and shifts. Not a scoreboard row file.
;;   VS:   bin/vs run bench/perfc/rem_gates.clj 100000
;;   JVM:  clojure -M -i bench/perfc/rem_gates.clj -e '(perfc.rem-gates/-main "1000000")'
(ns perfc.rem-gates)

(defn long-add [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc i)) acc)))
(defn rem-const [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (rem i 1000))) acc)))
(defn quot-const [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (quot i 1000))) acc)))
(defn and-const [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (bit-and i 1023))) acc)))
;; aget-long as on the scoreboard, and with a mask in place of the rem (the array has 1,024 slots here)
(defn aget-rem [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)))) acc)))
(defn aget-and [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (bit-and i 1023)))) acc)))
(defn aset-rem [n ^longs a] (loop [i 0] (if (< i n) (do (aset a (rem i 1000) i) (recur (inc i))) (aget a 999))))
(defn aset-and [n ^longs a] (loop [i 0] (if (< i n) (do (aset a (bit-and i 1023) i) (recur (inc i))) (aget a 999))))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row [nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn -main [& args]
  (let [n (parse-long (first args))
        a (long-array 1024)]
    (row "long-add" n #(long-add n))
    (row "rem-const" n #(rem-const n))
    (row "quot-const" n #(quot-const n))
    (row "and-const" n #(and-const n))
    (row "aget-rem" n #(aget-rem n a))
    (row "aget-and" n #(aget-and n a))
    (row "aset-rem" n #(aset-rem n a))
    (row "aset-and" n #(aset-and n a))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))
