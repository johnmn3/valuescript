;; vector_door_test.vs — wave-8 P2 / U5(a) (2026-11-30): THE VECTOR DOOR in F1's indexed arm (macros.vs -f1-arm2, THE LONG LOOP).
;; A reduce of a numeric reducer over a kernel vector reads each element from its leaf's bytes — the leaf found once per 32 elements,
;; every slot checked by eve_slot_resolve's local case — and anything else (another element type, a subvec, a refused slot) takes
;; (nth s i) with the same answer. MEASURED before (shipped pair f7a16406): a reduce over a 1,000-long vector 2,549-3,355 ns an
;; element; the hand shape with every slot checked 23.1-23.7 (bench/perfc/runs-2026-11-30/p2-door-hand3-checked-shipped.txt).
;; Pinned as allocation counts and answers; every answer is JVM Clojure 1.12's. No Java interop (a bare probe pair does not resolve
;; the Java shims). The sites sit in top-level defns: F1 walks a defn's body, never a deftest's.
(ns vector-door-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn sum [v] (reduce + 0 v))
(defn sum-inc [v] (reduce + 0 (map inc v)))
(defn sum2 [v] (reduce + v))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(deftest a-vector-of-longs-reads-by-its-leaves
  (let [v (vec (range 1000))]
    (let [[r n] (allocs (fn [] (sum v)))] (is (= 499500 r)) (is (< n 50)))
    (let [[r n] (allocs (fn [] (sum-inc v)))] (is (= 500500 r)) (is (< n 50))))
  (testing "longer than one leaf, than 32 x 32 (shift 10), than 32 x 32 x 32 (shift 15)"
    (is (= 4950 (sum (vec (range 100)))))
    (let [v (vec (range 2000)) [r n] (allocs (fn [] (sum v)))] (is (= 1999000 r)) (is (< n 50)))
    (let [v (vec (range 40000)) [r n] (allocs (fn [] (sum v)))] (is (= 799980000 r)) (is (< n 50)))
    (is (= 800020000 (sum-inc (vec (range 40000))))))
  (testing "empty, one, the two-arity reduce"
    (is (= 0 (sum [])))
    (is (= 7 (sum [7])))
    (is (= 499500 (sum2 (vec (range 1000)))))))

(deftest anything-else-takes-the-ordinary-path
  (testing "a subvec"
    (is (= 1124205 (sum (subvec (vec (range 2000)) 10 1500)))))
  (testing "Longs past i32, a Double in the middle"
    (is (= 135000000000 (sum (vec (map (fn [x] (* x 3000000000)) (range 10))))))
    (is (= 46.5 (sum (conj (vec (range 10)) 1.5))))
    (is (= 46.5 (sum (vec (concat (range 5) [1.5] (range 5 10)))))))
  (testing "a non-number in the middle is the language's error"
    (is (thrown? Exception (sum (vec (concat (range 5) [:a] (range 5 10))))))
    (is (thrown? Exception (sum-inc (vec (concat (range 5) [nil] (range 5 10))))))))
