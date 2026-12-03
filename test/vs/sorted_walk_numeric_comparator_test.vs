;; sorted_walk_numeric_comparator_test.vs — a sorted collection whose comparator cannot take a keyword walks.
;;
;; core.vs's prog-h-jview (THE CLOJURE VIEW OF A JAVA COLLECTION) asks a map for its :vs-type before seq walks it; in a
;; sorted map or set that lookup is a tree search, so its comparator compared :vs-type with the keys.
;; MEASURED before (2026-12-03, pair cecd698a7bc1997c): every walk of (sorted-map-by > 1 :a 3 :c 2 :b) and of
;; (sorted-set-by > 3 1 2) — seq, first, rest, reduce, into, vec, keys, vals, rseq, subseq, empty? — threw
;; "class clojure.lang.Keyword cannot be cast to class java.lang.Number"; Clojure 1.12.0 answers each as below. Found by
;; eve's test/coop round-trip-semantics: the wasm participant could not write such a map (vs.base.atom's write-map!
;; walks its entries).
;;
;; Run: vs test sorted_walk_numeric_comparator
(ns sorted-walk-numeric-comparator-test
  (:require [clojure.test :refer [deftest is testing]]))

(def m (sorted-map-by > 1 :a 3 :c 2 :b))
(def s (sorted-set-by > 3 1 2))

(deftest a-sorted-map-by-a-numeric-comparator-walks
  (testing "the walks Clojure 1.12.0 answers"
    (is (= [[3 :c] [2 :b] [1 :a]] (vec (seq m))))
    (is (= [3 :c] (first m)))
    (is (= [[2 :b] [1 :a]] (vec (rest m))))
    (is (= 6 (reduce (fn [a [k _]] (+ a k)) 0 m)))
    (is (= {3 :c 2 :b 1 :a} (into {} m)))
    (is (= [3 2 1] (vec (keys m))))
    (is (= [:c :b :a] (vec (vals m))))
    (is (= [[1 :a] [2 :b] [3 :c]] (vec (rseq m))))
    (is (= [[1 :a]] (vec (subseq m > 2))))
    (is (false? (empty? m))))
  (testing "a lookup of a key the comparator takes is unchanged"
    (is (= :b (get m 2)))
    (is (= [[3 :c] [2 :b] [1 :a] ] (vec (assoc m 2 :b))))))

;; the same lookup in the kernel's walk (program_runtime.vs pitems: every row that reads items) and its throwable test
;; (throwablep: ex-message, ex-data), and in vs.interop's class-name-of (instance?, class). MEASURED before (2026-12-03,
;; pair 752a4d890aa451ea, past the prog-h-jview fix): each below threw the same ClassCastException
(deftest a-sorted-collection-is-asked-nothing
  (is (= 3 (count (seq m))))
  (is (true? (map-entry? (first m))))
  (is (nil? (ex-message m)))
  (is (nil? (ex-data m)))
  (is (nil? (ex-message s)))
  (is (nil? (ex-data s)))
  (is (false? (instance? Exception m)))
  (is (false? (instance? Throwable s)))
  (is (= [{3 :c 2 :b 1 :a} "boom"] (try (throw (ex-info "boom" m)) (catch Exception e [(into {} (ex-data e)) (ex-message e)])))))

(deftest a-sorted-set-by-a-numeric-comparator-walks
  (is (= [3 2 1] (vec (seq s))))
  (is (= 3 (first s)))
  (is (= [4 3 2] (vec (map inc s))))
  (is (= 6 (reduce + s)))
  (is (= [1 2 3] (vec (rseq s)))))
