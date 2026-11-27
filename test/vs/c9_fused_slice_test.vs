(ns c9-fused-slice-test
  "C9's split reduce with THE FUSED SLICE (analyzer.vs f6-c9-slice-form, core.vs prog-h-c9-site-s): a checked + / * site's
   slices run F1's fused loop over each slice, the checked step spelled inline; and the emitter arms that keep that loop in
   the rung (jit_wasm.vs THE RUNG-BOUND LET, THE ARM THAT NEVER RETURNS, THE LONG IS AN INT). Every site here has a source
   of 234 elements or more (two slices at the 117-element floor) so a box with two cores or more splits it; every expected
   value is JVM Clojure 1.12.0's for the same form — the split, a deopt and its rerun change how a site runs, never what it
   answers."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- sq-sum [n] (reduce + 0 (map #(mod % 1000003) (filter even? (map #(* % %) (range n))))))
(defn- sq-sum-t [n] (->> (range n) (map #(* % %)) (filter even?) (map #(mod % 1000003)) (reduce + 0)))
(defn- prod [n] (reduce * 1 (map #(if (zero? (mod % 50)) 2 1) (range n))))
(defn- wide [n] (reduce + 0 (map #(if (even? %) 5000000000000000000 -5000000000000000000) (range n))))
(defn- halves [n] (reduce + 0 (map #(/ % 2.0) (range n))))
(defn- kept [n] (reduce + 0 (keep #(when (odd? %) (* 3 %)) (remove #(zero? (mod % 7)) (range n)))))
(defn- two [n] (reduce + (map inc (range n))))
(defn- bl [n] (loop [i 0 acc 0] (if (< i n) (let [y (let [p i] (* p p))] (recur (inc i) (+ acc (let [q y] (mod q 7))))) acc)))
(defn- rf-loop [n] (loop [i 0 acc 0] (if (< i n) (let [a (+ acc i)] (if (reduced? a) (unreduced a) (recur (inc i) a))) acc)))
(defn- fnlit-sum [n] (reduce (fn [a x] (+ a x)) 0 (map inc (range n))))
(defn- fnlit-stop [n] (reduce (fn [a x] (if (> a 100) (reduced a) (+ a x))) 0 (map inc (range n))))
(defn- ck [n k] (reduce + 0 (map #(mod (* % k) 1000003) (range n))))
(defn- cf [n lim] (reduce + 0 (filter #(< % lim) (map inc (range n)))))
(defn- cv [xs k] (reduce + (map #(* % k) xs)))
(defn- guarded-sum [n]
  (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (< i 100000) (+ acc (* i i)) (throw (ex-info "too far" {})))) acc)))

(deftest the-split-answers-the-serial-answer
  (is (= 24935791307 (sq-sum 100000)))
  (is (= 24935791307 (sq-sum-t 100000)))
  (is (= 166167000 (sq-sum 1000)))
  (is (= 644139 (kept 1000)))
  (is (= 500500 (two 1000))))

(deftest the-checked-product
  (is (= 64 (prod 300))))

(deftest a-deopt-reruns-the-written-form
  (testing "an element outside (-2^62, 2^62): the serial sum, exact"
    (is (= 0 (wide 300))))
  (testing "a Double element: the written form's Double sum"
    (is (= 22425.0 (halves 300)))))

(deftest the-rung-arms
  (testing "a let whose bindings are rung values, in a binding's init"
    (is (= 2001 (bl 1000))))
  (testing "(reduced? a) of a rung long folds false; a reducer that answers reduced still stops"
    (is (= 499500 (rf-loop 1000)))
    (is (= 500500 (fnlit-sum 1000)))
    (is (= 105 (fnlit-stop 1000))))
  (testing "an if arm that never returns"
    (is (= 332833500 (guarded-sum 1000)))
    (is (= "too far" (try (guarded-sum 100001) (catch Exception e (ex-message e)))))))

(deftest the-checked-step-reads-a-long-by-its-kind
  (testing "a Long past i32 (a FLOAT64 box, the tower's kind 0) is a Long; a Double, and a Long past the bound, are not"
    (is (vs.core/prog-h-c9-small? 9000000000 62))
    ;; computed at run time, not read: the product is a FLOAT64 box (rt-nkind 0); the literal above, and a product of two
    ;; literals the compiler folds, land in another box (pair d04ecdf4 passed both while MESH7's run-time product failed)
    (is (vs.core/prog-h-c9-small? (* 3000000 (count (range 3000))) 62))
    (is (vs.core/prog-h-c9-small? (- (* 3000000 (count (range 3000)))) 62))
    (is (not (vs.core/prog-h-c9-small? 9000000000000000000 62)))
    (is (not (vs.core/prog-h-c9-small? 3.0 62))))
  (testing "core's checked slice over a range slice and over Longs past i32: the partial, no deopt"
    (is (= [124750] (vs.core/prog-h-c9-slice 1 + nil (first (vs.core/split (range 2000) 500)))))
    (is (= [4995000000000] (vs.core/prog-h-c9-slice 1 + nil (vec (map #(* % 10000000) (range 1000))))))))

(deftest stages-reading-the-frames-locals
  (testing "the slice takes the locals as values; the written form reruns in the frame"
    (is (= 34999650000 (ck 100000 7)))
    (is (= 0 (ck 0 7)))
    (is (= 124750 (cf 1000 500)))
    (is (= 15 (cv [1 2 3 4 5] 1)))
    (is (= 30 (cv [1 2 3 4 5] 2)))))
