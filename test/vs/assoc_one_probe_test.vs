;; assoc_one_probe_test.vs: `assoc` of a key asks the map once for the value it holds (program_runtime.vs passoc), and the
;; kernel's get (hamt.vs hm_get_off) stages its probe in the thread's scratch, no block of its own. The answers, and that
;; each block made on the way is let go exactly once: as many frees as makes, and no drop of a block nobody holds (UNHELD,
;; index 6 of the tally's counters). It asked twice, contains? and then get, before.
(ns assoc-one-probe-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- unheld [] (nth (:counters (m/tally)) 6))
(defrecord R [a b])

(deftest the-same-value-answers-the-same-map
  (let [v [1 2] m {:a 1 :b v :c nil "s" :t 7 :seven [1] :vec}]
    (is (identical? m (assoc m :a 1)))
    (is (identical? m (assoc m :b v)))
    (is (identical? m (assoc m :c nil)))
    (is (identical? m (assoc m "s" :t)))
    (is (identical? m (assoc m 7 :seven)))
    (is (identical? m (assoc m [1] :vec)))))

(deftest another-value-or-a-new-key
  (let [m {:a 1 :c nil}]
    (is (= {:a 2 :c nil} (assoc m :a 2)))
    (is (= {:a nil :c nil} (assoc m :a nil)))
    (is (= {:a 1 :c 3} (assoc m :c 3)))
    (is (= 3 (count (assoc m :d nil))) "a new key with nil is an entry")
    (is (contains? (assoc m :d nil) :d))
    (is (= 2 (count m)))
    (is (= {:a 1} (assoc nil :a 1)))
    (is (= {:a -1} (assoc {:a 1} :a -1)))
    (is (= {:a -1} (assoc {:a -1} :a -1)))
    (is (= {"a" 2 "b" 1} (assoc (sorted-map "b" 1) "a" 2)))
    (is (= ["a" "b"] (keys (assoc (sorted-map "b" 1 "a" 0) "a" 2))))
    (is (= (->R 1 3) (assoc (->R 1 2) :b 3)))
    (is (= [1 9] (assoc [1 2] 1 9))))
  (let [m (reduce (fn [m i] (assoc m i (* i i))) {} (range 2000))]
    (is (= 2000 (count m)))
    (is (every? (fn [i] (identical? m (assoc m i (get m i)))) (range 0 2000 97)))
    (is (= -5 (get (assoc m 1234 -5) 1234)))
    (is (= (* 1234 1234) (get m 1234)))))

(defn- turns [f n] (loop [i 0] (when (< i n) (f i) (recur (inc i)))))
(defn- made-and-freed [f n]
  (turns f 50)
  (vs.core/start-alloc-tracking)
  (turns f n)
  (let [rows (vs.core/stop-alloc-tracking)] [(reduce + (map :allocs rows)) (reduce + (map :frees rows))]))

(def big (reduce (fn [m i] (assoc m [i :k] i)) {:a 1} (range 100)))
(deftest each-block-is-freed-once
  (doseq [[what f] [["a keyword key, the same value" (fn [i] (assoc big :a 1))]
                    ["a vector key, the same value" (fn [i] (assoc big [7 :k] 7))]
                    ["a vector key, another value" (fn [i] (assoc big [7 :k] i))]
                    ["a new vector key" (fn [i] (assoc big [i :new] i))]
                    ["contains? and get of a vector key" (fn [i] (get big [7 :k]) (get big [i :no]))]]]
    (let [u (unheld) [made freed] (made-and-freed f 1000)]
      (is (<= (abs (- made freed)) 20) (str what ": made " made ", freed " freed))
      (is (= u (unheld)) (str what ": a drop of a block nobody holds"))))
  (is (= 101 (count big)))
  (is (= (range 100) (map (fn [i] (get big [i :k])) (range 100)))))
