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
                           (map inc) (map inc) (map inc)))
   ;; A COUNT THAT IS NO INTEGER, held as a value (core.vs prog-h-xf-count): Clojure counts it down by ones while it is
   ;; positive. MEASURED before (shipped pair fa6ad04c): a held (take 2.5) or (drop 1.5) stopped the process (wasm
   ;; `unreachable` in the kernel's count stage) — this file's own "take-2.5" rows did
   "drop-1.5" (fn [] (drop 1.5))
   "drop-2.5-inc" (fn [] (comp (drop 2.5) (map inc)))
   "take-neg-1.5" (fn [] (take -1.5))
   "take-inf" (fn [] (take ##Inf))
   "drop-0.2" (fn [] (drop 0.2))})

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
   ["thirteen" "v40000" 800500000]
   ["drop-1.5" "v1000" 499499]
   ["drop-1.5" "neg" 499]
   ["drop-1.5" "v40000" 799979999]
   ["drop-1.5" "empty" 0]
   ["drop-1.5" "one" 0]
   ["drop-1.5" "dbl" 499499.5]
   ["drop-1.5" "big" 3000499199]
   ["drop-1.5" "lst" 4949]
   ["drop-2.5-inc" "v1000" 500494]
   ["drop-2.5-inc" "neg" 1994]
   ["drop-2.5-inc" "v40000" 800019994]
   ["drop-2.5-inc" "empty" 0]
   ["drop-2.5-inc" "one" 0]
   ["drop-2.5-inc" "dbl" 500494.5]
   ["drop-2.5-inc" "big" 3000500194]
   ["drop-2.5-inc" "lst" 5044]
   ["take-neg-1.5" "v1000" 0]
   ["take-neg-1.5" "neg" 0]
   ["take-neg-1.5" "v40000" 0]
   ["take-neg-1.5" "empty" 0]
   ["take-neg-1.5" "one" 0]
   ["take-neg-1.5" "dbl" 0]
   ["take-neg-1.5" "big" 0]
   ["take-neg-1.5" "lst" 0]
   ["take-inf" "v1000" 499500]
   ["take-inf" "neg" -500]
   ["take-inf" "v40000" 799980000]
   ["take-inf" "empty" 0]
   ["take-inf" "one" 7]
   ["take-inf" "dbl" 499500.5]
   ["take-inf" "big" 3000499200]
   ["take-inf" "lst" 4950]
   ["drop-0.2" "v1000" 499500]
   ["drop-0.2" "neg" 0]
   ["drop-0.2" "v40000" 799980000]
   ["drop-0.2" "empty" 0]
   ["drop-0.2" "one" 0]
   ["drop-0.2" "dbl" 499500.5]
   ["drop-0.2" "big" 3000499200]
   ["drop-0.2" "lst" 4950]])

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

;; ── THE COMPILED SITE (analyzer.vs f6-c9-xsum-form): a + site whose stages are the kernel's ops asks core first, with the
;; ops written at compile time; anything core does not serve runs the site as it was. Every expected value is JVM Clojure
;; 1.12's (sites.clj on this box, 2026-12-01): 16 sites over 10 sources — a 100,000-long vector, which the fold splits into
;; ranges where it has a second processor; a 70,000-long one holding a Long past the INT32 box, which a slice refuses.
(defn s-map-inc [v] (reduce + 0 (map inc v)))
(defn s-map-dec-noinit [v] (reduce + (map dec v)))
(defn s-filter-odd [v] (reduce + 0 (filter odd? v)))
(defn s-remove-even-map-inc [v] (reduce + 5 (remove even? (map inc v))))
(defn s-threaded [v] (->> v (map inc) (filter even?) (reduce +)))
(defn s-pos-nonzero-dec [v] (reduce + 0 (remove zero? (filter pos? (map dec v)))))
(defn s-neg-seed-sym [v] (let [k 7] (reduce + k (filter neg? v))))
(defn s-shadowed-inc [v] (let [inc dec] (reduce + 0 (map inc v))))
(defn s-seven-maps [v] (reduce + 0 (map inc (map inc (map inc (map inc (map inc (map inc (map inc v)))))))))
(defn s-eight-maps [v] (reduce + 0 (map inc (map inc (map inc (map inc (map inc (map inc (map inc (map inc v))))))))))
(defn s-remove-pos [v] (reduce + 0 (remove pos? v)))
(defn s-remove-neg [v] (reduce + 0 (remove neg? v)))
(defn s-zero-after-dec [v] (reduce + 100 (filter zero? (map dec v))))
(defn s-remove-odd [v] (reduce + 0 (remove odd? v)))
(defn s-even-after-dec [v] (reduce + 0 (filter even? (map dec v))))
(defn s-double-seed [v] (reduce + 0.5 (map inc v)))

