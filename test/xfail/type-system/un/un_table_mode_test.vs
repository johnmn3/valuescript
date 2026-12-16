;; vs-test-timeout: 180
;; gaps: TS-UN.2
(ns un-table-mode-test
  "Unit N of docs/type-system/PLAN.md (docs/type-system/UN-one-number-system.md §2.4a, §9 pair 2): THE FOLD TABLE'S `+`
   FOLLOWS THE OVERFLOW MODE. A recognised aggregation (test/vs/pscr_agg_test.vs's shapes, carried here) keeps its
   fields in the kernel's table; a field the step sums is the table's add. By default a long `+` wraps (D1), so the
   table's add wraps — in the step and in the merge of two chunks' maps; under `--long-overflow throw` both throw
   ArithmeticException \"long overflow\", a throw a program catches, and the next fold over the same keys runs clean.
   Fused or not, the answer is the generic spelling's.
   This file runs twice, `bin/vs test <file>` and `bin/vs test --long-overflow throw <file>`.
   What is red, MEASURED 2026-12-11 on pair 53e611a8919c290b: as written the file is WALLED (the pair has no
   vs.core/long-overflow-mode); a scratch copy with `mode` fixed :wrap answers 5 passed, 3 failed — the step's sum,
   the four-wrap sum and the merge's sum each the catchable \"integer overflow\", that pair's throwing long `+`. Pair 1
   (the mode, the wrapping `+`) turns those; pair 2's table bytes must leave every row as it is: under the default
   mode the step's add wraps in the table where it deopted to the generic step, the same answer.
   The merge site is not lowered today (macros.vs -agg-admit answers :p2-unwired; VS_F5_TRACE names add-row alone on
   this file's shapes), so the merge rows pin the generic merge, the answer a wired table merge has to keep."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]))

(defn mode [] (try (vs.core/long-overflow-mode) (catch Exception _ :wrap)))
(def MIN -9223372036854775808)
(def MAX 9223372036854775807)

;; the vanilla shapes (pscr_agg_test.vs): min / sum / max / count a key
(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))
(defn row-of [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-long (subs line (+ i 1)))]))
(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map row-of lines))))
(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s2 0) (nth s1 0)) (+ (nth s1 1) (nth s2 1))
                                (max (nth s2 2) (nth s1 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))
(defn fold-chunks [lines]
  (reduce merge-stats {} (pmap fold-chunk (partition-all 2 lines))))
;; the generic answers: the step and the merge passed as values, so no site is recognised
(defn generic-fold [lines]
  (persistent! (reduce (fn [a r] (add-row a r)) (transient {}) (map row-of lines))))
(defn generic-merge [lines]
  (reduce (fn [a c] (merge-stats a c)) {} (map fold-chunk (partition-all 2 lines))))

(defn caught [f] (try (f) (catch ArithmeticException e (ex-message e))))
(defn by-mode [wrapped] (if (= :throw (mode)) "long overflow" wrapped))

(def sample-lines ["oslo;5" "oslo;9" "oslo;-2" "bergen;3" "bergen;7" "troms;0"])
(def sample {"oslo" [-2 12 9 3] "bergen" [3 10 7 2] "troms" [0 0 0 1]})
(def step-lines ["oslo;9223372036854775807" "oslo;1"])
(def many-lines ["oslo;9223372036854775807" "oslo;9223372036854775807" "oslo;9223372036854775807"
                 "oslo;9223372036854775807"])
;; two chunks of two lines: the sum overflows where the chunks' maps merge, not inside either chunk
(def merge-lines ["oslo;9223372036854775807" "bergen;1" "oslo;1" "bergen;2"])

(deftest the-step-overflows-by-mode
  (is (= (by-mode {"oslo" [1 MIN MAX 2]}) (caught #(fold-chunk step-lines))))
  (is (= (caught #(generic-fold step-lines)) (caught #(fold-chunk step-lines))) "the generic step's answer")
  (is (= (by-mode {"oslo" [MAX -4 MAX 4]}) (caught #(fold-chunk many-lines))) "four wraps: 4 * MAX mod 2^64 is -4")
  (is (= sample (fold-chunk sample-lines)) "the next fold runs clean"))

(deftest the-merge-overflows-by-mode
  (is (= (by-mode {"oslo" [1 MIN MAX 2] "bergen" [1 3 2 2]}) (caught #(fold-chunks merge-lines)))
      "the merge's + wraps by default and throws under the throw mode: a catchable throw, the instance lives")
  (is (= (caught #(generic-merge merge-lines)) (caught #(fold-chunks merge-lines))) "the generic merge's answer")
  (is (= sample (fold-chunks sample-lines)) "the next merge runs clean (the table's frame was closed)")
  (is (= sample (fold-chunk sample-lines))))
