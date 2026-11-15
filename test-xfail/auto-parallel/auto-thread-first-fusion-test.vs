;; gaps: APF-2 · constraints: C5
;;
;; auto> — VSv1 1b37d45e:src/vs/macros.js:1606-1618 (registry row macros.js:2230): the thread-first variant;
;; transducible groups fuse via xf_thread_first, the rest threads into first position (auto_thread_first). Oracle
;; values 1b37d45e:test/vs/auto_transducify_test.vs: (count (conj [1 2 3] 4)) = 4; (set (keys (assoc {:a 1} :b 2)))
;; = #{:a :b}.
;;
;; RED BY DESIGN on the committed builder (chain10, measured 2026-10-13 7:00 PM ET): `WALLED(compile rc 75: … Unable
;; to resolve symbol: auto> in this context)` (R3). Green on a builder carrying L11's analyzer rows; then moves back to
;; vs/test/vs/auto-parallel/.
(ns auto-parallel.auto-thread-first-fusion-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest auto-thread-first-fusion
  (testing "auto> threads first, fusing transducible groups"
    (is (= 4 (auto> [1 2 3] (conj 4) (count)))
        "(count (conj [1 2 3] 4))")
    (is (= #{:a :b} (auto> {:a 1} (assoc :b 2) (keys) (set)))
        "(set (keys (assoc {:a 1} :b 2)))")))
