;; gaps: TL-04 · constraints: L16/C8
(ns tl-04e-auto-transducify-port-test
  "L16 C8 (TL-04) -- the VSv1 `auto_transducify_test.vs` deftests that no VSv2 test carries, ported by name.

   Source: 1b37d45e:test/vs/auto_transducify_test.vs (32 deftests; the plan's `33` counted the `:refer [deftest ...]`
   line). The six deftests an L06 test carries with the SAME assertions are not repeated here -- they are rows of
   vs/test/test-ledger/tl-04-mapping.tsv pointing at vs/test/vs/auto-parallel/ (auto-defn-basic, auto-walk-transforms-
   thread-last, auto-walk-preserves-non-pipeline, auto-ns-defn-threading, auto-ns-defn-nested-chains, auto-ns-def-value);
   (L06 has since moved those six files to vs/test-xfail/auto-parallel/ — red there until its macros reach a builder; the mapping check finds them by basename) the other 26 are here, bodies verbatim from VSv1, each deftest under its VSv1 name. The file's `(let [r (deref
   *test-results*)] ... js/process.exit ...)` report is the clojure.test prelude's own summary in VSv2.

   Lives in vs/test-xfail/tests-and-ledgers/ until it is green on a builder that carries the auto-* macros (L06), then
   moves to vs/test/vs/ with the mapping's rows (vs/scripts/check-tl04-mapping)."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto-thread-last-basic
  (testing "auto>> produces same result as ->>"
    (is (= (->> (range 10) (map inc) (filter odd?) (reduce +))
           (auto>> (range 10) (map inc) (filter odd?) (reduce +)))
        "map+filter+reduce")
    (is (= (->> (range 100) (map #(* % %)) (take 10) (reduce +))
           (auto>> (range 100) (map #(* % %)) (take 10) (reduce +)))
        "map+take+reduce")
    (is (= (vec (->> [1 2 3 4 5] (map inc)))
           (vec (auto>> [1 2 3 4 5] (map inc))))
        "single transducible step")))

(deftest auto-thread-last-empty
  (testing "auto>> handles empty collections"
    (is (= 0 (auto>> [] (map inc) (filter odd?) (reduce + 0)))
        "empty vec with reduce init")
    (is (= [] (auto>> [] (map inc) (filter odd?) (vec)))
        "empty vec to vec")))

(deftest auto-thread-last-all-transducible
  (testing "all steps transducible — full fusion"
    (is (= (->> (range 50) (map inc) (filter even?) (map #(* % 2)) (take 10) (reduce +))
           (auto>> (range 50) (map inc) (filter even?) (map #(* % 2)) (take 10) (reduce +)))
        "map+filter+map+take+reduce")))

(deftest auto-thread-last-no-transducible
  (testing "no transducible steps — acts like ->>"
    (is (= (->> [3 1 2] (sort) (vec))
           (auto>> [3 1 2] (sort) (vec)))
        "sort+vec (neither transducible)")))

(deftest auto-thread-last-mixed
  (testing "mixed transducible and non-transducible steps"
    (is (= (->> (range 20) (map inc) (filter odd?) (sort) (map #(* % %)) (take 5) (reduce +))
           (auto>> (range 20) (map inc) (filter odd?) (sort) (map #(* % %)) (take 5) (reduce +)))
        "xf group, sort (break), xf group, reduce")
    (is (= (->> (range 30) (map inc) (vec) (filter odd?) (reduce +))
           (auto>> (range 30) (map inc) (vec) (filter odd?) (reduce +)))
        "map, vec (break), filter, reduce")))

(deftest auto-thread-last-stateful-transducers
  (testing "stateful transducers (take, drop, partition-all) fuse correctly"
    (is (= (->> (range 100) (drop 10) (take 20) (map inc) (reduce +))
           (auto>> (range 100) (drop 10) (take 20) (map inc) (reduce +)))
        "drop+take+map (stateful, not parallel-safe)")
    (is (= (->> (range 50) (map-indexed vector) (filter #(even? (first %))) (map second) (reduce +))
           (auto>> (range 50) (map-indexed vector) (filter #(even? (first %))) (map second) (reduce +)))
        "map-indexed+filter+map (map-indexed is stateful)")))

(deftest auto-thread-last-mapcat
  (testing "mapcat fuses with other transducers"
    (is (= (->> [[1 2] [3 4] [5 6]] (mapcat identity) (map inc) (filter odd?) (reduce +))
           (auto>> [[1 2] [3 4] [5 6]] (mapcat identity) (map inc) (filter odd?) (reduce +)))
        "mapcat+map+filter+reduce")))

(deftest auto-thread-last-dedupe-distinct
  (testing "dedupe and distinct fuse"
    (is (= (->> [1 1 2 2 3 3 4 4] (dedupe) (map inc) (reduce +))
           (auto>> [1 1 2 2 3 3 4 4] (dedupe) (map inc) (reduce +)))
        "dedupe+map+reduce")
    (is (= (->> [1 2 1 3 2 4 3 5] (distinct) (map inc) (reduce +))
           (auto>> [1 2 1 3 2 4 3 5] (distinct) (map inc) (reduce +)))
        "distinct+map+reduce")))

(deftest auto-thread-first-basic
  (testing "auto> produces same result as manual pipeline"
    (let [m {:a 1 :b 2 :c 3}
          expected (reduce + (map inc (vals m)))]
      (is (= expected (auto>> (vals m) (map inc) (reduce +)))
          "vals then auto-pipeline"))))

(deftest auto-walk-nested-lets
  (testing "auto-walk handles ->> inside nested lets"
    (auto-walk
      (let [data (range 20)
            step1 (->> data (map inc) (filter even?))
            step2 (->> step1 (map #(* % %)) (reduce +))]
        (is (= 1540 step2) "two pipelines in sequence")))))

(deftest par-thread-last-basic
  (testing "=>> produces correct results (sequential fallback in CLI)"
    (is (= [2 3 4 5 6] (=>> [1 2 3 4 5] (map inc)))
        "simple map")
    (is (= [3 5] (=>> [1 2 3 4 5] (map inc) (filter odd?)))
        "map+filter")))

(deftest par-thread-last-larger
  (testing "=>> on larger collection"
    (is (= (x>> (range 1000) (map inc) (filter odd?) (reduce +))
           (=>> (range 1000) (map inc) (filter odd?) (reduce +)))
        "1000 elements: =>> matches x>>")))

(deftest par-thread-last-with-reduce
  (testing "=>> with terminal reduce"
    (is (= 250000 (=>> (range 1000) (map inc) (filter odd?) (reduce +)))
        "sum of odd (inc'd range 1000) = 250000")))

(deftest xf-thread-last-basic
  (testing "x>> fuses transducers"
    (is (= 25 (x>> (range 10) (map inc) (filter odd?) (reduce +))))
    (is (= [2 4 6 8 10] (x>> (range 10) (map inc) (filter even?) (take 5) (vec))))))

(deftest xf-thread-last-equivalence
  (testing "x>> produces same results as ->>"
    (let [data (vec (range 100))]
      (is (= (->> data (map inc) (filter odd?) (map #(* % %)) (take 10) (reduce +))
             (x>> data (map inc) (filter odd?) (map #(* % %)) (take 10) (reduce +)))
          "complex pipeline equivalence"))))

(deftest large-pipeline-correctness
  (testing "large pipeline produces correct result"
    (let [expected (->> (range 10000) (map inc) (filter odd?) (map #(* % %)) (reduce +))
          auto-result (auto>> (range 10000) (map inc) (filter odd?) (map #(* % %)) (reduce +))
          xf-result (x>> (range 10000) (map inc) (filter odd?) (map #(* % %)) (reduce +))]
      (is (= expected auto-result) "auto>> matches ->>")
      (is (= expected xf-result) "x>> matches ->>"))))

(deftest auto-ns-for-rewrite
  (testing "auto-ns rewrites simple for to mapv"
    (auto-ns
      (defn squares [n] (for [x (range n)] (* x x))))
    (is (= [0 1 4 9 16] (squares 5)))))

(deftest auto-ns-doseq-rewrite
  (testing "auto-ns rewrites simple doseq to doall+map"
    (auto-ns
      (defn fill-array [n]
        (let [a (make-array n)]
          (doseq [i (range n)]
            (aset a i (* i 10)))
          a)))
    (is (= [0 10 20 30] (vec (fill-array 4))))))

(deftest auto-ns-let-bindings
  (testing "auto-ns walks let binding values"
    (auto-ns
      (defn complex [n]
        (let [step1 (->> (range n) (map inc) (filter even?))
              step2 (->> step1 (map #(* % %)) (reduce +))]
          step2)))
    (is (= 1540 (complex 20)))))

(deftest auto-ns-fn-inside-defn
  (testing "auto-ns walks fn bodies inside defn"
    (auto-ns
      (defn apply-pipeline [f data]
        (f data)))
    (is (= 25
           (auto-ns
             (apply-pipeline
               (fn [d] (->> d (map inc) (filter odd?) (reduce +)))
               (range 10)))))))

(deftest auto-ns-multiple-defns
  (testing "auto-ns transforms multiple defns in one block"
    (auto-ns
      (defn step-a [coll] (->> coll (map inc) (filter even?) (vec)))
      (defn step-b [coll] (->> coll (map #(* % %)) (reduce +))))
    (is (= [2 4 6 8 10] (step-a (range 10))))
    (is (= 220 (step-b (step-a (range 10)))))))

(deftest auto-ns-dotimes-parallel
  (testing "auto-ns parallelizes dotimes"
    (auto-ns
      (let [a (make-array 5)]
        (dotimes [i 5]
          (aset a i (* i i)))
        (is (= [0 1 4 9 16] (vec a)) "simple dotimes")))))

(deftest auto-ns-dotimes-nested
  (testing "auto-ns: outer parallel, inner sequential"
    (auto-ns
      (let [a (make-array 4)]
        (dotimes [i 4]
          (aset a i 0)
          (dotimes [j 4]
            (aset a i (+ (aget a i) j))))
        (is (= [6 6 6 6] (vec a)) "nested dotimes, each = 0+1+2+3")))))

(deftest auto-ns-loop-as-dotimes
  (testing "auto-ns parallelizes loop with dotimes shape"
    (auto-ns
      (let [a (make-array 5)]
        (loop [i 0]
          (when (< i 5)
            (aset a i (* i 10))
            (recur (inc i))))
        (is (= [0 10 20 30 40] (vec a)) "loop→pmap")))))

(deftest auto-ns-dotimes-large
  (testing "auto-ns dotimes on larger array"
    (auto-ns
      (let [n 1000
            a (make-array n)]
        (dotimes [i n]
          (aset a i (* i i)))
        (is (= 0 (aget a 0)))
        (is (= 1 (aget a 1)))
        (is (= 998001 (aget a 999)) "999^2 = 998001")))))

(deftest auto-ns-dotimes-with-let
  (testing "auto-ns dotimes with let inside body"
    (auto-ns
      (let [a (make-array 5)
            b (make-array 5)]
        (dotimes [i 5]
          (let [sq (* i i)
                cu (* i i i)]
            (aset a i sq)
            (aset b i cu)))
        (is (= [0 1 4 9 16] (vec a)) "squares")
        (is (= [0 1 8 27 64] (vec b)) "cubes")))))
