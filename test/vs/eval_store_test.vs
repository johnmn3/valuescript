;; vs-test-timeout: 300
(ns ^{:vs/repl true} eval-store-test
  "The eval-store unit (docs/type-system/U4-capabilities.md §3.1): in eval, `(var x)` of a Var the file defined is the
   file's Var, so alter-var-root from eval moves it, as Clojure's one Var does. A session def's var stays the session's.
   MEASURED before (pair 95a011ef, docs/receipts/2026-12-12-eval-alter-var-root): eval's (var x) answered the session's
   mark #'x. The store went into the session's own table under that bare name, and neither a deref in the same eval
   form nor the file's own @#'x saw it."
  (:require [clojure.test :refer [deftest is testing]]))

(defn pure-b [] 1)
(defn pure-c [] 1)
(def plain-v 10)
(def plain-w 10)

(deftest evals-var-is-the-files-var
  (is (identical? #'pure-b (eval '(var eval-store-test/pure-b)))))

(deftest alter-var-root-from-eval-moves-the-files-var
  (testing "a deref in the same eval form reads the new root"
    (is (= 2 (eval '(do (alter-var-root #'eval-store-test/pure-c (constantly (fn [] 2)))
                        ((deref #'eval-store-test/pure-c)))))))
  (testing "the file's own deref reads it"
    (is (= 2 ((deref #'pure-c))))))

(deftest a-value-defs-root-moves-too
  (is (= 11 (eval '(alter-var-root #'eval-store-test/plain-v inc))))
  (is (= 11 @#'plain-v))
  (is (= 11 (eval '@#'eval-store-test/plain-v))))

(deftest with-redefs-from-eval-puts-the-root-back
  (testing "the body reads the redefined root"
    (is (= 5 (eval '(with-redefs [eval-store-test/plain-w 5] @#'eval-store-test/plain-w)))))
  (testing "after it, the file and eval read the old root"
    (is (= 10 @#'plain-w))
    (is (= 10 (eval '@#'eval-store-test/plain-w)))))

(deftest a-session-defs-var-stays-the-sessions
  (eval '(def sess-v 1))
  (is (= 2 (eval '(do (alter-var-root #'eval-store-test/sess-v inc) eval-store-test/sess-v)))))
