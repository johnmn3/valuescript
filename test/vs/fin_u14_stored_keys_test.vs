(ns fin-u14-stored-keys-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 14 — a map or set answers the key it STORES, not the probe (program-runtime rt-stored-key, the
;; set conj keeping its member; core.vs find). Every expectation is JVM Clojure 1.12.0's, read on the work's box.
;; Before (MEASURED on the UP1 final collation's builder, 570ba338): find's entry carried the probe key and conj of an
;; equal member replaced the stored one.

(deftest fu14-find-answers-the-stored-key
  (is (= {:a 1} (meta (key (find (assoc {} ^{:a 1} [1 2] :v) [1 2])))))
  (is (= {:a 1} (meta (key (find (into (assoc {} ^{:a 1} [1 2] :v) (map (fn [i] [[i i i] i]) (range 40))) [1 2])))))
  (is (= {:a 1} (meta (key (find (sorted-map ^{:a 1} [1 2] :v) [1 2])))))
  (is (= {:a 1} (meta (key (find (assoc (assoc (assoc {} ^{:a 1} [324 794] :v1) [681 114] :v2) ^{:a 2} [324 794] :v3) [324 794])))))
  (is (= :v3 (val (find (assoc (assoc {} ^{:a 1} [5 6] :v1) ^{:a 2} [5 6] :v3) [5 6])))))

(deftest fu14-a-set-keeps-its-member
  (is (= {:a 1} (meta (get (conj #{^{:a 1} [1 2]} ^{:a 2} [1 2]) [1 2]))))
  (is (= {:a 1} (meta (first (conj #{^{:a 1} [1 2]} ^{:a 2} [1 2])))))
  (let [s #{1 2}] (is (identical? s (conj s 1)))))

(deftest fu14-fn-keys-read-back
  (let [f (fn []) g (fn []) m {f 1 g 2}]
    (is (= [1 2 :missing] [(get m f) (m g) (get m (fn []) :missing)]))
    (is (= 1 (val (find m f))))))