(def sites
  {"map-inc" s-map-inc "map-dec-noinit" s-map-dec-noinit "filter-odd" s-filter-odd
   "remove-even-map-inc" s-remove-even-map-inc "threaded" s-threaded "pos-nonzero-dec" s-pos-nonzero-dec
   "neg-seed-sym" s-neg-seed-sym "shadowed-inc" s-shadowed-inc "seven-maps" s-seven-maps "eight-maps" s-eight-maps
   "remove-pos" s-remove-pos "remove-neg" s-remove-neg "zero-after-dec" s-zero-after-dec "remove-odd" s-remove-odd
   "even-after-dec" s-even-after-dec "double-seed" s-double-seed})

(def site-srcs
  {"v1000" (vec (range 1000))
   "neg" (vec (map (fn [i] (- i 500)) (range 1000)))
   "v100000" (vec (range 100000))
   "empty" []
   "one" [7]
   "dbl" (assoc (vec (range 1000)) 500 500.5)
   "big" (assoc (vec (range 1000)) 300 3000000000)
   "big70k" (assoc (vec (range 70000)) 40000 3000000000)
   "lst" (apply list (range 100))
   "rng" (range 100)})

;; [site source Clojure's answer]
(def site-expected
  [["map-inc" "v1000" 500500]
   ["map-inc" "neg" 500]
   ["map-inc" "v100000" 5000050000]
   ["map-inc" "empty" 0]
   ["map-inc" "one" 8]
   ["map-inc" "dbl" 500500.5]
   ["map-inc" "big" 3000500200]
   ["map-inc" "big70k" 5449995000]
   ["map-inc" "lst" 5050]
   ["map-inc" "rng" 5050]
   ["map-dec-noinit" "v1000" 498500]
   ["map-dec-noinit" "neg" -1500]
   ["map-dec-noinit" "v100000" 4999850000]
   ["map-dec-noinit" "empty" 0]
   ["map-dec-noinit" "one" 6]
   ["map-dec-noinit" "dbl" 498500.5]
   ["map-dec-noinit" "big" 3000498200]
   ["map-dec-noinit" "big70k" 5449855000]
   ["map-dec-noinit" "lst" 4850]
   ["map-dec-noinit" "rng" 4850]
   ["filter-odd" "v1000" 250000]
   ["filter-odd" "neg" 0]
   ["filter-odd" "v100000" 2500000000]
   ["filter-odd" "empty" 0]
   ["filter-odd" "one" 7]
   ["filter-odd" "dbl" :throws]
   ["filter-odd" "big" 250000]
   ["filter-odd" "big70k" 1225000000]
   ["filter-odd" "lst" 2500]
   ["filter-odd" "rng" 2500]
   ["remove-even-map-inc" "v1000" 250005]
   ["remove-even-map-inc" "neg" 5]
   ["remove-even-map-inc" "v100000" 2500000005]
   ["remove-even-map-inc" "empty" 5]
   ["remove-even-map-inc" "one" 5]
   ["remove-even-map-inc" "dbl" :throws]
   ["remove-even-map-inc" "big" 3000249705]
   ["remove-even-map-inc" "big70k" 4224960005]
   ["remove-even-map-inc" "lst" 2505]
   ["remove-even-map-inc" "rng" 2505]
   ["threaded" "v1000" 250500]
   ["threaded" "neg" 500]
   ["threaded" "v100000" 2500050000]
   ["threaded" "empty" 0]
   ["threaded" "one" 8]
   ["threaded" "dbl" :throws]
   ["threaded" "big" 250500]
   ["threaded" "big70k" 1225035000]
   ["threaded" "lst" 2550]
   ["threaded" "rng" 2550]
   ["pos-nonzero-dec" "v1000" 498501]
   ["pos-nonzero-dec" "neg" 124251]
   ["pos-nonzero-dec" "v100000" 4999850001]
   ["pos-nonzero-dec" "empty" 0]
   ["pos-nonzero-dec" "one" 6]
   ["pos-nonzero-dec" "dbl" 498501.5]
   ["pos-nonzero-dec" "big" 3000498201]
   ["pos-nonzero-dec" "big70k" 5449855001]
   ["pos-nonzero-dec" "lst" 4851]
   ["pos-nonzero-dec" "rng" 4851]
   ["neg-seed-sym" "v1000" 7]
   ["neg-seed-sym" "neg" -125243]
   ["neg-seed-sym" "v100000" 7]
   ["neg-seed-sym" "empty" 7]
   ["neg-seed-sym" "one" 7]
   ["neg-seed-sym" "dbl" 7]
   ["neg-seed-sym" "big" 7]
   ["neg-seed-sym" "big70k" 7]
   ["neg-seed-sym" "lst" 7]
   ["neg-seed-sym" "rng" 7]
   ["shadowed-inc" "v1000" 498500]
   ["shadowed-inc" "neg" -1500]
   ["shadowed-inc" "v100000" 4999850000]
   ["shadowed-inc" "empty" 0]
   ["shadowed-inc" "one" 6]
   ["shadowed-inc" "dbl" 498500.5]
   ["shadowed-inc" "big" 3000498200]
   ["shadowed-inc" "big70k" 5449855000]
   ["shadowed-inc" "lst" 4850]
   ["shadowed-inc" "rng" 4850]
   ["seven-maps" "v1000" 506500]
   ["seven-maps" "neg" 6500]
   ["seven-maps" "v100000" 5000650000]
   ["seven-maps" "empty" 0]
   ["seven-maps" "one" 14]
   ["seven-maps" "dbl" 506500.5]
   ["seven-maps" "big" 3000506200]
   ["seven-maps" "big70k" 5450415000]
   ["seven-maps" "lst" 5650]
   ["seven-maps" "rng" 5650]
   ["eight-maps" "v1000" 507500]
   ["eight-maps" "neg" 7500]
   ["eight-maps" "v100000" 5000750000]
   ["eight-maps" "empty" 0]
   ["eight-maps" "one" 15]
   ["eight-maps" "dbl" 507500.5]
   ["eight-maps" "big" 3000507200]
   ["eight-maps" "big70k" 5450485000]
   ["eight-maps" "lst" 5750]
   ["eight-maps" "rng" 5750]
   ["remove-pos" "v1000" 0]
   ["remove-pos" "neg" -125250]
   ["remove-pos" "v100000" 0]
   ["remove-pos" "empty" 0]
   ["remove-pos" "one" 0]
   ["remove-pos" "dbl" 0]
   ["remove-pos" "big" 0]
   ["remove-pos" "big70k" 0]
   ["remove-pos" "lst" 0]
   ["remove-pos" "rng" 0]
   ["remove-neg" "v1000" 499500]
   ["remove-neg" "neg" 124750]
   ["remove-neg" "v100000" 4999950000]
   ["remove-neg" "empty" 0]
   ["remove-neg" "one" 7]
   ["remove-neg" "dbl" 499500.5]
   ["remove-neg" "big" 3000499200]
   ["remove-neg" "big70k" 5449925000]
   ["remove-neg" "lst" 4950]
   ["remove-neg" "rng" 4950]
   ["zero-after-dec" "v1000" 100]
   ["zero-after-dec" "neg" 100]
   ["zero-after-dec" "v100000" 100]
   ["zero-after-dec" "empty" 100]
   ["zero-after-dec" "one" 100]
   ["zero-after-dec" "dbl" 100]
   ["zero-after-dec" "big" 100]
   ["zero-after-dec" "big70k" 100]
   ["zero-after-dec" "lst" 100]
   ["zero-after-dec" "rng" 100]
   ["remove-odd" "v1000" 249500]
   ["remove-odd" "neg" -500]
   ["remove-odd" "v100000" 2499950000]
   ["remove-odd" "empty" 0]
   ["remove-odd" "one" 0]
   ["remove-odd" "dbl" :throws]
   ["remove-odd" "big" 3000249200]
   ["remove-odd" "big70k" 4224925000]
   ["remove-odd" "lst" 2450]
   ["remove-odd" "rng" 2450]
   ["even-after-dec" "v1000" 249500]
   ["even-after-dec" "neg" -500]
   ["even-after-dec" "v100000" 2499950000]
   ["even-after-dec" "empty" 0]
   ["even-after-dec" "one" 6]
   ["even-after-dec" "dbl" :throws]
   ["even-after-dec" "big" 249500]
   ["even-after-dec" "big70k" 1224965000]
   ["even-after-dec" "lst" 2450]
   ["even-after-dec" "rng" 2450]
   ["double-seed" "v1000" 500500.5]
   ["double-seed" "neg" 500.5]
   ["double-seed" "v100000" 5.0000500005E9]
   ["double-seed" "empty" 0.5]
   ["double-seed" "one" 8.5]
   ["double-seed" "dbl" 500501.0]
   ["double-seed" "big" 3.0005002005E9]
   ["double-seed" "big70k" 5.4499950005E9]
   ["double-seed" "lst" 5050.5]
   ["double-seed" "rng" 5050.5]])

(deftest every-compiled-site-answers-clojures
  (doseq [[sn vn want] site-expected]
    (let [f (get sites sn) v (get site-srcs vn)]
      (testing (str sn " over " vn)
        (if (= want :throws)
          (is (thrown? Exception (f v)))
          (is (= want (f v))))))))

(deftest a-held-run-over-a-long-vector-answers-the-same
  (let [v (get site-srcs "v100000")]
    (is (= 5000050000 (td (map inc) v)))
    (is (= 2500000000 (td (comp (map inc) (filter odd?)) v)))
    (is (= 12 (td (comp (filter odd?) (map inc) (take 3)) v)))
    (is (= (s-map-inc (get site-srcs "big70k")) (td (map inc) (get site-srcs "big70k"))))))

(deftest a-compiled-site-of-numeric-ops-builds-nothing-an-element
  (let [v (vec (range 1000))
        [r n] (allocs (fn [] (s-map-inc v)))]
    (is (= 500500 r))
    (is (< n 150)))
  (let [v (vec (range 1000))
        [r n] (allocs (fn [] (s-pos-nonzero-dec v)))]
    (is (= 498501 r))
    (is (< n 150))))

;; A RANGE SLICE IS NEVER ANSWERED FROM THE CONTENT CACHE (core.vs prog-h-vd-los): with the fold's cache armed, two vectors
;; of one length through one site answer their own sums — a slice is named by the Long it starts at, which has no content
;; key. (Where the run has one processor nothing is split and the rows hold as plain sums.)
(defn s-sum [v] (reduce + 0 v))
(deftest range-slices-are-never-answered-from-the-content-cache
  (let [a (vec (range 100000))
        b (vec (map (fn [i] (* 2 i)) (range 100000)))]
    (vs.core/fold-cache-arm!)
    (try
      (is (= 5000050000 (s-map-inc a)))
      (is (= 10000000000 (s-map-inc b)))
      (is (= 5000050000 (s-map-inc a)))
      (is (= 4999950000 (s-sum a)))
      (is (= 9999900000 (s-sum b)))
      (is (= 5000050000 (td (map inc) a)))
      (is (= 10000000000 (td (map inc) b)))
      ;; the disarm is the atom itself: (vs.core/fold-cache-arm! false) trips on the shipped pair fa6ad04c (RUN-TRIP
      ;; vs.core/fold-cache-arm!, measured 2026-12-01 — the 1-arity is not linked; reported, not this unit's)
      (finally (reset! vs.core/prog-h-fold-cache nil)))))
