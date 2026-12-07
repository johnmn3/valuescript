;; view_method_test.vs — P (2026-12-07): THE VIEW'S METHODS (analyzer.vs rvm-*, in THE VIEW, IN FLIGHT's let). A protocol
;; method called on a value of a view type built in the frame — `(let [t (T. e …)] … (m t a …) …)` — is the type's own
;; inline method, a local fn over the fields' locals; the value is not built for the call and nothing dispatches. Every
;; expected value is Clojure's (the method an instance runs is the one its deftype wrote). MEASURED before (main
;; 8062c6b678, native, n 100000): protocol-mono 319.8 ns a call (test/perf/scoreboard/prim_rows.clj).
(ns view-method-test
  (:require [clojure.test :refer [deftest is testing]]))

(defprotocol P (pm [this x]) (pz [this]) (p2 [this x y]))
(defprotocol Q (qm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)) (pz [_] k) (p2 [_ x y] (+ k (* x y))))
(deftype T2 [k] P (pm [_ x] (- x k)) (pz [_] (- k)) (p2 [_ x y] 0))
(defrecord R [a b] P (pm [_ x] (+ x a b)) (pz [_] [a b]) (p2 [_ x y] (+ a (* b (+ x y)))) Q (qm [_ x] (str a x)))
(deftype Self [k] P (pm [this x] (+ x (pz this))) (pz [_] k) (p2 [_ x y] 0))
(def g 100)
(deftype UsesG [k] P (pm [_ x] (+ x k g)) (pz [_] g) (p2 [_ x y] 0))
(deftype Shadow [k] P (pm [_ k] (* 2 k)) (pz [_] k) (p2 [_ x y] 0))
(def log (atom []))
(defn note! [x] (swap! log conj x) x)
(defn allocs [f]
  (vs.core/start-alloc-tracking)
  (let [r (f)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; the scoreboard's row, as written there
(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
(defn protocol-bi [n] (let [a (T1. 3) b (T2. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm (if (even? i) a b) i))) acc))))

(deftest the-rows-answer-as-clojure
  (is (= 0 (protocol-mono 0)))
  (is (= 75 (protocol-mono 10)))
  (is (= 5000250000 (protocol-mono 100000)))
  (is (= 45 (protocol-bi 10)))
  (is (= 4999950000 (protocol-bi 100000))))

(deftest a-method-of-a-value-built-in-the-frame
  (is (= 8 (let [t (T1. 3)] (pm t 5))))
  (is (= [8 3 13] (let [t (T1. 3)] [(pm t 5) (pz t) (p2 t 2 5)])))
  (is (= 2 (let [t (T2. 3)] (pm t 5))))
  (is (= [8 2] (let [a (T1. 3) b (T2. 3)] [(pm a 5) (pm b 5)])))
  (is (= [13 [1 2] 15 "1x"] (let [r (R. 1 2)] [(pm r 10) (pz r) (p2 r 3 4) (qm r "x")])))
  (is (= 13 (let [r (new R 1 2)] (pm r 10))))
  ;; the method's argument reads a field of the same value
  (is (= 6 (let [t (T1. 3)] (pm t (pz t)))))
  (is (= 4 (let [r (R. 1 2)] (pm r (:a r)))))
  ;; a param that takes a field's name shadows the field, as in the deftype
  (is (= [14 3] (let [s (Shadow. 3)] [(pm s 7) (pz s)])))
  ;; a global the body names
  (is (= [108 100] (let [u (UsesG. 3)] [(pm u 5) (pz u)])))
  ;; in a loop, in an init, under if / do / when / cond
  (is (= 18 (let [t (T1. 3) a (pm t 1) b (pm t 2)] (+ a b (if (> a 0) (pm t 6) 0)))))
  (is (= 9 (let [t (T1. 3)] (cond (< (pm t 1) 0) :neg :else (do (note! 1) (pm t 6)))))))

(deftest arguments-are-evaluated-once-in-order
  (is (= [8 [3 5]] (do (reset! log []) (let [t (T1. (note! 3)) r (pm t (note! 5))] [r @log]))))
  (is (= [[4 5] [3 1 2]] (do (reset! log []) (let [t (T1. (note! 3)) r [(pm t (note! 1)) (pm t (note! 2))]] [r @log])))))

(deftest what-the-pass-does-not-serve-still-dispatches
  ;; the value passed on, the method as a value, a method that reads `this`, the receiver not the name
  (is (= [8 true] (let [t (T1. 3)] [(pm t 5) (instance? T1 t)])))
  (is (= [4 5] (let [t (T1. 3)] (mapv (fn [x] (pm t x)) [1 2]))))
  (is (= [4 5] (let [t (T1. 3)] (mapv #(pm t %) [1 2]))))
  (is (= [4 5] (let [t (T1. 3) f pm] [(f t 1) (pm t 2)])))
  (is (= 8 (let [s (Self. 3)] (pm s 5))))
  (is (= 2 (let [a (T1. 3) b (T2. 3)] (pm (if false a b) 5))))
  ;; a local of the caller named as a global the body names: the body must not capture it
  (is (= 108 (let [g 1 u (UsesG. 3)] (+ (* 0 g) (pm u 5)))))
  (is (= 108 ((fn [g] (let [u (UsesG. 3)] (+ (* 0 g) (pm u 5)))) 1)))
  ;; a binding that takes the method's name, or the value's
  (is (= :mine (let [t (T1. 3)] (let [pm (fn [_ _] :mine)] (pm t 5)))))
  (is (= 7 (let [t (T1. 3)] (let [t (T2. 3)] (pm t 10))))))

(defn record-mono [n] (let [r (R. 1 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm r i))) acc))))

(deftest nothing-is-built-a-call
  (let [[r a] (allocs #(protocol-mono 1000))
        [r2 a2] (allocs #(record-mono 1000))]
    (is (= 502500 r))
    (is (= 502500 r2))
    (is (< a 20) (str "(pm t i) of a deftype built in the frame, 1,000 calls: " a " allocations"))
    (is (< a2 20) (str "(pm r i) of a record built in the frame, 1,000 calls: " a2 " allocations"))))
