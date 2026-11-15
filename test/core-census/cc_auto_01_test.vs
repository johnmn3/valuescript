;; CC-AUTO-01 — `auto>>` fuses threading into a transducer pipeline.
;;
;; Severity: missing (gap doc §12-F; 0f37cf564:GAP-CORE-CENSUS.md §F).
;; Steps: (auto>> (range 10) (map inc) (filter odd?) (reduce +)) → 25 (same as the ->>
;;   equivalent). Macroexpand once and assert the expansion is a single fused
;;   sequence/reduce (no intermediate collections).
;; Expected (VSv1): classifies steps, rewinds groups into fused transducer application
;;   (1b37d45e:src/vs/macros.js:1592, :2229).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `auto>>`.
;;   VSv2 moved the CAPABILITY into the compiler (automatic auto-par-fuse rewrite with
;;   cost-model thresholds m-auto-par-chunk-size / m-auto-par-min-size,
;;   vs/src/vs/macros.vs:427-460, plus an `auto-explain` diagnostic macro at
;;   vs/src/vs/macros.vs:1225) — but the user-invoked macros are gone, so code calling
;;   them by name breaks.
(ns cc-auto-01-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto>>-fuses-threading
  (testing "value: same as the ->> equivalent"
    (is (= 25 (auto>> (range 10) (map inc) (filter odd?) (reduce +)))))
  (testing "expansion: a single fused sequence/reduce, no intermediate collections"
    (let [x (pr-str (macroexpand-1 '(auto>> (range 10) (map inc) (filter odd?) (reduce +))))]
      (is (nil? (re-find #"->>" x)) "no raw ->> left in the expansion")
      (is (re-find #"sequence|reduce" x) "fused through sequence/reduce"))))
