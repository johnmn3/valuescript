(ns veil.rangeset-test
  "Phase 4 gate tests for veil.rangeset." {:vs/lang true}
  (:require [clojure.test :refer [deftest testing is]]
            [veil.changeset :as cs]
            [veil.rangeset :as rs]))

;; Construction

(deftest t-4-01-empty
  (let [r (rs/empty-range-set)]
    (is (rs/range-set-empty? r))
    (is (= 0 (rs/range-set-size r)))))

(deftest t-4-02-single-point
  (let [r (rs/range-set-of [{:from 5 :to 5 :val "cursor"}])]
    (is (= 1 (rs/range-set-size r)))))

(deftest t-4-03-100-ranges
  (let [ranges (loop [i 0 result []]
                 (if (>= i 100)
                   result
                   (recur (inc i) (conj result {:from (* i 10) :to (+ (* i 10) 5) :val (str "r" i)}))))
        r (rs/range-set-of ranges)]
    (is (= 100 (rs/range-set-size r)))))

(deftest t-4-04-overlap-layer
  (let [r (rs/range-set-of [{:from 0 :to 10 :val "a"} {:from 5 :to 15 :val "b"}])]
    (is (some? (:next-layer r)))))

;; Mapping

(deftest t-4-05-map-shift
  (let [r (rs/range-set-of [{:from 5 :to 10 :val "x"}])
        ch (cs/simple-change 20 3 3 "XX")
        mapped (rs/range-set-map r ch)]
    (is (= 1 (rs/range-set-size mapped)))))

(deftest t-4-06-map-empty
  (let [r (rs/empty-range-set)
        ch (cs/simple-change 10 5 5 "X")]
    (is (rs/range-set-empty? (rs/range-set-map r ch)))))

(deftest t-4-07-map-preserves-count
  (let [r (rs/range-set-of [{:from 0 :to 3 :val "a"} {:from 15 :to 20 :val "b"}])
        ch (cs/simple-change 30 7 7 "X")
        mapped (rs/range-set-map r ch)]
    (is (= 2 (rs/range-set-size mapped)))))

;; Spans

(deftest t-4-08-spans-all
  (let [r (rs/range-set-of [{:from 0 :to 5 :val "a"} {:from 10 :to 15 :val "b"}])
        spans (atom [])]
    (rs/range-set-spans r 0 20 (fn [f t v] (swap! spans conj v)))
    (is (= 2 (count @spans)))))

(deftest t-4-09-spans-viewport
  (let [r (rs/range-set-of [{:from 0 :to 5 :val "a"} {:from 10 :to 15 :val "b"} {:from 20 :to 25 :val "c"}])
        spans (atom [])]
    (rs/range-set-spans r 8 18 (fn [f t v] (swap! spans conj v)))
    (is (= 1 (count @spans)))))

(deftest t-4-10-spans-layers
  (let [r (rs/range-set-of [{:from 0 :to 10 :val "a"} {:from 5 :to 15 :val "b"}])
        spans (atom [])]
    (rs/range-set-spans r 0 20 (fn [f t v] (swap! spans conj v)))
    (is (= 2 (count @spans)))))

(deftest t-4-11-spans-empty
  (let [spans (atom [])]
    (rs/range-set-spans (rs/empty-range-set) 0 100 (fn [f t v] (swap! spans conj v)))
    (is (= 0 (count @spans)))))

;; Edge cases

(deftest t-4-12-large
  (let [ranges (loop [i 0 result []]
                 (if (>= i 1000)
                   result
                   (recur (inc i) (conj result {:from (* i 5) :to (+ (* i 5) 3) :val (str i)}))))
        r (rs/range-set-of ranges)]
    (is (= 1000 (rs/range-set-size r)))))

(deftest t-4-13-boundary
  (let [r (rs/range-set-of [{:from 0 :to 0 :val "start"} {:from 100 :to 100 :val "end"}])]
    (is (= 2 (rs/range-set-size r)))))

;; Builder (pure functional — atom builder has swap! issues with Eve atoms)

(deftest t-4-14-of-basic
  (let [r (rs/range-set-of [{:from 0 :to 5 :val "a"} {:from 10 :to 15 :val "b"}])]
    (is (= 2 (rs/range-set-size r)))))

(deftest t-4-15-of-overlap
  (let [r (rs/range-set-of [{:from 0 :to 10 :val "a"} {:from 5 :to 15 :val "b"}])]
    (is (some? (:next-layer r)))))

;; Comparison

(deftest t-4-16-eq-identical
  (let [a (rs/range-set-of [{:from 0 :to 5 :val "x"} {:from 10 :to 15 :val "y"}])
        b (rs/range-set-of [{:from 0 :to 5 :val "x"} {:from 10 :to 15 :val "y"}])]
    (is (rs/range-set-eq? a b))))

(deftest t-4-17-eq-added
  (let [a (rs/range-set-of [{:from 0 :to 5 :val "x"}])
        b (rs/range-set-of [{:from 0 :to 5 :val "x"} {:from 10 :to 15 :val "y"}])]
    (is (not (rs/range-set-eq? a b)))))

(deftest t-4-18-eq-removed
  (let [a (rs/range-set-of [{:from 0 :to 5 :val "x"} {:from 10 :to 15 :val "y"}])
        b (rs/range-set-of [{:from 0 :to 5 :val "x"}])]
    (is (not (rs/range-set-eq? a b)))))

(deftest t-4-19-compare-detects-change
  (let [old-rs (rs/range-set-of [{:from 0 :to 5 :val "x"}])
        new-rs (rs/range-set-of [{:from 0 :to 5 :val "x"} {:from 10 :to 15 :val "y"}])
        changes (cs/empty-changeset 20)
        called (atom 0)]
    (rs/range-set-compare old-rs new-rs changes
      (fn [f t ov nv] (swap! called (fn [n] (+ n 1)))))
    (is (pos? (swap! called (fn [n] n))) "observer should be called")))

(deftest t-4-20-map-deletion-removes
  (let [r (rs/range-set-of [{:from 5 :to 10 :val "mark"}])
        ch (cs/simple-change 20 3 12 "")
        mapped (rs/range-set-map r ch)]
    (is (= 0 (rs/range-set-size mapped)) "deletion covering range should remove it")))
