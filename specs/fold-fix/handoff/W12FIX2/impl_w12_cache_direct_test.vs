;; impl_w12_cache_direct_test.vs — W12FIX2 corrected session test.
;;
;; WHY THIS FILE EXISTS: the original impl_w12_cache_test.vs (and W12FIX's
;; accept test) drive the cache through (vs.core/fold …) after installing
;; the W12 forms into vs.core in-session. That vehicle cannot exercise the
;; cache: the image's prog--fold--4 calls prog-h-fold-slices by intra-core
;; DIRECT binding, so it runs the IMAGE's engine body over the IMAGE's
;; prog-h-fold-cache atom, while the installed fold-cache-arm! arms the
;; SESSION's atom. The cache is never consulted and the two cache-hit rows
;; fail with no error anywhere (W12FIX hypothesis, discriminator in
;; ../W12FIX/probe.py).
;;
;; This test therefore drives the INSTALLED engine directly — the same
;; call prog--fold--4 makes, minus the direct binding: prog-h-fold-slices
;; over (prog-h-fold-slices-of nil coll), seed (combinef). It pins the
;; cache MACHINERY (keying, banking, hits, the wrong-answer guard, the
;; disarmed control) on the session vehicle. The (vs.core/fold …) path
;; itself is witnessed only on a landed pair whose roster carries
;; fold-cache-arm! (see fragments/core_vars_fold_cache_arm_row.md) — that
;; witness rides the build, not this file.
;;
;; Run via session_tests.py (the filename carries "impl_w12_cache" so the
;; driver installs the W12 forms into vs.core first). Slice-fn invocations
;; are counted: an armed repeat must invoke the slice-fn 0 times.
(ns impl-w12-cache-direct-test
  (:require [clojure.test :refer [deftest is testing]]))

(def slice-calls (atom 0))

(defn counting-slice [s]
  (swap! slice-calls inc)
  (reduce + 0 s))

(defn engine-fold [coll]
  (vs.core/prog-h-fold-slices + counting-slice
                              (vs.core/prog-h-fold-slices-of nil coll)
                              0 (fn [] :rerun)))

(deftest w12-direct-vector-arm
  (testing "armed: the second engine fold over the same vector computes no slice"
    (let [coll (vec (range 200))]
      (vs.core/fold-cache-arm!)
      (reset! slice-calls 0)
      (is (= 19900 (engine-fold coll)))
      (let [k (deref slice-calls)]
        (is (pos? k) "first fold computed its slices")
        (is (= 19900 (engine-fold coll)))
        (is (= k (deref slice-calls)) "cache hit: no slice recomputed")
        (vs.core/fold-cache-arm! false)
        (is (= 19900 (engine-fold coll)))
        (is (= (* 2 k) (deref slice-calls)) "disarmed control: slices recompute")))))

(deftest w12-direct-range-arm
  (testing "armed: the second engine fold over the same range computes no slice"
    (vs.core/fold-cache-arm!)
    (reset! slice-calls 0)
    (is (= 19900 (engine-fold (range 200))))
    (let [k (deref slice-calls)]
      (is (pos? k) "first fold computed its slices")
      (is (= 19900 (engine-fold (range 200))))
      (is (= k (deref slice-calls)) "cache hit: no slice recomputed")
      (vs.core/fold-cache-arm! false))))

(deftest w12-direct-guard-arm
  (testing "same key shape, different content: no stale hit"
    (let [coll-a (vec (range 200))
          coll-b (vec (map inc (range 200)))]
      (vs.core/fold-cache-arm!)
      (reset! slice-calls 0)
      (is (= 19900 (engine-fold coll-a)))
      (let [k (deref slice-calls)]
        (is (= 20100 (engine-fold coll-b)) "different content answers its own sum")
        (is (= (* 2 k) (deref slice-calls)) "different content recomputed: no stale hit")
        (is (= 19900 (engine-fold coll-a)))
        (is (= (* 2 k) (deref slice-calls)) "first content still banked: hit")
        (vs.core/fold-cache-arm! false)))))
