(ns kl-c2-var-arity-error-test
  "JIT-01 - C5: the arity error is catchable through a value, through apply, and through the var (#'fv 1)."
  (:require [clojure.test :refer [deftest is testing]]))

;; L01 kernel-layers. Constraint C5 (R3 - a call no arm can take throws the
;; catchable clojure.lang.ArityException whose message begins "Wrong number of
;; args (N) passed to", here through a value, through apply and through the
;; var). Split out of kl_c2_value_paths_test.vs: `(#'fv 1)` trips RUN-TRIP on
;; the committed builder (the link's by-name dispatch arm; R4 probe09 form 72),
;; which walls its whole file, so it lives alone. The first two arms are green
;; today and pin the value and apply paths. Fix: boot.vs lk_rowfill's named-row
;; arity-error arm.
;; Leg: linked-program on the scratch gen-1 (master plan section 5).

(defn fv ([a b] :two) ([a b & r] [:rest r]))

(defn ae [e]
  [(type e) (clojure.string/starts-with? (ex-message e) "Wrong number of args (")])

(def AE [clojure.lang.ArityException true])

(deftest arity-error-through-value-and-var
  (testing "C5: the arity error is catchable through a value, through apply, and through the var"
    ;; The first two are green today (R4 arity-err-value, arity-err-apply).
    ;; (#'fv 1) trips RUN-TRIP today (the link's by-name dispatch arm); after
    ;; the boot.vs lk_rowfill rest rule it answers the catchable ArityException.
    ;; This deftest is alone in its file: the trip walls the file, not its neighbours.
    (is (= [AE AE AE] [(let [g fv] (try (g 1) (catch :default e (ae e))))
                       (try (apply fv [1]) (catch :default e (ae e)))
                       (try (#'fv 1) (catch :default e (ae e)))]))
    "the arity error was not catchable on every path"))
