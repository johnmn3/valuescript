;; view_door_test.vs — perf-C (2026-12-01): THE VIEW THROUGH A LET AND ACROSS A CALL (program_runtime.vs dvw_*: THE DROP,
;; THE RECORD, THE RENAME; docs/wave8-perf/U4-RECORD-SPEC.md §6). A value made in one stage and read in the next is not
;; built: a let-bound literal read by key (the analyzer's drop of it is no escape), a record made by a small defn (the
;; view reads through its constructor once THE INLINER copied it, under the inliner's argument wrappers too), and a let
;; that only renames the value (what a fn-literal stage of a fused loop is, and what {:keys […]} destructuring binds). Every expected value is Clojure's; the allocation pins hold the point of the unit.
;; MEASURED before (pair d48f0cabdb9e5bf0, one thread, bench/perfc/runs-2026-12-01/door-gates.txt):
;; (let [r {:a i :b 2}] (+ acc (get r :a))) 8,543 ns and 15.9 allocations; (:a (mk i)) 13,011 ns and 21.0;
;; (transduce (comp (map mk) (map :a)) + 0 (range n)) 15,178 ns and 21.0 an element, (map inc) (map inc) 4.3 ns and none.
(ns view-door-test
  (:require [clojure.test :refer [deftest is testing]]))

(defrecord R [a b])
(def log (atom []))
(defn note! [x] (swap! log conj x) x)
(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))
(defn mk [i] (R. i 2))
(defn mk2 [i] (mk (inc i)))
(defn mkn [i] (R. (note! i) (note! (inc i))))
(defn mkm [i] {:a i :b 2})
(defn mkv [i] [i 2])
(def kept (mk 5))

;; each shape a def root, as THE INLINER requires (it inlines calls in a def root, outside nested fns)
(defn let-map [i] (let [r {:a i :b 2}] (+ (get r :a) (:b r))))
(defn let-map-reads [i] (let [r {:a i :b 2}] [(:a r) (:c r) (:c r 9) (get r :b) (get r :zz :none) (count r)]))
(defn let-vec-reads [i] (let [r [i 2]] [(nth r 0) (nth r 1) (count r) (nth r 5 :none)]))
(defn let-rebound [i] (let [r {:a i :b 2} r {:a 7 :b i}] (:a r)))
(defn let-rebound-2 [i] (let [r {:a i} q r r {:a 9}] [(:a q) (:a r)]))
(defn let-escapes [i] (let [r {:a i :b 2}] [(:a r) r]))
(defn let-order [] (let [r {:a (note! 1) :b (note! 2)}] [(:b r) (:b r)]))
(defn rec-reads [i] [(:a (mk i)) (:b (mk i)) (:c (mk i)) (:c (mk i) 9) (get (mk i) :zz 9) (count (mk i))])
(defn rec-let [i] (let [r (mk i)] [(:a r) (:b r) (get r :a) (count r)]))
(defn rec-deep [i] (:a (mk2 i)))
(defn rec-order [i] (:b (mkn i)))
(defn rec-type-key [i] (:vs-type (mk i)))
(defn rec-escapes [i] (let [r (mk i)] [(:a r) r]))
(defn rec-wrapped [i] [(:a (mk (inc i))) (:b (mk (* 2 i))) (count (mk (inc i))) (:a (mkm (inc i)))])
(defn rec-wrapped-order [i] (:b (mkn (note! i))))
(defn keys-map [i] (let [{:keys [a b]} {:a i :b 2}] (+ a b)))
(defn keys-rec [i] (let [{:keys [a b]} (mk i)] (+ a b)))
(defn keys-or [i] (let [{:keys [a c] :or {c 9}} (mk i)] [a c]))
(defn keys-as [i] (let [{:keys [a] :as m} (mk i)] [a m]))
(defn keys-seq [i] (let [{:keys [a b]} (list :a i :b 2)] (+ a b)))
(defn keys-named [i] (let [{x :a y :b} (mk i)] [x y]))
(defn ren-1 [i] (let [r (mk i)] (let [q r] (:a q))))
(defn ren-2 [i] (let [r (mk i)] (let [q r] [(:a q) (:b r)])))
(defn ren-escapes [i] (let [r (mk i)] (let [q r] [(:a q) q])))
(defn ren-rebound [i] (let [r (mk i)] (let [q r q (mk (inc i))] (:a q))))
(defn ren-chain [i] (let [r (mk i)] (let [q r] (let [p q] [(:a p) (:b q) (count r)]))))
(defn ren-map [i] (let [r {:a i :b 2}] (let [q r] (+ (:a q) (:b q)))))
(defn xf-defn [n] (transduce (comp (map mk) (map :a)) + 0 (range n)))
(defn xf-fns [n] (transduce (comp (map (fn [i] (R. i 2))) (map (fn [r] (:a r)))) + 0 (range n)))
(defn xf-filter [n] (transduce (comp (map mk) (filter (fn [r] (odd? (:a r)))) (map (fn [r] (+ (:a r) (:b r))))) + 0 (range n)))
(defn xf-keep [n] (transduce (comp (map mk) (keep (fn [r] (when (even? (:a r)) (:a r))))) + 0 (range n)))
(defn xf-map [n] (transduce (comp (map mkm) (map :a)) + 0 (range n)))
(defn xf-conj [n] (transduce (map mk) conj [] (range n)))
(defn xf-keys [n] (transduce (comp (map mk) (map (fn [{:keys [a b]}] (+ a b)))) + 0 (range n)))
(defn red-seq [n] (reduce + 0 (map :a (map mk (range n)))))
(defn red-fn [n] (reduce (fn [acc r] (+ acc (:a r))) 0 (map mk (range n))))

