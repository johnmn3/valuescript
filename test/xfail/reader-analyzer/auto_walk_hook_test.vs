;; gaps: RAM-01 · constraints: C3
(ns auto-walk-hook-test
  "RAM-01, C3 — every top-level form of a program unit is rewritten by
   `vs.macros/auto-walk-form` before it is analyzed; a `(no-fuse …)` or `(quote …)` form is not entered; the walk spells its
   rewrites as `auto-*` macro calls so `auto-explain` and `macroexpand-1` can see the decision.

   VSv1 contract: `src/vs/analyzer.js:3295-3303@1b37d45e` — analyzeProgram: `const _AUTO_WALK = true; const walked =
   _AUTO_WALK ? autoWalkForm(form) : form;` for every top-level form; `src/vs/macros.js:2308-2310` (autoWalkForm),
   `:1633-1700` (_autoWalk); docs/auto-par-fuse/README.md:9-16 \"the par-fold rewrite is on by default\". The `no-fuse` valve:
   docs/test-plans/reader-analyzer-test-plan.md T1.2.

   The seed (range 100000) is no vector literal, so the cost gate (m-auto-par-min-size) leaves the `->>` a parallel
   dispatch; the walk's decision shows in auto-explain's :dispatch. Hostless (the serial fallback): the value is the
   plain chain's. The mesh-leg half (the walked chain's chunks run on workers) is L06's dispatch contract."
  (:require [clojure.test :refer [deftest is]]))

(deftest top-level-forms-are-auto-walked
  (is (= :parallel (:dispatch (auto-explain (->> (range 100000) (map inc) (filter odd?)))))))

(deftest no-fuse-suppresses-the-walk
  (is (not= :parallel (:dispatch (no-fuse (auto-explain (->> (range 100000) (map inc) (filter odd?))))))))

(deftest a-quoted-form-is-left-alone
  (is (= '(->> (range 3) (map inc)) (quote (->> (range 3) (map inc))))))

(deftest auto-walk-keeps-the-serial-value
  (is (= (->> (range 100000) (map inc) (filter odd?) (reduce +))
         (no-fuse (->> (range 100000) (map inc) (filter odd?) (reduce +))))))
