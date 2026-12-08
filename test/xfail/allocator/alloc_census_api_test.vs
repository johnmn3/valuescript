;; gaps: ALLOC-12 · constraints: L03/C30 L03/C31
;; vs-test-timeout: 300
(ns alloc-census-api-test
  "ALLOC-12 — C30, C31. Constraints: L03.

   C30: (get-slab-census) resolves and answers 16 VSv1 rows consistent with
        (js/kr.alloc_class_audit).
   C31: (start-alloc-tracking) and (stop-alloc-tracking) resolve; start
        answers nil, stop answers the C28 rows.
   VSv1: vs/src/vs/eve/alloc.js:129-166@bb18e8e35^ (slabCensus)."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest get-slab-census-answers-the-vsv1-rows
  (testing "C30: get-slab-census answers 16 consistent rows"
    ;; The audit is read on BOTH sides of the census: each row is a program, and a program's own allocations
    ;; (its receipt, its result, the census's sixteen maps) move the live-block and page counts between any two
    ;; calls. The census's class-4 figures must lie between the audit taken just before and the one taken just
    ;; after (live blocks only grow across these calls: nothing here frees a class-4 block the audit counts).
    (let [a0 (js/kr.alloc_class_audit)
          c (get-slab-census)
          a1 (js/kr.alloc_class_audit)]
      (is (= 16 (count c)) "16 rows")
      (is (every? #(= (:totalBlocks %) (+ (:usedBlocks %) (:freeBlocks %))) c)
          "totalBlocks = usedBlocks + freeBlocks on every row")
      (is (<= (nth a0 4) (:usedBlocks (nth c 4)) (nth a1 4))
          "class-4 usedBlocks matches the audit's live count (taken either side of the census)")
      (is (<= (nth a0 20) (:pages (nth c 4)) (nth a1 20))
          "class-4 pages matches the audit's region count (taken either side of the census)")
      (is (= 64 (:blockSize (nth c 4)))
          "class-4 blockSize is 64"))))

(deftest start-and-stop-alloc-tracking-resolve-and-answer-stats
  (testing "C31: start/stop-alloc-tracking resolve and answer the C28 rows"
    (is (nil? (start-alloc-tracking)) "start answers nil")
    (let [st (stop-alloc-tracking)]
      (is (vector? st) "stop answers a vector")
      (is (= 16 (count st)) "16 rows"))))
