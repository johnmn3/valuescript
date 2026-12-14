;; vs-test-timeout: 300
;; gaps: TS-U5.3
(ns u5-early-exit-test
  "Unit 5, early termination (docs/type-system/U5-fused-pipelines.md §2.7, PLAN.md §5 \"reduced is a tag in a local\"):
   a fused pipeline that stops early reads only what it needs, so its cost does not depend on how large the source is
   — a `(range n)` or `(iterate f x)` written in the site is a counter, never a carrier — and a literal reducing fn's
   tail `(reduced e)` is the loop's exit, no RDCD frame built. Red today: `(range n)` up to 1,048,576 elements is an
   eager builder under a carrier (core.vs prog-h-coll-range) and a larger one chunk cells, so the 10^5 and 10^8 sources
   cost different amounts; `iterate` is a carrier an element; the literal rf builds its reduced frame."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; the sites sit in top-level defns: the walk enters a defn's body, never a deftest's or an is's
(defn- e-take-xf [n] (transduce (comp (map inc) (take 5)) + 0 (range n)))
(defn- e-take-chain [n] (reduce + 0 (take 5 (map inc (range n)))))
(defn- e-take-while [n] (reduce + 0 (take-while #(< % 10) (map inc (range n)))))
(defn- e-first [n] (first (filter #(> % 1000) (map inc (range n)))))
(defn- e-some [n] (some #(when (> % 10) %) (map inc (range n))))
(defn- e-reduced [n] (reduce (fn [a x] (if (> x 40) (reduced a) (+ a x))) 0 (map inc (range n))))
(defn- e-iterate [n] (transduce (comp (map inc) (take n)) + 0 (iterate inc 0)))
(defn- e-sum40 [] (reduce + 0 (map inc (range 40))))                     ;; the same 40 elements, no early exit

(deftest early-exit-costs-what-it-reads
  (doseq [[nm p want] [["take, a transducer" e-take-xf 15] ["take, a chain step" e-take-chain 15]
                       ["take-while" e-take-while 45] ["first of a filter" e-first 1001] ["some" e-some 11]
                       ["a literal rf's reduced" e-reduced 820]]]
    (testing nm
      ;; both sizes past 65,535, so n has one representation on both sides (a boxed integer here, a boxed Long on the
      ;; JVM) and only the source's size differs, by 1000×; 10^5 is still under range's eager bound (1,048,576).
      ;; MEASURED 2026-12-14 (pair 5a89a0fd3bf31419, VS_SOURCEMAP=0, scratchpad ee2): with 10^4, a raw scalar, against
      ;; 10^8 each row read 9 against 11 — one box for the literal 10^8 in the closure and one for the site's (long n)
      ;; of a boxed n, magnitude, not source size; 10^5 against 10^8 read 11 and 11 on e-take-chain, e-take-xf, e-reduced
      (let [[r1 a1] (allocs #(p 100000))
            [r2 a2] (allocs #(p 100000000))]
        (is (= want r1 r2))
        (is (= a1 a2) (str nm ": " a1 " allocations over 10^5, " a2 " over 10^8")))))
  (testing "iterate written in the site is a counter: 5 elements cost what 50 do"
    (let [[r1 a1] (allocs #(e-iterate 5))
          [r2 a2] (allocs #(e-iterate 50))]
      (is (= [15 1275] [r1 r2]))
      (is (= a1 a2) (str a1 " allocations for 5 elements, " a2 " for 50")))))

(deftest a-literal-rf-stops-without-a-frame
  ;; e-reduced reads the same 40 elements e-sum40 sums, and stops by its tail (reduced a): the stop builds nothing
  (let [[r1 a1] (allocs #(e-reduced 100))
        [r2 a2] (allocs e-sum40)]
    (is (= 820 r1 r2))
    (is (<= a1 a2) (str "the literal rf's early exit: " a1 " allocations; the plain sum of the same elements: " a2))))