(deftest a-let-bound-literal-read-by-key
  (is (= 7 (let-map 5)))
  (is (= [5 nil 9 2 :none 2] (let-map-reads 5)))
  (is (= [5 2 2 :none] (let-vec-reads 5)))
  (is (= 7 (let-rebound 5)))
  (is (= [5 9] (let-rebound-2 5)))
  (is (= [5 {:a 5 :b 2}] (let-escapes 5)))
  (is (= [[2 2] [1 2]] (do (reset! log []) (let [x (let-order)] [x @log])))))

(deftest a-record-made-by-a-small-defn
  (is (= [5 2 nil 9 9 2] (rec-reads 5)))
  (is (= [5 2 5 2] (rec-let 5)))
  (is (= 6 (rec-deep 5)))
  (is (= [2 [1 2]] (do (reset! log []) (let [x (rec-order 1)] [x @log]))))
  (testing "the answer is the built record's, whatever it is"
    (is (= (:vs-type kept) (rec-type-key 5)))
    (is (= (count kept) (count (mk 5)))))
  (testing "under the inliner's argument wrappers: an argument that is a call"
    (is (= [6 2 2 6] (rec-wrapped 5)))
    (is (= [2 [1 1 2]] (do (reset! log []) (let [x (rec-wrapped-order 1)] [x @log])))))
  (testing "a record something else still names is built, and is the record"
    (is (= [5 (R. 5 2)] (rec-escapes 5)))
    (is (instance? R (nth (rec-escapes 5) 1)))
    (is (= kept (mk 5)))))

(deftest a-let-that-only-renames
  (is (= 5 (ren-1 5)))
  (is (= [5 2] (ren-2 5)))
  (is (= [5 (R. 5 2)] (ren-escapes 5)))
  (is (= 6 (ren-rebound 5)))
  (is (= [5 2 2] (ren-chain 5)))
  (is (= 7 (ren-map 5))))

