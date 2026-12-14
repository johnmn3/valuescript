;; reduce_map_fused_test.vs — P6 (2026-12-03, GEOMEAN-LEVERS §4.2 P6): (reduce F I (map M V)) over a vector V is one
;; loop over V's indices (analyzer.vs rm-site). Every answer is the form as written; a Reduced ends it with its value;
;; a V that is no vector, and a with-redefs of map, run the form as written; F, I, M, V are evaluated once, in order.
(ns reduce-map-fused-test
  (:require [clojure.test :refer [deftest is]]))

(defn sum-inc [acc v] (reduce + acc (map inc v)))
(defn sum-sq [v] (reduce (fn [a x] (+ a x)) 0 (map (fn [x] (* x x)) v)))
(defn into-vec [v] (reduce conj [] (map str v)))
(defn first-over [lim v] (reduce (fn [a x] (if (> x lim) (reduced [:stop a x]) (+ a x))) 0 (map inc v)))
(defn ordered [log v]
  (reduce (do (swap! log conj :f) +)
          (do (swap! log conj :i) 0)
          (map (do (swap! log conj :m) inc)
               (do (swap! log conj :v) v))))

(deftest a-vector-fuses
  (is (= 9 (sum-inc 0 [1 2 3])))
  (is (= 5 (sum-inc 5 [])))
  (is (= 14 (sum-sq [1 2 3])))
  (is (= ["1" "2" "3"] (into-vec [1 2 3])))
  (is (= [:stop 5 4] (first-over 3 [1 2 3 4 5])))
  (is (= 9 (first-over 10 [1 2 3])))
  (is (= 50005000 (sum-inc 0 (vec (range 10000))))))

(deftest anything-else-as-written
  (is (= 9 (sum-inc 0 '(1 2 3))))
  (is (= 9 (sum-inc 0 (range 1 4))))
  (is (= 0 (sum-inc 0 nil)))
  (is (= [:stop 5 4] (first-over 3 (list 1 2 3 4 5))))
  (is (= 14 (sum-sq #{1 2 3}))))

(deftest evaluated-once-in-order
  (let [log (atom [])]
    (is (= 9 (ordered log [1 2 3])))
    (is (= [:f :i :m :v] @log))))

(deftest a-redefined-map-is-honoured
  (let [orig map]
    (with-redefs [map (fn [f c] (orig (comp f f) c))]
      (is (= 12 (sum-inc 0 [1 2 3]))))))

;; the site's own shape since 2026-12-03: M no pure step (rm-site; a pure M is folded in the program — F6's C9 for
;; max / + / conj …, F1 for any other F — and never reaches the site): M a local, any F. Since 2026-12-14 the site
;; asks unit 5's legality first (analyzer.vs rm-legal?, U5 §2.5): a local M may have effects, so it is refused
;; (:impure-stage) and the form runs as written, in map's chunked order (an-impure-m-runs-in-map-s-chunked-order
;; below). These answers are the same either way.
(defn max-of [m v] (reduce max 0 (map m v)))
(defn sum-of [m v] (reduce (fn [a x] (+ a x)) 0 (map m v)))
(defn conj-of [m v] (reduce conj [] (map m v)))
(defn first-over-of [m lim v] (reduce (fn [a x] (if (> x lim) (reduced [:stop a x]) (+ a x))) 0 (map m v)))
(defn max-ordered [log v]
  (reduce max (do (swap! log conj :i) 0) (map (do (swap! log conj :m) inc) (do (swap! log conj :v) v))))

(deftest a-local-m-gives-the-form-s-answers
  (is (= 4 (max-of inc [1 2 3])))
  (is (= 0 (max-of inc [])))
  (is (= 1000 (max-of inc (vec (range 1000)))))
  (is (= 4 (max-of inc '(1 2 3))))
  (is (= 0 (max-of inc nil)))
  (is (= 9 (sum-of inc [1 2 3])))
  (is (= 50005000 (sum-of inc (vec (range 10000)))))
  (is (= ["1" "2" "3"] (conj-of str [1 2 3])))
  (is (= [:stop 5 4] (first-over-of inc 3 [1 2 3 4 5])))
  (is (= [:stop 5 4] (first-over-of inc 3 (list 1 2 3 4 5))))
  (is (= [:stop 1 2] (first-over-of (fn [x] (inc x)) 1 [0 1 2 3 4])))
  (let [log (atom [])]
    (is (= 4 (max-ordered log [3 1 2])))
    (is (= [:i :m :v] @log)))
  (let [orig map]
    (with-redefs [map (fn [f c] (orig (comp f f) c))]
      (is (= 5 (max-of inc [1 2 3]))))))

;; m in map's own order (2026-12-14, unit 5's legality row, u5_legality_test.vs an-impure-stage-keeps-the-chunked-order):
;; over a vector, m over a chunk of 32 items, then f over them; a Reduced stops f inside its chunk, m having run over
;; that chunk. The expected values are JVM Clojure 1.12.0's (the reference, operator 2026-12-11): shape
;; [[:m 32] [:f 32] [:m 8] [:f 8]], a stop at 3 after 32 m calls, a stop at 35 of 100 after 64
(defn logged-sum [log v]
  (reduce (fn [a x] (swap! log conj [:f x]) (+ a x)) 0 (map (fn [x] (swap! log conj [:m x]) x) v)))
(defn stop-at [c lim v]
  (reduce (fn [a x] (if (= x lim) (reduced [:stop a]) (+ a x))) 0 (map (fn [x] (swap! c inc) x) v)))

(deftest an-impure-m-runs-in-map-s-chunked-order
  (let [log (atom [])]
    (is (= 780 (logged-sum log (vec (range 40)))))
    (is (= [[:m 32] [:f 32] [:m 8] [:f 8]] (mapv (fn [g] [(ffirst g) (count g)]) (partition-by first @log)))))
  (let [c (atom 0)]
    (is (= [:stop 3] (stop-at c 3 (vec (range 40)))))
    (is (= 32 @c)))
  (let [c (atom 0)]
    (is (= [:stop 595] (stop-at c 35 (vec (range 100)))))
    (is (= 64 @c))))
