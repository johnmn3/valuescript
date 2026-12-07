;; gaps: CC-AUTO-01 CC-AUTO-02 CC-AUTO-04 CC-AUTO-05 CC-AUTO-06 · constraints: C16
;;
;; C16: the auto-* macros are reachable from a user namespace and expand (rows only: reachability is L11's, RAM-01;
;; semantics L06's). VSv1's macros.js rows auto>> / auto> / auto-walk / auto-defn / auto-ns rewrite threading forms into
;; fused transducer pipelines; every expansion answers what the plain threading form answers. (auto-par>> was deleted with
;; the ->> parallel hook, lane U2.2 HOOK, CF-D5 (iii): parallel work goes through the fold engine, docs/semantics.md.)
;;
;; RED on the committed builder: `auto>>` does not resolve in a user namespace (the committed analyzer's lookup-macro
;; lacks the auto-* rows; L11 C1 adds them).
(ns auto-macros-test
  (:require [clojure.test :refer [deftest testing is]]))

(auto-defn auto-f [x] (->> x (map inc) (filter odd?)))
(auto-walk (defn walked-f [x] (->> x (map inc))))
(auto-ns (defn ns-walked-f [c] (->> c (map inc) (reduce +))))

(deftest auto-macros-expand
  (is (= 6 (auto>> [1 2 3] (reduce +))))
  (is (= [2 3 4] (vec (auto>> [1 2 3] (map inc)))))
  (is (= 4 (auto> 1 inc (* 2))))
  (is (= [1 3 5] (vec (auto-f (range 5)))))
  (is (= [2 3] (vec (walked-f [1 2]))))
  (is (= 9 (ns-walked-f [1 2 3]))))
