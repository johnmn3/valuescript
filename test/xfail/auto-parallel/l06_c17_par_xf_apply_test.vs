;; gaps: APF-9 · constraints: C17
;;
;; C17: (par-xf-apply xf coll) answers exactly (sequence xf coll) for every transducer, stateful ones included — VSv1
;; 1b37d45e:src/vs/runtime.js:6157-6181 (one rf over the whole input; _type = 'list'; empty → empty list); it
;; dispatches per chunk only when every stage of xf is a stateless descriptor (map / filter / remove / keep / mapcat:
;; core.vs kinds 1, 2, 3, 6, 7; the classifier prog-h-xf-par-safe? over prog-h-hof-stages), and (par-xf-apply xf [])
;; answers '(). The audit's defect (core census, medium): the census row at core.vs applied (sequence xf %) per
;; quarter-chunk, so (take 3) over (range 1000) answered 12 elements. The row is L09's (CC-MISC-03); the work landing
;; second applies the other's line — L06 lands it here and names it. The worker half of
;; test/core-census/cc_misc_03_test.vs is covered under the mesh by C1's prog pattern.
;;
;; RED BY DESIGN on the committed builder (chain10, re-measured 2026-10-13 8:05 PM ET): the (take 3) case trips --
;; `(count (par-xf-apply (comp (map inc) (take 3)) (range 1000)))` → `RUN-TRIP form 0 quot` (the census row's
;; quarter-chunk body; the audit's 12-element reading is by reading, the builder trips before it) -- and the
;; counters' rows do not exist (the file does not compile). Green on a builder carrying
;; L06's core.vs; then moves to vs/test/vs/auto-parallel/.
(ns l06-c17-par-xf-apply-test
  (:require [clojure.test :refer [deftest is testing]]
            [l06-par-stats :refer [l06-par-stats l06-par-reset!]]))

(deftest l06-c17-par-xf-apply-equals-sequence
  (doseq [xf [(comp (map inc) (filter odd?))
              (comp (map inc) (take 3))
              (dedupe)
              (comp (map inc) (distinct))
              (take-while #(< % 1000))
              (partition-all 7)
              (halt-when #(> % 500))]]
    (is (= (vec (sequence xf (range 1000))) (vec (par-xf-apply xf (range 1000))))))
  (is (= (vec (sequence (comp (map inc) (filter odd?)) (range 5000))) (vec (par-xf-apply (comp (map inc) (filter odd?)) (range 5000)))))
  (is (= '() (par-xf-apply (map inc) [])))
  (is (= 3 (count (par-xf-apply (comp (map inc) (take 3)) (range 1000))))))

(deftest l06-c17-par-xf-apply-dispatches-only-stateless-chains
  (testing "a stateless chain over four chunks spawns futures"
    (l06-par-reset!)
    (par-xf-apply (comp (map inc) (filter odd?)) (range 4096))
    (is (<= 2 (first (l06-par-stats)))))
  (testing "a stateful chain runs in one sequential pass"
    (l06-par-reset!)
    (par-xf-apply (comp (map inc) (take 3)) (range 4096))
    (is (= 0 (first (l06-par-stats))))))