(deftest map-destructuring-is-a-rename
  (is (= 7 (keys-map 5)))
  (is (= 7 (keys-rec 5)))
  (is (= [5 9] (keys-or 5)))
  (is (= [5 (R. 5 2)] (keys-as 5)))
  (is (= 7 (keys-seq 5)))
  (is (= [5 2] (keys-named 5))))

(deftest stages-of-a-fused-run
  (is (= 45 (xf-defn 10)))
  (is (= 45 (xf-fns 10)))
  (is (= 35 (xf-filter 10)))
  (is (= 20 (xf-keep 10)))
  (is (= 45 (xf-map 10)))
  (is (= 65 (xf-keys 10)))
  (is (= [(R. 0 2) (R. 1 2)] (xf-conj 2)))
  (is (= 45 (red-seq 10)))
  (is (= 45 (red-fn 10)))
  (is (= [0 1 2] (mapv :a (map mk (range 3)))))
  (is (= [(R. 0 2) (R. 1 2) (R. 2 2)] (into [] (map mk) (range 3)))))

(defn sum-let [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r {:a i :b 2}] (+ acc (+ (:a r) (:b r))))) acc)))
(defn sum-vec [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r [i 2]] (+ acc (+ (nth r 0) (nth r 1))))) acc)))
(defn sum-mk [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a (mk i)))) acc)))
(defn sum-mk-let [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r (mk i)] (+ acc (+ (:a r) (:b r))))) acc)))
(defn sum-xf-fns [n]
  (transduce (comp (map (fn [i] (R. i 2))) (filter (fn [r] (even? (:b r)))) (map (fn [r] (:a r)))) + 0 (range n)))
(defn sum-wrapped [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a (mk (inc i))))) acc)))
(defn sum-keys [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [{:keys [a b]} (mk i)] (+ acc (+ a b)))) acc)))
(defn keep-mk [n] (loop [i 0 k nil] (if (< i n) (recur (inc i) (mk i)) k)))

(deftest nothing-is-built-between-stages
  (let [n 1000
        [r1 a1] (allocs #(sum-let n))
        [r2 a2] (allocs #(sum-vec n))
        [r3 a3] (allocs #(sum-mk n))
        [r4 a4] (allocs #(sum-mk-let n))
        [r5 a5] (allocs #(xf-defn n))
        [r6 a6] (allocs #(sum-xf-fns n))
        [r7 a7] (allocs #(keep-mk n))
        [r8 a8] (allocs #(sum-wrapped n))
        [r9 a9] (allocs #(sum-keys n))
        [r10 a10] (allocs #(xf-keys n))]
    (is (= [501500 501500 499500 501500 499500 499500] [r1 r2 r3 r4 r5 r6]))
    (is (= [500500 501500 501500] [r8 r9 r10]))
    (is (= (R. 999 2) r7))
    (is (< a1 100) (str "a let-bound map read by key, 1,000 times: " a1 " allocations"))
    (is (< a2 100) (str "a let-bound vector read by index, 1,000 times: " a2 " allocations"))
    (is (< a3 100) (str "(:a (mk i)), 1,000 times: " a3 " allocations"))
    (is (< a4 100) (str "(let [r (mk i)] (+ (:a r) (:b r))), 1,000 times: " a4 " allocations"))
    (is (< a5 100) (str "transduce (map mk) (map :a), 1,000 elements: " a5 " allocations"))
    (is (< a6 100) (str "transduce over three fn-literal stages, 1,000 elements: " a6 " allocations"))
    (is (< a8 100) (str "(:a (mk (inc i))), the argument a call, 1,000 times: " a8 " allocations"))
    (is (< a9 100) (str "(let [{:keys [a b]} (mk i)] (+ a b)), 1,000 times: " a9 " allocations"))
    (is (< a10 100) (str "transduce (map mk) (map (fn [{:keys [a b]}] …)), 1,000 elements: " a10 " allocations"))
    (is (> a7 n) (str "a record that leaves the loop is built each pass: " a7 " allocations"))))
