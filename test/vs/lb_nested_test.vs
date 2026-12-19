;; lb_nested_test.vs — THE CARRY A BOUND EDGE TAKES (jit_wasm.vs w5-lb-pick / w5-lb-env, 2026-12-19): a loop whose bound is a
;; local the emitter cannot class unboxes it once, before the loop, into a scratch local of the frame. Two such loops, one
;; inside the other — the inner one usually THE INLINER's copy of a callee's loop — took the SAME scratch local, so the
;; outer test read the inner bound: `(loop [r 0 s 0] (if (< r reps) (recur (inc r) (+ s (g1 n))) s))` with n 10 and
;; reps 3 answered 100 on the shipped pair 84d843e7bb4b9a9b. Every expected value is JVM Clojure 1.12's.
(ns lb-nested-test
  (:require [clojure.test :refer [deftest is]]))

(defn g1 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (inc acc)) acc)))
(defn g2 [n a b] (loop [i 0 k a acc 0] (if (< i n) (if (= k :a) (recur (inc i) b (inc acc)) (recur (inc i) a acc)) acc)))
(defn sum-nth [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v i))) acc)))

;; each bound is a let-bound local of the frame the loops are in, parsed from text: no fold and no type rule reaches it
(defn nest2 [sn sreps]
  (let [n (parse-long sn) reps (parse-long sreps)] (loop [r 0 s 0] (if (< r reps) (recur (inc r) (+ s (g1 n))) s))))
(defn nest2-counts [sn sreps]
  (let [n (parse-long sn) reps (parse-long sreps)]
    (loop [r 0 s 0 c 0] (if (< r reps) (recur (inc r) (+ s (g1 n)) (inc c)) [s c r]))))
(defn nest2-rev [sn sreps]
  (let [reps (parse-long sreps) n (parse-long sn)] (loop [s 0 r 0] (if (< r reps) (recur (+ s (g1 n)) (inc r)) s))))
(defn nest2-let [sn sreps]
  (let [n (parse-long sn) reps (parse-long sreps)]
    (loop [r 0 s 0] (if (< r reps) (let [x (g1 n)] (recur (inc r) (+ s x))) s))))
(defn nest2-kw [sn sreps]
  (let [n (parse-long sn) reps (parse-long sreps)] (loop [r 0 s 0] (if (< r reps) (recur (inc r) (+ s (g2 n :a :b))) s))))
(defn grid [sh sw]
  (let [h (parse-long sh) w (parse-long sw)]
    (loop [y 0 t 0] (if (< y h) (recur (inc y) (+ t (loop [x 0 c 0] (if (< x w) (recur (inc x) (inc c)) c)))) t))))
(defn cube [sd sh sw]
  (let [d (parse-long sd) h (parse-long sh) w (parse-long sw)]
    (loop [z 0 t 0]
      (if (< z d)
        (recur (inc z)
               (+ t (loop [y 0 u 0]
                      (if (< y h)
                        (recur (inc y) (+ u (loop [x 0 c 0] (if (< x w) (recur (inc x) (inc c)) c))))
                        u))))
        t))))
(defn grid-ends [sh sw]   ;; the outer bound read again after the inner loop ran
  (let [h (parse-long sh) w (parse-long sw)]
    (loop [y 0 mx 0] (if (< y h) (recur (inc y) (loop [x 0] (if (< x w) (recur (inc x)) x))) [y mx]))))
(defn sums [v sn sreps]
  (let [n (parse-long sn) reps (parse-long sreps)] (loop [r 0 t 0] (if (< r reps) (recur (inc r) (+ t (sum-nth v n))) t))))
(defn sums-lit [v sreps]
  (let [reps (parse-long sreps)] (loop [r 0 t 0] (if (< r reps) (recur (inc r) (+ t (sum-nth v 4))) t))))

(deftest an-inlined-loop-under-a-loop
  (is (= 30 (nest2 "10" "3")))
  (is (= 0 (nest2 "10" "0")))
  (is (= 0 (nest2 "0" "10")))
  (is (= 1000000 (nest2 "1000" "1000")))
  (is (= [30 3 3] (nest2-counts "10" "3")))
  (is (= 30 (nest2-rev "10" "3")))
  (is (= 30 (nest2-let "10" "3")))
  (is (= 15 (nest2-kw "10" "3"))))

(deftest loops-written-one-inside-the-other
  (is (= 28 (grid "4" "7")))
  (is (= 28 (grid "7" "4")))
  (is (= 84 (cube "3" "4" "7")))
  (is (= 84 (cube "7" "4" "3")))
  (is (= [4 7] (grid-ends "4" "7"))))

(deftest an-accumulator-loop-under-a-bound-loop
  (is (= 60 (sums [1 2 3 4 5] "5" "4")))
  (is (= 15 (sums [1 2 3 4 5] "5" "1")))
  (is (= 40 (sums-lit [1 2 3 4 5] "4")))
  (is (= 15 (sum-nth [1 2 3 4 5] 5))))
