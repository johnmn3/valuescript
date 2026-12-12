;; gaps: TS-U5.4
;; JVM RE-CHECK BEFORE GREEN. Operator, 2026-12-11, verbatim: "The expected values came from Babashka, not the JVM.
;; Clojure on the JVM is the reference, so they re-check those rows with the JVM before the tests move to green."
;; This file runs as it is on JVM Clojure (no-fuse the identity there; the command is the phase 0 receipt's §7).
;; Run so once on this branch: Clojure 1.12.0 on Java 21.0.13.1, 2026-12-11 7:47 PM ET, 39 assertions, 0 failures.
(ns u5-take-count-test
  "Unit 5, legality (docs/type-system/U5-fused-pipelines.md §2.5 rule 1, §8): a `take` TRANSDUCER whose count is 0 or
   less. Clojure's `(take n)` reads one element whatever n is: it passes nothing on and stops at the first element
   that reaches it, so every stage in front of it has run on that element. The lazy `(take n coll)` reads nothing.
   The fused loop tested its take counter before it read, the lazy reading, in both. Each site here answers
   [its value, how often the stage in front of the take ran]; every expected value is JVM Clojure 1.12.0's (the
   header's run; Babashka 1.13.231 printed the same), and each site is also held against its `no-fuse` twin. Red today (shipped pair of main 118cc688a): a fused transduce, into
   or eduction with such a take answers 0 calls where Clojure answers 1."
  (:require [clojure.test :refer [deftest is testing]]))

;; the sites sit in top-level defns: the walk enters a defn's body, never a deftest's or an is's. sNN is the site, tNN
;; the same form under no-fuse.
(defn- s01 [v] (let [c (atom 0)] [(transduce (comp (map (fn [x] (swap! c inc) x)) (take 0)) + 0 v) @c]))
(defn- t01 [v] (let [c (atom 0)] (no-fuse [(transduce (comp (map (fn [x] (swap! c inc) x)) (take 0)) + 0 v) @c])))
(defn- s02 [n v] (let [c (atom 0)] [(transduce (comp (map (fn [x] (swap! c inc) x)) (take n)) + 0 v) @c]))
(defn- t02 [n v] (let [c (atom 0)] (no-fuse [(transduce (comp (map (fn [x] (swap! c inc) x)) (take n)) + 0 v) @c])))
(defn- s03 [n v] (let [c (atom 0)] [(into [] (comp (map (fn [x] (swap! c inc) x)) (take n)) v) @c]))
(defn- t03 [n v] (let [c (atom 0)] (no-fuse [(into [] (comp (map (fn [x] (swap! c inc) x)) (take n)) v) @c])))
(defn- s04 [n v] (let [c (atom 0)] [(transduce (comp (filter (fn [x] (swap! c inc) (odd? x))) (take n)) + 0 v) @c]))
(defn- t04 [n v] (let [c (atom 0)] (no-fuse [(transduce (comp (filter (fn [x] (swap! c inc) (odd? x))) (take n)) + 0 v) @c])))
(defn- s05 [n v] (let [c (atom 0)] [(reduce + 0 (eduction (map (fn [x] (swap! c inc) x)) (take n) v)) @c]))
(defn- t05 [n v] (let [c (atom 0)] (no-fuse [(reduce + 0 (eduction (map (fn [x] (swap! c inc) x)) (take n) v)) @c])))
(defn- s06 [n] (let [c (atom 0)] [(transduce (comp (map (fn [x] (swap! c inc) x)) (take n)) + 0 (range 10)) @c]))
(defn- t06 [n] (let [c (atom 0)] (no-fuse [(transduce (comp (map (fn [x] (swap! c inc) x)) (take n)) + 0 (range 10)) @c])))
(defn- s07 [n] (let [c (atom 0)] [(transduce (comp (map (fn [x] (swap! c inc) x)) (take n)) + 0 (iterate inc 0)) @c]))
(defn- t07 [n] (let [c (atom 0)] (no-fuse [(transduce (comp (map (fn [x] (swap! c inc) x)) (take n)) + 0 (iterate inc 0)) @c])))
(defn- s08 [n v] (let [c (atom 0)] [(transduce (comp (map (fn [x] (swap! c inc) x)) (take (- n 1))) + 0 v) @c]))   ;; the count a call
(defn- t08 [n v] (let [c (atom 0)] (no-fuse [(transduce (comp (map (fn [x] (swap! c inc) x)) (take (- n 1))) + 0 v) @c])))
(defn- s09 [n v] (let [c (atom 0)] [(transduce (comp (take 2) (map (fn [x] (swap! c inc) x)) (take n)) + 0 v) @c]))
(defn- t09 [n v] (let [c (atom 0)] (no-fuse [(transduce (comp (take 2) (map (fn [x] (swap! c inc) x)) (take n)) + 0 v) @c])))
(defn- s10 [n v] (let [c (atom 0)] [(transduce (comp (take n) (map (fn [x] (swap! c inc) x))) + 0 v) @c]))        ;; the take in front
(defn- t10 [n v] (let [c (atom 0)] (no-fuse [(transduce (comp (take n) (map (fn [x] (swap! c inc) x))) + 0 v) @c])))
(defn- s11 [n v] (let [c (atom 0)] [(transduce (comp (map (fn [x] (swap! c inc) x)) (take n)) + v) @c]))            ;; no INIT
(defn- t11 [n v] (let [c (atom 0)] (no-fuse [(transduce (comp (map (fn [x] (swap! c inc) x)) (take n)) + v) @c])))
(defn- s12 [v] (let [c (atom 0)] [(reduce + 0 (eduction (map (fn [x] (swap! c inc) x)) (take 0) v)) @c]))
(defn- t12 [v] (let [c (atom 0)] (no-fuse [(reduce + 0 (eduction (map (fn [x] (swap! c inc) x)) (take 0) v)) @c])))
;; the lazy take: nothing is read for a count that is not positive (a pure stage: the chain is a site)
(defn- s20 [n v] (reduce + 0 (take n (map inc v))))
(defn- t20 [n v] (no-fuse (reduce + 0 (take n (map inc v)))))

(deftest a-take-transducer-reads-one-element-whatever-its-count
  (let [v [1 2 3]]
    (testing "a literal 0 behind a stage"
      (is (= [0 1] (t01 v) (s01 v)))
      (is (= [0 1] (t12 v) (s12 v))))
    (testing "a bound count behind a stage: transduce, into, a reduced eduction, the three-argument transduce"
      (doseq [[n want] [[0 [0 1]] [-1 [0 1]] [1 [1 1]] [2 [3 2]] [5 [6 3]]]]
        (is (= want (t02 n v) (s02 n v)) (str "transduce, n = " n))
        (is (= want (t05 n v) (s05 n v)) (str "eduction, n = " n))
        (is (= want (t11 n v) (s11 n v)) (str "transduce without INIT, n = " n)))
      (doseq [[n want] [[0 [[] 1]] [-1 [[] 1]] [2 [[1 2] 2]]]]
        (is (= want (t03 n v) (s03 n v)) (str "into, n = " n))))
    (testing "the elements a filter drops in front of the take are read until one reaches it"
      (is (= [0 3] (t04 0 [2 4 5 7]) (s04 0 [2 4 5 7])))
      (is (= [5 3] (t04 1 [2 4 5 7]) (s04 1 [2 4 5 7])))
      (is (= [0 2] (t04 0 [2 4]) (s04 0 [2 4]))))
    (testing "a written range and a written iterate as the source"
      (doseq [[n want] [[0 [0 1]] [-2 [0 1]] [2 [1 2]]]]
        (is (= want (t06 n) (s06 n)) (str "range, n = " n))
        (is (= want (t07 n) (s07 n)) (str "iterate, n = " n))))
    (testing "the count a call form: evaluated once, in place"
      (is (= [0 1] (t08 1 v) (s08 1 v)))
      (is (= [3 2] (t08 3 v) (s08 3 v))))
    (testing "two takes: only the one behind a stage reads an element for nothing"
      (is (= [0 1] (t09 0 v) (s09 0 v)))
      (is (= [3 2] (t09 5 v) (s09 5 v))))
    (testing "an empty source: nothing reaches the take"
      (is (= [0 0] (t02 0 []) (s02 0 []))))))

(deftest a-take-in-front-and-a-lazy-take-read-nothing
  (let [v [1 2 3]]
    (is (= [0 0] (t10 0 v) (s10 0 v)))
    (is (= [3 2] (t10 2 v) (s10 2 v)))
    (is (= 0 (t20 0 v) (s20 0 v)))
    (is (= 0 (t20 -1 v) (s20 -1 v)))
    (is (= 5 (t20 2 v) (s20 2 v)))))
