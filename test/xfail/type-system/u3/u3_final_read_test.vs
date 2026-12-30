;; vs-test-timeout: 300
;; gaps: TS-U3.5
(ns ts-u3-final-read-test
  "Unit 3, THE OWNED CELL's rule (c) (docs/type-system/U3-effects-ownership.md §3 step 8): the let's own final read.
   A let whose state is a map of cells and whose LAST body form is exactly `@(:k F)` keeps k an owned key: the cell
   holds a transient while the let runs and the final read seals it, `(persistent! @(:k F))` (analyzer.vs eo-oc-let's
   fk). Before the rule a key read whole kept its cell, so the commonest shape — build in a cell, answer the
   collection — took no in-place path. NEGATIVE: a whole read that is not the last form, or sits inside a larger last
   form, keeps its cell, and every shape answers Clojure's. Written 2026-12-18 with the rule, NOT BUILT, NOT TESTED:
   it lives here until a pair with the rule runs it (test/xfail/type-system/README.md)."
  (:require [clojure.test :refer [deftest is testing]]))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(defn- emit [F x] (vswap! (:code F) conj x))

;; ── the final read: the let's last form is the whole read
(defn q-final [n] (let [F {:code (volatile! [])}] (dotimes [i n] (emit F i)) @(:code F)))
(defn q-final-direct [n] (let [F {:code (volatile! [])}] (dotimes [i n] (vswap! (:code F) conj i)) @(:code F)))
(defn q-final-map [n] (let [F {:seen (volatile! {})}] (dotimes [i n] (vswap! (:seen F) assoc i (* i i))) @(:seen F)))
(defn q-final-set [n] (let [F {:seen (volatile! #{})}] (dotimes [i n] (vswap! (:seen F) conj (mod i 7))) @(:seen F)))

;; ── the captured twin: the state is observable, so its cell keeps its collection
(defn r-final [n] (let [F {:code (volatile! [])} g (fn [] F)] (dotimes [i n] (emit F i)) [@(:code F) (some? (g))]))

;; ── NEGATIVE: a whole read that is not the let's last form, or is inside a larger one
(defn q-read-then-write [n]
  (let [F {:code (volatile! [])}]
    (dotimes [i n] (emit F i))
    (let [v @(:code F)] (emit F -1) [v @(:code F)])))
(defn q-two-reads [n] (let [F {:code (volatile! [])}] (dotimes [i n] (emit F i)) [@(:code F) (count @(:code F))]))
(defn- whole [F] @(:code F))
(defn q-helper-reads-whole [n] (let [F {:code (volatile! [])}] (dotimes [i n] (emit F i)) (emit F (count (whole F))) @(:code F)))

(deftest the-final-read-answers-clojures
  (doseq [n [0 1 2 3 10 33 1000]]
    (testing n
      (is (= (vec (range n)) (q-final n)))
      (is (= (vec (range n)) (q-final-direct n)))
      (is (= (into {} (map (fn [i] [i (* i i)]) (range n))) (q-final-map n)))
      (is (= (set (map (fn [i] (mod i 7)) (range n))) (q-final-set n)))
      (is (= [(vec (range n)) true] (r-final n)))))
  (is (vector? (q-final 3)))
  (is (map? (q-final-map 3)))
  (is (set? (q-final-set 3))))

(deftest the-final-read-is-sealed
  (let [v (q-final 3)
        w (conj v 9)]
    (is (= [0 1 2] v) "a later conj leaves the answer as it was")
    (is (= [0 1 2 9] w)))
  (let [m (q-final-map 3)
        m2 (assoc m 7 7)]
    (is (= {0 0 1 1 2 4} m))
    (is (= {0 0 1 1 2 4 7 7} m2))))

(deftest a-whole-read-elsewhere-answers-clojures
  (is (= [[0 1 2] [0 1 2 -1]] (q-read-then-write 3)) "the first read is unchanged by the write after it")
  (is (= [[0 1 2] 3] (q-two-reads 3)))
  (is (= [0 1 2 3] (q-helper-reads-whole 3))))

;; the relative pin: the final-read shape against its captured twin, the same steps (u3_cell_map_test's form)
(deftest the-final-read-builds-in-place
  (let [[r1 n1] (allocs #(q-final 10000))
        [r2 n2] (allocs #(r-final 10000))]
    (is (= r1 (first r2)))
    (is (< (* 2 n1) n2) (str "q-final 10000 allocs " n1 ", captured " n2))))
