(ns perfc.p3-tag)
;; P3 step 4 hand shape: the price of an untyped add on a 31-bit tagged immediate (an odd handle is the integer h >> 1; an even
;; handle a block), against today's untyped add (a number from 65,536 up is an INT32 block). Both loops add an x the compiler
;; does not type. args: <n>
(defn today [v n] (let [x (nth v 7)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc x)) acc))))
;; the tagged add: both tags set -> untag one, add, the sum inside the 31-bit range -> the tagged sum; else the slow arm (a
;; block operand or an overflow: today's generic add of the untagged values, here never taken)
(defn slow [a b] (+ (bit-shift-right a 1) (bit-shift-right b 1)))
(defn tagged [v n]
  (let [x (bit-or (bit-shift-left (long (nth v 7)) 1) 1)]
    (loop [i 0 acc 1]
      (if (< i n)
        (recur (inc i)
               (if (= 1 (bit-and (bit-and acc x) 1))
                 (let [s (+ acc (dec x))]
                   (if (< s 2147483648) (if (>= s -2147483648) s (slow acc x)) (slow acc x)))
                 (slow acc x)))
        (bit-shift-right acc 1)))))
(defn t [nm f v n]
  (let [t0 (System/nanoTime) r (f v n) t1 (System/nanoTime)] (println "ROW" nm r (/ (double (- t1 t0)) n))))
(let [n (parse-long (first *command-line-args*)) v (vec (range 100))]
  (dotimes [_ 3] (t "untyped-add-today" today v n) (t "untyped-add-tagged" tagged v n)))
