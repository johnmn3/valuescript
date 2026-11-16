(ns probe-split)
;; arity 2: undemote shared verbatim (control — rescued class)
(defn p2 [p n]
  (loop [i 0 cpk 0 acc 0]
    (if (< i n)
      (if (even? i)
        (let [rk (unchecked-subtract p cpk)] (recur (inc i) (inc cpk) (+ acc rk)))
        (let [t (* i 3)] (recur (inc i) cpk (+ acc t))))
      acc)))
;; arity 3: long/double sibling arms under loop-state pressure
(defn p3 [n q r]
  (loop [i 0 acc 0.0 s1 0 s2 0 s3 0]
    (if (< i n)
      (if (even? i)
        (let [x (* i 3)] (recur (inc i) (+ acc x) (+ s1 i) (+ s2 q) (+ s3 r)))
        (let [x (* 0.5 i)] (recur (inc i) (+ acc x) (+ s1 1) (+ s2 1) (+ s3 1))))
      (+ acc s1 s2 s3))))
;; arity 4: undemote shape under pressure (8 loop vars, all live)
(defn p4 [p n q r]
  (loop [i 0 cpk 0 acc 0 a 0 b 0 c 0 d 0 e 0]
    (if (< i n)
      (if (even? i)
        (let [rk (unchecked-subtract p cpk)] (recur (inc i) (inc cpk) (+ acc rk) (+ a i) (+ b q) (+ c r) (+ d 1) (+ e 1)))
        (let [t (* i 3)] (recur (inc i) cpk (+ acc t) (+ a 1) (+ b 1) (+ c 1) (+ d i) (+ e 1))))
      (+ acc a b c d e))))
;; arity 5: long/string sibling arms under pressure
(defn p5 [n q r s u]
  (loop [i 0 acc 0 a 0 b 0 c 0 d 0]
    (if (< i n)
      (if (even? i)
        (let [x (* i 3)] (recur (inc i) (+ acc x) (+ a i) (+ b q) (+ c r) (+ d s)))
        (let [x (subs "abcdef" 0 (inc (rem i 6)))] (recur (inc i) (+ acc (count x)) (+ a 1) (+ b 1) (+ c 1) (+ d u))))
      (+ acc a b c d))))
