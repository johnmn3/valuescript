;; agg_splice_barrier_p4-rewrite.vs — DEFECTS lane, item 2: staged replacement for
;; the ONE failing row of agg_splice_barrier_test (26/1 on Landing B's pair, pair 2
;; and pair 6). Verdict: TEST-WRONG; the compiler is acquitted. Evidence:
;; lanes/DEFECTS/STATUS.md item 2.
;;
;; The old row:
;;   (deftest p4-answer
;;     (is (= (oracle row-p4 lines-v) (fold-p4 lines-v)) "fused = oracle: the kept
;;       call performs whatever conversion the attr map demands, on both paths"))
;;
;; row-p4 is (defn row-p4 {:tag long} [line] …vector…). The attr map's :tag DOES
;; demand the primitive return conversion — in Clojure itself: measured on JVM
;; Clojure 1.12 (JDK 21, seeded local repo), 2026-11-14:
;;   (defn row {:tag long} [line] [(subs line 0 1) 5]) (row "a;1")
;;     -> THREW class java.lang.ClassCastException
;;   (the ^long params-vector and ^long name channels throw identically)
;; VS's num-ret-conv does exactly this (unchecked-long of the body value; a
;; non-number is a ClassCastException — analyzer.vs num-ret-conv header). So both
;; sides of the old equality THROW: the row could never pass on any pair, and it
;; failed identically everywhere because the compiler is Clojure-faithful, not
;; because it is broken. (Babashka/SCI answers the vector for this form — SCI
;; does not implement hint conversion; it is not a witness here.)
;;
;; What B2 actually guarantees, and what the replacement pins: the kept call must
;; perform the SAME conversion as the written call — if the barrier ever let the
;; splice through, the fused fold would fold the unconverted vector and ANSWER a
;; map where the written form throws. Both-throw is the passable, toothed form of
;; the row. The walk half (p4-walk-attr-map-refuses) passes as written and stays.

(deftest p4-answer
  (is (thrown? ClassCastException (oracle row-p4 lines-v))
      "the attr map's :tag long demands the primitive return conversion, and the body answers a vector: the written call throws ClassCastException (JVM Clojure: the same defn throws it)")
  (is (thrown? ClassCastException (fold-p4 lines-v))
      "the kept call performs the same conversion and throws the same — a splice that folded the unconverted vector would answer a map instead, which is what B2 refuses"))
