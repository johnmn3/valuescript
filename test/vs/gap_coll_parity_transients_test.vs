;; gap_coll_parity_transients_test.vs — P-COLL-3 / P-COLL-4
;; (docs/test-plans/collections-test-plan.md §5): parity locks for what VSv2
;; already does right — in-place transients with Clojure freeze semantics
;; (gap doc §11: "at parity or ahead").
;;
;; STATUS: passes today. A regression here means the transient contract broke.
;;
;; Note on P-COLL-3: the plan cites program_runtime.vs:20944-20947 ("a transient
;; is not persistent"), but the userland-facing throw for assoc! after
;; persistent! actually comes from core.vs:11166 (prog-h-tr-done):
;; java.lang.IllegalAccessError, "Transient used after persistent! call".
;; (Clojure throws IllegalStateException; VSv2 refuses the write under a
;; different class — the freeze semantic is what this pins.)
(ns gap-coll-parity-transients-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest transient-freeze-misuse-traps
  (testing "assoc! after persistent! throws"
    (let [t (transient {:a 1})
          p (persistent! t)]
      (is (= {:a 1} p))
      (let [thrown-msg (try (assoc! t :b 2)
                            :no-throw
                            (catch :default e (ex-message e)))]
        (is (= "Transient used after persistent! call" thrown-msg)
            "frozen transient refuses the write")))))

(deftest transient-owner-stamp-in-place
  (testing "the transient mutates its own root; the source persistent map is untouched"
    (let [m0 {:a 1}
          t (transient m0)]
      (assoc! t :b 2)
      (is (nil? (get m0 :b)) "source map unchanged by the transient's writes")
      (is (= {:a 1 :b 2} (persistent! t)) "persisted result carries both entries"))))
