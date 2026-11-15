(ns assoc-odd-args-test
  "`(assoc m k v k2)` — a direct assoc call with a dangling key (register #34).

   Contract (Clojure): every argument evaluates, then assoc throws a
   catchable IllegalArgumentException, \"No value supplied for key: <the
   dangling key>\". The defect: a direct call at an unserved argument
   count lowered to vs-assoc, whose assoc-slab-arm leaf never binds in a
   user program, so the call RUN-TRIPped, uncatchable. The fix is in the
   analyzer (leg-assoc-odd?): the call rewrites to evaluate its arguments
   and throw through prog-h-sr-nokv, the same helper hash-map's odd path
   uses. assoc! is deliberately untouched: it pairs a dangling key with
   nil, as Clojure does.

   On a builder cut before the fix this file WALLS (the first deftest's
   call trips the program); on a builder carrying the fix it passes."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest assoc-odd-direct-throws-catchable
  (testing "argc 4: one pair and a dangling key"
    (is (thrown? Exception (assoc {} :a 1 :b)))
    (is (= "No value supplied for key: :b"
           (try (assoc {} :a 1 :b)
                (catch Exception e (ex-message e))))))
  (testing "argc 8: three pairs and a dangling key (the nest remnant shape)"
    (is (= "No value supplied for key: :d"
           (try (assoc {} :a 1 :b 2 :c 3 :d)
                (catch Exception e (ex-message e))))))
  (testing "the dangling key expression evaluates before the throw"
    (let [seen (atom [])]
      (is (thrown? Exception (assoc {} :a 1 (do (swap! seen conj :ran) :b))))
      (is (= [:ran] @seen)))))

(deftest assoc-even-and-assoc-bang-controls
  (testing "even direct calls unchanged"
    (is (= {:a 1} (assoc {} :a 1)))
    (is (= {:a 1 :b 2} (assoc {} :a 1 :b 2)))
    (is (= {:a 1 :b 2 :c 3} (assoc {} :a 1 :b 2 :c 3))))
  (testing "assoc! still pairs a dangling key with nil"
    (is (= {:a 1 :b nil} (persistent! (assoc! (transient {}) :a 1 :b))))))
