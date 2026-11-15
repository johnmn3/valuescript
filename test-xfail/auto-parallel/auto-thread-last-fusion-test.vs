;; gaps: APF-2 · constraints: C5
;;
;; auto>> — VSv1 1b37d45e:src/vs/macros.js:1591-1596 (auto_thread_last; registry row macros.js:2229): like ->> but
;; consecutive transducible steps (TRANSDUCIBLES, macros.js:1136-1141) fuse via (sequence (comp …) coll);
;; non-transducible steps thread plainly. Oracle values 1b37d45e:test/vs/auto_transducify_test.vs:14-61:
;; (->> (range 10) (map inc) (filter odd?) (reduce +)) = 25 (1..10, odds 1,3,5,7,9);
;; (->> [1 1 2 2 3 3 4 4] (dedupe) (map inc) (reduce +)) = 14 (dedupe → [1 2 3 4], inc → [2 3 4 5]); the mixed
;; pipeline sorts between two xf groups and both sides still fuse.
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): `WALLED(compile rc 75: … Unable
;; to resolve symbol: auto>> in this context)` — the analyzer's lookup-macro had no row for the six auto-* names
;; (R3). Green on a builder carrying L11's analyzer (lookup-macro = vs.macros/builtin-macro-name?, on the integration
;; tip); then moves back to vs/test/vs/auto-parallel/.
(ns auto-parallel.auto-thread-last-fusion-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto-thread-last-fusion
  (testing "auto>> fuses like ->> (VSv1 oracle values)"
    (is (= 25
           (->> (range 10) (map inc) (filter odd?) (reduce +))
           (auto>> (range 10) (map inc) (filter odd?) (reduce +)))
        "map+filter+reduce")
    (is (= 14
           (->> [1 1 2 2 3 3 4 4] (dedupe) (map inc) (reduce +))
           (auto>> [1 1 2 2 3 3 4 4] (dedupe) (map inc) (reduce +)))
        "dedupe+map+reduce — auto>> fuses OVER dedupe (TRANSDUCIBLES includes it), so this also reads the dedupe/0 leg (C13)")
    (is (= (->> (range 20) (map inc) (filter odd?) (sort) (map #(* % %)) (take 5) (reduce +))
           (auto>> (range 20) (map inc) (filter odd?) (sort) (map #(* % %)) (take 5) (reduce +)))
        "xf group, sort (break), xf group, reduce")))
