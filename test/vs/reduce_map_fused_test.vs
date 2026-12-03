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
;; max / + / conj …, F1 for any other F — and never reaches the site): M a local, any F
(defn max-of [m v] (reduce max 0 (map m v)))
(defn sum-of [m v] (reduce (fn [a x] (+ a x)) 0 (map m v)))
(defn conj-of [m v] (reduce conj [] (map m v)))
(defn first-over-of [m lim v] (reduce (fn [a x] (if (> x lim) (reduced [:stop a x]) (+ a x))) 0 (map m v)))
(defn max-ordered [log v]
  (reduce max (do (swap! log conj :i) 0) (map (do (swap! log conj :m) inc) (do (swap! log conj :v) v))))

(deftest an-impure-m-fuses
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
