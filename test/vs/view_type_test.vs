;; view_type_test.vs — perf-C (2026-12-01): THE VIEW, IN FLIGHT (analyzer.vs rv-form; deftype's third output, PLAN §0.1 U4).
;; A deftype / defrecord states its fields to the compiler; a value of it built in the frame is its fields, as locals:
;; `(:f (T. e …))` is the field's argument, and `(let [r (T. e …)] … (:f r) …)` reads the argument's local — the instance is
;; built only where something else still names it. Every expected value is Clojure's: a record is immutable, so the answer
;; is the one the built instance gives. MEASURED before (shipped pair fa6ad04c, one thread): `(:a r)` summed 1,075 ns and
;; 0.87 allocations a read; `(:b (R. i 2))` 12,615 ns and 21 allocations.
(ns view-type-test
  (:require [clojure.test :refer [deftest is testing]]))

(defrecord R [a b])
(deftype T [a b])
(def log (atom []))
(defn note! [x] (swap! log conj x) x)
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn sum-field [n] (let [r (R. 5 2)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc))))
(defn sum-new [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b (R. i 2)))) acc)))
(defn sum-type [n] (let [t (T. 3 4)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (.-b t))) acc))))

(deftest reads-of-a-value-built-in-the-frame
  (is (= [5 2 5 2] (let [r (R. 5 2)] [(:a r) (:b r) (get r :a) (.-b r)])))
  (is (= 2 (:b (R. 1 2))))
  (is (= 3 (.-a (T. 3 4))))
  (is (= 1 (get (R. 1 2) :a)))
  (is (nil? (:c (R. 1 2))))
  (is (nil? (:a (R. nil 2))))
  (is (= 2 (let [r (new R 1 2)] (:b r))))
  (is (= [1 2] (let [t (T. 1 2)] [(.-a t) (.-b t)])))
  (is (= [4 6] (let [p (R. 1 2) q (R. 3 4)] [(+ (:a p) (:a q)) (+ (:b p) (:b q))])))
  (is (= 1 (let [r (R. (R. 1 2) 3)] (:a (:a r)))))
  (is (= 50 (sum-field 10)))
  (is (= 20 (sum-new 10)))
  (is (= 40 (sum-type 10))))

(deftest arguments-are-evaluated-once-in-order
  (is (= [2 [1 2]] (do (reset! log []) (let [x (:b (R. (note! 1) (note! 2)))] [x @log]))))
  (is (= [1 1 [1 2]] (do (reset! log []) (let [r (R. (note! 1) (note! 2))] [(:a r) (:a r) @log]))))
  (is (= [[] 7] (do (reset! log []) (let [r (R. 7 8) l @log] [l (:a r)])))))

(deftest the-instance-is-built-where-something-names-it
  (is (= [1 true true true 9 2] (let [r (R. 1 2)] [(:a r) (= r (R. 1 2)) (record? r) (instance? R r) (:a (assoc r :a 9)) (count r)])))
  (is (= [2 3] (let [r (R. 1 2)] (mapv (fn [x] (+ x (:a r))) [1 2]))))
  (is (= [nil :d 1] (let [r (R. 1 2)] [(:c r) (:c r :d) (:a r :d)])))
  (is (= "1" (let [r (R. 1 2)] (str (:a r)))))
  (is (= {:a 1 :b 2} (let [r (R. 1 2)] (into {} r))))
  (is (= 3 (:c (R. 1 2 nil {:c 3}))))
  (is (= 1 (:a (map->R {:a 1 :b 2})))))

(deftest a-binding-that-takes-the-name-ends-it
  (is (= 7 (let [r (R. 1 2)] (let [r {:a 7}] (:a r)))))
  (is (= [1 8] (let [r (R. 1 2) x (:a r) r {:a 8}] [x (:a r)])))
  (is (= 3 (let [r (R. 1 2)] ((fn [r] (:a r)) {:a 3}))))
  (is (= 4 (let [r (R. 1 2)] (loop [r {:a 4} i 0] (if (< i 1) (recur r (inc i)) (:a r))))))
  (is (= [1 6] (let [r (R. 1 2) [r2 & _] [{:a 6}]] [(:a r) (:a r2)])))
  (is (= '(:a r) (let [r (R. 1 2)] (first ['(:a r) (:a r)])))))

(deftest no-instance-and-no-number-is-built
  (let [[r1 a1] (allocs #(sum-field 1000))
        [r2 a2] (allocs #(sum-new 1000))
        [r3 a3] (allocs #(sum-type 1000))]
    (is (= 5000 r1))
    (is (= 2000 r2))
    (is (= 4000 r3))
    (is (< a1 20) (str "(:a r) of a record built in the frame, 1,000 reads: " a1 " allocations"))
    (is (< a2 20) (str "(:b (R. i 2)), 1,000 times: " a2 " allocations"))
    (is (< a3 20) (str "(.-b t) of a deftype built in the frame, 1,000 reads: " a3 " allocations"))))
