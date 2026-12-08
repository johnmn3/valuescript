;; view_carried_test.vs — P (2026-12-07): THE VIEW, CARRIED (analyzer.vs cvw-loop-form, vs-loop's door). A literal vector,
;; a keyword-map literal or a view type's constructor that a loop CARRIES — bound in the loop's vector, handed a form of
;; the same shape by every recur — and that only the loop's own frame reads is its elements, as loop locals; the value
;; is built only where its name is the loop's answer. Every expected value is Clojure's: the value is immutable, so the
;; answer is the one the built value gives. MEASURED before (main 8062c6b678, native, n 100000): alloc-vec2 1,480 ns an
;; iteration, alloc-map2 5,432, record-new 1,276 (test/perf/scoreboard/prim_rows.clj).
(ns view-carried-test
  (:require [clojure.test :refer [deftest is testing]]))

(defrecord R [a b])
(deftype T [a b])
(def log (atom []))
(defn note! [x] (swap! log conj x) x)
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; the three rows of the scoreboard, as written there
(defn alloc-vec2 [n] (loop [i 0 v [0 0]] (if (< i n) (recur (inc i) [i (nth v 0)]) (+ (nth v 0) (nth v 1)))))
(defn alloc-map2 [n] (loop [i 0 m {:a 0 :b 0}] (if (< i n) (recur (inc i) {:a i :b (:a m)}) (+ (:a m) (:b m)))))
(defn record-new [n] (loop [i 0 r (R. 0 0)] (if (< i n) (recur (inc i) (R. i (:a r))) (+ (:a r) (:b r)))))

(deftest the-carried-rows-answer-as-clojure
  (is (= 0 (alloc-vec2 0)))
  (is (= 0 (alloc-vec2 1)))
  (is (= 1 (alloc-vec2 2)))
  (is (= 17 (alloc-vec2 10)))
  (is (= 199997 (alloc-vec2 100000)))
  (is (= 17 (alloc-map2 10)))
  (is (= 199997 (alloc-map2 100000)))
  (is (= 17 (record-new 10)))
  (is (= 199997 (record-new 100000))))

(deftest a-carried-vector-is-its-elements
  ;; a swap: every argument of the recur is evaluated before any slot is rebound
  (is (= [2 1] (loop [i 0 v [1 2]] (if (< i 3) (recur (inc i) [(nth v 1) (nth v 0)]) [(nth v 0) (nth v 1)]))))
  (is (= [1 2] (loop [i 0 v [1 2]] (if (< i 4) (recur (inc i) [(nth v 1) (nth v 0)]) [(nth v 0) (nth v 1)]))))
  ;; fibonacci over a pair
  (is (= 55 (loop [i 0 p [0 1]] (if (< i 10) (recur (inc i) [(second p) (+ (first p) (second p))]) (first p)))))
  ;; first / second / peek
  (is (= [3 4 5] (loop [i 0 v [0 1 2]] (if (< i 3) (recur (inc i) [(second v) (peek v) (+ 1 (peek v))]) [(first v) (second v) (peek v)]))))
  ;; the name alone as the answer: the value, built once from its slots
  (is (= [9 8] (loop [i 0 v [0 0]] (if (< i 10) (recur (inc i) [i (nth v 0)]) v))))
  (is (vector? (loop [i 0 v [0 0]] (if (< i 10) (recur (inc i) [i (nth v 0)]) v))))
  ;; two carried values in one loop
  (is (= 28 (loop [i 0 v [0 0] w [1 1]] (if (< i 5) (recur (inc i) [(+ (nth v 0) (nth w 0)) i] [(+ 1 (nth w 0)) (nth v 1)]) (+ (nth v 0) (+ (nth v 1) (+ (nth w 0) (nth w 1))))))))
  ;; a later init reads it
  (is (= 12 (loop [v [5 6] s (+ (nth v 0) (nth v 1)) i 0] (if (< i 1) (recur [1 1] (+ s 1) (inc i)) s))))
  ;; nested: a carried pair of a pair
  (is (= [[4 3] 5] (loop [i 0 v [[0 0] 0]] (if (< i 5) (recur (inc i) [[i (nth (nth v 0) 0)] (+ 1 (nth v 1))]) [[(nth (nth v 0) 0) (nth (nth v 0) 1)] (nth v 1)]))))
  ;; recur through let / do / when / cond
  (is (= 4 (loop [i 0 v [0 0]] (let [a (nth v 0)] (if (< i 3) (do (note! i) (recur (inc i) [(+ a i) a])) (+ a (nth v 1)))))))
  (is (= 3 (loop [i 0 v [0 0]] (cond (< i 3) (recur (inc i) [i (nth v 0)]) :else (+ (nth v 0) (nth v 1))))))
  (is (nil? (loop [i 0 v [0 0]] (when (< i 3) (recur (inc i) [i (nth v 0)]))))))

(deftest a-carried-map-is-its-values
  (is (= {:a 9 :b 8} (loop [i 0 m {:a 0 :b 0}] (if (< i 10) (recur (inc i) {:a i :b (:a m)}) m))))
  (is (= 17 (loop [i 0 m {:a 0 :b 0}] (if (< i 10) (recur (inc i) {:a i :b (get m :a)}) (+ (get m :a) (get m :b))))))
  (is (= [5 nil] (loop [i 0 m {:a 0 :b 1}] (if (< i 5) (recur (inc i) {:a (inc (:a m)) :b nil}) [(:a m) (:b m)])))))

(deftest a-carried-record-is-its-fields
  (is (= (R. 9 8) (loop [i 0 r (R. 0 0)] (if (< i 10) (recur (inc i) (R. i (:a r))) r))))
  (is (instance? R (loop [i 0 r (R. 0 0)] (if (< i 10) (recur (inc i) (R. i (:a r))) r))))
  (is (= 17 (loop [i 0 r (new R 0 0)] (if (< i 10) (recur (inc i) (new R i (get r :a))) (+ (.-a r) (.-b r))))))
  (is (= 17 (loop [i 0 t (T. 0 0)] (if (< i 10) (recur (inc i) (T. i (.-a t))) (+ (.-a t) (.-b t)))))))

(deftest arguments-are-evaluated-once-in-order
  (is (= [[1 2] [1 2]] (do (reset! log []) (let [v (loop [i 0 v [(note! 1) (note! 2)]] (if (< i 0) (recur (inc i) [0 0]) v))] [v @log]))))
  (is (= [3 [:i :x :y :i :x :y]]
         (do (reset! log [])
             (let [r (loop [i 0 v [0 0]] (if (< i 2) (recur (do (note! :i) (inc i)) [(do (note! :x) (+ 1 (nth v 0))) (do (note! :y) (nth v 0))]) (+ (nth v 0) (nth v 1))))]
               [r @log])))))

(deftest what-the-pass-does-not-read-keeps-the-value
  ;; the name passed on, stored, captured, counted, or read past the width: the loop is as written
  (is (= 2 (loop [i 0 v [0 0]] (if (< i 3) (recur (inc i) [i (nth v 0)]) (count v)))))
  (is (= [2 1] (loop [i 0 v [0 0]] (if (< i 3) (recur (inc i) [i (nth v 0)]) (identity v)))))
  (is (= 3 (loop [i 0 v [0 0]] (if (< i 3) (recur (inc i) [i (nth v 0)]) ((fn [] (+ (nth v 0) (nth v 1))))))))
  (is (= 2 (loop [i 0 v [0 0]] (if (< i 3) (recur (inc i) (conj [i] (nth v 0))) (nth v 0)))))
  (is (= 2 (loop [i 0 v [0 0]] (if (< i 3) (recur (inc i) (if (< i 9) [i (nth v 0)] v)) (nth v 0)))))
  (is (= :none (loop [i 0 v [0 0]] (if (< i 3) (recur (inc i) [i (nth v 0)]) (nth v 2 :none)))))
  (is (thrown? Exception (loop [i 0 v [0 0]] (if (< i 3) (recur (inc i) [i (nth v 0)]) (nth v 2)))))
  (is (= [2 1 0] (loop [i 0 v [0 0]] (if (< i 3) (recur (inc i) [i (nth v 0) (nth v 1)]) v))))
  (is (nil? (loop [i 0 m {:a 0 :b 0}] (if (< i 3) (recur (inc i) {:a i :b (:a m)}) (:c m)))))
  (is (= {:a 2 :c 1} (loop [i 0 m {:a 0 :b 0}] (if (< i 3) (recur (inc i) {:a i :c (:a m)}) m))))
  (is (= 2 (loop [i 0 m {:a 0 :b 0}] (if (< i 3) (recur (inc i) {:b (:a m) :a i}) (:a m)))))
  (is (= 9 (loop [i 0 r (R. 0 0)] (if (< i 3) (recur (inc i) (R. i (:a r))) (:a (assoc r :a 9))))))
  ;; a binding that takes the name ends the reading
  (is (= 7 (loop [i 0 v [0 0]] (if (< i 3) (recur (inc i) [i (nth v 0)]) (let [v [7 8]] (nth v 0))))))
  (is (= 5 (let [v [5 6]] (loop [i 0 v [(nth v 0) 0]] (if (< i 1) (recur (inc i) [(nth v 0) i]) (nth v 0))))))
  ;; a local named as a reader
  (is (= :mine (let [nth (fn [_ _] :mine)] (loop [i 0 v [0 0]] (if (< i 1) (recur (inc i) [i (nth v 0)]) (nth v 0)))))))

(deftest no-value-is-built-an-iteration
  (let [[r1 a1] (allocs #(alloc-vec2 1000))
        [r2 a2] (allocs #(alloc-map2 1000))
        [r3 a3] (allocs #(record-new 1000))]
    (is (= 1997 r1))
    (is (= 1997 r2))
    (is (= 1997 r3))
    (is (< a1 20) (str "a carried [i (nth v 0)], 1,000 iterations: " a1 " allocations"))
    (is (< a2 20) (str "a carried {:a i :b (:a m)}, 1,000 iterations: " a2 " allocations"))
    (is (< a3 20) (str "a carried (R. i (:a r)), 1,000 iterations: " a3 " allocations"))))
