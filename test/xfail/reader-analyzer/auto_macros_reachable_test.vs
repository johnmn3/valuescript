;; gaps: RAM-01 · constraints: C2
(ns ^:vs/repl auto-macros-reachable-test
  "RAM-01, C2 — the six `auto-*` macros expand and run from a user
   namespace: `(auto>> [1 2 3] (map inc) (reduce +))` answers 9, and `macroexpand-1` of each of the six changes the form.

   VSv1 contract: `src/vs/macros.js:2228-2233@1b37d45e` (the six rows: `auto_thread_last` = `x>>` semantics,
   `auto_thread_first` = `x>`, `auto_par_thread_last`, `auto_walk_`, `auto_defn_`, `auto_ns_`); docs/auto-par-fuse/README.md.
   The value 9 is the fused chain's (`=>>` answers it today).

   The ns carries ^:vs/repl: macroexpand-1 and eval run at run time through the REPL-mode runtime compiler
   (test/vs/auto_par_fuse_test.vs is the precedent). Under macroexpand-1 an unknown head answers the form unchanged, so
   the not= assertion is a FAIL, not a wall, while the names do not resolve.

   What `auto-par>>` dispatches to, chunk sizes and the cost gate `m-auto-par-min-size` are L06's contract."
  (:require [clojure.test :refer [deftest is are]]))

(deftest auto-macros-expand-from-user-code
  (are [f] (not= f (macroexpand-1 f))
    '(auto>> [1 2 3] (map inc))
    '(auto> 1 (+ 2))
    '(auto-par>> (range 10) (map inc))
    '(auto-walk (reduce + (map inc [1 2 3])))
    '(auto-defn af [x] (->> x (map inc)))
    '(auto-ns (def z 1))))

(deftest auto-thread-last-answers-the-fused-value
  (is (= 9 (eval '(auto>> [1 2 3] (map inc) (reduce +)))))
  (is (= 2 (eval '(auto> 1 (+ 1))))))
