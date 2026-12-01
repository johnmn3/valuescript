;; xf_chunk_test.vs — perf-C (2026-12-01): THE CHUNK-LEVEL STEP, its first kernel (core.vs prog-h-xfc-try). A transducer that
;; arrives as a VALUE is not fused at its site; its run is stepped by core. When every stage is one of core's numeric ops
;; (map inc / dec; filter or remove of odd? even? pos? neg? zero?; one take) and the reducing fn is +, the run over a kernel
;; vector of longs is ONE loop over the vector's leaves with the element, the stage index and the sum in its locals — and
;; anything else (the program's own fn, a stateful stage, another source or element type, a Double seed, a second take, a
;; take of a Double, thirteen stages) runs as it did.
;; MEASURED before (shipped pair fa6ad04c, one thread, a 1,000-long vector): transduce (map inc) + 2,208-2,841 ns and 1.65
;; allocations an element (bench/perfc/runs-2026-12-01/xf-held-shipped-fa6ad04c.txt).
;; EVERY expected value is JVM Clojure 1.12's, generated: 22 pipelines over 8 sources by `clojure -M -i gen.clj` on this
;; box (2026-12-01), :throws where Clojure throws (odd? / even? of a Double). The transducer reaches transduce as a
;; parameter, so no site can fuse it.
(ns xf-chunk-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn td [xf v] (transduce xf + 0 v))
(defn td-seed [xf seed v] (transduce xf + seed v))
(defn td2 [xf v] (transduce xf + v))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(def vecs
  {"v1000" (vec (range 1000))
   "neg" (vec (map (fn [i] (- i 500)) (range 1000)))
   "v40000" (vec (range 40000))
   "empty" []
   "one" [7]
   "dbl" (assoc (vec (range 1000)) 500 500.5)
   "big" (assoc (vec (range 1000)) 300 3000000000)
   "lst" (apply list (range 100))})

(def xfs
  {"map-inc" (fn [] (map inc))
   "map-dec" (fn [] (map dec))
   "filter-odd" (fn [] (filter odd?))
   "filter-even" (fn [] (filter even?))
   "remove-odd" (fn [] (remove odd?))
   "pos-neg-zero" (fn [] (comp (remove zero?) (filter pos?) (remove neg?)))
   "neg-only" (fn [] (filter neg?))
   "zero-only" (fn [] (filter zero?))
   "remove-pos" (fn [] (remove pos?))
   "map-filter" (fn [] (comp (map inc) (filter odd?)))
   "four-maps" (fn [] (comp (map inc) (map inc) (map inc) (map inc)))
   "filter-map-take" (fn [] (comp (filter odd?) (map inc) (take 400)))
   "remove-dec-take7" (fn [] (comp (remove even?) (map dec) (take 7)))
   "take-0" (fn [] (take 0))
   "take-1" (fn [] (take 1))
   "take-5000" (fn [] (take 5000))
   "take-then-filter" (fn [] (comp (take 10) (filter even?)))
   "two-takes" (fn [] (comp (take 10) (take 3)))
   "take-2.5" (fn [] (take 2.5))
   "own-fn" (fn [] (map (fn [x] (+ x 1))))
   "drop-3" (fn [] (comp (drop 3) (map inc)))
   "thirteen" (fn [] (comp (map inc) (map inc) (map inc) (map inc) (map inc) (map inc) (map inc) (map inc) (map inc) (map inc)
                           (map inc) (map inc) (map inc)))})

