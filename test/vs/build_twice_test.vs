(ns build-twice-test
  "vs.toolchain.build-twice (Bazel build-out W4-C): the build-twice checker. Equal outputs admit tier 3;
   one differing pair answers :tier-2-only (§7), naming the pair; an empty comparison never reads as a pass.
   Fixtures: the jank-leg modules under test-fixtures/build/w4c/jank (two distinct real modules)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-twice :as tw]))

(b/init-bytes!)

(def dir "test-fixtures/build/w4c/jank/")
(def ok (slurp-bytes (str dir "declared_ok.wasm")))
(def over (slurp-bytes (str dir "over_import.wasm")))

(deftest equal-builds-admit-tier-3
  (let [r (tw/compare-pairs [["m" ok ok]])]
    (is (:equal r))
    (is (= :admitted (:tier3 r)))
    (is (= 64 (count (:a (first (:pairs r))))))))

(deftest a-differing-pair-is-tier-2-only
  (let [r (tw/compare-pairs [["same" ok ok] ["drift" ok over]])]
    (is (not (:equal r)))
    (is (= :tier-2-only (:tier3 r)))
    (is (= ["drift"] (mapv :name (filter (fn [p] (not (:equal p))) (:pairs r)))))))

(deftest empty-is-not-a-pass
  (is (= :tier-2-only (:tier3 (tw/compare-pairs [])))))
