;; u5_ordk_test.vs — unit 5 (2026-12-14): (< x K) / (> x K) / (<= x K) / (>= x K), or K first, of a boxed local and an i32
;; literal in test position reads x inline (jit_wasm.vs w5-ordk-box-test?, backend.vs d-ordk-box-test; THE INTEGER-LITERAL
;; ORDER TEST): a raw word compared signed with K, an INT32 box its payload, nil and every other value the call as written.
;; Every answer is the call's. The last test is the allocation the arm removes: before it, K past the raw range was boxed at
;; each evaluation (MEASURED 2026-12-14, pair 5a89a0fd: one class-3 block an element).
(ns u5-ordk-test
  (:require [clojure.test :refer [deftest is]]))

;; x a let-bound local read from a collection: the boxed local the arm reads
(defn- gt-big [v i] (let [x (nth v i)] (if (> x 100000) :yes :no)))
(defn- lt-big-kfirst [v i] (let [x (nth v i)] (if (< 100000 x) :yes :no)))
(defn- ge-big [v i] (let [x (nth v i)] (if (>= x 100000) :yes :no)))
(defn- le-big [v i] (let [x (nth v i)] (if (<= x 100000) :yes :no)))
(defn- lt-neg [v i] (let [x (nth v i)] (if (< x -3) :yes :no)))
(defn- gt-neg-kfirst [v i] (let [x (nth v i)] (if (> -3 x) :yes :no)))
(defn- gt-zero [v i] (let [x (nth v i)] (if (> x 0) :yes :no)))
(defn- le-small [v i] (let [x (nth v i)] (if (<= x 7) :yes :no)))
(defn- ge-small-kfirst [v i] (let [x (nth v i)] (if (>= 7 x) :yes :no)))

(defn- all [f v] (mapv (fn [i] (f v i)) (range (count v))))

(deftest raw-words-and-int32-boxes
  (let [v [5 7 8 65535 70000 99999 100000 100001 2147483647 0 -2 -3 -4 -2147483648]]
    (is (= [:no :no :no :no :no :no :no :yes :yes :no :no :no :no :no] (all gt-big v)))
    (is (= (all gt-big v) (all lt-big-kfirst v)))
    (is (= [:no :no :no :no :no :no :yes :yes :yes :no :no :no :no :no] (all ge-big v)))
    (is (= [:yes :yes :yes :yes :yes :yes :yes :no :no :yes :yes :yes :yes :yes] (all le-big v)))
    (is (= [:no :no :no :no :no :no :no :no :no :no :no :no :yes :yes] (all lt-neg v)))
    (is (= (all lt-neg v) (all gt-neg-kfirst v)))
    (is (= [:yes :yes :yes :yes :yes :yes :yes :yes :yes :no :no :no :no :no] (all gt-zero v)))
    (is (= [:yes :yes :no :no :no :no :no :no :no :yes :yes :yes :yes :yes] (all le-small v)))
    (is (= (all le-small v) (all ge-small-kfirst v)))))

;; every other value: the call as written, so the answers are num-gt & co.'s
(deftest everything-else-as-the-call
  (let [v [100000.5 99999.5 1.0e10 -1.0e10 4294967301 -4294967301 200000N 5N 100000.0 7.0]]
    (is (= [:yes :no :yes :no :yes :no :yes :no :no :no] (all gt-big v)))
    (is (= (all gt-big v) (all lt-big-kfirst v)))
    (is (= [:yes :no :yes :no :yes :no :yes :no :yes :no] (all ge-big v)))
    (is (= [:no :no :no :yes :no :yes :no :yes :no :yes] (all le-small v)))
    (is (= [:no :no :no :yes :no :yes :no :no :no :no] (all lt-neg v))))
  (is (thrown? Exception (gt-big [nil] 0)))
  (is (thrown? Exception (le-small [nil] 0)))
  (is (thrown? Exception (gt-big ["a"] 0))))

;; the fused `some` of unit 5's sink-only row, K past the raw range: nothing an element
(defn- p-some [v] (some #(when (> % 100000) %) (map inc v)))
(defn- p-some-hit [v] (some #(when (>= % 3000) %) (map inc v)))
(defn- allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(def ^:private v1 (vec (range 2000)))
(def ^:private v2 (vec (range 4000)))

(deftest a-literal-past-the-raw-range-builds-nothing-an-element
  (p-some v1)
  (let [[r1 a1] (allocs #(p-some v1)) [r2 a2] (allocs #(p-some v2))]
    (is (nil? r1))
    (is (nil? r2))
    (is (= a1 a2) (str "allocations at 2,000: " a1 ", at 4,000: " a2)))
  (is (= 3000 (p-some-hit v2)))
  (is (nil? (p-some-hit v1))))