;; [pipeline source Clojure's answer]
(def expected
  [["map-inc" "big" 3000500200]
   ["map-inc" "dbl" 500500.5]
   ["map-inc" "empty" 0]
   ["map-inc" "lst" 5050]
   ["map-inc" "neg" 500]
   ["map-inc" "one" 8]
   ["map-inc" "v1000" 500500]
   ["map-inc" "v40000" 800020000]
   ["map-dec" "big" 3000498200]
   ["map-dec" "dbl" 498500.5]
   ["map-dec" "empty" 0]
   ["map-dec" "lst" 4850]
   ["map-dec" "neg" -1500]
   ["map-dec" "one" 6]
   ["map-dec" "v1000" 498500]
   ["map-dec" "v40000" 799940000]
   ["filter-odd" "big" 250000]
   ["filter-odd" "dbl" :throws]
   ["filter-odd" "empty" 0]
   ["filter-odd" "lst" 2500]
   ["filter-odd" "neg" 0]
   ["filter-odd" "one" 7]
   ["filter-odd" "v1000" 250000]
   ["filter-odd" "v40000" 400000000]
   ["filter-even" "big" 3000249200]
   ["filter-even" "dbl" :throws]
   ["filter-even" "empty" 0]
   ["filter-even" "lst" 2450]
   ["filter-even" "neg" -500]
   ["filter-even" "one" 0]
   ["filter-even" "v1000" 249500]
   ["filter-even" "v40000" 399980000]
   ["remove-odd" "big" 3000249200]
   ["remove-odd" "dbl" :throws]
   ["remove-odd" "empty" 0]
   ["remove-odd" "lst" 2450]
   ["remove-odd" "neg" -500]
   ["remove-odd" "one" 0]
   ["remove-odd" "v1000" 249500]
   ["remove-odd" "v40000" 399980000]
   ["pos-neg-zero" "big" 3000499200]
   ["pos-neg-zero" "dbl" 499500.5]
   ["pos-neg-zero" "empty" 0]
   ["pos-neg-zero" "lst" 4950]
   ["pos-neg-zero" "neg" 124750]
   ["pos-neg-zero" "one" 7]
   ["pos-neg-zero" "v1000" 499500]
   ["pos-neg-zero" "v40000" 799980000]
   ["neg-only" "big" 0]
   ["neg-only" "dbl" 0]
   ["neg-only" "empty" 0]
   ["neg-only" "lst" 0]
   ["neg-only" "neg" -125250]
   ["neg-only" "one" 0]
   ["neg-only" "v1000" 0]
   ["neg-only" "v40000" 0]
   ["zero-only" "big" 0]
   ["zero-only" "dbl" 0]
   ["zero-only" "empty" 0]
   ["zero-only" "lst" 0]
   ["zero-only" "neg" 0]
   ["zero-only" "one" 0]
   ["zero-only" "v1000" 0]
   ["zero-only" "v40000" 0]
   ["remove-pos" "big" 0]
   ["remove-pos" "dbl" 0]
   ["remove-pos" "empty" 0]
   ["remove-pos" "lst" 0]
   ["remove-pos" "neg" -125250]
   ["remove-pos" "one" 0]
   ["remove-pos" "v1000" 0]
   ["remove-pos" "v40000" 0]
   ["map-filter" "big" 3000249700]
   ["map-filter" "dbl" :throws]
   ["map-filter" "empty" 0]
   ["map-filter" "lst" 2500]
   ["map-filter" "neg" 0]
   ["map-filter" "one" 0]
   ["map-filter" "v1000" 250000]
   ["map-filter" "v40000" 400000000]
   ["four-maps" "big" 3000503200]
   ["four-maps" "dbl" 503500.5]
   ["four-maps" "empty" 0]
   ["four-maps" "lst" 5350]
   ["four-maps" "neg" 3500]
   ["four-maps" "one" 11]
   ["four-maps" "v1000" 503500]
   ["four-maps" "v40000" 800140000]
   ["filter-map-take" "big" 160400]
   ["filter-map-take" "dbl" :throws]
   ["filter-map-take" "empty" 0]
   ["filter-map-take" "lst" 2550]
   ["filter-map-take" "neg" -39600]
   ["filter-map-take" "one" 8]
   ["filter-map-take" "v1000" 160400]
   ["filter-map-take" "v40000" 160400]
   ["remove-dec-take7" "big" 42]
   ["remove-dec-take7" "dbl" 42]
   ["remove-dec-take7" "empty" 0]
   ["remove-dec-take7" "lst" 42]
   ["remove-dec-take7" "neg" -3458]
   ["remove-dec-take7" "one" 6]
   ["remove-dec-take7" "v1000" 42]
   ["remove-dec-take7" "v40000" 42]
   ["take-0" "big" 0]
   ["take-0" "dbl" 0]
   ["take-0" "empty" 0]
   ["take-0" "lst" 0]
   ["take-0" "neg" 0]
   ["take-0" "one" 0]
   ["take-0" "v1000" 0]
   ["take-0" "v40000" 0]
   ["take-1" "big" 0]
   ["take-1" "dbl" 0]
   ["take-1" "empty" 0]
   ["take-1" "lst" 0]
   ["take-1" "neg" -500]
   ["take-1" "one" 7]
   ["take-1" "v1000" 0]
   ["take-1" "v40000" 0]
   ["take-5000" "big" 3000499200]
   ["take-5000" "dbl" 499500.5]
   ["take-5000" "empty" 0]
   ["take-5000" "lst" 4950]
   ["take-5000" "neg" -500]
   ["take-5000" "one" 7]
   ["take-5000" "v1000" 499500]
   ["take-5000" "v40000" 12497500]
   ["take-then-filter" "big" 20]
   ["take-then-filter" "dbl" 20]
   ["take-then-filter" "empty" 0]
   ["take-then-filter" "lst" 20]
   ["take-then-filter" "neg" -2480]
   ["take-then-filter" "one" 0]
   ["take-then-filter" "v1000" 20]
   ["take-then-filter" "v40000" 20]
   ["two-takes" "big" 3]
   ["two-takes" "dbl" 3]
   ["two-takes" "empty" 0]
   ["two-takes" "lst" 3]
   ["two-takes" "neg" -1497]
   ["two-takes" "one" 7]
   ["two-takes" "v1000" 3]
   ["two-takes" "v40000" 3]
   ["take-2.5" "big" 3]
   ["take-2.5" "dbl" 3]
   ["take-2.5" "empty" 0]
   ["take-2.5" "lst" 3]
   ["take-2.5" "neg" -1497]
   ["take-2.5" "one" 7]
   ["take-2.5" "v1000" 3]
   ["take-2.5" "v40000" 3]
   ["own-fn" "big" 3000500200]
   ["own-fn" "dbl" 500500.5]
   ["own-fn" "empty" 0]
   ["own-fn" "lst" 5050]
   ["own-fn" "neg" 500]
   ["own-fn" "one" 8]
   ["own-fn" "v1000" 500500]
   ["own-fn" "v40000" 800020000]
   ["drop-3" "big" 3000500194]
   ["drop-3" "dbl" 500494.5]
   ["drop-3" "empty" 0]
   ["drop-3" "lst" 5044]
   ["drop-3" "neg" 1994]
   ["drop-3" "one" 0]
   ["drop-3" "v1000" 500494]
   ["drop-3" "v40000" 800019994]
   ["thirteen" "big" 3000512200]
   ["thirteen" "dbl" 512500.5]
   ["thirteen" "empty" 0]
   ["thirteen" "lst" 6250]
   ["thirteen" "neg" 12500]
   ["thirteen" "one" 20]
   ["thirteen" "v1000" 512500]
   ["thirteen" "v40000" 800500000]]) 

(deftest every-pipeline-answers-clojures
  (doseq [[xn vn want] expected]
    (let [xf ((get xfs xn)) v (get vecs vn)]
      (testing (str xn " over " vn)
        (if (= want :throws)
          (is (thrown? Exception (td xf v)))
          (is (= want (td xf v))))))))

(deftest seeds-and-the-two-arity
  (let [v (vec (range 1000))]
    (is (= 501500 (td-seed (map inc) 1000 v)))
    (is (= 500500 (td2 (map inc) v)))
    (is (= 500500.5 (td-seed (map inc) 0.5 v)))
    (is (= 9 (td (comp (filter odd?) (take 3)) v)))))

(deftest a-held-run-of-numeric-ops-builds-nothing-an-element
  (let [v (vec (range 1000))
        xf (comp (map inc) (filter odd?))
        [r n] (allocs (fn [] (td xf v)))]
    (is (= 250000 r))
    (is (< n 150)))
  (let [v (vec (range 40000))
        xf (comp (map inc) (map inc) (map inc) (map inc))
        [r n] (allocs (fn [] (td xf v)))]
    (is (= 800140000 r))
    (is (< n 150))))
