(ns probe-split2)
;; arity 6: sibling arms — u a host-offset (vector element, i32 valtype) vs t a rung long, under pressure
(defn p6 [vv n q r s u0]
  (loop [i 0 acc 0 a 0 b 0 c 0 d 0]
    (if (< i n)
      (if (even? i)
        (let [u (nth vv (rem i 3))] (recur (inc i) (+ acc (count u)) (+ a i) (+ b q) (+ c r) (+ d s)))
        (let [t (* i 3)] (recur (inc i) (+ acc t) (+ a 1) (+ b 1) (+ c 1) (+ d u0))))
      (+ acc a b c d))))
;; arity 7: same triplet without pressure
(defn p7 [vv n q]
  (loop [i 0 acc 0]
    (if (< i n)
      (if (even? i)
        (let [u (nth vv (rem i 3))] (recur (inc i) (+ acc (count u))))
        (let [t (* i 3)] (recur (inc i) (+ acc t))))
      acc)))
