;; gaps: JIT-03 · constraints: L12/C1 (round 4)
(ns vs.jit-backend-unbound-call-test {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]))

;; L12 round 4 (the unbound-var call arm of THE LINK): a by-name call of a var nothing has bound throws Clojure's error,
;; catchable by `try`. JVM Clojure 1.12.0 (measured 2026-10-14, these forms under clojure.main): `(declare uc-zz) (uc-zz 1)` throws
;; java.lang.IllegalStateException "Attempting to call unbound fn: #'<ns>/uc-zz", at every arity. Here the class is the
;; runtime's mapping of IllegalStateException (cls_ise: semantics.md "Errors: what a catch receives") and `(ex-message e)` is the
;; same text. Before round 4, a call of a declared-but-unbound name was the trampoline's (2c) arm, which throws the NAME itself:
;; a trip no `try` takes, so the uncaught `RUN-TRIP form <k> <ns>/uc-zz`, rc 1, on every builder (the committed builder, chain18's
;; gen2: measured 2026-10-14). The fix is boot.vs THE LINK ($lk_trampfill (2c) arm, $lk_clofill's value-leaf arm, $lk_unbound_fi)
;; over program_runtime.vs's override $unbound_throw; a name NO program def holds (a host call at a count it does not serve) stays
;; a trip: test/host-exception/run §5.

(declare uc-zz)

(defn uc-call-1 [] (uc-zz 1))
(defn uc-call-0 [] (uc-zz))
(defn uc-call-7 [] (uc-zz 1 2 3 4 5 6 7))

(def uc-msg "Attempting to call unbound fn: #'vs.jit-backend-unbound-call-test/uc-zz")

(deftest declared-unbound-call-throws-catchably
  (testing "a call of a declared name nothing bound is a catchable IllegalStateException with Clojure's text"
    (is (= uc-msg (try (uc-zz 1) (catch Exception e (ex-message e)))))
    (is (= :ise (try (uc-zz 1) (catch IllegalStateException e :ise))))
    (is (= :not-caught-as-iae (try (uc-zz 1) (catch IllegalArgumentException e :iae) (catch Exception e :not-caught-as-iae))))))

(deftest unbound-call-throws-at-every-arity
  (testing "the same error from a call inside a fn body, at 0, 1 and 7 args (7 has no pair dispatcher)"
    (is (= uc-msg (try (uc-call-0) (catch IllegalStateException e (ex-message e)))))
    (is (= uc-msg (try (uc-call-1) (catch IllegalStateException e (ex-message e)))))
    (is (= uc-msg (try (uc-call-7) (catch IllegalStateException e (ex-message e)))))))

(deftest unbound-call-is-a-throwable-the-program-can-inspect
  (testing "(type e) is the class and instance? answers as it does for any runtime error"
    (let [e (try (uc-zz 1) (catch Throwable t t))]
      (is (instance? IllegalStateException e))
      (is (instance? Exception e))
      (is (= "java.lang.IllegalStateException" (.getName (class e)))))))

(let [r (deref *test-results*)]
  (println (str "\njit-backend-unbound-call-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
