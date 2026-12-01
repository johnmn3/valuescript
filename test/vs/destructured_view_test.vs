(ns destructured-view-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Wave 8 P4b, THE DESTRUCTURED VIEW (program_runtime.vs, run after THE INLINER; docs/wave8-perf/P4b-call-views.md):
;; a let-bound vector literal — written at the site, or a small callee's `[…]` inlined into a destructuring caller —
;; whose only reads are `(nth L <int>)` / `(nth L <int> d)` / `(count L)` is never built. Every answer here is Clojure
;; 1.12's (each expected value is what the JVM prints for the same form). The escaping cases — stored, captured,
;; returned further, passed to an unknown fn, read by a fn that is not destructuring — must still build the vector,
;; and answer as Clojure does.

(defn pair [x] [x (inc x)])
(defn pair3 [x y] [(+ x y) (- x y)])
(defn trio [x] (let [y (* x 2)] [x y (+ x y)]))
(def effects (atom []))
(defn note! [x] (swap! effects conj x) x)
(defn noted-pair [x] [(note! x) (note! (inc x))])

(deftest served-reads
  (testing "a known callee's returned literal, destructured"
    (is (= 7 (let [[a b] (pair 3)] (+ a b))))
    (is (= [10 4] (let [[a b] (pair3 7 3)] [a b])))
    (is (= [5 10 15] (let [[a b c] (trio 5)] [a b c]))))
  (testing "short and long patterns: past the end binds nil, extra items still evaluate"
    (is (= [3 4 nil] (let [[a b c] (pair 3)] [a b c])))
    (is (= 3 (let [[a] (pair 3)] a))))
  (testing "the literal at the site, count and explicit nth"
    (is (= 2 (let [x 9] (count [x (inc x)]))))
    (is (= 11 (let [v [5 6]] (+ (nth v 0) (nth v 1)))))
    (is (= :d (let [v [5 6]] (nth v 2 :d)))))
  (testing "in a loop, every iteration"
    (is (= 10000 (loop [i 0 acc 0] (if (< i 100) (let [[a b] (pair i)] (recur (inc i) (+ acc a b))) acc)))))
  (testing "evaluation order and effects: items in order, once"
    (reset! effects [])
    (is (= 9 (let [[a b] (noted-pair 4)] (+ a b))))
    (is (= [4 5] @effects))))

(defn pt [x y] {:x x :y y})

(deftest map-literal-reads
  (testing "direct reads of a literal"
    (is (= 2 (let [i 5] (count {:a i :b i}))))
    (is (= 6 (let [i 5] (:b {:a i :b (inc i)}))))
    (is (= 5 (let [i 5] (get {:a i :b i} :a))))
    (is (nil? (let [i 5] (:c {:a i :b i}))))
    (is (= :none (let [i 5] (get {:a i :b i} :c :none))))
    (is (= :none (let [i 5] (:c {:a i} :none)))))
  (testing "let-bound, and a known callee's returned map"
    (is (= 7 (let [m {:a 3 :b 4}] (+ (:a m) (get m :b)))))
    (is (= 11 (let [p (pt 5 6)] (+ (:x p) (:y p)))))
    (is (= 11 (let [{:keys [x y]} (pt 5 6)] (+ x y)))))
  (testing "a literal key that is not a keyword, or a non-literal key: built"
    (is (= 2 (let [m {"a" 1 "b" 2}] (get m "b"))))
    (is (= 4 (let [k :b m {:a 3 :b 4}] (get m k)))))
  (testing "map vals evaluated in order, once"
    (reset! effects [])
    (is (= 2 (:b {:a (note! 1) :b (note! 2)})))
    (is (= [1 2] @effects))))

(deftest escaping-reads-still-build
  (testing "stored"
    (is (= [[1 2]] (let [p (pair 1) [a b] p] (conj [] p))))
    (is (= {:p [1 2]} (let [p (pair 1)] {:p p}))))
  (testing "captured by a fn"
    (is (= 1 (let [p (pair 1) f (fn [] (nth p 0))] (f))))
    (is (= [2 3] (let [p (pair 2) f (fn [] p)] (f)))))
  (testing "returned further"
    (is (= [3 4] (let [p (pair 3)] p)))
    (is (vector? (let [p (pair 3) [a b] p] p))))
  (testing "passed to an unknown fn"
    (let [g identity]
      (is (= [4 5] (let [p (pair 4)] (g p))))))
  (testing "read by a fn that is not destructuring"
    (is (= 5 (let [p (pair 5)] (first p))))
    (is (= [6 7] (let [p (pair 6)] (seq p))))
    (is (= 2 (let [p (pair 7)] (count (map inc p))))))
  (testing "a non-literal index, and 2-arg nth past the end"
    (is (= 9 (let [p (pair 8) i 1] (nth p i))))
    (is (thrown? Exception (let [p (pair 8)] (nth p 2)))))
  (testing ":as keeps the whole"
    (is (= [[1 2] 1] (let [[a :as all] (pair 1)] [all a]))))
  (testing "a map that escapes"
    (is (= {:x 1 :y 2} (let [p (pt 1 2)] p)))
    (is (= [:x :y] (let [p (pt 1 2)] (vec (sort (keys p))))))
    (is (= {:x 1 :y 2 :z 3} (let [p (pt 1 2)] (assoc p :z 3))))))
