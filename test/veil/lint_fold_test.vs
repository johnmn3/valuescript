(ns veil.lint-fold-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is]]
            [veil.lint :as lint]
            [veil.fold :as fold]
            [veil.rangeset :as rs]))

(deftest lint-and-fold
  ;; Lint
  (let [d1 (lint/make-diagnostic 0 5 :error "bad")
        d2 (lint/make-diagnostic 10 15 :warning "meh")
        rset (lint/diagnostics->rangeset [d1 d2])
        ls (lint/set-diagnostics (lint/make-lint-state) [d1 d2])]
    (is (= :diagnostic (:type d1)) "diagnostic type")
    (is (= :error (:severity d1)))
    (is (= 2 (rs/range-set-size rset)) "diagnostics → rangeset")
    (is (= 2 (count (:diagnostics ls))) "lint state has diagnostics")
    (is (= "veil-lint-error" (lint/lint-severity-class :error)))
    (is (= "veil-lint-warning" (lint/lint-severity-class :warning))))
  ;; Fold
  (let [fs (fold/make-fold-state)
        fs2 (fold/toggle-fold fs 10 50)]
    (is (= 1 (count (:folds fs2))) "fold added")
    (is (fold/is-folded? fs2 10 50) "is folded")
    (is (not (fold/is-folded? fs2 20 30)) "different range not folded")
    ;; Toggle again → unfold
    (let [fs3 (fold/toggle-fold fs2 10 50)]
      (is (= 0 (count (:folds fs3))) "fold removed")
      (is (not (fold/is-folded? fs3 10 50)) "no longer folded")))
  ;; Fold rangeset
  (let [fs (fold/toggle-fold (fold/make-fold-state) 5 20)
        rset (:range-set fs)]
    (is (= 1 (rs/range-set-size rset)) "fold → rangeset"))
  ;; Fold placeholder
  (let [ph (fold/fold-placeholder 10 50)]
    (is (= :span (first ph)) "placeholder is span")))
